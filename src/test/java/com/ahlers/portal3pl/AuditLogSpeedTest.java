package com.ahlers.portal3pl;

import org.junit.jupiter.api.Test;

import java.util.List;

import static org.junit.jupiter.api.Assertions.assertEquals;
import static org.junit.jupiter.api.Assertions.assertTrue;

/**
 * Журнал действий не зарастает проверками и строится одним проходом
 * (13.11.2026, V131).
 *
 * <p>НАЙДЕНО. AuditLogTabTest падал по таймауту: первая страница журнала
 * строилась десятки секунд. Четыре пятых журнала писали сами проверки —
 * подготовка и возврат настроек клиента шли под его логином, — а сводка
 * событий считалась дважды и с JIT, которому здесь нечего ускорять.
 */
class AuditLogSpeedTest extends PortalTestBase {

    /**
     * Сколько событий клиента в журнале за сегодня. Сам журнал portal_app
     * не читает — только функциями администратора.
     */
    private long rows() {
        return jdbc.sql("SELECT (dbo.admin_audit_log(NULL, :a, NULL, current_date, NULL, 1, 1) ->> 'total')::bigint")
                .param("a", USER).query(Long.class).single();
    }

    /** Подготовка и возврат настроек клиента — под его логином, а журнал не растёт. */
    @Test
    void preparingSettingsIsNotJournaled() {
        signIn();   // соединения теперь несут логин клиента — как в любой проверке
        // проверка что-то поменяла клиенту — возврату есть что возвращать
        // (V161: права — у роли; снятое право тоже вернёт возврат настроек)
        owner().jdbc.sql("UPDATE dbo.app_user SET position = 'QA-журнал' WHERE user_id = :id::uuid")
                .param("id", userId(USER)).update();
        owner().jdbc.sql("""
                        DELETE FROM dbo.role_permission WHERE perm_code = 'view.billing'
                           AND role_id = (SELECT id FROM dbo.enum_user_role WHERE code = 'depositor')
                        """).update();
        long before = rows();
        PersonalSettings settings = new PersonalSettings(owner(), List.of(USER, OTHER_USER),
                hashOf(USER_PASSWORD)).remember();
        settings.startClean();
        settings.restore();
        assertEquals(before, rows(), "подготовка настроек проверки попала в журнал действий");
    }

    /** Сводка журнала — один проход и без JIT. */
    @Test
    void auditFunctionsAreCheap() {
        String page = jdbc.sql("SELECT prosrc FROM pg_proc WHERE proname = 'admin_audit_log'")
                .query(String.class).single();
        assertTrue(page.contains("count(*) OVER ()"), "admin_audit_log снова сводит журнал дважды");
        List<String> withJit = jdbc.sql("""
                        SELECT proname FROM pg_proc
                         WHERE proname IN ('audit_net', 'admin_audit_log', 'audit_history', 'admin_audit_history')
                           AND NOT ('jit=off' = ANY (COALESCE(proconfig, '{}')))
                        """)
                .query(String.class).list();
        assertTrue(withJit.isEmpty(), "функции журнала без jit=off: " + withJit);
    }
}
