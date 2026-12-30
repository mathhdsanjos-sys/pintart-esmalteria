"use strict";
// Real Chromium rendering of production templates using only synthetic fixtures.
// No Supabase credentials, real client data or external network requests.
const fs=require("node:fs"),path=require("node:path"),vm=require("node:vm"),assert=require("node:assert/strict");
const dir=path.resolve(__dirname,"../client/public/studio");
const read=n=>fs.readFileSync(path.join(dir,n),"utf8");
const widths=[320,390,430,768,1280,1440];
const modules=["rules.js","finance-planning.js","fiscal.js","directory.js","phone.js","recurring.js","care.js","accounting.js","finance-period.js","attendance-report.js","academy.js","receipt.js","pix.js"];
function adminFixtures(){
 const nodes=new Map(),node=()=>({innerHTML:"",textContent:"",elements:{method:{value:"Pix",addEventListener(){}},status:{value:"A pagar",addEventListener(){}},date:{value:""}},classList:{add(){},remove(){}},querySelector(){return null},querySelectorAll(){return []},addEventListener(){}});
 const listeners=new Map();
 const ctx={document:{getElementById(k){if(!nodes.has(k))nodes.set(k,node());return nodes.get(k)},addEventListener(type,fn){if(!listeners.has(type))listeners.set(type,[]);listeners.get(type).push(fn)},querySelector(){return null},querySelectorAll(){return []}},location:{hash:"",pathname:"/studio/index.html",href:"https://pintart.invalid/studio/index.html",hostname:"pintart.invalid",search:""},history:{replaceState(){}},StudioCloud:{configured:true,subscribe(){},isBlocked:()=>false,hasSession:()=>true,hasPending:()=>false},Date,Intl,Math,JSON,Set,Map,URL,TextEncoder,Uint8Array,structuredClone,console};
 ctx.window=ctx;ctx.addEventListener=()=>{};vm.createContext(ctx);
 for(const m of [...modules,"app.js"])vm.runInContext(read(m),ctx);
 const run=s=>vm.runInContext(s,ctx);
 run(`state=hydrate({settings:{studio:"Pintart · Homologação visual",professional:"Profissional de teste",portalWait:true,portalPix:true,portalCashback:true},clients:[{id:"c",name:"Cliente fictícia com nome comprido para testar responsividade",phone:"+5500000000000",email:"teste@example.invalid",birth:"2000-01-01",cashback:10,notes:"",consent:true}],services:[{id:"s",name:"Manutenção básica de alongamento até 28 dias",cat:"Alongamento",subcat:"Manutenções",price:150,duration:60,maintenance:28,active:true,photos:[]},{id:"r",name:"Reposição de canto descolado",cat:"Adicionais",price:10,duration:15,secondary:true,active:true}],appointments:[{id:"a",client:"c",service:"s",date:today,time:"10:00",duration:60,price:150,status:"Confirmado"},{id:"fiscal",client:"c",service:"s",date:today,time:"08:00",duration:60,price:150,status:"Concluído",completedAt:today}],stock:[{id:"p",name:"Gel estrutural de teste",pack:34,cost:79.9,sealed:1,open:0,usage:1,min:1,measure:"g"}],ledger:[{id:"l",date:today,type:"Entrada",status:"Pago",amount:150,cat:"Serviço",desc:"Manutenção de teste",method:"Pix"}]});
 cloudStatus="online"; launchInfo={integrity:true,clients:[{id:"c",status:"Confirmação pendente",can_bind:true}]};
 portalRows=[{id:"q",client:"Cliente de teste",service:"Manutenção básica",date:today,time:"13:30",duration:60,price:150,requires_review:true}];
 portalWaitRows=[{id:"w",client:"Cliente fictícia",service:"Manutenção decorada",date:today,desired_dates:[today,day(1)],note:"Posso comparecer depois das 14h",period:"morning",status:"Aguardando"}];
 relationshipRows=[{id:"n",label:"Cliente fictícia",title:"Confirmação de agenda",message:"Mensagem de teste, sem envio real",kind:"confirmation",active:true,whatsapp_allowed:true}];
 careRows=[];state.ledger.push({id:"parcel-demo",date:today,type:"Saída",status:"A pagar",amount:1234.56,cat:"Materiais",desc:"Material de teste",method:"Cartão",installmentGroupId:"test-group",cardName:"Cartão fictício com nome longo",installmentDescription:"Compra parcelada de materiais para o estúdio",installmentIndex:1,installmentCount:3,installmentDue:today});`);
 run('state.ledger[1].purchaseDate=today;state.ledger[1].installmentDescription="Compra de materiais";state.ledger.push({...state.ledger[1],id:"parcel-demo-2",installmentIndex:2,status:"Pago",amount:100,date:today},{...state.ledger[1],id:"parcel-demo-3",installmentIndex:3,amount:50},{...state.ledger[1],id:"parcel-other",installmentGroupId:"other-group",installmentIndex:1,installmentCount:1,amount:25,status:"Pago",date:today})');
 const purchases=JSON.parse(run('JSON.stringify(installmentPurchaseGroups(state.ledger.filter(x=>x.installmentGroupId)))'));
 assert.equal(purchases.length,2,"Compras com a mesma descrição devem permanecer separadas");
 const purchase=purchases.find(x=>x.id==="test-group");
 assert.equal(purchase.rows.length,3);assert.equal(purchase.paid.length,1);assert.equal(purchase.total,1384.56);assert.equal(purchase.pendingTotal,1284.56);assert.equal(purchase.next.installmentIndex,1);
 assert.equal(purchases.find(x=>x.id==="other-group").complete,true);
 assert.match(run('installmentPurchaseCard(installmentPurchaseGroups(state.ledger.filter(x=>x.installmentGroupId)).find(x=>x.id==="test-group"))'),/1 de 3 parcelas pagas/);
 assert.match(run('adminProfileAvatar()'),/logo-pintart\.webp/);
 assert.match(run('adminProfileAvatar({...state.settings,adminAvatarMode:"custom",adminAvatarUrl:"https://example.invalid/logo.png"})'),/https:\/\/example\.invalid\/logo\.png/);
 assert.match(run('adminProfileAvatar({...state.settings,adminAvatarMode:"initials",professional:"Raquel"})'),/>R<\/span>/);
 assert.doesNotMatch(run('adminProfileAvatar({...state.settings,adminAvatarMode:"custom",adminAvatarUrl:"javascript:alert(1)"})'),/javascript:/);
 const out=[];
 for(const screen of JSON.parse(run("JSON.stringify(Object.keys(views))"))){
   run(`page=${JSON.stringify(screen)};tab="";menu=false;render()`);
   const base=nodes.get("app").innerHTML;out.push({name:screen,html:base});
   const tabs=[...new Set([...base.matchAll(/data-tab="([^"]+)"/g)].map(x=>x[1]))];
   for(const t of tabs){run(`tab=${JSON.stringify(t)};render()`);out.push({name:screen+"-"+t,html:nodes.get("app").innerHTML})}
 }
 run('page="formsDesk";tab="";menu=false;render()');
 assert.match(nodes.get("app").innerHTML,/data-page="formsDesk"[^>]*>[^]*?<span>Fichas<\/span>/);
 assert.match(nodes.get("app").innerHTML,/id="forms-desk"/);
 // Exercise the new directory cards with synthetic registration dates and maintenance history.
 run('state.clients.push({id:"directory-new",name:"Nova cliente teste",birth:clientDirectoryDate().slice(0,7)+"-15",registeredAt:clientDirectoryDate().slice(0,7)+"-01",last:day(-42,clientDirectoryDate()),clientActive:true,phone:"",email:"",cashback:19,noshow:3},{id:"directory-inactive",name:"Cliente inativa teste",birth:clientDirectoryDate().slice(0,7)+"-21",last:day(-42,clientDirectoryDate()),clientActive:false,phone:"",email:"",cashback:0,noshow:0});page="clients";tab="";filter="";render()');
 const directoryMain=nodes.get("app").innerHTML;
 for(const key of ["active","birthdays","new","overdue"])assert.match(directoryMain,new RegExp('data-tab="'+key+'" aria-pressed="false"'));
 assert.doesNotMatch(directoryMain,/Faltas acumuladas|Saldo de fidelidade|Manutenções próximas/);
 out.push({name:"clients-directory",html:directoryMain});
 for(const key of ["active","birthdays","new","overdue"]){
   const button={dataset:{tab:key}};
   const delegate=listeners.get("click").find(fn=>String(fn).includes("button[data-act],button[data-page],button[data-tab]"));
   assert.ok(delegate,"O atalho deve acionar o manipulador de navegação real");
   delegate({target:{closest:()=>button},preventDefault(){}});
   const html=nodes.get("app").innerHTML;
   assert.match(html,new RegExp('data-tab="'+key+'" aria-pressed="true"'));
   assert.match(html,/Nova cliente teste/);assert.match(html,/Ver todas as clientes/);
   if(key==="overdue"||key==="active"||key==="new")assert.doesNotMatch(html,/Cliente inativa teste/);
   if(key==="birthdays")assert.match(html,/Cliente inativa teste/);
   out.push({name:"clients-directory-"+key,html});
 }
 run('clientProfile("directory-new")');
 assert.match(nodes.get("modal").innerHTML,/Cashback disponível/);assert.match(nodes.get("modal").innerHTML,/Faltas acumuladas/);
 run('close();state.clients=state.clients.filter(x=>!x.id.startsWith("directory-"));tab="";filter=""');
 run('page="services";tab="";menu=false;serviceOpenCategories.add("Alongamento");serviceOpenCategories.add("Adicionais");render()');out.push({name:"services-expanded",html:nodes.get("app").innerHTML});
 run('page="dashboard";tab="";menu=true;render()');out.push({name:"menu",html:nodes.get("app").innerHTML,menu:true});
 run('page="tax";tab="taxInvoices";taxYear=today.slice(0,4);menu=false;render()');
 for(const [label,code] of [["expediente",'form("Editar expediente",businessHoursFields(state.settings),()=>{})'],["cliente",'clientForm("c")'],["servico",'serviceForm("s")'],["aprovacao","serviceApprovalForm()"],["insumo",'stockForm("p")'],["nfse-preparar",'taxInvoicePrepare("fiscal")'],["nfse-importar",'taxInvoiceImport("fiscal")'],["nfse-conferir",'taxInvoiceReview("fiscal",{key:"1".repeat(50),number:"1",competence:today,gross:150,issuerId:"00000000000000",issuerName:"Empresa fictícia",customerId:"",customerName:"Cliente fictícia"})']]){
  run(code);out.push({name:"modal-"+label,html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 }
 run('state.services.push({id:"paired-test",name:"Decoração de teste",cat:"Adicionais",price:6,duration:6,active:true,addonOnly:true,billingMode:"pair",addonMax:10,sharedNails:false});state.services.find(x=>x.id==="s").allowedAddons=["paired-test"];serviceForm("paired-test")');
 const pairModal=nodes.get("modal").innerHTML;
 assert.match(pairModal,/Máximo de pares por atendimento/);
 assert.match(pairModal,/id="f_addonMax"[^>]*value="5"[^>]*max="5"[^>]*step="1"/);
 assert.doesNotMatch(pairModal,/name="sharedNails"|Divide o limite de 10 unhas/);
 out.push({name:"modal-pair-limit",html:nodes.get("app").innerHTML,modal:pairModal});
 run('serviceForm("s")');
 const linkedPairModal=nodes.get("modal").innerHTML;
 assert.match(linkedPairModal,/id="f_addonLimit[0-9]+"[^>]*value="5"[^>]*max="5"[^>]*step="1"/);
 out.push({name:"modal-linked-pair-limit",html:nodes.get("app").innerHTML,modal:linkedPairModal});
 run('state.services=state.services.filter(x=>x.id!=="paired-test");state.services.find(x=>x.id==="s").allowedAddons=[]');
 run('page="finance";tab="installments";installmentOpenGroups.add("test-group");render()');
 assert.match(nodes.get("app").innerHTML,/data-installment-group="test-group" open/);
 assert.equal((nodes.get("app").innerHTML.match(/data-installment-group=/g)||[]).length,2);
 out.push({name:"finance-purchase-open",html:nodes.get("app").innerHTML});
 run('installmentOpenGroups.clear();page="finance";tab="";period="custom";render()');
 out.push({name:"finance-custom-period",html:nodes.get("app").innerHTML});
 run('period="all";render()');out.push({name:"finance-all-period",html:nodes.get("app").innerHTML});
 run('period="month";render();adminProfileMenu()');
 assert.match(nodes.get("modal").innerHTML,/Segurança da sessão/);
 out.push({name:"modal-admin-profile",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 run('adminAvatarForm()');assert.match(nodes.get("modal").innerHTML,/Imagem personalizada/);
 out.push({name:"modal-admin-avatar",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
  run('page="finance";tab="installments";render();installmentForm()');
 const installmentModal=nodes.get("modal").innerHTML;
 const categorySelect=installmentModal.match(/<select name="cat"[^>]*>[\s\S]*?<\/select>/)?.[0];
 assert.ok(categorySelect,"A compra parcelada deve usar uma lista de categorias");
 assert.match(categorySelect,/<option value="Materiais" selected>/);
 assert.match(categorySelect,/<option value="Serviço" /);
 assert.doesNotMatch(installmentModal,/<input[^>]*name="cat"/);
 assert.doesNotMatch(installmentModal,/name="costCenter"/);
 assert.match(categorySelect,/Criar nova categoria/);
 assert.match(installmentModal,/id="newInstallmentCategory" hidden/);
 assert.match(installmentModal,/<select name="card" required/);
 assert.match(installmentModal,/Itaú — Pintart/);
 assert.match(installmentModal,/InfinitePay — Pintart/);
 assert.match(installmentModal,/Cartão fictício com nome longo/);
 assert.equal(run('installmentInput({cat:"Materiais"}).costCenter'),"Materiais e estoque");
 assert.equal(run('installmentInput({cat:"Impostos"}).costCenter'),"Tributos");
 assert.equal(run('installmentInput({cat:"__new__",newCategory:"  Categoria nova  "}).cat'),"Categoria nova");
 assert.equal(run('installmentInput({cat:"__new__",newCategory:"materiais"}).cat'),"Materiais");
 assert.throws(()=>run('installmentInput({cat:"__new__",newCategory:" "})'),/categoria válida/);
 assert.throws(()=>run('installmentInput({cat:"__new__"})'),/categoria válida/);
 run('state.ledger.push({cat:"Categoria nova",costCenter:"Outros"})');
 assert.equal(run('installmentCategoryOptions().includes("Categoria nova")'),true);
 run('state.ledger.pop()');
 
 out.push({name:"modal-compra-parcelada",html:nodes.get("app").innerHTML,modal:installmentModal});
 run('page="finance";tab="fixed";render();fixedExpenseForm()');
 const fixedModal=nodes.get("modal").innerHTML;
 assert.match(fixedModal,/name="firstDate" type="date"/);
 const fixedFuture={settings:{fixedExpenses:[{id:"rent",name:"Aluguel do estúdio",cat:"Aluguel",amount:1000,startMonth:"2027-01",dueDay:10,active:true,reminderDays:3}]},ledger:[]};
 assert.equal(run('StudioRules.fixedOccurrences('+JSON.stringify(fixedFuture)+',"2026-12").length'),0);
 assert.equal(run('StudioRules.fixedReminders('+JSON.stringify(fixedFuture)+',"2026-12-27").filter(x=>x.days<0).length'),0);
 assert.equal(run('StudioRules.fixedOccurrences('+JSON.stringify(fixedFuture)+',"2027-01")[0].due'),"2027-01-10");
 const deletionSource={...fixedFuture,ledger:[{id:"paid",fixedExpenseId:"rent",status:"Pago"},{id:"wrong",fixedExpenseId:"rent",status:"A pagar"},{id:"other",status:"A pagar"}]};
 const deleted=JSON.parse(run('JSON.stringify(fixedExpenseDeletionDraft('+JSON.stringify(deletionSource)+',"rent"))'));
 assert.equal(deleted.settings.fixedExpenses.length,0);assert.deepEqual(deleted.ledger.map(x=>x.id),["paid","other"]);
 assert.match(fixedModal,/<select name="cat"/);assert.match(fixedModal,/Criar nova categoria/);assert.match(fixedModal,/Descrição complementar/);assert.doesNotMatch(fixedModal,/name="name"[^>]*required/);
 assert.equal(run('financeDescription({name:" "},"Internet","name")'),"Internet");
 assert.equal(run('financeDescription({name:"Internet do estúdio"},"Internet","name")'),"Internet do estúdio");
 assert.equal(run('financeCategoryInput({cat:"Marketing"},{cat:"Marketing",costCenter:"Outros"}).costCenter'),"Outros");
 run('state.settings.fixedExpenses=[{id:"f1",cat:"Categoria fixa de teste",name:"Conta particular de teste",amount:100,dueDay:1,startMonth:currentMonth,method:"Pix",reminderDays:3,active:true}]');
 assert.equal(run('expenseCategoryOptions().includes("Categoria fixa de teste")'),true);
 run('fixedExpenseForm("f1")');
 assert.match(nodes.get("modal").innerHTML,/Conta particular de teste/);
 out.push({name:"modal-despesa-fixa",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 run('page="finance";tab="";render();ledgerForm()');
 assert.doesNotMatch(nodes.get("modal").innerHTML,/name="costCenter"/);
 assert.doesNotMatch(nodes.get("modal").innerHTML,/name="type"/);
 assert.equal((nodes.get("app").innerHTML.match(/data-act="newLedgerMenu"/g)||[]).length,1);
 assert.doesNotMatch(nodes.get("app").innerHTML,/data-act="newExpense"/);
 run('newLedgerMenu()');
 assert.match(nodes.get("modal").innerHTML,/Registrar entrada/);
 assert.match(nodes.get("modal").innerHTML,/Registrar despesa/);
 out.push({name:"modal-novo-lancamento",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 run('state.suppliers.push({id:"supplier-fixture",name:"Fornecedor fictício",active:true});ledgerForm("","expense")');
 assert.match(nodes.get("modal").innerHTML,/Fornecedor fictício/);
 assert.match(nodes.get("modal").innerHTML,/name="supplierId"/);
 assert.match(nodes.get("modal").innerHTML,/Comprovante \(opcional\)/);
 assert.match(nodes.get("modal").innerHTML,/name="evidence" type="file"/);
 assert.doesNotMatch(nodes.get("modal").innerHTML,/name="evidence"[^>]*required/);
 assert.doesNotMatch(nodes.get("modal").innerHTML,/name="receiptRef"|name="clientLink"/);
 out.push({name:"modal-despesa-fornecedor",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 assert.doesNotMatch(nodes.get("modal").innerHTML,/name="type"/);
 assert.match(nodes.get("modal").innerHTML,/Registrar despesa/);
 run('ledgerForm("","gift")');
 const giftModal=nodes.get("modal").innerHTML;
 assert.match(giftModal,/Cliente vinculada/);
 assert.match(giftModal,/Cliente fictícia/);
 assert.match(giftModal,/Presentes de aniversário/);
 assert.match(giftModal,/Criar nova categoria/);
 assert.match(giftModal,/name="evidence" type="file"/);
 assert.doesNotMatch(giftModal,/name="desc"|name="receiptRef"|name="costCenter"/);
 out.push({name:"modal-gasto-cliente",html:nodes.get("app").innerHTML,modal:giftModal});
 run('ledgerForm()');

 assert.match(nodes.get("modal").innerHTML,/Criar nova categoria/);
 out.push({name:"modal-lancamento-financeiro",html:nodes.get("app").innerHTML,modal:nodes.get("modal").innerHTML});
 
 run('page="finance";tab="fixed";reportMonth=currentMonth;render();fixedPost("f1",currentMonth)');
 let fixedPostModal=nodes.get("modal").innerHTML;
 assert.match(fixedPostModal,/<option value="A pagar" selected>Pendente de pagamento/);
 assert.match(fixedPostModal,/Pagamento híbrido/);
 out.push({name:"modal-despesa-pendente",html:nodes.get("app").innerHTML,modal:fixedPostModal});
 run('fixedPost("f1",currentMonth,true)');
 fixedPostModal=nodes.get("modal").innerHTML;
 assert.match(fixedPostModal,/<option value="Pago" selected>Pago/);
 out.push({name:"modal-despesa-paga",html:nodes.get("app").innerHTML,modal:fixedPostModal});
 const hybrid=JSON.parse(run('JSON.stringify(getPayment({method:"Misto",amount:100,pay0:60,pay2:40}))'));
 assert.deepEqual(hybrid.payments,[{method:"Pix",amount:60},{method:"Dinheiro",amount:40}]);
 assert.throws(()=>run('getPayment({method:"Misto",amount:100,pay0:60,pay2:30})'),/soma/);
 const received=JSON.parse(run('JSON.stringify(StudioRules.addClientEntry(state,"c",{mode:"receive",date:today,desc:"Recebimento teste",amount:100,method:"Misto",parts:{Pix:60,Dinheiro:40},confirmed:true},{today,id:()=>"synthetic-receipt"}).ledger.at(-1))'));
 assert.equal(received.status,"Pago");assert.equal(received.amount,100);assert.deepEqual(received.payments,hybrid.payments);
  run("authPage()");out.push({name:"login",html:nodes.get("app").innerHTML});
 return out;
}
const photo="https://pintart.invalid/studio/logo-pintart.webp";
const service={id:"s",name:"Manutenção básica de alongamento até 28 dias",category:"Alongamento",subcategory:"Manutenções",price:150,duration:60,maximum_days:28,description:"Exemplo de manutenção para o teste visual. Fotos completas, sem recorte.",photos:[{id:"p",image:photo,title:"Exemplo de manutenção básica"}],addons:[{id:"r",name:"Reposição de unha quebrada",price:15,duration:15,max_qty:10},{id:"c",name:"Reposição de cantinho descolado ou roído",price:10,duration:10,max_qty:10}]};
const catalog={name:"Cliente fictícia com nome comprido",today:"2026-12-25",open:true,wait_open:true,services:[service,{id:"b",name:"Aplicação de blindagem",category:"Blindagem",price:120,duration:45},{id:"d",name:"Manutenção decorada de alongamento",category:"Alongamento",price:180,duration:90,photos:[{id:"p2",image:photo,title:"Exemplo de foto longa"}]}],content:{studio:"Pintart Esmalteria",professional:"Profissional de teste",phone:"+5547999999999",address:"Rua Teste, 123",pix:"12345678000199",pix_bank:"Banco Itaú Unibanco S.A.",special_hours:[{date:"2027-01-02",enabled:true,periods:[{start:"09:00",end:"15:00"}]}],email:"teste@example.invalid",about:"Sobre o estúdio. Conteúdo fictício de validação.",rules:"Agendamentos por categoria e serviço. Regras de teste.",weekly_hours:{1:{enabled:true,periods:[{start:"07:00",end:"12:00"},{start:"13:30",end:"21:00"}]}},media:[{id:"product",type:"products",title:"Produto fictício para cuidado das unhas",image:photo,category:"Cuidado",description:"Descrição de teste",url:"https://example.invalid/"},{id:"course",type:"courses",title:"Curso fictício",image:photo,description:"Curso de teste"}]}};
const response={appointments:[{id:"july",service:"Manutenção de julho",date:"2027-07-08",time:"13:00",status:"Confirmado",price:150,duration:60,repair_addons:[]},{id:"past",service:"Atendimento concluído",date:"2026-12-10",time:"09:00",status:"Concluído",price:100,duration:45,repair_addons:[],tracking:{origin:"manual",created_at:"2026-12-01T14:00:00Z",presence_status:"confirmed"},attendance:{arrival:"08:52"},timeline:[{kind:"attendance",when:"2026-12-10T11:52:00Z",time:"09:00",attendance:{arrival:"08:52"},actor_origin:"manual"}]},{id:"a",service:"Manutenção de alongamento",date:"2027-01-08",time:"08:00",status:"Confirmado",price:150,duration:60,can_change:true,can_repair:true,repair_addons:[],tracking:{origin:"online",created_at:"2026-12-01T14:00:00Z",presence_status:"pending"}},{id:"march",service:"Manutenção de março",date:"2027-03-11",time:"10:00",status:"Pendente",price:150,duration:60,repair_addons:[]}],requests:[],cashback:10,waitlist:[{id:"w",service:"Manutenção decorada",date:"2027-01-08",period:"morning",desired_dates:["2027-01-08","2027-01-09"],status:"Aguardando",note:"Também posso no próximo dia"}]};
async function customerSetup(page){
 await page.goto("https://pintart.invalid/studio/customer-fixture");
 await page.addScriptTag({content:read("phone.js")});await page.addScriptTag({content:read("pix.js")});await page.addScriptTag({content:read("rules.js")});
 await page.addScriptTag({content:`window.fixture=${JSON.stringify(catalog)};window.fakeMine=${JSON.stringify(response)};window.PintartPortal={hasSession:()=>true,academy:async()=>[{id:"course",title:"Curso fictício de unhas",description:"Detalhes do curso para validar layout.",hours:20,student_code:"PTA-TESTE",progress:{percent:35,done:2,total:6}}],relationship:async()=>({unread:1,rows:[{id:"n",title:"Horário disponível",message:"Notificação fictícia da lista de espera.",tab:"booking",kind:"wait_offer",expires_at:"2027-01-08T21:00:00Z"}]}),workspace:async a=>a==="financial_history"?{paid:150,pending:80,refunded:0,history_count:1,pending_rows:[{label:"Atendimento fictício pendente",day:"2027-01-08",amount:80,status:"scheduled"}],history:[{label:"Manutenção fictícia",day:"2026-12-25",amount:150,status:"paid",method:"Pix"}]}:a==="inspirations"?{studio:[{id:"i",kind:"studio",image:"${photo}",title:"Inspiração de decoração",service_id:"s"}],favorites:[],uploads:[],shared:[]}:a==="profile"?{name:"Cliente fictícia",birth:"2000-01-01",email:"teste@example.invalid",phone:"+5500000000000"}:window.fakeMine,rpc:async (a,args)=>{if(a==="catalog")return window.fixture;if(a==="accept_requirements"){window.acceptedItems=args.accepted;window.fixture.content.requirements=[];return {ok:true}}if(a==="requirements")return window.fixture.content.requirements||[];if(a==="mine")return window.fakeMine;if(a==="repair_options"){const r=window.fakeMine.appointments.find(x=>x.id===args.appointment_id);return {date:r.date,time:r.time,price:r.price,duration:r.duration,current:r.repair_addons,options:[{id:"r",name:"Reposição de unha quebrada",price:15,duration:5,max_qty:10}]}}if(a==="repair_quote"){window.repairQuoted=args;const r=window.fakeMine.appointments.find(x=>x.id===args.appointment_id),qty=args.addons[0]?.qty||0;return {available:!window.repairConflict,reason:window.repairConflict?"A duração ajustada não cabe neste horário.":null,price:150+qty*15,duration:60+qty*5,current_price:r.price,current_duration:r.duration,quote_token:"synthetic-quote"}}if(a==="repair_apply"){if(window.repairConflict||args.quote_token!=="synthetic-quote")throw Error("Reparo indisponível");const r=window.fakeMine.appointments.find(x=>x.id===args.appointment_id),qty=args.addons[0]?.qty||0;window.appliedRepair=args;r.price=150+qty*15;r.duration=60+qty*5;r.repair_addons=qty?[{id:"r",name:"Reposição de unha quebrada",qty}]:[];return {applied:true}}if(a==="slots")return {price:150+15*(args.addons?.[0]?.qty||0),duration:60+15*(args.addons?.[0]?.qty||0),slots:window.noSlots?[]:["08:00","09:30","10:00","13:30","15:00","17:30"]};throw Error("Ação externa não permitida em teste: "+a)}};`});
 const src=read("cliente.js"),start=src.lastIndexOf(' if(inviteTokens)invitePage(inviteTokens);');assert.ok(start>0);
 await page.addScriptTag({content:src.slice(0,start)+'window.openFixture=async()=>{catalog=window.fixture;await showPage()};window.loginFixture=loginPage;window.testPortalOrder=applyPortalTabOrder;})();'});
 await page.evaluate(()=>window.openFixture());
}
async function measure(page,kind){
 return page.evaluate(kind=>{
  const scope=kind==="modal"?document.querySelector("#modal"):kind==="menu"?document.querySelector(".sidebar"):document.querySelector("#customer-notifications[open]")||document;
  const viewport=document.documentElement.clientWidth,visible=e=>{const s=getComputedStyle(e),r=e.getBoundingClientRect();return r.width>0&&r.height>0&&s.visibility==="visible"&&s.display!=="none"&&!e.closest("[hidden],.hidden")};
  const clip=e=>{const raw=e.getBoundingClientRect();let r={left:raw.left,right:raw.right,top:raw.top,bottom:raw.bottom};for(let p=e.parentElement;p&&p!==document.body;p=p.parentElement){const s=getComputedStyle(p),b=p.getBoundingClientRect();if(/auto|scroll|hidden|clip/.test(s.overflowX)){r.left=Math.max(r.left,b.left);r.right=Math.min(r.right,b.right)}if(/auto|scroll|hidden|clip/.test(s.overflowY)){r.top=Math.max(r.top,b.top);r.bottom=Math.min(r.bottom,b.bottom)}}return r};
  const list=[...scope.querySelectorAll("button,a.btn,input:not([type=hidden]),select,textarea,summary")].filter(e=>visible(e)&&!(kind!=="menu"&&e.closest(".sidebar")&&getComputedStyle(e.closest(".sidebar")).position==="fixed")).map(e=>({e,r:clip(e),label:(e.innerText||e.getAttribute("aria-label")||e.placeholder||e.name||e.tagName).trim().slice(0,60)})).filter(({r})=>r.right>r.left+2&&r.bottom>r.top+2);
  const overlaps=[],overflow=[],square=[];
  for(let i=0;i<list.length;i++){const {e,r,label}=list[i];if(r.left<-2||r.right>viewport+2)overflow.push(label);
   if(e.matches(".btn,.tab,select,textarea,input:not([type=checkbox]):not([type=radio]):not([type=range]):not([type=color])")&&!e.closest(".search")&&parseFloat(getComputedStyle(e).borderTopLeftRadius)<5)square.push(label);
   for(let j=i+1;j<list.length;j++){const {e:f,r:s,label:l}=list[j];if(e.contains(f)||f.contains(e)||e.closest("label")&&e.closest("label")===f.closest("label"))continue;if(Math.min(r.right,s.right)-Math.max(r.left,s.left)>3&&Math.min(r.bottom,s.bottom)-Math.max(r.top,s.top)>3)overlaps.push(label+" / "+l)}
  }
  // Document horizontal scrolling is never intended; individual scrollable tables/calendars are.
  const offenders=document.documentElement.scrollWidth>viewport+2?[...document.querySelectorAll("body *")].filter(e=>visible(e)&&!e.closest(".sidebar,.tablewrap")&&e.getBoundingClientRect().right>viewport+2).map(e=>({tag:e.tagName,class:String(e.className?.baseVal||e.className||"").slice(0,80),right:Math.round(e.getBoundingClientRect().right),width:Math.round(e.getBoundingClientRect().width)})).slice(0,16):[];
  const y=window.scrollY;window.scrollTo(100000,y);const rootShift=Math.abs(window.scrollX);window.scrollTo(0,y);
  const dialogBody=kind==='modal'?scope.querySelector('.dialog-body'):null;const dialogOverflow=viewport<=900&&dialogBody?Math.max(0,dialogBody.scrollWidth-dialogBody.clientWidth):0;
  return {viewport,rootShift,dialogOverflow,body:document.documentElement.scrollWidth,offenders,overlap:[...new Set(overlaps)],overflow:[...new Set(overflow)],square:[...new Set(square)]};
 },kind);
}
function wrapper(body,customer=false){return '<!DOCTYPE html><html lang="pt-BR"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1,minimum-scale=1,maximum-scale=1,user-scalable=no,viewport-fit=cover"><link rel="stylesheet" href="fonts.css"><link rel="stylesheet" href="style.css">'+(customer?'<link rel="stylesheet" href="cliente.css"><link rel="stylesheet" href="push-settings.css">':'')+'<link rel="stylesheet" href="design-system.css">'+(customer?'<link rel="stylesheet" href="forms-ui.css"><link rel="stylesheet" href="cliente-actions.css">':'<link rel="stylesheet" href="addon-admin.css">')+'</head><body>'+body+'</body></html>'}
async function agendaMonthInteractions(page){
 await page.evaluate(()=>{
  const base=today.slice(0,7),next=new Date(today.slice(0,7)+"-01T12:00:00");next.setMonth(next.getMonth()+1);
  const future=new Date(next);future.setMonth(future.getMonth()+1);
  window.monthFixture={base,next:next.getFullYear()+"-"+String(next.getMonth()+1).padStart(2,"0"),future:future.getFullYear()+"-"+String(future.getMonth()+1).padStart(2,"0")};
  state=hydrate({settings:{professional:"Raquel",studio:"Pintart",publicOpen:false,openMonths:[base,window.monthFixture.future]},appointments:[{id:"month-appointment",date:base+"-12",time:"10:00",duration:60,status:"Confirmado",price:50}]});
  window.monthFixture.original=structuredClone(state);window.monthDrafts=[];
  StudioCloud.save=async draft=>{window.monthDrafts.push(structuredClone(draft));};
  page="agenda";tab="rules";date=base+"-01";render();
 });
 const months=await page.evaluate(()=>window.monthFixture);
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:800});
  await page.locator('[data-act="manageAgendaMonth:'+months.base+'"]').first().click();
  const modal=page.locator("#modal"),input=modal.locator("#f_month"),submit=modal.locator('button[type="submit"]');
  assert.equal(await input.inputValue(),months.base);
  assert.equal(await submit.innerText(),"Bloquear mês inteiro");
  assert.match(await modal.locator("#agendaMonthGlobal").innerText(),/Agenda online bloqueada no geral/);
  assert.equal(await modal.locator("[data-month-option]").count(),12);
  await modal.locator('[data-month-option="'+months.next+'"]').click();assert.equal(await submit.innerText(),"Desbloquear mês inteiro");
  await modal.locator('[data-month-option="'+months.base+'"]').click();assert.equal(await submit.innerText(),"Bloquear mês inteiro");
  await modal.locator("#agendaMonthNext").click();assert.equal(await submit.innerText(),"Desbloquear mês inteiro");
  await modal.locator("#agendaMonthPrev").click();assert.equal(await input.inputValue(),months.base);
  const geometry=await modal.locator(".dialog").evaluate(d=>({width:d.clientWidth,scroll:d.scrollWidth,left:d.getBoundingClientRect().left,right:d.getBoundingClientRect().right,viewport:innerWidth}));
  assert.ok(geometry.scroll<=geometry.width+2&&geometry.left>=-1&&geometry.right<=geometry.viewport+1,JSON.stringify(geometry));
  await modal.locator('[aria-label="Fechar"]').click();
 }
 await page.locator('[data-act="manageAgendaMonth:'+months.base+'"]').first().click();
 await page.locator('#modal button[type="submit"]').click();
 await page.waitForFunction(()=>window.monthDrafts.length===1&&!masterBusy);
 assert.deepEqual(await page.evaluate(()=>state.settings.openMonths),[months.future]);
 assert.equal(await page.locator('[data-act="manageAgendaMonth:'+months.base+'"]').first().innerText(),"Desbloquear mês inteiro");
 await page.locator('[data-act="manageAgendaMonth:'+months.base+'"]').first().click();
 await page.locator('[data-month-option="'+months.next+'"]').click();
 assert.equal(await page.locator('#modal button[type="submit"]').innerText(),"Desbloquear mês inteiro");
 await page.locator('#modal button[type="submit"]').click();
 await page.waitForFunction(()=>window.monthDrafts.length===2&&!masterBusy);
 assert.deepEqual(await page.evaluate(()=>state.settings.openMonths),[months.next,months.future]);
 assert.equal(await page.evaluate(()=>state.settings.publicOpen),false);
 assert.ok(await page.evaluate(()=>window.monthDrafts.every(d=>JSON.stringify(d.appointments)===JSON.stringify(window.monthFixture.original.appointments)&&d.settings.publicOpen===false)));
 console.log("Agenda mensal: botão interativo, escolha de mês, bloqueio e desbloqueio, trava geral e agendamentos preservados em 320/390/1280.");
}
async function agendaGlobalInteractions(page){
 await page.evaluate(()=>{
  window.globalAgendaOriginal=structuredClone(state);window.globalAgendaWrites=[];
  StudioCloud.save=async draft=>{window.globalAgendaWrites.push(structuredClone(draft));};
  page="agenda";tab="rules";render();
 });
 const action=page.locator('[data-act="manageAgendaGlobal"]'),modal=page.locator("#modal"),submit=modal.locator('button[type="submit"]');
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:800});
  assert.equal(await action.innerText(),"Desbloquear toda a agenda");
  await action.click();
  assert.equal(await submit.innerText(),"Desbloquear toda a agenda");
  assert.match(await modal.locator(".dialog-body").innerText(),/Meses bloqueados continuam bloqueados/);
  const geo=await modal.locator(".dialog").evaluate(d=>({width:d.clientWidth,scroll:d.scrollWidth,left:d.getBoundingClientRect().left,right:d.getBoundingClientRect().right,viewport:innerWidth}));
  assert.ok(geo.scroll<=geo.width+2&&geo.left>=-1&&geo.right<=geo.viewport+1,JSON.stringify(geo));
  await modal.locator('[aria-label="Fechar"]').click();
 }
 assert.equal(await page.evaluate(()=>window.globalAgendaWrites.length),0);
 await action.click();await submit.click();
 await page.waitForFunction(()=>window.globalAgendaWrites.length===1&&!masterBusy);
 assert.equal(await action.innerText(),"Bloquear toda a agenda");
 assert.equal(await page.evaluate(()=>state.settings.publicOpen),true);
 await action.click();
 assert.equal(await submit.innerText(),"Bloquear toda a agenda");
 assert.match(await modal.locator(".dialog-body").innerText(),/por tempo indeterminado/);
 await submit.click();await page.waitForFunction(()=>window.globalAgendaWrites.length===2&&!masterBusy);
 assert.equal(await action.innerText(),"Desbloquear toda a agenda");
 assert.equal(await page.evaluate(()=>state.settings.publicOpen),false);
 assert.ok(await page.evaluate(()=>window.globalAgendaWrites.every((d,i)=>JSON.stringify(d)===JSON.stringify({...window.globalAgendaOriginal,settings:{...window.globalAgendaOriginal.settings,publicOpen:i===0}}))));
 console.log("Agenda geral: alternância, confirmação, cancelamento, bloqueio mensal e agendamentos preservados em 320/390/1280.");
}
async function serviceInteractions(page){
 await page.goto("https://pintart.invalid/studio/admin-fixture");
 await page.addScriptTag({content:'window.savedDraft=null;window.StudioCloud={configured:true,subscribe(){},hasSession:()=>true,hasPending:()=>false,isBlocked:()=>false,hasRemembered:()=>false,save:async draft=>{window.savedDraft=structuredClone(draft)}};'});
 for(const m of [...modules,"app.js"])await page.addScriptTag({content:read(m)});
 await page.evaluate(()=>{
  state=hydrate({settings:{studio:"Pintart · teste de layout",portalCategoryConfig:[{name:"Esmaltação em gel",order:1,visible:true},{name:"Alongamento",order:2,visible:true}]},services:[
   {id:"s",name:"Manutenção básica de alongamento com nome comprido para telas estreitas",cat:"Alongamento",subcat:"Manutenções",price:150,duration:60,maintenance:28,active:true},
   {id:"r",name:"Reposição de canto descolado",cat:"Adicionais",price:10,duration:15,secondary:true,active:false},
   {id:"x",name:"Serviço arquivado de teste",cat:"Alongamento",price:80,duration:30,archivedAt:today,active:false}
  ],revisions:[{id:"p",service:"s",date:day(3),price:180}]});
  cloudStatus="online";page="services";tab="";filter="";render();
 });
 await page.setViewportSize({width:390,height:844});
 const nav=page.locator(".svc-nav");
 assert.equal(await nav.locator("button").count(),5);
 assert.equal(await page.locator(".svc-category").count(),3);
 await page.locator('.svc-category[data-service-category="Alongamento"] summary').click();
 const card=page.locator('.svc-category[data-service-category="Alongamento"] .svc-card');
 await card.waitFor({state:"visible"});assert.match(await card.innerText(),/150,00/);
 assert.match(await card.innerText(),/28 dias/);
 await page.locator("#search").fill("reposicao");assert.equal(await page.locator(".svc-category").count(),1);
 assert.match(await page.locator(".svc-category").innerText(),/Reposição/);
 await page.locator("#search").fill("");assert.equal(await page.locator(".svc-category").count(),3);
 await nav.locator('[data-tab="all"]').click();assert.equal(await page.locator(".svc-card").count(),2);
 await nav.locator('[data-tab="archived"]').click();assert.match(await page.locator(".svc-archive-list").innerText(),/Serviço arquivado de teste/);
 await page.locator('[data-act="restore:services:x"]').click();assert.match(await page.locator("#modal-title").innerText(),/Restaurar/);
 await page.locator('#modal [aria-label="Fechar"]').click();
 await nav.locator('[data-tab="prices"]').click();assert.match(await page.locator(".svc-page").innerText(),/180,00/);
 await nav.locator('[data-tab="servicePhotos"]').click();assert.match(await page.locator(".svc-page").innerText(),/Fotos dos serviços/);
 await nav.locator('[data-tab=""]').click();
 await page.locator('[data-act="categoryCreate"]').click();await page.locator("#f_name").fill("Blindagem");
 await page.locator('#modal button[type=submit]').click();await page.locator('.svc-category[data-service-category="Blindagem"]').waitFor();
 assert.equal(await page.evaluate(()=>savedDraft.services.length),3);
 assert.equal(await page.evaluate(()=>savedDraft.settings.portalCategoryConfig.some(x=>x.name==="Blindagem")),true);
 await page.locator('.svc-category[data-service-category="Blindagem"] [data-act^="serviceForCategory:"]').click();assert.equal(await page.locator("#f_cat").inputValue(),"Blindagem");
 await page.locator('#modal [aria-label="Fechar"]').click();
 await page.locator('[data-act="categoryCreate"]').click();await page.locator("#f_name").fill("blindagem");
 await page.locator('#modal button[type=submit]').click();assert.match(await page.locator("#modalError").innerText(),/distinto/);
 await page.locator('#modal [aria-label="Fechar"]').click();
 for(const width of widths){
  await page.setViewportSize({width,height:width<600?844:900});
  await page.locator(".svc-category").evaluateAll(nodes=>nodes.forEach(n=>n.open=true));
  // An intentionally sticky header may cover scrolled content; verify the actual page layout at the top.
  await page.evaluate(async()=>{window.scrollTo({top:0,left:0,behavior:"instant"});await new Promise(r=>requestAnimationFrame(()=>requestAnimationFrame(r)))});
  const result=await measure(page,"normal");
  assert.equal(result.body<=result.viewport+2,true,JSON.stringify({width,result}));
  assert.deepEqual(result.overlap,[],JSON.stringify({width,result}));
  assert.deepEqual(result.overflow,[],JSON.stringify({width,result}));
 }
 console.log("Serviços: navegação, busca, categorias, criação, duplicidade, formulário, arquivo, reajustes, catálogo e 19 larguras validados com dados fictícios.");
}
async function clientDirectoryPairInteractions(page){
 // Real click and save interactions, with test-only data and a mocked save.
 for(const width of [390,1280]){
  await page.setViewportSize({width,height:844});
  await page.evaluate(()=>{
   close();window.savedDraft=null;StudioCloud.save=async draft=>{window.savedDraft=structuredClone(draft)};
   StudioCloud.clientRegistrationDates=async()=>[{client_id:"history-new",registered_on:clientDirectoryDate().slice(0,7)+"-01"}];
   clientRegistrationDates=null;clientRegistrationCheckedAt=0;clientRegistrationLoading=false;clientRegistrationFailed=false;
   const d=clientDirectoryDate(),m=d.slice(0,7);
   state=hydrate({settings:{professional:"Raquel",studio:"Pintart"},clients:[
    {id:"manual-new",name:"Nova cliente teste",birth:m+"-15",registeredAt:m+"-01",last:day(-42,d),clientActive:true,phone:"",email:"",cashback:19,noshow:3},
    {id:"inactive",name:"Cliente inativa teste",birth:m+"-21",last:day(-42,d),clientActive:false,phone:"",email:"",cashback:0,noshow:0},
    {id:"history-new",name:"Cadastro pelo histórico",birth:"",last:"",phone:"",email:"",cashback:0,noshow:0},
    {id:"old",name:"Cliente antiga teste",birth:"",registeredAt:day(-70,d),last:d,clientActive:true,phone:"",email:"",cashback:0,noshow:0}
   ],services:[
    {id:"primary",name:"Manutenção teste",cat:"Alongamento",price:100,duration:60,maintenance:21,active:true,allowedAddons:["pair"]},
    {id:"pair",name:"Decoração por par",cat:"Adicionais",price:6,duration:6,active:true,addonOnly:true,billingMode:"pair",addonMax:8,sharedNails:false}
   ]});
   page="clients";tab="";filter="";render();
  });
  await page.waitForFunction(()=>document.querySelector("[data-client-new-count]")?.textContent==="2");
  const names=()=>page.locator("#client-directory-results .client-name-link").allTextContents();
  const expected={active:["Cadastro pelo histórico","Cliente antiga teste","Nova cliente teste"],birthdays:["Nova cliente teste","Cliente inativa teste"],new:["Cadastro pelo histórico","Nova cliente teste"],overdue:["Nova cliente teste"]};
  for(const key of Object.keys(expected)){
   await page.locator('.client-directory-card[data-tab="'+key+'"]').click();
   assert.deepEqual(await names(),expected[key],key+" "+width);
   assert.equal(await page.locator('.client-directory-card[data-tab="'+key+'"]').getAttribute("aria-pressed"),"true");
   await page.evaluate(()=>window.scrollTo(0,0));
   const layout=await measure(page,"normal");
   assert.ok(layout.body<=layout.viewport+2&&!layout.overflow.length&&!layout.overlap.length,JSON.stringify({width,key,layout}));
  }
  await page.locator("#client-directory-results .client-name-link").first().click();
  assert.match(await page.locator("#modal").innerText(),/Cashback disponível/);assert.match(await page.locator("#modal").innerText(),/Faltas acumuladas/);
  await page.locator('#modal [aria-label="Fechar"]').click();
  await page.locator('#client-directory-results [data-tab=""]').click();assert.equal((await names()).length,4);
  await page.evaluate(()=>{page="services";tab="";render();serviceForm("pair")});
  const limit=page.locator("#f_addonMax");
  assert.equal(await limit.inputValue(),"4");assert.equal(await limit.getAttribute("max"),"5");
  assert.equal(await page.locator('#modal [name="sharedNails"]').count(),0);
  await limit.fill("6");assert.equal(await limit.evaluate(el=>el.checkValidity()),false);
  await limit.fill("5");assert.equal(await limit.evaluate(el=>el.checkValidity()),true);
  await page.locator("#f_billingMode").selectOption("block");assert.ok(await limit.isHidden());
  await page.locator("#f_billingMode").selectOption("pair");assert.equal(await limit.inputValue(),"5");
  await page.locator('#modal button[type="submit"]').click();
  await page.waitForFunction(()=>state.services.find(x=>x.id==="pair")?.addonMax===10);
  assert.equal(await page.evaluate(()=>window.savedDraft.services.find(x=>x.id==="pair").addonMax),10);
  await page.evaluate(()=>serviceForm("primary"));
  const linked=page.locator("#f_addonLimit0");
  assert.equal(await linked.inputValue(),"5");assert.equal(await linked.getAttribute("max"),"5");
  await linked.fill("3");await page.locator('#modal button[type="submit"]').click();
  await page.waitForFunction(()=>state.services.find(x=>x.id==="primary")?.addonRates?.pair?.addonMax===6);
  assert.equal(await page.evaluate(()=>StudioRules.compatibleAddons(state,"primary").find(x=>x.id==="pair").addonMax),6);
  console.log("Clientes e adicionais: filtros, perfil, 5 pares salvos, bloco e vínculo individual",width);
 }
}
async function studioRulesInteractions(page){
 await page.setViewportSize({width:390,height:667});
 const item={kind:"term",id:"studio-rules",version:"a".repeat(64),title:"Regras do estúdio",text:"# Acompanhantes\nRegra fictícia sobre acompanhantes.\n# Pagamentos\nRegra fictícia sobre pagamento."};
 await page.evaluate(async item=>{window.fixture.content.rules=item.text;window.fixture.content.requirements=[item];window.acceptedItems=null;await window.openFixture()},item);
 const form=page.locator("#requirements-form");
 await form.waitFor({state:"visible"});
 assert.match(await page.locator("#customer-app h1").innerText(),/Ciência das regras/);
 assert.equal(await form.locator(".rules-ack-copy details[open]").count(),2);
 assert.equal(await form.locator('input[type="checkbox"]').isChecked(),false);
 assert.equal(await page.locator('[data-customer-tab="booking"]').count(),0);
 await form.locator('button[type="submit"]').click();
 assert.equal(await page.evaluate(()=>window.acceptedItems),null);
 await form.locator('input[type="checkbox"]').check();
 await form.locator('button[type="submit"]').click();
 await page.locator('[data-customer-tab="booking"]').waitFor({state:"visible"});
 assert.deepEqual(await page.evaluate(()=>window.acceptedItems),[{kind:"term",id:"studio-rules",version:"a".repeat(64)}]);
 await page.locator('[data-customer-tab="rules"]').click();
 assert.match(await page.locator("#customer-rules").innerText(),/confirmou a ciência/);
 await page.evaluate(()=>window.openFixture());
 assert.equal(await page.locator("#requirements-form").count(),0);
 await page.evaluate(async item=>{window.fixture.content.requirements=[{...item,version:"b".repeat(64),text:item.text+" Atualizada."}];await window.openFixture()},item);
 await form.waitFor({state:"visible"});
 assert.equal(await form.locator('input[type="checkbox"]').isChecked(),false);
 await form.locator('input[type="checkbox"]').check();
 await form.locator('button[type="submit"]').click();
 await page.locator('[data-customer-tab="booking"]').waitFor({state:"visible"});
 assert.equal((await page.evaluate(()=>window.acceptedItems))[0].version,"b".repeat(64));
 console.log("Regras do estúdio: ciência obrigatória, categorias, nova versão e sem repetição após confirmação.");
}
async function profileInteractions(page){
 await page.goto("https://pintart.invalid/studio/admin-fixture");
 await page.addScriptTag({content:'window.StudioCloud={configured:true,subscribe(){},hasSession:()=>true,hasPending:()=>false,isBlocked:()=>false,hasRemembered:()=>false,customerWorkspace:async (action,args)=>{if(action!=="admin_profile")throw Error("Unexpected action");window.emergencyReads.push(args.client_id);if(args.client_id==="c1")return {emergency_name:"Contato fictício",emergency_phone:"+5547999991234"};return {emergency_name:"",emergency_phone:""};}};window.emergencyReads=[];'});
 for(const m of [...modules,"app.js"])await page.addScriptTag({content:read(m)});
 await page.evaluate(()=>{state=hydrate({clients:[{id:"c1",name:"Cliente fictícia",phone:"+5547999994321",notes:"Observação fictícia"},{id:"c2",name:"Outra cliente",phone:"+5547999994322"}]});cloudStatus="online";page="clients";render();clientProfile("c1")});
 const contact=page.locator("#client-emergency-contact");
 await contact.getByText("Contato fictício").waitFor({state:"visible"});
 assert.equal(await contact.locator('a[href="tel:+5547999991234"]').count(),1);
 assert.equal(await contact.locator('a[href="https://wa.me/5547999991234"]').count(),1);
 assert.match(await contact.innerText(),/\+55 \(47\) 9 9999-1234/);
 assert.equal(await page.locator(".client-profile-actions button").count(),16);
 assert.equal(await page.locator(".client-profile-actions [data-act='accessUnlock:c1']").count(),1);
 assert.equal(await page.locator(".client-profile-actions [data-act='clientHistory:c1']").count(),1);
 assert.equal(await page.locator(".client-profile-actions [data-act='formsClient:c1']").count(),1);
 assert.equal(await page.locator(".client-profile-actions [data-act='clientHistoryContact:c1']").count(),1);
 assert.equal(await page.locator(".client-profile-actions [data-act=\'clientAccount:c1\']").count(),1);
 assert.equal(await page.locator(".client-profile-actions [data-act=\'clientPaymentPolicy:c1\']").count(),1);
 assert.equal(await page.locator(".client-profile-metric").count(),7);
 assert.equal(await page.locator(".client-emergency-card [data-act='workspaceProfile:c1']").count(),1);
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:width<600?667:900});
  const result=await measure(page,"modal");
  assert.ok(!result.overlap.length&&!result.overflow.length&&result.body<=result.viewport+2,JSON.stringify(result));
  const top=await page.locator(".client-emergency-card").evaluate(el=>{const r=el.getBoundingClientRect();return {top:r.top,bottom:r.bottom,height:innerHeight}});
  assert.ok(top.top>=0&&top.bottom<top.height,"Contato de emergência deve aparecer ao abrir o perfil");
  await page.screenshot({path:path.join("responsive-results","admin-perfil-emergencia-"+width+".png"),fullPage:false});
  console.log("Perfil de cliente: contato prioritário, ações e layout",width);
 }
 await page.evaluate(()=>clientProfile("c2"));
 await page.locator("#client-emergency-contact").getByText("Telefone não cadastrado").waitFor({state:"visible"});
 assert.equal(await page.locator("#client-emergency-contact a").count(),0);
 assert.doesNotMatch(await page.locator("#client-emergency-contact").innerText(),/Contato fictício/);
 assert.deepEqual(await page.evaluate(()=>window.emergencyReads),["c1","c2"]);
 console.log("Contato de emergência: ausência sem links incorretos, dados isolados por cliente");
 await page.evaluate(()=>{window.unlockCalls=[];StudioCloud.accessUnlock=async(cpf,email,confirmed)=>{window.unlockCalls.push({cpf,email,confirmed});return {ok:true,expires_at:"2026-12-30T15:00:00Z"}};clientProfile("c1")});
 await page.locator('[data-act="accessUnlock:c1"]').click();
 await page.locator('#f_cpf').fill("111.444.777-35");
 await page.locator('#f_email').fill("qa@example.com");
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:width<600?667:900});
  const m=await measure(page,"modal");assert.ok(!m.overlap.length&&!m.overflow.length&&m.body<=m.viewport+2,JSON.stringify(m));
 }
 await page.locator('#modal button[type="submit"]').click();
 await page.locator('#modalError').getByText("Confirme a identidade",{exact:false}).waitFor();
 assert.equal(await page.evaluate(()=>window.unlockCalls.length),0);
 await page.locator('#modal input[name="confirmed"]').check();
 await page.locator('#modal button[type="submit"]').click();
 await page.locator('#modal.hidden').waitFor({state:"attached"});
 assert.deepEqual(await page.evaluate(()=>window.unlockCalls),[{cpf:"11144477735",email:"qa@example.com",confirmed:true}]);
 assert.equal(await page.evaluate(()=>state.clients.length),2);
 console.log("Desbloqueio de acesso: exige confirmação, CPF normalizado, e-mail, sem alterar cadastro; layout 320/390/1280.");

 await page.evaluate(()=>{
  window.historyQueries=[];window.contactRecords=[];
  StudioCloud.clientHistory=async filter=>{window.historyQueries.push({...filter});return {total:51,limit:50,rows:[{client_name:"Cliente fictícia",source:"ledger_entries",operation:"update",occurred_at:"2027-01-15T14:00:00Z",before_data:{status:"A pagar",amount:150,description:"<script>registro</script>"},after_data:{status:"Pago",amount:150,description:"<script>registro</script>"}}]}};
  StudioCloud.registerClientContact=async args=>{window.contactRecords.push(args);return {id:123}};
 });
 await page.evaluate(()=>clientProfile("c1"));
 await page.locator('[data-act="clientHistory:c1"]').click();
 await page.locator(".client-history-event").first().waitFor({state:"visible"});
 assert.equal(await page.locator('#f_client_id').inputValue(),"c1");
 await page.locator(".client-history-details summary").click();
 assert.match(await page.locator(".client-history-fields").innerText(),/Antes: A pagar/);
 assert.match(await page.locator(".client-history-fields").innerText(),/Depois: Pago/);
 assert.equal(await page.locator(".client-history-event script").count(),0);
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:width<600?667:900});
  const result=await measure(page,"modal");
  assert.ok(!result.overlap.length&&!result.overflow.length&&result.body<=result.viewport+2,JSON.stringify(result));
 }
 await page.locator('#f_from').fill('2027-01-01');
 await page.locator('#f_to').fill('2027-01-31');
 await page.locator('#modalForm button[type="submit"]').click();
 await page.locator(".client-history-event").first().waitFor({state:"visible"});
 assert.deepEqual(await page.evaluate(()=>window.historyQueries.at(-1)),{client_id:"c1",from:"2027-01-01",to:"2027-01-31",offset:0});
 await page.locator('[data-act="clientHistoryPage:50"]').click();
 await page.locator(".client-history-event").first().waitFor({state:"visible"});
 assert.equal(await page.evaluate(()=>window.historyQueries.at(-1).offset),50);
 await page.locator('[data-act="clientHistoryContact:c1"]').click();
 await page.locator('#f_channel').selectOption('WhatsApp');
 await page.locator('#f_result').selectOption('respondido');
 await page.locator('#f_note').fill('Retorno fictício');
 await page.locator('#modalForm button[type="submit"]').click();
 await page.waitForFunction(()=>window.contactRecords.length===1);
 assert.deepEqual(await page.evaluate(()=>window.contactRecords[0]),{client_id:"c1",channel:"WhatsApp",result:"respondido",note:"Retorno fictício"});
 console.log("Histórico: eventos antigos e novos, filtro de período, paginação segura e contato registrado (simulados).");
 await page.evaluate(()=>{close();window.flagWrites=[];StudioCloud.save=async draft=>window.flagWrites.push(structuredClone(draft));StudioCloud.push=async action=>{if(action!=="client_statuses")throw Error("Unexpected");return [{client_id:"c1",devices:2}]};state=hydrate({clients:[{id:"c1",name:"Cliente ativa de teste",phone:"+5547999994321",noshow:0,cashback:0},{id:"c2",name:"Outra cliente de teste",phone:"+5547999994322",noshow:1,cashback:0}],appointments:[]});page="clients";render()});
 const flag=page.locator('[data-client-flag="c1"]'),active=page.locator('[data-client-active="c1"]');
 await page.locator('[data-client-push-status="c1"]').getByText("Notificações ativadas",{exact:true}).waitFor({state:"visible"});
 assert.match(await page.locator('[data-client-push-status="c1"]').innerText(),/2 aparelhos inscritos/);
 assert.match(await page.locator('[data-client-push-status="c2"]').innerText(),/Notificações não ativadas/);
 assert.equal(await flag.inputValue(),"green");assert.equal(await page.locator('[data-client-flag="c2"]').inputValue(),"red");
 for(const width of [320,390,768,1280,1440]){
   await page.setViewportSize({width,height:width<600?667:900});
   const layout=await measure(page,"normal");assert.ok(!layout.overlap.length&&!layout.overflow.length&&layout.body<=layout.viewport+2,JSON.stringify(layout));
   const tableSize=await page.locator(".client-list-table .tablewrap").evaluate(el=>({width:el.clientWidth,scroll:el.scrollWidth}));
   assert.ok(tableSize.scroll<=tableSize.width+2,JSON.stringify(tableSize));
   const records=await page.locator(".client-list-table tbody tr").evaluateAll(rows=>rows.map(row=>{
     const name=row.querySelector(".client-name-link"),flag=row.querySelector("[data-client-flag]"),active=row.querySelector("[data-client-active]");
     const n=name.getBoundingClientRect(),f=flag.getBoundingClientRect(),a=active.getBoundingClientRect();
     return {color:getComputedStyle(row).backgroundColor,below:f.top>=n.bottom,sameRow:Math.abs(f.top-a.top)<2,sameCell:name.closest("td")===flag.closest("td"),vertical:getComputedStyle(name.closest("td")).verticalAlign};
   }));
   assert.notEqual(records[0].color,records[1].color);
   for(const row of records)assert.ok(row.below&&row.sameRow&&row.sameCell&&row.vertical==="top",JSON.stringify(row));
 }
 await flag.selectOption("yellow");await page.waitForFunction(()=>state.clients[0].paymentFlag==="yellow"&&!masterBusy);
 assert.equal(await page.evaluate(()=>state.clients[0].paymentAdvancePercent),50);
 assert.equal(await page.evaluate(()=>clientSelfBookingAllowed(state.clients[0])),false);
 await flag.selectOption("red");await page.waitForFunction(()=>state.clients[0].paymentFlag==="red"&&!masterBusy);
 assert.equal(await page.evaluate(()=>state.clients[0].paymentAdvancePercent),100);
 await flag.selectOption("green");await page.waitForFunction(()=>state.clients[0].paymentFlag==="green"&&!masterBusy);
 assert.equal(await page.evaluate(()=>clientSelfBookingAllowed(state.clients[0])),true);
 await active.selectOption("false");await page.waitForFunction(()=>state.clients[0].clientActive===false&&!masterBusy);
 assert.equal(await page.evaluate(()=>clientSelfBookingAllowed(state.clients[0])),false);
 await active.selectOption("true");await page.waitForFunction(()=>state.clients[0].clientActive===true&&!masterBusy);
 assert.equal(await page.evaluate(()=>clientSelfBookingAllowed(state.clients[0])),true);
 assert.equal(await page.evaluate(()=>state.clients[1].noshow),1);
 assert.equal(await page.evaluate(()=>window.flagWrites.length),5);
 console.log("Lista de clientes: gestão direta das flags e situação, notificações por aparelho, cinco larguras, histórico de faltas preservado.");


}

