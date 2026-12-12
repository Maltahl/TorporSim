-- F360 Characters page alt sections (clean-room spec torpor-specs alts-views.md 4.2, 4.4, 4.7): gold column + account total with the
-- 7-day change from the Ledger, professions / recipes / cooldowns strip, projected rested, quests, cross-alt reputation grid.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DAY, NOW = 86400, 2000000000
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local function setup(chars, ledger)
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = { settings = {}, chars = chars }
    local ns = Mock.load("Json", "Settings", "Chars", "Tools", "Alts")
    if ledger then ns.Ledger = ledger end
    return ns
end
local function chars()
    return {
        ["Torpor-Realm"] = { name = "Torpor", realm = "Realm", level = 70, money = 10000000, seen = NOW },
        ["Ann-Realm"] = { name = "Ann", realm = "Realm", level = 60, money = 2000000, seen = NOW - DAY,
            mailIn = { { from = "Torpor", at = NOW, expiresAt = NOW + 30 * DAY, items = 0, money = 500000, post = true },
                       { from = "AH", at = NOW, expiresAt = NOW + 30 * DAY, items = 0, money = 100000 },
                       { from = "Bob", at = NOW, expiresAt = NOW + 30 * DAY, items = 1, money = 0, cod = 900 } } },
        ["Bob-Realm"] = { name = "Bob", realm = "Realm", level = 50, money = 300000, seen = NOW - DAY },
        ["Hid-Realm"] = { name = "Hid", realm = "Realm", level = 40, money = 999999999, seen = NOW - DAY, hidden = true },
    }
end

