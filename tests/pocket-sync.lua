local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")

-- 1. Settings validation for pocketSync and pocketDest
local stored
local env = {
    print = function() end,
    hs = {
        settings = {
            get = function() return stored end,
            set = function(_, v) stored = v end,
            clear = function() stored = nil end,
        },
    },
}
setmetatable(env, {__index = _G})
local loadPrefs = assert(loadfile(root .. "/core/air-settings.lua", "t", env))
local p = loadPrefs({})
assert(p.values.pocketSync == true and p.values.pocketDest == "" and p.values.pocketAutoDelete == false)
local v = {}
for k, val in pairs(p.values) do v[k] = val end
v.pocketDest = "~/Movies/PocketBackup"
assert(p.save(v) and stored.pocketDest == "~/Movies/PocketBackup")
v.pocketDest = "/tmp/pocket-test"
assert(p.save(v) and stored.pocketDest == "/tmp/pocket-test")
for _, bad in ipairs({"relative/path", "~/../escape", "/tmp/bad\npath", string.rep("/a", 150), 123}) do
    v.pocketDest = bad
    assert(not p.save(v), "expected invalid pocketDest: " .. tostring(bad))
end
v.pocketDest = ""
v.pocketSync = false
assert(p.save(v) and stored.pocketSync == false and stored.pocketDest == nil)

-- Mac mini must not expose pocketSync / pocketDest
local miniPrefs = loadPrefs({profile = "mac-mini"})
assert(miniPrefs.values.pocketSync == nil and miniPrefs.values.pocketDest == nil and miniPrefs.values.pocketAutoDelete == nil)

-- 2. Module watcher lifecycle, native notification & helpers
local mod = dofile(root .. "/modules/pocket-sync.lua")
assert(mod.formatBytes(512) == "512 B")
assert(mod.formatBytes(2048) == "2 KB")
assert(mod.formatBytes(21879984) == "20.9 MB")

local watcherStarted, watcherStopped, noticeSent = 0, 0, 0
local statusRan, noticeAttrs = false, nil
local fakeHs = {
    fs = {
        volume = {
            didMount = "didMount",
            didUnmount = "didUnmount",
            new = function()
                return {
                    start = function() watcherStarted = watcherStarted + 1 end,
                    stop = function() watcherStopped = watcherStopped + 1 end,
                }
            end,
        },
        attributes = function() return nil end,
    },
    notify = {
        activationTypes = {actionButtonClicked = 2, contentsClicked = 1},
        new = function(_, attrs)
            noticeAttrs = attrs
            return {
                send = function() noticeSent = noticeSent + 1 end,
                withdraw = function() end,
            }
        end,
    },
    timer = {
        doAfter = function()
            return {stop = function() end}
        end,
    },
    task = {new = function() statusRan = true; return nil end},
    json = {decode = function() return nil end},
}
local cfg = {pocketSync = true, pocketDest = ""}
local ctrl = mod.start(fakeHs, root, cfg)
assert(ctrl.watching() and watcherStarted == 1)
ctrl._handleVolume("didMount", {path = "/Volumes/OtherDrive"})
assert(not statusRan)
ctrl._handleVolume("didMount", {path = "/Volumes/Pocket4"})
assert(statusRan)
ctrl._promptMount({mounted = true, pendingCount = 3, pendingBytes = 1048576})
assert(noticeSent == 1 and noticeAttrs.hasActionButton == true and noticeAttrs.actionButtonTitle == "立即同步")
ctrl.setEnabled(false)
assert(not ctrl.watching() and watcherStopped == 1)
ctrl.stop()

