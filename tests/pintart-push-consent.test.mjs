import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import vm from "node:vm";

const script=await readFile(new URL("../client/public/studio/push-settings.js",import.meta.url),"utf8");
const portal=await readFile(new URL("../client/public/studio/cliente.js",import.meta.url),"utf8");
const logout=portal.match(/async function logoutCustomer\(\)\{[^\n]+\}/)?.[0];
const key="pintart.push.device.v1.client", token="a".repeat(64);
const categories=["agenda","reminders","waitlist","payments","announcements"];
const tick=()=>new Promise(resolve=>setImmediate(resolve));
function fixture({apple=false,standalone=false}={}){
 const storage=new Map(), calls=[], windowHandlers={}, documentHandlers={}, permissionHandlers={};
 let now=10000;
 let account="A", owner=null, subscription=null, signedIn=true;
 const notification={permission:"default",requestPermission:async()=>{calls.push("permission");notification.permission="granted";return "granted"}};
 function element(){return {dataset:{},textContent:"",children:[],disabled:false,append(x){this.children.push(x)},replaceChildren(){this.children=[]},querySelectorAll(){return this.children}}}
 const reg={scope:"https://pintart.invalid/studio/cliente",active:true,pushManager:{
  getSubscription:async()=>subscription,
  subscribe:async()=>{calls.push("subscribe-browser");subscription={toJSON:()=>({endpoint:"https://fcm.googleapis.com/fcm/send/test"}),unsubscribe:async()=>{calls.push("unsubscribe");subscription=null;return true}};return subscription}
 }};
 const api={hasSession:()=>signedIn,push:async(action,args)=>{
  calls.push(action);
  if(action==="status")return {available:true,public_key:"AQ",registered:owner===account&&args.device_token===storage.get(key)&&!!owner,categories};
  if(action==="subscribe"){owner=account;return {ok:true}}
 },logout:async()=>{calls.push("logout");signedIn=false}};
 const window={isSecureContext:true,PushManager:{},Notification:notification,PintartPortal:api,addEventListener:(n,f)=>windowHandlers[n]=f};
 const context=vm.createContext({window,document:{getElementById:()=>true,createElement:()=>element(),visibilityState:"visible",addEventListener:(n,f)=>documentHandlers[n]=f},location:{pathname:"/studio/cliente",search:"",href:"https://pintart.invalid/studio/cliente",origin:"https://pintart.invalid"},navigator:{userAgent:apple?"iPhone":"Android",standalone,permissions:{query:async()=>({addEventListener:(n,f)=>permissionHandlers[n]=f})},serviceWorker:{getRegistrations:async()=>[reg],register:async()=>reg,addEventListener(){}}},Notification:notification,localStorage:{getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},crypto:{getRandomValues:a=>a.fill(170)},URL,URLSearchParams,Uint8Array,atob,matchMedia:()=>({matches:standalone}),Date:class extends Date{static now(){return now}},fetch:async()=>{calls.push("revoke");owner=null;return {ok:true,json:async()=>true}},AbortSignal,api,formsPendingCount:0,relationshipUnreadCount:0});
 vm.runInContext(script,context);
 assert.ok(logout);vm.runInContext(logout,context);
 function mount(){
  const els={" .pintart-push-question":element()," .pintart-push-status":element()," .pintart-push-actions":element()};
  const handlers={},reminder={hidden:true,disabled:true},preferences={open:false};
  const bell={click(){target.dataset.pushView="quick";handlers["pintart-push-view"]();preferences.open=false}};
  const portal={querySelector:s=>({"[data-customer-push-reminder]":reminder,"[data-customer-notification-bell]":bell,"#customer-notifications .customer-notice-preferences":preferences})[s]};
  const target={dataset:{pushView:"home"},isConnected:true,closest:()=>portal,querySelector:s=>els[" "+s],addEventListener:(n,f)=>handlers[n]=f};
  window.PintartPush.mount(target);
  return {target,reminder,preferences,actions:els[" .pintart-push-actions"],openBell(){target.dataset.pushView="notifications";handlers["pintart-push-view"]()}};
 }
 return {mount,calls,storage,notification,logout:()=>vm.runInContext("logoutCustomer()",context),login:(a="A")=>{account=a;signedIn=true},dropSubscription:()=>{subscription=null},returnFromSettings:()=>{now+=2000;windowHandlers.focus();documentHandlers.visibilitychange()},permissionChange:value=>{notification.permission=value;permissionHandlers.change?.()},crossTab:()=>windowHandlers.storage({key})};
}
const button=(view,name)=>{const btn=view.actions.children.find(b=>b.textContent===name);assert.ok(btn,name);return btn};
test("First acceptance survives explicit logout and new login; only bell deactivates",async()=>{
 const f=fixture(),first=f.mount();await tick();assert.equal(first.target.dataset.pushState,"offer");
 await button(first,"Sim").onclick();await tick();assert.equal(first.target.dataset.pushState,"active");assert.equal(f.storage.get(key),token);
 await f.logout();assert.ok(!f.calls.includes("revoke"));assert.ok(!f.calls.includes("unsubscribe"));assert.equal(f.storage.get(key),token);
 f.login();const second=f.mount();await tick();assert.equal(second.target.dataset.pushState,"active");
 assert.equal(f.calls.filter(x=>x==="permission").length,1);
 second.openBell();await tick();await button(second,"Desativar").onclick();await tick();
 assert.equal(second.target.dataset.pushState,"declined");assert.equal(f.storage.has(key),false);assert.ok(f.calls.includes("revoke"));
 await f.logout();f.login();const third=f.mount();await tick();assert.equal(third.target.dataset.pushState,"declined");
 third.openBell();await tick();await button(third,"Sim").onclick();await tick();assert.equal(third.target.dataset.pushState,"active");
});
test("Different account never inherits former account's push consent",async()=>{
 const f=fixture(),first=f.mount();await tick();await button(first,"Sim").onclick();
 await f.logout();f.login("B");const second=f.mount();await tick();assert.equal(second.target.dataset.pushState,"offer");assert.ok(f.calls.includes("revoke"));assert.equal(f.storage.has(key),false);
});
test("A missing browser subscription for a confirmed account is repaired from the bell, not prompted from home",async()=>{
 const f=fixture(),first=f.mount();await tick();await button(first,"Sim").onclick();
 f.dropSubscription();await f.logout();f.login();const second=f.mount();await tick();assert.equal(second.target.dataset.pushState,"unavailable");
 second.openBell();await tick();await button(second,"Restabelecer").onclick();await tick();assert.equal(second.target.dataset.pushState,"active");assert.equal(f.calls.filter(x=>x==="permission").length,1);
});

