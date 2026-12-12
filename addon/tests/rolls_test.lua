-- John's loot roll advice (Rolls.lua): sim upgrade Need, sim sidegrade Greed, EP fallback, off-spec Need, BiS, unusable, BoP,
-- green non-upgrade; auto rules never Need and never touch BoP; a random-suffix item waits for its data; the History record + summary.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local DATA = {
    "100;hands;10;leather;;agi=5,int=2;Quest: Old Gloves",
    "110;chest;10;leather;;agi=500,int=20;Quest: Big Chest",
    "101;hands;10;leather;;agi=9;Drop: A",   -- +4 agi: 0.8% of 505, a sidegrade
    "102;hands;10;leather;;agi=20;Drop: B",  -- +15 agi: 3.0%, an upgrade
    "103;hands;10;leather;;int=30;Drop: C",  -- nothing for Enhancement, a big upgrade for a Restoration set
    "104;hands;10;plate;;str=30;Drop: D",    -- plate: a shaman never wears it
    "105;hands;10;leather;;agi=6;Drop: E",   -- +1 agi: 0.2%
}
local SIM = '( Pawn: v1: "x": Class=shaman, Agility=1 )'

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.CreateFrame, _G.GameTooltip, _G.C_Timer, _G.GetItemStats, _G.hooksecurefunc = nil, nil, nil, nil, nil
    _G.UnitLevel = function() return 20 end
    _G.GetInventoryItemLink = function(_, slot)
        local id = ({ [10] = 100, [5] = 110 })[slot]
        return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h")
    end
    _G.TorporSimDB = { plan = o.plan ~= false and { pawn = SIM, meta = { spec = "Enhancement" }, set = o.set or {}, top = {}, drops = {} } or nil, settings = o.settings }
    _G.TorporSimCharDB = { gearSets = o.sets }
    for k, v in pairs(o.globals or {}) do _G[k] = v end
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export", "Settings", "Wanted", "Tools" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = DATA
    for _, f in ipairs({ "Level", "BiS", "History", "Planner", "GearSets", "Rolls" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.PriceRule = { VendorPrice = function() return o.vendor or 300 end, Suggest = function() return o.ah end, AHNet = function(p) return math.floor(p * 0.95) end }
    ns.Disenchant = { ItemValue = function() return o.de end }
    ns.Tracker = { Run = function() return { t0 = 10, start = 10 } end }
    ns.GD = { Data = function() return nil end }
    _G.TorporSimWants = o.wants and { at = 1, items = o.wants } or nil
    _G.TorporSim = ns
    return ns
end
local function link(id) return "|cff1eff00|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[i" .. id .. "]|h|r" end
local function advise(ns, id, info, thr)
    local f = ns.Rolls.FactsOf(link(id), info or { quality = 2, canNeed = true, canGreed = true })
    return ns.Rolls.Decide(f, thr), f
end

function T.test_sim_upgrade_is_need_with_the_sim_number()
    local ns = setup()
    _G.UnitStat = nil -- 4.20 F238: no base stats, the % is of the worn gear (the numbers below)
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4, [101] = 0.4 }, { 100, 110 }
    local a = advise(ns, 102)
    assert(a.verdict == "need", a.verdict .. " " .. a.reason)
    assert(a.reason:find("+3.4% DPS (sim)", 1, true), a.reason)
    assert(ns.Rolls.Tip(a):find("^John says need: %+3%.4%% DPS %(sim%)"), ns.Rolls.Tip(a))
    -- a random suffix (the sim had the base item) or other worn gear now: back to the gear value
    _G.GetItemStats = function() return { ITEM_MOD_AGILITY_SHORT = 20 } end
    a = ns.Rolls.Decide(ns.Rolls.FactsOf("|Hitem:102:0:0:0:0:0:-12:0:60|h[x]|h", { quality = 2, canNeed = true }))
    _G.GetItemStats = nil
    assert(a.reason:find("gear value", 1, true), a.reason)
    _G.TorporSimDB.plan.upWorn = { 110 }
    a = advise(ns, 102)
    assert(a.reason:find("+3.0% gear value", 1, true), a.reason)
end

function T.test_sim_number_only_for_the_plans_class_and_spec()
    local ns = setup()
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4 }, { 100, 110 }
    ns.CollectTalents = function() return "05-0503-55" end -- Restoration by talents
    local a = advise(ns, 102)
    assert(not a.reason:find("(sim)", 1, true), a.reason)
    ns.CollectTalents = function() return "0-55-0" end -- Enhancement: the plan's spec again
    assert(advise(ns, 102).reason:find("(sim)", 1, true))
    _G.TorporSimDB.plan.pawn = SIM:gsub("shaman", "mage") -- an alt of another class (the plan is account-wide)
    assert(not ns.Rolls.FactsOf(link(102), { quality = 2, canNeed = true, canGreed = true }).sim)
