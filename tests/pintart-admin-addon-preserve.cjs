'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const R=require('../client/public/studio/rules.js');
const base=(id,name,price,duration,allowedAddons,addonRates={})=>({id,name,price,duration,active:true,allowedAddons,addonRates});
const addon=(id,name,price,duration,addonMax=10)=>({id,name,price,duration,addonMax,active:true,addonOnly:true});
const state={services:[
 base('s21','Manutenção de 14 a 21 dias',140,60,['repair','nail','chrome']),
 base('s35','Manutenção de 29 a 35 dias',160,90,['repair','nail','chrome'],{repair:{price:2,duration:2,addonMax:10},nail:{price:12,duration:7,addonMax:10},chrome:{price:45,duration:20,addonMax:10}}),
 base('other','Outra modalidade',100,50,['repair','chrome2'],{repair:{price:3,duration:4,addonMax:2}}),
 base('none','Sem adicionais',80,50,[]),base('ambiguous','Ambíguo',90,50,['chrome2','chrome3']),
 addon('repair','Reparo de canto',1.5,5),addon('nail','Reposição de unha',10,5),addon('chrome','Pó cromado',30,10),
 addon('chrome2','Pó cromado',20,15),addon('chrome3','Pó cromado',25,15)
],clients:[{id:'c',name:'Cliente fictícia'}],settings:{start:'07:00',end:'18:00',days:'Quarta',portalCategoryConfig:[{name:'Outra',order:2,visible:false},{name:'Alongamento',order:1,visible:true},{name:'Vazia',order:3,visible:false}],serviceDisplayOrder:['s35','s21']},appointments:[],revisions:[],gallery:[]};
state.services.forEach(s=>{s.cat=['s21','s35','none'].includes(s.id)?'Alongamento':'Outra'});
state.services.push({...base('arch','Arquivado',90,60,[]),cat:'Outra',archivedAt:'2026-01-01'});
const selection=[{id:'repair',qty:2},{id:'nail',qty:3},{id:'chrome',qty:1}];
let next=R.carryAdminAddons(state,'s35',selection);
assert.deepEqual(next.selected.map(({id,qty})=>({id,qty})),selection);assert.deepEqual(next.pending,[]);
assert.deepEqual([R.bookingQuote(state,'c','s35','2026-12-30',0,next.selected).price,R.bookingQuote(state,'c','s35','2026-12-30',0,next.selected).duration],[245,135]);
let other=R.carryAdminAddons(state,'other',next.selected);
assert.equal(other.selected.find(x=>x.id==='chrome2').qty,1);assert.equal(other.pending[0].id,'nail');assert.equal(other.pending[0].qty,3);assert.throws(()=>R.assertAdminAddonDraft(other.pending));
let back=R.carryAdminAddons(state,'s21',[...other.selected,...other.pending]);assert.deepEqual(back.selected.sort((a,b)=>a.id.localeCompare(b.id)).map(({id,qty})=>({id,qty})),selection.slice().sort((a,b)=>a.id.localeCompare(b.id)));
let none=R.carryAdminAddons(state,'none',selection);assert.equal(none.pending.length,3);assert.equal(none.selected.length,0);
assert.equal(R.carryAdminAddons(state,'ambiguous',[{id:'chrome',qty:1}]).pending.length,1);
const cap=R.carryAdminAddons(state,'other',[{id:'repair',qty:3}]);assert.equal(cap.selected[0].qty,3);assert.throws(()=>R.bookingQuote(state,'c','other','2026-12-30',0,cap.selected));
assert.equal(R.carryAdminAddons(state,'s35',[{id:'nail',qty:0}]).selected.length,0);
const slotDate='2026-12-30',agendaFixture=structuredClone(state);
agendaFixture.settings.agendaExceptions=[{date:slotDate,enabled:true,start:'07:00',end:'18:00',periods:[{start:'07:00',end:'12:00'},{start:'13:00',end:'18:00'}]}];
agendaFixture.settings.agendaBlocks=[{id:'b',date:slotDate,start:'10:00',end:'10:30'}];
agendaFixture.appointments=[{id:'a',date:slotDate,time:'07:00',duration:83,status:'Confirmado'},{id:'canceled',date:slotDate,time:'13:00',duration:30,status:'Cancelado'}];
const holds=[{date:slotDate,time:'14:00',duration:60,payment_required:true,status:'Solicitado',payment_expires_at:null},{date:slotDate,time:'16:00',duration:60,payment_required:true,status:'Solicitado',payment_expires_at:'2026-12-01T00:00:00Z'}];
holds.push({date:slotDate,time:'17:30',duration:30,status:'Solicitado'},{date:slotDate,time:'15:00',duration:60,status:'Solicitado',kind:'cancel'});
const now=Date.parse('2026-12-27T10:00:00Z');
const availability=R.adminBookingAvailability(agendaFixture,slotDate,60,holds,0,now);
const times=availability.slots.map(x=>x.time);
assert.ok(times.includes('08:23'));assert.ok(times.includes('13:00'));assert.ok(times.includes('15:00'));assert.ok(times.includes('16:00'));assert.ok(!times.includes('17:00'));
for(const t of ['07:00','08:15','09:15','10:00','11:15','12:00','13:15','14:00','17:15'])assert.ok(!times.includes(t),t);
assert.throws(()=>R.assertAdminBookingHold(holds,slotDate,'13:45',60,now),/pré-reservado/);
assert.doesNotThrow(()=>R.assertAdminBookingHold(holds,slotDate,'16:00',60,now));
assert.ok(R.adminBookingAvailability(agendaFixture,slotDate,120,holds,0,now).slots.length<times.length);
assert.ok(!R.adminBookingAvailability(agendaFixture,'2026-12-27',60,holds,0,now).slots.length);
// Exercise the actual booking UI event handlers without any database or browser.
const app=fs.readFileSync(path.join(__dirname,'../client/public/studio/app.js'),'utf8');
const orderCode=app.slice(app.indexOf('const serviceOpenCategories='),app.indexOf('async function commitServiceOrder('));
const code=app.slice(app.indexOf('function addonSelection('),app.indexOf('function pixAppointmentPanel('));
const fields=new Map();let handler,submit,committed,quoteText='',pendingText='',serial=0;
const listener={},targetListeners={},categoryElem={value:'Alongamento',addEventListener:(k,f)=>listener['category_'+k]=f};const serviceElem={value:'s21',addEventListener:(k,f)=>listener[k]=f};
const orderListeners={},orderContent={};const orderPanel={querySelector:()=>orderContent,querySelectorAll:()=>[],addEventListener:(k,f)=>orderListeners[k]=f};
const agendaListeners={},slotContent={querySelectorAll:()=>[]},agendaPanel={querySelector:()=>slotContent,addEventListener:(k,f)=>agendaListeners[k]=f};
const dateElem={value:'2026-12-30'},timeElem={value:''};
const formObj={isConnected:true,elements:{service:serviceElem,category:categoryElem,date:dateElem,time:timeElem},querySelectorAll:()=>[...fields].map(([id,value])=>({dataset:{adminAddon:id},value:String(value)})),addEventListener:(k,f)=>listener['frm_'+k]=f};
const pendingNode={set innerHTML(v){pendingText=v}};
const target={set innerHTML(v){fields.clear();for(const m of v.matchAll(/data-admin-addon="([^"]+)"[^>]+value="([^"]+)"/g))fields.set(m[1],Number(m[2]));},querySelector:()=>pendingNode,addEventListener:(k,f)=>targetListeners[k]=f};
const quote={set innerHTML(v){quoteText=v},get innerHTML(){return quoteText},set textContent(v){quoteText=v}};
const v=()=>({client:'c',service:serviceElem.value,date:dateElem.value,time:timeElem.value,status:'Confirmado',extras:'0',notes:''});
const ctx={StudioRules:R,state,document:{getElementById:id=>({'modalForm':formObj,'quote':quote,'admin-booking-addons':target,'admin-booking-order':orderPanel,'admin-booking-agenda':agendaPanel}[id])},modalEl:{querySelector:()=>formObj},activeRows:(type,source=state)=>source[type].filter(x=>!x.archivedAt),archiveRows:(type,source=state)=>source[type],client:id=>state.clients.find(x=>x.id===id),service:id=>state.services.find(x=>x.id===id),select:()=>'',field:()=>'',area:()=>'',form:(t,f,h)=>{submit=h;assert.match(f,/admin-booking-order/)},values:v,notify:()=>{},money:x=>String(x),e:x=>String(x),portalPhoto:'',date:'2026-12-30',today:'2026-12-27',structuredClone,id:()=>String(++serial),masterBusy:false,portalLoading:false,workspaceEpoch:0,portalRows:[],portalRowsError:'',lastSaved:'',hydrate:x=>x,mins:R.minutes,attendanceNow:()=> '10:00',StudioCloud:{hasSession:()=>true,hasPending:()=>false,isBlocked:()=>false,portalAdminList:async()=>[],load:async()=>ctx.state},masterCommit:async (draft,message,after)=>{committed=draft;ctx.state=draft;after?.()},window:{confirm:()=>true},render:()=>{},close:()=>{}};
vm.createContext(ctx);vm.runInContext(orderCode+'\n'+code+'\nbooking();',ctx);
assert.deepEqual(Array.from(vm.runInContext('adminBookingCategories()',ctx)),['Alongamento','Outra']);
assert.deepEqual(Array.from(vm.runInContext('adminBookingProcedures("Alongamento").map(s=>s.id)',ctx)),['s35','s21','none']);
assert.deepEqual(Array.from(vm.runInContext('adminBookingProcedures("Outra").map(s=>s.id)',ctx)),['other','ambiguous']);
assert.match(orderContent.innerHTML,/Manutenção de 29 a 35 dias/);
assert.doesNotMatch(orderContent.innerHTML,/Arquivado/);
const switchTo=x=>{serviceElem.value=x;listener.change()};
fields.set('repair',2);fields.set('nail',3);fields.set('chrome',1);listener.frm_input();
switchTo('s35');assert.deepEqual(Object.fromEntries(fields),{repair:2,nail:3,chrome:1});assert.match(quoteText,/245.*135 min/);
categoryElem.value='Outra';listener.category_change();assert.equal(serviceElem.value,'other');assert.equal(fields.get('chrome2'),1);assert.match(pendingText,/Reposição de unha × 3/);assert.match(quoteText,/sem vínculo/);
(async()=>{await assert.rejects(()=>submit(v()),/sem vínculo/);assert.equal(committed,undefined);
categoryElem.value='Alongamento';listener.category_change();switchTo('s21');assert.deepEqual(Object.fromEntries(fields),{repair:2,nail:3,chrome:1});
await orderListeners['booking-reorder']({detail:{kind:'service',from:'s21',to:'s35'}});assert.equal(serviceElem.value,'s21');assert.deepEqual(Object.fromEntries(fields),{repair:2,nail:3,chrome:1});assert.equal(committed.settings.serviceDisplayOrder[0],'s21');
await orderListeners['booking-reorder']({detail:{kind:'category',from:'Outra',to:'Alongamento'}});assert.equal(committed.settings.portalCategoryConfig[0].name,'Outra');assert.equal(committed.settings.portalCategoryConfig[0].visible,false);assert.equal(committed.settings.portalCategoryConfig.at(-1).name,'Vazia');assert.equal(categoryElem.value,'Alongamento');assert.equal(serviceElem.value,'s21');assert.equal(fields.get('nail'),3);
// Another device changes only display order while the manual booking stays open.
ctx.state=structuredClone(ctx.state);ctx.state.settings.serviceDisplayOrder=['s35','s21','none','other','ambiguous'];ctx.state.settings.portalCategoryConfig=ctx.state.settings.portalCategoryConfig.map(c=>c.name==='Alongamento'?{...c,order:1}:c.name==='Outra'?{...c,order:2}:c);
listener['frm_admin-live-order']();assert.equal(categoryElem.value,'Alongamento');assert.equal(serviceElem.value,'s21');assert.deepEqual(Object.fromEntries(fields),{repair:2,nail:3,chrome:1});

categoryElem.value='Outra';listener.category_change();targetListeners.click({target:{closest:()=>({dataset:{discardAdminAddon:'0'}})}});assert.equal(pendingText,'');
const button=(name,dataset={})=>({target:{closest:()=>({hasAttribute:n=>n===name,dataset,disabled:false})}});
await assert.rejects(()=>submit(v()),/Consulte a agenda/);
await agendaListeners.click(button('data-booking-check'));assert.match(slotContent.innerHTML,/data-booking-time="07:00"/);
await agendaListeners.click(button('data-booking-time',{bookingTime:'07:00'}));assert.equal(timeElem.value,'07:00');
// Changing quantity after consultation makes the old slot invalid until consulted again.
fields.set('repair',1);listener.frm_input();assert.equal(timeElem.value,'');await assert.rejects(()=>submit(v()),/Consulte a agenda/);
await agendaListeners.click(button('data-booking-check'));await agendaListeners.click(button('data-booking-time',{bookingTime:'07:00'}));assert.equal(timeElem.value,'07:00');
// A competing booking appearing at confirmation must not become an accidental overlap.
ctx.state.appointments.push({id:'concurrent',date:slotDate,time:'07:00',duration:60,status:'Confirmado'});
await assert.rejects(()=>submit(v()),/não está mais disponível/);assert.equal(timeElem.value,'');
ctx.state.appointments=[];await agendaListeners.click(button('data-booking-check'));await agendaListeners.click(button('data-booking-time',{bookingTime:'07:00'}));await submit(v());assert.equal(committed.appointments[0].addons.find(x=>x.id==='chrome2').qty,1);
console.log('PASS: troca de procedimento, quantidades e tarifas, recuperação de incompatíveis, bloqueio de ambiguidade e limite, retirada explícita e ordenação, consulta de vagas, pré-reservas, mudança de duração, concorrência e confirmação do formulário (sem gravar).');})().catch(e=>{console.error(e);process.exitCode=1});
