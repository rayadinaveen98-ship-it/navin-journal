-- R07-E3b REVIEW DRAFT; apply only after schema_draft.sql in disposable QA.
-- No live migration. Gateway must canonicalize descriptor/digest, authenticate
-- and verify independent storage readback before invoking these service RPCs.
begin;
alter table public.nj_cloud_vault add column backup_seq bigint not null default 0
  check(backup_seq between 0 and 4096);
create table nj_cloud_private.backup_point (
  vault_id text not null references public.nj_cloud_vault(vault_id),
  epoch integer not null check(epoch>0),
  point_id text not null check(point_id ~ '^[0-9a-f]{32}$'),
  digest text not null check(digest ~ '^[0-9a-f]{64}$'),
  descriptor jsonb not null check(octet_length(descriptor::text)<=16384),
  cipher_bytes bigint not null check(cipher_bytes between 30 and 104857600),
  charged_bytes bigint not null check(charged_bytes>=cipher_bytes),
  receipt_mask bigint not null default 0 check(receipt_mask between 0 and 67108863),
  sequence bigint check(sequence between 1 and 4096),
  pinned boolean not null default false,
  primary key(vault_id,epoch,point_id),
  unique(vault_id,epoch,sequence),
  check(not pinned or sequence is not null)
);
alter table nj_cloud_private.backup_point enable row level security;
revoke all on nj_cloud_private.backup_point from public,anon,authenticated;
grant select,insert,update on nj_cloud_private.backup_point to service_role;

-- Same vault lock as sync reservation/commit. Never release space on
-- timeout, and never delete the previous verified point to make room.
create function public.nj_backup_reserve(p_uid text,p_vault text,p_epoch integer,
  p_point text,p_digest text,p_descriptor jsonb) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; old nj_cloud_private.backup_point%rowtype;
  a bigint; l bigint; charge bigint; expected_count integer; i integer;
  part jsonb; f text; idx integer; n bigint; remaining bigint;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  if coalesce(p_point,'') !~ '^[0-9a-f]{32}$' or coalesce(p_digest,'') !~ '^[0-9a-f]{64}$'
    or jsonb_typeof(p_descriptor) is distinct from 'object'
    or octet_length(p_descriptor::text)>16384
    or (select count(*) from jsonb_object_keys(p_descriptor))<>9
    or p_descriptor->>'format' is distinct from 'NJR-BACKUP-POINT-1'
    or p_descriptor->>'vault' is distinct from p_vault
    or p_descriptor->'epoch' is distinct from to_jsonb(p_epoch)
    or p_descriptor->>'point' is distinct from p_point
    or coalesce(p_descriptor->>'archiveDigest','') !~ '^[0-9a-f]{64}$'
    or coalesce(p_descriptor->>'ledgerDigest','') !~ '^[0-9a-f]{64}$'
    or jsonb_typeof(p_descriptor->'archiveLength') is distinct from 'number'
    or jsonb_typeof(p_descriptor->'ledgerLength') is distinct from 'number'
    or coalesce(p_descriptor->>'archiveLength','') !~ '^[0-9]{1,9}$'
    or coalesce(p_descriptor->>'ledgerLength','') !~ '^[0-9]{1,8}$'
    or jsonb_typeof(p_descriptor->'parts') is distinct from 'array' then
    raise exception 'invalid descriptor'; end if;
  a:=(p_descriptor->>'archiveLength')::bigint;
  l:=(p_descriptor->>'ledgerLength')::bigint;
  if a<1 or l not between 29 and 16777244 or a+l>104857600 then raise exception 'invalid lengths'; end if;
  expected_count:=((a+4194303)/4194304+(l+4194303)/4194304)::integer;
  if expected_count not between 2 and 26 or jsonb_array_length(p_descriptor->'parts')<>expected_count then
    raise exception 'invalid part count'; end if;
  for i in 0..expected_count-1 loop
    part:=p_descriptor->'parts'->i;
    if i<(a+4194303)/4194304 then f:='journal.njr'; idx:=i; remaining:=a-idx::bigint*4194304;
    else f:='cloud-ledger.enc'; idx:=i-((a+4194303)/4194304)::integer; remaining:=l-idx::bigint*4194304; end if;
    n:=least(remaining,4194304);
    if jsonb_typeof(part) is distinct from 'object' or (select count(*) from jsonb_object_keys(part))<>4
      or part->>'file' is distinct from f or part->'index' is distinct from to_jsonb(idx)
      or part->'length' is distinct from to_jsonb(n)
      or coalesce(part->>'sha256','') !~ '^[0-9a-f]{64}$' then raise exception 'invalid part'; end if;
  end loop;
  select * into old from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  if found then
    if old.digest<>p_digest or old.descriptor<>p_descriptor then raise exception 'point ID reused'; end if;
    return jsonb_build_object('status',case when old.sequence is null then 'reserved' else 'verified' end);
  end if;
  charge:=a+l+octet_length(p_descriptor::text)+1024;
  if v.reserved_bytes+v.metadata_bytes+charge>104857600 or
    (select count(*) from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch)>=4 then
    return jsonb_build_object('status','quota');
  end if;
  insert into nj_cloud_private.backup_point(vault_id,epoch,point_id,digest,descriptor,cipher_bytes,charged_bytes)
    values(p_vault,p_epoch,p_point,p_digest,p_descriptor,a+l,charge);
  update public.nj_cloud_vault set reserved_bytes=reserved_bytes+charge where vault_id=p_vault;
  return jsonb_build_object('status','reserved');
