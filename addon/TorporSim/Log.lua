-- TorporSim: event recorders into TorporSimCharDB.log, read by Progress.lua. Lua 5.1 only.
-- log = { kills = {{name,zone,at}}, loot = {{id,zone,src?,at}}, xpZones = {{zone,lvl,xp,secs,day}},
--         trainer = { at, services = {{name,rank,level,cost}} }, bank = {{id,n,count,cons?}},
--         killTotals = { ["zone\tname"] = n } (4.14: lifetime boss kills, never trimmed; seeded once from the kills list) }.
-- Capped (oldest dropped first) and only the last 30 days of kills/loot/xpZones kept. Every client call is under pcall;
-- the event handlers only append to tables (no work beyond that in combat). Kills: ENCOUNTER_END only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = {}
ns.Log = L

local CAP = { kills = 200, loot = 300, xpZones = 300, services = 150, bank = 400 }
local DAYS, SRC_WINDOW, GAP = 30 * 86400, 60, 600
local GOOD = { ["1eff00"] = true, ["0070dd"] = true, ["a335ee"] = true, ["ff8000"] = true, ["e6cc80"] = true } -- green and up

local function call(name, ...)
    local t, k = name:match("^(.-)%.(.+)$") -- "C_Spell.Name": a namespaced function
    local f = t and type(_G[t]) == "table" and _G[t][k] or _G[name]
    if type(f) ~= "function" then return end
    local r = { pcall(f, ...) }
    if not r[1] then return end
    return unpack(r, 2, table.maxn(r)) -- keep nils in the middle (GetTrainerServiceInfo has holes)
end
local function now() return tonumber((call("time"))) or os.time() end
local function dayOf(t) return (_G.date or os.date)("%Y-%m-%d", t) end
local function zone() return call("GetRealZoneText") or call("GetZoneText") or "" end

local function db()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then c = {}; _G.TorporSimCharDB = c end
    if type(c.log) ~= "table" then c.log = {} end
    local g = c.log
    for _, k in ipairs({ "kills", "loot", "xpZones", "bank" }) do
        if type(g[k]) ~= "table" then g[k] = {} end
    end
    if type(g.trainer) ~= "table" then g.trainer = { services = {} } end
    if type(g.killTotals) ~= "table" then -- first run on 4.14: count the kills already logged
        g.killTotals = {}
        for _, v in ipairs(g.kills) do
            if type(v) == "table" and v.name then local key = tostring(v.zone or "") .. "\t" .. tostring(v.name); g.killTotals[key] = (g.killTotals[key] or 0) + 1 end
        end
    end
    return g
end

