package com.ahlers.portal3pl.integration;

import com.ahlers.portal3pl.auth.SessionUser;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * «Интеграция» → «Завершённые документы» (V164):
 * <pre>
 *   GET  /api/admin/document-retention        срок, дней, и итог последней уборки
 *   PUT  /api/admin/document-retention        {days}
 *   POST /api/admin/document-retention/run    убрать сейчас
 * </pre>
 */
@RestController
@RequestMapping("/api/admin/document-retention")
public class DocumentRetentionController {

    private final DocumentRetentionService retention;
    private final SessionUser session;

    public DocumentRetentionController(DocumentRetentionService retention, SessionUser session) {
        this.retention = retention;
        this.session = session;
    }

    /** Тело запроса: срок в днях. */
    public record Days(Integer days) {
    }

    @GetMapping
    public Map<String, Object> settings(HttpServletRequest request) {
        return retention.settings(session.requireUser(request));
    }

    @PutMapping
    public Map<String, Object> save(@RequestBody Days body, HttpServletRequest request) {
        return retention.save(session.requireUser(request), body.days());
    }

    @PostMapping("/run")
    public Map<String, Object> run(HttpServletRequest request) {
        return retention.runNow(session.requireUser(request));
    }
}
