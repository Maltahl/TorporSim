-- TorporSim: Crafts > Disenchant (owner 2026-12-09, layout ideas after another addon's Disenchanting screen; no code, text or art
-- taken). Three tabs: On the AH (items worth more disenchanted than their buyout), In My Bags (sell or disenchant), Source a Material
-- (which items break into a dust, essence or shard, cheapest first); the right panel shows what the picked item breaks into.
-- What disenchanting gives: OneForAll's Data/Disenchant.lua (Smoergi, GPL-3.0-or-later; its own estimate from the well-known Classic
-- chances: green armor mostly dust, green weapons mostly essence, sometimes a shard; blue a shard; purple shards or a Nexus Crystal),
-- data only, rewritten here. The item-level brackets agree with the Forever client's ItemDisenchantLoot (wago.tools, build
-- 1.60.1.71309), whose SkillRequired is 0 everywhere: any enchanter can disenchant any of them. No "Salvager" price: Forever's
-- Arcane Salvager (an Enchanting camp item) says "more efficient disenchanting" without numbers, so it is not priced.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local D = {}
ns.Disenchant = D

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local floor, min, max = math.floor, math.min, math.max
D.SPELL = 13262 -- Disenchant
D.MIN_ILVL = 5  -- ItemDisenchantLoot's lowest bracket

---------------------------------------------------------------- the table (data)
-- D.TABLE[quality] = {{top item level, armor = parts, weapon = parts (nil: as armor)}}; parts = {{item, chance, min, max}}
local DUST = { 10940, 10940, 10940, 11083, 11083, 11137, 11137, 11176, 11176, 16204, 16204 }
local ESS = { 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203, 16203 }
local SHARD = { false, 10978, 10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 14344 }
local DMIN = { 1, 2, 4, 1, 2, 1, 2, 1, 2, 1, 2 }
local DMAX = { 2, 3, 6, 2, 5, 2, 5, 2, 5, 2, 5 }
local EMIN = { 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 2 }
local EMAX = { 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 3 }
local TOP = { 15, 20, 25, 30, 35, 40, 45, 50, 55, 60, 999 }
local green = {}
for i, top in ipairs(TOP) do
    local s = SHARD[i]
    local d, e = s and 0.75 or 0.8, 0.2
    local armor = { { DUST[i], d, DMIN[i], DMAX[i] }, { ESS[i], e, EMIN[i], EMAX[i] } }
    local weapon = { { DUST[i], e, DMIN[i], DMAX[i] }, { ESS[i], d, EMIN[i], EMAX[i] } }
    if s then armor[3] = { s, 0.05, 1, 1 }; weapon[3] = { s, 0.05, 1, 1 } end
    green[i] = { top, armor = armor, weapon = weapon }
end
D.TABLE = {
    [2] = green,
    [3] = { { 25, armor = { { 10978, 1, 1, 1 } } }, { 30, armor = { { 11084, 1, 1, 1 } } }, { 35, armor = { { 11138, 1, 1, 1 } } },
        { 40, armor = { { 11139, 1, 1, 1 } } }, { 45, armor = { { 11177, 1, 1, 1 } } }, { 50, armor = { { 11178, 1, 1, 1 } } },
        { 55, armor = { { 14343, 1, 1, 1 } } }, { 999, armor = { { 14344, 0.995, 1, 1 }, { 20725, 0.005, 1, 1 } } } },
    [4] = { { 45, armor = { { 11177, 1, 2, 4 } } }, { 50, armor = { { 11178, 1, 2, 4 } } }, { 55, armor = { { 14344, 1, 2, 4 } } },
        { 60, armor = { { 20725, 1, 1, 1 } } }, { 999, armor = { { 20725, 1, 1, 2 } } } },
}
-- the materials, with names for before the game has loaded them
D.NAMES = { [10940] = "Strange Dust", [11083] = "Soul Dust", [11137] = "Vision Dust", [11176] = "Dream Dust", [16204] = "Illusion Dust",
    [10938] = "Lesser Magic Essence", [10939] = "Greater Magic Essence", [10998] = "Lesser Astral Essence", [11082] = "Greater Astral Essence",
    [11134] = "Lesser Mystic Essence", [11135] = "Greater Mystic Essence", [11174] = "Lesser Nether Essence", [11175] = "Greater Nether Essence",
    [16202] = "Lesser Eternal Essence", [16203] = "Greater Eternal Essence", [10978] = "Small Glimmering Shard", [11084] = "Large Glimmering Shard",
    [11138] = "Small Glowing Shard", [11139] = "Large Glowing Shard", [11177] = "Small Radiant Shard", [11178] = "Large Radiant Shard",
    [14343] = "Small Brilliant Shard", [14344] = "Large Brilliant Shard", [20725] = "Nexus Crystal",
    [274030] = "Malleable Essence of Nature" } -- Forever; pre-Dec-14 crafted raid DE, filtered below (D.CraftRaid)
D.MATS = {}
for id in pairs(D.NAMES) do D.MATS[id] = true end
D.MAT_ORDER = { 10940, 11083, 11137, 11176, 16204, 10938, 10939, 10998, 11082, 11134, 11135, 11174, 11175, 16202, 16203,
    10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725, 274030 }

---------------------------------------------------------------- the sums (pure)
-- what an item breaks into: ilvl, quality (2 green, 3 blue, 4 purple), classID (2 weapon, 4 armor) -> parts | nil
function D.TableParts(ilvl, quality, classID)
    ilvl, quality, classID = num(ilvl), num(quality), num(classID)
    local t = quality and D.TABLE[quality]
    if not (t and ilvl and ilvl >= D.MIN_ILVL and (classID == 2 or classID == 4)) then return nil end
    for _, b in ipairs(t) do if ilvl <= b[1] then return classID == 2 and b.weapon or b.armor end end
end
-- what an item breaks into: the table, or once my own band has D.OBSERVED_N results what came out (F391, D.Parts)
function D.Breaks(ilvl, quality, classID) return (D.Parts(ilvl, quality, classID)) end
-- expected copper from parts at price(id) (each); nil when no part has a price. -> value, partly (some part unpriced)
function D.Value(parts, price)
    if not parts then return nil end
    local v, any, partly = 0, false, false
    for _, p in ipairs(parts) do
        local each = price and num(price(p[1]))
        if each then v = v + p[2] * (p[3] + p[4]) / 2 * each; any = true else partly = true end
    end
    return any and floor(v + 0.5) or nil, partly
end
-- expected count of one material from parts
function D.Expect(parts, mat)
    local n = 0
    for _, p in ipairs(parts or {}) do if p[1] == mat then n = n + p[2] * (p[3] + p[4]) / 2 end end
    return n
end
-- an item's {ilvl, quality, classID} from the client (GetItemInfo: quality 3rd, item level 4th, classID 12th)
function D.Info(id)
    local G = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local ok, n, _, q, il, _, _, _, _, _, _, _, cls = pcall(G or error, id)
    if not ok or not n then return nil end
    return { name = n, quality = num(q), ilvl = num(il), class = num(cls) }
