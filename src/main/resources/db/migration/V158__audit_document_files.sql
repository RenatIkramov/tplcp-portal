SET search_path = dbo;

-- =====================================================================
-- V158. Файлы документа — в журнал действий
-- =====================================================================
-- Решение заказчика 26.11.2026: что к документу приложили файл или убрали
-- его, видно во вкладке «История» документа и в «Журнале действий».
--
-- Пишет тот же триггер audit_row() (V116): объект — документ, часть —
-- «file:<имя файла>», поля — имя и размер. Служебные колонки (состояние
-- отправки в WMS, попытки, ошибки, сроки) не журналируются: очередь
-- отправки меняет их без участия человека, и история документа
-- зарастала бы попытками. Отправка в WMS видна на вкладке «Прикреплённые
-- файлы».
--
-- Не журналируются:
--   * файлы отчётов — у них нет документа;
--   * файлы, удалённые вместе с черновиком, — удаление записано у шапки;
--   * ночная уборка — у неё нет автора (app.actor пуст).
--
-- Функция пересоздаётся целиком: тело — как в V151, плюс ветка stored_file.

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
  'триггер журнала действий (V116, V117: настройки портала, V148: отчёты и WMS, V151: состав комплекта, V158: файлы документа)';

CREATE TRIGGER audit AFTER INSERT OR UPDATE OR DELETE ON stored_file
  FOR EACH ROW EXECUTE FUNCTION audit_row();

-- Тексты — до описания колонок: audit_field ссылается на ключ.
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('audit.field.file_name',   'audit', 'label', 'audit', 'журнал действий: имя файла документа (V158)'),
  ('audit.field.size_bytes',  'audit', 'label', 'audit', 'журнал действий: размер файла документа (V158)'),
  ('audit.part.file',         'audit', 'text',  'audit', 'журнал действий: часть записи — файл документа (V158)'),
  ('audit.action.file_added', 'audit', 'text',  'audit', 'история документа: приложен файл (V158)'),
  ('audit.action.file_deleted', 'audit', 'text', 'audit', 'история документа: убран файл (V158)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('audit.field.file_name', 'ru', 'Имя файла'),
    ('audit.field.file_name', 'en', 'File name'),
    ('audit.field.size_bytes', 'ru', 'Размер, байт'),
    ('audit.field.size_bytes', 'en', 'Size, bytes'),
    ('audit.part.file', 'ru', 'файл «{v}»'),
    ('audit.part.file', 'en', 'file “{v}”'),
    ('audit.action.file_added', 'ru', 'Приложен файл «{v}»'),
    ('audit.action.file_added', 'en', 'File “{v}” attached'),
    ('audit.action.file_deleted', 'ru', 'Убран файл «{v}»'),
    ('audit.action.file_deleted', 'en', 'File “{v}” removed')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- Каждая колонка описана (AuditTest): имя и размер — в журнал, остальное — нет.
INSERT INTO audit_field (source_table, column_name, kind, text_key, sort_order) VALUES
  ('stored_file', 'file_id',         'skip', NULL, 1),
  ('stored_file', 'depositor_id',    'skip', NULL, 2),
  ('stored_file', 'kind',            'skip', NULL, 3),
  ('stored_file', 'report_run_id',   'skip', NULL, 4),
  ('stored_file', 'file_name',       'text', 'audit.field.file_name', 5),
  ('stored_file', 'content_type',    'skip', NULL, 6),
  ('stored_file', 'size_bytes',      'text', 'audit.field.size_bytes', 7),
  ('stored_file', 'sha256',          'skip', NULL, 8),
  ('stored_file', 'created_at',      'skip', NULL, 9),
  ('stored_file', 'expires_at',      'skip', NULL, 10),
  ('stored_file', 'doc_type',        'skip', NULL, 11),
  ('stored_file', 'doc_id',          'skip', NULL, 12),
  ('stored_file', 'uploaded_by',     'skip', NULL, 13),
  ('stored_file', 'wms_state',       'skip', NULL, 14),
  ('stored_file', 'wms_file_id',     'skip', NULL, 15),
  ('stored_file', 'attempts',        'skip', NULL, 16),
  ('stored_file', 'next_attempt_at', 'skip', NULL, 17),
  ('stored_file', 'last_error',      'skip', NULL, 18),
  ('stored_file', 'sent_at',         'skip', NULL, 19);
