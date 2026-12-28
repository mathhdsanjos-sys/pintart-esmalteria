"use strict";
const {chromium}=require("playwright"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const dir=path.join(__dirname,"../client/public/studio");
const catalog={name:"Cliente Teste",today:"2026-12-28",open:true,studio_open:true,self_booking_allowed:true,open_months:["2026-12","2027-01"],wait_open:true,services:[{id:"s",name:"Manutenção de alongamento",category:"Alongamento",price:120,duration:60,addons:[{id:"r",name:"Reposição",price:10,duration:10,max_qty:10,application_kind:"repair"}]}],content:{studio:"Pintart",rules:"Regras do estúdio"}};
const src=fs.readFileSync(path.join(dir,"cliente.js"),"utf8");
const start=src.lastIndexOf(" if(inviteTokens)invitePage(inviteTokens);");assert.ok(start>0);
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true,args:["--no-sandbox"]});
 try{
 for(const width of [320,390,1440]){
  const page=await browser.newPage({viewport:{width,height:850}});
  const errors=[];page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",r=>r.fulfill({status:404,body:""}));
  await page.setContent('<main id="customer-app"></main>');
  for(const name of ["style.css","cliente.css","design-system.css"])await page.addStyleTag({path:path.join(dir,name)});
  for(const name of ["phone.js","rules.js"])await page.addScriptTag({path:path.join(dir,name)});
  await page.addScriptTag({content:`window.fixture=${JSON.stringify(catalog)};window.calls=[];window.taken=false;window.empty=false;window.specialCount=0;window.blockState="in_progress";window.race=false;window.PintartPortal={hasSession:()=>true,academy:async()=>[],forms:async()=>({pending:0}),relationship:async()=>({unread:0,rows:[]}),workspace:async(a,args)=>{calls.push([a,args]);if(a==="special_list")return [];if(a==="special_submit"){specialCount++;return {ok:true}};if(a==="agenda_day")return {date:args.date,released:true,now:"09:15",periods:[{start:"07:00",end:"12:00"},{start:"13:30",end:"18:00"}],blocks:[{start:"08:00",end:"09:30",procedure:"Manutenção",state:blockState},{start:"11:00",end:"12:00",procedure:"Alongamento",state:"scheduled"}]};return {appointments:[],requests:[],waitlist:[]}},rpc:async(a,args)=>{calls.push([a,args]);if(a==="catalog")return fixture;if(a==="mine")return {appointments:[],requests:[],waitlist:[]};if(a==="slots"){const slots=empty||args.date==="2026-12-30"?[]:taken?["13:30"]:((args.addons?.[0]?.qty||0)>0?["09:30","13:30"]:["09:30","10:00","13:30"]);return {slots,price:120+(args.addons?.[0]?.qty||0)*10,duration:60+(args.addons?.[0]?.qty||0)*10};}if(a==="request"){if(race){taken=true;throw Error("Horário indisponível. Atualize as vagas.")}window.saved=args;return {confirmed:true,appointment_id:"test"};}throw Error("Unexpected "+a)}};`});
  await page.addScriptTag({content:src.slice(0,start)+'window.openFixture=async()=>{catalog=window.fixture;await showPage()};window.applyFixtureBookingAccess=(allowed)=>applyCustomerBookingAccess({self_booking_allowed:allowed,booking_form_required:!allowed},document.querySelector(".customer-portal"));})();'});
  await page.evaluate(()=>openFixture());
  await page.locator('[data-customer-tab="booking"]').click();
  await page.locator(".agenda-time-row").first().waitFor();
  assert.equal(await page.locator("#customer-special").isVisible(),false);
  assert.equal(await page.locator("#special-fields").evaluate(x=>x.disabled),true);
  assert.match(await page.locator("#agenda-day-timeline").innerText(),/Manutenção/);
  assert.match(await page.locator("#agenda-day-timeline").innerText(),/Em atendimento/);
  assert.match(await page.locator("#agenda-day-timeline").innerText(),/08:00/);
  await page.evaluate(()=>blockState="overrun");
  await page.locator("#agenda-day-refresh").click();
  await page.getByText("Em atendimento · previsão ultrapassada").waitFor();
  await page.locator('[data-agenda-date="2026-12-29"]').click();
  await page.locator(".agenda-time-row").first().waitFor();
  assert.match(await page.locator("#agenda-selected-date").innerText(),/29/);
  await page.locator("#agenda-day-book").click();
  await page.locator("#booking-category").selectOption({label:"Alongamento"});
  await page.locator("#service").selectOption("s");
  await page.locator("#qty-r").selectOption("2");
  await page.locator('[data-week-day="2026-12-29"][data-week-time="09:30"]').waitFor();
  // The agenda is consultable by day and normal booking never validates the special form.
  assert.equal(await page.locator(".customer-week-day").count(),7);
  assert.equal(await page.locator('[data-week-day="2026-12-29"][data-week-time="10:00"]').count(),0);
  assert.equal(await page.locator('[data-week-special="2026-12-30"]').count(),1);
  await page.locator('[data-week-day="2026-12-29"][data-week-time="09:30"]').click();
  await page.locator('#customer-request input[value="09:30"]:checked').waitFor({state:"attached"});
  // The calendar is now the actual slot selector, placed after price/deposit and before the confirmation rules.
  await page.locator('#customer-request .agenda-state-free input[value="09:30"]').waitFor();
  assert.equal(await page.locator('#customer-request #customer-agenda-day').count(),1);
  assert.equal(await page.locator('#customer-request .agenda-time-row:not(.agenda-state-free) input[name=time]').count(),0);
  assert.equal(await page.locator('#customer-request input[value="10:00"]').count(),0);
  assert.match(await page.locator('#customer-request .agenda-state-free').filter({has:page.locator('input[value="09:30"]')}).innerText(),/até 10:50/);
  await page.locator('#customer-request [data-agenda-date="2026-12-30"]').click();
  await page.locator('#customer-slots .callout').filter({hasText:"não está disponível"}).waitFor();
  assert.equal(await page.locator('#date').inputValue(),"2026-12-30");
  assert.equal(await page.locator('#qty-r').inputValue(),"2");
  assert.equal(await page.locator('#customer-agenda-day').count(),1);
  await page.locator('[data-agenda-date="2026-12-29"]').click();
  await page.locator('#customer-request .agenda-state-free input[value="09:30"]').check();
  assert.equal(await page.locator('#date').inputValue(),"2026-12-29");
  await page.evaluate(()=>applyFixtureBookingAccess(false));
  assert.equal(await page.locator('#customer-booking').isVisible(),false);
  assert.equal(await page.locator('#customer-request').count(),0);
  assert.equal(await page.locator('#customer-agenda-day').isVisible(),true);
  assert.equal(await page.locator('#customer-agenda-day input[name=time]').count(),0);
  await page.evaluate(()=>applyFixtureBookingAccess(true));
  await page.locator('#customer-booking button[type=submit]').click();
  await page.locator('#customer-request .agenda-state-free input[value="09:30"]').check();


  assert.equal(await page.locator("#qty-r").inputValue(),"2");
  await page.locator('[name="booking_rules_ack"]').check();
  await page.evaluate(()=>race=true);
  await page.locator("#customer-request button[type=submit]").click();
  await page.locator("#customer-slots .callout").filter({hasText:"não está disponível"}).waitFor();
  assert.equal(await page.locator('#customer-request input[value="09:30"]').count(),0);
  assert.equal(await page.locator("#customer-special").isVisible(),false);
  await page.evaluate(()=>race=false);
  await page.locator('#customer-request input[value="13:30"]').check();
  await page.locator('[name="booking_rules_ack"]').check();
  await page.locator("#customer-request button[type=submit]").click();
  await page.getByText("Agendamento confirmado!",{exact:true}).first().waitFor();
  assert.equal(await page.evaluate(()=>specialCount),0);
  assert.equal(await page.evaluate(()=>saved.time),"13:30");
  assert.equal(await page.evaluate(()=>saved.addons[0].qty),2);
  // Special requests are explicit and preserve the service/add-on choices when returning.
  await page.locator('[data-booking-jump="customer-special"]').click();
  assert.equal(await page.locator("#special-fields").evaluate(x=>x.disabled),false);
  assert.equal(await page.locator("#customer-booking-panel").isVisible(),false);
  await page.locator('#special-booking input[name=date]').fill("2026-12-30");
  await page.locator('#special-booking input[name=time]').fill("11:30");
  await page.locator('#special-booking textarea[name=message]').fill("Pedido de teste");
  await page.locator('#special-booking button[type=submit]').click();
  await page.getByText("Pedido enviado. Aguarde a resposta de Raquel",{exact:false}).waitFor();
  assert.equal(await page.evaluate(()=>specialCount),1);
  await page.locator('#customer-special [data-booking-jump="customer-booking-panel"]').click();
  assert.equal(await page.locator("#special-fields").evaluate(x=>x.disabled),true);
  assert.equal(await page.locator("#qty-r").inputValue(),"2");
  await page.locator("#date").fill("2026-12-30");
  await page.locator("#customer-slots .callout").filter({hasText:"não está disponível"}).waitFor();
  assert.equal(await page.locator("#wait-alternative").isVisible(),true);
  assert.equal(await page.locator("#customer-special").isVisible(),false);
  await page.locator("[data-alternative-special]").click();
  assert.equal(await page.locator('#special-booking input[name=date]').inputValue(),"2026-12-30");
  await page.locator('#customer-special [data-booking-jump="customer-booking-panel"]').click();
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  assert.deepEqual(errors,[]);
  console.log("PASS",width,"px: agenda integrada à seleção, datas sincronizadas, status, reserva sem pedido especial, conflito, adicionais, alternativas e formulário independente");
  await page.close();
 }
 }finally{await browser.close()}
})().catch(e=>{console.error(e);process.exit(1)});
