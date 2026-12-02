// R07-C3 HTTP handler factory, deliberately no startup/host binding.
// Only an independently verified Firebase Admin + Supabase backend may
// be injected by server bootstrap. Never expose a mock-backed handler.
import {CloudGatewayCore,GatewayRejected,MAX_JSON,MAX_PART,readJson} from "./gateway_core.ts";
const noCache={"Cache-Control":"no-store, private","X-Content-Type-Options":"nosniff"};
function json(value:unknown,status=200){
  return new Response(JSON.stringify(value),{status,headers:{...noCache,"Content-Type":"application/json; charset=utf-8"}});
}
function reject():never{throw new GatewayRejected();}
const objectRoute=/^\/v1\/vault\/([a-f0-9]{32})\/([1-9][0-9]{0,9})\/object\/([a-f0-9]{32})\/(manifest|part-00[0-9]|part-01[0-2])$/;
const finalizeRoute=/^\/v1\/vault\/([a-f0-9]{32})\/([1-9][0-9]{0,9})\/object\/([a-f0-9]{32})\/finalize$/;
export function createQaHandler(core:CloudGatewayCore,enabled:boolean){
  // Explicit QA enable; bootstrap must additionally lock project and
  // Firebase project, validate secrets and rate-limit ingress.
  return async function(req:Request):Promise<Response>{
    if(!enabled)return json({error:"unavailable"},503);
    try{
      const url=new URL(req.url);
      if(url.search||req.headers.has("range")||req.headers.has("origin")||
        (req.headers.get("content-encoding")??"identity")!=="identity")reject();
      const bearer=req.headers.get("authorization")??"";
      if(bearer.length>8192||!/^Bearer [A-Za-z0-9_.-]+$/.test(bearer))reject();
      const path=url.pathname;
      const length=req.headers.get("content-length");
      const type=req.headers.get("content-type")??"";
      function bodyBounds(max:number,expectedType:string){
        if(type!==expectedType||!req.body)reject();
        if(length!==null&&(!/^[0-9]{1,10}$/.test(length)||Number(length)>max||Number(length)<1))reject();
      }
      function empty(){
        if(req.body!==null||(length!==null&&length!=="0"))reject();
      }
      const match=objectRoute.exec(path);
      if(match){
        const [,vault,epochText,object,part]=match;
        const epoch=Number(epochText);
        if(epoch>2147483647)reject();
        const index=part==="manifest"?"manifest" as const:Number(part.slice(5));
        if(req.method==="PUT"){
          bodyBounds(MAX_PART,"application/octet-stream");
          return json(await core.upload(bearer,{vault,epoch},object,index,req.body));
        }
        if(req.method==="GET"){
          empty();
          const bytes=await core.download(bearer,{vault,epoch},object,index);
          return new Response(new Uint8Array(bytes),{headers:{...noCache,
            "Content-Type":"application/octet-stream","Content-Length":String(bytes.length)}});
        }
        return json({error:"method"},405);
      }
      const final=finalizeRoute.exec(path);
      if(final){
        if(req.method!=="POST")return json({error:"method"},405);
        empty();const epoch=Number(final[2]);if(epoch>2147483647)reject();
        return json(await core.finalize(bearer,{vault:final[1],epoch},final[3]));
      }
      if(!["/v1/reserve","/v1/commit","/v1/lookup","/v1/feed"].includes(path))return json({error:"not-found"},404);
      if(req.method!=="POST")return json({error:"method"},405);
      bodyBounds(MAX_JSON,"application/json");
      const input=await readJson(req.body);
      if(path==="/v1/reserve")return json(await core.reserve(bearer,input));
      if(path==="/v1/commit")return json(await core.commit(bearer,input));
      if(path==="/v1/lookup")return json(await core.lookup(bearer,input));
      return json(await core.feed(bearer,input));
    }catch(e){
      // Never send provider messages, tokens, paths or request bodies.
      // Client must treat all failures after dispatch as uncertain.
      return e instanceof GatewayRejected||e instanceof SyntaxError?
        json({error:"rejected"},403):json({error:"unavailable"},503);
    }
  };
}
