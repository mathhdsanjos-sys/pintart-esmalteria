"use strict";
// Browser regression: test the real customer templates and production stylesheet order.
// The fixture intercepts every request; no customer records or Supabase are accessed.
const fs=require("node:fs"),path=require("node:path"),assert=require("node:assert/strict");
const {chromium,webkit}=require("playwright");
const {customerSetup}=require("./pintart-viewport-stability.cjs");
const dir=path.resolve(__dirname,"../client/public/studio");
const read=n=>fs.readFileSync(path.join(dir,n),"utf8");
const widths=[320,360,375,390,430,580,768,1024,1440];
const record={id:"test-form",kind:"anamnesis",title:"Anamnese de alongamento e cuidados",status:"pending",created_at:"2026-12-25",fields:[{id:"q1",section:"Geral",label:"Já realizou alongamento anteriormente?",type:"yesno",required:true}]};

async function audit(page){
 return page.evaluate(()=>{
  const root=document.querySelector("dialog[open]")||document.querySelector("#customer-app");
  const failures=[],view=document.documentElement.clientWidth;
  const visible=el=>(el.checkVisibility?.({checkOpacity:true,checkVisibilityCSS:true})??(getComputedStyle(el).visibility==="visible"))&&!el.closest("[hidden]")&&el.getBoundingClientRect().width>0&&el.getBoundingClientRect().height>0;
  for(const el of root.querySelectorAll("button,a.btn")){
   if(!visible(el))continue;
   const bounds=el.getBoundingClientRect(),label=(el.innerText||el.getAttribute("aria-label")||"").trim().replace(/\s+/g," ");
   if(bounds.left < -2||bounds.right>view+2||el.scrollWidth>el.clientWidth+2||el.scrollHeight>el.clientHeight+2)failures.push({label,reason:"control overflow",width:Math.round(bounds.width),scroll:el.scrollWidth,client:el.clientWidth});
   const walker=document.createTreeWalker(el,NodeFilter.SHOW_TEXT);
   const range=document.createRange();
   for(let node=walker.nextNode();node;node=walker.nextNode()){
    if(!visible(node.parentElement))continue;
    for(const match of node.textContent.matchAll(/[\p{L}\p{N}]+/gu)){
     range.setStart(node,match.index);range.setEnd(node,match.index+match[0].length);
     const rects=[...range.getClientRects()].filter(r=>r.width>0&&r.height>0);
     if(new Set(rects.map(r=>Math.round(r.top))).size>1)failures.push({label,word:match[0],reason:"word split"});
     if(rects.some(r=>r.left<bounds.left-1||r.right>bounds.right+1||r.top<bounds.top-1||r.bottom>bounds.bottom+1))failures.push({label,word:match[0],reason:"text outside button"});
    }
   }
  }
  if(document.documentElement.scrollWidth>view+2)failures.push({reason:"page overflow"});
  if(root.matches("dialog")&&root.scrollWidth>root.clientWidth+2)failures.push({reason:"dialog overflow"});
  return failures;
 });
}
async function main(){
 const engine=process.env.PINTART_BROWSER==="webkit"?webkit:chromium;
 const browser=await engine.launch({headless:true,...(engine===chromium&&process.env.CHROMIUM_PATH?{executablePath:process.env.CHROMIUM_PATH}:{})});
 let issues=[],checks=0;
 try{
  const page=await browser.newPage();
  const links=[...read("cliente.html").matchAll(/<link rel="stylesheet"[^>]+>/g)].map(m=>m[0]).join("");
  await page.route("**/*",async route=>{
   const u=new URL(route.request().url());if(u.hostname!=="pintart.invalid")return route.abort();
   const name=u.pathname.split("/studio/")[1];
   if(name==="customer-fixture")return route.fulfill({contentType:"text/html",body:'<!doctype html><html lang="pt-BR"><head><meta name="viewport" content="width=device-width,initial-scale=1">'+links+'</head><body><main id="customer-app"></main></body></html>'});
   const f=path.resolve(dir,name||"");if(!f.startsWith(dir+path.sep)||!fs.existsSync(f)||!fs.statSync(f).isFile())return route.abort();return route.fulfill({path:f});
  });
  await customerSetup(page);
  await page.addScriptTag({content:read("forms-ui.js")});
  await page.evaluate(record=>{
   window.PintartPortal.forms=async (action)=>action==="status"?{pending:1}:action==="record"?record:[record];
  },record);
  const check=async (width,screen)=>{
   await page.evaluate(()=>document.fonts.ready);
   const failures=await audit(page);checks++;
   if(failures.length){issues.push({width,screen,failures});console.log(JSON.stringify(issues.at(-1)))}
  };
  for(const width of widths){
   await page.setViewportSize({width,height:width<600?800:900});
   for(const key of ["overview","notifications","appointments","booking","finance","services","inspirations","academy","products","profile","forms","rules","about"]){
    const back=page.locator(".customer-menu-back button");
    if(await back.isVisible())await back.click();
    if(key!=="overview")await page.locator('.customer-menu-grid [data-customer-tab="'+key+'"]').click();
    if(key==="notifications")await page.locator("[data-notice-refresh]").waitFor({state:"visible"});
    if(key==="appointments")await page.locator("#customer-history .appointment-month-group").first().waitFor({state:"visible"});
    if(key==="finance")await page.locator("#customer-finance .finance-customer-row").first().waitFor({state:"visible"});
    if(key==="services")await page.locator("#customer-services summary").evaluateAll(nodes=>nodes.forEach(n=>n.parentElement.open=true));
    if(key==="inspirations"){await page.locator('[data-album-tab="alongamento"]').click();await page.locator(".inspiration-grid [data-book-inspiration]").first().waitFor({state:"visible"});}
    if(key==="forms")await page.locator("#pintart-forms-dialog").waitFor({state:"visible"});
    if(key==="booking"){await page.locator("#booking-category").selectOption({label:"Alongamento"});await page.locator("#service").selectOption("s");await page.locator("#qty-r").selectOption("2");await page.locator("#date").fill("2027-01-08");await page.locator("#customer-request").waitFor({state:"visible"});}
    await check(width,key);
    if(key==="notifications"){
     const button=page.locator("[data-notice-refresh]");
     await button.click();
     await button.waitFor({state:"visible"});
     await check(width,"notifications refreshed");
     await page.locator("[data-close-notices]").click();
    }
    if(key==="forms"){
     await page.locator("[data-record-id=test-form]").click();
     await page.locator("[data-pf-save]").waitFor({state:"visible"});
     await check(width,"form questionnaire");
     await page.locator("#pintart-forms-dialog .pf-close").click();
    }
   }
   console.log("Audited "+width+"px");
  }
  await page.evaluate(()=>window.loginFixture());
  for(const width of widths){await page.setViewportSize({width,height:800});await check(width,"login");}
 }finally{await browser.close()}
 console.log(JSON.stringify({checks,issues:issues.length}));
 assert.equal(issues.length,0,"Customer controls must fit and words must stay intact.");
}
main().catch(e=>{console.error(e);process.exitCode=1});
