-- =============================================================================
--  Платформа управления зарядными станциями (EV Charging Management)
--  Демонстрационные данные (dev/demo seed)
--
--  ВНИМАНИЕ: файл полностью очищает данные (TRUNCATE) и заполняет БД заново.
--  Предназначен только для разработки и защиты ВКР. В production не применять.
--
--  Денежные операции вставляются БЕЗ balance_after и без обновления
--  wallets.balance — их считает триггер trg_wallet_tx_apply, поэтому seed
--  одновременно служит проверкой этого триггера.
-- =============================================================================

BEGIN;

TRUNCATE audit_logs, notifications, ocpp_messages, payments, wallet_transactions,
         meter_values, charging_sessions, bookings, connector_tariffs, connectors,
         tariffs, stations, wallets, users
    RESTART IDENTITY CASCADE;

-- -----------------------------------------------------------------------------
-- 1. Пользователи
--    password_hash — PBKDF2-SHA256 от пароля «password» (демо-учётки).
--    В production-БД хеши выдаёт приложение при регистрации/смене пароля.
-- -----------------------------------------------------------------------------

INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language)
VALUES (1, 'admin@evcharge.local',
        '$pbkdf2-sha256$120000$db3E+M5Ot8UmZ5ibsAt7ug==$56NoMcHA1N6gs8pHaZwCxVlz7rZ6nL5dpPtjaGHzO4k=',
        'Администратор платформы', '+79000000001', 'ADMIN', 'ACTIVE', 'ru');

INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language)
VALUES (2, 'partner@energoset.local',
        '$pbkdf2-sha256$120000$Xzk+dLWezhjZd6v2Wv3epA==$h40bOU1AyT9GYB8k8nAxsWEIxEV9s7kpo0EMLbiRNvI=',
        'ООО «ЭнергоСеть»', '+79000000002', 'PARTNER', 'ACTIVE', 'ru');

INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language)
VALUES (3, 'partner@greencharge.local',
        '$pbkdf2-sha256$120000$GMhqfo0Tb8kzVhTsaTZFXw==$qsIzJMC8MkAihw4BpsMD2YLdqtozhOA92SE86aA768o=',
        'ООО «ГринЧардж»', '+79000000003', 'PARTNER', 'ACTIVE', 'ru');

INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language)
VALUES (4, 'ivanov@example.com',
        '$pbkdf2-sha256$120000$h2y53XryWaovhkvESjY5sw==$qYP1INC1qdtK/EBRjVu/+D/OxLj/U5WdPjtcZqjW+MU=',
        'Иванов Иван Иванович', '+79000000004', 'CLIENT', 'ACTIVE', 'ru');

INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language)
VALUES (5, 'petrova@example.com',
        '$pbkdf2-sha256$120000$AVkyxLIEx1OMCSG5hSGqpw==$s2vU66mesI3pKTdZy1YsY4g5YNj0WjjiEzr2Abf22/A=',
        'Петрова Анна Сергеевна', '+79000000005', 'CLIENT', 'ACTIVE', 'ru');

-- Сотрудник партнёра: роль CLIENT + ссылка на партнёра (проверяется триггером).
INSERT INTO users (id, email, password_hash, full_name, phone, role, status, language, partner_id)
VALUES (6, 'operator@energoset.local',
        '$pbkdf2-sha256$120000$0Y+fOfoMzX+od4Pc3zGBRg==$zwq1vF2O83+ppwWnQpkAM/6fxpsoXPyx991LOTdfuzg=000',
        'Оператор ЭнергоСеть', '+79000000006', 'CLIENT', 'ACTIVE', 'ru', 2);

-- -----------------------------------------------------------------------------
-- 2. Кошельки (баланс = 0, дальше его считает триггер по операциям)
-- -----------------------------------------------------------------------------

INSERT INTO wallets (id, user_id, balance, currency) VALUES
    (1, 1, 0, 'RUB'),
    (2, 2, 0, 'RUB'),
    (3, 4, 0, 'RUB'),
    (4, 5, 0, 'RUB'),
    (5, 6, 0, 'RUB');

-- -----------------------------------------------------------------------------
-- 3. Станции
-- -----------------------------------------------------------------------------

