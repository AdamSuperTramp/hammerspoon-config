local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
-- All events, tasks and timers are fake. Never change an attached device.
local now, stamp, lid, usb, external = 100, 99, "No", true, false
local screen, cable, event, tap
local selected, switches = "Headphones", 0
local tasks, timers = {}, {}
local function watcher()
    return {start=function() end, stop=function(self) self.stopped=true end}
end
local events = {systemDidWake=0, systemWillSleep=1, screensDidSleep=3, screensDidWake=4,
    screensDidLock=10, screensDidUnlock=11, new=function(cb) event=cb; return watcher() end}
local target = {productName="MiTV-MFFU1", vendorID=6353, productID=20199}
local signals, ipcUnavailable = {}, false
local mock = {
    distributednotifications={post=function(name,sender,...)
        if ipcUnavailable then error("IPC unavailable") end
        signals[#signals+1]={name,sender,select("#",...)}
    end},
    configdir=hs.configdir, keycodes=hs.keycodes,
    screen={allScreens=function() return {{name=function() return external and "Mi Monitor" or "Air" end}} end,
            watcher={new=function(cb) screen=cb; return watcher() end}},
    execute=function() return '"AppleClamshellState" = '..lid, true end,
    usb={attachedDevices=function() return usb and {target} or {} end,
         watcher={new=function(cb) cable=cb; return watcher() end}},
    caffeinate={watcher=events, currentAssertions=function()
        return {{ {AssertName="com.apple.powermanagement.lidopen", AssertStartWhen=stamp} }}
    end},
    timer={secondsSinceEpoch=function() return now end, doAfter=function(delay,cb)
        local timer=watcher()
        timer.fire=function() if not timer.stopped then cb() end end
        timers[delay]=timer
        return timer
    end},
    audiodevice={
        defaultOutputDevice=function() return {uid=function() return selected end} end,
        findOutputByUID=function(uid)
            return {name=function() return "Mi Monitor" end, setDefaultOutputDevice=function()
                switches=switches+1; selected=uid; return true
            end}
        end,
    },
    alert={show=function() end}, eventtap={event=hs.eventtap.event,new=function(_,cb) tap=cb;return watcher() end},
    task={new=function(path,cb,args)
        local t=watcher()
        t.start=function()
            local name=path:match("usb_wake.py$") and "wake" or args[2]=="--require-usb" and args[3] or args[2]
            tasks[#tasks+1]={name=name,done=cb,args=args,path=path}
            return true
        end
        return t
    end},
}
local env=setmetatable({hs=mock},{__index=_G})
assert(loadfile(root.."/profiles/macbook.lua","t",env))(root, {trioPrefix="org.example.panel.", audioUID="test", subnet="192.0.2", controller="/fake", autoAudio=true, speakerMode=true, dockGap=true, dockAnchor=true, inputWake=true})
assert(env.redmiDockGapStatus and timers[0.8])
timers[0.8].fire()
assert(not env.redmiDockGapStatus().tracking)
local function attach(value)
    usb=value
    target.eventType=value and "added" or "removed"
    cable(target)
end
local function expect(n,name)
    assert(#tasks==n and (not name or tasks[n].name==name), "expected "..n.." "..tostring(name).." got "..hs.inspect(tasks))
end
event(0); event(11); screen(); cable({productName="other",eventType="added"}); expect(0)
-- Remote has already darkened the display. No close or layout callback.
now=120; stamp=120; event(0); event(4); event(11); expect(1,"wake")
tasks[1].done(0,"woke",""); timers[0.5].fire(); event(11); expect(1)
-- Sleep notification alone catches a close. No external panel is needed.
lid="Yes"; event(1); now=125; lid="No"; event(4); expect(2,"wake")
tasks[2].done(0,"awake","")
-- Closed-lid plug-in, delayed ADB, and an uncertain result.
lid="Yes"; screen(); attach(true); expect(3,"wake")
tasks[3].done(75,"","not ready"); timers[0.35].fire(); expect(4,"wake")
tasks[4].done(1,"","unknown"); assert(not timers[1.2])
-- A slow cloud response must not block a subsequent USB wake.
attach(false); expect(5,"speaker-unplug"); attach(true); expect(6,"wake")
tasks[5].done(0,"speaker=usb-present",""); tasks[6].done(0,"awake","")
lid="No"; screen(); expect(7,"wake"); tasks[7].done(0,"awake","")
external=true; screen(); lid="Yes"; screen(); expect(8,"speaker-dark")
lid="No"; screen(); attach(true); expect(9,"wake")
tasks[9].done(0,"woke",""); tasks[8].done(0,"speaker=on",""); expect(9)
-- Replug while the first wake is still running must preserve the newer request.
attach(true); expect(10,"wake"); attach(false); expect(11,"speaker-unplug"); attach(true)
tasks[10].done(75,"","USB lost"); expect(12,"wake"); tasks[12].done(0,"awake","")
tasks[11].done(0,"speaker=usb-present","")
now=130; event(0); stamp=130; timers[0.5].fire(); expect(13,"wake")
tasks[13].done(0,"awake","")
attach(false); expect(14,"speaker-unplug"); attach(true); expect(15,"wake")
tasks[15].done(0,"awake","start=40ms check=250ms"); assert(env.redmiSpeakerEvents[#env.redmiSpeakerEvents]:find("check=250ms")); tasks[14].done(0,"speaker=on",""); expect(16,"wake")
tasks[16].done(0,"woke","")
assert(switches==0, "headphones must be preserved")
local function key(name, flags, repeated)
    return tap({
        getType=function() return hs.eventtap.event.types.systemDefined end,
        systemKey=function() return {key=name,down=true,["repeat"]=repeated} end,
        getFlags=function() return flags or {} end,
    })
end
assert(not key("SOUND_UP"))
selected="BuiltInSpeakerDevice"
external=false; screen(); external=true; screen()
assert(switches==1)
assert(not timers[0.3], "screen attach must not start an ADB warmup")
assert(key("SOUND_UP"))
assert(tasks[17].args[3]=="volume-up")
-- An unplugged USB write must not be retried.
attach(false)
tasks[17].done(1,"","disconnected")
expect(18,"speaker-unplug")
assert(not key("SOUND_UP") and not key("MUTE"))
-- An assertion that arrived after unplugging must not arm USB retries.
local oldRetry=timers[0.35]
now=145; stamp=145; event(11)
assert(timers[0.35]==oldRetry)
expect(18,"speaker-unplug")
assert(#signals==0, "no notification on unplug, unavailable output or failed guard")
attach(true)
tasks[#tasks].done(0,"awake","")
local function volume(keyName, code, body)
    assert(key(keyName))
    local write=tasks[#tasks]
    assert(write.path=="/opt/homebrew/bin/python3" and write.args[2]=="/fake/usb_source.py")
    assert(write.args[3]==(keyName=="SOUND_UP" and "volume-up" or "volume-down"))
    assert(tonumber(write.args[4])==now)
    assert(write.args[5]=="2")
    write.done(code,body,"")
    write.done(code,body,"")
end
volume("SOUND_UP",0,'{"msg":"failed"}')
volume("SOUND_DOWN",28,"")
assert(#signals==0)
volume("SOUND_DOWN",0,'volume=changed')
assert(#signals==1 and signals[1][1]=="org.example.panel.volumeChanged"
    and signals[1][2]=="org.hammerspoon.Hammerspoon" and signals[1][3]==0)
ipcUnavailable=true
volume("SOUND_UP",0,'volume=changed')
ipcUnavailable=false
volume("SOUND_UP",0,'volume=changed')
assert(#signals==2, "failed IPC must not stall volume queue")
tasks[18].done(0,"speaker=usb-present","")
local beforeMute=#tasks
assert(key("MUTE",nil,true) and #tasks==beforeMute)
assert(key("MUTE"))
assert(tasks[#tasks].args[2]=="/fake/usb_source.py" and tasks[#tasks].args[3]=="mute")
tasks[#tasks].done(0,"mute=toggled","")
assert(#signals==3, "confirmed F10 must refresh Status Trio")
assert(key("MUTE"))
tasks[#tasks].done(1,"","failed")
assert(#signals==3, "failed F10 must not publish")
local function raw(code, repeatKey, flags)
    return tap({
        getType=function() return hs.eventtap.event.types.keyDown end,
        getFlags=function() return flags or {ctrl=true} end,
        getKeyCode=function() return hs.keycodes.map[code] end,
        getProperty=function() return repeatKey and 1 or 0 end,
    })
end
assert(not raw("escape", false), "Control-Escape must pass through")
assert(raw("f2", false))
local first=tasks[#tasks]
assert(first.args[1]:match("usb_brightness.py$") and first.args[2]=="brightness-up")
assert(raw("f2", true) and raw("f2", true))
first.done(0,"brightness=35","")
assert(#signals==3, "skip intermediate refresh while a second write waits")
assert(tasks[#tasks].args[2]=="brightness-up" and tasks[#tasks].args[3]=="2")
tasks[#tasks].done(0,"brightness=45","")
assert(#signals==4 and signals[4][1]=="org.example.panel.brightnessChanged"
    and signals[4][2]=="org.hammerspoon.Hammerspoon" and signals[4][3]==0)
assert(raw("f1", false))
tasks[#tasks].done(1,"","failed")
assert(#signals==4)
assert(raw("f2", false))
local started = #tasks
assert(raw("f1", false) and raw("f2", false))
tasks[started].done(0,"brightness=40","")
assert(#tasks == started, "opposite pending keys must cancel")
local count=#tasks
for _, modifier in ipairs({"shift","alt","cmd"}) do
    local flags={ctrl=true,[modifier]=true}
    for _, code in ipairs({"1","2","3","4","f1","f2"}) do
        assert(not raw(code,false,flags))
    end
    assert(not key("BRIGHTNESS_UP",flags) and not key("BRIGHTNESS_DOWN",flags))
end
assert(not raw("4",false,{ctrl=true,fn=true}) and #tasks==count)
assert(raw("1", true) and #tasks==count, "source repeats must stay suppressed")
assert(raw("4",false) and tasks[#tasks].args[2]=="/fake/usb_source.py" and tasks[#tasks].args[3]=="home")
local previousSignals = #signals
tasks[#tasks].done(0,"home=requested","")
assert(#signals == previousSignals + 1 and signals[#signals][1] == "org.example.panel.signalChanged")
assert(raw("2",false))
tasks[#tasks].done(0,"source=HDMI 1","")
assert(#signals == previousSignals + 2 and signals[#signals][1] == "org.example.panel.signalChanged")
assert(raw("3",false))
tasks[#tasks].done(1,"","failed")
assert(#signals == previousSignals + 2)
assert(key("BRIGHTNESS_UP",{ctrl=true,fn=true}) and tasks[#tasks].args[2]=="brightness-up")
tasks[#tasks].done(0,"brightness=45","")
local before=#tasks
local disabled={trioPrefix="org.example.panel.", audioUID="test", subnet="192.0.2", controller="/fake", dockGap=true,
    sources=false, volume=false, brightness=false, speakerMode=false, brightnessStep=15}
local apply=assert(loadfile(root.."/profiles/macbook.lua","t",env))(root,disabled)
assert(not raw("1") and not raw("f2") and not key("BRIGHTNESS_UP",{ctrl=true}))
assert(not key("SOUND_UP") and not key("MUTE"))
lid="Yes"; screen(); lid="No"; screen()
assert(#tasks==before,"window tracking must not send power commands")
local oldUSB,oldWake=env.redmiUSBWatcher,env.redmiWakeWatcher
disabled.dockGap=false
disabled.firstKey=5
disabled.sources=true
apply({dockGap=true,firstKey=true,sources=true})
assert(oldUSB.stopped and oldWake.stopped and not rawget(env,"redmiUSBWatcher") and not rawget(env,"redmiWakeWatcher"))
assert(not raw("1") and raw("5",true) and #tasks==before)
disabled.speakerMode=true
apply({speakerMode=true})
assert(env.redmiUSBWatcher and env.redmiWakeWatcher and #tasks==before)
disabled.brightness=true
assert(raw("f2") and tasks[#tasks].args[3]=="3")
tasks[#tasks].done(0,"brightness=40","")

-- Auto USB-C source is only wired into the existing USB added event.
disabled.autoSource=true
apply({autoSource=true})
disabled.speakerMode=false
apply({speakerMode=false})
assert(env.redmiUSBEvent and env.redmiUSBWatcher)
local marker
env.io={open=function(path)
    assert(path=="/fake/../../.state/redmi-attach")
    return {write=function(_,token) marker=token; return true end,close=function() return true end}
end}
env.os=setmetatable({remove=function() marker=nil end},{__index=os})
local autoStart=#tasks
attach(true); expect(autoStart) -- already attached on reload
attach(false); attach(true); attach(true)
expect(autoStart+1)
assert(tasks[#tasks].args[2]=="/fake/usb_attach.py" and tasks[#tasks].args[4]=="check" and marker)
local autoSignals=#signals
tasks[#tasks].done(0,"unchanged=usbc","")
assert(#signals==autoSignals and not marker)
attach(true); expect(autoStart+1)
attach(false); attach(true)
tasks[#tasks].done(75,"",""); timers[0.35].fire()
tasks[#tasks].done(75,"",""); timers[1.2].fire()
tasks[#tasks].done(75,"","")
expect(autoStart+4); assert(not marker)
attach(false); attach(true)
tasks[#tasks].done(75,"",""); attach(false); timers[0.35].fire()
expect(autoStart+5); assert(not marker)
disabled.speakerMode=true
apply({speakerMode=true})
attach(true); expect(autoStart+6)
assert(tasks[#tasks].args[4]=="wake")
tasks[#tasks].done(0,"source=USB-C","")
assert(#signals==autoSignals+1 and signals[#signals][1]=="org.example.panel.signalChanged")
attach(false); tasks[#tasks].done(0,"speaker=on","")
attach(true)
local running=tasks[#tasks]
assert(marker and raw("6",false) and not marker)
running.done(0,"source=USB-C","")
assert(#signals==autoSignals+1)
tasks[#tasks].done(0,"source=HDMI 1","")
disabled.speakerMode=false
apply({speakerMode=true})
disabled.autoSource=false
apply({autoSource=true})
assert(not rawget(env,"redmiUSBWatcher") and not rawget(env,"redmiUSBEvent"))
local autoStopped=#tasks
attach(false); attach(true)
assert(#tasks==autoStopped, "disabled auto source must not react to USB")
disabled.lockSpeaker=true
apply({lockSpeaker=true})
local base=#tasks
event(3); event(10); event(11); event(3); expect(base)
event(10); event(3); event(3); expect(base+1,"lock-off")
tasks[#tasks].done(0,"screen=locked","")
event(4); expect(base+1)
event(11); event(11); expect(base+2,"screen-on")
tasks[#tasks].done(0,"screen=requested","")
event(10); event(3); event(11); expect(base+3,"lock-off")
tasks[#tasks].done(0,"screen=locked",""); expect(base+4,"screen-on")
tasks[#tasks].done(0,"screen=requested","")
event(10); event(3); tasks[#tasks].done(1,"",""); event(11); expect(base+5)
event(10); event(3); attach(false); attach(true)
tasks[#tasks].done(0,"screen=locked",""); event(11); expect(base+6)
lid="Yes"; event(10); event(3); event(11); expect(base+6)
return "PASS confirmed volume notifications, audio routing, USB volume guards, lid, missed close, delayed assertion, closed USB, coalescing, fast replug, dark in flight, bounded retries, auto source"
