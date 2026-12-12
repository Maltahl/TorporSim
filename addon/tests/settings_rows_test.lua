-- every module that defines SettingsRows must be called from Settings.lua (a wave merge once dropped ClassHud, Cooldowns, Cursor,
-- Mover, CVars and ClickCast from the loop, so their rows never showed)
local T = {}
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/"
local function read(p) local f = assert(io.open(p, "rb")); local s = f:read("*a"); f:close(); return s end

function T.test_every_settingsrows_module_is_called_from_settings()
    local settings = read(dir .. "Settings.lua")
    local p = io.popen('ls "' .. dir .. '"*.lua')
    local missing = {}
    for path in p:lines() do
        local base = path:match("([^/]+)%.lua$")
        if base ~= "Settings" and read(path):find("function [%w_]+%.SettingsRows%(") and not settings:find("ns%." .. base .. "[%s,%.]") then
            missing[#missing + 1] = base
        end
    end
    p:close()
    assert(#missing == 0, "SettingsRows never called from Settings.lua: " .. table.concat(missing, ", "))
end
return T
