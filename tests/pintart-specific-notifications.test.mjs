import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import vm from "node:vm";

const client = await readFile(new URL("../client/public/studio/cliente.js",import.meta.url),"utf8");
const admin = await readFile(new URL("../client/public/studio/app.js",import.meta.url),"utf8");
const cloud = await readFile(new URL("../client/public/studio/cloud.js",import.meta.url),"utf8");
const portal = await readFile(new URL("../client/public/studio/portal-cloud.js",import.meta.url),"utf8");
const start=client.indexOf("function noticeDestination(n)");
const end=client.indexOf("function customerNoticeBadge",start);
const context=vm.createContext({e:v=>String(v??"").replaceAll("&","&amp;").replaceAll("<","&lt;").replaceAll(">","&gt;").replaceAll('"',"&quot;")});
vm.runInContext(client.slice(start,end),context);
test("publication action links lead to the relevant portal section",()=>{
 for(const [kind,tab] of Object.entries({publication_forms:"anamnesis",publication_prices:"services",publication_rules:"rules",publication_exception:"booking",publication_hours:"booking",publication_agenda:"booking",publication_products:"products",wait_offer:"appointments",slot_available:"booking",form_request:"forms"})){
  assert.equal(context.noticeDestination({kind})[0],tab);
 }
});
test("explicit acknowledgment cannot be replaced by existing read status",()=>{
 const row={id:"pub:abc",kind:"publication_prices",title:"Reajuste",message:"A partir de 01/03/2027: R$ 90.",requires_ack:true,read_at:"2026-12-28T14:00:00Z"};
 const pending=context.relationshipMarkup({rows:[row]});
 assert.match(pending,/A partir de 01\/03\/2027: R\$ 90/);
 assert.match(pending,/type="checkbox" data-notice-check/);
 assert.match(pending,/data-notice-ack="pub:abc" disabled/);
 assert.doesNotMatch(pending,/Marcar todas|Marcar como lida/);
 const confirmed=context.relationshipMarkup({rows:[{...row,acknowledged_at:"2026-12-28T14:00:00Z"}]});
 assert.match(confirmed,/Ciência confirmada/);
 assert.doesNotMatch(confirmed,/data-notice-ack=/);
});
test("slot notice carries exact date and time but does not book a slot",()=>{
 const html=context.relationshipMarkup({rows:[{id:"slot",kind:"slot_available",title:"Vaga",message:"15/01/2027 às 14:00",booking_date:"2027-01-15",booking_time:"14:00",requires_ack:true}]});
 assert.match(html,/data-notice-tab="booking" data-notice-date="2027-01-15" data-notice-time="14:00"/);
 assert.match(html,/não reserva um horário/);
 const escaped=context.relationshipMarkup({rows:[{kind:"publication_rules",title:"<img src=x>",message:"<script>alert(1)</script>"}]});
 assert.doesNotMatch(escaped,/<img src=x>|<script>/);
});
test("the admin exposes a direct action, explicit send confirmation and confirmation history",()=>{
 assert.match(admin,/btn\('Avisar vaga','slotPush:'/);
 assert.match(admin,/function slotPushForm\(time\)/);
 assert.match(admin,/StudioCloud\.relationship\('slot_push'/);
 assert.match(admin,/confirmed:true/);
 assert.match(admin,/Ciência das publicações/);
 assert.match(admin,/individual_rows/);
 assert.match(cloud,/slot_push/);
 assert.match(cloud,/publication_detail/);
 assert.match(portal,/['"]ack['"]/);
 assert.match(client,/data-notice-ack/);
});

test("unread ordinary notices are highlighted and can be marked as read without deleting the history",()=>{
 const rows=[{id:"old",kind:"announcement",title:"Anterior",read_at:"2026-12-28T14:00:00Z"},{id:"new",kind:"announcement",title:"Novo"}];
 const html=context.relationshipMarkup({rows});
 assert.ok(html.indexOf('data-notice-card="new"')<html.indexOf('data-notice-card="old"'));
 assert.match(html,/data-notice-card="new" data-notice-state="unread"/);
 assert.match(html,/data-notice-card="old" data-notice-state="read"/);
 assert.match(html,/data-notice-read="new">Marcar como lida/);
 assert.doesNotMatch(html,/data-notice-read="old"/);
});
