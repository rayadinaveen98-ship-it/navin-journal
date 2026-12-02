import {CloudPurgeWorker,validatePurgePaths,type Retirement,type PurgePort} from "./purge_worker.ts";
function check(v:unknown){if(!v)throw Error("fixture assertion");}
const r:Retirement={uid:"fixture",vault:"1".repeat(32),epoch:1,request:"2".repeat(32),intent:"account"};
const path="v1/"+r.vault+"/1/"+"3".repeat(32)+"/part-000";
Deno.test("drain, exact scoped removal, independent purge and identity order",async()=>{
  let pending=1,paths=[path],purged=false,identity=true,removed=0,recorded=false;
  const receipt=()=>({status:purged?"purged":"fenced",request:r.request,vault:r.vault,retiredEpoch:1,fencedEpoch:2,intent:r.intent});
  const db:PurgePort={
    async drain(){return {status:pending?"blocked":"drained",pending,request:r.request,vault:r.vault,retiredEpoch:1};},
    async inventory(){return paths;},
    async remove(_r,p){check(p.length===1&&p[0]===path);removed++;paths=[];},
    async finishPurge(){purged=true;throw Error("lost ACK");},
    async lookupPurge(){return receipt();},
    async identityReceipt(_r,record){if(record){check(purged&&!identity);recorded=true;throw Error('lost ACK');}return {...receipt(),status:recorded?'identity-deleted':'purged'};}
  };
  const worker=new CloudPurgeWorker(db,{async exists(){return identity;},async revoke(){check(purged);},
    async delete(){identity=false;throw Error("lost ACK");}});
  check(await worker.step(r)==="blocked"&&removed===0);
  check(await worker.deleteAppIdentity(r)==="blocked");
  pending=0;check(await worker.step(r)==="progress"&&removed===1&&!purged);
  check(await worker.step(r)==="purged");
  check(await worker.deleteAppIdentity(r)==="deleted");
});
Deno.test("wrong vault and malformed paths are never accepted",()=>{
  for(const raw of [["v1/"+"4".repeat(32)+"/1/"+"3".repeat(32)+"/part-000"],[path,path],[path+"/extra"]]){
    let rejected=false;try{validatePurgePaths(r,raw);}catch{rejected=true;}check(rejected);
  }
});
