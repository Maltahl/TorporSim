-- F214 BossTimeline.lua: Blizzard's boss timeline (C_EncounterTimeline) drawn as bars in the Tracker run window.
-- Names and icons are secret in combat: they go straight to SetText/SetTexture and are never compared, joined or logged.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a recording frame: every call is accepted, SetText/SetTexture/SetValue remembered
local function fake(parent)
    local f = { shown = true, kids = {}, parent = parent }
    return setmetatable(f, { __index = function(t, k)
        if type(k) == "string" and k:sub(1, 2) == "bt" then return nil end
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "SetTexture" then return function(s, x) s.tex = x end end
        if k == "SetValue" then return function(s, x) s.value = x end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "CreateTexture" or k == "CreateFontString" then return function(s) local c = fake(s); s.kids[#s.kids + 1] = c; return c end end
        return function(s) return s end
    end })
end

local events -- id -> { left =, name =, icon = }
local order
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    events, order = {}, {}
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = { bossTimeline = o.off == false and false or nil } }, {}
    _G.CreateFrame = function(_, _, p) return fake(p) end
    _G.C_Timer, _G.InCombatLockdown = nil, function() return o.combat end
    if o.noapi then _G.C_EncounterTimeline = nil
    else
        _G.C_EncounterTimeline = {
            GetEventList = function() return order end,
            GetEventTimeRemaining = function(id) return events[id] and events[id].left end,
            GetEventInfo = function(id) return events[id] and { name = events[id].name, iconFileID = events[id].icon } end,
            GetEventState = function() return 0 end,
        }
    end
    local ns = Mock.load("Settings", "BossTimeline")
    return ns, ns.BossTimeline
