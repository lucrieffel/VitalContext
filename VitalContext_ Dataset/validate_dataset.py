"""Validate the shipped dataset on its own: structure, keys, ranges and the rules the dictionary states.

This runs against the .sql files in this folder and needs nothing else — no generator, no answer key, no
network. Use it after loading the data, after editing it, or before trusting a copy someone sent you.

Usage: python3 validate_dataset.py [--dir .]
Exit 1 on any failure. Python 3.11+, standard library only.
"""
import argparse
import datetime as dt
import pathlib
import sqlite3
import sys

EXPECTED_TABLES = {"dataset_meta", "person", "variable", "metric_day", "metric_day_source",
                   "day_status", "sleep_session", "workout"}
# Ranges a real Apple Watch could produce. A value outside these is a data error, not an unusual person.
RANGES = {"sleep_duration": (60, 900), "sleep_efficiency": (50, 100), "deep_sleep_minutes": (0, 300),
          "rem_sleep_minutes": (0, 300), "sleep_onset_time": (-600, 900), "sleep_consistency": (0, 600),
          "steps": (0, 60000), "walking_distance": (0, 60000), "exercise_minutes": (0, 400),
          "active_energy": (0, 4000), "workout_duration": (0, 600), "heart_rate": (35, 160),
          "resting_heart_rate": (30, 120), "hrv_sdnn": (5, 250), "respiratory_rate": (5, 30),
          "vo2_max": (15, 70)}
results = []


def check(ok, title, detail=""):
    results.append((bool(ok), title, detail))


