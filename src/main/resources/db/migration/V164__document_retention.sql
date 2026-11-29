SET search_path = dbo;

-- =====================================================================
-- V164. Срок жизни завершённых документов на портале
-- =====================================================================
-- Решения заказчика 18.11.2026 и 28.11.2026 («Кэш остатков — план
-- реализации», раздел 6а):
--   * документ после завершения живёт на портале 7 дней (настройка
--     document_retention_days, 1–365), потом уходит — источник WMS;
--   * завершён — статусы 50 «Отгружен», 60 «Принят», 61 «Принят
--     с расхождением», 90 «Отменён». «Частично отгружен» (51) держит
--     резерв до закрытия в WMS — не завершён;
--   * черновики и «Ошибка отправки» не трогаются никогда;
--   * документ, у которого в очереди WMS что-то не отправлено (запись
--     wms_outbox в состоянии pending, файл клиента в waiting / pending),
--     не удаляется, пока очередь не разберётся.
--
-- Когда документ завершён — closed_at: ставит база при переходе
-- в конечный статус и снимает, если документ из него вышел (updated_at
-- меняет любая правка и для отсчёта не годится). Уже завершённым
-- документам отсчёт начинается с этой миграции — чтобы первая же ночь
-- не убрала всё накопленное разом.
--
-- Удаление — функцией document_cleanup(): по поклажедателю (документы
-- под FORCE RLS), строки, затем шапка; остатки пересчитывает прежний
-- триггер stock_recalc (закрытый документ резерв не держит — цифры
-- не меняются), файлы клиента убирает прежний триггер client_files
-- (содержимое — ночная уборка хранилища). Уборка — работа системы,
-- в журнал действий не пишется; записи о документе в журнале живут
-- свой срок по разделу «Документы».

-- ---------------------------------------------------------------------
-- 1. Отметка «завершён»
-- ---------------------------------------------------------------------
ALTER TABLE receipts  ADD COLUMN closed_at timestamptz;
ALTER TABLE orders    ADD COLUMN closed_at timestamptz;
ALTER TABLE transfers ADD COLUMN closed_at timestamptz;
COMMENT ON COLUMN receipts.closed_at  IS 'когда документ перешёл в конечный статус (V164); пусто — не завершён';
COMMENT ON COLUMN orders.closed_at    IS 'когда документ перешёл в конечный статус (V164); пусто — не завершён';
COMMENT ON COLUMN transfers.closed_at IS 'когда документ перешёл в конечный статус (V164); пусто — не завершён';

CREATE FUNCTION document_status_closed(p_status_id integer)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = dbo, pg_temp
AS $closed$
  SELECT EXISTS (SELECT 1 FROM enum_status WHERE id = p_status_id AND code IN ('50', '60', '61', '90'))
$closed$;

CREATE FUNCTION document_closed_mark()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = dbo, pg_temp
AS $mark$
BEGIN
  IF document_status_closed(NEW.status_id) THEN
    -- уже был завершён (смена 60 → 61) — отсчёт прежний
    IF TG_OP = 'INSERT' OR NOT document_status_closed(OLD.status_id) OR NEW.closed_at IS NULL THEN
      NEW.closed_at := COALESCE(CASE WHEN TG_OP = 'UPDATE' AND document_status_closed(OLD.status_id)
                                     THEN OLD.closed_at END, now());
    END IF;
  ELSE
    NEW.closed_at := NULL;
  END IF;
  RETURN NEW;
END
$mark$;

CREATE TRIGGER closed_mark BEFORE INSERT OR UPDATE OF status_id ON receipts
  FOR EACH ROW EXECUTE FUNCTION document_closed_mark();
CREATE TRIGGER closed_mark BEFORE INSERT OR UPDATE OF status_id ON orders
  FOR EACH ROW EXECUTE FUNCTION document_closed_mark();
CREATE TRIGGER closed_mark BEFORE INSERT OR UPDATE OF status_id ON transfers
  FOR EACH ROW EXECUTE FUNCTION document_closed_mark();

-- уже завершённым — отсчёт с сегодняшнего дня (под FORCE RLS — по клиенту)
DO $backfill$
DECLARE
  d uuid;
BEGIN
  FOR d IN SELECT depositor_id FROM depositor LOOP
    PERFORM set_config('app.depositor_id', d::text, true);
    UPDATE receipts  SET closed_at = now() WHERE depositor_id = d AND document_status_closed(status_id);
    UPDATE orders    SET closed_at = now() WHERE depositor_id = d AND document_status_closed(status_id);
    UPDATE transfers SET closed_at = now() WHERE depositor_id = d AND document_status_closed(status_id);
  END LOOP;
  PERFORM set_config('app.depositor_id', '', true);
