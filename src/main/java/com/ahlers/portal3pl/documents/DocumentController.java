package com.ahlers.portal3pl.documents;

import com.ahlers.portal3pl.auth.SessionUser;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.http.HttpStatus;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.ResponseStatus;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RequestParam;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * Один контроллер на три типа документов: поступления, заказы, перемещения.
 * Тип приходит частью адреса и проверяется по перечислению DocumentType.
 * <p>
 *   GET /api/receipts?filter.status=received&filter.date.from=2026-09-01
 *   GET /api/list-filters/receipts     — какие фильтры доступны человеку
 *   GET /api/orders/{docId}            — карточка: шапка, состав, детализация
 *   GET /api/transfers/{docId}/lines   — только состав
 */
@RestController
@RequestMapping("/api/{docType:receipts|orders|transfers}")
public class DocumentController {

    private final DocumentService service;
    private final DraftService drafts;
    private final SessionUser session;

    public DocumentController(DocumentService service, DraftService drafts, SessionUser session) {
        this.service = service;
        this.drafts = drafts;
        this.session = session;
    }

    /**
     * Список документов.
     *
     * <p>Фильтры приходят парами {@code filter.<колонка>=значение}
     * (для дат и чисел — {@code filter.<колонка>.from} и {@code .to}),
     * поэтому принимаются картой целиком: набор колонок задаётся
     * справочником и меняется миграцией, а не подписью этого метода.
     * Что из присланного законно, решает {@code ListFilters}.
     *
     * <p>Страница и порядок — тем же способом: {@code page},
     * {@code pageSize}, {@code sort} (идентификатор колонки экрана)
     * и {@code dir} ({@code asc} / {@code desc}); проверяет их
     * {@code ListPaging}.
     *
     * <p>Ответ — не массив, а конверт
     * {@code {rows, total, page, pageSize}}: вместе со строками экрану
     * нужно «всего 134», а по двадцати присланным строкам это число
     * не сосчитать.
     */
    @GetMapping
    public Map<String, Object> list(
            @PathVariable String docType,
            @RequestParam Map<String, String> params,
            HttpServletRequest request) {
        return service.list(session.requireUser(request), DocumentType.ofPath(docType), params);
    }

    @GetMapping("/{docId}")
    public Map<String, Object> card(@PathVariable String docType, @PathVariable String docId) {
        return service.card(DocumentType.ofPath(docType), docId);
    }

    @GetMapping("/{docId}/lines")
    public List<Map<String, Object>> lines(@PathVariable String docType, @PathVariable String docId) {
        return service.lines(DocumentType.ofPath(docType), docId);
    }

    @GetMapping("/{docId}/line-details")
    public List<Map<String, Object>> lineDetails(
            @PathVariable String docType,
            @PathVariable String docId,
            @RequestParam(required = false) Integer lineNumber) {
        return service.lineDetails(DocumentType.ofPath(docType), docId, lineNumber);
    }

    /**
     * История документа: кто, когда и что менял (журнал действий, V116).
     * Страницей (V159): {@code limit} событий старше {@code before}; без них — вся.
     */
    @GetMapping("/{docId}/history")
    public List<Map<String, Object>> history(@PathVariable String docType, @PathVariable String docId,
                                             @RequestParam(required = false) Long before,
                                             @RequestParam(required = false) Integer limit) {
        return service.history(DocumentType.ofPath(docType), docId, before, limit);
    }

    // ---------- Запись: черновики (этап 7, решение Р5) ----------

    /** Создать черновик. Тело запроса — поля шапки, можно пустое. */
    @PostMapping
    @ResponseStatus(HttpStatus.CREATED)
    public Map<String, Object> create(@PathVariable String docType,
                                      @RequestBody(required = false) Map<String, Object> header) {
        return drafts.create(DocumentType.ofPath(docType), header == null ? Map.of() : header);
    }

    /** Изменить шапку черновика. */
    @PutMapping("/{docId}")
    public Map<String, Object> updateHeader(@PathVariable String docType,
                                            @PathVariable String docId,
                                            @RequestBody Map<String, Object> header) {
        return drafts.updateHeader(DocumentType.ofPath(docType), docId, header);
    }

    /** Транспортный раздел: отдельный запрос, свои правила доступа (Р5). */
    @PutMapping("/{docId}/transport")
    public Map<String, Object> updateTransport(@PathVariable String docType,
                                               @PathVariable String docId,
                                               @RequestBody Map<String, Object> transport) {
        return drafts.updateTransport(DocumentType.ofPath(docType), docId, transport);
    }

    /**
     * Повторить отправку транспорта, который не дошёл до WMS (V84).
     * Автоповтор — вместе с интеграцией (этап 8).
     */
    @PostMapping("/{docId}/transport/resend")
    public Map<String, Object> resendTransport(@PathVariable String docType,
                                               @PathVariable String docId) {
        return drafts.resendTransport(DocumentType.ofPath(docType), docId);
    }

    @DeleteMapping("/{docId}")
    @ResponseStatus(HttpStatus.NO_CONTENT)
    public void delete(@PathVariable String docType, @PathVariable String docId) {
        drafts.delete(DocumentType.ofPath(docType), docId);
    }

    @PostMapping("/{docId}/lines")
    public Map<String, Object> addLine(@PathVariable String docType,
                                       @PathVariable String docId,
                                       @RequestBody Map<String, Object> line) {
        return drafts.addLine(DocumentType.ofPath(docType), docId, line);
    }

    /** Заменить состав документа целиком (экран черновика присылает итоговый список). */
    @PutMapping("/{docId}/lines")
    public Map<String, Object> replaceLines(@PathVariable String docType,
                                            @PathVariable String docId,
                                            @RequestBody List<Map<String, Object>> lines) {
        return drafts.replaceLines(DocumentType.ofPath(docType), docId, lines);
    }

    @PutMapping("/{docId}/lines/{lineNumber}")
    public Map<String, Object> updateLine(@PathVariable String docType,
                                          @PathVariable String docId,
                                          @PathVariable int lineNumber,
                                          @RequestBody Map<String, Object> line) {
        return drafts.updateLine(DocumentType.ofPath(docType), docId, lineNumber, line);
    }

    /** Удаление строк пачкой — в демо это флажки в составе документа. */
    @DeleteMapping("/{docId}/lines")
    public Map<String, Object> deleteLines(@PathVariable String docType,
                                           @PathVariable String docId,
                                           @RequestParam List<Integer> lineNumbers) {
        return drafts.deleteLines(DocumentType.ofPath(docType), docId, lineNumbers);
    }

    /** Проверить готовность к отправке, не отправляя. */
    @GetMapping("/{docId}/validate")
    public Map<String, Object> validate(@PathVariable String docType, @PathVariable String docId) {
        List<String> problems = drafts.problemTexts(DocumentType.ofPath(docType), docId);
        return Map.of("canConfirm", problems.isEmpty(), "problems", problems);
    }

    /** Подтвердить: проверка, задание в очередь WMS и первая попытка отправки (V127). */
    @PostMapping("/{docId}/confirm")
    public Map<String, Object> confirm(@PathVariable String docType, @PathVariable String docId,
                                       @RequestParam(defaultValue = "false") boolean checkStock) {
        return drafts.confirm(DocumentType.ofPath(docType), docId, checkStock);
    }

    /** «Отправить ещё раз» у документа с ошибкой отправки (аудит A1, V127). */
    @PostMapping("/{docId}/resend")
    public Map<String, Object> resend(@PathVariable String docType, @PathVariable String docId) {
        return drafts.resend(DocumentType.ofPath(docType), docId);
    }
}
