-- 4.20 wave 6 "irs-stats-3" (spec wow-forever-cleanroom/specs/irs-stats.md s4, s10, s11):
--   F356 Characters view: a Statistics section per character (overview groups, dungeons & raids, "since last time" gains) and a
--        local list of inspected sheets (sortable, open any) in the same page - no new tab. Compare with me off by default; while
--        comparing no gains. John tools (F300) for this module.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ME, BRAN, ALDA = "Player-1-00000001", "Player-1-0000000B", "Player-1-0000000C"
local NOW = 1765000000
local function world(...)
    Mock.reset()
    _G.CreateFrame = nil
    _G.GetServerTime = function() return NOW end
    _G.time = function() return NOW end
    _G.UnitGUID = function(u) return u == "player" and ME or nil end
    _G.GetBuildInfo = function() return "1.60.1", "71346", "x", 16001 end
    _G.GetStatistic = function(id) return ({ [107] = "500", [98] = "40" })[id] or "1" end
    local function cap(g, at, e, o) local c = { guid = g, at = at, visit = at, build = "71346", e = e, why = {} }; for k, v in pairs(o or {}) do c[k] = v end; return c end
    _G.TorporSimDB = {
        chars = { ["Torpor-"] = { name = "Torpor", realm = "", class = "shaman", level = 30, guid = ME } },
        statSheets = { v = 1, g = {
            [ME] = { cap(ME, NOW - 2 * 86400, { [107] = { n = 400 }, [98] = { n = 40 }, [6137] = { n = 2 } }, { own = true }),
                cap(ME, NOW - 600, { [107] = { n = 500 }, [98] = { n = 40 }, [6137] = { n = 3 }, [333] = { n = 25000 }, [95] = { text = "3" } }, { own = true }) },
            [BRAN] = { cap(BRAN, NOW - 3 * 86400, { [107] = { n = 47000 } }, { name = "Brannoc Ashvale", class = "WARRIOR", level = 28, guild = "Torpor" }),
                cap(BRAN, NOW - 3600, { [107] = { n = 48211 }, [98] = { n = 1204 } }, { name = "Brannoc Ashvale", class = "WARRIOR", level = 29, guild = "Torpor" }) },
            [ALDA] = { cap(ALDA, NOW - 86400, { [107] = { n = 9000 } }, { name = "Aldaric Venn", class = "MAGE", level = 41 }) },
        } },
    }
    return Mock.load("StatsData", "Stats", "Chars", ...)
end
local function row(sheet, id)
    for _, g in ipairs(sheet.groups) do for _, r in ipairs(g.rows) do if r.id == id then return r, g end end end
end

