-- TorporSim: instance lockout tracker (4.20, F041). "Can I enter a new dungeon now, and if not, when?" for the whole account (Forever:
-- 5 new instances per hour, account-wide, no daily cap), and every character's saved raid/dungeon lockouts for the Characters page.
-- Clean-room from wow-forever-cleanroom/specs/lockout-tracker.md + naowh-instance-tracker.md (behaviour only; no code, strings or art).
--   TorporSimDB.lockouts = { entries = { {char, name, kind, diff, inAt, outAt, copy} } (newest first, 60 max), cap = 5, warnAt = 1, warned = {} }
--   TorporSimDB.chars[key].saved = { [instance id] = {name, diff, resetAt (epoch), done, total, raid} } (locked lockouts only)
-- The hour is anchored on the leave time (inside: the entry time). A re-entry into the same instance copy (creature GUID field 5, the
-- same as the previous row's) is merged and not counted again. The first creature fixes the copy (later ones never relabel it). Without a combat log the copy is read from target, mouseover and
-- nameplate GUIDs (pcall + secret check), sampling stops once it is known. Nothing here is protected; no instance is ever reset.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local LK = {}
ns.Lockouts = LK

local KEEP, HOUR = 60, 3600
local GHOST = 5 -- seconds after an unghost / a ghost leaving the world in which an entry is a corpse run
LK.PETS = {} -- companion npc ids that carry a foreign copy id (none known yet on Forever)

local function secret(v) return _G.issecretvalue and _G.issecretvalue(v) or false end
local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function now() return tonumber((call(_G.time))) or os.time() end
local function say(s) if type(_G.print) == "function" then _G.print(s) end end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.lockouts) ~= "table" then d.lockouts = {} end
    local l = d.lockouts
    if type(l.entries) ~= "table" then l.entries = {} end
    if type(l.warned) ~= "table" then l.warned = {} end
    return l
end
local function charKey() return ns.CharKey and ns.CharKey() or ((call(_G.UnitName, "player") or "?") .. "-" .. (call(_G.GetRealmName) or "?")) end
local function chars()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.chars) ~= "table" then _G.TorporSimDB.chars = {} end
    return _G.TorporSimDB.chars
end
function LK.Entries() return db().entries end
function LK.Cap() return tonumber(db().cap) or 5 end

