-- TorporSim: proximity voice, the position lane (F302). The mixer that turns volumes up and down is F303 (also here, later); this part
-- only tells guildmates roughly where I am and learns where they are. Kind V over the guild addon channel (Comm.lua):
--   tier g  guild presence beacon, slow (20-45 s, stretched so the whole guild stays near 6 msg/s)
--   tier w  WHISPER beacon to the (at most 6) nearest guildmates, when I drift more than 2.5 yd or every 4 s moving / 8 s idle
--   tier c  crowd beacon over GUILD, rate capped, when more than 6 are near (back to whispers at 4 or fewer)
--   tier l  leave: sent once when UnitPosition is nil (instances), when the feature goes off, and nothing more follows
-- Body: 1;x;y;instance;GUID;tags;vx;vy;tier. tags are Layer.lua (F051) keys as "zone:key", up to 3, "-" for none.
-- Rules: opt-in (consent "voice", off by default); nothing sent in combat, chat lockdown, instances or a Governor quiet spell (one fresh
-- beacon goes at once when the lockdown ends); the GUID in a beacon must be the roster GUID of the authenticated sender and one sender
-- speaks for one GUID; coordinates are range checked; at most MAX_PEERS peers; whispers use a token bucket. Positions live in memory only,
-- are never saved and never go to the site or the server. Group members are read locally with UnitPosition (V.GroupPosition).
-- Stale peers: extrapolated with their speed for 2 s at most, then frozen (the mixer keeps the volume), gone after 60 s of silence.
-- F303 (mixer part, below): the 0.25 s volume mixer, pin / mute, baselines, guild stream join, push-to-talk.
-- Spec: torpor-specs/specs/proximity-voice.md, F302 + F303. Clean-room: the numbers are our own picks, nothing is copied from another addon.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local V = ns.Voice or {}
ns.Voice = V

V.NEAR, V.FAR = 8, 35                 -- yards: full volume inside NEAR, silence beyond FAR (the mixer, F303)
V.WHISPER_RANGE = V.FAR * 2.5         -- peers inside this get direct whispers
V.MAX_WHISPER = 6
V.CROWD_ON, V.CROWD_OFF = 6, 4        -- more than 6 near: crowd mode; 4 or fewer: back
V.EXTRAP, V.DROP = 2, 60
V.GUILD_MIN, V.GUILD_MAX, V.GUILD_BUDGET = 20, 45, 6 -- seconds, seconds, msg/s the whole guild may spend on presence
V.DRIFT, V.MOVE_EVERY, V.IDLE_EVERY, V.CROWD_EVERY = 2.5, 4, 8, 3
V.MAX_PEERS = 300
V.BURST, V.RATE = 10, 6               -- whisper token bucket (per prefix)
V.MAX_TAGS = 3
V.TICK = 1
V.MAXV, V.TELEPORT = 45, 60          -- yd/s: speeds are clamped to MAXV; above TELEPORT the jump is no speed
local LIMIT = 1e6                     -- |coordinate| and |speed| bounds, yards

local peers, byGuid, claimed, seen = {}, {}, {}, {} -- key -> peer; guid -> key; key -> guid; guid -> true (heard from this session)
local st = { tier = "w", lastGuild = nil, sentAny = false, left = false, locked = false, force = false, last = nil, vx = 0, vy = 0, whisper = {}, tokens = nil, tokenAt = nil }
V.state = st

local function clock() local f = _G.GetTime; return type(f) == "function" and f() or os.clock() end
local function pc(f, ...) if type(f) ~= "function" then return end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function key(n) return (tostring(n or ""):lower():gsub("%-.*$", "")) end -- the short name: the same member on GUILD and WHISPER, with or without a realm
local function on() return ns.Consent and ns.Consent.Get("voice") and true or false end
-- F303: sends and receives only while I am in the Torpor Voice stream (V.InStream, below)
V.StreamOK = function() return V.InStream() end
local function active() return on() and V.StreamOK() ~= false end

