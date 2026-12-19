local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
local console = true
local hs = {
    openConsoleOnDockClick = function(value)
        if value ~= nil then console = value end
        return console
    end,
}
local opened, args = 0, nil
assert(loadfile(root .. "/modules/air-reopen.lua"))(hs, function(...)
    opened, args = opened + 1, {...}
end)
assert(console == false)
assert(type(hs.dockIconClickCallback) == "function")
hs.dockIconClickCallback()
assert(opened == 1 and #args == 0)
assert(console == false)
return "PASS reopening Hammerspoon opens the center without the console"
