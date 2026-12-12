-- TorporSim Chat (F417): the bridge, the conversation model, the swap with Blizzard's chat and the send target. ChatView.lua draws it.
-- Window-replacement pattern: Blizzard's ChatFrames keep running, hidden (alpha 0 + mouse off, never Hide, never unregistered); each
-- finished line is copied in by a hooksecurefunc post-hook on every permanent ChatFrameN:AddMessage and deduped by line ID. Blizzard's
-- own edit box sits in our composer; we only write its attributes (chat type, target) and only the player's Enter sends: nothing in
-- this file calls a send function. Secret values: issecretvalue on every value; a secret line is kept as one opaque record, drawn
-- as it is, never grouped, parsed, searched or saved. Local only: chat text is never exported, shared, synced or sent to John.
-- Pure parts (dedupe, channel keys, names, mentions, targets, caches) take plain values so the tests run without a client.
-- Clean-room from the torpor-specs chat-window / chat-bridge / chat-view / chat-torporsim notes; no outside code.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.Chat = C

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function sec(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function str(v) return not sec(v) and type(v) == "string" and v ~= "" and v or nil end
local function num(v) return not sec(v) and type(v) == "number" and v or nil end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function lower(s) return (tostring(s):lower()) end
local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end

C.HISTORY, C.TRIM_AT, C.SELECT_WAIT = 300, 360, 10

---------------------------------------------------------------- saved settings (per account, code defaults, wrong types ignored)
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.chat) ~= "table" then d.chat = {} end
    local c = d.chat
    for _, k in ipairs({ "targets", "feeds", "hidden", "view" }) do if type(c[k]) ~= "table" then c[k] = {} end end
    if type(c.sel) ~= "table" then c.sel = {} end
    if type(c.words) ~= "table" then c.words = {} end
    return c
end
C.Db = db

