-- =============================================================================
--  Расширения схемы под личные кабинеты (ЛК Администратора и Партнёра)
--
--  Базовая схема (db/sql/01..03) соответствует ТЗ и не меняется. Здесь только
--  то, что требуется интерфейсом ЛК и чего в ERD не было:
--    * регион клиента, привязанные способы авторизации, права сотрудника;
--    * договор партнёра;
--    * режим работы станции и принимаемые способы оплаты;
--    * скидки тарифа (за время суток и за частоту сессий);
--    * представления «аварии станции» и «сводка станции».
--
--  Применять после 01..03 (идемпотентно):
--      psql -d ev_charging -f db/migrations/10_ui_extensions.sql
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Пользователи: регион, способы авторизации, права сотрудника партнёра
-- -----------------------------------------------------------------------------

ALTER TABLE users ADD COLUMN IF NOT EXISTS region varchar(120);

-- Привязанные способы входа: 'EMAIL', 'GOOGLE', 'APPLE', 'TELEGRAM'.
-- Требование ЛК: «удаление способов авторизации (если привязаны)».
ALTER TABLE users ADD COLUMN IF NOT EXISTS auth_methods text[] NOT NULL DEFAULT '{EMAIL}';

-- Права сотрудника партнёра: {"stations": true, "tariffs": false, ...}
ALTER TABLE users ADD COLUMN IF NOT EXISTS permissions jsonb NOT NULL DEFAULT '{}'::jsonb;

COMMENT ON COLUMN users.permissions IS 'Права сотрудника партнёра на разделы ЛК (jsonb: раздел -> bool)';

