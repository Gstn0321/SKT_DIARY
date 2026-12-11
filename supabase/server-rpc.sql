begin;
create table public.pds_revision (id integer primary key check(id=1), revision bigint not null default 0);
insert into public.pds_revision values(1,0);
alter table public.pds_revision enable row level security;
revoke all on public.pds_revision from anon, authenticated;
grant select,update on public.pds_revision to service_role;
alter table public.plans add column improvement text not null default '';
create function public.pds_read() returns jsonb language sql stable set search_path='' as $$
select jsonb_build_object('revision',(select revision from public.pds_revision where id=1),
'plans',coalesce((select jsonb_agg(jsonb_build_object('id',p.id,'title',p.title,'start',p.start_date,'end',p.end_date,'improvement',p.improvement,'deleted',p.deleted_at is not null,'versions',coalesce((select jsonb_agg(jsonb_build_object('title',v.snapshot->>'title','start',v.snapshot->>'start_date','end',v.snapshot->>'end_date','at',v.created_at,'snapshot',v.snapshot) order by v.id) from public.plan_versions v where v.plan_id=p.id),'[]'::jsonb)) order by p.created_at,p.id) from public.plans p),'[]'::jsonb),
'tasks',coalesce((select jsonb_agg(jsonb_build_object('id',t.id,'pid',t.plan_id,'title',t.title,'due',coalesce(t.due_date::text,''),'priority',t.priority,'tag',array_to_string(t.tags,','),'criteria',t.success_criteria,'minutes',t.estimated_minutes,'done',t.done,'deleted',t.deleted_at is not null) order by t.created_at,t.id) from public.tasks t),'[]'::jsonb),
'logs',coalesce((select jsonb_agg(jsonb_build_object('id',l.id,'tid',l.task_id,'status',l.status,'start',coalesce(to_char(l.started_at at time zone 'Asia/Seoul','YYYY-MM-DD"T"HH24:MI'),''),'end',coalesce(to_char(l.ended_at at time zone 'Asia/Seoul','YYYY-MM-DD"T"HH24:MI'),''),'minutes',l.actual_minutes,'block',l.block_reason,'deleted',l.deleted_at is not null) order by l.created_at,l.id) from public.execution_logs l),'[]'::jsonb),
'reviews',coalesce((select jsonb_agg(jsonb_build_object('id',r.id,'pid',r.plan_id,'improvement',r.improvement,'at',r.updated_at)) from public.reviews r),'[]'::jsonb),
'completions',coalesce((select jsonb_agg(to_jsonb(c)) from public.completions c),'[]'::jsonb));
$$;
create function public.pds_write(payload jsonb, expected bigint) returns jsonb language plpgsql set search_path='' as $$
declare x jsonb; rev bigint; old_done boolean; new_done boolean; st timestamptz; en timestamptz; mins integer; logid text;
begin
 select revision into rev from public.pds_revision where id=1 for update;
 if rev <> expected then raise exception 'revision conflict' using errcode='40001'; end if;
 for x in select value from jsonb_array_elements(payload->'plans') loop
 insert into public.plans(id,title,start_date,end_date,original,improvement,deleted_at)
 values(x->>'id',x->>'title',(x->>'start')::date,(x->>'end')::date,'{}',coalesce(x->>'improvement',''),case when (x->>'deleted')::boolean then now() end)
 on conflict(id) do update set title=excluded.title,start_date=excluded.start_date,end_date=excluded.end_date,improvement=excluded.improvement,deleted_at=coalesce(plans.deleted_at,excluded.deleted_at)
 where (plans.title,plans.start_date,plans.end_date,plans.improvement,plans.deleted_at is not null) is distinct from (excluded.title,excluded.start_date,excluded.end_date,excluded.improvement,excluded.deleted_at is not null);
 end loop;
 for x in select value from jsonb_array_elements(payload->'tasks') loop
 insert into public.tasks(id,plan_id,title,due_date,priority,tags,success_criteria,estimated_minutes,deleted_at)
 values(x->>'id',x->>'pid',x->>'title',nullif(x->>'due','')::date,x->>'priority',string_to_array(coalesce(x->>'tag',''),','),coalesce(x->>'criteria',''),(x->>'minutes')::integer,case when (x->>'deleted')::boolean then now() end)
 on conflict(id) do update set title=excluded.title,due_date=excluded.due_date,priority=excluded.priority,tags=excluded.tags,success_criteria=excluded.success_criteria,estimated_minutes=excluded.estimated_minutes,deleted_at=coalesce(tasks.deleted_at,excluded.deleted_at);
 end loop;
 for x in select value from jsonb_array_elements(payload->'logs') loop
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
 insert into public.reviews(id,plan_id,improvement) values(x->>'pid',x->>'pid',coalesce(x->>'improvement',''))
 on conflict(plan_id) do update set improvement=excluded.improvement,updated_at=now() where reviews.improvement is distinct from excluded.improvement;
 end loop;
 update public.pds_revision set revision=rev+1 where id=1;
 return public.pds_read();
end;
$$;
revoke all on function public.pds_read() from public,anon,authenticated;
revoke all on function public.pds_write(jsonb,bigint) from public,anon,authenticated;
grant execute on function public.pds_read() to service_role;
grant execute on function public.pds_write(jsonb,bigint) to service_role;
commit;