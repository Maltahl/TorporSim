-- TorporSim: world buff drop warnings + the personal world-buff clock (F050). Clean-room build from
-- wow-forever-cleanroom/specs/world-buff-layer-timers.md (§3-§7, drop warnings and buff clock; the layer hint is F051).
-- No respawn timers: Forever has none. A warning comes from (1) a listed NPC's yell in a listed capital, (2) a tracked buff landing
-- on me at full duration, or (3) a guildmate's Comm kind "W" frame (consent "net", guild only). It shows in the Calls banner for 60 s;
-- one warning per buff type per 15 min whatever the path. I relay only what I heard yelled, never in chat lockdown.
--   W frame: "1;<type key>;<drop-at server s>;<map id>;<layer key when fresh (F051), else empty>;<realm key>"
-- Types are data, never code: a signed site update of kind "wbuff" (d.types, filled from client data) or TorporSimDB.wbuff.types.
-- No types = idle. Buff clock: TorporSimDB.chars[key].wbuffs[spellId] = { type, expiresAt, seenAt }, written out of combat only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local W = ns.WorldBuffs or {}
ns.WorldBuffs = W

W.SPAM, W.LEEWAY, W.GRACE, W.AHEAD, W.QUEUE_AGE, W.SHOW, W.LOG_MAX, W.LOG_DAYS = 900, 5, 20, 60, 30, 60, 50, 30
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.W = 1 end

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3] end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function now() return tonumber((pc(_G.GetServerTime))) or (_G.time or os.time)() end
-- the call banner (Calls.lua) runs on the PC clock (time()); W frames and the log run on server time. skew() converts at the banner.
local function skew() return (_G.time or os.time)() - now() end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function short(n) return (tostring(n or ""):lower():gsub("%-.*$", "")) end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.wbuff) ~= "table" then d.wbuff = {} end
    local w = d.wbuff
    if type(w.drops) ~= "table" then w.drops = {} end
    if type(w.log) ~= "table" then w.log = {} end
    return w
end
W.loginAt = clock()

---------------------------------------------------------------- types (data)
-- one validated list + lookups, rebuilt when the source table changes
local idx = { src = false, list = {}, byKey = {}, bySpell = {}, byNpc = {} }
local function list(v) return type(v) == "table" and v or {} end
function W.SetTypes(t) db().types = t; idx.src = false end -- dev / tests; the live source is the signed site update
local function source()
    local U = ns.Updates
    local u = U and U.Get and U.Get("wbuff")
    if type(u) == "table" and type(u.d) == "table" and type(u.d.types) == "table" then return u.d.types end
    return db().types
