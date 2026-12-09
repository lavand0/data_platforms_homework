\echo === 1. Внешняя таблица gpfdist ===
CREATE EXTERNAL TABLE :"schema".:"external_table" (
    pickup_day date,
    pickup_zone_id integer,
    passenger_count numeric,
    trip_distance numeric,
    amount_cents bigint,
    vendor_id integer,
    pickup_at timestamp,
    dropoff_at timestamp
)
LOCATION (:'gpfdist_url')
FORMAT 'CSV' (HEADER DELIMITER ',')
ENCODING 'UTF8';

SELECT count(*) AS external_rows, coalesce(sum(amount_cents), 0) AS external_cents,
       count(*) = :'expected_rows'::bigint
           AND coalesce(sum(amount_cents), 0) = :'expected_cents'::numeric AS external_ok
FROM :"schema".:"external_table"
\gset
\echo Строк во внешней таблице: :external_rows. Выручка в центах: :external_cents
\if :external_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Внешняя таблица расходится с CSV'; END $$;
\endif

\echo === 2. Загрузка распределённой таблицы ===
CREATE TABLE :"schema".:"trips_table" (
    pickup_day date NOT NULL,
    pickup_zone_id integer NOT NULL,
    passenger_count numeric NOT NULL,
    trip_distance numeric NOT NULL,
    amount_cents bigint NOT NULL,
    vendor_id integer NOT NULL,
    pickup_at timestamp NOT NULL,
    dropoff_at timestamp NOT NULL
) DISTRIBUTED BY (pickup_at);

INSERT INTO :"schema".:"trips_table"
SELECT pickup_day, pickup_zone_id, passenger_count, trip_distance,
       amount_cents, vendor_id, pickup_at, dropoff_at
FROM :"schema".:"external_table";

SELECT count(*) AS loaded_rows, coalesce(sum(amount_cents), 0) AS loaded_cents,
       count(*) = :'expected_rows'::bigint
           AND coalesce(sum(amount_cents), 0) = :'expected_cents'::numeric AS load_ok
FROM :"schema".:"trips_table"
\gset
\echo Строк во внутренней таблице: :loaded_rows. Выручка в центах: :loaded_cents
\if :load_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Внутренняя таблица расходится с CSV'; END $$;
\endif

\echo === 3. Распределение по сегментам ===
WITH per_segment AS (
    SELECT gp_segment_id AS segment, count(*) AS rows
    FROM :"schema".:"trips_table"
    GROUP BY gp_segment_id
)
SELECT segment, rows, round(100.0 * rows / sum(rows) OVER (), 3) AS pct
FROM per_segment ORDER BY segment;

WITH per_segment AS (
    SELECT gp_segment_id AS segment, count(*) AS rows
    FROM :"schema".:"trips_table"
    GROUP BY gp_segment_id
)
SELECT round(max(rows)::numeric / nullif(min(rows), 0), 4) AS skew_ratio,
       count(*) = 2 AND min(segment) = 0 AND max(segment) = 1
           AND max(rows) <= 2 * min(rows) AS distribution_ok
FROM per_segment
\gset
\echo Перекос max/min: :skew_ratio
\if :distribution_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Данные не распределены по сегментам 0 и 1 либо перекос больше 2'; END $$;
\endif

\ir analytics.sql

\echo === 5. Дневная витрина (CTAS) ===
CREATE TABLE :"schema".:"daily_table" AS
SELECT pickup_day, count(*) AS trips,
       round(sum(amount_cents) / 100.0, 2) AS revenue_usd,
       avg(trip_distance) AS avg_distance
FROM :"schema".:"trips_table"
GROUP BY pickup_day
DISTRIBUTED BY (pickup_day);

SELECT pickup_day, trips, revenue_usd, round(avg_distance, 3) AS avg_distance
FROM :"schema".:"daily_table" ORDER BY pickup_day;

SELECT count(*) AS daily_rows, coalesce(sum(trips), 0) AS daily_trips,
       coalesce(sum(revenue_usd), 0) AS daily_revenue,
       coalesce(sum(trips), 0) = :'expected_rows'::bigint
           AND coalesce(sum(revenue_usd), 0) * 100 = :'expected_cents'::numeric AS daily_ok
FROM :"schema".:"daily_table"
\gset
\echo Строк в витрине: :daily_rows. Поездок: :daily_trips. Выручка в USD: :daily_revenue
\if :daily_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Итоги витрины расходятся с CSV'; END $$;
\endif

\echo === 6. Статистика, размер и уборка ===
ANALYZE :"schema".:"trips_table";
ANALYZE :"schema".:"daily_table";

SELECT sotdtablename AS table_name,
       sotdsize + sotdtoastsize + sotdadditionalsize AS bytes
FROM gp_toolkit.gp_size_of_table_disk
WHERE sotdschemaname = :'schema'
  AND sotdtablename IN (:'trips_table', :'daily_table')
ORDER BY table_name;

SELECT coalesce(sum(sotdsize + sotdtoastsize + sotdadditionalsize), 0) AS total_bytes,
       count(*) = 2 AND coalesce(sum(sotdsize + sotdtoastsize + sotdadditionalsize), 0)
           BETWEEN 1 AND 1000000000 AS size_ok
FROM gp_toolkit.gp_size_of_table_disk
WHERE sotdschemaname = :'schema'
  AND sotdtablename IN (:'trips_table', :'daily_table')
\gset
\echo Общий размер таблиц в байтах: :total_bytes
\if :size_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Не удалось измерить обе таблицы или превышен лимит 1 ГБ'; END $$;
\endif

DROP EXTERNAL TABLE :"schema".:"external_table";
SELECT to_regclass(format('%I.%I', :'schema', :'external_table')) IS NULL AS external_removed;
