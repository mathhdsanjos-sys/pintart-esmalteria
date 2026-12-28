"use strict";
(function(root,factory){
  const rules=factory();
  if(typeof module==="object"&&module.exports) module.exports=rules;
  else {root.StudioRules=Object.freeze(rules);root.PintartAddons=Object.freeze(rules.addonRules);}
})(typeof window!=="undefined"?window:globalThis,function(){
  const Addons=(()=>{
 const LIMIT=10, conflictMessage="Você já escolheu serviço para as 10 unhas. Qual quer substituir?";
 const mode=a=>a?.billingMode??a?.billing_mode??"unit";
 // Limits are stored in nails (legacy format); management edits billable units.
 const nameKey=a=>String(a?.name||"").normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase();
 const repairName=a=>/\b(?:reposi\w*|repar\w*|quebrad\w*|cantos?|cantinhos?|descolad\w*|roid\w*)\b/.test(nameKey(a));
 const application=a=>a?.applicationKind??a?.application_kind??(repairName(a)?"repair":"decoration");
 const shared=a=>mode(a)!=="block"&&(typeof a?.shared_nails==="boolean"?a.shared_nails:application(a)!=="repair"&&(a?.applicationKind==="decoration"||a?.application_kind==="decoration"||a?.billingMode!=null||a?.billing_mode!=null||/decor|francesinha|nail art/.test(nameKey(a))||a?.sharedNails===true));
 const configMax=a=>mode(a)==="block"?1:mode(a)==="pair"?5:shared(a)||(/\breposi\w*/.test(nameKey(a))&&!/\b(?:cantos?|cantinhos?)\b/.test(nameKey(a)))?10:20;
 const limitLabel=a=>mode(a)==="pair"?"Máximo de pares por atendimento":"Quantidade máxima por atendimento";
 const limitHint=a=>mode(a)==="pair"?"1 par = 2 unhas. 5 pares = 10 unhas.":mode(a)==="block"?"Valor e tempo para as 10 unhas.":shared(a)?"As decorações somadas podem ocupar até 10 unhas.":"Limite independente dos adicionais de decoração.";
 function storedLimit(a,value){if(mode(a)==="block")return 1;const n=Number(value),max=configMax(a);if(!Number.isInteger(n)||n<1||n>max)throw Error(mode(a)==="pair"?"Informe de 1 a 5 pares (até 10 unhas).":"Informe um limite de 1 a "+max+".");return mode(a)==="pair"?2*n:n}
 function convertLimit(value,from,to){const n=Number(value)||1;const nails=from==="pair"?n*2:from==="block"?10:n;return Math.max(1,Math.min(configMax(to),Math.floor(nails/(mode(to)==="pair"?2:1))))}

 const maxNails=a=>Math.min(20,Math.max(1,Number(a?.addonMax??a?.max_qty)||1));
 const maxBills=a=>mode(a)==="block"?1:Math.floor(Math.min(maxNails(a)/(mode(a)==="pair"?2:1),configMax(a)));
 const displayed=(a,q)=>mode(a)==="pair"?Number(q)*2:mode(a)==="block"?(q?10:0):Number(q);
 const billLabel=a=>mode(a)==="block"?"":mode(a)==="pair"?" por par":" por unidade";
 const choices=a=>Array.from({length:maxBills(a)+1},(_,qty)=>({qty,label:mode(a)==="block"?(qty?"Incluído":"Não incluir"):String(displayed(a,qty))}));
 const selected=(row,a)=>({id:row.id,qty:Number(row.qty),...(mode(a)!=="unit"||a?.billingMode||a?.billing_mode?{billingMode:mode(a)}:{})});
 function validRow(a,row){return !!a&&Number.isInteger(row?.qty)&&row.qty>=1&&row.qty<=maxBills(a)&&mode(row)===mode(a)}
 function count(options,rows){return rows.reduce((n,r)=>{const a=options.find(x=>x.id===r.id);return n+(a&&shared(a)?displayed(a,r.qty):0)},0)}
 function validate(options,rows){const ids=new Set();for(const r of rows){const a=options.find(x=>x.id===r.id);if(!validRow(a,r)||ids.has(r.id))throw Error("Adicional incompatível, quantidade excedida ou tipo de cobrança alterado. Revise a seleção.");ids.add(r.id)}if(count(options,rows)>LIMIT)throw Error(conflictMessage);return true}
 function assertConfig(a){const m=mode(a),n=Number(a.addonMax??a.max_qty??1);if(!["unit","pair","block"].includes(m)||!Number.isInteger(n)||n<1||n>20||m==="pair"&&(n<2||n>10||n%2!==0)||m==="unit"&&n>configMax(a)||m==="block"&&(n!==1||a.sharedNails===true||a.shared_nails===true))throw Error("Informe um limite válido: 1 a 5 pares (2 a 10 unhas), unidades de 1 a 20 (até 10 no grupo) e bloco fechado sem quantidade.");return true}
 return {LIMIT,conflictMessage,mode,application,shared,configMax,limitLabel,limitHint,storedLimit,convertLimit,maxNails,maxBills,displayed,billLabel,choices,selected,validRow,count,validate,assertConfig};
  })();
  const activeStatuses=new Set(["Pendente","Confirmado","Concluído"]);
  const terminalStatuses=new Set(["Concluído","Cancelado","No show"]);
  const methods=["Pix","Cartão","Dinheiro","Transferência"];
  const clone=value=>JSON.parse(JSON.stringify(value));
  const roundMoney=value=>Math.round((Number(value)+Number.EPSILON)*100)/100;
  const quantity=value=>Math.round(Number(value)*1e6)/1e6;
  function number(value,label,min=0,max=Number.MAX_SAFE_INTEGER,integer=false){
    if(value===null||value===undefined||String(value).trim()==="")throw Error(label+" é obrigatório.");
    const n=Number(value);
    if(!Number.isFinite(n)||n<min||n>max||(integer&&!Number.isInteger(n)))throw Error(label+" inválido.");
    return n;
  }
  function serviceDuration(value,isAddon=false){return number(value,isAddon?"Duração do adicional":"Duração",isAddon?1:5,1440,true);}
  function isDate(value){
    if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}$/.test(value))return false;
    const d=new Date(value+"T00:00:00Z");return !Number.isNaN(d.valueOf())&&d.toISOString().slice(0,10)===value;
  }
  // A date-only value is preserved; instants are converted to the studio's calendar.
  function clientRegistrationDate(c,historyDate){
    for(const value of [c?.registeredAt,historyDate]){
      if(isDate(value))return value;
      if(typeof value!=="string"||!/^\d{4}-\d{2}-\d{2}T/.test(value)||!/(?:Z|[+-]\d{2}:?\d{2})$/i.test(value))continue;
      const d=new Date(value);if(!Number.isNaN(d.valueOf()))return new Intl.DateTimeFormat("sv-SE",{timeZone:"America/Sao_Paulo"}).format(d);
    }
    return "";
  }
  function clientBirthdayMonthDay(c){
    const date=String(c?.birth||"");if(isDate(date))return date.slice(5);
    return /^\d{2}-\d{2}$/.test(date)&&isDate("2000-"+date)?date:"";
  }
  function clientDirectoryGroups(clients,asOf,nextMaintenance,registrationDates=new Map()){
    const month=String(asOf).slice(0,7),monthNumber=month.slice(5,7);
    const byName=(a,b)=>String(a.client.name||"").localeCompare(String(b.client.name||""),"pt-BR",{sensitivity:"base"})||String(a.client.id).localeCompare(String(b.client.id));
    const all=clients.filter(c=>!c.archivedAt&&!c.deletedAt).map(client=>({
      client,birthday:clientBirthdayMonthDay(client),registered:clientRegistrationDate(client,registrationDates.get(client.id)),maintenance:nextMaintenance(client)||""
    })).sort(byName);
    const active=all.filter(r=>r.client.clientActive!==false);
    return {all,active,birthdays:all.filter(r=>r.birthday.slice(0,2)===monthNumber).sort((a,b)=>a.birthday.localeCompare(b.birthday)||byName(a,b)),
      new:all.filter(r=>r.registered.slice(0,7)===month&&r.registered<=asOf).sort((a,b)=>b.registered.localeCompare(a.registered)||byName(a,b)),
      overdue:active.filter(r=>isDate(r.maintenance)&&r.maintenance<asOf).sort((a,b)=>a.maintenance.localeCompare(b.maintenance)||byName(a,b)),
      unknownRegistration:all.filter(r=>!r.registered).length};
  }
  function minutes(value){
    if(typeof value!=="string"||!/^([01]\d|2[0-3]):[0-5]\d$/.test(value))throw Error("Horário inválido.");
    const [h,m]=value.split(":").map(Number);return h*60+m;
  }
  function effectivePrice(state,service,date){
    const applicable=(state.revisions||[]).filter(r=>r.service===service.id&&isDate(r.date)&&r.date<=date).sort((a,b)=>b.date.localeCompare(a.date));
    return roundMoney(number(applicable[0]?.price??service.price,"Preço"));
  }
  function parseRecipe(text,stock){
    const quantities=new Map();
    if(!String(text||"").trim())return [];
    for(const item of String(text).split(",")){
      const parts=item.trim().split(":");
      if(parts.length!==2)throw Error("Use ID:quantidade na ficha técnica.");
      const pid=parts[0].trim(),p=stock.find(s=>s.id===pid);
      if(!p)throw Error("Insumo inexistente na ficha técnica: "+pid);
      const q=number(parts[1].trim(),"Quantidade de "+p.name,0.000001);
      quantities.set(pid,quantity((quantities.get(pid)||0)+q));
    }
    return [...quantities].map(([pid,q])=>({pid,q}));
  }
  // Deterministic private note interpretation; only unambiguous, named procedures.
  const noteText=v=>String(v??"").normalize("NFD").replace(/[\u0300-\u036f]/g,"").toLowerCase().trim();
  function noteExtraMinutes(notes, serviceName){
    const target=noteText(serviceName),found=new Set();
    if(!target)return 0;
    for(const part of noteText(notes).split(/[\n;]+/)){
      if(/\b(?:nao|sem)\b/.test(part))continue;
      const match=part.match(/(?:^|\s)(\d{1,3})\s*(?:minutos?|mins?|min)\s+a mais\s+(?:no|na|para o|para a)\s+(?:procedimento\s+)?(.+)$/);
      if(!match)continue;
      const subject=match[2].trim().replace(/^[ "'“”‘’]+|[ "'“”‘’.!?]+$/g,"");
      const n=Number(match[1]);if(subject===target&&n>=5&&n<=240)found.add(n);
    }
    return found.size===1?[...found][0]:0;
  }
  function paymentAttention(notes){
    return noteText(notes).split(/[\n;.!?]+/).some(part=>
      !/\b(?:nao atrasa|nao tem atraso|nunca atrasa|sem atrasos?)\b/.test(part)&&
      /(?:nunca paga na data certa|paga (?:sempre )?atrasad[oa]|costuma atrasar (?:o )?pagamento|atrasa (?:o )?pagamento|pagamentos? (?:sempre )?atrasad[oa]s?)/.test(part));
  }
  function overdueClientEntries(state,cid,today){
    return (state.ledger||[]).filter(x=>x.clientId===cid&&x.type==="Entrada"&&x.status==="Pendente"&&isDate(x.date)&&x.date<today&&Number(x.amount)>0);
  }
  function serviceOpenAppointments(state,id){
    return (state.appointments||[]).filter(a=>!['Concluído','Cancelado','No show','Falta'].includes(a.status)&&(a.service===id||(a.addons||[]).some(x=>x.id===id)));
  }
  function photoOpenAppointments(state,id){
    return (state.appointments||[]).filter(a=>!["Concluído","Cancelado","No show","Falta"].includes(a.status)&&a.inspiration===id);
  }
  function deletePhotoDraft(state,id,at=new Date().toISOString()){
    const original=(state.gallery||[]).find(g=>g.id===id);
    if(!original||original.deletedAt)throw Error("Foto indisponível ou já excluída.");
    if(photoOpenAppointments(state,id).length)throw Error("Existem atendimentos em aberto vinculados à foto. Arquive e aguarde a conclusão ou cancelamento.");
    const draft=clone(state),row=draft.gallery.find(g=>g.id===id);
    if(!row.archivedAt){row.archivedAt=at;row.archivedWasActive=row.active!==false;}
    row.active=false;row.deletedAt=at;
    // Keep the ID, URL and composition so historical references stay intact.
    return draft;
  }
  // Deletion from the catalogue is deliberately a tombstone. Existing
  // appointments, financial records and foreign keys keep the service ID.
  function deleteServiceDraft(state,id,at=new Date().toISOString()){
    const original=(state.services||[]).find(x=>x.id===id);
    if(!original||original.deletedAt)throw Error('Serviço indisponível ou já excluído.');
    const open=serviceOpenAppointments(state,id);
    if(open.length)throw Error('Existem '+open.length+' atendimento(s) em aberto com este serviço. Arquive e aguarde a conclusão ou cancelamento antes de excluir.');
    const draft=clone(state),row=draft.services.find(x=>x.id===id);
    if(!row.archivedAt){row.archivedAt=at;row.archivedWasActive=row.active!==false;}
    row.active=false;row.deletedAt=at;
    // An explicit deletion removes future compatibility, not historical
    // appointment lines or the original composition of inspiration photos.
    for(const other of draft.services){
      if(other.id===id)continue;
      if(Array.isArray(other.allowedAddons))other.allowedAddons=other.allowedAddons.filter(x=>x!==id);
      if(other.addonRates)delete other.addonRates[id];
      if(other.replace===id)other.replace='';
    }
    if(Array.isArray(draft.settings?.serviceDisplayOrder))draft.settings.serviceDisplayOrder=draft.settings.serviceDisplayOrder.filter(x=>x!==id);
    return draft;
  }
  function preservedArchivedAddonLinks(state,primary){
    return (primary.allowedAddons||[]).filter(id=>state.services.some(x=>x.id===id&&x.archivedAt&&!x.deletedAt&&x.addonOnly));
  }
  // The secondary catalogue defines the defaults. Global edits always propagate
  // each changed field to current links; procedure-specific edits are separate.
  const catalogRateFields=["name","price","duration","addonMax"];
  function applySecondaryLinkChanges(draft,previous,current,selectedPrimaryIds){
    const selected=new Set(selectedPrimaryIds);
    const changed=catalogRateFields.filter(k=>String(previous?.[k]??"")!==String(current[k]??""));
    for(const primary of draft.services){
      if(primary.id===current.id||primary.addonOnly||primary.deletedAt)continue;
      const links=primary.allowedAddons||[],was=links.includes(current.id),wanted=primary.archivedAt?was:selected.has(primary.id);
      if(wanted!==was)primary.allowedAddons=wanted?[...links,current.id]:links.filter(id=>id!==current.id);
      if(!wanted||!was){if(wanted!==was&&primary.addonRates)delete primary.addonRates[current.id];continue;}
      const rate=primary.addonRates?.[current.id];
      if(rate){for(const key of changed)rate[key]=current[key];if(Addons.mode(previous)!==Addons.mode(current)||Addons.shared(previous)!==Addons.shared(current))rate.addonMax=current.addonMax;}
    }
    return draft;
  }
  // Legacy duplicated rates are presented for explicit reconciliation. Only
  // active, currently compatible pairs are offered; never alter appointments.
  function catalogRateDifferences(state){
    const rows=[];
    for(const primary of state.services||[]){
      if(!primary.active||primary.addonOnly||primary.archivedAt||primary.deletedAt)continue;
      for(const id of primary.allowedAddons||[]){
        const addon=state.services.find(a=>a.id===id&&a.active&&a.addonOnly&&!a.archivedAt&&!a.deletedAt),rate=primary.addonRates?.[id];
        if(!addon||!rate||rate.active===false)continue;
        const fields=["name","price","duration"].filter(k=>String(rate[k]??"").trim()!==String(addon[k]??"").trim());
        if(fields.length)rows.push({primaryId:primary.id,addonId:id,primaryName:primary.name,addonName:addon.name,fields,old:{name:rate.name,price:rate.price,duration:rate.duration},next:{name:addon.name,price:addon.price,duration:addon.duration}});
      }
    }
    return rows;
  }
  function reconcileCatalogRates(state,selection){
    const draft=clone(state),available=catalogRateDifferences(draft);
    for(const wanted of selection){
      const row=available.find(r=>r.primaryId===wanted.primaryId&&r.addonId===wanted.addonId);
      if(!row||JSON.stringify(row)!==JSON.stringify(wanted))throw Error("O cadastro foi alterado. Reabra a revisão dos vínculos.");
      const rate=draft.services.find(p=>p.id===row.primaryId).addonRates[row.addonId];
      for(const key of row.fields)rate[key]=row.next[key];
    }
    return draft;
  }
  function compatibleAddons(state,serviceId){
    const primary=state.services.find(x=>x.id===serviceId&&x.active&&!x.archivedAt&&!x.addonOnly);
    if(!primary)return [];
    const ids=Array.isArray(primary.allowedAddons)?primary.allowedAddons:[];
    return state.services.filter(x=>x.active&&!x.archivedAt&&x.addonOnly===true&&ids.includes(x.id)&&x.id!==serviceId&&primary.addonRates?.[x.id]?.active!==false).map(x=>{const r=primary.addonRates?.[x.id];return r?{...x,...r,id:x.id,addonOnly:true,linkedPrice:true,billingMode:x.billingMode,sharedNails:x.sharedNails}:x});
  }
  // Preserve the intent of a draft when the administrator changes a procedure.
  // Exact linked IDs win. Only an unambiguous equal name may map to a different
  // linked ID; both pricing and duration are then resolved by addonLines.
  function carryAdminAddons(state,serviceId,selection=[]){
    const choices=compatibleAddons(state,serviceId),byId=new Map(choices.map(x=>[x.id,x]));
    const nameKey=v=>String(v||"").trim().normalize("NFC").toLocaleLowerCase("pt-BR").replace(/\s+/g," ");
    const items=selection.filter(r=>Number(r.qty)>0).map(r=>({id:r.id,qty:Number(r.qty),...(r.billingMode?{billingMode:r.billingMode}:{}),name:r.name||state.services.find(x=>x.id===r.id)?.name||"Adicional"}));
    const exact=items.filter(r=>byId.has(r.id)),unmatched=items.filter(r=>!byId.has(r.id));
    const selected=exact.map(r=>({...r,id:r.id,qty:r.qty,name:byId.get(r.id).name}));
    const occupied=new Set(selected.map(r=>r.id)),pending=[];
    const mapped=unmatched.map(r=>{const matches=choices.filter(c=>nameKey(c.name)===nameKey(r.name));return {r,target:matches.length===1?matches[0]:null,ambiguous:matches.length>1};});
    for(const x of mapped){
      const {r,target,ambiguous}=x;
      if(!target||occupied.has(target.id)||mapped.filter(y=>y.target?.id===target.id).length>1){
        pending.push({...r,reason:ambiguous||target?"Vínculo ambíguo neste procedimento.":"Sem vínculo com este procedimento."});
      }else{
        selected.push({...r,id:target.id,qty:r.qty,name:target.name});
        occupied.add(target.id);
      }
    }
    for(let i=selected.length-1;i>=0;i--){const r=selected[i],a=byId.get(r.id);if(a&&Addons.mode(r)!==Addons.mode(a)){pending.push({...r,reason:"O tipo de cobrança mudou. Revise este adicional."});selected.splice(i,1);}}
    return {selected,pending};
  }
  function assertAdminAddonDraft(pending){
    if(pending.length)throw Error("Há adicionais selecionados sem vínculo definido. Troque o procedimento ou retire-os explicitamente antes de confirmar.");
  }
  function addonLines(state,serviceId,date,selection=[]){
    if(!Array.isArray(selection)||selection.length>30)throw Error("Lista de adicionais inválida.");
    const eligible=compatibleAddons(state,serviceId),seen=new Set();
    Addons.validate(eligible,selection);
    return selection.map(row=>{
      const a=eligible.find(x=>x.id===row.id);
      if(!a||seen.has(a.id))throw Error("Adicional não compatível com o procedimento.");
      seen.add(a.id);
      const qty=number(row.qty,"Quantidade do adicional",1,Addons.maxBills(a),true);
      return {id:a.id,name:a.name,qty,unitPrice:roundMoney(effectivePrice(state,a,date)),unitDuration:serviceDuration(a.duration,true),recipe:a.recipe||"",kit:a.kit||"",...((Addons.mode(a)!=='unit'||Addons.shared(a))?{billingMode:Addons.mode(a),sharedNails:Addons.shared(a),nailsQty:Addons.displayed(a,qty)}:{})};
    }).sort((a,b)=>a.id<b.id?-1:a.id>b.id?1:0);
  }
  function addonTotals(lines){
    return {price:roundMoney(lines.reduce((sum,x)=>sum+Number(x.unitPrice)*Number(x.qty),0)),duration:lines.reduce((sum,x)=>sum+Number(x.unitDuration)*Number(x.qty),0)};
  }
  function inspirationQuote(state,serviceId,date,selection=[]){
    if(!isDate(date))throw Error("Data inválida.");
    const primary=state.services.find(s=>s.id===serviceId&&s.active&&!s.addonOnly&&!s.archivedAt);
    if(!primary)throw Error("Serviço vinculado indisponível.");
    const addons=addonLines(state,serviceId,date,selection),extra=addonTotals(addons);
    const duration=serviceDuration(primary.duration)+extra.duration;
    if(duration>1440)throw Error("Duração excede um dia.");
    return {price:roundMoney(effectivePrice(state,primary,date)+extra.price),duration,addons};
  }
  function applyManualPriceChange(draft,previous,current,date,makeId){
    if(!previous?.id||Number(previous.price)===Number(current.price))return draft;
    const applicable=(draft.revisions||[]).filter(r=>r.service===current.id&&isDate(r.date)&&r.date<=date).sort((a,b)=>b.date.localeCompare(a.date));
    if(!applicable.length)return draft;
    if(applicable[0].date===date)applicable[0].price=current.price;
    else draft.revisions.push({id:makeId(),service:current.id,date,price:current.price});
    return draft;
  }
  function inspirationPriceChanges(state,serviceId,date,selection=[]){
    const ids=new Set([serviceId,...selection.map(a=>a.id)]);
    const dates=[...new Set((state.revisions||[]).filter(r=>ids.has(r.service)&&isDate(r.date)&&r.date>date).map(r=>r.date))].sort();
    let previous=inspirationQuote(state,serviceId,date,selection).price;
    return dates.flatMap(d=>{const q=inspirationQuote(state,serviceId,d,selection);if(q.price===previous)return [];previous=q.price;return [{date:d,price:q.price,duration:q.duration}];});
  }
  function bookingQuote(state,clientId,serviceId,date,extras,selection=[]){
    if(!isDate(date))throw Error("Data inválida.");
    const client=state.clients.find(c=>c.id===clientId),service=state.services.find(s=>s.id===serviceId&&s.active&&!s.archivedAt&&!s.addonOnly);
    if(!client||!service)throw Error("Selecione uma cliente e um serviço ativo.");
    extras=number(extras,"Reparos",0,10,true);
    const addons=addonLines(state,serviceId,date,selection),additional=addonTotals(addons);
    const duration=number(client.custom?.[service.id]??(Number(service.duration)+noteExtraMinutes(client.notes,service.name)),"Duração",5,1440,true)+10*extras+additional.duration;
    if(duration>1440)throw Error("Duração excede um dia.");
    return {duration, price:roundMoney(effectivePrice(state,service,date)+20*extras+additional.price),...(selection.length?{addons}: {})};
  }
  const dayNames=["Domingo","Segunda","Terça","Quarta","Quinta","Sexta","Sábado"];
  const normalizedDay=v=>String(v||"").toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g,"").replace(/-feira/g,"").trim();
  function legacyDays(cfg){
    const names=String(cfg.days||"").replace(/\s+e\s+/gi,",").split(",").map(normalizedDay);
    return names.length&&names.every(n=>dayNames.map(normalizedDay).includes(n))?names:null;
  }
  function periodsOf(row){
    return Array.isArray(row?.periods)&&row.periods.length?row.periods.map(x=>({start:x.start,end:x.end})):[{start:row?.start||"09:00",end:row?.end||"18:00"}];
  }
  function normalizeWorkDay(row,label="dia"){
    if(typeof row?.enabled!=="boolean")throw Error("Confira o funcionamento de "+label+".");
    const periods=Array.isArray(row.periods)?row.periods.map(x=>({start:x.start,end:x.end})):periodsOf(row);
    if(!periods.length||periods.length>8)throw Error("Configure de um a oito períodos em "+label+".");
    for(const r of periods)if(minutes(r.end)<=minutes(r.start))throw Error("O encerramento deve ser depois da abertura em "+label+".");
    periods.sort((a,b)=>a.start.localeCompare(b.start));
    for(let i=1;i<periods.length;i++)if(periods[i].start<=periods[i-1].end)throw Error("Os períodos de "+label+" se sobrepõem ou são consecutivos. Use horários separados ou combine em um período.");
    return {enabled:row.enabled,start:periods[0].start,end:periods.at(-1).end,periods};
  }
  function weeklyHours(cfg){
    const legacy=legacyDays(cfg)||[];
    return dayNames.map((name,i)=>{const row=cfg.weeklyHours?.[i]||{enabled:legacy.includes(normalizedDay(name)),start:cfg.start||"09:00",end:cfg.end||"18:00"};return {...row,periods:periodsOf(row)}});
  }
  function workHours(cfg,date,legacyManual=false){
    if(!isDate(date))throw Error("Data inválida.");
    const exception=(cfg.agendaExceptions||[]).find(x=>x.date===date);
    if(exception)return exception.enabled?{start:exception.start,end:exception.end,periods:periodsOf(exception)}:null;
    if(!cfg.weeklyHours&&legacyManual)return {start:cfg.start,end:cfg.end,periods:periodsOf(cfg)};
    const x=weeklyHours(cfg)[new Date(date+"T12:00:00Z").getUTCDay()];
    return x.enabled?{start:x.start,end:x.end,periods:periodsOf(x)}:null;
  }
  function fitsWorkPeriod(cfg,date,start,duration,legacyManual=false){
    const h=workHours(cfg,date,legacyManual);
    return !!h&&h.periods.some(r=>start>=minutes(r.start)&&start+duration<=minutes(r.end));
  }
  function normalizeWeeklyHours(rows,cfg){
    if(!Array.isArray(rows)||rows.length!==7)throw Error("Configure os sete dias da semana.");
    const result={};rows.forEach((x,i)=>{result[i]=normalizeWorkDay(x,dayNames[i])});
    const open=Object.values(result).filter(x=>x.enabled);
    return {weeklyHours:result,days:dayNames.filter((_,i)=>result[i].enabled).join(", "),start:open.length?open.map(x=>x.start).sort()[0]:cfg.start,end:open.length?open.map(x=>x.end).sort().at(-1):cfg.end};
  }
  function blocksOn(state,date){return (state.settings.agendaBlocks||[]).filter(b=>b.date===date).sort((a,b)=>a.start.localeCompare(b.start));}
  const overlap=(a,b,c,d)=>a<d&&b>c;
  function blocked(state,date,start,end,ignoreId){
    return blocksOn(state,date).some(b=>b.id!==ignoreId&&overlap(start,end,minutes(b.start),minutes(b.end)));
  }
  function validateBlock(state,b,ignoreId){
    const name=String(b.title||"").trim();
    if(!isDate(b.date)||!name||name.length>150||String(b.notes||"").length>500)throw Error("Informe data, título e observações válidos.");
    const start=minutes(b.start),end=minutes(b.end);
    if(end<=start)throw Error("O fim do bloqueio precisa ser depois do início.");
    if(blocked(state,b.date,start,end,ignoreId))throw Error("Já existe um bloqueio nesse intervalo.");
    if((state.appointments||[]).some(a=>a.date===b.date&&activeStatuses.has(a.status)&&overlap(start,end,minutes(a.time),minutes(a.time)+a.duration)))throw Error("Há atendimento reservado nesse horário. Resolva o agendamento antes de bloquear.");
    return {...b,title:name,notes:String(b.notes||"").trim()};
  }
  function dayCapacity(state,d){
    const h=workHours(state.settings,d);
    if(!h)return 0;
    return h.periods.reduce((n,r)=>{const start=minutes(r.start),end=minutes(r.end);return n+Math.max(0,end-start-blocksOn(state,d).reduce((v,b)=>v+Math.max(0,Math.min(end,minutes(b.end))-Math.max(start,minutes(b.start))),0))},0);
  }
  // Administrative-only preflight: the server separately verifies MFA and authorization.
  function adminSlotWarnings(state,appointment,ignoreId){
    const start=minutes(appointment.time),duration=number(appointment.duration,"Duração",5,1440,true);
    if(!isDate(appointment.date))throw Error("Data inválida.");
    if(start+duration>1440)throw Error("O atendimento deve terminar no mesmo dia.");
    if(blocked(state,appointment.date,start,start+duration))throw Error("Horário bloqueado por compromisso pessoal. Altere o bloqueio para prosseguir.");
    const warnings=[];
    if(!fitsWorkPeriod(state.settings,appointment.date,start,duration,false))warnings.push("Fora do expediente ou durante um intervalo.");
    const conflicts=state.appointments.filter(a=>a.id!==ignoreId&&a.date===appointment.date&&activeStatuses.has(a.status)&&minutes(a.time)<start+duration&&minutes(a.time)+Number(a.duration)>start);
    if(conflicts.length)warnings.push("Sobreposição com "+conflicts.length+" atendimento(s) já reservado(s).");
    return warnings;
  }
  function checkSlot(state,appointment,ignoreId,preserveExistingHours=false){
    const start=minutes(appointment.time),duration=number(appointment.duration,"Duração",5,1440,true);
    if(!isDate(appointment.date))throw Error("Data inválida.");
    if(start+duration>1440)throw Error("O atendimento deve terminar no mesmo dia.");
    if(!preserveExistingHours&&!fitsWorkPeriod(state.settings,appointment.date,start,duration,true))throw Error("O procedimento não cabe no horário de atendimento deste dia. Ele precisa caber inteiro em um período, sem atravessar intervalos.");
    if(blocked(state,appointment.date,start,start+duration))throw Error("Horário bloqueado por compromisso pessoal.");
    if(state.appointments.some(a=>a.id!==ignoreId&&a.date===appointment.date&&activeStatuses.has(a.status)&&minutes(a.time)<start+duration&&minutes(a.time)+Number(a.duration)>start))throw Error("Conflito de horário. Escolha outra vaga.");
  }
  // Read-only selection from the same scheduling rules as the admin calendar.
  function adminBookingHeld(rows,date,now=Date.now()){
    return (rows||[]).filter(r=>r.date===date&&(!r.kind||r.kind==='booking')&&r.status==='Solicitado'&&(!r.payment_expires_at||new Date(r.payment_expires_at).getTime()>now));
  }
  function assertAdminBookingHold(rows,date,time,duration,now=Date.now()){
    const start=minutes(time);
    if(adminBookingHeld(rows,date,now).some(r=>overlap(start,start+duration,minutes(r.time),minutes(r.time)+Number(r.duration))))throw Error('Horário pré-reservado por outra cliente. Escolha outra vaga.');
  }
  function adminBookingAvailability(state,date,duration,rows=[],earliest=0,now=Date.now()){
    duration=number(duration,'Duração',5,1440,true);
    if(!isDate(date))throw Error('Data inválida.');
    const hours=workHours(state.settings,date),clock=t=>String(Math.floor(t/60)).padStart(2,'0')+':'+String(t%60).padStart(2,'0');
    const busy=[...(state.appointments||[]).filter(a=>a.date===date&&activeStatuses.has(a.status)).map(a=>({start:minutes(a.time),end:minutes(a.time)+Number(a.duration),kind:'Atendimento'})),
      ...blocksOn(state,date).map(b=>({start:minutes(b.start),end:minutes(b.end),kind:'Bloqueio pessoal'})),
      ...adminBookingHeld(rows,date,now).map(r=>({start:minutes(r.time),end:minutes(r.time)+Number(r.duration),kind:r.payment_required?'Pré-reserva Pix':'Reserva pendente'}))].sort((a,b)=>a.start-b.start);
    const candidates=new Set();
    for(const period of hours?.periods||[]){
      const start=minutes(period.start),end=minutes(period.end);
      for(let t=start;t+duration<=end;t+=15)candidates.add(t);
      // Exact opening after a procedure, block or reservation, even if it
      // ends off the regular 15-minute grid.
      for(const b of busy)if(b.end>=start&&b.end+duration<=end)candidates.add(b.end);
      if(earliest>=start&&earliest+duration<=end)candidates.add(earliest);
    }
    const slots=[...candidates].sort((a,b)=>a-b).filter(t=>t>=earliest&&!busy.some(b=>overlap(t,t+duration,b.start,b.end))).map(t=>({time:clock(t),end:clock(t+duration)}));
    return {slots,busy:busy.map(b=>({time:clock(b.start),end:clock(b.end),kind:b.kind})),periods:hours?.periods||[]};
  }
  const discount=a=>roundMoney(Number(a.cashbackDiscount||0));
  const netPrice=a=>roundMoney(Number(a.price)-discount(a));
  function pixAdvance(state,aid){
    const original=state.ledger.find(l=>l.pixAdvanceFor===aid);
    const refund=original&&state.ledger.find(l=>l.pixRefundFor===original.id);
    return {original:original||null,refund:refund||null,received:original&&!refund?roundMoney(Number(original.amount)):0};
  }
  function pixBankRef(state,value){
    const ref=String(value??"").trim().toUpperCase();
    if(!/^[A-Z0-9_-]{8,80}$/.test(ref))throw Error("Informe a referência única da movimentação no extrato bancário (8 a 80 caracteres alfanuméricos).");
    if(state.ledger.some(l=>l.pixBankRef===ref))throw Error("Esta referência bancária já foi utilizada.");
    return ref;
  }
  function recordPixAdvance(state,aid,input,{today,id}){
    if(!input.confirmed)throw Error("Confirme o crédito no extrato do banco recebedor.");
    const a=state.appointments.find(x=>x.id===aid);
    if(!a||!["Pendente","Confirmado"].includes(a.status))throw Error("Selecione um atendimento ativo.");
    if(pixAdvance(state,aid).original)throw Error("Este atendimento já possui histórico de sinal.");
    if(!isDate(input.date)||input.date>today)throw Error("Informe uma data de crédito válida, não futura.");
    const raw=number(input.amount,"Valor recebido",.01,netPrice(a)),amount=roundMoney(raw);
    if(Math.abs(raw-amount)>1e-8)throw Error("Informe o valor com até dois decimais.");
    const ref=pixBankRef(state,input.reference),draft=clone(state);
    const c=draft.clients.find(x=>x.id===a.client),s=draft.services.find(x=>x.id===a.service);
    draft.ledger.push({id:id(),date:input.date,type:"Entrada",desc:"Sinal Pix: "+(s?.name||"Atendimento")+" · "+(c?.name||""),cat:"Sinal de atendimento",amount,status:"Pago",method:"Pix",pixAdvanceFor:aid,pixBankRef:ref});
    return draft;
  }
  function refundPixAdvance(state,aid,input,{today,id}){
    if(!input.confirmed)throw Error("Confirme o estorno integral no extrato bancário.");
    const a=state.appointments.find(x=>x.id===aid),adv=pixAdvance(state,aid);
    if(!a||!["Pendente","Confirmado"].includes(a.status)||!adv.original||adv.refund)throw Error("Não há sinal ativo para estornar.");
    if(!isDate(input.date)||input.date>today||input.date<adv.original.date)throw Error("Data de estorno inválida.");
    const ref=pixBankRef(state,input.reference),draft=clone(state);
    draft.ledger.push({id:id(),date:input.date,type:"Saída",desc:"Estorno de sinal Pix · "+(draft.clients.find(x=>x.id===a.client)?.name||""),cat:"Estorno de atendimento",amount:adv.received,status:"Pago",method:"Pix",pixRefundFor:adv.original.id,pixBankRef:ref});
    return draft;
  }
  // Internal client-specific payment policy. A new unexcused absence always resets to red/100%.
  function clientPaymentPolicy(c){
    const flag=["green","yellow","red"].includes(c?.paymentFlag)?c.paymentFlag:(Number(c?.noshow||0)>0?"red":"green");
    const configured=Number(c?.paymentAdvancePercent);
    const percent=flag==="green"?0:(c?.paymentAdvancePercent!==undefined&&c?.paymentAdvancePercent!==null&&Number.isInteger(configured)&&configured>=1&&configured<=100?configured:flag==="yellow"?50:100);
    return {flag,percent};
  }
  function setClientPaymentPolicy(c,flag,percent){
    if(!["green","yellow","red"].includes(flag))throw Error("Classificação inválida.");
    const amount=flag==="green"?0:number(percent,"Percentual de pagamento antecipado",1,100,true);
    return {...c,paymentFlag:flag,paymentAdvancePercent:amount};
  }
  function bookingPaymentRequirement(c,service,settings={}){
    // Keep the local calculation identical to the authoritative Supabase policy.
    const newExtension=Number(service?.max??service?.maximum_days??0)===0&&/^alongamento(?:\s|$)/i.test(String(service?.name||"").trim());
    const individual=clientPaymentPolicy(c);
    const percent=Math.max(individual.percent,newExtension?50:0);
    return {percent,manualApproval:percent>0,confirmationHours:newExtension?48:null,newExtension};
  }
  function bookingAdvancePercent(c,service,settings={}){
    return bookingPaymentRequirement(c,service,settings).percent;
  }
  // Attendance progress contains only structured operational data, never internal notes.
  const attendanceTime=v=>typeof v==="string"&&/^([01][0-9]|2[0-3]):[0-5][0-9]$/.test(v);
  function normalizeAttendance(input={}){
    const result={};
    for(const k of ["arrival","start","end"]){
      if(input[k]===undefined||input[k]===null||input[k]==="")continue;
      if(!attendanceTime(input[k]))throw Error("Horário inválido.");
      result[k]=input[k];
    }
    if(result.start&&(!result.arrival||result.start<result.arrival))throw Error("O início deve ser posterior ou igual à chegada.");
    if(result.end&&(!result.start||result.end<result.start))throw Error("O término deve ser posterior ou igual ao início.");
    for(const k of ["unreportedBroken","unreportedCorner","extraMinutes"]){
      const value=number(input[k]??0,"Quantidade",0,k==="extraMinutes"?720:10,true);
      if(value)result[k]=value;
    }
    for(const k of ["missingInfo","procedureChanged"])if(input[k]===true)result[k]=true;
    return result;
  }
  function attendanceProgress(a){
    let record;
    try{record=normalizeAttendance(a.attendance||{})}catch{record={};}
    const lateMinutes=record.arrival&&attendanceTime(a.time)?Math.max(0,minutes(record.arrival)-minutes(a.time)):null;
    return {...record,lateMinutes,stage:record.end?"finished":record.start?"in_progress":record.arrival?"arrived":"scheduled"};
  }
  function updateAttendance(state,aid,input){
    const draft=clone(state),a=draft.appointments.find(x=>x.id===aid);
    if(!a||["Cancelado","No show"].includes(a.status))throw Error("Atendimento indisponível.");
    a.attendance=normalizeAttendance(input);
    return draft;
  }
  function quickAttendance(state,aid,step,time){
    const a=state.appointments.find(x=>x.id===aid);
    if(!a||!["Pendente","Confirmado"].includes(a.status)||!attendanceTime(time)||!["arrival","start","end"].includes(step))throw Error("Registro indisponível.");
    const x=attendanceProgress(a);
    if(x[step])throw Error("Horário já registrado. Use editar registro para corrigir.");
    if(step==="start"&&!x.arrival||step==="end"&&!x.start)throw Error("Registre a etapa anterior primeiro.");
    return updateAttendance(state,aid,{...x,[step]:time});
  }
  function changeStatus(state,aid,target){
    const draft=clone(state),a=draft.appointments.find(x=>x.id===aid);
    if(!a)throw Error("Atendimento não encontrado.");
    if(a.status===target)return state;
    if(terminalStatuses.has(a.status))throw Error("Atendimento encerrado. Não é permitido alterar seu status.");
    if(!["Confirmado","Cancelado","No show"].includes(target))throw Error("Status inválido.");
    if(target==="Confirmado"){
      if(Number(a.portalSignalRequired||0)>pixAdvance(draft,aid).received)throw Error("Confirme o recebimento do sinal exigido antes de confirmar.");
      adminSlotWarnings(draft,a,aid); // A pre-booked slot already occupies the agenda.
    }
    if(["Cancelado","No show"].includes(target)&&pixAdvance(draft,aid).received>0)throw Error("Existe sinal recebido. Registre o estorno integral após conferência no banco antes de cancelar ou marcar falta.");
    if(["Cancelado","No show"].includes(target)&&discount(a)>0){
      const c=draft.clients.find(x=>x.id===a.client);
      if(!c)throw Error("Cliente não encontrada.");
      c.cashback=roundMoney(Number(c.cashback||0)+discount(a));
    }
    if(target==="No show"){
      const c=draft.clients.find(x=>x.id===a.client);
      if(!c)throw Error("Cliente não encontrada.");
      c.noshow=number(c.noshow??0,"Faltas",0,1000000,true)+1;
      Object.assign(c,setClientPaymentPolicy(c,"red",100));
    }
    a.status=target;
    return draft;
  }
  const packageRows=(state,pid)=>(state.stockPackages||[]).filter(x=>x.product===pid);
  const usablePackage=(x,today)=>["sealed","open"].includes(x.status)&&(!x.expiry||x.expiry>=today);
  function usableStock(state,p,today){
    if(!p.trackPackages)return quantity(p.open+p.sealed*p.pack);
    return quantity(packageRows(state,p.id).filter(x=>usablePackage(x,today)&&x.acquiredOn<=today).reduce((sum,x)=>sum+x.remaining,0));
  }
  function stockValue(state,p){
    if(!p.trackPackages)return (p.open+p.sealed*p.pack)/p.pack*p.cost;
    return packageRows(state,p.id).filter(x=>["sealed","open"].includes(x.status)).reduce((sum,x)=>sum+x.remaining*x.cost/x.pack,0);
  }
  function packageOrder(a,b){return (a.expiry||"9999-99-99").localeCompare(b.expiry||"9999-99-99")||a.acquiredOn.localeCompare(b.acquiredOn)||a.id.localeCompare(b.id)}
  function syncPackageBalance(draft,p){
    const rows=packageRows(draft,p.id),opened=rows.filter(x=>x.status==="open");
    if(opened.length>1)throw Error("Existe mais de uma embalagem aberta.");
    p.sealed=rows.filter(x=>x.status==="sealed").length;p.open=quantity(opened[0]?.remaining||0);
  }
  function createPackage(p,{id,lot="",expiry=null,acquiredOn,purchaseId=null,initialStatus="sealed",initialQty=p.pack,cost=p.cost}){
    return {id:id(),product:p.id,lot,expiry,supplier:p.supplier||null,acquiredOn,purchaseId,pack:p.pack,cost,initialQty,initialStatus,remaining:initialQty,status:initialStatus};
  }
  function activateTracking(state,pid,{id,today}){
    if(!isDate(today))throw Error("Data inválida.");
    const draft=clone(state),p=draft.stock.find(x=>x.id===pid);
    if(!p)throw Error("Insumo não encontrado.");
    if(p.trackPackages)return draft;
    const sealed=number(p.sealed,"Embalagens lacradas",0,500,true),open=number(p.open,"Saldo aberto",0,p.pack);
    if(sealed+(open>0?1:0)>500)throw Error("Controle por embalagem aceita até 500 unidades na ativação.");
    draft.stockPackages??=[];
    if(packageRows(draft,pid).length)throw Error("Já existe histórico de embalagens.");
    p.trackPackages=true;
    for(let n=0;n<sealed;n++)draft.stockPackages.push(createPackage(p,{id,acquiredOn:today}));
    if(open>0)draft.stockPackages.push(createPackage(p,{id,acquiredOn:today,initialStatus:"open",initialQty:open}));
    syncPackageBalance(draft,p);return draft;
  }
  function trackedOpen(draft,p,today,id,aid=null){
    const rows=packageRows(draft,p.id);
    if(rows.some(x=>x.status==="open"))throw Error("Já existe uma embalagem aberta. Utilize ou descarte antes de abrir outra.");
    const pack=rows.filter(x=>x.status==="sealed"&&usablePackage(x,today)&&x.acquiredOn<=today).sort(packageOrder)[0];
    if(!pack)throw Error("Não há embalagem lacrada dentro da validade.");
    pack.status="open";
    draft.movements.push({id:id(),date:today,product:p.id,type:"Abertura",qty:pack.pack,note:"Abertura · "+(pack.lot||"lote não informado"),packageId:pack.id,...(aid?{appointmentId:aid}:{})});
    syncPackageBalance(draft,p);return pack;
  }
  function openTrackedPackage(state,pid,{id,today}){
    if(!isDate(today))throw Error("Data inválida.");
    const draft=clone(state),p=draft.stock.find(x=>x.id===pid);
    if(!p?.trackPackages)throw Error("Ative o controle por embalagem.");
    trackedOpen(draft,p,today,id);return draft;
  }
  function discardPackage(state,packageId,reason,{id,today}){
    if(!isDate(today))throw Error("Data inválida.");
    reason=String(reason||"").trim();if(!reason||reason.length>200)throw Error("Informe o motivo do descarte (até 200 caracteres).");
    const draft=clone(state),pack=(draft.stockPackages||[]).find(x=>x.id===packageId),p=draft.stock.find(x=>x.id===pack?.product);
    if(!p?.trackPackages||!["sealed","open"].includes(pack.status)||pack.remaining<=0)throw Error("Embalagem sem saldo para descarte.");
    if(today<pack.acquiredOn)throw Error("Data anterior à entrada da embalagem.");
    draft.movements.push({id:id(),date:today,product:p.id,type:"Ajuste",qty:-pack.remaining,note:"Descarte: "+reason,packageId:pack.id});
    pack.remaining=0;pack.status="discarded";syncPackageBalance(draft,p);return draft;
  }
  function consumeTracked(draft,p,q,{today,id,aid,clientName}){
    const rows=packageRows(draft,p.id);
    let open=rows.find(x=>x.status==="open");
    if(open&&!usablePackage(open,today))throw Error("Embalagem aberta vencida de "+p.name+". Registre o descarte antes de concluir.");
    if(usableStock(draft,p,today)<q)throw Error("Saldo válido insuficiente de "+p.name+".");
    let need=q,cost=0;
    while(need>0){
      if(!open||open.status!=="open")open=trackedOpen(draft,p,today,id,aid);
      if(open.acquiredOn>today)throw Error("Embalagem com entrada futura.");
      const take=quantity(Math.min(need,open.remaining));
      if(take<=0)throw Error("Saldo inconsistente da embalagem.");
      cost+=take*open.cost/open.pack;open.remaining=quantity(open.remaining-take);need=quantity(need-take);
      if(open.remaining===0)open.status="empty";
      draft.movements.push({id:id(),date:today,product:p.id,type:"Baixa",qty:take,note:"Atendimento "+clientName+" · "+(open.lot||"lote não informado"),appointmentId:aid,packageId:open.id});
      syncPackageBalance(draft,p);
    }
    return cost;
  }
  function completeAppointment(state,aid,{today,id,method,parts,cardKind,extra}){
    if(!isDate(today))throw Error("Data de recebimento inválida.");
    if(!methods.includes(method)&&method!=="Cashback"&&method!=="Misto")throw Error("Informe a forma de pagamento utilizada.");
    const old=state.appointments.find(a=>a.id===aid);
    if(!old)throw Error("Atendimento não encontrado.");
    if(terminalStatuses.has(old.status))throw Error("Atendimento já encerrado.");
    const draft=clone(state),a=draft.appointments.find(x=>x.id===aid);
    const s=draft.services.find(x=>x.id===a.service),c=draft.clients.find(x=>x.id===a.client);
    if(!s||!c)throw Error("Serviço ou cliente não encontrado.");
    if(draft.ledger.some(x=>x.appointmentId===aid))throw Error("Já existe lançamento vinculado a este atendimento.");
    number(a.price,"Valor do atendimento");
    const price=netPrice(a);
    const advance=pixAdvance(draft,aid).received,remaining=roundMoney(price-advance);
    if(Number(a.portalSignalRequired||0)>advance)throw Error("Confirme o recebimento do sinal exigido antes de concluir.");
    if(remaining<0)throw Error("Sinal superior ao valor do atendimento.");
    if(remaining===0&&advance>0)method="Pix";
    if(price===0&&discount(a)>0)method="Cashback";
    else if(method==="Cashback")throw Error("Cashback não é uma forma de receber dinheiro.");
    const payment=remaining>0?paymentDetails(method,remaining,parts):{method,amount:0};
    if(remaining===0&&method==="Misto")throw Error("Não há saldo a pagar.");
    // Cost is required by the legacy schema. Materials are recorded separately.
    // The agenda never reads or changes stock, packages, recipes or the cost book.
    a.cost=0;a.status="Concluído";a.completedAt=today;a.paymentMethod=method;
    if(!s.secondary&&s.maintenance>0&&(!c.last||a.date>c.last))c.last=a.date;
    if(draft.settings.loyalty)c.cashback=roundMoney(number(c.cashback??0,"Cashback")+price*number(draft.settings.cashback,"Percentual",0,100)/100);
    draft.ledger.push({id:id(),date:today,type:"Entrada",desc:(advance>0?"Saldo: ":"")+s.name+" · "+c.name,cat:"Serviços",...payment,status:"Pago",appointmentId:aid,...cardInfo(payment,cardKind)});
    if(extra&&Number(extra.amount)>0)return addClientEntry(draft,c.id,{...extra,mode:"receive",date:today,desc:"Valor adicional recebido · "+s.name+" · "+String(extra.desc||"").trim()},{id,today});
    return draft;
  }
  function registerPurchase(state,input,{id,method,today}){
    if(!methods.includes(method))throw Error("Forma de pagamento inválida.");
    if(!isDate(input.date))throw Error("Data da compra inválida.");
    const qty=number(input.qty,"Quantidade de embalagens",1,1000000,true);
    const total=roundMoney(number(input.total,"Valor total"));
    const draft=clone(state),p=draft.stock.find(x=>x.id===input.product);
    if(!p)throw Error("Selecione um insumo.");
    const pack=number(p.pack,"Conteúdo por embalagem",0.000001);
    const supplierId=input.supplier===undefined?(p.supplier||null):(input.supplier||null);
    if(input.supplier!==undefined&&supplierId&&!(draft.suppliers||[]).some(s=>s.id===supplierId&&s.active!==false))throw Error("Selecione um fornecedor ativo.");
    if(p.trackPackages&&today&&input.date>today)throw Error("Data de compra futura não permitida.");
    if(p.trackPackages&&qty>500)throw Error("Registre até 500 embalagens por compra.");
    const lot=String(input.lot||"").trim(),expiry=input.expiry||null;
    if(lot.length>100)throw Error("Número do lote muito longo.");
    if(expiry&&(!isDate(expiry)||expiry<input.date))throw Error("Validade inválida ou anterior à compra.");
    p.sealed=number(p.sealed,"Embalagens lacradas",0,1000000,true)+qty;
    p.cost=total/qty;draft.shopping[p.id]="Comprado";
    const purchaseId=id();
    if(p.trackPackages){
      draft.stockPackages??=[];
      for(let n=0;n<qty;n++)draft.stockPackages.push(createPackage({...p,supplier:supplierId},{id,lot,expiry,acquiredOn:input.date,purchaseId,cost:total/qty}));
      syncPackageBalance(draft,p);
    }
    draft.ledger.push({id:id(),date:input.date,type:"Saída",desc:"Compra: "+p.name,cat:"Estoque",amount:total,status:"Pago",method,purchaseId});
    draft.movements.push({id:id(),date:input.date,product:p.id,type:"Compra",qty:quantity(qty*pack),note:"Lote "+(input.lot||"não informado")+" · validade "+(input.expiry||"não informada"),purchaseId,...(input.supplier!==undefined?{supplierId,packSize:pack,packageCount:qty,measure:p.measure||""}:{})});
    return draft;
  }
  function safeCsvCell(value){
    let val=typeof value==="object"?JSON.stringify(value):String(value??"");
    if(/^[\s\uFEFF]*[=+@-]/.test(val)||/^[\t\r\n]/.test(val))val="'"+val;
    return '"'+val.replaceAll('"','""')+'"';
  }
  const centers=["Serviços","Cursos","Materiais e estoque","Despesas fixas","Relacionamento com clientes","Marketing","Taxas financeiras","Reembolsos","Tributos","Outros","Não classificado"];
  function costCenter(l){
    if(l.financeAdjustment==="fee")return "Taxas financeiras";
    if(l.financeAdjustment==="refund"||l.pixRefundFor)return "Reembolsos";
    if(l.appointmentId||l.pixAdvanceFor)return "Serviços";
    if(l.purchaseId)return "Materiais e estoque";
    if(centers.includes(l.costCenter))return l.costCenter;
    if(l.cat==="Serviços"||l.cat==="Sinal")return "Serviços";
    if(["Lembrancinhas","Presentes de aniversário"].includes(l.cat))return "Relacionamento com clientes";
    if(["Material","Materiais","Estoque","Insumos"].includes(l.cat))return "Materiais e estoque";
    return "Não classificado";
  }
  function adjustableReceipt(l){return !!l&&l.type==="Entrada"&&l.status==="Pago"&&!l.pixAdvanceFor&&!l.financeAdjustment&&!l.courseSaleId&&Number(l.amount)>0}
  function adjustmentBalance(state,entryId,kind){
    const l=(state.ledger||[]).find(x=>x.id===entryId);
    if(!adjustableReceipt(l)||!["fee","refund"].includes(kind))return 0;
    const used=state.ledger.filter(x=>x.relatedEntryId===entryId&&x.financeAdjustment===kind).reduce((a,x)=>a+Math.round(Number(x.amount)*100),0);
    return Math.max(0,(Math.round(Number(l.amount)*100)-used)/100);
  }
  function addFinanceAdjustment(state,entryId,kind,data,ctx){
    const origin=(state.ledger||[]).find(x=>x.id===entryId),available=adjustmentBalance(state,entryId,kind);
    if(!adjustableReceipt(origin)||!["fee","refund"].includes(kind)||available<=0)throw Error("Recebimento indisponível para este ajuste.");
    const amount=roundMoney(number(data.amount,"Valor",.01,available));
    if(amount>available)throw Error("Valor superior ao saldo disponível.");
    if(!isDate(data.date)||data.date<origin.date||data.date>ctx.today)throw Error("Data deve estar entre o recebimento original e hoje.");
    const desc=String(data.desc||"").trim(),receiptRef=String(data.receiptRef||"").trim();
    if(!desc||desc.length>500||receiptRef.length>200)throw Error("Informe uma descrição válida e referência de até 200 caracteres.");
    if(!methods.includes(data.method))throw Error("Forma de pagamento inválida.");
    const next=clone(state);
    next.ledger.push({id:ctx.id(),date:data.date,type:"Saída",desc,cat:kind==="fee"?"Taxa financeira":"Reembolso",amount,status:"Pago",method:data.method,costCenter:kind==="fee"?"Taxas financeiras":"Reembolsos",receiptRef,financeAdjustment:kind,relatedEntryId:entryId});
    return next;
  }
  const expenseCategories=["Lembrancinhas","Presentes de aniversário","Aluguel","Energia","Água","Internet","Telefone","Assinaturas","Contabilidade","Limpeza","Impostos","Outras despesas fixas"];
  function paymentDetails(method,amount,parts){
    const rawAmount=number(amount,"Valor",.01,100000000),total=Math.round(rawAmount*100);
    if(Math.abs(rawAmount-total/100)>1e-8)throw Error("Informe o total com até dois decimais.");
    if(method!=="Misto"){
      if(!methods.includes(method))throw Error("Forma de pagamento inválida.");
      return {method,amount:total/100};
    }
    const rows=methods.flatMap(m=>{
      const value=parts?.[m];if(value===""||value==null||Number(value)===0)return [];
      const raw=number(value,"Valor em "+m,.01,100000000), cents=Math.round(raw*100);
      if(Math.abs(raw-cents/100)>1e-8)throw Error("Informe centavos válidos em "+m+".");
      return [{method:m,amount:cents/100}];
    });
    if(rows.length<2||rows.reduce((n,r)=>n+Math.round(r.amount*100),0)!==total)throw Error("O pagamento misto precisa de pelo menos duas formas e a soma deve ser igual ao valor total.");
    return {method,amount:total/100,payments:rows};
  }
  // A customer-linked manual charge is a receivable, never cash until received.
  function cardInfo(payment,kind){
    const card=payment.method==="Cartão"||payment.payments?.some(p=>p.method==="Cartão");
    if(!card||!kind)return {};
    if(!["Crédito","Débito","Não especificado"].includes(kind))throw Error("Tipo de cartão inválido.");
    return {cardKind:kind};
  }
  function clientFinancialRows(state,cid){
    const ids=new Set(state.appointments.filter(a=>a.client===cid).map(a=>a.id));
    const advanceIds=new Set(state.ledger.filter(l=>ids.has(l.pixAdvanceFor)).map(l=>l.id));
    const direct=state.ledger.filter(l=>l.clientId===cid||ids.has(l.appointmentId)||ids.has(l.pixAdvanceFor)||advanceIds.has(l.pixRefundFor));
    const paidIds=new Set(direct.filter(l=>l.type==="Entrada"&&l.status==="Pago").map(l=>l.id));
    return state.ledger.filter(l=>direct.includes(l)||paidIds.has(l.relatedEntryId)).sort((a,b)=>b.date.localeCompare(a.date));
  }
  function addClientEntry(state,cid,input,{id,today}){
    if(!state.clients.some(c=>c.id===cid))throw Error("Cliente não encontrada.");
    if(!["charge","receive"].includes(input.mode))throw Error("Operação inválida.");
    if(!isDate(input.date)||(input.mode==="receive"&&input.date>today))throw Error("Data inválida.");
    const desc=String(input.desc||"").trim(),receiptRef=String(input.receiptRef||"").trim();
    if(!desc||desc.length>500||receiptRef.length>200)throw Error("Informe descrição e referência válidas.");
    const raw=number(input.amount,"Valor",.01,100000000),amount=roundMoney(raw);
    if(Math.abs(raw-amount)>1e-8)throw Error("Use até dois decimais.");
    if(input.mode==="receive"&&!input.confirmed)throw Error("Confirme o dinheiro efetivamente recebido.");
    const payment=input.mode==="receive"?paymentDetails(input.method,amount,input.parts):{method:"Pix",amount};
    const draft=clone(state);
    draft.ledger.push({id:id(),type:"Entrada",date:input.date,desc,cat:"Serviços avulsos",costCenter:"Serviços",clientId:cid,status:input.mode==="receive"?"Pago":"Pendente",...payment,...cardInfo(payment,input.cardKind),receiptRef});
    return draft;
  }
  function canSettleClientCharge(l,cid){
    return !!l&&l.clientId===cid&&l.type==="Entrada"&&l.status==="Pendente"&&!l.courseSaleId&&!l.appointmentId&&!l.pixAdvanceFor&&!l.purchaseId&&!l.financeAdjustment&&!l.installmentGroupId&&!l.fixedExpenseId;
  }
  function settleClientCharge(state,cid,lid,input,{id,today}){
    const old=state.ledger.find(l=>l.id===lid);
    if(!canSettleClientCharge(old,cid))throw Error("Cobrança já quitada ou vinculada a outra operação.");
    if(!input.confirmed||!isDate(input.date)||input.date>today)throw Error("Confirme o recebimento e a data.");
    const payment=paymentDetails(input.method,input.amount,input.parts),remaining=roundMoney(Number(old.amount)-payment.amount);
    if(remaining<0)throw Error("Recebimento maior que a cobrança. Registre a diferença separadamente.");
    const paid={...old,...payment,...cardInfo(payment,input.cardKind),date:input.date,status:"Pago",receiptRef:String(input.receiptRef||"").trim()};
    if(paid.receiptRef.length>200)throw Error("Referência muito longa.");
    if(payment.method!=="Misto")delete paid.payments;
    if(!cardInfo(payment,input.cardKind).cardKind)delete paid.cardKind;
    const draft=clone(state),idx=draft.ledger.findIndex(l=>l.id===lid);
    if(remaining===0)draft.ledger[idx]=paid;
    else{
      // The original charge keeps its due date and only its remaining balance.
      draft.ledger[idx]={...old,amount:remaining,method:"Pix"};delete draft.ledger[idx].payments;delete draft.ledger[idx].cardKind;
      draft.ledger.push({...paid,id:id(),manualChargeId:lid,desc:"Recebimento parcial: "+old.desc});
    }
    return draft;
  }
  function dailyCashForecast(state,date){
    const rows=state.ledger.filter(x=>x.date===date&&x.type==="Entrada");
    const received=roundMoney(rows.filter(x=>x.status==="Pago").reduce((n,x)=>n+Number(x.amount),0));
    const receivable=rows.filter(x=>x.status==="Pendente").reduce((n,x)=>n+Number(x.amount),0);
    const appointments=state.appointments.filter(a=>a.date===date&&["Pendente","Confirmado"].includes(a.status));
    const serviceDue=appointments.reduce((n,a)=>n+Math.max(0,roundMoney(netPrice(a)-pixAdvance(state,a.id).received)),0);
    return {received,forecast:roundMoney(receivable+serviceDue),appointments:appointments.length};
  }
  const monthNumber=m=>Number(m.slice(0,4))*12+Number(m.slice(5,7))-1;
  const monthAt=n=>String(Math.floor(n/12)).padStart(4,"0")+"-"+String(n%12+1).padStart(2,"0");
  function fixedDue(month,dueDay){
    if(!validMonth(month))throw Error("Mês inválido.");
    const n=monthNumber(month),next=monthAt(n+1),last=new Date(next+"-01T00:00:00Z");last.setUTCDate(0);
    return month+"-"+String(Math.min(number(dueDay,"Dia de vencimento",1,31,true),last.getUTCDate())).padStart(2,"0");
  }
  function fixedOccurrences(state,month){
    if(!validMonth(month))return [];
    const templates=state.settings.fixedExpenses||[],entries=(state.ledger||[]).filter(l=>l.fixedMonth===month&&l.fixedExpenseId);
    const result=entries.map(l=>({id:l.fixedExpenseId,month,name:l.desc,due:l.dueDate,amount:l.amount,method:l.method,payments:l.payments,entry:l,reminderDays:templates.find(x=>x.id===l.fixedExpenseId)?.reminderDays??3}));
    for(const f of templates){
      if(!f.active||f.startMonth>month||entries.some(l=>l.fixedExpenseId===f.id))continue;
      result.push({id:f.id,month,name:f.name,due:fixedDue(month,f.dueDay),amount:f.amount,method:f.method,payments:f.payments,reminderDays:f.reminderDays,template:f});
    }
    return result.sort((a,b)=>a.due.localeCompare(b.due)||a.name.localeCompare(b.name,"pt-BR"));
  }
  function fixedReminders(state,today){
    const todayMs=Date.parse(today+"T00:00:00Z"),current=monthNumber(today.slice(0,7)),templates=state.settings.fixedExpenses||[];
    if(!Number.isFinite(todayMs))return [];
    let min=current;
    for(const f of templates)if(f.active&&validMonth(f.startMonth))min=Math.min(min,monthNumber(f.startMonth));
    for(const l of state.ledger||[])if(l.fixedExpenseId&&l.status!=="Pago"&&validMonth(l.fixedMonth))min=Math.min(min,monthNumber(l.fixedMonth));
    // Templates are limited to 10 prior years; future reminders can cross into the next two months.
    min=Math.max(min,current-120);
    const out=[];
    for(let n=min;n<=current+2;n++)for(const x of fixedOccurrences(state,monthAt(n))){
      if(x.entry?.status==="Pago")continue;
      const days=Math.round((Date.parse(x.due+"T00:00:00Z")-todayMs)/86400000);
      if(days<=x.reminderDays)out.push({...x,days});
    }
    return out.sort((a,b)=>a.due.localeCompare(b.due));
  }
  function validMonth(month){
    return typeof month==="string"&&/^\d{4}-(0[1-9]|1[0-2])$/.test(month)&&Number(month.slice(0,4))>0;
  }
  // Monthly managerial report, not a fiscal/accounting close. Cash follows the
  // ledger date and paid status; service performance follows completion date.
  // Keep the two views separate so prepaid Pix is never counted twice.
  function monthlyFinance(state,month){
    if(!validMonth(month))throw Error("Selecione um mês válido.");
    const within=date=>typeof date==="string"&&isDate(date)&&date.startsWith(month+"-");
    const cents=v=>Math.round((number(v,"Valor financeiro")+Number.EPSILON)*100);
    const cash={received:0,paid:0,receivable:0,payable:0,advances:0,refunds:0};
    const categories=new Map(),byCenter=new Map(),byMethod=new Map(),byService=new Map(),byClient=new Map(),adjustments={fees:0,refunds:0};
    const serviceNames=new Map((state.services||[]).map(x=>[x.id,x.name]));
    const clientNames=new Map((state.clients||[]).map(x=>[x.id,x.name]));
    const performance={count:0,gross:0,discount:0,net:0,cost:0,margin:0};
    const add=(map,key,name,values)=>{
      if(!map.has(key))map.set(key,{id:key,name,...Object.fromEntries(Object.keys(values).map(k=>[k,0]))});
      const row=map.get(key);for(const k of Object.keys(values))row[k]+=values[k];
    };
    for(const l of state.ledger||[]){
      if(!within(l.date)||!["Entrada","Saída"].includes(l.type))continue;
      const amount=cents(l.amount),incoming=l.type==="Entrada",paid=l.status==="Pago";
      const key=paid?(incoming?"received":"paid"):(incoming?"receivable":"payable");
      cash[key]+=amount;
      if(paid&&incoming&&l.pixAdvanceFor)cash.advances+=amount;
      if(paid&&!incoming&&l.pixRefundFor)cash.refunds+=amount;
      const name=String(l.cat||"Sem categoria"),center=costCenter(l);
      const amounts={received:paid&&incoming?amount:0,paid:paid&&!incoming?amount:0,receivable:!paid&&incoming?amount:0,payable:!paid&&!incoming?amount:0};
      add(categories,name,name,amounts);add(byCenter,center,center,amounts);
      const paymentRows=l.method==="Misto"&&Array.isArray(l.payments)?l.payments:[{method:l.method||"Não informado",amount:l.amount}];
      for(const x of paymentRows){
        const v=cents(x.amount),m=String(x.method||"Não informado");
        add(byMethod,m,m,{received:paid&&incoming?v:0,paid:paid&&!incoming?v:0,receivable:!paid&&incoming?v:0,payable:!paid&&!incoming?v:0});
      }
      if(l.financeAdjustment==="fee"||l.courseEntryKind==="fee")adjustments.fees+=amount;
      if(l.courseEntryKind==="fee_return")adjustments.fees-=amount;
      if(l.financeAdjustment==="refund"||["refund","reverse"].includes(l.courseEntryKind))adjustments.refunds+=amount;
    }
    for(const a of state.appointments||[]){
      if(a.status!=="Concluído"||!within(a.completedAt))continue;
      const gross=cents(a.price),discountCents=cents(a.cashbackDiscount||0),cost=cents(a.cost||0);
      if(discountCents>gross)throw Error("Desconto superior ao valor do serviço.");
      const net=gross-discountCents,values={count:1,gross,discount:discountCents,net,cost,margin:net-cost};
      for(const k of Object.keys(values))performance[k]+=values[k];
      add(byService,a.service,serviceNames.get(a.service)||"Serviço não identificado",values);
      add(byClient,a.client,clientNames.get(a.client)||"Cliente não identificada",values);
    }
    cash.balance=cash.received-cash.paid;
    const sorted=map=>[...map.values()].sort((a,b)=>a.name.localeCompare(b.name,"pt-BR")||String(a.id).localeCompare(String(b.id)));
    return {month,cash,performance,adjustments,centers:sorted(byCenter),paymentMethods:sorted(byMethod),categories:sorted(categories),services:sorted(byService),clients:sorted(byClient)};
  }
  function monthlyFinanceCSV(report){
    if(!report||!validMonth(report.month))throw Error("Relatório inválido.");
    // All monetary cells originate from validated integer cents; names are
    // spreadsheet-formula-safe. No client names or contact data in the export.
    const cell=v=>safeCsvCell(v);
    const amount=cents=>{
      if(!Number.isSafeInteger(cents))throw Error("Valor fora do intervalo seguro.");
      return '"'+(cents/100).toFixed(2).replace(".",",")+'"';
    };
    const lines=[["Mês","Grupo","Descrição","Quantidade","Valor (R$)"].map(cell).join(";")];
    const row=(group,label,value,count="")=>lines.push([cell(report.month),cell(group),cell(label),cell(count),amount(value)].join(";"));
    const c=report.cash,p=report.performance;
    for(const [label,key] of [["Entradas recebidas","received"],["Saídas pagas","paid"],["Saldo do caixa","balance"],["A receber","receivable"],["A pagar","payable"],["Sinais Pix incluídos nas entradas","advances"],["Estornos Pix incluídos nas saídas","refunds"]])row("Caixa",label,c[key]);
    for(const [label,key] of [["Receita bruta","gross"],["Descontos de cashback","discount"],["Receita líquida dos serviços","net"],["Custo de materiais","cost"],["Margem de contribuição estimada","margin"]])row("Serviços concluídos",label,p[key],key==="gross"?p.count:"");
    for(const x of report.categories){
      row("Entradas por categoria",x.name,x.received);row("Saídas por categoria",x.name,x.paid);
      row("A receber por categoria",x.name,x.receivable);row("A pagar por categoria",x.name,x.payable);
    }
    for(const x of report.centers||[]){
      row("Entradas por centro",x.name,x.received);row("Saídas por centro",x.name,x.paid);
      row("A receber por centro",x.name,x.receivable);row("A pagar por centro",x.name,x.payable);
    }
    for(const x of report.paymentMethods||[]){
      row("Entradas por forma",x.name,x.received);row("Saídas por forma",x.name,x.paid);
      row("A receber por forma",x.name,x.receivable);row("A pagar por forma",x.name,x.payable);
    }
    row("Ajustes vinculados","Taxas pagas",report.adjustments?.fees||0);
    row("Ajustes vinculados","Reembolsos pagos",report.adjustments?.refunds||0);
    for(const x of report.services){
      row("Receita líquida por serviço",x.name,x.net,x.count);
      row("Custo por serviço",x.name,x.cost);row("Margem estimada por serviço",x.name,x.margin);
    }
    return "\uFEFF"+lines.join("\r\n");
  }
  // Current qualification is based on completed visits, not manually editable client tags.
  function recurringClients(state,today){
    return new Set((state.appointments||[]).filter(a=>a.status==="Concluído"&&isDate(a.date)&&a.date<=today&&isDate(a.completedAt)&&a.completedAt<=today).map(a=>a.client));
  }
  function agendaMetrics(state,week,today){
    const cfg=state.settings||{}, names=["domingo","segunda","terca","quarta","quinta","sexta","sabado"];
    const valid=!!cfg.weeklyHours||!!legacyDays(cfg);
    const enabled=new Set(valid?week.filter(d=>workHours(cfg,d)):[]);
    const recurring=recurringClients(state,today),appointments=(state.appointments||[]).filter(a=>week.includes(a.date)&&activeStatuses.has(a.status));
    const historical=(state.appointments||[]).filter(a=>a.status==="Concluído"&&isDate(a.completedAt)&&a.completedAt<=today&&isDate(a.date)&&a.date<=today);
    const earliest=new Map();
    for(const a of historical){const visit=a.date>a.completedAt?a.date:a.completedAt;if(!earliest.has(a.client)||visit<earliest.get(a.client))earliest.set(a.client,visit)}
    // Merge overlapping intervals before counting occupied minutes.
    const unionMinutes=slots=>{
      const sorted=slots.filter(x=>x[1]>x[0]).sort((a,b)=>a[0]-b[0]);let total=0,start=-1,end=-1;
      for(const [a,b] of sorted){if(a>end){total+=Math.max(0,end-start);start=a;end=b;}else end=Math.max(end,b);}
      return total+Math.max(0,end-start);
    };
    let occupied=0,recurrent=0;
    for(const d of enabled){
      const h=workHours(cfg,d),all=[],repeat=[];
      for(const a of appointments.filter(a=>a.date===d)){
        const t=minutes(a.time);
        for(const r of h.periods){
          const span=[Math.max(minutes(r.start),t),Math.min(minutes(r.end),t+Number(a.duration||0))];
          all.push(span);
          if(earliest.has(a.client)&&earliest.get(a.client)<a.date)repeat.push(span);
        }
      }
      occupied+=unionMinutes(all);recurrent+=unionMinutes(repeat);
    }
    const capacity=week.reduce((n,d)=>n+dayCapacity(state,d),0);
    const future=new Set((state.appointments||[]).filter(a=>a.date>=today&&["Pendente","Confirmado"].includes(a.status)).map(a=>a.client));
    const followUp=(state.clients||[]).filter(c=>recurring.has(c.id)&&!future.has(c.id));
    return {valid,capacity,occupied,recurrent,occupation:capacity?Math.round(100*occupied/capacity):0,recurringOccupation:capacity?Math.round(100*recurrent/capacity):0,scheduled:appointments.length,followUp};
  }
  // Management-only costing. No appointment, stock or payment mutations.
  const costBook=state=>({lots:Array.isArray(state.costControl?.lots)?state.costControl.lots:[],visits:Array.isArray(state.costControl?.visits)?state.costControl.visits:[]});
  // The technical sheet is the source of truth for actual appointment consumption.
  // Derive the record, instead of copying it into a second mutable ledger.
  function effectiveCostVisits(state){
    const book=costBook(state), visits=book.visits.slice(), seen=new Set();
    const appointments=new Map((state.appointments||[]).map(a=>[a.id,a]));
    for(const r of state.exam||[]){
      const a=appointments.get(r.appointment);
      if(!a||a.status!=="Concluído"||seen.has(a.id)||!Array.isArray(r.protocol?.items))continue;
      seen.add(a.id);
      const grouped=new Map();
      for(const row of r.protocol.items){
        if(!row.lotId)continue;
        const qty=Number.isFinite(row.qty)&&row.qty>0?row.qty:null;
        const item=grouped.get(row.lotId);
        if(!item)grouped.set(row.lotId,{lotId:row.lotId,qty,occurrence:row.occurrence||"",stage:row.stage||""});
        else {
          item.qty=item.qty===null||qty===null?null:item.qty+qty;
          item.occurrence=[item.occurrence,row.occurrence].filter(Boolean).join(" · ");
          item.stage=[item.stage,row.stage].filter(Boolean).join(" · ");
        }
      }
      if(!grouped.size)continue;
      const c=(state.clients||[]).find(x=>x.id===a.client),s=(state.services||[]).find(x=>x.id===a.service);
      visits.push({id:"technical-"+a.id,appointment:a.id,source:"technical",client:c?.name||"Cliente removida",procedure:s?.name||"Procedimento",date:a.date,charge:typeof a.price==="number"?netPrice(a):null,notes:r.notes||"",items:[...grouped.values()]});
    }
    return visits;
  }
  function costDate(value,today,label){
    if(!isDate(value)||value>today)throw Error(label+" inválida ou futura.");
    return value;
  }
  function costText(value,label,max,required=false){
    const t=String(value||"").trim();
    if((required&&!t)||t.length>max)throw Error(label+" inválido.");
    return t;
  }
  function costLotStats(state,lot){
    const uses=effectiveCostVisits(state).flatMap(v=>v.items.filter(i=>i.lotId===lot.id).map(i=>({visit:v,item:i})));
    const measured=uses.filter(x=>x.item.qty!==null);
    const measuredQty=measured.reduce((sum,x)=>sum+x.item.qty,0);
    const visits=lot.closedOn?lot.totalVisits:uses.length;
    const review=(lot.qty!=null&&measuredQty>lot.qty+1e-8)||(lot.closedOn&&uses.length>lot.totalVisits)||uses.some(x=>(lot.acquiredOn&&x.visit.date<lot.acquiredOn)||(lot.closedOn&&x.visit.date>lot.closedOn));
    const unit=lot.cost!=null&&lot.qty!=null&&lot.qty>0?lot.cost/lot.qty:null;
    const unmeasuredCount=visits-measured.length;
    const remainingCost=lot.cost!=null&&(!measured.length||unit!==null)?Math.max(0,lot.cost-measuredQty*(unit??0)):null;
    const estimatedUse=!review&&lot.closedOn&&unmeasuredCount>0&&remainingCost!==null?remainingCost/unmeasuredCount:null;
    return {uses:uses.length,measuredQty,visits,unit,review,average:!review&&lot.closedOn&&visits>0&&lot.cost!=null?lot.cost/visits:null,averageQty:!review&&lot.closedOn&&visits>0&&lot.qty!=null?lot.qty/visits:null,estimatedUse};
  }
  function traceCostLot(state,lotId){
    const book=costBook(state),lot=book.lots.find(x=>x.id===lotId);
    if(!lot)return {lot:null,lots:[],uses:[]};
    const normalized=v=>String(v||"").trim().toLocaleLowerCase("pt-BR");
    const matches=lot.batch?book.lots.filter(x=>["batch","name","brand","color"].every(k=>normalized(x[k])===normalized(lot[k]))):[lot];
    const ids=new Set(matches.map(x=>x.id));
    const uses=effectiveCostVisits(state).flatMap(visit=>visit.items.filter(item=>ids.has(item.lotId)).map(item=>({visit,item,lot:matches.find(x=>x.id===item.lotId)})));
    return {lot,lots:matches,uses};
  }
  function validateCostBook(state){
    const book=costBook(state);
    for(const lot of book.lots){
      const stats=costLotStats({...state,exam:[]},lot);
      if(lot.qty!=null&&stats.measuredQty>lot.qty+1e-8)throw Error("Consumo medido acima da quantidade cadastrada em "+lot.name+".");
      if(lot.closedOn&&stats.uses>lot.totalVisits)throw Error("O rendimento total de "+lot.name+" é menor que os registros de consumo.");
    }
    for(const visit of book.visits)for(const item of visit.items){
      const lot=book.lots.find(x=>x.id===item.lotId);
      if(!lot||(lot.acquiredOn&&visit.date<lot.acquiredOn)||(lot.closedOn&&visit.date>lot.closedOn))throw Error("A data de uso precisa estar dentro do período da embalagem.");
    }
    return state;
  }
  function saveCostLot(state,input,{id,today,lotId=""}){
    const draft=clone(state),book=draft.costControl=costBook(draft);
    const old=book.lots.find(x=>x.id===lotId);
    if(lotId&&!old)throw Error("Embalagem não encontrada.");
    const name=costText(input.name,"Nome do produto",150,true),brand=costText(input.brand,"Marca",100);
    const unit=costText(input.unit,"Unidade",40),category=costText(input.category,"Categoria",100);
    const color=costText(input.color,"Cor / referência",100),batch=costText(input.batch,"Lote",100),supplier=costText(input.supplier,"Fornecedor",150);
    const qty=String(input.qty??"").trim()===""?null:number(input.qty,"Quantidade total",0.000001,1000000,unit==="un");
    const cost=String(input.cost??"").trim()===""?null:roundMoney(number(input.cost,"Valor pago",0,1000000));
    const acquiredOn=input.acquiredOn?costDate(input.acquiredOn,today,"Data da compra"):"";
    const openedOn=input.openedOn?costDate(input.openedOn,today,"Data de abertura"):"",expiry=input.expiry||"";
    if(expiry&&!isDate(expiry))throw Error("Validade inválida.");
    if(acquiredOn&&openedOn&&openedOn<acquiredOn)throw Error("Abertura anterior à compra.");
    if(old?.closedOn&&((acquiredOn&&acquiredOn>old.closedOn)||(openedOn&&openedOn>old.closedOn)))throw Error("Data posterior ao encerramento.");
    const notes=costText(input.notes,"Observações do produto",500);
    const lot={...old,id:old?.id||id(),name,brand,category,color,batch,supplier,unit,qty,cost,acquiredOn,openedOn,expiry,notes};
    if(old)book.lots[book.lots.indexOf(old)]=lot;else book.lots.push(lot);
    return validateCostBook(draft);
  }
  function closeCostLot(state,lotId,input,{today}){
    const draft=clone(state),book=draft.costControl=costBook(draft),lot=book.lots.find(x=>x.id===lotId);
    if(!lot)throw Error("Embalagem não encontrada.");
    lot.closedOn=costDate(input.closedOn,today,"Data de encerramento");
    if((lot.acquiredOn&&lot.closedOn<lot.acquiredOn)||(lot.openedOn&&lot.closedOn<lot.openedOn))throw Error("Encerramento anterior à compra.");
    lot.totalVisits=number(input.totalVisits,"Total real de atendimentos",1,1000000,true);
    return validateCostBook(draft);
  }
  function costVisitDetails(state,visit){
    const book=costBook(state);
    const rows=visit.items.map(item=>{
      const lot=book.lots.find(x=>x.id===item.lotId);
      if(!lot)return {...item,name:"Embalagem indisponível",cost:null};
      const stats=costLotStats(state,lot);
      return {...item,name:lot.name,brand:lot.brand,color:lot.color,batch:lot.batch,category:lot.category,unit:lot.unit,cost:stats.review?null:item.qty!==null?(stats.unit===null?null:item.qty*stats.unit):stats.estimatedUse};
    });
    const known=roundMoney(rows.reduce((sum,x)=>sum+(x.cost??0),0)),pending=rows.filter(x=>x.cost===null).length;
    return {rows,known,pending,total:pending?null:known,balance:!pending&&visit.charge!==null?roundMoney(visit.charge-known):null};
  }
  function saveCostVisit(state,input,{id,today,visitId=""}){
    const draft=clone(state),book=draft.costControl=costBook(draft),old=book.visits.find(x=>x.id===visitId);
    if(visitId&&!old)throw Error("Registro de consumo não encontrado.");
    const date=costDate(input.date,today,"Data do atendimento");
    const client=costText(input.client,"Referência da cliente",150),procedure=costText(input.procedure,"Procedimento",150),notes=costText(input.notes,"Observação",500);
    const charge=String(input.charge??"").trim()===""?null:roundMoney(number(input.charge,"Valor cobrado",0,1000000));
    if(!Array.isArray(input.items)||input.items.length<1||input.items.length>100)throw Error("Informe ao menos um produto utilizado.");
    const seen=new Set();
    const items=input.items.map(item=>{
      const lot=book.lots.find(x=>x.id===item.lotId);
      if(!lot||seen.has(item.lotId))throw Error("Selecione cada embalagem uma única vez por registro.");
      seen.add(item.lotId);
      return {lotId:lot.id,qty:String(item.qty??"").trim()===""?null:number(item.qty,"Quantidade utilizada",0.000001,1000000,lot.unit==="un"),occurrence:costText(item.occurrence,"Ocorrência observada",500)};
    });
    const visit={id:old?.id||id(),date,client,procedure,charge,notes,items};
    if(old)book.visits[book.visits.indexOf(old)]=visit;else book.visits.push(visit);
    return validateCostBook(draft);
  }
  return {addonRules:Addons,clientRegistrationDate,clientBirthdayMonthDay,clientDirectoryGroups,photoOpenAppointments,deletePhotoDraft,applyManualPriceChange,inspirationPriceChanges,applySecondaryLinkChanges,catalogRateDifferences,reconcileCatalogRates,serviceOpenAppointments,deleteServiceDraft,preservedArchivedAddonLinks,carryAdminAddons,assertAdminAddonDraft,clientFinancialRows,addClientEntry,canSettleClientCharge,settleClientCharge,dailyCashForecast,cardInfo,costBook,effectiveCostVisits,costLotStats,traceCostLot,saveCostLot,closeCostLot,costVisitDetails,saveCostVisit,dayNames,periodsOf,weeklyHours,workHours,fitsWorkPeriod,normalizeWorkDay,normalizeWeeklyHours,blocksOn,blocked,validateBlock,dayCapacity,expenseCategories,paymentDetails,fixedDue,fixedOccurrences,fixedReminders,centers,costCenter,adjustableReceipt,adjustmentBalance,addFinanceAdjustment,recurringClients,agendaMetrics,methods,discount,netPrice,number,serviceDuration,isDate,minutes,roundMoney,effectivePrice,parseRecipe,bookingQuote,inspirationQuote,compatibleAddons,addonLines,addonTotals,noteExtraMinutes,paymentAttention,overdueClientEntries,checkSlot,adminSlotWarnings,adminBookingAvailability,assertAdminBookingHold,pixAdvance,recordPixAdvance,refundPixAdvance,clientPaymentPolicy,setClientPaymentPolicy,bookingPaymentRequirement,bookingAdvancePercent,normalizeAttendance,attendanceProgress,updateAttendance,quickAttendance,changeStatus,completeAppointment,registerPurchase,safeCsvCell,validMonth,monthlyFinance,monthlyFinanceCSV,packageRows,usablePackage,usableStock,stockValue,activateTracking,openTrackedPackage,discardPackage};
});
