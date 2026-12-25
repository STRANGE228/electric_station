-- =============================================================================
--  Платформа управления зарядными станциями (EV Charging Management)
--  Часть 3 из 3: представления (read model)
--
--  Представления закрывают блок отчётов и «горячие» выборки API, чтобы
--  приложение не собирало одни и те же JOIN'ы в каждом эндпоинте:
--    GET /connectors/{id}/tariff      -> v_connector_current_tariff
--    GET /sessions/active             -> v_active_sessions
--    GET /sessions/{id}               -> v_session_details
--    GET /reports/energy              -> v_energy_daily
--    GET /reports/revenue             -> v_revenue_daily
--    GET /reports/summary             -> v_station_kpi
--    GET /wallet                      -> v_wallet_overview
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Действующий тариф каждого коннектора
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_connector_current_tariff AS
SELECT c.id                 AS connector_id,
       c.station_id,
       s.name               AS station_name,
       c.connector_number,
       c.connector_type,
       c.status             AS connector_status,
       t.id                 AS tariff_id,
       t.name               AS tariff_name,
       t.currency,
       t.start_fee,
       t.price_per_kwh,
       t.price_per_minute,
       t.penalty_fee,
       ct.assigned_at
  FROM connectors c
  JOIN stations s        ON s.id = c.station_id
  LEFT JOIN connector_tariffs ct ON ct.connector_id = c.id AND ct.is_active
  LEFT JOIN tariffs t    ON t.id = ct.tariff_id;

COMMENT ON VIEW v_connector_current_tariff IS 'Коннектор + его действующий тариф (LEFT JOIN: тариф может быть не назначен)';

-- -----------------------------------------------------------------------------
-- 2. Детализация сессии
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_session_details AS
SELECT cs.id,
       cs.user_id,
       u.email            AS user_email,
       u.full_name        AS user_name,
       cs.station_id,
       st.name            AS station_name,
       st.partner_id      AS partner_id,
       cs.connector_id,
       c.connector_number,
       c.connector_type,
       cs.tariff_id,
       t.name             AS tariff_name,
       cs.status,
       cs.payment_status,
       cs.start_time,
       cs.end_time,
       CASE WHEN cs.end_time IS NOT NULL
            THEN round(EXTRACT(EPOCH FROM (cs.end_time - cs.start_time)) / 60.0, 1)
       END                AS duration_minutes,
       cs.start_meter_kwh,
       cs.end_meter_kwh,
       cs.total_energy_kwh,
       cs.total_cost,
       cs.currency,
       cs.stop_reason,
       CASE WHEN cs.total_energy_kwh > 0 AND cs.total_cost IS NOT NULL
            THEN round(cs.total_cost / cs.total_energy_kwh, 2)
       END                AS effective_price_per_kwh
  FROM charging_sessions cs
  JOIN users u      ON u.id = cs.user_id
  JOIN stations st  ON st.id = cs.station_id
  JOIN connectors c ON c.id = cs.connector_id
  LEFT JOIN tariffs t ON t.id = cs.tariff_id;

COMMENT ON VIEW v_session_details IS 'Сессия со справочными полями, длительностью и фактической ценой кВт·ч';

-- -----------------------------------------------------------------------------
-- 3. Активные сессии с последней телеметрией
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_active_sessions AS
SELECT d.id,
       d.user_id,
       d.user_email,
       d.station_id,
       d.station_name,
       d.connector_id,
       d.connector_number,
       d.tariff_id,
       d.start_time,
       round(EXTRACT(EPOCH FROM (now() - d.start_time)) / 60.0, 1) AS elapsed_minutes,
       mv.energy_kwh      AS last_energy_kwh,
       mv.power_kw        AS last_power_kw,
       mv.temperature     AS last_temperature,
       mv.ts              AS last_meter_ts
  FROM v_session_details d
  LEFT JOIN LATERAL (
        SELECT m.energy_kwh, m.power_kw, m.temperature, m.ts
          FROM meter_values m
         WHERE m.session_id = d.id
         ORDER BY m.ts DESC
         LIMIT 1
  ) mv ON true
 WHERE d.status = 'ACTIVE';

COMMENT ON VIEW v_active_sessions IS 'Сессии в статусе ACTIVE + последнее показание счётчика';

