// R07-C2b source adapter. Dedicated project, server-only. No deployment.
// Firebase Admin Auth instance must be initialized for navin-journal with
// restricted credential, never client config. No JWT fallback or local decode.
import {GatewayRejected,readBounded,reservedPath,MAX_PART,MAX_JSON,
  type GatewayBackend,type IdentityVerifier,type VerifiedClaims,type Scope,type Reservation,
  type parseOperation} from "./gateway_core.ts";
import {type BackupBackend,type BackupDescriptor} from './backup_gateway.ts';
import {type PurgePort,type Retirement,type IdentityDeletionPort,validatePurgePaths,validateRetirement} from "./purge_worker.ts";
import {type RetirementBackend} from "./retirement_gateway.ts";
type Operation=Awaited<ReturnType<typeof parseOperation>>;
type AdminAuth={verifyIdToken(token:string,checkRevoked:boolean):Promise<unknown>};
function check(v:unknown):asserts v{if(!v)throw new GatewayRejected();}
export class FirebaseAdminVerifier implements IdentityVerifier{
  constructor(private readonly auth:AdminAuth){}
  async verifyIdToken(token:string,checkRevoked:true):Promise<VerifiedClaims>{
    check(checkRevoked===true);
    // Only Firebase Admin's cryptographically verified result, including
    // disabled-user/revocation lookup, may enter this boundary.
    const result=await this.auth.verifyIdToken(token,true);
    check(result!==null&&typeof result==="object");
    return result as VerifiedClaims; // Core checks runtime claim types/values.
  }
}
const bucket="nj-cloud-qa";
const pathPattern=/^v1\/[a-f0-9]{32}\/[1-9][0-9]{0,9}\/[a-f0-9]{32}\/(?:manifest|part-00[0-9]|part-01[0-2])$/;
const backupPath=/^backup\/v1\/[a-f0-9]{32}\/[1-9][0-9]{0,9}\/[a-f0-9]{32}\/part-0(?:0[0-9]|1[0-9]|2[0-5])$/;
type RequestFn=(input:string,init:RequestInit)=>Promise<Response>;
export class SupabaseGatewayBackend implements GatewayBackend,BackupBackend,PurgePort,RetirementBackend{
  private readonly origin:string;
  constructor(projectRef:string,private readonly serviceRoleJwt:string,private readonly request:RequestFn=fetch){
    // Legacy service_role JWT supported for isolated QA; new secret-key
    // compatibility is a deployment review, not a silent fallback.
    check(/^[a-z0-9]{20}$/.test(projectRef));
    check(typeof serviceRoleJwt==="string"&&serviceRoleJwt.length<=4096&&
      /^[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+$/.test(serviceRoleJwt));
    this.origin="https://"+projectRef+".supabase.co";
  }
  private async call(path:string,method:string,body?:string|Uint8Array,extra:Record<string,string>={}){
    // Only internally constructed fixed RPC names and validated paths.
    const response=await this.request(this.origin+path,{method,body:body instanceof Uint8Array?new Uint8Array(body):body,
      redirect:"error",signal:AbortSignal.timeout(20000),
      headers:{apikey:this.serviceRoleJwt,Authorization:"Bearer "+this.serviceRoleJwt,
        "Cache-Control":"no-store",...extra}});
    if(!response.ok){try{await response.body?.cancel();}catch{/* best effort */}throw new GatewayRejected();}
    return response;
  }
  private async rpc(name:string,args:Record<string,unknown>,voidResult=false):Promise<unknown>{
    const response=await this.call("/rest/v1/rpc/"+name,"POST",JSON.stringify(args),{"Content-Type":"application/json"});
    if(voidResult){await response.body?.cancel();return undefined;}
    check(response.body);
    const bytes=await readBounded(response.body,MAX_JSON);
    return JSON.parse(new TextDecoder("utf-8",{fatal:true}).decode(bytes));
  }
  private scope(uid:string,s:Scope){return {p_uid:uid,p_vault:s.vault,p_epoch:s.epoch};}
  async authorize(uid:string,s:Scope){return await this.rpc("nj_cloud_authorize",this.scope(uid,s))===true;}
  async consumeRate(uid:string,action:string){return await this.rpc("nj_cloud_consume_rate",{p_uid:uid,p_action:action})===true;}
  async reserve(uid:string,r:Reservation){return this.rpc("nj_cloud_reserve",{
    ...this.scope(uid,r),p_object:r.object,p_manifest_length:r.manifestLength,p_manifest_digest:r.manifestDigest,p_parts:r.parts});}
  async getReservation(uid:string,s:Scope,object:string){return this.rpc("nj_cloud_get_reservation",{...this.scope(uid,s),p_object:object});}
  async createOnly(path:string,bytes:Uint8Array,owner:{uid:string;scope:Scope}){
    check((pathPattern.test(path)&&bytes.length>=29||backupPath.test(path)&&bytes.length>=1)&&bytes.length<=MAX_PART);
    const s=owner.scope;
    check(typeof owner.uid==="string"&&owner.uid.length>=1&&owner.uid.length<=128&&
      /^[a-f0-9]{32}$/.test(s.vault)&&Number.isSafeInteger(s.epoch)&&s.epoch>=1&&s.epoch<=2147483647);
    const prefix=(backupPath.test(path)?"backup/v1/":"v1/")+s.vault+"/"+s.epoch+"/";
    check(path.startsWith(prefix));
    // Never retry a ticket ID. A lost begin ACK leaves a conservative
    // outstanding record but no write is attempted by this invocation.
    const ticket=crypto.randomUUID().replaceAll("-","");
    const args={...this.scope(owner.uid,s),p_ticket:ticket,p_path:path};
    check(await this.rpc("nj_transfer_begin",args)===true);
    // On any exception (including provider timeout or non-2xx) do NOT
    // settle. An independent readback alone cannot prove no late writer.
    const response=await this.call("/storage/v1/object/"+bucket+"/"+path,"POST",bytes,
      {"Content-Type":"application/octet-stream","x-upsert":"false"});
    await response.body?.cancel();
    // Only definitive completion of this exact physical write settles.
    // If this RPC fails, retirement stays blocked until reconciliation.
    check(await this.rpc("nj_transfer_finish",args)===true);
  }
  async readExact(path:string,length:number){
    check((pathPattern.test(path)&&length>=29||backupPath.test(path)&&length>=1)&&Number.isSafeInteger(length)&&length<=MAX_PART);
    const response=await this.call("/storage/v1/object/authenticated/"+bucket+"/"+path,"GET");
    return readBounded(response.body,MAX_PART,length);
  }
  async recordReadback(uid:string,r:Reservation,index:number|"manifest"){
    const e=reservedPath(r,index);
    await this.rpc("nj_cloud_readback",{...this.scope(uid,r),p_object:r.object,
      p_index:index==="manifest"?-1:index,p_length:e.length,p_digest:e.digest},true);
  }
  async finalize(uid:string,r:Reservation){
    return this.rpc("nj_cloud_finalize",{...this.scope(uid,r),p_object:r.object,p_manifest_digest:r.manifestDigest});
  }
  async commit(uid:string,op:Operation){
    const h=op.header;
    const bytes="\\x"+Array.from(op.ciphertext,b=>b.toString(16).padStart(2,"0")).join("");
    return this.rpc("nj_cloud_commit",{...this.scope(uid,h),p_operation:h.operation,p_target:h.target,
      p_base:h.base,p_digest:op.digest,p_header:h,p_ciphertext:bytes});
  }
  async getDownload(uid:string,s:Scope,object:string){
    return this.rpc("nj_cloud_get_download",{...this.scope(uid,s),p_object:object});
  }
  async feed(uid:string,s:Scope,after:number){
    return this.rpc("nj_cloud_feed",{...this.scope(uid,s),p_after:after});
  }
  async lookup(uid:string,op:Operation){
    const h=op.header;
    return this.rpc("nj_cloud_lookup",{...this.scope(uid,h),p_operation:h.operation,p_target:h.target,p_digest:op.digest});
  }
  private backupArgs(uid:string,p:BackupDescriptor){return {...this.scope(uid,p.descriptor),
    p_point:p.descriptor.point,p_digest:p.digest};}
  async backupReserve(uid:string,p:BackupDescriptor){return this.rpc("nj_backup_reserve",{...this.backupArgs(uid,p),p_descriptor:p.descriptor});}
  async backupLookup(uid:string,p:BackupDescriptor){return this.rpc("nj_backup_lookup",{...this.backupArgs(uid,p),p_bytes:p.bytes});}
  async backupGet(uid:string,s:Scope,point:string,digest:string){return this.rpc("nj_backup_get",{...this.scope(uid,s),p_point:point,p_digest:digest});}
  async backupReadback(uid:string,p:BackupDescriptor,ordinal:number){
    const part=p.descriptor.parts[ordinal];
    await this.rpc("nj_backup_readback",{...this.backupArgs(uid,p),p_ordinal:ordinal,p_length:part.length,p_part_digest:part.sha256},true);
  }
  async backupFinalize(uid:string,p:BackupDescriptor){return this.rpc("nj_backup_finalize",this.backupArgs(uid,p));}
  async backupHistory(uid:string,s:Scope){return this.rpc("nj_backup_history",this.scope(uid,s));}

  private purgeArgs(r:Retirement){validateRetirement(r);return {p_uid:r.uid,p_vault:r.vault,p_request:r.request};}
  private retirementArgs(r:Retirement){return {...this.purgeArgs(r),p_epoch:r.epoch,p_intent:r.intent};}
  async retirementBegin(r:Retirement){return this.rpc("nj_retire_vault_begin",this.retirementArgs(r));}
  async retirementLookup(r:Retirement){return this.rpc("nj_retire_vault_lookup",this.retirementArgs(r));}
  async identityReceipt(r:Retirement,record:boolean){return this.rpc("nj_identity_deletion_receipt",{...this.purgeArgs(r),p_record:record});}
  async drain(r:Retirement){return this.rpc("nj_retire_drain_status",this.purgeArgs(r));}
  async inventory(r:Retirement){return this.rpc("nj_purge_inventory",this.purgeArgs(r));}
  async remove(r:Retirement,paths:string[]){
    const checked=validatePurgePaths(r,paths);
    check(checked.length>0);
    // Re-read the same server inventory before any deletion; a stale batch
    // is rejected, retried by the worker only after fresh inventory.
    const current=validatePurgePaths(r,await this.inventory(r));
    check(JSON.stringify(checked)===JSON.stringify(current));
    const response=await this.call("/storage/v1/object/"+bucket,"DELETE",
      JSON.stringify({prefixes:checked}),{"Content-Type":"application/json"});
    await response.body?.cancel();
  }
  async finishPurge(r:Retirement){return this.rpc("nj_purge_finish",this.purgeArgs(r));}
  async lookupPurge(r:Retirement){return this.rpc("nj_purge_lookup",this.purgeArgs(r));}

}

type AdminLifecycle={getUser(uid:string):Promise<unknown>;revokeRefreshTokens(uid:string):Promise<void>;deleteUser(uid:string):Promise<void>};
export class FirebaseAdminLifecycle implements IdentityDeletionPort{
  constructor(private readonly auth:AdminLifecycle){}
  async exists(uid:string){
    try{await this.auth.getUser(uid);return true;}
    catch(e){if(e&&typeof e==="object"&&"code" in e&&e.code==="auth/user-not-found")return false;throw e;}
  }
  async revoke(uid:string){await this.auth.revokeRefreshTokens(uid);}
  async delete(uid:string){await this.auth.deleteUser(uid);}
}
