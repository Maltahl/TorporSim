-- TorporSim: rare spawn + mount / Library Book attempt tracker (4.20, F078; spec naowh-rare-hunter.md, clean room). Three things:
--  1. Attempts: how many tries per rare (its counted kills, Rares.lua), per tracked mount (kills of the rares that can drop it, once per
--     corpse, until you have it) and per Library Book (by hand: ctrl-click a row in Levelling > Library Books). Personal data: it lives in
--     TorporSimCharDB (this character) and never leaves the computer.
--  2. A rare scan: a minimap vignette (C_VignetteInfo, only if the client has it) or a nameplate / target / mouseover that is a known
--     rare marks it "seen alive" for the session. Every value is checked with issecretvalue; every client call is guarded.
--  3. Shared rare timers, strictly opt-in: only when BOTH the setting "rareTimers" and the consent "raretimers" are on (both off by default)
--     does a sighting or a kill go to guildmates (comm kind "R") and your party or raid (kind "N"); their sightings come back the same way.
--     A sender who is not in your guild shows only as "Non-guild <Class>". Nothing is sent in combat or under a chat lockdown.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local A = {}
ns.Attempts = A

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function rares() return ns.Rares end

A.KINDS = { "rare", "mount", "book" }
A.KIND_GUILD, A.KIND_GROUP = "R", "N" -- Comm kinds: one letter, one handler (Ships S/Z, QuestPins Q, PartyQuests Y, GuildPrices M, Raid group XP X ...)
A.KEEP = 3600 -- seconds a timer (own or shared) stays listed
A.SEND_EVERY = 60 -- seconds between two sends about the same rare
A.MAX_TIMERS = 200
A.MAX_ENTRIES = 500 -- tracked mounts and books per character

---------------------------------------------------------------- attempts (this character only)
local function store()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.attempts) ~= "table" then c.attempts = {} end
    return c.attempts
end
local function key(kind, id) return tostring(kind) .. ":" .. tostring(tonumber(id) or id) end
local function valid(kind) for _, k in ipairs(A.KINDS) do if k == kind then return true end end return false end

-- a mount or other drop to count tries for: npcs = the rare or boss NPC ids that can drop it
function A.Track(kind, id, name, npcs)
    id = tonumber(id)
    if not valid(kind) or not id then return nil end
    local s = store()
    local e = s[key(kind, id)]
    if not e then
        local n = 0
        for _ in pairs(s) do n = n + 1 end
        if n >= A.MAX_ENTRIES then return nil end
        e = { n = 0 }; s[key(kind, id)] = e
    end
    e.kind, e.id = kind, id
    if type(name) == "string" then e.name = name:sub(1, 60) end
    if type(npcs) == "table" then
        e.npcs = {}
        for _, v in ipairs(npcs) do if tonumber(v) and #e.npcs < 20 then e.npcs[#e.npcs + 1] = tonumber(v) end end
    end
    if kind == "mount" and not e.got then A.Refresh() end
    return e
end
function A.Add(kind, id, by)
    id = tonumber(id)
    if not valid(kind) or not id then return nil end
    if kind == "rare" then return nil end -- a rare's tries are its kills
    local e = A.Track(kind, id)
    if not e then return nil end
    e.n = (tonumber(e.n) or 0) + (tonumber(by) or 1)
    e.at = pc(_G.time)
    return e.n
end
-- -> tries, got (the item dropped or was collected)
function A.Get(kind, id)
    id = tonumber(id)
    if kind == "rare" then
        local R = rares()
        local n = R and R.Killed and R.Killed(id)
        return tonumber(n) or 0, nil
    end
    local e = store()[key(kind, id)]
    if not e then return 0, nil end
    return tonumber(e.n) or 0, e.got and true or nil
end
function A.Got(kind, id, on)
    local e = valid(kind) and kind ~= "rare" and A.Track(kind, id)
    if not e then return false end
    e.got = on and true or nil
    e.gotAt = on and pc(_G.time) or nil
    return true
