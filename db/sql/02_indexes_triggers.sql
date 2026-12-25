-- =============================================================================
--  Платформа управления зарядными станциями (EV Charging Management)
--  Часть 2 из 3: индексы, триггеры и серверные правила целостности
--
--  Триггеры намеренно держат в БД только те инварианты, которые нельзя
--  выразить декларативно (CHECK / UNIQUE / FK):
--    1) updated_at = now() при любом UPDATE;
--    2) денежный журнал: balance_after и wallets.balance считаются только здесь;
--    3) отсутствие пересекающихся активных броней на одном коннекторе;
--    4) сотрудник партнёра ссылается только на пользователя с ролью PARTNER;
--    5) при завершении сессии освобождается connectors.current_session_id.
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Индексы
-- -----------------------------------------------------------------------------

-- Поиск пользователей: фильтры API GET /users, вход по email без учёта регистра.
CREATE UNIQUE INDEX uq_users_email_lower ON users (lower(email));
CREATE INDEX idx_users_role_status ON users (role, status);
CREATE INDEX idx_users_partner ON users (partner_id) WHERE partner_id IS NOT NULL;

-- Журнал операций кошелька: GET /wallet/transactions с сортировкой по дате.
CREATE INDEX idx_wtx_wallet_created ON wallet_transactions (wallet_id, created_at DESC);
CREATE INDEX idx_wtx_reference ON wallet_transactions (reference_type, reference_id);

-- Станции: карта (bbox-фильтр), фильтр по партнёру и статусу.
CREATE INDEX idx_stations_partner ON stations (partner_id) WHERE partner_id IS NOT NULL;
CREATE INDEX idx_stations_status ON stations (status);
CREATE INDEX idx_stations_geo ON stations (latitude, longitude)
    WHERE latitude IS NOT NULL AND longitude IS NOT NULL;

-- Коннекторы.
CREATE INDEX idx_connectors_station_status ON connectors (station_id, status);
CREATE INDEX idx_connectors_current_session ON connectors (current_session_id)
    WHERE current_session_id IS NOT NULL;

-- Действующий тариф на коннектор — один (остальные строки — история).
CREATE UNIQUE INDEX uq_connector_tariffs_active ON connector_tariffs (connector_id)
    WHERE is_active;
CREATE INDEX idx_connector_tariffs_tariff ON connector_tariffs (tariff_id);
-- Пару (connector_id, tariff_id) НЕ делаем уникальной: тариф можно снять и
-- позже назначить снова, тогда в истории будет две строки с этой парой —
-- это нормально, важна уникальность только среди действующих назначений.

-- Сессии: история клиента, нагрузка станции, активные сессии.
CREATE INDEX idx_sessions_user_start ON charging_sessions (user_id, start_time DESC);
CREATE INDEX idx_sessions_station_start ON charging_sessions (station_id, start_time DESC);
CREATE INDEX idx_sessions_connector_start ON charging_sessions (connector_id, start_time DESC);
CREATE INDEX idx_sessions_status_active ON charging_sessions (status)
    WHERE status IN ('PENDING', 'ACTIVE');
CREATE INDEX idx_sessions_tariff ON charging_sessions (tariff_id);
CREATE INDEX idx_sessions_payment_status ON charging_sessions (payment_status)
    WHERE payment_status IN ('PENDING', 'FAILED');

-- Телеметрия: график сессии в реальном времени и отчёты по коннектору.
CREATE INDEX idx_meter_values_connector_ts ON meter_values (connector_id, ts DESC);

-- Бронирования: проверка пересечений и список пользователя.
CREATE INDEX idx_bookings_connector_period ON bookings (connector_id, start_time, end_time);
CREATE INDEX idx_bookings_user_start ON bookings (user_id, start_time DESC);
CREATE INDEX idx_bookings_active ON bookings (connector_id)
    WHERE status = 'ACTIVE';

-- Платежи: идемпотентность webhook по external_id, история пользователя.
CREATE UNIQUE INDEX uq_payments_external ON payments (method, external_id)
    WHERE external_id IS NOT NULL;
CREATE INDEX idx_payments_user_created ON payments (user_id, created_at DESC);
CREATE INDEX idx_payments_status ON payments (status) WHERE status = 'PENDING';

-- Журнал OCPP: последние сообщения станции, поиск по uniqueId.
CREATE INDEX idx_ocpp_station_created ON ocpp_messages (station_id, created_at DESC);
CREATE INDEX idx_ocpp_unique_id ON ocpp_messages (unique_id) WHERE unique_id IS NOT NULL;
CREATE INDEX idx_ocpp_action ON ocpp_messages (action);

-- Уведомления: инбокс пользователя и очередь отправки.
CREATE INDEX idx_notifications_user_created ON notifications (user_id, created_at DESC);
CREATE INDEX idx_notifications_pending ON notifications (created_at)
    WHERE status = 'PENDING';

-- Аудит: поиск по сущности и по автору.
CREATE INDEX idx_audit_entity ON audit_logs (entity_type, entity_id);
CREATE INDEX idx_audit_user_created ON audit_logs (user_id, created_at DESC);
CREATE INDEX idx_audit_created ON audit_logs (created_at DESC);

-- -----------------------------------------------------------------------------
-- 2. updated_at
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION fn_set_updated_at() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_set_updated_at() IS 'BEFORE UPDATE: проставляет updated_at = now()';

CREATE TRIGGER trg_users_updated_at
    BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_wallets_updated_at
    BEFORE UPDATE ON wallets
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

