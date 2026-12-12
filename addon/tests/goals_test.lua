-- F148 shareable goals: per-character goal snapshot (gold goals of the alts in the Everyone view), item and kill goals (max 6, bags+bank),
-- the consent-gated share block (percent only, never gold amounts or alt names) and the John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local G = 10000
local function load()
    Mock.reset()
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Json", "Import", "Wanted", "Butler", "Tools", "Consent", "Farms", "Way", "Session")
    _G.CreateFrame = cf
    _G.time = function() return 1700000000 end
    return ns.Butler, ns
end

function T.test_snapshot_keeps_gold_goal_costs_per_char()
    local B = load()
    local e = {}
    B.SnapGoals(e, { { key = "riding", label = "Apprentice Riding", cost = 100 * G, away = 0, extra = "x" }, { key = "spells", label = "Spells", cost = 30 * G } })
    eq(e.goalSnap.at, 1700000000); eq(#e.goalSnap.list, 2); eq(e.goalSnap.list[1].cost, 100 * G); eq(e.goalSnap.list[1].extra, nil, "only known fields")
end

function T.test_alt_goals_use_the_alts_own_gold()
    local B = load()
    local chars = {
        ["Me-R"] = { name = "Me", money = 200 * G, goalSnap = { list = { { key = "spells", label = "Spells", cost = 30 * G }, { key = "riding", label = "Riding", cost = 100 * G } } } },
        ["Alt-R"] = { name = "Alt", money = 50 * G, goalSnap = { list = { { key = "riding", label = "Riding", cost = 100 * G } } } },
        ["Bare-R"] = { name = "Bare", money = 5 * G },
    }
    local rows = B.AltGoals(chars, "Me-R")
    eq(#rows, 2, "a character without a snapshot has no goals to show"); eq(rows[1].name, "Me", "you first")
    eq(rows[1].met, 2); eq(rows[2].met, 0); eq(rows[2].gold[1].have, 50 * G, "the alt's own gold against the cost")
    eq(chars["Alt-R"].goalSnap.list[1].have, nil, "the snapshot itself is not mutated")
end

function T.test_farm_goals_max_six_and_bag_bank_counts()
    local B = load()
    local e = { bags = { { 2589, 12 } }, bank = { { 2589, 8 }, { 4306, 3 } } }
    assert(B.AddFarmGoal(e, { kind = "item", id = 2589, name = "Linen Cloth", want = 40 }))
    local p = B.FarmProgress(e, {})
    eq(p[1].have, 20, "bags + bank"); eq(p[1].want, 40); eq(p[1].pct, 50); eq(p[1].ready, false)
    assert(B.AddFarmGoal(e, { kind = "item", id = 2589, name = "Linen Cloth", want = 20 }), "same item: the want changes")
    eq(#e.farmGoals, 1); eq(B.FarmProgress(e, {})[1].ready, true)
    for i = 1, 5 do assert(B.AddFarmGoal(e, { kind = "kill", name = "Mob" .. i, want = 10 })) end
    eq(#e.farmGoals, 6)
    local ok, why = B.AddFarmGoal(e, { kind = "item", id = 4306, name = "Silk", want = 5 })
    eq(ok, nil); eq(why, "max 6"); eq(#e.farmGoals, 6)
    assert(not B.AddFarmGoal({}, { kind = "item", name = "x", want = 5 }), "an item goal needs an id")
    assert(not B.AddFarmGoal({}, { kind = "kill", name = "x", want = 0 }), "want >= 1")
    assert(B.RemoveFarmGoal(e, 1)); eq(#e.farmGoals, 5)
end

function T.test_kill_goal_counts_per_character_and_item_eta_from_drop_rate()
    local B = load()
    local e = {}
    local own = { Boar = { k = 30, c = 0, i = { [2589] = 15 } } }
    B.AddFarmGoal(e, { kind = "kill", name = "Boar", want = 50 })
    eq(B.FarmProgress(e, own)[1].have, 0, "the account-wide record (other characters' kills) is not this character's count")
    _G.TorporSimDB = { chars = { ["Me-R"] = e, ["Alt-R"] = { farmGoals = { { kind = "kill", name = "Boar", want = 5, have = 1 } } } } }
    B.CountKills({ Boar = 2, Wolf = 4 }, "Me-R")
    B.CountKills({ Boar = 1 }, "Me-R")
    eq(e.farmGoals[1].have, 3); eq(#e.farmGoals, 1, "a mob without a goal is not stored")
    eq(_G.TorporSimDB.chars["Alt-R"].farmGoals[1].have, 1, "another character's count is untouched")
    local p = B.FarmProgress(e, own)
    eq(p[1].have, 3); eq(p[1].eta, nil, "no ETA for a kill goal")
    B.AddFarmGoal(e, { kind = "item", id = 2589, name = "Linen", want = 10 })
    local q = B.FarmProgress(e, own)[2]
    eq(q.eta.mob, "Boar"); eq(q.eta.kills, 20, "10 missing at 0.5 per kill")
    B.AddFarmGoal(e, { kind = "item", id = 999, name = "Rare", want = 1 })
    eq(B.FarmProgress(e, own)[3].eta, nil, "no rate known: no ETA")
end

function T.test_record_loot_reports_the_mobs_counted()
    local B, ns = load()
    local F = ns.Farms
    assert(F, "Farms loaded")
    local counted = {}
    F.RecordLoot({}, {}, { { money = true, qty = 5, sources = { { guid = "Creature-0-0-0-0-1-0", qty = 5 } } } }, "kill", { [1] = "Boar" }, nil, counted)
    eq(counted.Boar, 1)
end

function T.test_snapshot_reads_goals_once_per_ctx_change_and_keeps_a_real_snapshot()
    local B = load()
    local calls = 0
    local goals = { { key = "riding", label = "R", cost = 100 } }
    B.ReadGoals = function() calls = calls + 1; return goals end
    _G.TorporSimDB = { chars = {} }
    for _ = 1, 3 do B.SnapMe() end
    eq(calls, 1, "refreshing a view does not read the goals again")
    B.Dirty("ctx"); B.SnapMe(); eq(calls, 2, "a changed context does")
    local e = _G.TorporSimDB.chars[B.MeKey()]
    eq(#e.goalSnap.list, 1)
    goals = {}
    B.Dirty("ctx"); B.SnapMe()
    eq(#e.goalSnap.list, 1, "an empty read does not wipe a saved snapshot")
end

function T.test_revoking_the_goals_consent_scrubs_every_cached_export()
    local B, ns = load()
    _G.TorporSimDB = { chars = {
        ["Alt-R"] = { charJson = '{"name":"Alt","level":12,"goals":{"list":[{"k":"gold","l":"Riding","pct":40}]}}' },
        ["Bad-R"] = { charJson = '{"goals":{"list":[' },
        ["Old-R"] = { charJson = '{"name":"Old","level":12}' },
    } }
    ns.Consent.Set("goals", true)
    assert(_G.TorporSimDB.chars["Alt-R"].charJson:find('"pct":40', 1, true), "consent on: kept")
    ns.Consent.Set("goals", false)
    local alt = ns.JsonDecode(_G.TorporSimDB.chars["Alt-R"].charJson)
    eq(alt.goals.off, 1700000000); eq(alt.goals.list, nil, "the list is gone"); eq(alt.name, "Alt", "the rest kept")
    eq(_G.TorporSimDB.chars["Bad-R"].charJson, nil, "undecodable: dropped")
    eq(_G.TorporSimDB.chars["Old-R"].charJson, '{"name":"Old","level":12}', "no goals: untouched")
end

function T.test_stale_snapshot_expires_and_is_not_shared()
    local B, ns = load()
    local old = 1700000000 - 31 * 86400
    local e = { name = "Me", money = 50, goalSnap = { at = old, list = { { key = "riding", label = "R", cost = 100 } } } }
    _G.TorporSimDB = { chars = { ["Me-R"] = e } }
    ns.CharKey = function() return "Me-R" end
    B.ReadGoals = function() return {} end
    B.SnapMe(true)
    eq(#e.goalSnap.list, 0, "an old snapshot is wiped by an empty read")
    e.goalSnap = { at = 1700000000 - 86400, list = { { key = "riding", label = "R", cost = 100 } } }
    B.SnapMe(true)
    eq(#e.goalSnap.list, 1, "a fresh one is kept")
    ns.Consent.Set("goals", true)
    e.goalSnap.at = old
    eq(#B.ShareBlock().list, 0, "a stale snapshot is not shared")
end

function T.test_kill_names_match_in_any_case_and_unknown_mobs_are_flagged()
    local B, ns = load()
    local e = { farmGoals = { { kind = "kill", name = "Plainstrider", want = 5, have = 0 } } }
    _G.TorporSimDB = { chars = { ["Me-R"] = e } }
    B.CountKills({ plainstrider = 1 }, "Me-R"); eq(e.farmGoals[1].have, 1)
    B.CountKills({ PLAINSTRIDER = 1 }, "Me-R"); eq(e.farmGoals[1].have, 2)
    ns.CharKey = function() return "Me-R" end
    ns.GD = { Data = function() return { farms = { rows = { { 1, "Plainstrider", "Mulgore" } } } } end }
    local said = {}
    _G.print = function(m) said[#said + 1] = m end
    B.Command("kill 5 Plainstrider"); assert(not said[#said]:find("farm pack", 1, true), said[#said])
    B.Command("kill 5 Nobody"); assert(said[#said]:find("not in the farm pack", 1, true), said[#said])
    eq(#e.farmGoals, 2, "saved all the same")
end

function T.test_gold_head_count_is_empty_without_gold_goals()
    local B = load()
    eq(B.GoldHeadCount(0, 0), "")
    eq(B.GoldHeadCount(1, 3), "1 of 3 met")
end

function T.test_header_without_gold_goals_has_no_zero_of_zero()
    local B = load()
    eq(B.MetText({ gold = {}, met = 0 }), "")
    eq(B.MetText({ gold = { {}, {} }, met = 1 }), "1 of 2 met")
end

function T.test_share_block_needs_consent_and_carries_no_gold_or_alts()
    local B, ns = load()
    local me = { name = "Me", money = 900 * G, goalSnap = { at = 1700000000, list = { { key = "riding", label = "Apprentice Riding", cost = 100 * G } } },
        bags = { { 2589, 10 } }, farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 20 } } }
    _G.TorporSimDB = { chars = { ["Me-R"] = me, ["Alt-R"] = { name = "Secret", money = 5 * G, goalSnap = { list = { { key = "riding", label = "Riding", cost = 100 * G } } } } } }
    ns.CharKey = function() return "Me-R" end
    eq(B.ShareBlock(), nil, "never asked: nothing")
    ns.Consent.Set("goals", false)
    eq(B.ShareBlock().off, 1700000000, "answered no: the site forgets what it had")
    assert(not ns.Consent.Get("goals"), "off by default")
    ns.Consent.Set("goals", true)
    local blk = B.ShareBlock()
    eq(#blk.list, 2); eq(blk.list[1].k, "gold"); eq(blk.list[1].pct, 100); eq(blk.list[2].k, "item"); eq(blk.list[2].l, "Linen Cloth"); eq(blk.list[2].pct, 50)
    local j = ns.Json.encode(blk)
    assert(not j:find("Secret", 1, true) and not j:find("cost", 1, true) and not j:find("900", 1, true) and not j:find("money", 1, true), j)
end

function T.test_consent_key_goals_is_off_by_default_with_a_privacy_box()
    local B, ns = load()
    eq(ns.Consent.TEXT.goals ~= nil, true, "a consent text exists")
    eq(ns.Consent.Get("goals"), false)
    local seen = false
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "goals" then seen = true end end
    assert(seen, "a Settings > Privacy box")
end

function T.test_john_goal_tools()
    local B, ns = load()
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", money = 10 * G, goalSnap = { list = { { key = "riding", label = "Riding", cost = 100 * G } } } } } }
    ns.CharKey = function() return "Me-R" end
    B.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["butler.goals"].kind, "read"); eq(TL.reg["butler.goal_add"].kind, "action")
    assert(not TL.ProtectedName("butler.goals") and not TL.ProtectedName("butler.goal_add"))
    local r = TL.Call("butler.goal_add", { kind = "item", id = 2589, name = "Linen Cloth", want = 20 })
    assert(r.ok, tostring(r.err))
    eq(TL.Call("butler.goal_add", { kind = "bogus", want = 1, name = "x" }).ok, false, "schema: kind is an enum")
    eq(TL.Call("butler.goal_add", { kind = "item", name = "x", want = 5 }).ok, false, "item goal without id")
    local g = TL.Call("butler.goals", {})
    assert(g.ok, tostring(g.err))
    eq(#g.r.gold, 1); eq(g.r.gold[1].pct, nil, "consent off: ready / not ready only, no percent (the cumulative percent reveals gold)")
    eq(g.r.gold[1].ready, false); eq(g.r.farm[1].l, "Linen Cloth"); eq(g.r.farm[1].have, nil, "consent off: no counts")
    ns.Consent.Set("goals", true)
    g = TL.Call("butler.goals", {})
    eq(g.r.gold[1].pct, 10, "consent on: percent"); eq(g.r.farm[1].want, 20)
    local j = ns.Json.encode(g.r)
    assert(not j:find("cost", 1, true) and not j:find("money", 1, true), "no gold amounts to John")
end

function T.test_duplicate_goal_names_match_in_any_case_and_share_block_snapshots_first()
    local B, ns = load()
    local e = {}
    assert(B.AddFarmGoal(e, { kind = "kill", name = "Boar", want = 5 }))
    assert(B.AddFarmGoal(e, { kind = "kill", name = "boar", want = 9 }))
    eq(#e.farmGoals, 1); eq(e.farmGoals[1].want, 9)
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", money = 50 * G } } }
    ns.CharKey = function() return "Me-R" end
    B.ReadGoals = function() return { { key = "riding", label = "R", cost = 100 * G } } end
    ns.Consent.Set("goals", true)
    local blk = B.ShareBlock()
    eq(blk.list[1].pct, 50, "the snapshot is taken first")
end

function T.test_slash_goal_command()
    local B, ns = load()
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me" } } }
    ns.CharKey = function() return "Me-R" end
    local said = {}
    _G.print = function(m) said[#said + 1] = m end
    B.Command("item 2589 20"); B.Command("kill 5 Plainstrider")
    eq(#_G.TorporSimDB.chars["Me-R"].farmGoals, 2)
    B.Command("remove 1"); eq(#_G.TorporSimDB.chars["Me-R"].farmGoals, 1)
    B.Command("item 1 1"); B.Command("item 2 1"); B.Command("item 3 1"); B.Command("item 4 1"); B.Command("item 5 1"); B.Command("item 6 1")
    eq(#_G.TorporSimDB.chars["Me-R"].farmGoals, 6); assert(said[#said]:find("max 6", 1, true), said[#said])
end

-- F396: item goals counted live (bags + bank), ETA at pace, arrivals ignored, where-to-get score, pin, John tools
local function fresh(f) return function() local o, pr = _G.C_Item, _G.print; local ok, e = pcall(f); _G.C_Item, _G.print = o, pr; assert(ok, e) end end
local DATA = { items = { [2589] = "Linen Cloth", [818] = "Tigerseye" }, rows = {
    { "m", "Kobold Miner", "Elwynn Forest", 7, 8, 30, { { 2589, 20, 1 } }, "60,60" },
    { "m", "Defias Bandit", "Westfall", 15, 16, 40, { { 2589, 25, 1 }, { 818, 8, 1 } }, "50,40" },
    { "m", "Gnoll", "Redridge Mountains", 30, 31, 50, { { 2589, 60, 1 } }, "10,10" },
    { "m", "Murloc", "Elwynn Forest", 7, 8, 30, { { 2589, 20, 1 } }, "30,30" },
} }

T.test_where_for_scores_distance_level_rate_and_history = fresh(function()
    local _, ns = load()
    local F = ns.Farms
    local w = F.GoalPlaces(DATA, 2589, { zone = "Elwynn Forest", continent = "Eastern Kingdoms", level = 14 })
    eq(w[1].row[2], "Kobold Miner", "same zone, level fit: best (ties by name)")
    eq(w[2].row[2], "Murloc")
    local last = w[#w]
    eq(last.row[2], "Gnoll"); eq(last.over, true, "more than 2 levels over the player")
    assert(w[1].score > w[3].score and w[3].score > last.score, "ordered by score")
    local h = F.GoalPlaces(DATA, 2589, { zone = "Elwynn Forest", continent = "Eastern Kingdoms", level = 14, own = { Murloc = { k = 30, c = 0, i = { [2589] = 15 } } } })
    eq(h[1].row[2], "Murloc", "your own measured rate and history outrank the pack rate"); eq(h[1].own, true)
    eq(#F.GoalPlaces(DATA, 999, { level = 8 }), 0)end)

T.test_item_goal_counts_live_bags_and_bank_and_eta_at_pace = fresh(function()
    local B, ns = load()
    _G.C_Item = { GetItemCount = function(id, bank) return bank and 30 or 10 end }
    local e = { bags = { { 2589, 1 } }, farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } }
    local p = B.FarmProgress(e, {}, { live = true })
    eq(p[1].have, 30, "live count includes the bank")
    p = B.FarmProgress(e, {}, { live = true, run = { secs = 1800, items = { [2589] = 15 } } })
    eq(p[1].eta.secs, 2400, "20 left at 30 an hour")
    eq(p[1].eta.pace, "run")
    p = B.FarmProgress(e, { Boar = { k = 10, c = 0, i = { [2589] = 10 } } }, { live = true, kph = 60 })
    eq(p[1].eta.secs, 1200, "20 left, 1 per kill, 60 kills an hour"); eq(p[1].eta.pace, "rate")
    eq(B.EtaText({ secs = 5400 }), "about 1.5 h"); eq(B.EtaText({ secs = 600 }), "about 10 min")end)

T.test_arrivals_from_mail_bank_vendor_ah_trade_do_not_finish_a_goal = fresh(function()
    local B = load()
    local count = 0
    _G.C_Item = { GetItemCount = function() return count end }
    local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 20 } } }
    B.GoalSettle(e, 100)
    count = 25
    B.NoteWindow("mail", true, 101); B.NoteWindow("mail", false, 102)
    B.GoalSettle(e, 104)
    eq(B.FarmProgress(e, {}, { live = true })[1].ready, false, "25 from the mailbox: not finished")
    count = 45
    B.GoalSettle(e, 120)
    eq(B.FarmProgress(e, {}, { live = true })[1].have, 20, "20 gained by looting since")
    eq(B.FarmProgress(e, {}, { live = true })[1].ready, true)
    count = 25; B.GoalSettle(e, 130)
    eq(e.farmGoals[1].ign, 25, "spending keeps what was credited")
    for i, k in ipairs({ "bank", "vendor", "ah", "trade" }) do
        local g = { kind = "item", id = 1, name = "x", want = 5 }
        local ee = { farmGoals = { g } }
        count = 0; B.GoalSettle(ee, 200 * i)
        count = 9; B.NoteWindow(k, true, 200 * i + 1); B.GoalSettle(ee, 200 * i + 2)
        eq(g.ign, 9, k .. " arrivals are ignored while the window is open")
    end
end)

T.test_goal_where_and_pin = fresh(function()
    local B, ns = load()
    local F = ns.Farms
    F.Data = function() return DATA end
    _G.C_Item = { GetItemCount = function() return 0 end }
    local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 }, { kind = "kill", name = "Defias Bandit", want = 5, have = 0 } } }
    local p = B.FarmProgress(e, {}, { live = true, where = { zone = "Elwynn Forest", continent = "Eastern Kingdoms", level = 8 } })
    eq(p[1].where.mob, "Kobold Miner"); eq(p[1].where.zone, "Elwynn Forest")
    eq(p[2].where.zone, "Westfall", "a kill goal names its mob's place")
    local row = B.FarmRow(p[1])
    assert(row.sub:find("Kobold Miner", 1, true), row.sub); assert(row.btn and row.onBtn, "a Go button")
    local planned
    ns.Way = ns.Way or {}
    ns.Way.PlanStart = function(title, pins) planned = { title = title, pins = pins }; return #pins end
    eq(B.PinGoal(p[1]), 1)
    eq(planned.pins[1].zone, "Elwynn Forest"); eq(planned.pins[1].kind, "objective")end)

T.test_john_goal_where_and_pin_tools = fresh(function()
    local B, ns = load()
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } } } }
    ns.CharKey = function() return "Me-R" end
    ns.Farms.Data = function() return DATA end
    _G.C_Item = { GetItemCount = function() return 5 end }
    B.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["butler.goal_where"].kind, "read"); eq(TL.reg["butler.goal_pin"].kind, "action"); eq(TL.reg["butler.goal_remove"].kind, "action")
    assert(not TL.ProtectedName("butler.goal_where") and not TL.ProtectedName("butler.goal_pin"))
    local r = TL.Call("butler.goal_where", { n = 1 })
    assert(r.ok, tostring(r.err)); assert(r.r.goals[1].where[1].mob, "a place")
    eq(r.r.goals[1].have, nil, "consent off: no counts")
    local planned
    ns.Way.PlanStart = function(t, pins) planned = pins; return 1 end
    r = TL.Call("butler.goal_pin", { n = 1 }); assert(r.ok, tostring(r.err)); assert(planned)
    eq(TL.Call("butler.goal_remove", { n = 1 }).ok, true); eq(#_G.TorporSimDB.chars["Me-R"].farmGoals, 0)end)

-- review round 1
T.test_item_count_falls_back_to_the_global_and_compat_without_c_item = fresh(function()
    local B, ns = load()
    local og = _G.GetItemCount
    _G.C_Item = nil
    _G.GetItemCount = function(id, bank) return bank and 30 or 10 end
    local ok, e = pcall(function()
        local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } }
        eq(B.FarmProgress(e, {}, { live = true })[1].have, 30, "global GetItemCount, bank included")
    end)
    _G.GetItemCount = og
    assert(ok, e)
end)

T.test_goals_tool_uses_live_counts = fresh(function()
    local B, ns = load()
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } } } }
    ns.CharKey = function() return "Me-R" end
    ns.Consent.Set("goals", true)
    _G.C_Item = { GetItemCount = function() return 25 end }
    B.RegisterTools()
    local r = ns.Tools.Call("butler.goals", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.farm[1].have, 25, "the live count, not the saved bags")
end)

T.test_share_block_does_not_look_up_places = fresh(function()
    local B, ns = load()
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } } } }
    ns.CharKey = function() return "Me-R" end
    ns.Consent.Set("goals", true)
    ns.Farms.Data = function() return DATA end
    local calls = 0
    local w = ns.Farms.GoalPlaces
    ns.Farms.GoalPlaces = function(...) calls = calls + 1; return w(...) end
    _G.C_Item = { GetItemCount = function() return 1 end }
    local sb = B.ShareBlock()
    assert(sb and #sb.list >= 1)
    eq(calls, 0, "no GoalPlaces for the share block")
end)

T.test_where_is_cached_between_panel_refreshes = fresh(function()
    local B, ns = load()
    ns.Farms.Data = function() return DATA end
    local calls = 0
    local w = ns.Farms.GoalPlaces
    ns.Farms.GoalPlaces = function(...) calls = calls + 1; return w(...) end
    _G.C_Item = { GetItemCount = function() return 1 end }
    local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } }
    local o = { live = true, where = { zone = "Elwynn Forest", level = 8 }, cache = {} }
    B.FarmProgress(e, {}, o); B.FarmProgress(e, {}, o)
    eq(calls, 1, "the second refresh reads the cached place")
end)

T.test_where_cache_never_keeps_a_miss_while_data_is_missing = fresh(function()
    local B, ns = load()
    local have = nil
    ns.Farms.Data = function() return have end
    _G.C_Item = { GetItemCount = function() return 1 end }
    local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } }
    local o = { live = true, where = { zone = "Elwynn Forest", level = 8 }, cache = {} }
    eq(B.FarmProgress(e, {}, o)[1].where, nil, "no data yet")
    have = DATA
    assert(B.FarmProgress(e, {}, o)[1].where, "data arrived: the place is found, not a cached miss")
end)

T.test_where_cache_key_has_continent_and_own_kills_clear_it = fresh(function()
    local B, ns = load()
    ns.Farms.Data = function() return DATA end
    local calls = 0
    local w = ns.Farms.GoalPlaces
    ns.Farms.GoalPlaces = function(...) calls = calls + 1; return w(...) end
    _G.C_Item = { GetItemCount = function() return 1 end }
    local e = { farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 } } }
    local cache = {}
    B.FarmProgress(e, {}, { live = true, where = { zone = "Elwynn Forest", level = 8, continent = "Eastern Kingdoms" }, cache = cache })
    B.FarmProgress(e, {}, { live = true, where = { zone = "Elwynn Forest", level = 8, continent = "Kalimdor" }, cache = cache })
    eq(calls, 2, "another continent is another key")
    B.whereCache = { x = 1 }
    ns.Farms.ReadLoot = function() return { { money = true, qty = 5, sources = { { guid = "Creature-0-0-0-0-1-0000", qty = 5 } } } } end
    eq(ns.Farms.OnLoot({ [1] = "Boar" }), 1)
    eq(B.whereCache, nil, "OnLoot drops the cached places")
end)

