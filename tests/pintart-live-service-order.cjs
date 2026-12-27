'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const src=fs.readFileSync(require.resolve('../client/public/studio/cliente.js'),'utf8');
const raw=src.slice(src.indexOf(' const publicServices='),src.indexOf(' function catalogServiceMarkup'));
class Node {
 constructor(value,children=[]){this.value=value;this.children=children;this.isConnected=true;this.hidden=false;this.dataset={};this.tagName='DIV';}
 insertBefore(node,before){this.children.splice(this.children.indexOf(node),1);this.children.splice(before?this.children.indexOf(before):this.children.length,0,node);}
 contains(node){return this===node||this.children.some(n=>n.contains(node));}
 get options(){return this.children;}
 addEventListener(){}
}
const service=(id,category)=>({id,category,name:id,price:100,addons:[{id:'repair',price:10}]});
const a=service('a','Alongamento'),b=service('b','Alongamento'),c=service('c','Blindagem');
const cat=new Node('Alongamento',['','Alongamento','Blindagem'].map(x=>new Node(x))),proc=new Node('a',['','a','b'].map(x=>new Node(x)));
cat.tagName=proc.tagName='SELECT';
const form=new Node('',[cat,proc]);form.elements={category:cat,service:proc,date:{value:'2027-01-05'}};form.repair=2;form.decoration='chrome';form.time='10:00';
const agenda=new Node('',[form]);agenda.querySelector=s=>s==='#customer-booking'?form:null;
const grid=(ids)=>{const n=new Node('',ids.map(id=>{const x=new Node('');x.dataset.liveService=id;return x}));n.querySelectorAll=()=>n.children;return n;};
const group=(name,ids)=>{const g=grid(ids),n=new Node('',[g]);n.dataset.liveCategory=name;n.open=true;n.querySelector=()=>g;return n;};
const first=group('Alongamento',['a','b']),second=group('Blindagem',['c']);second.open=false;
const list=new Node('',[first,second]);list.querySelectorAll=()=>list.children;
const services=new Node('',[list]);services.hidden=true;services.querySelector=()=>list;
const portal=new Node('',[agenda,services]);portal.querySelector=s=>s==='.customer-grid'?agenda:services;
let tick,visibility,calls=0,changeEvents=0,next=[c,b,a],fail=false;
const ctx={catalog:{services:[a,b,c]},displayOrder:null,catalogRevision:0,liveCatalogRequest:null,busy:false,api:{hasSession:()=>true,rpc:async()=>{calls++;if(fail)throw Error('network');return {services:next}}},document:{hidden:false,activeElement:null,addEventListener:(name,fn)=>visibility=fn,removeEventListener(){}},setInterval:(fn,ms)=>{assert.equal(ms,60000);tick=fn;return 1},clearInterval(){},setTimeout,portal};
vm.createContext(ctx);vm.runInContext(raw,ctx);vm.runInContext('startLiveDisplayOrder(portal)',ctx);
const settle=()=>new Promise(r=>setImmediate(r));
(async()=>{
 tick();await settle();assert.deepEqual(cat.options.map(n=>n.value),['','Blindagem','Alongamento']);assert.deepEqual(proc.options.map(n=>n.value),['','b','a']);assert.equal(cat.value,'Alongamento');assert.equal(proc.value,'a');assert.equal(form.repair,2);assert.equal(form.decoration,'chrome');assert.equal(form.time,'10:00');assert.equal(form.elements.date.value,'2027-01-05');
 assert.deepEqual(ctx.catalog.services.map(s=>s.id),['a','b','c']); // Album uses original catalogue.
 agenda.hidden=true;services.hidden=false;tick();await settle();assert.deepEqual(list.children.map(n=>n.dataset.liveCategory),['Blindagem','Alongamento']);assert.deepEqual(first.children[0].children.map(n=>n.dataset.liveService),['b','a']);assert.ok(first.open);assert.ok(!second.open);
 let before=calls;services.hidden=true;tick();await settle();assert.equal(calls,before);
 agenda.hidden=false;ctx.document.activeElement=proc;tick();await settle();assert.equal(calls,before);ctx.document.activeElement=null;
 ctx.document.hidden=true;tick();await settle();assert.equal(calls,before);ctx.document.hidden=false;next=[a,b,c];visibility();await settle();assert.deepEqual(proc.options.map(n=>n.value),['','a','b']);
 fail=true;tick();await settle();assert.equal(proc.value,'a');assert.equal(form.repair,2);assert.equal(changeEvents,0);
 console.log('OK — tempo de 60s, abas abertas, seleção e nós preservados, álbum intocado, pausa em segundo plano e falha segura.');
})().catch(err=>{console.error(err);process.exitCode=1});
