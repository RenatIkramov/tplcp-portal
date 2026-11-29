package com.ahlers.portal3pl.browser;

import com.ahlers.portal3pl.admin.AdminUserService;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Личный кабинет → «Пользователи» (V162).
 *
 * <p>Администратор поклажедателя видит человека своей компании, блокирует
 * его вторым нажатием, разблокирует и выдаёт временный пароль — пароль
 * показывается на экране. Менеджер заводит пользователя своему клиенту
 * (V163). У обычного клиента вкладок в кабинете нет.
 * Люди проверки ({@code p.team.*.test@}) удаляются после.
 */
class TeamScreenTest extends BrowserTestBase {

    private static final String PASSWORD = "Parol-2026";
    private static final String DEP_ADMIN = "p.team.uiadmin.test@ahlers.com";
    private static final String PEER = "p.team.uipeer.test@ahlers.com";
    private static final String MANAGER = "p.team.uimanager.test@ahlers.com";
    private static final String NEW_ONE = "p.team.uinew.test@ahlers.com";

    @Autowired
    AdminUserService admins;

    @AfterEach
    void removeTestUsers() {
        for (String table : List.of("user_depositor_access", "user_warehouse_access")) {
            owner().jdbc.sql("DELETE FROM dbo." + table + " WHERE user_id IN"
                    + " (SELECT user_id FROM dbo.app_user WHERE login LIKE 'p.team.%.test@%')").update();
        }
        owner().jdbc.sql("DELETE FROM dbo.app_user WHERE login LIKE 'p.team.%.test@%'").update();
    }

    private String create(String login, String role) {
        String id = String.valueOf(admins.create(portalAdmin(), new AdminUserService.Profile(login,
                "Проверка " + login, role, "Проверка", "Проверка", null,
                List.of(depositorId(USER, DEPOSITOR))), PASSWORD).get("userId"));
        // выданный пароль сменён — иначе вход упрётся в окно смены пароля
        owner().jdbc.sql("UPDATE dbo.app_user SET must_change_password = false, locale_id ="
                        + " (SELECT locale_id FROM dbo.dictionary_locale WHERE code = 'ru') WHERE user_id = :id::uuid")
                .param("id", id).update();
        return id;
    }

    private boolean active(String login) {
        return Boolean.TRUE.equals(owner().jdbc.sql("SELECT is_active FROM dbo.app_user WHERE login = :l")
                .param("l", login).query(Boolean.class).single());
    }

    @Test
    void depositorAdministratorBlocksAndIssuesPassword() {
        create(DEP_ADMIN, "depositor_admin");
        String peerId = create(PEER, "depositor");
        signInUi(DEP_ADMIN, PASSWORD);
        page.evaluate("() => openProfile()");
        page.waitForSelector("#profileTabs [data-profile-tab='users']");
        page.click("#profileTabs [data-profile-tab='users']");
        String row = "#teamTable tr[data-team-user='" + peerId + "']";
        page.waitForSelector(row);
        assertEquals(0, page.querySelectorAll("#teamTable td:has-text('" + DEP_ADMIN + "')").size(),
                "себя видно в списке");

        // первое нажатие только спрашивает
        page.click(row + " [data-team-block]");
        waitForQuiet();
        assertTrue(active(PEER), "заблокирован с первого нажатия");
        page.click(row + " [data-team-block]");
        page.waitForSelector(row + " [data-team-unblock]");
        assertFalse(active(PEER), "не заблокирован");

        page.click(row + " [data-team-unblock]");
        page.waitForSelector(row + " [data-team-password]");
        assertTrue(active(PEER), "не разблокирован");

        page.click(row + " [data-team-password]");
        page.waitForSelector("#teamPassword");
        assertTrue(page.textContent("#teamPassword").contains(PEER), "пароль показан без логина");
        assertEquals(Boolean.TRUE, owner().jdbc.sql("SELECT must_change_password FROM dbo.app_user WHERE login = :l")
                .param("l", PEER).query(Boolean.class).single(), "выданный пароль — не временный");
        assertNoJsErrors();
    }

    /** Менеджер заводит пользователя своему клиенту: окно, роль, клиент, пароль на экране. */
    @Test
    void managerCreatesUserForOwnClient() {
        create(MANAGER, "manager");
        signInUi(MANAGER, PASSWORD);
        page.evaluate("() => openProfile()");
        page.waitForSelector("#profileTabs [data-profile-tab='users']");
        page.click("#profileTabs [data-profile-tab='users']");
        page.waitForSelector("#teamCreateBtn");
        page.click("#teamCreateBtn");
        page.waitForSelector("#teamCreate");
        page.fill("#teamNewLogin", NEW_ONE);
        page.fill("#teamNewName", "Новый Экранный");
        page.selectOption("#teamNewRole", "depositor");
        page.waitForSelector("#teamNewClient");
        assertEquals(1, page.querySelectorAll("#teamNewClient option").size(), "предложены чужие клиенты");
        page.click("#teamNewSave");
        page.waitForSelector("#teamPassword");
        assertTrue(page.textContent("#teamPassword").contains(NEW_ONE), "пароль показан без логина");
        assertEquals(depositorId(USER, DEPOSITOR), owner().jdbc.sql("""
                        SELECT a.depositor_id::text FROM dbo.user_depositor_access a
                          JOIN dbo.app_user u ON u.user_id = a.user_id WHERE u.login = :l
                        """).param("l", NEW_ONE).query(String.class).single(), "клиент нового не тот");
        page.waitForSelector("#teamTable td:has-text('" + NEW_ONE + "')");
        assertNoJsErrors();
    }

    /** У клиента без права кабинет прежний — вкладок нет. */
    @Test
    void plainClientHasNoUsersTab() {
        signInUi(USER, USER_PASSWORD);
        page.evaluate("() => openProfile()");
        page.waitForSelector("#profileContent h2");
        assertEquals(0, page.querySelectorAll("#profileTabs").size(), "у клиента вкладка «Пользователи»");
        assertNoJsErrors();
    }
}