async function mobileDialogGestures(browser,fixture){
 const context=await browser.newContext({viewport:{width:390,height:844},isMobile:true,hasTouch:true,deviceScaleFactor:3});
 const page=await context.newPage();
 try{
  await page.setContent(wrapper('<div id="app"></div><div class="modal" id="modal">'+fixture.modal+'</div>'));
  await page.addStyleTag({content:read("style.css")});await page.addStyleTag({content:read("design-system.css")});
  const body=page.locator(".dialog-body");
  const before=await body.evaluate(el=>({width:el.clientWidth,scrollWidth:el.scrollWidth,scrollHeight:el.scrollHeight,height:el.clientHeight,scrollLeft:el.scrollLeft,left:el.getBoundingClientRect().left}));
  assert.ok(before.scrollHeight>before.height,"A janela deve continuar rolável verticalmente");
  assert.ok(before.scrollWidth<=before.width+1,JSON.stringify(before));
  const cdp=await context.newCDPSession(page);
  async function swipe(x,y,dx,dy){
   await cdp.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[{x,y}]});
   for(let i=1;i<=10;i++){await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x:x+dx*i/10,y:y+dy*i/10}]});await page.waitForTimeout(20)}
   await cdp.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});await page.waitForTimeout(250);
  }
  const r=await body.boundingBox();
  await swipe(r.x+r.width*.80,r.y+r.height*.35,-r.width*.62,0);
  const moved=await body.evaluate(el=>({left:el.scrollLeft,x:el.getBoundingClientRect().left,root:scrollX,visual:visualViewport.offsetLeft}));
  assert.equal(moved.left,0);assert.equal(moved.root,0);assert.equal(moved.visual,0);assert.equal(moved.x,before.left);
  await swipe(r.x+r.width*.5,r.y+r.height*.82,0,-r.height*.56);
  assert.ok(await body.evaluate(el=>el.scrollTop)>20,"Swipe vertical deve funcionar");
  const centerX=r.x+r.width/2,centerY=r.y+r.height/2;
  await cdp.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[{x:centerX-22,y:centerY},{x:centerX+22,y:centerY}]});
  for(let i=1;i<=6;i++)await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x:centerX-22-i*10,y:centerY},{x:centerX+22+i*10,y:centerY}]});
  await cdp.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});
  assert.ok(Math.abs(await page.evaluate(()=>visualViewport.scale)-1)<0.01,"O gesto de pinça não deve alterar a escala do aplicativo");
  console.log("Modal móvel com campos de data: gesto horizontal e zoom bloqueados, gesto vertical funcional.");
 }finally{await context.close()}
}
async function webkitDialogGeometry(fixture){
 const {webkit,devices}=require("playwright"),browser=await webkit.launch({headless:true});
 try{
  const page=await browser.newPage({...devices["iPhone 13"]});
  await page.setContent(wrapper('<div id="app"></div><div class="modal" id="modal">'+fixture.modal+'</div>'));
  await page.addStyleTag({content:read("style.css")});await page.addStyleTag({content:read("design-system.css")});
  const result=await page.locator(".dialog-body").evaluate(el=>{
   const bounds=el.getBoundingClientRect(),inner=[...el.querySelectorAll('input,select,textarea,button')].filter(x=>!x.closest('[hidden],.hidden')&&x.getBoundingClientRect().width>0).map(x=>({name:x.name||x.textContent,rect:x.getBoundingClientRect()}));
   el.scrollLeft=100;const left=el.scrollLeft;el.scrollTop=100;
   return {width:el.clientWidth,scrollWidth:el.scrollWidth,scrollLeft:left,scrollTop:el.scrollTop,overflowX:getComputedStyle(el).overflowX,touchAction:getComputedStyle(el).touchAction,outside:inner.filter(x=>x.rect.left<bounds.left-1||x.rect.right>bounds.right+1).map(x=>x.name)};
  });
  assert.ok(result.scrollWidth<=result.width+1&&result.scrollLeft===0&&!result.outside.length&&result.scrollTop>0,JSON.stringify(result));
  assert.equal(result.overflowX,"hidden");assert.equal(result.touchAction,"pan-y");
  console.log("WebKit em perfil iPhone: campos e datas contidos; rolagem vertical preservada.",JSON.stringify(result));
 }finally{await browser.close()}
}
async function appointmentsInteractions(page){
 await page.setViewportSize({width:390,height:844});
 await page.locator('[data-customer-tab="appointments"]').click();
 const history=page.locator("#customer-history");
 await history.locator('[data-appointment-month="2027-01"]').waitFor({state:"visible"});
 assert.ok(await page.locator(".customer-grid").isHidden(),"A agenda de reservas não deve aparecer em Meus agendamentos");
 assert.deepEqual(await history.locator("[data-appointment-month]").evaluateAll(nodes=>nodes.map(x=>x.dataset.appointmentMonth)),["2027-01","2027-03","2027-07"]);
 await history.locator("#appointment-month").selectOption("2027-07");
 assert.equal(await history.locator(".appointment-month-group").count(),1);
 assert.match(await history.locator(".appointment-month-group").innerText(),/Manutenção de julho/);
 await history.locator("#appointment-scope").selectOption("history");
 assert.match(await history.locator(".appointment-month-group").innerText(),/Atendimento concluído/);
 await history.locator(".customer-appointment-timeline summary").click();
 assert.match(await history.locator(".customer-appointment-timeline").innerText(),/08:52/);
 assert.match(await history.locator(".appointment-month-group").innerText(),/Agendado pela profissional/);
 await history.locator("#appointment-scope").selectOption("upcoming");
 await history.locator("#appointment-month").selectOption("2027-01");
 await history.locator('[data-repair="a"]').click();
 await history.locator('[name="needs_repair"][value="yes"]').check();
 await history.locator('[data-repair-option="r"]').selectOption("2");
 await page.evaluate(()=>window.repairConflict=true);
 await history.locator(".appointment-repair-form button[type=submit]").click();
 await history.locator("[data-repair-preview]").getByText("A duração ajustada não cabe neste horário.").waitFor({state:"visible"});
 assert.equal(await history.locator("[data-confirm-repairs]").count(),0);
 assert.equal(await page.evaluate(()=>window.fakeMine.appointments.find(x=>x.id==="a").price),150);
 await page.evaluate(()=>window.repairConflict=false);
 await history.locator(".appointment-repair-form button[type=submit]").click();
 await history.locator("[data-confirm-repairs]").click();
 await history.getByText("Reparos: 2x Reposição de unha quebrada").waitFor({state:"visible"});
 assert.equal(await history.locator("#appointment-month").inputValue(),"2027-01");
 assert.deepEqual(await page.evaluate(()=>window.appliedRepair.addons),[{id:"r",qty:2,billingMode:"unit"}]);
 assert.equal(await page.evaluate(()=>window.fakeMine.appointments.find(x=>x.id==="a").duration),70);
 await history.locator('[data-repair="a"]').click();
 await history.locator('[name="needs_repair"][value="no"]').check();
 await history.locator(".appointment-repair-form button[type=submit]").click();
 await history.locator("[data-confirm-repairs]").click();
 await history.getByText("Nenhum reparo informado").waitFor({state:"visible"});
 assert.deepEqual(await page.evaluate(()=>window.appliedRepair.addons),[]);
 await history.locator("#appointment-month").selectOption("");
 await page.evaluate(()=>window.testPortalOrder({tab_order:["appointments","booking","overview"]}));
 assert.deepEqual(await page.locator(".customer-menu-grid [data-customer-tab]").evaluateAll(nodes=>nodes.slice(0,3).map(x=>x.dataset.customerTab)),["appointments","booking","services"]);
 assert.equal(await page.locator('[data-customer-tab="appointments"]').getAttribute("aria-current"),"page");
 assert.ok(await history.isVisible());
 assert.ok(await page.locator(".customer-main-menu").isHidden());
 await page.locator('[data-customer-tab="overview"]').click();
 assert.ok(await page.locator(".customer-main-menu").isVisible());
 assert.ok(await history.isHidden());
 assert.equal(await page.locator(".customer-menu-grid [data-customer-tab]").first().getAttribute("data-customer-tab"),"appointments");
 console.log("Meus agendamentos: todos os meses em ordem, filtro, histórico, reparos, bloqueio de conflito e reordenação sem perder a tela.");
 await page.evaluate(()=>window.testPortalOrder(window.fixture.content));
}
async function customerMenuInteractions(page){
 const menu=page.locator(".customer-main-menu"),grid=menu.locator(".customer-menu-grid"),back=page.locator(".customer-menu-back");
 assert.equal(await page.locator(".customer-tabs").count(),0);
 assert.equal(await grid.count(),1);
 assert.equal(await page.locator(".overview-shortcut-grid").count(),1);
 await grid.locator('[data-customer-tab="academy"]').waitFor({state:"visible"});
 assert.equal(await grid.locator("[data-customer-tab]:visible").count(),12);
 assert.equal(await grid.locator('[data-customer-tab="anamnesis"]').count(),0);
 assert.equal(await grid.locator('[data-customer-tab="forms"]').getByText("Minhas fichas e fotos",{exact:true}).count(),1);
 assert.equal(await grid.locator(".overview-shortcut-icon svg").count(),12);
 assert.ok(await back.isHidden());
 await grid.locator('[data-customer-tab="notifications"] [data-menu-badge]').waitFor({state:"visible"});
 assert.match(await grid.locator('[data-customer-tab="notifications"]').innerText(),/Notificações.*1 pendência/s);
 for(const width of [320,390,768,1280,1920]){
  await page.setViewportSize({width,height:width<600?667:900});
  const layout=await grid.evaluate(el=>({columns:getComputedStyle(el).gridTemplateColumns.split(" ").length,icon:el.querySelector("svg").getBoundingClientRect().width,body:document.documentElement.scrollWidth,viewport:document.documentElement.clientWidth}));
  assert.equal(layout.columns,width<360?1:width<=640?2:width<=1023?3:4);
  const brand=await page.locator(".customer-horizontal-logo").evaluate(el=>el.getBoundingClientRect().width);assert.ok(brand>100);assert.equal(await page.locator("#customer-logout").getAttribute("aria-label"),"Sair da conta");assert.equal(await page.locator(".customer-welcome-message h1").innerText(),"Seu momento de ser cuidada");
  assert.ok(layout.icon>=22&&layout.body<=layout.viewport+2,JSON.stringify(layout));
 }
 await page.setViewportSize({width:390,height:844});
 await grid.locator('[data-customer-tab="booking"]').click();
 assert.ok(await menu.isHidden()&&await back.isVisible());
 await page.locator("#booking-category").selectOption({label:"Alongamento"});
 await page.locator("#service").selectOption("s");
 await page.locator("#qty-r").selectOption("2");
 await page.locator("#date").fill("2027-01-08");
 await page.locator("#date").blur();
 await page.evaluate(()=>{window.fixture.content.tab_order=["finance","appointments","booking","overview"];document.dispatchEvent(new Event("visibilitychange"))});
 await page.waitForFunction(()=>document.querySelector(".customer-menu-grid [data-customer-tab]").dataset.customerTab==="finance");
 assert.equal(await page.locator("#service").inputValue(),"s");
 assert.equal(await page.locator("#qty-r").inputValue(),"2");
 assert.equal(await page.locator("#date").inputValue(),"2027-01-08");
 assert.ok(await page.locator(".customer-grid").isVisible()&&await menu.isHidden());
 await back.locator("button").click();
 assert.ok(await menu.isVisible()&&await back.isHidden());
 assert.deepEqual(await grid.locator("[data-customer-tab]").evaluateAll(nodes=>nodes.slice(0,3).map(n=>n.dataset.customerTab)),["finance","appointments","booking"]);
 await page.evaluate(()=>{delete window.fixture.content.tab_order;window.testPortalOrder(window.fixture.content)});
 for(const width of [390,1280]){
   await page.setViewportSize({width,height:width<600?667:720});
   const notice=grid.locator('[data-customer-tab="notifications"]');
   await notice.scrollIntoViewIfNeeded();
   const y=await page.evaluate(()=>scrollY);
   await notice.click();
   await page.locator("#customer-notifications[open] [data-notice-card]").first().waitFor({state:"visible"});
   const geo=await page.locator("#customer-notifications").evaluate(d=>{const r=d.getBoundingClientRect(),card=d.querySelector("[data-notice-card]").getBoundingClientRect();return {top:r.top,bottom:r.bottom,height:innerHeight,cardTop:card.top,cardBottom:card.bottom,scroll:scrollY}});
   assert.ok(geo.top>=0&&geo.bottom<=geo.height+1&&geo.cardTop<geo.bottom&&geo.cardBottom>geo.top,JSON.stringify(geo));
   await page.locator("[data-close-notices]").click();await page.waitForFunction(expected=>Math.abs(scrollY-expected)<=2,y);
   assert.ok(await menu.isVisible());
   const bottom=grid.locator('[data-customer-tab="about"]');
   await bottom.scrollIntoViewIfNeeded();
   const homePosition=await page.evaluate(()=>scrollY);
   await bottom.click();await back.locator("button").click();
   await page.waitForFunction(expected=>Math.abs(scrollY-expected)<=2,homePosition);
   assert.equal(await page.locator(".customer-hero [data-pintart-install]").count(),1);
   assert.equal(await page.locator(".customer-brand-header [data-pintart-install]").count(),0);
 }
 await page.addStyleTag({content:read("forms-ui.css")});await page.addScriptTag({content:read("forms-ui.js")});
 await page.evaluate(()=>{window.PintartPortal.forms=async(action)=>action==="status"?{pending:0}:[]});
 for(const width of [390,1280]){
   await page.setViewportSize({width,height:width<600?667:720});
   const card=grid.locator('[data-customer-tab="forms"]');
   await card.scrollIntoViewIfNeeded();const y=await page.evaluate(()=>scrollY);
   await card.click();await page.locator("#pintart-forms-dialog[open]").waitFor({state:"visible"});
   assert.ok(await menu.isVisible());assert.ok(Math.abs(await page.evaluate(()=>scrollY)-y)<=2);
   await page.locator("#pintart-forms-dialog .pf-close").click();
   await page.locator("#pintart-forms-dialog").waitFor({state:"detached"});
   assert.ok(Math.abs(await page.evaluate(()=>scrollY)-y)<=2);
 }
  console.log("Menu único: 12 cartões com ícones e avisos, retorno, 5 larguras e sincronização de ordem sem perder escolhas.");
}


