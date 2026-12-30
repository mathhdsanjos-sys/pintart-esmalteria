"use strict";
(()=>{
  const role=document.getElementById("customer-app")||/\/cliente(?:\.html)?\/?$/.test(location.pathname)?"client":"admin";
  // Cloudflare canonicalizes .html routes; the client-specific scope wins over the studio root.
  const scope=role==="admin"?"/studio/":"/studio/cliente";
  const key="pintart.push.device.v1."+role;
  const labels=role==="admin"?{agenda:"Agendamentos e cancelamentos",requests:"Cadastros, fichas, solicitações e fila de espera",reminders:"Lembretes da gestão",payments:"Contas do estúdio"}:{agenda:"Agendamentos e alterações",reminders:"Lembretes e manutenção",waitlist:"Vagas e lista de espera",payments:"Pagamentos",announcements:"Comunicados do estúdio"};
  const supported=()=>window.isSecureContext&&"serviceWorker" in navigator&&"PushManager" in window&&"Notification" in window;
  const appleMobile=/iPhone|iPad|iPod/.test(navigator.userAgent)||navigator.platform==="MacIntel"&&navigator.maxTouchPoints>1;
  const installed=()=>navigator.standalone===true||matchMedia("(display-mode: standalone)").matches;
  const session=()=>role==="admin"?window.StudioCloud?.hasSession?.():window.PintartPortal?.hasSession?.();
  const api=(action,args={})=>role==="admin"?window.StudioCloud.push(action,args):window.PintartPortal.push(action,args);
  const readToken=()=>{try{const t=localStorage.getItem(key);return /^[0-9a-f]{64}$/.test(t||"")?t:null}catch{return null}};
  function writeToken(token){localStorage.setItem(key,token);if(localStorage.getItem(key)!==token)throw Error("Permita o armazenamento deste aplicativo para ativar os avisos.");}
  function removeToken(){try{localStorage.removeItem(key)}catch{}}
  const newToken=()=>Array.from(crypto.getRandomValues(new Uint8Array(32)),n=>n.toString(16).padStart(2,"0")).join("");
  const keyBytes=s=>Uint8Array.from(atob(s.replace(/-/g,"+").replace(/_/g,"/").padEnd(Math.ceil(s.length/4)*4,"=")),x=>x.charCodeAt(0));
  const getRegistration=async()=>{const list=await navigator.serviceWorker.getRegistrations();return list.find(r=>new URL(r.scope).pathname===scope)};
  async function registration(){
    const reg=await navigator.serviceWorker.register("/studio/push-sw.js",{scope,updateViaCache:"none"});
    if(reg.active)return reg;
    const sw=reg.installing||reg.waiting;
    if(!sw)throw Error("Não foi possível preparar os avisos neste navegador.");
    await new Promise((resolve,reject)=>{
      const timeout=setTimeout(()=>reject(Error("A preparação demorou. Tente novamente.")),10000);
      const check=()=>{if(reg.active||sw.state==="activated"){clearTimeout(timeout);sw.removeEventListener("statechange",check);resolve()}else if(sw.state==="redundant"){clearTimeout(timeout);reject(Error("Não foi possível preparar os avisos."))}};
      sw.addEventListener("statechange",check);check();
    });
    return reg;
  }
  async function revokeServer(token){
    if(!token)return true;
    const cfg=window.PINTART_CONFIG||{};
    try{
      const res=await fetch(cfg.url+"/rest/v1/rpc/pintart_push_revoke",{method:"POST",headers:{apikey:cfg.publishableKey,"Content-Type":"application/json"},body:JSON.stringify({device_token:token}),credentials:"omit",cache:"no-store",signal:AbortSignal.timeout(5000)});
      return res.ok&&await res.json()===true;
    }catch{return false}
  }
  // Explicit notification deactivation removes this device, not other phones.
  // Customer sign-out and session timeout preserve consent; admin sign-out is unchanged.
  async function deactivate(){
    const token=readToken();let browserOff=false;
    const revocation=revokeServer(token);
    try{if(supported()){const reg=await getRegistration();const sub=await reg?.pushManager.getSubscription();browserOff=!sub||await sub.unsubscribe()}else browserOff=true}catch{}
    const serverOff=await revocation;
    if(serverOff||browserOff)removeToken();
    return serverOff||browserOff;
  }
  let openPending=new URLSearchParams(location.search).get("push")==="1";
  if("serviceWorker" in navigator)navigator.serviceWorker.addEventListener("message",e=>{
    if(e.source?.scriptURL&&new URL(e.source.scriptURL).origin!==location.origin)return;
    if(e.data?.type==="PINTART_PUSH_OPEN"&&e.data.role===role){openPending=true;window.dispatchEvent(new Event("pintart-push-open"));}
  });
  function consumeOpen(){
    if(!openPending||!session())return false;openPending=false;
    const url=new URL(location.href);url.searchParams.delete("push");history.replaceState(null,"",url.pathname+url.search+url.hash);
    return true;
  }
  // If another account signs in on a shared device, do not keep the former
  // account's subscription. Status only exposes details for the current owner.
  async function reconcile(){
    const token=readToken();if(!token||!session())return;
    try{const state=await api("status",{device_token:token});if(state?.registered===false&&(role==="client"||state.available))await deactivate()}catch{}
  }
  // A mounted client view owns one refresh callback, even when the portal rerenders.
  // Recheck on return to the app/settings or changes from another tab; no polling of the server.
  let checkClientReminder=null;
  if(role==="client"){
    const onReturn=()=>{if(document.visibilityState!=="hidden")checkClientReminder?.()};
    window.addEventListener?.("focus",onReturn);
    document.addEventListener?.("visibilitychange",onReturn);
    window.addEventListener?.("storage",e=>{if(e.key===key||e.key===null)checkClientReminder?.(true)});
    if(navigator.permissions?.query){
      navigator.permissions.query({name:"notifications"}).then(p=>p.addEventListener?.("change",()=>checkClientReminder?.(true))).catch(()=>{});
    }
  }
  // Customer consent is all-or-nothing. No category preferences are exposed.
  // A refusal is remembered on this device; the bell and home reminder remain opt-in routes.
  function mountClient(target){
    const declineKey=key+".declined";
    let dismissed=false,busy=false,config,reg,sub,token,lastCheck=0,canActivate=false,knownInactive=false;
    const portal=target.closest?.(".customer-portal");
    const reminder=portal?.querySelector("[data-customer-push-reminder]");
    const showReminder=inactive=>{knownInactive=inactive;if(reminder)reminder.hidden=!inactive};
    try{dismissed=localStorage.getItem(declineKey)==="1"}catch{}
    const remember=value=>{dismissed=value;try{if(value)localStorage.setItem(declineKey,"1");else localStorage.removeItem(declineKey)}catch{}};
    const allCategories=Object.keys(labels);
    target.hidden=false;
    target.innerHTML='<div class="pintart-push-consent"><div class="pintart-push-consent-copy"><strong class="pintart-push-question"></strong><p class="pintart-push-status" role="status"></p></div><div class="pintart-push-actions"></div></div>';
    const question=target.querySelector(".pintart-push-question"),status=target.querySelector(".pintart-push-status"),actions=target.querySelector(".pintart-push-actions");
    const show=(state,title,copy,inactive=state==="offer"||state==="declined")=>{
      target.dataset.pushState=state;question.textContent=title;status.textContent=copy;actions.replaceChildren();canActivate=false;
      // Do not flash an inactive reminder while the subscription status is unknown.
      if(state!=="loading")showReminder(inactive);
    };
    const button=(title,fn,primary=false)=>{const b=document.createElement("button");b.type="button";b.className="btn"+(primary?" primary":"");b.textContent=title;b.onclick=fn;actions.append(b);return b};
    const setBusy=value=>{busy=value;actions.querySelectorAll("button").forEach(b=>b.disabled=value);if(reminder)reminder.disabled=value};
    const ask=message=>{
      show(dismissed?"declined":"offer","Deseja receber notificações?",message||"Receba avisos dos seus agendamentos e do estúdio, mesmo com o app fechado.");
      canActivate=true;button("Sim",activate,true);
      button("Não",decline);
    };
    async function decline(){
      if(busy)return;
      setBusy(true);
      try{
        if((token||sub)&&!await deactivate())throw Error("Não foi possível desativar agora. Tente novamente.");
        token=null;sub=null;remember(true);ask("Você pode ativar quando quiser pelo sininho.");
      }catch(err){status.textContent=err.message}finally{setBusy(false)}
    }
    async function activate(){
      if(busy)return;
      setBusy(true);
      try{
        // The native permission request must occur directly in this click.
        const allowed=Notification.permission==="granted"?"granted":await Notification.requestPermission();
        if(!target.isConnected||!session())return;
        if(allowed!=="granted"){
          remember(true);
          if(allowed==="denied"){await refresh(true);return}
          ask("Permissão não concedida. Você pode ativar quando quiser pelo sininho.");return;
        }
        token=token||newToken();writeToken(token);
        const appKey=keyBytes(config.public_key);
        if(sub?.options?.applicationServerKey){const old=new Uint8Array(sub.options.applicationServerKey);if(old.length!==appKey.length||old.some((v,i)=>v!==appKey[i])){await sub.unsubscribe();sub=null;}}
        sub=sub||await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:appKey});
        await api("subscribe",{device_token:token,subscription:sub.toJSON(),categories:allCategories});
        remember(false);await refresh(true);
      }catch(err){ask(err?.message||"Não foi possível ativar. Tente novamente.")}
      finally{setBusy(false)}
    }
    async function refresh(inAction=false){
      if(!target.isConnected||!session()||busy&&!inAction)return;
      lastCheck=Date.now();setBusy(true);
      show("loading","Notificações no celular","Verificando disponibilidade…");
      try{
        if(appleMobile&&!installed()){show("unavailable","Notificações no celular","No iPhone ou iPad, instale a Pintart na tela inicial e abra pelo ícone para receber os avisos.",true);return;}
        if(!supported()){show("unavailable","Notificações no celular","Este navegador não permite avisos no aparelho. Você pode continuar consultando as notificações pelo sininho.",true);return;}
        token=readToken();config=await api("status",token?{device_token:token}:{});
        if(!target.isConnected)return;
        if(!config?.available||!config.public_key){show("unavailable","Notificações no celular","Os avisos no celular estão temporariamente indisponíveis.",knownInactive||Notification.permission!=="granted"||!token);button("Tentar novamente",()=>refresh());return;}
        if(token&&config.registered===false){
          if(!await deactivate())throw Error("Não foi possível desvincular os avisos da conta anterior.");
          token=null;
        }
        reg=await registration();sub=await reg.pushManager.getSubscription();
        if(Notification.permission==="denied"){
          if(token||sub)await deactivate();
          remember(true);show("unavailable","Notificações bloqueadas","Permita as notificações nas configurações do aparelho e volte ao sininho.",true);button("Tentar novamente",()=>refresh());return;
        }
        if(config.registered&&sub&&token&&Notification.permission==="granted"&&allCategories.every(c=>config.categories?.includes(c))){
          remember(false);show("active","Notificações ativadas","Você recebe todos os avisos destinados a você, inclusive com o aplicativo fechado.");
          button("Desativar",decline).dataset.pushDeactivate="true";return;
        }
        // A confirmed subscription belongs to this account. If the browser loses
        // its subscription or categories change, repair it in the bell, not on home.
        if(config.registered&&token){
          remember(false);show("unavailable","Notificações precisam de atenção","Os avisos já foram aceitos. Restabeleça a inscrição neste aparelho para continuar recebendo.",true);
          canActivate=true;button("Restabelecer",activate,true);button("Desativar",decline).dataset.pushDeactivate="true";return;
        }
        ask();
      }catch{
        show("unavailable","Notificações no celular","Não foi possível verificar os avisos agora.",knownInactive||!readToken()||(supported()&&Notification.permission!=="granted"));button("Tentar novamente",()=>refresh());
      }finally{setBusy(false)}
    }
    if(reminder)reminder.onclick=()=>{
      if(busy||!session()||!target.isConnected)return;
      // Start the native permission flow synchronously from this real click.
      // Keep feedback and denied/unsupported device instructions in the existing inbox.
      if(canActivate)void activate();
      portal.querySelector("[data-customer-notification-bell]")?.click();
      const preferences=portal.querySelector("#customer-notifications .customer-notice-preferences");
      if(preferences)preferences.open=true;
    };
    checkClientReminder=(force=false)=>{
      if(!target.isConnected||!session()||busy||(!force&&Date.now()-lastCheck<1200))return;
      void refresh();
    };
    target.addEventListener("pintart-push-view",()=>{if(!busy)void refresh()});
    void refresh();
  }
  function mount(target){
    if(!target||target.dataset.pushMounted)return;
    target.dataset.pushMounted="true";
    if(role==="client"){mountClient(target);return;}
    const details=document.createElement("details");details.className="pintart-push-panel";
    details.innerHTML='<summary>Notificações no celular</summary><div class="pintart-push-content"><p class="pintart-push-status" role="status">Verificando disponibilidade…</p><div class="pintart-push-options"></div><div class="actions pintart-push-actions"></div><p class="small muted">Os avisos podem chegar mesmo com a Pintart fechada. A entrega depende da internet e das permissões do aparelho.</p></div>';
    target.append(details);
    const status=details.querySelector(".pintart-push-status"),opt=details.querySelector(".pintart-push-options"),actions=details.querySelector(".pintart-push-actions");
    let reg,config,token,busy=false,loaded=false,sub;
    const show=(text)=>{status.textContent=text};
    const button=(title,fn,primary=false)=>{const b=document.createElement("button");b.type="button";b.className="btn smallbtn"+(primary?" primary":"");b.textContent=title;b.onclick=fn;actions.append(b);return b};
    function categories(){return Array.from(opt.querySelectorAll("input:checked"),x=>x.value)}
    function choices(values){
      opt.replaceChildren();
      for(const [name,label] of Object.entries(labels)){const l=document.createElement("label");const input=document.createElement("input");input.type="checkbox";input.value=name;input.checked=values.includes(name);l.append(input,document.createTextNode(label));opt.append(l);}
    }
    function setBusy(value){busy=value;details.querySelectorAll("button,input").forEach(el=>el.disabled=value)}
    async function refresh(){
      if(!details.isConnected)return;actions.replaceChildren();opt.replaceChildren();show("Verificando disponibilidade…");
      if(appleMobile&&!installed()){show("No iPhone ou iPad, adicione a Pintart à tela inicial e abra pelo ícone (iOS 16.4 ou mais recente).");return;}
      if(!supported()){show("Este navegador não oferece notificações push. Os avisos continuam disponíveis dentro do portal.");return;}
      try{
        token=readToken();config=await api("status",token?{device_token:token}:{});
        if(!details.isConnected)return;
        if(!config?.available||!config.public_key){show("As notificações no celular ainda não foram liberadas.");return;}
        if(token&&!config.registered){await deactivate();token=null;}
        reg=await registration();sub=await reg.pushManager.getSubscription();
        if(Notification.permission==="denied"){show("Avisos bloqueados nas configurações do navegador ou do aparelho. Libere as notificações da Pintart e volte aqui.");if(token||sub)button("Desativar neste aparelho",async()=>{await deactivate();await refresh()});return;}
        choices(Array.isArray(config.categories)?config.categories:Object.keys(labels));
        if(config.registered&&sub&&token&&Notification.permission==="granted"){
          show("Avisos ativos neste aparelho.");
          button("Salvar preferências",async()=>{if(busy)return;setBusy(true);try{await api("preferences",{device_token:token,categories:categories()});show("Preferências salvas.")}catch(err){show(err.message)}finally{setBusy(false)}});
          button("Enviar teste",async()=>{if(busy)return;setBusy(true);try{await api("test",{device_token:token});show("Teste solicitado. Feche o aplicativo e aguarde o aviso.")}catch(err){show(err.message)}finally{setBusy(false)}});
          button("Desativar",async()=>{if(busy)return;setBusy(true);try{if(!await deactivate())throw Error("Não foi possível desativar agora. Tente novamente.");await refresh()}catch(err){show(err.message)}finally{setBusy(false)}});
        }else{
          show("Ative para receber avisos mesmo quando o aplicativo estiver fechado.");
          button("Ativar notificações",async()=>{
            if(busy)return;const selected=categories();if(!selected.length){show("Selecione pelo menos um tipo de aviso.");return;}
            setBusy(true);
            try{
              // Permission must be requested directly from a real user gesture.
              const allowed=Notification.permission==="granted"?"granted":await Notification.requestPermission();
              if(allowed!=="granted")throw Error("Permissão não concedida. Você pode revisar as configurações do aparelho.");
              token=token||newToken();writeToken(token);
              const appKey=keyBytes(config.public_key);
              if(sub?.options?.applicationServerKey){const old=new Uint8Array(sub.options.applicationServerKey);if(old.length!==appKey.length||old.some((v,i)=>v!==appKey[i])){await sub.unsubscribe();sub=null;}}
              sub=sub||await reg.pushManager.subscribe({userVisibleOnly:true,applicationServerKey:appKey});
              await api("subscribe",{device_token:token,subscription:sub.toJSON(),categories:selected});
              await refresh();
            }catch(err){show(err.message||"Não foi possível ativar. Tente novamente.");}finally{setBusy(false)}
          },true);
        }
      }catch(err){show("Não foi possível verificar os avisos agora. "+(err?.message||""));button("Tentar novamente",()=>refresh())}
    }
    details.addEventListener("toggle",()=>{if(details.open&&!loaded){loaded=true;void refresh()}});
  }
  window.PintartPush=Object.freeze({mount,deactivate,reconcile,consumeOpen});
})();
