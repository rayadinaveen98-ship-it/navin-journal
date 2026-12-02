-- Dedicated disposable DB only, after schema_draft.sql. Roll back all rows.
begin;
insert into nj_cloud_private.enrollment(uid,slot) values ('receipt-fixture',1);
insert into public.nj_cloud_vault(vault_id,owner_uid) values ('11111111111111111111111111111111','receipt-fixture');
set local role service_role;
do $$
declare v text:='11111111111111111111111111111111'; o text:=repeat('2',32); d text:=repeat('a',64);
begin
 perform public.nj_cloud_reserve('receipt-fixture',v,1,o,29,d,
  jsonb_build_array(jsonb_build_object('index',0,'length',29,'sha256',d)));
 if public.nj_cloud_finalize('receipt-fixture',v,1,o,d)->>'status'<>'incomplete' then raise exception 'premature finalize'; end if;
 perform public.nj_cloud_readback('receipt-fixture',v,1,o,0,29,d);
 perform public.nj_cloud_readback('receipt-fixture',v,1,o,0,29,d);
 if public.nj_cloud_finalize('receipt-fixture',v,1,o,d)->>'status'<>'incomplete' then raise exception 'duplicate receipt counted'; end if;
 perform public.nj_cloud_readback('receipt-fixture',v,1,o,-1,29,d);
 if public.nj_cloud_finalize('receipt-fixture',v,1,o,d)->>'status'<>'verified' then raise exception 'complete receipt rejected'; end if;
 for i in 1..60 loop
  if not public.nj_cloud_consume_rate('receipt-fixture','upload') then raise exception 'budget rejected early'; end if;
 end loop;
 if public.nj_cloud_consume_rate('receipt-fixture','upload') then raise exception 'minute cap bypass'; end if;
end $$;
reset role;
rollback;