end

function T.test_sim_sidegrade_is_greed_by_value()
    local ns = setup({ ah = 2000 })
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [101] = 0.4 }, { 100, 110 }
    local a = advise(ns, 101)
    assert(a.verdict == "greed", a.verdict)
    assert(a.reason:find("+0.4% DPS (sim), sidegrade", 1, true) and a.reason:find("AH", 1, true), a.reason)
    assert(a.value == 1900, a.value) -- AH after the 5% cut beats the 3s vendor price
    assert(advise(ns, 101, nil, 0.3).verdict == "need", "the threshold is a setting: 0.3% makes it a Need")
end

function T.test_ep_fallback_without_a_plan()
    local ns = setup({ plan = false })
    _G.UnitStat = nil -- 4.20 F238: no base stats, the % is of the worn gear (the numbers below)
    local a = advise(ns, 102)
    assert(a.verdict == "need" and a.reason:find("+3.0% gear value", 1, true), a.reason)
end

function T.test_offspec_need_for_a_restoration_set()
    local ns = setup({ sets = { { name = "Resto set 1", spec = "Restoration", items = { [10] = 100, [5] = 110 } } } })
    local a = advise(ns, 103)
    assert(a.verdict == "offspec", a.verdict .. " " .. a.reason)
    assert(a.reason:find("Restoration", 1, true), a.reason)
    assert(ns.Rolls.WORD[a.verdict] == "Need (off-spec)")
end

function T.test_bis_is_need_even_without_gain()
    local ns = setup({ set = { ["10"] = 105 } })
    local a = advise(ns, 105)
    assert(a.verdict == "need" and a.reason:find("BiS Sim BiS", 1, true), a.reason)
end

function T.test_unusable_boe_greeds_unusable_bop_passes()
    local ns = setup({ de = 5000 })
    local a = advise(ns, 104, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.verdict == "de" and a.reason:find("^not usable"), a.verdict .. " " .. a.reason)
    a = advise(ns, 104, { quality = 3, bop = true, canNeed = false, canGreed = true })
    assert(a.verdict == "pass" and a.reason == "not usable", a.verdict .. " " .. a.reason)
end

function T.test_groupmate_wants_it()
    local ns = setup({ wants = { [101] = { { n = "Bo Smith", g = 5.1 }, { n = "Not Here", g = 9 } } }, globals = { IsInRaid = function() return false end,
        UnitName = function(u) return u == "party1" and "Bo Smith" or (u == "player" and "Me" or nil) end } })
    _G.UnitStat = nil -- 4.20 F238: no base stats, the % is of the worn gear (the numbers below)
    local a, f = advise(ns, 101)
    assert(a.reason:find("Bo Smith gains +5.1%, you +0.8%", 1, true), a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil, "never auto when a groupmate wants it")
end

