const test=require("node:test");
const assert=require("node:assert/strict");
const fs=require("node:fs");
const path=require("node:path");
const {chromium}=require("playwright");
const dir=path.join(__dirname,"../client/public/studio");

test("home push reminder layout at five widths and installed/active states",async()=>{
 const browser=await chromium.launch({headless:true});
 try{
  const page=await browser.newPage();
  const js=fs.readFileSync(path.join(dir,"cliente.js"),"utf8");
  const helper=js.slice(js.indexOf(" function customerHeroActions(){"),js.indexOf(" // Keep the native password input"));
  const actions=Function("overviewIcon",helper+";return customerHeroActions()")(()=>'<svg viewBox="0 0 24 24"><path d="M4 17h16"/></svg>');
  for(const width of [360,390,768,1024,1440]){
   await page.setViewportSize({width,height:800});
   await page.setContent('<main id="customer-app"><div class="portal customer-portal"><section class="customer-hero"><div class="customer-hero-copy"><p class="portal-greeting">Olá, CLIENTE TESTE!</p><div class="customer-welcome-message"><h1>Seu momento de ser cuidada</h1><p>Escolha seu cuidado e acompanhe suas visitas ao estúdio.</p></div></div>'+actions+'</section></div></main>');
   for(const f of ["style.css","cliente.css","design-system.css"])await page.addStyleTag({path:path.join(dir,f)});
   const reminder=page.locator("[data-customer-push-reminder]"),install=page.locator("[data-pintart-install]");
   assert.equal(await reminder.isVisible(),false,"no flash before status check");
   await reminder.evaluate(el=>{el.hidden=false;el.disabled=false});
   assert.equal(await reminder.isVisible(),true);
   const a=await reminder.boundingBox(),b=await install.boundingBox(),hero=await page.locator(".customer-hero").boundingBox(),copy=await page.locator(".customer-welcome-message").boundingBox();
   assert.ok(a.y+a.height<=b.y+1,"reminder above install at "+width);
   assert.ok(a.x>=hero.x&&a.x+a.width<=hero.x+hero.width+1&&a.y+a.height<=hero.y+hero.height+1,"inside hero at "+width);
   assert.ok(!(a.x<copy.x+copy.width-1&&a.x+a.width>copy.x+1&&a.y<copy.y+copy.height-1&&a.y+a.height>copy.y+1),"no text overlap at "+width);
   await page.locator("html").evaluate(el=>el.classList.add("pintart-installed"));
   assert.equal(await reminder.isVisible(),true,"installed inactive client still sees reminder");
   assert.equal(await install.isVisible(),false);
   await reminder.evaluate(el=>el.hidden=true);
   assert.equal(await page.locator(".customer-hero-actions").isVisible(),false,"no empty gap when installed and active");
  }
 }finally{await browser.close()}
});