INSERT INTO stations (id, ocpp_identity, name, address, latitude, longitude, status, partner_id, last_heartbeat_at)
VALUES
    (1, 'CP-001', 'Электрическая', 'адрес1',
     55.764900, 37.605200, 'ONLINE', 2, now() - interval '2 minutes'),
    (2, 'CP-002', 'Бензина.нет', 'адрес2',
     55.749800, 37.592100, 'ONLINE', 3, now() - interval '4 minutes'),
    (3, 'CP-003', 'ЭЭЭЭЭЭЭЭЭЭЭЭЭЭЭЭЭ', 'адрес3',
     55.731100, 37.601400, 'MAINTENANCE', 3, now() - interval '3 days');

-- -----------------------------------------------------------------------------
-- 4. Тарифы
-- -----------------------------------------------------------------------------

INSERT INTO tariffs (id, name, currency, start_fee, price_per_kwh, price_per_minute, penalty_fee, valid_from, valid_to, is_active, created_by)
VALUES
    (1, 'Базовый (день)', 'RUB', 50.00, 29.0000, 0.0000, 100.00,
     now() - interval '180 days', NULL, true, 1),
    (2, 'Ночной', 'RUB', 0.00, 24.0000, 0.0000, 100.00,
     now() - interval '180 days', NULL, true, 1),
    (3, 'Быстрый DC (партнёрский)', 'RUB', 100.00, 32.5000, 2.0000, 150.00,
     now() - interval '90 days', NULL, true, 1),
    (4, 'Архивный 2025', 'RUB', 30.00, 25.0000, 0.0000, 0.00,
     now() - interval '400 days', now() - interval '200 days', false, 1);

-- -----------------------------------------------------------------------------
-- 5. Коннекторы
-- -----------------------------------------------------------------------------

INSERT INTO connectors (id, station_id, connector_number, connector_type, power_kw, status) VALUES
    (1, 1, 1, 'CCS',     150.00, 'AVAILABLE'),
    (2, 1, 2, 'TYPE2',    22.00, 'CHARGING'),
    (3, 2, 1, 'CHADEMO',  50.00, 'AVAILABLE'),
    (4, 2, 2, 'CCS',     120.00, 'AVAILABLE'),
    (5, 3, 1, 'TYPE2',    11.00, 'UNAVAILABLE');

-- -----------------------------------------------------------------------------
-- 6. Назначение тарифов (один активный на коннектор + история)
-- -----------------------------------------------------------------------------

INSERT INTO connector_tariffs (connector_id, tariff_id, is_active, assigned_at) VALUES
    (1, 3, true,  now() - interval '60 days'),
    (2, 2, true,  now() - interval '60 days'),
    (3, 1, true,  now() - interval '30 days'),
    (4, 3, true,  now() - interval '30 days'),
    (5, 2, true,  now() - interval '90 days'),
    -- история: на коннекторе 1 раньше действовал базовый тариф
    (1, 4, false, now() - interval '200 days');

-- -----------------------------------------------------------------------------
-- 7. Сессии зарядки
-- -----------------------------------------------------------------------------

INSERT INTO charging_sessions
    (id, user_id, station_id, connector_id, tariff_id, start_time, end_time, status,
     start_meter_kwh, end_meter_kwh, total_energy_kwh, total_cost, currency,
     payment_status, stop_reason)
VALUES
    -- завершённая, оплаченная: 42.5 кВт·ч, 65 минут, тариф 3 (100 + 42.5*32.5 + 65*2)
    (1, 4, 1, 1, 3, now() - interval '2 days 3 hours', now() - interval '2 days 2 hours 5 minutes',
     'COMPLETED', 10230.400, 10272.900, 42.500, 1541.25, 'RUB', 'PAID', 'EVDisconnected'),
    -- завершённая, оплаченная: 18.2 кВт·ч, тариф 1 (50 + 18.2*29)
    (2, 5, 2, 3, 1, now() - interval '1 day 5 hours', now() - interval '1 day 4 hours 29 minutes',
     'COMPLETED', 5011.000, 5029.200, 18.200, 577.80, 'RUB', 'PAID', 'Local'),
    -- активная сессия прямо сейчас на коннекторе 2
    (3, 4, 1, 2, 2, now() - interval '25 minutes', NULL,
     'ACTIVE', 7700.000, NULL, NULL, NULL, 'RUB', 'PENDING', NULL),
    -- отменённая клиентом до начала
    (4, 5, 3, 5, 2, now() - interval '10 days', now() - interval '10 days' + interval '2 minutes',
     'CANCELLED', NULL, NULL, NULL, NULL, 'RUB', 'FAILED', 'CancelledByUser');

-- Активный коннектор ссылается на текущую сессию (циклическая FK объявлена DEFERRABLE).
UPDATE connectors SET current_session_id = 3 WHERE id = 2;

