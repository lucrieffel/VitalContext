-- Model-reported token usage, recorded BESIDE the pack's own estimate rather than instead of it.
--
-- query_runs.estimated_tokens already holds the fact pack's size, measured with one reference
-- tokenizer (characters over four). That is the study's independent variable and must not be
-- replaced: the contract says "use a single reference tokenizer for all counts, record
-- model-reported counts separately where available, and never mix them in one analysis."
--
-- IMPORTANT, for anyone querying model_input_tokens: a `claude -p` invocation carries the CLI's
-- own system prompt and tool definitions, so the input and cache figures are mostly harness. A
-- trivial question reported 2 input tokens against 15,553 cache-read and 12,183 cache-creation.
-- Only model_output_tokens and model_api_ms describe the question that was asked. Use
-- estimated_tokens and section_tokens for anything about context size.
--
-- All statements are additive and idempotent.

alter table public.query_runs add column if not exists model_usage jsonb;

-- Scalars for the figures that are clean, so a query need not open the jsonb.
alter table public.query_runs add column if not exists model_output_tokens integer;
alter table public.query_runs add column if not exists model_api_ms double precision;
-- CLI invocations behind one answer. The baseline arm spends several on a single question, so
-- per-answer cost is only interpretable alongside this.
alter table public.query_runs add column if not exists model_calls integer;

comment on column public.query_runs.model_usage is
  'Model-reported usage. input/cache token counts include the claude CLI harness prompt and are NOT a measure of context size; use estimated_tokens for that.';
comment on column public.query_runs.model_output_tokens is
  'Tokens the model generated. Unlike the input figures this describes only the question asked.';
comment on column public.query_runs.estimated_tokens is
  'Fact pack size from the reference tokenizer (chars/4). The independent variable; never mix with model-reported counts.';

-- Surface the token columns on the summary view so the ablation matrix can price an arm two
-- ways: what we handed the model, and what the model says it spent.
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
  r.estimated_tokens,        -- the pack: the independent variable
  r.section_tokens,
  r.model_output_tokens,     -- what the model generated
  r.model_calls,
  r.model_api_ms,
  r.total_ms,
  r.created_at
from public.query_runs r
join public.benchmark_questions q on q.id = r.benchmark_id;

comment on view public.benchmark_summary is
  'One row per scored benchmark run, joined to its case. Group by config_hash for the ablation matrix. estimated_tokens prices the pack; model_output_tokens prices the generation.';
