BEGIN;

CREATE TEMP TABLE stage_visitors (LIKE visitors);
CREATE TEMP TABLE stage_events (
    row_no bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    event_id integer,
    visitor_id integer,
    event_type text,
    event_at timestamptz
);
CREATE TEMP TABLE stage_assignments (LIKE assignments);

\copy stage_visitors FROM 'data/raw/visitors.csv' WITH (FORMAT csv, HEADER MATCH)
\copy stage_events (event_id, visitor_id, event_type, event_at) FROM 'data/raw/events.csv' WITH (FORMAT csv, HEADER MATCH)
\copy stage_assignments FROM 'data/raw/assignments.csv' WITH (FORMAT csv, HEADER MATCH)

-- Проверка посетителей
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM stage_visitors
        WHERE visitor_id <= 0 OR device NOT IN ('mobile', 'desktop', 'tablet')
            OR channel NOT IN ('organic', 'paid', 'referral', 'direct')
    ) OR EXISTS (
        SELECT 1 FROM stage_visitors GROUP BY visitor_id HAVING count(*) > 1
    ) THEN
        RAISE EXCEPTION 'Недопустимые или неуникальные посетители';
    END IF;
END $$;

ANALYZE stage_visitors;
ANALYZE stage_events;

-- Проверка событий и дублей
CREATE TEMP TABLE reviewed_events AS
WITH validated AS (
    SELECT e.*,
           CASE
               WHEN e.event_id IS NULL OR e.visitor_id IS NULL
                    OR NULLIF(btrim(e.event_type), '') IS NULL OR e.event_at IS NULL
                   THEN 'missing_required'
               WHEN e.event_id <= 0 OR e.visitor_id <= 0
                    OR e.event_type NOT IN ('visit', 'form_open', 'registration')
                    OR e.event_at < p.starts_at OR e.event_at >= p.observed_until
                   THEN 'invalid_value'
               WHEN v.visitor_id IS NULL THEN 'unknown_visitor'
           END AS issue
    FROM stage_events AS e
    CROSS JOIN study_period AS p
    LEFT JOIN stage_visitors AS v USING (visitor_id)
),
id_counts AS (
    SELECT event_id, count(DISTINCT (visitor_id, event_type, event_at)) AS payloads
    FROM validated
    WHERE issue IS NULL
    GROUP BY event_id
),
ranked_ids AS (
    SELECT v.row_no, i.payloads,
           row_number() OVER (PARTITION BY v.event_id ORDER BY v.row_no) AS id_rank
    FROM validated AS v
    JOIN id_counts AS i USING (event_id)
    WHERE v.issue IS NULL
),
ranked_replays AS (
    SELECT v.row_no,
           row_number() OVER (
               PARTITION BY v.visitor_id, v.event_type, v.event_at
               ORDER BY v.event_id
           ) AS replay_rank
    FROM validated AS v
    JOIN ranked_ids AS i USING (row_no)
    WHERE i.payloads = 1 AND i.id_rank = 1
)
SELECT v.row_no, v.event_id, v.visitor_id, v.event_type, v.event_at,
       CASE
           WHEN v.issue IS NOT NULL THEN v.issue
           WHEN i.payloads > 1 THEN 'conflicting_id'
           WHEN i.id_rank > 1 THEN 'duplicate_id'
           WHEN r.replay_rank > 1 THEN 'event_replay'
       END AS issue
FROM validated AS v
LEFT JOIN ranked_ids AS i USING (row_no)
LEFT JOIN ranked_replays AS r USING (row_no);

ANALYZE reviewed_events;

-- Проверка назначений по первому открытию
DO $$
BEGIN
    IF EXISTS (
        SELECT 1 FROM stage_assignments GROUP BY visitor_id HAVING count(*) > 1
    ) OR EXISTS (
        WITH first_visits AS (
            SELECT visitor_id, min(event_at) AS visit_at
            FROM reviewed_events
            WHERE event_type = 'visit' AND issue IS NULL
            GROUP BY visitor_id
        ),
        first_forms AS (
            SELECT e.visitor_id, min(e.event_at) AS first_open_at
            FROM reviewed_events AS e
            JOIN first_visits AS v USING (visitor_id)
            WHERE e.event_type = 'form_open' AND e.issue IS NULL AND e.event_at > v.visit_at
            GROUP BY e.visitor_id
        )
        SELECT 1
        FROM stage_assignments AS a
        FULL JOIN first_forms AS f USING (visitor_id)
        WHERE a.variant IS NULL OR a.variant NOT IN ('A', 'B')
            OR a.assigned_at IS DISTINCT FROM f.first_open_at
    ) THEN
        RAISE EXCEPTION 'Назначения не совпадают с первыми открытиями формы после визита';
    END IF;
END $$;

CREATE TABLE IF NOT EXISTS rejected_events (
    row_no bigint PRIMARY KEY,
    event_id integer,
    visitor_id integer,
    event_type text,
    event_at timestamptz,
    issue text NOT NULL
);

TRUNCATE assignments, events, visitors, rejected_events;
INSERT INTO visitors SELECT * FROM stage_visitors;
INSERT INTO events
SELECT event_id, visitor_id, event_type, event_at
FROM reviewed_events WHERE issue IS NULL;
INSERT INTO assignments SELECT * FROM stage_assignments;
INSERT INTO rejected_events SELECT * FROM reviewed_events WHERE issue IS NOT NULL;

CREATE OR REPLACE VIEW event_quality AS
SELECT 'raw' AS metric, (SELECT count(*) FROM events)
    + (SELECT count(*) FROM rejected_events) AS rows
UNION ALL
SELECT 'accepted', count(*) FROM events
UNION ALL
SELECT issue, count(*) FROM rejected_events GROUP BY issue;

ANALYZE visitors;
ANALYZE events;
ANALYZE assignments;

COMMIT;
