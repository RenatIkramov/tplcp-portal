package com.ahlers.portal3pl;

import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.ArrayList;
import java.util.List;
import java.util.Map;

/**
 * Личные настройки учётных записей клиентов, под которыми ходят тесты,
 * — снимок до теста и возврат после (03.11.2026).
 * <p>
 * Тесты входят под {@code client@roga-kopyta.kz} и {@code client@mol-reki.kz},
 * а под этими же учётками заказчик проверяет портал руками. Тесты меняли
 * им язык, выбор колонок и фильтров, права («можно создавать перемещения»),
 * пароль — и оставляли после себя. Теперь {@link PortalTestBase} перед
 * каждым тестом запоминает всё это, приводит к известному состоянию
 * ({@link #startClean()}), а после теста возвращает ровно как было.
 * <p>
 * Что запоминается: строка учётки (пароль, блокировка, язык, имя
 * и реквизиты, роль, активность), выбор колонок и фильтров, доступы
 * к поклажедателям и складам, права ролей этих учёток и роли
 * администратора (V161: личных галочек больше нет — права у роли,
 * и заказчик мог снять право у роли «Поклажедатель» руками).
 * <p>
 * Всё это — владельцем схемы ({@link OwnerDb}): портал в {@code app_user}
 * и доступы напрямую больше не пишет (V133). Заодно подготовка не попадает
 * в журнал действий: у соединения владельца нет {@code app.actor}, а без
 * него триггеры журнала строку пропускают (V116) — прежде соединение несло
 * логин клиента, и подготовка была четырьмя пятыми всего журнала.
 * Что приводится к известному состоянию: пароль — тестовый
 * ({@code USER_PASSWORD}), учётка активна и не заблокирована, смена пароля
 * не требуется; права стандартной роли — как их ставит V161; язык — портальный;
 * колонки и фильтры — как у портала; склады — все (V110: склады выдаются
 * человеку, и закрытый руками склад прятал бы данные, на которые
 * рассчитывают проверки). Без известного пароля тесты не войдут:
 * стоило сменить пароль руками, и падали почти все. Доступы
 * к поклажедателям не трогаются — их задаёт демо-набор.
 */
final class PersonalSettings {

    private static final String APP_USER_COLUMNS = "password_hash, full_name, role_id, position,"
            + " organization, phone, is_active, failed_login_count, locked_until,"
            + " password_changed_at, must_change_password, locale_id, all_depositors, all_warehouses";

    /** Таблицы со строками пользователя: имя → колонки кроме user_id. */
    private static final Map<String, List<String>> ROW_TABLES = Map.of(
            "user_table_column", List.of("table_key", "column_id", "sort_order"),
            "user_table_filter", List.of("table_key", "column_id", "sort_order"),
            "user_depositor_access", List.of("depositor_id"),
            "user_warehouse_access", List.of("warehouse_id"));

    private final JdbcClient jdbc;
    private final TransactionTemplate tx;
    private final List<String> logins;
    private final String passwordHash;
    private final List<Saved> saved = new ArrayList<>();

    private record Saved(Object userId, Map<String, Object> user, Map<String, List<Map<String, Object>>> rows) {
    }

    /** Права ролей учёток и администратора: код роли → права. */
    private final Map<String, java.util.Set<String>> rolePerms = new java.util.LinkedHashMap<>();

    private static final List<String> BASE = List.of("doc.receipts", "doc.orders", "doc.transfers",
            "doc.transport", "dir.sku", "dir.partners", "excel.sku", "excel.packaging",
            "view.billing", "view.services");

