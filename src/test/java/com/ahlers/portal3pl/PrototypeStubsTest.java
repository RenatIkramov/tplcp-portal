package com.ahlers.portal3pl;

import org.junit.jupiter.api.Test;

import java.io.IOException;
import java.nio.charset.StandardCharsets;
import java.nio.file.Files;
import java.nio.file.Path;
import java.util.ArrayList;
import java.util.List;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Заглушек прототипа в разметке нет (26.11.2026).
 *
 * <p>Прототип ставил кнопкам вместо действия плашку:
 * {@code data-call="notify" data-args="[«Скачивается: Шаблон_….xlsx»]"}.
 * Последние две — у «Скачать шаблон Excel» в товарах и упаковках —
 * жили до 26.11.2026: excel.js находил кнопку по тексту заглушки
 * и подменял обработчик. Работало, но кнопка без своего id держалась
 * на русском тексте в атрибуте, а вернувшаяся заглушка без подмены
 * снова изображала бы скачивание (как кнопка упаковок до V81).
 *
 * <p>Кнопка, которая нажимается и ничего не делает, хуже отсутствующей:
 * действие кнопки — своя функция, а не плашка «скоро будет».
 */
class PrototypeStubsTest {

    private static final Path INDEX = Path.of("src", "main", "resources", "static", "index.html");

    /** Элемент, у которого вместо действия — плашка: {@code data-call="notify"}. */
    private static final Pattern NOTIFY_STUB = Pattern.compile("<[^>]*\\sdata-call=\"notify\"[^>]*>");

    @Test
    void markupHasNoNotifyStubs() throws IOException {
        String html = Files.readString(INDEX, StandardCharsets.UTF_8);
        List<String> found = new ArrayList<>();
        Matcher m = NOTIFY_STUB.matcher(html);
        while (m.find()) {
            found.add(m.group());
        }
        assertTrue(found.isEmpty(), "в разметке остались заглушки прототипа (плашка вместо действия):\n"
                + String.join("\n", found));
    }

    /** У кнопок шаблонов справочников — свои id: их подключает excel.js. */
    @Test
    void catalogueTemplateButtonsHaveIds() throws IOException {
        String html = Files.readString(INDEX, StandardCharsets.UTF_8);
        for (String id : List.of("skuTemplateBtn", "packagingTemplateBtn")) {
            assertTrue(html.contains("id=\"" + id + "\""), "в разметке нет кнопки #" + id);
        }
    }
}