---------------------------------------------------------------- pure helpers
-- bounded name -> value map: the oldest entry goes when it passes the cap
function C.NewCache(cap)
    local m, order, head, n = {}, {}, 1, 0
    local o = {}
    function o.Set(k, v)
        if k == nil then return end
        if m[k] == nil then
            n = n + 1; order[#order + 1] = k
            while n > cap do
                local old = order[head]; order[head] = nil; head = head + 1
                if m[old] ~= nil then m[old] = nil; n = n - 1 end
            end
        end
        m[k] = v
    end
    function o.Get(k) return m[k] end
    function o.Size() return n end
    return o
end

-- two rolling sets (current + previous, swap at `cap`): memory stays flat. Seen(id) -> true when id was already there.
-- Only plain non-zero numbers are ids; a secret, zero or missing id is never a duplicate.
function C.NewDeduper(cap)
    local cur, prev, n = {}, {}, 0
    local d = {}
    function d.Seen(id)
        id = num(id)
        if not id or id == 0 then return false end
        if cur[id] or prev[id] then return true end
        cur[id] = true; n = n + 1
        if n >= cap then prev, cur, n = cur, {}, 0 end
        return false
    end
    function d.Size() local c = 0; for _ in pairs(cur) do c = c + 1 end; for _ in pairs(prev) do c = c + 1 end; return c end
    return d
end

-- Blizzard's own chat timestamp at the line start ("12:05 ", "12:05:33 PM "): we draw our own time
function C.StripTimestamp(text)
    local s = text:gsub("^%d%d?:%d%d:?%d?%d?%s*[APap][Mm]%s?", ""):gsub("^%d%d?:%d%d:%d%d%s?", ""):gsub("^%d%d?:%d%d%s?", "")
    return s
end

local ALIAS = { services = "trade (services)" } -- the client's channel list and its chat events spell some channels two ways (probe in game)
local function cutChannel(name)
    local s = trim(name):gsub("^%d+%.%s*", ""):gsub("%s+%-%s+.*$", "")
    return trim(s)
end
function C.ChannelKey(name)
    name = tostring(name or "")
    if lower(name):find("^community:") then return "ch:" .. lower(name) end
    local s = lower(cutChannel(name))
    return "ch:" .. (ALIAS[s] or s)
end
function C.ChannelLabel(name)
    name = tostring(name or "")
    if lower(name):find("^community:") then
        local R = _G.ChatFrameUtil
        local label = (type(R) == "table" and pc(R.ResolveChannelName, name)) or pc(_G.ChatFrame_ResolveChannelName, name)
        return str(label) or name
    end
    return cutChannel(name)
end

local function sepChar() local s = _G.PLAYER_NAME_SURNAME_SEPARATOR; return type(s) == "string" and s ~= "" and s or " " end -- probe: the client's constant
local function words(name)
    local n = 0
    for _ in tostring(name):gsub(sepChar(), " "):gmatch("%S+") do n = n + 1 end
    return n
end
-- the candidate with the most words ("First Surname" beats "First"); a tie goes to the longer string, then the first one
function C.PickFullName(cands)
    local best, bw
    for _, c in ipairs(cands) do
        c = str(c)
        if c then
            local w = words(c)
            if not best or w > bw or (w == bw and #c > #best) then best, bw = c, w end
        end
    end
    return best
end

-- first player link in a finished line -> { name, target, linkName, body }; nil keeps the record a plain line
function C.SplitSpeech(text)
    if not str(text) then return nil end
    local pos = 1
    while true do
        local s, e, ltype, data, label = text:find("|H(%a+):([^|]-)|h(.-)|h", pos)
        if not s then return nil end
        if ltype == "player" or ltype == "BNplayer" or ltype == "playerCommunity" then
            local rest = text:sub(e + 1)
            local colon = rest:find(":", 1, true)
            if not colon or colon > 70 then return nil end
            local name = label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%[%]]", "")
            return { name = trim(name), target = data, linkName = data:match("^[^:]+"), ltype = ltype, body = (rest:sub(colon + 1):gsub("^%s+", "")) }
        end
        pos = e + 1
    end
end

-- readable text: link labels kept, link data, colour and texture codes removed
function C.Readable(s)
    return (tostring(s):gsub("|H.-|h(.-)|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""))
end
-- your first name (3+ letters) anywhere, case-insensitive, or an alert word as a whole word (plural s allowed)
function C.IsMention(body, first, list)
    if not str(body) then return false end
    local t = lower(C.Readable(body))
    if str(first) and #first >= 3 and t:find(lower(first), 1, true) then return true end
    for _, w in ipairs(list or {}) do
        w = lower(w)
        if #w >= 2 and t:find("%f[%w]" .. w:gsub("%p", "%%%0") .. "s?%f[%W]") then return true end
    end
    return false
end

---------------------------------------------------------------- send target
local function clientName(n) return (trim(n):gsub(" ", "-")) end
function C.SelKey(sel)
    local k = {}
    for _, c in ipairs(sel) do k[#k + 1] = c.key end
    table.sort(k)
    return table.concat(k, "|")
end
-- ctx: { inGuild, inGroup, inRaid, inInstance, officer (false = not an officer), channels = { [convKey] = number } }
-- -> { chatType, tellTarget?, channelTarget? }. One conversation sends there, anything else is Say; an unusable target is Say.
function C.ResolveTarget(sel, ctx)
    local SAY = { chatType = "SAY" }
    if #sel ~= 1 then return SAY end
    local c, k = sel[1], sel[1].key
    if c.feed then return SAY end
    if k == "guild" then return ctx.inGuild and { chatType = "GUILD" } or SAY end
    if k == "officer" then return (ctx.inGuild and ctx.officer ~= false) and { chatType = "OFFICER" } or SAY end
    if k == "party" then return ctx.inGroup and { chatType = "PARTY" } or SAY end
    if k == "raid" then return ctx.inRaid and { chatType = "RAID" } or SAY end
    if k == "instance" then return ctx.inInstance and { chatType = "INSTANCE_CHAT" } or SAY end
    if k:find("^ch:") then
        local n = ctx.channels and ctx.channels[k]
        return n and { chatType = "CHANNEL", channelTarget = n } or SAY
    end
    if c.group == "whispers" or k:find("^w:") then
        local p = c.tell or c.partner
        if not p then return SAY end
        if c.bn then return { chatType = "BN_WHISPER", tellTarget = p } end
        return { chatType = "WHISPER", tellTarget = clientName(p) }
    end
    return SAY
end
-- a remembered target (the player typed /g) is used only while it still works
function C.Usable(t, ctx)
    if type(t) ~= "table" then return false end
    local ty = t.chatType
    if ty == "SAY" or ty == "YELL" or ty == "EMOTE" then return true end
    if ty == "GUILD" then return ctx.inGuild and true or false end
    if ty == "OFFICER" then return (ctx.inGuild and ctx.officer ~= false) and true or false end
    if ty == "PARTY" then return ctx.inGroup and true or false end
    if ty == "RAID" or ty == "RAID_WARNING" then return ctx.inRaid and true or false end
    if ty == "INSTANCE_CHAT" then return ctx.inInstance and true or false end
    if ty == "CHANNEL" then
        for _, n in pairs(ctx.channels or {}) do if n == t.channelTarget then return true end end
        return false
    end
    if ty == "WHISPER" or ty == "BN_WHISPER" then return str(t.tellTarget) and true or false end
    return false
end

---------------------------------------------------------------- state
local S -- everything that resets together
local hooked = setmetatable({}, { __mode = "k" })
local saved = setmetatable({}, { __mode = "k" }) -- our weak table of Blizzard frames' own alpha/mouse (never a field on their frames)

local BUILTIN = {
    say = { label = "Say", tag = "S", group = "channels", order = 1, tip = "Everyone near you. Talk here: /s" },
    guild = { label = "Guild", tag = "G", group = "social", order = 1, tip = "Your guild. Talk here: /g" },
    officer = { label = "Officers", tag = "O", group = "social", order = 2, tip = "Guild officers. Talk here: /o" },
    party = { label = "Party", tag = "P", group = "social", order = 3, tip = "Your party. Talk here: /p" },
    raid = { label = "Raid", tag = "R", group = "social", order = 4, tip = "Your raid. Talk here: /raid" },
    instance = { label = "Instance", tag = "I", group = "social", order = 5, tip = "Instance group chat. Talk here: /i" },
    loot = { label = "Loot", tag = "L", group = "feeds", order = 1, feed = true, tip = "Loot, money, skills and currency. Read only" },
    system = { label = "System", tag = "!", group = "feeds", order = 2, feed = true, tip = "Game notices and other text. Read only" },
    torpor = { label = "TorporSim", tag = "T", group = "feeds", order = 3, feed = true, tip = "TorporSim and John status lines. Click one to open John. Read only" },
    hidden = { label = "Hidden", tag = "-", group = "feeds", order = 9, feed = true, hidden = true },
}
local GROUP_ORDER = { channels = 1, social = 2, whispers = 3, feeds = 4 }
C.GROUPS = { "channels", "social", "whispers", "feeds" }

local function initState()
    S = { convs = {}, seq = 0, errors = 0, said = {}, dupes = 0, lines = 0, sel = {}, pending = {}, clock = 0, clicked = false,
        dedupe = C.NewDeduper(400), heardA = {}, heardB = {}, heardN = 0, classes = C.NewCache(2000), levels = C.NewCache(2000),
        decisions = {}, motd = {}, dirty = false, written = nil, acc = 0, creepAcc = 0, hiddenList = nil, me = nil, frames = 0 }
end
initState()
function C.Reset() initState() end

-- a conversation that is not registered yet (used to test a target before creating anything)
local function makeConv(key)
    local b = BUILTIN[key] or {}
    local c = { key = key, label = b.label or key, tag = b.tag or key:sub(1, 2):upper(), group = b.group or "channels", order = b.order or 20,
        topic = b.tip, feed = b.feed, hidden = b.hidden, history = {}, unread = 0, mention = 0, notjoined = false }
    if key:find("^w:") then c.group, c.order = "whispers", 1; c.closed = false end
    return c
end
function C.NewConv(key) return makeConv(key) end
function C.Conv(key) return S.convs[key] end
function C.Convs() local t = {}; for _, c in pairs(S.convs) do t[#t + 1] = c end; return t end
function C.Ensure(key, spec)
    local c = S.convs[key]
    if not c then
        c = makeConv(key)
        if db().hidden[key] then c.hidden = true end
        S.convs[key] = c
        if ns.ChatHistory and ns.ChatHistory.OnConv then pc(ns.ChatHistory.OnConv, c) end -- F418: its newest saved lines come back (old)
    end
    for k, v in pairs(spec or {}) do c[k] = v end
    return c
end

function C.List()
    local out = {}
    for _, c in pairs(S.convs) do if not c.hidden and not c.closed and c.key ~= "hidden" then out[#out + 1] = c end end
    table.sort(out, function(a, b)
        local ga, gb = GROUP_ORDER[a.group] or 9, GROUP_ORDER[b.group] or 9
        if ga ~= gb then return ga < gb end
        if a.order ~= b.order then return a.order < b.order end
        return lower(a.label) < lower(b.label)
    end)
    return out
end

function C.SetHidden(key, on)
    local c = S.convs[key]
    if not c then return false end
    if on then
        local others = 0
        for _, x in ipairs(C.List()) do if x.key ~= key then others = others + 1 end end
        if others == 0 then return false end -- never hide the last visible one
    end
    c.hidden = on and true or nil
    db().hidden[key] = on and true or nil
    return true
end
function C.CloseDM(key)
    local c = S.convs[key]
    if c and c.group == "whispers" then c.closed = true end
end

---------------------------------------------------------------- own identity, class and level memory
function C.RefreshMe()
    local first, sur = pc(_G.UnitNameUnmodified, "player")
    if type(first) ~= "string" or first == "" then first = pc(_G.UnitName, "player") end
    if not str(first) then S.me = nil; return end
    sur = str(sur)
    S.me = { first = first, full = sur and (first .. " " .. sur) or first }
end
function C.MyFirst() if not S.me then C.RefreshMe() end; return S.me and S.me.first end
function C.MyFull() if not S.me then C.RefreshMe() end; return S.me and S.me.full end
function C.NoteLevel(name, lvl) if str(name) and num(lvl) and lvl > 0 then S.levels.Set(lower(name), lvl) end end
function C.NoteClass(name, class) if str(name) and str(class) then S.classes.Set(lower(name), class) end end
function C.Class(name) return str(name) and S.classes.Get(lower(name)) or nil end
function C.Level(name) return str(name) and S.levels.Get(lower(name)) or nil end
function C.NameDecisions() return S.decisions end

local function guidInfo(guid)
    if not str(guid) then return nil end
    local cls, file, _, _, _, name, realm = pc(_G.GetPlayerInfoByGUID, guid)
    return str(file), str(name), str(realm)
end

---------------------------------------------------------------- feed rules
local FEEDS = {
    npc = { default = "say", opts = { "say", "system", "hide" }, ev = { "MONSTER_SAY", "MONSTER_YELL", "MONSTER_EMOTE", "MONSTER_WHISPER", "MONSTER_PARTY" } },
    xp = { default = "loot", opts = { "loot", "system", "hide" }, ev = { "COMBAT_XP_GAIN", "COMBAT_HONOR_GAIN", "COMBAT_FACTION_CHANGE" } },
    ach = { default = "system", opts = { "system", "loot", "hide" }, ev = { "ACHIEVEMENT" } },
    guildloot = { default = "guild", opts = { "guild", "system", "hide" }, ev = { "GUILD_ITEM_LOOTED" } },
    afk = { default = "dm", opts = { "dm", "system" }, ev = { "AFK", "DND" } },
    notice = { default = "system", opts = { "system", "hide" }, ev = { "CHANNEL_NOTICE", "CHANNEL_NOTICE_USER", "CHANNEL_JOIN", "CHANNEL_LEAVE" } },
    boss = { default = "system", opts = { "system", "hide" }, ev = { "RAID_BOSS_EMOTE", "RAID_BOSS_WHISPER", "BG_SYSTEM_NEUTRAL", "BG_SYSTEM_ALLIANCE", "BG_SYSTEM_HORDE" } },
    -- "torporsim": TorporSim's own lines (ChatSocial.IsOwn) get their own feed, other addons' text stays in System (F420)
    addon = { default = "torporsim", opts = { "torporsim", "system", "hide" }, ev = {} },
}
C.FEEDS = FEEDS
local FEED_OF = {}
for k, f in pairs(FEEDS) do for _, e in ipairs(f.ev) do FEED_OF[e] = k end end
function C.FeedRule(kind)
    local f, v = FEEDS[kind], db().feeds[kind]
    if not f then return "system" end
    for _, o in ipairs(f.opts) do if o == v then return v end end
    return f.default
end
function C.SetFeedRule(kind, opt)
    if not FEEDS[kind] then return false end
    if opt ~= nil then
        local ok
        for _, o in ipairs(FEEDS[kind].opts) do if o == opt then ok = true end end
        if not ok then return false end
    end
    db().feeds[kind] = opt
    return true
end

local SPEECH = { SAY = "say", YELL = "say", GUILD = "guild", OFFICER = "officer", PARTY = "party", PARTY_LEADER = "party", PARTY_GUIDE = "party",
    RAID = "raid", RAID_LEADER = "raid", RAID_WARNING = "raid", INSTANCE_CHAT = "instance", INSTANCE_CHAT_LEADER = "instance" }
local LINES = { EMOTE = "say", TEXT_EMOTE = "say", GUILD_ACHIEVEMENT = "guild", LOOT = "loot", MONEY = "loot", SKILL = "loot", CURRENCY = "loot",
    TRADESKILLS = "loot", PET_INFO = "loot", OPENING = "loot", SYSTEM = "system" }
local WHISPERS = { WHISPER = true, WHISPER_INFORM = true, BN_WHISPER = true, BN_WHISPER_INFORM = true }
local HEARD = { "LOOT", "MONEY", "CURRENCY", "SKILL", "TRADESKILLS", "OPENING", "PET_INFO", "COMBAT_XP_GAIN", "COMBAT_HONOR_GAIN",
    "COMBAT_FACTION_CHANGE", "SYSTEM" }

---------------------------------------------------------------- channels
-- the client's joined list -> { [convKey] = { num, name } } (GetChannelList returns id, name, disabled triples; probe on Forever)
function C.ReadChannels()
    local t = pc(function() return { _G.GetChannelList() } end)
    local out = {}
    if type(t) ~= "table" then return out end
    for i = 1, #t, 3 do
        local id, name = num(t[i]), str(t[i + 1])
        if id and name then out[C.ChannelKey(name)] = { num = id, name = name } end
    end
    return out
end
function C.RefreshChannels()
    local joined = C.ReadChannels()
    for key, j in pairs(joined) do
        local c = C.Ensure(key, { label = C.ChannelLabel(j.name), tag = C.ChannelLabel(j.name):sub(1, 2):upper(), group = "channels", order = 10 + j.num })
        c.notjoined, c.number, c.topic = false, j.num, j.num .. ". " .. j.name
        c.tip = "Talk here from anywhere: /" .. j.num
    end
    for key, c in pairs(S.convs) do if key:find("^ch:") and not joined[key] then c.notjoined = true end end
    C.dirtyList = true
end

local function channelConv(args, text)
    local base = str(args[9]) or (str(args[4]) and cutChannel(args[4]))
    local n = num(args[8])
    if not base and n then
        for _, j in pairs(C.ReadChannels()) do if j.num == n then base = j.name end end
    end
    if not base then return C.Ensure("ch:channel", { label = "Channel", tag = "CH", group = "channels", order = 10 }) end
    local key = C.ChannelKey(base)
    local c = S.convs[key]
    if not c then
        local label = C.ChannelLabel(base)
        c = C.Ensure(key, { label = label, tag = label:sub(1, 2):upper(), group = "channels", order = 10 + (n or 50) })
        c.notjoined = false
    end
    return c
end

---------------------------------------------------------------- the model
local function isSelected(key) for _, k in ipairs(S.sel) do if k == key then return true end end return false end
function C.IsSelected(key) return isSelected(key) end
function C.SelKeys() local t = {}; for i, k in ipairs(S.sel) do t[i] = k end; table.sort(t); return table.concat(t, ",") end
function C.SelectedConvs()
    local out = {}
    for _, k in ipairs(S.sel) do if S.convs[k] then out[#out + 1] = S.convs[k] end end
    return out
end
function C.Selection() return S.sel end

function C.Saveable(rec) return rec and not rec.secret and not rec.test and true or false end

local function add(c, rec)
    S.seq = S.seq + 1
    rec.seq, rec.conv = S.seq, c.key
    local h = c.history
    h[#h + 1] = rec
    if ns.ChatHistory and ns.ChatHistory.Record then pc(ns.ChatHistory.Record, c, rec) end -- F418: the per-character archive
    if #h > C.TRIM_AT + (c.extra or 0) then
        local n = #h - C.HISTORY - (c.extra or 0)
        for i = 1, #h - n do h[i] = h[i + n] end
        for i = #h - n + 1, #h do h[i] = nil end
    end
    S.lines = S.lines + 1
    if not rec.old and not c.hidden and c.key ~= "hidden" and not isSelected(c.key) then
        c.unread = c.unread + 1
        if rec.mention or (c.group == "whispers" and not rec.mine) then c.mention = c.mention + 1 end
    end
    if c.group == "whispers" and not rec.mine and not rec.old then c.closed = false end
    C.dirtyList = true
    if ns.ChatView and ns.ChatView.OnRecord then pc(ns.ChatView.OnRecord, c, rec) end
    if ns.ChatAlerts and ns.ChatAlerts.OnRecord then pc(ns.ChatAlerts.OnRecord, c, rec) end
    if ns.GuildChat and ns.GuildChat.OnRecord then pc(ns.GuildChat.OnRecord, c, rec) end -- 4.20.1: the Guild > Chat page redraws
end
C.Add = add

local function readColour(r, g, b)
    if sec(r) or sec(g) or sec(b) or type(r) ~= "number" or type(g) ~= "number" or type(b) ~= "number" then return nil end
    return { r, g, b }
end

local typeNames
local function typeName(id)
    id = num(id)
    if not id then return nil end
    if not typeNames then
        typeNames = {}
        for k, v in pairs(type(_G.ChatTypeInfo) == "table" and _G.ChatTypeInfo or {}) do if type(v) == "table" and v.id then typeNames[v.id] = k end end
    end
    return typeNames[id]
end

-- the opaque record of a line with a secret value: drawn as it is, nothing read from it
local function opaque(text, colour, key, event)
    local c = C.Ensure(key, {})
    add(c, { time = now(), kind = "line", text = text, body = "", author = "", colour = colour, event = event, category = "secret", secret = true,
        mine = false, mention = false, old = false })
end

local function motdPrefix()
    local t = _G.GUILD_MOTD_TEMPLATE
    if type(t) ~= "string" then return nil end
    return t:match("^(.-)%%s")
end

local function finish(frame, text, r, g, b, typeID, ev, args, old)
    local colour = readColour(r, g, b)
    -- where does it go
    local key, kind, cat, feed = nil, "line", nil, nil
    if SPEECH[ev] then key, kind = SPEECH[ev], "speech"
    elseif ev == "CHANNEL" or ev == "COMMUNITIES_CHANNEL" then kind = "speech"
    elseif WHISPERS[ev] then kind = "speech"
    elseif LINES[ev] then key = LINES[ev]; cat = ev:lower()
    elseif FEED_OF[ev] then feed = FEED_OF[ev]; cat = feed
    elseif ev == nil then feed = "addon"; cat = "addon"
    else key = "system" end
    if key == "system" and ev == "SYSTEM" then
        local p = motdPrefix()
        local plain = text:gsub("^|c%x%x%x%x%x%x%x%x", "")
        if p and p ~= "" and plain:sub(1, #p) == p then
            key, cat = "guild", "motd"
            if S.motd[plain] and now() - S.motd[plain] < 30 then return end
            S.motd[plain] = now()
        end
    end
    if ev and ev:find("^CHANNEL%d") or (not ev and typeID and (typeName(typeID) or ""):find("^CHANNEL%d")) then feed, cat, key = "notice", "notice", nil end
    local conv
    if feed then
        local rule = C.FeedRule(feed)
        if rule == "hide" then conv = C.Ensure("hidden", {})
        elseif rule == "dm" then key = "system"   -- the DM of the sender, resolved below for AFK/DND replies; else System
        elseif rule == "torporsim" then
            local X = ns.ChatSocial
            key = (feed == "addon" and X and X.IsOwn and X.IsOwn(text)) and "torpor" or "system"
        else key = rule end
    end
    -- speech: author, body, class, level
    local rec = { time = now(), kind = "line", text = text, body = text, author = "", colour = colour, event = ev, category = cat or ev,
        mine = false, mention = false, old = old and true or false, test = S.testing or nil, own = (key == "torpor") or nil }
    if kind == "speech" then
        local sp = C.SplitSpeech(text)
        local a2, guid = str(args and args[2]), args and args[12]
        if sp then
            local gc, gname, grealm = guidInfo(guid)
            local cands = {}
            for _, c in ipairs({ sp.name, sp.linkName or false, a2 or false, (gname and grealm) and (gname .. " " .. grealm) or gname or false }) do
                if c then cands[#cands + 1] = c end
            end
            local picked = C.PickFullName(cands) or sp.name
            S.decisions[#S.decisions + 1] = { cands = cands, picked = picked }
            if #S.decisions > 6 then table.remove(S.decisions, 1) end
            rec.kind, rec.body, rec.target, rec.ltype = "speech", sp.body, sp.target, sp.ltype
            rec.author = picked
            local cls = gc or S.classes.Get(lower(picked))
            if gc then S.classes.Set(lower(picked), gc) end
            rec.class = cls
            rec.level = C.Level(picked)
            local me, mf = C.MyFull(), C.MyFirst()
            if ev == "WHISPER_INFORM" or ev == "BN_WHISPER_INFORM" or (me and lower(picked) == lower(me)) or (mf and lower(picked) == lower(mf)) then
                rec.mine = true
            end
        end
        if ev == "CHANNEL" or ev == "COMMUNITIES_CHANNEL" then conv = channelConv(args or {}, text)
        elseif WHISPERS[ev] then
            local partner = rec.author ~= "" and rec.author or a2 or ""
            if ev == "WHISPER_INFORM" or ev == "BN_WHISPER_INFORM" then
                partner = a2 or (sp and sp.linkName) or partner
                local me = C.MyFull()
                if sp and me then rec.author = me end
            end
            local isBn = (ev == "BN_WHISPER" or ev == "BN_WHISPER_INFORM")
            local short = isBn and partner or (partner:match("^[^-]+") or partner)
            local pkey = short ~= "" and ((isBn and "w:bn:" or "w:") .. lower(short)) or "w:?"
            conv = C.Ensure(pkey, { label = short ~= "" and short or "?", partner = short, tell = partner ~= "" and partner or nil,
                tag = (short ~= "" and short or "?"):sub(1, 2):upper(), bn = isBn })
            if rec.author ~= "" and not rec.mine then rec.author = short end
        else conv = C.Ensure(key, {}) end
        if rec.kind == "speech" and not rec.mine and not old and not (conv.group == "whispers") then
            rec.mention = C.IsMention(rec.body, C.MyFirst(), db().words)
        end
    elseif not conv then
        conv = C.Ensure(key or "system", {})
    end
    if colour and not conv.colour then conv.colour = colour end
    add(conv, rec)
end

-- one line from a hooked AddMessage (or the backfill: old = true). Never raises.
local function ingest(frame, text, r, g, b, infoID, accessID, typeID, event, args, old)
    if C.test_error_hook then C.test_error_hook() end
    local a = type(args) == "table" and args or nil
    local isSecret = sec(text) or sec(event) or sec(typeID)
    if a and not isSecret then for _, i in ipairs({ 1, 2, 11, 12 }) do if sec(a[i]) then isSecret = true end end end
    local ev = (not sec(event)) and type(event) == "string" and event:gsub("^CHAT_MSG_", "") or nil
    if isSecret then
        local key = ev and (SPEECH[ev] or LINES[ev]) or "system"
        return opaque(text, readColour(r, g, b), key, ev)
    end
    if type(text) ~= "string" or text == "" then return end
    if a and S.dedupe.Seen(a[11]) then S.dupes = S.dupes + 1; return end
    text = C.StripTimestamp(text)
    if ev == nil then
        -- a nameless line (loot, system, notices, addon prints): its event may arrive a frame later; then match by text, then by chat type
        local function resolve()
            local e = S.heardA[text] or S.heardB[text] or typeName(typeID)
            if e then e = e:gsub("^CHAT_MSG_", "") end
            finish(frame, text, r, g, b, typeID, e, a, old)
        end
        if old or not (_G.C_Timer and _G.C_Timer.After) then return resolve() end
        _G.C_Timer.After(0, function() local ok, err = pcall(resolve); if not ok then C.Fail(err) end end)
        return
    end
    finish(frame, text, r, g, b, typeID, ev, a, old)
end

function C.Fail(err)
    S.errors = S.errors + 1
    local m = tostring(err):sub(1, 120)
    if not S.said[m] and S.errors <= 5 then S.said[m] = true; say("chat: " .. m) end
end
function C.Errors() return S.errors end
function C.OnLine(frame, text, r, g, b, infoID, accessID, typeID, event, args, old)
    local ok, err = pcall(ingest, frame, text, r, g, b, infoID, accessID, typeID, event, args, old)
    if not ok then C.Fail(err) end
end

-- a CHAT_MSG event for a line Blizzard may print without an event: remember text -> event
function C.OnEvent(event, text)
    if type(event) ~= "string" then return end
    if event == "PLAYER_ENTERING_WORLD" or event == "PLAYER_LEVEL_UP" then return C.RefreshMe() end
    local e = event:match("^CHAT_MSG_(.+)$")
    if e and str(text) then
        S.heardA[text] = e; S.heardN = S.heardN + 1
        if S.heardN >= 200 then S.heardB, S.heardA, S.heardN = S.heardA, {}, 0 end
    end
end

---------------------------------------------------------------- the hooks
function C.Install()
    local n = 0
    for i = 1, tonumber(_G.NUM_CHAT_WINDOWS) or 10 do
        local f = _G["ChatFrame" .. i]
        if type(f) == "table" and not hooked[f] and not f.isTemporary and type(f.AddMessage) == "function" then
            local name, _, _, _, _, _, shown, _, docked = pc(_G.GetChatWindowInfo, i)
            local open = (name == nil and _G.GetChatWindowInfo == nil) or shown == 1 or shown == true or (tonumber(docked) or 0) > 0
            if _G.GetChatWindowInfo == nil then open = true end
            if open and name ~= _G.COMBAT_LOG and type(_G.hooksecurefunc) == "function" then
                local ok = pcall(_G.hooksecurefunc, f, "AddMessage", function(self, ...) C.OnLine(self, ...) end)
                if ok then hooked[f] = true; n = n + 1; S.frames = S.frames + 1; C.Backfill(f) end
            end
        end
    end
    return n
end

-- the last ~150 lines a frame already holds, through the same path, marked old (no counts, no alerts)
function C.Backfill(f)
    if type(f.GetNumMessages) ~= "function" or type(f.GetMessageInfo) ~= "function" then return 0 end
    local total = pc(f.GetNumMessages, f) or 0
    local n = 0
    for i = math.max(1, total - 149), total do
        local text, r, g, b, infoID, accessID, typeID, event, args = pc(f.GetMessageInfo, f, i)
        if text ~= nil then C.OnLine(f, text, r, g, b, infoID, accessID, typeID, event, args, true); n = n + 1 end
    end
    return n
end

---------------------------------------------------------------- Blizzard's window: hidden, never Hide()
local function blizzFrames()
    local list = {}
    local function put(f) if type(f) == "table" and f.SetAlpha then list[#list + 1] = f end end
    for i = 1, tonumber(_G.NUM_CHAT_WINDOWS) or 10 do
        local f = _G["ChatFrame" .. i]
        put(f); put(_G["ChatFrame" .. i .. "Tab"])
        local bf = _G["ChatFrame" .. i .. "ButtonFrame"]
        put(bf)
        if type(bf) == "table" and bf.GetChildren then for _, ch in ipairs({ pc(function() return { bf:GetChildren() } end) or {} }) do for _, c2 in ipairs(ch) do put(c2) end end end
        if type(f) == "table" then put(f.ScrollBar); put(f.ScrollToBottomButton) end
    end
    for _, n in ipairs({ "GeneralDockManager", "ChatFrameMenuButton", "ChatFrameChannelButton", "ChatFrameToggleVoiceDeafenButton",
        "ChatFrameToggleVoiceMuteButton", "QuickJoinToastButton" }) do put(_G[n]) end
    return list
end
function C.HideBlizzard()
    if S.hiddenList then return end -- already hidden: keep the tracking as it is
    S.hiddenList = {} -- grows as frames are taken, so a failure half way can put back exactly those
    for _, f in ipairs(blizzFrames()) do
        if not saved[f] then
            saved[f] = { alpha = f.GetAlpha and f:GetAlpha() or 1, mouse = f.IsMouseEnabled and f:IsMouseEnabled(), wheel = true }
        end
        S.hiddenList[#S.hiddenList + 1] = f
        f:SetAlpha(0)
        if f.EnableMouse then f:EnableMouse(false) end
        if f.EnableMouseWheel then f:EnableMouseWheel(false) end
    end
    S.written, S.dirty = nil, true -- whatever was typed in Blizzard's chat is not ours: the first tick writes our selection's target
end
function C.ShowBlizzard()
    for _, f in ipairs(S.hiddenList or {}) do
        local s = saved[f]
        f:SetAlpha(s and s.alpha and s.alpha > 0 and s.alpha or 1)
        if f.EnableMouse then f:EnableMouse(not s or s.mouse ~= false) end
        if f.EnableMouseWheel then f:EnableMouseWheel(true) end
        saved[f] = nil
    end
    S.hiddenList, S.written = nil, nil
end
-- once a second while we replace: whatever Blizzard faded back in goes to 0 again
function C.Creep()
    for _, f in ipairs(S.hiddenList or {}) do if (f:GetAlpha() or 0) > 0 then f:SetAlpha(0) end end
end
function C.Replacing() return S.hiddenList ~= nil end

---------------------------------------------------------------- lockdown, context, edit box, target
function C.Lockdown()
    local I = _G.C_ChatInfo
    if type(I) ~= "table" or type(I.InChatMessagingLockdown) ~= "function" then return false end
    local ok, v = pcall(I.InChatMessagingLockdown)
    if not ok then return false end
    if sec(v) then return true end -- a secret answer counts as locked
    return v and true or false
end

function C.Context()
    local ctx = { inGuild = pc(_G.IsInGuild) and true or false, inGroup = pc(_G.IsInGroup) and true or false,
        inRaid = pc(_G.IsInRaid) and true or false, channels = {} }
    ctx.inInstance = pc(_G.IsInGroup, 2) and true or false
    local G = _G.C_GuildInfo
    if type(G) == "table" and type(G.IsGuildOfficer) == "function" then
        local v = pc(G.IsGuildOfficer)
        if v ~= nil then ctx.officer = v and true or false end
    end
    for k, j in pairs(C.ReadChannels()) do ctx.channels[k] = j.num end
    return ctx
end

function C.EditBox()
    local d = _G.DEFAULT_CHAT_FRAME
    return (type(d) == "table" and d.editBox) or _G.ChatFrame1EditBox
end
local function readAttrs(e)
    return { chatType = e:GetAttribute("chatType"), tellTarget = e:GetAttribute("tellTarget"), channelTarget = e:GetAttribute("channelTarget") }
end
local function same(a, b) return a.chatType == b.chatType and a.tellTarget == b.tellTarget and a.channelTarget == b.channelTarget end
function C.WriteTarget(e, t)
    e:SetAttribute("chatType", t.chatType); e:SetAttribute("stickyType", t.chatType)
    e:SetAttribute("tellTarget", t.tellTarget); e:SetAttribute("channelTarget", t.channelTarget)
    if type(_G.ChatEdit_UpdateHeader) == "function" then pcall(_G.ChatEdit_UpdateHeader, e)
    elseif type(_G.ChatFrameUtil) == "table" and type(_G.ChatFrameUtil.UpdateHeader) == "function" then pcall(_G.ChatFrameUtil.UpdateHeader, e) end
end
function C.Remembered(selKey)
    local t = db().targets[selKey]
    if type(t) ~= "table" then return nil end
    if t.chatType == "WHISPER" or t.chatType == "BN_WHISPER" then db().targets[selKey] = nil; return nil end -- a player name is never kept
    return t
end

local function writeNow()
    if not S.hiddenList then return false end -- Blizzard's chat in use: their edit box is theirs
    local e = C.EditBox()
    if not e or C.Lockdown() then return false end
    local sel, ctx = C.SelectedConvs(), C.Context()
    local rem = C.Remembered(C.SelKey(sel))
    local t = (rem and C.Usable(rem, ctx)) and rem or C.ResolveTarget(sel, ctx)
    C.WriteTarget(e, t)
    S.written, S.dirty = { chatType = t.chatType, tellTarget = t.tellTarget, channelTarget = t.channelTarget }, false
    return true
end
function C.FlushTarget() S.dirty = true; return writeNow() end

local function readBack()
    local e = C.EditBox()
    if not e or not S.written then return end
    local cur = readAttrs(e)
    if same(cur, S.written) or not cur.chatType then return end
    if cur.chatType == "WHISPER" or cur.chatType == "BN_WHISPER" then S.written = cur; return end -- a player name is never saved
    -- the player typed /g or a Tab switch: remember it for exactly this selection (clicking the selected row again forgets it)
    local k = C.SelKey(C.SelectedConvs())
    local targets = db().targets
    local n = 0
    for _ in pairs(targets) do n = n + 1 end
    if n > 100 and not targets[k] then for kk in pairs(targets) do targets[kk] = nil; break end end
    targets[k] = cur
    S.written, S.dirty = cur, true
end

function C.ResetTarget(selKey) db().targets[selKey] = nil; S.dirty = true end

---------------------------------------------------------------- selection
local function saveSel() local t = {}; for i, k in ipairs(S.sel) do t[i] = k end; db().sel = t end
local function clearCounts(c)
    c.newFrom = c.unread > 0 and (#c.history - c.unread + 1) or nil
    c.unread, c.mention = 0, 0
end
-- click semantics: one row shows only it; the same single row again forgets its send target; add = combined view toggle
function C.Select(key, addToggle)
    local c = C.Ensure(key, {})
    S.clicked, S.provisional = true, false
    if addToggle then
        if isSelected(key) then
            if #S.sel > 1 then for i, k in ipairs(S.sel) do if k == key then table.remove(S.sel, i); break end end end
        else S.sel[#S.sel + 1] = key end
    elseif #S.sel == 1 and S.sel[1] == key then C.ResetTarget(key)
    else S.sel = { key } end
    for _, k in ipairs(S.sel) do if S.convs[k] then clearCounts(S.convs[k]) end end
    S.dirty = true; C.dirtyList = true; C.dirtyView = true
    saveSel()
    return c
end
-- programmatic show (John, DM opening): no toggling
function C.Show(key)
    C.Ensure(key, {}); S.sel = { key }; S.clicked = true
    clearCounts(S.convs[key]); S.dirty = true; C.dirtyList = true; C.dirtyView = true; saveSel()
end

function C.RestoreSelection()
    S.sel, S.pending, S.clock, S.clicked, S.provisional = {}, {}, 0, false, false
    for _, k in ipairs(db().sel) do
        if type(k) == "string" then
            if S.convs[k] then S.sel[#S.sel + 1] = k else S.pending[#S.pending + 1] = k end
        end
    end
    if #S.sel == 0 then
        local k = S.convs.guild and "guild" or "system"
        C.Ensure(k, {}); S.sel = { k }; S.provisional = true
    end
    S.dirty = true; C.dirtyList = true; C.dirtyView = true
end
function C.TickSelection(dt)
    if S.clicked then S.pending = {}; return end
    S.clock = S.clock + (dt or 0)
    if S.provisional and S.convs.guild and #S.sel == 1 and S.sel[1] == "system" then S.sel = { "guild" }; S.dirty = true; C.dirtyView = true end
    local still = {}
    for _, k in ipairs(S.pending) do
        if S.convs[k] then
            if not isSelected(k) then S.sel[#S.sel + 1] = k end
            S.provisional = false
        else still[#still + 1] = k end
    end
    S.pending = still
    if #still > 0 and S.clock >= C.SELECT_WAIT then
        for _, k in ipairs(still) do
            local c = C.Ensure(k, { notjoined = k:find("^ch:") and true or nil })
            if not isSelected(k) then S.sel[#S.sel + 1] = k end
            c.notjoined = true
        end
        S.pending = {}
    end
    if #still ~= #S.pending or S.dirty then C.dirtyList = true; C.dirtyView = true end
end

---------------------------------------------------------------- baseline, DMs, tick
function C.Baseline()
    for _, k in ipairs({ "say", "loot", "system" }) do C.Ensure(k, {}) end
    if pc(_G.IsInGuild) then C.Ensure("guild", {}) end
    if pc(_G.IsInRaid) then C.Ensure("raid", {}) elseif pc(_G.IsInGroup) then C.Ensure("party", {}) end
    C.RefreshChannels()
end

local function activate(e) -- true when the edit box was opened, false when the call failed or does not exist
    local U = _G.ChatFrameUtil
    if type(U) == "table" and type(U.ActivateChat) == "function" then return (pcall(U.ActivateChat, e)) end
    if type(_G.ChatEdit_ActivateChat) == "function" then return (pcall(_G.ChatEdit_ActivateChat, e)) end
    return false
end

function C.OpenDM(name, bn)
    name = str(name)
    if not name then return false end
    if C.Lockdown() then say(L["Chat is locked right now: type /w "] .. name); return false end
    local isBn = bn and true or false
    local short = isBn and name or (name:match("^[^-]+") or name)
    local key = (isBn and "w:bn:" or "w:") .. lower(short) -- a Battle.net account and a character of the same name are two conversations
    local c = C.Ensure(key, { label = short, partner = short, tell = name, tag = short:sub(1, 2):upper(), bn = isBn })
    c.closed = false
    C.Show(key)
    local e = C.EditBox()
    if e then
        local t = C.ResolveTarget({ c }, C.Context())
        C.WriteTarget(e, t)
        if S.hiddenList then S.written, S.dirty = { chatType = t.chatType, tellTarget = t.tellTarget, channelTarget = t.channelTarget }, false end
        activate(e)
    end
    return true
end

-- word -> conversation for John's tools and /tsim chat: a built-in name, a channel by name, else a player (DM)
local WORDS = { guild = "guild", officer = "officer", officers = "officer", party = "party", raid = "raid", instance = "instance", say = "say",
    loot = "loot", system = "system" }
function C.FindKey(word)
    local w = lower(trim(word))
    if WORDS[w] then return WORDS[w] end
    local ck = C.ChannelKey(word)
    if S.convs[ck] then return ck end
    for k, c in pairs(S.convs) do if k:find("^ch:") and lower(c.label) == w then return k end end
    return nil
end

function C.Prepare(target, text)
    if type(text) ~= "string" or trim(text) == "" then error("empty text", 0) end
    if #text > 255 then error("text too long", 0) end
    if trim(text):sub(1, 1) == "/" then error("no slash commands", 0) end
    if text:find("|", 1, true) then error("no links or colour codes", 0) end
    if combat() then error("in combat", 0) end
    if C.Lockdown() then error("chat is locked right now", 0) end
    local e = C.EditBox()
    if not e then error("no edit box", 0) end
    if e:HasFocus() or (e:GetText() or "") ~= "" then error("the edit box is in use", 0) end
    local before = readAttrs(e)
    local key = C.FindKey(target)
    local t
    if key then
        local c = S.convs[key] or makeConv(key)
        t = C.ResolveTarget({ c }, C.Context())
        if key ~= "say" and t.chatType == "SAY" then error("that conversation cannot be written to now", 0) end
        C.Show(key)
    else
        local short = (str(target) or ""):match("^[^-]+") or target
        t = C.ResolveTarget({ { key = "w:" .. lower(short), group = "whispers", partner = short, tell = target } }, C.Context())
        if not C.OpenDM(target) then error("could not open the conversation", 0) end
    end
    -- stage exactly this target (a remembered one is for the player's own typing); the player's Enter sends
    if not activate(e) then
        -- put back what the open-DM path may have staged
        e:SetAttribute("chatType", before.chatType); e:SetAttribute("stickyType", before.chatType)
        e:SetAttribute("tellTarget", before.tellTarget); e:SetAttribute("channelTarget", before.channelTarget)
        if S.hiddenList then S.written, S.dirty = nil, true end -- the next tick rewrites our selection's target, saves nothing
        error("could not open the edit box", 0)
    end
    C.WriteTarget(e, t)
    if S.hiddenList then S.written, S.dirty = { chatType = t.chatType, tellTarget = t.tellTarget, channelTarget = t.channelTarget }, false end
    e:SetText(text)
    return true
end

function C.Tick(dt)
    dt = dt or 0
    C.TickSelection(dt)
    S.creepAcc = S.creepAcc + dt
    if S.creepAcc >= 1 then S.creepAcc = 0; if S.hiddenList then pcall(C.Creep) end end
    S.acc = S.acc + dt
    if S.acc >= 0.1 - 1e-6 then
        S.acc = 0
        if S.hiddenList and not C.Lockdown() then
            local ok, err = pcall(function() if S.dirty then writeNow() else readBack() end end)
            if not ok then C.Fail(err) end
        end
    end
    if ns.ChatSocial and ns.ChatSocial.Tick then pcall(ns.ChatSocial.Tick, dt) end
    if ns.ChatView and ns.ChatView.Tick then pcall(ns.ChatView.Tick, dt) end
    if ns.ChatAlerts and ns.ChatAlerts.Tick then pcall(ns.ChatAlerts.Tick, dt) end
end

function C.SetAlertWords(list)
    local out = {}
    for _, w in ipairs(list or {}) do
        if type(w) == "string" then
            w = lower(trim(w))
            if #w >= 2 and #w <= 32 and #out < 50 then out[#out + 1] = w end
        end
    end
    db().words = out
    C.dirtyView = true
end

function C.CopyText(rec)
    if rec.secret then return "[protected message]" end
    return (rec.author ~= "" and (rec.author .. ": ") or "") .. C.Readable(rec.body ~= "" and rec.body or rec.text)
end

---------------------------------------------------------------- the swap with Blizzard's chat (F306)
local OTHER_CHAT = { "Prat-3.0", "Chattynator", "Blizzcord", "ElvUI", "Glass", "WIM", "Chatter" }
local function otherChatAddon()
    local A = _G.C_AddOns
    local f = (type(A) == "table" and A.IsAddOnLoaded) or _G.IsAddOnLoaded
    if type(f) ~= "function" then return nil end
    for _, n in ipairs(OTHER_CHAT) do if pc(f, n) then return n end end
end
function C.ChatAside()
    local n = otherChatAddon()
    if n then return string.format(L["Another chat addon (%s) is loaded: TorporSim Chat stays off. Turn it on in Settings > Windows."], n) end
end
function C.RegisterSwap()
    if not ns.Swap then return end
    return ns.Swap.Register("chat", { frame = "ChatFrame1", label = L["chat"], mode = "fade",
        show = function()
            local V = ns.ChatView
            if not (V and V.Open) then error("the chat window is not loaded", 0) end
            V.Open() -- builds first: an error leaves Blizzard's chat untouched
            local ok, err = pcall(C.HideBlizzard)
            if not ok then pcall(C.ShowBlizzard); if V.Close then pcall(V.Close) end; error(err, 0) end
        end,
        hide = function()
            local V = ns.ChatView
            if V and V.Close then pcall(V.Close) end
            C.ShowBlizzard()
        end,
        stepAside = function() return C.ChatAside() end, reason = function() return C.ChatAside() end,
        tip = L["TorporSim Chat replaces the game's chat window. The game's chat keeps running, hidden, and this box brings it back."] })
end

---------------------------------------------------------------- slash commands (/tsim chat ...)
local SAMPLES = {
    party = { "CHAT_MSG_PARTY", "Testy Sample", "party sample line" }, raid = { "CHAT_MSG_RAID", "Testy Sample", "raid sample line" },
    whisper = { "CHAT_MSG_WHISPER", "Testy Sample", "whisper sample line" }, warning = { "CHAT_MSG_RAID_WARNING", "Testy Sample", "raid warning sample" }, channels = { "CHAT_MSG_CHANNEL", "Testy Sample", "channel sample line" },
}
function C.Test(kind)
    local order = SAMPLES[kind] and { kind } or { "party", "raid", "whisper", "channels" }
    S.testing = true
    for i, k in ipairs(order) do
        local ev, who, body = unpack(SAMPLES[k])
        local link = "|Hplayer:" .. who .. ":0:" .. ev:gsub("CHAT_MSG_", "") .. "|h[" .. who .. "]|h"
        local text = (k == "whisper" and (link .. " whispers: " .. body)) or (link .. ": " .. body)
        C.OnLine(nil, text, 1, 1, 1, nil, nil, 4, ev, { [1] = body, [2] = who, [8] = 1, [9] = "Test Channel", [11] = 0 })
    end
    S.testing = false
end
function C.DebugInfo() return { frames = S.frames, lines = S.lines, dupes = S.dupes, errors = S.errors } end

function C.Command(rest)
    rest = trim(rest or "")
    local verb, arg = rest:match("^(%a*)%s*(.-)$")
    verb = lower(verb or "")
    if verb == "blizzard" then
        if ns.Swap and ns.Swap.regs.chat then ns.Swap.SetUseBlizzard("chat", true); say(L["Using the game's chat. /tsim chat ours brings TorporSim Chat back."])
        else say(L["TorporSim Chat is not running."]) end
    elseif verb == "ours" then
        if ns.Swap and ns.Swap.regs.chat then ns.Swap.SetUseBlizzard("chat", false) else say(L["TorporSim Chat is not running."]) end
    elseif verb == "clear" then
        for _, c in pairs(S.convs) do c.history, c.unread, c.mention, c.newFrom = {}, 0, 0, nil end
        C.dirtyList, C.dirtyView = true, true
    elseif verb == "reset" then
        db().view = {}
        if ns.ChatView and ns.ChatView.ResetView then pc(ns.ChatView.ResetView) end
    elseif verb == "debug" then
        local d = C.DebugInfo()
        say(string.format("chat: %.0f frames hooked, %.0f lines, %.0f duplicates dropped, %.0f errors", d.frames, d.lines, d.dupes, d.errors))
    elseif verb == "names" then
        for _, d in ipairs(S.decisions) do say("name: " .. table.concat((function() local t = {}; for _, c in ipairs(d.cands) do t[#t + 1] = tostring(sec(c) and "?" or c) end; return t end)(), " / ") .. " -> " .. tostring(d.picked)) end
    elseif verb == "test" then C.Test(lower(arg))
    elseif verb == "alerts" then
        if ns.ChatAlerts then ns.ChatAlerts.Command(arg) else say(L["Chat alerts are not loaded."]) end
    elseif verb == "copy" or verb == "search" or verb == "history" then
        if ns.ChatHistory and ns.ChatHistory.Command then ns.ChatHistory.Command(verb, arg) else say(L["Chat history is not loaded."]) end
    elseif verb == "" then
        if ns.ChatView and ns.ChatView.ToggleSettings then pc(ns.ChatView.ToggleSettings) else say("/tsim chat [blizzard|ours|clear|reset|debug|names|test]") end
    else say("/tsim chat [blizzard|ours|clear|reset|debug|names|test]") end
end

---------------------------------------------------------------- John tools (F300): open and prepare. John never sends.
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("chat.open", { kind = "action", desc = "Open one of the player's chat conversations: guild, party, raid, say, loot, a channel name, or a player name for a DM",
        args = { conversation = { type = "string", req = true, max = 60 } }, run = function(a)
            local key = C.FindKey(a.conversation)
            if key then
                if not S.convs[key] then error("not found", 0) end
                C.Show(key)
                return true
            end
            if not C.OpenDM(a.conversation) then error("chat is locked: type /w yourself", 0) end
            return true
        end })
    TL.Register("chat.prepare", { kind = "action", desc = "Put a line of text in the chat edit box with its target set; the player reads it and presses Enter. John never sends",
        args = { target = { type = "string", req = true, max = 60 }, text = { type = "string", req = true, max = 255 } },
        run = function(a) return C.Prepare(a.target, a.text) end })
end

---------------------------------------------------------------- events
function C.Login()
    C.RefreshMe()
    C.Install()
    local T = _G.C_Timer
    if T and T.After then T.After(2, C.Install); T.After(6, C.Install) end
    if ns.ChatHistory and ns.ChatHistory.Restore then pc(ns.ChatHistory.Restore) end -- F418: this character's DMs, selection and targets
    C.Baseline(); C.RestoreSelection()
    C.RegisterSwap()
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        local ev = { "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP", "UPDATE_CHAT_WINDOWS", "CHANNEL_UI_UPDATE", "CHAT_MSG_CHANNEL_NOTICE",
            "ZONE_CHANGED_NEW_AREA", "GROUP_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE", "ADDON_RESTRICTION_STATE_CHANGED" }
        for _, h in ipairs(HEARD) do ev[#ev + 1] = "CHAT_MSG_" .. h end
        for _, e in ipairs(ev) do pcall(f.RegisterEvent, f, e) end
        local booted
        f:SetScript("OnEvent", function(_, e, ...)
            if e == "PLAYER_LOGIN" then booted = true; local ok, err = pcall(C.Login); if not ok then C.Fail(err) end; return end
            if e:find("^CHAT_MSG_") and e ~= "CHAT_MSG_CHANNEL_NOTICE" then return C.OnEvent(e, ...) end
            if not booted then return end
            local T = _G.C_Timer
            if e == "PLAYER_ENTERING_WORLD" then C.RefreshMe(); if T and T.After then T.After(2, C.Install); T.After(6, C.Install) end; pcall(C.Install)
            elseif e == "PLAYER_LEVEL_UP" then C.RefreshMe()
            elseif e == "UPDATE_CHAT_WINDOWS" then pcall(C.Install)
            elseif e == "CHANNEL_UI_UPDATE" or e == "CHAT_MSG_CHANNEL_NOTICE" or e == "ZONE_CHANGED_NEW_AREA" then
                if T and T.After then T.After(0.5, function() pcall(C.RefreshChannels) end) else pcall(C.RefreshChannels) end
            elseif e == "GROUP_ROSTER_UPDATE" or e == "PLAYER_GUILD_UPDATE" then pcall(C.Baseline)
            elseif e == "ADDON_RESTRICTION_STATE_CHANGED" then C.dirtyView = true end
        end)
        f:SetScript("OnUpdate", function(_, dt) pcall(C.Tick, dt) end)
        C.frame = f
    end)
end

return C
