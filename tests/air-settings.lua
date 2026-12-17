local root = debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local stored
local env={hs={settings={
    get=function() return stored end,
    set=function(_,v) stored=v end,
    clear=function() stored=nil end,
}}}
setmetatable(env,{__index=_G})
local loadPrefs=assert(loadfile(root.."/core/air-settings.lua","t",env))
local config={autoAudio=true, finderZoom=false, controller="private"}
local p=loadPrefs(config)
assert(not p.values.finderZoom and p.values.autoAudio and not p.values.controller)
local v=p.values
v.volume=false
v.brightnessStep=15
v.finderStep=20
assert(p.save(v) and not stored.volume and stored.brightnessStep==15 and stored.autoAudio==nil)
assert(loadPrefs({}).values.finderStep==20)
v.controller="other"
assert(not p.save(v))
v.controller=nil
v.finderStep=1000
assert(not p.save(v) and not p.save({volume=true}))
stored.finderStep=1000
stored.sound=1
assert(loadPrefs({}).values.finderStep==12 and loadPrefs({}).values.sound==true)
assert(p.save(p.defaults) and stored==nil)
local _,_,commands=assert(loadfile(root.."/modules/keys.lua"))(hs,5)
assert(commands[hs.keycodes.map["5"]]=="source-usbc" and commands[hs.keycodes.map["8"]]=="home")
assert(not commands[hs.keycodes.map["1"]])
local mousePrefs=loadPrefs({})
local mouse=mousePrefs.values
mouse.mouseFix=true
mouse.mouse3Double="ctrl+shift+left"
mouse.mouseSpeed=2
assert(mousePrefs.save(mouse) and loadPrefs({}).values.mouse3Double=="ctrl+shift+left")
for _,bad in ipairs({"cmd+cmd+a","cmd+","cmd+ctrl","native","cmd+<html>",42}) do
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
assert(success and mode=="live" and host.finderStep==4 and not host.sound)
nextVals.dockGap=true
nextVals.finderStep=8
success,mode=current.apply(nextVals)
assert(success and mode=="reload" and host.finderStep==4 and loadPrefs({}).values.dockGap)
nextVals.startPage="invalid"
assert(not current.apply(nextVals))
return "PASS Air overrides, validation, defaults and source key groups"
