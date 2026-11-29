SET search_path = dbo;

-- =====================================================================
-- V157. «Используются упаковки» — настройка клиента
-- =====================================================================
-- Решение заказчика 23.11.2026 (к решению Р9: в первой версии упаковки
-- не используются). Галочка на вкладке «Разделы» карточки поклажедателя,
-- рядом с «Используются комплекты» (V155). Выключена — у клиента нет
-- экранов упаковок: «Справочники → Упаковки», вкладки «Упаковки» и поля
-- «Единица заказа» в карточке товара, колонок «Используются упаковки»
-- и «Единица заказа» в списке товаров, выбора упаковки в окне строки
-- документа (количество — в базовой единице). Править и загружать
-- упаковки сервер не даёт. Заведённые упаковки остаются в базе:
-- включили — всё вернулось.
--
-- По умолчанию выключено. Включено у клиента D-001 базы разработки —
-- на нём заказчик проверяет портал руками, задел по упаковкам остаётся
-- на виду (на рабочей базе такого кода нет, и строка ничего не делает;
-- на чистой базе то же ставит tools/dev-data.sql).

ALTER TABLE depositor_settings
  ADD COLUMN packagings_enabled boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN depositor_settings.packagings_enabled IS
  'у клиента используются упаковки: экраны упаковок показаны (V157)';

INSERT INTO depositor_settings (depositor_id, packagings_enabled)
SELECT depositor_id, true FROM depositor WHERE code = 'D-001'
ON CONFLICT (depositor_id) DO UPDATE SET packagings_enabled = true;

-- состав возвращаемых колонок меняется — это другая функция
DROP FUNCTION depositor_settings_of(uuid);
CREATE FUNCTION depositor_settings_of(p_depositor_id uuid)
RETURNS TABLE (hide_transfers_tab boolean,
               price_in_receipts  boolean,
               price_in_orders    boolean,
               kits_enabled       boolean,
               packagings_enabled boolean)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $settings$
  SELECT COALESCE(s.hide_transfers_tab, false),
         COALESCE(s.price_in_receipts,  false),
         COALESCE(s.price_in_orders,    false),
         COALESCE(s.kits_enabled,       true),
         COALESCE(s.packagings_enabled, false)
    FROM depositor d
    LEFT JOIN depositor_settings s ON s.depositor_id = d.depositor_id
   WHERE d.depositor_id = p_depositor_id;
$settings$;
REVOKE EXECUTE ON FUNCTION depositor_settings_of(uuid) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION depositor_settings_of(uuid) TO portal_app;

CREATE FUNCTION admin_save_depositor_packagings(p_depositor_id uuid, p_enabled boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $save$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM depositor WHERE depositor_id = p_depositor_id) THEN
    RAISE EXCEPTION 'Поклажедателя % нет', p_depositor_id;
  END IF;
  INSERT INTO depositor_settings (depositor_id, packagings_enabled)
  VALUES (p_depositor_id, COALESCE(p_enabled, false))
  ON CONFLICT (depositor_id) DO UPDATE SET packagings_enabled = excluded.packagings_enabled
   WHERE depositor_settings.packagings_enabled IS DISTINCT FROM excluded.packagings_enabled;
END;
$save$;
REVOKE EXECUTE ON FUNCTION admin_save_depositor_packagings(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_save_depositor_packagings(uuid, boolean) TO portal_app;

INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('admin.label.packagings_enabled', 'admin', 'label', 'admin', 'карточка клиента, «Разделы»: используются упаковки (V157)'),
  ('admin.hint.packagings_enabled',  'admin', 'hint',  'admin', 'карточка клиента, «Разделы»: что значит галочка упаковок (V157)'),
  ('audit.field.packagings_enabled', 'audit', 'label', 'audit', 'журнал действий (V157)'),
  ('error.packaging.disabled',       'server', 'message', 'sku', 'у клиента не используются упаковки (V157)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('admin.label.packagings_enabled', 'ru', 'Используются упаковки'),
    ('admin.label.packagings_enabled', 'en', 'Packagings are used'),
    ('admin.hint.packagings_enabled', 'ru', 'Если галочка снята, у клиента нет справочника упаковок, вкладки «Упаковки» и «Единицы заказа» в карточке товара, выбора упаковки в окне строки документа — количество вводится в базовой единице. Заведённые упаковки сохраняются.'),
    ('admin.hint.packagings_enabled', 'en', 'With the box cleared, the client has no packaging catalogue, no “Packaging” tab or “Order unit” in the item card and no packaging choice in the document line window — quantities are entered in the base unit. Packagings already entered are kept.'),
    ('audit.field.packagings_enabled', 'ru', 'Используются упаковки'),
    ('audit.field.packagings_enabled', 'en', 'Packagings are used'),
    ('error.packaging.disabled', 'ru', 'У клиента не используются упаковки — включите их в настройках поклажедателя'),
    ('error.packaging.disabled', 'en', 'Packagings are not used for this client — turn them on in the depositor settings')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

INSERT INTO audit_field (source_table, column_name, kind, text_key, sort_order)
VALUES ('depositor_settings', 'packagings_enabled', 'bool', 'audit.field.packagings_enabled', 54);