-- -----------------------------------------------------------------------------
-- 2. Договор партнёра
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS partner_contracts (
    id         bigserial   PRIMARY KEY,
    partner_id bigint      NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    number     varchar(64) NOT NULL,
    signed_at  date,
    valid_to   date,
    status     varchar(20) NOT NULL DEFAULT 'ACTIVE'
               CHECK (status IN ('DRAFT', 'ACTIVE', 'EXPIRED', 'TERMINATED')),
    file_ref   text,
    comment    text,
    created_at timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_partner_contracts_partner ON partner_contracts (partner_id);

COMMENT ON TABLE partner_contracts IS 'Договоры партнёров; file_ref — ссылка/путь к скану';

-- -----------------------------------------------------------------------------
-- 3. Станции: режим работы и способы оплаты
-- -----------------------------------------------------------------------------

ALTER TABLE stations ADD COLUMN IF NOT EXISTS operation_mode varchar(20) NOT NULL DEFAULT 'PUBLIC'
    CHECK (operation_mode IN ('PUBLIC', 'RESERVED', 'CLOSED'));

-- Способы оплаты, принимаемые на станции (подмножество payment_method).
ALTER TABLE stations ADD COLUMN IF NOT EXISTS payment_methods text[] NOT NULL DEFAULT '{CARD}';

COMMENT ON COLUMN stations.operation_mode IS 'PUBLIC — свободный доступ, RESERVED — только по брони, CLOSED — закрыта';

-- -----------------------------------------------------------------------------
-- 4. Тарифы: скидки за время суток и за частоту сессий
-- -----------------------------------------------------------------------------

ALTER TABLE tariffs ADD COLUMN IF NOT EXISTS discount_night_percent numeric(5,2) NOT NULL DEFAULT 0
    CHECK (discount_night_percent BETWEEN 0 AND 100);
ALTER TABLE tariffs ADD COLUMN IF NOT EXISTS discount_night_from time;
ALTER TABLE tariffs ADD COLUMN IF NOT EXISTS discount_night_to time;
ALTER TABLE tariffs ADD COLUMN IF NOT EXISTS discount_frequent_percent numeric(5,2) NOT NULL DEFAULT 0
    CHECK (discount_frequent_percent BETWEEN 0 AND 100);
ALTER TABLE tariffs ADD COLUMN IF NOT EXISTS discount_frequent_after integer NOT NULL DEFAULT 0
    CHECK (discount_frequent_after >= 0);

COMMENT ON COLUMN tariffs.discount_night_percent IS 'Скидка, % за зарядку в ночной интервал';
COMMENT ON COLUMN tariffs.discount_frequent_after IS 'Скидка за частоту применяется с этой по счёту сессии клиента в месяце';

-- -----------------------------------------------------------------------------
-- 5. Аварии станции (производное представление, не таблица)
-- -----------------------------------------------------------------------------

CREATE OR REPLACE VIEW v_station_alarms AS
SELECT s.id AS station_id,
       'NO_HEARTBEAT'::text AS code,
       'critical'::text     AS severity,
       'Нет heartbeat более 10 минут'::text AS detail,
       s.last_heartbeat_at  AS detected_at
  FROM stations s
 WHERE s.status = 'ONLINE'
   AND (s.last_heartbeat_at IS NULL OR s.last_heartbeat_at < now() - interval '10 minutes')

UNION ALL

SELECT s.id,
       'OFFLINE_WITH_SESSION'::text,
       'critical'::text,
       'Станция не в сети, но имеет активную сессию'::text,
       min(cs.start_time)
  FROM stations s
  JOIN charging_sessions cs ON cs.station_id = s.id AND cs.status = 'ACTIVE'
 WHERE s.status <> 'ONLINE'
 GROUP BY s.id

UNION ALL

SELECT s.id,
       'CONNECTOR_FAULT'::text,
       'warning'::text,
       'Неисправен коннектор №' || c.connector_number || ' (' || c.connector_type || ')'::text,
       NULL::timestamptz
  FROM stations s
  JOIN connectors c ON c.station_id = s.id AND c.status = 'FAULTED';

COMMENT ON VIEW v_station_alarms IS 'Аварийные ситуации по станциям: heartbeat, сессия на offline-станции, неисправный коннектор';

-- -----------------------------------------------------------------------------
-- 6. Сводка по станции для списков и карты
-- -----------------------------------------------------------------------------

-- DROP + CREATE, а не CREATE OR REPLACE: набор столбцов представления меняется
-- (добавлены payment_methods, created_at), а REPLACE это запрещает.
DROP VIEW IF EXISTS v_station_overview;

CREATE VIEW v_station_overview AS
SELECT s.id,
       s.ocpp_identity,
       s.name,
       s.address,
       s.latitude,
       s.longitude,
       s.status,
       s.operation_mode,
       s.payment_methods,
       s.partner_id,
       u.full_name AS partner_name,
       s.last_heartbeat_at,
       s.created_at,
       (SELECT count(*) FROM connectors c WHERE c.station_id = s.id) AS connectors_count,
       (SELECT count(*) FROM connectors c WHERE c.station_id = s.id AND c.status = 'CHARGING') AS charging_count,
       (SELECT count(*) FROM connectors c WHERE c.station_id = s.id AND c.status = 'FAULTED') AS faulted_count,
       (SELECT count(*) FROM v_station_alarms a WHERE a.station_id = s.id) AS alarms_count,
       (SELECT count(*) FROM charging_sessions cs WHERE cs.station_id = s.id AND cs.status = 'ACTIVE') AS active_sessions,
       COALESCE((SELECT sum(cs.total_cost) FROM charging_sessions cs
                  WHERE cs.station_id = s.id AND cs.payment_status = 'PAID'
                    AND cs.start_time > now() - interval '30 days'), 0) AS revenue_30d,
       COALESCE((SELECT sum(cs.total_energy_kwh) FROM charging_sessions cs
                  WHERE cs.station_id = s.id AND cs.start_time > now() - interval '30 days'), 0) AS energy_30d
  FROM stations s
  LEFT JOIN users u ON u.id = s.partner_id;

COMMENT ON VIEW v_station_overview IS 'Станция + счётчики коннекторов, аварий и показателей за 30 дней';

COMMIT;
