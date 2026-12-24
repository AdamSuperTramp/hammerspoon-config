local root, config = ...
local adjustments = dofile(root .. "/core/adjustments.lua")
local MONITOR_DISCOVER = hs.configdir .. "/redmi-discover.sh"
local showControlError, trim, showMonitorResult = assert(loadfile(root .. "/core/feedback.lua"))(hs)
local runTask, note, status = dofile(root .. "/core/monitor-guard.lua")(hs)
function redmiDiagnostics()
    return status(redmiMediaKeyTap)
end

-- Resolve lazy Hammerspoon extensions outside the first media-key callback.
-- Loading Lua bindings does not launch a task, subscribe or contact the display.
pcall(function() return hs.task.new end)
local notify = assert(loadfile(root .. "/integrations/status-trio.lua"))(hs, config.trioPrefix)
local MONITOR_AUDIO_UID = config.audioUID
local AUTO_MONITOR_AUDIO = config.autoAudio
local AUTO_SPEAKER_MODE = config.speakerMode
local AUTO_SOURCE = config.autoSource
local attachFile = config.controller .. "/../../.state/redmi-attach"
local REPAIR_DOCK_GAP = config.dockGap
local ANCHOR_DOCK = config.dockAnchor
local TRACK_LID = AUTO_SPEAKER_MODE or REPAIR_DOCK_GAP
local INTERNAL_AUDIO_UID = "BuiltInSpeakerDevice"

local displayNamePatterns = {
    "mi monitor",
    "redmi",
}

local function nameMatchesMonitor(name)
    name = string.lower(name or "")
    for _, pattern in ipairs(displayNamePatterns) do
        if string.find(name, pattern, 1, true) then
            return true
        end
    end
    return false
end

local monitorConnected = false

local function refreshMonitorConnected()
    monitorConnected = false
    for _, screen in ipairs(hs.screen.allScreens()) do
        if nameMatchesMonitor(screen:name()) then
            monitorConnected = true
            break
        end
    end
end

local function isTVAudioSelected()
    local device = hs.audiodevice.defaultOutputDevice()
    if not device then
        return false
    end

    return device:uid() == MONITOR_AUDIO_UID
end

-- HDMI can hide the Mac's video output while the USB data link stays up.
-- Query on demand, without a polling timer.
local function isMonitorUSB(device)
    return device.productName == "MiTV-MFFU1"
        and device.vendorID == 0x18d1 and device.productID == 0x4ee7
end

local function monitorUSBConnected()
    local ok, devices = pcall(hs.usb.attachedDevices)
    if not ok or not devices then return false end
    for _, device in ipairs(devices) do
        if isMonitorUSB(device) then
            return true
        end
    end
    return false
end

-- One decision per connection. Never take output away from a headset
-- or keep re-selecting the monitor after a manual change.
local audioHandled, audioTimer = false, nil
local function resetAudioSelection()
    if audioTimer then audioTimer:stop(); audioTimer = nil end
    audioHandled = false
end

local function selectMonitorAudio(attempt)
    if not AUTO_MONITOR_AUDIO or audioHandled or audioTimer then return end
    if not monitorConnected or not monitorUSBConnected() then return end
    local output = hs.audiodevice.defaultOutputDevice()
    if output and output:uid() ~= INTERNAL_AUDIO_UID then
        audioHandled = true
        return
    end
    local monitor = hs.audiodevice.findOutputByUID(MONITOR_AUDIO_UID)
    if output and monitor and monitor:name() == "Mi Monitor" then
        audioHandled = monitor:setDefaultOutputDevice()
        if audioHandled then return end
    end
    local delay = ({0.2, 0.6, 1.2, 2})[attempt]
    if delay then
        audioTimer = hs.timer.doAfter(delay, function()
            audioTimer = nil
            selectMonitorAudio(attempt + 1)
        end)
    else
        audioHandled = true
    end
end

local function shortcutAllowed(command)
    if not monitorUSBConnected() then note(command, "no-usb"); return false end
    if command:match("^source%-") or command:match("^speaker%-") then return true end
    if not monitorConnected then note(command, "no-screen"); return false end
    if command == "mute" or command == "volume-up" or command == "volume-down" then
        if not isTVAudioSelected() then note(command, "other-audio"); return false end
    end
    return true
