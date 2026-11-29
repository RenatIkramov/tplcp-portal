package com.ahlers.portal3pl.browser;

import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Экраны при выключенных упаковках (V157): нет справочника упаковок,
 * вкладки «Упаковки» в карточке товара и выбора упаковки в окне строки.
 *
 * <p>Галочку клиента D-001 проверка запоминает и после возвращает.
 * Товару нужна хотя бы одна упаковка — иначе окно строки и так её
 * не предлагает; проверка заводит свою и после удаляет.
 */
class PackagingsDisabledScreenTest extends BrowserTestBase {

    private static final String SKU = "RK-ROG-01";
    private static final String PACKAGING = "QA-PKG-OFF";

    private boolean before;

    private String dep() {
        return depositorId(USER, DEPOSITOR);
    }

    private void setPackagings(boolean on) {
        owner().jdbc.sql("SELECT dbo.admin_save_depositor_packagings(:d::uuid, :on)")
                .param("d", dep()).param("on", on).query(rs -> { });
    }

    @BeforeEach
    void prepare() {
        before = owner().jdbc.sql("SELECT packagings_enabled FROM dbo.depositor_settings_of(:d::uuid)")
                .param("d", dep()).query(Boolean.class).single();
        owner().jdbc.sql("""
                        INSERT INTO dbo.product_packaging (depositor_id, sku_id, packaging_code, coefficient)
                        SELECT s.depositor_id, s.sku_id, :code, 10 FROM dbo.sku s
                         WHERE s.depositor_id = :d::uuid AND s.code = :sku
                        """).param("code", PACKAGING).param("d", dep()).param("sku", SKU).update();
    }

    @AfterEach
    void restore() {
        owner().jdbc.sql("DELETE FROM dbo.product_packaging WHERE depositor_id = :d::uuid AND packaging_code = :code")
                .param("d", dep()).param("code", PACKAGING).update();
        setPackagings(before);
    }

    private void signInAsClient() {
        ensurePassword(USER, USER_PASSWORD);
        localeOf(authService.authenticate(USER, USER_PASSWORD), "ru");
        signInUiAsClient();
    }

    /** Окно строки поступления: упаковка товара есть — поле выбора видно только с галочкой. */
    private boolean packagingChoiceShown() {
        page.evaluate("() => PORTAL.draft.create('receipts')");
        page.waitForFunction("() => !!PORTAL.card.doc('receipts')");
        page.evaluate("() => PORTAL.lineModal.add('receipts')");
        page.waitForSelector("#lineEditOverlay.active");
        page.evaluate("code => PORTAL.lineModal.pick('receipts', code)", SKU);
        return page.isVisible("#lineEditPackagingWrap");
    }

    @Test
    void clientWithoutPackagingsSeesNoPackagingScreens() {
        setPackagings(false);
        signInAsClient();
        openSkuList();
        assertFalse(page.isVisible("#view-references [data-refsub='packaging']"), "подвкладка «Упаковки» видна");
        assertEquals(0, page.querySelectorAll("#skuHead th[data-col='hasPackaging'], #skuHead th[data-col='orderUnit']").size(),
                "колонки упаковок в списке товаров");

        page.evaluate("code => portalOpenSku(code)", SKU);
        page.waitForSelector("#view-sku-detail.active #skuDetailBody .kv");
        assertEquals(0, page.querySelectorAll("#skuDetailTabs [data-tab='packaging']").size(),
                "вкладка «Упаковки» в карточке товара");

        assertFalse(packagingChoiceShown(), "окно строки предлагает упаковку");
        assertNoJsErrors();
    }

    /** С галочкой — всё как прежде: задел по упаковкам на месте. */
    @Test
    void clientWithPackagingsKeepsThem() {
        setPackagings(true);
        signInAsClient();
        openSkuList();
        assertTrue(page.isVisible("#view-references [data-refsub='packaging']"), "подвкладки «Упаковки» нет");
        assertTrue(packagingChoiceShown(), "окно строки не предлагает упаковку");
        assertNoJsErrors();
    }
}
