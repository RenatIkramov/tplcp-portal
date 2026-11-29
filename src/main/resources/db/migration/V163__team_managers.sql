SET search_path = dbo;

-- =====================================================================
-- V163. Менеджер, начальник отдела продаж и оператор склада заводят людей
-- =====================================================================
-- Решения заказчика 28.11.2026 (документ «Ролевая модель — решение»):
--   * менеджер оператора — люди своих клиентов (роли вида «Поклажедатель»,
--     включая администратора поклажедателя): заблокировать, разблокировать,
--     выдать временный пароль и завести нового в роль вида «Поклажедатель»
--     для одного из своих клиентов; право users.clients;
--   * оператор склада — то же для своих складов, заводит в роль вида
--     «Склад» на своих складах; было users.warehouse, добавилось заведение;
--   * новая стандартная роль «Начальник отдела продаж» (старший
--     менеджер, sales_head): всё, что умеет менеджер, плюс учётки всех
--     менеджеров и всех поклажедателей (включая администраторов
--     поклажедателя); право users.managers;
--   * заводить людей — отдельное право users.create: действует вместе
--     с правом «кем управляю» и только в его круге. Администратору
--     поклажедателя его не дали (решение 27.11.2026: заводит не он);
--   * при заведении можно выбрать любую роль своего вида (свои роли
--     администратора тоже).
-- «Менеджер» для начальника — человек с ролью вида «Офис 3PL», у которой
-- нет прав администрирования и права users.managers: начальник не
-- управляет ни администраторами, ни другими начальниками.
-- Анкету, роль и доступы уже заведённого человека по-прежнему меняет
-- только администратор портала.

