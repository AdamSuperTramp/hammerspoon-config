local root = debug.getinfo(1,"S").source:match("^@(.+)/tests/")
local module=dofile(root.."/modules/mouse.lua")
local values=assert(loadfile(root.."/core/air-settings.lua"))({}).defaults
assert(not values.mouseFix)
local fired,timers={},{}
local function create()
    return module.bindings(values,function(sec,callback)
        local t={sec=sec,callback=callback,stop=function(self) self.stopped=true end}
        table.insert(timers,t)
        return t
    end,function(action) fired[#fired+1]=action end)
end
local b=create()
assert(not b[3])
b[4].down()
assert(fired[1]=="cmd+v" and #timers==0 and b[4].up())
b[5].down()
assert(#fired==1 and timers[1].sec==0.25)
b[5].up()
assert(timers[1].stopped and fired[2]=="ocr")
b[5].down(); timers[2].callback()
assert(fired[3]=="ctrl+a")
b[5].up()
assert(#fired==3)
values.mouse4Double="cmd+c"
b=create()
b[4].down(); b[4].up()
assert(timers[3].sec==0.26 and #fired==3)
b[4].down(); b[4].up()
assert(timers[3].stopped and fired[4]=="cmd+c")
b[4].down(); b[4].up(); timers[4].callback()
assert(fired[5]=="cmd+v")
b[5].down(); b[5].reset()
assert(timers[5].stopped and not b[5].up())
return "PASS mouse passthrough, immediate paste, OCR, hold, double, cancellation"
