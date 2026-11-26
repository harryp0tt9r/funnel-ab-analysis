-- Первый визит, открытие и регистрация
CREATE OR REPLACE VIEW visitor_funnel AS
WITH first_visits AS (
    SELECT visitor_id, min(event_at) AS visit_at
    FROM events
    WHERE event_type = 'visit'
    GROUP BY visitor_id
)
SELECT v.visitor_id, v.device, v.channel, f.visit_at, opened.open_at, completed.registration_at
FROM first_visits AS f
JOIN visitors AS v USING (visitor_id)
LEFT JOIN LATERAL (
    SELECT min(e.event_at) AS open_at
    FROM events AS e
    WHERE e.visitor_id = f.visitor_id AND e.event_type = 'form_open' AND e.event_at > f.visit_at
) AS opened ON true
LEFT JOIN LATERAL (
    SELECT min(e.event_at) AS registration_at
    FROM events AS e
    WHERE e.visitor_id = f.visitor_id AND e.event_type = 'registration' AND e.event_at > opened.open_at
) AS completed ON true;

CREATE OR REPLACE VIEW funnel_metrics AS
WITH counts AS (
    SELECT CASE
               WHEN grouping(device) = 0 THEN 'device'
               WHEN grouping(channel) = 0 THEN 'channel'
               ELSE 'all'
           END AS segment_type,
           coalesce(device, channel, 'all') AS segment,
           count(*) AS visits,
           count(open_at) AS form_opens,
           count(registration_at) AS registrations
    FROM visitor_funnel
    GROUP BY GROUPING SETS ((), (device), (channel))
),
steps AS (
    SELECT c.segment_type, c.segment, s.step_order, s.step, s.reached, c.visits
    FROM counts AS c
    CROSS JOIN LATERAL (
        VALUES (1, 'visit', c.visits),
               (2, 'form_open', c.form_opens),
               (3, 'registration', c.registrations)
    ) AS s(step_order, step, reached)
),
transitions AS (
    SELECT *, lag(reached) OVER (PARTITION BY segment_type, segment ORDER BY step_order) AS previous
    FROM steps
)
SELECT segment_type, segment, step_order, step, reached, previous,
       previous - reached AS dropped,
       round(reached::numeric / nullif(previous, 0), 8) AS step_conversion,
       round((previous - reached)::numeric / nullif(previous, 0), 8) AS step_dropoff,
       round(reached::numeric / nullif(visits, 0), 8) AS visit_conversion
FROM transitions;
