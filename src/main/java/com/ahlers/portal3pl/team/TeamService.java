package com.ahlers.portal3pl.team;

import com.ahlers.portal3pl.admin.AdminUserService;
import com.ahlers.portal3pl.auth.PasswordService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.auth.RememberMeService;
import com.ahlers.portal3pl.common.Fail;
import com.ahlers.portal3pl.common.SqlRows;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.HashSet;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * «Пользователи» в личном кабинете (V162, V163; решения заказчика
 * 27–28.11.2026).
 *
 * <p>Кем человек управляет — по правам роли:
 * <ul>
 *   <li>{@code users.company} — администратор поклажедателя: люди своей компании;</li>
 *   <li>{@code users.warehouse} — оператор склада: люди своих складов;</li>
 *   <li>{@code users.clients} — менеджер: люди своих клиентов;</li>
 *   <li>{@code users.managers} — начальник отдела продаж: менеджеры и люди всех клиентов.</li>
 * </ul>
 * С кругом людей — заблокировать, разблокировать, выдать временный пароль.
 * Кто именно в круге, решает база ({@code team_can_manage}) — одним
 * правилом и для списка, и для каждого действия. Себя — нельзя.
 *
 * <p>Заводить людей — право {@code users.create}, в том же кругу: роль —
 * любая своего вида ({@code team_roles}), клиент — из своих
 * ({@code team_depositors}), склады — из своих ({@code team_warehouses}).
 * Менять анкету, роль и доступы — только в администрировании.
 *
 * <p>Блокировка и новый пароль гасят открытые сеансы человека, как
 * у администратора (V121), и «запомнить меня». Всё пишется в журнал
 * действий под логином того, кто сделал.
 */
@Service
public class TeamService {

    static final String[] SCOPES = {"users.company", "users.warehouse", "users.clients", "users.managers"};

    /**
     * Временный пароль одному человеку — не чаще раза в столько минут
     * (аудит 28.11, S2): каждый пароль гасит его сеансы, и без предела
     * коллеге можно было не давать работать.
     */
    static final int PASSWORD_PACE_MINUTES = 5;

    private final JdbcClient jdbc;
    private final AdminUserService users;
    private final PasswordService passwords;
    private final RememberMeService rememberMe;

    public TeamService(JdbcClient jdbc, AdminUserService users, PasswordService passwords,
                       RememberMeService rememberMe) {
        this.jdbc = jdbc;
        this.users = users;
        this.passwords = passwords;
        this.rememberMe = rememberMe;
    }

    /** Новый пользователь из кабинета: анкета, роль и доступ — клиент, клиенты или склады. */
    public record NewUser(String login, String fullName, String position, String phone, String roleCode,
                          List<String> depositorIds, Boolean allDepositors, List<String> warehouseIds) {
    }

