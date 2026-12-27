'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const src=fs.readFileSync(require.resolve('../client/public/studio/app.js'),'utf8');
const callbacks={};
const mock={document:{addEventListener:(name,fn)=>callbacks[name]=fn},state:{},masterBusy:false,StudioCloud:{hasPending:()=>false,isBlocked:()=>false},page:'services',tab:'',filter:'',modalEl:{classList:{contains:()=>true}},serviceDrag:null};
vm.createContext(mock);
const start=src.indexOf("document.addEventListener('pointerdown',ev=>{\n if(!state||masterBusy");
const end=src.indexOf("document.addEventListener('pointermove'",start);
assert.ok(start>=0&&end>start);
vm.runInContext(src.slice(start,end),mock);
let capture=0;
function simulate({category=true,handle=false,pointerType='mouse',interactive=false}={}){
 const grid={dataset:category?{categoryReorder:'main'}:{},hasAttribute:()=>true};
 const card={parentElement:grid,setPointerCapture:()=>capture++};
 const h={setPointerCapture:()=>capture++};
 const target={closest:s=>s==='[data-service-reorder]'?(handle?h:null):s==='[data-service-order-id]'?card:interactive?{}:null};
 mock.serviceDrag=null;capture=0;
 callbacks.pointerdown({target,pointerType,button:0,isPrimary:true,pointerId:1,clientX:5,clientY:5});
 return {capture,started:!!mock.serviceDrag};
}
for(const pointerType of ['mouse','touch','pen']){
 assert.deepEqual(simulate({pointerType}),{capture:0,started:false},'Clique da seta/título não pode ser capturado pelo arraste');
 assert.deepEqual(simulate({pointerType,handle:true}),{capture:1,started:true},'Seis pontos continuam arrastáveis');
}
assert.deepEqual(simulate({category:false}),{capture:1,started:true},'Arraste dos cartões de serviço com mouse preservado');
assert.deepEqual(simulate({category:false,interactive:true}),{capture:0,started:false},'Botões do serviço não iniciam arraste');
console.log('OK: seta/título livres para expansão; arraste por seis pontos em mouse, toque e caneta; cartões e ações preservados.');
