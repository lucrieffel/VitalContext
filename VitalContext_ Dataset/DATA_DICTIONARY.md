# VitalContext synthetic dataset — data dictionary

Synthetic Apple Watch health data for eight made-up people. It holds daily figures, sleep sessions and workout records derived from HealthKit-style readings, in the shape the VitalContext semantic layer uses — not the raw sample stream Apple Health stores underneath. No real person's data is in it.

The data files themselves are not in this repository. This folder holds this dictionary, the checker (`validate_dataset.py`) and, under `supabase/`, the schema and scripts that load the dataset into a Supabase database. The table below describes the dataset as the team distributed it, as a zip archive.

## What is in the zip

| File | Contents |
|---|---|
| `vitalcontext_synthetic_v1_1.sql` | The dataset: everything the watch recorded, for all eight people |
| `persons/vitalcontext_VC-00n.sql` | The same data split into one file per person, for a reader that should only ever see one person |
| `vitalcontext_truth_v1_1.sql` | The answer key: what really happened. For grading only. Never give it to the app or the model |
| `validate_dataset.py` | Checks the files: structure, keys, date grids, value ranges, sleep and workout reconciliation, and that each person file holds one person |

## How to load it

Each file is plain text: `CREATE TABLE` statements followed by one `INSERT` per row. You can read it in any editor or load it into a database. To build a SQLite database for inspection:

```sh
sqlite3 vitalcontext.db < vitalcontext_synthetic_v1_1.sql
```

The app and the evaluation console do not read SQLite. They read three of the tables (`person`, `variable` and `metric_day`) from a Supabase database, where they are named `dataset_person`, `dataset_variable` and `dataset_metric_day`. To load them, run `supabase/0001_dataset_schema.sql` on the database, then `supabase/export_csv.py` and `supabase/upload_to_supabase.py`. The upload needs the database's service-role key in a `.env` file, which must never be committed; `supabase/.env.example` shows the two settings. The answer key is never loaded into the database.

Table names are unquoted and the column types are plain (`TEXT`, `REAL`, `INTEGER`), so other engines load the files with little or no change. The line to watch is `BEGIN TRANSACTION;` at the top, which some engines spell differently.

To check a copy is intact, run `python3 validate_dataset.py` in this folder. It loads the files and runs 57 checks.

## Key facts

| | |
|---|---|
| People | 8, `VC-001` to `VC-008` |
| Dates | 2025-08-17 to 2026-09-20 (400 days). VC-006 starts on 2026-08-31 (21 days) |
| "Today" for every question | 2026-09-20, a Sunday |
| Time zone | America/Los_Angeles |
| Source | Apple Watch only |
| Measures | 16, covering sleep, activity and heart |

## Read this first

- `person_id` links every table.
- Dates are local calendar dates, `YYYY-MM-DD`. Weeks start on Monday.
- Sleep is stored on the date the person woke up.
- Blank (NULL) means nothing was recorded. Never treat it as zero.
- Zero is a real value. `workout_duration = 0` means the watch was worn and no workout was recorded.
- Bedtime is minutes from midnight of the wake date: −90 is 22:30 the night before, 480 is 08:00.
- Nothing is filtered. An unusual reading is real data.
- A person has no rows at all before their `record_start`.
- These are daily figures. There are no timestamped readings, so the data answers questions about a day or a period, not about a single moment.

## Tables

### `metric_day` — one value per person, measure and day (45,136 rows)

The main table. Start here.

| Column | Meaning |
|---|---|
| `person_id` | Who |
| `variable_id` | Which measure (see "The 16 measures") |
| `local_date` | Which day |
| `value` | The day's value, in the measure's unit. NULL if not recorded |
| `sample_count` | How many readings the value came from, where that applies |
| `hours_with_data` | Hours of the day with at least one reading (heart rate, steps, distance) |
| `source_names` | Who recorded it, as a list: `["Apple Watch"]` |
| `priority_source` | The source used: `Apple Watch` |

### `person` — one row per person (8 rows)

| Column | Meaning |
|---|---|
| `person_id` | The key, `VC-001` to `VC-008` |
| `label` | Short name for the person's pattern |
| `age_band` | Age range, such as `30-39` |
| `time_zone` | `America/Los_Angeles` |
| `devices_owned` | Everything the person uses. Some of it does not write in this dataset |
| `devices_recorded` | What actually wrote the data here: `Apple Watch` |
| `designed_pattern` | What the person was built to test |
| `wear_pattern` | How much the watch is worn: `continuous`, `casual` or `irregular` |
| `anchor_context_profile` | The app context most of their questions use: `sleep`, `activity`, `cardiovascular`, `relationship`, `dataQuality` or `general` |
| `iphone_sleep_schedule` | Not used in this dataset |
| `record_start` | First day with any data |
| `record_days` | Number of days of data |

