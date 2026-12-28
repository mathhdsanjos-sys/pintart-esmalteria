import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs/promises';
import vm from 'node:vm';

const raw=await fs.readFile(new URL('../supabase/functions/pintart-password-access/index.ts',import.meta.url),'utf8');
const source=raw.replace(':Record<string,string>','').replace('(v:unknown)','(v)').replace(/\)!(?=[;,}])/g,')');
const key=raw.match(/get\("apikey"\)!=="([^"]+)"/)[1];
const origin='https://pintart-esmalteria.pintartesmalteriaa.workers.dev';
function fixture(rpc,{providerOk=true}={}){
 let handler;const requests=[];
 vm.runInNewContext(source,{Deno:{serve:fn=>{handler=fn},env:{get:()=> 'test-only'}},Response,AbortSignal,fetch:async (url,opts)=>{
   requests.push({url,body:JSON.parse(opts.body)});
   if(url.includes('/rest/v1/rpc/'))return Response.json(rpc);
   return new Response(null,{status:providerOk?201:400});
 }});
 return {requests,run:async extra=>{
  const req=new Request('https://example.com/password',{method:'POST',headers:{origin,apikey:key,'content-type':'application/json','cf-connecting-ip':'192.0.2.5'},body:JSON.stringify({cpf:'52998224725',action:'send',recovery:true,recovery_method:'details',...extra})});
  return (await handler(req)).json();
 }};
}
test('Recovery response never exposes PIN or full email and sends only to stored address',async()=>{
 const f=fixture({recipient:'test@example.com',pin:'654321',waiting:true,recipient_hint:'te•••@e•••.com'});
 const r=await f.run({});
 assert.deepEqual(r,{waiting:true,status:'code_required',recipient_hint:'te•••@e•••.com',cooldown:false});
 assert.equal(f.requests.length,2);
 assert.equal(f.requests[1].body.to[0].email,'test@example.com');
 assert.ok(!JSON.stringify(r).includes('654321'));
});
test('Unknown and mismatched accounts do not send or disclose a destination',async()=>{
 const f=fixture({ok:false,status:'recovery_unconfirmed'});
 assert.deepEqual(await f.run({}),{ok:false,status:'recovery_unconfirmed'});
 assert.equal(f.requests.length,1);
});
test('Cooldown returns a masked hint with no duplicate send; legacy first access has no hint',async()=>{
 const f=fixture({waiting:true,recipient_hint:'te•••@e•••.com',cooldown:true});
 assert.deepEqual(await f.run({}),{waiting:true,status:'code_required',recipient_hint:'te•••@e•••.com',cooldown:true});
 assert.equal(f.requests.length,1);
 assert.deepEqual(await f.run({recovery:false}),{waiting:true,status:'code_required'});
});
test('Provider failure does not claim code was sent',async()=>{
 const f=fixture({recipient:'test@example.com',pin:'654321',waiting:true,recipient_hint:'te•••@e•••.com'},{providerOk:false});
 assert.deepEqual(await f.run({}),{error:true});
});
test('Malformed/full address hint cannot leave Edge',async()=>{
 const f=fixture({waiting:true,recipient_hint:'test@example.com'});
 assert.deepEqual(await f.run({}),{waiting:true,status:'code_required'});
});
