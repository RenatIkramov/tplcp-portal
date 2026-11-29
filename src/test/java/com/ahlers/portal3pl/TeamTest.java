package com.ahlers.portal3pl;

import com.ahlers.portal3pl.admin.AdminUserService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.common.PortalException;
import com.ahlers.portal3pl.config.DepositorContext;
import com.ahlers.portal3pl.team.TeamService;
import com.ahlers.portal3pl.team.TeamService.NewUser;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.stream.Collectors;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * «Пользователи» в личном кабинете (V162, решения заказчика 27.11.2026).
 *
 * <p>Администратор поклажедателя управляет людьми своей компании, оператор
 * склада — людьми своих складов, менеджер — людьми своих клиентов,
 * начальник отдела продаж — менеджерами и людьми всех клиентов (V163):
 * заблокировать, разблокировать, выдать временный пароль; с правом
 * «Заводить пользователей» — ещё и завести в своём кругу. Себя — нельзя, чужих — нельзя (сервер отвечает, будто
 * человека нет). Люди проверки заводятся с логинами {@code p.team.*.test@}
 * и удаляются после.
 */
class TeamTest extends PortalTestBase {

    private static final String PASSWORD = "Parol-2026";
    private static final String DEP_ADMIN = "p.team.depadmin.test@ahlers.com";
    private static final String PEER = "p.team.peer.test@ahlers.com";
    private static final String FOREIGN = "p.team.foreign.test@ahlers.com";
    private static final String OPERATOR = "p.team.operator.test@ahlers.com";
    private static final String KEEPER = "p.team.keeper.test@ahlers.com";
    private static final String KEEPER_OTHER = "p.team.keeper2.test@ahlers.com";
    private static final String KEEPER_BOTH = "p.team.keeper3.test@ahlers.com";
    private static final String KEEPER_ALL = "p.team.keeper4.test@ahlers.com";
    private static final String MANAGER = "p.team.manager.test@ahlers.com";
    private static final String MANAGER_OTHER = "p.team.manager2.test@ahlers.com";
    private static final String HEAD = "p.team.head.test@ahlers.com";
    private static final String HEAD_OTHER = "p.team.head2.test@ahlers.com";
    private static final String NEW_ONE = "p.team.new.test@ahlers.com";

    @Autowired
    AdminUserService admins;

    @Autowired
    TeamService team;

    @AfterEach
    void removeTestUsers() {
        for (String table : List.of("user_depositor_access", "user_warehouse_access")) {
            owner().jdbc.sql("DELETE FROM dbo." + table + " WHERE user_id IN"
                    + " (SELECT user_id FROM dbo.app_user WHERE login LIKE 'p.team.%.test@%')").update();
        }
        owner().jdbc.sql("DELETE FROM dbo.app_user WHERE login LIKE 'p.team.%.test@%'").update();
    }

    private String create(String login, String role, List<String> depositors, Boolean allWarehouses,
                          List<String> warehouses) {
        String id = String.valueOf(admins.create(portalAdmin(), new AdminUserService.Profile(login, "Проверка " + login,
                role, "Проверка", "Проверка", null, depositors, false, allWarehouses, warehouses),
                PASSWORD).get("userId"));
        // выданный администратором пароль человек уже сменил: иначе предел
        // временных паролей (V166) не дал бы выдать ему пароль из кабинета
        owner().jdbc.sql("UPDATE dbo.app_user SET must_change_password = false WHERE user_id = :id::uuid")
                .param("id", id).update();
        return id;
    }

    /** Войти человеком проверки: журнал пишет действие под его логином. */
    private PortalUser as(String login) {
        DepositorContext.set(login, null);
        return authService.authenticate(login, PASSWORD);
    }

    private static Set<String> logins(List<Map<String, Object>> rows) {
        return rows.stream().map(r -> String.valueOf(r.get("login"))).collect(Collectors.toSet());
    }

    private static void notYours(Runnable action) {
        PortalException e = assertThrows(PortalException.class, action::run);
        assertEquals(404, e.getStatusCode().value());
        assertEquals("error.team.not_yours", e.key());
    }

    private boolean active(String login) {
        return owner().jdbc.sql("SELECT is_active FROM dbo.app_user WHERE login = :l")
                .param("l", login).query(Boolean.class).single();
    }

