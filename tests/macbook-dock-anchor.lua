local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
-- Fake event source, screens, timers and pointer. No real input is posted.
local make=dofile(root.."/modules/dock-anchor.lua")
local rect=hs.geometry.rect
local a,b=rect(0,0,1440,932),rect(-215,-1080,1920,1080)
local dock,locked,held,other="air",false,false,false
local function screen(name,full,id)
    return {name=function() return name end,fullFrame=function() return full end,
        frame=function() return rect(full.x,full.y,full.w,full.h-(id==dock and 70 or 0)) end}
end
local air=screen("Built-in Retina Display",a,"air")
local mi=screen("Mi Monitor",b,"mi")
local list={mi,air}
local pos={x=45,y=-150}
local original=pos
local pending,callback,enabled,posts=nil,nil,false,0
local function tick()
    local t=pending
    pending=nil
    if t and not t.cancel then t.fn() end
end
local ev={types={mouseMoved=5},properties={mouseEventDeltaY=5},
    newMouseEvent=function() return {setProperty=function(self) return self end,
        post=function() posts=posts+1 end} end}
local mock={
    mouse={absolutePosition=function(p) if p then pos=p end;return pos end},
    timer={doAfter=function(_,fn)
        pending={fn=fn,stop=function(t) t.cancel=true end}
        return pending end},
    screen={allScreens=function() return list end,primaryScreen=function() return air end},
    application={applicationsForBundleID=function() return other and {1} or {} end},
    caffeinate={sessionProperties=function() return {CGSSessionScreenIsLocked=locked} end},
    eventtap={event=ev,checkMouseButtons=function() return {left=held} end,
        checkKeyboardModifiers=function() return {} end,
        new=function(types,fn)
            assert(#types==1 and types[1]==5)
            callback=fn
            return {isEnabled=function() return enabled end,start=function() enabled=true end,
                    stop=function() enabled=false end}
        end}
}
local update,status=make(mock)
local function move(x,y,shift)
    return callback({location=function() return {x=x,y=y} end,getFlags=function() return {shift=shift} end})
end
update("layout");tick()
assert(status().active and posts==0)
assert(move(-125,-1) and move(1630,-10))
assert(not move(100,-1) and not move(1439,-5) and not move(100,931))
assert(not move(-215,-1,true) and not move(1704,-1,true))
assert(not move(-125,-11) and not move(1705,-1))
update("close"); assert(not enabled)
list={mi};update("open");assert(not enabled)
list={air};update("layout");assert(not enabled)
list={air,mi};other=true;update("layout"); assert(not enabled)
other=false;dock="mi";locked=true;update("open");tick();assert(posts==0)
locked=false;held=true;update("ready");tick();assert(posts==0)
held=false;update("ready");tick();assert(posts==1 and status().moving)
dock="air";tick();assert(pos==original and status().restored==1)
dock="mi";update("layout");tick();pos={x=66,y=-5};tick()
assert(pos.x==66 and not status().moving)
update("layout");tick();update("close");tick();assert(not enabled and pos.x==66)
update("open");for i=1,20 do tick() end
assert(not pending and not status().moving and pos.x==66)
update("stop");assert(not enabled)
return "PASS anchor edges, seam, corners, lifecycle, lock, drag, restore, interruption, timeout"
