local root = debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local state={menuIcon=true,dockIcon=false,consoleOnTop=false,uploadCrashData=true,
    autoLaunch=true,automaticallyCheckForUpdates=true,accessibilityState=true,canCheckForUpdates=true}
local writes=0
local mock={processInfo={version="1.0"}}
for k in pairs(state) do
    mock[k]=function(v)
        if v~=nil then state[k]=v; writes=writes+1 end
        return state[k]
    end
end
local native=assert(loadfile(root.."/modules/air-native.lua"))(mock)
local function set(k,v) return native.handle({key=k,value=v}) end
assert(native.snapshot().menu and not native.snapshot().dock)
assert(set("menu",false) and state.menuIcon and writes==0)
assert(set("login",1) and set("version",false) and set("unknown",true) and writes==0)
assert(not set("dock",true) and not set("menu",false) and writes==2)
assert(set("dock",false) and state.dockIcon and writes==2)
assert(not set("menu",true) and not set("dock",false) and writes==4)
state.canCheckForUpdates=false
assert(native.snapshot().updates==nil and set("updates",false) and writes==4)
assert(not set("consoleTop",true) and native.snapshot().consoleTop)
return "PASS native preferences, typed commands, icon guard and update availability"
