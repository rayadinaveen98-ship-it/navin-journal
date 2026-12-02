// R07-E3c: QA-only backup gateway. Server never decrypts journal bytes.
import {authorizeGateway,GatewayRejected,MAX_PART,readBounded,sha256,
  type IdentityVerifier,type GatewayBackend,type Scope} from "./gateway_core.ts";
function check(v:unknown):asserts v{if(!v)throw new GatewayRejected();}
function record(v:unknown,keys:string[]){
  check(v!==null&&typeof v==="object"&&!Array.isArray(v));
  const r=v as Record<string,unknown>;
  check(Object.keys(r).length===keys.length&&keys.every(k=>Object.hasOwn(r,k)));return r;
}
function hex(v:unknown,n:number){check(typeof v==="string"&&v.length===n&&/^[a-f0-9]+$/.test(v));return v;}
function int(v:unknown,min:number,max:number){check(typeof v==="number"&&Number.isSafeInteger(v)&&v>=min&&v<=max);return v;}
export async function parseBackupPoint(input:unknown){
  const r=record(input,["format","vault","epoch","point","archiveDigest","archiveLength","ledgerDigest","ledgerLength","parts"]);
  check(r.format==="NJR-BACKUP-POINT-1"&&Array.isArray(r.parts));
  const archiveLength=int(r.archiveLength,1,100*1024*1024),ledgerLength=int(r.ledgerLength,29,16*1024*1024+28);
  const bytes=archiveLength+ledgerLength;check(bytes<=100*1024*1024);
  const a=Math.ceil(archiveLength/MAX_PART),l=Math.ceil(ledgerLength/MAX_PART);
  check(r.parts.length===a+l&&a+l<=26);
  const parts=r.parts.map((raw,i)=>{
    const p=record(raw,["file","index","length","sha256"]);
    const file=i<a?"journal.njr":"cloud-ledger.enc";
    const index=i<a?i:i-a;
    const length=Math.min(MAX_PART,(i<a?archiveLength:ledgerLength)-index*MAX_PART);
    check(p.file===file&&p.index===index&&p.length===length);
    return {file,index,length,sha256:hex(p.sha256,64)};
  });
  // Canonical key order identical to Dart BackupPoint.toMap.
  const descriptor={format:"NJR-BACKUP-POINT-1",vault:hex(r.vault,32),epoch:int(r.epoch,1,2147483647),
    point:hex(r.point,32),archiveDigest:hex(r.archiveDigest,64),archiveLength,
    ledgerDigest:hex(r.ledgerDigest,64),ledgerLength,parts};
  return {descriptor,digest:await sha256(new TextEncoder().encode(JSON.stringify(descriptor))),bytes};
}
export type BackupDescriptor=Awaited<ReturnType<typeof parseBackupPoint>>;
export interface BackupBackend extends Pick<GatewayBackend,"authorize"|"consumeRate"|"createOnly"|"readExact">{
  backupReserve(uid:string,p:BackupDescriptor):Promise<unknown>;
  backupLookup(uid:string,p:BackupDescriptor):Promise<unknown>;
  backupGet(uid:string,s:Scope,point:string,digest:string):Promise<unknown>;
  backupReadback(uid:string,p:BackupDescriptor,ordinal:number):Promise<void>;
  backupFinalize(uid:string,p:BackupDescriptor):Promise<unknown>;
  backupHistory(uid:string,s:Scope):Promise<unknown>;
}
export class BackupGatewayCore{
  constructor(private readonly identity:IdentityVerifier,private readonly db:BackupBackend){}
  private uid(b:string,s:Scope,a:string){return authorizeGateway(this.identity,this.db,b,s,a);}
  async control(bearer:string,action:"reserve"|"lookup"|"finalize",input:unknown){
    const p=await parseBackupPoint(input),uid=await this.uid(bearer,p.descriptor,action==="finalize"?"finalize":action);
    if(action==="reserve")return this.db.backupReserve(uid,p);
    if(action==="lookup")return this.db.backupLookup(uid,p);
    return this.db.backupFinalize(uid,p);
  }
  private async part(bearer:string,s:Scope,point:string,digest:string,ordinal:number,action:"upload"|"download"){
    const scope={vault:hex(s.vault,32),epoch:int(s.epoch,1,2147483647)};
    hex(point,32);hex(digest,64);int(ordinal,0,25);
    const uid=await this.uid(bearer,scope,action);
    const row=record(await this.db.backupGet(uid,scope,point,digest),["descriptor","status"]);
    check(row.status==="reserved"||row.status==="verified");
    const p=await parseBackupPoint(row.descriptor),d=p.descriptor;
    check(p.digest===digest&&d.point===point&&d.vault===scope.vault&&d.epoch===scope.epoch&&ordinal<d.parts.length);
    const expected=d.parts[ordinal];
    const path="backup/v1/"+d.vault+"/"+d.epoch+"/"+d.point+"/part-"+String(ordinal).padStart(3,"0");
    return {uid,p,expected,path,status:row.status};
  }
  async upload(bearer:string,s:Scope,point:string,digest:string,ordinal:number,body:ReadableStream<Uint8Array>|null){
    const x=await this.part(bearer,s,point,digest,ordinal,"upload");
    const bytes=await readBounded(body,MAX_PART,x.expected.length);
    check(await sha256(bytes)===x.expected.sha256);
    check(await this.db.authorize(x.uid,x.p.descriptor));
    // Published points are read-only; even a replay cannot recreate a lost part.
    if(x.status==="reserved"){try{await this.db.createOnly(x.path,bytes,{uid:x.uid,scope:x.p.descriptor});}catch{/* unknown; read independently */}}
    const saved=await this.db.readExact(x.path,x.expected.length);
    check(saved.length===x.expected.length&&await sha256(saved)===x.expected.sha256);
    check(await this.db.authorize(x.uid,x.p.descriptor));
    await this.db.backupReadback(x.uid,x.p,ordinal);
    return {status:"verified-part"};
  }
  async download(bearer:string,s:Scope,point:string,digest:string,ordinal:number){
    const x=await this.part(bearer,s,point,digest,ordinal,"download");
    // Reserved points may be independently read back by the publisher;
    // the restore UI must choose only verified history, not this route alone.
    const bytes=await this.db.readExact(x.path,x.expected.length);
    check(bytes.length===x.expected.length&&await sha256(bytes)===x.expected.sha256);
    check(await this.db.authorize(x.uid,x.p.descriptor));return bytes;
  }
  async history(bearer:string,input:unknown){
    const r=record(input,["vault","epoch"]),s={vault:hex(r.vault,32),epoch:int(r.epoch,1,2147483647)};
    const uid=await this.uid(bearer,s,"lookup");
    return this.db.backupHistory(uid,s);
  }
}
