package com.ahlers.portal3pl.integration;

import com.ahlers.portal3pl.admin.AdminUserService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.common.Fail;
import org.slf4j.Logger;
import org.slf4j.LoggerFactory;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.scheduling.annotation.Scheduled;
import org.springframework.stereotype.Service;
import org.springframework.transaction.PlatformTransactionManager;
import org.springframework.transaction.annotation.Transactional;
import org.springframework.transaction.support.TransactionTemplate;
import tools.jackson.core.type.TypeReference;
import tools.jackson.databind.json.JsonMapper;

import java.time.Instant;
import java.util.LinkedHashMap;
import java.util.Map;

/**
 * Срок жизни завершённых документов на портале (V164; решения заказчика
 * 18.11.2026 и 28.11.2026, «Кэш остатков — план реализации», раздел 6а).
 *
 * <p>Документ в статусе 50, 60, 61 или 90 хранится {@code
 * document_retention_days} дней (по умолчанию 7) с момента завершения
 * ({@code closed_at}), потом удаляется вместе со строками и файлами
 * клиента — источник WMS. Черновики, «Ошибка отправки», «Частично
 * отгружен» и документы с неотправленным в WMS не удаляются. Что именно
 * удалять, решает {@code dbo.document_cleanup()}.
 *
 * <p>Уборка — раз в сутки ночью (03:53, после уборки хранилища — та
 * заберёт содержимое файлов следующей ночью) и по кнопке «Убрать сейчас»
 * на экране «Интеграция». В журнал действий не пишется: это работа
 * системы, а не человека.
 */
@Service
public class DocumentRetentionService {

    private static final Logger log = LoggerFactory.getLogger(DocumentRetentionService.class);

    private final JdbcClient jdbc;
    private final AdminUserService users;
    private final TransactionTemplate tx;
    private final JsonMapper json = JsonMapper.builder().build();

    /** Итог последней уборки — для экрана; после перезапуска портала пуст (как у хранилища, V146). */
    private volatile Map<String, Object> last;

    public DocumentRetentionService(JdbcClient jdbc, AdminUserService users, PlatformTransactionManager txManager) {
        this.jdbc = jdbc;
        this.users = users;
        this.tx = new TransactionTemplate(txManager);
    }

    /** Срок и итог последней уборки. */
    @Transactional(readOnly = true)
    public Map<String, Object> settings(PortalUser actor) {
        users.require(actor, "admin.integration");
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("days", jdbc.sql("SELECT dbo.admin_document_retention()").query(Integer.class).single());
        out.put("lastCleanup", last);
        return out;
    }

    @Transactional
    public Map<String, Object> save(PortalUser actor, Integer days) {
        users.require(actor, "admin.integration");
        if (days == null || days < 1 || days > 365) {
            throw Fail.badRequest("error.document_retention.days");
        }
        jdbc.sql("SELECT dbo.admin_document_retention_save(:d)").param("d", days).query(rs -> { });
        return settings(actor);
    }

    /** «Убрать сейчас». */
    public Map<String, Object> runNow(PortalUser actor) {
        users.require(actor, "admin.integration");
        cleanup();
        return tx.execute(s -> settings(actor));
    }

    @Scheduled(cron = "0 53 3 * * *")
    public void nightly() {
        Map<String, Object> done = cleanup();
        log.info("Завершённые документы: {}", done);
    }

    /** Одна уборка, одной транзакцией. */
    public Map<String, Object> cleanup() {
        String body = tx.execute(s -> jdbc.sql("SELECT dbo.document_cleanup()::text").query(String.class).single());
        Map<String, Object> result = new LinkedHashMap<>(json.readValue(body,
                new TypeReference<LinkedHashMap<String, Object>>() { }));
        result.put("at", Instant.now().toString());
        last = result;
        return result;
    }
}