end
function A.Reset(kind, id)
    if not valid(kind) or kind == "rare" then return false end
    local s = store()
    local had = s[key(kind, id)] ~= nil
    s[key(kind, id)] = nil
    return had
end
-- every tracked entry with tries: { {kind, id, name, n, got} } (rares: those with at least one kill), newest first
function A.List()
    local out = {}
    for _, e in pairs(store()) do
        if type(e) == "table" and e.kind and e.id then out[#out + 1] = { kind = e.kind, id = e.id, name = e.name, n = tonumber(e.n) or 0, got = e.got and true or nil, at = tonumber(e.at) or 0 } end
    end
    local R = rares()
    for _, z in ipairs(R and R.Zones and R.Zones() or {}) do
        for _, x in ipairs(R.Zone(z)) do
            local n = R.Killed(x.id)
            if n and n > 0 then out[#out + 1] = { kind = "rare", id = x.id, name = x.n, n = n, at = 0 } end
        end
    end
    table.sort(out, function(a, b) if a.at ~= b.at then return a.at > b.at end if a.kind ~= b.kind then return a.kind < b.kind end return a.id < b.id end)
    return out
end
-- a counted rare kill (Rares.CountKill): every tracked drop that this rare can give gets one more try, once per corpse
function A.OnKill(id, guid)
    id = tonumber(id)
    if not id then return end
    A.Seen(id, "k")
    for _, e in pairs(store()) do
        if type(e) == "table" and not e.got and type(e.npcs) == "table" then
            for _, v in ipairs(e.npcs) do
                if v == id and not (guid and e.lastGuid == guid) then
                    e.n = (tonumber(e.n) or 0) + 1; e.at = pc(_G.time); e.lastGuid = guid
                    break
                end
            end
        end
    end
end
-- mounts you now own are marked got (C_MountJournal, guarded); -> number newly marked
function A.Refresh()
    local J, n = _G.C_MountJournal, 0
    if not (J and J.GetMountFromSpell and J.GetMountInfoByID) then return 0 end
    for _, e in pairs(store()) do
        if type(e) == "table" and e.kind == "mount" and not e.got then
            local mid = pc(J.GetMountFromSpell, e.id)
            if mid and not secret(mid) then
                local _, _, _, _, _, _, _, _, _, _, have = pc(J.GetMountInfoByID, mid)
                if have == true then e.got = true; e.gotAt = pc(_G.time); n = n + 1 end
            end
        end
    end
    return n
end

---------------------------------------------------------------- the scan: seen alive, kill timers
local timers = {}
A.timers = timers
local lastSent = {}
local function shareOn()
    local S, C = ns.Settings, ns.Consent
    return S and S.Get and S.Get("rareTimers") == true and C and C.Get and C.Get("raretimers") == true or false
end
A.ShareOn = shareOn
local function locked()
    if inCombat() then return true end
    local C = ns.Comm
    return C and C.Lockdown and pc(C.Lockdown) and true or false
end
local function trim()
    local n, oldest, ok = 0, nil, nil
    for id, t in pairs(timers) do n = n + 1; if not oldest or t.at < oldest then oldest, ok = t.at, id end end
    if n > A.MAX_TIMERS and ok then timers[ok] = nil end
end
local pending = {}
-- one line to the guild and the group lane, only with the opt-in; in combat or lockdown it waits for A.Flush (PLAYER_REGEN_ENABLED)
function A.Send(id, state)
    if not shareOn() then return false end
    if locked() then pending[id] = state; return false end
    local t = clock()
    if lastSent[id] and t - lastSent[id].at < A.SEND_EVERY and lastSent[id].state == state then return false end
    lastSent[id] = { at = t, state = state }
    local body = "1;" .. string.format("%.0f", id) .. ";" .. state
    local C = ns.Comm
    if C then
        if C.Send then pc(C.Send, A.KIND_GUILD, body, { prio = "NORMAL" }) end
        if C.SendGroup then pc(C.SendGroup, A.KIND_GROUP, body) end
    end
    return true
end
function A.Flush()
    local p = pending
    pending = {}
    for id, state in pairs(p) do A.Send(id, state) end
end
-- the rare npc `id` was seen alive ("s") or killed ("k") by you: kept for the session, shared only with the opt-in. -> true
function A.Seen(id, state)
    id = tonumber(id)
    local R = rares()
    if not id or not (R and R.ByNpc and R.ByNpc(id)) then return false end
    state = state == "k" and "k" or "s"
    local t = clock()
    timers[id] = { at = t, state = state, who = "you" }
    trim()
    A.Send(id, state)
    return true
end
-- a minimap vignette: only a known rare's creature guid counts. -> true when it was one
function A.OnVignette(vguid)
    local C = _G.C_VignetteInfo
    if not (C and C.GetVignetteInfo) or secret(vguid) or vguid == nil then return false end
    local info = pc(C.GetVignetteInfo, vguid)
    if secret(info) or type(info) ~= "table" then return false end
    local g = info.objectGUID
    if secret(g) or info.isDead == true then return false end
    local R = rares()
    local id = R and R.NpcOf and R.NpcOf(g)
    if not id or not R.ByNpc(id) then return false end
    return A.Seen(id, "s")
end
-- a nameplate / target / mouseover: classification first (every nameplate passes through), then a live known rare. -> true when seen
function A.OnUnit(unit)
    local c = pc(_G.UnitClassification, unit)
    if secret(c) or (c ~= "rare" and c ~= "rareelite") then return false end
    local g, dead = pc(_G.UnitGUID, unit), pc(_G.UnitIsDead, unit)
    if secret(g) or secret(dead) or dead then return false end
    local R = rares()
    local id = R and R.NpcOf and R.NpcOf(g)
    if not id or not R.ByNpc(id) then return false end
    return A.Seen(id, "s")
end

---------------------------------------------------------------- shared timers (receive)
local function who(sender)
    local C = ns.Comm
    if C and C.InGuild and pc(C.InGuild, sender) then return tostring(sender):sub(1, 40) end
    local _, token = pc(_G.UnitClass, sender)
    token = (type(token) == "string" and not secret(token) and token ~= "") and token:lower():gsub("^%l", string.upper) or "?"
    return "Non-guild " .. token
end
-- one shared line "1;<npc>;<s|k>" from a guildmate or a group member; ignored unless sharing is on here too. -> true when stored
function A.OnShared(sender, payload)
    if not shareOn() or secret(payload) or secret(sender) or type(payload) ~= "string" or type(sender) ~= "string" or #payload > 40 then return false end
    local v, id, state = payload:match("^(%d+);(%d+);(%a)$")
    id = tonumber(id)
    local R = rares()
    if v ~= "1" or (state ~= "s" and state ~= "k") or not id or not (R and R.ByNpc and R.ByNpc(id)) then return false end
    local mine = timers[id]
    if mine and mine.who == "you" and mine.at > clock() - 5 then return false end -- our own fresh sighting stands
    timers[id] = { at = clock(), state = state, who = who(sender) }
    trim()
    return true
end
-- -> { {id, n, state, at, age, who} } newest first; old ones drop
function A.Timers()
    local t, out, R = clock(), {}, rares()
    for id, x in pairs(timers) do
        if t - x.at > A.KEEP then timers[id] = nil
        else
            local r = R and R.ByNpc and R.ByNpc(id)
            out[#out + 1] = { id = id, n = r and r.n or ("NPC " .. id), state = x.state, at = x.at, age = t - x.at, who = x.who }
        end
    end
    table.sort(out, function(a, b) return a.at > b.at end)
    return out
end
-- map pins (Way.Set) on the spawn spots of the rares currently seen alive -> number pinned
function A.Pins()
    local W, R, n = ns.Way, rares(), 0
    if not (W and W.Set and R and R.Pins) then return 0 end
    for _, x in ipairs(A.Timers()) do
        if x.state == "s" then local r, z = R.ByNpc(x.id); if r then n = n + (R.Pins(r, z) or 0) end end
    end
    return n
end

---------------------------------------------------------------- wiring
if ns.Comm and ns.Comm.Register then
    ns.Comm.Register(A.KIND_GUILD, function(sender, payload) return A.OnShared(sender, payload) end, "raretimers")
    ns.Comm.Register(A.KIND_GROUP, function(sender, payload) return A.OnShared(sender, payload) end, "raretimers", nil, { group = true })
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS[A.KIND_GUILD] = 1; ns.Codec.MAX_CHUNKS[A.KIND_GROUP] = 1 end
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "VIGNETTE_MINIMAP_UPDATED", "NEW_MOUNT_ADDED", "PLAYER_REGEN_ENABLED", "PLAYER_LOGIN" }) do pcall(fr.RegisterEvent, fr, e) end
    local G = ns.Guard or function(_, fn) return fn end
    fr:SetScript("OnEvent", G("Attempts.OnEvent", function(_, e, a)
        if e == "VIGNETTE_MINIMAP_UPDATED" then A.OnVignette(a) elseif e == "PLAYER_REGEN_ENABLED" then A.Flush() else A.Refresh() end
    end))
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    local KIND = { type = "enum", values = A.KINDS, req = true }
    -- John's results go to the server: counts only, never this character's names or ids
    Tools.Register("attempts.list", { kind = "read", desc = "How many mounts, books and rares this character has tried for: entries, total tries, how many obtained (counts only)",
        returns = "{ entries, tries, got }",
        run = function()
            local out = { entries = 0, tries = 0, got = 0 }
            for _, x in ipairs(A.List()) do out.entries = out.entries + 1; out.tries = out.tries + x.n; if x.got then out.got = out.got + 1 end end
            return out
        end })
    local function known(kind, id)
        if kind == "mount" then return store()[key("mount", id)] ~= nil end
        if kind == "book" then
            local B = ns.Books
            for _, b in ipairs(B and B.Data and B.Data() or {}) do if b.id == id then return true end end
        end
        return false
    end
    Tools.Register("attempts.add", { kind = "action", desc = "Log one more attempt for a tracked mount or a Library Book in the book list", args = { kind = { type = "enum", values = { "mount", "book" }, req = true }, id = { type = "id", req = true } },
        run = function(a) return known(a.kind, a.id) and A.Add(a.kind, a.id) ~= nil or false end })
    Tools.Register("attempts.got", { kind = "action", desc = "Mark a tracked mount or Library Book as obtained (or not)", args = { kind = { type = "enum", values = { "mount", "book" }, req = true }, id = { type = "id", req = true }, got = { type = "boolean", req = true } },
        run = function(a) return known(a.kind, a.id) and A.Got(a.kind, a.id, a.got) or false end })
    Tools.Register("attempts.reset", { kind = "action", desc = "Forget the attempt count of a tracked mount or Library Book", args = { kind = { type = "enum", values = { "mount", "book" }, req = true }, id = { type = "id", req = true } },
        run = function(a) return A.Reset(a.kind, a.id) end })
    -- only with sharing on, and never who: rare name, seen or killed, minutes ago
    Tools.Register("rares.timers", { kind = "read", desc = "Rares seen alive or killed lately (only while rare timer sharing is on): name, state, minutes ago",
        returns = "{ items = { {name, state, minutes} x10 } } | false",
        run = function()
            if not shareOn() then return false end
            local out = {}
            for i, x in ipairs(A.Timers()) do if i > 10 then break end out[i] = { name = x.n, state = x.state == "k" and "killed" or "seen", minutes = math.floor(x.age / 60) } end
            return { items = out }
        end })
end

return A