def load(path: pathlib.Path) -> sqlite3.Connection:
    con = sqlite3.connect(":memory:")
    con.executescript(path.read_text(encoding="utf-8"))
    return con


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--dir", type=pathlib.Path, default=pathlib.Path("."))
    a = ap.parse_args()
    main_sql = a.dir / "vitalcontext_synthetic_v1_1.sql"
    if not main_sql.exists():
        print(f"no dataset at {main_sql}")
        return 1
    con = load(main_sql)
    q = lambda s, *args: con.execute(s, args).fetchall()

    # ---- structure
    tables = {r[0] for r in q("SELECT name FROM sqlite_master WHERE type='table'")}
    check(EXPECTED_TABLES <= tables, "all expected tables are present", f"missing {sorted(EXPECTED_TABLES - tables)}")
    check(not [t for t in tables if t.startswith("truth_")], "the dataset holds no answer-key table",
          "the answer key belongs in its own file")
    people = [r[0] for r in q("SELECT person_id FROM person ORDER BY 1")]
    check(len(people) == 8, "eight people", ", ".join(people))
    check(q("SELECT COUNT(*) FROM variable")[0][0] == 16, "sixteen measures")

    # ---- keys
    dupes = q("""SELECT COUNT(*) FROM (SELECT person_id, variable_id, local_date FROM metric_day
                 GROUP BY 1,2,3 HAVING COUNT(*) > 1)""")[0][0]
    check(dupes == 0, "one row per person, measure and day", f"{dupes} duplicates")
    orphans = q("""SELECT COUNT(*) FROM metric_day m LEFT JOIN person p USING (person_id)
                   LEFT JOIN variable v USING (variable_id) WHERE p.person_id IS NULL OR v.variable_id IS NULL""")[0][0]
    check(orphans == 0, "every row points at a person and a measure that exist", f"{orphans} orphans")
    for table in ("metric_day", "sleep_session", "workout", "day_status", "metric_day_source"):
        bad = q(f"""SELECT COUNT(*) FROM {table} t LEFT JOIN person p USING (person_id) WHERE p.person_id IS NULL""")[0][0]
        check(bad == 0, f"{table}: every person_id exists", f"{bad} unknown")

    # ---- the date grid, per person, including the short record
    grid = []
    for pid, start, days in q("SELECT person_id, record_start, record_days FROM person"):
        lo, hi, n = q("SELECT MIN(local_date), MAX(local_date), COUNT(*) FROM day_status WHERE person_id=?", pid)[0]
        span = (dt.date.fromisoformat(hi) - dt.date.fromisoformat(lo)).days + 1
        rows = q("SELECT COUNT(*) FROM metric_day WHERE person_id=?", pid)[0][0]
        early = q("SELECT COUNT(*) FROM metric_day WHERE person_id=? AND local_date < ?", pid, start)[0][0]
        if not (lo == start and n == days == span and rows == days * 16 and early == 0):
            grid.append((pid, lo, start, n, days, span, rows, early))
    check(not grid, "each person's days run without gaps, match record_start and record_days, and hold 16 rows a day",
          f"problems: {grid}")

    # ---- values
    for metric, (lo, hi) in RANGES.items():
        out = q("SELECT COUNT(*) FROM metric_day WHERE variable_id=? AND value IS NOT NULL AND (value < ? OR value > ?)",
                metric, lo, hi)[0][0]
        check(out == 0, f"{metric}: every value inside {lo} to {hi}", f"{out} outside")
    text = q("SELECT COUNT(*) FROM metric_day WHERE value IS NOT NULL AND typeof(value) NOT IN ('real','integer')")[0][0]
    check(text == 0, "missing values are blank, never text or a zero stand-in", f"{text} non-numeric")
    zero_off = q("""SELECT COUNT(*) FROM metric_day w JOIN metric_day e ON e.person_id=w.person_id
                    AND e.local_date=w.local_date AND e.variable_id='exercise_minutes'
                    WHERE w.variable_id='workout_duration' AND w.value = 0 AND e.value IS NULL""")[0][0]
    check(zero_off == 0, "zero workout minutes appear only on days the watch was worn", f"{zero_off} on unworn days")

    # ---- sleep reconciles with its sessions
    mismatch = q("""SELECT COUNT(*) FROM metric_day m JOIN sleep_session s ON s.person_id=m.person_id
                    AND s.wake_date=m.local_date AND s.is_selected=1
                    WHERE m.variable_id='sleep_duration' AND ABS(m.value - s.asleep_min) > 0.05""")[0][0]
    check(mismatch == 0, "time asleep matches the selected sleep session", f"{mismatch} nights differ")
    many = q("SELECT COUNT(*) FROM (SELECT person_id, wake_date FROM sleep_session WHERE is_selected=1 GROUP BY 1,2 HAVING COUNT(*)>1)")[0][0]
    check(many == 0, "one selected session per night", f"{many} nights with more than one")
    stages = q("""SELECT COUNT(*) FROM sleep_session WHERE staged=1 AND
                  ABS(asleep_min - (COALESCE(deep_min,0)+COALESCE(rem_min,0)+COALESCE(core_min,0)+COALESCE(unspecified_min,0))) > 0.2""")[0][0]
    check(stages == 0, "sleep stages add up to time asleep", f"{stages} sessions differ")
    longer = q("""SELECT COUNT(*) FROM sleep_session
                  WHERE asleep_min > (julianday(last_asleep_utc) - julianday(first_asleep_utc)) * 1440 + 0.5""")[0][0]
    check(longer == 0, "no session holds more sleep than the time it covers", f"{longer} sessions")
    unstaged_deep = q("""SELECT COUNT(*) FROM metric_day m JOIN sleep_session s ON s.person_id=m.person_id
                         AND s.wake_date=m.local_date AND s.is_selected=1 AND s.staged=0
                         WHERE m.variable_id IN ('deep_sleep_minutes','rem_sleep_minutes') AND m.value IS NOT NULL""")[0][0]
    check(unstaged_deep == 0, "a night without stages reports no deep or REM sleep, rather than zero", f"{unstaged_deep} values")

    # ---- workouts reconcile with the day
    wk = q("""SELECT COUNT(*) FROM (SELECT w.person_id, w.local_date, SUM(w.duration_min) mins FROM workout w
              WHERE w.is_selected=1 GROUP BY 1,2) t JOIN metric_day m ON m.person_id=t.person_id
              AND m.local_date=t.local_date AND m.variable_id='workout_duration'
              WHERE m.value IS NULL OR ABS(m.value - t.mins) > 0.05""")[0][0]
    check(wk == 0, "workout minutes match the workouts recorded that day", f"{wk} days differ")
    bad_dur = q("""SELECT COUNT(*) FROM workout WHERE ABS(duration_min -
                   (julianday(end_utc) - julianday(start_utc)) * 1440) > 0.5""")[0][0]
    check(bad_dur == 0, "each workout's length matches its start and end", f"{bad_dur} workouts")

    # ---- the missing-data scenarios the dictionary describes
    empty = q("""SELECT COUNT(*) FROM (SELECT local_date FROM metric_day WHERE person_id='VC-005'
                 AND variable_id IN ('steps','heart_rate','sleep_duration','active_energy','walking_distance')
                 GROUP BY local_date HAVING COUNT(value)=0)""")[0][0]
    check(empty > 50, "VC-005 has many days with nothing recorded at all", f"{empty} days")
    nights = q("SELECT COUNT(value) FROM metric_day WHERE person_id='VC-002' AND variable_id='sleep_duration'")[0][0]
    check(nights < 360, "VC-002 is missing nights to overnight charging", f"{nights} of 400 nights recorded")
    short = q("SELECT record_days FROM person WHERE person_id='VC-006'")[0][0]
    check(short < 30, "VC-006 has a short record", f"{short} days")

    # ---- the person files hold one person each and add up to the whole
    total = {}
    for f in sorted((a.dir / "persons").glob("*.sql")):
        p = load(f)
        ids = {r[0] for t in ("metric_day", "sleep_session", "workout", "day_status")
               for r in p.execute(f"SELECT DISTINCT person_id FROM {t}")}
        n = p.execute("SELECT COUNT(*) FROM metric_day").fetchone()[0]
        expect = q("SELECT COUNT(*) FROM metric_day WHERE person_id=?", list(ids)[0] if len(ids) == 1 else "")[0][0]
        check(len(ids) == 1 and n == expect, f"{f.name}: holds one person, with the same rows as the full dataset",
              f"people in file: {sorted(ids)}, rows {n} vs {expect}")
        keyish = [r[0] for r in p.execute("SELECT name FROM sqlite_master WHERE name LIKE 'truth_%'")]
        check(not keyish, f"{f.name}: no answer-key table", f"found {keyish}")
        total[list(ids)[0] if len(ids) == 1 else f.name] = n
        p.close()
    if total:
        check(sum(total.values()) == q("SELECT COUNT(*) FROM metric_day")[0][0],
              "the person files together hold every row of the dataset", f"{sum(total.values())} rows")

    width = max(len(t) for _, t, _ in results)
    for ok, title, detail in results:
        print(("OK  " if ok else "FAIL"), f"{title:<{width}}  {detail}")
    bad = sum(not ok for ok, *_ in results)
    print(f"\n{len(results) - bad} of {len(results)} checks pass")
    return 1 if bad else 0


if __name__ == "__main__":
    sys.exit(main())