-- 2b. Decoupling: pocketSync=false must NOT disable auto-copy, auto-copy MUST use Finder and obey pocketAutoEject
do
    local calls = {}
    local notices2 = 0
    local ejectCalls = 0
    local syncCbResult
    local pending = {}
    local function flush()
        while #pending > 0 do
            local fn = table.remove(pending, 1)
            fn()
        end
    end
    local fakeHs2 = {
        fs = {
            volume = {
                didMount = "didMount",
                didUnmount = "didUnmount",
                new = function() return {start = function() end, stop = function() end} end,
            },
            attributes = function(path)
                if path == "/Volumes/Pocket4" then return "directory" end
                return nil
            end,
        },
        notify = {
            activationTypes = {actionButtonClicked = 2, contentsClicked = 1},
            new = function()
                return {send = function() notices2 = notices2 + 1 end, withdraw = function() end}
            end,
        },
        timer = {doAfter = function() return {stop = function() end} end},
        json = {
            decode = function(s)
                if s == "STATUS_PENDING" then return {ok = true, mounted = true, pendingCount = 2, pendingBytes = 1024} end
                if s == "SYNC_DONE" then return syncCbResult end
                return nil
            end,
        },
        task = {
            new = function(bin, cb, args)
                table.insert(calls, {bin = bin, args = args})
                return {
                    start = function()
                        if bin == "/usr/sbin/diskutil" then
                            ejectCalls = ejectCalls + 1
                            table.insert(pending, function() if cb then cb(0) end end)
                        elseif args[3] == "status" then
                            table.insert(pending, function() if cb then cb(0, "STATUS_PENDING") end end)
                        elseif args[3] == "sync" then
                            table.insert(pending, function() if cb then cb(0, "SYNC_DONE") end end)
                        end
                        return true
                    end,
                }
            end,
        },
    }

    local cfg2 = {pocketSync = false, pocketDest = "", pocketAutoCopy = true, pocketAutoEject = 0}
    local ctrl2 = mod.start(fakeHs2, root, cfg2)
    assert(ctrl2.watching(), "watcher must stay active when pocketSync is false")
    syncCbResult = {ok = true, mounted = true, copied = 2, copiedBytes = 1024, pendingCount = 0}
    ctrl2._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(#calls == 2, "expected status then sync, got " .. #calls)
    local hasFinderVia = false
    for i, a in ipairs(calls[2].args) do
        if a == "--via" and calls[2].args[i + 1] == "finder" then hasFinderVia = true end
    end
    assert(hasFinderVia, "auto-copy must run via finder so Finder window and progress bar appear")
    assert(ejectCalls == 0, "auto-copy must obey pocketAutoEject=0 and not force eject")

    -- Immediate eject (pocketAutoEject=1) ejects right away without timer
    calls, ejectCalls = {}, 0
    cfg2.pocketAutoEject = 1
    ctrl2._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(ejectCalls == 1, "pocketAutoEject=1 must eject immediately after sync completes")

    -- Auto-clean after error-free auto-copy (runs clean, ejects only when clean succeeds with 0 cleanable)
    calls, ejectCalls = {}, 0
    local cleanCbResult = {ok = true, mounted = true, deletedMedia = 2, cleanableCount = 0}
    local sentNotices, shownBanners, playedSounds = {}, {}, {}
    local timerDelays = {}
    local fakeHs3 = {
        fs = fakeHs2.fs,
        mouse = {
            getCurrentScreen = function()
                return {fullFrame = function() return {x = 0, y = 0, w = 1440, h = 900} end}
            end,
        },
        canvas = {
            new = function(rect)
                local obj = {rect = rect}
                function obj:level() return self end
                function obj:behavior() return self end
                function obj:show(fade) obj.fade = fade; table.insert(shownBanners, obj) end
                function obj:delete() end
                return obj
            end,
        },
        sound = {
            getByFile = function(path)
                local s = {path = path}
                function s:volume(v) self.vol = v end
                function s:play() table.insert(playedSounds, {path = self.path, vol = self.vol}) end
                return s
            end,
        },
        notify = {
            activationTypes = {actionButtonClicked = 2, contentsClicked = 1},
            new = function(arg1, arg2)
                local attrs = arg2 or arg1
                return {
                    send = function() table.insert(sentNotices, attrs) end,
                    withdraw = function() end,
                }
            end,
        },
        timer = {
            doAfter = function(d)
                table.insert(timerDelays, d)
                return {stop = function() end}
            end,
        },
        json = {
            decode = function(s)
                if s == "STATUS_PENDING" then return {ok = true, mounted = true, pendingCount = 2, pendingBytes = 1024} end
                if s == "SYNC_DONE" then return {ok = true, mounted = true, copied = 2, copiedBytes = 1024, pendingCount = 0} end
                if s == "SYNC_ZERO" then return {ok = true, mounted = true, copied = 0, copiedBytes = 0, pendingCount = 0} end
                if s == "CLEAN_DONE" then return cleanCbResult end
                return nil
            end,
        },
        task = {
            new = function(bin, cb, args)
                table.insert(calls, {bin = bin, args = args})
                return {
                    start = function()
                        if bin == "/usr/sbin/diskutil" then
                            ejectCalls = ejectCalls + 1
                            table.insert(pending, function() if cb then cb(0) end end)
                        elseif args[3] == "status" then
                            table.insert(pending, function() if cb then cb(0, "STATUS_PENDING") end end)
                        elseif args[3] == "sync" then
                            table.insert(pending, function() if cb then cb(0, syncCbResult) end end)
                        elseif args[3] == "clean" then
                            table.insert(pending, function() if cb then cb(0, "CLEAN_DONE") end end)
                        end
                        return true
                    end,
                }
            end,
        },
    }
    local cfg3 = {pocketSync = false, pocketDest = "", pocketAutoCopy = true, pocketAutoDelete = true, pocketAutoEject = 1}
    local ctrl3 = mod.start(fakeHs3, root, cfg3)
    calls, ejectCalls, sentNotices, shownBanners, playedSounds, timerDelays = {}, 0, {}, {}, {}, {}
    syncCbResult = "SYNC_DONE"
    ctrl3._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(#calls == 4 and calls[2].args[3] == "sync" and calls[3].args[3] == "clean" and ejectCalls == 1,
        "auto-delete must run status->sync->clean->eject")
    assert(#sentNotices == 1 and sentNotices[1].withdrawAfter == 0,
        "auto-clean + immediate eject must send exactly 1 persistent merged notification, got " .. #sentNotices)
    assert(#shownBanners == 1 and shownBanners[1].fade == 0.08 and timerDelays[1] == 2,
        "success must show 1 OCR-style banner for 2s")
    assert(#playedSounds == 1 and playedSounds[1].path:find("Glass.aiff") and playedSounds[1].vol == 0.3,
        "success must play Glass.aiff at volume 0.3")

    -- Auto-clean + delayed eject (30s): 1 notification saying 30 秒后自动推出 + 2s banner + Glass sound
    calls, ejectCalls, sentNotices, shownBanners, playedSounds, timerDelays = {}, 0, {}, {}, {}, {}
    cfg3.pocketAutoEject = 30
    ctrl3._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(ejectCalls == 0 and #sentNotices == 1 and sentNotices[1].informativeText:find("30 秒后自动推出"),
        "auto-clean + delayed eject must notify with delay text")
    assert(#shownBanners == 1 and #playedSounds == 1, "delayed eject must show 2s banner with Glass sound")
    cfg3.pocketAutoEject = 1

    -- If clean reports skipped/error, must NOT auto-eject and must stay muted (3s warning banner)
    calls, ejectCalls, sentNotices, shownBanners, playedSounds, timerDelays = {}, 0, {}, {}, {}, {}
    cleanCbResult = {ok = false, mounted = true, deletedMedia = 1, cleanableCount = 1, error = "skipped"}
    ctrl3._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(#calls == 3 and calls[3].args[3] == "clean" and ejectCalls == 0,
        "failed/partial auto-clean must NOT auto-eject")
    assert(#shownBanners == 1 and timerDelays[1] == 3 and #playedSounds == 0,
        "warning banner must stay 3s and stay silent")

    -- If sync copied 0 new files, must NOT auto-clean
    calls, ejectCalls = {}, 0
    syncCbResult = "SYNC_ZERO"
    ctrl3._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(#calls == 2 and calls[2].args[3] == "sync" and ejectCalls == 0,
        "copied==0 must NOT trigger auto-clean or auto-eject")
    ctrl3.stop()

    -- Eject retry: first attempt busy -> retries after 1.5s and succeeds with 1 success notice + Glass sound
    do
        local retryTimers = {}
        local ejectAttempts = 0
        local rNotices, rBanners, rSounds = {}, {}, {}
        local ejectCodes = {1, 0}
        local fakeHsR = {
            fs = fakeHs2.fs,
            mouse = fakeHs3.mouse,
            canvas = {
                new = function(rect)
                    local obj = {rect = rect}
                    function obj:level() return self end
                    function obj:behavior() return self end
                    function obj:show(fade) obj.fade = fade; table.insert(rBanners, obj) end
                    function obj:delete() end
                    return obj
                end,
            },
            sound = {
                getByFile = function(path)
                    local s = {path = path}
                    function s:volume(v) self.vol = v end
                    function s:play() table.insert(rSounds, {path = self.path, vol = self.vol}) end
                    return s
                end,
            },
            notify = {
                new = function(arg1, arg2)
                    local attrs = arg2 or arg1
                    return {send = function() table.insert(rNotices, attrs) end, withdraw = function() end}
                end,
            },
            timer = {
                doAfter = function(delay, fn)
                    table.insert(retryTimers, {delay = delay, fn = fn})
                    return {stop = function() end}
                end,
            },
            json = fakeHs2.json,
            task = {
                new = function(bin, cb)
                    return {
                        start = function()
                            if bin == "/usr/sbin/diskutil" then
                                ejectAttempts = ejectAttempts + 1
                                local code = ejectCodes[ejectAttempts] or 1
                                table.insert(pending, function() if cb then cb(code) end end)
                            end
                            return true
                        end,
                    }
                end,
            },
        }
        local ctrlR = mod.start(fakeHsR, root, {pocketSync = true, pocketDest = ""})
        ctrlR.eject("done", "Pocket 4 已完成，可拔线", "已同步 2 个")
        flush()
        assert(ejectAttempts == 1 and #rNotices == 0 and #retryTimers == 1 and retryTimers[1].delay == 1.5,
            "first eject busy must schedule a 1.5s retry without warning")
        local retryFn = table.remove(retryTimers, 1).fn
        retryFn()
        flush()
        assert(ejectAttempts == 2 and #rNotices == 1 and rNotices[1].title == "Pocket 4 已完成，可拔线",
            "second eject success must send 1 merged success notification")
        assert(#rBanners == 1 and #rSounds == 1, "retry success must show 1 banner with chime")

        -- Both attempts fail -> 1 muted warning notification + 3s banner
        ejectAttempts, ejectCodes = 0, {1, 1}
        rNotices, rBanners, rSounds, retryTimers = {}, {}, {}, {}
        ctrlR.eject("done", "Pocket 4 已完成，可拔线", "已同步 2 个")
        flush()
        local retryFn2 = table.remove(retryTimers, 1).fn
        retryFn2()
        flush()
        assert(ejectAttempts == 2 and #rNotices == 1 and rNotices[1].title == "Pocket 4 暂无法自动推出",
            "two failed ejects must emit 1 warning notification")
        assert(#rBanners == 1 and #rSounds == 0 and retryTimers[1].delay == 3,
            "failed eject warning must show 3s banner and stay silent")
        ctrlR.stop()
    end

    -- When both pocketAutoCopy and pocketSync are false, mount refreshes status without alert or sync
    calls, notices2 = {}, 0
    cfg2.pocketAutoCopy = false
    ctrl2._handleVolume("didMount", {path = "/Volumes/Pocket4"})
    flush()
    assert(#calls == 1 and calls[1].args[3] == "status", "expected status-only probe")
    assert(notices2 == 0, "must not send mount alert when pocketSync is false")
    ctrl2.stop()
end

-- 3. End-to-end Python sync.py test (YYYY-MM-DD folders, original filenames, incremental reuse & reset)
local tmp = string.format("/tmp/hs-pocket-test-%d", os.time())
local cmd = string.format([[
set -euo pipefail
rm -rf %q
mkdir -p %q/vol/DCIM/DJI_001 %q/vol/DCIM/DJI_002 %q/dest
printf 'video-day1' > %q/vol/DCIM/DJI_001/DJI_20261229090000_0001_D.MP4
printf 'low-res-proxy' > %q/vol/DCIM/DJI_001/DJI_20261229090000_0001_D.LRF
printf 'subtitle-meta' > %q/vol/DCIM/DJI_001/DJI_20261229090000_0001_D.SRT
printf 'photo-day2' > %q/vol/DCIM/DJI_002/DJI_20261230101500_0002_D.JPG
printf 'hidden' > %q/vol/DCIM/DJI_001/._DJI_20261229090000_0001_D.MP4

/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py status --volume %q/vol --dest %q/dest --state %q/state.json > %q/s1.json
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py sync --via direct --volume %q/vol --dest %q/dest --state %q/state.json > %q/y1.json

# Delete one file from dest; ledger must still skip it
rm -f %q/dest/2026-12-29/DJI_20261229090000_0001_D.MP4
# Existing themed folder must NOT hijack new imports for the same date
mkdir -p %q/dest/2026-12-30_主题
# Add a valid minimal MP4 on existing date 2026-12-30, an invalid MP4 on 2026-12-30, and a new file on 2026-12-31
/opt/homebrew/bin/python3 -B -c '
import pathlib, struct
def box(t, payload): return struct.pack(">I4s", len(payload) + 8, t) + payload
ftyp = box(b"ftyp", b"isom" + struct.pack(">I", 0) + b"isom")
mdat = box(b"mdat", b"\x00" * 32)
mvhd = box(b"mvhd", struct.pack(">B3sIIII", 0, b"\x00\x00\x00", 0, 0, 1000, 5000) + b"\x00" * 80)
hdlr = box(b"hdlr", struct.pack(">B3sI4s", 0, b"\x00\x00\x00", 0, b"vide") + b"\x00" * 12)
trak = box(b"trak", box(b"mdia", hdlr))
moov = box(b"moov", mvhd + trak)
pathlib.Path(%q + "/vol/DCIM/DJI_002/DJI_20261230201500_0003_D.MP4").write_bytes(ftyp + mdat + moov)
'
printf 'NOT_A_VALID_MP4' > %q/vol/DCIM/DJI_002/DJI_20261230203000_0005_D.MP4
printf 'video-day3' > %q/vol/DCIM/DJI_002/DJI_20261231080000_0004_D.MP4
# Test safe card cleanup BEFORE reset:
# - deletes ONLY verified synced files + sidecars
# - preserves .Trashes (never silently wipes unsynced trashed files)
# - skips files whose Mac copy has same size but tampered head/mid/tail 64 KB
# - skips .MP4 files whose container box structure is invalid
mkdir -p %q/vol/MISC %q/vol/.Trashes/501
printf 'misc-keep' > %q/vol/MISC/keep.txt
printf 'old-trash' > %q/vol/.Trashes/501/stale.mp4
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py sync --via direct --volume %q/vol --dest %q/dest --state %q/state.json > %q/y2.json
# Delete day3 from Mac dest so it must NOT be deleted from card
rm -f %q/dest/2026-12-31/DJI_20261231080000_0004_D.MP4
# Corrupt day2-a on Mac with identical byte length (must be caught by sample digest and KEPT on card!)
printf 'CORRUPTED!' > %q/dest/2026-12-30/DJI_20261230101500_0002_D.JPG
# Test concurrent lock blocks clean
/opt/homebrew/bin/python3 -B -c '
import fcntl, json, pathlib, subprocess, sys
tmp = pathlib.Path(%q)
lock_path = tmp / "state.json.lock"
with lock_path.open("w") as lf:
    fcntl.flock(lf.fileno(), fcntl.LOCK_EX | fcntl.LOCK_NB)
    p = subprocess.run([sys.executable, "-B", %q + "/tools/pocket/sync.py", "clean", "--volume", str(tmp / "vol"), "--dest", str(tmp / "dest"), "--state", str(tmp / "state.json")], capture_output=True, text=True)
    res = json.loads(p.stdout)
    assert res["ok"] is False and res.get("syncing") is True, res
    p2 = subprocess.run([sys.executable, "-B", %q + "/tools/pocket/sync.py", "status", "--volume", str(tmp / "vol"), "--dest", str(tmp / "dest"), "--state", str(tmp / "state.json")], capture_output=True, text=True)
    res2 = json.loads(p2.stdout)
    assert res2.get("syncing") is True, res2
'
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py clean --volume %q/vol --dest %q/dest --state %q/state.json > %q/c1.json || true
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py reset --volume %q/vol --dest %q/dest --state %q/state.json > %q/r1.json

/opt/homebrew/bin/python3 -B -c '
import json, pathlib
tmp = pathlib.Path(%q)
s1 = json.loads((tmp / "s1.json").read_text())
y1 = json.loads((tmp / "y1.json").read_text())
y2 = json.loads((tmp / "y2.json").read_text())
c1 = json.loads((tmp / "c1.json").read_text())
r1 = json.loads((tmp / "r1.json").read_text())
assert s1["mounted"] and s1["pendingCount"] == 2, s1
assert y1["ok"] and y1["copied"] == 2 and y1["folders"] == ["2026-12-29", "2026-12-30"], y1
assert (tmp / "dest/2026-12-30/DJI_20261230101500_0002_D.JPG").is_file()
assert not (tmp / "dest/2026-12-29/DJI_20261229090000_0001_D.LRF").exists()
assert not (tmp / "dest/2026-12-29/DJI_20261229090000_0001_D.SRT").exists()
# Existing 2026-12-30 reused (2026-12-30_主题 untouched), new 2026-12-31 gets plain date, deleted day1 NOT re-copied
assert y2["ok"] and y2["copied"] == 3 and y2["folders"] == ["2026-12-30", "2026-12-31"], y2
assert (tmp / "dest/2026-12-30/DJI_20261230201500_0003_D.MP4").is_file()
assert not (tmp / "dest/2026-12-30_主题/DJI_20261230201500_0003_D.MP4").exists()
assert not (tmp / "dest/2026-12-29/DJI_20261229090000_0001_D.MP4").exists()
# Only day2-b (valid MP4 + sample digest) passes and is deleted!
# day1 & day3 (missing on Mac), day2-a (corrupted content), and bad-mp4 (invalid MP4 container) MUST stay!
assert c1["cleaned"] and c1["deletedMedia"] == 1 and c1["skippedVerify"] == 2 and c1["trashesFreedBytes"] == 0, c1
assert c1["ok"] is False and "指纹或容器校验" in c1["error"], c1
assert (tmp / "vol/DCIM/DJI_001/DJI_20261229090000_0001_D.MP4").is_file()
assert (tmp / "vol/DCIM/DJI_002/DJI_20261231080000_0004_D.MP4").is_file()
assert (tmp / "vol/DCIM/DJI_002/DJI_20261230101500_0002_D.JPG").is_file()
assert (tmp / "vol/DCIM/DJI_002/DJI_20261230203000_0005_D.MP4").is_file()
assert not (tmp / "vol/DCIM/DJI_002/DJI_20261230201500_0003_D.MP4").exists()
assert (tmp / "vol/MISC/keep.txt").is_file()
assert (tmp / "vol/DCIM/DJI_001").is_dir()
assert (tmp / "dest/2026-12-30/DJI_20261230201500_0003_D.MP4").is_file()
# .Trashes MUST remain intact unless explicitly requested
assert (tmp / "vol/.Trashes/501/stale.mp4").is_file()
# After reset, 4 files remain on card (day1 & day3 pending; day2-a & bad-mp4 match dest size in fast scan_media)
assert r1["reset"] is True and r1["importedCount"] == 0 and r1["totalCount"] == 4 and r1["pendingCount"] == 2 and r1["skippedCount"] == 2, r1
'
rm -rf %q
]], tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp, tmp,
    tmp, tmp, tmp,
    tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp,
    tmp,
    tmp, root, root,
    root, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp, tmp)
local out, ok = hs.execute(cmd)
assert(ok, "python sync test failed: " .. tostring(out))

return "PASS pocket sync settings, native notice, YYYY-MM-DD folders and reset"
