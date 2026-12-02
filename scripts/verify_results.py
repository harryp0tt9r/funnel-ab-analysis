import csv
from collections import defaultdict
from datetime import datetime
from math import isclose
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def read_csv(path):
    with (ROOT / path).open(newline="", encoding="utf-8") as stream:
        return list(csv.DictReader(stream))


def close(value, expected):
    return isclose(float(value), expected, rel_tol=0, abs_tol=5e-9)


def main():
    raw = read_csv("data/raw/events.csv")
    rejected = {int(row["row_no"]) for row in read_csv("build/rejected_events.csv")}
    quality = {row["metric"]: int(row["rows"]) for row in read_csv("build/data_quality.csv")}
    assert quality["raw"] == len(raw)
    assert quality["raw"] - quality["accepted"] == len(rejected)

    # Воронка из очищенных строк журнала
    journeys = defaultdict(list)
    for row_no, row in enumerate(raw, start=1):
        if row_no not in rejected:
            journeys[row["visitor_id"]].append((datetime.fromisoformat(row["event_at"]), row["event_type"]))

    counts = defaultdict(lambda: [0, 0, 0])
    steps = ["visit", "form_open", "registration"]
    for visitor in read_csv("data/raw/visitors.csv"):
        reached = 0
        last_at = None
        for event_at, event_type in sorted(journeys[visitor["visitor_id"]]):
            if event_type == steps[reached] and (last_at is None or event_at > last_at):
                reached += 1
                last_at = event_at
                if reached == len(steps):
                    break
        for segment in [("all", "all"), ("device", visitor["device"]), ("channel", visitor["channel"])]:
            if reached:
                for step in range(reached):
                    counts[segment][step] += 1

    funnel = read_csv("build/funnel.csv")
    assert len(funnel) == len(counts) * len(steps)
    assert len({(row["segment_type"], row["segment"], row["step"]) for row in funnel}) == len(funnel)
    for row in funnel:
        visits, opens, registrations = counts[(row["segment_type"], row["segment"])]
        index = steps.index(row["step"])
        step_counts = [visits, opens, registrations]
        reached = step_counts[index]
        assert int(row["step_order"]) == index + 1 and int(row["reached"]) == reached
        assert close(row["visit_conversion"], reached / visits)
        if index:
            previous = step_counts[index - 1]
            assert int(row["previous"]) == previous and int(row["dropped"]) == previous - reached
            if previous:
                assert close(row["step_conversion"], reached / previous)
                assert close(row["step_dropoff"], 1 - reached / previous)
            else:
                assert row["step_conversion"] == row["step_dropoff"] == ""
        else:
            assert all(row[field] == "" for field in ("previous", "dropped", "step_conversion", "step_dropoff"))

    print(f"Сверено строк воронки: {len(funnel)}. Группы A/B сверены в ноутбуке.")


if __name__ == "__main__":
    main()
