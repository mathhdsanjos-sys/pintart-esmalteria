"use strict";
(() => {
  const esc=x=>String(x??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  const h=esc, day=x=>x?new Date(x.length===10?x+"T12:00:00":x).toLocaleDateString("pt-BR",{timeZone:"America/Sao_Paulo"}):"—";
  const types={yesno:"Sim ou não",single:"Seleção única",multi:"Seleção múltipla",text:"Texto livre",product:"Produto do estoque",photo:"Somente foto"};
  const kinds={anamnesis:"Anamnese",customer_form:"Ficha personalizada",technical:"Ficha técnica",photos:"Fotos"};
  const isCustomerForm=k=>k==="anamnesis"||k==="customer_form";
  const activeValue=(f,a,ids)=>!f.when||(ids.has(f.when.field)&&(f.when.operator==="includes"?Array.isArray(a[f.when.field])&&a[f.when.field].includes(f.when.equals):a[f.when.field]===f.when.equals));
  const branchChoices=f=>f?.type==="yesno"?["Sim","Não"]:["single","multi"].includes(f?.type)?f.options||[]:null;
  const branchParents=(fields,i,current)=>[["","Sempre mostrar"],...fields.slice(0,i).filter(x=>branchChoices(x)!==null||x.id===current).map(x=>[x.id,x.label||"Pergunta sem título"])];
  const branchValueHTML=(parent,value)=>{const choices=branchChoices(parent);return !parent?'<select name="when_value" disabled><option value="">Escolha uma pergunta</option></select>':choices===null?txt("when_value",value||""):select("when_value",[["","Selecione a resposta…"],...choices,...(value&&!choices.includes(value)?[[value,value+" (opção não encontrada)"]]:[])],value)};
  function validateBranch(f,previous){
    if(!f.when)return;
    const p=previous.find(x=>x.id===f.when.field),value=f.when.equals;
    if(!p)throw Error("A ramificação de "+f.label+" deve apontar para uma pergunta anterior.");
    const choices=branchChoices(p);
    if(!value||p.type==="photo"||choices!==null&&!choices.includes(value))throw Error("Escolha uma resposta válida para a ramificação de "+f.label+".");
    if(p.type==="multi"&&f.when.operator!=="includes")throw Error("Revise a ramificação de "+f.label+".");
  }
  function dialog(title,markup,actions=""){
    document.querySelector("#pintart-forms-dialog")?.remove();
    const d=document.createElement("dialog");d.id="pintart-forms-dialog";d.className="pintart-forms-dialog";d.setAttribute("aria-labelledby","pintart-forms-title");
    d.innerHTML='<div class="pf-shell"><header><h2 id="pintart-forms-title">'+h(title)+'</h2><button type="button" class="btn pf-close" aria-label="Fechar">×</button></header><div class="pf-main">'+markup+'<p class="pf-error" role="alert" hidden></p></div><footer>'+actions+'<button type="button" class="btn pf-back">Fechar</button></footer></div>';
    document.body.append(d);d.addEventListener("close",()=>d.remove());d.querySelector(".pf-close").onclick=d.querySelector(".pf-back").onclick=()=>d.close();d.showModal();return d;
  }
  const error=(d,err)=>{if(!d.isConnected)return;const p=d.querySelector(".pf-error");if(!p)return;p.hidden=false;p.textContent=err?.message||"Não foi possível concluir.";p.scrollIntoView({block:"nearest"});};
  async function locked(d,fn,freezeInputs=false){
    if(d.dataset.busy==="1")return;d.dataset.busy="1";
    const buttons=[...d.querySelectorAll("button")].filter(b=>!b.disabled);
    const inputs=freezeInputs?[...d.querySelectorAll("input:not(:disabled),select:not(:disabled),textarea:not(:disabled)")]:[];
    buttons.forEach(b=>b.disabled=true);inputs.forEach(x=>x.disabled=true);
    try{await fn()}catch(err){error(d,err)}finally{if(d.isConnected){inputs.forEach(x=>x.disabled=false);buttons.forEach(b=>b.disabled=d.dataset.stale==="1"&&b.hasAttribute("data-pf-save"));delete d.dataset.busy}}
  }
  const btn=(label,attr="",primary=false)=>'<button type="button" class="btn '+(primary?"primary":"")+'" '+attr+'>'+h(label)+'</button>';
  const options=(arr,value)=>arr.map(o=>{const [v,l]=Array.isArray(o)?o:[o,o];return '<option value="'+h(v)+'"'+(String(v)===String(value??"")?" selected":"")+'>'+h(l)+'</option>'}).join("");
  const check=(name,label,on)=>'<label class="pf-check"><input type="checkbox" name="'+h(name)+'"'+(on?" checked":"")+'><span>'+h(label)+'</span></label>';
  const bookingLabel=kind=>kind==="anamnesis"?"Exigir preenchimento da anamnese antes de novos agendamentos":"Exigir preenchimento da ficha antes de novos agendamentos";
  const bookingRequirement=(kind="anamnesis")=>check("require_before_booking",bookingLabel(kind),false);
  const field=(label,content)=>'<label class="pf-label"><span>'+h(label)+'</span>'+content+'</label>';
  const txt=(name,val="",max=150)=>'<input type="text" name="'+h(name)+'" maxlength="'+max+'" value="'+h(val)+'">';
  const select=(name,arr,val)=>'<select name="'+h(name)+'">'+options(arr,val)+'</select>';
  const section=(t)=>'<h3 class="pf-section">'+h(t)+'</h3>';
  function fieldHTML(f,i){
    const id="pf-answer-"+i, titleId="pf-question-title-"+i, name=h(f.id);let body="";
    const a11y=' aria-labelledby="'+titleId+'"'+(f.required?' aria-required="true"':"");
    if(f.type==="text")body='<textarea name="answer" id="'+id+'"'+a11y+' maxlength="3000" rows="3"></textarea>';
    if(f.type==="yesno"||f.type==="single"||f.type==="product"){
      const choices=f.type==="yesno"?["Sim","Não"]:f.type==="product"?(f.product_options||[]).map(x=>[x.id,x.label]):f.options;
      body='<select name="answer" id="'+id+'"'+a11y+'>'+options([["","Selecione…"],...choices],"")+'</select>'+(f.type==="product"&&!choices.length?'<small>Cadastre ou vincule produtos ao modelo.</small>':"");
    }
    if(f.type==="multi")body='<div class="pf-options" role="group" aria-labelledby="'+titleId+'">'+f.options.map((o,j)=>'<label class="pf-check"><input type="checkbox" name="answer" value="'+h(o)+'"><span>'+h(o)+'</span></label>').join("")+'</div>';
    const photo=f.photo||f.type==="photo",required=f.required||f.photo_required;
    const directLabel=["text","yesno","single","product"].includes(f.type),questionTag=directLabel?"label":"div";
    const photoRequired=f.photo_required||f.type==="photo"&&f.required;
    const photoLabel=String(f.photo_label||"").trim(),sameLabel=photoLabel.toLocaleLowerCase("pt-BR")===String(f.label||"").trim().toLocaleLowerCase("pt-BR");
    // Reuse the question heading when the upload label would duplicate it.
    const showPhotoLabel=!!photoLabel&&!sameLabel;
    const photoTitle=showPhotoLabel?' pf-photo-label-'+i:"";
    const photoMarkup=photo?'<label class="pf-photo-input">'+(showPhotoLabel?'<span class="pf-photo-label" id="pf-photo-label-'+i+'">'+h(photoLabel)+(photoRequired?'<span class="pf-required"> *</span>':"")+'</span>':"")+'<span class="pf-photo-picker"><span class="pf-photo-action">'+(f.photo_max>1?"Adicionar fotos":"Adicionar foto")+'</span><span class="pf-photo-status" data-pf-photo-status aria-live="polite">Nenhuma foto adicionada</span><input type="file" aria-labelledby="'+titleId+photoTitle+'"'+(photoRequired?' aria-required="true"':"")+' aria-describedby="pf-photo-help-'+i+'" accept="image/jpeg,image/png,image/webp" '+(f.photo_max>1?"multiple":"")+' data-pf-photo></span><small class="pf-photo-help" id="pf-photo-help-'+i+'">Até '+f.photo_max+' '+(f.photo_max===1?"foto":"fotos")+' · compressão automática'+(photoRequired&&f.type!=="photo"&&!showPhotoLabel?' · foto obrigatória':"")+'</small></label>':"";
    return '<div class="pf-question" tabindex="-1" aria-labelledby="'+titleId+'" data-pf-field="'+name+'"><'+questionTag+' class="pf-question-label" id="'+titleId+'"'+(directLabel?' for="'+id+'"':"")+'>'+h(f.label)+(required?'<span class="pf-required"> *</span>':"")+'</'+questionTag+'><p class="pf-question-error" id="pf-question-error-'+i+'" role="alert" hidden></p>'+body+photoMarkup+'</div>';
  }
  function questionRows(fields){let prev=null,markup="";fields.forEach((f,i)=>{if(f.section!==prev){if(prev!==null)markup+="</section>";markup+='<section class="pf-question-section" data-pf-section>'+section(f.section);prev=f.section;}markup+=fieldHTML(f,i)});return markup+(prev===null?"":"</section>")}
  function clearQuestionError(q){
    q.classList.remove("pf-invalid");
    const note=q.querySelector(".pf-question-error");
    if(note){note.hidden=true;note.textContent="";}
    q.querySelectorAll('[aria-invalid="true"]').forEach(input=>{
      input.removeAttribute("aria-invalid");
      const ids=(input.getAttribute("aria-describedby")||"").split(/\s+/).filter(id=>id&&id!==note?.id);
      if(ids.length)input.setAttribute("aria-describedby",ids.join(" "));else input.removeAttribute("aria-describedby");
    });
  }
  function showQuestionError(d,err){
    const q=err.question;if(!q||!d.contains(q)||q.hidden)return false;
    d.querySelectorAll(".pf-invalid").forEach(clearQuestionError);
    const note=q.querySelector(".pf-question-error");
    note.textContent=err.message;note.hidden=false;q.classList.add("pf-invalid");
    const controls=err.control==="photo"?q.querySelectorAll("[data-pf-photo]"):q.querySelectorAll('[name="answer"]');
    controls.forEach(input=>{
      input.setAttribute("aria-invalid","true");
      input.setAttribute("aria-describedby",[...new Set((input.getAttribute("aria-describedby")||"").split(/\s+/).filter(Boolean).concat(note.id))].join(" "));
    });
    const generic=d.querySelector(".pf-error");if(generic)generic.hidden=true;
    const pane=q.closest(".pf-main");
    q.focus({preventScroll:true}); // Do not summon the mobile keyboard or move the page behind the dialog.
    if(pane)pane.scrollTop+=q.getBoundingClientRect().top-pane.getBoundingClientRect().top-12;
    return true;
  }
  function getAnswers(d,fields,validate=false){
    let answers=Object.create(null),ids=new Set(),issues=[];
    const addIssue=(q,control,message)=>issues.push(Object.assign(Error(message),{question:q,control}));
    for(const f of fields){
      const q=d.querySelector('[data-pf-field="'+CSS.escape(f.id)+'"]');if(!q)continue;
      const visible=activeValue(f,answers,ids);q.hidden=!visible;if(!visible){q.querySelectorAll('[name="answer"],[data-pf-photo]').forEach(input=>{if(input.type==="checkbox")input.checked=false;else input.value="";});continue;}ids.add(f.id);
      let val=f.type==="multi"?[...q.querySelectorAll('input[name="answer"]:checked')].map(x=>x.value):q.querySelector('[name="answer"]')?.value?.trim()||"";
      if(f.type!=="photo"&&(Array.isArray(val)?val.length:val))answers[f.id]=val;
      if(f.required&&f.type!=="photo"&&!(f.id in answers))addIssue(q,"answer","Responda: "+f.label);
      const files=q.querySelector("[data-pf-photo]")?.files;
      if(files){
        const status=q.querySelector("[data-pf-photo-status]");
        const count=files.length;
        if(status){const label=count===0?"Nenhuma foto adicionada":count===1?"1 foto selecionada":count+" fotos selecionadas";if(status.textContent!==label)status.textContent=label;}
      }
      if((f.photo_required||f.type==="photo"&&f.required)&&!files?.length)addIssue(q,"photo","Adicione a foto obrigatória: "+f.label);
      if(files?.length>f.photo_max)addIssue(q,"photo","Quantidade de fotos excedida: "+f.label);
    }
    d.querySelectorAll("[data-pf-section]").forEach(s=>s.hidden=!s.querySelector(".pf-question:not([hidden])"));
    d.querySelectorAll(".pf-invalid").forEach(q=>{
      const note=q.querySelector(".pf-question-error");
      if(!issues.some(err=>err.question===q&&err.message===note?.textContent))clearQuestionError(q);
    });
    if(validate&&issues.length)throw issues[0];
    return {answers,ids};
  }
  async function jpeg(file){
    if(!["image/jpeg","image/png","image/webp"].includes(file.type)||file.size>16000000)throw Error("Escolha uma imagem JPG, PNG ou WebP de até 16 MB.");
    const uri=await new Promise((resolve,reject)=>{const reader=new FileReader();reader.onload=()=>resolve(reader.result);reader.onerror=()=>reject(Error("Não foi possível ler a foto."));reader.readAsDataURL(file)});{
      const img=new Image();img.src=uri;await img.decode();
      if(img.naturalWidth*img.naturalHeight>50000000)throw Error("Imagem grande demais.");
      let scale=Math.min(1,1280/Math.max(img.naturalWidth,img.naturalHeight)),canvas=document.createElement("canvas");
      for(let t=0;t<6;t++){canvas.width=Math.max(1,Math.round(img.naturalWidth*scale));canvas.height=Math.max(1,Math.round(img.naturalHeight*scale));const ctx=canvas.getContext("2d");ctx.fillStyle="#fff";ctx.fillRect(0,0,canvas.width,canvas.height);ctx.drawImage(img,0,0,canvas.width,canvas.height);const data=canvas.toDataURL("image/jpeg",0.78-t*.075).split(",")[1];if(data.length<=349524)return data;scale*=.8;}
      throw Error("Não foi possível reduzir esta foto. Escolha uma imagem menor.");
    }
  }
  function setAnswer(d,f,v){const q=d.querySelector('[data-pf-field="'+CSS.escape(f.id)+'"]');if(!q)return;if(f.type==="multi")q.querySelectorAll('input[name="answer"]').forEach(x=>x.checked=Array.isArray(v)&&v.includes(x.value));else if(q.querySelector('[name="answer"]'))q.querySelector('[name="answer"]').value=String(v??"")}
  const recordContext=r=>r.service_name||r.appointment_date?'<p class="pf-record-context"><strong>Procedimento:</strong> '+h(r.service_name||"Procedimento anterior")+(r.appointment_date?' · '+day(r.appointment_date):"")+'</p>':"";
  function watchDialog(d,check){
    let running=false;const timer=setInterval(async()=>{if(!d.isConnected||!d.open){clearInterval(timer);return;}if(document.hidden||running||d.dataset.busy==="1")return;running=true;try{await check()}catch{}finally{running=false}},15000);
    d.addEventListener("close",()=>clearInterval(timer),{once:true});
  }
  function fillRecord(r,api,admin,onBack){
    const d=dialog(r.client_name?r.title+" · "+r.client_name:r.title,(admin?recordContext(r):"")+'<p class="pf-muted">'+(isCustomerForm(r.kind)?"Responda e confira antes de enviar. Depois do envio, a ficha não poderá ser alterada.":"Registre somente o que foi realizado neste atendimento.")+'</p>'+ (admin&&r.kind==="technical"?btn("Usar ficha do último atendimento",'data-pf-reuse'):"")+ '<form class="pf-form">'+questionRows(r.fields)+'</form>',btn(isCustomerForm(r.kind)?"Enviar ficha":"Salvar ficha",'data-pf-save',true)+(r.kind==="anamnesis"?btn("Reabrir ficha atualizada",'data-pf-refresh hidden'): ""));
    for(const event of ["input","change"])d.querySelector(".pf-form").addEventListener(event,()=>{getAnswers(d,r.fields);if(d.dataset.stale!=="1")d.querySelector(".pf-error").hidden=true;});getAnswers(d,r.fields);
    const use=d.querySelector("[data-pf-reuse]");if(use)use.onclick=()=>locked(d,async()=>{const a=await api("reuse",{id:r.id});for(const f of r.fields)if(Object.hasOwn(a,f.id))setAnswer(d,f,a[f.id]);getAnswers(d,r.fields);},true);
    const refreshButton=d.querySelector("[data-pf-refresh]"),saveButton=d.querySelector("[data-pf-save]");
    const stale=()=>{if(!d.isConnected)return;error(d,Error("A ficha foi atualizada ou deixou de estar disponível. Reabra a anamnese antes de enviar. Respostas não enviadas nesta tela precisarão ser revisadas."));if(refreshButton)refreshButton.hidden=false;saveButton.disabled=true;d.dataset.stale="1";};
    if(refreshButton)refreshButton.onclick=()=>{if(!confirm("Reabrir a ficha? As respostas ainda não enviadas nesta tela não serão salvas."))return;d.close();Promise.resolve(onBack()).catch(err=>console.error(err.message));};
    if(!admin&&r.kind==="anamnesis"&&Number.isInteger(r.template_revision))watchDialog(d,async()=>{if(d.dataset.stale)return;const current=await api("record_revision",{id:r.id});if(current.status!=="pending"||current.template_revision!==r.template_revision)stale();});
    saveButton.onclick=()=>{
      if(d.dataset.stale||d.dataset.busy==="1")return;
      let validated;
      try{validated=getAnswers(d,r.fields,true);}catch(err){if(!showQuestionError(d,err))error(d,err);return;}
      return locked(d,async()=>{
      const {answers,ids}=validated,photos={};let n=0;
      for(const f of r.fields){if(!ids.has(f.id))continue;const files=[...(d.querySelector('[data-pf-field="'+CSS.escape(f.id)+'"] [data-pf-photo]')?.files||[])];if(!files.length)continue;n+=files.length;if(n>10)throw Error("Até 10 fotos por ficha.");photos[f.id]=[];for(const file of files)photos[f.id].push(await jpeg(file));}
      if(isCustomerForm(r.kind)&&!confirm("Enviar e finalizar a ficha? As respostas ficarão registradas sem alterações."))return;
      try{await api("submit",{id:r.id,answers,photos,...(r.kind==="anamnesis"&&Number.isInteger(r.template_revision)?{template_revision:r.template_revision}:{})});}
      catch(err){if(r.kind==="anamnesis"&&/anamnese foi atualizada|ficha indisponível/i.test(err.message||"")){stale();return;}throw err;}
      d.close();await onBack();
      },true);
    };
    d.querySelector(".pf-form").onsubmit=ev=>{ev.preventDefault();saveButton.click();};
    return d;
  }
  function answerLabel(f,v){if(v==null)return "Não informado";if(f.type==="product")return (f.product_options||[]).find(o=>o.id===v)?.label||"Produto registrado";return Array.isArray(v)?v.join(" · "):String(v)}
  function recordView(r,api,admin,onBack){
    let prev="",a=r.answers||{},ids=new Set();const rows=r.fields.filter(f=>{if(!activeValue(f,a,ids))return false;ids.add(f.id);return f.type!=="photo"}).map(f=>{const header=prev!==f.section?section(f.section):"";prev=f.section;return header+'<div class="pf-read"><strong>'+h(f.label)+'</strong><span>'+h(answerLabel(f,a[f.id]))+'</span></div>'}).join("");
    const photoList=(r.photos||[]).map(p=>'<div class="pf-image-row"><div><strong>'+h(p.caption)+'</strong><small>'+day(p.created_at)+'</small></div>'+btn("Ver foto",'data-pf-photo-id="'+h(p.id)+'"')+'</div><div class="pf-photo-preview" data-photo-preview="'+h(p.id)+'"></div>').join("");
    const visibility=admin&&!isCustomerForm(r.kind)?'<div class="pf-visibility">'+(r.kind==="technical"?check("shared","Disponibilizar campos compartilháveis da ficha à cliente",r.shared):"")+check("photos_shared","Disponibilizar as fotos no perfil da cliente",r.photos_shared)+btn("Salvar visibilidade",'data-pf-visibility')+'<small>Textos internos, contratempos, custos e flags nunca são exibidos à cliente.</small></div>':"";
    const d=dialog(r.client_name?r.title+" · "+r.client_name:r.title,(admin?recordContext(r):"")+'<p class="pf-muted">Registrada em '+day(r.submitted_at||r.created_at)+(admin&&r.submitted_by?" · "+(r.submitted_by==="client"?"Cliente":"Gestão"):"")+'</p>'+visibility+rows+(photoList?section("Fotos")+photoList:""));
    d.querySelectorAll("[data-pf-photo-id]").forEach(b=>b.onclick=()=>locked(d,async()=>{const res=await api("photo",{id:r.id,photo_id:b.dataset.pfPhotoId});if(!/^[A-Za-z0-9+/]+={0,2}$/.test(res.base64||""))throw Error("Foto inválida.");const holder=d.querySelector('[data-photo-preview="'+CSS.escape(b.dataset.pfPhotoId)+'"]');holder.innerHTML='<img alt="Registro privado" src="data:image/jpeg;base64,'+res.base64+'">';}));
    const vis=d.querySelector("[data-pf-visibility]");if(vis)vis.onclick=()=>locked(d,async()=>{await api("visibility",{id:r.id,shared:!!d.querySelector('[name="shared"]')?.checked,photos_shared:!!d.querySelector('[name="photos_shared"]')?.checked});d.close();await onBack()});
  }
  async function loadPushStatuses(){
    try{
      const rows=await window.StudioCloud.push("client_statuses");
      if(!Array.isArray(rows))return null;
      return new Map(rows.map(x=>[String(x.client_id),Number(x.devices)>0]));
    }catch{return null}
  }
  const withPushStatus=(r,statuses)=>({...r,push_active:statuses===null?null:statuses.get(String(r.client_id))===true});
  const pushStatus=r=>'<small class="pf-push-state" data-push-active="'+(r.push_active===true?'true':'false')+'">'+(r.push_active===true?"Notificações ativas · aparelho inscrito":r.push_active===false?"Notificações não ativadas":"Status de notificações indisponível")+'</small>';
  const reminderButton=(r,attr)=>r.status==="pending"&&isCustomerForm(r.kind)?(r.push_active===true?btn("Notificar cliente",attr):btn("Copiar lembrete",'data-form-copy="true"')):"";
  const reminderDate=value=>value?new Date(value).toLocaleString("pt-BR",{timeZone:"America/Sao_Paulo"}):"";
  async function copyReminder(button){
    const text="Olá! Sua ficha está aguardando preenchimento no portal Pintart. Por favor, acesse Minha anamnese ou Minhas fichas e finalize o preenchimento. Obrigada! – Raquel";
    try{await navigator.clipboard.writeText(text);button.textContent="Lembrete copiado";}catch{prompt("Copie o lembrete para enviar pelo canal de contato autorizado:",text);}
  }
  async function sendReminder(api,r,button){
    if(!confirm("Enviar um lembrete de preenchimento somente para esta cliente?"))return;
    const statuses=await loadPushStatuses();
    if(statuses===null||statuses.get(String(r.client_id))!==true){
      button.textContent="Notificações indisponíveis";
      throw Error("Não há inscrição de notificação ativa confirmada para esta cliente. Nenhum lembrete foi disparado. Atualize a lista.");
    }
    const result=await api("remind",{id:r.id,client_id:r.client_id});
    if(result?.ok!==true)throw Error("Não foi possível registrar o lembrete.");
    const status=button.closest(".pf-directory-record,.pf-record")?.querySelector("[data-reminder-status]");
    if(status)status.textContent="Último lembrete: "+reminderDate(result.sent_at);
    button.textContent="Lembrete solicitado";
  }
  const recordRows=(rows,admin)=>(rows=rows.filter(r=>r.status!=="cancelled"),rows.length?rows.map(r=>'<div class="pf-record"><div><strong>'+h(r.title)+'</strong><small>'+day(r.submitted_at||r.created_at)+' · '+(r.status==="pending"?"Aguardando preenchimento":r.status==="cancelled"?"Cancelada":"Finalizada")+(admin&&r.kind==="technical"&&r.status==="submitted"?(r.shared?" · Compartilhada":" · Privada"):"")+'</small>'+(admin?pushStatus(r):"")+(admin&&r.status==="pending"&&isCustomerForm(r.kind)?'<small data-reminder-status role="status">'+(r.last_reminder_at?"Último lembrete: "+h(reminderDate(r.last_reminder_at)):"")+'</small>':"")+'</div>' + (r.status!=="cancelled"?btn(r.status==="pending"?"Preencher":"Consultar",'data-record-id="'+h(r.id)+'"',r.status==="pending"):"")+(admin?reminderButton(r,'data-remind-id="'+h(r.id)+'"'):"")+(admin&&r.status==="pending"&&!r.portal_publication?btn("Cancelar",'data-cancel-id="'+h(r.id)+'"'):"")+'</div>').join(""):'<p class="pf-muted">Nenhum registro.</p>');
  async function openCustomer(api,refresh=()=>{},scope="all"){
    const all=await api("list"),onlyAnamnesis=scope==="anamnesis";
    const rows=(onlyAnamnesis?all.filter(r=>r.kind==="anamnesis"):[...all]).sort((a,b)=>Number(b.status==="pending")-Number(a.status==="pending"));
    const markup=onlyAnamnesis?(rows.length?recordRows(rows,false):'<p class="pf-muted">Nenhuma anamnese disponível. Aguarde a publicação da Raquel. Para agendar, será necessário preencher e enviar a ficha.</p>'):["anamnesis","customer_form","technical","photos"].map(k=>{const a=rows.filter(r=>k==="photos"?r.photos?.length&&!isCustomerForm(r.kind):r.kind===k&&(k!=="technical"||r.shared));return (k==="technical"||k==="customer_form")&&!a.length?"":section(k==="photos"?"Histórico fotográfico":kinds[k])+recordRows(a,false)}).join("");
    const d=dialog(onlyAnamnesis?"Minha anamnese":"Minhas fichas e fotos",markup);
    {const signature=items=>JSON.stringify(items.filter(r=>!onlyAnamnesis||r.kind==="anamnesis").map(r=>[r.id,r.status,r.template_revision,r.title,r.photos?.length,r.shared]));const current=signature(all);
      watchDialog(d,async()=>{const updated=await api("list");if(d.isConnected&&d.open&&signature(updated)!==current){await refresh();if(d.isConnected)await openCustomer(api,refresh,scope);}});}

    d.querySelectorAll("[data-record-id]").forEach(b=>b.onclick=()=>{const r=rows.find(r=>r.id===b.dataset.recordId);if(!r)return;const back=async()=>{await refresh();await openCustomer(api,refresh,scope)};if(r.status==="pending")fillRecord(r,api,false,back);else recordView(r,api,false,back)});
  }
  const blankQuestion=()=>({id:"q_"+crypto.randomUUID().replaceAll("-",""),label:"",section:"Geral",type:"text",required:false,photo:false,photo_required:false,photo_max:1,photo_label:"",options:[],category:"",allow_none:false,reuse:false,client_visible:false});
  const blankModel=k=>({kind:k,title:kinds[k],service_id:"",category_id:"",fields:[blankQuestion()]});
  function editor(model,ctx,onBack){
    const draft=structuredClone(model),isTech=draft.kind==="technical",sortable=isCustomerForm(draft.kind);
    const d=dialog("Editar "+kinds[draft.kind].toLowerCase(),field("Nome do modelo",txt("title",draft.title,100))+
      field("Categoria",select("category_id",[["","Sem categoria"],...(ctx.formCategories||[]).map(c=>[c.id,c.title])],draft.category_id||""))+
      '<div class="pf-category-editor">'+btn("Criar nova categoria",'data-pf-new-category aria-expanded="false"')+'<div class="pf-category-inline" data-pf-category-inline hidden>'+field("Nome da nova categoria",txt("new_category_title","",80))+'<div class="pf-editor-actions">'+btn("Criar categoria",'data-pf-create-category',true)+btn("Cancelar",'data-pf-cancel-category')+'</div><p class="pf-muted" data-pf-category-message role="status"></p></div></div>'+
      (isTech?field("Procedimento ao qual o modelo se aplica",select("service_id",[["","Todos os procedimentos"],...ctx.services.map(s=>[s.id,s.name])],draft.service_id))+
      '<p class="pf-muted">Use um modelo próprio para cada procedimento se os produtos forem diferentes. Ao iniciar uma ficha, escolha o atendimento da cliente.</p>':"")+
      (sortable?'<p class="pf-muted pf-sort-tip">Arraste pelo ícone ao lado da pergunta para mudar a ordem.</p>':"")+(sortable?btn("Simular preenchimento",'data-pf-preview'):"")+'<p class="pf-muted">Crie caminhos distintos na ramificação de cada pergunta ou adicione uma pergunta dependente diretamente à resposta.</p><div class="pf-template-rows"></div>'+btn("Adicionar pergunta",'data-pf-add')+'<p class="pf-muted">'+(draft.kind==="anamnesis"?"Alterações salvas atualizam as anamneses pendentes automaticamente. As respostas enviadas permanecem no histórico.":"Alterações valem para as próximas fichas. As anteriores permanecem no histórico.")+'</p>',btn("Salvar modelo",'data-pf-save',true));
    const holder=d.querySelector(".pf-template-rows");
    const categorySelect=d.querySelector('[name="category_id"]'),categoryPanel=d.querySelector("[data-pf-category-inline]"),categoryToggle=d.querySelector("[data-pf-new-category]"),categoryName=d.querySelector('[name="new_category_title"]'),categoryMessage=d.querySelector("[data-pf-category-message]");
    function categoryOpen(open){categoryPanel.hidden=!open;categoryToggle.setAttribute("aria-expanded",String(open));if(open){categoryMessage.textContent="";categoryName.focus({preventScroll:true});}else{categoryName.value="";categoryToggle.focus({preventScroll:true});}}
    categoryToggle.onclick=()=>categoryOpen(categoryPanel.hidden);
    d.querySelector("[data-pf-cancel-category]").onclick=()=>categoryOpen(false);
    const categoryCreate=d.querySelector("[data-pf-create-category]");
    categoryCreate.onclick=()=>locked(d,async()=>{
      const title=categoryName.value.trim();categoryMessage.textContent="";
      if(!title){categoryMessage.textContent="Informe o nome da categoria.";return;}
      try{
        const category=await ctx.api("category_create",{title});
        if(!category?.id||!category.title)throw Error("Não foi possível confirmar a categoria.");
        if(!d.isConnected)return;
        const categories=ctx.formCategories||(ctx.formCategories=[]);
        if(!categories.some(c=>c.id===category.id))categories.push(category);
        categorySelect.innerHTML=options([["","Sem categoria"],...categories.map(c=>[c.id,c.title])],category.id);
        draft.category_id=category.id;categoryOpen(false);
      }catch(err){categoryMessage.textContent=err?.message||"Não foi possível criar a categoria.";}
    },true);
    categoryName.addEventListener("keydown",ev=>{if(ev.key==="Enter"){ev.preventDefault();categoryCreate.click()}});
    const capture=()=>{
      draft.title=d.querySelector('[name="title"]').value;draft.service_id=d.querySelector('[name="service_id"]')?.value||"";draft.category_id=d.querySelector('[name="category_id"]').value||null;
      draft.fields=[...holder.querySelectorAll(".pf-editor-row")].map((el,i)=>{
        const old=draft.fields[i],value=k=>el.querySelector('[name="'+k+'"]')?.value??"",checked=k=>!!el.querySelector('[name="'+k+'"]')?.checked;
        const type=value("type"),photo=checked("photo")||type==="photo";
        const f={...old,label:value("label"),section:value("section"),type,required:checked("required"),photo,photo_required:photo&&checked("photo_required"),photo_max:Number(value("photo_max"))||1,photo_label:value("photo_label"),options:value("options").split("\n").map(x=>x.trim()).filter(Boolean),category:value("category"),allow_none:checked("allow_none"),reuse:checked("reuse"),client_visible:checked("client_visible"),product_ids:[...el.querySelectorAll('[name="product_ids"]:checked')].map(x=>x.value)};
        delete f.when;if(value("when_field"))f.when={field:value("when_field"),equals:value("when_value")};
        return f;
      });
      for(const f of draft.fields){if(f.when&&draft.fields.find(p=>p.id===f.when.field)?.type==="multi")f.when.operator="includes";}
    };
    function syncRow(el){
      const type=el.querySelector('[name="type"]').value,photo=el.querySelector('[name="photo"]');
      if(type==="photo")photo.checked=true;
      photo.disabled=type==="photo";
      el.querySelector("[data-config-options]").hidden=!["single","multi"].includes(type);
      const product=el.querySelector("[data-config-product]");if(product)product.hidden=type!=="product";
      const share=el.querySelector("[data-config-sharing]");if(share)share.hidden=!["yesno","single","multi","product"].includes(type);
      el.querySelector("[data-config-photo]").hidden=!photo.checked;
      const mode=el.querySelector(".pf-editor-type");mode.textContent=types[type];
    }
    const render=(focus=-1,opened=null)=>{
      holder.innerHTML=draft.fields.map((f,i)=>
        '<details class="pf-editor-row" data-field-id="'+h(f.id)+'" '+( (opened?opened.has(f.id):i===focus||!f.label||focus<0&&i===0)?"open":"")+'><summary'+(sortable?' class="pf-sort-summary"':'')+'>'+(sortable?'<span class="pf-sort-caption">':"")+'<strong>'+h(f.label||"Nova pergunta")+'</strong><small class="pf-editor-type">'+h(types[f.type])+'</small>'+(sortable?'</span><button type="button" class="btn pf-sort-handle" data-pf-drag aria-label="Arrastar pergunta: '+h(f.label||"Nova pergunta")+'" title="Arrastar para reorganizar ou usar as setas do teclado" aria-keyshortcuts="ArrowUp ArrowDown"><span aria-hidden="true">⠿</span></button>':"")+'</summary><div class="pf-editor-body">'+
        field("Pergunta / título do campo",txt("label",f.label))+field("Seção",txt("section",f.section,100))+
        field("Tipo de resposta",select("type",Object.entries(types).filter(([k])=>isTech||k!=="product"),f.type))+
        check("required","Resposta obrigatória",f.required)+
        '<div data-config-options>'+field("Opções de resposta (uma por linha)",'<textarea name="options" rows="4">'+h((f.options||[]).join("\n"))+'</textarea>')+'</div>'+
        (isTech?'<div data-config-product>'+field("Categoria de estoque",select("category",[["","Todos os produtos"],...Array.from(new Set(ctx.stock.map(s=>s.cat).filter(Boolean))).map(c=>[c,c]),...(f.category&&!ctx.stock.some(s=>s.cat===f.category)?[[f.category,f.category]]:[])],f.category))+
        '<details class="pf-product-pick"><summary>Escolher produtos e marcas específicos</summary><p class="pf-muted">Se selecionar produtos, somente os marcados serão oferecidos nesta pergunta. Caso contrário, vale a categoria acima.</p>'+
        (ctx.stock.length?ctx.stock.map(s=>'<label class="pf-check"><input type="checkbox" name="product_ids" value="'+h(s.id)+'"'+((f.product_ids||[]).includes(s.id)?" checked":"")+'><span>'+h([s.name,s.brand,s.cat].filter(Boolean).join(" · "))+'</span></label>').join(""):'<p class="pf-muted">Cadastre produtos em Estoque e insumos.</p>')+'</details>'+check("allow_none","Incluir opção Nenhum",f.allow_none)+'</div>'+
        '<div data-config-sharing>'+check("reuse","Permitir reaproveitar do último atendimento",f.reuse)+check("client_visible","Campo compartilhável se a ficha for liberada",f.client_visible)+'</div>':"")+
        check("photo","Solicitar foto",f.photo||f.type==="photo")+'<div data-config-photo>'+check("photo_required","Foto obrigatória",f.photo_required)+field("Identificação da foto",txt("photo_label",f.photo_label,140))+field("Quantidade máxima de fotos",select("photo_max",[1,2,3,4,5,6],f.photo_max||1))+'</div>'+
        '<details class="pf-optional-settings pf-branch-settings" '+(f.when?"open":"")+'><summary>Ramificação da pergunta'+(f.when?" · "+h(f.when.equals||"Configurar"):" (opcional)")+'</summary>'+field("Mostrar esta pergunta de acordo com",select("when_field",branchParents(draft.fields,i,f.when?.field),f.when?.field))+'<div data-branch-answer>'+field(draft.fields.find(x=>x.id===f.when?.field)?.type==="multi"?"Quando a resposta incluir":"Quando a resposta for",branchValueHTML(draft.fields.find(x=>x.id===f.when?.field),f.when?.equals))+'</div><small class="pf-muted">A pergunta e suas obrigatoriedades só aparecem no caminho escolhido.</small></details>'+
        '<div class="pf-branch-add" data-branch-add '+(branchChoices(f)===null?"hidden":"")+'>'+field("Criar nova pergunta se a resposta for",select("new_branch_value",[["","Selecione…"],...(branchChoices(f)||[])],""))+btn("Adicionar pergunta dependente",'data-add-branch')+'</div>'+
        '<div class="pf-editor-actions">'+(sortable?"":btn("Subir",'data-move="-1" '+(i===0?'disabled':'') )+btn("Descer",'data-move="1" '+(i===draft.fields.length-1?'disabled':'')))+btn("Adicionar outra pergunta neste caminho",'data-copy-branch '+(f.when?"":"hidden"))+btn("Excluir pergunta",'data-remove')+'</div></div></details>').join("");
      holder.querySelectorAll(".pf-editor-row").forEach(syncRow);
    };
    render();
    // Pointer Events keep the grip usable with a mouse, pen or touch. Only the
    // grip intercepts touch gestures; the rest of the dialog still scrolls.
    let drag=null;
    if(sortable){
      const pane=d.querySelector(".pf-main");
      const rows=()=>[...holder.querySelectorAll(":scope > .pf-editor-row")];
      function place(y){
        const row=drag.row,bounds=pane.getBoundingClientRect();
        y=Math.max(bounds.top+1,Math.min(bounds.bottom-1,y));
        const before=rows().filter(r=>r!==row).find(r=>{
          const box=r.getBoundingClientRect();return y<box.top+box.height/2;
        })||null;
        if(before!==row.nextElementSibling)holder.insertBefore(row,before);
      }
      function tick(){
        if(!drag?.active||!d.isConnected)return;
        const b=pane.getBoundingClientRect(),edge=52;
        let delta=0;
        if(drag.y<b.top+edge)delta=-Math.min(18,Math.ceil((b.top+edge-drag.y)*.35));
        else if(drag.y>b.bottom-edge)delta=Math.min(18,Math.ceil((drag.y-b.bottom+edge)*.35));
        if(delta){const previous=pane.scrollTop;pane.scrollTop+=delta;if(pane.scrollTop!==previous)place(drag.y)}
        drag.frame=requestAnimationFrame(tick);
      }
      function finish(accept){
        if(!drag)return;
        const current=drag;drag=null;
        cancelAnimationFrame(current.frame);
        if(holder.hasPointerCapture(current.pointerId))holder.releasePointerCapture(current.pointerId);
        if(!current.active)return;
        holder.classList.remove("pf-sorting");
        if(!d.isConnected)return;
        const byId=new Map(draft.fields.map(f=>[f.id,f])),ordered=rows().map(r=>byId.get(r.dataset.fieldId));
        const valid=ordered.length===draft.fields.length&&ordered.every(Boolean)&&!ordered.some((f,i)=>f.when&&!ordered.slice(0,i).some(p=>p.id===f.when.field));
        if(accept&&valid)draft.fields=ordered;
        render(-1,current.opened);
        if(accept&&!valid)error(d,Error("Mantenha a pergunta de condição antes dos campos que dependem dela."));
        else holder.querySelector('[data-field-id="'+CSS.escape(current.row.dataset.fieldId)+'"] > summary')?.scrollIntoView({block:"nearest"});
      }
      holder.addEventListener("pointerdown",ev=>{
        const handle=ev.target.closest("[data-pf-drag]");
        if(!handle||handle.disabled||!ev.isPrimary||ev.button!==0||drag||d.dataset.busy==="1")return;
        ev.preventDefault();
        drag={row:handle.closest(".pf-editor-row"),pointerId:ev.pointerId,x:ev.clientX,y:ev.clientY,active:false,frame:0};
        holder.setPointerCapture(ev.pointerId);
      });
      holder.addEventListener("pointermove",ev=>{
        if(!drag||ev.pointerId!==drag.pointerId)return;
        ev.preventDefault();
        if(!drag.active){
          if(Math.hypot(ev.clientX-drag.x,ev.clientY-drag.y)<6)return;
          capture();
          drag.opened=new Set(rows().filter(r=>r.open).map(r=>r.dataset.fieldId));
          const top=drag.row.querySelector("summary").getBoundingClientRect().top;
          holder.classList.add("pf-sorting");drag.row.classList.add("pf-dragging");
          rows().forEach(r=>r.open=false);
          pane.scrollTop+=drag.row.querySelector("summary").getBoundingClientRect().top-top;
          drag.active=true;drag.y=ev.clientY;drag.frame=requestAnimationFrame(tick);
        }
        drag.y=ev.clientY;place(drag.y);
      });
      holder.addEventListener("pointerup",ev=>{if(drag&&ev.pointerId===drag.pointerId){if(drag.active)place(ev.clientY);finish(true)}});
      holder.addEventListener("pointercancel",ev=>{if(drag&&ev.pointerId===drag.pointerId)finish(false)});
      holder.addEventListener("lostpointercapture",ev=>{if(drag&&ev.pointerId===drag.pointerId)finish(false)});
      holder.addEventListener("click",ev=>{if(ev.target.closest("[data-pf-drag]")){ev.preventDefault();ev.stopPropagation()}},true);
      holder.addEventListener("keydown",ev=>{
        const handle=ev.target.closest("[data-pf-drag]");
        if(!handle||drag||handle.disabled||!["ArrowUp","ArrowDown"].includes(ev.key))return;
        ev.preventDefault();ev.stopPropagation();
        const id=handle.closest(".pf-editor-row").dataset.fieldId;
        const opened=new Set(rows().filter(r=>r.open).map(r=>r.dataset.fieldId));
        capture();
        const i=draft.fields.findIndex(f=>f.id===id),j=i+(ev.key==="ArrowUp"?-1:1);
        if(j<0||j>=draft.fields.length)return;
        const ordered=[...draft.fields];[ordered[i],ordered[j]]=[ordered[j],ordered[i]];
        if(ordered.some((f,k)=>f.when&&!ordered.slice(0,k).some(p=>p.id===f.when.field)))return error(d,Error("Mantenha a pergunta de condição antes dos campos que dependem dela."));
        draft.fields=ordered;render(-1,opened);
        const moved=holder.querySelector('[data-field-id="'+CSS.escape(id)+'"] [data-pf-drag]');
        moved?.focus({preventScroll:true});moved?.scrollIntoView({block:"nearest"});
      });
      d.addEventListener("keydown",ev=>{if(drag&&ev.key==="Escape"){ev.preventDefault();ev.stopPropagation();finish(false)}},true);
      d.addEventListener("close",()=>{if(drag){cancelAnimationFrame(drag.frame);drag=null}});
    }
    holder.addEventListener("change",ev=>{
      const el=ev.target.closest(".pf-editor-row");if(!el)return;syncRow(el);
      if(ev.target.name==="new_branch_value")return;
      if(ev.target.name==="when_field"){const answer=el.querySelector('[name="when_value"]');if(answer)answer.value="";}
      capture();
      holder.querySelectorAll(".pf-editor-row").forEach((row,i)=>{
        const f=draft.fields[i],p=draft.fields.find(x=>x.id===f.when?.field),parent=row.querySelector('[name="when_field"]'),answer=row.querySelector("[data-branch-answer]");
        parent.innerHTML=options(branchParents(draft.fields,i,f.when?.field),f.when?.field);
        answer.innerHTML=field(p?.type==="multi"?"Quando a resposta incluir":"Quando a resposta for",branchValueHTML(p,f.when?.equals));
        const add=row.querySelector("[data-branch-add]"),choice=add.querySelector('[name="new_branch_value"]'),selected=choice.value,choices=branchChoices(f);
        add.hidden=choices===null;choice.innerHTML=options([["","Selecione…"],...(choices||[])],selected);
        row.querySelector("[data-copy-branch]").hidden=!f.when;
        row.querySelector(".pf-branch-settings>summary").textContent="Ramificação da pergunta"+(f.when?" · "+(f.when.equals||"Configurar"):" (opcional)");
        row.querySelector("summary strong").textContent=f.label||"Nova pergunta";
      });
    });
    holder.onclick=ev=>{
      const b=ev.target.closest("button");if(!b||b.disabled||drag?.active)return;const el=b.closest(".pf-editor-row");if(!el)return;
      const i=[...holder.children].indexOf(el);capture();
      if(b.hasAttribute("data-add-branch")||b.hasAttribute("data-copy-branch")){
        if(draft.fields.length>=70)return error(d,Error("Até 70 perguntas."));
        const source=draft.fields[i],choice=el.querySelector('[name="new_branch_value"]')?.value;
        if(b.hasAttribute("data-copy-branch")&&!source.when)return error(d,Error("Configure a ramificação primeiro."));
        if(b.hasAttribute("data-add-branch")&&(!choice||!branchChoices(source)?.includes(choice)))return error(d,Error("Selecione a resposta que vai abrir o novo caminho."));
        const f={...blankQuestion(),section:source.section,when:b.hasAttribute("data-copy-branch")?structuredClone(source.when):{field:source.id,equals:choice,...(source.type==="multi"?{operator:"includes"}:{})}};
        const opened=new Set([...holder.querySelectorAll(".pf-editor-row[open]")].map(r=>r.dataset.fieldId));opened.add(f.id);
        draft.fields.splice(i+1,0,f);render(i+1,opened);holder.children[i+1].scrollIntoView({block:"nearest"});holder.children[i+1].querySelector('[name="label"]').focus();
      }else if(b.hasAttribute("data-remove")){
        if(draft.fields.length<=1)return error(d,Error("Mantenha pelo menos uma pergunta."));
        const removed=draft.fields[i];if(draft.fields.some(f=>f.when?.field===removed.id))return error(d,Error("Retire a condição que depende desta pergunta antes de excluí-la."));
        draft.fields.splice(i,1);render(Math.min(i,draft.fields.length-1));
      }else if(b.dataset.move){
        const j=i+Number(b.dataset.move);if(j>=0&&j<draft.fields.length){
          [draft.fields[i],draft.fields[j]]=[draft.fields[j],draft.fields[i]];
          if(draft.fields.some((f,k)=>f.when&&!draft.fields.slice(0,k).some(p=>p.id===f.when.field))){
            [draft.fields[i],draft.fields[j]]=[draft.fields[j],draft.fields[i]];
            return error(d,Error("Mantenha a pergunta de condição antes dos campos que dependem dela."));
          }
          render(j);
        }
      }
    };
    d.querySelector("[data-pf-add]").onclick=()=>{if(drag?.active)return;capture();if(draft.fields.length>=70)return error(d,Error("Até 70 perguntas."));draft.fields.push(blankQuestion());render(draft.fields.length-1);holder.lastElementChild.scrollIntoView({block:"nearest"})};
    function validateDraft(){
      const previous=[];
      for(const f of draft.fields){
        if(!f.label.trim()||!f.section.trim())throw Error("Preencha a pergunta e a seção de cada campo.");
        if(["single","multi"].includes(f.type)){
          if(!f.options.length)throw Error("Adicione opções em "+f.label);
          if(f.options.length>100||f.options.some(x=>x.length>150))throw Error("Em "+f.label+", use até 100 opções, com até 150 caracteres cada.");
          if(new Set(f.options).size!==f.options.length)throw Error("Remova as opções repetidas em "+f.label+".");
        }
        if(!["single","multi"].includes(f.type))f.options=[];
        if(f.type!=="product"){delete f.product_ids;delete f.category;delete f.allow_none;}
        if(!["yesno","single","multi","product"].includes(f.type)){f.client_visible=false;f.reuse=false;}
        validateBranch(f,previous);
        previous.push(f);
      }
    }
    const previewButton=d.querySelector("[data-pf-preview]");if(previewButton)previewButton.onclick=()=>{
      if(drag?.active)return;
      try{
        capture();validateDraft();
        const fields=structuredClone(draft.fields),p=document.createElement("dialog");p.className="pintart-forms-dialog pf-preview-dialog";p.setAttribute("aria-label","Simulação do preenchimento");
        p.innerHTML='<div class="pf-shell"><header><h2>Prévia da ficha</h2>'+btn("Fechar",'data-preview-close')+'</header><div class="pf-main"><p class="pf-muted">Teste as respostas de cada caminho. Nada será enviado ou salvo.</p><div class="pf-form">'+questionRows(fields)+'</div><p data-preview-status role="status" class="pf-muted"></p></div><footer>'+btn("Recomeçar",'data-preview-reset')+btn("Testar conclusão",'data-preview-check',true)+'</footer></div>';
        document.body.append(p);p.addEventListener("close",()=>p.remove());p.querySelector('[data-preview-close]').onclick=()=>p.close();
        const status=p.querySelector("[data-preview-status]"),form=p.querySelector(".pf-form"),refresh=()=>{const {ids}=getAnswers(form,fields);status.textContent=ids.size+" pergunta(s) neste caminho.";};
        for(const event of ["input","change"])form.addEventListener(event,refresh);
        p.querySelector('[data-preview-reset]').onclick=()=>{form.querySelectorAll('input,select,textarea').forEach(x=>{if(x.type==="checkbox")x.checked=false;else x.value="";});refresh();};
        p.querySelector('[data-preview-check]').onclick=()=>{try{getAnswers(form,fields,true);status.textContent="Caminho completo. Nenhuma resposta foi enviada.";status.scrollIntoView({block:"nearest"});}catch(err){status.textContent=err.message;if(!showQuestionError(p,err))status.scrollIntoView({block:"nearest"});}};
        refresh();p.showModal();
      }catch(err){error(d,err);}
    };
    d.querySelector("[data-pf-save]").onclick=()=>locked(d,async()=>{
      if(drag?.active)return;capture();validateDraft();
      await ctx.api("template_save",draft);d.close();await onBack();
    },true);
  }
  function templateList(rows,ctx){
    const groups=["anamnesis","customer_form","technical","photos"];
    return groups.map(k=>'<section class="pf-model-group"><div class="pf-group-heading"><h3>'+h(kinds[k])+'</h3>'+btn("Novo modelo",'data-new-kind="'+k+'"')+'</div>'+
      (rows.filter(x=>x.kind===k).map(t=>'<article class="pf-record"><div><strong>'+h(t.title)+'</strong><small>'+t.fields.length+' campos · versão '+t.revision+(t.category_id?' · '+h((ctx.formCategories||[]).find(c=>c.id===t.category_id)?.title||"Categoria"):"")+
      (t.kind==="anamnesis"?' · '+(t.portal_published_at?"Publicada no portal":"Não publicada"):"")+(t.kind==="technical"?' · '+h(t.service_id?ctx.services.find(s=>s.id===t.service_id)?.name||"Procedimento arquivado":"Todos os procedimentos"):"")+'</small></div><div class="pf-record-actions">'+
      btn("Editar",'data-template="'+h(t.id)+'"')+(t.kind==="anamnesis"?btn(t.portal_published_at?"Retirar publicação":"Publicar para clientes",'data-publication-template="'+h(t.id)+'"',!t.portal_published_at):"")+btn("Duplicar",'data-copy-template="'+h(t.id)+'"')+(t.portal_published_at?"":btn("Arquivar",'data-archive-template="'+h(t.id)+'"')+(t.can_delete===true?btn("Excluir",'data-delete-template="'+h(t.id)+'"'):""))+'</div></article>').join("")||'<p class="pf-muted">Nenhum modelo.</p>')+'</section>').join("");
  }
  function duplicateModel(t){return {kind:t.kind,title:t.title.slice(0,87)+" (cópia)",service_id:t.service_id||"",category_id:t.category_id||"",fields:structuredClone(t.fields)};}
  function bindTemplates(target,rows,ctx,refresh,modal=null){
    target.querySelectorAll("[data-template]").forEach(b=>b.onclick=()=>editor(rows.find(r=>r.id===b.dataset.template),ctx,refresh));
    target.querySelectorAll("[data-publication-template]").forEach(b=>b.onclick=()=>locked(target,async()=>{
      const t=rows.find(r=>r.id===b.dataset.publicationTemplate);if(!t||t.kind!=="anamnesis")return;
      const published=!t.portal_published_at;
      if(!confirm(published?"Publicar esta anamnese para as clientes que ainda não preencheram? Após o envio, poderão agendar.":"Retirar a publicação? Clientes sem anamnese preenchida continuarão sem poder agendar até que uma ficha esteja disponível."))return;
      await ctx.api("template_publish",{id:t.id,revision:t.revision,published});modal?.close();await refresh();
    }));
    target.querySelectorAll("[data-copy-template]").forEach(b=>b.onclick=()=>editor(duplicateModel(rows.find(r=>r.id===b.dataset.copyTemplate)),ctx,refresh));
    target.querySelectorAll("[data-new-kind]").forEach(b=>b.onclick=()=>editor({...blankModel(b.dataset.newKind),category_id:ctx.defaultCategory||""},ctx,refresh));
    target.querySelectorAll("[data-delete-template]").forEach(b=>b.onclick=()=>locked(target,async()=>{
      const t=rows.find(r=>r.id===b.dataset.deleteTemplate);if(!t||t.can_delete!==true||t.portal_published_at)return;
      if(!confirm("Excluir definitivamente o modelo “"+t.title+"”? Só modelos sem fichas ou históricos vinculados podem ser excluídos."))return;
      await ctx.api("template_delete",{id:t.id,revision:t.revision});modal?.close();await refresh();
    }));
    target.querySelectorAll("[data-archive-template]").forEach(b=>b.onclick=()=>locked(target,async()=>{if(!confirm("Arquivar o modelo? As fichas anteriores serão mantidas."))return;const t=rows.find(r=>r.id===b.dataset.archiveTemplate);await ctx.api("template_archive",{id:t.id,revision:t.revision});modal?.close();await refresh()}));
  }
  async function templates(ctx){
    const rows=await ctx.api("templates"),categories=await ctx.api("categories"),scope={...ctx,formCategories:categories};const d=dialog("Modelos de fichas",btn("Nova categoria",'data-new-category')+templateList(rows,scope));
    d.querySelector("[data-new-category]").onclick=()=>newCategory(ctx,()=>templates(ctx)).catch(err=>error(d,err));
    bindTemplates(d,rows,scope,()=>templates(ctx),d);
  }
  function withContext(r,ctx,cid){
    const a=ctx.appointments.find(a=>a.id===r.appointment_id);
    return {...r,client_name:ctx.clients.find(c=>c.id===cid)?.name,service_name:ctx.services.find(s=>s.id===r.service_id||s.id===a?.service)?.name,appointment_date:a?.date};
  }
  function eligibleAppointments(ctx,cid,t){
    return ctx.appointments.filter(a=>a.client===cid&&["Confirmado","Concluído"].includes(a.status)&&(!t?.service_id||t.service_id===a.service)).sort((a,b)=>(b.date+b.time).localeCompare(a.date+a.time));
  }
  function appointmentOptions(ctx,cid,t,selected=""){
    const list=eligibleAppointments(ctx,cid,t);
    return options([["","Selecione o atendimento"],...list.map(a=>[a.id,day(a.date)+" · "+a.time+" · "+(ctx.services.find(s=>s.id===a.service)?.name||"Procedimento")])],selected);
  }
  async function adminClient(ctx,cid,appointmentId=""){
    const api=(action,args={})=>ctx.api(action,{...args,client_id:cid}),raw=await api("list"),models=await ctx.api("templates"),statuses=await loadPushStatuses(),rows=raw.map(r=>withPushStatus({...r,client_id:cid},statuses));
    const client=ctx.clients.find(c=>c.id===cid);if(!client)throw Error("Cliente indisponível.");
    const initial=ctx.appointments.find(a=>a.id===appointmentId);
    const chosen=(initial?models.find(t=>t.kind==="technical"&&t.service_id===initial.service):null)||models.find(t=>t.kind===(appointmentId?"technical":"anamnesis")&&!t.service_id)||models[0];
    const latest=rows.find(r=>r.kind==="anamnesis"&&r.status==="submitted"),pending=rows.some(r=>r.kind==="anamnesis"&&r.status==="pending");let due="";
    if(latest){const local=new Intl.DateTimeFormat("sv-SE",{timeZone:"America/Sao_Paulo"}).format(new Date(latest.submitted_at)),[y,m,dd]=local.split("-").map(Number),target=new Date(Date.UTC(y,m-1+6,1)),last=new Date(Date.UTC(target.getUTCFullYear(),target.getUTCMonth()+1,0)).getUTCDate();target.setUTCDate(Math.min(dd,last));due=day(target.toISOString().slice(0,10))}
    const d=dialog("Fichas · "+client.name,'<p class="pf-muted">'+(pending?"Anamnese aguardando preenchimento":latest?"Última anamnese: "+day(latest.submitted_at)+" · renovação: "+due:"Nenhuma anamnese preenchida")+'</p><div class="pf-create">'+field("Modelo",select("template_id",models.map(t=>[t.id,kinds[t.kind]+" · "+t.title]),chosen?.id))+'<div data-pf-booking-requirement>'+bookingRequirement(chosen?.kind)+'</div>'+field("Atendimento / procedimento",select("appointment_id",[["","Selecione o atendimento"]],""))+btn("Enviar / iniciar ficha",'data-create',true)+btn("Modelos de fichas",'data-models')+'</div>'+section("Solicitações em aberto")+'<p class="pf-muted">Ainda não integram o histórico da cliente.</p>'+recordRows(rows.filter(r=>r.status==="pending"),true)+section("Histórico de fichas finalizadas")+Object.keys(kinds).map(k=>section(kinds[k])+recordRows(rows.filter(r=>r.kind===k&&r.status==="submitted"),true)).join(""));
    const template=d.querySelector('[name="template_id"]'),appointment=d.querySelector('[name="appointment_id"]'),create=d.querySelector("[data-create]");
    function sync(selected=appointment.value){const t=models.find(t=>t.id===template.value);appointment.closest("label").hidden=isCustomerForm(t?.kind);const gate=d.querySelector("[data-pf-booking-requirement]");gate.hidden=!isCustomerForm(t?.kind);if(gate.hidden)gate.querySelector("input").checked=false;gate.querySelector("span").textContent=bookingLabel(t?.kind);appointment.innerHTML=appointmentOptions(ctx,cid,t,selected);create.textContent=isCustomerForm(t?.kind)?"Solicitar preenchimento à cliente":"Iniciar ficha";}
    template.onchange=()=>sync();sync(appointmentId);
    create.onclick=()=>locked(d,async()=>{const t=models.find(t=>t.id===template.value);if(!t)throw Error("Crie um modelo primeiro.");if(isCustomerForm(t.kind)&&!confirm("Solicitar o preenchimento desta ficha à cliente?"))return;if(!isCustomerForm(t.kind)&&!appointment.value)throw Error("Selecione um atendimento compatível.");const r=await api("create",{template_id:template.value,appointment_id:appointment.value,require_before_booking:isCustomerForm(t.kind)&&d.querySelector('[name="require_before_booking"]').checked});d.close();if(isCustomerForm(t.kind))await adminClient(ctx,cid);else fillRecord(withContext(r,ctx,cid),api,true,()=>adminClient(ctx,cid));});
    d.querySelector("[data-models]").onclick=()=>templates(ctx).catch(err=>error(d,err));
    d.querySelectorAll("[data-record-id]").forEach(b=>b.onclick=()=>{const r=withContext(rows.find(r=>r.id===b.dataset.recordId),ctx,cid),back=()=>adminClient(ctx,cid);if(r.status==="pending")fillRecord(r,api,true,back);else recordView(r,api,true,back)});
    d.querySelectorAll("[data-form-copy]").forEach(b=>b.onclick=()=>copyReminder(b));
    d.querySelectorAll("[data-remind-id]").forEach(b=>b.onclick=()=>locked(d,()=>sendReminder(api,{id:b.dataset.remindId,client_id:cid},b)));
    d.querySelectorAll("[data-cancel-id]").forEach(b=>b.onclick=()=>locked(d,async()=>{if(!confirm("Cancelar a ficha pendente?"))return;await api("cancel",{id:b.dataset.cancelId});d.close();await adminClient(ctx,cid)}));
  }
  const deskTabs={anamnesis:"Anamneses",customer_form:"Outras fichas",technical:"Fichas técnicas",photos:"Fotos",models:"Modelos de fichas"};
  const deskStatus={pending:"Aguardando preenchimento",submitted:"Finalizada"};
  const initialDesk=()=>({kind:"anamnesis",search:"",status:"pending",category_id:"",offset:0});
  const categoryOptions=(categories)=>[["","Todas"],["uncategorized","Sem categoria"],...categories.map(c=>[c.id,c.title])];
  const categoryMatches=(row,cat)=>!cat||(cat==="uncategorized"?!row.category_id:row.category_id===cat);
  let deskState=initialDesk(),deskQueue=Promise.resolve();
  function resetDesk(){deskState=initialDesk();}
  function directoryRows(data){
    const visible=data.records.filter(r=>r.status!=="cancelled");
    return visible.length?visible.map(r=>'<article class="pf-directory-record"><div class="pf-directory-identity"><strong>'+h(r.client_name)+'</strong><div>'+h(r.title)+'</div><small>'+h([r.category_title,r.service_name].filter(Boolean).join(" · "))+(r.appointment_date?" · Atendimento em "+day(r.appointment_date):"")+'</small><small>Registrada em '+day(r.submitted_at||r.created_at)+' · Versão '+h(r.template_revision)+'</small>'+pushStatus(r)+(r.status==="pending"&&isCustomerForm(r.kind)?'<small data-reminder-status role="status">'+(r.last_reminder_at?'Último lembrete: '+h(reminderDate(r.last_reminder_at)):"")+'</small>':"")+'</div><div class="pf-directory-status"><span class="pf-status pf-status-'+h(r.status)+'">'+h(deskStatus[r.status])+'</span>'+(r.kind==="technical"&&r.status==="submitted"?'<small>'+(r.shared?"Compartilhada":"Privada")+'</small>':"")+'</div><div class="pf-directory-actions">'+
      (r.status!=="cancelled"?btn(r.status==="pending"?"Preencher":r.kind==="photos"?"Consultar fotos":"Consultar respostas",'data-directory-open="'+h(r.id)+'" data-client-id="'+h(r.client_id)+'"'):"")+
      reminderButton(r,'data-directory-remind="'+h(r.id)+'" data-client-id="'+h(r.client_id)+'"')+
      (r.status==="pending"&&!r.portal_publication?btn("Cancelar",'data-directory-cancel="'+h(r.id)+'" data-client-id="'+h(r.client_id)+'"'):"")+
      '</div></article>').join(""):'<p class="pf-muted pf-directory-empty">Nenhuma ficha encontrada.</p>';
  }
  function newRecordTitle(kind){return kind==="anamnesis"?"Solicitar anamnese":kind==="customer_form"?"Solicitar ficha":kind==="technical"?"Nova ficha técnica":"Novo registro fotográfico"}
  async function startNew(ctx,kind,onChanged){
    const models=(await ctx.api("templates")).filter(t=>t.kind===kind);
    const clients=[...ctx.clients].sort((a,b)=>String(a.name).localeCompare(String(b.name),"pt-BR"));
    const d=dialog(newRecordTitle(kind),
      (!models.length?'<p class="pf-muted">Crie um modelo na área Modelos de fichas antes de continuar.</p>':"")+
      field("Cliente",select("client_id",[["","Selecione a cliente"],...clients.map(c=>[c.id,c.name])],""))+
      field("Modelo",select("template_id",models.map(t=>[t.id,t.title+(t.service_id?" · "+(ctx.services.find(s=>s.id===t.service_id)?.name||"Procedimento específico"):"")]),models[0]?.id))+
      (!isCustomerForm(kind)?field("Atendimento / procedimento",select("appointment_id",[["","Selecione a cliente primeiro"]],"")):bookingRequirement(kind)),
      btn(isCustomerForm(kind)?"Enviar solicitação":"Iniciar ficha",'data-desk-create '+(!models.length?'disabled':''),true));
    const client=d.querySelector('[name="client_id"]'),model=d.querySelector('[name="template_id"]'),appointment=d.querySelector('[name="appointment_id"]');
    function sync(){if(appointment)appointment.innerHTML=appointmentOptions(ctx,client.value,models.find(t=>t.id===model.value),appointment.value);}
    client.onchange=sync;model.onchange=sync;
    d.querySelector("[data-desk-create]").onclick=()=>locked(d,async()=>{
      const cid=client.value;if(!clients.some(c=>c.id===cid))throw Error("Selecione a cliente.");
      const t=models.find(t=>t.id===model.value);if(!t)throw Error("Selecione um modelo.");
      if(!isCustomerForm(kind)&&!appointment.value)throw Error("Selecione um atendimento compatível.");
      if(isCustomerForm(kind)&&!confirm("Enviar uma nova ficha para preenchimento por "+clients.find(c=>c.id===cid).name+"?"))return;
      const api=(action,args={})=>ctx.api(action,{...args,client_id:cid}),r=await api("create",{template_id:t.id,appointment_id:appointment?.value||"",require_before_booking:isCustomerForm(kind)&&d.querySelector('[name="require_before_booking"]').checked});
      d.close();
      if(isCustomerForm(kind))await onChanged();
      else {await onChanged();fillRecord(withContext(r,ctx,cid),api,true,onChanged);}
    });
  }
  async function firstBookingSetting(ctx){
    return templates(ctx);
  }
  async function newCategory(ctx,onCreated){
    const d=dialog("Nova categoria",field("Nome da categoria",txt("title","",80)),btn("Criar categoria",'data-category-save',true));
    d.querySelector("[data-category-save]").onclick=()=>locked(d,async()=>{
      const title=d.querySelector('[name="title"]').value.trim();
      if(!title)throw Error("Informe o nome da categoria.");
      const category=await ctx.api("category_create",{title});d.close();await onCreated(category);
    });
  }
  function mountDesk(root,ctx){
    if(!root)return;
    let generation=0;
    root.innerHTML='<nav class="pf-desk-nav" aria-label="Seções de fichas">'+Object.entries(deskTabs).map(([k,l])=>btn(l,'data-desk-tab="'+k+'" aria-pressed="'+(deskState.kind===k)+'"',deskState.kind===k)).join("")+btn("Nova categoria",'data-desk-new-category')+'</nav><div class="pf-desk-body card panel"></div>';
    const body=root.querySelector(".pf-desk-body");
    const current=()=>root.isConnected;
    const refresh=async()=>{
      if(!current())return;
      const mine=++generation,kind=deskState.kind,query={kind,search:deskState.search,status:deskState.status,category_id:deskState.category_id,offset:deskState.offset};
      root.querySelectorAll("[data-desk-tab]").forEach(b=>{const on=b.dataset.deskTab===kind;b.setAttribute("aria-pressed",String(on));b.classList.toggle("primary",on)});
      if(kind==="models")body.innerHTML='<h2>Modelos de fichas</h2>'+field("Categoria",select("model_category",[["","Todas"]],""))+'<p class="pf-muted">Publique a anamnese para as clientes. Alterações no modelo atualizam as anamneses pendentes; fichas já enviadas permanecem no histórico.</p><div data-desk-results role="status">Carregando modelos…</div><p class="pf-error" role="alert" hidden></p>';
      else body.innerHTML='<div class="pf-desk-heading"><h2>'+h(deskTabs[kind])+'</h2><div class="pf-desk-actions">'+(kind==="anamnesis"?btn("Anamneses respondidas",'data-desk-answered aria-pressed="'+(deskState.status==="submitted")+'"',deskState.status==="submitted")+btn("Publicar anamnese",'data-desk-first-booking')+btn("Renovação de anamneses",'data-desk-due'):"")+btn(newRecordTitle(kind),'data-desk-new',true)+'</div></div><form class="pf-desk-filters">'+
        field("Buscar cliente, ficha ou serviço",'<input type="search" name="search" maxlength="120" value="'+h(deskState.search)+'" placeholder="Nome ou procedimento">')+
        field("Situação",select("status",Object.entries(deskStatus),deskState.status))+field("Categoria",select("category_id",[["","Todas"]],""))+'<button class="btn" type="submit">Buscar</button></form><div data-desk-results role="status">Carregando fichas…</div><p class="pf-error" role="alert" hidden></p>';
      const result=body.querySelector("[data-desk-results]");
      const filterForm=body.querySelector(".pf-desk-filters");
      if(filterForm)filterForm.onsubmit=ev=>{ev.preventDefault();deskState.search=filterForm.elements.search.value.trim();deskState.status=filterForm.elements.status.value;deskState.category_id=filterForm.elements.category_id.value;deskState.offset=0;void refresh()};
      const newButton=body.querySelector("[data-desk-new]");if(newButton)newButton.onclick=()=>locked(body,()=>startNew(ctx,kind,refresh));
      const answeredButton=body.querySelector("[data-desk-answered]");if(answeredButton)answeredButton.onclick=()=>{deskState.status="submitted";deskState.offset=0;deskState.search="";deskState.category_id="";void refresh()};
      const firstButton=body.querySelector("[data-desk-first-booking]");if(firstButton)firstButton.onclick=()=>locked(body,()=>firstBookingSetting(ctx));
      const dueButton=body.querySelector("[data-desk-due]");if(dueButton)dueButton.onclick=()=>locked(body,()=>due(ctx));
      const request=async()=>{
        if(!current()||generation!==mine)return;
        try{
          const categories=await ctx.api("categories");
          if(!current()||generation!==mine)return;
          const categorySelect=body.querySelector(kind==="models"?'[name="model_category"]':'[name="category_id"]');
          if(categorySelect){categorySelect.innerHTML=options(categoryOptions(categories),deskState.category_id);categorySelect.onchange=()=>{deskState.category_id=categorySelect.value;if(filterForm){deskState.search=filterForm.elements.search.value.trim();deskState.status=filterForm.elements.status.value;}deskState.offset=0;void refresh()};}
          const scope={...ctx,formCategories:categories,defaultCategory:deskState.category_id==="uncategorized"?"":deskState.category_id};
          const data=await ctx.api(kind==="models"?"templates":"directory",kind==="models"?{}:query);
          if(!current()||generation!==mine)return;
          result.removeAttribute("role");
          if(kind==="models"){
            if(!Array.isArray(data))throw Error("Não foi possível consultar os modelos.");
            result.innerHTML=templateList(data.filter(t=>categoryMatches(t,query.category_id)),scope);bindTemplates(body,data,scope,refresh);return;
          }
          if(!Array.isArray(data?.records)||!Number.isFinite(data.total)||!Number.isFinite(data.limit))throw Error("Não foi possível consultar as fichas.");
          if(data.total>0&&query.offset>=data.total){deskState.offset=Math.max(0,Math.floor((data.total-1)/data.limit)*data.limit);void refresh();return}
          const statuses=await loadPushStatuses();if(!current()||generation!==mine)return;
          const visibleData={...data,records:data.records.map(r=>withPushStatus(r,statuses))};
          result.innerHTML='<div class="pf-directory-list">'+directoryRows(visibleData)+'</div><div class="pf-directory-pager"><span class="pf-muted">'+(data.total?query.offset+1+"–"+Math.min(data.total,query.offset+data.records.length)+" de "+data.total:"0 fichas")+'</span><div class="pf-desk-actions">'+
            (query.offset>0?btn("Anterior",'data-page-offset="'+Math.max(0,query.offset-data.limit)+'"'):"")+
            (query.offset+data.limit<data.total?btn("Próxima",'data-page-offset="'+(query.offset+data.limit)+'"'):"")+'</div></div>';
          result.querySelectorAll("[data-page-offset]").forEach(b=>b.onclick=()=>{deskState.offset=Number(b.dataset.pageOffset);void refresh()});
          result.querySelectorAll("[data-directory-open]").forEach(b=>b.onclick=()=>locked(body,async()=>{
            const cid=b.dataset.clientId,r=await ctx.api("directory_record",{id:b.dataset.directoryOpen,client_id:cid}),api=(action,args={})=>ctx.api(action,{...args,client_id:cid});
            if(!current())return;
            if(r.status==="pending")fillRecord(r,api,true,refresh);else if(r.status==="submitted")recordView(r,api,true,refresh);else await refresh();
          }));
          result.querySelectorAll("[data-form-copy]").forEach(b=>b.onclick=()=>copyReminder(b));
          result.querySelectorAll("[data-directory-remind]").forEach(b=>b.onclick=()=>locked(body,()=>sendReminder(ctx.api,{id:b.dataset.directoryRemind,client_id:b.dataset.clientId},b)));
          result.querySelectorAll("[data-directory-cancel]").forEach(b=>b.onclick=()=>locked(body,async()=>{if(!confirm("Cancelar esta ficha pendente?"))return;await ctx.api("cancel",{id:b.dataset.directoryCancel,client_id:b.dataset.clientId});await refresh()}));
        }catch(err){if(current()&&generation===mine){result.innerHTML=btn("Tentar novamente",'data-desk-retry');result.querySelector("button").onclick=refresh;error(body,err);}}
      };
      // Prevent simultaneous calls to the single administrative cloud gateway when quickly switching tabs.
      deskQueue=deskQueue.catch(()=>{}).then(request);await deskQueue;
    };
    root.querySelectorAll("[data-desk-tab]").forEach(b=>b.onclick=()=>{deskState={...initialDesk(),kind:b.dataset.deskTab,status:["technical","photos"].includes(b.dataset.deskTab)?"submitted":"pending"};void refresh()});
    root.querySelector("[data-desk-new-category]").onclick=()=>locked(body,()=>newCategory(ctx,async category=>{deskState={...initialDesk(),kind:"models",category_id:category.id};await refresh()}));
    void refresh();
  }
  async function due(ctx){
    const rows=await ctx.api("due");const d=dialog("Renovação de anamneses",rows.length?rows.map(r=>'<div class="pf-record"><div><strong>'+h(r.client_name)+'</strong><small>Renovação desde '+day(r.due_on)+'</small></div>'+btn("Abrir cliente",'data-renew="'+h(r.client_id)+'"')+'</div>').join(""):'<p class="pf-muted">Nenhuma anamnese com renovação pendente.</p>');
    d.querySelectorAll("[data-renew]").forEach(b=>b.onclick=()=>adminClient(ctx,b.dataset.renew).catch(err=>error(d,err)));
  }
  window.PintartForms=Object.freeze({openCustomer,adminClient,templates,due,mountDesk,resetDesk,close:()=>document.querySelector("#pintart-forms-dialog")?.close()});
})();


