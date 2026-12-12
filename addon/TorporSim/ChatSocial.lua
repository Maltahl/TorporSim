-- TorporSim: chat social fold-in (F420). Folds what TorporSim already knows into TorporSim Chat (F417) without a new window:
--   F261  a folded "N hidden by spam filter" count under a channel (click: the hidden lines in place; guild/friends/group are never hidden)
--   F180  a small "invited (keyword)" note in that player's DM
--   F404  friends feed the DM list (presence, class, level); FriendsList's "Message" opens our DM (Battle.net: BN_WHISPER)
--   F262  a zone tag after the speaker's name in a group header
--   Guild / Officer conversations show GuildChat's stored lines (no second store) + "Open in chat" on Guild > Chat
--   TorporSim / John status lines in their own feed (click opens John); addon comms never reach the chat (never AddMessage'd)
-- Reads the public readers only (QoL.HideVerdicts, QoL.ZoneOf, FriendsList.Collect, GuildChat.Lines); sends nothing. Local only, never synced.
-- Non-guild players appear only as "Non-guild <Class>" in the folded list.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local X = {}
ns.ChatSocial = X

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function lower(s) return (tostring(s):lower()) end
local function str(v) return type(v) == "string" and v ~= "" and v or nil end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function Cc() return ns.Chat end
local function short(n) return (tostring(n or ""):match("^[^-]+")) or "" end

local FAINT, DIM = "6F7480", "9AA0AD"
local function col(hex, s) return "|cff" .. hex .. s .. "|r" end
X.SHOW_MAX = 20 -- lines listed under a folded count

---------------------------------------------------------------- TorporSim / John lines
function X.IsOwn(text)
    text = ns.NoSecret and ns.NoSecret(text) or text
    if type(text) ~= "string" then return false end
    local t = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return t:find("^%s*TorporSim:") ~= nil or t:find("^%s*John:") ~= nil
end

---------------------------------------------------------------- F261: the folded count
local open = {} -- channel key -> list opened
local function channelOf(e)
    if str(e.base) then return Cc().ChannelKey(e.base) end
    if e.ch == 2 then return "ch:trade" elseif e.ch == 1 then return "ch:general" end
end
-- -> count, list (oldest first) of the lines F261 hid in that channel conversation
function X.Folded(key)
    local Q, out = ns.QoL, {}
    if not (Q and Q.HideVerdicts and Cc()) then return 0, out end
    for _, e in ipairs(Q.HideVerdicts()) do if channelOf(e) == key then out[#out + 1] = e end end
    return #out, out
end
local function who(e)
    local cls = e.g and pc(_G.GetPlayerInfoByGUID, e.g)
    return str(cls) and ("Non-guild " .. cls) or "Non-guild player" -- a hidden line is never a guildmate, friend or group member: no name
end
local function clip(s) s = tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|", "")
    return #s > 120 and (s:sub(1, 117) .. "...") or s end
-- extra lines under the selected conversation: { text, r, g, b }
function X.Footer(conv)
    local out = {}
    if not conv or not conv.key:find("^ch:") then return out end
    local n, list = X.Folded(conv.key)
    if n == 0 then return out end
    local link = "|Htorporsim:fold:" .. conv.key .. "|h"
    if not open[conv.key] then
        out[1] = { text = col(DIM, link .. "[" .. string.format("%.0f", n) .. " " .. L["hidden by spam filter"] .. " - " .. L["click to list"] .. "]|h"), r = 0.6, g = 0.63, b = 0.68 }
        return out
    end
    out[1] = { text = col(DIM, link .. "[" .. string.format("%.0f", n) .. " " .. L["hidden by spam filter"] .. " - " .. L["click to fold"] .. "]|h"), r = 0.6, g = 0.63, b = 0.68 }
    for i = math.max(1, n - X.SHOW_MAX + 1), n do
        local e = list[i]
        out[#out + 1] = { text = col(FAINT, (_G.date or os.date)("%H:%M", e.t) .. " " .. who(e) .. ": " .. clip(e.m)), r = 0.45, g = 0.47, b = 0.5 }
    end
    return out
end
function X.OnLink(link)
    local key = type(link) == "string" and link:match("^torporsim:fold:(.+)$")
    if key then
        open[key] = (not open[key]) or nil
        if Cc() then Cc().dirtyView = true end
        return true
    end
    if link == "torporsim:john" then
        local J = ns.John
        if J and J.Open then pc(J.Open) end
        return true
    end
end

---------------------------------------------------------------- F180: invite note in the DM
function X.OnInvite(name)
    local C = Cc()
    local sn = short(name)
    if not C or sn == "" then return false end
    local c = C.Ensure("w:" .. lower(sn), { label = sn, partner = sn, tell = name, tag = sn:sub(1, 2):upper(), bn = false })
    C.Add(c, { time = now(), kind = "line", text = L["invited (keyword)"], body = L["invited (keyword)"], author = "", colour = { 0.6, 0.63, 0.68 },
        category = "invite", note = true, mine = true, mention = false, old = true })
    return true
end

---------------------------------------------------------------- F404: friends feed the DM list
-- exact matches only: characters by full name, Battle.net friends by account; a stranger sharing a short name is not a friend
local function friendMap()
    local F, chars, bns = ns.FriendsList, {}, {}
    if not (F and F.Collect) then return chars, bns end
    for _, g in ipairs(F.Collect()) do
        for _, e in ipairs(g.list) do
            if e.kind == "bn" then
                if e.account then bns[lower(e.account)] = e end
            elseif str(e.name) then chars[lower(e.name)] = e end
        end
    end
    return chars, bns
end
function X.SyncFriends()
    local C = Cc()
    if not C or combat() then return end
    local chars, bns = friendMap()
    for _, c in ipairs(C.List()) do
        if c.group == "whispers" then
            local e
            if c.bn then e = bns[lower(c.tell or c.partner or c.label)]
            else e = chars[lower(c.tell or c.partner or c.label)] end
            if e then
                c.friend, c.online = true, e.online and true or false
                local who = c.partner or c.label
                if e.class then C.NoteClass(who, e.class) end
                if e.level then C.NoteLevel(who, e.level) end
            else c.friend, c.online = nil, nil end
        end
    end
    C.dirtyList = true
end
-- "Message" in the friends list: our DM when our chat is on (true), else the caller uses Blizzard's whisper (false)
function X.OpenFriend(e)
    local C = Cc()
    if not (C and C.Replacing and C.Replacing() and type(e) == "table") then return false end
    return C.OpenDM(e.kind == "bn" and e.account or e.name, e.kind == "bn") and true or false
end

---------------------------------------------------------------- F262: zone tag
function X.ZoneTag(author)
    local Q = ns.QoL
    if not (Q and Q.Get and Q.ZoneOf) or not Q.Get("zones") or not str(author) then return nil end
    local e = Q.ZoneOf(author)
    return e and e.zone or nil
end

---------------------------------------------------------------- Guild / Officer from GuildChat's store
local synced = {}
function X.SyncGuild()
    local C, GC = Cc(), ns.GuildChat
    if not (C and GC and GC.Lines) then return 0 end
    local lines = GC.Lines()
    if #lines == 0 then return 0 end
    local added = 0
    for _, spec in ipairs({ { "guild", "g" }, { "officer", "o" } }) do
        local c = C.Ensure(spec[1], {})
        local h = c.history
        local have = {}
        for _, r in ipairs(h) do have[lower(short(r.author)) .. "\0" .. tostring(r.body)] = true end
        local firstT = h[1] and h[1].time or math.huge
        local fresh = {}
        for _, l in ipairs(lines) do
            if (l.c == "o" and "o" or "g") == spec[2] and type(l.m) == "string" and type(l.n) == "string" and l.t < firstT then
                local k = lower(short(l.n)) .. "\0" .. l.m
                if not have[k] then
                    have[k] = true
                    fresh[#fresh + 1] = { time = l.t, kind = "speech", author = short(l.n), body = l.m, text = l.m, conv = spec[1], seq = 0,
                        event = spec[2] == "o" and "OFFICER" or "GUILD", class = C.Class(short(l.n)), level = C.Level(short(l.n)),
                        mine = ns.IsMe and ns.IsMe(l.n) and true or false, mention = false, old = true }
                end
            end
        end
        if #fresh > 0 then
            table.sort(fresh, function(a, b) return a.time < b.time end)
            for i = #fresh, 1, -1 do table.insert(h, 1, fresh[i]) end
            while #h > C.HISTORY do table.remove(h, 1) end
            added = added + #fresh
            C.dirtyView = true
        end
    end
    return added
end
-- the "Open in chat" link on Guild > Chat: only while TorporSim Chat is the chat window
function X.CanOpenGuild() local C = Cc(); return C and C.Replacing and C.Replacing() and true or false end
function X.OpenGuild(officer)
    if not X.CanOpenGuild() then return false end
    local C = Cc()
    C.Show(officer and "officer" or "guild")
    local V = ns.ChatView
    if V and V.Open then pc(V.Open) end
    return true
end

---------------------------------------------------------------- upkeep
local acc, accF, lastSig, lastHide = 0, 0, nil, 0
function X.Tick(dt)
    dt = dt or 0
    acc, accF = acc + dt, accF + dt
    local C, Q = Cc(), ns.QoL
    if Q and Q.HideVerdicts then
        local n = #Q.HideVerdicts()
        if n ~= lastHide then lastHide = n; if C then C.dirtyView = true end end
    end
    if acc >= 5 then
        acc = 0
        local GC = ns.GuildChat
        local l = GC and GC.Lines and GC.Lines() or {}
        local sig = #l .. ":" .. tostring(l[1] and l[1].t) .. ":" .. tostring(l[#l] and l[#l].t)
        if sig ~= lastSig then lastSig = sig; pcall(X.SyncGuild) end
    end
    if accF >= 30 or lastSig == nil then accF = 0; pcall(X.SyncFriends) end
end

---------------------------------------------------------------- John tools (F300): open a DM with a friend; counts only
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("chat.open_friend", { kind = "action", desc = "Open a direct message with a friend of the player by name (friends list, Battle.net friends included). Opens only; the player types and sends",
        args = { name = { type = "string", req = true, max = 60 } }, run = function(a)
            local F, C = ns.FriendsList, Cc()
            local e = F and F.Find and F.Find(a.name)
            if not e then error("not on the friends list", 0) end
            if X.OpenFriend(e) then return true end
            -- OpenFriend already tried OpenDM when our chat is on: a second call would repeat the lockdown notice
            if not (C and C.Replacing and C.Replacing()) and C and C.OpenDM(e.kind == "bn" and e.account or e.name, e.kind == "bn") then return true end
            error("chat is locked: type /w yourself", 0)
        end })
    TL.Register("chat.social_status", { kind = "read", desc = "How many lines the trade spam filter folded away and how many friend DMs are open (counts only, never chat text)",
        returns = "{ hidden, dms, friend_dms }", run = function()
            local Q, C = ns.QoL, Cc()
            local dms, fr = 0, 0
            if C then for _, c in ipairs(C.List()) do if c.group == "whispers" then dms = dms + 1; if c.friend then fr = fr + 1 end end end end
            return { hidden = Q and Q.HideVerdicts and #Q.HideVerdicts() or 0, dms = dms, friend_dms = fr }
        end })
end

return X
