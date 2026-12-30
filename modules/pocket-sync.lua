-- Pocket 4 incremental media importer driven by hs.fs.volume mount events.
local EJECT_RETRY_DELAY = 1.5
local EJECT_MAX_ATTEMPTS = 2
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
    local banner = dofile(root .. "/core/banner.lua").new(hs, config)
    local externalSyncing = false

    local function dismissBanner(fade)
        banner.dismiss(fade)
    end

    local function showBanner(text, opts)
        opts = opts or {}
        banner.show(text, {
            minWidth = 140,
            duration = opts.warn and 3 or 2,
            sound = not opts.warn,
            warn = opts.warn,
        })
    end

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

    local function formatEjectDelay(delay)
        delay = tonumber(delay) or 0
        if delay <= 0 then return "保留连接" end
        if delay == 1 then return "立即推出" end
        if delay < 60 then return string.format("%d 秒后自动推出", delay) end
        return string.format("%d 分钟后自动推出", math.floor(delay / 60))
    end

    local function notifyUser(title, text, opts)
        opts = opts or {}
        local hudPrefix = opts.warn and "⚠️ " or "✅ "
        if hs.notify and hs.notify.new then
            pcall(function()
                hs.notify.new({
                    title = title,
                    informativeText = text,
                    withdrawAfter = opts.persist == false and 5 or 0,
                }):send()
            end)
        end
        if opts.hud ~= false then
            pcall(showBanner, hudPrefix .. title, opts)
        end
    end

    local function ejectVolume(reasonText, summaryTitle, summaryText, attempt)
        attempt = attempt or 1
        cancelAutoEject()
        if ejectTask or syncTask or externalSyncing then return end
        if not (hs.fs and hs.fs.attributes and hs.fs.attributes(VOLUME_PATH, "mode") == "directory") then
            return
        end
        ejectTask = hs.task.new("/usr/sbin/diskutil", function(code)
            ejectTask = nil
            if code == 0 then
                clearMountNotice()
                local title = summaryTitle or "Pocket 4 已安全推出"
                local body = summaryText and (summaryText .. " · 已安全推出") or (reasonText or "可以拔掉数据线了")
                notifyUser(title, body, {persist = true, hud = true})
                notifyTrio("pocketChanged")
            elseif attempt < EJECT_MAX_ATTEMPTS
                and hs.fs and hs.fs.attributes
                and hs.fs.attributes(VOLUME_PATH, "mode") == "directory"
                and hs.timer and hs.timer.doAfter then
                ejectTimer = hs.timer.doAfter(EJECT_RETRY_DELAY, function()
                    ejectTimer = nil
                    ejectVolume(reasonText, summaryTitle, summaryText, attempt + 1)
                end)
            else
                local body = summaryText and (summaryText .. "；磁盘正被占用，请稍后手动推出") or "磁盘正被其他程序占用，请稍后手动推出"
                notifyUser("Pocket 4 暂无法自动推出", body, {persist = true, hud = true, warn = true})
            end
        end, {"eject", VOLUME_PATH})
        if not ejectTask or not ejectTask:start() then ejectTask = nil end
    end

    local function scheduleAutoEject(summaryTitle, summaryText)
        cancelAutoEject()
        local delay = tonumber(config.pocketAutoEject) or 0
        if delay <= 0 then
            if summaryTitle then
                notifyUser(summaryTitle, (summaryText or "") .. "（保留连接）", {persist = true, hud = true})
            end
            return
        end
        if delay <= 1 then
            local title = summaryTitle and summaryTitle:gsub("同步并清理$", "完成，可拔线"):gsub("同步完成$", "已同步，可拔线"):gsub("已清理$", "已清理，可拔线")
                or "Pocket 4 已完成，可拔线"
            if title == summaryTitle then title = "Pocket 4 已完成，可拔线" end
            ejectVolume("可以拔掉数据线了", title, summaryText)
            return
        end
        if summaryTitle then
            notifyUser(summaryTitle, (summaryText or "") .. "（" .. formatEjectDelay(delay) .. "）", {persist = true, hud = true})
        end
        ejectTimer = hs.timer.doAfter(delay, function()
            ejectTimer = nil
            ejectVolume("可以拔掉数据线了", "Pocket 4 已安全推出", nil)
        end)
    end

    local function runPython(action, cb, via)
        local args = {"-B", script, action, "--volume", VOLUME_PATH, "--dest", currentDest(), "--state", stateFile}
        if action == "sync" then
            table.insert(args, "--via")
            table.insert(args, via or "finder")
        end
        local task = hs.task.new(PYTHON, function(_, out)
            if action == "sync" or action == "clean" then syncTask = nil else statusTask = nil end
            local ok, decoded = pcall(hs.json.decode, out or "")
            if ok and type(decoded) == "table" then
                if cb then cb(decoded) end
            else
                if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法读取 Pocket 4 同步状态"}) end
            end
        end, args)
        if not task or not task:start() then
            if action == "sync" or action == "clean" then syncTask = nil else statusTask = nil end
            if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法启动同步脚本"}) end
            return false
        end
        if action == "sync" or action == "clean" then syncTask = task else statusTask = task end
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

    local function sync(cb, fromAutoMount)
        clearMountNotice()
        cancelAutoEject()
        if syncTask then
            if cb then cb({ok = false, busy = "sync", dest = currentDest(), error = "正在同步中，请稍候"}) end
            return
        end
        local function finish(result)
            notifyTrio("hsSyncFinished")
            notifyTrio("pocketChanged")
            if onUpdate then pcall(onUpdate, result) end
            if cb then cb(result) end
        end
        notifyTrio("hsSyncStarted")
        local started = runPython("sync", function(result)
            if result.error then
                notifyUser("Pocket 4 同步异常", result.error, {warn = true})
                finish(result)
                return
            end
            if result.canceled then
                if (result.copied or 0) > 0 then
                    notifyUser("Pocket 4 同步已取消", string.format("已完成 %d 个文件（%s）", result.copied, formatBytes(result.copiedBytes)), {warn = true})
                else
                    notifyUser("Pocket 4 同步已取消", "未导入新文件", {warn = true})
                end
                finish(result)
                return
            end
            if (result.copied or 0) <= 0 then
                notifyUser("Pocket 4 暂无新素材", "没有需要新增同步的视频或照片", {hud = true})
                finish(result)
                return
            end

            local copySummary = string.format("已同步 %d 个（%s）",
                result.copied, formatBytes(result.copiedBytes))
            local shouldAutoClean = fromAutoMount
                and config.pocketAutoCopy
                and config.pocketAutoDelete
                and result.ok ~= false
                and (result.pendingCount or 0) == 0
            if shouldAutoClean then
                local cleanStarted = runPython("clean", function(cleanRes)
                    if cleanRes.ok and (cleanRes.cleanableCount or 0) == 0 then
                        local merged = string.format("%s · 已校验清理 %d 个", copySummary, cleanRes.deletedMedia or 0)
                        scheduleAutoEject("Pocket 4 已同步并清理", merged)
                    else
                        notifyUser("Pocket 4 已同步，部分未清理",
                            cleanRes.error or "仍有未通过校验的文件，已保留在卡内且未自动推出", {warn = true})
                    end
                    finish(cleanRes)
                end)
                if not cleanStarted then
                    notifyUser("Pocket 4 已同步，未启动自动清理", copySummary, {warn = true})
                    finish(result)
                end
                return
            end

            if (result.pendingCount or 0) == 0 then
                scheduleAutoEject("Pocket 4 同步完成", copySummary)
            else
                notifyUser("Pocket 4 同步完成", copySummary .. string.format("（仍有 %d 个待同步）", result.pendingCount))
            end
            finish(result)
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
                        sync(nil, true)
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
        trioWatcher = hs.distributednotifications.new(function(name, _, userInfo)
            local info = type(userInfo) == "table" and userInfo or {}
            if name == TRIO_PREFIX .. "pocketSyncStarted" or name == TRIO_PREFIX .. "pocketCleanStarted" then
                externalSyncing = true
                cancelAutoEject()
                if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
                clearMountNotice()
            elseif name == TRIO_PREFIX .. "pocketSyncFinished" then
                externalSyncing = false
                clearMountNotice()
                if info.error and tostring(info.error) ~= "" then
                    notifyUser("Pocket 4 同步异常", tostring(info.error), {warn = true})
                    return
                end
                if info.canceled then
                    notifyUser("Pocket 4 同步已取消", "未完成全部同步", {warn = true})
                    return
                end
                local copied = tonumber(info.copied) or 0
                local copiedBytes = tonumber(info.copiedBytes) or 0
                local summary = copied > 0
                    and string.format("已同步 %d 个（%s）", copied, formatBytes(copiedBytes))
                    or "暂无新素材需要同步"
                status(function(result)
                    if onUpdate then pcall(onUpdate, result) end
                    if copied > 0 and result.mounted and (result.pendingCount or 0) == 0 then
                        scheduleAutoEject("Pocket 4 同步完成", summary)
                    else
                        notifyUser(copied > 0 and "Pocket 4 同步完成" or "Pocket 4 暂无新素材", summary)
                    end
                end)
            elseif name == TRIO_PREFIX .. "pocketCleanFinished" then
                externalSyncing = false
                clearMountNotice()
                cancelAutoEject()
                local deleted = tonumber(info.deletedMedia) or 0
                local summary = deleted > 0
                    and string.format("已校验清理 %d 个卡内素材", deleted)
                    or "卡内已同步素材已清理"
                if info.error and tostring(info.error) ~= "" then
                    notifyUser("Pocket 4 部分未清理", tostring(info.error), {warn = true})
                    status(function(result) if onUpdate then pcall(onUpdate, result) end end)
                    return
                end
                status(function(result)
                    if onUpdate then pcall(onUpdate, result) end
                    if result.mounted and (result.pendingCount or 0) == 0 and (result.cleanableCount or 0) == 0 then
                        ejectVolume("可以拔掉数据线了", "Pocket 4 已清理，可拔线", summary)
                    else
                        notifyUser("Pocket 4 清理完成", summary)
                    end
                end)
            elseif name == TRIO_PREFIX .. "pocketEjected" then
                clearMountNotice()
                cancelAutoEject()
                notifyUser("Pocket 4 已安全推出", "可以拔掉数据线了")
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
        dismissBanner(0)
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
