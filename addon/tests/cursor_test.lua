-- Cursor.lua (F341): cosmetic cursor trail. Off by default, hidden in combat, pooled textures, throttled OnUpdate, John tools.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, pos
local function setup(db)
    Mock.reset()
    _G.TorporSimDB = db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSimCursor") or k:find("^TorporSimOptCur")) then _G[k] = nil end end
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    pos = { 100, 200 }
    Mock.combat = false
    _G.InCombatLockdown = function() return Mock.combat end
    _G.GetCursorPosition = function() return pos[1], pos[2] end
    local ns = Mock.load("Settings", "Tools", "Cursor")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.Cursor
end
local function shownDots(C)
    local n = 0
    for _, d in ipairs(C.dots) do if d:IsShown() then n = n + 1 end end
    return n
end
local function drag(C, steps)
    for i = 1, steps do pos = { 100 + i * 20, 200 + i * 5 }; W.Advance(0.05, 0.05) end
end

function T.test_off_by_default_draws_nothing()
    local _, C = setup()
    eq(C.On(), false, "default off")
    drag(C, 10)
    eq(shownDots(C), 0, "no dots while off")
end

function T.test_on_draws_a_trail_and_it_fades_when_still()
    local _, C = setup()
    C.SetOn(true)
    drag(C, 10)
    assert(shownDots(C) >= 3, "trail drawn while moving: " .. shownDots(C))
    W.Advance(2, 0.1)
    eq(shownDots(C), 0, "fades when the cursor rests")
end

function T.test_hidden_in_combat_and_pool_is_bounded()
    local _, C = setup()
    C.SetOn(true)
    drag(C, 10)
    Mock.combat = true
    W.Fire("PLAYER_REGEN_DISABLED")
    eq(shownDots(C), 0, "hidden at once in combat")
    drag(C, 10)
    eq(shownDots(C), 0, "stays hidden in combat")
    Mock.combat = false
    W.Fire("PLAYER_REGEN_ENABLED")
    drag(C, 10)
    assert(shownDots(C) > 0, "back after combat")
    drag(C, 200)
    assert(#C.dots <= C.MAX, "pool bounded: " .. #C.dots)
end

function T.test_update_is_throttled()
    local _, C = setup()
    C.SetOn(true)
    local n = 0
    _G.GetCursorPosition = function() n = n + 1; return pos[1], pos[2] end
    W.Advance(1, 0.005) -- 200 frames in one second
    assert(n <= 40, "reads per second throttled: " .. n)
end

function T.test_settings_validated_and_persisted()
    local _, C = setup({ cursor = { on = "yes", len = 9999, style = "bogus" } })
    local c = C.Cfg()
    eq(c.on, false, "bad on resets")
    assert(c.len >= C.LEN_MIN and c.len <= C.LEN_MAX, "len clamped")
    eq(c.style, "spark", "bad style resets")
    eq(C.SetStyle("nope"), false, "unknown style refused")
    eq(C.SetStyle("comet"), true)
    eq(_G.TorporSimDB.cursor.style, "comet")
end

function T.test_john_tools_settings_only()
    local ns = setup()
    local R = ns.Tools
    for _, id in ipairs({ "cursor.status", "cursor.set_on", "cursor.set_style" }) do assert(R.reg[id], id .. " registered") end
    eq(R.reg["cursor.status"].kind, "read")
    eq(R.reg["cursor.set_on"].kind, "action")
    local r = R.Call("cursor.set_on", { on = true })
    eq(r.ok, true, tostring(r.err))
    eq(ns.Cursor.On(), true, "tool turned it on")
    eq(R.Call("cursor.set_style", { style = "dots" }).ok, true)
    eq(R.Call("cursor.set_style", { style = "bogus" }).ok, false, "bad enum refused")
    eq(R.Call("cursor.status").r.style, "dots")
    Mock.combat = true
    eq(R.Call("cursor.set_on", { on = false }).ok, false, "actions refuse in combat")
end

function T.test_no_blizzard_replacement_and_no_combat_log()
    local fh = assert(io.open(here .. "/../TorporSim/Cursor.lua")); local src = fh:read("*a"); fh:close()
    assert(not src:find("COMBAT_LOG", 1, true), "no combat log")
    assert(not src:find("%.Hide%s*=") and not src:find("_G%.[%w_]+%s*=%s*function"), "no replaced globals")
end
-- wow_frames.install() leaves FauxScrollFrame_* globals and a fake clock behind; later tests with their own fake frames (ledgerview, marketstats) break on them
local time0, gettime0, precise0 = _G.time, _G.GetTime, _G.GetTimePreciseSec
for k, f in pairs(T) do
    T[k] = function() local ok, e = pcall(f); _G.time, _G.GetTime, _G.GetTimePreciseSec = time0, gettime0, precise0; for _, g in ipairs({ "FauxScrollFrame_Update", "FauxScrollFrame_GetOffset", "FauxScrollFrame_SetOffset", "FauxScrollFrame_OnVerticalScroll" }) do _G[g] = nil end; if not ok then error(e, 0) end end
end
return T
