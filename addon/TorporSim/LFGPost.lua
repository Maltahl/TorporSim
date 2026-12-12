-- TorporSim: the one-click LFG post (F414, clean-room spec lfg-group-finder.md section 4 and lfg-actions.md sections 4-5). The Post pane of the
-- Group Finder: a composer from state (class, level, role by the F411 role rules, dungeon or "any dungeon for my level", "need quest X", LFM
-- needs) with short and long editable templates, two outlets, replies, and an opt-in auto-reply.
--   Outlet 1, the board listing: by default a hand-off (Blizzard's Create Listing tab; the comment is shown ready to paste, we never write into
--     Blizzard's edit boxes). Our own C_LFGList.CreateListing call is used only when probe P-LFG-1 said yes (P.SetDirect) AND the finder seam
--     (P.SetActivity / ns.GroupFinder.ActivityFor, F316) knows the activity. Never guessed.
--   Outlet 2, the channel post: LFG channel, else World, else General. One hardware click = one message (P.inClick is set only by the
--     button's OnClick through P.Click); a call from a timer or event is refused. Never in combat or chat lockdown. The Repost button lights
--     after the cooldown (default 90 s, 60-300): a redraw, never a timer that posts. Nothing repeats by itself.
--   Live until: the group fills, you join a group, the listing ends, Stop. Entering an instance pauses (button dark), logout forgets.
--   Replies: whispers while a post is live are checked against it; matching ones are pinned. Invite is a click (shared 2 s lock with the other
--     invite paths); strangers are never auto-invited. F180 (whisper keyword invite) is not merged here: a seam, ns.WhisperInvite.Invited(name),
--     only decorates a card. Prepared replies (opt-in, off by default): a matching whisper gets a prepared reply on its card, once per person, never for
--     GM/self/group members; the player sends it with one click (P.WhisperRow). Nothing is ever sent from a chat event.
-- Privacy: a post carries class, level, role, dungeon only: never a name, an alt, gold or a link. Replies, the live post and the prepared-reply switch and text are memory only; the templates, cooldown and direct switch are saved.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local P = { MAX = 255, LOG_MAX = 200, COOLDOWN = 90, COOLDOWN_MIN = 60, COOLDOWN_MAX = 300, GLOW = 2 }
ns.LFGPost = P

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function say(m) pcall(print, "|cffF0B938TorporSim LFG:|r " .. m) end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.lfgpost) ~= "table" then _G.TorporSimDB.lfgpost = {} end
    return _G.TorporSimDB.lfgpost
end

---------------------------------------------------------------- the world (injected in tests)
local function chatLock() local C = _G.C_ChatInfo; return C and pc(C.InChatMessagingLockdown) and true or false end
local function listChannels()
    local out, list = {}, { pc(_G.GetChannelList) }
    for i = 1, #list - 2, 3 do if type(list[i]) == "number" and type(list[i + 1]) == "string" then out[#out + 1] = { num = list[i], name = list[i + 1] } end end
    return out
end
P.env = {
    now = function() return (pc(_G.GetTime)) or 0 end,
    combat = function() return pc(_G.InCombatLockdown) and true or false end,
    lockdown = chatLock,
    channels = listChannels,
    send = function(text, kind, num) local C = _G.C_ChatInfo; local f = (C and C.SendChatMessage) or _G.SendChatMessage; if f then f(text, kind, nil, num); return true end end,
    whisper = function(to, text) local C = _G.C_ChatInfo; local f = (C and C.SendChatMessage) or _G.SendChatMessage; if f then f(text, "WHISPER", nil, to); return true end end,
    invite = function(name) local f = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit; if f then f(name); return true end end,
    createListing = function(a) local C = _G.C_LFGList; if C and C.CreateListing then return pc(C.CreateListing, a.activity, a.comment) end end,
    inGroup = function() return pc(_G.IsInGroup) and true or false end,
    groupSize = function() return tonumber(pc(_G.GetNumGroupMembers)) or 1 end,
    me = function() local n = pc(_G.UnitName, "player"); return type(n) == "string" and n:match("^[^-]+") or nil end,
    isMember = function(name) return pc(_G.UnitInParty, name) and true or false end,
    inInstance = function() local i, t = pc(_G.IsInInstance); return i and t ~= "none" and true or false end,
    dungeons = function() local g = _G.TorporSimGuildData; return type(g) == "table" and g.inst or nil end,
}
local function E() return P.env end

---------------------------------------------------------------- text: clean, classes, dungeons
-- never a name, link, colour code or gold amount; 255 bytes
function P.Clean(t)
    t = tostring(t or "")
    t = t:gsub("|H.-|h", ""):gsub("|h", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|", ""):gsub("[%c]", " ")
    t = t:gsub("%f[%w]%d+%s*[gG]old%f[%W]", ""):gsub("%f[%w]%d+%s*[gG]%f[%W]", "")
    t = t:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if #t > P.MAX then t = t:sub(1, P.MAX) end
    return t
end
local function okDungeon(d) local G = ns.Lfg; return type(d) == "string" and d ~= "" and (not (G and G.OkDungeon) or G.OkDungeon(d)) end
local function className(c) c = tostring(c or ""); if c == "" then return nil end return c:sub(1, 1):upper() .. c:sub(2):lower() end

local function range(lv) local a, b = tostring(lv or ""):match("^(%d+)%s*-%s*(%d+)$"); if a then return tonumber(a), tonumber(b) end end
-- dungeons (never raids, never an excluded name) whose level range holds the level, in the data's order
function P.DungeonsFor(level)
    local out = {}
    for _, d in ipairs(E().dungeons() or {}) do
        local lo, hi = range(d.lv)
        if not d.r and lo and tonumber(level) and level >= lo and level <= hi and okDungeon(d.n) then out[#out + 1] = d.n end
    end
    return out
end
-- the dungeon a free text names (for the board activity), by the data's names
function P.DungeonOf(text)
    local l = tostring(text or ""):lower()
    for _, d in ipairs(E().dungeons() or {}) do if not d.r and l:find(d.n:lower(), 1, true) then return d.n end end
end

---------------------------------------------------------------- state and roles
-- class and level only: a name is never read
function P.Gather()
    local _, token = pc(_G.UnitClass, "player")
    local lv = tonumber(pc(_G.UnitLevel, "player"))
    return { class = type(token) == "string" and token or nil, level = lv }
end
-- the roles this player may offer for a dungeon (F411 rules): hybrids first, dps last; a hint, never a refusal
function P.Roles(s, dungeon)
    s = s or {}
    local RR = ns.RoleRules
    local out = {}
    if RR and RR.Offers then
        for _, r in ipairs(RR.Offers({ class = s.class, tree = s.tree, taunt = s.taunt, claims = s.claims }, { dungeons = E().dungeons(), dungeon = dungeon })) do out[#out + 1] = r end
    end
    out[#out + 1] = { role = "dps" }
    return out
end

---------------------------------------------------------------- composer and templates
P.TEMPLATES = {
    lfgShort = "LFG {dungeon}, {level} {class} {role}",
    lfgLong = "LFG {dungeon}. Level {level} {class}, {role}. Whisper me or invite.",
    lfmShort = "LFM {dungeon}, need {need}",
    lfmLong = "LFM {dungeon}, I am leading ({level} {class}). Need {need}. Whisper inv with your role and level.",
}
function P.Template(key) local t = db().tpl; return (type(t) == "table" and type(t[key]) == "string" and t[key] ~= "" and t[key]) or P.TEMPLATES[key] end
function P.SetTemplate(key, text)
    if not P.TEMPLATES[key] then return false end
    local d = db(); d.tpl = type(d.tpl) == "table" and d.tpl or {}
    d.tpl[key] = (text and text ~= "") and P.Clean(text) or nil
    return true
end
local function fill(t, v)
    t = t:gsub("{(%a+)}", function(k) return v[k] or "" end)
    return P.Clean((t:gsub(" +,", ","):gsub(",%s*$", ""):gsub("%s+%.", ".")))
end
-- s = { class = token, level =, dungeon = name | nil, role =, leader =, need = { roles }, quest = text } -> { short, long, dungeon }
local ROLES = { tank = true, heal = true, offheal = true, dps = true, ranged = true, melee = true, ["heal/offheal"] = true }
function P.Compose(s)
    s = s or {}
    local dungeon = okDungeon(s.dungeon) and s.dungeon or nil
    local v = { dungeon = dungeon or (L["any dungeon for my level"]), class = className(s.class) or "", level = s.level and string.format("%.0f", s.level) or "",
        role = ROLES[s.role] and s.role or "dps" }
    local needs = {}
    for _, r in ipairs(type(s.need) == "table" and s.need or {}) do if type(r) == "string" then needs[#needs + 1] = r end end
    v.need = #needs > 0 and table.concat(needs, " ") or "dps"
    local quest = type(s.quest) == "string" and s.quest ~= "" and P.Clean(s.quest) or nil
    local kind = s.leader and "lfm" or "lfg"
    local function one(len)
        local text = fill(P.Template(kind .. len), v)
        if quest then text = P.Clean(text:gsub("[%.,]%s*$", "") .. ", need quest " .. quest) end
        return text
    end
    return { short = one("Short"), long = one("Long"), dungeon = dungeon }
end

---------------------------------------------------------------- the post
local st = { text = "", mode = {}, replies = {}, answered = {}, auto = { on = false, text = "" } }
P.state = st
function P.SetText(t) st.text = P.Clean(t) end
function P.Text() return st.text end
-- mode = { leader =, need = { roles }, dungeon = }: what "full" and "joined" mean for this post
function P.SetMode(m) st.mode = type(m) == "table" and m or {} end
-- state + "short" | "long" -> the composer's text and mode
function P.Fill(s, length)
    local c = P.Compose(s)
    st.text = (length == "long") and c.long or c.short
    st.mode = { leader = s and s.leader or false, need = s and s.need or nil, dungeon = c.dungeon }
    return c
end
function P.Cooldown() local c = tonumber(db().cooldown) or P.COOLDOWN; return math.max(P.COOLDOWN_MIN, math.min(P.COOLDOWN_MAX, c)) end
function P.SetCooldown(c) db().cooldown = math.max(P.COOLDOWN_MIN, math.min(P.COOLDOWN_MAX, tonumber(c) or P.COOLDOWN)) end
function P.SetDirect(on) db().direct = on and true or nil end
function P.SetActivity(fn) P.activity = fn end
local function activityFor(d)
    local f = P.activity or (ns.GroupFinder and ns.GroupFinder.ActivityFor)
    return type(f) == "function" and d and f(d) or nil
end

-- the channel to post in: LFG, else World, else General (by base name; the number is the current one)
function P.Channel()
    local best, rank = nil, 99
    for _, c in ipairs(E().channels() or {}) do
        local n = tostring(c.name):lower()
        local r = n:find("^lfg") and 1 or n:find("^world") and 2 or n:find("^general") and 3 or 99
        if r < rank then best, rank = c, r end
    end
    return best
end

function P.Live() return st.live ~= nil and not st.live.stopped end
function P.Paused() return P.Live() and st.paused == true end
function P.StopReason() return st.reason end
function P.Stop(why) st.answered, st.order = {}, {}; if st.live then st.live.stopped = true end; st.reason = why or "stopped"; st.paused = nil end
local function begin(listed)
    if not P.Live() then st.live = { at = E().now(), text = st.text, listed = listed }; st.reason = nil; st.paused = nil
    elseif listed then st.live.listed = true end
end

-- the common gate of every send: a click, out of combat, chat not locked
local function gate(chat)
    if P.inClick ~= true then return false, "not a click" end
    if E().combat() then return false, "combat" end
    if chat ~= false and E().lockdown() then return false, "chat locked" end
    return true
end
-- the button's OnClick runs its action through here (a hardware click is the only caller)
function P.Click(f, ...)
    P.inClick = true
    local ok, a, b, c = pcall(f, ...)
    P.inClick = false
    if ok then return a, b, c end
    return false, "error"
end

function P.CanRepost()
    if st.lastSent == nil then return not P.Paused(), 0 end
    local left = math.max(0, st.lastSent + P.Cooldown() - E().now())
    return left <= 0 and not P.Paused(), left
end
-- one click = one message
function P.PostChannel()
    local ok, why = gate()
    if not ok then return false, why end
    if st.text == "" then return false, "empty" end
    if P.Paused() then return false, "paused" end
    local ch = P.Channel()
    if not ch then return false, "no channel" end
    local can = P.CanRepost()
    if not can then return false, "cooldown" end
    if not E().send(st.text, "CHANNEL", ch.num) then return false, "send refused" end
    st.lastSent = E().now()
    begin(false)
    st.live.text, st.live.channel = st.text, ch.num
    return true
end
-- outlet 1: the board listing; hand-off unless probe P-LFG-1 allowed our own call and the activity is known
function P.List()
    local ok, why = gate()
    if not ok then return false, why end
    if st.text == "" then return false, "empty" end
    if not db().direct then return { mode = "handoff", comment = st.text } end
    local act = activityFor(st.mode.dungeon or P.DungeonOf(st.text))
    if not act then return false, "no activity" end
    if not E().createListing({ activity = act, comment = st.text }) then return false, "refused" end
    begin(true)
    return { mode = "direct" }
end

local STOP = { LFG_LIST_ENTRY_EXPIRED_TIMEOUT = "delisted", LFG_LIST_ENTRY_EXPIRED_TOO_MANY_PLAYERS = "delisted", LFG_LIST_JOINED_GROUP = "joined" }
function P.OnEvent(e, a)
    if e == "GROUP_ROSTER_UPDATE" then
        if not P.Live() then return end
        if st.mode.leader and st.mode.need and E().groupSize() >= 5 then P.Stop("full")
        elseif not st.mode.leader and E().inGroup() then P.Stop("joined") end
    elseif STOP[e] then
        if P.Live() then P.Stop(STOP[e]) end
    elseif e == "LFG_LIST_ACTIVE_ENTRY_UPDATE" then
        if type(a) == "table" and a.entry == true then begin(true) -- a hand-off listing now exists: take over
        elseif type(a) == "table" and a.entry == false and P.Live() and st.live.listed then P.Stop("delisted") end
    elseif e == "PLAYER_ENTERING_WORLD" then
        if P.Live() then st.paused = ((type(a) == "table" and a.instance ~= nil) and a.instance or E().inInstance()) or nil end
    end
end

---------------------------------------------------------------- replies
local ROLEW = { tank = true, heal = true, healer = true, offheal = true, dps = true, dd = true, damage = true, ranged = true, melee = true }
local CLASSW = { warrior = true, paladin = true, hunter = true, rogue = true, priest = true, shaman = true, mage = true, warlock = true, druid = true }
local INVW = { inv = true, invite = true, ["+"] = true, me = true, ["inv?"] = true }
local function matches(text)
    local l = tostring(text or ""):lower()
    for w in l:gmatch("[%w'+]+") do
        if ROLEW[w] or CLASSW[w] or INVW[w] then return true end
        local n = tonumber(w); if n and n >= 1 and n <= 80 and n == math.floor(n) then return true end
    end
    local d = st.mode.dungeon or (st.live and P.DungeonOf(st.live.text))
    return d ~= nil and l:find(d:lower(), 1, true) ~= nil
end
local function keywordSeam(name) local W = ns.WhisperInvite; return W and type(W.Invited) == "function" and name and pc(W.Invited, name) == true or false end

function P.Replies()
    local out = {}
    for _, r in ipairs(st.replies) do if r.pinned then out[#out + 1] = r end end
    for _, r in ipairs(st.replies) do if not r.pinned then out[#out + 1] = r end end
    return out
end
function P.GlowUntil() return st.glow or 0 end
function P.Remove(row) for i, r in ipairs(st.replies) do if r == row then table.remove(st.replies, i); return true end end end
function P.ClearReplies() st.replies = {} end

-- opts = { secret =, gm = } (the event's GM flag). row.target is the full cross-realm name for whisper and invite, row.name the display name.
function P.OnWhisper(name, text, opts)
    if not P.Live() then return end
    opts = opts or {}
    local row
    if opts.secret or type(name) ~= "string" or name == "" then
        row = { secret = true, removeOnly = true, pinned = false, at = E().now() } -- no name, no text: setters only, never compared or kept
    else
        local shown = name:match("^[^-]+") or name
        row = { target = name, name = shown, text = P.Clean(text), pinned = matches(text), at = E().now(), keyword = keywordSeam(name) }
        row.gm, row.self, row.member = opts.gm and true or false, shown == E().me(), E().isMember(name) and true or false
    end
    st.replies[#st.replies + 1] = row
    while #st.replies > P.LOG_MAX do table.remove(st.replies, 1) end
    st.glow = E().now() + P.GLOW
    P.PrepareReplyFor(row)
end

---------------------------------------------------------------- prepared replies (opt-in): a card is prepared, the player's click sends it
function P.SetAutoReply(on, text)
    text = text or st.auto.text
    if text ~= st.auto.text then st.answered, st.order = {}, {}; st.warned = nil end -- a text change re-opens answers
    st.auto = { on = on and true or false, text = text }
end
function P.PrepareReplyFor(row)
    if not st.auto.on or not P.Live() or row.secret or not row.target then return end
    if row.gm or row.self or row.member then return end
    if st.answered[row.target] then return end
    local t = st.auto.text
    if t == "" or #t > P.MAX then
        if not st.warned then st.warned = true; say(L["Prepared reply text is empty or over 255 bytes: nothing is prepared"]) end
        return
    end
    st.order = st.order or {}
    st.answered[row.target] = true; st.order[#st.order + 1] = row.target
    while #st.order > P.LOG_MAX do st.answered[table.remove(st.order, 1)] = nil end -- oldest first
    row.prepared = t
end

---------------------------------------------------------------- one-click invite and whisper on a reply
local function lockOK() local G = ns.Governor; if G and G.CanAct then return G.CanAct() end return true end
local function acted() local G = ns.Governor; if G and G.Acted then G.Acted() end end
function P.Invite(row)
    local ok, why = gate(false)
    if not ok then return false, why end
    if type(row) ~= "table" or row.secret or not row.target then return false, "secret" end
    if not lockOK() then return false, "locked" end
    if not E().invite(row.target) then return false, "refused" end
    acted(); row.invited = true
    return true
end
P.REPLIES = {
    full = "Sorry, we are full now. Thanks for answering!",
    decline = "Thanks for answering, we are full on that role.",
    reply = "Hi! Still looking, whisper inv with your role and level.",
}
function P.WhisperRow(row, key)
    local ok, why = gate()
    if not ok then return false, why end
    if type(row) ~= "table" or row.secret or not row.target then return false, "secret" end
    local t
    if key == "prepared" then t = row.prepared else t = P.REPLIES[key] end
    if key ~= "prepared" and t == nil then return false, "unknown reply" end
    if type(t) ~= "string" or t == "" or #t > P.MAX then return false, "text" end
    if not lockOK() then return false, "locked" end
    if not E().whisper(row.target, t) then return false, "refused" end
    acted(); row.answered = true
    return true
end

---------------------------------------------------------------- probes (/tsim dump lfg: which of these exist on this build)
function P.Probe()
    local C, M = _G.C_LFGList, _G.C_ChatInfo
    local function has(t, k) return type(t) == "table" and type(t[k]) == "function" end
    return { createListing = has(C, "CreateListing"), updateListing = has(C, "UpdateListing"), removeListing = has(C, "RemoveListing"),
        sendChat = has(M, "SendChatMessage"), lockdownApi = has(M, "InChatMessagingLockdown"), direct = db().direct == true }
end

---------------------------------------------------------------- John tools (F300): prepare only, John never posts or whispers
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("lfg.prepare_post", { kind = "prepare",
        desc = "Fill the LFG post composer for a dungeon (or any dungeon for my level) and offer a button; the player's click posts once",
        args = { dungeon = { type = "string", max = 48 }, length = { type = "enum", values = { "short", "long" } },
            role = { type = "string", max = 14 } },
        returns = "{ prepared }",
        run = function(a)
            local s = P.Gather()
            s.dungeon, s.role = a.dungeon, (a.role and a.role ~= "") and a.role or "dps"
            P.Fill(s, a.length)
            return { label = L["Post to the LFG channel"], click = function() P.Click(P.PostChannel) end }
        end })
    Tools.Register("lfg.prepare_whisper", { kind = "prepare",
        desc = "Prepare a reply to a pinned whisper (full, decline, reply); the player's click sends it",
        args = { index = { type = "number", req = true, min = 1, max = 200 }, template = { type = "enum", values = { "full", "decline", "reply" } } },
        returns = "{ prepared }",
        run = function(a)
            local row = P.Replies()[math.floor(a.index)]
            if not row or row.secret then error("no such reply", 0) end
            local key = a.template or "reply"
            return { label = L["Send the prepared reply"], click = function() P.Click(P.WhisperRow, row, key) end }
        end })
end

---------------------------------------------------------------- wiring (events) and the pane
local EVENTS = { "CHAT_MSG_WHISPER", "GROUP_ROSTER_UPDATE", "LFG_LIST_JOINED_GROUP", "LFG_LIST_ACTIVE_ENTRY_UPDATE",
    "LFG_LIST_ENTRY_EXPIRED_TIMEOUT", "LFG_LIST_ENTRY_EXPIRED_TOO_MANY_PLAYERS", "PLAYER_ENTERING_WORLD" }
function P.Handle(e, ...)
    if e == "CHAT_MSG_WHISPER" then
        local text, name, _, _, _, flags = ...
        local secret = _G.issecretvalue
        if type(secret) == "function" and (secret(text) or secret(name) or secret(flags)) then return P.OnWhisper(nil, nil, { secret = true }) end
        return P.OnWhisper(name, text, { gm = flags == "GM" })
    elseif e == "LFG_LIST_ACTIVE_ENTRY_UPDATE" then
        local C = _G.C_LFGList
        return P.OnEvent(e, { entry = C and C.HasActiveEntryInfo and pc(C.HasActiveEntryInfo) and true or false })
    end
    return P.OnEvent(e, ...)
end
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs(EVENTS) do pcall(fr.RegisterEvent, fr, e) end
    fr:SetScript("OnEvent", function(_, e, ...)
        local G = ns.Governor
        if G and G.Run then G.Run("LFGPost", P.Handle, e, ...) else pcall(P.Handle, e, ...) end
    end)
end

-- the thin composer, a pane of an existing window (a tab of the main window; the Group Finder, F316, mounts P.Build in its Post pane)
function P.Build(pane)
    local Th = ns.Theme
    if not Th or not pane or not pane.CreateFontString then return end
    local f = _G.CreateFrame("Frame", nil, pane)
    f:SetAllPoints(pane)
    local V = { length = "short", role = "dps", leader = false }
    local head = Th.Heading(f, L["LFG post"], 14); head:SetPoint("TOPLEFT", 12, -10)
    local info = Th.Text(f, "", Th.C.muted); info:SetPoint("TOPLEFT", 12, -34); info:SetPoint("RIGHT", f, "RIGHT", -12, 0)
    local eb = _G.CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    eb:SetAutoFocus(false); eb:SetMaxLetters(P.MAX); eb:SetHeight(24); eb:SetPoint("TOPLEFT", 16, -64); eb:SetPoint("RIGHT", f, "RIGHT", -16, 0)
    eb:SetScript("OnTextChanged", function(self, user) if user then P.SetText(self:GetText() or "") end end)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local function regen()
        local s = P.Gather(); s.role = V.role; s.leader = V.leader
        s.dungeon = V.dungeon
        P.Fill(s, V.length); eb:SetText(P.Text())
    end
    local row = {}
    row.len = Th.Button(f, L["Short"], 70, function() V.length = V.length == "short" and "long" or "short"; regen(); f:Paint() end, false, 22)
    row.len:SetPoint("TOPLEFT", 12, -96)
    row.role = Th.Button(f, "", 110, function()
        local s = P.Gather(); local offers = P.Roles(s, V.dungeon)
        local idx = 0
        for i, o in ipairs(offers) do if o.role == V.role then idx = i end end
        V.role = offers[(idx % #offers) + 1].role; regen(); f:Paint()
    end, false, 22)
    row.role:SetPoint("LEFT", row.len, "RIGHT", 6, 0)
    row.mode = Th.Button(f, "", 70, function() V.leader = not V.leader; regen(); f:Paint() end, false, 22)
    row.mode:SetPoint("LEFT", row.role, "RIGHT", 6, 0)
    row.post = Th.Button(f, L["Post"], 120, function() local ok, why = P.Click(P.PostChannel); V.msg = ok and L["Posted"] or tostring(why); f:Paint() end, true, 24)
    row.post:SetPoint("TOPLEFT", 12, -130)
    row.list = Th.Button(f, L["List on the board"], 130, function()
        local r, why = P.Click(P.List)
        if type(r) == "table" and r.mode == "handoff" then V.copy = r.comment; V.msg = L["Open Blizzard's Create Listing tab and paste the comment"]
        else V.msg = r and L["Listed"] or tostring(why) end
        if V.copy then eb:SetText(V.copy); eb:HighlightText() end
        f:Paint()
    end, false, 24)
    row.list:SetPoint("LEFT", row.post, "RIGHT", 6, 0)
    row.stop = Th.Button(f, L["Stop"], 60, function() P.Stop(); f:Paint() end, false, 24)
    row.stop:SetPoint("LEFT", row.list, "RIGHT", 6, 0)
    row.auto = Th.Button(f, "", 150, function()
        P.SetAutoReply(not st.auto.on, st.auto.text ~= "" and st.auto.text or P.REPLIES.reply); f:Paint()
    end, false, 22)
    row.auto:SetPoint("TOPLEFT", 12, -164)
    local msg = Th.Text(f, "", Th.C.muted); msg:SetPoint("TOPLEFT", 12, -194); msg:SetPoint("RIGHT", f, "RIGHT", -12, 0)
    local lines = {}
    for i = 1, 8 do
        local r = Th.Text(f, "", Th.C.text); r:SetPoint("TOPLEFT", 12, -220 - (i - 1) * 24); r:SetPoint("RIGHT", f, "RIGHT", -230, 0); if r.SetWordWrap then r:SetWordWrap(false) end if r.SetMaxLines then r:SetMaxLines(1) end
        local y = -218 - (i - 1) * 24
        local rem = Th.Button(f, L["Remove"], 60, function() P.Remove(r.row); f:Paint() end, false, 20)
        rem:SetPoint("TOPRIGHT", f, "TOPRIGHT", -12, y)
        local inv = Th.Button(f, L["Invite"], 60, function() P.Click(P.Invite, r.row); f:Paint() end, false, 20)
        inv:SetPoint("RIGHT", rem, "LEFT", -4, 0)
        local snd = Th.Button(f, L["Send reply"], 80, function() P.Click(P.WhisperRow, r.row, "prepared"); f:Paint() end, false, 20)
        snd:SetPoint("RIGHT", inv, "LEFT", -4, 0)
        lines[i] = { fs = r, inv = inv, rem = rem, snd = snd }
    end
    function f.Paint()
        local can, left = P.CanRepost()
        info:SetText(string.format(L["%s, level %.0f. Roles follow the group finder rules."], className(P.Gather().class) or "", P.Gather().level or 0))
        row.len:SetText(V.length == "short" and L["Short"] or L["Long"])
        row.role:SetText(V.role); row.mode:SetText(V.leader and "LFM" or "LFG")
        row.post:SetText(P.Live() and (can and L["Repost"] or string.format(L["Repost in %.0f s"], left)) or L["Post"])
        row.post:SetEnabled(can)
        row.stop:SetEnabled(P.Live())
        row.auto:SetText(st.auto.on and L["Prepare replies: on"] or L["Prepare replies: off"])
        msg:SetText(V.msg or (P.StopReason() and string.format(L["Post stopped: %s"], P.StopReason())) or (P.Paused() and L["Paused in the instance"]) or "")
        local rep = P.Replies()
        for i, l in ipairs(lines) do
            local r = rep[i]
            l.fs.row = r
            if r then
                l.fs:SetText((r.pinned and "* " or "") .. (r.secret and L["(unreadable)"] or (r.name .. ": " .. r.text)) .. (r.keyword and ("  " .. L["invited (keyword)"]) or ""))
                l.fs:Show(); l.rem:Show(); l.inv:SetShown(not r.removeOnly); l.inv:SetEnabled(not r.invited)
                l.snd:SetShown(r.prepared ~= nil); l.snd:SetEnabled(not r.answered)
            else l.fs:Hide(); l.inv:Hide(); l.rem:Hide(); l.snd:Hide() end
        end
    end
    f.Refresh = f.Paint
    if _G.C_Timer and _G.C_Timer.NewTicker then -- a redraw only while shown and a post is live: the button lights, nothing posts
        _G.C_Timer.NewTicker(1, function() if f:IsShown() and P.Live() then f:Paint() end end)
    end
    regen(); f:Paint()
    return f
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("lfgpost", L["LFG post"], function(pane) pg = P.Build(pane) end, function() if pg then pg:Paint() end end)
end
