// Exercise the actual WebKit save queue with delayed replies and no device access.
const assert = require('node:assert/strict')
const html = require('node:fs').readFileSync(__dirname+'/../ui/center.html','utf8')
const code = html.slice(html.indexOf('function warn(t)'),html.indexOf("$('#refresh').onclick"))
const signal={},document={activeElement:null}
const sent=[], footer={}, model={values:{a:false,b:false}}
let pending=null, closing=false, saveTimer, v={...model.values}, s
const changes=()=>Object.keys(v).filter(k=>v[k]!==model.values[k])
const post=(action,data)=>sent.push({action,...data})
const $=()=>footer, combo={open:false}, hideTip=()=>{}, render=()=>{}
const api=eval(code+';({save,saved,warn,scheduleSave,requestClose})')
v.a=true
api.save()
v.b=true
api.scheduleSave()
api.requestClose()
assert.deepEqual(sent,[{action:'save',values:{a:true,b:false}}])
api.saved({})
assert.deepEqual(sent[1],{action:'save',values:{a:true,b:true}})
api.saved({})
assert.equal(sent[2].action,'close')
assert.deepEqual(model.values,v)
closing=false
v.a=false
api.scheduleSave()
api.requestClose()
assert.equal(sent[3].action,'save')
api.warn('busy')
assert.equal(sent.length,4)
assert.equal(closing,false)
assert.deepEqual(v,model.values)
assert.equal(footer.hidden,false)
console.log('PASS delayed replies, rapid edits, close flush and failure rollback')
