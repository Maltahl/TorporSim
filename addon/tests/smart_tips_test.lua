-- F075 smart context tooltips: mob drop stats (top 3 drops, kill time, world-drop gear chance by level band), item lines
-- "Farm: best place" and "crafting pays more", key-item attunement line, John tools. Pure rules plus the providers on a fake client.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function plain(t) return (tostring(t):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local ROWS = {
    { "m", "Great Goretusk", "Redridge Mountains", 16, 18, 40, { { 723, 50, 1 }, { 2589, 20, 1 } }, "30,40" },
    { "m", "Defias Bandit", "Westfall", 15, 16, 40, { { 2589, 25, 1 }, { 818, 8, 1 } }, "50,40" },
    { "m", "Kobold Miner", "Elwynn Forest", 7, 8, 30, { { 2589, 20, 1 } }, "60,60" },
    { "m", "Lv 60 Brute", "Eastern Plaguelands", 60, 61, 30, { { 2589, 90, 1 } }, "" },
    { "d", "Trash", "Molten Core", 60, 60, 0, { { 2589, 99, 1 } }, "" },
}
local function load()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.TorporSimGuildData = { farms = { npcs = {}, rows = ROWS, items = {} } }
    return Mock.load("Diagnostics", "Json", "Settings", "Farms")
end

-- mob tooltip: top 3 drops
local function ctx(own)
    return { own = own, row = ROWS[1], price = function(id) return ({ [723] = 60, [2589] = 100, [4304] = 500, [5000] = 20 })[id], "ah" end,
        quality = function() return 1 end,
        itemName = function(id) return ({ [723] = "Goretusk Liver", [4304] = "Thick Leather", [2589] = "Linen Cloth", [5000] = "Fang" })[id] end }
end
function T.test_mob_tip_top_three_drops_by_contribution()
    local F = load().Farms
    local l = F.MobTipLines(ctx({ k = 25, c = 0, i = { [4304] = 6, [723] = 5, [2589] = 3, [5000] = 1 } }))
    local all = {}
    for i, x in ipairs(l) do all[i] = plain(x) end
    local drops
    for _, x in ipairs(all) do if x:find("^Top 3:") then drops = x end end
    eq(drops, "Top 3: Thick.. 24%, Goretu.. 20%, Linen.. 12%", table.concat(all, " | "))
    assert(#drops <= 45, #drops)
    for _, x in ipairs(all) do assert(not x:find("· Top:", 1, true), "the single top item moved into the Top 3 line") end
end

-- kill time
function T.test_kill_time_average_shown_from_five_fights()
    local F = load().Farms
    local own = {}
    own["Great Goretusk"] = { k = 0, c = 0, i = {} }
    for _, s in ipairs({ 10, 12, 14, 12 }) do F.AddKillTime(own["Great Goretusk"], s) end
    eq(own["Great Goretusk"].t.n, 4); eq(F.KillTime(own["Great Goretusk"]), nil, "4 fights: not shown yet")
    F.AddKillTime(own["Great Goretusk"], 12)
    eq(F.KillTime(own["Great Goretusk"]), 12, "average of 5")
    local c = ctx({ k = 25, c = 0, i = { [723] = 5 }, t = own["Great Goretusk"].t })
    local found
    for _, x in ipairs(F.MobTipLines(c)) do if plain(x) == "Kill time: 12s" then found = true end end
    assert(found, "kill time line")
end
-- world-drop quality by level band
function T.test_level_band_gear_chance()
    local F = load().Farms
    eq(F.BandOf(12), "10-14"); eq(F.BandOf(15), "15-19"); eq(F.BandOf(0), nil); eq(F.BandOf(-1), nil, "skull level")
    local bands = {}
    for i = 1, 30 do F.RecordBand(bands, 12, i == 1 and { 2, 3 } or (i % 10 == 0 and { 2 } or {})) end
    eq(bands["10-14"].k, 30); eq(bands["10-14"].g, 4); eq(bands["10-14"].b, 1)
    local line = F.BandLine(bands["10-14"], "10-14")
    eq(plain(line), "Lv 10-14 gear: green 1 in 8, blue 1 in 30")
    eq(F.BandLine({ k = 12, g = 3, b = 0, e = 0 }, "10-14"), nil, "under 20 kills: nothing")
    eq(F.BandLine({ k = 40, g = 0, b = 0, e = 0 }, "10-14"), nil, "no gear seen: nothing")
    local c = ctx({ k = 25, c = 0, i = { [723] = 5 } })
    c.band, c.bandName = bands["10-14"], "10-14"
    local got
    for _, x in ipairs(F.MobTipLines(c)) do if plain(x):find("^Lv 10%-14 gear:") then got = true end end
    assert(got, "band line on the mob tooltip")
end

-- "Farm: best place"
function T.test_where_for_prefers_rate_level_fit_and_zone()
    local F = load().Farms
    local w = F.WhereFor(2589, { data = { rows = ROWS }, level = 16, zone = "Westfall" })
    eq(w.name, "Defias Bandit", "same zone, level fit, 25%")
    w = F.WhereFor(2589, { data = { rows = ROWS }, level = 16, zone = "Duskwood" })
    eq(w.name, "Defias Bandit", "highest rate in reach (the lv 60 brute is out of reach)")
    w = F.WhereFor(723, { data = { rows = ROWS }, level = 16 })
    eq(w.name, "Great Goretusk"); eq(w.rate, 50)
    eq(F.WhereFor(9999, { data = { rows = ROWS }, level = 16 }), nil, "no source")
    w = F.WhereFor(2589, { data = { rows = ROWS }, level = 60 })
    assert(w.name ~= "Trash" and w.zone ~= "Molten Core", "an excluded raid is never offered")
    w = F.WhereFor(2589, { data = { rows = ROWS }, level = 16, zone = "Elwynn Forest", own = { ["Kobold Miner"] = { k = 30, c = 0, i = { [2589] = 10 } } } })
    eq(w.name, "Kobold Miner", "your own history of getting it there counts")
end
function T.test_item_tip_line_is_ascii_and_short()
    local F = load().Farms
    local line = F.PlaceLine({ name = "Great Goretusk of the Very Long Name Indeed", zone = "Redridge Mountains", rate = 50 })
    assert(#line <= 45, line .. " " .. #line)
    assert(not line:find("[\128-\255]"), "ASCII only: the font lacks arrows and checks")
    eq(F.PlaceLine({ name = "Defias Bandit", zone = "Westfall", rate = 25 }), "Farm: Defias Bandit, Westfall 25%")
end

-- crafting pays more
function T.test_crafting_pays_more_than_selling_the_material()
    Mock.reset()
    local ns = Mock.load("Crafts")
    local CB = ns.Crafts
    local env = { cut = 0.05, auction = function(id) return ({ [2589] = 100, [2592] = 300 })[id] end }
    env.sell = function(id) return ({ [900] = 2000 })[id] end
    local recs = {
        { learned = true, prof = "Tailoring", rec = { i = 900, n = "Bolt", c = 1, r = { 2589, 4 } } }, -- 4 linen -> 2000 sell
        { learned = false, prof = "Tailoring", rec = { i = 900, n = "Unknown", c = 1, r = { 2589, 1 } } },
    }
    local p = CB.PaysMore(2589, recs, env, {})
    assert(p, "pays more"); eq(p.name, "Bolt")
    -- (2000 - 5% cut) = 1900 per craft over 4 linen = 475 each against 95 net selling one
    eq(p.each, 475); eq(p.gain, 380)
    eq(CB.PaysMore(2589, { recs[2] }, env, {}), nil, "only recipes you know")
    env.auction = function(id) return id == 2589 and 600 or nil end -- the linen sells for more than the craft pays
    eq(CB.PaysMore(2589, { recs[1] }, env, {}), nil, "selling pays more: no line")
    eq(CB.PaysMore(1234, recs, env, {}), nil, "not a reagent")
end

-- providers on the item tooltip
local function tipSetup(extra)
    Mock.reset()
    _G.InCombatLockdown = function() return false end
    _G.IsAltKeyDown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.UnitLevel = function() return 16 end
    _G.GetRealZoneText = function() return "Westfall" end
    _G.GetItemInfo = function(id) if id == 2589 then return "Linen Cloth", nil, 1, nil, nil, "Trade Goods", nil, nil, nil, nil, 13, 7 end end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.TorporSimGuildData = { farms = { npcs = {}, rows = ROWS, items = {} } }
    _G.TooltipDataProcessor, _G.Enum = nil, nil
    return Mock.load("Diagnostics", "Json", "Settings", "Import", "Wanted", "AH", "Market", "Tooltip", "Farms", extra)
end
function T.test_item_provider_farm_line_for_materials_only()
    local ns = tipSetup()
    local l = ns.Tooltip.providers.farm(2589)
    eq(#l, 1); eq(plain(l[1][1]), "Farm: Defias Bandit, Westfall 25%"); eq(l[1][5], 3, "weight 3: a source")
    _G.GetItemInfo = function(id) return "Sword", nil, 1, nil, nil, "Weapon", nil, nil, nil, nil, 13, 2 end
    ns.Tooltip.ClearMemo()
    eq(#ns.Tooltip.providers.farm(2589), 0, "not a trade good: nothing")
    _G.TorporSimDB.farmTips = nil
    ns.Settings.Set("farmTips", false)
    _G.GetItemInfo = function() return "Linen Cloth", nil, 1, nil, nil, "Trade Goods", nil, nil, nil, nil, 13, 7 end
    ns.Tooltip.ClearMemo()
    eq(#ns.Tooltip.providers.farm(2589), 0, "Farm info setting off")
end
function T.test_item_provider_craft_line_and_order()
    local ns = tipSetup()
    ns.Crafts = { TipPays = function(id) return id == 2589 and { name = "Bolt of Linen Cloth", gain = 380 } or nil end }
    local l = ns.Tooltip.providers.craftpays(2589)
    eq(#l, 1); local t = plain(l[1][1])
    assert(t:find("^Crafting pays: Bolt of") and t:find("%+" .. plain(ns.Market.Coin(380)):gsub("%p", "%%%0") .. "$"), t)
    assert(#t <= 45, #t .. " " .. t)
    eq(#ns.Tooltip.providers.craftpays(5), 0)
    -- non-reagents bail before the Crafts sums
    local calls = 0
    ns.Crafts.TipPays = function() calls = calls + 1 end
    _G.GetItemInfo = function() return "Sword", nil, 1, nil, nil, "Weapon", nil, nil, nil, nil, 13, 2 end
    ns.Tooltip.providers.craftpays(777)
    eq(calls, 0, "a weapon never reaches TipPays")
    local pos = {}
    for i, n in ipairs(ns.Tooltip.ORDER) do pos[n] = i end
    assert(pos.farm and pos.craftpays and pos.attune, "all three are in the order")
    assert(pos.source < pos.farm and pos.farm < pos.source2 and pos.craftpays < pos.price, "farm next to the source, craft before price")
end
function T.test_attunement_key_line_forever_chains_only()
    local ns = tipSetup()
    ns.Attune = { FOREVER = { ubrs = true }, CHAINS = {
        { id = "ubrs", name = "Upper Blackrock Spire", item = 12344, steps = { { 1, "a" }, { 2, "b" }, { 3, "c" } } },
        { id = "mc", name = "Molten Core", item = 99999, steps = {} } },
        Progress = function(c) return { done = false, step = 1, of = 3 } end, Side = function() return "A" end,
        QuestReader = function() return function() return false end end, HasItem = function() return false end }
    local l = ns.Tooltip.providers.attune(12344)
    eq(#l, 1); eq(plain(l[1][1]), "Key for Upper Blackrock Spire: step 1/3"); eq(l[1][5], 1, "actionable")
    eq(#ns.Tooltip.providers.attune(99999), 0, "a raid Forever does not have: never")
    eq(#ns.Tooltip.providers.attune(5), 0)
    ns.Attune.Progress = function() return { done = true, step = 3, of = 3 } end
    eq(plain(ns.Tooltip.providers.attune(12344)[1][1]), "Key for Upper Blackrock Spire: attuned")
end

-- hover cost: memo per item for 2 s, warm hover well under the 0.3 ms budget, cold under 1.5 ms on a realistic pack
function T.test_hover_memo_and_timing()
    local ns = tipSetup()
    local rows = {}
    for i = 1, 6000 do rows[i] = { "m", "Mob" .. i, "Zone" .. (i % 40), 1 + i % 60, 2 + i % 60, 30, { { 100000 + i, 10, 1 }, { 2589, 1, 1 } }, "" } end
    rows[#rows + 1] = ROWS[2]
    _G.TorporSimGuildData = { farms = { npcs = {}, rows = rows, items = {} } }
    local n = 0
    local real = ns.Farms.WhereFor
    ns.Farms.WhereFor = function(...) n = n + 1; return real(...) end
    ns.Farms.WhereFor(2589, { data = { rows = rows }, level = 16 }) -- builds the index once per pack
    n = 0
    local t0 = os.clock()
    ns.Tooltip.providers.farm(2589)
    local cold = (os.clock() - t0) * 1000
    local slow = not _G.jit -- PUC lua5.1 is pure Lua, tens of times slower than LuaJIT; the gate stays tight there
    assert(cold < (slow and 50 or 1.5), "cold farm provider " .. cold .. " ms")
    local t1 = os.clock()
    for _ = 1, 200 do ns.Tooltip.providers.farm(2589) end
    local warm = (os.clock() - t1) * 1000 / 200
    assert(warm < (slow and 20 or 0.3), "warm farm provider " .. warm .. " ms")
    assert(n <= 1, "memo: WhereFor ran " .. n .. " times for 201 hovers")
    local c = 0
    ns.Crafts = { TipPays = function() c = c + 1; return nil end }
    for _ = 1, 50 do ns.Tooltip.providers.craftpays(2589) end
    eq(c, 1, "craft memo")
end

-- John tools
function T.test_john_tools_registered_and_safe()
    local ns = tipSetup("Tools")
    local TL = ns.Tools
    for _, n in ipairs({ "tip.item", "tip.settings", "farm.where", "farm.mob" }) do
        local d = TL.reg[n]; assert(d, n .. " registered"); eq(d.kind, "read", n)
    end
    local function call(n, a) local x = TL.Call(n, a); assert(x.ok, n .. ": " .. tostring(x.err)); return x.r end
    local r = call("farm.where", { item = 2589 })
    eq(r.place, "Defias Bandit")
    eq(call("farm.where", { item = 9999 }).place, nil)
    _G.TorporSimDB.farmLoot = { ["Great Goretusk"] = { k = 23, c = 0, i = {}, t = { avg = 11, n = 6 } } }
    local m = call("farm.mob", { name = "Great Goretusk" })
    eq(m.kills, 23); eq(m.kill_secs, 11)
    eq(call("farm.mob", { name = "Nobody" }).kills, 0)
    eq(call("tip.settings", {}).budget, 3)
    -- privacy: no alt names, locations, mail or ids in what John returns (results reach the server)
    ns.Tooltip.providers.alts = function() return { { "Alts: 37 (bank 20, mail 5) Secretalt", 1, 1, 1, 4 } } end
    ns.Tooltip.providers.ladder = function() return { { "LADDER", 1, 1, 1, 4 } } end
    ns.Tooltip.providers.id = function() return { { "Item ID 2589", 1, 1, 1, 4 } } end
    local all = table.concat(call("tip.item", { item = 2589 }).lines, "\n")
    for _, bad in ipairs({ "Secretalt", "mail", "Alts:", "LADDER", "Item ID" }) do assert(not all:find(bad, 1, true), "leaked " .. bad) end
    local lines = call("tip.item", { item = 2589 }).lines
    assert(type(lines) == "table" and #lines >= 1 and plain(lines[1]) == lines[1], "plain text lines")
end
return T
