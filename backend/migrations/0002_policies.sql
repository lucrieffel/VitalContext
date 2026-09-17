-- Row Level Security on every table. Rows are owner-only by default; a `shared` boolean
-- opts a row into team-wide read. This matters because in-app runs read real health data.
-- Benchmark questions are readable by all authenticated users. (brief section 10)

alter table public.profiles enable row level security;
alter table public.experiment_sessions enable row level security;
alter table public.query_runs enable row level security;
alter table public.benchmark_questions enable row level security;

-- profiles: a user sees and edits only their own profile.
create policy "profiles_select_own" on public.profiles
    for select using (id = auth.uid());
create policy "profiles_upsert_own" on public.profiles
    for insert with check (id = auth.uid());
create policy "profiles_update_own" on public.profiles
    for update using (id = auth.uid()) with check (id = auth.uid());

-- experiment_sessions: owner-only, plus team-wide read when shared.
create policy "sessions_select_own_or_shared" on public.experiment_sessions
    for select using (user_id = auth.uid() or shared = true);
create policy "sessions_insert_own" on public.experiment_sessions
    for insert with check (user_id = auth.uid());
create policy "sessions_update_own" on public.experiment_sessions
    for update using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "sessions_delete_own" on public.experiment_sessions
    for delete using (user_id = auth.uid());

-- query_runs: owner-only, plus team-wide read when shared.
create policy "runs_select_own_or_shared" on public.query_runs
    for select using (user_id = auth.uid() or shared = true);
create policy "runs_insert_own" on public.query_runs
    for insert with check (user_id = auth.uid());
create policy "runs_update_own" on public.query_runs
    for update using (user_id = auth.uid()) with check (user_id = auth.uid());
create policy "runs_delete_own" on public.query_runs
    for delete using (user_id = auth.uid());

-- benchmark_questions: readable by all authenticated users, writable by the creator.
create policy "benchmarks_select_all" on public.benchmark_questions
    for select using (auth.role() = 'authenticated');
create policy "benchmarks_insert_own" on public.benchmark_questions
    for insert with check (created_by = auth.uid());
create policy "benchmarks_update_own" on public.benchmark_questions
    for update using (created_by = auth.uid()) with check (created_by = auth.uid());
create policy "benchmarks_delete_own" on public.benchmark_questions
    for delete using (created_by = auth.uid());
