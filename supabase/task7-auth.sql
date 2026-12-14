begin;
alter table public.plans add column owner_id uuid references auth.users(id);
do $ begin
 if not exists(select 1 from auth.users where id='REPLACE_WITH_OWNER_UID'::uuid) then raise exception 'Migration owner missing'; end if;
end $;
alter table public.plans disable trigger pds_version;
update public.plans set owner_id='REPLACE_WITH_OWNER_UID'::uuid where owner_id is null;
alter table public.plans enable trigger pds_version;
alter table public.plans alter column owner_id set not null;
create table public.pds_user_revision(owner_id uuid primary key references auth.users(id), revision bigint not null default 0);
insert into public.pds_user_revision(owner_id,revision) select 'REPLACE_WITH_OWNER_UID'::uuid,revision from public.pds_revision where id=1;
create table public.pds_sessions(token_hash text primary key, owner_id uuid not null references auth.users(id), expires_at timestamptz not null);
alter table public.pds_user_revision enable row level security;
alter table public.pds_sessions enable row level security;
revoke all on public.pds_user_revision,public.pds_sessions from anon,authenticated;
grant select,insert,update,delete on public.pds_user_revision,public.pds_sessions to service_role;
create function public.pds_read_user(uid uuid) returns jsonb language sql stable set search_path='' as $$
select jsonb_build_object('revision',coalesce((select revision from public.pds_user_revision where owner_id=uid),0),
'plans',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'start',p.start_date,'end',p.end_date,'improvement',p.improvement,'deleted',p.deleted_at is not null,'versions',coalesce((select jsonb_agg(jsonb_build_object('title',v.snapshot->>'title','start',v.snapshot->>'start_date','end',v.snapshot->>'end_date','at',v.created_at,'snapshot',v.snapshot) order by v.id) from public.plan_versions v where v.plan_id=p.id),'[]'::jsonb)) order by p.created_at,p.id) from public.plans p where p.owner_id=uid),'[]'::jsonb),
'tasks',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'pid',t.plan_id,'title',t.title,'due',coalesce(t.due_date::text,''),'priority',t.priority,'tag',array_to_string(t.tags,','),'criteria',t.success_criteria,'minutes',t.estimated_minutes,'done',t.done,'deleted',t.deleted_at is not null) order by t.created_at,t.id) from public.tasks t join public.plans p on p.id=t.plan_id where p.owner_id=uid),'[]'::jsonb),
'logs',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'tid',l.task_id,'status',l.status,'start',coalesce(to_char(l.started_at at time zone 'Asia/Seoul','YYYY-MM-DD"T"HH24:MI'),''),'end',coalesce(to_char(l.ended_at at time zone 'Asia/Seoul','YYYY-MM-DD"T"HH24:MI'),''),'minutes',l.actual_minutes,'block',l.block_reason,'deleted',l.deleted_at is not null) order by l.created_at,l.id) from public.execution_logs l join public.tasks t on t.id=l.task_id join public.plans p on p.id=t.plan_id where p.owner_id=uid),'[]'::jsonb),
'reviews',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'pid',r.plan_id,'improvement',r.improvement,'at',r.updated_at)) from public.reviews r join public.plans p on p.id=r.plan_id where p.owner_id=uid),'[]'::jsonb),
'completions',coalesce((select jsonb_agg(to_jsonb(c)) from public.completions c join public.tasks t on t.id=c.task_id join public.plans p on p.id=t.plan_id where p.owner_id=uid),'[]'::jsonb));
$$;

