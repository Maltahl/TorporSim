-- 4.20 wave 4 "irs-stats" (spec wow-forever-cleanroom/specs/irs-stats.md):
--   F348 the statistics API probe in /tsim dump (s2, s12): each API's type, one own read with issecretvalue, the criteria-less boss
--        statistics before and after a kill; /tsim bug names the API state. Fake client missing each API in turn.
--   F351 consent "stats" (s8): off by default, a Settings > Privacy row, the export's statsGuild flag.
--   F355 dungeon rows (s3.3, s6): the game's final-boss kill count (or not tracked / probe) beside our own run count.
--   John tools (F300) for this module.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local API = { "GetStatistic", "GetComparisonStatistic", "SetAchievementComparisonUnit", "ClearAchievementComparisonUnit", "C_AchievementInfo.IsValidAchievement" }
local said
local function client(vals)
    Mock.reset()
    said = {}
    vals = vals or {}
    _G.print = function(m) said[#said + 1] = tostring(m) end
    _G.CreateFrame = nil
    _G.TorporSimDB = {}
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInInstance = function() return false, "none" end
    _G.GetBuildInfo = function() return "1.60.1", "71346", "x", 16001 end
    _G.GetServerTime = function() return Mock.now or 1765000000 end
    _G.UnitGUID = function(u) return u == "player" and "Player-1-00000001" or nil end
    _G.GetStatistic = function(id) local v = vals[id]; if v == nil then return "1" end; return v end
    _G.GetComparisonStatistic = function() return "1" end
    _G.SetAchievementComparisonUnit = function() return true end
    _G.ClearAchievementComparisonUnit = function() end
    _G.C_AchievementInfo = { IsValidAchievement = function() return true end }
    return vals
end
local function unset(path)
    local a, b = path:match("^(.-)%.(.+)$")
    if a then _G[a][b] = nil else _G[path] = nil end
end
local function saidHas(s) for _, l in ipairs(said) do if l:find(s, 1, true) then return true end end return false end
local function finish(D) local k = 0; while D.Running() and k < 1000 do D.Tick(); k = k + 1 end end

-- F348: each API missing in turn: the type says so, nothing errors, the dump and /tsim bug both name it
function T.test_probe_reports_each_missing_api()
    for _, miss in ipairs(API) do
        client()
        unset(miss)
        local ns = Mock.load("StatsData", "Stats", "Diagnostics", "Dump")
        local api = ns.Stats.Api()
        for _, k in ipairs(API) do eq(api[k], k == miss and "nil" or "function", miss .. " missing: " .. k) end
        ns.Dump.Start({ "stats" }); finish(ns.Dump)
        local o = _G.TorporSimDB.dump.parts.stats
        assert(o and o.done, miss .. ": part done")
        eq(o.api[miss], "nil", miss)
        eq(o.err, nil, miss .. ": no errors")
        assert(saidHas(miss .. " nil"), miss .. ": said")
        local rep = ns.Diagnostics.Report()
        assert(rep:find("Statistics API:", 1, true) and rep:find(miss .. " missing", 1, true), miss .. ": /tsim bug names it")
        if miss == "GetStatistic" then eq(o.own, false, "no own read without the getter") end
    end
    -- all present: the report says so, and the data file matches this build
    client()
    local ns = Mock.load("StatsData", "Stats", "Diagnostics", "Dump")
    local rep = ns.Diagnostics.Report()
    assert(rep:find("Statistics API: all 5 present", 1, true), rep)
    assert(rep:find("checked for this build", 1, true), rep)
    _G.GetBuildInfo = function() return "1.60.2", "71999", "x", 16002 end
    assert(ns.Diagnostics.Report():find("not checked for this build", 1, true), "a new build is not checked")
end

-- F348: one own read with issecretvalue; a secret is logged as secret and never stored
function T.test_probe_own_read_issecretvalue()
    local vals = client({ [60] = "1,234" })
    local ns = Mock.load("StatsData", "Stats", "Dump")
    ns.Dump.Start({ "stats" }); finish(ns.Dump)
    local o = _G.TorporSimDB.dump.parts.stats
    eq(o.own.id, 60); eq(o.own.value, "1,234"); eq(o.own.secret, false)
    vals[60] = Mock.SECRET
    ns.Dump.Start({ "stats" }); finish(ns.Dump)
    o = _G.TorporSimDB.dump.parts.stats
    eq(o.own.secret, true); eq(o.own.value, nil, "a secret is never stored")
    assert(saidHas("secret"), "said secret")
    _G.issecretvalue = nil
    ns.Dump.Start({ "stats" }); finish(ns.Dump)
    eq(_G.TorporSimDB.dump.parts.stats.own.secret, "no issecretvalue")
end

-- F348: the criteria-less boss statistics before and after a kill: ENCOUNTER_START / ENCOUNTER_END log the probe ids once the probe ran
function T.test_probe_logs_boss_statistics_before_and_after_a_kill()
    local vals = client({ [63573] = "3", [15029] = "--" })
    local ns = Mock.load("StatsData", "Stats", "Dump")
    local D = ns.Dump
    D.OnEvent("ENCOUNTER_START", 1, "Durgen", 1, 5)
    eq(_G.TorporSimDB.dump, nil, "nothing logged before /tsim dump stats ran")
    D.Start({ "stats" }); finish(D)
    local log = _G.TorporSimDB.dump.statProbe
    eq(#log, 1); eq(log[1].why, "dump")
    for _, id in ipairs(ns.Stats.PROBE) do assert(log[1].v[id] ~= nil, "logged " .. id) end
    eq(#ns.Stats.PROBE, 7)
    D.OnEvent("ENCOUNTER_START", 1, "Durgen", 1, 5)
    Mock.combat = true
    vals[63573] = "4"
    D.OnEvent("ENCOUNTER_END", 1, "Durgen", 1, 5, 1)
    Mock.combat = false
    eq(#log, 3)
    eq(log[2].why, "before Durgen"); eq(log[3].why, "after Durgen"); eq(log[3].combat, true)
    eq(log[2].v[63573], "3"); eq(log[3].v[63573], "4"); eq(log[3].v[15029], "--")
    assert(saidHas("63573: 3 -> 4"), "the move is printed")
    assert(not saidHas("15029:"), "an unmoved statistic is not")
    vals[63573] = Mock.SECRET
    D.OnEvent("ENCOUNTER_END", 1, "Durgen", 1, 5, 1)
    eq(log[4].v[63573], "secret")
    for _ = 1, 50 do D.OnEvent("ENCOUNTER_START", 1, "X", 1, 5) end
    assert(#log <= 40, "bounded")
    -- /reload saves and ends the watch: the saved log alone never keeps sampling and printing at every later boss
    local n = #log
    said = {}
    ns = Mock.load("StatsData", "Stats", "Dump")
    ns.Dump.OnEvent("ENCOUNTER_START", 1, "Later", 1, 5)
    eq(#_G.TorporSimDB.dump.statProbe, n, "no sample after a reload")
    eq(#said, 0, "no chat line after a reload")
end

-- F351: consent "stats": off by default, its own Settings > Privacy row, the export's statsGuild flag
function T.test_stats_consent_row_and_export_flag()
    client()
    local ns = Mock.load("StatsData", "Stats", "Consent")
    local C = ns.Consent
    assert(C.TEXT.stats and C.TEXT.stats:find("Off by default", 1, true) and C.TEXT.stats:find("guild", 1, true), "text")
    assert(C.TEXT.stats:find("John", 1, true) and C.TEXT.stats:find("at least 5", 1, true), "text names John and the 5-contributor totals")
    eq(C.Get("stats"), false, "off by default")
    local row
    for _, r in ipairs(C.PRIVACY_ROWS) do if r[1] == "stats" then row = r end end
    assert(row and row[2]:find("statistics", 1, true), "a Privacy row")
    eq(ns.Stats.GuildFlag(), false)
    C.Set("stats", true)
    eq(ns.Stats.GuildFlag(), true)
    C.Set("stats", false)
    eq(ns.Stats.GuildFlag(), false)
end

-- F351: the flag rides in the export's progress block
function T.test_export_carries_stats_flag()
    client()
    local ns = Mock.load("Json", "StatsData", "Stats", "Consent", "Progress", "Export")
    local s = assert(ns.BuildExport())
    assert(s:find('"progress":{', 1, true) and s:find('"statsGuild":false', 1, true), "off: false")
    ns.Consent.Set("stats", true)
    assert(ns.BuildExport():find('"statsGuild":true', 1, true), "on: true")
end

-- F355: the dungeon row: best boss statistic of the newest own sheet, probe and not-tracked rows without a count, our run count apart
function T.test_dungeon_row_game_count_and_our_runs()
    client({ [63574] = "2", [63590] = "5", [63592] = "--", [15029] = "9", [6786] = "4", [1093] = "6" })
    local ns = Mock.load("StatsData", "Stats", "History")
    local S = ns.Stats
    eq(S.Dungeon("Shaper's Terrace").tracked, "yes")
    eq(S.Dungeon("Shaper's Terrace").n, nil, "no saved sheet yet")
    assert(S.CaptureOwn())
    local d = S.Dungeon("Shaper's Terrace")
    eq(d.n, 5, "best of several boss statistics")
    eq(S.Dungeon("Scarlet Monastery: Armory").inst, "Scarlet Monastery", "a wing reads its instance")
    eq(S.Dungeon("Scarlet Monastery: Armory").n, 6)
    local st = S.Dungeon("The Stockade")
    eq(st.tracked, "probe"); eq(st.n, nil, "probe: no count even when the counter moved")
    for _, n in ipairs({ "Ragefire Chasm", "Excavation Site: Wetlands", "The Drowned City", "Krol'dok Stronghold", "Blackmaw Hold" }) do
        local x = S.Dungeon(n)
        assert(x, n); eq(x.tracked, "no", n); eq(x.n, nil, n)
    end
    eq(S.Dungeon("Nowhere"), nil)
    -- our logs never fill the game's count
    _G.UnitName = function() return "Maltahl" end
    _G.GetRealmName = function() return "PvP" end
    _G.TorporSimDB.chars = { ["Maltahl-PvP"] = { runs = { { title = "Ragefire Chasm", dur = 600 }, { title = "Ragefire Chasm", dur = 500 }, { title = "The Stockade", dur = 1 } } } }
    eq(ns.History.Count("Ragefire Chasm"), 2)
    eq(S.Dungeon("Ragefire Chasm").n, nil)
    local line = S.DungeonLine("Ragefire Chasm", ns.History.Count("Ragefire Chasm"))
    assert(line:find("not tracked", 1, true) and line:find("2 runs", 1, true), line)
    line = S.DungeonLine("Shaper's Terrace", 0)
    assert(line:find("5 final-boss kills", 1, true) and line:find("no runs", 1, true), line)
    assert(S.DungeonLine("The Stockade", 1):find("probe", 1, true))
    eq(S.DungeonLine("Nowhere", 0), nil, "unknown and no runs: no line")
    assert(S.DungeonLine("Nowhere", 3):find("3 runs", 1, true))
end

-- John tools (F300): read the tracked state, save the sheet, run the probe; never a statistic's value
function T.test_john_tools()
    client()
    local ns = Mock.load("StatsData", "Stats", "History", "Tools", "Dump")
    ns.Stats.RegisterTools()
    ns.Stats.RegisterTools() -- idempotent
    local TL = ns.Tools
    local r = TL.Call("stats.tracked", { name = "Ragefire Chasm" })
    assert(r.ok, tostring(r.err)); eq(r.r.tracked, "no"); eq(r.r.n, nil, "no statistic values to John")
    eq(TL.Call("stats.tracked", { name = "Nowhere" }).r.tracked, "unknown")
    r = TL.Call("stats.capture", {})
    assert(r.ok and r.r.saved == true, tostring(r.err))
    r = TL.Call("stats.probe", {})
    assert(r.ok and ns.Dump.Running(), "probe started")
    for _, t in ipairs(TL.List()) do if t.name:find("^stats%.") then assert(not TL.ProtectedName(t.name), t.name) end end
    -- F352: ask for the target's sheet (never its values), the request's state, the compare switch
    _G.UnitIsUnit = function(a, b) return a == b end
    r = TL.Call("stats.inspect", {})
    assert(r.ok and r.r.ok == false and r.r.why, "no player targeted: refused with a reason")
    r = TL.Call("stats.inspect_state", {})
    assert(r.ok and r.r.pending == false)
    r = TL.Call("stats.compare", { on = true })
    assert(r.ok and ns.Stats.CompareOn() == true)
    for _, k in ipairs({ "stats.inspect", "stats.inspect_state" }) do assert(TL.reg[k] and not TL.reg[k].returns:find("value"), k) end
end

return T
