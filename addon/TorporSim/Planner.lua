-- TorporSim: the Gear Planner page (Gear tab): your character on a paper doll (3D model + slot buttons), the planned items tried on, a stats bar
-- that follows the plan, and the item list beside it: Suggested (Level.lua's upgrades at your level), Wishlist (the journal's stars), Cheap upgrades
-- (gain per gold from our market prices) and the BiS list (the imported plan). Layout pattern after OneForAll's armory planner; no OneForAll code,
-- art or text. The plan lives per character in TorporSimCharDB.planner = { [inventory slot] = item id }.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local P = {}
ns.Planner = P

local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

-- paper-doll slot buttons: left column, right column, weapons at the bottom
P.LEFT, P.RIGHT, P.BOTTOM = { 1, 2, 3, 15, 5, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
P.EMPTY = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Chest", [5] = "Chest", [9] = "Wrists", [10] = "Hands", [6] = "Waist", [7] = "Legs",
    [8] = "Feet", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [16] = "MainHand", [17] = "SecondaryHand", [18] = "Ranged" }
P.STATS = { { "str", "Str" }, { "agi", "Agi" }, { "sta", "Sta" }, { "int", "Int" }, { "spi", "Spi" } }
P.TABS = { { "sug", "Suggested" }, { "wish", "Wishlist" }, { "cheap", "Cheap upgrades" }, { "bis", "BiS List" } }

function P.Plan()
    local rec = ns.Level and ns.Level.PlanRec and ns.Level.PlanRec()
    if rec then -- planning for an alt: its plan lives in its own (private) record
        if type(rec.planner) ~= "table" then rec.planner = {} end
        return rec.planner
    end
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.planner) ~= "table" then c.planner = {} end
    return c.planner
end
function P.Worn(inv)
    local rec = ns.Level and ns.Level.PlanRec and ns.Level.PlanRec()
    if rec then return type(rec.gear) == "table" and tonumber(rec.gear[inv]) or nil end
    return idOf(call(_G.GetInventoryItemLink, "player", inv))
end
-- what a slot shows: the planned item, else the worn one
function P.SlotItem(inv) local p = P.Plan()[inv]; if p then return p, true end; return P.Worn(inv), false end

-- the inventory slots an item can go in: the item table's slot word, else the client's equip location
function P.TargetsOf(id)
    local LV = ns.Level
    local rec = LV and LV.DB and LV.DB()[id]
    local word = rec and rec.slot
    if not word and LV then
        local loc = select(9, call(ns.Compat and ns.Compat.ItemInfo, id))
        word = loc and LV.EQUIPLOC[loc]
    end
    return word and LV.INV[word] or {}
end
function P.Fits(id, inv)
    for _, t in ipairs(P.TargetsOf(id)) do if t == inv then return true end end
    return false
end
-- plan an item: into `inv` when it fits there, else its first slot; a two-hander clears the planned off-hand. -> the slot, or nil
function P.Put(id, inv)
    local t = P.TargetsOf(id)
    if not (inv and P.Fits(id, inv)) then inv = t[1] end
    if not inv then return nil end
    local plan = P.Plan()
    plan[inv] = id
    local rec = ns.Level and ns.Level.DB()[id]
    if rec and rec.slot == "twoHand" then plan[17] = nil end
    return inv
end
function P.Reset()
    local rec = ns.Level and ns.Level.PlanRec and ns.Level.PlanRec()
    if rec then rec.planner = {} else _G.TorporSimCharDB.planner = {} end
    if ns.Enchants and ns.Enchants.ClearPlanned then ns.Enchants.ClearPlanned() end
end

