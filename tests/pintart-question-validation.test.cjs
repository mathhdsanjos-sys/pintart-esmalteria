"use strict";
const {test}=require("node:test"),assert=require("node:assert/strict"),vm=require("node:vm"),fs=require("node:fs"),path=require("node:path");
const source=fs.readFileSync(path.join(__dirname,"../client/public/studio/forms-ui.js"),"utf8");
const env={window:{},CSS:{escape:x=>x},Error};
vm.runInNewContext(source.replace("window.PintartForms=Object.freeze({","window.validation={getAnswers,showQuestionError,questionRows};window.PintartForms=Object.freeze({"),env);
const {getAnswers,showQuestionError,questionRows}=env.window.validation;
const f=(id,label,extra={})=>({id,label,type:"text",required:true,section:"Geral",photo_max:3,...extra});
function fixture(fields){
 const pane={scrollTop:500,getBoundingClientRect:()=>({top:100})},generic={hidden:false};
 const nodes=new Map();
 const control=(props={})=>{const attributes={};return {value:"",...props,setAttribute:(k,v)=>attributes[k]=v,getAttribute:k=>attributes[k]??null,removeAttribute:k=>delete attributes[k]};};
 for(const [i,field] of fields.entries()){
  const inputs=field.type==="multi"?(field.options||[]).map(value=>control({type:"checkbox",value,checked:false})):field.type==="photo"?[]:[control()];
  const photo=field.photo||field.type==="photo"?control({type:"file",files:[]}):null;
  const note={id:"pf-question-error-"+i,hidden:true,textContent:""};
  const classes=new Set();
  const q={field,inputs,photo,note,hidden:false,focused:false,classes,classList:{add:x=>classes.add(x),remove:x=>classes.delete(x)},
   focus(opts){this.focused=true;assert.equal(opts.preventScroll,true)},
   closest:()=>pane,getBoundingClientRect:()=>({top:130+i*100-500}),
   querySelector(s){return s===".pf-question-error"?note:s==="[data-pf-photo]"?photo:s==='[name="answer"]'?inputs[0]||null:null;},
   querySelectorAll(s){return s==='[name="answer"],[data-pf-photo]'?[...inputs,...(photo?[photo]:[])]:s==='input[name="answer"]:checked'?inputs.filter(x=>x.checked):s==='[name="answer"]'?inputs:s==="[data-pf-photo]"?(photo?[photo]:[]):s==='[aria-invalid="true"]'?[...inputs,...(photo?[photo]:[])].filter(x=>x.getAttribute("aria-invalid")==="true"):[];}
  };
  nodes.set(field.id,q);
 }
 const sections=[{hidden:false,querySelector:()=>[...nodes.values()].find(q=>!q.hidden)}];
 const d={querySelector(s){if(s===".pf-error")return generic;const m=s.match(/^\[data-pf-field="([^"]+)"\]$/);return m?nodes.get(m[1]):null;},
  querySelectorAll(s){return s===".pf-invalid"?[...nodes.values()].filter(q=>q.classes.has("pf-invalid")):s==="[data-pf-section]"?sections:[];},contains:q=>[...nodes.values()].includes(q)};
 return {d,nodes,pane,generic};
}
function missing(x,fields,expected,pattern){
 let issue;try{getAnswers(x.d,fields,true)}catch(e){issue=e}
 assert.ok(issue);assert.equal(issue.question,x.nodes.get(expected));assert.match(issue.message,pattern);
 assert.equal(showQuestionError(x.d,issue),true);
 const q=x.nodes.get(expected);
 assert.equal(q.note.hidden,false);assert.match(q.note.textContent,pattern);
 assert.ok(q.classes.has("pf-invalid"));assert.ok(q.focused);assert.equal(x.generic.hidden,true);
 return q;
}
test("first missing visible field is targeted, including branch, text and multi-select",()=>{
 const fields=[f("parent","Já fez alongamento?",{type:"yesno"}),f("branch","Quando?",{when:{field:"parent",equals:"Sim"}}),f("uv","Sensibilidade UV?",{type:"yesno"}),f("multi","Cuidados?",{type:"multi",options:["Creme","Óleo"]}),f("notes","Observações",{required:false})];
 const x=fixture(fields),get=id=>x.nodes.get(id);
 assert.match(questionRows(fields),/tabindex="-1"/);assert.match(questionRows(fields),/role="alert" hidden/);
 get("notes").inputs[0].value="Manter";
 get("parent").inputs[0].value="Sim";
 const branch=missing(x,fields,"branch",/Quando/);
 assert.equal(branch.inputs[0].getAttribute("aria-invalid"),"true");
 assert.equal(branch.inputs[0].getAttribute("aria-describedby"),branch.note.id);
 assert.equal(x.pane.scrollTop,118);
 get("parent").inputs[0].value="Não";getAnswers(x.d,fields);
 assert.equal(branch.hidden,true);assert.equal(branch.note.hidden,true);assert.equal(branch.inputs[0].getAttribute("aria-invalid"),null);
 const uv=missing(x,fields,"uv",/Sensibilidade UV/);
 get("notes").inputs[0].value="Manter resposta";getAnswers(x.d,fields);
 assert.ok(uv.classes.has("pf-invalid"),"unrelated input must not remove the pending highlight");
 uv.inputs[0].value="Não";getAnswers(x.d,fields);assert.ok(!uv.classes.has("pf-invalid"));
 const multi=missing(x,fields,"multi",/Cuidados/);
 assert.equal(multi.inputs[1].getAttribute("aria-invalid"),"true");
 multi.inputs[0].checked=true;const state=getAnswers(x.d,fields,true);
 assert.equal(state.answers.notes,"Manter resposta");assert.equal(state.answers.branch,undefined);assert.equal(state.answers.parent,"Não");
 assert.equal(state.answers.multi[0],"Creme");assert.equal(x.d.querySelectorAll(".pf-invalid").length,0);
});
test("text and mandatory photos follow form order and attach errors to the right controls",()=>{
 const fields=[f("both","Conte sobre a mão",{photo:true,photo_required:true}),f("photo","Mão direita",{type:"photo",photo:true}),f("optional","Foto opcional",{type:"photo",photo:true,required:false})];
 const x=fixture(fields),both=x.nodes.get("both");
 missing(x,fields,"both",/Responda: Conte/);
 assert.equal(both.inputs[0].getAttribute("aria-invalid"),"true");assert.equal(both.photo.getAttribute("aria-invalid"),null);
 both.inputs[0].value="Tudo bem";getAnswers(x.d,fields);
 missing(x,fields,"both",/foto obrigatória/);assert.equal(both.inputs[0].getAttribute("aria-invalid"),null);assert.equal(both.photo.getAttribute("aria-invalid"),"true");
 both.photo.files=[{}];getAnswers(x.d,fields);
 const photo=missing(x,fields,"photo",/Mão direita/);
 photo.photo.files=[{},{},{},{}];getAnswers(x.d,fields);
 missing(x,fields,"photo",/Quantidade de fotos excedida/);
 photo.photo.files=[{}];assert.equal(getAnswers(x.d,fields,true).answers.both,"Tudo bem");assert.equal(x.d.querySelectorAll(".pf-invalid").length,0);
});