async function simpleCustomerPushInteractions(page){
 await page.evaluate(()=>{
   const key="pintart.push.device.v1.client";localStorage.removeItem(key);localStorage.removeItem(key+".declined");
   window.pushFixture={permission:"default",permissionCalls:0,subscriptions:0,revocations:0,categories:null,unread:2,read:false,acknowledged:false};
   const st=window.pushFixture;let currentSub=null;
   const mockRegistration={scope:location.origin+"/studio/cliente",active:{state:"activated"},pushManager:{
     getSubscription:async()=>currentSub,
     subscribe:async()=>{st.subscriptions++;currentSub={toJSON:()=>({endpoint:"https://fcm.googleapis.com/fcm/send/fixture",keys:{p256dh:"fixture",auth:"fixture"}}),unsubscribe:async()=>{currentSub=null;return true}};return currentSub}
   }};
   Object.defineProperty(navigator,"serviceWorker",{configurable:true,value:{getRegistrations:async()=>[mockRegistration],register:async()=>mockRegistration,addEventListener(){}}});
   Object.defineProperty(window,"PushManager",{configurable:true,value:function(){}});
   Object.defineProperty(window,"Notification",{configurable:true,value:{get permission(){return st.permission},requestPermission:async()=>{st.permissionCalls++;st.permission="granted";return "granted"}}});
   const categories=["agenda","reminders","waitlist","payments","announcements"];
   const fakeKey=btoa(String.fromCharCode(...Array(65).fill(1))).replace(/=+$/,"");
   window.PintartPortal.push=async(action,args)=>{
     if(action==="status")return {available:true,public_key:fakeKey,registered:!!st.categories,categories:st.categories||categories};
     if(action==="subscribe"){st.categories=args.categories;return {ok:true}}
     throw Error("A cliente não deve editar preferências nem disparar testes.");
   };
   window.PintartPortal.relationship=async (action,args={})=>{
     if(action==="read"&&args.id==="n")st.read=true;
     if(action==="ack"&&args.id==="ack"&&args.confirmed===true)st.acknowledged=true;
     st.unread=Number(!st.read)+Number(!st.acknowledged);
     return {unread:st.unread,rows:[
       {id:"old",title:"Aviso anterior",message:"Histórico",kind:"publication_studio",read_at:"2026-12-27T20:00:00Z"},
       {id:"n",title:"Horário disponível",message:"Aviso fictício",tab:"booking",kind:"wait_offer",expires_at:"2027-01-08T21:00:00Z",read_at:st.read?"2026-12-27T20:00:00Z":null},
       {id:"ack",title:"Comunicado",message:"Ciência obrigatória",kind:"publication_rules",requires_ack:true,read_at:st.acknowledged?"2026-12-27T20:00:00Z":null,acknowledged_at:st.acknowledged?"2026-12-27T20:00:00Z":null}
     ]};
   };
   window.PINTART_CONFIG={url:location.origin,publishableKey:"fixture"};
   const realFetch=window.fetch.bind(window);
   window.fetch=async(url,opts)=>{if(String(url).endsWith("/rest/v1/rpc/pintart_push_revoke")){st.revocations++;st.categories=null;return new Response("true",{status:200,headers:{"Content-Type":"application/json"}})};return realFetch(url,opts)};
 });
 await page.addScriptTag({content:read("push-settings.js")});
 await page.evaluate(()=>window.PintartPush.mount(document.querySelector("#customer-push-settings")));
 const push=page.locator("#customer-push-settings"),bell=page.locator("[data-customer-notification-bell]"),badge=bell.locator("[data-bell-badge]");
 const yes=push.getByRole("button",{name:"Sim",exact:true}),no=push.getByRole("button",{name:"Não",exact:true});
 await yes.waitFor({state:"visible"});assert.equal(await push.locator("input,select").count(),0);
 assert.equal(await badge.innerText(),"1");assert.match(await bell.getAttribute("aria-label"),/1 pendência/);
 for(const width of [320,390,430,768,1280]){
   await page.setViewportSize({width,height:width<600?667:900});
   const m=await measure(page,"normal");assert.ok(!m.overlap.length&&!m.overflow.length&&m.body<=m.viewport+2,JSON.stringify(m));
 }
 await no.click();await push.waitFor({state:"hidden"});
 assert.equal(await page.evaluate(()=>window.pushFixture.permissionCalls),0);
 await bell.click();await page.locator("#customer-notice-list .customer-notice-total").waitFor({state:"visible"});await page.locator(".customer-notice-preferences summary").click();await yes.waitFor({state:"visible"});
 assert.equal(await badge.innerText(),"2");assert.match(await bell.getAttribute("aria-label"),/2 pendências/);
 assert.equal(await page.locator("#customer-notifications #customer-push-settings").count(),1);
 assert.equal(await push.locator("input,select").count(),0);
 await yes.click();await page.waitForFunction(()=>document.querySelector("#customer-push-settings")?.dataset.pushState==="active");await page.locator(".customer-notice-preferences").waitFor({state:"hidden"});
 assert.deepEqual(await page.evaluate(()=>window.pushFixture.categories),["agenda","reminders","waitlist","payments","announcements"]);
 assert.equal(await page.evaluate(()=>window.pushFixture.permissionCalls),1);
 assert.equal(await page.evaluate(()=>window.pushFixture.subscriptions),1);
 assert.equal(await push.getByRole("button").count(),0);assert.equal(await push.locator("[data-push-deactivate]").count(),1);
 const inbox=page.locator("#customer-notice-list"),normal=inbox.locator('[data-notice-card="n"]'),required=inbox.locator('[data-notice-card="ack"]'),old=inbox.locator('[data-notice-card="old"]');
 assert.equal(await inbox.locator("[data-notice-card]").first().getAttribute("data-notice-state"),"unread");
 assert.equal(await normal.locator(".customer-notice-state").innerText(),"Não lida");
 assert.equal(await old.locator(".customer-notice-state").innerText(),"Lida");
 assert.match(await required.innerText(),/Ciência pendente/);
 assert.equal(await required.locator("[data-notice-read]").count(),0);
 assert.equal(await required.locator("[data-notice-ack]").isDisabled(),true);
 for(const width of [320,390,1280]){await page.setViewportSize({width,height:800});const m=await measure(page,"normal");assert.ok(!m.overlap.length&&!m.overflow.length&&m.body<=m.viewport+2,JSON.stringify(m));}
 await normal.locator('[data-notice-read="n"]').click();
 await normal.locator(".customer-notice-state.is-read").waitFor({state:"visible"});
 assert.equal(await badge.innerText(),"1");
 assert.equal(await normal.locator("[data-notice-read]").count(),0);
 assert.equal(await required.locator(".customer-notice-state").innerText(),"Não lida");
 await inbox.locator("[data-notice-refresh]").click();
 await normal.locator(".customer-notice-state.is-read").waitFor({state:"visible"});
 await required.locator("[data-notice-check]").check();
 await required.locator("[data-notice-ack]").click();
 await badge.waitFor({state:"hidden"});
 assert.equal(await bell.getAttribute("aria-label"),"Notificações");
 assert.match(await required.innerText(),/Ciência confirmada/);
 assert.equal(await inbox.locator("[data-notice-card]").count(),3);
 await page.evaluate(()=>{window.PintartPortal.forms=async action=>action==="status"?{pending:1,anamnesis_pending:1}:[{id:"test-f",title:"Anamnese pendente",kind:"anamnesis",status:"pending"}]});
 await inbox.locator("[data-notice-refresh]").click();await inbox.getByText("1 pendência em aberto",{exact:true}).waitFor();assert.ok(await inbox.getByText("Anamnese pendente",{exact:true}).isVisible());assert.equal(await badge.innerText(),"1");
 await page.evaluate(()=>{window.PintartPortal.forms=async action=>action==="status"?{pending:0}:[]});await inbox.locator("[data-notice-refresh]").click();await badge.waitFor({state:"hidden"});
 await page.locator("[data-close-notices]").click();
 await push.waitFor({state:"hidden"});assert.ok(await push.isHidden(),"Não repetir a pergunta após aceitar");
 await page.locator('[data-customer-tab="notifications"]').click();await page.locator(".customer-notice-preferences summary").click();await push.getByRole("button",{name:"Desativar",exact:true}).click();await yes.waitFor({state:"visible"});
 assert.equal(await page.evaluate(()=>window.pushFixture.revocations),1);
 assert.equal(await page.evaluate(()=>window.pushFixture.categories),null);
 await page.locator("[data-close-notices]").click();await push.waitFor({state:"hidden"});assert.ok(await push.isHidden(),"Não repetir após recusar/desativar");
 await page.evaluate(()=>{localStorage.removeItem("pintart.push.device.v1.client");localStorage.removeItem("pintart.push.device.v1.client.declined")});
 console.log("Notificações da cliente: sininho e badge, cinco larguras, aceite Sim/Não, todas as categorias, revogação, sem preferências individuais.");
}

