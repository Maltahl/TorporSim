-- FlightTimer.lua: route learning (median of the last 5), distance estimate, countdown text with overrun, the TakeTaxiNode hook
-- (hooksecurefunc only, never replaced), hiding on landing, and "Request stop" (TaxiRequestEarlyLanding only from a click).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a fake frame: remembers scripts, text, shown and alpha; every other method is a no-op
local NOTEX
local function fake()
    local o = { scripts = {}, shown = true, alpha = 1 }
    local m = {
        SetScript = function(s, k, f) s.scripts[k] = f end, GetScript = function(s, k) return s.scripts[k] end,
        SetText = function(s, t) s.text = t end, GetText = function(s) return s.text end,
        Show = function(s) s.shown = true end, Hide = function(s) s.shown = false end, IsShown = function(s) return s.shown end,
        SetAlpha = function(s, a) s.alpha = a end, GetWidth = function() return 200 end,
        SetTextColor = function(s, r, g, b) s.color = { r, g, b } end,
        CreateTexture = function() local t = fake(); if NOTEX then t.SetTexture = function() return false end end return t end, CreateFontString = function() return fake() end,
    }
    return setmetatable(o, { __index = function(_, k) return m[k] or function() end end })
end

local taxi, now, early, hooked, onTaxi
local function setup(over)
    Mock.reset()
    over = over or {}
    NOTEX = over.noTex
    taxi, now, early, hooked, onTaxi = nil, 1000, 0, nil, false
    _G.CreateFrame = function() return fake() end
    _G.UIParent = fake()
    _G.GetTime = function() return now end
    _G.UnitOnTaxi = function() return onTaxi end
    local real = function() taxi = "taken" end
    _G.TakeTaxiNode = real
    _G.hooksecurefunc = function(name, fn) eq(name, "TakeTaxiNode", "hooked name"); hooked = fn end
    -- slot 1: Stormwind (CURRENT), 2: Lakeshire (direct, 1600 yd east), 3: Darkshire (via Lakeshire)
    local names = { "Stormwind, Elwynn", "Lakeshire, Redridge", "Darkshire, Duskwood" }
    local pos = { { 0.1, 0.5 }, { 0.26, 0.5 }, { 0.26, 0.62 } }
    _G.NumTaxiNodes = function() return 3 end
    _G.TaxiNodeName = function(i) return names[i] end
    _G.TaxiNodeGetType = function(i) return i == 1 and "CURRENT" or "REACHABLE" end
    _G.TaxiNodePosition = function(i) return pos[i][1], pos[i][2] end
    _G.GetNumRoutes = function(i) return i == 3 and 2 or 1 end
    local hops = { [2] = { { 1, 2 } }, [3] = { { 1, 2 }, { 2, 3 } } }
    _G.TaxiGetNodeSlot = function(i, h, src) local p = hops[i][h]; return p and (src and p[1] or p[2]) end
    _G.GetTaxiMapID = function() return 1415 end
    _G.C_Map = { GetMapWorldSize = function() return 10000, 10000 end }
    _G.TaxiRequestEarlyLanding = not over.noEarly and function() early = early + 1 end or nil
    local ns = Mock.load("Settings", "FlightTimer")
    assert(_G.TakeTaxiNode == real, "TakeTaxiNode must never be replaced")
    return ns, ns.FlightTimer
end
local function tick(FT, t) now = t; FT.Tick(now) end

