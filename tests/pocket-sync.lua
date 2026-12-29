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
assert(p.values.pocketSync == true and p.values.pocketDest == "")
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
assert(miniPrefs.values.pocketSync == nil and miniPrefs.values.pocketDest == nil)

-- 2. Module watcher lifecycle and helpers
local mod = dofile(root .. "/modules/pocket-sync.lua")
assert(mod.formatBytes(512) == "512 B")
assert(mod.formatBytes(2048) == "2 KB")
assert(mod.formatBytes(21879984) == "20.9 MB")

local watcherStarted, watcherStopped = 0, 0
local timerCalled = false
local fakeHs = {
    fs = {
        volume = {
            didMount = "didMount",
            new = function(cb)
                return {
                    start = function() watcherStarted = watcherStarted + 1 end,
                    stop = function() watcherStopped = watcherStopped + 1 end,
                }
            end,
        },
        attributes = function() return nil end,
    },
    timer = {
        doAfter = function(_, fn)
            timerCalled = true
            return {stop = function() end}
        end,
    },
    task = {new = function() return nil end},
    json = {decode = function() return nil end},
}
local cfg = {pocketSync = true, pocketDest = ""}
local ctrl = mod.start(fakeHs, root, cfg)
assert(ctrl.watching() and watcherStarted == 1)
ctrl._handleVolume("didMount", {path = "/Volumes/OtherDrive"})
assert(not timerCalled)
ctrl._handleVolume("didMount", {path = "/Volumes/Pocket4"})
assert(timerCalled)
ctrl.setEnabled(false)
assert(not ctrl.watching() and watcherStopped == 1)
ctrl.stop()

-- 3. End-to-end Python sync.py test in isolated temp dirs (fictional files)
local tmp = string.format("/tmp/hs-pocket-test-%d", os.time())
local cmd = string.format([[
set -euo pipefail
rm -rf %q
mkdir -p %q/vol/DCIM/DJI_001 %q/vol/DCIM/DJI_002 %q/dest
printf 'video-data-1' > %q/vol/DCIM/DJI_001/DJI_20261230002028_0001_D.MP4
printf 'low-res-proxy' > %q/vol/DCIM/DJI_001/DJI_20261230002028_0001_D.LRF
printf 'subtitle-meta' > %q/vol/DCIM/DJI_001/DJI_20261230002028_0001_D.SRT
printf 'photo-data-2' > %q/vol/DCIM/DJI_002/DJI_20261231101500_0002_D.JPG
printf 'hidden' > %q/vol/DCIM/DJI_001/._DJI_20261230002028_0001_D.MP4
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py status --volume %q/vol --dest %q/dest --state %q/state.json > %q/s1.json
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py sync --volume %q/vol --dest %q/dest --state %q/state.json > %q/y1.json
rm -f %q/dest/2026-12-30/DJI_20261230002028_0001_D.MP4
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py status --volume %q/vol --dest %q/dest --state %q/state.json > %q/s2.json
/opt/homebrew/bin/python3 -B -c '
import json, pathlib
tmp = pathlib.Path(%q)
s1 = json.loads((tmp / "s1.json").read_text())
y1 = json.loads((tmp / "y1.json").read_text())
s2 = json.loads((tmp / "s2.json").read_text())
assert s1["mounted"] and s1["pendingCount"] == 2 and s1["totalCount"] == 2, s1
assert y1["ok"] and y1["copied"] == 2 and y1["pendingCount"] == 0, y1
assert (tmp / "dest/2026-12-31/DJI_20261231101500_0002_D.JPG").is_file()
assert not (tmp / "dest/2026-12-30/DJI_20261230002028_0001_D.LRF").exists()
assert not (tmp / "dest/2026-12-30/DJI_20261230002028_0001_D.SRT").exists()
assert s2["pendingCount"] == 0 and s2["skippedCount"] == 2, s2
'
rm -rf %q
]], tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp,
    root, tmp, tmp, tmp, tmp,
    tmp, tmp)
local out, ok = hs.execute(cmd)
assert(ok, "python sync test failed: " .. tostring(out))

return "PASS pocket sync settings, watcher lifecycle and incremental date-grouped import"
