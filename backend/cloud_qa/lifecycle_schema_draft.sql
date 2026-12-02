-- R07-F1 REVIEW DRAFT. After schema_draft and backup_schema_draft.
-- No live deployment. A fence is NOT a deletion receipt.
-- Privileged lifecycle worker only: verified recent user authentication,
-- explicit scoped approval and rate limit MUST precede retirement.
begin;
create table nj_cloud_private.vault_retirement (
  vault_id text primary key references public.nj_cloud_vault(vault_id),
  request_id text not null unique check(request_id ~ '^[0-9a-f]{32}$'),
  owner_uid text not null references nj_cloud_private.enrollment(uid),
  retired_epoch integer not null check(retired_epoch between 1 and 2147483646),
  fenced_epoch integer not null check(fenced_epoch=retired_epoch+1),
  intent text not null check(intent in ('cloud-data','account')),
  frozen_at timestamptz not null default clock_timestamp()
);
alter table nj_cloud_private.vault_retirement enable row level security;
revoke all on nj_cloud_private.vault_retirement from public,anon,authenticated,service_role;
grant select,insert on nj_cloud_private.vault_retirement to service_role;
-- Preserve the inactive namespace and ownership row. No reactivation,
-- old-epoch writes, replacement owner or implicit quota release.
create function nj_cloud_private.guard_retired_vault() returns trigger
language plpgsql security invoker set search_path='' as $$
declare r nj_cloud_private.vault_retirement%rowtype;
begin
  select * into r from nj_cloud_private.vault_retirement where vault_id=old.vault_id;
  if found then
    if tg_op='DELETE' then raise exception 'retired namespace retained'; end if;
    if new.vault_id is distinct from old.vault_id or new.owner_uid is distinct from r.owner_uid
      or new.active or new.epoch is distinct from r.fenced_epoch then
      raise exception 'retired namespace cannot be reactivated';
    end if;
  end if;
  if tg_op='DELETE' then return old; end if;
  return new;
end $$;
revoke all on function nj_cloud_private.guard_retired_vault() from public,anon,authenticated;
grant execute on function nj_cloud_private.guard_retired_vault() to service_role;
create trigger nj_retired_vault_guard before update or delete on public.nj_cloud_vault
for each row execute function nj_cloud_private.guard_retired_vault();

-- Same serialization lock as commits, backup reservation, receipts.
-- Even identical requests never change a retired epoch twice.
-- Recent auth must come from verified Firebase auth_time, not token
-- refresh time or client JSON. This RPC is deliberately not routed.
create function public.nj_retire_vault_begin(p_uid text,p_vault text,p_epoch integer,
  p_request text,p_intent text) returns jsonb
language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; r nj_cloud_private.vault_retirement%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid then
    raise exception 'lifecycle unavailable' using errcode='42501'; end if;
  if coalesce(p_request,'') !~ '^[0-9a-f]{32}$' or p_intent is null or p_intent not in ('cloud-data','account')
    or p_epoch is null or p_epoch not between 1 and 2147483646 then raise exception 'invalid retirement'; end if;
  select * into r from nj_cloud_private.vault_retirement where vault_id=p_vault;
  if found then
    if r.owner_uid is distinct from p_uid or r.request_id is distinct from p_request or
       r.retired_epoch is distinct from p_epoch or r.intent is distinct from p_intent or
       v.active or v.epoch is distinct from r.fenced_epoch then raise exception 'retirement mismatch'; end if;
    return jsonb_build_object('status','fenced','request',r.request_id,'vault',r.vault_id,
      'retiredEpoch',r.retired_epoch,'fencedEpoch',r.fenced_epoch,'intent',r.intent);
  end if;
  if not v.active or v.epoch is distinct from p_epoch or
    not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'lifecycle unavailable' using errcode='42501'; end if;
  insert into nj_cloud_private.vault_retirement(vault_id,request_id,owner_uid,retired_epoch,fenced_epoch,intent)
    values(p_vault,p_request,p_uid,p_epoch,p_epoch+1,p_intent);
  update public.nj_cloud_vault set active=false,epoch=p_epoch+1 where vault_id=p_vault;
  -- Do not touch quota, content, objects, or backup rows here.
  return jsonb_build_object('status','fenced','request',p_request,'vault',p_vault,
    'retiredEpoch',p_epoch,'fencedEpoch',p_epoch+1,'intent',p_intent);
end $$;
revoke all on function public.nj_retire_vault_begin(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_retire_vault_begin(text,text,integer,text,text) to service_role;

-- Separate authorized read after an unknown ACK. Inactive vaults cannot
-- use ordinary cloud authorization, so future lifecycle gateway must
-- independently verify identity and exact approved intent.
create function public.nj_retire_vault_lookup(p_uid text,p_vault text,p_epoch integer,p_request text,p_intent text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; r nj_cloud_private.vault_retirement%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid then
    raise exception 'lifecycle unavailable' using errcode='42501'; end if;
  if coalesce(p_request,'') !~ '^[0-9a-f]{32}$' or p_intent is null or p_intent not in ('cloud-data','account')
    or p_epoch is null or p_epoch not between 1 and 2147483646 then raise exception 'invalid retirement'; end if;
  select * into r from nj_cloud_private.vault_retirement where vault_id=p_vault;
  if not found then
    if not v.active or v.epoch is distinct from p_epoch then raise exception 'retirement uncertain'; end if;
    return jsonb_build_object('status','absent','request',p_request,'vault',p_vault,
      'retiredEpoch',p_epoch,'fencedEpoch',null,'intent',p_intent);
  end if;
  if r.owner_uid is distinct from p_uid or r.request_id is distinct from p_request or
    r.retired_epoch is distinct from p_epoch or r.intent is distinct from p_intent or
    v.active or v.epoch is distinct from r.fenced_epoch then raise exception 'retirement mismatch'; end if;
  return jsonb_build_object('status','fenced','request',r.request_id,'vault',r.vault_id,
    'retiredEpoch',r.retired_epoch,'fencedEpoch',r.fenced_epoch,'intent',r.intent);
end $$;
revoke all on function public.nj_retire_vault_lookup(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_retire_vault_lookup(text,text,integer,text,text) to service_role;
commit;
