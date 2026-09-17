-- A view grouping accuracy, mean tokens, mean latency, refusal rate, and abstain rate by
-- condition and context strategy. security_invoker so the querying user's RLS applies.
-- (brief section 10)
create or replace view public.condition_summary
    with (security_invoker = on) as
select
    condition,
    context_strategy,
    count(*)                                          as run_count,
    avg((is_correct)::int)::float                     as accuracy,
    avg(estimated_tokens)::float                      as mean_tokens,
    avg(total_ms)::float                              as mean_latency_ms,
    avg((refused)::int)::float                        as refusal_rate,
    avg((insufficient_data)::int)::float              as abstain_rate
from public.query_runs
group by condition, context_strategy;
