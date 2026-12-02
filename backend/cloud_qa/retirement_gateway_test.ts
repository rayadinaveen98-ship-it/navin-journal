import {RetirementGateway} from "./retirement_gateway.ts";
import {type Retirement} from "./purge_worker.ts";
const now=Math.floor(Date.now()/1000),vault="1".repeat(32),request="2".repeat(32);
Deno.test("fresh auth required; exact retirement lookup reconciles lost acknowledgement",async()=>{
  let recent=false,fenced=false,calls=0;
  const result=(r:Retirement)=>({status:fenced?"fenced":"absent",request:r.request,vault:r.vault,
    retiredEpoch:r.epoch,fencedEpoch:fenced?r.epoch+1:null,intent:r.intent});
  const gateway=new RetirementGateway({async verifyIdToken(){return {uid:"fixture",
    iss:"https://securetoken.google.com/navin-journal",aud:"navin-journal",role:"authenticated",
    email_verified:true,firebase:{sign_in_provider:"google.com"},exp:now+600,auth_time:now-(recent?1:600)};}},
    {async consumeRate(){return true;},async retirementLookup(r){return result(r);},
      async retirementBegin(){calls++;fenced=true;throw Error("unknown");}});
  const input={vault,epoch:1,request,intent:"cloud-data",disposition:"preserve-local",confirm:true};
  let rejected=false;try{await gateway.request("Bearer fixture",input);}catch{rejected=true;}
  // Read through a function so TypeScript does not narrow the mutable
  // counter across the awaited callback invocation below.
  const callCount=()=>calls;
  if(!rejected||callCount()!==0)throw Error("stale authentication accepted");
  recent=true;
  if((await gateway.request("Bearer fixture",input)).status!=="fenced"||callCount()!==1)throw Error("reconciliation failed");
});
