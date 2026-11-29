SET search_path = dbo;

-- =====================================================================
-- V161. Ролевая модель: права доступа и роли
-- =====================================================================
-- Решения заказчика 27.11.2026 (документ «Ролевая модель — решение»):
--   * «Права доступа» — отдельная сущность; перечень задан здесь, потому
--     что каждое право проверяет код. Администратор заводит роли и
--     собирает им наборы прав (экран «Роли»);
--   * у роли — вид: «Поклажедатель» (ровно одна организация), «Склад»
--     (свои склады), «Офис 3PL» (поклажедатели и склады по доступам).
--     Прежние проверки по коду роли (depositor, staff) — теперь по виду;
--   * личные галочки человека (user_settings: «может создавать …»,
--     Excel, транспорт, «скрыть биллинг / услуги») переходят в права роли:
--     человек может ровно то, что даёт роль. Прежние галочки сохранены
--     снимком в user_settings_before_roles — у кого они отличались от
--     роли, видно запросом (см. README к миграции ниже);
--   * «Сотрудник склада» становится «Оператором склада» (код staff
--     прежний); новая роль «Кладовщик» (storekeeper) — только смотрит.
--
-- Роли остаются перечислением enum_user_role (ссылки, перевод имени), но
-- ведутся своим экраном: из «Перечислений» роль убрана (own_screen).