-- "1h 5m" / "4:10": integer maths only (Forever's %d overflows past 2^31)
function LK.Dur(s)
    s = math.max(0, math.floor(tonumber(s) or 0))
    local h, m = math.floor(s / 3600), math.floor(s % 3600 / 60)
    if h >= 48 then return string.format("%.0fd %.0fh", math.floor(h / 24), h % 24) end
    if h > 0 then return string.format("%.0fh %.0fm", h, m) end
    return string.format("%.0f:%02.0f", m, s % 60)
end

---------------------------------------------------------------- the hour
-- -> count of party/raid entries in the last hour (all characters), seconds until a slot frees (0 below the cap), the cap
function LK.Count(t)
    t = t or now()
    local n, oldest = 0, nil
    for _, e in ipairs(db().entries) do
        local at = (tonumber(e.outAt) or 0) > 0 and e.outAt or tonumber(e.inAt) or 0
        if (e.kind == "party" or e.kind == "raid") and t - at < HOUR then
            n = n + 1
            if not oldest or at < oldest then oldest = at end
        end
    end
    local cap = LK.Cap()
    return n, (n >= cap and oldest) and math.max(0, HOUR - (t - oldest)) or 0, cap
end

local mergedAt
-- the run window's status line: "Instances this hour: 3/5" (+ "next free in 4:10" at the cap, + the merge note)
function LK.Status(t)
    local n, free, cap = LK.Count(t)
    local s = string.format(L["Instances this hour: %.0f/%.0f"], n, cap)
    if free > 0 then s = s .. " (" .. string.format(L["next free in %s"], LK.Dur(free)) .. ")" end
    if mergedAt and (t or now()) - mergedAt < 120 then s = s .. "  " .. L["same instance, not counted"] end
    return s
end

---------------------------------------------------------------- entering and leaving
local ghostUntil = 0
local function warn()
    local l, me = db(), charKey()
    local n, free, cap = LK.Count()
    local left = cap - n
    local at = tonumber(l.warnAt) or 1
    if left > at then l.warned[me] = nil; return end
    if l.warned[me] then return end
    l.warned[me] = true
    say(left > 0 and string.format(L["TorporSim: %.0f new instance left this hour."], left)
        or string.format(L["TorporSim: no new instance left this hour (%.0f/%.0f), next free in %s."], n, cap, LK.Dur(free)))
end

local function open(name, kind, diff)
    local l = db()
    table.insert(l.entries, 1, { char = charKey(), name = name, kind = kind, diff = diff, inAt = now(), outAt = 0 })
    while #l.entries > KEEP do table.remove(l.entries) end
    warn()
end

-- PLAYER_ENTERING_WORLD(isLogin, isReload) (the instance info is read here; the event handler waits 0.5 s after a load screen)
function LK.EnterWorld(isLogin, isReload)
    local inside, itype = call(_G.IsInInstance)
    local newest = db().entries[1]
    local isOpen = type(newest) == "table" and (tonumber(newest.outAt) or 0) == 0
    if not inside or (itype ~= "party" and itype ~= "raid") then
        -- outside (or a battleground): a live exit closes the open row; a ghost on a corpse run has not left
        if isOpen and not isReload and not call(_G.UnitIsGhost, "player") then newest.outAt = now() end
        return
    end
    local name, _, diff = call(_G.GetInstanceInfo)
    if isOpen and newest.name == name and (isReload or isLogin or now() < ghostUntil) then return end -- a reload, a login or a corpse run
    if not isOpen and now() < ghostUntil and type(newest) == "table" and newest.name == name then newest.outAt = 0; return end
    if isOpen then newest.outAt = now() end -- a portal from instance to instance: close the old row first
    open(name, itype, tonumber(diff))
end
-- PLAYER_LEAVING_WORLD while a ghost / PLAYER_UNGHOST: the next entry within a few seconds is a corpse run
function LK.LeavingWorld() if call(_G.UnitIsGhost, "player") then ghostUntil = now() + GHOST end end
function LK.Unghost() ghostUntil = now() + GHOST end

-- a creature GUID -> copy id (field 5), npc id (field 6); nil for players, pets, vehicles and secret values
function LK.CopyOf(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    local kind, _, _, _, copy, npc = guid:match("^(%a+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)")
    if kind ~= "Creature" then return nil end
    return copy, tonumber(npc)
end

-- one GUID seen inside (target, mouseover, nameplate): the first one fixes the newest row's copy; equal to the previous row's copy of the
-- same instance -> the same instance re-entered: merged, not counted again. Once set, the copy never changes for that row.
function LK.Sample(guid)
    local l = db()
    local e = l.entries[1]
    if type(e) ~= "table" or (tonumber(e.outAt) or 0) > 0 or e.copy then return nil end
    local copy, npc = LK.CopyOf(guid)
    if not copy or LK.PETS[npc] then return nil end
    local TR, prev, what = ns.Tracker, l.entries[2], "new"
    if type(prev) == "table" and prev.copy == copy and prev.name == e.name then
        table.remove(l.entries, 1)
        prev.outAt = 0
        mergedAt, what = now(), "merged"
    else e.copy = copy end
    if TR and TR.Copy then pcall(TR.Copy, copy) end -- run model 2: a new copy is a new run
    return what
end
function LK.NeedsSample() local e = db().entries[1]; return type(e) == "table" and (tonumber(e.outAt) or 0) == 0 and not e.copy end

---------------------------------------------------------------- system lines (the client's own format strings, never English only)
local function pattern(g)
    g = g:gsub("%%%d*%$?([sd])", function(k) return k == "s" and "\1" or "\2" end)
    g = g:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")
    return "^" .. g:gsub("\1", "(.+)"):gsub("\2", "(%%d+)") .. "$"
end
local RESETS = { { "INSTANCE_RESET_SUCCESS", "%s has been reset." }, { "INSTANCE_RESET_FAILED", "Cannot reset %s.  There are players still inside the instance." } }
local CAPLINE = { "TRANSFER_ABORT_TOO_MANY_INSTANCES", "You have entered too many instances recently." }
-- -> "reset", instance name | "cap" | nil ("offline" and "zoning" failures are no reset)
function LK.ParseSystem(msg)
    if type(msg) ~= "string" or secret(msg) then return nil end
    for _, r in ipairs(RESETS) do
        local g = _G[r[1]]
        local name = msg:match(pattern(type(g) == "string" and g or r[2]))
        if name then return "reset", name end
    end
    local g = _G[CAPLINE[1]]
    if msg == (type(g) == "string" and g or CAPLINE[2]) then return "cap" end
end
local capSaidAt = -10
function LK.System(msg)
    local k, name = LK.ParseSystem(msg)
    if k == "reset" and ns.Tracker and ns.Tracker.Reset then pcall(ns.Tracker.Reset, name) end
    if k == "cap" and now() - capSaidAt > 1 then
        capSaidAt = now()
        local n, free, cap = LK.Count()
        say(string.format(L["TorporSim: %.0f/%.0f instances this hour, next free in %s."], n, cap, LK.Dur(free)))
    end
    return k, name
end

---------------------------------------------------------------- saved lockouts (per character)
function LK.ReadSaved()
    local n = tonumber((call(_G.GetNumSavedInstances)))
    if not n then return nil end
    local t, out = now(), {}
    for i = 1, math.min(n, 40) do
        local name, id, secs, diff, locked, _, _, raid, _, _, total, done = call(_G.GetSavedInstanceInfo, i)
        secs = tonumber(secs)
        if type(name) == "string" and locked and secs and secs > 0 then
            out[tonumber(id) or i] = { name = name, diff = tonumber(diff), resetAt = t + secs, raid = raid and true or nil, total = tonumber(total), done = tonumber(done) }
        end
    end
    local c = chars()
    local k = charKey()
    c[k] = type(c[k]) == "table" and c[k] or {}
    c[k].saved = out
    return out
end
function LK.Prune()
    local t = now()
    for _, e in pairs(chars()) do
        if type(e) == "table" and type(e.saved) == "table" then
            for id, s in pairs(e.saved) do if type(s) ~= "table" or (tonumber(s.resetAt) or 0) <= t then e.saved[id] = nil end end
        end
    end
end
-- a character's saved lockouts as lines, soonest reset first: "Onyxia's Lair  0/1  resets in 2h 0m"
function LK.SavedLines(e)
    local t, list, out = now(), {}, {}
    for _, s in pairs(type(e) == "table" and type(e.saved) == "table" and e.saved or {}) do
        if type(s) == "table" and (tonumber(s.resetAt) or 0) > t then list[#list + 1] = s end
    end
    table.sort(list, function(a, b) return a.resetAt < b.resetAt end)
    for _, s in ipairs(list) do
        out[#out + 1] = s.name .. ((s.total and s.total > 0) and string.format("  %.0f/%.0f", s.done or 0, s.total) or "") .. "  " .. string.format(L["resets in %s"], LK.Dur(s.resetAt - t))
    end
    return out
end

---------------------------------------------------------------- events
local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
local SAMPLE = { "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED" }
local ev
local function sampling(on)
    if not ev then return end
    for _, e in ipairs(SAMPLE) do if on then pcall(ev.RegisterEvent, ev, e) else pcall(ev.UnregisterEvent, ev, e) end end
end
local function unitSample(u)
    if call(_G.UnitPlayerControlled, u) then return end
    LK.Sample(call(_G.UnitGUID, u))
    if not LK.NeedsSample() then sampling(false) end
end
local function later(s, f) local T = _G.C_Timer; if T and T.After then T.After(s, f) else f() end end
function LK.OnEvent(e, a1, a2)
    if e == "PLAYER_ENTERING_WORLD" then
        later(0.5, function() LK.EnterWorld(a1, a2); sampling(LK.NeedsSample()) end)
        if a1 then LK.Prune() end
        later(3, function() call(_G.RequestRaidInfo); LK.ReadSaved() end)
    elseif e == "PLAYER_LEAVING_WORLD" then LK.LeavingWorld()
    elseif e == "PLAYER_UNGHOST" then LK.Unghost()
    elseif e == "CHAT_MSG_SYSTEM" then LK.System(a1)
    elseif e == "UPDATE_INSTANCE_INFO" then LK.ReadSaved()
    elseif e == "ENCOUNTER_END" then later(2, function() call(_G.RequestRaidInfo) end)
    elseif e == "PLAYER_TARGET_CHANGED" then unitSample("target")
    elseif e == "UPDATE_MOUSEOVER_UNIT" then unitSample("mouseover")
    elseif e == "NAME_PLATE_UNIT_ADDED" then unitSample(a1)
    end
end
if type(_G.CreateFrame) == "function" then
    ev = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "PLAYER_UNGHOST", "CHAT_MSG_SYSTEM", "UPDATE_INSTANCE_INFO", "ENCOUNTER_END" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", GW("Lockouts", function(_, e, a1, a2) LK.OnEvent(e, a1, a2) end))
end
return LK
