'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const src=fs.readFileSync(require.resolve('../client/public/studio/cliente.js'),'utf8');
const admin=fs.readFileSync(require.resolve('../client/public/studio/app.js'),'utf8');
const sql=fs.readFileSync(require.resolve('../supabase/patches/pintart-customer-service-order.sql'),'utf8');
const services=[
 {id:'z',category:'Alongamento',name:'Z manutenção',price:170,photos:[]},
 {id:'a',category:'Alongamento',name:'A aplicação',price:230,photos:[]},
 {id:'b',category:'Blindagem',name:'Blindagem',price:170,photos:[]},
 {id:'r',category:'Reposição de Unha Quebrada',name:'Reposição',price:25,photos:[]}
];
let dispatched=0;
const category={value:'Alongamento',innerHTML:'',dispatchEvent(){dispatched++}};
const service={value:'z',innerHTML:'',disabled:false};
const wrap={hidden:false};
const f={isConnected:true,elements:{category,service},querySelector:()=>wrap};
const ctx={displayOrder:null,catalog:{services:services.slice(),open:true},safeHttps:()=>true,e:String,money:String,root:{querySelector:s=>s==='#customer-booking'?f:{hidden:false}},busy:false,refreshLiveCatalog:async()=>{},Event:class{},msg:x=>{throw Error(x)}};
vm.createContext(ctx);
const run=s=>vm.runInContext(s,ctx);
run(src.slice(src.indexOf('let serviceSaved=null,'),src.indexOf(' // Prices are not properties')));
run(src.slice(src.indexOf(' const publicServices='),src.indexOf(' function clearBookingReference')));
const visible=html=>Array.from(html.matchAll(/<details class="service-group" data-live-category="[^"]*"><summary><span>([^<]+)<\/span>/g),x=>x[1]);
const opts=html=>Array.from(html.matchAll(/<option value="([^"]+)">/g),x=>x[1]);
const names=html=>Array.from(html.matchAll(/<h3>([^<]+)<\/h3>/g),x=>x[1]);
(async()=>{
 assert.deepEqual(visible(run('catalogServiceMarkup()')),['Alongamento','Blindagem']);
 assert.deepEqual(names(run('catalogServiceMarkup()')),['Z manutenção','A aplicação','Blindagem']);
 assert.deepEqual(opts(run('bookingCategoryFields()')),['Alongamento','Blindagem','Reposição de Unha Quebrada']);
 ctx.refreshLiveCatalog=async()=>{ctx.catalog.services=[services[2],services[1],services[0],services[3]]};
 await run('refreshBookingOrder()');
 assert.deepEqual(opts(category.innerHTML),['Blindagem','Alongamento','Reposição de Unha Quebrada']);
 assert.deepEqual(opts(service.innerHTML),['a','z']);
 assert.equal(category.value,'Alongamento');assert.equal(service.value,'z');assert.equal(dispatched,0);
 // When service is no longer eligible, invalidate the quote through existing handler.
 ctx.refreshLiveCatalog=async()=>{ctx.catalog.services=[services[1],services[2]]};
 await run('refreshBookingOrder()');assert.equal(service.value,'');assert.equal(dispatched,1);
 const common=s=>s.slice(s.indexOf('const AlbumTabs=(()=>{'),s.indexOf('})();',s.indexOf('const AlbumTabs=(()=>{'))+5);
 assert.equal(common(src),common(admin));run(common(src));
 assert.deepEqual(JSON.parse(run('JSON.stringify(AlbumTabs.tabs(null).map(t=>t.name))')),['Alongamento','Banho de gel','Blindagem','Esmaltação em gel','Troca de esmalte']);
 assert.match(sql,/settings,serviceDisplayOrder/);assert.match(sql,/with ordinality as ranked/);assert.match(sql,/with ordinality as listed/);assert.doesNotMatch(sql,/inspirationAlbumTabs/);
 console.log('OK — ordem não alfabética, categorias e procedimentos atualizados na Agenda, seleção preservada, indisponibilidade invalidada, álbum independente.');
})().catch(e=>{console.error(e);process.exitCode=1});
