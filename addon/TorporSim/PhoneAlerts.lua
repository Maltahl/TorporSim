-- TorporSim: phone alerts (F166), the addon half. The addon cannot network; it only leaves a short queue in TorporSimDB.phone.q that
-- TorporSync (reads SavedVariables) turns into a push to the player's OWN ntfy topic or Discord webhook. The URL is set in TorporSync's
-- local config, never here and never sent to the guild server. Off by default (opt-in: /tsimphone on).
-- A queue entry is { id, t, k }: a kind from the fixed list below and a time. No free text, so no character names, gold or mail can
-- ever reach a phone; TorporSync writes the sentence from the kind. Written to disk at /reload or logout (SavedVariables).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = ns.PhoneAlerts or {}
ns.PhoneAlerts = P

P.KINDS = { ready = true, invite = true, queue = true, test = true }
P.EVENTS = { READY_CHECK = "ready", PARTY_INVITE_REQUEST = "invite", LFG_PROPOSAL_SHOW = "queue" }
P.MAX, P.REPEAT = 20, 60

local function now() return (_G.time or os.time)() end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.phone) ~= "table" then d.phone = {} end
    if type(d.phone.q) ~= "table" then d.phone.q = {} end
    return d.phone
end

function P.On() return db().on == true end
function P.Queue() return db().q end
function P.Set(on)
    local d = db()
    d.on = on == true
    if not d.on then d.q = {} end -- off forgets what was waiting
end

-- -> true when queued
function P.Push(kind)
    local d = db()
    if d.on ~= true or not P.KINDS[kind] then return false end
    local t, q = now(), d.q
    for i = #q, 1, -1 do if q[i].k == kind and t - q[i].t < P.REPEAT then return false end end
    d.seq = (tonumber(d.seq) or 0) + 1
    q[#q + 1] = { id = d.seq, t = t, k = kind }
    while #q > P.MAX do table.remove(q, 1) end
    return true
end

function P.OnEvent(event) return P.Push(P.EVENTS[event]) end

local function say(m) if _G.print then _G.print("|cff66ccffTorporSim|r " .. m) end end
function P.Slash(msg)
    local a = tostring(msg or ""):lower():match("^%s*(%S*)")
    if a == "on" then P.Set(true); say("Phone alerts on. TorporSync sends them to the ntfy topic or Discord webhook you set in its config; nothing is sent until you do.")
    elseif a == "off" then P.Set(false); say("Phone alerts off.")
    elseif a == "test" then
        if P.Push("test") then say("Test alert queued; it goes out after /reload or logout.") else say("Phone alerts are off (/tsimphone on) or a test was just queued.") end
    else say("Phone alerts are " .. (P.On() and "on" or "off") .. ". /tsimphone on | off | test") end
end

if _G.SlashCmdList then _G.SLASH_TSIMPHONE1 = "/tsimphone"; _G.SlashCmdList["TSIMPHONE"] = P.Slash end

if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for e in pairs(P.EVENTS) do pcall(fr.RegisterEvent, fr, e) end
    local G = ns.Guard or function(_, fn) return fn end
    fr:SetScript("OnEvent", G("PhoneAlerts.OnEvent", function(_, e) P.OnEvent(e) end))
end