    @Test
    void depositorAdministratorManagesOwnCompany() {
        String own = depositorId(USER, DEPOSITOR);
        String other = depositorId(OTHER_USER, OTHER_DEPOSITOR);
        String adminId = create(DEP_ADMIN, "depositor_admin", List.of(own), true, null);
        String peerId = create(PEER, "depositor", List.of(own), true, null);
        String foreignId = create(FOREIGN, "depositor", List.of(other), true, null);
        create(OPERATOR, "staff", List.of(), false, List.of("WH-ALA"));

        PortalUser actor = as(DEP_ADMIN);
        Set<String> seen = logins(team.list(actor));
        assertTrue(seen.contains(PEER), "своего не видно: " + seen);
        assertFalse(seen.contains(DEP_ADMIN), "себя видно в списке");
        assertFalse(seen.contains(FOREIGN), "видно человека чужой компании");
        assertFalse(seen.contains(OPERATOR), "видно складского");

        team.setActive(actor, peerId, false);
        assertFalse(active(PEER), "не заблокирован");
        assertTrue(logins(team.list(actor)).contains(PEER), "заблокированный пропал из списка — не разблокировать");
        team.setActive(actor, peerId, true);
        assertTrue(active(PEER), "не разблокирован");

        Map<String, Object> issued = team.issuePassword(actor, peerId);
        assertEquals(PEER, issued.get("login"));
        PortalUser peer = authService.authenticate(PEER, String.valueOf(issued.get("password")));
        assertTrue(peer.mustChangePassword(), "выданный пароль — временный");

        notYours(() -> team.setActive(actor, foreignId, false));
        notYours(() -> team.issuePassword(actor, foreignId));
        notYours(() -> team.setActive(actor, adminId, false));   // себя — нельзя
        notYours(() -> team.setActive(actor, "not-a-uuid", false));
        assertTrue(active(FOREIGN) && active(DEP_ADMIN), "чужой или сам заблокирован");

        // блокировка — в журнале под логином того, кто блокировал
        Long journaled = owner().jdbc.sql("""
                        SELECT count(*) FROM dbo.audit_log
                         WHERE object_type = 'app_user' AND object_id = :id AND actor = :a
                           AND jsonb_exists(changes, 'is_active')
                        """).param("id", peerId).param("a", DEP_ADMIN).query(Long.class).single();
        assertTrue(journaled >= 2, "блокировка и разблокировка не попали в журнал: " + journaled);
    }

    @Test
    void warehouseOperatorManagesUsersWithinHisWarehouses() {
        create(OPERATOR, "staff", List.of(), false, List.of("WH-ALA"));
        String keeperId = create(KEEPER, "storekeeper", List.of(), false, List.of("WH-ALA"));
        String otherId = create(KEEPER_OTHER, "storekeeper", List.of(), false, List.of("WH-KGD"));
        String bothId = create(KEEPER_BOTH, "storekeeper", List.of(), false, List.of("WH-ALA", "WH-KGD"));
        String allId = create(KEEPER_ALL, "storekeeper", List.of(), true, null);

        PortalUser actor = as(OPERATOR);
        Set<String> seen = logins(team.list(actor));
        assertTrue(seen.contains(KEEPER), "своего склада не видно: " + seen);
        for (String login : List.of(KEEPER_OTHER, KEEPER_BOTH, KEEPER_ALL, OPERATOR)) {
            assertFalse(seen.contains(login), "видно того, кем оператор не управляет: " + login);
        }
        team.setActive(actor, keeperId, false);
        assertFalse(active(KEEPER));
        for (String id : List.of(otherId, bothId, allId)) {
            notYours(() -> team.setActive(actor, id, false));
        }
    }

    /** Без права — отказ, даже если человек той же компании. */
    @Test
    void plainDepositorHasNoTeam() {
        create(PEER, "depositor", List.of(depositorId(USER, DEPOSITOR)), true, null);
        PortalUser actor = as(PEER);
        PortalException e = assertThrows(PortalException.class, () -> team.list(actor));
        assertEquals(403, e.getStatusCode().value());
        assertEquals("error.access.permission", e.key());
    }

    /** Снятое у роли право закрывает вкладку сразу. */
    @Test
    void revokedRightClosesTheTeam() {
        create(OPERATOR, "staff", List.of(), false, List.of("WH-ALA"));
        PortalUser actor = as(OPERATOR);
        team.list(actor);
        revokePermission("staff", "users.warehouse");
        assertThrows(PortalException.class, () -> team.list(actor));
    }