-- plan for another character (F241): your other characters, best level first (Chars.Rows), never yourself
function P.AltList()
    local out, me = {}, ns.CharKey and ns.CharKey()
    for _, r in ipairs(ns.Chars and ns.Chars.Rows and ns.Chars.Rows() or {}) do
        if r.key ~= me then out[#out + 1] = r end
    end
    return out
end
-- the Gear pane (set by Build): the alt pick only lives while it is shown
local Guard = ns.Guard or function(_, fn) return fn end
local paneRef
function P.BindPane(pane) paneRef = pane end
function P.PaneShown() return paneRef ~= nil and paneRef.IsShown ~= nil and paneRef:IsShown() and true or false end
-- plan for `key` (nil = yourself); the pick ends with the Gear tab (P.Build's OnHide) -> true | false
function P.ForAlt(key)
    local ok = ns.Level.PlanFor(key)
    if ok and ns.Level.TabRefresh then ns.Level.TabRefresh() end
    return ok
end
-- yourself -> first alt -> next ... -> yourself; returns the key now planned for (nil = yourself)
function P.CycleAlt()
    local cur, list = ns.Level.PlanTarget(), P.AltList()
    local nxt
    if cur == nil then nxt = list[1] and list[1].key
    else
        for i, r in ipairs(list) do if r.key == cur then nxt = list[i + 1] and list[i + 1].key end end
    end
    P.ForAlt(nxt)
    return ns.Level.PlanTarget()
end

---------------------------------------------------------------- enchants (F248, Enchants.lua)
-- Shift-click a slot: plan the best enchant for it (or clear the planned one); Ctrl-click: queue the planned (else best) enchant in the
-- craft queue. The slot tooltip tells worn, best and planned. No new window: the planned enchant counts on the stats bar.
function P.EnchantToggle(inv)
    local E = ns.Enchants
    if not (E and E.Enchantable(inv)) or P.Plan()[inv] then return nil end -- a planned item owns the slot
    if E.Planned(inv) ~= nil then E.SetPlanned(inv, nil); return nil end
    local b = E.Better(inv, E.Env())
    return b and E.SetPlanned(inv, b.id) or nil
end
function P.EnchantQueue(inv)
    local E = ns.Enchants
    if not E then return nil, "no enchants" end
    if P.Plan()[inv] then return nil, "planned item" end
    return E.Queue(inv)
end
local ICON = "|TInterface\\Icons\\Trade_Engraving:12|t "
-- tooltip lines for a slot: worn / best / planned (ASCII plus the profession icon) and the click hint
function P.EnchantLines(inv)
    local E = ns.Enchants
    if not (E and E.Enchantable(inv) and P.Worn(inv)) or P.Plan()[inv] then return {} end -- a planned item replaces the worn one
    local env = E.Env()
    local function nameOf(id) local e = id and ns.EnchantData and ns.EnchantData[id]; return e and e.n or (id and (L["unknown"] .. " " .. id)) or L["none"] end
    local out = { ICON .. L["Worn enchant"] .. ": " .. nameOf(E.WornId(inv)) }
    local b = E.Better(inv, env)
    out[#out + 1] = L["Best enchant"] .. ": " .. (b and string.format("%s (%+.1f)", b.name, b.value - E.WornValue(inv, env)) or L["none better"])
    local p = E.Planned(inv)
    out[#out + 1] = L["Planned enchant"] .. ": " .. (p == false and L["none"] or (p and nameOf(p)) or "-")
    out[#out + 1] = L["Shift-click: plan the best enchant. Ctrl-click: queue it"]
    return out
end

-- an item's five base stats (item table, else the client's GetItemStats)
local MAP = { ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta", ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi" }
function P.ItemStats(id)
    if not id then return {} end
    local rec = ns.Level and ns.Level.DB()[id]
    if rec and rec.stats then return rec.stats end
    local f = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    local t, out = call(f, "item:" .. id), {}
    for k, v in pairs(type(t) == "table" and t or {}) do if MAP[k] then out[MAP[k]] = (out[MAP[k]] or 0) + v end end
    return out
end
-- the stats bar: { {key, label, now, delta} } = your stats now and what the planned items change
function P.Stats()
    local out = {}
    for i, s in ipairs(P.STATS) do
        local d = 0
        for inv, id in pairs(P.Plan()) do
            local worn = P.Worn(inv)
            if worn ~= id then d = d + (P.ItemStats(id)[s[1]] or 0) - (P.ItemStats(worn)[s[1]] or 0) end
        end
        local rec = ns.Level and ns.Level.PlanRec and ns.Level.PlanRec()
        local now = rec and tonumber(type(rec.plan) == "table" and type(rec.plan.stats) == "table" and rec.plan.stats[i]) or tonumber((call(_G.UnitStat, "player", i))) or 0
        d = d + ((ns.Enchants and ns.Enchants.PlannedDelta() or {})[s[1]] or 0) -- planned enchants against the worn ones
        out[i] = { s[1], s[2], now, d }
    end
    return out
end

---------------------------------------------------------------- the item list
local function name(id) local CP = ns.Compat; return CP and CP.ItemInfo(id) or nil end
local function matches(id, q, extra)
    if not q or q == "" then return true end
    q = q:lower()
    return tostring(name(id) or ""):lower():find(q, 1, true) ~= nil or tostring(extra or ""):lower():find(q, 1, true) ~= nil
end
local function slotLabel(inv) return ns.Level and ns.Level.SlotName and ns.Level.SlotName(inv) or tostring(inv) end
local function row(id, inv, sub, val, st)
    local J = ns.Journal
    return { itemId = id, nameW = 170, sub = sub, val = val, fn = function() st.detail = id; local at = P.Put(id, st.slot or inv); if at then st.slot = at end end,
        star = J and J.IsFav and J.IsFav(id) or false, starFn = function() if J and J.ToggleFav then J.ToggleFav(id) end end }
end

---------------------------------------------------------------- where to get (F394, spec blackthornes-equipment section 8)
-- Every place an item can come from, read from our own item table text ("Vendor: X (Zone)", "Quest: Name (lvl N)", "Crafted: Prof", "Reputation: Faction
-- (Standing)", "Zone - Boss (8.0%)", "World drop (BoE)", "PvP"), the learned vendors (Rep.lua, F231), the guild pack's quest starters and the market scan.
-- The Suggested list shows chips for them (no new window); a click on any row opens the detail under the list.
P.KINDS = { { "vendor", "Vendor" }, { "quest", "Quest" }, { "drop", "Drop" }, { "craft", "Crafted" }, { "rep", "Rep" }, { "ah", "AH" } }
P.AHEAD_STEPS = { 0, 3, 5, 10 }
local KIND_OK = {}
for _, k in ipairs(P.KINDS) do KIND_OK[k[1]] = true end

-- src text -> { kind = vendor | quest | drop | craft | rep | pvp | nil, name, zone, lvl, standing, chance, prof, group (a dungeon boss), world }
local function excluded(src) local J = ns.Journal; return J and J.Excluded and J.Excluded(src) and true or false end
function P.SrcOf(src)
    if type(src) ~= "string" or src == "" or excluded(src) then return {} end -- the raids Forever does not have are never a place
    local k, rest = src:match("^(%a+): *(.+)$")
    if k == "Vendor" then
        local name, zone = rest:match("^(.-) %(([^%(%)]+)%)")
        if zone and zone:find("^%+") then name, zone = nil, nil end
        return { kind = "vendor", name = name or (rest:gsub("%s*%(%+%d+ more%)%s*$", "")), zone = zone }
    elseif k == "Quest" then
        return { kind = "quest", name = (rest:gsub("%s*%(lvl %d+%)%s*$", "")), lvl = tonumber(rest:match("%(lvl (%d+)%)")) }
    elseif k == "Crafted" then return { kind = "craft", prof = rest }
    elseif k == "Reputation" then
        local f, st = rest:match("^(.-) %((%a+)%)")
        return { kind = "rep", name = f or rest, standing = st }
    elseif k then return {}
    elseif src:find("^World drop") then return { kind = "drop", name = "World drop", world = true }
    elseif src:find("^PvP") then return { kind = "pvp" } end
    local zone, boss = src:match("^(.-) %- (.+)$")
    if zone and zone ~= "" then
        return { kind = "drop", zone = zone, name = (boss:gsub("%s*%(%d+%.?%d*%%%)%s*$", "")), chance = boss:match("%((%d+%.?%d*%%)%)"), group = true }
    end
    return {}
end

-- the saved filters: TorporSimCharDB.gear.finder = { kind, zoneOnly, solo, ahead (0..10 levels) }; one table, every field clamped
local function cleanFinder(t)
    t = type(t) == "table" and t or {}
    local f = {}
    if KIND_OK[t.kind] then f.kind = t.kind end
    if t.zoneOnly == true then f.zoneOnly = true end
    if t.solo == true then f.solo = true end
    local a = math.floor(math.max(0, math.min(10, tonumber(t.ahead) or 0)))
    if a > 0 then f.ahead = a end
    return f
end
local function gearDB()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.gear) ~= "table" then c.gear = {} end
    return c.gear
end
function P.Finder() local g = gearDB(); g.finder = cleanFinder(g.finder); return g.finder end
function P.SetFinder(t) local g = gearDB(); g.finder = cleanFinder(t); return g.finder end
function P.FinderActive() local f = P.Finder(); return (f.kind or f.zoneOnly or f.solo or f.ahead) and true or false end

local function safe(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
-- your side: the alt being planned, else the player
function P.OwnFaction()
    local rec = ns.Level and ns.Level.PlanRec and ns.Level.PlanRec()
    local f = rec and rec.faction or safe(call(_G.UnitFactionGroup, "player"))
    return (f == "Alliance" or f == "Horde") and f or nil
end
local zoneFac, zoneFacOf
local function enemyZone(zone)
    local own, Z = P.OwnFaction(), ns.Zones
    if not (own and zone and type(Z) == "table") then return false end
    if zoneFacOf ~= Z then
        zoneFac, zoneFacOf = {}, Z
        for _, z in ipairs(Z) do if z.name then zoneFac[z.name:lower()] = z.faction end end
    end
    local f = zoneFac[tostring(zone):lower()]
    return (f == "Alliance" or f == "Horde") and f ~= own
end
local function curZone() return safe(call(_G.GetRealZoneText)) or safe(call(_G.GetZoneText)) end
local function here(zone) local z = curZone(); return zone ~= nil and type(z) == "string" and z ~= "" and z:lower() == tostring(zone):lower() end

local qIdx, qIdxOf
-- the quests of that name in the guild pack: { allowed, done, qid, lvl, giver, zone, x, y } | nil when the pack does not know it
function P.QuestInfo(name)
    local QG = ns.QuestGraph
    local g = QG and QG.Graph and QG.Graph()
    if not (type(g) == "table" and type(g.q) == "table" and name) then return nil end
    if qIdxOf ~= g then
        qIdx, qIdxOf = {}, g
        for id, e in pairs(g.q) do
            if type(e) == "table" and e.n then local k = e.n:lower(); qIdx[k] = qIdx[k] or {}; table.insert(qIdx[k], id) end
        end
        for _, l in pairs(qIdx) do table.sort(l) end
    end
    local ids = qIdx[tostring(name):lower()]
    if not ids then return nil end
    local f = (_G.C_QuestLog and _G.C_QuestLog.IsQuestFlaggedCompleted) or _G.IsQuestFlaggedCompleted
    for _, id in ipairs(ids) do
        if safe(call(f, id)) == true then return { allowed = false, done = true, qid = id } end -- turned in (any side's copy of it)
    end
    local id = ids[1]
    local e, who = g.q[id], type(g.who) == "table" and g.who[g.q[id].s] or nil
    local r = { allowed = true, qid = id, lvl = e.l }
    if type(who) == "table" then r.giver, r.zone, r.x, r.y = who[1], who[2], tonumber(who[3]), tonumber(who[4]) end
    if enemyZone(r.zone) then r.allowed = false end -- started on the other side
    return r
end

local function price(id) local M = ns.Market; return M and M.Price and tonumber((call(M.Price, id))) or nil end
local function mergeVendor(out, v)
    local hit
    for _, p in ipairs(out) do if p.kind == "vendor" and (p.name == v.name or p.name == nil) then hit = p end end
    if not hit then hit = { kind = "vendor", allowed = true }; table.insert(out, 1, hit) end
    hit.name, hit.zone, hit.x, hit.y, hit.price, hit.need = v.name or hit.name, v.zone or hit.zone, tonumber(v.x), tonumber(v.y), tonumber(v.price), v.need
    hit.here, hit.allowed = here(hit.zone), not enemyZone(hit.zone)
end
-- every place for item `id` with item-table text `src`: { kind, name, zone, x, y, lvl, price, standing, chance, group, here, allowed }.
-- full = also the learned vendor spots and prices (the detail); the list only parses the text
function P.Places(id, src, full)
    local out = {}
    local s = P.SrcOf(src)
    if s.kind then
        local p = { kind = s.kind, name = s.name, zone = s.zone, lvl = s.lvl, standing = s.standing, chance = s.chance, prof = s.prof, group = s.group, world = s.world, allowed = true }
        if s.kind == "quest" then
            local q = P.QuestInfo(s.name)
            if q then p.qid, p.zone, p.x, p.y, p.giver, p.lvl, p.allowed = q.qid, q.zone, q.x, q.y, q.giver, q.lvl or p.lvl, q.allowed end
        elseif s.kind == "vendor" or (s.kind == "drop" and not s.group) then
            if enemyZone(p.zone) then p.allowed = false end
        end
        p.here = here(p.zone)
        out[#out + 1] = p
    end
    if full then
        local R = ns.Rep
        for _, v in ipairs(R and R.SoldWhere and call(R.SoldWhere, id) or {}) do mergeVendor(out, v) end
    end
    local pr = price(id)
    if pr and pr > 0 then out[#out + 1] = { kind = "ah", price = pr, allowed = true, here = false } end
    return out
end
function P.Kinds(id, src)
    local rec = ns.Level and ns.Level.DB()[id]
    local out = {}
    for _, p in ipairs(P.Places(id, src or (rec and rec.src))) do out[#out + 1] = p.kind end
    return out
end
-- true when the place passes the filters; withKind: the kind chip counts too
local function passes(p, f, withKind)
    if not p.allowed then return false end
    if withKind and f.kind and p.kind ~= f.kind then return false end
    if f.solo and (p.group or p.kind == "pvp") then return false end
    if f.zoneOnly and not (p.here or (p.kind == "drop" and p.group) or p.kind == "ah" or p.kind == "craft" or (p.kind == "drop" and p.world)) then return false end
    return true
end
-- the place the row shows: the one in this zone first, else the first that passes; nil = the item is not offered
function P.PickPlace(places, f)
    local pick
    for _, p in ipairs(places) do
        if passes(p, f, true) and (not pick or (p.here and not pick.here)) then pick = p end
    end
    return pick
end
-- true when some place of a bag/table item is yours to go to (own faction, quest not turned in); no place known = offered as before
function P.Usable(c)
    if c.loc then return true end
    local places = P.Places(c.id, c.src)
    if #places == 0 then return not excluded(c.src) end
    for _, p in ipairs(places) do if p.allowed then return true end end
    return false
end

-- the chosen filters over every wearable candidate that is an upgrade and not already yours -> { { c, g, pct, slot, place, here, kinds } } best gain first,
-- ties: this zone first; at most 60. st = { lvl, slot, q }
function P.WhereList(st)
    st = st or {}
    local LV, f = ns.Level, P.Finder()
    local level = (st.lvl == "all" and 60 or LV.PlayerLevel()) + (f.ahead or 0)
    local out = {}
    for _, c in ipairs(LV.Candidates(level, LV.PlayerClass())) do
        if not c.loc and (not st.slot or P.Fits(c.id, st.slot)) and matches(c.id, st.q, c.src) then
            local places = P.Places(c.id, c.src)
            local pick = P.PickPlace(places, f)
            if pick then
                local g, pct, inv = LV.GainOf(c)
                if g and g > 0.05 then
                    local kinds = {}
                    for _, p in ipairs(places) do if passes(p, f, false) then kinds[#kinds + 1] = p.kind end end
                    out[#out + 1] = { c = c, g = g, pct = pct, slot = st.slot or inv or P.TargetsOf(c.id)[1], place = pick, here = pick.here and true or false, kinds = kinds }
                end
            end
        end
    end
    table.sort(out, function(a, b)
        if a.g ~= b.g then return a.g > b.g end
        if a.here ~= b.here then return a.here end
        return a.c.id < b.c.id
    end)
    for i = #out, 61, -1 do out[i] = nil end
    return out
end

local function money(c) local ok, s = pcall(function() return ns.Panels.Money(c) end); return ok and s or string.format("%.0f", c) end
-- one place as a line of plain words
function P.PlaceText(p)
    local k = p.kind
    local spot = p.zone and (p.name and p.name .. ", " or "") .. p.zone or p.name or ""
    if k == "vendor" then return L["Vendor"] .. " " .. spot .. (p.price and p.price > 0 and (" - " .. money(p.price)) or "") .. (p.need and (" - " .. p.need) or "")
    elseif k == "quest" then return L["Quest"] .. " " .. tostring(p.name) .. (p.lvl and (" (" .. string.format(L["level %s"], p.lvl) .. ")") or "") .. (p.giver and (" - " .. p.giver .. (p.zone and (", " .. p.zone) or "")) or "")
    elseif k == "drop" then return p.world and L["World drop"] or ((p.zone or "") .. " - " .. tostring(p.name) .. (p.chance and (" (" .. p.chance .. ")") or ""))
    elseif k == "craft" then return L["Crafted"] .. ": " .. tostring(p.prof or "")
    elseif k == "rep" then return L["Reputation"] .. ": " .. tostring(p.name) .. (p.standing and (" (" .. p.standing .. ")") or "")
    elseif k == "ah" then return L["Auction house"] .. " - " .. money(p.price or 0)
    elseif k == "pvp" then return L["PvP"] end
    return ""
end

local function haveSpot(p) return p.zone ~= nil and tonumber(p.x) ~= nil and tonumber(p.y) ~= nil end
-- the detail of an item: every place that is yours, nearest first (this zone, then ones with a spot), and the money check
-- -> { id, places, lines, price, need (copper short), needText }
function P.Detail(id)
    local rec = ns.Level and ns.Level.DB()[id]
    local all, places = P.Places(id, rec and rec.src, true), {}
    for _, p in ipairs(all) do if p.allowed then places[#places + 1] = p end end
    local rank = { vendor = 1, quest = 2, drop = 3, craft = 4, rep = 5, pvp = 6, ah = 7 }
    for i, p in ipairs(places) do p.i = i end
    table.sort(places, function(a, b)
        if (a.here or false) ~= (b.here or false) then return a.here or false end
        if haveSpot(a) ~= haveSpot(b) then return haveSpot(a) end
        if rank[a.kind] ~= rank[b.kind] then return (rank[a.kind] or 9) < (rank[b.kind] or 9) end
        return a.i < b.i
    end)
    local d = { id = id, places = places, lines = {} }
    for _, p in ipairs(places) do
        d.lines[#d.lines + 1] = P.PlaceText(p)
        if not d.price and p.price and p.price > 0 then d.price = p.price end
    end
    if d.price then
        local short = d.price - (tonumber(safe(call(_G.GetMoney))) or 0)
        if short > 0 then d.need, d.needText = short, string.format(L["Need %s more"], money(short)) end
    end
    return d
end

local function firstSpot(id) for _, p in ipairs(P.Detail(id).places) do if haveSpot(p) then return p end end end
-- Take Me There: the map pin and arrow (Way.lua) -> true | nil, why
function P.TakeMeThere(id)
    local p = firstSpot(id)
    if not p then return nil, "no spot" end
    local W = ns.Way
    if not (W and W.Set) then return nil, "no way" end
    local map = W.MapByName and call(W.MapByName, p.zone) or nil
    local ok = call(W.Set, { { zone = p.zone, map = map, x = p.x, y = p.y, text = tostring(p.name or p.zone) } })
    if ok ~= true then return nil, "no way" end
    return true
end
-- Pin: the map mark (Marks.lua) without taking over the route -> true | nil, why
function P.PinIt(id)
    local p = firstSpot(id)
    if not p then return nil, "no spot" end
    local M = ns.Marks
    if not (M and M.Set) then return nil, "no marks" end
    return (tonumber(call(M.Set, { { zone = p.zone, x = p.x, y = p.y, label = tostring(p.name or p.zone) } })) or 0) > 0 and true or nil
end
-- the data recipe that makes the item (spell id) | nil
local recIdx, recIdxOf
function P.RecipeFor(id)
    local C = ns.Crafts
    local data = C and C.Data and call(C.Data)
    if type(data) ~= "table" or type(data.profs) ~= "table" then return nil end
    if recIdxOf ~= data then
        recIdx, recIdxOf = {}, data
        for _, pd in pairs(data.profs) do
            for _, r in ipairs(type(pd) == "table" and pd.recipes or {}) do if r.i and r.s and not recIdx[r.i] then recIdx[r.i] = r.s end end
        end
    end
    return recIdx[tonumber(id)]
end
-- Queue: one craft of it into the craft queue (data only; the player still crafts with their own click) -> true | nil, why
function P.QueueIt(id)
    local spell = P.RecipeFor(id)
    if not spell then return nil, "not crafted" end
    if call(_G.InCombatLockdown) then return nil, "combat" end
    local Q = ns.Queue
    if not (Q and Q.Add and Q.WindowEnv) then return nil, "no queue" end
    local okw, win = pcall(Q.WindowEnv)
    if not (okw and type(win) == "table") then return nil, "no queue" end
    local env = { maker = win.maker, price = win.price, have = win.have, recipe = function(s) return win.recipe(s) or (Q.RecipeOf and Q.RecipeOf(s, win)) end }
    local ok, added = pcall(Q.Add, spell, 1, env)
    if not ok or (tonumber(added) or 0) <= 0 then return nil, "queue" end
    return true
end
-- Make goal: the upgrade goal (N4) takes the pick -> true | nil, why (the goal module is not built yet)
function P.MakeGoal(id)
    local G = ns.Goal
    if not (G and G.Make) then return nil, "no goal module" end
    return call(G.Make, id) and true or nil
end
-- which buttons the detail shows: go + pin need a spot, queue a recipe, goal always
function P.Buttons(id)
    local out = {}
    if firstSpot(id) then out[#out + 1] = "go"; out[#out + 1] = "pin" end
    if P.RecipeFor(id) then out[#out + 1] = "queue" end
    out[#out + 1] = "goal"
    return out
end

-- the filtered Suggested rows: one per item, best gain first, the place in the sub line (green when it is in this zone)
function P.WhereRows(st)
    local LV, out = ns.Level, {}
    for _, e in ipairs(P.WhereList(st)) do
        local c = e.c
        local sub = (e.slot and slotLabel(e.slot) or "") .. " · " .. (c.lvl > LV.PlayerLevel() and (string.format(L["level %s"], c.lvl) .. " · ") or "") .. P.PlaceText(e.place)
        if e.here then sub = ns.Theme.Hex("green", sub) end
        out[#out + 1] = row(c.id, e.slot, sub, LV.ValueText(e.g, e.pct), st)
    end
    if #out == 0 then out[1] = { name = L["Nothing matches these filters"], wide = true, color = ns.Theme.C.muted } end
    return out
end

-- F387: the best upgrade per slot that sits in your bank or unbound on another character of yours (never in your bags: those are the rows above).
-- One header with the count, then a row per slot with its item icon and where it is: "in bank" or "on <First Surname>" (local screen only).
function P.AddElsewhere(out, st)
    local LV = ns.Level
    if not (LV and LV.Elsewhere) then return end
    local list, n = {}, 0
    for _, r in ipairs(LV.Elsewhere(st.lvl == "all" and 60 or LV.PlayerLevel())) do
        if (not st.slot or st.slot == r.slot) and matches(r.id, st.q, r.name) then list[#list + 1] = r end
    end
    if #list == 0 then return end
    out[#out + 1] = { k = "sec", name = string.format(L["Waiting elsewhere (%.0f)"], #list) }
    for _, r in ipairs(list) do
        local where = r.where == "bank" and L["in bank"] or string.format(L["on %s"], tostring(r.name))
        out[#out + 1] = row(r.id, r.slot, r.slotName .. " · " .. where, LV.ValueText(r.gain, r.pct), st)
    end
end

-- rows of the chosen tab, filtered by slot (st.slot, nil = all), level ("mine" or "all") and the search text
function P.Rows(st)
    local LV, out = ns.Level, {}
    local level = st.lvl == "all" and 60 or LV.PlayerLevel()
    if st.tab == "sug" and P.FinderActive() then
        out = P.WhereRows(st)
    elseif st.tab == "sug" then
        if st.slot then
            local usable = {}
            for _, c in ipairs(LV.Candidates(level, LV.PlayerClass())) do if P.Usable(c) then usable[#usable + 1] = c end end
            for _, c in ipairs(LV.SlotList(st.slot, level, 30, usable)) do
                if matches(c.id, st.q, c.src) then out[#out + 1] = row(c.id, st.slot, LV.CandSub(c), LV.ValueText(c.gain, c.pct), st) end
            end
        else
            for _, it in ipairs(LV.Flat(LV.Rows(level, P.Usable), level)) do
                local r, c = it.row, it.cand or (it.row and (it.kind == "soon" and it.row.soon or it.row.best))
                if it.kind == "header" then out[#out + 1] = { k = "sec", name = it.text }
                elseif c and matches(c.id, st.q, c.src) then
                    out[#out + 1] = row(c.id, r.slot, r.slotName .. " · " .. (it.kind == "soon" and (string.format(L["level %s"], c.lvl) .. " · ") or "") .. LV.CandSub(c), LV.ValueText(c.gain, c.pct), st)
                end
            end
            P.AddElsewhere(out, st) -- F387
        end
    elseif st.tab == "wish" then
        for _, id in ipairs(ns.Journal and ns.Journal.FavIds and ns.Journal.FavIds() or {}) do
            local t = P.TargetsOf(id)
            if (not st.slot or P.Fits(id, st.slot)) and matches(id, st.q) then
                local g = LV.DB()[id] and LV.GainOf({ id = id, slot = LV.DB()[id].slot, score = LV.Score(LV.DB()[id].stats, LV.DB()[id].slot, LV.Weights()) * LV.Mult(LV.DB()[id].kind) })
                out[#out + 1] = row(id, t[1], (t[1] and slotLabel(t[1]) or "") .. ((ns.OwnedItems and ns.OwnedItems()[id]) and (" · " .. L["owned"]) or ""),
                    g and g > 0 and LV.ValueText(g) or "", st)
            end
        end
    elseif st.tab == "cheap" then
        for _, x in ipairs(P.CheapList(st)) do
            out[#out + 1] = row(x.c.id, x.slot, (x.slot and slotLabel(x.slot) or "") .. " · " .. (ns.Panels and ns.Panels.Money(x.price) or x.price),
                string.format(L["%+.1f · %.1f per gold"], x.g, x.per), st)
        end
        if #out == 0 then out[1] = { name = L["No priced upgrades: scan the auction house (Market) first"], wide = true, color = ns.Theme.C.muted } end
    elseif st.tab == "bis" then
        local B = ns.BiS
        local list = B and B.Lists and B.Lists()[1]
        if not list then out[1] = { name = L["No BiS list: import a plan from wowsim.torpor.dk"], wide = true, color = ns.Theme.C.muted } end
        for _, inv in ipairs(LV.PAPERDOLL) do
            local id = list and tonumber(list.set[tostring(inv)])
            if id and (not st.slot or st.slot == inv) and matches(id, st.q) then
                local own = ns.OwnedItems and ns.OwnedItems()[id]
                out[#out + 1] = row(id, inv, slotLabel(inv) .. " · " .. (list.name or ""), own and ns.Theme.Hex("green", L["owned"]) or "", st)
            end
        end
    end
    return out
end

-- cheap upgrades (also the Market's): every upgrade you can wear with a market price, most EP per gold first, at most 40.
-- st = { lvl = "all" | nil (your level), slot = inventory slot | nil, q = search | nil } -> { { c = candidate, g = EP gain, price (copper),
-- per = EP per gold, slot = first inventory slot it fits, replaces = item id worn there | nil } }
function P.CheapList(st)
    st = st or {}
    local LV, M, list = ns.Level, ns.Market, {}
    local level = st.lvl == "all" and 60 or LV.PlayerLevel()
    for _, c in ipairs(LV.Candidates(level, LV.PlayerClass())) do
        local price = M and M.Price and tonumber((call(M.Price, c.id))) or nil
        if price and price > 0 and (not st.slot or P.Fits(c.id, st.slot)) then
            local g = LV.GainOf(c)
            if g and g > 0.05 and matches(c.id, st.q, c.src) then
                local slot = st.slot or P.TargetsOf(c.id)[1]
                list[#list + 1] = { c = c, g = g, price = price, per = g / math.max(price / 10000, 0.01), slot = slot, replaces = slot and P.Worn(slot) or nil }
            end
        end
    end
    table.sort(list, function(a, b) if a.per ~= b.per then return a.per > b.per end return a.c.id < b.c.id end)
    for i = #list, 41, -1 do list[i] = nil end
    return list
end

---------------------------------------------------------------- page
local V
function P.Refresh()
    if not V then return end
    ns.ArmoryView.cur = V -- row and chip clicks redraw this page
    local st = V.state
    local T = ns.Theme
    V.c1.Set((function()
        local l = {}
        for _, t in ipairs(P.TABS) do l[#l + 1] = { L[t[2]], st.tab == t[1], function() st.tab = t[1] end } end
        return l
    end)())
    V.c2.Set({ { L["All slots"], not st.slot, function() st.slot = nil end }, st.slot and { slotLabel(st.slot), true, function() end } or nil })
    V.c3.Set({ { L["My lvl"], st.lvl ~= "all", function() st.lvl = nil end }, { L["All"], st.lvl == "all", function() st.lvl = "all" end } })
    local sug = st.tab == "sug"
    V.c4.Set(sug and P.SourceChips() or {})
    V.c5.Set(sug and P.FilterChips() or {})
    V.rows = P.Rows(st)
    V.list.update(#V.rows)
    P.RefreshDetail()
    local LV = ns.Level
    local _, cls = call(_G.UnitClass, "player")
    local altKey, rec = LV.PlanTarget(), LV.PlanRec()
    local who, clsName = tostring(call(_G.UnitName, "player") or ""), tostring(call(_G.UnitClass, "player") or "")
    if rec then
        who = ns.Chars and ns.Chars.DisplayName and (select(2, ns.Chars.DisplayName(rec, altKey))) or tostring(rec.name or "?")
        cls = tostring(rec.class or ""):upper()
        clsName = cls:sub(1, 1) .. cls:sub(2):lower()
    end
    V.name:SetText(who .. "  " .. T.Hex("muted", string.format(L["Level %d %s"], LV.PlayerLevel(), clsName)))
    T.SetColor(V.name, T.ClassColor(cls))
    if V.who and V.who.SetText then V.who:SetText(rec and L["For: alt"] or L["For: me"]) end
    if V.portrait then V.portrait:SetShown(not rec) end
    V.spec:SetText(LV.SpecName() .. " v")
    local parts = {}
    for _, s in ipairs(P.Stats()) do
        parts[#parts + 1] = L[s[2]] .. " " .. T.Hex("gold", s[3] + s[4]) .. (s[4] ~= 0 and (" " .. T.Hex(s[4] > 0 and "green" or "red", string.format("(%+d)", s[4]))) or "")
    end
    V.stats:SetText(table.concat(parts, "   "))
    local enchEnv = ns.Enchants and ns.Enchants.Env() or nil
    for inv, b in pairs(V.slots) do
        local id, planned = P.SlotItem(inv)
        if id then
            local _, q, tex = ns.ArmoryView.ItemInfo(id)
            b.icon:SetItem(tex, q)
        else
            b.icon:SetItem("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. P.EMPTY[inv], nil)
        end
        b.id, b.planned = id, planned
        local et = not planned and ns.Enchants and ns.Enchants.SlotText(inv, enchEnv)
        b.ench:SetText(et and et.text or "")
        b.mark:SetShown(planned and true or false)
        if st.slot == inv then T.Backdrop(b.icon, T.C.bg, T.C.gold) end
    end
    if V.model and V.model.SetShown and V.model.shownFor ~= (rec and "alt" or "me") then V.model.shownFor = rec and "alt" or "me"; if rec then V.model:Hide() else V.model:Show() end end -- your model cannot wear an alt's gear
    if V.model and V.model:IsShown() then V.model:Load() end -- shown: SetUnit + the plan tried on; hidden: OnShow does it
end

-- chips (the Suggested list): a source per click (the same click again = any), then zone / solo / plan ahead
function P.SourceChips()
    local f = P.Finder()
    local function set(k) local n = P.Finder(); n.kind = k; P.SetFinder(n) end
    local tips = { vendor = "Sold by a merchant", quest = "A quest reward", drop = "Dropped by a boss or a mob", craft = "Made by a profession", rep = "Sold for reputation", ah = "Priced in your last auction house scan" }
    local out = { { L["Any source"], f.kind == nil, function() set(nil) end, L["Show every place you can get an upgrade"] } }
    for _, k in ipairs(P.KINDS) do
        out[#out + 1] = { L[k[2]], f.kind == k[1], function() set(f.kind ~= k[1] and k[1] or nil) end, L[tips[k[1]]] }
    end
    return out
end
function P.FilterChips()
    local f = P.Finder()
    local function set(key, v) local n = P.Finder(); n[key] = v; P.SetFinder(n) end
    local ah = f.ahead or 0
    return {
        { L["Here only"], f.zoneOnly == true, function() set("zoneOnly", not f.zoneOnly or nil) end, L["Only what you can get in this zone (dungeon drops stay)"] },
        { L["Solo"], f.solo == true, function() set("solo", not f.solo or nil) end, L["Leave out dungeon bosses and battlegrounds"] },
        { ah > 0 and string.format(L["Ahead +%.0f"], ah) or L["Ahead"], ah > 0, function()
            local nxt = P.AHEAD_STEPS[1]
            for i, v in ipairs(P.AHEAD_STEPS) do if v == ah then nxt = P.AHEAD_STEPS[i + 1] or P.AHEAD_STEPS[1] end end
            set("ahead", nxt)
        end, L["Plan ahead: also show gear that needs a few more levels (click to change)"] },
    }
end

-- the detail under the list: the picked item, every place nearest first, the money check, and the four buttons
local BTN = { go = { "Take Me There", "Put the arrow and the map pin on the nearest place" }, queue = { "Queue", "Add one craft to your craft queue" },
    pin = { "Pin", "Mark the place on your map" }, goal = { "Make goal", "Make it your next upgrade goal" } }
local ACT = { go = "TakeMeThere", queue = "QueueIt", pin = "PinIt", goal = "MakeGoal" }
local WHY = { ["no spot"] = "No map spot is known for this one yet", combat = "Not in combat", ["no goal module"] = "Upgrade goals are not available yet",
    ["not crafted"] = "Nobody you know crafts this", ["no way"] = "The arrow is not available" }
function P.RefreshDetail()
    if not (V and V.det) then return end
    local id = V.state.detail
    local T = ns.Theme
    V.detNote:SetText("")
    if not id then
        V.detName:SetText(L["Where to get it"]); V.detIcon:Hide()
        V.detText:SetText(T.Hex("muted", L["Click an item to see where you can get it."]))
        for _, b in pairs(V.detBtns) do b:Hide() end
        return
    end
    local name, q, tex = ns.ArmoryView.ItemInfo(id)
    V.detIcon:SetItem(tex, q); V.detIcon:Show()
    V.detName:SetText(name or ("item " .. id))
    T.SetColor(V.detName, T.QualityColor(q or 1))
    local d = P.Detail(id)
    local lines = {}
    for i, l in ipairs(d.lines) do if i <= 4 then lines[#lines + 1] = (d.places[i].here and T.Hex("green", l) or l) end end
    if #lines == 0 then lines[1] = T.Hex("muted", L["No place known for this one"]) end
    if d.needText then lines[#lines + 1] = T.Hex("red", d.needText) end
    V.detText:SetText(table.concat(lines, "\n"))
    local show = {}
    for _, k in ipairs(P.Buttons(id)) do show[k] = true end
    local prev
    for _, k in ipairs({ "go", "queue", "pin", "goal" }) do
        local b = V.detBtns[k]
        if show[k] then
            b:ClearAllPoints()
            if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("BOTTOMLEFT", 6, 6) end
            b:Show(); prev = b
        else b:Hide() end
    end
end
local function detailButtons(det)
    local T = ns.Theme
    V.detBtns = {}
    for _, k in ipairs({ "go", "queue", "pin", "goal" }) do
        local b = T.Button(det, L[BTN[k][1]], k == "go" and 104 or 74, function()
            local id = V.state.detail
            if not id then return end
            local ok, why = P[ACT[k]](id)
            V.detNote:SetText(ok and "" or T.Hex("muted", L[WHY[why] or "That did not work"]))
        end, false, 20)
        b.tip = L[BTN[k][2]]
        V.detBtns[k] = b
    end
end

local function slotButton(parent, inv)
    local T = ns.Theme
    local b = _G.CreateFrame("Button", nil, parent)
    b:SetSize(30, 30)
    b.icon = T.Icon(b, 30); b.icon:SetPoint("CENTER")
    b.plus = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.plus:SetPoint("BOTTOMRIGHT", -1, 1); b.plus:SetText("+")
    b.ench = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.ench:SetPoint("TOP", b, "BOTTOM", 0, 1)
    b.mark = T.Fill(b, T.C.gold, "OVERLAY"); b.mark:SetSize(5, 5); b.mark:SetPoint("TOPLEFT", 2, -2); b.mark:Hide()
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:SetScript("OnClick", function(self, btn)
        local st = V.state
        local E = ns.Enchants
        if btn == "LeftButton" and E and E.Enchantable(inv) and call(_G.IsShiftKeyDown) then P.EnchantToggle(inv)
        elseif btn == "LeftButton" and E and E.Enchantable(inv) and call(_G.IsControlKeyDown) then P.EnchantQueue(inv)
        elseif btn == "RightButton" then P.Plan()[inv] = nil -- back to what you wear
        else st.slot = st.slot ~= inv and inv or nil; st.tab = st.tab or "sug" end
        P.Refresh()
    end)
    b:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not G then return end
        G:SetOwner(self, "ANCHOR_RIGHT")
        if self.id then pcall(G.SetHyperlink, G, "item:" .. self.id) else G:AddLine(slotLabel(inv), 1, 1, 1) end
        for _, l in ipairs(P.EnchantLines(inv)) do G:AddLine(l, 0.95, 0.72, 0.22, true) end
        G:AddLine(self.planned and L["Planned. Right-click: back to what you wear"] or L["Click: pick an item for this slot"], 0.6, 0.63, 0.68, true)
        G:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    return b
end

function P.Build(pane)
    local T, AV = ns.Theme, ns.ArmoryView
    V = { state = { tab = "sug" }, slots = {} }
    P.BindPane(pane)
    V.Refresh = function() P.Refresh() end
    AV.cur = V
    -- header: portrait, name + level + class, spec button, Reset; the stats bar below
    V.portrait = pane:CreateTexture(nil, "ARTWORK"); V.portrait:SetSize(32, 32); V.portrait:SetPoint("TOPLEFT", 0, 0)
    pcall(_G.SetPortraitTexture, V.portrait, "player")
    V.name = T.Heading(pane, "", 13); V.name:SetPoint("TOPLEFT", 38, -2)
    V.spec = T.Button(pane, "", 110, function()
        local LV = ns.Level
        local cur = LV.SpecPick()
        local SW = ns.StatWeights
        local max = SW and #SW.Specs(LV.PlayerClass()) or 3 -- druids have a 4th pick: Feral Tank
        LV.SetSpecPick(cur == nil and 1 or (cur < max and cur + 1 or nil))
        P.Refresh()
    end, false, 18)
    V.spec:SetPoint("TOPLEFT", 38, -18)
    V.spec.tip = L["Spec for the suggestions: the plan's weights, then each tree's default weights"]
    local reset = T.Button(pane, L["Reset"], 60, function() P.Reset(); P.Refresh() end, false, 18); reset:SetPoint("LEFT", V.spec, "RIGHT", 4, 0)
    reset.tip = L["Clear the planned items: back to what you wear"]
    V.reset = reset
    V.who = T.Button(pane, L["For: me"], 80, function() P.CycleAlt() end, false, 18); V.who:SetPoint("LEFT", reset, "RIGHT", 4, 0)
    V.who.tip = L["Plan gear for another of your characters: click to cycle through them. Their class, level, stats, gear and bags come from what was saved when you last played them; it ends when you leave this tab."]
    if pane.HookScript and not pane.torporAltHide then -- one hook per pane, however often the pane is rebuilt
        pane.torporAltHide = true
        pane:HookScript("OnHide", function() if ns.Level.PlanTarget() then ns.Level.PlanFor(nil) end end)
    end
    local wb = T.Button(pane, L["Weights"], 64, function() if ns.UI and ns.UI.Open then ns.UI.Open("weights") end end, false, 18); wb:SetPoint("LEFT", V.who, "RIGHT", 4, 0)
    wb.tip = L["Edit the stat weights: profiles, import and export"]
    V.weightsBtn = wb
    V.stats = T.Text(pane, "", T.C.text); V.stats:SetPoint("TOPLEFT", 0, -40); V.stats:SetPoint("RIGHT", pane, "RIGHT", 0, 0); V.stats:SetWordWrap(false)
    -- paper doll: slot columns around the model, weapons below
    local doll = _G.CreateFrame("Frame", nil, pane)
    doll:SetPoint("TOPLEFT", 0, -58); doll:SetSize(196, 8 * 32 + 36)
    for i, inv in ipairs(P.LEFT) do local b = slotButton(doll, inv); b:SetPoint("TOPLEFT", 0, -(i - 1) * 32); V.slots[inv] = b end
    for i, inv in ipairs(P.RIGHT) do local b = slotButton(doll, inv); b:SetPoint("TOPRIGHT", 0, -(i - 1) * 32); V.slots[inv] = b end
    for i, inv in ipairs(P.BOTTOM) do local b = slotButton(doll, inv); b:SetPoint("BOTTOMLEFT", 48 + (i - 1) * 34, 0); V.slots[inv] = b end
    V.model = AV.Model(doll, 196 - 68, 8 * 32 + 36 - 40, function(m) for _, id in pairs(P.Plan()) do m:TryOn("item:" .. id) end end)
    if V.model then V.model:SetPoint("TOP", 0, 0) end
    -- the list: tabs, slot / level filters + search, rows
    local right = _G.CreateFrame("Frame", nil, pane)
    right:SetPoint("TOPLEFT", 206, -58); right:SetPoint("BOTTOMRIGHT", 0, 0)
    V.c1 = AV.Chips(V, right, 0)
    V.c2 = AV.Chips(V, right, -24)
    local lvl = _G.CreateFrame("Frame", nil, right); lvl:SetPoint("TOPLEFT", 150, -24); lvl:SetSize(100, 20)
    V.c3 = AV.Chips(V, lvl, 0)
    V.c4 = AV.Chips(V, right, -48) -- F394: source chips, then the where-to-get filters
    V.c5 = AV.Chips(V, right, -72)
    local okS, sb = pcall(_G.CreateFrame, "EditBox", nil, right, "SearchBoxTemplate")
    if not okS then sb = _G.CreateFrame("EditBox", nil, right, "InputBoxTemplate") end
    sb:SetSize(110, 20); sb:SetPoint("TOPRIGHT", -4, -24); sb:SetAutoFocus(false)
    if sb.HookScript then sb:HookScript("OnTextChanged", function(self) V.state.q = self:GetText() or ""; P.Refresh() end) end
    sb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    V.search = sb
    V.list = ns.Panels.NewList(right, "TorporSimPlannerList", 8, AV.ROWH, AV.MakeRow, function(r, i) AV.Bind(r, V.rows[i], i) end, 0, -98, 300).fill(22, 116)
    -- the where-to-get detail sits under the list (no new window)
    local det = _G.CreateFrame("Frame", nil, right)
    det:SetPoint("BOTTOMLEFT", 0, 0); det:SetPoint("BOTTOMRIGHT", -22, 0); det:SetHeight(110)
    T.Backdrop(det, T.C.panel, T.C.border)
    V.det = det
    V.detIcon = T.Icon(det, 24); V.detIcon:SetPoint("TOPLEFT", 6, -6)
    V.detName = T.Heading(det, "", 12); V.detName:SetPoint("TOPLEFT", 36, -10)
    V.detText = T.Text(det, "", T.C.text); V.detText:SetPoint("TOPLEFT", 6, -34); V.detText:SetPoint("RIGHT", det, "RIGHT", -6, 0); V.detText:SetJustifyH("LEFT")
    V.detNote = T.Text(det, "", T.C.muted); V.detNote:SetPoint("BOTTOMRIGHT", -6, 10)
    detailButtons(det)
    P.Refresh()
end

---------------------------------------------------------------- John tools (F300): an index, never a name; nothing of the alt comes back
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("planner.for_alt", { kind = "action", desc = "Plan gear for one of your other characters by number (0 = back to this character); the alt's data stays on this computer",
        args = { n = { type = "number", req = true, min = 0, max = 100 } }, returns = "{ ok, alts, reason? }",
        run = function(a)
            local list, n = P.AltList(), math.floor(a.n)
            if n == 0 then P.ForAlt(nil); return { ok = true, alts = #list } end
            if not P.PaneShown() then return { ok = false, reason = "open the Gear Planner tab first", alts = #list } end
            local r = list[n]
            return { ok = r ~= nil and P.ForAlt(r.key) or false, alts = #list }
        end })
    Tools.Register("planner.upgrades", { kind = "read", desc = "How many slots have an upgrade for the character being planned, and the biggest gain in percent",
        returns = "{ alt, n, best }", run = function()
            local LV, n, best = ns.Level, 0, 0
            for _, r in ipairs(LV.Rows(LV.PlayerLevel())) do
                if r.best then n = n + 1; if (r.best.pct or 0) > best then best = r.best.pct end end
            end
            return { alt = LV.PlanTarget() ~= nil, n = n, best = tonumber(string.format("%.1f", best)) }
        end })

    -- F394: the where-to-get sheet. Counts and flags only: no names, no gold, no alt data in any result.
    local function entry(n) return P.WhereList({})[math.floor(n)] end
    Tools.Register("planner.where_counts", { kind = "read", desc = "How many upgrades each source kind offers under the current where-to-get filters (counts only)",
        returns = "{ vendor, quest, drop, craft, rep, ah, total }", run = function()
            local out, list = { vendor = 0, quest = 0, drop = 0, craft = 0, rep = 0, ah = 0 }, nil
            local f = P.Finder()
            P.SetFinder({ zoneOnly = f.zoneOnly, solo = f.solo, ahead = f.ahead }) -- every kind, the other filters kept
            local okl, l = pcall(P.WhereList, {})
            P.SetFinder(f) -- always put the saved filters back
            list = okl and l or {}
            for _, e in ipairs(list) do
                local seen = {}
                for _, k in ipairs(e.kinds) do if out[k] and not seen[k] then seen[k] = true; out[k] = out[k] + 1 end end
            end
            out.total = #list
            return out
        end })
    Tools.Register("planner.where_filter", { kind = "action", desc = "Set the where-to-get filters on the Suggested list: source kind, this zone only, solo only, plan ahead 0-10 levels",
        args = { kind = { type = "enum", values = { "all", "vendor", "quest", "drop", "craft", "rep", "ah" } }, zone = { type = "boolean" }, solo = { type = "boolean" },
            ahead = { type = "number", min = 0, max = 10 } }, returns = "{ ok, n }",
        run = function(a)
            local f = P.Finder()
            P.SetFinder({ kind = a.kind == nil and f.kind or (a.kind ~= "all" and a.kind or nil), zoneOnly = a.zone == nil and f.zoneOnly or a.zone,
                solo = a.solo == nil and f.solo or a.solo, ahead = a.ahead == nil and f.ahead or a.ahead })
            if P.PaneShown() then P.Refresh() end
            return { ok = true, n = #P.WhereList({}) }
        end })
    Tools.Register("planner.where_go", { kind = "action", desc = "Take me there: put the map pin and arrow on the n-th upgrade of the filtered where-to-get list",
        args = { n = { type = "number", req = true, min = 1, max = 60 } }, returns = "{ ok }",
        run = function(a) local e = entry(a.n); return { ok = e ~= nil and P.TakeMeThere(e.c.id) == true } end })
    Tools.Register("planner.where_queue", { kind = "action", desc = "Add the n-th upgrade of the filtered where-to-get list to the craft queue when it is crafted (the queue is data; crafting stays a click)",
        args = { n = { type = "number", req = true, min = 1, max = 60 } }, returns = "{ ok }",
        run = function(a) local e = entry(a.n); return { ok = e ~= nil and P.QueueIt(e.c.id) == true } end })
    Tools.Register("planner.where_short", { kind = "read", desc = "Whether you are short of money for the n-th upgrade of the filtered where-to-get list (a flag, never the amount)",
        args = { n = { type = "number", req = true, min = 1, max = 60 } }, returns = "{ ok, known, short }",
        run = function(a)
            local e = entry(a.n)
            if not e then return { ok = false } end
            local d = P.Detail(e.c.id)
            return { ok = true, known = d.price ~= nil, short = d.need ~= nil }
        end })
end

-- the alt pick never outlives the session or a loading screen
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGOUT", "PLAYER_ENTERING_WORLD" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Planner.AltEnd", function()
        if ns.Level.PlanTarget() then
            ns.Level.PlanFor(nil)
            if V and V.name and paneRef and paneRef.IsShown and paneRef:IsShown() then P.Refresh() end -- the Gear pane drops back to you
        end
    end))
end

if ns.On then ns.On("GEAR", function() if V and ns.UI and ns.UI.Refresh then ns.UI.Refresh() end end) end

return P
