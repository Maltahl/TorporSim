-- TorporSim: guild world-PvP capture campaign (4.20, F185; interface idea studied from a Forever addon, no code or strings copied).
-- Opt-in: Consent "wpvp" (off by default). When a zone objective is captured and the world says so (a battleground-system chat line),
-- your TorporSim tells the guild's TorporSim "I saw side X take place Y" (Comm kind I, one frame) and the guild keeps a recent list
-- and a leaderboard of who was there. Only the sender (a verified guildmate) is named; the body carries side, time and place, never
-- another player, so non-guild players are never named ("Non-guild <Class>" is not even needed). Quiet in instances: nothing is
-- noted, sent or shown there. Forever has no combat log; every message is checked for secret values. Never to John's training;
-- John reads the guild list through the tools below (read-only).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local W = {}
ns.WorldPvp = W
W.KEEP, W.MINE, W.WINDOW, W.MAX_ZONE, W.TTL, W.SENDERS = 30, 30, 600, 40, 3600, 200
local SIDES = { H = "Horde", A = "Alliance" }

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function now() return (_G.time or os.time)() end
local function on() return ns.Consent and ns.Consent.Get and ns.Consent.Get("wpvp") == true end
local function inInstance() local f = _G.IsInInstance; if type(f) ~= "function" then return false end local ok, i = pcall(f); return ok and i and true or false end
local function key(n) return (tostring(n or ""):lower():gsub("%-.*$", "")) end
local function clean(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|", ""):gsub("[%z\1-\31]", ""):gsub("^%s+", ""):gsub("%s+$", "")) end
function W.Clean(s) return clean(s) end

local feed, tally = {}, {} -- received (newest last) and who-was-there counts, this session only

---------------------------------------------------------------- wire body "1;<H|A>;<ts>;<zone>"
function W.Encode(side, zone, ts)
    zone = clean(zone):sub(1, W.MAX_ZONE)
    if not SIDES[side] or zone == "" then return nil end
    return string.format("1;%s;%.0f;%s", side, tonumber(ts) or now(), zone)
end
function W.Parse(body, t)
    if type(body) ~= "string" or #body > 100 then return nil, "bad" end
    local side, ts, zone = body:match("^1;(%a);(%d+);(.+)$")
    if not side or not SIDES[side] then return nil, "bad" end
    ts = tonumber(ts)
    if zone ~= clean(zone) or #zone > W.MAX_ZONE then return nil, "bad" end
    t = t or now()
    if ts > t + 300 then return nil, "future" end
    if t - ts > W.TTL then return nil, "old" end
    return { side = side, zone = zone, ts = ts }
end

-- "The Horde has captured Halaa!" -> "H", "Halaa" (a system line only; talk with a name in front never matches)
function W.ParseLine(msg)
    if type(msg) ~= "string" or secret(msg) then return nil end
    local who, rest = msg:match("^The (%a+) has %a+ (.-)[%.!]*$")
    local verb = msg:match("^The %a+ has (%a+) ")
    if not who or not ({ captured = 1, taken = 1, seized = 1, claimed = 1, conquered = 1 })[verb] then return nil end
    local side = who == "Horde" and "H" or who == "Alliance" and "A" or nil
    rest = clean(rest):gsub("^[Tt]he ", "")
    if not side or rest == "" then return nil end
    return side, rest
end

---------------------------------------------------------------- own record + send
local function mineData(make)
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then return nil end
    if type(c.wpvp) ~= "table" then if not make then return nil end c.wpvp = {} end
    return c.wpvp
end
function W.Mine() local d = mineData(false); return d or {} end
function W.Forget() if type(_G.TorporSimCharDB) == "table" then _G.TorporSimCharDB.wpvp = nil end end

local function add(who, side, zone, ts)
    local k = key(who)
    for i = #feed, 1, -1 do -- the same sender saying the same place again in the window is one capture
        local e = feed[i]
        if e.k == k and e.zone == zone and math.abs(ts - e.ts) <= W.WINDOW then return false end
    end
    feed[#feed + 1] = { who = (tostring(who):gsub("%-.*$", "")), k = k, side = side, zone = zone, ts = ts }
    while #feed > W.KEEP do table.remove(feed, 1) end
    local n = 0
    for _ in pairs(tally) do n = n + 1 end
    if not tally[k] and n >= W.SENDERS then return true end
    local r = tally[k] or { who = (tostring(who):gsub("%-.*$", "")), n = 0, last = 0 }
    r.n, r.last = r.n + 1, math.max(r.last, ts)
    tally[k] = r
    return true
end

local function me() local f = _G.UnitName; if type(f) ~= "function" then return "Me" end local ok, n = pcall(f, "player"); return ok and type(n) == "string" and not secret(n) and n or "Me" end

function W.OnEvent(event, msg)
    if not on() or inInstance() then return end -- quiet in instances; nothing without a Yes
    if not (event and event:find("^CHAT_MSG_BG_SYSTEM") or event == "RAID_BOSS_EMOTE") then return end
    local side, zone = W.ParseLine(msg)
    if not side then return end
    local t = now()
    local d = mineData(true)
    if not d then return end
    for _, e in ipairs(d) do if e.zone == zone and e.side == side and t - e.ts <= W.WINDOW then return end end
    d[#d + 1] = { side = side, zone = zone, ts = t }
    while #d > W.MINE do table.remove(d, 1) end
    add(me(), side, zone, t)
    local body = W.Encode(side, zone, t)
    if body and ns.Comm then pcall(ns.Comm.Send, "I", body) end
    if ns.Fire then ns.Fire("WORLDPVP") end
end

---------------------------------------------------------------- receive (Comm handler; Comm checks guild + consent)
function W.OnNote(sender, body)
    if not on() then return false, "consent" end
    local e, why = W.Parse(body)
    if not e then return false, why end
    if key(sender) == "" then return false, "sender" end
    if not add(sender, e.side, e.zone, e.ts) then return false, "dupe" end
    if ns.Fire then ns.Fire("WORLDPVP") end
    if not inInstance() and ns.Theme and ns.Theme.Notice then
        pcall(ns.Theme.Notice, (tostring(sender):gsub("%-.*$", "")), SIDES[e.side] .. " took " .. e.zone, ns.Theme.MEDIA .. "page_guild.tga")
    end
    return true
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.I = 1 end -- one frame
if ns.Comm then ns.Comm.Register("I", W.OnNote, "wpvp") end

-- consent withdrawn: the session feed, the tally and my own record go (like the death heat in Positions.lua)
local function scrub() if not on() then feed, tally = {}, {}; W.Forget() end end
W.Scrub = scrub
if ns.On then ns.On("CONSENT", scrub) end

-- newest first, at most n: { { who, side, zone, ts } }
function W.Recent(n)
    local out = {}
    if not on() then return out end
    local t = now()
    for i = #feed, 1, -1 do
        local e = feed[i]
        if t - e.ts <= W.TTL * 24 then out[#out + 1] = { who = e.who, side = e.side, zone = e.zone, ts = e.ts } end
        if #out >= (n or 10) then break end
    end
    return out
end
-- most captures first: { { who, n, last } }
function W.Leaderboard()
    local out = {}
    if not on() then return out end
    for _, r in pairs(tally) do out[#out + 1] = { who = r.who, n = r.n, last = r.last } end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end if a.last ~= b.last then return a.last > b.last end return a.who < b.who end)
    return out
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "CHAT_MSG_BG_SYSTEM_ALLIANCE", "CHAT_MSG_BG_SYSTEM_HORDE", "CHAT_MSG_BG_SYSTEM_NEUTRAL" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, m) W.OnEvent(e, m) end)
        W.frame = f
    end)
end

---------------------------------------------------------------- John tools (F300): read-only
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("wpvp.recent", { kind = "read", desc = "Recent world-PvP zone captures the guild reported (side, place, who saw it); empty unless shared captures are on",
        returns = "{ { who, side, zone, ts } }", args = { n = { type = "number", min = 1, max = 30 } },
        run = function(a) return W.Recent(a and a.n or 10) end })
    Tools.Register("wpvp.leaderboard", { kind = "read", desc = "Who in the guild was at the most world-PvP captures this session",
        returns = "{ { who, n, last } }", run = function() return W.Leaderboard() end })
end
return W
