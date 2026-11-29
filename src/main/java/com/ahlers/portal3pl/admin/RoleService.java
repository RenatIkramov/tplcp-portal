package com.ahlers.portal3pl.admin;

import com.ahlers.portal3pl.auth.PortalUser;
import com.ahlers.portal3pl.common.Fail;
import com.ahlers.portal3pl.common.MsgRef;
import com.ahlers.portal3pl.common.SqlRows;
import org.springframework.jdbc.core.simple.JdbcClient;
import org.springframework.stereotype.Service;
import org.springframework.transaction.annotation.Transactional;

import java.util.LinkedHashMap;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.regex.Pattern;

/**
 * Роли и права доступа (V161, решения заказчика 27.11.2026; документ
 * «Ролевая модель — решение»).
 *
 * <p>Право — из перечня, который задаёт код ({@code permission}): каждое
 * право где-то проверяется, поэтому с экрана оно не заводится, а только
 * включается в роли. Роль — набор прав и вид: «Поклажедатель» (ровно одна
 * организация), «Склад» (свои склады), «Офис 3PL» (по доступам),
 * «Администрирование» (по доступам; права администрирования — только
 * у этого вида, V165).
 *
 * <p>Правила:
 * <ul>
 *   <li>стандартную роль нельзя удалить и сменить ей вид;</li>
 *   <li>своей роли вид не меняется, пока у неё есть пользователи — от вида
 *       зависит, чьи данные человек видит;</li>
 *   <li>права администратора не меняются: у него все, подходящие его виду
 *       («Администрирование»), иначе портал остался бы без того, кто
 *       раздаёт права;</li>
 *   <li>роль с пользователями не удаляется;</li>
 *   <li>право, которое действует только у роли одного вида («пользователи
 *       своей компании» — у «Поклажедателя», «своего склада» — у «Склада»,
 *       V162), другой роли не даётся: у неё оно ничего бы не делало.</li>
 * </ul>
 * Права проверяются по базе на каждом запросе, поэтому правка роли
 * действует сразу; экран человека обновится при следующем входе или
 * перезагрузке страницы.
 *
 * <p>Право на сам экран — «Роли и права» ({@code admin.roles}).
 */
@Service
public class RoleService {

    static final String ADMIN = "admin";
    private static final Set<String> KINDS = Set.of("depositor", "warehouse", "office", "admin");
    private static final Pattern CODE = Pattern.compile("^[a-z][a-z0-9_]{1,19}$");

    private final JdbcClient jdbc;
    private final AdminUserService users;

    public RoleService(JdbcClient jdbc, AdminUserService users) {
        this.jdbc = jdbc;
        this.users = users;
    }

    /** Роль с экрана: код (у новой), название на языках (код языка → имя), вид и права. */
    public record Role(String code, Map<String, String> names, String kind, List<String> permissions) {
    }

    /** Роли, перечень прав по группам и языки названий — всё для экрана «Роли». */
    @Transactional(readOnly = true)
    public Map<String, Object> catalog(PortalUser actor) {
        users.require(actor, "admin.roles");
        Map<String, Object> out = new LinkedHashMap<>();
        out.put("roles", roles());
        out.put("permissions", SqlRows.toCamelCase(jdbc.sql("""
                        SELECT perm_code, group_code, text_key, role_kind FROM dbo.permission ORDER BY sort_order
                        """).query().listOfRows()));
        out.put("locales", SqlRows.toCamelCase(jdbc.sql("""
                        SELECT code, name, COALESCE(is_default, false) AS is_default
                          FROM dbo.dictionary_locale
                         WHERE COALESCE(is_active, false) OR COALESCE(is_default, false)
                         ORDER BY COALESCE(is_default, false) DESC, sort_order NULLS LAST, code
                        """).query().listOfRows()));
        return out;
    }

    /** Названия роли на языках: язык по умолчанию — само значение, остальные — переводы. */
    @Transactional(readOnly = true)
    public Map<String, String> names(PortalUser actor, String code) {
        users.require(actor, "admin.roles");
        Map<String, Object> role = role(code);
        Map<String, String> names = new LinkedHashMap<>();
        names.put(defaultLocale(), (String) role.get("baseName"));
        jdbc.sql("""
                        SELECT l.code, t.name FROM dbo.enum_text t
                          JOIN dbo.dictionary_locale l ON l.locale_id = t.locale_id
                         WHERE t.enum_key = 'enum_user_role' AND t.value_id = :id AND t.name IS NOT NULL
                        """)
                .param("id", String.valueOf(role.get("roleId")))
                .query((rs, n) -> names.put(rs.getString(1), rs.getString(2)))
                .list();
        return names;
    }