end
-- the disenchant value of an item by id (Crafts' Disenchant column)
function D.ItemValue(id, price)
    local i = D.Info(id)
    return i and (D.Value(D.Breaks(i.ilvl, i.quality, i.class), price))
end
-- the least any one disenchant gives: the cheapest outcome at its minimum count (nil when an outcome has no price)
function D.MinValue(parts, price)
    if parts and parts.observed then return nil end -- an average of my results is no guarantee (F391)
    local least
    for _, p in ipairs(parts or {}) do
        local each = price and num(price(p[1]))
        if not each then return nil end
        local v = p[3] * each
        if not least or v < least then least = v end
    end
    return least and floor(least + 0.5) or nil
end
-- never disenchant (F286): the player's list (TorporSimDB.de.never[id]); kept out of deals, bags and Level Up
local function deDB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    d.de = type(d.de) == "table" and d.de or {}
    d.de.never = type(d.de.never) == "table" and d.de.never or {}
    return d.de
end
function D.Never(id) return deDB().never[tonumber(id) or 0] == true end
D.neverRev = 0 -- bumped on every change, so the deals job is redone
function D.SetNever(id, on) id = tonumber(id); if id then deDB().never[id] = on and true or nil; D.neverRev = D.neverRev + 1 end end

---------------------------------------------------------------- own outcomes (F391)
-- TorporSimDB.de.plain / .salv[band] = {n, out = {[material] = total}}: my own disenchants per quality, item-level band and
-- armor/weapon; results under the Salvager buff are kept apart. bought = newest 500 {t, id, paid, q, res = {[material] = n}}.
D.OBSERVED_N = 10   -- results in a band before the table gives way to what came out
D.CAST_WINDOW = 3   -- seconds from the cast to the loot window
D.BOUGHT_MAX = 500
D.SALV_NAME = "Salvager" -- the Arcane Salvager buff, found by name once, its spell id cached
local function dbx()
    local d = deDB()
    for _, k in ipairs({ "plain", "salv", "mark" }) do if type(d[k]) ~= "table" then d[k] = {} end end
    if type(d.bought) ~= "table" then d.bought = {} end
    return d
end
local function nowT() return num(pc(_G.time)) or os.time() end
-- "q2:a:16-20": quality, a armor / w weapon, the table's item-level bracket (an open one is "56+")
function D.OutBand(quality, ilvl, classID)
    quality, ilvl, classID = num(quality), num(ilvl), num(classID)
    local t = quality and D.TABLE[quality]
    if not (t and ilvl and ilvl >= D.MIN_ILVL and (classID == 2 or classID == 4)) then return nil end
    local lo = D.MIN_ILVL
    for _, b in ipairs(t) do
        if ilvl <= b[1] then
            return string.format("q%d:%s:%s", quality, classID == 2 and "w" or "a", b[1] >= 999 and (lo .. "+") or (lo .. "-" .. b[1]))
        end
        lo = b[1] + 1
    end
end
function D.PriceBy() return dbx().priceBy == "salv" and "salv" or "plain" end
function D.SetPriceBy(by) dbx().priceBy = by == "salv" and "salv" or "plain"; D.neverRev = D.neverRev + 1 end
-- the observed outcome of a band as parts {material, 1, average, average}, or nil under D.OBSERVED_N results. -> parts, n
function D.Observed(key, salv)
    local r = key and dbx()[salv and "salv" or "plain"][key]
    if not (r and (r.n or 0) >= D.OBSERVED_N and type(r.out) == "table") then return nil, r and r.n or 0 end
    local parts = {}
    for _, id in ipairs(D.MAT_ORDER) do
        local q = num(r.out[id])
        if q and q > 0 then parts[#parts + 1] = { id, 1, q / r.n, q / r.n } end
    end
    if #parts == 0 then return nil, r.n end
    parts.observed = true
    return parts, r.n
end
-- what an item breaks into, with where it comes from: "salv" (my Salvager results, when priced by them), "plain" (my results)
-- or "table" (the estimate). -> parts, source
-- Dec 11-12 hotfix: crafted raid items (Artisan's Tier, LimitCategory 708) no longer grant a Malleable Essence of
-- Nature (274030), so it is filtered out even when an observed band still lists it from before the hotfix.
D.CRAFT_RAID_LIMIT = 708
function D.CraftRaid(info)
    info = type(info) == "table" and info or nil
    return info ~= nil and num(info.limit) == D.CRAFT_RAID_LIMIT
end
local function dropMalleable(parts)
    if not parts then return nil end
    local out = {}
    for _, p in ipairs(parts) do if p[1] ~= 274030 then out[#out + 1] = p end end
    if parts.observed then out.observed = true end
    return out
end
function D.Parts(ilvl, quality, classID, by, craftedRaid)
    local t = D.TableParts(ilvl, quality, classID)
    if not t then return nil end
    local key = D.OutBand(quality, ilvl, classID)
    by = by or D.PriceBy()
    local p
    if by == "salv" then p = D.Observed(key, true); if p then return craftedRaid and dropMalleable(p) or p, "salv" end end
    p = D.Observed(key, false)
    if p then return craftedRaid and dropMalleable(p) or p, "plain" end
    return craftedRaid and dropMalleable(t) or t, "table"
end
-- Pre-Dec-14 hold: the three new raids (Barrow Deeps 10p, Hyjal Summit 20p, Onyxia's Lair 40p) carry BoP drops whose
-- value changes with the Monday Dec 14 loot rework, so Disenchant/Sell/Butler badge them until the scan diff lands.
D.HOLD_RAIDS = { ["The Barrow Deeps"] = true, ["Hyjal Summit"] = true, ["Onyxia's Lair"] = true }
function D.HoldUntil() return (_G.HoldTime or os.time)({ year = 2026, month = 12, day = 14, hour = 0, min = 0 }) end
function D.HoldBadge(inst, now)
    inst = inst and tostring(inst) or nil
    now = num(now) or os.time()
    if inst and D.HOLD_RAIDS[inst] and now < D.HoldUntil() then return "Hold Raid Drops Until Dec 14 Rework" end
    return nil
end
local function materials(results)
    local out, any = {}, false
    for id, q in pairs(results or {}) do
        id, q = num(id), num(q)
        if id and q and q > 0 and D.MATS[id] then out[id] = q; any = true end
    end
    return any and out or nil
end
-- one disenchant's results {[material] = qty} for info {id, ilvl, quality, class} -> the band key | nil
function D.Record(info, results, salv, t)
    info = info or {}
    local key, res = D.OutBand(info.quality, info.ilvl, info.class), materials(results)
    if not (key and res) then return nil end
    local d = dbx()
    local set = d[salv and "salv" or "plain"]
    local r = set[key]
    if type(r) ~= "table" then r = { n = 0, out = {} }; set[key] = r end
    r.n = r.n + 1
    for id, q in pairs(res) do r.out[id] = (r.out[id] or 0) + q end
    D.neverRev = D.neverRev + 1
    local id = num(info.id)
    if id then
        for _, b in ipairs(d.bought) do if b.id == id and not b.res then b.res = res; break end end
    end
    return key
end
-- Arcane Salvager buff up? manual "on"/"off" wins ("auto" clears it); else the aura found by name once, then its spell id
function D.SetSalvager(mode)
    local d = dbx()
    if mode == "on" then d.manualSalv = true elseif mode == "off" then d.manualSalv = false else d.manualSalv = nil end
end
function D.IsSalvager()
    local d = dbx()
    if d.manualSalv ~= nil then return d.manualSalv end
    local U = _G.C_UnitAuras
    if type(U) ~= "table" then return false end
    if d.salvSpell then return pc(U.GetPlayerAuraBySpellID, d.salvSpell) ~= nil end
    for i = 1, 40 do
        local a = pc(U.GetAuraDataByIndex, "player", i, "HELPFUL")
        if type(a) ~= "table" then break end
        if type(a.name) == "string" and a.name:find(D.SALV_NAME, 1, true) and num(a.spellId) then d.salvSpell = num(a.spellId); return true end
    end
    return false
end
-- the player cast Disenchant on item {id, ilvl, quality, class}; the loot must open within CAST_WINDOW seconds
function D.NoteCast(item, t) D.pending = { item = item, t = t or nowT() } end
function D.CastFailed() D.pending = nil end
function D.CastDone(t) if D.pending then D.pending.t = t or nowT() end end
-- loot slots {{link, qty}} -> true when they were my disenchant's results (recorded)
function D.OnLoot(slots, t)
    local p = D.pending
    t = t or nowT()
    if not (p and type(slots) == "table" and t >= p.t and t - p.t <= D.CAST_WINDOW) then return false end
    local res = {}
    for _, s in ipairs(slots) do
        local id = type(s.link) == "string" and num(s.link:match("item:(%d+)"))
        if id and D.MATS[id] then res[id] = (res[id] or 0) + (num(s.qty) or 1) end
    end
    if not next(res) then return false end
    D.pending = nil
    return D.Record(p.item, res, D.IsSalvager(), t) ~= nil
end
-- items bought to disenchant (Buy one on a deal marks the item); the buy keeps its cost, the next disenchant of it its result
D.MARK_MAX = 300
D.MARK_TTL = 3600 -- a mark lasts an hour: the buy it was made for comes soon after, or not at all
function D.MarkBuy(id)
    id = num(id)
    if not id then return end
    local m = dbx().mark
    local e = type(m[id]) == "table" and m[id] or { n = 0 }
    D.markSeq = (D.markSeq or 0) + 1
    e.n = e.n + 1; e.t = nowT(); e.seq = D.markSeq; m[id] = e
    local n = 0
    for _ in pairs(m) do n = n + 1 end
    while n > D.MARK_MAX do
        local oldest, os_
        for k, v in pairs(m) do if not os_ or (v.seq or 0) < os_ then oldest, os_ = k, v.seq or 0 end end
        m[oldest] = nil; n = n - 1
    end
end
function D.OnBought(id, paid, q, t)
    id = num(id)
    local d = dbx()
    local mk = id and d.mark[id]
    if type(mk) ~= "table" then d.mark[id or 0] = nil; return false end
    if nowT() - (mk.t or 0) > D.MARK_TTL or (mk.n or 0) < 1 then d.mark[id] = nil; return false end
    mk.n = mk.n - 1
    if mk.n < 1 then d.mark[id] = nil end -- used up by this buy
    d.bought[#d.bought + 1] = { t = t or nowT(), id = id, paid = num(paid) or 0, q = num(q) or 1 }
    while #d.bought > D.BOUGHT_MAX do table.remove(d.bought, 1) end
    return true
end
-- bought-and-broken profit: today / 7 / 30 days / all -> {bought, broken, paid, value, profit} each (broken ones only count in
-- paid, value and profit; value is the results at price(id), unpriced ones left out)
function D.Pnl(at, price)
    at = at or nowT()
    local lt = (_G.date or os.date)("*t", at)
    local mid = at - ((lt and (lt.hour * 3600 + lt.min * 60 + lt.sec)) or 0)
    local from = { today = mid, d7 = at - 7 * 86400, d30 = at - 30 * 86400, all = -math.huge }
    local out = {}
    for k in pairs(from) do out[k] = { bought = 0, broken = 0, paid = 0, value = 0, profit = 0 } end
    for _, b in ipairs(dbx().bought) do
        local v = 0
        if b.res then for id, q in pairs(b.res) do local each = price and num(price(id)); if each then v = v + q * each end end end
        for k, f in pairs(from) do
            if b.t >= f then
                local o = out[k]
                o.bought = o.bought + 1
                if b.res then o.broken = o.broken + 1; o.paid = o.paid + b.paid; o.value = o.value + v; o.profit = o.profit + v - b.paid end
            end
        end
    end
    return out
end
-- per band: {key, n, salvN, observed} (the bands I have results in), by key
function D.Outcomes()
    local d, out, seen = dbx(), {}, {}
    for _, set in ipairs({ "plain", "salv" }) do
        for k in pairs(d[set]) do
            if not seen[k] then
                seen[k] = true
                local a, b = d.plain[k], d.salv[k]
                out[#out + 1] = { key = k, n = a and a.n or 0, salvN = b and b.n or 0, observed = (a and a.n or 0) >= D.OBSERVED_N }
            end
        end
    end
    table.sort(out, function(x, y) return x.key < y.key end)
    return out
end
-- events: the cast (target = the item), its end, the loot window
function D.Hooks()
    if D.hooked or not _G.CreateFrame then return end
    local ok, ev = pcall(_G.CreateFrame, "Frame")
    if not (ok and ev and ev.RegisterEvent) then return end
    D.hooked = true
    for _, e in ipairs({ "UNIT_SPELLCAST_SENT", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_FAILED", "LOOT_OPENED" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", function(_, e, a1, a2, a3, a4)
        pcall(function()
            if e == "UNIT_SPELLCAST_SENT" and a1 == "player" and a4 == D.SPELL then
                local G = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
                local name, link = pc(G, a2)
                local i = name and D.Info(a2)
                local id = type(link) == "string" and num(link:match("item:(%d+)"))
                if i and id then i.id = id; D.NoteCast(i) end
            elseif e == "UNIT_SPELLCAST_SUCCEEDED" and a1 == "player" and a3 == D.SPELL then D.CastDone()
            elseif (e == "UNIT_SPELLCAST_INTERRUPTED" or e == "UNIT_SPELLCAST_FAILED") and a1 == "player" and a3 == D.SPELL then D.CastFailed()
            elseif e == "LOOT_OPENED" and D.pending then
                local n, slots = num(pc(_G.GetNumLootItems)) or 0, {}
                for i = 1, n do
                    local link = pc(_G.GetLootSlotLink, i)
                    local _, _, qty = pc(_G.GetLootSlotInfo, i)
                    slots[#slots + 1] = { link = link, qty = qty }
                end
                D.OnLoot(slots)
            end
        end)
    end)
end
D.Hooks()

-- Level Up: disenchant's own skill-up bands (client SkillLineAbility row 7316, skill line 333, spell 13262, build 1.60.1.71309:
-- min 1, yellow 20, grey 60); the same for every item
D.BANDS = { yellow = 20, grey = 60 }
function D.Band(skill)
    skill = num(skill) or 0
    if skill < D.BANDS.yellow then return "guaranteed" end
    if skill < 40 then return "likely" end
    if skill < D.BANDS.grey then return "unlikely" end
    return nil
end
-- the cheapest items to raise Enchanting by disenchanting: lowest outlay (buy - expected value, at least 0), then buy; top 10.
-- items as D.Deals'. -> rows {id, buy, de, outlay, band, parts}
function D.LevelUp(items, skill, price, never)
    local band = D.Band(skill)
    if not band then return {} end
    local out = {}
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        local buy = num(it.buy)
        if parts and buy and buy > 0 and not (never and never(it.id)) then
            local de, partly = D.Value(parts, price)
            local ev = (not partly and de) or 0
            out[#out + 1] = { id = it.id, buy = buy, de = de, outlay = max(0, buy - ev), band = band, parts = parts, age = it.age }
        end
    end
    table.sort(out, function(a, b)
        if a.outlay ~= b.outlay then return a.outlay < b.outlay end
        if a.buy ~= b.buy then return a.buy < b.buy end
        return a.id < b.id
    end)
    for k = #out, 11, -1 do out[k] = nil end
    return out
end
-- the deal search as a job over the last scan: D.JOB_STEP items a step from a cursor that survives closing the AH (paused); a new scan
-- (another scan time) starts over. RunJob -> true when done; job.rows grows as it goes (D.Deals rows, not sorted until done)
D.JOB_STEP = 50
function D.NewJob(items, at) return { items = items, at = at, cursor = 0, rows = {}, done = false } end
function D.JobFor(job, items, at) if job and job.at == at then return job end return D.NewJob(items, at) end
function D.RunJob(job, o)
    if job.done then return true end
    if job.paused then return false end
    local last = min(#job.items, job.cursor + D.JOB_STEP)
    local part = {}
    for k = job.cursor + 1, last do part[#part + 1] = job.items[k] end
    local rows = D.Deals(part, o)
    for _, r in ipairs(rows) do job.rows[#job.rows + 1] = r end
    job.cursor = last
    if last >= #job.items then
        job.done = true
        table.sort(job.rows, function(a, b) if a.profit ~= b.profit then return a.profit > b.profit end return a.id < b.id end)
    end
    return job.done
end
-- Buy (one per click, spec naowh-disenchant-deals): the deal goes on the shopping list as one, never above the deal's price; the
-- Shopping page buys it with its own two-click flow
function D.BuyDeal(row)
    local S = ns.Shop
    if not (S and S.AddItem and row and row.id) then return nil end
    local old
    for _, x in ipairs(S.Lines and S.Lines() or {}) do if x.id == row.id and x.src == "manual" and x["for"] == nil then old = x end end
    local l = S.AddItem(row.id, 1, "manual", L["Disenchant deal"])
    if not l then return nil end
    D.MarkBuy(row.id)
    -- a line of deals takes the dearest deal clicked; a line the player made keeps their cap when it is lower
    if old and not old.deal then l.max = l.max and math.min(l.max, row.buy) or row.buy
    else l.max = math.max(l.max or 0, row.buy); l.deal = true end
    return l
end
-- Auction House deals. items {{id, buy (one, buyout), info = {ilvl, quality, class}, age}}; o = {price, minProfit, minMargin, mins
-- (Only deals over my minimums), can (Only ones I can disenchant), knows}. -> rows {id, buy, de, profit, margin, age, parts} by
-- profit, high first; totals {n, profit, buy}
function D.Deals(items, o)
    o = o or {}
    local out, tot = {}, { n = 0, profit = 0, buy = 0 }
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        local de, partly = nil, true
        if parts then de, partly = D.Value(parts, o.price) end
        local buy = num(it.buy)
        -- a material without a price: no deal (never a partial value)
        if de and not partly and buy and buy > 0 and de > buy and (not o.can or o.knows) and not (o.never and o.never(it.id)) then
            local profit = de - buy
            local margin = profit / buy
            local least = D.MinValue(parts, o.price)
            local sure = least ~= nil and least > buy
            if (not o.mins or (profit >= (num(o.minProfit) or 0) and margin >= (num(o.minMargin) or 0))) and (not o.sure or sure) then
                out[#out + 1] = { id = it.id, buy = buy, de = de, profit = profit, margin = margin, age = it.age, parts = parts, sure = sure }
                tot.n = tot.n + 1; tot.profit = tot.profit + profit; tot.buy = tot.buy + buy
            end
        end
    end
    table.sort(out, function(a, b) if a.profit ~= b.profit then return a.profit > b.profit end return a.id < b.id end)
    return out, tot
end
-- In My Bags: {{id, n, info}} -> rows {id, have, sells (AH after the cut, else the vendor), de, diff (de - sells)}; o = {price, sellOf(id),
-- pays (only where disenchanting pays more)}
function D.Bags(items, o)
    o = o or {}
    local out = {}
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        if parts and not (o.never and o.never(it.id)) then
            local de = D.Value(parts, o.price)
            local sells = o.sellOf and num(o.sellOf(it.id)) or nil
            local diff = de and (de - (sells or 0)) or nil
            if not o.pays or (diff and diff > 0) then
                out[#out + 1] = { id = it.id, have = it.n or 1, de = de, sells = sells, diff = diff, parts = parts, bag = it.bag, slot = it.slot }
            end
        end
    end
    table.sort(out, function(a, b)
        if (a.diff == nil) ~= (b.diff == nil) then return a.diff ~= nil end
        if a.diff and a.diff ~= b.diff then return a.diff > b.diff end
        return a.id < b.id
    end)
    return out
end
-- Source a Material: items on the AH that break into mat, cheapest per expected one first. -> rows {id, buy, per, expect, parts}
function D.Find(mat, items)
    local out = {}
    for _, it in ipairs(items) do
        local i = it.info or {}
        local parts = D.Breaks(i.ilvl, i.quality, i.class)
        local e = D.Expect(parts, mat)
        local buy = num(it.buy)
        if e > 0 and buy and buy > 0 then out[#out + 1] = { id = it.id, buy = buy, expect = e, per = floor(buy / e + 0.5), parts = parts, age = it.age } end
    end
    table.sort(out, function(a, b) if a.per ~= b.per then return a.per < b.per end return a.id < b.id end)
    return out
end
function D.Knows() return (pc(_G.IsPlayerSpell, D.SPELL) or pc(_G.IsSpellKnown, D.SPELL)) and true or false end

---------------------------------------------------------------- F393: the disenchanter and the bucket
-- One disenchanter per account (TorporSimDB.john.disenchanter = "Name-Realm", a plain string, local only: never uploaded, never in an
-- export). Butler.lua reads D.Route() once per pass and turns it into facts; the rules there decide (greens and blues worth breaking go to
-- the bucket on the disenchanter, to a letter to it from other characters). Nothing here casts: "Disenchant next" only picks the next stack
-- and shows it on the Disenchant page, where the one secure button casts on the player's click (a protected cast, one click each).
local function johnDB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.john) ~= "table" then d.john = {} end
    return d.john
end
local function dirty() local B = ns.Butler; if B and B.Dirty then B.Dirty("ctx") end end
local function myNames()
    local n = pc(_G.UnitName, "player")
    local r = pc(_G.GetRealmName) or (ns.RealmName and pc(ns.RealmName)) or "?"
    return type(n) == "string" and n or nil, type(r) == "string" and r or "?"
end
function D.Disenchanter() local v = johnDB().disenchanter; return type(v) == "string" and v ~= "" and v or nil end
-- name "Cy" or "Cy-Realm" (empty clears) -> true | false (not text or over 60 characters)
function D.SetDisenchanter(name)
    if name == nil or name == "" then johnDB().disenchanter = nil; dirty(); return true end
    if type(name) ~= "string" then return false end
    name = name:gsub("^%s+", ""):gsub("%s+$", "")
    if #name < 2 or #name > 60 or name:find("[%c|]") then return false end
    if not name:find("-", 1, true) then local _, r = myNames(); name = name .. "-" .. r end
    johnDB().disenchanter = name; dirty()
    return true
end
function D.SkillOn() return johnDB().deSkill ~= false end
function D.SetSkill(on) johnDB().deSkill = on and true or false; dirty() end
-- is "Name-Realm" this character? Both name forms count ("First" and "First Surname"), the realm must match
local function sameChar(who)
    local n, r = myNames()
    if not (n and type(who) == "string") then return false end
    local wn, wr = who:match("^(.-)%-([^%-]*)$")
    wn, wr = (wn or who):lower(), (wr or r):lower()
    if wr ~= r:lower() then return false end
    local mine = n:lower()
    local function first(x) return x:match("^%S+") or x end
    -- a stored full name ("First Surname") and my own full name must both match; with only one side a full name, the first names do
    if wn:find("%s") and mine:find("%s") then return wn == mine end
    return first(wn) == first(mine)
end
D.sameChar = sameChar
-- bought to disenchant (F391 marks): a live, unused mark for this item id
function D.Marked(id)
    local m = dbx().mark[num(id) or 0]
    return type(m) == "table" and (m.n or 0) >= 1 and nowT() - (m.t or 0) <= D.MARK_TTL
end
-- the routing facts for this pass -> { set, me, to, knows, skill, skillOn }
-- set: a disenchanter is chosen; me: it is this character; to: its name when it is another one; knows: this one can cast Disenchant;
-- skill: this character's Enchanting skill (nil: not learned)
function D.Route()
    local who = D.Disenchanter()
    local me = who and sameChar(who) or false
    local skill
    local CP = ns.Compat
    for _, p in ipairs(CP and CP.Professions and CP.Professions() or {}) do if p.name == "Enchanting" then skill = num(p.rank) end end
    return { set = who ~= nil, me = me, to = (who and not me) and who or nil, knows = D.Knows(), skill = skill, skillOn = D.SkillOn() }
end
-- the next stack to break: the first of the bucket (bag, slot, id) that is not locked and not on the never list
function D.NextTarget(bucket, never)
    for _, it in ipairs(bucket or {}) do
        if not it.locked and not (never and never[it.id]) and not D.Never(it.id) then return it end
    end
end
-- "Disenchant next": pick the next stack and show it on the Disenchant page (My Bags). It never casts: the page's secure button does,
-- on the player's click, one per click. Not in combat. -> the pick | nil
function D.PrepareNext(bucket)
    if pc(_G.InCombatLockdown) then return nil end
    local pick = D.NextTarget(bucket)
    if not pick then return nil end
    D.picked = { id = pick.id, bag = pick.bag, slot = pick.slot }
    local c = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB
    if c then c.craftSort = type(c.craftSort) == "table" and c.craftSort or {}; c.craftSort.tab = "de" end
    local UI = ns.UI
    if UI and UI.Open then pcall(UI.Open, "crafts") end
    return D.picked
end

---------------------------------------------------------------- client side
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function coin(c) local M = ns.Market; return c and M and M.CoinShort and M.CoinShort(floor(c + 0.5)) or (c and tostring(floor(c)) .. "c") or "-" end
local function nameOf(id) local M = ns.Market; return (M and M.Info and (M.Info(id))) or D.NAMES[id] or ("#" .. id) end
local function iconOf(id) local CP = ns.Compat; return CP and CP.ItemIcon and CP.ItemIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark" end
local function ahKey() local A = ns.AH; return (A and A.open and A.openKey) or (A and A.Mine and pc(A.Mine)) or "Alliance" end
-- the AH scan's items with what GetItemInfo knows (uncached items are left out until the game has them)
local function scanItems(key)
    local A = ns.AH
    local st = A and A.Latest and pc(A.Latest, key)
    local out = {}
    if type(st) ~= "table" or type(st.items) ~= "table" then return out, nil end
    local now = num(pc(_G.time)) or 0
    local age = num(st.at) and max(0, now - st.at) or nil
    for id, e in pairs(st.items) do
        local buy = type(e) == "table" and num(e.min)
        if buy then
            local i = D.Info(id)
            if i and (i.class == 2 or i.class == 4) and (i.quality or 0) >= 2 then out[#out + 1] = { id = id, buy = buy, info = i, age = age } end
        end
    end
    return out, st.at
end
local function bagItems()
    local CP, out = ns.Compat, {}
    if not CP then return out end
    for _, b in ipairs(ns.BagIDs()) do
        for s = 1, tonumber(CP.BagSlots(b)) or 0 do
            local link = CP.BagLink(b, s)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            local i = id and D.Info(id)
            if i then out[#out + 1] = { id = id, n = tonumber(CP.BagCount(b, s)) or 1, info = i, bag = b, slot = s } end
        end
    end
    return out
end

D.TABS = { { "ah", "On the AH" }, { "bags", "In My Bags" }, { "find", "Source a Material" } }
D.COLS = { ah = { { "age", "Age", 40 }, { "buy", "Buy", 52 }, { "de", "Disenchant", 60 }, { "margin", "Margin", 48 }, { "profit", "Profit", 56 } },
    bags = { { "have", "Have", 36 }, { "sells", "Sells", 52 }, { "de", "Disenchant", 60 }, { "diff", "Difference", 60 } },
    find = { { "buy", "Buy", 52 }, { "expect", "Gives", 44 }, { "per", "Each", 56 } },
    level = { { "buy", "Buy", 52 }, { "de", "Disenchant", 60 }, { "outlay", "Outlay", 56 } } }
function D.Build(parent)
    local Th, P, CB = ns.Theme, ns.Panels, ns.Crafts
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local c = cdb()
    c.deMin = type(c.deMin) == "table" and c.deMin or { profit = 1000, margin = 0.1 }
    local S = { tab = "ah", mode = "profit", mins = false, can = false, pays = true, sure = false, mat = 10940, rows = {} }
    f.S = S
    local LW = 470
    local x = 4
    local tabs = {}
    for _, t in ipairs(D.TABS) do
        local b = Th.Button(f, L[t[2]], 104, function() S.tab = t[1]; S.sel = nil; f:Refresh() end, false, 20)
        b:SetPoint("TOPLEFT", x, -2); x = x + 107; b.key = t[1]; tabs[#tabs + 1] = b
    end
    local function toggle(label, key, tip, x2)
        local b = Th.Button(f, "", 10, nil, false, 18)
        local function paint() b:SetText((S[key] and "|cff4CC26A[x]|r " or "[ ] ") .. L[label]); local fs = b:GetFontString(); b:SetWidth(math.floor((tonumber(fs and fs:GetStringWidth()) or (#label * 6 + 24)) + 12)) end
        b:SetScript("OnClick", function() S[key] = not S[key]; paint(); f:Refresh() end)
        b:SetPoint("TOPLEFT", x2, -26); b.tip = L[tip]; paint()
        return b
    end
    local tMins = toggle("Only deals over my minimums", "mins", "Profit and margin at least your minimums (below)", 4)
    local tCan = toggle("Only ones I can disenchant", "can", "Only when this character knows Disenchant (Forever needs no skill per item level)", 220)
    local tPays = toggle("Only where disenchanting pays more", "pays", "Only items worth more disenchanted than sold", 4)
    -- F286: Level Up mode (cheapest skill-ups), only guaranteed profit, Buy (to the Shopping list at the deal price), never disenchant
    local tSure = toggle("Sure only", "sure", "Only guaranteed deals: even the worst disenchant beats the buy price", 372)
    local modeBtn = Th.Button(f, "", 96, function() S.mode = S.mode == "level" and "profit" or "level"; S.sel = nil; f:Refresh() end, false, 20)
    modeBtn:SetPoint("TOPLEFT", 4 + 3 * 107, -2); modeBtn.tip = L["Profit: deals by profit. Level Up: the cheapest items to raise Enchanting by disenchanting (none from 60)."]
    local matBtn = Th.Button(f, "", 200, nil, false, 18); matBtn:SetPoint("TOPLEFT", 4, -26)
    matBtn:SetScript("OnClick", function(self)
        local e = {}
        for _, id in ipairs(D.MAT_ORDER) do e[#e + 1] = { text = nameOf(id), on = S.mat == id, func = function() S.mat = id; f:Refresh() end } end
        if CB and CB.Menu then CB.Menu(self, e) end
    end)
    local minsTxt = Th.Text(f, "", Th.C.muted); minsTxt:SetPoint("TOPLEFT", 4, -48); minsTxt:SetWordWrap(false)
    local minBtn = Th.Button(f, L["Minimums"], 70, function()
        -- steps: 10s / 10%, 50s / 20%, 1g / 30%, 5s / 5%
        local steps = { { 1000, 0.1 }, { 5000, 0.2 }, { 10000, 0.3 }, { 500, 0.05 } }
        local m = cdb().deMin
        local nx = steps[1]
        for i, st in ipairs(steps) do if st[1] == m.profit then nx = steps[i % #steps + 1] end end
        m.profit, m.margin = nx[1], nx[2]; f:Refresh()
    end, false, 16)
    minBtn:SetPoint("TOPLEFT", 300, -46); minBtn.tip = L["Click: the next minimum profit and margin"]
    -- the list
    local heads = {}
    local function head(key)
        local t = Th.Text(f, "", Th.C.gold); t:SetJustifyH(key == "name" and "LEFT" or "RIGHT"); heads[key] = t; return t
    end
    head("name"):SetPoint("TOPLEFT", 30, -66)
    local keys = {}
    for _, set in pairs(D.COLS) do for _, col in ipairs(set) do if not heads[col[1]] then head(col[1]); keys[#keys + 1] = col[1] end end end
    local function cols() local out, r = {}, 22 + 2; local set = D.COLS[S.tab == "ah" and S.mode == "level" and "level" or S.tab]; for i = #set, 1, -1 do out[set[i][1]] = { r = r, w = set[i][3], label = set[i][2] }; r = r + set[i][3] + 4 end return out end
    local function cell(row, k)
        if k == "age" then return row.age and (CB and CB.Ago and CB.Ago(row.age) or tostring(row.age)) or "-" end
        if k == "margin" then return CB and CB.PctText and CB.PctText(row.margin) or tostring(row.margin) end
        if k == "profit" or k == "diff" then local M = ns.Market; return row[k] and (M and M.Signed and M.Signed(row[k]) or coin(row[k])) or "-" end
        if k == "have" then return tostring(row.have or 0) end
        if k == "outlay" then return coin(row.outlay) end
        if k == "expect" then return string.format("%.2f", row.expect or 0) end
        return row[k] and coin(row[k]) or "-"
    end
    local function makeRow(p)
        local r = Th.Row(p, 22)
        r.val:Hide(); r.sub:Hide()
        r.cols = {}
        for _, k in ipairs(keys) do local t = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); t:SetJustifyH("RIGHT"); t:SetWordWrap(false); r.cols[k] = t end
        if r.RegisterForClicks then r:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
        r:SetScript("OnClick", function(self, btn)
            if not self.row then return end
            if btn == "RightButton" then D.SetNever(self.row.id, not D.Never(self.row.id)); return f:Refresh() end -- never disenchant (toggle)
            S.sel = self.row; f.Detail(); f.Render()
        end)
        r:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if self.row and G then G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.row.id); G:Show() end end)
        return r
    end
    local function render(r, i)
        local row = S.rows[i]
        r.row = row
        local M = ns.Market
        local _, ic, q
        if M and M.Info then _, ic, q = M.Info(row.id) end
        r.icon:SetItem(ic or iconOf(row.id), q)
        local R = ns.PriceRule -- AH deals under the vendor price: the green flip chip
        local chipT = S.tab == "ah" and row.buy and R and R.FlipChip and R.FlipChip(R.VendorPrice(row.id), row.buy, 1)
        r.name:SetText(nameOf(row.id) .. (row.sure and ("  |cff4CC26A" .. L["sure"] .. "|r") or "") .. (chipT and ("  " .. chipT) or ""))
        local cc = cols()
        for _, k in ipairs(keys) do
            local t, cdef = r.cols[k], cc[k]
            if cdef then t:ClearAllPoints(); t:SetPoint("RIGHT", -(cdef.r - 22), 0); t:SetWidth(cdef.w); t:SetText(cell(row, k)); t:Show() else t:Hide() end
        end
        local used = 0
        for _, cdef in pairs(cc) do used = used + cdef.w + 4 end
        r.name:SetWidth(math.max(60, LW - 22 - 34 - used))
        if S.sel and S.sel.id == row.id then r.bg:Show() else r.bg:Hide() end
    end
    local left = _G.CreateFrame("Frame", nil, f)
    left:SetPoint("TOPLEFT", 0, -82); left:SetPoint("BOTTOMLEFT", 0, 22); left:SetWidth(LW)
    local list = P.NewList(left, "TorporSimDisenchantList", 12, 22, makeRow, render, 0, 0, LW).fill(22, 0)
    local foot = Th.Text(f, "", Th.C.text); foot:SetPoint("BOTTOMLEFT", 4, 4); foot:SetWordWrap(false); foot:SetWidth(LW)
    -- right: breaks into, value, the Disenchant button
    local right = _G.CreateFrame("Frame", nil, f)
    right:SetPoint("TOPLEFT", LW + 14, -26); right:SetPoint("BOTTOMRIGHT", -4, 4)
    Th.Section(right, L["Breaks into"], 0, 0)
    local rname = Th.Text(right, "", Th.C.text, true); rname:SetPoint("TOPLEFT", 0, -22); rname:SetWordWrap(false); rname:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    local partsK = Th.Text(right, "", Th.C.text); partsK:SetPoint("TOPLEFT", 0, -46); partsK:SetJustifyV("TOP"); partsK:SetSpacing(3); partsK:SetWidth(200)
    local partsV = Th.Text(right, "", Th.C.text); partsV:SetPoint("TOPRIGHT", right, "TOPRIGHT", 0, -46); partsV:SetJustifyH("RIGHT"); partsV:SetJustifyV("TOP"); partsV:SetSpacing(3); partsV:SetWidth(120)
    local note = Th.Text(right, "", Th.C.muted); note:SetPoint("BOTTOMLEFT", 0, 34); note:SetPoint("RIGHT", right, "RIGHT", 0, 0)
    -- the secure button sits on UIParent, over its place in this page: a protected child would make the whole TorporSim window
    -- protected (no close, tab switch or page hide in combat). Moved, shown and hidden only out of combat; hidden on entering combat.
    local okS, deBtn = pcall(_G.CreateFrame, "Button", "TorporSimDisenchantButton", _G.UIParent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
    if not okS then deBtn = nil end
    local spot = _G.CreateFrame("Frame", nil, right); spot:SetSize(140, 22); spot:SetPoint("BOTTOMLEFT", 0, 6)
    local want, atL, atB, atK, atW -- "bag slot" to disenchant (nil: hidden); where and for what it was put
    local function combat() return pc(_G.InCombatLockdown) end
    local function place()
        if not deBtn or combat() then return end
        if not (want and f:IsVisible()) then deBtn:Hide(); atW = nil; return end
        local l, b, us = num(spot:GetLeft()), num(spot:GetBottom()), num(_G.UIParent and _G.UIParent:GetEffectiveScale())
        if not (l and b and us and us > 0) then deBtn:Hide(); return end
        local k = (num(spot:GetEffectiveScale()) or 1) / us
        if l ~= atL or b ~= atB or k ~= atK or want ~= atW then
            atL, atB, atK, atW = l, b, k, want
            deBtn:ClearAllPoints(); deBtn:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", l * k, b * k); deBtn:SetSize(140 * k, 22 * k)
            local bag, slot = want:match("^(%-?%d+) (%d+)$")
            pcall(deBtn.SetAttribute, deBtn, "target-bag", tonumber(bag)); pcall(deBtn.SetAttribute, deBtn, "target-slot", tonumber(slot))
        end
        deBtn:Show()
    end
    if deBtn then
        deBtn:Hide(); pcall(deBtn.SetFrameStrata, deBtn, "DIALOG"); pcall(deBtn.SetText, deBtn, L["Disenchant"]); pcall(deBtn.SetAttribute, deBtn, "type", "spell")
        pcall(deBtn.SetAttribute, deBtn, "spell", D.SPELL) -- by ID: no spell name, any client language; the click then targets target-bag/-slot
        f:SetScript("OnShow", place); f:SetScript("OnHide", place)
        f:SetScript("OnUpdate", function() if want then place() end end) -- follows the window when it is dragged
        local ev = _G.CreateFrame("Frame")
        pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_DISABLED"); pcall(ev.RegisterEvent, ev, "PLAYER_REGEN_ENABLED")
        ev:SetScript("OnEvent", function(_, e) if e == "PLAYER_REGEN_DISABLED" then deBtn:Hide(); atW = nil else place() end end)
    end
    local cant = Th.Text(right, L["This character does not know Disenchant"], Th.C.muted); cant:SetPoint("BOTTOMLEFT", 0, 10)
    local buyBtn = Th.Button(right, L["Buy one"], 80, function() if S.sel then D.BuyDeal(S.sel) end end, true, 20)
    buyBtn:SetPoint("BOTTOMRIGHT", 0, 56); buyBtn.tip = L["One on the Shopping list at this price; the Shopping page buys it (one click per purchase)"]
    -- F391: price by my plain or my Salvager results, and the bought-and-broken profit (today / 7 / 30 days / all)
    local priceBtn = Th.Button(right, "", 130, function() D.SetPriceBy(D.PriceBy() == "salv" and "plain" or "salv"); f:Refresh() end, false, 18)
    priceBtn:SetPoint("BOTTOMRIGHT", 0, 82)
    priceBtn.tip = L["Value disenchants by your own plain results or by your results with the Salvager buff. A star marks a value from your own results (10 or more)."]
    local pnl = Th.Text(right, "", Th.C.muted); pnl:SetPoint("BOTTOMLEFT", 0, 60); pnl:SetPoint("RIGHT", right, "RIGHT", 0, 0); pnl:SetWordWrap(false)
    local function paintOwn(price)
        priceBtn:SetText(L["Price by"] .. ": " .. (D.PriceBy() == "salv" and L["Salvager"] or L["Plain"]))
        local P = D.Pnl(nil, price)
        local a = P.all
        pnl:SetText(a.bought > 0 and string.format(L["Bought to disenchant: today %s, 7 days %s, all %s"], coin(P.today.profit), coin(P.d7.profit), coin(a.profit)) or "")
    end
    function f.Detail()
        pcall(function()
            local row = S.sel
            if not row then rname:SetText(L["Pick an item"]); partsK:SetText(""); partsV:SetText(""); want = nil; buyBtn:Hide(); place(); return end
            rname:SetText(nameOf(row.id))
            local price = S.price or function() end
            local k, v = {}, {}
            for _, p in ipairs(row.parts or {}) do
                k[#k + 1] = string.format("|T%s:14|t %s", tostring(iconOf(p[1])), nameOf(p[1]))
                local each = price(p[1])
                v[#v + 1] = string.format("%d%%  %s  %s", floor(p[2] * 100 + 0.5), p[3] == p[4] and string.format("%.1f", p[3]):gsub("%.0$", "") or (string.format("%.1f", p[3]) .. "-" .. string.format("%.1f", p[4])), each and coin(each) or "|cffD92B2B?|r")
            end
            local de = D.Value(row.parts, price)
            k[#k + 1] = ""; v[#v + 1] = ""
            k[#k + 1] = "|cffF0B938" .. L["Expected value"] .. "|r"; v[#v + 1] = de and (coin(de) .. (row.parts and row.parts.observed and "*" or "")) or "-"
            partsK:SetText(table.concat(k, "\n")); partsV:SetText(table.concat(v, "\n"))
            local knows = D.Knows()
            cant:SetShown(not knows)
            want = knows and row.bag and row.slot and (row.bag .. " " .. row.slot) or nil
            place()
            note:SetText(knows and not row.bag and L["Buy it first: the button works on items in your bags (In My Bags)."] or "")
            buyBtn:SetShown(S.tab == "ah" and row.buy ~= nil)
        end)
    end
    function f.Render() pcall(list.update, #S.rows) end
    function f.Refresh()
        pcall(function()
            if D.picked then S.tab, S.pays, S.pickId, S.sel, D.picked = "bags", false, D.picked.id, nil, nil end -- F393 Disenchant next
            for _, b in ipairs(tabs) do if b.SetBackdropBorderColor then local cc = b.key == S.tab and Th.C.gold or Th.C.border; b:SetBackdropBorderColor(cc[1], cc[2], cc[3], 1) end end
            local lv = S.tab == "ah" and S.mode == "level"
            tMins:SetShown(S.tab == "ah" and not lv); tCan:SetShown(S.tab == "ah" and not lv); tSure:SetShown(S.tab == "ah" and not lv); tPays:SetShown(S.tab == "bags"); matBtn:SetShown(S.tab == "find")
            modeBtn:SetShown(S.tab == "ah"); modeBtn:SetText(lv and L["Mode: Level Up"] or L["Mode: Profit"])
            minsTxt:SetShown(S.tab == "ah" and not lv); minBtn:SetShown(S.tab == "ah" and not lv)
            matBtn:SetText(L["Material"] .. ": " .. nameOf(S.mat) .. " v")
            local m = cdb().deMin
            minsTxt:SetText(string.format(L["My minimums: %s profit, %d%% margin"], coin(m.profit), floor(m.margin * 100 + 0.5)))
            local key = ahKey()
            local env = CB and CB.Env and CB.Env(CB.Data and CB.Data(), CB.MyRanks and CB.MyRanks() or {}, key)
            local price = env and function(id) return (CB.MatPrice(id, env)) end or function() end
            S.price = price
            pcall(paintOwn, price) -- a failure here never blocks the list
            local cc = cols()
            heads.name:SetText(L["Item"])
            for _, k in ipairs(keys) do
                local h, cdef = heads[k], cc[k]
                if cdef then h:ClearAllPoints(); h:SetPoint("TOPRIGHT", f, "TOPLEFT", LW - cdef.r + 22 - 22, -66); h:SetWidth(cdef.w); h:SetText(L[cdef.label]); h:Show() else h:Hide() end
            end
            local rows
            if S.tab == "bags" then
                rows = D.Bags(bagItems(), { price = price, pays = S.pays, never = D.Never, sellOf = function(id)
                    local a = env and env.sell and env.sell(id)
                    local cut = env and env.cut or 0.05
                    local v = num(select(11, pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id)))
                    return max(a and floor(a * (1 - cut)) or 0, v or 0)
                end })
                local n, gain = 0, 0
                for _, r in ipairs(rows) do if r.diff and r.diff > 0 then n = n + 1; gain = gain + r.diff * r.have end end
                foot:SetText(string.format(L["%d items pay more disenchanted, about %s more"], n, coin(gain)))
            else
                local items, at = scanItems(key)
                if S.tab == "find" then
                    rows = D.Find(S.mat, items)
                    foot:SetText(at and string.format(L["%d items break into %s"], #rows, nameOf(S.mat)) or L["Scan the auction house first"])
                elseif lv then
                    local sk = CB and CB.LiveSkills and (CB.LiveSkills().Enchanting or {}).skill
                    rows = D.LevelUp(items, sk or 1, price, D.Never)
                    local band = D.Band(sk or 1)
                    foot:SetText(not at and L["Scan the auction house first"] or not band and L["Disenchanting gives no skill-ups from 60"]
                        or string.format(L["Enchanting %.0f: a skill-up is %s. Cheapest first."], sk or 1, L[band]))
                else
                    -- the search runs as a job over the scan, 50 items a frame; it pauses while the page is hidden and resumes here
                    local o = { price = price, mins = S.mins, minProfit = m.profit, minMargin = m.margin, can = S.can, knows = D.Knows(), sure = S.sure, never = D.Never }
                    local key = table.concat({ tostring(at), S.mins and "m" or "", S.can and "c" or "", S.sure and "s" or "", tostring(m.profit), tostring(m.margin), D.neverRev }, "|")
                    S.job = D.JobFor(S.job and S.job.key == key and S.job or nil, items, at)
                    S.job.key, S.job.paused = key, false
                    local job = S.job
                    if not job.done then
                        local T = _G.C_Timer
                        local function tick()
                            if S.job ~= job or not f:IsVisible() then job.paused = true; return end
                            if D.RunJob(job, o) then return f:Refresh() end
                            foot:SetText(string.format(L["Searching the scan: %.0f of %.0f"], job.cursor, #job.items))
                            if T and T.After then T.After(0, tick) end
                        end
                        if T and T.After then tick() else while not D.RunJob(job, o) do end end
                    end
                    rows = job.done and job.rows or {}
                    if job.done then
                        local n, profit = #rows, 0
                        for _, r in ipairs(rows) do profit = profit + r.profit end
                        foot:SetText(at and string.format(L["%d deals, about %s if you buy them all"], n, coin(profit)) or L["Scan the auction house first"])
                    end
                end
            end
            S.rows = rows
            if S.sel then local keep; for _, r in ipairs(rows) do if r.id == S.sel.id then keep = r end end; S.sel = keep end
            if S.pickId then for _, r in ipairs(rows) do if r.id == S.pickId then S.sel = r; break end end; S.pickId = nil end
            S.sel = S.sel or rows[1]
            list.update(#rows)
            f.Detail()
        end)
    end
    return f
end
return D
