"use strict";
(() => {
 const root=document.getElementById("customer-app");
 const api=window.PintartPortal;
 const e=v=>String(v??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
 const money=v=>Number(v).toLocaleString("pt-BR",{style:"currency",currency:"BRL"});
 const date=v=>String(v).split("-").reverse().join("/");
 let catalog=null, quote=null, selectedInspiration=null, busy=false, studentMode=false, factors=[],productObserver=null,productSeen=new Set();
 let appointmentScope='upcoming',appointmentMonth='';
 const fragment=new URLSearchParams(location.hash.slice(1));
 let receiptKey=/^[a-f0-9]{64}$/.test(fragment.get("recibo")||"")?fragment.get("recibo"):null;
 const inviteType=fragment.get("type");
 const inviteTokens=["invite","recovery"].includes(inviteType)&&fragment.has("access_token")&&fragment.has("refresh_token")?
   {access_token:fragment.get("access_token"),refresh_token:fragment.get("refresh_token"),expires_at:Number(fragment.get("expires_at")),expires_in:Number(fragment.get("expires_in"))}:null;
 if(location.hash)window.history.replaceState(null,"",location.pathname+location.search);
 const msg=s=>{if(catalog&&!api.hasSession()){studentMode?studentLoginPage(s):loginPage(s);return}const m=document.getElementById("customer-message");if(m)m.textContent=s};
  let accessMessageEpoch=0;
  const emailTypos={"gmail.com.br":"gmail.com","gmail.con":"gmail.com","gmail.comm":"gmail.com","gmail.co":"gmail.com","gmai.com":"gmail.com","gmial.com":"gmail.com","gmaill.com":"gmail.com","gnail.com":"gmail.com","gmail.cmo":"gmail.com","hotmial.com":"hotmail.com","hotmail.con":"hotmail.com","outlok.com":"outlook.com","outlook.con":"outlook.com","yahoo.con":"yahoo.com"};
  function emailSuggestion(value){const domain=String(value||"").trim().toLowerCase().split("@")[1];return Object.prototype.hasOwnProperty.call(emailTypos,domain)?emailTypos[domain]:""}
  function checkAccessEmail(value){const email=String(value||"").trim();const suggestion=emailSuggestion(email);if(suggestion)throw Error("Confira o e-mail: você quis dizer @"+suggestion+"? Corrija o endereço antes de continuar.");return email}
  function watchAccessEmail(input){
    if(!input)return;const hint=document.createElement("small");hint.className="muted";hint.id=input.id+"-hint";hint.setAttribute("role","status");input.setAttribute("aria-describedby",hint.id);input.after(hint);
    const sync=()=>{const suggestion=emailSuggestion(input.value);hint.textContent=suggestion?"Você quis dizer @"+suggestion+"? Confira o endereço.":"";};input.addEventListener("input",sync);input.addEventListener("blur",sync);sync();
  }
  function accessError(form,err){
    const epoch=++accessMessageEpoch;
    if(!Number.isFinite(err.retryAfter)||err.retryAfter<=0){msg(err.message);return}
    const until=Date.now()+err.retryAfter*1000;
    const tick=()=>{
      if(epoch!==accessMessageEpoch||!form.isConnected)return;
      const remaining=Math.max(0,Math.ceil((until-Date.now())/1000));
      if(!remaining){msg("Você já pode tentar novamente. Confira os dados antes de enviar.");return;}
      const mins=Math.ceil(remaining/60),h=Math.floor(mins/60),m=mins%60;
      const duration=h?h+"h"+(m?" "+m+"min":""):remaining<60?remaining+"s":mins+"min";
      msg("Muitas tentativas. Aguarde "+duration+" para tentar novamente. Se persistir, fale com a Raquel.");
      setTimeout(tick,remaining<60?1000:Math.min(15000,remaining*1000));
    };tick();
  }
  function lock(form,fn){
   if(busy)return;++accessMessageEpoch;
   // Keep credential inputs enabled while submitting: disabling them makes them
   // disappear from the native password manager's view of the successful form.
   // The busy guard and disabled buttons still prevent duplicate requests.
   busy=true;const nativeAuth=form.matches("[data-native-auth]");
   const disabledBefore=new Map(Array.from(form.querySelectorAll(nativeAuth?"button":"button, input, select, textarea"),x=>[x,x.disabled]));disabledBefore.forEach((_,x)=>x.disabled=true);
   Promise.resolve().then(fn).catch(err=>{const box=form.querySelector("#pin-box");if(box){
       if(err.firstAccessPending){box.hidden=false;const label=box.querySelector("label");if(label)label.textContent=err.recovery?"Código de segurança":"Código do primeiro acesso";form.querySelector('[type="submit"]').textContent="Confirmar código";const resend=form.querySelector("#signup-resend");if(resend)resend.hidden=false;}
       else if(err.accessStatus&&err.accessStatus!=="rate_limited"){box.hidden=true;const input=box.querySelector("input");if(input)input.value="";form.querySelector('[type="submit"]').textContent=form.id==="customer-registration"?"Criar perfil":"Entrar";const resend=form.querySelector("#signup-resend");if(resend)resend.hidden=true;}
     }accessError(form,err)}).finally(()=>{
     busy=false;disabledBefore.forEach((wasDisabled,x)=>{if(x.isConnected)x.disabled=wasDisabled});
   });
 }
 // The CPF is the username, never a contact/telephone field. Leave credential
 // fields to the browser's normal keyboard/autofill and normalize only at submit.
 function cpfField(credentials=false){return '<div class="field"><label for="cpf-login">CPF</label><input id="cpf-login" name="cpf" type="text" autocomplete="username" autocapitalize="none" autocorrect="off" spellcheck="false" '+(credentials?'':'inputmode="numeric" ')+'placeholder="000.000.000-00" required></div>'}
 function cpfValue(value){
   const raw=String(value??"").trim();
   const digits=raw.replace(/[^0-9]/g,"");
   if(!/^[0-9.\s-]+$/.test(raw)||digits.length!==11)throw Error("Informe um CPF com 11 dígitos.");
   return digits;
 }
 function passwordHelp(){return '<details class="small muted"><summary>Face ID ou senha salva</summary><p>Toque no campo Senha e escolha a conta sugerida ou a opção Senhas do teclado. Se tiver salvo o CPF e a senha, o iPhone poderá preenchê-los após confirmar com Face ID. Se não aparecer, confira Ajustes › Geral › Preenchimento Automático e Senhas. Se estiver dentro do WhatsApp ou Instagram, abra o portal no Safari. Ao entrar manualmente, aceite salvar a senha quando o aparelho oferecer.</p></details>'}

 function pinField(){return '<div class="field" id="pin-box" hidden><label for="pin">Código do primeiro acesso</label><input id="pin" name="pin" autocomplete="one-time-code" inputmode="numeric" maxlength="6" pattern="[0-9]{6}"></div>'}
 function phoneField(){return '<div class="field"><label for="phone">WhatsApp com código do país e DDD</label><input type="tel" id="phone" name="phone" autocomplete="tel" inputmode="tel" value="+55" placeholder="+55 (47) 99999-9999" maxlength="30" required><small class="muted">Brasil: +55 · informe o DDD da sua região e o número.</small></div>'}
 function phoneInput(form){form.elements.phone?.addEventListener("blur",()=>{try{form.elements.phone.value=window.PintartPhone.displayPhone(form.elements.phone.value)}catch{}})}
 // Use explicit day/month/year selections so the browser locale cannot invert a date.
 function birthFields(){
   const year=Number(new Date().toLocaleDateString("sv-SE",{timeZone:"America/Sao_Paulo"}).slice(0,4));
   const months=["Janeiro","Fevereiro","Março","Abril","Maio","Junho","Julho","Agosto","Setembro","Outubro","Novembro","Dezembro"];
   const opts=(values,label)=>'<option value="">'+label+'</option>'+values.map(([v,l])=>'<option value="'+e(v)+'">'+e(l)+'</option>').join("");
   return '<fieldset class="field birth-fieldset"><legend>Data de nascimento</legend><div class="birth-parts"><label for="birth-day">Dia<select id="birth-day" name="birth_day" required autocomplete="bday-day">'+opts(Array.from({length:31},(_,i)=>[i+1,i+1]),"Dia")+'</select></label><label for="birth-month">Mês<select id="birth-month" name="birth_month" required autocomplete="bday-month">'+opts(months.map((m,i)=>[i+1,m]),"Mês")+'</select></label><label for="birth-year">Ano<select id="birth-year" name="birth_year" required autocomplete="bday-year">'+opts(Array.from({length:year-1899},(_,i)=>[year-i,year-i]),"Ano")+'</select></label></div></fieldset>';
 }
 function birthValue(fields){
   const d=Number(fields.get("birth_day")),m=Number(fields.get("birth_month")),y=Number(fields.get("birth_year"));
   const today=new Date().toLocaleDateString("sv-SE",{timeZone:"America/Sao_Paulo"});
   const iso=String(y).padStart(4,"0")+"-"+String(m).padStart(2,"0")+"-"+String(d).padStart(2,"0");
   const dt=new Date(Date.UTC(y,m-1,d));
   if(![d,m,y].every(Number.isInteger)||y<1900||y>Number(today.slice(0,4))||m<1||m>12||d<1||d>31||dt.getUTCFullYear()!==y||dt.getUTCMonth()!==m-1||dt.getUTCDate()!==d||iso>today)throw Error("Selecione uma data de nascimento válida.");
   return iso;
 }
 // UI stays available after login/logout; the browser owns the installation permission.
 function customerHeroActions(){
   return '<div class="customer-hero-actions"><button class="btn customer-notification-reminder" type="button" data-customer-push-reminder aria-controls="customer-notifications" hidden disabled>'+overviewIcon("bell")+'<span>Ativar notificações</span></button>'+customerInstallButton()+'</div>';
 }
 function customerInstallButton(){
   return '<div class="customer-install-options"><button class="btn customer-install-button" type="button" data-pintart-install aria-haspopup="dialog"><span>Instalar app Pintart</span></button></div>';
 }
 // Keep the native password input (including iOS/Android autofill metadata);
 // revealing is local, explicit, and never changes the submitted value.
 function passwordInput(id,name,autocomplete,label){
   return '<div class="password-control"><input id="'+id+'" name="'+name+'" type="password" autocomplete="'+autocomplete+'" minlength="8" maxlength="128" required autocapitalize="none" autocorrect="off" spellcheck="false"><button type="button" class="password-visibility" data-password-visibility aria-controls="'+id+'" aria-pressed="false" data-password-label="'+label+'" aria-label="Mostrar '+label+'" title="Mostrar '+label+'"><svg viewBox="0 0 24 24" width="22" height="22" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M2 12s3.6-7 10-7 10 7 10 7-3.6 7-10 7-10-7-10-7Z"/><circle cx="12" cy="12" r="3"/><path class="password-visibility-slash" d="M3 3l18 18"/></svg></button></div>';
 }
 root.addEventListener("click",ev=>{
   const button=ev.target.closest?.("[data-password-visibility]");
   if(!button||button.disabled)return;
   const input=document.getElementById(button.getAttribute("aria-controls"));
   if(!input||!root.contains(input))return;
   const visible=input.type==="password";
   input.type=visible?"text":"password";
   button.setAttribute("aria-pressed",String(visible));
   const label=(visible?"Ocultar ":"Mostrar ")+button.dataset.passwordLabel;
   button.setAttribute("aria-label",label);button.title=label;
 });
 function passwordField(isNew=false){return '<div class="field"><label for="customer-password">'+(isNew?'Crie sua senha':'Senha')+'</label>'+passwordInput("customer-password","password",isNew?"new-password":"current-password","senha")+(isNew?'<small class="muted">Use pelo menos 8 caracteres, incluindo letras. Não use sua data de nascimento.</small>':'')+'</div>'}
 function confirmField(){return '<div class="field"><label for="confirm-password">Confirme a senha</label>'+passwordInput("confirm-password","confirm_password","new-password","confirmação de senha")+'</div>'}
 function checkPassword(f){
   const password=String(f.get("password")||"");
   if(password!==f.get("confirm_password"))throw Error("As senhas não coincidem.");
   if(Array.from(password).length<8||Array.from(password).length>128||!/\p{L}/u.test(password))throw Error("Escolha uma senha de 8 a 128 caracteres, incluindo letras.");
   return password;
 }
 function loginPage(message=""){
   studentMode=false;
   imageObserver?.disconnect();productObserver?.disconnect();productSeen.clear();catalog=null;quote=null;factors=[];activeAcademy=null;
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Área da cliente</h1><p class="muted">'+(receiptKey?'<strong>Entre para acessar seu recibo de pagamento.</strong>':'Entre com seu CPF e senha.')+'</p><form id="customer-login" method="post" autocomplete="on" data-native-auth>'+cpfField(true)+passwordField()+'<div id="customer-message" role="status" class="auth-message">'+e(message)+'</div><button class="btn primary" type="submit">Entrar</button>'+passwordHelp()+'<button class="btn" id="forgot-password" type="button">Esqueci minha senha</button><button class="btn" id="first-password" type="button">Primeiro acesso ou cadastro</button><p class="small muted first-access-hint">Crie sua senha ou faça seu cadastro, mesmo sem agendar.</p></form>'+(receiptKey?'':'<div class="auth-shortcuts"><button class="btn" id="student-entry" type="button">Área da aluna</button>'+customerInstallButton()+'</div>')+'</section></div>';
   const form=root.querySelector("form");
   root.querySelector("#forgot-password").onclick=()=>passwordPage(true,form.elements.cpf.value);
   root.querySelector("#first-password").onclick=()=>firstAccessPage(form.elements.cpf.value);
   const studentEntry=root.querySelector("#student-entry");if(studentEntry)studentEntry.onclick=()=>openStudentLogin();
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{
     catalog=await api.loginPassword(cpfValue(f.get("cpf")),f.get("password"));await showPage()
   })};
 }
 function firstAccessPage(cpf=""){
   if(busy)return;
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Primeiro acesso</h1><p class="muted">Vamos preparar seu acesso à Pintart. Informe seu CPF e escolha a opção que se aplica ao seu cadastro.</p><form id="customer-first-access" method="post" autocomplete="on">'+cpfField()+'<fieldset class="first-access-options"><legend>Você já tem cadastro no estúdio?</legend><label class="first-access-option"><input type="radio" name="access_kind" value="existing" required><span><strong>Já tenho cadastro com a Raquel</strong><small>Mesmo que nunca tenha entrado no portal. Vou criar minha senha.</small></span></label><label class="first-access-option"><input type="radio" name="access_kind" value="new" required><span><strong>Quero fazer meu cadastro</strong><small>Para quem ainda não possui perfil. Se já houver cadastro, vamos orientar você a criar a senha.</small></span></label></fieldset><div id="customer-message" role="status" class="auth-message"></div><button class="btn primary" type="submit">Continuar</button><button class="btn" type="button" id="back-first-access">Voltar</button></form></section></div>';
   const form=root.querySelector("#customer-first-access");form.elements.cpf.value=cpf;
   root.querySelector("#back-first-access").onclick=()=>{if(!busy)loginPage()};
   form.onsubmit=ev=>{
     ev.preventDefault();if(busy||!form.reportValidity())return;
     const v=new FormData(form);let id;try{id=cpfValue(v.get("cpf"))}catch(err){msg(err.message);return}
     if(v.get("access_kind")==="existing")passwordPage(false,id);else if(v.get("access_kind")==="new")void registrationPage(id);
   };
 }
 function passwordPage(recovery,cpf="",sent=false,message="",fromRegistration=false,delivery={}){
   if(busy&&!sent&&!fromRegistration)return;
   const identity=recovery&&!sent?'<fieldset class="first-access-options"><legend>Como você quer confirmar seu cadastro?</legend><label class="first-access-option"><input type="radio" name="recovery_method" value="email" checked><span><strong>Sei meu e-mail cadastrado</strong><small>Confirme o e-mail para solicitar o código.</small></span></label><label class="first-access-option"><input type="radio" name="recovery_method" value="details"><span><strong>Não lembro meu e-mail</strong><small>Confirme a data de nascimento e o final do celular cadastrado.</small></span></label></fieldset><fieldset id="recovery-email-fields" class="field"><label for="recovery-email">E-mail cadastrado</label><input id="recovery-email" name="recovery_email" type="email" maxlength="254" autocomplete="email" required></fieldset><fieldset id="recovery-details-fields" class="field" hidden disabled>'+birthFields()+'<label for="recovery-phone-last4">Últimos 4 dígitos do celular cadastrado</label><input id="recovery-phone-last4" name="phone_last4" type="text" inputmode="numeric" maxlength="4" pattern="[0-9]{4}" autocomplete="off" placeholder="1234" required></fieldset><p class="small muted">Por segurança, o código de 6 dígitos será enviado apenas ao e-mail registrado no estúdio. Se não tiver mais acesso ao e-mail, fale com a Raquel para atualizar o cadastro.</p>':'';
   const intro=sent?(delivery.recipientHint?(delivery.cooldown?'Código já solicitado para ':'Enviamos um código de seis dígitos para ')+'<strong>'+e(delivery.recipientHint)+'</strong>. O código vale por 10 minutos. Confira também o spam.':'Se o CPF estiver cadastrado com um e-mail válido, você receberá um código de seis dígitos. Se não receber, confirme seus dados com a Raquel.'):(recovery?'Informe seu CPF e confirme seus dados para recuperar o acesso.':'Informe seu CPF para receber um código no e-mail cadastrado.');
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>'+(recovery?'Recuperar senha':'Crie sua senha')+'</h1><p class="muted">'+intro+'</p><form id="password-flow" method="post" autocomplete="on" data-native-auth>'+(sent?'<div class="field"><label for="password-code">Código de confirmação</label><input id="password-code" name="pin" autocomplete="one-time-code" inputmode="numeric" maxlength="6" pattern="[0-9]{6}" required></div>'+cpfField(true)+passwordField(true)+confirmField():cpfField()+identity)+'<div id="customer-message" role="status" class="auth-message">'+e(message)+'</div><button type="submit" class="btn primary">'+(sent?'Salvar senha e entrar':'Enviar código por e-mail')+'</button>'+(sent?'<button class="btn" type="button" id="resend-password">Solicitar outro código</button>':'')+(recovery&&!sent?'<button class="btn" type="button" id="create-from-recovery">Ainda não tenho cadastro</button>':'')+'<button class="btn" type="button" id="back-password">Voltar</button></form></section></div>';
   const form=root.querySelector("#password-flow");form.elements.cpf.value=cpf;
   if(recovery&&!sent){
     const email=form.querySelector("#recovery-email-fields"),details=form.querySelector("#recovery-details-fields");watchAccessEmail(form.elements.recovery_email);
     const sync=()=>{const byEmail=form.elements.recovery_method.value==="email";email.hidden=email.disabled=!byEmail;details.hidden=details.disabled=byEmail;email.style.display=byEmail?"":"none";details.style.display=byEmail?"none":"";};
     form.querySelectorAll('[name="recovery_method"]').forEach(el=>el.addEventListener("change",sync));sync();
     form.querySelector("#create-from-recovery").onclick=()=>{if(!busy)void registrationPage(form.elements.cpf.value)};
   }
   root.querySelector("#back-password").onclick=()=>{if(!busy)loginPage()};
   root.querySelector("#resend-password")?.addEventListener("click",()=>{if(!busy)passwordPage(recovery,form.elements.cpf.value,false)});
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{
     const id=cpfValue(f.get("cpf"));
     if(!sent){
       let extra={};
       if(recovery){
         const method=String(f.get("recovery_method")||"");
         if(method==="email")extra={recovery:true,recovery_method:"email",recovery_email:checkAccessEmail(f.get("recovery_email"))};
         else if(method==="details"){const last4=String(f.get("phone_last4")||"");if(!/^[0-9]{4}$/.test(last4))throw Error("Informe somente os quatro últimos dígitos do celular.");extra={recovery:true,recovery_method:"details",birth:birthValue(f),phone_last4:last4};}
         else throw Error("Escolha como deseja confirmar seu cadastro.");
       }
       const info=await api.sendPasswordCode(id,extra);passwordPage(recovery,id,true,"",false,info||{});return
     }
     if(id!==cpfValue(cpf))throw Error("O CPF foi alterado. Solicite outro código para este CPF.");
     catalog=await api.confirmPassword(id,checkPassword(f),f.get("pin"));await showPage();
   })};
 }

 function openStudentLogin(){
   if(busy)return;history.replaceState(null,"",location.pathname+"?aluna=1");studentLoginPage();
 }
 function openCustomerLogin(){
   if(busy)return;history.replaceState(null,"",location.pathname);loginPage();
 }
 function studentLoginPage(message=""){
   studentMode=true;imageObserver?.disconnect();productObserver?.disconnect();productSeen.clear();catalog=null;quote=null;factors=[];activeAcademy=null;
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Área da aluna</h1><p class="muted">Acesse os cursos que a Raquel liberou para você. Use o código de aluna recebido no convite, o CPF e sua senha.</p><form id="student-login" method="post" autocomplete="on" data-native-auth><div class="field"><label for="student-code">Código de aluna</label><input id="student-code" name="code" type="text" placeholder="PTA-…" maxlength="40" autocomplete="off" spellcheck="false" autocapitalize="characters" required><small class="muted">Copie o código do convite. Não é o código de validação de certificado.</small></div>'+cpfField(true)+passwordField()+'<div id="customer-message" role="status" class="auth-message">'+e(message)+'</div><button class="btn primary" type="submit">Entrar na Área da aluna</button><button class="btn" type="button" id="student-back">Voltar à área da cliente</button></form></section></div>';
   const form=root.querySelector("#student-login");phoneInput(form);
   root.querySelector("#student-back").onclick=()=>openCustomerLogin();
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{
     const code=String(f.get("code")||"").trim().toUpperCase();
     if(!/^PTA-[0-9A-F]{20}$/.test(code))throw Error("Confira o código de aluna. Copie e cole o código PTA enviado pela Raquel.");
     catalog=await api.loginStudent(cpfValue(f.get("cpf")),f.get("password"),code);await showPage();
   })};
 }
 const acceptanceItems=items=>(items||[]).map(x=>({kind:x.kind,id:x.id,version:x.version}));
 const isStudioRulesItem=x=>x?.kind==="term"&&x.id==="studio-rules";
 function requirementsFields(items){return items.length?'<fieldset class="portal-requirements"><legend>Leia e confirme cada item</legend>'+items.map((x,i)=>isStudioRulesItem(x)?'<section class="rules-ack-item"><div class="rules-ack-copy">'+rulesMarkup(x.text,true)+'</div><label class="customer-consent rules-ack-confirm"><input type="checkbox" name="ack'+i+'" required><span>Li e estou ciente das regras do estúdio.</span></label></section>':'<label class="customer-consent"><input type="checkbox" name="ack'+i+'" required><span>'+(x.title?'<strong>'+e(x.title)+'</strong> ':'')+e(x.text)+'</span></label>').join("")+'</fieldset>':''}
 async function registrationPage(cpf=""){
  if(busy)return;busy=true;catalog=null;quote=null;factors=[];activeAcademy=null;
  root.innerHTML='<div class="auth-wrap"><section class="auth-card"><p>Carregando termo de compromisso…</p></section></div>';
  let terms;
  try{terms=await api.publicTerms();if(!Array.isArray(terms))throw Error("Termo indisponível.")}catch(err){busy=false;loginPage("Não foi possível carregar o termo. Tente novamente.");return}finally{busy=false;}
  root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Crie seu perfil</h1><p class="muted">Cadastre-se mesmo sem agendar um atendimento. Confirme seu e-mail uma única vez. Depois, entre com CPF e senha.</p><form id="customer-registration" method="post" autocomplete="on" data-native-auth><div class="field"><label for="signup-name">Nome completo</label><input id="signup-name" name="name" type="text" autocomplete="name" maxlength="120" minlength="3" required></div>'+phoneField()+birthFields()+cpfField(true)+passwordField(true)+confirmField()+pinField()+'<div class="field"><label for="signup-email">E-mail</label><input id="signup-email" name="email" type="email" autocomplete="email" maxlength="254" required></div><label class="customer-consent"><input type="checkbox" name="accept" required><span>Confirmo que os dados são meus e autorizo seu uso pelo estúdio para manter meu cadastro e os atendimentos.</span></label>'+requirementsFields(terms)+'<div id="customer-message" role="status" class="auth-message"></div><button type="submit" class="btn primary">Criar perfil</button><button type="button" class="btn" id="signup-resend" hidden>Solicitar outro código</button><button id="back-login" type="button" class="btn">Voltar</button></form></section></div>';
  const form=root.querySelector("form");form.elements.cpf.value=cpf;phoneInput(form);watchAccessEmail(form.elements.email);
  const resetCode=()=>{const box=form.querySelector("#pin-box");if(!box.hidden){box.hidden=true;form.elements.pin.value="";form.querySelector("#signup-resend").hidden=true;form.querySelector('[type="submit"]').textContent="Criar perfil";msg("Dados alterados. Solicite um novo código para confirmar o cadastro.");}};
  form.elements.email.addEventListener("input",resetCode);form.elements.cpf.addEventListener("input",resetCode);
  form.querySelector("#signup-resend").onclick=()=>{if(busy)return;form.elements.pin.value="";form.requestSubmit()};
  root.querySelector("#back-login").onclick=()=>{if(!busy)firstAccessPage(form.elements.cpf.value)};
  form.onsubmit=ev=>{ev.preventDefault();const v=new FormData(form);lock(form,async()=>{
    try{catalog=await api.registerPhone({cpf:cpfValue(v.get("cpf")),pin:v.get("pin"),password:checkPassword(v),name:v.get("name"),phone:v.get("phone"),birth:birthValue(v),email:checkAccessEmail(v.get("email")),accept:v.get("accept")==="on",terms:acceptanceItems(terms)});}
    catch(err){
      if(err.accessStatus==="already_registered"){passwordPage(false,v.get("cpf"),false,"Este CPF já possui cadastro. Confirme seu e-mail cadastrado para criar a senha, sem cadastrar outro perfil.",true);return;}
      throw err;
    }
    await showPage();
  })};
 }
 function mfaPage(){
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Confirme seu acesso</h1><form><div class="field"><label for="factor">Autenticador</label><select id="factor" name="factor">'+factors.map(f=>'<option value="'+e(f.id)+'">'+e(f.name)+'</option>').join("")+'</select></div><div class="field"><label for="code">Código de seis dígitos</label><input id="code" name="code" inputmode="numeric" autocomplete="one-time-code" pattern="[0-9]{6}" maxlength="6" required></div><div id="customer-message" role="status"></div><button class="btn primary" type="submit">Verificar</button><button class="btn" type="button" id="back">Voltar</button></form></section></div>';
   const form=root.querySelector("form");
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{catalog=await api.verify(f.get("factor"),f.get("code"));await showPage()})};
   root.querySelector("#back").onclick=async()=>{await logoutCustomer();loginPage()};
 }
 // A decisão de receber notificações pertence ao aparelho, não à sessão de login.
 async function logoutCustomer(){formsPendingCount=0;relationshipUnreadCount=0;window.PintartForms?.close();await api.logout()}
 const kindLabel=kind=>kind==="cancel"?"Cancelamento":kind==="reschedule"?"Reagendamento":"Reserva";
 function arrivalDescription(arrival,scheduled){
   const minute=t=>{const a=String(t||"").split(":").map(Number);return a.length===2&&a.every(Number.isFinite)?a[0]*60+a[1]:NaN};
   const diff=minute(arrival)-minute(scheduled);
   return !Number.isFinite(diff)?"Horário registrado":diff>0?diff+" min de atraso":diff<0?Math.abs(diff)+" min de antecedência":"No horário";
 }
 function customerTrackingActor(origin){return origin==="online"?"Cliente pelo portal":origin==="manual"?"Profissional":"Origem não identificada"}
 function customerTrackingDate(value){const d=new Date(value||"");return isNaN(d)?"Não registrado":d.toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",dateStyle:"short",timeStyle:"short"})}
 function customerAppointmentTracking(r){
   const t=r.tracking;if(!t||typeof t!=="object")return "";
   const author=t.origin==="online"?"Agendado por você pelo portal":t.origin==="manual"?"Agendado pela profissional":"Origem não registrada";
   const active=["Pendente","Confirmado"].includes(r.status),presence=t.presence_status==="confirmed"?"Presença confirmada":"Presença a confirmar";
   return '<div class="customer-booking-tracking"><p><strong>'+e(author)+'</strong></p><p class="small muted">Criado em: '+e(customerTrackingDate(t.created_at))+'</p>'+(active?'<p class="small">'+e(presence)+' · independente da reserva do horário</p>':'')+'</div>';
 }
 function customerAppointmentTimeline(r){
   const list=Array.isArray(r.timeline)?r.timeline:[];
   const statusLabel=v=>({pending:"A confirmar",confirmed:"Confirmado","No show":"Não compareceu"}[v]||v||"—");
   const rows=list.map(x=>{
     let label="";
     if(x.kind==="reschedule")label="Reagendamento: "+date(x.old_date)+" às "+x.old_time+" → "+date(x.new_date)+" às "+x.new_time;
     if(x.kind==="status")label="Situação do agendamento: "+statusLabel(x.old_status)+" → "+statusLabel(x.new_status);
     if(x.kind==="presence")label="Confirmação de presença: "+statusLabel(x.old_status)+" → "+statusLabel(x.new_status);
     if(x.kind==="attendance"){const a=x.attendance||{};label=a.arrival?"Chegada: "+a.arrival+" · "+arrivalDescription(a.arrival,x.time):"Registro de pontualidade atualizado";if(a.start)label+=" · início "+a.start;if(a.end)label+=" · término "+a.end;}
     return label?'<li><strong>'+e(label)+'</strong><small class="muted">'+e(customerTrackingActor(x.actor_origin))+' · '+e(customerTrackingDate(x.when))+'</small></li>':"";
   }).filter(Boolean);
   return rows.length?'<details class="customer-detail customer-appointment-timeline"><summary>Histórico de alterações ('+rows.length+')</summary><ul>'+rows.join("")+'</ul></details>':"";
 }
 function attendanceHistory(r){
   const x=r.attendance;
   if(!x||typeof x!=="object")return "";
   const rows=[];
   const safeTime=v=>typeof v==="string"&&/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(v);
   const count=(v,max)=>Number.isInteger(v)&&v>0&&v<=max?v:0;
   if(safeTime(x.arrival))rows.push("Chegada: "+x.arrival+" · "+arrivalDescription(x.arrival,r.time));
   if(safeTime(x.start))rows.push("Início: "+x.start);
   if(safeTime(x.end))rows.push("Término: "+x.end);
   if(count(x.unreportedBroken,10))rows.push(x.unreportedBroken+" unha(s) quebrada(s) não informada(s)");
   if(count(x.unreportedCorner,10))rows.push(x.unreportedCorner+" canto(s) quebrado(s) não informado(s)");
   if(x.missingInfo===true)rows.push("Informações do procedimento incompletas");
   if(x.procedureChanged===true)rows.push("Procedimento alterado durante o atendimento");
   if(count(x.extraMinutes,720))rows.push("Tempo adicional estimado: "+x.extraMinutes+" min");
   return rows.length?'<details class="customer-detail"><summary>Registro do atendimento</summary><ul>'+rows.map(v=>'<li>'+e(v)+'</li>').join("")+'</ul></details>':"";
 }
 function depositDeadline(value){
   return value?new Date(value).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo",dateStyle:"short",timeStyle:"short"}):"";
 }
 function depositWhatsApp(){
   const phone=String(catalog?.content?.phone||"").replace(/[^0-9]/g,"");
   return /^55[0-9]{10,11}$/.test(phone)?'<a class="btn" href="https://wa.me/'+e(phone)+'?text='+encodeURIComponent("Olá, Raquel! Estou enviando o comprovante do Pix da minha pré-reserva.")+'" target="_blank" rel="noopener noreferrer">Enviar comprovante pelo WhatsApp</a>':studioWhatsApp();
 }
 function depositWaiting(target,data){
   target.innerHTML='<div class="callout info"><strong>Pagamento informado · aguardando confirmação da Raquel</strong><p>O horário permanece pré-reservado, mas ainda não está confirmado.</p>'+ (data.payment_expires_at?'<p>Prazo de confirmação: '+e(depositDeadline(data.payment_expires_at))+'. Se vencer sem confirmação, o horário será liberado. Se já pagou, fale com o estúdio.</p>':'<p>Sem prazo automático de confirmação. Aguarde a conferência do estúdio.</p>')+depositWhatsApp()+'</div>';
 }
 async function renderDeposit(target,id){
   const result=await api.rpc("deposit_details",{id});
   if(result.payment_claimed){depositWaiting(target,result);return;}
   const code=StudioPix.build({...result,txid:StudioPix.txid(id,"signal")});
   const qr=qrcode(0,"M");qr.addData(code);qr.make();
   target.innerHTML='<div class="callout info"><h3>Pré-reserva · pagamento obrigatório</h3><p><strong>'+e(money(result.amount))+' ('+e(result.payment_percent)+'%)</strong></p><p>Confira o recebedor '+e(result.name)+' e o valor. O horário fica reservado para fazer o Pix até '+e(depositDeadline(result.payment_expires_at))+'. Não pague após esse limite sem falar com o estúdio.</p><img class="pix-qr" alt="QR Code Pix" src="'+e(qr.createDataURL(5,20))+'"><label>Chave Pix<input readonly value="'+e(result.pixKey)+'"></label><label>Pix copia e cola<textarea rows="4" readonly>'+e(code)+'</textarea></label><div class="actions"><button class="btn smallbtn" type="button" data-deposit-copy>Copiar código Pix</button>'+depositWhatsApp()+'</div><p>Após transferir e enviar o comprovante pelo WhatsApp, informe o pagamento abaixo. A confirmação depende da conferência no banco.</p><button type="button" class="btn primary" data-deposit-claim>Já paguei</button></div>';
   const copy=target.querySelector("[data-deposit-copy]");copy.onclick=async()=>{const field=target.querySelector("textarea");try{await navigator.clipboard.writeText(field.value);msg("Código Pix copiado.")}catch{field.focus();field.select();msg("Selecione e copie o código.")}};
   const claim=target.querySelector("[data-deposit-claim]");claim.onclick=async()=>{
     if(busy||!confirm("Confirma que realizou o Pix e enviou o comprovante ao estúdio?"))return;
     busy=true;claim.disabled=true;
     try{const res=await api.rpc("deposit_claim",{id});depositWaiting(target,res);await refreshCustomerHistory();msg("Pagamento informado. Aguarde a confirmação da Raquel.");}
     catch(err){msg(err.message);if(claim.isConnected)claim.disabled=false;}finally{busy=false;}
   };
 }
 function record(r,request=false){
   const active=["Pendente","Confirmado"].includes(r.status);
   const paid=Number(r.signal_received||0),required=Number(r.signal_required||0),discount=Number(r.cashback_discount||0);
   const payment=!request&&active&&(required>0||paid>0)?
     '<p class="small muted">'+(required>0?'Sinal exigido: '+e(money(required))+' · ':'')+'Recebimento conferido: '+e(money(paid))+(required>paid?' · Aguardando conferência do estúdio':'')+'</p>':'';
   const redemption=!request&&discount>0?'<p class="small muted">Desconto de cashback: '+e(money(discount))+(active?' · Saldo a pagar: '+e(money(Math.max(0,Number(r.price)-discount-paid))):'')+'</p>':'';
   const deposit=request&&r.payment_required?'<p class="small muted">Pagamento antecipado: '+e(money(r.payment_amount))+'</p>'+(r.status==="Solicitado"?(r.payment_claimed?'<p class="callout">Pagamento informado. Aguarde confirmação da Raquel.'+(r.payment_expires_at?' Até '+e(depositDeadline(r.payment_expires_at)):'')+'</p>':'<p class="callout">Pré-reservado para pagamento até '+e(depositDeadline(r.payment_expires_at))+'</p>'):r.status==="Cancelado"&&r.payment_claimed?'<p class="callout">Pré-reserva cancelada. Se houve Pix, fale com o estúdio para conferir o pagamento.</p>'+depositWhatsApp():''):'';
   const repairInfo=!request&&Array.isArray(r.repair_addons)&&active?'<p class="small appointment-repair-summary">'+(r.repair_addons.length?'Reparos: '+r.repair_addons.map(x=>e(Addons.mode(x)==="pair"?Addons.displayed(x,x.qty)+" unhas · ":Addons.mode(x)==="block"?"Bloco fechado · ":x.qty+"x ")+e(x.name)).join(' · '):'Nenhum reparo informado')+'</p>':'';
   const controls=request&&r.status==="Solicitado"?(r.payment_required?(r.payment_claimed?depositWhatsApp():'<div class="actions"><button class="btn primary smallbtn" data-deposit="'+e(r.id)+'">Pagar / informar Pix</button><button class="btn smallbtn" data-cancel="'+e(r.id)+'">Cancelar pré-reserva</button></div>'):'<button class="btn smallbtn" data-cancel="'+e(r.id)+'">Cancelar solicitação</button>'):!request?
      '<div class="actions">'+(Number(r.cashback_max||0)>0?'<button class="btn smallbtn" data-cashback="'+e(r.id)+'">Usar cashback</button>':'')+(r.can_pix?'<button class="btn smallbtn" data-pay="'+e(r.id)+'">Pagar por Pix</button>':'')+(r.can_repair?'<button class="btn primary smallbtn" data-repair="'+e(r.id)+'">'+(r.repair_addons?.length?'Editar reposição e reparos':'Informar unhas quebradas')+'</button>':'')+(r.can_change?(catalog.self_booking_allowed===false?'':'<button class="btn smallbtn" data-reschedule="'+e(r.id)+'">Reagendar</button>')+'<button class="btn smallbtn" data-ask-cancel="'+e(r.id)+'">'+(r.can_cancel_direct?'Cancelar atendimento':'Solicitar cancelamento')+'</button>':'')+'</div>':'';
   return '<article class="customer-record customer-record-expanded"><div><strong>'+e(r.service)+'</strong><p class="muted">'+e(date(r.date))+' · '+e(r.time)+' · '+e(money(r.price))+(Number(r.duration)>0?' · '+e(r.duration)+' min':'')+'</p><span class="status '+(r.status==="Confirmado"||r.status==="Aprovado"?"green":r.status==="Solicitado"||r.status==="Pendente"?"amber":"")+'">'+e(r.status)+'</span>'+payment+redemption+deposit+repairInfo+(!request?customerAppointmentTracking(r):'')+'</div>'+controls+(!request?attendanceHistory(r)+customerAppointmentTimeline(r):'')+(!request||r.payment_required?'<div data-detail="'+e(r.id)+'" class="customer-detail"></div>':'')+'</article>';
 }
 const waitPeriod=p=>({morning:"Manhã",afternoon:"Tarde",any:"Qualquer horário"}[p]||p);
 function waitRecord(r){
   const active=["Aguardando","Ofertada"].includes(r.status),offered=r.status==="Ofertada";
   const wishes=r.desired_times?.length?"Horários desejados: "+r.desired_times.join(", "):r.desired_time?"Horário específico: "+r.desired_time:waitPeriod(r.period);
   const offers=r.offer_times?.length?r.offer_times:[r.offer_time].filter(Boolean);const dates=(r.desired_dates?.length?r.desired_dates:[r.date]).map(date).join(", ");
   return '<article class="customer-record customer-record-expanded"><div><strong>'+e(r.service)+'</strong><p class="muted">'+e(dates)+' · '+e(wishes)+'</p>'+(r.note?'<p class="small muted">Observação: '+e(r.note)+'</p>':'')+'<span class="status">'+e(r.status==="Aguardando"?"Aguardando disponibilidade":r.status==="Ofertada"?"Horários oferecidos":r.status)+'</span>'+(r.status==='Aguardando'?'<p class="small muted">Você receberá avisos de atualização das datas escolhidas. A primeira cliente que concluir o agendamento fica com a vaga.</p>':'')+(offered?'<p><strong>Escolha um dos horários em '+e(date(r.offer_date||r.date))+' · '+e(money(r.offer_price))+'</strong></p><p class="small muted">Responda até '+e(new Date(r.expires_at).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo"}))+' (Brasília). '+'Os horários não estão reservados; a primeira cliente que concluir o agendamento fica com a vaga. A confirmação segue a regra do serviço.</p>':'')+'</div><div class="actions">'+(offered?offers.map(t=>'<button class="btn primary smallbtn" data-wait-accept="'+e(r.id)+'" data-wait-time="'+e(t)+'">Confirmar '+e(t)+'</button>').join(""):'')+(active?'<button class="btn smallbtn" data-wait-withdraw="'+e(r.id)+'">Retirar inscrição</button>':'')+'</div></article>';
 }
 function cashbackRecord(r){
   return '<article class="customer-record"><div><strong>'+e(r.service)+'</strong><p class="muted">'+e(date(r.date))+' · '+e(money(r.amount))+'</p><span class="status">'+e(r.status)+'</span></div>'+(r.status==="Solicitado"?'<button class="btn smallbtn" data-cashback-withdraw="'+e(r.id)+'">Retirar pedido</button>':'')+'</article>';
 }
 function changeRecord(r){
   return '<article class="customer-record"><div><strong>'+e(kindLabel(r.kind))+' · '+e(r.service)+'</strong><p class="muted">'+e(date(r.old_date))+' às '+e(r.old_time)+(r.kind==="reschedule"?' → '+e(date(r.date))+' às '+e(r.time):'')+'</p><span class="status">'+e(r.status==="Solicitado"?'Pendente de autorização':r.status)+'</span>'+(r.status==="Solicitado"?'<p class="callout">Seu horário original continua reservado até a decisão de Raquel.</p>'+studioWhatsApp():'')+'</div>'+(r.status==="Solicitado"?'<button class="btn smallbtn" data-withdraw="'+e(r.id)+'">Retirar pedido</button>':'')+'</article>';
 }
 function details(panel,id){
   const target=Array.from(panel.querySelectorAll("[data-detail]")).find(x=>x.dataset.detail===id);
   panel.querySelectorAll("[data-detail]").forEach(x=>x.innerHTML="");
   return target;
 }
 // Distinct, labelled topics within a portal tab; cards and form controls retain their existing actions.
 function customerTopic(id,title,body,options={}){
   const level=options.level===3?'h3':'h2',headingId='topic-'+id;
   return '<section class="customer-topic'+(options.primary?' customer-topic-primary':'')+'" aria-labelledby="'+e(headingId)+'"><header class="customer-topic-heading"><'+level+' id="'+e(headingId)+'">'+e(title)+'</'+level+'>'+(options.action||'')+'</header><div class="customer-topic-body">'+body+'</div></section>';
 }
 function customerRequestsSection(rows){
   return '<section class="customer-requests-section" aria-labelledby="customer-requests-title"><header class="customer-requests-heading"><h2 id="customer-requests-title">Minhas solicitações</h2><p>Acompanhe o status dos seus pedidos ao estúdio.</p></header><div class="customer-requests-body customer-list">'+(rows.length?rows.map(r=>record(r,true)).join(""):'<p class="muted">Nenhuma solicitação registrada.</p>')+'</div></section>';
 }
 function appointmentList(data){
   const all=Array.isArray(data.appointments)?data.appointments:[],today=catalog?.today||new Date().toLocaleDateString("sv-SE",{timeZone:"America/Sao_Paulo"});
   const upcoming=r=>["Pendente","Confirmado"].includes(r.status)&&String(r.date)>=today;
   const rows=all.filter(r=>appointmentScope==="upcoming"?upcoming(r):appointmentScope==="history"?!upcoming(r):true)
     .sort((a,b)=>(appointmentScope==="history"?-1:1)*String(a.date+" "+a.time).localeCompare(String(b.date+" "+b.time)));
   const months=[...new Set(rows.map(r=>String(r.date).slice(0,7)))].filter(m=>/^\d{4}-\d{2}$/.test(m));
   const title=m=>new Date(m+"-15T12:00:00").toLocaleDateString("pt-BR",{month:"long",year:"numeric"});
   if(appointmentMonth&&!months.includes(appointmentMonth))appointmentMonth="";
   const filtered=rows.filter(r=>!appointmentMonth||String(r.date).slice(0,7)===appointmentMonth),groups=new Map();
   for(const r of filtered){const m=String(r.date).slice(0,7);if(!groups.has(m))groups.set(m,[]);groups.get(m).push(r)}
   return '<div class="appointment-filters"><div class="field"><label for="appointment-scope">Atendimentos</label><select id="appointment-scope">'+[["upcoming","Próximos horários"],["history","Histórico"],["all","Todos os atendimentos"]].map(([key,label])=>'<option value="'+key+'"'+(appointmentScope===key?' selected':'')+'>'+label+'</option>').join("")+'</select></div><div class="field"><label for="appointment-month">Mês</label><select id="appointment-month"><option value="">Todos os meses</option>'+months.map(m=>'<option value="'+e(m)+'"'+(m===appointmentMonth?' selected':'')+'>'+e(title(m))+'</option>').join("")+'</select></div></div><p class="small muted appointment-count" role="status">'+filtered.length+' '+(filtered.length===1?'atendimento':'atendimentos')+'</p>'+
   (groups.size?Array.from(groups,([m,items])=>'<section class="appointment-month-group" data-appointment-month="'+e(m)+'"><h3>'+e(title(m))+' <span class="small muted">('+items.length+')</span></h3><div class="customer-list">'+items.map(r=>record(r)).join("")+'</div></section>').join(""):'<div class="appointment-empty"><p class="muted">'+(appointmentScope==="upcoming"?'Nenhum horário futuro neste período.':'Nenhum atendimento neste período.')+'</p><button class="btn primary smallbtn" data-appointment-book>Agendar um horário</button></div>');
 }
 async function refreshCustomerHistory(){
   const panel=document.getElementById("customer-history");if(!panel)return;
   const data=await api.rpc("mine");if(!panel.isConnected)return;
   renderCustomerHistory(data);
 }
 function renderCustomerHistory(data){
   const panel=document.getElementById("customer-history");if(!panel)return;
   const openOffers=(data.waitlist||[]).filter(w=>w.status==="Ofertada").length;
   customerMenuBadge("appointments",openOffers?openOffers+" oferta"+(openOffers===1?"":"s"):"");
   panel.innerHTML=customerTopic('appointments','Meus agendamentos',appointmentList(data),{primary:true,action:'<button class="btn smallbtn" type="button" data-refresh-history>Atualizar</button>'})+
   customerRequestsSection(data.requests)+
   customerTopic('changes','Alterações solicitadas','<div class="customer-list">'+((data.changes||[]).length?data.changes.map(changeRecord).join(""):'<p class="muted">Nenhuma alteração registrada.</p>')+'</div>')+
   ((data.waitlist||[]).length?customerTopic('wait-history','Minha lista de espera','<div class="customer-list">'+data.waitlist.map(waitRecord).join("")+'</div>'):'')+
   customerTopic('cashback-history','Meus resgates de cashback','<div class="customer-list">'+((data.cashback_requests||[]).length?data.cashback_requests.map(cashbackRecord).join(""):'<p class="muted">Nenhum resgate solicitado.</p>')+'</div>');
   const action=(button,fn)=>async()=>{if(busy)return;busy=true;button.disabled=true;try{await fn()}catch(err){msg(err.message)}finally{busy=false;button.disabled=false}};
   const refresh=panel.querySelector("[data-refresh-history]");refresh.onclick=action(refresh,async()=>{await refreshCustomerHistory();msg("Registros atualizados.")});
   panel.querySelector("#appointment-scope").onchange=ev=>{appointmentScope=ev.target.value;appointmentMonth="";renderCustomerHistory(data);panel.querySelector("#appointment-scope")?.focus({preventScroll:true})};
   panel.querySelector("#appointment-month").onchange=ev=>{appointmentMonth=ev.target.value;renderCustomerHistory(data);panel.querySelector("#appointment-month")?.focus({preventScroll:true})};
   panel.querySelectorAll("[data-appointment-book]").forEach(b=>b.onclick=()=>root.querySelector('[data-customer-tab="booking"]')?.click());
   panel.querySelectorAll("[data-repair]").forEach(b=>b.onclick=action(b,async()=>{const target=details(panel,b.dataset.repair);if(target)await appointmentRepairs(target,b.dataset.repair)}));
   panel.querySelectorAll("[data-cancel]").forEach(b=>b.onclick=action(b,async()=>{if(!confirm("Cancelar somente esta solicitação pendente?"))return;await api.rpc("cancel",{id:b.dataset.cancel});await refreshCustomerHistory();msg("Solicitação cancelada.")}));
   panel.querySelectorAll("[data-withdraw]").forEach(b=>b.onclick=action(b,async()=>{if(!confirm("Retirar o pedido de alteração?"))return;await api.rpc("withdraw_change",{id:b.dataset.withdraw});await refreshCustomerHistory();msg("Pedido retirado. O atendimento original não foi alterado.")}));
   panel.querySelectorAll("[data-ask-cancel]").forEach(b=>b.onclick=action(b,async()=>{const row=data.appointments.find(x=>x.id===b.dataset.askCancel);if(!confirm(row?.can_cancel_direct?"Cancelar este atendimento? O horário será liberado. Se houver sinal, o estúdio tratará a devolução.":"Solicitar o cancelamento fora do prazo? Seu atendimento permanece ativo até a autorização de Raquel."))return;const result=await api.rpc("change_request",{appointment_id:b.dataset.askCancel,kind:"cancel"});await refreshCustomerHistory();msg(result.status==="Aprovado"?"Atendimento cancelado.":"Pedido pendente de autorização. Seu atendimento ainda está reservado.");}));
   panel.querySelectorAll("[data-wait-accept]").forEach(b=>b.onclick=action(b,async()=>{const row=(data.waitlist||[]).find(w=>w.id===b.dataset.waitAccept);if(!row||!confirm("Confirmar "+b.dataset.waitTime+" em "+date(row.offer_date||row.date)+" por "+money(row.offer_price)+"?"))return;const res=await api.rpc("wait_accept",{id:b.dataset.waitAccept,time:b.dataset.waitTime,offer_date:row.offer_date||row.date,confirmed_price:Number(row.offer_price).toFixed(2)});await refreshCustomerHistory();if(res.payment_required&&res.request_id){const target=details(panel,res.request_id);if(target)await renderDeposit(target,res.request_id);msg("Oferta pré-reservada. Faça o Pix para solicitar confirmação.");}else msg(res.confirmed?(res.awaiting_signal?"Horário reservado. Aguarde a conferência do sinal.":"Horário confirmado na agenda!"):"Oferta aceita. Aguarde a aprovação da reserva.")}));
   panel.querySelectorAll("[data-wait-withdraw]").forEach(b=>b.onclick=action(b,async()=>{if(!confirm("Retirar esta inscrição?"))return;await api.rpc("wait_withdraw",{id:b.dataset.waitWithdraw});await refreshCustomerHistory();msg("Inscrição retirada.")}));
   panel.querySelectorAll("[data-cashback-withdraw]").forEach(b=>b.onclick=action(b,async()=>{if(!confirm("Retirar o resgate solicitado?"))return;await api.rpc("cashback_withdraw",{id:b.dataset.cashbackWithdraw});await refreshCustomerHistory();msg("Resgate retirado.")}));
   panel.querySelectorAll("[data-cashback]").forEach(b=>b.onclick=()=>{
     if(busy)return;
     const r=data.appointments.find(x=>x.id===b.dataset.cashback),target=details(panel,b.dataset.cashback);
     if(!r||!target)return;
     target.innerHTML='<form><div class="field"><label>Valor do desconto (R$)<input name="amount" type="number" min=".01" max="'+e(r.cashback_max)+'" step=".01" value="'+e(r.cashback_max)+'" required></label></div><p class="small muted">O saldo será abatido após aprovação. Cashback é desconto de serviço, não saque em dinheiro. Se cancelar o atendimento, o desconto volta ao saldo.</p><button class="btn primary smallbtn" type="submit">Solicitar resgate</button></form>';
     const f=target.querySelector("form");f.onsubmit=ev=>{ev.preventDefault();const amount=new FormData(f).get("amount");lock(f,async()=>{await api.rpc("cashback_request",{appointment_id:r.id,amount});await refreshCustomerHistory();msg("Resgate solicitado. Aguarde aprovação antes de pagar.")})};
   });
   panel.querySelectorAll("[data-deposit]").forEach(b=>b.onclick=action(b,async()=>{const target=details(panel,b.dataset.deposit);if(target)await renderDeposit(target,b.dataset.deposit);}));
   panel.querySelectorAll("[data-pay]").forEach(b=>b.onclick=action(b,async()=>{
     const target=details(panel,b.dataset.pay);if(!target)return;
     const choice=await api.rpc("pix_details",{appointment_id:b.dataset.pay,kind:"signal"});
     const renderPix=async(kind,initial=null)=>{
       const result=initial||await api.rpc("pix_details",{appointment_id:b.dataset.pay,kind});
       const code=StudioPix.build({...result,txid:StudioPix.txid(b.dataset.pay,kind)});
       const qr=qrcode(0,"M");qr.addData(code);qr.make();
       target.innerHTML='<div class="callout info"><div class="actions"><button type="button" class="btn smallbtn" data-pix-kind="signal" aria-pressed="'+(kind==='signal')+'">Pagar sinal</button><button type="button" class="btn smallbtn" data-pix-kind="full" aria-pressed="'+(kind==='full')+'">Pagar valor integral</button></div><strong>'+e(kind==='full'?'Valor integral: ':'Sinal: ')+e(money(result.amount))+'</strong><p>Confira o recebedor '+e(result.name)+' e o valor no aplicativo bancário. O pagamento será conferido pelo estúdio. Não reutilize códigos antigos.</p><img class="pix-qr" alt="QR Code Pix" src="'+e(qr.createDataURL(5,20))+'"><label>Pix copia e cola<textarea rows="4" readonly>'+e(code)+'</textarea></label><button type="button" class="btn smallbtn" data-copy>Copiar código</button><p class="small muted">Se já pagou, não pague novamente.</p></div>';
       target.querySelectorAll("[data-pix-kind]").forEach(el=>el.onclick=action(el,()=>renderPix(el.dataset.pixKind)));
       target.querySelector("[data-copy]").onclick=async()=>{const field=target.querySelector("textarea");try{await navigator.clipboard.writeText(field.value);msg("Código copiado.")}catch{field.focus();field.select();msg("Selecione e copie o código.")}};
     };
     await renderPix("signal",choice);
   }));
   panel.querySelectorAll("[data-reschedule]").forEach(b=>b.onclick=()=>{
     if(busy)return;
     const target=details(panel,b.dataset.reschedule);if(!target)return;
     const aid=b.dataset.reschedule,row=data.appointments.find(x=>x.id===aid);
     target.innerHTML='<form><div class="field"><label>Nova data<input type="date" name="date" min="'+e(catalog.today)+'" required></label></div><button class="btn smallbtn" type="submit">Consultar novos horários</button></form><div data-slots></div><p class="small muted">Alterações com pelo menos '+e(row?.cancel_notice_hours??24)+' horas de antecedência são confirmadas automaticamente. Fora do prazo, seu horário original continua reservado até a autorização de Raquel.</p>'+(!row?.can_cancel_direct?studioWhatsApp():'');
     const f=target.querySelector("form"),slots=target.querySelector("[data-slots]");
     f.onchange=()=>{slots.innerHTML=""};
     f.onsubmit=ev=>{ev.preventDefault();const d=new FormData(f).get("date");lock(f,async()=>{
       slots.innerHTML="";try{const q=await api.rpc("change_slots",{appointment_id:aid,date:d});
       slots.innerHTML=q.slots.length?'<p><strong>'+e(q.name||'Novo horário')+' · '+e(money(q.price))+' · '+e(q.duration)+' min</strong></p><form><fieldset><legend>Novos horários</legend><div class="slot-options">'+q.slots.map(t=>'<label><input type="radio" name="time" value="'+e(t)+'" required>'+e(t)+((q.recommended||[]).includes(t)?'<small class="slot-recommended">Recomendado</small>':'')+'</label>').join("")+'</div></fieldset><button class="btn primary smallbtn" type="submit">Solicitar reagendamento</button></form>':'<p class="muted">Nenhuma vaga compatível.</p>';
       const change=slots.querySelector("form");if(change)change.onsubmit=event=>{event.preventDefault();const time=new FormData(change).get("time");lock(change,async()=>{
         if(!confirm("Confirmar alteração para "+date(d)+" às "+time+" por "+money(q.price)+" · "+q.duration+" min?"))return;const result=await api.rpc("change_request",{appointment_id:aid,kind:"reschedule",date:d,time,confirmed_price:q.price,confirmed_duration:q.duration});await refreshCustomerHistory();msg(result.status==="Aprovado"?"Reagendamento confirmado.":"Pedido pendente de autorização. O horário antigo continua reservado.");
       })};
       }catch(err){slots.textContent=err.message;}
     })};
   });
 }
 async function appointmentRepairs(target,aid){
   const options=await api.rpc("repair_options",{appointment_id:aid});if(!target.isConnected)return;
   if(options.reason||!Array.isArray(options.options)||!options.options.length){target.innerHTML='<div class="callout info"><p>'+e(options.reason||"Nenhuma reposição está configurada para este serviço.")+'</p>'+studioWhatsApp()+'</div>';return;}
   const current=new Map((options.current||[]).map(x=>[x.id,Number(x.qty)])),hasRepair=[...current.values()].some(x=>x>0);
   target.innerHTML='<form class="appointment-repair-form"><h3>Unhas quebradas ou reparos</h3><p class="muted">Para o horário de '+e(date(options.date))+' às '+e(options.time)+'. As decorações já reservadas serão mantidas. Cada número é uma unha ou um canto no caso de reparo de cantos.</p><fieldset class="repair-choice"><legend>Precisa de reposição ou reparo?</legend><label><input type="radio" name="needs_repair" value="no" '+(!hasRepair?'checked':'')+'>Não</label><label><input type="radio" name="needs_repair" value="yes" '+(hasRepair?'checked':'')+'>Sim</label></fieldset><div data-repair-quantities '+(!hasRepair?'hidden':'')+'>'+options.options.map(x=>'<div class="booking-addon-row"><div><strong>'+e(x.name)+'</strong>'+addonPhotoButton(x)+'<small class="muted">'+addonPriceLabel(x)+'</small></div>'+addonInput(x,"repair-option",current.get(x.id)||0,0,!hasRepair)+'</div>').join("")+'</div><button type="submit" class="btn primary smallbtn">Conferir valor e duração</button><div data-repair-preview role="status"></div></form>';
   const f=target.querySelector("form"),quantities=f.querySelector("[data-repair-quantities]"),preview=f.querySelector("[data-repair-preview]");
   quantities.querySelectorAll("[data-addon-example]").forEach(b=>b.onclick=()=>openAddonPhotos(options.options.find(x=>x.id===b.dataset.addonExample)));
   f.onchange=()=>{const yes=f.querySelector('[name="needs_repair"]:checked')?.value==="yes";quantities.hidden=!yes;quantities.querySelectorAll("[data-repair-option]").forEach(x=>{x.disabled=!yes});preview.innerHTML=""};
   f.onsubmit=ev=>{ev.preventDefault();if(busy)return;const yes=f.querySelector('[name="needs_repair"]:checked')?.value==="yes",addons=yes?addonControlSelection(f,"[data-repair-option]","repairOption"):[];
     if(yes&&!addons.length){preview.textContent="Selecione a quantidade de pelo menos um reparo.";return;}
     lock(f,async()=>{preview.innerHTML='<p class="small muted">Consultando disponibilidade…</p>';try{
       const q=await api.rpc("repair_quote",{appointment_id:aid,addons});
       if(q.unchanged){preview.innerHTML='<p class="callout info">Nenhuma mudança necessária. Seu agendamento continua como está.</p>';return;}
       preview.innerHTML='<div class="callout info"><strong>Valor total: '+e(money(q.price))+' · '+e(q.duration)+' min</strong><p class="small muted">Antes: '+e(money(q.current_price))+' · '+e(q.current_duration)+' min.</p>'+(q.available?'<p>O horário e as decorações serão mantidos. Confirme para atualizar a reserva.</p><button type="button" class="btn primary smallbtn" data-confirm-repairs>Confirmar alteração</button>':'<p>'+e(q.reason||"O novo tempo não está disponível.")+'</p>'+studioWhatsApp())+'</div>';
       const confirmButton=preview.querySelector("[data-confirm-repairs]");if(confirmButton)confirmButton.onclick=()=>lock(f,async()=>{try{const r=await api.rpc("repair_apply",{appointment_id:aid,addons,quote_token:q.quote_token});if(!r.applied&&!r.unchanged)throw Error("Não foi possível confirmar. Consulte novamente.");await refreshCustomerHistory();msg(r.applied?"Reparos atualizados. Seu horário foi mantido.":"Seu horário permanece como está.");}catch(err){preview.textContent=err.message;msg(err.message);}});
     }catch(err){preview.textContent=err.message;msg(err.message);}});};
 }
 function studioWhatsApp(){const phone=String(catalog?.content?.phone||"").replace(/\D/g,"");return /^55\d{10,11}$/.test(phone)?'<a class="btn smallbtn" href="https://wa.me/'+e(phone)+'" target="_blank" rel="noopener noreferrer">Falar com Raquel pelo WhatsApp</a>':"";}
 function rulesMarkup(value,expanded=false){const sections=[];let title="Regras gerais",lines=[];for(const line of String(value||"").split("\n")){if(/^#\s+/.test(line)){if(lines.some(l=>l.trim()))sections.push({title,text:lines.join("\n")});title=line.replace(/^#\s+/,"").trim();lines=[];}else lines.push(line);}if(lines.some(l=>l.trim()))sections.push({title,text:lines.join("\n")});return sections.length?sections.map((r,i)=>'<details class="service-photo-disclosure"'+(expanded?' open':'')+'><summary>'+e(r.title)+'</summary><p class="editorial-copy">'+e(r.text)+'</p></details>').join(""):'<p class="muted">Nenhuma regra publicada no momento. Consulte o estúdio.</p>';}
 const safeHttps=value=>{try{const u=new URL(String(value||""));return u.protocol==="https:"&&!u.username&&!u.password?u.href:""}catch{return ""}};
 const publicImage=(value,alt,cls="")=>safeHttps(value)?'<img class="'+e(cls)+'" src="'+e(safeHttps(value))+'" alt="'+e(alt)+'" loading="lazy" referrerpolicy="no-referrer">':"";

 document.addEventListener?.("click",event=>{
   const trigger=event.target.closest?.(".inspiration-zoom, #customer-inspirations .reference-photo, #customer-inspirations .editorial-image");
   const img=trigger?.matches("img")?trigger:trigger?.querySelector("img");
   if(!img)return;
   const dialog=document.createElement("dialog");dialog.className="inspiration-viewer";
   const close=document.createElement("button");close.type="button";close.className="btn";close.textContent="Fechar foto";
   const enlarged=document.createElement("img");enlarged.src=img.currentSrc||img.src;enlarged.alt=img.alt;
   dialog.append(close,enlarged);document.body.append(dialog);
   close.onclick=()=>dialog.close();dialog.addEventListener("close",()=>{dialog.remove();trigger.focus?.()},{once:true});
   dialog.showModal();
 });
 function studioContent(c){
   const groups={courses:"Cursos e workshops"};
   const links=(Array.isArray(c.media)?c.media:[]).filter(x=>x&&groups[x.type]);
   const contactRows=[['Profissional',c.professional],['WhatsApp',c.phone],['E-mail',c.email],['Endereço',c.address]].filter(([,value])=>value);
   const periods=row=>row?.enabled?(Array.isArray(row.periods)&&row.periods.length?row.periods.map(r=>r.start+' – '+r.end).join(' / '):[row.start,row.end].filter(Boolean).join(' – ')):'Fechado';
   const days=['Domingo','Segunda','Terça','Quarta','Quinta','Sexta','Sábado'];
   const weekly=c.weekly_hours&&typeof c.weekly_hours==='object'?[1,2,3,4,5,6,0].map(i=>'<div class="studio-hours-line"><span>'+days[i]+'</span><strong>'+e(periods(c.weekly_hours[i]))+'</strong></div>').join(''):'<p>'+e([c.days,c.start&&c.end?c.start+' – '+c.end:''].filter(Boolean).join(' · ')||'Consulte o estúdio.')+'</p>';
   const specials=(Array.isArray(c.special_hours)?c.special_hours:[]).filter(r=>r?.enabled&&/^\d{4}-\d{2}-\d{2}$/.test(r.date));
   const hours='<div class="studio-hours-grid"><section class="studio-hours-block"><h3>Horários de funcionamento</h3>'+weekly+'</section><section class="studio-hours-block studio-special-hours"><h3>Horários especiais</h3>'+(specials.length?specials.map(r=>'<div class="studio-hours-line"><span>'+e(date(r.date))+'</span><strong>'+e(periods(r))+'</strong></div>').join(''):'<p class="muted">Nenhum horário especial liberado no momento.</p>')+'</section></div>';
   const whatsapp=window.PintartPhone.whatsappUrl(c.phone);
   const contactValue=(label,value)=>label==='Endereço'?'<a class="studio-map-link" href="https://www.google.com/maps/search/?api=1&amp;query='+e(encodeURIComponent(value))+'" target="_blank" rel="noopener noreferrer">'+e(value)+' <span>Abrir no mapa ↗</span></a>':label==='WhatsApp'&&whatsapp?'<a class="studio-map-link" href="'+e(whatsapp)+'" target="_blank" rel="noopener noreferrer">'+e(window.PintartPhone.displayPhone(value))+' <span>Conversar no WhatsApp ↗</span></a>':label==='WhatsApp'?e(window.PintartPhone.displayPhone(value)):e(value);
   const pix=c.pix?'<div class="studio-pix"><h3>Pagamento via Pix</h3><label for="studio-pix">Chave Pix</label><div class="studio-pix-row"><input id="studio-pix" type="text" readonly value="'+e(window.PintartPhone.displayPix(c.pix))+'"><button class="btn smallbtn" type="button" data-copy-studio-pix>Copiar chave</button></div><p class="small"><strong>Banco:</strong> '+e(c.pix_bank||'Banco Itaú Unibanco S.A.')+'</p>'+(c.pix_name?'<p class="small muted">Titular: '+e(c.pix_name)+'</p>':'')+'<p class="small muted">Confira o recebedor no aplicativo do banco e o valor com o estúdio antes de pagar.</p></div>':'';
   return '<section class="card panel" id="customer-about" hidden><h2>Sobre o estúdio</h2>'+
   (c.about?'<p class="editorial-copy">'+e(c.about)+'</p>':'')+
   (contactRows.length?'<dl class="studio-contact">'+contactRows.map(([label,value])=>'<div><dt>'+e(label)+'</dt><dd>'+contactValue(label,value)+'</dd></div>').join('')+'</dl>':'')+
   hours+pix+(c.additional?customerTopic('studio-additional','Informações adicionais','<p class="editorial-copy">'+e(c.additional)+'</p>'):'')+
   Object.entries(groups).map(([type,label])=>{const entries=links.filter(x=>x.type===type);
     return entries.length?customerTopic('studio-'+type,label,'<div class="editorial-grid">'+entries.map(x=>'<article class="editorial-item">'+publicImage(x.image,x.title,"editorial-image")+(x.category?'<p class="small muted">'+e(x.category)+'</p>':'')+'<h3>'+e(x.title)+'</h3><p class="editorial-copy">'+e(x.description)+'</p>'+(safeHttps(x.url)?'<a class="btn smallbtn" rel="noopener noreferrer" target="_blank" href="'+e(safeHttps(x.url))+'">Saiba mais</a>':'')+'</article>').join('')+'</div>'):'';
   }).join('')+'</section>';
 }
 function bindStudioPixCopy(){
   const copyPix=root.querySelector('[data-copy-studio-pix]');
   if(copyPix)copyPix.onclick=async()=>{const field=root.querySelector('#studio-pix');try{await navigator.clipboard.writeText(StudioPix.key(catalog.content.pix));msg("Chave Pix copiada.")}catch{const raw=String(catalog.content.pix||"");field.value=raw;field.focus();field.select();msg("Selecione e copie a chave Pix.");field.addEventListener("blur",()=>{field.value=window.PintartPhone.displayPix(raw)},{once:true})}};
 }
 async function refreshStudioAbout(){
   const previous=root.querySelector("#customer-about");
   if(!previous||previous.hidden)return;
   const fresh=await api.rpc("catalog");
   if(!previous.isConnected||previous.hidden||!fresh?.content)return;
   catalog.content=fresh.content;
   if(Array.isArray(fresh.open_months))catalog.open_months=fresh.open_months;
   previous.outerHTML=studioContent(fresh.content);
   const current=root.querySelector("#customer-about");if(current)current.hidden=false;
   bindStudioPixCopy();
 }
 function productContent(c){
   const products=(c.media||[]).filter(x=>x.type==='products');
   const cats=[...new Set(products.map(x=>x.category||'Outros'))];
   return '<section class="card panel" id="customer-products" hidden><div class="actions overview-head"><h2>Produtos recomendados</h2><label>Categoria <select id="product-category"><option value="">Todas</option>'+cats.map(x=>'<option>'+e(x)+'</option>').join('')+'</select></label></div><p class="small muted">Seleção de produtos da profissional. Os links podem gerar comissão para o estúdio.</p><div class="editorial-grid">'+products.map(x=>'<article class="editorial-item" data-product-card="'+e(x.id)+'" data-product-category="'+e(x.category||'Outros')+'">'+publicImage(x.image,x.title,'editorial-image')+'<p class="small muted">'+e(x.category||'Outros')+'</p><h3>'+e(x.title)+'</h3><p class="editorial-copy">'+e(x.description)+'</p>'+(safeHttps(x.url)?'<a class="btn smallbtn primary" data-product-click="'+e(x.id)+'" href="'+e(safeHttps(x.url))+'" target="_blank" rel="noopener noreferrer sponsored">Ver produto</a>':'')+'</article>').join('')+'</div></section>';
 }
 function bindProducts(){
   const target=root.querySelector('#customer-products');if(!target||target.hidden)return;
   const cards=[...target.querySelectorAll('[data-product-card]')],selector=target.querySelector('#product-category');
   const src=(new URLSearchParams(location.search).get('utm_source')||document.referrer||'').toLowerCase();
   const origin=/instagram/.test(src)?'instagram':/whatsapp|wa\.me/.test(src)?'whatsapp':src?'other':'direct';
   const record=(key,event)=>{const k=event+':'+key;if(productSeen.has(k))return;productSeen.add(k);api.rpc('product_event',{product_id:key,event,origin}).catch(()=>productSeen.delete(k))};
   const watch=()=>{if(selector)for(const node of cards)node.hidden=!!selector.value&&node.dataset.productCategory!==selector.value;productObserver?.disconnect();
     const visible=cards.filter(x=>!x.hidden);
     if('IntersectionObserver' in window){productObserver=new IntersectionObserver(entries=>{for(const x of entries)if(x.isIntersecting){productObserver.unobserve(x.target);record(x.target.dataset.productCard,'view')}},{threshold:.15});visible.forEach(x=>productObserver.observe(x))}
     else visible.forEach(x=>record(x.dataset.productCard,'view'));
   };
   if(selector)selector.onchange=watch;target.querySelectorAll('[data-product-click]').forEach(a=>a.onclick=()=>{record(a.dataset.productClick,'view');record(a.dataset.productClick,'click')});watch();
 }
 let activeAcademy=null;
 function academyVerifyPage(){
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Validar certificado de curso</h1><p class="muted">Confira a autenticidade de um certificado emitido nos cursos da Pintart. Informe o código e o nome que constam no documento. O código de aluna (PTA) é utilizado na Área da aluna.</p><form id="verify-cert"><div class="field"><label for="cert-code">Código de validação</label><input id="cert-code" name="code" maxlength="36" required></div><div class="field"><label for="cert-name">Nome completo conforme certificado</label><input id="cert-name" name="student" maxlength="200" required></div><button class="btn primary" type="submit">Validar</button><button class="btn" id="verify-back" type="button">Voltar</button></form><div id="customer-message" role="status"></div><div id="certificate-result"></div></section></div>';
   root.querySelector("#verify-back").onclick=()=>{history.replaceState(null,"",location.pathname);loginPage()};
   const form=root.querySelector("#verify-cert");
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{
     if(/^PTA-/i.test(f.get("code").trim())){
       const output=root.querySelector("#certificate-result");
       output.innerHTML='<p class="muted">Este é um código de aluna, não um código de certificado. Use a Área da aluna para entrar no curso.</p><button class="btn" type="button" id="student-from-cert">Área da aluna</button>';
       output.querySelector("#student-from-cert").onclick=()=>openStudentLogin();return;
     }
     const result=await api.academy("verify",{code:f.get("code").trim(),student:f.get("student").trim()});
     root.querySelector("#certificate-result").innerHTML=result.valid?'<div class="callout"><strong>Certificado válido</strong><p>'+e(result.course)+'</p><p>'+e(result.hours)+' h · '+e(date(result.issued_on))+'</p></div>':'<p class="muted">Certificado não localizado. Confira o código e o nome completo.</p>';
   })};
 }
 const academyProgress=(p)=>'<div class="academy-progress"><progress max="100" value="'+e(Number(p.percent)||0)+'" aria-label="Progresso"></progress><strong>'+e(Number(p.percent)||0)+'%</strong></div><p class="small muted">'+e(p.done)+' de '+e(p.total)+' aulas obrigatórias concluídas</p>';
 async function loadAcademy(){
   const target=root.querySelector("#customer-academy");if(!target)return;activeAcademy=null;
   target.innerHTML='<h2>Meus cursos</h2><p class="muted">Carregando…</p>';
   try{
     const rows=await api.academy("list");if(!target.isConnected||target.hidden)return;
     if(!Array.isArray(rows)||!rows.length){target.innerHTML='<h2>Meus cursos</h2><p class="muted">Nenhum curso liberado no momento. Fale com a Raquel para conferir sua matrícula.</p>';const tab=root.querySelector('[data-customer-tab="academy"]');if(tab)tab.hidden=true;root.querySelector('[data-customer-tab="overview"]')?.click();msg("Nenhum curso liberado no momento.");return;}
     target.innerHTML='<h2>Meus cursos</h2><p class="small muted">Código de aluna: <strong>'+e(rows[0].student_code||"")+'</strong></p>'+(rows.length?'<div class="academy-courses">'+rows.map(c=>'<article class="academy-course-tile"><h3>'+e(c.title)+'</h3><p class="editorial-copy">'+e(c.description)+'</p><p>'+e(c.hours)+' h</p>'+academyProgress(c.progress)+'<button class="btn primary" data-academy-course="'+e(c.id)+'">Acessar curso</button></article>').join("")+'</div>':'<p class="muted">Você ainda não possui cursos liberados. Consulte a profissional para obter acesso.</p>');
     target.querySelectorAll("[data-academy-course]").forEach(b=>b.onclick=()=>academyOpen(b.dataset.academyCourse));
   }catch(err){if(target.isConnected&&!target.hidden){target.innerHTML='<h2>Meus cursos</h2><p class="muted">'+e(err.message)+'</p><button class="btn" data-academy-retry>Atualizar</button>';target.querySelector("[data-academy-retry]").onclick=()=>loadAcademy();msg(err.message)}}
 }
 async function academyWork(fn){if(busy)return;busy=true;try{await fn()}catch(err){msg(err.message)}finally{busy=false}}
 async function academyOpen(cid,resume=false){
   await academyWork(async()=>{
     const c=await api.academy("detail",{course:cid});activeAcademy=c;
     const target=root.querySelector("#customer-academy");if(!target||target.hidden)return;
     academyCourseMarkup(c);
     if(resume&&c.modules.some(m=>m.lessons.some(l=>l.id===c.last_lesson)))await academyShowLesson(c.last_lesson);
   });
 }
 function academyCourseMarkup(c){
   const target=root.querySelector("#customer-academy");if(!target||target.hidden)return;
   const canResume=c.modules.some(m=>m.lessons.some(l=>l.id===c.last_lesson));
   target.innerHTML='<div class="actions"><button class="btn" data-academy-back>Meus cursos</button>'+(c.support_url?'<a class="btn" href="'+e(window.StudioAcademy.group(c.support_url))+'" target="_blank" rel="noopener noreferrer">Grupo de suporte</a>':'')+'</div><h2>'+e(c.title)+'</h2><p class="editorial-copy">'+e(c.description)+'</p>'+academyProgress(c.progress)+
     '<div id="academy-cert">'+academyCertMarkup(c)+'</div>'+(canResume?'<button class="btn primary" data-academy-lesson="'+e(c.last_lesson)+'">Retomar última aula</button>':'')+
     '<div class="academy-study"><aside class="academy-curriculum" aria-label="Módulos">'+(c.modules.length?c.modules.map(m=>'<section class="academy-module"><h3>'+e(m.title)+'</h3><progress max="100" value="'+window.StudioAcademy.percent(m.lessons)+'" aria-label="Progresso do módulo"></progress>'+m.lessons.map(l=>'<button class="btn academy-lesson-btn" data-academy-lesson="'+e(l.id)+'">'+(l.completed?'✓ ':'')+e(l.title)+(l.required?'':' · Opcional')+'</button>').join("")+'</section>').join(""):'<p class="muted">Nenhuma aula disponível.</p>')+'</aside><div id="academy-lesson"><p class="muted">Selecione uma aula.</p></div></div>';
   target.querySelector("[data-academy-back]").onclick=()=>{if(!busy)loadAcademy()};
   target.querySelectorAll("[data-academy-lesson]").forEach(b=>b.onclick=()=>academyWork(()=>academyShowLesson(b.dataset.academyLesson)));
   academyBindCert(c);
 }
 function academyCertMarkup(c){
   if(!c.certificate&&Number(c.progress?.total)===0)return '<p class="small muted">Este curso ainda não tem aulas obrigatórias disponíveis. A conclusão ficará disponível quando a instrutora publicar uma aula obrigatória.</p>';
   return c.certificate?'<div class="callout"><strong>Seu certificado está disponível!</strong><p>Baixe o PDF emitido em seu nome. O e-mail é enviado aos endereços cadastrados com autorização de notificações.</p><p>Código de validação: <strong>'+e(c.certificate.code)+'</strong></p><button class="btn primary" data-academy-certificate>Baixar certificado PDF</button></div>':'<p class="small muted">Certificado e código de validação liberados somente após concluir 100% das aulas obrigatórias.</p>';
 }
 function academyBindCert(c){
   const target=root.querySelector("[data-academy-certificate]");
   if(target)target.onclick=()=>{try{window.StudioAcademy.download(window.StudioAcademy.certificate(c.certificate),"Certificado "+c.title)}catch(err){msg(err.message)}};
 }
 async function academyShowLesson(lid){
   const c=activeAcademy;if(!c)return;
   const l=await api.academy("lesson",{course:c.id,lesson:lid});
   if(activeAcademy!==c)return;
   const target=root.querySelector("#academy-lesson");if(!target)return;
   c.last_lesson=l.id;
   const video=l.video?window.StudioAcademy.video(l.video):"";
   target.innerHTML='<article><h2>'+e(l.title)+'</h2>'+(video?'<div class="academy-video"><iframe src="'+e(video)+'" title="'+e(l.title)+'" loading="lazy" referrerpolicy="strict-origin-when-cross-origin" allow="accelerometer; autoplay; encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe></div>':'')+'<p class="editorial-copy">'+e(l.description)+'</p><button class="btn primary" data-academy-complete '+(l.completed?'disabled':'')+'>'+(l.completed?'✓ Aula concluída':'Marcar como concluída')+'</button>'+
   '<h3>Materiais complementares</h3>'+(l.materials.length?l.materials.map(m=>'<button class="btn academy-material-btn" data-academy-download="'+e(m.id)+'">'+e(m.title)+' · PDF ('+Math.ceil(m.size/1000)+' KB)</button>').join(""):'<p class="small muted">Nenhum material disponível.</p>')+
   '<h3>Dúvidas e comentários</h3>'+(l.comments.map(q=>'<div class="academy-comment"><strong>'+e(q.mine?'Você':q.author)+'</strong>'+(q.mine&&q.status!=="published"?'<span class="small muted"> · '+(q.status==="pending"?'Aguardando moderação':'Oculto')+'</span>':'')+'<p>'+e(q.body)+'</p>'+(q.reply?'<div class="academy-reply"><strong>Resposta da instrutora</strong><p>'+e(q.reply)+'</p></div>':'')+'</div>').join(""))+
   '<form id="academy-comment-form"><div class="field"><label for="academy-comment">Enviar uma dúvida</label><textarea id="academy-comment" name="body" maxlength="1500" required></textarea><small class="muted">Não inclua dados pessoais. O comentário será revisado antes de ser publicado às outras alunas.</small></div><button class="btn" type="submit">Enviar</button></form></article>';
   target.querySelector("[data-academy-complete]").onclick=()=>academyWork(async()=>{
     const r=await api.academy("complete",{course:c.id,lesson:l.id});
     const fresh=await api.academy("detail",{course:c.id});activeAcademy=fresh;academyCourseMarkup(fresh);await academyShowLesson(l.id);
     msg(r.certificate?"Parabéns! Você concluiu o curso. Seu certificado está disponível.":"Aula concluída. Progresso salvo.");
   });
   target.querySelectorAll("[data-academy-download]").forEach(b=>b.onclick=()=>academyWork(async()=>{
     const r=await api.academy("download",{course:c.id,lesson:l.id,id:b.dataset.academyDownload});window.StudioAcademy.download(window.StudioAcademy.pdfBytes(r.pdf),r.title);
   }));
   const form=target.querySelector("#academy-comment-form");
   form.onsubmit=ev=>{ev.preventDefault();const f=new FormData(form);lock(form,async()=>{await api.academy("comment",{course:c.id,lesson:l.id,body:f.get("body")});await academyShowLesson(l.id);msg("Dúvida enviada para moderação.")})};
 }
 const portalNavigation=[
   ["booking","Agendar horário","Consulte horários disponíveis","calendarPlus"],
   ["appointments","Meus agendamentos","Acompanhe suas reservas","calendar"],
   ["services","Serviços","Veja opções, valores e duração","sparkle"],
   ["inspirations","Inspirações","Encontre sua próxima referência","heart"],
   ["notifications","Notificações","Acompanhe os avisos do estúdio","bell"],
   ["finance","Meus pagamentos","Consulte seu histórico e valores","wallet"],
   ["profile","Meu perfil","Gerencie seus dados","user"],
   ["forms","Minhas fichas e fotos","Preencha ou consulte suas fichas e fotos privadas","rules"],
   ["rules","Regras do estúdio","Consulte as orientações","rules"],
   ["about","Sobre o estúdio","Conheça a Pintart","studio"],
   ["academy","Meus cursos","Acesse seus cursos e aulas","course"],
   ["products","Vitrine","Veja produtos recomendados","bag"]
 ];
 function orderedPortalNavigation(content){
   const byId=new Map(portalNavigation.map(item=>[item[0],item])),order=Array.isArray(content?.tab_order)?content.tab_order:[];
   const keys=[...new Set([...order.map(k=>k==="anamnesis"?"forms":k).filter(k=>byId.has(k)),...byId.keys()])];
   return keys.map(k=>byId.get(k));
 }
 function applyPortalTabOrder(content){
   const nav=root.querySelector(".customer-menu-grid");if(!nav)return;
   moveDisplayNodes(nav,Array.from(nav.querySelectorAll("[data-customer-tab]")),orderedPortalNavigation(content).map(([id])=>id),node=>node.dataset.customerTab);
 }
 function customerMenuBadge(key,value){
   const card=root.querySelector('[data-customer-tab="'+key+'"]'),badge=card?.querySelector("[data-menu-badge]");
   if(!badge)return;
   badge.textContent=value||"";badge.hidden=!value;
 }
 function portalEditorial(c){
   return (Array.isArray(c.notices)?c.notices:[]).map(n=>'<div class="portal-notice" role="status"><strong>'+e(n.name)+'</strong><p class="editorial-copy">'+e(n.text)+'</p></div>').join('')+
   '<nav class="customer-menu-back" aria-label="Voltar ao menu" hidden><button type="button" class="btn customer-menu-return" data-customer-tab="overview" aria-current="page"><span aria-hidden="true">←</span> Voltar ao menu principal</button></nav>'+
   '<section class="customer-main-menu" aria-labelledby="customer-menu-title"><h2 id="customer-menu-title" tabindex="-1">Menu principal</h2><div id="customer-push-settings" data-push-view="home" hidden></div><nav class="overview-shortcut-grid customer-menu-grid" aria-label="Menu principal">'+orderedPortalNavigation(c).filter(([key])=>key!=="products"||(c.media||[]).some(x=>x.type==="products")).map(([key,title,desc,icon])=>'<button type="button" class="overview-shortcut'+(key==="booking"?" overview-shortcut-primary":"")+'" data-customer-tab="'+key+'"'+(key==="academy"?' hidden':'')+'><span class="overview-shortcut-top"><span class="overview-shortcut-icon" aria-hidden="true">'+overviewIcon(icon)+'</span><span class="overview-arrow" aria-hidden="true">›</span></span><span class="overview-shortcut-copy"><strong>'+title+'</strong><span class="overview-menu-badge" data-menu-badge hidden></span><small>'+desc+'</small></span></button>').join("")+'</nav></section>';
 }
 const workspaceSections={overview:"#customer-overview",services:"#customer-services",booking:".customer-grid",appointments:"#customer-history",finance:"#customer-finance",inspirations:"#customer-inspirations",academy:"#customer-academy",products:"#customer-products",profile:"#customer-profile",forms:"#customer-forms",rules:"#customer-rules",about:"#customer-about"};
 function bindEditorialTabs(onBooking){
   const tabs=root.querySelectorAll("[data-customer-tab],[data-customer-notification-bell]"),menu=root.querySelector(".customer-main-menu"),back=root.querySelector(".customer-menu-back"),menuTitle=root.querySelector("#customer-menu-title");
   const dialog=root.querySelector("#customer-notifications"),push=root.querySelector("#customer-push-settings");
   let homeScroll=0,homeButton=null,noticeOpener=null,noticeScroll=0;
   const noticeClose=dialog.querySelector("[data-close-notices]");
   const movePushHome=()=>{if(push){push.dataset.pushView="home";menuTitle.after(push);push.dispatchEvent(new Event("pintart-push-view"));}};
   const closeNotices=()=>{if(dialog.open)dialog.close();};
   dialog.addEventListener("close",()=>{
     movePushHome();
     root.querySelector("[data-customer-notification-bell]")?.setAttribute("aria-expanded","false");
     if(!dialog.isConnected)return;
     if(dialog.dataset.navigate){delete dialog.dataset.navigate;return;}
     if(noticeOpener?.isConnected&&!noticeOpener.closest("[hidden]"))noticeOpener.focus({preventScroll:true});
     // Native dialog restores focus; keep the underlying viewport stable.
     window.scrollTo({top:noticeScroll,left:0,behavior:"instant"});
   });
   noticeClose.onclick=closeNotices;
   dialog.addEventListener("click",event=>{if(event.target===dialog)closeNotices();});
   tabs.forEach(btn=>btn.onclick=event=>{if(busy)return;const tab=btn.dataset.customerTab||"notifications",home=tab==="overview";
     if(tab==="notifications"){
       if(dialog.open)return;
       noticeScroll=window.scrollY;noticeOpener=btn;
       if(push){push.dataset.pushView=btn.hasAttribute("data-customer-notification-bell")?"quick":"notifications";dialog.querySelector(".customer-notice-settings").append(push);push.dispatchEvent(new Event("pintart-push-view"));}
       dialog.dataset.noticeView=btn.hasAttribute("data-customer-notification-bell")?"quick":"notifications";dialog.showModal();
       root.querySelector("[data-customer-notification-bell]")?.setAttribute("aria-expanded","true");
       noticeClose.focus({preventScroll:true});
       dialog.querySelector(".customer-notice-preferences").open=false;
       dialog.querySelector(".customer-notice-body").scrollTop=0;
       loadCustomerNotices().catch(err=>msg(err.message));
       return;
     }
     // Forms already have an independent dialog. Keep the originating screen visible underneath.
     if(tab==="forms"&&window.PintartForms){
       loadPrivateForms().catch(err=>msg(err.message));return;
     }
     const previousScroll=window.scrollY,fromHome=!menu.hidden;
     if(!home&&fromHome){homeScroll=previousScroll;homeButton=btn;}
     menu.hidden=!home;back.hidden=home;
     Object.entries(workspaceSections).forEach(([k,sel])=>{const section=root.querySelector(sel);if(section)section.hidden=k!==tab});
     tabs.forEach(b=>{if(b===btn)b.setAttribute("aria-current","page");else b.removeAttribute("aria-current")});
     msg("");
     if(tab!=="products")productObserver?.disconnect();if(tab!=="academy"){activeAcademy=null;const a=root.querySelector("#customer-academy");if(a)a.innerHTML="";}
     const fn={overview:loadOverview,profile:loadProfile,forms:()=>loadPrivateForms(),finance:()=>loadFinancialHistory(),services:loadServices,inspirations:loadInspirations,academy:loadAcademy,booking:async()=>{await refreshBookingOrder();await refreshCustomerHistory();await onBooking?.()},appointments:refreshCustomerHistory,products:async()=>bindProducts(),about:refreshStudioAbout}[tab];
     if(fn)fn().catch(err=>msg(err.message));
     if(home&&!fromHome){
       (homeButton?.isConnected?homeButton:menuTitle)?.focus({preventScroll:true});
       window.scrollTo({top:homeScroll,left:0,behavior:"instant"});
     }else if(!home&&event?.isTrusted){
       back.querySelector("button")?.focus({preventScroll:true});
       // Preserve current scroll wherever the new content fits. If the destination
       // would otherwise be outside the viewport, reveal only its own back control.
       window.scrollTo({top:previousScroll,left:0,behavior:"instant"});
       const rect=back.getBoundingClientRect();
       if(rect.bottom<0||rect.top>window.innerHeight-65)back.scrollIntoView({block:"start",behavior:"instant"});
     }
   });
 }
 let formsPendingCount=0,relationshipUnreadCount=0;
 function noticeDestination(n){
   const publication={publication_forms:['forms','Abrir minhas fichas'],publication_agenda:['booking','Ir à agenda'],publication_exception:['booking','Ver horário excepcional'],publication_hours:['booking','Ver agenda'],publication_rules:['rules','Ver regras do estúdio'],publication_prices:['services','Ver serviços e preços'],publication_products:['products','Ver vitrine'],publication_gallery:['inspirations','Ver inspirações'],publication_services:['services','Ver serviços'],publication_studio:['about','Sobre o estúdio']};
   if(n.kind==='wait_offer')return ['appointments','Ver e responder à oferta'];
   if(n.kind==='slot_available')return ['booking',n.booking_time?'Consultar esta vaga':'Consultar horários disponíveis'];
   if(n.kind==='form_request')return ['forms','Preencher ficha'];
   return publication[n.kind]||(n.tab==='booking'?['booking','Ir à agenda']:['overview','Voltar ao menu principal']);
 }
 function noticeIsPending(n){return n.requires_ack===true?!n.acknowledged_at:!n.read_at&&!n.acknowledged_at}
 function relationshipMarkup(data,formRows=[],pendingForms=0){
   const rows=Array.isArray(data.rows)?[...data.rows]:[],pendingRows=rows.filter(noticeIsPending),history=rows.filter(n=>!noticeIsPending(n)),pending=noticeCount(data)+pendingForms;
   const noticeCard=n=>{
    const needs=n.requires_ack===true&&!n.acknowledged_at,confirmed=n.acknowledged_at,unread=noticeIsPending(n),read=!!(n.read_at||confirmed);
    const label='<span class="customer-notice-state '+(read?'is-read':'is-unread')+'">'+(read?'Lida':'Não lida')+'</span>'+(needs?'<span class="customer-notice-ack-state">Ciência pendente</span>':confirmed?'<span class="customer-notice-ack-state is-confirmed">Ciência confirmada</span>':'');
    const target=noticeDestination(n);
    const ack=needs?'<div class="field customer-notice-ack"><label class="customer-consent"><input type="checkbox" data-notice-check><span>Li este aviso e estou ciente.</span></label><button type="button" class="btn primary" data-notice-ack="'+e(n.id)+'" disabled>Confirmar ciência</button></div>':confirmed?'<p class="small muted">Ciência confirmada em '+e(new Date(confirmed).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'}))+'</p>':'';
    return '<article class="customer-record customer-notice-card '+(unread?'is-unread':'is-read')+'" data-notice-card="'+e(n.id)+'" data-notice-state="'+(unread?'unread':'read')+'"><div><div class="customer-notice-heading"><strong>'+e(n.title)+'</strong><div class="customer-notice-labels">'+label+'</div></div><p class="customer-notice-message">'+e(n.message)+'</p>'+(n.kind==='wait_offer'?'<p class="small muted">Responder até '+e(new Date(n.expires_at).toLocaleString('pt-BR',{timeZone:'America/Sao_Paulo'}))+'</p>':'')+
     '<div class="actions customer-notice-actions">'+(!n.requires_ack&&!read?'<button type="button" class="btn primary smallbtn" data-notice-read="'+e(n.id)+'">Marcar como lida</button>':'')+'<button type="button" class="btn smallbtn" data-notice-tab="'+e(target[0])+'"'+(n.booking_date?' data-notice-date="'+e(n.booking_date)+'"':'')+(n.booking_time?' data-notice-time="'+e(n.booking_time)+'"':'')+'>'+e(target[1])+'</button></div>'+ack+'</div></article>';
   };
   const formsCard=pendingForms?'<article class="customer-record customer-notice-card is-unread customer-notice-form-card"><div><div class="customer-notice-heading"><strong>'+pendingForms+' '+(pendingForms===1?'ficha aguardando preenchimento':'fichas aguardando preenchimento')+'</strong><span class="customer-notice-state is-unread">Ação necessária</span></div>'+(formRows.length?'<ul class="customer-notice-form-names">'+formRows.map(r=>'<li>'+e(r.title||'Ficha solicitada')+'</li>').join("")+'</ul>':'<p class="customer-notice-message">Preencha as fichas solicitadas pela Raquel.</p>')+'<button type="button" class="btn primary smallbtn" data-notice-tab="forms">Minhas fichas e fotos</button></div></article>':'';
   const extra=Math.max(0,noticeCount(data)-pendingRows.length);
   return '<div class="customer-notice-summary"><div><span class="customer-notice-total" role="status">'+pending+' '+(pending===1?'pendência em aberto':'pendências em aberto')+'</span><p>'+ (pending||pendingForms?'Confira abaixo seus avisos e fichas pendentes.':'Você está em dia com seus avisos e fichas.')+'</p></div><button type="button" class="btn smallbtn" data-notice-refresh>Atualizar</button></div>'+
   (pendingRows.some(n=>n.requires_ack&&!n.acknowledged_at)?'<p class="small muted customer-notice-help">A leitura não reserva um horário nem substitui o preenchimento de fichas.</p>':'')+(pending||pendingForms?'<section class="customer-notice-group" aria-label="Pendências em aberto"><div class="customer-list customer-notice-feed">'+pendingRows.map(noticeCard).join("")+formsCard+(extra?'<p class="small muted">'+extra+' aviso(s) pendente(s) não retornado(s) na lista. Atualize para consultar.</p>':'')+'</div></section>':'')+
   (history.length?'<section class="customer-notice-group customer-notice-history"><h3>Histórico de notificações</h3><div class="customer-list customer-notice-feed">'+history.map(noticeCard).join("")+'</div></section>':(!pending&&!pendingForms?'<p class="muted">Não há notificações no histórico.</p>':''));
 }
 function noticeCount(result){return Math.max(0,Number(result.unread)||0,Array.isArray(result.rows)?result.rows.filter(noticeIsPending).length:0);}
 function customerNoticeBadge(result){
   relationshipUnreadCount=noticeCount(result);
   const unread=relationshipUnreadCount+formsPendingCount;
   customerMenuBadge("notifications",unread?unread+" "+(unread===1?"pendência":"pendências"):"");
   const bell=root.querySelector("[data-customer-notification-bell]"),badge=bell?.querySelector("[data-bell-badge]");
   if(badge){badge.hidden=unread===0;badge.textContent=unread>99?"99+":String(unread);bell.setAttribute("aria-label",unread?"Notificações ("+unread+(unread===1?" pendência)":" pendências)"):"Notificações");}
 }
 async function loadCustomerNotices(action='list',args={}){
   const target=root.querySelector("#customer-notice-list");if(!target)return;
   if(action==='list')target.innerHTML='<p class="muted">Carregando notificações…</p>';
   try{
     const data=await api.relationship(action,args);if(!target.isConnected)return;
     await refreshFormsBadge();if(!target.isConnected)return;let formRows=[];if(formsPendingCount){try{const records=await api.forms("list");if(Array.isArray(records))formRows=records.filter(r=>r.status==="pending").slice(0,formsPendingCount);}catch{}}if(!target.isConnected)return;customerNoticeBadge(data);target.innerHTML=relationshipMarkup(data,formRows,formsPendingCount);
     target.querySelector('[data-notice-refresh]').onclick=()=>loadCustomerNotices();
     target.querySelectorAll('[data-notice-read]').forEach(b=>b.onclick=()=>{b.disabled=true;loadCustomerNotices('read',{id:b.dataset.noticeRead})});
      target.querySelectorAll('[data-notice-card]').forEach(card=>{
       const check=card.querySelector('[data-notice-check]'),ack=card.querySelector('[data-notice-ack]');
       if(!check||!ack)return;check.onchange=()=>{ack.disabled=!check.checked;};
       ack.onclick=()=>{if(!check.checked)return;ack.disabled=true;check.disabled=true;loadCustomerNotices('ack',{id:ack.dataset.noticeAck,confirmed:true});};
      });
      target.querySelectorAll('[data-notice-tab]').forEach(b=>b.onclick=()=>{
       if(busy)return;const dialog=target.closest("dialog");if(dialog?.open){dialog.dataset.navigate="true";dialog.close();}const dest=root.querySelector('[data-customer-tab="'+b.dataset.noticeTab+'"]');
       (dest&&!dest.hidden?dest:root.querySelector('[data-customer-tab="overview"]'))?.click();
       const bookingDate=b.dataset.noticeDate,bookingTime=b.dataset.noticeTime;
       if(b.dataset.noticeTab==='booking'&&bookingDate){
        const input=root.querySelector('#customer-booking input[name="date"]');
        if(input&&!input.closest('form')?.hidden&&bookingDate>=input.min&&(!input.max||bookingDate<=input.max)){
         input.value=bookingDate;input.dispatchEvent(new Event('change',{bubbles:true}));
         if(bookingTime)msg('Horário divulgado: '+date(bookingDate)+' às '+bookingTime+'. Selecione seu procedimento e confira se a vaga permanece disponível.');
        }
       }
      });
   }catch(err){if(target.isConnected){target.innerHTML='<p>'+e(err.message)+'</p><button class="btn smallbtn" data-notice-refresh>Tentar novamente</button>';target.querySelector('[data-notice-refresh]').onclick=()=>loadCustomerNotices();msg(err.message)}}
 }
 function overviewIcon(name){
   const shapes={calendarPlus:'<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M16 3v4M8 3v4M3 10h18m-9 3v6m-3-3h6"/>',user:'<circle cx="12" cy="8" r="3.5"/><path d="M4 21v-2a6 6 0 0 1 6-6h4a6 6 0 0 1 6 6v2"/>',rules:'<rect x="5" y="4" width="14" height="17" rx="2"/><path d="M9 3h6v4H9zM9 12h6m-6 4h6"/>',studio:'<path d="M3 10h18l-2-6H5l-2 6Zm1 0v10h16V10M9 20v-5h6v5M3 10a3 3 0 0 0 6 0 3 3 0 0 0 6 0 3 3 0 0 0 6 0"/>',course:'<path d="m2 9 10-5 10 5-10 5L2 9Zm4 2v5c3 3 9 3 12 0v-5m4-2v7"/>',bag:'<path d="M5 8h14l2 13H3L5 8Zm4 0V6a3 3 0 1 1 6 0v2"/>',calendar:'<rect x="3" y="5" width="18" height="16" rx="3"/><path d="M16 3v4M8 3v4M3 10h18m-13 5h3m3 0h2"/>',sparkle:'<path d="m12 3 2.5 6.5L21 12l-6.5 2.5L12 21l-2.5-6.5L3 12l6.5-2.5L12 3ZM19 3v4m-2-2h4"/>',heart:'<path d="M20.6 5.6a5.2 5.2 0 0 0-7.4 0L12 6.8l-1.2-1.2a5.2 5.2 0 0 0-7.4 7.4L12 21l8.6-8a5.2 5.2 0 0 0 0-7.4Z"/>',bell:'<path d="M18 8a6 6 0 0 0-12 0c0 7-3 7-3 9h18c0-2-3-2-3-9M10 21h4"/>',wallet:'<rect x="3" y="5" width="18" height="14" rx="3"/><path d="M21 9h-6a3 3 0 0 0 0 6h6m-6-3h.01"/>',gift:'<rect x="3" y="8" width="18" height="4" rx="1"/><path d="M5 12v9h14v-9M12 8v13m0-13C5 8 5 2 9 3c2 0 3 5 3 5Zm0 0c7 0 7-6 3-5-2 0-3 5-3 5Z"/>'};
   return '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true">'+(shapes[name]||shapes.calendar)+'</svg>';
 }
 function overviewMarkup(data){
   const appointments=Array.isArray(data.appointments)?data.appointments:[];
   const today=catalog?.today||new Date().toLocaleDateString("sv-SE",{timeZone:"America/Sao_Paulo"});
   const ordered=appointments.filter(a=>["Confirmado","Pendente"].includes(a.status)&&String(a.date)>=today).sort((a,b)=>String(a.date+" "+a.time).localeCompare(String(b.date+" "+b.time))).slice(0,3);
   return '<div class="overview-section"><div class="overview-section-head"><h2>Próximos atendimentos</h2></div><div class="customer-list overview-appointments">'+(ordered.length?ordered.map(a=>'<article class="overview-appointment"><div class="overview-date"><strong>'+e(String(a.date).split("-")[2]||"")+'</strong><small>'+e(date(a.date))+'</small></div><div class="overview-appointment-info"><strong>'+e(a.service)+'</strong><p>'+e(a.time)+' · '+e(money(a.price))+'</p></div><span class="status '+(a.status==="Confirmado"?"green":"amber")+'">'+e(a.status)+'</span></article>').join(""):'<div class="overview-empty"><span class="overview-shortcut-icon" aria-hidden="true">'+overviewIcon("calendar")+'</span><div><strong>Nenhum atendimento futuro</strong><p class="muted">Agende um horário quando quiser.</p></div></div>')+'</div></div>'+
   '<div class="overview-section"><h2>Meus valores</h2><div class="customer-kpis">'+
    [["Valores em atraso",data.overdue,"debt","wallet"],["Crédito disponível",data.credit,"credit","wallet"],["Cashback",data.cashback,"","gift"]].map(([label,value,cls,icon])=>'<div class="customer-kpi '+cls+'"><span class="overview-kpi-icon" aria-hidden="true">'+overviewIcon(icon)+'</span><p>'+e(label)+'</p><strong>'+e(money(value||0))+'</strong></div>').join("")+'</div>'+
    '<p class="small muted">Crédito e cashback são controles separados. Valores em atraso incluem saldos devedores e recebimentos vencidos; confirme com o estúdio antes de pagar.</p></div>';
 }
 async function loadWorkspaceSection(target,action,label,retry){
   target.innerHTML='<p class="muted">Carregando '+e(label)+'…</p>';
   try{return await api.workspace(action)}catch(err){
     if(target.isConnected){target.innerHTML='<p>Não foi possível carregar '+e(label)+'.</p><button type="button" class="btn smallbtn" data-workspace-retry>Tentar novamente</button>';target.querySelector('[data-workspace-retry]').onclick=()=>retry().catch(error=>msg(error.message))}
     throw err;
   }
 }
 async function loadOverview(){
   const target=root.querySelector("#customer-overview");if(!target)return;
   target.innerHTML='<div class="overview-head overview-section-head"><h2>Seu resumo</h2><button type="button" class="btn smallbtn" data-overview-refresh>Atualizar</button></div><div class="overview-details"></div>';
   target.querySelector("[data-overview-refresh]").onclick=()=>loadOverview().catch(err=>msg(err.message));
   const details=target.querySelector(".overview-details");
   const data=await loadWorkspaceSection(details,"overview","sua visão geral",loadOverview);if(!details.isConnected)return;
   details.innerHTML=overviewMarkup(data);
 }
 // Render only fields explicitly permitted by the customer-finance RPC.
 function financialHistoryMarkup(data,offset=0){
   const list=(rows,empty)=>Array.isArray(rows)&&rows.length?'<div class="customer-list finance-customer-list">'+rows.map(r=>{
     const paid=r.status==="paid",refund=r.status==="refund",status=paid?"Pago":refund?"Estornado":r.status==="scheduled"?"Agendado":"Pendente";
     const parts=paid&&Array.isArray(r.parts)?r.parts:[],method=(paid||refund)&&r.method?'<p class="small muted">'+e(r.method)+(r.card_kind?' · '+e(r.card_kind):'')+'</p>':'';
     return '<article class="customer-record finance-customer-row"><div><strong>'+e(r.label)+'</strong><p class="small muted">'+e(date(r.day))+'</p>'+method+parts.map(p=>'<p class="small muted">'+e(p.method)+' · '+e(money(p.amount))+'</p>').join('')+'</div><div class="finance-customer-value"><strong>'+e(money(r.amount))+'</strong><span class="status '+(paid?'green':refund?'':'amber')+'">'+status+'</span></div></article>';
   }).join('')+'</div>':'<p class="muted">'+e(empty)+'</p>';
   const total=Number(data.history_count||0);
   return '<div class="overview-section-head"><h2>Meus pagamentos</h2><button type="button" class="btn smallbtn" data-finance-refresh>Atualizar</button></div>'+
    '<div class="customer-kpis finance-customer-kpis">'+[["Total pago",data.paid],["Em aberto",data.pending],["Estornos",data.refunded]].map(([label,val])=>'<div class="customer-kpi"><p>'+label+'</p><strong>'+e(money(val||0))+'</strong></div>').join('')+'</div>'+
    '<p class="small muted">Valores registrados pelo estúdio. Pagamentos ainda não conferidos não aparecem como recebidos.</p>'+
    ((Number(data.manual_debt)>0||Number(data.credit)>0)?'<div class="customer-kpis finance-manual-balances">'+(Number(data.manual_debt)>0?'<div class="customer-kpi"><p>Saldo manual devedor</p><strong>'+e(money(data.manual_debt))+'</strong></div>':'')+(Number(data.credit)>0?'<div class="customer-kpi"><p>Crédito disponível</p><strong>'+e(money(data.credit))+'</strong></div>':'')+'</div><p class="small muted">Saldos manuais separados dos atendimentos e cobranças. Confirme com o estúdio antes de pagar.</p>':'')+
    customerTopic("finance-pending","Valores pendentes",list(data.pending_rows,"Nenhum valor pendente."),{level:3})+
    customerTopic("finance-history","Histórico financeiro",list(data.history,"Nenhum pagamento registrado.")+
      (total>50?'<div class="actions finance-pagination">'+(offset>0?'<button class="btn smallbtn" data-finance-offset="'+Math.max(0,offset-50)+'">Anterior</button>':'')+
      '<span class="small muted">'+(offset+1)+'–'+Math.min(offset+50,total)+' de '+total+'</span>'+(offset+50<total?'<button class="btn smallbtn" data-finance-offset="'+(offset+50)+'">Próxima</button>':'')+'</div>':''),{level:3});
 }
 async function loadFinancialHistory(offset=0){
   const target=root.querySelector("#customer-finance");if(!target)return;
   target.innerHTML='<p class="muted">Carregando seus pagamentos…</p>';
   try{
     const data=await api.workspace("financial_history",{offset});
     if(!target.isConnected)return;
     target.innerHTML=financialHistoryMarkup(data,offset);
     target.querySelector("[data-finance-refresh]").onclick=()=>loadFinancialHistory(offset);
     target.querySelectorAll("[data-finance-offset]").forEach(b=>b.onclick=()=>loadFinancialHistory(Number(b.dataset.financeOffset)));
   }catch(err){
     if(target.isConnected){target.innerHTML='<h2>Meus pagamentos</h2><p>Não foi possível carregar os pagamentos.</p><button class="btn" data-finance-retry>Tentar novamente</button>';target.querySelector("[data-finance-retry]").onclick=()=>loadFinancialHistory(offset);}
     msg(err.message);
   }
 }
 function profileMarkup(data){
   const p=data.pending||data;
   const field=(name,label,val,type="text",attr="")=>'<div class="field"><label for="profile-'+name+'">'+label+'</label><input id="profile-'+name+'" name="'+name+'" type="'+type+'" value="'+e(window.PintartPhone.displayField(name,val,type))+'" '+attr+'></div>';
   return '<h2>Meu perfil</h2>'+(data.pending?'<div class="callout info">Alterações de cadastro aguardando aprovação da Raquel. Continue usando os dados atuais para entrar.</div>':'')+
   '<form id="personal-profile"><div class="profile-grid">'+field("name","Nome completo",p.name,"text",'required maxlength="120" autocomplete="name"')+
   field("cpf","CPF"+(data.cpf?' (cadastrado: '+e(data.cpf)+')':''),"","text",'inputmode="numeric" maxlength="14" placeholder="000.000.000-00"')+
   field("birth","Data de nascimento",p.birth,"date",'required min="1900-01-01" max="'+e(catalog.today)+'" autocomplete="bday"')+
   field("email","E-mail",p.email,"email",'maxlength="254" autocomplete="email"')+
   field("phone","Telefone / WhatsApp (+55 e DDD)",p.phone,"tel",'required maxlength="30" autocomplete="tel"')+'</div>'+
   '<p class="small muted">O CPF fica mascarado no portal. Deixe em branco para manter o CPF cadastrado. Alterações no nome, telefone, nascimento e e-mail precisam de confirmação pelo estúdio.</p>'+
   customerTopic('emergency-contact','Contato de emergência','<div class="profile-grid">'+field("emergency_name","Nome do contato",data.emergency_name,"text",'maxlength="120"')+field("emergency_phone","Telefone do contato (+55 e DDD)",data.emergency_phone,"tel",'maxlength="30" placeholder="+55 (47) 99999-9999"')+'</div><p class="small muted">Informe apenas alguém que concorda em ser seu contato de emergência.</p>',{level:3})+'<button type="submit" class="btn primary">Salvar meu perfil</button></form>';
 }
 async function loadProfile(){
   const target=root.querySelector("#customer-profile");if(!target)return;
   const data=await loadWorkspaceSection(target,"profile","seu perfil",loadProfile);if(!target.isConnected)return;
   target.innerHTML=profileMarkup(data);const f=target.querySelector("form");phoneInput(f);

   f.elements.emergency_phone.addEventListener("blur",()=>{try{if(f.elements.emergency_phone.value)f.elements.emergency_phone.value=window.PintartPhone.displayPhone(f.elements.emergency_phone.value)}catch{}});
   f.onsubmit=ev=>{ev.preventDefault();const payload=Object.fromEntries(new FormData(f));lock(f,async()=>{payload.phone=window.PintartPhone.normalize(payload.phone,true);if(payload.emergency_phone)payload.emergency_phone=window.PintartPhone.normalize(payload.emergency_phone,true);const result=await api.workspace("profile_save",payload);await loadProfile();msg(result.pending?"Perfil salvo. As alterações de identificação aguardam aprovação.":"Perfil atualizado.")})};
 }
 // The public catalog and booking use the very same service and photo IDs.
 let serviceSaved=null, selectedEditorial=null, hiddenServiceCatalogueCategories=['Reposição de Unha Quebrada'];
 function serviceCatalogueVisibility(config){return Array.isArray(config)?new Set(config.filter(v=>typeof v==='string'&&v.trim()).map(v=>v.trim())):new Set(['Reposição de Unha Quebrada']);}
 function servicePhotos(service){
   return (Array.isArray(service?.photos)?service.photos:[]).filter(p=>p&&p.id&&safeHttps(p.image));
 }
 // Prices are not properties of an inspiration. Always retrieve the
 // current, authoritative service catalogue before rendering its combinations.
 let liveCatalogRequest=null, displayOrder=null, catalogRevision=0;
 async function refreshLiveCatalog(){
   if(!catalog||!api.hasSession())throw Error("Entre novamente para atualizar o catálogo.");
   const previous=catalog;
   if(liveCatalogRequest?.previous===previous)return liveCatalogRequest.promise;
   const request={previous,promise:null};
   request.promise=(async()=>{
     const fresh=await api.rpc("catalog");
     if(catalog!==previous||!api.hasSession()||!Array.isArray(fresh?.services))throw Error("Não foi possível obter o catálogo atualizado.");
     displayOrder=null;catalogRevision++;
     for(const key of ["services","open","open_months","today","wait_open","priority_enabled","release_days","recurring"])if(Object.prototype.hasOwnProperty.call(fresh,key))catalog[key]=fresh[key];
     applyCustomerBookingAccess(fresh,root);
       if(fresh.content){catalog.content={...(catalog.content||{}),tab_order:fresh.content.tab_order};applyPortalTabOrder(catalog.content);}
     return catalog;
   })().finally(()=>{if(liveCatalogRequest===request)liveCatalogRequest=null;});
   liveCatalogRequest=request;
   return request.promise;
 }
 const publicServices=()=> (catalog.services||[]).filter(s=>!s.addon_only);
 const categoryOf=s=>String(s.category||"").trim()||"Sem categoria";
 // A display-only override never changes the shared catalogue or album choices.
 function orderedPublicServices(){
   const rows=publicServices();
   if(displayOrder?.catalog!==catalog)return rows;
   const rank=displayOrder.rank;
   return rows.slice().sort((a,b)=>(rank.get(a.id)??Infinity)-(rank.get(b.id)??Infinity));
 }

 function serviceGroups(services){
   const groups=new Map();
   for(const service of services){const category=categoryOf(service);if(!groups.has(category))groups.set(category,[]);groups.get(category).push(service);}
   return groups;
 }
 function categoryOptions(groups,placeholder){return '<option value="">'+e(placeholder)+'</option>'+Array.from(groups.keys(),c=>'<option value="'+e(c)+'">'+e(c)+'</option>').join("");}
 function bookingCategoryFields(){
   return '<div class="field"><label for="booking-category">Categoria</label><select id="booking-category" name="category" required>'+categoryOptions(serviceGroups(orderedPublicServices()),"Escolha a categoria")+'</select></div><div class="field" id="booking-service-field" hidden><label for="service">Serviço</label><select id="service" name="service" required disabled><option value="">Escolha o serviço</option></select></div>';
 }
 function syncBookingCategory(f,serviceId,reset=false){
   const category=f.elements.category,service=f.elements.service;if(!category||!service)return;
   const chosen=publicServices().find(s=>s.id===serviceId),groups=serviceGroups(orderedPublicServices());
   if(reset)category.value="";else if(chosen)category.value=categoryOf(chosen);
   const options=groups.get(category.value)||[];
   service.innerHTML='<option value="">Escolha o serviço</option>'+options.map(s=>'<option value="'+e(s.id)+'">'+e(s.name)+' · '+e(money(s.price))+'</option>').join("");
   service.disabled=!options.length;const wrapper=f.querySelector?.("#booking-service-field");if(wrapper)wrapper.hidden=!options.length;
   service.value=options.some(s=>s.id===serviceId)?serviceId:"";
 }
 // Refresh the shared display order when returning to Agenda. A reorder
 // must not discard the current inspiration, repair quantities or quote.
 async function refreshBookingOrder(){
   const f=root.querySelector("#customer-booking");if(!f?.elements.category||!f.elements.service)return;
   try{
     await refreshLiveCatalog();
     if(!f.isConnected||busy||root.querySelector(".customer-grid")?.hidden)return;
     const category=f.elements.category,service=f.elements.service;
     const oldCategory=category.value,oldService=service.value,groups=serviceGroups(orderedPublicServices());
     const selectedCategory=groups.has(oldCategory)?oldCategory:"";
     const options=categoryOptions(groups,"Escolha a categoria");
     category.innerHTML=options;category.value=selectedCategory;
     const validService=(groups.get(selectedCategory)||[]).some(s=>s.id===oldService);
     syncBookingCategory(f,validService?oldService:"");
     // Only invalidate the booking if the chosen category/service is gone.
     if(oldCategory!==selectedCategory||(oldService&&!validService)){
       category.dispatchEvent(new Event("change",{bubbles:true}));
     }
   }catch(err){msg(err.message||"Não foi possível atualizar a ordem dos serviços.");}
 }

 // Reorder existing nodes, not the form or its fields: the selected service,
 // decoration, repair quantities, date, available time and quote stay intact.
 function moveDisplayNodes(parent,nodes,desired,key){
   if(!parent||nodes.length<2)return;
   const positions=new Map(desired.map((id,i)=>[id,i]));
   const sorted=nodes.slice().sort((a,b)=>(positions.get(key(a))??Infinity)-(positions.get(key(b))??Infinity));
   if(sorted.every((node,i)=>node===nodes[i]))return;
   const focused=document.activeElement;
   for(let i=0;i<sorted.length;i++){
     const current=Array.from(parent.children)[i];
     if(current!==sorted[i])parent.insertBefore(sorted[i],current||null);
   }
   if(focused&&focused.isConnected&&document.activeElement!==focused&&parent.contains(focused))focused.focus({preventScroll:true});
 }
 function reorderDisplaySelect(select,ids){
   if(!select)return;
   const value=select.value;
   moveDisplayNodes(select,Array.from(select.options),["",...ids],node=>node.value);
   select.value=value;
 }
 function applyLiveDisplayOrder(tab,section){
   const groups=serviceGroups(orderedPublicServices());
   if(tab==="booking"){
     const f=section.querySelector("#customer-booking");
     if(!f?.elements.category||!f.elements.service)return;
     reorderDisplaySelect(f.elements.category,[...groups.keys()]);
     reorderDisplaySelect(f.elements.service,(groups.get(f.elements.category.value)||[]).map(s=>s.id));
   }else if(tab==="services"){
     const list=section.querySelector(".service-category-list");
     if(!list)return;
     const cards=Array.from(list.querySelectorAll("[data-live-category]"));
     moveDisplayNodes(list,cards,[...groups.keys()],node=>node.dataset.liveCategory);
     for(const card of cards){
       const grid=card.querySelector(".service-catalog");
       if(grid)moveDisplayNodes(grid,Array.from(grid.querySelectorAll("[data-live-service]")),(groups.get(card.dataset.liveCategory)||[]).map(s=>s.id),node=>node.dataset.liveService);
     }
   }
 }
 function applyCustomerBookingAccess(fresh,portal){
   if(typeof fresh.self_booking_allowed!=="boolean")return;
   catalog.self_booking_allowed=fresh.self_booking_allowed;
   catalog.anamnesis_required=fresh.anamnesis_required===true;
   catalog.anamnesis_available=fresh.anamnesis_available!==false;
   catalog.booking_form_required=fresh.booking_form_required===true||catalog.anamnesis_required;
   if(typeof fresh.open==="boolean")catalog.open=fresh.open;
   if(typeof fresh.wait_open==="boolean")catalog.wait_open=fresh.wait_open;
   if(Array.isArray(fresh.open_months))catalog.open_months=fresh.open_months;
   const booking=portal.querySelector("#customer-booking");
   const note=portal.querySelector("#booking-access-note");
   if(note&&booking){
     note.hidden=fresh.self_booking_allowed;
     note.textContent="Agendamento online indisponível no momento. Fale com a Raquel para marcar seu horário.";
   }
   const gateNote=portal.querySelector("#anamnesis-booking-note");
   if(gateNote){
     gateNote.hidden=!catalog.booking_form_required;
     const description=gateNote.querySelector?.("p"),link=gateNote.querySelector?.("button");
     if(description)description.textContent=catalog.anamnesis_required?(catalog.anamnesis_available?"Para agendar, você precisa preencher e enviar sua anamnese.":"Sua anamnese ainda aguarda publicação da Raquel. Você poderá agendar após preencher e enviar a ficha."):"Para agendar, finalize as fichas obrigatórias solicitadas pela Raquel.";
     if(link){link.hidden=catalog.anamnesis_required&&!catalog.anamnesis_available;link.textContent=catalog.anamnesis_required?"Preencher minha anamnese":"Preencher ficha";}
   }
   const paths=portal.querySelector(".booking-paths"),special=portal.querySelector("#customer-special"),normal=portal.querySelector("#customer-booking-panel");
   if(paths)paths.hidden=catalog.booking_form_required;
   if(catalog.booking_form_required&&special&&!special.hidden){special.hidden=true;const fields=special.querySelector("#special-fields");if(fields)fields.disabled=true;if(normal)normal.hidden=false;}
   if(note&&catalog.booking_form_required)note.hidden=true;
   const unavailable=portal.querySelector("#booking-unavailable-note");
   if(unavailable)unavailable.hidden=catalog.booking_form_required;
   if(booking){
     booking.hidden=!fresh.self_booking_allowed;
     const week=portal.querySelector("#customer-week");if(week)week.hidden=!fresh.self_booking_allowed;
     if(!fresh.self_booking_allowed){quote=null;const slots=portal.querySelector("#customer-slots");if(slots){slots.pintartClearBookingResults?.();slots.innerHTML="";}}
   }
   portal.querySelectorAll("[data-reschedule]").forEach(el=>el.hidden=!fresh.self_booking_allowed);
 }
 function startLiveDisplayOrder(portal){
   let pending=false,deferred=false;
   const active=()=>{
     if(!portal.isConnected||document.hidden||busy||!api.hasSession())return null;
     for(const [tab,selector] of Object.entries(workspaceSections)){
       const section=portal.querySelector(selector);
       if(section&&!section.hidden)return {tab,section};
     }
     return null;
   };
   const refresh=async()=>{
     const current=active();
     if(!current||pending||liveCatalogRequest)return;
     if(!portal.querySelector("#customer-notifications")?.open)api.relationship("list").then(result=>{if(portal.isConnected)customerNoticeBadge(result)}).catch(()=>{});
     // Don't disturb an open native dropdown, particularly on touch devices.
     if(current.section.contains(document.activeElement)&&document.activeElement?.tagName==="SELECT"){deferred=true;return;}
     pending=true;deferred=false;const before=catalog,revision=catalogRevision;
     try{
       const fresh=await api.rpc("catalog");
       const now=active();
       if(!now||now.section!==current.section||catalog!==before||catalogRevision!==revision||liveCatalogRequest||!Array.isArray(fresh?.services))return;
       if(now.section.contains(document.activeElement)&&document.activeElement?.tagName==="SELECT"){deferred=true;return;}
       displayOrder={catalog:before,rank:new Map(fresh.services.map((s,i)=>[s.id,i]))};
       applyCustomerBookingAccess(fresh,portal);if(now.tab==="overview"||now.tab==="forms")void refreshFormsBadge();
       if(fresh.content){catalog.content={...(catalog.content||{}),tab_order:fresh.content.tab_order};applyPortalTabOrder(catalog.content);}
       applyLiveDisplayOrder(now.tab,now.section);
     }catch{/* Keep the existing form on a transient network failure. */}
     finally{pending=false;}
   };
   const onVisibility=()=>{if(!document.hidden)void refresh();};
   portal.addEventListener("focusout",()=>{if(deferred)setTimeout(()=>void refresh(),0);});
   const timer=setInterval(()=>{if(!portal.isConnected){clearInterval(timer);document.removeEventListener("visibilitychange",onVisibility);return;}void refresh();},60000);
   document.addEventListener("visibilitychange",onVisibility);
 }
 function catalogServiceMarkup(){
   const hidden=serviceCatalogueVisibility(hiddenServiceCatalogueCategories);
   const services=orderedPublicServices().filter(s=>!hidden.has(categoryOf(s)));
   const saveButton=p=>{const saved=serviceSaved?.has(p.id);return '<button type="button" class="btn service-save-button" data-save-service-photo="'+e(p.id)+'" data-save="'+(!saved)+'"'+(!serviceSaved?' disabled':'')+'>'+(saved?'Remover dos salvos':'Salvar no meu perfil')+'</button>'};
   const bookingButton=s=>catalog.open?'<button type="button" class="btn primary service-book-button" data-book-service="'+e(s.id)+'">Agendar serviço</button>':'';
   return '<h2>Serviços</h2><p class="muted service-intro">Conheça os procedimentos, valores e exemplos de cada serviço. '+(catalog.open?'Escolha o tipo de unha para ver os procedimentos correspondentes.':'A agenda online está fechada no momento.')+'</p>'+
    (services.length?'<div class="service-category-list">'+Array.from(serviceGroups(services),([category,items])=>'<details class="service-group" data-live-category="'+e(category)+'"><summary><span>'+e(category)+'</span><span class="service-group-arrow" aria-hidden="true">⌄</span></summary><div class="service-group-body">'+'<div class="service-catalog">'+items.map(s=>{
      const photos=servicePhotos(s);
      return '<article class="service-catalog-card" data-live-service="'+e(s.id)+'"><div class="service-card-heading"><div>'+'<h3>'+e(s.name)+'</h3></div><div class="service-price"><strong>'+e(money(s.price))+'</strong></div></div>'+
        (s.description?'<p class="editorial-copy">'+e(s.description)+'</p>':'')+(s.maximum_days>0?'<p class="small muted">Manutenção até '+e(s.maximum_days)+' dias</p>':s.maintenance_days>0?'<p class="small muted">Prazo de manutenção: '+e(s.maintenance_days)+' dias</p>':'')+
        (photos.length?'<details class="service-photo-disclosure"><summary>Ver fotos ('+photos.length+')</summary><div class="service-photo-grid'+(photos.length===1?' single-photo':'')+'">'+photos.map(p=>'<figure class="service-photo-card">'+publicImage(p.image,p.title||s.name,'editorial-image service-photo')+'<figcaption>'+e(p.title||s.name)+'</figcaption>'+ '<div class="actions service-photo-actions">'+saveButton(p)+'</div></figure>').join('')+'</div></details>':'')+
        '<div class="service-card-footer"><small class="muted">Valor vigente. O preço é confirmado na data escolhida.</small>'+ (catalog.open?'<div class="actions service-actions">'+bookingButton(s)+'</div>':'')+'</div></article>';
    }).join('')+'</div></div></details>').join('')+'</div>':'<p class="muted">Nenhum serviço ativo no momento.</p>');
 }
 function clearBookingReference(){selectedInspiration=null;selectedEditorial=null;}
 function keepReferenceForService(serviceId){
   if(!selectedEditorial||(selectedEditorial.serviceId&&selectedEditorial.serviceId!==serviceId))clearBookingReference();
 }
 function openBooking(serviceId,reference=null){
   if(busy||!catalog.open)return;
   const f=root.querySelector("#customer-booking");
   if(!f)return;
   root.querySelector('[data-customer-tab="booking"]')?.click();
   syncBookingCategory(f,serviceId,!serviceId);
   f.elements.service.value=serviceId||"";
   selectedEditorial=reference;selectedInspiration=reference?.ref||null;
   f.elements.service.dispatchEvent(new Event("change",{bubbles:true}));
   renderServiceExamples();renderBookingAddons();
   (serviceId?f.elements.date:(f.elements.category||f.elements.service)).focus();
 }
 function startServiceBooking(serviceId){
   if(!publicServices().some(s=>s.id===serviceId))return msg("Este serviço não está mais disponível.");
   openBooking(serviceId);
 }
 function inspirationServices(photo){
   if(photo.kind!=="studio")return [];
   if(Array.isArray(photo.inspiration_links))return publicServices().filter(s=>photo.inspiration_links.some(l=>l.serviceId===s.id)&&!!inspirationPackage(photo,s));
   return publicServices().filter(s=>(s.id===photo.service_id||(s.photos||[]).some(p=>p.id===photo.id))&&!!inspirationPackage(photo,s));
 }
 function inspirationService(photo){return inspirationServices(photo)[0];}
 function priceOnDate(item,wantedDate){
   const revisions=Array.isArray(item?.price_revisions)?item.price_revisions:[];
   const active=wantedDate?revisions.filter(r=>/^\d{4}-\d{2}-\d{2}$/.test(r.date)&&r.date<=wantedDate&&Number.isFinite(Number(r.price))).sort((a,b)=>b.date.localeCompare(a.date))[0]:null;
   return Number(active?.price??item?.price);
 }
 function inspirationPackage(photo,service,wantedDate){
   const link=Array.isArray(photo.inspiration_links)?photo.inspiration_links.find(x=>x.serviceId===service?.id):null;if(Array.isArray(photo.inspiration_links)&&!link)return null;const rows=link?.addons??photo.inspiration_addons??[];
   if(!Array.isArray(rows)||rows.length>30)return null;
   if(!service)return rows.length?null:{selection:[],price:null,duration:null,items:[]};
   const seen=new Set(),items=[];
   for(const row of rows){
     if(!row||typeof row!=="object")return null;
     const a=(service.addons||[]).find(x=>x.id===row.id),qty=row.qty;
     if(!Addons.validRow(a,row)||seen.has(row.id))return null;
     seen.add(row.id);items.push({...Addons.selected(row,a),name:a.name,price:priceOnDate(a,wantedDate),duration:Number(a.duration)});
   }
   try{Addons.validate(service.addons||[],rows)}catch{return null}
   const price=Math.round((priceOnDate(service,wantedDate)+items.reduce((n,a)=>n+a.price*a.qty,0)+Number.EPSILON)*100)/100,duration=Number(service.duration)+items.reduce((n,a)=>n+a.duration*a.qty,0);
   if(!Number.isFinite(price)||!Number.isFinite(duration)||duration>1440)return null;
   return {selection:items.map(a=>({id:a.id,qty:a.qty,...(a.billingMode?{billingMode:a.billingMode}:{})})),price,duration,items};
 }
 function inspirationUpcomingPrices(photo,service,today){
   const initial=inspirationPackage(photo,service);if(!initial||!service)return [];
   const relevant=[service,...initial.items.map(a=>(service.addons||[]).find(x=>x.id===a.id)).filter(Boolean)];
   const days=[...new Set(relevant.flatMap(a=>(Array.isArray(a.price_revisions)?a.price_revisions:[]).map(r=>r.date)).filter(d=>/^\d{4}-\d{2}-\d{2}$/.test(d)&&d>today))].sort();
   let prior=initial.price;
   return days.flatMap(d=>{const q=inspirationPackage(photo,service,d);if(!q||q.price===prior)return [];prior=q.price;return [{date:d,price:q.price,duration:q.duration}];});
 }
 function startInspirationBooking(photo,serviceId){return refreshInspirationBooking(photo,serviceId);}
 async function refreshInspirationBooking(photo,serviceId){
   if(!photo||busy||!catalog.open)return;
   const beforeService=serviceId?inspirationServices(photo).find(x=>x.id===serviceId):inspirationService(photo);
   const before=inspirationPackage(photo,beforeService),target=root.querySelector("#customer-inspirations");
   const selected=beforeService?.id||serviceId;
   busy=true;
   let service,combination,currentPhoto;
   try{
     const [,data]=await Promise.all([refreshLiveCatalog(),api.workspace("inspirations")]);
     if(!target?.isConnected||target.hidden)return;
     currentPhoto=[...(data.studio||[]),...(data.shared||[]),...(data.uploads||[])].find(x=>x.id===photo.id&&x.kind===photo.kind);
     if(currentPhoto){service=selected?inspirationServices(currentPhoto).find(x=>x.id===selected):inspirationService(currentPhoto);combination=inspirationPackage(currentPhoto,service);}
     if(!catalog.open||!currentPhoto||!combination||((selected||photo.kind==="studio")&&!service)||JSON.stringify(before)!==JSON.stringify(combination)){
       await loadInspirations();msg("O catálogo foi atualizado. Confira o serviço, o valor e o tempo antes de agendar.");return;
     }
   }catch(err){msg(err.message||"Não foi possível conferir os valores e tempos atuais.");return;}
   finally{busy=false;}
   if(!publicServices().length)return msg("Nenhum serviço ativo no momento.");
   const ref=currentPhoto.kind==="studio"?currentPhoto.id:"upload:"+currentPhoto.id;
   openBooking(service?.id,{ref,title:currentPhoto.title,serviceId:service?.id||null,addons:combination.selection,locked:currentPhoto.kind==="studio"&&!!service,photo:currentPhoto});
 }
 function renderServices(){
   const target=root.querySelector("#customer-services");if(!target)return;
   const opened=Array.from(target.querySelectorAll("details"),d=>d.open);
   target.innerHTML=catalogServiceMarkup();target.querySelectorAll("details").forEach((d,i)=>{if(opened[i])d.open=true});
   target.querySelectorAll("[data-book-service]").forEach(b=>b.onclick=()=>startServiceBooking(b.dataset.bookService));
   target.querySelectorAll("[data-save-service-photo]").forEach(b=>b.onclick=async()=>{
     if(busy||!serviceSaved)return;
     const id=b.dataset.saveServicePhoto,save=b.dataset.save==="true";
     busy=true;b.disabled=true;
     try{
       await api.workspace("favorite",{id,kind:"studio",save});
       if(save)serviceSaved.add(id);else serviceSaved.delete(id);
       b.dataset.save=String(!save);b.textContent=save?"Remover dos salvos":"Salvar no meu perfil";
       msg(save?"Referência salva no seu perfil.":"Referência removida dos salvos.");
     }catch(err){msg(err.message)}finally{busy=false;b.disabled=false}
   });
 }
 async function loadServices(){
   const target=root.querySelector("#customer-services");if(!target)return;
   serviceSaved=null;target.innerHTML='<p class="muted">Atualizando os serviços…</p>';
   try{
     const [,data]=await Promise.all([refreshLiveCatalog(),api.workspace("inspirations")]);if(!target.isConnected)return;
     hiddenServiceCatalogueCategories=data.hidden_catalog_categories;
     serviceSaved=new Set((data.favorites||[]).filter(f=>f.kind==="studio").map(f=>f.id));
     if(!target.hidden)renderServices();
   }catch(err){if(target.isConnected&&!target.hidden){target.innerHTML='<p>Não foi possível consultar os valores atuais.</p><button type="button" class="btn" data-catalog-retry>Tentar novamente</button>';target.querySelector("[data-catalog-retry]").onclick=()=>loadServices();msg(err.message);}}
 }
// Album tabs are independent from service categories. Legacy photos are classified using their linked modalities until Raquel explicitly assigns tabs.
const AlbumTabs=(()=>{
 const key=v=>String(v||'').normalize('NFD').replace(/[\u0300-\u036f]/g,'').trim().toLocaleLowerCase('pt-BR');
 const defaults=[['alongamento','Alongamento'],['banho-gel','Banho de gel'],['blindagem','Blindagem'],['esmaltacao-gel','Esmaltação em gel'],['troca-esmalte','Troca de esmalte']].map(([id,name],i)=>({id,name,order:i+1,match:[key(name)]}));
 function tabs(config){
  if(!Array.isArray(config))return defaults.map(x=>({...x,match:x.match.slice()}));
  const seen=new Set();return config.filter(x=>x&&typeof x.id==='string'&&/^[a-zA-Z0-9_-]{1,80}$/.test(x.id)&&typeof x.name==='string'&&x.name.trim()&&x.name.length<=60&&!seen.has(x.id)&&seen.add(x.id)).slice(0,50).map(x=>({id:x.id,name:x.name.trim(),order:Number.isFinite(Number(x.order))?Number(x.order):999,match:Array.isArray(x.match)?x.match.filter(v=>typeof v==='string').map(key):[]})).sort((a,b)=>a.order-b.order||a.name.localeCompare(b.name,'pt-BR'));
 }
 function matches(tab,service){
  const category=key(service.category??service.cat);
  if(!tab.match.length||tab.match.includes(category))return true;
  // The studio may group both techniques in Services without merging their albums.
  if(category==='alongamento e banho de gel'){
   const name=key(service.name);
   const modality=/\bbanho de gel\b/.test(name)?'banho de gel':/^(alongamento|manutencao)(?:\s|$)/.test(name)?'alongamento':'';
   return !!modality&&tab.match.includes(modality);
  }
  return false;
 }
 function membership(photo,services,config){const available=tabs(config),assigned=photo.albumTabIds??photo.album_tab_ids;return Array.isArray(assigned)?available.filter(t=>assigned.includes(t.id)):available.filter(t=>t.match.length&&services.some(s=>matches(t,s)));}
 function change(config,action,id,values={}){
  const current=tabs(config),old=current.find(t=>t.id===id);
  if(action==='remove'){if(!old)throw Error('Categoria indisponível.');return current.filter(t=>t.id!==id);}
  if(!['create','edit'].includes(action)||action==='edit'&&!old||action==='create'&&old)throw Error('Categoria indisponível.');
  const name=String(values.name||'').trim().replace(/\s+/g,' '),order=Number(values.order);
  if(name.length<2||name.length>60||/[\u0000-\u001f\u007f]/.test(name)||current.some(t=>t.id!==id&&key(t.name)===key(name)))throw Error('Informe um nome diferente, entre 2 e 60 caracteres.');
  if(!Number.isInteger(order)||order<1||order>999)throw Error('Informe a ordem entre 1 e 999.');
  if(action==='create'&&current.length>=50)throw Error('Limite de 50 categorias.');
  return tabs([...current.filter(t=>t.id!==id),{id,name,order,match:old?.match||[]}]);
 }
 return {tabs,matches,membership,change};
})();

 const favoriteKey=x=>x.kind+":"+x.id;
 let inspirationCategory="";
 function inspirationMarkup(data){
   const all=[...(data.studio||[]),...(data.shared||[])],saved=new Set((data.favorites||[]).map(favoriteKey));
   const exampleIds=new Set((catalog.services||[]).flatMap(s=>(s.photos||[]).map(p=>p.id)));
   // Keep previously saved references accessible, but do not duplicate service examples in the public album.
   const editorial=all.filter(x=>x.kind!=="studio"||(!x.service_example&&!exampleIds.has(x.id)&&(!(x.service_id||(Array.isArray(x.inspiration_links)?x.inspiration_links.length:x.service_linked))||inspirationServices(x).length>0)));
   const photo=x=>x.kind==='studio'?'<button type="button" class="inspiration-zoom" aria-label="Ampliar foto: '+e(x.title)+'">'+publicImage(x.image,x.title,"editorial-image")+'</button>':'<div class="reference-photo" data-private-image="'+e(x.id)+'" role="img" aria-label="'+e(x.title)+'">Carregando foto…</div>';
   const card=(x,album=null)=>{
     const linked=inspirationServices(x).filter(s=>!album||AlbumTabs.matches(album,s)),service=linked[0];
     const combinations=linked.map(s=>({service:s,quote:inspirationPackage(x,s)})).filter(x=>x.quote);
     const linkChoices=combinations.length>1?'<label>Serviço / intervalo da manutenção<select data-inspiration-service-choice>'+combinations.map(({service:s,quote:q})=>'<option value="'+e(s.id)+'">'+e(s.name+' · '+money(q.price)+' · '+q.duration+' min')+'</option>').join('')+'</select></label>':'';

     const upcoming=combinations.flatMap(({service:s})=>inspirationUpcomingPrices(x,s,catalog.today).map(r=>'<p class="small muted" data-inspiration-revision>'+ (combinations.length>1?e(s.name)+' · ':'')+'A partir de '+e(date(r.date))+': <strong>'+e(money(r.price))+'</strong> · '+e(r.duration)+' min</p>')).join('');
     const isSaved=saved.has(favoriteKey(x)),upload=x.kind==='upload';
     const combination=inspirationPackage(x,service);
     const canBook=catalog.open&&publicServices().length>0&&!!combination&&(x.kind!=='studio'||!!service);
     const combinationMarkup=linkChoices|| (service&&combination?'<div class="inspiration-price"><strong>'+e(service.name)+'</strong>'+(combination.items.length?'<small>'+combination.items.map(a=>e((Addons.mode(a)==="block"?"":Addons.displayed(a,a.qty)+" × ")+a.name)).join(' · ')+'</small>':'')+'<strong class="inspiration-total">'+e(money(combination.price))+' · '+e(combination.duration)+' min</strong><small class="muted">Decoração inclusa. Reposição e reparos não inclusos. Valor e tempo finais na data escolhida.</small></div>':'');
     const book='<button type="button" class="btn primary" data-book-inspiration="'+e(x.id)+'" data-book-kind="'+e(x.kind)+'" data-inspiration-book-service="'+e(service?.id||"")+'"'+(canBook?'':' disabled')+'>Agendar com essa inspiração</button>';
     const manage=upload?'<button type="button" class="btn danger" data-delete-upload="'+e(x.id)+'">Excluir foto</button>':'<button type="button" class="btn" data-favorite-id="'+e(x.id)+'" data-kind="'+e(x.kind)+'" data-save="'+(!isSaved)+'">'+(isSaved?'Remover dos salvos':'Salvar no meu perfil')+'</button>';
     return '<article class="editorial-item">'+photo(x)+(x.category?'<small class="muted">'+e(x.category)+'</small>':'')+'<h3>'+e(x.title)+'</h3>'+(x.caption?'<p class="editorial-copy">'+e(x.caption)+'</p>':'')+
       combinationMarkup+upcoming+(linkChoices?'<p class="small muted">Decoração inclusa. Reposição e reparos não inclusos.</p>':'')+
       (upload?'<p class="small muted">'+(x.published?'Publicada pelo estúdio':x.allow_publish?'Privada · autorização para publicação concedida':'Privada · somente você e Raquel')+'</p>':'')+
       (!canBook?'<p class="small muted">'+(!catalog.open?'Agenda online fechada.':!combination?'Combinação indisponível. O estúdio precisa revisar os adicionais.':'Serviço indisponível no momento.')+'</p>':'')+'<div class="actions editorial-actions">'+book+manage+'</div></article>';
   };
   const available=all.filter(x=>saved.has(favoriteKey(x)));
   const tabs=AlbumTabs.tabs(data.album_categories),membership=x=>AlbumTabs.membership(x,inspirationServices(x),data.album_categories);
   if(inspirationCategory&&!tabs.some(t=>t.id===inspirationCategory))inspirationCategory="";
   const selected=tabs.find(t=>t.id===inspirationCategory);
   const filtered=selected?editorial.filter(x=>membership(x).some(t=>t.id===selected.id)&&(!inspirationServices(x).length||inspirationServices(x).some(s=>AlbumTabs.matches(selected,s)))):[];
   const categoryPicker='<div class="actions" aria-label="Escolha a modalidade">'+tabs.map(t=>'<button type="button" class="btn'+(inspirationCategory===t.id?' primary':'')+'" data-album-tab="'+e(t.id)+'" aria-pressed="'+(inspirationCategory===t.id)+'">'+e(t.name)+'</button>').join('')+'</div>';
   const otherRefs=editorial.filter(x=>x.kind==='shared'||(x.kind==='studio'&&!inspirationServices(x).length&&!Array.isArray(x.album_tab_ids)&&!membership(x).length));
   return customerTopic('inspiration-album','Inspirações',categoryPicker+'<div class="editorial-grid inspiration-grid">'+(selected?(filtered.length?filtered.map(x=>card(x,selected)).join(""):'<p class="muted">Nenhuma inspiração nesta categoria.</p>'):'<p class="muted">Selecione a modalidade para visualizar as inspirações.</p>')+'</div>',{primary:true,action:'<button type="button" class="btn smallbtn" data-inspiration-refresh>Atualizar</button>'})+
   (otherRefs.length?customerTopic('other-references','Outras referências','<div class="editorial-grid inspiration-grid">'+otherRefs.map(x=>card(x)).join("")+'</div>'):'')+
   customerTopic('saved-references','Minhas referências salvas','<div class="editorial-grid inspiration-grid">'+(available.length?available.map(x=>card(x)).join(""):'<p class="muted">Salve as inspirações de que gostar para consultar aqui.</p>')+'</div>')+
   customerTopic('private-photos','Minhas fotos','<p class="small muted topic-intro">As fotos que você anexar ficam privadas para você e Raquel; elas só aparecem no álbum geral se você autorizar e Raquel publicar.</p><div class="editorial-grid inspiration-grid">'+((data.uploads||[]).length?data.uploads.map(x=>card(x)).join(""):'<p class="muted">Nenhuma foto anexada.</p>')+'</div>')+
   customerTopic('attach-reference','Anexar referência','<form id="inspiration-upload" class="reference-form"><div class="field"><label>Título<input name="title" maxlength="120" required placeholder="Ex.: francesinha delicada"></label></div><div class="field"><label>Observação (opcional)<textarea name="caption" maxlength="500" rows="3"></textarea></label></div><div class="field"><label>Foto (JPG, PNG ou WebP, até 15 MB antes da compactação)<input name="photo" type="file" accept="image/jpeg,image/png,image/webp" required></label></div><label class="customer-consent"><input type="checkbox" name="allow_publish"><span>Autorizo Raquel a publicar esta foto como inspiração para outras clientes, se desejar.</span></label><p class="small muted">Não envie documentos, imagens íntimas ou fotos de outras pessoas sem permissão. Até 12 fotos por perfil. A foto será compactada.</p><button type="submit" class="btn primary">Salvar referência privada</button></form>');
 }
 async function compactReference(file){
   if(!file||!["image/jpeg","image/png","image/webp"].includes(file.type)||file.size>15*1024*1024)throw Error("Selecione uma imagem JPG, PNG ou WebP de até 15 MB.");
   const bmp=await createImageBitmap(file);
   try{
     const canvas=document.createElement("canvas"),ctx=canvas.getContext("2d");
     for(const side of [1100,900,700,500]){
       const ratio=Math.min(1,side/Math.max(bmp.width,bmp.height));canvas.width=Math.max(1,Math.round(bmp.width*ratio));canvas.height=Math.max(1,Math.round(bmp.height*ratio));
       ctx.fillStyle="#fff";ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(bmp,0,0,canvas.width,canvas.height);
       for(const quality of [.82,.7,.58,.45]){const str=canvas.toDataURL("image/jpeg",quality).split(",")[1];if(str&&str.length<=200000)return str;}
     }
     throw Error("Não foi possível compactar a foto.");
   }finally{bmp.close()}
 }
 let imageObserver=null;
 async function loadInspirations(){
   const target=root.querySelector("#customer-inspirations");if(!target)return;
   let data;
   try{[,data]=await Promise.all([refreshLiveCatalog(),loadWorkspaceSection(target,"inspirations","suas inspirações",loadInspirations)]);}
   catch(err){if(target.isConnected){target.innerHTML='<p>Não foi possível consultar os valores atuais das inspirações.</p><button type="button" class="btn" data-catalog-retry>Tentar novamente</button>';target.querySelector("[data-catalog-retry]").onclick=()=>loadInspirations().catch(error=>msg(error.message));}throw err;}
   if(!target.isConnected)return;imageObserver?.disconnect();
   target.innerHTML=inspirationMarkup(data);
   target.querySelectorAll("[data-album-tab]").forEach(button=>button.onclick=()=>{inspirationCategory=button.dataset.albumTab;loadInspirations().catch(err=>msg(err.message));});
   const pictures=new Map();
   const loadPhoto=async node=>{try{let key=node.dataset.privateImage;if(!pictures.has(key))pictures.set(key,api.workspace("image",{id:key}));const img=await pictures.get(key);if(node.isConnected&&/^[A-Za-z0-9+/=]+$/.test(img.photo)){const image=document.createElement("img");image.className="editorial-image";image.alt=node.getAttribute("aria-label")||"Referência";image.src="data:image/jpeg;base64,"+img.photo;node.replaceWith(image)}}catch{if(node.isConnected)node.textContent="Foto indisponível."}};
   if("IntersectionObserver" in window){imageObserver=new IntersectionObserver(entries=>{entries.forEach(x=>{if(x.isIntersecting){imageObserver.unobserve(x.target);loadPhoto(x.target)}})},{rootMargin:"100px"});target.querySelectorAll("[data-private-image]").forEach(n=>imageObserver.observe(n))}
   else target.querySelectorAll("[data-private-image]").forEach(loadPhoto);
   const action=(b,fn)=>async()=>{if(busy)return;busy=true;b.disabled=true;try{await fn()}catch(err){msg(err.message)}finally{busy=false;b.disabled=false}};
   target.querySelectorAll("[data-book-inspiration]").forEach(b=>b.onclick=()=>startInspirationBooking([...(data.studio||[]),...(data.shared||[]),...(data.uploads||[])].find(x=>x.id===b.dataset.bookInspiration&&x.kind===b.dataset.bookKind),b.closest(".editorial-item")?.querySelector("[data-inspiration-service-choice]")?.value||b.dataset.inspirationBookService));
   const refresh=target.querySelector("[data-inspiration-refresh]");refresh.onclick=action(refresh,loadInspirations);
   target.querySelectorAll("[data-favorite-id]").forEach(b=>b.onclick=action(b,async()=>{await api.workspace("favorite",{id:b.dataset.favoriteId,kind:b.dataset.kind,save:b.dataset.save==="true"});await loadInspirations();msg(b.dataset.save==="true"?"Inspiração salva no seu perfil.":"Inspiração removida dos salvos.")}));
   target.querySelectorAll("[data-delete-upload]").forEach(b=>b.onclick=action(b,async()=>{if(!confirm("Excluir esta foto do seu perfil e do álbum, se estiver publicada?"))return;await api.workspace("delete_upload",{id:b.dataset.deleteUpload});await loadInspirations();msg("Foto excluída.")}));
   const f=target.querySelector("#inspiration-upload");f.onsubmit=ev=>{ev.preventDefault();const v=new FormData(f);lock(f,async()=>{const photo=await compactReference(v.get("photo"));await api.workspace("upload",{title:v.get("title"),caption:v.get("caption"),allow_publish:v.get("allow_publish")==="on",photo});await loadInspirations();msg("Foto armazenada no seu perfil.")})};
 }
 document.addEventListener("visibilitychange",()=>{
   const target=root.querySelector("#customer-inspirations");
   const form=target?.querySelector("#inspiration-upload");
   if(document.hidden||busy||!target||target.hidden||!api.hasSession())return;
   if(form&&[...new FormData(form).values()].some(v=>typeof v==="string"?v.trim():v?.size>0))return;
   loadInspirations().catch(err=>msg(err.message));
 });
 async function sharedReceiptPage(){
   const key=receiptKey;
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>Seu recibo</h1><div id="customer-message" role="status">Conferindo o acesso ao documento…</div><div id="shared-receipt"></div><button class="btn" id="receipt-back" type="button">Ir para a área da cliente</button><button class="btn" id="receipt-logout" type="button">Sair</button></section></div>';
   root.querySelector("#receipt-back").onclick=()=>{receiptKey=null;showPage().catch(err=>msg(err.message))};
   root.querySelector("#receipt-logout").onclick=async()=>{receiptKey=null;await logoutCustomer();loginPage()};
   try{
     const r=await api.sharedReceipt(key);if(key!==receiptKey)return;
     const container=root.querySelector("#shared-receipt");
     container.innerHTML='<div class="receipt-document"><p class="small muted">RECIBO '+e(StudioReceipts.number(r))+'</p><h2>'+e(StudioReceipts.money(r.amount))+'</h2><p>'+e(r.client_name)+'</p><p>'+e(r.service_name)+' · '+e(StudioReceipts.date(r.payment_date))+'</p></div><button class="btn primary" type="button" id="open-receipt-pdf" disabled>Baixar PDF</button>';
     msg("Recibo disponível. Preparando PDF…");
     const logo=await fetch('./logo-pintart-pdf.jpg');if(!logo.ok)throw Error("Não foi possível preparar o documento.");
     const file=new File([StudioReceipts.buildPdf(r,new Uint8Array(await logo.arrayBuffer()))],'recibo-'+StudioReceipts.number(r)+'.pdf',{type:'application/pdf'});
     const button=root.querySelector("#open-receipt-pdf");if(!button||receiptKey!==key)return;
     button.disabled=false;msg("");
     button.onclick=()=>{const u=URL.createObjectURL(file),a=document.createElement("a");a.href=u;a.download=file.name;document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(u),10000)};
   }catch(err){msg(err.message)}
 }
 async function showRequirements(items){
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><img class="official-login-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria"><h1>'+e(items.some(isStudioRulesItem)?'Ciência das regras do estúdio':'Termos e comunicados')+'</h1><p class="muted">Leia os itens atualizados e confirme sua ciência para prosseguir. Uma nova confirmação será pedida quando houver alterações.</p><form id="requirements-form">'+requirementsFields(items)+'<div id="customer-message" role="status"></div><button type="submit" class="btn primary">Li e estou ciente</button><button type="button" class="btn" id="requirements-logout">Sair</button></form></section></div>';
   const f=root.querySelector('form');
   root.querySelector('#requirements-logout').onclick=async()=>{await logoutCustomer();studentMode?studentLoginPage():loginPage()};
   f.onsubmit=ev=>{ev.preventDefault();if(!f.checkValidity()){f.reportValidity();return;}lock(f,async()=>{await api.rpc('accept_requirements',{accepted:acceptanceItems(items)});catalog=await api.rpc('catalog');await showPage()})};
 }
 async function showStudentWorkspace(){
   const content=catalog.content||{};
   root.innerHTML='<div class="portal"><header class="portalheader"><div class="portal-brand">'+(publicImage(content.logo,content.studio||"Pintart","portal-logo")||'<img class="portal-logo official-portal-logo" src="./logo-pintart.webp" alt="Pintart Esmalteria">')+'<span class="portal-brand-name">'+e(content.studio||"Pintart")+'</span></div><button class="btn" id="student-logout">Sair</button></header><section class="customer-hero"><div><p class="portal-greeting">Olá, '+e(catalog.name)+'!</p><h1>Área da aluna</h1><p>Acompanhe suas aulas, materiais e certificados.</p></div></section><div id="customer-message" role="status"></div><section class="card panel" id="customer-academy"><p>Carregando seus cursos…</p></section></div>';
   root.querySelector("#student-logout").onclick=async()=>{if(busy)return;busy=true;try{await logoutCustomer();studentLoginPage()}finally{busy=false}};
   await loadAcademy();
 }
 function bookingMonthClosed(catalog,date){return Array.isArray(catalog.open_months)&&!catalog.open_months.includes(String(date).slice(0,7));}
 function bookingClosedReason(catalog,date){return catalog.open===false?'agenda_closed':bookingMonthClosed(catalog,date)?'month_closed':''}
 function bookingClosedMessage(reason){return reason==='agenda_closed'?'A agenda online está fechada.':reason==='month_closed'?'Mês ainda não liberado.':'Dia sem expediente para reservas online.'}
 async function consultBookingSlots(args){const closed=bookingClosedReason(catalog,args.date);return closed?{slots:[],availability_closed:closed}:api.rpc("slots",args)}

 function bookingWeekDates(anchor){
   const d=new Date(anchor+"T12:00:00Z");if(!Number.isFinite(d.getTime()))return [];
   d.setUTCDate(d.getUTCDate()-((d.getUTCDay()+6)%7));
   return Array.from({length:7},(_,i)=>{const day=new Date(d);day.setUTCDate(day.getUTCDate()+i);return day.toISOString().slice(0,10)});
 }
 function bookingShiftDate(day,offset){const d=new Date(day+"T12:00:00Z");d.setUTCDate(d.getUTCDate()+offset);return d.toISOString().slice(0,10)}
 function bookingShiftMonth(month,offset){
   const d=new Date(month+"-01T12:00:00Z");d.setUTCMonth(d.getUTCMonth()+offset);return d.toISOString().slice(0,7);
 }
 function bookingAgendaMonths(today){
   const first=today.slice(0,7),last=bookingShiftDate(today,730).slice(0,7),months=[];
   for(let m=first;m<=last;m=bookingShiftMonth(m,1))months.push(m);
   return months;
 }
 function bookingUnavailableMessage(){const first=String(catalog.name||"").trim().split(/\s+/)[0];return (first?first+", ":"")+"a data ou o horário que você deseja não está disponível. Verifique outra data ou horário, ou faça uma solicitação especial para saber se a Raquel consegue atendê-la.";}
 function bookingSlotDisposition(result,catalog){
   if(result?.availability_closed)return "closed";
   if(!Array.isArray(result?.slots)||result.replacement||result.maintenance_deadline)return "invalid";
   if(result.slots.length)return "available";
   if(result.priority_limited)return "priority";
   return catalog.wait_open?"wait":"unavailable";
 }
 const Addons=window.PintartAddons;
 function addonControlSelection(form,selector,key){
   return Array.from(form.querySelectorAll(selector)).filter(el=>!el.disabled&&(el.type!=="checkbox"||el.checked)).map(el=>({id:el.dataset[key],qty:Number(el.value),...(el.dataset.billingMode?{billingMode:el.dataset.billingMode}:{})})).filter(x=>Number.isInteger(x.qty)&&x.qty>0);
 }
 function customerAddonSelection(form){return addonControlSelection(form,"[data-customer-addon]","customerAddon");}
 function bookingAddonsValid(form){const service=publicServices().find(s=>s.id===form.elements.service.value);try{Addons.validate(service?.addons||[],customerAddonSelection(form));return true}catch{return false}}
 function addonChoices(x,selected=0,min=0){return Addons.choices(x).filter(o=>o.qty>=min).map(o=>'<option value="'+o.qty+'"'+(o.qty===selected?' selected':'')+'>'+e(o.label)+'</option>').join("");}
 function addonPhotoButton(x){return servicePhotos(x).length?'<button type="button" class="addon-example-button" data-addon-example="'+e(x.id)+'" aria-label="Ver exemplos de '+e(x.name)+'"><svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" aria-hidden="true"><rect x="3" y="3" width="18" height="18" rx="3"/><circle cx="8" cy="8" r="1.6"/><path d="m4 17 5-5 4 4 4-5 4 5"/></svg> Ver exemplos</button>':''}
 function openAddonPhotos(x){const photos=servicePhotos(x);if(!photos.length)return;document.querySelector("#addon-photo-dialog")?.remove();const d=document.createElement("dialog");d.id="addon-photo-dialog";d.className="addon-photo-dialog";d.setAttribute("aria-labelledby","addon-photo-title");d.innerHTML='<div class="addon-photo-header"><h2 id="addon-photo-title">'+e(x.name)+'</h2><button type="button" class="btn" aria-label="Fechar exemplos">×</button></div><div class="addon-photo-list">'+photos.map(p=>'<figure>'+publicImage(p.image,p.title||x.name,"addon-example-photo")+'<figcaption>'+e(p.caption||p.title||x.name)+'</figcaption></figure>').join("")+'</div>';document.body.append(d);d.querySelector("button").onclick=()=>d.close();d.addEventListener("close",()=>d.remove(),{once:true});d.showModal()}
 function addonPriceLabel(x){return e(money(x.price))+e(Addons.billLabel(x))+' · '+e(x.duration)+' min'}
 function addonInput(x,attr,selected=0,min=0,disabled=false){const mode=Addons.mode(x),data=' data-'+attr+'="'+e(x.id)+'" data-billing-mode="'+e(mode)+'"'+(attr==='customer-addon'?' id="qty-'+e(x.id)+'"':'')+(disabled?' disabled':'');return mode==="block"?'<label class="addon-block-toggle"><input type="checkbox" value="1"'+data+(selected?' checked':'')+' aria-label="Incluir '+e(x.name)+'"> Incluir</label>':'<select aria-label="Quantidade de '+e(x.name)+'"'+data+'>'+addonChoices(x,selected,min)+'</select>'}
 function addonCounterMarkup(options){return options.some(Addons.shared)?'<div class="addon-counter" role="status" aria-live="polite">Unhas escolhidas: <strong data-nail-count>0</strong> de 10</div><div class="addon-conflict" data-addon-conflict hidden role="alert"></div>':''}
 function updateAddonCounter(form,options,rows){const count=Addons.count(options,rows),counter=form.querySelector("[data-nail-count]"),conflict=form.querySelector("[data-addon-conflict]");if(counter)counter.textContent=String(count);if(!conflict)return;const newlyConflicted=conflict.hidden&&count>10;conflict.hidden=count<=10;conflict.innerHTML=count>10?'<strong>'+e(Addons.conflictMessage)+'</strong><p>Retire um serviço ou reduza sua quantidade para continuar.</p><div class="actions">'+rows.filter(r=>{const a=options.find(x=>x.id===r.id);return a&&Addons.shared(a)&&form.querySelector('[data-customer-addon="'+CSS.escape(r.id)+'"]:not([type="hidden"])')}).map(r=>'<button type="button" class="btn smallbtn" data-remove-shared-addon="'+e(r.id)+'">Retirar '+e(options.find(x=>x.id===r.id).name)+'</button>').join("")+'</div>':'';conflict.querySelectorAll("[data-remove-shared-addon]").forEach(b=>b.onclick=()=>{const field=Array.from(form.querySelectorAll("[data-customer-addon]")).find(el=>el.dataset.customerAddon===b.dataset.removeSharedAddon);if(field&&field.type!=="hidden"){if(field.type==="checkbox")field.checked=false;else field.value=field.options[0].value;field.dispatchEvent(new Event("change",{bubbles:true}))}});if(newlyConflicted)conflict.scrollIntoView({block:"nearest",inline:"nearest"});}
 
 const normalizedServiceText=value=>String(value||"").normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase();
 const isMaintenanceService=service=>/\bmanutenc(?:ao|oes)\b/.test(normalizedServiceText([service.name,service.category,service.subcategory].join(" ")));
 const isRepairAddon=addon=>addon.application_kind==="repair"||(addon.application_kind!=="decoration"&&/\b(?:reposicao|reposicoes|reparo|reparos|quebrad[ao]s?|cantos?|cantinhos?|descolad[ao]s?|roid[ao]s?)\b/.test(normalizedServiceText(addon.name)));
 function bookingRepairUnconfigured(form){
   return form.querySelector('[name="repair_needed"]:checked')?.value==="yes";
 }
 function syncRepairFallback(form){
   const note=form.querySelector("#repair-unconfigured-note");
   if(note)note.hidden=!bookingRepairUnconfigured(form);
   const rows=form.querySelector("#inspiration-repair-quantities");
   if(rows){const yes=form.querySelector('[name="inspiration_repair_needed"]:checked')?.value==="yes";rows.hidden=!yes;rows.querySelectorAll("[data-customer-addon]").forEach(el=>el.disabled=!yes);}
 
 }
 function renderBookingAddons(){
   const f=root.querySelector("#customer-booking"),target=root.querySelector("#booking-addons");if(!f||!target)return;
   const service=publicServices().find(s=>s.id===f.elements.service.value);
   if(!service){target.innerHTML="";return;}
   const locked=selectedEditorial?.locked===true&&selectedEditorial.serviceId===service.id;
   const allOptions=Array.isArray(service.addons)?service.addons:[];
   const options=locked?allOptions.filter(x=>isRepairAddon(x)||(selectedEditorial.addons||[]).some(a=>a.id===x.id)):allOptions;
   const repairOptions=options.filter(isRepairAddon),decorationOptions=options.filter(x=>!isRepairAddon(x));
   const repairPrompt=locked||isMaintenanceService(service)||repairOptions.length>0;
   const preset=new Map((selectedEditorial?.serviceId===service.id?selectedEditorial.addons||[]:[]).map(a=>[a.id,a.qty]));
   const contact=String(catalog.content?.phone||"").replace(/\D/g,"");
   const contactLink=/^55\d{10,11}$/.test(contact)?'<a class="btn smallbtn" href="https://wa.me/'+e(contact)+'" target="_blank" rel="noopener noreferrer">Falar com o estúdio</a>':'<button type="button" class="btn smallbtn" id="repair-contact">Ver contato do estúdio</button>';
   const fallback='<fieldset class="repair-choice"><legend>Precisa de reposição?</legend><label><input type="radio" name="repair_needed" value="no" checked>Não, nenhuma</label><label><input type="radio" name="repair_needed" value="yes">Sim, preciso</label></fieldset><div id="repair-unconfigured-note" class="callout repair-contact-note" hidden><p>Nenhuma reposição ou reparo está vinculado a este serviço. Se precisar de um reparo, fale com o estúdio antes de reservar.</p>'+contactLink+'</div>';
   const rowMarkup=x=>'<div class="booking-addon-row"><div class="booking-addon-info"><strong>'+e(x.name)+'</strong>'+addonPhotoButton(x)+'<small class="muted">'+addonPriceLabel(x)+'</small>'+(preset.has(x.id)?'<small class="inspiration-included">Incluído nesta inspiração</small>':'')+'</div>'+(locked&&!isRepairAddon(x)?'<input type="hidden" data-customer-addon="'+e(x.id)+'" data-billing-mode="'+e(Addons.mode(x))+'" value="'+e(preset.get(x.id)||0)+'"><span>Incluído</span>':addonInput(x,"customer-addon",preset.get(x.id)||0,preset.get(x.id)||0))+'</div>';
   const decorationMarkup=decorationOptions.length?'<div class="booking-decoration"><h3>'+e(locked?'Decoração da inspiração':'Adicionais de decoração')+'</h3><p class="small muted">'+e(locked?'A decoração escolhida pela profissional já está incluída.':'Escolha apenas os adicionais desejados.')+'</p>'+decorationOptions.map(rowMarkup).join("")+'</div>':'';
   const hasPresetRepair=repairOptions.some(x=>Number(preset.get(x.id))>0);
   const repairRows='<p class="small muted">Selecione quantas unhas precisam de reposição ou quantos cantinhos precisam de reparo.</p>'+repairOptions.map(rowMarkup).join("");
   const repairMarkup=repairOptions.length?'<div class="booking-repairs"><h3>Reposição e reparos (opcional)</h3>'+(locked?'<fieldset class="repair-choice"><legend>Precisa repor alguma unha ou reparar algum canto?</legend><label><input type="radio" name="inspiration_repair_needed" value="no" '+(!hasPresetRepair?'checked':'')+'>Não</label><label><input type="radio" name="inspiration_repair_needed" value="yes" '+(hasPresetRepair?'checked':'')+'>Sim</label></fieldset><div id="inspiration-repair-quantities" '+(!hasPresetRepair?'hidden':'')+'>'+repairRows+'</div>':'<p class="small muted">Selecione a quantidade das unhas quebradas ou dos cantinhos que precisam de reparo. Se não precisar, deixe em zero.</p>'+repairOptions.map(rowMarkup).join(""))+'</div>':repairPrompt?fallback:'';
   target.innerHTML=(options.length||repairPrompt?'<div class="booking-addons-card">'+(options.length?'<h3>Adicionais do atendimento</h3><p class="small addon-instructions">Cada número é uma unha. Alguns serviços são escolhidos em pares, uma de cada mão.</p>'+addonCounterMarkup(options):'')+decorationMarkup+repairMarkup+(options.length?'<div class="booking-addon-total" id="booking-addon-total" aria-live="polite"></div>':'')+'</div>':'')+(service.reminder?'<div class="booking-reminder"><p>'+e(service.reminder)+'</p><label class="customer-consent"><input type="checkbox" name="reminder_ack" value="true" required><span>Conferi as informações antes de continuar.</span></label></div>':'');
   target.querySelectorAll("[data-addon-example]").forEach(b=>b.onclick=()=>{const x=options.find(a=>a.id===b.dataset.addonExample);if(x)openAddonPhotos(x)});
   const contactButton=target.querySelector("#repair-contact");
   if(contactButton)contactButton.onclick=()=>root.querySelector('[data-customer-tab="about"]')?.click();
   syncRepairFallback(f);updateBookingAddonTotal();
 }
 function updateBookingAddonTotal(){
   const f=root.querySelector("#customer-booking"),target=root.querySelector("#booking-addon-total");if(!f||!target)return;
   const service=publicServices().find(s=>s.id===f.elements.service.value);if(!service)return;
   const rows=customerAddonSelection(f),extra=rows.reduce((sum,row)=>sum+Number((service.addons||[]).find(x=>x.id===row.id)?.price||0)*row.qty,0);
   const minutes=rows.reduce((sum,row)=>sum+Number((service.addons||[]).find(x=>x.id===row.id)?.duration||0)*row.qty,0);
   updateAddonCounter(f,service.addons||[],rows);
   target.innerHTML='<strong>Estimativa: '+e(money(Number(service.price)+extra))+'</strong><small>Tempo previsto: '+e(Number(service.duration)+minutes)+' min · o valor e o tempo finais serão confirmados na data escolhida.</small>';
 }
 function renderServiceExamples(){
  const f=root.querySelector("#customer-booking"),target=root.querySelector("#service-examples");if(!f||!target)return;
  const service=(catalog.services||[]).find(s=>s.id===f.elements.service.value);
  const photos=servicePhotos(service);
  const chosen=selectedEditorial||photos.find(x=>x.id===selectedInspiration);
  const chosenMarkup=chosen?'<div class="actions chosen-reference"><span>Inspiração escolhida: <strong>'+e(chosen.title)+'</strong></span><button type="button" class="btn smallbtn" id="clear-example">Remover</button></div>':'';
  if(!service){
    target.innerHTML=chosenMarkup+(chosen?'<p class="small muted">Selecione o procedimento para continuar com esta inspiração.</p>':'');
    const clear=target.querySelector("#clear-example");if(clear)clear.onclick=()=>{clearBookingReference();f.dispatchEvent(new Event("change",{bubbles:true}));renderServiceExamples();renderBookingAddons()};return;
  }
  target.innerHTML=(service.description?'<p class="editorial-copy">'+e(service.description)+'</p>':'')+'<p><strong>'+e(money(service.price))+'</strong> · '+e(service.duration)+' min <small class="muted">(valor vigente, consulte a data)</small></p>'+(photos.length?'<details class="booking-examples"><summary>Ver exemplo</summary><p class="small muted">Fotos ilustrativas deste procedimento. Não é necessário selecionar nenhuma.</p><div class="booking-examples-grid">'+photos.map(x=>'<figure class="booking-example" data-example-id="'+e(x.id)+'">'+publicImage(x.image,x.title,"editorial-image")+'<figcaption>'+e(x.title)+'</figcaption></figure>').join('')+'</div></details>':'')+chosenMarkup;
  const clear=target.querySelector("#clear-example");if(clear)clear.onclick=()=>{clearBookingReference();f.dispatchEvent(new Event("change",{bubbles:true}));renderServiceExamples();renderBookingAddons()};
 }
 async function loadPrivateForms(scope="all"){
   if(!api.hasSession()||!window.PintartForms)return;
   await PintartForms.openCustomer((action,args)=>api.forms(action,args),async()=>{await refreshFormsBadge();const wasRequired=catalog.booking_form_required||catalog.anamnesis_required;try{await refreshLiveCatalog();if(wasRequired&&!catalog.booking_form_required)await showPage();}catch{/* The existing live refresh retries catalogue availability. */}},scope);
 }
 async function refreshFormsBadge(){
   const button=root.querySelector('[data-customer-tab="forms"]');if(!button||!api.hasSession()||typeof api.forms!=="function")return;
   try{const result=await api.forms("status"),pending=Number(result.pending)||0;if(!button.isConnected)return;formsPendingCount=pending;customerMenuBadge("forms",pending?pending+" "+(pending===1?"ficha pendente":"fichas pendentes"):result.anamnesis_required===true?"Aguardando publicação":"");customerNoticeBadge({unread:relationshipUnreadCount});}catch{}
 }
 async function showPage(){
   // As rotas sem painel de notificações também devem desvincular uma conta anterior.
   if(receiptKey||catalog.content?.requirements?.length||studentMode)await window.PintartPush?.reconcile();
   if(receiptKey)return sharedReceiptPage();
   if(catalog.content?.requirements?.length)return showRequirements(catalog.content.requirements);
   if(studentMode)return showStudentWorkspace();
   quote=null;clearBookingReference();serviceSaved=null;hiddenServiceCatalogueCategories=null;appointmentScope="upcoming";appointmentMonth="";const content=catalog.content||{};
   root.innerHTML='<div class="portal customer-portal"><header class="portalheader customer-brand-header"><span class="customer-header-label">Área da cliente</span><div class="portal-brand">'+'<span class="customer-horizontal-logo" role="img" aria-label="Pintart Esmalteria"></span>'+'</div><div class="customer-header-actions"><button type="button" class="btn customer-notification-bell" data-customer-notification-bell aria-haspopup="dialog" aria-controls="customer-notifications" aria-expanded="false" aria-label="Notificações" title="Notificações">'+overviewIcon("bell")+'<span data-bell-badge class="customer-bell-badge" hidden></span></button><button type="button" class="btn customer-logout-icon" id="customer-logout" title="Sair da conta" aria-label="Sair da conta"><svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M15 17l5-5-5-5m5 5H9m0-9H5a2 2 0 0 0-2 2v14a2 2 0 0 0 2 2h4"/></svg></button></div></header><section class="customer-hero">'+publicImage(content.cover,'Capa do estúdio','portal-cover')+'<div class="customer-hero-copy"><p class="portal-greeting">Olá, '+e(catalog.name)+'!</p><div class="customer-welcome-message"><h1>'+e(!content.title||String(content.title).trim().replace(/[.!]$/,"").toLowerCase()==='seu tempo, seu cuidado'?'Seu momento de ser cuidada':content.title)+'</h1><p>'+e(content.subtitle||'Escolha seu cuidado e acompanhe suas visitas ao estúdio.')+'</p></div></div>'+customerHeroActions()+'</section>'+'<div id="customer-message" role="status"></div>'+portalEditorial(content)+'<section class="card panel" id="customer-overview"><p>Carregando visão geral…</p></section><dialog id="customer-notifications" class="customer-notice-dialog" aria-labelledby="customer-notice-dialog-title"><div class="customer-notice-shell"><header class="customer-notice-dialog-head"><h2 id="customer-notice-dialog-title">Central de notificações</h2><button class="btn smallbtn" type="button" data-close-notices aria-label="Fechar notificações" autofocus>×</button></header><div class="customer-notice-body"><details class="customer-notice-preferences"><summary>Notificações no celular</summary><div class="customer-notice-settings"></div></details><div id="customer-notice-list" aria-live="polite"></div></div></div></dialog><section class="card panel" id="customer-profile" hidden></section><section class="card panel" id="customer-forms" hidden><h2>Minhas fichas e fotos</h2><button class="btn primary" id="customer-open-forms">Abrir minhas fichas</button></section><section class="card panel" id="customer-finance" hidden></section><section class="card panel" id="customer-services" hidden></section><section class="card panel" id="customer-inspirations" hidden></section><section class="card panel" id="customer-academy" hidden></section><div class="customer-grid" hidden><nav class="booking-paths" aria-label="Escolha como agendar"><button type="button" class="booking-path booking-path-normal" data-booking-jump="customer-booking-panel"><strong>Agendar um horário</strong><span>Consultar horários disponíveis na agenda</span></button><button type="button" class="booking-path booking-path-special" data-booking-jump="customer-special"><strong>Não encontrou a data ou o horário desejado?</strong><span>Pedido especial opcional · sujeito à confirmação</span></button></nav><section class="card panel booking-destination" id="customer-booking-panel" aria-labelledby="customer-booking-title" tabindex="-1"><h2 id="customer-booking-title" class="booking-section-title">Agendar um horário</h2><div id="anamnesis-booking-note" class="callout"'+((catalog.booking_form_required||catalog.anamnesis_required)?'':' hidden')+'><p>Para agendar, finalize as fichas obrigatórias solicitadas pela Raquel.</p><button type="button" id="customer-booking-form-link" class="btn primary">Preencher ficha</button></div>'+(catalog.priority_enabled?'<p class="muted small">'+(catalog.recurring?'Você tem acesso preferencial aos novos horários.':'As vagas são abertas quando a meta de recorrentes é atingida ou até '+e(catalog.release_days)+' dias antes da data.')+'</p>':'')+''+((catalog.open||catalog.studio_open)&&publicServices().length?'<p id="booking-access-note" class="callout"'+(catalog.self_booking_allowed===false?'':' hidden')+'>Agendamento online indisponível no momento. Fale com a Raquel para marcar seu horário.</p><form id="customer-booking"'+(catalog.self_booking_allowed===false?' hidden':'')+'>'+bookingCategoryFields()+'<div id="service-examples"></div><div id="booking-addons"></div><div class="field"><label for="date">Consultar uma data específica</label><input type="date" name="date" id="date" min="'+e(catalog.today)+'" max="'+e(bookingShiftDate(catalog.today,730))+'" required></div><button class="btn primary" type="submit">Ver horários disponíveis</button><p id="booking-status" class="booking-status" role="status" aria-live="polite"></p>'+(catalog.wait_open?'<fieldset id="wait-alternative" hidden disabled class="booking-wait-panel"><h3>Lista de espera</h3><p class="small muted">Sem vaga? Receba um aviso por ordem de chegada quando surgir um horário compatível.</p><div class="field" style="margin-top:18px"><label for="wait-period">Período da lista de espera</label><select id="wait-period" name="period"><option value="any">Qualquer horário</option><option value="morning">Manhã</option><option value="afternoon">Tarde</option><option value="exact">Horários específicos</option></select></div><div class="field" id="wait-exact" hidden><label for="wait-time">Horários desejados nesta data</label><div id="wait-time-list"><input type="time" id="wait-time" name="desired_time" step="60" aria-label="Primeiro horário desejado"></div><button class="btn smallbtn" type="button" id="wait-add-time">+ Adicionar horário</button><p class="small muted">Informe até 12 horários dentro do expediente. As preferências valem para todas as datas selecionadas.</p></div><div class="field"><label>Outras datas disponíveis (opcional)</label><div id="wait-date-list"></div><button class="btn smallbtn" type="button" id="wait-add-date">+ Adicionar data</button><small class="muted">Até 5 datas adicionais. Você poderá receber uma oferta para outra data também.</small></div><div class="field"><label for="wait-note">Observações sobre sua disponibilidade</label><textarea id="wait-note" name="wait_note" maxlength="500" rows="3" placeholder="Ex.: também consigo na terça depois das 14h"></textarea></div><button class="btn smallbtn" type="button" id="wait-join">Entrar na lista de espera</button><p class="small muted">Quando surgir uma vaga compatível, acompanhe o aviso e confirme em Minha lista de espera.</p></fieldset>':'')+'</form><div id="customer-agenda-home"></div><div id="customer-slots"></div><section id="customer-week" class="customer-week" aria-labelledby="customer-week-title"><h3 id="customer-week-title">Agenda semanal</h3><p class="small muted">Selecione o serviço e os adicionais para consultar as vagas por dia. Aqui aparecem apenas horários compatíveis com o serviço escolhido.</p><div class="customer-week-nav"><button type="button" class="btn smallbtn" data-week-step="-7" aria-label="Semana anterior">←</button><strong id="customer-week-range"></strong><button type="button" class="btn smallbtn" data-week-step="7" aria-label="Próxima semana">→</button><button type="button" class="btn smallbtn" id="customer-week-today">Hoje</button><button type="button" class="btn smallbtn" id="customer-week-refresh">Atualizar</button></div><p id="customer-week-status" class="small muted" role="status"></p><div id="customer-week-days" class="customer-week-days"></div></section><p class="small muted" style="margin-top:14px">O horário é confirmado na hora, exceto quando houver regra especial de aprovação ou sinal obrigatório.</p>':'<div id="booking-unavailable-note" class="callout"'+((catalog.booking_form_required||catalog.anamnesis_required)?' hidden':'')+'>'+(catalog.self_booking_allowed===false?'Agendamento online indisponível no momento. Fale com a Raquel para marcar seu horário.':catalog.open?'O catálogo ainda não possui serviços ativos.':'A agenda online está fechada no momento.')+'</div>')+'<div id="customer-agenda-closed-home"></div><section id="customer-agenda-day" class="customer-agenda-day" aria-labelledby="customer-agenda-title"><div class="customer-agenda-head"><h3 id="customer-agenda-title">Agenda da Raquel</h3><button type="button" class="btn smallbtn" id="agenda-day-refresh">Atualizar</button></div><p class="small muted">Consulte os atendimentos do dia e escolha um horário que acomode todo o seu procedimento. Nenhum dado de outras clientes é exibido.</p><div class="customer-agenda-month"><button type="button" class="btn smallbtn" data-agenda-month-step="-1" aria-label="Mês anterior">←</button><select id="agenda-month" aria-label="Escolher mês da agenda"></select><button type="button" class="btn smallbtn" data-agenda-month-step="1" aria-label="Próximo mês">→</button></div><div class="customer-agenda-navigation"><button type="button" class="btn smallbtn" data-agenda-step="-7" aria-label="Semana anterior da agenda">←</button><div id="agenda-date-strip" class="agenda-date-strip"></div><button type="button" class="btn smallbtn" data-agenda-step="7" aria-label="Próxima semana da agenda">→</button></div><div class="customer-agenda-head"><strong id="agenda-selected-date"></strong><button type="button" class="btn smallbtn" id="agenda-day-today">Hoje</button></div><button type="button" class="btn primary agenda-book-top" id="agenda-day-book">Ver horários para meu serviço</button><p id="agenda-day-status" class="small muted" role="status"></p><div id="agenda-day-timeline" class="agenda-day-timeline"></div><p class="small muted">A agenda apresenta a previsão e os registros da Raquel. Um início ainda não registrado não significa necessariamente atraso.</p><div class="booking-unavailable-actions"><button type="button" class="btn" id="agenda-day-special">Não encontrei o horário desejado</button></div></section></section><section class="card panel booking-destination booking-special-panel" id="customer-special" aria-labelledby="customer-special-title" tabindex="-1" hidden><button class="btn smallbtn" type="button" data-booking-jump="customer-booking-panel">← Voltar aos horários disponíveis</button><h2 id="customer-special-title" class="booking-section-title">Solicitação de horário especial</h2><p class="booking-special-explanation">'+e(bookingUnavailableMessage())+' O pedido é opcional e não reserva um horário automaticamente.</p><form id="special-booking"><fieldset id="special-fields" disabled><div class="field"><label>Data desejada<input type="date" name="date" min="'+e(catalog.today)+'" required></label></div><div class="field"><label>Horário desejado<input type="time" name="time" required></label></div><div class="field"><label>Serviço e motivo do pedido<textarea name="message" rows="3" minlength="3" maxlength="500" required placeholder="Ex.: manutenção, domingo às 10h"></textarea></label></div><button type="submit" class="btn primary">Enviar solicitação especial</button></fieldset></form><div id="special-history"></div></section></div><section class="card panel" id="customer-history" hidden><p class="muted">Carregando seus registros…</p></section><section class="card panel" id="customer-rules" hidden><h2>Regras do estúdio</h2>'+(String(content.rules||"").trim()?'<p class="rules-ack-status">Você já confirmou a ciência da versão atual das regras.</p>':'')+rulesMarkup(content.rules)+'</section>'+studioContent(content)+productContent(content)+'</div>';
   bindEditorialTabs(()=>refreshSpecial());
   root.querySelector("#customer-open-forms").onclick=()=>loadPrivateForms().catch(err=>msg(err.message));root.querySelector("#customer-booking-form-link").onclick=()=>loadPrivateForms(catalog.anamnesis_required?"anamnesis":"all").catch(err=>msg(err.message));applyCustomerBookingAccess(catalog,root);void refreshFormsBadge();
   window.PintartPush?.mount(root.querySelector("#customer-push-settings"));
   startLiveDisplayOrder(root.querySelector(".customer-portal"));
   const normalPanel=root.querySelector("#customer-booking-panel"),specialPanel=root.querySelector("#customer-special");
   const openBookingPath=(special,desiredDate="")=>{
     if(busy)return;
     if(catalog.booking_form_required)special=false;
     normalPanel.hidden=special;specialPanel.hidden=!special;
     specialPanel.querySelector("#special-fields").disabled=!special;
     if(special&&desiredDate)specialPanel.querySelector('input[name="date"]').value=desiredDate;
     const panel=special?specialPanel:normalPanel;panel.focus({preventScroll:true});panel.scrollIntoView({block:"start"});
   };
   root.querySelectorAll("[data-booking-jump]").forEach(button=>button.onclick=()=>openBookingPath(button.dataset.bookingJump==="customer-special",button.dataset.bookingJump==="customer-special"?root.querySelector("#date")?.value:""));
   const specialForm=root.querySelector("#special-booking"),specialHistory=root.querySelector("#special-history");
   async function refreshSpecial(){
     if(!specialHistory?.isConnected)return;
     try{const rows=await api.workspace("special_list");if(!specialHistory.isConnected)return;specialHistory.innerHTML=customerTopic('special-history','Meus pedidos especiais',rows.length?rows.map(r=>'<article class="customer-record"><div><strong>'+e(date(r.desired_date))+' · '+e(String(r.desired_time).slice(0,5))+'</strong><p>'+e(r.message)+'</p><span class="status">'+e(r.status)+'</span>'+(r.reply?'<p><strong>Resposta de Raquel:</strong> '+e(r.reply)+'</p>':'<p class="muted">Aguardando resposta.</p>')+(r.offer?'<p><strong>Proposta: '+e(money(r.offer.total))+'</strong> · base '+e(money(r.offer.base_amount))+' + '+e(r.offer.kind==='percent'?r.offer.surcharge+'%':money(r.offer.surcharge))+'</p><p>O horário ainda não está reservado.</p>'+(r.customer_decision?'<p>Resposta: '+e(r.customer_decision)+'</p>':'<div class="actions"><button class="btn primary" data-special-id="'+e(r.id)+'" data-special-decision="Aceita">Aceitar condição</button><button class="btn" data-special-id="'+e(r.id)+'" data-special-decision="Recusada">Recusar</button></div>'):'')+'</div></article>').join(""):'<p class="muted">Nenhum pedido especial.</p>',{level:3});specialHistory.querySelectorAll('[data-special-decision]').forEach(b=>b.onclick=async()=>{if(busy)return;busy=true;try{await api.workspace('special_decision',{id:b.dataset.specialId,decision:b.dataset.specialDecision});await refreshSpecial();msg('Resposta registrada. Aguarde a confirmação do horário pelo estúdio.')}catch(err){msg(err.message)}finally{busy=false;}});}catch(err){specialHistory.textContent=err.message}
   }
   if(specialForm){specialForm.onsubmit=ev=>{ev.preventDefault();if(specialPanel.hidden||!specialForm.checkValidity())return;const v=Object.fromEntries(new FormData(specialForm));lock(specialForm,async()=>{await api.workspace("special_submit",v);specialForm.reset();await refreshSpecial();msg("Pedido enviado. Aguarde a resposta de Raquel; o horário ainda não está reservado.")})};refreshSpecial();}
   const bookingForm=root.querySelector("#customer-booking");
   if(bookingForm&&Array.isArray(catalog.open_months)){const hint=document.createElement("p");hint.className="muted small";const months=catalog.open_months.filter(m=>m>=catalog.today.slice(0,7));hint.textContent=months.length?"Meses liberados: "+months.map(m=>new Date(m+"-15T12:00:00").toLocaleDateString("pt-BR",{month:"long",year:"numeric"})).join(", "):"Nenhum mês liberado para novas reservas.";bookingForm.prepend(hint);}

   const academyTab=root.querySelector('[data-customer-tab="academy"]');
   api.academy("list").then(rows=>{if(academyTab?.isConnected&&api.hasSession())academyTab.hidden=!(Array.isArray(rows)&&rows.length>0)}).catch(()=>{});
   bindStudioPixCopy();
   const logout=root.querySelector("#customer-logout");
   logout.onclick=async()=>{if(busy)return;busy=true;try{await logoutCustomer();loginPage()}finally{busy=false}};
   const agendaPanel=root.querySelector("#customer-agenda-day");
   const agendaStrip=agendaPanel.querySelector("#agenda-date-strip"),agendaTimeline=agendaPanel.querySelector("#agenda-day-timeline"),agendaStatus=agendaPanel.querySelector("#agenda-day-status");
   let agendaDate=catalog.today,agendaEpoch=0,agendaPending=false,agendaData=null,agendaOptions=null;
   const agendaHome=root.querySelector("#customer-agenda-home")||root.querySelector("#customer-agenda-closed-home");
   agendaHome.after(agendaPanel);
   const agendaBookButton=agendaPanel.querySelector("#agenda-day-book"),agendaMonth=agendaPanel.querySelector("#agenda-month");
   function parkAgenda(){
     agendaOptions=null;agendaHome.after(agendaPanel);agendaBookButton.hidden=false;
     if(agendaData?.date===agendaDate)renderAgendaDay(agendaData);else {agendaTimeline.dataset.markup="";agendaTimeline.innerHTML="";}
   }
   function radioOptions(times,checked,duration){
     return '<div class="slot-options agenda-slot-options">'+times.map(t=>'<label><input type="radio" name="time" value="'+e(t)+'"'+(t===checked?' checked':'')+' required><span><strong>'+e(t)+'</strong><small>até '+e(asTime(minute(t)+duration))+'</small></span></label>').join("")+'</div>';
   }
   function mountAgenda(target,q,args,checked=""){
     agendaOptions={date:args.date,times:[...new Set(q.slots.filter(t=>minute(t)>=0&&minute(t)<1440))],duration:Number(q.duration),checked};
     target.append(agendaPanel);agendaBookButton.hidden=true;
     if(agendaData?.date===agendaDate)renderAgendaDay(agendaData);else renderAgendaFallback();
   }
   function renderAgendaFallback(){
     const selected=agendaTimeline.querySelector('input[name="time"]:checked')?.value||agendaOptions?.checked||"";
     agendaTimeline.dataset.markup="";agendaTimeline.innerHTML=agendaOptions?.date===agendaDate?'<p class="small muted">Enquanto a visão completa da agenda é atualizada, você pode consultar os horários retornados pelo seu serviço.</p>'+radioOptions(agendaOptions.times,selected,agendaOptions.duration):"";
   }
   const agendaVisible=()=>agendaPanel.isConnected&&!normalPanel.hidden&&!root.querySelector(".customer-grid")?.hidden&&!document.hidden&&api.hasSession();
   const minute=t=>{const m=/^([01]\d|2[0-3]):([0-5]\d)$/.exec(String(t||""));return t==="24:00"?1440:m?Number(m[1])*60+Number(m[2]):-1;};
   const asTime=m=>String(Math.floor(m/60)).padStart(2,"0")+":"+String(m%60).padStart(2,"0");
   const agendaLabels={scheduled:"Agendado",reserved:"Reservado",in_progress:"Em atendimento",finished:"Finalizado",overrun:"Em atendimento · previsão ultrapassada",start_unrecorded:"Início ainda não registrado",blocked:"Indisponível",free:"Intervalo livre na agenda",past:"Horário passado",closed:"Fora do expediente"};
   function renderAgendaDates(){
     const days=bookingWeekDates(agendaDate);if(!days.length)return;
     const maxDay=bookingShiftDate(catalog.today,730),months=bookingAgendaMonths(catalog.today),month=agendaDate.slice(0,7);
     if(agendaMonth.dataset.months!==months.join(",")){
       agendaMonth.innerHTML=months.map(m=>{
         const title=new Date(m+"-01T12:00:00Z").toLocaleDateString("pt-BR",{month:"long",year:"numeric",timeZone:"UTC"});
         return '<option value="'+e(m)+'">'+e(title.charAt(0).toUpperCase()+title.slice(1))+'</option>';
       }).join("");
       agendaMonth.dataset.months=months.join(",");
     }
     agendaMonth.value=month;
     agendaPanel.querySelector('[data-agenda-month-step="-1"]').disabled=month===months[0];
     agendaPanel.querySelector('[data-agenda-month-step="1"]').disabled=month===months.at(-1);
     agendaStrip.innerHTML=days.map(d=>'<button type="button" class="agenda-date-btn'+(d===agendaDate?' selected':'')+'" data-agenda-date="'+e(d)+'" aria-pressed="'+(d===agendaDate)+'"'+(d<catalog.today||d>maxDay?' disabled':'')+'><span>'+e(new Date(d+"T12:00:00Z").toLocaleDateString("pt-BR",{weekday:"short",timeZone:"UTC"}))+'</span><strong>'+e(d.slice(8,10))+'/'+e(d.slice(5,7))+'</strong></button>').join("");
     agendaPanel.querySelector('[data-agenda-step="-7"]').disabled=days[0]<=bookingWeekDates(catalog.today)[0];
     agendaPanel.querySelector('[data-agenda-step="7"]').disabled=days[6]>=maxDay;
     agendaPanel.querySelector("#agenda-selected-date").textContent=new Date(agendaDate+"T12:00:00Z").toLocaleDateString("pt-BR",{weekday:"long",day:"numeric",month:"long",year:"numeric",timeZone:"UTC"});
   }
   function renderAgendaDay(data){
     if(!data||data.date!==agendaDate||!Array.isArray(data.periods)||!Array.isArray(data.blocks))throw Error("Não foi possível consultar a agenda.");
     const periods=data.periods.map(x=>[minute(x.start),minute(x.end)]).filter(([a,b])=>a>=0&&a<b);
     agendaData=data;
     const blocks=data.blocks.map(x=>({start:minute(x.start),end:minute(x.end),label:String(x.procedure||"Procedimento"),state:Object.hasOwn(agendaLabels,x.state)?x.state:"scheduled"})).filter(x=>x.start>=0&&x.end>x.start);
     // Occupied blocks may overlap (administrative encaixes); merge their coverage only for free gaps.
     let gaps=[];
     if(data.released===true){
       for(const [start,end] of periods){
         let cursor=start;for(const b of blocks.slice().sort((a,b)=>a.start-b.start)){
           if(b.end<=cursor||b.start>=end)continue;
           if(b.start>cursor)gaps.push({start:cursor,end:Math.min(b.start,end)});
           cursor=Math.max(cursor,Math.min(end,b.end));if(cursor>=end)break;
         }
         if(cursor<end)gaps.push({start:cursor,end});
       }
     }
     const now=agendaDate===catalog.today?minute(data.now):-1;
     const free=gaps.flatMap(g=>g.end<=now?[{...g,state:"past"}]:g.start<now?[{...g,end:now,state:"past"},{...g,start:now,state:"free"}]:[{...g,state:"free"}]);
     const rows=[...blocks,...free].sort((a,b)=>a.start-b.start||a.end-b.end);
     const active=agendaOptions?.date===agendaDate?agendaOptions:null;
     const checked=agendaTimeline.querySelector('input[name="time"]:checked')?.value||active?.checked||"";
     if(active)active.checked="";
     const matched=new Set();
     const markup=rows.map(r=>{
       const eligible=r.state==="free"&&active?active.times.filter(t=>minute(t)>=r.start&&minute(t)+active.duration<=r.end):[];
       eligible.forEach(t=>matched.add(t));
       const detail=r.state==="free"?(active?(eligible.length?'<small>Horários compatíveis · '+e(active.duration)+' min</small>'+radioOptions(eligible,checked,active.duration):'<small>Seu procedimento de '+e(active.duration)+' min não tem início disponível neste intervalo.</small>'):'<small>Selecione seu serviço para consultar horários compatíveis.</small>'):'';
       return '<article class="agenda-time-row agenda-state-'+e(r.state)+'"><div class="agenda-time"><strong>'+e(asTime(r.start))+'</strong><span>'+e(asTime(r.end))+'</span></div><div class="agenda-time-block" style="--agenda-duration:'+Math.min(180,r.end-r.start)+'"><strong>'+e(r.label||agendaLabels[r.state])+'</strong>'+(r.label?'<span>'+e(agendaLabels[r.state])+'</span>':'')+detail+'</div></article>';
     }).join("");
     const notices=active&&active.times.some(t=>!matched.has(t))?'<p class="callout small">A agenda e os horários consultados mudaram. Atualize a consulta para conferir as vagas novamente.</p>':'';
     const nextMarkup=(rows.length?markup:'<div class="callout">'+e(data.released!==true?"Este mês ainda não foi liberado para agendamentos.":!periods.length?"Sem expediente previsto nesta data.":"Nenhum horário previsto nesta data.")+'</div>')+notices;
     // Do not replace focused controls unless the actual timetable changes.
     const signature=nextMarkup.replaceAll(" checked","");
     if(agendaTimeline.dataset.markup!==signature){agendaTimeline.innerHTML=nextMarkup;agendaTimeline.dataset.markup=signature;}
     else if(checked){const chosen=Array.from(agendaTimeline.querySelectorAll('input[name="time"]')).find(x=>x.value===checked);if(chosen)chosen.checked=true;}

     agendaStatus.textContent=data.released===true?"Agenda atualizada automaticamente a cada 15 segundos.":"Data ainda não liberada para reservas.";
   }
   async function refreshAgendaDay(force=false){
     if(!agendaVisible()||busy||agendaPending&&!force)return;
     const day=agendaDate,id=++agendaEpoch;agendaPending=true;
     agendaStatus.textContent="Consultando a agenda…";
     try{const data=await api.workspace("agenda_day",{date:day});if(id!==agendaEpoch||day!==agendaDate||!agendaVisible())return;renderAgendaDay(data);}
     catch{if(id===agendaEpoch&&agendaVisible()){agendaData=null;agendaTimeline.dataset.markup="";renderAgendaFallback();agendaStatus.textContent="Não foi possível atualizar a agenda agora. Tente novamente.";}}
     finally{if(id===agendaEpoch)agendaPending=false;}
   }
   function selectAgendaDay(day,syncBooking=false){
     if(!day||day<catalog.today||day>bookingShiftDate(catalog.today,730))return;
     if(day!==agendaDate){agendaDate=day;agendaData=null;agendaTimeline.dataset.markup="";agendaTimeline.innerHTML="";renderAgendaDates();agendaLast=0;}
     const form=root.querySelector("#customer-booking");
     if(syncBooking&&form&&!form.hidden&&form.elements.date.value!==day){
       form.elements.date.value=day;form.elements.date.dispatchEvent(new Event("change",{bubbles:true}));
     }
     void refreshAgendaDay(true);
   }
   function selectAgendaMonth(month){
     if(!bookingAgendaMonths(catalog.today).includes(month)){renderAgendaDates();return;}
     const first=month+"-01";
     selectAgendaDay(first<catalog.today?catalog.today:first,true);
   }
   renderAgendaDates();
   agendaMonth.addEventListener("change",()=>{if(busy){agendaMonth.value=agendaDate.slice(0,7);return;}selectAgendaMonth(agendaMonth.value);});
   agendaPanel.addEventListener("click",ev=>{
     const b=ev.target.closest("button");if(!b||busy)return;
     if(b.dataset.agendaDate)selectAgendaDay(b.dataset.agendaDate,true);
     else if(b.dataset.agendaMonthStep!==undefined)selectAgendaMonth(bookingShiftMonth(agendaDate.slice(0,7),Number(b.dataset.agendaMonthStep)));
     else if(b.dataset.agendaStep!==undefined){const target=bookingShiftDate(agendaDate,Number(b.dataset.agendaStep)),max=bookingShiftDate(catalog.today,730);selectAgendaDay(target<catalog.today?catalog.today:target>max?max:target,true);}
     else if(b.id==="agenda-day-today")selectAgendaDay(catalog.today,true);
     else if(b.id==="agenda-day-refresh"){
       void refreshAgendaDay(true);
       if(agendaOptions)root.querySelector("#customer-slots")?.dispatchEvent(new Event("pintart-refresh-booking-results"));
     }
     else if(b.id==="agenda-day-special")openBookingPath(true,agendaDate);
     else if(b.id==="agenda-day-book"){
       const form=root.querySelector("#customer-booking");if(!form||form.hidden){msg("Agendamento online indisponível no momento. Fale com a Raquel.");return;}
       form.elements.date.value=agendaDate;form.elements.date.dispatchEvent(new Event("change",{bubbles:true}));form.scrollIntoView({block:"start"});form.elements.service.disabled?form.elements.category.focus({preventScroll:true}):form.elements.service.focus({preventScroll:true});
     }
   });
   let agendaLast=0;
   const agendaTimer=setInterval(()=>{
     if(!agendaPanel.isConnected){clearInterval(agendaTimer);document.removeEventListener("visibilitychange",agendaFocus);return;}
     if(agendaVisible()&&!busy&&!agendaPending&&Date.now()-agendaLast>=15000){agendaLast=Date.now();void refreshAgendaDay();}
   },1000);
   const agendaFocus=()=>{if(agendaVisible()&&!busy){agendaLast=Date.now();void refreshAgendaDay(true);}};
   document.addEventListener("visibilitychange",agendaFocus);
   const f=root.querySelector("#customer-booking");
   if(f){
     const join=root.querySelector("#wait-join"),addDate=root.querySelector("#wait-add-date"),dateList=root.querySelector("#wait-date-list");
     if(addDate)addDate.onclick=()=>{if(dateList.querySelectorAll("input").length>=5)return msg("Até cinco datas adicionais.");const holder=document.createElement("div");holder.className="actions";const input=document.createElement("input");input.type="date";input.name="extra_date";input.min=catalog.today;input.setAttribute("aria-label","Data adicional da fila");const remove=document.createElement("button");remove.type="button";remove.className="btn smallbtn";remove.textContent="Remover";remove.onclick=()=>holder.remove();holder.append(input,remove);dateList.append(holder);input.focus()};
     const period=f.elements.period, exact=root.querySelector("#wait-exact");
     if(period)period.onchange=()=>{exact.hidden=period.value!=="exact"};
     const add=root.querySelector("#wait-add-time"),timeList=root.querySelector("#wait-time-list");
     if(add)add.onclick=()=>{if(timeList.querySelectorAll('input').length>=12)return msg("Você pode selecionar até 12 horários.");const holder=document.createElement("div");holder.className="actions";holder.style.marginTop="6px";const input=document.createElement("input");input.type="time";input.name="desired_time";input.step="60";input.setAttribute("aria-label","Horário adicional");const remove=document.createElement("button");remove.type="button";remove.className="btn smallbtn";remove.textContent="Remover";remove.onclick=()=>holder.remove();holder.append(input,remove);timeList.append(holder);input.focus();};
     if(join)join.onclick=()=>{if(root.querySelector("#wait-alternative")?.hidden||!quote||busy)return;if(!f.reportValidity()||bookingRepairUnconfigured(f)||!bookingAddonsValid(f))return;const data=new FormData(f),chosenAddons=customerAddonSelection(f),specific=data.get("period")==="exact",times=specific?[...new Set(data.getAll("desired_time").filter(Boolean))].sort():[];if(specific&&!times.length)return msg("Selecione pelo menos um horário desejado.");lock(f,async()=>{try{const args={service_id:data.get("service"),date:data.get("date"),addons:chosenAddons,reminder_ack:data.get("reminder_ack")==="true",...(selectedInspiration?{inspiration_id:selectedInspiration}:{})};const latest=await consultBookingSlots(args);if(bookingSlotDisposition(latest,catalog)!=="wait"){if(Array.isArray(latest?.slots)&&!latest.replacement&&!latest.maintenance_deadline)renderSlots(latest,args);else{resetQuote();bookingStatus("Consulte os horários novamente.");}return;}const res=await api.rpc("wait_join",{service_id:data.get("service"),date:data.get("date"),period:specific?"any":data.get("period"),desired_times:times,desired_dates:[...new Set([data.get("date"),...data.getAll("extra_date").filter(Boolean)])],note:String(data.get("wait_note")||""),inspiration_id:selectedInspiration,addons:chosenAddons,reminder_ack:data.get("reminder_ack")==="true"});await refreshCustomerHistory();const message=res.status==="Ofertada"?"Há uma oferta disponível na sua lista de espera.":"Você entrou na lista de espera. Quando houver atualização na data, consulte os avisos no sininho e agende antes que as vagas sejam preenchidas.";resetQuote();bookingStatus(message);msg(message)}catch(err){resetQuote();bookingStatus(err.message);if(!api.hasSession())msg(err.message)}})};
     let slotTimer=null;
     const waitPanel=root.querySelector("#wait-alternative"),slots=root.querySelector("#customer-slots"),status=root.querySelector("#booking-status");
     const bookingStatus=text=>{if(status)status.textContent=text;};
     const setWait=visible=>{if(waitPanel){waitPanel.hidden=!visible;waitPanel.disabled=!visible;}};
     const resetQuote=()=>{quote=null;parkAgenda();slots.innerHTML="";setWait(false);bookingStatus("");};
     slots.pintartClearBookingResults=()=>{parkAgenda();setWait(false);bookingStatus("");};
     const week=root.querySelector("#customer-week"),weekDays=week.querySelector("#customer-week-days"),weekStatus=week.querySelector("#customer-week-status");
     let weekAnchor=catalog.today,weekEpoch=0,weekKey="",weekTimer=null,weekChoice=null,weekBusy=false;
     const weekVisible=()=>f.isConnected&&!f.hidden&&!normalPanel.hidden&&!root.querySelector(".customer-grid")?.hidden&&!document.hidden&&api.hasSession();
     const weekArgs=()=>({service_id:f.elements.service.value,addons:customerAddonSelection(f),reminder_ack:f.elements.reminder_ack?.checked===true,...(selectedInspiration?{inspiration_id:selectedInspiration}:{})});
     const weekReady=()=>weekVisible()&&!!f.elements.service.value&&!bookingRepairUnconfigured(f)&&bookingAddonsValid(f)&&(!f.elements.reminder_ack||f.elements.reminder_ack.checked);
     const weekMessage=(day,message,offerSpecial=false)=>'<article class="customer-week-day"><h4>'+e(new Date(day+"T12:00:00Z").toLocaleDateString("pt-BR",{weekday:"long",day:"2-digit",month:"2-digit",timeZone:"UTC"}))+'</h4><p class="small muted">'+e(message)+'</p>'+(offerSpecial?'<button class="btn smallbtn" type="button" data-week-special="'+e(day)+'">Pedir horário especial</button>':'')+'</article>';
     function weekDayMarkup(day,q){
       if(q?.availability_closed)return weekMessage(day,bookingClosedMessage(q.availability_closed),true);
       if(!Array.isArray(q?.slots))return weekMessage(day,"Não foi possível consultar. Atualize para tentar novamente.");
       if(q.maintenance_deadline||q.replacement)return weekMessage(day,"Prazo do serviço excedido. Consulte esta data para revisar o serviço.") .replace('</article>','<button type="button" class="btn smallbtn" data-week-day="'+e(day)+'">Consultar data</button></article>');
       if(q.priority_limited)return weekMessage(day,"Ainda na janela de preferência.",true);
       if(!q.slots.length)return weekMessage(day,"Sem horários disponíveis.",true);
       const valid=q.slots.filter(t=>/^([01]\d|2[0-3]):[0-5]\d$/.test(t));
       return '<article class="customer-week-day"><h4>'+e(new Date(day+"T12:00:00Z").toLocaleDateString("pt-BR",{weekday:"long",day:"2-digit",month:"2-digit",timeZone:"UTC"}))+'</h4><p class="small muted">'+valid.length+' '+(valid.length===1?'horário disponível':'horários disponíveis')+'</p><div class="customer-week-times">'+valid.map(t=>'<button type="button" class="btn smallbtn" data-week-day="'+e(day)+'" data-week-time="'+e(t)+'" aria-label="'+e(date(day)+' às '+t)+'">'+e(t)+'</button>').join("")+'</div></article>';
     }
     function unavailableAlternative(day){
       bookingStatus(bookingUnavailableMessage());
       parkAgenda();slots.innerHTML='<p class="callout">'+e(bookingUnavailableMessage())+'</p><div class="booking-unavailable-actions"><button type="button" class="btn" data-alternative-week>Ver outras datas e horários</button><button type="button" class="btn" data-alternative-special>Solicitar horário especial (opcional)</button></div>';
       slots.querySelector("[data-alternative-week]").onclick=()=>{week.scrollIntoView({block:"start"});week.querySelector("#customer-week-refresh").focus({preventScroll:true})};
       slots.querySelector("[data-alternative-special]").onclick=()=>openBookingPath(true,day);
     }
     const weekHeader=()=>{const days=bookingWeekDates(weekAnchor);if(!days.length)return days;week.querySelector("#customer-week-range").textContent=date(days[0])+" – "+date(days[6]);week.querySelector('[data-week-step="-7"]').disabled=days[0]<=bookingWeekDates(catalog.today)[0];return days;};
     function invalidateWeek(){weekEpoch++;weekBusy=false;weekKey="";clearTimeout(weekTimer);weekDays.innerHTML="";weekStatus.textContent="Selecione o serviço e confira os adicionais para ver os horários.";weekHeader();}
     async function refreshWeek(force=false){
       if(!weekVisible())return;
       const days=weekHeader();
       if(!weekReady()){invalidateWeek();return;}
       const args=weekArgs(),key=JSON.stringify([days[0],args,catalog.open,catalog.open_months]);if(!force&&key===weekKey)return;
       const id=++weekEpoch;weekBusy=true;weekKey=key;
       const stillCurrent=()=>weekEpoch===id&&!busy&&weekVisible()&&weekReady()&&JSON.stringify([weekHeader()[0],weekArgs(),catalog.open,catalog.open_months])===key;
       weekStatus.textContent="Atualizando horários da semana…";
       let completed=false;
       // Consult the authoritative per-day API, sequentially to avoid simultaneous database locks.
       const html=[];
       try{
         for(const day of days){
           if(!stillCurrent())return;
           if(day<catalog.today){html.push(weekMessage(day,"Data passada."));continue;}
           const closed=bookingClosedReason(catalog,day);if(closed){html.push(weekMessage(day,bookingClosedMessage(closed),true));continue;}
           try{const q=await consultBookingSlots({...args,date:day});html.push(weekDayMarkup(day,q));}
           catch{html.push(weekMessage(day,"Não foi possível consultar. Atualize para tentar novamente."));}
         }
         if(!stillCurrent())return;
         weekDays.innerHTML=html.join("");completed=true;
         weekStatus.textContent="Selecione um horário para conferir e confirmar a reserva. As vagas são atualizadas automaticamente a cada 30 segundos."
       }finally{if(weekEpoch===id){weekBusy=false;if(!completed)weekKey="";}}
     }
     function scheduleWeek(anchor=f.elements.date.value){if(anchor)weekAnchor=anchor;const next=JSON.stringify([bookingWeekDates(weekAnchor)[0],weekArgs(),catalog.open,catalog.open_months]);if(next===weekKey)return;invalidateWeek();weekTimer=setTimeout(()=>{if(!busy)void refreshWeek();},350);}
     invalidateWeek();
     week.addEventListener("click",ev=>{
       const b=ev.target.closest("button");if(!b||busy)return;
       if(b.dataset.weekStep!==undefined||b.id==="customer-week-today"){
         const next=b.id==="customer-week-today"?catalog.today:bookingShiftDate(weekAnchor,Number(b.dataset.weekStep));if(next>bookingShiftDate(catalog.today,730))return;
         if(bookingWeekDates(next)[0]<bookingWeekDates(catalog.today)[0])return;
         scheduleWeek(next);return;
       }
       if(b.id==="customer-week-refresh"){void refreshWeek(true);return;}
       if(b.dataset.weekSpecial){openBookingPath(true,b.dataset.weekSpecial);return;}
       if(b.dataset.weekDay){if(agendaDate!==b.dataset.weekDay)selectAgendaDay(b.dataset.weekDay);f.elements.date.value=b.dataset.weekDay;weekChoice={day:b.dataset.weekDay,time:b.dataset.weekTime||""};if(f.reportValidity())f.requestSubmit();else weekChoice=null;}
     });
     let lastWeekAuto=Date.now();
     const weekAuto=setInterval(()=>{
       if(!f.isConnected){clearInterval(weekAuto);return;}
       if(!weekVisible()||busy||weekBusy)return;
       if(!weekReady()){if(weekKey)invalidateWeek();return;}
       if(!weekKey||Date.now()-lastWeekAuto>=30000){lastWeekAuto=Date.now();void refreshWeek(true);}
     },5000);
     const onWeekFocus=()=>{if(!weekVisible()||busy||weekBusy)return;lastWeekAuto=Date.now();void refreshWeek(true);};
     document.addEventListener("visibilitychange",onWeekFocus);
     // Remove the listener when a new session replaces this portal.
     const weekCleanup=setInterval(()=>{if(!f.isConnected){clearInterval(weekCleanup);document.removeEventListener("visibilitychange",onWeekFocus);}},5000);
     const renderMaintenanceDeadline=(q,args)=>{
       resetQuote();
       const info=q.maintenance_deadline||{},current=publicServices().find(s=>s.id===args.service_id),r=q.replacement;
       const next=r&&publicServices().find(s=>s.id===r.id&&categoryOf(s)===categoryOf(current||{}));
       const earlier=info.last_valid_date&&info.last_valid_date>=catalog.today;
       const oldRef=selectedEditorial,photo=oldRef?.photo;
       let pkg=next&&photo&&inspirationServices(photo).some(s=>s.id===next.id)?inspirationPackage(photo,next):null;
       const oldRows=args.addons||[], oldPreset=oldRef?.addons||[];
       const key=a=>String(a?.name||"").trim().toLocaleLowerCase("pt-BR");
       const mapRow=row=>{
         const source=(current?.addons||[]).find(x=>x.id===row.id);
         const candidates=(next?.addons||[]).filter(x=>x.id===row.id||!!source&&key(x)===key(source));
         const exact=candidates.find(x=>x.id===row.id), a=exact||(candidates.length===1?candidates[0]:null);
         return Addons.validRow(a,row)?Addons.selected(row,a):null;
       };
       const mapped=oldRows.map(mapRow), mappedPreset=oldPreset.map(mapRow);
       if(next&&photo&&!pkg&&!inspirationServices(photo).some(s=>s.id===next.id)&&mappedPreset.every(Boolean))pkg={selection:mappedPreset};
       const sameRows=(a,b)=>a.length===b.length&&a.every(r=>r&&b.some(x=>x.id===r.id&&x.qty===r.qty));
       const keepPhoto=!!(photo&&pkg&&sameRows(mappedPreset,pkg.selection));
       let incompatible=!!next&&(mapped.some(x=>!x)||new Set(mapped.filter(Boolean).map(x=>x.id)).size!==mapped.length||!!oldRef&&!keepPhoto);
       if(next&&!incompatible){try{Addons.validate(next.addons||[],mapped)}catch{incompatible=true}}
       const transferable=mapped.filter(Boolean).filter(row=>!keepPhoto||isRepairAddon((next?.addons||[]).find(x=>x.id===row.id)||{}));
       bookingStatus("O prazo desta manutenção foi excedido.");
       slots.innerHTML='<div class="callout maintenance-deadline"><h3>Escolha como continuar</h3>'+
         (info.elapsed_days!=null?'<p>Na data escolhida serão <strong>'+e(info.elapsed_days)+' dias</strong> desde o último atendimento. O serviço atual permite até '+e(info.maximum_days)+' dias.</p>':'<p>O intervalo selecionado não atende ao prazo deste serviço.</p>')+
         (next?'<div class="maintenance-option"><strong>'+e(r.name)+'</strong><p>'+e(money(r.price))+' · '+e(r.duration)+' min <small class="muted">(serviço principal; o total será atualizado com os adicionais)</small></p>'+
           (incompatible?'<p class="callout">Não foi possível preservar todos os adicionais e a decoração nesta faixa. Nada foi removido. Escolha outra data ou peça ao estúdio para configurar a combinação correspondente.</p>':'<p class="small">Sua decoração e os reparos selecionados serão mantidos.</p><button type="button" class="btn primary" id="replace-service">Atualizar para esta manutenção</button>')+'</div>':'<p>Não há outra manutenção compatível configurada para esta modalidade e prazo. Fale com o estúdio se precisar manter a data.</p>')+
         (earlier?'<div class="maintenance-option"><strong>Manter o serviço atual</strong><p>Escolha uma data até '+e(date(info.last_valid_date))+'.</p><button type="button" class="btn" id="maintenance-earlier">Escolher uma data mais próxima</button></div>':'<p class="small muted">O prazo do serviço atual já terminou. Você pode solicitar orientação ao estúdio.</p>')+'</div>';
       const earlierButton=slots.querySelector("#maintenance-earlier");if(earlierButton)earlierButton.onclick=()=>{if(busy)return;f.elements.date.value=bookingMonthClosed(catalog,info.last_valid_date)?"":info.last_valid_date;resetQuote();f.elements.date.focus();bookingStatus("Escolha uma data até "+date(info.last_valid_date)+".");autoSlots();};
       const replaceButton=slots.querySelector("#replace-service");if(replaceButton)replaceButton.onclick=()=>{
         if(busy||incompatible)return;
         syncBookingCategory(f,next.id);f.elements.service.value=next.id;
         if(keepPhoto){selectedEditorial={...oldRef,serviceId:next.id,addons:pkg.selection,locked:true};selectedInspiration=oldRef.ref;}else clearBookingReference();
         renderServiceExamples();renderBookingAddons();
         for(const row of transferable){const field=Array.from(f.querySelectorAll("[data-customer-addon]")).find(el=>el.dataset.customerAddon===row.id);if(field?.type==="checkbox")field.checked=row.qty>0;else if(field?.tagName==="SELECT"&&Array.from(field.options).some(o=>o.value===String(row.qty)))field.value=String(row.qty);}
         const repairYes=f.querySelector('[name="inspiration_repair_needed"][value="yes"]');if(repairYes&&transferable.some(r=>isRepairAddon((next.addons||[]).find(x=>x.id===r.id)||{})))repairYes.checked=true;
         syncRepairFallback(f);updateBookingAddonTotal();resetQuote();bookingStatus("Confira o novo valor e os adicionais. Os horários serão recalculados para esta manutenção.");f.elements.service.focus();autoSlots();
       };
     };
     const renderSlots=(q,args,previousTime="",previousAck="",previousRules=false)=>{
       if(!Array.isArray(q?.slots))throw Error("Não foi possível consultar os horários. Tente novamente.");
       const disposition=bookingSlotDisposition(q,catalog);
       if(disposition==="closed"){resetQuote();unavailableAlternative(args.date);bookingStatus(bookingClosedMessage(q.availability_closed));return;}
       quote={...args,price:q.price,duration:q.duration,payment_percent:q.payment_percent,payment_amount:q.payment_amount};setWait(disposition==="wait");
       if(disposition==="priority"){
         unavailableAlternative(args.date);
         slots.insertAdjacentHTML("afterbegin",'<div class="callout booking-priority-note">Esta data está na janela de preferência. '+(q.release_date?'Liberação geral prevista para '+e(date(q.release_date))+'. ':'')+'Consulte outra data.</div>');return;
       }
       if(!q.slots.length){unavailableAlternative(args.date);return;}
       bookingStatus(previousTime&&!q.slots.includes(previousTime)?bookingUnavailableMessage():q.slots.length+" "+(q.slots.length===1?"horário disponível.":"horários disponíveis.")+" Selecione um horário abaixo.");
       parkAgenda();slots.innerHTML=(previousTime&&!q.slots.includes(previousTime)?'<p class="callout">'+e(bookingUnavailableMessage())+'</p>':'')+'<p style="margin-top:14px"><strong>'+e(money(q.price))+'</strong> · '+e(q.duration)+' min</p>'+(Number(q.payment_amount)>0?'<p class="callout info">Para reservar este horário, é necessário pagar antecipadamente <strong>'+e(money(q.payment_amount))+' ('+e(q.payment_percent)+'%)</strong> por Pix. A confirmação será feita pelo estúdio.</p>':'')+'<form id="customer-request"><fieldset class="agenda-booking-fieldset"><legend>Horários disponíveis</legend><div id="agenda-booking-placement"></div></fieldset>'+(q.price_ack?'<label class="customer-consent"><input type="checkbox" name="price_ack" value="'+e(q.price_ack.version)+'"'+(previousAck===String(q.price_ack.version)?' checked':'')+' required><span>Estou ciente do reajuste para '+e(money(q.price_ack.price))+' vigente a partir de '+e(date(q.price_ack.date))+'.</span></label>':'')+(String(catalog.content?.rules||"").trim()?'<section class="booking-rules-confirmation"><details><summary>Consultar regras do estúdio</summary><div class="booking-rules-copy">'+rulesMarkup(catalog.content.rules,true)+'</div></details><label class="customer-consent rules-ack-confirm booking-rules-check"><input type="checkbox" name="booking_rules_ack" value="true" '+(previousRules?'checked':'')+' required><span><strong>Li e estou ciente das regras do estúdio.</strong><small>Marque para finalizar seu agendamento.</small></span></label></section>':'')+'<button class="btn primary" type="submit">'+(Number(q.payment_amount)>0?'Pré-reservar e pagar Pix':'Confirmar agendamento')+'</button></form>';
       const request=root.querySelector("#customer-request");
       if(request)mountAgenda(request.querySelector("#agenda-booking-placement"),q,args,previousTime);
       if(request)request.onsubmit=ev=>{ev.preventDefault();if(!quote||busy)return;if(!request.checkValidity()){request.reportValidity();return;}const fdata=new FormData(request),args={...quote,time:fdata.get("time"),price_ack:fdata.get("price_ack"),inspiration_id:selectedInspiration};
       if(!args.time||!q.slots.includes(args.time)){bookingStatus("Selecione um horário disponível.");return;}
       lock(request,async()=>{
         let res;try{res=await api.rpc("request",args)}catch(err){
           bookingStatus(err.message);await refreshCustomerHistory().catch(()=>{});
           if(/horário.*(?:indisponível|disponível|ocupado)|vaga.*(?:indisponível|ocupada)/i.test(err.message)){
             try{const latest=await consultBookingSlots({service_id:args.service_id,date:args.date,addons:args.addons,reminder_ack:args.reminder_ack,...(args.inspiration_id?{inspiration_id:args.inspiration_id}:{})});if(Array.isArray(latest?.slots)&&!latest.maintenance_deadline&&!latest.replacement)renderSlots(latest,args,args.time,fdata.get("price_ack")||"",fdata.get("booking_rules_ack")==="true");else resetQuote();bookingStatus(bookingUnavailableMessage());}catch{resetQuote();bookingStatus("Não foi possível atualizar as vagas. Consulte os horários novamente.");}
             weekKey="";return;
           }
           throw err;
         }
         // The server's result is final; a secondary read must not turn a saved booking into a false failure.
         if(!res||(!res.id&&!res.appointment_id)){bookingStatus("Não foi possível confirmar o resultado. Consulte Meus agendamentos antes de tentar novamente.");quote=null;parkAgenda();slots.innerHTML='<button type="button" class="btn" id="booking-history-link">Ver meus agendamentos</button>';slots.querySelector("#booking-history-link").onclick=()=>root.querySelector('[data-customer-tab="appointments"]')?.click();return;}
         quote=null;parkAgenda();slots.innerHTML="";setWait(false);weekKey="";agendaLast=0;
         const resultText=res.payment_required?"Horário pré-reservado. Faça o Pix e informe o pagamento.":res.confirmed?"Agendamento confirmado!":"Solicitação enviada. Aguarde a análise do estúdio.";
         bookingStatus(resultText);
         const showSaved=()=>{slots.innerHTML='<div class="callout"><strong>'+e(resultText)+'</strong><p class="small muted">O registro está salvo. Consulte seus agendamentos para acompanhar.</p><button type="button" class="btn primary" id="booking-pay-now">Ver meus agendamentos'+(res.confirmed?' e opções de pagamento':'')+'</button></div>';slots.querySelector("#booking-pay-now").onclick=()=>root.querySelector('[data-customer-tab="appointments"]')?.click();};
         showSaved();
         if(res.payment_required){try{await renderDeposit(slots,res.id)}catch{showSaved();bookingStatus("Pré-reserva registrada. Consulte Meus agendamentos para acessar o Pix.");}}
         try{await refreshCustomerHistory()}catch{msg("Registro salvo. Não foi possível atualizar o histórico agora; consulte Meus agendamentos.")}
       })};
     };
     // Refresh the actual server availability; never reveal the queue after a failed lookup.
     let refreshing=false;
     async function refreshSelectedAvailability(){
       if(!f.isConnected)return;
       if(!weekVisible()||busy||refreshing||!quote)return;
       const captured=quote,request=root.querySelector("#customer-request");refreshing=true;
       try{
         const latest=await consultBookingSlots({service_id:captured.service_id,date:captured.date,addons:captured.addons,reminder_ack:captured.reminder_ack,...(captured.inspiration_id?{inspiration_id:captured.inspiration_id}:{})});
         if(quote!==captured||busy||(request&&!request.isConnected))return;
         if(latest?.availability_closed){renderSlots(latest,captured);return;}
         if(latest?.maintenance_deadline||latest?.replacement){resetQuote();renderMaintenanceDeadline(latest,captured);return;}
         if(!Array.isArray(latest?.slots)){resetQuote();bookingStatus("A disponibilidade mudou. Consulte os horários novamente.");return;}
         const previous=Array.from(request?.querySelectorAll('input[name="time"]')||[]).map(r=>r.value);
         const previousAck=request?.querySelector('[name="price_ack"]');
         if(JSON.stringify(previous)!==JSON.stringify(latest.slots)||!!latest.priority_limited!==!!slots.querySelector(".booking-priority-note")||latest.price!==captured.price||latest.duration!==captured.duration||latest.payment_amount!==captured.payment_amount||String(previousAck?.value||"")!==String(latest.price_ack?.version||""))
           renderSlots(latest,captured,request?.querySelector('input[name="time"]:checked')?.value||"",previousAck?.checked?previousAck.value:"",request?.querySelector('[name="booking_rules_ack"]')?.checked===true);
       }catch(err){if(quote===captured&&!busy&&(!request||request.isConnected)){resetQuote();bookingStatus("Não foi possível atualizar a disponibilidade. Consulte os horários novamente.");}}
       finally{refreshing=false;}
     }
     slots.addEventListener("pintart-refresh-booking-results",()=>void refreshSelectedAvailability());
     const availabilityTimer=setInterval(()=>{if(!f.isConnected){clearInterval(availabilityTimer);return;}void refreshSelectedAvailability();},15000);
     const autoSlots=()=>{clearTimeout(slotTimer);scheduleWeek();if(f.hidden||catalog.self_booking_allowed===false)return;if(f.elements.service.value&&f.elements.date.value&&!bookingRepairUnconfigured(f)&&bookingAddonsValid(f)&&f.checkValidity())slotTimer=setTimeout(()=>{if(!busy&&f.isConnected&&!bookingRepairUnconfigured(f)&&bookingAddonsValid(f)&&f.checkValidity())f.requestSubmit()},250);};
     f.onchange=ev=>{
       if(ev.target.closest?.("#wait-alternative"))return;
       weekChoice=null;resetQuote();
       if(ev.target===f.elements.date&&f.elements.date.value&&agendaDate!==f.elements.date.value)selectAgendaDay(f.elements.date.value);
       if(ev.target===f.elements.category){syncBookingCategory(f);keepReferenceForService("");renderServiceExamples();renderBookingAddons()}
       else if(!ev.target||ev.target===f||ev.target===f.elements.service){keepReferenceForService(f.elements.service.value);renderServiceExamples();renderBookingAddons()}
       syncRepairFallback(f);updateBookingAddonTotal();autoSlots();
     };
     f.addEventListener("input",ev=>{if(ev.target.matches?.("[data-customer-addon]")){resetQuote();updateBookingAddonTotal();autoSlots()}});
     f.onsubmit=ev=>{ev.preventDefault();clearTimeout(slotTimer);if(busy)return;if(catalog.self_booking_allowed===false)return;if(!bookingAddonsValid(f)){updateBookingAddonTotal();bookingStatus("Revise os adicionais antes de consultar horários.");return;}if(bookingRepairUnconfigured(f)){syncRepairFallback(f);bookingStatus("Fale com o estúdio para incluir as reposições antes de reservar.");return;}
       const picked=weekChoice;weekChoice=null;const v=new FormData(f),chosenAddons=customerAddonSelection(f),args={service_id:v.get("service"),date:v.get("date"),addons:chosenAddons,reminder_ack:v.get("reminder_ack")==="true",...(selectedInspiration?{inspiration_id:selectedInspiration}:{})};
       scheduleWeek(args.date);if(agendaDate!==args.date)selectAgendaDay(args.date);lock(f,async()=>{
         resetQuote();bookingStatus("Consultando horários disponíveis…");
         try{
           if(bookingClosedReason(catalog,args.date)){
             // Refresh only the availability flags before trying a previously closed date.
             const fresh=await api.rpc("catalog");catalog.open_months=fresh.open_months;if(typeof fresh.open==="boolean")catalog.open=fresh.open;
             const closed=bookingClosedReason(catalog,args.date);if(closed){unavailableAlternative(args.date);bookingStatus(bookingClosedMessage(closed));return;}
           }
           const q=await consultBookingSlots(args);
           if(q.maintenance_deadline||q.replacement){renderMaintenanceDeadline(q,args);return;}
           renderSlots(q,args,picked?.day===args.date?picked.time:"");msg("");if(picked?.day===args.date)slots.scrollIntoView({block:"start"});
         }catch(err){resetQuote();bookingStatus(err.message||"Não foi possível consultar os horários. Tente novamente.");if(!api.hasSession())msg(err.message);}
       });
     };

   }
   try{await loadOverview()}catch(err){msg(err.message)}
   const noticeTab=root.querySelector('[data-customer-tab="notifications"]');setTimeout(()=>{if(!busy&&noticeTab?.isConnected&&window.PintartPush?.consumeOpen())noticeTab.click()},0);api.relationship("list").then(result=>{if(noticeTab?.isConnected)customerNoticeBadge(result)}).catch(()=>{});
 }
 async function invitePage(tokens){
   root.innerHTML='<div class="auth-wrap"><section class="auth-card"><p>Validando o link de confirmação…</p></section></div>';
   try{
     await api.beginInvitation(tokens);
     await api.logout();
     loginPage("E-mail confirmado. Após a liberação pelo estúdio, entre com CPF e senha. Se ainda não criou a senha, use Primeiro acesso ou cadastro.");
   }catch(err){loginPage(err.message)}
 }
 window.addEventListener('pintart-push-open',()=>{if(!busy&&window.PintartPush?.consumeOpen())root.querySelector('[data-customer-tab="notifications"]')?.click();else if(busy)msg('Há um novo aviso. Abra suas notificações quando concluir esta operação.');});
 if(inviteTokens)invitePage(inviteTokens);else if(new URLSearchParams(location.search).get("certificado")==="1")academyVerifyPage();else if(!receiptKey&&new URLSearchParams(location.search).get("aluna")==="1")studentLoginPage();else if(!receiptKey&&!fragment.has("error")&&performance.getEntriesByType("navigation")[0]?.type==="reload"&&api.resume)api.resume().then(data=>{if(!data)return loginPage();catalog=data;return showPage()}).catch(()=>loginPage());else loginPage(fragment.has("error")?"Link inválido ou expirado. Solicite outro ao estúdio.":"");
})();



