local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
-- No processes or screen operations. Simulate reentrant and late delivery.
local done, fire, stops, mode, results = nil, nil, 0, "ok", {}
local fake = {
    timer={secondsSinceEpoch=function() return 100 end, doAfter=function(delay, fn)
        assert(delay==3)
        fire=fn
        return {stop=function() stops=stops+1 end}
    end},
    task={new=function(_,cb)
        done=cb
        if mode=="throw" then error("unavailable") end
        return {start=function() return mode=="ok" end,
            terminate=function() done(0,"","") end}
    end},
    eventtap={isSecureInputEnabled=function() return true end},
}
local run,note,status=dofile(root.."/core/monitor-guard.lua")(fake)
local function launch()
    run("mute","test",{},3,function(code,_,_,reason)
        results[#results+1]=reason or code
    end)
end
local function report()
    return status({isEnabled=function() return false end})
end
launch()
fire(); done(0,"","")
assert(#results==1 and results[1]=="deadline" and stops==1)
launch()
done(1,"","显示器 ADB 响应超时"); fire()
assert(#results==2 and results[2]==1 and stops==2)
assert(report().history[4].stage=="adb-timeout")
mode="throw"; launch()
mode="failed"; launch()
assert(results[3]=="start-failed" and results[4]=="start-failed" and stops==2)
for i=1,50 do note("mute",tostring(i)) end
local s=report()
assert(not s.tap and s.secureInput and #s.history==32 and s.history[1].stage=="19")
return "PASS task failures, termination race, late callbacks, ADB timeout and bounded diagnostics"
