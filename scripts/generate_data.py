import csv
import random
from datetime import datetime, timedelta, timezone
from pathlib import Path

SEED = 260923
VISITORS = 16_000
START = datetime(2026, 9, 1, tzinfo=timezone.utc)
CUTOFF = datetime(2026, 10, 1, tzinfo=timezone.utc)
OUTPUT = Path(__file__).resolve().parents[1] / "data" / "raw"

OPEN_RATE = {"mobile": 0.67, "desktop": 0.79, "tablet": 0.70}
CHANNEL_ADJUSTMENT = {"organic": 0, "paid": -0.035, "referral": 0.035, "direct": 0.015}


def write_csv(name, fields, rows):
    with (OUTPUT / name).open("w", encoding="utf-8", newline="") as stream:
        writer = csv.writer(stream, lineterminator="\n")
        writer.writerow(fields)
        writer.writerows(rows)


def main():
    rng = random.Random(SEED)
    visitors, events, assignments = [], [], []

    def add_event(visitor_id, event_type, event_at):
        if event_at < CUTOFF:
            events.append((len(events) + 1, visitor_id, event_type, event_at.isoformat()))

    for visitor_id in range(1, VISITORS + 1):
        device = rng.choices(list(OPEN_RATE), weights=[58, 34, 8])[0]
        channel = rng.choices(list(CHANNEL_ADJUSTMENT), weights=[39, 27, 16, 18])[0]
        visitors.append((visitor_id, device, channel))

        visit_at = START + timedelta(seconds=rng.randrange(int((CUTOFF - START).total_seconds())))
        add_event(visitor_id, "visit", visit_at)

        open_at = visit_at + timedelta(seconds=rng.randint(10, 3600))
        if rng.random() >= OPEN_RATE[device] + CHANNEL_ADJUSTMENT[channel] or open_at >= CUTOFF:
            continue

        add_event(visitor_id, "form_open", open_at)
        variant = rng.choice(("A", "B"))
        assignments.append((visitor_id, variant, open_at.isoformat()))

        if rng.random() < 0.13:
            add_event(visitor_id, "form_open", open_at + timedelta(seconds=rng.randint(1, 120)))

        completion_probability = 0.43 if variant == "A" else 0.50
        if rng.random() < completion_probability:
            delay = rng.randint(150, 7 * 86400) if rng.random() < 0.96 else rng.randint(7 * 86400 + 1, 11 * 86400)
            completed_at = open_at + timedelta(seconds=delay)
            add_event(visitor_id, "registration", completed_at)
            if rng.random() < 0.045:
                add_event(visitor_id, "registration", completed_at + timedelta(seconds=1))

    # Ошибки в сыром журнале
    duplicate_rows = rng.sample(events, 64)
    for _, visitor_id, event_type, event_at in rng.sample(events, 80):
        events.append((len(events) + 1, visitor_id, event_type, event_at))
    for _, visitor_id, event_type, event_at in rng.sample(events, 40):
        events.append((len(events) + 1, visitor_id, event_type, None))
    for _, visitor_id, event_type, event_at in rng.sample(events, 28):
        events.append((len(events) + 1, visitor_id + VISITORS, event_type, event_at))
    events.extend(duplicate_rows)
    rng.shuffle(events)

    OUTPUT.mkdir(parents=True, exist_ok=True)
    write_csv("visitors.csv", ("visitor_id", "device", "channel"), visitors)
    write_csv("events.csv", ("event_id", "visitor_id", "event_type", "event_at"), events)
    write_csv("assignments.csv", ("visitor_id", "variant", "assigned_at"), assignments)
    print(f"Посетителей {len(visitors):,}, событий {len(events):,}, назначений {len(assignments):,}")


if __name__ == "__main__":
    main()
