-- Benchmark runs: makes a scored benchmark run reproducible and analysable.
--
-- Four groups, all additive. No column is dropped, no existing column changes type, and every
-- statement is idempotent, so re-running this is safe.
--
--   1. benchmark_questions gains a stable external key, so loading the YAML twice upserts
--      instead of silently duplicating every case.
--   2. query_runs records WHICH person and WHICH arm produced it. Today a row says
--      data_source = 'synthetic' and nothing more, so results cannot be grouped or reproduced
--      by person, and that is unrecoverable after the fact.
--   3. query_runs records the per-section token costs, which is what answers the secondary
--      research question: which components justify their token cost?
--   4. scoring keeps partial credit. is_correct is boolean, but the benchmark awards 0, 1 or 2
--      and reserves 1 for "correct value but omits coverage" — the signal that separates a
--      near miss from a wrong answer.

-- ---------------------------------------------------------------------------
-- 1. Benchmark cases: a stable key so the loader is idempotent
-- ---------------------------------------------------------------------------

alter table public.benchmark_questions add column if not exists case_id text;
alter table public.benchmark_questions add column if not exists set_id text;
alter table public.benchmark_questions add column if not exists split text;               -- calibration | held_out_test
alter table public.benchmark_questions add column if not exists benchmark_version text;
alter table public.benchmark_questions add column if not exists dataset_version text;
alter table public.benchmark_questions add column if not exists person_id text;
alter table public.benchmark_questions add column if not exists metrics text[];
alter table public.benchmark_questions add column if not exists max_score integer;
alter table public.benchmark_questions add column if not exists critical boolean not null default false;

-- The upsert target. Without it there is nothing to conflict on, and re-running the loader
-- inserts a second copy of all 24 cases.
create unique index if not exists benchmark_questions_case_idx
  on public.benchmark_questions (benchmark_version, case_id);

-- ---------------------------------------------------------------------------
-- 2. Which person, which arm
-- ---------------------------------------------------------------------------

alter table public.query_runs add column if not exists person_id text references public.dataset_person(person_id);
alter table public.query_runs add column if not exists representation text;   -- daily | semantic | full
alter table public.query_runs add column if not exists degraded boolean not null default false;
alter table public.query_runs add column if not exists ablation text[];
alter table public.query_runs add column if not exists rendering text;        -- prose | fields | json
alter table public.query_runs add column if not exists config_hash text;
alter table public.query_runs add column if not exists intent text;

-- The ablation matrix is read by (config_hash, benchmark_id), so index it.
create index if not exists query_runs_config_idx on public.query_runs (config_hash, benchmark_id);
create index if not exists query_runs_person_idx on public.query_runs (person_id, created_at desc);

-- ---------------------------------------------------------------------------
-- 3. The fact pack, priced per section
-- ---------------------------------------------------------------------------

-- The whole pack: sections with their content, values, dates and token counts.
alter table public.query_runs add column if not exists fact_pack jsonb;
-- A flat mirror of just the costs, e.g. {"primary":30,"baseline":25,"coverage":8}, so the
-- token-cost analysis is one query and does not have to walk the pack.
alter table public.query_runs add column if not exists section_tokens jsonb;
alter table public.query_runs add column if not exists section_status jsonb;

-- Grounding: of the numbers the model stated, how many trace to a value the pack emitted.
alter table public.query_runs add column if not exists grounding_rate double precision;
alter table public.query_runs add column if not exists ungrounded jsonb;

-- Which instruction text produced this run. The contract versions the narrator instructions
-- per arm, so the hash is what proves a run used the approved text.
alter table public.query_runs add column if not exists instructions_sha256 text;
alter table public.query_runs add column if not exists instructions_version text;

-- The A5 control: the deterministic answer built from the same pack with no model, so the
-- model's contribution over plain assembly is measurable on the same row.
alter table public.query_runs add column if not exists template_answer text;

-- ---------------------------------------------------------------------------
-- 4. Scoring with partial credit
-- ---------------------------------------------------------------------------

alter table public.query_runs add column if not exists score integer;
alter table public.query_runs add column if not exists score_rationale text;
alter table public.query_runs add column if not exists scored_by text;        -- human | llm-judge | model id
alter table public.query_runs add column if not exists scored_at timestamptz;

do $$
begin
  if not exists (
    select 1 from pg_constraint where conname = 'query_runs_score_range'
  ) then
    alter table public.query_runs
      add constraint query_runs_score_range check (score is null or (score >= 0 and score <= 2));
  end if;
end $$;

-- ---------------------------------------------------------------------------
-- 5. A view for the ablation matrix
-- ---------------------------------------------------------------------------

-- security_invoker so RLS still applies: a caller sees only their own rows, plus any shared
-- ones, exactly as they would querying query_runs directly.
create or replace view public.benchmark_summary
with (security_invoker = on) as
select
  q.benchmark_version,
  q.set_id,
  q.case_id,
  q.critical,
  r.person_id,
  r.condition,
  r.context_strategy,
  r.representation,
  r.degraded,
  r.rendering,
  r.config_hash,
  r.model_identifier,
  r.score,
  q.max_score,
  r.grounding_rate,
  r.estimated_tokens,
  r.section_tokens,
  r.total_ms,
  r.created_at
from public.query_runs r
join public.benchmark_questions q on q.id = r.benchmark_id;

comment on view public.benchmark_summary is
  'One row per scored benchmark run, joined to its case. Group by config_hash for the ablation matrix.';
