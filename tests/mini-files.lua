local root=debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local loadPrefs=assert(loadfile(root.."/core/air-settings.lua"))
local air=loadPrefs({profile="macbook"}).fileOperations
assert(air.open and air.reconnect and air.repair and air.hide and air.show)
assert(air.auto and air.lan and air.vpn and air.disable and not air.shell)
assert(not next(loadPrefs({profile="mac-mini"}).fileOperations))
return "PASS mini file actions scoped to Air"
