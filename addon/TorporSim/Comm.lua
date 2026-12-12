-- TorporSim: the guild addon channel. One prefix, GUILD distribution only, nothing sent without consent, nothing accepted from anyone
-- who is not in my guild roster.
-- Adapted from Olympus (Olympus/Comm.lua: send queue with spacing, per-kind handlers, version hello, quiet while in combat/instances).
-- Copyright (c) 2026 Olympus addon contributors, MIT (see NOTICE). Cut down to the guild lane (no cross-guild channel, no census, no relay tree).
-- Throttle: ChatThrottleLib-style token bucket, BULK priority (NORMAL goes first), nothing leaves in combat or in an instance.
-- Protocol and kinds: docs/plans/2026-12-07-sync-protocol.md. Kinds: H hello, U signed site update, B relayed blob.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local Comm = {}
ns.Comm = Comm
local K = ns.Codec

Comm.PREFIX = "TorporSim"
Comm.RATE = 2          -- frames per second
Comm.BURST = 6
Comm.MAX_QUEUE = 300   -- frames waiting; more is refused
Comm.IN_WINDOW, Comm.IN_PER_SENDER, Comm.IN_TOTAL = 60, 130, 400
Comm.V_PER_SENDER, Comm.V_TOTAL = 60, 700 -- kind V (position beacons, Voice.lua) has its own windows so it can never starve the other kinds
Comm.V_PER_SENDER, Comm.V_TOTAL = 60, 700 -- kind V (position beacons, Voice.lua) has its own windows so it can never starve the other kinds -- frames accepted per window (per sender >= RATE * 60 + BURST)
Comm.HELLO_EVERY = 600
Comm.SYNC_FRESH = 14 * 86400
Comm.MAX_PEERS = 500

local handlers = {}          -- kind -> { fn, need }
local queue = { NORMAL = {}, BULK = {} }
local qn, tokens, lastPump = 0, Comm.BURST, nil
local born = {}              -- frame -> { t, max }: frames sent with opts.maxAge are discarded, not sent late (F050 kind W)
local roster, rosterShort, rosterAt = {}, {}, nil
local win = {}               -- sender -> { start, n }
local winAll = { start = 0, n = 0 }
local winV, winVS = { start = 0, n = 0 }, {}
local winV, winVS = { start = 0, n = 0 }, {}
local asm = K.Assembler()
Comm.peers = {}
Comm.stats = { sent = 0, got = 0, dropped = {} }
Comm.syncer = false

local function drop(why) Comm.stats.dropped[why] = (Comm.stats.dropped[why] or 0) + 1 end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
function Comm.Now() return (_G.GetTime or os.clock)() end
local function wall() return (_G.time or os.time)() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function inInstance() local f = _G.IsInInstance; if type(f) ~= "function" then return false end; local ok, i = pcall(f); return ok and i and true or false end
local function consent(key) return ns.Consent and ns.Consent.Get(key) end

-- raw send, replaceable in tests
Comm.raw = function(text)
    local f = _G.C_ChatInfo and _G.C_ChatInfo.SendAddonMessage or _G.SendAddonMessage
    if type(f) ~= "function" then return false end
    local ok = pcall(f, Comm.PREFIX, text, "GUILD")
    return ok
end

---------------------------------------------------------------- version
local function vnum(v)
    local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.?(%d*)%-?%a*$") -- "4.20.0-dev" counts as 4.20.0
    if not a then return nil end
    return tonumber(a) * 1000000 + tonumber(b) * 1000 + (tonumber(c) or 0)
end
Comm.vnum = vnum
function Comm.Version()
    if Comm.version then return Comm.version end
    local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    if type(get) == "function" then local ok, v = pcall(get, "TorporSim", "Version"); if ok and vnum(v) then return v end end
    return "0.0.0"
end
local function notifyNewer(v) -- v: a peer's version, or true for a later protocol
    if Comm.newer then return end
    if v == true or (vnum(v) and vnum(v) > (vnum(Comm.Version()) or 0)) then
        Comm.newer = v
        say("a newer TorporSim exists" .. (v ~= true and (" (" .. v .. ")") or "") .. ". Get it from the guild site or CurseForge.")
    end
end

