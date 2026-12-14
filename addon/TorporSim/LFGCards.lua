-- TorporSim: group finder applicant cards on Forever's own LFG board (F197, spec naowh-group-finder-cards.md, clean-room).
-- Both sides run TorporSim: a browsing player Applies to a listed group by addon whisper, the leader sees one card per applicant
-- (score, BiS have/total for the dungeon, boss kills, quests needed, a "first time" tag), sorted by score, and Invites in one click.
-- Policy needs-consent: nothing is sent or answered until Consent "lfgcards" is Yes AND the character has it switched on; every card
-- field is shared only when its own box is ticked (TorporSimCharDB.lfg.share), a non-guild leader gets class and level only unless
-- lfg.shareStrangers; non-guild players show as "Non-guild <Class>" and never in a John result. Join is whisper based
-- (the game's own apply call is not available on Forever).
-- Board: reads only through C_LFGList.GetFilteredSearchResults / GetSearchResultInfo (secret in chat lockdown: never read then, a
-- listing with a secret field is skipped); C_LFGList.Search only from our own click; hooksecurefunc only; we never write into the
-- board's data provider, never hide a Blizzard frame, and everything we draw hangs on our own child frames kept in rowFrames.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = {}
ns.LFGCards = C

C.PREFIX = "TorporSimLFG"
C.MSG_MAX, C.NOTE_MAX = 255, 60
C.QUEUE_MAX, C.BURST, C.QUEUE_AGE = 30, 10, 120
C.ANSWERS, C.ANSWER_WINDOW, C.ASKER_GAP = 5, 10, 30
C.PING_WAIT, C.ASK_AGAIN = 10, 300
C.LIFE = 600
C.APPS_MAX, C.APPLICANTS_MAX, C.CARDS_MAX, C.LEADERS_MAX = 10, 40, 100, 200
C.SEARCH_WAIT, C.SEARCH_GAP, C.DEBOUNCE = 15, 3, 0.5

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
-- a value we may read: not secret, accessible
local function safe(v)
    local sec, can = _G.issecretvalue, _G.canaccessvalue
    if type(sec) == "function" and sec(v) then return false end
    if type(can) == "function" and not can(v) then return false end
    return true
end
function C.now() return (_G.GetTime or os.time)() end
local function now() return C.now() end

---------------------------------------------------------------- consent, switches, state
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.lfg) ~= "table" then d.lfg = {} end
    if type(d.lfg.share) ~= "table" then d.lfg.share = {} end
    return d.lfg
end
function C.Enabled() return cdb().on == true and ns.Consent ~= nil and ns.Consent.Get("lfgcards") == true end
local function lockdown() local f = _G.C_ChatInfo and _G.C_ChatInfo.InChatMessagingLockdown; return pc(f) == true end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

local queue, tokens, lastTok, pumpSet = {}, nil, nil, false
local leaders, cards, answered, appAt = {}, {}, {}, {}
local applicants, uid = {}, 0
local seq = 0
C.apps = {}
C.rowFrames = setmetatable({}, { __mode = "k" })
local board, boardIdx, stale, notice, search = {}, {}, false, nil, { state = "idle" }
local dirty, timerSet = false, false

function C.Reset()
    queue, tokens, lastTok = {}, nil, nil
    leaders, cards, answered, appAt, applicants, C.apps = {}, {}, {}, {}, {}, {}
    board, boardIdx, stale, notice, search, dirty = {}, {}, false, nil, { state = "idle" }, false
end

---------------------------------------------------------------- names
local function short(n) return (tostring(n or ""):gsub("%-.*$", "")) end
local function key(n) return tostring(n or ""):lower() end
-- Bob-A and Bob-B are two people; a name without a realm matches Name-Realm
local function ownRealm()
    local r = pc(_G.GetNormalizedRealmName) or pc(_G.GetRealmName)
    return type(r) == "string" and r ~= "" and (r:gsub("%s", "")):lower() or nil
end
-- a name without a realm is on our own realm: it matches only Name-OwnRealm (or another realm-less name when our realm is unknown)
local function full(n)
    n = key(n)
    if n:find("-", 1, true) then return n end
    local r = ownRealm()
    return r and (n .. "-" .. r) or n
end
function C.SameName(a, b)
    if key(a) == "" or key(b) == "" then return false end
    return full(a) == full(b)
end
local rosterAt, rosterList
function C.guildMember(name)
    local GC = ns.GuildChat
    if not (GC and GC.Roster) then return false end
    local t = now()
    if not rosterAt or t - rosterAt > 5 or t < rosterAt then rosterList, rosterAt = pc(GC.Roster, true), t end -- a few seconds of cache
    local list = rosterList
    for _, m in ipairs(list or {}) do if C.SameName(m.full or m.name, name) then return true end end
    return false
end
local CLASS_NAME = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest", SHAMAN = "Shaman",
    MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid" }
-- the name shown for an applicant: guildmates by name, everyone else "Non-guild <Class>" (privacy)
function C.Label(rec)
    if rec.guild then return short(rec.from) end
    return "Non-guild " .. (CLASS_NAME[rec.cls or ""] or "player")
end

