// R07-C2a: provider-neutral gateway validation. No HTTP server or deployment.
// An adapter MUST verify Firebase signature, expiry AND revocation using a
// trusted administrator verifier. Never decode a JWT and treat it as verified.
// No privileged credentials or provider packages in this module.
type RecordValue = Record<string, unknown>;
export class GatewayRejected extends Error {
  constructor() { super("cloud request rejected"); }
}
function check(value: unknown): asserts value {
  if (!value) throw new GatewayRejected();
}
function record(value: unknown, fields: string[]): RecordValue {
  check(value !== null && typeof value === "object" && !Array.isArray(value));
  const v = value as RecordValue;
  check(Object.keys(v).length === fields.length && fields.every(k => Object.hasOwn(v,k)));
  return v;
}
function hex(value: unknown, length: number): string {
  check(typeof value === "string" && value.length === length && /^[0-9a-f]+$/.test(value));
  return value;
}
function integer(value: unknown, min: number, max: number): number {
  check(typeof value === "number" && Number.isSafeInteger(value) && value >= min && value <= max);
  return value;
}
export const MAX_PART = 4194304;
export const MAX_JSON = 400 * 1024;
const encoder = new TextEncoder();
const decoder = new TextDecoder("utf-8", {fatal:true});
export async function sha256(bytes: Uint8Array): Promise<string> {
  return Array.from(new Uint8Array(await crypto.subtle.digest("SHA-256", new Uint8Array(bytes))), b=>b.toString(16).padStart(2,"0")).join("");
}
function base64(value: unknown): Uint8Array {
  check(typeof value === "string" && value.length <= MAX_JSON && value.length % 4 === 0 &&
    /^[A-Za-z0-9+/]+={0,2}$/.test(value));
  const decoded = atob(value);
  check(btoa(decoded) === value);
  return Uint8Array.from(decoded,c=>c.charCodeAt(0));
}
// Fixed shape and key order reproduce Dart CloudOperationHeader.toMap().
// No user-facing text or arbitrary keys may enter the routing header.
export async function parseOperation(input: unknown) {
  const v = record(input,["header","ciphertext","sha256"]);
  const h = record(v.header,["format","vault","epoch","operation","target","base","objects"]);
  check(h.format === "NJR-CLOUD-OP-1" && Array.isArray(h.objects) && h.objects.length <= 32);
  let previous = "";
  const objects = h.objects.map(raw=>{
    const r = record(raw,["object","manifestLength","manifestDigest"]);
    const object = hex(r.object,32);
    check(object > previous); previous = object;
    return {object,manifestLength:integer(r.manifestLength,29,8192),manifestDigest:hex(r.manifestDigest,64)};
  });
  const header = {format:"NJR-CLOUD-OP-1",vault:hex(h.vault,32),epoch:integer(h.epoch,1,2147483647),
    operation:hex(h.operation,32),target:hex(h.target,32),base:integer(h.base,0,2147483646),objects};
  const ciphertext=base64(v.ciphertext);
  check(ciphertext.length>=29 && ciphertext.length<=262172);
  const encoded=encoder.encode(JSON.stringify(header));
  const combined=new Uint8Array(encoded.length+1+ciphertext.length);
  combined.set(encoded);combined.set(ciphertext,encoded.length+1);
  const digest=hex(v.sha256,64);
  check(await sha256(combined)===digest);
  return {header,ciphertext,digest};
}
export type Scope={vault:string;epoch:number};
export type PartReceipt={index:number;length:number;sha256:string};
export type Reservation=Scope&{object:string;manifestLength:number;manifestDigest:string;parts:PartReceipt[]};
export function parseReservation(raw:unknown):Reservation {
  const r=record(raw,["vault","epoch","object","manifestLength","manifestDigest","parts"]);
  check(Array.isArray(r.parts)&&r.parts.length>=1&&r.parts.length<=13);
  let total=0;
  const parts=r.parts.map((v,i)=>{
    const row=record(v,["index","length","sha256"]);
    const length=integer(row.length,29,MAX_PART);
    check(row.index===i && (i=== (r.parts as unknown[]).length-1||length===MAX_PART));
    total+=length-28;
    return {index:i,length,sha256:hex(row.sha256,64)};
  });
  check(total>=1&&total<=50*1024*1024);
  return {vault:hex(r.vault,32),epoch:integer(r.epoch,1,2147483647),object:hex(r.object,32),
    manifestLength:integer(r.manifestLength,29,8192),manifestDigest:hex(r.manifestDigest,64),parts};
}
export function reservedPath(r:Reservation,index:number|"manifest") {
  const prefix="v1/"+hex(r.vault,32)+"/"+integer(r.epoch,1,2147483647)+"/"+hex(r.object,32)+"/";
  if(index==="manifest")return {path:prefix+"manifest",length:r.manifestLength,digest:r.manifestDigest};
  const part=r.parts[integer(index,0,r.parts.length-1)];
  return {path:prefix+"part-"+String(index).padStart(3,"0"),length:part.length,digest:part.sha256};
}
// The trusted transport must stream with a hard cap; Content-Length is
// not trusted. Reject compressed request bodies at the eventual HTTP layer.
export async function readBounded(body: ReadableStream<Uint8Array>|null,limit:number,exact?:number) {
  check(body && Number.isSafeInteger(limit) && limit>0 && limit<=MAX_PART);
  if(exact!==undefined) check(Number.isSafeInteger(exact)&&exact>=1&&exact<=limit);
  const reader=body.getReader();
  const out=new Uint8Array(exact??limit);
  let offset=0;
  try{
    for(;;){
      const {done,value}=await reader.read();
      if(done)break;
      check(value instanceof Uint8Array&&offset+value.length<=out.length);
      out.set(value,offset);offset+=value.length;
    }
    check(exact===undefined||offset===exact);
    return out.slice(0,offset);
  }catch(e){try{await reader.cancel();}catch{/* best effort */}throw e;}
  finally{reader.releaseLock();}
}
export async function readJson(body:ReadableStream<Uint8Array>|null):Promise<unknown>{
  return JSON.parse(decoder.decode(await readBounded(body,MAX_JSON)));
}
export type VerifiedClaims={
  uid:string;iss:string;aud:string;role:string;email_verified:boolean;
  firebase:{sign_in_provider:string};exp:number;auth_time:number;
};
// This interface's implementation, including checkRevoked=true, is a
// separate deployment gate. A mock implementation is not authentication.
export interface IdentityVerifier {
  verifyIdToken(token:string,checkRevoked:true):Promise<VerifiedClaims>;
}
export interface GatewayBackend {
  // Must recheck active enrollment, ownership and epoch in each privileged
  // transaction, not just trust this initial guard.
  authorize(uid:string,scope:Scope):Promise<boolean>;
  // Persistent shared server rate limiter, not per-process memory.
  consumeRate(uid:string,action:string):Promise<boolean>;
  reserve(uid:string,reservation:Reservation):Promise<unknown>;
  getReservation(uid:string,scope:Scope,object:string):Promise<unknown>;
  // Atomic create-only; already-exists and uncertain outcomes require
  // independent exact readback. Never overwrite or accept a user path.
  createOnly(path:string,bytes:Uint8Array,owner:{uid:string;scope:Scope}):Promise<void>;
  readExact(path:string,length:number):Promise<Uint8Array>;
  // Record a per-part readback receipt under an active epoch and same
  // reservation. Finalize only when all receipts match; adapter pending.
  recordReadback(uid:string,r:Reservation,index:number|"manifest"):Promise<void>;
  finalize(uid:string,r:Reservation):Promise<unknown>;
  commit(uid:string,op:Awaited<ReturnType<typeof parseOperation>>):Promise<unknown>;
  lookup(uid:string,op:Awaited<ReturnType<typeof parseOperation>>):Promise<unknown>;
  getDownload(uid:string,scope:Scope,object:string):Promise<unknown>;
  feed(uid:string,scope:Scope,after:number):Promise<unknown>;
}
export async function authorizeGateway(identity:IdentityVerifier,db:Pick<GatewayBackend,'authorize'|'consumeRate'>,bearer:string,scope:Scope,action:string){
    check(typeof bearer==="string"&&bearer.length<=8192&&/^Bearer [A-Za-z0-9_.-]+$/.test(bearer));
    const claims=await identity.verifyIdToken(bearer.slice(7),true);
    const now=Math.floor(Date.now()/1000);
    check(claims.iss==="https://securetoken.google.com/navin-journal"&&claims.aud==="navin-journal"&&
      claims.role==="authenticated"&&claims.email_verified===true&&claims.firebase?.sign_in_provider==="google.com"&&
      typeof claims.uid==="string"&&claims.uid.length>=1&&claims.uid.length<=128&&
      Number.isSafeInteger(claims.exp)&&claims.exp>now&&Number.isSafeInteger(claims.auth_time)&&claims.auth_time<=now);
    check(await db.authorize(claims.uid,scope));
    check(await db.consumeRate(claims.uid,action));
    return claims.uid;
  }