-- F356: your own character's detail carries its Statistics: the newest saved sheet in overview groups, gains since the visit before
function T.test_own_character_statistics_with_gains()
    local ns = world()
    local D = ns.Chars.Model({}).detail
    local s = assert(D.stats, "the detail pane has a Statistics section")
    local titles = {}
    for _, g in ipairs(s.groups) do titles[#titles + 1] = g.title end
    eq(table.concat(titles, ","), "Combat,Adventure,PvP,Professions,Wealth,Consumed & Collected", "overview groups in order")
    local r, g = row(s, 107)
    eq(g.title, "Combat"); eq(r.value, "500"); eq(r.gain, "+100", "since last time"); eq(r.you, nil)
    eq(row(s, 98).gain, nil, "no gain when it did not grow")
    eq(row(s, 95).value, "3", "a text record is shown"); eq(row(s, 95).gain, nil, "text never has a gain")
    eq(g.gains, 1, "the group header counts its gains")
    eq(s.legend, "+ since 2 days", "the baseline's age")
    -- dungeons & raids: the best boss count, gains too; raids apart and never in 'cleared'
    local bfd
    for _, x in ipairs(s.dungeons) do if x.name == "Blackfathom Deeps" then bfd = x end end
    eq(bfd.n, 3); eq(bfd.gain, "+1"); eq(bfd.raid, false)
    eq(s.cleared, "1 of 22 tracked dungeons cleared")
    for _, x in ipairs(s.dungeons) do
        if x.name == "Ragefire Chasm" then eq(x.n, nil, "not tracked shows no count"); assert(x.note:find("not tracked"), x.note) end
    end
    -- an alt without a saved sheet says how to get one
    _G.TorporSimDB.chars["Alt-"] = { name = "Alt", realm = "", class = "mage", level = 10, guid = "Player-1-000000AA" }
    D = ns.Chars.Model({ sel = "Alt-" }).detail
    eq(D.stats.empty, "No statistics saved yet: log in on this character once (saved out of combat and outside instances)")
end

-- F356: inspected sheets are a local list (never your own), sortable by name, last read or level
function T.test_inspected_list_sorts()
    local ns = world()
    local C = ns.Chars
    local function names(by) local t = {}; for _, x in ipairs(C.Inspected(by)) do t[#t + 1] = x.name end; return table.concat(t, ",") end
    eq(names("recent"), "Brannoc Ashvale,Aldaric Venn", "newest read first")
    eq(names("name"), "Aldaric Venn,Brannoc Ashvale")
    eq(names("level"), "Aldaric Venn,Brannoc Ashvale", "highest level first")
    eq(names(), "Brannoc Ashvale,Aldaric Venn", "recent by default")
    local x = C.Inspected("name")[2]
    eq(x.guid, BRAN); eq(x.level, 29); eq(x.cls, "warrior"); eq(x.n, 2, "captures kept")
    -- the page's list filter: inspected cards in the chosen order, opening one shows its sheet
    local m = C.Model({ list = "inspected", sort = "name" })
    eq(#m.cards, 2); eq(m.cards[1].name, "Aldaric Venn"); assert(m.cards[1].seen:find("Read 1 d ago", 1, true), m.cards[1].seen)
    eq(m.cards[1].selected, true, "the first one opens when none is picked")
    m = C.Model({ list = "inspected", sort = "name", isel = BRAN })
    local D = m.detail
    eq(D.inspected, true); eq(D.name, "Brannoc Ashvale"); assert(D.line:find("Level 29 Warrior", 1, true), D.line)
    eq(row(D.stats, 107).gain, "+1,211", "their gain since your previous read")
    assert(D.privacy:find("this computer only", 1, true) and D.privacyTip:find("never exported", 1, true), D.privacy)
    eq(C.Model({ list = "inspected", isel = "Player-1-0000DEAD" }).detail.name, "Brannoc Ashvale", "a gone sheet falls back to the first")
end

-- F356: compare with me is off by default and remembered; while comparing, your number beside theirs and no gains
function T.test_compare_with_me_on_inspected_sheet()
    local ns = world()
    local C, S = ns.Chars, ns.Stats
    eq(S.CompareOn(), false, "off by default")
    local D = C.Model({ list = "inspected", isel = BRAN }).detail
    eq(D.compare, false); eq(row(D.stats, 107).you, nil)
    S.SetCompare(true)
    D = C.Model({ list = "inspected", isel = BRAN }).detail
    eq(D.compare, true)
    local r = row(D.stats, 107)
    eq(r.value, "48,211"); eq(r.you, "500", "your live sheet beside theirs"); eq(r.gain, nil, "no gains while comparing")
    eq(D.stats.legend, nil, "no gains legend while comparing")
    -- your own character never compares with itself
    D = C.Model({}).detail
    eq(row(D.stats, 107).you, nil); eq(row(D.stats, 107).gain, "+100")
end

-- F356 John tools (F300): open a sheet in the Characters page and sort the inspected list; never a statistic's value
function T.test_john_tools()
    local ns = world("Tools")
    local C = ns.Chars
    C.RegisterTools(); C.RegisterTools()
    local TL = ns.Tools
    local r = TL.Call("stats.open", { name = "brannoc" })
    assert(r.ok and r.r == true, tostring(r.err))
    eq(C.Selected("inspected"), BRAN)
    r = TL.Call("stats.open", { name = "Torpor" })
    assert(r.ok and r.r == true); eq(C.Selected(), "Torpor-")
    eq(TL.Call("stats.open", { name = "Nobody" }).r, false)
    r = TL.Call("stats.sort", { by = "level" })
    assert(r.ok and r.r.by == "level")
    assert(not TL.Call("stats.sort", { by = "gold" }).ok, "only name, recent, level")
    for _, k in ipairs({ "stats.open", "stats.sort" }) do assert(TL.reg[k] and not TL.ProtectedName(k), k) end
end

-- F356: a newer saved schema is session-only (spec s9.4): the inspected list reads the session, never the raw newer data
function T.test_inspected_list_newer_schema_is_session_only()
    local ns = world()
    _G.TorporSimDB.statSheets.v = 2
    ns.Stats.Load()
    eq(#ns.Chars.Inspected(), 0, "no raw sheets from a newer schema")
    local m = ns.Chars.Model({ list = "inspected", isel = BRAN })
    eq(m.detail, nil, "nothing to open, no error")
end

return T
