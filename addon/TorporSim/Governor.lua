-- Governor.lua: is a fight that matters going on (no combat log on Forever), hold the chatter while it is, and switch off a part
-- of the addon that keeps erroring. Clean-room spec: wow-forever-cleanroom/specs/encounter-silence-governor.md + PATTERNS.md
-- (behaviour studied in Skada (MIT/X), RollFrames and LFG Forever (GPLv3); nothing copied).
--   Detector: ENCOUNTER_START is a hard start; your own combat, a group member in combat (0.5 s poll, only while grouped or
--   quiet), a boss unit and ADDON_RESTRICTION (Activating counts) are soft starts. A wipe keeps an encounter quiet until
--   ENCOUNTER_END or a loading screen; an encounter open 20 min with nobody fighting for 30 s is closed. Quiet ends 3 s after
--   every signal is gone. A secret combat flag counts as combat.
--   Channels: G.MayComm / G.Scan(key, fn) / G.Toast(fn, line). Solo in the open world your own combat only holds toasts. Toasts
--   are also held while grouped or queued. Release: one Comm.Pump, then held scans one per frame, then toasts newest first
--   1.5 s apart (max 3 kept; older ones become chat lines). Clicks, John answers the player asked for and the fight replay
--   never go through here.
--   Breaker: G.wrap(module, fn[, frame]) runs fn under xpcall. 3 errors in 60 s pause the module (calls skipped, its frame
--   hidden, its stop callback run once); it is retried after 120 s or the next zone change, doubling to 15 min. Core modules
--   only record. /tsim bug lists paused parts (Diagnostics.lua), the Settings page shows "N parts paused after errors".
-- Only events and read APIs: no hooks, nothing protected (no taint).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local G = {}
ns.Governor = G

G.TAIL, G.POLL, G.SETTLE, G.CAP, G.CAP_IDLE = 3, 0.5, 0.25, 1200, 30
G.TRIP_N, G.TRIP_WIN, G.WAIT, G.WAIT_MAX = 3, 60, 120, 900
G.TOAST_MAX, G.TOAST_GAP, G.TOAST_TTL, G.LOCK = 3, 1.5, 600, 2
G.CORE = { UI = true, Settings = true, Comm = true, Codec = true, Consent = true, Diagnostics = true }
G.RESTRICT = { Encounter = true, ChallengeMode = true, PvPMatch = true, Chat = true }

local function now() local f = _G.GetTime; return type(f) == "function" and f() or 0 end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function after(s, f) local T = _G.C_Timer; if T and T.After then T.After(s, f) else f() end end
local function say(l) pcall(print, l) end

---------------------------------------------------------------- detector
local st = { quiet = false, restrict = {} }
G.state = st
local function grouped() return call(_G.IsInGroup) and true or false end
local function inInstance() local i, t = call(_G.IsInInstance); return i and t ~= "none" and true or false end
-- secret = in combat (fails safe: stays quiet)
local function fighting(unit)
    local ok, v = pcall(_G.UnitAffectingCombat or function() end, unit)
    if not ok then return false end
    return secret(v) or (v and true or false)
end
local function selfCombat() return st.regen or (call(_G.InCombatLockdown) and true or false) end
function G.GroupCombat()
    if not grouped() then return false end
    local raid, n = call(_G.IsInRaid), tonumber(call(_G.GetNumGroupMembers)) or 0
    for i = 1, raid and math.min(n, 40) or 4 do -- stop at the first member in combat
        local u = (raid and "raid" or "party") .. i
        if call(_G.UnitExists, u) and fighting(u) then return true end
    end
    return false
end
local function bossInSight() return call(_G.UnitExists, "boss1") and true or false end
local function chatLock() local C = _G.C_ChatInfo; return C and call(C.InChatMessagingLockdown) and true or false end

-- the signal holding things back now, and its scope ("all" channels, or "toast" only), or nil
function G.Signal()
    if st.encounter then return "encounter", "all" end
    local r = next(st.restrict)
    if r then return "restriction:" .. r, "all" end
    if chatLock() then return "chat-lock", "all" end
    if G.GroupCombat() or (bossInSight() and inInstance()) then return "group-combat", "all" end
    if selfCombat() then return "self-combat", (grouped() or inInstance()) and "all" or "toast" end
