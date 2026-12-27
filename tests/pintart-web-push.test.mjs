import test from "node:test";
import assert from "node:assert/strict";
import {createHmac,hkdfSync,createDecipheriv,createVerify,createPublicKey} from "node:crypto";
import {readFile} from "node:fs/promises";
import vm from "node:vm";
import {bytes,b64url,from64,concat,pushEndpoint,encryptPayload,vapidIdentity,vapidToken,sendPush} from "../supabase/functions/pintart-push-dispatch/web-push.mjs";
const pair=await crypto.subtle.generateKey({name:"ECDSA",namedCurve:"P-256"},true,["sign","verify"]);
const jwk=await crypto.subtle.exportKey("jwk",pair.privateKey);
const identity=await vapidIdentity(jwk,"mailto:testing@example.invalid");
const ua=await crypto.subtle.generateKey({name:"ECDH",namedCurve:"P-256"},true,["deriveBits"]);
const uaPub=new Uint8Array(await crypto.subtle.exportKey("raw",ua.publicKey));
const auth=crypto.getRandomValues(new Uint8Array(16));
const item={endpoint:"https://fcm.googleapis.com/fcm/send/synthetic",p256dh:b64url(uaPub),auth:b64url(auth),role:"client",event:"a1111111-1111-4111-8111-111111111111",title:"Horário confirmado",body:"Abra o aplicativo.",expires_at:new Date(Date.now()+600000).toISOString()};
test("VAPID: ES256 signature and origin audience are valid",async()=>{
 const token=await vapidToken(identity,"https://fcm.googleapis.com",1000000);
 const [header,payload,sig]=token.split(".");
 assert.equal(JSON.parse(Buffer.from(from64(header))).alg,"ES256");
 const p=JSON.parse(Buffer.from(from64(payload)));
 assert.equal(p.aud,"https://fcm.googleapis.com");assert.equal(p.exp,4600);
 const publicKey=createPublicKey({key:{kty:"EC",crv:"P-256",x:jwk.x,y:jwk.y},format:"jwk"});
 assert.ok(createVerify("SHA256").update(header+"."+payload).verify({key:publicKey,dsaEncoding:"ieee-p1363"},Buffer.from(from64(sig))));
 assert.equal(from64(identity.publicKey).length,65);
});
test("RFC 8291 ciphertext decrypts independently using Node crypto HKDF and AES-GCM",async()=>{
 const message=bytes("Aviso de agendamento — fictício");
 const encoded=await encryptPayload(item.p256dh,item.auth,message);
 const salt=encoded.slice(0,16),rs=new DataView(encoded.buffer,16,4).getUint32(0,false),len=encoded[20];
 assert.equal(rs,4096);assert.equal(len,65);
 const sender=encoded.slice(21,21+len),cipher=encoded.slice(21+len);
 const senderKey=await crypto.subtle.importKey("raw",sender,{name:"ECDH",namedCurve:"P-256"},false,[]);
 const shared=new Uint8Array(await crypto.subtle.deriveBits({name:"ECDH",public:senderKey},ua.privateKey,256));
 const ikm=Buffer.from(hkdfSync("sha256",shared,auth,concat(bytes("WebPush: info\0"),uaPub,sender),32));
 const cek=Buffer.from(hkdfSync("sha256",ikm,salt,bytes("Content-Encoding: aes128gcm\0"),16));
 const nonce=Buffer.from(hkdfSync("sha256",ikm,salt,bytes("Content-Encoding: nonce\0"),12));
 const dec=createDecipheriv("aes-128-gcm",cek,nonce);dec.setAuthTag(cipher.slice(-16));
 const plain=Buffer.concat([dec.update(cipher.slice(0,-16)),dec.final()]);
 assert.deepEqual(plain,Buffer.from(concat(message,new Uint8Array([2]))));
});
test("Disallow SSRF, redirects, bad endpoints and stale events; accept Apple/Google/Mozilla",async()=>{
 for(const url of ["https://127.0.0.1/push","https://fcm.googleapis.com.evil.invalid/x","https://fcm.googleapis.com:999/x","https://user@fcm.googleapis.com/x","http://fcm.googleapis.com/x","https://fcm.googleapis.com/x#y","https://[::1]/x"])assert.throws(()=>pushEndpoint(url));
 for(const url of ["https://web.push.apple.com/Qabc","https://fcm.googleapis.com/fcm/send/token","https://updates.push.services.mozilla.com/wpush/v2/token"])assert.equal(pushEndpoint(url).href,url);
 let fetches=0;const mock=async()=>{fetches++;return new Response(null,{status:201})};
 assert.equal((await sendPush({...item,endpoint:"https://example.invalid/path"},identity,mock)).outcome,"failed");
 assert.equal((await sendPush({...item,expires_at:new Date(Date.now()-10).toISOString()},identity,mock)).outcome,"failed");assert.equal(fetches,0);
});
test("Accepted, invalidated, retry and non-retryable provider statuses; stable topic",async()=>{
 let topic;
 for(const [status,outcome] of [[201,"sent"],[410,"expired"],[404,"expired"],[429,"retry"],[503,"retry"],[403,"failed"]]){
 const result=await sendPush(item,identity,async(url,opts)=>{
  assert.equal(url,item.endpoint);assert.equal(opts.redirect,"error");assert.equal(opts.headers["Content-Encoding"],"aes128gcm");assert.ok(opts.headers.Authorization.startsWith("vapid t="));
  assert.ok(opts.body instanceof Uint8Array);assert.ok(!Buffer.from(opts.body).includes(Buffer.from(item.body)));
  if(topic)assert.equal(opts.headers.Topic,topic);topic=opts.headers.Topic;return new Response(null,{status});
 });
 assert.deepEqual(result,{outcome,status_code:status});
 }
});
test("Background worker displays only matching portal events and notification opens the correct portal",async()=>{
 const source=await readFile(new URL("../client/public/studio/push-sw.js",import.meta.url),"utf8");
 const handlers={},notifications=[],opened=[];
 const self={registration:{scope:"https://pintart.invalid/studio/cliente",showNotification:async(title,options)=>notifications.push({title,options})},location:{origin:"https://pintart.invalid"},clients:{matchAll:async()=>[],openWindow:async url=>opened.push(url),claim:async()=>{}},skipWaiting:async()=>{},addEventListener:(name,fn)=>handlers[name]=fn};
 vm.runInNewContext(source,{self,URL});
 const trigger=async(name,event)=>{let p;handlers[name]({...event,waitUntil:x=>p=x});await p};
 await trigger("push",{data:{json:()=>({title:"Pintart",body:"Aviso",role:"admin",tag:"pintart-"+item.event})}});
 assert.equal(notifications.length,0);
 await trigger("push",{data:{json:()=>({title:"Pintart",body:"Aviso",role:"client",tag:"pintart-"+item.event})}});
 assert.equal(notifications.length,1);assert.equal(notifications[0].options.tag,"pintart-"+item.event);
 await trigger("notificationclick",{notification:{close(){}}});
 assert.deepEqual(opened,["https://pintart.invalid/studio/cliente.html?push=1"]);
});

