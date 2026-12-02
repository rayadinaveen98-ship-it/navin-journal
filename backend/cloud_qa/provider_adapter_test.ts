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
    calls.push({url,init});return new Response(init.method==="GET"?bytes:JSON.stringify({}),{status:200});
  });
  await backend.createOnly(path,bytes);
  assert((calls[0].init.headers as Record<string,string>)["x-upsert"]==="false");
  assert(calls[0].init.redirect==="error");
  assert(calls[0].url.endsWith("/storage/v1/object/nj-cloud-qa/"+path));
  assert((await backend.readExact(path,29)).every(b=>b===5));
  assert(calls[1].url.includes("/object/authenticated/nj-cloud-qa/"));
  try{await backend.createOnly("../escape",bytes);throw new Error("unexpected success");}
  catch(e){assert(e instanceof Error&&e.message==="cloud request rejected");}
  assert(calls.length===2);
});
