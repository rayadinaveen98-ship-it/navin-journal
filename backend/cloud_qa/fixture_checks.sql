-- Run ONLY in disposable dedicated QA DB after reviewed schema draft.
-- Synthetic SQL claims are not proof of real Firebase token acceptance.
begin;
insert into nj_cloud_private.enrollment(uid,slot) values ('fixture-a',1),('fixture-b',2);
insert into public.nj_cloud_vault(vault_id,owner_uid) values
 ('11111111111111111111111111111111','fixture-a'),('22222222222222222222222222222222','fixture-b');
set local role authenticated;
select set_config('request.jwt.claims',
 '{"iss":"https://securetoken.google.com/navin-journal","aud":"navin-journal","role":"authenticated","sub":"fixture-a","email_verified":true,"firebase":{"sign_in_provider":"google.com"}}',true);
do $$ begin
 if (select count(*) from public.nj_cloud_vault)<>1 then raise exception 'owner RLS failed'; end if;
 if exists(select 1 from public.nj_cloud_vault where owner_uid='fixture-b') then raise exception 'cross account read'; end if;
 if has_function_privilege(current_user,'public.nj_cloud_commit(text,text,integer,text,text,integer,text,jsonb,bytea)','EXECUTE') then raise exception 'client commit allowed'; end if;
 if has_table_privilege(current_user,'public.nj_cloud_operation','INSERT') then raise exception 'client insert allowed'; end if;
end $$;
select set_config('request.jwt.claims',
 '{"iss":"https://securetoken.google.com/other","aud":"other","role":"authenticated","sub":"fixture-a","email_verified":true,"firebase":{"sign_in_provider":"google.com"}}',true);
do $$ begin
 if exists(select 1 from public.nj_cloud_vault) then raise exception 'foreign issuer read'; end if;
end $$;
reset role;
set local role service_role;
do $$
declare v text:='11111111111111111111111111111111';
 op text:='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'; t text:='bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb';
 h jsonb; result jsonb;
begin
 h:=jsonb_build_object('format','NJR-CLOUD-OP-1','vault',v,'epoch',1,'operation',op,'target',t,'base',0,'objects','[]'::jsonb);
 result:=public.nj_cloud_commit('fixture-a',v,1,op,t,0,repeat('a',64),h,decode(repeat('ab',29),'hex'));
 if result->>'status'<>'confirmed' or result->>'revision'<>'1' then raise exception 'commit failed'; end if;
 if public.nj_cloud_commit('fixture-a',v,1,op,t,0,repeat('a',64),h,decode(repeat('ab',29),'hex'))<>result then raise exception 'idempotency failed'; end if;
 h:=jsonb_set(h,'{operation}',to_jsonb(repeat('c',32)));
 result:=public.nj_cloud_commit('fixture-a',v,1,repeat('c',32),t,0,repeat('c',64),h,decode(repeat('cd',29),'hex'));
 if result->>'status'<>'conflict' or result->>'revision'<>'1' then raise exception 'CAS failed'; end if;
 if (select count(*) from public.nj_cloud_operation where vault_id=v)<>1 then raise exception 'duplicate commit'; end if;
 begin
   perform public.nj_cloud_commit('fixture-b',v,1,repeat('c',32),t,0,repeat('c',64),h,decode(repeat('cd',29),'hex'));
   raise exception 'wrong UID allowed';
 exception when insufficient_privilege then null;
 end;
 result:=public.nj_cloud_reserve('fixture-a',v,1,repeat('d',32),29,repeat('d',64),
   jsonb_build_array(jsonb_build_object('index',0,'length',29,'sha256',repeat('e',64))));
 if result->>'status'<>'reserved' then raise exception 'reservation failed'; end if;
 if (select reserved_bytes from public.nj_cloud_vault where vault_id=v)<>58 then raise exception 'quota accounting failed'; end if;
 perform public.nj_cloud_reserve('fixture-a',v,1,repeat('d',32),29,repeat('d',64),
   jsonb_build_array(jsonb_build_object('index',0,'length',29,'sha256',repeat('e',64))));
 if (select reserved_bytes from public.nj_cloud_vault where vault_id=v)<>58 then raise exception 'duplicate reserve charged'; end if;
end $$;
reset role;
rollback;
