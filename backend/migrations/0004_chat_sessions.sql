-- Chat sessions: a chat is an experiment_sessions row that groups an ordered set of
-- query_runs (one row per question). Adds a human title, a running count, and a per-chat
-- turn index for stable ordering and perfect session→run lineage.

alter table public.experiment_sessions add column if not exists title text;
alter table public.experiment_sessions add column if not exists run_count integer not null default 0;
alter table public.experiment_sessions add column if not exists updated_at timestamptz not null default now();

alter table public.query_runs add column if not exists turn_index integer;

create index if not exists query_runs_session_turn_idx on public.query_runs (session_id, turn_index);
create index if not exists sessions_user_updated_idx on public.experiment_sessions (user_id, updated_at desc);
