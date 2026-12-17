local root = debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local zoom = dofile(root .. "/modules/finder-zoom.lua")
local adjust = zoom.adjust
local slider = {AXRole="AXSlider", AXValue=42, AXMinValue=0, AXMaxValue=112,
    setAttributeValue=function(self,key,value) self[key]=value; return self end}
local group = {AXChildren={{AXIdentifier="statusBar", AXChildren={slider}}}}
local win = {AXIdentifier="FinderWindow"}
local icon = {AXIdentifier="IconView", AXParent={AXParent=group}, AXWindow=win}
local item = {AXParent=icon, AXWindow=win}
-- Three fast reports must advance three 4px steps, including at the same point.
for i=1,3 do assert(adjust(item,win,4/12) and slider.AXValue==42+2*i) end
assert(adjust(icon,win,-1) and slider.AXValue==42)
assert(not adjust(item,{AXIdentifier="FinderWindow"},1))
assert(not adjust({AXWindow=win,AXIdentifier="Sidebar"},win,1))
icon.AXIdentifier="ListView"
assert(not adjust(item,win,1))
icon.AXIdentifier="IconView"
slider.AXValue=110
assert(adjust(item,win,1) and slider.AXValue==112)
slider.AXValue=2
assert(adjust(item,win,-1) and slider.AXValue==0)
group.AXChildren={}
assert(not adjust(item,win,1))
local ev = hs.eventtap.event
local flags = {ctrl=true}
local mock = {
    application={applicationForPID=function()
        return {bundleID=function() return "com.nuebling.mac-mouse-fix.helper" end}
    end},
    eventtap={event=ev,checkKeyboardModifiers=function() return flags end},
}
local gesture = ev.newGesture("endMagnify",0.12)
assert(zoom.direction(mock,gesture)==1 and not zoom.direction(hs,gesture))
flags.shift=true
assert(not zoom.direction(mock,gesture))
for _,mods in ipairs({{},{"ctrl","alt"},{"ctrl","cmd"},{"ctrl","shift"}}) do
    assert(not zoom.direction(hs,ev.newScrollEvent({0,1},mods,"line")))
end
assert(not zoom.direction(hs,ev.newScrollEvent({1,0},{"ctrl"},"line")))
assert(zoom.direction(hs,ev.newScrollEvent({0,-1},{"ctrl"},"line"))==-1)
if hs.fs.attributes(root .. "/.state/finder-wheel.so") then
    local install=assert(package.loadlib(root .. "/.state/finder-wheel.so","luaopen_finder_wheel"))
    local tap=install(function() error("inactive tap") end,false)
    assert(not tap:isEnabled())
    tap:stop()
end
return "PASS Finder slider, event source, modifiers and bounds"
