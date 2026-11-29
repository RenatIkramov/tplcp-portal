package com.ahlers.portal3pl;

import com.ahlers.portal3pl.admin.AdminUserService;
import com.ahlers.portal3pl.admin.RoleService;
import com.ahlers.portal3pl.audit.AuditService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.catalog.SkuWriteService;
import com.ahlers.portal3pl.common.PortalException;
import com.ahlers.portal3pl.config.CurrentUser;
import com.ahlers.portal3pl.config.DepositorContext;
import com.ahlers.portal3pl.documents.DocumentType;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import java.util.List;
import java.util.Map;
import java.util.Set;

import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Роли и права доступа (V161, решения заказчика 27.11.2026).
 *
 * <p>Стандартные роли — с видом и правами; кладовщик справочники
 * и документы не заводит; снятое у роли право действует сразу,
 * без нового входа; правила экрана «Роли» держит сервер.
 *
 * <p>Роли и люди проверки заводятся с префиксом {@code qa_} /
 * {@code p.role.test@} и удаляются после; права стандартных ролей
 * возвращает {@link PersonalSettings}.
 */
class RoleTest extends PortalTestBase {

    private static final String ROLE = "qa_role";
    private static final String PERSON = "p.role.test@ahlers.com";

    @Autowired
    RoleService roles;

    @Autowired
    AdminUserService admins;

    @Autowired
    AuditService audit;

    @Autowired
    SkuWriteService sku;

    @Autowired
    CurrentUser currentUser;

    @AfterEach
    void removeCreated() {
        for (String table : List.of("user_depositor_access", "user_warehouse_access")) {
            owner().jdbc.sql("DELETE FROM dbo." + table
                            + " WHERE user_id IN (SELECT user_id FROM dbo.app_user WHERE login = :l)")
                    .param("l", PERSON).update();
        }
        owner().jdbc.sql("DELETE FROM dbo.app_user WHERE login = :l").param("l", PERSON).update();
        owner().jdbc.sql("SELECT dbo.admin_role_delete(code) FROM dbo.enum_user_role WHERE code LIKE 'qa\\_%'")
                .query().listOfRows();
    }

    @SuppressWarnings("unchecked")
    private Map<String, Object> role(Map<String, Object> catalog, String code) {
        return ((List<Map<String, Object>>) catalog.get("roles")).stream()
                .filter(r -> code.equals(r.get("code"))).findFirst().orElse(null);
    }

    @SuppressWarnings("unchecked")
    private Set<String> perms(Map<String, Object> role) {
        return Set.copyOf((List<String>) role.get("permissions"));
    }

    private static void refused(int status, String key, Runnable action) {
        PortalException e = assertThrows(PortalException.class, action::run);
        assertEquals(status, e.getStatusCode().value(), key);
        assertEquals(key, e.key(), "не тот отказ");
    }

    private RoleService.Role draft(String kind, List<String> perms) {
        return new RoleService.Role(ROLE, Map.of("en", "QA role", "ru", "Роль проверки"), kind, perms);
    }

    private void person(String roleCode) {
        admins.create(portalAdmin(), new AdminUserService.Profile(PERSON, "Проверка Ролей", roleCode,
                "Проверка", "Ahlers Logistics", null, List.of()), "Parol-2026");
    }

    @Test
    void standardRolesHaveKindsAndRights() {
        Map<String, Object> catalog = roles.catalog(portalAdmin());
        Set<String> all = Set.copyOf(jdbc.sql("SELECT perm_code FROM dbo.permission").query(String.class).list());
        // V165: у администратора — свой вид и все права, подходящие ему
        Set<String> fitting = Set.copyOf(jdbc.sql(
                "SELECT perm_code FROM dbo.permission WHERE role_kind IS NULL OR role_kind = 'admin'")
                .query(String.class).list());
        assertEquals(fitting, perms(role(catalog, "admin")), "у администратора не все права своего вида");
        assertTrue(all.containsAll(fitting));
        assertEquals("admin", role(catalog, "admin").get("roleKind"));
        assertEquals("office", role(catalog, "manager").get("roleKind"));
        assertEquals("depositor", role(catalog, "depositor").get("roleKind"));
        assertEquals("warehouse", role(catalog, "staff").get("roleKind"), "оператор склада — не складская роль");
        Map<String, Object> keeper = role(catalog, "storekeeper");
        assertEquals("warehouse", keeper.get("roleKind"));
        assertEquals(Set.of("view.billing", "view.services"), perms(keeper), "кладовщик что-то заводит");
        assertTrue(perms(role(catalog, "staff")).contains("dir.kits"), "оператор склада потерял состав комплекта");
        assertTrue(perms(role(catalog, "staff")).contains("users.warehouse"), "оператор склада не управляет своими");
        // V162: администратор поклажедателя — права поклажедателя и «своей компании»
        Map<String, Object> depAdmin = role(catalog, "depositor_admin");
        assertEquals("depositor", depAdmin.get("roleKind"));
        Set<String> expected = new java.util.HashSet<>(perms(role(catalog, "depositor")));
        expected.add("users.company");
        assertEquals(expected, perms(depAdmin));
        // V163: менеджер — люди своих клиентов, начальник отдела продаж — ещё и менеджеры
        assertTrue(perms(role(catalog, "manager")).containsAll(Set.of("users.clients", "users.create")));
        assertTrue(perms(role(catalog, "staff")).contains("users.create"), "оператор склада не заводит людей");
        assertFalse(perms(depAdmin).contains("users.create"), "администратор поклажедателя заводит людей");
        Set<String> head = new java.util.HashSet<>(perms(role(catalog, "manager")));
        head.add("users.managers");
        assertEquals(head, perms(role(catalog, "sales_head")));
        assertEquals("office", role(catalog, "sales_head").get("roleKind"));
        for (String code : List.of("admin", "manager", "sales_head", "depositor", "depositor_admin", "staff",
                "storekeeper")) {
            assertEquals(Boolean.TRUE, role(catalog, code).get("isSystem"), code + " — не стандартная");
        }
    }

