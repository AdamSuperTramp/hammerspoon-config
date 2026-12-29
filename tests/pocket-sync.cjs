const assert = require('node:assert/strict')
const html = require('node:fs').readFileSync(process.argv[2] || __dirname + '/../ui/center.html', 'utf8')
const sent = [], render = () => {}, post = (a, d) => sent.push([a, d.operation])
const state = x => x, ok = state, bad = state
const nonDefault = () => false
const toggle = k => `<input data-key="${k}">`
const control = k => `<select data-key="${k}"></select>`
const v = {pocketSync: true, pocketDest: '', pocketAutoEject: 60}
const code = html.slice(html.indexOf('let pocket='), html.indexOf('function toggle('))
const api = eval(code + ';({set:x=>pocket=x,pocketRequest,pocketStatus,pocketBytes,card:()=>pocketCard({id:"pocketSync",name:"Pocket 4 导入",desc:"",all:["pocketSync","pocketDest"]},"")})')

assert.equal(api.pocketBytes(21879984), '20.9 MB')
assert.equal(api.pocketStatus(), '读取中')
api.set({mounted: false, busy: false, dest: '~/Movies/Pocket'})
assert.equal(api.pocketStatus(), '等待连接')
assert.match(api.card(), /选择目录/)
assert.match(api.card(), /data-pocket-action="sync" disabled/)

api.set({mounted: true, busy: false, pendingCount: 2, pendingBytes: 21879984, dest: '~/Movies/Pocket'})
assert.match(api.pocketStatus(), /有 2 个新文件/)
assert.match(api.card(), /立即同步（2）/)
api.pocketRequest('sync')
api.pocketRequest('status')
assert.deepEqual(sent, [['pocket', 'sync']])

assert.ok(html.indexOf('if(model.mini)return common') < html.indexOf("[2,'pocketSync'"))
console.log('PASS pocket sync UI controls and state')
