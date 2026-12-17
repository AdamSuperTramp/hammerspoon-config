-- Only the exit code is needed. Keep recognized text out of the overlay.
return function(hs, executable, config)
    config = config or {}
    local task, banner, timer, chime
    local function playConfirmation()
        -- Use a private sound instance so other Glass alerts keep their volume.
        chime = chime or hs.sound.getByFile("/System/Library/Sounds/Glass.aiff")
        if chime then
            chime:volume(0.3)
            chime:play()
        end
    end
    local function dismiss(fade)
        if timer then timer:stop(); timer = nil end
        if banner then banner:delete(fade); banner = nil end
    end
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
        local frame = hs.mouse.getCurrentScreen():fullFrame()
        local width = code == 0 and 104 or 260
        local height = 36
        banner = hs.canvas.new({x=frame.x+(frame.w-width)/2, y=frame.y+(frame.h-height)/2,
            w=width, h=height})
        banner:level("popUpMenu"):behavior({"canJoinAllSpaces","fullScreenAuxiliary"})
        banner[1] = {type="rectangle", action="strokeAndFill", strokeWidth=1, strokeColor={white=0,alpha=0.12}, roundedRectRadii={xRadius=10,yRadius=10},
            fillColor={white=0.98,alpha=0.94}}
        banner[2] = {type="text", text=messages[code] or "OCR 异常退出", textSize=14,
            textAlignment="center", textColor={white=0.13}, frame={x=0,y=8,w=width,h=22}}
        banner:show(0.08)
        if code == 0 and config.sound ~= false then pcall(playConfirmation) end
        timer = hs.timer.doAfter(code == 0 and (config.duration or 1.5) or 3, function() dismiss(0.12) end)
    end
    local function capture()
        if task then return end
        dismiss(0)
        task = hs.task.new(executable, done, {})
        if not task or not task:start() then
            task = nil
            hs.alert.show("无法启动 OCR，请重新构建", 1.5)
        end
    end
    return hs.hotkey.bind({"cmd","shift"}, (config.ocrKey or "A"):lower(), capture), function() return task ~= nil end, capture
end