-- -----------------------------------------------------------------------------
-- 8. Телеметрия
-- -----------------------------------------------------------------------------

INSERT INTO meter_values (session_id, connector_id, ts, energy_kwh, power_kw, voltage, current_a, temperature, raw_payload)
VALUES
    (1, 1, now() - interval '2 days 3 hours' + interval '10 minutes',  6.100, 120.500, 398.20, 302.10, 31.5,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"6.100","unit":"kWh"}]}'),
    (1, 1, now() - interval '2 days 3 hours' + interval '30 minutes', 19.400, 148.300, 401.10, 369.40, 38.2,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"19.400","unit":"kWh"}]}'),
    (1, 1, now() - interval '2 days 3 hours' + interval '50 minutes', 33.800, 141.700, 399.50, 354.80, 40.1,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"33.800","unit":"kWh"}]}'),
    (1, 1, now() - interval '2 days 2 hours 5 minutes',              42.500,  98.200, 400.00, 245.50, 36.4,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"42.500","unit":"kWh"}]}'),
    (2, 3, now() - interval '1 day 5 hours' + interval '15 minutes',  4.700,  45.600, 231.40,  98.20, 27.9,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"4.700","unit":"kWh"}]}'),
    (2, 3, now() - interval '1 day 4 hours 29 minutes',              18.200,  41.100, 229.80,  89.30, 29.4,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"18.200","unit":"kWh"}]}'),
    (3, 2, now() - interval '20 minutes',                              1.900,  11.200, 232.60,  48.40, 24.8,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"1.900","unit":"kWh"}]}'),
    (3, 2, now() - interval '5 minutes',                               4.300,  11.400, 233.10,  49.10, 25.6,
     '{"sampledValue":[{"measurand":"Energy.Active.Import.Register","value":"4.300","unit":"kWh"}]}');

-- -----------------------------------------------------------------------------
-- 9. Бронирования
-- -----------------------------------------------------------------------------

INSERT INTO bookings (id, user_id, connector_id, start_time, end_time, status) VALUES
    (1, 5, 4, now() + interval '1 day', now() + interval '1 day 2 hours', 'ACTIVE'),
    (2, 4, 3, now() - interval '3 days', now() - interval '3 days' + interval '1 hour', 'USED'),
    (3, 5, 1, now() - interval '6 days', now() - interval '6 days' + interval '1 hour', 'CANCELLED');

-- -----------------------------------------------------------------------------
-- 10. Операции по кошелькам (balance_after считается триггером)
-- -----------------------------------------------------------------------------

INSERT INTO wallet_transactions (wallet_id, type, amount, currency, reference_type, reference_id, description) VALUES
    (3, 'TOPUP',    5000.00, 'RUB', 'payment', 1, 'Пополнение картой'),
    (3, 'CHARGE',  -1541.25, 'RUB', 'session', 1, 'Оплата сессии №1'),
    (4, 'TOPUP',    2000.00, 'RUB', 'payment', 2, 'Пополнение через Apple Pay'),
    (4, 'CHARGE',   -577.80, 'RUB', 'session', 2, 'Оплата сессии №2'),
    (4, 'REFUND',    100.00, 'RUB', 'payment', 2, 'Частичный возврат по платежу'),
    (2, 'TOPUP',   10000.00, 'RUB', 'payment', 3, 'Пополнение корпоративного кошелька'),
    (2, 'COMMISSION', -500.00, 'RUB', 'payment', 3, 'Комиссия платформы за месяц'),
    (5, 'TOPUP',    1000.00, 'RUB', 'payment', 4, 'Пополнение сотрудником партнёра');

-- -----------------------------------------------------------------------------
-- 11. Платежи
-- -----------------------------------------------------------------------------

INSERT INTO payments (user_id, wallet_transaction_id, amount, currency, method, status, external_id, created_at)
SELECT 4, t.id, 5000.00, 'RUB', 'CARD', 'SUCCESS', 'ext_card_100001', now() - interval '3 days'
  FROM wallet_transactions t WHERE t.wallet_id = 3 AND t.type = 'TOPUP' LIMIT 1;

INSERT INTO payments (user_id, wallet_transaction_id, amount, currency, method, status, external_id, created_at)
SELECT 5, t.id, 2000.00, 'RUB', 'APPLE_PAY', 'SUCCESS', 'ext_apple_200002', now() - interval '2 days'
  FROM wallet_transactions t WHERE t.wallet_id = 4 AND t.type = 'TOPUP' LIMIT 1;

