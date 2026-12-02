-- R07-C1 REVIEW DRAFT. Not a migration. Dedicated empty QA project only.
-- Do not execute against an existing project. No live deployment approved.
-- All writes are trusted gateway only, not direct from Firebase clients.
begin;
create schema nj_cloud_private;
revoke all on schema nj_cloud_private from public, anon, authenticated;
grant usage on schema nj_cloud_private to service_role;

create table nj_cloud_private.enrollment (
  uid text primary key check (length(uid) between 1 and 128),
  enabled boolean not null default true,
  slot smallint unique not null check (slot between 1 and 5)
);
create table public.nj_cloud_vault (
  vault_id text primary key check (vault_id ~ '^[0-9a-f]{32}$'),
  owner_uid text not null unique references nj_cloud_private.enrollment(uid),
  epoch integer not null default 1 check (epoch > 0),
  active boolean not null default true,
  commit_seq bigint not null default 0 check (commit_seq between 0 and 9007199254740991),
  reserved_bytes bigint not null default 0,
  metadata_bytes bigint not null default 0,
  object_count integer not null default 0 check (object_count between 0 and 256),
  check (reserved_bytes >= 0 and metadata_bytes between 0 and 16777216
    and reserved_bytes + metadata_bytes <= 104857600)
);
create table nj_cloud_private.object_reservation (
  vault_id text not null references public.nj_cloud_vault(vault_id),
  epoch integer not null check (epoch > 0),
  object_id text not null check (object_id ~ '^[0-9a-f]{32}$'),
  manifest_length integer not null check (manifest_length between 29 and 8192),
  manifest_digest text not null check (manifest_digest ~ '^[0-9a-f]{64}$'),
  cipher_bytes integer not null check (cipher_bytes between 58 and 52437364),
  -- Part lengths/digests are validated by the trusted gateway before reservation.
  parts jsonb not null check (jsonb_typeof(parts) = 'array'),
  verified boolean not null default false,
  primary key (vault_id, epoch, object_id)
);
create table public.nj_cloud_head (
  vault_id text not null references public.nj_cloud_vault(vault_id),
  epoch integer not null check (epoch > 0),
  target_id text not null check (target_id ~ '^[0-9a-f]{32}$'),
  revision integer not null check (revision between 1 and 2147483647),
  operation_id text not null check (operation_id ~ '^[0-9a-f]{32}$'),
  primary key (vault_id, epoch, target_id)
);
create table public.nj_cloud_operation (
  vault_id text not null references public.nj_cloud_vault(vault_id),
  epoch integer not null check (epoch > 0),
  operation_id text not null check (operation_id ~ '^[0-9a-f]{32}$'),
  target_id text not null check (target_id ~ '^[0-9a-f]{32}$'),
  base_revision integer not null check (base_revision between 0 and 2147483646),
  revision integer not null check (revision = base_revision + 1),
  commit_seq bigint not null check (commit_seq between 1 and 9007199254740991),
  digest text not null check (digest ~ '^[0-9a-f]{64}$'),
  header jsonb not null,
  ciphertext bytea not null check (octet_length(ciphertext) between 29 and 262172),
  primary key (vault_id, epoch, operation_id),
  unique(vault_id, epoch, target_id, revision),
  unique(vault_id, epoch, commit_seq),
  check (octet_length(header::text) <= 16384)
);
alter table nj_cloud_private.enrollment enable row level security;
alter table nj_cloud_private.object_reservation enable row level security;
alter table public.nj_cloud_vault enable row level security;
alter table public.nj_cloud_head enable row level security;
alter table public.nj_cloud_operation enable row level security;
revoke all on all tables in schema nj_cloud_private from public, anon, authenticated;
revoke all on public.nj_cloud_vault, public.nj_cloud_head, public.nj_cloud_operation from public, anon, authenticated;
-- No authenticated direct SQL writes. Service role is never in the APK.
grant select on public.nj_cloud_vault, public.nj_cloud_head, public.nj_cloud_operation to authenticated;
grant select, insert, update on public.nj_cloud_vault, public.nj_cloud_head, public.nj_cloud_operation to service_role;
grant select, insert, update on all tables in schema nj_cloud_private to service_role;

