"""Upload the VitalContext dataset CSVs to Supabase with the supabase-py client.

Reads the three CSVs produced by export_csv.py and upserts them into the dataset_* tables.
Idempotent (upsert on the primary key), so re-running converges to exactly the shipped data.
Parents (person, variable) load before metric_day to satisfy the foreign keys.

Setup:
    pip install "supabase>=2.0" python-dotenv     # python-dotenv is optional (for .env)

Credentials (env vars, or a .env file in this folder):
    SUPABASE_URL=https://YOUR-PROJECT.supabase.co
    SUPABASE_SERVICE_ROLE_KEY=eyJ...              # service_role, NOT the anon key

The service_role key is required: RLS allows only SELECT to authenticated clients, so inserts
must bypass RLS. Keep this key out of the app and out of source control (.env is git-ignored).

Usage:
    python3 upload_to_supabase.py            # upload all three tables
    python3 upload_to_supabase.py --verify   # only re-check row counts
"""
import argparse
import csv
import json
import os
import pathlib
import sys

try:
    from supabase import create_client
except ImportError:
    print('error: supabase not installed. Run:  pip install "supabase>=2.0"', file=sys.stderr)
    sys.exit(2)

HERE = pathlib.Path(__file__).resolve().parent

# Load a .env in this folder if python-dotenv is present (optional convenience).
try:
    from dotenv import load_dotenv
    load_dotenv(HERE / ".env")
except ImportError:
    pass

# Per table: csv file, conflict key, expected count, and column coercers. A coercer maps the
# raw CSV string (or "" for NULL) to the value sent to Postgres. Columns not listed stay str.
INT = lambda s: int(s)
FLOAT = lambda s: float(s)
JSONB = lambda s: json.loads(s)  # '["Apple Watch"]' -> ["Apple Watch"], so jsonb gets an array

TABLES = [
    dict(name="dataset_person", file="csv/dataset_person.csv", conflict="person_id", expect=8,
         coerce={"iphone_sleep_schedule": INT, "record_days": INT}),
    dict(name="dataset_variable", file="csv/dataset_variable.csv", conflict="variable_id", expect=16,
         coerce={}),
    dict(name="dataset_metric_day", file="csv/dataset_metric_day.csv",
         conflict="person_id,variable_id,local_date", expect=45136,
         coerce={"value": FLOAT, "sample_count": INT, "hours_with_data": INT, "source_names": JSONB}),
]

BATCH = 1000


def read_rows(path: pathlib.Path, coerce: dict) -> list[dict]:
    """CSV -> list of dicts. Empty field -> None; listed columns get their coercer applied."""
    with path.open(newline="", encoding="utf-8") as f:
        out = []
        for raw in csv.DictReader(f):
            row = {}
            for col, val in raw.items():
                if val == "":
                    row[col] = None
                elif col in coerce:
                    row[col] = coerce[col](val)
                else:
                    row[col] = val
            out.append(row)
        return out


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--verify", action="store_true", help="only check row counts, do not upload")
    a = ap.parse_args()

    url = os.environ.get("SUPABASE_URL")
    key = os.environ.get("SUPABASE_SERVICE_ROLE_KEY")
    if not url or not key:
        print("error: set SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY (env or .env).", file=sys.stderr)
        return 2

    client = create_client(url, key)

    if not a.verify:
        for t in TABLES:
            path = HERE / t["file"]
            if not path.exists():
                print(f"error: missing {path}. Run export_csv.py first.", file=sys.stderr)
                return 2
            rows = read_rows(path, t["coerce"])
            print(f"==> {t['name']}: uploading {len(rows)} rows")
            for i in range(0, len(rows), BATCH):
                chunk = rows[i:i + BATCH]
                client.table(t["name"]).upsert(chunk, on_conflict=t["conflict"]).execute()
                print(f"    {min(i + BATCH, len(rows))}/{len(rows)}")

    print("==> Verifying row counts")
    ok = True
    for t in TABLES:
        res = client.table(t["name"]).select("*", count="exact").limit(1).execute()
        n = res.count
        flag = "OK" if n == t["expect"] else "MISMATCH"
        if n != t["expect"]:
            ok = False
        print(f"    {t['name']}: {n} (expected {t['expect']}) {flag}")

    if ok:
        print("==> Done: dataset loaded and verified.")
        return 0
    print("error: row counts do not match the shipped dataset.", file=sys.stderr)
    return 1


if __name__ == "__main__":
    sys.exit(main())