export class CloudGatewayCore {
  constructor(private readonly identity:IdentityVerifier,private readonly db:GatewayBackend){}
  private uid(bearer:string,scope:Scope,action:string){return authorizeGateway(this.identity,this.db,bearer,scope,action);}
  async reserve(bearer:string,input:unknown){
    const r=parseReservation(input),uid=await this.uid(bearer,r,"reserve");
    return this.db.reserve(uid,r);
  }
  async upload(bearer:string,scope:Scope,object:string,index:number|"manifest",body:ReadableStream<Uint8Array>|null){
    const s={vault:hex(scope.vault,32),epoch:integer(scope.epoch,1,2147483647)};
    const uid=await this.uid(bearer,s,"upload");
    const r=parseReservation(await this.db.getReservation(uid,s,hex(object,32)));
    check(r.vault===s.vault&&r.epoch===s.epoch&&r.object===object);
    const expected=reservedPath(r,index);
    const bytes=await readBounded(body,MAX_PART,expected.length);
    check(await sha256(bytes)===expected.digest);
    try{await this.db.createOnly(expected.path,bytes,{uid,scope:s});}catch{/* unknown outcome: read back, never overwrite */}
    const saved=await this.db.readExact(expected.path,expected.length);
    check(saved.length===expected.length&&await sha256(saved)===expected.digest);
    // Recheck identity/enrollment before recording verified result. An
    // in-flight upload may still leave an orphan after revocation; delete
    // lifecycle must drain/fence uploads before final deletion.
    check(await this.db.authorize(uid,s));
    await this.db.recordReadback(uid,r,index);
    return {status:"verified-part"};
  }
  async finalize(bearer:string,scope:Scope,object:string){
    const s={vault:hex(scope.vault,32),epoch:integer(scope.epoch,1,2147483647)};
    const uid=await this.uid(bearer,s,"finalize");
    const r=parseReservation(await this.db.getReservation(uid,s,hex(object,32)));
    check(r.vault===s.vault&&r.epoch===s.epoch&&r.object===object);
    return this.db.finalize(uid,r);
  }
  async commit(bearer:string,input:unknown){
    const op=await parseOperation(input),uid=await this.uid(bearer,op.header,"commit");
    return this.db.commit(uid,op);
  }
  async download(bearer:string,scope:Scope,object:string,index:number|"manifest"){
    const s={vault:hex(scope.vault,32),epoch:integer(scope.epoch,1,2147483647)};
    const uid=await this.uid(bearer,s,"download");
    const r=parseReservation(await this.db.getDownload(uid,s,hex(object,32)));
    check(r.vault===s.vault&&r.epoch===s.epoch&&r.object===object);
    const expected=reservedPath(r,index);
    const bytes=await this.db.readExact(expected.path,expected.length);
    check(bytes.length===expected.length&&await sha256(bytes)===expected.digest);
    check(await this.db.authorize(uid,s));
    return bytes;
  }
  async feed(bearer:string,input:unknown){
    const q=record(input,["vault","epoch","after"]);
    const s={vault:hex(q.vault,32),epoch:integer(q.epoch,1,2147483647)};
    const after=integer(q.after,0,4096);
    const uid=await this.uid(bearer,s,"feed");
    const result=record(await this.db.feed(uid,s,after),["head","sequence","operation"]);
    const head=integer(result.head,after,4096);
    const sequence=integer(result.sequence,after,head);
    if(result.operation===null)check(head===after&&sequence===after);
    else {
      check(sequence===after+1);
      const op=await parseOperation(result.operation);
      check(op.header.vault===s.vault&&op.header.epoch===s.epoch);
    }
    check(await this.db.authorize(uid,s));
    return result;
  }

  async lookup(bearer:string,input:unknown){
    const op=await parseOperation(input),uid=await this.uid(bearer,op.header,"lookup");
    return this.db.lookup(uid,op);
  }
}
