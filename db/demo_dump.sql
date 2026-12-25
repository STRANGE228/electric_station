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
    'Яндекс Деньги'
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
-- Data for Name: audit_logs; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.audit_logs VALUES (1, 1, 'tariff.update', 'tariffs', 3, '{"price_per_kwh": 30.00}', '{"price_per_kwh": 32.50}', '10.0.0.15', '2026-08-19 15:27:44.376647+00');
INSERT INTO public.audit_logs VALUES (2, 6, 'connector.status', 'connectors', 2, '{"status": "AVAILABLE"}', '{"status": "CHARGING"}', '192.168.1.20', '2026-11-17 15:02:44.376647+00');
INSERT INTO public.audit_logs VALUES (3, 1, 'user.block', 'users', 5, '{"status": "ACTIVE"}', '{"status": "BLOCKED"}', '10.0.0.15', '2026-11-10 15:27:44.376647+00');
INSERT INTO public.audit_logs VALUES (4, 1, 'station.create', 'stations', 4, NULL, '{"name": "ЗС «Тест»", "ocpp_identity": "CP-TEST"}', '127.0.0.1', '2026-11-17 15:27:55.032147+00');
INSERT INTO public.audit_logs VALUES (5, 1, 'connector.tariff', 'connectors', 6, '{"tariff_id": null}', '{"tariff_id": 1}', '127.0.0.1', '2026-11-17 15:27:55.050266+00');
INSERT INTO public.audit_logs VALUES (6, 1, 'ocpp.reset', 'stations', 4, NULL, '{"action": "Reset", "payload": {"type": "Soft"}, "unique_id": "0beb6190-a7a1-4e98-b4bc-43538bc9f137"}', '127.0.0.1', '2026-11-17 15:27:55.06163+00');
INSERT INTO public.audit_logs VALUES (7, 1, 'tariff.create', 'tariffs', 5, NULL, '{"name": "Тестовый тариф"}', '127.0.0.1', '2026-11-17 15:27:55.079507+00');
INSERT INTO public.audit_logs VALUES (8, 1, 'partner.create', 'users', 7, NULL, '{"email": "test-partner@example.com", "full_name": "ООО «Тест-Партнёр»"}', '127.0.0.1', '2026-11-17 15:27:55.086803+00');
INSERT INTO public.audit_logs VALUES (9, 1, 'user.update', 'users', 4, '{"email": "ivanov@example.com", "status": "ACTIVE"}', '{"email": "ivanov@example.com", "status": "ACTIVE"}', '127.0.0.1', '2026-11-17 15:27:55.130644+00');
INSERT INTO public.audit_logs VALUES (10, 1, 'user.auth_method.remove', 'users', 4, '{"method": "GOOGLE"}', NULL, '127.0.0.1', '2026-11-17 15:27:55.133917+00');
INSERT INTO public.audit_logs VALUES (11, 2, 'employee.create', 'users', 8, NULL, '{"email": "test-emp@energoset.local"}', '127.0.0.1', '2026-11-17 15:27:55.238107+00');
INSERT INTO public.audit_logs VALUES (12, 2, 'tariff.create', 'tariffs', 6, NULL, '{"name": "Тариф партнёра"}', '127.0.0.1', '2026-11-17 15:27:55.243977+00');
INSERT INTO public.audit_logs VALUES (13, 2, 'client.create', 'users', 9, NULL, '{"email": "test-client@example.com"}', '127.0.0.1', '2026-11-17 15:27:55.247184+00');


