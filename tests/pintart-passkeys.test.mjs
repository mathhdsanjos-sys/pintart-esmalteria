import test from "node:test";
import assert from "node:assert/strict";
import {createPasskeyHandler} from "../supabase/functions/pintart-passkeys/handler.mjs";
import fs from "node:fs";
import vm from "node:vm";
const origin="https://pintart.example.com", id="11111111-2222-4333-8444-555555555555",token="a".repeat(64);
const credential={id:"abc",rawId:"abc",type:"public-key",response:{userHandle:"opaqueHandle"}};
const mock=({reg=true,auth=true,dbOverride={}}={})=>{
 const calls=[],mail=[];
 const replies={status:{ok:true,count:1},enroll_start:{ok:true,email:"test@example.invalid",pin:"123456",request_id:id},enroll_code:{ok:true,challenge:"randomchallenge",user_handle:"opaqueHandle",exclude_ids:[]},take_enroll:{ok:true,challenge:"randomchallenge"},finish_enroll:{ok:true},auth_start:{ok:true,request_id:id,challenge:"randomchallenge"},take_auth:{ok:true,challenge:"randomchallenge",credential_id:"abc",public_key:"AQID",counter:0},finish_auth:{ok:true,token},...dbOverride};
 const handler=createPasskeyHandler({origin,db:async(action,args)=>{calls.push({action,args});return replies[action]},sendCode:async(email,pin)=>{mail.push({email,pin});return true},
 verifyRegistration:async opts=>{calls.push({action:"verifyRegistration",args:opts});return{verified:reg,registrationInfo:{credential:{id:"abc",publicKey:Uint8Array.of(1,2,3),counter:0}}}},
 verifyAuthentication:async opts=>{calls.push({action:"verifyAuthentication",args:opts});return{verified:auth,authenticationInfo:{newCounter:1}}}});
 const req=async(body,requestOrigin=origin)=>{const r=await handler(new Request(origin,{method:"POST",headers:{origin:requestOrigin,"content-type":"application/json"},body:JSON.stringify(body)}));return{status:r.status,body:await r.json()}};
 return {req,calls,mail};
};
test("enrollment requires portal session; PIN and email never returned to browser",async()=>{
 const {req,calls,mail}=mock();
 assert.equal((await req({action:"enroll_start"})).body.status,"session_expired");assert.equal(calls.length,0);
 assert.deepEqual((await req({action:"enroll_start",token})).body,{ok:true,request_id:id});
 assert.deepEqual(mail,[{email:"test@example.invalid",pin:"123456"}]);
 const r=await req({action:"enroll_code",token,request_id:id,pin:"123456"});
 assert.equal(r.body.options.authenticatorSelection.userVerification,"required");assert.equal(r.body.options.authenticatorSelection.residentKey,"required");
 assert.equal(r.body.options.rp.id,"pintart.example.com");
 assert.ok(!JSON.stringify(r.body).includes("test@example.invalid"));
});
test("registration is finalized only after challenge, RP ID, origin and user verification are passed to library",async()=>{
 const {req,calls}=mock();
 assert.deepEqual((await req({action:"enroll_verify",token,request_id:id,credential})).body,{ok:true});
 assert.deepEqual(calls.map(x=>x.action),["take_enroll","verifyRegistration","finish_enroll"]);
 const opts=calls[1].args;
 assert.equal(opts.expectedOrigin,origin);assert.equal(opts.expectedRPID,"pintart.example.com");assert.equal(opts.expectedChallenge,"randomchallenge");assert.equal(opts.requireUserVerification,true);
 assert.equal(calls[2].args.public_key,"AQID");
});
test("invalid attestation or assertion never reaches session mint or credential creation",async()=>{
 for(const [action,flag] of [["enroll_verify","reg"],["auth_verify","auth"]]){
  const {req,calls}=mock({[flag]:false});
  assert.equal((await req({action,token,request_id:id,credential})).body.ok,false);
  assert.ok(!calls.some(x=>x.action.startsWith("finish_")));
 }
});
test("authentication accepts only discoverable credential with verified account handle",async()=>{
 const {req,calls}=mock();
 const options=(await req({action:"auth_start"})).body.options;
 assert.equal(options.userVerification,"required");assert.equal(options.rpId,"pintart.example.com");assert.equal(options.allowCredentials,undefined);
 assert.equal((await req({action:"auth_verify",request_id:id,credential:{...credential,response:{}}})).body.ok,false);
 assert.deepEqual((await req({action:"auth_verify",request_id:id,credential})).body,{ok:true,token});
 const verify=calls.find(x=>x.action==="verifyAuthentication").args;
 assert.equal(verify.expectedChallenge,"randomchallenge");assert.equal(verify.requireUserVerification,true);assert.equal(verify.expectedOrigin,origin);assert.deepEqual([...verify.credential.publicKey],[1,2,3]);
 assert.equal(calls.at(-1).args.counter,1);
});
test("untrusted origin and direct RPC mint are refused before touching database",async()=>{
 const {req,calls}=mock();
 assert.equal((await req({action:"auth_start"},"https://evil.example.com")).status,403);
 assert.equal((await req({action:"finish_auth",request_id:id,counter:1})).body.ok,false);
 assert.equal(calls.length,0);
});
test("browser serializes binary WebAuthn fields without saving CPF, birth date or face",()=>{
 const source=fs.readFileSync(new URL("../client/public/studio/passkeys.js",import.meta.url),"utf8");
 const ctx={window:{isSecureContext:true,PublicKeyCredential:function(){}},navigator:{credentials:{}},PublicKeyCredential:function(){},Uint8Array,atob,btoa};vm.runInNewContext(source,ctx);
 const api=ctx.window.PintartPasskeys;
 const bytes=Uint8Array.of(1,2,255),c={id:"AQL_",rawId:bytes.buffer,type:"public-key",response:{clientDataJSON:bytes.buffer,authenticatorData:bytes.buffer,signature:bytes.buffer,userHandle:bytes.buffer},getClientExtensionResults:()=>({})};
 const serialized=api.serialize(c);assert.equal(serialized.rawId,"AQL_");assert.equal(serialized.response.userHandle,"AQL_");assert.deepEqual([...api.requestOptions({challenge:"AQL_"}).challenge],[1,2,255]);
 assert.ok(!source.includes("localStorage"));assert.ok(!source.includes("sessionStorage"));
});
