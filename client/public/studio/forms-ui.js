"use strict";
(() => {
  const esc=x=>String(x??"").replace(/[&<>"']/g,c=>({"&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;"}[c]));
  const h=esc, day=x=>x?new Date(x.length===10?x+"T12:00:00":x).toLocaleDateString("pt-BR",{timeZone:"America/Sao_Paulo"}):"—";
  const types={yesno:"Sim ou não",single:"Seleção única",multi:"Seleção múltipla",text:"Texto livre",product:"Produto do estoque",photo:"Somente foto"};
  const kinds={anamnesis:"Anamnese",technical:"Ficha técnica",photos:"Fotos"};
  const activeValue=(f,a,ids)=>!f.when||(ids.has(f.when.field)&&a[f.when.field]===f.when.equals);
  function dialog(title,markup,actions=""){
    document.querySelector("#pintart-forms-dialog")?.remove();
    const d=document.createElement("dialog");d.id="pintart-forms-dialog";d.className="pintart-forms-dialog";d.setAttribute("aria-labelledby","pintart-forms-title");
    d.innerHTML='<div class="pf-shell"><header><h2 id="pintart-forms-title">'+h(title)+'</h2><button type="button" class="btn pf-close" aria-label="Fechar">×</button></header><div class="pf-main">'+markup+'<p class="pf-error" role="alert" hidden></p></div><footer>'+actions+'<button type="button" class="btn pf-back">Fechar</button></footer></div>';
    document.body.append(d);d.addEventListener("close",()=>d.remove());d.querySelector(".pf-close").onclick=d.querySelector(".pf-back").onclick=()=>d.close();d.showModal();return d;
  }
  const error=(d,err)=>{if(!d.isConnected)return;const p=d.querySelector(".pf-error");p.hidden=false;p.textContent=err?.message||"Não foi possível concluir.";p.scrollIntoView({block:"nearest"});};
  async function locked(d,fn){if(d.dataset.busy==="1")return;d.dataset.busy="1";let buttons=[...d.querySelectorAll("button")].filter(b=>!b.disabled);buttons.forEach(b=>b.disabled=true);try{await fn()}catch(err){error(d,err)}finally{if(d.isConnected){buttons.forEach(b=>b.disabled=false);delete d.dataset.busy}}}
  const btn=(label,attr="",primary=false)=>'<button type="button" class="btn '+(primary?"primary":"")+'" '+attr+'>'+h(label)+'</button>';
  const options=(arr,value)=>arr.map(o=>{const [v,l]=Array.isArray(o)?o:[o,o];return '<option value="'+h(v)+'"'+(String(v)===String(value??"")?" selected":"")+'>'+h(l)+'</option>'}).join("");
  const check=(name,label,on)=>'<label class="pf-check"><input type="checkbox" name="'+h(name)+'"'+(on?" checked":"")+'><span>'+h(label)+'</span></label>';
  const field=(label,content)=>'<label class="pf-label"><span>'+h(label)+'</span>'+content+'</label>';
  const txt=(name,val="",max=150)=>'<input type="text" name="'+h(name)+'" maxlength="'+max+'" value="'+h(val)+'">';
  const select=(name,arr,val)=>'<select name="'+h(name)+'">'+options(arr,val)+'</select>';
  const section=(t)=>'<h3 class="pf-section">'+h(t)+'</h3>';
  function fieldHTML(f,i){
    const id="pf-answer-"+i, name=h(f.id);let body="";
    if(f.type==="text")body='<textarea name="answer" id="'+id+'" maxlength="3000" rows="3"></textarea>';
    if(f.type==="yesno"||f.type==="single"||f.type==="product"){
      const choices=f.type==="yesno"?["Sim","Não"]:f.type==="product"?(f.product_options||[]).map(x=>[x.id,x.label]):f.options;
      body='<select name="answer" id="'+id+'">'+options([["","Selecione…"],...choices],"")+'</select>'+(f.type==="product"&&!choices.length?'<small>Cadastre ou vincule produtos ao modelo.</small>':"");
    }
    if(f.type==="multi")body='<div class="pf-options">'+f.options.map((o,j)=>'<label class="pf-check"><input type="checkbox" name="answer" value="'+h(o)+'"><span>'+h(o)+'</span></label>').join("")+'</div>';
    const photo=f.photo||f.type==="photo",required=f.required||f.photo_required;
    return '<div class="pf-question" data-pf-field="'+name+'"><div class="pf-question-label">'+h(f.label)+(required?'<span class="pf-required"> *</span>':"")+'</div>'+body+(photo?'<label class="pf-label pf-photo-input"><span>'+h(f.photo_label||"Adicionar foto")+(f.photo_required||f.type==="photo"&&f.required?" *":"")+'</span><input type="file" accept="image/jpeg,image/png,image/webp" '+(f.photo_max>1?"multiple":"")+' data-pf-photo><small>Até '+f.photo_max+' foto(s) · compressão automática</small></label>':"")+'</div>';
  }
  function questionRows(fields){let prev="";return fields.map((f,i)=>{const header=f.section!==prev?section(f.section):"";prev=f.section;return header+fieldHTML(f,i)}).join("")}
  function getAnswers(d,fields,validate=false){
    let answers={},ids=new Set();
    for(const f of fields){
      const q=d.querySelector('[data-pf-field="'+CSS.escape(f.id)+'"]');if(!q)continue;
      const visible=activeValue(f,answers,ids);q.hidden=!visible;if(!visible)continue;ids.add(f.id);
      let val=f.type==="multi"?[...q.querySelectorAll('input[name="answer"]:checked')].map(x=>x.value):q.querySelector('[name="answer"]')?.value?.trim()||"";
      if(f.type!=="photo"&&(Array.isArray(val)?val.length:val))answers[f.id]=val;
      if(validate&&f.required&&f.type!=="photo"&&!(f.id in answers))throw Error("Responda: "+f.label);
      const files=q.querySelector("[data-pf-photo]")?.files;
      if(validate&&((f.photo_required)||(f.type==="photo"&&f.required))&&!files?.length)throw Error("Adicione a foto obrigatória: "+f.label);
      if(validate&&files?.length>f.photo_max)throw Error("Quantidade de fotos excedida: "+f.label);
    }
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
  function fillRecord(r,api,admin,onBack){
    const d=dialog(r.title,'<p class="pf-muted">'+(r.kind==="anamnesis"?"Responda e confira antes de enviar. Depois do envio, a ficha não poderá ser alterada.":"Registre somente o que foi realizado neste atendimento.")+'</p>'+ (admin&&r.kind==="technical"?btn("Usar ficha do último atendimento",'data-pf-reuse'):"")+ '<form class="pf-form">'+questionRows(r.fields)+'</form>',btn(r.kind==="anamnesis"?"Enviar ficha":"Salvar ficha",'data-pf-save',true));
    d.querySelector(".pf-form").addEventListener("change",()=>getAnswers(d,r.fields));getAnswers(d,r.fields);
    const use=d.querySelector("[data-pf-reuse]");if(use)use.onclick=()=>locked(d,async()=>{const a=await api("reuse",{id:r.id});for(const f of r.fields)if(Object.hasOwn(a,f.id))setAnswer(d,f,a[f.id]);getAnswers(d,r.fields);});
    d.querySelector("[data-pf-save]").onclick=()=>locked(d,async()=>{
      const {answers,ids}=getAnswers(d,r.fields,true),photos={};let n=0;
      for(const f of r.fields){if(!ids.has(f.id))continue;const files=[...(d.querySelector('[data-pf-field="'+CSS.escape(f.id)+'"] [data-pf-photo]')?.files||[])];if(!files.length)continue;n+=files.length;if(n>10)throw Error("Até 10 fotos por ficha.");photos[f.id]=[];for(const file of files)photos[f.id].push(await jpeg(file));}
      if(r.kind==="anamnesis"&&!confirm("Enviar e finalizar a ficha? As respostas ficarão registradas sem alterações."))return;
      await api("submit",{id:r.id,answers,photos});d.close();await onBack();
    });
    return d;
  }
  function answerLabel(f,v){if(v==null)return "Não informado";if(f.type==="product")return (f.product_options||[]).find(o=>o.id===v)?.label||"Produto registrado";return Array.isArray(v)?v.join(" · "):String(v)}
  function recordView(r,api,admin,onBack){
    let prev="",a=r.answers||{},ids=new Set();const rows=r.fields.filter(f=>{if(!activeValue(f,a,ids))return false;ids.add(f.id);return f.type!=="photo"}).map(f=>{const header=prev!==f.section?section(f.section):"";prev=f.section;return header+'<div class="pf-read"><strong>'+h(f.label)+'</strong><span>'+h(answerLabel(f,a[f.id]))+'</span></div>'}).join("");
    const photoList=(r.photos||[]).map(p=>'<div class="pf-image-row"><div><strong>'+h(p.caption)+'</strong><small>'+day(p.created_at)+'</small></div>'+btn("Ver foto",'data-pf-photo-id="'+h(p.id)+'"')+'</div><div class="pf-photo-preview" data-photo-preview="'+h(p.id)+'"></div>').join("");
    const visibility=admin&&r.kind!=="anamnesis"?'<div class="pf-visibility">'+(r.kind==="technical"?check("shared","Disponibilizar campos compartilháveis da ficha à cliente",r.shared):"")+check("photos_shared","Disponibilizar as fotos no perfil da cliente",r.photos_shared)+btn("Salvar visibilidade",'data-pf-visibility')+'<small>Textos internos, contratempos, custos e flags nunca são exibidos à cliente.</small></div>':"";
    const d=dialog(r.title,'<p class="pf-muted">Registrada em '+day(r.submitted_at||r.created_at)+(admin&&r.submitted_by?" · "+(r.submitted_by==="client"?"Cliente":"Gestão"):"")+'</p>'+visibility+rows+(photoList?section("Fotos")+photoList:""));
    d.querySelectorAll("[data-pf-photo-id]").forEach(b=>b.onclick=()=>locked(d,async()=>{const res=await api("photo",{id:r.id,photo_id:b.dataset.pfPhotoId});if(!/^[A-Za-z0-9+/]+={0,2}$/.test(res.base64||""))throw Error("Foto inválida.");const holder=d.querySelector('[data-photo-preview="'+CSS.escape(b.dataset.pfPhotoId)+'"]');holder.innerHTML='<img alt="Registro privado" src="data:image/jpeg;base64,'+res.base64+'">';}));
    const vis=d.querySelector("[data-pf-visibility]");if(vis)vis.onclick=()=>locked(d,async()=>{await api("visibility",{id:r.id,shared:!!d.querySelector('[name="shared"]')?.checked,photos_shared:!!d.querySelector('[name="photos_shared"]')?.checked});d.close();await onBack()});
  }
  const recordRows=(rows,admin)=>rows.length?rows.map(r=>'<div class="pf-record"><div><strong>'+h(r.title)+'</strong><small>'+day(r.submitted_at||r.created_at)+' · '+(r.status==="pending"?"Aguardando preenchimento":r.status==="cancelled"?"Cancelada":"Finalizada")+(admin&&r.kind==="technical"&&r.status==="submitted"?(r.shared?" · Compartilhada":" · Privada"):"")+'</small></div>'+ (r.status!=="cancelled"?btn(r.status==="pending"?"Preencher":"Consultar",'data-record-id="'+h(r.id)+'"',r.status==="pending"):"")+(admin&&r.status==="pending"?btn("Cancelar",'data-cancel-id="'+h(r.id)+'"'):"")+'</div>').join(""):'<p class="pf-muted">Nenhum registro.</p>';
  async function openCustomer(api,refresh=()=>{}){
    const rows=await api("list");const d=dialog("Anamnese e fotos",["anamnesis","technical","photos"].map(k=>{const a=rows.filter(r=>k==="photos"?r.photos?.length&&r.kind!=="anamnesis":r.kind===k&&(k!=="technical"||r.shared));return k==="technical"&&!a.length?"":section(k==="photos"?"Histórico fotográfico":kinds[k])+recordRows(a,false)}).join(""));
    d.querySelectorAll("[data-record-id]").forEach(b=>b.onclick=()=>{const r=rows.find(r=>r.id===b.dataset.recordId);if(!r)return;const back=async()=>{await refresh();await openCustomer(api,refresh)};if(r.status==="pending")fillRecord(r,api,false,back);else recordView(r,api,false,back)});
  }
  const blankQuestion=()=>({id:"q_"+crypto.randomUUID().replaceAll("-",""),label:"",section:"Geral",type:"text",required:false,photo:false,photo_required:false,photo_max:1,photo_label:"",options:[],category:"",allow_none:false,reuse:false,client_visible:false});
  const blankModel=k=>({kind:k,title:kinds[k],service_id:"",fields:[blankQuestion()]});
  function editor(model,ctx,onBack){
    const draft=structuredClone(model),isTech=draft.kind==="technical";
    const d=dialog("Editar modelo",field("Nome do modelo",txt("title",draft.title,100))+(isTech?field("Procedimento",select("service_id",[["","Todos os procedimentos"],...ctx.services.map(s=>[s.id,s.name])],draft.service_id)):"")+'<div class="pf-template-rows"></div>'+btn("Adicionar pergunta",'data-pf-add')+'<p class="pf-muted">Alterações afetam apenas fichas futuras.</p>',btn("Salvar modelo",'data-pf-save',true));
    const holder=d.querySelector(".pf-template-rows");
    const capture=()=>{draft.title=d.querySelector('[name="title"]').value;draft.service_id=d.querySelector('[name="service_id"]')?.value||"";const fields=[...holder.querySelectorAll(".pf-editor-row")];draft.fields=fields.map((el,i)=>{const old=draft.fields[i],value=k=>el.querySelector('[name="'+k+'"]')?.value??"",checked=k=>!!el.querySelector('[name="'+k+'"]')?.checked;const f={...old,label:value("label"),section:value("section"),type:value("type"),required:checked("required"),photo:checked("photo")||value("type")==="photo",photo_required:checked("photo_required"),photo_max:Number(value("photo_max"))||1,photo_label:value("photo_label"),options:value("options").split("\n").map(x=>x.trim()).filter(Boolean),category:value("category"),allow_none:checked("allow_none"),reuse:checked("reuse"),client_visible:checked("client_visible"),product_ids:[...el.querySelectorAll('[name="product_ids"]:checked')].map(x=>x.value)};delete f.when;if(value("when_field")&&value("when_value"))f.when={field:value("when_field"),equals:value("when_value")};if(!f.photo)f.photo_required=false;return f});};
    const render=()=>{holder.innerHTML=draft.fields.map((f,i)=>'<details class="pf-editor-row" '+(!f.label||i===draft.fields.length-1?"open":"")+'><summary><strong>'+h(f.label||"Nova pergunta")+'</strong><small>'+h(types[f.type])+'</small></summary><div class="pf-editor-body">'+field("Pergunta",txt("label",f.label))+field("Seção",txt("section",f.section,100))+field("Tipo de resposta",select("type",Object.entries(types).filter(([k])=>isTech||k!=="product"),f.type))+check("required","Resposta obrigatória",f.required)+field("Opções (uma por linha)",'<textarea name="options" rows="3">'+h((f.options||[]).join("\n"))+'</textarea>')+(isTech?field("Categoria de estoque",select("category",[["","Todos os produtos"],...Array.from(new Set(ctx.stock.map(s=>s.cat).filter(Boolean))).map(c=>[c,c]),...(f.category&&!ctx.stock.some(s=>s.cat===f.category)?[[f.category,f.category]]:[])],f.category))+ '<details class="pf-product-pick"><summary>Vincular produtos específicos (opcional)</summary>'+ctx.stock.map(s=>'<label class="pf-check"><input type="checkbox" name="product_ids" value="'+h(s.id)+'"'+((f.product_ids||[]).includes(s.id)?" checked":"")+'><span>'+h([s.name,s.brand,s.cat].filter(Boolean).join(" · "))+'</span></label>').join("")+'</details>'+check("allow_none","Incluir opção Nenhum",f.allow_none)+check("reuse","Permitir reaproveitar do último atendimento",f.reuse)+check("client_visible","Campo compartilhável se a ficha for liberada (somente seleções)",f.client_visible):"")+check("photo","Solicitar foto",f.photo||f.type==="photo")+check("photo_required","Foto obrigatória",f.photo_required)+field("Identificação da foto",txt("photo_label",f.photo_label,140))+field("Quantidade máxima de fotos",select("photo_max",[1,2,3,4,5,6],f.photo_max||1))+field("Mostrar somente se a pergunta anterior for",select("when_field",[["","Sempre mostrar"],...draft.fields.slice(0,i).map(x=>[x.id,x.label||"Pergunta anterior"])],f.when?.field))+field("Resposta necessária para mostrar",txt("when_value",f.when?.equals||""))+'<div class="pf-editor-actions">'+btn("↑",'data-move="-1"')+btn("↓",'data-move="1"')+btn("Excluir",'data-remove')+'</div></div></details>').join("");};
    render();
    holder.onclick=ev=>{const b=ev.target.closest("button");if(!b)return;const el=b.closest(".pf-editor-row");if(!el)return;const i=[...holder.children].indexOf(el);capture();if(b.hasAttribute("data-remove")){if(draft.fields.length<=1)return error(d,Error("Mantenha pelo menos uma pergunta."));draft.fields.splice(i,1);}else if(b.dataset.move){const j=i+Number(b.dataset.move);if(j>=0&&j<draft.fields.length)[draft.fields[i],draft.fields[j]]=[draft.fields[j],draft.fields[i]];}render()};
    d.querySelector("[data-pf-add]").onclick=()=>{capture();if(draft.fields.length>=70)return error(d,Error("Até 70 perguntas."));draft.fields.push(blankQuestion());render();holder.lastElementChild.scrollIntoView({block:"nearest"})};
    d.querySelector("[data-pf-save]").onclick=()=>locked(d,async()=>{capture();for(const f of draft.fields){if(!f.label.trim()||!f.section.trim())throw Error("Preencha a pergunta e a seção de cada campo.");if(["single","multi"].includes(f.type)&&!f.options.length)throw Error("Adicione opções em "+f.label);if(!["single","multi"].includes(f.type))f.options=[];if(f.type!=="product"){delete f.product_ids;delete f.category;delete f.allow_none;}}await ctx.api("template_save",draft);d.close();await onBack()});
  }
  async function templates(ctx){
    const rows=await ctx.api("templates");const d=dialog("Modelos de fichas",['anamnesis','technical','photos'].map(k=>section(kinds[k])+rows.filter(x=>x.kind===k).map(t=>'<div class="pf-record"><div><strong>'+h(t.title)+'</strong><small>'+t.fields.length+' campos · versão '+t.revision+'</small></div>'+btn("Editar",'data-template="'+h(t.id)+'"')+btn("Arquivar",'data-archive-template="'+h(t.id)+'"')+'</div>').join("")+btn("Novo modelo",'data-new-kind="'+k+'"')).join(""));
    d.querySelectorAll("[data-template]").forEach(b=>b.onclick=()=>editor(rows.find(r=>r.id===b.dataset.template),ctx,()=>templates(ctx)));
    d.querySelectorAll("[data-new-kind]").forEach(b=>b.onclick=()=>editor(blankModel(b.dataset.newKind),ctx,()=>templates(ctx)));
    d.querySelectorAll("[data-archive-template]").forEach(b=>b.onclick=()=>locked(d,async()=>{if(!confirm("Arquivar o modelo? As fichas anteriores serão mantidas."))return;const t=rows.find(r=>r.id===b.dataset.archiveTemplate);await ctx.api("template_archive",{id:t.id,revision:t.revision});d.close();await templates(ctx)}));
  }
  async function adminClient(ctx,cid,appointmentId=""){
    const api=(action,args={})=>ctx.api(action,{...args,client_id:cid}),rows=await api("list"),models=await ctx.api("templates");
    const client=ctx.clients.find(c=>c.id===cid);if(!client)throw Error("Cliente indisponível.");
    const ap=ctx.appointments.filter(a=>a.client===cid&&["Confirmado","Concluído"].includes(a.status)).sort((a,b)=>(b.date+b.time).localeCompare(a.date+a.time));
    const latest=rows.find(r=>r.kind==="anamnesis"&&r.status==="submitted"),pending=rows.some(r=>r.kind==="anamnesis"&&r.status==="pending");let due="";if(latest){const local=new Intl.DateTimeFormat("sv-SE",{timeZone:"America/Sao_Paulo"}).format(new Date(latest.submitted_at)),[y,m,dd]=local.split("-").map(Number),target=new Date(Date.UTC(y,m-1+6,1)),last=new Date(Date.UTC(target.getUTCFullYear(),target.getUTCMonth()+1,0)).getUTCDate();target.setUTCDate(Math.min(dd,last));due=day(target.toISOString().slice(0,10))}
    const d=dialog("Fichas · "+client.name,'<p class="pf-muted">'+(pending?"Anamnese aguardando preenchimento":latest?"Última anamnese: "+day(latest.submitted_at)+" · renovação: "+due:"Nenhuma anamnese preenchida")+'</p><div class="pf-create">'+field("Modelo",select("template_id",models.map(t=>[t.id,kinds[t.kind]+" · "+t.title]),models.find(t=>t.kind=== (appointmentId?"technical":"anamnesis"))?.id))+field("Atendimento",select("appointment_id",[["","Selecione o atendimento"],...ap.map(a=>[a.id,day(a.date)+" · "+a.time+" · "+(ctx.services.find(s=>s.id===a.service)?.name||"Serviço")])],appointmentId))+btn("Enviar / iniciar ficha",'data-create',true)+btn("Modelos de fichas",'data-models')+'</div>'+Object.keys(kinds).map(k=>section(kinds[k])+recordRows(rows.filter(r=>r.kind===k),true)).join(""));
    const template=d.querySelector('[name="template_id"]'), appointment=d.querySelector('[name="appointment_id"]'), create=d.querySelector("[data-create]");
    function sync(){const t=models.find(t=>t.id===template.value);appointment.closest("label").hidden=t?.kind==="anamnesis";create.textContent=t?.kind==="anamnesis"?"Solicitar preenchimento à cliente":"Iniciar ficha";}
    template.onchange=sync;sync();
    create.onclick=()=>locked(d,async()=>{const t=models.find(t=>t.id===template.value);if(!t)throw Error("Crie um modelo primeiro.");if(t.kind==="anamnesis"&&!confirm("Solicitar o preenchimento de uma nova anamnese a esta cliente?"))return;if(t.kind!=="anamnesis"&&!appointment.value)throw Error("Selecione um atendimento.");const r=await api("create",{template_id:template.value,appointment_id:appointment.value});d.close();if(t.kind==="anamnesis")await adminClient(ctx,cid);else fillRecord(r,api,true,()=>adminClient(ctx,cid));});
    d.querySelector("[data-models]").onclick=()=>templates(ctx).catch(err=>error(d,err));
    d.querySelectorAll("[data-record-id]").forEach(b=>b.onclick=()=>{const r=rows.find(r=>r.id===b.dataset.recordId),back=()=>adminClient(ctx,cid);if(r.status==="pending")fillRecord(r,api,true,back);else recordView(r,api,true,back)});
    d.querySelectorAll("[data-cancel-id]").forEach(b=>b.onclick=()=>locked(d,async()=>{if(!confirm("Cancelar a ficha pendente?"))return;await api("cancel",{id:b.dataset.cancelId});d.close();await adminClient(ctx,cid)}));
  }
  async function due(ctx){
    const rows=await ctx.api("due");const d=dialog("Renovação de anamneses",rows.length?rows.map(r=>'<div class="pf-record"><div><strong>'+h(r.client_name)+'</strong><small>Renovação desde '+day(r.due_on)+'</small></div>'+btn("Abrir cliente",'data-renew="'+h(r.client_id)+'"')+'</div>').join(""):'<p class="pf-muted">Nenhuma anamnese com renovação pendente.</p>');
    d.querySelectorAll("[data-renew]").forEach(b=>b.onclick=()=>adminClient(ctx,b.dataset.renew).catch(err=>error(d,err)));
  }
  window.PintartForms=Object.freeze({openCustomer,adminClient,templates,due,close:()=>document.querySelector("#pintart-forms-dialog")?.close()});
})();
