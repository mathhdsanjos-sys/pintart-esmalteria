"use strict";
// Synthetic authenticator in Chromium; no actual client's credentials, email or database.
const assert=require("node:assert/strict");
const fs=require("node:fs"),path=require("node:path"),crypto=require("node:crypto");
const {chromium}=require("playwright");
const {verifyRegistrationResponse,verifyAuthenticationResponse}=require("@simplewebauthn/server");
const origin="https://pintart-webauthn.invalid",token="a".repeat(64);
const random=()=>crypto.randomBytes(32).toString("base64url");
(async()=>{
 const {createPasskeyHandler}=await import("../supabase/functions/pintart-passkeys/handler.mjs");
 const challenges=new Map(),handle=random();let key=null,minted=0,mailed=0,lastAssertion=null,tamper=false;
 const db=async(action,args)=>{
   let r=challenges.get(args.request_id);
   if(action==="status")return{ok:true,count:key?1:0};
   if(action==="enroll_start"){if(args.token!==token)return{ok:false};const id=crypto.randomUUID();challenges.set(id,{phase:"code",challenge:random()});return{ok:true,request_id:id,email:"synthetic@example.invalid",pin:"123456"};}
   if(action==="enroll_code"){if(args.token!==token||r?.phase!=="code"||args.pin!=="123456")return{ok:false};r.phase="challenge";return{ok:true,challenge:r.challenge,user_handle:handle,exclude_ids:[]};}
   if(action==="take_enroll"){if(r?.phase!=="challenge"||args.token!==token)return{ok:false};r.phase="taken";return{ok:true,challenge:r.challenge};}
   if(action==="finish_enroll"){if(r?.phase!=="taken")return{ok:false};r.phase="done";key={id:args.credential_id,publicKey:args.public_key,counter:args.counter};return{ok:true}}
   if(action==="auth_start"){const id=crypto.randomUUID(),challenge=random();challenges.set(id,{phase:"auth",challenge});return{ok:true,request_id:id,challenge};}
   if(action==="take_auth"){if(r?.phase!=="auth"||args.credential_id!==key?.id||args.user_handle!==handle)return{ok:false};r.phase="taken";return{ok:true,challenge:r.challenge,credential_id:key.id,public_key:key.publicKey,counter:key.counter};}
   if(action==="finish_auth"){if(r?.phase!=="taken")return{ok:false};r.phase="done";key.counter=args.counter;minted++;return{ok:true,token};}
   if(action==="revoke"){key=null;return{ok:true};}
   throw Error("Unexpected action: "+action);
 };
 const handler=createPasskeyHandler({origin,db,sendCode:async()=>{mailed++;return true},verifyRegistration:verifyRegistrationResponse,verifyAuthentication:verifyAuthenticationResponse});
 const call=async body=>{const request=new Request(origin,{method:"POST",headers:{origin,"Content-Type":"application/json"},body:JSON.stringify(body)});return await (await handler(request)).json()};
 const browser=await chromium.launch({headless:true});
 try{
   const page=await browser.newPage({viewport:{width:390,height:844}});page.setDefaultTimeout(20000);
   await page.route("**/*",r=>r.fulfill({status:200,contentType:"text/html",body:'<!doctype html><meta name="viewport" content="width=device-width, initial-scale=1"><main id="setup"></main><button id="login">Entrar</button><p id="result"></p>'}));
   await page.goto(origin);
   const cdp=await page.context().newCDPSession(page);
   await cdp.send("WebAuthn.enable");
   const {authenticatorId}=await cdp.send("WebAuthn.addVirtualAuthenticator",{options:{protocol:"ctap2",transport:"internal",hasResidentKey:true,hasUserVerification:true,isUserVerified:true,automaticPresenceSimulation:true}});
   await page.exposeBinding("__passkeyRpc",async(_,body)=>{
     if(body.action==="auth_verify"){
       lastAssertion=structuredClone(body);
       if(tamper){body=structuredClone(body);const sig=Buffer.from(body.credential.response.signature,"base64url");sig[sig.length-1]^=1;body.credential.response.signature=sig.toString("base64url");}
     }
     return call(body);
   });
   await page.addScriptTag({content:fs.readFileSync(path.resolve(__dirname,"../client/public/studio/passkeys.js"),"utf8")});
   await page.evaluate(token=>{
     const api=async(action,args={})=>{const result=await window.__passkeyRpc({action,...args,token});if(!result.ok)throw Error("Verificação recusada");return result;};
     window.PintartPortal={passkey:api,loginPasskey:async(request_id,credential)=>(await api("auth_verify",{request_id,credential})).token};
     if(!PintartPasskeys.supported())throw Error("WebAuthn unavailable");
     PintartPasskeys.mount(document.getElementById("setup"));
     document.getElementById("login").onclick=async()=>{const p=document.getElementById("result");p.textContent="Verificando";try{p.textContent=(await PintartPasskeys.login())===token?"Entrou":"Token inválido";}catch{p.textContent="Recusado";}};
   },token);
   await page.locator("[data-passkey-start]").click();
   await page.locator("#passkey-code").fill("123456");
   await page.getByRole("button",{name:"Confirmar código",exact:true}).click();
   await page.locator("[data-passkey-confirm]").click();
   await page.getByText("Acesso rápido ativado.",{exact:false}).waitFor({state:"visible"});
   assert.equal(mailed,1);assert.ok(key?.publicKey);assert.equal((await cdp.send("WebAuthn.getCredentials",{authenticatorId})).credentials.length,1);
   await page.locator("#login").click();await page.getByText("Entrou",{exact:true}).waitFor();assert.equal(minted,1);
   const replay=await call(lastAssertion);assert.equal(replay.ok,false);assert.equal(minted,1);
   tamper=true;
   await page.locator("#login").click();await page.getByText("Recusado",{exact:true}).waitFor();assert.equal(minted,1);
   console.log("WebAuthn real: chave residente com verificação do usuário criada, autenticação autenticada, assinatura adulterada e replay rejeitados.");
 }finally{await browser.close()}
})().catch(err=>{console.error(err);process.exitCode=1});
