-- 4.20.1: the "TorporSim has been blocked from an action only available to the Blizzard UI" popup at every login/reload.
-- Cause: Frame:RegisterEvent("COMBAT_LOG_EVENT_UNFILTERED") from addon code (callback-only on the Midnight-engine Forever client).
-- The frame mock (wow_frames.lua) raises and records such a call; a full TOC boot must make none.
local root = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../.."
local Mock = dofile(root .. "/addon/tests/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_login_and_reload_make_no_forbidden_call()
    local H = dofile(root .. "/tools/ui-harness/harness.lua")
    local saved = _G.print; _G.print = function() end
    H.boot({ sv = false, guild = false })
    H.W.Fire("PLAYER_ENTERING_WORLD", false, true) -- /reload
    H.advance(5)
    _G.print = saved
    eq(table.concat(H.W.S.forbidden, ", "), "", "forbidden calls at login")
    eq(#(_G.TorporSimDB.blocked or {}), 0, "nothing in the blocked log")
end

-- Blocked.lua: the event before the SavedVariables load waits, then lands in TorporSimDB.blocked with the load step; cap 20; /tsim bug
function T.test_blocked_log_survives_the_sv_load_and_shows_in_the_report()
    Mock.reset()
    local handler
    _G.CreateFrame = function() return { RegisterEvent = function() end, SetScript = function(_, _, fn) handler = fn end } end
    local said = {}
    _G.print = function(m) said[#said + 1] = m end
    local ns = {}
    assert(loadfile(root .. "/addon/TorporSim/Blocked.lua"))("TorporSim", ns)
    _G.TorporSimDB = { placeholder = true }
    handler(nil, "ADDON_ACTION_FORBIDDEN", "TorporSim", "Frame:RegisterEvent()")
    _G.TorporSimDB = { errors = {} } -- the client loads the SavedVariables over it
    handler(nil, "ADDON_LOADED", "TorporSim")
    local l = _G.TorporSimDB.blocked
    eq(#l, 1); eq(l[1].addon, "TorporSim"); eq(l[1].func, "Frame:RegisterEvent()"); eq(l[1].event, "ADDON_ACTION_FORBIDDEN")
    eq(l[1].step, "main chunks"); assert(l[1].t, "time kept")
    handler(nil, "PLAYER_LOGIN")
    for i = 1, 25 do handler(nil, "ADDON_ACTION_BLOCKED", "FuryveinJackpot", "F" .. i) end
    eq(#l, 20, "capped"); eq(l[20].func, "F25"); eq(l[20].step, "PLAYER_LOGIN")
    eq(#said, 26, "one chat line per addon:function")
    handler(nil, "ADDON_ACTION_BLOCKED", "FuryveinJackpot", "F25"); eq(#said, 26)
    ns.Compat = nil
    local D = assert(loadfile(root .. "/addon/TorporSim/Diagnostics.lua"))("TorporSim", ns)
    local r = D.Report()
    assert(r:find("20 blocked action(s), newest first:", 1, true), r)
    assert(r:find("FuryveinJackpot called F25 (during PLAYER_LOGIN)", 1, true), r)
    D.Command("clear"); eq(#_G.TorporSimDB.blocked, 0)
end

function T.test_dump_combat_probe_makes_no_forbidden_call()
    local H = dofile(root .. "/tools/ui-harness/harness.lua")
    local saved = _G.print; _G.print = function() end
    H.boot({ sv = false, guild = false })
    local ok, err = pcall(H.ns.Dump.Start, { "combat" })
    H.advance(10)
    _G.print = saved
    assert(ok, err)
    eq(table.concat(H.W.S.forbidden, ", "), "", "forbidden calls in /tsim dump combat")
end

-- a client that has a combat log reader but marks the event callback-only (C_EventUtils) still never registers it
function T.test_reader_but_callback_only_never_registers()
    local H = dofile(root .. "/tools/ui-harness/harness.lua")
    local saved = _G.print; _G.print = function() end
    H.boot({ sv = false, guild = false })
    _G.C_CombatLog = { GetCurrentEventInfo = function() end }
    _G.C_EventUtils = { IsCallbackEvent = function(e) return H.W.CALLBACK_ONLY[e] == true end }
    H.ns.Fights.Begin()
    local fs = H.W.S.forbidden
    assert(loadfile(H.ADDON .. "/Journey.lua"))("TorporSim", H.ns)
    _G.print = saved
    eq(table.concat(fs, ", "), "", "forbidden with a reader")
    eq(H.ns.Compat.CallbackOnly("UNIT_COMBAT"), false)
end

-- the harness swaps library functions too (string.format in Mock.client): put them back with the globals
local libs = { "string", "table", "math", "os" }
for k, f in pairs(T) do
    T[k] = function()
        local saved = {}
        for _, l in ipairs(libs) do saved[l] = {}; for n, v in pairs(_G[l]) do saved[l][n] = v end end
        local ok, err = pcall(f)
        for _, l in ipairs(libs) do for n in pairs(_G[l]) do _G[l][n] = saved[l][n] end; for n, v in pairs(saved[l]) do _G[l][n] = v end end
        if not ok then error(err, 0) end
    end
end
return Mock.sandbox(T)