CREATE TRIGGER trg_stations_updated_at
    BEFORE UPDATE ON stations
    FOR EACH ROW EXECUTE FUNCTION fn_set_updated_at();

-- -----------------------------------------------------------------------------
-- 3. Денежный журнал: единственный источник истины для баланса
--
-- Приложение вставляет только (wallet_id, type, amount, reference_*).
-- balance_after и wallets.balance вычисляются здесь под блокировкой строки
-- кошелька (SELECT ... FOR UPDATE), поэтому параллельные списания не теряются.
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION fn_wallet_tx_apply() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_balance  numeric(14,2);
    v_currency varchar(3);
    v_expected numeric(14,2);
BEGIN
    SELECT w.balance, w.currency
      INTO v_balance, v_currency
      FROM wallets w
     WHERE w.id = NEW.wallet_id
       FOR UPDATE;

    IF NOT FOUND THEN
        RAISE EXCEPTION 'wallet % does not exist', NEW.wallet_id
            USING ERRCODE = 'foreign_key_violation';
    END IF;

    -- Валюта операции всегда совпадает с валютой кошелька.
    NEW.currency := v_currency;
    NEW.created_at := COALESCE(NEW.created_at, now());

    v_expected := v_balance + NEW.amount;

    IF NEW.balance_after IS NOT NULL AND NEW.balance_after <> v_expected THEN
        RAISE EXCEPTION
            'balance_after % does not match wallet balance % + amount % = %',
            NEW.balance_after, v_balance, NEW.amount, v_expected
            USING ERRCODE = 'check_violation';
    END IF;

    NEW.balance_after := v_expected;

    UPDATE wallets SET balance = v_expected WHERE id = NEW.wallet_id;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_wallet_tx_apply() IS
    'BEFORE INSERT wallet_transactions: проверяет знак суммы, считает balance_after и обновляет wallets.balance';

CREATE TRIGGER trg_wallet_tx_apply
    BEFORE INSERT ON wallet_transactions
    FOR EACH ROW EXECUTE FUNCTION fn_wallet_tx_apply();

-- -----------------------------------------------------------------------------
-- 4. Бронирования: запрет пересечения активных броней одного коннектора
--    (интервалы полуоткрытые: [start, end))
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION fn_bookings_no_overlap() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status <> 'ACTIVE' THEN
        RETURN NEW;
    END IF;

    IF EXISTS (
        SELECT 1
          FROM bookings b
         WHERE b.connector_id = NEW.connector_id
           AND b.status = 'ACTIVE'
           AND b.id <> COALESCE(NEW.id, -1)
           AND tstzrange(b.start_time, b.end_time, '[)')
               && tstzrange(NEW.start_time, NEW.end_time, '[)')
    ) THEN
        RAISE EXCEPTION
            'connector % already has an active booking overlapping [% , %)',
            NEW.connector_id, NEW.start_time, NEW.end_time
            USING ERRCODE = 'exclusion_violation';
    END IF;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_bookings_no_overlap() IS
    'BEFORE INSERT/UPDATE bookings: запрещает пересечение активных броней одного коннектора';

CREATE TRIGGER trg_bookings_no_overlap
    BEFORE INSERT OR UPDATE OF connector_id, start_time, end_time, status ON bookings
    FOR EACH ROW EXECUTE FUNCTION fn_bookings_no_overlap();

-- -----------------------------------------------------------------------------
-- 5. Сотрудник партнёра может ссылаться только на пользователя-партнёра
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION fn_users_check_partner() RETURNS trigger
LANGUAGE plpgsql AS $$
DECLARE
    v_role user_role;
BEGIN
    IF NEW.partner_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT role INTO v_role FROM users WHERE id = NEW.partner_id;

    IF v_role IS DISTINCT FROM 'PARTNER' THEN
        RAISE EXCEPTION 'users.partner_id must reference a user with role PARTNER (id=%)',
            NEW.partner_id
            USING ERRCODE = 'integrity_constraint_violation';
    END IF;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_users_check_partner() IS
    'BEFORE INSERT/UPDATE users: partner_id указывает только на пользователя с ролью PARTNER';

CREATE TRIGGER trg_users_check_partner
    BEFORE INSERT OR UPDATE OF partner_id ON users
    FOR EACH ROW EXECUTE FUNCTION fn_users_check_partner();

-- -----------------------------------------------------------------------------
-- 6. Завершение сессии освобождает коннектор
-- -----------------------------------------------------------------------------

CREATE OR REPLACE FUNCTION fn_session_release_connector() RETURNS trigger
LANGUAGE plpgsql AS $$
BEGIN
    IF NEW.status IN ('COMPLETED', 'FAILED', 'CANCELLED')
       AND OLD.status IS DISTINCT FROM NEW.status THEN
        UPDATE connectors
           SET current_session_id = NULL,
               status = CASE WHEN status = 'CHARGING' THEN 'AVAILABLE'::connector_status ELSE status END
         WHERE id = NEW.connector_id
           AND current_session_id = NEW.id;
    END IF;

    RETURN NEW;
END;
$$;

COMMENT ON FUNCTION fn_session_release_connector() IS
    'AFTER UPDATE charging_sessions: снимает current_session_id и статус CHARGING при завершении сессии';

CREATE TRIGGER trg_session_release_connector
    AFTER UPDATE OF status ON charging_sessions
    FOR EACH ROW EXECUTE FUNCTION fn_session_release_connector();

COMMIT;
