-- Native preferences stay in Hammerspoon. Only accept explicit, typed commands.
local hs = ...
local native = {}
local fields = {
    login=hs.autoLaunch, dock=hs.dockIcon, menu=hs.menuIcon,
    consoleTop=hs.consoleOnTop, crash=hs.uploadCrashData, updates=hs.automaticallyCheckForUpdates,
}
local function read(fn)
    local ok, value=pcall(fn)
    if ok and type(value)=="boolean" then return value end
end
function native.snapshot()
    local t={version=hs.processInfo.version, accessibility=read(hs.accessibilityState)}
    for k,fn in pairs(fields) do t[k]=read(fn) end
    if not read(hs.canCheckForUpdates) then t.updates=nil end
    return t
end
local commands={
    console=hs.openConsole, preferences=hs.openPreferences, about=hs.openAbout,
    check=function() if hs.canCheckForUpdates() then hs.checkForUpdates() end end,
    reload=hs.reload,
    config=function() return hs.open(hs.configdir.."/init.lua") end,
    privacy=function() return hs.urlevent.openURL("https://www.hammerspoon.org/privacy") end,
    access=function() return hs.urlevent.openURL("x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") end,
    quit=function() return airCenterMenu:quit() end,
}
function native.handle(data)
    local key, value=data.key,data.value
    if key=="read" then return end
    if commands[key] then
        local ok,result=pcall(commands[key])
        if not ok or result==false then return "无法执行，请使用原生菜单重试" end
        return
    end
    local t=native.snapshot()
    if not fields[key] or type(value)~="boolean" or t[key]==nil then return "该偏好不可用" end
    if not value and ((key=="menu" and not t.dock) or (key=="dock" and not t.menu)) then
        return "请至少保留一个入口，先打开另一个图标"
    end
    if t[key]~=value then
        local ok=pcall(fields[key],value)
        if not ok or read(fields[key])~=value then return "更改未生效，请检查原生偏好设置" end
    end
end
return native