    /** Права стандартных ролей — как их ставят V161–V165; null — все права своего вида. */
    static java.util.Set<String> standard(String roleCode) {
        return switch (roleCode) {
            case "admin" -> null;
            case "depositor" -> java.util.Set.copyOf(BASE);
            case "manager" -> {
                java.util.Set<String> s = new java.util.HashSet<>(BASE);
                s.add("users.clients");
                s.add("users.create");
                yield s;
            }
            case "sales_head" -> {
                java.util.Set<String> s = new java.util.HashSet<>(BASE);
                s.add("users.clients");
                s.add("users.create");
                s.add("users.managers");
                yield s;
            }
            case "staff" -> {
                java.util.Set<String> s = new java.util.HashSet<>(BASE);
                s.add("dir.kits");
                s.add("users.warehouse");
                s.add("users.create");
                yield s;
            }
            case "depositor_admin" -> {
                java.util.Set<String> s = new java.util.HashSet<>(BASE);
                s.add("users.company");
                yield s;
            }
            case "storekeeper" -> java.util.Set.of("view.billing", "view.services");
            default -> throw new IllegalArgumentException(roleCode);
        };
    }

    /** @param passwordHash хэш тестового пароля — с ним учётки начинают тест */
    PersonalSettings(OwnerDb owner, List<String> logins, String passwordHash) {
        this.jdbc = owner.jdbc;
        this.tx = owner.tx;
        this.logins = logins;
        this.passwordHash = passwordHash;
    }

    /** Запомнить. Учётки, которой в базе нет, просто нет в снимке. */
    PersonalSettings remember() {
        tx.executeWithoutResult(status -> {
            for (String login : logins) {
                List<Map<String, Object>> found = jdbc.sql("SELECT user_id, " + APP_USER_COLUMNS
                                + " FROM dbo.app_user WHERE login = :login")
                        .param("login", login).query().listOfRows();
                if (found.isEmpty()) {
                    continue;
                }
                Map<String, Object> user = found.getFirst();
                Object userId = user.get("user_id");
                Map<String, List<Map<String, Object>>> rows = new java.util.LinkedHashMap<>();
                ROW_TABLES.forEach((table, columns) -> rows.put(table,
                        jdbc.sql("SELECT " + String.join(", ", columns) + " FROM dbo." + table
                                        + " WHERE user_id = :id")
                                .param("id", userId).query().listOfRows()));
                saved.add(new Saved(userId, user, rows));
            }
            List<String> roles = new ArrayList<>(jdbc.sql("""
                            SELECT DISTINCT r.code FROM dbo.app_user u
                              JOIN dbo.enum_user_role r ON r.id = u.role_id
                             WHERE u.login IN (:logins) AND r.is_system
                            """).param("logins", logins).query(String.class).list());
            if (!roles.contains("admin")) {
                roles.add("admin");
            }
            for (String role : roles) {
                rolePerms.put(role, perms(role));
            }
        });
        return this;
    }

    /** Тестовый пароль, стандартные права ролей, язык, колонки и фильтры портальные. */
    void startClean() {
        tx.executeWithoutResult(status -> {
            for (String role : rolePerms.keySet()) {
                java.util.Set<String> want = standard(role);
                setPerms(jdbc, role, want == null ? allPerms() : want);
            }
            for (Saved s : saved) {
                jdbc.sql("""
                                UPDATE dbo.app_user
                                   SET password_hash = :hash, must_change_password = false,
                                       failed_login_count = 0, locked_until = NULL,
                                       is_active = true, locale_id = NULL,
                                       all_warehouses = true
                                 WHERE user_id = :id
                                """)
                        .param("hash", passwordHash)
                        .param("id", s.userId()).update();
                jdbc.sql("DELETE FROM dbo.user_table_column WHERE user_id = :id")
                        .param("id", s.userId()).update();
                jdbc.sql("DELETE FROM dbo.user_table_filter WHERE user_id = :id")
                        .param("id", s.userId()).update();
            }
        });
    }

