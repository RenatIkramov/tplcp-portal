SET search_path = dbo;

-- =====================================================================
-- V165. Вид роли «Администрирование»; менеджеры для клиента — вид «Офис 3PL»
-- =====================================================================
-- Аудит 28.11.2026, находки S1 и C1; решения заказчика 28.11.2026:
--   * «админа уберём из офиса в отдельную группу» — у роли новый вид
--     admin «Администрирование». Права администрирования (admin.*) теперь
--     только у ролей этого вида: роль вида «Поклажедатель», «Склад»
--     или «Офис 3PL» их получить не может. Это закрывает S1: кабинет
--     предлагает при заведении роли своего вида, и среди них не может
--     оказаться роли с правами администрирования;
--   * роль вида «Администрирование» подчиняется тем же правилам вида,
--     что и остальные: права «пользователи своей компании / склада /
--     клиентов / менеджеров» — для своих видов, у администратора их нет
--     (людьми он управляет в администрировании, вкладка «Пользователи»
--     кабинета ему не нужна). «У администратора все права» значит теперь
--     «все права, подходящие его виду»;
--   * «Начальника продаж показываем клиентам» — «Контакты» и «Ваш
--     менеджер» отбирают людей с ролью вида «Офис 3PL», а не только
--     с кодом manager.
-- Свои роли, у которых уже есть права администрирования, переходят в вид
-- «Администрирование»; права, которые новому виду не подходят, у них
-- снимаются — миграция называет такие роли (RAISE NOTICE).

-- ---------------------------------------------------------------------
-- 1. Вид «Администрирование»
-- ---------------------------------------------------------------------
ALTER TABLE enum_user_role DROP CONSTRAINT enum_user_role_role_kind_check;
ALTER TABLE enum_user_role ADD CONSTRAINT enum_user_role_role_kind_check
  CHECK (role_kind IN ('depositor', 'warehouse', 'office', 'admin'));
COMMENT ON COLUMN enum_user_role.role_kind IS
  'вид роли: depositor — одна организация, warehouse — свои склады, office — по доступам, '
  'admin — администрирование, по доступам (V161, V165)';

ALTER TABLE permission DROP CONSTRAINT permission_role_kind_check;
ALTER TABLE permission ADD CONSTRAINT permission_role_kind_check
  CHECK (role_kind IN ('depositor', 'warehouse', 'office', 'admin'));

UPDATE permission SET role_kind = 'admin' WHERE perm_code LIKE 'admin.%';

-- роли с правами администрирования — в новый вид
DO $move$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT DISTINCT e.id, e.code, e.role_kind
             FROM enum_user_role e JOIN role_permission p ON p.role_id = e.id
            WHERE p.perm_code LIKE 'admin.%' AND e.role_kind <> 'admin' LOOP
    IF r.code <> 'admin' THEN
      RAISE NOTICE 'V165: роль % (вид %) — права администрирования, переходит в вид «Администрирование»',
        r.code, r.role_kind;
    END IF;
    UPDATE enum_user_role SET role_kind = 'admin' WHERE id = r.id;
  END LOOP;
END
$move$;

-- права, которые виду роли не подходят, снимаются
DO $fit$
DECLARE
  r record;
BEGIN
  FOR r IN SELECT e.code, p.perm_code
             FROM role_permission p
             JOIN enum_user_role e ON e.id = p.role_id
             JOIN permission x ON x.perm_code = p.perm_code
            WHERE x.role_kind IS NOT NULL AND x.role_kind <> e.role_kind
              AND e.code <> 'admin' LOOP
    RAISE NOTICE 'V165: у роли % снято право % — оно не для её вида', r.code, r.perm_code;
  END LOOP;
  DELETE FROM role_permission p
   USING enum_user_role e, permission x
   WHERE e.id = p.role_id AND x.perm_code = p.perm_code
     AND x.role_kind IS NOT NULL AND x.role_kind <> e.role_kind;
END
$fit$;

INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('role.kind.admin', 'admin', 'text', 'admin', 'вид роли (V165)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('role.kind.admin', 'ru', 'Администрирование'),
    ('role.kind.admin', 'en', 'Administration'),
    ('roles.hint.admin_all', 'ru', 'У администратора все права, подходящие его виду, и их не снять: иначе портал остался бы без того, кто раздаёт права. Права «пользователи своей компании, склада, клиентов, менеджеров» — у других видов: людьми администратор управляет здесь, в администрировании.'),
    ('roles.hint.admin_all', 'en', 'The administrator has every permission that fits the kind, and they cannot be removed — otherwise nobody could grant permissions. “Users of own company, warehouse, clients, managers” belong to other kinds: the administrator manages users here, in administration.'),
    ('roles.hint.kind', 'ru', 'Вид решает, чьи данные человек видит: «Поклажедатель» — ровно одну организацию, «Склад» — свои склады, «Офис 3PL» и «Администрирование» — поклажедателей и склады по доступам из карточки пользователя. Права администрирования — только у вида «Администрирование».'),
    ('roles.hint.kind', 'en', 'The kind decides whose data a user sees: “Depositor” — exactly one organization, “Warehouse” — own warehouses, “3PL office” and “Administration” — depositors and warehouses by the access in the user card. Administration permissions are only for the “Administration” kind.')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- ---------------------------------------------------------------------
-- 2. Менеджеры для клиента — люди с ролью вида «Офис 3PL»
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION contact_managers(p_depositor_id uuid)
RETURNS TABLE(user_id uuid, full_name character varying, job_title character varying,
              phone character varying, email character varying, is_yours boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $mgr$
  SELECT u.user_id, u.full_name, u.position AS job_title, u.phone, u.login AS email,
         EXISTS (SELECT 1 FROM user_depositor_access uda
                  WHERE uda.user_id = u.user_id
                    AND uda.depositor_id = p_depositor_id) AS is_yours
  FROM app_user u
  JOIN enum_user_role r ON r.id = u.role_id
  WHERE r.role_kind = 'office'
    AND u.is_active
  ORDER BY EXISTS (SELECT 1 FROM user_depositor_access uda
                    WHERE uda.user_id = u.user_id
                      AND uda.depositor_id = p_depositor_id) DESC,
           u.full_name
$mgr$;
