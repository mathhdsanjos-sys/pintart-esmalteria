// Standards-based Web Push (RFC 8291 aes128gcm + RFC 8292 VAPID).
// Native Web Crypto: no external provider account, dependencies, or plaintext payload.
const utf8 = new TextEncoder();
export const bytes = s => utf8.encode(s);
export function concat(...parts) {
  const out = new Uint8Array(parts.reduce((n,p)=>n+p.length,0));
  let offset=0;for(const p of parts){out.set(p,offset);offset+=p.length;}return out;
}
export function b64url(value) {
  return btoa(String.fromCharCode(...new Uint8Array(value))).replace(/\+/g,"-").replace(/\//g,"_").replace(/=+$/,"");
}
export function from64(s) {
  if(typeof s!=="string"||!/^[A-Za-z0-9_-]+$/.test(s))throw Error("Invalid base64url");
  return Uint8Array.from(atob(s.replace(/-/g,"+").replace(/_/g,"/").padEnd(Math.ceil(s.length/4)*4,"=")),x=>x.charCodeAt(0));
}
export function pushEndpoint(input) {
  if(typeof input!=="string"||input.length>2048||/[\s#]/.test(input))throw Error("Invalid endpoint");
  const url = new URL(input);
  const allowed = /^(?:fcm\.googleapis\.com|android\.googleapis\.com|(?:[a-z0-9-]+\.)?push\.services\.mozilla\.com|(?:[a-z0-9-]+\.)?push\.apple\.com|(?:[a-z0-9-]+\.)?notify\.windows\.com)$/;
  if(url.protocol!=="https:"||url.username||url.password||url.port||url.hash||url.pathname==="/"||!allowed.test(url.hostname)||!input.startsWith("https://"+url.hostname+"/"))throw Error("Invalid endpoint");
  return url;
}
async function hmac(key,data) {
  const cryptoKey=await crypto.subtle.importKey("raw",key,{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  return new Uint8Array(await crypto.subtle.sign("HMAC",cryptoKey,data));
}
async function extract(salt,ikm){return hmac(salt,ikm)}
async function expand(prk,info,len){if(len>32)throw Error("Unexpected length");return (await hmac(prk,concat(info,new Uint8Array([1])))).slice(0,len);}
export async function encryptPayload(p256dh,auth,payload) {
  const receiver=from64(p256dh), receiverAuth=from64(auth);
  if(receiver.length!==65||receiver[0]!==4||receiverAuth.length!==16||payload.length>3072)throw Error("Invalid subscription or payload");
  const receiverKey=await crypto.subtle.importKey("raw",receiver,{name:"ECDH",namedCurve:"P-256"},false,[]);
  const ephemeral=await crypto.subtle.generateKey({name:"ECDH",namedCurve:"P-256"},true,["deriveBits"]);
  const serverPublic=new Uint8Array(await crypto.subtle.exportKey("raw",ephemeral.publicKey));
  const shared=new Uint8Array(await crypto.subtle.deriveBits({name:"ECDH",public:receiverKey},ephemeral.privateKey,256));
  const ikm=await expand(await extract(receiverAuth,shared),concat(bytes("WebPush: info\0"),receiver,serverPublic),32);
  const salt=crypto.getRandomValues(new Uint8Array(16)), prk=await extract(salt,ikm);
  const cek=await expand(prk,bytes("Content-Encoding: aes128gcm\0"),16),nonce=await expand(prk,bytes("Content-Encoding: nonce\0"),12);
  const aes=await crypto.subtle.importKey("raw",cek,"AES-GCM",false,["encrypt"]);
  const encrypted=new Uint8Array(await crypto.subtle.encrypt({name:"AES-GCM",iv:nonce},aes,concat(payload,new Uint8Array([2]))));
  const rs=new Uint8Array(4);new DataView(rs.buffer).setUint32(0,4096,false);
  return concat(salt,rs,new Uint8Array([serverPublic.length]),serverPublic,encrypted);
}
export async function vapidIdentity(jwk,contact) {
  if(!jwk||jwk.kty!=="EC"||jwk.crv!=="P-256"||from64(jwk.x).length!==32||from64(jwk.y).length!==32||from64(jwk.d).length!==32)throw Error("Missing VAPID key");
  if(typeof contact!=="string"||!/^mailto:[^\s@]+@[^\s@]+\.[^\s@]+$/.test(contact))throw Error("Missing contact");
  const key=await crypto.subtle.importKey("jwk",{kty:"EC",crv:"P-256",x:jwk.x,y:jwk.y,d:jwk.d,ext:false},{name:"ECDSA",namedCurve:"P-256"},false,["sign"]);
  const publicKey=b64url(concat(new Uint8Array([4]),from64(jwk.x),from64(jwk.y)));
  return {key,publicKey,contact};
}
export async function vapidToken(identity,origin,now=Date.now()){
  const header=b64url(bytes(JSON.stringify({typ:"JWT",alg:"ES256"})));
  const payload=b64url(bytes(JSON.stringify({aud:origin,exp:Math.floor(now/1000)+3600,sub:identity.contact})));
  const body=header+"."+payload;
  const sig=new Uint8Array(await crypto.subtle.sign({name:"ECDSA",hash:"SHA-256"},identity.key,bytes(body)));
  if(sig.length!==64)throw Error("Invalid ECDSA signature");
  return body+"."+b64url(sig);
}
export async function sendPush(item,identity,fetchImpl=fetch,now=Date.now()) {
  let endpoint;try{endpoint=pushEndpoint(item.endpoint)}catch{return {outcome:"failed",status_code:null}}
  const ttl=Math.min(3600,Math.floor((Date.parse(item.expires_at)-now)/1000));
  if(!Number.isFinite(ttl)||ttl<=0)return {outcome:"failed",status_code:null};
  if(!["admin","client"].includes(item.role)||!/^[0-9a-f-]{36}$/.test(item.event||""))return {outcome:"failed",status_code:null};
  let body,token,topic;
  try{
    const message={title:"Pintart · "+String(item.title).slice(0,100),body:String(item.body).slice(0,200),role:item.role,tag:"pintart-"+item.event};
    body=await encryptPayload(item.p256dh,item.auth,bytes(JSON.stringify(message)));
    token=await vapidToken(identity,endpoint.origin,now);
    topic=b64url(await crypto.subtle.digest("SHA-256",bytes(item.event))).slice(0,32);
  }catch{return {outcome:"failed",status_code:null}}
  try{
    const response=await fetchImpl(endpoint.href,{method:"POST",redirect:"error",signal:AbortSignal.timeout(8000),headers:{
      Authorization:"vapid t="+token+", k="+identity.publicKey, "Content-Encoding":"aes128gcm",
      "Content-Type":"application/octet-stream",TTL:String(ttl),Urgency:"normal",Topic:topic
    },body});
    const status=response.status;await response.body?.cancel();
    return {outcome:status>=200&&status<300?"sent":[404,410].includes(status)?"expired":status===429||status>=500?"retry":"failed",status_code:status};
  }catch{return {outcome:"retry",status_code:null}}
}