    /** Кладовщик смотрит, но справочники и документы не заводит — отказ сервера, не только экрана. */
    @Test
    void storekeeperCreatesNeitherDirectoriesNorDocuments() {
        person("storekeeper");
        DepositorContext.set(PERSON, depositorId(USER, DEPOSITOR));
        refused(403, "error.access.sku", () -> sku.createSku(Map.of("code", "QA-ROLE-1", "name", "Нельзя", "uom_id", 1)));
        for (DocumentType type : List.of(DocumentType.RECEIPTS, DocumentType.ORDERS, DocumentType.TRANSFERS)) {
            assertThrows(PortalException.class, () -> currentUser.requireMayCreate(type), type + " создан кладовщиком");
        }
        assertFalse(currentUser.has("excel.sku"), "кладовщик грузит товары из Excel");
        assertEquals("warehouse", currentUser.settings().get("roleKind"));
    }

    /** Снятое у роли право действует на следующем же запросе, без нового входа. */
    @Test
    void revokedRightActsAtOnce() {
        signIn();
        assertTrue(currentUser.has("dir.sku"));
        revokeFromClient("dir.sku");
        refused(403, "error.access.sku", () -> sku.createSku(Map.of("code", "QA-ROLE-2", "name", "Нельзя", "uom_id", 1)));
        @SuppressWarnings("unchecked")
        java.util.Collection<String> now = (java.util.Collection<String>) currentUser.settings().get("permissions");
        assertFalse(now.contains("dir.sku"), "экран получил снятое право");
    }

    @Test
    void ownRoleIsCreatedJournaledAndDeleted() {
        PortalUser admin = portalAdmin();
        signInAs(ADMIN, null);   // журнал пишет действия того, кто вошёл
        Map<String, Object> created = role(roles.save(admin, null, draft("warehouse", List.of("dir.sku"))), ROLE);
        assertEquals("warehouse", created.get("roleKind"));
        assertEquals(Set.of("dir.sku"), perms(created));
        assertEquals(Boolean.FALSE, created.get("isSystem"));
        assertEquals("Роль проверки", roles.names(admin, ROLE).get("ru"));

        // без людей вид меняется, права — тоже
        Map<String, Object> saved = role(roles.save(admin, ROLE,
                draft("office", List.of("dir.sku", "view.billing"))), ROLE);
        assertEquals("office", saved.get("roleKind"));
        assertEquals(Set.of("dir.sku", "view.billing"), perms(saved));

        List<Map<String, Object>> history = audit.history(admin, "role", ROLE, null, null);
        assertFalse(history.isEmpty(), "правка роли не попала в журнал");

        assertNull(role(roles.delete(admin, ROLE), ROLE), "роль не удалилась");
    }

