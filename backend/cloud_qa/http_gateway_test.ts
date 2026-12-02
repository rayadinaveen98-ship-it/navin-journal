import {createQaHandler} from "./http_gateway.ts";
import {CloudGatewayCore,sha256} from "./gateway_core.ts";
function assert(v:unknown):asserts v{if(!v)throw new Error("fixture assertion");}
const scope={vault:"1".repeat(32),epoch:1},object="2".repeat(32);
const path="/v1/vault/"+scope.vault+"/1/object/"+object+"/part-000";
const bytes=new Uint8Array(29).fill(7);
const headers={Authorization:"Bearer fictional"};
Deno.test("disabled handler and bounded verified private download",async()=>{
  const digest=await sha256(bytes);
  const r={...scope,object,manifestLength:29,manifestDigest:digest,parts:[{index:0,length:29,sha256:digest}]};
  let authorized=true,correct=true,charge=0;
  const core=new CloudGatewayCore({async verifyIdToken(_token,revoked){
    assert(revoked===true);return {uid:"fixture",iss:"https://securetoken.google.com/navin-journal",aud:"navin-journal",role:"authenticated",
      email_verified:true,firebase:{sign_in_provider:"google.com"},exp:Math.floor(Date.now()/1000)+60,auth_time:1};
  }},{
    async authorize(){return authorized;},async consumeRate(){charge++;return true;},
    async reserve(){return {};},async getReservation(){return r;},async getDownload(){return r;},
    async createOnly(){},async readExact(){return correct?bytes:new Uint8Array(29);},
    async recordReadback(){},async finalize(){return {};},async commit(){return {};},
    async lookup(){return {};},async feed(){return {head:0,sequence:0,operation:null};}
  });
  const req=()=>new Request("https://fixture.invalid"+path,{headers});
  assert((await createQaHandler(core,false)(req())).status===503);
  assert(charge===0);
  const handler=createQaHandler(core,true);
  authorized=false;assert((await handler(req())).status===403);
  authorized=true;correct=false;assert((await handler(req())).status===403);
  correct=true;const result=await handler(req());assert(result.ok);
  assert(result.headers.get("cache-control")?.includes("no-store"));
  assert(new Uint8Array(await result.arrayBuffer()).every(b=>b===7));
  assert(Number(charge)===2);
  assert((await handler(new Request("https://fixture.invalid"+path+"?raw=1",{headers}))).status===403);
  assert((await handler(new Request("https://fixture.invalid"+path,{headers:{...headers,Range:"bytes=0-1"}}))).status===403);
  assert((await handler(new Request("https://fixture.invalid"+path,{method:"PUT",headers:{...headers,"Content-Type":"application/octet-stream","Content-Encoding":"gzip"},body:bytes}))).status===403);
  assert((await handler(new Request("https://fixture.invalid/v1/feed",{method:"POST",headers:{...headers,"Content-Type":"application/json"},body:JSON.stringify({...scope,after:0})}))).ok);
});
