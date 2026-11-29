package com.ahlers.portal3pl.admin;

import com.ahlers.portal3pl.auth.PasswordService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.auth.RememberMeService;
import com.ahlers.portal3pl.common.ActorText;
import com.ahlers.portal3pl.common.Fail;
import com.ahlers.portal3pl.common.MsgRef;
import com.ahlers.portal3pl.common.SqlRows;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.List;
import java.util.Map;

/**
 * Справочник «Пользователи» в режиме администрирования.
 * <p>
 * Права проверяются по базе, а не по тому, что лежит в сессии: роль могли
 * понизить уже после входа, и старая сессия не должна этого переживать.
 */
@Service
public class AdminUserService {

    private final JdbcClient jdbc;
    private final PasswordService passwords;
    private final RememberMeService rememberMe;
    private final ActorText texts;

    public AdminUserService(JdbcClient jdbc, PasswordService passwords,
                            RememberMeService rememberMe, ActorText texts) {
        this.jdbc = jdbc;
        this.passwords = passwords;
        this.rememberMe = rememberMe;
        this.texts = texts;
    }

    @Transactional(readOnly = true)
    public List<Map<String, Object>> users(PortalUser actor) {
        require(actor, "admin.users");
        return SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.admin_users()")
                .query()
                .listOfRows());
    }

    /**
     * Карточка пользователя: блокировка. Личных галочек («может создавать …»,
     * Excel, транспорт, видимость разделов) с V161 нет — человек может ровно
     * то, что даёт его роль.
     */
    public record Settings(Boolean isActive) {
    }

    @Transactional
    public List<Map<String, Object>> save(PortalUser actor, String userId, Settings s) {
        require(actor, "admin.users");
        userRow(userId);     // есть ли такой — иначе 404

        // Администратор не может заблокировать сам себя: иначе портал
        // остался бы без того, кто вправе разблокировать.
        // orDefault возвращает примитив, поэтому обёртка Boolean.FALSE.equals
        // только заворачивала его обратно в объект
        if (!orDefault(s.isActive(), true) && actor.userId().equals(userId)) {
            throw Fail.conflict("error.user.cannot_block_self");
        }

        jdbc.sql("SELECT dbo.admin_save_user(:id::uuid, :active)")
                .param("id", userId)
                .param("active", orDefault(s.isActive(), true))
                .query()
                .listOfRows();

        // Заблокировали — «запомнить меня» перестаёт действовать сразу.
        // Иначе человек, уже вошедший надолго, продолжал бы работать:
        // блокировка проверяется при входе, а он больше не входит.
        if (!orDefault(s.isActive(), true)) {
            rememberMe.forgetAll(userId);
        }
        return users(actor);
    }

    /* ================= Анкета, роль и доступы ================= */

    /**
     * Данные пользователя из карточки. Логин меняется здесь же, но отдельно.
     * <p>
     * Доступ человека (V110): поклажедатели и склады — списками, «все» —
     * признаками. null в списке или признаке — экран это не присылал,
     * трогать нечего; пустой список — сняты сознательно.
     */
    public record Profile(
            String login, String fullName, String roleCode,
            String position, String organization, String phone,
            List<String> depositorIds,
            Boolean allDepositors, Boolean allWarehouses, List<String> warehouseIds) {

        /** Анкета без признаков и складов — их не трогаем. */
        public Profile(String login, String fullName, String roleCode,
                       String position, String organization, String phone,
                       List<String> depositorIds) {
            this(login, fullName, roleCode, position, organization, phone, depositorIds,
                    null, null, null);
        }
    }

    /** Создание пользователя. Возвращает временный пароль, чтобы его передать человеку. */
    @Transactional
    public Map<String, Object> create(PortalUser actor, Profile p, String password) {
        require(actor, "admin.users");
        return createAfterCheck(p, password);
    }

    /**
     * Заведение без проверки права — её делает тот, кто зовёт: администратор
     * ({@link #create}) или «Пользователи» в кабинете (V163, {@code
     * team.TeamService}: роль, клиент и склады — только из своего круга).
     * Анкета, логин, роль и «ровно одна организация» проверяются здесь.
     */
    @Transactional
    public Map<String, Object> createAfterCheck(Profile p, String password) {
        String login = requireText(p.login(), "error.user.login_required");
        requireLoginFree(login, null);
        requireText(p.fullName(), "error.user.full_name_required");
        requireRoleExists(p.roleCode());

        String finalPassword = password == null || password.isBlank()
                ? com.ahlers.portal3pl.auth.PasswordService.generate()
                : password.trim();
        String hash = passwords.hashForNewUser(login, finalPassword);
        String userId;
        try {
            userId = jdbc.sql("""
                            SELECT dbo.admin_create_user(:login::text, :fullName::text,
                                   :role::text, :position::text, :organization::text,
                                   :phone::text, :hash::text)::text
                            """)
                    .param("login", login)
                    .param("fullName", p.fullName().trim())
                    .param("role", p.roleCode())
                    .param("position", p.position())
                    .param("organization", p.organization())
                    .param("phone", p.phone())
                    .param("hash", hash)
                    .query(String.class)
                    .single();
        } catch (org.springframework.dao.DuplicateKeyException e) {
            // гонка: логин заняли между проверкой и вставкой
            throw Fail.conflict("error.user.login_taken", "login", login);
        }
        setAccess(userId, p);

        return Map.of("userId", userId, "password", finalPassword,
                "message", texts.of("info.user.created"));
    }

    /** Правка анкеты, роли, логина и доступов к поклажедателям. */
    @Transactional
    public List<Map<String, Object>> saveProfile(PortalUser actor, String userId, Profile p) {
        require(actor, "admin.users");
        Map<String, Object> currentRow = userRow(userId);
        requireText(p.fullName(), "error.user.full_name_required");
        requireRoleExists(p.roleCode());

        // Себе роль не меняем: администратор, случайно ставший поклажедателем,
        // потеряет доступ к этому разделу и не сможет вернуть его обратно.
        if (actor.userId().equals(userId) && !actor.roleCode().equals(p.roleCode())) {
            throw Fail.conflict("error.user.cannot_change_own_role");
        }

        jdbc.sql("""
                        SELECT dbo.admin_update_user(:id::uuid, :fullName::text, :role::text,
                               :position::text, :organization::text, :phone::text)
                        """)
                .param("id", userId)
                .param("fullName", p.fullName().trim())
                .param("role", p.roleCode())
                .param("position", p.position())
                .param("organization", p.organization())
                .param("phone", p.phone())
                .query()
                .listOfRows();

        String newLogin = p.login() == null ? null : p.login().trim();
        if (newLogin != null && !newLogin.isBlank()
                && !newLogin.equalsIgnoreCase((String) currentRow.get("login"))) {
            requireLoginFree(newLogin, userId);
            jdbc.sql("SELECT dbo.admin_change_login(:id::uuid, :login::text)")
                    .param("id", userId)
                    .param("login", newLogin)
                    .query()
                    .listOfRows();
        }

        setAccess(userId, p);
        return users(actor);
    }

    /** Поклажедатели, выданные пользователю — для галочек в карточке. */
    @Transactional(readOnly = true)
    public List<String> depositorsOfUser(PortalUser actor, String userId) {
        require(actor, "admin.users");
        return jdbc.sql("SELECT depositor_id::text FROM dbo.admin_user_depositors(:id::uuid)")
                .param("id", userId)
                .query(String.class)
                .list();
    }

    /** Все поклажедатели и все роли — списки для карточки. */
    @Transactional(readOnly = true)
    public List<Map<String, Object>> depositors(PortalUser actor) {
        requireAny(actor, "admin.users", "admin.directories");
        return SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.admin_depositors()")
                .query().listOfRows());
    }

    @Transactional(readOnly = true)
    public List<Map<String, Object>> roles(PortalUser actor) {
        requireAny(actor, "admin.users", "admin.roles");
        return roleRows();
    }

    /**
     * Роли с правами списком строк. Массив из базы ({@code java.sql.Array})
     * в ответ отдавать нельзя: JSON уходил бы в соединение и падал
     * на глубине вложенности — поэтому сразу в список.
     */
    List<Map<String, Object>> roleRows() {
        List<Map<String, Object>> rows = new java.util.ArrayList<>();
        for (Map<String, Object> r : jdbc.sql("SELECT * FROM dbo.admin_roles()").query().listOfRows()) {
            Map<String, Object> row = new java.util.LinkedHashMap<>(r);
            if (row.get("permissions") instanceof java.sql.Array a) {
                try {
                    row.put("permissions", List.of((String[]) a.getArray()));
                } catch (java.sql.SQLException e) {
                    throw new IllegalStateException(e);
                }
            }
            rows.add(row);
        }
        return SqlRows.toCamelCase(rows);
    }

    /**
     * Доступ человека: поклажедатели, склады и признаки «все» (V110).
     * <p>
     * Правило роли «поклажедатель» — ровно одна организация — проверяется
     * по тому, что получилось в базе, а не по присланному: роль могли
     * сменить, не трогая галочек, и тогда присланного списка нет вовсе.
     * Нарушено — исключение, и транзакция откатывает всю карточку.
     */
    private void setAccess(String userId, Profile p) {
        if (p.depositorIds() != null) {
            jdbc.sql("SELECT dbo.admin_set_depositor_access(:id::uuid, :ids::uuid[])")
                    .param("id", userId)
                    .param("ids", "{" + String.join(",", p.depositorIds()) + "}")
                    .query()
                    .listOfRows();
        }
        if (p.warehouseIds() != null) {
            jdbc.sql("SELECT dbo.admin_set_warehouse_access(:id::uuid, :ids::text[])")
                    .param("id", userId)
                    .param("ids", "{" + String.join(",", p.warehouseIds()) + "}")
                    .query()
                    .listOfRows();
        }
        if (p.allDepositors() != null || p.allWarehouses() != null) {
            // присланное — как прислали; не присланное — как было
            Map<String, Object> was = jdbc.sql(
                            "SELECT all_depositors, all_warehouses FROM dbo.admin_users() WHERE user_id = :id")
                    .param("id", userId)
                    .query()
                    .singleRow();
            jdbc.sql("SELECT dbo.admin_set_user_scope(:id::uuid, :deps, :whs)")
                    .param("id", userId)
                    .param("deps", p.allDepositors() != null ? p.allDepositors() : was.get("all_depositors"))
                    .param("whs", p.allWarehouses() != null ? p.allWarehouses() : was.get("all_warehouses"))
                    .query()
                    .listOfRows();
        }
        if ("depositor".equals(roleKind(p.roleCode()))) {
            int count = jdbc.sql("SELECT dbo.admin_user_depositor_count(:id::uuid)")
                    .param("id", userId)
                    .query(Integer.class)
                    .single();
            if (count != 1) {
                throw Fail.badRequest("error.user.depositor_exactly_one");
            }
        }
    }

    private void requireLoginFree(String login, String exceptUserId) {
        boolean taken = jdbc.sql("""
                        SELECT EXISTS (SELECT 1 FROM dbo.app_user
                                        WHERE lower(login) = lower(:login)
                                          AND (:except::uuid IS NULL OR user_id <> :except::uuid))
                        """)
                .param("login", login)
                .param("except", exceptUserId)
                .query(Boolean.class)
                .single();
        if (taken) {
            throw Fail.conflict("error.user.login_taken", "login", login);
        }
    }

    private void requireRoleExists(String roleCode) {
        boolean exists = jdbc.sql("""
                        SELECT EXISTS (SELECT 1 FROM dbo.enum_user_role
                                        WHERE code = :code AND is_active)
                        """)
                .param("code", roleCode == null ? "" : roleCode)
                .query(Boolean.class)
                .single();
        if (!exists) {
            throw Fail.badRequest("error.user.role_required");
        }
    }

    private static String requireText(String value, String messageKey) {
        if (value == null || value.isBlank()) {
            throw Fail.badRequest(messageKey);
        }
        return value.trim();
    }

    /** Администратор задаёт пользователю новый пароль (§6.2). */
    @Transactional
    public void setPassword(PortalUser actor, String userId, String newPassword) {
        require(actor, "admin.users");
        Map<String, Object> target = userRow(userId);
        passwords.setByAdmin(userId, (String) target.get("login"), newPassword);
    }

    private Map<String, Object> userRow(String userId) {
        return jdbc.sql("SELECT user_id::text, login, full_name FROM dbo.app_user WHERE user_id = :id::uuid")
                .param("id", userId)
                .query()
                .listOfRows()
                .stream()
                .findFirst()
                .orElseThrow(() -> Fail.notFound("error.user.not_found"));
    }

    /** Вид роли (V161): depositor, warehouse или office. */
    private String roleKind(String roleCode) {
        return jdbc.sql("SELECT role_kind FROM dbo.enum_user_role WHERE code = :c")
                .param("c", roleCode == null ? "" : roleCode)
                .query(String.class).optional().orElse("");
    }

    /**
     * Есть ли у человека право (V161) — по его роли в базе, а не по
     * сессии: роль или её права могли поменять уже после входа.
     */
    public boolean has(PortalUser actor, String permission) {
        // EXISTS — NULL не бывает; single() на NULL сам бросил бы исключение
        return jdbc.sql("SELECT dbo.user_has_permission(:login::text, :perm::text)")
                .param("login", actor.login())
                .param("perm", permission)
                .query(Boolean.class)
                .single();
    }

    /** Право обязательно: нет — 403 с названием права на языке человека. */
    public void require(PortalUser actor, String permission) {
        if (!has(actor, permission)) {
            throw Fail.forbidden("error.access.permission", "perm", MsgRef.of("perm." + permission));
        }
    }

    /** Хватает любого из прав: например, список поклажедателей нужен и карточке пользователя, и справочнику. */
    public void requireAny(PortalUser actor, String... permissions) {
        for (String permission : permissions) {
            if (has(actor, permission)) {
                return;
            }
        }
        throw Fail.forbidden("error.access.permission", "perm", MsgRef.of("perm." + permissions[0]));
    }

    /**
     * Вход в администрирование (адреса {@code /api/admin/**}, {@link
     * com.ahlers.portal3pl.config.AdminGuard}): хотя бы одно право группы
     * «Администрирование». Какое именно нужно — проверяет каждый метод.
     */
    public void requireAnyAdmin(PortalUser actor) {
        String[] perms = jdbc.sql("SELECT dbo.user_permissions(:login::text)")
                .param("login", actor.login())
                .query((rs, n) -> (String[]) rs.getArray(1).getArray())
                .single();
        for (String perm : perms) {
            if (perm.startsWith("admin.")) {
                return;
            }
        }
        throw Fail.forbidden("error.access.admin_only");
    }

    private static boolean orDefault(Boolean value, boolean fallback) {
        return value == null ? fallback : value;
    }
}