    @Test
    void serverKeepsTheRules() {
        PortalUser admin = portalAdmin();
        refused(400, "error.role.code_invalid", () -> roles.save(admin, null,
                new RoleService.Role("Bad Code", Map.of("en", "x"), "office", List.of())));
        refused(409, "error.role.code_taken", () -> roles.save(admin, null,
                new RoleService.Role("manager", Map.of("en", "x"), "office", List.of())));
        refused(400, "error.role.name_required", () -> roles.save(admin, null,
                new RoleService.Role(ROLE, Map.of("en", " "), "office", List.of())));
        refused(400, "error.role.kind_unknown", () -> roles.save(admin, null, draft("boss", List.of())));
        refused(400, "error.role.permission_unknown", () -> roles.save(admin, null, draft("office", List.of("fly"))));
        // право «своей компании» — только у роли вида «Поклажедатель» (V162)
        refused(400, "error.role.permission_kind", () -> roles.save(admin, null,
                draft("warehouse", List.of("users.company"))));
        refused(400, "error.role.permission_kind", () -> roles.save(admin, null,
                draft("office", List.of("users.warehouse"))));
        // V165 (аудит 28.11, S1): права администрирования — только у вида «Администрирование»
        for (String kind : List.of("depositor", "warehouse", "office")) {
            refused(400, "error.role.permission_kind", () -> roles.save(admin, null,
                    draft(kind, List.of("admin.users"))));
        }
        refused(409, "error.role.admin_fixed", () -> roles.save(admin, "admin",
                new RoleService.Role(null, Map.of("en", "Administrator"), "admin", List.of("dir.sku"))));
        refused(409, "error.role.kind_locked", () -> roles.save(admin, "storekeeper",
                new RoleService.Role(null, Map.of("en", "Storekeeper"), "office", List.of())));
        refused(409, "error.role.system", () -> roles.delete(admin, "storekeeper"));
        refused(404, "error.role.unknown", () -> roles.delete(admin, "qa_nobody"));

        // своя роль с человеком: вид не меняется, удалить нельзя
        roles.save(admin, null, draft("warehouse", List.of()));
        person(ROLE);
        refused(409, "error.role.kind_locked", () -> roles.save(admin, ROLE, draft("office", List.of())));
        refused(409, "error.role.in_use", () -> roles.delete(admin, ROLE));
    }

    /** Экран ролей — по праву «Роли и права»; у клиента его нет. */
    @Test
    void rolesNeedTheirRight() {
        PortalUser client = authService.authenticate(USER, USER_PASSWORD);
        refused(403, "error.access.permission", () -> roles.catalog(client));
        refused(403, "error.access.permission", () -> roles.save(client, null, draft("office", List.of())));
        DepositorContext.clear();
    }

    /**
     * Аудит 28.11, S1: кабинет не даёт выдать права администрирования —
     * роль вида «Администрирование» ни менеджеру, ни начальнику, ни
     * оператору не предлагается, а другой вид таких прав не держит.
     */
    @Test
    void cabinetNeverOffersAdministrationRoles() {
        PortalUser admin = portalAdmin();
        roles.save(admin, null, new RoleService.Role(ROLE, Map.of("en", "QA admin"), "admin",
                List.of("admin.directories")));
        String own = depositorId(USER, DEPOSITOR);
        Map<String, AdminUserService.Profile> people = Map.of(
                "manager", new AdminUserService.Profile("p.role.mgr.test@ahlers.com", "Проверка", "manager",
                        null, null, null, List.of(own)),
                "sales_head", new AdminUserService.Profile("p.role.head.test@ahlers.com", "Проверка", "sales_head",
                        null, null, null, List.of(), true, true, null),
                "staff", new AdminUserService.Profile("p.role.staff.test@ahlers.com", "Проверка", "staff",
                        null, null, null, List.of(), true, false, List.of("WH-ALA")));
        try {
            people.forEach((role, p) -> {
                admins.create(admin, p, "Parol-2026");
                List<String> offered = jdbc.sql("SELECT code FROM dbo.team_roles(:l::text)")
                        .param("l", p.login()).query(String.class).list();
                assertFalse(offered.isEmpty(), role + ": заводить некого — проверка ничего не проверила");
                assertFalse(offered.contains(ROLE) || offered.contains("admin"),
                        role + " может завести администратора: " + offered);
            });
        } finally {
            for (String table : List.of("user_depositor_access", "user_warehouse_access")) {
                owner().jdbc.sql("DELETE FROM dbo." + table + " WHERE user_id IN"
                        + " (SELECT user_id FROM dbo.app_user WHERE login LIKE 'p.role.%.test@%')").update();
            }
            owner().jdbc.sql("DELETE FROM dbo.app_user WHERE login LIKE 'p.role.%.test@%'").update();
        }
        List<String> kinds = jdbc.sql("""
                        SELECT DISTINCT r.role_kind FROM dbo.enum_user_role r
                          JOIN dbo.role_permission p ON p.role_id = r.id WHERE p.perm_code LIKE 'admin.%'
                        """).query(String.class).list();
        assertEquals(List.of("admin"), kinds, "права администрирования у роли не того вида");
    }

    /** Аудит 28.11, C1: клиент видит начальника отдела продаж среди своих менеджеров. */
    @Test
    void salesHeadIsAManagerForTheClient() {
        String own = depositorId(USER, DEPOSITOR);
        admins.create(portalAdmin(), new AdminUserService.Profile(PERSON, "Проверка Начальника", "sales_head",
                "Начальник отдела продаж", "Ahlers Logistics", null, List.of(own)), "Parol-2026");
        Boolean yours = jdbc.sql("SELECT is_yours FROM dbo.contact_managers(:d::uuid) WHERE email = :l")
                .param("d", own).param("l", PERSON).query(Boolean.class).optional().orElse(null);
        assertEquals(Boolean.TRUE, yours, "начальника отдела продаж нет среди менеджеров клиента");
    }
}
