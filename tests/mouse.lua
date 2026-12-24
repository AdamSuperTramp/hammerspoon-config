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
values.mouse5Click,values.mouse5Hold="rightcmd","none"
local events={}
local function defer(sec,callback)
    assert(sec==0.005)
    local t={callback=callback,stop=function(self) self.stopped=true end}
    timers[#timers+1]=t
    return t
end
b=module.bindings(values,defer,function(action,button,down)
    assert(action=="rightcmd" and button==5)
    table.insert(events,tostring(down))
end)
b[5].down(); b[5].down(); assert(#events==0)
timers[6].callback(); assert(b[5].up())
b[5].down(); timers[7].callback(); b[5].reset(); assert(not b[5].up())
b[5].down(); b[5].reset(); assert(timers[8].stopped)
b[5].down(); b[5].up(); assert(timers[9].stopped)
assert(table.concat(events,",")=="true,false,true,false,nil")
values.mouse5Hold="ocr"
b=create()
b[5].down(); b[5].up()
assert(fired[6]=="rightcmd")
return "PASS mouse passthrough, immediate paste, OCR, hold, double, cancellation, right Command"
