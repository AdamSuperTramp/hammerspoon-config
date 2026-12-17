local hs = ...
local lastErrorAt = 0

local function showControlError(message)
    local now = hs.timer.secondsSinceEpoch()
    if now - lastErrorAt > 3 then
        lastErrorAt = now
        hs.alert.show(message or "Redmi 控制失败", 1.5)
    end
end

local function trim(text)
    return (text or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

local function showMonitorResult(output)
    local brightness = output:match("brightness=(%d+)")
    if brightness then
        hs.alert.show("Redmi 背光 " .. brightness .. "%", 1)
        return
    end

    local source = output:match("source=([^\r\n]+)")
    if source then
        hs.alert.show("输入源：" .. source, 1)
        return
    end

    if output:match("mute=toggled") then
        hs.alert.show("Redmi 静音状态已切换", 1)
        return
    end

    if output:match("power=standby") then
        hs.alert.show("Redmi 已进入待机", 1)
    end
end

return showControlError, trim, showMonitorResult
