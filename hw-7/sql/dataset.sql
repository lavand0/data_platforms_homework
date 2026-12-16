SELECT t.pickup_day::text AS pickup_date,
       EXTRACT(HOUR FROM t.pickup_at)::integer AS pickup_hour,
       coalesce(z.borough, 'Unknown') AS borough,
       coalesce(z.zone, 'Unknown') || ' [' || t.pickup_zone_id || ']' AS pickup_zone,
       t.amount_cents / 100.0 AS fare_usd
FROM team17.team17_asskogoreva_taxi AS t
LEFT JOIN public.taxi_zones AS z ON z.location_id = t.pickup_zone_id
WHERE t.pickup_day >= DATE '2024-01-01'
  AND t.pickup_day < DATE '2024-02-01'