-- ---------------------------------------------------------------------
-- 1. Тексты
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('perm.group.documents', 'admin', 'text', 'admin', 'группа прав (V161)'),
  ('perm.group.catalog', 'admin', 'text', 'admin', 'группа прав (V161)'),
  ('perm.group.view', 'admin', 'text', 'admin', 'группа прав (V161)'),
  ('perm.group.admin', 'admin', 'text', 'admin', 'группа прав (V161)'),
  ('perm.doc.receipts', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.doc.orders', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.doc.transfers', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.doc.transport', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.dir.sku', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.dir.partners', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.dir.kits', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.excel.sku', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.excel.packaging', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.view.billing', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.view.services', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.users', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.roles', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.directories', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.enums', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.texts', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.logs', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.reports', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('perm.admin.integration', 'admin', 'text', 'admin', 'право доступа (V161)'),
  ('role.kind.depositor', 'admin', 'text', 'admin', 'вид роли (V161)'),
  ('role.kind.warehouse', 'admin', 'text', 'admin', 'вид роли (V161)'),
  ('role.kind.office', 'admin', 'text', 'admin', 'вид роли (V161)'),
  ('admin.button.roles', 'admin', 'button', 'admin', 'вкладка «Роли» (V161)'),
  ('roles.title.new_role', 'admin', 'title', 'admin', 'карточка роли (V161)'),
  ('roles.label.code', 'admin', 'label', 'admin', 'карточка роли (V161)'),
  ('roles.label.name', 'admin', 'label', 'admin', 'карточка роли (V161)'),
  ('roles.label.kind', 'admin', 'label', 'admin', 'карточка роли (V161)'),
  ('roles.hint.kind', 'admin', 'hint', 'admin', 'карточка роли (V161)'),
  ('roles.hint.system', 'admin', 'hint', 'admin', 'карточка роли (V161)'),
  ('roles.hint.admin_all', 'admin', 'hint', 'admin', 'карточка роли (V161)'),
  ('roles.hint.kind_locked', 'admin', 'hint', 'admin', 'карточка роли (V161)'),
  ('roles.column.users', 'admin', 'column', 'admin', 'список ролей (V161)'),
  ('roles.column.permissions', 'admin', 'column', 'admin', 'список ролей (V161)'),
  ('roles.button.create', 'admin', 'button', 'admin', 'список ролей (V161)'),
  ('roles.button.delete', 'admin', 'button', 'admin', 'карточка роли (V161)'),
  ('roles.message.saved', 'admin', 'message', 'admin', 'карточка роли (V161)'),
  ('roles.message.deleted', 'admin', 'message', 'admin', 'карточка роли (V161)'),
  ('roles.confirm.delete', 'admin', 'message', 'admin', 'карточка роли (V161)'),
  ('audit.object.role', 'audit', 'text', 'audit', 'журнал: вид объекта (V161)'),
  ('audit.part.perm', 'audit', 'text', 'audit', 'журнал: часть записи — право роли (V161)'),
  ('audit.field.perm_code', 'audit', 'label', 'audit', 'журнал (V161)'),
  ('audit.field.role_kind', 'audit', 'label', 'audit', 'журнал (V161)'),
  ('error.role.unknown', 'server', 'message', 'admin', 'V161'),
  ('error.role.code_invalid', 'server', 'message', 'admin', 'V161'),
  ('error.role.code_taken', 'server', 'message', 'admin', 'V161'),
  ('error.role.name_required', 'server', 'message', 'admin', 'V161'),
  ('error.role.kind_unknown', 'server', 'message', 'admin', 'V161'),
  ('error.role.kind_locked', 'server', 'message', 'admin', 'V161'),
  ('error.role.permission_unknown', 'server', 'message', 'admin', 'V161'),
  ('error.role.admin_fixed', 'server', 'message', 'admin', 'V161'),
  ('error.role.system', 'server', 'message', 'admin', 'V161'),
  ('error.role.in_use', 'server', 'message', 'admin', 'V161'),
  ('error.access.permission', 'server', 'message', 'admin', 'V161: отказ по праву роли')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('perm.group.documents', 'ru', 'Документы'),
    ('perm.group.documents', 'en', 'Documents'),
    ('perm.group.catalog', 'ru', 'Справочники'),
    ('perm.group.catalog', 'en', 'Directories'),
    ('perm.group.view', 'ru', 'Просмотр'),
    ('perm.group.view', 'en', 'Viewing'),
    ('perm.group.admin', 'ru', 'Администрирование'),
    ('perm.group.admin', 'en', 'Administration'),
    ('perm.doc.receipts', 'ru', 'Создавать и править поступления'),
    ('perm.doc.receipts', 'en', 'Create and edit receipts'),
    ('perm.doc.orders', 'ru', 'Создавать и править заказы'),
    ('perm.doc.orders', 'en', 'Create and edit orders'),
    ('perm.doc.transfers', 'ru', 'Создавать и править перемещения'),
    ('perm.doc.transfers', 'en', 'Create and edit transfers'),
    ('perm.doc.transport', 'ru', 'Править транспорт'),
    ('perm.doc.transport', 'en', 'Edit transport details'),
    ('perm.dir.sku', 'ru', 'Создавать и править товары и упаковки'),
    ('perm.dir.sku', 'en', 'Create and edit items and packagings'),
    ('perm.dir.partners', 'ru', 'Создавать и править поставщиков и грузополучателей'),
    ('perm.dir.partners', 'en', 'Create and edit suppliers and consignees'),
    ('perm.dir.kits', 'ru', 'Заводить состав комплекта вручную'),
    ('perm.dir.kits', 'en', 'Enter kit composition manually'),
    ('perm.excel.sku', 'ru', 'Загружать товары из Excel'),
    ('perm.excel.sku', 'en', 'Import items from Excel'),
    ('perm.excel.packaging', 'ru', 'Загружать упаковки из Excel'),
    ('perm.excel.packaging', 'en', 'Import packagings from Excel'),
    ('perm.view.billing', 'ru', 'Видеть раздел «Биллинг»'),
    ('perm.view.billing', 'en', 'See the Billing section'),
    ('perm.view.services', 'ru', 'Видеть вкладку «Услуги» в документах'),
    ('perm.view.services', 'en', 'See the Services tab in documents'),
    ('perm.admin.users', 'ru', 'Пользователи'),
    ('perm.admin.users', 'en', 'Users'),
    ('perm.admin.roles', 'ru', 'Роли и права'),
    ('perm.admin.roles', 'en', 'Roles and permissions'),
    ('perm.admin.directories', 'ru', 'Общие справочники и настройки клиентов'),
    ('perm.admin.directories', 'en', 'Shared directories and client settings'),
    ('perm.admin.enums', 'ru', 'Перечисления'),
    ('perm.admin.enums', 'en', 'Enumerations'),
    ('perm.admin.texts', 'ru', 'Тексты интерфейса'),
    ('perm.admin.texts', 'en', 'Interface texts'),
    ('perm.admin.logs', 'ru', 'Журналы'),
    ('perm.admin.logs', 'en', 'Logs'),
    ('perm.admin.reports', 'ru', 'Отчёты: каталог и запуски'),
    ('perm.admin.reports', 'en', 'Reports: catalogue and runs'),
    ('perm.admin.integration', 'ru', 'Интеграция'),
    ('perm.admin.integration', 'en', 'Integration'),
    ('role.kind.depositor', 'ru', 'Поклажедатель'),
    ('role.kind.depositor', 'en', 'Depositor'),
    ('role.kind.warehouse', 'ru', 'Склад'),
    ('role.kind.warehouse', 'en', 'Warehouse'),
    ('role.kind.office', 'ru', 'Офис 3PL'),
    ('role.kind.office', 'en', '3PL office'),
    ('admin.button.roles', 'ru', 'Роли'),
    ('admin.button.roles', 'en', 'Roles'),
    ('roles.title.new_role', 'ru', 'Новая роль'),
    ('roles.title.new_role', 'en', 'New role'),
    ('roles.label.code', 'ru', 'Код'),
    ('roles.label.code', 'en', 'Code'),
    ('roles.label.name', 'ru', 'Название ({locale})'),
    ('roles.label.name', 'en', 'Name ({locale})'),
    ('roles.label.kind', 'ru', 'Вид роли'),
    ('roles.label.kind', 'en', 'Role kind'),
    ('roles.hint.kind', 'ru', 'Вид решает, чьи данные человек видит: «Поклажедатель» — ровно одна организация, «Склад» — свои склады, «Офис 3PL» — поклажедатели и склады по доступам.'),
    ('roles.hint.kind', 'en', 'The kind decides whose data a person sees: “Depositor” — exactly one organisation, “Warehouse” — own warehouses, “3PL office” — depositors and warehouses by access.'),
    ('roles.hint.system', 'ru', 'Стандартная роль: её нельзя удалить, вид не меняется.'),
    ('roles.hint.system', 'en', 'Standard role: it cannot be deleted and its kind does not change.'),
    ('roles.hint.admin_all', 'ru', 'У администратора все права, и их не снять: иначе портал остался бы без того, кто раздаёт права.'),
    ('roles.hint.admin_all', 'en', 'The administrator has every permission and it cannot be removed — otherwise nobody could grant permissions.'),
    ('roles.hint.kind_locked', 'ru', 'Вид роли не меняется, пока у неё есть пользователи.'),
    ('roles.hint.kind_locked', 'en', 'The role kind cannot change while the role has users.'),
    ('roles.column.users', 'ru', 'Пользователей'),
    ('roles.column.users', 'en', 'Users'),
    ('roles.column.permissions', 'ru', 'Прав'),
    ('roles.column.permissions', 'en', 'Permissions'),
    ('roles.button.create', 'ru', '+ Создать роль'),
    ('roles.button.create', 'en', '+ Create role'),
    ('roles.button.delete', 'ru', 'Удалить роль'),
    ('roles.button.delete', 'en', 'Delete role'),
    ('roles.message.saved', 'ru', 'Роль сохранена'),
    ('roles.message.saved', 'en', 'Role saved'),
    ('roles.message.deleted', 'ru', 'Роль удалена'),
    ('roles.message.deleted', 'en', 'Role deleted'),
    ('roles.confirm.delete', 'ru', 'Удалить роль «{name}»?'),
    ('roles.confirm.delete', 'en', 'Delete the role “{name}”?'),
    ('audit.object.role', 'ru', 'Роль'),
    ('audit.object.role', 'en', 'Role'),
    ('audit.part.perm', 'ru', 'право «{v}»'),
    ('audit.part.perm', 'en', 'permission “{v}”'),
    ('audit.field.perm_code', 'ru', 'Право'),
    ('audit.field.perm_code', 'en', 'Permission'),
    ('audit.field.role_kind', 'ru', 'Вид роли'),
    ('audit.field.role_kind', 'en', 'Role kind'),
    ('error.role.unknown', 'ru', 'Нет роли «{role}»'),
    ('error.role.unknown', 'en', 'There is no role “{role}”'),
    ('error.role.code_invalid', 'ru', 'Код роли — латиница в нижнем регистре, цифры и «_», начинается с буквы'),
    ('error.role.code_invalid', 'en', 'The role code is lower-case Latin letters, digits and “_”, starting with a letter'),
    ('error.role.code_taken', 'ru', 'Роль с кодом «{role}» уже есть'),
    ('error.role.code_taken', 'en', 'A role with the code “{role}” already exists'),
    ('error.role.name_required', 'ru', 'Укажите название роли'),
    ('error.role.name_required', 'en', 'Enter the role name'),
    ('error.role.kind_unknown', 'ru', 'Неизвестный вид роли'),
    ('error.role.kind_unknown', 'en', 'Unknown role kind'),
    ('error.role.kind_locked', 'ru', 'Вид роли не меняется: у стандартной роли — никогда, у своей — пока у неё есть пользователи'),
    ('error.role.kind_locked', 'en', 'The role kind cannot change: never for a standard role, and for your own — while it has users'),
    ('error.role.permission_unknown', 'ru', 'Неизвестное право «{perm}»'),
    ('error.role.permission_unknown', 'en', 'Unknown permission “{perm}”'),
    ('error.role.admin_fixed', 'ru', 'Права администратора не меняются'),
    ('error.role.admin_fixed', 'en', 'The administrator permissions cannot be changed'),
    ('error.role.system', 'ru', 'Стандартную роль удалить нельзя'),
    ('error.role.system', 'en', 'A standard role cannot be deleted'),
    ('error.role.in_use', 'ru', 'Роль нельзя удалить: у неё есть пользователи ({count})'),
    ('error.role.in_use', 'en', 'The role cannot be deleted: it has users ({count})'),
    ('error.access.permission', 'ru', 'Нет права: {perm}'),
    ('error.access.permission', 'en', 'No permission: {perm}')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- ---------------------------------------------------------------------
-- 2. Роли: вид, стандартные, новая «Кладовщик», «Оператор склада»
-- ---------------------------------------------------------------------
ALTER TABLE enum_user_role
  ADD COLUMN role_kind varchar(20) NOT NULL DEFAULT 'office'
             CHECK (role_kind IN ('depositor', 'warehouse', 'office')),
  ADD COLUMN is_system boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN enum_user_role.role_kind IS
  'вид роли: depositor — одна организация, warehouse — свои склады, office — по доступам (V161)';
COMMENT ON COLUMN enum_user_role.is_system IS 'стандартная роль: не удаляется, вид не меняется (V161)';

UPDATE enum_user_role SET is_system = true,
       role_kind = CASE code WHEN 'depositor' THEN 'depositor' WHEN 'staff' THEN 'warehouse' ELSE 'office' END
 WHERE code IN ('depositor', 'manager', 'staff', 'admin');

UPDATE enum_user_role SET name = 'Warehouse operator' WHERE code = 'staff';
UPDATE enum_text SET name = 'Оператор склада'
 WHERE enum_key = 'enum_user_role'
   AND value_id = (SELECT id::text FROM enum_user_role WHERE code = 'staff')
   AND locale_id = (SELECT locale_id FROM dictionary_locale WHERE code = 'ru');

INSERT INTO enum_user_role (id, code, name, sort_order, is_active, role_kind, is_system)
SELECT next_enum_id('enum_user_role'), 'storekeeper', 'Storekeeper', 35, true, 'warehouse', true
 WHERE NOT EXISTS (SELECT 1 FROM enum_user_role WHERE code = 'storekeeper');
INSERT INTO enum_text (enum_key, value_id, locale_id, name)
SELECT 'enum_user_role', r.id::text, l.locale_id, 'Кладовщик'
  FROM enum_user_role r, dictionary_locale l
 WHERE r.code = 'storekeeper' AND l.code = 'ru'
ON CONFLICT DO NOTHING;
INSERT INTO enum_system_value (enum_key, code) VALUES ('enum_user_role', 'storekeeper')
ON CONFLICT DO NOTHING;

-- роли ведутся своим экраном, а не в «Перечислениях»
ALTER TABLE enum_registry ADD COLUMN own_screen boolean NOT NULL DEFAULT false;
COMMENT ON COLUMN enum_registry.own_screen IS 'перечисление ведётся своим экраном, во вкладке «Перечисления» его нет (V161)';
UPDATE enum_registry SET own_screen = true WHERE enum_key = 'enum_user_role';

-- ---------------------------------------------------------------------
-- 3. Права и права ролей
-- ---------------------------------------------------------------------
CREATE TABLE permission (
  perm_code  varchar(40) PRIMARY KEY,
  group_code varchar(20) NOT NULL CHECK (group_code IN ('documents', 'catalog', 'view', 'admin')),
  text_key   varchar(80) NOT NULL REFERENCES ui_text_key (text_key),
  sort_order integer     NOT NULL
);
COMMENT ON TABLE permission IS 'право доступа; перечень задаёт код — каждое право где-то проверяется (V161)';

CREATE TABLE role_permission (
  role_id   smallint    NOT NULL REFERENCES enum_user_role (id) ON DELETE CASCADE,
  perm_code varchar(40) NOT NULL REFERENCES permission (perm_code),
  PRIMARY KEY (role_id, perm_code)
);
COMMENT ON TABLE role_permission IS 'права роли (V161)';

REVOKE ALL ON permission, role_permission FROM PUBLIC;
GRANT SELECT ON permission, role_permission TO portal_app;

INSERT INTO permission (perm_code, group_code, text_key, sort_order) VALUES
  ('doc.receipts', 'documents', 'perm.doc.receipts', 10),
  ('doc.orders', 'documents', 'perm.doc.orders', 20),
  ('doc.transfers', 'documents', 'perm.doc.transfers', 30),
  ('doc.transport', 'documents', 'perm.doc.transport', 40),
  ('dir.sku', 'catalog', 'perm.dir.sku', 110),
  ('dir.partners', 'catalog', 'perm.dir.partners', 120),
  ('dir.kits', 'catalog', 'perm.dir.kits', 130),
  ('excel.sku', 'catalog', 'perm.excel.sku', 140),
  ('excel.packaging', 'catalog', 'perm.excel.packaging', 150),
  ('view.billing', 'view', 'perm.view.billing', 210),
  ('view.services', 'view', 'perm.view.services', 220),
  ('admin.users', 'admin', 'perm.admin.users', 310),
  ('admin.roles', 'admin', 'perm.admin.roles', 320),
  ('admin.directories', 'admin', 'perm.admin.directories', 330),
  ('admin.enums', 'admin', 'perm.admin.enums', 340),
  ('admin.texts', 'admin', 'perm.admin.texts', 350),
  ('admin.logs', 'admin', 'perm.admin.logs', 360),
  ('admin.reports', 'admin', 'perm.admin.reports', 370),
  ('admin.integration', 'admin', 'perm.admin.integration', 380);

INSERT INTO role_permission (role_id, perm_code)
SELECT r.id, v.perm FROM (VALUES
  ('admin', 'doc.receipts'),
  ('admin', 'doc.orders'),
  ('admin', 'doc.transfers'),
  ('admin', 'doc.transport'),
  ('admin', 'dir.sku'),
  ('admin', 'dir.partners'),
  ('admin', 'dir.kits'),
  ('admin', 'excel.sku'),
  ('admin', 'excel.packaging'),
  ('admin', 'view.billing'),
  ('admin', 'view.services'),
  ('admin', 'admin.users'),
  ('admin', 'admin.roles'),
  ('admin', 'admin.directories'),
  ('admin', 'admin.enums'),
  ('admin', 'admin.texts'),
  ('admin', 'admin.logs'),
  ('admin', 'admin.reports'),
  ('admin', 'admin.integration'),
  ('manager', 'doc.receipts'),
  ('manager', 'doc.orders'),
  ('manager', 'doc.transfers'),
  ('manager', 'doc.transport'),
  ('manager', 'dir.sku'),
  ('manager', 'dir.partners'),
  ('manager', 'excel.sku'),
  ('manager', 'excel.packaging'),
  ('manager', 'view.billing'),
  ('manager', 'view.services'),
  ('depositor', 'doc.receipts'),
  ('depositor', 'doc.orders'),
  ('depositor', 'doc.transfers'),
  ('depositor', 'doc.transport'),
  ('depositor', 'dir.sku'),
  ('depositor', 'dir.partners'),
  ('depositor', 'excel.sku'),
  ('depositor', 'excel.packaging'),
  ('depositor', 'view.billing'),
  ('depositor', 'view.services'),
  ('staff', 'doc.receipts'),
  ('staff', 'doc.orders'),
  ('staff', 'doc.transfers'),
  ('staff', 'doc.transport'),
  ('staff', 'dir.sku'),
  ('staff', 'dir.partners'),
  ('staff', 'excel.sku'),
  ('staff', 'excel.packaging'),
  ('staff', 'view.billing'),
  ('staff', 'view.services'),
  ('staff', 'dir.kits'),
  ('storekeeper', 'view.billing'),
  ('storekeeper', 'view.services')
) AS v(role_code, perm)
JOIN enum_user_role r ON r.code = v.role_code;

-- ---------------------------------------------------------------------
-- 4. Личные галочки — в роль. Снимок прежних — для сверки
-- ---------------------------------------------------------------------
-- Человек может ровно то, что даёт роль (решение заказчика). Чьи галочки
-- отличались от прав роли, видно запросом:
--   SELECT * FROM dbo.user_settings_before_roles_diff;
CREATE TABLE user_settings_before_roles AS
SELECT u.login, r.code AS role_code, s.hide_billing_tab, s.hide_services_tab,
       s.can_create_receipts, s.can_create_orders, s.can_create_transfers,
       s.can_upload_sku_excel, s.can_upload_packaging_excel, s.can_edit_transport
  FROM user_settings s
  JOIN app_user u ON u.user_id = s.user_id
  JOIN enum_user_role r ON r.id = u.role_id;
COMMENT ON TABLE user_settings_before_roles IS
  'личные галочки людей до перехода на права ролей (V161); только для сверки, портал её не читает';

CREATE VIEW user_settings_before_roles_diff AS
SELECT b.login, b.role_code, x.setting, x.was AS personal, y.by_role
  FROM user_settings_before_roles b
  JOIN enum_user_role r ON r.code = b.role_code
  CROSS JOIN LATERAL (VALUES
    ('view.billing',    NOT COALESCE(b.hide_billing_tab, false)),
    ('view.services',   NOT COALESCE(b.hide_services_tab, false)),
    ('doc.receipts',    COALESCE(b.can_create_receipts, true)),
    ('doc.orders',      COALESCE(b.can_create_orders, true)),
    ('doc.transfers',   COALESCE(b.can_create_transfers, true)),
    ('excel.sku',       COALESCE(b.can_upload_sku_excel, true)),
    ('excel.packaging', COALESCE(b.can_upload_packaging_excel, true)),
    ('doc.transport',   COALESCE(b.can_edit_transport, true))
  ) AS x(setting, was)
  CROSS JOIN LATERAL (SELECT EXISTS (SELECT 1 FROM role_permission p
                                      WHERE p.role_id = r.id AND p.perm_code = x.setting) AS by_role) y
 WHERE x.was IS DISTINCT FROM y.by_role;
COMMENT ON VIEW user_settings_before_roles_diff IS
  'у кого личная галочка отличалась от права роли при переходе (V161)';
REVOKE ALL ON user_settings_before_roles, user_settings_before_roles_diff FROM PUBLIC;

-- журнал больше не знает user_settings
DELETE FROM audit_field WHERE source_table = 'user_settings';
DELETE FROM audit_section_table WHERE source_table = 'user_settings';
DELETE FROM ui_text_key k WHERE k.text_key IN (
  'audit.field.hide_billing_tab', 'audit.field.hide_services_tab', 'audit.field.can_create_receipts',
  'audit.field.can_create_orders', 'audit.field.can_create_transfers', 'audit.field.can_upload_sku_excel',
  'audit.field.can_upload_packaging_excel', 'audit.field.can_edit_transport')
  AND NOT EXISTS (SELECT 1 FROM audit_field f WHERE f.text_key = k.text_key);

-- функции, которые писали и читали галочки
DROP FUNCTION admin_save_user(uuid, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean, boolean);
CREATE FUNCTION admin_save_user(p_user_id uuid, p_is_active boolean)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $save$
  UPDATE app_user SET is_active = p_is_active
   WHERE user_id = p_user_id AND is_active IS DISTINCT FROM p_is_active
$save$;
REVOKE EXECUTE ON FUNCTION admin_save_user(uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_save_user(uuid, boolean) TO portal_app;

CREATE OR REPLACE FUNCTION admin_create_user(p_login text, p_full_name text, p_role_code text, p_position text,
                                             p_organization text, p_phone text, p_password_hash text)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $create$
DECLARE
  v_role_id smallint;
  v_user_id uuid;
BEGIN
  SELECT id INTO v_role_id FROM enum_user_role WHERE code = p_role_code AND is_active;
  IF v_role_id IS NULL THEN
    RAISE EXCEPTION 'Неизвестная роль: %', p_role_code;
  END IF;
  INSERT INTO app_user (login, password_hash, full_name, role_id, position,
                        organization, phone, is_active, must_change_password,
                        password_changed_at)
  VALUES (btrim(p_login), p_password_hash, btrim(p_full_name), v_role_id,
          nullif(btrim(coalesce(p_position, '')), ''),
          nullif(btrim(coalesce(p_organization, '')), ''),
          nullif(btrim(coalesce(p_phone, '')), ''),
          true, true, now())
  RETURNING user_id INTO v_user_id;
  RETURN v_user_id;
END;
$create$;

-- «Скопировать настройки» — теперь только колонки: права даёт роль
CREATE OR REPLACE FUNCTION user_settings_copy(p_from uuid, p_to uuid)
RETURNS void
LANGUAGE plpgsql
SET search_path = dbo
AS $copy$
BEGIN
  IF p_from = p_to THEN
    RETURN;
  END IF;
  -- Колонки переносятся целиком: и выбор, и порядок. Прежний выбор
  -- получателя стирается, иначе получилась бы смесь двух раскладок.
  DELETE FROM user_table_column WHERE user_id = p_to;
  INSERT INTO user_table_column (user_id, table_key, column_id, sort_order)
  SELECT p_to, table_key, column_id, sort_order
  FROM user_table_column WHERE user_id = p_from;
END;
$copy$;

DROP FUNCTION admin_users();
CREATE FUNCTION admin_users()
RETURNS TABLE(user_id text, login character varying, full_name character varying, role_code character varying,
              role_name character varying, role_kind character varying, user_position character varying,
              organization character varying, phone character varying, is_active boolean,
              must_change_password boolean, last_login_at timestamp without time zone,
              password_changed_at timestamp with time zone, all_depositors boolean, all_warehouses boolean,
              depositor_codes text, depositor_names text, warehouse_names text,
              user_status_code character varying, user_status_name character varying)
LANGUAGE sql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $users$
  SELECT u.user_id::text, u.login, u.full_name, r.code, enum_name('enum_user_role', r.id::text, r.name)::varchar,
         r.role_kind, u.position, u.organization, u.phone, u.is_active, u.must_change_password,
         u.last_login_at, u.password_changed_at,
         u.all_depositors AND r.role_kind <> 'depositor', u.all_warehouses,
         COALESCE((SELECT string_agg(d.code, ', ' ORDER BY d.code)
                     FROM user_depositor_access a
                     JOIN depositor d ON d.depositor_id = a.depositor_id
                    WHERE a.user_id = u.user_id), ''),
         COALESCE((SELECT string_agg(d.org_name, ', ' ORDER BY d.org_name)
                     FROM user_depositor_access a
                     JOIN depositor d ON d.depositor_id = a.depositor_id
                    WHERE a.user_id = u.user_id), ''),
         COALESCE((SELECT string_agg(w.name, ', ' ORDER BY w.name)
                     FROM user_warehouse_access a
                     JOIN warehouse w ON w.warehouse_id = a.warehouse_id
                    WHERE a.user_id = u.user_id), ''),
         us.code,
         enum_name('enum_user_status', us.id::text, us.name)::varchar
    FROM app_user u
    LEFT JOIN enum_user_status us ON us.code = user_status_code(u.is_active, u.must_change_password)
    LEFT JOIN enum_user_role r ON r.id = u.role_id
   ORDER BY r.sort_order, u.full_name
$users$;
REVOKE EXECUTE ON FUNCTION admin_users() FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_users() TO portal_app;

DROP TABLE user_settings;

-- ---------------------------------------------------------------------
-- 5. Вид роли вместо кода
-- ---------------------------------------------------------------------
CREATE OR REPLACE FUNCTION admin_set_user_scope(p_user_id uuid, p_all_depositors boolean, p_all_warehouses boolean)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $scope$
  UPDATE app_user u
     SET all_depositors = p_all_depositors
                          AND NOT EXISTS (SELECT 1 FROM enum_user_role r
                                           WHERE r.id = u.role_id AND r.role_kind = 'depositor'),
         all_warehouses = p_all_warehouses
   WHERE u.user_id = p_user_id
$scope$;

CREATE OR REPLACE FUNCTION depositors_for_user(p_login text)
RETURNS TABLE(depositor_id uuid, code character varying, org_name character varying, contract_number character varying)
LANGUAGE sql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $deps$
  SELECT d.depositor_id, d.code, d.org_name, d.contract_number
    FROM app_user u
    JOIN enum_user_role r ON r.id = u.role_id
    JOIN depositor d ON (
          (u.all_depositors AND r.role_kind <> 'depositor' AND d.is_active IS DISTINCT FROM false)
       OR EXISTS (SELECT 1 FROM user_depositor_access a
                   WHERE a.user_id = u.user_id AND a.depositor_id = d.depositor_id))
   WHERE u.login = p_login
     AND u.is_active                      -- §6.2: заблокированный не видит ничего
   ORDER BY d.org_name
$deps$;

-- ---------------------------------------------------------------------
-- 6. Права вошедшего
-- ---------------------------------------------------------------------
-- Права и вид роли — по базе на каждом запросе: роль и её права могли
-- поменять после входа, и старый сеанс этого не переживает.
CREATE FUNCTION user_permissions(p_login text)
RETURNS text[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $perms$
  SELECT COALESCE(array_agg(p.perm_code ORDER BY p.perm_code), '{}')
    FROM app_user u
    JOIN role_permission p ON p.role_id = u.role_id
   WHERE lower(u.login) = lower(p_login) AND u.is_active
$perms$;

CREATE FUNCTION user_has_permission(p_login text, p_perm text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $has$
  SELECT EXISTS (SELECT 1 FROM app_user u
                   JOIN role_permission p ON p.role_id = u.role_id AND p.perm_code = p_perm
                  WHERE lower(u.login) = lower(p_login) AND u.is_active)
$has$;

CREATE FUNCTION auth_role_kind_by_login(p_login text)
RETURNS varchar
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $kind$
  SELECT r.role_kind FROM app_user u JOIN enum_user_role r ON r.id = u.role_id
   WHERE lower(u.login) = lower(p_login) AND u.is_active
$kind$;

REVOKE EXECUTE ON FUNCTION user_permissions(text), user_has_permission(text, text),
  auth_role_kind_by_login(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION user_permissions(text), user_has_permission(text, text),
  auth_role_kind_by_login(text) TO portal_app;

-- ---------------------------------------------------------------------
-- 7. Администратор: роли
-- ---------------------------------------------------------------------
-- прежняя (V18) отдавала код и имя — новая отдаёт их же и сверх того
DROP FUNCTION admin_roles();
CREATE FUNCTION admin_roles()
RETURNS TABLE (role_id smallint, code text, name text, base_name text, role_kind text, is_system boolean,
               users bigint, permissions text[])
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $roles$
  SELECT r.id, r.code::text, enum_name('enum_user_role', r.id::text, r.name)::text, r.name::text,
         r.role_kind::text, r.is_system,
         (SELECT count(*) FROM app_user u WHERE u.role_id = r.id),
         COALESCE((SELECT array_agg(p.perm_code ORDER BY p.perm_code) FROM role_permission p WHERE p.role_id = r.id), '{}')
    FROM enum_user_role r
   WHERE COALESCE(r.is_active, true)
   ORDER BY r.sort_order NULLS LAST, r.id
$roles$;

-- Создать или сохранить роль. Проверки с понятными отказами — в службе
-- портала; здесь — последний рубеж.
CREATE FUNCTION admin_role_save(p_code text, p_name text, p_kind text, p_perms text[])
RETURNS smallint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $save$
DECLARE
  v_id     smallint;
  v_system boolean;
  v_kind   text;
BEGIN
  SELECT id, is_system, role_kind INTO v_id, v_system, v_kind FROM enum_user_role WHERE code = p_code;
  IF v_id IS NULL THEN
    v_id := next_enum_id('enum_user_role');
    INSERT INTO enum_user_role (id, code, name, sort_order, is_active, role_kind, is_system)
    VALUES (v_id, p_code, btrim(p_name), 100 + v_id, true, p_kind, false);
  ELSE
    IF p_kind IS DISTINCT FROM v_kind
       AND (v_system OR EXISTS (SELECT 1 FROM app_user WHERE role_id = v_id)) THEN
      RAISE EXCEPTION 'role kind locked: %', p_code;
    END IF;
    UPDATE enum_user_role SET name = btrim(p_name), role_kind = p_kind
     WHERE id = v_id AND (name IS DISTINCT FROM btrim(p_name) OR role_kind IS DISTINCT FROM p_kind);
  END IF;
  IF p_code = 'admin' THEN
    RETURN v_id;   -- права администратора не меняются: у него все
  END IF;
  DELETE FROM role_permission WHERE role_id = v_id AND perm_code <> ALL (COALESCE(p_perms, '{}'));
  INSERT INTO role_permission (role_id, perm_code)
  SELECT v_id, x FROM unnest(COALESCE(p_perms, '{}')) x
  ON CONFLICT DO NOTHING;
  RETURN v_id;
END
$save$;

CREATE FUNCTION admin_role_delete(p_code text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $del$
DECLARE
  v_id smallint;
BEGIN
  SELECT id INTO v_id FROM enum_user_role WHERE code = p_code AND NOT is_system;
  IF v_id IS NULL OR EXISTS (SELECT 1 FROM app_user WHERE role_id = v_id) THEN
    RAISE EXCEPTION 'role cannot be deleted: %', p_code;
  END IF;
  DELETE FROM enum_text WHERE enum_key = 'enum_user_role' AND value_id = v_id::text;
  DELETE FROM enum_user_role WHERE id = v_id;
END
$del$;

REVOKE EXECUTE ON FUNCTION admin_roles(), admin_role_save(text, text, text, text[]),
  admin_role_delete(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION admin_roles(), admin_role_save(text, text, text, text[]),
  admin_role_delete(text) TO portal_app;

-- Новое право в коде добавляется миграцией — вместе со строкой
-- role_permission для admin: его права экран не меняет.

-- ---------------------------------------------------------------------
-- 8. Журнал: права роли — у роли, раздел «Пользователи и доступы»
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
    WHEN 'user_depositor_access', 'user_warehouse_access' THEN
      v_type := 'app_user'; v_id := r ->> 'user_id';
      SELECT login INTO v_label FROM app_user WHERE user_id = (r ->> 'user_id')::uuid;
      IF v_label IS NULL THEN RETURN NULL; END IF;   -- пользователя удаляют целиком
      -- доступ — по строке на поклажедателя или склад: сохранение «удалить
      -- всё — вставить заново» сводится тогда к тому, что добавили и убрали
      v_part := CASE TG_TABLE_NAME WHEN 'user_depositor_access' THEN 'depositors:' || (r ->> 'depositor_id')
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
    -- Роль (V161): своё название и вид — у роли, а не у перечисления
    WHEN 'enum_user_role' THEN
      v_type := 'role'; v_id := r ->> 'code'; v_label := r ->> 'code';
    -- Права роли (V161): у роли, часть — право
    WHEN 'role_permission' THEN
      v_type := 'role';
      SELECT code INTO v_label FROM enum_user_role WHERE id = (r ->> 'role_id')::smallint;
      IF v_label IS NULL THEN RETURN NULL; END IF;   -- роль удаляют целиком
      v_id := v_label;
      v_part := 'perm:' || (r ->> 'perm_code');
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
  'триггер журнала действий (V116, V117, V148, V151, V158, V160; V161: роли и права ролей)';

CREATE TRIGGER audit AFTER INSERT OR UPDATE OR DELETE ON role_permission
  FOR EACH ROW EXECUTE FUNCTION audit_row();

INSERT INTO audit_field (source_table, column_name, kind, text_key, sort_order) VALUES
  ('role_permission', 'role_id',   'skip', NULL, 1),
  ('role_permission', 'perm_code', 'uikey:perm.', 'audit.field.perm_code', 2),
  ('enum_user_role',  'role_kind', 'uikey:role.kind.', 'audit.field.role_kind', 6),
  ('enum_user_role',  'is_system', 'skip', NULL, 7);

INSERT INTO audit_section_table (source_table, section_code) VALUES ('role_permission', 'users');
-- роль — в «Пользователях и доступах», а не в перечислениях
UPDATE audit_section_table SET section_code = 'users' WHERE source_table = 'enum_user_role';

-- ---------------------------------------------------------------------
-- 9. Карточка пользователя: права роли вместо личных галочек
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('admin.title.role_rights',  'admin', 'title', 'admin', 'карточка пользователя: права роли (V161)'),
  ('admin.hint.role_rights',   'admin', 'hint',  'admin', 'карточка пользователя: права даёт роль (V161)'),
  ('admin.text.no_role_rights','admin', 'text',  'admin', 'карточка пользователя: у роли нет прав (V161)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('admin.title.role_rights', 'ru', 'Что может (права роли)'),
    ('admin.title.role_rights', 'en', 'What the user can do (role permissions)'),
    ('admin.hint.role_rights', 'ru', 'Человек может ровно то, что даёт его роль. Права правятся на вкладке «Роли».'),
    ('admin.hint.role_rights', 'en', 'A user can do exactly what the role allows. Permissions are edited on the Roles tab.'),
    ('admin.text.no_role_rights', 'ru', 'У роли нет прав — только просмотр.'),
    ('admin.text.no_role_rights', 'en', 'The role has no permissions — viewing only.')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- личных галочек в карточке больше нет — их подписи тоже
DELETE FROM ui_text_key WHERE text_key IN (
  'admin.text.menu_visibility', 'admin.text.show_the_services_tab_in_documents',
  'admin.text.show_the_billing_section', 'admin.text.allow_creating_receipts',
  'admin.text.allow_creating_shipment_orders', 'admin.text.allow_creating_transfers',
  'admin.text.allow_importing_products_from_exce', 'admin.text.allow_importing_packaging_from_exc',
  'admin.text.allow_editing_transport_details');

-- копирование настроек переносит теперь только колонки: права — у роли
UPDATE ui_text t SET value = v.value
  FROM (VALUES
    ('ru', 'Перенесутся выбранные колонки таблиц. Права даёт роль, а роль и доступы к поклажедателям и складам не копируются — их выдают отдельно и осознанно.'),
    ('en', 'The chosen table columns are transferred. Permissions come with the role; the role and the access to depositors and warehouses are not copied — those are granted separately and deliberately.')
  ) AS v(code, value), dictionary_locale l
 WHERE l.code = v.code AND t.locale_id = l.locale_id
   AND t.text_key = 'admin.hint.what_copy_settings_transfers';

-- отказы называли роли списком — теперь решает право роли
UPDATE ui_text t SET value = v.value
  FROM (VALUES
    ('error.access.sku', 'ru', 'Ваша роль не даёт права вести справочник товаров'),
    ('error.access.sku', 'en', 'Your role does not allow editing the product catalogue'),
    ('error.access.partners', 'ru', 'Ваша роль не даёт права вести справочники контрагентов'),
    ('error.access.partners', 'en', 'Your role does not allow editing the partner directories'),
    ('error.kit.forbidden', 'ru', 'Ваша роль не даёт права задавать состав комплекта'),
    ('error.kit.forbidden', 'en', 'Your role does not allow setting a kit composition')
  ) AS v(text_key, code, value), dictionary_locale l
 WHERE l.code = v.code AND t.locale_id = l.locale_id AND t.text_key = v.text_key;

-- строка режима под шапкой — для любой роли вида «Склад»: кладовщик теперь отдельная роль
UPDATE ui_text t SET value = v.value
  FROM (VALUES
    ('ru', 'Склад: доступны склады, на которые выдан доступ'),
    ('en', 'Warehouse: only granted warehouses are available')
  ) AS v(code, value), dictionary_locale l
 WHERE l.code = v.code AND t.locale_id = l.locale_id
   AND t.text_key = 'auth.text.warehouse_staff_mode_only_granted';

-- тексты убранных экранов «Доступы сотрудников склада» (V110): ссылок нет
DELETE FROM ui_text_key WHERE text_key IN ('admin.text.no_warehouse_staff_defined', 'admin.button.back_to_staff_access');
