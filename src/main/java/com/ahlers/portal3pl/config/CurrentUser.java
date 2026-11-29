package com.ahlers.portal3pl.config;

import com.ahlers.portal3pl.common.Fail;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Component;

/**
 * Кто выполняет действие. Логин берётся из сессии (см. AuthFilter),
 * идентификатор — из базы по логину.
 * <p>
 * Для записи документов пользователь обязателен: поля «кто создал» и
 * «кто изменил» требует §11 спецификации, и ставить их наугад нельзя.
 */
@Component
public class CurrentUser {

    private final JdbcClient jdbc;

    public CurrentUser(JdbcClient jdbc) {
        this.jdbc = jdbc;
    }

    public String requireUserId() {
        String login = DepositorContext.userLogin();
        if (login == null || login.isBlank()) {
            throw Fail.unauthorized("error.auth.sign_in_required");
        }
        return jdbc.sql("SELECT user_id::text FROM dbo.app_user WHERE login = :login AND is_active")
                .param("login", login)
                .query(String.class)
                .optional()
                .orElseThrow(() -> Fail.forbidden("error.user.not_found_or_blocked"));
    }

    /**
     * Права вошедшего — по его роли, из базы на каждом запросе (V161):
     * роль и её права могли поменять после входа, и старый сеанс этого
     * не переживает. Не вошёл или заблокирован — прав нет.
     */
    public java.util.Set<String> permissions() {
        String login = DepositorContext.userLogin();
        if (login == null || login.isBlank()) {
            return java.util.Set.of();
        }
        String[] perms = jdbc.sql("SELECT dbo.user_permissions(:login::text)")
                .param("login", login)
                .query((rs, n) -> (String[]) rs.getArray(1).getArray())
                .single();
        return java.util.Set.of(perms);
    }

    /** Есть ли у вошедшего право (V161). */
    public boolean has(String permission) {
        String login = DepositorContext.userLogin();
        if (login == null || login.isBlank()) {
            return false;
        }
        return Boolean.TRUE.equals(jdbc.sql("SELECT dbo.user_has_permission(:login::text, :perm::text)")
                .param("login", login).param("perm", permission)
                .query(Boolean.class).single());
    }

    /** Разрешено ли пользователю править транспортный раздел (решение Р5; право doc.transport, V161). */
    public boolean mayEditTransport() {
        return has("doc.transport");
    }

    /**
     * Разрешена ли этому пользователю загрузка справочника из Excel (§6.3;
     * права excel.sku / excel.packaging, V161).
     *
     * <p>Проверяется на сервере, а не скрытием кнопки: §6.3 требует именно
     * этого. Шаблон тоже за этой проверкой — кому загружать нельзя, тому
     * и шаблон незачем, он только вводил бы в заблуждение.
     *
     * @param kind {@code sku} или {@code packaging}
     */
    public void requireExcelUpload(String kind) {
        String permission = switch (kind) {
            case "sku" -> "excel.sku";
            case "packaging" -> "excel.packaging";
            default -> throw new IllegalArgumentException("Неизвестный справочник: " + kind);
        };
        requirePermission(permission, "error.excel.upload_disabled");
    }

    /**
     * Вправе ли пользователь создать и править документ этого вида (права
     * doc.receipts / doc.orders / doc.transfers, V161): и черновик кнопкой
     * «Создать», и загрузку из Excel проверяет одно место.
     *
     * <p>НАЙДЕНО АУДИТОМ (11.11.2026, S3). Прежде галочки «может
     * создавать…» проверяла только загрузка из Excel, а черновик через
     * {@code POST /api/orders} создавался в обход: кнопку прятал экран,
     * адрес оставался открыт.
     */
    public void requireMayCreate(com.ahlers.portal3pl.documents.DocumentType type) {
        switch (type) {
            case ORDERS -> requirePermission("doc.orders", "error.order.create_disabled");
            case RECEIPTS -> requirePermission("doc.receipts", "error.receipt.create_disabled");
            case TRANSFERS -> requirePermission("doc.transfers", "error.transfer.create_disabled");
        }
    }

    /** Скрыт ли пользователю раздел «Биллинг» (§6.3; право view.billing, V161) — счета и тарифы. */
    public boolean billingHidden() {
        return !has("view.billing");
    }

    /** Скрыт ли у текущего поклажедателя раздел «Перемещения» (V35). */
    public boolean transfersHidden() {
        return Boolean.TRUE.equals(depositorSettings().get("hideTransfersTab"));
    }

