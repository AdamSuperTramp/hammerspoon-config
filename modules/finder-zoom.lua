-- Mac Mouse Fix converts the wheel into magnification at the HID tap.
-- Never convert a trackpad pinch or another application's synthetic gesture.
local function direction(hs, e, modifier)
    local function matches(flags)
        if flags.cmd or flags.shift or flags.fn then return false end
        if modifier == "alt" then return flags.alt and not flags.ctrl end
        return flags.ctrl and not flags.alt
    end
    local event = hs.eventtap.event
    local p = event.properties
    local flags = e:getFlags()
    if e:getType() == event.types.gesture then
        local amount = (e:getTouchDetails() or {}).magnification
        if not amount or amount == 0 then return end
        local pid = e:getProperty(p.eventSourceUnixProcessID)
        local source = pid > 0 and hs.application.applicationForPID(pid)
        if not source or source:bundleID() ~= "com.nuebling.mac-mouse-fix.helper" then return end
        flags = hs.eventtap.checkKeyboardModifiers()
        if matches(flags) then
            return amount > 0 and 1 or -1
        end
    elseif e:getType() == event.types.scrollWheel and matches(flags)
        and e:getProperty(p.scrollWheelEventIsContinuous) == 0
        and e:getProperty(p.scrollWheelEventDeltaAxis2) == 0 then
        local delta = e:getProperty(p.scrollWheelEventDeltaAxis1)
        if delta ~= 0 then return delta > 0 and 1 or -1 end
    end
end
local function adjust(hit, window, direction)
    if not window or window.AXIdentifier ~= "FinderWindow" or not hit or hit.AXWindow ~= window then return false end
    for _ = 1, 7 do
        if not hit or hit == window then return false end
        if hit.AXIdentifier == "IconView" then break end
        hit = hit.AXParent
    end
    if not hit or hit.AXIdentifier ~= "IconView" then return false end
    local area = hit.AXParent
    local group = area and area.AXParent
    for _, child in ipairs(group and group.AXChildren or {}) do
        if child.AXIdentifier == "statusBar" then
            for _, slider in ipairs(child.AXChildren or {}) do
                if slider.AXRole == "AXSlider" then
                    local value, lo, hi = slider.AXValue, slider.AXMinValue, slider.AXMaxValue
                    if not (value and lo and hi) then return false end
                    local nextValue = math.min(hi, math.max(lo, value + direction * 6))
                    return nextValue == value or not not slider:setAttributeValue("AXValue", nextValue)
                end
            end
        end
    end
    return false
end

local root = debug.getinfo(1,"S").source:match("^@(.+)/modules/")
local function wheelStep(hs, config, step, x, y)
    local app = hs.application.frontmostApplication()
    if not app or app:bundleID() ~= "com.apple.finder" then return false end
    local window = hs.axuielement.applicationElement(app).AXFocusedWindow
    if not window then return false end
    return adjust(hs.axuielement.systemElementAtPosition(x, y), window,
        step * ((config.finderStep or 12) / 12) * (config.reverse and -1 or 1))
end
local function start(hs, config)
    config = config or {}
    local function scaled(step)
        return step * ((config.finderStep or 12) / 12) * (config.reverse and -1 or 1)
    end
    local apps, events = hs.application, hs.eventtap.event.types
    local watcher = apps.watcher
    local last, previous, lastPoint, lastWindow
    local function handle(e)
        local step = direction(hs, e, config.finderModifier)
        if not step then return false end
        local app = apps.frontmostApplication()
        if not app or app:bundleID() ~= "com.apple.finder" then return false end
        local point = e:location()
        local now = hs.timer.absoluteTime()
        local window = hs.axuielement.applicationElement(app).AXFocusedWindow
        if not window then return false end
        -- One update per burst at the same pointer location. Reversals stay immediate.
        if last and now - last < 50000000 and previous == step and window == lastWindow
            and point.x == lastPoint.x and point.y == lastPoint.y then return true end
        local hit = hs.axuielement.systemElementAtPosition(point)
        if not adjust(hit, window, scaled(step)) then return false end
        last, previous, lastPoint, lastWindow = now, step, point, window
        return true
    end
    -- Use exactly one tap. Only the compatibility path sees MMF gestures.
    local install = package.loadlib(root .. "/.state/finder-wheel.so", "luaopen_finder_wheel")
    local tap
    if install then
        tap = install(function(step, x, y)
            return wheelStep(hs, config, step, x, y)
        end, config.finderModifier == "alt")
    else
        tap = hs.eventtap.new({events.scrollWheel, events.gesture}, function(e)
            local ok, consumed = pcall(handle, e)
            return ok and consumed or false
        end)
    end
    local function activate(app)
        last, lastWindow = nil, nil
        if app and app:bundleID() == "com.apple.finder" then tap:start() else tap:stop() end
    end
    local observer = watcher.new(function(_, kind, app)
        if kind == watcher.activated then activate(app)
        elseif kind == watcher.deactivated and app and app:bundleID() == "com.apple.finder" then
            activate(nil)
        end
    end)
    observer:start()
    activate(apps.frontmostApplication())
    return {
        stop = function() observer:stop(); tap:stop() end,
        mode = install and "wheel" or "compat",
        enabled = function() return tap:isEnabled() end,
    }
end
return {wheelStep=wheelStep, start=start, adjust=adjust, direction=direction}
