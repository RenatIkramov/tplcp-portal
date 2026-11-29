package com.ahlers.portal3pl.team;

import com.ahlers.portal3pl.auth.SessionUser;
import jakarta.servlet.http.HttpServletRequest;
import org.springframework.web.bind.annotation.GetMapping;
import org.springframework.web.bind.annotation.PathVariable;
import org.springframework.web.bind.annotation.PostMapping;
import org.springframework.web.bind.annotation.PutMapping;
import org.springframework.web.bind.annotation.RequestBody;
import org.springframework.web.bind.annotation.RequestMapping;
import org.springframework.web.bind.annotation.RestController;

import java.util.List;
import java.util.Map;

/**
 * «Пользователи» в личном кабинете (V162):
 * <pre>
 *   GET  /api/me/team                    кем вошедший вправе управлять
 *   GET  /api/me/team/options            что можно выбрать при заведении: роли, клиенты, склады
 *   POST /api/me/team                    завести {login, fullName, position, phone, roleCode,
 *                                        depositorIds, allDepositors, warehouseIds} → {login, password, users}
 *   PUT  /api/me/team/{id}/active        {isActive} — заблокировать / разблокировать
 *   POST /api/me/team/{id}/password      выдать временный пароль {login, password, users}
 * </pre>
 * V162, V163.
 */
@RestController
@RequestMapping("/api/me/team")
public class TeamController {

    private final TeamService team;
    private final SessionUser session;

    public TeamController(TeamService team, SessionUser session) {
        this.team = team;
        this.session = session;
    }

    /** Тело запроса блокировки. */
    public record Active(Boolean isActive) {
    }

    @GetMapping
    public List<Map<String, Object>> list(HttpServletRequest request) {
        return team.list(session.requireUser(request));
    }

    @GetMapping("/options")
    public Map<String, Object> options(HttpServletRequest request) {
        return team.options(session.requireUser(request));
    }

    @PostMapping
    public Map<String, Object> create(@RequestBody TeamService.NewUser body, HttpServletRequest request) {
        return team.create(session.requireUser(request), body);
    }

    @PutMapping("/{userId}/active")
    public List<Map<String, Object>> setActive(@PathVariable String userId, @RequestBody Active body,
                                               HttpServletRequest request) {
        return team.setActive(session.requireUser(request), userId, Boolean.TRUE.equals(body.isActive()));
    }

    @PostMapping("/{userId}/password")
    public Map<String, Object> issuePassword(@PathVariable String userId, HttpServletRequest request) {
        return team.issuePassword(session.requireUser(request), userId);
    }
}
