-- Disposable QA only. Apply lifecycle_schema_draft after base and backup drafts.
begin;
insert into nj_cloud_private.enrollment(uid,slot) values ('retire-fixture',1),('other-fixture',2);
insert into public.nj_cloud_vault(vault_id,owner_uid) values(repeat('1',32),'retire-fixture');
set local role service_role;
do $$
declare v text:=repeat('1',32); request text:=repeat('2',32); d text:=repeat('a',64);
  receipt jsonb; rejected boolean; charge bigint;
begin
  perform public.nj_cloud_reserve('retire-fixture',v,1,repeat('3',32),29,d,
    jsonb_build_array(jsonb_build_object('index',0,'length',29,'sha256',d)));
  select reserved_bytes into charge from public.nj_cloud_vault where vault_id=v;
  if public.nj_retire_vault_lookup('retire-fixture',v,1,request,'cloud-data')->>'status'<>'absent' then
    raise exception 'expected absent'; end if;
  receipt:=public.nj_retire_vault_begin('retire-fixture',v,1,request,'cloud-data');
  if receipt->>'status'<>'fenced' or receipt->>'fencedEpoch'<>'2' then raise exception 'fence missing'; end if;
  if public.nj_retire_vault_begin('retire-fixture',v,1,request,'cloud-data')<>receipt or
     public.nj_retire_vault_lookup('retire-fixture',v,1,request,'cloud-data')<>receipt then
    raise exception 'receipt not idempotent'; end if;
  if public.nj_cloud_authorize('retire-fixture',v,1) or public.nj_cloud_authorize('retire-fixture',v,2) then
    raise exception 'retired scope authorized'; end if;
  if (select reserved_bytes from public.nj_cloud_vault where vault_id=v)<>charge then
    raise exception 'premature quota release'; end if;
  rejected:=false;
  begin perform public.nj_cloud_finalize('retire-fixture',v,1,repeat('3',32),d);
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'old finalization accepted'; end if;
  rejected:=false;
  begin perform public.nj_backup_history('retire-fixture',v,1);
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'old backup access accepted'; end if;
  rejected:=false;
  begin perform public.nj_retire_vault_lookup('other-fixture',v,1,request,'cloud-data');
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'wrong owner receipt'; end if;
  rejected:=false;
  begin perform public.nj_retire_vault_begin('retire-fixture',v,1,request,'account');
  exception when raise_exception then rejected:=true; end;
  if not rejected then raise exception 'intent changed'; end if;
  rejected:=false;
  begin update public.nj_cloud_vault set active=true where vault_id=v;
  exception when raise_exception then rejected:=true; end;
  if not rejected then raise exception 'reactivation accepted'; end if;
end $$;
reset role;
rollback;
