'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const R=require('../client/public/studio/rules.js');
const today='2026-12-27',at=today+'T12:00:00Z';
const state={
 services:[{id:'p',name:'Manutenção de alongamento',cat:'Alongamento',active:true,price:140,duration:60,maintenance:21,allowedAddons:['d','r'],addonRates:{d:{name:'Decoração tradicional',price:5,duration:5,addonMax:10,active:true}},replace:'p2'},{id:'p2',name:'Manutenção longa',active:true,price:150,duration:90,allowedAddons:['d']},{id:'d',name:'Decoração tradicional',active:true,addonOnly:true,price:5,duration:5,addonMax:10},{id:'r',name:'Reparo de canto',active:true,addonOnly:true,price:2,duration:2,addonMax:10},{id:'unused',name:'Sem uso',active:true,price:80,duration:60}],
 clients:[{id:'c',name:'Cliente fictícia',cashback:0,last:''}],stock:[],kits:[],ledger:[],revisions:[],settings:{serviceDisplayOrder:['p','d','r']},gallery:[{id:'g',name:'Inspiração',inspirationLinks:[{serviceId:'p',addons:[{id:'d',qty:2}]}]}],
 appointments:[{id:'a',client:'c',service:'p',date:'2027-01-03',time:'07:00',status:'Confirmado',price:150,duration:70,extras:0,addons:[{id:'d',name:'Decoração tradicional',qty:2,unitPrice:5,unitDuration:5}]}]
};
const source=fs.readFileSync(path.join(__dirname,'../client/public/studio/app.js'),'utf8');
const code=source.slice(source.indexOf('const archiveLabels='),source.indexOf('function cancelRevision('));
const ctx={state,StudioRules:R,structuredClone,today,e:x=>String(x),fmt:x=>x,btn:(label,act)=>label+':'+act,dialog:(title,body,handler)=>{ctx.lastDialog={title,body,handler}},StudioCloud:{portalWaitlist:async()=>({waitlist:ctx.waits||[]}),portalAdminList:async()=>ctx.requests||[]},masterCommit:async draft=>{ctx.state=draft}};
vm.createContext(ctx);vm.runInContext(code,ctx);
const call=js=>vm.runInContext(js,ctx);
const archived=call("archiveDraft('services','d',false,state,'"+at+"')");
assert.equal(archived.services.find(x=>x.id==='d').active,false);
assert.deepEqual(Array.from(archived.services.find(x=>x.id==='p').allowedAddons),['d','r']);
assert.deepEqual(archived.services.find(x=>x.id==='p').addonRates,state.services[0].addonRates);
assert.deepEqual(archived.appointments,state.appointments);assert.deepEqual(archived.gallery,state.gallery);
assert.ok(!R.compatibleAddons(archived,'p').some(x=>x.id==='d'));
assert.deepEqual(R.preservedArchivedAddonLinks(archived,archived.services[0]),['d']);
assert.throws(()=>R.deleteServiceDraft(archived,'d',at),/atendimento\(s\) em aberto/);
assert.throws(()=>R.deleteServiceDraft(state,'p',at),/atendimento\(s\) em aberto/);
const past=structuredClone(archived);past.appointments[0].date='2026-12-01';assert.throws(()=>R.deleteServiceDraft(past,'d',at),/em aberto/);
ctx.state=archived;const restored=call("archiveDraft('services','d',true,state,'"+at+"')");
assert.ok(R.compatibleAddons(restored,'p').some(x=>x.id==='d'));assert.deepEqual(restored.appointments,state.appointments);
const archivedPrimary=call("archiveDraft('services','p',false,state,'"+at+"')");
assert.throws(()=>R.bookingQuote(archivedPrimary,'c','p','2027-01-04',0),/serviço ativo/);
const completed=R.completeAppointment(archivedPrimary,'a',{today:'2027-01-03',id:()=> 'ledger-a',method:'Pix'});
assert.equal(completed.appointments[0].status,'Concluído');assert.equal(completed.ledger[0].amount,150);
const deleted=R.deleteServiceDraft(completed,'d',at);assert.equal(deleted.services.find(x=>x.id==='d').deletedAt,at);assert.equal(deleted.services.find(x=>x.id==='d').active,false);
assert.deepEqual(deleted.appointments,completed.appointments);assert.deepEqual(deleted.ledger,completed.ledger);assert.deepEqual(deleted.gallery,completed.gallery);
assert.deepEqual(deleted.services.find(x=>x.id==='p').allowedAddons,['r']);
assert.ok(!('d' in deleted.services.find(x=>x.id==='p').addonRates));assert.ok(!deleted.settings.serviceDisplayOrder.includes('d'));
ctx.state=deleted;assert.ok(!call("archiveRows('services').some(s=>s.id==='d')"));assert.throws(()=>call("archiveDraft('services','d',true,state)"),/indisponível/);
const deletedPrimary=R.deleteServiceDraft(deleted,'p',at);assert.equal(deletedPrimary.services.find(x=>x.id==='p').name,state.services[0].name);assert.deepEqual(deletedPrimary.ledger,completed.ledger);
assert.ok(R.deleteServiceDraft(state,'unused',at).services.find(x=>x.id==='unused').deletedAt);
ctx.state=state;call("deleteServiceRecord('d')");assert.match(ctx.lastDialog.body,/Arquivar agora/);assert.equal(ctx.lastDialog.handler,null);
ctx.state=archived;call("deleteServiceRecord('d')");assert.match(ctx.lastDialog.body,/já está arquivado/);assert.doesNotMatch(ctx.lastDialog.body,/Arquivar agora/);
assert.match(source,/data-preserved-inspiration/);
(async()=>{
 ctx.requests=[{status:'Solicitado',service_id:'p',addons:[{id:'d'}]}];assert.equal(await call("servicePendingPortal(state.services.find(x=>x.id==='d'))"),true);
 ctx.requests=[{status:'Solicitado',service_id:'p',addons:[{id:'d'}],payment_expires_at:'2000-01-01T00:00:00Z'}];assert.equal(await call("servicePendingPortal(state.services.find(x=>x.id==='d'))"),false);
 ctx.waits=[{status:'Ofertada',service_id:'p',addons:[{id:'d'}],expires_at:'2099-01-01T00:00:00Z'}];assert.equal(await call("servicePendingPortal(state.services.find(x=>x.id==='d'))"),true);
 // Customer portal must not display the archived composition as bookable.
 const customer=fs.readFileSync(path.join(__dirname,'../client/public/studio/cliente.js'),'utf8');
 const customerCode=customer.slice(customer.indexOf(' function inspirationServices('),customer.indexOf(' function startInspirationBooking('));
 const valid={id:'p',price:140,duration:60,addons:[{id:'d',price:5,duration:5,max_qty:10}]};
 const alternative={id:'p2',price:150,duration:90,addons:[]};
 const photo={kind:'studio',inspiration_links:[{serviceId:'p',addons:[{id:'d',qty:2}]},{serviceId:'p2',addons:[]}]};
 const cc={photo,services:[valid,alternative],publicServices:()=>cc.services};vm.createContext(cc);vm.runInContext(customerCode,cc);
 assert.deepEqual(Array.from(vm.runInContext('inspirationServices(photo).map(s=>s.id)',cc)),['p','p2']);
 cc.services=[{...valid,addons:[]},alternative];assert.deepEqual(Array.from(vm.runInContext('inspirationServices(photo).map(s=>s.id)',cc)),['p2']);
 console.log('PASS: arquivamento com vínculos intactos, restauração, proteção de atendimentos, conclusão e recibos, exclusão lógica, reservas e composição do catálogo.');
})().catch(e=>{console.error(e);process.exitCode=1});