    /** Кем человек вправе управлять. */
    @Transactional(readOnly = true)
    public List<Map<String, Object>> list(PortalUser actor) {
        users.requireAny(actor, SCOPES);
        return SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.team_users(:login::text)")
                .param("login", actor.login())
                .query().listOfRows());
    }

    /**
     * Что можно выбрать при заведении: роли, клиенты, склады. Пустые роли —
     * заводить нельзя, экран кнопку не показывает.
     */
    @Transactional(readOnly = true)
    public Map<String, Object> options(PortalUser actor) {
        users.requireAny(actor, SCOPES);
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("roles", roles(actor));
        out.put("depositors", SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.team_depositors(:login::text)")
                .param("login", actor.login()).query().listOfRows()));
        out.put("warehouses", SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.team_warehouses(:login::text)")
                .param("login", actor.login()).query().listOfRows()));
        out.put("mayGiveAllDepositors", users.has(actor, "users.managers"));
        return out;
    }

    /** Заблокировать или разблокировать. Возвращает список заново. */
    @Transactional
    public List<Map<String, Object>> setActive(PortalUser actor, String userId, boolean active) {
        requireManaged(actor, userId);
        jdbc.sql("SELECT dbo.team_set_active(:login::text, :id::uuid, :active)")
                .param("login", actor.login())
                .param("id", userId)
                .param("active", active)
                .query().listOfRows();
        if (!active) {
            rememberMe.forgetAll(userId);
        }
        return list(actor);
    }

    /**
     * Выдать временный пароль: придумывает портал, показывается один раз.
     * Тому, кому временный пароль выдали меньше {@link #PASSWORD_PACE_MINUTES}
     * минут назад и кто его ещё не сменил, — отказ 429.
     */
    @Transactional
    public Map<String, Object> issuePassword(PortalUser actor, String userId) {
        String login = requireManaged(actor, userId);
        // COALESCE: без отметки смены пароля сравнение дало бы NULL, а single()
        // на NULL бросает исключение (найдено анализатором IDE, 29.11.2026)
        boolean tooSoon = jdbc.sql("""
                        SELECT COALESCE(must_change_password
                               AND password_changed_at > now() - make_interval(mins => :m), false)
                          FROM dbo.app_user WHERE user_id = :id::uuid
                        """).param("m", PASSWORD_PACE_MINUTES).param("id", userId).query(Boolean.class).single();
        if (tooSoon) {
            throw Fail.tooManyRequests("error.team.password_too_often", "minutes", PASSWORD_PACE_MINUTES);
        }
        String password = PasswordService.generate();
        passwords.setByAdmin(userId, login, password);
        return Map.of("login", login, "password", password, "users", list(actor));
    }

    /**
     * Завести пользователя в своём кругу. Доступ задаётся по виду роли:
     * поклажедатель — ровно один клиент из своих, все склады; склад — склады
     * из своих, все клиенты; менеджер — клиенты из своих (начальнику — любые
     * или «все»), все склады. Пароль временный, придумывает портал.
     */
    @Transactional
    public Map<String, Object> create(PortalUser actor, NewUser u) {
        users.requireAny(actor, SCOPES);
        users.require(actor, "users.create");
        String kind = roles(actor).stream()
                .filter(r -> r.get("code").equals(u.roleCode()))
                .map(r -> String.valueOf(r.get("roleKind")))
                .findFirst()
                .orElseThrow(TeamService::forbidden);
        Set<String> myDepositors = ids("SELECT depositor_id::text FROM dbo.team_depositors(:login::text)", actor);
        Set<String> myWarehouses = ids("SELECT warehouse_id FROM dbo.team_warehouses(:login::text)", actor);
        List<String> deps = u.depositorIds() == null ? List.of() : u.depositorIds();
        List<String> whs = u.warehouseIds() == null ? List.of() : u.warehouseIds();

        AdminUserService.Profile profile = switch (kind) {
            case "depositor" -> {
                if (deps.size() != 1 || !myDepositors.contains(deps.getFirst())) {
                    throw forbidden();
                }
                yield profile(u, organization(actor, deps.getFirst()), deps, false, true, List.of());
            }
            case "warehouse" -> {
                if (whs.isEmpty() || !myWarehouses.containsAll(whs)) {
                    throw forbidden();
                }
                yield profile(u, null, List.of(), true, false, whs);
            }
            default -> {
                boolean all = Boolean.TRUE.equals(u.allDepositors());
                if ((all && !users.has(actor, "users.managers")) || !myDepositors.containsAll(deps)) {
                    throw forbidden();
                }
                yield profile(u, null, deps, all, true, List.of());
            }
        };
        Map<String, Object> created = users.createAfterCheck(profile, null);
        return Map.of("login", u.login().trim(), "password", created.get("password"), "users", list(actor));
    }

    private static AdminUserService.Profile profile(NewUser u, String organization, List<String> deps,
                                                    boolean allDeps, boolean allWhs, List<String> whs) {
        return new AdminUserService.Profile(u.login(), u.fullName(), u.roleCode(), u.position(), organization,
                u.phone(), deps, allDeps, allWhs, whs);
    }

    private List<Map<String, Object>> roles(PortalUser actor) {
        return SqlRows.toCamelCase(jdbc.sql("SELECT * FROM dbo.team_roles(:login::text)")
                .param("login", actor.login()).query().listOfRows());
    }

    private Set<String> ids(String sql, PortalUser actor) {
        return new HashSet<>(jdbc.sql(sql).param("login", actor.login()).query(String.class).list());
    }

    /** Организация в анкете клиента — название его поклажедателя. */
    private String organization(PortalUser actor, String depositorId) {
        return jdbc.sql("SELECT org_name FROM dbo.team_depositors(:login::text) WHERE depositor_id = :id::uuid")
                .param("login", actor.login()).param("id", depositorId)
                .query(String.class).optional().orElse(null);
    }

    private static RuntimeException forbidden() {
        return Fail.forbidden("error.team.create_forbidden");
    }

    /** Право и «свой ли это человек»; чужой — 404, как будто его нет. Возвращает логин. */
    private String requireManaged(PortalUser actor, String userId) {
        users.requireAny(actor, SCOPES);
        boolean mine;
        try {
            mine = jdbc.sql("SELECT dbo.team_can_manage(:login::text, :id::uuid)")
                    .param("login", actor.login())
                    .param("id", userId)
                    .query(Boolean.class).single();
        } catch (org.springframework.dao.DataIntegrityViolationException e) {
            mine = false;   // не идентификатор вовсе
        }
        if (!mine) {
            throw Fail.notFound("error.team.not_yours");
        }
        return jdbc.sql("SELECT login FROM dbo.app_user WHERE user_id = :id::uuid")
                .param("id", userId).query(String.class).single();
    }
}
