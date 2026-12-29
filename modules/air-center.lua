local root, prefs, update, mini, controller, pocket = ...
local center = {}
local native = assert(loadfile(root.."/modules/air-native.lua"))(hs)
local function snapshot()
    local diag = redmiDiagnostics()
    local monitor = mini and mini.status() or airMonitorStatus()
    local gap = redmiDockGapStatus and redmiDockGapStatus()
    local anchor = redmiDockAnchorStatus and redmiDockAnchorStatus()
    return {
        usb=monitor.usb, audio=monitor.audio, screen=monitor.screen,
        tap=diag.tap, secure=diag.secureInput,
        busy=diag.busy or monitor.pending or (screenOCRBusy and screenOCRBusy()) or (pocket and pocket.busy()) or false,
        ocr=not not (screenOCRHotkey and screenOCRHotkey.enabled),
        mouse=airMouse and airMouse.status() or "off",
        finder=finderZoom and (finderZoom.enabled() and "active" or "idle") or "off",
        anchor=anchor and (anchor.active and "active" or "idle") or "off",
        gap=gap and (gap.tracking and "active" or "idle") or "off",
        autoSource=not not monitor.autoSource,
        pocketWatcher=pocket and pocket.watching() or false,
        wake=mini and monitor.wake or redmiWakeWatcher~=nil, cable=redmiUSBWatcher~=nil,
        entry=airCenterMenu ~= nil
    }
end

local function reply(action,value)
    center.task:setInput(hs.json.encode({action=action,value=value}).."\n")
end

-- This preference belongs to the USB display. Never put it in Mac defaults.
local signalTask
local function signal(data)
    if mini then return end
    local owner = center.task
    local function finish(result)
        if center.task == owner then reply("updateStatus",{signal=result}) end
    end
    local action, seconds = data.operation, data.seconds
    if signalTask or not ({status=true,start=true,stop=true,delay=true})[action]
        or type(seconds)~="number" or seconds%1~=0 or seconds<1 or seconds>55 then
        return finish({error="请刷新后重试"})
    end
    if not airMonitorStatus().usb then return finish({error="请接入显示器 USB 后刷新"}) end
    local function done(code,out)
        signalTask=nil
        local ok, result=pcall(hs.json.decode,out)
        if code==0 and ok and type(result)=="table" then return finish(result) end
        finish({error="未能确认显示器设置，请检查 USB 后刷新"})
    end
    signalTask=hs.task.new("/opt/homebrew/bin/python3",done,
        {controller.."/no_signal.py",action,string.format("%d",seconds)})
    if not signalTask or not signalTask:start() then done(-1,"") end
end

-- The system map and Finder own these settings even when Hammerspoon exits.
local filesTask
local function miniFiles(operation)
    if mini or not prefs.fileOperations[operation] then return end
    local owner = center.task
    local function finish(result)
        if owner and center.task == owner then reply("updateStatus",{miniFiles=result}) end
    end
    if filesTask then return finish({error="上一项操作尚未完成，请稍后刷新"}) end
    local function done(code,out)
        filesTask=nil
        local ok,result=pcall(hs.json.decode,out)
        if code==0 and ok and type(result)=="table" then return finish(result) end
        finish({error="无法读取 Mac mini 设置，请检查中控脚本"})
    end
    filesTask=hs.task.new("/opt/homebrew/bin/python3",done,
        {root.."/../mac-control/hosts/macbook/finder-mini/manage.py",operation})
    if not filesTask or not filesTask:start() then done(-1,"") end
end

local function pocketAction(operation)
    if mini or not pocket then return end
    local owner = center.task
    local function finish(result)
        if owner and center.task == owner then reply("updateStatus",{pocket=result}) end
    end
    if operation == "status" then return pocket.status(finish) end
    if operation == "sync" then return pocket.sync(finish) end
    if operation == "reset" then return pocket.reset(finish) end
    if operation == "open" then pocket.openDir(); return end
    if operation == "choose" then
        return pocket.chooseDir(function(chosen)
            if not chosen then return pocket.status(finish) end
            local nextValues = {}
            for k, val in pairs(prefs.values) do nextValues[k] = val end
            nextValues.pocketDest = chosen
            local ok, saved = pcall(prefs.apply, nextValues, update)
            if not ok or not saved then
                return finish({error="无法保存目标目录，请检查路径"})
            end
            if owner and center.task == owner then reply("updateStatus",{pocketDest=chosen}) end
            pocket.status(finish)
        end)
    end