-- ---------------------------------------------------------------------
-- 1. Тексты
-- ---------------------------------------------------------------------
INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('perm.users.clients', 'admin', 'text', 'admin', 'право доступа (V163)'),
  ('perm.users.managers', 'admin', 'text', 'admin', 'право доступа (V163)'),
  ('perm.users.create', 'admin', 'text', 'admin', 'право доступа (V163)'),
  ('team.hint.clients', 'profile', 'hint', 'profile', 'кабинет, «Пользователи»: кем управляет менеджер (V163)'),
  ('team.hint.managers', 'profile', 'hint', 'profile', 'кабинет, «Пользователи»: кем управляет начальник отдела продаж (V163)'),
  ('team.column.access', 'profile', 'column', 'profile', 'кабинет, «Пользователи»: клиент или склады человека (V163)'),
  ('team.button.create', 'profile', 'button', 'profile', 'кабинет, «Пользователи»: завести (V163)'),
  ('team.title.new_user', 'profile', 'title', 'profile', 'кабинет, «Пользователи»: окно нового (V163)'),
  ('team.label.client', 'profile', 'label', 'profile', 'кабинет, новый пользователь: клиент (V163)'),
  ('team.label.clients', 'profile', 'label', 'profile', 'кабинет, новый менеджер: клиенты (V163)'),
  ('team.label.warehouses', 'profile', 'label', 'profile', 'кабинет, новый пользователь: склады (V163)'),
  ('team.hint.created', 'profile', 'text', 'profile', 'кабинет: заведён, временный пароль (V163)'),
  ('error.team.create_forbidden', 'server', 'message', 'profile', 'кабинет: заводить так нельзя (V163)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('perm.users.clients', 'ru', 'Пользователи своих клиентов: блокировать и выдавать временный пароль'),
    ('perm.users.clients', 'en', 'Users of own clients: block and issue a temporary password'),
    ('perm.users.managers', 'ru', 'Учётки менеджеров и всех поклажедателей: блокировать и выдавать временный пароль'),
    ('perm.users.managers', 'en', 'Accounts of managers and all depositors: block and issue a temporary password'),
    ('perm.users.create', 'ru', 'Заводить пользователей — в том же кругу, что выше'),
    ('perm.users.create', 'en', 'Create users — within the same circle as above'),
    ('team.hint.clients', 'ru', 'Пользователи ваших клиентов. Здесь их можно заблокировать, разблокировать, выдать им временный пароль и завести нового. Сменить анкету или роль может администратор портала.'),
    ('team.hint.clients', 'en', 'Users of your clients. Here you can block and unblock them, issue a temporary password and create a new one. Profile and role changes are made by the portal administrator.'),
    ('team.hint.managers', 'ru', 'Менеджеры оператора и пользователи всех клиентов. Здесь их можно заблокировать, разблокировать, выдать им временный пароль и завести нового. Сменить анкету или роль может администратор портала.'),
    ('team.hint.managers', 'en', 'Operator managers and users of all clients. Here you can block and unblock them, issue a temporary password and create a new one. Profile and role changes are made by the portal administrator.'),
    ('team.column.access', 'ru', 'Клиент / склады'),
    ('team.column.access', 'en', 'Client / warehouses'),
    ('team.button.create', 'ru', '+ Создать пользователя'),
    ('team.button.create', 'en', '+ Create user'),
    ('team.title.new_user', 'ru', 'Новый пользователь'),
    ('team.title.new_user', 'en', 'New user'),
    ('team.label.client', 'ru', 'Клиент'),
    ('team.label.client', 'en', 'Client'),
    ('team.label.clients', 'ru', 'Клиенты'),
    ('team.label.clients', 'en', 'Clients'),
    ('team.label.warehouses', 'ru', 'Склады'),
    ('team.label.warehouses', 'en', 'Warehouses'),
    ('team.hint.created', 'ru', 'Пользователь {login} заведён. Временный пароль: {password} — передайте его человеку, при входе портал попросит сменить. Больше пароль не покажется.'),
    ('team.hint.created', 'en', 'User {login} is created. Temporary password: {password} — pass it on; the portal will ask to change it at sign-in. It will not be shown again.'),
    ('error.team.create_forbidden', 'ru', 'Завести такого пользователя вы не можете: роль, клиент или склады вне вашего круга'),
    ('error.team.create_forbidden', 'en', 'You cannot create such a user: the role, client or warehouses are outside your circle')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;

-- ---------------------------------------------------------------------
-- 2. Права и роли
-- ---------------------------------------------------------------------
INSERT INTO permission (perm_code, group_code, text_key, sort_order, role_kind) VALUES
  ('users.clients', 'users', 'perm.users.clients', 280, 'office'),
  ('users.managers', 'users', 'perm.users.managers', 290, 'office'),
  ('users.create', 'users', 'perm.users.create', 300, NULL);

INSERT INTO role_permission (role_id, perm_code)
SELECT r.id, v.perm
  FROM (VALUES ('admin', 'users.clients'), ('admin', 'users.managers'), ('admin', 'users.create'),
               ('manager', 'users.clients'), ('manager', 'users.create'),
               ('staff', 'users.create')) AS v(role_code, perm)
  JOIN enum_user_role r ON r.code = v.role_code
ON CONFLICT DO NOTHING;

INSERT INTO enum_user_role (id, code, name, sort_order, is_active, role_kind, is_system)
SELECT next_enum_id('enum_user_role'), 'sales_head', 'Head of sales', 25, true, 'office', true
 WHERE NOT EXISTS (SELECT 1 FROM enum_user_role WHERE code = 'sales_head');
INSERT INTO enum_text (enum_key, value_id, locale_id, name)
SELECT 'enum_user_role', r.id::text, l.locale_id, 'Начальник отдела продаж'
  FROM enum_user_role r, dictionary_locale l
 WHERE r.code = 'sales_head' AND l.code = 'ru'
ON CONFLICT DO NOTHING;
INSERT INTO enum_system_value (enum_key, code) VALUES ('enum_user_role', 'sales_head')
ON CONFLICT DO NOTHING;

-- права менеджера (как они стоят сейчас) плюс учётки менеджеров
INSERT INTO role_permission (role_id, perm_code)
SELECT h.id, p.perm_code
  FROM enum_user_role h
  JOIN enum_user_role m ON m.code = 'manager'
  JOIN role_permission p ON p.role_id = m.id
 WHERE h.code = 'sales_head'
UNION
SELECT h.id, 'users.managers' FROM enum_user_role h WHERE h.code = 'sales_head'
ON CONFLICT DO NOTHING;

-- ---------------------------------------------------------------------
-- 3. Круг людей
-- ---------------------------------------------------------------------
-- Роль «менеджерская» — вида «Офис 3PL» без прав администрирования
-- и без права на учётки менеджеров.
CREATE FUNCTION role_is_manager(p_role_id smallint)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $mgr$
  SELECT EXISTS (SELECT 1 FROM enum_user_role r WHERE r.id = p_role_id AND r.role_kind = 'office')
     AND NOT EXISTS (SELECT 1 FROM role_permission p
                      WHERE p.role_id = p_role_id
                        AND (p.perm_code LIKE 'admin.%' OR p.perm_code = 'users.managers'))
$mgr$;

CREATE OR REPLACE FUNCTION team_can_manage(p_actor text, p_user uuid)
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
         OR
         -- своих клиентов (менеджер): роль вида «Поклажедатель», его
         -- организация — среди клиентов менеджера
         (ar.role_kind = 'office' AND tr.role_kind = 'depositor'
          AND EXISTS (SELECT 1 FROM role_permission p
                       WHERE p.role_id = a.role_id AND p.perm_code = 'users.clients')
          AND EXISTS (SELECT 1 FROM user_depositor_access y
                       WHERE y.user_id = t.user_id
                         AND (a.all_depositors
                              OR EXISTS (SELECT 1 FROM user_depositor_access x
                                          WHERE x.user_id = a.user_id
                                            AND x.depositor_id = y.depositor_id))))
         OR
         -- начальник отдела продаж: все поклажедатели и все менеджеры
         (ar.role_kind = 'office'
          AND EXISTS (SELECT 1 FROM role_permission p
                       WHERE p.role_id = a.role_id AND p.perm_code = 'users.managers')
          AND (tr.role_kind = 'depositor' OR role_is_manager(tr.id)))
       ))