    /** Создать (code == null) или сохранить роль. Возвращает каталог заново. */
    @Transactional
    public Map<String, Object> save(PortalUser actor, String existingCode, Role r) {
        users.require(actor, "admin.roles");
        boolean isNew = existingCode == null;
        String code = isNew ? (r.code() == null ? "" : r.code().trim()) : existingCode;
        Map<String, Object> was = isNew ? null : role(code);
        if (isNew) {
            if (!CODE.matcher(code).matches()) {
                throw Fail.badRequest("error.role.code_invalid");
            }
            if (roleRow(code) != null) {
                throw Fail.conflict("error.role.code_taken", "role", code);
            }
        }
        String base = r.names() == null ? null : r.names().get(defaultLocale());
        if (base == null || base.isBlank()) {
            throw Fail.badRequest("error.role.name_required");
        }
        String kind = r.kind();
        if (kind == null || !KINDS.contains(kind)) {
            throw Fail.badRequest("error.role.kind_unknown");
        }
        if (was != null && !kind.equals(was.get("roleKind"))
                && (Boolean.TRUE.equals(was.get("isSystem")) || ((Number) was.get("users")).longValue() > 0)) {
            throw Fail.conflict("error.role.kind_locked");
        }
        List<String> perms = r.permissions() == null ? List.of() : r.permissions();
        // право → вид роли, у которого оно действует (V162); "" — у любого
        Map<String, String> kindOf = new LinkedHashMap<>();
        jdbc.sql("SELECT perm_code, COALESCE(role_kind, '') FROM dbo.permission")
                .query((rs, n) -> kindOf.put(rs.getString(1), rs.getString(2))).list();
        Set<String> known = kindOf.keySet();
        for (String perm : perms) {
            if (!known.contains(perm)) {
                throw Fail.badRequest("error.role.permission_unknown", "perm", perm);
            }
            // право для одного вида роли — только у роли этого вида (V162);
            // права администрирования — только у вида «Администрирование» (V165)
            String only = kindOf.get(perm);
            if (!only.isEmpty() && !only.equals(kind)) {
                throw Fail.badRequest("error.role.permission_kind",
                        "perm", MsgRef.of("perm." + perm), "kind", MsgRef.of("role.kind." + only));
            }
        }
        // у администратора — все права, подходящие его виду (V165)
        if (ADMIN.equals(code) && !Set.copyOf(perms).equals(fitting(kindOf, kind))) {
            throw Fail.conflict("error.role.admin_fixed");
        }

        // Integer, а не Number: Number приходил дробным («6.0»), и перевод не находил роль
        Integer id = jdbc.sql("SELECT dbo.admin_role_save(:code, :name, :kind, :perms::text[])")
                .param("code", code)
                .param("name", base.trim())
                .param("kind", kind)
                .param("perms", "{" + String.join(",", perms) + "}")
                .query(Integer.class)
                .single();
        // переводы названия — на остальные языки; пустое — перевода нет
        String def = defaultLocale();
        for (Map.Entry<String, String> e : r.names().entrySet()) {
            if (e.getKey().equals(def)) continue;
            jdbc.sql("SELECT dbo.enum_text_save('enum_user_role', :id, :locale, :name, NULL)")
                    .param("id", String.valueOf(id))
                    .param("locale", e.getKey())
                    .param("name", e.getValue())
                    .query().listOfRows();
        }
        return catalog(actor);
    }

    /** Удалить свою роль, если у неё нет пользователей. */
    @Transactional
    public Map<String, Object> delete(PortalUser actor, String code) {
        users.require(actor, "admin.roles");
        Map<String, Object> was = role(code);
        if (Boolean.TRUE.equals(was.get("isSystem"))) {
            throw Fail.conflict("error.role.system");
        }
        long count = ((Number) was.get("users")).longValue();
        if (count > 0) {
            throw Fail.conflict("error.role.in_use", "count", count);
        }
        jdbc.sql("SELECT dbo.admin_role_delete(:code)").param("code", code).query().listOfRows();
        return catalog(actor);
    }

    private List<Map<String, Object>> roles() {
        return users.roleRows();
    }

    /** Права, которые подходят роли этого вида: общие и для этого вида. */
    private static Set<String> fitting(Map<String, String> kindOf, String kind) {
        Set<String> out = new java.util.HashSet<>();
        kindOf.forEach((perm, only) -> {
            if (only.isEmpty() || only.equals(kind)) {
                out.add(perm);
            }
        });
        return out;
    }

    private Map<String, Object> role(String code) {
        Map<String, Object> row = roleRow(code);
        if (row == null) {
            throw Fail.notFound("error.role.unknown", "role", code);
        }
        return row;
    }

    private Map<String, Object> roleRow(String code) {
        return roles().stream().filter(r -> code.equals(r.get("code"))).findFirst().orElse(null);
    }

    private String defaultLocale() {
        return jdbc.sql("SELECT code FROM dbo.dictionary_locale WHERE is_default").query(String.class)
                .optional().orElse("en");
    }
}
