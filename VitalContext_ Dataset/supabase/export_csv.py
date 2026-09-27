"""Export the three reference tables to CSV, deterministically, for the Supabase upload.

Loads vitalcontext_synthetic_v1_1.sql into an in-memory SQLite database (exactly as
validate_dataset.py does) and writes person, variable and metric_day to CSV in a fixed row
order. Going through SQLite preserves types and NULLs faithfully, so the CSV is a true copy
of the shipped data. The answer key is never touched.

Reproducible: same input .sql -> byte-identical CSVs.

Usage: python3 export_csv.py            # reads ../vitalcontext_synthetic_v1_1.sql
       python3 export_csv.py --src PATH --out DIR
"""
import argparse
import csv
import pathlib
import sqlite3
import sys

# (source table, output file, columns, ORDER BY) — column order matches the Supabase tables.
EXPORTS = [
    ("person", "dataset_person.csv",
     ["person_id", "label", "age_band", "time_zone", "devices_owned", "devices_recorded",
      "designed_pattern", "wear_pattern", "anchor_context_profile", "iphone_sleep_schedule",
      "record_start", "record_days"],
     "person_id"),
    ("variable", "dataset_variable.csv",
     ["variable_id", "display_name", "hk_identifier", "canonical_unit", "aggregation_class",
      "default_aggregator", "domain", "registry_metric_id", "swift_health_metric"],
     "variable_id"),
    ("metric_day", "dataset_metric_day.csv",
     ["person_id", "variable_id", "local_date", "value", "sample_count", "hours_with_data",
      "source_names", "priority_source"],
     "person_id, variable_id, local_date"),
]


def main() -> int:
    ap = argparse.ArgumentParser()
    here = pathlib.Path(__file__).resolve().parent
    ap.add_argument("--src", type=pathlib.Path, default=here.parent / "vitalcontext_synthetic_v1_1.sql")
    ap.add_argument("--out", type=pathlib.Path, default=here / "csv")
    a = ap.parse_args()

    if not a.src.exists():
        print(f"error: source not found: {a.src}", file=sys.stderr)
        return 2
    if "truth" in a.src.name:
        print("refusing to export the answer key", file=sys.stderr)
        return 2

    con = sqlite3.connect(":memory:")
    con.executescript(a.src.read_text(encoding="utf-8"))
    a.out.mkdir(parents=True, exist_ok=True)

    for table, filename, columns, order in EXPORTS:
        rows = con.execute(f"SELECT {', '.join(columns)} FROM {table} ORDER BY {order}").fetchall()
        path = a.out / filename
        # newline="" per the csv module; NULL is written as an empty field, which the uploader
        # maps back to None (no column in these tables holds a legitimately empty string).
        with path.open("w", newline="", encoding="utf-8") as f:
            w = csv.writer(f)
            w.writerow(columns)
            w.writerows(rows)
        print(f"wrote {path}  ({len(rows)} rows)")

    con.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())
