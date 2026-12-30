-- Pocket 4 incremental media importer driven by hs.fs.volume mount events.
local M = {}

local VOLUME_PATH = "/Volumes/Pocket4"
local DEFAULT_DEST = "~/Movies/Pocket"
local PYTHON = "/opt/homebrew/bin/python3"
local TRIO_PREFIX = "com.lingsmbp.StatusTrio.dev.redmiair."
local HS_SENDER = "org.hammerspoon.Hammerspoon"

local function formatBytes(bytes)
    bytes = tonumber(bytes) or 0
    if bytes >= 1024 * 1024 * 1024 then
        return string.format("%.2f GB", bytes / (1024 * 1024 * 1024))
    elseif bytes >= 1024 * 1024 then
        return string.format("%.1f MB", bytes / (1024 * 1024))
    elseif bytes >= 1024 then
        return string.format("%.0f KB", bytes / 1024)
    end
    return string.format("%d B", bytes)
end

local function escapeAppleScript(text)
    return tostring(text or ""):gsub("\\", "\\\\"):gsub('"', '\\"')
end

local function collapseHome(path)
    local home = os.getenv("HOME") or ""
    path = tostring(path or ""):gsub("/+$", "")
    if home ~= "" and path == home then return "~" end
    if home ~= "" and path:sub(1, #home + 1) == home .. "/" then
        return "~" .. path:sub(#home + 1)
    end
    return path
end

local function expandHome(path)
    local home = os.getenv("HOME") or ""
    path = tostring(path or "")
    if path == "" then path = DEFAULT_DEST end
    if path == "~" then return home end
    if path:sub(1, 2) == "~/" then return home .. path:sub(2) end
    return path
end

M.formatBytes = formatBytes
M.collapseHome = collapseHome
M.expandHome = expandHome

function M.start(hs, root, config, onUpdate)
    local script = root .. "/tools/pocket/sync.py"
    local stateFile = root .. "/.state/pocket4-sync.json"
    local watcher, debounceTimer, ejectTimer, statusTask, syncTask, chooseTask, ejectTask, mountNotice, trioWatcher
    local externalSyncing = false

    local function cancelAutoEject()
        if ejectTimer then ejectTimer:stop(); ejectTimer = nil end
    end

    local function notifyTrio(name)
        if hs.distributednotifications and hs.distributednotifications.post then
            pcall(hs.distributednotifications.post, TRIO_PREFIX .. name, HS_SENDER)
        end
    end

    -- Resolve lazy extensions upfront so the first mount event has zero loader stall.
    pcall(function() return hs.json.decode, hs.notify.new end)

    local function currentDest()
        local d = config.pocketDest
        if type(d) ~= "string" or d == "" then return DEFAULT_DEST end
        return d
    end

    local function clearMountNotice()
        if mountNotice then
            pcall(function() mountNotice:withdraw() end)
            mountNotice = nil
        end
    end

    local function notifyUser(title, text)
        if hs.notify and hs.notify.new then
            pcall(function()
                hs.notify.new({title = title, informativeText = text}):send()
            end)
        elseif hs.alert and hs.alert.show then
            hs.alert.show(title .. "：" .. text, 2.5)
        end
    end

    local function ejectVolume(reasonText)
        cancelAutoEject()
        if ejectTask or syncTask or externalSyncing then return end
        if not (hs.fs and hs.fs.attributes and hs.fs.attributes(VOLUME_PATH, "mode") == "directory") then
            return
        end
        ejectTask = hs.task.new("/usr/sbin/diskutil", function(code)
            ejectTask = nil
            if code == 0 then
                clearMountNotice()
                notifyUser("Pocket 4 已安全推出", reasonText or "可以拔掉数据线了")
                notifyTrio("pocketChanged")
            else
                notifyUser("Pocket 4 暂无法自动推出", "磁盘正被其他程序占用，请稍后手动推出")
            end
        end, {"eject", VOLUME_PATH})
        if not ejectTask or not ejectTask:start() then ejectTask = nil end
    end

    local function scheduleAutoEject()
        cancelAutoEject()
        local delay = tonumber(config.pocketAutoEject) or 0
        if delay <= 0 then return end
        if delay <= 1 then
            ejectVolume("同步完成已自动安全推出，可直接拔线")
            return
        end
        ejectTimer = hs.timer.doAfter(delay, function()
            ejectTimer = nil
            ejectVolume("同步完成已自动安全推出，可直接拔线")
        end)
    end

    local function runPython(action, cb, via)
        local args = {"-B", script, action, "--volume", VOLUME_PATH, "--dest", currentDest(), "--state", stateFile}
        if action == "sync" then
            table.insert(args, "--via")
            table.insert(args, via or "finder")
        end
        local task = hs.task.new(PYTHON, function(_, out)
            if action == "sync" then syncTask = nil else statusTask = nil end
            local ok, decoded = pcall(hs.json.decode, out or "")
            if ok and type(decoded) == "table" then
                if cb then cb(decoded) end
            else
                if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法读取 Pocket 4 同步状态"}) end
            end
        end, args)
        if not task or not task:start() then
            if action == "sync" then syncTask = nil else statusTask = nil end
            if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法启动同步脚本"}) end
            return false
        end
        if action == "sync" then syncTask = task else statusTask = task end
        return true
    end

    local function status(cb)
        if syncTask then
            if cb then cb({busy = "sync", mounted = true, dest = currentDest()}) end
            return
        end
        if statusTask then return end
        runPython("status", cb)
    end

    local function sync(cb)
        clearMountNotice()
        cancelAutoEject()
        if syncTask then
            if cb then cb({ok = false, busy = "sync", dest = currentDest(), error = "正在同步中，请稍候"}) end
            return
        end
        notifyTrio("hsSyncStarted")
        local started = runPython("sync", function(result)
            if result.error then
                notifyUser("Pocket 4 同步异常", result.error)
            elseif result.canceled then
                if (result.copied or 0) > 0 then
                    notifyUser("Pocket 4 同步已取消", string.format("已完成 %d 个文件（%s）", result.copied, formatBytes(result.copiedBytes)))
                else
                    notifyUser("Pocket 4 同步已取消", "未导入新文件")
                end
            elseif (result.copied or 0) > 0 then
                notifyUser("Pocket 4 同步完成",
                    string.format("已同步 %d 个文件（%s）到 %s", result.copied, formatBytes(result.copiedBytes), result.dest or currentDest()))
                if (result.pendingCount or 0) == 0 then
                    scheduleAutoEject()
                end
            else
                notifyUser("Pocket 4 暂无新素材", "没有需要新增同步的视频或照片")
            end
            notifyTrio("hsSyncFinished")
            notifyTrio("pocketChanged")
            if onUpdate then pcall(onUpdate, result) end
            if cb then cb(result) end
        end, "finder")
        if not started then
            notifyTrio("hsSyncFinished")
        end
    end

    local function reset(cb)
        if syncTask then
            if cb then cb({ok = false, busy = "sync", dest = currentDest(), error = "正在同步中，请稍候"}) end
            return
        end
        runPython("reset", function(result)
            notifyTrio("pocketChanged")
            if onUpdate then pcall(onUpdate, result) end
            if cb then cb(result) end
        end)
    end

    -- Single primary action button avoids macOS collapsing actions into an "Options" dropdown.
    local function promptMount(info)
        if syncTask or externalSyncing then return end
        local count = info.pendingCount or 0
        if not info.mounted or count <= 0 then return end
        clearMountNotice()
        local msg = string.format("发现 %d 个新文件（约 %s），按拍摄日期增量同步",
            count, formatBytes(info.pendingBytes))
        if hs.notify and hs.notify.new then
            local types = hs.notify.activationTypes or {}
            local notice = hs.notify.new(function(n)
                local act = n and n.activationType and n:activationType()
                clearMountNotice()
                if act == types.actionButtonClicked or act == types.contentsClicked or act == nil then
                    sync()
                end
            end, {
                title = "Pocket 4 已连接",
                informativeText = msg,
                hasActionButton = true,
                actionButtonTitle = "立即同步",
                withdrawAfter = 0,
            })
            if notice then
                mountNotice = notice
                notice:send()
            end
        end
    end

    local function handleVolume(event, info)
        if event == hs.fs.volume.didUnmount and type(info) == "table" and info.path == VOLUME_PATH then
            cancelAutoEject()
            clearMountNotice()
            return
        end
        if event ~= hs.fs.volume.didMount then return end
        if type(info) ~= "table" or info.path ~= VOLUME_PATH then return end
        if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
        local function checkMount(allowRetry)
            status(function(result)
                if onUpdate then pcall(onUpdate, result) end
                if result.mounted and (result.pendingCount or 0) > 0 then
                    if config.pocketAutoCopy then
                        sync()
                    elseif config.pocketSync then
                        promptMount(result)
                    end
                elseif allowRetry and not result.mounted then
                    debounceTimer = hs.timer.doAfter(0.15, function()
                        debounceTimer = nil
                        checkMount(false)
                    end)
                end
            end)
        end
        -- Probe immediately on didMount (saves ~600ms); retry once only if DCIM is not ready yet.
        checkMount(true)
    end

    local function startTrioWatcher()
        if trioWatcher or not (hs.distributednotifications and hs.distributednotifications.new) then return end
        trioWatcher = hs.distributednotifications.new(function(name)
            if name == TRIO_PREFIX .. "pocketSyncStarted" or name == TRIO_PREFIX .. "pocketCleanStarted" then
                externalSyncing = true
                cancelAutoEject()
                if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
                clearMountNotice()
            elseif name == TRIO_PREFIX .. "pocketSyncFinished" then
                externalSyncing = false
                clearMountNotice()
                status(function(result)
                    if onUpdate then pcall(onUpdate, result) end
                    if result.mounted and (result.pendingCount or 0) == 0 then
                        scheduleAutoEject()
                    end
                end)
            elseif name == TRIO_PREFIX .. "pocketCleanFinished" then
                externalSyncing = false
                clearMountNotice()
                cancelAutoEject()
                status(function(result)
                    if onUpdate then pcall(onUpdate, result) end
                    if result.mounted and (result.pendingCount or 0) == 0 and (result.cleanableCount or 0) == 0 then
                        ejectVolume("已清理卡内素材并自动安全推出，可直接拔线")
                    end
                end)
            end
        end, nil, "com.lingsmbp.StatusTrio.dev.redmiair")
        if trioWatcher then trioWatcher:start() end
    end

    local function stopTrioWatcher()
        if trioWatcher then
            pcall(function() trioWatcher:stop() end)
            trioWatcher = nil
        end
        externalSyncing = false
    end

    local function setEnabled(enabled)
        if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
        if enabled then
            startTrioWatcher()
            if not watcher and hs.fs and hs.fs.volume and hs.fs.volume.new then
                watcher = hs.fs.volume.new(handleVolume)
                if watcher then watcher:start() end
            end
        else
            clearMountNotice()
            stopTrioWatcher()
            if watcher then watcher:stop(); watcher = nil end
        end
    end

    local function chooseDir(cb)
        if chooseTask then return end
        local defaultPath = expandHome(currentDest())
        local fallback = expandHome("~/Movies")
        local startDir = (hs.fs.attributes(defaultPath, "mode") == "directory") and defaultPath or fallback
        local apple = string.format(
            'POSIX path of (choose folder with prompt "选择 Pocket 4 同步目标文件夹" default location POSIX file "%s")',
            escapeAppleScript(startDir))
        chooseTask = hs.task.new("/usr/bin/osascript", function(code, out)
            chooseTask = nil
            if code == 0 then
                local chosen = (out or ""):gsub("^%s+", ""):gsub("%s+$", "")
                if chosen ~= "" then
                    if cb then cb(collapseHome(chosen)) end
                    return
                end
            end
            if cb then cb(nil) end
        end, {"-e", apple})
        if not chooseTask or not chooseTask:start() then
            chooseTask = nil
            if cb then cb(nil) end
        end
    end

    local function openDir()
        local target = expandHome(currentDest())
        if hs.fs and hs.fs.attributes then
            pcall(function()
                if not hs.fs.attributes(target, "mode") then
                    hs.execute(string.format('/bin/mkdir -p %q', target))
                end
            end)
        end
        hs.task.new("/usr/bin/open", nil, {target}):start()
    end

    local function stop()
        setEnabled(false)
        cancelAutoEject()
        if statusTask then pcall(function() statusTask:terminate() end); statusTask = nil end
        if chooseTask then pcall(function() chooseTask:terminate() end); chooseTask = nil end
    end

    -- Always watch mount/Trio events so auto-copy and auto-eject work even when connect alerts are off.
    setEnabled(true)

    return {
        status = status,
        sync = sync,
        reset = reset,
        eject = ejectVolume,
        chooseDir = chooseDir,
        openDir = openDir,
        setEnabled = setEnabled,
        watching = function() return watcher ~= nil end,
        busy = function() return syncTask ~= nil end,
        stop = stop,
        _handleVolume = handleVolume,
        _promptMount = promptMount,
    }
end

return M
