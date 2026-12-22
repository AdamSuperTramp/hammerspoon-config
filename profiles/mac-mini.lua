local root, config = ...
local adjustments = dofile(root .. "/core/adjustments.lua")
local MONITOR_DISCOVER = hs.configdir .. "/redmi-discover.sh"
local showControlError, trim, showMonitorResult = assert(loadfile(root .. "/core/feedback.lua"))(hs)
local runTask, note, status = dofile(root .. "/core/monitor-guard.lua")(hs)
function redmiDiagnostics()
    return status(redmiMediaKeyTap)
end

local notify = assert(loadfile(root .. "/integrations/status-trio.lua"))(hs, config.trioPrefix)
local AUTO_INPUT_WAKE = config.inputWake
local displayNamePatterns = {
    "mi monitor",
    "redmi",
    "g pro",
    "xiaomi",
}

local function isTVAudioSelected()
    local device = hs.audiodevice.defaultOutputDevice()
    if not device then
        return false
    end

    if config.hdmiAudioUID then return device:uid() == config.hdmiAudioUID end
    local name = string.lower(device:name() or "")
    for _, pattern in ipairs(displayNamePatterns) do
        if string.find(name, pattern, 1, true) then
            return true
        end
    end
    return false
end


-- One active request prevents duplicate discovery scans and preserves key order.
local monitorQueue = {}
local monitorBusy = false
local runNextMonitorCommand

runNextMonitorCommand = function()
    if monitorBusy or #monitorQueue == 0 then return end
    local request = table.remove(monitorQueue, 1)
    if request.queuedAt and hs.timer.secondsSinceEpoch() - request.queuedAt > 5 then
        note(request.command, "expired")
        showControlError("操作已超时，请重试")
        runNextMonitorCommand()
        return
    end
    local command = request.command
    local executable, args = MONITOR_DISCOVER, {"--quick", command}
    if command:match("^brightness%-") then
        -- Use the same paired LAN helper as the mini panel. Never select USB on mini.
        local controller = hs.fs.pathToAbsolute(hs.configdir .. "/redmi_monitor.py")
        local helper = controller and controller:gsub("redmi_monitor%.py$", "usb_brightness.py")
        if helper and helper ~= controller and hs.fs.attributes(helper, "mode") == "file" then
            executable, args = "/opt/homebrew/bin/python3", {helper, "--lan", command}
        end
    end
    if request.steps and request.steps > 1 then table.insert(args, tostring(request.steps)) end
    monitorBusy = true
    runTask(command, executable, args, 20, function(exitCode, stdOut, stdErr)
        monitorBusy = false
        if exitCode == 0 then
            local result = trim(stdOut)
            showMonitorResult(result)
            if result:match("brightness=%d+") and
                not (monitorQueue[1] and monitorQueue[1].command:match("^brightness%-")) then
                notify("brightnessChanged")
            end
            if command == "mute" and result == "mute=toggled" then notify("volumeChanged") end
            runNextMonitorCommand()
        else
            -- Never execute old queued actions after an outage or ambiguous failure.
            monitorQueue = {}
            local detail = trim(stdErr)
            showControlError(detail ~= "" and detail or "Redmi ADB 控制失败")
        end
    end)
end

local function runMonitorCommand(command, repeated)
    note(command, "accepted")
    if command:match("^brightness%-") and
        adjustments.brightness(monitorQueue, command, 1, repeated, hs.timer.secondsSinceEpoch()) then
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

-- Volume has its own bounded queue, so slow brightness reads never block it.
local function sendVolume(request, done)
    local args = {"--quick", request.command, tostring(request.queuedAt)}
    runTask(request.command, MONITOR_DISCOVER, args, 6, function(code, out, err)
        if code == 0 and trim(out) == "volume=expired" then return done(false) end
        local detail = trim(err)
        done(code == 0 and trim(out) == "volume=changed", detail ~= "" and detail or "Redmi 音量控制失败")
    end)
end
local runVolumeCommand, _, releaseVolume = adjustments.volumeKeys(
    hs.timer.secondsSinceEpoch, note, isTVAudioSelected, sendVolume, showControlError, notify)