$can$;

DROP FUNCTION team_users(text);
CREATE FUNCTION team_users(p_actor text)
RETURNS TABLE(user_id text, login character varying, full_name character varying,
              user_position character varying, role_name character varying, role_kind character varying,
              is_active boolean, must_change_password boolean, last_login_at timestamp without time zone,
              all_depositors boolean, depositor_names text, all_warehouses boolean, warehouse_names text,
              user_status_code character varying, user_status_name character varying)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $team$
  SELECT t.user_id::text, t.login, t.full_name, t.position,
         enum_name('enum_user_role', r.id::text, r.name)::varchar, r.role_kind,
         t.is_active, t.must_change_password, t.last_login_at,
         t.all_depositors AND r.role_kind <> 'depositor',
         COALESCE((SELECT string_agg(d.org_name, ', ' ORDER BY d.org_name)
                     FROM user_depositor_access a
                     JOIN depositor d ON d.depositor_id = a.depositor_id
                    WHERE a.user_id = t.user_id), ''),
         t.all_warehouses,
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
   ORDER BY r.sort_order, t.full_name, t.login
$team$;

-- ---------------------------------------------------------------------
-- 4. Кого человек вправе завести
-- ---------------------------------------------------------------------
-- Роли, которые можно выбрать при заведении: любая действующая роль
-- своего вида (решение заказчика 28.11.2026).
CREATE FUNCTION team_roles(p_actor text)
RETURNS TABLE(code character varying, role_name character varying, role_kind character varying)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $roles$
  SELECT r.code, enum_name('enum_user_role', r.id::text, r.name)::varchar, r.role_kind
    FROM app_user a
    JOIN enum_user_role ar ON ar.id = a.role_id
    JOIN enum_user_role r ON r.is_active
   WHERE lower(a.login) = lower(p_actor) AND a.is_active
     AND EXISTS (SELECT 1 FROM role_permission p WHERE p.role_id = a.role_id AND p.perm_code = 'users.create')
     AND (
       (r.role_kind = 'depositor' AND (
          (ar.role_kind = 'depositor' AND EXISTS (SELECT 1 FROM role_permission p
                                                   WHERE p.role_id = a.role_id AND p.perm_code = 'users.company'))
          OR (ar.role_kind = 'office' AND EXISTS (SELECT 1 FROM role_permission p
                                                   WHERE p.role_id = a.role_id
                                                     AND p.perm_code IN ('users.clients', 'users.managers')))))
       OR (r.role_kind = 'warehouse' AND ar.role_kind = 'warehouse'
           AND EXISTS (SELECT 1 FROM role_permission p WHERE p.role_id = a.role_id AND p.perm_code = 'users.warehouse'))
       OR (r.role_kind = 'office' AND ar.role_kind = 'office' AND role_is_manager(r.id)
           AND EXISTS (SELECT 1 FROM role_permission p WHERE p.role_id = a.role_id AND p.perm_code = 'users.managers'))
     )
   ORDER BY r.sort_order
