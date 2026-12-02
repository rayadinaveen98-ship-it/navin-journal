-- Rollback-only fixture; no live provider calls.
begin;
insert into nj_cloud_private.enrollment(uid,slot) values('drain-fixture',1);
insert into public.nj_cloud_vault(vault_id,owner_uid) values(repeat('1',32),'drain-fixture');
set local role service_role;
do $$
declare v text:=repeat('1',32); o text:=repeat('2',32); ticket text:=repeat('3',32); req text:=repeat('4',32);
  p text:='v1/'||v||'/1/'||o||'/part-000'; d text:=repeat('a',64); rejected boolean;
begin
  perform public.nj_cloud_reserve('drain-fixture',v,1,o,29,d,
    jsonb_build_array(jsonb_build_object('index',0,'length',29,'sha256',d)));
  if not public.nj_transfer_begin('drain-fixture',v,1,ticket,p) then raise exception 'admission'; end if;
  perform public.nj_retire_vault_begin('drain-fixture',v,1,req,'cloud-data');
  if public.nj_retire_drain_status('drain-fixture',v,req)->>'status'<>'blocked' then raise exception 'false drain'; end if;
  rejected:=false;
  begin perform public.nj_transfer_begin('drain-fixture',v,1,repeat('5',32),p);
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'late admission'; end if;
  perform public.nj_transfer_finish('drain-fixture',v,1,ticket,p);
  perform public.nj_transfer_finish('drain-fixture',v,1,ticket,p);
  if public.nj_retire_drain_status('drain-fixture',v,req)->>'status'<>'drained' then raise exception 'drain not confirmed'; end if;
  if (select reserved_bytes from public.nj_cloud_vault where vault_id=v)<>58 then raise exception 'premature quota release'; end if;
end $$;
reset role;
rollback;
