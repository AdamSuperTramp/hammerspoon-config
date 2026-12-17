local hs, controller, runTask, note, trim, showControlError, shortcutAllowed, notify = ...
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
    local args = {"-B", controller .. "/usb_source.py", request.command, tostring(request.queuedAt)}
    runTask(request.command, "/opt/homebrew/bin/python3", args, 4, function(code, body)
        if code ~= 0 or trim(body) ~= "volume=changed" then
            return finishVolume("Redmi USB 音量控制失败")
        end
        finishVolume()
        notify("volumeChanged")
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

return runVolumeCommand, function() volumeQueue = {} end