---------------------------------------------------------------- guild membership
local function norm(n) return tostring(n or ""):lower() end
local function short(n) return (norm(n):gsub("%-.*$", "")) end
local function secret(v) local f = _G.issecretvalue; return f and f(v) and true or false end
local rosterGuid, rosterCount, rosterOff = {}, nil, {} -- F220: name key -> GUID (false: short name of two members, or no GUID from the client)
function Comm.RefreshRoster()
    local num, info = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
    if type(num) ~= "function" or type(info) ~= "function" then return false end
    local ok, n, on = pcall(num)
    if not ok or type(n) ~= "number" then return false end
    local r, rs, rg, seen, off = {}, {}, {}, {}, {}
    for i = 1, math.min(n, 1000) do
        local row = { pcall(info, i) }
        local name, guid = row[2], row[18] -- GetGuildRosterInfo: name 1st, GUID 17th
        if row[1] and type(name) == "string" and not secret(name) and not secret(guid) then
            guid = type(guid) == "string" and guid ~= "" and guid or nil
            r[norm(name)] = true; rg[norm(name)] = guid or false
            if row[10] == false then off[norm(name)] = true; off[short(name)] = true end -- roster says offline (best effort: refreshed on roster changes)
            if not name:find("-", 1, true) then rs[short(name)] = true end
            local sk = short(name) -- the short name binds only when one member has it
            if seen[sk] == nil then seen[sk] = norm(name); rg[sk] = guid or false elseif seen[sk] ~= norm(name) then rg[sk] = false end
            local k = ns.NameKey and ns.NameKey(name); if k then r[k] = true; rg[k] = guid or false end -- "First Surname" (ns.FullName): senders may add "-PvP"
        end
    end
    roster, rosterShort, rosterAt, rosterGuid, rosterCount, rosterOff = r, rs, Comm.Now(), rg, tostring(n) .. "/" .. tostring(on), off
    return true
end
local function inGuildSelf()
    local f = _G.IsInGuild
    return type(f) == "function" and f() and true or false
end
-- the roster says this member is offline (unknown counts as online)
function Comm.IsOffline(name) return type(name) == "string" and (rosterOff[norm(name)] or rosterOff[short(name)]) == true end
function Comm.InGuild(sender)
    if not inGuildSelf() or type(sender) ~= "string" or sender == "" then return false end
    return roster[norm(sender)] == true or rosterShort[short(sender)] == true or (ns.NameKey and roster[ns.NameKey(sender) or ""] == true) or false
end
local function isMe(sender)
    if ns.IsMe then return ns.IsMe(sender) end
    local n = _G.UnitName and _G.UnitName("player")
    return n and short(sender) == short(n)
end