end
function W.Types()
    local src = source()
    if idx.src == src then return idx end
    idx = { src = src, list = {}, byKey = {}, bySpell = {}, byNpc = {} }
    for _, t in ipairs(list(src)) do
        local key, max, lead = type(t) == "table" and t.key, type(t) == "table" and tonumber(t.max), type(t) == "table" and tonumber(t.lead) or 0
        if type(key) == "string" and key:find("^[%w_]+$") and #key <= 24 and max and max > 0 and lead >= 0 and lead <= W.AHEAD then
            local e = { key = key, label = type(t.label) == "string" and t.label:sub(1, 40) or key, max = max, lead = lead, maps = {}, t = t }
            for _, m in ipairs(list(t.maps)) do if tonumber(m) then e.maps[tonumber(m)] = true end end
            idx.list[#idx.list + 1] = e; idx.byKey[key] = e
            for _, s in ipairs(list(t.spells)) do if tonumber(s) then idx.bySpell[tonumber(s)] = e end end
            for _, n in ipairs(list(t.npcs)) do
                if type(n) == "string" then local k = n:lower(); idx.byNpc[k] = idx.byNpc[k] or {}; table.insert(idx.byNpc[k], e) end
            end
        end
    end
    return idx
end
function W.RealmKey() return ns.RealmName and ns.RealmName() or "?" end
local function playerMap() local M = _G.C_Map; return M and tonumber((pc(M.GetBestMapForUnit, "player"))) or nil end
local function zoneName(map)
    local M = _G.C_Map
    local i = map and M and pc(M.GetMapInfo, map)
    return type(i) == "table" and type(i.name) == "string" and i.name or nil
end

---------------------------------------------------------------- one warning per type per window
local function log(e, dropAt, who, map)
    local l = db().log
    table.insert(l, 1, { key = e.key, label = e.label, at = dropAt, who = who, map = map })
    local cut = now() - W.LOG_DAYS * 86400
    for i = #l, 1, -1 do if i > W.LOG_MAX or (tonumber(l[i].at) or 0) < cut then table.remove(l, i) end end
end
local function liveOf(key)
    local C = ns.Calls
    for _, c in ipairs(C and C.live or {}) do if c.wb == key then return c end end
end
-- -> true when this is a new warning (shown + logged); a repeat inside the window only refines a live banner's time
function W.Seen(e, dropAt, who, map)
    local d = db()
    local last = tonumber(d.drops[e.key])
    if last and math.abs(dropAt - last) < W.SPAM + W.LEEWAY then
        local c = liveOf(e.key)
        local lt = dropAt + skew()
        if c and who == "me" and lt < c.dropAt then c.dropAt = lt; c.untilTs = lt + W.SHOW; if ns.Calls then pcall(ns.Calls.Evaluate) end end
        return false
    end
    d.drops[e.key] = dropAt
    log(e, dropAt, who, map)
    local S = ns.Settings
    if S and S.Get and S.Get("wbuffAlerts") == false then return true end
    local C = ns.Calls
    if C and C.Push then
        C.Push({ id = "wb" .. e.key .. string.format("%.0f", dropAt), wb = e.key, title = e.label, ts = now() + skew(), dropAt = dropAt + skew(),
            untilTs = dropAt + skew() + W.SHOW, who = who, zone = zoneName(map) or "" })
    end
    return true
end

---------------------------------------------------------------- relay
local function restricted()
    local C = _G.C_ChatInfo
    if not C then return false end
    if pc(C.InChatMessagingLockdown) then return true end
    local f = C.AreOutgoingAddonChatMessagesRestricted
    if type(f) ~= "function" then return false end
    local ok, r = pcall(f)
    return not ok or secret(r) or r == true
end
function W.Encode(key, dropAt, map)
    local layer = ns.Layer and ns.Layer.Fresh() or "" -- F051: rides along when fresh
    return string.format("1;%s;%.0f;%s;%s;%s", key, dropAt, map and string.format("%.0f", map) or "", layer, W.RealmKey())
end
local function relay(e, dropAt, map)
    if restricted() or not ns.Comm then return end -- stale by the time a lock lifts: not queued
    pcall(ns.Comm.Send, "W", W.Encode(e.key, dropAt, map), { prio = "NORMAL", maxAge = W.QUEUE_AGE })
end

-- Comm handler for kind "W" -> true | false, reason
function W.OnMessage(sender, body)
    if type(body) ~= "string" or #body > 120 then return false, "format" end
    local v, key, at, map, _, realm = body:match("^(%d+);([%w_]+);([^;]*);(%d*);([%w]*);(.*)$")
    if v ~= "1" then return false, "format" end
    local e = W.Types().byKey[key]
    if not e then return false, "type" end
    at = tonumber(at)
    local t = now()
    if not at or at < t or at > t + W.AHEAD then return false, "time" end -- already past, or more than 60 s ahead (covers far-future)
    if realm ~= W.RealmKey() then return false, "realm" end
    if not W.Seen(e, at, short(sender), tonumber(map)) then return false, "seen" end
    return true
end

---------------------------------------------------------------- yell path
function W.OnYell(text, speaker)
    if secret(speaker) or secret(text) or type(speaker) ~= "string" or type(text) ~= "string" then return end
    local cands = W.Types().byNpc[speaker:lower()] -- one lookup before any string work
    if not cands then return end
    local map = playerMap()
    local loc = tostring(pc(_G.GetLocale) or "enUS")
    local low = text:lower()
    for _, e in ipairs(cands) do
        if map and e.maps[map] then
            local ph, hit = e.t["p_" .. loc], type(e.t["p_" .. loc]) ~= "table" -- no phrases for this locale: any yell counts
            for _, p in ipairs(list(ph)) do if type(p) == "string" and low:find(p:lower(), 1, true) then hit = true; break end end
            if hit then
                local c, t = liveOf(e.key), now()
                local dropAt = (c and t + skew() < c.dropAt + W.LEEWAY) and t or t + e.lead -- a second yell while the banner counts: it drops now
                if W.Seen(e, dropAt, "me", map) then relay(e, dropAt, map) end
                return
            end
        end
    end
end

---------------------------------------------------------------- aura path + buff clock
function W.Key() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. W.RealmKey()) end
local function charEntry()
    db()
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = W.Key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local e = d.chars[k]
    if type(e.wbuffs) ~= "table" then e.wbuffs = {} end
    return e.wbuffs
end
local function readable(a) return type(a) == "table" and not secret(a) and not secret(a.spellId) and not secret(a.expirationTime) and not secret(a.duration) end
local function remember(a, e)
    if inCombat() then return end
    local left = (tonumber(a.expirationTime) or 0) - clock()
    if left <= 0 then return end
    charEntry()[a.spellId] = { type = e.key, expiresAt = math.floor(now() + left + 0.5), seenAt = now() }
