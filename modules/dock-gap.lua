-- Loaded only on the Air. Nothing here controls display power or changes focus.
return function(hs, connected, lid)
    local activation, focus, timer, baseline, closed, deadline, confirming
    local candidates = {}
    local last = {}
    local function count()
        local n = 0
        for _ in pairs(candidates) do n=n+1 end
        return n
    end

    local function layout()
        local screens = hs.screen.allScreens()
        if #screens ~= 2 then return end
        local air = hs.screen.primaryScreen()
        local mi = screens[1] == air and screens[2] or screens[1]
        if air:name() ~= "Built-in Retina Display" or mi:name() ~= "Mi Monitor" then return end
        local work, inner = mi:frame(), air:frame()
        local dock = air:fullFrame().y2 - inner.y2
        if dock < 16 or work.y2 ~= mi:fullFrame().y2 then return end
        return {id=mi:getUUID(), work=work, dock=dock}
    end

    local function same(a,b)
        return a and b and a.id and a.id == b.id and a.work == b.work and a.dock == b.dock
    end

    local function standard(w)
        return w:isVisible() and w:subrole() == "AXStandardWindow" and w:isFullScreen() == false
    end

    local watched = {}
    local function watch(w)
        if not activation or not w then return end
        local id = w:id()
        if not id or watched[id] or w:subrole() ~= "AXStandardWindow" then return end
        local ax = hs.uielement.watcher
        local entry = {window=w, pid=w:pid()}
        local function sample()
            if watched[id] ~= entry or not same(baseline,layout()) then return end
            candidates[id] = nil
            if standard(w) and w:frame() == baseline.work then candidates[id] = entry end
        end
        entry.guard = w:newWatcher(function(_, event)
            if watched[id] ~= entry then return end
            if event == ax.elementDestroyed then
                watched[id], candidates[id] = nil, nil
                if entry.pending then entry.pending:stop() end
            elseif entry.pending then
                -- Already disqualified. Reuse one timer throughout a drag.
                entry.pending:setNextTrigger(0.18)
            elseif not candidates[id] or same(baseline,layout()) then
                -- Invalidate immediately, then coalesce drag/resize notifications.
                candidates[id] = nil
                entry.pending = hs.timer.doAfter(0.18,function()
                    entry.pending = nil
                    pcall(sample)
                end)
            end
        end)
        entry.guard:start({ax.windowMoved, ax.windowResized, ax.windowMinimized,
            ax.windowUnminimized, ax.elementDestroyed})
        watched[id] = entry
        sample()
    end

    local function follow(app)
        if focus then focus:stop(); focus=nil end
        if not app or not activation then return end
        focus = app:newWatcher(function(w) pcall(watch,w) end)
        focus:start({hs.uielement.watcher.focusedWindowChanged})
        watch(app:focusedWindow())
    end

    local function stopTracking()
        if activation then activation:stop(); activation=nil end
        if focus then focus:stop(); focus=nil end
        for _,entry in pairs(watched) do
            if entry.pending then entry.pending:stop() end
            entry.guard:stop()
        end
        watched = {}
    end

    local function track(current)
        if activation and same(current, baseline) then return end
        stopTracking()
        candidates, baseline = {}, current
        if not current or not connected() then return end
        local apps = hs.application.watcher
        activation = apps.new(function(_,event,app)
            if event == apps.activated then pcall(follow,app) end
        end)
        activation:start()
        pcall(follow,hs.application.frontmostApplication())
        for _,w in ipairs(hs.window.orderedWindows()) do pcall(watch,w) end
    end

    -- Limit AX enumeration to candidate applications. Keep the current-Space
    -- check used by orderedWindows, and fall back if its helper disappears.
    local function visibleCandidates()
        if not hs.window._orderedwinids then return hs.window.orderedWindows() end
        local visible, checked, windows = {}, {}, {}
        for _,id in ipairs(hs.window._orderedwinids()) do visible[id]=true end
        for id,c in pairs(candidates) do
            if visible[id] and not checked[c.pid] then
                checked[c.pid]=true
                local ok, list = pcall(function()
                    local app = c.window:application()
                    if app and app:pid()==c.pid then return app:visibleWindows() end
                end)
                if ok and list then
                    for _,w in ipairs(list) do
                        if visible[w:id()] then windows[#windows+1]=w end
                    end
                else
                    -- Do not keep querying an unavailable app on this wake.
                    for key,entry in pairs(candidates) do
                        if entry.pid == c.pid then candidates[key] = nil end
                    end
                end
            end
        end
        return windows
    end

    local function gaps(current, previous)
        local found, work, complete = {}, current.work, 0
        local function check(w)
            local id = w:id()
            local c = candidates[id]
            if c and c.window == w and c.pid == w:pid() and standard(w) then
                local f = w:frame()
                if not f then candidates[id]=nil; return end
                if f == work then complete=complete+1 end
                last.gap, last.dock = work.h - f.h, current.dock
                -- On this Air, 70 pt on the internal panel left 76 pt on Mi.
                local delta = last.gap - current.dock
                if f.x == work.x and f.y == work.y and f.w == work.w
                    and (math.abs(delta) <= 2 or math.abs(delta - 6) <= 2) then
                    found[id] = f
                    if previous and previous[id] == f and same(current, layout())
                        and not hs.eventtap.checkMouseButtons().left then
                        w:setSize(work.size)
                        if w:frame() == work then last.restored = last.restored+1 end
                    end
                end
            end
        end
        for _,w in ipairs(visibleCandidates()) do
            if not pcall(check,w) then
                for id,c in pairs(candidates) do
                    if c.window == w then candidates[id], found[id] = nil, nil end
                end
            end
        end
        return found, complete == count()
    end

    local function cancel()
        confirming = false
        if timer then timer:stop(); timer=nil end
    end

    local function reset()
        cancel()
        stopTracking()
        candidates, baseline, closed, deadline = {}, nil, nil, nil
    end

    local function later(delay, fn)
        cancel()
        timer = hs.timer.doAfter(delay, function()
            timer = nil
            local ok, err = pcall(fn)
            if not ok then
                reset()
                print("Dock gap check failed",err)
            end
        end)
    end

    local function settle(attempt, previous)
        local current = layout()
        -- USB can still be unavailable at the first check. Keep the snapshot
        -- until the wake deadline, even if no further screen event arrives.
        if deadline and hs.timer.secondsSinceEpoch() <= deadline then
            last.checks = last.checks+1
            if same(baseline,current) and connected() and not hs.caffeinate.sessionProperties().CGSSessionScreenIsLocked then
                if previous then
                    if lid() == "No" then gaps(current,previous) end
                else
                    local found, full = gaps(current)
                    if next(found) then
                        later(0.10,function()
                            confirming = false
                            settle(attempt,found)
                        end)
                        confirming = true
                        return
                    end
                    if full and attempt >= 5 then deadline = nil end
                end
            end
            if deadline and not previous and hs.timer.secondsSinceEpoch() < deadline then
                local delay = ({0.12,0.22,0.4,0.7})[attempt] or 1
                return later(delay,function() settle(attempt+1) end)
            end
        end
        if not current and activation then reset() end
        if not current and not deadline and #hs.screen.allScreens()==2 and attempt < 5 then
            return later(1,function() settle(attempt+1) end)
        end
        if deadline then last.elapsed = hs.timer.secondsSinceEpoch() - (deadline-12) end
        deadline = nil
        track(current)
    end

    return function(event)
        -- Wake completion and unlock can end a long backoff early. Do not
        -- restart a two-sample check or schedule work on an ordinary unlock.
        if event == "ready" then
            if deadline and not confirming then later(0,function() settle(1) end) end
            return
        end
        if event == "usb" then return reset() end
        if event == "close" then
            if deadline then reset() end
            cancel()
            last = {eligible=count(), checks=0, restored=0}
            closed = true
            return stopTracking()
        end
        if event == "open" and closed then
            closed = nil
            if next(candidates) then deadline = hs.timer.secondsSinceEpoch()+12 end
        end
        if not closed then later(deadline and 0.06 or 0.8,function() settle(1) end) end
    end, function()
        return {tracking=activation ~= nil, eligible=count(), pending=deadline ~= nil, last=last}
    end
end
