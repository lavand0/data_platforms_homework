\echo === 4а. Поездки, выручка и средний чек по дням ===
SELECT pickup_day, count(*) AS trips,
       round(sum(amount_cents) / 100.0, 2) AS revenue_usd,
       round(avg(amount_cents) / 100.0, 2) AS avg_fare_usd
FROM :"schema".:"trips_table"
GROUP BY pickup_day ORDER BY pickup_day;

\echo === 4б. Топ-10 зон посадки по числу поездок в январе 2024 ===
SELECT z.location_id, z.borough, z.zone, count(*) AS trips,
       round(sum(t.amount_cents) / 100.0, 2) AS revenue_usd
FROM :"schema".:"trips_table" AS t
JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id
WHERE t.pickup_day >= DATE '2024-01-01' AND t.pickup_day < DATE '2024-02-01'
GROUP BY z.location_id, z.borough, z.zone
ORDER BY trips DESC, z.location_id
LIMIT 10;

SELECT count(z.location_id) AS matched_trips,
       count(*) - count(z.location_id) AS unmatched_trips,
       count(*) = :'expected_rows'::bigint
           AND count(*) = count(z.location_id) AS join_ok
FROM :"schema".:"trips_table" AS t
LEFT JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id
\gset
\echo Поездок с совпадением в справочнике: :matched_trips. Без совпадения: :unmatched_trips
\if :join_ok
\else
DO $$ BEGIN RAISE EXCEPTION 'Справочник теряет или дублирует строки'; END $$;
\endif
