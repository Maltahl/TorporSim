-- TorporSim: characters overview (all characters of the account that ran the addon): level, class, spec, average item level and
-- the last export, kept in TorporSimDB.chars["First Surname-Realm"] (ns.CharKey; F357 migrates the old "First-Realm" keys once).
-- F357 alt data store (owner-only, specs/alts-datastore.md): items by location (C.Items: bags incl. the reagent bag, reagent,
-- keyring, bank, mail, ah, worn), gold, rested (projected offline), professions; Alts.lua adds mail, auctions, quests, played and
-- cooldowns. Never on comms, never in charJson beyond what the export reads live, never in John's training data. One debounced save (3 s) after the events; nothing on a timer.
-- After the save: one quiet re-export nudge per session when the export is old or you dinged / changed gear since.
-- UX inspired by OneForAll by Smoergi.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.Chars = C

local SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d), NS(e) end end
local function key() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function db()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    return d.chars
end

-- average item level of what is worn (the client's own number when it has one)
function C.ItemLevel()
    local avg, eq = pc(_G.GetAverageItemLevel)
    if tonumber(eq) and eq > 0 then return math.floor(eq * 10 + 0.5) / 10 end
    if tonumber(avg) and avg > 0 then return math.floor(avg * 10 + 0.5) / 10 end
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    local sum, n = 0, 0
    for _, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local il = link and select(4, pc(info, link))
        if tonumber(il) then sum, n = sum + il, n + 1 end
    end
    return n > 0 and math.floor(sum / n * 10 + 0.5) / 10 or nil
end

-- one character, older key forms ("First-", "First-?", "First-<realm>") -> the current key: fields the new entry lacks are taken
-- over, Transfer jobs and the craft mirror follow. Another character of the same first name (other class, other surname, other
-- realm, other GUID) is left alone. ponytail: a field a module already wrote under the new key wins whole (no deep merge).
local function sameChar(ok, e, me)
    if type(e) ~= "table" then return false end
    if e.guid and me.guid then return e.guid == me.guid end
    local kn, kr = tostring(ok):match("^(.-)%-([^%-]*)$")
    kn, kr = kn or tostring(ok), kr or ""
    local full = me.surname and (me.first .. " " .. me.surname) or me.first
    if kn:find(" ", 1, true) then -- a full-name key under another realm spelling
        if kn:lower() ~= tostring(full):lower() then return false end
    elseif kn ~= me.first or (e.surname and e.surname ~= me.surname) then return false end
    if e.class and e.class ~= "" and e.class ~= me.class then return false end
    local r = tostring(e.realm or kr)
    return r == "" or r == "?" or r == me.realm or (ns.RealmType and ns.RealmType(r) and ns.RealmType(r) == ns.RealmType(me.realm)) or false
end
function C.Migrate(d, k, me)
    local chars = type(d.chars) == "table" and d.chars or {}
    local keys = {} -- a snapshot: the loop adds chars[k], and next() is undefined after a new key is assigned mid-traversal
    for ok in pairs(chars) do keys[#keys + 1] = ok end
    for _, ok in ipairs(keys) do
        local e = chars[ok]
        if ok ~= k and sameChar(ok, e, me) then
            local n = type(chars[k]) == "table" and chars[k] or {}
            for f, v in pairs(e) do if n[f] == nil then n[f] = v end end
            chars[k], chars[ok] = n, nil
            local jobs = type(d.transfers) == "table" and type(d.transfers.jobs) == "table" and d.transfers.jobs or {}
            for _, j in ipairs(jobs) do
                if type(j) == "table" then if j.from == ok then j.from = k end; if j.to == ok then j.to = k end end
            end
            local ca = type(d.craftAlts) == "table" and d.craftAlts
            if ca and ca[ok] then ca[k] = ca[k] or ca[ok]; ca[ok] = nil end
        end
    end
end
-- once per session, before any module writes under the new key (Trail/Journey write at PLAYER_ENTERING_WORLD): from ADDON_LOADED
-- (SavedVariables are in), from the first ns.CharKey after it, or at the latest from the first save. true = done.
local migrated, svReady
function C.MigrateOnce(k, force)
    if migrated then return true end
    if not (svReady or force) or type(k) ~= "string" or k:find("^%?") or k:find("%-%?$") then return false end
    local _, cls = pc(_G.UnitClass, "player")
    local first, surname = pc(_G.UnitName, "player")
    if ns.FullName and ns.SplitName then first, surname = ns.SplitName(ns.FullName(first, surname)) end
    if not (first and cls) then return false end
    migrated = true
    db()
    C.Migrate(_G.TorporSimDB, k, { first = first, surname = surname, class = cls:lower(), realm = ns.RealmName and ns.RealmName() or pc(_G.GetRealmName) or "?",
        guid = pc(_G.UnitGUID, "player") })
    return true
end
function C.Save()
    local d = db()
    local k = key()
    C.MigrateOnce(k, true)
    local _, cls = pc(_G.UnitClass, "player")
    local first, surname = pc(_G.UnitName, "player")
    if ns.FullName and ns.SplitName then first, surname = ns.SplitName(ns.FullName(first, surname)) end
    local realm = ns.RealmName and ns.RealmName() or pc(_G.GetRealmName) or "?"
    local guid = pc(_G.UnitGUID, "player")
    local e = type(d[k]) == "table" and d[k] or {}
    e.name, e.surname, e.realm = first or "?", surname or e.surname, realm
    e.guid = guid or e.guid
    e.faction = pc(_G.UnitFactionGroup, "player") or e.faction
    e.class = (cls or ""):lower()
    e.race = pc(_G.UnitRace, "player") or e.race
    e.level = tonumber((pc(_G.UnitLevel, "player"))) or e.level
    local LV = ns.Level
    if LV and LV.SpecName and not (LV.PlanTarget and LV.PlanTarget()) then e.spec = LV.SpecName() or e.spec end -- never an alt's spec while planning for one
    local snap = LV and LV.PlanSnapshot and LV.PlanSnapshot() -- F241: primary stats and hit, so another character can plan for this one (private)
    if snap then e.plan = { stats = snap.stats, hit = snap.hit, level = e.level, class = e.class } end
    e.ilvl = C.ItemLevel() or e.ilvl
    e.seen = pc(_G.time) or e.seen
    C.Snap(e)
    if ns.Collections and ns.Collections.Save then ns.Collections.Save(e) end -- F343
    d[k] = e
    return e
end

-- what the Characters page shows of an alt (read while that character is logged in): gold, xp, rested, location, professions,
-- worn gear, reputation and bags. The bank is read while it is open (C.SnapBank). Every read under pcall; a missing API keeps the old value.
local PROFS = { Alchemy = 1, Blacksmithing = 1, Enchanting = 1, Engineering = 1, Herbalism = 1, Leatherworking = 1, Mining = 1, Skinning = 1,
    Tailoring = 1, Jewelcrafting = 1, Cooking = 2, ["First Aid"] = 2, Fishing = 2 }
C.PROFS = PROFS
-- {{id, n[, "item:id:enchant:0:0:0:0:suffix"]}}: the item string only for an enchanted or random-suffix item (the gear planner and the
-- export score those; F357 keeps no other links)
local function itemString(link)
    local p = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not p then return nil end
    local f = {}
    for x in (p .. ":"):gmatch("([^:]*):") do f[#f + 1] = tonumber(x) or 0 end
    if (f[2] or 0) == 0 and (f[7] or 0) == 0 then return nil end
    return string.format("item:%.0f:%.0f:0:0:0:0:%.0f", f[1] or 0, f[2] or 0, f[7] or 0)
end
local function bagItems(bags)
    local CP, out, at = ns.Compat, {}, {}
    if not CP then return out end
    for _, b in ipairs(bags) do
        for slot = 1, tonumber(CP.BagSlots(b)) or 0 do
            local link = CP.BagLink(b, slot)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local n, str = tonumber(CP.BagCount(b, slot)) or 1, itemString(link)
                local k = str or id
                if at[k] then at[k][2] = at[k][2] + n else at[k] = { id, n, str }; out[#out + 1] = at[k] end
            end
        end
    end
    return out
end
local function bagIndex(k) local E = _G.Enum; local g = type(E) == "table" and E.BagIndex; return type(g) == "table" and tonumber(g[k]) or nil end
local function setLoc(e, where, list, t)
    e.loc = type(e.loc) == "table" and e.loc or {}
    e.locAt = type(e.locAt) == "table" and e.locAt or {}
    e.loc[where], e.locAt[where] = list, t
end
C.SetLoc = setLoc
function C.Snap(e)
    local t = tonumber((pc(_G.time)))
    e.money = tonumber((pc(_G.GetMoney))) or e.money
    e.moneyAt = t or e.moneyAt
    e.xp, e.xpMax = tonumber((pc(_G.UnitXP, "player"))) or e.xp, tonumber((pc(_G.UnitXPMax, "player"))) or e.xpMax
    e.rested = tonumber((pc(_G.GetXPExhaustion))) or 0
    e.restedAt = t or e.restedAt -- rested is projected from here while the character is offline (C.RestedNow)
    local rs = pc(_G.IsResting)
    if rs ~= nil then e.resting = rs and true or false end
    local CC, free = _G.C_Container, nil -- F365: free bag slots for the mail address book
    for _, b in ipairs(ns.BagIDs and ns.BagIDs() or {}) do local n = tonumber((pc(CC and CC.GetContainerNumFreeSlots or _G.GetContainerNumFreeSlots, b))); if n then free = (free or 0) + n end end
    e.free = free or e.free
    e.zone = pc(_G.GetRealZoneText) or pc(_G.GetZoneText) or e.zone
    local CP = ns.Compat
    if CP and CP.Professions then
        local list = {}
        for _, p in ipairs(CP.Professions() or {}) do if PROFS[p.name] then list[#list + 1] = { p.name, p.rank, p.max } end end
        if #list > 0 then table.sort(list, function(a, b) return (PROFS[a[1]] .. a[1]) < (PROFS[b[1]] .. b[1]) end); e.profs = list end
    end
    local gear, any = {}, false
    for _, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
        if id then gear[s] = id; any = true end
    end
    if any then e.gear = gear end
    if ns.Rep then
        local rep = {}
        for _, f in ipairs(ns.Rep.All()) do rep[#rep + 1] = { f.name, f.st, f.cur, f.max, f.head } end
        if #rep > 0 then e.rep = rep end
    end
    local QL = ns.QoL -- F154: Tarnished Undermine Reals owned, learned Real bosses left today (until the daily reset)
    if QL and QL.RealsOwned then e.reals = QL.RealsOwned() or e.reals; e.realLeft = QL.RealsLeft(); e.realReset = QL.RealReset() end
    local items = bagItems(ns.BagIDs())
    if #items > 0 or e.bags then e.bags = items end
    local rb = bagIndex("ReagentBag") -- carried, so also in e.bags; its own location for "where is it"
    if rb then setLoc(e, "reagent", bagItems({ rb }), t) end
    local kr = bagIndex("Keyring") or -2
    if (tonumber((ns.Compat and ns.Compat.BagSlots(kr))) or 0) > 0 then setLoc(e, "keyring", bagItems({ kr }), t) end
    return e
end
-- while the bank is open: its slots (-1), the character bank tabs or bank bags (F342: the bank location of the alt store)
function C.SnapBank()
    local e = C.Save()
    e.bank, e.bankAt = bagItems(ns.BankBagIDs()), pc(_G.time) or 0
    if ns.Rep and ns.Rep.SnapBankItems then pcall(ns.Rep.SnapBankItems, e.bank) end -- F277: the watch list's own bank counts (stay local)
    if ns.Fire then pcall(ns.Fire, "OWNED") end -- the gear planner rereads the bank
    return e
end

---------------------------------------------------------------- F357: the store, read side
C.LOCS = { "bags", "reagent", "keyring", "bank", "mail", "ah", "worn" }
-- e's items at one location: {{id, n[, item string]}}; nil when that location was never seen (show "not seen", never 0)
function C.Items(e, where)
    if type(e) ~= "table" then return nil end
    if where == "bags" or where == "bank" then return type(e[where]) == "table" and e[where] or nil end
    if where == "worn" then
        if type(e.gear) ~= "table" then return nil end
        local out = {}
        for _, id in pairs(e.gear) do if tonumber(id) then out[#out + 1] = { id, 1 } end end
        table.sort(out, function(a, b) return a[1] < b[1] end)
        return out
    end
    local l = type(e.loc) == "table" and e.loc[where]
    return type(l) == "table" and l or nil
end
-- when that location was last read (nil: never)
function C.LocAt(e, where)
    if type(e) ~= "table" then return nil end
    if where == "bank" then return tonumber(e.bankAt) end
    if where == "bags" or where == "worn" then return tonumber(e.seen) end
    return type(e.locAt) == "table" and tonumber(e.locAt[where]) or nil
end
-- rested xp now: the stored value plus what an offline character gained since (spec 4.4: +5 % of a level per 8 h in an inn or city,
-- a quarter of that elsewhere, at most 150 % of a level)
function C.RestedNow(e, nowT)
    local r, m = tonumber(e.rested), tonumber(e.xpMax)
    if not r or not m or m <= 0 then return r end
    local dt = math.max(0, (tonumber(nowT) or 0) - (tonumber(e.restedAt) or tonumber(nowT) or 0))
    local rate = 0.05 * m / (8 * 3600) * (e.resting and 1 or 0.25)
    return math.min(1.5 * m, r + dt * rate)
end

-- at logout: what /tsim all on another character exports for this one (TorporSimCharDB is only loaded for its own character):
-- the TSIM-CHAR1 JSON and the dungeon tracker's run cards and last run (kills, loot feed)
function C.Cache()
    local e = C.Save()
    local ok, json = pcall(function() return ns.BuildExport and ns.BuildExport({}) end)
    if ok and type(json) == "string" then e.charJson = json end
    local c = _G.TorporSimCharDB
    if type(c) == "table" then e.cards, e.run = c.runs, c.run end -- e.runs is RunCard's history (site shape); the old cards live in e.cards
    return e
end
function C.Key() return key() end

-- worn item ids "id,id,..." (what a nudge compares with the last export); nil when no slot reads
local function gearSig()
    local t, any = {}, false
    for i, s in ipairs(SLOTS) do
        local link = pc(_G.GetInventoryItemLink, "player", s)
        local id = type(link) == "string" and link:match("item:(%d+)") or nil
        t[i] = id or "0"; any = any or id ~= nil
    end
    return any and table.concat(t, ",") or nil
end

-- e.export is the last TSIM-CHAR1 export time; level and gear then are kept for the re-export nudge; json (that export) is kept
-- account-wide as e.charJson, so /tsim all on another character includes this one
function C.MarkExport(json)
    local e = C.Save()
    if type(json) == "string" then e.charJson = json end
    e.export = pc(_G.time) or 0
    e.exportLevel, e.exportGear = e.level, gearSig()
end

-- why the last export is stale: "old" (over 7 days), "level" (dinged since), "gear" (other gear worn) | nil (fresh or never).
-- noGear: skip the gear check (another character's row: the worn gear read here is this character's)
function C.Stale(e, nowT, noGear)
    if type(e) ~= "table" or not tonumber(e.export) then return nil end
    if (nowT or 0) - e.export > 7 * 86400 then return "old" end
    if tonumber(e.exportLevel) and tonumber(e.level) and e.level > e.exportLevel then return "level" end
    local g = not noGear and e.exportGear and gearSig()
    if g and g ~= e.exportGear then return "gear" end
end

-- one quiet chat line per session, never in combat (retried when combat ends); option ui.nudge = false turns it off
local nudged, nudgeDue
function C.Nudge()
    local u = _G.TorporSimDB and _G.TorporSimDB.ui
    if nudged or (type(u) == "table" and u.nudge == false) then return end
    if _G.InCombatLockdown and _G.InCombatLockdown() then nudgeDue = true; return end
    nudgeDue = false
    if not C.Stale(db()[key()], pc(_G.time)) then return end
    nudged = true
    print("|cff999999" .. L["Your TorporSim export is old - /tsim to refresh the guild site"] .. "|r")
    return true
end

-- "3 d ago" / "5 h ago" / "12 min ago" / "never"
function C.Ago(t, nowT)
    if not tonumber(t) then return L["never"] end
    local s = math.max(0, (nowT or pc(_G.time) or 0) - t)
    if s >= 86400 then return string.format(L["%d d ago"], math.floor(s / 86400)) end
    if s >= 3600 then return string.format(L["%d h ago"], math.floor(s / 3600)) end
    return string.format(L["%d min ago"], math.floor(s / 60))
end

-- rows, highest level first, then name
function C.Rows()
    local rows = {}
    for k, e in pairs(db()) do if type(e) == "table" then rows[#rows + 1] = { key = k, e = e } end end
    table.sort(rows, function(a, b)
        if (a.e.level or 0) ~= (b.e.level or 0) then return (a.e.level or 0) > (b.e.level or 0) end
        return a.key < b.key
    end)
    return rows
end

-- an alt and every field of it (mail, auctions, quests, ...), its craft mirror and the old bank cache
function C.Forget(k)
    if k == key() then return end
    db()[k] = nil
    local d = _G.TorporSimDB
    for _, t in ipairs({ d.craftAlts, d.bank }) do if type(t) == "table" then t[k] = nil end end
end

---------------------------------------------------------------- F387: owned elsewhere (records only: no second roster)
-- skip flag for crafting alts: their own gear is never judged and nobody is offered gear for them (the record stays; private to this computer)
function C.IsSkip(e) return type(e) == "table" and e.skip == true end
function C.SetSkip(k, on)
    local e = db()[k]
    if type(e) ~= "table" then return false end
    if on then e.skip = true else e.skip = nil end
    if ns.Fire then pcall(ns.Fire, "OWNED") end
    return true
end
-- the other characters that can be mailed an item: not you (key or guid), not hidden, same faction and same realm as you; a record with
-- no faction or a blank realm is stale and ignored. skip = true (default false) also lists the skipped crafting alts (their bags still
-- hold gear for someone else). -> { { key =, e = } } highest level first
function C.Mailable(skip)
    local d, me = _G.TorporSimDB, key()
    local chars = db()
    local fac = pc(_G.UnitFactionGroup, "player")
    local realm = ns.RealmName and ns.RealmName() or pc(_G.GetRealmName)
    local guid = pc(_G.UnitGUID, "player")
    local hidden = type(d) == "table" and type(d.settings) == "table" and type(d.settings.hiddenAlts) == "table" and d.settings.hiddenAlts or {}
    local out = {}
    for k, e in pairs(chars) do
        if type(e) == "table" and k ~= me and not (guid and e.guid == guid) and not e.hidden and not hidden[k] and (skip or not C.IsSkip(e)) then
            local r = type(e.realm) == "string" and e.realm or nil -- a blank realm is a stale record, not a guess from the key
            if e.faction and e.faction == fac and r and r ~= "" and r ~= "?" and (not realm or realm == "?" or r == realm) then out[#out + 1] = { key = k, e = e } end
        end
    end
    table.sort(out, function(a, b)
        if (a.e.level or 0) ~= (b.e.level or 0) then return (a.e.level or 0) > (b.e.level or 0) end
        return a.key < b.key
    end)
    return out
end

-- "Name-Realm" for display: no trailing "-" or "?" when the realm came back empty or odd (Forever realms can); key: the db key,
-- used when the entry has no name
local function clean(v) v = type(v) == "string" and v:gsub("^%s+", ""):gsub("%s+$", "") or ""; return (v == "?" and "" or v) end
function C.DisplayName(e, k)
    e = type(e) == "table" and e or {}
    local name, realm = clean(e.name), clean(e.realm)
    if name ~= "" and clean(e.surname) ~= "" and not name:find(" ", 1, true) then name = name .. " " .. clean(e.surname) end
    if name == "" then
        local kn, kr = tostring(k or ""):match("^(.-)%-([^%-]*)$")
        name, realm = clean(kn or k), realm ~= "" and realm or clean(kr)
    end
    if name == "" then name = L["unknown"] end
    return realm ~= "" and (name .. "-" .. realm) or name, name, realm
end

-- "shaman-enhancement" / "Enhancement" / "?" -> "Enhancement" / ""
function C.SpecLabel(spec)
    spec = clean(spec):gsub("^%a+%-", "")
    return (spec:gsub("^%l", string.upper))
end

local STALE = { old = "over a week old", level = "level up since", gear = "new gear since" }
-- the "Last export" cell: "3 d ago" | "never" | "9 d ago - over a week old" (stale; gold)
function C.ExportCell(e, nowT, mine)
    if type(e) ~= "table" or not tonumber(e.export) then return L["never"], nil end
    local why = C.Stale(e, nowT, not mine)
    return C.Ago(e.export, nowT) .. (why and (" - " .. L[STALE[why]]) or ""), why
end

---------------------------------------------------------------- F055: mail expiry guard (72 h) and the account totals
-- The inbox snapshot (alts-datastore `mailIn` shape: from, at, expiresAt, items, money, cod; no subject or body) is written by
-- Mailbox.lua (F363, the one reader) through Alts.ScanMail on MAIL_INBOX_UPDATE while the mailbox is open. Owner-only: only the
-- expiring counts per character (F403, Ledger.MailSummary) leave, in the personal export (consent "personal"); the letters are never
-- exported or synced. This part only reads it.
C.MAIL_WARN = 3 * 86400
-- letters with items or gold that expire within 72 h and have not yet: -> n, soonest expiresAt
function C.MailExpiring(e, nowT)
    local n, soon = 0, nil
    for _, m in ipairs(type(e) == "table" and type(e.mailIn) == "table" and e.mailIn or {}) do
        local x = type(m) == "table" and tonumber(m.expiresAt)
        if x and x > nowT and x - nowT <= C.MAIL_WARN and ((tonumber(m.items) or 0) > 0 or (tonumber(m.money) or 0) > 0) then
            n = n + 1
            if not soon or x < soon then soon = x end
        end
    end
    return n, soon
end
-- every character with such letters, soonest first: { { key, name, n, soon, mine } }
function C.ExpiringMail(nowT)
    nowT = nowT or tonumber((pc(_G.time))) or 0
    local me, out = key(), {}
    for k, e in pairs(db()) do
        local n, soon = C.MailExpiring(e, nowT)
        if n > 0 then out[#out + 1] = { key = k, name = select(2, C.DisplayName(e, k)), n = n, soon = soon, mine = k == me } end
    end
    table.sort(out, function(a, b) if a.soon ~= b.soon then return a.soon < b.soon end return a.key < b.key end)
    return out
end
-- seconds -> "1 d 12 h" / "5 h" / "40 min"
function C.Left(s)
    s = math.max(0, tonumber(s) or 0)
    if s >= 86400 then return string.format(L["%.0f d %.0f h"], math.floor(s / 86400), math.floor(s % 86400 / 3600)) end
    if s >= 3600 then return string.format(L["%.0f h"], math.floor(s / 3600)) end
    return string.format(L["%.0f min"], math.floor(s / 60))
end
-- the login line, nil when nothing expires within 72 h
function C.MailLine(list, nowT)
    if #list == 0 then return nil end
    local parts = {}
    for _, x in ipairs(list) do
        parts[#parts + 1] = string.format(L["%s (%.0f %s, %s)"], x.mine and L["you"] or x.name, x.n, x.n == 1 and L["letter"] or L["letters"], C.Left(x.soon - nowT))
    end
    return L["Mail with items or gold expires within 3 days: "] .. table.concat(parts, ", ") .. L[" - open a mailbox on them"]
end
local mailDue = false
-- once per login, never in combat (waits for it to end); setting mailExpiry turns it off
function C.MailNudge()
    local S = ns.Settings
    if S and S.Get and S.Get("mailExpiry") == false then mailDue = false; return end
    if pc(_G.InCombatLockdown) then mailDue = true; return end
    mailDue = false
    local nowT = tonumber((pc(_G.time))) or 0
    local line = C.MailLine(C.ExpiringMail(nowT), nowT)
    if line then print("|cffF0B938TorporSim:|r " .. line) end
    return line
end
-- the account's vault: gold, item count in bags and banks, characters with rested xp and the most rested one ({ name, pct })
function C.Totals(chars)
    local t = { gold = 0, items = 0, chars = 0, rested = 0 }
    for k, e in pairs(type(chars) == "table" and chars or {}) do
        if type(e) == "table" then
            t.chars = t.chars + 1
            t.gold = t.gold + (tonumber(e.money) or 0)
            for _, list in ipairs({ e.bags, e.bank }) do
                for _, x in ipairs(type(list) == "table" and list or {}) do t.items = t.items + (type(x) == "table" and tonumber(x[2]) or 1) end
            end
            local p = C.RestedPct(e)
            if p and p > 0 then
                t.rested = t.rested + 1
                if not t.top or p > t.top.pct then t.top = { name = select(2, C.DisplayName(e, k)), pct = p } end
            end
        end
    end
    return t
end

---------------------------------------------------------------- LibDataBroker sources + John tool (F265)
-- "TorporSim Gold" (gold across the characters of this realm + faction), "TorporSim Guild" (members online, a count only: names and
-- zones can be secret in combat). Owner-only: the numbers are shown by the player's own broker display and never leave the machine
-- (no John tool for gold: tool results ride to the server). Absent LibStub/LDB: nothing happens.
local ROSTER_GAP = 10 -- GuildRoster: ask at most every 10 s
local function clock() local f = _G.GetTime; local t = type(f) == "function" and select(2, pcall(f)); return tonumber(t) or tonumber((pc(_G.time))) or 0 end
function C.GoldTotal()
    local k, realm = key(), ns.RealmName and ns.RealmName() or pc(_G.GetRealmName)
    local faction = pc(_G.UnitFactionGroup, "player")
    local total, n = 0, 0
    for ck, e in pairs(db()) do
        if type(e) == "table" and ck ~= k and e.realm == realm and (faction == nil or e.faction == faction) then
            total = total + (tonumber(e.money) or 0); n = n + 1
        end
    end
    local mine = tonumber((pc(_G.GetMoney)))
    if mine == nil then local e = db()[k]; mine = e and tonumber(e.money) or 0 end
    return total + mine, n + 1
end
function C.GoldText() return string.format("%.0fg", math.floor(C.GoldTotal() / 10000)) end
local lastAsk
function C.RequestRoster()
    local t = clock()
    if lastAsk and t - lastAsk < ROSTER_GAP then return false end
    lastAsk = t
    local g = _G.C_GuildInfo
    if g and g.GuildRoster then pcall(g.GuildRoster) elseif _G.GuildRoster then pcall(_G.GuildRoster) end
    return true
end
-- -> count | nil (no guild or unreadable)
function C.GuildOnline()
    if type(_G.IsInGuild) == "function" and not pc(_G.IsInGuild) then return nil end
    local _, on = pc(_G.GetNumGuildMembers)
    return tonumber(on)
end
local srcGold, srcGuild
local function ldb()
    local ok, lib = pcall(function() return _G.LibStub and _G.LibStub("LibDataBroker-1.1", true) end)
    return ok and type(lib) == "table" and lib.NewDataObject and lib or nil
end
local function newSource(lib, name, label, icon, onClick)
    local ok, o = pcall(lib.NewDataObject, lib, name, { type = "data source", text = "-", label = label, icon = icon, OnClick = onClick })
    return ok and type(o) == "table" and o or nil
end
function C.UpdateSources()
    local lib = ldb()
    if not lib then return end
    srcGold = srcGold or newSource(lib, "TorporSim Gold", "Gold", "Interface\\Icons\\INV_Misc_Coin_01", function() if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "chars") end end)
    srcGuild = srcGuild or newSource(lib, "TorporSim Guild", "Guild", "Interface\\Icons\\INV_Shirt_GuildTabard_01", function() C.RequestRoster() end)
    if srcGold then local t = C.GoldText(); if srcGold.text ~= t then srcGold.text = t end end
    if srcGuild then
        local inGuild = type(_G.IsInGuild) ~= "function" or pc(_G.IsInGuild)
        local n = C.GuildOnline()
        local t = not inGuild and "No guild" or (n and string.format("%.0f online", n) or "-")
        if srcGuild.text ~= t then srcGuild.text = t end
    end
end
function C.RegisterTools()
    local Tools = ns.Tools
    if Tools and Tools.Register then
        Tools.Register("guild.online_count", { kind = "read", desc = "How many guild members are online (a count only, no names)",
            returns = "{ online } | false", run = function() local n = C.GuildOnline(); if not n then return false end return { online = n } end })
    end
end
C.RegisterTools()

---------------------------------------------------------------- page model (drawn by ArmoryView.lua: list left, detail right)
local TH = ns.Theme
local function money(c) return ns.Panels and ns.Panels.Money and ns.Panels.Money(c) or tostring(c) end
-- rested xp as a share of this level's xp bar (0..150 %), nil when unknown or at the level cap; nowT projects an offline alt
function C.RestedPct(e, nowT)
    local r, m = tonumber(nowT) and C.RestedNow(e, nowT) or tonumber(e.rested), tonumber(e.xpMax)
    if not r or not m or m <= 0 then return nil end
    return math.floor(r / m * 100 + 0.5)
end
local function seenText(e, mine, nowT) return mine and L["online"] or C.Ago(e.seen, nowT) end

-- profession icons (game textures)
C.PROF_ICON = { Alchemy = "Trade_Alchemy", Blacksmithing = "Trade_BlackSmithing", Enchanting = "Trade_Engraving", Engineering = "Trade_Engineering",
    Herbalism = "Trade_Herbalism", Leatherworking = "Trade_LeatherWorking", Mining = "Trade_Mining", Skinning = "INV_Misc_Pelt_Wolf_01",
    Tailoring = "Trade_Tailoring", Jewelcrafting = "INV_Misc_Gem_01", Cooking = "INV_Misc_Food_15", ["First Aid"] = "Spell_Holy_SealOfSacrifice",
    Fishing = "Trade_Fishing" }
-- mini paper doll (the character frame's layout): left column, right column, weapons below
C.DOLL_L, C.DOLL_R, C.DOLL_B = { 1, 2, 3, 15, 5, 4, 19, 9 }, { 10, 6, 7, 8, 11, 12, 13, 14 }, { 16, 17, 18 }
C.DOLL_SLOT, C.DOLL_W = 36, 320
C.DOLL_H = 9 * (C.DOLL_SLOT + 4)
-- an empty slot shows the game's slot background (shirt, tabard, ...)
C.EMPTY_SLOT = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [4] = "Shirt", [5] = "Chest", [6] = "Waist", [7] = "Legs", [8] = "Feet", [9] = "Wrists",
    [10] = "Hands", [11] = "Finger", [12] = "Finger", [13] = "Trinket", [14] = "Trinket", [15] = "Chest", [16] = "MainHand", [17] = "SecondaryHand",
    [18] = "Ranged", [19] = "Tabard" }

local function mailChip(e, t) local n, soon = C.MailExpiring(e, t); return n > 0 and (L["Mail: "] .. C.Left(soon - t)) or nil end
-- one card per character: { key, name, cls, level, money, rested, xp, xpMax, seen, mine, selected }
function C.Cards(st, nowT)
    local me, out = key(), {}
    for _, r in ipairs(C.Rows()) do
        local e = r.e
        local _, name = C.DisplayName(e, r.key)
        local LK, nsaved = ns.Lockouts, 0 -- F041 chip: how many saved lockouts this character has
        if LK then nsaved = #LK.SavedLines(e) end
        out[#out + 1] = { key = r.key, name = name, cls = e.class, level = e.level, money = e.money, rested = C.RestedPct(e, r.key ~= me and nowT or nil), xp = e.xp, xpMax = e.xpMax,
            seen = r.key == me and L["Online now"] or (L["Last seen"] .. " " .. C.Ago(e.seen, nowT)), mine = r.key == me, selected = r.key == st.sel,
            reals = tonumber(e.reals), realLeft = (tonumber(e.realReset) or 0) > (tonumber(nowT) or tonumber((pc(_G.time))) or 0) and tonumber(e.realLeft) or nil,
            lock = nsaved > 0 and string.format(L["%.0f saved"], nsaved) or nil,
            mail = mailChip(e, tonumber(nowT) or tonumber((pc(_G.time))) or 0),
            wbuff = ns.WorldBuffs and ns.WorldBuffs.Chip(e, tonumber(nowT) or tonumber((pc(_G.time))) or 0) or nil } -- F050
    end
    return out
end

-- the Undermine Real chip of a card: "9 · 1 left today" (left = learned Real bosses not killed since the reset), nil without Reals
function C.RealChip(d)
    if not tonumber(d.reals) then return nil end
    return string.format("%.0f", d.reals) .. (d.realLeft and string.format(L[" · %.0f left today"], d.realLeft) or "")
end
-- reputation grouped under the game's headers: { { head, open, rows = { {name, st, cur, max} } } }; st.closed[head] folds one
function C.RepGroups(e, closed)
    local out, by = {}, {}
    for _, f in ipairs(e.rep or {}) do
        local h = f[5] or L["Other"]
        if not by[h] then by[h] = { head = h, open = not (closed and closed[h]), rows = {} }; out[#out + 1] = by[h] end
        table.insert(by[h].rows, { name = f[1], st = f[2], cur = f[3] or 0, max = f[4] or 0 })
    end
    return out
end

---------------------------------------------------------------- F360: alt sections (read-only views of the F357 store; nothing is written back)
local DAY = 86400
local function hidden(k, e)
    local h = _G.TorporSimDB and _G.TorporSimDB.settings and _G.TorporSimDB.settings.hiddenAlts
    return (type(e) == "table" and e.hidden) or (type(h) == "table" and h[k]) and true or false
end
-- gold waiting in an alt's mailbox (own transfers and AH sales; a cash-on-delivery letter is a bill, not gold). Counted once, on the receiver.
local function mailGold(e)
    local n = 0
    for _, m in ipairs(type(e.mailIn) == "table" and e.mailIn or {}) do
        if type(m) == "table" and not tonumber(m.cod) then n = n + (tonumber(m.money) or 0) end
    end
    return n
end
-- gold per visible character and the account total; change = purses now vs 7 days ago from the Ledger's day balances (only characters
-- the Ledger knew back then, on both sides), nil without history
function C.GoldView(nowT)
    nowT = tonumber(nowT) or tonumber((pc(_G.time))) or 0
    local out, me = { rows = {}, total = 0, days = 7 }, key()
    local G = ns.Ledger
    local bal = G and G.DB and G.Day and select(2, pcall(G.DB))
    bal = type(bal) == "table" and type(bal.bal) == "table" and bal.bal or {}
    local base = G and G.Day and G.Day(nowT - 7 * DAY)
    local now_, then_, any = 0, 0, false
    for _, r in ipairs(C.Rows()) do
        local e = r.e
        if not hidden(r.key, e) then
            local purse = tonumber(e.money) or 0
            local m = purse + mailGold(e)
            out.rows[#out.rows + 1] = { key = r.key, name = select(2, C.DisplayName(e, r.key)), money = m, mine = r.key == me }
            out.total = out.total + m
            local b, best = bal[r.key], nil
            if type(b) == "table" and base then
                for d, v in pairs(b) do if tonumber(d) and tonumber(v) and d <= base and (not best or d > best) then best = d end end
                if best then now_, then_, any = now_ + purse, then_ + b[best], true end
            end
        end
    end
    if any then out.change = now_ - then_ end
    return out
end
-- plain text, no glyphs: "1 290g 5s 3c", thousands apart by a space
local function coinText(c)
    c = math.floor(math.abs(tonumber(c) or 0))
    local g = string.format("%.0f", math.floor(c / 10000))
    g = g:reverse():gsub("(%d%d%d)", "%1 "):reverse():gsub("^ ", "")
    return string.format("%sg %.0fs %.0fc", g, math.floor(c / 100) % 100, c % 100)
end
function C.GoldFooter(g)
    local s = L["Account: "] .. coinText(g.total)
    if g.change then
        s = s .. "  " .. (g.change >= 0 and "+" or "-") .. coinText(g.change) .. " " .. string.format(L["vs %.0f days ago"], g.days or 7)
    end
    return s
end

local function spellInfo(id)
    local CS = _G.C_Spell
    local r = CS and CS.GetSpellInfo and pc(CS.GetSpellInfo, id)
    local name, icon
    if type(r) == "table" then name, icon = r.name, r.iconID else name, icon = pc(_G.GetSpellInfo, id), select(3, pc(_G.GetSpellInfo, id)) end
    return type(name) == "string" and name or (L["Recipe "] .. tostring(id)), icon or "Interface\\Icons\\INV_Misc_QuestionMark"
end
local function cdText(readyAt, nowT) return readyAt <= nowT and L["ready"] or string.format(L["ready in %s"], C.Left(readyAt - nowT)) end
-- one character's cooldowns, soonest first: { id, name, icon, text, ready }
function C.CdLines(e, nowT)
    nowT = tonumber(nowT) or tonumber((pc(_G.time))) or 0
    local out = {}
    for _, c in ipairs(ns.Alts and ns.Alts.Cooldowns and ns.Alts.Cooldowns(e, nowT) or {}) do
        local name, icon = spellInfo(c.id)
        out[#out + 1] = { id = c.id, name = name, icon = icon, readyAt = c.readyAt, ready = c.ready, text = name .. "  " .. cdText(c.readyAt, nowT) }
    end
    return out
end
-- the account strip: cooldowns ready now or within 24 h, every visible character, soonest first (empty = draw nothing)
function C.CooldownsDue(nowT)
    nowT = tonumber(nowT) or tonumber((pc(_G.time))) or 0
    local out = {}
    for _, r in ipairs(C.Rows()) do
        if not hidden(r.key, r.e) then
            for _, c in ipairs(C.CdLines(r.e, nowT)) do
                if c.readyAt <= nowT + DAY then c.char, c.key = select(2, C.DisplayName(r.e, r.key)), r.key; out[#out + 1] = c end
            end
        end
    end
    table.sort(out, function(a, b) if a.readyAt ~= b.readyAt then return a.readyAt < b.readyAt end return a.id < b.id end)
    return out
end
-- professions of one character: rank, max, recipe count from the crafting mirror (nil = never scanned: hint to open the window once)
function C.ProfBlock(e, k, nowT)
    local mirror = _G.TorporSimDB and _G.TorporSimDB.craftAlts
    mirror = type(mirror) == "table" and type(mirror[k]) == "table" and type(mirror[k].profs) == "table" and mirror[k].profs or {}
    local out = {}
    for _, p in ipairs(type(e.profs) == "table" and e.profs or {}) do
        local m = mirror[p[1]]
        local scanned = type(m) == "table" and type(m.recipes) == "table" and tonumber(m.at) ~= nil
        out[#out + 1] = { name = p[1], rank = p[2] or 0, max = p[3] or 0, icon = "Interface\\Icons\\" .. (C.PROF_ICON[p[1]] or "INV_Misc_QuestionMark"),
            scanned = scanned, recipes = scanned and #m.recipes or nil, at = scanned and C.Ago(m.at, nowT) or nil,
            hint = (not scanned) and L["recipes not scanned: open the profession once"] or nil }
    end
    return out
end
-- "~45% rested, resting": ~ when it is projected (an alt logged out), no ~ for the character playing now; nil when unknown or none
function C.RestedText(e, mine, nowT)
    local p = C.RestedPct(e, (not mine) and nowT or nil)
    if not p or p <= 0 then return nil end
    return (mine and "" or "~") .. string.format(L["%.0f%% rested"], p) .. (e.resting and (", " .. L["resting"]) or "")
end
-- the quest log as last read: count, done count, rows by title ("Title (level)" plus " done"); nil when never scanned
function C.QuestBlock(e)
    if type(e.quests) ~= "table" or not tonumber(e.questsAt) then return nil end
    local rows, done = {}, 0
    for id, q in pairs(e.quests) do
        if type(q) == "table" then
            local t = tostring(q.t or id) .. (q.lvl and (" (" .. string.format("%.0f", q.lvl) .. ")") or "")
            if q.done then done = done + 1; t = t .. " " .. L["done"] end
            rows[#rows + 1] = { text = t, done = q.done and true or false, title = tostring(q.t or id) }
        end
    end
    table.sort(rows, function(a, b) return a.title < b.title end)
    return { count = #rows, done = done, rows = rows, at = e.questsAt }
end
-- cross-alt reputation: one row per faction (by name), one column per visible character (as the card list orders them); false = unknown
function C.RepGrid(nowT)
    local cols, by, rows = {}, {}, {}
    for _, r in ipairs(C.Rows()) do
        if not hidden(r.key, r.e) then
            cols[#cols + 1] = { key = r.key, name = select(2, C.DisplayName(r.e, r.key)), cls = r.e.class }
        end
    end
    for ci, c in ipairs(cols) do
        for _, f in ipairs(type(db()[c.key].rep) == "table" and db()[c.key].rep or {}) do
            local row = by[f[1]]
            if not row then row = { name = f[1], head = f[5], cells = {} }; by[f[1]] = row; rows[#rows + 1] = row end
            row.cells[ci] = { st = f[2], cur = f[3] or 0, max = f[4] or 0 }
        end
    end
    for _, row in ipairs(rows) do for i = 1, #cols do row.cells[i] = row.cells[i] or false end end
    table.sort(rows, function(a, b) return a.name < b.name end)
    return { cols = cols, rows = rows }
end
local gridOn = false
function C.GridOn() return gridOn end
function C.SetGrid(on) gridOn = on and true or false; if C.TabRefresh then C.TabRefresh() end end

-- the detail of one character
function C.Detail(e, k, mine, nowT, closed)
    local cls = (e.class or ""):gsub("^%l", string.upper)
    local spec = C.SpecLabel(e.spec)
    local profs = C.ProfBlock(e, k, nowT) -- F360: rank, max, recipe count or the scan hint
    local cell, why = C.ExportCell(e, nowT, mine)
    return {
        name = select(2, C.DisplayName(e, k)), cls = e.class, mine = mine,
        line = string.format(L["Level %s %s"], tostring(e.level or "?"), ((e.race and (e.race .. " ")) or "") .. cls) .. (spec ~= "" and (" · " .. spec) or ""),
        ilvl = tonumber(e.ilvl), money = e.money, zone = e.zone, rested = C.RestedPct(e, not mine and nowT or nil), restedText = C.RestedText(e, mine, nowT), xp = e.xp, xpMax = e.xpMax,
        seen = mine and L["Online now"] or (L["Last seen"] .. " " .. C.Ago(e.seen, nowT)), export = cell, stale = why,
        cds = C.CdLines(e, nowT), quests = C.QuestBlock(e), profs = profs, gear = e.gear or {}, rep = C.RepGroups(e, closed), bags = e.bags, bank = e.bank,
        bankAt = e.bankAt and C.Ago(e.bankAt, nowT) or nil,
        -- F357: the other locations, each with its age (nil = never seen there)
        more = (function()
            local out = {}
            for _, w in ipairs({ { "keyring", L["Keyring"] }, { "mail", L["Mailbox"] }, { "ah", L["Auctions"] } }) do
                local l = C.Items(e, w[1])
                if l then out[#out + 1] = { title = w[2], items = l, at = C.Ago(C.LocAt(e, w[1]), nowT) } end
            end
            return out
        end)(),
        -- F041: the account's new instances this hour and this character's saved raid/dungeon lockouts
        coll = ns.Collections and ns.Collections.Lines and ns.Collections.Lines(e) or nil, -- F343
        hour = ns.Lockouts and ns.Lockouts.Status(nowT) or nil, saved = ns.Lockouts and ns.Lockouts.SavedLines(e) or {},
        -- F066: this character's profession cooldowns (owner-only, local)
        cooldowns = ns.Professions and ns.Professions.CooldownLines and ns.Professions.CooldownLines(e, nowT) or {},
        stats = C.OwnStats(e, nowT), -- F356
    }
end

---------------------------------------------------------------- F356 statistics (spec irs-stats s4, s10, s11): your characters' sheets with
-- "since last time" gains, and the inspected sheets saved on this computer (never exported) as a second list on the same page
local function SS() return ns.Stats end
-- one of your characters: its newest saved sheet (saved at login and logout, out of combat and outside instances)
function C.OwnStats(e, nowT)
    local S = SS()
    local list = S and type(e.guid) == "string" and S.History(e.guid) or {}
    local c = list[#list]
    if not c then return { empty = L["No statistics saved yet: log in on this character once (saved out of combat and outside instances)"] } end
    local out = S.Sheet(c, { list = list, now = nowT })
    out.read = C.Ago(c.at, nowT)
    return out
end
-- the inspected sheets saved here: { { guid, name, cls, level, guild, at, n } }; by "recent" (default), "name" or "level"
C.SORTS = { recent = true, name = true, level = true }
function C.Inspected(by)
    local S, out = SS(), {}
    for guid, l in pairs(S and S.All() or {}) do
        local c = type(l) == "table" and l[#l]
        if type(c) == "table" and not c.own then
            out[#out + 1] = { guid = guid, name = c.name or L["unknown"], cls = type(c.class) == "string" and c.class:lower() or nil, level = c.level,
                guild = c.guild, at = c.at or 0, n = #l }
        end
    end
    by = C.SORTS[by] and by or "recent"
    table.sort(out, function(a, b)
        if by == "level" and (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        if by == "recent" and a.at ~= b.at then return a.at > b.at end
        if a.name ~= b.name then return a.name < b.name end
        return a.guid < b.guid
    end)
    return out
end
-- an inspected sheet's detail: who, when read, the sheet; compare with me (off by default, remembered) puts your live sheet beside it
function C.InspectedDetail(x, nowT)
    local S = SS()
    local list = S.History(x.guid)
    local c = list[#list]
    local cmp = S.CompareOn()
    local mine = cmp and S.ReadOwn() or nil
    local cls = (x.cls or ""):gsub("^%l", string.upper)
    return { inspected = true, guid = x.guid, name = x.name, cls = x.cls, compare = cmp,
        line = string.format(L["Level %s %s"], tostring(x.level or "?"), cls) .. (x.guild and (" · <" .. x.guild .. ">") or ""),
        seen = L["Read"] .. " " .. C.Ago(x.at, nowT) .. " · " .. (x.n == 1 and L["1 sheet kept"] or string.format(L["%.0f sheets kept"], x.n)),
        privacy = L["On this computer only"], privacyTip = L["Saved on this computer only: never exported, synced or shown to John"],
        stats = S.Sheet(c, { mine = mine or (cmp and { e = {} }) or nil, list = list, now = nowT }) }
end

function C.Model(st)
    C.Save()
    local nowT = pc(_G.time)
    if st.list == "inspected" and SS() then -- F356: the inspected sheets in the same page
        local m, list, pick = { cards = {}, inspected = true }, C.Inspected(st.sort), nil
        for _, x in ipairs(list) do if x.guid == st.isel then pick = x end end
        pick = pick or list[1]
        st.isel = pick and pick.guid or nil
        for _, x in ipairs(list) do
            m.cards[#m.cards + 1] = { key = x.guid, name = x.name, cls = x.cls, level = x.level, inspected = true, selected = x == pick,
                seen = L["Read"] .. " " .. C.Ago(x.at, nowT) }
        end
        if pick then m.detail = C.InspectedDetail(pick, nowT) end
        return m
    end
    if not st.sel or not db()[st.sel] then st.sel = key() end
    local m = { cards = C.Cards(st, nowT), gold = C.GoldView(nowT), due = C.CooldownsDue(nowT) }
    m.footer = C.GoldFooter(m.gold)
    m.grid = gridOn and C.RepGrid(nowT) or nil
    local e = db()[st.sel]
    if e then m.detail = C.Detail(e, st.sel, st.sel == key(), nowT, st.closed) end
    return m
end

---------------------------------------------------------------- page: character cards left, the detail as sections right (scrolls)
local V = { st = { closed = {}, sopen = {} } }
-- John (Alts.lua alts.open) and other pages pick the character the page shows
-- which: nil (your characters) | "inspected" (F356: k is the sheet's GUID)
function C.Select(k, which)
    V.st.list = which == "inspected" and "inspected" or nil
    if which == "inspected" then V.st.isel = k else V.st.sel = k end
end
function C.Selected(which) if which == "inspected" then return V.st.isel end return V.st.sel end
-- John tools (F300): open a sheet, sort the inspected list; never a statistic's value
function C.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["stats.open"] then return end
    TL.Register("stats.open", { kind = "action", desc = "Open the Characters page on the Statistics of one of the player's characters or of an inspected player saved on this computer (by name)",
        args = { name = { type = "string", req = true, max = 40 } }, returns = "true | false (no such sheet)",
        run = function(a)
            local want = a.name:lower()
            local function hit(n) n = tostring(n or ""):lower(); return n == want or n:match("^%S+") == want end
            local pick, which
            for k, e in pairs(db()) do if type(e) == "table" and hit(select(2, C.DisplayName(e, k))) then pick = k; break end end
            if not pick then for _, x in ipairs(C.Inspected()) do if hit(x.name) then pick, which = x.guid, "inspected"; break end end end
            if not pick then return false end
            C.Select(pick, which)
            if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "chars") end
            if C.TabRefresh then pcall(C.TabRefresh) end
            return true
        end })
    TL.Register("stats.sort", { kind = "action", desc = "Sort the inspected statistics sheets in the Characters page by name, last read or level",
        args = { by = { type = "enum", req = true, values = { "name", "recent", "level" } } }, returns = "{ by }",
        run = function(a) V.st.sort = a.by; if C.TabRefresh then pcall(C.TabRefresh) end; return { by = a.by } end })
end

local CARD_H, PAD = 62, 10
local function itemTip(self)
    local G = _G.GameTooltip
    if not (G and self.id) then return end
    G:SetOwner(self, "ANCHOR_RIGHT"); pcall(G.SetHyperlink, G, "item:" .. self.id); G:Show()
end
local function hideTip() if _G.GameTooltip then _G.GameTooltip:Hide() end end
local function itemInfo(id) return ns.ArmoryView.ItemInfo(id) end

local function makeCard(parent)
    local T = ns.Theme
    local c = T.Panel(parent, T.C.panel, T.C.border, "Button")
    c:SetHeight(CARD_H - 4)
    local hl = T.Fill(c, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); hl:SetAllPoints()
    c.port = c:CreateTexture(nil, "ARTWORK"); c.port:SetSize(34, 34); c.port:SetPoint("TOPLEFT", 8, -8)
    c.name = T.Heading(c, "", 12); c.name:SetPoint("TOPLEFT", 48, -8); c.name:SetWordWrap(false)
    c.gold = T.Text(c, "", T.C.gold); c.gold:SetPoint("TOPRIGHT", -8, -9); c.gold:SetJustifyH("RIGHT")
    c.chip = T.Panel(c, T.C.panel2, T.C.border); c.chip:SetSize(70, 14); c.chip:SetPoint("TOPRIGHT", -8, -24)
    c.sub = T.Text(c, "", T.C.muted); c.sub:SetPoint("TOPLEFT", 48, -25); c.sub:SetPoint("RIGHT", c.chip, "LEFT", -4, 0); c.sub:SetWordWrap(false) -- never under the chip
    c.chipT = T.Text(c.chip, "", T.C.blue or T.C.text); c.chipT:SetPoint("CENTER")
    c.real = T.Panel(c, T.C.panel2, T.C.border); c.real:SetSize(40, 14) -- F154: Reals owned (icon) and left today
    c.real.icon = c.real:CreateTexture(nil, "ARTWORK"); c.real.icon:SetSize(12, 12); c.real.icon:SetPoint("LEFT", 2, 0)
    c.real.icon:SetTexture(ns.Compat and ns.Compat.ItemIcon and ns.Compat.ItemIcon(226404) or "Interface\\Icons\\INV_Misc_Coin_17")
    c.real.t = T.Text(c.real, "", T.C.gold or T.C.text); c.real.t:SetPoint("LEFT", c.real.icon, "RIGHT", 3, 0)
    c.bar = T.Bar(c, 100, 4); c.bar:SetPoint("BOTTOMLEFT", 48, 8); c.bar:SetPoint("RIGHT", c, "RIGHT", -8, 0)
    c:SetScript("OnClick", function(self) if self.key then if self.inspected then V.st.isel = self.key else V.st.sel = self.key end; C.TabRefresh() end end)
    return c
end
local function bindCard(c, d)
    local T = ns.Theme
    c.key, c.inspected = d.key, d.inspected
    c.bar:SetShown(not d.inspected)
    ns.ArmoryView.SetClassPortrait(c.port, d.cls)
    c.name:SetText(d.name); T.SetColor(c.name, T.ClassColor(d.cls))
    c.gold:SetText(d.money and money(d.money) or "")
    c.sub:SetText(T.Hex("gold", tostring(d.level or "-")) .. " " .. tostring(d.cls or ""):gsub("^%l", string.upper) .. " · " .. d.seen)
    local chip = {} -- mail expiring within 72 h (F055, red), rested, and the saved lockouts (F041)
    if d.mail then chip[#chip + 1] = "|cffD92B2B" .. d.mail .. "|r" end
    if (d.rested or 0) > 0 then chip[#chip + 1] = string.format(L["%d%% rested"], d.rested) end
    if d.lock then chip[#chip + 1] = d.lock end
    if d.wbuff then chip[#chip + 1] = d.wbuff end -- F050: world buff time left / expired
    c.chip:SetShown(#chip > 0); c.chipT:SetText(table.concat(chip, " · "))
    c.chip:SetWidth(math.max(70, (tonumber(c.chipT:GetStringWidth()) or 0) + 12)) -- the chip holds its text: never spills over "Online now"
    local rt = C.RealChip(d)
    c.real:SetShown(rt ~= nil); c.real.t:SetText(rt or "")
    c.real:SetWidth((tonumber(c.real.t:GetStringWidth()) or 0) + 21)
    c.real:ClearAllPoints(); c.real:SetPoint("BOTTOMRIGHT", -8, 3) -- the bottom row: the XP bar ends before it, the sub line keeps its room
    c.bar:SetPoint("RIGHT", rt and c.real or c, rt and "LEFT" or "RIGHT", rt and -6 or -8, 0)
    c.bar:Set(d.xp or 0, d.xpMax or 0)
    T.Backdrop(c, d.selected and T.C.panel2 or T.C.panel, d.selected and T.C.gold or T.C.border)
end

-- right side: pooled widgets inside a scroll child, laid out top to bottom on every refresh
local function pool(list, i, make) local w = list[i]; if not w then w = make(); list[i] = w end; w:Show(); return w end
local function hideFrom(list, n) for i = n + 1, #list do list[i]:Hide() end end

-- F356 the Statistics section: legend, overview groups (Combat open, the rest folded; a click toggles), Dungeons & Raids rows.
-- Values right, then the gain (green) or, comparing, your number (gold). A row's tooltip names why a value is missing.
local function statTip(self)
    local G = _G.GameTooltip
    if not (G and self.tipText) then return end
    G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(self.tipText, 1, 1, 1, true); G:Show()
end
local function drawStats(D, body, W, w, y)
    local T, ss = ns.Theme, D.stats
    local hi, ri = 0, 0
    W.stEmpty:SetShown(ss.empty ~= nil)
    if ss.empty then W.stEmpty:SetPoint("TOPLEFT", 4, y); W.stEmpty:SetWidth(w - 8); W.stEmpty:SetText(ss.empty); hideFrom(W.shead, 0); hideFrom(W.srows, 0); return y - 20 end
    local VX = w - 86 -- the value column ends at VX, the gain / your column after it
    local function head(key, text, open)
        hi = hi + 1
        local h = pool(W.shead, hi, function()
            local b = _G.CreateFrame("Button", nil, body); b:SetHeight(18)
            b.t = T.Text(b, "", T.C.gold, true); b.t:SetPoint("LEFT", 2, 0)
            b:SetScript("OnClick", function(self) V.st.sopen[self.key] = not self.open; C.TabRefresh() end)
            return b
        end)
        h.key, h.open = key, open
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, y); h:SetWidth(w)
        h.t:SetText((open and "- " or "+ ") .. text)
        y = y - 20
    end
    local function row(label, value, extra, tip, muted)
        ri = ri + 1
        local r = pool(W.srows, ri, function()
            local x = _G.CreateFrame("Frame", nil, body); x:SetHeight(16)
            if x.EnableMouse then x:EnableMouse(true) end
            x:SetScript("OnEnter", statTip); x:SetScript("OnLeave", hideTip)
            x.name = T.Text(x, "", T.C.text); x.name:SetPoint("LEFT", 14, 0); x.name:SetWordWrap(false); x.name:SetJustifyH("LEFT")
            x.val = T.Text(x, "", T.C.white); x.val:SetJustifyH("RIGHT"); x.val:SetWordWrap(false)
            x.extra = T.Text(x, "", T.C.green); x.extra:SetJustifyH("RIGHT"); x.extra:SetWordWrap(false)
            return x
        end)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, y); r:SetWidth(w)
        r.name:SetWidth(VX - 96); r.name:SetText(label)
        r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", r, "LEFT", VX, 0); r.val:SetWidth(78)
        r.extra:ClearAllPoints(); r.extra:SetPoint("RIGHT", r, "LEFT", w - 4, 0); r.extra:SetWidth(78)
        r.val:SetText(value or "-"); T.SetColor(r.val, muted and T.C.muted or T.C.white)
        r.extra:SetText(extra or "")
        r.tipText = tip
        y = y - 16
    end
    local function extra(x) if x.you then return T.Hex("gold", x.you) end return x.gain and T.Hex("green", x.gain) or nil end
    if D.compare then row("", T.Hex("muted", L["them"]), T.Hex("muted", L["you"])) end
    for i, g in ipairs(ss.groups) do
        if #g.rows > 0 then
            local key = "g:" .. g.title
            local open = V.st.sopen[key]
            if open == nil then open = i == 1 end
            head(key, L[g.title] .. T.Hex("muted", "  " .. #g.rows .. (g.gains > 0 and (" · " .. string.format(L["%.0f up"], g.gains)) or "")), open)
            if open then for _, x in ipairs(g.rows) do row(L[x.label], x.value, extra(x), x.tip) end end
            y = y - 2
        end
    end
    local open = V.st.sopen["dungeons"]
    if open == nil then open = true end
    head("dungeons", L["Dungeons & Raids"] .. T.Hex("muted", "  " .. ss.cleared), open)
    if open then
        for _, x in ipairs(ss.dungeons) do
            local name = L[x.name] .. (x.raid and T.Hex("muted", " (" .. L["raid"] .. ")") or "")
            if x.n then row(name, string.format("%.0f", x.n), extra(x), L["Final-boss kills counted by the game"])
            else row(name, x.note and L[x.note] or "-", x.you and T.Hex("gold", x.you) or nil, x.tip and L[x.tip], true) end
        end
    end
    hideFrom(W.shead, hi); hideFrom(W.srows, ri)
    return y - 6
end

local function drawDetail(D)
    local T, R = ns.Theme, ns.Rep
    local body, W = V.body, V.W
    local w = math.max(300, (tonumber(V.scroll:GetWidth()) or 600) - 24)
    body:SetWidth(w)
    for _, x in ipairs(W.secs) do x:Hide(); x.line:Hide() end
    local y, ns_ = -4, 0
    local function section(text)
        ns_ = ns_ + 1
        local h = W.secs[ns_]
        if not h then h = T.Section(body, "", 0, 0); W.secs[ns_] = h end
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, y); h:SetText(text); h:Show(); h.line:Show()
        y = y - 22
    end
    -- header: model (you) or class portrait (alts), name, level race class spec, item level, gold, where, xp bar with numbers
    local hd = W.head
    hd:SetPoint("TOPLEFT", 0, y); hd:SetWidth(w)
    -- header: a small portrait (yours from the game, an alt's class portrait); the model stands in the paper doll
    if not (D.mine and pcall(_G.SetPortraitTexture, hd.port, "player")) then ns.ArmoryView.SetClassPortrait(hd.port, D.cls) end
    if V.model then V.model:SetShown(D.mine and true or false) end
    W.doll.port:SetShown(not (D.mine and V.model)); ns.ArmoryView.SetClassPortrait(W.doll.port, D.cls)
    hd.name:SetText(D.name); T.SetColor(hd.name, T.ClassColor(D.cls))
    hd.line:SetText(D.line); hd.ilvl:SetText(D.ilvl and string.format(L["item level %.1f"], D.ilvl) or "")
    hd.gold:SetText(D.money and money(D.money) or "-")
    -- three separate things (owner: "Online now" ran into "87% rested"): where you are on its line, the XP bar, and rested on the bar's own text
    hd.where:SetText(D.seen .. (D.zone and (" · " .. D.zone) or ""))
    local hasXp = (tonumber(D.xpMax) or 0) > 0
    hd.xp:SetShown(hasXp); hd.xpT:SetShown(hasXp)
    if hasXp then
        hd.xp:Set(D.xp or 0, D.xpMax)
        hd.xpT:SetText(string.format(L["XP %d / %d"], D.xp or 0, D.xpMax) .. (D.restedText and ("  ·  " .. D.restedText) or ""))
    end
    hd.export:SetText(D.inspected and (D.compare and L["Compare: on"] or L["Compare with me"]) or D.mine and L["Export now"] or L["Forget"])
    hd.export:SetWidth(D.inspected and 120 or 84)
    hd.export.tip = D.inspected and (L["Your own sheet beside theirs (no gains while comparing)"] .. "\n" .. D.privacyTip) or L["Export this character and copy the string to wowsim.torpor.dk (or forget an alt)"]
    hd.skip:SetText(C.IsSkip(db()[V.st.sel or key()]) and L["Crafting alt: on"] or L["Crafting alt: off"]) hd.skip:SetShown(not D.inspected) -- review w19: no record of ours to flag on an inspected sheet
    hd.last:SetText(D.inspected and T.Hex("muted", D.privacy) or (L["Last export"] .. ": " .. (D.stale and T.Hex("gold", D.export) or D.export)))
    y = y - 128
    if D.inspected then -- F356: an inspected sheet shows its Statistics only
        hd.gold:SetText(""); hd.ilvl:SetText(""); hd.xp:Hide(); hd.xpT:Hide(); W.doll:Hide()
        for _, k in ipairs({ "none1", "none2", "none3", "none4" }) do W[k]:Hide() end
        for _, l in ipairs({ W.profs, W.locks, W.rhead, W.rrows, W.cells }) do hideFrom(l, 0) end
        section(L["Statistics"] .. T.Hex("muted", D.stats.legend and ("  " .. D.stats.legend) or ""))
        y = drawStats(D, body, W, w, y)
        body:SetHeight(-y + PAD)
        return
    end
    W.doll:Show()
    -- F360: cooldowns ready now or due within 24 h, every character (nothing drawn when none is due)
    local di = 0
    if #(V.due or {}) > 0 then
        section(L["Cooldowns due"])
        for _, c in ipairs(V.due) do
            if di >= 10 then break end
            di = di + 1
            local row = pool(W.due, di, function()
                local f = _G.CreateFrame("Frame", nil, body); f:SetHeight(18)
                f.icon = T.Icon(f, 16); f.icon:SetPoint("LEFT", 4, 0)
                f.t = T.Text(f, "", T.C.text); f.t:SetPoint("LEFT", 26, 0); f.t:SetWordWrap(false)
                return f
            end)
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, y); row:SetWidth(w)
            row.icon:SetItem(c.icon); row.t:SetWidth(w - 30)
            row.t:SetText(c.char .. ": " .. c.text); T.SetColor(row.t, c.ready and T.C.green or T.C.muted)
            y = y - 18
        end
        if #V.due > di then
            di = di + 1
            local row = pool(W.due, di, function() local f = _G.CreateFrame("Frame", nil, body); f:SetHeight(18); f.icon = T.Icon(f, 1); f.t = T.Text(f, "", T.C.muted); f.t:SetPoint("LEFT", 26, 0); return f end)
            row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, y); row.t:SetText(string.format(L["+%.0f more"], #V.due - di + 1)); row.icon:Hide()
            y = y - 18
        end
        y = y - 6
    end
    hideFrom(W.due, di)
    -- professions: square tiles
    section(L["Professions"])
    local n = 0
    for i, p in ipairs(D.profs) do
        n = i
        local t = pool(W.profs, i, function()
            local f = T.Panel(body, T.C.panel, T.C.border); f:SetSize(150, 58)
            f.icon = T.Icon(f, 32); f.icon:SetPoint("TOPLEFT", 6, -6)
            f.name = T.Text(f, "", T.C.text, true); f.name:SetPoint("TOPLEFT", 44, -8); f.name:SetWidth(100); f.name:SetWordWrap(false)
            f.bar = T.Bar(f, 138, 6); f.bar:SetPoint("BOTTOMLEFT", 6, 8)
            f.num = T.Text(f, "", T.C.muted); f.num:SetPoint("TOPLEFT", 44, -26)
            return f
        end)
        local col, row = (i - 1) % 4, math.floor((i - 1) / 4)
        t:ClearAllPoints(); t:SetPoint("TOPLEFT", col * 156, y - row * 64)
        t.icon:SetItem(p.icon); t.name:SetText(L[p.name]); t.num:SetText(p.rank .. " / " .. p.max); t.bar:Set(p.rank, p.max)
    end
    hideFrom(W.profs, n)
    W.none1:SetShown(n == 0); W.none1:SetPoint("TOPLEFT", 0, y)
    y = y - (n == 0 and 20 or math.ceil(n / 4) * 64)
    -- F360: recipes known per profession (or the scan hint), then this character's cooldowns with their icons
    local pi = 0
    for _, p in ipairs(D.profs) do
        pi = pi + 1
        local fs = pool(W.precs, pi, function() local x = T.Text(body, "", T.C.muted); x:SetWordWrap(false); return x end)
        fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 4, y); fs:SetWidth(w - 8)
        fs:SetText(L[p.name] .. "  " .. (p.scanned and (string.format(L["%.0f recipes"], p.recipes) .. T.Hex("muted", "  " .. string.format(L["seen %s"], p.at or "?"))) or p.hint))
        T.SetColor(fs, p.scanned and T.C.text or T.C.gold)
        y = y - 16
    end
    hideFrom(W.precs, pi)
    local ci = 0
    for _, c in ipairs(D.cds or {}) do
        ci = ci + 1
        local row = pool(W.cdrows, ci, function()
            local f = _G.CreateFrame("Frame", nil, body); f:SetHeight(18)
            f.icon = T.Icon(f, 16); f.icon:SetPoint("LEFT", 4, 0)
            f.t = T.Text(f, "", T.C.text); f.t:SetPoint("LEFT", 26, 0); f.t:SetWordWrap(false)
            return f
        end)
        row:ClearAllPoints(); row:SetPoint("TOPLEFT", 0, y); row:SetWidth(w); row.t:SetWidth(w - 30)
        row.icon:SetItem(c.icon); row.t:SetText(c.text); T.SetColor(row.t, c.ready and T.C.green or T.C.muted)
        y = y - 18
    end
    hideFrom(W.cdrows, ci)
    -- collections (F343): mounts, pets, recipes, titles with the first missing ones (icon, name, where to get it)
    section(L["Collections"])
    local ci = 0
    local function cline(init)
        ci = ci + 1
        local r = pool(W.coll, ci, function()
            local x = _G.CreateFrame("Frame", nil, body); x:SetHeight(20)
            x.icon = T.Icon(x, 18); x.icon:SetPoint("LEFT", 0, 0)
            x.name = T.Text(x, "", T.C.text); x.name:SetPoint("LEFT", 24, 0); x.name:SetWidth(150); x.name:SetWordWrap(false)
            x.hint = T.Text(x, "", T.C.muted); x.hint:SetPoint("LEFT", 180, 0); x.hint:SetPoint("RIGHT", 0, 0); x.hint:SetWordWrap(false)
            return x
        end)
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 4, y); r:SetWidth(w - 8)
        y = y - 20
        return r
    end
    local CO = D.coll or {}
    for _, row in ipairs(CO.rows or {}) do
        local r = cline()
        r.icon:Hide(); r.name:SetText(row.label); r.hint:SetText(row.text); T.SetColor(r.hint, T.C.text)
    end
    for _, m in ipairs(CO.missing or {}) do
        local r = cline()
        r.icon:Show(); r.icon:SetItem(m.icon or "Interface\\Icons\\INV_Misc_QuestionMark"); r.name:SetText(m.name); r.hint:SetText(m.hint or ""); T.SetColor(r.hint, T.C.muted)
    end
    hideFrom(W.coll, ci)
    W.none5:SetShown(ci == 0); W.none5:SetPoint("TOPLEFT", 0, y)
    if ci == 0 then y = y - 20 end
    y = y - 6
    -- lockouts (F041): the account's new instances this hour, then this character's saved raids/dungeons, soonest reset first
    section(L["Lockouts"])
    local ll = { { D.hour, T.C.text } }
    for _, l in ipairs(D.saved or {}) do ll[#ll + 1] = { l, T.C.muted } end
    if #ll == 1 then ll[2] = { L["Not saved to any instance"], T.C.muted } end
    local li = 0
    for _, l in ipairs(ll) do
        if l[1] then
            li = li + 1
            local fs = pool(W.locks, li, function() local x = T.Text(body, "", T.C.text); x:SetWordWrap(false); return x end)
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 4, y); fs:SetWidth(w - 8); fs:SetText(l[1]); T.SetColor(fs, l[2])
            y = y - 16
        end
    end
    hideFrom(W.locks, li)
    y = y - 6
    -- statistics (F356): the newest saved sheet, gains since the visit before
    section(L["Statistics"] .. T.Hex("muted", (D.stats.read and ("  " .. string.format(L["saved %s"], D.stats.read)) or "") .. (D.stats.legend and ("  ·  " .. D.stats.legend) or "")))
    y = drawStats(D, body, W, w, y)
    -- F360: quests as last read (count, the list, finished ones marked in words)
    if D.quests then
        section(L["Quests"] .. T.Hex("muted", "  " .. string.format(L["%.0f in the log, %.0f done"], D.quests.count, D.quests.done)))
        local qi = 0
        for _, q in ipairs(D.quests.rows) do
            if qi >= 12 then break end
            qi = qi + 1
            local fs = pool(W.quests, qi, function() local x = T.Text(body, "", T.C.text); x:SetWordWrap(false); return x end)
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 4, y); fs:SetWidth(w - 8); fs:SetText(q.text); T.SetColor(fs, q.done and T.C.green or T.C.text)
            y = y - 16
        end
        if D.quests.count > qi then
            qi = qi + 1
            local fs = pool(W.quests, qi, function() local x = T.Text(body, "", T.C.muted); return x end)
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 4, y); fs:SetText(string.format(L["+%.0f more"], D.quests.count - qi + 1)); T.SetColor(fs, T.C.muted)
            y = y - 16
        end
        hideFrom(W.quests, qi)
        y = y - 6
    else hideFrom(W.quests, 0) end
    -- gear: mini paper doll with quality borders and item level corners
    section(L["Gear"])
    local g = W.doll
    g:SetPoint("TOPLEFT", 0, y)
    for inv, b in pairs(g.slots) do
        local id = D.gear[inv]
        b.id = id
        if id then
            local _, q, tex, il = itemInfo(id)
            b:SetItem(tex, q); b.il:SetText(il and tostring(il) or "")
        else b:SetItem("Interface\\PaperDoll\\UI-PaperDoll-Slot-" .. (C.EMPTY_SLOT[inv] or "Chest")); b.il:SetText("") end
    end
    y = y - C.DOLL_H - 8
    -- reputation: collapsible headers, standing-coloured bars with the standing inside
    section(L["Reputation"])
    W.gridBtn:ClearAllPoints(); W.gridBtn:SetPoint("TOPRIGHT", body, "TOPRIGHT", 0, y + 22)
    W.gridBtn:SetText(V.grid and L["This character"] or L["All characters"])
    local gi2 = 0
    if V.grid then -- F360: one row per faction, one column per character
        local G = V.grid
        local cw = math.max(60, math.min(110, math.floor((w - 190) / math.max(1, #G.cols))))
        for ci2, c in ipairs(G.cols) do
            gi2 = gi2 + 1
            local fs = pool(W.gcells, gi2, function() local x = T.Text(body, "", T.C.text); x:SetWordWrap(false); return x end)
            fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 190 + (ci2 - 1) * cw, y); fs:SetWidth(cw - 4); fs:SetText(c.name); T.SetColor(fs, T.ClassColor(c.cls))
        end
        y = y - 18
        for _, row in ipairs(G.rows) do
            gi2 = gi2 + 1
            local nm = pool(W.gcells, gi2, function() local x = T.Text(body, "", T.C.text); x:SetWordWrap(false); return x end)
            nm:ClearAllPoints(); nm:SetPoint("TOPLEFT", 4, y); nm:SetWidth(180); nm:SetText(row.name); T.SetColor(nm, T.C.text)
            for ci2, cell in ipairs(row.cells) do
                gi2 = gi2 + 1
                local fs = pool(W.gcells, gi2, function() local x = T.Text(body, "", T.C.text); x:SetWordWrap(false); return x end)
                fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 190 + (ci2 - 1) * cw, y); fs:SetWidth(cw - 4)
                fs:SetText(cell and R.Label(cell.st) or "-"); T.SetColor(fs, cell and R.Color(cell.st) or T.C.muted)
            end
            y = y - 16
        end
        if #G.rows == 0 then y = y - 20 end
    end
    hideFrom(W.gcells, gi2)
    local hi, ri = 0, 0
    for _, grp in ipairs(V.grid and {} or D.rep) do
        hi = hi + 1
        local h = pool(W.rhead, hi, function()
            local b = _G.CreateFrame("Button", nil, body); b:SetHeight(18)
            b.t = T.Text(b, "", T.C.gold, true); b.t:SetPoint("LEFT", 2, 0)
            b:SetScript("OnClick", function(self) V.st.closed[self.head] = not V.st.closed[self.head] or nil; C.TabRefresh() end)
            return b
        end)
        h.head = grp.head
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", 0, y); h:SetWidth(w)
        h.t:SetText((grp.open and "- " or "+ ") .. grp.head .. T.Hex("muted", "  " .. #grp.rows))
        y = y - 20
        if grp.open then
            for _, f in ipairs(grp.rows) do
                ri = ri + 1
                local r = pool(W.rrows, ri, function()
                    local x = _G.CreateFrame("Frame", nil, body); x:SetHeight(18)
                    x.name = T.Text(x, "", T.C.text); x.name:SetPoint("LEFT", 14, 0); x.name:SetWidth(170); x.name:SetWordWrap(false)
                    x.track = T.Fill(x, T.C.panel2, "BACKGROUND"); x.track:SetPoint("LEFT", 190, 0); x.track:SetPoint("RIGHT", 0, 0); x.track:SetHeight(14)
                    x.fill = T.Fill(x, T.C.green, "BORDER"); x.fill:SetPoint("LEFT", x.track, "LEFT"); x.fill:SetHeight(14)
                    x.label = T.Text(x, "", T.C.white); x.label:SetPoint("CENTER", x.track, "CENTER")
                    return x
                end)
                r:ClearAllPoints(); r:SetPoint("TOPLEFT", 0, y); r:SetWidth(w)
                r.name:SetText(f.name)
                local c = R.Color(f.st)
                local frac = f.max > 0 and math.max(0, math.min(1, f.cur / f.max)) or 1
                r.fill:SetVertexColor(c[1], c[2], c[3], 0.85); r.fill:SetWidth(math.max(1, (w - 190) * frac))
                r.label:SetText(R.Label(f.st) .. (f.max > 0 and ("  " .. f.cur .. " / " .. f.max) or ""))
                y = y - 20
            end
        end
    end
    hideFrom(W.rhead, hi); hideFrom(W.rrows, ri)
    W.none2:SetShown(hi == 0 and not V.grid); W.none2:SetPoint("TOPLEFT", 0, y)
    if hi == 0 and not V.grid then y = y - 20 end
    -- bags and bank: icon grids with counts
    local gi = 0
    local function grid(list)
        local per = math.max(1, math.floor(w / 34))
        for i, it in ipairs(list) do
            gi = gi + 1
            local c = pool(W.cells, gi, function()
                local f = T.Icon(body, 30)
                f.n = f:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); f.n:SetPoint("BOTTOMRIGHT", -1, 1)
                if f.EnableMouse then f:EnableMouse(true) end
                f:SetScript("OnEnter", itemTip); f:SetScript("OnLeave", hideTip)
                return f
            end)
            local _, q, tex = itemInfo(it[1])
            c.id = it[1]; c:SetItem(tex, q); c.n:SetText((it[2] or 1) > 1 and tostring(it[2]) or "")
            c:ClearAllPoints(); c:SetPoint("TOPLEFT", ((i - 1) % per) * 34, y - math.floor((i - 1) / per) * 34)
        end
        y = y - math.ceil(#list / per) * 34 - 4
    end
    section(L["Bags"] .. (D.bags and T.Hex("muted", "  " .. string.format(L["%d kinds"], #D.bags)) or ""))
    W.none3:SetShown(not D.bags); W.none3:SetPoint("TOPLEFT", 0, y)
    if D.bags then grid(D.bags) else y = y - 20 end
    section(L["Bank"] .. (D.bankAt and T.Hex("muted", "  " .. string.format(L["as of the last visit, %s"], D.bankAt)) or ""))
    W.none4:SetShown(not D.bank); W.none4:SetPoint("TOPLEFT", 0, y)
    if D.bank then grid(D.bank) else y = y - 20 end
    for _, m in ipairs(D.more or {}) do -- F357: keyring, mailbox, auctions (only where seen)
        section(m.title .. T.Hex("muted", "  " .. string.format(L["seen %s"], m.at)))
        grid(m.items)
        if #m.items == 0 then y = y - 4 end
    end
    hideFrom(W.cells, gi)
    body:SetHeight(-y + PAD)
end

function C.TabRefresh()
    if not V.list then return end
    local m = C.Model(V.st)
    V.cards = m.cards
    if V.fSort then -- F356 filter row: the active list in gold, the sort button only on the inspected list
        local T = ns.Theme
        local n = #C.Inspected()
        V.fMine:SetText(m.inspected and L["My characters"] or T.Hex("gold", L["My characters"]))
        V.fInsp:SetText(string.format(L["Inspected (%.0f)"], n)); if m.inspected then V.fInsp:SetText(T.Hex("gold", V.fInsp:GetText())) end
        V.fSort:SetShown(m.inspected and true or false)
        V.fSort:SetText(L["Sort: "] .. L[({ recent = "last read", name = "name", level = "level" })[V.st.sort or "recent"]])
        V.list.sf:ClearAllPoints(); V.list.sf:SetPoint("TOPLEFT", 0, m.inspected and -46 or -26); V.list.sf:SetPoint("BOTTOMRIGHT", -22, 0)
    end
    V.list.update(#V.cards)
    V.empty:SetShown(not m.detail)
    V.scroll:SetShown(m.detail and true or false)
    V.detail, V.due, V.grid = m.detail, m.due, m.grid
    if V.foot then V.foot:SetText(m.footer or "") end
    if m.detail then drawDetail(m.detail) end
    -- F275: the alt task list as one line above the detail (the "do this now" row, then how many more); empty when off / in combat
    if V.tasks then
        local A, rows = ns.AltTasks, nil
        rows = A and A.Rows() or {}
        local txt = ""
        if rows[1] then
            txt = (rows[1].now and L["Do now: "] or L["Next: "]) .. A.Label(rows[1])
            if #rows > 1 then txt = txt .. string.format(L[" (+%d more)"], #rows - 1) end
        end
        V.tasks:SetText(txt)
    end
end

local function build(pane)
    local T, P = ns.Theme, ns.Panels
    local left = _G.CreateFrame("Frame", nil, pane)
    left:SetPoint("TOPLEFT", 0, 0); left:SetPoint("BOTTOMLEFT", 0, 0); left:SetWidth(266)
    -- F356 list filter: your characters or the inspected sheets saved here (sortable); the detail pane follows
    local function setList(which) V.st.list = which; C.TabRefresh() end
    V.fMine = T.Button(left, L["My characters"], 116, function() setList(nil) end, false, 20); V.fMine:SetPoint("TOPLEFT", 0, 0)
    V.fInsp = T.Button(left, L["Inspected"], 116, function() setList("inspected") end, false, 20); V.fInsp:SetPoint("LEFT", V.fMine, "RIGHT", 4, 0)
    V.fInsp.tip = L["Players whose statistics you read through Inspect: saved on this computer only"]
    local NEXT = { recent = "name", name = "level", level = "recent" }
    V.fSort = T.Button(left, "", 240, function() V.st.sort = NEXT[V.st.sort or "recent"]; C.TabRefresh() end, false, 18)
    V.fSort:SetPoint("TOPLEFT", 0, -24)
    V.list = P.NewList(left, "TorporSimCharCards", 8, CARD_H, function(parent) return makeCard(parent) end,
        function(c, i) bindCard(c, V.cards[i]) end, 0, -26, 240).fill(22, 34)
    -- F360: the account's gold under the cards, with the change over 7 days from the Ledger
    V.foot = T.Text(left, "", T.C.gold); V.foot:SetPoint("BOTTOMLEFT", 6, 6); V.foot:SetWidth(250); V.foot:SetJustifyH("LEFT")
    local ok, sf = pcall(_G.CreateFrame, "ScrollFrame", "TorporSimCharDetail", pane, "UIPanelScrollFrameTemplate")
    if not ok or not sf then sf = _G.CreateFrame("ScrollFrame", "TorporSimCharDetail", pane) end
    sf:SetPoint("TOPLEFT", 276, -20); sf:SetPoint("BOTTOMRIGHT", -24, 0)
    V.tasks = T.Text(pane, "", T.C.gold); V.tasks:SetPoint("TOPLEFT", 280, -2); V.tasks:SetPoint("RIGHT", pane, "RIGHT", -24, 0); V.tasks:SetWordWrap(false)
    local body = _G.CreateFrame("Frame", nil, sf); body:SetSize(500, 800); sf:SetScrollChild(body)
    V.scroll, V.body = sf, body
    V.empty = T.Text(pane, L["No characters yet: export one with /tsim and it shows up here."], T.C.muted, true); V.empty:SetPoint("TOPLEFT", 280, -8)
    local W = { secs = {}, profs = {}, rhead = {}, rrows = {}, cells = {}, locks = {}, coll = {}, shead = {}, srows = {}, due = {}, precs = {}, cdrows = {}, quests = {}, gcells = {} }
    V.W = W
    W.stEmpty = T.Text(body, "", T.C.muted); W.stEmpty:Hide()
    -- header card
    local hd = T.Panel(body, T.C.panel, T.C.border); hd:SetHeight(118)
    hd.port = hd:CreateTexture(nil, "ARTWORK"); hd.port:SetSize(52, 52); hd.port:SetPoint("TOPLEFT", 10, -10)
    hd.name = T.Heading(hd, "", 16); hd.name:SetPoint("TOPLEFT", 72, -10)
    hd.gold = T.Text(hd, "", T.C.gold, true); hd.gold:SetPoint("TOPRIGHT", -10, -12); hd.gold:SetJustifyH("RIGHT")
    -- level race class spec on its own line, inside the card at 840 px (it ran past it); the item level right on the where line
    hd.line = T.Text(hd, "", T.C.text); hd.line:SetPoint("TOPLEFT", 72, -32); hd.line:SetPoint("RIGHT", hd, "RIGHT", -10, 0); hd.line:SetWordWrap(false)
    hd.ilvl = T.Text(hd, "", T.C.gold); hd.ilvl:SetPoint("TOPRIGHT", -10, -50); hd.ilvl:SetJustifyH("RIGHT")
    -- one line, ends before the frame edge (owner 2026-12-11: "Online now · zone · 87% rested" wrapped onto the XP bar)
    hd.where = T.Text(hd, "", T.C.muted); hd.where:SetPoint("TOPLEFT", 72, -50); hd.where:SetPoint("RIGHT", hd.ilvl, "LEFT", -8, 0); hd.where:SetWordWrap(false); hd.where:SetJustifyH("LEFT")
    hd.xp = T.Bar(hd, 200, 12); hd.xp:SetPoint("TOPLEFT", 72, -70); hd.xp:SetPoint("RIGHT", hd, "RIGHT", -10, 0)
    hd.xpT = T.Text(hd.xp, "", T.C.white); hd.xpT:SetPoint("CENTER")
    hd.last = T.Text(hd, "", T.C.muted); hd.last:SetPoint("BOTTOMLEFT", 72, 10)
    hd.export = T.Button(hd, "", 84, function()
        local D = V.detail
        if not D then return end
        if D.inspected then local S = ns.Stats; S.SetCompare(not S.CompareOn()); return C.TabRefresh() end
        if D.mine then
            local U = ns.UI
            if U and U.Show and U.ExportString then U.Show(U.ExportString(), L["Export to wowsim.torpor.dk"]) end
        else
            C.Forget(V.st.sel); V.st.sel = nil
            if ns.UI and ns.UI.updateCounts then ns.UI.updateCounts() end
            C.TabRefresh()
        end
    end, false, 18)
    hd.export:SetPoint("BOTTOMRIGHT", -10, 8)
    -- F387: crafting alt toggle (its gear is never judged, nobody is offered gear for it; owner-only record field)
    hd.skip = T.Button(hd, "", 120, function()
        local k = V.st.sel or key()
        C.SetSkip(k, not C.IsSkip(db()[k]))
        C.TabRefresh()
    end, false, 18)
    hd.skip:SetPoint("RIGHT", hd.export, "LEFT", -4, 0)
    hd.last:SetPoint("RIGHT", hd.skip, "LEFT", -6, 0); hd.last:SetWordWrap(false); hd.last:SetJustifyH("LEFT") -- the 700 px character-sheet host: ends before the buttons
    hd.skip.tip = L["Crafting alt: its own gear is never judged and no other character is offered gear for it. Gear it carries unbound still helps the others."]
    hd.export.tip = L["Export this character and copy the string to wowsim.torpor.dk (or forget an alt)"]
    W.head = hd
    W.gridBtn = T.Button(body, L["All characters"], 110, function() C.SetGrid(not gridOn) end, false, 18)
    W.gridBtn.tip = L["Switch the reputation list between this character and a grid of every character"]
    -- gear doll
    -- gear doll: slot columns left and right, your 3D model between them (drag turns it, the wheel zooms), weapons centred below;
    -- an alt gets its class portrait there
    local S, STEP, DW = C.DOLL_SLOT, C.DOLL_SLOT + 4, C.DOLL_W
    local g = _G.CreateFrame("Frame", nil, body); g:SetSize(DW, C.DOLL_H)
    g.slots = {}
    local function slot(inv, x, yy)
        local b = T.Icon(g, S); b:SetPoint("TOPLEFT", x, yy)
        b.il = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall"); b.il:SetPoint("BOTTOMRIGHT", -1, 1)
        if b.EnableMouse then b:EnableMouse(true) end
        b.inv = inv
        b:SetScript("OnEnter", function(self)
            if self.id then return itemTip(self) end
            local G = _G.GameTooltip
            if G then G:SetOwner(self, "ANCHOR_RIGHT"); G:AddLine(L[C.EMPTY_SLOT[self.inv] or ""] .. " " .. L["(empty)"], 1, 1, 1); G:Show() end
        end)
        b:SetScript("OnLeave", hideTip)
        g.slots[inv] = b
    end
    for i, inv in ipairs(C.DOLL_L) do slot(inv, 0, -(i - 1) * STEP) end
    for i, inv in ipairs(C.DOLL_R) do slot(inv, DW - S, -(i - 1) * STEP) end
    local bw = #C.DOLL_B * STEP - 4
    for i, inv in ipairs(C.DOLL_B) do slot(inv, math.floor((DW - bw) / 2) + (i - 1) * STEP, -8 * STEP) end
    local gapW, gapH = DW - 2 * (S + 6), 8 * STEP - 4
    V.model = ns.ArmoryView.Model(g, gapW, gapH)
    if V.model then V.model:SetPoint("TOPLEFT", S + 6, 0); ns.ArmoryView.ModelControls(V.model) end
    g.port = g:CreateTexture(nil, "ARTWORK"); g.port:SetSize(math.min(gapW, 150), math.min(gapW, 150)); g.port:SetPoint("TOP", 0, -math.floor((gapH - math.min(gapW, 150)) / 2))
    W.doll = g
    local function none(t) local f = T.Text(body, t, T.C.muted); f:Hide(); return f end
    W.none1, W.none2 = none(L["Not seen yet: log in on this character once"]), none(L["Not seen yet: log in on this character once"])
    W.none5 = none(L["Not seen yet: log in on this character once"])
    W.none3, W.none4 = none(L["Not seen yet: log in on this character once"]), none(L["Open the bank once on this character"])
    C.TabRefresh()
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f, due, bank = _G.CreateFrame("Frame"), false, false
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_LEVEL_UP", "PLAYER_EQUIPMENT_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_LOGOUT",
        "PLAYER_REGEN_ENABLED", "PLAYER_MONEY", "BAG_UPDATE_DELAYED", "ZONE_CHANGED_NEW_AREA", "UPDATE_FACTION", "BANKFRAME_OPENED",
        "BANKFRAME_CLOSED", "PLAYER_UPDATE_RESTING", "ADDON_LOADED", "GUILD_ROSTER_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Chars.OnEvent", function(_, e, a1)
        if e == "ADDON_LOADED" then if NS(a1) == "TorporSim" then svReady = true; C.MigrateOnce(key()) end; return end
        if e == "PLAYER_LOGOUT" then return C.Cache() end
        if e == "GUILD_ROSTER_UPDATE" then return pcall(C.UpdateSources) end
        if e == "PLAYER_LOGIN" then
            C.RegisterTools(); C.RequestRoster()
            local T2 = _G.C_Timer
            if T2 and T2.NewTicker and ldb() then pcall(T2.NewTicker, 60, Guard("Chars.Roster", function() C.RequestRoster() end)) end -- keeps the broker count fresh
        end
        if e == "PLAYER_LOGIN" or e == "PLAYER_MONEY" then pcall(C.UpdateSources) end
        if e == "PLAYER_LOGIN" and _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(8, Guard("Chars.MailNudge", C.MailNudge)) end
        if e == "BANKFRAME_OPENED" then bank = true; C.SnapBank(); return end
        if e == "BANKFRAME_CLOSED" then bank = false; return end
        if e == "BAG_UPDATE_DELAYED" and bank then C.SnapBank() end -- items moved in or out of the bank
        if e == "PLAYER_REGEN_ENABLED" then if nudgeDue then C.Nudge() end; if mailDue then C.MailNudge() end; return end
        local T2 = _G.C_Timer
        if not (T2 and T2.After) then C.Save(); return C.Nudge() end
        if due then return end
        due = true
        T2.After(3, Guard("Chars.Save", function() due = false; local G = ns.Governor; if G and G.Scan then G.Scan("chars", function() C.Save(); C.Nudge() end) else C.Save(); C.Nudge() end end)) -- Governor: waits out a fight
    end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then
    U.AddTab("chars", L["Characters"], build, C.TabRefresh, function() return #C.Rows() end)
end
