// Server-side passkey protocol. The browser can never call the session-minting RPC.
export function createPasskeyHandler({origin, db, sendCode, verifyRegistration, verifyAuthentication}) {
  const rpID = new URL(origin).hostname;
  if (!origin.startsWith("https://") || new URL(origin).origin !== origin) throw Error("Exact HTTPS origin required");
  const b64 = value => /^[A-Za-z0-9_-]+$/.test(value || "") && typeof value === "string";
  const validID = value => b64(value) && value.length <= 2048;
  const uuid = value => typeof value === "string" && /^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$/i.test(value);
  const encode = bytes => btoa(String.fromCharCode(...bytes)).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
  const decode = str => Uint8Array.from(atob(str.replace(/-/g,"+").replace(/_/g,"/").padEnd(Math.ceil(str.length/4)*4,"=")), c => c.charCodeAt(0));
  const failure = {ok:false,status:"invalid"};
  const actions = new Set(["status","revoke","enroll_start","enroll_code","enroll_verify","auth_start","auth_verify"]);
  const enroll = new Set(["status","revoke","enroll_start","enroll_code","enroll_verify"]);
  const headers = {"Access-Control-Allow-Origin":origin,"Access-Control-Allow-Headers":"apikey, authorization, content-type, x-client-info","Access-Control-Allow-Methods":"POST, OPTIONS","Content-Type":"application/json","Vary":"Origin","Cache-Control":"no-store"};
  return async request => {
    const reply = (body,status=200) => new Response(JSON.stringify(body),{status,headers});
    if(request.headers.get("origin") !== origin) return reply(failure,403);
    if(request.method==="OPTIONS") return new Response(null,{status:204,headers});
    if(request.method!=="POST")return reply(failure,405);
    try {
      if(Number(request.headers.get("content-length")||0)>65536)return reply(failure,413);
      const raw=await request.text();if(raw.length>65536)return reply(failure,413);
      const body=JSON.parse(raw);
      if(!body||!actions.has(body.action))return reply(failure);
      const {action,token,request_id,pin,credential}=body;
      if(enroll.has(action)&&!(/^[a-f0-9]{64}$/).test(token||""))return reply({ok:false,status:"session_expired"});
      const args={token,request_id};
      const ip=(request.headers.get("cf-connecting-ip")||request.headers.get("x-forwarded-for")?.split(",")[0]||"unknown").trim().slice(0,100);
      const safeFailure=r=>({ok:false,status:["session_expired","rate_limited","limit","not_eligible"].includes(r?.status)?r.status:"invalid"});
      if(action==="status"||action==="revoke"){
        const r=await db(action,args);return reply(r?.ok?(action==="status"?{ok:true,count:r.count}:{ok:true}):safeFailure(r));
      }
      if(action==="enroll_start"){
        const r=await db("enroll_start",{...args,ip});
        if(!r?.ok)return reply(safeFailure(r));
        if(!await sendCode(r.email,r.pin))return reply({ok:false,status:"email_failed"});
        return reply({ok:true,request_id:r.request_id});
      }
      if(action==="auth_start"){
        const r=await db("auth_start",{ip});
        if(!r?.ok)return reply(safeFailure(r));
        return reply({ok:true,request_id:r.request_id,options:{challenge:r.challenge,rpId:rpID,timeout:120000,userVerification:"required"}});
      }
      if(!uuid(request_id))return reply(failure);
      if(action==="enroll_code"){
        if(!/^[0-9]{6}$/.test(pin||""))return reply(failure);
        const r=await db("enroll_code",{...args,pin});if(!r?.ok)return reply(safeFailure(r));
        return reply({ok:true,request_id,options:{challenge:r.challenge,rp:{name:"Pintart Esmalteria",id:rpID},user:{id:r.user_handle,name:"Pintart · "+r.user_handle.slice(0,8),displayName:"Minha conta Pintart"},pubKeyCredParams:[{type:"public-key",alg:-7},{type:"public-key",alg:-257}],timeout:120000,attestation:"none",authenticatorSelection:{authenticatorAttachment:"platform",residentKey:"required",requireResidentKey:true,userVerification:"required"},excludeCredentials:r.exclude_ids.map(id=>({type:"public-key",id}))}});
      }
      if(!credential||credential.type!=="public-key"||!validID(credential.id)||credential.rawId!==credential.id||!credential.response)return reply(failure);
      if(action==="enroll_verify"){
        const r=await db("take_enroll",args);if(!r?.ok)return reply(safeFailure(r));
        const v=await verifyRegistration({response:credential,expectedChallenge:r.challenge,expectedOrigin:origin,expectedRPID:rpID,requireUserVerification:true,supportedAlgorithmIDs:[-7,-257]});
        if(!v.verified||!v.registrationInfo?.credential)return reply(failure);
        const key=v.registrationInfo.credential;
        if(key.id!==credential.id)return reply(failure);
        const done=await db("finish_enroll",{...args,credential_id:key.id,public_key:encode(key.publicKey),counter:key.counter});
        return reply(done?.ok?{ok:true}:safeFailure(done));
      }
      if(action==="auth_verify"){
        if(!b64(credential.response.userHandle)||credential.response.userHandle.length>100)return reply(failure);
        const r=await db("take_auth",{request_id,credential_id:credential.id,user_handle:credential.response.userHandle});
        if(!r?.ok)return reply(safeFailure(r));
        const v=await verifyAuthentication({response:credential,expectedChallenge:r.challenge,expectedOrigin:origin,expectedRPID:rpID,credential:{id:r.credential_id,publicKey:decode(r.public_key),counter:Number(r.counter)},requireUserVerification:true});
        if(!v.verified||!v.authenticationInfo)return reply(failure);
        const done=await db("finish_auth",{request_id,counter:v.authenticationInfo.newCounter});
        return reply(done?.ok&&/^[a-f0-9]{64}$/.test(done.token)?{ok:true,token:done.token}:safeFailure(done));
      }
      return reply(failure);
    }catch{return reply(failure);}
  };
}