END
$backfill$;

-- журнал: отметку ставит база, это не правка человека
INSERT INTO audit_field (source_table, column_name, kind, text_key, sort_order)
SELECT t, 'closed_at', 'skip', NULL, 999 FROM unnest(ARRAY['receipts', 'orders', 'transfers']) AS t;

-- услуги, выставленные по поступлению, переживают удаление документа
-- (биллинг — данные WMS, не портала): ссылка гаснет, строка остаётся
ALTER TABLE registered_service DROP CONSTRAINT fk_registered_service_doc_id;
ALTER TABLE registered_service ADD CONSTRAINT fk_registered_service_doc_id
  FOREIGN KEY (doc_id) REFERENCES receipts (doc_id) ON DELETE SET NULL;

-- ---------------------------------------------------------------------
-- 2. Срок — настройка портала
-- ---------------------------------------------------------------------
INSERT INTO portal_setting (setting_key, value, note) VALUES
  ('document_retention_days', '7',
   'сколько дней завершённый документ (50, 60, 61, 90) хранится на портале; старше — удаляется раз в сутки (1–365)')
ON CONFLICT (setting_key) DO NOTHING;

CREATE FUNCTION admin_document_retention()
RETURNS integer
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $get$
  SELECT value::integer FROM portal_setting WHERE setting_key = 'document_retention_days'
$get$;

CREATE FUNCTION admin_document_retention_save(p_days integer)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $save$
BEGIN
  IF p_days IS NULL OR p_days < 1 OR p_days > 365 THEN
    RAISE EXCEPTION 'document retention must be 1..365 days, got %', p_days;
  END IF;
  UPDATE portal_setting SET value = p_days::text
   WHERE setting_key = 'document_retention_days' AND value IS DISTINCT FROM p_days::text;
END
$save$;

-- ---------------------------------------------------------------------
-- 3. Уборка
-- ---------------------------------------------------------------------
-- Возвращает {receipts, orders, transfers, files, kept}: сколько удалено
-- по видам, сколько файлов клиента ушло с документами и сколько
-- просроченных документов оставлено из-за неразобранной очереди WMS.
CREATE FUNCTION document_cleanup()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $clean$
DECLARE
  v_before  timestamptz := now() - make_interval(days => admin_document_retention());
  v_actor   text := current_setting('app.actor', true);
  v_dep     text := current_setting('app.depositor_id', true);
  v_login   text := current_setting('app.user_login', true);
  v_counts  jsonb := '{}';
  v_files   integer := 0;
  v_kept    integer := 0;
  v_ids     uuid[];
  d         uuid;
  t         record;
  n         integer;
BEGIN
  -- работа системы: не в журнал действий и без ограничения складов
  PERFORM set_config('app.actor', '', true);
  PERFORM set_config('app.user_login', '', true);
  FOR t IN SELECT * FROM (VALUES ('receipts', 'receipt_details'), ('orders', 'order_details'),
                                 ('transfers', 'transfer_details')) AS v(head, lines) LOOP
    n := 0;
    FOR d IN SELECT depositor_id FROM depositor LOOP
      PERFORM set_config('app.depositor_id', d::text, true);
      EXECUTE format($q$
        SELECT array_agg(h.doc_id) FROM %I h
         WHERE h.depositor_id = $1 AND h.closed_at < $2 AND document_status_closed(h.status_id)
           AND NOT EXISTS (SELECT 1 FROM wms_outbox o WHERE o.doc_id = h.doc_id AND o.state = 'pending')
           AND NOT EXISTS (SELECT 1 FROM stored_file f WHERE f.kind = 'client' AND f.doc_id = h.doc_id
                                                         AND f.wms_state IN ('waiting', 'pending'))
      $q$, t.head) INTO v_ids USING d, v_before;
      EXECUTE format($q$
        SELECT count(*) FROM %I h
         WHERE h.depositor_id = $1 AND h.closed_at < $2 AND document_status_closed(h.status_id)
           AND h.doc_id <> ALL (COALESCE($3, '{}'))
      $q$, t.head) INTO STRICT n USING d, v_before, v_ids;
      v_kept := v_kept + n;
      IF v_ids IS NULL THEN
        CONTINUE;
      END IF;
      SELECT v_files + count(*) INTO v_files FROM stored_file WHERE kind = 'client' AND doc_id = ANY (v_ids);
      DELETE FROM wms_outbox WHERE doc_id = ANY (v_ids);
      EXECUTE format('DELETE FROM %I WHERE doc_id = ANY ($1)', t.lines) USING v_ids;
      EXECUTE format('DELETE FROM %I WHERE doc_id = ANY ($1)', t.head) USING v_ids;
      v_counts := v_counts || jsonb_build_object(t.head,
                    COALESCE((v_counts ->> t.head)::integer, 0) + cardinality(v_ids));
    END LOOP;
  END LOOP;
  PERFORM set_config('app.actor', COALESCE(v_actor, ''), true);
  PERFORM set_config('app.depositor_id', COALESCE(v_dep, ''), true);
  PERFORM set_config('app.user_login', COALESCE(v_login, ''), true);
  RETURN jsonb_build_object('receipts', COALESCE((v_counts ->> 'receipts')::integer, 0),
                            'orders', COALESCE((v_counts ->> 'orders')::integer, 0),
                            'transfers', COALESCE((v_counts ->> 'transfers')::integer, 0),
                            'files', v_files, 'kept', v_kept);