    /**
     * Право роли (V161). Учётной записи нет или она заблокирована — свой
     * отказ {@code error.user.not_found_or_blocked}, а не текст снятого
     * права: на разборе падений тестов иначе искали снятое право, которого
     * не было. Человек через экран сюда заблокированным не попадает — его
     * сеанс гасит проверка на каждом запросе (аудит S4).
     */
    public void requirePermission(String permission, String refusalKey) {
        String login = DepositorContext.userLogin();
        if (login == null || login.isBlank()) {
            throw Fail.unauthorized("error.auth.sign_in_required");
        }
        Boolean active = jdbc.sql("SELECT is_active FROM dbo.app_user WHERE login = :login")
                .param("login", login).query(Boolean.class).optional().orElse(null);
        if (!Boolean.TRUE.equals(active)) {
            throw Fail.forbidden("error.user.not_found_or_blocked");
        }
        if (!has(permission)) {
            throw Fail.forbidden(refusalKey);
        }
    }

    /** Включены ли цена и сумма в строках заказа у текущего поклажедателя (V61). */
    public boolean priceInOrders() {
        return Boolean.TRUE.equals(depositorSettings().get("priceInOrders"));
    }

    /** Используются ли комплекты у текущего поклажедателя (V155); не выбран — да. */
    public boolean kitsEnabled() {
        return !Boolean.FALSE.equals(depositorSettings().get("kitsEnabled"));
    }

    /** Используются ли упаковки у текущего поклажедателя (V157); не выбран — нет. */
    public boolean packagingsEnabled() {
        return Boolean.TRUE.equals(depositorSettings().get("packagingsEnabled"));
    }

    /** У клиента выключены упаковки (V157) — их экранов нет, и запись упаковок отказывает. */
    public void requirePackagingsEnabled() {
        if (!packagingsEnabled()) {
            throw Fail.forbidden("error.packaging.disabled");
        }
    }

    /** То же в строках поступления (V61). */
    public boolean priceInReceipts() {
        return Boolean.TRUE.equals(depositorSettings().get("priceInReceipts"));
    }

    /**
     * Что экрану знать о вошедшем (§6.3): анкета и права роли списком
     * {@code permissions} (V161). Прежних флажков ({@code hideBillingTab},
     * {@code canCreateOrders} и соседей) с аудита 28.11 (D1) нет: экраны
     * читают права роли сами.
     */
    public java.util.Map<String, Object> settings() {
        String login = DepositorContext.userLogin();
        java.util.Map<String, Object> own = jdbc.sql("""
                        SELECT u.position, u.organization, u.phone,
                               to_char(u.last_login_at, 'DD.MM.YYYY, HH24:MI') AS "lastLogin",
                               r.role_kind AS "roleKind"
                        FROM dbo.app_user u
                        JOIN dbo.enum_user_role r ON r.id = u.role_id
                        WHERE u.login = :login
                        """)
                .param("login", login)
                .query()
                .listOfRows()
                .stream()
                .findFirst()
                .orElse(java.util.Map.of());
        if (own.isEmpty()) {
            return own;
        }
        java.util.Set<String> perms = permissions();
        java.util.Map<String, Object> flags = new java.util.LinkedHashMap<>(own);
        flags.put("permissions", perms.stream().sorted().toList());
        own = flags;

        // «Показать раздел перемещения» — настройка поклажедателя, а не
        // человека (V35). Экрану она по-прежнему приходит вместе с личными
        // настройками: ему важно, показывать ли раздел, а не на каком
        // уровне это решили.
        java.util.Map<String, Object> all = new java.util.LinkedHashMap<>(own);
        all.putAll(depositorSettings());
        return all;
    }

    /**
     * Настройки поклажедателя, которые нужны экрану.
     * <p>
     * Три значения: показывать ли раздел «Перемещения» и нужны ли цена
     * с суммой в окне ввода строки поступления и заказа (V61). У перемещения
     * цены нет вовсе — товар не меняет владельца, — поэтому третьего флага
     * не существует.
     * <p>
     * Читаются одним запросом: это одна строка одной функции, и три
     * обращения к ней вместо одного экономили бы только внимание читающего.
     */
    private java.util.Map<String, Object> depositorSettings() {
        String depositorId = DepositorContext.depositorId();
        if (depositorId == null || depositorId.isBlank()) {
            // поклажедатель ещё не выбран — показывать нечего и скрывать нечего
            return java.util.Map.of("hideTransfersTab", false,
                    "priceInReceipts", false,
                    "priceInOrders", false,
                    "kitsEnabled", true,
                    "packagingsEnabled", false);
        }
        return jdbc.sql("""
                        SELECT hide_transfers_tab AS "hideTransfersTab",
                               price_in_receipts  AS "priceInReceipts",
                               price_in_orders    AS "priceInOrders",
                               kits_enabled       AS "kitsEnabled",
                               packagings_enabled AS "packagingsEnabled"
                        FROM dbo.depositor_settings_of(:dep::uuid)
                        """)
                .param("dep", depositorId)
                .query()
                .listOfRows()
                .stream()
                .findFirst()
                .orElse(java.util.Map.of("hideTransfersTab", false,
                        "priceInReceipts", false,
                        "priceInOrders", false,
                        "kitsEnabled", true,
                        "packagingsEnabled", false));
    }
}
