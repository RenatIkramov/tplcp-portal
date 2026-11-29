package com.ahlers.portal3pl;

import com.ahlers.portal3pl.documents.DocumentType;
import com.ahlers.portal3pl.documents.DraftService;
import com.ahlers.portal3pl.files.ClientFileService;
import com.ahlers.portal3pl.files.ClientFileService.Upload;
import com.ahlers.portal3pl.files.FileStore;
import org.junit.jupiter.api.AfterEach;
import org.junit.jupiter.api.Test;
import org.springframework.beans.factory.annotation.Autowired;
import org.springframework.test.context.TestPropertySource;
import org.springframework.transaction.support.TransactionTemplate;

import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.UUID;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Файлы документа — в журнале действий (V158, решение заказчика 26.11.2026).
 *
 * <p>Приложили файл — в истории документа «создание» с частью
 * {@code file:<имя>}, именем и размером; убрали — «удаление». Отправка
 * в WMS (состояние, попытки, номер файла у WMS) историю не засоряет.
 *
 * <p>Каждое действие — своей транзакцией, как у человека: события одной
 * транзакции сводятся в одно (V117), и «приложил и убрал» внутри одной
 * транзакции дали бы пустую историю. Черновик проверки удаляется после.
 */
@TestPropertySource(properties = "portal.client-files.retry-ms=3600000")
class AuditDocumentFilesTest extends PortalTestBase {

    private static final byte[] PDF = "%PDF-1.4 audit".getBytes(StandardCharsets.US_ASCII);

    @Autowired
    DraftService drafts;

    @Autowired
    ClientFileService files;

    @Autowired
    FileStore store;

    private final List<String> created = new ArrayList<>();

    @AfterEach
    void removeCreated() {
        for (String docId : created) {
            List<UUID> ids = owner().jdbc.sql("SELECT file_id FROM dbo.stored_file WHERE doc_id = :d::uuid")
                    .param("d", docId).query(UUID.class).list();
            jdbc.sql("SELECT dbo.wms_outbox_finish(outbox_id, NULL, NULL) FROM dbo.wms_outbox"
                    + " WHERE doc_id = :d::uuid AND state = 'pending'").param("d", docId).query().listOfRows();
            inContext("DELETE FROM dbo.receipt_details WHERE doc_id = '" + docId + "'::uuid");
            inContext("DELETE FROM dbo.receipts WHERE doc_id = '" + docId + "'::uuid");
            ids.forEach(store::delete);
        }
    }

    private String draft() {
        signIn();
        Map<String, Object> head = new LinkedHashMap<>();
        head.put("warehouse_id", "WH-ALA");
        head.put("eta_date", "2026-12-01");
        @SuppressWarnings("unchecked")
        String docId = String.valueOf(((Map<String, Object>) drafts.create(DocumentType.RECEIPTS, withErp(head))
                .get("header")).get("docId"));
        created.add(docId);
        drafts.addLine(DocumentType.RECEIPTS, docId, Map.of("sku_id",
                singleValue("SELECT sku_id::text FROM dbo.sku WHERE code = 'RK-ROG-01'"), "expected_qty", 5));
        return docId;
    }

    @SuppressWarnings("unchecked")
    private static String fileId(Map<String, Object> answer, String name) {
        return ((List<Map<String, Object>>) answer.get("files")).stream()
                .filter(f -> name.equals(f.get("fileName"))).map(f -> String.valueOf(f.get("fileId")))
                .findFirst().orElseThrow(() -> new AssertionError("файла нет в ответе: " + answer));
    }

    @Test
    void attachedAndRemovedFilesAreInTheDocumentHistory() {
        String docId = draft();
        String name = "audit-" + UUID.randomUUID().toString().substring(0, 8) + ".pdf";

        String fileId = fileId(files.add(DocumentType.RECEIPTS, docId, List.of(new Upload(name, PDF))), name);
        List<Map<String, Object>> added = fileEvents(docId, name);
        assertTrue(added.stream().anyMatch(r -> "create".equals(r.get("action"))
                        && "file_name".equals(r.get("field")) && name.equals(r.get("new_text"))),
                "в истории документа нет приложенного файла: " + added);
        assertTrue(added.stream().anyMatch(r -> "size_bytes".equals(r.get("field"))
                        && String.valueOf(PDF.length).equals(r.get("new_text"))),
                "в истории нет размера файла: " + added);
        assertTrue(added.stream().allMatch(r -> USER.equals(r.get("actor"))), "не тот, кто действовал: " + added);

        files.remove(DocumentType.RECEIPTS, docId, fileId);
        List<Map<String, Object>> removed = fileEvents(docId, name);
        assertTrue(removed.stream().anyMatch(r -> "delete".equals(r.get("action"))
                        && "file_name".equals(r.get("field")) && name.equals(r.get("old_text"))),
                "в истории документа нет убранного файла: " + removed);
    }

    /** Документ ушёл в WMS — файл за ним; состояние отправки в историю не идёт. */
    @Test
    void sendingTheFileToWmsIsNotAHistoryEvent() {
        String docId = draft();
        String name = "audit-wms-" + UUID.randomUUID().toString().substring(0, 8) + ".pdf";
        files.add(DocumentType.RECEIPTS, docId, List.of(new Upload(name, PDF)));
        int before = fileEvents(docId, name).size();
        assertTrue(before > 0, "приложенный файл не записан — дальше проверять нечего");

        drafts.confirm(DocumentType.RECEIPTS, docId);
        files.deliverDue();
        String state = owner().jdbc.sql("SELECT wms_state FROM dbo.stored_file WHERE doc_id = :d::uuid")
                .param("d", docId).query(String.class).single();
        assertEquals("sent", state, "файл не ушёл в WMS — проверка ничего не проверила");

        List<Map<String, Object>> after = fileEvents(docId, name);
        assertEquals(before, after.size(), "отправка файла в WMS попала в историю: " + after);
    }

    /** События по файлу из истории документа — от имени клиента, как читает экран. */
    private List<Map<String, Object>> fileEvents(String docId, String name) {
        String depositor = depositorId(USER, DEPOSITOR);
        return new TransactionTemplate(txManager).execute(tx -> {
            tx.setRollbackOnly();
            jdbc.sql("SELECT set_config('app.depositor_id', :d, true), set_config('app.locale', 'ru', true)")
                    .param("d", depositor).query().listOfRows();
            return jdbc.sql("SELECT * FROM dbo.audit_history('receipts', :id)")
                    .param("id", docId).query().listOfRows().stream()
                    .filter(r -> ("file:" + name).equals(r.get("part")))
                    .toList();
        });
    }
}