END
$clean$;

REVOKE EXECUTE ON FUNCTION document_status_closed(integer), document_closed_mark(),
  admin_document_retention(), admin_document_retention_save(integer), document_cleanup() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_document_retention(), admin_document_retention_save(integer),
  document_cleanup() TO portal_app;
GRANT EXECUTE ON FUNCTION document_status_closed(integer) TO portal_app;

-- ---------------------------------------------------------------------
-- 4. Тексты
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('integration.title.documents', 'admin', 'title', 'admin', '«Интеграция»: срок жизни документов (V164)'),
  ('integration.hint.documents', 'admin', 'hint', 'admin', '«Интеграция»: срок жизни документов (V164)'),
  ('integration.label.retention_days', 'admin', 'label', 'admin', '«Интеграция»: срок жизни документов (V164)'),
  ('integration.button.clean_now', 'admin', 'button', 'admin', '«Интеграция»: убрать сейчас (V164)'),
  ('integration.label.last_cleanup', 'admin', 'label', 'admin', '«Интеграция»: последняя уборка (V164)'),
  ('integration.text.cleanup_result', 'admin', 'text', 'admin', '«Интеграция»: итог уборки (V164)'),
  ('integration.text.cleanup_never', 'admin', 'text', 'admin', '«Интеграция»: уборки ещё не было (V164)'),
  ('integration.message.retention_saved', 'admin', 'message', 'admin', '«Интеграция»: срок сохранён (V164)'),
  ('audit.setting.document_retention_days', 'audit', 'text', 'audit', 'журнал действий (V164)'),
  ('error.document_retention.days', 'server', 'message', 'admin', 'срок жизни документов вне 1–365 (V164)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('integration.title.documents', 'ru', 'Завершённые документы'),
    ('integration.title.documents', 'en', 'Completed documents'),
    ('integration.hint.documents', 'ru', 'Отгруженные, принятые и отменённые документы хранятся на портале столько дней, потом удаляются вместе с файлами — источник WMS. Черновики, «Ошибка отправки» и документы с неотправленным в WMS не удаляются. Уборка — раз в сутки ночью.'),
    ('integration.hint.documents', 'en', 'Shipped, received and cancelled documents stay on the portal for this many days, then are removed with their files — WMS is the source. Drafts, “Sending failed” and documents with anything not yet sent to WMS are never removed. The cleanup runs nightly.'),
    ('integration.label.retention_days', 'ru', 'Хранить, дней'),
    ('integration.label.retention_days', 'en', 'Keep, days'),
    ('integration.button.clean_now', 'ru', 'Убрать сейчас'),
    ('integration.button.clean_now', 'en', 'Clean up now'),
    ('integration.label.last_cleanup', 'ru', 'Последняя уборка'),
    ('integration.label.last_cleanup', 'en', 'Last cleanup'),
    ('integration.text.cleanup_result', 'ru', '{at}: удалено поступлений {receipts}, заказов {orders}, перемещений {transfers}, файлов {files}; ждут очереди WMS — {kept}'),
    ('integration.text.cleanup_result', 'en', '{at}: removed receipts {receipts}, orders {orders}, transfers {transfers}, files {files}; waiting for the WMS queue — {kept}'),
    ('integration.text.cleanup_never', 'ru', 'после запуска портала уборки ещё не было'),
    ('integration.text.cleanup_never', 'en', 'no cleanup since the portal started'),
    ('integration.message.retention_saved', 'ru', 'Срок хранения документов сохранён'),
    ('integration.message.retention_saved', 'en', 'Document retention saved'),
    ('audit.setting.document_retention_days', 'ru', 'Срок хранения завершённых документов, дней'),
    ('audit.setting.document_retention_days', 'en', 'Completed document retention, days'),
    ('error.document_retention.days', 'ru', 'Срок хранения документов — от 1 до 365 дней'),
    ('error.document_retention.days', 'en', 'Document retention is 1 to 365 days')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;
