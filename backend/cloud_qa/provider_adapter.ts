// R07-C2b source adapter. Dedicated project, server-only. No deployment.
// Firebase Admin Auth instance must be initialized for navin-journal with
// restricted credential, never client config. No JWT fallback or local decode.
import {GatewayRejected,readBounded,reservedPath,MAX_PART,MAX_JSON,
  type GatewayBackend,type IdentityVerifier,type VerifiedClaims,type Scope,type Reservation,
  type parseOperation} from "./gateway_core.ts";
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
type RequestFn=(input:string,init:RequestInit)=>Promise<Response>;
export class SupabaseGatewayBackend implements GatewayBackend{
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
  async createOnly(path:string,bytes:Uint8Array){
    check(pathPattern.test(path)&&bytes.length>=29&&bytes.length<=MAX_PART);
    const response=await this.call("/storage/v1/object/"+bucket+"/"+path,"POST",bytes,
      {"Content-Type":"application/octet-stream","x-upsert":"false"});
    await response.body?.cancel();
  }
  async readExact(path:string,length:number){
    check(pathPattern.test(path)&&Number.isSafeInteger(length)&&length>=29&&length<=MAX_PART);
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
}
