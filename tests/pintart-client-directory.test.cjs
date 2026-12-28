"use strict";
const test=require('node:test'),assert=require('node:assert/strict');
const fs=require('node:fs'),path=require('node:path'),scope={};
new Function('window','module','require',fs.readFileSync(path.join(__dirname,'../client/public/studio/rules.js'),'utf8'))(scope,undefined,undefined);
const R=scope.StudioRules;
const asOf='2026-12-31';
const clients=[
 {id:'a',name:'Ana',birth:'2001-12-09',registeredAt:'2026-12-02T12:00:00Z',clientActive:true},
 {id:'b',name:'Beatriz',birth:'12-01',registeredAt:'2026-11-10',clientActive:false},
 {id:'c',name:'Clara',birth:'1989-01-01',registeredAt:'2027-01-01T01:30:00Z'},
 {id:'d',name:'Daniela',birth:'2000-12-23',clientActive:true},
 {id:'e',name:'Elisa',birth:'1988-11-01',registeredAt:'2026-12-20',archivedAt:'2026-12-22'},
 {id:'f',name:'Fabiana',birth:'1989-11-03',clientActive:true},
 {id:'g',name:'Gisele',birth:'2001-12-01',deletedAt:'2026-12-20'},
 {id:'h',name:'Helena',birth:'13-55',registeredAt:'2027-01-01T03:30:00Z'},
 {id:'i',name:'Isabela',birth:'1992-02-29',registeredAt:'2026-12-31'},
];
const dates=new Map([['d','2026-12-18']]);
const maint={a:'2026-12-24',b:'2026-11-30',c:'2026-12-31',d:'2026-11-01',f:'2027-01-01'};
const groups=R.clientDirectoryGroups(clients,asOf,c=>maint[c.id]||'',dates);
const ids=items=>items.map(r=>r.client.id);
test('active/list groups exclude archived or deleted profiles; active defaults true',()=>{
 assert.deepEqual(ids(groups.all),['a','b','c','d','f','h','i']);
 assert.deepEqual(ids(groups.active),['a','c','d','f','h','i']);
});
test('birthdays use month and day, including date-only legacy format and inactive profiles',()=>{
 assert.deepEqual(ids(groups.birthdays),['b','a','d']);
 assert.equal(R.clientBirthdayMonthDay({birth:'2000-02-29'}),'02-29');
 assert.equal(R.clientBirthdayMonthDay({birth:'13-55'}),'');
});
test('new month uses first registration date or known audit event, local timezone and chronological order',()=>{
 assert.deepEqual(ids(groups.new),['c','i','d','a']);
 assert.equal(groups.unknownRegistration,1);
 assert.equal(R.clientRegistrationDate({registeredAt:'2027-01-01T01:30:00Z'}),'2026-12-31');
 assert.equal(R.clientRegistrationDate({registeredAt:'2027-01-01T03:30:00Z'}),'2027-01-01');
 assert.equal(R.clientRegistrationDate({},'2026-12-18'),'2026-12-18');
 assert.equal(R.clientRegistrationDate({last:'2026-12-18'}),'');
 assert.equal(R.clientRegistrationDate({registeredAt:'2026-12-02'},'2026-12-18'),'2026-12-02');
 assert.equal(R.clientDirectoryGroups(clients,'2027-01-01',()=>'',dates).new[0].client.id,'h');
});
test('overdue only includes active clients with past dates, ordered by oldest overdue',()=>{
 assert.deepEqual(ids(groups.overdue),['d','a']);
 assert.equal(groups.overdue[0].maintenance,'2026-11-01');
});