-- Exact Firebase project and Google sign-in, not auth.uid() (Firebase UID
-- is text, not necessarily UUID). Gateway also verifies token/revocation.
create function public.nj_cloud_firebase_uid() returns text
language sql stable security invoker set search_path = '' as $$
  select case when auth.jwt()->>'iss' = 'https://securetoken.google.com/navin-journal'
    and auth.jwt()->>'aud' = 'navin-journal'
    and auth.jwt()->>'role' = 'authenticated'
    and auth.jwt()->'firebase'->>'sign_in_provider' = 'google.com'
    and auth.jwt()->'email_verified' = 'true'::jsonb
    and length(auth.jwt()->>'sub') between 1 and 128
    then auth.jwt()->>'sub' else null end
$$;
revoke all on function public.nj_cloud_firebase_uid() from public, anon;
grant execute on function public.nj_cloud_firebase_uid() to authenticated, service_role;

-- Enrollment can be revoked independently of the short-lived JWT. Private
-- table is not exposed. This narrowly scoped definer only checks own JWT
-- against the enrollment table; it cannot mutate or return other records.
create function nj_cloud_private.enrolled() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists(select 1 from nj_cloud_private.enrollment e
    where e.uid = public.nj_cloud_firebase_uid() and e.enabled)
$$;
revoke all on function nj_cloud_private.enrolled() from public, anon;
grant usage on schema nj_cloud_private to authenticated;
grant execute on function nj_cloud_private.enrolled() to authenticated;
-- No table rights granted via schema USAGE; private schema must not be
-- exposed in Data API. Revoke CREATE for client roles.
create policy nj_vault_read on public.nj_cloud_vault for select to authenticated
  using (active and owner_uid = (select public.nj_cloud_firebase_uid())
    and (select nj_cloud_private.enrolled()));
create policy nj_head_read on public.nj_cloud_head for select to authenticated
  using (exists(select 1 from public.nj_cloud_vault v
    where v.vault_id = nj_cloud_head.vault_id and v.epoch = nj_cloud_head.epoch));
create policy nj_operation_read on public.nj_cloud_operation for select to authenticated
  using (exists(select 1 from public.nj_cloud_vault v
    where v.vault_id = nj_cloud_operation.vault_id and v.epoch = nj_cloud_operation.epoch));

-- Storage bucket intentionally has NO client policies yet. All transfers
-- via verified gateway with exact reserved object path and bounded body.
-- Create via Storage API/dashboard later, private, limit 4194304 bytes.
-- No SQL modifications of storage.objects or direct signed upload grants.

-- Service-only atomic reservation. Counts staged and verified bytes until
-- verified deletion; no timeout auto-release. Same reservation is idempotent.
create function public.nj_cloud_reserve(
  p_uid text,p_vault text,p_epoch integer,p_object text,
  p_manifest_length integer,p_manifest_digest text,p_parts jsonb
) returns jsonb language plpgsql security invoker set search_path = '' as $$
declare
  v public.nj_cloud_vault%rowtype;
  old nj_cloud_private.object_reservation%rowtype;
  row_data jsonb; n integer; part_len integer; total bigint; part_count integer;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501';
  end if;
  if p_object is null or p_object !~ '^[0-9a-f]{32}$' or p_manifest_length is null
    or p_manifest_length not between 29 and 8192 or p_manifest_digest is null
    or p_manifest_digest !~ '^[0-9a-f]{64}$' or jsonb_typeof(p_parts) is distinct from 'array' then
    raise exception 'invalid reservation';
  end if;
  part_count := jsonb_array_length(p_parts);
  if part_count not between 1 and 13 or octet_length(p_parts::text)>8192 then raise exception 'invalid parts'; end if;
  total := p_manifest_length;
  for n in 0..part_count-1 loop
    row_data:=p_parts->n;
    if jsonb_typeof(row_data) is distinct from 'object' or
      (select count(*) from jsonb_object_keys(row_data))<>3 or
      row_data->'index' is distinct from to_jsonb(n) or
      jsonb_typeof(row_data->'length') is distinct from 'number' or
      coalesce(row_data->>'length','') !~ '^[0-9]{1,7}$' or
      coalesce(row_data->>'sha256','') !~ '^[0-9a-f]{64}$' then raise exception 'invalid part'; end if;
    part_len:=(row_data->>'length')::integer;
    if part_len not between 29 and 4194304 or (n<part_count-1 and part_len<>4194304) then
      raise exception 'invalid part size';
    end if;
    total:=total+part_len;
  end loop;
  if total-p_manifest_length-28*part_count not between 1 and 52428800 then raise exception 'invalid object size'; end if;
  select * into old from nj_cloud_private.object_reservation
    where vault_id=p_vault and epoch=p_epoch and object_id=p_object;
  if found then
    if old.manifest_length<>p_manifest_length or old.manifest_digest<>p_manifest_digest or old.parts<>p_parts then
      raise exception 'reservation mismatch';
    end if;
    return jsonb_build_object('status','reserved','verified',old.verified);
  end if;
  if v.object_count>=256 or v.reserved_bytes+v.metadata_bytes+total>104857600 then return jsonb_build_object('status','quota'); end if;
  insert into nj_cloud_private.object_reservation(vault_id,epoch,object_id,manifest_length,manifest_digest,cipher_bytes,parts)
    values(p_vault,p_epoch,p_object,p_manifest_length,p_manifest_digest,total,p_parts);
  update public.nj_cloud_vault set reserved_bytes=reserved_bytes+total, object_count=object_count+1 where vault_id=p_vault;
  return jsonb_build_object('status','reserved','verified',false);
