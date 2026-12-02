-- R07-F2b review draft, after transfer_drain_schema_draft.
-- Non-versioned dedicated private bucket only, provider API removal only.
-- Never mutate storage schema or claim physical deletion from snapshots.
begin;
create table nj_cloud_private.purge_receipt(
  vault_id text primary key references nj_cloud_private.vault_retirement(vault_id),
  request_id text not null unique,
  completed_at timestamptz not null default clock_timestamp()
);
alter table nj_cloud_private.purge_receipt enable row level security;
revoke all on nj_cloud_private.purge_receipt from public,anon,authenticated,service_role;
grant select,insert on nj_cloud_private.purge_receipt to service_role;
-- Trusted lifecycle worker reads storage metadata only; provider storage
-- grants and exact non-versioned configuration are deployment gates.
grant delete on public.nj_cloud_head,public.nj_cloud_operation,
  nj_cloud_private.object_reservation,nj_cloud_private.backup_point,
  nj_cloud_private.transfer_ticket to service_role;

create function nj_cloud_private.purge_guard(p_uid text,p_vault text,p_request text)
returns nj_cloud_private.vault_retirement
language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; r nj_cloud_private.vault_retirement%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid then raise exception 'lifecycle unavailable' using errcode='42501'; end if;
  select * into r from nj_cloud_private.vault_retirement where vault_id=p_vault;
  if not found or r.request_id is distinct from p_request or v.active or v.epoch is distinct from r.fenced_epoch then
    raise exception 'retirement mismatch'; end if;
  if exists(select 1 from nj_cloud_private.transfer_ticket where vault_id=p_vault and finished_at is null) then
    raise exception 'transfers unresolved'; end if;
  -- Missing or public bucket is never evidence of absence.
  if not exists(select 1 from storage.buckets where id='nj-cloud-qa' and public=false) then
    raise exception 'storage unavailable'; end if;
  return r;
end $$;
revoke all on function nj_cloud_private.purge_guard(text,text,text) from public,anon,authenticated;
grant execute on function nj_cloud_private.purge_guard(text,text,text) to service_role;

-- Read current provider metadata, including unreserved/orphan paths under
-- the whole vault prefix, all epochs. Bounded batch; unknown paths fail in
-- worker validation. Versioned bucket, direct writers or multipart uploads
-- outside tracked admission are expressly prohibited by deployment gate.
create function public.nj_purge_inventory(p_uid text,p_vault text,p_request text)
returns jsonb language plpgsql security invoker set search_path='' as $$
begin
  perform nj_cloud_private.purge_guard(p_uid,p_vault,p_request);
  return coalesce((select jsonb_agg(name order by name collate "C") from (
    select name from storage.objects where bucket_id='nj-cloud-qa'
      and (name like 'v1/'||p_vault||'/%' or name like 'backup/v1/'||p_vault||'/%')
    order by name collate "C" limit 100
  ) batch),'[]'::jsonb);
end $$;
revoke all on function public.nj_purge_inventory(text,text,text) from public,anon,authenticated;
grant execute on function public.nj_purge_inventory(text,text,text) to service_role;

-- Exact independent provider metadata absence rechecked under the fence.
-- Delete SQL content, clear logical budget and retain minimal retirement
-- receipt in the same transaction. Trusted worker must have completed
-- provider API removal; no direct storage.objects DELETE is permitted.
create function public.nj_purge_finish(p_uid text,p_vault text,p_request text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare r nj_cloud_private.vault_retirement%rowtype;
begin
  r:=nj_cloud_private.purge_guard(p_uid,p_vault,p_request);
  if exists(select 1 from storage.objects where bucket_id='nj-cloud-qa'
    and (name like 'v1/'||p_vault||'/%' or name like 'backup/v1/'||p_vault||'/%')) then
    raise exception 'storage not empty'; end if;
  delete from public.nj_cloud_head where vault_id=p_vault;
  delete from public.nj_cloud_operation where vault_id=p_vault;
  delete from nj_cloud_private.object_reservation where vault_id=p_vault;
  delete from nj_cloud_private.backup_point where vault_id=p_vault;
  delete from nj_cloud_private.transfer_ticket where vault_id=p_vault;
  update public.nj_cloud_vault set reserved_bytes=0,metadata_bytes=0,object_count=0,commit_seq=0,backup_seq=0 where vault_id=p_vault;
  if r.intent='account' then
    update nj_cloud_private.enrollment set enabled=false where uid=p_uid;
  end if;
  insert into nj_cloud_private.purge_receipt(vault_id,request_id) values(p_vault,p_request)
    on conflict(vault_id) do nothing;
  return jsonb_build_object('status','purged','request',r.request_id,'vault',r.vault_id,
    'retiredEpoch',r.retired_epoch,'fencedEpoch',r.fenced_epoch,'intent',r.intent);
end $$;
revoke all on function public.nj_purge_finish(text,text,text) from public,anon,authenticated;
grant execute on function public.nj_purge_finish(text,text,text) to service_role;

create function public.nj_purge_lookup(p_uid text,p_vault text,p_request text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare r nj_cloud_private.vault_retirement%rowtype; confirmed boolean;
begin
  r:=nj_cloud_private.purge_guard(p_uid,p_vault,p_request);
  select exists(select 1 from nj_cloud_private.purge_receipt where vault_id=p_vault and request_id=p_request) into confirmed;
  if confirmed and (exists(select 1 from storage.objects where bucket_id='nj-cloud-qa'
    and (name like 'v1/'||p_vault||'/%' or name like 'backup/v1/'||p_vault||'/%'))
    or exists(select 1 from public.nj_cloud_head where vault_id=p_vault)
    or exists(select 1 from public.nj_cloud_operation where vault_id=p_vault)
    or exists(select 1 from nj_cloud_private.object_reservation where vault_id=p_vault)
    or exists(select 1 from nj_cloud_private.backup_point where vault_id=p_vault)
    or exists(select 1 from nj_cloud_private.transfer_ticket where vault_id=p_vault)
    or exists(select 1 from public.nj_cloud_vault where vault_id=p_vault and
      (reserved_bytes<>0 or metadata_bytes<>0 or object_count<>0 or commit_seq<>0 or backup_seq<>0))
    or (r.intent='account' and exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled))) then
      raise exception 'purge evidence inconsistent'; end if;
  return jsonb_build_object('status',case when confirmed then 'purged' else 'fenced' end,
    'request',r.request_id,'vault',r.vault_id,'retiredEpoch',r.retired_epoch,
    'fencedEpoch',r.fenced_epoch,'intent',r.intent);
end $$;
revoke all on function public.nj_purge_lookup(text,text,text) from public,anon,authenticated;
grant execute on function public.nj_purge_lookup(text,text,text) to service_role;
commit;
