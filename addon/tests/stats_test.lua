-- Progress.lua: in-game achievements and statistics (only when the client has the API). Fake client by default.
-- F349 (spec wow-forever-cleanroom/specs/irs-stats.md s3.1, s4, s10; acceptance s9 cases 1, 4, 5, 7): the ID-keyed statistics reader
-- (Stats.lua) that replaced Progress.lua statistics(). Fake client: GetStatistic answers from a fixture table.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    for _, k in ipairs({ "GetCategoryList", "GetStatisticsCategoryList", "GetCategoryNumAchievements", "GetAchievementInfo", "GetStatistic", "GetCategoryInfo" }) do _G[k] = nil end
    return Mock.load("StatsData", "Stats", "Progress")
end

function T.test_export_achievements_and_stats_when_api_present()
    local ns = setup()
    local items = { [1] = { { 10, "Level 10", 10, true, 11, 4, 26 }, { 11, "Level 20", 10, false } }, [7] = { { 300, "Total deaths" }, { 301, "Fish caught" }, { 302, "Bad" } } }
    _G.GetCategoryList = function() return { 1 } end
    _G.GetStatisticsCategoryList = function() return { 7 } end
    _G.GetCategoryInfo = function(c) return c == 7 and "Deaths" or "General" end
    _G.GetCategoryNumAchievements = function(c) return #items[c] end
    _G.GetAchievementInfo = function(c, i) return unpack(items[c][i]) end
    _G.GetStatistic = function(id) return id == 60 and "--" or "1,234" end
    _G.UnitGUID = function() return "Player-1-00000001" end
    local p = ns.Progress.Export()
    assert(#p.achievements == 2 and p.achievements[1].id == 10 and p.achievements[1].done == true and p.achievements[1].at == "2026-11-04")
    assert(p.achievements[2].done == false and p.achievements[2].at == nil)
    assert(#p.stats == #ns.StatsData.ids - 1 and p.stats[1].id == ns.StatsData.ids[1][1], "every listed id that answered, the -- one skipped")
end

function T.test_absent_api_no_field()
    local ns = setup()
    local p = ns.Progress.Export()
    assert(p == nil or (p.achievements == nil and p.stats == nil))
    _G.GetCategoryList = function() error("boom") end
    _G.GetStatisticsCategoryList = function() return { 1 } end
    _G.GetCategoryNumAchievements = function() error("boom") end
    p = ns.Progress.Export()
    assert(p == nil or (p.achievements == nil and p.stats == nil))
end

local GOLD, SILVER, COPPER = "|TInterface\\MoneyFrame\\UI-GoldIcon:0:0:2:0|t", "|TInterface\\MoneyFrame\\UI-SilverIcon:0:0:2:0|t", "|TInterface\\MoneyFrame\\UI-CopperIcon:0:0:2:0|t"

-- every statistic answers "1" unless the fixture says otherwise (false = no value); `missing` ids are not in this build
local function client(fix, missing)
    fix, missing = fix or {}, missing or {}
    _G.GetStatistic = function(id) local v = fix[id]; if v == nil then return "1" end; if v == false then return nil end; return v end
    _G.C_AchievementInfo = { IsValidAchievement = function(id) return not missing[id] end }
    _G.GetServerTime = function() return Mock.now or 1765000000 end
    _G.GetGuildInfo = function() return "Torpor" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitGUID = function(u) return u == "player" and "Player-1-00000001" or nil end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInInstance = function() return false, "none" end
    _G.GetBuildInfo = function() return "1.60.1", "71346", "x", 16001 end
    local ns = Mock.load("StatsData", "Stats", "Progress")
    _G.TorporSimDB = {}
    return ns.Stats, ns
end

-- case 1: parsing
function T.test_parse_counts_coins_dashes_and_secrets()
    Mock.reset()
    local S = client()
    local function n(v, k) local e, why = S.Parse(v, k); return e and e.n, e and e.text, why end
    assert(n("1,234") == 1234 and n("1.234") == 1234 and n("7") == 7 and n("12,345,678") == 12345678)
    local x, t = n("1,23"); assert(x == nil and t == "1,23", "1,23 is display text, not a number")
    assert(n("3" .. GOLD .. " 2" .. SILVER .. " 1" .. COPPER) == 30201, "gold, silver, copper textures -> copper")
    assert(n("1,250" .. GOLD) == 12500000 and n("45" .. COPPER) == 45 and n("|cffffffff9|r" .. SILVER) == 900)
    assert(n("5|A:coin-gold:0:0|a 7|A:coin-copper:0:0|a") == 50007, "atlas coins")
    assert(select(3, n("5s 3g")) == "unreadable" and select(3, n("1" .. SILVER .. " 2" .. GOLD)) == "unreadable", "units out of order")
    assert(n("5g 3s 2c") == 50302, "letter coins in order")
    assert(select(3, n("1" .. GOLD .. " 120" .. SILVER)) == "unreadable", "silver over 99")
    assert(select(3, n("1" .. GOLD .. " x")) == "unreadable", "nothing may follow")
    assert(select(3, n("--")) == "dash" and select(3, n("-")) == "dash", "-- is not tracked, not 0")
    assert(select(3, n(nil)) == "none" and select(3, n("")) == "none")
    assert(select(3, n(Mock.SECRET)) == "secret", "a secret is unknown, never parsed")
    assert(select(3, n("none")) == "unreadable", "no digit: unreadable")
    local _, rec = n("21 (Warsong|cff00ff00 Gulch)", "r"); assert(rec == "21 (Warsong||cff00ff00 Gulch)", "records escape |: " .. tostring(rec))
    local _, r2 = n("21", "r"); assert(r2 == "21", "a record stays text, never a number")
    local _, long = n(("9"):rep(500) .. " x"); assert(#long == 400, "other text caps at 400")
    local _, lr = n(("9"):rep(300), "r"); assert(#lr == 200, "records cap at 200")
    local _, pipe = n(("1"):rep(199) .. "|x", "r"); assert(#pipe <= 200 and not pipe:find("[^|]|$"), "no half escape at the cut")
    local _, utf = n(("1"):rep(199) .. "\195\169", "r"); assert(#utf == 199, "no half UTF-8 character at the cut")
end

-- case 4: nothing in combat, in an instance, off Forever, or below 80 % answered
function T.test_own_capture_rules()
    Mock.reset()
    local S = client()
    Mock.combat = true
    assert(select(2, S.CaptureOwn()) == "combat")
    Mock.combat = false
    _G.IsInInstance = function() return true, "party" end
    assert(select(2, S.CaptureOwn()) == "instance")
    _G.IsInInstance = function() return false, "none" end
    _G.GetBuildInfo = function() return "1.15.8", "1", "x", 11508 end
    assert(select(2, S.CaptureOwn()) == "client")
    local fix = {}
    for i, r in ipairs(_G.TorporSim.StatsData.ids) do if i % 4 == 0 then fix[r[1]] = false end end -- 25 % no value
    S = client(fix)
    assert(select(2, S.CaptureOwn()) == "partial", "a half-loaded login is not a baseline")
    assert(#S.History() == 0)
    S = client({ [328] = "12" .. GOLD .. " 3" .. COPPER, [60] = "--", [1336] = "Murloc" }, { [107] = true })
    assert(S.CaptureOwn() == true)
    local h = S.History(); assert(#h == 1 and h[1].own and h[1].build == "71346" and h[1].name == "Torpor" and h[1].guid == "Player-1-00000001")
    local c = h[1]
    assert(c.e[328].n == 120003 and c.e[1336].text == "Murloc" and c.e[60] == nil and c.why[60] == "dash" and c.why[107] == "nobuild")
    assert(c.total == #_G.TorporSim.StatsData.ids - 1 and c.answered == c.total and c.avail == c.total - 1)
end

-- case 4: login +5 s and logout; a second capture within 12 h replaces the last; the 31st drops the oldest; newer schema = session-only
function T.test_login_logout_visits_cap_and_schema()
    Mock.reset()
    local S = client()
    local later
    _G.C_Timer = { After = function(s, fn) assert(s == 5); later = fn end }
    S.OnEvent("PLAYER_LOGIN")
    assert(#S.History() == 0 and later, "login waits 5 s")
    Mock.now = 1765000000; later()
    assert(#S.History() == 1)
    Mock.now = 1765000000 + 3600; S.OnEvent("PLAYER_LOGOUT")
    local h = S.History(); assert(#h == 1 and h[1].at == 1765003600 and h[1].visit == 1765000000, "same visit: replaced, visit kept")
    assert(S.CaptureOwn() == false, "identical time and build: no write")
    Mock.now = 1765000000 + 13 * 3600; S.CaptureOwn()
    assert(#S.History() == 2 and S.History()[2].visit == Mock.now, "12 h later: a new visit")
    for i = 1, 40 do Mock.now = 1766000000 + i * 86400; S.CaptureOwn() end
    h = S.History(); assert(#h == 30 and h[30].at == 1766000000 + 40 * 86400 and h[1].at == 1766000000 + 11 * 86400, "30 per character, oldest dropped")
    -- newer saved schema: read, never written over
    _G.TorporSimDB = { statSheets = { v = 99, g = { keep = true } } }
    S.Load()
    Mock.now = 1767000000
    assert(S.CaptureOwn() == true and #S.History() == 1, "session-only history still works")
    assert(_G.TorporSimDB.statSheets.v == 99 and _G.TorporSimDB.statSheets.g.keep == true and _G.TorporSimDB.statSheets.g["Player-1-00000001"] == nil, "a newer schema is never overwritten")
    Mock.now = nil
    _G.C_Timer = nil
end

-- case 5: only positive gains against the previous visit; text never; none while comparing
function T.test_delta_since_last_time()
    Mock.reset()
    local S = client()
    local a = { at = 100, e = { [1] = { n = 5 }, [2] = { n = 10 }, [3] = { text = "x 1" }, [4] = { n = 3 } } }
    local b = { at = 200, e = { [1] = { n = 9 }, [2] = { n = 8 }, [3] = { text = "x 2" }, [5] = { n = 1 } } }
    local d = S.Delta({ a, b }, b)
    assert(d[1] == 4 and d[2] == nil and d[3] == nil and d[4] == nil and d[5] == nil, "positive number gains only")
    local fresh = { at = 300, e = { [1] = { n = 12 } } }
    assert(S.Delta({ a, b }, fresh)[1] == 3, "an unsaved read compares with the newest older capture")
    assert(next(S.Delta({ a }, a)) == nil, "no baseline, no gains")
    assert(next(S.Delta({ a, b }, b, { compare = true })) == nil, "comparing shows no gains")
    assert(S.Gain(79600) == "+79.6k" and S.Gain(1300000) == "+1.3m" and S.Gain(9999) == "+9,999" and S.Gain(25000, "m"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") == "+2g", S.Gain(9999))
    assert(S.Since(30) == "just now" and S.Since(600) == "10 min" and S.Since(7200) == "2 hours" and S.Since(30 * 3600) == "yesterday" and S.Since(5 * 86400) == "5 days")
end

-- case 7: saved data is untrusted
function T.test_load_validation()
    Mock.reset()
    local S = client()
    local good = "Player-1-00000001"
    _G.TorporSimDB = { statSheets = { v = 1, g = {
        ["bad guid"] = { { at = 1765000000, build = "71346", e = { [107] = { n = 1 } } } },
        [good] = {
            { at = "1765000000", build = "71346", e = {} },
            { at = 1765000100, build = "71346", level = 1e9, name = "Tor\1por\n", own = true, e = { [107] = { n = 1 }, [1336] = { text = "a|cffb" } } },
            { at = 1765000100, build = "71346", e = {} },
            { at = 1765000050, build = "71346", own = false, name = "Other", e = { [1336] = { text = "mine" }, [107] = { n = "x" } } },
            { at = 9e9, build = "71346", e = {} },
        },
    } } }
    S.Load()
    local g = _G.TorporSimDB.statSheets.g
    assert(g["bad guid"] == nil, "bad GUID dropped")
    local h = g[good]
    assert(#h == 2, "string time, year > 2100 and the (time, build) duplicate dropped: " .. #h)
    assert(h[1].at == 1765000050 and h[2].at == 1765000100, "sorted by time")
    assert(h[1].e[1336] == nil, "own-only entries on someone else's sheet dropped")
    assert(h[1].e[107] == nil, "a non-number n dropped")
    assert(h[2].level == nil and h[2].name == "Torpor", "level 1e9 dropped, control characters stripped")
    assert(h[2].e[1336].text == "a||cffb", "text re-escaped")
end

-- the export: progress.stats = { {id, n} | {id, text} }, coin and text kept (the old reader dropped them)
function T.test_progress_exports_id_rows()
    Mock.reset()
    local _, ns = client({ [328] = "2" .. GOLD, [1336] = "Murloc", [60] = "--" })
    local rows = ns.Progress.Export().stats
    local by = {}
    for _, r in ipairs(rows) do by[r.id] = r end
    assert(by[328].n == 20000 and by[1336].text == "Murloc" and by[60] == nil and by[107].n == 1, "id rows with coin and text")
    for _, r in ipairs(rows) do assert(r.name == nil and r.qty == nil and r.cat == nil, "no name-keyed rows") end
    _G.GetStatistic = nil
    assert((ns.Progress.Export() or {}).stats == nil, "no API, no field")
end

-- F352 (spec s3.2, s5; acceptance s9 cases 2, 3): the inspected player's sheet via the achievement comparison request.
-- Fakes: a clock + C_Timer queue, the comparison slot (set/clear/getter), hooksecurefunc, the target unit.
local function cmpClient(o)
    Mock.reset()
    o = o or {}
    local st = { clock = 1000, timers = {}, set = {}, cleared = 0, read = {}, combat = false, guid = "Player-1-0000000B" }
    _G.GetTime = function() return st.clock end
    _G.C_Timer = { After = function(s, fn) st.timers[#st.timers + 1] = { at = st.clock + s, fn = fn } end }
    function st.advance(dt)
        local stop = st.clock + dt
        while true do
            local pick
            for i, t in ipairs(st.timers) do if t.at <= stop and (not pick or t.at < st.timers[pick].at) then pick = i end end
            if not pick then break end
            local t = table.remove(st.timers, pick)
            st.clock = math.max(st.clock, t.at); t.fn()
        end
        st.clock = stop
    end
    _G.hooksecurefunc = function(name, fn) local orig = _G[name]; _G[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end end
    _G.SetAchievementComparisonUnit = function(u) st.set[#st.set + 1] = u; return true end
    _G.ClearAchievementComparisonUnit = function() st.cleared = st.cleared + 1 end
    _G.GetComparisonStatistic = function(id) st.read[id] = true; return "5" end
    _G.CanInspect = function() return true end
    _G.UnitIsPlayer = function() return true end
    _G.UnitIsUnit = function(a, b) return a == b end
    _G.AchievementFrameComparison = nil
    local S, ns = client()
    _G.UnitGUID = function(u) if u == "player" then return "Player-1-00000001" end; if u == "target" then return st.guid end end
    _G.UnitFullName = function(u) if u == "target" then return "Brannoc Ashvale" end; return "Torpor" end
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    _G.InCombatLockdown = function() return st.combat end
    S.InstallCompare()
    st.msgs = {}
    S.OnCompare = function(p, why) st.msgs[#st.msgs + 1] = why or "ok" end
    return S, st, ns
end

-- case 2: the own-only records/averages are never read on a comparison and carry the reason
function T.test_compare_skips_own_only()
    local S, st = cmpClient()
    assert(S.Request("target", "button") == true and #st.set == 1 and st.set[1] == "target")
    S.OnComparisonReady(st.guid)
    local own = 0
    for _, r in ipairs(_G.TorporSim.StatsData.ids) do
        if r[3] then own = own + 1; assert(not st.read[r[1]], "own-only " .. r[1] .. " was read") end
    end
    assert(own >= 11)
    local h = S.History(st.guid)
    assert(#h == 1 and not h[1].own and h[1].name == "Brannoc Ashvale" and h[1].e[107].n == 5, "saved locally under their GUID")
    for _, r in ipairs(_G.TorporSim.StatsData.ids) do if r[3] then assert(h[1].e[r[1]] == nil and h[1].why[r[1]] == "ownonly") end end
    assert(st.cleared == 1 and S.Pending() == nil, "slot released after the read")
    assert(S.ExportRows()[1] and #S.History() == 0, "the export reads only your own sheet; theirs is not your history")
end

-- case 3: the flow
function T.test_compare_late_ready_and_target_change()
    local S, st = cmpClient()
    S.Request("target", "button")
    S.OnEvent("PLAYER_TARGET_CHANGED")
    assert(S.Pending() == nil and st.msgs[#st.msgs] == "target" and st.cleared == 1, "target change cancels and releases")
    S.OnComparisonReady(st.guid)
    assert(#S.History(st.guid) == 0, "a late ready event for a cancelled GUID is ignored")
    -- a new request for the same player is queued (5 s): a late reply must not fill it
    assert(select(2, S.Request("target", "button")) == "queued")
    S.OnComparisonReady(st.guid)
    assert(#S.History(st.guid) == 0 and S.Pending() and not S.Pending().sent, "the queued one is not filled by a late reply")
    S.OnComparisonReady("Player-1-0000000C")
    st.advance(5)
    assert(S.Pending().sent and #st.set == 2)
    S.OnComparisonReady("Player-1-0000000C")
    assert(S.Pending(), "another GUID's ready is not ours")
end

function T.test_compare_throttle_queues_then_sends()
    local S, st = cmpClient()
    assert(select(2, S.Request("target", "button")) == "sent")
    S.OnComparisonReady(st.guid)
    st.advance(2)
    local ok, state, secs = S.Request("target", "button")
    assert(ok and state == "queued" and secs == 3 and #st.set == 1, "5 s between requests: queued, nothing sent yet")
    assert(select(2, S.Request("target", "button")) == "inflight", "a second click reuses the request")
    st.combat = true
    st.advance(3)
    assert(#st.set == 1 and S.Pending() == nil and st.msgs[#st.msgs] == "combat", "gates are re-checked when the queued request fires")
    st.combat = false
    S.Request("target", "button")
    assert(#st.set == 2, "after the gap it sends at once")
    S.OnEvent("PLAYER_REGEN_DISABLED")
    assert(S.Pending() == nil and st.msgs[#st.msgs] == "combat", "combat during a request cancels it")
end

function T.test_compare_displacement_and_timeout()
    local S, st = cmpClient()
    S.Request("target", "button")
    _G.SetAchievementComparisonUnit("mouseover") -- another addon takes the slot
    assert(S.Pending() == nil and st.msgs[#st.msgs] == "displaced" and st.cleared == 0, "displacement cancels without releasing the slot")
    st.advance(4)
    local ok, state, secs = S.Request("target", "button")
    assert(ok and state == "queued" and secs == 1, "5 s back-off after another user of the slot")
    st.advance(1)
    assert(#st.set == 3 and S.Pending().sent)
    st.advance(15)
    assert(S.Pending() == nil and st.msgs[#st.msgs] == "timeout" and st.cleared == 1, "15 s deadline")
    st.advance(60)
    assert(#st.set == 3, "never auto-retried")
    -- the Blizzard comparison window open: refused
    _G.AchievementFrameComparison = { IsShown = function() return true end }
    assert(select(2, S.Request("target", "button")) == "blizzard")
    _G.AchievementFrameComparison = nil
    -- yourself: read directly, nothing sent
    st.advance(10)
    local ok2, state2 = S.Request("player", "button")
    assert(ok2 and state2 == "own" and #st.set == 3)
end

-- s5 guard: Blizzard's comparison frame hears the ready event only while it is shown
function T.test_blizzard_comparison_guard()
    local S, st = cmpClient()
    local reg, scripts = {}, {}
    local f = { shown = false, IsShown = function(self) return self.shown end, RegisterEvent = function(_, e) reg[e] = true end,
        UnregisterEvent = function(_, e) reg[e] = nil end, HookScript = function(_, k, fn) scripts[k] = fn end }
    reg.INSPECT_ACHIEVEMENT_READY = true
    _G.AchievementFrameComparison = f
    S.OnEvent("ADDON_LOADED", "Blizzard_AchievementUI")
    assert(not reg.INSPECT_ACHIEVEMENT_READY and scripts.OnShow and scripts.OnHide)
    f.shown = true; scripts.OnShow(f); assert(reg.INSPECT_ACHIEVEMENT_READY)
    f.shown = false; scripts.OnHide(f); assert(not reg.INSPECT_ACHIEVEMENT_READY)
    _G.AchievementFrameComparison = nil
end

-- F352 strip (spec s10, s11): headline counters of their sheet; "you" beside them when comparing (no gains then), else gains since last time
function T.test_strip_rows_with_and_without_compare()
    local S, st = cmpClient()
    local G = st.guid
    local old = { guid = G, at = 100, e = { [107] = { n = 1000 }, [98] = { n = 50 } }, why = {} }
    local cur = { guid = G, at = 200, e = { [107] = { n = 1500 }, [98] = { n = 50 }, [333] = { n = 1234567 } }, why = { [60] = "dash" } }
    _G.TorporSimDB.statSheets = { v = 1, g = { [G] = { old, cur } } }
    local rows = S.Strip(cur)
    local by = {}
    for _, r in ipairs(rows) do by[r.id] = r end
    assert(by[107].them == "1,500" and by[107].gain == "+500" and by[107].you == nil, "gain since last time")
    assert(by[98].gain == nil, "no gain when it did not grow")
    assert(by[60].them == "-" and by[60].tip:find("not tracked"), "a dash with its reason")
    assert(by[333].them:find("123g"), "money through the coin formatter")
    local mine = { e = { [107] = { n = 42 } }, why = {} }
    rows = S.Strip(cur, mine)
    for _, r in ipairs(rows) do by[r.id] = r end
    assert(by[107].you == "42" and by[107].gain == nil, "compare: your number beside theirs, no gains")
    assert(by[98].you == "-", "compare: your missing value is a dash")
end

-- inspected players are capped (SavedVariables stay bounded): the least recently read one goes; your own characters never do
function T.test_inspected_players_capped()
    local S = cmpClient()
    S.Store({ guid = "Player-1-00000001", own = true, at = 1, build = "1", e = {}, why = {} })
    for i = 1, S.OTHERS + 5 do S.Store({ guid = string.format("Player-1-%08X", 0x100 + i), at = 100 + i, build = "1", e = {}, why = {} }) end
    local others = 0
    for g, l in pairs(_G.TorporSimDB.statSheets.g) do if not l[#l].own then others = others + 1 end end
    assert(others == S.OTHERS, "at most S.OTHERS inspected players kept, got " .. others)
    assert(#S.History("Player-1-00000001") == 1, "your own sheet is never evicted")
    assert(#S.History("Player-1-00000101") == 0 and #S.History(string.format("Player-1-%08X", 0x100 + S.OTHERS + 5)) == 1, "oldest out, newest in")
end

-- F352 Inspect hooks (Raid.lua): Inspect opening queues the request after the gear inspect; closing cancels what it started
function T.test_inspect_show_queues_and_hide_cancels()
    local S, st, ns = cmpClient()
    ns = Mock.load("StatsData", "Stats", "Raid")
    S = ns.Stats
    S.InstallCompare()
    _G.InspectFrame = { unit = "target", IsShown = function() return true end }
    ns.Raid.OnInspectShow()
    local p = S.Pending()
    assert(p and p.by == "inspect" and not p.sent and #st.set == 0, "queued after the gear inspect, never in parallel")
    ns.Raid.OnInspectHide()
    assert(S.Pending() == nil, "closing Inspect cancels its own request")
    _G.TorporSimDB.statsInspect = false
    ns.Raid.OnInspectShow()
    assert(S.Pending() == nil, "open-with-Inspect off: nothing starts")
    _G.InspectFrame = nil
end

return Mock.sandbox(T)
