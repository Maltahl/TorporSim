-- TorporSim F051: layer hint (same layer / you changed layer) and ask-a-guildmate buttons (layer invite, summon, portal).
-- Spec: wow-forever-cleanroom/specs/world-buff-layer-timers.md §4.10-14. Best effort: creature GUID field 5 labels a creature's spawn
-- context, so the first accepted sample after a reset is pinned and later different values are ignored (not evidence of a move).
-- SHARD_TRANSFER is the only proof of a change. Session only, never saved. Receivers show "same layer" only when both keys are equal,
-- fresh (10 min) and from the same zone; never "different layer".
-- Guild beacon: Comm kind "E" (consent "position", like the map dots), "1;<key>;<map id>;<sampled-at unix s>". Kind "E" and not "L"
-- because Comm.lua:381 already registers "L" for F226 Tracker.OnLeaderMsg on the party lane; a second "L" registration silently
-- replaced that handler and every pull packet then died on the lane check (drop("lane")). A separate kind keeps 4.19 clients'
-- strict P and C parsers working (they drop unknown kinds). Ask buttons only open the whisper edit box: the player sends.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = { TTL = 600, VOTES = 5, BEACON = 120, MIN_GAP = 15, CHANGED_GAP = 10, peers = {} }
ns.Layer = L
L.STALE = { ZONE_CHANGED_NEW_AREA = 5, SHARD_TRANSFER = 10, GROUP_JOINED = 2, GROUP_LEFT = 2 }
L.CHANGED = "you changed layer (the server moved you)"
L.SAME = "same layer"
L.TEXT = { -- whisper texts; the player can edit them before pressing Enter
    layer = "Hi! Could you invite me to your group so I can join your layer? (TorporSim)",
    summon = "Hi! Could you summon me%s? I can help click. (TorporSim)",
    portal = "Hi! Could you make me a portal? (TorporSim)",
}
L.CLASS = { summon = { "WARLOCK", 20 }, portal = { "MAGE", 40 } }

local function wall() return (_G.time or os.time)() end
local function clock() local f = _G.GetTime; return type(f) == "function" and f() or 0 end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4] end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function who(n) return ((ns.FullName and ns.FullName(n)) or tostring(n or "")):lower() end
local function playerMap() local M = _G.C_Map; local m = M and pc(M.GetBestMapForUnit, "player"); return type(m) == "number" and m or nil end

L.state = { votes = {}, n = 0, staleUntil = 0 }

---------------------------------------------------------------- sampling
-- creature GUID -> field 5 as a string | nil
function L.ParseGUID(g)
    if type(g) ~= "string" or secret(g) then return nil end
    local kind, _, _, _, f5, _, spawn = g:match("^(%a+)%-(%w+)%-(%w+)%-(%w+)%-(%w+)%-(%w+)%-(%w+)$")
    if (kind ~= "Creature" and kind ~= "Vehicle") or f5 == "0" or not spawn:find("^%x+$") then return nil end
    return f5
end

function L.Sample(unit)
    local s = L.state
    if clock() < s.staleUntil then return end
    if not pc(_G.UnitExists, unit) or pc(_G.UnitIsPlayer, unit) then return end
    local ok, ctl = pcall(_G.UnitPlayerControlled or error, unit)
    if not ok or secret(ctl) or ctl then return end
    local guid = pc(_G.UnitGUID, unit)
    local key = L.ParseGUID(guid)
    local zone = playerMap()
    if not key or not zone then return end
    local um = _G.C_Map and pc(_G.C_Map.GetBestMapForUnit, unit)
    if type(um) == "number" and um ~= zone then return end -- nil is normal on Forever
    if not s.key or s.zone ~= zone then
        s.key, s.zone, s.at, s.votes, s.n = key, zone, wall(), { [guid] = true }, 1
        L.Beacon()
    elseif key == s.key then
        s.at = wall()
        if not s.votes[guid] and s.n < L.VOTES then s.votes[guid], s.n = true, s.n + 1 end
    end
end

local function reread() L.Sample("target"); L.Sample("mouseover") end

-- zone / shard / group events: clear, stay stale a while, then re-read (the target may not change, so no event would fire)
function L.OnEvent(ev, unit)
    if ev == "PLAYER_TARGET_CHANGED" then return L.Sample("target") end
    if ev == "UPDATE_MOUSEOVER_UNIT" then return L.Sample("mouseover") end
    if ev == "NAME_PLATE_UNIT_ADDED" then return L.Sample(unit) end
    local stale = L.STALE[ev]
    if not stale then return end
    local s, t = L.state, clock()
    s.key, s.zone, s.at, s.votes, s.n, s.staleUntil = nil, nil, nil, {}, 0, t + stale
    if ev == "SHARD_TRANSFER" then
        if not s.lastShardAt or t - s.lastShardAt > L.CHANGED_GAP then say(L.CHANGED) end
        s.lastShardAt = t
    end
    local A = _G.C_Timer and _G.C_Timer.After
    if A then A(stale + 0.5, reread); A(stale + 2, reread) end
end

-- my key while it is fresh and from the zone I am in -> key, zone | nil
function L.Fresh()
    local s = L.state
    if s.key and s.at and wall() - s.at <= L.TTL and s.zone == playerMap() then return s.key, s.zone end
