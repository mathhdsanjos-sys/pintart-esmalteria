"use strict";
(()=>{
 const supported=()=>window.isSecureContext&&typeof window.PublicKeyCredential==="function"&&typeof navigator.credentials?.get==="function"&&typeof navigator.credentials?.create==="function";
 const apple=()=>/iPhone|iPad|iPod/.test(navigator.userAgent)||navigator.platform==="MacIntel"&&navigator.maxTouchPoints>1;
 const label=()=>apple()?"Face ID / Touch ID":"Biometria do aparelho";
 const api=()=>window.PintartPortal;
 const decode=s=>Uint8Array.from(atob(s.replace(/-/g,"+").replace(/_/g,"/").padEnd(Math.ceil(s.length/4)*4,"=")),x=>x.charCodeAt(0));
 const encode=b=>btoa(String.fromCharCode(...new Uint8Array(b))).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
 function creationOptions(options){
   if(typeof PublicKeyCredential.parseCreationOptionsFromJSON==="function")return PublicKeyCredential.parseCreationOptionsFromJSON(options);
   return {...options,challenge:decode(options.challenge),user:{...options.user,id:decode(options.user.id)},excludeCredentials:options.excludeCredentials.map(x=>({...x,id:decode(x.id)}))};
 }
 function requestOptions(options){
   if(typeof PublicKeyCredential.parseRequestOptionsFromJSON==="function")return PublicKeyCredential.parseRequestOptionsFromJSON(options);
   return {...options,challenge:decode(options.challenge)};
 }
 function serialize(c){
   if(!c)throw Error("A confirmação foi cancelada.");
   if(typeof c.toJSON==="function")return c.toJSON();
   const r=c.response, result={id:c.id,rawId:encode(c.rawId),type:c.type,clientExtensionResults:c.getClientExtensionResults(),response:{clientDataJSON:encode(r.clientDataJSON)}};
   if(c.authenticatorAttachment)result.authenticatorAttachment=c.authenticatorAttachment;
   if(r.attestationObject){result.response.attestationObject=encode(r.attestationObject);if(typeof r.getTransports==="function")result.response.transports=r.getTransports();}
   else Object.assign(result.response,{authenticatorData:encode(r.authenticatorData),signature:encode(r.signature),userHandle:r.userHandle?encode(r.userHandle):null});
   return result;
 }
 function friendly(err){
   if(["NotAllowedError","AbortError"].includes(err?.name))return "A biometria foi cancelada ou não está disponível. Você pode entrar com CPF e data de nascimento.";
   if(err?.name==="InvalidStateError")return "Este acesso já está cadastrado neste aparelho. Tente entrar com a biometria.";
   return err?.message||"Não foi possível concluir a confirmação.";
 }
 async function login(){
   const challenge=await api().passkey("auth_start");
   const credential=await navigator.credentials.get({publicKey:requestOptions(challenge.options)});
   return api().loginPasskey(challenge.request_id,serialize(credential));
 }
 function mount(target){
   if(!target||!supported())return;
   target.innerHTML='<h3>Acesso rápido</h3><p class="small muted">Entre com a confirmação do próprio aparelho sem digitar seu CPF. Ative após confirmar seu e-mail.</p><div class="actions"><button type="button" class="btn" data-passkey-start>Ativar '+label()+'</button><button type="button" class="btn" data-passkey-revoke hidden>Desativar em todos os aparelhos</button></div><form data-passkey-code hidden><div class="field"><label for="passkey-code">Código enviado por e-mail</label><input id="passkey-code" inputmode="numeric" autocomplete="one-time-code" maxlength="6" pattern="[0-9]{6}" required></div><button type="submit" class="btn primary">Confirmar código</button></form><button type="button" data-passkey-confirm class="btn primary" hidden>Confirmar no aparelho</button><p class="small" data-passkey-status role="status" aria-live="polite"></p>';
   const start=target.querySelector("[data-passkey-start]"),revoke=target.querySelector("[data-passkey-revoke]"),code=target.querySelector("[data-passkey-code]"),confirmButton=target.querySelector("[data-passkey-confirm]"),status=target.querySelector("[data-passkey-status]");
   let requestId=null,options=null,working=false;
   const say=t=>{status.textContent=t};
   const run=async fn=>{
     if(working)return;working=true;const controls=[start,revoke,confirmButton,...code.querySelectorAll("input,button")];controls.forEach(x=>x.disabled=true);
     try{await fn()}catch(err){say(friendly(err))}finally{working=false;controls.forEach(x=>x.disabled=false)}
   };
   async function refresh(){
     const r=await api().passkey("status");if(!target.isConnected)return;
     revoke.hidden=!(r.count>0);
     say(r.count? "Acesso rápido ativado. Você também pode cadastrar outro aparelho.":"Acesso rápido ainda não ativado.");
   }
   start.onclick=()=>run(async()=>{
     const r=await api().passkey("enroll_start");requestId=r.request_id;options=null;confirmButton.hidden=true;code.hidden=false;code.reset();
     say("Enviamos um código de segurança ao seu e-mail cadastrado. Ele vale por 10 minutos.");
   });
   code.onsubmit=event=>{
     event.preventDefault();const pin=code.querySelector("input").value;
     run(async()=>{const r=await api().passkey("enroll_code",{request_id:requestId,pin});options=r.options;code.reset();code.hidden=true;confirmButton.hidden=false;say("Toque no botão abaixo para confirmar com o aparelho.")});
   };
   // Separate, explicit interaction preserves the native biometric user gesture.
   confirmButton.onclick=()=>run(async()=>{
     if(!options)return;const credential=await navigator.credentials.create({publicKey:creationOptions(options)});
     await api().passkey("enroll_verify",{request_id:requestId,credential:serialize(credential)});
     requestId=null;options=null;confirmButton.hidden=true;await refresh();
   });
   revoke.onclick=()=>run(async()=>{
     if(!window.confirm("Desativar o acesso rápido de todos os aparelhos desta conta? Você ainda poderá entrar com CPF e data de nascimento."))return;
     await api().passkey("revoke");requestId=null;options=null;code.hidden=true;confirmButton.hidden=true;await refresh();
   });
   refresh().catch(err=>{if(target.isConnected)say(friendly(err))});
 }
 window.PintartPasskeys=Object.freeze({supported,label,login,mount,friendly,creationOptions,requestOptions,serialize});
})();
