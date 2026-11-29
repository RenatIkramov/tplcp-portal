SET search_path = dbo;

-- =====================================================================
-- V162. «Пользователи» в личном кабинете; «Администратор поклажедателя»
-- =====================================================================
-- Решения заказчика 27.11.2026 (документ «Ролевая модель — решение»,
-- пункты 5, 7–10):
--   * право «Пользователи своей компании» (users.company) — для ролей
--     вида «Поклажедатель»: блокировать, разблокировать и выдавать
--     временный пароль людям с ролью вида «Поклажедатель» той же
--     организации;
--   * право «Пользователи своего склада» (users.warehouse) — для ролей
--     вида «Склад»: то же людям с ролью вида «Склад», у которых все их
--     склады входят в склады оператора. Людей с «все склады» оператор
--     не трогает;
--   * равных можно, себя — нельзя;
--   * новая стандартная роль «Администратор поклажедателя»
--     (depositor_admin): права поклажедателя плюс users.company;
--     оператор склада получает users.warehouse.
-- Заводят людей и меняют им роль по-прежнему только в администрировании.
--
-- У права появился вид роли, к которому оно относится (permission.role_kind):
-- право «своей компании» у складской роли ничего бы не делало, а галочка,
-- которая ничего не делает, хуже её отсутствия. Экран «Роли» такие права
-- для другого вида не предлагает, сервер не сохраняет.

