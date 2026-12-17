local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
local env = setmetatable({hs={fs={
    pathToAbsolute=function(s) return s end,
    attributes=function() return nil end,
}}, require=function() end, dofile=function() error("Unexpected module") end}, {__index=_G})
assert(loadfile(root .. "/init.lua", "t", env))()
assert(env.hammerspoonConfigRoot == root)
return "PASS clean checkout without private config or OCR build"
