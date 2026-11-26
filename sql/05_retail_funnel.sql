BEGIN;

CREATE TEMP TABLE retail_raw (
    "timestamp" bigint,
    visitorid integer,
    event text,
    itemid integer,
    transactionid integer
) ON COMMIT DROP;

\copy retail_raw FROM PSTDIN WITH (FORMAT CSV, HEADER MATCH)

CREATE TEMP TABLE retail_valid ON COMMIT DROP AS
SELECT "timestamp" AS event_ms, visitorid AS visitor_id, event AS event_type,
       itemid AS item_id, transactionid AS transaction_id
FROM retail_raw
WHERE "timestamp" > 0
  AND visitorid >= 0
  AND itemid >= 0
  AND (
      (event IN ('view', 'addtocart') AND transactionid IS NULL)
      OR (event = 'transaction' AND transactionid >= 0)
  );

CREATE TEMP TABLE retail_events ON COMMIT DROP AS
SELECT DISTINCT * FROM retail_valid;

CREATE INDEX ON retail_events (visitor_id, item_id, event_ms) WHERE event_type = 'addtocart';
CREATE INDEX ON retail_events (visitor_id, item_id, event_ms) WHERE event_type = 'transaction';
ANALYZE retail_events;

CREATE TEMP TABLE retail_bounds ON COMMIT DROP AS
SELECT min(event_ms) AS first_event_ms, max(event_ms) AS last_event_ms,
       604800000::bigint AS window_ms
FROM retail_events;

CREATE TEMP TABLE retail_first_views ON COMMIT DROP AS
SELECT visitor_id, item_id, min(event_ms) AS view_ms
FROM retail_events
WHERE event_type = 'view'
GROUP BY visitor_id, item_id;

-- Цепочка для одного посетителя и товара в пределах семи суток от первого просмотра.
CREATE TEMP TABLE retail_steps ON COMMIT DROP AS
SELECT v.visitor_id, cart.event_ms AS cart_ms, purchase.event_ms AS purchase_ms
FROM retail_first_views AS v
CROSS JOIN retail_bounds AS b
LEFT JOIN LATERAL (
    SELECT e.event_ms
    FROM retail_events AS e
    WHERE e.event_type = 'addtocart'
      AND e.visitor_id = v.visitor_id AND e.item_id = v.item_id
      AND e.event_ms > v.view_ms AND e.event_ms < v.view_ms + b.window_ms
    ORDER BY e.event_ms
    LIMIT 1
) AS cart ON true
LEFT JOIN LATERAL (
    SELECT e.event_ms
    FROM retail_events AS e
    WHERE e.event_type = 'transaction'
      AND e.visitor_id = v.visitor_id AND e.item_id = v.item_id
      AND e.event_ms > cart.event_ms AND e.event_ms < v.view_ms + b.window_ms
    ORDER BY e.event_ms
    LIMIT 1
) AS purchase ON true
WHERE v.view_ms <= b.last_event_ms - b.window_ms;

CREATE SCHEMA IF NOT EXISTS retailrocket;
DROP TABLE IF EXISTS retailrocket.funnel, retailrocket.data_quality;

CREATE TABLE retailrocket.funnel AS
WITH visitors AS (
    SELECT count(DISTINCT visitor_id) AS viewed,
           count(DISTINCT visitor_id) FILTER (WHERE cart_ms IS NOT NULL) AS added,
           count(DISTINCT visitor_id) FILTER (WHERE purchase_ms IS NOT NULL) AS purchased
    FROM retail_steps
),
steps AS (
    SELECT step_order, step, reached, viewed,
           lag(reached) OVER (ORDER BY step_order) AS previous
    FROM visitors
    CROSS JOIN LATERAL (
        VALUES (1, 'view', viewed), (2, 'addtocart', added), (3, 'transaction', purchased)
    ) AS stage(step_order, step, reached)
)
SELECT step_order, step, reached, previous,
       round(reached::numeric / nullif(previous, 0), 8) AS step_conversion,
       round((previous - reached)::numeric / nullif(previous, 0), 8) AS step_dropoff,
       round(reached::numeric / nullif(viewed, 0), 8) AS visit_conversion
FROM steps;

CREATE TABLE retailrocket.data_quality AS
WITH raw AS (
    SELECT count(*) AS events FROM retail_raw
),
valid AS (
    SELECT count(*) AS events FROM retail_valid
),
clean AS (
    SELECT count(*) AS events, count(DISTINCT visitor_id) AS visitors,
           count(*) FILTER (WHERE event_type = 'view') AS view_events,
           count(*) FILTER (WHERE event_type = 'addtocart') AS cart_events,
           count(*) FILTER (WHERE event_type = 'transaction') AS transaction_events
    FROM retail_events
),
pairs AS (
    SELECT count(*) AS view_pairs FROM retail_first_views
),
eligible AS (
    SELECT count(*) AS view_pairs FROM retail_steps
)
SELECT metric, value
FROM raw CROSS JOIN valid CROSS JOIN clean CROSS JOIN pairs CROSS JOIN eligible
CROSS JOIN retail_bounds AS bounds
CROSS JOIN LATERAL (
    VALUES ('raw_events', raw.events::text),
           ('invalid_events', (raw.events - valid.events)::text),
           ('exact_duplicate_events', (valid.events - clean.events)::text),
           ('clean_events', clean.events::text),
           ('unique_visitors', clean.visitors::text),
           ('view_events', clean.view_events::text),
           ('addtocart_events', clean.cart_events::text),
           ('transaction_events', clean.transaction_events::text),
           ('view_pairs', pairs.view_pairs::text),
           ('eligible_view_pairs', eligible.view_pairs::text),
           ('excluded_view_pairs', (pairs.view_pairs - eligible.view_pairs)::text),
           ('first_event_utc', to_char(to_timestamp(bounds.first_event_ms / 1000.0) AT TIME ZONE 'UTC',
             'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"')),
           ('last_event_utc', to_char(to_timestamp(bounds.last_event_ms / 1000.0) AT TIME ZONE 'UTC',
             'YYYY-MM-DD"T"HH24:MI:SS.MS"Z"'))
) AS metrics(metric, value);

COMMIT;