end


-- One active request prevents duplicate discovery scans and preserves key order.
local monitorQueue = {}
local monitorBusy = false
local activeDark
local runNextMonitorCommand
redmiSpeakerEvents = {}
local function recordSpeaker(message)
    if #redmiSpeakerEvents >= 16 then table.remove(redmiSpeakerEvents, 1) end
    table.insert(redmiSpeakerEvents, os.date("%H:%M:%S ") .. message)
end

runNextMonitorCommand = function()
    if monitorBusy or #monitorQueue == 0 then return end
    local request = table.remove(monitorQueue, 1)
    local maxAge = request.command:match("^speaker%-") and 15 or 5
    if request.queuedAt and hs.timer.secondsSinceEpoch() - request.queuedAt > maxAge then
        note(request.command, "expired")
        showControlError("操作已超时，请重试")
        runNextMonitorCommand()
        return
    end
    local command = request.command
    if command == "speaker-unplug" then
        if monitorUSBConnected() then
            runNextMonitorCommand()
            return
        end
    elseif not shortcutAllowed(command) then
        monitorQueue = {}
        return
    end
    local executable, args = "/opt/homebrew/bin/python3"
    if command:match("^brightness%-") then
        args = {config.controller .. "/usb_brightness.py", command}
    elseif command == "speaker-unplug" then
        executable = MONITOR_DISCOVER
        args = {"--warmup", command, tostring(request.queuedAt)}
    elseif command:match("^speaker%-") then
        executable = MONITOR_DISCOVER
        args = {"--warmup", "--require-usb", command, tostring(request.queuedAt)}
    else
        args = {"-B", config.controller .. "/usb_source.py", command}
        if command == "mute" then table.insert(args, tostring(request.queuedAt)) end
    end
    if request.steps and request.steps > 1 then table.insert(args, tostring(request.steps)) end
    monitorBusy = true
    if command:match("^speaker%-") then activeDark = request end
    runTask(command, executable, args, 20, function(exitCode, stdOut, stdErr, reason)
        monitorBusy = false
        if command:match("^speaker%-") then
            local result = exitCode == 0 and trim(stdOut) or trim(stdErr)
            activeDark = nil
            if reason then monitorQueue = {} end
            local timing = ""
            if command == "speaker-dark" and exitCode == 0 and result=="speaker=on" then
                local preflight = stdErr:match("route=%a+ preflight=%a+ [%d.]+s") or ""
                timing = string.format(" %s confirmed=%.3fs", preflight,
                    hs.timer.secondsSinceEpoch()-request.queuedAt)
            end
            recordSpeaker(command .. " " .. result:sub(1, 160) .. timing)
            if result == "speaker=on" and request.recheck then request.recheck() end
            runNextMonitorCommand()
            return
        end
        if exitCode == 0 then
            local output = trim(stdOut)
            showMonitorResult(output)
            local moreBrightness = monitorQueue[1] and monitorQueue[1].command:match("^brightness%-")
            runNextMonitorCommand()
            if command:match("^brightness%-")
                and not moreBrightness
                and output:match("^brightness=%d+$") then
                notify("brightnessChanged")
            end
            if (command:match("^source%-") and output:match("^source="))
                or (command == "home" and output == "home=requested") then
                notify("signalChanged")
            end
            if command == "mute" and output == "mute=toggled" then notify("volumeChanged") end
        else
            -- Never execute old queued actions after an outage or ambiguous failure.
            monitorQueue = {}
            local detail = trim(stdErr)
            showControlError(detail ~= "" and detail or "Redmi ADB 控制失败")
        end
    end)
end

