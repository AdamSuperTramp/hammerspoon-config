local hs, subnet, MONITOR_DISCOVER, runTask, note, trim, showControlError, shortcutAllowed, notify = ...
local target = "^" .. subnet:gsub("%.", "%%.") .. "%.(%d%d?%d?)$"
-- Volume has its own bounded queue, so slow brightness reads never block it.
local volumeQueue = {}
local volumeBusy = false
local runNextVolumeCommand
local function finishVolume(errorMessage)
    volumeBusy = false
    if errorMessage then
        volumeQueue = {}
        showControlError(errorMessage)
    else
        runNextVolumeCommand()
    end
end

runNextVolumeCommand = function()
    if volumeBusy then return end
    local request = table.remove(volumeQueue, 1)
    if not request then return end
    if hs.timer.secondsSinceEpoch() - request.queuedAt > 0.5 then
        note(request.command, "expired")
        return runNextVolumeCommand()
    end
    if not request.initial and not shortcutAllowed(request.command) then volumeQueue = {}; return end
    volumeBusy = true
    runTask("volume-target", MONITOR_DISCOVER, {"--quick", "--require-usb", "volume-target"}, 3, function(code, ip, err)
        ip, err = trim(ip), trim(err)
        local octet = tonumber(ip:match(target) or "")
        if code ~= 0 or not octet or octet < 1 or octet > 254 then
            return finishVolume(err ~= "" and err or "无法确认显示器地址")
        end
        -- Recheck immediately before the one HTTP write, including after
        -- a cold ADB reconnect. Never send stale volume changes or retry.
        if not shortcutAllowed(request.command) or
            hs.timer.secondsSinceEpoch() - request.queuedAt > 1.5 then
            note(request.command, "stale-or-disconnected")
            volumeQueue = {}
            return finishVolume()
        end
        local key = request.command == "volume-up" and "volumeup" or "volumedown"
        local url = "http://" .. ip .. ":6095/controller?action=keyevent&keycode=" .. key
        runTask(request.command, "/usr/bin/curl", {"-q", "--noproxy", "*", "-fsS", "--max-time", "2", url}, 3,
            function(status, body)
                if status ~= 0 or not body:find('"msg":"success"', 1, true) then
                    if status == 0 then note(request.command, "http-unconfirmed") end
                    return finishVolume("Redmi 音量控制失败")
                end
                finishVolume()
                -- Release the write queue first. A missing receiver or IPC failure
                -- must never interfere with playback or replay the volume key.
                notify("volumeChanged")
            end)
    end)
end

local function runVolumeCommand(command)
    note(command, "accepted")
    -- Do not let held keys build up a long tail after release.
    if #volumeQueue >= 2 then table.remove(volumeQueue, 1) end
    -- The key handler just checked the current output. Only queued keys need another check here.
    table.insert(volumeQueue, {command = command, queuedAt = hs.timer.secondsSinceEpoch(),
        initial = not volumeBusy and #volumeQueue == 0})
    runNextVolumeCommand()
end

return runVolumeCommand