test("Canonical Cloudflare client and admin URLs preserve portal role and focus; all push assets are exported",async()=>{
 const source=await readFile(new URL("../client/public/studio/push-sw.js",import.meta.url),"utf8");
 for(const [role,scope,path,wrong] of [["admin","/studio/","/studio/","/studio/cliente"],["client","/studio/cliente","/studio/cliente","/studio/"]]){
  const handlers={},focused=[],opened=[];
  const other={url:"https://pintart.invalid"+wrong,focus:async()=>focused.push("wrong"),postMessage(){}};
  const own={url:"https://pintart.invalid"+path,focus:async()=>focused.push(role),postMessage:m=>assert.equal(m.role,role)};
  const self={registration:{scope:"https://pintart.invalid"+scope},location:{origin:"https://pintart.invalid"},clients:{matchAll:async()=>[other,own],openWindow:async u=>opened.push(u)},addEventListener:(n,f)=>handlers[n]=f};
  vm.runInNewContext(source,{self,URL});let p;handlers.notificationclick({notification:{close(){}},waitUntil:x=>p=x});await p;
  assert.deepEqual(focused,[role]);assert.deepEqual(opened,[]);
 }
 const exporter=await readFile(new URL("../scripts/export-pintart.cjs",import.meta.url),"utf8");
 for(const name of ["push-sw.js","push-settings.js","push-settings.css","addon-admin.css"]){assert.ok(exporter.includes('"'+name+'"'));await readFile(new URL("../client/public/studio/"+name,import.meta.url));}
});
