SET search_path = dbo;

-- =====================================================================
-- V160. Настройка журнала действий: разделы, вкл/выкл, свой срок
-- =====================================================================
-- Решения заказчика 27.11.2026 («а то devops-ы завоют, что много
-- ресурсов жрёт»):
--   * что журналируется, настраивается РАЗДЕЛАМИ по смыслу, а не таблицами
--     и полями: документы, товары, контрагенты, пользователи и доступы…;
--   * у раздела — «журналировать» (да/нет) и свой срок хранения в месяцах;
--     пустой срок — общий (portal_setting.audit_retention_months);
--   * «Пользователи и доступы», «Неудачные входы» и «Настройки портала»
--     выключить нельзя — у них меняется только срок: это следы
--     безопасности (кто выдал доступ, кто подбирал пароль, кто выключил
--     журнал), и места они занимают мало;
--   * выключенный раздел не пишет новое, а записанное доживает свой срок
--     и уходит ночной очисткой — случайное выключение историю не стирает;
--   * изменение настройки само пишется в журнал (раздел «Настройки
--     портала»).
--
-- Устройство:
--   audit_section       — раздел: вкл/выкл, срок, можно ли выключить;
--   audit_section_table — какая таблица в каком разделе. Каждая таблица
--                         с триггером audit обязана быть здесь
--                         (AuditSectionsTest), как и в audit_field;
--   audit_row()         — первым делом смотрит, включён ли раздел;
--   audit_cleanup()     — у раздела со своим сроком удаляет по нему,
--                         остальное — по общему сроку.