end

local ticker
local function tick()
    local need = st.quiet or grouped()
    if need and not ticker then
        local T = _G.C_Timer
        if T and T.NewTicker then ticker = T.NewTicker(G.POLL, function() G.Recheck() end) end
    elseif not need and ticker then
        pcall(ticker.Cancel, ticker); ticker = nil
    end
end

function G.Recheck()
    local t = now()
    local e = st.encounter
    if e and t - e.at > G.CAP and not selfCombat() and not G.GroupCombat() then -- an encounter that never got its end event
        st.idleSince = st.idleSince or t
        if t - st.idleSince >= G.CAP_IDLE then
            st.encounter, st.idleSince = nil, nil
            if not st.capLogged and ns.Diagnostics then st.capLogged = true; ns.Diagnostics.Record("TorporSim Governor: encounter " .. tostring(e.id) .. " closed after 20 min without an end", "", { module = "Governor" }) end
        end
    else st.idleSince = nil end
    local reason, scope = G.Signal()
    if reason then
        if not st.quiet then st.since = t end
        st.quiet, st.reason, st.scope, st.tailUntil = true, reason, scope, nil
    elseif st.quiet then
        if not st.tailUntil then
            st.tailUntil = t + G.TAIL
            after(G.TAIL + 0.01, G.Recheck)
        elseif t >= st.tailUntil then
            st.quiet, st.reason, st.scope, st.tailUntil, st.since = false, nil, nil, nil, nil
        end
    end
    tick()
    if not st.quiet then G.Drain() end
end

function G.OnEvent(e, a1, a2, a3, a4)
    if e == "ENCOUNTER_START" then
        st.encounter = { id = not secret(a1) and tonumber(a1) or nil, name = not secret(a2) and a2 or nil,
            diff = not secret(a3) and a3 or nil, size = not secret(a4) and a4 or nil, at = now() }
    elseif e == "ENCOUNTER_END" or e == "PLAYER_LEAVING_WORLD" then st.encounter = nil
    elseif e == "PLAYER_REGEN_DISABLED" then st.regen = true
    elseif e == "PLAYER_REGEN_ENABLED" then st.regen = false
    elseif e == "ADDON_RESTRICTION_STATE_CHANGED" then
        local E = _G.Enum
        local names, states = E and E.AddOnRestrictionType, E and E.AddOnRestrictionState
        if not (names and states) or secret(a1) or secret(a2) then return end
        for name, v in pairs(names) do
            if v == a1 and G.RESTRICT[name] then st.restrict[name] = (a2 == states.Activating or a2 == states.Active) or nil end
        end
    elseif e == "GROUP_ROSTER_UPDATE" then
        if not st.rosterSeen then st.rosterSeen = true; return end -- the first one after login is a baseline
        return after(G.SETTLE, G.Recheck)
    elseif e == "ZONE_CHANGED_NEW_AREA" then G.HalfOpenAll()
    elseif e == "AUCTION_HOUSE_CLOSED" or e == "MAIL_CLOSED" then st.closedAt = now(); return G.Drain()
    end
    G.Recheck()
end

---------------------------------------------------------------- channels
function G.Quiet() return st.quiet, st.reason end
function G.Encounter() return st.encounter end
function G.MayComm() return not (st.quiet and st.scope == "all") end
G.MayScan = G.MayComm
local function queued()
    for i = 1, tonumber(call(_G.GetMaxBattlefieldID)) or 0 do if call(_G.GetBattlefieldStatus, i) == "queued" then return true end end
    local mode = call(_G.GetLFGMode, _G.LE_LFG_CATEGORY_LFD or 1)
    return mode == "queued" or mode == "proposal" or mode == "rolecheck"
end
-- Farm focus (F058): while a farm run's clock is going (Session.lua calls G.FarmFocus) toasts are held like in a fight, when the
-- Settings box "farmFocus" is on (default). Comms and scans are not held; the toasts come out when the run is paused or stopped.
function G.FarmFocus(on)
    st.farm = on and true or nil
    if not on then G.Drain() end