-- ---------------------------------------------------------------------
-- 1. Тексты
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('perm.group.users', 'admin', 'text', 'admin', 'группа прав (V162)'),
  ('perm.users.company', 'admin', 'text', 'admin', 'право доступа (V162)'),
  ('perm.users.warehouse', 'admin', 'text', 'admin', 'право доступа (V162)'),
  ('roles.hint.perm_kind', 'admin', 'hint', 'admin', 'экран «Роли»: право только для вида роли (V162)'),
  ('error.role.permission_kind', 'server', 'message', 'admin', 'право не для этого вида роли (V162)'),
  ('profile.button.profile', 'profile', 'button', 'profile', 'кабинет: вкладка «Профиль» (V162)'),
  ('profile.button.users', 'profile', 'button', 'profile', 'кабинет: вкладка «Пользователи» (V162)'),
  ('team.hint.company', 'profile', 'hint', 'profile', 'кабинет, «Пользователи»: кем управляет администратор поклажедателя (V162)'),
  ('team.hint.warehouse', 'profile', 'hint', 'profile', 'кабинет, «Пользователи»: кем управляет оператор склада (V162)'),
  ('team.text.none', 'profile', 'text', 'profile', 'кабинет, «Пользователи»: никого нет (V162)'),
  ('team.column.warehouses', 'profile', 'column', 'profile', 'кабинет, «Пользователи»: склады человека (V162)'),
  ('team.button.block', 'profile', 'button', 'profile', 'кабинет, «Пользователи» (V162)'),
  ('team.button.unblock', 'profile', 'button', 'profile', 'кабинет, «Пользователи» (V162)'),
  ('team.button.password', 'profile', 'button', 'profile', 'кабинет, «Пользователи» (V162)'),
  ('team.confirm.block', 'profile', 'button', 'profile', 'кабинет, «Пользователи»: второе нажатие (V162)'),
  ('team.message.blocked', 'profile', 'message', 'profile', 'кабинет, «Пользователи» (V162)'),
  ('team.message.unblocked', 'profile', 'message', 'profile', 'кабинет, «Пользователи» (V162)'),
  ('team.text.password_issued', 'profile', 'text', 'profile', 'кабинет, «Пользователи»: выданный пароль (V162)'),
  ('error.team.not_yours', 'server', 'message', 'profile', 'кабинет, «Пользователи»: чужой человек (V162)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('perm.group.users', 'ru', 'Пользователи'),
    ('perm.group.users', 'en', 'Users'),
    ('perm.users.company', 'ru', 'Пользователи своей компании: блокировать и выдавать временный пароль'),
    ('perm.users.company', 'en', 'Users of own company: block and issue a temporary password'),
    ('perm.users.warehouse', 'ru', 'Пользователи своего склада: блокировать и выдавать временный пароль'),
    ('perm.users.warehouse', 'en', 'Users of own warehouse: block and issue a temporary password'),
    ('roles.hint.perm_kind', 'ru', 'только для роли вида «{kind}»'),
    ('roles.hint.perm_kind', 'en', 'only for a role of the “{kind}” kind'),
    ('error.role.permission_kind', 'ru', 'Право «{perm}» — только для роли вида «{kind}»'),
    ('error.role.permission_kind', 'en', 'The permission “{perm}” is only for a role of the “{kind}” kind'),
    ('profile.button.profile', 'ru', 'Профиль'),
    ('profile.button.profile', 'en', 'Profile'),
    ('profile.button.users', 'ru', 'Пользователи'),
    ('profile.button.users', 'en', 'Users'),
    ('team.hint.company', 'ru', 'Пользователи вашей компании. Здесь их можно заблокировать, разблокировать и выдать им временный пароль. Завести пользователя или сменить ему роль может администратор портала.'),
    ('team.hint.company', 'en', 'Users of your company. Here you can block and unblock them and issue a temporary password. Creating a user or changing a role is done by the portal administrator.'),
    ('team.hint.warehouse', 'ru', 'Пользователи ваших складов. Здесь их можно заблокировать, разблокировать и выдать им временный пароль. Завести пользователя или сменить ему роль может администратор портала.'),
    ('team.hint.warehouse', 'en', 'Users of your warehouses. Here you can block and unblock them and issue a temporary password. Creating a user or changing a role is done by the portal administrator.'),
    ('team.text.none', 'ru', 'Других пользователей, которыми вы можете управлять, нет.'),
    ('team.text.none', 'en', 'There are no other users you can manage.'),
    ('team.column.warehouses', 'ru', 'Склады'),
    ('team.column.warehouses', 'en', 'Warehouses'),
    ('team.button.block', 'ru', 'Заблокировать'),
    ('team.button.block', 'en', 'Block'),
    ('team.button.unblock', 'ru', 'Разблокировать'),
    ('team.button.unblock', 'en', 'Unblock'),
    ('team.button.password', 'ru', 'Выдать временный пароль'),
    ('team.button.password', 'en', 'Issue a temporary password'),
    ('team.confirm.block', 'ru', 'Точно заблокировать?'),
    ('team.confirm.block', 'en', 'Block for sure?'),
    ('team.message.blocked', 'ru', '{name} заблокирован(а)'),
    ('team.message.blocked', 'en', '{name} is blocked'),
    ('team.message.unblocked', 'ru', '{name} разблокирован(а)'),
    ('team.message.unblocked', 'en', '{name} is unblocked'),
    ('team.text.password_issued', 'ru', 'Временный пароль для {login}: {password} — передайте его человеку, при входе портал попросит сменить. Больше пароль не покажется.'),
    ('team.text.password_issued', 'en', 'Temporary password for {login}: {password} — pass it on; the portal will ask to change it at sign-in. It will not be shown again.'),
    ('error.team.not_yours', 'ru', 'Этим пользователем вы управлять не можете'),
    ('error.team.not_yours', 'en', 'You cannot manage this user')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- ---------------------------------------------------------------------
-- 2. Права: вид роли у права, два новых права
-- ---------------------------------------------------------------------
ALTER TABLE permission DROP CONSTRAINT permission_group_code_check;
ALTER TABLE permission ADD CONSTRAINT permission_group_code_check
  CHECK (group_code IN ('documents', 'catalog', 'view', 'users', 'admin'));

ALTER TABLE permission ADD COLUMN role_kind varchar(20)
  CHECK (role_kind IN ('depositor', 'warehouse', 'office'));
COMMENT ON COLUMN permission.role_kind IS
  'право действует только у роли этого вида; пусто — у любой (V162)';

INSERT INTO permission (perm_code, group_code, text_key, sort_order, role_kind) VALUES
  ('users.company', 'users', 'perm.users.company', 260, 'depositor'),
  ('users.warehouse', 'users', 'perm.users.warehouse', 270, 'warehouse');

-- у администратора — все права (его права экран не меняет)
INSERT INTO role_permission (role_id, perm_code)
SELECT r.id, p.perm_code FROM enum_user_role r, permission p
 WHERE r.code = 'admin' AND p.perm_code IN ('users.company', 'users.warehouse');

INSERT INTO role_permission (role_id, perm_code)
SELECT r.id, 'users.warehouse' FROM enum_user_role r WHERE r.code = 'staff';

-- ---------------------------------------------------------------------
-- 3. Роль «Администратор поклажедателя»
-- ---------------------------------------------------------------------
INSERT INTO enum_user_role (id, code, name, sort_order, is_active, role_kind, is_system)
SELECT next_enum_id('enum_user_role'), 'depositor_admin', 'Depositor administrator', 15, true, 'depositor', true
 WHERE NOT EXISTS (SELECT 1 FROM enum_user_role WHERE code = 'depositor_admin');
INSERT INTO enum_text (enum_key, value_id, locale_id, name)
SELECT 'enum_user_role', r.id::text, l.locale_id, 'Администратор поклажедателя'
  FROM enum_user_role r, dictionary_locale l
 WHERE r.code = 'depositor_admin' AND l.code = 'ru'
ON CONFLICT DO NOTHING;
INSERT INTO enum_system_value (enum_key, code) VALUES ('enum_user_role', 'depositor_admin')
ON CONFLICT DO NOTHING;

-- права поклажедателя (как они стоят сейчас) плюс «своей компании»
INSERT INTO role_permission (role_id, perm_code)
SELECT a.id, p.perm_code
  FROM enum_user_role a
  JOIN enum_user_role d ON d.code = 'depositor'
  JOIN role_permission p ON p.role_id = d.id
 WHERE a.code = 'depositor_admin'
UNION
SELECT a.id, 'users.company' FROM enum_user_role a WHERE a.code = 'depositor_admin'
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- 4. Кем человек вправе управлять
-- ---------------------------------------------------------------------
-- Одно правило на список и на каждое действие: экран показывает ровно
-- тех, с кем сервер даст что-то сделать.
CREATE FUNCTION team_can_manage(p_actor text, p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $can$
  SELECT EXISTS (
    SELECT 1
      FROM app_user a
      JOIN enum_user_role ar ON ar.id = a.role_id
      JOIN app_user t ON t.user_id = p_user AND t.user_id <> a.user_id      -- себя — нельзя
      JOIN enum_user_role tr ON tr.id = t.role_id
     WHERE lower(a.login) = lower(p_actor) AND a.is_active
       AND (
         -- своей компании: та же организация, роль вида «Поклажедатель»
         (ar.role_kind = 'depositor' AND tr.role_kind = 'depositor'
          AND EXISTS (SELECT 1 FROM role_permission p
                       WHERE p.role_id = a.role_id AND p.perm_code = 'users.company')
          AND EXISTS (SELECT 1 FROM user_depositor_access x
                        JOIN user_depositor_access y ON y.depositor_id = x.depositor_id
                       WHERE x.user_id = a.user_id AND y.user_id = t.user_id))
         OR
         -- своего склада: роль вида «Склад», склады выданы списком
         -- и все входят в склады оператора
         (ar.role_kind = 'warehouse' AND tr.role_kind = 'warehouse'
          AND EXISTS (SELECT 1 FROM role_permission p
                       WHERE p.role_id = a.role_id AND p.perm_code = 'users.warehouse')
          AND NOT t.all_warehouses
          AND EXISTS (SELECT 1 FROM user_warehouse_access y WHERE y.user_id = t.user_id)
          AND (a.all_warehouses
               OR NOT EXISTS (SELECT 1 FROM user_warehouse_access y
                               WHERE y.user_id = t.user_id
                                 AND NOT EXISTS (SELECT 1 FROM user_warehouse_access x
                                                  WHERE x.user_id = a.user_id
                                                    AND x.warehouse_id = y.warehouse_id))))
       ))
$can$;

CREATE FUNCTION team_users(p_actor text)
RETURNS TABLE(user_id text, login character varying, full_name character varying,
              user_position character varying, role_name character varying, is_active boolean,
              must_change_password boolean, last_login_at timestamp without time zone,
              warehouse_names text, user_status_code character varying, user_status_name character varying)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $team$
  SELECT t.user_id::text, t.login, t.full_name, t.position,
         enum_name('enum_user_role', r.id::text, r.name)::varchar,
         t.is_active, t.must_change_password, t.last_login_at,
         COALESCE((SELECT string_agg(w.name, ', ' ORDER BY w.name)
                     FROM user_warehouse_access a
                     JOIN warehouse w ON w.warehouse_id = a.warehouse_id
                    WHERE a.user_id = t.user_id), ''),
         us.code,
         enum_name('enum_user_status', us.id::text, us.name)::varchar
    FROM app_user t
    JOIN enum_user_role r ON r.id = t.role_id
    LEFT JOIN enum_user_status us ON us.code = user_status_code(t.is_active, t.must_change_password)
   WHERE team_can_manage(p_actor, t.user_id)
   ORDER BY t.full_name, t.login
$team$;

-- Блокировка и разблокировка. Чужого человека функция не тронет, даже если
-- проверку в приложении обойдут.
CREATE FUNCTION team_set_active(p_actor text, p_user uuid, p_active boolean)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $active$
BEGIN
  IF NOT team_can_manage(p_actor, p_user) THEN
    RAISE EXCEPTION 'user % is not managed by %', p_user, p_actor;
  END IF;
  UPDATE app_user SET is_active = p_active
   WHERE user_id = p_user AND is_active IS DISTINCT FROM p_active;
END
$active$;

REVOKE EXECUTE ON FUNCTION team_can_manage(text, uuid), team_users(text),
  team_set_active(text, uuid, boolean) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION team_can_manage(text, uuid), team_users(text),
  team_set_active(text, uuid, boolean) TO portal_app;
