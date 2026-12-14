-- TorporSim: BiS lists per spec and phase (the imported plans: their sim `set` plus the optional named `bis` lists, e.g. "Phase 1",
-- "Pre-BiS"), owned check marks, "x/16" progress, and the "BiS for <spec>" tooltip line. UX inspired by OneForAll by Smoergi.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.BiS = B

local PAPERDOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

local byItem
-- every list: {spec, name, set = {["slot"] = itemId}}; the active plan's spec first
local lists
function B.Lists()
    if lists then return lists end
    lists = {}
    local db = _G.TorporSimDB
    local cur = db and db.plan
    local plans, seen = {}, {}
    if cur then plans[1] = cur; seen[cur] = true end
    local keys = {}
    for k in pairs(type(db) == "table" and type(db.plans) == "table" and db.plans or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    local mine = ns.Level and ns.Level.PlayerClass and ns.Level.Real(ns.Level.PlayerClass) or ""
    for _, k in ipairs(keys) do -- plans are keyed "class:spec": only your class's (the active plan is always first)
        local p = db.plans[k]
        local cls = type(k) == "string" and k:match("^([^:]*):") or nil
        if type(p) == "table" and not seen[p] and (mine == "" or not cls or cls == mine) then seen[p] = true; plans[#plans + 1] = p end
    end
    for _, id in ipairs(B.MyIds()) do lists[#lists + 1] = B.ListOf(B.Get(id)) end -- 4.20: your own ranked lists first after the plan's
    for _, p in ipairs(plans) do
        local spec = (p.meta and p.meta.spec) or "?"
        if type(p.set) == "table" and next(p.set) then lists[#lists + 1] = { spec = spec, name = L["Sim BiS"], set = p.set } end
        for _, b in ipairs(type(p.bis) == "table" and p.bis or {}) do lists[#lists + 1] = { spec = spec, name = b.name, set = b.set } end
    end
    return lists
end
local otherIdx
local function invalidate() lists, byItem, otherIdx = nil, nil, nil end
B.Invalidate = invalidate

---------------------------------------------------------------- 4.20 F243: your own ranked lists (naowh-bis-deltas A, I)
-- TorporSimDB.bis_lists[class] = { n = counter, [id] = { id, name, spec, auto, slots = { ["slot"] = { itemId, ... } }, kept = { ["slot"] = true } } }
-- (index 1 = BiS, 2 = second, the rest backups); TorporSimCharDB.bisUse = the list your drop alert and roll badge read.
local MAXPICKS, MAXLISTS = 10, 30
local TWIN = { ["12"] = "11", ["14"] = "13" } -- ring 2 / trinket 2 never repeat ring 1 / trinket 1
local SLOTS = {}
for _, sl in ipairs(PAPERDOLL) do SLOTS[tostring(sl)] = true end
local function cls() return ns.Level and ns.Level.PlayerClass and ns.Level.Real(ns.Level.PlayerClass) or "" end
local function store()
    local db = _G.TorporSimDB
    if type(db) ~= "table" then db = {}; _G.TorporSimDB = db end
    if type(db.bis_lists) ~= "table" then db.bis_lists = {} end
    local c = cls()
    if c == "" then return { n = 0 } end -- before login (no class yet): nothing is written
    if type(db.bis_lists[c]) ~= "table" then db.bis_lists[c] = { n = 0 } end
    return db.bis_lists[c]
end
-- names in chat, tooltips and share strings: no escape character or field separators, at most 40 characters
function B.SafeName(n) return (tostring(n or ""):gsub("[|;=/]", " "):sub(1, 40)) end
function B.Get(id) local l = store()[id]; return type(l) == "table" and l or nil end
function B.MyIds()
    local out = {}
    for k, l in pairs(store()) do if type(l) == "table" and type(l.slots) == "table" then out[#out + 1] = k end end
    table.sort(out, function(a, b) local x, y = store()[a], store()[b]; if (x.auto and 1 or 0) ~= (y.auto and 1 or 0) then return x.auto and true or false end return a < b end)
    return out
end
-- the tab / Rolls / tooltip view of an own list: set = the first pick per slot
function B.ListOf(l)
    local set = {}
    for sl, picks in pairs(l.slots) do if picks[1] then set[sl] = picks[1] end end
    return { spec = l.spec or "?", name = l.name, set = set, slots = l.slots, mine = l.id, auto = l.auto }
end
-- a new list (from: a slot -> itemId set, e.g. the plan's sim set; each slot gets its own table) -> id | nil (too many lists)
function B.NewList(name, from, auto)
    if ns.Level and ns.Level.PlanTarget() then return ns.Level.Real(B.NewList, name, from, auto) end
    local s = store()
    if #B.MyIds() >= MAXLISTS then return nil end
    s.n = (tonumber(s.n) or 0) + 1
    local id = "L" .. s.n
    local LV = ns.Level
    local l = { id = id, name = B.SafeName(name), spec = LV and LV.SpecName and LV.SpecName() or "?", auto = auto or nil, slots = {}, kept = {} }
    for sl, v in pairs(type(from) == "table" and from or {}) do if SLOTS[tostring(sl)] and tonumber(v) then l.slots[tostring(sl)] = { tonumber(v) } end end
    s[id] = l
    invalidate()
    return id
end
function B.Delete(id)
    store()[id] = nil
    local c = _G.TorporSimCharDB
    if type(c) == "table" and c.bisUse == id then c.bisUse = nil end
    invalidate()
end
local function touched(l, sl) if l.auto then l.kept = l.kept or {}; l.kept[sl] = true end; invalidate() end
local function has(t, id) for i, v in ipairs(t or {}) do if v == id then return i end end end
function B.AddPick(l, slot, id)
    local sl = tostring(slot)
    id = tonumber(id)
    if not (l and SLOTS[sl] and id) then return false end
    l.slots[sl] = l.slots[sl] or {}
    local t = l.slots[sl]
    if has(t, id) or #t >= MAXPICKS or (TWIN[sl] and has(l.slots[TWIN[sl]], id)) then return false end
    t[#t + 1] = id
    touched(l, sl)
    return true
end
function B.MovePick(l, slot, i, dir)
    local t = l and l.slots[tostring(slot)]
    local j = i + dir
    if not (t and t[i] and t[j]) then return false end
    t[i], t[j] = t[j], t[i]
    touched(l, tostring(slot))
    return true
end
function B.RemovePick(l, slot, i)
    local t = l and l.slots[tostring(slot)]
    if not (t and t[i]) then return false end
    table.remove(t, i)
    touched(l, tostring(slot))
    return true
end
-- the list in use (drop alert, roll badge): your pick, else your first own list
function B.Use(id) if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end; _G.TorporSimCharDB.bisUse = id; invalidate() end
function B.InUse()
    local c = _G.TorporSimCharDB
    local id = type(c) == "table" and c.bisUse
    if id and B.Get(id) then return B.Get(id) end
    local ids = B.MyIds()
    return ids[1] and B.Get(ids[1]) or nil
end
-- rank of an item on the list in use (1 = BiS) and that list's name; plan lists count as rank 1 when you have no own list
function B.RankOf(id)
    id = tonumber(id)
    if not id then return nil end
    local l = B.InUse()
    if l then
        for _, picks in pairs(l.slots) do local i = has(picks, id); if i then return i, l.name end end
        return nil
    end
    for _, x in ipairs(B.Lists()) do for _, v in pairs(x.set) do if tonumber(v) == id then return 1, x.name end end end
end

---------------------------------------------------------------- 4.20 F249: other specs' ranks (naowh-bis-deltas F)
-- item id -> { {class, spec, rank} } over every plan we hold (any class: sim set and named lists rank 1) and every class's own ranked
-- lists (index = rank); the best rank per class+spec. Built on first use, dropped with the lists (PLAN / list edits).
local function otherIndex()
    if otherIdx then return otherIdx end
    local idx, best = {}, {}
    local function put(class, spec, id, rank)
        id, rank = tonumber(id), tonumber(rank)
        if not (id and rank and type(class) == "string" and class ~= "" and type(spec) == "string" and spec ~= "") then return end
        local k = class .. ":" .. spec .. ":" .. id
        if best[k] and best[k].rank <= rank then return end
        if best[k] then best[k].rank = rank; return end
        local e = { class = class, spec = spec, rank = rank }
        best[k] = e
        idx[id] = idx[id] or {}
        table.insert(idx[id], e)
    end
    local db = _G.TorporSimDB
    if type(db) == "table" then
        for k, p in pairs(type(db.plans) == "table" and db.plans or {}) do
            local class = type(k) == "string" and k:match("^([^:]*):") or nil
            if type(p) == "table" and class and class ~= "?" then
                local spec = (type(p.meta) == "table" and p.meta.spec) or k:match(":(.*)$")
                if spec == "?" then spec = nil end
                for _, v in pairs(type(p.set) == "table" and p.set or {}) do put(class, spec, v, 1) end
                for _, b in ipairs(type(p.bis) == "table" and p.bis or {}) do
                    for _, v in pairs(type(b) == "table" and type(b.set) == "table" and b.set or {}) do put(class, spec, v, 2) end -- named phase / Pre-BiS lists rank below the sim set
                end
            end
        end
        for class, st in pairs(type(db.bis_lists) == "table" and db.bis_lists or {}) do
            for key, l in pairs(type(st) == "table" and st or {}) do
                if type(key) == "number" and type(l) == "table" and type(l.slots) == "table" then
                    local spec = l.spec
                    if type(spec) == "string" and spec ~= "" and spec ~= "?" then
                        for _, picks in pairs(l.slots) do for i, v in ipairs(picks) do put(class, spec, v, i) end end
                    end
                end
            end
        end
    end
    otherIdx = idx
    return idx
end
-- every other spec (not your own class+spec) whose list ranks the item: { {class, spec, rank} } sorted by rank, class, spec; nil when none
function B.OtherSpecs(id)
    id = tonumber(id)
    local e = id and otherIndex()[id]
    if not e then return nil end
    local mine, my = cls(), tostring(ns.Level and ns.Level.SpecName and ns.Level.SpecName() or ""):lower()
    if my == "?" then my = "" end
    local out = {}
    for _, x in ipairs(e) do if not (my ~= "" and x.class == mine and x.spec:lower() == my) then out[#out + 1] = { class = x.class, spec = x.spec, rank = x.rank } end end
    if #out == 0 then return nil end
    table.sort(out, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end; if a.class ~= b.class then return a.class < b.class end; return a.spec < b.spec end)
    return out
end

-- share string "TSBIS1;spec;name;10=101,102/11=200": data only, never run. A later version's extra fields are ignored.
function B.Share(l)
    local parts = {}
    local keys = {}
    for sl in pairs(l.slots) do keys[#keys + 1] = tonumber(sl) end
    table.sort(keys)
    for _, sl in ipairs(keys) do
        local t = l.slots[tostring(sl)]
        if #t > 0 then local ids = {}; for i, v in ipairs(t) do ids[i] = string.format("%.0f", v) end; parts[#parts + 1] = sl .. "=" .. table.concat(ids, ",") end
    end
    return "TSBIS1;" .. B.SafeName(l.spec) .. ";" .. B.SafeName(l.name) .. ";" .. table.concat(parts, "/")
end
-- -> new list id | nil, error
function B.Import(str)
    if type(str) ~= "string" or #str > 4000 then return nil, L["Not a BiS list string"] end
    local f = {}
    for x in (str:gsub("^%s+", ""):gsub("%s+$", "") .. ";"):gmatch("([^;]*);") do f[#f + 1] = x end
    if not (f[1] and f[1]:match("^TSBIS%d+$")) or not f[4] then return nil, L["Not a BiS list string"] end
    local slots, n = {}, 0
    for sl, list in f[4]:gmatch("(%d+)=([^/]*)") do
        if SLOTS[sl] then
            local t = {}
            for v in (list .. ","):gmatch("([^,]*),") do
                if not v:match("^%d+$") then return nil, L["Not a BiS list string"] end
                if #t < MAXPICKS and not has(t, tonumber(v)) then t[#t + 1] = tonumber(v) end
            end
            slots[sl] = t; n = n + 1
        end
    end
    if n == 0 then return nil, L["Not a BiS list string"] end
    local id = B.NewList(f[3] ~= "" and f[3] or L["Shared list"])
    if not id then return nil, L["Too many BiS lists: delete one first"] end
    local l = B.Get(id)
    l.spec, l.slots = B.SafeName(f[2]), slots
    for sl, t in pairs(slots) do if TWIN[sl] then for i = #t, 1, -1 do if has(slots[TWIN[sl]], t[i]) then table.remove(t, i) end end end end
    invalidate()
    return id
end

---------------------------------------------------------------- 4.20 F244: auto list while levelling (naowh-bis-deltas B)
B.AHEAD = 5 -- Level.lua's "soon" window: items up to 5 levels above you
-- your auto list (created on first use) -> id
function B.AutoList()
    for _, id in ipairs(B.MyIds()) do if B.Get(id).auto then return id end end
    local id = B.NewList(L["Levelling (auto)"], nil, true)
    if id then B.Refill(B.Get(id)) end
    return id
end
-- the top 3 per slot by your weights from what you wear, the item table up to AHEAD levels above you and your bags/bank; what you wear
-- competes, so nothing ranks below it. Slots you edited (kept) stay as they are until Regenerate.
function B.Refill(l)
    if ns.Level and ns.Level.PlanTarget() then return ns.Level.Real(B.Refill, l) end
    local LV = ns.Level
    if not (l and l.auto and LV and LV.Candidates) then return false end
    l.kept = l.kept or {}
    local cands = LV.Candidates(LV.PlayerLevel(), nil, true)
    local w, d, dw = LV.Weights(), LV.DB(), LV.DW[LV.PlayerClass()]
    local worn = {}
    for _, inv in ipairs(PAPERDOLL) do
        local ok, link = pcall(_G.GetInventoryItemLink or function() end, "player", inv)
        if ns.NoSecret then link = ns.NoSecret(link) end
        local id = ok and type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        local rec = id and d[id]
        worn[inv] = id and { id = id, slot = rec and rec.slot, score = rec and LV.Score(rec.stats, rec.slot, w) * LV.Mult(rec.kind) or 0 } or nil
    end
    local function fits(c, inv)
        if inv == 17 then return c.slot == "offHand" or (c.slot == "oneHand" and dw) end
        for _, i in ipairs(LV.INV[c.slot] or {}) do if i == inv then return true end end
    end
    local bestOff = 0
    for _, c in ipairs(cands) do if c.slot == "offHand" or (c.slot == "oneHand" and dw) then bestOff = math.max(bestOff, c.score); break end end
    local function worth(c, inv) -- a main-hand one-hander carries the best off hand beside it; a two-hander must beat the pair
        if inv == 16 and c.slot ~= "twoHand" then return c.score + bestOff end
        return c.score
    end
    local top16
    for _, inv in ipairs(PAPERDOLL) do
        local sl = tostring(inv)
        if not l.kept[sl] then
            local pool, seen = {}, {}
            local wn = worn[inv] and { id = worn[inv].id, slot = worn[inv].slot, score = worn[inv].score }
            if wn then pool[1] = wn; seen[wn.id] = true end
            for _, c in ipairs(cands) do if not seen[c.id] and fits(c, inv) then seen[c.id] = true; pool[#pool + 1] = c end end
            for _, c in ipairs(pool) do c.w = worth(c, inv) end
            table.sort(pool, function(a, b) if a.w ~= b.w then return a.w > b.w end return a.id < b.id end)
            local floor = wn and wn.w
            local t = {}
            for _, c in ipairs(pool) do
                if #t >= 3 or (floor and c.w < floor) then break end
                if not (TWIN[sl] and has(l.slots[TWIN[sl]], c.id)) then t[#t + 1] = c.id end
            end
            if inv == 16 then top16 = pool[1] end
            if inv == 17 and top16 and top16.slot == "twoHand" then t = {} end -- a two-hander on top: the off hand stays empty
            l.slots[sl] = t
        end
    end
    invalidate()
    return true
end
function B.Regenerate(l) if l then l.kept = {}; return B.Refill(l) end end

-- refill 0.5 s after the last level/gear event (a burst refills once), never in combat
local gen, waitCombat = 0, false
function B.RefillSoon()
    local l = B.InUse()
    if not (l and l.auto) then return end
    gen = gen + 1
    local mine = gen
    local function run()
        if mine ~= gen then return end
        local f = _G.InCombatLockdown
        if type(f) == "function" and f() then waitCombat = true; return end
        B.Refill(B.InUse())
        if ns.UI and ns.UI.Refresh then pcall(ns.UI.Refresh) end
    end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(0.5, run) else run() end
end

---------------------------------------------------------------- 4.20 F246: BiS drop alert (naowh-bis-deltas D)
local function opt(k, d)
    local S = ns.Settings
    if S and S.Get then local v = S.Get(k); if v ~= nil then return v end end
    local st = _G.TorporSimDB and _G.TorporSimDB.settings
    if type(st) == "table" and st[k] ~= nil then return st[k] end
    return d
end
B.ALERT_RANK, B.REPEAT, B.FORGET = 2, 240, 3600 -- top-2 picks; the same item again within 240 s is not said twice; forget after an hour
local seenDrop, seenItem = {}, {}
local function now() local ok, t = pcall(_G.GetTime or os.time); return ok and tonumber(t) or 0 end
local function idOf(link) if ns.NoSecret then link = ns.NoSecret(link) end; return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
-- one drop seen (key: "roll:<id>" or "<corpse guid>:<item>") -> true when it alerted
function B.Drop(key, id)
    if not (id and opt("bisAlert", true)) then return false end
    local t = now()
    if seenDrop[key] or (seenItem[id] and t - seenItem[id] < B.REPEAT) then return false end
    local rank, list = B.RankOf(id)
    if not rank or rank > B.ALERT_RANK then return false end
    for k, v in pairs(seenDrop) do if t - v > B.FORGET then seenDrop[k] = nil end end
    for k, v in pairs(seenItem) do if t - v > B.FORGET then seenItem[k] = nil end end
    seenDrop[key], seenItem[id] = t, t
    local ok, name, _, _, _, _, _, _, _, _, icon = pcall((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo or function() end, id)
    name = ok and ns.NoSecret and ns.NoSecret(name) or (ok and name) or nil
    local text = string.format(L["%s: #%d on %s"], type(name) == "string" and name or ("item " .. id), rank, B.SafeName(list))
    if ns.Theme and ns.Theme.Notice then ns.Theme.Notice(L["BiS drop"], text, ok and icon or nil) end
    if opt("bisAlertSound", false) and type(_G.PlaySound) == "function" then pcall(_G.PlaySound, _G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING or 8959) end
    return true
end
-- loot events only while the alert is on; CHAT_MSG_LOOT is never read (its text can be secret)
local LOOT = { "START_LOOT_ROLL", "LOOT_READY" }
function B.Listen(f)
    f = f or B.frame
    if not f then return end
    local on = opt("bisAlert", true)
    for _, e in ipairs(LOOT) do pcall(on and f.RegisterEvent or f.UnregisterEvent, f, e) end
end
function B.OnEvent(ev, a1)
    if ev == "PLAYER_LEVEL_UP" or ev == "PLAYER_EQUIPMENT_CHANGED" then B.RefillSoon()
    elseif ev == "PLAYER_REGEN_ENABLED" then if waitCombat then waitCombat = false; B.RefillSoon() end
    elseif not opt("bisAlert", true) then return
    elseif ev == "START_LOOT_ROLL" then
        local ok, link = pcall(_G.GetLootRollItemLink or function() end, a1)
        if ok then B.Drop("roll:" .. tostring(a1), idOf(link)) end
    elseif ev == "LOOT_READY" then
        local okn, n = pcall(_G.GetNumLootItems or function() return 0 end)
        for i = 1, math.min(okn and tonumber(n) or 0, 30) do
            local ok, link = pcall(_G.GetLootSlotLink or function() end, i)
            local id = ok and idOf(link)
            if id then
                local okg, guid = pcall(_G.GetLootSourceInfo or function() end, i)
                guid = okg and ns.NoSecret and ns.NoSecret(guid) or (okg and guid) or nil
                B.Drop((type(guid) == "string" and guid or "?") .. ":" .. id, id)
            end
        end
    end
end

-- rows in paper-doll order {slot, id, owned = "equipped"|"bags"|"bank"|nil, pick = the pick you own} and progress have/total
function B.Progress(list)
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    local eq = {}
    for slot = 1, 18 do
        local ok, l = pcall(_G.GetInventoryItemLink or function() end, "player", slot)
        if ns.NoSecret then l = ns.NoSecret(l) end
        local id = ok and type(l) == "string" and tonumber(l:match("item:(%d+)"))
        if id then eq[id] = true end
    end
    local bag, bank = {}, {} -- "bank": in the bank cache and not in your bags
    for _, it in ipairs(ns.ScanContainers and ns.ScanContainers(ns.BagIDs(), "bag") or {}) do bag[it.id] = true end
    for _, it in ipairs(ns.BankEquippables and ns.BankEquippables() or {}) do bank[it.id] = true end
    local function ownedAs(id) return eq[id] and "equipped" or (own[id] and (bank[id] and not bag[id] and "bank" or "bags")) or nil end
    local rows, have = {}, 0
    local main = list and list.set["16"]
    local twoMain = main and (ns.IsTwoHand and ns.IsTwoHand(main) or (ns.Level and ns.Level.DB and (ns.Level.DB()[main] or {}).slot == "twoHand"))
    for _, slot in ipairs(PAPERDOLL) do
        local id = list and list.set[tostring(slot)]
        if id and not (slot == 17 and twoMain) then -- a two-hander as main-hand BiS parks the off-hand picks (kept, not counted)
            local o, rank, pick = ownedAs(id), 1, id
            if not o and list.slots then -- 4.20 ranked list: a backup you own is progress, not missing
                for i, v in ipairs(list.slots[tostring(slot)] or {}) do local x = ownedAs(v); if x then o, rank, pick = x, i, v; break end end
            end
            if o then have = have + 1 end
            rows[#rows + 1] = { slot = slot, id = id, owned = o, rank = o and rank or nil, pick = o and pick or nil }
        end
    end
    return rows, have, #rows
end

-- F250: BiS picks you do not have yet, on the list in use (else the first plan list): { [itemId] = slot }
function B.Missing()
    local out = {}
    local l = B.InUse() or B.Lists()[1]
    if not l then return out end
    if not l.set then l = B.ListOf(l) end -- the store list carries slots; B.Progress wants the derived set
    for _, r in ipairs((B.Progress(l))) do if not r.owned and r.id then out[r.id] = r.slot end end
    return out
end

-- 4.21 P5 #/me parity: the bisRunNext card — X/17 progress, M owned-but-unenchanted picks and the top-3 RUN NEXT strip.
-- { have, total, toEnchant, next = { { name, kind, n, gain } } }; nil when there is no list in use.
function B.Next()
    local list = B.InUse() or B.Lists()[1]
    if not list then return nil end
    if not list.set then list = B.ListOf(list) end -- the store list carries slots, B.Progress wants the derived set
    local rows, have, total = B.Progress(list)
    local eq, ench = {}, {}
    for slot = 1, 18 do
        local ok, l = pcall(_G.GetInventoryItemLink or function() end, "player", slot)
        if ns.NoSecret then l = ns.NoSecret(l) end
        if ok and type(l) == "string" then
            local id = tonumber(l:match("item:(%d+)"))
            if id then eq[id] = tonumber(l:match("item:%d+:(%d+)")) or 0 end -- the link's enchant field; a plain link is unenchanted
        end
    end
    for _, it in ipairs(ns.ScanContainers and ns.ScanContainers(ns.BagIDs(), "bag") or {}) do ench[it.id] = tonumber(it.enchant) or 0 end
    for _, it in ipairs(ns.BankEquippables and ns.BankEquippables() or {}) do if ench[it.id] == nil then ench[it.id] = tonumber(it.enchant) or 0 end end
    local toEnchant = 0
    for _, r in ipairs(rows) do
        if r.owned and r.pick and (eq[r.pick] or ench[r.pick] or 0) == 0 then toEnchant = toEnchant + 1 end
    end
    local next = {}
    for _, p in ipairs(B.RunNext(3)) do next[#next + 1] = { name = p.name, kind = p.kind, n = p.n, gain = math.floor(p.gain * 10 + 0.5) / 10 } end
    return { have = have, total = total, toEnchant = toEnchant, next = next }
end

-- "TorporSim: BiS for Enhancement (Phase 1)"; the first list that has the item, the active spec first
function B.TooltipLine(id)
    local ui = _G.TorporSimDB and _G.TorporSimDB.ui
    local mode = type(ui) == "table" and ui.tip or "on"
    if not id or mode == "off" then return nil end
    local LV = ns.Level
    if mode == "upgrades" and LV and LV.ValueLine and not LV.ValueLine(id) then return nil end -- "Only upgrades": same rule as the gear value line
    if not byItem then
        byItem = {}
        for _, l in ipairs(B.Lists()) do
            for _, v in pairs(l.set) do byItem[v] = byItem[v] or string.format(L["TorporSim: BiS for %s (%s)"], l.spec, l.name) end
        end
    end
    return byItem[id]
end

---------------------------------------------------------------- 4.20 F245: Run next (naowh-bis-deltas C)
-- the place an item comes from, out of the item table's source text: dungeon ("Zone - Boss (x%)"), vendor, quest, craft.
-- World drops, reputation and PvP rewards are not a place to run to (left out; the data has no vendor/giver coordinates yet).
local function placeOf(src)
    if type(src) ~= "string" or src == "" then return nil end
    local k, rest = src:match("^(%a+): *(.+)$")
    if k == "Vendor" then return "vendor", rest end
    if k == "Quest" then return "quest", (rest:gsub("%s*%(lvl %d+%)%s*$", "")) end
    if k == "Crafted" then return "craft", rest end
    if k or src:find("^World drop") then return nil end
    local zone = src:match("^(.-) %- ")
    if zone and zone ~= "" then return "dungeon", zone end
end
-- one key per place so "Deadmines" / "The Deadmines" / "Dire Maul: East" and "Dire Maul" meet (Journal.NameKeys, as JournalView.Open)
local function nkey(name)
    local J = ns.Journal
    local k = J and J.NameKeys and J.NameKeys(name)
    return k and (k[2] or k[1]) or tostring(name or ""):lower()
end
-- the journal's dungeons and raids (key set); nil when the guild data is not there: then no zone is known to be a dungeon
local function dungeonSet()
    local GD, J = ns.GD, ns.Journal
    if not (GD and GD.Data and GD.Instances and J and J.NameKeys) then return nil end
    local ok, d = pcall(GD.Data)
    if not (ok and type(d) == "table") then return nil end
    local okf, f = pcall(GD.Faction or function() end)
    local oki, insts = pcall(GD.Instances, d, okf and f or nil)
    if not (oki and type(insts) == "table") then return nil end
    local set = {}
    for _, i in ipairs(insts) do
        if i.n then for _, k in ipairs(J.NameKeys(i.n)) do set[k] = true end end
    end
    return set
end
B.PlaceOf = placeOf
local function slice(t, limit)
    local out = {}
    for i = 1, math.min(#t, limit or 3) do out[i] = t[i] end
    return out
end
-- the summed gain and pick count of one dungeon (by name) for JournalView's "Before you enter" chip; nil when nothing there helps
function B.GainAt(name)
    for _, p in ipairs(B.RunNext(99)) do if p.kind == "dungeon" and p.nkey == nkey(name) then return p.gain, p.n end end
end
local lastRun = {}
-- up to `limit` (3) places ranked by the SUMMED whole-character gain (Level.GainOf points, never percents of different items) of the
-- picks of the list in use that you lack (every pick down to the first one you own in each slot); tie: more picks first, then name.
-- Computed out of combat only: in combat the last result stands.
function B.RunNext(limit)
    local f = _G.InCombatLockdown
    if type(f) == "function" and f() then return slice(lastRun, limit) end
    local LV = ns.Level
    local list = B.InUse() or B.Lists()[1]
    if not (LV and LV.GainOf and list) then lastRun = {}; return {} end
    local own = ns.OwnedItems and ns.OwnedItems() or {}
    local eq = {}
    for slot = 1, 18 do
        local ok, l = pcall(_G.GetInventoryItemLink or function() end, "player", slot)
        if ns.NoSecret then l = ns.NoSecret(l) end
        local id = ok and type(l) == "string" and tonumber(l:match("item:(%d+)"))
        if id then eq[id] = true end
    end
    local db, w = LV.DB(), LV.Weights()
    local places, seen = {}, {}
    local known = dungeonSet()
    local function consider(id)
        id = tonumber(id)
        local rec = id and db[id]
        if not rec or seen[id] then return end
        seen[id] = true
        local kind, name = placeOf(rec.src)
        if not kind then return end
        local nk = nkey(name)
        if kind == "dungeon" and not (known and known[nk]) then return end -- an overworld "Zone - Mob" is not a dungeon
        local g = LV.GainOf({ id = id, slot = rec.slot, stats = rec.stats, score = LV.Score(rec.stats, rec.slot, w) })
        if not g or g <= 0 then return end
        local key = kind .. ":" .. nk
        local p = places[key]
        if not p then p = { key = key, nkey = nk, kind = kind, name = name, gain = 0, n = 0 }; places[key] = p end
        p.gain = p.gain + g; p.n = p.n + 1
    end
    for _, slot in ipairs(PAPERDOLL) do
        local picks = list.slots and list.slots[tostring(slot)] or { list.set and list.set[tostring(slot)] }
        for _, id in ipairs(picks) do
            if eq[id] or own[id] then break end -- the first pick you own ends the slot: lower picks are not missing
            consider(id)
        end
    end
    local out = {}
    for _, p in pairs(places) do out[#out + 1] = p end
    table.sort(out, function(a, b)
        if a.gain ~= b.gain then return a.gain > b.gain end
        if a.n ~= b.n then return a.n > b.n end
        return a.key < b.key
    end)
    lastRun = out -- the full list: GainAt asks for everything, the tool for 3
    return slice(out, limit)
end

---------------------------------------------------------------- tab
local T = { sel = 1, rows = {} }

local function srcOf(id)
    local s = ns.Source and ns.Source(id)
    if s then return s end
    local rec = ns.Level and ns.Level.DB and ns.Level.DB()[id]
    return rec and rec.src ~= "" and rec.src or ""
end

-- "have/total" of the list the tab shows (page list count)
function B.Count()
    local l = B.Lists()[T.sel] or B.Lists()[1]
    if not l then return "" end
    local _, have, total = B.Progress(l)
    return string.format("%d/%d", have, total)
end

-- the rows the tab shows: plan lists one per slot; your own lists one per pick (slot name on the first, its rank after)
local RANKWORD = { "BiS", "2nd" }
local function pickRows(l)
    local rows, have, total = B.Progress(l)
    if not l.slots then return rows, have, total end
    local byslot = {}
    for _, r in ipairs(rows) do byslot[r.slot] = r end
    local out = {}
    for _, slot in ipairs(PAPERDOLL) do
        local r = byslot[slot]
        for i, id in ipairs(r and l.slots[tostring(slot)] or {}) do out[#out + 1] = { slot = slot, id = id, i = i, owned = r.rank == i and r.owned or nil } end
    end
    return out, have, total
end

local function showActions(l, all)
    local mine = l and l.mine and B.Get(l.mine)
    T.copy:SetShown(l ~= nil and not mine)
    T.share:SetShown(mine ~= nil); T.use:SetShown(mine ~= nil); T.del:SetShown(mine ~= nil)
    T.regen:SetShown(mine ~= nil and mine.auto == true)
    local hasAuto = false
    for _, x in ipairs(all) do if x.auto then hasAuto = true end end
    T.auto:SetShown(not hasAuto)
    if mine then
        local inUse = B.InUse() == mine
        T.use:SetText(inUse and L["In use"] or L["Use"]); T.use:SetEnabled(not inUse)
        T.use.tip = L["The list your BiS drop alert and the loot roll badge read"]
    end
    -- lay the shown buttons out left to right
    local x = 0
    for _, b in ipairs({ T.copy, T.share, T.use, T.regen, T.del, T.auto, T.imp }) do
        if b:IsShown() then b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, -28); x = x + b:GetWidth() + 4 end
    end
    T.hint:ClearAllPoints(); T.hint:SetPoint("TOPLEFT", x + 4, -32); T.hint:SetPoint("RIGHT", -22, 0)
    T.hint:SetText(mine and L["Alt+Shift-click any item to add it here"] or "")
end

function B.TabRefresh()
    if not T.list then return end
    local all = B.Lists()
    if T.sel > #all then T.sel = 1 end
    local l = all[T.sel]
    showActions(l, all)
    if not l then
        T.head:SetText(L["No BiS list yet: import a plan (TSIM-PLAN1) from wowsim.torpor.dk"]); T.btn:Hide(); T.bar:Hide(); T.label:Hide(); T.nxt:Hide()
        for _, b in ipairs(T.run or {}) do b:Hide() end; if T.runLbl then T.runLbl:Hide() end
        T.rows = {}; T.list.update(0); return
    end
    T.runs = B.RunNext(3)
    for i, b in ipairs(T.run or {}) do
        local p = T.runs[i]
        b:SetShown(p ~= nil)
        if p then b:SetText(string.format("%s +%.0f", p.name:sub(1, 20), p.gain)); b.tip = string.format(L["%d picks you lack come from here (%s)"], p.n, L[p.kind]) end
    end
    if T.runLbl then T.runLbl:SetShown(#T.runs > 0) end
    T.btn:Show(); T.bar:Show(); T.label:Show(); T.nxt:SetShown(#all > 1) -- "(click for next)" only when there is a next list
    local rows, have, total = pickRows(l)
    T.rows, T.cur = rows, l
    T.btn:SetText(string.format("%s \194\183 %s", l.spec, l.name))
    T.btn.tip = #all > 1 and string.format(L["List %d of %d: click for the next spec or phase"], T.sel, #all) or nil
    T.head:SetText(string.format(L["Progress %d/%d"], have, total))
    T.bar:Set(have, total)
    T.list.update(#rows)
end

-- after an action: the whole window (the sidebar's x/y count too), else just the tab
local function redraw() if ns.UI and ns.UI.Refresh then ns.UI.Refresh() else B.TabRefresh() end end
local function render(b, i)
    local r = T.rows[i]
    local slotName = ns.SlotName and ns.SlotName(r.slot) or tostring(r.slot)
    local C = ns.Theme.C
    local d = { tag = (not r.i or r.i == 1) and slotName or "", tagColor = r.owned and C.green or C.muted, left = r.id, sub = srcOf(r.id),
        status = r.owned and "equipped" or nil, leftTwoHand = ns.IsTwoHand and ns.IsTwoHand(r.id) or nil,
        gain = r.owned == "bags" and L["In your bags"] or (r.owned == "bank" and L["In your bank"]) or (r.owned and L["Owned"] or L["Missing"]),
        gainColor = r.owned and C.green or C.muted }
    if r.i then -- a pick of your own list: its rank, click moves it up, Alt-click removes it
        local l = T.cur and T.cur.mine and B.Get(T.cur.mine)
        d.leftStar = r.i == 1
        d.gain = (RANKWORD[r.i] or ("#" .. r.i)) .. " \194\183 " .. d.gain
        d.tip = L["Click: rank it up. Alt-click: remove it."]
        d.onClick = function()
            if not l then return end
            local alt = _G.IsAltKeyDown and _G.IsAltKeyDown()
            if alt then B.RemovePick(l, r.slot, r.i) else B.MovePick(l, r.slot, r.i, -1) end
            redraw()
        end
    end
    b:Set(d)
end

local function pickList(id) for k, x in ipairs(B.Lists()) do if x.mine == id then T.sel = k end end; redraw() end

local function build(pane)
    local P, Th = ns.Panels, ns.Theme
    T.label = Th.Text(pane, L["BiS list:"], Th.C.muted); T.label:SetPoint("TOPLEFT", 0, -8)
    T.btn = Th.Button(pane, "", 240, function() T.sel = T.sel % math.max(1, #B.Lists()) + 1; B.TabRefresh() end, true) -- next spec / phase
    T.btn:SetPoint("TOPLEFT", 56, -2)
    T.nxt = Th.Text(pane, L["(click for next)"], Th.C.muted); T.nxt:SetPoint("LEFT", T.btn, "RIGHT", 6, 0)
    T.head = Th.Text(pane, "", Th.C.gold); T.head:SetPoint("TOPRIGHT", -22, -4); T.head:SetJustifyH("RIGHT")
    T.bar = Th.Bar(pane, 120, 4); T.bar:SetPoint("TOPRIGHT", -22, -20)
    -- 4.20 F243/F244: your own ranked lists (no new window: a row of actions under the list picker)
    local function btn(label, w, fn, tip) local b = Th.Button(pane, label, w, fn, false, 20); b.tip = tip; return b end
    T.copy = btn(L["Make it my list"], 104, function() local l = T.cur; local id = l and B.NewList(string.format(L["%s (mine)"], l.name), l.set); if id then pickList(id) end end,
        L["Copy this list into one you can rank and edit"])
    T.share = btn(L["Share"], 56, function() local l = T.cur and B.Get(T.cur.mine); if l and ns.UI and ns.UI.Show then ns.UI.Show(B.Share(l), L["Share this BiS list (paste it in /tsim import)"]) end end)
    T.use = btn(L["Use"], 56, function() if T.cur and T.cur.mine then B.Use(T.cur.mine); redraw() end end)
    T.regen = btn(L["Regenerate"], 84, function() local l = T.cur and B.Get(T.cur.mine); if l then B.Regenerate(l); redraw() end end,
        L["Fill every slot again from your level, weights and bags, also the slots you edited"])
    T.del = btn(L["Delete"], 56, function()
        if not (_G.IsShiftKeyDown and _G.IsShiftKeyDown()) then if ns.Theme.Notice then ns.Theme.Notice(L["BiS"], L["Shift-click Delete to remove this list"], nil, true) end return end
        if T.cur and T.cur.mine then B.Delete(T.cur.mine); T.sel = 1; redraw() end
    end, L["Shift-click to delete this list"])
    T.auto = btn(L["Auto list"], 70, function() local id = B.AutoList(); if id then pickList(id) end end,
        L["A list that follows you while levelling: the best 3 per slot for your level (up to 5 levels ahead), never worse than what you wear"])
    T.imp = btn(L["Import"], 56, function() if ns.UI and ns.UI.ShowImport then ns.UI.ShowImport() end end, L["Paste a shared BiS list (TSBIS1)"])
    T.hint = Th.Text(pane, "", Th.C.muted); T.hint:SetWordWrap(false)
    -- 4.20 F245: Run next, up to 3 places by summed gain (dungeon: opens our journal there; others: the place's name and gain)
    T.runLbl = Th.Text(pane, L["Run next:"], Th.C.muted); T.runLbl:SetPoint("TOPLEFT", 0, -56)
    T.run = {}
    for i = 1, 3 do
        T.run[i] = btn("", 160, function()
            local p = T.runs and T.runs[i]
            if p and p.kind == "dungeon" and ns.JournalView and ns.JournalView.Open then ns.JournalView.Open(p.name) end
        end)
        T.run[i]:SetPoint("TOPLEFT", 62 + (i - 1) * 164, -52)
    end
    T.list = P.NewList(pane, "TorporSimBiSScroll", 7, 36, function(p) return P.Row(p) end, render, 0, -76, 552).fill(22, 0)
end

-- Alt+Shift-click on any item link adds it to the list in use (post-hook: Blizzard's own handling runs first, untouched)
function B.AddLink(link)
    local l = B.InUse()
    local id = idOf(link)
    if not (l and id) then return false end
    local LV = ns.Level
    local rec = LV and LV.DB and LV.DB()[id]
    local slot = rec and rec.slot
    if not slot then
        local ok, _, _, _, loc = pcall((_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant or function() end, id)
        slot = ok and LV and LV.EQUIPLOC and LV.EQUIPLOC[loc or ""]
    end
    local invs = slot and LV and LV.INV[slot]
    if not invs then return false end
    for _, inv in ipairs(invs) do -- a ring/trinket goes to the first of the two that takes it
        if B.AddPick(l, inv, id) then
            if ns.Theme and ns.Theme.Notice then ns.Theme.Notice(L["BiS"], string.format(L["Added to %s"], B.SafeName(l.name)), nil, true) end
            B.TabRefresh()
            return true
        end
    end
    return false
end

if type(_G.hooksecurefunc) == "function" and type(_G.HandleModifiedItemClick) == "function" then
    _G.hooksecurefunc("HandleModifiedItemClick", function(link)
        if _G.IsAltKeyDown and _G.IsShiftKeyDown and _G.IsAltKeyDown() and _G.IsShiftKeyDown() then pcall(B.AddLink, link) end
    end)
end
if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    B.frame = f
    for _, e in ipairs({ "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
    B.Listen(f)
    local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
    f:SetScript("OnEvent", GW("BiS", function(_, ev, a1) B.OnEvent(ev, a1) end))
end
if ns.On then ns.On("OPTIONS", function() B.Listen() end) end
if ns.On then ns.On("PLAN", invalidate) end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("bis", L["BiS"], build, B.TabRefresh, B.Count) end