    /** Вернуть ровно как было. */
    void restore() {
        tx.executeWithoutResult(status -> {
            rolePerms.forEach((role, perms) -> setPerms(jdbc, role, perms));
            for (Saved s : saved) {
                StringBuilder set = new StringBuilder();
                for (String column : APP_USER_COLUMNS.split(",\\s*")) {
                    set.append(set.isEmpty() ? "" : ", ").append(column).append(" = :").append(column);
                }
                JdbcClient.StatementSpec update = jdbc.sql("UPDATE dbo.app_user SET " + set
                        + " WHERE user_id = :user_id");
                for (Map.Entry<String, Object> e : s.user().entrySet()) {
                    update = update.param(e.getKey(), e.getValue());
                }
                update.update();

                s.rows().forEach((table, rows) -> {
                    jdbc.sql("DELETE FROM dbo." + table + " WHERE user_id = :id")
                            .param("id", s.userId()).update();
                    List<String> columns = ROW_TABLES.get(table);
                    String insert = "INSERT INTO dbo." + table + " (user_id, " + String.join(", ", columns)
                            + ") VALUES (:user_id, :" + String.join(", :", columns) + ")";
                    for (Map<String, Object> row : rows) {
                        JdbcClient.StatementSpec spec = jdbc.sql(insert).param("user_id", s.userId());
                        for (String column : columns) {
                            spec = spec.param(column, row.get(column));
                        }
                        spec.update();
                    }
                });
            }
        });
    }

    /**
     * Снять право у роли на время теста. Роль запоминается, если ещё
     * не запомнена, — {@link #restore()} вернёт её права как были до теста.
     */
    void revoke(String role, String perm) {
        tx.executeWithoutResult(status -> {
            rolePerms.computeIfAbsent(role, this::perms);
            jdbc.sql("""
                            DELETE FROM dbo.role_permission
                             WHERE role_id = (SELECT id FROM dbo.enum_user_role WHERE code = :role)
                               AND perm_code = :perm
                            """).param("role", role).param("perm", perm).update();
        });
    }

    /** Вернуть право роли в том же тесте (после {@link #revoke}). */
    void grant(String role, String perm) {
        tx.executeWithoutResult(status -> {
            rolePerms.computeIfAbsent(role, this::perms);
            jdbc.sql("""
                            INSERT INTO dbo.role_permission (role_id, perm_code)
                            SELECT id, :perm FROM dbo.enum_user_role WHERE code = :role
                            ON CONFLICT DO NOTHING
                            """).param("role", role).param("perm", perm).update();
        });
    }

    private java.util.Set<String> perms(String role) {
        return new java.util.HashSet<>(jdbc.sql("""
                        SELECT p.perm_code FROM dbo.role_permission p
                          JOIN dbo.enum_user_role r ON r.id = p.role_id WHERE r.code = :role
                        """).param("role", role).query(String.class).list());
    }

    /** Права администратора: все, подходящие его виду «Администрирование» (V165). */
    private java.util.Set<String> allPerms() {
        return new java.util.HashSet<>(jdbc.sql(
                "SELECT perm_code FROM dbo.permission WHERE role_kind IS NULL OR role_kind = 'admin'")
                .query(String.class).list());
    }

    /**
     * Права роли — ровно такие. Пишется, только если отличаются: иначе
     * каждый тест переписывал бы таблицу. Владельцем схемы — в журнал
     * не попадает (у соединения нет {@code app.actor}).
     */
    static void setPerms(JdbcClient jdbc, String role, java.util.Set<String> want) {
        java.util.Set<String> now = new java.util.HashSet<>(jdbc.sql("""
                        SELECT p.perm_code FROM dbo.role_permission p
                          JOIN dbo.enum_user_role r ON r.id = p.role_id WHERE r.code = :role
                        """).param("role", role).query(String.class).list());
        if (now.equals(want)) {
            return;
        }
        jdbc.sql("""
                        DELETE FROM dbo.role_permission
                         WHERE role_id = (SELECT id FROM dbo.enum_user_role WHERE code = :role)
                        """).param("role", role).update();
        for (String perm : want) {
            jdbc.sql("""
                            INSERT INTO dbo.role_permission (role_id, perm_code)
                            SELECT id, :perm FROM dbo.enum_user_role WHERE code = :role
                            """).param("role", role).param("perm", perm).update();
        }
    }
}
