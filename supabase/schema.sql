begin;
create table public.plans (
 id text primary key,
 title text not null,
 start_date date not null,
 end_date date not null,
 priority text not null default 'medium',
 success_criteria text not null default '',
 estimated_minutes integer not null default 0 check (estimated_minutes >= 0),
 original jsonb not null,
 source_review_id text,
 created_at timestamptz not null default now(),
 deleted_at timestamptz,
 check (end_date >= start_date)
);
create table public.plan_versions (
 id bigint generated always as identity primary key,
 plan_id text not null references public.plans(id),
 snapshot jsonb not null,
 created_at timestamptz not null default now()
);
create table public.tasks (
 id text primary key,
 plan_id text not null references public.plans(id),
 title text not null,
 due_date date,
 priority text not null default 'medium',
 tags text[] not null default '{}',
 success_criteria text not null default '',
 estimated_minutes integer not null default 0 check (estimated_minutes >= 0),
 done boolean not null default false,
 created_at timestamptz not null default now(),
 deleted_at timestamptz
);
create table public.execution_logs (
 id text primary key,
 task_id text not null references public.tasks(id),
 status text not null check (status in ('success','late','blocked','record')),
 started_at timestamptz,
 ended_at timestamptz,
 actual_minutes integer not null default 0 check (actual_minutes >= 0),
 block_reason text not null default '',
 created_at timestamptz not null default now(),
 deleted_at timestamptz,
 check ((started_at is null and ended_at is null) or (started_at is not null and ended_at is not null and ended_at >= started_at)),
 check (status <> 'success' or started_at is not null),
 check (status <> 'blocked' or length(trim(block_reason)) > 0)
);
create table public.completions (
 id text primary key,
 task_id text not null references public.tasks(id),
 execution_log_id text unique references public.execution_logs(id),
 completed_at timestamptz not null default now(),
 undone_at timestamptz
);
create unique index completions_one_active_per_task on public.completions(task_id) where undone_at is null;
create table public.reviews (
 id text primary key,
 plan_id text not null unique references public.plans(id),
 improvement text not null default '',
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now()
);
alter table public.plans add constraint plans_source_review_fk foreign key (source_review_id) references public.reviews(id);
create index tasks_plan_idx on public.tasks(plan_id);
create index logs_task_idx on public.execution_logs(task_id);
create index versions_plan_idx on public.plan_versions(plan_id);
create function public.pds_plan_history() returns trigger language plpgsql set search_path = '' as $$
begin
 if tg_op = 'INSERT' then
   new.original := to_jsonb(new) - 'original';
 else
   new.original := old.original;
 end if;
 insert into public.plan_versions(plan_id,snapshot) values(new.id,to_jsonb(new));
 return new;
end;
$$;
-- History is written after insertion so the foreign key already exists.
create function public.pds_plan_original() returns trigger language plpgsql set search_path = '' as $$
begin
 if tg_op = 'INSERT' then new.original := to_jsonb(new) - 'original';
 else new.original := old.original; end if;
 return new;
end;
$$;
create function public.pds_plan_version() returns trigger language plpgsql set search_path = '' as $$
begin
 insert into public.plan_versions(plan_id,snapshot) values(new.id,to_jsonb(new));
 return new;
end;
$$;
drop function public.pds_plan_history();
create trigger pds_original before insert or update on public.plans for each row execute function public.pds_plan_original();
create trigger pds_version after insert or update on public.plans for each row execute function public.pds_plan_version();
do $$
declare t text;
begin
 foreach t in array array['plans','plan_versions','tasks','execution_logs','completions','reviews'] loop
 execute format('alter table public.%I enable row level security',t);
 execute format('revoke all on public.%I from anon, authenticated',t);
 execute format('grant select, insert, update, delete on public.%I to service_role',t);
 end loop;
end;
$$;
grant usage, select on sequence public.plan_versions_id_seq to service_role;
commit;
select tablename, rowsecurity from pg_tables where schemaname='public' and tablename in ('plans','plan_versions','tasks','execution_logs','completions','reviews') order by tablename;
