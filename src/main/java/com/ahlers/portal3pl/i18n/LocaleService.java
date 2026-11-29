package com.ahlers.portal3pl.i18n;

import com.ahlers.portal3pl.admin.AdminUserService;
import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.common.Fail;
import com.ahlers.portal3pl.common.SqlRows;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;

/**
 * Языки портала и тексты интерфейса.
 *
 * <p>Раньше словарь подписей был зашит в вёрстку: добавить язык значило
 * править HTML и выкладывать его заново. Теперь тексты лежат в базе,
 * ведутся из администрирования, а экран получает их одним запросом.
 *
 * <p>Основной язык — английский. Если перевода на выбранный язык нет,
 * отдаётся английский: непереведённая кнопка должна оставаться кнопкой
 * с надписью, а не пустым местом.
 *
 * <p>Выбранный язык хранится в учётной записи, а не в браузере: человек
 * заходит с разных компьютеров, и язык едет за ним.
 */
@Service
public class LocaleService {

    private final JdbcClient jdbc;
    private final AdminUserService users;

    public LocaleService(JdbcClient jdbc, AdminUserService users) {
        this.jdbc = jdbc;
        this.users = users;
    }

    /** Языки для переключателя. Доступно без входа — переключатель есть и на форме входа. */
    @Transactional(readOnly = true)
    public List<Map<String, Object>> locales() {
        return SqlRows.toCamelCase(jdbc
                .sql("SELECT code, name, is_default FROM dbo.v_locales ORDER BY sort_order, name")
                .query()
                .listOfRows());
    }

    /**
     * Все подписи на выбранном языке, ключ → текст.
     * <p>
     * Отдаём разом, а не по одной: их меньше трёхсот, экран всё равно
     * применяет их целиком при каждом переключении языка.
     */
    @Transactional(readOnly = true)
    public Map<String, Object> texts(String localeCode) {
        requireKnownLocale(localeCode);
        Map<String, Object> out = new LinkedHashMap<>();
        for (Map<String, Object> row : jdbc.sql("SELECT * FROM dbo.ui_texts(:code::text)")
                .param("code", localeCode)
                .query()
                .listOfRows()) {
            out.put(String.valueOf(row.get("text_key")), row.get("value"));
        }
        return out;
    }

    /**
     * Язык пользователя; пусто — язык портала по умолчанию.
     *
     * <p>Выключенный язык считается невыбранным. Иначе человек, у которого
     * в учётной записи записан язык, потом отключённый администратором,
     * получал бы пустой словарь: переводов для такого языка нет, а откат
     * на язык портала не срабатывал бы — код языка-то в учётной записи
     * есть. На экране это выглядит как портал без надписей.
     */
    @Transactional(readOnly = true)
    public String localeOf(String login) {
        return jdbc.sql("""
                        SELECT COALESCE(l.code, (SELECT code FROM dbo.dictionary_locale WHERE is_default))
                        FROM dbo.app_user u
                        LEFT JOIN dbo.dictionary_locale l
                               ON l.locale_id = u.locale_id AND l.is_active
                        WHERE u.login = :login::text
                        """)
                .param("login", login)
                .query(String.class)
                .optional()
                .orElseGet(this::defaultLocale);
    }

    @Transactional
    public String setLocaleOf(PortalUser user, String localeCode) {
        requireShownLocale(localeCode);
        jdbc.sql("SELECT dbo.user_set_locale(:id::uuid, :code::text)")
                .param("id", user.userId())
                .param("code", localeCode)
                .query()
                .listOfRows();
        return localeCode;
    }

    public String defaultLocale() {
        return jdbc.sql("SELECT code FROM dbo.dictionary_locale WHERE is_default")
                .query(String.class)
                .optional()
                .orElse("en");
    }

    /* ---------------- Ведение переводов ---------------- */

    /**
     * Таблица переводов для экрана администрирования: строка на ключ,
     * колонки на языки, плюс признаки ключа. Так сразу видно, где перевода
     * не хватает и к чему он относится.
     */
    @Transactional(readOnly = true)
    public List<Map<String, Object>> matrix(PortalUser actor) {
        users.require(actor, "admin.texts");
        Map<String, Map<String, Object>> byKey = new LinkedHashMap<>();
        for (Map<String, Object> row : jdbc.sql("SELECT * FROM dbo.ui_text_matrix()")
                .query()
                .listOfRows()) {
            String key = String.valueOf(row.get("text_key"));
            Map<String, Object> line = byKey.computeIfAbsent(key, k -> {
                Map<String, Object> m = new LinkedHashMap<>();
                m.put("textKey", k);
                // признаки ключа: где надпись живёт и что это за объект —
                // по ним переводчик понимает, что именно он переводит
                m.put("scope", row.get("scope"));
                m.put("element", row.get("element"));
                m.put("owner", row.get("owner"));
                m.put("values", new LinkedHashMap<String, Object>());
                return m;
            });
            @SuppressWarnings("unchecked")
            Map<String, Object> values = (Map<String, Object>) line.get("values");
            values.put(String.valueOf(row.get("locale_code")), row.get("value"));
        }
        return List.copyOf(byKey.values());
    }

