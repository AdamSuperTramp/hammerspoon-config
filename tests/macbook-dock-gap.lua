local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
-- Only geometry is real. No calls to the desktop or display.
local make = dofile(root.."/modules/dock-gap.lua")
local rect = hs.geometry.rect
local full = rect(-215,-1050,1920,1050)
local gap = rect(-215,-1050,1920,980)
local function screen(name,work,all)
    return {name=function() return name end,frame=function() return work end,
        fullFrame=function() return all end,getUUID=function() return name end}
end
local air = screen("Built-in Retina Display",rect(0,29,1440,833),rect(0,0,1440,932))
local mi = screen("Mi Monitor",full,rect(-215,-1080,1920,1080))
local function watcher() return {start=function() end,stop=function() end} end
local function test(mode)
    local task, now, changes, screens = nil, 100, 0, {mi,air}
    local w = {id=function() return 1 end,pid=function() return 2 end,
        subrole=function() return "AXStandardWindow" end,isVisible=function() return true end,
        isFullScreen=function(self) return self.native end,native=mode=="native",
        frame=function(self) return self.bounds end,bounds=mode=="ordinary" and gap or full,
        newWatcher=function(self,cb) self.notify=cb; return watcher() end,
        setSize=function(_,size) assert(size==full.size); changes=changes+1 end}
    local app={pid=function() return 2 end,visibleWindows=function()
        if mode=="hung" then error("unavailable") end
        return {w} end}
    w.application=function() return app end
    local mock = {
        screen={allScreens=function() return screens end,primaryScreen=function() return air end},
        window={orderedWindows=function() return {w} end,
            _orderedwinids=function() return mode=="offspace" and {} or {1} end},
        application={watcher={new=watcher},frontmostApplication=function() end},
        uielement={watcher={elementDestroyed="destroy"}},
        caffeinate={sessionProperties=function() return {CGSSessionScreenIsLocked=mode=="locked"} end},
        eventtap={checkMouseButtons=function() return {left=mode=="drag"} end},
        timer={secondsSinceEpoch=function() return now end,doAfter=function(delay,cb)
            local t={stop=function(self) self.cancel=true end,cb=cb,delay=delay,
                setNextTrigger=function(self,d) self.delay=d end}
            task=t; return t end}}
    local send,status=make(mock,function() return mode~="usbLate" or now<100.85 or now>=108 end,function() return "No" end)
    local function tick()
        local t=task; task=nil
        if t and not t.cancel then now=now+t.delay; t.cb() end
    end
    send("layout"); tick()
    send("ready"); assert(not task, "ordinary unlock must be idle")
    if mode=="resized" then
        w.bounds=gap; w.notify(w,"resize")
        local pending=task
        for _=1,100 do w.notify(w,"resize") end
        assert(task==pending and not task.cancel and status().eligible==0)
        tick()
        assert(status().eligible==0)
    end
    if mode~="unlock" then send("close") end
    w.bounds=gap
    if mode=="native" then w.native=false end
    if mode=="chrome" or mode=="ordinary" or mode=="slow" then w.bounds=rect(-215,-1050,1920,974) end
    if mode=="otherGap" then w.bounds=rect(-215,-1050,1920,955) end
    if mode=="split" then w.bounds=rect(-215,-1050,960,980) end
    if mode=="unplug" then send("usb") end
    if mode=="delayed" or mode=="slow" or mode=="ready" then screens={air} end
    if mode=="new" then w=setmetatable({},{__index=w}) end
    if mode=="gone" then w.frame=function() error("gone") end end
    send("open"); tick()
    if mode=="delayed" then screens={air,mi}; send("layout") end
    if mode=="ready" then
        for _=1,5 do tick() end
        assert(task.delay==1)
        screens={air,mi}
        send("ready"); assert(task.delay==0); tick()
        local confirm=task
        send("ready"); assert(task==confirm and task.delay==0.10)
    end
    if mode=="moved" then w.bounds=rect(-215,-1050,1920,981) end
    if mode=="reclose" then send("close") end
    if mode=="slow" then
        for _=1,6 do tick() end
        assert(status().pending)
        screens={air,mi}
    end
    for _=1,22 do tick() end
    if mode=="chrome" then assert(status().last.elapsed<0.17) end
    assert(not task and changes==((mode=="ready" or mode=="restore" or mode=="delayed" or mode=="chrome" or mode=="slow" or mode=="usbLate") and 1 or 0),mode)
end
for _,mode in ipairs({"hung","gone","ready","offspace","chrome","slow","usbLate","otherGap","restore","delayed","ordinary","resized","native","split","unplug",
    "new","moved","unlock","drag","locked","reclose"}) do test(mode) end
return "PASS 21 Dock gap cases"
