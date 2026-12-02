import {parseBackupPoint,BackupGatewayCore,type BackupBackend,type BackupDescriptor} from "./backup_gateway.ts";
import {sha256,type IdentityVerifier} from "./gateway_core.ts";
const check=(v:unknown)=>{if(!v)throw Error("fixture assertion");};
const vault="1".repeat(32),point="2".repeat(32),bytes=new Uint8Array(60).fill(7);
async function descriptor(){
  const d=await sha256(bytes);
  return {format:"NJR-BACKUP-POINT-1",vault,epoch:1,point,archiveDigest:d,archiveLength:60,
    ledgerDigest:d,ledgerLength:60,parts:[{file:"journal.njr",index:0,length:60,sha256:d},{file:"cloud-ledger.enc",index:0,length:60,sha256:d}]};
}
Deno.test("canonical descriptor rejects wrong part order or length",async()=>{
  const d=await descriptor(),p=await parseBackupPoint(d);
  check(p.digest===await sha256(new TextEncoder().encode(JSON.stringify(d))));
  for(const bad of [{...d,parts:[...d.parts].reverse()},{...d,archiveLength:61}]){
    let rejected=false;try{await parseBackupPoint(bad);}catch{rejected=true;}check(rejected);
  }
});
Deno.test("unknown upload acknowledgement needs exact readback; corrupt readback rejects",async()=>{
  const d=await descriptor(),p=await parseBackupPoint(d);
  let stored:Uint8Array|undefined,receipts=0,corrupt=false;
  const identity:IdentityVerifier={async verifyIdToken(_token,revoked){
    check(revoked===true);const now=Math.floor(Date.now()/1000);
    return {uid:"fixture",iss:"https://securetoken.google.com/navin-journal",aud:"navin-journal",
      role:"authenticated",email_verified:true,firebase:{sign_in_provider:"google.com"},exp:now+60,auth_time:now};
  }};
  const db:BackupBackend={
    async authorize(){return true;},async consumeRate(){return true;},
    async backupReserve(){return {};},async backupLookup(){return {};},
    async backupGet(){return {descriptor:d,status:"reserved"};},
    async backupFinalize(){return {};},async backupHistory(){return [];},
    async createOnly(path,data){check(path==="backup/v1/"+vault+"/1/"+point+"/part-000");stored=new Uint8Array(data);throw Error("unknown");},
    async readExact(){return corrupt?new Uint8Array(60):new Uint8Array(stored!);},
    async backupReadback(_uid,_p:BackupDescriptor,_ordinal){receipts++;}
  };
  const core=new BackupGatewayCore(identity,db);
  const run=()=>core.upload("Bearer fixture",{vault,epoch:1},point,p.digest,0,new Response(bytes).body);
  await run();check(receipts===1);corrupt=true;
  let rejected=false;try{await run();}catch{rejected=true;}check(rejected&&receipts===1);
});

Deno.test("finalization requires both complete file hashes, not merely matching parts",async()=>{
  const good=await descriptor();
  let current={...good,archiveDigest:"f".repeat(64)},finalized=0,reads=0;
  const identity:IdentityVerifier={async verifyIdToken(){
    const now=Math.floor(Date.now()/1000);
    return {uid:"fixture",iss:"https://securetoken.google.com/navin-journal",aud:"navin-journal",
      role:"authenticated",email_verified:true,firebase:{sign_in_provider:"google.com"},exp:now+60,auth_time:now};
  }};
  const db:BackupBackend={
    async authorize(){return true;},async consumeRate(){return true;},
    async backupReserve(){return {};},async backupLookup(){return {};},
    async backupGet(){return {descriptor:current,status:"reserved"};},
    async backupFinalize(){finalized++;return {status:"verified",sequence:1};},
    async backupHistory(){return [];},async createOnly(){throw Error("unexpected write");},
    async readExact(_path,length){reads++;check(length===bytes.length);return new Uint8Array(bytes);},
    async backupReadback(){throw Error("unexpected receipt");}
  };
  const core=new BackupGatewayCore(identity,db);
  for(const bad of [{...good,archiveDigest:"f".repeat(64)},{...good,ledgerDigest:"e".repeat(64)}]){
    current=bad;let rejected=false;
    try{await core.control("Bearer fixture","finalize",current);}catch{rejected=true;}
    check(rejected&&finalized===0);
  }
  current=good;await core.control("Bearer fixture","finalize",current);
  check(finalized===1&&reads===6);
});
