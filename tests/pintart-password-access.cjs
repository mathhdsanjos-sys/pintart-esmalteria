"use strict";
const assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm"),path=require("node:path");
const root=path.resolve(__dirname,"..");
const client=fs.readFileSync(path.join(root,"client/public/studio/portal-cloud.js"),"utf8");
const ui=fs.readFileSync(path.join(root,"client/public/studio/cliente.js"),"utf8");
const html=fs.readFileSync(path.join(root,"client/public/studio/cliente.html"),"utf8");
const edge=fs.readFileSync(path.join(root,"supabase/functions/pintart-password-access/index.ts"),"utf8").replace(":Record<string,string>","").replace("(v:unknown)","(v)").replaceAll(/\)!(?=[;,])/g,")");
function mocked(result){
 let calls=[];const window={PINTART_CONFIG:{url:"https://qa.invalid",publishableKey:"qa"}};
 vm.runInNewContext(client,{window,sessionStorage:{setItem(){},removeItem(){}},fetch:async(url,opts)=>{if(opts.body)calls.push(JSON.parse(opts.body));return {ok:true,json:async()=>url.includes("password-access")?result:{services:[]}}}});
 return {api:window.PintartPortal,calls};
}
async function edgeTest(result,sendOk=true,extra={}){
 let handler,mail=null;
 const ctx={Deno:{serve(fn){handler=fn},env:{get:()=>"qa"}},fetch:async(url,opts)=>{
  if(url.includes("/smtp/email")){mail=JSON.parse(opts.body);return {ok:sendOk};}
  return {ok:true,json:async()=>result};
 },Response,AbortSignal,JSON,Set};
 vm.runInNewContext(edge,ctx);
 const req={method:"POST",headers:new Headers({origin:"https://pintart-esmalteria.pintartesmalteriaa.workers.dev",apikey:"sb_publishable_a04Ifz7XA1DEihgkjIM1Ew_Rxm-6dC2","cf-connecting-ip":"192.0.2.1"}),json:async()=>({cpf:"12345678909",action:"send",...extra})};
 return {body:await (await handler(req)).json(),mail};
}
(async()=>{
 const x=mocked({ok:true,token:"a".repeat(64)});
 await x.api.loginPassword("123.456.789-09","Senha123");
 assert.equal(x.calls[0].cpf,"12345678909");assert.equal(x.calls[0].action,"login");assert.equal(x.calls[0].birth,undefined);
 assert.equal(x.api.hasSession(),true);
 const w=mocked({waiting:true});const sent=await w.api.sendPasswordCode("12345678909");assert.equal(sent.recipientHint,"");assert.equal(sent.cooldown,false);assert.equal(w.calls[0].action,"send");
 const y=mocked({ok:true,token:"b".repeat(64)});await y.api.confirmPassword("12345678909","Nova1234","123456");assert.equal(y.calls[0].pin,"123456");
 await assert.rejects(mocked({ok:false,status:"invalid_credentials"}).api.loginPassword("12345678909","wrong"),/CPF ou senha incorretos/);
 const m=await edgeTest({pin:"123456",recipient:"qa@example.com",waiting:true});assert.equal(m.mail.to[0].email,"qa@example.com");assert.equal(m.body.waiting,true);assert.equal(m.body.pin,undefined);assert.equal(m.body.recipient,undefined);
 const recovery=await edgeTest({pin:"123456",recipient:"qa@example.com",waiting:true,recipient_hint:"qa•••@e•••.com"},true,{recovery:true,recovery_method:"email",recovery_email:"qa@example.com"});assert.equal(recovery.body.recipient_hint,"qa•••@e•••.com");assert.equal(recovery.body.recipient,undefined);assert.equal(recovery.body.pin,undefined);
 const poll=mocked({waiting:true,recipient_hint:"qa•••@e•••.com",cooldown:true});const hint=await poll.api.sendPasswordCode("12345678909",{recovery:true,recovery_method:"email",recovery_email:"qa@example.com"});assert.equal(hint.recipientHint,"qa•••@e•••.com");assert.equal(hint.cooldown,true);assert.equal(poll.calls[0].recovery_method,"email");
 const failed=await edgeTest({pin:"123456",recipient:"qa@example.com",waiting:true},false);assert.equal(failed.body.error,true);
 const limited=await edgeTest({ok:false,status:"rate_limited",retry_after_seconds:125});assert.deepEqual(limited.body,{ok:false,status:"rate_limited",retry_after_seconds:125});assert.equal(limited.mail,null);
 const malformed=await edgeTest({ok:false,status:"rate_limited",retry_after_seconds:-5});assert.equal(malformed.body.retry_after_seconds,undefined);
 const typo=await edgeTest({ok:false,status:"email_typo"});assert.equal(typo.body.status,"email_typo");assert.equal(typo.mail,null);
 await assert.rejects(mocked({ok:false,status:"rate_limited",retry_after_seconds:125}).api.loginPassword("12345678909","Senha123"),err=>err.accessStatus==="rate_limited"&&err.retryAfter===125);
 assert.match(ui,/autocomplete="username"/);assert.match(ui,/current-password/);assert.match(ui,/new-password/);assert.match(ui,/minlength="8"/);assert.match(ui,/data-password-visibility/);
 const login=ui.slice(ui.indexOf("function loginPage("),ui.indexOf("function passwordPage("));assert.doesNotMatch(login,/birthFields|PintartPasskeys/);assert.match(login,/Esqueci minha senha/);assert.match(login,/Primeiro acesso/);
 assert.doesNotMatch(html,/src="\.\/passkeys.js/);
 console.log("PASS: API requests, email privacy, failure handling, password-autofill metadata and login template");
})().catch(e=>{console.error(e);process.exitCode=1});