async function bookingFinishInteractions(page){
 await page.evaluate(async()=>{
  window.fixture.services[0].addons.push({id:"dec-test",name:"Decorações difíceis feitas à mão",price:10,duration:5,max_qty:10,billing_mode:"pair",shared_nails:true,application_kind:"decoration",photos:[{id:"photo-dec",title:"Exemplo ilustrativo",caption:"4 unhas decoradas",image:window.fixture.services.find(s=>s.photos?.length).photos[0].image}]});
  window.fixture.services[0].addons.push({id:"shared-test",name:"Decoração simples",price:3,duration:3,max_qty:10,billing_mode:"unit",shared_nails:true,application_kind:"decoration"},{id:"corner-test",name:"Reparo de canto",price:2,duration:1,max_qty:20,billing_mode:"unit",shared_nails:false,application_kind:"repair"},{id:"block-test",name:"Pó cromado",price:10,duration:5,max_qty:1,billing_mode:"block",shared_nails:false,application_kind:"decoration"});
  window.originalBookingRpc=window.PintartPortal.rpc;window.bookingRequests=0;window.failSavedHistory=false;
  window.PintartPortal.rpc=async(a,args)=>{
   if(a==="request"){window.bookingRequests++;window.bookingArgs=args;window.failSavedHistory=true;return {id:"request-synthetic",appointment_id:"saved-synthetic",confirmed:true,status:"Aprovado"};}
   if(a==="mine"&&window.failSavedHistory){window.failSavedHistory=false;throw Error("Histórico temporariamente indisponível");}
   return window.originalBookingRpc(a,args);
  };await window.openFixture();
 });
 await page.setViewportSize({width:390,height:844});
 await page.locator('.customer-menu-grid [data-customer-tab="booking"]').click();
 await page.locator("#booking-category").selectOption({label:"Alongamento"});
 await page.locator("#service").selectOption("s");
 const example=page.locator('[data-addon-example="dec-test"]');
 assert.ok((await example.innerText()).includes("Ver exemplos"));
 await example.click();
 const viewer=page.locator("#addon-photo-dialog");assert.ok(await viewer.isVisible());assert.equal(await viewer.locator("figcaption").innerText(),"4 unhas decoradas");
 await viewer.getByRole("button",{name:"Fechar exemplos"}).click();
 await viewer.waitFor({state:"detached"});
 assert.deepEqual(await page.locator("#qty-dec-test option").allTextContents(),["0","2","4","6","8","10"]);
 await page.locator("#qty-dec-test").selectOption({label:"4"}); // 4 nails = 2 billable pairs
 assert.equal(await page.locator("#qty-dec-test").inputValue(),"2");
 await page.locator("#qty-shared-test").selectOption("7");
 const conflict=page.locator("[data-addon-conflict]");
 const quantities=await page.evaluate(()=>({count:document.querySelector("[data-nail-count]")?.textContent,rows:[...document.querySelectorAll("[data-customer-addon]")].map(x=>({id:x.id,qty:x.value,disabled:x.disabled,mode:x.dataset.billingMode}))}));
 assert.equal(quantities.count,"11",JSON.stringify(quantities));
 await conflict.waitFor({state:"visible"});
 assert.match(await conflict.innerText(),/Você já escolheu serviço para as 10 unhas\. Qual quer substituir\?/);
 await page.getByRole("button",{name:"Retirar Decoração simples"}).click();
 await page.locator("#qty-shared-test").selectOption("6");
 await page.locator("#qty-corner-test").selectOption("20");
 await page.locator("#qty-block-test").check();
 assert.equal(await page.locator("[data-nail-count]").innerText(),"10");
 assert.ok(await page.locator("[data-addon-conflict]").isHidden());
 await page.locator("#date").fill("2027-01-08");
 const form=page.locator("#customer-request");await form.waitFor({state:"visible"});
 await form.locator('input[name="time"]').first().check();
 const check=form.locator('[name="booking_rules_ack"]');
 assert.ok(await check.isVisible());assert.ok(await check.evaluate(el=>el.required));
 assert.ok((await check.boundingBox()).width>=24);
 const ruleDetails=form.locator(".booking-rules-confirmation > details");
 assert.ok(await ruleDetails.locator(".booking-rules-copy").isHidden());
 await ruleDetails.locator(":scope > summary").click();
 assert.ok(await ruleDetails.locator(".booking-rules-copy").isVisible());
 await ruleDetails.locator(":scope > summary").click();
 assert.ok(await ruleDetails.locator(".booking-rules-copy").isHidden());
 await form.getByRole("button",{name:"Confirmar agendamento",exact:true}).click();
 assert.equal(await page.evaluate(()=>window.bookingRequests),0);
 await check.check();
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:width<600?844:900});
  const layout=await measure(page,"normal");
  assert.ok(!layout.overlap.length&&!layout.overflow.length&&layout.body<=layout.viewport+2,JSON.stringify(layout));
 }
 await form.getByRole("button",{name:"Confirmar agendamento",exact:true}).click();
 await page.getByText("Agendamento confirmado!",{exact:true}).first().waitFor({state:"visible"});
 await page.getByRole("button",{name:"Ver meus agendamentos e opções de pagamento"}).waitFor({state:"visible"});
 assert.equal(await page.evaluate(()=>window.bookingRequests),1);
 assert.deepEqual(await page.evaluate(()=>window.bookingArgs.addons.sort((a,b)=>a.id.localeCompare(b.id))),[{id:"block-test",qty:1,billingMode:"block"},{id:"corner-test",qty:20,billingMode:"unit"},{id:"dec-test",qty:2,billingMode:"pair"},{id:"shared-test",qty:6,billingMode:"unit"}]);
 await page.evaluate(async()=>{window.PintartPortal.rpc=window.originalBookingRpc;window.fixture.services[0].addons=window.fixture.services[0].addons.filter(x=>!["dec-test","shared-test","corner-test","block-test"].includes(x.id));await window.openFixture()});
 console.log("Finalização: exemplo vinculado, aceite visível/obrigatório, reserva única e falha de atualização do histórico sem falso erro.");
}