-- ---------------------------------------------------------------------
-- 1. Тексты (до таблиц: раздел ссылается на ключ подписи)
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('audit.section.documents',       'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.catalog',         'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.partners',        'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.users',           'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.portal_dirs',     'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.client_settings', 'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.enums_texts',     'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.reports',         'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.wms',             'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.settings',        'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.section.logins',          'audit', 'text', 'audit', 'раздел журнала (V160)'),
  ('audit.title.sections',          'audit', 'title', 'audit', 'настройка журнала: заголовок (V160)'),
  ('audit.hint.sections',           'audit', 'hint', 'audit', 'настройка журнала: пояснение (V160)'),
  ('audit.hint.section_locked',     'audit', 'hint', 'audit', 'настройка журнала: раздел выключить нельзя (V160)'),
  ('audit.column.section',          'audit', 'column', 'audit', 'настройка журнала (V160)'),
  ('audit.column.enabled',          'audit', 'column', 'audit', 'настройка журнала (V160)'),
  ('audit.column.retention',        'audit', 'column', 'audit', 'настройка журнала (V160)'),
  ('audit.column.events',           'audit', 'column', 'audit', 'настройка журнала (V160)'),
  ('audit.column.size',             'audit', 'column', 'audit', 'настройка журнала (V160)'),
  ('audit.placeholder.retention_general', 'audit', 'placeholder', 'audit', 'настройка журнала: пустой срок — общий (V160)'),
  ('audit.text.size_mb',            'audit', 'text', 'audit', 'настройка журнала: размер в МБ (V160)'),
  ('audit.message.section_saved',   'audit', 'message', 'audit', 'настройка журнала сохранена (V160)'),
  ('audit.part.section',            'audit', 'text', 'audit', 'журнал: часть записи — раздел журнала (V160)'),
  ('audit.field.is_enabled',        'audit', 'label', 'audit', 'журнал: раздел журналируется (V160)'),
  ('audit.field.retention_months',  'audit', 'label', 'audit', 'журнал: срок хранения раздела (V160)'),
  ('error.audit.section_locked',    'server', 'message', 'audit', 'раздел журнала выключить нельзя (V160)'),
  ('error.audit.section_unknown',   'server', 'message', 'audit', 'нет такого раздела журнала (V160)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('audit.section.documents', 'ru', 'Документы (шапка, строки, статусы, файлы)'),
    ('audit.section.documents', 'en', 'Documents (header, lines, statuses, files)'),
    ('audit.section.catalog', 'ru', 'Товары, упаковки, комплекты'),
    ('audit.section.catalog', 'en', 'Items, packagings, kits'),
    ('audit.section.partners', 'ru', 'Контрагенты и места доставки'),
    ('audit.section.partners', 'en', 'Counterparties and delivery points'),
    ('audit.section.users', 'ru', 'Пользователи и доступы'),
    ('audit.section.users', 'en', 'Users and access'),
    ('audit.section.portal_dirs', 'ru', 'Справочники портала (склады, поклажедатели, организации, языки)'),
    ('audit.section.portal_dirs', 'en', 'Portal directories (warehouses, depositors, organisations, languages)'),
    ('audit.section.client_settings', 'ru', 'Настройки клиента (разделы, поля, наименования, отчёты)'),
    ('audit.section.client_settings', 'en', 'Client settings (sections, fields, field names, reports)'),
    ('audit.section.enums_texts', 'ru', 'Перечисления и тексты интерфейса'),
    ('audit.section.enums_texts', 'en', 'Enumerations and interface texts'),
    ('audit.section.reports', 'ru', 'Каталог отчётов'),
    ('audit.section.reports', 'en', 'Report catalogue'),
    ('audit.section.wms', 'ru', 'Сопоставления с WMS'),
    ('audit.section.wms', 'en', 'WMS mappings'),
    ('audit.section.settings', 'ru', 'Настройки портала (и настройка журнала)'),
    ('audit.section.settings', 'en', 'Portal settings (including the action log settings)'),
    ('audit.section.logins', 'ru', 'Неудачные входы'),
    ('audit.section.logins', 'en', 'Failed sign-ins'),
    ('audit.title.sections', 'ru', 'Что журналировать и сколько хранить'),
    ('audit.title.sections', 'en', 'What to log and how long to keep it'),
    ('audit.hint.sections', 'ru', 'Выключенный раздел не пишет новые события; уже записанное хранится до своего срока. Пустой срок — общий срок хранения журнала.'),
    ('audit.hint.sections', 'en', 'A switched-off section records no new events; what is already recorded is kept until its term. An empty term means the general log retention.'),
    ('audit.hint.section_locked', 'ru', 'Этот раздел выключить нельзя: в нём следы безопасности. Можно поменять срок хранения.'),
    ('audit.hint.section_locked', 'en', 'This section cannot be switched off: it holds security traces. Its retention can be changed.'),
    ('audit.column.section', 'ru', 'Раздел'),
    ('audit.column.section', 'en', 'Section'),
    ('audit.column.enabled', 'ru', 'Журналировать'),
    ('audit.column.enabled', 'en', 'Log'),
    ('audit.column.retention', 'ru', 'Хранить, мес.'),
    ('audit.column.retention', 'en', 'Keep, months'),
    ('audit.column.events', 'ru', 'Записей'),
    ('audit.column.events', 'en', 'Records'),
    ('audit.column.size', 'ru', 'Место'),
    ('audit.column.size', 'en', 'Space'),
    ('audit.placeholder.retention_general', 'ru', 'общий: {months}'),
    ('audit.placeholder.retention_general', 'en', 'general: {months}'),
    ('audit.text.size_mb', 'ru', '≈ {mb} МБ'),
    ('audit.text.size_mb', 'en', '≈ {mb} MB'),
    ('audit.message.section_saved', 'ru', 'Настройка журнала сохранена'),
    ('audit.message.section_saved', 'en', 'Action log settings saved'),
    ('audit.part.section', 'ru', 'раздел журнала «{v}»'),
    ('audit.part.section', 'en', 'log section “{v}”'),
    ('audit.field.is_enabled', 'ru', 'Журналировать'),
    ('audit.field.is_enabled', 'en', 'Log'),
    ('audit.field.retention_months', 'ru', 'Хранить, мес.'),
    ('audit.field.retention_months', 'en', 'Keep, months'),
    ('error.audit.section_locked', 'ru', 'Раздел «{section}» выключить нельзя — в нём следы безопасности'),
    ('error.audit.section_locked', 'en', 'The “{section}” section cannot be switched off — it holds security traces'),
    ('error.audit.section_unknown', 'ru', 'Нет раздела журнала «{section}»'),
    ('error.audit.section_unknown', 'en', 'There is no log section “{section}”')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- ---------------------------------------------------------------------
-- 2. Разделы
-- ---------------------------------------------------------------------
CREATE TABLE audit_section (
  section_code     varchar(30) PRIMARY KEY,
  text_key         varchar(80) NOT NULL REFERENCES ui_text_key (text_key),
  sort_order       integer     NOT NULL,
  is_enabled       boolean     NOT NULL DEFAULT true,
  is_locked        boolean     NOT NULL DEFAULT false,
  retention_months integer     CHECK (retention_months BETWEEN 1 AND 120),
  CHECK (is_enabled OR NOT is_locked)
);
COMMENT ON TABLE audit_section IS 'раздел журнала действий: журналировать ли и сколько хранить (V160)';
COMMENT ON COLUMN audit_section.is_locked IS 'выключить нельзя — следы безопасности (V160)';
COMMENT ON COLUMN audit_section.retention_months IS 'свой срок хранения; NULL — общий (audit_retention_months)';

INSERT INTO audit_section (section_code, text_key, sort_order, is_locked) VALUES
  ('documents',       'audit.section.documents',       10, false),
  ('catalog',         'audit.section.catalog',         20, false),
  ('partners',        'audit.section.partners',        30, false),
  ('users',           'audit.section.users',           40, true),
  ('portal_dirs',     'audit.section.portal_dirs',     50, false),
  ('client_settings', 'audit.section.client_settings', 60, false),
  ('enums_texts',     'audit.section.enums_texts',     70, false),
  ('reports',         'audit.section.reports',         80, false),
  ('wms',             'audit.section.wms',             90, false),
  ('settings',        'audit.section.settings',       100, true),
  ('logins',          'audit.section.logins',         110, true);

CREATE TABLE audit_section_table (
  source_table varchar(63) PRIMARY KEY,
  section_code varchar(30) NOT NULL REFERENCES audit_section (section_code)
);
COMMENT ON TABLE audit_section_table IS 'какая журналируемая таблица в каком разделе журнала (V160)';

REVOKE ALL ON audit_section, audit_section_table FROM PUBLIC;
GRANT SELECT ON audit_section, audit_section_table TO portal_app;

-- Все таблицы с триггером журнала — по разделам; неразложенная — ошибка
-- миграции, а не молчаливое «прочее».
INSERT INTO audit_section_table (source_table, section_code)
SELECT c.relname,
       CASE
         WHEN c.relname IN ('receipts', 'orders', 'transfers', 'receipt_details', 'order_details',
                            'transfer_details', 'stored_file') THEN 'documents'
         WHEN c.relname IN ('sku', 'product_packaging', 'sku_kit_component') THEN 'catalog'
         WHEN c.relname IN ('supplier', 'consignee', 'delivery_point') THEN 'partners'
         WHEN c.relname IN ('app_user', 'user_settings', 'user_depositor_access', 'user_warehouse_access') THEN 'users'
         WHEN c.relname IN ('warehouse', 'depositor', 'operator', 'dictionary_locale') THEN 'portal_dirs'
         WHEN c.relname IN ('depositor_settings', 'depositor_table_column', 'depositor_field_label',
                            'depositor_report') THEN 'client_settings'
         WHEN c.relname LIKE 'enum\_%' OR c.relname = 'ui_text' THEN 'enums_texts'
         WHEN c.relname IN ('report', 'report_text', 'report_param', 'report_param_text') THEN 'reports'
         WHEN c.relname IN ('wms_warehouse', 'wms_depositor', 'wms_quality') THEN 'wms'
         WHEN c.relname = 'portal_setting' THEN 'settings'
       END
  FROM pg_trigger t
  JOIN pg_class c ON c.oid = t.tgrelid
  JOIN pg_namespace ns ON ns.oid = c.relnamespace AND ns.nspname = 'dbo'
 WHERE t.tgname = 'audit';
-- неудачные входы пишет audit_login_failed, не триггер; сама настройка — ниже
INSERT INTO audit_section_table (source_table, section_code) VALUES
  ('login', 'logins'), ('audit_section', 'settings');

DO $check$
DECLARE
  v_missing text;
BEGIN
  SELECT string_agg(c.relname, ', ') INTO v_missing
    FROM pg_trigger t JOIN pg_class c ON c.oid = t.tgrelid
   WHERE t.tgname = 'audit'
     AND NOT EXISTS (SELECT 1 FROM audit_section_table s WHERE s.source_table = c.relname AND s.section_code IS NOT NULL);
  IF v_missing IS NOT NULL THEN
    RAISE EXCEPTION 'таблицы журнала без раздела: %', v_missing;
  END IF;
END
$check$;

-- ---------------------------------------------------------------------
-- 3. Триггер: выключенный раздел не пишет (тело — как в V158, плюс
--    проверка раздела и ветка самой настройки)
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit_row()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'dbo', 'pg_temp'
AS $function$
DECLARE
  v_actor  text := NULLIF(current_setting('app.actor', true), '');
  o        jsonb;
  n        jsonb;
  r        jsonb;
  kinds    jsonb;
  ch       jsonb := '{}';
  k        text;
  kd       text;
  ov       jsonb;
  nv       jsonb;
  v_type   text;
  v_id     text;
  v_label  text;
  v_dep    uuid;
  v_part   text;
  v_action text := lower(TG_OP);
  v_code   text;
BEGIN
  -- Не действие человека в портале (миграция, psql, демо-данные) — не пишем.
  IF v_actor IS NULL THEN
    RETURN NULL;
  END IF;
  -- Раздел журнала выключен администратором (V160) — не пишем. Таблицы
  -- без раздела не бывает (AuditSectionsTest); если всё же нет — пишем.
  IF EXISTS (SELECT 1 FROM audit_section_table t JOIN audit_section s ON s.section_code = t.section_code
              WHERE t.source_table = TG_TABLE_NAME AND NOT s.is_enabled) THEN
    RETURN NULL;
  END IF;
  IF TG_OP <> 'INSERT' THEN o := to_jsonb(OLD); END IF;
  IF TG_OP <> 'DELETE' THEN n := to_jsonb(NEW); END IF;
  r := COALESCE(n, o);
  IF v_action = 'insert' THEN v_action := 'create'; END IF;

  SELECT jsonb_object_agg(column_name, kind) INTO kinds
    FROM audit_field WHERE source_table = TG_TABLE_NAME;

  FOR k IN SELECT jsonb_object_keys(r) LOOP
    kd := COALESCE(kinds ->> k, 'text');
    CONTINUE WHEN kd = 'skip';
    ov := NULLIF(o -> k, 'null'::jsonb);
    nv := NULLIF(n -> k, 'null'::jsonb);
    CONTINUE WHEN ov IS NOT DISTINCT FROM nv;
    IF kd = 'secret' THEN
      -- что пароль сменили — видно, сам он (даже хэш) в журнал не идёт
      ov := CASE WHEN ov IS NULL THEN NULL ELSE '"***"'::jsonb END;
      nv := CASE WHEN nv IS NULL THEN NULL ELSE '"***"'::jsonb END;
    END IF;
    ch := ch || jsonb_build_object(k, jsonb_strip_nulls(jsonb_build_object('o', ov, 'n', nv)));
  END LOOP;

  IF TG_OP = 'UPDATE' AND ch = '{}'::jsonb THEN
    RETURN NULL;   -- сохранили без изменений
  END IF;

  -- Чей это объект: строка документа — документа, адрес — грузополучателя,
  -- доступы и права — пользователя, настройки клиента — поклажедателя.
  CASE TG_TABLE_NAME
    WHEN 'receipts', 'orders', 'transfers' THEN
      v_type := TG_TABLE_NAME;
      v_id := r ->> 'doc_id';
      v_label := r ->> 'document_no';
      v_dep := (r ->> 'depositor_id')::uuid;
      IF TG_OP = 'UPDATE' AND ch ? 'status_id' THEN v_action := 'status'; END IF;
    WHEN 'receipt_details', 'order_details', 'transfer_details' THEN
      v_type := CASE TG_TABLE_NAME WHEN 'receipt_details' THEN 'receipts'
                                   WHEN 'order_details' THEN 'orders' ELSE 'transfers' END;
      v_id := r ->> 'doc_id';
      EXECUTE format('SELECT document_no, depositor_id FROM %I WHERE doc_id = $1', v_type)
         INTO v_label, v_dep USING (r ->> 'doc_id')::uuid;
      -- Документ удаляют вместе со строками: удаление записано у шапки.
      IF v_dep IS NULL THEN RETURN NULL; END IF;
      v_part := 'line:' || (r ->> 'line_number');
    WHEN 'sku' THEN
      v_type := 'sku'; v_id := r ->> 'sku_id'; v_label := r ->> 'code';
      v_dep := (r ->> 'depositor_id')::uuid;
    WHEN 'product_packaging' THEN
      v_type := 'packaging'; v_id := r ->> 'packaging_id'; v_label := r ->> 'packaging_code';
      v_dep := (r ->> 'depositor_id')::uuid;
    WHEN 'supplier', 'consignee' THEN
      v_type := TG_TABLE_NAME; v_id := r ->> (TG_TABLE_NAME || '_id'); v_label := r ->> 'code';
      v_dep := (r ->> 'depositor_id')::uuid;
    WHEN 'delivery_point' THEN
      v_type := 'consignee'; v_id := r ->> 'consignee_id';
      SELECT c.code, c.depositor_id INTO v_label, v_dep
        FROM consignee c WHERE c.consignee_id = (r ->> 'consignee_id')::uuid;
      IF v_dep IS NULL THEN RETURN NULL; END IF;
      v_part := 'delivery_point:' || COALESCE(r ->> 'address', '');
    WHEN 'warehouse' THEN
      v_type := 'warehouse'; v_id := r ->> 'warehouse_id'; v_label := r ->> 'name';
    WHEN 'depositor' THEN
      v_type := 'depositor'; v_id := r ->> 'depositor_id'; v_label := r ->> 'code';
      v_dep := (r ->> 'depositor_id')::uuid;
    WHEN 'operator' THEN
      v_type := 'operator'; v_id := r ->> 'operator_id'; v_label := r ->> 'code';
    WHEN 'app_user' THEN
      v_type := 'app_user'; v_id := r ->> 'user_id'; v_label := r ->> 'login';
    WHEN 'user_settings', 'user_depositor_access', 'user_warehouse_access' THEN
      v_type := 'app_user'; v_id := r ->> 'user_id';
      SELECT login INTO v_label FROM app_user WHERE user_id = (r ->> 'user_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;   -- пользователя удаляют целиком
      -- доступ — по строке на поклажедателя или склад: сохранение «удалить
      -- всё — вставить заново» сводится тогда к тому, что добавили и убрали
      v_part := CASE TG_TABLE_NAME WHEN 'user_settings' THEN 'settings'
                                   WHEN 'user_depositor_access' THEN 'depositors:' || (r ->> 'depositor_id')
                                   ELSE 'warehouses:' || (r ->> 'warehouse_id') END;
    WHEN 'depositor_settings', 'depositor_table_column', 'depositor_field_label' THEN
      v_type := 'depositor'; v_id := r ->> 'depositor_id';
      v_dep := (r ->> 'depositor_id')::uuid;
      SELECT code INTO v_label FROM depositor WHERE depositor_id = v_dep;
      IF v_label IS NULL THEN RETURN NULL; END IF;
      v_part := CASE TG_TABLE_NAME
                  WHEN 'depositor_settings' THEN 'sections'
                  WHEN 'depositor_table_column' THEN 'column:' || (r ->> 'table_key') || '.' || (r ->> 'column_id')
                  ELSE 'label:' || COALESCE((SELECT code FROM enum_object_type
                                              WHERE id = (r ->> 'object_type_id')::smallint), '?')
                       || '.' || (r ->> 'field_id') END;
    WHEN 'portal_setting' THEN
      v_type := 'setting'; v_id := r ->> 'setting_key'; v_label := r ->> 'setting_key';
    WHEN 'dictionary_locale' THEN
      v_type := 'locale'; v_id := r ->> 'code'; v_label := r ->> 'name';
    WHEN 'ui_text' THEN
      v_type := 'ui_text'; v_id := r ->> 'text_key'; v_label := r ->> 'text_key';
      v_part := 'locale:' || COALESCE((SELECT code FROM dictionary_locale
                                        WHERE locale_id = (r ->> 'locale_id')::smallint), '?');
    WHEN 'enum_text' THEN
      v_type := 'enum'; v_id := (r ->> 'enum_key') || ':' || (r ->> 'value_id');
      SELECT code_column INTO v_code FROM enum_registry WHERE enum_key = r ->> 'enum_key';
      IF v_code IS NOT NULL THEN
        EXECUTE format('SELECT %I::text FROM %I WHERE id::text = $1', v_code, r ->> 'enum_key')
           INTO v_label USING r ->> 'value_id';
      END IF;
      v_part := 'locale:' || COALESCE((SELECT code FROM dictionary_locale
                                        WHERE locale_id = (r ->> 'locale_id')::smallint), '?');
    -- Каталог отчётов (V148): отчёт, его названия, параметры и их подписи.
    -- Части параметра — по ключу: сохранение «удалить всё — вставить заново»
    -- сводится тогда к настоящим правкам (audit_net).
    WHEN 'report' THEN
      v_type := 'report'; v_id := r ->> 'report_id'; v_label := r ->> 'wms_code';
    WHEN 'report_text' THEN
      v_type := 'report'; v_id := r ->> 'report_id';
      SELECT wms_code INTO v_label FROM report WHERE report_id = (r ->> 'report_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;   -- отчёт удаляют целиком
      v_part := 'locale:' || COALESCE((SELECT code FROM dictionary_locale
                                        WHERE locale_id = (r ->> 'locale_id')::smallint), '?');
    WHEN 'report_param' THEN
      v_type := 'report'; v_id := r ->> 'report_id';
      SELECT wms_code INTO v_label FROM report WHERE report_id = (r ->> 'report_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;
      v_part := 'param:' || (r ->> 'param_key');
    WHEN 'report_param_text' THEN
      v_type := 'report';
      SELECT rp.report_id::text, rp.param_key, rr.wms_code INTO v_id, v_code, v_label
        FROM report_param rp JOIN report rr ON rr.report_id = rp.report_id
       WHERE rp.param_id = (r ->> 'param_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;   -- параметр удаляют вместе с подписями
      v_part := 'param:' || v_code || ':locale:'
                || COALESCE((SELECT code FROM dictionary_locale
                              WHERE locale_id = (r ->> 'locale_id')::smallint), '?');
    WHEN 'depositor_report' THEN
      -- отчёты клиента — настройка клиента: в истории поклажедателя
      v_type := 'depositor'; v_id := r ->> 'depositor_id';
      v_dep := (r ->> 'depositor_id')::uuid;
      SELECT code INTO v_label FROM depositor WHERE depositor_id = v_dep;
      SELECT wms_code INTO v_code FROM report WHERE report_id = (r ->> 'report_id')::uuid;
      IF v_label IS NULL OR v_code IS NULL THEN RETURN NULL; END IF;
      v_part := 'report:' || v_code;
    -- Сопоставления с WMS (V148): у склада и клиента — часть «WMS» их карточки,
    -- качество — настройка портала «Качество WMS» с частью на каждый код WMS.
    WHEN 'wms_warehouse' THEN
      v_type := 'warehouse'; v_id := r ->> 'warehouse_id';
      SELECT name INTO v_label FROM warehouse WHERE warehouse_id = r ->> 'warehouse_id';
      IF v_label IS NULL THEN RETURN NULL; END IF;
      v_part := 'wms';
    WHEN 'wms_depositor' THEN
      v_type := 'depositor'; v_id := r ->> 'depositor_id';
      v_dep := (r ->> 'depositor_id')::uuid;
      SELECT code INTO v_label FROM depositor WHERE depositor_id = v_dep;
      IF v_label IS NULL THEN RETURN NULL; END IF;
      v_part := 'wms';
    WHEN 'wms_quality' THEN
      v_type := 'setting'; v_id := 'wms_quality'; v_label := 'wms_quality';
      v_part := 'wms:' || (r ->> 'wms_code');
    -- Состав комплекта (V151): у товара-комплекта, часть — комплектующая
    WHEN 'sku_kit_component' THEN
      v_type := 'sku'; v_id := r ->> 'kit_sku_id';
      v_dep := (r ->> 'depositor_id')::uuid;
      SELECT code INTO v_label FROM sku WHERE sku_id = (r ->> 'kit_sku_id')::uuid;
      SELECT code INTO v_code FROM sku WHERE sku_id = (r ->> 'component_sku_id')::uuid;
      IF v_label IS NULL OR v_code IS NULL THEN RETURN NULL; END IF;   -- товар удаляют целиком
      v_part := 'kit:' || v_code;
    -- Файлы документа (V158): приложили или убрали — в истории документа,
    -- часть — имя файла. Файлы отчётов (без документа) не журналируются.
    -- Документ удаляют вместе с файлами: удаление записано у шапки.
    WHEN 'stored_file' THEN
      IF r ->> 'doc_id' IS NULL OR r ->> 'doc_type' NOT IN ('receipts', 'orders', 'transfers') THEN
        RETURN NULL;
      END IF;
      v_type := r ->> 'doc_type'; v_id := r ->> 'doc_id';
      v_dep := (r ->> 'depositor_id')::uuid;
      EXECUTE format('SELECT document_no FROM %I WHERE doc_id = $1', v_type)
         INTO v_label USING (r ->> 'doc_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;
      v_part := 'file:' || (r ->> 'file_name');
    -- Разделы журнала (V160): настройка портала «Журнал действий», часть — раздел
    WHEN 'audit_section' THEN
      v_type := 'setting'; v_id := 'audit_section'; v_label := 'audit_section';
      v_part := 'section:' || (r ->> 'section_code');
    ELSE
      -- значения перечислений (таблицы enum_* из enum_registry)
      SELECT code_column INTO v_code FROM enum_registry WHERE enum_key = TG_TABLE_NAME;
      v_type := 'enum'; v_id := TG_TABLE_NAME || ':' || (r ->> 'id');
      v_label := r ->> COALESCE(v_code, 'code');
  END CASE;

  INSERT INTO audit_log (actor, depositor_id, object_type, object_id, object_label,
                         source_table, action, part, changes)
  VALUES (v_actor, v_dep, v_type, v_id, v_label, TG_TABLE_NAME, v_action, v_part, ch);
  RETURN NULL;
END
$function$;

COMMENT ON FUNCTION audit_row() IS
  'триггер журнала действий (V116, V117, V148, V151, V158; V160: разделы журнала)';

CREATE TRIGGER audit AFTER INSERT OR UPDATE OR DELETE ON audit_section
  FOR EACH ROW EXECUTE FUNCTION audit_row();

INSERT INTO audit_field (source_table, column_name, kind, text_key, sort_order) VALUES
  ('audit_section', 'section_code',     'skip', NULL, 1),
  ('audit_section', 'text_key',         'skip', NULL, 2),
  ('audit_section', 'sort_order',       'skip', NULL, 3),
  ('audit_section', 'is_enabled',       'bool', 'audit.field.is_enabled', 4),
  ('audit_section', 'is_locked',        'skip', NULL, 5),
  ('audit_section', 'retention_months', 'text', 'audit.field.retention_months', 6);

-- ---------------------------------------------------------------------
-- 4. Очистка: свой срок у раздела, иначе общий
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION audit_cleanup()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $cleanup$
DECLARE
  v_months integer;
  v_count  integer := 0;
  v_part   integer;
  s        record;
BEGIN
  SELECT value::integer INTO v_months FROM portal_setting WHERE setting_key = 'audit_retention_months';
  -- разделы со своим сроком
  FOR s IN SELECT section_code, retention_months FROM audit_section WHERE retention_months IS NOT NULL LOOP
    DELETE FROM audit_log a
     WHERE a.source_table IN (SELECT t.source_table FROM audit_section_table t WHERE t.section_code = s.section_code)
       AND a.at < now() - make_interval(months => s.retention_months);
    GET DIAGNOSTICS v_part = ROW_COUNT;
    v_count := v_count + v_part;
  END LOOP;
  -- остальное — по общему сроку (не задан — не удаляем)
  IF v_months IS NOT NULL AND v_months >= 1 THEN
    DELETE FROM audit_log a
     WHERE a.at < now() - make_interval(months => v_months)
       AND NOT EXISTS (SELECT 1 FROM audit_section_table t JOIN audit_section x ON x.section_code = t.section_code
                        WHERE t.source_table = a.source_table AND x.retention_months IS NOT NULL);
    GET DIAGNOSTICS v_part = ROW_COUNT;
    v_count := v_count + v_part;
  END IF;
  RETURN v_count;
END
$cleanup$;

-- ---------------------------------------------------------------------
-- 5. Администратор: разделы со сводкой и правка раздела
-- ---------------------------------------------------------------------
-- Записей и место — по разделам. Место — доля раздела в журнале
-- (таблица с индексами), пропорционально числу записей: точный размер
-- строк считать дорого, а девопсу нужен порядок величины.
CREATE FUNCTION admin_audit_sections()
RETURNS TABLE (section_code text, text_key text, is_enabled boolean, is_locked boolean,
               retention_months integer, events bigint, size_bytes bigint)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $sections$
  WITH counts AS (
    SELECT t.section_code, count(*) AS n
      FROM audit_log a JOIN audit_section_table t ON t.source_table = a.source_table
     GROUP BY t.section_code
  ), total AS (
    SELECT GREATEST(count(*), 1) AS n, pg_total_relation_size('dbo.audit_log') AS bytes FROM audit_log
  )
  SELECT s.section_code::text, s.text_key::text, s.is_enabled, s.is_locked, s.retention_months,
         COALESCE(c.n, 0), (COALESCE(c.n, 0) * total.bytes / total.n)::bigint
    FROM audit_section s
    CROSS JOIN total
    LEFT JOIN counts c ON c.section_code = s.section_code
   ORDER BY s.sort_order
$sections$;

CREATE FUNCTION admin_audit_section_save(p_section text, p_enabled boolean, p_retention integer)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $save$
DECLARE
  v_locked boolean;
BEGIN
  SELECT is_locked INTO v_locked FROM audit_section WHERE section_code = p_section;
  IF v_locked IS NULL THEN
    RAISE EXCEPTION 'error.audit.section_unknown';
  END IF;
  IF v_locked AND NOT COALESCE(p_enabled, true) THEN
    RAISE EXCEPTION 'error.audit.section_locked';
  END IF;
  IF p_retention IS NOT NULL AND (p_retention < 1 OR p_retention > 120) THEN
    RAISE EXCEPTION 'audit retention out of range: %', p_retention;
  END IF;
  UPDATE audit_section
     SET is_enabled = COALESCE(p_enabled, is_enabled), retention_months = p_retention
   WHERE section_code = p_section
     AND (is_enabled IS DISTINCT FROM COALESCE(p_enabled, is_enabled)
          OR retention_months IS DISTINCT FROM p_retention);
END
$save$;

REVOKE EXECUTE ON FUNCTION admin_audit_sections(), admin_audit_section_save(text, boolean, integer) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_audit_sections(), admin_audit_section_save(text, boolean, integer) TO portal_app;
