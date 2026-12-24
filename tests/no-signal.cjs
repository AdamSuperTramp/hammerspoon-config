// Use the actual display controls, independent of the Mac preference snapshot.
const assert=require('node:assert/strict')
const html=require('node:fs').readFileSync(__dirname+'/../ui/center.html','utf8')
const sent=[], notices=[]
const post=(action,payload)=>sent.push({action,...payload}), render=()=>{},notify=t=>notices.push(t)
const code=html.slice(html.indexOf('let signal='),html.indexOf('function toggle('))
const api=eval(code+';({set:s=>signal=s,signalSwitch,signalCommit,signalCard})')
assert.match(api.signalSwitch(),/disabled/)
api.set({enabled:true,seconds:10,maximum:25})
assert.match(api.signalCard({name:'test',desc:'test'},''),/type="number" min="1" max="25"/)
for(const value of ['','0','2.5','26','-1']) {
 const field={value}
 api.signalCommit(field)
 assert.equal(field.value,10)
}
api.signalCommit({value:'17'})
api.signalCommit({value:'18'})
assert.deepEqual(sent,[{action:'signal',operation:'delay',seconds:17}])
api.set({error:'offline'})
assert.match(api.signalSwitch(),/disabled/)
console.log('PASS custom seconds, bounds, pending and offline')
