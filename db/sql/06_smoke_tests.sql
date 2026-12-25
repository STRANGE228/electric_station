-- =============================================================================
--  Негативные тесты: БД должна ОТКЛОНЯТЬ некорректные данные
--
--  Каждый кейс вставляет/меняет заведомо плохую строку и ожидает конкретный
--  SQLSTATE. Если строка прошла — скрипт падает (ON_ERROR_STOP=1).
--  Все изменения откатываются финальным ROLLBACK.
--
--  Запуск: psql -d ev_charging -v ON_ERROR_STOP=1 -f sql/06_smoke_tests.sql
-- =============================================================================

BEGIN;

-- 1. CHARGE с положительной суммой (списание должно быть отрицательным)
DO $$
BEGIN
    BEGIN
        INSERT INTO wallet_transactions (wallet_id, type, amount, currency)
        VALUES (1, 'CHARGE', 100.00, 'RUB');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: CHARGE +100 принят';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK  1/14 chk_wtx_sign: списание с положительной суммой отклонено';
    END;
END $$;

-- 2. Повторный email
DO $$
BEGIN
    BEGIN
        INSERT INTO users (email, password_hash) VALUES ('ivanov@example.com', 'x');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: дубликат email принят';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK  2/14 uq_users_email: дубликат email отклонён';
    END;
END $$;

-- 3. Несуществующее значение enum
DO $$
BEGIN
    BEGIN
        INSERT INTO connectors (station_id, connector_number, connector_type)
        VALUES (1, 99, 'TYPE3');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: недопустимый тип коннектора принят';
    EXCEPTION WHEN invalid_text_representation THEN
        RAISE NOTICE 'OK  3/14 connector_type enum: значение TYPE3 отклонено';
    END;
END $$;

-- 4. Два коннектора с одним номером на одной станции
DO $$
BEGIN
    BEGIN
        INSERT INTO connectors (station_id, connector_number, connector_type)
        VALUES (1, 1, 'TYPE2');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: дубликат номера коннектора принят';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK  4/14 uq_connectors_station_number: дубликат номера отклонён';
    END;
END $$;

-- 5. Второй действующий тариф на коннектор
DO $$
BEGIN
    BEGIN
        INSERT INTO connector_tariffs (connector_id, tariff_id, is_active)
        VALUES (1, 1, true);
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: второй активный тариф принят';
    EXCEPTION WHEN unique_violation THEN
        RAISE NOTICE 'OK  5/14 uq_connector_tariffs_active: второй активный тариф отклонён';
    END;
END $$;

-- 6. Пересекающиеся активные брони одного коннектора
DO $$
BEGIN
    BEGIN
        INSERT INTO bookings (user_id, connector_id, start_time, end_time, status)
        SELECT 4, 4, b.start_time + interval '30 minutes', b.end_time + interval '30 minutes', 'ACTIVE'
          FROM bookings b WHERE b.id = 1;
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: пересекающаяся бронь принята';
    EXCEPTION WHEN exclusion_violation THEN
        RAISE NOTICE 'OK  6/14 fn_bookings_no_overlap: пересечение ACTIVE-броней отклонено';
    END;
END $$;

-- 7. Завершённая сессия без end_time
DO $$
BEGIN
    BEGIN
        INSERT INTO charging_sessions (user_id, station_id, connector_id, tariff_id, status)
        VALUES (4, 1, 1, 1, 'COMPLETED');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: COMPLETED без end_time принят';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK  7/14 chk_sessions_terminal_end_time: COMPLETED без end_time отклонён';
    END;
END $$;

-- 8. Сотрудник ссылается на пользователя-клиента (partner_id = CLIENT)
DO $$
BEGIN
    BEGIN
        INSERT INTO users (email, password_hash, role, partner_id)
        VALUES ('staff-bad@example.com', 'x', 'CLIENT', 4);
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: partner_id на CLIENT принят';
    EXCEPTION WHEN integrity_constraint_violation THEN
        RAISE NOTICE 'OK  8/14 fn_users_check_partner: partner_id на CLIENT отклонён';
    END;
END $$;

-- 9. Подложный balance_after в операции
DO $$
BEGIN
    BEGIN
        INSERT INTO wallet_transactions (wallet_id, type, amount, currency, balance_after)
        VALUES (1, 'TOPUP', 100.00, 'RUB', 999999.00);
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: неверный balance_after принят';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK  9/14 fn_wallet_tx_apply: неверный balance_after отклонён';
    END;
END $$;

-- 10. Платёж с нулевой суммой
DO $$
BEGIN
    BEGIN
        INSERT INTO payments (user_id, amount, currency, method)
        VALUES (4, 0, 'RUB', 'CARD');
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: платёж на 0 принят';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 10/14 chk_payments_amount: платёж на 0 отклонён';
    END;
END $$;

-- 11. Конечный счётчик меньше начального
DO $$
BEGIN
    BEGIN
        INSERT INTO charging_sessions (user_id, station_id, connector_id, status,
                                       start_meter_kwh, end_meter_kwh, end_time)
        VALUES (4, 1, 1, 'COMPLETED', 1000.000, 900.000, now());
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: end_meter < start_meter принят';
    EXCEPTION WHEN check_violation THEN
        RAISE NOTICE 'OK 11/14 chk_sessions_meter_order: убывающий счётчик отклонён';
    END;
END $$;

-- 12. Завершение сессии освобождает коннектор (позитивная проверка триггера)
DO $$
DECLARE
    v_session bigint;
BEGIN
    UPDATE charging_sessions
       SET status = 'COMPLETED',
           end_time = now(),
           end_meter_kwh = 7704.300,
           total_energy_kwh = 4.300,
           total_cost = 103.20,
           payment_status = 'PAID'
     WHERE id = 3;

    SELECT current_session_id INTO v_session FROM connectors WHERE id = 2;

    IF v_session IS NOT NULL THEN
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: current_session_id не освобождён после завершения сессии';
    END IF;

    RAISE NOTICE 'OK 12/14 fn_session_release_connector: коннектор освобождён после завершения';
END $$;

DO $$
DECLARE
    v_status connector_status;
BEGIN
    SELECT status INTO v_status FROM connectors WHERE id = 2;
    IF v_status <> 'AVAILABLE' THEN
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: статус коннектора не вернулся в AVAILABLE (%)', v_status;
    END IF;
    RAISE NOTICE 'OK 13/14 статус коннектора после завершения сессии: AVAILABLE';
END $$;

-- 14. Повторное назначение ранее снятого тарифа должно быть разрешено
--     (история назначений не должна блокировать возврат к прежнему тарифу)
DO $$
BEGIN
    UPDATE connector_tariffs SET is_active = false WHERE connector_id = 1 AND is_active;
    INSERT INTO connector_tariffs (connector_id, tariff_id, is_active) VALUES (1, 3, true);

    IF (SELECT count(*) FROM connector_tariffs WHERE connector_id = 1 AND is_active) <> 1 THEN
        RAISE EXCEPTION 'ТЕСТ ПРОВАЛЕН: у коннектора не ровно один активный тариф';
    END IF;

    RAISE NOTICE 'OK 14/14 смена тарифа: старый снят, тариф 3 назначен повторно';
END $$;

ROLLBACK;

\echo 'Все негативные тесты пройдены (изменения откачены).'