### `variable` — the list of measures (16 rows)

| Column | Meaning |
|---|---|
| `variable_id` | The measure's id |
| `display_name` | Name shown to a person, such as "Time Asleep" |
| `hk_identifier` | The Apple HealthKit type it comes from |
| `canonical_unit` | The unit values are stored in |
| `aggregation_class` | `cumulative` (can be added across days), `discrete` (average only) or `instantaneous` (latest value) |
| `default_aggregator` | How to combine days when not specified: `sum`, `mean` or `last` |
| `domain` | `sleep`, `activity` or `cardiovascular` |
| `registry_metric_id` | Same id as in the team's metric registry |
| `swift_health_metric` | Matching case in the app's `HealthMetric` enum, where one exists |

### `sleep_session` — one row per night of recorded sleep (2,559 rows)

| Column | Meaning |
|---|---|
| `person_id`, `wake_date` | Who, and the date they woke up |
| `source_name`, `source_type`, `device_id` | Who recorded it |
| `first_asleep_utc`, `last_asleep_utc` | When sleep started and ended (UTC) |
| `asleep_min` | Minutes asleep |
| `deep_min`, `rem_min`, `core_min` | Minutes in each sleep stage |
| `awake_min` | Minutes awake during the night |
| `staged` | 1 if the session has a stage breakdown. 0 on three nights the watch recorded sleep without stages |
| `main_candidate` | 1 if the session starts inside the main-sleep window (18:00 the evening before to 12:00 on the wake date). Three nights have two |
| `is_selected` | 1 for the session the day's values come from. When two sessions compete, the longer one wins |
| `unspecified_min` | Minutes asleep with no stage. Used on the unstaged nights |
| `inbed_min`, `is_nap`, `user_entered` | Not used in this dataset (empty or 0) |

### `workout` — one row per recorded workout (1,410 rows)

| Column | Meaning |
|---|---|
| `workout_record_id` | Unique id |
| `person_id`, `local_date` | Who, and the date it started |
| `start_local`, `end_local` | Start and end, local time |
| `start_utc`, `end_utc`, `utc_offset` | Start and end in UTC, and the offset (`-07:00` or `-08:00`) |
| `activity_type` | `running`, `walking`, `hiking`, `cycling`, `high_intensity_interval_training` or `functional_strength_training` |
| `indoor` | 1 indoors, 0 outdoors |
| `duration_min` | Length in minutes |
| `source_name`, `source_type`, `device_id` | Who recorded it |
| `duplicate_group`, `is_selected` | Not used in this dataset (every workout is its own group and counted) |

### `day_status` — one row per person and day (2,821 rows)

| Column | Meaning |
|---|---|
| `person_id`, `local_date` | Who and which day |
| `weekday_type` | `weekday` or `weekend` |
| `day_hours` | 24, or 23 and 25 on the daylight-saving days (2026-03-08, 2025-11-02) |

### Other tables

- `metric_day_source` — the daily values broken out by who recorded them. Only the Apple Watch records here, so it matches `metric_day`. `device_id` is `watch-1`, or `watch-2` for VC-005 after it replaced its watch in March 2026.
- `dataset_meta` — build settings as key and value pairs: dates, time zone, seed.

## The 16 measures

| `variable_id` | Unit | What the day's value is | Blank when |
|---|---|---|---|
| `sleep_duration` | min | Time asleep that night | No sleep recorded |
| `sleep_efficiency` | % | Time asleep ÷ time from falling asleep to final waking | No sleep recorded |
| `deep_sleep_minutes` | min | Deep sleep | No sleep recorded |
| `rem_sleep_minutes` | min | REM sleep | No sleep recorded |
| `sleep_onset_time` | min from midnight | Bedtime | No sleep recorded |
| `sleep_consistency` | min | How much bedtime varied over the last 28 nights (standard deviation) | Fewer than 2 nights recorded |
| `steps` | count | Steps | Watch not worn |
| `walking_distance` | m | Distance walked and run | Watch not worn |
| `exercise_minutes` | min | Minutes of brisk activity | Watch worn under 1 waking hour |
| `active_energy` | kcal | Calories burned through activity | Watch worn under 1 waking hour |
| `workout_duration` | min | Minutes of recorded workouts, 0 if none | Watch worn under 1 waking hour |
| `heart_rate` | bpm | Average heart rate over the day | No readings |
| `resting_heart_rate` | bpm | Resting heart rate | Watch worn under 6 hours, or Low Power Mode on |
| `hrv_sdnn` | ms | Heart rate variability | No readings |
| `respiratory_rate` | breaths/min | Breathing rate during sleep | No sleep recorded |
| `vo2_max` | mL/(kg·min) | Cardio fitness estimate | Most days: only recorded after an outdoor walk, run or hike of 20+ minutes |

