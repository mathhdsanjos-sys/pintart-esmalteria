const {chromium}=require("playwright"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const local=path.join(__dirname,"../client/public/studio"),fallback=process.env.PINTART_FIXTURE_ROOT||local;
const origin="https://pintart.invalid";
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true,args:["--no-sandbox"]});
 for(const width of [320,390,1280]){
  const page=await browser.newPage({viewport:{width,height:850}});
  let calls=[],errors=[];
  page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",async route=>{
   const u=new URL(route.request().url());
   if(u.hostname==="wjxsjhylpnxxvrtbzkij.supabase.co"){
    if(route.request().method()==="OPTIONS")return route.fulfill({status:204,headers:{"access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"POST, OPTIONS"}});
    const data=route.request().postDataJSON();calls.push(data);
    const json=u.pathname.endsWith("/pintart-password-access")?(data.action==="send"?{waiting:true}:{ok:false,status:"invalid_credentials"}):[];
    return route.fulfill({json,headers:{"access-control-allow-origin":"*","access-control-allow-headers":"*"}});
   }
   if(u.origin!==origin)return route.abort();
   const f=path.basename(u.pathname),p=fs.existsSync(path.join(local,f))?path.join(local,f):path.join(fallback,f);
   if(f==="config.js")return route.fulfill({contentType:"application/javascript",body:'window.PINTART_CONFIG={url:"https://wjxsjhylpnxxvrtbzkij.supabase.co",publishableKey:"qa"}'});
   if(!fs.existsSync(p))return route.fulfill({status:404,body:""});
   return route.fulfill({path:p});
  });
  await page.goto(origin+"/studio/cliente.html");
  await page.locator("#customer-login").waitFor();
  assert.equal(await page.locator('[autocomplete="username"]').count(),1);
  assert.equal(await page.locator('[autocomplete="current-password"]').count(),1);
  assert.equal(await page.locator("#birth-day,#customer-passkey-login").count(),0);
  assert.equal(await page.locator('button[type="submit"]').count(),1);
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await page.locator("#cpf-login").fill("52998224725");
  await page.locator("#customer-password").fill("Senha-teste-2026");
  await page.getByRole("button",{name:"Entrar",exact:true}).click();
  await page.getByText("CPF ou senha incorretos.",{exact:false}).waitFor();
  assert.equal(calls.at(-1).action,"login");
  assert.equal(calls.at(-1).birth,undefined);
  await page.locator("#first-password").click();
  await page.getByRole("button",{name:"Enviar código"}).click();
  await page.locator("#password-code").waitFor();
  assert.equal(calls.at(-1).action,"send");
  assert.equal(await page.locator('[autocomplete="new-password"]').count(),2);
  await page.locator("#password-code").fill("123456");
  await page.locator("#customer-password").fill("Senha-teste-2026");
  await page.locator("#confirm-password").fill("Outra-senha-2026");
  await page.getByRole("button",{name:"Salvar senha e entrar"}).click();
  await page.getByText("As senhas não coincidem.").waitFor();
  await page.locator("#confirm-password").fill("Senha-teste-2026");
  await page.getByRole("button",{name:"Salvar senha e entrar"}).click();
  await page.getByText("Código inválido ou expirado.",{exact:false}).waitFor();
  assert.equal(calls.at(-1).action,"confirm");
  await page.locator("#back-password").click();
  await page.locator("#forgot-password").click();
  await page.getByRole("heading",{name:"Recuperar senha"}).waitFor();
  assert.deepEqual(errors,[]);
  await page.close();
 }
 await browser.close();console.log("PASS: login and recovery interaction at 320, 390 and 1280 px");
})().catch(e=>{console.error(e);process.exit(1)});
