const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const path=require('node:path');
const app=fs.readFileSync(path.resolve(__dirname,'../../client/public/studio/app.js'),'utf8');
const ctx=vm.createContext({
 state:{clients:[{id:'c',name:'Cliente QA',signupSource:'portal',registeredAt:'2026-12-30'}],appointments:[{id:'a',client:'c',service:'s',date:'2026-12-31',time:'09:00',status:'Confirmado'}],stock:[],ledger:[],notificationReads:{}},
 portalEventRows:[{id:'register',client_id:'c',client:'Cliente QA',kind:'admin_client_registered',admin_only:true,subject_id:'c',created_at:'2026-12-30T10:00:00Z',message:'Novo cadastro de cliente'},{id:'form',client_id:'c',client:'Cliente QA',kind:'admin_form_submitted',admin_only:true,subject_id:'f',created_at:'2026-12-30T11:00:00Z',message:'Anamnese preenchida'},{id:'booking',client_id:'c',client:'Cliente QA',kind:'admin_appointment_created',admin_only:true,subject_id:'a',created_at:'2026-12-30T12:00:00Z',message:'Novo agendamento · 31/12/2026 às 09:00'}],
 formsDueRows:[],portalRows:[],portalWaitRows:[],centerPending:()=>null,client:()=>({name:'Cliente QA'}),service:()=>({name:'Serviço QA'}),stockAlert:()=>false,upcoming:()=>[],StudioRules:{fixedReminders:()=>[]},today:'2026-12-30'
});
vm.runInContext(app.slice(app.indexOf('function adminAppointmentNotice('),app.indexOf('function centerOrigin('))+'\n'+app.slice(app.indexOf('function allNotifications('),app.indexOf('const centerSituations=')),ctx);
let rows=ctx.allNotifications();
assert.equal(rows.length,3);
assert.deepEqual([...rows.map(x=>x.key)].sort(),['event:booking','event:form','event:register']);
assert.equal(rows.find(x=>x.key==='event:form').act,'formsClient:c');
assert.equal(rows.find(x=>x.key==='event:booking').act,'appointment:a');
assert.equal(ctx.centerKey(ctx.state.appointments[0]),'event:booking');
ctx.state.notificationReads['event:booking']='2026-12-30T12:30:00Z';
assert.equal(ctx.unreadNotifications().length,2);
ctx.state.appointments[0].status='Cancelado';
ctx.portalEventRows.unshift({id:'cancel',client_id:'c',client:'Cliente QA',kind:'admin_appointment_cancelled',admin_only:true,subject_id:'a',created_at:'2026-12-30T12:31:00Z',message:'Agendamento cancelado · 31/12/2026 às 09:00'});
assert.equal(ctx.centerKey(ctx.state.appointments[0]),'event:cancel');
assert.equal(ctx.allNotifications().length,4);
assert.equal(ctx.unreadNotifications().length,3);
console.log('PASS: names, form shortcut, new cancellation, shared read status, no duplicate registration/appointment');
