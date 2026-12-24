local root = debug.getinfo(1,"S").source:match("^@(.+)/modules/")


local keys=dofile(root.."/core/mouse-keys.lua")

-- A pending single only exists on buttons with a double binding.
local function bindings(config, after, fire)
    local buttons = {}
    local function cancel(b, field)
        if b[field] then b[field]:stop(); b[field]=nil end
    end
    for i=3,5 do
        local prefix = "mouse"..i
        local click, double, hold = config[prefix.."Click"],config[prefix.."Double"],config[prefix.."Hold"]
        if click~="native" or double~="none" or hold~="none" then
            local b = {}
            buttons[i] = b
            -- With competing gestures we only know the action after recognition.
            local mods,key=keys.parse(click)
            local direct = mods and not key and double=="none" and hold=="none"
            function b.down()
                if b.pressed then return end
                b.pressed,b.fired,b.second=true,false,b.single~=nil
                cancel(b,"single")
                if direct then
                    b.fired=true
                    -- Consume mouseDown first so its original flags don't overwrite
                    -- the modifier we post back at the HID tap.
                    b.timer=after(0.005,function()
                        b.timer=nil
                        fire(click,i,true)
                    end)
                elseif hold~="none" then
                    b.timer=after(0.25,function()
                        b.timer,b.fired=nil,true
                        if b.second then fire(click,i) end
                        fire(hold,i)
                    end)
                elseif double=="none" then
                    b.fired=true
                    fire(click,i)
                end
            end
            function b.up()
                if not b.pressed then return false end
                if direct then
                    if b.timer then fire(click,i) else fire(click,i,false) end
                end
                b.pressed=false
                cancel(b,"timer")
                if not b.fired then
                    if b.second then fire(double,i)
                    elseif double=="none" then fire(click,i)
                    else b.single=after(0.26,function() b.single=nil; fire(click,i) end) end
                end
                return true
            end
            function b.reset()
                if direct and b.pressed and not b.timer then fire(click,i,false) end
                cancel(b,"timer"); cancel(b,"single")
                b.pressed=false
            end
        end
    end
    return buttons
end

local function start(hs, config, zoom, capture, mouseWake)
    local install=assert(package.loadlib(root.."/.state/finder-wheel.so","luaopen_mouse_wheel"))
    local event=hs.eventtap.event
    local t,p=event.types,event.properties
    local marker=0x4D4F5553
    local postModifier=assert(package.loadlib(root.."/.state/finder-wheel.so","luaopen_mouse_modifier"))
    local send=keys.sender(hs,postModifier)
    local function fire(action,button,down)
        if action=="none" then return end
        if action=="ocr" then
            if capture then capture() else hs.alert.show("请先启用 OCR识别") end
        elseif action=="native" then
            local pos=hs.mouse.absolutePosition()
            for _,kind in ipairs({t.otherMouseDown,t.otherMouseUp}) do
                event.newMouseEvent(kind,pos):setProperty(p.mouseEventButtonNumber,button-1)
                    :setProperty(p.eventSourceUserData,marker):post()
            end
        else
            send(action,down)
        end
    end
    local buttons=bindings(config,hs.timer.doAfter,fire)
    local tap
    if next(buttons) then
        tap=hs.eventtap.new({t.otherMouseDown,t.otherMouseUp,t.otherMouseDragged},function(e)
            local b=buttons[e:getProperty(p.mouseEventButtonNumber)+1]
            if not b or e:getProperty(p.eventSourceUserData)==marker then return false end
            if e:getType()==t.otherMouseDown then
                -- The button is consumed here, so let the mini run its existing wake filter.
                if mouseWake then mouseWake(e) end
                b.down()
                return true
            end
            if e:getType()==t.otherMouseUp then return b.up() end
            return b.pressed or false
        end)
    end
    local wheel=install(function(step,x,y)
        return zoom.wheelStep(hs,config,step,x,y)
    end, config.finderModifier=="alt",config.mouseSpeed,config.mouseReverse,
        config.mouseHorizontal,config.mouseZoom,config.finderZoom,config.profile=="mac-mini",config.mousePrecise~=false)
    local paused, fallback
    local function stop()
        wheel:stop()
        if tap then tap:stop() end
        for _,b in pairs(buttons) do b.reset() end
        if fallback then fallback.stop(); fallback=nil end
    end
    local function switch(original)
        if original==paused then return end
        stop()
        paused=original
        if paused then
            if config.finderZoom then fallback=zoom.start(hs,config) end
        else
            wheel:start()
            if tap then tap:start() end
        end
    end
    local observe=assert(package.loadlib(root.."/.state/finder-wheel.so","luaopen_mouse_owner"))
    local observer,original=observe(switch)
    switch(original)
    return {
        setReverse=function(value) wheel:setReverse(value) end,
        setSpeed=function(value) wheel:setSpeed(value) end,
        setPrecise=function(value) wheel:setPrecise(value) end,
        status=function()
            if paused then return "original" end
            return wheel:isEnabled() and (not tap or tap:isEnabled()) and "active" or "error"
        end,
        finder=config.finderZoom and {mode="wheel", enabled=function()
            if fallback then return fallback.enabled() end
            return wheel:isEnabled()
        end} or nil,
        stop=function() observer:stop(); stop() end,
    }
end
return {start=start,bindings=bindings}
