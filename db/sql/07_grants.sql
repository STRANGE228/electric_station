-- =============================================================================
--  Права доступа для роли приложения ev_app
--
--  Выполнять после 01..03, от владельца схемы (postgres):
--      psql -U postgres -d ev_charging -f sql/07_grants.sql
--
--  Идея: приложение получает ровно те права, которые ему нужны, а два
--  «юридических» журнала (движение денег и аудит) защищены от правки —
--  записи в них можно только добавлять.
-- =============================================================================

-- Роль создаётся здесь же, если её ещё нет: так файл можно применять и в
-- docker-entrypoint-initdb.d, где 00_create_database.sql не выполняется
-- (база и суперпользователь там создаются самим образом).
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ev_app') THEN
        CREATE ROLE ev_app LOGIN PASSWORD 'ev_app_dev_password'
            NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    END IF;
END;
$$;

REVOKE ALL ON SCHEMA public FROM PUBLIC;
DO $$
BEGIN
    EXECUTE format('REVOKE ALL ON DATABASE %I FROM PUBLIC', current_database());
    EXECUTE format('GRANT CONNECT ON DATABASE %I TO ev_app', current_database());
END;
$$;

GRANT USAGE ON SCHEMA public TO ev_app;

-- Чтение и запись по всем таблицам и представлениям.
GRANT SELECT, INSERT, UPDATE, DELETE ON ALL TABLES IN SCHEMA public TO ev_app;

-- Последовательности (bigserial) — иначе INSERT не сможет получить id.
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO ev_app;

-- Функции-триггеры вызываются ядром, но EXECUTE не помешает.
GRANT EXECUTE ON ALL FUNCTIONS IN SCHEMA public TO ev_app;

-- Права на объекты, которые появятся позже (миграции выполняются от postgres).
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT SELECT, INSERT, UPDATE, DELETE ON TABLES TO ev_app;
ALTER DEFAULT PRIVILEGES IN SCHEMA public
    GRANT USAGE, SELECT ON SEQUENCES TO ev_app;

-- Журнал операций по кошельку и аудит — append-only.
-- Баланс всё равно пересчитывается триггером, а исправление истории
-- должно оформляться обратной операцией (REFUND), а не UPDATE/DELETE.
REVOKE UPDATE, DELETE ON wallet_transactions FROM ev_app;
REVOKE UPDATE, DELETE ON audit_logs FROM ev_app;

-- Статус и служебные поля станции меняет только сервис OCPP; если backend и
-- OCPP-сервер используют разные роли, удобно ограничить и их. Пример:
--   CREATE ROLE ev_ocpp LOGIN PASSWORD '...';
--   GRANT USAGE ON SCHEMA public TO ev_ocpp;
--   GRANT SELECT, INSERT ON ocpp_messages, meter_values TO ev_ocpp;
--   GRANT UPDATE (status, last_heartbeat_at) ON stations TO ev_ocpp;
