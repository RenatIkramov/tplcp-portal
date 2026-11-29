SET search_path = dbo;

-- =====================================================================
-- V159. История карточек — страницами; смена языка — не в журнале
-- =====================================================================
-- Решения заказчика 27.11.2026. Нашлось по падению CardHistoryTest
-- у заказчика: у client@roga-kopyta.kz в журнале 40 тыс. событий, почти
-- все — «сменил язык» (браузерные проверки переключают язык под его
-- логином). История пользователя строилась 6 секунд и рисовала 10 тыс.
-- строк.
--
-- 1. Смена языка человеком не журналируется: язык — личное удобство,
--    а не изменение прав или данных. Уже записанное убирается: события
--    «только сменил язык» удаляются, из смешанных убирается поле языка.
--
-- 2. «История» в карточках — последние события страницей и «Показать
--    ещё» (по 30, решение заказчика). audit_history и admin_audit_history
--    получают p_before (события старше этого) и p_limit (сколько событий).
--    Без них — вся история, как прежде: так их зовут проверки и экран
--    журнала. Предел — по СОБЫТИЯМ, а не по строкам: строка — поле
--    события, и событие не должно резаться между страницами.

-- ---------------------------------------------------------------------
-- 1. Язык человека — не в журнал
-- ---------------------------------------------------------------------
UPDATE audit_field SET kind = 'skip', text_key = NULL
 WHERE source_table = 'app_user' AND column_name = 'locale_id';

DELETE FROM audit_log
 WHERE source_table = 'app_user' AND action = 'update'
   AND changes ? 'locale_id' AND changes - 'locale_id' = '{}'::jsonb;
UPDATE audit_log SET changes = changes - 'locale_id'
 WHERE source_table = 'app_user' AND changes ? 'locale_id';

-- подпись больше не нужна: поле языка журнал не показывает
DELETE FROM ui_text_key WHERE text_key = 'audit.field.locale_id'
   AND NOT EXISTS (SELECT 1 FROM audit_field WHERE text_key = 'audit.field.locale_id');

-- ---------------------------------------------------------------------
-- 2. История страницами
-- ---------------------------------------------------------------------
-- Набор параметров меняется — это другие функции (иначе старая осталась
-- бы рядом, и вызов с двумя параметрами стал бы неоднозначным).
DROP FUNCTION audit_history(text, text);
CREATE FUNCTION audit_history(p_object_type text, p_object_id text,
                              p_before bigint DEFAULT NULL, p_limit integer DEFAULT NULL)
RETURNS TABLE(event_id bigint, at timestamp with time zone, actor text, actor_name text, action text,
              part text, field text, field_key text, old_text text, new_text text)
LANGUAGE sql
STABLE
SET search_path = dbo, pg_temp
SET jit = off
AS $history$
  WITH n AS (
    SELECT * FROM audit_net(p_object_type, p_object_id, NULL, NULL, NULL, NULL) e
     WHERE p_before IS NULL OR e.event_id < p_before
     ORDER BY e.event_id DESC
     LIMIT p_limit
  )
  SELECT n.event_id, n.at, n.actor, COALESCE(u.full_name, n.actor), n.action, n.part,
         c.key, COALESCE(af.text_key, 'audit.field.' || c.key),
         audit_value(af.kind, c.value -> 'o'), audit_value(af.kind, c.value -> 'n')
    FROM n
    LEFT JOIN app_user u ON u.login = n.actor
    -- создание самой записи — без полей: это начальные значения, их видно в карточке
    LEFT JOIN LATERAL jsonb_each(CASE WHEN n.action = 'create' AND n.part IS NULL
                                      THEN '{}'::jsonb ELSE n.changes END) c ON true
    LEFT JOIN audit_field af ON af.source_table = n.source_table AND af.column_name = c.key
   ORDER BY n.event_id DESC, COALESCE(af.sort_order, 0)
$history$;
REVOKE EXECUTE ON FUNCTION audit_history(text, text, bigint, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION audit_history(text, text, bigint, integer) TO portal_app;

DROP FUNCTION admin_audit_history(text, text);
CREATE FUNCTION admin_audit_history(p_object_type text, p_object_id text,
                                    p_before bigint DEFAULT NULL, p_limit integer DEFAULT NULL)
RETURNS TABLE(event_id bigint, at timestamp with time zone, actor text, actor_name text, action text,
              part text, field text, field_key text, old_text text, new_text text)
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
SET jit = off
AS $history$
DECLARE
  v_old text := current_setting('app.depositor_id', true);
  r     record;
BEGIN
  FOR r IN SELECT * FROM audit_net(p_object_type, p_object_id, NULL, NULL, NULL, NULL) n
            WHERE p_before IS NULL OR n.event_id < p_before
            ORDER BY n.event_id DESC
            LIMIT p_limit LOOP
    PERFORM set_config('app.depositor_id', COALESCE(r.depositor_id::text, ''), true);
    RETURN QUERY
      SELECT r.event_id, r.at, r.actor::text,
             COALESCE((SELECT u.full_name FROM app_user u WHERE u.login = r.actor), r.actor)::text,
             r.action::text, r.part::text,
             c.key::text, COALESCE(af.text_key, 'audit.field.' || c.key)::text,
             audit_value(af.kind, c.value -> 'o'), audit_value(af.kind, c.value -> 'n')
        FROM (SELECT 1) one
        -- создание самой записи — без полей, как в audit_history
        LEFT JOIN LATERAL jsonb_each(CASE WHEN r.action = 'create' AND r.part IS NULL
                                          THEN '{}'::jsonb ELSE r.changes END) c ON true
        LEFT JOIN audit_field af ON af.source_table = r.source_table AND af.column_name = c.key
       ORDER BY COALESCE(af.sort_order, 0);
  END LOOP;
  PERFORM set_config('app.depositor_id', COALESCE(v_old, ''), true);
END
$history$;
REVOKE EXECUTE ON FUNCTION admin_audit_history(text, text, bigint, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_audit_history(text, text, bigint, integer) TO portal_app;

-- ---------------------------------------------------------------------
-- 3. Тексты
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('audit.button.show_more', 'audit', 'button', 'audit', 'история карточки: следующие события (V159)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('audit.button.show_more', 'ru', 'Показать ещё'),
    ('audit.button.show_more', 'en', 'Show more')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;
