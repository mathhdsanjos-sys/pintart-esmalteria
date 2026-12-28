const {chromium}=require("playwright"),assert=require("node:assert/strict"),fs=require("node:fs"),path=require("node:path");
const local=path.join(__dirname,"../client/public/studio"),fallback=process.env.PINTART_FIXTURE_ROOT||local;
const origin="https://pintart.invalid";
async function assertVisibility(page,id,label,value,autocomplete){
 const input=page.locator("#"+id),button=page.getByRole("button",{name:"Mostrar "+label,exact:true});
 assert.equal(await input.getAttribute("type"),"password");
 assert.equal(await input.getAttribute("minlength"),"8");
 assert.equal(await input.getAttribute("autocomplete"),autocomplete);
 await input.fill(value);
 assert.equal(await button.getAttribute("aria-pressed"),"false");
 const rect=await button.boundingBox(); assert.ok(rect.width>=44&&rect.height>=44);
 await button.click();assert.equal(await input.getAttribute("type"),"text");assert.equal(await input.inputValue(),value);
 assert.equal(await input.getAttribute("autocomplete"),autocomplete);
 const hide=page.getByRole("button",{name:"Ocultar "+label,exact:true});assert.equal(await hide.getAttribute("aria-pressed"),"true");
 await hide.click();assert.equal(await input.getAttribute("type"),"password");assert.equal(await input.inputValue(),value);
}
(async()=>{
 const browser=await chromium.launch({executablePath:process.env.CHROMIUM_PATH,headless:true,args:["--no-sandbox"]});
 for(const width of [320,390,1280]){
  const page=await browser.newPage({viewport:{width,height:850}});
  let calls=[],errors=[],holdLogin=null;
  page.on("pageerror",e=>errors.push(e.message));
  await page.route("**/*",async route=>{
   const u=new URL(route.request().url());
   if(u.hostname==="wjxsjhylpnxxvrtbzkij.supabase.co"){
    if(route.request().method()==="OPTIONS")return route.fulfill({status:204,headers:{"access-control-allow-origin":"*","access-control-allow-headers":"*","access-control-allow-methods":"POST, OPTIONS"}});
    const data=route.request().postDataJSON();calls.push(data);
    if(data.action==="login"&&holdLogin)await holdLogin;
    const json=u.pathname.endsWith("/pintart-password-access")?(data.action==="send"?{waiting:true,...(data.recovery?{recipient_hint:"te•••@e•••.com",cooldown:false}:{})}:data.action==="signup"?{ok:false,status:"already_registered"}:{ok:false,status:"invalid_credentials"}):[];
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
  assert.equal(await page.locator("#customer-login").getAttribute("method"),"post");
  assert.equal(await page.locator("#customer-login").getAttribute("autocomplete"),"on");
  assert.equal(await page.locator("#cpf-login").getAttribute("type"),"text");
  assert.equal(await page.locator("#cpf-login").getAttribute("inputmode"),null);
  assert.equal(await page.locator('[autocomplete="current-password"]').count(),1);
  assert.equal(await page.locator("#birth-day,#customer-passkey-login").count(),0);
  assert.equal(await page.locator('button[type="submit"]').count(),1);
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  await page.locator("#cpf-login").fill("52998224725");
  await assertVisibility(page,"customer-password","senha","Senha123","current-password");
  assert.equal(calls.length,0);
  await page.locator("#customer-password").fill("Senha12");
  assert.equal(await page.locator("#customer-password").evaluate(el=>el.validity.tooShort),true);
  await page.getByRole("button",{name:"Entrar",exact:true}).click();
  assert.equal(calls.length,0);
  await page.locator("#customer-password").fill("Senha123");
  await page.getByRole("button",{name:"Entrar",exact:true}).click();
  await page.getByText("CPF ou senha incorretos.",{exact:false}).waitFor();
  assert.equal(calls.at(-1).action,"login");assert.equal(calls.at(-1).password,"Senha123");
  assert.equal(calls.at(-1).birth,undefined);
  // Model password managers that set both values without dispatching input/change.
  await page.evaluate(()=>{document.querySelector("#cpf-login").value=" 529.982.247-25 ";document.querySelector("#customer-password").value="Senha123"});
  let release;holdLogin=new Promise(resolve=>release=resolve);
  const count=calls.length;
  await page.getByRole("button",{name:"Entrar",exact:true}).click();
  try{
   await page.waitForFunction(()=>document.querySelector("#customer-login [type=submit]").disabled);
   assert.equal(await page.locator("#cpf-login").isEnabled(),true);
   assert.equal(await page.locator("#customer-password").isEnabled(),true);
   assert.equal(await page.locator("#cpf-login").inputValue()," 529.982.247-25 ");
   await page.evaluate(()=>document.querySelector("#customer-login").requestSubmit());
  }finally{release();holdLogin=null;}
  await page.waitForFunction(()=>!document.querySelector("#customer-login [type=submit]").disabled);
  assert.equal(calls.length,count+1);
  assert.equal(calls.at(-1).cpf,"52998224725");
  assert.equal(calls.at(-1).password,"Senha123");
  assert.equal(await page.locator("#cpf-login").inputValue()," 529.982.247-25 ");
  assert.equal(await page.locator("#customer-password").inputValue(),"Senha123");
  assert.equal(await page.locator("#create-profile").count(),0);
  assert.equal(await page.getByRole("button",{name:"Primeiro acesso ou cadastro"}).count(),1);
  await page.locator("#first-password").click();
  assert.equal((await page.locator("#customer-first-access #cpf-login").inputValue()).replace(/[^0-9]/g,""),"52998224725");
  assert.equal(await page.locator("#customer-first-access button[type=submit]").count(),1);
  await page.locator('input[name="access_kind"][value="existing"]').check();
  await page.getByRole("button",{name:"Continuar",exact:true}).click();
  await page.getByRole("button",{name:"Enviar código"}).click();
  await page.locator("#password-code").waitFor();
  assert.equal(calls.at(-1).action,"send");
  assert.equal(await page.locator('[autocomplete="new-password"]').count(),2);
  assert.equal(await page.locator("#password-flow").getAttribute("method"),"post");
  assert.equal(await page.locator("#cpf-login").getAttribute("readonly"),null);
  assert.equal(await page.locator("#cpf-login").getAttribute("autocomplete"),"username");
  await page.locator("#password-code").fill("123456");
  await assertVisibility(page,"customer-password","senha","Senha123","new-password");
  await assertVisibility(page,"confirm-password","confirmação de senha","Outra456","new-password");
  await page.getByText("Use pelo menos 8 caracteres",{exact:false}).waitFor();
  await page.getByRole("button",{name:"Salvar senha e entrar"}).click();
  await page.getByText("As senhas não coincidem.").waitFor();
  await page.locator("#confirm-password").fill("Senha123");
  // A wrong autofill account cannot change the identity bound to the email code.
  const beforeSwitch=calls.length;
  await page.locator("#cpf-login").fill("11144477735");
  await page.getByRole("button",{name:"Salvar senha e entrar"}).click();
  await page.getByText("O CPF foi alterado.",{exact:false}).waitFor();
  assert.equal(calls.length,beforeSwitch);
  await page.locator("#cpf-login").fill("529.982.247-25");
  await page.getByRole("button",{name:"Salvar senha e entrar"}).click();
  await page.getByText("Código inválido ou expirado.",{exact:false}).waitFor();
  assert.equal(calls.at(-1).action,"confirm");assert.equal(calls.at(-1).password,"Senha123");
  await page.locator("#back-password").click();
  await page.locator("#forgot-password").click();
  await page.getByRole("heading",{name:"Recuperar senha"}).waitFor();
  await page.locator("#cpf-login").fill("52998224725");
  await page.locator("#recovery-email").fill("teste@example.com");
  await page.getByRole("button",{name:"Enviar código"}).click();
  await page.locator("#password-code").waitFor();
  await page.getByText("te•••@e•••.com",{exact:true}).waitFor();
  assert.equal(calls.at(-1).recovery,true);assert.equal(calls.at(-1).recovery_email,"teste@example.com");
  await assertVisibility(page,"customer-password","senha","Nova1234","new-password");
  await assertVisibility(page,"confirm-password","confirmação de senha","Nova1234","new-password");
  await page.locator("#back-password").click();
  await page.locator("#first-password").click();
  await page.locator("#customer-first-access #cpf-login").fill("52998224725");
  await page.locator('input[name="access_kind"][value="new"]').check();
  await page.getByRole("button",{name:"Continuar",exact:true}).click();
  await page.locator("#customer-registration").waitFor();
  assert.equal((await page.locator("#customer-registration #cpf-login").inputValue()).replace(/[^0-9]/g,""),"52998224725");
  await assertVisibility(page,"customer-password","senha","Teste123","new-password");
  await assertVisibility(page,"confirm-password","confirmação de senha","Teste123","new-password");
  assert.ok(await page.evaluate(()=>document.documentElement.scrollWidth<=innerWidth));
  // A client who selected the wrong branch must not create a second profile.
  await page.locator("#signup-name").fill("Cliente de Teste");
  await page.locator("#phone").fill("+5547999999999");
  await page.locator("#birth-day").selectOption("1");
  await page.locator("#birth-month").selectOption("1");
  await page.locator("#birth-year").selectOption("1990");
  await page.locator("#signup-email").fill("teste@example.com");
  await page.locator('[name="accept"]').check();
  await page.getByRole("button",{name:"Criar perfil",exact:true}).click();
  await page.getByText("Este CPF já possui cadastro.",{exact:false}).waitFor();
  assert.equal((await page.locator("#password-flow #cpf-login").inputValue()).replace(/[^0-9]/g,""),"52998224725");
  assert.equal(calls.at(-1).action,"signup");
  assert.equal(await page.locator("#customer-registration").count(),0);
  assert.deepEqual(errors,[]);
  await page.close();
 }
 await browser.close();console.log("PASS: unified first access, existing/new profile routing, duplicate protection, 8-character login, recovery and independent show/hide controls at 320, 390 and 1280 px");
})().catch(e=>{console.error(e);process.exit(1)});