INSERT INTO payments (user_id, wallet_transaction_id, amount, currency, method, status, external_id, created_at)
SELECT 2, t.id, 10000.00, 'RUB', 'GOOGLE_PAY', 'SUCCESS', 'ext_google_300003', now() - interval '5 days'
  FROM wallet_transactions t WHERE t.wallet_id = 2 AND t.type = 'TOPUP' LIMIT 1;

-- Неуспешный платёж (остаётся в истории, кошелёк не пополнялся).
INSERT INTO payments (user_id, wallet_transaction_id, amount, currency, method, status, external_id, created_at)
VALUES (5, NULL, 300.00, 'RUB', 'Яндекс.Кошелек', 'FAILED', 'ext_paypal_400004', now() - interval '1 day');

-- -----------------------------------------------------------------------------
-- 12. Журнал OCPP
-- -----------------------------------------------------------------------------

INSERT INTO ocpp_messages (station_id, direction, message_type, action, unique_id, payload, created_at) VALUES
    (1, 'IN',  'CALL',       'BootNotification', '1001', '{"chargePointVendor":"Alpitronic","chargePointModel":"HYC150"}', now() - interval '2 hours'),
    (1, 'OUT', 'CALLRESULT', NULL,                '1001', '{"status":"Accepted","currentTime":"2026-01-01T00:00:00Z","interval":300}', now() - interval '2 hours'),
    (1, 'IN',  'CALL',       'StatusNotification','1002', '{"connectorId":1,"status":"Available","errorCode":"NoError"}', now() - interval '2 hours'),
    (1, 'OUT', 'CALL',       'RemoteStartTransaction', '1003', '{"connectorId":2,"idTag":"client-4"}', now() - interval '25 minutes'),
    (2, 'IN',  'CALL',       'MeterValues',     '2001', '{"connectorId":1,"transactionId":2,"meterValue":[]}', now() - interval '1 day 5 hours'),
    (2, 'IN',  'CALLERROR',  NULL,              '2002', '{"errorCode":"FormationViolation","errorDescription":"invalid payload"}', now() - interval '1 day');

-- -----------------------------------------------------------------------------
-- 13. Уведомления
-- -----------------------------------------------------------------------------

INSERT INTO notifications (user_id, channel, subject, body, status, created_at, sent_at) VALUES
    (4, 'EMAIL', 'Сессия завершена', 'Списано 1541.25 RUB за 42.5 кВт·ч.', 'SENT', now() - interval '2 days 2 hours', now() - interval '2 days 2 hours'),
    (5, 'PUSH',  'Бронирование подтверждено', 'Коннектор №2 на Бензина.нет забронирован.', 'SENT', now() - interval '2 days', now() - interval '2 days'),
    (2, 'EMAIL', 'Низкий баланс', 'Баланс кошелька ниже 100 RUB.', 'PENDING', now() - interval '3 hours', NULL);

-- -----------------------------------------------------------------------------
-- 14. Аудит
-- -----------------------------------------------------------------------------

INSERT INTO audit_logs (user_id, action, entity_type, entity_id, old_value, new_value, ip_address, created_at) VALUES
    (1, 'tariff.update', 'tariffs', 3, '{"price_per_kwh":30.00}', '{"price_per_kwh":32.50}', '10.0.0.15', now() - interval '90 days'),
    (6, 'connector.status', 'connectors', 2, '{"status":"AVAILABLE"}', '{"status":"CHARGING"}', '192.168.1.20', now() - interval '25 minutes'),
    (1, 'user.block', 'users', 5, '{"status":"ACTIVE"}', '{"status":"BLOCKED"}', '10.0.0.15', now() - interval '7 days');

-- -----------------------------------------------------------------------------
-- 15. Синхронизация последовательностей с явно заданными id
-- -----------------------------------------------------------------------------

DO $$
DECLARE
    t text;
BEGIN
    FOREACH t IN ARRAY ARRAY[
        'users', 'wallets', 'wallet_transactions', 'stations', 'tariffs',
        'connectors', 'connector_tariffs', 'charging_sessions', 'meter_values',
        'bookings', 'payments', 'ocpp_messages', 'notifications', 'audit_logs'
    ] LOOP
        EXECUTE format(
            'SELECT setval(pg_get_serial_sequence(%L, ''id''), COALESCE((SELECT max(id) FROM %I), 1))',
            t, t);
    END LOOP;
END;
$$;

COMMIT;
