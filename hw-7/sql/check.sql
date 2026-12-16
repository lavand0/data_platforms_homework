BEGIN READ ONLY;

SELECT current_user, current_database(), current_schema();

\echo === Исходная таблица и дневная витрина ===
SELECT count(*) AS stored_trips, count(DISTINCT pickup_at) AS unique_pickups,
       count(DISTINCT pickup_zone_id) AS unique_zones,
       round(sum(amount_cents) / 100.0, 2) AS revenue_usd
FROM team17.team17_asskogoreva_taxi;

SELECT count(*) AS daily_rows, sum(trips) AS trips, sum(revenue_usd) AS revenue_usd
FROM team17.team17_asskogoreva_daily;

SELECT count(*) FILTER (WHERE z.location_id IS NOT NULL) AS matched_trips,
       count(*) FILTER (WHERE z.location_id IS NULL) AS unmatched_trips
FROM team17.team17_asskogoreva_taxi AS t
LEFT JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id;

\echo === Фактический ключ распределения ===
SELECT p.localoid::regclass AS table_name, a.attname AS distribution_key
FROM gp_distribution_policy AS p
JOIN pg_attribute AS a ON a.attrelid = p.localoid AND a.attnum = ANY(p.distkey)
WHERE p.localoid IN ('team17.team17_asskogoreva_taxi'::regclass,
                     'team17.team17_asskogoreva_daily'::regclass)
ORDER BY p.localoid::regclass::text;

\echo === Распределение поездок по сегментам ===
WITH segments AS (
    SELECT gp_segment_id AS segment, count(*) AS rows
    FROM team17.team17_asskogoreva_taxi
    GROUP BY gp_segment_id
)
SELECT segment, rows, round(100.0 * rows / sum(rows) OVER (), 3) AS pct,
       round(max(rows) OVER ()::numeric / min(rows) OVER (), 4) AS skew
FROM segments
ORDER BY segment;

\echo === Размер таблиц на диске (байт) ===
SELECT coalesce(sotdtablename::text, 'TOTAL') AS table_name,
       sum(sotdsize + sotdtoastsize + sotdadditionalsize) AS bytes
FROM gp_toolkit.gp_size_of_table_disk
WHERE sotdschemaname = 'team17'
  AND sotdtablename IN ('team17_asskogoreva_taxi', 'team17_asskogoreva_daily')
GROUP BY GROUPING SETS ((sotdtablename), ())
ORDER BY sotdtablename NULLS LAST;

\echo === KPI дашборда за январь 2024 ===
WITH dataset AS (:dataset_sql)
SELECT count(*) AS trips, round(sum(fare_usd), 2) AS revenue_usd,
       round(avg(fare_usd), 2) AS avg_fare_usd
FROM dataset;

\echo === Поездки по дням ===
WITH dataset AS (:dataset_sql)
SELECT pickup_date, count(*) AS trips
FROM dataset GROUP BY pickup_date ORDER BY pickup_date;

\echo === Поездки по часам ===
WITH dataset AS (:dataset_sql)
SELECT pickup_hour, count(*) AS trips
FROM dataset GROUP BY pickup_hour ORDER BY pickup_hour;

\echo === Поездки по районам ===
WITH dataset AS (:dataset_sql)
SELECT borough, count(*) AS trips
FROM dataset GROUP BY borough ORDER BY trips DESC, borough;

\echo === Топ-10 зон посадки ===
WITH dataset AS (:dataset_sql)
SELECT pickup_zone, count(*) AS trips
FROM dataset GROUP BY pickup_zone ORDER BY trips DESC, pickup_zone LIMIT 10;

\echo === Сверка CSV, таблиц, справочника и датасета ===
WITH reference_counts AS (
    SELECT pickup_zone_id, count(*) AS matches
    FROM (SELECT DISTINCT pickup_zone_id FROM team17.team17_asskogoreva_taxi) AS t
    JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id
    GROUP BY pickup_zone_id
), source_totals AS (
    SELECT count(*) AS trips, sum(amount_cents) AS cents,
           count(*) FILTER (WHERE pickup_day >= DATE '2024-01-01'
                              AND pickup_day < DATE '2024-02-01') AS january_trips
    FROM team17.team17_asskogoreva_taxi
), daily_totals AS (
    SELECT sum(trips) AS trips, sum(revenue_usd) * 100 AS cents
    FROM team17.team17_asskogoreva_daily
), dataset AS (:dataset_sql)
SELECT source_totals.trips = :'csv_rows'::bigint
       AND source_totals.cents = :'csv_cents'::numeric
       AND daily_totals.trips = source_totals.trips
       AND daily_totals.cents = source_totals.cents
       AND (SELECT count(*) FROM reference_counts) =
           (SELECT count(DISTINCT pickup_zone_id) FROM team17.team17_asskogoreva_taxi)
       AND NOT EXISTS (SELECT 1 FROM reference_counts WHERE matches <> 1)
       AND (SELECT count(*) FROM dataset) = source_totals.january_trips AS checks_ok
FROM source_totals, daily_totals
\gset
\if :checks_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Данные дашборда, таблиц и CSV расходятся'; END $$;
\endif

COMMIT;
