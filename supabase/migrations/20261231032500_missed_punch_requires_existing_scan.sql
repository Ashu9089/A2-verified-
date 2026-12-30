-- V82: staff cannot request a missed punch against a day without any
-- recorded effective IN or OUT. This doesn't change attendance, raw logs,
-- existing requests or weekly off/holiday classification.
do $migration$
declare original text; changed text;
begin
 original=pg_get_functiondef('inlist_v2_private.missed_punch_choices(uuid,uuid,date,date,integer,uuid)'::regprocedure);
 changed=replace(original,$old$   if pairs>0 and missing=0 then continue;end if;$old$,$new$   if jsonb_array_length(ps)=0 or (pairs>0 and missing=0) then continue;end if;$new$);
 if changed=original then raise exception 'Missing V81 missed punch eligibility anchor';end if;
 execute changed;
end $migration$;
revoke all on function inlist_v2_private.missed_punch_choices(uuid,uuid,date,date,integer,uuid) from public,anon,authenticated;
