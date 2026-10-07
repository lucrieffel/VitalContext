-- Inspector variables → queryable columns. (feature/inspector-vars-supabase)
--
-- Flattens every scalar the app's InspectorView displays out of the query_plan / health_result /
-- comparison_result / structured_answer jsonb blobs into first-class columns, so benchmark SQL can
-- filter, group and aggregate on them directly. The jsonb blobs are kept for full-fidelity
-- reproducibility. Also adds the dataset person and a per-stage token breakdown.
--
-- Run in the Supabase SQL editor. All columns are nullable (or defaulted), so existing rows and
-- in-flight outbox rows keep decoding. IF NOT EXISTS makes this safe to re-run.

-- query_runs -----------------------------------------------------------------------------------

-- Person + per-stage token estimates (chars÷4; Foundation Models exposes no true token count).
alter table public.query_runs add column if not exists person_id         text;
alter table public.query_runs add column if not exists prompt_tokens      integer;
alter table public.query_runs add column if not exists completion_tokens  integer;
alter table public.query_runs add column if not exists total_tokens       integer;

-- Plan scalars (null in the baseline arm and on abstain/failure).
alter table public.query_runs add column if not exists operation          text;
alter table public.query_runs add column if not exists metric             text;
alter table public.query_runs add column if not exists aggregation        text;
alter table public.query_runs add column if not exists confidence         double precision;
alter table public.query_runs add column if not exists primary_label      text;
alter table public.query_runs add column if not exists primary_start      timestamptz;
alter table public.query_runs add column if not exists primary_end        timestamptz;
alter table public.query_runs add column if not exists comparison_label   text;
alter table public.query_runs add column if not exists comparison_start   timestamptz;
alter table public.query_runs add column if not exists comparison_end     timestamptz;

-- Primary result scalars.
alter table public.query_runs add column if not exists result_summary     double precision;
alter table public.query_runs add column if not exists result_unit        text;
alter table public.query_runs add column if not exists coverage_observed  integer;
alter table public.query_runs add column if not exists coverage_expected  integer;
alter table public.query_runs add column if not exists coverage_missing   integer;
alter table public.query_runs add column if not exists source_names       text[];
alter table public.query_runs add column if not exists rules_fired        text[];

-- Comparison result scalars.
alter table public.query_runs add column if not exists comparison_summary            double precision;
alter table public.query_runs add column if not exists comparison_coverage_observed  integer;
alter table public.query_runs add column if not exists comparison_coverage_expected  integer;

-- Structured output scalars.
alter table public.query_runs add column if not exists answer_value       double precision;
alter table public.query_runs add column if not exists answer_direction   text;

-- experiment_sessions --------------------------------------------------------------------------

alter table public.experiment_sessions add column if not exists person_id text;

-- Helpful indexes for the common benchmark cuts (person × condition × metric).
create index if not exists query_runs_person_id_idx  on public.query_runs (person_id);
create index if not exists query_runs_metric_idx     on public.query_runs (metric);
create index if not exists query_runs_condition_idx  on public.query_runs (condition);