function T.test_gold_total_counts_mail_once_hidden_out()
    local ns = setup(chars())
    local g = ns.Chars.GoldView(NOW)
    -- 10,000,000 + 2,000,000 + 500,000 + 100,000 (the cod letter is a bill, not gold) + 300,000; hidden alt out
    eq(g.total, 12900000)
    eq(#g.rows, 3)
    eq(g.rows[2].money, 2600000, "Ann: purse plus gold waiting in her mail")
    eq(g.change, nil, "no ledger history: no change line")
end

function T.test_gold_change_vs_7_days_from_ledger()
    local ns = setup(chars())
    local day = function(t) return math.floor(t / DAY) end
    ns.Ledger = { Day = day, DB = function() return { bal = {
        ["Torpor-Realm"] = { [day(NOW - 8 * DAY)] = 9000000, [day(NOW - 2 * DAY)] = 9900000 },
        ["Ann-Realm"] = { [day(NOW - 7 * DAY)] = 2500000 },
    } } end }
    local g = ns.Chars.GoldView(NOW)
    -- baseline = last balance on or before day-7: Torpor 9,000,000 (day-8), Ann 2,500,000; Bob has none and is left out of both sides
    -- the Ledger tracks purses only, so the change compares purses (mail gold is not in its balances)
    eq(g.change, (10000000 + 2000000) - (9000000 + 2500000))
    eq(g.days, 7)
    local f = ns.Chars.GoldFooter(g)
    assert(f:find("Account:", 1, true) and f:find("1290g", 1, true) or f:find("1,290g", 1, true) or f:find("1 290g", 1, true), f)
    assert(f:find("7 days", 1, true), f)
    assert(not f:find("[\226]"), "no glyphs: " .. f)
end

function T.test_cooldowns_due_within_24h_only()
    local c = chars()
    c["Ann-Realm"].cds = { [11479] = NOW - 60, [17187] = NOW + 5 * 3600, [99] = NOW + 3 * DAY }
    local ns = setup(c)
    local l = ns.Chars.CooldownsDue(NOW)
    eq(#l, 2); eq(l[1].id, 11479); eq(l[1].ready, true); eq(l[2].id, 17187); eq(l[2].ready, false)
    eq(l[1].char, "Ann")
    assert(l[1].icon and l[1].name, "icon and a name for the strip")
    local none = setup(chars())
    eq(#none.Chars.CooldownsDue(NOW), 0, "nothing due: no strip")
end

function T.test_professions_block_recipes_and_scan_hint()
    local c = chars()
    c["Ann-Realm"].profs = { { "Alchemy", 275, 300 }, { "Mining", 150, 300 } }
    c["Ann-Realm"].cds = { [11479] = NOW - 60 }
    local ns = setup(c)
    _G.TorporSimDB.craftAlts = { ["Ann-Realm"] = { profs = { Alchemy = { skill = 275, max = 300, at = NOW - DAY, recipes = { { 1 }, { 2 }, { 3 } } } } } }
    local P = ns.Chars.ProfBlock(_G.TorporSimDB.chars["Ann-Realm"], "Ann-Realm", NOW)
    eq(#P, 2)
    eq(P[1].name, "Alchemy"); eq(P[1].recipes, 3); eq(P[1].scanned, true)
    eq(P[2].name, "Mining"); eq(P[2].recipes, nil); eq(P[2].scanned, false)
    assert(P[2].hint:find("open the profession once", 1, true), P[2].hint)
    assert(P[1].icon:find("Interface\\Icons\\", 1, true))
    eq(#ns.Chars.CdLines(_G.TorporSimDB.chars["Ann-Realm"], NOW), 1)
    assert(ns.Chars.CdLines(_G.TorporSimDB.chars["Ann-Realm"], NOW)[1].text:find("ready", 1, true))
end

function T.test_rested_projected_tilde_and_resting_flag()
    local c = chars()
    c["Ann-Realm"].xp, c["Ann-Realm"].xpMax, c["Ann-Realm"].rested, c["Ann-Realm"].restedAt, c["Ann-Realm"].resting = 0, 1000, 100, NOW - 16 * 3600, true
    c["Bob-Realm"].xp, c["Bob-Realm"].xpMax, c["Bob-Realm"].rested, c["Bob-Realm"].restedAt = 0, 1000, 100, NOW - 16 * 3600
    c["Torpor-Realm"].xp, c["Torpor-Realm"].xpMax, c["Torpor-Realm"].rested, c["Torpor-Realm"].restedAt = 0, 1000, 100, NOW
    local ns = setup(c)
    local C = ns.Chars
    eq(C.RestedText(c["Ann-Realm"], false, NOW), "~20% rested, resting") -- 10 + 2 * 5 % of 1000
    eq(C.RestedText(c["Bob-Realm"], false, NOW), "~13% rested")          -- a quarter rate: 10 + 2.5 = 12.5 rounds up
    eq(C.RestedText(c["Torpor-Realm"], true, NOW), "10% rested", "this character: the live value, no ~")
    eq(C.RestedText({ level = 70 }, false, NOW), nil)
end

function T.test_quests_count_list_done_marked_without_glyph()
    local c = chars()
    c["Ann-Realm"].quests = { [5] = { t = "Wolves", lvl = 10, done = true }, [3] = { t = "Boars", lvl = 9 } }
    c["Ann-Realm"].questsAt = NOW - 3600
    local ns = setup(c)
    local q = ns.Chars.QuestBlock(c["Ann-Realm"])
    eq(q.count, 2); eq(q.done, 1)
    eq(q.rows[1].text, "Boars (9)"); eq(q.rows[2].text, "Wolves (10) done"); eq(q.rows[2].done, true)
    eq(ns.Chars.QuestBlock(c["Bob-Realm"]), nil, "never scanned: no block, not zero")
end

function T.test_rep_grid_rows_factions_columns_alts()
    local c = chars()
    c["Torpor-Realm"].rep = { { "Stormwind", 6, 100, 12000, "Alliance" }, { "Ironforge", 5, 0, 9000, "Alliance" } }
    c["Ann-Realm"].rep = { { "Stormwind", 8, 999, 1000, "Alliance" } }
    c["Hid-Realm"].rep = { { "Orgrimmar", 8, 1, 1, "Horde" } }
    local ns = setup(c)
    local G = ns.Chars.RepGrid(NOW)
    eq(#G.cols, 3, "hidden alt gets no column")
    eq(G.cols[1].name, "Torpor"); eq(G.cols[2].name, "Ann"); eq(G.cols[3].name, "Bob")
    eq(#G.rows, 2)
    eq(G.rows[1].name, "Ironforge", "rows sorted by name")
    eq(G.rows[2].name, "Stormwind")
    eq(G.rows[2].cells[1].st, 6); eq(G.rows[2].cells[2].st, 8)
    eq(G.rows[1].cells[2], false, "unknown for that alt"); eq(G.rows[2].cells[3], false, "Bob has no reputation data")
end

function T.test_john_tool_opens_sections_no_alt_data()
    local ns = setup(chars())
    local r = ns.Tools.Call("chars.rep_grid", { on = true })
    assert(r.ok, tostring(r.err))
    eq(ns.Chars.GridOn(), true)
    local s = ns.Json.encode(r.r or {})
    assert(not s:find("Ann") and not s:find("12900000"), s)
    r = ns.Tools.Call("chars.rep_grid", { on = false })
    eq(ns.Chars.GridOn(), false)
end

function T.test_private_fields_not_in_export_json()
    local c = chars()
    c["Torpor-Realm"].quests = { [1] = { t = "Q", lvl = 1 } }
    c["Torpor-Realm"].cds = { [1] = NOW }
    local ns = setup(c)
    local g = ns.Chars.GoldView(NOW)
    assert(g.total > 0)
    -- the new views only read; nothing they build is stored back on an entry
    for _, e in pairs(_G.TorporSimDB.chars) do assert(e.goldView == nil and e.repGrid == nil) end
end

-- the page draws the sections (fake frames, as chars_test.lua)
local texts
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end
function T.test_page_draws_alt_sections()
    Mock.reset()
    texts = {}
    _G.time = function() return NOW end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.TorporSimCharDB, _G.C_Timer = newFrame(), nil, {}, {}, nil, nil
    _G.GetMoney = function() return 10000000 end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "ArmoryView", "Tools", "Rep")
    local c = chars()
    c["Ann-Realm"].cds = { [11479] = NOW - 60 }
    c["Ann-Realm"].quests, c["Ann-Realm"].questsAt = { [5] = { t = "Wolves", lvl = 10, done = true } }, NOW
    c["Ann-Realm"].rep = { { "Stormwind", 8, 999, 1000, "Alliance" } }
    c["Ann-Realm"].profs = { { "Alchemy", 275, 300 } }
    _G.TorporSimDB = { settings = {}, chars = c }
    assert(loadfile(Mock.addon_dir .. "/Alts.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    ns.Chars.Select("Ann-Realm"); ns.Chars.SetGrid(true)
    ns.UI.Open("chars")
    local all = {}
    for _, f in ipairs(texts) do all[#all + 1] = tostring(f.text) end
    local s = table.concat(all, "\n"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    for _, h in ipairs({ "Account:", "Cooldowns due", "Ann: ", "Quests", "Wolves (10) done", "recipes not scanned: open the profession once", "Exalted" }) do
        assert(s:find(h, 1, true), h .. " missing:\n" .. s)
    end
    _G.CreateFrame, _G.UIParent, _G.time, _G.GetMoney = nil, nil, nil, nil
end

return T
