--
-- PostgreSQL database dump
--

-- Dumped from database version 16.4
-- Dumped by pg_dump version 16.4

SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;

--
-- Name: booking_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.booking_status AS ENUM (
    'ACTIVE',
    'CANCELLED',
    'EXPIRED',
    'USED'
);


--
-- Name: connector_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.connector_status AS ENUM (
    'AVAILABLE',
    'CHARGING',
    'FAULTED',
    'UNAVAILABLE'
);


--
-- Name: connector_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.connector_type AS ENUM (
    'TYPE1',
    'TYPE2',
    'CCS',
    'CHADEMO'
);


--
-- Name: notification_channel; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.notification_channel AS ENUM (
    'EMAIL',
    'SMS',
    'PUSH'
);


--
-- Name: notification_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.notification_status AS ENUM (
    'PENDING',
    'SENT',
    'FAILED'
);


--
-- Name: ocpp_direction; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.ocpp_direction AS ENUM (
    'IN',
    'OUT'
);


--
-- Name: ocpp_message_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.ocpp_message_type AS ENUM (
    'CALL',
    'CALLRESULT',
    'CALLERROR'
);


--
-- Name: payment_method; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.payment_method AS ENUM (
    'APPLE_PAY',
    'GOOGLE_PAY',
    'CARD',
    'PAYPAL'
);


--
-- Name: payment_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.payment_status AS ENUM (
    'PENDING',
    'SUCCESS',
    'FAILED',
    'REFUNDED'
);


--
-- Name: session_payment_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.session_payment_status AS ENUM (
    'PENDING',
    'PAID',
    'FAILED',
    'REFUNDED'
);


--
-- Name: session_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.session_status AS ENUM (
    'PENDING',
    'ACTIVE',
    'COMPLETED',
    'FAILED',
    'CANCELLED'
);


--
-- Name: station_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.station_status AS ENUM (
    'ONLINE',
    'OFFLINE',
    'MAINTENANCE'
);


--
-- Name: user_role; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.user_role AS ENUM (
    'ADMIN',
    'PARTNER',
    'CLIENT'
);


--
-- Name: user_status; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.user_status AS ENUM (
    'ACTIVE',
    'INACTIVE',
    'BLOCKED'
);


--
-- Name: wallet_transaction_type; Type: TYPE; Schema: public; Owner: -
--

CREATE TYPE public.wallet_transaction_type AS ENUM (
    'TOPUP',
    'CHARGE',
    'REFUND',
    'COMMISSION'
);