local function trim(list, cap, keep)
    local out = {}
    for _, v in ipairs(list) do if keep(v) then out[#out + 1] = v end end
    while #out > cap do table.remove(out, 1) end
    for i = 1, math.max(#list, #out) do list[i] = out[i] end
end

local function prune()
    local g, t = db(), now()
    local cut, cutDay = t - DAYS, dayOf(t - DAYS)
    local function recent(v) return (tonumber(v.at) or 0) >= cut end
    trim(g.kills, CAP.kills, recent)
    trim(g.loot, CAP.loot, recent)
    trim(g.xpZones, CAP.xpZones, function(v) return tostring(v.day) >= cutDay end)
    trim(g.bank, CAP.bank, function() return true end)
    trim(g.trainer.services, CAP.services, function() return true end)
    return g
end

function L.Get() return prune() end

-- XP / seconds per zone, level and day
local st = {}
local function xpNow() return tonumber((call("UnitXP"))), tonumber((call("UnitXPMax"))) end
local function flush(withXp)
    local t = now()
    local cur, max = xpNow()
    local xp = 0
    if withXp and cur and st.xp then xp = (cur >= st.xp) and (cur - st.xp) or ((st.max or max or 0) - st.xp + cur) end
    local secs = st.t and math.min(math.max(t - st.t, 0), GAP) or 0
    local z = st.zone or zone()
    local lvl = tonumber((call("UnitLevel", "player"))) or 0
    st.t, st.xp, st.max = t, cur or st.xp, max or st.max
    st.zone = zone()
    if xp <= 0 and secs <= 0 then return end
    local g, day = db(), dayOf(t)
    for _, r in ipairs(g.xpZones) do
        if r.zone == z and r.lvl == lvl and r.day == day then r.xp = r.xp + xp; r.secs = r.secs + secs; return end
    end
    g.xpZones[#g.xpZones + 1] = { zone = z, lvl = lvl, xp = xp, secs = secs, day = day }
end

local function lastKill(t)
    local k = db().kills
    local v = k[#k]
    if v and t - v.at <= SRC_WINDOW and t >= v.at then return v.name end
end

local function scanBank()
    local by, list = {}, {}
    for _, bag in ipairs(ns.BankBagIDs()) do
        for slot = 1, tonumber((ns.Compat.BagSlots(bag))) or 0 do
            local link = ns.Compat.BagLink(bag, slot)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local count = ns.Compat.BagCount(bag, slot)
                local r = by[id]
                if not r then
                    local nm, _, _, _, _, ty = ns.Compat.ItemInfo(id)
                    r = { id = id, n = nm or link:match("%[(.-)%]") or "", count = 0, cons = (ty == "Consumable") or nil }
                    by[id] = r
                    list[#list + 1] = r
                end
                r.count = r.count + (tonumber(count) or 1)
            end
        end
    end
    db().bank = list
end

-- F042: the one trainer scan (Butler calls it too). Forever returns the service kind 2nd, Classic 3rd: take the first return
-- that is a kind word; the rank is the first other string (no icon path); level from GetTrainerServiceLevelReq, else the 4th
-- return. A row with no kind but a level counts by level (seen at profession trainers); no kind and no level = header.
-- -> {{name, rank, level, cost, state, spellId?}} to train (available/unavailable), plus every row with a spell id for the catalog
local KIND = { available = true, unavailable = true, used = true, header = true }
function L.TrainerServices()
    local svc, all, me = {}, {}, tonumber((call("UnitLevel", "player"))) or 1
    for i = 1, math.min(tonumber((call("GetNumTrainerServices"))) or 0, 200) do
        local r = { call("GetTrainerServiceInfo", i) }
        local name, kind, rank = r[1], nil, nil
        for j = 2, 6 do
            local v = r[j]
            if type(v) == "string" then
                if KIND[v] then kind = kind or v elseif not rank and not v:find("\\", 1, true) then rank = v end
            end
        end
        local lv = tonumber((call("GetTrainerServiceLevelReq", i))) or tonumber(r[4]) or 0
        if not kind and lv > 0 then kind = lv <= me and "available" or "unavailable" end
        if type(name) == "string" and name ~= "" and kind and kind ~= "header" then
            local tip = call("C_TooltipInfo.GetTrainerService", i)
            local s = { name = name, rank = rank or "", level = lv, cost = tonumber((call("GetTrainerServiceCost", i))) or 0, state = kind, index = i,
                spellId = type(tip) == "table" and tonumber(tip.id) or nil }
            all[#all + 1] = s
            if kind ~= "used" then svc[#svc + 1] = s end
        end
    end
    return svc, all
end

-- F170 patch-change detector: what a merchant or trainer shows now against what was seen before. TorporSimDB.patchChanges =
-- {{kind = "vendor" | "trainer_cost" | "trainer_level" | "trainer_new", id, name?, old?, new, npc?, at}}, newest last, max 100.
-- The first sight of a price or a trainer is never a change. Merchant prices already include reputation discounts (ponytail:
-- a rank-up reads as a price change until the player sees it twice).
local PATCH_MAX = 100
local function patchList()
    local a = _G.TorporSimDB
    if type(a) ~= "table" then a = {}; _G.TorporSimDB = a end
    if type(a.patchChanges) ~= "table" then a.patchChanges = {} end
    return a.patchChanges
end
function L.PatchChanges() return patchList() end
function L.NotePatch(c)
    local l = patchList()
    c.at = c.at or now()
    l[#l + 1] = c
    while #l > PATCH_MAX do table.remove(l, 1) end
end
function L.ClearPatch() local l = patchList(); for i = #l, 1, -1 do l[i] = nil end end
-- Crafts.ReadMerchant calls this before it overwrites vendorSeen[id] (copper per item)
function L.NoteVendor(id, old, new)
    if old and new and old ~= new then
        L.NotePatch({ kind = "vendor", id = id, old = old, new = new, npc = call("UnitName", "npc") })
    end
end

-- TorporSimDB.trainerCatalog[CLASS][spellId] = {name, rank, level, cost}: every class trainer seen on any character of that
-- class, so "Train next" can price the next levels before you visit. Capped at 400 per class (highest levels dropped first).
local function feedCatalog(all)
    local _, cls = call("UnitClass", "player")
    local a = _G.TorporSimDB
    if type(cls) ~= "string" or type(a) ~= "table" then return end
    a.trainerCatalog = type(a.trainerCatalog) == "table" and a.trainerCatalog or {}
    local c = type(a.trainerCatalog[cls]) == "table" and a.trainerCatalog[cls] or {}
    a.trainerCatalog[cls] = c
    local n = 0
    for _ in pairs(c) do n = n + 1 end
    local seenBefore = n > 0
    for _, s in ipairs(all) do
        if s.spellId and (c[s.spellId] or n < 400) then
            local o = c[s.spellId]
            if o then
                if o.cost ~= s.cost then L.NotePatch({ kind = "trainer_cost", id = s.spellId, name = s.name, old = o.cost, new = s.cost }) end
                if o.level ~= s.level then L.NotePatch({ kind = "trainer_level", id = s.spellId, name = s.name, old = o.level, new = s.level }) end
            elseif seenBefore then
                L.NotePatch({ kind = "trainer_new", id = s.spellId, name = s.name, new = s.cost })
            end
            if not c[s.spellId] then n = n + 1 end
            c[s.spellId] = { name = s.name, rank = s.rank, level = s.level, cost = s.cost }
        end
    end
end

-- the "Train next" plan from the catalog for this class: spells not known at level..level+2
-- -> {nowN, nowCost, nextN, nextCost, short (copper still missing, 0 = affordable), rows = {{name, rank, level, cost}}} | nil
function L.TrainNext(level, money)
    local a, _, cls = _G.TorporSimDB, call("UnitClass", "player")
    local c = type(a) == "table" and type(a.trainerCatalog) == "table" and a.trainerCatalog[cls]
    if type(c) ~= "table" or next(c) == nil then return nil end
    level = tonumber(level) or 1
    local p = { nowN = 0, nowCost = 0, nextN = 0, nextCost = 0, rows = {} }
    local known, top = {}, {} -- a rank below a known rank counts as known (trainer-planner 4.2)
    for id, s in pairs(c) do
        known[id] = call("C_SpellBook.IsSpellKnown", id) and true or false
        if known[id] then top[s.name] = math.max(top[s.name] or 0, tonumber(s.level) or 0) end
    end
    for id, s in pairs(c) do
        local lv = tonumber(s.level) or 0
        if lv <= level + 2 and not known[id] and not (top[s.name] and top[s.name] >= lv) then
            if lv <= level then p.nowN, p.nowCost = p.nowN + 1, p.nowCost + (tonumber(s.cost) or 0)
            else p.nextN, p.nextCost = p.nextN + 1, p.nextCost + (tonumber(s.cost) or 0) end
            p.rows[#p.rows + 1] = { name = s.name, rank = s.rank, level = lv, cost = tonumber(s.cost) or 0, spellId = id }
        end
    end
    table.sort(p.rows, function(x, y) if x.level ~= y.level then return x.level < y.level end; return tostring(x.name) < tostring(y.name) end)
    p.short = math.max(0, p.nowCost + p.nextCost - (tonumber(money) or 0))
    return p
end

local function scanTrainer()
    if call("IsTradeskillTrainer") then return end -- the class trainer only (Butler did this already)
    local svc, all = L.TrainerServices()
    db().trainer = { at = now(), services = svc }
    feedCatalog(all)
end
L.ScanTrainer = scanTrainer

local H = {}
function H.ENCOUNTER_END(_, name, _, _, success)
    if success ~= 1 then return end
    local g, z = db(), zone()
    g.kills[#g.kills + 1] = { name = name, zone = z, at = now() }
    local key = z .. "\t" .. tostring(name)
    if g.killTotals[key] or ns.Log.KeyCount() < 1500 then g.killTotals[key] = (g.killTotals[key] or 0) + 1 end -- bounded SavedVariables: new zone/boss keys stop at 1500
end
function H.CHAT_MSG_LOOT(msg, _, _, _, _, _, _, _, _, _, _, guid)
    if type(msg) ~= "string" then return end
    if guid and guid ~= "" and guid ~= call("UnitGUID", "player") then return end -- other players' loot
    local color, id = msg:match("|c%x%x(%x%x%x%x%x%x)|Hitem:(%d+)")
    if not (color and GOOD[color]) then return end
    local t = now()
    local g = db()
    g.loot[#g.loot + 1] = { id = tonumber(id), zone = zone(), src = lastKill(t), at = t }
end
function H.PLAYER_XP_UPDATE() flush(true) end
function H.ZONE_CHANGED_NEW_AREA() flush(false) end
function H.PLAYER_LOGOUT() flush(false); prune() end -- bound SavedVariables even if the player never exports
function H.PLAYER_ENTERING_WORLD() flush(false); prune() end
function H.BANKFRAME_OPENED() scanBank() end
function H.TRAINER_SHOW() scanTrainer() end

function L.OnEvent(event, ...)
    local h = H[event]
    if h then pcall(h, ...) end
end

-- start tracking XP from load so the first delta is right
do local c, m = xpNow(); st.xp, st.max, st.t = c, m, now(); st.zone = zone() end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for e in pairs(H) do pcall(f.RegisterEvent, f, e) end -- an event the client does not know raises
    f:SetScript("OnEvent", function(_, e, ...) L.OnEvent(e, ...) end)
    L.frame = f
end

-- {{zone, name, n}} for the export: lifetime boss kills, biggest first, max 600
function L.KillTotals()
    local out = {}
    for key, n in pairs(db().killTotals) do
        local z, name = key:match("^(.-)\t(.*)$")
        if name and name ~= "" and tonumber(n) and n >= 1 then out[#out + 1] = { zone = z, name = name, n = n } end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end; return a.zone .. a.name < b.zone .. b.name end)
    while #out > 600 do table.remove(out) end
    return out
end

function L.KeyCount() local c = 0; for _ in pairs(db().killTotals) do c = c + 1 end; return c end
