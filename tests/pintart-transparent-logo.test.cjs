const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const studio=path.resolve(__dirname,'../client/public/studio');
test('customer horizontal brand uses the supplied transparent WebP with empty margins cropped by CSS',()=>{
 const css=fs.readFileSync(path.join(studio,'cliente.css'),'utf8'),html=fs.readFileSync(path.join(studio,'cliente.html'),'utf8');
 const rule=css.match(/\.customer-horizontal-logo\{display:block;[^}]+\}/)?.[0];
 assert.ok(rule);
 const b=Buffer.from(rule.match(/data:image\/webp;base64,([^"]+)/)[1],'base64');
 assert.equal(b.toString('ascii',0,4),'RIFF');assert.equal(b.toString('ascii',12,16),'VP8X');assert.ok(b[20]&0x10,'WebP alpha');
 assert.equal(b.readUIntLE(24,3)+1,1344);assert.equal(b.readUIntLE(27,3)+1,756);
 assert.match(rule,/background-color:transparent/);assert.match(rule,/aspect-ratio:1170\/250/);assert.match(rule,/background-position:center/);
 assert.match(html,/cliente\.css\?v=20261229-logo-transparent/);
});