end $$;
revoke all on function public.nj_cloud_reserve(text,text,integer,text,integer,text,jsonb) from public,anon,authenticated;
grant execute on function public.nj_cloud_reserve(text,text,integer,text,integer,text,jsonb) to service_role;

-- Only after trusted gateway reads every reserved object byte back and
-- matches exact digest/size. SQL cannot prove that external I/O occurred.
create function public.nj_cloud_mark_verified(p_uid text,p_vault text,p_epoch integer,p_object text,p_manifest_digest text)
returns void language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501';
  end if;
  update nj_cloud_private.object_reservation set verified=true
    where vault_id=p_vault and epoch=p_epoch and object_id=p_object and manifest_digest=p_manifest_digest;
  if not found then raise exception 'reservation missing'; end if;
end $$;
revoke all on function public.nj_cloud_mark_verified(text,text,integer,text,text) from public,anon,authenticated;
grant execute on function public.nj_cloud_mark_verified(text,text,integer,text,text) to service_role;

-- Gateway validates exact canonical Dart wire header + digest before call.
-- Database enforces ownership, namespace, exact duplicate replay, verified
-- object references and serialized target revision compare-and-swap.
create function public.nj_cloud_commit(p_uid text,p_vault text,p_epoch integer,p_operation text,
  p_target text,p_base integer,p_digest text,p_header jsonb,p_ciphertext bytea)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare
  v public.nj_cloud_vault%rowtype;
  old public.nj_cloud_operation%rowtype;
  rev integer; seq bigint; ref jsonb; prev text := ''; oid text; charge bigint;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501';
  end if;
  if p_base is null or p_base not between 0 and 2147483646 or
    coalesce(p_operation,'') !~ '^[0-9a-f]{32}$' or coalesce(p_target,'') !~ '^[0-9a-f]{32}$' or
    coalesce(p_digest,'') !~ '^[0-9a-f]{64}$' or
    octet_length(p_ciphertext) is null or octet_length(p_ciphertext) not between 29 and 262172 or
    jsonb_typeof(p_header) is distinct from 'object' or octet_length(p_header::text)>16384 or
    (select count(*) from jsonb_object_keys(p_header))<>7 or
    p_header->>'format' is distinct from 'NJR-CLOUD-OP-1' or
    p_header->>'vault' is distinct from p_vault or p_header->'epoch' is distinct from to_jsonb(p_epoch) or
    p_header->>'operation' is distinct from p_operation or p_header->>'target' is distinct from p_target or
    p_header->'base' is distinct from to_jsonb(p_base) or
    jsonb_typeof(p_header->'objects') is distinct from 'array' then raise exception 'invalid operation'; end if;
  if jsonb_array_length(p_header->'objects')>32 then raise exception 'invalid references'; end if;
  select * into old from public.nj_cloud_operation where vault_id=p_vault and epoch=p_epoch and operation_id=p_operation;
  if found then
    if old.digest<>p_digest or old.header<>p_header or old.ciphertext<>p_ciphertext then
      raise exception 'operation ID reused';
    end if;
    return jsonb_build_object('status','confirmed','revision',old.revision,'sequence',old.commit_seq,'digest',old.digest);
  end if;
  select revision into rev from public.nj_cloud_head where vault_id=p_vault and epoch=p_epoch and target_id=p_target;
  rev:=coalesce(rev,0);
  if rev<>p_base then return jsonb_build_object('status','conflict','revision',rev); end if;
  for ref in select value from jsonb_array_elements(p_header->'objects') loop
    oid:=ref->>'object';
    if jsonb_typeof(ref) is distinct from 'object' or
      (select count(*) from jsonb_object_keys(ref))<>3 or
      coalesce(oid,'') !~ '^[0-9a-f]{32}$' or oid collate "C" <= prev collate "C" or
      not exists(select 1 from nj_cloud_private.object_reservation o
        where o.vault_id=p_vault and o.epoch=p_epoch and o.object_id=oid and o.verified
        and to_jsonb(o.manifest_length)=ref->'manifestLength' and o.manifest_digest=ref->>'manifestDigest') then
      raise exception 'unverified object reference';
    end if;
    prev:=oid;
  end loop;
  -- Logical byte budget, not a measurement of database physical usage.
  charge:=octet_length(p_ciphertext)+octet_length(p_header::text)+1024;
  if v.commit_seq>=4096 or v.metadata_bytes+charge>16777216 or
    v.reserved_bytes+v.metadata_bytes+charge>104857600 then
    return jsonb_build_object('status','quota');
  end if;
  seq:=v.commit_seq+1;
  insert into public.nj_cloud_operation(vault_id,epoch,operation_id,target_id,base_revision,revision,commit_seq,digest,header,ciphertext)
    values(p_vault,p_epoch,p_operation,p_target,p_base,p_base+1,seq,p_digest,p_header,p_ciphertext);
  insert into public.nj_cloud_head(vault_id,epoch,target_id,revision,operation_id)
    values(p_vault,p_epoch,p_target,p_base+1,p_operation)
    on conflict(vault_id,epoch,target_id) do update set revision=excluded.revision,operation_id=excluded.operation_id;
  update public.nj_cloud_vault set commit_seq=seq,metadata_bytes=metadata_bytes+charge where vault_id=p_vault;
  return jsonb_build_object('status','confirmed','revision',p_base+1,'sequence',seq,'digest',p_digest);