---------------------------------------------------------------- wire format
local TIERS = { g = true, w = true, c = true, l = true }
local function num(s, lim) local n = tonumber(s); if n and n == n and math.abs(n) <= lim then return n end end
function V.Encode(e)
    local tags = (e.tags and #e.tags > 0) and table.concat(e.tags, ",", 1, math.min(#e.tags, V.MAX_TAGS)) or "-"
    return string.format("1;%.1f;%.1f;%d;%s;%s;%.1f;%.1f;%s", e.x, e.y, e.inst, e.guid, tags, e.vx or 0, e.vy or 0, e.tier or "g")
end
-- -> { x, y, inst, guid, tags, vx, vy, tier } | nil, reason
function V.Parse(body)
    if type(body) ~= "string" or #body > 200 then return nil, "format" end
    local x, y, inst, g, tags, vx, vy, tier = body:match("^1;(%-?[%d%.]+);(%-?[%d%.]+);(%d+);([%w%-]+);([%w:,%-]+);(%-?[%d%.]+);(%-?[%d%.]+);(%a)$")
    if not x then return nil, "format" end
    x, y, vx, vy, inst = num(x, LIMIT), num(y, LIMIT), num(vx, 100), num(vy, 100), num(inst, 1e6)
    if not (x and y and vx and vy and inst) or not TIERS[tier] or not g:find("^Player%-%d+%-%x+$") then return nil, "range" end
    local list = {}
    if tags ~= "-" then
        for tg in tags:gmatch("[^,]+") do
            if not tg:find("^%d+:%d+$") or #list >= V.MAX_TAGS then return nil, "tags" end
            list[#list + 1] = tg
        end
        if #list == 0 then return nil, "tags" end
    end
    return { x = x, y = y, inst = inst, guid = g, tags = list, vx = vx, vy = vy, tier = tier }
end

---------------------------------------------------------------- me
-- UnitPosition: y, x, z, instance map id (nil in instances). Only distances matter, so the axis order is irrelevant as long as it is the same everywhere.
local function inInstance() local ok, i = pcall(_G.IsInInstance or function() return false end); return ok and i and true or false end
local function myPos()
    if inInstance() then return nil end -- no position is ever sent from an instance, whatever UnitPosition says
    local x, y, _, inst = pc(_G.UnitPosition, "player")
    if type(x) == "number" and type(y) == "number" and type(inst) == "number" and not secret(x) and not secret(y) and not secret(inst) then return x, y, inst end
end
local function myGuid() local g = pc(_G.UnitGUID, "player"); if type(g) == "string" and not secret(g) and g:find("^Player%-") then return g end end
local function myTags()
    local L = ns.Layer
    if not (L and L.Fresh) then return {} end
    local k, zone = L.Fresh()
    if k and zone then return { tostring(zone) .. ":" .. tostring(k) } end
    return {}
end
-- the current sample with my speed (from the last one) -> table | nil when UnitPosition gives nothing
function V.Me(now)
    now = now or clock()
    local x, y, inst = myPos()
    if not x then return nil end
    local l = st.last
    if l and l.inst == inst and now > l.t then
        local dt = now - l.t
        local vx, vy = (x - l.x) / dt, (y - l.y) / dt
        if math.abs(vx) > V.TELEPORT or math.abs(vy) > V.TELEPORT then vx, vy = 0, 0 -- a jump (teleport, boat hop), not a speed
        else vx, vy = math.max(-V.MAXV, math.min(V.MAXV, vx)), math.max(-V.MAXV, math.min(V.MAXV, vy)) end
        st.vx, st.vy = vx, vy
    elseif not l or l.inst ~= inst then st.vx, st.vy = 0, 0 end
    if not l or now > l.t then st.last = { x = x, y = y, inst = inst, t = now } end
    return { x = x, y = y, inst = inst, guid = myGuid(), tags = myTags(), vx = st.vx, vy = st.vy, tier = st.tier == "c" and "c" or "g" }
end

---------------------------------------------------------------- peers
local function count() local n = 0; for _ in pairs(peers) do n = n + 1 end; return n end
function V.Forget(name)
    local k = key(name)
    local p = peers[k]
    if p then byGuid[p.guid] = nil; claimed[k] = nil; peers[k] = nil; seen[p.guid] = nil end
end
function V.Prune(now)
    now = now or clock()
    for k, p in pairs(peers) do if now - p.at > V.DROP then local g = p.guid; V.Forget(p.name); seen[g] = true end end -- silent 60 s: still "heard from once"
end
function V.Reset() peers, byGuid, claimed, seen = {}, {}, {}, {} end

-- Comm handler (kind V, GUILD or WHISPER from a guildmate). guid: the roster GUID Comm gave for the authenticated sender
function V.OnMessage(sender, body, _, guid)
    if not active() then return false, "off" end
    local e, why = V.Parse(body)
    if not e then return false, why end
    local k = key(sender)
    if type(guid) ~= "string" or guid == "" then return false, "unbound" end -- no roster GUID for this sender: nothing to bind to
    if e.guid ~= guid then return false, "guid" end
    if claimed[k] and claimed[k] ~= e.guid then return false, "claim" end -- one sender, one GUID
    if byGuid[e.guid] and byGuid[e.guid] ~= k then return false, "claim" end
    if e.tier == "l" then V.Forget(sender); return true end
    local now = clock()
    if not peers[k] then
        if count() >= V.MAX_PEERS then V.Prune(now) end
        if count() >= V.MAX_PEERS then return false, "peers" end
    end
    peers[k] = { name = sender, guid = e.guid, x = e.x, y = e.y, inst = e.inst, vx = e.vx, vy = e.vy, tags = e.tags, tier = e.tier, at = now }
    claimed[k], byGuid[e.guid], seen[e.guid] = e.guid, k, true
    return true
end

-- position now: live (extrapolated, 2 s at most), frozen (held at the 2 s point until 60 s), or nil (gone)
local function estimate(p, now)
    local age = now - p.at
    if age > V.DROP then return nil end
    local t = math.min(math.max(age, 0), V.EXTRAP)
    return { name = p.name, guid = p.guid, x = p.x + p.vx * t, y = p.y + p.vy * t, inst = p.inst, tags = p.tags, age = age, state = age <= V.EXTRAP and "live" or "frozen" }
end
local function dist(ax, ay, bx, by) local dx, dy = ax - bx, ay - by; return math.sqrt(dx * dx + dy * dy) end
-- every known peer as an estimate (with .dist when I have a position), nearest first
function V.Peers(now)
    now = now or clock()
    local mx, my, minst = myPos()
    local out = {}
    for _, p in pairs(peers) do
        local e = estimate(p, now)
        if e then
            if mx and e.inst == minst then e.dist = dist(e.x, e.y, mx, my) end
            out[#out + 1] = e
        end
    end
    table.sort(out, function(a, b) if (a.dist or 1e9) ~= (b.dist or 1e9) then return (a.dist or 1e9) < (b.dist or 1e9) end return a.name < b.name end)
    return out
end
-- peers on my map instance within whisper range, nearest first
function V.Near(now)
    local out = {}
    for _, e in ipairs(V.Peers(now)) do if e.dist and e.dist <= V.WHISPER_RANGE then out[#out + 1] = e end end
    return out
end
function V.Tier() return st.tier end

-- "same" | "other" | nil. Other only when the peer named a key for the very zone I have a key for and it differs: another zone's key, or
-- no key, is no evidence (F051: unequal keys alone are not proof), so unknown stays audible.
function V.Layer(name)
    local p = peers[key(name)]
    local mine = myTags()[1]
    if not (p and mine and #p.tags > 0) then return nil end
    local zone = mine:match("^(%d+):")
    local sawZone = false
    for _, tg in ipairs(p.tags) do
        if tg == mine then return "same" end
        if tg:match("^(%d+):") == zone then sawZone = true end
    end
    return sawZone and "other" or nil
end

-- the party / raid unit of a member (by GUID, else by name) -> "party2" | nil
local function groupUnit(name, guid)
    if not pc(_G.IsInGroup) then return nil end
    local raid = pc(_G.IsInRaid) and true or false
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    local want = key(name)
    for i = 1, raid and math.min(n, 40) or math.min(n, 5) do
        local u = (raid and "raid" or "party") .. i
        local g = guid and pc(_G.UnitGUID, u)
        if guid and type(g) == "string" and not secret(g) and g == guid then return u end
        local nm, realm = pc(_G.UnitFullName, u)
        if type(nm) == "string" and nm ~= "" and not secret(nm) then
            local full = key(nm) .. ((type(realm) == "string" and realm ~= "") and ("-" .. key(realm)) or "")
            if want == full or want == key(nm) then return u end
        end
    end
end
-- group members never need a beacon: UnitPosition on their unit (free, cannot be spoofed) -> x, y, instance | nil
function V.GroupPosition(name, guid)
    local u = groupUnit(name, guid)
    if not u then return nil end
    local x, y, _, inst = pc(_G.UnitPosition, u)
    if type(x) == "number" and type(y) == "number" and not secret(x) and not secret(y) then return x, y, inst end
end

---------------------------------------------------------------- sending
function V.GuildInterval(n) return math.max(V.GUILD_MIN, math.min(V.GUILD_MAX, (tonumber(n) or 0) / V.GUILD_BUDGET)) end
local function take(now)
    st.tokens = st.tokens or V.BURST
    if st.tokenAt then st.tokens = math.min(V.BURST, st.tokens + (now - st.tokenAt) * V.RATE) end
    st.tokenAt = now
    if st.tokens < 1 then return false end
    st.tokens = st.tokens - 1
    return true
end
local function sendGuild(me, tier, now, prio)
    if not (ns.Comm and ns.Comm.Send) then return false end
    me.tier = tier
    if not ns.Comm.Send("V", V.Encode(me), { prio = prio or "BULK", maxAge = 10 }) then return false end
    st.lastGuild, st.sentAny = now, true
    return true
end
local function sendWhisper(me, to, now)
    if not take(now) then return false end
    me.tier = "w"
    if not (ns.Comm and ns.Comm.SendTo and ns.Comm.SendTo("V", V.Encode(me), to)) then st.tokens = st.tokens + 1; return false end -- refused: refund
    st.sentAny = true
    return true
end
-- the leave beacon: once, and the lane goes quiet. Callable while consent is still on (before the toggle flips)
function V.Leave()
    if not st.sentAny or st.left then return false end
    local g = myGuid()
    if not g then return false end
    local x, y, inst = st.last and st.last.x or 0, st.last and st.last.y or 0, st.last and st.last.inst or 0
    if not ns.Comm.Send("V", V.Encode({ x = x, y = y, inst = inst, guid = g, tags = {}, tier = "l" }), { prio = "NORMAL", maxAge = 30 }) then return false end
    st.left, st.sentAny, st.whisper = true, false, {}
    return true
end
function V.Refresh() st.force = true end

-- one scheduler step; returns the number of beacons handed to Comm. `now` is a clock for tests
function V.Tick(now)
    now = now or clock()
    if not active() then st.left, st.whisper, st.lastGuild, st.last = false, {}, nil, nil; V.Reset(); return 0 end
    V.Prune(now)
    local me = V.Me(now)
    if not me then V.Leave(); return 0 end -- no position (instance): one leave beacon, then nothing
    if st.left then st.left, st.force = false, true end
    if not me.guid then return 0 end
    if ns.Comm.Lockdown and ns.Comm.Lockdown() then st.locked = true; return 0 end
    if st.locked then st.locked, st.force = false, true end -- the lockdown ended: one fresh beacon at once
    local near = V.Near(now)
    if st.tier == "c" then if #near <= V.CROWD_OFF then st.tier = "w" end
    elseif #near > V.CROWD_ON then st.tier = "c" end
    local sent, force = 0, st.force
    st.force = false
    if st.tier == "c" then
        if force or not st.lastGuild or now - st.lastGuild >= V.CROWD_EVERY then if sendGuild(me, "c", now) then sent = sent + 1 end end
        return sent
    end
    local every = V.GuildInterval(count() + 1)
    if force or not st.lastGuild or now - st.lastGuild >= every then if sendGuild(me, "g", now) then sent = sent + 1 end end
    local moving = math.abs(me.vx) + math.abs(me.vy) > 0.1
    local live = {}
    for i = 1, math.min(#near, V.MAX_WHISPER) do
        local e = near[i]
        local k = key(e.name)
        live[k] = true
        local w = st.whisper[k]
        if force or not w or dist(w.x, w.y, me.x, me.y) > V.DRIFT or now - w.t >= (moving and V.MOVE_EVERY or V.IDLE_EVERY) then
            if sendWhisper(me, e.name, now) then st.whisper[k] = { x = me.x, y = me.y, t = now }; sent = sent + 1 end
        end
    end
    for k in pairs(st.whisper) do if not live[k] then st.whisper[k] = nil end end
    return sent
end

---------------------------------------------------------------- mixer (F303)
-- Every 0.25 s each guild-stream member's volume is set on MY client only (C_VoiceChat.SetMemberVolume, 0-100) from the distance between us:
-- full inside NEAR, a cosine fade to the floor at FAR, the floor beyond. Nothing is routed, recorded or sent anywhere. Rules, in order:
-- mute -> 0; pin -> 100; group member -> 100 (inside instances always); in an instance everyone else -> 0; my position unknown -> hold;
-- known peer on another map or confirmed other layer -> 0; known peer -> distance; never heard from -> "unknown" option (mute by default).
-- Each member's volume from before we first touched it (the baseline) is kept in TorporSimDB.voice.base and put back on disable, on leaving the
-- stream, at logout and, after a crash, at the next voice login. Nobody's speech is read, no one is logged as speaking.
V.STREAM = "Torpor Voice"
V.MIX_TICK, V.DEADBAND = 0.25, 3
local DEFAULTS = { unknown = "mute", layers = true, party = true, floor = 0, autojoin = false, ptt = true }
local function vdb(create)
    if type(_G.TorporSimDB) ~= "table" then if not create then return nil end; _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.voice) ~= "table" then if not create then return nil end; d.voice = {} end
    for _, k in ipairs({ "base", "pin", "mute", "opt" }) do if type(d.voice[k]) ~= "table" then if not create then return nil end; d.voice[k] = {} end end -- partial table: nil, or repaired when creating
    return d.voice
end
function V.Opt(k)
    local d = vdb(); local v = d and d.opt[k]
    local def = DEFAULTS[k]
    if v == nil then return def end
    if def ~= nil and type(v) ~= type(def) then return def end
    if k == "unknown" and v ~= "mute" and v ~= "full" then return def end
    return v
end
function V.SetOpt(k, v)
    if DEFAULTS[k] == nil and k ~= "near" and k ~= "far" then return false end
    if k == "unknown" then if v ~= "mute" and v ~= "full" then return false end
    elseif type(DEFAULTS[k]) == "boolean" and type(v) ~= "boolean" then return false end
    if k == "near" or k == "far" then
        v = tonumber(v)
        local n, f = k == "near" and v or V.NEAR, k == "far" and v or V.FAR
        if not (n and f and n >= 1 and f > n and f <= 200) then return false end
        V.NEAR, V.FAR, V.WHISPER_RANGE = n, f, f * 2.5
    elseif k == "floor" then v = tonumber(v); if not (v and v >= 0 and v <= 100) then return false end end
    vdb(true).opt[k] = v
    return true
end
function V.LoadOpts() local d = vdb(); if d then local n, f = tonumber(d.opt.near), tonumber(d.opt.far); if n and f and n >= 1 and f > n then V.NEAR, V.FAR, V.WHISPER_RANGE = n, f, f * 2.5 end end end

-- distance (yd) -> 0-100: full to NEAR, cosine fade, floor from FAR on
function V.Volume(d, near, far, floor)
    near, far = near or V.NEAR, far or V.FAR
    floor = floor or V.Opt("floor") or 0
    if d <= near then return 100 end
    if d >= far then return floor end
    return math.floor(floor + (100 - floor) * (0.5 + 0.5 * math.cos(math.pi * (d - near) / (far - near))) + 0.5)
end

-- pin / mute (per player, saved): one wins, the one set last
V.PM_CAP, V.KEY_MAX = 200, 60
local function pkey(n) return key(n):sub(1, V.KEY_MAX) end
local function unorder(d, which, name)
    local o = d[which .. "Ord"]
    if type(o) ~= "table" then return end
    for i = #o, 1, -1 do if o[i] == name then table.remove(o, i) end end
end
local function pm(which, other, name, on)
    name = pkey(name)
    if name == "" then return false end
    local d = vdb(true)
    unorder(d, which, name)
    d[which][name] = on and true or nil
    if on then
        d[other][name] = nil; unorder(d, other, name)
        local o = d[which .. "Ord"]
        if type(o) ~= "table" then o = {}; d[which .. "Ord"] = o end
        o[#o + 1] = name
        local n = 0; for _ in pairs(d[which]) do n = n + 1 end
        while n > V.PM_CAP do -- over the cap: the oldest goes (names with no order entry first)
            local drop
            local inOrd = {}; for _, x in ipairs(o) do inOrd[x] = true end
            for k in pairs(d[which]) do if not inOrd[k] then drop = k; break end end -- an entry the order list never saw goes first
            if drop == nil then drop = table.remove(o, 1) end
            if drop ~= nil and d[which][drop] ~= nil then d[which][drop] = nil; n = n - 1 end
        end
    end
    return true
end
function V.Pin(name, on) return pm("pin", "mute", name, on ~= false) end
function V.Mute(name, on) return pm("mute", "pin", name, on ~= false) end
function V.IsPinned(name) local d = vdb(); return d ~= nil and d.pin[pkey(name)] == true end
function V.IsMuted(name) local d = vdb(); return d ~= nil and d.mute[pkey(name)] == true end

-- the guild stream and whether I am in it
function V.Stream()
    local C = _G.C_Club
    if type(C) ~= "table" then return nil end
    local club = pc(C.GetGuildClubId)
    if not club then return nil end
    for _, s in ipairs(pc(C.GetStreams, club) or {}) do
        if type(s) == "table" and s.streamId and s.name == V.STREAM then return { club = club, id = s.streamId, name = s.name } end
    end
end
local inAt, inVal
function V.InStream(now)
    now = now or clock()
    if inAt and now >= inAt and now - inAt < 0.2 then return inVal end
    local VC, st = _G.C_VoiceChat, V.Stream()
    local ch = type(VC) == "table" and st and pc(VC.GetChannelForCommunityStream, st.club, st.id)
    local act = ch and pc(VC.GetActiveChannelID)
    inVal = (type(ch) == "table" and ch.channelID ~= nil and act == ch.channelID) and true or false
    inAt = now
    return inVal
end
-- join: needs the player's click (hardware event) when the game insists; called from a button. -> true | false, why
function V.Join()
    if not on() then return false, "off" end
    local VC = _G.C_VoiceChat
    if type(VC) ~= "table" then return false, "no voice" end
    local st = V.Stream()
    if not st then return false, "no stream" end
    V.ApplyPTT() -- never open mic in the channel: the mode is set before it is activated
    if pc(VC.IsLoggedIn) == false and VC.Login then pc(VC.Login) end
    local ch = pc(VC.GetChannelForCommunityStream, st.club, st.id)
    local ok
    if type(ch) == "table" and ch.channelID then ok = pcall(VC.ActivateChannel, ch.channelID)
    else ok = pcall(VC.RequestJoinAndActivateCommunityStreamChannel, st.club, st.id) end
    inAt = nil
    return ok and true or false, not ok and "refused" or nil
end
-- officers make the stream (C_Club.CreateStream has restrictions) in Blizzard's own guild UI
function V.OpenCommunities()
    local f = _G.ToggleCommunitiesFrame
    if type(f) ~= "function" then return false end
    return pcall(f) and true or false
end

-- baselines
local lastSet = {}
local function loc(guid) local PL = _G.PlayerLocation; if type(PL) == "table" and PL.CreateFromGUID then local ok, l = pcall(PL.CreateFromGUID, PL, guid); if ok then return l end end end
local restored = {} -- guids the last RestoreAll put back
function V.RestoreAll()
    local d = vdb()
    restored = {}
    if not d or next(d.base) == nil then lastSet = {}; return 0 end
    local VC, n = _G.C_VoiceChat, 0
    for g, v in pairs(d.base) do
        local l = loc(g)
        if l and type(VC) == "table" and pcall(VC.SetMemberVolume, l, v) then d.base[g] = nil; restored[g] = true; n = n + 1 end -- kept when the game refused: tried again at the next login
    end
    lastSet = {}
    return n
end
function V.OnLogout() return V.RestoreAll() end
-- also the crash case: baselines still on disk from the dead session are put back. Members with no stored baseline are left alone: their
-- volume may be one the player set in Blizzard's UI, and a blind reset to 100 would overwrite it (and ignore on())
function V.OnVoiceLogin()
    return V.RestoreAll()
end
local function apply(guid, t)
    local VC = _G.C_VoiceChat
    local l = loc(guid)
    if not l then return end
    local last = lastSet[guid]
    if last == t or (last and math.abs(t - last) <= V.DEADBAND and t ~= 0 and t ~= 100) then return end
    local d = vdb(true)
    if d.base[guid] == nil then
        local b = pc(VC.GetMemberVolume, l)
        if type(b) ~= "number" then return end -- no baseline: never change what cannot be put back
        d.base[guid] = b
    end
    if pcall(VC.SetMemberVolume, l, t) then lastSet[guid] = t end
end

-- push-to-talk: once, when the player opted in; never open mic, never again after the player changed it
function V.OnChannelActivated() if not on() or not V.InStream() then return end return V.ApplyPTT() end -- the mode may have been unreadable at Join: tried again
function V.ApplyPTT()
    if not V.Opt("ptt") then return end
    local d = vdb(true)
    if d.pttDone then return end
    local VC, E = _G.C_VoiceChat, _G.Enum
    local ptt = E and E.CommunicationMode and E.CommunicationMode.PushToTalk
    if ptt == nil or type(VC) ~= "table" then return end
    local cur = pc(VC.GetCommunicationMode)
    if cur == nil then return end
    d.pttDone = true
    if cur ~= ptt then pc(VC.SetCommunicationMode, ptt) end
end

-- what a member's volume should be (0-100), or nil to leave it as it is. c = { mx, my, minst, instance, est = guid -> estimate }
local function target(name, guid, c)
    if V.IsMuted(name) then return 0 end
    if V.IsPinned(name) then return 100 end
    local u = groupUnit(name, guid)
    if u then
        if c.instance or V.Opt("party") then return 100 end
        local x, y, inst = V.GroupPosition(name, guid) -- secret-safe
        if x and c.mx and inst == c.minst then return V.Volume(dist(x, y, c.mx, c.my)) end
    end
    if c.instance then return 0 end
    if not c.mx then return nil end
    local e = c.est[guid]
    if e then
        if e.inst ~= c.minst then return 0 end
        if V.Opt("layers") and V.Layer(e.name) == "other" then return 0 end
        return V.Volume(e.dist)
    end
    if seen[guid] then return V.Opt("floor") end -- heard from once, silent for 60 s: the floor
    return V.Opt("unknown") == "full" and 100 or 0 -- unknown = mute is silence, whatever the floor
end

-- one mixer step; returns the number of volumes written. `now` is a clock for tests
function V.MixTick(now)
    now = now or clock()
    local VC = _G.C_VoiceChat
    if not on() then V.RestoreAll(); return 0 end
    if type(VC) ~= "table" then return 0 end
    if not V.InStream(now) then
        V.RestoreAll()
        if V.Opt("autojoin") and not st.joinTried then st.joinTried = true; V.Join() end
        return 0
    end
    V.ApplyPTT()
    local chId = pc(VC.GetActiveChannelID)
    local ch = chId and pc(VC.GetChannel, chId)
    if type(ch) ~= "table" or type(ch.members) ~= "table" then return 0 end
    local me = pc(VC.GetLocalPlayerMemberID, chId)
    local mx, my, minst = myPos()
    local c = { mx = mx, my = my, minst = minst, instance = inInstance(), est = {} }
    for _, e in ipairs(V.Peers(now)) do c.est[e.guid] = e end
    local n = 0
    for _, m in ipairs(ch.members) do
        if type(m) == "table" and m.memberID ~= me then
            local g = pc(VC.GetMemberGUID, m.memberID, chId)
            if type(g) == "string" and g ~= "" and not secret(g) then
                local nm = pc(VC.GetMemberName, m.memberID, chId)
                if type(nm) ~= "string" or secret(nm) then nm = byGuid[g] or "" end
                local t = target(nm, g, c)
                if t then local before = lastSet[g]; apply(g, t); if lastSet[g] ~= before then n = n + 1 end end
            end
        end
    end
    return n
end

---------------------------------------------------------------- John tools (F300)
local function band(d) if not d then return "unknown" end; return d <= V.NEAR and "near" or (d <= V.FAR and "mid" or "far") end
function V.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["voice.status"] then return end
    TL.Register("voice.status", { kind = "read", desc = "Proximity voice position lane: is it on, which beacon tier, how many guildmates are known and near",
        returns = "{ on, inStream, tier, peers, near, left }",
        run = function() local now = clock(); return { on = on(), inStream = V.InStream(now), tier = st.tier, peers = #V.Peers(now), near = #V.Near(now), left = st.left } end })
    TL.Register("voice.near", { kind = "read", desc = "Guildmates the voice lane knows, nearest first, with a distance band (near / mid / far). No coordinates.",
        returns = "{ { name, band, state } } (at most 10)",
        run = function()
            local out = {}
            for _, e in ipairs(V.Peers(clock())) do if #out < 10 then out[#out + 1] = { name = e.name:sub(1, 40), band = band(e.dist), state = e.state } end end
            return out
        end })
    local NAME = { name = { type = "string", req = true, max = 60 }, on = { type = "boolean" } }
    TL.Register("voice.pin", { kind = "action", desc = "Keep a guildmate at full voice volume (on = false to unpin); a local choice, never sent", args = NAME,
        returns = "true | false", run = function(a) return V.Pin(a.name, a.on ~= false) end })
    TL.Register("voice.mute", { kind = "action", desc = "Keep a guildmate silent in proximity voice (on = false to unmute); a local choice, never sent", args = NAME,
        returns = "true | false", run = function(a) return V.Mute(a.name, a.on ~= false) end })
    TL.Register("voice.restore", { kind = "action", desc = "Put every guildmate's voice volume back to what it was before the mixer touched it",
        returns = "{ restored }", run = function() return { restored = V.RestoreAll() } end })
    TL.Register("voice.join", { kind = "prepare", desc = "Prepare a button that joins the Torpor Voice guild stream (the game may need the player's click)",
        returns = "{ label, click }", run = function() return { label = "Join Torpor Voice", click = function() V.Join() end } end })
    TL.Register("voice.refresh", { kind = "action", desc = "Send one fresh position beacon at the next tick (only when the player turned proximity voice on; never in combat or an instance)",
        returns = "true", run = function() V.Refresh(); return true end })
end
V.RegisterTools()

---------------------------------------------------------------- wiring
if ns.Comm and ns.Comm.Register then ns.Comm.Register("V", V.OnMessage, "voice", nil, { whisper = true }) end
local ticks = 0
local function loop()
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(V.MIX_TICK, function()
            ticks = ticks + 1
            pcall(V.MixTick)
            if ticks % math.floor(V.TICK / V.MIX_TICK + 0.5) == 0 then pcall(V.Tick) end -- the position lane keeps its 1 s step
            loop()
        end)
    end
end
if _G.CreateFrame and not V.frame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD") -- no logout leave: the queue is never pumped then; peers drop us after 60 s
        pcall(f.RegisterEvent, f, "PLAYER_LOGOUT") -- the volumes go back (a local call, no comms)
        pcall(f.RegisterEvent, f, "VOICE_CHAT_CHANNEL_ACTIVATED") -- push-to-talk retried once the mode can be read
        pcall(f.RegisterEvent, f, "VOICE_CHAT_LOGIN") -- and after a crash, from the baselines on disk
        f:SetScript("OnEvent", function(_, ev)
            if ev == "PLAYER_LOGOUT" then return pcall(V.OnLogout) end
            if ev == "VOICE_CHAT_CHANNEL_ACTIVATED" then return pcall(V.OnChannelActivated) end
            if ev == "VOICE_CHAT_LOGIN" then return pcall(V.OnVoiceLogin) end
            pcall(V.LoadOpts); pcall(V.RegisterTools); if not V.looping then V.looping = true; loop() end
        end)
        V.frame = f
    end)
end
return V
