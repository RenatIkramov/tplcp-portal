package com.ahlers.portal3pl.browser;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;

/**
 * «Интеграция» → «Завершённые документы» (V164): срок сохраняется
 * своей кнопкой, «Убрать сейчас» показывает итог уборки.
 *
 * <p>Срок на время проверки — 365 дней: «Убрать сейчас» не доберётся
 * до документов, которые заказчик держит в базе. После — как был.
 */
class DocumentRetentionScreenTest extends BrowserTestBase {

    private Integer wasDays;

    @BeforeEach
    void remember() {
        wasDays = owner().jdbc.sql("SELECT dbo.admin_document_retention()").query(Integer.class).single();
        owner().jdbc.sql("SELECT dbo.admin_document_retention_save(365)").query(rs -> { });
    }

    @AfterEach
    void restore() {
        owner().jdbc.sql("SELECT dbo.admin_document_retention_save(:d)").param("d", wasDays).query(rs -> { });
    }

    @Test
    void retentionIsSavedAndCleanupShowsItsResult() {
        localeOf(portalAdmin(), "ru");
        signInUi(ADMIN, ADMIN_PASSWORD);
        page.evaluate("id => portalSelectDepositor(id)", depositorId(USER, DEPOSITOR));
        waitForQuiet();
        page.evaluate("() => { showView('admin'); showAdminGroup('integration'); }");
        page.waitForSelector("#admin-sub-wms.active #docRetentionDays");
        assertEquals("365", page.inputValue("#docRetentionDays"));

        page.fill("#docRetentionDays", "300");
        page.click("#docRetentionSave");
        waitForQuiet();
        assertEquals(300, owner().jdbc.sql("SELECT dbo.admin_document_retention()").query(Integer.class).single(),
                "срок не сохранился");

        String before = page.textContent("#docCleanResult");
        page.click("#docCleanNow");
        page.waitForFunction("t => { const e = document.getElementById('docCleanResult'); return e && e.textContent !== t; }",
                before);
        assertFalse(page.textContent("#docCleanResult").isBlank(), "итог уборки не показан");
        assertNoJsErrors();
    }
}
