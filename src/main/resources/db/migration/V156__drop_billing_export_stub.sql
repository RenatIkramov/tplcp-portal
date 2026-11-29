SET search_path = dbo;

-- =====================================================================
-- V156. Убрана кнопка-заглушка «Экспортировать в Excel» в «Биллинге»
-- =====================================================================
-- Решение заказчика 23.11.2026. Кнопка досталась от прототипа: ничего
-- не выгружала, а показывала плашку «Экспорт тарифов и услуг в Excel».
-- Экспорта из портала не будет — выгрузку делает отчёт WMS (каталог
-- отчётов, место «Биллинг»). Кнопка удалена из разметки, здесь — её
-- подпись.

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM table_column
              WHERE text_key = 'billing.button.export_to_excel'
                 OR group_key = 'billing.button.export_to_excel')
     OR EXISTS (SELECT 1 FROM audit_field WHERE text_key = 'billing.button.export_to_excel') THEN
    RAISE EXCEPTION 'ключ billing.button.export_to_excel ещё нужен — удалять нельзя';
  END IF;
END $$;

DELETE FROM ui_text     WHERE text_key = 'billing.button.export_to_excel';
DELETE FROM ui_text_key WHERE text_key = 'billing.button.export_to_excel';
