package com.ahlers.portal3pl;

import com.ahlers.portal3pl.common.PortalException;
import com.ahlers.portal3pl.documents.DocumentType;
import com.ahlers.portal3pl.documents.DraftService;
import com.ahlers.portal3pl.files.ClientFileService;
import com.ahlers.portal3pl.files.ClientFileService.Upload;
import com.ahlers.portal3pl.integration.DocumentRetentionService;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.BeforeEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.context.TestPropertySource;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertNotNull;
import static org.junit.jupiter.api.Assertions.assertNull;
import static org.junit.jupiter.api.Assertions.assertThrows;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Срок жизни завершённых документов (V164).
 *
 * <p>Завершённый (50, 60, 61, 90) документ уходит с портала через
 * {@code document_retention_days} дней после завершения — со строками
 * и файлами клиента; черновики, «Частично отгружен» и документы
 * с неотправленным в WMS остаются.
 *
 * <p>На время проверки срок — 365 дней, а документы проверки «завершены»
 * 400 дней назад: уборка доберётся только до них, документы, которые
 * заказчик держит в базе руками, младше года. Срок после проверки
 * возвращается как был; документы проверки удаляются.
 */
@TestPropertySource(properties = "portal.client-files.retry-ms=3600000")
class DocumentRetentionTest extends PortalTestBase {

    private static final byte[] PDF = "%PDF-1.4 retention".getBytes(StandardCharsets.US_ASCII);

    @Autowired
    DraftService drafts;

    @Autowired
    ClientFileService files;

    @Autowired
    DocumentRetentionService retention;

    private Integer wasDays;
    private final List<String[]> created = new ArrayList<>();

    @BeforeEach
    void longRetention() {
        wasDays = owner().jdbc.sql("SELECT dbo.admin_document_retention()").query(Integer.class).single();
        owner().jdbc.sql("SELECT dbo.admin_document_retention_save(365)").query(rs -> { });
    }

    @AfterEach
    void restore() {
        owner().jdbc.sql("SELECT dbo.admin_document_retention_save(:d)").param("d", wasDays).query(rs -> { });
        for (String[] doc : created) {
            asOwner("DELETE FROM dbo.wms_outbox WHERE doc_id = '" + doc[1] + "'::uuid");
            asOwner("DELETE FROM dbo." + doc[2] + " WHERE doc_id = '" + doc[1] + "'::uuid");
            asOwner("DELETE FROM dbo." + doc[0] + " WHERE doc_id = '" + doc[1] + "'::uuid");
        }
    }

    /** Владельцем схемы под контекстом клиента проверки (документы под FORCE RLS). */
    private void asOwner(String sql) {
        String depositor = depositorId(USER, DEPOSITOR);
        owner().tx.executeWithoutResult(s -> {
            owner().jdbc.sql("SELECT set_config('app.depositor_id', :d, true)").param("d", depositor).query().listOfRows();
            owner().jdbc.sql(sql).update();
        });
    }

    private Object value(String sql) {
        String depositor = depositorId(USER, DEPOSITOR);
        return owner().tx.execute(s -> {
            owner().jdbc.sql("SELECT set_config('app.depositor_id', :d, true)").param("d", depositor).query().listOfRows();
            List<Map<String, Object>> rows = owner().jdbc.sql(sql).query().listOfRows();
            return rows.isEmpty() ? null : rows.getFirst().values().iterator().next();
        });
    }

    private boolean exists(String table, String docId) {
        return ((Number) value("SELECT count(*) FROM dbo." + table + " WHERE doc_id = '" + docId + "'::uuid"))
                .longValue() > 0;
    }

    /** Поступление клиента проверки с одной строкой. */
    private String receipt() {
        signIn();
        Map<String, Object> head = new LinkedHashMap<>();
        head.put("warehouse_id", "WH-ALA");
        head.put("eta_date", "2026-12-01");
        @SuppressWarnings("unchecked")
        String docId = String.valueOf(((Map<String, Object>) drafts.create(DocumentType.RECEIPTS, withErp(head))
                .get("header")).get("docId"));
        created.add(new String[]{"receipts", docId, "receipt_details"});
        drafts.addLine(DocumentType.RECEIPTS, docId, Map.of("sku_id",
                singleValue("SELECT sku_id::text FROM dbo.sku WHERE code = 'RK-ROG-01'"), "expected_qty", 5));
        return docId;
    }

    private void status(String docId, String code) {
        asOwner("UPDATE dbo.receipts SET status_id = (SELECT id FROM dbo.enum_status WHERE code = '" + code
                + "') WHERE doc_id = '" + docId + "'::uuid");
    }

    /** Завершён давно — дольше любого срока. */
    private void closedLongAgo(String docId) {
        asOwner("UPDATE dbo.receipts SET closed_at = now() - interval '400 days' WHERE doc_id = '" + docId + "'::uuid");
    }

