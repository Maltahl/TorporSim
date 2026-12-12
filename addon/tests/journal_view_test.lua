-- JournalView.lua smoke: the Dungeons & Raids page draws the card grid, a card opens the detail (checklist, Bosses, Quests with a chain),
-- Raids and PvP draw, search falls back to the item list, the Drop list jump opens a detail. Frames are a permissive mock.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local texts, buttons
local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn; if n == "OnClick" then buttons[#buttons + 1] = s end end end
        if k == "HookScript" then return function(s, n, fn) s.scripts[n] = s.scripts[n] or fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() local x = newFrame(); texts[#texts + 1] = x; return x end end
        if k == "GetChecked" then return function() return false end end
        if k == "GetWidth" then return function() return 560 end end
        if k == "GetHeight" or k == "GetStringHeight" or k == "GetStringWidth" or k == "GetFrameLevel" or k == "GetVerticalScroll" then return function() return 12 end end
        if k == "ScrollBar" then return nil end
        return function(s) return s end
    end })
end
local function shownText()
    local t = {}
    for _, f in ipairs(texts) do if f.text ~= "" then t[#t + 1] = tostring(f.text) end end
    for _, b in ipairs(buttons) do if b.text ~= "" then t[#t + 1] = tostring(b.text) end end
    return table.concat(t, "\n")
end
local function setup(data)
    Mock.reset({ level = 16 })
    texts, buttons = {}, {}
    _G.TorporSimGuildData = nil
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(), nil, {}, {}, nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 16 end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function(id) return "Item" .. id end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return q == 100 end, GetLogIndexForQuestID = function() return nil end }
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function()
        _G.TorporSimGuildData = data or { meta = { build = "x", ver = 1 }, inst = {
            { n = "Hall of Thanes", lv = "13-20", loc = "Ironforge", d = "d", b = { { n = "Magmatus", lv = 16, l = { { id = 1, n = "Girdle", s = "Waist", p = 12 } } } },
              q = { { id = 100, n = "First", lv = 15, npc = "Ghost", z = "Ironforge", o = "Do it" }, { id = 101, n = "Second", npc = "Ghost, inside", pre = { 100 } } } } },
            ri = { ["Onyxia's Lair"] = { raid = 1, b = { "Lucifron" } } }, qgist = { [101] = "A note" } }
        return true end }
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Diagnostics", "Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Settings", "GuildData", "Attune", "Way", "Journal", "JournalSets", "PartyQuests", "JournalView", "GuildTabs")
    return ns, errs
end
local function click(label)
    for i = #buttons, 1, -1 do local b = buttons[i]; if b.text == label and b.scripts.OnClick then b.scripts.OnClick(b); return true end end
    error("no button " .. label)
end