--
-- Data for Name: bookings; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.bookings VALUES (1, 5, 4, '2026-11-18 15:27:44.376647+00', '2026-11-18 17:27:44.376647+00', 'ACTIVE', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.bookings VALUES (2, 4, 3, '2026-11-14 15:27:44.376647+00', '2026-11-14 16:27:44.376647+00', 'USED', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.bookings VALUES (3, 5, 1, '2026-11-11 15:27:44.376647+00', '2026-11-11 16:27:44.376647+00', 'CANCELLED', '2026-11-17 15:27:44.376647+00');


--
-- Data for Name: charging_sessions; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.charging_sessions VALUES (1, 4, 1, 1, 3, '2026-11-15 12:27:44.376647+00', '2026-11-15 13:22:44.376647+00', 'COMPLETED', 10230.400, 10272.900, 42.500, 1541.25, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.charging_sessions VALUES (2, 5, 2, 3, 1, '2026-11-16 10:27:44.376647+00', '2026-11-16 10:58:44.376647+00', 'COMPLETED', 5011.000, 5029.200, 18.200, 577.80, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.charging_sessions VALUES (3, 4, 1, 2, 2, '2026-11-17 15:02:44.376647+00', NULL, 'ACTIVE', 7700.000, NULL, NULL, NULL, 'RUB', 'PENDING', NULL, '2026-11-17 15:27:44.376647+00');
INSERT INTO public.charging_sessions VALUES (4, 5, 3, 5, 2, '2026-11-07 15:27:44.376647+00', '2026-11-07 15:29:44.376647+00', 'CANCELLED', NULL, NULL, NULL, NULL, 'RUB', 'FAILED', 'CancelledByUser', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.charging_sessions VALUES (5, 4, 1, 1, 3, '2026-10-18 09:14:46.284518+00', '2026-10-18 10:09:46.284518+00', 'COMPLETED', 3370.715, 3412.968, 42.253, 1583.22, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.289563+00');
INSERT INTO public.charging_sessions VALUES (6, 4, 1, 1, 3, '2026-10-18 10:55:46.284518+00', NULL, 'ACTIVE', 12530.608, NULL, NULL, NULL, 'RUB', 'PENDING', NULL, '2026-11-17 15:27:46.303553+00');
INSERT INTO public.charging_sessions VALUES (7, 5, 2, 3, 1, '2026-10-18 00:40:46.284518+00', '2026-10-18 00:52:46.284518+00', 'COMPLETED', 28399.732, 28404.282, 4.550, 181.95, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.306542+00');
INSERT INTO public.charging_sessions VALUES (8, 5, 1, 2, 2, '2026-10-17 19:56:46.284518+00', '2026-10-17 20:19:46.284518+00', 'COMPLETED', 32215.908, 32219.699, 3.791, 90.98, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.310706+00');
INSERT INTO public.charging_sessions VALUES (9, 4, 2, 4, 3, '2026-10-18 17:39:46.284518+00', '2026-10-18 18:16:46.284518+00', 'COMPLETED', 5379.461, 5413.425, 33.964, 1277.83, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.320119+00');
INSERT INTO public.charging_sessions VALUES (10, 5, 2, 3, 1, '2026-10-19 13:48:46.284518+00', '2026-10-19 14:46:46.284518+00', 'CANCELLED', 36111.527, 36151.115, 39.588, NULL, 'RUB', 'PENDING', 'Remote', '2026-11-17 15:27:46.324634+00');
INSERT INTO public.charging_sessions VALUES (11, 5, 2, 3, 1, '2026-10-19 06:04:46.284518+00', '2026-10-19 06:49:46.284518+00', 'COMPLETED', 18758.723, 18771.323, 12.600, 415.40, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.32766+00');
INSERT INTO public.charging_sessions VALUES (12, 5, 1, 2, 2, '2026-10-18 20:56:46.284518+00', '2026-10-18 21:25:46.284518+00', 'COMPLETED', 36778.273, 36781.898, 3.625, 87.00, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.333225+00');
INSERT INTO public.charging_sessions VALUES (13, 5, 1, 2, 2, '2026-10-18 19:59:46.284518+00', '2026-10-18 21:13:46.284518+00', 'COMPLETED', 11725.384, 11745.923, 20.539, 492.94, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.337237+00');
INSERT INTO public.charging_sessions VALUES (14, 4, 1, 2, 2, '2026-10-18 18:46:46.284518+00', '2026-10-18 20:16:46.284518+00', 'COMPLETED', 19236.747, 19263.511, 26.764, 642.34, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.339764+00');
INSERT INTO public.charging_sessions VALUES (15, 5, 2, 3, 1, '2026-10-19 22:48:46.284518+00', NULL, 'ACTIVE', 5022.572, NULL, NULL, NULL, 'RUB', 'PENDING', NULL, '2026-11-17 15:27:46.346342+00');
INSERT INTO public.charging_sessions VALUES (16, 5, 1, 2, 2, '2026-10-19 23:43:46.284518+00', '2026-10-20 00:12:46.284518+00', 'COMPLETED', 34758.649, 34766.112, 7.463, 179.11, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.348801+00');
INSERT INTO public.charging_sessions VALUES (17, 4, 1, 1, 3, '2026-10-20 13:41:46.284518+00', '2026-10-20 14:55:46.284518+00', 'COMPLETED', 30074.513, 30155.743, 81.230, 2887.98, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.353101+00');
INSERT INTO public.charging_sessions VALUES (18, 4, 2, 4, 3, '2026-10-19 17:06:46.284518+00', '2026-10-19 18:12:46.284518+00', 'COMPLETED', 36515.189, 36619.560, 104.371, 3624.06, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.357213+00');
INSERT INTO public.charging_sessions VALUES (19, 5, 2, 3, 1, '2026-10-21 07:53:46.284518+00', '2026-10-21 08:41:46.284518+00', 'COMPLETED', 15218.520, 15231.969, 13.449, 440.02, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.362198+00');
INSERT INTO public.charging_sessions VALUES (20, 4, 1, 2, 2, '2026-10-21 14:34:46.284518+00', '2026-10-21 16:08:46.284518+00', 'COMPLETED', 23182.780, 23191.438, 8.658, 207.79, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.365783+00');
INSERT INTO public.charging_sessions VALUES (21, 4, 2, 3, 1, '2026-10-20 22:11:46.284518+00', '2026-10-20 22:34:46.284518+00', 'COMPLETED', 22692.120, 22699.272, 7.152, 257.41, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.368742+00');
INSERT INTO public.charging_sessions VALUES (22, 4, 1, 1, 3, '2026-10-20 22:39:46.284518+00', '2026-10-20 22:58:46.284518+00', 'COMPLETED', 4618.727, 4641.214, 22.487, 868.83, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.371634+00');
INSERT INTO public.charging_sessions VALUES (23, 4, 2, 3, 1, '2026-10-20 19:54:46.284518+00', '2026-10-20 21:29:46.284518+00', 'COMPLETED', 4018.755, 4064.071, 45.316, 1364.16, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.373823+00');
INSERT INTO public.charging_sessions VALUES (24, 4, 1, 2, 2, '2026-10-22 12:20:46.284518+00', '2026-10-22 12:51:46.284518+00', 'COMPLETED', 14341.703, 14348.890, 7.187, 172.49, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.379556+00');
INSERT INTO public.charging_sessions VALUES (25, 5, 2, 4, 3, '2026-10-22 10:51:46.284518+00', '2026-10-22 11:42:46.284518+00', 'COMPLETED', 12861.917, 12902.502, 40.585, 1521.01, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.381763+00');
INSERT INTO public.charging_sessions VALUES (26, 5, 2, 3, 1, '2026-10-21 18:43:46.284518+00', '2026-10-21 19:58:46.284518+00', 'COMPLETED', 17177.722, 17209.696, 31.974, 977.25, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.384706+00');
INSERT INTO public.charging_sessions VALUES (27, 4, 1, 1, 3, '2026-10-22 09:24:46.284518+00', '2026-10-22 09:40:46.284518+00', 'COMPLETED', 34100.746, 34119.523, 18.777, 742.25, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.387398+00');
INSERT INTO public.charging_sessions VALUES (28, 4, 2, 3, 1, '2026-10-21 21:18:46.284518+00', '2026-10-21 21:32:46.284518+00', 'COMPLETED', 23345.771, 23354.678, 8.907, 308.30, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.390103+00');
INSERT INTO public.charging_sessions VALUES (29, 4, 2, 3, 1, '2026-10-23 03:20:46.284518+00', '2026-10-23 04:37:46.284518+00', 'COMPLETED', 24254.939, 24263.616, 8.677, 301.63, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.394518+00');
INSERT INTO public.charging_sessions VALUES (30, 5, 2, 4, 3, '2026-10-23 15:19:46.284518+00', '2026-10-23 15:57:46.284518+00', 'COMPLETED', 1263.217, 1292.682, 29.465, 1133.61, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.397613+00');
INSERT INTO public.charging_sessions VALUES (31, 5, 2, 3, 1, '2026-10-22 23:48:46.284518+00', '2026-10-23 01:18:46.284518+00', 'COMPLETED', 34666.161, 34695.289, 29.128, 894.71, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.401218+00');
INSERT INTO public.charging_sessions VALUES (32, 4, 1, 1, 3, '2026-10-23 13:16:46.284518+00', '2026-10-23 14:40:46.284518+00', 'CANCELLED', 13938.867, 14076.032, 137.165, NULL, 'RUB', 'PENDING', 'PowerLoss', '2026-11-17 15:27:46.404075+00');
INSERT INTO public.charging_sessions VALUES (33, 4, 2, 3, 1, '2026-10-23 19:35:46.284518+00', '2026-10-23 20:04:46.284518+00', 'COMPLETED', 14074.899, 14079.044, 4.145, 170.20, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.408375+00');
INSERT INTO public.charging_sessions VALUES (34, 5, 1, 2, 2, '2026-10-24 07:22:46.284518+00', '2026-10-24 08:47:46.284518+00', 'COMPLETED', 36328.598, 36340.910, 12.312, 295.49, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.411817+00');
INSERT INTO public.charging_sessions VALUES (35, 4, 2, 3, 1, '2026-10-23 18:38:46.284518+00', '2026-10-23 18:55:46.284518+00', 'COMPLETED', 37987.497, 37993.291, 5.794, 218.03, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.415318+00');
INSERT INTO public.charging_sessions VALUES (36, 5, 1, 1, 3, '2026-10-23 17:35:46.284518+00', '2026-10-23 18:13:46.284518+00', 'COMPLETED', 15739.153, 15780.991, 41.838, 1535.74, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.417541+00');
INSERT INTO public.charging_sessions VALUES (37, 4, 1, 1, 3, '2026-10-25 09:13:46.284518+00', '2026-10-25 10:09:46.284518+00', 'COMPLETED', 15953.224, 16018.558, 65.334, 2335.36, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.421516+00');
INSERT INTO public.charging_sessions VALUES (38, 5, 2, 3, 1, '2026-10-25 03:49:46.284518+00', '2026-10-25 04:23:46.284518+00', 'COMPLETED', 11712.058, 11724.042, 11.984, 397.54, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.425275+00');
INSERT INTO public.charging_sessions VALUES (39, 5, 2, 3, 1, '2026-10-24 17:28:46.284518+00', '2026-10-24 18:49:46.284518+00', 'COMPLETED', 25208.253, 25217.106, 8.853, 306.74, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.428707+00');
INSERT INTO public.charging_sessions VALUES (40, 5, 2, 3, 1, '2026-10-25 05:42:46.284518+00', '2026-10-25 06:16:46.284518+00', 'COMPLETED', 15414.503, 15423.502, 8.999, 310.97, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.432642+00');
INSERT INTO public.charging_sessions VALUES (41, 4, 2, 4, 3, '2026-10-25 21:17:46.284518+00', '2026-10-25 22:17:46.284518+00', 'COMPLETED', 21151.022, 21233.787, 82.765, 2909.86, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.438378+00');
INSERT INTO public.charging_sessions VALUES (42, 5, 1, 2, 2, '2026-10-26 04:22:46.284518+00', '2026-10-26 04:58:46.284518+00', 'CANCELLED', 8640.304, 8643.834, 3.530, NULL, 'RUB', 'PENDING', 'Remote', '2026-11-17 15:27:46.442646+00');
INSERT INTO public.charging_sessions VALUES (43, 5, 2, 4, 3, '2026-10-26 07:43:46.284518+00', '2026-10-26 09:11:46.284518+00', 'COMPLETED', 9548.590, 9665.418, 116.828, 4072.91, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.445715+00');
INSERT INTO public.charging_sessions VALUES (44, 4, 1, 1, 3, '2026-10-26 01:13:46.284518+00', '2026-10-26 02:24:46.284518+00', 'COMPLETED', 4828.096, 4907.583, 79.487, 2825.33, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.449393+00');
INSERT INTO public.charging_sessions VALUES (45, 4, 1, 1, 3, '2026-10-25 20:28:46.284518+00', '2026-10-25 21:28:46.284518+00', 'COMPLETED', 24606.970, 24642.375, 35.405, 1370.66, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.451985+00');
INSERT INTO public.charging_sessions VALUES (46, 4, 1, 2, 2, '2026-10-26 11:45:46.284518+00', '2026-10-26 12:24:46.284518+00', 'FAILED', 38393.882, 38403.390, 9.508, NULL, 'RUB', 'FAILED', 'EVDisconnected', '2026-11-17 15:27:46.454587+00');
INSERT INTO public.charging_sessions VALUES (47, 4, 2, 3, 1, '2026-10-25 22:21:46.284518+00', '2026-10-25 23:33:46.284518+00', 'COMPLETED', 20149.033, 20192.246, 43.213, 1303.18, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.457339+00');
INSERT INTO public.charging_sessions VALUES (48, 4, 1, 2, 2, '2026-10-27 11:11:46.284518+00', '2026-10-27 12:38:46.284518+00', 'COMPLETED', 5584.424, 5599.580, 15.156, 363.74, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.461909+00');
INSERT INTO public.charging_sessions VALUES (49, 4, 2, 4, 3, '2026-10-27 06:54:46.284518+00', '2026-10-27 07:26:46.284518+00', 'COMPLETED', 17427.500, 17461.291, 33.791, 1262.21, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.464341+00');
INSERT INTO public.charging_sessions VALUES (50, 4, 1, 1, 3, '2026-10-27 00:10:46.284518+00', '2026-10-27 00:36:46.284518+00', 'COMPLETED', 25338.041, 25343.560, 5.519, 331.37, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.467614+00');
INSERT INTO public.charging_sessions VALUES (51, 4, 1, 1, 3, '2026-10-26 19:25:46.284518+00', '2026-10-26 20:10:46.284518+00', 'COMPLETED', 29599.269, 29684.372, 85.103, 2955.85, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.470133+00');
INSERT INTO public.charging_sessions VALUES (52, 4, 1, 1, 3, '2026-10-27 00:51:46.284518+00', '2026-10-27 01:49:46.284518+00', 'COMPLETED', 1194.182, 1283.871, 89.689, 3130.89, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.473427+00');
INSERT INTO public.charging_sessions VALUES (53, 5, 2, 3, 1, '2026-10-27 00:04:46.284518+00', '2026-10-27 01:28:46.284518+00', 'COMPLETED', 6585.679, 6592.779, 7.100, 255.90, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.476574+00');
INSERT INTO public.charging_sessions VALUES (54, 5, 2, 4, 3, '2026-10-27 13:46:46.284518+00', '2026-10-27 15:13:46.284518+00', 'COMPLETED', 27583.975, 27594.747, 10.772, 624.09, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.479904+00');
INSERT INTO public.charging_sessions VALUES (55, 4, 1, 2, 2, '2026-10-28 08:45:46.284518+00', '2026-10-28 09:40:46.284518+00', 'COMPLETED', 14900.011, 14916.006, 15.995, 383.88, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.484558+00');
INSERT INTO public.charging_sessions VALUES (56, 4, 1, 2, 2, '2026-10-27 17:08:46.284518+00', '2026-10-27 18:38:46.284518+00', 'COMPLETED', 16189.611, 16212.037, 22.426, 538.22, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.489013+00');
INSERT INTO public.charging_sessions VALUES (57, 5, 1, 2, 2, '2026-10-28 15:01:46.284518+00', '2026-10-28 15:58:46.284518+00', 'COMPLETED', 17262.820, 17277.864, 15.044, 361.06, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.492924+00');
INSERT INTO public.charging_sessions VALUES (58, 5, 1, 1, 3, '2026-10-28 17:20:46.284518+00', '2026-10-28 18:17:46.284518+00', 'COMPLETED', 29872.660, 29976.436, 103.776, 3586.72, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.497955+00');
INSERT INTO public.charging_sessions VALUES (59, 5, 2, 4, 3, '2026-10-29 07:58:46.284518+00', '2026-10-29 09:29:46.284518+00', 'COMPLETED', 37674.818, 37709.111, 34.293, 1396.52, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.50189+00');
INSERT INTO public.charging_sessions VALUES (60, 5, 1, 1, 3, '2026-10-29 02:27:46.284518+00', '2026-10-29 03:44:46.284518+00', 'COMPLETED', 33117.312, 33219.312, 102.000, 3569.00, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.505582+00');
INSERT INTO public.charging_sessions VALUES (61, 4, 1, 1, 3, '2026-10-29 12:18:46.284518+00', '2026-10-29 13:05:46.284518+00', 'COMPLETED', 7618.588, 7716.654, 98.066, 3381.14, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.50884+00');
INSERT INTO public.charging_sessions VALUES (62, 4, 2, 3, 1, '2026-10-28 20:13:46.284518+00', '2026-10-28 21:42:46.284518+00', 'COMPLETED', 28883.854, 28889.668, 5.814, 218.61, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.511752+00');
INSERT INTO public.charging_sessions VALUES (63, 4, 2, 4, 3, '2026-10-30 09:07:46.284518+00', '2026-10-30 10:19:46.284518+00', 'COMPLETED', 27030.355, 27116.850, 86.495, 3055.09, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.516255+00');
INSERT INTO public.charging_sessions VALUES (64, 5, 2, 4, 3, '2026-10-30 00:30:46.284518+00', '2026-10-30 01:55:46.284518+00', 'COMPLETED', 21052.803, 21103.069, 50.266, 1903.64, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.520228+00');
INSERT INTO public.charging_sessions VALUES (65, 4, 1, 1, 3, '2026-10-30 13:49:46.284518+00', '2026-10-30 14:21:46.284518+00', 'COMPLETED', 35961.844, 36000.804, 38.960, 1430.20, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.523657+00');
INSERT INTO public.charging_sessions VALUES (66, 5, 1, 2, 2, '2026-10-30 17:50:46.284518+00', '2026-10-30 18:34:46.284518+00', 'COMPLETED', 15304.205, 15310.768, 6.563, 157.51, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.5289+00');
INSERT INTO public.charging_sessions VALUES (67, 5, 2, 3, 1, '2026-10-31 08:51:46.284518+00', '2026-10-31 09:52:46.284518+00', 'COMPLETED', 15265.237, 15300.015, 34.778, 1058.56, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.531649+00');
INSERT INTO public.charging_sessions VALUES (68, 5, 1, 2, 2, '2026-10-30 21:42:46.284518+00', '2026-10-30 23:12:46.284518+00', 'COMPLETED', 17197.015, 17223.820, 26.805, 643.32, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.534731+00');
INSERT INTO public.charging_sessions VALUES (69, 5, 1, 1, 3, '2026-10-31 12:50:46.284518+00', '2026-10-31 14:01:46.284518+00', 'COMPLETED', 18332.182, 18473.689, 141.507, 4840.98, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.537921+00');
INSERT INTO public.charging_sessions VALUES (70, 5, 1, 2, 2, '2026-10-30 16:21:46.284518+00', '2026-10-30 17:29:46.284518+00', 'COMPLETED', 36042.277, 36051.345, 9.068, 217.63, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.541726+00');
INSERT INTO public.charging_sessions VALUES (71, 5, 2, 3, 1, '2026-10-31 02:09:46.284518+00', '2026-10-31 03:07:46.284518+00', 'COMPLETED', 14174.527, 14206.226, 31.699, 969.27, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.544274+00');
INSERT INTO public.charging_sessions VALUES (72, 5, 1, 1, 3, '2026-10-31 14:34:46.284518+00', '2026-10-31 15:06:46.284518+00', 'COMPLETED', 8415.531, 8465.280, 49.749, 1780.84, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.549526+00');
INSERT INTO public.charging_sessions VALUES (73, 5, 2, 4, 3, '2026-10-31 20:25:46.284518+00', '2026-10-31 22:00:46.284518+00', 'COMPLETED', 22901.101, 22997.725, 96.624, 3430.28, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.555184+00');
INSERT INTO public.charging_sessions VALUES (74, 5, 1, 1, 3, '2026-11-01 07:04:46.284518+00', '2026-11-01 07:34:46.284518+00', 'COMPLETED', 25706.959, 25736.706, 29.747, 1126.78, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.55805+00');
INSERT INTO public.charging_sessions VALUES (75, 4, 2, 3, 1, '2026-11-01 13:22:46.284518+00', '2026-11-01 14:38:46.284518+00', 'COMPLETED', 39501.084, 39552.423, 51.339, 1538.83, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.5604+00');
INSERT INTO public.charging_sessions VALUES (76, 5, 2, 3, 1, '2026-11-01 02:38:46.284518+00', '2026-11-01 04:09:46.284518+00', 'COMPLETED', 25427.537, 25435.004, 7.467, 266.54, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.563497+00');
INSERT INTO public.charging_sessions VALUES (77, 5, 1, 2, 2, '2026-10-31 23:43:46.284518+00', '2026-10-31 23:57:46.284518+00', 'COMPLETED', 10081.136, 10084.731, 3.595, 86.28, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.566386+00');
INSERT INTO public.charging_sessions VALUES (78, 4, 2, 3, 1, '2026-11-01 04:11:46.284518+00', '2026-11-01 04:57:46.284518+00', 'CANCELLED', 26432.100, 26463.456, 31.356, NULL, 'RUB', 'PENDING', 'Local', '2026-11-17 15:27:46.569397+00');
INSERT INTO public.charging_sessions VALUES (79, 4, 1, 1, 3, '2026-11-01 21:24:46.284518+00', '2026-11-01 21:59:46.284518+00', 'COMPLETED', 26587.797, 26659.093, 71.296, 2487.12, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.573574+00');
INSERT INTO public.charging_sessions VALUES (80, 4, 2, 3, 1, '2026-11-02 14:21:46.284518+00', '2026-11-02 15:56:46.284518+00', 'COMPLETED', 7109.376, 7139.316, 29.940, 918.26, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.576449+00');
INSERT INTO public.charging_sessions VALUES (81, 4, 2, 3, 1, '2026-11-02 10:24:46.284518+00', '2026-11-02 11:29:46.284518+00', 'COMPLETED', 30496.921, 30528.522, 31.601, 966.43, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.580485+00');
INSERT INTO public.charging_sessions VALUES (82, 4, 1, 1, 3, '2026-11-02 00:27:46.284518+00', '2026-11-02 01:45:46.284518+00', 'COMPLETED', 30674.302, 30824.371, 150.069, 5133.24, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.584118+00');
INSERT INTO public.charging_sessions VALUES (83, 5, 1, 2, 2, '2026-11-02 02:07:46.284518+00', '2026-11-02 03:08:46.284518+00', 'COMPLETED', 9003.039, 9021.325, 18.286, 438.86, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.587173+00');
INSERT INTO public.charging_sessions VALUES (84, 5, 1, 1, 3, '2026-11-03 06:01:46.284518+00', '2026-11-03 07:25:46.284518+00', 'COMPLETED', 18513.237, 18584.838, 71.601, 2595.03, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.591975+00');
INSERT INTO public.charging_sessions VALUES (85, 4, 1, 2, 2, '2026-11-03 11:39:46.284518+00', '2026-11-03 13:01:46.284518+00', 'COMPLETED', 30511.078, 30529.961, 18.883, 453.19, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.596204+00');
INSERT INTO public.charging_sessions VALUES (86, 5, 2, 3, 1, '2026-11-03 12:34:46.284518+00', '2026-11-03 13:44:46.284518+00', 'COMPLETED', 20924.199, 20962.715, 38.516, 1166.96, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.600053+00');
INSERT INTO public.charging_sessions VALUES (87, 4, 1, 2, 2, '2026-11-03 10:33:46.284518+00', '2026-11-03 11:27:46.284518+00', 'FAILED', 27684.398, 27692.448, 8.050, NULL, 'RUB', 'FAILED', 'Local', '2026-11-17 15:27:46.603369+00');
INSERT INTO public.charging_sessions VALUES (88, 4, 2, 4, 3, '2026-11-03 00:24:46.284518+00', '2026-11-03 01:38:46.284518+00', 'COMPLETED', 38327.274, 38354.506, 27.232, 1133.04, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.605679+00');
INSERT INTO public.charging_sessions VALUES (89, 4, 2, 3, 1, '2026-11-03 17:09:46.284518+00', '2026-11-03 17:38:46.284518+00', 'COMPLETED', 14770.443, 14785.584, 15.141, 489.09, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.610512+00');
INSERT INTO public.charging_sessions VALUES (90, 5, 2, 3, 1, '2026-11-04 13:05:46.284518+00', '2026-11-04 13:40:46.284518+00', 'COMPLETED', 21976.296, 21994.558, 18.262, 579.60, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.61345+00');
INSERT INTO public.charging_sessions VALUES (91, 4, 1, 2, 2, '2026-11-03 20:05:46.284518+00', '2026-11-03 20:34:46.284518+00', 'COMPLETED', 13514.579, 13519.501, 4.922, 118.13, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.616475+00');
INSERT INTO public.charging_sessions VALUES (92, 4, 1, 2, 2, '2026-11-04 11:46:46.284518+00', '2026-11-04 12:56:46.284518+00', 'COMPLETED', 38587.405, 38591.504, 4.099, 98.38, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.61916+00');
INSERT INTO public.charging_sessions VALUES (93, 4, 2, 4, 3, '2026-11-04 15:17:46.284518+00', '2026-11-04 15:47:46.284518+00', 'COMPLETED', 7603.183, 7626.861, 23.678, 929.54, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.622453+00');
INSERT INTO public.charging_sessions VALUES (94, 4, 1, 2, 2, '2026-11-03 19:18:46.284518+00', '2026-11-03 20:41:46.284518+00', 'COMPLETED', 21546.712, 21568.528, 21.816, 523.58, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.625773+00');
INSERT INTO public.charging_sessions VALUES (95, 5, 1, 1, 3, '2026-11-03 17:40:46.284518+00', '2026-11-03 18:32:46.284518+00', 'COMPLETED', 6079.341, 6147.429, 68.088, 2416.86, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.629852+00');
INSERT INTO public.charging_sessions VALUES (96, 4, 2, 3, 1, '2026-11-05 10:56:46.284518+00', '2026-11-05 12:27:46.284518+00', 'COMPLETED', 28063.312, 28100.843, 37.531, 1138.40, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.634298+00');
INSERT INTO public.charging_sessions VALUES (97, 5, 1, 1, 3, '2026-11-05 12:25:46.284518+00', '2026-11-05 12:37:46.284518+00', 'COMPLETED', 34895.148, 34912.171, 17.023, 677.25, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.637348+00');
INSERT INTO public.charging_sessions VALUES (98, 4, 2, 4, 3, '2026-11-05 05:09:46.284518+00', '2026-11-05 06:31:46.284518+00', 'COMPLETED', 2438.452, 2457.805, 19.353, 892.97, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.640469+00');
INSERT INTO public.charging_sessions VALUES (99, 5, 1, 2, 2, '2026-11-05 21:13:46.284518+00', '2026-11-05 22:11:46.284518+00', 'COMPLETED', 21949.708, 21960.986, 11.278, 270.67, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.646459+00');
INSERT INTO public.charging_sessions VALUES (100, 5, 2, 4, 3, '2026-11-06 05:35:46.284518+00', '2026-11-06 06:01:46.284518+00', 'FAILED', 19320.049, 19336.204, 16.155, NULL, 'RUB', 'FAILED', 'PowerLoss', '2026-11-17 15:27:46.64966+00');
INSERT INTO public.charging_sessions VALUES (101, 4, 2, 3, 1, '2026-11-05 18:39:46.284518+00', '2026-11-05 19:15:46.284518+00', 'CANCELLED', 11335.453, 11351.449, 15.996, NULL, 'RUB', 'PENDING', 'EmergencyStop', '2026-11-17 15:27:46.652802+00');
INSERT INTO public.charging_sessions VALUES (102, 4, 1, 2, 2, '2026-11-06 12:16:46.284518+00', '2026-11-06 13:17:46.284518+00', 'COMPLETED', 7186.236, 7190.705, 4.469, 107.26, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.655378+00');
INSERT INTO public.charging_sessions VALUES (103, 5, 2, 3, 1, '2026-11-06 03:36:46.284518+00', '2026-11-06 03:49:46.284518+00', 'COMPLETED', 17188.338, 17196.088, 7.750, 274.75, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.658073+00');
INSERT INTO public.charging_sessions VALUES (104, 4, 1, 2, 2, '2026-11-06 14:19:46.284518+00', '2026-11-06 15:00:46.284518+00', 'COMPLETED', 33057.601, 33067.342, 9.741, 233.78, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.661876+00');
INSERT INTO public.charging_sessions VALUES (105, 5, 2, 4, 3, '2026-11-06 04:01:46.284518+00', '2026-11-06 04:15:46.284518+00', 'COMPLETED', 11302.289, 11324.442, 22.153, 847.97, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.665782+00');
INSERT INTO public.charging_sessions VALUES (106, 5, 1, 1, 3, '2026-11-07 10:23:46.284518+00', '2026-11-07 11:11:46.284518+00', 'COMPLETED', 37043.305, 37059.129, 15.824, 710.28, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.670504+00');
INSERT INTO public.charging_sessions VALUES (107, 4, 2, 4, 3, '2026-11-06 16:11:46.284518+00', '2026-11-06 17:35:46.284518+00', 'COMPLETED', 22835.631, 22971.380, 135.749, 4679.84, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.673864+00');
INSERT INTO public.charging_sessions VALUES (108, 4, 2, 3, 1, '2026-11-06 22:55:46.284518+00', '2026-11-06 23:16:46.284518+00', 'COMPLETED', 13282.504, 13295.592, 13.088, 429.55, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.677817+00');
INSERT INTO public.charging_sessions VALUES (109, 4, 1, 1, 3, '2026-11-06 15:33:46.284518+00', '2026-11-06 16:06:46.284518+00', 'COMPLETED', 37931.848, 37986.445, 54.597, 1940.40, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.681773+00');
INSERT INTO public.charging_sessions VALUES (110, 5, 1, 2, 2, '2026-11-06 17:31:46.284518+00', '2026-11-06 17:43:46.284518+00', 'COMPLETED', 37163.925, 37167.050, 3.125, 75.00, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.685851+00');
INSERT INTO public.charging_sessions VALUES (111, 4, 2, 4, 3, '2026-11-08 08:42:46.284518+00', '2026-11-08 09:27:46.284518+00', 'COMPLETED', 15498.745, 15531.319, 32.574, 1248.66, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.691012+00');
INSERT INTO public.charging_sessions VALUES (112, 5, 2, 4, 3, '2026-11-08 07:34:46.284518+00', '2026-11-08 08:14:46.284518+00', 'FAILED', 20508.146, 20547.555, 39.409, NULL, 'RUB', 'FAILED', 'PowerLoss', '2026-11-17 15:27:46.695225+00');
INSERT INTO public.charging_sessions VALUES (113, 4, 2, 3, 1, '2026-11-08 00:50:46.284518+00', '2026-11-08 02:12:46.284518+00', 'COMPLETED', 21115.453, 21173.197, 57.744, 1724.58, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.698491+00');
INSERT INTO public.charging_sessions VALUES (114, 4, 1, 2, 2, '2026-11-08 09:10:46.284518+00', '2026-11-08 09:54:46.284518+00', 'COMPLETED', 33144.258, 33149.642, 5.384, 129.22, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.701894+00');
INSERT INTO public.charging_sessions VALUES (115, 4, 2, 3, 1, '2026-11-08 01:35:46.284518+00', '2026-11-08 02:58:46.284518+00', 'COMPLETED', 23072.376, 23084.499, 12.123, 401.57, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.706089+00');
INSERT INTO public.charging_sessions VALUES (116, 4, 2, 4, 3, '2026-11-09 07:27:46.284518+00', '2026-11-09 08:20:46.284518+00', 'COMPLETED', 19425.383, 19437.698, 12.315, 606.24, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.709994+00');
INSERT INTO public.charging_sessions VALUES (117, 4, 2, 3, 1, '2026-11-09 08:07:46.284518+00', '2026-11-09 08:29:46.284518+00', 'COMPLETED', 10689.312, 10703.083, 13.771, 449.36, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.713968+00');
INSERT INTO public.charging_sessions VALUES (118, 4, 1, 2, 2, '2026-11-09 11:22:46.284518+00', '2026-11-09 12:24:46.284518+00', 'COMPLETED', 14322.985, 14332.640, 9.655, 231.72, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.717404+00');
INSERT INTO public.charging_sessions VALUES (119, 5, 1, 2, 2, '2026-11-09 20:05:46.284518+00', '2026-11-09 21:06:46.284518+00', 'COMPLETED', 14599.500, 14615.989, 16.489, 395.74, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.722952+00');
INSERT INTO public.charging_sessions VALUES (120, 4, 1, 1, 3, '2026-11-10 11:50:46.284518+00', '2026-11-10 12:30:46.284518+00', 'COMPLETED', 13865.740, 13888.415, 22.675, 916.94, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.726418+00');
INSERT INTO public.charging_sessions VALUES (121, 4, 2, 3, 1, '2026-11-10 13:38:46.284518+00', '2026-11-10 14:36:46.284518+00', 'COMPLETED', 24514.981, 24541.266, 26.285, 812.26, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.729529+00');
INSERT INTO public.charging_sessions VALUES (122, 5, 1, 1, 3, '2026-11-10 03:36:46.284518+00', '2026-11-10 04:31:46.284518+00', 'COMPLETED', 32930.863, 33042.890, 112.027, 3850.88, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.733641+00');
INSERT INTO public.charging_sessions VALUES (123, 4, 2, 3, 1, '2026-11-10 14:05:46.284518+00', '2026-11-10 14:50:46.284518+00', 'COMPLETED', 21185.629, 21211.425, 25.796, 798.08, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.73757+00');
INSERT INTO public.charging_sessions VALUES (124, 4, 1, 2, 2, '2026-11-10 11:50:46.284518+00', '2026-11-10 12:04:46.284518+00', 'COMPLETED', 39683.928, 39687.545, 3.617, 86.81, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.740914+00');
INSERT INTO public.charging_sessions VALUES (125, 4, 2, 4, 3, '2026-11-10 18:18:46.284518+00', '2026-11-10 19:53:46.284518+00', 'COMPLETED', 16580.695, 16726.016, 145.321, 5012.93, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.745009+00');
INSERT INTO public.charging_sessions VALUES (126, 4, 1, 1, 3, '2026-11-10 16:50:46.284518+00', '2026-11-10 17:02:46.284518+00', 'COMPLETED', 29706.551, 29711.281, 4.730, 277.72, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.749242+00');
INSERT INTO public.charging_sessions VALUES (127, 5, 2, 4, 3, '2026-11-10 18:25:46.284518+00', '2026-11-10 19:07:46.284518+00', 'COMPLETED', 16947.280, 16951.151, 3.871, 309.81, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.752495+00');
INSERT INTO public.charging_sessions VALUES (128, 4, 1, 2, 2, '2026-11-10 18:23:46.284518+00', '2026-11-10 19:06:46.284518+00', 'COMPLETED', 9822.002, 9826.290, 4.288, 102.91, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.75642+00');
INSERT INTO public.charging_sessions VALUES (129, 4, 1, 2, 2, '2026-11-11 18:25:46.284518+00', '2026-11-11 18:38:46.284518+00', 'COMPLETED', 9639.788, 9643.219, 3.431, 82.34, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.76153+00');
INSERT INTO public.charging_sessions VALUES (130, 5, 1, 2, 2, '2026-11-11 16:06:46.284518+00', '2026-11-11 17:08:46.284518+00', 'COMPLETED', 2718.057, 2732.885, 14.828, 355.87, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.764729+00');
INSERT INTO public.charging_sessions VALUES (131, 4, 1, 2, 2, '2026-11-11 22:52:46.284518+00', '2026-11-11 23:18:46.284518+00', 'FAILED', 28454.174, 28462.114, 7.940, NULL, 'RUB', 'FAILED', 'PowerLoss', '2026-11-17 15:27:46.767368+00');
INSERT INTO public.charging_sessions VALUES (132, 5, 1, 1, 3, '2026-11-12 08:10:46.284518+00', '2026-11-12 09:27:46.284518+00', 'COMPLETED', 9820.738, 9887.679, 66.941, 2429.58, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.769135+00');
INSERT INTO public.charging_sessions VALUES (133, 5, 1, 1, 3, '2026-11-11 21:13:46.284518+00', '2026-11-11 22:08:46.284518+00', 'COMPLETED', 37848.286, 37962.027, 113.741, 3906.58, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.772762+00');
INSERT INTO public.charging_sessions VALUES (134, 5, 1, 1, 3, '2026-11-12 13:07:46.284518+00', '2026-11-12 13:37:46.284518+00', 'COMPLETED', 8151.754, 8166.973, 15.219, 654.62, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.776389+00');
INSERT INTO public.charging_sessions VALUES (135, 5, 1, 2, 2, '2026-11-12 06:43:46.284518+00', '2026-11-12 07:08:46.284518+00', 'COMPLETED', 6823.105, 6828.303, 5.198, 124.75, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.779443+00');
INSERT INTO public.charging_sessions VALUES (136, 4, 2, 3, 1, '2026-11-12 17:57:46.284518+00', '2026-11-12 18:11:46.284518+00', 'CANCELLED', 36406.013, 36409.229, 3.216, NULL, 'RUB', 'PENDING', 'EVDisconnected', '2026-11-17 15:27:46.784433+00');
INSERT INTO public.charging_sessions VALUES (137, 4, 1, 2, 2, '2026-11-13 05:04:46.284518+00', '2026-11-13 05:52:46.284518+00', 'COMPLETED', 29728.953, 29734.279, 5.326, 127.82, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.786473+00');
INSERT INTO public.charging_sessions VALUES (138, 4, 2, 4, 3, '2026-11-12 17:50:46.284518+00', '2026-11-12 19:11:46.284518+00', 'CANCELLED', 15076.899, 15110.192, 33.293, NULL, 'RUB', 'PENDING', 'Remote', '2026-11-17 15:27:46.789031+00');
INSERT INTO public.charging_sessions VALUES (139, 5, 1, 2, 2, '2026-11-12 18:30:46.284518+00', '2026-11-12 19:49:46.284518+00', 'COMPLETED', 15307.924, 15324.311, 16.387, 393.29, 'RUB', 'PAID', 'EmergencyStop', '2026-11-17 15:27:46.791343+00');
INSERT INTO public.charging_sessions VALUES (140, 4, 2, 4, 3, '2026-11-13 07:02:46.284518+00', '2026-11-13 07:28:46.284518+00', 'COMPLETED', 4229.754, 4266.769, 37.015, 1354.99, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.794731+00');
INSERT INTO public.charging_sessions VALUES (141, 5, 1, 2, 2, '2026-11-12 20:39:46.284518+00', '2026-11-12 21:07:46.284518+00', 'COMPLETED', 11526.382, 11533.849, 7.467, 179.21, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.79723+00');
INSERT INTO public.charging_sessions VALUES (142, 4, 2, 4, 3, '2026-11-12 22:31:46.284518+00', '2026-11-13 00:05:46.284518+00', 'COMPLETED', 1862.164, 1965.488, 103.324, 3646.03, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.799766+00');
INSERT INTO public.charging_sessions VALUES (143, 5, 2, 3, 1, '2026-11-14 07:31:46.284518+00', '2026-11-14 08:01:46.284518+00', 'COMPLETED', 19835.773, 19842.075, 6.302, 232.76, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.804548+00');
INSERT INTO public.charging_sessions VALUES (144, 5, 1, 2, 2, '2026-11-14 12:38:46.284518+00', '2026-11-14 14:03:46.284518+00', 'COMPLETED', 3597.847, 3603.259, 5.412, 129.89, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.807751+00');
INSERT INTO public.charging_sessions VALUES (145, 4, 1, 2, 2, '2026-11-13 16:35:46.284518+00', '2026-11-13 17:23:46.284518+00', 'CANCELLED', 9140.075, 9145.777, 5.702, NULL, 'RUB', 'PENDING', 'EmergencyStop', '2026-11-17 15:27:46.811573+00');
INSERT INTO public.charging_sessions VALUES (146, 4, 1, 2, 2, '2026-11-14 23:50:46.284518+00', '2026-11-15 00:32:46.284518+00', 'COMPLETED', 16861.295, 16871.009, 9.714, 233.14, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.815673+00');
INSERT INTO public.charging_sessions VALUES (147, 5, 2, 4, 3, '2026-11-15 02:56:46.284518+00', '2026-11-15 04:09:46.284518+00', 'COMPLETED', 25534.192, 25650.264, 116.072, 4018.34, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.81833+00');
INSERT INTO public.charging_sessions VALUES (148, 4, 1, 2, 2, '2026-11-15 03:04:46.284518+00', '2026-11-15 04:24:46.284518+00', 'COMPLETED', 30421.043, 30425.927, 4.884, 117.22, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.821232+00');
INSERT INTO public.charging_sessions VALUES (149, 4, 2, 4, 3, '2026-11-15 02:59:46.284518+00', '2026-11-15 04:32:46.284518+00', 'COMPLETED', 28396.783, 28490.509, 93.726, 3332.10, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.823606+00');
INSERT INTO public.charging_sessions VALUES (150, 5, 2, 3, 1, '2026-11-15 12:57:46.284518+00', '2026-11-15 14:30:46.284518+00', 'COMPLETED', 34396.011, 34437.477, 41.466, 1252.51, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.826446+00');
INSERT INTO public.charging_sessions VALUES (151, 4, 2, 4, 3, '2026-11-15 10:19:46.284518+00', '2026-11-15 11:29:46.284518+00', 'COMPLETED', 23747.596, 23785.528, 37.932, 1472.79, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.829148+00');
INSERT INTO public.charging_sessions VALUES (152, 5, 2, 4, 3, '2026-11-15 19:38:46.284518+00', '2026-11-15 20:41:46.284518+00', 'COMPLETED', 13306.678, 13364.973, 58.295, 2120.59, 'RUB', 'PAID', 'Local', '2026-11-17 15:27:46.834201+00');
INSERT INTO public.charging_sessions VALUES (153, 5, 1, 2, 2, '2026-11-16 02:48:46.284518+00', '2026-11-16 03:54:46.284518+00', 'COMPLETED', 4720.275, 4727.271, 6.996, 167.90, 'RUB', 'PAID', 'EVDisconnected', '2026-11-17 15:27:46.837117+00');
INSERT INTO public.charging_sessions VALUES (154, 5, 1, 2, 2, '2026-11-16 02:13:46.284518+00', '2026-11-16 02:58:46.284518+00', 'COMPLETED', 21075.258, 21082.750, 7.492, 179.81, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.841222+00');
INSERT INTO public.charging_sessions VALUES (155, 4, 1, 2, 2, '2026-11-15 20:05:46.284518+00', '2026-11-15 20:43:46.284518+00', 'COMPLETED', 34209.437, 34218.501, 9.064, 217.54, 'RUB', 'PAID', 'Remote', '2026-11-17 15:27:46.845216+00');
INSERT INTO public.charging_sessions VALUES (156, 5, 1, 2, 2, '2026-11-15 15:46:46.284518+00', '2026-11-15 15:58:46.284518+00', 'COMPLETED', 27441.380, 27444.560, 3.180, 76.32, 'RUB', 'PAID', 'PowerLoss', '2026-11-17 15:27:46.848201+00');


--
-- Data for Name: connector_tariffs; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.connector_tariffs VALUES (1, 1, 3, true, '2026-09-18 15:27:44.376647+00');
INSERT INTO public.connector_tariffs VALUES (2, 2, 2, true, '2026-09-18 15:27:44.376647+00');
INSERT INTO public.connector_tariffs VALUES (3, 3, 1, true, '2026-10-18 15:27:44.376647+00');
INSERT INTO public.connector_tariffs VALUES (4, 4, 3, true, '2026-10-18 15:27:44.376647+00');
INSERT INTO public.connector_tariffs VALUES (5, 5, 2, true, '2026-08-19 15:27:44.376647+00');
INSERT INTO public.connector_tariffs VALUES (6, 1, 4, false, '2026-05-01 15:27:44.376647+00');


--
-- Data for Name: connectors; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.connectors VALUES (1, 1, 1, 'CCS', 150.00, 'AVAILABLE', NULL);
INSERT INTO public.connectors VALUES (3, 2, 1, 'CHADEMO', 50.00, 'AVAILABLE', NULL);
INSERT INTO public.connectors VALUES (5, 3, 1, 'TYPE2', 11.00, 'UNAVAILABLE', NULL);
INSERT INTO public.connectors VALUES (2, 1, 2, 'TYPE2', 22.00, 'CHARGING', 3);
INSERT INTO public.connectors VALUES (4, 2, 2, 'CCS', 120.00, 'FAULTED', NULL);


--
-- Data for Name: meter_values; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.meter_values VALUES (1, 1, 1, '2026-11-15 12:37:44.376647+00', 6.100, 120.500, 398.20, 302.10, 31.50, '{"sampledValue": [{"unit": "kWh", "value": "6.100", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (2, 1, 1, '2026-11-15 12:57:44.376647+00', 19.400, 148.300, 401.10, 369.40, 38.20, '{"sampledValue": [{"unit": "kWh", "value": "19.400", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (3, 1, 1, '2026-11-15 13:17:44.376647+00', 33.800, 141.700, 399.50, 354.80, 40.10, '{"sampledValue": [{"unit": "kWh", "value": "33.800", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (4, 1, 1, '2026-11-15 13:22:44.376647+00', 42.500, 98.200, 400.00, 245.50, 36.40, '{"sampledValue": [{"unit": "kWh", "value": "42.500", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (5, 2, 3, '2026-11-16 10:42:44.376647+00', 4.700, 45.600, 231.40, 98.20, 27.90, '{"sampledValue": [{"unit": "kWh", "value": "4.700", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (6, 2, 3, '2026-11-16 10:58:44.376647+00', 18.200, 41.100, 229.80, 89.30, 29.40, '{"sampledValue": [{"unit": "kWh", "value": "18.200", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (7, 3, 2, '2026-11-17 15:07:44.376647+00', 1.900, 11.200, 232.60, 48.40, 24.80, '{"sampledValue": [{"unit": "kWh", "value": "1.900", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (8, 3, 2, '2026-11-17 15:22:44.376647+00', 4.300, 11.400, 233.10, 49.10, 25.60, '{"sampledValue": [{"unit": "kWh", "value": "4.300", "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (9, 5, 1, '2026-10-18 09:23:56.284518+00', 7.042, 100.850, 232.90, 168.30, 37.20, '{"sampledValue": [{"unit": "kWh", "value": 7.042, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (10, 5, 1, '2026-10-18 09:33:06.284518+00', 14.084, 112.880, 228.90, 128.50, 33.70, '{"sampledValue": [{"unit": "kWh", "value": 14.084, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (11, 5, 1, '2026-10-18 09:42:16.284518+00', 21.127, 140.060, 234.80, 166.60, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 21.127, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (12, 5, 1, '2026-10-18 09:51:26.284518+00', 28.169, 141.460, 231.90, 117.40, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 28.169, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (13, 5, 1, '2026-10-18 10:00:36.284518+00', 35.211, 124.940, 231.70, 48.90, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 35.211, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (14, 6, 1, '2026-10-18 11:00:46.284518+00', 2.211, 87.360, 232.00, 158.10, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 14.433, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (15, 6, 1, '2026-10-18 11:05:46.284518+00', 3.536, 91.640, 231.40, 47.00, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 28.867, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (16, 6, 1, '2026-10-18 11:10:46.284518+00', 4.817, 115.550, 230.10, 60.70, 40.30, '{"sampledValue": [{"unit": "kWh", "value": 43.3, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (17, 6, 1, '2026-10-18 11:15:46.284518+00', 3.267, 145.400, 233.80, 85.50, 37.60, '{"sampledValue": [{"unit": "kWh", "value": 57.734, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (18, 7, 3, '2026-10-18 00:43:10.284518+00', 0.910, 45.070, 228.80, 68.70, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 0.91, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (19, 7, 3, '2026-10-18 00:45:34.284518+00', 1.820, 33.740, 230.30, 142.10, 24.90, '{"sampledValue": [{"unit": "kWh", "value": 1.82, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (20, 7, 3, '2026-10-18 00:47:58.284518+00', 2.730, 34.320, 230.50, 171.20, 24.90, '{"sampledValue": [{"unit": "kWh", "value": 2.73, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (21, 7, 3, '2026-10-18 00:50:22.284518+00', 3.640, 36.520, 234.30, 167.00, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 3.64, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (22, 8, 2, '2026-10-17 20:00:03.427375+00', 0.542, 15.160, 231.10, 97.30, 29.00, '{"sampledValue": [{"unit": "kWh", "value": 0.542, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (23, 8, 2, '2026-10-17 20:03:20.570232+00', 1.083, 19.110, 229.70, 155.60, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 1.083, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (24, 8, 2, '2026-10-17 20:06:37.713089+00', 1.625, 21.260, 233.80, 175.50, 37.10, '{"sampledValue": [{"unit": "kWh", "value": 1.625, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (25, 8, 2, '2026-10-17 20:09:54.855947+00', 2.166, 13.440, 228.20, 51.60, 39.40, '{"sampledValue": [{"unit": "kWh", "value": 2.166, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (26, 8, 2, '2026-10-17 20:13:11.998804+00', 2.708, 20.670, 231.20, 79.90, 39.30, '{"sampledValue": [{"unit": "kWh", "value": 2.708, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (27, 8, 2, '2026-10-17 20:16:29.141661+00', 3.249, 12.300, 230.70, 124.70, 31.40, '{"sampledValue": [{"unit": "kWh", "value": 3.249, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (28, 9, 4, '2026-10-18 17:47:10.284518+00', 6.793, 79.030, 232.60, 115.70, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 6.793, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (29, 9, 4, '2026-10-18 17:54:34.284518+00', 13.586, 97.060, 228.20, 121.10, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 13.586, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (30, 9, 4, '2026-10-18 18:01:58.284518+00', 20.378, 71.110, 232.80, 175.40, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 20.378, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (31, 9, 4, '2026-10-18 18:09:22.284518+00', 27.171, 112.350, 230.10, 108.60, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 27.171, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (32, 10, 3, '2026-10-19 13:58:26.284518+00', 6.598, 38.900, 229.50, 148.60, 34.30, '{"sampledValue": [{"unit": "kWh", "value": 6.598, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (33, 10, 3, '2026-10-19 14:08:06.284518+00', 13.196, 38.580, 229.50, 47.60, 40.20, '{"sampledValue": [{"unit": "kWh", "value": 13.196, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (34, 10, 3, '2026-10-19 14:17:46.284518+00', 19.794, 40.770, 228.40, 176.20, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 19.794, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (35, 10, 3, '2026-10-19 14:27:26.284518+00', 26.392, 39.830, 234.40, 94.00, 28.00, '{"sampledValue": [{"unit": "kWh", "value": 26.392, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (36, 10, 3, '2026-10-19 14:37:06.284518+00', 32.990, 47.920, 229.60, 104.30, 29.40, '{"sampledValue": [{"unit": "kWh", "value": 32.99, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (37, 11, 3, '2026-10-19 06:12:16.284518+00', 2.100, 47.090, 230.20, 167.00, 29.30, '{"sampledValue": [{"unit": "kWh", "value": 2.1, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (38, 11, 3, '2026-10-19 06:19:46.284518+00', 4.200, 37.160, 230.30, 151.40, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 4.2, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (39, 11, 3, '2026-10-19 06:27:16.284518+00', 6.300, 44.110, 228.20, 106.00, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 6.3, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (40, 11, 3, '2026-10-19 06:34:46.284518+00', 8.400, 42.740, 230.30, 176.00, 39.60, '{"sampledValue": [{"unit": "kWh", "value": 8.4, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (41, 11, 3, '2026-10-19 06:42:16.284518+00', 10.500, 38.010, 233.10, 62.80, 37.30, '{"sampledValue": [{"unit": "kWh", "value": 10.5, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (42, 12, 2, '2026-10-18 21:00:54.855947+00', 0.518, 12.870, 234.10, 84.90, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 0.518, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (43, 12, 2, '2026-10-18 21:05:03.427375+00', 1.036, 20.840, 231.80, 104.40, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 1.036, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (44, 12, 2, '2026-10-18 21:09:11.998804+00', 1.554, 20.270, 234.70, 109.50, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 1.554, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (45, 12, 2, '2026-10-18 21:13:20.570232+00', 2.071, 12.160, 233.90, 110.40, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 2.071, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (46, 12, 2, '2026-10-18 21:17:29.141661+00', 2.589, 13.390, 229.40, 127.80, 41.00, '{"sampledValue": [{"unit": "kWh", "value": 2.589, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (47, 12, 2, '2026-10-18 21:21:37.713089+00', 3.107, 14.670, 231.90, 50.50, 33.50, '{"sampledValue": [{"unit": "kWh", "value": 3.107, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (48, 13, 2, '2026-10-18 20:18:16.284518+00', 5.135, 12.850, 231.10, 30.60, 41.40, '{"sampledValue": [{"unit": "kWh", "value": 5.135, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (49, 13, 2, '2026-10-18 20:36:46.284518+00', 10.270, 20.620, 231.50, 94.00, 38.10, '{"sampledValue": [{"unit": "kWh", "value": 10.27, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (50, 13, 2, '2026-10-18 20:55:16.284518+00', 15.404, 14.610, 233.20, 46.80, 28.60, '{"sampledValue": [{"unit": "kWh", "value": 15.404, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (51, 14, 2, '2026-10-18 19:04:46.284518+00', 5.353, 20.560, 228.60, 146.60, 40.60, '{"sampledValue": [{"unit": "kWh", "value": 5.353, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (52, 14, 2, '2026-10-18 19:22:46.284518+00', 10.706, 12.810, 231.90, 69.40, 24.70, '{"sampledValue": [{"unit": "kWh", "value": 10.706, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (53, 14, 2, '2026-10-18 19:40:46.284518+00', 16.058, 14.050, 230.70, 95.00, 40.60, '{"sampledValue": [{"unit": "kWh", "value": 16.058, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (54, 14, 2, '2026-10-18 19:58:46.284518+00', 21.411, 20.420, 231.10, 100.20, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 21.411, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (55, 15, 3, '2026-10-19 22:53:46.284518+00', 3.493, 45.510, 229.20, 154.00, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 5.127, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (56, 15, 3, '2026-10-19 22:58:46.284518+00', 1.874, 33.170, 234.60, 45.40, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 10.253, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (57, 15, 3, '2026-10-19 23:03:46.284518+00', 4.127, 29.070, 233.80, 53.80, 26.20, '{"sampledValue": [{"unit": "kWh", "value": 15.38, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (58, 16, 2, '2026-10-19 23:48:36.284518+00', 1.244, 17.580, 229.20, 45.30, 30.00, '{"sampledValue": [{"unit": "kWh", "value": 1.244, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (59, 16, 2, '2026-10-19 23:53:26.284518+00', 2.488, 15.420, 231.80, 160.30, 39.40, '{"sampledValue": [{"unit": "kWh", "value": 2.488, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (60, 16, 2, '2026-10-19 23:58:16.284518+00', 3.732, 21.320, 232.70, 151.20, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 3.732, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (61, 16, 2, '2026-10-20 00:03:06.284518+00', 4.975, 14.560, 229.30, 161.10, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 4.975, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (62, 16, 2, '2026-10-20 00:07:56.284518+00', 6.219, 17.130, 234.40, 145.30, 33.00, '{"sampledValue": [{"unit": "kWh", "value": 6.219, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (63, 17, 1, '2026-10-20 13:56:34.284518+00', 16.246, 146.950, 231.00, 140.10, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 16.246, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (64, 17, 1, '2026-10-20 14:11:22.284518+00', 32.492, 139.550, 230.20, 146.50, 33.70, '{"sampledValue": [{"unit": "kWh", "value": 32.492, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (65, 17, 1, '2026-10-20 14:26:10.284518+00', 48.738, 146.420, 231.30, 129.40, 25.10, '{"sampledValue": [{"unit": "kWh", "value": 48.738, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (66, 17, 1, '2026-10-20 14:40:58.284518+00', 64.984, 111.470, 233.50, 166.10, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 64.984, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (67, 18, 4, '2026-10-19 17:23:16.284518+00', 26.093, 108.300, 233.70, 85.80, 37.40, '{"sampledValue": [{"unit": "kWh", "value": 26.093, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (68, 18, 4, '2026-10-19 17:39:46.284518+00', 52.185, 109.890, 230.90, 35.50, 37.30, '{"sampledValue": [{"unit": "kWh", "value": 52.185, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (69, 18, 4, '2026-10-19 17:56:16.284518+00', 78.278, 86.850, 230.20, 107.80, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 78.278, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (70, 19, 3, '2026-10-21 08:05:46.284518+00', 3.362, 37.250, 230.60, 120.00, 36.10, '{"sampledValue": [{"unit": "kWh", "value": 3.362, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (71, 19, 3, '2026-10-21 08:17:46.284518+00', 6.724, 38.250, 231.90, 174.80, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 6.724, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (72, 19, 3, '2026-10-21 08:29:46.284518+00', 10.087, 44.450, 229.50, 156.30, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 10.087, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (73, 20, 2, '2026-10-21 14:53:34.284518+00', 1.732, 12.120, 229.90, 132.10, 30.10, '{"sampledValue": [{"unit": "kWh", "value": 1.732, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (74, 20, 2, '2026-10-21 15:12:22.284518+00', 3.463, 20.280, 234.50, 130.50, 29.80, '{"sampledValue": [{"unit": "kWh", "value": 3.463, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (75, 20, 2, '2026-10-21 15:31:10.284518+00', 5.195, 14.760, 234.00, 159.40, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 5.195, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (76, 20, 2, '2026-10-21 15:49:58.284518+00', 6.926, 17.500, 233.30, 118.10, 26.30, '{"sampledValue": [{"unit": "kWh", "value": 6.926, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (77, 21, 3, '2026-10-20 22:16:22.284518+00', 1.430, 33.010, 229.00, 139.90, 30.00, '{"sampledValue": [{"unit": "kWh", "value": 1.43, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (78, 21, 3, '2026-10-20 22:20:58.284518+00', 2.861, 44.190, 232.40, 145.80, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 2.861, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (79, 21, 3, '2026-10-20 22:25:34.284518+00', 4.291, 37.270, 233.00, 61.70, 39.40, '{"sampledValue": [{"unit": "kWh", "value": 4.291, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (80, 21, 3, '2026-10-20 22:30:10.284518+00', 5.722, 38.950, 228.60, 174.80, 26.30, '{"sampledValue": [{"unit": "kWh", "value": 5.722, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (81, 22, 1, '2026-10-20 22:44:31.284518+00', 5.622, 97.230, 230.50, 40.90, 36.80, '{"sampledValue": [{"unit": "kWh", "value": 5.622, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (82, 22, 1, '2026-10-20 22:49:16.284518+00', 11.243, 134.210, 233.80, 49.90, 40.50, '{"sampledValue": [{"unit": "kWh", "value": 11.243, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (83, 22, 1, '2026-10-20 22:54:01.284518+00', 16.865, 104.200, 232.70, 90.90, 27.70, '{"sampledValue": [{"unit": "kWh", "value": 16.865, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (84, 23, 3, '2026-10-20 20:10:36.284518+00', 7.553, 29.810, 232.80, 61.60, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 7.553, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (85, 23, 3, '2026-10-20 20:26:26.284518+00', 15.105, 31.060, 228.30, 133.60, 25.30, '{"sampledValue": [{"unit": "kWh", "value": 15.105, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (86, 23, 3, '2026-10-20 20:42:16.284518+00', 22.658, 48.710, 234.50, 90.00, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 22.658, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (87, 23, 3, '2026-10-20 20:58:06.284518+00', 30.211, 27.860, 230.70, 126.20, 26.10, '{"sampledValue": [{"unit": "kWh", "value": 30.211, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (88, 23, 3, '2026-10-20 21:13:56.284518+00', 37.763, 41.860, 229.60, 37.80, 38.80, '{"sampledValue": [{"unit": "kWh", "value": 37.763, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (89, 24, 2, '2026-10-22 12:28:31.284518+00', 1.797, 15.670, 232.30, 109.50, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 1.797, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (90, 24, 2, '2026-10-22 12:36:16.284518+00', 3.594, 12.810, 231.90, 47.50, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 3.594, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (91, 24, 2, '2026-10-22 12:44:01.284518+00', 5.390, 20.480, 232.80, 105.70, 32.10, '{"sampledValue": [{"unit": "kWh", "value": 5.39, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (92, 25, 4, '2026-10-22 11:01:58.284518+00', 8.117, 100.690, 232.30, 68.10, 35.60, '{"sampledValue": [{"unit": "kWh", "value": 8.117, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (93, 25, 4, '2026-10-22 11:12:10.284518+00', 16.234, 97.380, 233.40, 147.50, 29.50, '{"sampledValue": [{"unit": "kWh", "value": 16.234, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (94, 25, 4, '2026-10-22 11:22:22.284518+00', 24.351, 116.940, 231.40, 178.80, 31.00, '{"sampledValue": [{"unit": "kWh", "value": 24.351, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (95, 25, 4, '2026-10-22 11:32:34.284518+00', 32.468, 93.340, 233.90, 38.50, 40.30, '{"sampledValue": [{"unit": "kWh", "value": 32.468, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (96, 26, 3, '2026-10-21 19:02:31.284518+00', 7.994, 41.470, 230.40, 51.90, 27.40, '{"sampledValue": [{"unit": "kWh", "value": 7.994, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (97, 26, 3, '2026-10-21 19:21:16.284518+00', 15.987, 32.060, 233.70, 168.60, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 15.987, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (98, 26, 3, '2026-10-21 19:40:01.284518+00', 23.980, 36.700, 233.50, 82.70, 36.70, '{"sampledValue": [{"unit": "kWh", "value": 23.98, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (99, 27, 1, '2026-10-22 09:28:46.284518+00', 4.694, 142.740, 232.30, 134.30, 30.40, '{"sampledValue": [{"unit": "kWh", "value": 4.694, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (100, 27, 1, '2026-10-22 09:32:46.284518+00', 9.389, 135.890, 233.90, 91.80, 40.40, '{"sampledValue": [{"unit": "kWh", "value": 9.389, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (101, 27, 1, '2026-10-22 09:36:46.284518+00', 14.083, 118.400, 230.00, 174.20, 32.30, '{"sampledValue": [{"unit": "kWh", "value": 14.083, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (102, 28, 3, '2026-10-21 21:21:34.284518+00', 1.781, 47.870, 230.60, 174.20, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 1.781, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (103, 28, 3, '2026-10-21 21:24:22.284518+00', 3.563, 42.150, 229.90, 150.70, 25.00, '{"sampledValue": [{"unit": "kWh", "value": 3.563, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (104, 28, 3, '2026-10-21 21:27:10.284518+00', 5.344, 34.200, 228.40, 66.70, 39.60, '{"sampledValue": [{"unit": "kWh", "value": 5.344, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (105, 28, 3, '2026-10-21 21:29:58.284518+00', 7.126, 31.650, 231.90, 173.90, 24.70, '{"sampledValue": [{"unit": "kWh", "value": 7.126, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (106, 29, 3, '2026-10-23 03:33:36.284518+00', 1.446, 28.980, 230.50, 73.20, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 1.446, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (107, 29, 3, '2026-10-23 03:46:26.284518+00', 2.892, 40.150, 228.50, 35.90, 28.20, '{"sampledValue": [{"unit": "kWh", "value": 2.892, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (108, 29, 3, '2026-10-23 03:59:16.284518+00', 4.338, 30.850, 233.20, 94.70, 41.00, '{"sampledValue": [{"unit": "kWh", "value": 4.338, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (109, 29, 3, '2026-10-23 04:12:06.284518+00', 5.785, 31.880, 234.00, 35.30, 30.70, '{"sampledValue": [{"unit": "kWh", "value": 5.785, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (110, 29, 3, '2026-10-23 04:24:56.284518+00', 7.231, 28.540, 234.40, 116.30, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 7.231, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (111, 30, 4, '2026-10-23 15:25:11.998804+00', 4.209, 106.180, 229.40, 126.20, 27.90, '{"sampledValue": [{"unit": "kWh", "value": 4.209, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (112, 30, 4, '2026-10-23 15:30:37.713089+00', 8.419, 70.970, 229.10, 72.60, 28.40, '{"sampledValue": [{"unit": "kWh", "value": 8.419, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (113, 30, 4, '2026-10-23 15:36:03.427375+00', 12.628, 82.280, 229.90, 107.00, 29.90, '{"sampledValue": [{"unit": "kWh", "value": 12.628, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (114, 30, 4, '2026-10-23 15:41:29.141661+00', 16.837, 108.590, 228.90, 151.30, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 16.837, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (115, 30, 4, '2026-10-23 15:46:54.855947+00', 21.046, 100.440, 233.50, 91.20, 32.80, '{"sampledValue": [{"unit": "kWh", "value": 21.046, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (116, 30, 4, '2026-10-23 15:52:20.570232+00', 25.256, 76.220, 234.80, 103.20, 24.60, '{"sampledValue": [{"unit": "kWh", "value": 25.256, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (117, 31, 3, '2026-10-23 00:11:16.284518+00', 7.282, 29.410, 235.00, 136.00, 39.70, '{"sampledValue": [{"unit": "kWh", "value": 7.282, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (118, 31, 3, '2026-10-23 00:33:46.284518+00', 14.564, 35.020, 229.90, 71.20, 34.60, '{"sampledValue": [{"unit": "kWh", "value": 14.564, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (119, 31, 3, '2026-10-23 00:56:16.284518+00', 21.846, 38.890, 228.10, 89.10, 26.30, '{"sampledValue": [{"unit": "kWh", "value": 21.846, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (120, 32, 1, '2026-10-23 13:30:46.284518+00', 22.861, 134.860, 230.70, 140.10, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 22.861, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (121, 32, 1, '2026-10-23 13:44:46.284518+00', 45.722, 124.450, 231.00, 102.60, 36.00, '{"sampledValue": [{"unit": "kWh", "value": 45.722, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (122, 32, 1, '2026-10-23 13:58:46.284518+00', 68.582, 105.430, 233.10, 36.80, 29.10, '{"sampledValue": [{"unit": "kWh", "value": 68.582, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (123, 32, 1, '2026-10-23 14:12:46.284518+00', 91.443, 143.540, 230.30, 132.70, 25.90, '{"sampledValue": [{"unit": "kWh", "value": 91.443, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (124, 32, 1, '2026-10-23 14:26:46.284518+00', 114.304, 94.720, 230.40, 78.60, 32.80, '{"sampledValue": [{"unit": "kWh", "value": 114.304, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (125, 33, 3, '2026-10-23 19:39:54.855947+00', 0.592, 28.050, 233.00, 174.40, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 0.592, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (126, 33, 3, '2026-10-23 19:44:03.427375+00', 1.184, 37.570, 231.40, 107.60, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 1.184, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (127, 33, 3, '2026-10-23 19:48:11.998804+00', 1.776, 40.700, 230.30, 148.00, 24.00, '{"sampledValue": [{"unit": "kWh", "value": 1.776, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (128, 33, 3, '2026-10-23 19:52:20.570232+00', 2.369, 44.610, 228.80, 107.80, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 2.369, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (129, 33, 3, '2026-10-23 19:56:29.141661+00', 2.961, 45.620, 228.80, 108.10, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 2.961, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (130, 33, 3, '2026-10-23 20:00:37.713089+00', 3.553, 35.200, 232.90, 43.20, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 3.553, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (131, 34, 2, '2026-10-24 07:36:56.284518+00', 2.052, 20.270, 234.30, 97.50, 39.90, '{"sampledValue": [{"unit": "kWh", "value": 2.052, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (132, 34, 2, '2026-10-24 07:51:06.284518+00', 4.104, 20.470, 229.00, 40.60, 34.10, '{"sampledValue": [{"unit": "kWh", "value": 4.104, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (133, 34, 2, '2026-10-24 08:05:16.284518+00', 6.156, 19.850, 229.60, 104.30, 32.10, '{"sampledValue": [{"unit": "kWh", "value": 6.156, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (134, 34, 2, '2026-10-24 08:19:26.284518+00', 8.208, 17.740, 230.00, 58.60, 32.70, '{"sampledValue": [{"unit": "kWh", "value": 8.208, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (135, 34, 2, '2026-10-24 08:33:36.284518+00', 10.260, 18.550, 230.60, 172.90, 39.20, '{"sampledValue": [{"unit": "kWh", "value": 10.26, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (136, 35, 3, '2026-10-23 18:43:01.284518+00', 1.448, 37.540, 234.00, 131.20, 26.90, '{"sampledValue": [{"unit": "kWh", "value": 1.448, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (137, 35, 3, '2026-10-23 18:47:16.284518+00', 2.897, 47.410, 233.60, 120.80, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 2.897, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (138, 35, 3, '2026-10-23 18:51:31.284518+00', 4.345, 30.400, 228.90, 72.80, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 4.345, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (139, 36, 1, '2026-10-23 17:45:16.284518+00', 10.460, 118.590, 233.00, 72.00, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 10.46, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (140, 36, 1, '2026-10-23 17:54:46.284518+00', 20.919, 85.180, 230.70, 84.20, 33.70, '{"sampledValue": [{"unit": "kWh", "value": 20.919, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (141, 36, 1, '2026-10-23 18:04:16.284518+00', 31.379, 127.070, 233.10, 124.00, 39.20, '{"sampledValue": [{"unit": "kWh", "value": 31.379, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (142, 37, 1, '2026-10-25 09:23:06.284518+00', 10.889, 114.540, 229.90, 106.50, 35.50, '{"sampledValue": [{"unit": "kWh", "value": 10.889, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (143, 37, 1, '2026-10-25 09:32:26.284518+00', 21.778, 139.780, 232.20, 46.00, 34.60, '{"sampledValue": [{"unit": "kWh", "value": 21.778, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (144, 37, 1, '2026-10-25 09:41:46.284518+00', 32.667, 118.380, 228.10, 59.80, 25.70, '{"sampledValue": [{"unit": "kWh", "value": 32.667, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (145, 37, 1, '2026-10-25 09:51:06.284518+00', 43.556, 134.200, 232.50, 137.50, 34.60, '{"sampledValue": [{"unit": "kWh", "value": 43.556, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (146, 37, 1, '2026-10-25 10:00:26.284518+00', 54.445, 127.680, 231.00, 112.00, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 54.445, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (147, 38, 3, '2026-10-25 03:58:16.284518+00', 2.996, 35.760, 235.00, 123.30, 41.40, '{"sampledValue": [{"unit": "kWh", "value": 2.996, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (148, 38, 3, '2026-10-25 04:06:46.284518+00', 5.992, 38.090, 228.10, 175.10, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 5.992, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (149, 38, 3, '2026-10-25 04:15:16.284518+00', 8.988, 38.580, 228.30, 93.40, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 8.988, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (150, 39, 3, '2026-10-24 17:40:20.570232+00', 1.265, 44.010, 232.50, 159.80, 32.20, '{"sampledValue": [{"unit": "kWh", "value": 1.265, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (151, 39, 3, '2026-10-24 17:51:54.855947+00', 2.529, 28.740, 230.60, 157.50, 38.30, '{"sampledValue": [{"unit": "kWh", "value": 2.529, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (152, 39, 3, '2026-10-24 18:03:29.141661+00', 3.794, 33.280, 234.20, 110.90, 39.50, '{"sampledValue": [{"unit": "kWh", "value": 3.794, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (153, 39, 3, '2026-10-24 18:15:03.427375+00', 5.059, 42.280, 231.50, 34.80, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 5.059, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (154, 39, 3, '2026-10-24 18:26:37.713089+00', 6.324, 43.270, 228.50, 130.40, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 6.324, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (155, 39, 3, '2026-10-24 18:38:11.998804+00', 7.588, 30.750, 234.70, 141.30, 24.50, '{"sampledValue": [{"unit": "kWh", "value": 7.588, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (156, 40, 3, '2026-10-25 05:47:37.713089+00', 1.286, 30.520, 228.60, 149.70, 29.10, '{"sampledValue": [{"unit": "kWh", "value": 1.286, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (157, 40, 3, '2026-10-25 05:52:29.141661+00', 2.571, 42.480, 230.80, 138.40, 35.80, '{"sampledValue": [{"unit": "kWh", "value": 2.571, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (158, 40, 3, '2026-10-25 05:57:20.570232+00', 3.857, 32.550, 229.20, 44.40, 28.40, '{"sampledValue": [{"unit": "kWh", "value": 3.857, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (159, 40, 3, '2026-10-25 06:02:11.998804+00', 5.142, 45.540, 230.60, 44.30, 26.00, '{"sampledValue": [{"unit": "kWh", "value": 5.142, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (160, 40, 3, '2026-10-25 06:07:03.427375+00', 6.428, 29.740, 232.60, 173.80, 24.40, '{"sampledValue": [{"unit": "kWh", "value": 6.428, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (161, 40, 3, '2026-10-25 06:11:54.855947+00', 7.713, 36.880, 234.40, 141.90, 29.10, '{"sampledValue": [{"unit": "kWh", "value": 7.713, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (162, 41, 4, '2026-10-25 21:26:20.570232+00', 11.824, 114.890, 231.80, 39.50, 38.10, '{"sampledValue": [{"unit": "kWh", "value": 11.824, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (163, 41, 4, '2026-10-25 21:34:54.855947+00', 23.647, 81.270, 233.90, 116.40, 40.60, '{"sampledValue": [{"unit": "kWh", "value": 23.647, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (164, 41, 4, '2026-10-25 21:43:29.141661+00', 35.471, 113.910, 233.60, 75.90, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 35.471, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (165, 41, 4, '2026-10-25 21:52:03.427375+00', 47.294, 80.620, 231.50, 164.00, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 47.294, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (166, 41, 4, '2026-10-25 22:00:37.713089+00', 59.118, 74.680, 231.50, 157.30, 32.90, '{"sampledValue": [{"unit": "kWh", "value": 59.118, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (167, 41, 4, '2026-10-25 22:09:11.998804+00', 70.941, 109.670, 229.30, 145.90, 37.10, '{"sampledValue": [{"unit": "kWh", "value": 70.941, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (168, 42, 2, '2026-10-26 04:27:54.855947+00', 0.504, 12.150, 233.30, 80.30, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 0.504, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (169, 42, 2, '2026-10-26 04:33:03.427375+00', 1.009, 18.410, 229.60, 49.20, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 1.009, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (170, 42, 2, '2026-10-26 04:38:11.998804+00', 1.513, 20.150, 233.20, 34.30, 28.10, '{"sampledValue": [{"unit": "kWh", "value": 1.513, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (171, 42, 2, '2026-10-26 04:43:20.570232+00', 2.017, 19.740, 228.70, 158.30, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 2.017, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (172, 42, 2, '2026-10-26 04:48:29.141661+00', 2.521, 15.700, 229.10, 104.40, 41.90, '{"sampledValue": [{"unit": "kWh", "value": 2.521, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (173, 42, 2, '2026-10-26 04:53:37.713089+00', 3.026, 20.460, 228.40, 84.90, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 3.026, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (174, 43, 4, '2026-10-26 07:58:26.284518+00', 19.471, 70.550, 234.00, 48.80, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 19.471, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (175, 43, 4, '2026-10-26 08:13:06.284518+00', 38.943, 71.780, 231.80, 173.70, 38.60, '{"sampledValue": [{"unit": "kWh", "value": 38.943, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (176, 43, 4, '2026-10-26 08:27:46.284518+00', 58.414, 91.780, 233.70, 65.00, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 58.414, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (177, 43, 4, '2026-10-26 08:42:26.284518+00', 77.885, 76.110, 231.90, 104.60, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 77.885, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (178, 43, 4, '2026-10-26 08:57:06.284518+00', 97.357, 89.480, 234.20, 156.80, 39.80, '{"sampledValue": [{"unit": "kWh", "value": 97.357, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (179, 44, 1, '2026-10-26 01:27:58.284518+00', 15.897, 116.070, 233.40, 34.80, 30.50, '{"sampledValue": [{"unit": "kWh", "value": 15.897, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (180, 44, 1, '2026-10-26 01:42:10.284518+00', 31.795, 104.430, 230.40, 105.50, 30.90, '{"sampledValue": [{"unit": "kWh", "value": 31.795, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (181, 44, 1, '2026-10-26 01:56:22.284518+00', 47.692, 122.660, 233.00, 174.70, 37.70, '{"sampledValue": [{"unit": "kWh", "value": 47.692, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (182, 44, 1, '2026-10-26 02:10:34.284518+00', 63.590, 85.410, 230.00, 80.30, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 63.59, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (183, 45, 1, '2026-10-25 20:43:46.284518+00', 8.851, 104.920, 233.60, 41.80, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 8.851, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (184, 45, 1, '2026-10-25 20:58:46.284518+00', 17.703, 137.940, 229.70, 72.90, 27.30, '{"sampledValue": [{"unit": "kWh", "value": 17.703, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (185, 45, 1, '2026-10-25 21:13:46.284518+00', 26.554, 125.250, 229.30, 65.70, 41.80, '{"sampledValue": [{"unit": "kWh", "value": 26.554, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (186, 46, 2, '2026-10-26 11:53:34.284518+00', 1.902, 17.370, 234.70, 73.90, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 1.902, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (187, 46, 2, '2026-10-26 12:01:22.284518+00', 3.803, 18.690, 228.60, 44.40, 34.60, '{"sampledValue": [{"unit": "kWh", "value": 3.803, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (188, 46, 2, '2026-10-26 12:09:10.284518+00', 5.705, 20.020, 231.20, 134.70, 39.00, '{"sampledValue": [{"unit": "kWh", "value": 5.705, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (189, 46, 2, '2026-10-26 12:16:58.284518+00', 7.606, 21.340, 230.60, 124.10, 30.50, '{"sampledValue": [{"unit": "kWh", "value": 7.606, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (190, 47, 3, '2026-10-25 22:36:10.284518+00', 8.643, 28.610, 229.50, 57.40, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 8.643, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (191, 47, 3, '2026-10-25 22:50:34.284518+00', 17.285, 39.430, 232.60, 171.50, 24.20, '{"sampledValue": [{"unit": "kWh", "value": 17.285, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (192, 47, 3, '2026-10-25 23:04:58.284518+00', 25.928, 46.410, 228.30, 32.00, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 25.928, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (193, 47, 3, '2026-10-25 23:19:22.284518+00', 34.570, 35.180, 232.80, 177.90, 32.20, '{"sampledValue": [{"unit": "kWh", "value": 34.57, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (194, 48, 2, '2026-10-27 11:33:31.284518+00', 3.789, 17.410, 233.00, 135.00, 29.30, '{"sampledValue": [{"unit": "kWh", "value": 3.789, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (195, 48, 2, '2026-10-27 11:55:16.284518+00', 7.578, 18.030, 233.90, 177.00, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 7.578, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (196, 48, 2, '2026-10-27 12:17:01.284518+00', 11.367, 21.200, 231.80, 46.00, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 11.367, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (197, 49, 4, '2026-10-27 07:02:46.284518+00', 8.448, 86.850, 228.80, 119.30, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 8.448, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (198, 49, 4, '2026-10-27 07:10:46.284518+00', 16.895, 78.250, 230.30, 89.80, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 16.895, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (199, 49, 4, '2026-10-27 07:18:46.284518+00', 25.343, 85.310, 234.90, 63.00, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 25.343, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (200, 50, 1, '2026-10-27 00:17:16.284518+00', 1.380, 133.950, 233.60, 118.30, 24.50, '{"sampledValue": [{"unit": "kWh", "value": 1.38, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (201, 50, 1, '2026-10-27 00:23:46.284518+00', 2.760, 117.150, 233.00, 144.00, 25.90, '{"sampledValue": [{"unit": "kWh", "value": 2.76, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (202, 50, 1, '2026-10-27 00:30:16.284518+00', 4.139, 98.150, 229.50, 124.00, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 4.139, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (203, 51, 1, '2026-10-26 19:34:46.284518+00', 17.021, 138.010, 230.10, 152.50, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 17.021, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (204, 51, 1, '2026-10-26 19:43:46.284518+00', 34.041, 125.050, 231.50, 87.10, 41.00, '{"sampledValue": [{"unit": "kWh", "value": 34.041, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (205, 51, 1, '2026-10-26 19:52:46.284518+00', 51.062, 93.870, 228.60, 57.20, 35.30, '{"sampledValue": [{"unit": "kWh", "value": 51.062, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (206, 51, 1, '2026-10-26 20:01:46.284518+00', 68.082, 139.580, 229.90, 164.10, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 68.082, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (207, 52, 1, '2026-10-27 01:01:26.284518+00', 14.948, 135.060, 231.50, 61.50, 31.60, '{"sampledValue": [{"unit": "kWh", "value": 14.948, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (208, 52, 1, '2026-10-27 01:11:06.284518+00', 29.896, 101.400, 229.50, 34.10, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 29.896, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (209, 52, 1, '2026-10-27 01:20:46.284518+00', 44.844, 127.580, 234.40, 69.90, 38.70, '{"sampledValue": [{"unit": "kWh", "value": 44.844, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (210, 52, 1, '2026-10-27 01:30:26.284518+00', 59.793, 143.160, 232.80, 154.90, 40.70, '{"sampledValue": [{"unit": "kWh", "value": 59.793, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (211, 52, 1, '2026-10-27 01:40:06.284518+00', 74.741, 110.750, 234.90, 59.20, 24.30, '{"sampledValue": [{"unit": "kWh", "value": 74.741, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (212, 53, 3, '2026-10-27 00:18:46.284518+00', 1.183, 38.670, 234.90, 97.40, 37.40, '{"sampledValue": [{"unit": "kWh", "value": 1.183, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (213, 53, 3, '2026-10-27 00:32:46.284518+00', 2.367, 47.110, 229.30, 168.90, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 2.367, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (214, 53, 3, '2026-10-27 00:46:46.284518+00', 3.550, 33.120, 228.00, 67.60, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 3.55, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (215, 53, 3, '2026-10-27 01:00:46.284518+00', 4.733, 33.270, 229.70, 122.90, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 4.733, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (216, 53, 3, '2026-10-27 01:14:46.284518+00', 5.917, 34.030, 230.30, 158.90, 38.00, '{"sampledValue": [{"unit": "kWh", "value": 5.917, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (217, 54, 4, '2026-10-27 14:01:16.284518+00', 1.795, 117.030, 230.70, 104.30, 26.20, '{"sampledValue": [{"unit": "kWh", "value": 1.795, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (218, 54, 4, '2026-10-27 14:15:46.284518+00', 3.591, 93.840, 233.40, 114.60, 29.40, '{"sampledValue": [{"unit": "kWh", "value": 3.591, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (219, 54, 4, '2026-10-27 14:30:16.284518+00', 5.386, 109.920, 228.50, 40.90, 30.60, '{"sampledValue": [{"unit": "kWh", "value": 5.386, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (220, 54, 4, '2026-10-27 14:44:46.284518+00', 7.181, 102.790, 232.70, 133.60, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 7.181, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (221, 54, 4, '2026-10-27 14:59:16.284518+00', 8.977, 74.000, 228.40, 44.30, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 8.977, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (222, 55, 2, '2026-10-28 08:56:46.284518+00', 3.199, 14.260, 232.70, 159.40, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 3.199, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (223, 55, 2, '2026-10-28 09:07:46.284518+00', 6.398, 16.110, 230.40, 136.90, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 6.398, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (224, 55, 2, '2026-10-28 09:18:46.284518+00', 9.597, 16.150, 234.00, 64.50, 25.70, '{"sampledValue": [{"unit": "kWh", "value": 9.597, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (225, 55, 2, '2026-10-28 09:29:46.284518+00', 12.796, 17.420, 233.20, 32.50, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 12.796, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (226, 56, 2, '2026-10-27 17:23:46.284518+00', 3.738, 13.660, 232.50, 94.40, 30.00, '{"sampledValue": [{"unit": "kWh", "value": 3.738, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (227, 56, 2, '2026-10-27 17:38:46.284518+00', 7.475, 20.180, 233.80, 55.20, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 7.475, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (228, 56, 2, '2026-10-27 17:53:46.284518+00', 11.213, 20.840, 231.70, 51.50, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 11.213, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (229, 56, 2, '2026-10-27 18:08:46.284518+00', 14.951, 18.330, 234.70, 77.60, 33.40, '{"sampledValue": [{"unit": "kWh", "value": 14.951, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (230, 56, 2, '2026-10-27 18:23:46.284518+00', 18.688, 20.330, 230.60, 77.80, 31.40, '{"sampledValue": [{"unit": "kWh", "value": 18.688, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (231, 57, 2, '2026-10-28 15:11:16.284518+00', 2.507, 17.660, 228.10, 44.10, 27.40, '{"sampledValue": [{"unit": "kWh", "value": 2.507, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (232, 57, 2, '2026-10-28 15:20:46.284518+00', 5.015, 13.140, 228.70, 86.00, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 5.015, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (233, 57, 2, '2026-10-28 15:30:16.284518+00', 7.522, 12.200, 228.60, 45.90, 26.50, '{"sampledValue": [{"unit": "kWh", "value": 7.522, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (234, 57, 2, '2026-10-28 15:39:46.284518+00', 10.029, 14.730, 230.40, 122.40, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 10.029, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (235, 57, 2, '2026-10-28 15:49:16.284518+00', 12.537, 13.630, 230.90, 91.60, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 12.537, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (236, 58, 1, '2026-10-28 17:30:16.284518+00', 17.296, 127.210, 229.60, 53.80, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 17.296, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (237, 58, 1, '2026-10-28 17:39:46.284518+00', 34.592, 110.600, 229.70, 150.30, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 34.592, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (238, 58, 1, '2026-10-28 17:49:16.284518+00', 51.888, 145.070, 232.60, 34.00, 37.20, '{"sampledValue": [{"unit": "kWh", "value": 51.888, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (239, 58, 1, '2026-10-28 17:58:46.284518+00', 69.184, 140.710, 228.00, 80.70, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 69.184, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (240, 58, 1, '2026-10-28 18:08:16.284518+00', 86.480, 120.170, 233.30, 127.20, 38.80, '{"sampledValue": [{"unit": "kWh", "value": 86.48, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (241, 59, 4, '2026-10-29 08:11:46.284518+00', 4.899, 107.860, 231.20, 94.00, 39.90, '{"sampledValue": [{"unit": "kWh", "value": 4.899, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (242, 59, 4, '2026-10-29 08:24:46.284518+00', 9.798, 98.400, 230.80, 60.50, 40.40, '{"sampledValue": [{"unit": "kWh", "value": 9.798, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (243, 59, 4, '2026-10-29 08:37:46.284518+00', 14.697, 117.030, 230.20, 101.70, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 14.697, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (244, 59, 4, '2026-10-29 08:50:46.284518+00', 19.596, 116.740, 233.60, 143.20, 32.60, '{"sampledValue": [{"unit": "kWh", "value": 19.596, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (245, 59, 4, '2026-10-29 09:03:46.284518+00', 24.495, 109.780, 233.60, 56.60, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 24.495, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (246, 59, 4, '2026-10-29 09:16:46.284518+00', 29.394, 93.140, 231.80, 63.80, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 29.394, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (247, 60, 1, '2026-10-29 02:47:01.284518+00', 25.500, 144.180, 231.10, 56.30, 29.40, '{"sampledValue": [{"unit": "kWh", "value": 25.5, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (248, 60, 1, '2026-10-29 03:06:16.284518+00', 51.000, 138.160, 228.00, 48.70, 35.50, '{"sampledValue": [{"unit": "kWh", "value": 51.0, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (249, 60, 1, '2026-10-29 03:25:31.284518+00', 76.500, 95.720, 234.70, 67.00, 33.40, '{"sampledValue": [{"unit": "kWh", "value": 76.5, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (250, 61, 1, '2026-10-29 12:30:31.284518+00', 24.517, 97.030, 231.70, 79.80, 35.70, '{"sampledValue": [{"unit": "kWh", "value": 24.517, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (251, 61, 1, '2026-10-29 12:42:16.284518+00', 49.033, 90.640, 233.80, 155.20, 32.10, '{"sampledValue": [{"unit": "kWh", "value": 49.033, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (252, 61, 1, '2026-10-29 12:54:01.284518+00', 73.549, 97.770, 233.60, 147.20, 26.70, '{"sampledValue": [{"unit": "kWh", "value": 73.549, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (253, 62, 3, '2026-10-28 20:31:34.284518+00', 1.163, 41.200, 231.30, 31.90, 38.10, '{"sampledValue": [{"unit": "kWh", "value": 1.163, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (254, 62, 3, '2026-10-28 20:49:22.284518+00', 2.326, 44.540, 234.40, 80.30, 31.90, '{"sampledValue": [{"unit": "kWh", "value": 2.326, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (255, 62, 3, '2026-10-28 21:07:10.284518+00', 3.488, 42.430, 233.80, 86.50, 27.30, '{"sampledValue": [{"unit": "kWh", "value": 3.488, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (256, 62, 3, '2026-10-28 21:24:58.284518+00', 4.651, 43.310, 232.90, 81.30, 32.60, '{"sampledValue": [{"unit": "kWh", "value": 4.651, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (257, 63, 4, '2026-10-30 09:19:46.284518+00', 14.416, 96.070, 229.50, 120.70, 28.80, '{"sampledValue": [{"unit": "kWh", "value": 14.416, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (258, 63, 4, '2026-10-30 09:31:46.284518+00', 28.832, 86.260, 232.30, 170.70, 36.70, '{"sampledValue": [{"unit": "kWh", "value": 28.832, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (259, 63, 4, '2026-10-30 09:43:46.284518+00', 43.248, 91.950, 232.00, 108.20, 35.80, '{"sampledValue": [{"unit": "kWh", "value": 43.248, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (260, 63, 4, '2026-10-30 09:55:46.284518+00', 57.663, 109.560, 232.10, 158.90, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 57.663, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (261, 63, 4, '2026-10-30 10:07:46.284518+00', 72.079, 102.540, 228.30, 69.30, 29.70, '{"sampledValue": [{"unit": "kWh", "value": 72.079, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (262, 64, 4, '2026-10-30 00:44:56.284518+00', 8.378, 82.210, 229.20, 112.30, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 8.378, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (263, 64, 4, '2026-10-30 00:59:06.284518+00', 16.755, 81.640, 233.50, 57.70, 32.50, '{"sampledValue": [{"unit": "kWh", "value": 16.755, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (264, 64, 4, '2026-10-30 01:13:16.284518+00', 25.133, 91.160, 231.40, 177.80, 32.60, '{"sampledValue": [{"unit": "kWh", "value": 25.133, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (265, 64, 4, '2026-10-30 01:27:26.284518+00', 33.511, 83.300, 231.50, 111.10, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 33.511, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (266, 64, 4, '2026-10-30 01:41:36.284518+00', 41.888, 93.860, 231.40, 167.00, 29.30, '{"sampledValue": [{"unit": "kWh", "value": 41.888, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (267, 65, 1, '2026-10-30 13:55:06.284518+00', 6.493, 131.270, 231.40, 30.10, 34.10, '{"sampledValue": [{"unit": "kWh", "value": 6.493, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (268, 65, 1, '2026-10-30 14:00:26.284518+00', 12.987, 108.360, 231.00, 65.00, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 12.987, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (269, 65, 1, '2026-10-30 14:05:46.284518+00', 19.480, 130.620, 234.10, 148.10, 29.70, '{"sampledValue": [{"unit": "kWh", "value": 19.48, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (270, 65, 1, '2026-10-30 14:11:06.284518+00', 25.973, 93.490, 231.70, 88.50, 40.80, '{"sampledValue": [{"unit": "kWh", "value": 25.973, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (271, 65, 1, '2026-10-30 14:16:26.284518+00', 32.467, 143.020, 231.40, 152.90, 38.80, '{"sampledValue": [{"unit": "kWh", "value": 32.467, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (272, 66, 2, '2026-10-30 18:01:46.284518+00', 1.641, 12.580, 233.20, 70.30, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 1.641, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (273, 66, 2, '2026-10-30 18:12:46.284518+00', 3.281, 15.090, 228.40, 96.20, 37.40, '{"sampledValue": [{"unit": "kWh", "value": 3.281, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (274, 66, 2, '2026-10-30 18:23:46.284518+00', 4.922, 13.430, 232.80, 51.80, 38.90, '{"sampledValue": [{"unit": "kWh", "value": 4.922, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (275, 67, 3, '2026-10-31 09:07:01.284518+00', 8.694, 30.330, 231.60, 77.90, 25.90, '{"sampledValue": [{"unit": "kWh", "value": 8.694, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (276, 67, 3, '2026-10-31 09:22:16.284518+00', 17.389, 43.840, 234.70, 124.10, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 17.389, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (277, 67, 3, '2026-10-31 09:37:31.284518+00', 26.084, 34.610, 228.50, 90.50, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 26.084, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (278, 68, 2, '2026-10-30 22:00:46.284518+00', 5.361, 18.470, 234.60, 178.10, 34.00, '{"sampledValue": [{"unit": "kWh", "value": 5.361, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (279, 68, 2, '2026-10-30 22:18:46.284518+00', 10.722, 21.430, 233.60, 159.30, 41.00, '{"sampledValue": [{"unit": "kWh", "value": 10.722, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (280, 68, 2, '2026-10-30 22:36:46.284518+00', 16.083, 18.040, 230.40, 107.90, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 16.083, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (281, 68, 2, '2026-10-30 22:54:46.284518+00', 21.444, 17.720, 233.60, 47.70, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 21.444, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (282, 69, 1, '2026-10-31 13:04:58.284518+00', 28.301, 102.440, 230.50, 162.40, 33.80, '{"sampledValue": [{"unit": "kWh", "value": 28.301, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (283, 69, 1, '2026-10-31 13:19:10.284518+00', 56.603, 129.470, 233.00, 138.80, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 56.603, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (284, 69, 1, '2026-10-31 13:33:22.284518+00', 84.904, 107.130, 229.20, 172.70, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 84.904, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (285, 69, 1, '2026-10-31 13:47:34.284518+00', 113.206, 140.700, 232.40, 144.30, 24.10, '{"sampledValue": [{"unit": "kWh", "value": 113.206, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (286, 70, 2, '2026-10-30 16:38:46.284518+00', 2.267, 16.800, 231.70, 163.50, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 2.267, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (287, 70, 2, '2026-10-30 16:55:46.284518+00', 4.534, 21.210, 229.80, 172.70, 31.00, '{"sampledValue": [{"unit": "kWh", "value": 4.534, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (288, 70, 2, '2026-10-30 17:12:46.284518+00', 6.801, 13.390, 229.80, 80.80, 40.70, '{"sampledValue": [{"unit": "kWh", "value": 6.801, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (289, 71, 3, '2026-10-31 02:19:26.284518+00', 5.283, 43.610, 230.70, 152.20, 26.00, '{"sampledValue": [{"unit": "kWh", "value": 5.283, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (290, 71, 3, '2026-10-31 02:29:06.284518+00', 10.566, 32.010, 229.30, 32.10, 28.40, '{"sampledValue": [{"unit": "kWh", "value": 10.566, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (291, 71, 3, '2026-10-31 02:38:46.284518+00', 15.850, 43.590, 231.70, 119.60, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 15.85, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (292, 71, 3, '2026-10-31 02:48:26.284518+00', 21.133, 36.050, 230.50, 129.90, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 21.133, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (293, 71, 3, '2026-10-31 02:58:06.284518+00', 26.416, 27.680, 234.40, 111.90, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 26.416, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (294, 72, 1, '2026-10-31 14:39:20.570232+00', 7.107, 108.180, 234.10, 90.60, 32.70, '{"sampledValue": [{"unit": "kWh", "value": 7.107, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (295, 72, 1, '2026-10-31 14:43:54.855947+00', 14.214, 87.560, 230.50, 86.90, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 14.214, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (296, 72, 1, '2026-10-31 14:48:29.141661+00', 21.321, 123.580, 232.00, 97.80, 33.50, '{"sampledValue": [{"unit": "kWh", "value": 21.321, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (297, 72, 1, '2026-10-31 14:53:03.427375+00', 28.428, 94.240, 228.70, 169.90, 24.10, '{"sampledValue": [{"unit": "kWh", "value": 28.428, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (298, 72, 1, '2026-10-31 14:57:37.713089+00', 35.535, 113.110, 234.50, 167.70, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 35.535, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (299, 72, 1, '2026-10-31 15:02:11.998804+00', 42.642, 111.370, 231.20, 134.40, 37.60, '{"sampledValue": [{"unit": "kWh", "value": 42.642, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (300, 73, 4, '2026-10-31 20:49:31.284518+00', 24.156, 80.160, 233.40, 154.60, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 24.156, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (301, 73, 4, '2026-10-31 21:13:16.284518+00', 48.312, 105.660, 234.50, 151.20, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 48.312, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (302, 73, 4, '2026-10-31 21:37:01.284518+00', 72.468, 83.840, 233.80, 118.60, 27.40, '{"sampledValue": [{"unit": "kWh", "value": 72.468, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (303, 74, 1, '2026-11-01 07:12:16.284518+00', 7.437, 134.250, 233.80, 167.70, 27.60, '{"sampledValue": [{"unit": "kWh", "value": 7.437, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (304, 74, 1, '2026-11-01 07:19:46.284518+00', 14.873, 145.230, 229.80, 116.30, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 14.873, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (305, 74, 1, '2026-11-01 07:27:16.284518+00', 22.310, 85.260, 228.70, 47.40, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 22.31, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (306, 75, 3, '2026-11-01 13:35:26.284518+00', 8.556, 30.310, 231.70, 131.60, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 8.556, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (307, 75, 3, '2026-11-01 13:48:06.284518+00', 17.113, 37.910, 229.50, 146.10, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 17.113, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (308, 75, 3, '2026-11-01 14:00:46.284518+00', 25.669, 30.390, 234.00, 130.00, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 25.669, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (309, 75, 3, '2026-11-01 14:13:26.284518+00', 34.226, 44.670, 228.80, 36.60, 41.80, '{"sampledValue": [{"unit": "kWh", "value": 34.226, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (310, 75, 3, '2026-11-01 14:26:06.284518+00', 42.782, 44.710, 232.00, 40.50, 28.70, '{"sampledValue": [{"unit": "kWh", "value": 42.782, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (311, 76, 3, '2026-11-01 02:56:58.284518+00', 1.493, 40.080, 230.90, 103.70, 30.30, '{"sampledValue": [{"unit": "kWh", "value": 1.493, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (312, 76, 3, '2026-11-01 03:15:10.284518+00', 2.987, 45.040, 233.30, 123.30, 31.10, '{"sampledValue": [{"unit": "kWh", "value": 2.987, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (313, 76, 3, '2026-11-01 03:33:22.284518+00', 4.480, 40.840, 230.40, 130.40, 38.60, '{"sampledValue": [{"unit": "kWh", "value": 4.48, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (314, 76, 3, '2026-11-01 03:51:34.284518+00', 5.974, 28.550, 232.50, 168.00, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 5.974, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (315, 77, 2, '2026-10-31 23:46:34.284518+00', 0.719, 18.740, 230.60, 73.80, 35.70, '{"sampledValue": [{"unit": "kWh", "value": 0.719, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (316, 77, 2, '2026-10-31 23:49:22.284518+00', 1.438, 18.240, 233.00, 136.60, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 1.438, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (317, 77, 2, '2026-10-31 23:52:10.284518+00', 2.157, 16.870, 231.90, 111.60, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 2.157, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (318, 77, 2, '2026-10-31 23:54:58.284518+00', 2.876, 16.240, 231.20, 150.60, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 2.876, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (319, 78, 3, '2026-11-01 04:20:58.284518+00', 6.271, 35.820, 228.20, 76.30, 37.00, '{"sampledValue": [{"unit": "kWh", "value": 6.271, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (320, 78, 3, '2026-11-01 04:30:10.284518+00', 12.542, 44.770, 228.90, 66.40, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 12.542, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (321, 78, 3, '2026-11-01 04:39:22.284518+00', 18.814, 47.820, 232.00, 103.50, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 18.814, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (322, 78, 3, '2026-11-01 04:48:34.284518+00', 25.085, 31.080, 229.00, 177.60, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 25.085, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (323, 79, 1, '2026-11-01 21:33:31.284518+00', 17.824, 110.190, 232.40, 77.10, 28.20, '{"sampledValue": [{"unit": "kWh", "value": 17.824, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (324, 79, 1, '2026-11-01 21:42:16.284518+00', 35.648, 143.590, 232.60, 38.90, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 35.648, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (325, 79, 1, '2026-11-01 21:51:01.284518+00', 53.472, 118.070, 234.70, 96.60, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 53.472, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (326, 80, 3, '2026-11-02 14:35:20.570232+00', 4.277, 37.420, 234.70, 119.30, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 4.277, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (327, 80, 3, '2026-11-02 14:48:54.855947+00', 8.554, 30.970, 231.40, 72.60, 37.10, '{"sampledValue": [{"unit": "kWh", "value": 8.554, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (328, 80, 3, '2026-11-02 15:02:29.141661+00', 12.831, 28.070, 231.20, 139.80, 34.20, '{"sampledValue": [{"unit": "kWh", "value": 12.831, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (329, 80, 3, '2026-11-02 15:16:03.427375+00', 17.109, 41.970, 231.90, 178.90, 32.30, '{"sampledValue": [{"unit": "kWh", "value": 17.109, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (330, 80, 3, '2026-11-02 15:29:37.713089+00', 21.386, 41.270, 233.50, 118.30, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 21.386, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (331, 80, 3, '2026-11-02 15:43:11.998804+00', 25.663, 28.390, 231.40, 39.30, 29.50, '{"sampledValue": [{"unit": "kWh", "value": 25.663, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (332, 81, 3, '2026-11-02 10:34:03.427375+00', 4.514, 29.770, 230.70, 100.20, 24.50, '{"sampledValue": [{"unit": "kWh", "value": 4.514, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (333, 81, 3, '2026-11-02 10:43:20.570232+00', 9.029, 41.350, 232.60, 157.20, 29.00, '{"sampledValue": [{"unit": "kWh", "value": 9.029, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (334, 81, 3, '2026-11-02 10:52:37.713089+00', 13.543, 41.520, 231.30, 136.70, 30.30, '{"sampledValue": [{"unit": "kWh", "value": 13.543, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (335, 81, 3, '2026-11-02 11:01:54.855947+00', 18.058, 35.940, 234.30, 96.50, 30.40, '{"sampledValue": [{"unit": "kWh", "value": 18.058, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (336, 81, 3, '2026-11-02 11:11:11.998804+00', 22.572, 39.560, 230.00, 105.40, 37.20, '{"sampledValue": [{"unit": "kWh", "value": 22.572, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (337, 81, 3, '2026-11-02 11:20:29.141661+00', 27.087, 30.740, 233.50, 59.50, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 27.087, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (338, 82, 1, '2026-11-02 00:47:16.284518+00', 37.517, 98.420, 233.30, 70.20, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 37.517, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (339, 82, 1, '2026-11-02 01:06:46.284518+00', 75.034, 113.460, 231.30, 125.90, 37.10, '{"sampledValue": [{"unit": "kWh", "value": 75.034, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (340, 82, 1, '2026-11-02 01:26:16.284518+00', 112.552, 134.300, 233.10, 39.80, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 112.552, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (341, 83, 2, '2026-11-02 02:23:01.284518+00', 4.572, 16.500, 229.40, 88.10, 30.90, '{"sampledValue": [{"unit": "kWh", "value": 4.572, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (342, 83, 2, '2026-11-02 02:38:16.284518+00', 9.143, 18.490, 230.60, 170.70, 24.90, '{"sampledValue": [{"unit": "kWh", "value": 9.143, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (343, 83, 2, '2026-11-02 02:53:31.284518+00', 13.715, 17.730, 229.10, 106.20, 26.90, '{"sampledValue": [{"unit": "kWh", "value": 13.715, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (344, 84, 1, '2026-11-03 06:13:46.284518+00', 10.229, 134.450, 229.30, 155.60, 37.00, '{"sampledValue": [{"unit": "kWh", "value": 10.229, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (345, 84, 1, '2026-11-03 06:25:46.284518+00', 20.457, 125.750, 232.30, 146.40, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 20.457, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (346, 84, 1, '2026-11-03 06:37:46.284518+00', 30.686, 146.700, 235.00, 34.40, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 30.686, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (347, 84, 1, '2026-11-03 06:49:46.284518+00', 40.915, 129.070, 231.10, 149.00, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 40.915, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (348, 84, 1, '2026-11-03 07:01:46.284518+00', 51.144, 115.540, 229.30, 137.60, 30.60, '{"sampledValue": [{"unit": "kWh", "value": 51.144, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (349, 84, 1, '2026-11-03 07:13:46.284518+00', 61.372, 116.100, 229.60, 165.90, 41.90, '{"sampledValue": [{"unit": "kWh", "value": 61.372, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (350, 85, 2, '2026-11-03 11:51:29.141661+00', 2.698, 13.240, 229.60, 77.30, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 2.698, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (351, 85, 2, '2026-11-03 12:03:11.998804+00', 5.395, 14.720, 233.50, 162.20, 39.60, '{"sampledValue": [{"unit": "kWh", "value": 5.395, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (352, 85, 2, '2026-11-03 12:14:54.855947+00', 8.093, 14.090, 232.00, 73.40, 24.10, '{"sampledValue": [{"unit": "kWh", "value": 8.093, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (353, 85, 2, '2026-11-03 12:26:37.713089+00', 10.790, 18.260, 229.30, 174.60, 35.50, '{"sampledValue": [{"unit": "kWh", "value": 10.79, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (354, 85, 2, '2026-11-03 12:38:20.570232+00', 13.488, 18.540, 228.40, 33.80, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 13.488, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (355, 85, 2, '2026-11-03 12:50:03.427375+00', 16.185, 21.520, 233.50, 60.40, 28.80, '{"sampledValue": [{"unit": "kWh", "value": 16.185, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (356, 86, 3, '2026-11-03 12:46:26.284518+00', 6.419, 36.460, 232.70, 114.40, 26.10, '{"sampledValue": [{"unit": "kWh", "value": 6.419, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (357, 86, 3, '2026-11-03 12:58:06.284518+00', 12.839, 41.370, 233.00, 131.90, 25.00, '{"sampledValue": [{"unit": "kWh", "value": 12.839, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (358, 86, 3, '2026-11-03 13:09:46.284518+00', 19.258, 39.890, 230.60, 178.70, 30.20, '{"sampledValue": [{"unit": "kWh", "value": 19.258, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (359, 86, 3, '2026-11-03 13:21:26.284518+00', 25.677, 34.980, 228.50, 51.70, 40.50, '{"sampledValue": [{"unit": "kWh", "value": 25.677, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (360, 86, 3, '2026-11-03 13:33:06.284518+00', 32.097, 41.280, 233.60, 161.40, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 32.097, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (361, 87, 2, '2026-11-03 10:44:34.284518+00', 1.610, 15.880, 234.30, 176.00, 32.30, '{"sampledValue": [{"unit": "kWh", "value": 1.61, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (362, 87, 2, '2026-11-03 10:55:22.284518+00', 3.220, 17.500, 233.30, 46.60, 29.60, '{"sampledValue": [{"unit": "kWh", "value": 3.22, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (363, 87, 2, '2026-11-03 11:06:10.284518+00', 4.830, 12.390, 233.90, 166.00, 30.00, '{"sampledValue": [{"unit": "kWh", "value": 4.83, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (364, 87, 2, '2026-11-03 11:16:58.284518+00', 6.440, 17.670, 233.00, 77.80, 37.20, '{"sampledValue": [{"unit": "kWh", "value": 6.44, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (365, 88, 4, '2026-11-03 00:39:34.284518+00', 5.446, 93.450, 229.60, 142.30, 36.80, '{"sampledValue": [{"unit": "kWh", "value": 5.446, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (366, 88, 4, '2026-11-03 00:54:22.284518+00', 10.893, 109.560, 232.10, 95.60, 29.70, '{"sampledValue": [{"unit": "kWh", "value": 10.893, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (367, 88, 4, '2026-11-03 01:09:10.284518+00', 16.339, 113.270, 233.60, 137.20, 41.80, '{"sampledValue": [{"unit": "kWh", "value": 16.339, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (368, 88, 4, '2026-11-03 01:23:58.284518+00', 21.786, 102.790, 234.30, 67.40, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 21.786, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (369, 89, 3, '2026-11-03 17:17:01.284518+00', 3.785, 43.530, 230.30, 49.30, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 3.785, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (370, 89, 3, '2026-11-03 17:24:16.284518+00', 7.571, 38.760, 234.00, 60.90, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 7.571, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (371, 89, 3, '2026-11-03 17:31:31.284518+00', 11.356, 45.020, 233.90, 109.60, 29.30, '{"sampledValue": [{"unit": "kWh", "value": 11.356, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (372, 90, 3, '2026-11-04 13:12:46.284518+00', 3.652, 33.290, 229.90, 55.50, 28.40, '{"sampledValue": [{"unit": "kWh", "value": 3.652, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (373, 90, 3, '2026-11-04 13:19:46.284518+00', 7.305, 30.960, 234.90, 169.00, 39.50, '{"sampledValue": [{"unit": "kWh", "value": 7.305, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (374, 90, 3, '2026-11-04 13:26:46.284518+00', 10.957, 44.730, 232.70, 112.60, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 10.957, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (375, 90, 3, '2026-11-04 13:33:46.284518+00', 14.610, 46.570, 233.70, 164.50, 25.20, '{"sampledValue": [{"unit": "kWh", "value": 14.61, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (376, 91, 2, '2026-11-03 20:13:01.284518+00', 1.230, 12.760, 230.20, 159.20, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 1.23, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (377, 91, 2, '2026-11-03 20:20:16.284518+00', 2.461, 20.640, 231.00, 64.90, 25.00, '{"sampledValue": [{"unit": "kWh", "value": 2.461, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (378, 91, 2, '2026-11-03 20:27:31.284518+00', 3.691, 16.770, 229.10, 87.00, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 3.691, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (379, 92, 2, '2026-11-04 11:56:46.284518+00', 0.586, 14.160, 229.30, 53.60, 26.00, '{"sampledValue": [{"unit": "kWh", "value": 0.586, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (380, 92, 2, '2026-11-04 12:06:46.284518+00', 1.171, 19.890, 230.80, 47.30, 24.70, '{"sampledValue": [{"unit": "kWh", "value": 1.171, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (381, 92, 2, '2026-11-04 12:16:46.284518+00', 1.757, 13.020, 233.90, 170.40, 32.00, '{"sampledValue": [{"unit": "kWh", "value": 1.757, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (382, 92, 2, '2026-11-04 12:26:46.284518+00', 2.342, 15.410, 233.30, 166.40, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 2.342, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (383, 92, 2, '2026-11-04 12:36:46.284518+00', 2.928, 16.020, 230.00, 82.00, 39.20, '{"sampledValue": [{"unit": "kWh", "value": 2.928, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (384, 92, 2, '2026-11-04 12:46:46.284518+00', 3.513, 13.920, 233.00, 149.90, 33.20, '{"sampledValue": [{"unit": "kWh", "value": 3.513, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (385, 93, 4, '2026-11-04 15:22:46.284518+00', 3.946, 113.810, 229.70, 126.60, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 3.946, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (386, 93, 4, '2026-11-04 15:27:46.284518+00', 7.893, 113.730, 233.40, 34.00, 24.20, '{"sampledValue": [{"unit": "kWh", "value": 7.893, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (387, 93, 4, '2026-11-04 15:32:46.284518+00', 11.839, 73.750, 233.30, 38.40, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 11.839, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (388, 93, 4, '2026-11-04 15:37:46.284518+00', 15.785, 91.280, 228.30, 167.50, 36.90, '{"sampledValue": [{"unit": "kWh", "value": 15.785, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (389, 93, 4, '2026-11-04 15:42:46.284518+00', 19.732, 96.330, 228.40, 71.20, 41.60, '{"sampledValue": [{"unit": "kWh", "value": 19.732, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (390, 94, 2, '2026-11-03 19:30:37.713089+00', 3.117, 20.400, 234.20, 103.20, 36.10, '{"sampledValue": [{"unit": "kWh", "value": 3.117, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (391, 94, 2, '2026-11-03 19:42:29.141661+00', 6.233, 13.590, 232.30, 170.20, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 6.233, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (392, 94, 2, '2026-11-03 19:54:20.570232+00', 9.350, 15.340, 231.20, 136.80, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 9.35, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (393, 94, 2, '2026-11-03 20:06:11.998804+00', 12.466, 13.090, 234.70, 104.00, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 12.466, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (394, 94, 2, '2026-11-03 20:18:03.427375+00', 15.583, 18.530, 234.30, 31.30, 40.60, '{"sampledValue": [{"unit": "kWh", "value": 15.583, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (395, 94, 2, '2026-11-03 20:29:54.855947+00', 18.699, 19.680, 232.40, 52.90, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 18.699, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (396, 95, 1, '2026-11-03 17:53:46.284518+00', 17.022, 124.370, 231.20, 61.30, 40.80, '{"sampledValue": [{"unit": "kWh", "value": 17.022, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (397, 95, 1, '2026-11-03 18:06:46.284518+00', 34.044, 131.290, 234.90, 122.60, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 34.044, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (398, 95, 1, '2026-11-03 18:19:46.284518+00', 51.066, 100.170, 233.30, 144.80, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 51.066, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (399, 96, 3, '2026-11-05 11:19:31.284518+00', 9.383, 37.370, 228.50, 71.70, 40.10, '{"sampledValue": [{"unit": "kWh", "value": 9.383, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (400, 96, 3, '2026-11-05 11:42:16.284518+00', 18.765, 44.090, 230.60, 72.20, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 18.765, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (401, 96, 3, '2026-11-05 12:05:01.284518+00', 28.148, 33.930, 234.40, 84.10, 24.10, '{"sampledValue": [{"unit": "kWh", "value": 28.148, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (402, 97, 1, '2026-11-05 12:28:10.284518+00', 3.405, 85.630, 228.10, 54.10, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 3.405, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (403, 97, 1, '2026-11-05 12:30:34.284518+00', 6.809, 107.330, 233.60, 60.20, 30.60, '{"sampledValue": [{"unit": "kWh", "value": 6.809, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (404, 97, 1, '2026-11-05 12:32:58.284518+00', 10.214, 120.330, 231.80, 90.00, 25.70, '{"sampledValue": [{"unit": "kWh", "value": 10.214, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (405, 97, 1, '2026-11-05 12:35:22.284518+00', 13.618, 90.970, 234.10, 73.20, 40.30, '{"sampledValue": [{"unit": "kWh", "value": 13.618, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (406, 98, 4, '2026-11-05 05:21:29.141661+00', 2.765, 82.300, 231.70, 174.30, 29.60, '{"sampledValue": [{"unit": "kWh", "value": 2.765, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (407, 98, 4, '2026-11-05 05:33:11.998804+00', 5.529, 75.040, 232.20, 72.70, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 5.529, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (408, 98, 4, '2026-11-05 05:44:54.855947+00', 8.294, 72.040, 228.20, 173.60, 37.00, '{"sampledValue": [{"unit": "kWh", "value": 8.294, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (409, 98, 4, '2026-11-05 05:56:37.713089+00', 11.059, 106.870, 234.60, 88.20, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 11.059, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (410, 98, 4, '2026-11-05 06:08:20.570232+00', 13.824, 86.520, 229.50, 107.50, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 13.824, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (411, 98, 4, '2026-11-05 06:20:03.427375+00', 16.588, 116.810, 228.30, 97.40, 36.00, '{"sampledValue": [{"unit": "kWh", "value": 16.588, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (412, 99, 2, '2026-11-05 21:23:26.284518+00', 1.880, 17.240, 234.10, 178.60, 32.80, '{"sampledValue": [{"unit": "kWh", "value": 1.88, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (413, 99, 2, '2026-11-05 21:33:06.284518+00', 3.759, 20.090, 232.10, 122.50, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 3.759, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (414, 99, 2, '2026-11-05 21:42:46.284518+00', 5.639, 12.240, 230.90, 118.80, 26.60, '{"sampledValue": [{"unit": "kWh", "value": 5.639, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (415, 99, 2, '2026-11-05 21:52:26.284518+00', 7.519, 19.670, 229.20, 48.30, 29.90, '{"sampledValue": [{"unit": "kWh", "value": 7.519, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (416, 99, 2, '2026-11-05 22:02:06.284518+00', 9.398, 17.700, 231.60, 111.40, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 9.398, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (417, 100, 4, '2026-11-06 05:39:29.141661+00', 2.308, 115.390, 231.20, 35.10, 33.20, '{"sampledValue": [{"unit": "kWh", "value": 2.308, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (418, 100, 4, '2026-11-06 05:43:11.998804+00', 4.616, 81.150, 231.10, 79.40, 31.00, '{"sampledValue": [{"unit": "kWh", "value": 4.616, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (419, 100, 4, '2026-11-06 05:46:54.855947+00', 6.924, 72.910, 230.00, 77.10, 39.30, '{"sampledValue": [{"unit": "kWh", "value": 6.924, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (420, 100, 4, '2026-11-06 05:50:37.713089+00', 9.231, 93.710, 231.10, 57.40, 35.00, '{"sampledValue": [{"unit": "kWh", "value": 9.231, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (421, 100, 4, '2026-11-06 05:54:20.570232+00', 11.539, 81.690, 230.40, 32.70, 28.60, '{"sampledValue": [{"unit": "kWh", "value": 11.539, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (422, 100, 4, '2026-11-06 05:58:03.427375+00', 13.847, 97.420, 234.50, 167.30, 33.20, '{"sampledValue": [{"unit": "kWh", "value": 13.847, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (423, 101, 3, '2026-11-05 18:45:46.284518+00', 2.666, 45.950, 234.20, 179.00, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 2.666, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (424, 101, 3, '2026-11-05 18:51:46.284518+00', 5.332, 43.270, 234.10, 166.50, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 5.332, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (425, 101, 3, '2026-11-05 18:57:46.284518+00', 7.998, 36.800, 233.90, 92.60, 27.40, '{"sampledValue": [{"unit": "kWh", "value": 7.998, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (426, 101, 3, '2026-11-05 19:03:46.284518+00', 10.664, 42.820, 230.40, 45.10, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 10.664, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (427, 101, 3, '2026-11-05 19:09:46.284518+00', 13.330, 30.840, 232.60, 143.90, 38.90, '{"sampledValue": [{"unit": "kWh", "value": 13.33, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (428, 102, 2, '2026-11-06 12:28:58.284518+00', 0.894, 15.760, 229.40, 44.10, 29.80, '{"sampledValue": [{"unit": "kWh", "value": 0.894, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (429, 102, 2, '2026-11-06 12:41:10.284518+00', 1.788, 19.880, 229.30, 61.70, 27.10, '{"sampledValue": [{"unit": "kWh", "value": 1.788, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (430, 102, 2, '2026-11-06 12:53:22.284518+00', 2.681, 16.070, 230.30, 52.60, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 2.681, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (431, 102, 2, '2026-11-06 13:05:34.284518+00', 3.575, 16.440, 234.40, 77.30, 28.80, '{"sampledValue": [{"unit": "kWh", "value": 3.575, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (432, 103, 3, '2026-11-06 03:38:37.713089+00', 1.107, 35.060, 232.80, 82.50, 32.80, '{"sampledValue": [{"unit": "kWh", "value": 1.107, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (433, 103, 3, '2026-11-06 03:40:29.141661+00', 2.214, 29.080, 231.20, 49.80, 27.30, '{"sampledValue": [{"unit": "kWh", "value": 2.214, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (434, 103, 3, '2026-11-06 03:42:20.570232+00', 3.321, 41.840, 229.20, 117.30, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 3.321, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (435, 103, 3, '2026-11-06 03:44:11.998804+00', 4.429, 30.190, 232.10, 115.80, 37.90, '{"sampledValue": [{"unit": "kWh", "value": 4.429, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (436, 103, 3, '2026-11-06 03:46:03.427375+00', 5.536, 30.220, 230.80, 127.00, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 5.536, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (437, 103, 3, '2026-11-06 03:47:54.855947+00', 6.643, 32.430, 233.60, 59.10, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 6.643, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (438, 104, 2, '2026-11-06 14:25:37.713089+00', 1.392, 16.500, 229.80, 38.00, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 1.392, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (439, 104, 2, '2026-11-06 14:31:29.141661+00', 2.783, 14.200, 229.00, 76.50, 34.90, '{"sampledValue": [{"unit": "kWh", "value": 2.783, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (440, 104, 2, '2026-11-06 14:37:20.570232+00', 4.175, 13.130, 234.90, 45.70, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 4.175, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (441, 104, 2, '2026-11-06 14:43:11.998804+00', 5.566, 19.990, 234.90, 167.10, 25.30, '{"sampledValue": [{"unit": "kWh", "value": 5.566, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (442, 104, 2, '2026-11-06 14:49:03.427375+00', 6.958, 20.100, 228.30, 49.40, 28.40, '{"sampledValue": [{"unit": "kWh", "value": 6.958, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (443, 104, 2, '2026-11-06 14:54:54.855947+00', 8.349, 13.030, 228.90, 81.40, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 8.349, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (444, 105, 4, '2026-11-06 04:04:06.284518+00', 3.692, 71.040, 231.40, 39.20, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 3.692, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (445, 105, 4, '2026-11-06 04:06:26.284518+00', 7.384, 77.230, 232.10, 157.70, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 7.384, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (446, 105, 4, '2026-11-06 04:08:46.284518+00', 11.076, 87.930, 228.80, 129.00, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 11.076, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (447, 105, 4, '2026-11-06 04:11:06.284518+00', 14.769, 87.450, 230.70, 125.90, 36.10, '{"sampledValue": [{"unit": "kWh", "value": 14.769, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (448, 105, 4, '2026-11-06 04:13:26.284518+00', 18.461, 93.390, 230.70, 74.90, 37.30, '{"sampledValue": [{"unit": "kWh", "value": 18.461, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (449, 106, 1, '2026-11-07 10:30:37.713089+00', 2.261, 142.290, 228.40, 101.80, 37.80, '{"sampledValue": [{"unit": "kWh", "value": 2.261, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (450, 106, 1, '2026-11-07 10:37:29.141661+00', 4.521, 111.770, 228.20, 74.90, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 4.521, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (451, 106, 1, '2026-11-07 10:44:20.570232+00', 6.782, 146.990, 232.40, 123.70, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 6.782, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (452, 106, 1, '2026-11-07 10:51:11.998804+00', 9.042, 103.000, 229.00, 69.70, 27.70, '{"sampledValue": [{"unit": "kWh", "value": 9.042, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (453, 106, 1, '2026-11-07 10:58:03.427375+00', 11.303, 93.480, 234.20, 56.90, 34.30, '{"sampledValue": [{"unit": "kWh", "value": 11.303, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (454, 106, 1, '2026-11-07 11:04:54.855947+00', 13.563, 110.090, 228.50, 43.60, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 13.563, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (455, 107, 4, '2026-11-06 16:23:46.284518+00', 19.393, 90.340, 229.60, 173.30, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 19.393, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (456, 107, 4, '2026-11-06 16:35:46.284518+00', 38.785, 66.180, 228.80, 165.50, 25.40, '{"sampledValue": [{"unit": "kWh", "value": 38.785, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (457, 107, 4, '2026-11-06 16:47:46.284518+00', 58.178, 73.380, 233.20, 46.00, 41.40, '{"sampledValue": [{"unit": "kWh", "value": 58.178, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (458, 107, 4, '2026-11-06 16:59:46.284518+00', 77.571, 73.040, 233.30, 87.20, 34.10, '{"sampledValue": [{"unit": "kWh", "value": 77.571, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (459, 107, 4, '2026-11-06 17:11:46.284518+00', 96.964, 96.340, 231.90, 122.20, 41.90, '{"sampledValue": [{"unit": "kWh", "value": 96.964, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (460, 107, 4, '2026-11-06 17:23:46.284518+00', 116.356, 113.060, 229.50, 54.50, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 116.356, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (461, 108, 3, '2026-11-06 22:59:16.284518+00', 2.181, 29.900, 231.90, 127.90, 34.20, '{"sampledValue": [{"unit": "kWh", "value": 2.181, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (462, 108, 3, '2026-11-06 23:02:46.284518+00', 4.363, 27.890, 229.50, 118.00, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 4.363, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (463, 108, 3, '2026-11-06 23:06:16.284518+00', 6.544, 31.600, 230.00, 50.60, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 6.544, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (464, 108, 3, '2026-11-06 23:09:46.284518+00', 8.725, 48.300, 232.70, 167.90, 37.40, '{"sampledValue": [{"unit": "kWh", "value": 8.725, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (465, 108, 3, '2026-11-06 23:13:16.284518+00', 10.907, 37.280, 230.70, 111.50, 31.80, '{"sampledValue": [{"unit": "kWh", "value": 10.907, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (466, 109, 1, '2026-11-06 15:39:16.284518+00', 9.099, 125.610, 233.10, 56.60, 32.10, '{"sampledValue": [{"unit": "kWh", "value": 9.099, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (467, 109, 1, '2026-11-06 15:44:46.284518+00', 18.199, 131.320, 228.30, 35.60, 29.30, '{"sampledValue": [{"unit": "kWh", "value": 18.199, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (468, 109, 1, '2026-11-06 15:50:16.284518+00', 27.299, 120.320, 231.60, 100.00, 30.80, '{"sampledValue": [{"unit": "kWh", "value": 27.299, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (469, 109, 1, '2026-11-06 15:55:46.284518+00', 36.398, 109.720, 229.00, 42.60, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 36.398, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (470, 109, 1, '2026-11-06 16:01:16.284518+00', 45.498, 93.750, 231.50, 175.90, 39.40, '{"sampledValue": [{"unit": "kWh", "value": 45.498, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (471, 110, 2, '2026-11-06 17:34:10.284518+00', 0.625, 19.170, 231.00, 120.30, 35.80, '{"sampledValue": [{"unit": "kWh", "value": 0.625, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (472, 110, 2, '2026-11-06 17:36:34.284518+00', 1.250, 18.730, 228.20, 173.00, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 1.25, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (473, 110, 2, '2026-11-06 17:38:58.284518+00', 1.875, 16.490, 231.10, 76.00, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 1.875, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (474, 110, 2, '2026-11-06 17:41:22.284518+00', 2.500, 17.700, 231.50, 136.70, 35.80, '{"sampledValue": [{"unit": "kWh", "value": 2.5, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (475, 111, 4, '2026-11-08 08:49:11.998804+00', 4.653, 69.790, 232.00, 119.40, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 4.653, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (476, 111, 4, '2026-11-08 08:55:37.713089+00', 9.307, 112.000, 230.00, 42.50, 24.70, '{"sampledValue": [{"unit": "kWh", "value": 9.307, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (477, 111, 4, '2026-11-08 09:02:03.427375+00', 13.960, 68.080, 233.30, 132.10, 33.60, '{"sampledValue": [{"unit": "kWh", "value": 13.96, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (478, 111, 4, '2026-11-08 09:08:29.141661+00', 18.614, 83.140, 228.50, 65.40, 29.10, '{"sampledValue": [{"unit": "kWh", "value": 18.614, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (479, 111, 4, '2026-11-08 09:14:54.855947+00', 23.267, 102.720, 228.60, 65.40, 27.30, '{"sampledValue": [{"unit": "kWh", "value": 23.267, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (480, 111, 4, '2026-11-08 09:21:20.570232+00', 27.921, 95.050, 229.10, 60.00, 26.00, '{"sampledValue": [{"unit": "kWh", "value": 27.921, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (481, 112, 4, '2026-11-08 07:40:29.141661+00', 5.630, 86.440, 233.90, 70.10, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 5.63, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (482, 112, 4, '2026-11-08 07:46:11.998804+00', 11.260, 117.200, 234.10, 78.80, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 11.26, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (483, 112, 4, '2026-11-08 07:51:54.855947+00', 16.890, 71.660, 234.70, 62.70, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 16.89, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (484, 112, 4, '2026-11-08 07:57:37.713089+00', 22.519, 80.340, 231.70, 129.70, 27.90, '{"sampledValue": [{"unit": "kWh", "value": 22.519, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (485, 112, 4, '2026-11-08 08:03:20.570232+00', 28.149, 106.410, 229.30, 127.30, 39.90, '{"sampledValue": [{"unit": "kWh", "value": 28.149, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (486, 112, 4, '2026-11-08 08:09:03.427375+00', 33.779, 76.030, 232.00, 106.00, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 33.779, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (487, 113, 3, '2026-11-08 01:07:10.284518+00', 11.549, 36.290, 230.30, 131.80, 28.10, '{"sampledValue": [{"unit": "kWh", "value": 11.549, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (488, 113, 3, '2026-11-08 01:23:34.284518+00', 23.098, 38.010, 231.10, 110.30, 35.70, '{"sampledValue": [{"unit": "kWh", "value": 23.098, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (489, 113, 3, '2026-11-08 01:39:58.284518+00', 34.646, 46.380, 234.50, 133.40, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 34.646, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (490, 113, 3, '2026-11-08 01:56:22.284518+00', 46.195, 37.580, 230.00, 67.10, 40.70, '{"sampledValue": [{"unit": "kWh", "value": 46.195, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (491, 114, 2, '2026-11-08 09:17:03.427375+00', 0.769, 17.510, 230.40, 119.60, 28.30, '{"sampledValue": [{"unit": "kWh", "value": 0.769, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (492, 114, 2, '2026-11-08 09:23:20.570232+00', 1.538, 15.470, 229.30, 115.60, 39.00, '{"sampledValue": [{"unit": "kWh", "value": 1.538, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (493, 114, 2, '2026-11-08 09:29:37.713089+00', 2.307, 17.600, 231.70, 156.50, 31.00, '{"sampledValue": [{"unit": "kWh", "value": 2.307, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (494, 114, 2, '2026-11-08 09:35:54.855947+00', 3.077, 15.310, 234.70, 150.60, 41.10, '{"sampledValue": [{"unit": "kWh", "value": 3.077, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (495, 114, 2, '2026-11-08 09:42:11.998804+00', 3.846, 15.220, 228.20, 127.20, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 3.846, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (496, 114, 2, '2026-11-08 09:48:29.141661+00', 4.615, 18.640, 228.80, 33.30, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 4.615, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (497, 115, 3, '2026-11-08 01:56:31.284518+00', 3.031, 28.680, 232.50, 124.10, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 3.031, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (498, 115, 3, '2026-11-08 02:17:16.284518+00', 6.061, 31.450, 232.20, 33.40, 34.40, '{"sampledValue": [{"unit": "kWh", "value": 6.061, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (499, 115, 3, '2026-11-08 02:38:01.284518+00', 9.092, 43.250, 234.40, 96.40, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 9.092, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (500, 116, 4, '2026-11-09 07:35:20.570232+00', 1.759, 70.770, 228.60, 133.50, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 1.759, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (501, 116, 4, '2026-11-09 07:42:54.855947+00', 3.519, 77.320, 232.90, 122.30, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 3.519, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (502, 116, 4, '2026-11-09 07:50:29.141661+00', 5.278, 109.100, 231.60, 115.40, 31.60, '{"sampledValue": [{"unit": "kWh", "value": 5.278, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (503, 116, 4, '2026-11-09 07:58:03.427375+00', 7.037, 88.800, 228.60, 76.60, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 7.037, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (504, 116, 4, '2026-11-09 08:05:37.713089+00', 8.796, 99.970, 231.50, 56.30, 28.30, '{"sampledValue": [{"unit": "kWh", "value": 8.796, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (505, 116, 4, '2026-11-09 08:13:11.998804+00', 10.556, 83.190, 230.90, 57.00, 24.80, '{"sampledValue": [{"unit": "kWh", "value": 10.556, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (506, 117, 3, '2026-11-09 08:11:26.284518+00', 2.295, 29.200, 231.60, 117.20, 41.30, '{"sampledValue": [{"unit": "kWh", "value": 2.295, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (507, 117, 3, '2026-11-09 08:15:06.284518+00', 4.590, 40.850, 231.70, 81.50, 30.00, '{"sampledValue": [{"unit": "kWh", "value": 4.59, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (508, 117, 3, '2026-11-09 08:18:46.284518+00', 6.886, 35.610, 228.40, 156.30, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 6.886, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (509, 117, 3, '2026-11-09 08:22:26.284518+00', 9.181, 44.990, 231.90, 98.90, 37.70, '{"sampledValue": [{"unit": "kWh", "value": 9.181, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (510, 117, 3, '2026-11-09 08:26:06.284518+00', 11.476, 36.550, 230.30, 147.00, 32.60, '{"sampledValue": [{"unit": "kWh", "value": 11.476, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (511, 118, 2, '2026-11-09 11:31:37.713089+00', 1.379, 13.970, 233.20, 30.10, 41.80, '{"sampledValue": [{"unit": "kWh", "value": 1.379, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (512, 118, 2, '2026-11-09 11:40:29.141661+00', 2.759, 14.800, 228.60, 98.00, 27.60, '{"sampledValue": [{"unit": "kWh", "value": 2.759, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (513, 118, 2, '2026-11-09 11:49:20.570232+00', 4.138, 15.120, 230.20, 75.00, 32.20, '{"sampledValue": [{"unit": "kWh", "value": 4.138, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (514, 118, 2, '2026-11-09 11:58:11.998804+00', 5.517, 12.170, 228.70, 132.10, 29.40, '{"sampledValue": [{"unit": "kWh", "value": 5.517, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (515, 118, 2, '2026-11-09 12:07:03.427375+00', 6.896, 17.910, 228.20, 51.30, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 6.896, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (516, 118, 2, '2026-11-09 12:15:54.855947+00', 8.276, 13.490, 228.50, 104.60, 30.90, '{"sampledValue": [{"unit": "kWh", "value": 8.276, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (517, 119, 2, '2026-11-09 20:17:58.284518+00', 3.298, 15.250, 230.40, 75.40, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 3.298, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (518, 119, 2, '2026-11-09 20:30:10.284518+00', 6.596, 17.330, 234.50, 142.50, 28.30, '{"sampledValue": [{"unit": "kWh", "value": 6.596, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (519, 119, 2, '2026-11-09 20:42:22.284518+00', 9.893, 21.220, 232.60, 168.30, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 9.893, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (520, 119, 2, '2026-11-09 20:54:34.284518+00', 13.191, 17.550, 232.80, 70.20, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 13.191, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (521, 120, 1, '2026-11-10 11:57:26.284518+00', 3.779, 106.810, 230.70, 99.30, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 3.779, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (522, 120, 1, '2026-11-10 12:04:06.284518+00', 7.558, 108.570, 230.50, 117.00, 35.60, '{"sampledValue": [{"unit": "kWh", "value": 7.558, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (523, 120, 1, '2026-11-10 12:10:46.284518+00', 11.338, 105.090, 230.20, 34.50, 30.40, '{"sampledValue": [{"unit": "kWh", "value": 11.338, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (524, 120, 1, '2026-11-10 12:17:26.284518+00', 15.117, 138.860, 229.80, 135.40, 38.50, '{"sampledValue": [{"unit": "kWh", "value": 15.117, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (525, 120, 1, '2026-11-10 12:24:06.284518+00', 18.896, 102.290, 229.00, 134.30, 38.60, '{"sampledValue": [{"unit": "kWh", "value": 18.896, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (526, 121, 3, '2026-11-10 13:48:26.284518+00', 4.381, 28.920, 233.40, 167.10, 26.70, '{"sampledValue": [{"unit": "kWh", "value": 4.381, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (527, 121, 3, '2026-11-10 13:58:06.284518+00', 8.762, 43.790, 231.00, 66.70, 39.60, '{"sampledValue": [{"unit": "kWh", "value": 8.762, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (528, 121, 3, '2026-11-10 14:07:46.284518+00', 13.143, 33.070, 233.00, 172.10, 38.70, '{"sampledValue": [{"unit": "kWh", "value": 13.143, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (529, 121, 3, '2026-11-10 14:17:26.284518+00', 17.523, 43.240, 228.30, 87.30, 39.50, '{"sampledValue": [{"unit": "kWh", "value": 17.523, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (530, 121, 3, '2026-11-10 14:27:06.284518+00', 21.904, 43.070, 229.00, 140.00, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 21.904, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (531, 122, 1, '2026-11-10 03:45:56.284518+00', 18.671, 118.380, 233.40, 53.00, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 18.671, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (532, 122, 1, '2026-11-10 03:55:06.284518+00', 37.342, 129.910, 231.60, 54.30, 40.90, '{"sampledValue": [{"unit": "kWh", "value": 37.342, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (533, 122, 1, '2026-11-10 04:04:16.284518+00', 56.014, 140.760, 230.20, 111.80, 33.40, '{"sampledValue": [{"unit": "kWh", "value": 56.014, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (534, 122, 1, '2026-11-10 04:13:26.284518+00', 74.685, 99.920, 229.30, 137.50, 37.50, '{"sampledValue": [{"unit": "kWh", "value": 74.685, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (535, 122, 1, '2026-11-10 04:22:36.284518+00', 93.356, 126.610, 233.40, 179.10, 38.60, '{"sampledValue": [{"unit": "kWh", "value": 93.356, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (536, 123, 3, '2026-11-10 14:14:46.284518+00', 5.159, 44.890, 230.10, 165.20, 33.60, '{"sampledValue": [{"unit": "kWh", "value": 5.159, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (537, 123, 3, '2026-11-10 14:23:46.284518+00', 10.318, 48.870, 232.80, 163.70, 41.20, '{"sampledValue": [{"unit": "kWh", "value": 10.318, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (538, 123, 3, '2026-11-10 14:32:46.284518+00', 15.478, 41.130, 232.90, 80.00, 24.40, '{"sampledValue": [{"unit": "kWh", "value": 15.478, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (539, 123, 3, '2026-11-10 14:41:46.284518+00', 20.637, 42.900, 231.00, 81.00, 38.40, '{"sampledValue": [{"unit": "kWh", "value": 20.637, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (540, 124, 2, '2026-11-10 11:54:16.284518+00', 0.904, 19.470, 234.90, 160.20, 32.90, '{"sampledValue": [{"unit": "kWh", "value": 0.904, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (541, 124, 2, '2026-11-10 11:57:46.284518+00', 1.808, 19.000, 228.50, 118.60, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 1.808, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (542, 124, 2, '2026-11-10 12:01:16.284518+00', 2.713, 18.950, 234.50, 87.40, 25.00, '{"sampledValue": [{"unit": "kWh", "value": 2.713, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (543, 125, 4, '2026-11-10 18:34:36.284518+00', 24.220, 91.860, 233.90, 167.20, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 24.22, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (544, 125, 4, '2026-11-10 18:50:26.284518+00', 48.440, 106.540, 232.10, 72.20, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 48.44, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (545, 125, 4, '2026-11-10 19:06:16.284518+00', 72.660, 105.330, 234.60, 156.80, 29.80, '{"sampledValue": [{"unit": "kWh", "value": 72.66, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (546, 125, 4, '2026-11-10 19:22:06.284518+00', 96.881, 114.330, 230.60, 31.10, 35.10, '{"sampledValue": [{"unit": "kWh", "value": 96.881, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (547, 125, 4, '2026-11-10 19:37:56.284518+00', 121.101, 94.620, 228.60, 107.50, 27.50, '{"sampledValue": [{"unit": "kWh", "value": 121.101, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (548, 126, 1, '2026-11-10 16:52:46.284518+00', 0.788, 126.820, 233.50, 142.20, 33.20, '{"sampledValue": [{"unit": "kWh", "value": 0.788, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (549, 126, 1, '2026-11-10 16:54:46.284518+00', 1.577, 138.960, 232.50, 104.60, 37.10, '{"sampledValue": [{"unit": "kWh", "value": 1.577, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (550, 126, 1, '2026-11-10 16:56:46.284518+00', 2.365, 97.330, 233.30, 128.30, 41.90, '{"sampledValue": [{"unit": "kWh", "value": 2.365, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (551, 126, 1, '2026-11-10 16:58:46.284518+00', 3.153, 113.010, 231.20, 164.10, 37.50, '{"sampledValue": [{"unit": "kWh", "value": 3.153, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (552, 126, 1, '2026-11-10 17:00:46.284518+00', 3.942, 86.600, 228.50, 176.00, 40.20, '{"sampledValue": [{"unit": "kWh", "value": 3.942, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (553, 127, 4, '2026-11-10 18:31:46.284518+00', 0.553, 79.630, 232.00, 31.60, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 0.553, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (554, 127, 4, '2026-11-10 18:37:46.284518+00', 1.106, 88.510, 231.00, 153.30, 34.70, '{"sampledValue": [{"unit": "kWh", "value": 1.106, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (555, 127, 4, '2026-11-10 18:43:46.284518+00', 1.659, 77.540, 231.70, 36.60, 33.60, '{"sampledValue": [{"unit": "kWh", "value": 1.659, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (556, 127, 4, '2026-11-10 18:49:46.284518+00', 2.212, 97.140, 230.30, 107.70, 38.70, '{"sampledValue": [{"unit": "kWh", "value": 2.212, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (557, 127, 4, '2026-11-10 18:55:46.284518+00', 2.765, 81.900, 230.20, 30.80, 40.70, '{"sampledValue": [{"unit": "kWh", "value": 2.765, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (558, 127, 4, '2026-11-10 19:01:46.284518+00', 3.318, 94.300, 231.50, 147.70, 33.10, '{"sampledValue": [{"unit": "kWh", "value": 3.318, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (559, 128, 2, '2026-11-10 18:29:54.855947+00', 0.613, 20.570, 230.40, 76.80, 37.60, '{"sampledValue": [{"unit": "kWh", "value": 0.613, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (560, 128, 2, '2026-11-10 18:36:03.427375+00', 1.225, 18.160, 230.30, 169.00, 29.10, '{"sampledValue": [{"unit": "kWh", "value": 1.225, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (561, 128, 2, '2026-11-10 18:42:11.998804+00', 1.838, 15.110, 229.90, 107.20, 35.50, '{"sampledValue": [{"unit": "kWh", "value": 1.838, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (562, 128, 2, '2026-11-10 18:48:20.570232+00', 2.450, 12.870, 230.80, 149.10, 35.90, '{"sampledValue": [{"unit": "kWh", "value": 2.45, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (563, 128, 2, '2026-11-10 18:54:29.141661+00', 3.063, 19.860, 229.30, 108.40, 32.70, '{"sampledValue": [{"unit": "kWh", "value": 3.063, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (564, 128, 2, '2026-11-10 19:00:37.713089+00', 3.675, 20.050, 232.10, 34.80, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 3.675, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (565, 129, 2, '2026-11-11 18:27:56.284518+00', 0.572, 19.100, 230.50, 92.00, 25.80, '{"sampledValue": [{"unit": "kWh", "value": 0.572, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (566, 129, 2, '2026-11-11 18:30:06.284518+00', 1.144, 16.400, 228.50, 139.70, 27.60, '{"sampledValue": [{"unit": "kWh", "value": 1.144, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (567, 129, 2, '2026-11-11 18:32:16.284518+00', 1.716, 19.690, 234.30, 39.70, 40.10, '{"sampledValue": [{"unit": "kWh", "value": 1.716, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (568, 129, 2, '2026-11-11 18:34:26.284518+00', 2.287, 14.730, 234.70, 42.30, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 2.287, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (569, 129, 2, '2026-11-11 18:36:36.284518+00', 2.859, 18.700, 228.50, 41.50, 25.70, '{"sampledValue": [{"unit": "kWh", "value": 2.859, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (570, 130, 2, '2026-11-11 16:22:16.284518+00', 3.707, 17.900, 230.20, 120.10, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 3.707, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (571, 130, 2, '2026-11-11 16:37:46.284518+00', 7.414, 18.120, 233.10, 158.00, 40.60, '{"sampledValue": [{"unit": "kWh", "value": 7.414, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (572, 130, 2, '2026-11-11 16:53:16.284518+00', 11.121, 14.650, 233.60, 157.50, 24.70, '{"sampledValue": [{"unit": "kWh", "value": 11.121, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (573, 131, 2, '2026-11-11 22:59:16.284518+00', 1.985, 20.530, 232.90, 128.50, 25.00, '{"sampledValue": [{"unit": "kWh", "value": 1.985, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (574, 131, 2, '2026-11-11 23:05:46.284518+00', 3.970, 15.980, 229.40, 30.30, 41.50, '{"sampledValue": [{"unit": "kWh", "value": 3.97, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (575, 131, 2, '2026-11-11 23:12:16.284518+00', 5.955, 12.450, 233.20, 153.90, 38.80, '{"sampledValue": [{"unit": "kWh", "value": 5.955, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (576, 132, 1, '2026-11-12 08:26:10.284518+00', 13.388, 122.030, 233.90, 108.50, 40.10, '{"sampledValue": [{"unit": "kWh", "value": 13.388, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (577, 132, 1, '2026-11-12 08:41:34.284518+00', 26.776, 92.390, 230.00, 94.50, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 26.776, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (578, 132, 1, '2026-11-12 08:56:58.284518+00', 40.165, 119.520, 234.00, 167.60, 39.70, '{"sampledValue": [{"unit": "kWh", "value": 40.165, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (579, 132, 1, '2026-11-12 09:12:22.284518+00', 53.553, 98.230, 231.50, 55.80, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 53.553, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (580, 133, 1, '2026-11-11 21:21:37.713089+00', 16.249, 103.300, 228.80, 98.70, 28.50, '{"sampledValue": [{"unit": "kWh", "value": 16.249, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (581, 133, 1, '2026-11-11 21:29:29.141661+00', 32.497, 127.530, 232.80, 76.20, 39.20, '{"sampledValue": [{"unit": "kWh", "value": 32.497, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (582, 133, 1, '2026-11-11 21:37:20.570232+00', 48.746, 130.570, 234.40, 127.10, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 48.746, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (583, 133, 1, '2026-11-11 21:45:11.998804+00', 64.995, 129.580, 231.10, 40.80, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 64.995, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (584, 133, 1, '2026-11-11 21:53:03.427375+00', 81.244, 139.130, 230.50, 89.00, 28.60, '{"sampledValue": [{"unit": "kWh", "value": 81.244, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (585, 133, 1, '2026-11-11 22:00:54.855947+00', 97.492, 93.970, 229.10, 61.30, 35.20, '{"sampledValue": [{"unit": "kWh", "value": 97.492, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (586, 134, 1, '2026-11-12 13:13:46.284518+00', 3.044, 140.210, 229.70, 40.70, 35.40, '{"sampledValue": [{"unit": "kWh", "value": 3.044, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (587, 134, 1, '2026-11-12 13:19:46.284518+00', 6.088, 94.500, 229.80, 178.20, 38.00, '{"sampledValue": [{"unit": "kWh", "value": 6.088, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (588, 134, 1, '2026-11-12 13:25:46.284518+00', 9.131, 98.120, 234.70, 164.50, 36.60, '{"sampledValue": [{"unit": "kWh", "value": 9.131, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (589, 134, 1, '2026-11-12 13:31:46.284518+00', 12.175, 84.620, 233.00, 107.00, 38.80, '{"sampledValue": [{"unit": "kWh", "value": 12.175, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (590, 135, 2, '2026-11-12 06:47:20.570232+00', 0.743, 19.830, 230.50, 32.30, 32.90, '{"sampledValue": [{"unit": "kWh", "value": 0.743, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (591, 135, 2, '2026-11-12 06:50:54.855947+00', 1.485, 16.370, 230.80, 91.10, 32.90, '{"sampledValue": [{"unit": "kWh", "value": 1.485, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (592, 135, 2, '2026-11-12 06:54:29.141661+00', 2.228, 20.290, 234.20, 152.90, 27.40, '{"sampledValue": [{"unit": "kWh", "value": 2.228, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (593, 135, 2, '2026-11-12 06:58:03.427375+00', 2.970, 16.840, 232.70, 92.60, 37.90, '{"sampledValue": [{"unit": "kWh", "value": 2.97, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (594, 135, 2, '2026-11-12 07:01:37.713089+00', 3.713, 18.350, 231.30, 168.80, 30.30, '{"sampledValue": [{"unit": "kWh", "value": 3.713, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (595, 135, 2, '2026-11-12 07:05:11.998804+00', 4.455, 21.480, 230.60, 115.10, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 4.455, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (596, 136, 3, '2026-11-12 18:00:34.284518+00', 0.643, 44.560, 233.40, 152.70, 32.70, '{"sampledValue": [{"unit": "kWh", "value": 0.643, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (597, 136, 3, '2026-11-12 18:03:22.284518+00', 1.286, 28.720, 228.60, 48.90, 39.90, '{"sampledValue": [{"unit": "kWh", "value": 1.286, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (598, 136, 3, '2026-11-12 18:06:10.284518+00', 1.930, 44.080, 231.00, 158.00, 33.30, '{"sampledValue": [{"unit": "kWh", "value": 1.93, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (599, 136, 3, '2026-11-12 18:08:58.284518+00', 2.573, 38.230, 229.20, 51.20, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 2.573, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (600, 137, 2, '2026-11-13 05:14:22.284518+00', 1.065, 21.430, 234.30, 131.70, 37.00, '{"sampledValue": [{"unit": "kWh", "value": 1.065, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (601, 137, 2, '2026-11-13 05:23:58.284518+00', 2.130, 18.060, 229.10, 44.10, 24.10, '{"sampledValue": [{"unit": "kWh", "value": 2.13, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (602, 137, 2, '2026-11-13 05:33:34.284518+00', 3.196, 17.150, 232.90, 158.70, 38.90, '{"sampledValue": [{"unit": "kWh", "value": 3.196, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (603, 137, 2, '2026-11-13 05:43:10.284518+00', 4.261, 21.130, 228.00, 116.00, 31.30, '{"sampledValue": [{"unit": "kWh", "value": 4.261, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (604, 138, 4, '2026-11-12 18:06:58.284518+00', 6.659, 100.770, 232.30, 133.60, 34.20, '{"sampledValue": [{"unit": "kWh", "value": 6.659, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (605, 138, 4, '2026-11-12 18:23:10.284518+00', 13.317, 73.330, 228.80, 129.70, 37.40, '{"sampledValue": [{"unit": "kWh", "value": 13.317, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (606, 138, 4, '2026-11-12 18:39:22.284518+00', 19.976, 71.500, 233.20, 85.20, 37.00, '{"sampledValue": [{"unit": "kWh", "value": 19.976, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (607, 138, 4, '2026-11-12 18:55:34.284518+00', 26.634, 87.010, 230.70, 98.70, 41.90, '{"sampledValue": [{"unit": "kWh", "value": 26.634, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (608, 139, 2, '2026-11-12 18:43:56.284518+00', 2.731, 18.370, 233.30, 163.40, 31.50, '{"sampledValue": [{"unit": "kWh", "value": 2.731, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (609, 139, 2, '2026-11-12 18:57:06.284518+00', 5.462, 14.560, 233.40, 113.60, 28.90, '{"sampledValue": [{"unit": "kWh", "value": 5.462, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (610, 139, 2, '2026-11-12 19:10:16.284518+00', 8.194, 12.780, 233.00, 63.10, 29.80, '{"sampledValue": [{"unit": "kWh", "value": 8.194, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (611, 139, 2, '2026-11-12 19:23:26.284518+00', 10.925, 17.190, 233.10, 42.10, 33.80, '{"sampledValue": [{"unit": "kWh", "value": 10.925, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (612, 139, 2, '2026-11-12 19:36:36.284518+00', 13.656, 17.880, 230.70, 55.90, 41.60, '{"sampledValue": [{"unit": "kWh", "value": 13.656, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (613, 140, 4, '2026-11-13 07:09:16.284518+00', 9.254, 93.180, 231.80, 123.00, 31.40, '{"sampledValue": [{"unit": "kWh", "value": 9.254, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (614, 140, 4, '2026-11-13 07:15:46.284518+00', 18.508, 115.460, 228.50, 176.00, 39.90, '{"sampledValue": [{"unit": "kWh", "value": 18.508, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (615, 140, 4, '2026-11-13 07:22:16.284518+00', 27.761, 84.140, 228.50, 158.70, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 27.761, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (616, 141, 2, '2026-11-12 20:46:46.284518+00', 1.867, 17.810, 232.30, 46.30, 38.00, '{"sampledValue": [{"unit": "kWh", "value": 1.867, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (617, 141, 2, '2026-11-12 20:53:46.284518+00', 3.733, 20.340, 231.10, 50.50, 26.20, '{"sampledValue": [{"unit": "kWh", "value": 3.733, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (618, 141, 2, '2026-11-12 21:00:46.284518+00', 5.600, 13.490, 229.10, 88.10, 40.70, '{"sampledValue": [{"unit": "kWh", "value": 5.6, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (619, 142, 4, '2026-11-12 22:50:34.284518+00', 20.665, 111.010, 230.20, 99.00, 25.50, '{"sampledValue": [{"unit": "kWh", "value": 20.665, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (620, 142, 4, '2026-11-12 23:09:22.284518+00', 41.330, 85.820, 230.30, 87.10, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 41.33, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (621, 142, 4, '2026-11-12 23:28:10.284518+00', 61.994, 86.460, 231.00, 154.50, 25.40, '{"sampledValue": [{"unit": "kWh", "value": 61.994, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (622, 142, 4, '2026-11-12 23:46:58.284518+00', 82.659, 115.810, 231.80, 88.90, 38.60, '{"sampledValue": [{"unit": "kWh", "value": 82.659, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (623, 143, 3, '2026-11-14 07:36:46.284518+00', 1.050, 32.420, 228.10, 43.20, 29.70, '{"sampledValue": [{"unit": "kWh", "value": 1.05, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (624, 143, 3, '2026-11-14 07:41:46.284518+00', 2.101, 42.590, 228.70, 83.50, 39.60, '{"sampledValue": [{"unit": "kWh", "value": 2.101, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (625, 143, 3, '2026-11-14 07:46:46.284518+00', 3.151, 43.760, 230.80, 44.50, 34.80, '{"sampledValue": [{"unit": "kWh", "value": 3.151, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (626, 143, 3, '2026-11-14 07:51:46.284518+00', 4.201, 33.950, 228.90, 73.10, 26.90, '{"sampledValue": [{"unit": "kWh", "value": 4.201, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (627, 143, 3, '2026-11-14 07:56:46.284518+00', 5.252, 34.010, 231.90, 111.70, 41.80, '{"sampledValue": [{"unit": "kWh", "value": 5.252, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (628, 144, 2, '2026-11-14 12:50:54.855947+00', 0.773, 13.090, 230.10, 96.50, 24.30, '{"sampledValue": [{"unit": "kWh", "value": 0.773, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (629, 144, 2, '2026-11-14 13:03:03.427375+00', 1.546, 17.070, 231.90, 159.70, 25.30, '{"sampledValue": [{"unit": "kWh", "value": 1.546, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (630, 144, 2, '2026-11-14 13:15:11.998804+00', 2.319, 12.790, 228.30, 84.80, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 2.319, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (631, 144, 2, '2026-11-14 13:27:20.570232+00', 3.093, 14.100, 228.00, 158.30, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 3.093, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (632, 144, 2, '2026-11-14 13:39:29.141661+00', 3.866, 18.100, 231.00, 63.90, 26.40, '{"sampledValue": [{"unit": "kWh", "value": 3.866, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (633, 144, 2, '2026-11-14 13:51:37.713089+00', 4.639, 19.130, 230.30, 130.00, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 4.639, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (634, 145, 2, '2026-11-13 16:45:22.284518+00', 1.140, 19.310, 229.20, 90.30, 30.70, '{"sampledValue": [{"unit": "kWh", "value": 1.14, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (635, 145, 2, '2026-11-13 16:54:58.284518+00', 2.281, 15.780, 230.00, 129.60, 27.60, '{"sampledValue": [{"unit": "kWh", "value": 2.281, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (636, 145, 2, '2026-11-13 17:04:34.284518+00', 3.421, 21.400, 228.50, 117.60, 40.30, '{"sampledValue": [{"unit": "kWh", "value": 3.421, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (637, 145, 2, '2026-11-13 17:14:10.284518+00', 4.562, 17.660, 235.00, 78.60, 27.80, '{"sampledValue": [{"unit": "kWh", "value": 4.562, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (638, 146, 2, '2026-11-14 23:59:10.284518+00', 1.943, 21.180, 233.00, 90.80, 27.20, '{"sampledValue": [{"unit": "kWh", "value": 1.943, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (639, 146, 2, '2026-11-15 00:07:34.284518+00', 3.886, 16.930, 234.40, 138.60, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 3.886, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (640, 146, 2, '2026-11-15 00:15:58.284518+00', 5.828, 15.110, 234.00, 87.60, 27.00, '{"sampledValue": [{"unit": "kWh", "value": 5.828, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (641, 146, 2, '2026-11-15 00:24:22.284518+00', 7.771, 14.150, 228.80, 141.60, 32.00, '{"sampledValue": [{"unit": "kWh", "value": 7.771, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (642, 147, 4, '2026-11-15 03:15:01.284518+00', 29.018, 71.150, 230.00, 126.40, 36.50, '{"sampledValue": [{"unit": "kWh", "value": 29.018, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (643, 147, 4, '2026-11-15 03:33:16.284518+00', 58.036, 78.540, 231.50, 124.90, 38.10, '{"sampledValue": [{"unit": "kWh", "value": 58.036, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (644, 147, 4, '2026-11-15 03:51:31.284518+00', 87.054, 99.160, 228.80, 75.50, 27.10, '{"sampledValue": [{"unit": "kWh", "value": 87.054, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (645, 148, 2, '2026-11-15 03:24:46.284518+00', 1.221, 14.280, 229.80, 66.10, 39.30, '{"sampledValue": [{"unit": "kWh", "value": 1.221, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (646, 148, 2, '2026-11-15 03:44:46.284518+00', 2.442, 15.530, 234.90, 70.30, 26.50, '{"sampledValue": [{"unit": "kWh", "value": 2.442, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (647, 148, 2, '2026-11-15 04:04:46.284518+00', 3.663, 13.530, 234.10, 33.50, 36.40, '{"sampledValue": [{"unit": "kWh", "value": 3.663, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (648, 149, 4, '2026-11-15 03:23:01.284518+00', 23.431, 98.930, 234.60, 153.30, 24.60, '{"sampledValue": [{"unit": "kWh", "value": 23.431, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (649, 149, 4, '2026-11-15 03:46:16.284518+00', 46.863, 83.280, 228.30, 31.70, 36.30, '{"sampledValue": [{"unit": "kWh", "value": 46.863, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (650, 149, 4, '2026-11-15 04:09:31.284518+00', 70.294, 85.040, 231.50, 108.80, 24.40, '{"sampledValue": [{"unit": "kWh", "value": 70.294, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (651, 150, 3, '2026-11-15 13:16:22.284518+00', 8.293, 42.950, 228.70, 52.30, 28.10, '{"sampledValue": [{"unit": "kWh", "value": 8.293, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (652, 150, 3, '2026-11-15 13:34:58.284518+00', 16.586, 45.180, 233.80, 118.30, 38.20, '{"sampledValue": [{"unit": "kWh", "value": 16.586, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (653, 150, 3, '2026-11-15 13:53:34.284518+00', 24.880, 42.470, 230.90, 124.70, 33.00, '{"sampledValue": [{"unit": "kWh", "value": 24.88, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (654, 150, 3, '2026-11-15 14:12:10.284518+00', 33.173, 41.120, 233.80, 49.30, 33.90, '{"sampledValue": [{"unit": "kWh", "value": 33.173, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (655, 151, 4, '2026-11-15 10:29:46.284518+00', 5.419, 80.340, 228.40, 166.70, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 5.419, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (656, 151, 4, '2026-11-15 10:39:46.284518+00', 10.838, 66.820, 232.30, 125.60, 32.80, '{"sampledValue": [{"unit": "kWh", "value": 10.838, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (657, 151, 4, '2026-11-15 10:49:46.284518+00', 16.257, 110.950, 234.70, 175.10, 37.80, '{"sampledValue": [{"unit": "kWh", "value": 16.257, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (658, 151, 4, '2026-11-15 10:59:46.284518+00', 21.675, 72.160, 234.10, 121.00, 28.70, '{"sampledValue": [{"unit": "kWh", "value": 21.675, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (659, 151, 4, '2026-11-15 11:09:46.284518+00', 27.094, 79.090, 228.80, 51.10, 34.90, '{"sampledValue": [{"unit": "kWh", "value": 27.094, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (660, 151, 4, '2026-11-15 11:19:46.284518+00', 32.513, 94.100, 234.20, 153.00, 26.20, '{"sampledValue": [{"unit": "kWh", "value": 32.513, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (661, 152, 4, '2026-11-15 19:54:31.284518+00', 14.574, 83.070, 228.10, 70.40, 31.70, '{"sampledValue": [{"unit": "kWh", "value": 14.574, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (662, 152, 4, '2026-11-15 20:10:16.284518+00', 29.148, 102.560, 231.90, 46.90, 40.00, '{"sampledValue": [{"unit": "kWh", "value": 29.148, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (663, 152, 4, '2026-11-15 20:26:01.284518+00', 43.721, 112.370, 230.40, 156.60, 36.20, '{"sampledValue": [{"unit": "kWh", "value": 43.721, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (664, 153, 2, '2026-11-16 02:58:11.998804+00', 0.999, 15.970, 228.30, 115.20, 28.20, '{"sampledValue": [{"unit": "kWh", "value": 0.999, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (665, 153, 2, '2026-11-16 03:07:37.713089+00', 1.999, 15.170, 233.00, 151.00, 30.20, '{"sampledValue": [{"unit": "kWh", "value": 1.999, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (666, 153, 2, '2026-11-16 03:17:03.427375+00', 2.998, 16.640, 234.80, 60.70, 34.50, '{"sampledValue": [{"unit": "kWh", "value": 2.998, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (667, 153, 2, '2026-11-16 03:26:29.141661+00', 3.998, 12.350, 229.80, 95.30, 38.90, '{"sampledValue": [{"unit": "kWh", "value": 3.998, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (668, 153, 2, '2026-11-16 03:35:54.855947+00', 4.997, 17.620, 233.90, 62.20, 39.10, '{"sampledValue": [{"unit": "kWh", "value": 4.997, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (669, 153, 2, '2026-11-16 03:45:20.570232+00', 5.997, 14.170, 228.80, 134.70, 40.80, '{"sampledValue": [{"unit": "kWh", "value": 5.997, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (670, 154, 2, '2026-11-16 02:20:11.998804+00', 1.070, 18.950, 232.10, 149.50, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 1.07, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (671, 154, 2, '2026-11-16 02:26:37.713089+00', 2.141, 19.770, 231.70, 68.60, 28.10, '{"sampledValue": [{"unit": "kWh", "value": 2.141, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (672, 154, 2, '2026-11-16 02:33:03.427375+00', 3.211, 20.870, 233.80, 144.80, 35.80, '{"sampledValue": [{"unit": "kWh", "value": 3.211, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (673, 154, 2, '2026-11-16 02:39:29.141661+00', 4.281, 16.360, 228.70, 51.20, 24.50, '{"sampledValue": [{"unit": "kWh", "value": 4.281, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (674, 154, 2, '2026-11-16 02:45:54.855947+00', 5.351, 16.930, 234.50, 102.00, 26.80, '{"sampledValue": [{"unit": "kWh", "value": 5.351, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (675, 154, 2, '2026-11-16 02:52:20.570232+00', 6.422, 14.430, 232.00, 143.30, 41.50, '{"sampledValue": [{"unit": "kWh", "value": 6.422, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (676, 155, 2, '2026-11-15 20:13:22.284518+00', 1.813, 16.590, 234.30, 51.50, 37.20, '{"sampledValue": [{"unit": "kWh", "value": 1.813, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (677, 155, 2, '2026-11-15 20:20:58.284518+00', 3.626, 17.100, 233.10, 147.40, 25.60, '{"sampledValue": [{"unit": "kWh", "value": 3.626, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (678, 155, 2, '2026-11-15 20:28:34.284518+00', 5.438, 15.080, 229.30, 67.60, 32.40, '{"sampledValue": [{"unit": "kWh", "value": 5.438, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (679, 155, 2, '2026-11-15 20:36:10.284518+00', 7.251, 20.930, 231.60, 87.10, 26.70, '{"sampledValue": [{"unit": "kWh", "value": 7.251, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (680, 156, 2, '2026-11-15 15:49:46.284518+00', 0.795, 18.280, 230.90, 167.90, 40.90, '{"sampledValue": [{"unit": "kWh", "value": 0.795, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (681, 156, 2, '2026-11-15 15:52:46.284518+00', 1.590, 12.630, 231.40, 104.50, 35.20, '{"sampledValue": [{"unit": "kWh", "value": 1.59, "measurand": "Energy.Active.Import.Register"}]}');
INSERT INTO public.meter_values VALUES (682, 156, 2, '2026-11-15 15:55:46.284518+00', 2.385, 13.760, 231.90, 59.50, 34.90, '{"sampledValue": [{"unit": "kWh", "value": 2.385, "measurand": "Energy.Active.Import.Register"}]}');


--
-- Data for Name: notifications; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.notifications VALUES (1, 4, 'EMAIL', 'Сессия завершена', 'Списано 1541.25 RUB за 42.5 кВт·ч.', 'SENT', '2026-11-15 13:27:44.376647+00', '2026-11-15 13:27:44.376647+00');
INSERT INTO public.notifications VALUES (2, 5, 'PUSH', 'Бронирование подтверждено', 'Коннектор №2 на ЗС «Арбат» забронирован.', 'SENT', '2026-11-15 15:27:44.376647+00', '2026-11-15 15:27:44.376647+00');
INSERT INTO public.notifications VALUES (3, 2, 'EMAIL', 'Низкий баланс', 'Баланс кошелька ниже 100 RUB.', 'PENDING', '2026-11-17 12:27:44.376647+00', NULL);


--
-- Data for Name: ocpp_messages; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.ocpp_messages VALUES (1, 1, 'IN', 'CALL', 'BootNotification', '1001', '{"chargePointModel": "HYC150", "chargePointVendor": "Alpitronic"}', '2026-11-17 13:27:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (2, 1, 'OUT', 'CALLRESULT', NULL, '1001', '{"status": "Accepted", "interval": 300, "currentTime": "2026-01-01T00:00:00Z"}', '2026-11-17 13:27:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (3, 1, 'IN', 'CALL', 'StatusNotification', '1002', '{"status": "Available", "errorCode": "NoError", "connectorId": 1}', '2026-11-17 13:27:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (4, 1, 'OUT', 'CALL', 'RemoteStartTransaction', '1003', '{"idTag": "client-4", "connectorId": 2}', '2026-11-17 15:02:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (5, 2, 'IN', 'CALL', 'MeterValues', '2001', '{"meterValue": [], "connectorId": 1, "transactionId": 2}', '2026-11-16 10:27:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (6, 2, 'IN', 'CALLERROR', NULL, '2002', '{"errorCode": "FormationViolation", "errorDescription": "invalid payload"}', '2026-11-16 15:27:44.376647+00');
INSERT INTO public.ocpp_messages VALUES (7, 1, 'IN', 'CALL', 'Heartbeat', '3228039f-4149-4789-93f4-f9cb6754a25e', '{}', '2026-10-18 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (8, 2, 'IN', 'CALL', 'Heartbeat', 'f5a5352f-4e65-4438-99bf-df7760fd34aa', '{}', '2026-10-18 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (9, 3, 'IN', 'CALL', 'Heartbeat', '25d23ba7-c4d7-41c9-9eff-ae82aa561416', '{}', '2026-10-17 20:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (10, 1, 'IN', 'CALL', 'Heartbeat', '26b2009c-4135-443f-bd1f-aa9bc831ba5c', '{}', '2026-10-19 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (11, 2, 'IN', 'CALL', 'Heartbeat', '294e4d64-f4a6-4790-95bf-5049faad1234', '{}', '2026-10-19 00:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (12, 3, 'IN', 'CALL', 'Heartbeat', 'ce1cbce8-afe2-4740-a291-75ac80923e4d', '{}', '2026-10-19 12:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (13, 1, 'IN', 'CALL', 'Heartbeat', '81368b53-5d70-44c8-b921-1cd890f5ed18', '{}', '2026-10-19 19:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (14, 2, 'IN', 'CALL', 'Heartbeat', '81092a73-e697-4f74-905d-236a3d982af5', '{}', '2026-10-20 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (15, 3, 'IN', 'CALL', 'Heartbeat', 'e6391915-1334-4233-967c-74137d076d4e', '{}', '2026-10-19 21:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (16, 1, 'IN', 'CALL', 'Heartbeat', 'ebab1764-8074-45c3-81be-da71c4bd0fc1', '{}', '2026-10-20 23:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (17, 2, 'IN', 'CALL', 'Heartbeat', 'a8f06564-9417-4b39-af3a-f7c32b87351b', '{}', '2026-10-20 23:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (18, 3, 'IN', 'CALL', 'Heartbeat', 'aef7ae50-6db6-45f5-9600-367680295c1f', '{}', '2026-10-21 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (19, 1, 'IN', 'CALL', 'Heartbeat', 'd589f797-6a92-4422-918f-7e528eb785aa', '{}', '2026-10-22 13:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (20, 2, 'IN', 'CALL', 'Heartbeat', 'e3665f67-0def-4d50-b8a5-fd00afa643f6', '{}', '2026-10-22 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (21, 3, 'IN', 'CALL', 'Heartbeat', 'f3dde3a0-134b-4014-9149-ba5fce382220', '{}', '2026-10-21 21:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (22, 1, 'IN', 'CALL', 'Heartbeat', 'db9b6dbb-48b2-4d02-b0cb-048c0f192259', '{}', '2026-10-23 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (23, 2, 'IN', 'CALL', 'Heartbeat', '9444c806-45f6-4bb9-98c9-8e729b357557', '{}', '2026-10-23 07:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (24, 3, 'IN', 'CALL', 'Heartbeat', 'd0f8311a-4465-4d50-93c6-399b7abaa10f', '{}', '2026-10-22 19:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (25, 1, 'IN', 'CALL', 'Heartbeat', '3d7db6b3-f4c1-46b5-911e-8b3157c0a9fa', '{}', '2026-10-24 05:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (26, 2, 'IN', 'CALL', 'Heartbeat', '320aff9b-983a-4a2b-ae7f-2cc48efbf95a', '{}', '2026-10-24 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (27, 3, 'IN', 'CALL', 'Heartbeat', 'c28444a1-a4af-4c49-858f-a65c06cf6e49', '{}', '2026-10-24 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (28, 1, 'IN', 'CALL', 'Heartbeat', '8950ef6e-58b8-4f50-9a23-c397a2d6f30a', '{}', '2026-10-25 04:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (29, 2, 'IN', 'CALL', 'Heartbeat', '526c4601-a03b-4fc2-a33b-937672c4422f', '{}', '2026-10-25 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (30, 3, 'IN', 'CALL', 'Heartbeat', '85d8ca4e-9cff-464c-9ffa-42ad959a2ab4', '{}', '2026-10-25 14:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (31, 1, 'IN', 'CALL', 'Heartbeat', '99989500-4c17-40c3-af4e-420625f8351d', '{}', '2026-10-26 15:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (32, 2, 'IN', 'CALL', 'Heartbeat', 'dddf1ca3-1d64-4216-891c-b27f7b3c97dd', '{}', '2026-10-26 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (33, 3, 'IN', 'CALL', 'Heartbeat', '35afa6b9-4acc-4d46-a4a2-676faddbb5c3', '{}', '2026-10-25 20:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (34, 1, 'IN', 'CALL', 'Heartbeat', '7eab8a55-1daf-490c-843b-e416c7dabb17', '{}', '2026-10-26 20:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (35, 2, 'IN', 'CALL', 'Heartbeat', 'ec379fe9-d8ce-4e0e-8d60-0f1ad74e29dc', '{}', '2026-10-27 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (36, 3, 'IN', 'CALL', 'Heartbeat', '9c6e7960-8eca-423f-bf1e-387dc6b69e02', '{}', '2026-10-27 14:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (37, 1, 'IN', 'CALL', 'Heartbeat', '0b5cc8b0-de9c-4799-9ac8-f4521a5003a9', '{}', '2026-10-27 22:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (38, 2, 'IN', 'CALL', 'Heartbeat', 'd9678e31-816d-42ac-a212-a39bf1ba4f59', '{}', '2026-10-28 06:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (39, 3, 'IN', 'CALL', 'Heartbeat', 'ec4aea59-d73e-4883-be8f-866ad342d739', '{}', '2026-10-27 22:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (40, 1, 'IN', 'CALL', 'Heartbeat', 'be95a1d5-5b52-4c5d-a561-5b8ea308d9bb', '{}', '2026-10-29 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (41, 2, 'IN', 'CALL', 'Heartbeat', '4fc32f20-ba6b-4037-975c-96b60d6671f2', '{}', '2026-10-29 07:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (42, 3, 'IN', 'CALL', 'Heartbeat', '250b4358-c82e-4182-bcb4-17e67156278b', '{}', '2026-10-29 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (43, 1, 'IN', 'CALL', 'Heartbeat', 'a575ea4e-01fa-4d09-a3ff-2aa13ab2aeca', '{}', '2026-10-30 13:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (44, 2, 'IN', 'CALL', 'Heartbeat', '1285d9bb-e77e-472f-af38-0a53e53b2e4c', '{}', '2026-10-30 14:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (45, 3, 'IN', 'CALL', 'Heartbeat', '15fe1676-3223-4ca0-bb44-f1cc108bdbe2', '{}', '2026-10-30 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (46, 1, 'IN', 'CALL', 'Heartbeat', '09f300f0-d689-4f7a-a18c-1b2f4821371c', '{}', '2026-10-31 07:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (47, 2, 'IN', 'CALL', 'Heartbeat', '47f8f976-6223-4b20-998e-bc5c727a3919', '{}', '2026-10-31 11:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (48, 3, 'IN', 'CALL', 'Heartbeat', '069180b9-dba7-4702-828c-a67fe63ec1f6', '{}', '2026-10-31 08:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (49, 1, 'IN', 'CALL', 'Heartbeat', 'ae92a397-2a92-497a-85ae-839fcc519232', '{}', '2026-11-01 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (50, 2, 'IN', 'CALL', 'Heartbeat', 'ecef91c7-1c51-405a-87a4-724aa1a08eb4', '{}', '2026-10-31 22:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (51, 3, 'IN', 'CALL', 'Heartbeat', 'c49770a3-97e1-492f-807d-a641d2dfddee', '{}', '2026-11-01 04:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (52, 1, 'IN', 'CALL', 'Heartbeat', '75c837ee-005b-4e8a-a1ad-7977a885340f', '{}', '2026-11-02 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (53, 2, 'IN', 'CALL', 'Heartbeat', 'ec039b12-b221-47ad-9237-e420c9b82d8d', '{}', '2026-11-02 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (54, 3, 'IN', 'CALL', 'Heartbeat', '428747e9-df40-49c2-acb3-558be324ae39', '{}', '2026-11-02 00:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (55, 1, 'IN', 'CALL', 'Heartbeat', 'aff55976-8266-49a7-b6b9-788ff0dd29ff', '{}', '2026-11-02 21:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (56, 2, 'IN', 'CALL', 'Heartbeat', '9d45272d-55d2-4c1f-bd77-dbb1dab18a01', '{}', '2026-11-03 07:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (57, 3, 'IN', 'CALL', 'Heartbeat', '6c9d13d5-5dc3-456c-a44f-effa53005fff', '{}', '2026-11-02 23:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (58, 1, 'IN', 'CALL', 'Heartbeat', '43190de9-854e-4a17-8833-1d0ab0332c61', '{}', '2026-11-04 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (59, 2, 'IN', 'CALL', 'Heartbeat', '8ea7bcf2-a469-4be0-9098-ed0d9a5ef828', '{}', '2026-11-04 15:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (60, 3, 'IN', 'CALL', 'Heartbeat', '262c489b-acd5-4d90-9afb-73c544a549ca', '{}', '2026-11-04 14:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (61, 1, 'IN', 'CALL', 'Heartbeat', '39bcde0a-b47f-47c7-a59c-8d2d095e9b2b', '{}', '2026-11-05 00:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (62, 2, 'IN', 'CALL', 'Heartbeat', 'aaa4ca8d-5569-4f14-8ef0-f97604afd340', '{}', '2026-11-05 08:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (63, 3, 'IN', 'CALL', 'Heartbeat', 'dbcc8961-db8b-4b4c-a2da-6d19c237d678', '{}', '2026-11-05 04:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (64, 1, 'IN', 'CALL', 'Heartbeat', '624b71a1-6aba-448f-b041-5cb9f17db49f', '{}', '2026-11-06 10:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (65, 2, 'IN', 'CALL', 'Heartbeat', 'afdcad97-4eac-4df9-86dd-cbd3d57e7e02', '{}', '2026-11-06 10:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (66, 3, 'IN', 'CALL', 'Heartbeat', '374ef4fe-57e4-4387-a515-8bba555dd151', '{}', '2026-11-05 21:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (67, 1, 'IN', 'CALL', 'Heartbeat', '5a14f8f5-adc0-48bd-8ffe-bacae9d9a866', '{}', '2026-11-07 13:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (68, 2, 'IN', 'CALL', 'Heartbeat', '176294bc-eb81-41d9-bf1e-fc6f611509b8', '{}', '2026-11-06 19:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (69, 3, 'IN', 'CALL', 'Heartbeat', 'd803a77a-9417-4b67-b84a-80be94c79052', '{}', '2026-11-07 07:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (70, 1, 'IN', 'CALL', 'Heartbeat', 'a85079a7-03e1-43d3-a332-1e1920d99a3f', '{}', '2026-11-07 22:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (71, 2, 'IN', 'CALL', 'Heartbeat', '8dc486ce-22a0-455c-8f32-67b850f4a2b4', '{}', '2026-11-08 06:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (72, 3, 'IN', 'CALL', 'Heartbeat', '81d15b22-01ea-41b9-a6a9-cc92cd0da486', '{}', '2026-11-08 14:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (73, 1, 'IN', 'CALL', 'Heartbeat', 'f3bac128-e1f7-4730-93be-1fb5ea2b053f', '{}', '2026-11-08 21:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (74, 2, 'IN', 'CALL', 'Heartbeat', '12ada187-1938-4a23-8488-eb545c2bb7b6', '{}', '2026-11-09 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (75, 3, 'IN', 'CALL', 'Heartbeat', '0978ebf4-1d40-4134-a419-63466c5e9435', '{}', '2026-11-09 10:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (76, 1, 'IN', 'CALL', 'Heartbeat', 'de640fd4-6c06-477f-87d5-cc3034690655', '{}', '2026-11-10 06:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (77, 2, 'IN', 'CALL', 'Heartbeat', '7c6895f2-c019-4785-8dda-47d3c3bb7c55', '{}', '2026-11-10 12:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (78, 3, 'IN', 'CALL', 'Heartbeat', 'b6df05c6-33be-450a-9b01-5f8a7361c6a5', '{}', '2026-11-10 12:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (79, 1, 'IN', 'CALL', 'Heartbeat', '48b29839-a101-4f61-9d47-fed1109714a3', '{}', '2026-11-10 19:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (80, 2, 'IN', 'CALL', 'Heartbeat', '9d917681-b775-4166-9ac6-eadf250f1040', '{}', '2026-11-11 08:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (81, 3, 'IN', 'CALL', 'Heartbeat', 'b4108cd0-6e58-458c-b698-8f2a71c8b032', '{}', '2026-11-10 23:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (82, 1, 'IN', 'CALL', 'Heartbeat', '2b24d1dd-4b71-4505-bb94-8ed2130b3d59', '{}', '2026-11-12 09:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (83, 2, 'IN', 'CALL', 'Heartbeat', '88bbb2c5-abce-4e58-bda6-14dbc72b04e4', '{}', '2026-11-12 02:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (84, 3, 'IN', 'CALL', 'Heartbeat', '8e7dc7a0-48f9-4ec0-9a67-5710352a0132', '{}', '2026-11-12 13:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (85, 1, 'IN', 'CALL', 'Heartbeat', 'b2e3c675-a929-4d6b-bd8d-5fe7b12f31ce', '{}', '2026-11-12 23:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (86, 2, 'IN', 'CALL', 'Heartbeat', 'e810ab7d-b5e7-4c69-8633-9bc804244acc', '{}', '2026-11-12 22:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (87, 3, 'IN', 'CALL', 'Heartbeat', '3f6518c3-3697-43d8-b57e-6738354b07b0', '{}', '2026-11-13 13:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (88, 1, 'IN', 'CALL', 'Heartbeat', '15331a67-a1c7-4ce7-8bff-a9957abb44eb', '{}', '2026-11-14 08:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (89, 2, 'IN', 'CALL', 'Heartbeat', '8aaa7c83-016a-48aa-874e-e68fe45c381c', '{}', '2026-11-14 01:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (90, 3, 'IN', 'CALL', 'Heartbeat', 'cb197a7d-c239-48b8-b3e0-1563d1cbe4d0', '{}', '2026-11-14 10:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (91, 1, 'IN', 'CALL', 'Heartbeat', '30ae5f39-4e44-404c-990a-6675fbfd90e5', '{}', '2026-11-15 11:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (92, 2, 'IN', 'CALL', 'Heartbeat', 'da81c7c4-58e5-4e9e-bb43-ffd3d4bf55c0', '{}', '2026-11-15 11:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (93, 3, 'IN', 'CALL', 'Heartbeat', '60be6127-7349-4eec-b6fe-b1f33735a098', '{}', '2026-11-15 03:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (94, 1, 'IN', 'CALL', 'Heartbeat', 'acb61b38-2b2a-44fa-8049-dca14d7da469', '{}', '2026-11-16 12:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (95, 2, 'IN', 'CALL', 'Heartbeat', 'f2072596-4325-43e0-b465-c692744c7bd3', '{}', '2026-11-16 10:27:46.284518+00');
INSERT INTO public.ocpp_messages VALUES (96, 3, 'IN', 'CALL', 'Heartbeat', '5642c68e-ee51-4ff9-a322-522a71801596', '{}', '2026-11-16 15:27:46.284518+00');


--
-- Data for Name: partner_contracts; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.partner_contracts VALUES (1, 2, 'Д-2025/014', '2026-05-01', '2027-05-01', 'ACTIVE', 'contracts/energoset-2025.pdf', NULL, '2026-11-17 15:27:45.67429+00');
INSERT INTO public.partner_contracts VALUES (2, 3, 'Д-2024/077', '2025-10-13', '2026-10-13', 'EXPIRED', 'contracts/greencharge-2024.pdf', NULL, '2026-11-17 15:27:45.675655+00');


--
-- Data for Name: payments; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.payments VALUES (1, 4, 1, 5000.00, 'RUB', 'CARD', 'SUCCESS', 'ext_card_100001', '2026-11-14 15:27:44.376647+00');
INSERT INTO public.payments VALUES (2, 5, 3, 2000.00, 'RUB', 'APPLE_PAY', 'SUCCESS', 'ext_apple_200002', '2026-11-15 15:27:44.376647+00');
INSERT INTO public.payments VALUES (3, 2, 6, 10000.00, 'RUB', 'GOOGLE_PAY', 'SUCCESS', 'ext_google_300003', '2026-11-12 15:27:44.376647+00');
INSERT INTO public.payments VALUES (4, 5, NULL, 300.00, 'RUB', 'PAYPAL', 'FAILED', 'ext_paypal_400004', '2026-11-16 15:27:44.376647+00');
INSERT INTO public.payments VALUES (5, 4, NULL, 1489.06, 'RUB', 'CARD', 'SUCCESS', 'demo_4_0_6603', '2026-11-04 10:27:46.284518+00');
INSERT INTO public.payments VALUES (6, 4, NULL, 2033.82, 'RUB', 'GOOGLE_PAY', 'SUCCESS', 'demo_4_1_8148', '2026-10-27 14:27:46.284518+00');
INSERT INTO public.payments VALUES (7, 4, NULL, 2617.58, 'RUB', 'GOOGLE_PAY', 'SUCCESS', 'demo_4_2_2216', '2026-11-09 09:27:46.284518+00');
INSERT INTO public.payments VALUES (8, 5, NULL, 1057.84, 'RUB', 'CARD', 'SUCCESS', 'demo_5_0_1034', '2026-10-24 11:27:46.284518+00');
INSERT INTO public.payments VALUES (9, 5, NULL, 2593.58, 'RUB', 'APPLE_PAY', 'SUCCESS', 'demo_5_1_1679', '2026-10-24 05:27:46.284518+00');
INSERT INTO public.payments VALUES (10, 5, NULL, 2078.92, 'RUB', 'CARD', 'SUCCESS', 'demo_5_2_4281', '2026-10-27 02:27:46.284518+00');


--
-- Data for Name: stations; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.stations VALUES (2, 'CP-002', 'ЗС «Энергия»', 'адрес1', 55.749800, 37.592100, 'ONLINE', 3, '2026-11-17 15:23:44.376647+00', '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:44.376647+00', 'PUBLIC', '{CARD}');
INSERT INTO public.stations VALUES (3, 'CP-003', 'ЗС «Бензина.Нет»', 'адрес2', 55.731100, 37.601400, 'MAINTENANCE', 3, '2026-11-14 15:27:44.376647+00', '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:44.376647+00', 'PUBLIC', '{CARD}');
INSERT INTO public.stations VALUES (1, 'CP-001', 'ЗС «Энергжи»', 'адрес3', 55.764900, 37.605200, 'ONLINE', 2, '2026-11-17 15:03:27.149393+00', '2026-11-17 15:27:44.376647+00', '2026-11-17 15:28:27.149393+00', 'PUBLIC', '{CARD}');


--
-- Data for Name: tariffs; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.tariffs VALUES (1, 'Базовый (день)', 'RUB', 50.00, 29.0000, 0.0000, 100.00, '2026-05-21 15:27:44.376647+00', NULL, true, 1, '2026-11-17 15:27:44.376647+00', 0.00, NULL, NULL, 0.00, 0);
INSERT INTO public.tariffs VALUES (2, 'Ночной', 'RUB', 0.00, 24.0000, 0.0000, 100.00, '2026-05-21 15:27:44.376647+00', NULL, true, 1, '2026-11-17 15:27:44.376647+00', 0.00, NULL, NULL, 0.00, 0);
INSERT INTO public.tariffs VALUES (3, 'Быстрый DC (партнёрский)', 'RUB', 100.00, 32.5000, 2.0000, 150.00, '2026-08-19 15:27:44.376647+00', NULL, true, 1, '2026-11-17 15:27:44.376647+00', 0.00, NULL, NULL, 0.00, 0);
INSERT INTO public.tariffs VALUES (4, 'Архивный 2025', 'RUB', 30.00, 25.0000, 0.0000, 0.00, '2025-10-13 15:27:44.376647+00', '2026-05-01 15:27:44.376647+00', false, 1, '2026-11-17 15:27:44.376647+00', 0.00, NULL, NULL, 0.00, 0);


--
-- Data for Name: users; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.users VALUES (3, 'partner@greencharge.local', '$pbkdf2-sha256$120000$GMhqfo0Tb8kzVhTsaTZFXw==$qsIzJMC8MkAihw4BpsMD2YLdqtozhOA92SE86aA768o=', 'ООО «ГринЧардж»', '+79000000003', 'PARTNER', 'ACTIVE', 'ru', NULL, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:44.376647+00', NULL, '{EMAIL}', '{}');
INSERT INTO public.users VALUES (5, 'petrova@example.com', '$pbkdf2-sha256$120000$AVkyxLIEx1OMCSG5hSGqpw==$s2vU66mesI3pKTdZy1YsY4g5YNj0WjjiEzr2Abf22/A=', 'Петрова Анна Сергеевна', '+79000000005', 'CLIENT', 'ACTIVE', 'ru', NULL, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:45.671057+00', 'Москва', '{EMAIL,APPLE}', '{}');
INSERT INTO public.users VALUES (4, 'ivanov@example.com', '$pbkdf2-sha256$120000$h2y53XryWaovhkvESjY5sw==$qYP1INC1qdtK/EBRjVu/+D/OxLj/U5WdPjtcZqjW+MU=', 'Иванов И. И.', NULL, 'CLIENT', 'ACTIVE', 'ru', NULL, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:55.133176+00', 'Москва', '{EMAIL}', '{}');
INSERT INTO public.users VALUES (2, 'partner@energoset.local', '$pbkdf2-sha256$120000$Xzk+dLWezhjZd6v2Wv3epA==$h40bOU1AyT9GYB8k8nAxsWEIxEV9s7kpo0EMLbiRNvI=', 'ООО «ЭнергоСеть»', '+79000000002', 'PARTNER', 'ACTIVE', 'ru', NULL, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:55.188445+00', NULL, '{EMAIL}', '{}');
INSERT INTO public.users VALUES (6, 'operator@energoset.local', '$pbkdf2-sha256$120000$0Y+fOfoMzX+od4Pc3zGBRg==$zwq1vF2O83+ppwWnQpkAM/6fxpsoXPyx991LOTdfuzg=000', 'Оператор ЭнергоСеть', '+79000000006', 'CLIENT', 'ACTIVE', 'ru', 2, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:27:55.319564+00', 'Московская область', '{EMAIL}', '{"clients": true, "reports": true, "tariffs": false, "payments": false, "sessions": true, "stations": true, "dashboard": true, "employees": false}');
INSERT INTO public.users VALUES (1, 'admin@evcharge.local', '$pbkdf2-sha256$120000$db3E+M5Ot8UmZ5ibsAt7ug==$56NoMcHA1N6gs8pHaZwCxVlz7rZ6nL5dpPtjaGHzO4k=', 'Администратор платформы', '+79000000001', 'ADMIN', 'ACTIVE', 'ru', NULL, '2026-11-17 15:27:44.376647+00', '2026-11-17 15:28:16.807624+00', NULL, '{EMAIL}', '{}');


--
-- Data for Name: wallet_transactions; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.wallet_transactions VALUES (1, 3, 'TOPUP', 5000.00, 'RUB', 5000.00, 'payment', 1, 'Пополнение картой', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (2, 3, 'CHARGE', -1541.25, 'RUB', 3458.75, 'session', 1, 'Оплата сессии №1', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (3, 4, 'TOPUP', 2000.00, 'RUB', 2000.00, 'payment', 2, 'Пополнение через Apple Pay', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (4, 4, 'CHARGE', -577.80, 'RUB', 1422.20, 'session', 2, 'Оплата сессии №2', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (5, 4, 'REFUND', 100.00, 'RUB', 1522.20, 'payment', 2, 'Частичный возврат по платежу', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (6, 2, 'TOPUP', 10000.00, 'RUB', 10000.00, 'payment', 3, 'Пополнение корпоративного кошелька', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (7, 2, 'COMMISSION', -500.00, 'RUB', 9500.00, 'payment', 3, 'Комиссия платформы за месяц', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (8, 5, 'TOPUP', 1000.00, 'RUB', 1000.00, 'payment', 4, 'Пополнение сотрудником партнёра', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallet_transactions VALUES (9, 3, 'CHARGE', -1583.22, 'RUB', 1875.53, 'session', 5, 'Оплата сессии', '2026-11-17 15:27:46.30059+00');
INSERT INTO public.wallet_transactions VALUES (10, 4, 'CHARGE', -181.95, 'RUB', 1340.25, 'session', 7, 'Оплата сессии', '2026-11-17 15:27:46.30983+00');
INSERT INTO public.wallet_transactions VALUES (11, 4, 'CHARGE', -90.98, 'RUB', 1249.27, 'session', 8, 'Оплата сессии', '2026-11-17 15:27:46.315084+00');
INSERT INTO public.wallet_transactions VALUES (12, 3, 'CHARGE', -1277.83, 'RUB', 597.70, 'session', 9, 'Оплата сессии', '2026-11-17 15:27:46.32383+00');
INSERT INTO public.wallet_transactions VALUES (13, 4, 'CHARGE', -415.40, 'RUB', 833.87, 'session', 11, 'Оплата сессии', '2026-11-17 15:27:46.332439+00');
INSERT INTO public.wallet_transactions VALUES (14, 4, 'CHARGE', -87.00, 'RUB', 746.87, 'session', 12, 'Оплата сессии', '2026-11-17 15:27:46.336606+00');
INSERT INTO public.wallet_transactions VALUES (15, 4, 'CHARGE', -492.94, 'RUB', 253.93, 'session', 13, 'Оплата сессии', '2026-11-17 15:27:46.339173+00');
INSERT INTO public.wallet_transactions VALUES (16, 3, 'TOPUP', 2142.34, 'RUB', 2740.04, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.342406+00');
INSERT INTO public.wallet_transactions VALUES (17, 3, 'CHARGE', -642.34, 'RUB', 2097.70, 'session', 14, 'Оплата сессии', '2026-11-17 15:27:46.343124+00');
INSERT INTO public.wallet_transactions VALUES (18, 4, 'CHARGE', -179.11, 'RUB', 74.82, 'session', 16, 'Оплата сессии', '2026-11-17 15:27:46.352351+00');
INSERT INTO public.wallet_transactions VALUES (19, 3, 'TOPUP', 4387.98, 'RUB', 6485.68, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.355899+00');
INSERT INTO public.wallet_transactions VALUES (20, 3, 'CHARGE', -2887.98, 'RUB', 3597.70, 'session', 17, 'Оплата сессии', '2026-11-17 15:27:46.356603+00');
INSERT INTO public.wallet_transactions VALUES (21, 3, 'TOPUP', 5124.06, 'RUB', 8721.76, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.359546+00');
INSERT INTO public.wallet_transactions VALUES (22, 3, 'CHARGE', -3624.06, 'RUB', 5097.70, 'session', 18, 'Оплата сессии', '2026-11-17 15:27:46.359963+00');
INSERT INTO public.wallet_transactions VALUES (23, 4, 'TOPUP', 1940.02, 'RUB', 2014.84, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.364422+00');
INSERT INTO public.wallet_transactions VALUES (24, 4, 'CHARGE', -440.02, 'RUB', 1574.82, 'session', 19, 'Оплата сессии', '2026-11-17 15:27:46.364958+00');
INSERT INTO public.wallet_transactions VALUES (25, 3, 'CHARGE', -207.79, 'RUB', 4889.91, 'session', 20, 'Оплата сессии', '2026-11-17 15:27:46.368258+00');
INSERT INTO public.wallet_transactions VALUES (26, 3, 'CHARGE', -257.41, 'RUB', 4632.50, 'session', 21, 'Оплата сессии', '2026-11-17 15:27:46.371172+00');
INSERT INTO public.wallet_transactions VALUES (27, 3, 'CHARGE', -868.83, 'RUB', 3763.67, 'session', 22, 'Оплата сессии', '2026-11-17 15:27:46.373453+00');
INSERT INTO public.wallet_transactions VALUES (28, 3, 'CHARGE', -1364.16, 'RUB', 2399.51, 'session', 23, 'Оплата сессии', '2026-11-17 15:27:46.377267+00');
INSERT INTO public.wallet_transactions VALUES (29, 3, 'CHARGE', -172.49, 'RUB', 2227.02, 'session', 24, 'Оплата сессии', '2026-11-17 15:27:46.381384+00');
INSERT INTO public.wallet_transactions VALUES (30, 4, 'CHARGE', -1521.01, 'RUB', 53.81, 'session', 25, 'Оплата сессии', '2026-11-17 15:27:46.384225+00');
INSERT INTO public.wallet_transactions VALUES (31, 4, 'TOPUP', 2477.25, 'RUB', 2531.06, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.386465+00');
INSERT INTO public.wallet_transactions VALUES (32, 4, 'CHARGE', -977.25, 'RUB', 1553.81, 'session', 26, 'Оплата сессии', '2026-11-17 15:27:46.386887+00');
INSERT INTO public.wallet_transactions VALUES (33, 3, 'CHARGE', -742.25, 'RUB', 1484.77, 'session', 27, 'Оплата сессии', '2026-11-17 15:27:46.389533+00');
INSERT INTO public.wallet_transactions VALUES (34, 3, 'CHARGE', -308.30, 'RUB', 1176.47, 'session', 28, 'Оплата сессии', '2026-11-17 15:27:46.392489+00');
INSERT INTO public.wallet_transactions VALUES (35, 3, 'CHARGE', -301.63, 'RUB', 874.84, 'session', 29, 'Оплата сессии', '2026-11-17 15:27:46.397178+00');
INSERT INTO public.wallet_transactions VALUES (36, 4, 'CHARGE', -1133.61, 'RUB', 420.20, 'session', 30, 'Оплата сессии', '2026-11-17 15:27:46.400788+00');
INSERT INTO public.wallet_transactions VALUES (37, 4, 'TOPUP', 2394.71, 'RUB', 2814.91, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.40312+00');
INSERT INTO public.wallet_transactions VALUES (38, 4, 'CHARGE', -894.71, 'RUB', 1920.20, 'session', 31, 'Оплата сессии', '2026-11-17 15:27:46.403667+00');
INSERT INTO public.wallet_transactions VALUES (39, 3, 'CHARGE', -170.20, 'RUB', 704.64, 'session', 33, 'Оплата сессии', '2026-11-17 15:27:46.411409+00');
INSERT INTO public.wallet_transactions VALUES (40, 4, 'CHARGE', -295.49, 'RUB', 1624.71, 'session', 34, 'Оплата сессии', '2026-11-17 15:27:46.414696+00');
INSERT INTO public.wallet_transactions VALUES (41, 3, 'CHARGE', -218.03, 'RUB', 486.61, 'session', 35, 'Оплата сессии', '2026-11-17 15:27:46.417113+00');
INSERT INTO public.wallet_transactions VALUES (42, 4, 'CHARGE', -1535.74, 'RUB', 88.97, 'session', 36, 'Оплата сессии', '2026-11-17 15:27:46.419395+00');
INSERT INTO public.wallet_transactions VALUES (43, 3, 'TOPUP', 3835.36, 'RUB', 4321.97, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.424249+00');
INSERT INTO public.wallet_transactions VALUES (44, 3, 'CHARGE', -2335.36, 'RUB', 1986.61, 'session', 37, 'Оплата сессии', '2026-11-17 15:27:46.424721+00');
INSERT INTO public.wallet_transactions VALUES (45, 4, 'TOPUP', 1897.54, 'RUB', 1986.51, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.427787+00');
INSERT INTO public.wallet_transactions VALUES (46, 4, 'CHARGE', -397.54, 'RUB', 1588.97, 'session', 38, 'Оплата сессии', '2026-11-17 15:27:46.428234+00');
INSERT INTO public.wallet_transactions VALUES (47, 4, 'CHARGE', -306.74, 'RUB', 1282.23, 'session', 39, 'Оплата сессии', '2026-11-17 15:27:46.432081+00');
INSERT INTO public.wallet_transactions VALUES (48, 4, 'CHARGE', -310.97, 'RUB', 971.26, 'session', 40, 'Оплата сессии', '2026-11-17 15:27:46.436287+00');
INSERT INTO public.wallet_transactions VALUES (49, 3, 'TOPUP', 4409.86, 'RUB', 6396.47, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.441663+00');
INSERT INTO public.wallet_transactions VALUES (50, 3, 'CHARGE', -2909.86, 'RUB', 3486.61, 'session', 41, 'Оплата сессии', '2026-11-17 15:27:46.442024+00');
INSERT INTO public.wallet_transactions VALUES (51, 4, 'TOPUP', 5572.91, 'RUB', 6544.17, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.448317+00');
INSERT INTO public.wallet_transactions VALUES (52, 4, 'CHARGE', -4072.91, 'RUB', 2471.26, 'session', 43, 'Оплата сессии', '2026-11-17 15:27:46.448728+00');
INSERT INTO public.wallet_transactions VALUES (53, 3, 'CHARGE', -2825.33, 'RUB', 661.28, 'session', 44, 'Оплата сессии', '2026-11-17 15:27:46.451612+00');
INSERT INTO public.wallet_transactions VALUES (54, 3, 'TOPUP', 2870.66, 'RUB', 3531.94, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.453846+00');
INSERT INTO public.wallet_transactions VALUES (55, 3, 'CHARGE', -1370.66, 'RUB', 2161.28, 'session', 45, 'Оплата сессии', '2026-11-17 15:27:46.454184+00');
INSERT INTO public.wallet_transactions VALUES (56, 3, 'CHARGE', -1303.18, 'RUB', 858.10, 'session', 47, 'Оплата сессии', '2026-11-17 15:27:46.459962+00');
INSERT INTO public.wallet_transactions VALUES (57, 3, 'CHARGE', -363.74, 'RUB', 494.36, 'session', 48, 'Оплата сессии', '2026-11-17 15:27:46.463869+00');
INSERT INTO public.wallet_transactions VALUES (58, 3, 'TOPUP', 2762.21, 'RUB', 3256.57, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.466621+00');
INSERT INTO public.wallet_transactions VALUES (59, 3, 'CHARGE', -1262.21, 'RUB', 1994.36, 'session', 49, 'Оплата сессии', '2026-11-17 15:27:46.467076+00');
INSERT INTO public.wallet_transactions VALUES (60, 3, 'CHARGE', -331.37, 'RUB', 1662.99, 'session', 50, 'Оплата сессии', '2026-11-17 15:27:46.46966+00');
INSERT INTO public.wallet_transactions VALUES (61, 3, 'TOPUP', 4455.85, 'RUB', 6118.84, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.472449+00');
INSERT INTO public.wallet_transactions VALUES (62, 3, 'CHARGE', -2955.85, 'RUB', 3162.99, 'session', 51, 'Оплата сессии', '2026-11-17 15:27:46.472935+00');
INSERT INTO public.wallet_transactions VALUES (63, 3, 'CHARGE', -3130.89, 'RUB', 32.10, 'session', 52, 'Оплата сессии', '2026-11-17 15:27:46.476093+00');
INSERT INTO public.wallet_transactions VALUES (64, 4, 'CHARGE', -255.90, 'RUB', 2215.36, 'session', 53, 'Оплата сессии', '2026-11-17 15:27:46.479485+00');
INSERT INTO public.wallet_transactions VALUES (65, 4, 'CHARGE', -624.09, 'RUB', 1591.27, 'session', 54, 'Оплата сессии', '2026-11-17 15:27:46.482803+00');
INSERT INTO public.wallet_transactions VALUES (66, 3, 'TOPUP', 1883.88, 'RUB', 1915.98, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.487258+00');
INSERT INTO public.wallet_transactions VALUES (67, 3, 'CHARGE', -383.88, 'RUB', 1532.10, 'session', 55, 'Оплата сессии', '2026-11-17 15:27:46.488546+00');
INSERT INTO public.wallet_transactions VALUES (68, 3, 'CHARGE', -538.22, 'RUB', 993.88, 'session', 56, 'Оплата сессии', '2026-11-17 15:27:46.492446+00');
INSERT INTO public.wallet_transactions VALUES (69, 4, 'CHARGE', -361.06, 'RUB', 1230.21, 'session', 57, 'Оплата сессии', '2026-11-17 15:27:46.495788+00');
INSERT INTO public.wallet_transactions VALUES (70, 4, 'TOPUP', 5086.72, 'RUB', 6316.93, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.501046+00');
INSERT INTO public.wallet_transactions VALUES (71, 4, 'CHARGE', -3586.72, 'RUB', 2730.21, 'session', 58, 'Оплата сессии', '2026-11-17 15:27:46.501439+00');
INSERT INTO public.wallet_transactions VALUES (72, 4, 'CHARGE', -1396.52, 'RUB', 1333.69, 'session', 59, 'Оплата сессии', '2026-11-17 15:27:46.505093+00');
INSERT INTO public.wallet_transactions VALUES (73, 4, 'TOPUP', 5069.00, 'RUB', 6402.69, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.50786+00');
INSERT INTO public.wallet_transactions VALUES (74, 4, 'CHARGE', -3569.00, 'RUB', 2833.69, 'session', 60, 'Оплата сессии', '2026-11-17 15:27:46.508318+00');
INSERT INTO public.wallet_transactions VALUES (75, 3, 'TOPUP', 4881.14, 'RUB', 5875.02, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.510833+00');
INSERT INTO public.wallet_transactions VALUES (76, 3, 'CHARGE', -3381.14, 'RUB', 2493.88, 'session', 61, 'Оплата сессии', '2026-11-17 15:27:46.511279+00');
INSERT INTO public.wallet_transactions VALUES (77, 3, 'CHARGE', -218.61, 'RUB', 2275.27, 'session', 62, 'Оплата сессии', '2026-11-17 15:27:46.514174+00');
INSERT INTO public.wallet_transactions VALUES (78, 3, 'TOPUP', 4555.09, 'RUB', 6830.36, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.519187+00');
INSERT INTO public.wallet_transactions VALUES (79, 3, 'CHARGE', -3055.09, 'RUB', 3775.27, 'session', 63, 'Оплата сессии', '2026-11-17 15:27:46.519739+00');
INSERT INTO public.wallet_transactions VALUES (80, 4, 'CHARGE', -1903.64, 'RUB', 930.05, 'session', 64, 'Оплата сессии', '2026-11-17 15:27:46.523043+00');
INSERT INTO public.wallet_transactions VALUES (81, 3, 'CHARGE', -1430.20, 'RUB', 2345.07, 'session', 65, 'Оплата сессии', '2026-11-17 15:27:46.526783+00');
INSERT INTO public.wallet_transactions VALUES (82, 4, 'CHARGE', -157.51, 'RUB', 772.54, 'session', 66, 'Оплата сессии', '2026-11-17 15:27:46.531059+00');
INSERT INTO public.wallet_transactions VALUES (83, 4, 'TOPUP', 2558.56, 'RUB', 3331.10, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.533652+00');
INSERT INTO public.wallet_transactions VALUES (84, 4, 'CHARGE', -1058.56, 'RUB', 2272.54, 'session', 67, 'Оплата сессии', '2026-11-17 15:27:46.534141+00');
INSERT INTO public.wallet_transactions VALUES (85, 4, 'CHARGE', -643.32, 'RUB', 1629.22, 'session', 68, 'Оплата сессии', '2026-11-17 15:27:46.537385+00');
INSERT INTO public.wallet_transactions VALUES (86, 4, 'TOPUP', 6340.98, 'RUB', 7970.20, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.540727+00');
INSERT INTO public.wallet_transactions VALUES (87, 4, 'CHARGE', -4840.98, 'RUB', 3129.22, 'session', 69, 'Оплата сессии', '2026-11-17 15:27:46.541205+00');
INSERT INTO public.wallet_transactions VALUES (88, 4, 'CHARGE', -217.63, 'RUB', 2911.59, 'session', 70, 'Оплата сессии', '2026-11-17 15:27:46.543787+00');
INSERT INTO public.wallet_transactions VALUES (89, 4, 'CHARGE', -969.27, 'RUB', 1942.32, 'session', 71, 'Оплата сессии', '2026-11-17 15:27:46.548987+00');
INSERT INTO public.wallet_transactions VALUES (90, 4, 'CHARGE', -1780.84, 'RUB', 161.48, 'session', 72, 'Оплата сессии', '2026-11-17 15:27:46.553026+00');
INSERT INTO public.wallet_transactions VALUES (91, 4, 'TOPUP', 4930.28, 'RUB', 5091.76, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.55707+00');
INSERT INTO public.wallet_transactions VALUES (92, 4, 'CHARGE', -3430.28, 'RUB', 1661.48, 'session', 73, 'Оплата сессии', '2026-11-17 15:27:46.557586+00');
INSERT INTO public.wallet_transactions VALUES (93, 4, 'CHARGE', -1126.78, 'RUB', 534.70, 'session', 74, 'Оплата сессии', '2026-11-17 15:27:46.559892+00');
INSERT INTO public.wallet_transactions VALUES (94, 3, 'CHARGE', -1538.83, 'RUB', 806.24, 'session', 75, 'Оплата сессии', '2026-11-17 15:27:46.563025+00');
INSERT INTO public.wallet_transactions VALUES (95, 4, 'CHARGE', -266.54, 'RUB', 268.16, 'session', 76, 'Оплата сессии', '2026-11-17 15:27:46.565937+00');
INSERT INTO public.wallet_transactions VALUES (96, 4, 'CHARGE', -86.28, 'RUB', 181.88, 'session', 77, 'Оплата сессии', '2026-11-17 15:27:46.56893+00');
INSERT INTO public.wallet_transactions VALUES (97, 3, 'TOPUP', 3987.12, 'RUB', 4793.36, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.575459+00');
INSERT INTO public.wallet_transactions VALUES (98, 3, 'CHARGE', -2487.12, 'RUB', 2306.24, 'session', 79, 'Оплата сессии', '2026-11-17 15:27:46.576005+00');
INSERT INTO public.wallet_transactions VALUES (99, 3, 'CHARGE', -918.26, 'RUB', 1387.98, 'session', 80, 'Оплата сессии', '2026-11-17 15:27:46.579898+00');
INSERT INTO public.wallet_transactions VALUES (100, 3, 'CHARGE', -966.43, 'RUB', 421.55, 'session', 81, 'Оплата сессии', '2026-11-17 15:27:46.583652+00');
INSERT INTO public.wallet_transactions VALUES (101, 3, 'TOPUP', 6633.24, 'RUB', 7054.79, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.586234+00');
INSERT INTO public.wallet_transactions VALUES (102, 3, 'CHARGE', -5133.24, 'RUB', 1921.55, 'session', 82, 'Оплата сессии', '2026-11-17 15:27:46.586728+00');
INSERT INTO public.wallet_transactions VALUES (103, 4, 'TOPUP', 1938.86, 'RUB', 2120.74, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.589374+00');
INSERT INTO public.wallet_transactions VALUES (104, 4, 'CHARGE', -438.86, 'RUB', 1681.88, 'session', 83, 'Оплата сессии', '2026-11-17 15:27:46.589987+00');
INSERT INTO public.wallet_transactions VALUES (105, 4, 'TOPUP', 4095.03, 'RUB', 5776.91, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.595195+00');
INSERT INTO public.wallet_transactions VALUES (106, 4, 'CHARGE', -2595.03, 'RUB', 3181.88, 'session', 84, 'Оплата сессии', '2026-11-17 15:27:46.595722+00');
INSERT INTO public.wallet_transactions VALUES (107, 3, 'CHARGE', -453.19, 'RUB', 1468.36, 'session', 85, 'Оплата сессии', '2026-11-17 15:27:46.599428+00');
INSERT INTO public.wallet_transactions VALUES (108, 4, 'CHARGE', -1166.96, 'RUB', 2014.92, 'session', 86, 'Оплата сессии', '2026-11-17 15:27:46.60288+00');
INSERT INTO public.wallet_transactions VALUES (109, 3, 'CHARGE', -1133.04, 'RUB', 335.32, 'session', 88, 'Оплата сессии', '2026-11-17 15:27:46.608321+00');
INSERT INTO public.wallet_transactions VALUES (110, 3, 'TOPUP', 1989.09, 'RUB', 2324.41, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.612564+00');
INSERT INTO public.wallet_transactions VALUES (111, 3, 'CHARGE', -489.09, 'RUB', 1835.32, 'session', 89, 'Оплата сессии', '2026-11-17 15:27:46.613054+00');
INSERT INTO public.wallet_transactions VALUES (112, 4, 'CHARGE', -579.60, 'RUB', 1435.32, 'session', 90, 'Оплата сессии', '2026-11-17 15:27:46.616043+00');
INSERT INTO public.wallet_transactions VALUES (113, 3, 'CHARGE', -118.13, 'RUB', 1717.19, 'session', 91, 'Оплата сессии', '2026-11-17 15:27:46.618542+00');
INSERT INTO public.wallet_transactions VALUES (114, 3, 'CHARGE', -98.38, 'RUB', 1618.81, 'session', 92, 'Оплата сессии', '2026-11-17 15:27:46.62192+00');
INSERT INTO public.wallet_transactions VALUES (115, 3, 'CHARGE', -929.54, 'RUB', 689.27, 'session', 93, 'Оплата сессии', '2026-11-17 15:27:46.625243+00');
INSERT INTO public.wallet_transactions VALUES (116, 3, 'CHARGE', -523.58, 'RUB', 165.69, 'session', 94, 'Оплата сессии', '2026-11-17 15:27:46.629298+00');
INSERT INTO public.wallet_transactions VALUES (117, 4, 'TOPUP', 3916.86, 'RUB', 5352.18, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.631991+00');
INSERT INTO public.wallet_transactions VALUES (118, 4, 'CHARGE', -2416.86, 'RUB', 2935.32, 'session', 95, 'Оплата сессии', '2026-11-17 15:27:46.632483+00');
INSERT INTO public.wallet_transactions VALUES (119, 3, 'TOPUP', 2638.40, 'RUB', 2804.09, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.636262+00');
INSERT INTO public.wallet_transactions VALUES (120, 3, 'CHARGE', -1138.40, 'RUB', 1665.69, 'session', 96, 'Оплата сессии', '2026-11-17 15:27:46.636828+00');
INSERT INTO public.wallet_transactions VALUES (121, 4, 'CHARGE', -677.25, 'RUB', 2258.07, 'session', 97, 'Оплата сессии', '2026-11-17 15:27:46.63991+00');
INSERT INTO public.wallet_transactions VALUES (122, 3, 'CHARGE', -892.97, 'RUB', 772.72, 'session', 98, 'Оплата сессии', '2026-11-17 15:27:46.644534+00');
INSERT INTO public.wallet_transactions VALUES (123, 4, 'CHARGE', -270.67, 'RUB', 1987.40, 'session', 99, 'Оплата сессии', '2026-11-17 15:27:46.649243+00');
INSERT INTO public.wallet_transactions VALUES (124, 3, 'CHARGE', -107.26, 'RUB', 665.46, 'session', 102, 'Оплата сессии', '2026-11-17 15:27:46.657482+00');
INSERT INTO public.wallet_transactions VALUES (125, 4, 'CHARGE', -274.75, 'RUB', 1712.65, 'session', 103, 'Оплата сессии', '2026-11-17 15:27:46.661403+00');
INSERT INTO public.wallet_transactions VALUES (126, 3, 'CHARGE', -233.78, 'RUB', 431.68, 'session', 104, 'Оплата сессии', '2026-11-17 15:27:46.665279+00');
INSERT INTO public.wallet_transactions VALUES (127, 4, 'CHARGE', -847.97, 'RUB', 864.68, 'session', 105, 'Оплата сессии', '2026-11-17 15:27:46.66835+00');
INSERT INTO public.wallet_transactions VALUES (128, 4, 'CHARGE', -710.28, 'RUB', 154.40, 'session', 106, 'Оплата сессии', '2026-11-17 15:27:46.673441+00');
INSERT INTO public.wallet_transactions VALUES (129, 3, 'TOPUP', 6179.84, 'RUB', 6611.52, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.676988+00');
INSERT INTO public.wallet_transactions VALUES (130, 3, 'CHARGE', -4679.84, 'RUB', 1931.68, 'session', 107, 'Оплата сессии', '2026-11-17 15:27:46.677402+00');
INSERT INTO public.wallet_transactions VALUES (131, 3, 'CHARGE', -429.55, 'RUB', 1502.13, 'session', 108, 'Оплата сессии', '2026-11-17 15:27:46.681164+00');
INSERT INTO public.wallet_transactions VALUES (132, 3, 'TOPUP', 3440.40, 'RUB', 4942.53, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.684695+00');
INSERT INTO public.wallet_transactions VALUES (133, 3, 'CHARGE', -1940.40, 'RUB', 3002.13, 'session', 109, 'Оплата сессии', '2026-11-17 15:27:46.685205+00');
INSERT INTO public.wallet_transactions VALUES (134, 4, 'CHARGE', -75.00, 'RUB', 79.40, 'session', 110, 'Оплата сессии', '2026-11-17 15:27:46.68832+00');
INSERT INTO public.wallet_transactions VALUES (135, 3, 'CHARGE', -1248.66, 'RUB', 1753.47, 'session', 111, 'Оплата сессии', '2026-11-17 15:27:46.694711+00');
INSERT INTO public.wallet_transactions VALUES (136, 3, 'CHARGE', -1724.58, 'RUB', 28.89, 'session', 113, 'Оплата сессии', '2026-11-17 15:27:46.701468+00');
INSERT INTO public.wallet_transactions VALUES (137, 3, 'TOPUP', 1629.22, 'RUB', 1658.11, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.705145+00');
INSERT INTO public.wallet_transactions VALUES (138, 3, 'CHARGE', -129.22, 'RUB', 1528.89, 'session', 114, 'Оплата сессии', '2026-11-17 15:27:46.705647+00');
INSERT INTO public.wallet_transactions VALUES (139, 3, 'CHARGE', -401.57, 'RUB', 1127.32, 'session', 115, 'Оплата сессии', '2026-11-17 15:27:46.708045+00');
INSERT INTO public.wallet_transactions VALUES (140, 3, 'CHARGE', -606.24, 'RUB', 521.08, 'session', 116, 'Оплата сессии', '2026-11-17 15:27:46.713542+00');
INSERT INTO public.wallet_transactions VALUES (141, 3, 'CHARGE', -449.36, 'RUB', 71.72, 'session', 117, 'Оплата сессии', '2026-11-17 15:27:46.716971+00');
INSERT INTO public.wallet_transactions VALUES (142, 3, 'TOPUP', 1731.72, 'RUB', 1803.44, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.720345+00');
INSERT INTO public.wallet_transactions VALUES (143, 3, 'CHARGE', -231.72, 'RUB', 1571.72, 'session', 118, 'Оплата сессии', '2026-11-17 15:27:46.720744+00');
INSERT INTO public.wallet_transactions VALUES (144, 4, 'TOPUP', 1895.74, 'RUB', 1975.14, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.72548+00');
INSERT INTO public.wallet_transactions VALUES (145, 4, 'CHARGE', -395.74, 'RUB', 1579.40, 'session', 119, 'Оплата сессии', '2026-11-17 15:27:46.725979+00');
INSERT INTO public.wallet_transactions VALUES (146, 3, 'CHARGE', -916.94, 'RUB', 654.78, 'session', 120, 'Оплата сессии', '2026-11-17 15:27:46.729015+00');
INSERT INTO public.wallet_transactions VALUES (147, 3, 'TOPUP', 2312.26, 'RUB', 2967.04, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.732786+00');
INSERT INTO public.wallet_transactions VALUES (148, 3, 'CHARGE', -812.26, 'RUB', 2154.78, 'session', 121, 'Оплата сессии', '2026-11-17 15:27:46.733237+00');
INSERT INTO public.wallet_transactions VALUES (149, 4, 'TOPUP', 5350.88, 'RUB', 6930.28, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.736487+00');
INSERT INTO public.wallet_transactions VALUES (150, 4, 'CHARGE', -3850.88, 'RUB', 3079.40, 'session', 122, 'Оплата сессии', '2026-11-17 15:27:46.737036+00');
INSERT INTO public.wallet_transactions VALUES (151, 3, 'CHARGE', -798.08, 'RUB', 1356.70, 'session', 123, 'Оплата сессии', '2026-11-17 15:27:46.740294+00');
INSERT INTO public.wallet_transactions VALUES (152, 3, 'CHARGE', -86.81, 'RUB', 1269.89, 'session', 124, 'Оплата сессии', '2026-11-17 15:27:46.74293+00');
INSERT INTO public.wallet_transactions VALUES (153, 3, 'TOPUP', 6512.93, 'RUB', 7782.82, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.748218+00');
INSERT INTO public.wallet_transactions VALUES (154, 3, 'CHARGE', -5012.93, 'RUB', 2769.89, 'session', 125, 'Оплата сессии', '2026-11-17 15:27:46.748671+00');
INSERT INTO public.wallet_transactions VALUES (155, 3, 'CHARGE', -277.72, 'RUB', 2492.17, 'session', 126, 'Оплата сессии', '2026-11-17 15:27:46.752003+00');
INSERT INTO public.wallet_transactions VALUES (156, 4, 'CHARGE', -309.81, 'RUB', 2769.59, 'session', 127, 'Оплата сессии', '2026-11-17 15:27:46.755852+00');
INSERT INTO public.wallet_transactions VALUES (157, 3, 'CHARGE', -102.91, 'RUB', 2389.26, 'session', 128, 'Оплата сессии', '2026-11-17 15:27:46.759524+00');
INSERT INTO public.wallet_transactions VALUES (158, 3, 'CHARGE', -82.34, 'RUB', 2306.92, 'session', 129, 'Оплата сессии', '2026-11-17 15:27:46.764319+00');
INSERT INTO public.wallet_transactions VALUES (159, 4, 'CHARGE', -355.87, 'RUB', 2413.72, 'session', 130, 'Оплата сессии', '2026-11-17 15:27:46.766774+00');
INSERT INTO public.wallet_transactions VALUES (160, 4, 'TOPUP', 3929.58, 'RUB', 6343.30, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.771618+00');
INSERT INTO public.wallet_transactions VALUES (161, 4, 'CHARGE', -2429.58, 'RUB', 3913.72, 'session', 132, 'Оплата сессии', '2026-11-17 15:27:46.772232+00');
INSERT INTO public.wallet_transactions VALUES (162, 4, 'CHARGE', -3906.58, 'RUB', 7.14, 'session', 133, 'Оплата сессии', '2026-11-17 15:27:46.775929+00');
INSERT INTO public.wallet_transactions VALUES (163, 4, 'TOPUP', 2154.62, 'RUB', 2161.76, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.778559+00');
INSERT INTO public.wallet_transactions VALUES (164, 4, 'CHARGE', -654.62, 'RUB', 1507.14, 'session', 134, 'Оплата сессии', '2026-11-17 15:27:46.779+00');
INSERT INTO public.wallet_transactions VALUES (165, 4, 'CHARGE', -124.75, 'RUB', 1382.39, 'session', 135, 'Оплата сессии', '2026-11-17 15:27:46.782705+00');
INSERT INTO public.wallet_transactions VALUES (166, 3, 'CHARGE', -127.82, 'RUB', 2179.10, 'session', 137, 'Оплата сессии', '2026-11-17 15:27:46.788548+00');
INSERT INTO public.wallet_transactions VALUES (167, 4, 'CHARGE', -393.29, 'RUB', 989.10, 'session', 139, 'Оплата сессии', '2026-11-17 15:27:46.794277+00');
INSERT INTO public.wallet_transactions VALUES (168, 3, 'CHARGE', -1354.99, 'RUB', 824.11, 'session', 140, 'Оплата сессии', '2026-11-17 15:27:46.796796+00');
INSERT INTO public.wallet_transactions VALUES (169, 4, 'CHARGE', -179.21, 'RUB', 809.89, 'session', 141, 'Оплата сессии', '2026-11-17 15:27:46.799276+00');
INSERT INTO public.wallet_transactions VALUES (170, 3, 'TOPUP', 5146.03, 'RUB', 5970.14, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.802309+00');
INSERT INTO public.wallet_transactions VALUES (171, 3, 'CHARGE', -3646.03, 'RUB', 2324.11, 'session', 142, 'Оплата сессии', '2026-11-17 15:27:46.802718+00');
INSERT INTO public.wallet_transactions VALUES (172, 4, 'CHARGE', -232.76, 'RUB', 577.13, 'session', 143, 'Оплата сессии', '2026-11-17 15:27:46.807231+00');
INSERT INTO public.wallet_transactions VALUES (173, 4, 'CHARGE', -129.89, 'RUB', 447.24, 'session', 144, 'Оплата сессии', '2026-11-17 15:27:46.811038+00');
INSERT INTO public.wallet_transactions VALUES (174, 3, 'CHARGE', -233.14, 'RUB', 2090.97, 'session', 146, 'Оплата сессии', '2026-11-17 15:27:46.817806+00');
INSERT INTO public.wallet_transactions VALUES (175, 4, 'TOPUP', 5518.34, 'RUB', 5965.58, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.8203+00');
INSERT INTO public.wallet_transactions VALUES (176, 4, 'CHARGE', -4018.34, 'RUB', 1947.24, 'session', 147, 'Оплата сессии', '2026-11-17 15:27:46.820718+00');
INSERT INTO public.wallet_transactions VALUES (177, 3, 'CHARGE', -117.22, 'RUB', 1973.75, 'session', 148, 'Оплата сессии', '2026-11-17 15:27:46.823167+00');
INSERT INTO public.wallet_transactions VALUES (178, 3, 'TOPUP', 4832.10, 'RUB', 6805.85, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.825533+00');
INSERT INTO public.wallet_transactions VALUES (179, 3, 'CHARGE', -3332.10, 'RUB', 3473.75, 'session', 149, 'Оплата сессии', '2026-11-17 15:27:46.825968+00');
INSERT INTO public.wallet_transactions VALUES (180, 4, 'CHARGE', -1252.51, 'RUB', 694.73, 'session', 150, 'Оплата сессии', '2026-11-17 15:27:46.828594+00');
INSERT INTO public.wallet_transactions VALUES (181, 3, 'CHARGE', -1472.79, 'RUB', 2000.96, 'session', 151, 'Оплата сессии', '2026-11-17 15:27:46.831992+00');
INSERT INTO public.wallet_transactions VALUES (182, 4, 'TOPUP', 3620.59, 'RUB', 4315.32, NULL, NULL, 'Автопополнение', '2026-11-17 15:27:46.836216+00');
INSERT INTO public.wallet_transactions VALUES (183, 4, 'CHARGE', -2120.59, 'RUB', 2194.73, 'session', 152, 'Оплата сессии', '2026-11-17 15:27:46.836653+00');
INSERT INTO public.wallet_transactions VALUES (184, 4, 'CHARGE', -167.90, 'RUB', 2026.83, 'session', 153, 'Оплата сессии', '2026-11-17 15:27:46.840663+00');
INSERT INTO public.wallet_transactions VALUES (185, 4, 'CHARGE', -179.81, 'RUB', 1847.02, 'session', 154, 'Оплата сессии', '2026-11-17 15:27:46.844821+00');
INSERT INTO public.wallet_transactions VALUES (186, 3, 'CHARGE', -217.54, 'RUB', 1783.42, 'session', 155, 'Оплата сессии', '2026-11-17 15:27:46.847711+00');
INSERT INTO public.wallet_transactions VALUES (187, 4, 'CHARGE', -76.32, 'RUB', 1770.70, 'session', 156, 'Оплата сессии', '2026-11-17 15:27:46.850306+00');


--
-- Data for Name: wallets; Type: TABLE DATA; Schema: public; Owner: -
--

INSERT INTO public.wallets VALUES (1, 1, 0.00, 'RUB', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallets VALUES (2, 2, 9500.00, 'RUB', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallets VALUES (5, 6, 1000.00, 'RUB', '2026-11-17 15:27:44.376647+00');
INSERT INTO public.wallets VALUES (3, 4, 1783.42, 'RUB', '2026-11-17 15:27:46.847711+00');
INSERT INTO public.wallets VALUES (4, 5, 1770.70, 'RUB', '2026-11-17 15:27:46.850306+00');


--
-- Name: audit_logs_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.audit_logs_id_seq', 13, true);


--
-- Name: bookings_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.bookings_id_seq', 3, true);


--
-- Name: charging_sessions_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.charging_sessions_id_seq', 156, true);


--
-- Name: connector_tariffs_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.connector_tariffs_id_seq', 7, true);


--
-- Name: connectors_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.connectors_id_seq', 7, true);


--
-- Name: meter_values_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.meter_values_id_seq', 682, true);


--
-- Name: notifications_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.notifications_id_seq', 3, true);


--
-- Name: ocpp_messages_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.ocpp_messages_id_seq', 97, true);


--
-- Name: partner_contracts_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.partner_contracts_id_seq', 3, true);


--
-- Name: payments_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.payments_id_seq', 10, true);


--
-- Name: stations_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.stations_id_seq', 4, true);


--
-- Name: tariffs_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.tariffs_id_seq', 6, true);


--
-- Name: users_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.users_id_seq', 9, true);


--
-- Name: wallet_transactions_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.wallet_transactions_id_seq', 187, true);


--
-- Name: wallets_id_seq; Type: SEQUENCE SET; Schema: public; Owner: -
--

SELECT pg_catalog.setval('public.wallets_id_seq', 7, true);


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

