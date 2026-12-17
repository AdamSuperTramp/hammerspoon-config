require("hs.ipc")
local root = assert(hs.fs.pathToAbsolute(debug.getinfo(1, "S").source:sub(2))):match("^(.+)/init.lua$")
local path = root .. "/config/local.lua"
local config = hs.fs.attributes(path) and dofile(path) or {}
local prefs
if config.profile then
    assert(config.profile == "macbook" or config.profile == "mac-mini", "Unknown host profile")
    local function check(file)
        assert(hs.fs.attributes(file, "mode") == "file", "Missing controller file " .. file)
    end
    check(hs.configdir .. "/redmi-discover.sh")
    check(hs.configdir .. "/redmi_monitor.py")
    if config.profile == "macbook" then
        prefs = assert(loadfile(root .. "/core/air-settings.lua"))(config)
        assert(config.audioUID and config.audioUID ~= "", "Set audioUID")
        assert(config.subnet and config.subnet:match("^%d%d?%d?%.%d%d?%d?%.%d%d?%d?$"), "Set trusted /24 prefix")
        check(config.controller .. "/usb_wake.py")
        check(config.controller .. "/usb_brightness.py")
    end
    assert(loadfile(root .. "/profiles/" .. config.profile .. ".lua"))(root, config)
end

local capture

local executable = root .. "/.state/screen-ocr"
if config.ocr ~= false and hs.fs.attributes(executable, "mode") == "file" then
    local ok, key, busy, run = pcall(function()
        return dofile(root .. "/tools/ocr/bind.lua")(hs, executable, config)
    end)
    if ok and key then screenOCRHotkey, screenOCRBusy, capture = key, busy, run
    else hs.alert.show("OCR 快捷键注册失败", 1.5) end
end
hammerspoonConfigRoot = root

if prefs then
    local zoom = dofile(root .. "/modules/finder-zoom.lua")
    if config.mouseFix then
        local ok, mouse = pcall(function()
            return dofile(root .. "/modules/mouse.lua").start(hs, config, zoom, capture)
        end)
        if ok then airMouse, finderZoom = mouse, mouse.finder
        else print("Mouse startup failed", mouse); hs.alert.show("鼠标模块未加载，请检查滚轮扩展") end
    end
    if not airMouse and config.finderZoom then finderZoom = zoom.start(hs,config) end
    function showAirCenter(resume)
        if not airCenter then
            airCenter = assert(loadfile(root .. "/modules/air-center.lua"))(root, prefs)
        end
        airCenter.open(resume)
    end
    local install, err = package.loadlib(root .. "/.state/air-menu.so", "luaopen_air_menu")
    local ok, menu = false, err
    if install then ok, menu = pcall(install) end
    if ok then
        airCenterMenu = menu
    else
        print("Air settings menu unavailable", menu)
        hs.alert.show("功能设置菜单未加载，请运行 tools/center/build.sh")
    end
    local resume = hs.settings.get("airCenter.resume")
    if resume then
        hs.settings.clear("airCenter.resume")
        if type(resume)=="table" and math.abs(os.time()-(tonumber(resume.at) or 0))<10 then
            showAirCenter(resume)
        end
    end
end