end
function W.OnAura(unit, info)
    if unit ~= "player" or type(info) ~= "table" or secret(info) then return end
    local I = W.Types()
    if #I.list == 0 then return end
    local auras = {}
    for _, a in ipairs(list(info.addedAuras)) do auras[#auras + 1] = a end
    local U = _G.C_UnitAuras
    for _, id in ipairs(list(info.updatedAuraInstanceIDs)) do auras[#auras + 1] = U and pc(U.GetAuraDataByAuraInstanceID, "player", id) end
    for _, a in pairs(auras) do
        local e = readable(a) and I.bySpell[tonumber(a.spellId) or 0]
        if e then
            remember(a, e)
            local dur = tonumber(a.duration) or 0
            -- a fresh drop: full duration (a login re-apply comes a hair over the max; a stored-buff restore is below it)
            if clock() - W.loginAt >= W.GRACE and dur >= e.max - 0.5 and dur <= e.max then W.Seen(e, now(), "me", playerMap()) end
        end
    end
end
-- full read of my buffs (login + 5 s, logout): the tracked ones replace the stored list
function W.ScanClock()
    local I, U = W.Types(), _G.C_UnitAuras
    if #I.list == 0 or inCombat() or not (U and U.GetBuffDataByIndex) then return end
    local w = charEntry()
    for k in pairs(w) do w[k] = nil end
    for i = 1, 32 do
        local a = pc(U.GetBuffDataByIndex, "player", i)
        if a == nil then break end
        local e = readable(a) and I.bySpell[tonumber(a.spellId) or 0]
        if e then remember(a, e) end
    end
end
-- the Characters chip: the longest world buff left, "expired" once all ran out; nil without any
function W.Chip(e, t)
    local best
    for _, b in pairs(type(e) == "table" and type(e.wbuffs) == "table" and e.wbuffs or {}) do
        local x = type(b) == "table" and tonumber(b.expiresAt)
        if x and (not best or x > best) then best = x end
    end
    if not best then return nil end
    t = tonumber(t) or now()
    if best <= t then return "World buffs expired" end
    local C = ns.Chars
    return "World buffs " .. (C and C.Left and C.Left(best - t) or string.format("%.0f min", math.floor((best - t) / 60)))
end

---------------------------------------------------------------- calendar log + John
-- the received and seen warnings as calendar events (GuildData merges them into the day list)
function W.Log() return db().log end
function W.CalEvents()
    local out = {}
    for _, l in ipairs(db().log) do
        if tonumber(l.at) then
            local z = zoneName(tonumber(l.map))
            out[#out + 1] = { title = tostring(l.label) .. " dropped" .. (z and (" in " .. z) or ""), kind = "other", start = tonumber(l.at),
                desc = "seen by " .. (l.who == "me" and "you" or tostring(l.who)) }
        end
    end
    return out
end

local TL = ns.Tools
if TL and TL.Register and not TL.reg["wbuff.status"] then
    TL.Register("wbuff.status", { kind = "read", desc = "World buffs: how many buff types are known, the warning on screen now and my world buffs left",
        returns = "{ types, live = { label, dropAt }, mine = { { type, left } } }", run = function()
            local t, mine, live = now(), {}, nil
            for _, b in pairs(charEntry()) do mine[#mine + 1] = { type = b.type, left = math.max(0, (tonumber(b.expiresAt) or 0) - t) } end
            for _, c in ipairs(ns.Calls and ns.Calls.Active() or {}) do if c.wb then live = { label = c.title, dropAt = c.dropAt - skew() }; break end end
            return { types = #W.Types().list, live = live, mine = mine }
        end })
    TL.Register("wbuff.log", { kind = "read", desc = "Recent world buff drop warnings (seen by me or relayed by guildmates), newest first",
        returns = "{ { label, at, who } }", run = function()
            local out = {}
            for i, l in ipairs(db().log) do if i > 10 then break end; out[#out + 1] = { label = l.label, at = l.at, who = l.who } end
            return out
        end })
    TL.Register("wbuff.rescan", { kind = "action", desc = "Re-read my world buffs for the Characters page (out of combat)",
        run = function() W.ScanClock(); return true end })
end

---------------------------------------------------------------- wiring
if ns.Comm and ns.Comm.Register then ns.Comm.Register("W", W.OnMessage, "net") end
if _G.CreateFrame and not W.frame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "CHAT_MSG_MONSTER_YELL", "CHAT_MSG_MONSTER_SAY", "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT" }) do pcall(f.RegisterEvent, f, e) end
        if not pcall(f.RegisterUnitEvent, f, "UNIT_AURA", "player") then pcall(f.RegisterEvent, f, "UNIT_AURA") end -- not every raid member's auras
        f:SetScript("OnEvent", function(_, ev, a1, a2, a3)
            if ev == "UNIT_AURA" then pcall(W.OnAura, a1, a2)
            elseif ev == "PLAYER_ENTERING_WORLD" then
                if a1 or a2 then W.loginAt = clock() end -- login / reload: the client re-applies buffs with odd durations
                if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(5, function() pcall(W.ScanClock) end) end
            elseif ev == "PLAYER_LOGOUT" then pcall(W.ScanClock)
            else pcall(W.OnYell, a1, a2) end
        end)
        W.frame = f
    end)
end
return W
