-- F128: seasonal and raid-night header accents (Theme.Season / Theme.HeaderAccent / Theme.ApplyHeaderAccent) and the header.* John tools.
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function at(y, m, d, h) return os.time({ year = y, month = m, day = d, hour = h or 12 }) end

local function load(tools)
    local ns = {}
    assert(loadfile(dir .. "/../TorporSim/Theme.lua"))("TorporSim", ns)
    ns.Tools = tools
    assert(loadfile(dir .. "/../TorporSim/HeaderAccent.lua"))("TorporSim", ns)
    return ns
end

function T.test_season_windows()
    local TH = load().Theme
    eq(TH.Season(at(2026, 12, 20)).key, "winter")
    eq(TH.Season(at(2027, 1, 2)).key, "winter", "wraps the new year")
    eq(TH.Season(at(2027, 1, 3)), nil)
    eq(TH.Season(at(2026, 10, 25)).key, "hallows")
    eq(TH.Season(at(2026, 6, 10)), nil)
    eq(TH.Season(nil), nil, "no time: none")
end

function T.test_raid_night_and_priority()
    local TH = load().Theme
    local mon = at(2026, 12, 14) -- a Monday
    eq(os.date("%a", mon), "Mon")
    eq(TH.HeaderAccent(mon, { "Sun", "Mon" }, false).key, "raid")
    eq(TH.HeaderAccent(at(2026, 12, 9), { "Sun", "Mon" }, false), nil, "plain Wednesday: none")
end

function T.test_raid_night_beats_season_and_reduce_motion()
    local TH = load().Theme
    local sun = at(2026, 12, 20); eq(os.date("%a", sun), "Sun")
    local a = TH.HeaderAccent(sun, { "Sun" }, false)
    eq(a.key, "raid"); eq(a.pulse, true)
    eq(TH.HeaderAccent(sun, { "Sun" }, true).pulse, false, "reduce motion: still colour, no pulse")
    local w = TH.HeaderAccent(at(2026, 12, 22), { "Sun" }, false)
    eq(w.key, "winter"); eq(w.pulse, false)
    eq(TH.HeaderAccent(at(2026, 12, 22), "junk", false).key, "winter", "bad nights ignored")
end

function T.test_apply_sets_rule_and_pulse()
    local TH = load().Theme
    local col, groups = nil, 0
    local rule = { SetColorTexture = function(_, r, g, b, a) col = { r, g, b, a } end, }
    local res = TH.ApplyHeaderAccent(rule, at(2026, 12, 22), { "Sun" }, false, { CreatePulse = function() groups = groups + 1; return { Play = function() end, Stop = function() end } end })
    eq(res.key, "winter"); assert(col, "colour set")
    eq(groups, 0, "season has no pulse")
    local res2 = TH.ApplyHeaderAccent(rule, at(2026, 12, 20), { "Sun" }, false, { CreatePulse = function() groups = groups + 1; return { Play = function() end, Stop = function() end } end })
    eq(res2.key, "raid"); eq(groups, 1)
    local gold = TH.C.gold
    TH.ApplyHeaderAccent(rule, at(2026, 6, 10), { "Sun" }, false)
    eq(col[1], gold[1], "plain day: back to gold")
end

function T.test_tools_registered_safe()
    local reg = {}
    local tools = { Register = function(n, d) reg[n] = d; return true end }
    local ns = load(tools)
    assert(reg["header.accent"] and reg["header.accent"].kind == "read")
    assert(reg["header.set_seasonal"] and reg["header.set_seasonal"].kind == "action")
    for n in pairs(reg) do assert(n:match("^header%.")) end
    _G.TorporSimDB = {}
    reg["header.set_seasonal"].run({ on = false })
    eq(_G.TorporSimDB.settings.headerAccent, false)
    eq(reg["header.accent"].run({}).on, false)
    reg["header.set_seasonal"].run({ on = true })
    eq(reg["header.accent"].run({}).on, true)
    _G.TorporSimDB = nil
end
return T
