-- Одна строка на назначенного участника
CREATE OR REPLACE VIEW experiment_participants AS
SELECT a.visitor_id, a.variant, a.assigned_at, f.registration_at, p.observed_until
FROM assignments AS a
JOIN visitor_funnel AS f USING (visitor_id)
CROSS JOIN study_period AS p;

-- Сверка по журналу событий
CREATE OR REPLACE VIEW experiment_sql_check AS
WITH cohort AS (
    SELECT a.*,
           a.assigned_at + interval '168 hours' <= p.observed_until AS mature,
           EXISTS (
               SELECT 1
               FROM events AS e
               WHERE e.visitor_id = a.visitor_id AND e.event_type = 'registration'
                 AND e.event_at > a.assigned_at
                 AND e.event_at < a.assigned_at + interval '168 hours'
           ) AS converted
    FROM assignments AS a
    CROSS JOIN study_period AS p
),
counts AS (
    SELECT variant,
           count(*) AS assigned,
           count(*) FILTER (WHERE NOT mature) AS excluded,
           count(*) FILTER (WHERE mature) AS eligible,
           count(*) FILTER (WHERE mature AND converted) AS registered_7d
    FROM cohort
    GROUP BY variant
)
SELECT *, round(registered_7d::numeric / nullif(eligible, 0), 8) AS conversion
FROM counts;