create function public.pds_write_user(uid uuid,payload jsonb, expected bigint) returns jsonb language plpgsql set search_path='' as $$
declare x jsonb; rev bigint; old_done boolean; new_done boolean; st timestamptz; en timestamptz; mins integer; logid text;
begin
 perform pg_advisory_xact_lock(70607);
 insert into public.pds_user_revision(owner_id) values(uid) on conflict do nothing;
 select revision into rev from public.pds_user_revision where owner_id=uid for update;
 if exists(select 1 from jsonb_array_elements(payload->'plans') as item(value) join public.plans p on p.id=item.value->>'id' where p.owner_id is distinct from uid) or exists(select 1 from jsonb_array_elements(payload->'tasks') as item(value) join public.tasks t on t.id=item.value->>'id' join public.plans p on p.id=t.plan_id where p.owner_id is distinct from uid) or exists(select 1 from jsonb_array_elements(payload->'logs') as item(value) join public.execution_logs l on l.id=item.value->>'id' join public.tasks t on t.id=l.task_id join public.plans p on p.id=t.plan_id where p.owner_id is distinct from uid) then raise exception 'forbidden' using errcode='42501'; end if;
 if rev <> expected then raise exception 'revision conflict' using errcode='40001'; end if;
 for x in select value from jsonb_array_elements(payload->'plans') loop
 insert into public.plans(owner_id,id,title,start_date,end_date,original,improvement,deleted_at)
 values(uid,x->>'id',x->>'title',(x->>'start')::date,(x->>'end')::date,'{}',coalesce(x->>'improvement',''),case when (x->>'deleted')::boolean then now() end)
 on conflict(id) do update set title=excluded.title,start_date=excluded.start_date,end_date=excluded.end_date,improvement=excluded.improvement,deleted_at=coalesce(plans.deleted_at,excluded.deleted_at)
 where (plans.title,plans.start_date,plans.end_date,plans.improvement,plans.deleted_at is not null) is distinct from (excluded.title,excluded.start_date,excluded.end_date,excluded.improvement,excluded.deleted_at is not null);
 end loop;
 for x in select value from jsonb_array_elements(payload->'tasks') loop
 if not exists(select 1 from public.plans where id=x->>'pid' and owner_id=uid) then raise exception 'forbidden' using errcode='42501'; end if;
 insert into public.tasks(id,plan_id,title,due_date,priority,tags,success_criteria,estimated_minutes,deleted_at)
 values(x->>'id',x->>'pid',x->>'title',nullif(x->>'due','')::date,x->>'priority',string_to_array(coalesce(x->>'tag',''),','),coalesce(x->>'criteria',''),(x->>'minutes')::integer,case when (x->>'deleted')::boolean then now() end)
 on conflict(id) do update set title=excluded.title,due_date=excluded.due_date,priority=excluded.priority,tags=excluded.tags,success_criteria=excluded.success_criteria,estimated_minutes=excluded.estimated_minutes,deleted_at=coalesce(tasks.deleted_at,excluded.deleted_at);
 end loop;
 for x in select value from jsonb_array_elements(payload->'logs') loop
 if not exists(select 1 from public.tasks t join public.plans p on p.id=t.plan_id where t.id=x->>'tid' and p.owner_id=uid) then raise exception 'forbidden' using errcode='42501'; end if;
 st:=nullif(x->>'start','')::timestamp at time zone 'Asia/Seoul'; en:=nullif(x->>'end','')::timestamp at time zone 'Asia/Seoul';
 mins:=coalesce(extract(epoch from en-st)/60,0)::integer;
 if not exists(select 1 from public.execution_logs where id=x->>'id') then
 if x->>'status'='success' and exists(select 1 from public.completions where task_id=x->>'tid' and undone_at is null) then raise exception 'already completed'; end if;
 insert into public.execution_logs(id,task_id,status,started_at,ended_at,actual_minutes,block_reason,deleted_at)
 values(x->>'id',x->>'tid',x->>'status',st,en,mins,coalesce(x->>'block',''),case when (x->>'deleted')::boolean then now() end);
 if x->>'status'='success' then
 insert into public.completions(id,task_id,execution_log_id) values(x->>'id',x->>'tid',x->>'id');
 end if;
 elsif (x->>'deleted')::boolean then update public.execution_logs set deleted_at=coalesce(deleted_at,now()) where id=x->>'id'; end if;
 end loop;
 for x in select value from jsonb_array_elements(payload->'tasks') loop
 new_done:=coalesce((x->>'done')::boolean,false);
 if not new_done then update public.completions set undone_at=now() where task_id=x->>'id' and undone_at is null;
 elsif not exists(select 1 from public.completions where task_id=x->>'id' and undone_at is null) then raise exception 'completion requires execution log'; end if;
 update public.tasks set done=new_done where id=x->>'id';
 end loop;
 for x in select value from jsonb_array_elements(payload->'reviews') loop
 if not exists(select 1 from public.plans where id=x->>'pid' and owner_id=uid) then raise exception 'forbidden' using errcode='42501'; end if;
 insert into public.reviews(id,plan_id,improvement) values(x->>'pid',x->>'pid',coalesce(x->>'improvement',''))
 on conflict(plan_id) do update set improvement=excluded.improvement,updated_at=now() where reviews.improvement is distinct from excluded.improvement;
 end loop;
 update public.pds_user_revision set revision=rev+1 where owner_id=uid;
 return public.pds_read_user(uid);
end;
$$;

revoke all on function public.pds_read_user(uuid),public.pds_write_user(uuid,jsonb,bigint) from public,anon,authenticated;
grant execute on function public.pds_read_user(uuid),public.pds_write_user(uuid,jsonb,bigint) to service_role;
revoke execute on function public.pds_read(),public.pds_write(jsonb,bigint) from service_role;
commit;