end $$;
revoke all on function public.nj_backup_reserve(text,text,integer,text,text,jsonb) from public,anon,authenticated;
grant execute on function public.nj_backup_reserve(text,text,integer,text,text,jsonb) to service_role;

-- One exact verified storage readback per canonical descriptor ordinal.
create function public.nj_backup_readback(p_uid text,p_vault text,p_epoch integer,p_point text,
  p_digest text,p_ordinal integer,p_length integer,p_part_digest text) returns void
language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; b nj_cloud_private.backup_point%rowtype; part jsonb;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  select * into b from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  if not found or b.digest is distinct from p_digest or p_ordinal is null or p_ordinal<0
    or p_ordinal>=jsonb_array_length(b.descriptor->'parts') then raise exception 'reservation mismatch'; end if;
  part:=b.descriptor->'parts'->p_ordinal;
  if part->'length' is distinct from to_jsonb(p_length) or part->>'sha256' is distinct from p_part_digest then
    raise exception 'receipt mismatch'; end if;
  update nj_cloud_private.backup_point set receipt_mask=receipt_mask | (1::bigint << p_ordinal)
    where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
end $$;
revoke all on function public.nj_backup_readback(text,text,integer,text,text,integer,integer,text) from public,anon,authenticated;
grant execute on function public.nj_backup_readback(text,text,integer,text,text,integer,integer,text) to service_role;

create function public.nj_backup_finalize(p_uid text,p_vault text,p_epoch integer,p_point text,p_digest text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; b nj_cloud_private.backup_point%rowtype; seq bigint;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  select * into b from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  if not found or b.digest is distinct from p_digest then raise exception 'reservation mismatch'; end if;
  if b.receipt_mask<>(1::bigint << jsonb_array_length(b.descriptor->'parts'))-1 then
    return jsonb_build_object('status','incomplete'); end if;
  if b.sequence is not null then return jsonb_build_object('status','verified','sequence',b.sequence); end if;
  if v.backup_seq>=4096 then return jsonb_build_object('status','quota'); end if;
  seq:=v.backup_seq+1;
  update nj_cloud_private.backup_point set sequence=seq where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  update public.nj_cloud_vault set backup_seq=seq where vault_id=p_vault;
  return jsonb_build_object('status','verified','sequence',seq);
end $$;
revoke all on function public.nj_backup_finalize(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_backup_finalize(text,text,integer,text,text) to service_role;

-- Exact lookup under the same lock; absence is not a cached negative.
create function public.nj_backup_lookup(p_uid text,p_vault text,p_epoch integer,p_point text,p_digest text,p_bytes bigint)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; b nj_cloud_private.backup_point%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  if coalesce(p_point,'') !~ '^[0-9a-f]{32}$' or coalesce(p_digest,'') !~ '^[0-9a-f]{64}$'
    or p_bytes is null or p_bytes not between 30 and 104857600 then raise exception 'invalid lookup'; end if;
  select * into b from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  if not found then return jsonb_build_object('status','absent','point',p_point,'digest',p_digest,'bytes',p_bytes); end if;
  if b.digest is distinct from p_digest or b.cipher_bytes is distinct from p_bytes then raise exception 'point mismatch'; end if;
  return jsonb_build_object('status',case when b.sequence is null then 'reserved' else 'verified' end,
    'point',b.point_id,'digest',b.digest,'bytes',b.cipher_bytes);
end $$;
revoke all on function public.nj_backup_lookup(text,text,integer,text,text,bigint) from public,anon,authenticated;
grant execute on function public.nj_backup_lookup(text,text,integer,text,text,bigint) to service_role;

-- Verified history only. No pin mutation, delete, quota release, or storage
-- access endpoint exists in this draft. Deletion must be separately fenced.
create function public.nj_backup_history(p_uid text,p_vault text,p_epoch integer)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('point',point_id,'sequence',sequence,'pinned',pinned,
    'digest',digest,'bytes',cipher_bytes) order by sequence desc)
    from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and sequence is not null),'[]'::jsonb);
end $$;
revoke all on function public.nj_backup_history(text,text,integer) from public,anon,authenticated;
grant execute on function public.nj_backup_history(text,text,integer) to service_role;
-- Service-only exact descriptor lookup; reserved readbacks permitted.
create function public.nj_backup_get(p_uid text,p_vault text,p_epoch integer,p_point text,p_digest text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; b nj_cloud_private.backup_point%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  select * into b from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=p_point;
  if not found or b.digest is distinct from p_digest then raise exception 'reservation mismatch'; end if;
  return jsonb_build_object('descriptor',b.descriptor,'status',case when b.sequence is null then 'reserved' else 'verified' end);
end $;
revoke all on function public.nj_backup_get(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_backup_get(text,text,integer,text,text) to service_role;
commit;
