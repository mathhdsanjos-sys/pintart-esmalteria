"use strict";
(function(root,factory){const api=factory();if(typeof module==="object"&&module.exports)module.exports=api;else root.PintartAddons=Object.freeze(api);})(typeof window!=="undefined"?window:globalThis,function(){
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
});
