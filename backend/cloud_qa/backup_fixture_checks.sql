-- Disposable database only. Run after schema_draft.sql and backup_schema_draft.sql.
begin;
insert into nj_cloud_private.enrollment(uid,slot) values ('backup-fixture',1),('other-fixture',2);
insert into public.nj_cloud_vault(vault_id,owner_uid) values (repeat('1',32),'backup-fixture');
set local role service_role;
do $$
declare v text:=repeat('1',32); p text:=repeat('2',32); d text:=repeat('a',64);
  descriptor jsonb; charged bigint; rejected boolean;
begin
  descriptor:=jsonb_build_object('format','NJR-BACKUP-POINT-1','vault',v,'epoch',1,'point',p,
    'archiveDigest',d,'archiveLength',100,'ledgerDigest',d,'ledgerLength',60,
    'parts',jsonb_build_array(jsonb_build_object('file','journal.njr','index',0,'length',100,'sha256',d),
      jsonb_build_object('file','cloud-ledger.enc','index',0,'length',60,'sha256',d)));
  if public.nj_backup_lookup('backup-fixture',v,1,p,d,160)->>'status'<>'absent' then raise exception 'absence'; end if;
  if public.nj_backup_reserve('backup-fixture',v,1,p,d,descriptor)->>'status'<>'reserved' then raise exception 'reserve'; end if;
  select reserved_bytes into charged from public.nj_cloud_vault where vault_id=v;
  perform public.nj_backup_reserve('backup-fixture',v,1,p,d,descriptor);
  if (select reserved_bytes from public.nj_cloud_vault where vault_id=v)<>charged then raise exception 'double charge'; end if;
  if public.nj_backup_finalize('backup-fixture',v,1,p,d)->>'status'<>'incomplete' then raise exception 'early finalize'; end if;
  perform public.nj_backup_readback('backup-fixture',v,1,p,d,0,100,d);
  perform public.nj_backup_readback('backup-fixture',v,1,p,d,0,100,d);
  if public.nj_backup_finalize('backup-fixture',v,1,p,d)->>'status'<>'incomplete' then raise exception 'duplicate receipt'; end if;
  if jsonb_array_length(public.nj_backup_history('backup-fixture',v,1))<>0 then raise exception 'unverified history'; end if;
  perform public.nj_backup_readback('backup-fixture',v,1,p,d,1,60,d);
  if public.nj_backup_finalize('backup-fixture',v,1,p,d)->>'sequence'<>'1' then raise exception 'finalize'; end if;
  if public.nj_backup_finalize('backup-fixture',v,1,p,d)->>'sequence'<>'1' then raise exception 'duplicate publication'; end if;
  if public.nj_backup_lookup('backup-fixture',v,1,p,d,160)->>'status'<>'verified' then raise exception 'lookup'; end if;
  rejected:=false;
  begin perform public.nj_backup_lookup('other-fixture',v,1,p,d,160);
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'wrong owner'; end if;
  rejected:=false;
  begin perform public.nj_backup_lookup('backup-fixture',v,2,p,d,160);
  exception when insufficient_privilege then rejected:=true; end;
  if not rejected then raise exception 'wrong epoch'; end if;
  -- Synthetic remaining capacity for boundary check only.
  update public.nj_cloud_vault set reserved_bytes=104857600 where vault_id=v;
  descriptor:=jsonb_set(descriptor,'{point}',to_jsonb(repeat('3',32)));
  if public.nj_backup_reserve('backup-fixture',v,1,repeat('3',32),d,descriptor)->>'status'<>'quota' then raise exception 'quota'; end if;
  if jsonb_array_length(public.nj_backup_history('backup-fixture',v,1))<>1 then raise exception 'prior backup lost'; end if;
end $$;
reset role;
rollback;
