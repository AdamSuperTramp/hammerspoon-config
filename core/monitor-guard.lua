-- One deadline per running task. No idle timer, disk log or automatic replay.
return function(hs)
    local history, running = {}, {}
    local now = hs.timer.secondsSinceEpoch
    local function note(command, stage, started)
        -- Passive mini wake checks already expose their last result separately.
        if command == "mini-input-wake" then return end
        local at = now()
        if #history == 32 then table.remove(history, 1) end
        history[#history+1] = {at=at, command=command, stage=stage,
            ms=started and math.floor((at-started)*1000)}
    end

    local function status(tap)
        return {busy=next(running) ~= nil, tap=tap:isEnabled(), secureInput=hs.eventtap.isSecureInputEnabled(),
            history=history}
    end

    local function run(command, path, args, limit, callback)
        local task, timer, finished
        local started = now()
        local function finish(code, out, err, reason)
            if finished then return end
            finished = true
            if timer then timer:stop() end
            if task then running[task] = nil end
            if reason == "deadline" then
                -- The device may already have received the action.
                pcall(task.terminate, task)
            end
            local stage = reason
            if not stage then
                if code == 0 then stage = "exited"
                elseif (err or ""):find("ADB 响应超时",1,true) then stage = "adb-timeout"
                elseif code == 28 and path == "/usr/bin/curl" then stage = "http-timeout"
                else stage = "exit-" .. tostring(code) end
            end
            note(command, stage, started)
            callback(code, out, err, reason)
        end
        local ok, launched = pcall(function()
            task = hs.task.new(path, finish, args)
            if not task then return false end
            running[task] = true
            return task:start()
        end)
        if finished then return end
        if not ok or not launched then
            return finish(-1, "", "无法启动 Redmi 控制程序", "start-failed")
        end
        note(command, "started")
        timer = hs.timer.doAfter(limit, function()
            finish(-1, "", "Redmi 操作超时，结果未知", "deadline")
        end)
    end
    return run, note, status
end
