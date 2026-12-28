const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const root=path.resolve(__dirname,'..'),read=f=>fs.readFileSync(path.join(root,'client/public/studio',f),'utf8');
const forms=read('forms-ui.js'),portal=read('cliente.js');
function helpers(stub,confirm=()=>true){
 const env={window:{stub},Date,Intl,structuredClone,crypto:globalThis.crypto,confirm};
 const src=forms.replace('function dialog(title,markup,actions=""){','function dialog(title,markup,actions=""){return window.stub(title,markup,actions);')
  .replace('async function locked(d,fn){','async function locked(d,fn){return fn();')
  .replace('window.PintartForms=Object.freeze({','window.testHelpers={startNew,firstBookingSetting,newCategory,categoryOptions,categoryMatches,templateList,bookingRequirement,isCustomerForm,openCustomer};window.PintartForms=Object.freeze({');
 vm.runInNewContext(src,env);return env.window.testHelpers;
}
test('only customer-fillable forms include the optional booking prerequisite',async()=>{
 let captured,markup,button,choice;
 const h=helpers((title,m,a)=>{markup=m;button={};choice={checked:true};return {querySelector:s=>({'[name="client_id"]':{value:'c1'},'[name="template_id"]':{value:captured.kind},'[name="appointment_id"]':captured.kind==='technical'?{value:'a1'}:null,'[name="require_before_booking"]':choice,'[data-desk-create]':button})[s],close(){}}});
 assert.equal(h.isCustomerForm('customer_form'),true);assert.equal(h.isCustomerForm('technical'),false);assert.equal(h.isCustomerForm('photos'),false);
 const ctx={clients:[{id:'c1',name:'Cliente A'}],services:[],appointments:[],api:async(a,args)=>{if(a==='templates')return [{id:captured.kind,kind:captured.kind,title:'Pesquisa'}];if(a==='create'){captured.args=args;return {id:'r'}}}};
 captured={kind:'customer_form'};await h.startNew(ctx,'customer_form',()=>{});
 assert.match(markup,/Exigir preenchimento da ficha/);assert.doesNotMatch(markup,/Atendimento \/ procedimento/);
 await button.onclick();assert.equal(captured.args.require_before_booking,true);assert.equal(captured.args.client_id,'c1');
 captured={kind:'technical'};await h.startNew(ctx,'technical',()=>{});assert.doesNotMatch(markup,/require_before_booking/);
});
test('first booking policy is editable and the selected anamnesis model is sent',async()=>{
 let markup,enabled={checked:true},model={value:'anam'},button={},payload;
 const h=helpers((title,m)=>{markup=m;return {querySelector:s=>({'[name="enabled"]':enabled,'[name="template_id"]':model,'[data-first-booking-save]':button})[s],close(){}}});
 const ctx={api:async(a,args)=>{if(a==='first_booking_setting')return {enabled:false,template_id:null};if(a==='templates')return [{id:'anam',kind:'anamnesis',title:'Anamnese'},{id:'private',kind:'technical',title:'Interna'},{id:'survey',kind:'customer_form',title:'Pesquisa'}];if(a==='first_booking_setting_save')payload=args}};
 await h.firstBookingSetting(ctx);
 assert.match(markup,/Exigir anamnese antes do primeiro agendamento/);assert.doesNotMatch(markup,/Interna|Pesquisa| checked/);
 await button.onclick();assert.equal(payload.enabled,true);assert.equal(payload.template_id,'anam');
});
test('new category creation is available and existing models are filtered by their assigned category',async()=>{
 let button={},payload,result;
 const h=helpers((title,m)=>({querySelector:s=>({'[name="title"]':{value:' Pesquisas '},'[data-category-save]':button})[s],close(){}}));
 await h.newCategory({api:async(a,args)=>{assert.equal(a,'category_create');payload=args;return {id:'cat',title:'Pesquisas'}}},c=>{result=c});
 await button.onclick();assert.equal(payload.title,'Pesquisas');assert.equal(result.id,'cat');
 assert.equal(h.categoryMatches({category_id:'cat'},'cat'),true);assert.equal(h.categoryMatches({category_id:'other'},'cat'),false);assert.equal(h.categoryMatches({},'uncategorized'),true);assert.equal(h.categoryMatches({category_id:'cat'},'uncategorized'),false);
 const html=h.templateList([{id:'m',kind:'customer_form',title:'Pesquisa',category_id:'cat',fields:[],revision:1}],{services:[],formCategories:[{id:'cat',title:'Preferências <teste>'}]});
 assert.match(html,/Ficha personalizada/);assert.match(html,/Preferências &lt;teste&gt;/);assert.match(forms,/data-desk-new-category/);assert.match(forms,/Categoria",select\("category_id"/);
});
test('custom forms alone hold the booking screen, not just anamnesis',()=>{
 const start=portal.indexOf(' function applyCustomerBookingAccess('),end=portal.indexOf(' function startLiveDisplayOrder(',start);
 const note={},booking={},gate={},slots={innerHTML:'old'},nodes={'#booking-access-note':note,'#customer-booking':booking,'#anamnesis-booking-note':gate,'#customer-slots':slots};
 const env={catalog:{},quote:{},portal:{querySelector:s=>nodes[s],querySelectorAll:s=>[]}};
 vm.runInNewContext(portal.slice(start,end)+';this.apply=applyCustomerBookingAccess;',env);
 env.apply({self_booking_allowed:false,anamnesis_required:false,booking_form_required:true,open:false,wait_open:false},env.portal);
 assert.equal(gate.hidden,false);assert.equal(booking.hidden,true);assert.equal(slots.innerHTML,'');
 env.apply({self_booking_allowed:true,anamnesis_required:false,booking_form_required:false,open:true,wait_open:true},env.portal);
 assert.equal(gate.hidden,true);assert.equal(booking.hidden,false);
});
test('operational backup keeps old inventories valid and includes the new category and policy arrays',()=>{
 const backup=read('backup.js');const env={window:{},TextEncoder,TextDecoder};
 vm.runInNewContext(backup.replace('window.StudioBackup = Object.freeze({','window.testKeys=keysFor;window.StudioBackup = Object.freeze({'),env);
 const old=env.window.testKeys({schemaVersion:12,baseSchemaVersion:11,records:{}});
 const current=env.window.testKeys({schemaVersion:12,baseSchemaVersion:11,records:{form_categories:[],form_first_booking_setting:[]}});
 assert.equal(old.form_categories,undefined);assert.equal(current.form_categories,'id');assert.equal(current.form_first_booking_setting,'id');
});
