-- Only allow typed user preferences. Never serialize the host config.
local config = ...
local key = "airCenter.v1"
local defaults = {
    startPage="overview", smooth=true,
    finderZoom=config.finderZoom ~= false, finderModifier="ctrl", finderStep=12, reverse=false,
    ocr=true, ocrKey="A", sound=true, duration=1.5,
    sources=true, firstKey=1, brightness=true, brightnessStep=5, volume=true,
    autoAudio=not not config.autoAudio, speakerMode=not not config.speakerMode,
    dockGap=not not config.dockGap, dockAnchor=not not config.dockAnchor,
}
local options = {
    startPage={"overview","shortcuts","settings"},
    finderModifier={"ctrl","alt"}, finderStep={4,8,12,16,20,24}, ocrKey={"A","R","T","X","Z"},
    duration={0.8,1.5,2,3}, firstKey={1,5}, brightnessStep={5,10,15,20},
}
local function valid(k,v)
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
local function save(nextValues)
    if type(nextValues) ~= "table" then return false end
    local overrides = {}
    for k,v in pairs(nextValues) do if not valid(k,v) then return false end end
    for k,v in pairs(defaults) do
        if nextValues[k]==nil then return false end
        if nextValues[k]~=v then overrides[k]=nextValues[k] end
    end
    if next(overrides) then hs.settings.set(key, overrides)
    else hs.settings.clear(key) end
    local read = hs.settings.get(key) or {}
    for k in pairs(defaults) do if read[k]~=overrides[k] then return false end end
    return true
end
-- Only fields read on demand can change without rebuilding bindings.
local live = {startPage=true, smooth=true, sound=true, duration=true, finderStep=true,
    reverse=true, brightnessStep=true, sources=true, volume=true, brightness=true}
local function apply(changes)
    if not save(changes) then return false end
    for k,old in pairs(values) do
        if changes[k]~=old and not live[k] then return true,"reload" end
    end
    for k in pairs(values) do
        values[k]=changes[k]
        config[k]=changes[k]
    end
    return true,"live"
end
return {values=values, defaults=defaults, options=options, save=save, apply=apply}