local function runMonitorCommand(command, repeated)
    -- Start immediately and merge only adjacent pending brightness requests.
    note(command, "accepted")
    if command:match("^brightness%-") and
        adjustments.brightness(monitorQueue, command, (config.brightnessStep or 5) // 5, repeated, hs.timer.secondsSinceEpoch()) then
        runNextMonitorCommand()
        return
    end
    if #monitorQueue >= 8 then
        note(command, "queue-full")
        showControlError("显示器操作较慢，请稍候再试")
        return
    end
    table.insert(monitorQueue, {command = command, queuedAt = hs.timer.secondsSinceEpoch()})
    runNextMonitorCommand()
end

local runVolumeCommand, clearVolumeQueue, releaseVolume = assert(loadfile(root .. "/integrations/volume.lua"))(
    hs, config.controller, runTask, note, trim, showControlError, shortcutAllowed, notify, adjustments, config)

-- A USB wake is one-way and independent of any outstanding Mi Home response.
-- Keep only the latest physical event. Retry only before any possible write.
local wakePath = config.controller .. "/usb_wake.py"
local wakeTask, lightTimer, pendingLight
local windowEvent
local function cancelLight()
    if activeDark then activeDark.recheck = nil end
    if lightTimer then lightTimer:stop(); lightTimer = nil end
    if pendingLight and pendingLight.token then os.remove(attachFile) end
    pendingLight = nil
end

local function startLight()
    local request = pendingLight
    if not request or wakeTask or lightTimer then return end
    if hs.timer.secondsSinceEpoch() - request.at >= 8 then return cancelLight() end
    local function retry()
        request.attempt = request.attempt + 1
        local delay = (request.token and {0.35, 1.2} or {0.35, 1.2, 2.5})[request.attempt]
        if not delay then
            recordSpeaker(request.reason .. " USB unavailable")
            return cancelLight()
        end
        lightTimer = hs.timer.doAfter(delay, function()
            lightTimer = nil
            startLight()
        end)
    end
    if not monitorUSBConnected() then return retry() end
    wakeTask = true
    local command, path, args = "usb-wake", wakePath, {tostring(request.at)}
    if request.token then
        command, path = "usb-attach", "/opt/homebrew/bin/python3"
        args = {"-B", config.controller .. "/usb_attach.py", request.token, AUTO_SPEAKER_MODE and "wake" or "check"}
    end
    runTask(command, path, args, 10, function(code, out, err)
        wakeTask = nil
        local result = trim(code == 0 and out or err)
        local phases = code == 0 and (err or ""):match("start=%d+ms check=%d+ms") or nil
        recordSpeaker(string.format("%s %s %.2fs%s", request.reason, result:sub(1, 80),
            hs.timer.secondsSinceEpoch() - request.at, phases and (" "..phases) or ""))
        if pendingLight ~= request then return startLight() end
        if code == 75 then return retry() end
        if request.token then
            os.remove(attachFile)
            if code == 0 and result == "source=USB-C" then notify("signalChanged") end
        end
        pendingLight = nil
        if code == 0 then windowEvent("ready") end
        -- A previous dark command can finish after a fast reopen. Recheck
        -- only if we saw an already-lit panel and sent no wake command.
        if activeDark and code == 0 and result == "awake" then
            activeDark.recheck = function()
                pendingLight = request
                startLight()
            end
        end
    end)
end

local function requestLight(reason)
    local auto = reason == "USB" and AUTO_SOURCE
    if not auto and not AUTO_SPEAKER_MODE then return end
    if not auto and pendingLight and (wakeTask or pendingLight.token) then return end
    cancelLight()
    -- A new cable/open event supersedes any queued automatic screen-off.
    for i = #monitorQueue, 1, -1 do
        if monitorQueue[i].command:match("^speaker%-") then table.remove(monitorQueue, i) end
    end
    local at = hs.timer.secondsSinceEpoch()
    local token
    if auto then
        -- A single event timestamp lets the panel, hotkeys and unplug invalidate
        -- even a running helper between its initial read and the first write.
        token = string.format("%.6f", at)
        local file = io.open(attachFile, "w")
        if not file then return recordSpeaker("USB attach state unavailable") end
        local wrote = file:write(token)
        if not file:close() or not wrote then os.remove(attachFile); return end
    end
    pendingLight = {at = at, reason = reason, attempt = 0, token = token}
    startLight()
end

local lastLid, wakeTimer
local function lidState()
    local info, ok = hs.execute("/usr/sbin/ioreg -r -n IOPMrootDomain -d 1 -w0")
    return ok and info:match('"AppleClamshellState"%s*=%s*(%a+)')
end

-- With the external panel already off there can be no layout change on close.
-- powerd records the actual lid opening even when both layout events are lost.
local function lidOpenTime()
    local latest = 0
    for _, group in pairs(hs.caffeinate.currentAssertions() or {}) do
        for _, item in pairs(group) do
            if item.AssertName == "com.apple.powermanagement.lidopen" then
                latest = math.max(latest, item.AssertStartWhen or 0, item.AssertTimeoutUpdateTime or 0)
            end
        end
    end
    return latest
end
local seenOpen = math.max(lidOpenTime(), math.floor(hs.timer.secondsSinceEpoch()))

-- Keep window handling optional and isolated from the power path.
-- Process-local AX ceiling per request, not a delay on successful calls.
if hs.axuielement and hs.axuielement.systemWideElement then
    local ok, applied = pcall(function()
        return hs.axuielement.systemWideElement():setTimeout(0.15)
    end)
    if not ok or not applied then note("windows", "ax-limit-unavailable") end
end
local repair, anchor
local function configureWindows(gapChanged,anchorChanged)
    if gapChanged then
        if repair then repair("usb") end -- cancels timers and drops tracked windows
        repair,redmiDockGapStatus=nil,nil
        if REPAIR_DOCK_GAP then
            repair,redmiDockGapStatus=dofile(root.."/modules/dock-gap.lua")(hs,monitorUSBConnected,lidState)
        end
    end
    if anchorChanged then
        if anchor then anchor("stop") end
        anchor,redmiDockAnchorStatus=nil,nil
        if ANCHOR_DOCK then
            anchor,redmiDockAnchorStatus=dofile(root.."/modules/dock-anchor.lua")(hs)
        end
    end
end
local function initializeWindows(gap,anchorEnabled)
    local ok,err=pcall(configureWindows,gap,anchorEnabled)
    if not ok then print("Dock module unavailable",err) end
end
initializeWindows(true,false)
initializeWindows(false,true)
windowEvent = function(event)
    if anchor and event ~= "usb" then
        local ok, err = pcall(anchor,event)
        if not ok then print("Dock anchor failed",err) end
    end
    if repair then
        local ok, err = pcall(repair,event)
        if not ok then print("Dock gap repair failed", err) end
    end
end

-- One session per lock. A screen wake alone can just be the login window.
local lockSession
local function restoreLockedScreen(session)
    if lockSession ~= session or not session.unlocked or not session.dark then return end
    lockSession = nil
    if not monitorUSBConnected() or lidState() ~= "No" then return end
    runTask("screen-on", "/opt/homebrew/bin/python3", {config.controller .. "/usb_source.py", "screen-on"},
        10, function(code) if code == 0 then windowEvent("ready") end end)
end

local function lockEvent(event, events)
    if not config.lockSpeaker then return end
    if event == events.screensDidLock then
        if not lockSession and monitorUSBConnected() then lockSession = {} end
        if lockSession then lockSession.unlocked = false end
        return
    end
    local session = lockSession
    if not session then return end
    if event == events.screensDidUnlock then
        session.unlocked = true
        if session.started then restoreLockedScreen(session) else lockSession = nil end
    elseif event == events.screensDidSleep and not session.started and not session.unlocked then
        if not monitorUSBConnected() or lidState() ~= "No" or activeDark or wakeTask then
            lockSession = nil
            return
        end
        session.started = true
        runTask("lock-off", "/opt/homebrew/bin/python3", {config.controller .. "/usb_source.py", "lock-off"},
            6, function(code, out)
                if lockSession ~= session then return end
                if code ~= 0 or trim(out) ~= "screen=locked" then lockSession = nil; return end
                session.dark = true
                restoreLockedScreen(session)
            end)
    end
end

local function handleScreenChange()
    local previouslyVisible = monitorConnected
    -- Launch the time-critical command before display and audio enumeration.
    local previous = lastLid
    local current = TRACK_LID and lidState()
    if current == "Yes" or current == "No" then
        lastLid = current
        if previous ~= current then recordSpeaker("closed=" .. current) end
        if previous == "No" and current == "Yes" then
            lockSession = nil
            cancelLight()
            if AUTO_SPEAKER_MODE and previouslyVisible and monitorUSBConnected() then runMonitorCommand("speaker-dark") end
            windowEvent("close")
        elseif previous == "Yes" and current == "No" then
            seenOpen = math.floor(hs.timer.secondsSinceEpoch())
            requestLight("lid")
            windowEvent("open")
        elseif current == "No" then
            windowEvent("layout")
        end
    end
    if not TRACK_LID then windowEvent("layout") end
    refreshMonitorConnected()
    if not monitorConnected then resetAudioSelection()
    elseif not previouslyVisible then selectMonitorAudio(1) end
end

handleScreenChange()
redmiScreenWatcher = hs.screen.watcher.new(handleScreenChange)
redmiScreenWatcher:start()
local attached,usbWatcher,wakeWatcher
local function configureWatchers()
    if usbWatcher then usbWatcher:stop(); usbWatcher=nil end
    if wakeWatcher then wakeWatcher:stop(); wakeWatcher=nil end
    if wakeTimer then wakeTimer:stop(); wakeTimer=nil end
    if TRACK_LID or AUTO_MONITOR_AUDIO or AUTO_SOURCE or config.lockSpeaker then
        attached = monitorUSBConnected()
        local function handleUSB(device)
            if not isMonitorUSB(device) then return end
            if device.eventType == "added" then
                if AUTO_SOURCE and attached then return end
                lockSession = nil
                attached = true
                requestLight("USB")
                if TRACK_LID then
                    -- Attaching in clamshell mode must not look like a later close.
                    lastLid = lidState() or lastLid
                end
                selectMonitorAudio(1)
                windowEvent("usb")
                if lastLid == "No" then windowEvent("layout") end
            elseif device.eventType == "removed" and attached then
                lockSession = nil
                attached = false
                resetAudioSelection()
                cancelLight()
                recordSpeaker("USB removed")
                monitorQueue = {}
                clearVolumeQueue()
                if AUTO_SPEAKER_MODE then runMonitorCommand("speaker-unplug") end
                windowEvent("usb")
            end
        end
        redmiUSBEvent = handleUSB
        usbWatcher = hs.usb.watcher.new(handleUSB)
        usbWatcher:start()
    else
        redmiUSBEvent = nil
    end
    if TRACK_LID or config.lockSpeaker then
        local function checkOpen()
            if lastLid == "Yes" then handleScreenChange() end
            local stamp = lidOpenTime()
            if stamp > seenOpen and hs.timer.secondsSinceEpoch() - stamp < 15 and lastLid ~= "Yes" then
                seenOpen = stamp
                lastLid = "No"
                if attached or monitorUSBConnected() then
                    requestLight("lid-resume")
                    windowEvent("open")
                end
            end
        end
        wakeWatcher = hs.caffeinate.watcher.new(function(event)
            local events = hs.caffeinate.watcher
            lockEvent(event, events)
            if not TRACK_LID then return end
            if event == events.systemWillSleep or event == events.screensDidSleep then
                if wakeTimer then wakeTimer:stop(); wakeTimer = nil end
                if lastLid ~= "Yes" then handleScreenChange() end
                return
            end
            if event ~= events.systemDidWake and event ~= events.screensDidWake
                and event ~= events.screensDidUnlock then return end
            checkOpen()
            if event == events.screensDidUnlock then windowEvent("ready") end
            if not wakeTimer and (lastLid == "Yes" or event == events.systemDidWake) then
                wakeTimer = hs.timer.doAfter(0.5, function()
                    wakeTimer = nil
                    checkOpen()
                end)
            end
        end)
        wakeWatcher:start()
    end
    redmiUSBWatcher,redmiWakeWatcher=usbWatcher,wakeWatcher
end
configureWatchers()

local mediaCommands, controlOnly, rawCommands = assert(loadfile(root .. "/modules/keys.lua"))(hs, config.firstKey)
function airMonitorStatus()
    return {usb=monitorUSBConnected(), screen=monitorConnected, audio=isTVAudioSelected(),
        pending=not not (monitorBusy or wakeTask or pendingLight or lightTimer or activeDark),
        lockSpeaker=not not (config.lockSpeaker and redmiWakeWatcher and redmiUSBWatcher),
        autoSource=not not (AUTO_SOURCE and redmiUSBWatcher)}
end

redmiMediaKeyTap = hs.eventtap.new(
    {
        hs.eventtap.event.types.systemDefined,
        hs.eventtap.event.types.keyDown,
        hs.eventtap.event.types.keyUp,
    },
    function(event)
        local eventType = event:getType()
        if eventType == hs.eventtap.event.types.keyUp then
            adjustments.releaseBrightness(monitorQueue, rawCommands[event:getKeyCode()])
            return false
        end

        if eventType == hs.eventtap.event.types.systemDefined then
            local key = event:systemKey()
            if key and key.down == false then adjustments.mediaRelease(key.key, monitorQueue, releaseVolume) end
            if not key or not key.down then
                return false
            end

            local command = mediaCommands[key.key]
            if command and config.volume == false then return false end
            if not command and config.brightness ~= false and controlOnly(event:getFlags(), true) then
                if key.key == "BRIGHTNESS_DOWN" then command = "brightness-down" end
                if key.key == "BRIGHTNESS_UP" then command = "brightness-up" end
            end
            if not command then return false end
            if not shortcutAllowed(command) then return false end
            if command == "mute" and key["repeat"] then return true end
            if command == "volume-up" or command == "volume-down" then
                runVolumeCommand(command, key["repeat"])
            else
                runMonitorCommand(command, key["repeat"])
            end
            return true
        end

        if eventType == hs.eventtap.event.types.keyDown then
            local flags = event:getFlags()
            if not flags.ctrl then
                return false
            end

            local keyCode = event:getKeyCode()
            local command = rawCommands[keyCode]
            if command then
                local brightness = command:match("^brightness%-")
                if brightness and config.brightness == false then return false end
                if not brightness and config.sources == false then return false end
                if not controlOnly(flags, brightness) then return false end
                if not shortcutAllowed(command) then return false end
                if not brightness
                    and event:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) == 1 then
                    return true
                end
                if not brightness and pendingLight and pendingLight.token then cancelLight() end
                runMonitorCommand(command, brightness and event:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) == 1)
                return true
            end
        end

        return false
    end
)

