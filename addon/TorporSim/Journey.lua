-- TorporSim: the character's journey (zones, levels, deaths, boss kills, dungeons, reputation, professions, mounts) for the guild site.
-- TorporSimDB.chars["Name-Realm"].journey = { v = 1, events = { { k = kind, t = unix, lv = level, z = zone, sz = subzone?, tx = text (<= 120)?,
-- i = instance?, b = boss?, f = 1 first kill?, kl = killer?, fa = faction?, st = standing?, src = "fj" | "ts" } } }.
-- src "fj": copied (read-only) from ForeverJournal's FJ_Char.events, MIT, author Ugge Zen: data only, no code (see NOTICE). src "ts": our own
-- recording, so the journey goes on without ForeverJournal; an own event is skipped when an fj one of the same kind is within 10 s.
-- Quest history (F236): journey.qlog = { { k = accept|turnin|abandon|level, t, q = questID?, tx = title (<= 80)?, lv, xp?, g = copper? } }, newest 5000.
-- F146 (owner-only, local, never uploaded, never to John's training): journey.rec = personal records, journey.scrap = milestone scrapbook (<= 200),
-- journey.shotsOn (opt-in, off) lets a milestone call Screenshot() (out of combat, >= 60 s apart, <= 40 in all; the file stays in the game's Screenshots folder).
-- Cap 20k events: the oldest non-core kinds go first, level/death/boss/dungeon last. Every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local J = {}
ns.Journey = J

local CAP, WINDOW, DELAY = 20000, 10, 20
local QCAP, QSHOW, ABANDON_TTL = 5000, 300, 300
local KEEP = { zone = true, level = true, death = true, boss = true, dungeon = true, rep = true, profession = true, mount = true }
local CORE = { level = true, death = true, boss = true, dungeon = true }
local PROFS = { Alchemy = 1, Blacksmithing = 1, Enchanting = 1, Engineering = 1, Herbalism = 1, Leatherworking = 1, Mining = 1, Skinning = 1,
    Tailoring = 1, Cooking = 1, Fishing = 1, ["First Aid"] = 1 }

local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function key() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end

local function store()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local e = d.chars[k]
    if type(e.journey) ~= "table" or type(e.journey.events) ~= "table" then e.journey = { v = 1, events = {} } end
    return e.journey
end

-- strings from another addon or the client: no |c |H |T escapes, no control characters, cut
local function clean(s, n)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|", ""):gsub("%c", " ")
    s = s:sub(1, n or 60)
    return s ~= "" and s or nil
end

J.MAXSHOTS, J.SCRAPCAP, J.SHOT_GAP, J.SHOT_DELAY = 40, 200, 60, 2
local NOTE = { ah_sale = "Biggest AH sale" } -- records fed by other modules (J.Note); the rest are derived from the events

local function trim(ev)
    local over = #ev - CAP
    if over <= 0 then return end
    local out, drop = {}, over
    for _, e in ipairs(ev) do -- oldest non-core first
        if drop > 0 and not CORE[e.k] then drop = drop - 1 else out[#out + 1] = e end
    end
    while drop > 0 and #out > 0 do table.remove(out, 1); drop = drop - 1 end -- ponytail: only core kinds left, then the oldest of them
    for i = #ev, 1, -1 do ev[i] = nil end
    for i, e in ipairs(out) do ev[i] = e end
end

-- own event; skipped when an fj event of the same kind is within WINDOW seconds
function J.Add(k, f)
    if not KEEP[k] then return end
    local ok = pcall(function()
        local ev = store().events
        local t = f.t or now()
        for i = #ev, math.max(1, #ev - 200), -1 do
            local e = ev[i]
            if e.src == "fj" and e.k == k and math.abs((e.t or 0) - t) <= WINDOW then return end
        end
        f.k, f.t, f.src = k, t, "ts"
        f.lv = f.lv or tonumber(pc(_G.UnitLevel, "player"))
        ev[#ev + 1] = f
        trim(ev)
        pcall(J.Milestone, f)
    end)
    return ok
end

---------------------------------------------------------------- F146: scrapbook, records
local lastShot = nil
function J.ShotsOn() return store().shotsOn == true end
function J.SetShots(on) store().shotsOn = on and true or nil end
function J.Scrapbook() local j = store(); if type(j.scrap) ~= "table" then j.scrap = {} end return j.scrap end

local function isMilestone(f, scrap)
    local k = f.k
    if k == "level" then
        local lv = tonumber(f.lv)
        if not lv or lv % 10 ~= 0 then return false end
        for _, e in ipairs(scrap) do if e.k == "level" and e.lv == lv then return false end end
        return true
    end
    local field = k == "boss" and "b" or k == "dungeon" and "i" or k == "profession" and "tx" or nil
    if not field or not f[field] then return false end
    for _, e in ipairs(scrap) do
        if e.k == k and e[field] == f[field] and (k ~= "boss" or e.i == f.i) then return false end -- only the first time
    end
    return true
end

-- -> "busy" when in combat (try again later), true/false otherwise; an InCombatLockdown that errors counts as combat (fail closed)
local function snap(entry)
    local j = store()
    if not j.shotsOn or type(_G.Screenshot) ~= "function" then return false end
    local okc, inCombat = pcall(_G.InCombatLockdown)
    if not okc or inCombat then return "busy" end
    local t = now()
    if (j.nshots or 0) >= J.MAXSHOTS or (lastShot and t - lastShot < J.SHOT_GAP) then return false end
    if pcall(_G.Screenshot) then lastShot, j.nshots, entry.shot = t, (j.nshots or 0) + 1, 1 end
    return true
end
-- best effort: a boss kill ends in combat, so retry a few times (bounded) before giving up
local function trySnap(entry, left)
    local ok, r = pcall(snap, entry)
    if ok and r == "busy" and left > 0 and _G.C_Timer and _G.C_Timer.After then pcall(_G.C_Timer.After, 10, function() trySnap(entry, left - 1) end) end
end

function J.Milestone(f)
    local scrap = J.Scrapbook()
    if not isMilestone(f, scrap) then return false end
    local entry = { t = f.t, k = f.k, lv = f.lv, z = f.z, tx = f.tx, b = f.b, i = f.i }
    scrap[#scrap + 1] = entry
    while #scrap > J.SCRAPCAP do table.remove(scrap, 1) end
    local T = _G.C_Timer
    if T and T.After then pcall(T.After, J.SHOT_DELAY, function() trySnap(entry, 3) end) end -- after the level-up / kill banner settles
    return true
end

-- a record another module reports (the best value wins); -> true when it is a new best
function J.Note(name, v, tx)
    if not NOTE[name] or type(v) ~= "number" or v ~= v or v <= 0 or v == math.huge then return false end
    local ok, new = pcall(function()
        local j = store()
        if type(j.rec) ~= "table" then j.rec = {} end
        local r = j.rec[name]
        if r and r.v >= v then return false end
        j.rec[name] = { v = math.floor(v), t = now(), tx = clean(tx, 60) }
        return true
    end)
    return ok and new or false
end

-- derived from the recorded events + noted values: fastest level (seconds), deaths, worst death zone, boss kills, biggest AH sale
function J.Records()
    local j = store()
    local out, prev, deaths, byZone = {}, {}, 0, {}
    local lvls, kills = {}, 0
    for _, e in ipairs(j.events) do
        if e.k == "level" and e.lv then lvls[#lvls + 1] = e
        elseif e.k == "death" then deaths = deaths + 1; if e.z then byZone[e.z] = (byZone[e.z] or 0) + 1 end
        elseif e.k == "boss" then kills = kills + 1 end
    end
    table.sort(lvls, function(a, b) return a.t < b.t end)
    for _, e in ipairs(lvls) do
        local p = prev[e.lv - 1]
        if p and e.t >= p then
            local d = e.t - p
            if not out.fastest_level or d < out.fastest_level.v then out.fastest_level = { v = d, lv = e.lv } end
        end
        prev[e.lv] = prev[e.lv] or e.t
    end
    if deaths > 0 then out.deaths = { v = deaths } end
    for z, c in pairs(byZone) do if not out.death_zone or c > out.death_zone.v then out.death_zone = { v = c, z = z } end end
    if kills > 0 then out.boss_kills = { v = kills } end
    for name, r in pairs(type(j.rec) == "table" and j.rec or {}) do if NOTE[name] and type(r) == "table" and type(r.v) == "number" then out[name] = r end end
    return out
end

local function dur(s)
    s = math.floor(s)
    local f = math.floor
    return s >= 3600 and string.format("%.0fh %.0fm", f(s / 3600), f(s % 3600 / 60)) or string.format("%.0fm %.0fs", f(s / 60), s % 60)
end
J.Dur = dur
local function gold(c) return string.format("%.0fg %.0fs", math.floor(c / 10000), math.floor(c % 10000 / 100)) end
function J.RecordLines()
    local r, L = J.Records(), {}
    if r.fastest_level then L[#L + 1] = string.format("Fastest level: %s (to level %s)", dur(r.fastest_level.v), r.fastest_level.lv) end
    if r.ah_sale then L[#L + 1] = string.format("Biggest AH sale: %s%s", gold(r.ah_sale.v), r.ah_sale.tx and (" (" .. r.ah_sale.tx .. ")") or "") end
    if r.boss_kills then L[#L + 1] = string.format("Boss kills: %.0f", r.boss_kills.v) end
    if r.deaths then L[#L + 1] = string.format("Deaths: %.0f%s", r.deaths.v, r.death_zone and (string.format("; most in %s (%.0f)", r.death_zone.z, r.death_zone.v)) or "") end
    return L
end

-- copy ForeverJournal's events once, then new ones (dedupe by kind + time); FJ_Char is never written
function J.Import()
    local fj = _G.FJ_Char
    if type(fj) ~= "table" or type(fj.events) ~= "table" then return 0 end
    local n = 0
    pcall(function()
        local ev = store().events
        local seen = {}
        for _, e in ipairs(ev) do if e.src == "fj" then seen[e.k .. "\0" .. tostring(e.t)] = true end end
        for _, s in ipairs(fj.events) do
            if type(s) == "table" and KEEP[s.kind] and type(s.t) == "number" and not seen[s.kind .. "\0" .. s.t] then
                seen[s.kind .. "\0" .. s.t] = true
                ev[#ev + 1] = { k = s.kind, t = s.t, lv = tonumber(s.level), z = clean(s.zone), sz = clean(s.subzone), tx = clean(s.text, 120),
                    i = clean(s.instance), b = clean(s.boss), f = s.first and 1 or nil, kl = clean(s.killer), fa = clean(s.faction),
                    st = clean(tostring(s.standing or "")), src = "fj" }
                n = n + 1
            end
        end
        table.sort(ev, function(a, b) return a.t < b.t end) -- stable enough: equal times keep no promised order
        trim(ev)
    end)
    return n
end

function J.Summary()
    local ev, by, first = store().events, {}, nil
    for _, e in ipairs(ev) do
        by[e.k] = (by[e.k] or 0) + 1
        if not first or e.t < first.t then first = e end
    end
    return #ev, by, first
end

function J.Command(arg)
    arg = type(arg) == "string" and arg:lower():gsub("^%s+", "") or ""
    if arg:find("^shots") then
        if arg:find("on") then J.SetShots(true) elseif arg:find("off") then J.SetShots(false) end
        return print("TorporSim journey: milestone screenshots " .. (J.ShotsOn() and "on" or "off") .. " (out of combat, at most one a minute, " .. J.MAXSHOTS .. " in all; stay on this computer)")
    elseif arg:find("^rec") then
        local L = J.RecordLines()
        if #L == 0 then return print("TorporSim journey: no personal records yet") end
        for _, l in ipairs(L) do print(l) end
        return
    elseif arg:find("^scrap") then
        local sb = J.Scrapbook()
        if #sb == 0 then return print("TorporSim journey: the scrapbook is empty") end
        for i = math.max(1, #sb - 9), #sb do local e = sb[i]; print(string.format("%s  %s%s", (_G.date or os.date)("%Y-%m-%d", e.t or 0), e.tx or e.k, e.shot and " [screenshot]" or "")) end
        return
    end
    local qn = 0
    for _, c in pairs(J.QuestCounts()) do qn = qn + c end
    if qn > 0 then print("TorporSim quest history: " .. qn .. " lines (newest " .. QSHOW .. " shown)") end
    local n, by, first = J.Summary()
    if n == 0 then return print("TorporSim journey: nothing recorded yet") end
    local ks = {}
    for k, c in pairs(by) do ks[#ks + 1] = k .. " " .. c end
    table.sort(ks)
    print(string.format("TorporSim journey: %d events (%s); first %s, level %s", n, table.concat(ks, ", "), (_G.date or os.date)("%Y-%m-%d", first.t), tostring(first.lv or "?")))
end

-- runtime state for own recording
local lastZone, lastInst, lastHit, standings, profs = nil, nil, nil, nil, nil

local function zone() return clean(pc(_G.GetZoneText)), clean(pc(_G.GetSubZoneText)) end

local function scanFactions()
    local out, n = {}, ns.Compat.NumFactions() or 0
    for i = 1, n do
        local name, _, st = ns.Compat.FactionInfo(i)
        if type(name) == "string" and type(st) == "number" then out[name] = st end
    end
    return out
end
local function scanProfs()
    local out = {}
    for _, p in ipairs(ns.Compat.Professions()) do if PROFS[p.name] then out[p.name] = true end end
    return out
end

---------------------------------------------------------------- quest history (F236): own character only, never sent anywhere by this file
local function qstore()
    local j = store()
    if type(j.qlog) ~= "table" then j.qlog = {} end
    return j.qlog
end
local function qtitle(id)
    local C = _G.C_QuestLog
    return clean(C and pc(C.GetTitleForQuestID, id), 80)
end
function J.QuestAdd(k, id, xp, g, lvl)
    local added = false
    pcall(function()
        local q = qstore()
        local e = { k = k, t = now(), lv = tonumber(lvl) or tonumber(pc(_G.UnitLevel, "player")) }
        if k ~= "level" then
            id = tonumber(id)
            if not id or id < 1 or id ~= id then return end
            e.q, e.tx = id, qtitle(id)
        end
        e.xp, e.g = tonumber(xp), tonumber(g)
        q[#q + 1] = e
        local over = #q - QCAP
        if over > 0 then
            for i = 1, #q - over do q[i] = q[i + over] end
            for i = #q, #q - over + 1, -1 do q[i] = nil end
        end
        added = true
    end)
    return added
end

-- newest first, at most n (default 300)
function J.QuestHistory(n)
    local q, out = qstore(), {}
    for i = #q, math.max(1, #q - (n or QSHOW) + 1), -1 do out[#out + 1] = q[i] end
    return out
end
-- the newest n grouped by local day, newest day first: { { day = "YYYY-MM-DD", rows = { e... } } }
function J.QuestDays(n)
    local days, cur = {}, nil
    for _, e in ipairs(J.QuestHistory(n)) do
        local d = (_G.date or os.date)("%Y-%m-%d", e.t)
        if not cur or cur.day ~= d then cur = { day = d, rows = {} }; days[#days + 1] = cur end
        cur.rows[#cur.rows + 1] = e
    end
    return days
end
function J.QuestCounts()
    local by = {}
    for _, e in ipairs(qstore()) do by[e.k] = (by[e.k] or 0) + 1 end
    return by
end

-- abandon: post-hooks on both calls (QUEST_REMOVED also fires for a hand-in); the id comes from the set call
local pendingAbandon, pendingAt, hooked = nil, nil, false
local function hookAbandon()
    if hooked then return end
    local C = _G.C_QuestLog
    if type(C) ~= "table" or type(C.SetAbandonQuest) ~= "function" or type(C.AbandonQuest) ~= "function" or type(_G.hooksecurefunc) ~= "function" then return end
    local a = pcall(_G.hooksecurefunc, C, "SetAbandonQuest", function(id)
        id = tonumber(id) or tonumber(C.GetAbandonQuest and pc(C.GetAbandonQuest))
        pendingAbandon, pendingAt = id, now()
    end)
    local b = pcall(_G.hooksecurefunc, C, "AbandonQuest", function()
        local id, at = pendingAbandon, pendingAt
        pendingAbandon = nil
        if id and at and now() - at <= ABANDON_TTL then J.QuestAdd("abandon", id) end
    end)
    hooked = a and b
end
J.HookAbandon = hookAbandon

local H = {}
function H.ZONE_CHANGED_NEW_AREA()
    local z, sz = zone()
    if not z or z == lastZone then return end
    lastZone = z
    J.Add("zone", { z = z, sz = sz, tx = "Entered " .. z })
end
function H.QUEST_ACCEPTED(a, b) J.QuestAdd("accept", b or a) end -- classic passes (logIndex, questID); the id is the last value
function H.QUEST_TURNED_IN(id, xp, money) J.QuestAdd("turnin", id, xp, money) end
function H.PLAYER_LEVEL_UP(lv)
    lv = tonumber(lv)
    J.QuestAdd("level", nil, nil, nil, lv)
    local z, sz = zone()
    J.Add("level", { lv = lv, z = z, sz = sz, tx = lv and ("Reached level " .. lv) or nil })
end
function H.PLAYER_DEAD()
    local z, sz = zone()
    local kl = lastHit and now() - lastHit.t <= 15 and lastHit.name or nil
    J.Add("death", { z = z, sz = sz, kl = kl, tx = kl and ("Slain by " .. kl) or "Died" })
end
function H.COMBAT_LOG_EVENT_UNFILTERED()
    local f = ns.Compat.CombatLogReader()
    if not f then return end
    local _, sub, _, _, sname, sflags, _, dguid, _, _, _, a, b = f()
    if type(sub) ~= "string" or not sub:find("_DAMAGE$") or type(sname) ~= "string" then return end
    if dguid ~= pc(_G.UnitGUID, "player") or dguid == nil then return end
    if type(sflags) == "number" and _G.bit and _G.COMBATLOG_OBJECT_REACTION_HOSTILE and _G.bit.band(sflags, _G.COMBATLOG_OBJECT_REACTION_HOSTILE) == 0 then return end
    lastHit = { name = clean(sname), t = now() }
end
-- no combat log (Forever): your health changed in combat -> the hostile NPC you target is the likely killer (players never named)
function H.UNIT_HEALTH(unit)
    if unit ~= "player" or ns.Compat.CombatLogReader() or not pc(_G.UnitAffectingCombat, "player") then return end
    if not pc(_G.UnitExists, "target") or pc(_G.UnitIsPlayer, "target") or not pc(_G.UnitCanAttack, "player", "target") then return end
    local n = pc(_G.UnitName, "target")
    if ns.Compat.Secret(n) then return end
    lastHit = { name = clean(n), t = now() }
end
function H.ENCOUNTER_END(_, name, _, _, success)
    if success ~= 1 then return end
    local z, sz = zone()
    J.Add("boss", { b = clean(name), i = clean(pc(_G.GetInstanceInfo)), z = z, sz = sz, tx = clean(name) and ("Defeated " .. clean(name)) or nil })
end
function H.PLAYER_ENTERING_WORLD()
    hookAbandon()
    local inst = pc(_G.IsInInstance) and clean(pc(_G.GetInstanceInfo)) or nil
    if inst and inst ~= lastInst then
        local z, sz = zone()
        J.Add("dungeon", { i = inst, z = z, sz = sz, tx = "Entered " .. inst })
    end
    lastInst = inst
    lastZone = lastZone or (zone())
    if not standings then standings = scanFactions() end
    if not profs then profs = scanProfs() end
    local function go() if pc(_G.InCombatLockdown) then return J.Later(go) end J.Import() end
    J.Later(go)
end
function H.UPDATE_FACTION()
    local cur = scanFactions()
    if standings then
        for name, st in pairs(cur) do
            if standings[name] and standings[name] ~= st then
                local lbl = _G["FACTION_STANDING_LABEL" .. st]
                J.Add("rep", { fa = clean(name), st = clean(type(lbl) == "string" and lbl or tostring(st)), tx = clean(name) .. " standing changed", z = (zone()) })
            end
        end
    end
    standings = cur
end
function H.SKILL_LINES_CHANGED()
    local cur = scanProfs()
    if profs then
        for name in pairs(cur) do
            if not profs[name] then J.Add("profession", { tx = "Learned " .. name, z = (zone()) }) end
        end
    end
    profs = cur
end

hookAbandon()
function J.Later(fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, DELAY, fn) end end
function J.OnEvent(event, ...) local h = H[event]; if h then pcall(h, ...) end end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        -- the combat log event is callback-only on Forever (Midnight engine): registering it is ADDON_ACTION_FORBIDDEN (the login
        -- popup, pcall does not stop it). Only a client with a combat log reader gets it.
        for e in pairs(H) do
            if (e ~= "COMBAT_LOG_EVENT_UNFILTERED" or ns.Compat.CombatLogReader()) and not ns.Compat.CallbackOnly(e) then pcall(f.RegisterEvent, f, e) end
        end
        f:SetScript("OnEvent", function(_, e, ...) J.OnEvent(e, ...) end)
        J.frame = f
    end)
end
return J