end

---------------------------------------------------------------- guild beacon (kind E)
function L.Encode(key, zone, at) return string.format("1;%s;%.0f;%.0f", key, zone, at) end
function L.Parse(body, now)
    if type(body) ~= "string" or #body > 60 then return nil, "format" end
    local key, zone, at = body:match("^1;(%w+);(%d+);(%d+)$")
    if not key or #key > 12 or #zone > 6 then return nil, "format" end
    at, now = tonumber(at), now or wall()
    if at > now + 300 or now - at > L.TTL then return nil, "time" end
    return { key = key, zone = tonumber(zone), at = at }
end
function L.OnMessage(sender, body)
    local e, why = L.Parse(body)
    if not e then return false, why end
    L.peers[who(sender)] = e
    return true
end

local sent -- { key, zone, t }
function L.Beacon()
    if not (ns.Comm and ns.Consent and ns.Consent.Get("position")) then return false end
    local key, zone = L.Fresh()
    if not key then return false end
    local t = clock()
    if sent and t - sent.t < L.MIN_GAP then return false end
    if sent and sent.key == key and sent.zone == zone and t - sent.t < L.BEACON then return false end
    if not ns.Comm.Send("E", L.Encode(key, zone, L.state.at)) then return false end
    sent = { key = key, zone = zone, t = t }
    return true
end

-- true only when the peer's key equals mine, both fresh, same zone. Unequal keys are not evidence: nil, never "different".
function L.Same(sender, now)
    local e, key, zone = L.peers[who(sender)], L.Fresh()
    now = now or wall()
    if e and key and e.key == key and e.zone == zone and now - e.at <= L.TTL then return true end
end
function L.Label(sender) return L.Same(sender) and L.SAME or "" end

---------------------------------------------------------------- ask buttons (whisper edit box only)
-- an online guildmate of that class and level, someone already in `zone` first
function L.Pick(what, zone)
    local c, info = L.CLASS[what], _G.GetGuildRosterInfo
    local n = tonumber(pc(_G.GetNumGuildMembers)) or 0
    if not c or type(info) ~= "function" then return nil end
    local me, any = who(pc(_G.UnitName, "player")), nil
    for i = 1, math.min(n, 1000) do
        local ok, name, _, _, lv, _, z, _, _, online, _, cls = pcall(info, i)
        if ok and type(name) == "string" and online and cls == c[1] and (tonumber(lv) or 0) >= c[2] and who(name):gsub("%-.*$", "") ~= me then
            if zone and z == zone then return name end
            any = any or name
        end
    end
    return any
end

-- what: "layer" (needs name), "summon" (zone optional), "portal" -> the whispered name | nil
function L.Ask(what, name, zone)
    if what ~= "layer" then name = L.Pick(what, zone) end
    if type(name) ~= "string" or name == "" or not L.TEXT[what] then
        say(what == "layer" and "no one to ask" or ("no guild " .. (what == "summon" and "warlock" or "mage") .. " online"))
        return nil
    end
    local text = what == "summon" and L.TEXT.summon:format(zone and zone ~= "" and (" to " .. zone) or "") or L.TEXT[what]
    local open = (_G.ChatFrameUtil and _G.ChatFrameUtil.OpenChat) or _G.ChatFrame_OpenChat
    if not pc(function() open("/w " .. name .. " " .. text); return true end) then return nil end
    return name
end

---------------------------------------------------------------- John tools (F300)
function L.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["layer.status"] then return end
    TL.Register("layer.status", { kind = "read", desc = "Layer hint: is my layer known, did the server move me lately, which guildmates are on my layer (hint only)",
        returns = "{ known, changedAgo (s) | nil, same = { names } }",
        run = function()
            local same = {}
            for k in pairs(L.peers) do if L.Same(k) and #same < 8 then same[#same + 1] = k:sub(1, 30) end end
            table.sort(same)
            local s = L.state
            return { known = L.Fresh() ~= nil, changedAgo = s.lastShardAt and math.floor(clock() - s.lastShardAt) or nil, same = same }
        end })
    TL.Register("layer.ask", { kind = "action", desc = "Open a whisper (the player presses Enter) asking a guildmate for a layer invite, a summon or a portal",
        args = { what = { type = "enum", values = { "layer", "summon", "portal" }, req = true }, name = { type = "string", max = 40 }, zone = { type = "string", max = 40 } },
        returns = "the name whispered | nil", run = function(a) return L.Ask(a.what, a.name, a.zone) end })
end
L.RegisterTools()

---------------------------------------------------------------- wiring
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.E = 1 end
if ns.Comm and ns.Comm.Register then ns.Comm.Register("E", L.OnMessage, "position") end
if _G.CreateFrame and not L.frame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED", "ZONE_CHANGED_NEW_AREA",
            "SHARD_TRANSFER", "GROUP_JOINED", "GROUP_LEFT", "PLAYER_ENTERING_WORLD" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, ev, a1)
            if ev == "PLAYER_ENTERING_WORLD" then pcall(L.RegisterTools); ev = "ZONE_CHANGED_NEW_AREA" end
            pcall(L.OnEvent, ev, a1)
        end)
        L.frame = f
    end)
end
return L
