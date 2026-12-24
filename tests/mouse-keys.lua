local root=debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local keys=dofile(root.."/core/mouse-keys.lua")
local events={}
local mock={eventtap={
    event={rawFlagMasks=hs.eventtap.event.rawFlagMasks,newKeyEvent=function(...)
        local e=hs.eventtap.event.newKeyEvent(...)
        local proxy={}
        function proxy:rawFlags(raw)
            if not raw then return e:rawFlags() end
            e:rawFlags(raw)
            return self
        end
        function proxy:post() events[#events+1]=e end
        return proxy
    end}}}
local raw=0
local send=keys.sender(mock,function(code,down,flags)
    if not code then return raw end
    mock.eventtap.event.newKeyEvent(code,down):rawFlags(flags):post()
end)
for _,k in ipairs(keys.choices()) do
    assert(keys.parse(k.value))
    send("rightalt+"..k.value)
    assert(events[1]:getKeyCode()==k.code and events[1]:rawFlags() & 0x80040==0x80040,k.name)
    assert(events[2]:getType()==hs.eventtap.event.types.keyUp)
    events={}
end
for _,bad in ipairs({"cmd+rightcmd","+a","cmd++a","alt+","k54","k127","a+b","k004","rightcmd+none"}) do
    assert(not keys.parse(bad),bad)
end
send("rightctrl+rightcmd",true)
send("rightcmd",true)
send("rightctrl+rightcmd",false)
send("rightcmd",false)
for i,code in ipairs({62,54,62,54}) do
    assert(events[i]:getKeyCode()==code and events[i]:getType()==hs.eventtap.event.types.flagsChanged)
    assert(events[i]:rawFlags() & 0x142010==({0x42000,0x142010,0x100010,0})[i])
end
assert(#events==4)
raw=0x100010
send("rightcmd")
assert(#events==4)
send("cmd")
assert(events[6]:rawFlags()==raw)
return "PASS side-specific modifiers, overlap, release and all selectable keys"