end

local function receive(data)
    if type(data)~="table" then return end
    if data.action=="miniFiles" then return miniFiles(data.operation) end
    if data.action=="pocket" then return pocketAction(data.operation) end
    if data.action=="ready" then
        miniFiles("status")
        if not mini then
            signal({operation="status",seconds=10})
            pocketAction("status")
        end
        center.openMS=(hs.timer.absoluteTime()-center.started)/1e6
        return
    end
    if data.action=="signal" then return signal(data) end
    if data.action=="native" then
        local message=native.handle(data)
        return reply("nativeResult",{prefs=native.snapshot(),message=message})
    end
    if data.action=="refresh" then miniFiles("status"); pocketAction("status"); return reply("updateStatus",snapshot()) end
    if data.action~="save" then return end
    local v = data.values
    if type(v)~="table" then return reply("warn","设置格式错误") end
    local old=prefs.values
    if (v.ocr~=old.ocr or v.ocrKey~=old.ocrKey) and screenOCRBusy and screenOCRBusy() then
        return reply("warn","OCR识别进行中，请稍后再改快捷键")
    end
    if not mini and (v.speakerMode~=old.speakerMode or v.autoAudio~=old.autoAudio or v.dockGap~=old.dockGap or v.lockSpeaker~=old.lockSpeaker or v.autoSource~=old.autoSource)
        and (redmiDiagnostics().busy or airMonitorStatus().pending) then
        return reply("warn","显示器任务正在执行，请稍后再试")
    end
    if v.ocr and type(v.ocrKey)=="string"
        and v.ocrKey:match("^[A-Z]$") and (not screenOCRHotkey or v.ocrKey~=prefs.values.ocrKey)
        and not hs.hotkey.assignable({"cmd","shift"},v.ocrKey:lower()) then
        return reply("warn","OCR识别快捷键已被占用，请换一个组合")
    end
    local ok, saved, mode = pcall(prefs.apply,v,update)
    if mode=="recovery" then return reply("warn","恢复原设置失败，请检查运行状态") end
    if mode=="runtime" then return reply("warn","无法应用更改，已恢复原设置") end
    if not ok or not saved then return reply("warn","设置未通过校验或写入失败") end
    return reply("saved",snapshot())
end

function center.open(resume)
    if center.task and center.task:isRunning() then return reply("focus",resume) end
    center.started=hs.timer.absoluteTime()
    center.openMS=nil
    local path=root.."/.state/Hammerspoon 功能中心"
    if not hs.fs.attributes(path) then
        return hs.alert.show("请先构建功能中心：tools/center/build.sh")
    end
    local payload = {keyboard=dofile(root.."/core/mouse-keys.lua").choices(),values=prefs.values,defaults=prefs.defaults,options=prefs.options,native=native.snapshot(),status=snapshot(),resume=resume,mini=mini~=nil}
    local buffer=""
    local task
    local function output(sender,chunk)
        if not sender or sender~=center.task then return false end
        buffer=buffer..(chunk or "")
        while buffer:find("\n",1,true) do
            local line,rest=buffer:match("^([^\n]*)\n(.*)$")
            buffer=rest
            local ok,data=pcall(hs.json.decode,line)
            if ok then receive(data) end
        end
        return true
    end
    task=hs.task.new(path,function(code)
        if center.task==task then center.task=nil end
        if code~=0 then hs.alert.show("功能中心已异常退出") end
    end,output,{root.."/ui/center.html"})
    center.task=task
    if not task or not task:setInput(hs.json.encode(payload).."\n"):start() then
        center.task=nil
        hs.alert.show("无法打开功能中心，请重新构建")
    end
end
function center.pushPocket(result)
    if center.task and center.task:isRunning() then
        reply("updateStatus",{pocket=result})
    end
end
return center
