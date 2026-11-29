package com.ahlers.portal3pl;

import com.ahlers.portal3pl.audit.AuditService;
import com.ahlers.portal3pl.auth.PortalUser;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.transaction.support.TransactionTemplate;

import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertFalse;
import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Разделы журнала действий (V160, решения заказчика 27.11.2026): что
 * журналировать и сколько хранить — по разделам; три раздела выключить
 * нельзя; выключенный раздел не пишет, записанное доживает свой срок;
 * у раздела свой срок, пустой — общий.
 *
 * <p>Правки настройки — в транзакции с откатом: настройка заказчика
 * остаётся как была.
 */
class AuditSectionsTest extends PortalTestBase {

    @Autowired
    AuditService audit;

    /** Каждая таблица с триггером журнала — в разделе: иначе её не выключить и не почистить своим сроком. */
    @Test
    void everyAuditedTableHasASection() {
        List<String> missing = jdbc.sql("""
                        SELECT c.relname FROM pg_trigger t
                          JOIN pg_class c ON c.oid = t.tgrelid
                          JOIN pg_namespace n ON n.oid = c.relnamespace AND n.nspname = 'dbo'
                         WHERE t.tgname = 'audit'
                           AND NOT EXISTS (SELECT 1 FROM dbo.audit_section_table s WHERE s.source_table = c.relname)
                         ORDER BY 1
                        """).query(String.class).list();
        assertTrue(missing.isEmpty(), "журналируемые таблицы без раздела журнала: " + missing);
    }

    @Test
    void sectionsAreListedWithTheirSize() {
        List<Map<String, Object>> sections = audit.sections(portalAdmin());
        assertEquals(11, sections.size(), "разделов журнала: " + sections);
        List<String> locked = sections.stream().filter(s -> Boolean.TRUE.equals(s.get("isLocked")))
                .map(s -> String.valueOf(s.get("sectionCode"))).sorted().toList();
        assertEquals(List.of("logins", "settings", "users"), locked, "неотключаемые разделы");
        assertTrue(sections.stream().allMatch(s -> s.get("events") != null && s.get("sizeBytes") != null),
                "у раздела нет числа записей или места: " + sections);
    }

    /** Выключенный раздел не пишет; включённый — пишет; сама правка — в журнале настроек. */
    @Test
    void switchedOffSectionWritesNothing() {
        PortalUser admin = portalAdmin();
        String depositor = depositorId(USER, DEPOSITOR);
        new TransactionTemplate(txManager).executeWithoutResult(tx -> {
            tx.setRollbackOnly();
            jdbc.sql("SELECT set_config('app.depositor_id', :d, true), set_config('app.actor', :a, true)")
                    .param("d", depositor).param("a", ADMIN).query().listOfRows();
            audit.saveSection(admin, "catalog", false, null);
            String skuId = jdbc.sql("SELECT sku_id::text FROM dbo.sku ORDER BY code LIMIT 1")
                    .query(String.class).single();
            int before = history("sku", skuId).size();
            jdbc.sql("UPDATE dbo.sku SET custom_attr10 = 'audit-section-check' WHERE sku_id = :id::uuid")
                    .param("id", skuId).update();
            assertEquals(before, history("sku", skuId).size(), "выключенный раздел «Товары» записал правку");

            int settingEvents = adminHistory("setting", "audit_section").size();
            assertTrue(settingEvents > 0, "выключение раздела не записано в журнал настроек");

            audit.saveSection(admin, "catalog", true, null);
            jdbc.sql("UPDATE dbo.sku SET custom_attr10 = 'audit-section-check-2' WHERE sku_id = :id::uuid")
                    .param("id", skuId).update();
            assertTrue(history("sku", skuId).size() > before, "включённый раздел не записал правку");
        });
    }

    @Test
    void lockedSectionCannotBeSwitchedOff() {
        PortalUser admin = portalAdmin();
        for (String code : List.of("users", "logins", "settings")) {
            expectRejection(409, () -> audit.saveSection(admin, code, false, null));
        }
        expectRejection(404, () -> audit.saveSection(admin, "no-such-section", true, null));
        expectRejection(400, () -> audit.saveSection(admin, "documents", true, 121));
        // срок у неотключаемого — можно; в откате, чтобы не менять настройку заказчика
        new TransactionTemplate(txManager).executeWithoutResult(tx -> {
            tx.setRollbackOnly();
            List<Map<String, Object>> after = audit.saveSection(admin, "users", true, 24);
            assertEquals(24, after.stream().filter(s -> "users".equals(s.get("sectionCode")))
                    .findFirst().orElseThrow().get("retentionMonths"));
        });
    }

    /** Свой срок раздела удаляет по нему; остальные — по общему. */
    @Test
    void sectionRetentionCleansItsOwnEvents() {
        owner().tx.executeWithoutResult(tx -> {
            tx.setRollbackOnly();
            var db = owner().jdbc;
            db.sql("UPDATE dbo.audit_section SET retention_months = 2 WHERE section_code = 'catalog'").update();
            db.sql("UPDATE dbo.audit_section SET retention_months = NULL WHERE section_code = 'partners'").update();
            db.sql("""
                            INSERT INTO dbo.audit_log (at, actor, object_type, object_id, source_table, action, changes)
                            VALUES (now() - interval '3 months', 'qa-sections', 'sku', 'QA-SEC-SKU', 'sku', 'update', '{}'),
                                   (now() - interval '3 months', 'qa-sections', 'supplier', 'QA-SEC-SUP', 'supplier', 'update', '{}')
                            """).update();
            db.sql("SELECT dbo.audit_cleanup()").query().listOfRows();
            List<String> left = db.sql("SELECT object_id FROM dbo.audit_log WHERE actor = 'qa-sections' ORDER BY 1")
                    .query(String.class).list();
            // общий срок у заказчика — от 1 до 120 месяцев; три месяца он
            // переживёт, если не меньше трёх
            int general = db.sql("SELECT value::int FROM dbo.portal_setting WHERE setting_key = 'audit_retention_months'")
                    .query(Integer.class).single();
            assertFalse(left.contains("QA-SEC-SKU"), "запись раздела со сроком 2 мес. пережила очистку: " + left);
            if (general > 3) {
                assertEquals(List.of("QA-SEC-SUP"), left, "запись раздела с общим сроком удалена раньше срока");
            }
        });
    }

    private List<Map<String, Object>> history(String type, String id) {
        return jdbc.sql("SELECT * FROM dbo.audit_history(:t, :id)").param("t", type).param("id", id)
                .query().listOfRows();
    }

    private List<Map<String, Object>> adminHistory(String type, String id) {
        return jdbc.sql("SELECT * FROM dbo.admin_audit_history(:t, :id)").param("t", type).param("id", id)
                .query().listOfRows();
    }
}
