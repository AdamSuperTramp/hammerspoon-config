local root = debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local stored
local env={print=function(message) assert(message=="Settings apply failed") end,hs={settings={
    get=function() return stored end,
    set=function(_,v) stored=v end,
    clear=function() stored=nil end,
}}}
setmetatable(env,{__index=_G})
local loadPrefs=assert(loadfile(root.."/core/air-settings.lua","t",env))
local config={autoAudio=true, finderZoom=false, controller="private"}
local p=loadPrefs(config)
assert(not p.values.finderZoom and p.values.autoAudio and p.values.lockSpeaker and p.values.autoSource and not p.values.controller)
assert(not loadPrefs({autoSource=false}).values.autoSource)
local v=p.values
v.volume=false
v.brightnessStep=15
v.volumeStep=3
v.finderStep=20
assert(p.save(v) and not stored.volume and stored.brightnessStep==15 and stored.volumeStep==3 and stored.autoAudio==nil)
assert(loadPrefs({}).values.finderStep==20)
assert(loadPrefs({}).values.volumeStep==3)
v.volumeStep=4
assert(not p.save(v))
v.volumeStep=3
v.controller="other"
assert(not p.save(v))
v.controller=nil
v.finderStep=1000
assert(not p.save(v) and not p.save({volume=true}))
stored.finderStep=1000
stored.sound=1
stored.volumeStep=4
assert(loadPrefs({}).values.finderStep==12 and loadPrefs({}).values.sound==true
    and loadPrefs({}).values.volumeStep==2)
assert(p.save(p.defaults) and stored==nil)
local _,_,commands=assert(loadfile(root.."/modules/keys.lua"))(hs,5)
assert(commands[hs.keycodes.map["5"]]=="source-usbc" and commands[hs.keycodes.map["8"]]=="home")
assert(not commands[hs.keycodes.map["1"]])
local mousePrefs=loadPrefs({})
local mouse=mousePrefs.values
mouse.mouseFix=true
mouse.mouse3Double="ctrl+shift+left"
mouse.mouseSpeed=0
mouse.mousePrecise=false
mouse.mouse5Click="rightcmd"
assert(mousePrefs.save(mouse) and loadPrefs({}).values.mouse5Click=="rightcmd")
assert(mousePrefs.save(mouse) and loadPrefs({}).values.mouse3Double=="ctrl+shift+left")
assert(loadPrefs({}).values.mouseSpeed==0 and loadPrefs({}).values.mousePrecise==false)
mouse.mouseSpeed=3
assert(mousePrefs.save(mouse) and loadPrefs({}).values.mouseSpeed==3)
mouse.mouseSpeed=4
assert(not mousePrefs.save(mouse))
mouse.mouseSpeed=3
stored.mouseSpeed=4
assert(loadPrefs({}).values.mouseSpeed==3)
stored.mouseSpeed=nil
for _,bad in ipairs({"cmd+rightcmd","cmd+cmd+a","cmd+","cmd++ctrl","native","cmd+<html>",42}) do
    mouse.mouse3Double=bad
    assert(not mousePrefs.save(mouse))
end
assert(mousePrefs.save(mousePrefs.defaults))
local zoom=dofile(root.."/modules/finder-zoom.lua")
local scroll=hs.eventtap.event.newScrollEvent
assert(zoom.direction(hs,scroll({0,1},{"alt"},"line"),"alt")==1)
assert(not zoom.direction(hs,scroll({0,1},{"ctrl"},"line"),"alt"))
local host={}
local current=loadPrefs(host)
local nextVals={}
for k,value in pairs(current.values) do nextVals[k]=value end
nextVals.finderStep=4
nextVals.sound=false
local success,mode=current.apply(nextVals)
assert(success and mode=="live" and host.finderStep==4 and not host.sound and host.volumeStep==2)
nextVals.mouseFix=true
nextVals.volumeStep=5
local calls=0
local function applyRuntime(changed)
    calls=calls+1
    assert(changed.mouseFix and changed.dockGap and changed.mouseReverse and changed.mouse4Click and changed.volumeStep)
    assert(not changed.sound and not changed.finderStep)
    assert(host.mouseFix and host.dockGap and not host.mouseReverse and host.volumeStep==5)
end
nextVals.dockGap=true
nextVals.mouseReverse=false
nextVals.mouse4Click="cmd+c"
success,mode=current.apply(nextVals,applyRuntime)
assert(success and mode=="live" and calls==1 and loadPrefs({}).values.dockGap)
assert(current.apply(nextVals,applyRuntime) and calls==1)
nextVals.mouseReverse=true
local attempted=0
success,mode=current.apply(nextVals,function(changed)
    attempted=attempted+1
    assert(changed.mouseReverse)
    if host.mouseReverse then error("simulated tap failure") end
end)
assert(not success and mode=="runtime" and attempted==2)
assert(not host.mouseReverse and not current.values.mouseReverse and not loadPrefs({}).values.mouseReverse)
nextVals.startPage="invalid"
assert(not current.apply(nextVals,applyRuntime) and calls==1)
stored={volume=false,dockGap=true,mouseFix=true,finderStep=4}
local miniConfig={profile="mac-mini",inputWake=true}
local mini=loadPrefs(miniConfig)
assert(mini.values.mouseFix and mini.values.finderStep==4 and miniConfig.inputWake)
assert(mini.values.volume==nil and mini.values.volumeStep==nil and mini.values.dockGap==nil
    and mini.values.inputWake==nil and mini.values.lockSpeaker==nil and mini.values.autoSource==nil)
mini.values.volume=false
assert(not mini.save(mini.values))
return "PASS host-scoped preferences, grouped live updates, rollback and validation"