async function appointmentCenterInteractions(page){
 await page.evaluate(()=>{
  close();StudioCloud.save=async()=>{};const stamp=new Date().toISOString(),oldStamp=new Date(Date.now()-180*86400000).toISOString();
  const future=day(3,today),past=day(-1,today);
  state=hydrate({settings:{professional:"Raquel"},clients:[{id:"co",name:"Cliente Online"},{id:"cm",name:"Cliente Manual"},{id:"cc",name:"Cliente Cancelada"}],services:[{id:"cs",name:"Manutenção teste",price:120,duration:60}],appointments:[
   {id:"online",client:"co",service:"cs",date:future,time:"10:00",duration:60,price:120,status:"Confirmado"},
   {id:"manual",client:"cm",service:"cs",date:past,time:"09:00",duration:60,price:120,status:"Confirmado"},
   {id:"cancel",client:"cc",service:"cs",date:future,time:"12:00",duration:60,price:120,status:"Cancelado"}
  ]});cloudStatus="online";portalRows=[];portalWaitRows=[];portalEventRows=[{id:"ce1",kind:"appointment",client:"Cliente Online",message:"Novo agendamento"},{id:"ce2",kind:"portal_requests",client:"Cliente Online",message:"Solicitado"}];
  appointmentCenterRows=new Map([
   ["online",{id:"online",tracking:{origin:"online",created_at:stamp,presence_status:"pending"}}],
   ["manual",{id:"manual",tracking:{origin:"manual",created_at:stamp,presence_status:"pending"}}],
   ["cancel",{id:"cancel",tracking:{origin:"online",created_at:oldStamp,presence_status:"pending"},last_change:{kind:"status",new_status:"Cancelado",actor_origin:"online",when:stamp}}]
  ]);
  StudioCloud.appointmentCenter=async args=>args.action==="list"?[...appointmentCenterRows.values()]:{...appointmentCenterRows.get(args.appointment_id).tracking,presence_status:args.presence_status};
  StudioCloud.load=async()=>structuredClone(state);StudioCloud.portalEvents=async()=>portalEventRows;StudioCloud.portalAdminList=async()=>portalRows;StudioCloud.portalWaitlist=async()=>({waitlist:[]});
  window.centerBefore=JSON.stringify(state.appointments);notificationsDialog();
 });
 const center=page.locator("#notification-center"),cancel=center.locator('[data-center-appointment="cancel"]');
 assert.equal(await center.locator(".center-appointment").count(),3);
 assert.match(await cancel.innerText(),/Cancelado.*Cliente pelo portal/s);
 assert.equal(await center.getByText("Novo agendamento",{exact:true}).count(),0);
 for(const width of [320,390,1280]){
  await page.setViewportSize({width,height:width<600?667:900});
  const m=await measure(page,"modal");assert.ok(!m.overlap.length&&!m.overflow.length&&m.body<=m.viewport+2,JSON.stringify(m));
  await center.locator(".center-advanced summary").click();
  const expanded=await measure(page,"modal");assert.ok(!expanded.overlap.length&&!expanded.overflow.length&&expanded.body<=expanded.viewport+2,JSON.stringify(expanded));
  await center.locator(".center-advanced summary").click();
  console.log("Central de notificações: cartão único e layout",width);
 }
 await center.locator("#f_center_name").fill("manual");assert.equal(await center.locator(".center-appointment").count(),1);
 await center.locator("#f_center_name").fill("");
 assert.equal(await center.locator(".center-advanced").evaluate(d=>d.open),false);
 assert.equal(await center.locator(".center-record-details").first().evaluate(d=>d.open),false);
 await center.locator(".center-record-details summary").first().click();
 assert.equal(await center.locator(".center-record-details").first().evaluate(d=>d.open),true);
 await center.locator(".center-record-details summary").first().click();
 await center.locator(".center-advanced summary").click();
 assert.equal(await center.locator(".center-advanced").evaluate(d=>d.open),true);
 await center.locator("#f_center_basis").selectOption("created");assert.equal(await cancel.count(),0);
 await center.locator("#f_center_basis").selectOption("activity");assert.equal(await cancel.count(),1);
 await center.locator("#f_center_origin").selectOption("online");assert.equal(await center.locator(".center-appointment").count(),2);
 await center.locator("#f_center_origin").selectOption("");
 assert.equal(await center.locator("#centerFilterTag").innerText(),"");
 await center.locator(".center-advanced summary").click();
 assert.equal(await page.evaluate(()=>appointmentStatusLabel("No show")),"Não compareceu");
 assert.match(await page.evaluate(()=>status("No show")),/Não compareceu/);
 await center.locator('[data-act="centerStatus:online"]').click();
 await page.locator("#f_presence").selectOption("confirmed");
 await page.getByRole("button",{name:"Salvar situação",exact:true}).click();
 await center.locator('[data-act="centerStatus:online"]').getByText("Confirmado",{exact:true}).waitFor({state:"visible"});
 assert.equal(await page.evaluate(()=>JSON.stringify(state.appointments)),await page.evaluate(()=>window.centerBefore));
 await center.locator('[data-act="centerStatus:manual"]').click();
 await page.locator("#f_presence").selectOption("late");await page.locator("#f_minutes").fill("8");
 await page.getByRole("button",{name:"Salvar situação",exact:true}).click();
 await center.locator('[data-act="centerStatus:manual"]').getByText("Atrasou 8 min",{exact:true}).waitFor({state:"visible"});
 assert.equal(await page.evaluate(()=>state.appointments.find(a=>a.id==="manual").attendance.arrival),"09:08");
 console.log("Central: autoria, cancelamento recente, filtros, presença independente e atraso de 8 min");
 await page.waitForFunction(()=>!centerLoading);await page.evaluate(()=>close());
}

