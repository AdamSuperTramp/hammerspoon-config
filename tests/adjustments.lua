local root=debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local a=dofile(root.."/core/adjustments.lua")
local q={{command="home"}}
local function light(key,repeatKey,units)
    assert(a.brightness(q,"brightness-"..key,units or 1,repeatKey,1))
end
light("up")
for i=1,100 do light("up",true) end
assert(#q==2 and q[2].steps==3)
a.releaseBrightness(q,"brightness-up")
assert(q[2].steps==1)
light("down")
assert(#q==1 and q[1].command=="home")
light("up",true)
light("down")
assert(q[2].command=="brightness-down" and q[2].steps==1)
light("up",false,4)
assert(q[2].command=="brightness-up" and q[2].steps==3)
for i=1,30 do light("up",false,4) end
assert(q[2].steps==8)

local count,signals,now,done=0,0,0,nil
local function send(r,cb)
    count=count+1
    done=cb
end
local function noop() end
local press,clear,release=a.volumeKeys(function() return now end,noop,function() return true end,
    send,noop,function() signals=signals+1 end)
local up,down="volume-up","volume-down"
press(up)
press(up)
for i=1,50 do press(up,true) end
assert(count==1)
release(up)
done(true)
assert(count==2 and signals==0)
done(true)
assert(count==2 and signals==1)
press(up)
press(up,true)
press(down)
done(true)
assert(count==4)
done(false)
assert(signals==2)
press(up)
press(up)
press(down)
done(true)
assert(count==5 and signals==3)
press(up)
press(up,true)
now=0.3
done(true)
assert(count==6 and signals==4)
return "PASS repeat limits, physical taps, reversal, release, expiry and final refresh"
