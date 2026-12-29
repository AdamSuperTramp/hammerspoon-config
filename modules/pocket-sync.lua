-- Pocket 4 incremental media importer driven by hs.fs.volume mount events.
local M = {}

local VOLUME_PATH = "/Volumes/Pocket4"
local DEFAULT_DEST = "~/Movies/Pocket"
local PYTHON = "/opt/homebrew/bin/python3"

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
    local watcher, debounceTimer, statusTask, syncTask, promptTask, chooseTask

    local function currentDest()
        local d = config.pocketDest
        if type(d) ~= "string" or d == "" then return DEFAULT_DEST end
        return d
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

    local function runPython(action, cb)
        local args = {"-B", script, action, "--volume", VOLUME_PATH, "--dest", currentDest(), "--state", stateFile}
        local task = hs.task.new(PYTHON, function(code, out)
            if action == "status" then statusTask = nil else syncTask = nil end
            local ok, decoded = pcall(hs.json.decode, out or "")
            if ok and type(decoded) == "table" then
                if cb then cb(decoded) end
            else
                if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法读取 Pocket 4 同步状态"}) end
            end
        end, args)
        if not task or not task:start() then
            if action == "status" then statusTask = nil else syncTask = nil end
            if cb then cb({ok = false, mounted = false, dest = currentDest(), error = "无法启动同步脚本"}) end
            return false
        end
        if action == "status" then statusTask = task else syncTask = task end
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
        if syncTask then
            if cb then cb({ok = false, busy = "sync", dest = currentDest(), error = "正在同步中，请稍候"}) end
            return
        end
        runPython("sync", function(result)
            if result.error then
                notifyUser("Pocket 4 同步异常", result.error)
            elseif (result.copied or 0) > 0 then
                notifyUser("Pocket 4 同步完成",
                    string.format("已同步 %d 个文件（%s）到 %s", result.copied, formatBytes(result.copiedBytes), result.dest or currentDest()))
            else
                notifyUser("Pocket 4 已是最新", "没有需要新增同步的视频或照片")
            end
            if onUpdate then pcall(onUpdate, result) end
            if cb then cb(result) end
        end)
    end

    local function promptMount(info)
        if promptTask or syncTask then return end
        local count = info.pendingCount or 0
        if not info.mounted or count <= 0 then return end
        local dest = info.dest or currentDest()
        local msg = string.format("检测到 Pocket 4 有 %d 个新文件（约 %s），是否按拍摄日期增量同步到 %s？",
            count, formatBytes(info.pendingBytes), dest)
        local apple = string.format(
            'button returned of (display dialog "%s" buttons {"跳过", "立即同步"} default button "立即同步" cancel button "跳过" with title "Pocket 4 导入" giving up after 60)',
            escapeAppleScript(msg))
        promptTask = hs.task.new("/usr/bin/osascript", function(code, out)
            promptTask = nil
            local choice = (out or ""):gsub("^%s+", ""):gsub("%s+$", "")
            if code == 0 and choice == "立即同步" then
                sync()
            end
        end, {"-e", apple})
        if not promptTask or not promptTask:start() then promptTask = nil end
    end

    local function handleVolume(event, info)
        if not config.pocketSync then return end
        if event ~= hs.fs.volume.didMount then return end
        if type(info) ~= "table" or info.path ~= VOLUME_PATH then return end
        if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
        debounceTimer = hs.timer.doAfter(0.6, function()
            debounceTimer = nil
            status(function(result)
                if onUpdate then pcall(onUpdate, result) end
                if result.mounted and (result.pendingCount or 0) > 0 then
                    promptMount(result)
                end
            end)
        end)
    end

    local function setEnabled(enabled)
        if debounceTimer then debounceTimer:stop(); debounceTimer = nil end
        if enabled then
            if not watcher and hs.fs and hs.fs.volume and hs.fs.volume.new then
                watcher = hs.fs.volume.new(handleVolume)
                if watcher then watcher:start() end
            end
        else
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
        if hs.fs and hs.fs.mkdir then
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
        if statusTask then pcall(function() statusTask:terminate() end); statusTask = nil end
        if promptTask then pcall(function() promptTask:terminate() end); promptTask = nil end
        if chooseTask then pcall(function() chooseTask:terminate() end); chooseTask = nil end
    end

    setEnabled(not not config.pocketSync)

    return {
        status = status,
        sync = sync,
        chooseDir = chooseDir,
        openDir = openDir,
        setEnabled = setEnabled,
        watching = function() return watcher ~= nil end,
        busy = function() return syncTask ~= nil end,
        stop = stop,
        _handleVolume = handleVolume,
    }
end

return M
