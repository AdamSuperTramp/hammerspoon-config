local root = debug.getinfo(1, "S").source:match("^@(.+)/tests/")
local writes, errors = 0, 0
local address
local function run(command, path, args, limit, done)
    if command == "volume-target" then return done(0, address, "") end
    writes = writes + 1
    done(0, '{"msg":"success"}')
end
local function noop() end
local volume = assert(loadfile(root .. "/integrations/volume.lua"))(
    {timer={secondsSinceEpoch=function() return 1 end}}, "192.0.2", "fake", run,
    noop, function(s) return s end, function() errors=errors+1 end, function() return true end, noop)
for _, ip in ipairs({"192.0.3.5","192.0.2.0","192.0.2.255","192x0x2x1","192.0.2.3:80","192.0.2.1234"}) do
    address = ip
    volume("volume-up")
end
assert(writes == 0 and errors == 6)
address = "192.0.2.1"
volume("volume-up")
assert(writes == 1)
return "PASS volume target filtering"
