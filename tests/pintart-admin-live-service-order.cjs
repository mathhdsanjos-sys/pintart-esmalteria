'use strict';
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const cloud=fs.readFileSync(require.resolve('../client/public/studio/cloud.js'),'utf8');
const app=fs.readFileSync(require.resolve('../client/public/studio/app.js'),'utf8');
const initial={settings:{serviceDisplayOrder:['a','b','c'],portalCategoryConfig:[{name:'Alongamento',visible:true,order:1},{name:'Blindagem',visible:true,order:2}],inspirationAlbumTabs:[{id:'one',order:1}]},clients:[{id:'x'}],appointments:[{id:'saved',addons:[{id:'repair',qty:2}]}],services:[{id:'a',cat:'Alongamento'},{id:'b',cat:'Alongamento'},{id:'c',cat:'Blindagem'}]};
const next=structuredClone(initial);next.settings.serviceDisplayOrder=['c','b','a'];next.settings.portalCategoryConfig=[{name:'Blindagem',visible:true,order:1},{name:'Alongamento',visible:true,order:2}];
const ctx={authorized:()=>true,blocked:false,pending:0,portalBusy:false,version:3,revisionJSON:JSON.stringify(initial),claims:()=>({session_id:'session'}),isExpired:()=>false,validateSession:async()=>{},stateRpc:async()=>({version:4,payload:next})};
vm.createContext(ctx);
vm.runInContext(cloud.slice(cloud.indexOf(' const ordered=value=>'),cloud.indexOf(' async function stateRpc('))+cloud.slice(cloud.indexOf(' function displayOrderShape('),cloud.indexOf(' function save(payload)')),ctx);
const run=s=>vm.runInContext(s,ctx);
(async()=>{
 let accepted,orderOnly,requests=[];ctx.stateRpc=async action=>{requests.push(action);return {version:4,payload:action==='order_version'?{settings:next.settings}:next}};
 ctx.accept=(p,only)=>{accepted=p;orderOnly=only;return true;};
 assert.equal(await run('syncDisplayOrder(accept)'),true);assert.equal(ctx.version,4);assert.equal(orderOnly,true);assert.deepEqual(requests,['order_version','load']);assert.deepEqual(accepted.appointments,initial.appointments);assert.deepEqual(accepted.settings.inspirationAlbumTabs,initial.settings.inspirationAlbumTabs);assert.deepEqual(JSON.parse(ctx.revisionJSON),next);
 // Mixed change is not silently rebased with a modal open.
 const mixed=structuredClone(initial);mixed.clients.push({id:'new'});ctx.stateRpc=async()=>({version:5,payload:mixed});ctx.accept=(p,only)=>{assert.equal(only,false);return false;};
 assert.equal(await run('syncDisplayOrder(accept)'),false);assert.equal(ctx.version,4);assert.deepEqual(JSON.parse(ctx.revisionJSON),next);
 // Pending save begins after the remote read: don't move baseline or accept stale state.
 let release;ctx.stateRpc=()=>new Promise(r=>release=r);ctx.accept=()=>{throw Error('should never accept')};
 const race=run('syncDisplayOrder(accept)');await new Promise(r=>setImmediate(r));ctx.pending=1;release({version:5,payload:initial});assert.equal(await race,false);assert.equal(ctx.version,4);ctx.pending=0;
 // New revision with order unchanged is not silently adopted.
 requests=[];ctx.stateRpc=async action=>{requests.push(action);return {version:5,payload:{...next,clients:[{id:'other'}]}}};assert.equal(await run('syncDisplayOrder(accept)'),false);assert.equal(ctx.version,4);assert.deepEqual(requests,['order_version']);
 // App-level guard checks dirty state, current input and mixed remote data.
 const pctx={state:structuredClone(initial),lastSaved:JSON.stringify(initial),document:{hidden:false,activeElement:null,querySelector:()=>null},StudioCloud:{hasSession:()=>true,isBlocked:()=>false,hasPending:()=>false,syncDisplayOrder:async cb=>cb(next,true)},masterBusy:false,financeLoading:false,launchBusy:false,portalLoading:false,serviceDrag:null,page:'agenda',tab:'',filter:'',modalEl:{classList:{contains:()=>false},querySelector:()=>null},hydrate:x=>structuredClone(x),Event:class{},render:()=>{throw Error('must not render modal')}};
 vm.createContext(pctx);vm.runInContext(app.slice(app.indexOf('let adminOrderPolling='),app.indexOf('function checkAdministrativeExpiry()')),pctx);
 let refresh=0;vm.runInContext('refreshAdminOrderViews=()=>{globalCount++}',Object.assign(pctx,{globalCount:0}));
 await vm.runInContext('refreshAdminDisplayOrder()',pctx);assert.equal(pctx.globalCount,1);assert.deepEqual(pctx.state.settings.serviceDisplayOrder,['c','b','a']);assert.deepEqual(pctx.state.appointments,initial.appointments);
 pctx.state.clients.push({id:'unsaved'});await vm.runInContext('refreshAdminDisplayOrder()',pctx);assert.equal(pctx.globalCount,1);assert.equal(pctx.state.clients.length,2);
 pctx.state=structuredClone(next);pctx.lastSaved=JSON.stringify(pctx.state);pctx.StudioCloud.syncDisplayOrder=async cb=>cb(mixed,false);await vm.runInContext('refreshAdminDisplayOrder()',pctx);assert.equal(pctx.globalCount,1);assert.equal(pctx.state.clients.length,1);
 pctx.page='services';pctx.modalEl.classList.contains=()=>true;await vm.runInContext('refreshAdminDisplayOrder()',pctx);assert.equal(pctx.globalCount,2);assert.equal(pctx.state.clients.length,2);assert.deepEqual(pctx.state.settings.inspirationAlbumTabs,initial.settings.inspirationAlbumTabs);
 console.log('OK — sincronização administrativa, revisão atômica, concorrência, rascunho e álbum protegidos.');
})().catch(e=>{console.error(e);process.exitCode=1});