-- -----------------------------------------------------------------------------
-- 4. Потребление по дням (POST /reports/energy)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_energy_daily AS
SELECT date_trunc('day', cs.start_time)::date AS day,
       cs.station_id,
       st.name          AS station_name,
       st.partner_id,
       count(*)                                AS sessions_count,
       count(*) FILTER (WHERE cs.status = 'COMPLETED') AS completed_sessions,
       COALESCE(sum(cs.total_energy_kwh), 0)   AS energy_kwh,
       COALESCE(sum(cs.total_cost), 0)         AS revenue
  FROM charging_sessions cs
  JOIN stations st ON st.id = cs.station_id
 WHERE cs.status IN ('COMPLETED', 'ACTIVE')
 GROUP BY 1, 2, 3, 4;

COMMENT ON VIEW v_energy_daily IS 'Потребление и выручка по станциям в разрезе суток';

-- -----------------------------------------------------------------------------
-- 5. Выручка по партнёрам (GET /reports/revenue)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_revenue_daily AS
SELECT date_trunc('day', cs.end_time)::date AS day,
       st.partner_id,
       COALESCE(p.full_name, p.email, 'Платформа') AS partner_name,
       count(*)                                AS paid_sessions,
       COALESCE(sum(cs.total_cost), 0)         AS revenue,
       round(COALESCE(avg(cs.total_cost), 0), 2) AS avg_session_cost
  FROM charging_sessions cs
  JOIN stations st ON st.id = cs.station_id
  LEFT JOIN users p ON p.id = st.partner_id
 WHERE cs.status = 'COMPLETED'
   AND cs.payment_status = 'PAID'
   AND cs.end_time IS NOT NULL
 GROUP BY 1, 2, 3;

COMMENT ON VIEW v_revenue_daily IS 'Оплаченная выручка по дням и партнёрам';

-- -----------------------------------------------------------------------------
-- 6. Сводные KPI по станции (GET /reports/summary)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_station_kpi AS
SELECT st.id                AS station_id,
       st.name              AS station_name,
       st.status            AS station_status,
       st.partner_id,
       (SELECT count(*) FROM connectors c WHERE c.station_id = st.id) AS connectors_count,
       count(cs.id)                                                  AS sessions_total,
       count(cs.id) FILTER (WHERE cs.status = 'COMPLETED')            AS sessions_completed,
       count(cs.id) FILTER (WHERE cs.status = 'FAILED')               AS sessions_failed,
       COALESCE(sum(cs.total_energy_kwh), 0)                          AS energy_kwh_total,
       COALESCE(sum(cs.total_cost) FILTER (WHERE cs.payment_status = 'PAID'), 0) AS revenue_total,
       round(COALESCE(avg(EXTRACT(EPOCH FROM (cs.end_time - cs.start_time)) / 60.0)
                      FILTER (WHERE cs.end_time IS NOT NULL), 0), 1) AS avg_duration_minutes
  FROM stations st
  LEFT JOIN charging_sessions cs ON cs.station_id = st.id
 GROUP BY st.id, st.name, st.status, st.partner_id;

COMMENT ON VIEW v_station_kpi IS 'Сводные показатели станции: сессии, энергия, выручка, средняя длительность';

-- -----------------------------------------------------------------------------
-- 7. Кошелёк пользователя (GET /wallet)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_wallet_overview AS
SELECT w.id            AS wallet_id,
       w.user_id,
       u.email,
       u.full_name,
       w.balance,
       w.currency,
       w.updated_at,
       count(t.id)                                              AS transactions_count,
       COALESCE(sum(t.amount) FILTER (WHERE t.type = 'TOPUP'), 0) AS total_topup,
       COALESCE(-sum(t.amount) FILTER (WHERE t.type = 'CHARGE'), 0) AS total_spent,
       max(t.created_at)                                        AS last_transaction_at
  FROM wallets w
  JOIN users u ON u.id = w.user_id
  LEFT JOIN wallet_transactions t ON t.wallet_id = w.id
 GROUP BY w.id, w.user_id, u.email, u.full_name, w.balance, w.currency, w.updated_at;

COMMENT ON VIEW v_wallet_overview IS 'Баланс кошелька и агрегаты по операциям';

COMMIT;
