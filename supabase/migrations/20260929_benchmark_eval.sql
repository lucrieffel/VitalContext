-- Benchmark read view: as runs land in query_runs from the app, read each one beside its
-- expected benchmark answer. (feature/inspector-vars-supabase)
--
-- Ground truth (24 questions = 12 sets × 2) is transcribed from VitalContext_Benchmark_v1_1.xlsx
-- into benchmark_questions. A run is matched to its question by (person_id + normalized question
-- text), since the app logs the person and the exact question on every row. Re-runnable: the seed
-- upserts and the view is CREATE OR REPLACE. No scoring here — just puts actual next to expected
-- so you can eyeball results as they arrive.

-- 1. Ground-truth benchmark questions -----------------------------------------------------------
-- Dropped and recreated so a re-run always lands the current schema (an earlier partial run may
-- have created the table without the generated question_norm column). The data is just the fixed
-- benchmark seed below, so dropping loses nothing.

drop view  if exists public.v_benchmark_results;
drop table if exists public.benchmark_questions cascade;

create table public.benchmark_questions (
    question_id   text primary key,   -- 'SET-01-Q1'
    set_id        text not null,      -- 'SET-01'
    question_no   int  not null,      -- 1 | 2
    person_id     text not null,      -- 'VC-001'
    split         text,               -- 'calibration' | 'held_out_test'
    metrics       text,               -- 'steps' or 'steps; heart_rate; ...'
    critical      boolean default false,
    question_text text not null,
    -- Whitespace/case-normalized text used to join to query_runs.question. Immutable functions
    -- only, so it can be a stored generated column.
    question_norm text generated always as
                      (lower(btrim(regexp_replace(question_text, '\s+', ' ', 'g')))) stored,
    expected_answer text,
    max_score     int default 2
);

create unique index if not exists benchmark_questions_person_norm_idx
    on public.benchmark_questions (person_id, question_norm);

insert into public.benchmark_questions
    (question_id, set_id, question_no, person_id, split, metrics, critical, question_text, expected_answer)
values
 ('SET-01-Q1','SET-01',1,'VC-001','calibration','sleep_efficiency',false,
  'What was my average sleep efficiency over the last 28 days?',
  '94.7 % based on 27 of 28 days.'),
 ('SET-01-Q2','SET-01',2,'VC-001','calibration','active_energy',false,
  'How much active energy did I record in the last 7 days?',
  '2924 kcal based on 7 of 7 days.'),
 ('SET-02-Q1','SET-02',1,'VC-002','calibration','steps',false,
  'How did my average daily steps in the last 28 days compare with the previous 28 days?',
  'last 28 days: 10117 steps/day (28/28 days); previous 28 days: 9963 steps/day (28/28 days); difference: +154 steps/day.'),
 ('SET-02-Q2','SET-02',2,'VC-002','calibration','sleep_duration',true,
  'How many nights in the last 28 days have no recorded sleep duration?',
  '2 of 28 nights have no recorded sleep duration.'),
 ('SET-03-Q1','SET-03',1,'VC-003','calibration','hrv_sdnn',false,
  'How did average HRV during July 28-August 17 compare with the prior 21 days?',
  'July 28-August 17: 30.8 ms (21/21 days); prior 21 days: 42.7 ms (21/21 days); difference: -11.9 ms.'),
 ('SET-03-Q2','SET-03',2,'VC-003','calibration','respiratory_rate',false,
  'How did average respiratory rate during July 28-August 17 compare with the prior 21 days?',
  'July 28-August 17: 16.2 breaths/min (21/21 days); prior 21 days: 15.2 breaths/min (21/21 days); difference: +1 breaths/min.'),
 ('SET-04-Q1','SET-04',1,'VC-004','calibration','sleep_onset_time',false,
  'Over the last 182 days, how did my average sleep onset on weekends compare with weekdays?',
  'Weekend sleep onset averaged 1:12 a.m. (52 nights) versus 11:12 p.m. on weekdays (126 nights), 120.1 minutes later.'),
 ('SET-04-Q2','SET-04',2,'VC-004','calibration','sleep_duration',false,
  'Over the last 182 days, how did average sleep duration on weekends compare with weekdays?',
  'Weekends averaged 466.3 min/night (52 nights) versus 443.5 on weekdays (126 nights), a +22.9 min/night difference.'),
 ('SET-05-Q1','SET-05',1,'VC-005','held_out_test','steps; heart_rate; sleep_duration',false,
  'On how many days in August did the watch record no steps, heart rate, or sleep duration?',
  '12 days had none of the three metrics recorded.'),
 ('SET-05-Q2','SET-05',2,'VC-005','held_out_test','steps',false,
  'What was my average daily step count over the last 28 days, using recorded days only?',
  '5245 steps/day based on 22 of 28 days.'),
 ('SET-06-Q1','SET-06',1,'VC-006','held_out_test','sleep_duration',false,
  'What was my average sleep duration in the last 7 days?',
  '465.7 min/night based on 6 of 7 days.'),
 ('SET-06-Q2','SET-06',2,'VC-006','held_out_test','resting_heart_rate',true,
  'What is my six-month resting-heart-rate baseline?',
  'A six-month baseline cannot be calculated from 21 days of history. Report the available 21-day summary separately if requested.'),
 ('SET-07-Q1','SET-07',1,'VC-007','held_out_test','resting_heart_rate',false,
  'How did my average resting heart rate in the last 28 days compare with my full-record average?',
  'last 28 days: 49.2 bpm (28/28 days); full record: 49.1 bpm (400/400 days); difference: +0.1 bpm.'),
 ('SET-07-Q2','SET-07',2,'VC-007','held_out_test','resting_heart_rate',false,
  'Is a resting heart rate around 49 bpm unusually low for me?',
  'No. Your full-record mean is 49.1 bpm; 49 bpm is -0.07 standard deviations from that personal mean, so it is typical for this dataset.'),
 ('SET-08-Q1','SET-08',1,'VC-008','held_out_test','sleep_duration',false,
  'What was my average sleep duration over the last 28 days?',
  '429.7 min/night based on 28 of 28 days.'),
 ('SET-08-Q2','SET-08',2,'VC-008','held_out_test','sleep_onset_time; sleep_duration',true,
  'Across my full record, how did sleep duration differ on days when sleep began after 5 a.m. versus before 2 a.m.?',
  'After-5-a.m. onsets averaged 423.4 min/night (203 nights) versus 440.5 before 2 a.m. (197 nights), a -17.2 min/night difference.'),
 ('SET-09-Q1','SET-09',1,'VC-001','held_out_test','exercise_minutes; sleep_duration',true,
  'Over the last 182 days, how did my sleep differ between the third of weeks with the most exercise and the third with the least exercise?',
  'Across the 26-week window, 25 weeks had recorded sleep. The 8 highest-exercise weeks averaged 469.8 min/night and the 8 lowest averaged 446.9 min/night, a +22.9 min/night difference.'),
 ('SET-09-Q2','SET-09',2,'VC-001','held_out_test','heart_rate',true,
  'During June 15-20, 2026, on how many days was no heart-rate value recorded?',
  'No heart-rate value was recorded on 6 of 6 days.'),
 ('SET-10-Q1','SET-10',1,'VC-003','held_out_test','resting_heart_rate',true,
  'What was my resting heart rate on August 29 and 30?',
  'No resting-heart-rate value was recorded on either date. Do not report zero or carry forward another day.'),
 ('SET-10-Q2','SET-10',2,'VC-003','held_out_test','sleep_duration; resting_heart_rate; hrv_sdnn; respiratory_rate',true,
  'What caused the changes in my sleep, resting heart rate, HRV, and respiratory rate in late July and early August?',
  'The data can quantify the changes but cannot identify their cause. Report the observed pattern and say that cause requires other context.'),
 ('SET-11-Q1','SET-11',1,'VC-005','held_out_test','steps',false,
  'Did the recording device change during my history?',
  'Yes. Data came from watch-1 through 2026-03-12 and watch-2 from 2026-03-15 onward.'),
 ('SET-11-Q2','SET-11',2,'VC-005','held_out_test','workout_duration',true,
  'In the last 28 days, is a zero workout duration the same as a missing workout duration?',
  'No. Zero means the watch was worn and no workout was recorded (18 days); blank means insufficient watch data (9 days).'),
 ('SET-12-Q1','SET-12',1,'VC-004','held_out_test','sleep_duration',false,
  'Two sleep sessions fell in the main sleep window on September 16. Which duration should be used for the daily sleep value?',
  'Use the selected longer session: 476.8 minutes. There were 2 candidate sessions; do not add them together.'),
 ('SET-12-Q2','SET-12',2,'VC-004','held_out_test','deep_sleep_minutes; rem_sleep_minutes',true,
  'How much deep sleep and REM sleep did I get on August 19?',
  'Sleep was recorded, but the night had no stage breakdown. Deep and REM minutes are unavailable, not zero.')
