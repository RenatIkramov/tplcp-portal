package com.ahlers.portal3pl;

import com.ahlers.portal3pl.audit.AuditService;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.ArrayList;
import java.util.LinkedHashSet;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * История карточек — страницами; смена языка — не в журнале (V159,
 * решения заказчика 27.11.2026).
 *
 * <p>НАЙДЕНО у заказчика: CardHistoryTest не дождался истории
 * client@roga-kopyta.kz — 40 тыс. событий «сменил язык» (браузерные
 * проверки переключают язык под его логином), история строилась
 * 6 секунд и рисовала 10 тыс. строк.
 */
class HistoryPagingTest extends PortalTestBase {

    @Autowired
    AuditService audit;

    /** Предел — по событиям; страницы идут подряд, без пропусков и повторов. */
    @Test
    void historyComesInPagesOfEvents() {
        String objectId = "QA-HIST-" + UUID.randomUUID().toString().substring(0, 8);
        // 35 событий склада, каждое — своя транзакция и два поля
        owner().jdbc.sql("""
                        INSERT INTO dbo.audit_log (tx, actor, object_type, object_id, object_label,
                                                   source_table, action, changes)
                        SELECT 900000000 + g, 'qa-history', 'warehouse', :id, :id, 'warehouse', 'update',
                               jsonb_build_object('name', jsonb_build_object('o', 'a' || g, 'n', 'b' || g),
                                                  'address', jsonb_build_object('o', 'x', 'n', 'y' || g))
                          FROM generate_series(1, 35) g
                        """).param("id", objectId).update();
        try {
            List<Map<String, Object>> first = audit.history(portalAdmin(), "warehouse", objectId, null, 31);
            List<Long> firstIds = events(first);
            assertEquals(31, firstIds.size(), "первая страница не по событиям: " + firstIds);
            assertEquals(62, first.size(), "событие разрезано между страницами — у каждого два поля");
            assertTrue(isDescending(firstIds), "новые не сверху: " + firstIds);

            List<Map<String, Object>> rest = audit.history(portalAdmin(), "warehouse", objectId, firstIds.get(29), 31);
            List<Long> restIds = events(rest);
            assertEquals(5, restIds.size(), "вторая страница: " + restIds);
            assertEquals(firstIds.get(30), restIds.getFirst(), "страница начинается не с первого непоказанного");

            List<Long> all = events(audit.history(portalAdmin(), "warehouse", objectId, null, null));
            assertEquals(35, all.size(), "без предела — вся история");
            List<Long> paged = new ArrayList<>(firstIds.subList(0, 30));
            paged.addAll(restIds);
            assertEquals(all, paged, "две страницы — не вся история подряд");
        } finally {
            owner().jdbc.sql("DELETE FROM dbo.audit_log WHERE object_type = 'warehouse' AND object_id = :id")
                    .param("id", objectId).update();
        }
    }

    /** Смена языка человеком — не событие журнала; накопленное убрано миграцией. */
    @Test
    void languageChangeIsNotJournaled() {
        String userId = userId(USER);
        new TransactionTemplate(txManager).executeWithoutResult(tx -> {
            tx.setRollbackOnly();
            jdbc.sql("SELECT set_config('app.actor', :a, true)").param("a", USER).query().listOfRows();
            String current = jdbc.sql("""
                            SELECT COALESCE(l.code, 'en') FROM dbo.app_user u
                              LEFT JOIN dbo.dictionary_locale l ON l.locale_id = u.locale_id
                             WHERE u.user_id = :id::uuid
                            """).param("id", userId).query(String.class).single();
            int before = history(userId).size();
            jdbc.sql("SELECT dbo.user_set_locale(:id::uuid, :code::text)")
                    .param("id", userId).param("code", "ru".equals(current) ? "en" : "ru").query().listOfRows();
            List<Map<String, Object>> after = history(userId);
            assertEquals(before, after.size(), "смена языка попала в журнал: " + after.subList(0, Math.min(3, after.size())));
        });
        int left = owner().jdbc.sql("SELECT count(*) FROM dbo.audit_log"
                        + " WHERE source_table = 'app_user' AND jsonb_exists(changes, 'locale_id')")
                .query(Integer.class).single();
        assertEquals(0, left, "в журнале остались события смены языка");
    }

    private List<Map<String, Object>> history(String userId) {
        return jdbc.sql("SELECT * FROM dbo.admin_audit_history('app_user', :id)")
                .param("id", userId).query().listOfRows();
    }

    private static List<Long> events(List<Map<String, Object>> rows) {
        LinkedHashSet<Long> ids = new LinkedHashSet<>();
        rows.forEach(r -> ids.add(((Number) r.get("eventId")).longValue()));
        return new ArrayList<>(ids);
    }

    private static boolean isDescending(List<Long> ids) {
        for (int i = 1; i < ids.size(); i++) {
            if (ids.get(i) >= ids.get(i - 1)) return false;
        }
        return true;
    }
}
