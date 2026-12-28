const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const root=path.resolve(__dirname,'..');
const forms=fs.readFileSync(path.join(root,'client/public/studio/forms-ui.js'),'utf8');
const portal=fs.readFileSync(path.join(root,'client/public/studio/cliente.js'),'utf8');
const ctx={window:{},Date,Intl,structuredClone,crypto:globalThis.crypto};
vm.runInNewContext(forms.replace('window.PintartForms=Object.freeze({','window.gateTest={bookingRequirement};window.PintartForms=Object.freeze({'),ctx);
test('the switch is opt-in and controls the request for the selected client',()=>{
  const markup=ctx.window.gateTest.bookingRequirement();
  assert.match(markup,/type="checkbox" name="require_before_booking"/);
  assert.doesNotMatch(markup,/ checked/);
  assert.match(markup,/Exigir preenchimento da anamnese antes de novos agendamentos/);
  assert.match(forms,/require_before_booking:isCustomerForm\(kind\)&&d\.querySelector/);
  assert.match(forms,/require_before_booking:isCustomerForm\(t\.kind\)&&d\.querySelector/);
});
test('customer access hides booking and exposes the direct form link, then restores it',()=>{
  const start=portal.indexOf(' function applyCustomerBookingAccess('),end=portal.indexOf(' function startLiveDisplayOrder(',start);
  const note={},booking={},gate={},slots={innerHTML:'old'},reschedule={};const nodes={'#booking-access-note':note,'#customer-booking':booking,'#anamnesis-booking-note':gate,'#customer-slots':slots};
  const env={catalog:{},quote:{},portal:{querySelector:s=>nodes[s],querySelectorAll:s=>[reschedule]}};
  vm.runInNewContext(portal.slice(start,end)+';this.apply=applyCustomerBookingAccess;',env);
  env.apply({self_booking_allowed:false,anamnesis_required:true,open:false,wait_open:false},env.portal);
  assert.equal(note.hidden,true);assert.equal(gate.hidden,false);assert.equal(booking.hidden,true);assert.equal(reschedule.hidden,true);assert.equal(slots.innerHTML,'');assert.equal(env.quote,null);
  env.apply({self_booking_allowed:true,anamnesis_required:false,open:true,wait_open:true},env.portal);
  assert.equal(booking.hidden,false);assert.equal(gate.hidden,true);assert.equal(reschedule.hidden,false);
  env.apply({self_booking_allowed:false,anamnesis_required:false},env.portal);
  assert.equal(booking.hidden,true);assert.equal(note.hidden,false);assert.equal(gate.hidden,true);
  assert.match(portal,/id="customer-booking-form-link"[^>]*>Preencher ficha/);
});
test('the send dialog passes the checkbox choice to create for each selected customer',async()=>{
  let html,button,client,model,checkbox,payload;
  const stub=(title,markup,actions)=>{
    html=markup;button={};client={value:'a'};model={value:'anam'};checkbox={checked:false};
    return {dataset:{},isConnected:true,querySelectorAll:s=>s==="button"?[button]:[],querySelector:s=>({'[name="client_id"]':client,'[name="template_id"]':model,'[name="appointment_id"]':null,'[name="require_before_booking"]':checkbox,'[data-desk-create]':button})[s],close(){this.isConnected=false}};
  };
  const env={window:{stub},Date,Intl,structuredClone,crypto:globalThis.crypto,confirm:()=>true};
  let src=forms.replace('function dialog(title,markup,actions=""){','function dialog(title,markup,actions=""){return window.stub(title,markup,actions);')
    .replace('window.PintartForms=Object.freeze({','window.startNewTest=startNew;window.PintartForms=Object.freeze({');
  vm.runInNewContext(src,env);
  const data={clients:[{id:'a',name:'Ana'},{id:'b',name:'Bea'}],services:[],appointments:[],api:async(action,args)=>{if(action==='templates')return [{id:'anam',kind:'anamnesis',title:'Anamnese'}];if(action==='create'){payload=args;return {id:'r'}}}};
  await env.window.startNewTest(data,'anamnesis',()=>{});
  assert.ok(html.indexOf('name="template_id"')<html.indexOf('name="require_before_booking"'));
  await button.onclick();
  assert.equal(payload.client_id,'a');assert.equal(payload.require_before_booking,false);
  await env.window.startNewTest(data,'anamnesis',()=>{});
  client.value='b';checkbox.checked=true;await button.onclick();
  assert.equal(payload.client_id,'b');assert.equal(payload.require_before_booking,true);
});
