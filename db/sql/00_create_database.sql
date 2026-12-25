-- =============================================================================
--  Создание роли приложения и базы данных
--
--  Выполнять ОТ ИМЕНИ СУПЕРПОЛЬЗОВАТЕЛЯ (postgres) в базе postgres:
--      psql -U postgres -d postgres -f sql/00_create_database.sql
--
--  ВАЖНО: CREATE DATABASE нельзя выполнять внутри транзакции, поэтому файл
--  не обёрнут в BEGIN/COMMIT.
-- =============================================================================

-- 1. Роль, из-под которой работает backend (НЕ суперпользователь).
--    Пароль заменить перед вводом в эксплуатацию; для локальной разработки
--    достаточно значения из .env.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'ev_app') THEN
        CREATE ROLE ev_app LOGIN PASSWORD 'ev_app_dev_password'
            NOSUPERUSER NOCREATEDB NOCREATEROLE NOINHERIT;
    END IF;
END;
$$;

-- 2. База данных.
--    template0 нужен, чтобы задать кодировку независимо от template1.
--    Для продакшена имеет смысл указать локаль, например:
--        LC_COLLATE 'ru_RU.UTF-8' LC_CTYPE 'ru_RU.UTF-8'
--    (на Windows-сборках PostgreSQL такой локали может не быть).
CREATE DATABASE ev_charging
    WITH ENCODING 'UTF8'
         TEMPLATE template0;

COMMENT ON DATABASE ev_charging IS 'Платформа управления зарядными станциями (ВКР)';

-- 3. Дальнейшие шаги (в psql):
--      \connect ev_charging
--      \i sql/01_types_tables.sql
--      \i sql/02_indexes_triggers.sql
--      \i sql/03_views.sql
--      \i sql/07_grants.sql
--      \i sql/04_seed.sql        -- только для dev/demo