function T.test_auto_rules_never_need_never_bop()
    local ns = setup()
    local R = ns.Rolls
    local on = { greed = true, pass = true }
    -- green, no upgrade (worse than worn): auto greed
    local a, f = advise(ns, 103)
    assert(a.verdict == "greed" and R.AutoKind(f, a, on) == 2, a.verdict)
    assert(R.AutoKind(f, a, { greed = false, pass = false }) == nil, "off by default")
    -- a small upgrade is never auto-greeded
    a, f = advise(ns, 105)
    assert(R.AutoKind(f, a, on) == nil, "sidegrade left to you")
    -- BoP: never touched, whatever the verdict
    for _, id in ipairs({ 101, 102, 103, 104, 105 }) do
        for _, bop in ipairs({ true, false }) do
            for _, q in ipairs({ 2, 3, 4 }) do
                local aa, ff = advise(ns, id, { quality = q, bop = bop, canNeed = id ~= 104, canGreed = true, canDE = true })
                local k = R.AutoKind(ff, aa, on)
                assert(k ~= 1, "never auto need")
                if bop then assert(k == nil, "BoP " .. id) end
            end
        end
    end
    -- unusable blue BoE worth greeding: John says greed, auto pass leaves it alone; worth nothing: auto pass
    a, f = advise(ns, 104, { quality = 3, canNeed = false, canGreed = true })
    assert(a.verdict == "greed" and R.AutoKind(f, a, on) == nil, a.verdict)
    a, f = advise(ns, 104, { quality = 3, canNeed = false, canGreed = false })
    assert(a.verdict == "pass" and R.AutoKind(f, a, on) == 0, a.verdict)
end

function T.test_bis_for_another_spec_is_offspec_need()
    local ns = setup()
    _G.TorporSimDB.plans = { ["shaman:Restoration"] = { meta = { spec = "Restoration" }, set = { ["10"] = 105 } } }
    ns.BiS.Invalidate()
    local a, f = advise(ns, 105)
    assert(a.verdict == "offspec" and a.reason:find("Restoration", 1, true), a.verdict .. " " .. a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil)
    -- a plan without a spec (BiS lists "?") is your own: a main-spec Need
    ns = setup({ set = { ["10"] = 105 } })
    _G.TorporSimDB.plan.meta.spec = nil
    ns.BiS.Invalidate()
    a = advise(ns, 105)
    assert(a.verdict == "need", a.verdict .. " " .. a.reason)
end

function T.test_uncached_item_waits()
    local ns = setup({ globals = { C_Item = false } })
    _G.C_Item, _G.GetItemInfo = nil, function() return nil end
    local a = advise(ns, 998)
    assert(a.verdict == "wait", a.verdict)
    _G.GetItemInfo = nil
end

function T.test_gear_john_does_not_know_is_said_and_never_auto()
    local old = _G.C_Item
    local ns = setup({ globals = { C_Item = { GetItemInfo = function() return "Odd Gloves", nil, 2, 20, 10, "Armor", "Leather", 1, "INVTYPE_HAND" end } } })
    local a, f = advise(ns, 999)
    _G.C_Item = old
    assert(f.unlisted and a.reason:find("not in John's item list", 1, true), a.reason)
    assert(ns.Rolls.AutoKind(f, a, { greed = true, pass = true }) == nil, "no auto on an item John cannot judge")
end

function T.test_need_threshold_snaps_to_steps()
    local ns = setup()
    local S = ns.Settings
    assert(S.Get("rollNeedPct") == 1 and S.Get("rollAdvice") == true and S.Get("rollAutoGreed") == false and S.Get("rollAutoPass") == false)
    assert(S.Set("rollNeedPct", 2.4) == 2 and S.Set("rollNeedPct", 99) == 5 and S.Set("rollNeedPct", "x") == 1)
end

local function stub()
    local o = { shown = false }
    return setmetatable(o, { __index = function(t, k)
        if k == "Show" then return function() t.shown = true end end
        if k == "Hide" then return function() t.shown = false end end
        if k == "SetText" then return function(_, v) t.text = v end end
        if k == "CreateTexture" or k == "CreateFontString" then return function() return stub() end end
        return function() end
    end })
