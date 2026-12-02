-- R07-F3b service-only identity receipt. After purge_schema_draft.
-- Trusted worker confirms exact Firebase UID absence, not a failed login.
begin;
create table nj_cloud_private.identity_deletion_receipt(
  vault_id text primary key references nj_cloud_private.purge_receipt(vault_id),
  request_id text not null unique,
  completed_at timestamptz not null default clock_timestamp()
);
alter table nj_cloud_private.identity_deletion_receipt enable row level security;
revoke all on nj_cloud_private.identity_deletion_receipt from public,anon,authenticated,service_role;
grant select,insert on nj_cloud_private.identity_deletion_receipt to service_role;
create function public.nj_identity_deletion_receipt(p_uid text,p_vault text,p_request text,p_record boolean)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare r nj_cloud_private.vault_retirement%rowtype; p jsonb; done boolean;
begin
  r:=nj_cloud_private.purge_guard(p_uid,p_vault,p_request);
  p:=public.nj_purge_lookup(p_uid,p_vault,p_request);
  if r.intent<>'account' or p->>'status'<>'purged' or p_record is null then raise exception 'identity disposition unavailable'; end if;
  if p_record then
    insert into nj_cloud_private.identity_deletion_receipt(vault_id,request_id) values(p_vault,p_request)
      on conflict(vault_id) do nothing;
  end if;
  select exists(select 1 from nj_cloud_private.identity_deletion_receipt where vault_id=p_vault and request_id=p_request) into done;
  return jsonb_build_object('status',case when done then 'identity-deleted' else 'purged' end,
    'request',r.request_id,'vault',r.vault_id,'retiredEpoch',r.retired_epoch,
    'fencedEpoch',r.fenced_epoch,'intent',r.intent);
end $$;
revoke all on function public.nj_identity_deletion_receipt(text,text,text,boolean) from public,anon,authenticated;
grant execute on function public.nj_identity_deletion_receipt(text,text,text,boolean) to service_role;
commit;
