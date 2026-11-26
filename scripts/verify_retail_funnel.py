import csv
import math
import sys
from collections import defaultdict
from datetime import datetime, timezone
from pathlib import Path

WINDOW_MS = 7 * 24 * 60 * 60 * 1000
STEPS = ("view", "addtocart", "transaction")


def scan_events(source):
    first_views = {}
    carts = defaultdict(list)
    purchases = defaultdict(list)
    visitors = set()
    invalid = 0
    bounds = None

    with source.open(newline="", encoding="utf-8") as file:
        rows = csv.reader(file)
        assert next(rows) == ["timestamp", "visitorid", "event", "itemid", "transactionid"]
        for raw_count, (ts, visitor, event, item, transaction) in enumerate(rows, start=1):
            if (
                not ts or int(ts) <= 0 or not visitor or int(visitor) < 0
                or not item or int(item) < 0 or event not in STEPS
                or (event == "transaction" and (not transaction or int(transaction) < 0))
                or (event != "transaction" and transaction)
            ):
                invalid += 1
                continue
            timestamp = int(ts)
            visitor_id = int(visitor)
            pair = visitor_id, int(item)
            visitors.add(visitor_id)
            bounds = (min(bounds[0], timestamp), max(bounds[1], timestamp)) if bounds else (timestamp, timestamp)

            if event == "view":
                first_views[pair] = min(first_views.get(pair, timestamp), timestamp)
            elif event == "addtocart":
                carts[pair].append(timestamp)
            else:
                purchases[pair].append(timestamp)

    assert bounds is not None, "В файле нет корректных событий"
    first, last = bounds
    reached = [set(), set(), set()]
    eligible_pairs = 0
    for pair, start in first_views.items():
        end = start + WINDOW_MS
        if end > last:
            continue
        eligible_pairs += 1
        reached[0].add(pair[0])
        first_cart = min((ts for ts in carts.get(pair, ()) if start < ts < end), default=None)
        if first_cart is not None:
            reached[1].add(pair[0])
            if any(first_cart < ts < end for ts in purchases.get(pair, ())):
                reached[2].add(pair[0])

    quality = {
        "raw_events": raw_count,
        "invalid_events": invalid,
        "unique_visitors": len(visitors),
        "view_pairs": len(first_views),
        "eligible_view_pairs": eligible_pairs,
        "excluded_view_pairs": len(first_views) - eligible_pairs,
        "first_event_utc": datetime.fromtimestamp(first / 1000, timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
        "last_event_utc": datetime.fromtimestamp(last / 1000, timezone.utc).isoformat(timespec="milliseconds").replace("+00:00", "Z"),
    }
    return [len(group) for group in reached], quality


def read_csv(path):
    with path.open(newline="", encoding="utf-8") as file:
        return list(csv.DictReader(file))


def verify(source, funnel, quality):
    counts, expected_quality = scan_events(source)
    sql_quality = {row["metric"]: row["value"] for row in read_csv(quality)}
    for name, value in expected_quality.items():
        assert sql_quality[name] == str(value), (name, sql_quality[name], value)
    assert int(sql_quality["clean_events"]) == sum(int(sql_quality[f"{step}_events"]) for step in STEPS)
    assert int(sql_quality["raw_events"]) == sum(
        int(sql_quality[name]) for name in ("clean_events", "invalid_events", "exact_duplicate_events")
    )

    def check_ratio(value, numerator, denominator):
        if denominator:
            assert math.isclose(float(value), numerator / denominator, rel_tol=0, abs_tol=5.1e-9)
        else:
            assert value == ""

    rows = read_csv(funnel)
    assert tuple(row["step"] for row in rows) == STEPS
    for index, row in enumerate(rows):
        count = counts[index]
        assert int(row["step_order"]) == index + 1 and int(row["reached"]) == count
        check_ratio(row["visit_conversion"], count, counts[0])
        if index:
            previous = counts[index - 1]
            assert int(row["previous"]) == previous
            check_ratio(row["step_conversion"], count, previous)
            check_ratio(row["step_dropoff"], previous - count, previous)
        else:
            assert all(row[field] == "" for field in ("previous", "step_conversion", "step_dropoff"))
    print(f"Воронка Retailrocket сверена в Python: {' → '.join(map(str, counts))}.")


if __name__ == "__main__":
    verify(*map(Path, sys.argv[1:]))