Heart rate (bpm) and breathing rate are both stored in the unit `count/min`. Sleep efficiency ignores the time it takes to fall asleep, so it runs high (87 to 98%); whether to divide by this span or by time in bed was left open, which is why `inbed_min` is carried but unused. Sleep consistency measures timing only; a large number says nothing about how long or how well someone slept.

## The eight people

| Person | Pattern | Wear | Days | What stands out |
|---|---|---|---|---|
| VC-001 | Stable active routine | continuous | 400 | Sleeps longer in weeks with more exercise (see the note under this table) |
| VC-002 | Training build | casual | 400 | Activity rises all year; often charges the watch overnight; five hikes with no workout started |
| VC-003 | Temporary recovery disruption | continuous | 400 | Late July to mid-August: shorter sleep, higher resting heart rate, lower HRV |
| VC-004 | Weekend schedule shift | continuous | 400 | Goes to bed about two hours later on weekends; some lie-ins past noon |
| VC-005 | Intermittent device wear | irregular | 400 | Many gaps, including 95 days with nothing recorded; new watch in March |
| VC-006 | New watch owner | continuous | 21 | Only three weeks of data, so there is no long-term baseline |
| VC-007 | Endurance training routine | continuous | 400 | Resting heart rate near 49 and 13,000 steps a day are normal for this person; one recovery week in late August |
| VC-008 | Rotating shift work | continuous | 400 | Alternates day and night shift weeks: bedtime swings about nine hours, sleep length stays near 7 hours |

**VC-001's exercise and sleep link.** How big it looks depends on the window and the grouping, so quote both. Over the last 26 weeks, comparing the third of weeks with the most exercise against the third with the least, the gap is 22.9 minutes a night; quartiles over the same weeks give 23.9. Over the whole 57-week record, quartiles give 11.3. The effect built into the data is about 17 minutes a night, and all of these are noisy estimates of it. The benchmark case fixes the window at the last 182 days and uses thirds.

## Answer key (`vitalcontext_truth_v1_1.sql`)

### `truth_day` — what really happened, one row per person and day

| Column | Meaning |
|---|---|
| `steps_true`, `sleep_asleep_true_min`, `workout_true_min` | Actual steps, sleep and workout minutes, including anything the watch missed |
| `rhr_true`, `hrv_true`, `resp_true`, `vo2_true` | The person's true resting heart rate, HRV, breathing rate and cardio fitness |
| `watch_worn_hours`, `watch_worn_awake_hours` | Hours the watch was worn, in total and while awake |
| `low_power_mode` | 1 if Low Power Mode was on |
| `phone_left_home`, `weekly_load` | Used by the generator only |

### `truth_condition` — every data problem and life event, with dates

| Column | Meaning |
|---|---|
| `person_id`, `first_date`, `last_date` | Who and when |
| `condition_id` | Which condition (table below) |
| `origin` | `planted` (on purpose), `habit` (the person's routine) or `derived` (found in the data) |
| `detail` | Short description |

| Id | Condition | Id | Condition |
|---|---|---|---|
| DC01 | Watch not worn all day | DC13 | Several days of raised resting heart rate |
| DC02 | Watch off overnight | DC14 | Daylight-saving change |
| DC03 | Watch worn only at night | DC19 | Workout happened, watch was off |
| DC04 | Daily charging break | DC20 | Workout happened, never started on the watch |
| DC09 | Nap (not recorded) | DC21 | Short record (VC-006) |
| DC10 | Slept past noon | DC22 | Night-shift week (VC-008) |
| DC11 | Low Power Mode | BLOCK | VC-003's disruption period |
| DC12 | Switched to a new watch | TAPER | VC-007's recovery week |
| DC08 | Night recorded without stages | DC23 | Two sleep sessions in one night's window |

## Example queries

Average sleep last week for VC-004, and how many nights it covers:

```sql
SELECT ROUND(AVG(value), 1) AS mean_minutes,   -- AVG skips blank nights
       COUNT(value)         AS nights_recorded,
       COUNT(*)             AS nights_in_week
FROM metric_day
WHERE person_id = 'VC-004' AND variable_id = 'sleep_duration'
  AND local_date BETWEEN '2026-09-07' AND '2026-09-13';
-- 474.2 | 6 | 7
```

Days in August when VC-005's watch recorded nothing at all:

```sql
SELECT local_date
FROM metric_day
WHERE person_id = 'VC-005'
  AND local_date BETWEEN '2026-08-01' AND '2026-08-31'
  AND variable_id IN ('steps', 'heart_rate', 'sleep_duration')
GROUP BY local_date
HAVING COUNT(value) = 0;   -- all three blank
-- 12 days
```
