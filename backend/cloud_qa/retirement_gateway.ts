// Internal R07-F3b boundary. No HTTP/native registration.
import {GatewayRejected,type IdentityVerifier} from "./gateway_core.ts";
import {validateRetirement,type Retirement} from "./purge_worker.ts";
export interface RetirementBackend{
  consumeRate(uid:string,action:string):Promise<boolean>;
  retirementBegin(r:Retirement):Promise<unknown>;
  retirementLookup(r:Retirement):Promise<unknown>;
}
function check(v:unknown):asserts v{if(!v)throw new GatewayRejected();}
export class RetirementGateway{
  constructor(private readonly identity:IdentityVerifier,private readonly db:RetirementBackend){}
  async request(bearer:string,input:unknown){
    check(typeof bearer==="string"&&bearer.length<=8192&&/^Bearer [A-Za-z0-9_.-]+$/.test(bearer));
    const c=await this.identity.verifyIdToken(bearer.slice(7),true),now=Math.floor(Date.now()/1000);
    check(c.iss==="https://securetoken.google.com/navin-journal"&&c.aud==="navin-journal"&&
      c.role==="authenticated"&&c.email_verified===true&&c.firebase?.sign_in_provider==="google.com"&&
      Number.isSafeInteger(c.exp)&&c.exp>now&&Number.isSafeInteger(c.auth_time)&&c.auth_time<=now&&now-c.auth_time<=300);
    check(input!==null&&typeof input==="object"&&!Array.isArray(input));
    const d=input as Record<string,unknown>,fields=["vault","epoch","request","intent","disposition","confirm"];
    check(Object.keys(d).length===fields.length&&fields.every(k=>Object.hasOwn(d,k))&&
      d.disposition==="preserve-local"&&d.confirm===true);
    const r={uid:c.uid,vault:d.vault,epoch:d.epoch,request:d.request,intent:d.intent} as Retirement;
    check(typeof r.vault==="string"&&typeof r.request==="string");validateRetirement(r);
    check(await this.db.consumeRate(r.uid,"lookup"));
    const verify=(raw:unknown)=>{
      check(raw!==null&&typeof raw==="object"&&!Array.isArray(raw));
      const v=raw as Record<string,unknown>;
      check(Object.keys(v).length===6&&v.request===r.request&&v.vault===r.vault&&v.retiredEpoch===r.epoch&&
        v.intent===r.intent&&(v.status==="absent"&&v.fencedEpoch===null||v.status==="fenced"&&v.fencedEpoch===r.epoch+1));
      return v;
    };
    const before=verify(await this.db.retirementLookup(r));
    if(before.status==="fenced")return before;
    try{await this.db.retirementBegin(r);}catch{/* unknown ACK; exact lookup only */}
    const after=verify(await this.db.retirementLookup(r));check(after.status==="fenced");return after;
  }
}
