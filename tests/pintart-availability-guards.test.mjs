import test from "node:test";
import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import vm from "node:vm";
const src=await readFile(new URL("../client/public/studio/cliente.js",import.meta.url),"utf8");
const start=src.indexOf("function bookingMonthClosed("),end=src.indexOf("function bookingWeekDates(",start);
test("closed month and master lock prevent availability RPC, while an open month consults server",async()=>{
 const calls=[],catalog={open:false,open_months:["2027-01"]};
 const ctx=vm.createContext({catalog,api:{rpc:async (...args)=>{calls.push(args);return {slots:["08:00"]}}}});
 vm.runInContext(src.slice(start,end),ctx);
 const args={date:"2027-01-04",service_id:"s"};
 assert.equal((await ctx.consultBookingSlots(args)).availability_closed,"agenda_closed");assert.equal(calls.length,0);
 catalog.open=true;
 assert.equal((await ctx.consultBookingSlots({...args,date:"2027-02-01"})).availability_closed,"month_closed");assert.equal(calls.length,0);
 assert.equal((await ctx.consultBookingSlots(args)).slots[0],"08:00");assert.equal(calls.length,1);
 assert.equal(ctx.bookingClosedMessage("day_closed"),"Dia sem expediente para reservas online.");
});
test("closed slot decisions never expose waiting list or booking confirmation",()=>{
 const start=src.indexOf("function bookingSlotDisposition("),end=src.indexOf("const Addons=",start);
 const ctx=vm.createContext({});vm.runInContext(src.slice(start,end),ctx);
 assert.equal(ctx.bookingSlotDisposition({slots:[],availability_closed:"day_closed"},{wait_open:true}),"closed");
 assert.equal(ctx.bookingSlotDisposition({slots:[]},{wait_open:true}),"wait");
});
