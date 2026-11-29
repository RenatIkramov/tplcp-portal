package com.ahlers.portal3pl.browser;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * «История» в карточке — по 30 событий и «Показать ещё» (V159, решение
 * заказчика 27.11.2026).
 *
 * <p>Прежде карточка читала и рисовала всю историю сразу: у пользователя
 * с 40 тыс. событий она открывалась дольше, чем ждала проверка. Здесь —
 * карточка склада с 35 событиями проверки поверх настоящих: первая
 * страница — 30, по кнопке добирается следующая.
 */
class HistoryPagingScreenTest extends BrowserTestBase {

    /** Транзакции событий проверки — чтобы убрать ровно их. */
    private static final long TX_FROM = 910_000_000L;

    @AfterEach
    void removeEvents() {
        owner().jdbc.sql("DELETE FROM dbo.audit_log WHERE object_type = 'warehouse' AND object_id = 'WH-ALA'"
                + " AND actor = 'qa-history' AND tx > :tx").param("tx", TX_FROM).update();
    }

    private int events() {
        return ((Number) page.evaluate(
                "() => document.querySelectorAll('#portalDirBody .history-table tr.history-event').length")).intValue();
    }

    @Test
    void historyShowsThirtyAndMoreOnRequest() {
        owner().jdbc.sql("""
                        INSERT INTO dbo.audit_log (tx, actor, object_type, object_id, object_label,
                                                   source_table, action, changes)
                        SELECT :tx + g, 'qa-history', 'warehouse', 'WH-ALA', 'WH-ALA', 'warehouse', 'update',
                               jsonb_build_object('name', jsonb_build_object('o', 'a' || g, 'n', 'b' || g))
                          FROM generate_series(1, 35) g
                        """).param("tx", TX_FROM).update();

        localeOf(portalAdmin(), "ru");
        signInUi(ADMIN, ADMIN_PASSWORD);
        page.evaluate("() => portalOpenPortalDir('warehousesDir', 'WH-ALA')");
        page.waitForSelector("#portalDirTabs [data-tab='history']");
        page.click("#portalDirTabs [data-tab='history']");
        page.waitForSelector("#portalDirBody .history-table");

        assertEquals(30, events(), "на первой странице не 30 событий");
        assertTrue(page.isVisible("#portalDirBody .history-more"), "нет кнопки «Показать ещё»");

        page.click("#portalDirBody .history-more");
        page.waitForFunction("() => document.querySelectorAll('#portalDirBody tr.history-event').length > 30");
        assertTrue(events() > 30, "кнопка не добрала следующие события");
        assertNoJsErrors();
    }
}
