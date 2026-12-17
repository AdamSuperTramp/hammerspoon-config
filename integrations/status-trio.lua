local hs, prefix = ...
local ok, post = pcall(function() return hs.distributednotifications.post end)
return function(event)
    if prefix and ok and post then
        pcall(post, prefix .. event, "org.hammerspoon.Hammerspoon")
    end
end