function T.test_median_of_last_five()
    local _, FT = setup()
    for _, s in ipairs({ 100, 40, 41, 42, 43, 90 }) do FT.Learn("A", "B", s) end
    eq(#_G.TorporSimDB.flights["A>B"], 5, "keeps 5")
    eq(FT.Known("A", "B"), 42, "median of 40 41 42 43 90 (100 dropped)")
    FT.Learn("A", "C", 10); FT.Learn("A", "C", 20)
    eq(FT.Known("A", "C"), 15, "even count: mean of the middle two")
    eq(FT.Known("A", "Z"), nil, "unknown route")
end

function T.test_distance_estimate_and_text()
    local _, FT = setup()
    eq(FT.Estimate(1600), 80, "1600 yd x 1.6 path factor at 32 yd/s")
    eq(FT.Fmt(45, true), "~0:45"); eq(FT.Fmt(32), "0:32"); eq(FT.Fmt(61.2), "1:02"); eq(FT.Fmt(0), "0:00")
    eq(FT.Fmt(-5), "+0:05", "overrun"); eq(FT.Fmt(-65.5), "+1:05")
end

function T.test_hook_flight_learn_and_hide_on_landing()
    local ns, FT = setup()
    assert(hooked, "hooksecurefunc used")
    _G.TakeTaxiNode(2); hooked(2)
    eq(taxi, "taken", "the real TakeTaxiNode still runs")
    local f = FT.frame
    eq(f.dest.text, "Lakeshire"); eq(f.zone.text, "Redridge")
    tick(FT, 1000.5) -- not boarded yet: estimate shown
    eq(f.time.text, "~1:20", "1600 yd estimate with the path factor")
    onTaxi = true; tick(FT, 1001)
    tick(FT, 1011); eq(f.time.text, "~1:10")
    tick(FT, 1086); eq(f.time.text, "+0:05", "overrun"); eq(f.time.color[1], ns.Theme.C.muted[1], "overrun in grey")
    onTaxi = false; tick(FT, 1091)
    eq(f.time.text, "Arrived"); assert(f.shown, "fading, still shown")
    eq(FT.Known("Stormwind, Elwynn", "Lakeshire, Redridge"), 90, "real time learned")
    tick(FT, 1093.1); assert(not f.shown, "hidden 2 s after landing")
    _G.TakeTaxiNode(2); hooked(2); onTaxi = true; tick(FT, 2000); tick(FT, 2010)
    eq(f.time.text, "1:20", "learned time, no ~")
    eq(early, 0, "no early landing without a click")
end

function T.test_multi_hop_sums_hops()
    local _, FT = setup()
    FT.Learn("Stormwind, Elwynn", "Lakeshire, Redridge", 60)
    hooked(3); onTaxi = true; tick(FT, 1000)
    eq(FT.frame.time.text, "~2:00", "60 learned + 1200 yd x 1.6 / 32 = 60")
end

function T.test_request_stop_only_on_click()
    local _, FT = setup()
    FT.Learn("Stormwind, Elwynn", "Lakeshire, Redridge", 60)
    hooked(3); onTaxi = true; tick(FT, 1000)
    local b = FT.frame.stop
    assert(b.shown, "button shown when the API exists")
    tick(FT, 1020); eq(early, 0)
    b.scripts.OnClick(b, "LeftButton")
    eq(early, 1, "the click calls TaxiRequestEarlyLanding")
    eq(FT.frame.dest.text, "Landing at Lakeshire"); eq(FT.frame.time.text, "0:40", "time to Lakeshire")
    onTaxi = false; tick(FT, 1060)
    eq(FT.Known("Stormwind, Elwynn", "Darkshire, Duskwood"), nil, "an early landing is not learned")
end

function T.test_missing_api_hides_button()
    local _, FT = setup({ noEarly = true })
    hooked(2)
    assert(not FT.frame.stop.shown, "no TaxiRequestEarlyLanding: no button")
end

function T.test_stop_button_texture_exists_or_text()
    local _, FT = setup()
    hooked(2)
    local file = FT.STOP_ICON:match("^Interface\\AddOns\\TorporSim\\(.+)$")
    assert(file, "an addon file, not client art Forever may lack: " .. FT.STOP_ICON)
    assert(io.open(Mock.addon_dir .. "/" .. (file:gsub("\\", "/"))), "the stop texture ships with the addon")
    assert(FT.frame.stop.tex.shown and not rawget(FT.frame.stop, "label"), "texture shown")
    -- a texture that fails to load: the "Stop" text instead
    local _, FT2 = setup({ noTex = true })
    hooked(2)
    assert(not FT2.frame.stop.tex.shown, "broken texture hidden"); eq(FT2.frame.stop.label.text, "Stop")
end

function T.test_import_owner_recorded_times()
    local _, FT = setup()
    FT.Learn("Stormwind, Elwynn", "Southshore, Hillsbrad", 400)
    _G.OneForAllDB = { flightTimes = { ["Stormwind, Elwynn>Lakeshire, Redridge"] = 113.0225, ["Stormwind, Elwynn>Southshore, Hillsbrad"] = 443.4,
        ["bad"] = 50, ["A>B"] = "x" } }
    eq(FT.Import(), 1, "one new route")
    eq(FT.Known("Stormwind, Elwynn", "Lakeshire, Redridge"), 113); eq(FT.Known("Stormwind, Elwynn", "Southshore, Hillsbrad"), 400, "ours kept")
    eq(FT.Import(), 0, "re-runnable")
    _G.OneForAllDB = nil
end

function T.test_other_flight_bar_hides_ours_by_default()
    local ns, FT = setup()
    local said = {}
    local p = _G.print; _G.print = function(m) said[#said + 1] = m end
    local ok, err = pcall(function()
    _G.OneForAllDB = { flightTimes = {} }
    hooked(2)
    assert(not FT.frame or not FT.frame.shown, "hidden: OneForAll shows one")
    hooked(2)
    eq(#said, 1, "one note"); assert(said[1]:find("hidden: OneForAll shows one. /tsim flight on to show ours.", 1, true), said[1])
    FT.Command("on"); hooked(2)
    assert(FT.frame.shown, "/tsim flight on shows ours")
    end)
    _G.print = p; _G.OneForAllDB = nil
    assert(ok, err)
end

function T.test_setting_off()
    local ns, FT = setup()
    ns.Settings.Set("flightTimer", false)
    hooked(2)
    assert(not FT.frame or not FT.frame.shown, "no bar when off")
end

-- F129 micro-dock lines under the flight master and the innkeeper
function T.test_dock_line_known_routes()
    local ns, FT = setup()
    eq(FT.DockLine("Goldshire, Elwynn"), nil, "nothing learned yet: no line")
    FT.Learn("Goldshire, Elwynn", "Stormwind, Elwynn", 45); FT.Learn("Goldshire, Elwynn", "Darkshire, Duskwood", 100)
    FT.Learn("Goldshire, Elwynn", "Lakeshire, Redridge", 70); FT.Learn("Goldshire, Elwynn", "Ironforge, Dun Morogh", 200)
    FT.Learn("Other, Zone", "Elsewhere, Zone", 10)
    eq(FT.DockLine("Goldshire, Elwynn"), "Known flights: Stormwind 0:45, Lakeshire 1:10, Darkshire 1:40", "three shortest, from this node only")
end

function T.test_inn_line()
    local ns, FT = setup()
    eq(FT.InnLine("Goldshire", 0), "Home: Goldshire. Hearthstone ready")
    eq(FT.InnLine("Goldshire", 754), "Home: Goldshire. Hearthstone ready in 13 min")
    eq(FT.InnLine(nil, 0), nil)
end

function T.test_hearth_left_pcall_and_route_count()
    local ns, FT = setup()
    _G.GetItemCooldown = function() error("boom") end
    eq(FT.HearthLeft(), 0, "a throwing cooldown API reads as ready")
    _G.GetItemCooldown = function() return 900, 1800 end -- started at 900, 1800 s long, now 1000
    eq(FT.HearthLeft(), 1700)
    _G.GetItemCooldown = nil
    eq(FT.HearthLeft(), 0)
    eq(FT.RouteCount(), 0)
    FT.Learn("A", "B", 10); FT.Learn("A", "C", 10)
    eq(FT.RouteCount(), 2)
end

function T.test_dock_event_paths()
    local ns, FT = setup()
    local shown = {}
    ns.Transfer = { Dock = function(anchor, text) shown[#shown + 1] = { anchor, text } end }
    _G.TaxiFrame, _G.GossipFrame = {}, {}
    FT.Learn("Stormwind, Elwynn", "Lakeshire, Redridge", 70)
    FT.OnEvent(nil, "TAXIMAP_OPENED")
    eq(shown[1][1], _G.TaxiFrame); eq(shown[1][2], "Known flights: Lakeshire 1:10")
    -- innkeeper: binder option, hearthstone 754 s left
    _G.C_GossipInfo = { GetOptions = function() return { { type = "binder" } } end }
    _G.GetBindLocation = function() return "Goldshire" end
    _G.GetItemCooldown = function() return 1000 - 46, 800 end
    FT.OnEvent(nil, "GOSSIP_SHOW")
    eq(shown[2][1], _G.GossipFrame); eq(shown[2][2], "Home: Goldshire. Hearthstone ready in 13 min")
    -- a throwing cooldown API must not break the innkeeper line
    _G.GetItemCooldown = function() error("boom") end
    FT.OnEvent(nil, "GOSSIP_SHOW")
    eq(shown[3][2], "Home: Goldshire. Hearthstone ready")
    -- not an innkeeper: nothing
    _G.C_GossipInfo = { GetOptions = function() return { { type = "vendor" } } end }
    FT.OnEvent(nil, "GOSSIP_SHOW"); eq(#shown, 3)
    -- closing clears only that window's own line
    FT.OnEvent(nil, "TAXIMAP_CLOSED"); eq(shown[4][1], _G.TaxiFrame); eq(shown[4][2], nil)
    FT.OnEvent(nil, "GOSSIP_CLOSED"); eq(shown[5][1], _G.GossipFrame); eq(shown[5][2], nil)
end

return T
