const assert=require('node:assert/strict')
const html=require('node:fs').readFileSync(__dirname+'/../ui/center.html','utf8')
new Function(html.split('<script>')[1].split('</script>')[0])
const model={keyboard:[{code:0,value:'a',name:'a'},{code:96,value:'k96',name:'f5'}]}, nodes={}
const $=id=>nodes[id]??={value:'',open:true}
const post=()=>{}
const api=eval(html.slice(html.indexOf('const modList='),html.indexOf('function mouseTable()'))+';({shortcut,recordKey,label,actions})')
assert(!api.actions.rightcmd)
for(const [steps,want] of [
 [[[-1,16],[-1,0]],'rightcmd'],
 [[[-1,8192],[-1,8208],[-1,16],[-1,0]],'rightctrl+rightcmd'],
 [[[0,8]],'cmd+a'],[[[96,0]],'k96']
]){
 $('#record').onclick()
 for(const [code,flags] of steps)api.recordKey(code,flags)
 assert.equal(api.shortcut(),want)
 assert.equal($('#use').disabled,false)
}
assert.equal(api.label('rightcmd'),'右 Command ⌘')
console.log('PASS custom recording, standalone, sided chords and function keys')
