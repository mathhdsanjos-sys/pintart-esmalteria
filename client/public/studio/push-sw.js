/* No offline cache, no auth tokens, no data interception. This worker is only
 * used for background notifications, with separate scopes for the two portals. */
"use strict";
const portalRole=/\/cliente(?:\.html)?\/?$/.test(new URL(self.registration.scope).pathname)?"client":"admin";
const portalPath=portalRole==="admin"?"/studio/index.html":"/studio/cliente.html";
const portalAliases=portalRole==="admin"?["/studio","/studio/","/studio/index","/studio/index.html"]:["/studio/cliente","/studio/cliente/","/studio/cliente.html"];
self.addEventListener("install",event=>event.waitUntil(self.skipWaiting()));
self.addEventListener("activate",event=>event.waitUntil(self.clients.claim()));
self.addEventListener("push",event=>{
  event.waitUntil((async()=>{
    let data;try{data=event.data?.json()}catch{return}
    if(!data||data.role!==portalRole||typeof data.title!=="string"||typeof data.body!=="string"||!/^pintart-[0-9a-f-]{36}$/.test(data.tag||""))return;
    await self.registration.showNotification(data.title.slice(0,120),{
      body:data.body.slice(0,220),icon:"/studio/app-icon-192.png",badge:"/studio/app-icon-192.png",
      tag:data.tag,renotify:false,data:{role:portalRole}
    });
  })());
});
self.addEventListener("notificationclick",event=>{
  event.notification.close();
  event.waitUntil((async()=>{
    const all=await self.clients.matchAll({type:"window",includeUncontrolled:true});
    for(const client of all){
      const url=new URL(client.url);
      if(url.origin===self.location.origin&&portalAliases.includes(url.pathname)){
        await client.focus();client.postMessage({type:"PINTART_PUSH_OPEN",role:portalRole});return;
      }
    }
    await self.clients.openWindow(new URL(portalPath+"?push=1",self.location.origin).href);
  })());
});
