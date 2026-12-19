local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
local now, allowed, pending, errors, signals, lastStep = 1, true, {}, 0, 0, nil
local config={volumeStep=2}
local function run(command, path, args, limit, done)
    assert(path=="/opt/homebrew/bin/python3" and args[2]=="/fake/usb_source.py")
    assert(args[3]==command and tonumber(args[4])==now)
    lastStep=tonumber(args[5])
    assert(lastStep==config.volumeStep)
    table.insert(pending, done)
end
local volume, clear = assert(loadfile(root .. "/integrations/volume.lua"))(
    {timer={secondsSinceEpoch=function() return now end}}, "/fake", run,
    function() end, function(s) return s end, function() errors=errors+1 end,
    function() return allowed end, function() signals=signals+1 end, dofile(root .. "/core/adjustments.lua"), config)
local function pair()
    volume("volume-up")
    volume("volume-down")
    assert(#pending==1)
    return table.remove(pending)
end
local done=pair()
allowed=false
done(0,"volume=changed")
assert(#pending==0 and signals==1)
allowed=true
done=pair()
now=2
done(0,"volume=changed")
assert(#pending==0 and signals==2)
done=pair()
clear()
done(0,"volume=changed")
assert(#pending==0 and signals==3)
pair()(1,"")
assert(#pending==0 and errors==1 and signals==3)
assert(lastStep==2)
config.volumeStep=3
now=10
volume("volume-up")
assert(#pending==1 and lastStep==3)
table.remove(pending)(0,"volume=changed")
assert(#pending==0)
return "PASS USB volume routing, expiry, unplug and no replay"