    @Transactional
    public List<Map<String, Object>> save(PortalUser actor, String textKey, String localeCode,
                                          String value) {
        users.require(actor, "admin.texts");
        requireKnownLocale(localeCode);
        if (textKey == null || textKey.isBlank()) {
            throw Fail.badRequest("error.text.key_required");
        }
        boolean exists = jdbc
                .sql("SELECT EXISTS (SELECT 1 FROM dbo.ui_text_key WHERE text_key = :key::varchar)")
                .param("key", textKey)
                .query(Boolean.class)
                .single();
        if (!exists) {
            // Ключи приходят из вёрстки: выдумывать их в администрировании
            // нельзя — такой текст всё равно негде показать.
            throw Fail.notFound("error.text.key_unused", "key", textKey);
        }
        // Разметка — только из белого списка (аудит S5, V122): тексты идут
        // в страницу как разметка, и на форму входа тоже. Правило в базе
        // (ui_text_markup_ok); здесь — чтобы ответить человеку, а не сбоем.
        boolean markupOk = jdbc.sql("SELECT dbo.ui_text_markup_ok(:value::text)")
                .param("value", value)
                .query(Boolean.class)
                .single();
        if (!markupOk) {
            throw Fail.badRequest("error.text.markup_not_allowed");
        }
        jdbc.sql("SELECT dbo.ui_text_save(:key::text, :code::text, :value::text)")
                .param("key", textKey)
                .param("code", localeCode)
                .param("value", value)
                .query()
                .listOfRows();
        return matrix(actor);
    }

    /**
     * Язык показывается в переключателе — то есть его можно ВЫБРАТЬ себе.
     *
     * <p>Отличается от {@link #requireKnownLocale}: выключенный язык
     * в справочнике есть, переводы для него заводить можно, а работать
     * на нём нельзя — переводов у него ещё нет, и портал показал бы
     * язык отката.
     */
    private void requireShownLocale(String code) {
        boolean shown = jdbc
                .sql("SELECT EXISTS (SELECT 1 FROM dbo.v_locales WHERE code = :code::varchar)")
                .param("code", code == null ? "" : code)
                .query(Boolean.class)
                .single();
        if (!shown) {
            throw Fail.notFound("error.locale.unknown", "code", code);
        }
    }

    /* ---------------- Справочник языков ---------------- */

    /**
     * Все языки, включая выключенные — справочник в администрировании.
     *
     * <p>Отдельно от {@link #locales()}: тот отвечает на вопрос «что
     * показывать в переключателе» и выключенные намеренно скрывает.
     * Чтобы язык можно было ВКЛЮЧИТЬ обратно, администратору нужен
     * список целиком.
     */
    @Transactional(readOnly = true)
    public List<Map<String, Object>> allLocales(PortalUser actor) {
        users.require(actor, "admin.directories");
        return SqlRows.toCamelCase(jdbc
                .sql("SELECT * FROM dbo.v_locales_all ORDER BY sort_order NULLS LAST, name")
                .query()
                .listOfRows());
    }

    /**
     * Показывать язык в переключателе или нет.
     *
     * <p>Язык по умолчанию выключить нельзя: на него откатываются все
     * недостающие переводы, и без него портал остался бы без текстов.
     * Проверка здесь, а не только на экране: серая галочка — удобство,
     * а не защита (§6.3 про то же самое).
     */
    @Transactional
    public List<Map<String, Object>> setLocaleShown(PortalUser actor, String code, boolean shown) {
        users.require(actor, "admin.directories");
        requireKnownLocale(code);
        if (!shown && isDefault(code)) {
            throw Fail.conflict("error.locale.default_cannot_hide");
        }
        jdbc.sql("UPDATE dbo.dictionary_locale SET is_active = :shown WHERE code = :code::varchar")
                .param("shown", shown)
                .param("code", code)
                .update();
        return allLocales(actor);
    }

    /**
     * Сделать язык языком портала по умолчанию.
     *
     * <p>Он ровно один — в базе на это стоит уникальный индекс (V25),
     * поэтому прежний признак снимается в той же транзакции. И заодно
     * язык включается: выключенный язык по умолчанию — это портал
     * без запасных текстов.
     */
    @Transactional
    public List<Map<String, Object>> setDefaultLocale(PortalUser actor, String code) {
        users.require(actor, "admin.directories");
        requireKnownLocale(code);
        jdbc.sql("UPDATE dbo.dictionary_locale SET is_default = NULL WHERE is_default").update();
        jdbc.sql("""
                        UPDATE dbo.dictionary_locale
                           SET is_default = true, is_active = true
                         WHERE code = :code::varchar
                        """)
                .param("code", code)
                .update();
        return allLocales(actor);
    }

    private boolean isDefault(String code) {
        return jdbc.sql("""
                        SELECT COALESCE(is_default, false) FROM dbo.dictionary_locale
                        WHERE code = :code::varchar
                        """)
                .param("code", code)
                .query(Boolean.class)
                .single();
    }

    /** Язык существует в справочнике — включённый или нет. */
    private void requireKnownLocale(String code) {
        boolean known = jdbc
                .sql("SELECT EXISTS (SELECT 1 FROM dbo.dictionary_locale WHERE code = :code::varchar)")
                .param("code", code == null ? "" : code)
                .query(Boolean.class)
                .single();
        if (!known) {
            throw Fail.notFound("error.locale.unknown", "code", code);
        }
    }
}
