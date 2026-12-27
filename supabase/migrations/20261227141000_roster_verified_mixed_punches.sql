-- Real biometric corrections keep their source and exact recorded evidence.
-- A verified manual endpoint can anchor a mislabeled machine endpoint to a
-- published single duty, without inventing a punch or rewriting device history.
do $m$
declare olddef text; def text;
begin
 olddef=pg_get_functiondef('inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean)'::regprocedure);
 def=replace(olddef,'count(distinct b.direction)>1 mixed','count(distinct b.direction)>1 mixed, bool_and(b.source=''biometric'' or b.verified_manual) trusted');
 if def=olddef then raise exception 'Group trust expression missing';end if;
 olddef=def;
 def=replace(def,'bool_and(g.auto) over w all_auto,','bool_and(g.auto) over w all_auto, bool_and(g.trusted) over w all_trusted,
     first_value(g.auto) over(partition by g.duty order by g.grp rows between unbounded preceding and unbounded following) day_first_auto,
     last_value(g.auto) over(partition by g.duty order by g.grp rows between unbounded preceding and unbounded following) day_last_auto,');
 if def=olddef then raise exception 'Group sequence expression missing';end if;
 olddef=def;
 def=replace(def,'f.n=2 and f.all_auto and f.day_last-f.day_first>=interval ''2 hours''',
 'f.n=2 and f.all_trusted and (f.day_first_auto or f.day_first_dir=''in'') and (f.day_last_auto or f.day_last_dir=''out'') and f.day_last-f.day_first>=interval ''2 hours''');
 if def=olddef then raise exception 'Roster endpoint condition missing';end if;
 olddef=def;
 def=replace(def,'c.n=2 and c.all_auto and c.day_last-c.day_first>=interval ''2 hours''',
 'c.n=2 and c.all_trusted and (c.day_first_auto or c.day_first_dir=''in'') and (c.day_last_auto or c.day_last_dir=''out'') and c.day_last-c.day_first>=interval ''2 hours''');
 if def=olddef then raise exception 'Roster review condition missing';end if;
 execute def;

 -- Explicit Developer edits of a genuine biometric retain source=biometric;
 -- show the audit flag without exposing the private audit record itself.
 olddef=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 def=replace(olddef,$old$'version',md5(to_jsonb(x)::text),'work_date'$old$,
 $new$'version',md5(to_jsonb(x)::text),'developer_corrected',exists(select from inlist_v2_private.developer_punch_corrections c where c.org_id=x.org_id and c.member_id=x.member_id and c.punch_id=x.id),'verified_manual',case when x.source='manual' then inlist_v2_private.payroll_manual_verified(x) else false end,'work_date'$new$);
 if def=olddef then raise exception 'Recorded punch list expression missing';end if;
 -- Disambiguate the paired row alias from the PL/pgSQL punch variable.
 olddef=def;
 def=replace(def,$old$select jsonb_agg(to_jsonb(p) order by p.punch_at,p.id) from inlist_v2_private.effective_punches(p_org,m.id,d,d2,false) p$old$,
 $new$select jsonb_agg(to_jsonb(ep) order by ep.punch_at,ep.id) from inlist_v2_private.effective_punches(p_org,m.id,d,d2,false) ep$new$);
 if def=olddef then raise exception 'Paired punch row alias missing';end if;
 execute def;
end $m$;
revoke all on function inlist_v2_private.effective_punches(uuid,uuid,date,date,boolean) from public,anon,authenticated;
revoke all on function public.inlist_v2_developer_attendance(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_attendance(uuid,text,jsonb) to authenticated;
