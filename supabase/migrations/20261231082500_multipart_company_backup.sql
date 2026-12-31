-- V94: bounded consistent multipart export. A user's backup passphrase never travels to the server.
-- Use the exact V6 projection from the deployed single-archive function; fail closed on schema drift.
do $patch$
declare src text; manifest text; lo int; hi int;
begin
 src=pg_get_functiondef('public.inlist_v2_company_backup(uuid,text)'::regprocedure);
 lo=strpos(src,'select jsonb_build_object(');hi=strpos(src,' into data;');
 if lo=0 or hi<=lo or strpos(src,'''version'',6')=0 then raise exception 'Expected V6 archive projection unavailable';end if;
 manifest=substring(src from lo for hi-lo);
 if md5(manifest)<>'cffcd7470b6fa4b51bd298b641812a67' then raise exception 'V6 backup projection changed; review before installing';end if;
 execute 'create function inlist_v2_private.company_backup_v6_data(p_org uuid) returns jsonb language sql stable set search_path='''' as $manifest$ '||manifest||' $manifest$';
end $patch$;
revoke all on function inlist_v2_private.company_backup_v6_data(uuid) from public,anon,authenticated;

create unlogged table inlist_v2_private.backup_part_jobs(
 id uuid primary key, org_id uuid not null references public.inlist_v2_organizations(id) on delete cascade,
 actor uuid not null, session_id uuid not null, stage_key text not null,
 created_at timestamptz not null, expires_at timestamptz not null,
 part_count integer not null check(part_count between 1 and 30),
 total_bytes integer not null check(total_bytes between 1 and 125829120),
 sha256 text not null check(sha256 ~ '^[a-f0-9]{64}$'), company_code text not null
);
create unlogged table inlist_v2_private.backup_part_chunks(
 job_id uuid not null references inlist_v2_private.backup_part_jobs(id) on delete cascade,
 part_index integer not null check(part_index between 1 and 30), payload bytea not null,
 plain_bytes integer not null check(plain_bytes between 1 and 4194304), primary key(job_id,part_index)
);
alter table inlist_v2_private.backup_part_jobs enable row level security;
alter table inlist_v2_private.backup_part_chunks enable row level security;
revoke all on inlist_v2_private.backup_part_jobs,inlist_v2_private.backup_part_chunks from public,anon,authenticated;
create index backup_part_jobs_expiry on inlist_v2_private.backup_part_jobs(expires_at);

create function public.inlist_v2_company_backup_parts(p_org uuid,p_action text,p_data jsonb default '{}')
returns jsonb language plpgsql security definer set search_path='' as $fn$
declare a uuid:=auth.uid();sid uuid;job inlist_v2_private.backup_part_jobs%rowtype;
 data jsonb;co jsonb;sizes jsonb;envelope jsonb;why text;bytes bytea;piece bytea;staged bytea;
 stage_key text;bid uuid;at timestamptz:=clock_timestamp();expires timestamptz;idx int;parts int;n int;
 part_size constant int:=4194304;max_bytes constant int:=125829120;checksum text;
begin
 if a is null or not coalesce(inlist_v2_private.is_verified_developer(),false) then raise exception 'Master Developer required';end if;
 sid=nullif(auth.jwt()->>'session_id','')::uuid;
 if sid is null or not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=a and (s.not_after is null or s.not_after>at)) then raise exception 'Sign in again';end if;
 if p_org is null then raise exception 'Select a company';end if;
 if p_action='start' then
  if not exists(select 1 from auth.sessions s where s.id=sid and s.user_id=a and s.created_at between at-interval '15 minutes' and at) then raise exception 'Sign out and sign in again to create a backup';end if;
  why=trim(coalesce(p_data->>'reason',''));if length(why) not between 3 and 500 then raise exception 'Backup reason required';end if;
  perform pg_advisory_xact_lock(hashtextextended('inlist_backup_parts_stage',0));
  delete from inlist_v2_private.backup_part_jobs j where j.expires_at<=at;
  -- Replacing your own temporary stage cannot change a downloaded archive or company rows.
  delete from inlist_v2_private.backup_part_jobs j where j.actor=a and j.session_id=sid and j.org_id=p_org;
  if exists(select 1 from inlist_v2_private.backup_part_jobs) then raise exception 'Another temporary export is active; finish it or wait for expiry';end if;
  if pg_database_size(current_database())>430::bigint*1024*1024 then raise exception 'Insufficient safe database headroom for staging; use an authorized full database backup';end if;
  -- One statement produces the same complete 53-table snapshot as legacy V6.
  data=inlist_v2_private.company_backup_v6_data(p_org);
  co=data->'public.inlist_v2_organizations'->0;if co is null then raise exception 'Company not found';end if;
  select jsonb_object_agg(key,jsonb_array_length(value)) into sizes from jsonb_each(data);
  if (select count(*) from jsonb_object_keys(sizes))<>53 then raise exception 'Incomplete backup manifest';end if;
  bid=gen_random_uuid();expires=at+interval '15 minutes';
  envelope=jsonb_build_object('format','inlist-company-backup','version',6,'backup_id',bid,'created_at',at,'company_code',co->>'code','company_id',p_org,'row_counts',sizes,'tables',data,
   'excluded',jsonb_build_array('Supabase Auth passwords, MFA, sessions and secret keys','active QR / share / vacancy tokens and live location','global and cross-company data; connector credentials; detached mail; transient queues','database schema, platform configuration and external files not stored in these company tables','confidential employee feedback: excluded to protect reporter anonymity; recover only through authorized platform database backup'),
   'restore_note','Logical company recovery archive only. Restore requires separate reviewed migration, re-verification of login accounts and rotation/rebinding of tokens. Never replay mail or recreate active capabilities.');
  bytes=convert_to(envelope::text,'UTF8');n=octet_length(bytes);data=null;envelope=null;
  if n<1 or n>max_bytes then raise exception 'Company exceeds 120 MiB multipart export limit; use an authorized full database backup';end if;
  -- Temporary staging must not crowd out the operational database (conservative free-plan headroom).
  if pg_database_size(current_database())+n+16*1024*1024>450::bigint*1024*1024 then raise exception 'Insufficient safe database headroom for staging; use an authorized full database backup';end if;
  parts=(n+part_size-1)/part_size;checksum=encode(extensions.digest(bytes,'sha256'),'hex');
  stage_key=encode(extensions.gen_random_bytes(32),'hex');
  insert into inlist_v2_private.backup_part_jobs(id,org_id,actor,session_id,stage_key,created_at,expires_at,part_count,total_bytes,sha256,company_code)
   values(bid,p_org,a,sid,stage_key,at,expires,parts,n,checksum,co->>'code');
  for idx in 1..parts loop
   piece=substring(bytes from (idx-1)*part_size+1 for part_size);
   -- Staged pieces are encrypted with a short-lived server-only random key; never the user's passphrase.
   staged=extensions.pgp_sym_encrypt_bytea(piece,stage_key,'cipher-algo=aes256,compress-algo=1');
   insert into inlist_v2_private.backup_part_chunks(job_id,part_index,payload,plain_bytes) values(bid,idx,staged,octet_length(piece));
  end loop;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,a,'developer:company_backup_parts_start',bid,jsonb_build_object('reason',why,'row_counts',sizes,'parts',parts,'bytes',n));
  return jsonb_build_object('backup_id',bid,'company_code',co->>'code','company_id',p_org,'created_at',at,'expires_at',expires,'part_count',parts,'total_bytes',n,'sha256',checksum,'part_size',part_size);
 end if;
 bid=(p_data->>'backup_id')::uuid;
 select * into job from inlist_v2_private.backup_part_jobs j where j.id=bid and j.org_id=p_org and j.actor=a and j.session_id=sid and j.expires_at>at for update;
 if not found then raise exception 'Temporary export expired or not available for this session';end if;
 if p_action='part' then
  idx=(p_data->>'index')::int;if idx is null or idx<1 or idx>job.part_count then raise exception 'Invalid part number';end if;
  select extensions.pgp_sym_decrypt_bytea(c.payload,job.stage_key),c.plain_bytes into piece,n from inlist_v2_private.backup_part_chunks c where c.job_id=bid and c.part_index=idx;
  if not found or octet_length(piece)<>n then raise exception 'Backup part unavailable';end if;
  return jsonb_build_object('backup_id',bid,'index',idx,'plain_bytes',n,'payload',replace(encode(piece,'base64'),chr(10),''));
 elsif p_action in ('finish','cancel') then
  delete from inlist_v2_private.backup_part_jobs j where j.id=bid;
  insert into public.inlist_v2_audit(org_id,actor,action,item_id,details) values(p_org,a,'developer:company_backup_parts_'||p_action,bid,jsonb_build_object('parts',job.part_count,'bytes',job.total_bytes));
  return jsonb_build_object('ok',true);
 end if;
 raise exception 'Unknown backup action';
end $fn$;
revoke all on function public.inlist_v2_company_backup_parts(uuid,text,jsonb) from public,anon,authenticated;
grant execute on function public.inlist_v2_company_backup_parts(uuid,text,jsonb) to authenticated;
-- Abandoned temporary stages expire after 15 minutes and are purged by the existing pg_cron extension.
select cron.schedule('inlist-multipart-backup-cleanup','*/5 * * * *','delete from inlist_v2_private.backup_part_jobs where expires_at<=clock_timestamp()');