test("Home notification reminder appears only when inactive and activates with one click",async()=>{
 const f=fixture(),v=f.mount();
 assert.equal(v.reminder.hidden,true,"avoid flash before status check");
 await tick();assert.equal(v.reminder.hidden,false);assert.equal(v.reminder.disabled,false);
 v.reminder.onclick();await tick();
 assert.equal(v.preferences.open,true,"show feedback in notification center");
 assert.equal(v.target.dataset.pushState,"active");assert.equal(v.reminder.hidden,true);
 assert.equal(f.calls.filter(x=>x==="permission").length,1);
 v.openBell();await tick();await button(v,"Desativar").onclick();await tick();
 assert.equal(v.reminder.hidden,false);
 v.reminder.onclick();await tick();assert.equal(v.reminder.hidden,true);
});
test("Reminder returns immediately when device permission changes, and rechecks on app focus",async()=>{
 const f=fixture(),v=f.mount();await tick();v.reminder.onclick();await tick();
 assert.equal(v.reminder.hidden,true);
 f.permissionChange("denied");await tick();assert.equal(v.target.dataset.pushState,"unavailable");assert.equal(v.reminder.hidden,false);
 v.reminder.onclick();await tick();assert.equal(v.preferences.open,true);
 assert.equal(f.calls.filter(x=>x==="permission").length,1,"blocked browsers show instructions instead of requesting again");
 f.permissionChange("default");await tick();v.reminder.onclick();await tick();assert.equal(v.reminder.hidden,true);
 f.dropSubscription();const before=f.calls.filter(x=>x==="status").length;f.returnFromSettings();await tick();
 assert.equal(v.reminder.hidden,false);assert.equal(f.calls.filter(x=>x==="status").length,before+1,"focus and visibility events share one check");
 v.reminder.onclick();await tick();assert.equal(v.reminder.hidden,true);
});
test("iPhone browser without home-screen installation displays instructions, not a permission request",async()=>{
 const f=fixture({apple:true}),v=f.mount();await tick();
 assert.equal(v.reminder.hidden,false);assert.equal(v.target.dataset.pushState,"unavailable");
 v.reminder.onclick();await tick();assert.equal(v.preferences.open,true);assert.equal(f.calls.includes("permission"),false);
});
test("Installed iPhone still gets the reminder independently of the install action",async()=>{
 const f=fixture({apple:true,standalone:true}),v=f.mount();await tick();assert.equal(v.reminder.hidden,false);
 v.reminder.onclick();await tick();assert.equal(v.reminder.hidden,true);
});
test("Cross-tab device change shows reminder after subscription is lost",async()=>{
 const f=fixture(),v=f.mount();await tick();v.reminder.onclick();await tick();assert.equal(v.reminder.hidden,true);
 f.dropSubscription();f.crossTab();await tick();assert.equal(v.reminder.hidden,false);
});
