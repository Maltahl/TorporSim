-- BGTimers.lua (F203 + merged F089, spec naowh-pvp.md): listening, gates, spirit wave, flag respawn, capture bars + learned
-- capture times, the finished-match log (secret scores wait), win rate and honor/hour, the /pvp button, John tools, QoL auto-release.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function fake()
    local o = { scripts = {}, shown = true, events = {} }
    local m = {
        SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
        RegisterEvent = function(s, e) s.events[e] = true; _G.__reg[e] = true end,
        UnregisterEvent = function(s, e) s.events[e] = nil; _G.__reg[e] = nil end,
        Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end, IsShown = function(s) return s.shown end,
        SetText = function(s, t) s.text = t end,
        CreateTexture = function() return fake() end, CreateFontString = function() return fake() end,
    }
    return setmetatable(o, { __index = function(_, k) return m[k] or function() end end })
end

local now, map, afters
local function setup(over)
    Mock.reset()
    over = over or {}
    now, map, afters = 1000, over.map, {}
    _G.__reg = {}
    _G.CreateFrame = function() return fake() end
    _G.UIParent = fake()
    _G.GetTime = function() return now end
    _G.time = function() return 1700000000 + now end
    _G.GetInstanceInfo = function() return "x", "pvp", 0, "", 0, 0, false, map end
    _G.C_Timer = { After = function(s, f) afters[#afters + 1] = { s, f } end }
    _G.TorporSimCharDB = { pvp = over.pvp or { timers = true, captures = true, history = true } }
    _G.TorporSimDB = {}
    _G.UnitGUID = function() return "Player-1" end
    _G.UnitName = function() return "Tester" end
    _G.GetRealmName = function() return "Forever" end
    local ns = Mock.load("Settings", "Tools", "BGTimers", "QoL")
    return ns, ns.BGTimers
end
local function enter(BG, m) map = m; BG.OnEvent("PLAYER_ENTERING_WORLD") end

function T.test_outside_bg_two_events()
    local _, BG = setup()
    BG.OnEvent("PLAYER_ENTERING_WORLD")
    local n, set = 0, BG.Registered()
    for e in pairs(set) do n = n + 1 end
    eq(n, 2, "event count"); assert(set.UPDATE_BATTLEFIELD_STATUS and set.PLAYER_ENTERING_WORLD)
    enter(BG, 489)
    assert(BG.Registered().UPDATE_UI_WIDGET and BG.Registered().START_TIMER, "in-bg events")
    enter(BG, nil)
    n = 0 for _ in pairs(BG.Registered()) do n = n + 1 end
    eq(n, 2, "left the bg")
end

function T.test_gate_timer_and_stop()
    local _, BG = setup()
    enter(BG, 489)
    BG.OnEvent("START_TIMER", 1, 90, 120)
    eq(BG.Bars().gate.dur, 90, "gate bar")
    BG.OnEvent("STOP_TIMER_OF_TYPE", 1)
    eq(BG.Bars().gate, nil, "stopped")
end

function T.test_spirit_wave()
    local _, BG = setup()
    enter(BG, 489)
    _G.GetAreaSpiritHealerTime = function() return 12 end
    BG.OnEvent("AREA_SPIRIT_HEALER_IN_RANGE")
    local b = BG.Bars().spirit
    eq(b.dur, 30); eq(b.start, now - 18, "position in the wave")
    BG.OnEvent("PLAYER_UNGHOST")
    eq(BG.Bars().spirit, nil)
    _G.GetAreaSpiritHealerTime = nil -- absent API: no error, no bar
    BG.OnEvent("AREA_SPIRIT_HEALER_IN_RANGE"); eq(BG.Bars().spirit, nil)
end

local count = { A = "0/3", H = "0/3" }
local function widgets(BG)
    BG.SetWidgets(489, 11, 12)
    _G.C_UIWidgetManager = { GetIconAndTextWidgetVisualizationInfo = function(id) return { text = id == 11 and count.A or count.H } end }
end
function T.test_capture_count_up_starts_respawn()
    local _, BG = setup(); count.A, count.H = "0/3", "0/3"; widgets(BG)
    enter(BG, 489)
    BG.OnEvent("UPDATE_UI_WIDGET", { widgetID = 11 }); BG.OnEvent("UPDATE_UI_WIDGET", { widgetID = 12 })
    eq(BG.Bars().flagA, nil, "baseline only")
    count.A = "1/3"; BG.OnEvent("UPDATE_UI_WIDGET", { widgetID = 11 })
    eq(BG.Bars().flagA.dur, 23); eq(BG.Bars().flagH, nil)
end
function T.test_mid_match_join_no_bar()
    local _, BG = setup(); count.A, count.H = "2/3", "0/3"; widgets(BG)
    enter(BG, 489)
    BG.OnEvent("UPDATE_UI_WIDGET", { widgetID = 11 })
    eq(BG.Bars().flagA, nil)
end

-- capture bars: texture 1 = neutral, 2 = A assaulting, 3 = A holds, 4 = H holds
local poi
local function pois(BG)
    BG.SetPoiStates(529, { [1] = { kind = "neutral" }, [2] = { kind = "assault", side = "A" }, [3] = { kind = "held", side = "A" }, [4] = { kind = "held", side = "H" } })
    _G.C_Map = { GetBestMapForUnit = function() return 1461 end }
    _G.C_AreaPoiInfo = { GetAreaPOIForMap = function() return { 1 } end, GetAreaPOIInfo = function() return { name = "Farm", textureIndex = poi } end }
end
local function poll(BG, tex) poi = tex; BG.OnEvent("AREA_POIS_UPDATED") end
function T.test_capture_time_learned_once()
    local _, BG = setup(); pois(BG); enter(BG, 529)
    poll(BG, 1); now = now + 5; poll(BG, 1); now = now + 5 -- stable
    poll(BG, 2); eq(BG.CapSecs(529, "base"), nil, "no time yet, no bar"); eq(BG.Bars().cap_Farm, nil)
    now = now + 62.4; poll(BG, 3)
    eq(BG.CapSecs(529, "base"), 62)
    -- a second capture is a second learn only from a fresh stable state; the bar now shows
    now = now + 5; poll(BG, 3); now = now + 5
    poll(BG, 2); assert(BG.Bars().cap_Farm, "bar with known time"); eq(BG.Bars().cap_Farm.dur, 62)
end
function T.test_defended_base_teaches_nothing()
    local _, BG = setup(); pois(BG); enter(BG, 529)
    poll(BG, 3); now = now + 5; poll(BG, 3); now = now + 5
    poll(BG, 4); now = now + 40; poll(BG, 3)
    eq(BG.CapSecs(529, "base"), nil)
end
function T.test_first_look_attack_teaches_nothing()
    local _, BG = setup(); pois(BG); enter(BG, 529)
    poll(BG, 2); now = now + 50; poll(BG, 3)
    eq(BG.CapSecs(529, "base"), nil)
end
function T.test_capture_time_out_of_range_dropped()
    local _, BG = setup(); pois(BG); enter(BG, 529)
    poll(BG, 1); now = now + 5; poll(BG, 1); now = now + 5
    poll(BG, 2); now = now + 400; poll(BG, 3)
    eq(BG.CapSecs(529, "base"), nil)
end
function T.test_secret_poi_and_widget_fields_skipped()
    local _, BG = setup(); pois(BG); enter(BG, 529)
    _G.C_AreaPoiInfo.GetAreaPOIInfo = function() return { name = "Farm", textureIndex = Mock.SECRET } end
    BG.OnEvent("AREA_POIS_UPDATED") -- no error, nothing remembered
    _G.C_AreaPoiInfo.GetAreaPOIInfo = function() return { name = Mock.SECRET, textureIndex = 1 } end
    BG.OnEvent("AREA_POIS_UPDATED")
    count.A = "0/3"; widgets(BG); enter(BG, 489)
    BG.OnEvent("UPDATE_UI_WIDGET", { widgetID = Mock.SECRET })
end

function T.test_captures_off_registers_no_poi()
    local _, BG = setup({ pvp = { timers = true } })
    enter(BG, 529)
    eq(BG.Registered().AREA_POIS_UPDATED, nil)
end

-- history
local info
local function scoreAPI() _G.C_PvP = { GetScoreInfoByPlayerGuid = function() return info end } end
local SEC
function T.test_history_waits_for_readable_scores()
    local _, BG = setup(); SEC = Mock.SECRET; scoreAPI()
    enter(BG, 489)
    info = { faction = 1, honorGained = SEC, killingBlows = 3, honorableKills = 9, deaths = 2, damageDone = 100, healingDone = 0 }
    BG.OnEvent("PVP_MATCH_COMPLETE", 1, 600)
    eq(#BG.Log(), 0, "secret: nothing saved")
    assert(BG.Registered().ADDON_RESTRICTION_STATE_CHANGED, "retry event")
    info.honorGained = 250
    BG.OnEvent("ADDON_RESTRICTION_STATE_CHANGED")
    eq(#BG.Log(), 1); local r = BG.Log()[1]
    eq(r.won, true); eq(r.honor, 250); eq(r.secs, 600); eq(r.map, 489)
    info.honorGained = 300; BG.OnEvent("UPDATE_BATTLEFIELD_SCORE") -- late honor refreshes the same record
    eq(#BG.Log(), 1); eq(BG.Log()[1].honor, 300)
end
function T.test_history_draw_and_loss()
    local _, BG = setup(); scoreAPI(); enter(BG, 489)
    info = { faction = 0, honorGained = 10 }
    BG.OnEvent("PVP_MATCH_COMPLETE", 1, 100)
    eq(BG.Log()[1].lost, true); BG.OnEvent("PLAYER_ENTERING_WORLD")
    enter(BG, 489); BG.OnEvent("PVP_MATCH_COMPLETE", 7, 100)
    eq(BG.Log()[2].draw, true)
end
function T.test_history_off_saves_nothing()
    local _, BG = setup({ pvp = { timers = true } }); scoreAPI(); info = { faction = 0, honorGained = 10 }
    enter(BG, 489); BG.OnEvent("PVP_MATCH_COMPLETE", 1, 100)
    eq(#BG.Log(), 0)
end
function T.test_history_cap_200()
    local _, BG = setup(); scoreAPI()
    for i = 1, 205 do
        enter(BG, 489); info = { faction = 1, honorGained = i }
        BG.OnEvent("PVP_MATCH_COMPLETE", 1, 60); BG.OnEvent("PLAYER_ENTERING_WORLD"); map = nil; BG.OnEvent("PLAYER_ENTERING_WORLD")
    end
    eq(#BG.Log(), 200); eq(BG.Log()[200].honor, 205, "newest last"); eq(BG.Log()[1].honor, 6)
end
function T.test_summary_win_rate_and_honor_per_hour()
    local _, BG = setup()
    local l = BG.Log()
    l[1] = { map = 489, won = true, secs = 1800, honor = 300 }
    l[2] = { map = 489, lost = true, secs = 1800, honor = 100 }
    l[3] = { map = 529, won = true, secs = 0, honor = 50 }
    local s = BG.Summary()
    eq(s.maps[489].n, 2); eq(s.maps[489].winRate, 50); eq(s.maps[489].honorPerHour, 400)
    eq(s.maps[529].honorPerHour, nil, "no length, no rate")
    assert(s.total and s.total.n == 3, "total row for two or more maps")
    eq(#s.last, 3)
    for i = 4, 20 do l[i] = { map = 30, won = true, secs = 60, honor = 1 } end
    eq(#BG.Summary().last, 10)
end

function T.test_pvp_button_is_secure_macro()
    local made
    local ns, BG = setup()
    _G.CreateFrame = function(kind, _, _, tmpl) local f = fake(); f.kind, f.tmpl = kind, tmpl; f.attrs = {}; f.SetAttribute = function(s, k, v) s.attrs[k] = v end; made = f; return f end
    BG.FlagButton(_G.UIParent)
    eq(made.tmpl, "SecureActionButtonTemplate"); eq(made.attrs.type, "macro"); eq(made.attrs.macrotext, "/pvp")
end

function T.test_john_tools()
    local ns, BG = setup()
    for _, n in ipairs({ "pvp.history", "pvp.state", "pvp.capture_time", "pvp.set_option" }) do assert(ns.Tools.reg[n], n) end
    eq(ns.Tools.Call("pvp.set_option", { key = "history", on = false }).ok, true)
    eq(_G.TorporSimCharDB.pvp.history, false)
    eq(ns.Tools.Call("pvp.set_option", { key = "bogus", on = true }).ok, false)
    eq(ns.Tools.Call("pvp.history", {}).ok, true)
end

function T.test_qol_auto_release()
    local ns = setup(); local Q = ns.QoL
    local repop = 0
    _G.RepopMe = function() repop = repop + 1 end
    _G.HasSoulstone = function() return nil end
    map = 489
    Q.OnEvent("PLAYER_DEAD"); eq(repop, 0, "off by default")
    Q.Set("bgRelease", true)
    Q.OnEvent("PLAYER_DEAD"); eq(repop, 1)
    map = nil; Q.OnEvent("PLAYER_DEAD"); eq(repop, 1, "outside a battleground")
    map = 489; _G.HasSoulstone = function() return "Reincarnation" end
    Q.OnEvent("PLAYER_DEAD"); eq(repop, 1, "keeps a self-resurrect")
end

function T.test_pvp_page_lines()
    local ns, BG = setup(); Mock.load("Settings")
    local ns2 = Mock.load("Settings", "Tools", "BGTimers", "GuildTabs")
    local GT, B = ns2.GuildTabs, ns2.BGTimers
    B.SetOpt("history", false)
    assert(GT.PvPLines()[1]:find("off"), "off note")
    B.SetOpt("history", true)
    eq(GT.PvPLines()[1], "No finished battlegrounds yet.")
    local l = B.Log(); l[1] = { map = 489, won = true, secs = 3600, honor = 500 }
    assert(GT.PvPLines()[1]:find("Warsong Gulch: 1 played, 100%% won, 500 honor/hour"), GT.PvPLines()[1])
end

function T.test_toc_and_order()
    local h = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local a, b = h:find("\nBGTimers.lua"), h:find("\nGuildTabs.lua")
    assert(a and b and a < b, "BGTimers before GuildTabs")
end
return T
