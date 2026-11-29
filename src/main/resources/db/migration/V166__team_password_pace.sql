SET search_path = dbo;

-- =====================================================================
-- V166. Аудит 28.11.2026: снимок личных галочек убран (D2), временный
-- пароль из кабинета — не чаще раза в 5 минут на человека (S2)
-- =====================================================================
-- D2. Снимок user_settings_before_roles и представление
-- user_settings_before_roles_diff (V161) были нужны, чтобы заказчик сверил,
-- у кого прежние личные галочки расходились с правами роли. Сверено
-- (заказчик, 28.11.2026) — снимок больше не нужен.
--
-- S2. «Выдать временный пароль» во вкладке «Пользователи» кабинета гасит
-- сеансы человека; без предела его можно было нажимать подряд и не давать
-- коллеге работать. Теперь — не чаще раза в 5 минут на одного человека
-- (если за это время человек уже сменил выданный пароль — можно снова).
-- Предел держит TeamService; здесь — текст отказа.

DROP VIEW user_settings_before_roles_diff;
DROP TABLE user_settings_before_roles;

INSERT INTO ui_text_key (text_key, scope, element, owner, note) VALUES
  ('error.team.password_too_often', 'server', 'message', 'profile', 'кабинет: временный пароль чаще предела (V166)')
ON CONFLICT (text_key) DO UPDATE
   SET scope = excluded.scope, element = excluded.element,
       owner = excluded.owner, note = excluded.note;

INSERT INTO ui_text (text_key, locale_id, value)
SELECT v.text_key, l.locale_id, v.value
  FROM (VALUES
    ('error.team.password_too_often', 'ru', 'Временный пароль этому человеку уже выдан только что. Выдать снова можно через {minutes} мин.'),
    ('error.team.password_too_often', 'en', 'A temporary password was just issued to this user. You can issue another in {minutes} min.')
  ) AS v(text_key, code, value)
  JOIN dictionary_locale l ON l.code = v.code
ON CONFLICT (text_key, locale_id) DO UPDATE SET value = excluded.value;
