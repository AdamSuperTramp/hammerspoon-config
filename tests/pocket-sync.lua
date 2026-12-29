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

-- 3. End-to-end Python sync.py test (YYYY-MM-DD_N numbering, original filenames, incremental reuse & reset)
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
rm -f %q/dest/2026-12-29_1/DJI_20261229090000_0001_D.MP4
# Add a second file on existing date 2026-12-30 and a new file on new date 2026-12-31
printf 'video-day2-b' > %q/vol/DCIM/DJI_002/DJI_20261230201500_0003_D.MP4
printf 'video-day3' > %q/vol/DCIM/DJI_002/DJI_20261231080000_0004_D.MP4
# Test safe card cleanup BEFORE reset: deletes ONLY verified synced files + sidecars + .Trashes, never touches dest or MISC
mkdir -p %q/vol/MISC %q/vol/.Trashes/501
printf 'misc-keep' > %q/vol/MISC/keep.txt
printf 'old-trash' > %q/vol/.Trashes/501/stale.mp4
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py sync --via direct --volume %q/vol --dest %q/dest --state %q/state.json > %q/y2.json
# Delete day3 from Mac dest so it must NOT be deleted from card
rm -f %q/dest/2026-12-31_3/DJI_20261231080000_0004_D.MP4
/opt/homebrew/bin/python3 -B %q/tools/pocket/sync.py clean --volume %q/vol --dest %q/dest --state %q/state.json > %q/c1.json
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
assert y1["ok"] and y1["copied"] == 2 and y1["folders"] == ["2026-12-29_1", "2026-12-30_2"], y1
assert (tmp / "dest/2026-12-30_2/DJI_20261230101500_0002_D.JPG").is_file()
assert not (tmp / "dest/2026-12-29_1/DJI_20261229090000_0001_D.LRF").exists()
assert not (tmp / "dest/2026-12-29_1/DJI_20261229090000_0001_D.SRT").exists()
# Existing 2026-12-30_2 reused, new 2026-12-31 gets _3, deleted day1 file NOT re-copied
assert y2["ok"] and y2["copied"] == 2 and y2["folders"] == ["2026-12-30_2", "2026-12-31_3"], y2
assert (tmp / "dest/2026-12-30_2/DJI_20261230201500_0003_D.MP4").is_file()
assert not (tmp / "dest/2026-12-29_1/DJI_20261229090000_0001_D.MP4").exists()
# Only the 2 day2 files are BOTH in ledger AND still on Mac dest -> deleted from card; day1 & day3 (missing on Mac) MUST stay on card
assert c1["ok"] and c1["cleaned"] and c1["deletedMedia"] == 2 and c1["trashesFreedBytes"] == len("old-trash"), c1
assert (tmp / "vol/DCIM/DJI_001/DJI_20261229090000_0001_D.MP4").is_file()
assert (tmp / "vol/DCIM/DJI_002/DJI_20261231080000_0004_D.MP4").is_file()
assert not (tmp / "vol/DCIM/DJI_002/DJI_20261230101500_0002_D.JPG").exists()
assert not (tmp / "vol/DCIM/DJI_002/DJI_20261230201500_0003_D.MP4").exists()
assert (tmp / "vol/MISC/keep.txt").is_file()
assert (tmp / "vol/DCIM/DJI_001").is_dir()
assert (tmp / "dest/2026-12-30_2/DJI_20261230101500_0002_D.JPG").is_file()
assert (tmp / "dest/2026-12-30_2/DJI_20261230201500_0003_D.MP4").is_file()
assert not (tmp / "vol/.Trashes/501/stale.mp4").exists()
# After reset, remaining 2 files on card (day1 & day3) become pending
assert r1["reset"] is True and r1["importedCount"] == 0 and r1["pendingCount"] == 2, r1
'
rm -rf %q
]], tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp, tmp, tmp,
    tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp,
    root, tmp, tmp, tmp, tmp,
    root, tmp, tmp, tmp, tmp,
    tmp, tmp)
local out, ok = hs.execute(cmd)
assert(ok, "python sync test failed: " .. tostring(out))

return "PASS pocket sync settings, native notice, YYYY-MM-DD_N folders and reset"
