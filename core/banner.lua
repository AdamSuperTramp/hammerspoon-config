-- Shared lightweight frosted capsule HUD banner and confirmation chime.
local M = {}

local function estimateWidth(text)
    local px = 32
    local i = 1
    while i <= #text do
        local b = text:byte(i)
        if b >= 0xF0 then
            px = px + 18
            i = i + 4
        elseif b >= 0xE0 then
            px = px + 14.5
            i = i + 3
        elseif b >= 0xC0 then
            px = px + 10
            i = i + 2
        else
            px = px + 8
            i = i + 1
        end
    end
    return math.min(460, math.max(104, math.ceil(px)))
end

function M.new(hs, config)
    config = config or {}
    local canvas, timer, chime

    local function dismiss(fade)
        if timer then timer:stop(); timer = nil end
        if canvas then pcall(function() canvas:delete(fade or 0) end); canvas = nil end
    end

    local function playConfirmation()
        if not (hs.sound and hs.sound.getByFile) then return end
        -- Use a private sound instance so other Glass alerts keep their volume.
        chime = chime or hs.sound.getByFile("/System/Library/Sounds/Glass.aiff")
        if chime then
            chime:volume(0.3)
            chime:play()
        end
    end

    local function show(text, opts)
        opts = opts or {}
        if not (hs.canvas and hs.canvas.new and hs.mouse and hs.mouse.getCurrentScreen) then
            if hs.alert and hs.alert.show then
                pcall(hs.alert.show, text, opts.duration or (opts.warn and 3 or 1.5))
            end
            return
        end
        dismiss(0)
        local screen = hs.mouse.getCurrentScreen()
        if not screen or not screen.fullFrame then return end
        local frame = screen:fullFrame()
        local width = opts.width or math.max(opts.minWidth or 104, estimateWidth(text))
        local height = 36
        local cv = hs.canvas.new({
            x = frame.x + (frame.w - width) / 2,
            y = frame.y + (frame.h - height) / 2,
            w = width,
            h = height,
        })
        if not cv then return end
        cv:level("popUpMenu"):behavior({"canJoinAllSpaces", "fullScreenAuxiliary"})
        cv[1] = {
            type = "rectangle",
            action = "strokeAndFill",
            strokeWidth = 1,
            strokeColor = {white = 0, alpha = 0.12},
            roundedRectRadii = {xRadius = 10, yRadius = 10},
            fillColor = {white = 0.98, alpha = 0.94},
        }
        cv[2] = {
            type = "text",
            text = text,
            textSize = 14,
            textAlignment = "center",
            textColor = {white = 0.13},
            frame = {x = 0, y = 8, w = width, h = 22},
        }
        canvas = cv
        cv:show(0.08)
        if opts.sound and config.sound ~= false then
            pcall(playConfirmation)
        end
        local duration = opts.duration or (opts.warn and 3 or 1.5)
        timer = hs.timer.doAfter(duration, function() dismiss(0.12) end)
    end

    return {
        show = show,
        dismiss = dismiss,
    }
end

M.estimateWidth = estimateWidth

return M