end
function T.test_badge_shown_beside_the_roll_frame_and_hidden_when_off()
    local ns = setup({ globals = { GetLootRollItemLink = function() return link(102) end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    local made
    _G.CreateFrame = function() made = stub(); return made end
    local frame = { rollID = 4 }
    assert(ns.Rolls.Paint(frame) == true and made.shown, "badge shown")
    assert(made.say.text == "John says: Need", tostring(made.say.text))
    assert(made.why.text:find("gear value", 1, true), made.why.text)
    ns.Settings.Set("rollAdvice", false)
    assert(ns.Rolls.Paint(frame) == false and not made.shown, "hidden when the setting is off")
end

-- 4.20 F246: the rank of the dropped item on your BiS list, as a small star + number on John's badge (our frame, never the game's)
function T.test_badge_shows_bis_rank()
    local ns = setup({ globals = { GetLootRollItemLink = function() return link(102) end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    local l = ns.BiS.Get(ns.BiS.NewList("Mine")); ns.BiS.Use(l.id)
    ns.BiS.AddPick(l, 10, 101); ns.BiS.AddPick(l, 10, 102)
    local made
    _G.CreateFrame = function() made = stub(); return made end
    assert(ns.Rolls.Paint({ rollID = 5 }) == true)
    assert(made.rank and made.rank.text == "2" and made.star.shown, tostring(made.rank and made.rank.text))
    ns.BiS.RemovePick(l, 10, 2)
    ns.Rolls.open = {}
    assert(ns.Rolls.Paint({ rollID = 6 }) == true and not made.star.shown and made.rank.text == "")
end

function T.test_rolls_hook_the_client_rollonloot_with_hooksecurefunc()
    local hooked = {}
    Mock.reset()
    local ns = setup({ globals = {
        hooksecurefunc = function(name, fn) local orig = _G[name]; hooked[name] = true; _G[name] = function(...) orig(...); fn(...) end end,
        RollOnLoot = function() end,
        GetLootRollItemLink = function() return link(103) end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    assert(hooked.RollOnLoot, "post-hook, not a replaced function body")
    _G.RollOnLoot(5, 1)
    _G.RollOnLoot(5, 0) -- a declined BoP confirm, then Pass: the last pick counts
    local h = ns.History.Entries()[10]
    assert(#h.mine == 1 and h.mine[1].pick == "pass", h.mine[1] and h.mine[1].pick)
end

function T.test_start_loot_roll_auto_greeds_records_and_summarises()
    local calls = {}
    local ns = setup({ settings = { rollAutoGreed = true }, globals = {
        GetLootRollItemLink = function(id) return ({ [7] = link(103), [8] = link(102) })[id] end,
        GetLootRollItemInfo = function(id) return "tex", "x", 1, 2, id == 8, true, true, false end,
        ConfirmLootRoll = function() error("blocked: an addon answered the BoP confirm") end,
    } })
    local R = ns.Rolls
    _G.RollOnLoot = function(id, k) calls[#calls + 1] = { id, k }; R.OnRoll(id, k) end -- the client's hooksecurefunc post-hook
    R.OnEvent("START_LOOT_ROLL", 7)
    R.OnEvent("START_LOOT_ROLL", 8)
    assert(#calls == 1 and calls[1][1] == 7 and calls[1][2] == 2, "only the green non-upgrade greeded")
    _G.RollOnLoot(8, 1) -- you click Need on the BoP upgrade
    local h = ns.History.Entries()[10]
    assert(h and #h.mine == 2, "both choices recorded")
    assert(h.mine[1].pick == "greed" and h.mine[1].john == "greed" and h.mine[1].auto, "auto greed")
    assert(h.mine[2].pick == "need" and h.mine[2].john == "need" and not h.mine[2].auto)
    ns.History.OnEvent("CHAT_MSG_LOOT", "You won: " .. link(103))
    local s = R.Summary(h)
    assert(s.won == 1 and s.passed == 0 and s.greedValue == 300, s.text)
    assert(s.text == "You won 1, passed 0, greed value ~300c", s.text)
    assert(R.RunLoot(10).won == 1)
    local ex = R.Export()
    assert(#ex == 1 and #ex[1].rolls == 2 and ex[1].rolls[1].a == 1)
end

function T.test_suffix_item_waits_for_its_data()
    local stats = {}
    local ns = setup({ globals = { GetItemStats = function() return stats end,
        GetLootRollItemLink = function() return "|cff1eff00|Hitem:102:0:0:0:0:0:-12:0:60|h[i]|h|r" end,
        GetLootRollItemInfo = function() return "tex", "x", 1, 2, false, true, true, false end } })
    local R = ns.Rolls
    R.OnEvent("START_LOOT_ROLL", 3)
    assert(R.open[3].a.verdict == "wait", R.open[3].a.verdict)
    stats = { ITEM_MOD_AGILITY_SHORT = 25 }
    ns.Level.OnItemLoaded(102)
    R.OnEvent("GET_ITEM_INFO_RECEIVED", 102)
    assert(R.open[3].a.verdict == "need", R.open[3].a.verdict .. " " .. R.open[3].a.reason)
end

function T.test_plan_import_keeps_the_sims_vs_worn_gains_bounded()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Import.lua"))("TorporSim", ns)
    local json = '{"v":1,"meta":{"char":"x","spec":"Enhancement","metric":"hps"},"set":{},"top":{},"drops":[],"runs":[],"pawn":"",'
        .. '"up":{"102":3.4,"7":"bad","8":5000,"x":1},"upWorn":[100,110,"y"]}'
    local p = assert(ns.DecodePlan(ns.PackString("TSIM-PLAN1", json)))
    assert(p.up[102] == 3.4 and p.up[7] == nil and p.up[8] == nil, "numbers only, -100..1000")
    assert(#p.upWorn == 2 and p.meta.metric == "hps")
    p = assert(ns.DecodePlan(ns.PackString("TSIM-PLAN1", '{"v":1,"meta":{"char":"x"},"set":{},"top":{},"drops":[],"runs":[],"pawn":""}')))
    assert(p.up == nil and p.meta.metric == nil, "older strings: no sim numbers")
end

function T.test_wants_block_only_with_consent_off_after_and_items_you_lack()
    local ns = setup()
    _G.UnitStat = nil -- 4.20 F238: no base stats, the % is of the worn gear (the numbers below)
    assert(loadfile(Mock.addon_dir .. "/Consent.lua"))("TorporSim", ns)
    local R = ns.Rolls
    assert(R.WantsBlock() == nil, "never asked: no block at all")
    ns.Consent.Set("wants", true)
    ns.Planner.Plan()[10] = 102
    _G.TorporSimCharDB.gearSets = { { name = "S", spec = ns.Level.SpecName(), items = { [10] = 105, [5] = 110 } } }
    ns.OwnedItems = function() return { [110] = true } end
    local b = R.WantsBlock()
    local got = {}
    for _, x in ipairs(b.items) do got[x[1]] = x[2] or false end
    assert(got[102] == 3 and got[105] ~= nil and got[110] == nil, "planned + set items you lack, with your gain")
    assert(next(b, nil) and b.bags == nil and b.money == nil)
    ns.Consent.Set("wants", false)
    local off = R.WantsBlock()
    assert(off.off and not off.items, "withdrawn: {off = T}")
    assert(R.WantsBlock().off == off.off, "the same T until consent is given again")
end

function T.test_run_card_shows_the_loot_line_through_awards()
    local ns = setup()
    assert(loadfile(Mock.addon_dir .. "/Awards.lua"))("TorporSim", ns)
    assert(loadfile(Mock.addon_dir .. "/Rolls.lua"))("TorporSim", ns) -- Rolls loads after Awards (toc): registers its card line
    ns.Market = { CoinShort = function(c) return math.floor(c / 10000) .. "g" end }
    local x = ns.Awards.CardExtra({ loot = { won = 3, passed = 5, greedValue = 40000, text = "You won 3, passed 5" } })
    assert(#x == 1 and x[1][1] == "Loot: won 3, passed 5, greed ~4g", x[1] and x[1][1])
    assert(#ns.Awards.CardExtra({ loot = { won = 0, passed = 2, greedValue = 0 } }) == 1 and #ns.Awards.CardExtra({}) == 0)
    assert(ns.Awards.CardExtra({ loot = { won = 0, passed = 2 } })[1][1] == "Loot: won 0, passed 2", "no greed part without greed value")
end

-- F123: the site's per-item sim % (plan.up) is readable by id (tooltip line, John's sim.item_pct), under the same class/spec/worn guards
function T.test_sim_pct_by_id_for_tooltip_and_john()
    local ns = setup()
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4, [101] = -1.2 }, { 100, 110 }
    _G.TorporSimDB.plan.meta.metric = "dps"
    local v, m = ns.Rolls.SimPct(102)
    assert(v == 3.4 and m == "dps", tostring(v) .. tostring(m))
    assert(ns.Rolls.SimPct(101) == -1.2, "a downgrade is a number too")
    assert(ns.Rolls.SimPct(103) == nil, "not simulated")
    _G.TorporSimDB.plan.up[101] = -1.24
    assert(ns.Rolls.SimPct(101) == -1.2, "rounded to 0.1 here, negatives too: " .. tostring(ns.Rolls.SimPct(101)))
    _G.TorporSimDB.plan.up[101] = -1.26
    assert(ns.Rolls.SimPct(101) == -1.3)
    _G.TorporSimDB.plan.up[101] = -1.2
    assert(ns.Rolls.SimPct(nil) == nil and ns.Rolls.SimPct("x") == nil)
    local tip = ns.ValueTip(102)
    assert(#tip == 1 and tip[1][1]:find("Sim %+3%.4%% DPS vs worn"), tip[1] and tip[1][1])
    assert(ns.ValueTip(101)[1][1]:find("Sim %-1%.2%% DPS vs worn"), ns.ValueTip(101)[1][1])
    _G.TorporSimDB.plan.upWorn = { 110 } -- other gear worn than the sim measured: no number
    assert(ns.Rolls.SimPct(102) == nil)
    assert(#ns.ValueTip(102) == 1 and not ns.ValueTip(102)[1][1]:find("Sim "), "falls back to the gear value line or nothing")
end

-- review I1/I2/N3: a random-suffix link gets no sim %, the tooltip mode and MIN_PCT gates apply, no "-0.0%"
function T.test_sim_tip_suffix_mode_and_rounding()
    local ns = setup()
    _G.TorporSimDB.plan.up, _G.TorporSimDB.plan.upWorn = { [102] = 3.4, [101] = -1.2, [105] = 0.3, [103] = -0.04 }, { 100, 110 }
    local sfx = "|Hitem:102:0:0:0:0:0:-12:0:60|h[x]|h"
    assert(ns.Rolls.SimPct(102, sfx) == nil, "of the Eagle: the sim had the base item")
    assert(ns.Rolls.SimPct(102, "|Hitem:102:0:0:0:0:0:0:0:60|h[x]|h") == 3.4)
    ns.Tooltip = { curLink = sfx }
    assert(not (ns.ValueTip(102)[1] or { "" })[1]:find("Sim "), "tooltip passes the link through")
    ns.Tooltip = { rendering = true, curLink = nil } -- a real item tooltip whose link is unknown: no sim line (fails closed)
    assert(not (ns.ValueTip(102)[1] or { "" })[1]:find("Sim "), "no link in a tooltip: gear value line")
    ns.Tooltip = nil
    assert(ns.ValueTip(102)[1][1]:find("Sim "))
    _G.TorporSimDB.ui = { tip = "off" }
    assert(#ns.ValueTip(102) == 0, "tooltip off hides the sim line too")
    _G.TorporSimDB.ui = { tip = "upgrades" }
    assert(ns.ValueTip(102)[1][1]:find("Sim "), "an upgrade stays")
    assert(not (ns.ValueTip(101)[1] or { "" })[1]:find("Sim "), "upgrades only: no downgrade")
    _G.TorporSimDB.ui = nil
    assert(not (ns.ValueTip(105)[1] or { "" })[1]:find("Sim "), "under MIN_PCT")
    assert(not (ns.ValueTip(103)[1] or { "" })[1]:find("Sim "), "no -0.0%")
end

-- 4.20 F162: levelling-milestone tint (a Need upgrade that is a big jump or a fresh decade piece while you are still levelling)
function T.test_milestone_big_jump_while_levelling()
    local ns = setup()
    local a, f = advise(ns, 102, { quality = 2, canNeed = true, canGreed = true }) -- +3.0%: an upgrade, not a milestone
    f.pct = 3 -- a plain upgrade (the EP number varies with the test data)
    assert(a.verdict == "need" and not ns.Rolls.Milestone(f, a, 20))
    f.pct = 12
    local m = ns.Rolls.Milestone(f, a, 20)
    assert(m and m.kind == "jump" and m.text:find("12", 1, true), m and m.text)
    assert(not ns.Rolls.Milestone(f, a, 60), "max level: no levelling tint")
    assert(not ns.Rolls.Milestone(f, { verdict = "greed" }, 20), "only a Need verdict")
    assert(ns.Rolls.MilestoneColor and ns.Rolls.MilestoneColor[1])
end

function T.test_milestone_fresh_decade_piece_and_setting()
    local ns = setup()
    local a, f = advise(ns, 102)
    f.pct, f.req = 3, 20
    local m = ns.Rolls.Milestone(f, a, 21)
    assert(m and m.kind == "tier", "a level 20 piece at level 21")
    f.req = 10
    assert(not ns.Rolls.Milestone(f, a, 21), "an old tier piece is no milestone")
    f.req = 20
    ns.Settings.Set("rollMilestone", false)
    assert(not ns.Rolls.Milestone(f, a, 21), "setting off")
    assert(ns.Rolls.Tip(a, nil) and not ns.Rolls.Tip(a, m):find("%%%%"))
end

function T.test_milestone_tip_and_tool()
    local ns = setup()
    local a, f = advise(ns, 102)
    f.pct = 12
    local m = ns.Rolls.Milestone(f, a, 20)
    assert(ns.Rolls.Tip(a, m):find("levelling milestone", 1, true), ns.Rolls.Tip(a, m))
    assert(not ns.Rolls.Tip(a):find("milestone", 1, true))
    assert(ns.Tools and ns.Tools.reg["rolls.milestone"], "read tool registered")
    local ok = ns.Tools.Call("rolls.set_milestone", { on = false })
    assert(ok, "action tool")
    assert(ns.Settings.Get("rollMilestone") == false)
end

-- 4.20 F163: role priority tags + disenchant vs vendor compare
function T.test_role_of_player_maps_trees_to_tank_healer_dps()
    local ns = setup()
    local R = ns.Rolls
    assert(R.RoleOf("caster") == "dps" and R.RoleOf("melee") == "dps" and R.RoleOf("hunter") == "dps")
    assert(R.RoleOf("tank") == "tank" and R.RoleOf("healer") == "healer" and R.RoleOf(nil) == "dps")
end

function T.test_role_tags_from_item_stats()
    local ns = setup()
    local R = ns.Rolls
    local function has(t, x) for _, v in ipairs(t) do if v == x then return true end end return false end
    local t = R.RoleTags({ sta = 20, defense = 5 })
    assert(#t == 1 and t[1] == "tank", "defense is a tank stat")
    t = R.RoleTags({ healing = 40, int = 10 })
    assert(#t == 1 and t[1] == "healer")
    t = R.RoleTags({ agi = 20, crit = 10 })
    assert(#t == 1 and t[1] == "dps")
    t = R.RoleTags({ sp = 20, healing = 40 })
    assert(has(t, "healer") and has(t, "dps") and #t == 2, "spell power serves both")
    assert(#R.RoleTags({}) == 0 and #R.RoleTags(nil) == 0, "no stats known, no tag")
    for _, k in ipairs({ "dodge", "parry", "block", "blockValue" }) do
        t = R.RoleTags({ [k] = 12 })
        assert(#t == 1 and t[1] == "tank", k .. " is a tank stat")
    end
end

function T.test_plate_dps_piece_with_armor_is_not_tank()
    local ns = setup()
    local t = ns.Rolls.RoleTags({ armor = 900, str = 20, crit = 10 })
    assert(#t == 1 and t[1] == "dps", "armor alone must not tag tank")
    t = ns.Rolls.RoleTags({ armor = 900, sta = 20 })
    assert(#t == 0, "armor + stamina has no role stat")
end

function T.test_stamina_only_item_has_no_tag()
    local ns = setup()
    assert(#ns.Rolls.RoleTags({ sta = 30 }) == 0, "stamina is no role stat")
end

function T.test_my_role_uses_real_talents_and_spec_pick()
    local ns = setup() -- Level.Role NOT stubbed; shaman: Elemental caster, Enhancement melee, Restoration healer
    ns.CollectTalents = function() return "05-0503-55" end
    ns.Level.DB()[103].stats = { healing = 30 }
    local _, f = advise(ns, 103)
    assert(f.myRole == "healer" and f.prio == "mine", tostring(f.myRole))
    _G.TorporSimCharDB.lvSpec = 2 -- the Gear Planner pick overrides talents: Enhancement
    ns.Level.Invalidate()
    _, f = advise(ns, 103)
    assert(f.myRole == "dps" and f.prio == "other", tostring(f.myRole) .. " " .. tostring(f.prio))
end

function T.test_decide_carries_tags_and_priority_for_your_role()
    local ns = setup()
    ns.Level.Role = function() return "healer" end
    ns.Level.DB()[103].stats = { healing = 30 }
    local a, f = advise(ns, 103)
    assert(f.myRole == "healer" and f.roleTags[1] == "healer" and f.prio == "mine", tostring(f.prio))
    assert(a.tags[1] == "healer" and a.prio == "mine")
    ns.Level.DB()[103].stats = { agi = 30 }
    a, f = advise(ns, 103)
    assert(f.prio == "other" and a.prio == "other", "a dps item for a healer is another role's")
end

function T.test_prio_nil_without_item_stats()
    local ns = setup()
    local a, f = advise(ns, 999)
    assert(f == nil or f.prio == nil)
end

function T.test_de_vs_vendor_compare_picks_the_bigger_and_shows_the_gap()
    local ns = setup({ vendor = 300, de = 900 })
    local a, f = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.cmp and a.cmp.best == "de" and a.cmp.de == 900 and a.cmp.vendor == 300 and a.cmp.delta == 600, a.cmp and a.cmp.best)
    ns = setup({ vendor = 1500, de = 900 })
    a = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.cmp.best == "vendor" and a.cmp.delta == 600)
    ns = setup({ vendor = 900, de = 900 })
    a = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.cmp.best == "vendor" and a.cmp.delta == 0, "a tie keeps the item (vendor)")
end

function T.test_compare_absent_without_de_data_or_when_de_not_offered()
    local ns = setup({ vendor = 300 }) -- no disenchant price known
    local a = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.cmp == nil, "no disenchant data: no compare")
    ns = setup({ vendor = 300, de = 900 })
    a = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = false })
    assert(a.cmp == nil, "DE not on the roll: no compare")
end

function T.test_compare_uses_the_vendor_even_for_an_upgrade_need()
    local ns = setup({ vendor = 300, de = 900 })
    local a = advise(ns, 102, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    assert(a.verdict == "need" and a.cmp and a.cmp.best == "de", "advice only: the compare rides along, the verdict stays Need")
end

function T.test_tip_names_role_and_compare_without_forbidden_glyphs()
    local ns = setup({ vendor = 300, de = 900 })
    local a = advise(ns, 105, { quality = 2, canNeed = true, canGreed = true, canDE = true })
    local tip = ns.Rolls.TipLines(a)
    assert(type(tip) == "table" and #tip >= 1)
    local all = table.concat(tip, "|")
    assert(all:find("Disenchant", 1, true) and all:find("vendor", 1, true), all)
    assert(not all:find("\226\156\147") and not all:find("\226\137\136") and not all:find("\226\134\146"), "font lacks check, approx, arrow")
end

function T.test_roll_compare_tool_is_read_only_and_never_rolls()
    local ns = setup({ vendor = 300, de = 900 })
    local called = false
    _G.RollOnLoot = function() called = true end
    ns.Tools = nil
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local def = ns.Tools.reg["rolls.compare"]
    assert(def and def.kind == "read", "registered as a read tool")
    assert(ns.Tools.reg["rolls.role_tags"] and ns.Tools.reg["rolls.role_tags"].kind == "read")
    ns.Rolls.open[7] = { f = ns.Rolls.FactsOf(link(105), { quality = 2, canNeed = true, canGreed = true, canDE = true }) }
    ns.Rolls.open[7].a = ns.Rolls.Decide(ns.Rolls.open[7].f, 1)
    local r = def.run({})
    assert(type(r) == "table" and r[1] and r[1].best == "de" and r[1].id == 105, "lists open rolls")
    assert(not called, "never rolls")
    assert(not ns.Tools.ProtectedName("rolls.compare"))
end

return T