---------------------------------------------------------------- F220: sender -> GUID (guild roster or group units), authority, caps
local function gcall(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end
local function groupUnits()
    local out = { "player" }
    local raid = gcall(_G.IsInRaid) and true or false
    local n = tonumber(gcall(_G.GetNumGroupMembers)) or 0
    for i = 1, raid and math.min(n, 40) or math.min(n, 5) do out[#out + 1] = (raid and "raid" or "party") .. i end
    return out
end
-- the group unit the sender is, with its GUID; secret names/GUIDs never match
local function groupUnit(sender)
    if not gcall(_G.IsInGroup) then return nil end
    local want = norm(sender)
    for _, u in ipairs(groupUnits()) do
        local name, realm = gcall(_G.UnitFullName, u)
        local guid = gcall(_G.UnitGUID, u)
        if type(name) == "string" and name ~= "" and not secret(name) and not secret(realm) and type(guid) == "string" and guid ~= "" and not secret(guid) then
            local full = norm(name) .. ((type(realm) == "string" and realm ~= "") and ("-" .. norm(realm)) or "")
            if want == full or want == norm(name) or short(want) == full then return u, guid end
        end
    end
end
-- the group unit a sender name is (nil when it fits none); F267 tells an unknown full name from a non-leader
function Comm.UnitOf(sender) if type(sender) ~= "string" or sender == "" then return nil end return (groupUnit(sender)) end
local GROUP = { PARTY = true, RAID = true, INSTANCE_CHAT = true }
-- -> the sender's GUID on that lane | nil. GUILD: the roster entry's GUID (nil when the client gives none or the short name is shared)
function Comm.GUIDOf(sender, channel)
    if type(sender) ~= "string" or sender == "" then return nil end
    if GROUP[channel] then return select(2, groupUnit(sender)) end
    local g = rosterGuid[norm(sender)]
    if g == nil and not sender:find("-", 1, true) then g = rosterGuid[short(sender)] end
    if g == nil and ns.NameKey then g = rosterGuid[ns.NameKey(sender) or ""] end
    return g or nil
end
-- a kind that edits MY plan: only the group leader/assistant, or anyone in my group once I opted in (TorporSimDB.groupEditsAnyone)
function Comm.MayEdit(sender)
    local u = groupUnit(sender)
    if not u then return false end
    local db = _G.TorporSimDB
    if type(db) == "table" and db.groupEditsAnyone == true then return true end
    return (gcall(_G.UnitIsGroupLeader, u) or gcall(_G.UnitIsGroupAssistant, u)) and true or false
end
-- per-sender claim cap: a sender may name at most CLAIM_CAP keys; updating one it already holds is fine and never resets the cap
Comm.CLAIM_CAP = 40
local claims = {}
function Comm.Claim(guid, key)
    if type(guid) ~= "string" or key == nil then return false end
    local c = claims[guid]
    if not c then c = { n = 0, keys = {} }; claims[guid] = c end
    if c.keys[key] then return true end
    if c.n >= Comm.CLAIM_CAP then return false end
    c.keys[key], c.n = true, c.n + 1
    return true
end
function Comm.ResetClaims() claims = {} end

-- the current group leader only (not an assistant, whatever groupEditsAnyone says): F226 leader pull
function Comm.IsLeader(sender)
    local u = groupUnit(sender)
    return u and gcall(_G.UnitIsGroupLeader, u) and true or false
end

---------------------------------------------------------------- sending
-- need: consent key to send this kind; want(): false = this client does not take that kind (frames dropped before reassembly)
-- opts.group: a party/raid kind (only on PARTY/RAID/INSTANCE_CHAT, from a group member); opts.authority: only from the leader/assist
function Comm.Register(kind, fn, need, want, opts) opts = opts or {}; handlers[kind] = { fn = fn, need = need, want = want, group = opts.group, authority = opts.authority, whisper = opts.whisper } end

local function pumpSoon()
    if Comm.pumping or not (_G.C_Timer and _G.C_Timer.After) then return end
    Comm.pumping = true
    _G.C_Timer.After(1 / Comm.RATE, function() Comm.pumping = false; Comm.Pump() end)
end

-- -> message id | nil, reason
function Comm.Send(kind, payload, opts)
    opts = opts or {}
    local h = handlers[kind]
    if not h then return nil, "kind" end
    if h.need and not consent(h.need) then return nil, "consent" end
    if not inGuildSelf() then return nil, "no guild" end
    local mid = opts.mid or K.NewId()
    local frames, why = K.Frames(kind, mid, payload)
    if not frames then return nil, why end
    if qn + #frames > Comm.MAX_QUEUE then return nil, "queue full" end
    local q = queue[opts.prio == "NORMAL" and "NORMAL" or "BULK"]
    for _, f in ipairs(frames) do q[#q + 1] = f; if opts.maxAge then born[f] = { t = Comm.Now(), max = opts.maxAge } end end
    qn = qn + #frames
    pumpSoon()
    return mid
end
function Comm.QueueSize() return qn end

-- F220: the party/raid lane. Works inside instances; never in combat or chat lockdown: the last payload per kind waits and goes
-- once after combat (PLAYER_REGEN_ENABLED). One frame per call, sent at once (group kinds are small). -> message id | nil, reason
local pendingGroup = {}
local function lockdown() local C = _G.C_ChatInfo; return inCombat() or (C and gcall(C.InChatMessagingLockdown)) and true or false end
Comm.rawTo = function(text, dist, target)
    local f = _G.C_ChatInfo and _G.C_ChatInfo.SendAddonMessage or _G.SendAddonMessage
    return type(f) == "function" and pcall(f, Comm.PREFIX, text, dist, target) or false
end
Comm.Lockdown = lockdown
function Comm.SendGroup(kind, payload)
    local h = handlers[kind]
    if not (h and h.group) then return nil, "kind" end
    if h.need and not consent(h.need) then return nil, "consent" end
    if not gcall(_G.IsInGroup) then return nil, "no group" end
    if lockdown() then pendingGroup[kind] = payload; return nil, "later" end
    pendingGroup[kind] = nil
    local mid = K.NewId()
    local frames, why = K.Frames(kind, mid, payload)
    if not frames then return nil, why end
    local dist = gcall(_G.IsInRaid) and "RAID" or (gcall(_G.IsInGroup, 2) and not gcall(_G.IsInGroup, 1) and "INSTANCE_CHAT") or "PARTY"
    for _, f in ipairs(frames) do if Comm.rawTo(f, dist) then Comm.stats.sent = Comm.stats.sent + 1 end end
    return mid
end
-- F302: one frame to one guildmate by WHISPER, only for a kind registered with opts.whisper (kind V). Never in combat, chat lockdown,
-- an instance or a Governor quiet spell, and never to someone outside the guild roster: it is dropped, not queued. -> true | nil, reason
-- (offline members are skipped when the roster says so)
function Comm.SendTo(kind, payload, target)
    local h = handlers[kind]
    if not (h and h.whisper) then return nil, "kind" end
    if h.need and not consent(h.need) then return nil, "consent" end
    if not inGuildSelf() then return nil, "no guild" end
    if not Comm.InGuild(target) or isMe(target) then return nil, "not guild" end
    if Comm.IsOffline(target) then return nil, "offline" end
    if lockdown() or inInstance() then return nil, "later" end
    local G = ns.Governor
    if G and G.MayComm and not G.MayComm() then return nil, "quiet" end
    local frames, why = K.Frames(kind, K.NewId(), payload)
    if not frames or #frames ~= 1 then return nil, why or "too big" end
    if not Comm.rawTo(frames[1], "WHISPER", target) then return nil, "send" end
    Comm.stats.sent = Comm.stats.sent + 1
    return true
end
local function flushGroup()
    local p = pendingGroup
    pendingGroup = {}
    for kind, payload in pairs(p) do Comm.SendGroup(kind, payload) end
end

-- sends what the bucket allows; `t` is a clock for tests. Waits (does not drop) in combat and in instances, except the small
-- kinds in INSTANCE_OK (position), which still go out of combat inside a dungeon so the guild map can show it.
Comm.INSTANCE_OK = { P = true, V = true, K = true } -- V: only the leave beacon is ever sent from an instance (Voice.lua); K: a death pin (Positions.lua) is tiny and goes out of combat even inside a dungeon
local function frameKind(f) return type(f) == "string" and f:match("^[^|]*|(%a)|") end
-- V: only the leave beacon (tier l, last field of the one-frame body) leaves an instance; position beacons wait and age out (maxAge)
local function instanceOK(f)
    local k = frameKind(f)
    if not Comm.INSTANCE_OK[k] then return false end
    return k ~= "V" or f:find(";l$") ~= nil
end
function Comm.Pump(t)
    t = t or Comm.Now()
    local dt = lastPump and math.max(0, t - lastPump) or 0
    lastPump = t
    tokens = math.min(Comm.BURST, tokens + dt * Comm.RATE)
    if qn == 0 then return 0 end
    if inCombat() then pumpSoon(); return 0 end
    local G = ns.Governor
    if G and G.MayComm and not G.MayComm() then return 0 end -- encounter / restriction / chat lock: the Governor's release pumps
    local inst = inInstance()
    local sent = 0
    while tokens >= 1 and qn > 0 do
        local q, i = #queue.NORMAL > 0 and queue.NORMAL or queue.BULK, 1
        if inst then -- only INSTANCE_OK frames, from either queue; the rest waits
            q, i = nil, nil
            for _, qq in ipairs({ queue.NORMAL, queue.BULK }) do
                for j, f in ipairs(qq) do if instanceOK(f) then q, i = qq, j; break end end
                if q then break end
            end
            if not q then break end
        end
        local f = table.remove(q, i)
        qn = qn - 1
        local h, b = handlers[frameKind(f) or ""], born[f]
        born[f] = nil
        if b and t - b.t > b.max then drop("old")
        elseif not (h and h.need and not consent(h.need)) then -- a No given while it waited (combat, instance): dropped, never sent
            tokens = tokens - 1
            if Comm.raw(f) then sent = sent + 1; Comm.stats.sent = Comm.stats.sent + 1 end
        end
    end
    if qn > 0 then pumpSoon() end
    return sent
end
function Comm.ResetQueue() queue = { NORMAL = {}, BULK = {} }; qn, tokens, lastPump, born = 0, Comm.BURST, nil, {} end

---------------------------------------------------------------- receiving
function Comm.OnAddonMsg(prefix, text, channel, sender)
    if prefix ~= Comm.PREFIX then return end
    local onGroup = GROUP[channel] == true
    if channel ~= "GUILD" and channel ~= "WHISPER" and not onGroup then return drop("channel") end
    if isMe(sender) then return end
    local guid = Comm.GUIDOf(sender, channel)
    if onGroup then
        if not guid then return drop("not in group") end
    else
        if not Comm.InGuild(sender) then return drop("not in guild") end
    end
    local t = Comm.Now()
    if type(text) == "string" and text:find("^%d|V|") then -- V: its own windows, checked before anything is counted; dropped when I have voice off
        if not consent("voice") then return drop("not wanted") end
        if t - winV.start > Comm.IN_WINDOW then winV.start, winV.n, winVS = t, 0, {} end
        local s = winVS[sender] or 0
        if winV.n >= Comm.V_TOTAL or s >= Comm.V_PER_SENDER then return drop("rate") end
        winV.n, winVS[sender] = winV.n + 1, s + 1
    else
        if t - winAll.start > Comm.IN_WINDOW then winAll.start, winAll.n = t, 0 end
        winAll.n = winAll.n + 1
        local w = win[sender]
        if not w or t - w.start > Comm.IN_WINDOW then
            if not w then local c = 0; for _ in pairs(win) do c = c + 1 end; if c > 600 then win = {} end end
            w = { start = t, n = 0 }; win[sender] = w
        end
        w.n = w.n + 1
        if winAll.n > Comm.IN_TOTAL or w.n > Comm.IN_PER_SENDER then return drop("rate") end
    end
    local f, why = K.Parse(text)
    if not f then
        if why == "newer" then Comm.protoNewer = true; notifyNewer(true) end
        return drop(why)
    end
    local h = handlers[f.kind]
    if not h then return drop("kind") end
    if channel == "WHISPER" and not h.whisper then return drop("channel") end -- only a kind that opted in (V) is taken by whisper
    if (h.group and true or false) ~= onGroup then return drop("lane") end -- a group kind never on GUILD, a guild kind never on PARTY/RAID
    if h.authority and not Comm.MayEdit(sender) then return drop("authority") end
    if h.want and not h.want() then return drop("not wanted") end
    local payload = asm:Add(sender, f, t)
    if not payload then return end
    Comm.stats.got = Comm.stats.got + 1
    local ok, err = pcall(h.fn, sender, payload, f, guid)
    if not ok then drop("handler"); Comm.lastError = err end
end

---------------------------------------------------------------- hello: version + syncer flag
-- TorporSync writes TorporSim_Guild/Sync.lua: TorporSimSync = { syncer = true, ts = <unix seconds of its last run>, acked = { "<blob id>", ... } }
function Comm.SyncerFlag()
    local s = _G.TorporSimSync
    if type(s) ~= "table" or s.syncer ~= true or type(s.ts) ~= "number" then return false end
    local t = wall()
    return s.ts <= t + 86400 and t - s.ts <= Comm.SYNC_FRESH
end
function Comm.HelloBody()
    local u = ns.Updates and ns.Updates.Newest and ns.Updates.Newest() or 0
    return string.format("%s;%s;%d", Comm.Version(), Comm.SyncerFlag() and "s" or "", u)
end
function Comm.Hello() return Comm.Send("H", Comm.HelloBody(), { prio = "NORMAL" }) end

local function onHello(sender, body)
    local ver, flags, u = body:match("^(%d+%.%d+%.?%d*);([a-z]*);(%d+)$")
    if not ver then return drop("hello") end
    local p = Comm.peers[sender]
    local isNew = not p
    if isNew then local c = 0; for _ in pairs(Comm.peers) do c = c + 1 end; if c >= Comm.MAX_PEERS then return drop("peers") end end
    Comm.peers[sender] = { ver = ver, syncer = flags:find("s", 1, true) ~= nil, u = tonumber(u), seen = Comm.Now() }
    notifyNewer(ver)
    if isNew and Comm.SyncerFlag() and ns.Consent and ns.Consent.Get("net") then Comm.Hello() end -- the newcomer learns who the syncers are
    if ns.Updates and ns.Updates.OnPeer then pcall(ns.Updates.OnPeer, sender, Comm.peers[sender]) end
end
Comm.Register("H", onHello, "net")
-- F226: the leader's first pull / reset notice (Tracker.lua, loaded before this file); party lane only, one frame
K.MAX_CHUNKS.L = 1
Comm.Register("L", function(...) if ns.Tracker and ns.Tracker.OnLeaderMsg then return ns.Tracker.OnLeaderMsg(...) end end, nil, nil, { group = true })
-- F276: group XP panel (Raid.lua, loaded before this file): my level/xp to the party, 2 s throttle in Raid.lua, consent "groupxp"; one frame
K.MAX_CHUNKS.X = 1
Comm.Register("X", function(...) if ns.Raid and ns.Raid.OnXPMsg then return ns.Raid.OnXPMsg(...) end end, "groupxp", nil, { group = true })

-- online syncer peers that are still in the roster
function Comm.Syncers()
    local out, t = {}, Comm.Now()
    for name, p in pairs(Comm.peers) do
        if p.syncer and t - p.seen < Comm.HELLO_EVERY * 2.5 and Comm.InGuild(name) then out[#out + 1] = name end
    end
    table.sort(out)
    return out
end

-- network dot: off = no "net" consent; ok = consent and (I run TorporSync or one is online); partial otherwise.
-- peers = guildmates with TorporSim heard (hello) in the last 25 min and still in the roster
function Comm.Health()
    local me, syn, t, peers = Comm.SyncerFlag(), Comm.Syncers(), Comm.Now(), 0
    for name, p in pairs(Comm.peers) do
        if t - p.seen < Comm.HELLO_EVERY * 2.5 and Comm.InGuild(name) then peers = peers + 1 end
    end
    local state = not consent("net") and "off" or ((me or #syn > 0) and "ok" or "partial")
    return { state = state, peers = peers, syncers = syn, me = me }
end

---------------------------------------------------------------- events
function Comm.OnEvent(e, ...)
    if e == "CHAT_MSG_ADDON" then return Comm.OnAddonMsg(...) end
    if e == "GUILD_ROSTER_UPDATE" then -- fires on every status change: re-read only when the member count changed (F220), or the
        -- online count: with "show offline" off the client lists online members only, so a login must still reach the roster
        local n, on = gcall(_G.GetNumGuildMembers)
        if not rosterAt or (tostring(n) .. "/" .. tostring(on)) ~= rosterCount then Comm.RefreshRoster() end
    elseif e == "PLAYER_GUILD_UPDATE" then Comm.RefreshRoster()
    elseif e == "GROUP_LEFT" then Comm.ResetClaims()
    elseif e == "PLAYER_REGEN_ENABLED" then Comm.Pump(); flushGroup()
    elseif e == "PLAYER_ENTERING_WORLD" then
        local c = _G.C_ChatInfo
        if c and c.RegisterAddonMessagePrefix then pcall(c.RegisterAddonMessagePrefix, Comm.PREFIX)
        elseif _G.RegisterAddonMessagePrefix then pcall(_G.RegisterAddonMessagePrefix, Comm.PREFIX) end
        local g = _G.C_GuildInfo
        if g and g.GuildRoster then pcall(g.GuildRoster) elseif _G.GuildRoster then pcall(_G.GuildRoster) end
        Comm.RefreshRoster()
        if _G.C_Timer and _G.C_Timer.After and not Comm.loopStarted then -- entering world fires on every loading screen
            Comm.loopStarted = true
            _G.C_Timer.After(30 + math.random(0, 60), function() Comm.HelloLoop() end)
        end
    end
end
function Comm.HelloLoop()
    if ns.Consent and ns.Consent.Get("net") then Comm.Hello() end
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(Comm.HELLO_EVERY, Comm.HelloLoop) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "CHAT_MSG_ADDON", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE", "GROUP_LEFT", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, ...) pcall(Comm.OnEvent, e, ...) end)
        Comm.frame = f
    end)
end
return Comm
