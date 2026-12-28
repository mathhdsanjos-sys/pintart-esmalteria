"use strict";
const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path'),scope={};
new Function('window','module','require',fs.readFileSync(path.join(__dirname,'../client/public/studio/rules.js'),'utf8'))(scope,undefined,undefined);
const R=scope.StudioRules,A=scope.PintartAddons;
const pair={id:'pair',name:'Decoração artesanal',price:12,duration:8,addonMax:10,billingMode:'pair',sharedNails:false,active:true,addonOnly:true};
const unit={id:'unit',name:'Decoração simples',price:7,duration:4,addonMax:10,billingMode:'unit',sharedNails:false,active:true,addonOnly:true};
const corners={id:'corner',name:'Reparo de canto',price:3,duration:2,addonMax:20,billingMode:'unit',sharedNails:false,active:true,addonOnly:true};
const block={id:'block',name:'Pó cromado',price:15,duration:10,addonMax:1,billingMode:'block',sharedNails:false,active:true,addonOnly:true};
const state={services:[{id:'main',name:'Manutenção',price:100,duration:60,active:true,allowedAddons:['pair','unit','corner','block']},pair,unit,corners,block],revisions:[],clients:[{id:'client'}]};
const opts=[pair,unit,corners,block], rows=[{id:'pair',qty:2,billingMode:'pair'},{id:'unit',qty:6,billingMode:'unit'},{id:'corner',qty:20,billingMode:'unit'},{id:'block',qty:1,billingMode:'block'}];
test('pair displays nail counts but bills one price per two nails; block is binary',()=>{assert.deepEqual(A.choices(pair).map(r=>r.label),['0','2','4','6','8','10']);assert.equal(A.maxBills(block),1);assert.equal(A.billLabel(pair),' por par');assert.equal(A.billLabel(block),'');assert.equal(A.choices(corners).length,21);assert.equal(A.displayed(pair,2),4)});
test('shared total excludes corners/block and rejects overflow',()=>{assert.equal(A.count(opts,rows),10);assert.equal(A.validate(opts,rows),true);assert.throws(()=>A.validate(opts,rows.map(r=>r.id==='unit'?{...r,qty:7}:r)),/10 unhas/);assert.throws(()=>A.validate(opts,[{id:'pair',qty:6,billingMode:'pair'}]));assert.throws(()=>A.validate(opts,[{id:'pair',qty:2}]),/alterado/);assert.throws(()=>A.validate(opts,[{id:'block',qty:2,billingMode:'block'}]));assert.throws(()=>A.validate(opts,[{id:'corner',qty:21}]))});
test('quote uses billable units and snapshots mode/nails; shared group applies to both portals',()=>{const q=R.inspirationQuote(state,'main','2027-01-08',rows);assert.equal(q.price,241);assert.equal(q.duration,150);assert.equal(q.addons.find(x=>x.id==='pair').nailsQty,4);assert.equal(q.addons.find(x=>x.id==='block').nailsQty,10);assert.equal(q.addons.find(x=>x.id==='corner').billingMode,undefined);assert.throws(()=>R.inspirationQuote(state,'main','2027-01-08',rows.map(r=>r.id==='unit'?{...r,qty:7}:r)),/10 unhas/)});
test('configuration is editable and rejects odd pair limits, shared 20, blocks with quantities',()=>{for(const x of opts)assert.equal(A.assertConfig(x),true);for(const x of [{...pair,addonMax:9},{...unit,addonMax:20},{...block,sharedNails:true},{...block,addonMax:10}])assert.throws(()=>A.assertConfig(x));const d=structuredClone(state);d.services[0].addonRates={pair:{name:pair.name,price:12,duration:8,addonMax:10,active:true}};const newPair={...pair,billingMode:'block',addonMax:1,sharedNails:false};d.services[1]=newPair;R.applySecondaryLinkChanges(d,pair,newPair,['main']);assert.equal(d.services[0].addonRates.pair.addonMax,1);assert.equal(A.mode(R.compatibleAddons(d,'main').find(x=>x.id==='pair')),'block');assert.throws(()=>R.inspirationQuote(d,'main','2027-01-08',rows),/alterado/)});
test('legacy unit line remains unchanged; historical selections do not silently convert to pair',()=>{const legacy={id:'l',name:'Legacy',price:5,duration:3,active:true,addonOnly:true,addonMax:10};const d={services:[{id:'m',active:true,price:100,duration:60,allowedAddons:['l']},legacy],revisions:[]};assert.deepEqual(R.addonLines(d,'m','2027-01-08',[{id:'l',qty:2}]),[{id:'l',name:'Legacy',qty:2,unitPrice:5,unitDuration:3,recipe:'',kit:''}]);d.services[1]={...legacy,billingMode:'pair'};assert.throws(()=>R.addonLines(d,'m','2027-01-08',[{id:'l',qty:2}]),/alterado/);assert.equal(R.carryAdminAddons(d,'m',[{id:'l',qty:2}]).pending.length,1)});

test('management edits billable pairs, converts to stored nail limits and preserves selections',()=>{
 assert.equal(A.maxBills(pair),5);assert.equal(A.configMax(pair),5);assert.equal(A.storedLimit(pair,5),10);assert.equal(A.storedLimit(pair,3),6);
 assert.equal(A.convertLimit(10,'unit',pair),5);assert.equal(A.convertLimit(5,'pair',unit),10);
 for(const n of [0,6,2.5,''])assert.throws(()=>A.storedLimit(pair,n),/1 a 5 pares/);
 assert.equal(A.storedLimit(block,undefined),1);
 const res=R.inspirationQuote(state,'main','2027-01-08',[{id:'pair',qty:5,billingMode:'pair'}]);assert.equal(res.price,160);assert.equal(res.duration,100);assert.equal(res.addons[0].nailsQty,10);
 const linked={...pair,addonMax:A.storedLimit(pair,3)};assert.equal(A.maxBills(linked),3);
 assert.deepEqual(A.choices(linked).map(x=>x.label),['0','2','4','6']);
});
test('decorations share automatically, replacements and corners have independent limits',()=>{
 const replace={...unit,id:'replacement',name:'Reposição de unha',sharedNails:true};
 assert.equal(A.shared(pair),true);assert.equal(A.shared(unit),true);assert.equal(A.shared(replace),false);assert.equal(A.configMax(replace),10);assert.equal(A.configMax(corners),20);
 assert.equal(A.count([...opts,replace],[{id:'pair',qty:5,billingMode:'pair'},{id:'replacement',qty:10,billingMode:'unit'},{id:'corner',qty:20,billingMode:'unit'}]),10);
 assert.equal(A.validate([...opts,replace],[{id:'pair',qty:5,billingMode:'pair'},{id:'replacement',qty:10,billingMode:'unit'},{id:'corner',qty:20,billingMode:'unit'}]),true);
 assert.throws(()=>A.validate([...opts,replace],[{id:'pair',qty:5,billingMode:'pair'},{id:'unit',qty:1,billingMode:'unit'}]),/10 unhas/);
 assert.equal(A.shared({billing_mode:'unit',shared_nails:false,name:'Legacy'}),false);
 assert.equal(A.shared({...unit,applicationKind:'repair'}),false);
});
test('standalone and embedded billing helpers agree',()=>{
 const browserScope={};new Function('window','module','require',fs.readFileSync(path.join(__dirname,'../client/public/studio/addon-rules.js'),'utf8'))(browserScope,undefined,undefined);const standalone=browserScope.PintartAddons;for(const a of opts)for(const key of ['shared','maxBills','configMax','limitHint','limitLabel'])assert.equal(standalone[key](a),A[key](a));
});
