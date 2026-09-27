-- VitalContext synthetic dataset — Supabase schema (run FIRST).
-- Creates three read-only reference tables in the public schema, prefixed `dataset_`
-- so they never collide with the app's experiment_sessions / query_runs tables.
-- Only the seven measures mapped to the app's HealthMetric enum are read at query time,
-- but all 16 measures load fine; the app filters by variable_id.
--
-- The answer key (vitalcontext_truth_v1_1.sql) is NEVER loaded into Supabase.

begin;

-- 8 people. Feeds the Setup person picker.
create table if not exists public.dataset_person (
  person_id              text primary key,
  label                  text not null,
  age_band               text not null,
  time_zone              text not null,
  devices_owned          text not null,
  devices_recorded       text not null,
  designed_pattern       text not null,
  wear_pattern           text not null,
  anchor_context_profile text not null,
  iphone_sleep_schedule  integer not null,
  record_start           date not null,
  record_days            integer not null
);

-- 16 measures. Reference only; the metric -> variable_id map also lives in Swift.
create table if not exists public.dataset_variable (
  variable_id         text primary key,
  display_name        text not null,
  hk_identifier       text not null,
  canonical_unit      text not null,
  aggregation_class   text not null,
  default_aggregator  text not null,
  domain              text not null,
  registry_metric_id  text not null,
  swift_health_metric text
);

-- The main table: one row per person, measure and day. value NULL = not recorded (a
-- coverage gap), never zero. Every day has a row even when value is NULL.
create table if not exists public.dataset_metric_day (
  person_id       text not null references public.dataset_person(person_id),
  variable_id     text not null references public.dataset_variable(variable_id),
  local_date      date not null,
  value           real,
  sample_count    integer,
  hours_with_data integer,
  source_names    jsonb,
  priority_source text,
  primary key (person_id, variable_id, local_date)
);

-- The query path filters person_id + variable_id and ranges over local_date. The primary
-- key already covers this, but an explicit index documents the access pattern.
create index if not exists dataset_metric_day_lookup
  on public.dataset_metric_day (person_id, variable_id, local_date);

-- Read-only reference data: enable RLS and allow authenticated clients to read, nothing else.
alter table public.dataset_person     enable row level security;
alter table public.dataset_variable   enable row level security;
alter table public.dataset_metric_day enable row level security;

drop policy if exists dataset_person_read     on public.dataset_person;
drop policy if exists dataset_variable_read   on public.dataset_variable;
drop policy if exists dataset_metric_day_read on public.dataset_metric_day;

create policy dataset_person_read     on public.dataset_person     for select to authenticated using (true);
create policy dataset_variable_read   on public.dataset_variable   for select to authenticated using (true);
create policy dataset_metric_day_read on public.dataset_metric_day for select to authenticated using (true);

commit;
