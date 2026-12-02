// Fictional tests only. Deno test runner required; no live services.
import {CloudGatewayCore,GatewayRejected,parseOperation,parseReservation,readBounded,sha256} from "./gateway_core.ts";
function assert(v:unknown):asserts v{if(!v)throw new Error("fixture assertion");}
async function rejects(fn:()=>Promise<unknown>){try{await fn();}catch(e){assert(e instanceof GatewayRejected);return;}throw new Error("expected rejection");}
const scope={vault:"1".repeat(32),epoch:1};
const object="2".repeat(32);
const bytes=new Uint8Array(29).fill(7);
const body=(b:Uint8Array)=>new ReadableStream<Uint8Array>({start(c){c.enqueue(b);c.close();}});
Deno.test("bounded transfer rejects short and oversized bodies",async()=>{
  await rejects(()=>readBounded(body(bytes),28));
  await rejects(()=>readBounded(body(bytes),50,30));
  assert((await readBounded(body(bytes),29,29)).length===29);
});
Deno.test("operation digest covers canonical ordered header and ciphertext",async()=>{
  const header={format:"NJR-CLOUD-OP-1",...scope,operation:"a".repeat(32),target:"b".repeat(32),base:0,objects:[]};
  const aad=new TextEncoder().encode(JSON.stringify(header));
  const combined=new Uint8Array(aad.length+1+bytes.length);combined.set(aad);combined.set(bytes,aad.length+1);
  const wire={header,ciphertext:btoa(String.fromCharCode(...bytes)),sha256:await sha256(combined)};
  assert((await parseOperation(wire)).header.base===0);
  await rejects(()=>parseOperation({...wire,header:{...header,base:1}}));
});
Deno.test("wrong identity denied, ambiguous upload accepted only after exact readback",async()=>{
  const digest=await sha256(bytes);
  const r=parseReservation({...scope,object,manifestLength:29,manifestDigest:digest,parts:[{index:0,length:29,sha256:digest}]});
  let allowed=false,correct=true,receipts=0;
  const g=new CloudGatewayCore({async verifyIdToken(_token,revoked){
    assert(revoked===true);return {uid:"fixture",iss:"https://securetoken.google.com/navin-journal",aud:"navin-journal",
      role:"authenticated",email_verified:true,firebase:{sign_in_provider:"google.com"},exp:Math.floor(Date.now()/1000)+60,auth_time:1};
  }},{
    async authorize(){return allowed;},async consumeRate(){return true;},
    async reserve(){return {};},async getReservation(){return r;},
    async createOnly(){throw new Error("unknown upload outcome");},
    async readExact(){return correct?bytes:new Uint8Array(29);},
    async recordReadback(){receipts++;},async finalize(){return {};},
    async commit(){return {};},async lookup(){return {};},
    async getDownload(){return r;},async feed(){return {head:0,sequence:0,operation:null};}
  });
  await rejects(()=>g.upload("Bearer fixture",scope,object,0,body(bytes)));
  allowed=true;correct=false;
  await rejects(()=>g.upload("Bearer fixture",scope,object,0,body(bytes)));
  assert(receipts===0);correct=true;
  await g.upload("Bearer fixture",scope,object,0,body(bytes));
  assert(Number(receipts)===1);
});