end
function G.FarmMuted()
    if not st.farm then return false end
    local S = ns.Settings
    return not (S and S.Get and S.Get("farmFocus") == false)
end
function G.MayToast() return not st.quiet and not grouped() and not queued() and not G.FarmMuted() end
-- "downtime now?": nothing held, solo, not queued, and on a taxi, resting, or the AH/mail just closed (owner: toasts and the
-- sync-freshness notice only in downtime)
function G.Downtime()
    return G.MayToast() and ((call(_G.UnitOnTaxi, "player") or call(_G.IsResting)) and true or (st.closedAt ~= nil and now() - st.closedAt < 10))
end

local held = { scan = {}, toast = {}, over = {} }
G.held = held
-- run fn now (true) when scans may run (or the player asked: asked = true), else once when it is quiet (false); a newer request for the same
-- key replaces the waiting one. strict: also wait while solo combat holds toasts (the out-of-combat work queue).
function G.Scan(key, fn, asked, strict)
    if asked or (G.MayScan() and not (strict and st.quiet)) then G.Run(key or "scan", fn); return true end
    for _, j in ipairs(held.scan) do if key and j.key == key then j.fn, j.strict = fn, strict; return false end end
    held.scan[#held.scan + 1] = { key = key, fn = fn, strict = strict }
    return false
end
function G.Later(fn) return G.Scan(nil, fn, false, true) end
-- show now (true) or hold: at most TOAST_MAX kept, older ones go to chat as `line` at release
function G.Toast(fn, line, asked)
    if asked or G.MayToast() then fn(); return true end
    held.toast[#held.toast + 1] = { fn = fn, line = line, at = now() }
    while #held.toast > G.TOAST_MAX do
        local old = table.remove(held.toast, 1)
        if old.line then held.over[#held.over + 1] = old.line end
    end
    return false
end

local draining, toasting = false, false
local function toasts()
    if toasting or not G.MayToast() then return end
    for _, l in ipairs(held.over) do say(l) end
    held.over = {}
    toasting = true
    local function nxt()
        if not G.MayToast() then toasting = false; return end
        local e = table.remove(held.toast) -- newest first
        if not e then toasting = false; return end
        if now() - e.at > G.TOAST_TTL then if e.line then say(e.line) end; return nxt() end -- stale: a chat line, not a toast
        pcall(e.fn)
        if #held.toast > 0 then after(G.TOAST_GAP, nxt) else toasting = false end
    end
    nxt()
end
-- release order: one comm pump, then held scans one per frame, then toasts
function G.Drain()
    if draining then return end
    local C = ns.Comm
    if G.MayComm() and C and C.Pump and (tonumber(call(C.QueueSize)) or 0) > 0 then pcall(C.Pump) end
    draining = true
    local function step()
        if G.MayScan() then
            for i, j in ipairs(held.scan) do
                if not (j.strict and st.quiet) then
                    table.remove(held.scan, i)
                    G.Run(j.key or "scan", j.fn)
                    return after(0, step)
                end
            end
        end
        draining = false
        if #held.scan == 0 then toasts() end
    end
    step()
end

-- one shared 2 s lock for anything that reaches another player (invite, whisper, post); it starts only when something was sent
local lockUntil = 0
function G.CanAct() return now() >= lockUntil end
function G.Acted() lockUntil = now() + G.LOCK end

---------------------------------------------------------------- circuit breaker
local br = {}
G.breakers = br
local function rec(name)
    local b = br[name]
    if not b then b = { state = "closed", errs = {}, opens = 0, wait = G.WAIT, frames = {} }; br[name] = b end
    return b
end
G.failNext = {}
local lastErr
local function handler(e)
    lastErr = tostring(e)
    G.lastStack = _G.debugstack and select(2, pcall(_G.debugstack, 2)) or (debug and debug.traceback and debug.traceback()) or ""
    return e
end
-- xpcall with arguments (WoW and LuaJIT have it); else a closure per call
local XARGS = select(2, xpcall(function(x) return x end, handler, true)) == true

local function open(b, t, wait)
    b.state, b.wait, b.retryAt, b.openedAt, b.opens, b.errs = "open", wait, t + wait, t, b.opens + 1, {}
    for f in pairs(b.frames) do pcall(f.Hide, f) end
    if b.stop and not b.stopped then b.stopped = true; pcall(b.stop) end
end
local function fail(name)
    pcall(function()
        local b, t = rec(name), now()
        b.lastErr = tostring(lastErr):sub(1, 300)
        if not G.CORE[name] then
            if b.state == "half" then open(b, t, math.min(b.wait * 2, G.WAIT_MAX))
            else
                local errs = b.errs
                errs[#errs + 1] = t
                while errs[1] and errs[1] <= t - G.TRIP_WIN do table.remove(errs, 1) end
                if #errs >= G.TRIP_N then open(b, t, G.WAIT) end
            end
        end
        local D = ns.Diagnostics
        if D and D.Record then D.Record(lastErr, G.lastStack, { module = name, trips = b.opens }) end
    end)
end
local function done(name, ok, ...)
    if ok then
        local b = br[name]
        if b and b.state == "half" then b.state, b.wait, b.stopped = "closed", G.WAIT, false end
        return ...
    end
    fail(name)
end
local function boom() error("TorporSim breaker test: forced failure", 0) end
function G.Run(name, fn, ...)
    local b = br[name]
    if b and b.state == "open" then
        if now() < b.retryAt then return end
        b.state = "half"
    end
    if G.failNext[name] then G.failNext[name] = nil; fn = boom end
    if XARGS then return done(name, xpcall(fn, handler, ...)) end
    local n, a = select("#", ...), { ... }
    return done(name, xpcall(function() return fn(unpack(a, 1, n)) end, handler))
end
-- fn guarded by the breaker of `name`; frame (optional) is hidden while the breaker is open (its OnUpdate stops costing time)
function G.wrap(name, fn, frame)
    if frame then rec(name).frames[frame] = true end
    return function(...) return G.Run(name, fn, ...) end
end
-- stop: runs once when the breaker opens (unregister events, hide docks)
function G.OnStop(name, fn) rec(name).stop = fn end
function G.HalfOpenAll() local t = now(); for _, b in pairs(br) do if b.state == "open" then b.retryAt = math.min(b.retryAt, t) end end end
-- open and half-open parts, worst first: { {name, state, trips, lastErr, openedAt} }
function G.Paused()
    local out = {}
    for name, b in pairs(br) do
        if b.state ~= "closed" then out[#out + 1] = { name = name, state = b.state, trips = b.opens, lastErr = b.lastErr, openedAt = b.openedAt } end
    end
    table.sort(out, function(x, y) if x.state ~= y.state then return x.state == "open" end; return x.name < y.name end)
    return out
end
-- dev builds only (version ends in -dev): /tsim breaker fail <module> fails its next call
function G.Command(rest)
    local m = tostring(rest or ""):match("^fail%s+(%S+)")
    local get = _G.C_AddOns and _G.C_AddOns.GetAddOnMetadata
    local v = get and call(get, "TorporSim", "Version") or ""
    if not m or not tostring(v):find("%-dev$") then return false end
    G.failNext[m] = true
    say("|cffF0B938TorporSim:|r " .. m .. " fails on its next call")
    return true
end

if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        for _, e in ipairs({ "ENCOUNTER_START", "ENCOUNTER_END", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "INSTANCE_ENCOUNTER_ENGAGE_UNIT",
            "ADDON_RESTRICTION_STATE_CHANGED", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "PLAYER_LEAVING_WORLD", "ZONE_CHANGED_NEW_AREA",
            "AUCTION_HOUSE_CLOSED", "MAIL_CLOSED" }) do pcall(f.RegisterEvent, f, e) end
        pcall(f.SetScript, f, "OnEvent", function(_, e, ...) pcall(G.OnEvent, e, ...) end)
        G.frame = f
    end
end
return G
