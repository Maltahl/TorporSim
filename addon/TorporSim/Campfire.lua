-- TorporSim: camp planner, Legacy Points route, biome cheat sheet and consumable cost caps (F153). One section page folded into the guild
-- Levelling page (GuildTabs.lua shows CF.Page() when the player opens it from the route's first row); John reads the same numbers through
-- camp.* tools (F300). Pure logic over small tables; rows are plain specs for GuildTabs.
-- PENDING: the camp table (bonus per feature), the biome list, the Legacy Points cost per rank and priority, and the consumable list are not
-- parsed from the spec yet. Their tables are empty or marked below and every row built from them says "pending"; nothing here invents a
-- number. Open in-game checks are in docs/evidence/4.20/campfire-planner-legacy.md.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CF = {}
ns.Campfire = CF
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local floor, min, max = math.floor, math.min, math.max
CF.PENDING = true
CF.RANK_COST = 1 -- points per rank: PENDING (assumed 1 until the Legacy tree is read in game)
CF.POINTS_MAX, CF.CAP_MAX_GOLD = 999, 100000

-- the camp features the Forever camp system has (names from the buff-reminders spec); bonus = nil until the camp table is parsed
CF.FEATURES = {
    { name = "Tent", icon = "INV_Misc_Tent_01" }, { name = "Sharpening Wheel", icon = "INV_Stone_SharpeningStone_01" },
    { name = "First Aid Kit", icon = "INV_Misc_Bandage_15" }, { name = "Incense Candle", icon = "INV_Misc_Candle_01" },
    { name = "Banner", icon = "INV_BannerPVP_01" }, { name = "Fish Bowl", icon = "INV_Misc_Fish_02" },
    { name = "Lute", icon = "INV_Misc_Drum_02" }, { name = "Lodestone", icon = "INV_Misc_Rune_01" },
    { name = "Chair", icon = "INV_Misc_Bag_09" }, { name = "Mana Well", icon = "INV_Potion_76" },
    { name = "Salvager", icon = "INV_Misc_Gear_01" },
}
CF.BIOMES = {}   -- PENDING: { name =, zones =, camp =, note = }
CF.CONSUMES = {} -- PENDING: { id =, name =, qty = } per hour of play
-- legacy talent priority when the player has none of their own: PENDING (cooking output first is a placeholder, not advice from data)
CF.LEGACY_ORDER = { "chef", "overtime", "barter" }

local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function pendingRow(what) return { k = "step", name = L[what] .. " - " .. L["pending: data not parsed yet"], sub = "", val = "" } end

---------------------------------------------------------------- camp planner
function CF.CampRows()
    local rows = { { k = "sec", name = L["Camp planner"] } }
    for _, f in ipairs(CF.FEATURES) do
        rows[#rows + 1] = { k = "camp", name = f.name, icon = f.icon, sub = f.bonus or L["bonus pending"], val = "",
            tip = { f.name, f.bonus or L["The camp bonus table is pending."] } }
    end
    return rows
end

---------------------------------------------------------------- Legacy Points route
-- ranks {key -> rank} from Crafts (manual over detected); points = spendable points or nil; order = keys, best first
-- -> { steps = { { key, name, from, to, cost } }, spent, left, points }
function CF.LegacyRoute(ranks, points, order)
    local CB = ns.Crafts
    local out = { steps = {}, spent = 0, left = 0, points = nil }
    points = num(points)
    if not points or not CB then return out end
    points = max(0, floor(points))
    out.points, out.left = points, points
    local by = {}
    for _, t in ipairs(CB.TALENTS) do by[t.key] = t end
    ranks = type(ranks) == "table" and ranks or {}
    for _, key in ipairs(order or CF.LEGACY_ORDER) do
        local t = by[key]
        if t and out.left >= CF.RANK_COST then
            local from = max(0, min(t.max, floor(num(ranks[key]) or 0)))
            local to = min(t.max, from + floor(out.left / CF.RANK_COST))
            if to > from then
                local cost = (to - from) * CF.RANK_COST
                out.steps[#out.steps + 1] = { key = key, name = t.name, from = from, to = to, cost = cost }
                out.spent, out.left = out.spent + cost, out.left - cost
            end
        end
    end
    return out
end
-- player-set point count (the Legacy API is unconfirmed): clamped, junk leaves the value
function CF.SetPoints(n)
    n = num(n)
    if not n then return nil end
    n = max(0, min(CF.POINTS_MAX, floor(n)))
    cdb().legacyPoints = n
    return n
end
function CF.MyRoute()
    local c, CB = cdb(), ns.Crafts
    return CF.LegacyRoute(CB and CB.MyRanks and CB.MyRanks() or {}, c.legacyPoints)
end
function CF.LegacyRows()
    local rows = { { k = "sec", name = L["Legacy Points route"] } }
    local r = CF.MyRoute()
    if not r.points then
        rows[#rows + 1] = { k = "step", name = L["Tell John how many Legacy points you have to see your route"], sub = L["or /john: set legacy points"], val = "" }
        return rows
    end
    for i, s in ipairs(r.steps) do
        rows[#rows + 1] = { k = "step", name = s.name, icon = "INV_Misc_Book_09", sub = string.format("%.0f " .. L["points"], s.cost) .. (CF.PENDING and (" " .. L["(assumed 1 point/rank)"]) or ""), val = s.from .. " > " .. s.to }
    end
    if #r.steps == 0 then rows[#rows + 1] = { k = "step", name = L["Nothing to spend on: ranks full or no points left"], sub = "", val = "" } end
    rows[#rows + 1] = { k = "step", name = string.format("%.0f " .. L["points left of"] .. " %.0f", r.left, r.points), sub = L["cost per rank and order are pending"], val = "" }
    return rows
end

---------------------------------------------------------------- biome cheat sheet
function CF.BiomeRows()
    local rows = { { k = "sec", name = L["Biome cheat sheet"] } }
    for _, b in ipairs(CF.BIOMES) do
        rows[#rows + 1] = { k = "step", name = tostring(b.name), sub = tostring(b.zones or ""), val = tostring(b.camp or ""), tip = b.note and { b.name, b.note } or nil }
    end
    if #CF.BIOMES == 0 then rows[#rows + 1] = pendingRow("Biomes") end
    return rows
end

---------------------------------------------------------------- consumable cost caps
-- list { { id, name, price (copper each) | nil, qty } }, cap = copper | nil -> { rows = dearest first { id, name, cost|nil, qty, over }, total, over|nil, unpriced }
function CF.CostCap(list, cap)
    local out, total, unpriced = { rows = {}, total = 0, unpriced = 0 }, 0, 0
    cap = num(cap)
    for _, it in ipairs(type(list) == "table" and list or {}) do
        if type(it) == "table" then
            local p, q = num(it.price), max(0, min(1000, num(it.qty) or 1))
            local cost = p and p >= 0 and p * q or nil
            if not cost then unpriced = unpriced + 1 else total = total + cost end
            out.rows[#out.rows + 1] = { id = it.id, name = tostring(it.name or ""), cost = cost, qty = q }
        end
    end
    table.sort(out.rows, function(a, b) return (a.cost or -1) > (b.cost or -1) end)
    out.total, out.unpriced = total, unpriced
    local run = 0
    for _, r in ipairs(out.rows) do
        run = run + (r.cost or 0)
        r.over = cap and r.cost and run > cap and true or false
    end
    if cap then out.over = max(0, total - cap) end
    return out
end
-- gold in, copper stored: the per-hour spend cap; junk or negative leaves the value
function CF.SetCap(gold)
    gold = num(gold)
    if not gold or gold < 0 then return nil end
    local c = floor(min(CF.CAP_MAX_GOLD, gold) * 10000)
    cdb().consCap = c
    return c
end
function CF.ConsumeRows()
    local T = ns.Theme
    local cap = num(cdb().consCap)
    local rows = { { k = "sec", name = L["Consumable cost cap"] .. (cap and (": " .. (T and T.CoinShort and T.CoinShort(cap) or tostring(cap)) .. L[" an hour"]) or ": " .. L["none set"]) } }
    local list = {}
    for _, c in ipairs(CF.CONSUMES) do
        local price = ns.Market and ns.Market.Price and ns.Market.Price(c.id)
        list[#list + 1] = { id = c.id, name = c.name, qty = c.qty, price = price }
    end
    if #list == 0 then rows[#rows + 1] = pendingRow("Consumables"); return rows end
    local r = CF.CostCap(list, cap)
    for _, x in ipairs(r.rows) do
        rows[#rows + 1] = { k = "loot", itemId = x.id, name = x.name, done = false, sub = x.cost and (x.over and L["over the cap"] or "") or L["no price"],
            val = x.cost and (T and T.CoinShort and T.CoinShort(x.cost) or tostring(x.cost)) or "" }
    end
    rows[#rows + 1] = { k = "step", name = L["Total"], sub = r.over and r.over > 0 and (L["over the cap by"] .. " " .. (T and T.CoinShort and T.CoinShort(r.over) or r.over)) or "",
        val = T and T.CoinShort and T.CoinShort(r.total) or tostring(r.total) }
    return rows
end

---------------------------------------------------------------- the page (folded into glevel)
local SECTIONS = {
    { "Camp planner", function() return CF.CampRows() end },
    { "Legacy Points route", function() return CF.LegacyRows() end },
    { "Biome cheat sheet", function() return CF.BiomeRows() end },
    { "Consumable cost caps", function() return CF.ConsumeRows() end },
}
CF.state = { sec = 1, on = false }
-- the levelling page's first row opens the camp sections; this row list is what the page shows then
function CF.Page()
    local st = CF.state
    local s = SECTIONS[st.sec]
    local rows = { { k = "step", name = "< " .. L["Back to the levelling route"], sub = "", val = "", fn = function() st.on = false end } }
    for _, r in ipairs(s[2]()) do rows[#rows + 1] = r end
    return { head = L[s[1]] .. " (" .. string.format("%.0f/%.0f", st.sec, #SECTIONS) .. ") - " .. L["pending data marked"], sectionName = s[1], rows = rows,
        btns = { { L["Next section"], function() st.sec = st.sec % #SECTIONS + 1 end } } }
end
-- the entry row at the top of the levelling route
function CF.EntryRow()
    return { k = "step", name = L["Camp, Legacy Points, biomes, consumable caps"] .. " >", icon = "INV_Misc_Tent_01", sub = "", val = "",
        fn = function() CF.state.on = true end }
end

-- GuildData's level model -> the camp page while it is open, else the route with the entry row on top (the model itself is not changed)
function CF.Fold(m)
    if type(m) ~= "table" or m.msg then return m end
    if CF.state.on then return CF.Page() end
    local rows = { CF.EntryRow() }
    for _, r in ipairs(m.rows or {}) do rows[#rows + 1] = r end
    local out = {}
    for k, v in pairs(m) do out[k] = v end
    out.rows = rows
    return out
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("camp.features", { kind = "read", desc = "Camp features and their bonus (bonus is nil while the camp table is pending)",
        returns = "{ pending, features = { { name, bonus } } }", run = function()
            local f = {}
            for _, x in ipairs(CF.FEATURES) do f[#f + 1] = { name = x.name, bonus = x.bonus } end
            return { pending = CF.PENDING, features = f }
        end })
    Tools.Register("camp.legacy_route", { kind = "read", desc = "Where to spend your Legacy points (set them first with camp.set_legacy_points)",
        returns = "{ pending, points | nil, spent, left, steps = { { name, from, to, pending } } } (pending: cost per rank and order are placeholders)", run = function()
            local r = CF.MyRoute()
            local s = {}
            for _, x in ipairs(r.steps) do s[#s + 1] = { name = x.name, from = x.from, to = x.to, pending = CF.PENDING } end
            return { pending = CF.PENDING, points = r.points, spent = r.spent, left = r.left, steps = s }
        end })
    Tools.Register("camp.consume_cap", { kind = "read", desc = "Consumable cost per hour against your cap (copper)",
        returns = "{ pending, total | nil, cap | nil, over | nil, unpriced } (pending and no total while the consumable list is empty)", run = function()
            local list = {}
            for _, c in ipairs(CF.CONSUMES) do list[#list + 1] = { id = c.id, name = c.name, qty = c.qty, price = ns.Market and ns.Market.Price and ns.Market.Price(c.id) } end
            local r = CF.CostCap(list, cdb().consCap)
            local pending = #CF.CONSUMES == 0
            if pending then return { pending = true, cap = num(cdb().consCap), unpriced = 0 } end
            return { pending = false, total = r.total, cap = num(cdb().consCap), over = r.over, unpriced = r.unpriced }
        end })
    Tools.Register("camp.set_legacy_points", { kind = "action", desc = "Remember how many Legacy points you can spend",
        args = { n = { type = "number", req = true, min = 0, max = CF.POINTS_MAX } }, run = function(a) return CF.SetPoints(a.n) ~= nil end })
    Tools.Register("camp.set_cap", { kind = "action", desc = "Set your consumable spend cap per hour, in gold",
        args = { gold = { type = "number", req = true, min = 0, max = CF.CAP_MAX_GOLD } }, run = function(a) return CF.SetCap(a.gold) ~= nil end })
end

return CF
