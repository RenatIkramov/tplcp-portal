package com.ahlers.portal3pl.columns;

import java.util.List;
import java.util.Map;
import java.util.Set;

/**
 * Колонки, которых нет у клиента без упаковок (V157).
 *
 * <p>У списка товаров две такие колонки: «Используются упаковки» и
 * «Единица заказа». Галочка «Используются упаковки» снята — их нет
 * ни в раскладке (а с ней и в карточке товара, и в окне ⚙ Колонки),
 * ни среди фильтров. В настройке полей клиента у администратора они
 * остаются: это настройка на случай, когда галочку включат.
 */
public final class PackagingColumns {

    private static final Map<String, Set<String>> BY_TABLE =
            Map.of("sku", Set.of("hasPackaging", "orderUnit"));

    private PackagingColumns() {
    }

    /** Строки раскладки или фильтров без колонок упаковок; включены упаковки — как есть. */
    public static List<Map<String, Object>> drop(List<Map<String, Object>> rows, boolean packagingsEnabled) {
        if (packagingsEnabled) {
            return rows;
        }
        return rows.stream()
                .filter(r -> !BY_TABLE.getOrDefault(String.valueOf(r.get("tableKey")), Set.of())
                        .contains(String.valueOf(r.get("columnId"))))
                .toList();
    }
}
