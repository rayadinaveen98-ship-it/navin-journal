-- R07-F2a REVIEW DRAFT. Apply after lifecycle_schema_draft, disposable QA only.
-- Persist physical write admission before Storage I/O. No timeout expiry,
-- automatic settlement of uncertain writes, deletion, or quota release.
begin;
create table nj_cloud_private.transfer_ticket (
  vault_id text not null references public.nj_cloud_vault(vault_id),
  epoch integer not null check(epoch>0),
  ticket text not null unique check(ticket ~ '^[0-9a-f]{32}$'),
  owner_uid text not null references nj_cloud_private.enrollment(uid),
  path text not null check(length(path) between 1 and 180),
  started_at timestamptz not null default clock_timestamp(),
  finished_at timestamptz,
  primary key(vault_id,epoch,ticket)
);
alter table nj_cloud_private.transfer_ticket enable row level security;
revoke all on nj_cloud_private.transfer_ticket from public,anon,authenticated,service_role;
grant select,insert on nj_cloud_private.transfer_ticket to service_role;
grant update(finished_at) on nj_cloud_private.transfer_ticket to service_role;
create function public.nj_transfer_begin(p_uid text,p_vault text,p_epoch integer,p_ticket text,p_path text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; o nj_cloud_private.object_reservation%rowtype;
  b nj_cloud_private.backup_point%rowtype; fields text[]; ordinal integer;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501'; end if;
  if coalesce(p_ticket,'') !~ '^[0-9a-f]{32}$' or p_path is null then raise exception 'invalid ticket'; end if;
  fields:=string_to_array(p_path,'/');
  if p_path ~ '^v1/[a-f0-9]{32}/[1-9][0-9]{0,9}/[a-f0-9]{32}/(manifest|part-00[0-9]|part-01[0-2])$'
    and fields[2]=p_vault and fields[3]=p_epoch::text then
    select * into o from nj_cloud_private.object_reservation where vault_id=p_vault and epoch=p_epoch and object_id=fields[4];
    if not found then raise exception 'reservation missing'; end if;
    if fields[5]<>'manifest' then
      ordinal:=substring(fields[5] from 6)::integer;
      if ordinal>=jsonb_array_length(o.parts) then raise exception 'part missing'; end if;
    end if;
  elsif p_path ~ '^backup/v1/[a-f0-9]{32}/[1-9][0-9]{0,9}/[a-f0-9]{32}/part-0(0[0-9]|1[0-9]|2[0-5])$'
    and fields[3]=p_vault and fields[4]=p_epoch::text then
    select * into b from nj_cloud_private.backup_point where vault_id=p_vault and epoch=p_epoch and point_id=fields[5];
    if not found or b.sequence is not null then raise exception 'reservation missing or immutable'; end if;
    ordinal:=substring(fields[6] from 6)::integer;
    if ordinal>=jsonb_array_length(b.descriptor->'parts') then raise exception 'part missing'; end if;
  else raise exception 'path mismatch'; end if;
  if (select count(*) from nj_cloud_private.transfer_ticket where vault_id=p_vault)>=4096 or
     (select count(*) from nj_cloud_private.transfer_ticket where vault_id=p_vault and finished_at is null)>=16 then
    raise exception 'transfer capacity'; end if;
  -- Duplicate ticket never authorizes another physical write.
  insert into nj_cloud_private.transfer_ticket(vault_id,epoch,ticket,owner_uid,path)
    values(p_vault,p_epoch,p_ticket,p_uid,p_path);
  return true;
end $$;
revoke all on function public.nj_transfer_begin(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_transfer_begin(text,text,integer,text,text) to service_role;

-- A trusted worker may settle its exact completed write AFTER retirement.
-- Never use an expired timer, absence check or user-supplied claim.
create function public.nj_transfer_finish(p_uid text,p_vault text,p_epoch integer,p_ticket text,p_path text)
returns boolean language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; t nj_cloud_private.transfer_ticket%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid then raise exception 'transfer unavailable' using errcode='42501'; end if;
  select * into t from nj_cloud_private.transfer_ticket where vault_id=p_vault and epoch=p_epoch and ticket=p_ticket;
  if not found or t.owner_uid is distinct from p_uid or t.path is distinct from p_path then raise exception 'ticket mismatch'; end if;
  update nj_cloud_private.transfer_ticket set finished_at=clock_timestamp()
    where vault_id=p_vault and epoch=p_epoch and ticket=p_ticket and finished_at is null;
  return true;
end $$;
revoke all on function public.nj_transfer_finish(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_transfer_finish(text,text,integer,text,text) to service_role;

-- Drain evidence is a prerequisite, NOT storage absence or purge proof.
-- All physical writers must use the admission protocol; old binaries,
-- signed URLs, direct provider credentials and other workers are gates.
create function public.nj_retire_drain_status(p_uid text,p_vault text,p_request text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; r nj_cloud_private.vault_retirement%rowtype; pending bigint;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid then raise exception 'lifecycle unavailable' using errcode='42501'; end if;
  select * into r from nj_cloud_private.vault_retirement where vault_id=p_vault;
  if not found or r.request_id is distinct from p_request or v.active or v.epoch is distinct from r.fenced_epoch then
    raise exception 'retirement mismatch'; end if;
  select count(*) into pending from nj_cloud_private.transfer_ticket where vault_id=p_vault and finished_at is null;
  return jsonb_build_object('status',case when pending=0 then 'drained' else 'blocked' end,
    'request',r.request_id,'vault',r.vault_id,'retiredEpoch',r.retired_epoch,'pending',pending);
end $$;
revoke all on function public.nj_retire_drain_status(text,text,text) from public,anon,authenticated;
grant execute on function public.nj_retire_drain_status(text,text,text) to service_role;
commit;
