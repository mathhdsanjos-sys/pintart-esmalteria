import {sendPush,vapidIdentity} from "./web-push.mjs";
// This function is only invoked by the one-time database scheduling challenge.
// VAPID signing key is kept in Supabase Vault; the service-role key is provided by the Edge runtime.
const endpoint=Deno.env.get("SUPABASE_URL");
const serviceKey=Deno.env.get("SUPABASE_SERVICE_ROLE_KEY");
const reply=(status:number,body:Record<string,unknown>)=>new Response(JSON.stringify(body),{status,headers:{"Content-Type":"application/json","Cache-Control":"no-store"}});
async function rpc(action:string,args:Record<string,unknown>,name="pintart_push_transport"){
  if(!endpoint||!serviceKey)throw Error("Worker unavailable");
  const r=await fetch(endpoint+"/rest/v1/rpc/"+name,{method:"POST",headers:{"Content-Type":"application/json",apikey:serviceKey,Authorization:"Bearer "+serviceKey},body:JSON.stringify({action,args}),signal:AbortSignal.timeout(10000)});
  if(!r.ok)throw Error("Worker RPC failed");
  return r.json();
}
Deno.serve(async req=>{
  if(req.method!=="POST")return reply(405,{ok:false});
  try{
    const reader=req.body?.getReader();if(!reader)return reply(400,{ok:false});
    const chunks:Uint8Array[]=[];let length=0;
    while(true){const r=await reader.read();if(r.done)break;length+=r.value.length;if(length>256){await reader.cancel();return reply(413,{ok:false})}chunks.push(r.value)}
    const raw=new Uint8Array(length);let offset=0;for(const part of chunks){raw.set(part,offset);offset+=part.length}
    const data=JSON.parse(new TextDecoder().decode(raw));
    if(!data||Object.keys(data).length!==1||!/^[a-f0-9]{64}$/.test(data.challenge||""))return reply(400,{ok:false});
    let identity=null;
    const keyState=await rpc("read",{challenge:data.challenge},"pintart_push_vapid_key");
    if(!keyState.authorized)return reply(403,{ok:false});
    if(keyState.identity){
      identity=await vapidIdentity(keyState.identity.jwk,keyState.identity.contact);
    }else if(keyState.initialize){
      const pair=await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
      const jwk=await crypto.subtle.exportKey("jwk",pair.privateKey);
      const contact="mailto:pintartesmalteriaa@gmail.com";
      identity=await vapidIdentity(jwk,contact);
      const initialized=await rpc("initialize",{challenge:data.challenge,jwk,contact,public_key:identity.publicKey},"pintart_push_vapid_key");
      if(!initialized.initialized)return reply(409,{ok:false});
    }

    const claim=await rpc("claim",{challenge:data.challenge,public_key:identity?.publicKey||null});
    if(!claim.authorized)return reply(403,{ok:false});
    if(!identity||!Array.isArray(claim.items))return reply(200,{ok:true});
    // Bounded parallel batches stay within free Edge Function time limits.
    for(let i=0;i<Math.min(20,claim.items.length);i+=5){
      await Promise.allSettled(claim.items.slice(i,i+5).map(async item=>{
        const result=await sendPush(item,identity);
        await rpc("finish",{id:item.id,lease:item.lease,...result});
      }));
    }
    return reply(200,{ok:true});
  }catch{return reply(500,{ok:false})}
});
