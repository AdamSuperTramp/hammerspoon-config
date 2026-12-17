require("hs.ipc")
local root = assert(hs.fs.pathToAbsolute(debug.getinfo(1, "S").source:sub(2))):match("^(.+)/init.lua$")
local path = root .. "/config/local.lua"
local config = hs.fs.attributes(path) and dofile(path) or {}
if config.profile then
    assert(config.profile == "macbook" or config.profile == "mac-mini", "Unknown host profile")
    local function check(file)
        assert(hs.fs.attributes(file, "mode") == "file", "Missing controller file " .. file)
    end
    check(hs.configdir .. "/redmi-discover.sh")
    check(hs.configdir .. "/redmi_monitor.py")
    if config.profile == "macbook" then
        assert(config.audioUID and config.audioUID ~= "", "Set audioUID")
        assert(config.subnet and config.subnet:match("^%d%d?%d?%.%d%d?%d?%.%d%d?%d?$"), "Set trusted /24 prefix")
        check(config.controller .. "/usb_wake.py")
        check(config.controller .. "/usb_brightness.py")
    end
    assert(loadfile(root .. "/profiles/" .. config.profile .. ".lua"))(root, config)
end

local executable = root .. "/.state/screen-ocr"
if hs.fs.attributes(executable, "mode") == "file" then
    local ok, key = pcall(function()
        return dofile(root .. "/tools/ocr/bind.lua")(hs, executable)
    end)
    if ok and key then screenOCRHotkey = key
    else hs.alert.show("OCR 快捷键注册失败", 1.5) end
end
hammerspoonConfigRoot = root
