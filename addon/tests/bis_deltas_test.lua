-- 4.20 F243/F244/F246 (naowh-bis-deltas A, B, D, I): editable ranked BiS lists, share string, auto list while levelling,
-- BiS drop alert and the rank on the roll badge.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function link(id) return "|Hitem:" .. id .. ":0:0:0:0:0:0:0:60|h[x]|h" end
local DATA = { "100;hands;10;leather;;agi=5;Q", "101;hands;12;leather;;agi=9;Q", "102;hands;14;leather;;agi=12;Q",
    "103;hands;21;leather;;agi=30;Q", "104;hands;14;leather;;agi=2;Q", "105;hands;16;leather;;agi=11;Q",
    "200;finger;10;;;agi=6;Q", "201;finger;10;;;agi=5;Q", "202;finger;10;;;agi=4;Q",
    "300;twoHand;10;mace;;str=20;Q", "301;oneHand;10;mace;;str=5;Q", "302;offHand;10;shield;;str=3;Q" }

local function setup(o)
    o = o or {}
    Mock.reset({ globals = o.globals })
    _G.CreateFrame, _G.GameTooltip, _G.GetItemStats = nil, nil, nil
    _G.C_Timer = o.timer
    _G.UnitStat = nil
    _G.UnitLevel = function() return o.level or 15 end
    _G.GetInventoryItemLink = function(_, slot) local id = (o.gear or {})[slot]; return id and link(id) end
    _G.TorporSimDB, _G.TorporSimCharDB = o.db or {}, {}
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Export", "Import" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    ns.ItemData = o.data or DATA
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    ns.notices = {}
    ns.Theme = { Notice = function(title, text) ns.notices[#ns.notices + 1] = title .. ": " .. tostring(text) end }
    assert(loadfile(Mock.addon_dir .. "/BiS.lua"))("TorporSim", ns)
    _G.TorporSim = ns
    return ns, ns.BiS
end
local function ids(t) local o = {}; for i, v in ipairs(t or {}) do o[i] = tostring(v) end; return table.concat(o, ",") end

function T.test_ranked_slot_move_and_remove()
    local _, B = setup()
    local id = B.NewList("Mine")
    local l = B.Get(id)
    for _, x in ipairs({ 101, 102, 105 }) do assert(B.AddPick(l, 10, x)) end
    assert(not B.AddPick(l, 10, 102), "no duplicate")
    assert(ids(l.slots["10"]) == "101,102,105")
    B.MovePick(l, 10, 3, -1); assert(ids(l.slots["10"]) == "101,105,102")
    B.MovePick(l, 10, 1, -1); assert(ids(l.slots["10"]) == "101,105,102", "top stays top")
    B.RemovePick(l, 10, 1); assert(ids(l.slots["10"]) == "105,102")
    assert(B.RankOf(105) == 1 and B.RankOf(102) == 2 and B.RankOf(101) == nil)
    -- the list shows in the tab's cycle with its first picks as the set (Rolls/tooltip readers keep working)
    local found
    for _, x in ipairs(B.Lists()) do if x.mine == id then found = x end end
    assert(found and found.set["10"] == 105)
end

function T.test_two_hander_parks_offhand_picks()
    local _, B = setup({ gear = { [17] = 302 } })
    local l = B.Get(B.NewList("W"))
    B.AddPick(l, 16, 300); B.AddPick(l, 17, 302)
    local rows, have, total = B.Progress(B.ListOf(l))
    assert(total == 1 and have == 0, total .. " " .. have) -- the shield is kept but not counted beside a two-hander
    assert(ids(l.slots["17"]) == "302")
    for _, r in ipairs(rows) do assert(r.slot ~= 17) end
end

function T.test_ring2_skips_ring1_pick()
    local _, B = setup()
    local l = B.Get(B.NewList("R"))
    assert(B.AddPick(l, 11, 200))
    assert(not B.AddPick(l, 12, 200), "ring 2 never repeats ring 1")
    assert(B.AddPick(l, 12, 201))
end

function T.test_backup_worn_counts_as_progress()
    local _, B = setup({ gear = { [10] = 105 } })
    local l = B.Get(B.NewList("P"))
    B.AddPick(l, 10, 103); B.AddPick(l, 10, 105)
    local rows, have = B.Progress(B.ListOf(l))
    assert(have == 1 and rows[1].owned == "equipped" and rows[1].rank == 2, tostring(rows[1].rank))
end

function T.test_list_name_escaped_and_cut()
    local _, B = setup()
    assert(B.SafeName("|cffff0000Red|r list") == "cffff0000Red r list" or not B.SafeName("|cffff0000Red|r"):find("|", 1, true))
    local long = string.rep("x", 60)
    assert(#B.SafeName(long) == 40)
    local l = B.Get(B.NewList("a|Hitem:1|h;b"))
    assert(not l.name:find("|", 1, true) and not l.name:find(";", 1, true), l.name)
end

function T.test_share_string_roundtrip_and_old_version()
    local ns, B = setup()
    local l = B.Get(B.NewList("Raid ready"))
    l.spec = "Enhancement"
    B.AddPick(l, 10, 101); B.AddPick(l, 10, 102); B.AddPick(l, 11, 200)
    local s = B.Share(l)
    assert(s:find("^TSBIS1;"), s)
    local ok, msg = ns.ImportPlan(s) -- the one paste box (/tsim import) takes it
    assert(ok, msg)
    local n = 0
    for _, x in ipairs(B.Lists()) do
        if x.mine and x.name == "Raid ready" then n = n + 1; local g = B.Get(x.mine)
            if g ~= l then assert(ids(g.slots["10"]) == "101,102" and ids(g.slots["11"]) == "200" and g.spec == "Enhancement") end
        end
    end
    assert(n == 2, n)
    -- a later version with fields we do not know still imports what we know; data only, never run
    local id = B.Import("TSBIS2;Enhancement;Later;10=103,104/13=999;route=x;more")
    assert(id and ids(B.Get(id).slots["10"]) == "103,104")
    assert(B.Import("TSBIS1;x;y;10=os.exit()") == nil and B.Import("nonsense") == nil)
end

function T.test_auto_never_worse_than_worn()
    local _, B = setup({ level = 15, gear = { [10] = 105 } })
    local l = B.Get(B.AutoList())
    assert(l.auto)
    B.Refill(l)
    local s = ids(l.slots["10"])
    assert(s == "102,105", s) -- worn 105 (agi 11) competes: 101 (agi 9) is worse than what you wear, 103 needs level 21 (ahead 5)
end

function T.test_auto_ahead_levels_limit()
    local _, B = setup({ level = 15 })
    local l = B.Get(B.AutoList())
    B.Refill(l)
    local s = ids(l.slots["10"])
    assert(s == "102,105,101", s) -- 103 needs 21: six levels above 15, ahead 5 -> left out
    local _, B2 = setup({ level = 16 })
    local l2 = B2.Get(B2.AutoList()); B2.Refill(l2)
    assert(ids(l2.slots["10"]):find("^103,"), ids(l2.slots["10"]))
end

function T.test_auto_kept_slot_not_refilled()
    local _, B = setup({ level = 15 })
    local l = B.Get(B.AutoList())
    B.Refill(l)
    B.RemovePick(l, 10, 1) -- an edit keeps the slot
    assert(l.kept["10"])
    B.Refill(l)
    assert(ids(l.slots["10"]) == "105,101", ids(l.slots["10"]))
    B.Regenerate(l)
    assert(ids(l.slots["10"]) == "102,105,101")
end

function T.test_auto_refill_coalesced()
    local q = {}
    local timer = { After = function(_, fn) q[#q + 1] = fn end }
    local ns, B = setup({ level = 15, timer = timer })
    local l = B.Get(B.AutoList()); B.Use(B.AutoList())
    local n = 0
    local real = B.Refill
    B.Refill = function(x) n = n + 1; return real(x) end
    B.OnEvent("PLAYER_LEVEL_UP", 16); B.OnEvent("PLAYER_EQUIPMENT_CHANGED"); B.OnEvent("PLAYER_EQUIPMENT_CHANGED"); B.OnEvent("PLAYER_EQUIPMENT_CHANGED")
    for _, fn in ipairs(q) do fn() end
    assert(n == 1, n)
    assert(ns and l.auto)
end

-- drop alert: once per drop; off = nothing listened, nothing said
local function lootGlobals(rollItem)
    return { GetLootRollItemLink = function() return link(rollItem) end, GetNumLootItems = function() return 1 end,
        GetLootSlotLink = function() return link(rollItem) end, GetLootSourceInfo = function() return "Creature-0-1", 1 end,
        GetTime = function() return 100 end }
end
function T.test_drop_alert_once_per_drop()
    local ns, B = setup({ globals = lootGlobals(101) })
    local l = B.Get(B.NewList("A")); B.Use(l.id)
    B.AddPick(l, 10, 102); B.AddPick(l, 10, 101); B.AddPick(l, 10, 105)
    B.OnEvent("START_LOOT_ROLL", 7)
    B.OnEvent("START_LOOT_ROLL", 7)
    B.OnEvent("LOOT_READY")
    assert(#ns.notices == 1 and ns.notices[1]:find("#2", 1, true), table.concat(ns.notices, " | "))
    _G.GetLootRollItemLink = function() return link(105) end -- rank 3: not a top-2 pick
    B.OnEvent("START_LOOT_ROLL", 8)
    assert(#ns.notices == 1)
end

function T.test_drop_alert_off_no_events()
    local called = 0
    local g = lootGlobals(102)
    g.GetLootRollItemLink = function() called = called + 1; return link(102) end
    local ns, B = setup({ globals = g, db = { settings = { bisAlert = false } } })
    local l = B.Get(B.NewList("A")); B.Use(l.id); B.AddPick(l, 10, 102)
    local reg = {}
    local f = { RegisterEvent = function(_, e) reg[e] = true end, UnregisterEvent = function(_, e) reg[e] = nil end }
    B.Listen(f)
    assert(not reg.START_LOOT_ROLL and not reg.LOOT_READY)
    B.OnEvent("START_LOOT_ROLL", 1)
    assert(called == 0 and #ns.notices == 0)
    _G.TorporSimDB.settings.bisAlert = true
    B.Listen(f)
    assert(reg.START_LOOT_ROLL and reg.LOOT_READY and not reg.CHAT_MSG_LOOT) -- loot chat text can be secret: never read
end

-- 4.20 F245 (naowh-bis-deltas C): Run next = up to 3 places ranked by the summed whole-character gain of the picks you lack
local RDATA = { "100;hands;10;leather;;agi=5;Q", "101;hands;10;leather;;agi=9;Stratholme - Baron (8.0%)",
    "102;hands;12;leather;;agi=12;Stratholme - Ramstein (4.0%)", "105;hands;10;leather;;agi=11;Vendor: Bob",
    "104;hands;10;leather;;agi=30;World drop (BoE)", "200;finger;10;;;agi=6;Quest: Ring Quest (lvl 10)",
    "201;finger;10;;;agi=3;Crafted: Jewelcrafting", "202;finger;10;;;agi=2;Scholomance - Kirtonos (1.0%)",
    "203;finger;10;;;agi=2;Reputation: Thorium Brotherhood",
    "206;finger;10;;;agi=3;Scholomance - Doctor Theolen (2.0%)", "207;finger;10;;;agi=3;Scholomance - Rattlegore (2.0%)" }
local function runSetup(o)
    o = o or {}
    local ns, B = setup({ level = 20, gear = o.gear or { [10] = 100 }, data = o.data or RDATA, db = o.db })
    -- the journal's dungeon/raid list (GuildData in the game): only these zones count as dungeons
    local names = o.instances or { "Stratholme", "Scholomance", "The Deadmines", "Dire Maul: East", "Blackrock Depths", "Razorfen Downs", "Shadowfang Keep" }
    ns.Journal = { NameKeys = function(name)
        local n = tostring(name or ""):lower():gsub("^the ", "")
        local base = n:match("^(.-):") or n:match("^(.-) %- ")
        return base and { n, base } or { n }
    end }
    ns.GD = { Data = function() local d = { inst = {} }; for _, n in ipairs(names) do d.inst[#d.inst + 1] = { n = n } end; return d end,
        Instances = function(d) return d.inst end, Faction = function() return "Alliance" end }
    local l = B.Get(B.NewList("Mine"))
    for sl, list in pairs(o.picks or {}) do for _, id in ipairs(list) do assert(B.AddPick(l, sl, id)) end end
    B.Use(l.id)
    return ns, B, l
end

function T.test_run_next_sums_gains_top3()
    local _, B = runSetup({ picks = { [10] = { 102, 101, 105 }, [11] = { 200, 201, 202 } } })
    local r = B.RunNext()
    assert(#r == 3, #r) -- Stratholme, Vendor: Bob, Quest, Crafted, Scholomance: only the top 3 shown
    assert(r[1].name == "Stratholme" and r[1].kind == "dungeon" and r[1].n == 2, r[1].name)
    assert(r[1].gain > r[2].gain and r[2].gain >= r[3].gain)
    -- the gain is a sum of weighted points (agi 12-5 + agi 9-5 = 11 at weight 1), never a percent
    assert(math.abs(r[1].gain - 11) < 0.001, r[1].gain)
    assert(r[2].name == "Ring Quest" and r[3].name == "Bob" and r[3].kind == "vendor", r[2].name .. "/" .. r[3].name) -- 6 = 6: name order
end

function T.test_run_next_skips_owned_world_drop_and_tiebreaks_by_count()
    -- the worn pick 102 hides the lesser 101 under it (down to the first pick you own); 104 is a world drop: not a place
    local _, B = runSetup({ gear = { [10] = 102 }, picks = { [10] = { 104, 102, 101 }, [11] = { 200, 201 } } })
    for _, p in ipairs(B.RunNext()) do assert(p.name ~= "Stratholme" and p.kind ~= "world", p.name) end
    -- equal summed gain (6 = 6): the place with more picks first
    local _, B2 = runSetup({ gear = {}, picks = { [11] = { 200, 206 }, [12] = { 207 } } })
    local d = B2.RunNext()
    assert(d[1].name == "Scholomance" and d[1].n == 2 and d[2].name == "Ring Quest" and d[1].gain == d[2].gain, d[1].name .. " " .. d[1].gain .. " / " .. d[2].gain)
end

function T.test_run_next_in_combat_keeps_last()
    local _, B = runSetup({ picks = { [10] = { 102 } } })
    local r = B.RunNext()
    assert(#r == 1)
    _G.InCombatLockdown = function() return true end
    B.Get(B.MyIds()[1]).slots["10"] = {}; B.Invalidate()
    assert(#B.RunNext() == 1, "in combat the last result stands")
    _G.InCombatLockdown = function() return false end
    assert(#B.RunNext() == 0)
end

function T.test_run_next_tool_through_runall()
    local ns, B = runSetup({ picks = { [10] = { 102, 101 } } })
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    ns.Tools.RunAll({ { name = "bis.run_next", args = {} } })
    local tr = ns.Tools.Results()
    assert(tr[1] and tr[1].r and tr[1].r ~= "too big", tostring(tr[1] and (tr[1].e or tr[1].r)))
    assert(tr[1].r.places[1].n == "Stratholme", "found")
    assert(ns.Tools.reg["bis.run_next"].kind == "read")
end

-- review round 1
local function fakeData(rows) local d = {}; for i, r in ipairs(rows) do d[i] = string.format("%d;hands;10;leather;;agi=%d;%s", 400 + i, r[1], r[2]) end; return d end

function T.test_run_next_combat_respects_limit()
    local _, B = runSetup({ gear = {}, data = fakeData({ { 9, "Stratholme - A (1%)" }, { 8, "Scholomance - B (1%)" }, { 7, "Vendor: V" }, { 6, "Quest: Q (lvl 5)" }, { 5, "Crafted: C" } }),
        picks = { [10] = { 401, 402, 403, 404, 405 } } })
    assert(#B.RunNext(99) == 5, #B.RunNext(99))
    _G.InCombatLockdown = function() return true end
    assert(#B.RunNext(3) == 3, "limit holds in combat")
    assert(#B.RunNext(99) == 5, "the full list is kept")
    local r = B.RunNext(3); r[1] = nil
    assert(#B.RunNext(99) == 5, "callers get a copy")
    _G.InCombatLockdown = function() return false end
end

function T.test_run_next_dungeon_names_normalised()
    local _, B = runSetup({ gear = {}, data = fakeData({ { 9, "Deadmines - Sneed (2%)" }, { 8, "Dire Maul - Tribute (1%)" }, { 7, "The Deadmines - Cookie (1%)" } }),
        picks = { [10] = { 401, 402, 403 } } })
    local r = B.RunNext(99)
    assert(#r == 2, #r) -- Deadmines + The Deadmines are one place
    local g, n = B.GainAt("The Deadmines")
    assert(g and n == 2, tostring(n))
    assert(B.GainAt("Dire Maul: East"), "journal name for Dire Maul")
    assert(not B.GainAt("Stratholme"))
end

function T.test_run_next_overworld_zone_is_not_a_place()
    local _, B = runSetup({ gear = {}, data = fakeData({ { 9, "Hillsbrad Foothills - Mob (1%)" }, { 8, "Stratholme - A (1%)" } }), picks = { [10] = { 401, 402 } } })
    local r = B.RunNext(99)
    assert(#r == 1 and r[1].name == "Stratholme", #r)
end

function T.test_run_next_tool_three_long_names_fit()
    local ns, B = runSetup({ gear = {}, data = fakeData({ { 99, "Blackrock Depths - A (1%)" }, { 98, "Razorfen Downs - B (1%)" }, { 97, "Shadowfang Keep - C (1%)" } }),
        picks = { [10] = { 401, 402, 403 } } })
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    ns.Tools.RunAll({ { name = "bis.run_next", args = {} } })
    local tr = ns.Tools.Results()
    assert(tr[1] and tr[1].r ~= "too big", tostring(tr[1] and (tr[1].e or tr[1].r)))
    assert(#tr[1].r.places == 3)
end

-- 4.21 P5 #/me parity: the bisRunNext card = X/17 progress, M owned-but-unenchanted picks, top-3 RUN NEXT strip
function T.test_bis_next_card_has_progress_to_enchant_and_run_next()
    -- A: owned picks keep their enchant state: an owned pick without an enchant counts "to enchant", an enchanted one does not
    local ns, B = runSetup({ gear = { [10] = 105 }, picks = { [10] = { 103, 105, 101 }, [11] = { 200, 201 } } })
    ns.OwnedItems = function() return { [200] = true } end
    ns.ScanContainers = function() return { { id = 102, enchant = 0 } } end
    ns.BankEquippables = function() return { { id = 200, enchant = 3 } } end
    local n = B.Next()
    assert(n and n.have == 2 and n.total == 2, n and (n.have .. "/" .. n.total))
    assert(n.toEnchant == 1, tostring(n.toEnchant)) -- 105 equipped without an enchant; 200 banked with enchant 3 is done
    assert(#n.next == 0, #n.next)
    -- B: nothing owned: the top RUN NEXT strip ranks the places of the missing picks
    local _, B2 = runSetup({ gear = { [10] = 100 }, picks = { [10] = { 101, 102 }, [11] = { 200 } } })
    local m = B2.Next()
    assert(m.have == 0 and m.toEnchant == 0, m.have .. "/" .. m.toEnchant)
    assert(m.next[1].name == "Stratholme" and m.next[1].n == 2 and m.next[2].name == "Ring Quest", m.next[1].name .. "/" .. m.next[2].name)
end

-- 4.21: B.Missing() ran the raw store list into B.Progress and crashed behind a pcall (the quest-upgrade badge never showed)
function T.test_missing_survives_the_store_list()
    local _, B = runSetup({ gear = { [10] = 100 }, picks = { [10] = { 101, 102 }, [11] = { 200 } } })
    local m = B.Missing()
    assert(m[101] == 10 and m[200] == 11 and m[102] == nil, "the top picks you lack, keyed by item id")
end

return T
