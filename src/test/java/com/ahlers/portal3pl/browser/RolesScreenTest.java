package com.ahlers.portal3pl.browser;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * «Общие справочники» → «Роли» (V161).
 *
 * <p>Список показывает стандартные роли; новая роль заводится с экрана
 * с видом и правами, сохраняется в базу и удаляется вторым нажатием.
 * У администратора права не снимаются — галочки серые. Роль проверки
 * ({@code qa_screen}) удаляется после.
 */
class RolesScreenTest extends BrowserTestBase {

    private static final String ROLE = "qa_screen";

    @AfterEach
    void removeRole() {
        owner().jdbc.sql("SELECT dbo.admin_role_delete(code) FROM dbo.enum_user_role WHERE code = :c")
                .param("c", ROLE).query().listOfRows();
    }

    private List<String> stored() {
        return owner().jdbc.sql("""
                        SELECT p.perm_code FROM dbo.role_permission p
                          JOIN dbo.enum_user_role r ON r.id = p.role_id
                         WHERE r.code = :c ORDER BY 1
                        """).param("c", ROLE).query(String.class).list();
    }

    private void openRoles() {
        page.evaluate("() => { showView('admin'); showAdminGroup('directories'); showAdminSub('roles'); }");
        page.waitForSelector("#admin-sub-roles.active #rolesTable tbody tr");
    }

    @Test
    void roleIsCreatedAndDeletedFromTheScreen() {
        localeOf(portalAdmin(), "ru");
        signInUi(ADMIN, ADMIN_PASSWORD);
        openRoles();
        for (String code : List.of("admin", "manager", "sales_head", "depositor", "depositor_admin", "staff", "storekeeper")) {
            assertEquals(1, page.querySelectorAll("#rolesTable tr[data-role='" + code + "']").size(),
                    "в списке нет роли " + code);
        }

        // у администратора права не снимаются
        page.click("#rolesTable tr[data-role='admin']");
        page.waitForSelector("#admin-sub-roles input.role-perm");
        assertTrue(page.isDisabled("#admin-sub-roles input.role-perm[data-perm='admin.roles']"),
                "у администратора можно снять право");
        page.click("#rolesBack");

        page.click("#rolesCreate");
        page.waitForSelector("#roleCode");
        page.fill("#roleCode", ROLE);
        page.fill("#roleName_en", "QA screen role");
        page.selectOption("#roleKind", "warehouse");
        // V162: право «своей компании» — только у вида «Поклажедатель»
        assertTrue(page.isDisabled("#admin-sub-roles input.role-perm[data-perm='users.company']"),
                "складской роли предложено право «пользователи своей компании»");
        assertFalse(page.isDisabled("#admin-sub-roles input.role-perm[data-perm='users.warehouse']"),
                "складской роли не дают право «пользователи своего склада»");
        page.check("#admin-sub-roles input.role-perm[data-perm='dir.sku']");
        page.check("#admin-sub-roles input.role-perm[data-perm='view.billing']");
        page.click("#roleSave");
        page.waitForSelector("#rolesTable tr[data-role='" + ROLE + "']");
        waitForQuiet();
        assertEquals(List.of("dir.sku", "view.billing"), stored(), "права новой роли не сохранились");
        assertEquals("warehouse", owner().jdbc.sql("SELECT role_kind FROM dbo.enum_user_role WHERE code = :c")
                .param("c", ROLE).query(String.class).single());

        page.click("#rolesTable tr[data-role='" + ROLE + "']");
        page.waitForSelector("#roleDelete");
        page.click("#roleDelete");
        page.click("#roleDelete");
        page.waitForSelector("#rolesTable");
        waitForQuiet();
        assertEquals(0, page.querySelectorAll("#rolesTable tr[data-role='" + ROLE + "']").size(),
                "удалённая роль осталась в списке");
        assertEquals(0L, owner().jdbc.sql("SELECT count(*) FROM dbo.enum_user_role WHERE code = :c")
                .param("c", ROLE).query(Long.class).single());
        assertNoJsErrors();
    }
}