function T.test_grid_detail_raids_pvp_and_jump()
    local ns, errs = setup()
    ns.UI.Open("gdungeons")
    local s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Hall of Thanes", 1, true) and s:find("1 / 2", 1, true) and s:find("13-20", 1, true) and s:find("Levels 10-19", 1, true)
        and s:find("1 dungeon", 1, true) and s:find("Bosses, loot, quests and keys of every dungeon", 1, true) and s:find("NEW", 1, true), s) -- the table (owner 2026-12-09)
    -- open the card: checklist, bosses with loot
    ns.GD.state.jv.open = "Hall of Thanes"; ns.JournalView.Refresh(true)
    s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Checklist before you enter Hall of Thanes", 1, true) and s:find("Can drop 1 items", 1, true) and s:find("Item1", 1, true), s)
    -- quests tab with the chain expanded
    ns.GD.state.jv.tab = "quests"; ns.GD.state.jv.chains[101] = true; ns.GD.state.jv.quest = 2; ns.JournalView.Refresh()
    s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Quests  |  1/2", 1, true) and s:find("1. |TInterface\\RaidFrame\\ReadyCheck-Ready:12|t First", 1, true) and s:find("2. Second", 1, true) and s:find("A note", 1, true), s)
    -- the chain icon: hover says "Required quests", a click collapses the chain, a second click opens it again
    local function chainSpec() for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and sp.btnClick and sp.shown ~= false and b.shown then return sp end end end
    local sp = chainSpec()
    assert(sp and sp.btnTip[1] == "Required quests")
    sp.btnClick()
    assert(not ns.GD.state.jv.chains[101], "collapsed")
    chainSpec().btnClick()
    assert(ns.GD.state.jv.chains[101], "expanded again")
    -- Track without coordinates: the button says so
    local track
    for _, b in ipairs(buttons) do if b.text == "Track" and b.shown then track = b end end
    assert(track and rawget(track, "tip"):find("No location data", 1, true), tostring(track and rawget(track, "tip")))
    -- raids and pvp
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "raid"; ns.JournalView.Refresh(true)
    assert(shownText():find("Onyxia's Lair", 1, true) and shownText():find("40 Players", 1, true) and shownText():find("Attunement", 1, true))
    ns.GD.state.jv.open = "Onyxia's Lair"; ns.JournalView.Refresh(true)
    -- before WoW: Forever's raids open: a countdown, after it the weekly reset
    local closed = select(2, ns.JournalView.RaidOpen())
    assert(shownText():find(closed and "Raids open in %d+d %d%dh %d%dm" or "Resets in"), shownText())
    local realTime = _G.time
    _G.time = function() return ns.Journal.RAID_OPEN + 60 end
    ns.JournalView.Refresh(true)
    assert(shownText():find("Resets in", 1, true) and not shownText():find("Raids open", 1, true))
    _G.time = function() return ns.Journal.RAID_OPEN - 86400 - 13 * 60 end
    assert(ns.JournalView.RaidClock():find("Raids open in 1d 00h 13m", 1, true), ns.JournalView.RaidClock())
    _G.time = realTime
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "pvp"; ns.JournalView.Refresh(true)
    assert(shownText():find("Warsong Gulch", 1, true))
    ns.GD.state.jv.open = "Arathi Basin"; ns.JournalView.Refresh(true)
    assert(shownText():find("Level bracket: 20-60", 1, true))
    assert(#errs == 0, tostring(errs[1]))
    -- an item search with no dungeon of that name: the overlay steps aside for the old item list
    ns.GD.state.jv.open = nil; ns.GD.state.jv.kind = "dungeon"; ns.GD.state.jf.q = "girdle"
    assert(not ns.JournalView.Covering())
    ns.GD.state.jf.q = "thanes"
    assert(ns.JournalView.Covering())
    -- the Drop list's jump
    ns.JournalView.Open("Hall of Thanes")
    assert(ns.GD.state.jv.open == "Hall of Thanes" and ns.GD.state.jf.q == "")
    assert(#errs == 0, tostring(errs[1]))
    assert(not (TorporSimDB.errors and TorporSimDB.errors[1]), TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].msg)
    _G.geterrorhandler, _G.CreateFrame = nil, nil
end
-- owner 2026-12-08: chain steps open their own detail; no bogus (-1, -1) and no second "Starts at" line; Show on Map opens the world map;
-- "Needs first" names the quests and folds a long list into the chain; other classes' quests hidden by default; attunement chips + steps;
-- Forever raids only; PvP Call to Arms badge; recipes in their own area
function T.test_owner_round_chain_steps_map_classes_attune_pvp_recipes()
    local D = { meta = { build = "x", ver = 1 }, inst = {
        { n = "Blackfathom Deeps", lv = "24-32", b = { { n = "Lady Sarevess", l = { { id = 1, n = "Sword", p = 12.4 }, { id = 2, n = "Pattern: Gloves" }, { id = 3, n = "Plans: Mail" } } } },
          q = { { id = 1806, n = "The Test of Righteousness", cls = { "PALADIN" }, pre = { 1649, 1650, 1651, 1652, 1653, 1654 } },
                { id = 200, n = "Knowledge in the Deeps", s = { "Gerrig", "Dun Morogh", 52.5, 36.9 }, npc = "Gerrig, Ironforge", pre = { 199 }, pn = { "Gerrig's Request" },
                  ch = { { id = 199, n = "Gerrig's Request", o = "Talk to Gerrig", s = { "Celebras the Redeemed", "Maraudon", -1, -1 } }, { id = 200, n = "Knowledge in the Deeps" } } },
                { id = 300, n = "Long Chain", pre = { 1, 2, 3, 4, 5 }, ch = { { id = 1, n = "A" }, { id = 300, n = "Long Chain" } } } } } },
        ri = { ["Molten Core"] = { raid = 1, b = { "Lucifron" } } },
        pvp = { rep = { ["Arathi Basin"] = { A = { f = "The League of Arathor", i = { { id = 31, n = "Talisman of Arathor", st = 4, slot = "Trinket", lv = 30 }, { id = 32, n = "Highlander's Epaulets", st = 7, cls = { "SHAMAN", "HUNTER" }, arm = "Mail" } } },
            H = { f = "The Defilers", i = {} } } },
            rank = { { id = 41, n = "Sergeant's Cape", r = 3, gold = 44154, slot = "Back" }, { id = 42, n = "Grand Marshal's Longsword", r = 14, side = "A" },
                { id = 43, n = "Knight-Captain's Silk Tunic", r = 8, side = "A", cls = { "MAGE" }, arm = "Cloth" } },
            season = { { id = 51, n = "Premier Beasthide Gloves", q = 3, g = "Sets" } } } }
    local ns, errs = setup(D)
    local maps, opened = {}, {}
    ns.Way.MapByName = function(z) return z == "Dun Morogh" and 1426 or nil end
    local pinned
    ns.Way.Set = function(l) pinned = l[1]; return true end
    _G.WorldMapFrame = { IsShown = function() return false end, Show = function() opened.show = true end, SetMapID = function(_, m) opened.map = m end }
    ns.UI.Open("gdungeons")
    local s = ns.GD.state.jv
    s.open, s.tab = "Blackfathom Deeps", "quests"; ns.JournalView.Refresh(true)
    local t = shownText()
    assert(not t:find("Test of Righteousness", 1, true) and t:find("Show other classes (1)", 1, true), "paladin quest hidden for a shaman")
    -- chain step click: the step's own detail, highlighted, no (-1, -1), one Starts at line
    s.quest, s.chains[200] = 1, true; ns.JournalView.Refresh()
    local step
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and b.shown and sp.text and sp.text:find("1. Gerrig's Request", 1, true) then step = b end end
    assert(step, shownText())
    step.scripts.OnClick(step)
    t = shownText()
    assert(s.step == 199 and t:find("Talk to Gerrig", 1, true) and t:find("Celebras the Redeemed, Maraudon", 1, true) and not t:find("-1.0", 1, true), t)
    assert(rawget(step, "spec").sel, "the selected step is highlighted")
    -- back to the quest: start point once, Show on Map pins and opens the map at Dun Morogh; Needs first by name
    s.step = nil; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("Gerrig, Dun Morogh (52.5, 36.9)", 1, true) and not t:find("Gerrig, Ironforge", 1, true) and t:find("Gerrig's Request (not done)", 1, true), t)
    click("Show on Map")
    assert(pinned and pinned.map == 1426 and opened.show and opened.map == 1426, "pin + map open")
    -- a long prerequisite list folds into the chain
    s.quest = 2; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("5 earlier steps of the chain", 1, true) and not t:find("quest 3", 1, true), t)
    click("Show chain"); assert(s.chains[300])
    -- other classes on
    click("Show other classes (1)")
    assert(shownText():find("The Test of Righteousness", 1, true) and shownText():find("Paladin only", 1, true))
    -- recipes: their own area with profession headings, drop % on the gear
    ns.GD.state.jf.allClasses = nil
    s.tab, s.boss = "bosses", 1; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("Recipes (2)", 1, true) and t:find("Tailoring", 1, true) and t:find("Blacksmithing", 1, true) and t:find("12.4%", 1, true) and t:find("Not your profession", 1, true), t)
    -- raids: Forever's three, attunement chip and steps
    s.open, s.kind = nil, "raid"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("The Barrow Deeps", 1, true) and t:find("Hyjal Summit", 1, true) and not t:find("Molten Core", 1, true) and t:find("20 Players", 1, true), t)
    s.open = "Onyxia's Lair"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Attunement: Onyxia's Lair  0/16", 1, true) and t:find("show steps", 1, true), t)
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and b.shown and sp.text == "Attunement: Onyxia's Lair  0/16" then b.scripts.OnClick(b) end end
    t = shownText()
    assert(s.attune and t:find("1. Dragonkin Menace", 1, true) and t:find("Your next step", 1, true) and t:find("Helendis Riverhorn", 1, true), t)
    -- pvp: Alterac Valley and the Call to Arms badge from the game calendar
    local n = (_G.time or os.time)()
    TorporSimDB.calendar = { { title = "Call to Arms: Darkspear Islands", start = n - 60, ["end"] = n + 86400, desc = "Battlegrounds award 25% more honor" },
        { title = "Call to Arms: Arathi Basin", start = n + 7 * 86400, ["end"] = n + 9 * 86400 } }
    s.open, s.kind = nil, "pvp"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Alterac Valley", 1, true) and t:find("40v40", 1, true) and t:find("Call to Arms +25% honor", 1, true) and t:find("CtA from", 1, true) and t:find("15v15  LV 30-60", 1, true), t)
    -- PvP reputation rewards (Friendly met, Exalted not) and Honor & Ranks gear by rank
    _G.GetNumFactions = function() return 1 end
    _G.GetFactionInfo = function() return "The League of Arathor", "", 5, 3000, 9000, 4000 end
    s.open = "Arathi Basin"; ns.JournalView.Refresh(true)
    t = shownText()
    -- squares by class: the shaman's own class first, then Everyone; standing sub-headings inside
    assert(t:find("Reputation rewards - The League of Arathor", 1, true) and t:find("- Shaman (1)", 1, true) and t:find("- Everyone (1)", 1, true)
        and t:find("Friendly (1)", 1, true) and t:find("Exalted (1)", 1, true) and t:find("can buy now", 1, true) and t:find("not yet", 1, true)
        and t:find("Visit the The League of Arathor quartermaster once to fill in the costs.", 1, true), t)
    assert(t:find("Shaman (1)", 1, true) < t:find("Everyone (1)", 1, true), "your class first")
    _G.UnitPVPRank = function() return 7 end -- rank 3
    s.open = nil; ns.JournalView.Refresh(true)
    s.open = "honor"; ns.JournalView.Refresh(true)
    t = shownText()
    assert(t:find("Forever Season gear: no rank needed (1)", 1, true) and t:find("Rank 3: Sergeant (1)", 1, true) and t:find("Rank 14: Grand Marshal (1)", 1, true)
        and t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):find("4g 41s", 1, true) and t:find("+ Other classes (1)", 1, true) and not t:find("Item43", 1, true), t)
    s.pvpOpen.others, s.pvpOpen.cMAGE = true, true; ns.JournalView.Refresh()
    assert(shownText():find("Mage (1)", 1, true) and shownText():find("Item43", 1, true), "other classes open on a click")
    _G.UnitPVPRank, _G.GetNumFactions, _G.GetFactionInfo = nil, nil, nil
    assert(#errs == 0, tostring(errs[1]) .. tostring(TorporSimDB.errors and TorporSimDB.errors[1] and TorporSimDB.errors[1].stack))
    _G.WorldMapFrame, _G.geterrorhandler, _G.CreateFrame = nil, nil, nil
end
-- UI harness 2026-12-11: History drew a run's fight replays only when the run also had loot rolls
function T.test_history_draws_fight_replay_without_rolls()
    local ns, errs = setup()
    local drawn = 0
    ns.FightReplay = { Draw = function(_, _, y) drawn = drawn + 1; return y end }
    ns.History = { Runs = function() return { { r = { id = "36-1", title = "Hall of Thanes", when = 1, dur = 600, bosses = 1, total = 1, inst = 36 }, h = { loot = {}, rolls = {} } } } end,
        Aggregate = function() return { n = 1 } end, Delete = function() end }
    ns.UI.Open("gdungeons"); ns.GD.state.jv.kind = "history"; ns.JournalView.Refresh(true)
    assert(#errs == 0, tostring(errs[1]))
    assert(drawn >= 1, "fight replays drawn for a run without rolls")
end

-- F047: the run's detail shows the loot & disenchant ledger (boss, who, how) with the summary line, in place of the chat-parsed rolls
function T.test_history_detail_shows_loot_ledger()
    local ns, errs = setup()
    local h = { loot = {}, rolls = { { id = 77, who = "Old", kind = "need" } },
        ledger = { { id = 1, boss = "Lucifron", how = "roll", winner = "Aki", roll = 87, at = 1 }, { id = 2, boss = "trash", how = "de", winner = "Bo", roll = 12, at = 2 },
            { id = 3, boss = "trash", how = "roll", allPassed = true, at = 3 } } }
    ns.History = { Runs = function() return { { r = { id = "36-1", title = "Hall of Thanes", when = 1, dur = 600, bosses = 1, total = 1, inst = 36 }, h = h } } end,
        Aggregate = function() return { n = 1 } end, Delete = function() end, Ledger = function(x) return x.ledger end,
        LedgerSummary = function() return { n = 3, text = "3 drops" } end }
    ns.UI.Open("gdungeons"); ns.GD.state.jv.kind = "history"; ns.JournalView.Refresh(true)
    assert(#errs == 0, tostring(errs[1]))
    local t = shownText()
    assert(t:find("Loot ledger", 1, true) and t:find("3 drops", 1, true), t)
    assert(t:find("Lucifron", 1, true) and t:find("Aki", 1, true) and t:find("87", 1, true), "boss, winner and roll")
    assert(t:find("Disenchant", 1, true) and t:find("All passed", 1, true), "how: disenchant and all passed")
    assert(not t:find("Loot rolls", 1, true), "the ledger replaces the chat-parsed rolls")
end

-- review r1: a profession requirement shows on a quest that needs no reputation (ipairs stopped at the nil rep)
function T.test_quest_detail_shows_skill_without_rep()
    local D = { meta = { build = "x", ver = 1 }, inst = { { n = "Hall of Thanes", lv = "13-20", b = {}, q = { { id = 100, n = "First", npc = "Ghost" } } } },
        qg = { q = { [100] = { n = "First", sk = { 164, 150 } } } } }
    local ns = setup(D)
    assert(loadfile(Mock.addon_dir .. "/QuestGraph.lua"))("TorporSim", ns)
    ns.UI.Open("gdungeons")
    local s = ns.GD.state.jv
    s.open, s.tab, s.quest = "Hall of Thanes", "quests", 1; ns.JournalView.Refresh(true)
    assert(shownText():find("Needs Blacksmithing 150", 1, true), shownText())
    _G.CreateFrame = nil
end

-- F250: a quest row names the missing BiS pick it leads to
function T.test_quest_row_shows_bis_upgrade()
    local ns, errs = setup()
    ns.UI.Open("gdungeons")
    ns.BiS = ns.BiS or {}; ns.BiS.Missing = function() return { [9] = 1 } end
    ns.Journal.QuestUpgrade = function(q) if q.id == 101 then return { id = 9, pct = 6, text = "+6% Head" } end end
    ns.GD.state.jv.open, ns.GD.state.jv.tab = "Hall of Thanes", "quests"; ns.JournalView.Refresh(true)
    local s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("+6% Head", 1, true), s)
    _G.CreateFrame = nil
end

-- review r1: no risk + an upgrade -> the tooltip still carries the BiS line (a nil hole in the lines table dropped it)
function T.test_quest_tip_lines_have_no_holes()
    local ns = setup()
    local JV = ns.JournalView
    local l = JV.QuestTipLines({ n = "Gem" }, {}, { id = 9, text = "+6% Head" }, "Helm")
    assert(#l == 2 and l[1] == "Gem" and l[2]:find("Leads to a missing BiS pick: Helm (+6% Head)", 1, true), #l)
    local r = JV.QuestTipLines({ n = "Gem" }, { risk = "Risky" }, { id = 9, text = "+6% Head" }, "Helm")
    assert(#r == 3 and r[3]:find("Leads to", 1, true))
    assert(#JV.QuestTipLines({ n = "Gem" }, { risk = "Risky" }, nil) == 2)
    _G.CreateFrame = nil
end

-- F229: the journal's Item sets sub-nav: list with owned / total, detail with sources and the jump to the dungeon, wishlist star, search by name
function T.test_item_sets_sub_nav_lists_detail_jump_and_star()
    local ns, errs = setup()
    rawset(ns, "ItemData", { "100;head;40;plate;;sta=5;Hall of Thanes - Magmatus;", "101;chest;40;plate;;sta=7;Hall of Thanes - Magmatus (+2 more);",
        "300;head;60;mail;;sta=9;" .. ns.JournalSets.EXCLUDED_RAIDS[1] .. " - Lucifron;" })
    rawset(ns, "ItemSets", { [1] = "Dungeon Plate;100,101", [3] = "Fire Mail;300" })
    ns.OwnedItems = function() return { [100] = true } end
    ns.UI.Open("gdungeons")
    local s = ns.GD.state.jv
    s.kind = "sets"; ns.JournalView.Refresh(true)
    local t = shownText()
    assert(t:find("Item sets", 1, true) and t:find("Dungeon Plate", 1, true) and not t:find("Fire Mail", 1, true), t)
    assert(t:find("1/2", 1, true) and t:find("Hall of Thanes - Magmatus (+2 more)", 1, true) and t:find("No set bonus data ships", 1, true), t)
    -- the wishlist star: a click on a piece
    local piece
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and b.shown and sp.text == "item 101" or (sp and sp.text == "Item101") then piece = b end end
    assert(piece, t)
    piece.scripts.OnClick(piece)
    assert(ns.Journal.IsFav(101), "click stars the piece")
    assert(shownText():find("* Item101", 1, true), shownText())
    -- the jump to the dungeon
    local jb
    for _, b in ipairs(buttons) do local sp = rawget(b, "spec"); if sp and sp.btnClick and sp.text == "* Item101" then jb = sp end end
    assert(jb, "jump button")
    jb.btnClick()
    assert(s.kind == "dungeon" and s.open, tostring(s.kind) .. " " .. tostring(s.open))
    -- search by name
    s.kind = "sets"; s.open = nil; ns.GD.state.jf.q = "zzz"; ns.JournalView.Refresh(true)
    assert(shownText():find("No set matches", 1, true), shownText())
    assert(#errs == 0, errs[1])
end

-- F227: the Party toggle on the Quests tab turns the list into the grid (no new window); solo shows your own column and a note
function T.test_party_toggle_shows_the_quest_grid()
    local ns, errs = setup()
    _G.UnitGUID = function(u) return u == "player" and "Player-1-ME" or nil end
    ns.UI.Open("gdungeons")
    ns.GD.state.jv.open = "Hall of Thanes"; ns.GD.state.jv.tab = "quests"; ns.JournalView.Refresh(true)
    assert(shownText():find("Party", 1, true), "the toggle is there")
    click("Party")
    local s = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(s:find("Party: on", 1, true) and s:find("not in a party", 1, true) and s:find("Sharing is off", 1, true) and s:find("First", 1, true) and s:find("done", 1, true) and s:find("pick up", 1, true), s)
    click("Party: on")
    assert(not shownText():find("not in a party", 1, true), "off again: the list")
    _G.CreateFrame = nil
end

-- F224: the boss row shows your kill count; the boss pane has a folded "Your kills" line that opens the last kills
function T.test_boss_pane_kill_log()
    local ns, errs = setup()
    ns.UI.Open("gdungeons")
    _G.TorporSimCharDB.bossLog = { [2001] = { name = "Magmatus", n = 3, fastest = 72, recent = {
        { at = 1796500000, secs = 80, group = "Torpor, Bo, Non-guild Mage", drops = "Girdle > you 88" } } } }
    local s = ns.GD.state.jv
    s.open, s.tab, s.boss = "Hall of Thanes", "bosses", 1; ns.JournalView.Refresh(true)
    local t = shownText()
    assert(#errs == 0, tostring(errs[1]))
    assert(t:find("3x", 1, true), "count on the boss row: " .. t)
    assert(t:find("Your kills: 3   fastest 1:12", 1, true) and not t:find("Non-guild Mage", 1, true), "folded by default: " .. t)
    s.kills = true; ns.JournalView.Refresh()
    t = shownText()
    assert(t:find("1:20", 1, true) and t:find("Torpor, Bo, Non-guild Mage", 1, true) and t:find("Girdle > you 88", 1, true), t)
    _G.TorporSimCharDB.bossLog = nil; ns.JournalView.Refresh()
    assert(not shownText():find("Your kills", 1, true), "no kills: no line")
    _G.CreateFrame = nil
end

return T
