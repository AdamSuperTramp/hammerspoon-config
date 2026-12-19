local hs, controller, runTask, note, trim, showControlError, shortcutAllowed, notify, adjustments, config = ...
local function send(request, done)
    local args = {"-B", controller .. "/usb_source.py", request.command, tostring(request.queuedAt)}
    if request.command == "volume-up" or request.command == "volume-down" then
        args[#args + 1] = tostring(config and config.volumeStep or 2)
    end
    runTask(request.command, "/opt/homebrew/bin/python3", args, 4, function(code, body)
        done(code == 0 and trim(body) == "volume=changed", "Redmi USB 音量控制失败")
    end)
end

return adjustments.volumeKeys(hs.timer.secondsSinceEpoch, note, shortcutAllowed, send, showControlError, notify)
