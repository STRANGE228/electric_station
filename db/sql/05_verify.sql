-- =============================================================================
--  Проверка целостности данных (read-only)
--
--  Возвращает по строке на каждое правило. problems = 0 -> OK.
--  Запуск:  psql -d ev_charging -f sql/05_verify.sql
--  Код возврата psql не меняется, поэтому «провал» виден по колонке status.
-- =============================================================================

WITH checks(ord, check_name, problems) AS (
    -- 1. Баланс кошелька должен равняться сумме всех операций по нему
    SELECT 1, 'wallets.balance = сумма wallet_transactions.amount', count(*)
      FROM (SELECT w.id, w.balance, COALESCE(sum(t.amount), 0) AS total
              FROM wallets w
              LEFT JOIN wallet_transactions t ON t.wallet_id = w.id
             GROUP BY w.id, w.balance) x
     WHERE x.balance <> x.total

    UNION ALL
    -- 2. Последняя операция кошелька должна иметь balance_after = текущий баланс
    SELECT 2, 'последний balance_after = wallets.balance', count(*)
      FROM wallets w
      JOIN LATERAL (SELECT t.balance_after
                      FROM wallet_transactions t
                     WHERE t.wallet_id = w.id
                     ORDER BY t.id DESC LIMIT 1) last ON true
     WHERE last.balance_after <> w.balance

    UNION ALL
    -- 3. Коннектор сессии должен принадлежать станции сессии
    SELECT 3, 'charging_sessions.connector принадлежит station сессии', count(*)
      FROM charging_sessions cs
      JOIN connectors c ON c.id = cs.connector_id
     WHERE c.station_id <> cs.station_id

    UNION ALL
    -- 4. Нет пересекающихся активных броней одного коннектора
    SELECT 4, 'нет пересекающихся ACTIVE-броней', count(*)
      FROM bookings a
      JOIN bookings b
        ON b.connector_id = a.connector_id
       AND b.id < a.id
       AND a.status = 'ACTIVE' AND b.status = 'ACTIVE'
       AND tstzrange(a.start_time, a.end_time, '[)')
           && tstzrange(b.start_time, b.end_time, '[)')

    UNION ALL
    -- 5. На коннектор не более одного действующего тарифа
    SELECT 5, 'не более одного активного тарифа на коннектор', count(*)
      FROM (SELECT connector_id
              FROM connector_tariffs
             WHERE is_active
             GROUP BY connector_id
            HAVING count(*) > 1) x

    UNION ALL
    -- 6. Коннектор в статусе CHARGING всегда имеет текущую сессию
    SELECT 6, 'CHARGING-коннектор имеет current_session_id', count(*)
      FROM connectors
     WHERE status = 'CHARGING' AND current_session_id IS NULL

    UNION ALL
    -- 7. current_session_id указывает на ACTIVE-сессию этого же коннектора
    SELECT 7, 'connectors.current_session_id = ACTIVE-сессия этого коннектора', count(*)
      FROM connectors c
      JOIN charging_sessions cs ON cs.id = c.current_session_id
     WHERE cs.connector_id <> c.id OR cs.status <> 'ACTIVE'

    UNION ALL
    -- 8. Нет двух активных сессий на одном коннекторе
    SELECT 8, 'одна ACTIVE-сессия на коннектор', count(*)
      FROM (SELECT connector_id
              FROM charging_sessions
             WHERE status = 'ACTIVE'
             GROUP BY connector_id
            HAVING count(*) > 1) x

    UNION ALL
    -- 9. Завершённые сессии имеют end_time (дублирует CHECK, но проверяем данные)
    SELECT 9, 'терминальные сессии имеют end_time', count(*)
      FROM charging_sessions
     WHERE status IN ('COMPLETED', 'FAILED', 'CANCELLED') AND end_time IS NULL

    UNION ALL
    -- 10. Стоимость завершённой оплаченной сессии положительна
    SELECT 10, 'оплаченная завершённая сессия имеет total_cost > 0', count(*)
      FROM charging_sessions
     WHERE status = 'COMPLETED' AND payment_status = 'PAID'
       AND (total_cost IS NULL OR total_cost <= 0)

    UNION ALL
    -- 11. Внешние идентификаторы платежей уникальны
    SELECT 11, 'payments.external_id уникален в рамках метода', count(*)
      FROM (SELECT method, external_id
              FROM payments
             WHERE external_id IS NOT NULL
             GROUP BY method, external_id
            HAVING count(*) > 1) x

    UNION ALL
    -- 12. Сессии ссылаются на существующий тариф
    SELECT 12, 'charging_sessions.tariff_id заполнен', count(*)
      FROM charging_sessions WHERE tariff_id IS NULL

    UNION ALL
    -- 13. У уведомлений со статусом SENT заполнен sent_at
    SELECT 13, 'notifications: SENT => sent_at', count(*)
      FROM notifications WHERE status = 'SENT' AND sent_at IS NULL

    UNION ALL
    -- 14. Телеметрия не раньше старта сессии
    SELECT 14, 'meter_values.ts >= charging_sessions.start_time', count(*)
      FROM meter_values m
      JOIN charging_sessions cs ON cs.id = m.session_id
     WHERE m.ts < cs.start_time

    UNION ALL
    -- 15. Все пользователи с ролью PARTNER имеют станции или не имеют (0 — ок)
    SELECT 15, 'users.partner_id ссылается на PARTNER', count(*)
      FROM users u
      JOIN users p ON p.id = u.partner_id
     WHERE p.role <> 'PARTNER'
)
SELECT ord,
       check_name,
       problems,
       CASE WHEN problems = 0 THEN 'OK' ELSE 'FAIL' END AS status
  FROM checks
 ORDER BY ord;

-- -----------------------------------------------------------------------------
-- Сводка по объёму данных
-- -----------------------------------------------------------------------------

SELECT 'users' AS table_name, count(*) AS rows FROM users
UNION ALL SELECT 'wallets',            count(*) FROM wallets
UNION ALL SELECT 'wallet_transactions',count(*) FROM wallet_transactions
UNION ALL SELECT 'stations',           count(*) FROM stations
UNION ALL SELECT 'connectors',         count(*) FROM connectors
UNION ALL SELECT 'tariffs',            count(*) FROM tariffs
UNION ALL SELECT 'connector_tariffs',  count(*) FROM connector_tariffs
UNION ALL SELECT 'charging_sessions',  count(*) FROM charging_sessions
UNION ALL SELECT 'meter_values',       count(*) FROM meter_values
UNION ALL SELECT 'bookings',           count(*) FROM bookings
UNION ALL SELECT 'payments',           count(*) FROM payments
UNION ALL SELECT 'ocpp_messages',      count(*) FROM ocpp_messages
UNION ALL SELECT 'notifications',      count(*) FROM notifications
UNION ALL SELECT 'audit_logs',         count(*) FROM audit_logs;
