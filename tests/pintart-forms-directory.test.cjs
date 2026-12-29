const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const path=require('node:path'),root=path.resolve(__dirname,'..');
const source=fs.readFileSync(path.join(root,'client/public/studio/forms-ui.js'),'utf8');
const ctx={window:{},Date,Intl,structuredClone,crypto:globalThis.crypto};
vm.runInNewContext(source.replace('window.PintartForms=Object.freeze({','window.testHelpers={directoryRows,duplicateModel,eligibleAppointments,appointmentOptions,templateList};window.PintartForms=Object.freeze({'),ctx);
const helpers=ctx.window.testHelpers;
test('form directory keeps client/record pair and escapes names and titles',()=>{
 const record={id:'r1',client_id:'c1',client_name:'Cliente <Teste>',title:'Ficha & Anamnese',kind:'anamnesis',status:'submitted',created_at:'2026-12-27T12:00:00Z',template_revision:2,answers:{hidden:'Never render data from list'}};
 const html=helpers.directoryRows({records:[record,{...record,id:'r2',client_id:'c2',client_name:'Cliente 2',status:'pending'}]});
 assert.match(html,/Cliente &lt;Teste&gt;/);assert.match(html,/Ficha &amp; Anamnese/);
 assert.match(html,/data-directory-open="r1" data-client-id="c1"/);assert.match(html,/data-directory-open="r2" data-client-id="c2"/);
 assert.match(html,/Consultar respostas/);assert.doesNotMatch(html,/Never render data/);
});
test('technical template scopes appointments to the chosen client and procedure',()=>{
 const c={appointments:[{id:'a1',client:'c1',service:'s1',date:'2027-01-01',time:'10:00',status:'Confirmado'},{id:'a2',client:'c1',service:'s2',date:'2027-01-02',time:'10:00',status:'Concluído'},{id:'a3',client:'c2',service:'s1',date:'2027-01-03',time:'10:00',status:'Confirmado'},{id:'a4',client:'c1',service:'s1',date:'2027-01-04',time:'10:00',status:'Cancelado'}],services:[{id:'s1',name:'Blindagem'},{id:'s2',name:'Alongamento'}]};
 assert.deepEqual(Array.from(helpers.eligibleAppointments(c,'c1',{service_id:'s1'}),x=>x.id),['a1']);
 assert.match(helpers.appointmentOptions(c,'c1',{service_id:'s1'},'a1'),/value="a1" selected/);
 assert.doesNotMatch(helpers.appointmentOptions(c,'c1',{service_id:'s1'},'a1'),/a2|a3|a4/);
});
test('duplicate keeps editable questions and never overwrites original template',()=>{
 const original={id:'existing',revision:9,kind:'technical',title:'Ficha técnica',service_id:'s1',fields:[{id:'base',label:'Capa base',type:'product',product_ids:['p1']}]};
 const copy=helpers.duplicateModel(original);assert.equal(copy.id,undefined);assert.equal(copy.revision,undefined);assert.equal(copy.service_id,'s1');
 copy.fields[0].label='Nova pergunta';assert.equal(original.fields[0].label,'Capa base');
 assert.match(helpers.templateList([original],{services:[{id:'s1',name:'Blindagem'}]}),/Blindagem/);
});
test('default technical template still contains all requested editable procedure fields',()=>{
 const sql=fs.readFileSync(path.join(root,'supabase/migrations/20261228010000_pintart_individual_forms.sql'),'utf8');
 const defaults=JSON.parse(sql.match(/\('technical','Ficha técnica',\$seed\$(.*?)\$seed\$/s)[1]);
 const map=Object.fromEntries(defaults.map(x=>[x.id,x]));
 for(const id of ['hygiene','removal','prep','bits','clean','dehydrator','adhesive','base','gel','cuticle_when','file_clean','paint','top_upper','top_lower','oil','cream','incident','notes'])assert.ok(map[id],id);
 assert.deepEqual(map.removal.options,Array.from({length:10},(_,i)=>(i+1)*10+'%'));
 assert.equal(map.bits.type,'multi');assert.equal(map.dehydrator.allow_none,true);assert.equal(map.adhesive.allow_none,true);
 assert.equal(map.notes.type,'text');assert.equal(map.incident.client_visible,false);
});

test('only pending client forms have an individually addressed reminder action',()=>{
 const base={id:'a',client_id:'c',client_name:'Test',title:'Anamnese',kind:'anamnesis',status:'pending',created_at:'2026-12-29T12:00:00Z',template_revision:2};
 const html=helpers.directoryRows({records:[base,{...base,id:'b',client_id:'d',status:'submitted'},{...base,id:'t',kind:'technical'},{...base,id:'p',kind:'photos'},{...base,id:'f',kind:'customer_form',client_id:'e'}]});
 assert.match(html,/data-directory-remind="a" data-client-id="c"/);
 assert.match(html,/data-directory-remind="f" data-client-id="e"/);
 assert.doesNotMatch(html,/data-directory-remind="(?:b|t|p)"/);
});