async function individualFormsInteractions(page){
 await page.goto("https://pintart.invalid/studio/admin-fixture");
 await page.addStyleTag({content:read("forms-ui.css")});
 await page.addScriptTag({content:read("forms-ui.js")});
 await page.evaluate(()=>{
   const question=(id,label,type,more={})=>({id,label,type,section:"Anamnese",required:false,photo:false,photo_required:false,photo_max:1,photo_label:"",options:[],reuse:false,client_visible:false,...more});
   const fields=[question("required","Pergunta obrigatória","yesno",{required:true}),...Array.from({length:5},(_,i)=>question("optional-"+i,"Observação opcional "+(i+1),"text")),question("conditional","Explique","text",{required:true,when:{field:"required",equals:"Sim"}}),question("photo","Polegar da mão esquerda","photo",{required:true,photo:true,photo_required:true,photo_label:"Polegar da mão esquerda"})];
   window.formFixture={id:"form-1",kind:"anamnesis",title:"Anamnese fictícia",status:"pending",created_at:"2026-12-27T12:00:00Z",fields,answers:{},photos:[]};window.formWrites=[];
   window.formApi=async(action,args={})=>{if(action==="list")return [structuredClone(window.formFixture)];if(action==="submit"){window.formWrites.push(args);window.formFixture.status="submitted";window.formFixture.answers=args.answers;return {ok:true};}throw Error("Ação inesperada")};
   window.openForms=()=>PintartForms.openCustomer(window.formApi);window.openForms();
 });
 await page.locator("#pintart-forms-dialog").waitFor({state:"visible"});
 await page.getByRole("button",{name:"Preencher",exact:true}).click();
 for(const width of [320,390,430,768,1280,1440]){
  await page.setViewportSize({width,height:750});
  const geo=await page.locator("#pintart-forms-dialog").evaluate(d=>{const body=d.querySelector(".pf-main"),head=d.querySelector("header"),footer=d.querySelector("footer"),r=d.getBoundingClientRect();return {width:innerWidth,left:r.left,right:r.right,top:r.top,bottom:r.bottom,height:innerHeight,body:body.clientWidth,scroll:body.scrollWidth,head:head.getBoundingClientRect().bottom,foot:footer.getBoundingClientRect().top}});
  assert.ok(geo.left>=-1&&geo.right<=width+1&&geo.top>=-1&&geo.bottom<=geo.height+1&&geo.scroll<=geo.body+2&&geo.head<=geo.foot,JSON.stringify(geo));
 }
 await page.setViewportSize({width:390,height:700});
 const pending=async(id)=>{
  const q=page.locator('[data-pf-field="'+id+'"]');
  await q.locator(".pf-question-error").waitFor({state:"visible"});
  const geo=await q.evaluate(el=>{
   const pane=el.closest(".pf-main"),q=el.getBoundingClientRect(),p=pane.getBoundingClientRect();
   return {top:q.top,paneTop:p.top,paneBottom:p.bottom,focused:document.activeElement===el,invalid:!!el.querySelector('[aria-invalid="true"]'),rootScroll:window.scrollX};
  });
  assert.ok(geo.top>=geo.paneTop-2&&geo.top<geo.paneBottom-15&&geo.focused&&geo.invalid&&geo.rootScroll===0,JSON.stringify(geo));
 };
 await page.locator(".pf-main").evaluate(el=>el.scrollTop=el.scrollHeight);
 await page.getByRole("button",{name:"Enviar ficha",exact:true}).click();
 await page.getByRole("alert").filter({hasText:"Responda:"}).waitFor({state:"visible"});
 await pending("required");
 assert.equal(await page.evaluate(()=>window.formWrites.length),0);
 await page.locator('[data-pf-field="required"] select').selectOption("Sim");
 await page.locator('[data-pf-field="conditional"]').waitFor({state:"visible"});
 await page.getByRole("button",{name:"Enviar ficha",exact:true}).click();
 await page.getByRole("alert").filter({hasText:"Explique"}).waitFor({state:"visible"});
 await pending("conditional");
 assert.equal(await page.locator('[data-pf-field="required"] select').inputValue(),"Sim");
 await page.locator('[data-pf-field="required"] select').selectOption("Não");
 await page.locator('[data-pf-field="conditional"]').waitFor({state:"hidden"});
 await page.getByRole("button",{name:"Enviar ficha",exact:true}).click();
 await page.getByRole("alert").filter({hasText:"foto obrigatória"}).waitFor({state:"visible"});
 await pending("photo");
 assert.equal(await page.locator('[data-pf-field="photo"] .pf-photo-label').count(),0,"Não repetir o título quando a foto tem o mesmo nome");
 assert.match(await page.locator("[data-pf-photo-status]").innerText(),/Nenhuma foto adicionada/);
 const png=Buffer.from(await page.evaluate(()=>{const c=document.createElement("canvas");c.width=c.height=8;const x=c.getContext("2d");x.fillStyle="#edccae";x.fillRect(0,0,8,8);return c.toDataURL("image/png").split(",")[1]}),"base64");
 await page.locator("[data-pf-photo]").setInputFiles({name:"teste.png",mimeType:"image/png",buffer:png});
 assert.match(await page.locator("[data-pf-photo-status]").innerText(),/1 foto selecionada/);
 assert.equal(await page.locator(".pf-invalid").count(),0);
 page.once("dialog",d=>d.accept());await page.getByRole("button",{name:"Enviar ficha",exact:true}).click();
 await page.waitForFunction(()=>window.formWrites.length===1);
 assert.deepEqual(await page.evaluate(()=>window.formWrites[0].answers),{required:"Não"});
 assert.equal(await page.evaluate(()=>window.formWrites[0].photos.photo.length),1);
 await page.getByRole("button",{name:"Consultar",exact:true}).click();
 assert.equal(await page.getByRole("button",{name:"Enviar ficha",exact:true}).count(),0);
 assert.match(await page.locator("#pintart-forms-dialog").innerText(),/Não/);
 await page.evaluate(()=>PintartForms.close());
 // Admin template editor: add a field, set required + photo, save, and validate compact geometry.
 await page.evaluate(()=>{
  window.savedTemplate=null;
  window.formCtx={clients:[],services:[{id:"svc",name:"Blindagem"}],stock:[{id:"prod",name:"Capa base",brand:"Marca teste",cat:"Capa base"}],
   api:async(action,args)=>{if(action==="categories")return [];if(action==="templates")return [{id:"template-1",revision:1,kind:"anamnesis",title:"Modelo teste",fields:window.formFixture.fields}];if(action==="template_save"){window.savedTemplate=args;return args;}throw Error("Ação inesperada")}};
  PintartForms.templates(window.formCtx);
 });
 await page.getByRole("button",{name:"Editar",exact:true}).click();
 await page.getByRole("button",{name:"Simular preenchimento",exact:true}).click();
 const preview=page.locator(".pf-preview-dialog");
 await preview.getByRole("button",{name:"Testar conclusão"}).click();
 await pending("required");
 await preview.getByRole("button",{name:"Fechar",exact:true}).click();
 await page.getByRole("button",{name:"Adicionar pergunta",exact:true}).click();
 const field=page.locator(".pf-editor-row").last();await field.locator('[name="label"]').fill("Foto da mão direita");
 await field.locator('[name="type"]').selectOption("photo");
 await field.locator('[name="required"]').check();
 await field.locator('[name="photo_required"]').check();
 await field.locator('[name="photo_label"]').fill("Mão direita");
 await page.getByRole("button",{name:"Salvar modelo",exact:true}).click();
 await page.waitForFunction(()=>window.savedTemplate!==null);
 assert.equal(await page.evaluate(()=>window.savedTemplate.fields.at(-1).photo_required),true);
 assert.equal(await page.evaluate(()=>window.savedTemplate.fields.at(-1).photo_label),"Mão direita");
 await page.evaluate(()=>PintartForms.close());
 // Reorder only anamnesis questions with real mouse and touch input, saving the draft once.
 await page.evaluate(()=>{
  const make=(id,label,type="text",more={})=>({id,label,type,section:"Anamnese",required:false,photo:false,photo_required:false,photo_max:1,photo_label:"",options:[],reuse:false,client_visible:false,...more});
  window.dragModel={id:"drag-model",revision:1,kind:"anamnesis",title:"Ordem de teste",fields:[make("condition","Condição","yesno"),make("dependent","Dependente","text",{when:{field:"condition",equals:"Sim"}}),make("alpha","Pergunta A"),make("beta","Pergunta B"),make("gamma","Pergunta C"),make("delta","Pergunta D")]};
  window.dragWrites=[];
  window.dragCtx={clients:[],stock:[],services:[],api:async(action,args)=>{if(action==="categories")return [];if(action==="templates")return [structuredClone(window.dragModel)];if(action==="template_save"){window.dragWrites.push(structuredClone(args));window.dragModel=structuredClone(args);return args;}throw Error("Ação inesperada")}};
  PintartForms.templates(window.dragCtx);
 });
 await page.setViewportSize({width:1280,height:950});
 await page.getByRole("button",{name:"Editar",exact:true}).click();
 const editor=page.locator("#pintart-forms-dialog"),row=id=>editor.locator('[data-field-id="'+id+'"]');
 const ordered=()=>editor.locator(".pf-editor-row").evaluateAll(els=>els.map(el=>el.dataset.fieldId));
 const original=["condition","dependent","alpha","beta","gamma","delta"];
 assert.deepEqual(await ordered(),original);
 assert.equal(await editor.locator("[data-pf-drag]").count(),6);
 assert.equal(await editor.locator("[data-move]").count(),0);
 assert.equal(await editor.locator("[data-remove]").count(),6);
 // Keyboard alternatives use the same grip; there are no extra buttons.
 await row("condition").locator(".pf-sort-caption").click();
 await row("beta").locator("[data-pf-drag]").focus();
 await row("beta").locator("[data-pf-drag]").press("ArrowUp");
 assert.deepEqual(await ordered(),["condition","dependent","beta","alpha","gamma","delta"]);
 await row("beta").locator("[data-pf-drag]").press("ArrowDown");
 assert.deepEqual(await ordered(),original);

 await row("alpha").locator(".pf-sort-caption").click();
 await row("alpha").locator('[name="label"]').fill("Pergunta A revisada");
 await row("alpha").locator('[name="type"]').selectOption("single");
 await row("alpha").locator('[name="options"]').fill("Primeira\nSegunda");
 await row("alpha").locator('[name="required"]').check();
 async function mouseDrag(id,to,after=true){
  const grip=row(id).locator("[data-pf-drag]");
  await grip.scrollIntoViewIfNeeded();
  const start=await grip.boundingBox();const x=start.x+start.width/2,y=start.y+start.height/2;
  await page.mouse.move(x,y);await page.mouse.down();await page.mouse.move(x,y+8);
  await editor.locator(".pf-sorting").waitFor();
  const target=await row(to).locator(".pf-sort-summary").boundingBox();await page.mouse.move(x,target.y+target.height*(after ? .85 : .15),{steps:12});await page.mouse.up();
 }
 await mouseDrag("alpha","delta");
 const desktopOrder=["condition","dependent","beta","gamma","delta","alpha"];
 assert.deepEqual(await ordered(),desktopOrder);
 assert.equal(await row("alpha").locator('[name="label"]').inputValue(),"Pergunta A revisada");
 assert.equal(await row("alpha").locator('[name="options"]').inputValue(),"Primeira\nSegunda");
 assert.equal(await row("alpha").locator('[name="required"]').isChecked(),true);
 assert.equal(await row("alpha").getAttribute("open"),"");
 assert.equal(await page.evaluate(()=>window.dragWrites.length),0);
 await row("alpha").locator(".pf-sort-caption").click();
 await mouseDrag("condition","dependent");
 await editor.getByRole("alert").filter({hasText:"Mantenha a pergunta de condição"}).waitFor();
 assert.deepEqual(await ordered(),desktopOrder);
 await page.getByRole("button",{name:"Salvar modelo",exact:true}).click();
 await page.waitForFunction(()=>window.dragWrites.length===1);
 assert.deepEqual(await page.evaluate(()=>window.dragWrites[0].fields.map(f=>f.id)),desktopOrder);
 assert.deepEqual(await page.evaluate(()=>window.dragWrites[0].fields[1].when),{field:"condition",equals:"Sim"});
 assert.deepEqual(await page.evaluate(()=>window.dragWrites[0].fields.at(-1).options),["Primeira","Segunda"]);
 await page.getByRole("button",{name:"Editar",exact:true}).click();
 assert.deepEqual(await ordered(),desktopOrder);
 // Touch dragging across several rows must not scroll or pan the page sideways.
 await page.setViewportSize({width:390,height:900});
 await row("condition").locator(".pf-sort-caption").click();
 const cdp=await page.context().newCDPSession(page);
 const grip=row("beta").locator("[data-pf-drag]");
 await grip.scrollIntoViewIfNeeded();
 const start=await grip.boundingBox(),x=start.x+start.width/2,y=start.y+start.height/2;
 assert.ok(start.width>=44&&start.height>=44);
 await cdp.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[{x,y}]});
 await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x,y:y+10}]});
 await editor.locator(".pf-sorting").waitFor();
 // The last target can extend below the scrolling pane on a mobile viewport.
 // Hold at the lower edge until autoscroll makes the final position reachable.
 const target=await row("alpha").locator(".pf-sort-summary").boundingBox();
 const touchPane=await editor.locator(".pf-main").boundingBox();
 const touchY=Math.min(target.y+target.height*.85,touchPane.y+touchPane.height-4);
 await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x,y:touchY}]});
 await page.waitForFunction(()=>[...document.querySelectorAll("#pintart-forms-dialog .pf-editor-row")].at(-1)?.dataset.fieldId==="beta",{},{timeout:6000});
 await cdp.send("Input.dispatchTouchEvent",{type:"touchEnd",touchPoints:[]});
 const touchOrder=["condition","dependent","gamma","delta","alpha","beta"];
 assert.deepEqual(await ordered(),touchOrder);
 const pane=await editor.locator(".pf-main").evaluate(el=>({w:el.clientWidth,scroll:el.scrollWidth}));
 assert.ok(pane.scroll<=pane.w+2,JSON.stringify(pane));
 assert.equal(await page.evaluate(()=>window.dragWrites.length),1);
 await page.getByRole("button",{name:"Salvar modelo",exact:true}).click();
 await page.waitForFunction(()=>window.dragWrites.length===2);
 assert.deepEqual(await page.evaluate(()=>window.dragWrites[1].fields.map(f=>f.id)),touchOrder);
 // A lengthy model scrolls while the grip is held near an edge; cancelling restores its draft.
 await page.evaluate(()=>{PintartForms.close();window.dragModel.fields=Array.from({length:24},(_,i)=>({...window.dragModel.fields.at(-1),id:"long-"+i,label:"Pergunta "+(i+1)}));PintartForms.templates(window.dragCtx)});
 await page.getByRole("button",{name:"Editar",exact:true}).click();
 await page.setViewportSize({width:390,height:680});
 await row("long-0").locator(".pf-sort-caption").click();
 const longGrip=row("long-0").locator("[data-pf-drag]");await longGrip.scrollIntoViewIfNeeded();
 const longBox=await longGrip.boundingBox(),longX=longBox.x+longBox.width/2,longY=longBox.y+longBox.height/2;
 const paneBox=await editor.locator(".pf-main").boundingBox();
 await cdp.send("Input.dispatchTouchEvent",{type:"touchStart",touchPoints:[{x:longX,y:longY}]});
 await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x:longX,y:longY+10}]});
 await editor.locator(".pf-sorting").waitFor();
 await cdp.send("Input.dispatchTouchEvent",{type:"touchMove",touchPoints:[{x:longX,y:paneBox.y+paneBox.height-8}]});
 await page.waitForFunction(()=>document.querySelector("#pintart-forms-dialog .pf-main").scrollTop>350&&[...document.querySelectorAll(".pf-editor-row")].findIndex(r=>r.dataset.fieldId==="long-0")>6,{},{timeout:6000});
 await cdp.send("Input.dispatchTouchEvent",{type:"touchCancel",touchPoints:[]});
 assert.deepEqual(await ordered(),Array.from({length:24},(_,i)=>"long-"+i));
 assert.equal(await page.evaluate(()=>window.dragWrites.length),2);
 await cdp.detach();await page.evaluate(()=>PintartForms.close());
 console.log("Anamnese: reordenação real por mouse e toque, preservação de rascunho e condições, salvamento da ordem.");
 // Dedicated forms workspace: record selection is tied to the client and only then loads answers.
 await page.evaluate(()=>{
   const root=document.createElement("section");root.id="forms-desk";root.className="forms-desk";document.getElementById("app").replaceChildren(root);
   const question=(id,label,type,more={})=>({id,label,type,section:"Preparação",required:false,photo:false,photo_required:false,photo_max:1,photo_label:"",options:[],reuse:false,client_visible:false,...more});
   const tech={id:"tech-model",kind:"technical",title:"Ficha técnica",revision:1,can_delete:true,fields:[question("base","Capa base","product",{category:"Capa base",allow_none:true})]};
   window.deskCalls=[];window.deskWrites=[];const categories=[{id:"cat-a",title:"Pesquisa A"},{id:"cat-b",title:"Pesquisa B"}];
   const entries=[{id:"form-a",client_id:"c-a",client_name:"Cliente A fictícia",kind:"anamnesis",title:"Anamnese",category_id:"cat-a",category_title:"Pesquisa A",status:"submitted",created_at:"2026-12-27T12:00:00Z",template_revision:1},{id:"form-b",client_id:"c-b",client_name:"Cliente B fictícia",kind:"anamnesis",title:"Anamnese",category_id:"cat-b",category_title:"Pesquisa B",status:"submitted",created_at:"2026-12-28T12:00:00Z",template_revision:1}];
   entries.push({...entries[0],id:"pending-a",status:"pending"},{...entries[1],id:"pending-b",status:"pending"},{...entries[1],id:"cancelled-b",client_name:"Cancelada fictícia",status:"cancelled"});
   window.previousDeskCloud=window.StudioCloud;window.StudioCloud={...window.StudioCloud,push:async action=>{if(action==="client_statuses")return [{client_id:"c-a",devices:1}];throw Error("Unexpected push action");}};
   const ctx={clients:[{id:"c-a",name:"Cliente A fictícia"},{id:"c-b",name:"Cliente B fictícia"}],appointments:[{id:"a",client:"c-a",service:"svc",date:"2026-12-27",time:"10:00",status:"Concluído"}],services:[{id:"svc",name:"Blindagem"}],stock:[{id:"prod",name:"Base teste",brand:"Marca teste",cat:"Capa base"}],api:async(action,args={})=>{
      window.deskCalls.push({action,args});if(action==="categories")return categories;if(action==="category_create"){const category={id:args.title==="Pesquisa de gostos"?"cat-new":"cat-inline",title:args.title};categories.push(category);return category;}if(action==="directory"){const found=entries.filter(r=>r.kind===args.kind&&(!args.search||r.client_name.includes(args.search))&&(!args.status||r.status===args.status)&&(!args.category_id||r.category_id===args.category_id));return{records:found,total:found.length,limit:30,offset:0}};
      if(action==="remind"){return {ok:true,sent_at:"2026-12-29T15:00:00Z"};}
      if(action==="directory_record"){const r=entries.find(x=>x.id===args.id&&x.client_id===args.client_id);if(!r)throw Error("Wrong client");return{...r,fields:[question("answer","Resposta individual","text")],answers:{answer:r.client_id==="c-a"?"Resposta A privada":"Resposta B privada"},photos:[]};}
      if(action==="templates")return window.modelDeleted?[]:[tech];if(action==="template_save"){window.deskWrites.push(args);return args}if(action==="template_delete"){window.modelDeleted=true;return {ok:true}}throw Error("Ação inesperada: "+action);
   }};
   PintartForms.resetDesk();PintartForms.mountDesk(root,ctx);
 });
 const desk=page.locator("#forms-desk");
 await desk.locator(".pf-directory-record").first().waitFor({state:"visible"});
 for(const width of [320,390,768,1280,1440]){
   await page.setViewportSize({width,height:800});
   const geo=await desk.evaluate(el=>({width:el.clientWidth,scroll:el.scrollWidth,doc:document.documentElement.scrollWidth,window:innerWidth}));
   assert.ok(geo.scroll<=geo.width+2&&geo.doc<=geo.window+2,JSON.stringify(geo));
 }
 assert.equal(await desk.locator(".pf-directory-record").count(),2);
 assert.equal(await desk.locator('[name="status"]').inputValue(),"pending");
 assert.equal(await desk.getByText("Cancelada fictícia",{exact:true}).count(),0);
 const active=desk.locator(".pf-directory-record").filter({hasText:"Cliente A fictícia"}),inactive=desk.locator(".pf-directory-record").filter({hasText:"Cliente B fictícia"});
 assert.equal(await active.getByRole("button",{name:"Notificar cliente",exact:true}).count(),1);
 assert.equal(await inactive.getByRole("button",{name:"Notificar cliente",exact:true}).count(),0);
 assert.equal(await inactive.getByRole("button",{name:"Copiar lembrete",exact:true}).count(),1);
 assert.match(await active.innerText(),/Notificações ativas/);
 assert.match(await inactive.innerText(),/Notificações não ativadas/);
 page.once("dialog",d=>d.accept());
 await active.getByRole("button",{name:"Notificar cliente",exact:true}).click();
 await active.getByRole("button",{name:"Lembrete solicitado",exact:true}).waitFor();
 assert.deepEqual(await page.evaluate(()=>window.deskCalls.filter(x=>x.action==="remind").map(x=>x.args)),[{id:"pending-a",client_id:"c-a"}]);
 await page.evaluate(()=>{window.StudioCloud.push=async()=>[];});
 page.once("dialog",d=>d.accept());
 await active.getByRole("button",{name:"Lembrete solicitado",exact:true}).click();
 await desk.getByText(/Nenhum lembrete foi disparado/).waitFor();
 assert.equal(await page.evaluate(()=>window.deskCalls.filter(x=>x.action==="remind").length),1);
 await page.evaluate(()=>{window.StudioCloud.push=async()=>[{client_id:"c-a",devices:1}];});
 await desk.getByRole("button",{name:"Anamneses respondidas",exact:true}).click();
 await page.waitForFunction(()=>document.querySelector("#forms-desk [name=status]")?.value==="submitted"&&document.querySelector('#forms-desk [data-directory-open="form-a"]'));
 assert.equal(await desk.getByRole("button",{name:"Notificar cliente",exact:true}).count(),0);
 await desk.locator('[name="category_id"]').selectOption("cat-b");
 await page.waitForFunction(()=>document.querySelectorAll("#forms-desk .pf-directory-record").length===1&&document.querySelector("#forms-desk .pf-directory-record")?.textContent.includes("Cliente B fictícia"));
 await desk.locator('[name="category_id"]').selectOption("");
 await page.waitForFunction(()=>document.querySelectorAll("#forms-desk .pf-directory-record").length===2);
 await desk.locator('[name="search"]').fill("Cliente B");
 await desk.getByRole("button",{name:"Buscar",exact:true}).click();
 await desk.getByText("Cliente B fictícia",{exact:true}).waitFor({state:"visible"});
 await page.waitForFunction(()=>document.querySelectorAll("#forms-desk .pf-directory-record").length===1);
 await desk.getByRole("button",{name:"Anamneses respondidas",exact:true}).click();
 await page.waitForFunction(()=>document.querySelector("#forms-desk [name=status]")?.value==="submitted"&&document.querySelectorAll("#forms-desk .pf-directory-record").length===2);
 assert.equal(await page.evaluate(()=>window.deskCalls.filter(x=>x.action==="directory").at(-1).args.status),"submitted");
 await desk.locator(".pf-directory-record").filter({hasText:"Cliente B fictícia"}).getByRole("button",{name:"Consultar respostas",exact:true}).click();
 const record=page.locator("#pintart-forms-dialog");await record.getByText("Resposta B privada",{exact:true}).waitFor({state:"visible"});
 assert.match(await record.locator("h2").innerText(),/Cliente B fictícia/);
 assert.equal(await record.getByText("Resposta A privada",{exact:true}).count(),0);
 assert.deepEqual(await page.evaluate(()=>window.deskCalls.find(x=>x.action==="directory_record").args),{id:"form-b",client_id:"c-b"});
 await page.evaluate(()=>PintartForms.close());
 await desk.getByRole("button",{name:"Modelos de fichas",exact:true}).click();
 await desk.getByRole("button",{name:"Duplicar",exact:true}).click();
 await page.locator("#pintart-forms-dialog [name='service_id']").selectOption("svc");
 const edit=page.locator("#pintart-forms-dialog .pf-editor-row").first();
 await edit.locator('[name="required"]').check();
 await edit.locator(".pf-product-pick summary").click();
 await edit.locator('[name="product_ids"][value="prod"]').check();
 await page.setViewportSize({width:390,height:844});
 const modelEditor=page.locator("#pintart-forms-dialog");await modelEditor.locator('[name="title"]').fill("Ficha técnica com rascunho");
 await modelEditor.getByRole("button",{name:"Criar nova categoria",exact:true}).click();
 await modelEditor.locator('[name="new_category_title"]').fill("Categoria no editor");
 await modelEditor.getByRole("button",{name:"Criar categoria",exact:true}).click();
 await page.waitForFunction(()=>document.querySelector("#pintart-forms-dialog [name=category_id]")?.value==="cat-inline");
 assert.equal(await modelEditor.locator('[name="title"]').inputValue(),"Ficha técnica com rascunho");
 assert.equal(await edit.locator('[name="required"]').isChecked(),true);
 assert.equal(await edit.locator('[name="product_ids"][value="prod"]').isChecked(),true);
 const modelGeo=await modelEditor.evaluate(el=>({width:el.clientWidth,scroll:el.scrollWidth,left:el.getBoundingClientRect().left,right:el.getBoundingClientRect().right,viewport:innerWidth}));
 assert.ok(modelGeo.scroll<=modelGeo.width+2&&modelGeo.left>=-1&&modelGeo.right<=modelGeo.viewport+1,JSON.stringify(modelGeo));
 await page.getByRole("button",{name:"Salvar modelo",exact:true}).click();
 await page.waitForFunction(()=>window.deskWrites.length===1);
 const saved=await page.evaluate(()=>window.deskWrites[0]);
 assert.equal(saved.id,undefined);assert.equal(saved.category_id,"cat-inline");assert.equal(saved.title,"Ficha técnica com rascunho");assert.equal(saved.service_id,"svc");assert.equal(saved.fields[0].required,true);assert.deepEqual(saved.fields[0].product_ids,["prod"]);
 await page.evaluate(()=>PintartForms.close());
 page.once("dialog",d=>d.accept());await desk.getByRole("button",{name:"Excluir",exact:true}).click();
 await page.waitForFunction(()=>window.modelDeleted===true);
 assert.equal(await page.evaluate(()=>window.deskCalls.find(x=>x.action==="template_delete").args.id),"tech-model");
 await desk.getByRole("button",{name:"Nova categoria",exact:true}).click();
 await page.locator("#pintart-forms-dialog [name='title']").fill("Pesquisa de gostos");
 await page.getByRole("button",{name:"Criar categoria",exact:true}).click();
 await page.waitForFunction(()=>document.querySelector("#forms-desk [name='model_category']")?.value==="cat-new");
 await page.evaluate(()=>{if(window.previousDeskCloud===undefined)delete window.StudioCloud;else window.StudioCloud=window.previousDeskCloud;delete window.previousDeskCloud;});
 console.log("Anamnese e fichas: layout 320–1440, notificações individuais com rechecagem, canceladas ocultas, respostas obrigatórias, condição, envio imutável, central individual, categorias e edição de modelo.");
}

