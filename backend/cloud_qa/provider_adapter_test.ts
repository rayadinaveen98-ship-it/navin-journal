import {FirebaseAdminVerifier,SupabaseGatewayBackend} from "./provider_adapter.ts";
function assert(v:unknown):asserts v{if(!v)throw new Error("fixture assertion");}
Deno.test("Firebase adapter requests revocation verification without decoding token",async()=>{
  let checked=false;
  const auth=new FirebaseAdminVerifier({async verifyIdToken(token,revoked){
    assert(token==="fictional"&&revoked===true);checked=true;return {uid:"fixture"};
  }});
  await auth.verifyIdToken("fictional",true);assert(checked);
});
Deno.test("storage adapter uses fixed private path, no overwrite or redirects",async()=>{
  const path="v1/"+"1".repeat(32)+"/1/"+"2".repeat(32)+"/part-000";
  const calls:{url:string;init:RequestInit}[]=[];
  const bytes=new Uint8Array(29).fill(5);
  const backend=new SupabaseGatewayBackend("a".repeat(20),"mock.jwt.token",async(url,init)=>{
    calls.push({url,init});return new Response(init.method==="GET"?bytes:JSON.stringify(url.includes("/rpc/")?true:{}),{status:200});
  });
  const owner={uid:"fixture",scope:{vault:"1".repeat(32),epoch:1}};
  await backend.createOnly(path,bytes,owner);
  assert(calls[0].url.endsWith("/rpc/nj_transfer_begin"));
  assert((calls[1].init.headers as Record<string,string>)["x-upsert"]==="false");
  assert(calls[1].init.redirect==="error");
  assert(calls[1].url.endsWith("/storage/v1/object/nj-cloud-qa/"+path));
  assert(calls[2].url.endsWith("/rpc/nj_transfer_finish"));
  assert(calls[0].init.body===calls[2].init.body);
  assert((await backend.readExact(path,29)).every(b=>b===5));
  assert(calls[3].url.includes("/object/authenticated/nj-cloud-qa/"));
  try{await backend.createOnly("../escape",bytes,owner);throw new Error("unexpected success");}
  catch(e){assert(e instanceof Error&&e.message==="cloud request rejected");}
  assert(calls.length===4);
});

Deno.test("uncertain physical write retains outstanding ticket; no finish RPC",async()=>{
  const owner={uid:"fixture",scope:{vault:"1".repeat(32),epoch:1}};
  const path="v1/"+owner.scope.vault+"/1/"+"2".repeat(32)+"/part-000";
  const calls:string[]=[];
  const backend=new SupabaseGatewayBackend("a".repeat(20),"mock.jwt.token",async(url)=>{
    calls.push(url);
    if(url.endsWith("/rpc/nj_transfer_begin"))return new Response("true");
    throw Error("fixture unknown write");
  });
  let rejected=false;
  try{await backend.createOnly(path,new Uint8Array(29),owner);}catch{rejected=true;}
  assert(rejected&&calls.length===2&&!calls.some(u=>u.endsWith("/rpc/nj_transfer_finish")));
});