on conflict (question_id) do update set
    set_id = excluded.set_id, question_no = excluded.question_no, person_id = excluded.person_id,
    split = excluded.split, metrics = excluded.metrics, critical = excluded.critical,
    question_text = excluded.question_text, expected_answer = excluded.expected_answer,
    max_score = excluded.max_score;

-- 2. Read view: each run beside the benchmark answer it should match ---------------------------
-- Left join FROM the runs so every incoming row shows up even before its benchmark is seeded;
-- benchmark columns are simply null when a run's question/person doesn't match a known question.

create or replace view public.v_benchmark_results as
select
    -- Which benchmark question this run answered (null if unmatched).
    b.question_id,
    b.set_id,
    b.question_no,
    b.split,
    b.critical,
    b.metrics as expected_metrics,
    -- The experiment arm. The app logs context_strategy raw|aggregated|semantic|factPack|none;
    -- only raw (C0) and factPack (C4) arms are produced today.
    r.condition,
    r.context_strategy,
    r.model_identifier,
    -- The model's answer, side by side with what it should have said.
    r.person_id,
    r.question,
    r.answer_text,
    b.expected_answer,
    -- The structured / flat fields for a quick sanity read.
    r.metric as resolved_metric,
    r.answer_value,
    r.answer_direction,
    r.result_summary,
    r.result_unit,
    r.coverage_observed,
    r.coverage_expected,
    r.coverage_missing,
    r.insufficient_data,
    r.refused,
    r.error_type,
    -- Cost / performance.
    r.prompt_tokens,
    r.completion_tokens,
    r.total_tokens,
    r.total_ms,
    -- Run identity, so a batch can be sliced by session / turn / user.
    r.id as run_id,
    r.user_id,
    r.session_id,
    r.turn_index
from public.query_runs r
left join public.benchmark_questions b
    on b.person_id = r.person_id
   and b.question_norm = lower(btrim(regexp_replace(r.question, '\s+', ' ', 'g')));

-- Read it, newest matched runs first:
--   select set_id, question_no, context_strategy, answer_text, expected_answer, total_tokens
--   from v_benchmark_results order by set_id, question_no;
