"use strict";
(()=>{
  const role=document.getElementById("customer-app")||/\/cliente(?:\.html)?\/?$/.test(location.pathname)?"client":"admin";
  // Cloudflare canonicalizes .html routes; the client-specific scope wins over the studio root.
  const scope=role==="admin"?"/studio/":"/studio/cliente";
  const key="pintart.push.device.v1."+role;
  const labels=role==="admin"?{agenda:"Agendamentos e cancelamentos",requests:"Solicitações e lista de espera",reminders:"Lembretes da gestão",payments:"Contas do estúdio"}:{agenda:"Agendamentos e alterações",reminders:"Lembretes e manutenção",waitlist:"Vagas e lista de espera",payments:"Pagamentos",announcements:"Comunicados do estúdio"};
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
  // Explicit sign-out removes this device, not other phones. Session timeout
  // alone does not turn push off (otherwise background delivery would fail).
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
    try{const state=await api("status",{device_token:token});if(state?.available&&state.registered===false)await deactivate()}catch{}
  }
  function mount(target){
    if(!target||target.dataset.pushMounted)return;
    target.dataset.pushMounted="true";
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