    /** Отправлен в WMS и очередь разобрана. */
    private String sent() {
        String docId = receipt();
        drafts.confirm(DocumentType.RECEIPTS, docId);
        asOwner("UPDATE dbo.wms_outbox SET state = 'done', finished_at = now() WHERE doc_id = '" + docId + "'::uuid");
        return docId;
    }

    @Test
    void closedMarkFollowsTheStatus() {
        String docId = sent();
        assertNull(value("SELECT closed_at FROM dbo.receipts WHERE doc_id = '" + docId + "'::uuid"),
                "открытый документ отмечен завершённым");
        status(docId, "60");
        Object closed = value("SELECT closed_at FROM dbo.receipts WHERE doc_id = '" + docId + "'::uuid");
        assertNotNull(closed, "«Принят» не отметил завершение");
        status(docId, "61");
        assertEquals(closed, value("SELECT closed_at FROM dbo.receipts WHERE doc_id = '" + docId + "'::uuid"),
                "смена конечного статуса начала отсчёт заново");
        status(docId, "30");
        assertNull(value("SELECT closed_at FROM dbo.receipts WHERE doc_id = '" + docId + "'::uuid"),
                "документ вышел из конечного статуса, а отметка осталась");
    }

    @Test
    void oldCompletedDocumentLeavesWithLinesAndFiles() {
        String gone = sent();
        files.add(DocumentType.RECEIPTS, gone, List.of(new Upload("retention.pdf", PDF)));
        asOwner("UPDATE dbo.stored_file SET wms_state = 'sent' WHERE doc_id = '" + gone + "'::uuid");
        asOwner("INSERT INTO dbo.registered_service (depositor_id, doc_id, service, qty)"
                + " SELECT depositor_id, doc_id, 'QA-retention', 1 FROM dbo.receipts WHERE doc_id = '" + gone + "'::uuid");
        status(gone, "60");
        closedLongAgo(gone);

        String fresh = sent();
        status(fresh, "60");                       // завершён только что — живёт
        String partial = sent();
        status(partial, "30");                     // не завершён — живёт, сколько бы ни лежал
        asOwner("UPDATE dbo.receipts SET updated_at = now() - interval '400 days' WHERE doc_id = '" + partial + "'::uuid");
        String draft = receipt();                  // черновик — не трогается

        Map<String, Object> result = retention.cleanup();
        assertTrue(((Number) result.get("receipts")).intValue() >= 1, "ничего не удалено: " + result);
        assertTrue(((Number) result.get("files")).intValue() >= 1, "файл не учтён: " + result);

        assertTrue(!exists("receipts", gone) && !exists("receipt_details", gone), "давний завершённый остался");
        assertEquals(0L, ((Number) value("SELECT count(*) FROM dbo.stored_file WHERE doc_id = '" + gone + "'::uuid"))
                .longValue(), "файл клиента остался без документа");
        assertEquals(1L, ((Number) value("SELECT count(*) FROM dbo.registered_service WHERE service = 'QA-retention'"
                + " AND doc_id IS NULL")).longValue(), "услуга по документу пропала вместе с ним");
        asOwner("DELETE FROM dbo.registered_service WHERE service = 'QA-retention'");
        for (String alive : List.of(fresh, partial, draft)) {
            assertTrue(exists("receipts", alive) && exists("receipt_details", alive), "удалён документ, который должен жить");
        }
    }

    /** Неразобранная очередь WMS держит документ, сколько бы он ни был завершён. */
    @Test
    void documentWithPendingWmsQueueStays() {
        String docId = receipt();
        drafts.confirm(DocumentType.RECEIPTS, docId);
        // очередь ещё не разобрана; попытка — не скоро, чтобы обработчик очереди её не взял
        asOwner("UPDATE dbo.wms_outbox SET state = 'pending', finished_at = NULL,"
                + " next_attempt_at = now() + interval '1 day' WHERE doc_id = '" + docId + "'::uuid");
        status(docId, "90");
        closedLongAgo(docId);
        Map<String, Object> result = retention.cleanup();
        assertTrue(exists("receipts", docId), "удалён документ с неотправленным в WMS");
        assertTrue(((Number) result.get("kept")).intValue() >= 1, "оставленный не посчитан: " + result);
    }

    @Test
    void retentionIsSavedWithinLimits() {
        var admin = portalAdmin();
        assertEquals(30, retention.save(admin, 30).get("days"));
        for (Integer bad : new Integer[]{0, 366, null}) {
            PortalException e = assertThrows(PortalException.class, () -> retention.save(admin, bad));
            assertEquals("error.document_retention.days", e.key());
        }
        var client = authService.authenticate(USER, USER_PASSWORD);
        assertThrows(PortalException.class, () -> retention.settings(client));
    }
}
