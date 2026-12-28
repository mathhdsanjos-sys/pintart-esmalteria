const test=require("node:test"),assert=require("node:assert/strict"),fs=require("node:fs"),vm=require("node:vm"),path=require("node:path");
const root=path.resolve(__dirname,".."),forms=fs.readFileSync(path.join(root,"client/public/studio/forms-ui.js"),"utf8");
const helpers=(confirm)=>{const env={window:{},confirm,structuredClone,Date,Intl};vm.runInNewContext(forms.replace("window.PintartForms=Object.freeze({","window.helpers={templateList,bindTemplates};window.PintartForms=Object.freeze({"),env);return env.window.helpers;};
const model={id:"test",revision:1,title:"Teste temporário",kind:"customer_form",fields:[],can_delete:true};
test("Delete is displayed only for unused and unpublished models",()=>{
 const h=helpers(()=>true),ctx={services:[]};
 assert.match(h.templateList([model],ctx),/data-delete-template="test"/);
 assert.doesNotMatch(h.templateList([{...model,can_delete:false}],ctx),/data-delete-template/);
 assert.doesNotMatch(h.templateList([{...model,can_delete:undefined}],ctx),/data-delete-template/);
 assert.doesNotMatch(h.templateList([{...model,kind:"anamnesis",portal_published_at:"2026-12-28"}],ctx),/data-delete-template/);
});
test("Explicit confirmation and revision are required for deletion",async()=>{
 for(const consent of [false,true]){const h=helpers(()=>consent),calls=[],button={dataset:{deleteTemplate:"test"},disabled:false},target={dataset:{},querySelectorAll:s=>s==="[data-delete-template]"||s==="button"?[button]:[],isConnected:true};let refreshed=0;
 h.bindTemplates(target,[model],{api:async(a,args)=>calls.push({a,id:args.id,revision:args.revision})},()=>{refreshed++});
 await button.onclick();assert.equal(calls.length,consent?1:0);assert.equal(refreshed,consent?1:0);if(consent)assert.deepEqual(calls[0],{a:"template_delete",id:"test",revision:1});}
});
test("All three published entry pages configure fixed scale, while forms retain vertical scrolling",()=>{
 for(const name of ["cliente.html","index.html","bio.html"]){const html=fs.readFileSync(path.join(root,"client/public/studio",name),"utf8");assert.match(html,/name="viewport"[^>]*minimum-scale=1,maximum-scale=1,user-scalable=no/);}
 const css=fs.readFileSync(path.join(root,"client/public/studio/forms-ui.css"),"utf8");assert.match(css,/overflow-y:auto;overscroll-behavior:contain;touch-action:pan-y/);
});
