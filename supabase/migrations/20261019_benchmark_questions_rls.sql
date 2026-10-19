-- Restore read access to benchmark_questions.
--
-- 20260929_benchmark_eval.sql begins with
--
--     drop table if exists public.benchmark_questions cascade;
--
-- and recreates the table. Row-level security policies belong to a table, so the policy from
-- 0002_policies.sql ("benchmark questions are readable by all authenticated users") went with
-- it and was never recreated. RLS is enabled on the new table with NO policies, which denies
-- every read.
--
-- It denies them SILENTLY: PostgREST returns an empty array rather than an error, so the
-- symptom is "0 cases loaded" and an empty v_benchmark_results, not a permissions message.
-- The SQL editor runs as the service role and bypasses RLS, so the 24 rows look present from
-- there and absent from everywhere else.
--
-- This affects the app as much as the terminal runner: v_benchmark_results is a
-- security_invoker view over this table, so it returns nothing to any client either.
--
-- Read-only for authenticated users, matching how dataset_person, dataset_variable and
-- dataset_metric_day are set up in 0001_dataset_schema.sql.
--
-- NOTE: the question text and the EXPECTED ANSWER are both readable by any authenticated
-- user. That is fine for people and for a scorer, but it puts the answer key one query away
-- from the app. Nothing on the answering path may read expected_answer: the terminal runner
-- fetches cases through a route that selects every column except that one.

alter table public.benchmark_questions enable row level security;

drop policy if exists benchmark_questions_read on public.benchmark_questions;
create policy benchmark_questions_read
  on public.benchmark_questions
  for select to authenticated
  using (true);

-- Writes stay with the service role: the seed in 20260929_benchmark_eval.sql is the only
-- thing that should change this table, and no client needs to.
