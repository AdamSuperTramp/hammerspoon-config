-- Only allow typed user preferences. Never serialize the host config.
local config = ...
local root=debug.getinfo(1,"S").source:match("^@(.+)/core/")
local mouseKeys=dofile(root.."/core/mouse-keys.lua")
local key = "airCenter.v1"
local defaults = {
    mouseFix=false, mouseReverse=true, mouseSpeed=3, mousePrecise=true, mouseHorizontal=true, mouseZoom=true,
    mouse3Click="native", mouse4Click="cmd+v", mouse5Click="ocr",
    mouse3Double="none", mouse4Double="none", mouse5Double="none",
    mouse3Hold="none", mouse4Hold="none", mouse5Hold="ctrl+a",
    finderZoom=config.finderZoom ~= false, finderModifier="ctrl", finderStep=12, reverse=false,
    ocr=true, ocrKey="A", sound=true, duration=1.5,
    sources=true, firstKey=1, brightness=true, brightnessStep=5, volume=true, volumeStep=2,
    autoAudio=not not config.autoAudio, speakerMode=not not config.speakerMode,
    lockSpeaker=config.lockSpeaker ~= false,
    autoSource=config.autoSource ~= false,
    dockGap=not not config.dockGap, dockAnchor=not not config.dockAnchor,
    pocketSync=config.pocketSync ~= false, pocketDest="", pocketAutoEject=60, pocketAutoCopy=false, pocketAutoDelete=false,
}
local options = {
    mouseSpeed={0,1,2,3},
    finderModifier={"ctrl","alt"}, finderStep={4,8,12,16,20,24}, ocrKey={"A","R","T","X","Z"},
    duration={0.8,1.5,2,3}, firstKey={1,5}, brightnessStep={5,10,15,20}, volumeStep={1,2,3,5,10},
    pocketAutoEject={0,1,30,60,180,300},
}
if config.profile == "mac-mini" then
    -- The mini profile owns its existing LAN controls and wake behaviour.
    for _, key in ipairs({"sources", "firstKey", "brightness", "brightnessStep", "volume", "volumeStep",
                          "autoAudio", "speakerMode", "autoSource", "lockSpeaker", "dockGap", "dockAnchor",
                          "pocketSync", "pocketDest", "pocketAutoEject", "pocketAutoCopy", "pocketAutoDelete"}) do
        defaults[key], options[key] = nil, nil
    end
end
local function valid(k,v)
    if type(k)~="string" then return false end
    if defaults[k] and k:match("^mouse[345]%u") then
        if type(v)~="string" or #v>40 then return false end
        if v=="none" or v=="ocr" or (v=="native" and k:match("Click$")) then return true end
        return mouseKeys.parse(v)~=nil
    end
    if k == "pocketDest" and defaults[k] ~= nil then
        if type(v) ~= "string" or #v > 260 or v:find("%c") or v:find("%.%.") then return false end
        return v == "" or v:sub(1, 1) == "/" or v:sub(1, 2) == "~/"
    end
    if options[k] then
        for _, choice in ipairs(options[k]) do if v == choice then return true end end
        return false
    end
    return defaults[k] ~= nil and type(v) == "boolean"
end
local stored = hs.settings.get(key)
local values = {}
for k,v in pairs(defaults) do
    values[k] = v
    if type(stored)=="table" and valid(k,stored[k]) then values[k]=stored[k] end
    config[k]=values[k]
end
local function validate(nextValues)
    if type(nextValues) ~= "table" then return false end
    local overrides = {}
    for k,v in pairs(nextValues) do if not valid(k,v) then return false end end
    for k,v in pairs(defaults) do
        if nextValues[k]==nil then return false end
        if nextValues[k]~=v then overrides[k]=nextValues[k] end
    end
    return overrides
end
local function save(nextValues)
    local overrides=validate(nextValues)
    if not overrides then return false end
    if next(overrides) then hs.settings.set(key, overrides)
    else hs.settings.clear(key) end
    local read = hs.settings.get(key) or {}
    for k in pairs(defaults) do if read[k]~=overrides[k] then return false end end
    return true
end
-- Publish a complete snapshot only after both storage and runtime accept it.
local function apply(changes, update)
    if not validate(changes) then return false end
    local ok, saved = pcall(save,changes)
    if not ok or not saved then
        local written,restored=pcall(save,values)
        if not written or not restored then return false,"recovery" end
        return false
    end
    local changed={}
    for k,old in pairs(values) do
        if old~=changes[k] then changed[k]=true end
        config[k]=changes[k]
    end
    if update and next(changed) then
        local applied,err=pcall(update,changed)
        if not applied then
            print("Settings apply failed",err)
            for k,old in pairs(values) do config[k]=old end
            local written, restored=pcall(save,values)
            local recovered=pcall(update,changed)
            if not (written and restored and recovered) then return false,"recovery" end
            return false,"runtime"
        end
    end
    for k in pairs(values) do values[k]=changes[k] end
    return true,"live"
end
-- External preferences live with the mount and Finder, outside hs.settings.
local fileOperations={}
if config.profile=="macbook" then
    fileOperations={status=true,open=true,reconnect=true,repair=true,show=true,hide=true,
        enable=true,disable=true,auto=true,lan=true,vpn=true,default=true}
end
return {fileOperations=fileOperations, values=values, defaults=defaults, options=options, save=save, apply=apply}
