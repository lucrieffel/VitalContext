-- VitalContext schema. Tenancy is user_id (not the school_id pattern from the reference
-- project). Column names are snake_case and match the app's Codable CodingKeys exactly,
-- since PostgREST silently rejects a mismatched key. (brief section 10)

create extension if not exists "pgcrypto";

-- profiles ------------------------------------------------------------------
create table if not exists public.profiles (
    id           uuid primary key references auth.users (id) on delete cascade,
    display_name text,
    team_role    text,
    created_at   timestamptz not null default now()
);

-- experiment_sessions -------------------------------------------------------
create table if not exists public.experiment_sessions (
    id                     uuid primary key default gen_random_uuid(),
    user_id                uuid not null references auth.users (id) on delete cascade,
    label                  text,
    data_source            text,
    condition              text,
    semantic_layer_version text,
    query_schema_version   text,
    normalization_flags    jsonb,
    app_build              text,
    os_version             text,
    device_model           text,
    model_availability     text,
    notes                  text,
    shared                 boolean not null default false,
    started_at             timestamptz not null default now(),
    ended_at               timestamptz
);

-- benchmark_questions (owned by the evaluation lead, readable by the whole team) ---------
create table if not exists public.benchmark_questions (
    id         uuid primary key default gen_random_uuid(),
    question   text not null,
    expected   jsonb,
    category   text,
    created_by uuid references auth.users (id) on delete set null,
    created_at timestamptz not null default now()
);

-- query_runs (the experiment record) ----------------------------------------
create table if not exists public.query_runs (
    id                     uuid primary key,
    user_id                uuid not null references auth.users (id) on delete cascade,
    session_id             uuid references public.experiment_sessions (id) on delete set null,
    question               text not null,
    benchmark_id           uuid references public.benchmark_questions (id) on delete set null,

    -- reproducibility block
    data_source            text,
    condition              text,
    context_strategy       text,
    semantic_layer_version text,
    query_schema_version   text,
    normalization_flags    jsonb,
    model_identifier       text,

    -- artifacts
    query_plan             jsonb,
    health_result          jsonb,
    comparison_result      jsonb,
    context_rendering      text,
    estimated_tokens       integer,

    -- output
    answer_text            text,
    structured_answer      jsonb,
    insufficient_data      boolean not null default false,
    refused                boolean not null default false,
    error_type             text,

    -- instrumentation
    resolve_ms             double precision,
    query_ms               double precision,
    context_ms             double precision,
    inference_ms           double precision,
    total_ms               double precision,
    thermal_state          text,

    -- scoring, filled in later by the evaluation lead
    ground_truth           jsonb,
    is_correct             boolean,
    numeric_error          double precision,

    shared                 boolean not null default false,
    created_at             timestamptz not null default now()
);

create index if not exists query_runs_user_created_idx on public.query_runs (user_id, created_at desc);
create index if not exists query_runs_condition_idx on public.query_runs (condition, context_strategy);
create index if not exists sessions_user_idx on public.experiment_sessions (user_id, started_at desc);
