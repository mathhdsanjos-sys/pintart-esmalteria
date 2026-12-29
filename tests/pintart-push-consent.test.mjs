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
function fixture(){
 const storage=new Map(), calls=[];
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
 const window={isSecureContext:true,PushManager:{},Notification:notification,PintartPortal:api};
 const context=vm.createContext({window,document:{getElementById:()=>true,createElement:()=>element()},location:{pathname:"/studio/cliente",search:"",href:"https://pintart.invalid/studio/cliente",origin:"https://pintart.invalid"},navigator:{userAgent:"Android",serviceWorker:{getRegistrations:async()=>[reg],register:async()=>reg,addEventListener(){}}},Notification:notification,localStorage:{getItem:k=>storage.get(k),setItem:(k,v)=>storage.set(k,v),removeItem:k=>storage.delete(k)},crypto:{getRandomValues:a=>a.fill(170)},URL,URLSearchParams,Uint8Array,atob,matchMedia:()=>({matches:false}),fetch:async()=>{calls.push("revoke");owner=null;return {ok:true,json:async()=>true}},AbortSignal,api,formsPendingCount:0,relationshipUnreadCount:0});
 vm.runInContext(script,context);
 assert.ok(logout);vm.runInContext(logout,context);
 function mount(){
  const els={" .pintart-push-question":element()," .pintart-push-status":element()," .pintart-push-actions":element()};
  const handlers={},target={dataset:{pushView:"home"},isConnected:true,querySelector:s=>els[" "+s],addEventListener:(n,f)=>handlers[n]=f};
  window.PintartPush.mount(target);
  return {target,actions:els[" .pintart-push-actions"],openBell(){target.dataset.pushView="notifications";handlers["pintart-push-view"]()}};
 }
 return {mount,calls,storage,notification,logout:()=>vm.runInContext("logoutCustomer()",context),login:(a="A")=>{account=a;signedIn=true},dropSubscription:()=>{subscription=null}};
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
