-- Only the exit code is needed. Keep recognized text out of the overlay.
local root = debug.getinfo(1, "S").source:match("^@(.+)/tools/ocr/bind%.lua$")
local bannerModule = assert(loadfile(root .. "/core/banner.lua"))()

return function(hs, executable, config)
    config = config or {}
    local task
    local banner = bannerModule.new(hs, config)
    local function done(code)
        task = nil
        if code == 2 then return end
        local messages = {
            [0] = "✅ OCR复制",
            [3] = "未检测到文本",
            [4] = "请检查 Hammerspoon 屏幕录制权限",
            [5] = "无法写入剪贴板",
            [6] = "无法识别所选区域中的文本",
        }
        banner.show(messages[code] or "OCR 异常退出", {
            width = code == 0 and 104 or 260,
            duration = code == 0 and (config.duration or 1.5) or 3,
            sound = code == 0,
            warn = code ~= 0,
        })
    end
    local function capture()
        if task then return end
        banner.dismiss(0)
        task = hs.task.new(executable, done, {})
        if not task or not task:start() then
            task = nil
            hs.alert.show("无法启动 OCR，请重新构建", 1.5)
        end
    end
    return hs.hotkey.bind({"cmd","shift"}, (config.ocrKey or "A"):lower(), capture), function() return task ~= nil end, capture
end