end $$;
revoke all on function public.nj_cloud_commit(text,text,integer,text,text,integer,text,jsonb,bytea) from public,anon,authenticated;
grant execute on function public.nj_cloud_commit(text,text,integer,text,text,integer,text,jsonb,bytea) to service_role;

-- Service-only atomic receipt lookup. Absence + current revision are read
-- under the same vault lock as commit. Retry still needs server CAS.
create function public.nj_cloud_lookup(p_uid text,p_vault text,p_epoch integer,p_operation text,p_target text,p_digest text)
returns jsonb language plpgsql security invoker set search_path='' as $$
declare v public.nj_cloud_vault%rowtype; old public.nj_cloud_operation%rowtype; rev integer;
begin
  select * into v from public.nj_cloud_vault where vault_id=p_vault for update;
  if not found or v.owner_uid is distinct from p_uid or not v.active or v.epoch is distinct from p_epoch
    or not exists(select 1 from nj_cloud_private.enrollment where uid=p_uid and enabled) then
    raise exception 'cloud unavailable' using errcode='42501';
  end if;
  if coalesce(p_operation,'') !~ '^[0-9a-f]{32}$' or coalesce(p_target,'') !~ '^[0-9a-f]{32}$' or
     coalesce(p_digest,'') !~ '^[0-9a-f]{64}$' then raise exception 'invalid lookup'; end if;
  select * into old from public.nj_cloud_operation where vault_id=p_vault and epoch=p_epoch and operation_id=p_operation;
  if found then
    if old.digest<>p_digest or old.target_id<>p_target then raise exception 'operation ID reused'; end if;
    return jsonb_build_object('status','confirmed','revision',old.revision,'sequence',old.commit_seq,'digest',old.digest);
  end if;
  select revision into rev from public.nj_cloud_head where vault_id=p_vault and epoch=p_epoch and target_id=p_target;
  return jsonb_build_object('status','absent','revision',coalesce(rev,0));
end $$;
revoke all on function public.nj_cloud_lookup(text,text,integer,text,text,text) from public,anon,authenticated;
grant execute on function public.nj_cloud_lookup(text,text,integer,text,text,text) to service_role;

commit;
