package com.ahlers.portal3pl.admin;

import com.ahlers.portal3pl.auth.SessionUser;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.DeleteMapping;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.Map;

/**
 * Экран «Роли» (V161):
 * <pre>
 *   GET    /api/admin/role-directory           роли, перечень прав, языки названий
 *   GET    /api/admin/role-directory/{code}    названия роли на языках
 *   POST   /api/admin/role-directory           создать {code, names, kind, permissions}
 *   PUT    /api/admin/role-directory/{code}    сохранить {names, kind, permissions}
 *   DELETE /api/admin/role-directory/{code}    удалить свою роль без пользователей
 * </pre>
 * Короткий список ролей для карточки пользователя — прежний
 * {@code GET /api/admin/roles}.
 */
@RestController
@RequestMapping("/api/admin/role-directory")
public class RoleController {

    private final RoleService roles;
    private final SessionUser session;

    public RoleController(RoleService roles, SessionUser session) {
        this.roles = roles;
        this.session = session;
    }

    @GetMapping
    public Map<String, Object> catalog(HttpServletRequest request) {
        return roles.catalog(session.requireUser(request));
    }

    @GetMapping("/{code}")
    public Map<String, String> names(@PathVariable String code, HttpServletRequest request) {
        return roles.names(session.requireUser(request), code);
    }

    @PostMapping
    public Map<String, Object> create(@RequestBody RoleService.Role body, HttpServletRequest request) {
        return roles.save(session.requireUser(request), null, body);
    }

    @PutMapping("/{code}")
    public Map<String, Object> save(@PathVariable String code, @RequestBody RoleService.Role body,
                                    HttpServletRequest request) {
        return roles.save(session.requireUser(request), code, body);
    }

    @DeleteMapping("/{code}")
    public Map<String, Object> delete(@PathVariable String code, HttpServletRequest request) {
        return roles.delete(session.requireUser(request), code);
    }
}
