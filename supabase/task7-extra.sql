begin;
create table public.pds_observation(owner_id uuid primary key references auth.users(id), question text not null, metric text not null, unit text not null, calculation text not null, initial_rule text not null, started_on date not null default (now() at time zone 'Asia/Seoul')::date, changed_rule text, changed_at timestamptz);
create table public.pds_observation_days(owner_id uuid references public.pds_observation(owner_id), day date not null, planned integer not null check(planned>=0), completed integer not null check(completed>=0 and completed<=planned), note text not null default '', rule text not null, primary key(owner_id,day));
alter table public.pds_observation enable row level security;
alter table public.pds_observation_days enable row level security;
revoke all on public.pds_observation,public.pds_observation_days from anon,authenticated;
grant select,insert,update,delete on public.pds_observation,public.pds_observation_days to service_role;
create function public.pds_delete_account_data(uid uuid) returns void language plpgsql set search_path='' as $$
begin
perform pg_advisory_xact_lock(70607);
delete from public.pds_sessions where owner_id=uid;
delete from public.pds_observation_days where owner_id=uid;
delete from public.pds_observation where owner_id=uid;
update public.plans set source_review_id=null where owner_id=uid;
delete from public.completions where task_id in(select t.id from public.tasks t join public.plans p on p.id=t.plan_id where p.owner_id=uid);
delete from public.execution_logs where task_id in(select t.id from public.tasks t join public.plans p on p.id=t.plan_id where p.owner_id=uid);
delete from public.tasks where plan_id in(select id from public.plans where owner_id=uid);
delete from public.reviews where plan_id in(select id from public.plans where owner_id=uid);
delete from public.plan_versions where plan_id in(select id from public.plans where owner_id=uid);
delete from public.plans where owner_id=uid;
delete from public.pds_user_revision where owner_id=uid;
end; $$;
revoke all on function public.pds_delete_account_data(uuid) from public,anon,authenticated;
grant execute on function public.pds_delete_account_data(uuid) to service_role;
commit;