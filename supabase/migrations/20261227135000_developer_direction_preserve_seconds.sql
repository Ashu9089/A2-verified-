-- Direction correction preserves the existing timestamp on the server. An
-- explicit date/time edit is separate and can include seconds. Older cached
-- clients that submit a truncated same-minute time with a direction change
-- also keep the original exact timestamp.
do $m$
declare olddef text; def text;
begin
 olddef=pg_get_functiondef('public.inlist_v2_developer_attendance(uuid,text,jsonb)'::regprocedure);
 def=replace(olddef,$old$ts=(p_data->>'punch_at')::timestamptz;dr=p_data->>'direction';$old$,
 $new$dr=p_data->>'direction';
  if p_data?'edit_mode' and coalesce(p_data->>'edit_mode','') not in ('direction_only','date_time') then raise exception 'Invalid correction mode';end if;
  if p_data->>'edit_mode'='direction_only' then
   ts=p.punch_at;
  else
   ts=(p_data->>'punch_at')::timestamptz;
   if not p_data?'edit_mode' and dr is distinct from p.direction and date_trunc('minute',ts)=ts and date_trunc('minute',ts)=date_trunc('minute',p.punch_at) then ts=p.punch_at;end if;
  end if;$new$);
 if olddef=def then raise exception 'Developer attendance edit definition changed';end if;
 execute def;
end $m$;
revoke all on function public.inlist_v2_developer_attendance(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_developer_attendance(uuid,text,jsonb) to authenticated;

