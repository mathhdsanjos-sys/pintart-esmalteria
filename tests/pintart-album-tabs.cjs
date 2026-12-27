'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const admin=fs.readFileSync(require.resolve('../client/public/studio/app.js'),'utf8'),client=fs.readFileSync(require.resolve('../client/public/studio/cliente.js'),'utf8');
const common=s=>s.slice(s.indexOf('const AlbumTabs=(()=>{'),s.indexOf('})();',s.indexOf('const AlbumTabs=(()=>{'))+5);assert.equal(common(admin),common(client));
const ctx={};vm.createContext(ctx);vm.runInContext(common(admin),ctx);const run=code=>vm.runInContext(code,ctx),arr=x=>JSON.parse(JSON.stringify(x));
assert.deepEqual(arr(run('AlbumTabs.tabs(null).map(t=>t.name)')),['Alongamento','Banho de gel','Blindagem','Esmaltação em gel','Troca de esmalte']);
assert.deepEqual(arr(run("AlbumTabs.membership({},[{cat:'Alongamento'},{cat:'Blindagem'},{cat:'Reposição de Unha Quebrada'},{cat:'Decorações'}],null).map(t=>t.id)")),['alongamento','blindagem']);
assert.deepEqual(arr(run("AlbumTabs.membership({album_tab_ids:['banho-gel','troca-esmalte']},[{category:'Blindagem'}],null).map(t=>t.id)")),['banho-gel','troca-esmalte']);
assert.equal(run("AlbumTabs.matches(AlbumTabs.tabs(null)[2],{category:'Alongamento'})"),false);assert.equal(run("AlbumTabs.matches(AlbumTabs.tabs(null)[2],{category:'Blindagem'})"),true);
const edited=run("AlbumTabs.change(null,'edit','blindagem',{name:'Blindagem especial',order:1})");ctx.edited=edited;assert.equal(run("AlbumTabs.membership({},[{cat:'Blindagem'}],edited)[0].name"),'Blindagem especial');
const custom=run("AlbumTabs.change(edited,'create','custom',{name:'Coleção de verão',order:7})");ctx.custom=custom;assert.equal(run("AlbumTabs.membership({albumTabIds:['custom']},[{cat:'Blindagem'}],custom)[0].name"),'Coleção de verão');
assert.throws(()=>run("AlbumTabs.change(custom,'create','duplicate',{name:'coleção de verão',order:8})"),/nome diferente/);
assert.deepEqual(arr(run("AlbumTabs.membership({albumTabIds:['custom']},[{cat:'Blindagem'}],AlbumTabs.change(custom,'remove','custom')).map(t=>t.id)")),[]);
assert.equal(run("AlbumTabs.tabs([]).length"),0);assert.match(admin,/draft.settings.inspirationAlbumTabs=AlbumTabs.change/);assert.match(admin,/item.albumTabIds=albumTabs\(draft\)/);assert.match(client,/data-album-tab/);assert.match(client,/inspirationServices\(x\).some\(s=>AlbumTabs.matches\(selected,s\)\)/);
console.log('OK — cinco abas independentes, classificação múltipla, preservação dos serviços, categorias renomeadas/removidas e filtro de combinação.');

// Test the actual customer selection path using a DOM-shaped fixture.
const repairCtx={};vm.createContext(repairCtx);
vm.runInContext(client.slice(client.indexOf(' function customerAddonSelection('),client.indexOf(' function renderBookingAddons(')),repairCtx);
const repairSelect={dataset:{customerAddon:'repair'},value:'2',disabled:true};
const decorField={dataset:{customerAddon:'decor'},value:'1',disabled:false};
let wantsRepair=false;
repairCtx.form={querySelector(selector){if(selector==='#inspiration-repair-quantities')return this.rows;if(selector.includes('inspiration_repair_needed'))return {value:wantsRepair?'yes':'no'};return null;},querySelectorAll(){return [repairSelect,decorField]},rows:{hidden:true,querySelectorAll(){return [repairSelect]}}};
const rr=()=>JSON.parse(JSON.stringify(vm.runInContext('syncRepairFallback(form);customerAddonSelection(form)',repairCtx)));
assert.deepEqual(rr(),[{id:'decor',qty:1}]);assert.equal(repairCtx.form.rows.hidden,true);
wantsRepair=true;assert.deepEqual(rr(),[{id:'repair',qty:2},{id:'decor',qty:1}]);assert.equal(repairCtx.form.rows.hidden,false);
wantsRepair=false;assert.deepEqual(rr(),[{id:'decor',qty:1}]);assert.equal(repairSelect.value,'2');
console.log('OK — reparos opcionais em inspiração, adicionais fixos preservados e quantidades excluídas do cálculo quando não solicitadas.');

assert.match(admin,/btn\(albumPreview\?'Voltar à gestão':'Prévia da cliente','albumPreview','smallbtn'\)\+btn\('Gerenciar categorias','albumCategories'/);
assert.doesNotMatch(admin,/servicePhotoCatalogTabs/);assert.doesNotMatch(client,/service_catalog_categories/);
assert.match(client,/repairYes.checked=true/);

// Actual combined service category from production must not hide either album.
const combined=[{category:'Alongamento e Banho de Gel',name:'Alongamento de Unhas'},{category:'Alongamento e Banho de Gel',name:'Banho de Gel'},{category:'Alongamento e Banho de Gel',name:'Manutenção de 14 a 21 dias'},{category:'Alongamento e Banho de Gel',name:'Manutenção de Banho de Gel'}];
ctx.combined=combined;
assert.deepEqual(arr(run("AlbumTabs.membership({},combined,null).map(t=>t.id)")),['alongamento','banho-gel']);
assert.deepEqual(arr(run("combined.filter(s=>AlbumTabs.matches(AlbumTabs.tabs(null)[0],s)).map(s=>s.name)")),['Alongamento de Unhas','Manutenção de 14 a 21 dias']);
assert.deepEqual(arr(run("combined.filter(s=>AlbumTabs.matches(AlbumTabs.tabs(null)[1],s)).map(s=>s.name)")),['Banho de Gel','Manutenção de Banho de Gel']);
console.log('OK — categoria combinada de serviços permanece separada nas duas modalidades do álbum.');
