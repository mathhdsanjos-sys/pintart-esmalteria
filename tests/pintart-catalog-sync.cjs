'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const R=require('../client/public/studio/rules.js');
const state={
 services:[
  {id:'p',name:'Manutenção',active:true,duration:60,price:140,allowedAddons:['a','b'],addonRates:{a:{name:'Decoração antiga',price:5,duration:5,addonMax:10,applicationKind:'decoration',rule:'original',active:true},b:{name:'Pó cromado',price:40,duration:40,addonMax:1,active:true}}},
  {id:'q',name:'Blindagem',active:true,duration:60,price:120,allowedAddons:['a'],addonRates:{a:{name:'Decoração exclusiva',price:12,duration:8,addonMax:1,active:true}}},
  {id:'r',name:'Esmaltação',active:true,duration:70,price:100,allowedAddons:[],addonRates:{a:{name:'desvinculado',price:99,duration:99}}},
  {id:'arch',name:'Arquivado',archivedAt:'2026-12-20',active:false,allowedAddons:['a'],addonRates:{a:{name:'original',price:10,duration:10}}},
  {id:'a',name:'Decoração simples',active:true,addonOnly:true,price:3,duration:3,addonMax:10},
  {id:'b',name:'Pó cromado',active:true,addonOnly:true,price:40,duration:40,addonMax:1},
  {id:'inactive',name:'Inativo',active:false,addonOnly:true,price:6,duration:5}
 ],revisions:[],settings:{serviceDisplayOrder:['b','a','p','q']},appointments:[{id:'old',service:'p',price:150,addons:[{id:'a',qty:2,unitPrice:5,unitDuration:5}]}],gallery:[{id:'photo',inspirationLinks:[{serviceId:'p',addons:[{id:'a',qty:2}]}]}]
};
const differences=R.catalogRateDifferences(state);
assert.equal(differences.length,2);
const repaired=R.reconcileCatalogRates(state,[differences[0]]);
assert.deepEqual(repaired.services[0].addonRates.a,{name:'Decoração simples',price:3,duration:3,addonMax:10,applicationKind:'decoration',rule:'original',active:true});
assert.deepEqual(repaired.services[1],state.services[1]);
assert.deepEqual(repaired.appointments,state.appointments);
assert.deepEqual(repaired.gallery,state.gallery);
assert.equal(R.inspirationQuote(repaired,'p','2026-12-27',[{id:'a',qty:2}]).price,146);
assert.equal(R.inspirationQuote(repaired,'p','2026-12-27',[{id:'a',qty:2}]).duration,66);
assert.throws(()=>R.reconcileCatalogRates(repaired,[differences[0]]),/alterado/);
const prior=state.services[4],current={...prior,name:'Decoração nova',price:4,duration:2};
const edited=structuredClone(state);edited.services[4]=current;
R.applySecondaryLinkChanges(edited,prior,current,['p','r'],true);
assert.equal(edited.services[0].addonRates.a.name,'Decoração nova');
assert.equal(edited.services[0].addonRates.a.price,4);
assert.equal(edited.services[0].addonRates.a.duration,2);
assert.ok(!edited.services[1].allowedAddons.includes('a'));
assert.ok(!edited.services[1].addonRates.a);
assert.equal(R.compatibleAddons(edited,'r').find(a=>a.id==='a').price,4);
assert.deepEqual(edited.services[3],state.services[3]);
assert.deepEqual(edited.appointments,state.appointments);
assert.deepEqual(edited.gallery,state.gallery);
const custom=structuredClone(state);custom.services[4]=current;
R.applySecondaryLinkChanges(custom,prior,current,['p','q'],false);
assert.deepEqual(custom.services[1].addonRates.a,state.services[1].addonRates.a);
const source=fs.readFileSync(require.resolve('../client/public/studio/app.js'),'utf8');
const code=source.slice(source.indexOf('function inspirationAddonMarkup('),source.indexOf('function bindInspirationAddons('));
const ctx={state:repaired,StudioRules:R,today:'2026-12-27',e:String,money:v=>'R$ '+v,orderedServiceRows:rows=>rows.slice().sort((a,b)=>state.settings.serviceDisplayOrder.indexOf(a.id)-state.settings.serviceDisplayOrder.indexOf(b.id))};
vm.createContext(ctx);vm.runInContext(code,ctx);
const rendered=vm.runInContext("inspirationAddonMarkup('p',[{id:'a',qty:2}])",ctx);
assert.match(rendered,/<option value="0">0<\/option>/);
assert.doesNotMatch(rendered,/Não incluir/);
assert.ok(rendered.indexOf('Pó cromado')<rendered.indexOf('Decoração simples'));
assert.match(rendered,/Decoração simples/);
assert.match(rendered,/R\$ 3 \/ unidade · 3 min/);
assert.match(rendered,/<option value="2" selected>2<\/option>/);
assert.match(source,/async function contentForm[\s\S]*?await StudioCloud\.load\(\)/);
console.log('OK — sincronização de adicionais e catálogo, valores personalizados, vínculos, histórico e seletor zero.');
