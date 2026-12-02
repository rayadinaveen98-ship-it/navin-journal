// R07-F2b/F3: internal service-only purge and identity lifecycle coordinator.
// No HTTP registration. Caller must authenticate exact persisted retirement
// request and recent interactive user consent BEFORE retirement. For account
// retry, trusted persisted service job is needed after identity disappears.
// Do not use UI flags, generic 404s or provider timeout as proof.
import {GatewayRejected} from "./gateway_core.ts";
export type Retirement={uid:string;vault:string;epoch:number;request:string;intent:"cloud-data"|"account"};
export interface PurgePort {
  drain(r:Retirement):Promise<unknown>;
  inventory(r:Retirement):Promise<unknown>;
  remove(r:Retirement,paths:string[]):Promise<void>;
  finishPurge(r:Retirement):Promise<unknown>;
  lookupPurge(r:Retirement):Promise<unknown>;
  identityReceipt(r:Retirement,record:boolean):Promise<unknown>;
}
export interface IdentityDeletionPort {
  // Firebase Admin only; getUser must classify ONLY auth/user-not-found
  // as absent. Disabled, inaccessible or timeout is not absence.
  exists(uid:string):Promise<boolean>;
  revoke(uid:string):Promise<void>;
  delete(uid:string):Promise<void>;
}
function check(v:unknown):asserts v{if(!v)throw new GatewayRejected();}
export function validateRetirement(r:Retirement){
  check(typeof r.uid==="string"&&r.uid.length>=1&&r.uid.length<=128&&
    /^[a-f0-9]{32}$/.test(r.vault)&&/^[a-f0-9]{32}$/.test(r.request)&&
    Number.isSafeInteger(r.epoch)&&r.epoch>=1&&r.epoch<=2147483646&&
    (r.intent==="cloud-data"||r.intent==="account"));
}
function record(v:unknown,keys:string[]){
  check(v!==null&&typeof v==="object"&&!Array.isArray(v));
  const o=v as Record<string,unknown>;
  check(Object.keys(o).length===keys.length&&keys.every(k=>Object.hasOwn(o,k)));return o;
}
function receipt(r:Retirement,v:unknown){
  const o=record(v,["status","request","vault","retiredEpoch","fencedEpoch","intent"]);
  check(o.request===r.request&&o.vault===r.vault&&o.retiredEpoch===r.epoch&&
    o.fencedEpoch===r.epoch+1&&o.intent===r.intent&&(o.status==="fenced"||o.status==="purged"));
  return o.status;
}
export function validatePurgePaths(r:Retirement,raw:unknown):string[]{
  validateRetirement(r);
  check(Array.isArray(raw)&&raw.length<=100);
  const paths=raw.map(p=>{
    check(typeof p==="string");
    const m=/^(v1|backup\/v1)\/([a-f0-9]{32})\/([1-9][0-9]{0,9})\/([a-f0-9]{32})\/(manifest|part-[0-9]{3})$/.exec(p);
    check(m&&m[2]===r.vault&&Number(m[3])>=1&&Number(m[3])<=r.epoch);
    const part=m[5],n=Number(part.slice(5));
    check(m[1]==="v1"?(part==="manifest"||n<=12):(part!=="manifest"&&n<=25));
    return p;
  });
  check(new Set(paths).size===paths.length);return paths;
}
export class CloudPurgeWorker{
  constructor(private readonly db:PurgePort,private readonly identity?:IdentityDeletionPort){}
  // At most one bounded batch per step. A trusted service job may repeat
  // after checking its durable request. No loops on missing evidence.
  async step(r:Retirement):Promise<"blocked"|"progress"|"purged"|"uncertain">{
    try{
      validateRetirement(r);
      const drain=record(await this.db.drain(r),["status","request","vault","retiredEpoch","pending"]);
      check(drain.request===r.request&&drain.vault===r.vault&&drain.retiredEpoch===r.epoch&&
        typeof drain.pending==="number"&&Number.isSafeInteger(drain.pending)&&drain.pending>=0);
      if(drain.status==="blocked"&&drain.pending>0)return "blocked";
      check(drain.status==="drained"&&drain.pending===0);
      const before=receipt(r,await this.db.lookupPurge(r));
      if(before==="purged")return "purged";
      const paths=validatePurgePaths(r,await this.db.inventory(r));
      if(paths.length){
        await this.db.remove(r,paths);
        // A successful removal response is not the purge receipt.
        return "progress";
      }
      try{await this.db.finishPurge(r);}catch{/* unknown commit outcome */}
      return receipt(r,await this.db.lookupPurge(r))==="purged"?"purged":"uncertain";
    }catch{return "uncertain";}
  }
  async deleteAppIdentity(r:Retirement):Promise<"deleted"|"blocked"|"uncertain">{
    try{
      validateRetirement(r);
      if(r.intent!=="account"||!this.identity||receipt(r,await this.db.lookupPurge(r))!=="purged")return "blocked";
      // Purge transaction has disabled enrollment. Revocation and identity
      // deletion must not run until that independently checked receipt.
      if(await this.identity.exists(r.uid)){
        await this.identity.revoke(r.uid);
        try{await this.identity.delete(r.uid);}catch{/* reconcile exact UID */}
      }
      if(await this.identity.exists(r.uid))return "uncertain";
      try{await this.db.identityReceipt(r,true);}catch{/* unknown durable acknowledgement */}
      const v=record(await this.db.identityReceipt(r,false),["status","request","vault","retiredEpoch","fencedEpoch","intent"]);
      check(v.status==="identity-deleted"&&v.request===r.request&&v.vault===r.vault&&
        v.retiredEpoch===r.epoch&&v.fencedEpoch===r.epoch+1&&v.intent===r.intent);
      return "deleted";
    }catch{return "uncertain";}
  }
}
