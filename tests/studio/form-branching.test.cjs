const fs=require('node:fs'),vm=require('node:vm'),assert=require('node:assert/strict');const c={window:{},CSS:{escape:s=>s}};const source=fs.readFileSync(require('node:path').resolve(__dirname,'../../client/public/studio/forms-ui.js'),'utf8').replace(/\}\)\(\);\s*$/, 'window.__test={activeValue,validateBranch,questionRows,getAnswers,locked};})();');vm.runInNewContext(source,c);const {activeValue,validateBranch,questionRows,getAnswers,locked}=c.window.__test;
const f=(id,type,section,when,opts=[])=>({id,label:id,section,type,required:true,photo:false,photo_required:false,photo_max:1,options:opts,...(when?{when}:{})});
const fields=[f("root","yesno","Início"),f("past","single","Experiência",{field:"root",equals:"Sim"},["Gel","Fibra"]),f("gel","multi","Detalhes",{field:"past",equals:"Gel"},["Coceira","Dor"]),f("detail","text","Detalhes",{field:"gel",equals:"Coceira",operator:"includes"}),f("new","text","Primeira vez",{field:"root",equals:"Não"}),f("end","text","Final")];
fields.forEach((f,i)=>validateBranch(f,fields.slice(0,i)));assert.throws(()=>validateBranch({...fields[1],when:{field:"root",equals:"Talvez"}},[fields[0]]));assert.throws(()=>validateBranch({...fields[0],when:{field:"past",equals:"Gel"}},[]));assert.match(questionRows(fields),/data-pf-section/);
const nodes=fields.map(f=>({f,hidden:false,inputs:f.type==="multi"?f.options.map(value=>({type:"checkbox",value,checked:false})):[{type:"text",value:""}],photo:{type:"file",value:"",files:[]},querySelector(s){if(s==="[data-pf-photo]")return this.photo;return this.inputs[0]},querySelectorAll(s){if(s.includes(":checked"))return this.inputs.filter(x=>x.checked);return [...this.inputs,this.photo]}}));
const sections=[...new Set(fields.map(f=>f.section))].map(section=>({hidden:false,querySelector(){return nodes.find(n=>n.f.section===section&&!n.hidden)}}));
const d={querySelector(sel){return nodes.find(n=>sel.includes('"'+n.f.id+'"'))},querySelectorAll(sel){return sel==='[data-pf-section]'?sections:[]}};
const n=id=>nodes.find(n=>n.f.id===id),val=(id,v)=>n(id).inputs[0].value=v;getAnswers(d,fields);assert(n("past").hidden&&n("new").hidden);
val("root","Sim");val("past","Gel");n("gel").inputs[0].checked=true;val("detail","Resposta");getAnswers(d,fields);assert(!n("detail").hidden&&n("new").hidden);
n("detail").photo.value="photo.jpg";val("root","Não");getAnswers(d,fields);assert(n("detail").hidden&&!n("new").hidden);assert.equal(n("detail").inputs[0].value,"");assert.equal(n("detail").photo.value,"");assert.equal(n("gel").inputs[0].checked,false);assert.equal(sections[1].hidden,true);assert.throws(()=>getAnswers(d,fields,true),/new/);val("new","Primeira vez");val("end","Tudo");const res=getAnswers(d,fields,true);assert.deepEqual(Object.keys(res.answers).sort(),["end","new","root"]);assert.equal(activeValue(fields[3],{gel:["Coceira"]},new Set()),false);console.log("PASS: conditional equality, nested branch, multiselect, clearing hidden values/photos, hidden sections, visible required fields, invalid dependencies");

assert.match(questionRows(fields),/for="pf-answer-0"/);
assert.match(questionRows(fields),/aria-labelledby="pf-question-title-0" aria-required="true"/);
assert.match(questionRows(fields),/role="group" aria-labelledby="pf-question-title-2"/);
const formButtons=[{disabled:false,hasAttribute:()=>false},{disabled:true,hasAttribute:()=>false}],formInputs=[{disabled:false},{disabled:true}],errorField={hidden:true,scrollIntoView(){}};
const fakeDialog={dataset:{},isConnected:true,querySelectorAll(sel){return sel==="button"?formButtons:formInputs.filter(x=>!x.disabled)},querySelector(){return errorField}};
(async()=>{
  let finish;const pending=locked(fakeDialog,()=>new Promise(resolve=>{finish=resolve}),true);
  assert.equal(formInputs[0].disabled,true);assert.equal(formButtons[0].disabled,true);
  await locked(fakeDialog,()=>{throw Error("duplicate submission")},true); // busy guard
  finish();await pending;
  assert.equal(formInputs[0].disabled,false);assert.equal(formInputs[1].disabled,true);assert.equal(formButtons[0].disabled,false);assert.equal(formButtons[1].disabled,true);
  await locked(fakeDialog,async()=>{throw Error("validation error")},true);
  assert.equal(errorField.hidden,false);assert.equal(formInputs[0].disabled,false);assert.equal(formButtons[0].disabled,false);
  console.log("PASS: accessible labels; answer controls locked during async operations and restored after success or error");
})().catch(err=>{console.error(err);process.exitCode=1;});
