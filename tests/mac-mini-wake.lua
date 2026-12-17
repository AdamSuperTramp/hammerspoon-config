local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
local clock, callback, tasks, watched = 100, nil, {}, {}
local event = hs.eventtap.event
local audio,reads="Mi Monitor",0
local timers, terminated = {}, 0
local notices = {}
local mock = {
    distributednotifications={post=function(name) table.insert(notices, name) end},
    audiodevice={defaultOutputDevice=function()
        reads=reads+1
        return {name=function() return audio end,uid=function() return audio=="Mi Monitor" and "hdmi" or "other" end}
    end},
    configdir=hs.configdir, keycodes=hs.keycodes, fs=hs.fs,
    timer={secondsSinceEpoch=function() return clock end, doAfter=function(delay,cb)
        local t={stop=function(self) self.stopped=true end, fire=cb}
        timers[delay]=t
        return t
    end},
    alert={show=function() end},
    eventtap={event=event, new=function(types,cb)
        for _,v in ipairs(types) do watched[v]=true end
        callback=cb
        return {start=function() end}
    end},
    task={new=function(_,cb,args)
        return {terminate=function() terminated=terminated+1 end,start=function()
            tasks[#tasks+1]={args=args,done=cb}
            return true
        end}
    end},
}
local env={assert=assert,loadfile=loadfile,hs=mock,os=os,dofile=dofile,require=function() end, ipairs=ipairs, tostring=tostring,
    math=math, table=table, string=string}
env._G=env
assert(loadfile(root.."/profiles/mac-mini.lua","t",env))(root, {hdmiAudioUID="hdmi",trioPrefix="test.",audioUID="test", subnet="192.0.2", controller="/fake", autoAudio=true, speakerMode=true, dockGap=true, dockAnchor=true, inputWake=true})
local function press(kind,pid,repeatKey,state,ctrlKey,flags)
    return callback({
        getType=function() return event.types[kind] end,
        getKeyCode=function() return hs.keycodes.map[ctrlKey or "a"] end,
        getFlags=function() return flags or {ctrl=ctrlKey~=nil} end,
        getProperty=function(_,p)
            if p==event.properties.eventSourceUnixProcessID then return pid or 0 end
            if p==event.properties.eventSourceStateID then return state or 0 end
            return repeatKey or 0
        end,
    })
end
assert(not watched[event.types.mouseMoved] and not watched[event.types.scrollWheel])
assert(not press("keyDown",42,0,0,"escape"), "Control-Escape must pass through")
press("keyDown",42);press("keyDown",0,1);assert(#tasks==0)
for i,kind in ipairs({"keyDown","leftMouseDown","rightMouseDown","otherMouseDown"}) do
    clock=clock+3
    assert(watched[event.types[kind]] and not press(kind))
    assert(#tasks==i and tasks[i].args[2]=="mini-input-wake")
    press(kind);tasks[i].done(0,"already-awake","");press(kind)
    assert(#tasks==i)
end
-- Keyboard arriving less than 2 s after a click must still be handled.
clock=clock+0.25
assert(not press("keyDown",42,0,1))
assert(#tasks==5 and env.redmiInputWakeFilter=="keyboard-accepted")
tasks[5].done(0,"woke-hdmi1\n","")
assert(env.redmiInputWakeResult.status=="woke-hdmi1")
clock=clock+3
press("leftMouseDown")
press("keyDown")
assert(#tasks==6 and env.redmiInputWakeFilter=="keyboard-queued")
tasks[6].done(0,"already-awake","")
assert(#tasks==7 and env.redmiInputWakeFilter=="keyboard-accepted")
press("rightMouseDown")
tasks[7].done(0,"woke-hdmi1","")
assert(#tasks==7)
-- Alternating input cannot bypass the two independent burst limits.
for i=1,20 do
    clock=clock+0.05
    press("keyDown")
    press("leftMouseDown")
end
assert(#tasks==7)
local function media(name,ctrl,flags)
    return callback({
        getType=function() return event.types.systemDefined end,
        systemKey=function() return {down=true,key=name} end,
        getFlags=function() return flags or {ctrl=ctrl} end,
    })
end
assert(not media("PLAY") and reads==0)
assert(media("SOUND_UP") and reads==1 and tasks[8].args[2]=="volume-up")
assert(media("SOUND_DOWN") and reads==2)
audio="Xiaomi Headphones"
tasks[8].done(0,"","")
assert(#notices==1 and notices[1]=="test.volumeChanged")
assert(reads==3 and #tasks==8 and not media("MUTE"))
assert(media("BRIGHTNESS_UP",true) and tasks[9].args[2]=="brightness-up")
assert(media("BRIGHTNESS_UP",true) and #tasks==9)
timers[20].fire()
assert(terminated==1 and #tasks==9)
assert(media("BRIGHTNESS_DOWN",true) and #tasks==10)
tasks[9].done(0,"","")
assert(not timers[20].stopped and #tasks==10)
tasks[10].done(0,"","")
assert(timers[20].stopped)
for _, modifier in ipairs({"shift","alt","cmd"}) do
    local flags={ctrl=true,[modifier]=true}
    for _, code in ipairs({"1","2","3","4","f1","f2"}) do
        assert(not press("keyDown",0,0,0,code,flags))
    end
    assert(not media("BRIGHTNESS_UP",true,flags) and not media("BRIGHTNESS_DOWN",true,flags))
end
assert(not press("keyDown",0,0,0,"4",{ctrl=true,fn=true}) and #tasks==10)
assert(press("keyDown",0,0,0,"4") and tasks[11].args[2]=="home")
assert(press("keyDown",0,1,0,"4"))
tasks[11].done(0,"home=requested","")
assert(#tasks==11)
return "PASS keys, mouse buttons, no movement/scroll, synthetic, repeats, coalescing"