---------------------------------------------------------------- the card
function C.Note(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("[^\32-\126]", ""):gsub("[|;]", "")
    return (s:sub(1, C.NOTE_MAX):gsub("%s+$", ""))
end
local function num(v) v = tonumber(v); if v and v == v and v > -1e9 and v < 1e9 then return v end end
local function join(t) local o = {}; for i, v in ipairs(t or {}) do o[i] = string.format("%.0f", v) end return table.concat(o, ",") end
local function split(s)
    local o = {}
    for v in tostring(s or ""):gmatch("[^,]+") do local n = num(v); if n then o[#o + 1] = n end end
    return o
end
-- card = { cls, lvl, roles, spec, score (tenths), bis = {have,total}, dkey, kills = {n..}, quests = {log = {}, need = {}}, note }
-- version first, one line of at most `budget` bytes: the quest lists are cut first, then the kills
function C.EncodeCard(c, budget)
    budget = budget or C.MSG_MAX
    local function build(withQ, withK)
        local kills = {}
        for i, k in ipairs(withK and c.kills or {}) do kills[i] = math.min(99, math.max(0, k)) end
        return table.concat({ "1", c.cls or "?", c.lvl and string.format("%.0f", c.lvl) or "?", c.roles or "?", c.spec or "?",
            c.score and string.format("%.0f", c.score) or "?",
            c.bis and string.format("%.0f/%.0f", c.bis[1], c.bis[2]) or "?", c.dkey or "?",
            (c.kills and withK) and join(kills) or "?",
            (c.quests and withQ) and (join(c.quests.log) .. "~" .. join(c.quests.need)) or "?", C.Note(c.note) }, ";")
    end
    local s = build(true, true)
    if #s > budget then s = build(false, true) end
    if #s > budget then s = build(false, false) end
    if #s > budget then s = s:sub(1, budget) end
    return s
end
local function unk(v) if v == nil or v == "" or v == "?" then return nil end return v end
function C.DecodeCard(s)
    if type(s) ~= "string" then return nil end
    local f, i = {}, 1
    for part in (s .. ";"):gmatch("(.-);") do f[i] = part; i = i + 1 end
    if f[1] ~= "1" then return nil end
    local function word(v) v = unk(v); return v and #v <= 24 and v:match("^[%w_]+$") and v or nil end
    local roles = unk(f[4])
    local c = { cls = CLASS_NAME[f[2] or ""] and f[2] or nil, lvl = num(unk(f[3])), roles = roles and roles:match("^[THD]+$") and #roles <= 3 and roles or nil,
        spec = word(f[5]), score = num(unk(f[6])), dkey = word(f[8]), note = unk(f[11]) and C.Note(f[11]) or nil }
    local h, t = tostring(f[7] or ""):match("^(%d+)/(%d+)$")
    if h then c.bis = { tonumber(h), tonumber(t) } end
    if unk(f[9]) then c.kills = split(f[9]) end
    local ql, qn = tostring(f[10] or ""):match("^(.-)~(.*)$")
    if ql then c.quests = { log = split(ql), need = split(qn) } end
    return c
end

-- providers of our own numbers (replaced in tests): all pcall'd, nil = unknown
C.provider = {
    cls = function() local _, cl = pc(_G.UnitClass, "player"); return cl, num(pc(_G.UnitLevel, "player")) end,
    score = function() local GS = ns.GearScore; local v = GS and GS.Own and pc(GS.Own); return v and v * 10 or nil end,
    bis = function() return nil end, -- open: per-dungeon BiS drops need the F245 scoring (no per-dungeon BiS table yet)
    kills = function(dkey) local H = ns.History; local n = H and H.Count and pc(H.Count, dkey); if n then return { n } end end,
    quests = function() return nil end, -- open: dungeon quest lists (Journal.lua) are keyed by instance, not by activity
}
local function prov(name, ...) local f = C.provider[name]; if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end

-- our own card for a dungeon, only what is switched on; nil without consent. toStranger: class and level only unless lfg.shareStrangers
function C.OwnCard(dkey, toStranger)
    if not C.Enabled() then return nil end
    local d = cdb()
    local cls, lvl, spec = prov("cls")
    local c = { cls = cls, lvl = lvl, spec = spec, dkey = dkey, roles = d.roles_offered }
    if toStranger and not d.shareStrangers then return c end
    if d.share.score then c.score = prov("score") end
    if d.share.bis then local h, t = prov("bis", dkey); if h and t then c.bis = { h, t } end end
    if d.share.kills then c.kills = prov("kills", dkey) end
    if d.share.quests then local lg, nd = prov("quests", dkey); if lg or nd then c.quests = { log = lg or {}, need = nd or {} } end end
    return c
end

---------------------------------------------------------------- open spots and dungeon key
local SIZES = { { 5, 1, 1, 3 }, { 10, 2, 2, 6 }, { 20, 2, 4, 14 }, { 40, 4, 8, 28 } }
-- open spots { tank, heal, dps }: by group size (an in-between size uses the smaller row), the leader's own needs win, minus present
function C.OpenSpots(size, present, needs, have)
    size = num(size) or 5
    local row = SIZES[1]
    for _, r in ipairs(SIZES) do if size >= r[1] then row = r end end
    local o = { tank = row[2], heal = row[3], dps = row[4] }
    if needs then o = { tank = needs.tank or 0, heal = needs.heal or 0, dps = needs.dps or 0 }
    elseif have then
        o.tank, o.heal, o.dps = math.max(0, o.tank - (have.tank or 0)), math.max(0, o.heal - (have.heal or 0)), math.max(0, o.dps - (have.dps or 0))
    end
    return o
end
local function squash(s) return (tostring(s or ""):lower():gsub("[%s%p]", "")) end
-- activity {id, name, map} -> dungeon key: id, exact name, longest dungeon name it starts with, the only dungeon starting with it, the
-- only dungeon on that map. Never a guess between wings that share a map.
function C.DungeonKey(act, dungeons)
    if type(act) ~= "table" or type(dungeons) ~= "table" then return nil end
    for _, d in ipairs(dungeons) do for _, id in ipairs(d.ids or {}) do if act.id and id == act.id then return d.key end end end
    local an = squash(act.name)
    if an ~= "" then
        for _, d in ipairs(dungeons) do if squash(d.name) == an then return d.key end end
        local best, bl = nil, 0
        for _, d in ipairs(dungeons) do
            local dn = squash(d.name)
            if #dn > bl and an:sub(1, #dn) == dn then best, bl = d.key, #dn end
        end
        if best then return best end
        local only, n = nil, 0
        for _, d in ipairs(dungeons) do if squash(d.name):sub(1, #an) == an then only, n = d.key, n + 1 end end
        if n == 1 then return only end
    end
    if act.map then
        local only, n = nil, 0
        for _, d in ipairs(dungeons) do if d.map == act.map then only, n = d.key, n + 1 end end
        if n == 1 then return only end
    end
    return nil
end

---------------------------------------------------------------- send queue (burst 10, then 1/s; 30 waiting; 2 minutes of life)
C.raw = function(text, target)
    local f = (_G.C_ChatInfo and _G.C_ChatInfo.SendAddonMessage) or _G.SendAddonMessage
    if type(f) ~= "function" then return false end
    return pcall(f, C.PREFIX, text, "WHISPER", target)
end
function C.ClearQueue() queue = {} end
function C.Enqueue(text, to, id)
    if #queue >= C.QUEUE_MAX then return nil, "queue full" end
    queue[#queue + 1] = { text = text, to = to, t = now(), id = id }
    return true
end
local function refill()
    local t = now()
    if not tokens then tokens, lastTok = C.BURST, t end
    tokens = math.min(C.BURST, tokens + math.max(0, t - lastTok)); lastTok = t
end
function C.Pump()
    pumpSet = false
    if not C.Enabled() then queue = {}; return end -- switched off or consent withdrawn: nothing leaves
    if lockdown() or inCombat() then -- hold; retry after 2 s
        if #queue > 0 and _G.C_Timer then pumpSet = true; _G.C_Timer.After(2, C.Pump) end
        return
    end
    refill()
    local t = now()
    local i = 1
    while i <= #queue do -- time-boxed: nothing is sent late
        if t - queue[i].t > C.QUEUE_AGE then table.remove(queue, i) else i = i + 1 end
    end
    while #queue > 0 and tokens >= 1 do
        local m = table.remove(queue, 1)
        tokens = tokens - 1
        pc(C.raw, m.text, m.to)
        for _, a in ipairs(C.apps) do if a.id == m.id and a.state == "queued" then a.state = "sent" end end
    end
    if #queue > 0 and not pumpSet and _G.C_Timer then pumpSet = true; _G.C_Timer.After(1, C.Pump) end
end
local function kick() if not pumpSet and _G.C_Timer then pumpSet = true; _G.C_Timer.After(0.1, C.Pump) end end

---------------------------------------------------------------- the leader we browse: ping, state, apply, withdraw
local function stateOf(rec)
    if not rec then return "unknown" end
    if rec.state == "asking" and now() - rec.t >= C.PING_WAIT then return "no-addon" end
    return rec.state
end
function C.LeaderState(name)
    for k, r in pairs(leaders) do if C.SameName(k, name) then return stateOf(r) end end
    return "unknown"
end
function C.CanApply(name) return C.Enabled() and C.LeaderState(name) == "ok" end
function C.CanWhisper(name) return C.LeaderState(name) == "no-addon" end
-- ask a listed leader for their card (once per 5 min per leader, 200 leaders kept)
function C.Ping(name, dkey)
    if not C.Enabled() then return false end
    for k, r in pairs(leaders) do if C.SameName(k, name) and now() - r.t < C.ASK_AGAIN then return true end end
    local n = 0
    for _ in pairs(leaders) do n = n + 1 end
    if n >= C.LEADERS_MAX then leaders = {} end
    seq = seq + 1
    local nonce = string.format("%.0f", seq)
    local ok, why = C.Enqueue("Q|" .. nonce .. "|" .. tostring(dkey or "?"), name)
    if not ok then return false, why end -- not recorded: never shown as "no TorporSim"
    leaders[name] = { state = "asking", t = now(), nonce = nonce }
    kick()
    return true
end
function C.NonceOf(name) for k, r in pairs(leaders) do if C.SameName(k, name) then return r.nonce end end end
function C.CardOf(name) for k, c in pairs(cards) do if C.SameName(k, name) then return c end end end

-- the player's click on Apply: queue the application with our card. -> id | nil, why
function C.Apply(leader, dkey, roles, note)
    if not C.Enabled() then return nil, "off" end
    if type(leader) ~= "string" or leader == "" then return nil, "no leader" end
    local stranger = not C.guildMember(leader)
    local card = C.OwnCard(dkey, stranger) or {}
    card.roles = roles or card.roles; card.note = note
    seq = seq + 1
    local id = string.format("%x%.0f", math.floor(now() * 10) % 0xFFFF, seq)
    local prefix = "A|" .. id .. "|"
    local ok, why = C.Enqueue(prefix .. C.EncodeCard(card, C.MSG_MAX - #prefix), leader, id)
    if not ok then return nil, why end
    C.apps[#C.apps + 1] = { id = id, leader = leader, dkey = dkey, t = now(), state = "queued" }
    while #C.apps > C.APPS_MAX do table.remove(C.apps, 1) end
    kick()
    return id
end
function C.Withdraw(id)
    for i, a in ipairs(C.apps) do
        if a.id == id then
            for j, m in ipairs(queue) do if m.id == id then table.remove(queue, j); table.remove(C.apps, i); return true end end -- not sent yet
            local ok = C.Enqueue("W|" .. id, a.leader)
            if not ok then return nil, "queue full: try again in a moment" end
            table.remove(C.apps, i); kick(); return true
        end
    end
    return nil, "no such application"
end
-- the whisper-the-leader fallback: one line, from the player's click (never opens the chat box)
function C.WhisperLeader(name, text)
    if not C.CanWhisper(name) then return false end
    return pc(_G.SendChatMessage, text or "Hi, I would like to join your group.", "WHISPER", nil, name) ~= nil
end

---------------------------------------------------------------- the leader side
-- the current listing { leader, size, dkey, wing }; C.listing is a seam for tests, otherwise read fresh from the game every time
function C.Listing()
    if C.listing then return C.listing end
    local has = pc(_G.C_LFGList and _G.C_LFGList.HasActiveEntryInfo)
    if has ~= true then return nil end
    local grouped = pc(_G.IsInGroup)
    local lead = (not grouped) or pc(_G.UnitIsGroupLeader, "player") == true
    return { leader = lead and true or false, size = 5 }
end
local function listedLeader() local l = C.Listing(); return l and l.leader == true and l or nil end

local function rate(asker)
    local t = now()
    answered.list = answered.list or {}
    local l = answered.list
    local i = 1
    while i <= #l do if t - l[i] > C.ANSWER_WINDOW then table.remove(l, i) else i = i + 1 end end
    answered.by = answered.by or {}
    local n = 0
    for k, at in pairs(answered.by) do if t - at > C.ASKER_GAP then answered.by[k] = nil else n = n + 1 end end
    if #l >= C.ANSWERS or answered.by[key(asker)] or n >= 40 then return false end
    l[#l + 1] = t; answered.by[key(asker)] = t
    return true
end

local function sweepApplicants()
    local t = now()
    for i = #applicants, 1, -1 do if t - applicants[i].t > C.LIFE then table.remove(applicants, i) end end
end
local function addApplicant(from, appId, card)
    for i = #applicants, 1, -1 do if C.SameName(applicants[i].from, from) then table.remove(applicants, i) end end -- a new application replaces
    uid = uid + 1
    local r = { id = "n" .. uid, appId = appId, from = from, t = now(), state = "new", guild = C.guildMember(from) }
    for k, v in pairs(card or {}) do r[k] = v end
    applicants[#applicants + 1] = r
    while #applicants > C.APPLICANTS_MAX do table.remove(applicants, 1) end
    return r
end
-- kills total 0 = first time here; unknown kills is not first time
local function firstTime(r) if not r.kills then return false end local n = 0; for _, v in ipairs(r.kills) do n = n + v end return n == 0 end

-- applicants not yet answered, best score first (unknown scores last)
function C.Applicants()
    sweepApplicants()
    local out = {}
    for _, r in ipairs(applicants) do
        if r.state ~= "declined" then r.firstTime = firstTime(r); out[#out + 1] = r end
    end
    local LB = ns.LFGBadges
    if C.Enabled() and LB and LB.EventApplicants then for _, r in ipairs(LB.EventApplicants()) do out[#out + 1] = r end end -- F412: Raid-Helper sign-ups
    table.sort(out, function(a, b)
        local x, y = a.score or -1, b.score or -1
        if x ~= y then return x > y end
        return a.t < b.t
    end)
    return out
end
local function find(id) for _, r in ipairs(applicants) do if r.id == id then return r end end end
function C.Decline(id)
    if tostring(id):sub(1, 3) == "ev:" and ns.LFGBadges then if not C.Enabled() then return nil, "off" end return ns.LFGBadges.DeclineSignup(id) end
    local r = find(id)
    if not r then return nil, "gone" end
    r.state = "declined"
    C.Enqueue("D|" .. tostring(r.appId), r.from); kick()
    return true
end
C.invite = function(name)
    local f = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
    return (pcall(f, name))
end
-- one click = one invite. The id is a record, never a row position, and the leader is read again right now.
function C.Invite(id)
    if tostring(id):sub(1, 3) == "ev:" and ns.LFGBadges then if not C.Enabled() then return nil, "off" end return ns.LFGBadges.InviteSignup(id) end
    local r = find(id)
    if not r then return nil, "that applicant is gone" end
    if r.state ~= "new" then return nil, "already answered" end
    if not listedLeader() then return nil, "you are not the leader of a listing" end
    if inCombat() then return nil, "in combat" end
    local queued, why = C.Enqueue("V|" .. tostring(r.appId) .. "|" .. tostring(r.roles or "?"), r.from) -- the role goes first: the game's invite carries none
    if not queued then return nil, why .. ": try again in a moment" end
    C.Pump()
    local ok = C.invite(r.from)
    if ok then r.state = "invited" end
    return ok and true or nil, ok and nil or "invite failed"
end

---------------------------------------------------------------- incoming addon whispers
function C.OnAddon(prefix, text, channel, sender)
    if not (safe(prefix) and safe(text) and safe(channel) and safe(sender)) then return end
    if prefix ~= C.PREFIX or channel ~= "WHISPER" then return end
    if not C.Enabled() then return end -- free while off, nothing answered without consent
    if type(text) ~= "string" or type(sender) ~= "string" or #text > C.MSG_MAX then return end
    local kind, a, rest = text:match("^(%u)|([^|]*)|?(.*)$")
    if not kind or #a < 1 or #a > 12 or not a:match("^%w+$") then return end -- ids are short alphanumerics
    if kind == "Q" then
        local l = listedLeader()
        if not l or not rate(sender) then return end
        local card = C.OwnCard(l.wing or l.dkey or unk(rest), not C.guildMember(sender))
        if card then C.Enqueue("R|" .. a .. "|" .. C.EncodeCard(card, C.MSG_MAX - 12), sender); kick() end
    elseif kind == "R" then
        for k, r in pairs(leaders) do
            if C.SameName(k, sender) and a == r.nonce then
                r.state, r.t = "ok", now()
                local n = 0
                for _ in pairs(cards) do n = n + 1 end
                if n >= C.CARDS_MAX then cards = {} end
                cards[k] = C.DecodeCard(rest) or {}
                return
            end
        end
    elseif kind == "A" then
        if not listedLeader() then return end
        local t = now()
        for k, at in pairs(appAt) do if t - at > 2 then appAt[k] = nil end end
        if appAt[key(sender)] then return end -- one application per sender per 2 s
        local n = 0
        for _ in pairs(appAt) do n = n + 1 end
        if n >= 100 then return end
        appAt[key(sender)] = t
        local card = C.DecodeCard(rest)
        if not card then return end
        addApplicant(sender, a, card)
        C.Enqueue("K|" .. a, sender); kick()
        C.Draw()
    elseif kind == "W" then
        for i = #applicants, 1, -1 do if applicants[i].appId == a and C.SameName(applicants[i].from, sender) then table.remove(applicants, i) end end
    elseif kind == "K" or kind == "D" or kind == "V" then
        for _, ap in ipairs(C.apps) do
            if ap.id == a and C.SameName(ap.leader, sender) then ap.answer = kind == "K" and "acked" or (kind == "D" and "declined" or "invited") end
        end
    end
end

---------------------------------------------------------------- the board (reads only, never writes)
function C.Notice() return notice end
function C.Stale() return stale end
function C.SearchState() return search.state end
function C.Board() return board end

local function readOne(id)
    local info = pc(_G.C_LFGList.GetSearchResultInfo, id)
    if type(info) ~= "table" or not safe(info) then return nil end
    local lead, act, age, mem, del = info.leaderName, info.activityID, info.age, info.numMembers, info.isDelisted
    if not (safe(lead) and safe(act) and safe(age) and safe(mem) and safe(del)) then return nil end -- a secret field: skip the listing
    local row = { id = id, leader = type(lead) == "string" and lead or nil, activity = act, age = num(age) or 0, members = num(mem) or 0, delisted = del == true }
    -- 4.21 P4.1: leader detail and per-member rows from the extended result API; a secret field skips that value only
    local ln, ll, lc = pc(_G.C_LFGList.GetSearchResultLeaderInfo, id)
    if safe(ln) and type(ln) == "string" then row.leaderName = ln end
    if safe(ll) then row.leaderLevel = num(ll) end
    if safe(lc) then row.leaderClass = num(lc) end
    local ppl = {}
    for i = 1, math.min(row.members or 0, 25) do
        local pn, pl, pcid, pr = pc(_G.C_LFGList.GetSearchResultPlayerInfo, id, i)
        if safe(pn) and type(pn) == "string" then
            local m = { name = pn }
            if safe(pl) then m.level = num(pl) end
            if safe(pcid) then m.classId = num(pcid) end
            if safe(pr) then m.role = num(pr) end
            ppl[#ppl + 1] = m
        end
    end
    if #ppl > 0 then row.people = ppl end
    return row
end
-- 4.21 P4.1: the public board search/read is unblocked out of the box; C.Enabled() gates only the addon whispers
function C.Refresh()
    if lockdown() then
        stale, notice = true, "Chat restriction is on (boss fight): the group finder cards wait. Showing the last list."
        return
    end
    local L2 = _G.C_LFGList
    if not (L2 and L2.GetFilteredSearchResults) then return end
    local a, b = pc(L2.GetFilteredSearchResults)
    local ids = type(a) == "table" and a or (type(b) == "table" and b) or nil
    if not ids then return end
    stale, notice = false, nil
    local seen = {}
    for _, id in ipairs(ids) do
        local row = readOne(id)
        if row then
            seen[id] = true
            local at = boardIdx[id]
            if at then board[at] = row else board[#board + 1] = row; boardIdx[id] = #board end
            if row.leader then C.Ping(row.leader) end
        end
    end
    for _, row in ipairs(board) do if not seen[row.id] then row.delisted = true end end -- greyed in place, not removed
    while #board > 200 do
        local r = table.remove(board, 1); boardIdx[r.id] = nil
        for i, x in ipairs(board) do boardIdx[x.id] = i end
    end
end
-- fresh groups first (smallest age), delisted last, ties keep the board's order
function C.Sorted()
    local out, pos = {}, {}
    for i, r in ipairs(board) do out[i] = r; pos[r] = i end
    table.sort(out, function(a, b)
        if a.delisted ~= b.delisted then return not a.delisted end
        if a.age ~= b.age then return a.age < b.age end
        return pos[a] < pos[b]
    end)
    return out
end
-- redraw hooks: the Guild > Chat page (C.onDraw, set by Mount) and any number of other views (C.listeners, e.g. the Group Finder window)
C.listeners = {}
function C.Draw()
    if C.onDraw then pc(C.onDraw) end
    for _, f in ipairs(C.listeners) do pc(f) end
end
function C.Flush()
    timerSet = false
    if not dirty then return end
    dirty = false
    C.Refresh()
    C.Draw()
end
function C.OnEvent(ev)
    if ev == "LFG_LIST_SEARCH_RESULT_UPDATED" or ev == "LFG_LIST_SEARCH_RESULTS_RECEIVED" then
        if search.state == "searching" then search.state = "done" end
        dirty = true
        if not timerSet and _G.C_Timer then timerSet = true; _G.C_Timer.After(C.DEBOUNCE, C.Flush) end
    elseif ev == "LFG_LIST_SEARCH_FAILED" then
        search.state = "failed" -- the previous results stay
    elseif ev == "LFG_LIST_ACTIVE_ENTRY_UPDATE" then
        C.Draw()
    end
end
-- our own button's click (or a click-bound key) is the only thing that searches
function C.SearchClick()
    if lockdown() or inCombat() then return false end
    local t = now()
    if search.state == "searching" and search.at and t - search.at < C.SEARCH_WAIT then return false end
    if search.last and t - search.last < C.SEARCH_GAP then return false end
    local f = _G.C_LFGList and _G.C_LFGList.Search
    if type(f) ~= "function" then return false end
    search.state, search.at, search.last = "searching", t, t
    pcall(f, C.category or 1, 0)
    return true
end
function C.Sweep()
    local t = now()
    if search.state == "searching" and search.at and t - search.at >= C.SEARCH_WAIT then search.state = "timeout" end -- previous rows stay
    sweepApplicants()
    for i = #C.apps, 1, -1 do if t - C.apps[i].t > C.LIFE then table.remove(C.apps, i) end end
    for k, r in pairs(leaders) do if t - r.t > C.LIFE and r.state ~= "ok" then leaders[k] = nil end end
end

---------------------------------------------------------------- row decoration (post-hook; our own child frames)
local function newChild(row)
    local ok, f = pcall(function() return _G.CreateFrame and _G.CreateFrame("Frame", nil, row) end)
    if not ok or type(f) ~= "table" then return {} end
    local fs = pc(f.CreateFontString, f, nil, "OVERLAY", "GameFontHighlightSmall")
    if fs then pc(fs.SetPoint, fs, "RIGHT", f, "RIGHT", -4, 0); f.text = fs end
    pc(f.SetAllPoints, f, row)
    return f
end
function C.Decorate(row)
    if type(row) ~= "table" or not C.Enabled() then return end
    local id = row.resultID or row.searchResultID
    local f = C.rowFrames[row]
    if not f then f = newChild(row); C.rowFrames[row] = f end
    local r = id and board[boardIdx[id] or 0]
    if not r then if f.text then pc(f.text.SetText, f.text, "") end return end
    local card = r.leader and C.CardOf(r.leader)
    local txt = card and card.score and string.format("GS %.0f", card.score / 10) or ""
    if r.leader and C.CanWhisper(r.leader) then txt = txt .. " (no TorporSim)" end
    local LB = ns.LFGBadges
    local chips = LB and LB.RowLine and LB.RowLine(r.activity) or ""
    if chips ~= "" then txt = txt .. (txt ~= "" and "  " or "") .. chips end -- F412: needs quest / drops your BiS / route chips
    if f.text then pc(f.text.SetText, f.text, txt) end
    if row.SetAlpha then pc(row.SetAlpha, row, r.delisted and 0.5 or 1) end -- dimmed, never removed
end

C.hooked = false
local ev
-- 4.21 P4.1: the Blizzard vanilla-style board auto-loads out of combat so the public search has a UI to click
function C.LoadBlizzard()
    if inCombat() then return false end
    local f = _G.LoadAddOn
    if type(f) ~= "function" then return false end
    pc(f, "Blizzard_GroupFinder_VanillaStyle")
    return true
end
function C.Enable()
    C.LoadBlizzard()
    if not C.Enabled() or C.hooked then return end
    local function hook()
        if C.hooked or type(_G.hooksecurefunc) ~= "function" or type(_G.LFGBrowseSearchEntry_Update) ~= "function" then return end
        C.hooked = true
        _G.hooksecurefunc("LFGBrowseSearchEntry_Update", function(row) C.Decorate(row) end)
    end
    hook()
    if not ev and _G.CreateFrame then
        local ok, f = pcall(_G.CreateFrame, "Frame")
        if ok and type(f) == "table" then
            ev = f
            for _, e in ipairs({ "LFG_LIST_SEARCH_RESULT_UPDATED", "LFG_LIST_SEARCH_FAILED", "LFG_LIST_ACTIVE_ENTRY_UPDATE", "CHAT_MSG_ADDON", "ADDON_LOADED" }) do
                pcall(f.RegisterEvent, f, e)
            end
            pcall(f.SetScript, f, "OnEvent", function(_, e, a1, a2, a3, a4)
                if e == "CHAT_MSG_ADDON" then C.OnAddon(a1, a2, a3, a4)
                elseif e == "ADDON_LOADED" then if a1 == "Blizzard_GroupFinder_VanillaStyle" then hook() end
                else C.OnEvent(e) end
            end)
        end
    end
    pc(_G.C_ChatInfo and _G.C_ChatInfo.RegisterAddonMessagePrefix, C.PREFIX)
end

---------------------------------------------------------------- Settings > Privacy rows (per character)
C.SETTING_ROWS = {
    { "on", "Group finder cards on this character (apply and applicant cards)" },
    { "score", "Cards: share my gear score", "share" }, { "bis", "Cards: share my BiS have/total for the dungeon", "share" },
    { "kills", "Cards: share my boss kills there", "share" }, { "quests", "Cards: share the dungeon quests I still need", "share" },
    { "shareStrangers", "Cards: also share these with leaders outside my guild" },
}
function C.GetSetting(k, group) local d = cdb(); if group then return d[group][k] == true end return d[k] == true end
function C.SetSetting(k, v, group)
    local d = cdb()
    if group then d[group][k] = v and true or false else d[k] = v and true or false end
    if k == "on" and v then C.Enable() end
end

---------------------------------------------------------------- John tools (no names, no private data)
local function tools()
    local T = ns.Tools
    if not (T and T.Register) then return end
    T.Register("lfg.board", { kind = "read", desc = "Group finder board state (counts only)", returns = "{listings, delisted, stale, search}",
        run = function() local d = 0; for _, r in ipairs(board) do if r.delisted then d = d + 1 end end
            return { listings = #board, delisted = d, stale = stale, search = search.state } end })
    T.Register("lfg.applicants", { kind = "read", desc = "Applicants of my group listing, best score first, no names", returns = "{n, top = [{cls, score, bis, kills, first}]}",
        run = function()
            local l, out = C.Applicants(), {}
            for i = 1, math.min(5, #l) do
                local r, k = l[i], 0
                for _, v in ipairs(r.kills or {}) do k = k + v end
                out[i] = { cls = r.cls, score = r.score and math.floor(r.score / 10) or nil, bis = r.bis and (r.bis[1] .. "/" .. r.bis[2]) or nil,
                    kills = r.kills and k or nil, first = r.firstTime or nil }
            end
            return { n = #l, top = out }
        end })
    T.Register("lfg.withdraw_applications", { kind = "action", desc = "Withdraw my open applications to listed groups", returns = "{withdrawn}",
        run = function() local n = 0; for i = #C.apps, 1, -1 do if C.Withdraw(C.apps[i].id) then n = n + 1 end end return { withdrawn = n } end })
    T.Register("lfg.search_board", { kind = "prepare", desc = "Put a Search button in the John window (one click searches the group finder)",
        run = function() return { label = "Search group finder", click = function() C.SearchClick() end } end })
    T.Register("lfg.apply_listing", { kind = "prepare", desc = "Put an Apply button for listing number n of the board (fresh first) in the John window",
        args = { n = { type = "number", req = true, min = 1, max = 200 } },
        run = function(a)
            local row = C.Sorted()[math.floor(a.n)]
            if not (row and row.leader) then error("no such listing") end
            local who, id = row.leader, row.id
            return { label = "Apply to listed group " .. string.format("%.0f", a.n), click = function()
                local cur = board[boardIdx[id] or 0]
                if not (cur and cur.leader == who) or cur.delisted then return end -- the listing is read again at the click
                if C.CanApply(who) then C.Apply(who, nil, nil, "") else C.WhisperLeader(who) end
            end }
        end })
    T.Register("lfg.invite_applicant", { kind = "prepare", desc = "Put an Invite button for the best applicant in the John window",
        run = function()
            local top = C.Applicants()[1]
            if not top then error("no applicants") end
            local id = top.id
            return { label = "Invite best applicant", click = function() C.Invite(id) end } -- the record id, read again at the click
        end })
end
tools()

---------------------------------------------------------------- the Groups view in Guild > Chat (an Applicants toggle over the chat)
local function line(r)
    local p = { C.Label(r) }
    p[#p + 1] = r.score and string.format("GS %.0f", r.score / 10) or "GS ?"
    p[#p + 1] = r.bis and string.format("BiS %.0f/%.0f", r.bis[1], r.bis[2]) or "BiS ?"
    if r.kills then local k = 0; for _, x in ipairs(r.kills) do k = k + x end p[#p + 1] = string.format("%.0f kills", k) end
    if r.quests and #r.quests.need > 0 then p[#p + 1] = string.format("%.0f quests needed", #r.quests.need) end
    if r.firstTime then p[#p + 1] = "first time" end
    if r.signup then p[#p + 1] = "signed up" .. (r.event and (" for " .. r.event) or "") end
    local LB = ns.LFGBadges
    local ac = LB and LB.ApplicantLine and LB.ApplicantLine(r) or ""
    if ac ~= "" then p[#p + 1] = ac end
    return table.concat(p, "  ")
end
C.Line = line
-- one click on a row button: the leader strip (LFGLeader.lua, F415) answers when loaded, else F197's own Invite / Decline
function C.RowClick(what, r)
    local LL = ns.LFGLeader
    if LL and LL.RowClick then LL.RowClick(what, r)
    elseif r.rec and what == "inv" then C.Invite(r.rec.id)
    elseif r.rec and what == "dec" then C.Decline(r.rec.id) end
    C.Paint()
end
function C.Paint()
    local v = C.view
    if not v or not v.appPanel then return end
    local show = C.shown == true
    v.appPanel:SetShown(show)
    if v.chat then v.chat:SetShown(not show and not v.gmode and not v.players) end
    if v.appB then v.appB:SetText(show and "Chat" or "Applicants") end
    if not show then return end
    if ns.LFGLeader and ns.LFGLeader.PaintPanel then return ns.LFGLeader.PaintPanel(v, C) end -- F415: whispers and applications in one strip
    local list = C.Applicants()
    local FL, hidden = ns.LFGFilter, 0
    if FL and #list > 0 then -- F345: role, class, level, guild, score and marks; guildmates and liked players first, avoided last or hidden
        local items = {}
        for i, r in ipairs(list) do local it = FL.FromApplicant(r); it.rec = r; items[i] = it end
        local kept = {}
        for i, it in ipairs(FL.Apply(items, FL.Get())) do kept[i] = it.rec end
        hidden, list = #list - #kept, kept
    end
    if v.appFilter then v.appFilter.Refresh() end
    if not C.Enabled() then v.appHelp:SetText("Turn on group finder cards in Settings > Privacy to get applicant cards.")
    elseif #list == 0 then
        local ev = ns.LFGBadges and ns.LFGBadges.EventCards and ns.LFGBadges.EventCards()[1]
        v.appHelp:SetText(hidden > 0 and string.format("%.0f applicants hidden by the filters.", hidden) or listedLeader() and "No applicants yet." or (ev and ("Guild event: " .. ev.text .. " (John: sign up)")) or "List a group on the game's group finder to get applicants.")
    else v.appHelp:SetText(hidden > 0 and string.format("%.0f hidden by the filters", hidden) or "") end
    for i, r in ipairs(v.appRows) do
        local rec = list[i]
        r.rec = rec
        r:SetShown(rec ~= nil)
        if rec then
            r.text:SetText(line(rec))
            local tc = _G.CLASS_ICON_TCOORDS and rec.cls and _G.CLASS_ICON_TCOORDS[rec.cls]
            if tc then r.icon:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"); r.icon:SetTexCoord(tc[1], tc[2], tc[3], tc[4]) end
        end
    end
end
function C.Mount(v)
    local T = ns.Theme
    if not (T and T.Button and T.Text and _G.CreateFrame) then return end
    v.appB = T.Button(v.body, "Applicants", 80, function()
        C.shown = not C.shown
        if C.shown then -- one view in the chat's place: Groups and Players step aside
            local GC = ns.GuildChat
            if v.gmode and GC and GC.SetGroups then GC.SetGroups(false) end
            if v.players then v.players = false; v.psel = nil; if v.plist then v.plist.show(false) end; if v.hint then v.hint:Hide() end; if v.playersB then v.playersB:SetText("Players") end end
        end
        C.Paint()
    end, false, 18)
    if v.gOn then v.appB:SetPoint("TOPRIGHT", v.gOn, "TOPLEFT", -6, 0) else v.appB:SetPoint("TOPLEFT", v.body, "TOPLEFT", 0, 0) end -- clear of the Groups heading
    v.appB.tip = "Players who applied to your group listing (TorporSim cards), best score first"
    local panel = _G.CreateFrame("Frame", nil, v.body)
    local GC = ns.GuildChat -- 4.20.1: between the channel rail and the roster
    panel:SetPoint("TOPLEFT", v.body, "TOPLEFT", GC and GC.RAILW and (GC.RAILW + 8) or 0, -22); if v.rcol then panel:SetPoint("BOTTOMRIGHT", v.rcol, "BOTTOMLEFT", -10, 0) else panel:SetPoint("BOTTOMRIGHT", v.body, "BOTTOMRIGHT", -((GC and GC.ROSTERW or 220) + 10), 0) end
    v.appPanel, v.appRows = panel, {}
    v.appHelp = T.Text(panel, "", T.C.muted); v.appHelp:SetPoint("BOTTOMLEFT", 4, 4)
    v.leadSlots = T.Text(panel, "", T.C.gold); v.leadSlots:SetPoint("TOPLEFT", 4, -2) -- F415: Tank 0/1, Heal 1/1, DPS 2/3
    local FL = ns.LFGFilter
    if FL and FL.Mount then
        v.appFilter = FL.Mount(panel, function() C.Paint() end)
        if v.appFilter then v.appFilter:SetPoint("TOPLEFT", 0, -22); v.appFilter:SetPoint("RIGHT", panel, "RIGHT", 0, 0) end
    end
    for i = 1, 10 do
        local r = _G.CreateFrame("Frame", nil, panel)
        r:SetHeight(20); r:SetPoint("TOPLEFT", panel, "TOPLEFT", 0, -(i - 1) * 22 - 48); r:SetPoint("RIGHT", panel, "RIGHT", 0, 0)
        r.text = T.Text(r, "", T.C.text); r.text:SetPoint("LEFT", 24, 0)
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(16, 16); r.icon:SetPoint("LEFT", 4, 0)
        r.inv = T.Button(r, "Invite", 50, function() C.RowClick("inv", r) end, true, 18); r.inv:SetPoint("RIGHT", -112, 0)
        r.dec = T.Button(r, "Decline", 50, function() C.RowClick("dec", r) end, false, 18); r.dec:SetPoint("RIGHT", -56, 0)
        r.hold = T.Button(r, "Hold", 50, function() C.RowClick("hold", r) end, false, 18); r.hold:SetPoint("RIGHT", 0, 0)
        r.hold.tip = "Pin this card, nothing is sent"
        v.appRows[i] = r
    end
    C.onDraw = C.Paint
    C.view = v
    C.Paint()
end
C.Reset()
C.Enable()
return C
