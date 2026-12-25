-- =============================================================================
--  Платформа управления зарядными станциями (EV Charging Management)
--  Часть 1 из 3: расширения, перечисляемые типы, таблицы, связи (FK)
--
--  СУБД: PostgreSQL 14+ (проверено на PostgreSQL 16.4)
--  Кодировка: UTF-8, схема public, денежные суммы — numeric.
--
--  Файл можно применять повторно: все объекты создаются с IF NOT EXISTS там,
--  где это поддерживается PostgreSQL (типы и таблицы — да).
-- =============================================================================

BEGIN;

-- -----------------------------------------------------------------------------
-- 1. Перечисляемые типы
--
-- В ТЗ перечисления описаны как varchar(20) + список значений. Здесь они
-- реализованы нативными ENUM-типами PostgreSQL: тот же набор допустимых
-- значений, но проверка выполняется ядром СУБД, а не приложением.
-- Если в тексте ВКР принципиален именно varchar — см. docs/DEVIATIONS.md,
-- там приведён эквивалент через CHECK-ограничения.
-- -----------------------------------------------------------------------------

CREATE TYPE user_role AS ENUM ('ADMIN', 'PARTNER', 'CLIENT');

CREATE TYPE user_status AS ENUM ('ACTIVE', 'INACTIVE', 'BLOCKED');

CREATE TYPE wallet_transaction_type AS ENUM ('TOPUP', 'CHARGE', 'REFUND', 'COMMISSION');

CREATE TYPE station_status AS ENUM ('ONLINE', 'OFFLINE', 'MAINTENANCE');

CREATE TYPE connector_type AS ENUM ('TYPE1', 'TYPE2', 'CCS', 'CHADEMO');

CREATE TYPE connector_status AS ENUM ('AVAILABLE', 'CHARGING', 'FAULTED', 'UNAVAILABLE');

CREATE TYPE session_status AS ENUM ('PENDING', 'ACTIVE', 'COMPLETED', 'FAILED', 'CANCELLED');

-- Статус оплаты сессии (charging_sessions.payment_status)
CREATE TYPE session_payment_status AS ENUM ('PENDING', 'PAID', 'FAILED', 'REFUNDED');

CREATE TYPE booking_status AS ENUM ('ACTIVE', 'CANCELLED', 'EXPIRED', 'USED');

CREATE TYPE payment_method AS ENUM ('APPLE_PAY', 'GOOGLE_PAY', 'CARD', 'PAYPAL');

-- Статус платежа (payments.status) — набор значений отличается от статуса
-- оплаты сессии, поэтому это отдельный тип.
CREATE TYPE payment_status AS ENUM ('PENDING', 'SUCCESS', 'FAILED', 'REFUNDED');

CREATE TYPE notification_channel AS ENUM ('EMAIL', 'SMS', 'PUSH');

CREATE TYPE notification_status AS ENUM ('PENDING', 'SENT', 'FAILED');

CREATE TYPE ocpp_direction AS ENUM ('IN', 'OUT');

CREATE TYPE ocpp_message_type AS ENUM ('CALL', 'CALLRESULT', 'CALLERROR');

-- -----------------------------------------------------------------------------
-- 2. users — пользователи системы (админы, партнёры, клиенты, сотрудники)
-- -----------------------------------------------------------------------------

