-- Air + Mi Monitor, Dock at the bottom. The high-frequency path only
-- reads the event and cached geometry. No file, AX, or screen queries.
return function(hs)
    local mouse, event = hs.mouse, hs.eventtap.event
    local tap, timer, edge, motion
    local blocked, restores = 0, 0

    local function screens()
        local list = hs.screen.allScreens()
        if #list ~= 2 then return end
        local air = hs.screen.primaryScreen()
        local mi = list[1] == air and list[2] or list[1]
        if air:name()=="Built-in Retina Display" and mi:name()=="Mi Monitor" then
            return air, mi
        end
    end

    local function intercept(e)
        local b = edge
        if not b then return false end
        local p = e:location()
        local x,y = p.x,p.y
        if y < b.bottom-10 or y >= b.bottom or x < b.left or x >= b.right then return false end
        -- Preserve the shared boundary and Shift hot corners.
        if b.shared and x >= b.innerLeft and x < b.innerRight then return false end
        if (x < b.left+10 or x >= b.right-10) and e:getFlags().shift then return false end
        blocked = blocked+1
        return true
    end

    local function stopMotion()
        if timer then timer:stop(); timer=nil end
        if motion then
            local m = motion
            motion = nil
            local p = mouse.absolutePosition()
            if math.abs(p.x-m.x)<2 and math.abs(p.y-m.y)<2 then
                mouse.absolutePosition(m.origin)
            end
        end
    end

    local function stop()
        edge=nil
        if tap then tap:stop(); tap=nil end
        stopMotion()
    end

    local function dockOn(s)
        return s:fullFrame().y2 - s:frame().y2 >= 16
    end

    -- Only act on positive evidence that the Dock occupies the external
    -- bottom edge. Abort if the user moves the pointer or starts a drag.
    local function restore(attempt)
        timer=nil
        local air,mi = screens()
        if not air or not edge then return stop() end
        if dockOn(air) then
            if motion then restores=restores+1 end
            return stopMotion()
        end
        if hs.caffeinate.sessionProperties().CGSSessionScreenIsLocked then return stopMotion() end
        local buttons = hs.eventtap.checkMouseButtons()
        if buttons.left or buttons.right or buttons.middle then return stopMotion() end
        if not motion then
            if not dockOn(mi) or hs.eventtap.checkKeyboardModifiers().shift then
                if attempt<3 then timer=hs.timer.doAfter(0.45,function() restore(attempt+1) end) end
                return
            end
            local f = air:fullFrame()
            motion = {origin=mouse.absolutePosition(), x=f.x+f.w/2, bottom=f.y2-1, step=0}
        else
            local p = mouse.absolutePosition()
            if math.abs(p.x-motion.x)>=2 or math.abs(p.y-motion.y)>=2 then
                motion=nil
                return
            end
        end
        local m = motion
        if m.step >= 15 then return stopMotion() end
        m.y = m.bottom - math.max(0, 30-6*m.step)
        m.step = m.step+1
        local pos = {x=m.x,y=m.y}
        mouse.absolutePosition(pos)
        event.newMouseEvent(event.types.mouseMoved,pos):setProperty(event.properties.mouseEventDeltaY,6):post()
        timer=hs.timer.doAfter(0.025,function() restore(attempt) end)
    end

    local function update(reason)
        if reason=="close" or reason=="stop" then return stop() end
        local air,mi = screens()
        if not air or #hs.application.applicationsForBundleID("bwyatt.DockAnchor")>0 then return stop() end
        local a,b = air:fullFrame(),mi:fullFrame()
        edge = {left=b.x,right=b.x2,bottom=b.y2,shared=b.y2==a.y,innerLeft=a.x,innerRight=a.x2}
        if not tap then tap=hs.eventtap.new({event.types.mouseMoved},intercept) end
        if not tap:isEnabled() then tap:start() end
        if not motion then
            if timer then timer:stop() end
            timer=hs.timer.doAfter(0.18,function() restore(1) end)
        end
    end
    local function status()
        return {active=tap~=nil and tap:isEnabled(), blocked=blocked,restored=restores, moving=motion~=nil}
    end
    return update,status
end
