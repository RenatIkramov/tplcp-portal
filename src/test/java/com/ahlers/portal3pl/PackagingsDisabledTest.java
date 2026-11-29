package com.ahlers.portal3pl;

import com.ahlers.portal3pl.admin.DepositorSettingsService;
import com.ahlers.portal3pl.catalog.SkuWriteService;
import com.ahlers.portal3pl.columns.ColumnService;
import com.ahlers.portal3pl.common.PortalException;
import com.ahlers.portal3pl.config.CurrentUser;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertTrue;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertThrows;

/**
 * «Используются упаковки» — настройка клиента (V157).
 *
 * <p>Галочку клиента D-001 проверка запоминает и после возвращает.
 */
class PackagingsDisabledTest extends PortalTestBase {

    @Autowired
    CurrentUser currentUser;
    @Autowired
    SkuWriteService skus;
    @Autowired
    ColumnService columns;
    @Autowired
    DepositorSettingsService settings;

    private boolean before;

    private String dep() {
        return depositorId(USER, DEPOSITOR);
    }

    private boolean stored() {
        return owner().jdbc.sql("SELECT packagings_enabled FROM dbo.depositor_settings_of(:d::uuid)")
                .param("d", dep()).query(Boolean.class).single();
    }

    private void set(boolean on) {
        owner().jdbc.sql("SELECT dbo.admin_save_depositor_packagings(:d::uuid, :on)")
                .param("d", dep()).param("on", on).query(rs -> { });
    }

    @BeforeEach
    void remember() {
        before = stored();
    }

    @AfterEach
    void restore() {
        set(before);
    }

    private List<String> skuColumns() {
        return columns.layout(authService.authenticate(USER, USER_PASSWORD), "sku").stream()
                .map(r -> String.valueOf(r.get("columnId"))).toList();
    }

    /** Выключено: экран узнаёт из /api/me, колонок упаковок нет, запись упаковок отказывает. */
    @Test
    void switchedOffPackagingsAreHiddenAndRefused() {
        signIn();
        set(true);
        List<String> withPackagings = skuColumns();

        set(false);
        assertEquals(false, currentUser.settings().get("packagingsEnabled"), "экран не узнает, что упаковки выключены");
        List<String> without = skuColumns();
        assertFalse(without.contains("hasPackaging"), "колонка «Используются упаковки» осталась");
        assertFalse(without.contains("orderUnit"), "колонка «Единица заказа» осталась");
        assertEquals(withPackagings.stream().filter(c -> !c.equals("hasPackaging") && !c.equals("orderUnit")).toList(),
                without, "пропали не только колонки упаковок");

        String skuId = singleValue("SELECT sku_id::text FROM dbo.sku WHERE code = 'RK-ROG-01'");
        PortalException e = assertThrows(PortalException.class,
                () -> skus.createPackaging(skuId, Map.of("packaging_code", "QA-PKG", "coefficient", "2")));
        assertEquals(403, e.getStatusCode().value());
        assertEquals("error.packaging.disabled", e.key());
    }

    /** Галочку ставит администратор; прежние запросы без неё её не трогают. */
    @Test
    void adminSavesTheFlag() {
        var admin = portalAdmin();
        Map<String, Object> s = settings.settings(admin, dep());
        boolean h = Boolean.TRUE.equals(s.get("hideTransfersTab"));
        boolean r = Boolean.TRUE.equals(s.get("priceInReceipts"));
        boolean o = Boolean.TRUE.equals(s.get("priceInOrders"));
        boolean k = !Boolean.FALSE.equals(s.get("kitsEnabled"));

        assertEquals(false, settings.save(admin, dep(), new DepositorSettingsService.Settings(h, r, o, k, false))
                .get("packagingsEnabled"));
        assertFalse(stored());
        assertEquals(false, settings.save(admin, dep(), new DepositorSettingsService.Settings(h, r, o, k))
                .get("packagingsEnabled"), "запрос без галочки упаковок её поменял");
        assertEquals(true, settings.save(admin, dep(), new DepositorSettingsService.Settings(h, r, o, k, true))
                .get("packagingsEnabled"));
        assertTrue(stored());
    }
}