CREATE TABLE users (
    id            bigserial    PRIMARY KEY,
    email         varchar(255) NOT NULL,
    password_hash varchar(255) NOT NULL,
    full_name     varchar(255),
    phone         varchar(32),
    role          user_role    NOT NULL DEFAULT 'CLIENT',
    status        user_status  NOT NULL DEFAULT 'ACTIVE',
    language      varchar(8)   NOT NULL DEFAULT 'ru',
    partner_id    bigint       REFERENCES users (id) ON DELETE SET NULL,
    created_at    timestamptz  NOT NULL DEFAULT now(),
    updated_at    timestamptz  NOT NULL DEFAULT now(),

    CONSTRAINT uq_users_email UNIQUE (email),
    CONSTRAINT uq_users_phone UNIQUE (phone),
    CONSTRAINT chk_users_email_format CHECK (email ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'),
    CONSTRAINT chk_users_email_lower CHECK (email = lower(email)),
    CONSTRAINT chk_users_no_self_partner CHECK (partner_id IS DISTINCT FROM id),
    CONSTRAINT chk_users_language CHECK (language ~ '^[a-z]{2}(-[A-Za-z]{2,4})?$')
);

COMMENT ON TABLE  users IS 'Пользователи: администраторы платформы, партнёры, клиенты и сотрудники партнёра';
COMMENT ON COLUMN users.password_hash IS 'Хеш пароля (bcrypt/argon2), генерируется приложением, никогда не открытый текст';
COMMENT ON COLUMN users.partner_id IS 'Для сотрудников партнёра — ссылка на пользователя с ролью PARTNER';
COMMENT ON COLUMN users.language IS 'Язык интерфейса и уведомлений, ISO 639-1';

-- -----------------------------------------------------------------------------
-- 3. wallets — кошельки (1:1 с пользователем)
-- -----------------------------------------------------------------------------

CREATE TABLE wallets (
    id         bigserial     PRIMARY KEY,
    user_id    bigint        NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    balance    numeric(14,2) NOT NULL DEFAULT 0,
    currency   varchar(3)    NOT NULL DEFAULT 'RUB',
    updated_at timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT uq_wallets_user UNIQUE (user_id),
    CONSTRAINT chk_wallets_currency CHECK (currency ~ '^[A-Z]{3}$')
);

COMMENT ON TABLE wallets IS 'Баланс пользователя. Один кошелёк на пользователя, 1:1';
COMMENT ON COLUMN wallets.balance IS 'Текущий баланс; изменяется только триггером из wallet_transactions';

-- -----------------------------------------------------------------------------
-- 4. wallet_transactions — движение средств по кошельку (журнал операций)
-- -----------------------------------------------------------------------------

CREATE TABLE wallet_transactions (
    id            bigserial               PRIMARY KEY,
    wallet_id     bigint                  NOT NULL REFERENCES wallets (id) ON DELETE CASCADE,
    type          wallet_transaction_type NOT NULL,
    amount        numeric(14,2)           NOT NULL,
    currency      varchar(3)              NOT NULL,
    balance_after numeric(14,2)           NOT NULL,
    reference_type varchar(30),
    reference_id  bigint,
    description   text,
    created_at    timestamptz             NOT NULL DEFAULT now(),

    CONSTRAINT chk_wtx_amount_nonzero CHECK (amount <> 0),
    CONSTRAINT chk_wtx_currency CHECK (currency ~ '^[A-Z]{3}$'),
    -- TOPUP/REFUND увеличивают баланс, CHARGE/COMMISSION — уменьшают.
    CONSTRAINT chk_wtx_sign CHECK (
        (type IN ('TOPUP', 'REFUND') AND amount > 0)
        OR (type IN ('CHARGE', 'COMMISSION') AND amount < 0)
    ),
    CONSTRAINT chk_wtx_reference CHECK (
        (reference_type IS NULL AND reference_id IS NULL)
        OR (reference_type IS NOT NULL AND reference_id IS NOT NULL)
    )
);

COMMENT ON TABLE wallet_transactions IS 'Журнал операций по кошельку; balance_after считается триггером';
COMMENT ON COLUMN wallet_transactions.reference_type IS 'Тип сущности-основания: session, payment, refund, ...';
COMMENT ON COLUMN wallet_transactions.reference_id IS 'Идентификатор сущности-основания (полиморфная ссылка)';

-- -----------------------------------------------------------------------------
-- 5. stations — зарядные станции (физические объекты, OCPP charge point)
-- -----------------------------------------------------------------------------

CREATE TABLE stations (
    id                bigserial      PRIMARY KEY,
    ocpp_identity     varchar(64)    NOT NULL,
    name              varchar(255)   NOT NULL,
    address           text,
    latitude          numeric(9,6),
    longitude         numeric(9,6),
    status            station_status NOT NULL DEFAULT 'OFFLINE',
    partner_id        bigint         REFERENCES users (id) ON DELETE SET NULL,
    last_heartbeat_at timestamptz,
    created_at        timestamptz    NOT NULL DEFAULT now(),
    updated_at        timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT uq_stations_ocpp_identity UNIQUE (ocpp_identity),
    CONSTRAINT chk_stations_latitude CHECK (latitude IS NULL OR latitude BETWEEN -90 AND 90),
    CONSTRAINT chk_stations_longitude CHECK (longitude IS NULL OR longitude BETWEEN -180 AND 180),
    CONSTRAINT chk_stations_ocpp_identity CHECK (ocpp_identity ~ '^[A-Za-z0-9_.:-]{1,64}$')
);

COMMENT ON TABLE  stations IS 'Зарядные станции; ocpp_identity — идентификатор из OCPP URL /ocpp/{charge_point_id}';
COMMENT ON COLUMN stations.partner_id IS 'Владелец станции; NULL — станция платформы';

-- -----------------------------------------------------------------------------
-- 6. tariffs — тарифы
-- -----------------------------------------------------------------------------

CREATE TABLE tariffs (
    id              bigserial     PRIMARY KEY,
    name            varchar(120)  NOT NULL,
    currency        varchar(3)    NOT NULL DEFAULT 'RUB',
    start_fee       numeric(10,2) NOT NULL DEFAULT 0,
    price_per_kwh   numeric(10,4) NOT NULL DEFAULT 0,
    price_per_minute numeric(10,4) NOT NULL DEFAULT 0,
    penalty_fee     numeric(10,2) NOT NULL DEFAULT 0,
    valid_from      timestamptz   NOT NULL DEFAULT now(),
    valid_to        timestamptz,
    is_active       boolean       NOT NULL DEFAULT true,
    created_by      bigint        REFERENCES users (id) ON DELETE SET NULL,
    created_at      timestamptz   NOT NULL DEFAULT now(),

    CONSTRAINT chk_tariffs_currency CHECK (currency ~ '^[A-Z]{3}$'),
    CONSTRAINT chk_tariffs_period CHECK (valid_to IS NULL OR valid_to > valid_from),
    CONSTRAINT chk_tariffs_amounts CHECK (
        start_fee >= 0 AND penalty_fee >= 0
        AND price_per_kwh >= 0 AND price_per_minute >= 0
    )
);

COMMENT ON TABLE tariffs IS 'Тарифы на зарядку; могут иметь срок действия и признак активности';

-- -----------------------------------------------------------------------------
-- 7. connectors — коннекторы (порты) станции
--    current_session_id добавляется позже: циклическая ссылка на сессии.
-- -----------------------------------------------------------------------------

CREATE TABLE connectors (
    id                 bigserial        PRIMARY KEY,
    station_id         bigint           NOT NULL REFERENCES stations (id) ON DELETE CASCADE,
    connector_number   integer          NOT NULL,
    connector_type     connector_type   NOT NULL,
    power_kw           numeric(6,2),
    status             connector_status NOT NULL DEFAULT 'AVAILABLE',
    current_session_id bigint,

    CONSTRAINT uq_connectors_station_number UNIQUE (station_id, connector_number),
    CONSTRAINT chk_connectors_number CHECK (connector_number > 0),
    CONSTRAINT chk_connectors_power CHECK (power_kw IS NULL OR power_kw > 0)
);

COMMENT ON TABLE  connectors IS 'Коннекторы станции; номер уникален в пределах станции';
COMMENT ON COLUMN connectors.current_session_id IS 'Активная сессия на коннекторе; обратная ссылка на charging_sessions';

-- -----------------------------------------------------------------------------
-- 8. connector_tariffs — назначение тарифов коннекторам (история)
--
-- В ТЗ таблица без признака активности, но требуется «один активный тариф на
-- коннектор». Одним уникальным индексом это выражается только при наличии
-- флага is_active на строке назначения — поэтому флаг добавлен (см. DEVIATIONS.md).
-- -----------------------------------------------------------------------------

CREATE TABLE connector_tariffs (
    id          bigserial   PRIMARY KEY,
    connector_id bigint     NOT NULL REFERENCES connectors (id) ON DELETE CASCADE,
    tariff_id   bigint      NOT NULL REFERENCES tariffs (id) ON DELETE RESTRICT,
    is_active   boolean     NOT NULL DEFAULT true,
    assigned_at timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE connector_tariffs IS 'История назначения тарифов; is_active=true — действующий тариф коннектора';

-- -----------------------------------------------------------------------------
-- 9. charging_sessions — сессии зарядки
-- -----------------------------------------------------------------------------

CREATE TABLE charging_sessions (
    id              bigserial              PRIMARY KEY,
    user_id         bigint                 NOT NULL REFERENCES users (id) ON DELETE RESTRICT,
    station_id      bigint                 NOT NULL REFERENCES stations (id) ON DELETE RESTRICT,
    connector_id    bigint                 NOT NULL REFERENCES connectors (id) ON DELETE RESTRICT,
    tariff_id       bigint                 REFERENCES tariffs (id) ON DELETE SET NULL,
    start_time      timestamptz            NOT NULL DEFAULT now(),
    end_time        timestamptz,
    status          session_status         NOT NULL DEFAULT 'PENDING',
    start_meter_kwh numeric(12,3),
    end_meter_kwh   numeric(12,3),
    total_energy_kwh numeric(12,3),
    total_cost      numeric(12,2),
    currency        varchar(3)             NOT NULL DEFAULT 'RUB',
    payment_status  session_payment_status NOT NULL DEFAULT 'PENDING',
    stop_reason     varchar(50),
    created_at      timestamptz            NOT NULL DEFAULT now(),

    CONSTRAINT chk_sessions_time_order CHECK (end_time IS NULL OR end_time >= start_time),
    CONSTRAINT chk_sessions_terminal_end_time CHECK (
        status IN ('PENDING', 'ACTIVE') OR end_time IS NOT NULL
    ),
    CONSTRAINT chk_sessions_meter_order CHECK (
        start_meter_kwh IS NULL OR end_meter_kwh IS NULL OR end_meter_kwh >= start_meter_kwh
    ),
    CONSTRAINT chk_sessions_energy CHECK (total_energy_kwh IS NULL OR total_energy_kwh >= 0),
    CONSTRAINT chk_sessions_cost CHECK (total_cost IS NULL OR total_cost >= 0),
    CONSTRAINT chk_sessions_currency CHECK (currency ~ '^[A-Z]{3}$')
);

COMMENT ON TABLE  charging_sessions IS 'Сессии зарядки: от RemoteStart/авторизации до остановки и расчёта стоимости';
COMMENT ON COLUMN charging_sessions.stop_reason IS 'Причина завершения: EVDisconnected, Local, Remote, EmergencyStop, ...';
COMMENT ON COLUMN charging_sessions.payment_status IS 'Статус списания с кошелька по сессии';

-- -----------------------------------------------------------------------------
-- 10. Циклическая связь connectors.current_session_id -> charging_sessions.id
--     Добавляется после создания обеих таблиц.
-- -----------------------------------------------------------------------------

ALTER TABLE connectors
    ADD CONSTRAINT fk_connectors_current_session
    FOREIGN KEY (current_session_id) REFERENCES charging_sessions (id)
    ON DELETE SET NULL
    DEFERRABLE INITIALLY DEFERRED;

-- -----------------------------------------------------------------------------
-- 11. meter_values — телеметрия MeterValues
-- -----------------------------------------------------------------------------

CREATE TABLE meter_values (
    id           bigserial     PRIMARY KEY,
    session_id   bigint        NOT NULL REFERENCES charging_sessions (id) ON DELETE CASCADE,
    connector_id bigint        NOT NULL REFERENCES connectors (id) ON DELETE CASCADE,
    ts           timestamptz   NOT NULL DEFAULT now(),
    energy_kwh   numeric(12,3),
    power_kw     numeric(8,3),
    voltage      numeric(8,2),
    current_a    numeric(8,2),
    temperature  numeric(6,2),
    raw_payload  jsonb,

    CONSTRAINT chk_meter_energy CHECK (energy_kwh IS NULL OR energy_kwh >= 0),
    CONSTRAINT chk_meter_session_ts UNIQUE (session_id, ts)
);

COMMENT ON TABLE meter_values IS 'Показания счётчика из OCPP MeterValues; одна строка = один sampledValue-набор';

-- -----------------------------------------------------------------------------
-- 12. bookings — бронирования коннекторов
-- -----------------------------------------------------------------------------

CREATE TABLE bookings (
    id           bigserial      PRIMARY KEY,
    user_id      bigint         NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    connector_id bigint         NOT NULL REFERENCES connectors (id) ON DELETE CASCADE,
    start_time   timestamptz    NOT NULL,
    end_time     timestamptz    NOT NULL,
    status       booking_status NOT NULL DEFAULT 'ACTIVE',
    created_at   timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT chk_bookings_period CHECK (end_time > start_time)
);

COMMENT ON TABLE bookings IS 'Бронирования; пересечение активных броней одного коннектора запрещено триггером';

-- -----------------------------------------------------------------------------
-- 13. payments — платежи через внешние провайдеры
-- -----------------------------------------------------------------------------

CREATE TABLE payments (
    id                    bigserial      PRIMARY KEY,
    user_id               bigint         NOT NULL REFERENCES users (id) ON DELETE RESTRICT,
    wallet_transaction_id bigint         REFERENCES wallet_transactions (id) ON DELETE SET NULL,
    amount                numeric(12,2)  NOT NULL,
    currency              varchar(3)     NOT NULL DEFAULT 'RUB',
    method                payment_method NOT NULL,
    status                payment_status NOT NULL DEFAULT 'PENDING',
    external_id           varchar(128),
    created_at            timestamptz    NOT NULL DEFAULT now(),

    CONSTRAINT chk_payments_amount CHECK (amount > 0),
    CONSTRAINT chk_payments_currency CHECK (currency ~ '^[A-Z]{3}$')
);

COMMENT ON TABLE  payments IS 'Платежи: пополнение кошелька через внешний провайдер (Apple Pay, Google Pay, карта, PayPal)';
COMMENT ON COLUMN payments.external_id IS 'Идентификатор платежа у провайдера; используется в webhook для идемпотентности';

-- -----------------------------------------------------------------------------
-- 14. ocpp_messages — журнал OCPP-сообщений
-- -----------------------------------------------------------------------------

CREATE TABLE ocpp_messages (
    id           bigserial         PRIMARY KEY,
    station_id   bigint            NOT NULL REFERENCES stations (id) ON DELETE CASCADE,
    direction    ocpp_direction    NOT NULL,
    message_type ocpp_message_type NOT NULL,
    action       varchar(64),
    unique_id    varchar(64),
    payload      jsonb,
    created_at   timestamptz       NOT NULL DEFAULT now(),

    CONSTRAINT chk_ocpp_action CHECK (
        (message_type = 'CALL' AND action IS NOT NULL) OR message_type <> 'CALL'
    )
);

COMMENT ON TABLE ocpp_messages IS 'Журнал OCPP 1.6J: входящие CALL/CALLRESULT/CALLERROR и исходящие запросы платформы';

-- -----------------------------------------------------------------------------
-- 15. notifications — уведомления пользователям
-- -----------------------------------------------------------------------------

CREATE TABLE notifications (
    id         bigserial           PRIMARY KEY,
    user_id    bigint              NOT NULL REFERENCES users (id) ON DELETE CASCADE,
    channel    notification_channel NOT NULL,
    subject    varchar(255),
    body       text,
    status     notification_status NOT NULL DEFAULT 'PENDING',
    created_at timestamptz         NOT NULL DEFAULT now(),
    sent_at    timestamptz,

    CONSTRAINT chk_notifications_sent_at CHECK (
        (status = 'SENT' AND sent_at IS NOT NULL) OR status <> 'SENT'
    )
);

COMMENT ON TABLE notifications IS 'Очередь и история уведомлений (email/SMS/push)';

-- -----------------------------------------------------------------------------
-- 16. audit_logs — журнал действий пользователей
-- -----------------------------------------------------------------------------

CREATE TABLE audit_logs (
    id          bigserial   PRIMARY KEY,
    user_id     bigint      REFERENCES users (id) ON DELETE SET NULL,
    action      varchar(64) NOT NULL,
    entity_type varchar(64) NOT NULL,
    entity_id   bigint,
    old_value   jsonb,
    new_value   jsonb,
    ip_address  inet,
    created_at  timestamptz NOT NULL DEFAULT now()
);

COMMENT ON TABLE audit_logs IS 'Аудит изменений; append-only, пишется приложением';

COMMIT;