-- Passive wake trigger: no typing history or mouse coordinates. Only the
-- first physical press of an input burst requests a local, read-only check.
local wakeTask, pendingPress
local lastPress = {}
local function startInputWake(kind, now)
    redmiInputWakeFilter = kind .. "-accepted"
    wakeTask = true
    local args = {"--warmup", "mini-input-wake", tostring(now)}
    runTask("mini-input-wake", MONITOR_DISCOVER, args, 12, function(code, out, err, reason)
        wakeTask = nil
        redmiInputWakeResult = {
            kind = kind,
            status = reason or code == 0 and trim(out) or "check-failed",
            ms = math.floor((hs.timer.secondsSinceEpoch() - now) * 1000),
        }
        local pending = pendingPress
        pendingPress = nil
        if not reason and pending and redmiInputWakeResult.status ~= "woke-hdmi1"
            and hs.timer.secondsSinceEpoch() - pending.time < 5 then
            startInputWake(pending.kind, pending.time)
        end
    end)
end

local function requestInputWake(event)
    if not AUTO_INPUT_WAKE then return end
    local props = hs.eventtap.event.properties
    local isKey = event:getType() == hs.eventtap.event.types.keyDown
    local kind = isKey and "keyboard" or "mouse"
    -- Only accept physical HID events (pid 0). Remote tools can post with
    -- kCGEventSourceStateHIDSystemState (stateID 1) while still carrying their PID.
    if event:getProperty(props.eventSourceUnixProcessID) ~= 0 then
        redmiInputWakeFilter = kind .. "-software"
        return
    end
    if isKey and event:getProperty(props.keyboardEventAutorepeat) == 1 then return end
    local now = hs.timer.secondsSinceEpoch()
    local previous = lastPress[kind]
    lastPress[kind] = now
    if previous and now >= previous and now - previous < 2 then return end
    if wakeTask then
        -- Keep only one fresh press, never the event or its key code.
        pendingPress = {kind=kind, time=now}
        redmiInputWakeFilter = kind .. "-queued"
        return
    end
    startInputWake(kind, now)
end

local mediaCommands, controlOnly, rawCommands = assert(loadfile(root .. "/modules/keys.lua"))(hs)

redmiMediaKeyTap = hs.eventtap.new(
    {
        hs.eventtap.event.types.systemDefined,
        hs.eventtap.event.types.keyDown,
        hs.eventtap.event.types.keyUp,
        hs.eventtap.event.types.leftMouseDown,
        hs.eventtap.event.types.rightMouseDown,
        hs.eventtap.event.types.otherMouseDown,
    },
    function(event)
        local eventType = event:getType()
        if eventType == hs.eventtap.event.types.keyUp then
            adjustments.releaseBrightness(monitorQueue, rawCommands[event:getKeyCode()])
            return false
        end

        if eventType ~= hs.eventtap.event.types.systemDefined
            and eventType ~= hs.eventtap.event.types.keyDown then
            requestInputWake(event)
            return false
        end
        if eventType == hs.eventtap.event.types.systemDefined then
            local key = event:systemKey()
            if key and key.down == false then adjustments.mediaRelease(key.key, monitorQueue, releaseVolume) end
            if not key or not key.down then
                return false
            end

            local command = mediaCommands[key.key]
            if command then
                if not isTVAudioSelected() then note(command, "other-audio"); return false end
                if command == "mute" then runMonitorCommand(command)
                else runVolumeCommand(command, key["repeat"]) end
                return true
            end

            local flags = event:getFlags()
            if controlOnly(flags, true) and key.key == "BRIGHTNESS_DOWN" then
                runMonitorCommand("brightness-down", key["repeat"])
                return true
            end
            if controlOnly(flags, true) and key.key == "BRIGHTNESS_UP" then
                runMonitorCommand("brightness-up", key["repeat"])
                return true
            end

            return false
        end

        if eventType == hs.eventtap.event.types.keyDown then
            local flags = event:getFlags()

            if not flags.ctrl then
                requestInputWake(event)
                return false
            end

            local command = rawCommands[event:getKeyCode()]
            if command then
                local brightness = command:match("^brightness%-")
                if not controlOnly(flags, brightness) then return false end
                if not brightness
                    and event:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) == 1 then
                    return true
                end
                runMonitorCommand(command, brightness and event:getProperty(hs.eventtap.event.properties.keyboardEventAutorepeat) == 1)
                return true
            end
            requestInputWake(event)
        end

        return false
    end
)

redmiMediaKeyTap:start()
hs.alert.show("Redmi 控制快捷键已启用", 1)

return {
    mouseWake = requestInputWake,
    status = function()
        return {
            audio = isTVAudioSelected(),
            pending = monitorBusy or wakeTask ~= nil,
            wake = not not AUTO_INPUT_WAKE,
        }
    end,
}
