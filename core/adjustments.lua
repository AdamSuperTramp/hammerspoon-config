-- Only pending work is editable. Never cancel or replay an in-flight device write.
local M = {}
local function isBrightness(item)
    return item and item.command:match("^brightness%-")
end

function M.brightness(queue, command, units, repeated, now)
    local last = queue[#queue]
    if not isBrightness(last) then
        if #queue >= 8 then return false end
        last = {command=command, taps=0, held=0}
        queue[#queue+1] = last
    end
    if last.command ~= command then
        last.held = 0
        if not repeated then last.taps = last.taps - units end
        if last.taps < 0 then last.command, last.taps = command, -last.taps end
        if last.taps == 0 then table.remove(queue); return true end
    elseif repeated then
        -- Keep rapid autorepeat from jumping 40 points during one slow read.
        last.held = math.min(last.held + units, math.max(2, units), 8 - last.taps)
    else
        last.taps = math.min(last.taps + units, 8)
        last.held = 0
    end
    last.steps = last.taps + last.held
    last.queuedAt = now
    return true
end

function M.releaseBrightness(queue, command)
    if not command or not command:match("^brightness%-") then return end
    for i=#queue,1,-1 do
        local item = queue[i]
        if item.command == command and item.held > 0 then
            item.held, item.steps = 0, item.taps
            if item.steps == 0 then table.remove(queue, i) end
        end
    end
end

-- Keep physical taps distinct from the OS repeat stream. Only taps survive release.
local function queueVolume(queue, command, repeated, now, initial)
    local last = queue[#queue]
    if last and last.held then table.remove(queue); last = queue[#queue] end
    if last and last.command ~= command then
        if not repeated then table.remove(queue) end
        return
    end
    if #queue >= 2 then
        if repeated then return end
        table.remove(queue, 1)
    end
    queue[#queue+1] = {command=command, queuedAt=now, held=repeated, initial=initial}
end

local function releaseVolume(queue, command)
    local last = queue[#queue]
    if last and last.held and last.command == command then table.remove(queue) end
end

-- No timer or intentional delay. Refresh the panel when the burst finishes,
-- including a partial success followed by an error or an output change.
function M.volumeKeys(now, note, allowed, send, showError, notify)
    local queue, busy, changed = {}, false, false
    local function drain()
        if busy then return end
        while #queue > 0 do
            local request = table.remove(queue, 1)
            local age = now() - request.queuedAt
            if age < 0 or age > (request.held and 0.2 or 0.5) then
                note(request.command, "expired")
            elseif not request.initial and not allowed(request.command) then
                queue = {}
            else
                busy = true
                return send(request, function(ok, message)
                    busy = false
                    if ok then
                        changed = true
                    else
                        queue = {}
                        if message then showError(message) end
                    end
                    drain()
                end)
            end
        end
        if changed then
            changed = false
            notify("volumeChanged")
        end
    end
    local function press(command, repeated)
        note(command, "accepted")
        queueVolume(queue, command, repeated, now(), not busy)
        drain()
    end
    return press, function() queue = {} end, function(command) releaseVolume(queue, command) end
end

function M.mediaRelease(key, queue, releaseVolume)
    if key == "BRIGHTNESS_UP" then M.releaseBrightness(queue, "brightness-up")
    elseif key == "BRIGHTNESS_DOWN" then M.releaseBrightness(queue, "brightness-down")
    elseif key == "SOUND_UP" then releaseVolume("volume-up")
    elseif key == "SOUND_DOWN" then releaseVolume("volume-down") end
end
return M
