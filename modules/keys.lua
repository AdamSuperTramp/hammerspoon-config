local hs, first = ...
first = first or 1
local mediaCommands = {
    SOUND_UP = "volume-up",
    SOUND_DOWN = "volume-down",
    MUTE = "mute",
}

-- macOS can include Fn on function keys. Caps Lock is a typing state.
local function controlOnly(flags, functionKey)
    return flags.ctrl and not (flags.cmd or flags.alt or flags.shift)
        and (functionKey or not flags.fn)
end

local rawCommands = {
    [hs.keycodes.map.f1] = "brightness-down",
    [hs.keycodes.map.f2] = "brightness-up",
    [hs.keycodes.map[tostring(first + 0)]] = "source-usbc",
    [hs.keycodes.map[tostring(first + 1)]] = "source-hdmi1",
    [hs.keycodes.map[tostring(first + 2)]] = "source-hdmi2",
    [hs.keycodes.map[tostring(first + 3)]] = "home",
}

return mediaCommands, controlOnly, rawCommands