async function main(){
 for(const file of ["index.html","cliente.html","bio.html"]){const html=read(file);assert.match(html,/name="viewport"[^>]*minimum-scale=1,maximum-scale=1,user-scalable=no/,file+" precisa usar a escala fixa");}
 const onlyServices=process.argv.includes('--services-only');const fixtures=adminFixtures().filter(f=>!onlyServices||f.name.startsWith('services'));
 if(process.argv.includes("--fixtures-only")){console.log("Admin fixtures:",fixtures.map(x=>x.name).join(", "));return}
 const {chromium}=require("playwright"),browser=await chromium.launch({headless:true,...(process.env.CHROMIUM_PATH?{executablePath:process.env.CHROMIUM_PATH}:{})});
 const issues=[],captures=path.resolve("responsive-results");fs.mkdirSync(captures,{recursive:true});let count=0;
 try {
  const page=await browser.newPage();await page.route("**/*",async route=>{const u=new URL(route.request().url());if(u.hostname!=="pintart.invalid")return route.abort();const name=u.pathname.split("/studio/")[1];if(name==="customer-fixture")return route.fulfill({contentType:"text/html",body:wrapper('<main id="customer-app"></main>',true)});if(name==="admin-fixture")return route.fulfill({contentType:"text/html",body:wrapper('<div id="app"></div><div id="modal" class="modal hidden"></div><div id="toast"></div>')});const file=path.resolve(dir,name||"");if(!file.startsWith(dir+path.sep)||!fs.existsSync(file)||!fs.statSync(file).isFile())return route.abort();return route.fulfill({path:file})});
  const report=async (id,width,kind)=>{await page.evaluate(()=>document.fonts.ready);const result=await measure(page,kind);const bad=result.rootShift>1||result.dialogOverflow>2||result.body>result.viewport+2||result.overlap.length||result.overflow.length||result.square.length;count++;if(bad){issues.push({screen:id,width,...result});console.log("ISSUE",JSON.stringify(issues.at(-1)));if(issues.length<=12)await page.screenshot({path:path.join(captures,id+"-"+width+".png"),fullPage:true})}if([320,390,768,1440,1920].includes(width)&&["admin-dashboard","admin-services","admin-modal-expediente","admin-automations","client-overview","client-services","client-booking","client-inspirations"].includes(id))await page.screenshot({path:path.join(captures,id+"-"+width+".png"),fullPage:true})};
  await mobileDialogGestures(browser,fixtures.find(f=>f.name==='modal-compra-parcelada'));
  await webkitDialogGeometry(fixtures.find(f=>f.name==='modal-compra-parcelada'));
  await individualFormsInteractions(page);
  await serviceInteractions(page);
  await agendaMonthInteractions(page);
  await agendaGlobalInteractions(page);
  await page.evaluate(()=>{page="dashboard";tab="";render()});
  for(const [key,destination,section] of [["income","finance",""],["result","finance","monthly"],["today","agenda",""],["stock","inventory","shopping"]]){
    const shortcut=page.locator('[data-act="dashboardKpi:'+key+'"]');
    assert.equal(await shortcut.count(),1);await shortcut.click();
    assert.equal(await page.evaluate(()=>page),destination);assert.equal(await page.evaluate(()=>tab),section);
    if(key==="today")assert.equal(await page.evaluate(()=>date),await page.evaluate(()=>today));
    await page.evaluate(()=>{page="dashboard";tab="";render()});
  }
  console.log("Visão geral: quatro indicadores clicáveis e destinos específicos.");
  await clientDirectoryPairInteractions(page);
  await profileInteractions(page);
  await appointmentCenterInteractions(page);
  await page.evaluate(()=>{close();StudioCloud.save=async()=>{};state=hydrate({settings:{professional:"Raquel",studio:"Pintart",portalTabOrder:["overview","notifications","services","booking","appointments"]},ledger:[]});page="portalShare";tab="tabs";render()});
  await page.locator('[data-act="portalTabMove:appointments:up"]').click();
  await page.waitForFunction(()=>state.settings.portalTabOrder[2]==="appointments");
  assert.equal(await page.locator("[data-portal-tab-order]").nth(2).getAttribute("data-portal-tab-order"),"appointments");
  assert.equal(await page.locator('[data-portal-tab-order="overview"]').count(),0);
  assert.deepEqual(await page.evaluate(()=>state.settings.portalTabOrder.slice(0,4)),["notifications","services","appointments","booking"]);
  console.log("Ordem dos cartões: preservação da configuração anterior, remoção da entrada Visão geral e persistência administrativa.");

  await page.evaluate(()=>{StudioCloud.save=async()=>{};window.confirm=()=>true;state=hydrate({settings:{professional:"Raquel",studio:"Pintart"},ledger:[]});page="finance";tab="installments";render();installmentForm()});
  await page.locator('#f_desc').fill('Compra fictícia');
  await page.locator('#f_cat').selectOption('__new__');
  await page.locator('#f_newCategory').fill('Categoria nova de teste');
  await page.locator('#f_card').selectOption('Itaú — Pintart');
  await page.locator('#f_amount').fill('120');
  await page.locator('#f_count').selectOption('3');
  await page.locator('[data-act="spendCardManage:purchase"]').click();
  await page.locator('[data-act="spendCardNew"]').click();
  await page.locator('#f_name').fill('Cartão de teste');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>registeredSpendCards().some(x=>x.name==='Cartão de teste'));
  const cardId=await page.evaluate(()=>registeredSpendCards().find(x=>x.name==='Cartão de teste').id);
  await page.locator('[data-act="spendCardEdit:'+cardId+'"]').click();
  await page.locator('#f_name').fill('Cartão renomeado');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>registeredSpendCards().some(x=>x.name==='Cartão renomeado'));
  await page.locator('[data-act="spendCardMove:'+cardId+':up"]').click();
  await page.waitForFunction(id=>registeredSpendCards()[1].id===id,cardId);
  await page.locator('[data-act="spendCardToggle:'+cardId+'"]').click();
  await page.waitForFunction(id=>registeredSpendCards().find(x=>x.id===id).active===false,cardId);
  await page.locator('[data-act="spendCardBack"]').click();
  assert.equal(await page.locator('#f_desc').inputValue(),'Compra fictícia');
  assert.equal(await page.locator('#f_cat').inputValue(),'__new__');
  assert.equal(await page.locator('#f_newCategory').inputValue(),'Categoria nova de teste');
  assert.equal(await page.locator('#f_card').inputValue(),'Itaú — Pintart');
  assert.equal(await page.locator('#f_amount').inputValue(),'120');
  assert.equal(await page.locator('#f_count').inputValue(),'3');
  assert.equal(await page.locator('#f_card option[value="Cartão renomeado"]').count(),0);
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.length===3);
  assert.equal(await page.evaluate(()=>state.ledger[0].cat),'Categoria nova de teste');
  assert.equal(await page.locator('details[data-installment-group]').count(),1);
  await page.locator('details[data-installment-group] > summary').click();
  assert.equal(await page.locator('details[data-installment-group] tbody tr').count(),3);
  await page.locator('[data-act="spendCardManage"]').click();
  await page.locator('[data-act="spendCardEdit:card-default-0"]').click();
  await page.locator('#f_name').fill('Itaú atualizado');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>registeredSpendCards()[0].name==='Itaú atualizado');
  assert.equal(await page.evaluate(()=>state.ledger[0].cardName),'Itaú — Pintart');
  await page.locator('[data-act="spendCardToggle:'+cardId+'"]').click();
  await page.waitForFunction(id=>registeredSpendCards().find(x=>x.id===id).active===true,cardId);
  await page.locator('#modal [data-act="close"]').first().click();
  await page.locator('[data-act="installmentNew"]').first().click();
  assert.equal(await page.locator('#f_card option[value="Itaú — Pintart"]').count(),0);
  assert.equal(await page.locator('#f_card option[value="Itaú atualizado"]').count(),1);
  assert.equal(await page.locator('#f_card option[value="Cartão renomeado"]').count(),1);
  await page.locator('#modal [data-act="close"]').first().click();
  console.log("Cartões: criar, editar, ordenar, inativar, reativar, preservar compra e histórico.");

  await page.locator('.admin-profile-trigger').click();
  await page.locator('[data-act="adminAvatar"]').click();
  await page.locator('#f_adminAvatarMode').selectOption('custom');
  await page.locator('#f_adminAvatarUrl').fill('https://example.invalid/brand.png');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.settings.adminAvatarMode==='custom');
  assert.equal(await page.locator('.admin-profile-trigger img').getAttribute('src'),'https://example.invalid/brand.png');
  console.log("Compra agrupada, categoria nova e imagem do perfil: fluxo sintético aprovado.");
  await page.evaluate(()=>{state.settings.fixedExpenses=[{id:"fixed-test",cat:"Internet",name:"Internet",amount:100,dueDay:1,startMonth:currentMonth,method:"Pix",reminderDays:3,active:true}];page="finance";tab="fixed";reportMonth=currentMonth;render()});
  await page.locator('[data-act^="fixedPost:fixed-test:"]').first().click();
  assert.equal(await page.locator('#f_status').inputValue(),'A pagar');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.fixedExpenseId==="fixed-test"&&x.status==="A pagar"));
  await page.locator('[data-act^="fixedSettle:fixed-test:"]').first().click();
  assert.equal(await page.locator('#f_status').inputValue(),'Pago');
  await page.locator('#f_method').selectOption('Misto');
  await page.locator('#f_pay0').fill('60');
  await page.locator('#f_pay2').fill('40');
  assert.match(await page.locator('#splitPaymentBalance').innerText(),/Total distribuído/);
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.fixedExpenseId==="fixed-test"&&x.status==="Pago"));
  const fixedRows=await page.evaluate(()=>state.ledger.filter(x=>x.fixedExpenseId==="fixed-test"));
  assert.equal(fixedRows.length,1);assert.deepEqual(fixedRows[0].payments,[{method:"Pix",amount:60},{method:"Dinheiro",amount:40}]);
  await page.locator('[data-act="ledger:'+fixedRows[0].id+'"]').first().click();
  await page.locator('#f_status').selectOption('A pagar');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.fixedExpenseId==="fixed-test"&&x.status==="A pagar"));
  assert.equal(await page.evaluate(()=>state.ledger.filter(x=>x.fixedExpenseId==="fixed-test").length),1);
  console.log("Despesa fixa: pendente, híbrido, pago e reversão sem duplicar a competência.");
  await page.locator('[data-act="fixedExpense:fixed-test"]').first().click();
  const nextDate=await page.evaluate(()=>{const d=new Date(today+"T12:00:00Z");d.setUTCMonth(d.getUTCMonth()+1,10);return d.toISOString().slice(0,10)});
  await page.locator('#f_firstDate').fill(nextDate);
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(day=>state.settings.fixedExpenses.find(x=>x.id==="fixed-test").startMonth===day.slice(0,7),nextDate);
  await page.locator('[data-act="fixedExpenseDelete:fixed-test"]').first().click();
  assert.match(await page.locator('#modal').innerText(),/pendência\(s\) lançada\(s\) serão removidas/);
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>!state.settings.fixedExpenses.some(x=>x.id==="fixed-test"));
  assert.equal(await page.evaluate(()=>state.ledger.filter(x=>x.fixedExpenseId==="fixed-test").length),0);
  console.log("Despesas fixas: primeiro vencimento futuro e exclusão de conta incorreta.");

  await page.evaluate(()=>{page="finance";tab="";render()});
  await page.locator('[data-act="newLedgerMenu"]').click();
  await page.locator('[data-act="newExpense"]').click();
  assert.equal(await page.locator('#modalForm [name="type"]').count(),0);
  await page.locator('#f_cat').selectOption('Marketing');
  await page.locator('#f_amount').fill('25');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.cat==="Marketing"&&x.type==="Saída"&&x.amount===25));
  await page.evaluate(()=>{state.suppliers.push({id:"supplier_test",name:"Fornecedor fictício",active:true});ledgerForm("","expense")});
  await page.locator('#f_supplierId').selectOption('supplier_test');
  await page.locator('#f_cat').selectOption('Marketing');
  await page.locator('#f_amount').fill('32');
  await page.locator('#f_method').selectOption('Dinheiro');
  assert.equal(await page.locator('#ledgerEvidence').getAttribute('required'),null);
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.supplierId==="supplier_test"&&x.amount===32&&x.method==="Dinheiro"));
  await page.evaluate(()=>{window.evidenceUploads=[];StudioCloud.uploadFinanceEvidence=async (lid,file,category)=>{window.evidenceUploads.push({lid,name:file.name,category})};ledgerForm("","expense")});
  await page.locator('#f_supplierId').selectOption('supplier_test');
  await page.locator('#f_amount').fill('41');
  await page.locator('#ledgerEvidence').setInputFiles({name:'teste.png',mimeType:'image/png',buffer:Buffer.from([137,80,78,71,13,10,26,10,0])});
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>window.evidenceUploads.length===1);
  assert.equal(await page.evaluate(()=>state.ledger.find(x=>x.id===window.evidenceUploads[0].lid)?.amount),41);
  await page.evaluate(()=>{state.clients.push({id:"gift-client",name:"Cliente fictícia aniversário"});ledgerForm("","gift")});
  assert.equal(await page.locator('#modalForm [name="desc"]').count(),0);
  await page.locator('#f_clientLink').selectOption('gift-client');
  await page.locator('#f_cat').selectOption('Presentes de aniversário');
  await page.locator('#f_amount').fill('18');
  await page.locator('#modalForm button[type="submit"]').click();
  await page.waitForFunction(()=>state.ledger.some(x=>x.expenseClientId==="gift-client"&&x.cat==="Presentes de aniversário"&&x.amount===18&&x.costCenter==="Relacionamento com clientes"));
  console.log("Fornecedor cadastrado, dinheiro sem comprovante e anexo privado simulado vinculados ao lançamento.");
  console.log("Novo lançamento: categoria, direção predefinida e sem campos redundantes.");


  await page.goto("https://pintart.invalid/studio/admin-fixture");
  await page.addScriptTag({content:read("fiscal.js")+"\nwindow.FiscalFixture=StudioFiscal;"});
  const xmlCases=await page.evaluate(()=>{
    const F=window.FiscalFixture,key="1".repeat(50),xml='<NFSe xmlns="http://www.sped.fazenda.gov.br/nfse"><infNFSe Id="NFS'+key+'"><nNFSe>42</nNFSe><emit><CNPJ>00000000000000</CNPJ><xNome>Empresa fictícia</xNome></emit><DPS><infDPS><tpAmb>1</tpAmb><dCompet>2026-12-25</dCompet><toma><CPF>00000000000</CPF><xNome>Cliente fictícia</xNome></toma><valores><vServPrest><vServ>150.00</vServ></vServPrest></valores></infDPS></DPS></infNFSe></NFSe>';
    const ok=F.parseInvoiceXml(xml);
    const invalid=[xml.replace("<tpAmb>1","<tpAmb>2"),xml.replace("2026-12-25","2026-02-30"),xml.replace("150.00","150.001"),xml.replace("<nNFSe>42</nNFSe>","<nNFSe>42</nNFSe><nNFSe>43</nNFSe>"),xml.replace("http://www.sped.fazenda.gov.br/nfse","https://example.invalid"),"<DPS/>","<!DOCTYPE NFSe []>"+xml,xml.slice(0,-6),xml.replace("NFS"+key,"NFS123"),xml.replace("<CNPJ>00000000000000</CNPJ>","<CPF>00000000000</CPF>")];
    return {ok,rejected:invalid.map(x=>{try{F.parseInvoiceXml(x);return false}catch{return true}})};
  });
  assert.equal(xmlCases.ok.number,"42");assert.equal(xmlCases.ok.gross,150);assert.equal(xmlCases.ok.key,"1".repeat(50));assert.ok(xmlCases.rejected.every(Boolean));console.log("NFS-e XML: 1 fixture válida, "+xmlCases.rejected.length+" rejeições previstas.");
  for(const width of widths){
   await page.setViewportSize({width,height:width===740?390:width<600?667:900});
   for(const f of fixtures){
    if(f.menu&&width>900)continue;
    await page.evaluate(f=>{document.querySelector("#app").innerHTML=f.html;const m=document.querySelector("#modal");m.innerHTML=f.modal||"";m.className="modal"+(f.modal?"":" hidden");window.scrollTo(0,0)},f);
    await report("admin-"+f.name,width,f.modal?"modal":f.menu?"menu":"normal");
    if(f.name==="finance-projection"){
     const layout=await page.evaluate(()=>{const a=document.querySelector('#projectionStart'),b=document.querySelector('#projectionHorizon'),parent=a.closest('.finance-period-fields'),rect=x=>{const r=x.getBoundingClientRect();return {left:r.left,right:r.right,top:r.top,bottom:r.bottom,width:r.width,height:r.height}};return {a:rect(a),b:rect(b),parent:rect(parent)}});
     assert.ok(layout.a.left>=layout.parent.left-1&&layout.a.right<=layout.parent.right+1&&layout.b.left>=layout.parent.left-1&&layout.b.right<=layout.parent.right+1,JSON.stringify(layout));
     assert.ok(Math.abs(layout.a.height-layout.b.height)<=1,JSON.stringify(layout));
     if(width<=760){assert.ok(layout.b.top-layout.a.bottom>=12,JSON.stringify(layout));assert.ok(Math.abs(layout.a.width-layout.b.width)<=1,JSON.stringify(layout));}
     else{assert.ok(layout.b.left-layout.a.right>=12,JSON.stringify(layout));assert.ok(Math.abs(layout.a.top-layout.b.top)<=1,JSON.stringify(layout));}
    }
   }
   console.log("ADMIN concluído",width);
  }
  if(!onlyServices){await customerSetup(page);
  await studioRulesInteractions(page);
  await appointmentsInteractions(page);
  await customerMenuInteractions(page);
  await simpleCustomerPushInteractions(page);
  await page.evaluate(async()=>{window.fixture.open=false;window.fixture.studio_open=true;window.fixture.self_booking_allowed=false;await window.openFixture()});
  await page.locator(".customer-menu-grid [data-customer-tab='booking']").click();
  assert.ok(await page.locator("#customer-booking").isHidden());
  assert.match(await page.locator("#booking-access-note").innerText(),/Fale com a Raquel/);
  await page.locator(".customer-menu-back button").click();
  await page.locator(".customer-menu-grid [data-customer-tab='appointments']").click();
  await page.locator("#customer-history .appointment-month-group").first().waitFor({state:"visible"});
  assert.equal(await page.locator("#customer-history [data-reschedule]").count(),0);
  assert.ok(await page.locator("#customer-history [data-ask-cancel]").count()>0);
  await page.evaluate(()=>{window.fixture.open=true;window.fixture.self_booking_allowed=true;document.dispatchEvent(new Event("visibilitychange"))});
  await page.locator(".customer-menu-back button").click();
  await page.locator(".customer-menu-grid [data-customer-tab='booking']").click();
  await page.locator("#customer-booking").waitFor({state:"visible"});
  console.log("Cliente restrita: sem reserva/reagendamento próprio; cancelamento mantido e reativação ao liberar acesso.");
  await customerSetup(page); // isolate the booking fixture from prior simulated session/selection state
  await bookingFinishInteractions(page);
  for(const width of widths){
   await page.setViewportSize({width,height:width===740?390:width<600?667:900});
   for(const key of ["overview","notifications","services","booking","appointments","finance","inspirations","academy","products","profile","rules","about"]){
    const menu=page.locator(".customer-main-menu"),back=page.locator(".customer-menu-back");
    if(await back.isVisible())await back.locator("button").click();
    assert.ok(await menu.isVisible()&&await back.isHidden());
    if(key!=="overview"){
     if(key==="booking")await page.evaluate(()=>window.scrollTo(0,0));
     await menu.locator('[data-customer-tab="'+key+'"]').click();
     if(key==="notifications"){await page.locator("#customer-notifications[open] #customer-notice-list .customer-notice-total").waitFor({state:"visible"});assert.ok(await menu.isVisible()&&await back.isHidden(),"O sininho abre sem trocar a tela");}else assert.ok(await menu.isHidden()&&await back.isVisible(),"Cada função abre separadamente com retorno");
    }
    if(key==="booking"){
      const paths=page.locator(".booking-paths");
      await paths.waitFor({state:"visible"});
      const layout=await paths.evaluate(el=>{const rect=el.getBoundingClientRect(),last=el.lastElementChild.getBoundingClientRect(),back=document.querySelector(".customer-menu-back").getBoundingClientRect();return {top:rect.top,bottom:last.bottom,backTop:back.top,backBottom:back.bottom,viewport:innerHeight,scrollY:window.scrollY}});
      assert.ok(layout.backTop>=-2&&layout.backTop<layout.viewport,"Retorno deve permanecer visível");assert.ok(layout.top>=layout.backBottom-1&&layout.top<=layout.backBottom+32,"Atalhos próximos do retorno");
      console.log("Agenda: navegação sem retorno forçado ao cabeçalho",width,JSON.stringify(layout));
      await page.screenshot({path:path.join(captures,"agenda-rolagem-"+width+".png"),fullPage:false});
      // Abertura programática (serviços/inspirações) não deve roubar o foco ou a posição.
      await page.evaluate(()=>{window.scrollTo(0,0);document.querySelector('[data-customer-tab="booking"]').click()});
      assert.equal(await page.evaluate(()=>window.scrollY),0);
    }
    await page.evaluate(()=>window.scrollTo(0,0));
    if(key==="appointments"){await page.locator("#customer-history .appointment-month-group").first().waitFor({state:"visible"});}
    if(key==="finance"){await page.locator("#customer-finance .finance-customer-row").first().waitFor({state:"visible"});}
    if(key==="inspirations"){await page.locator('[data-album-tab="alongamento"]').click();await page.locator('[data-album-tab="alongamento"][aria-pressed="true"]').waitFor({state:"visible"});await page.locator(".inspiration-grid [data-book-inspiration]").first().waitFor({state:"visible"});}
    if(key==="services"){await page.locator("#customer-services summary").evaluateAll(nodes=>nodes.forEach(n=>n.parentElement.open=true))}
    if(key==="booking"){await page.locator("#booking-category").selectOption({label:"Alongamento"});await page.locator("#service").selectOption("s");await page.locator("#qty-r").selectOption("2");await page.locator("#date").fill("2027-01-08");await page.locator("#customer-request").waitFor({state:"visible"});assert.match(await page.locator("#customer-slots").innerText(),/180,00/);}
    await report("client-"+key,width,"normal");
    if(key==="notifications")await page.locator("[data-close-notices]").click();
    if(key==="booking"){
      await page.evaluate(()=>{window.noSlots=true});
      await page.locator("#customer-booking button[type=submit]").click();
      await page.locator("#wait-alternative").waitFor({state:"visible"});
      if(await page.locator("#wait-date-list input").count()===0)await page.locator("#wait-add-date").click();
      await page.locator("#wait-period").selectOption("exact");
      if(await page.locator("#wait-time-list input").count()===1)await page.locator("#wait-add-time").click();
      await report("client-waitlist",width,"normal");
      await page.evaluate(()=>{window.noSlots=false});
      await page.locator("#customer-booking button[type=submit]").click();
      await page.locator("#customer-request").waitFor({state:"visible"});
    }
   }
   console.log("CLIENTE concluído",width);
  }
  await page.evaluate(()=>window.loginFixture());
  for(const width of widths){await page.setViewportSize({width,height:width===740?390:844});await report("client-login",width,"normal")}}
 }finally{await browser.close();fs.writeFileSync(path.join(captures,"results.json"),JSON.stringify({checks:count,issues},null,2))}
 console.log(JSON.stringify({checks:count,issues:issues.length}));assert.equal(issues.length,0,"Falhas de layout; consulte os resultados do teste.");
}
if(require.main===module)main().catch(e=>{console.error(e);process.exitCode=1});
module.exports={customerSetup};