T.test_item_count_falls_back_when_c_item_errors = fresh(function()
    local B = load()
    local og = _G.GetItemCount
    _G.C_Item = { GetItemCount = function() error("boom") end }
    _G.GetItemCount = function(id, bank) return bank and 30 or 10 end
    local ok, err = pcall(function()
        eq(B.FarmProgress({ farmGoals = { { kind = "item", id = 1, name = "X", want = 50 } } }, {}, { live = true })[1].have, 30)
    end)
    _G.GetItemCount = og
    assert(ok, err)
end)

T.test_guild_bank_is_an_arrival_window_and_goal_where_floors_n = fresh(function()
    local B, ns = load()
    eq(B.WINDOW_EVENT.GUILDBANKFRAME_OPENED[1], "guildbank"); eq(B.WINDOW_EVENT.GUILDBANKFRAME_OPENED[2], true)
    eq(B.WINDOW_EVENT.GUILDBANKFRAME_CLOSED[2], false)
    _G.TorporSimDB = { chars = { ["Me-R"] = { name = "Me", farmGoals = { { kind = "item", id = 2589, name = "Linen Cloth", want = 50 }, { kind = "kill", name = "Gnoll", want = 5, have = 0 } } } } }
    ns.CharKey = function() return "Me-R" end
    ns.Farms.Data = function() return DATA end
    _G.C_Item = { GetItemCount = function() return 1 end }
    B.RegisterTools()
    local r = ns.Tools.Call("butler.goal_where", { n = 1.5 })
    assert(r.ok, tostring(r.err))
    eq(#r.r.goals, 1, "n = 1.5 is goal 1"); eq(r.r.goals[1].k, "item")
end)

T.test_on_loot_counts_a_kill_goal_and_feeds_the_run_window = fresh(function()
    local B, ns = load()
    local F, S = ns.Farms, ns.Session
    assert(S, "Session loaded")
    local e = { name = "Me", farmGoals = { { kind = "kill", name = "Boar", want = 5 } } }
    _G.TorporSimDB = { chars = { ["Me-R"] = e } }
    ns.CharKey = function() return "Me-R" end
    _G.TorporSimCharDB = {}
    S.FarmStart()
    local G1 = "Creature-0-0-0-0-1-0000000001"
    F.ReadLoot = function() return { { money = true, qty = 5, sources = { { guid = G1, qty = 5 } } }, { id = 2589, qty = 2, sources = { { guid = G1, qty = 2 } } } } end
    F.RecordLoot = F.RecordLoot
    eq(F.OnLoot({ [1] = "Boar" }), 1)
    eq(e.farmGoals[1].have, 1, "the kill goal counts")
    local run = _G.TorporSimCharDB.farmRun
    eq(run.kills, 1, "the run window got the same kill"); eq(run.items[2589], 2)
end)

return T
