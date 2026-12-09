import csv
import sys
from pathlib import Path


EXPECTED_HEADER = [
    "pickup_day",
    "pickup_zone_id",
    "passenger_count",
    "trip_distance",
    "amount_cents",
    "vendor_id",
    "pickup_at",
    "dropoff_at",
]


def summarize(path):
    row_count = 0
    amount_cents = 0
    timestamps = set()
    with path.open(encoding="utf-8", newline="") as source:
        rows = csv.DictReader(source, strict=True)
        if rows.fieldnames != EXPECTED_HEADER:
            raise ValueError(f"Неожиданный заголовок CSV: {rows.fieldnames}")
        for row in rows:
            if None in row or not all(row.values()):
                raise ValueError(f"Неполная строка CSV: {rows.line_num}")
            row_count += 1
            amount_cents += int(row["amount_cents"])
            timestamps.add(row["pickup_at"])
    if row_count == 0:
        raise ValueError("CSV не содержит данных")
    return row_count, amount_cents, len(timestamps)


if __name__ == "__main__":
    print(*summarize(Path(sys.argv[1])))