$roles$;

-- Клиенты, которых человек вправе выдать новому пользователю
CREATE FUNCTION team_depositors(p_actor text)
RETURNS TABLE(depositor_id uuid, code character varying, org_name character varying)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $deps$
  SELECT d.depositor_id, d.code, d.org_name
    FROM app_user a
    JOIN enum_user_role ar ON ar.id = a.role_id
    JOIN depositor d ON d.is_active IS DISTINCT FROM false
   WHERE lower(a.login) = lower(p_actor) AND a.is_active
     AND (
       -- начальник — любых
       (ar.role_kind = 'office' AND EXISTS (SELECT 1 FROM role_permission p
                                             WHERE p.role_id = a.role_id AND p.perm_code = 'users.managers'))
       -- менеджер и администратор поклажедателя — своих
       OR ((ar.role_kind = 'office' AND EXISTS (SELECT 1 FROM role_permission p
                                                 WHERE p.role_id = a.role_id AND p.perm_code = 'users.clients'))
           OR (ar.role_kind = 'depositor' AND EXISTS (SELECT 1 FROM role_permission p
                                                       WHERE p.role_id = a.role_id AND p.perm_code = 'users.company')))
          AND ((a.all_depositors AND ar.role_kind <> 'depositor')
               OR EXISTS (SELECT 1 FROM user_depositor_access x
                           WHERE x.user_id = a.user_id AND x.depositor_id = d.depositor_id))
     )
   ORDER BY d.org_name
$deps$;

-- Склады, которые оператор вправе выдать новому пользователю — свои
CREATE FUNCTION team_warehouses(p_actor text)
RETURNS TABLE(warehouse_id character varying, name character varying)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = dbo, pg_temp
AS $whs$
  SELECT w.warehouse_id, w.name
    FROM app_user a
    JOIN enum_user_role ar ON ar.id = a.role_id
    JOIN warehouse w ON true
   WHERE lower(a.login) = lower(p_actor) AND a.is_active
     AND ar.role_kind = 'warehouse'
     AND EXISTS (SELECT 1 FROM role_permission p WHERE p.role_id = a.role_id AND p.perm_code = 'users.warehouse')
     AND (a.all_warehouses OR EXISTS (SELECT 1 FROM user_warehouse_access x
                                       WHERE x.user_id = a.user_id AND x.warehouse_id = w.warehouse_id))
   ORDER BY w.name
$whs$;

REVOKE EXECUTE ON FUNCTION role_is_manager(smallint), team_roles(text), team_depositors(text),
  team_warehouses(text), team_users(text) FROM PUBLIC;
GRANT EXECUTE ON FUNCTION role_is_manager(smallint), team_roles(text), team_depositors(text),
  team_warehouses(text), team_users(text) TO portal_app;

-- колонка «Склады» стала общей «Клиент / склады» (team.column.access)
DELETE FROM ui_text_key WHERE text_key = 'team.column.warehouses';
