const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm'),path=require('node:path');
const src=fs.readFileSync(path.join(__dirname,'../client/public/studio/app.js'),'utf8');
const block=src.slice(src.indexOf('function releasedMonths()'),src.indexOf('function manageAgendaMonth('));
function setup(publicOpen=false){
 const source={settings:{publicOpen,openMonths:['2026-12','2027-02'],portalWait:true},appointments:[{id:'one',status:'Confirmado',date:'2027-02-04',time:'08:00'}],clients:[{id:'a'}]};
 const env={state:source,today:'2026-12-29',structuredClone};
 vm.runInNewContext(block+';this.testAPI={validAgendaMonth,agendaMonthSelection,agendaMonthActionLabel,agendaMonthDraft,agendaMonthAt,agendaMonthOffset}',env);
 return {source,api:env.testAPI};
}
test('month control toggles current and future months without modifying other data',()=>{
 const {source,api}=setup();
 assert.equal(api.agendaMonthActionLabel('2027-02'),'Bloquear mês inteiro');
 assert.equal(api.agendaMonthActionLabel('2027-01'),'Desbloquear mês inteiro');
 for(const [month,open,result] of [['2027-02',true,['2026-12']],['2027-01',false,['2026-12','2027-01','2027-02']]]){
  const draft=api.agendaMonthDraft(month,open);
  assert.deepEqual(JSON.parse(JSON.stringify(draft)),{...source,settings:{...source.settings,openMonths:result}});
  assert.deepEqual(source.settings.openMonths,['2026-12','2027-02']);
 }
});
test('month selection rejects invalid and past dates, and stale availability cannot toggle silently',()=>{
 const {api}=setup(true);
 for(const month of ['2026-11','2027-00','2027-13','2027-1','',null]){assert.equal(api.validAgendaMonth(month),false);assert.throws(()=>api.agendaMonthDraft(month,false),/Escolha/);}
 assert.equal(api.agendaMonthSelection('2026-10'),'2026-12');
 assert.throws(()=>api.agendaMonthDraft('2027-02',false),/situação deste mês mudou/);
 assert.equal(api.agendaMonthDraft('2027-01',false).settings.publicOpen,true);
});

test('general agenda button only toggles the master switch, without opening blocked months or changing bookings',()=>{
 const original={settings:{publicOpen:false,openMonths:['2027-01','2027-02'],portalWait:true},appointments:[{id:'x',status:'Confirmado'}],clients:[{id:'a'}]};
 const env={state:original,structuredClone};
 const section=src.slice(src.indexOf('function agendaGlobalIsOpen()'),src.indexOf('function manageAgendaGlobal()'));
 vm.runInNewContext(section+';this.api={agendaGlobalActionLabel,agendaGlobalDraft}',env);
 assert.equal(env.api.agendaGlobalActionLabel(),'Desbloquear toda a agenda');
 const opened=env.api.agendaGlobalDraft(false);
 assert.deepEqual(JSON.parse(JSON.stringify(opened)),{...original,settings:{...original.settings,publicOpen:true}});
 assert.equal(original.settings.publicOpen,false);
 env.state=opened;
 assert.equal(env.api.agendaGlobalActionLabel(),'Bloquear toda a agenda');
 assert.throws(()=>env.api.agendaGlobalDraft(false),/situação da agenda mudou/);
 const closed=env.api.agendaGlobalDraft(true);
 assert.deepEqual(JSON.parse(JSON.stringify(closed)),original);
});

test('rolling month grid navigates across years and respects current month',()=>{
 const {api}=setup();assert.equal(api.agendaMonthAt(0),'2026-12');assert.equal(api.agendaMonthAt(1),'2027-01');assert.equal(api.agendaMonthAt(12),'2027-12');assert.equal(api.agendaMonthOffset('2027-12'),12);assert.equal(api.agendaMonthOffset('2027-01'),1);
});