end
local function add(id, left, name, icon) events[id] = { left = left, name = name, icon = icon }; order[#order + 1] = id end

function T.test_setting_declared_on_by_default()
    local ns = setup()
    eq(ns.Settings.Defaults().bossTimeline, true)
end

function T.test_no_api_means_empty_and_unavailable()
    local _, BT = setup({ noapi = true })
    eq(BT.Available(), false)
    eq(#BT.Read(), 0)
end

function T.test_read_sorts_by_time_left_and_caps()
    local _, BT = setup()
    for i = 1, 8 do add(i, 100 - i * 5, "Ability " .. i, 1000 + i) end
    local r = BT.Read()
    eq(#r, BT.MAX, "capped")
    eq(r[1].id, 8, "soonest first"); assert(r[1].left < r[2].left)
    eq(r[1].icon, 1008)
end

function T.test_unreadable_time_is_skipped_name_stays_secret()
    local _, BT = setup()
    add(1, Mock.SECRET, "x", 1) -- time left secret: no bar (unknown)
    add(2, 12, Mock.SECRET, Mock.SECRET)
    add(3, 0 / 0, "nan", 1)
    local r = BT.Read()
    eq(#r, 1)
    eq(r[1].id, 2)
    assert(rawequal(r[1].name, Mock.SECRET), "name passed through untouched")
end

function T.test_secret_event_id_is_skipped_not_sorted()
    local _, BT = setup()
    order[#order + 1] = Mock.SECRET; events[Mock.SECRET] = { left = 4, name = "s", icon = 1 }
    add(5, 4, "a", 1); add(6, 4, "b", 2) -- equal times: the tie-break must never touch a secret id
    local r = BT.Read()
    eq(#r, 2)
end

function T.test_api_errors_do_not_escape()
    local _, BT = setup()
    _G.C_EncounterTimeline.GetEventList = function() error("boom") end
    eq(#BT.Read(), 0)
    _G.C_EncounterTimeline.GetEventList = function() return nil end
    eq(#BT.Read(), 0)
end

function T.test_paint_sends_secret_name_and_icon_to_sinks_only()
    local _, BT = setup({ combat = true })
    add(1, 5.4, Mock.SECRET, Mock.SECRET)
    add(2, 9, "Fire", 77)
    local f = fake()
    local h = BT.Paint(f, 40)
    assert(h > 0, "height")
    local rows = f.btRows
    eq(#rows, 2, "rows are made as bars appear")
    assert(rawequal(rows[1].name.text, Mock.SECRET), "secret name straight to SetText")
    assert(rawequal(rows[1].icon.tex, Mock.SECRET), "secret icon straight to SetTexture")
    eq(rows[1].time.text, "5", "%.0f, not %d")
    eq(rows[2].name.text, "Fire")
    events[1], order = nil, { 2 }
    BT.Paint(f, 40)
    eq(rows[2].shown, false, "a row whose bar is gone is hidden")
    eq(rows[1].shown, true)
end

function T.test_paint_off_or_empty_takes_no_height()
    local ns, BT = setup()
    local f = fake()
    eq(BT.Paint(f, 40), 0, "no events")
    add(1, 5, "a", 1)
    ns.Settings.Set("bossTimeline", false)
    eq(BT.Paint(f, 40), 0, "setting off")
    assert(f.btRows == nil or f.btRows[1].shown == false)
end

function T.test_paint_huge_time_left_formats_without_overflow()
    local _, BT = setup()
    add(1, 3e9, "Long", 1)
    local f = fake()
    BT.Paint(f, 0)
    eq(f.btRows[1].time.text, "3000000000")
end

function T.test_encounter_events_gate_the_live_refresh()
    local _, BT = setup()
    eq(BT.Live(), false)
    BT.OnEvent("ENCOUNTER_START")
    eq(BT.Live(), true)
    BT.OnEvent("ENCOUNTER_END")
    eq(BT.Live(), false)
end

function T.test_tracker_window_hosts_the_bars()
    local ns = setup()
    -- load the tracker as well and open its window
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = {} }, {}
    _G.CreateFrame = function(_, _, p) return fake(p) end
    _G.C_EncounterTimeline = { GetEventList = function() return { 1 } end, GetEventTimeRemaining = function() return 7 end,
        GetEventInfo = function() return { name = "Slam", iconFileID = 5 } end }
    local ns2 = Mock.load("Settings", "Tracker", "BossTimeline")
    local TR = ns2.Tracker
    TR.Show(true)
    local f = TR.frame
    assert(f, "tracker frame")
    assert(f.btRows and f.btRows[1].shown, "bar row painted in the run window")
    eq(f.btRows[1].name.text, "Slam")
    local _ = ns
end

function T.test_tools_read_gives_counts_and_no_names()
    local ns, BT = setup({ combat = true })
    BT.RegisterTools()
    local TL = ns.Tools
    -- Tools.lua is loaded by the real game before this; here register on a fresh registry
    ns.Tools = nil
    local ns2 = Mock.load("Settings", "Tools", "BossTimeline")
    ns2.BossTimeline.RegisterTools()
    add(1, 8, Mock.SECRET, 1); add(2, 3, "Fire", 2)
    local r = ns2.Tools.Call("boss.timeline", {})
    eq(r.ok, true, tostring(r.err))
    eq(r.r.available, true); eq(r.r.n, 2); eq(r.r.next, 3)
    assert(r.r.name == nil and r.r.names == nil, "names are display only")
    local _ = TL
end

function T.test_tools_action_toggles_setting_and_not_protected()
    local ns = setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = {} }, {}
    _G.InCombatLockdown = function() return false end
    local ns2 = Mock.load("Settings", "Tools", "BossTimeline")
    ns2.BossTimeline.RegisterTools()
    local r = ns2.Tools.Call("boss.timeline_show", { on = false })
    eq(r.ok, true, tostring(r.err))
    eq(ns2.Settings.Get("bossTimeline"), false)
    eq(ns2.Tools.Call("boss.timeline_show", { on = true }).ok, true)
    eq(ns2.Settings.Get("bossTimeline"), true)
    eq(ns2.Tools.Call("boss.timeline_show", {}).ok, false, "on is required")
    local _ = ns
end

return T
