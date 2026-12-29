require("hs.ipc")
local root = assert(hs.fs.pathToAbsolute(debug.getinfo(1, "S").source:sub(2))):match("^(.+)/init.lua$")
local path = root .. "/config/local.lua"
local config = hs.fs.attributes(path) and dofile(path) or {}
local prefs, updateProfile, mini
if config.profile then
    assert(config.profile == "macbook" or config.profile == "mac-mini", "Unknown host profile")
    local function check(file)
        assert(hs.fs.attributes(file, "mode") == "file", "Missing controller file " .. file)
    end
    check(hs.configdir .. "/redmi-discover.sh")
    check(hs.configdir .. "/redmi_monitor.py")
    prefs = assert(loadfile(root .. "/core/air-settings.lua"))(config)
    if config.profile == "macbook" then
        assert(config.audioUID and config.audioUID ~= "", "Set audioUID")
        check(config.controller .. "/usb_source.py")
        check(config.controller .. "/usb_wake.py")
        check(config.controller .. "/usb_brightness.py")
    end
    local profile = assert(loadfile(root .. "/profiles/" .. config.profile .. ".lua"))(root, config)
    if config.profile == "mac-mini" then mini = profile else updateProfile = profile end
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
    local pocketSync
    if not mini then
        local okPocket, mod = pcall(function()
            return dofile(root .. "/modules/pocket-sync.lua").start(hs, root, config, function(result)
                if airCenter and airCenter.pushPocket then airCenter.pushPocket(result) end
            end)
        end)
        if okPocket and mod then pocketSync = mod else print("Pocket sync module unavailable", mod) end
    end
    local function startPointer()
        if airMouse then airMouse.stop()
        elseif finderZoom then finderZoom.stop() end
        airMouse, finderZoom = nil, nil
        if config.mouseFix then
            airMouse = dofile(root .. "/modules/mouse.lua").start(hs, config, zoom, capture, mini and mini.mouseWake)
            finderZoom = airMouse.finder
            assert(airMouse.status()~="error","mouse tap unavailable")
        elseif config.finderZoom then
            finderZoom = zoom.start(hs,config)
        end
    end
    hs.shutdownCallback=function()
        if airMouse then airMouse.stop() end
        if pocketSync then pocketSync.stop() end
    end
    local okPointer,errPointer=pcall(startPointer)
    if not okPointer then
        print("Mouse startup failed",errPointer)
        hs.alert.show("鼠标模块未加载，请检查滚轮扩展")
        if airMouse then airMouse.stop(); airMouse=nil end
        finderZoom=config.finderZoom and zoom.start(hs,config) or nil
    end
    local function update(changed)
        local rebind=changed.ocr or changed.ocrKey
        if rebind then
            if screenOCRHotkey then screenOCRHotkey:delete() end
            screenOCRHotkey,screenOCRBusy,capture=nil,nil,nil
            if config.ocr then
                assert(hs.fs.attributes(executable,"mode")=="file","missing OCR")
                screenOCRHotkey,screenOCRBusy,capture=dofile(root.."/tools/ocr/bind.lua")(hs,executable,config)
                assert(screenOCRHotkey and screenOCRHotkey.enabled,"OCR shortcut unavailable")
            end
        end
        local rebuild=changed.finderZoom or changed.finderModifier or (rebind and config.mouseFix)
        for k in pairs(changed) do
            if k:match("^mouse") and k~="mouseReverse" and k~="mouseSpeed" and k~="mousePrecise" then rebuild=true end
        end
        if rebuild then startPointer()
        elseif config.mouseFix then
            if changed.mouseReverse then airMouse.setReverse(config.mouseReverse) end
            if changed.mouseSpeed then airMouse.setSpeed(config.mouseSpeed) end
            if changed.mousePrecise then airMouse.setPrecise(config.mousePrecise) end
        end
        if changed.pocketSync and pocketSync then pocketSync.setEnabled(config.pocketSync) end
        if updateProfile then updateProfile(changed) end
    end
    function updatePocketPrefs(patch)
        if mini or type(patch) ~= "table" then return false end
        local nextValues = {}
        for k, val in pairs(prefs.values) do nextValues[k] = val end
        for _, k in ipairs({"pocketSync", "pocketDest", "pocketAutoEject"}) do
            if patch[k] ~= nil then nextValues[k] = patch[k] end
        end
        local ok, saved = pcall(prefs.apply, nextValues, update)
        return ok and saved or false
    end
    function showAirCenter(resume)
        if not airCenter then
            airCenter = assert(loadfile(root .. "/modules/air-center.lua"))(root, prefs, update, mini, config.controller, pocketSync)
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
    -- Reopening the running app from Launchpad, Finder or the Dock opens the
    -- feature center instead of Hammerspoon's console. Fresh launches stay quiet.
    assert(loadfile(root .. "/modules/air-reopen.lua"))(hs, showAirCenter)
end
