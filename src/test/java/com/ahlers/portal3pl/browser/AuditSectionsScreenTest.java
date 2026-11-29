package com.ahlers.portal3pl.browser;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * «Журнал действий» → «Что журналировать и сколько хранить» (V160).
 *
 * <p>Разделы видны с числом записей и местом; у трёх неотключаемых
 * галочка серая; снятая галочка и срок сохраняются сразу. Настройка
 * раздела «Каталог отчётов» запоминается до проверки и возвращается
 * после — у заказчика она могла быть выставлена руками.
 */
class AuditSectionsScreenTest extends BrowserTestBase {

    private boolean wasEnabled;
    private Integer wasMonths;

    @BeforeEach
    void remember() {
        var row = owner().jdbc.sql("SELECT is_enabled, retention_months FROM dbo.audit_section WHERE section_code = 'reports'")
                .query().singleRow();
        wasEnabled = (Boolean) row.get("is_enabled");
        wasMonths = (Integer) row.get("retention_months");
    }

    @AfterEach
    void restore() {
        owner().jdbc.sql("UPDATE dbo.audit_section SET is_enabled = :e, retention_months = :m WHERE section_code = 'reports'")
                .param("e", wasEnabled).param("m", wasMonths).update();
    }

    private Object stored(String column) {
        return owner().jdbc.sql("SELECT " + column + " FROM dbo.audit_section WHERE section_code = 'reports'")
                .query().singleRow().get(column);
    }

    @Test
    void sectionsAreSwitchedAndKeptFromTheScreen() {
        owner().jdbc.sql("UPDATE dbo.audit_section SET is_enabled = true, retention_months = NULL WHERE section_code = 'reports'")
                .update();
        localeOf(portalAdmin(), "ru");
        signInUi(ADMIN, ADMIN_PASSWORD);
        page.evaluate("() => { showView('admin'); showAdminGroup('logs'); showAdminSub('audit'); }");
        page.waitForSelector("#admin-sub-audit.active #auditSections summary");
        page.click("#auditSections summary");
        page.waitForSelector("#auditSectionsTable tbody tr");

        assertEquals(11, page.querySelectorAll("#auditSectionsTable tbody tr").size(), "разделов на экране");
        assertTrue(page.isDisabled("tr[data-section='users'] .audit-section-on"), "раздел пользователей можно выключить");
        assertFalse(page.isDisabled("tr[data-section='reports'] .audit-section-on"), "раздел отчётов нельзя выключить");

        page.click("tr[data-section='reports'] .audit-section-on");
        page.waitForFunction("() => { const c = document.querySelector(\"tr[data-section='reports'] .audit-section-on\");"
                + " return c && !c.checked; }");
        waitForQuiet();
        assertEquals(false, stored("is_enabled"), "снятая галочка не сохранилась");

        page.fill("tr[data-section='reports'] .audit-section-months", "6");
        page.press("tr[data-section='reports'] .audit-section-months", "Tab");
        waitForQuiet();
        assertEquals(6, stored("retention_months"), "срок раздела не сохранился");
        assertNoJsErrors();
    }
}
