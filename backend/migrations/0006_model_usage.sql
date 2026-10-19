-- Model-REPORTED token usage, recorded beside the chars-over-four estimates already present.
--
-- Rewritten 2026-10-19. The first draft of this file was written before
-- supabase/migrations/20260929_inspector_columns.sql landed, and before
-- 20260929_benchmark_eval.sql rebuilt benchmark_questions. It is now additive only: nothing
-- here drops, renames or redefines anything another migration created.
--
-- THE PROBLEM THIS FILE EXISTS TO AVOID
--
-- query_runs already has prompt_tokens, completion_tokens and total_tokens. Those names are
-- exactly what an API returns, but the inspector migration documents them as chars-over-four
-- ESTIMATES produced by our own reference tokenizer. Anyone writing analysis SQL will read
-- them as real usage.
--
-- The contract is explicit: "Use a single reference tokenizer for all counts. Record
-- model-reported counts separately where available. Never mix them in one analysis."
--
-- So the model's own figures go in reported_* columns, and this migration also adds comments
-- to the existing estimate columns saying what they are. The comments change no data.
--
-- All statements are additive and idempotent.

-- The model's own accounting -------------------------------------------------------------------

alter table public.query_runs add column if not exists reported_usage         jsonb;
alter table public.query_runs add column if not exists reported_output_tokens integer;
alter table public.query_runs add column if not exists reported_api_ms        double precision;
-- How many model invocations produced one answer. The baseline arm drives a tool loop and
-- spends several, so per-answer cost is only interpretable alongside this.
alter table public.query_runs add column if not exists model_calls            integer;

comment on column public.query_runs.reported_usage is
  'Model-reported usage as returned by the provider. The input and cache figures include the claude CLI harness prompt and are NOT a measure of context size - a trivial question reported 2 input tokens against 15,553 cache-read. Use estimated_tokens for the pack size.';
comment on column public.query_runs.reported_output_tokens is
  'Tokens the model generated. Unlike the input figures, this describes only the question asked.';
comment on column public.query_runs.reported_api_ms is
  'Provider-reported API duration, summed across the calls behind one answer.';
comment on column public.query_runs.model_calls is
  'Model invocations behind one answer. 1 for the semantic arm; several for the baseline tool loop.';

-- Label the existing estimate columns so they cannot be mistaken for the above ----------------

comment on column public.query_runs.prompt_tokens is
  'ESTIMATE (characters over four), not model-reported. Never mix with reported_* in one analysis.';
comment on column public.query_runs.completion_tokens is
  'ESTIMATE (characters over four), not model-reported. Never mix with reported_* in one analysis.';
comment on column public.query_runs.total_tokens is
  'ESTIMATE (characters over four), not model-reported. Never mix with reported_* in one analysis.';
comment on column public.query_runs.estimated_tokens is
  'Fact pack size from the reference tokenizer (chars/4). The study''s independent variable.';

-- Token cost beside the team's benchmark view --------------------------------------------------
--
-- v_benchmark_results (20260929_benchmark_eval.sql) joins a run to its expected answer. This
-- adds the cost side on the same grain, so an arm can be priced two ways: what we handed the
-- model, and what the model says it spent. Separate view so the team's is untouched.

create or replace view public.v_benchmark_cost
with (security_invoker = on) as
select
  q.question_id,
  q.set_id,
  q.person_id,
  q.critical,
  r.condition,
  r.context_strategy,
  r.config_hash,
  r.model_identifier,
  r.estimated_tokens,          -- the pack: the independent variable
  r.section_tokens,            -- per section, for the token-cost question
  r.reported_output_tokens,    -- what the model generated
  r.model_calls,
  r.reported_api_ms,
  r.grounding_rate,
  r.total_ms,
  r.created_at
from public.query_runs r
join public.benchmark_questions q
  on q.person_id = r.person_id
 and q.question_norm = lower(btrim(regexp_replace(r.question, '\s+', ' ', 'g')));

comment on view public.v_benchmark_cost is
  'Per-run token cost joined to its benchmark question, on the same join as v_benchmark_results. estimated_tokens prices the pack; reported_output_tokens prices the generation.';
