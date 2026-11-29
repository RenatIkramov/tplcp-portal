package com.ahlers.portal3pl;

import com.ahlers.portal3pl.common.PortalException;
import com.ahlers.portal3pl.config.CurrentUser;
import com.ahlers.portal3pl.config.DepositorContext;
import com.ahlers.portal3pl.documents.DocumentType;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertThrows;

/**
 * Отказ по личному праву не путает «право снято» с «учётной записи нет
 * или она заблокирована» (23.11.2026).
 *
 * <p>Прежде загрузка из Excel и «может создавать …» в обоих случаях
 * отвечали текстом снятого права: на разборе падения тестов искали
 * право, которое никто не снимал. Учётку проверка не заводит и не
 * блокирует — берёт логин, которого в базе нет: это тот же путь,
 * что и заблокированная учётная запись.
 */
class AccountRefusalTest extends PortalTestBase {

    private static final String NO_SUCH_LOGIN = "qa-no-such-user@ahlers.com";

    @Autowired
    CurrentUser currentUser;

    private static void refusedWith(String key, Runnable action) {
        PortalException e = assertThrows(PortalException.class, action::run);
        assertEquals(403, e.getStatusCode().value(), key);
        assertEquals(key, e.key(), "не тот отказ");
    }

    @Test
    void missingAccountIsNotAWithdrawnRight() {
        DepositorContext.set(NO_SUCH_LOGIN, null);
        refusedWith("error.user.not_found_or_blocked", () -> currentUser.requireExcelUpload("sku"));
        refusedWith("error.user.not_found_or_blocked", () -> currentUser.requireExcelUpload("packaging"));
        refusedWith("error.user.not_found_or_blocked", () -> currentUser.requireMayCreate(DocumentType.ORDERS));
        refusedWith("error.user.not_found_or_blocked", () -> currentUser.requireMayCreate(DocumentType.RECEIPTS));
    }

    /** У действующей учётки с правом проверка проходит, как прежде. */
    @Test
    void activeAccountWithTheRightPasses() {
        signIn();
        currentUser.requireExcelUpload("sku");
        currentUser.requireMayCreate(DocumentType.ORDERS);
    }
}