    private static void refused(String key, Runnable action) {
        PortalException e = assertThrows(PortalException.class, action::run);
        assertEquals(403, e.getStatusCode().value(), key);
        assertEquals(key, e.key());
    }

    private Map<String, Object> row(String login) {
        return owner().jdbc.sql("""
                        SELECT u.all_depositors, u.all_warehouses, r.code AS role,
                               (SELECT array_to_string(array_agg(depositor_id::text), ',') FROM dbo.user_depositor_access a
                                 WHERE a.user_id = u.user_id) AS deps,
                               (SELECT array_to_string(array_agg(warehouse_id), ',') FROM dbo.user_warehouse_access a
                                 WHERE a.user_id = u.user_id) AS whs
                          FROM dbo.app_user u JOIN dbo.enum_user_role r ON r.id = u.role_id WHERE u.login = :l
                        """).param("l", login).query().singleRow();
    }

    private static NewUser newUser(String role, List<String> deps, Boolean all, List<String> whs) {
        return new NewUser(NEW_ONE, "Новый Проверочный", "Проверка", null, role, deps, all, whs);
    }

    /** Менеджер: люди своих клиентов, в том числе администратор поклажедателя; заводит — для своих. */
    @Test
    void managerManagesAndCreatesForOwnClients() {
        String own = depositorId(USER, DEPOSITOR);
        String other = depositorId(OTHER_USER, OTHER_DEPOSITOR);
        create(MANAGER, "manager", List.of(own), true, null);
        create(PEER, "depositor", List.of(own), true, null);
        String depAdminId = create(DEP_ADMIN, "depositor_admin", List.of(own), true, null);
        create(FOREIGN, "depositor", List.of(other), true, null);
        create(MANAGER_OTHER, "manager", List.of(own), true, null);

        PortalUser actor = as(MANAGER);
        Set<String> seen = logins(team.list(actor));
        assertTrue(seen.containsAll(Set.of(PEER, DEP_ADMIN)), "своих клиентов не видно: " + seen);
        for (String login : List.of(FOREIGN, MANAGER_OTHER, MANAGER)) {
            assertFalse(seen.contains(login), "видно того, кем менеджер не управляет: " + login);
        }
        team.setActive(actor, depAdminId, false);
        assertFalse(active(DEP_ADMIN));
        team.setActive(actor, depAdminId, true);
        assertTrue(active(DEP_ADMIN), "блокировка не снимается тем же правом");

        Map<String, Object> options = team.options(actor);
        @SuppressWarnings("unchecked")
        Set<String> roles = ((List<Map<String, Object>>) options.get("roles")).stream()
                .map(r -> String.valueOf(r.get("code"))).collect(Collectors.toSet());
        assertTrue(roles.containsAll(Set.of("depositor", "depositor_admin")), "роли для заведения: " + roles);
        assertFalse(roles.contains("manager") || roles.contains("staff"), "менеджер заводит не своего вида: " + roles);

        refused("error.team.create_forbidden", () -> team.create(actor, newUser("depositor", List.of(other), false, null)));
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("manager", List.of(own), false, null)));
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("storekeeper", List.of(), false,
                List.of("WH-ALA"))));

        Map<String, Object> created = team.create(actor, newUser("depositor_admin", List.of(own), false, null));
        PortalUser fresh = authService.authenticate(NEW_ONE, String.valueOf(created.get("password")));
        assertTrue(fresh.mustChangePassword(), "пароль нового — не временный");
        Map<String, Object> made = row(NEW_ONE);
        assertEquals("depositor_admin", made.get("role"));
        assertEquals(own, made.get("deps"), "клиент нового не тот");
        assertEquals(true, made.get("all_warehouses"));
        assertTrue(logins(team.list(actor)).contains(NEW_ONE), "заведённого нет в списке");
    }

    /** Начальник отдела продаж: менеджеры и люди всех клиентов, но не администраторы и не начальники. */
    @Test
    void salesHeadManagesManagersAndAllClients() {
        String other = depositorId(OTHER_USER, OTHER_DEPOSITOR);
        create(HEAD, "sales_head", List.of(), true, null);
        create(MANAGER, "manager", List.of(depositorId(USER, DEPOSITOR)), true, null);
        create(FOREIGN, "depositor", List.of(other), true, null);
        create(HEAD_OTHER, "sales_head", List.of(), true, null);
        create(OPERATOR, "staff", List.of(), false, List.of("WH-ALA"));

        PortalUser actor = as(HEAD);
        Set<String> seen = logins(team.list(actor));
        assertTrue(seen.containsAll(Set.of(MANAGER, FOREIGN)), "менеджера или клиента не видно: " + seen);
        for (String login : List.of(HEAD_OTHER, HEAD, OPERATOR, ADMIN)) {
            assertFalse(seen.contains(login), "видно того, кем начальник не управляет: " + login);
        }
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("admin", List.of(), true, null)));
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("sales_head", List.of(), true, null)));

        team.create(actor, newUser("manager", List.of(), true, null));
        Map<String, Object> made = row(NEW_ONE);
        assertEquals("manager", made.get("role"));
        assertEquals(true, made.get("all_depositors"), "новому менеджеру не выданы все клиенты");
        assertTrue(logins(team.list(actor)).contains(NEW_ONE));
    }

    /** Оператор склада заводит на своих складах и только роль вида «Склад». */
    @Test
    void operatorCreatesOnOwnWarehouses() {
        create(OPERATOR, "staff", List.of(), false, List.of("WH-ALA"));
        PortalUser actor = as(OPERATOR);
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("storekeeper", List.of(), false,
                List.of("WH-KGD"))));
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("storekeeper", List.of(), false,
                List.of())));
        refused("error.team.create_forbidden", () -> team.create(actor, newUser("depositor",
                List.of(depositorId(USER, DEPOSITOR)), false, null)));

        team.create(actor, newUser("storekeeper", List.of(), false, List.of("WH-ALA")));
        Map<String, Object> made = row(NEW_ONE);
        assertEquals("WH-ALA", made.get("whs"));
        assertEquals(false, made.get("all_warehouses"));
        assertEquals(true, made.get("all_depositors"), "складскому не выданы все клиенты");
        assertTrue(logins(team.list(actor)).contains(NEW_ONE), "заведённого оператором нет в его списке");
    }

    /** Администратор поклажедателя людей не заводит (решение 27.11.2026). */
    @Test
    void depositorAdministratorDoesNotCreate() {
        create(DEP_ADMIN, "depositor_admin", List.of(depositorId(USER, DEPOSITOR)), true, null);
        PortalUser actor = as(DEP_ADMIN);
        refused("error.access.permission", () -> team.create(actor, newUser("depositor",
                List.of(depositorId(USER, DEPOSITOR)), false, null)));
        @SuppressWarnings("unchecked")
        List<Object> roles = (List<Object>) team.options(actor).get("roles");
        assertTrue(roles.isEmpty(), "экран предложит заводить: " + roles);
    }

    /**
     * Аудит 28.11, S2: временный пароль одному человеку — не чаще раза
     * в 5 минут; сменил выданный — можно снова.
     */
    @Test
    void temporaryPasswordIsNotIssuedTwiceInARow() {
        String own = depositorId(USER, DEPOSITOR);
        create(DEP_ADMIN, "depositor_admin", List.of(own), true, null);
        String peerId = create(PEER, "depositor", List.of(own), true, null);
        PortalUser actor = as(DEP_ADMIN);
        team.issuePassword(actor, peerId);
        PortalException e = assertThrows(PortalException.class, () -> team.issuePassword(actor, peerId));
        assertEquals(429, e.getStatusCode().value());
        assertEquals("error.team.password_too_often", e.key());

        // человек сменил выданный пароль — снова можно
        owner().jdbc.sql("UPDATE dbo.app_user SET must_change_password = false WHERE login = :l")
                .param("l", PEER).update();
        team.issuePassword(actor, peerId);
    }

    /**
     * Смена пароля «положена», а отметки, когда пароль менялся, нет
     * (учётка заведена до V-отметок или правкой базы): правило «не чаще
     * раза в 5 минут» не должно падать на пустом сравнении — пароль
     * выдаётся. Находка анализатора IDE 29.11.2026.
     */
    @Test
    void passwordIsIssuedWhenChangeTimeIsUnknown() {
        String own = depositorId(USER, DEPOSITOR);
        create(DEP_ADMIN, "depositor_admin", List.of(own), true, null);
        String peerId = create(PEER, "depositor", List.of(own), true, null);
        owner().jdbc.sql("UPDATE dbo.app_user SET must_change_password = true, password_changed_at = NULL"
                        + " WHERE login = :l").param("l", PEER).update();
        team.issuePassword(as(DEP_ADMIN), peerId);
    }
}