redmiMediaKeyTap:start()

-- Automatic input selection is Air-only and follows the existing USB watcher.
-- Do not load the old polling redmi_autosource module.

-- Reconfigure only affected bindings. A settings edit is never a lid or USB event.
return function(changed)
    if (changed.autoSource or changed.speakerMode) and pendingLight and pendingLight.token then cancelLight() end
    if changed.firstKey then
        mediaCommands,controlOnly,rawCommands=assert(loadfile(root.."/modules/keys.lua"))(hs,config.firstKey)
    end
    if changed.autoAudio then
        resetAudioSelection()
        AUTO_MONITOR_AUDIO=config.autoAudio
    end
    AUTO_SPEAKER_MODE,REPAIR_DOCK_GAP,ANCHOR_DOCK,AUTO_SOURCE=config.speakerMode,config.dockGap,config.dockAnchor,config.autoSource
    local wasTracking=TRACK_LID
    TRACK_LID=AUTO_SPEAKER_MODE or REPAIR_DOCK_GAP
    if changed.dockGap or changed.dockAnchor then
        configureWindows(changed.dockGap,changed.dockAnchor)
    end
    if changed.lockSpeaker then lockSession = nil end
    if changed.lockSpeaker or wasTracking~=TRACK_LID or changed.autoAudio or changed.autoSource then
        lastLid=TRACK_LID and lidState() or nil
        seenOpen=math.max(lidOpenTime(),math.floor(hs.timer.secondsSinceEpoch()))
        configureWatchers()
    end
    if changed.dockAnchor and anchor then anchor("layout") end
    if changed.dockGap and repair then repair(lastLid=="Yes" and "close" or "layout") end
    if changed.autoAudio and AUTO_MONITOR_AUDIO then selectMonitorAudio(1) end
end
