-- Reopening the running app from Launchpad, Finder or the Dock opens the
-- feature center instead of the console. A fresh launch opens no window.
local hs, open = ...
hs.openConsoleOnDockClick(false)
hs.dockIconClickCallback = function() open() end
return true
