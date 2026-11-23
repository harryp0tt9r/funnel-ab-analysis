BEGIN;

CREATE TABLE IF NOT EXISTS visitors (
    visitor_id integer PRIMARY KEY CHECK (visitor_id > 0),
    device text NOT NULL CHECK (device IN ('mobile', 'desktop', 'tablet')),
    channel text NOT NULL CHECK (channel IN ('organic', 'paid', 'referral', 'direct'))
);

CREATE TABLE IF NOT EXISTS events (
    event_id integer PRIMARY KEY CHECK (event_id > 0),
    visitor_id integer NOT NULL REFERENCES visitors (visitor_id),
    event_type text NOT NULL CHECK (event_type IN ('visit', 'form_open', 'registration')),
    event_at timestamptz NOT NULL,
    UNIQUE (visitor_id, event_type, event_at)
);

CREATE TABLE IF NOT EXISTS assignments (
    visitor_id integer PRIMARY KEY REFERENCES visitors (visitor_id),
    variant text NOT NULL CHECK (variant IN ('A', 'B')),
    assigned_at timestamptz NOT NULL
);

CREATE OR REPLACE VIEW study_period AS
SELECT '2026-09-01 00:00:00+00'::timestamptz AS starts_at,
       '2026-10-01 00:00:00+00'::timestamptz AS observed_until;

COMMIT;