--
-- Name: fn_bookings_no_overlap(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_bookings_no_overlap() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: FUNCTION fn_bookings_no_overlap(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fn_bookings_no_overlap() IS 'BEFORE INSERT/UPDATE bookings: запрещает пересечение активных броней одного коннектора';


--
-- Name: fn_session_release_connector(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_session_release_connector() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: FUNCTION fn_session_release_connector(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fn_session_release_connector() IS 'AFTER UPDATE charging_sessions: снимает current_session_id и статус CHARGING при завершении сессии';


--
-- Name: fn_set_updated_at(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_set_updated_at() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
BEGIN
    NEW.updated_at := now();
    RETURN NEW;
END;
$$;


--
-- Name: FUNCTION fn_set_updated_at(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fn_set_updated_at() IS 'BEFORE UPDATE: проставляет updated_at = now()';


--
-- Name: fn_users_check_partner(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_users_check_partner() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: FUNCTION fn_users_check_partner(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fn_users_check_partner() IS 'BEFORE INSERT/UPDATE users: partner_id указывает только на пользователя с ролью PARTNER';


--
-- Name: fn_wallet_tx_apply(); Type: FUNCTION; Schema: public; Owner: -
--

CREATE FUNCTION public.fn_wallet_tx_apply() RETURNS trigger
    LANGUAGE plpgsql
    AS $$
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


--
-- Name: FUNCTION fn_wallet_tx_apply(); Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON FUNCTION public.fn_wallet_tx_apply() IS 'BEFORE INSERT wallet_transactions: проверяет знак суммы, считает balance_after и обновляет wallets.balance';


SET default_tablespace = '';

SET default_table_access_method = heap;

--
-- Name: audit_logs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.audit_logs (
    id bigint NOT NULL,
    user_id bigint,
    action character varying(64) NOT NULL,
    entity_type character varying(64) NOT NULL,
    entity_id bigint,
    old_value jsonb,
    new_value jsonb,
    ip_address inet,
    created_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE audit_logs; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.audit_logs IS 'Аудит изменений; append-only, пишется приложением';


--
-- Name: audit_logs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.audit_logs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: audit_logs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.audit_logs_id_seq OWNED BY public.audit_logs.id;


--
-- Name: bookings; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.bookings (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    connector_id bigint NOT NULL,
    start_time timestamp with time zone NOT NULL,
    end_time timestamp with time zone NOT NULL,
    status public.booking_status DEFAULT 'ACTIVE'::public.booking_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_bookings_period CHECK ((end_time > start_time))
);


--
-- Name: TABLE bookings; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.bookings IS 'Бронирования; пересечение активных броней одного коннектора запрещено триггером';


--
-- Name: bookings_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.bookings_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: bookings_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.bookings_id_seq OWNED BY public.bookings.id;


--
-- Name: charging_sessions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.charging_sessions (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    station_id bigint NOT NULL,
    connector_id bigint NOT NULL,
    tariff_id bigint,
    start_time timestamp with time zone DEFAULT now() NOT NULL,
    end_time timestamp with time zone,
    status public.session_status DEFAULT 'PENDING'::public.session_status NOT NULL,
    start_meter_kwh numeric(12,3),
    end_meter_kwh numeric(12,3),
    total_energy_kwh numeric(12,3),
    total_cost numeric(12,2),
    currency character varying(3) DEFAULT 'RUB'::character varying NOT NULL,
    payment_status public.session_payment_status DEFAULT 'PENDING'::public.session_payment_status NOT NULL,
    stop_reason character varying(50),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_sessions_cost CHECK (((total_cost IS NULL) OR (total_cost >= (0)::numeric))),
    CONSTRAINT chk_sessions_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT chk_sessions_energy CHECK (((total_energy_kwh IS NULL) OR (total_energy_kwh >= (0)::numeric))),
    CONSTRAINT chk_sessions_meter_order CHECK (((start_meter_kwh IS NULL) OR (end_meter_kwh IS NULL) OR (end_meter_kwh >= start_meter_kwh))),
    CONSTRAINT chk_sessions_terminal_end_time CHECK (((status = ANY (ARRAY['PENDING'::public.session_status, 'ACTIVE'::public.session_status])) OR (end_time IS NOT NULL))),
    CONSTRAINT chk_sessions_time_order CHECK (((end_time IS NULL) OR (end_time >= start_time)))
);


--
-- Name: TABLE charging_sessions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.charging_sessions IS 'Сессии зарядки: от RemoteStart/авторизации до остановки и расчёта стоимости';


--
-- Name: COLUMN charging_sessions.payment_status; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.charging_sessions.payment_status IS 'Статус списания с кошелька по сессии';


--
-- Name: COLUMN charging_sessions.stop_reason; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.charging_sessions.stop_reason IS 'Причина завершения: EVDisconnected, Local, Remote, EmergencyStop, ...';


--
-- Name: charging_sessions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.charging_sessions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: charging_sessions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.charging_sessions_id_seq OWNED BY public.charging_sessions.id;


--
-- Name: connector_tariffs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.connector_tariffs (
    id bigint NOT NULL,
    connector_id bigint NOT NULL,
    tariff_id bigint NOT NULL,
    is_active boolean DEFAULT true NOT NULL,
    assigned_at timestamp with time zone DEFAULT now() NOT NULL
);


--
-- Name: TABLE connector_tariffs; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.connector_tariffs IS 'История назначения тарифов; is_active=true — действующий тариф коннектора';


--
-- Name: connector_tariffs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.connector_tariffs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: connector_tariffs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.connector_tariffs_id_seq OWNED BY public.connector_tariffs.id;


--
-- Name: connectors; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.connectors (
    id bigint NOT NULL,
    station_id bigint NOT NULL,
    connector_number integer NOT NULL,
    connector_type public.connector_type NOT NULL,
    power_kw numeric(6,2),
    status public.connector_status DEFAULT 'AVAILABLE'::public.connector_status NOT NULL,
    current_session_id bigint,
    CONSTRAINT chk_connectors_number CHECK ((connector_number > 0)),
    CONSTRAINT chk_connectors_power CHECK (((power_kw IS NULL) OR (power_kw > (0)::numeric)))
);


--
-- Name: TABLE connectors; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.connectors IS 'Коннекторы станции; номер уникален в пределах станции';


--
-- Name: COLUMN connectors.current_session_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.connectors.current_session_id IS 'Активная сессия на коннекторе; обратная ссылка на charging_sessions';


--
-- Name: connectors_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.connectors_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: connectors_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.connectors_id_seq OWNED BY public.connectors.id;


--
-- Name: meter_values; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.meter_values (
    id bigint NOT NULL,
    session_id bigint NOT NULL,
    connector_id bigint NOT NULL,
    ts timestamp with time zone DEFAULT now() NOT NULL,
    energy_kwh numeric(12,3),
    power_kw numeric(8,3),
    voltage numeric(8,2),
    current_a numeric(8,2),
    temperature numeric(6,2),
    raw_payload jsonb,
    CONSTRAINT chk_meter_energy CHECK (((energy_kwh IS NULL) OR (energy_kwh >= (0)::numeric)))
);


--
-- Name: TABLE meter_values; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.meter_values IS 'Показания счётчика из OCPP MeterValues; одна строка = один sampledValue-набор';


--
-- Name: meter_values_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.meter_values_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: meter_values_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.meter_values_id_seq OWNED BY public.meter_values.id;


--
-- Name: notifications; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.notifications (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    channel public.notification_channel NOT NULL,
    subject character varying(255),
    body text,
    status public.notification_status DEFAULT 'PENDING'::public.notification_status NOT NULL,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    sent_at timestamp with time zone,
    CONSTRAINT chk_notifications_sent_at CHECK ((((status = 'SENT'::public.notification_status) AND (sent_at IS NOT NULL)) OR (status <> 'SENT'::public.notification_status)))
);


--
-- Name: TABLE notifications; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.notifications IS 'Очередь и история уведомлений (email/SMS/push)';


--
-- Name: notifications_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.notifications_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: notifications_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.notifications_id_seq OWNED BY public.notifications.id;


--
-- Name: ocpp_messages; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.ocpp_messages (
    id bigint NOT NULL,
    station_id bigint NOT NULL,
    direction public.ocpp_direction NOT NULL,
    message_type public.ocpp_message_type NOT NULL,
    action character varying(64),
    unique_id character varying(64),
    payload jsonb,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_ocpp_action CHECK ((((message_type = 'CALL'::public.ocpp_message_type) AND (action IS NOT NULL)) OR (message_type <> 'CALL'::public.ocpp_message_type)))
);


--
-- Name: TABLE ocpp_messages; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.ocpp_messages IS 'Журнал OCPP 1.6J: входящие CALL/CALLRESULT/CALLERROR и исходящие запросы платформы';


--
-- Name: ocpp_messages_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.ocpp_messages_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: ocpp_messages_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.ocpp_messages_id_seq OWNED BY public.ocpp_messages.id;


--
-- Name: partner_contracts; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.partner_contracts (
    id bigint NOT NULL,
    partner_id bigint NOT NULL,
    number character varying(64) NOT NULL,
    signed_at date,
    valid_to date,
    status character varying(20) DEFAULT 'ACTIVE'::character varying NOT NULL,
    file_ref text,
    comment text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT partner_contracts_status_check CHECK (((status)::text = ANY ((ARRAY['DRAFT'::character varying, 'ACTIVE'::character varying, 'EXPIRED'::character varying, 'TERMINATED'::character varying])::text[])))
);


--
-- Name: TABLE partner_contracts; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.partner_contracts IS 'Договоры партнёров; file_ref — ссылка/путь к скану';


--
-- Name: partner_contracts_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.partner_contracts_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: partner_contracts_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.partner_contracts_id_seq OWNED BY public.partner_contracts.id;


--
-- Name: payments; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.payments (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    wallet_transaction_id bigint,
    amount numeric(12,2) NOT NULL,
    currency character varying(3) DEFAULT 'RUB'::character varying NOT NULL,
    method public.payment_method NOT NULL,
    status public.payment_status DEFAULT 'PENDING'::public.payment_status NOT NULL,
    external_id character varying(128),
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_payments_amount CHECK ((amount > (0)::numeric)),
    CONSTRAINT chk_payments_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text))
);


--
-- Name: TABLE payments; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.payments IS 'Платежи: пополнение кошелька через внешний провайдер (Apple Pay, Google Pay, карта, PayPal)';


--
-- Name: COLUMN payments.external_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.payments.external_id IS 'Идентификатор платежа у провайдера; используется в webhook для идемпотентности';


--
-- Name: payments_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.payments_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: payments_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.payments_id_seq OWNED BY public.payments.id;


--
-- Name: stations; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.stations (
    id bigint NOT NULL,
    ocpp_identity character varying(64) NOT NULL,
    name character varying(255) NOT NULL,
    address text,
    latitude numeric(9,6),
    longitude numeric(9,6),
    status public.station_status DEFAULT 'OFFLINE'::public.station_status NOT NULL,
    partner_id bigint,
    last_heartbeat_at timestamp with time zone,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    operation_mode character varying(20) DEFAULT 'PUBLIC'::character varying NOT NULL,
    payment_methods text[] DEFAULT '{CARD}'::text[] NOT NULL,
    CONSTRAINT chk_stations_latitude CHECK (((latitude IS NULL) OR ((latitude >= ('-90'::integer)::numeric) AND (latitude <= (90)::numeric)))),
    CONSTRAINT chk_stations_longitude CHECK (((longitude IS NULL) OR ((longitude >= ('-180'::integer)::numeric) AND (longitude <= (180)::numeric)))),
    CONSTRAINT chk_stations_ocpp_identity CHECK (((ocpp_identity)::text ~ '^[A-Za-z0-9_.:-]{1,64}$'::text)),
    CONSTRAINT stations_operation_mode_check CHECK (((operation_mode)::text = ANY ((ARRAY['PUBLIC'::character varying, 'RESERVED'::character varying, 'CLOSED'::character varying])::text[])))
);


--
-- Name: TABLE stations; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.stations IS 'Зарядные станции; ocpp_identity — идентификатор из OCPP URL /ocpp/{charge_point_id}';


--
-- Name: COLUMN stations.partner_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.stations.partner_id IS 'Владелец станции; NULL — станция платформы';


--
-- Name: COLUMN stations.operation_mode; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.stations.operation_mode IS 'PUBLIC — свободный доступ, RESERVED — только по брони, CLOSED — закрыта';


--
-- Name: stations_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.stations_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: stations_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.stations_id_seq OWNED BY public.stations.id;


--
-- Name: tariffs; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.tariffs (
    id bigint NOT NULL,
    name character varying(120) NOT NULL,
    currency character varying(3) DEFAULT 'RUB'::character varying NOT NULL,
    start_fee numeric(10,2) DEFAULT 0 NOT NULL,
    price_per_kwh numeric(10,4) DEFAULT 0 NOT NULL,
    price_per_minute numeric(10,4) DEFAULT 0 NOT NULL,
    penalty_fee numeric(10,2) DEFAULT 0 NOT NULL,
    valid_from timestamp with time zone DEFAULT now() NOT NULL,
    valid_to timestamp with time zone,
    is_active boolean DEFAULT true NOT NULL,
    created_by bigint,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    discount_night_percent numeric(5,2) DEFAULT 0 NOT NULL,
    discount_night_from time without time zone,
    discount_night_to time without time zone,
    discount_frequent_percent numeric(5,2) DEFAULT 0 NOT NULL,
    discount_frequent_after integer DEFAULT 0 NOT NULL,
    CONSTRAINT chk_tariffs_amounts CHECK (((start_fee >= (0)::numeric) AND (penalty_fee >= (0)::numeric) AND (price_per_kwh >= (0)::numeric) AND (price_per_minute >= (0)::numeric))),
    CONSTRAINT chk_tariffs_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT chk_tariffs_period CHECK (((valid_to IS NULL) OR (valid_to > valid_from))),
    CONSTRAINT tariffs_discount_frequent_after_check CHECK ((discount_frequent_after >= 0)),
    CONSTRAINT tariffs_discount_frequent_percent_check CHECK (((discount_frequent_percent >= (0)::numeric) AND (discount_frequent_percent <= (100)::numeric))),
    CONSTRAINT tariffs_discount_night_percent_check CHECK (((discount_night_percent >= (0)::numeric) AND (discount_night_percent <= (100)::numeric)))
);


--
-- Name: TABLE tariffs; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.tariffs IS 'Тарифы на зарядку; могут иметь срок действия и признак активности';


--
-- Name: COLUMN tariffs.discount_night_percent; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.tariffs.discount_night_percent IS 'Скидка, % за зарядку в ночной интервал';


--
-- Name: COLUMN tariffs.discount_frequent_after; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.tariffs.discount_frequent_after IS 'Скидка за частоту применяется с этой по счёту сессии клиента в месяце';


--
-- Name: tariffs_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.tariffs_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: tariffs_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.tariffs_id_seq OWNED BY public.tariffs.id;


--
-- Name: users; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.users (
    id bigint NOT NULL,
    email character varying(255) NOT NULL,
    password_hash character varying(255) NOT NULL,
    full_name character varying(255),
    phone character varying(32),
    role public.user_role DEFAULT 'CLIENT'::public.user_role NOT NULL,
    status public.user_status DEFAULT 'ACTIVE'::public.user_status NOT NULL,
    language character varying(8) DEFAULT 'ru'::character varying NOT NULL,
    partner_id bigint,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    region character varying(120),
    auth_methods text[] DEFAULT '{EMAIL}'::text[] NOT NULL,
    permissions jsonb DEFAULT '{}'::jsonb NOT NULL,
    CONSTRAINT chk_users_email_format CHECK (((email)::text ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$'::text)),
    CONSTRAINT chk_users_email_lower CHECK (((email)::text = lower((email)::text))),
    CONSTRAINT chk_users_language CHECK (((language)::text ~ '^[a-z]{2}(-[A-Za-z]{2,4})?$'::text)),
    CONSTRAINT chk_users_no_self_partner CHECK ((partner_id IS DISTINCT FROM id))
);


--
-- Name: TABLE users; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.users IS 'Пользователи: администраторы платформы, партнёры, клиенты и сотрудники партнёра';


--
-- Name: COLUMN users.password_hash; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.users.password_hash IS 'Хеш пароля (bcrypt/argon2), генерируется приложением, никогда не открытый текст';


--
-- Name: COLUMN users.language; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.users.language IS 'Язык интерфейса и уведомлений, ISO 639-1';


--
-- Name: COLUMN users.partner_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.users.partner_id IS 'Для сотрудников партнёра — ссылка на пользователя с ролью PARTNER';


--
-- Name: COLUMN users.permissions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.users.permissions IS 'Права сотрудника партнёра на разделы ЛК (jsonb: раздел -> bool)';


--
-- Name: users_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.users_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: users_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.users_id_seq OWNED BY public.users.id;


--
-- Name: v_session_details; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_session_details AS
 SELECT cs.id,
    cs.user_id,
    u.email AS user_email,
    u.full_name AS user_name,
    cs.station_id,
    st.name AS station_name,
    st.partner_id,
    cs.connector_id,
    c.connector_number,
    c.connector_type,
    cs.tariff_id,
    t.name AS tariff_name,
    cs.status,
    cs.payment_status,
    cs.start_time,
    cs.end_time,
        CASE
            WHEN (cs.end_time IS NOT NULL) THEN round((EXTRACT(epoch FROM (cs.end_time - cs.start_time)) / 60.0), 1)
            ELSE NULL::numeric
        END AS duration_minutes,
    cs.start_meter_kwh,
    cs.end_meter_kwh,
    cs.total_energy_kwh,
    cs.total_cost,
    cs.currency,
    cs.stop_reason,
        CASE
            WHEN ((cs.total_energy_kwh > (0)::numeric) AND (cs.total_cost IS NOT NULL)) THEN round((cs.total_cost / cs.total_energy_kwh), 2)
            ELSE NULL::numeric
        END AS effective_price_per_kwh
   FROM ((((public.charging_sessions cs
     JOIN public.users u ON ((u.id = cs.user_id)))
     JOIN public.stations st ON ((st.id = cs.station_id)))
     JOIN public.connectors c ON ((c.id = cs.connector_id)))
     LEFT JOIN public.tariffs t ON ((t.id = cs.tariff_id)));


--
-- Name: VIEW v_session_details; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_session_details IS 'Сессия со справочными полями, длительностью и фактической ценой кВт·ч';


--
-- Name: v_active_sessions; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_active_sessions AS
 SELECT d.id,
    d.user_id,
    d.user_email,
    d.station_id,
    d.station_name,
    d.connector_id,
    d.connector_number,
    d.tariff_id,
    d.start_time,
    round((EXTRACT(epoch FROM (now() - d.start_time)) / 60.0), 1) AS elapsed_minutes,
    mv.energy_kwh AS last_energy_kwh,
    mv.power_kw AS last_power_kw,
    mv.temperature AS last_temperature,
    mv.ts AS last_meter_ts
   FROM (public.v_session_details d
     LEFT JOIN LATERAL ( SELECT m.energy_kwh,
            m.power_kw,
            m.temperature,
            m.ts
           FROM public.meter_values m
          WHERE (m.session_id = d.id)
          ORDER BY m.ts DESC
         LIMIT 1) mv ON (true))
  WHERE (d.status = 'ACTIVE'::public.session_status);


--
-- Name: VIEW v_active_sessions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_active_sessions IS 'Сессии в статусе ACTIVE + последнее показание счётчика';


--
-- Name: v_connector_current_tariff; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_connector_current_tariff AS
 SELECT c.id AS connector_id,
    c.station_id,
    s.name AS station_name,
    c.connector_number,
    c.connector_type,
    c.status AS connector_status,
    t.id AS tariff_id,
    t.name AS tariff_name,
    t.currency,
    t.start_fee,
    t.price_per_kwh,
    t.price_per_minute,
    t.penalty_fee,
    ct.assigned_at
   FROM (((public.connectors c
     JOIN public.stations s ON ((s.id = c.station_id)))
     LEFT JOIN public.connector_tariffs ct ON (((ct.connector_id = c.id) AND ct.is_active)))
     LEFT JOIN public.tariffs t ON ((t.id = ct.tariff_id)));


--
-- Name: VIEW v_connector_current_tariff; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_connector_current_tariff IS 'Коннектор + его действующий тариф (LEFT JOIN: тариф может быть не назначен)';


--
-- Name: v_energy_daily; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_energy_daily AS
 SELECT (date_trunc('day'::text, cs.start_time))::date AS day,
    cs.station_id,
    st.name AS station_name,
    st.partner_id,
    count(*) AS sessions_count,
    count(*) FILTER (WHERE (cs.status = 'COMPLETED'::public.session_status)) AS completed_sessions,
    COALESCE(sum(cs.total_energy_kwh), (0)::numeric) AS energy_kwh,
    COALESCE(sum(cs.total_cost), (0)::numeric) AS revenue
   FROM (public.charging_sessions cs
     JOIN public.stations st ON ((st.id = cs.station_id)))
  WHERE (cs.status = ANY (ARRAY['COMPLETED'::public.session_status, 'ACTIVE'::public.session_status]))
  GROUP BY ((date_trunc('day'::text, cs.start_time))::date), cs.station_id, st.name, st.partner_id;


--
-- Name: VIEW v_energy_daily; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_energy_daily IS 'Потребление и выручка по станциям в разрезе суток';


--
-- Name: v_revenue_daily; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_revenue_daily AS
 SELECT (date_trunc('day'::text, cs.end_time))::date AS day,
    st.partner_id,
    COALESCE(p.full_name, p.email, 'Платформа'::character varying) AS partner_name,
    count(*) AS paid_sessions,
    COALESCE(sum(cs.total_cost), (0)::numeric) AS revenue,
    round(COALESCE(avg(cs.total_cost), (0)::numeric), 2) AS avg_session_cost
   FROM ((public.charging_sessions cs
     JOIN public.stations st ON ((st.id = cs.station_id)))
     LEFT JOIN public.users p ON ((p.id = st.partner_id)))
  WHERE ((cs.status = 'COMPLETED'::public.session_status) AND (cs.payment_status = 'PAID'::public.session_payment_status) AND (cs.end_time IS NOT NULL))
  GROUP BY ((date_trunc('day'::text, cs.end_time))::date), st.partner_id, COALESCE(p.full_name, p.email, 'Платформа'::character varying);


--
-- Name: VIEW v_revenue_daily; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_revenue_daily IS 'Оплаченная выручка по дням и партнёрам';


--
-- Name: v_station_alarms; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_station_alarms AS
 SELECT s.id AS station_id,
    'NO_HEARTBEAT'::text AS code,
    'critical'::text AS severity,
    'Нет heartbeat более 10 минут'::text AS detail,
    s.last_heartbeat_at AS detected_at
   FROM public.stations s
  WHERE ((s.status = 'ONLINE'::public.station_status) AND ((s.last_heartbeat_at IS NULL) OR (s.last_heartbeat_at < (now() - '00:10:00'::interval))))
UNION ALL
 SELECT s.id AS station_id,
    'OFFLINE_WITH_SESSION'::text AS code,
    'critical'::text AS severity,
    'Станция не в сети, но имеет активную сессию'::text AS detail,
    min(cs.start_time) AS detected_at
   FROM (public.stations s
     JOIN public.charging_sessions cs ON (((cs.station_id = s.id) AND (cs.status = 'ACTIVE'::public.session_status))))
  WHERE (s.status <> 'ONLINE'::public.station_status)
  GROUP BY s.id
UNION ALL
 SELECT s.id AS station_id,
    'CONNECTOR_FAULT'::text AS code,
    'warning'::text AS severity,
    (((('Неисправен коннектор №'::text || c.connector_number) || ' ('::text) || c.connector_type) || ')'::text) AS detail,
    NULL::timestamp with time zone AS detected_at
   FROM (public.stations s
     JOIN public.connectors c ON (((c.station_id = s.id) AND (c.status = 'FAULTED'::public.connector_status))));


--
-- Name: VIEW v_station_alarms; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_station_alarms IS 'Аварийные ситуации по станциям: heartbeat, сессия на offline-станции, неисправный коннектор';


--
-- Name: v_station_kpi; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_station_kpi AS
 SELECT st.id AS station_id,
    st.name AS station_name,
    st.status AS station_status,
    st.partner_id,
    ( SELECT count(*) AS count
           FROM public.connectors c
          WHERE (c.station_id = st.id)) AS connectors_count,
    count(cs.id) AS sessions_total,
    count(cs.id) FILTER (WHERE (cs.status = 'COMPLETED'::public.session_status)) AS sessions_completed,
    count(cs.id) FILTER (WHERE (cs.status = 'FAILED'::public.session_status)) AS sessions_failed,
    COALESCE(sum(cs.total_energy_kwh), (0)::numeric) AS energy_kwh_total,
    COALESCE(sum(cs.total_cost) FILTER (WHERE (cs.payment_status = 'PAID'::public.session_payment_status)), (0)::numeric) AS revenue_total,
    round(COALESCE(avg((EXTRACT(epoch FROM (cs.end_time - cs.start_time)) / 60.0)) FILTER (WHERE (cs.end_time IS NOT NULL)), (0)::numeric), 1) AS avg_duration_minutes
   FROM (public.stations st
     LEFT JOIN public.charging_sessions cs ON ((cs.station_id = st.id)))
  GROUP BY st.id, st.name, st.status, st.partner_id;


--
-- Name: VIEW v_station_kpi; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_station_kpi IS 'Сводные показатели станции: сессии, энергия, выручка, средняя длительность';


--
-- Name: v_station_overview; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_station_overview AS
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
    ( SELECT count(*) AS count
           FROM public.connectors c
          WHERE (c.station_id = s.id)) AS connectors_count,
    ( SELECT count(*) AS count
           FROM public.connectors c
          WHERE ((c.station_id = s.id) AND (c.status = 'CHARGING'::public.connector_status))) AS charging_count,
    ( SELECT count(*) AS count
           FROM public.connectors c
          WHERE ((c.station_id = s.id) AND (c.status = 'FAULTED'::public.connector_status))) AS faulted_count,
    ( SELECT count(*) AS count
           FROM public.v_station_alarms a
          WHERE (a.station_id = s.id)) AS alarms_count,
    ( SELECT count(*) AS count
           FROM public.charging_sessions cs
          WHERE ((cs.station_id = s.id) AND (cs.status = 'ACTIVE'::public.session_status))) AS active_sessions,
    COALESCE(( SELECT sum(cs.total_cost) AS sum
           FROM public.charging_sessions cs
          WHERE ((cs.station_id = s.id) AND (cs.payment_status = 'PAID'::public.session_payment_status) AND (cs.start_time > (now() - '30 days'::interval)))), (0)::numeric) AS revenue_30d,
    COALESCE(( SELECT sum(cs.total_energy_kwh) AS sum
           FROM public.charging_sessions cs
          WHERE ((cs.station_id = s.id) AND (cs.start_time > (now() - '30 days'::interval)))), (0)::numeric) AS energy_30d
   FROM (public.stations s
     LEFT JOIN public.users u ON ((u.id = s.partner_id)));


--
-- Name: VIEW v_station_overview; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_station_overview IS 'Станция + счётчики коннекторов, аварий и показателей за 30 дней';


--
-- Name: wallet_transactions; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.wallet_transactions (
    id bigint NOT NULL,
    wallet_id bigint NOT NULL,
    type public.wallet_transaction_type NOT NULL,
    amount numeric(14,2) NOT NULL,
    currency character varying(3) NOT NULL,
    balance_after numeric(14,2) NOT NULL,
    reference_type character varying(30),
    reference_id bigint,
    description text,
    created_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_wtx_amount_nonzero CHECK ((amount <> (0)::numeric)),
    CONSTRAINT chk_wtx_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text)),
    CONSTRAINT chk_wtx_reference CHECK ((((reference_type IS NULL) AND (reference_id IS NULL)) OR ((reference_type IS NOT NULL) AND (reference_id IS NOT NULL)))),
    CONSTRAINT chk_wtx_sign CHECK ((((type = ANY (ARRAY['TOPUP'::public.wallet_transaction_type, 'REFUND'::public.wallet_transaction_type])) AND (amount > (0)::numeric)) OR ((type = ANY (ARRAY['CHARGE'::public.wallet_transaction_type, 'COMMISSION'::public.wallet_transaction_type])) AND (amount < (0)::numeric))))
);


--
-- Name: TABLE wallet_transactions; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.wallet_transactions IS 'Журнал операций по кошельку; balance_after считается триггером';


--
-- Name: COLUMN wallet_transactions.reference_type; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.wallet_transactions.reference_type IS 'Тип сущности-основания: session, payment, refund, ...';


--
-- Name: COLUMN wallet_transactions.reference_id; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.wallet_transactions.reference_id IS 'Идентификатор сущности-основания (полиморфная ссылка)';


--
-- Name: wallets; Type: TABLE; Schema: public; Owner: -
--

CREATE TABLE public.wallets (
    id bigint NOT NULL,
    user_id bigint NOT NULL,
    balance numeric(14,2) DEFAULT 0 NOT NULL,
    currency character varying(3) DEFAULT 'RUB'::character varying NOT NULL,
    updated_at timestamp with time zone DEFAULT now() NOT NULL,
    CONSTRAINT chk_wallets_currency CHECK (((currency)::text ~ '^[A-Z]{3}$'::text))
);


--
-- Name: TABLE wallets; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON TABLE public.wallets IS 'Баланс пользователя. Один кошелёк на пользователя, 1:1';


--
-- Name: COLUMN wallets.balance; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON COLUMN public.wallets.balance IS 'Текущий баланс; изменяется только триггером из wallet_transactions';


--
-- Name: v_wallet_overview; Type: VIEW; Schema: public; Owner: -
--

CREATE VIEW public.v_wallet_overview AS
 SELECT w.id AS wallet_id,
    w.user_id,
    u.email,
    u.full_name,
    w.balance,
    w.currency,
    w.updated_at,
    count(t.id) AS transactions_count,
    COALESCE(sum(t.amount) FILTER (WHERE (t.type = 'TOPUP'::public.wallet_transaction_type)), (0)::numeric) AS total_topup,
    COALESCE((- sum(t.amount) FILTER (WHERE (t.type = 'CHARGE'::public.wallet_transaction_type))), (0)::numeric) AS total_spent,
    max(t.created_at) AS last_transaction_at
   FROM ((public.wallets w
     JOIN public.users u ON ((u.id = w.user_id)))
     LEFT JOIN public.wallet_transactions t ON ((t.wallet_id = w.id)))
  GROUP BY w.id, w.user_id, u.email, u.full_name, w.balance, w.currency, w.updated_at;


--
-- Name: VIEW v_wallet_overview; Type: COMMENT; Schema: public; Owner: -
--

COMMENT ON VIEW public.v_wallet_overview IS 'Баланс кошелька и агрегаты по операциям';


--
-- Name: wallet_transactions_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.wallet_transactions_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: wallet_transactions_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.wallet_transactions_id_seq OWNED BY public.wallet_transactions.id;


--
-- Name: wallets_id_seq; Type: SEQUENCE; Schema: public; Owner: -
--

CREATE SEQUENCE public.wallets_id_seq
    START WITH 1
    INCREMENT BY 1
    NO MINVALUE
    NO MAXVALUE
    CACHE 1;


--
-- Name: wallets_id_seq; Type: SEQUENCE OWNED BY; Schema: public; Owner: -
--

ALTER SEQUENCE public.wallets_id_seq OWNED BY public.wallets.id;


--
-- Name: audit_logs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_logs ALTER COLUMN id SET DEFAULT nextval('public.audit_logs_id_seq'::regclass);


--
-- Name: bookings id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bookings ALTER COLUMN id SET DEFAULT nextval('public.bookings_id_seq'::regclass);


--
-- Name: charging_sessions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions ALTER COLUMN id SET DEFAULT nextval('public.charging_sessions_id_seq'::regclass);


--
-- Name: connector_tariffs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connector_tariffs ALTER COLUMN id SET DEFAULT nextval('public.connector_tariffs_id_seq'::regclass);


--
-- Name: connectors id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connectors ALTER COLUMN id SET DEFAULT nextval('public.connectors_id_seq'::regclass);


--
-- Name: meter_values id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meter_values ALTER COLUMN id SET DEFAULT nextval('public.meter_values_id_seq'::regclass);


--
-- Name: notifications id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications ALTER COLUMN id SET DEFAULT nextval('public.notifications_id_seq'::regclass);


--
-- Name: ocpp_messages id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ocpp_messages ALTER COLUMN id SET DEFAULT nextval('public.ocpp_messages_id_seq'::regclass);


--
-- Name: partner_contracts id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.partner_contracts ALTER COLUMN id SET DEFAULT nextval('public.partner_contracts_id_seq'::regclass);


--
-- Name: payments id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments ALTER COLUMN id SET DEFAULT nextval('public.payments_id_seq'::regclass);


--
-- Name: stations id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stations ALTER COLUMN id SET DEFAULT nextval('public.stations_id_seq'::regclass);


--
-- Name: tariffs id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tariffs ALTER COLUMN id SET DEFAULT nextval('public.tariffs_id_seq'::regclass);


--
-- Name: users id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users ALTER COLUMN id SET DEFAULT nextval('public.users_id_seq'::regclass);


--
-- Name: wallet_transactions id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallet_transactions ALTER COLUMN id SET DEFAULT nextval('public.wallet_transactions_id_seq'::regclass);


--
-- Name: wallets id; Type: DEFAULT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallets ALTER COLUMN id SET DEFAULT nextval('public.wallets_id_seq'::regclass);


--
-- Name: audit_logs audit_logs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (id);


--
-- Name: bookings bookings_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT bookings_pkey PRIMARY KEY (id);


--
-- Name: charging_sessions charging_sessions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions
    ADD CONSTRAINT charging_sessions_pkey PRIMARY KEY (id);


--
-- Name: meter_values chk_meter_session_ts; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meter_values
    ADD CONSTRAINT chk_meter_session_ts UNIQUE (session_id, ts);


--
-- Name: connector_tariffs connector_tariffs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connector_tariffs
    ADD CONSTRAINT connector_tariffs_pkey PRIMARY KEY (id);


--
-- Name: connectors connectors_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connectors
    ADD CONSTRAINT connectors_pkey PRIMARY KEY (id);


--
-- Name: meter_values meter_values_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meter_values
    ADD CONSTRAINT meter_values_pkey PRIMARY KEY (id);


--
-- Name: notifications notifications_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);


--
-- Name: ocpp_messages ocpp_messages_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ocpp_messages
    ADD CONSTRAINT ocpp_messages_pkey PRIMARY KEY (id);


--
-- Name: partner_contracts partner_contracts_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.partner_contracts
    ADD CONSTRAINT partner_contracts_pkey PRIMARY KEY (id);


--
-- Name: payments payments_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (id);


--
-- Name: stations stations_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stations
    ADD CONSTRAINT stations_pkey PRIMARY KEY (id);


--
-- Name: tariffs tariffs_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tariffs
    ADD CONSTRAINT tariffs_pkey PRIMARY KEY (id);


--
-- Name: connectors uq_connectors_station_number; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connectors
    ADD CONSTRAINT uq_connectors_station_number UNIQUE (station_id, connector_number);


--
-- Name: stations uq_stations_ocpp_identity; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stations
    ADD CONSTRAINT uq_stations_ocpp_identity UNIQUE (ocpp_identity);


--
-- Name: users uq_users_email; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT uq_users_email UNIQUE (email);


--
-- Name: users uq_users_phone; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT uq_users_phone UNIQUE (phone);


--
-- Name: wallets uq_wallets_user; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallets
    ADD CONSTRAINT uq_wallets_user UNIQUE (user_id);


--
-- Name: users users_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_pkey PRIMARY KEY (id);


--
-- Name: wallet_transactions wallet_transactions_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallet_transactions
    ADD CONSTRAINT wallet_transactions_pkey PRIMARY KEY (id);


--
-- Name: wallets wallets_pkey; Type: CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallets
    ADD CONSTRAINT wallets_pkey PRIMARY KEY (id);


--
-- Name: idx_audit_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_audit_created ON public.audit_logs USING btree (created_at DESC);


--
-- Name: idx_audit_entity; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_audit_entity ON public.audit_logs USING btree (entity_type, entity_id);


--
-- Name: idx_audit_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_audit_user_created ON public.audit_logs USING btree (user_id, created_at DESC);


--
-- Name: idx_bookings_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bookings_active ON public.bookings USING btree (connector_id) WHERE (status = 'ACTIVE'::public.booking_status);


--
-- Name: idx_bookings_connector_period; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bookings_connector_period ON public.bookings USING btree (connector_id, start_time, end_time);


--
-- Name: idx_bookings_user_start; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_bookings_user_start ON public.bookings USING btree (user_id, start_time DESC);


--
-- Name: idx_connector_tariffs_tariff; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_connector_tariffs_tariff ON public.connector_tariffs USING btree (tariff_id);


--
-- Name: idx_connectors_current_session; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_connectors_current_session ON public.connectors USING btree (current_session_id) WHERE (current_session_id IS NOT NULL);


--
-- Name: idx_connectors_station_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_connectors_station_status ON public.connectors USING btree (station_id, status);


--
-- Name: idx_meter_values_connector_ts; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_meter_values_connector_ts ON public.meter_values USING btree (connector_id, ts DESC);


--
-- Name: idx_notifications_pending; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_pending ON public.notifications USING btree (created_at) WHERE (status = 'PENDING'::public.notification_status);


--
-- Name: idx_notifications_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_notifications_user_created ON public.notifications USING btree (user_id, created_at DESC);


--
-- Name: idx_ocpp_action; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ocpp_action ON public.ocpp_messages USING btree (action);


--
-- Name: idx_ocpp_station_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ocpp_station_created ON public.ocpp_messages USING btree (station_id, created_at DESC);


--
-- Name: idx_ocpp_unique_id; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_ocpp_unique_id ON public.ocpp_messages USING btree (unique_id) WHERE (unique_id IS NOT NULL);


--
-- Name: idx_partner_contracts_partner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_partner_contracts_partner ON public.partner_contracts USING btree (partner_id);


--
-- Name: idx_payments_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_payments_status ON public.payments USING btree (status) WHERE (status = 'PENDING'::public.payment_status);


--
-- Name: idx_payments_user_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_payments_user_created ON public.payments USING btree (user_id, created_at DESC);


--
-- Name: idx_sessions_connector_start; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_connector_start ON public.charging_sessions USING btree (connector_id, start_time DESC);


--
-- Name: idx_sessions_payment_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_payment_status ON public.charging_sessions USING btree (payment_status) WHERE (payment_status = ANY (ARRAY['PENDING'::public.session_payment_status, 'FAILED'::public.session_payment_status]));


--
-- Name: idx_sessions_station_start; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_station_start ON public.charging_sessions USING btree (station_id, start_time DESC);


--
-- Name: idx_sessions_status_active; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_status_active ON public.charging_sessions USING btree (status) WHERE (status = ANY (ARRAY['PENDING'::public.session_status, 'ACTIVE'::public.session_status]));


--
-- Name: idx_sessions_tariff; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_tariff ON public.charging_sessions USING btree (tariff_id);


--
-- Name: idx_sessions_user_start; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_sessions_user_start ON public.charging_sessions USING btree (user_id, start_time DESC);


--
-- Name: idx_stations_geo; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stations_geo ON public.stations USING btree (latitude, longitude) WHERE ((latitude IS NOT NULL) AND (longitude IS NOT NULL));


--
-- Name: idx_stations_partner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stations_partner ON public.stations USING btree (partner_id) WHERE (partner_id IS NOT NULL);


--
-- Name: idx_stations_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_stations_status ON public.stations USING btree (status);


--
-- Name: idx_users_partner; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_users_partner ON public.users USING btree (partner_id) WHERE (partner_id IS NOT NULL);


--
-- Name: idx_users_role_status; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_users_role_status ON public.users USING btree (role, status);


--
-- Name: idx_wtx_reference; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wtx_reference ON public.wallet_transactions USING btree (reference_type, reference_id);


--
-- Name: idx_wtx_wallet_created; Type: INDEX; Schema: public; Owner: -
--

CREATE INDEX idx_wtx_wallet_created ON public.wallet_transactions USING btree (wallet_id, created_at DESC);


--
-- Name: uq_connector_tariffs_active; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_connector_tariffs_active ON public.connector_tariffs USING btree (connector_id) WHERE is_active;


--
-- Name: uq_payments_external; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_payments_external ON public.payments USING btree (method, external_id) WHERE (external_id IS NOT NULL);


--
-- Name: uq_users_email_lower; Type: INDEX; Schema: public; Owner: -
--

CREATE UNIQUE INDEX uq_users_email_lower ON public.users USING btree (lower((email)::text));


--
-- Name: bookings trg_bookings_no_overlap; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_bookings_no_overlap BEFORE INSERT OR UPDATE OF connector_id, start_time, end_time, status ON public.bookings FOR EACH ROW EXECUTE FUNCTION public.fn_bookings_no_overlap();


--
-- Name: charging_sessions trg_session_release_connector; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_session_release_connector AFTER UPDATE OF status ON public.charging_sessions FOR EACH ROW EXECUTE FUNCTION public.fn_session_release_connector();


--
-- Name: stations trg_stations_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_stations_updated_at BEFORE UPDATE ON public.stations FOR EACH ROW EXECUTE FUNCTION public.fn_set_updated_at();


--
-- Name: users trg_users_check_partner; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_users_check_partner BEFORE INSERT OR UPDATE OF partner_id ON public.users FOR EACH ROW EXECUTE FUNCTION public.fn_users_check_partner();


--
-- Name: users trg_users_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_users_updated_at BEFORE UPDATE ON public.users FOR EACH ROW EXECUTE FUNCTION public.fn_set_updated_at();


--
-- Name: wallet_transactions trg_wallet_tx_apply; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_wallet_tx_apply BEFORE INSERT ON public.wallet_transactions FOR EACH ROW EXECUTE FUNCTION public.fn_wallet_tx_apply();


--
-- Name: wallets trg_wallets_updated_at; Type: TRIGGER; Schema: public; Owner: -
--

CREATE TRIGGER trg_wallets_updated_at BEFORE UPDATE ON public.wallets FOR EACH ROW EXECUTE FUNCTION public.fn_set_updated_at();


--
-- Name: audit_logs audit_logs_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: bookings bookings_connector_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT bookings_connector_id_fkey FOREIGN KEY (connector_id) REFERENCES public.connectors(id) ON DELETE CASCADE;


--
-- Name: bookings bookings_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.bookings
    ADD CONSTRAINT bookings_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: charging_sessions charging_sessions_connector_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions
    ADD CONSTRAINT charging_sessions_connector_id_fkey FOREIGN KEY (connector_id) REFERENCES public.connectors(id) ON DELETE RESTRICT;


--
-- Name: charging_sessions charging_sessions_station_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions
    ADD CONSTRAINT charging_sessions_station_id_fkey FOREIGN KEY (station_id) REFERENCES public.stations(id) ON DELETE RESTRICT;


--
-- Name: charging_sessions charging_sessions_tariff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions
    ADD CONSTRAINT charging_sessions_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE SET NULL;


--
-- Name: charging_sessions charging_sessions_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.charging_sessions
    ADD CONSTRAINT charging_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE RESTRICT;


--
-- Name: connector_tariffs connector_tariffs_connector_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connector_tariffs
    ADD CONSTRAINT connector_tariffs_connector_id_fkey FOREIGN KEY (connector_id) REFERENCES public.connectors(id) ON DELETE CASCADE;


--
-- Name: connector_tariffs connector_tariffs_tariff_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connector_tariffs
    ADD CONSTRAINT connector_tariffs_tariff_id_fkey FOREIGN KEY (tariff_id) REFERENCES public.tariffs(id) ON DELETE RESTRICT;


--
-- Name: connectors connectors_station_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connectors
    ADD CONSTRAINT connectors_station_id_fkey FOREIGN KEY (station_id) REFERENCES public.stations(id) ON DELETE CASCADE;


--
-- Name: connectors fk_connectors_current_session; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.connectors
    ADD CONSTRAINT fk_connectors_current_session FOREIGN KEY (current_session_id) REFERENCES public.charging_sessions(id) ON DELETE SET NULL DEFERRABLE INITIALLY DEFERRED;


--
-- Name: meter_values meter_values_connector_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meter_values
    ADD CONSTRAINT meter_values_connector_id_fkey FOREIGN KEY (connector_id) REFERENCES public.connectors(id) ON DELETE CASCADE;


--
-- Name: meter_values meter_values_session_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.meter_values
    ADD CONSTRAINT meter_values_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.charging_sessions(id) ON DELETE CASCADE;


--
-- Name: notifications notifications_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: ocpp_messages ocpp_messages_station_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.ocpp_messages
    ADD CONSTRAINT ocpp_messages_station_id_fkey FOREIGN KEY (station_id) REFERENCES public.stations(id) ON DELETE CASCADE;


--
-- Name: partner_contracts partner_contracts_partner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.partner_contracts
    ADD CONSTRAINT partner_contracts_partner_id_fkey FOREIGN KEY (partner_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- Name: payments payments_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE RESTRICT;


--
-- Name: payments payments_wallet_transaction_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_wallet_transaction_id_fkey FOREIGN KEY (wallet_transaction_id) REFERENCES public.wallet_transactions(id) ON DELETE SET NULL;


--
-- Name: stations stations_partner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.stations
    ADD CONSTRAINT stations_partner_id_fkey FOREIGN KEY (partner_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: tariffs tariffs_created_by_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.tariffs
    ADD CONSTRAINT tariffs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: users users_partner_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.users
    ADD CONSTRAINT users_partner_id_fkey FOREIGN KEY (partner_id) REFERENCES public.users(id) ON DELETE SET NULL;


--
-- Name: wallet_transactions wallet_transactions_wallet_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallet_transactions
    ADD CONSTRAINT wallet_transactions_wallet_id_fkey FOREIGN KEY (wallet_id) REFERENCES public.wallets(id) ON DELETE CASCADE;


--
-- Name: wallets wallets_user_id_fkey; Type: FK CONSTRAINT; Schema: public; Owner: -
--

ALTER TABLE ONLY public.wallets
    ADD CONSTRAINT wallets_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.users(id) ON DELETE CASCADE;


--
-- PostgreSQL database dump complete
--

