-- TorporSim: Guild > Chat. Guild chat history, roster (online first), message of the day and guild information in one page.
-- History: the client's guild club stream (C_Club) when its text is readable, merged with CHAT_MSG_GUILD / CHAT_MSG_OFFICER lines recorded
-- from login on (officer lines only arrive when the player may read them). Protected club text (|K...|k tokens, secret values) is never
-- kept. PRIVACY: TorporSimDB.guildChat (2,000 lines / 14 days) on this computer, never in an export string, never sent or
-- synced. Setting off: session only. Sending is only ever the player's own Enter.
-- F087 (4.20): whisper conversations live here too (tabs in this view, no window of their own). PRIVACY: TorporSimCharDB.chat.w, per
-- character, this computer only: never in an export string, never sent, synced, uploaded or shown to John (its tools give counts).
-- Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local GC = {}
ns.GuildChat = GC

local CAP, DAYS, DAY, DUP = 2000, 14, 86400, 90 -- lines kept, days kept, the dedupe window (s) between client history and recorded lines
GC.CAP, GC.DAYS = CAP, DAYS
local NS = ns.NoSecret or function(v) return v end
local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local session = {} -- the lines while "Keep guild chat history" is off

local function keep() local S = ns.Settings; return not (S and S.Get and S.Get("keepGuildChat") == false) end
-- the line list: TorporSimDB.guildChat when kept (dropped from the DB as soon as the setting is off), else the session list
function GC.Lines()
    local db = _G.TorporSimDB
    if not keep() then
        if type(db) == "table" and db.guildChat then for _, l in ipairs(db.guildChat) do session[#session + 1] = l end; db.guildChat = nil end
        return session
    end
    if type(db) ~= "table" then return session end
    if type(db.guildChat) ~= "table" then db.guildChat = {} end
    if #session > 0 then GC.Merge(db.guildChat, session); session = {} end
    return db.guildChat
end
function GC.Clear()
    session = {}
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.guildChat = nil end
    if GC.changed then GC.changed() end
end

-- text safe to keep and show: nil for secret values / non-strings, protected-string tokens dropped (nil when nothing else is left)
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
function GC.Clean(m)
    if secret(m) or type(NS(m)) ~= "string" then return nil end
    local s = m:gsub("|K.-|k", "")
    if s:find("^%s*$") then return nil end
    return s
end
local function short(n) n = type(NS(n)) == "string" and n or ""; return (n:gsub("%-.*$", "")) end
-- a sender as "First Surname": Forever chat sends "First-Surname" (the surname must stay: "Bo" may be another player); a realm goes
local function fullName(n) n = type(NS(n)) == "string" and n or ""; return ns.FullName and ns.FullName(n) or short(n) end

-- merge lines {t, n (name), m (text), c = "g"|"o"} into list, oldest first; a line with the same name and text within DUP seconds of
-- one already there is the same message (client history vs. recorded event). Returns how many were added.
function GC.Merge(list, lines)
    local seen = {}
    -- bucketed by first name: lines saved before 4.20.1 have "First", newer ones "First Surname". Two names are the same sender when
    -- equal, or when one has no surname (an old line); "Bo Stone" and "Bo Hill" saying "gz" together stay two lines.
    local function first(n) return (tostring(n):lower():match("^[^%s%-]+") or "") end
    local function same(a, b) a, b = tostring(a):lower(), tostring(b):lower(); return a == b or not a:find(" ", 1, true) or not b:find(" ", 1, true) end
    for _, l in ipairs(list) do local k = l.c .. "\0" .. first(l.n) .. "\0" .. l.m; seen[k] = seen[k] or {}; table.insert(seen[k], l) end
    local added = 0
    for _, x in ipairs(lines) do
        local m, n, t = GC.Clean(x.m), fullName(x.n), tonumber(x.t)
        if m and n ~= "" and t then
            local k = (x.c or "g") .. "\0" .. first(n) .. "\0" .. m
            local dup = false
            for _, p in ipairs(seen[k] or {}) do if math.abs(p.t - t) <= DUP and same(p.n, n) then dup = true; break end end
            if not dup then
                list[#list + 1] = { t = t, n = n, m = m, c = x.c or "g" }
                seen[k] = seen[k] or {}; table.insert(seen[k], list[#list]); added = added + 1
            end
        end
    end
    if added > 0 then table.sort(list, function(a, b) return a.t < b.t end) end
    return added
end
-- drop lines older than DAYS, then keep the newest CAP
function GC.Prune(list, t)
    local cut, out = (t or now()) - DAYS * DAY, {}
    for _, l in ipairs(list) do if l.t >= cut then out[#out + 1] = l end end
    local from = math.max(1, #out - CAP + 1)
    for i = 1, #list do list[i] = nil end
    for i = from, #out do list[#list + 1] = out[i] end
    return list
end
function GC.Add(lines)
    local list = GC.Lines()
    local n = GC.Merge(list, lines)
    GC.Prune(list)
    if n > 0 and GC.changed then GC.changed() end
    return n
end

---------------------------------------------------------------- F087: whisper history (per character, survives /reload)
-- TorporSimCharDB.chat.w[key] = { name, last, closed, loose = { line }, blocks = { "line\nline..." } }. During the session lines are appended
-- to `loose`; PLAYER_LOGOUT (also /reload) packs them into blocks of WBLOCK lines (one string per line would hit the client's constant
-- limit when it loads the saved file) and trims to WDAYS / WLINES. A line: ten tab separated fields
-- t, kind ("w"), flags ("m" = mine), class, author, link, colour, event, level, text (tabs and newlines in the text become spaces).
local WBLOCK, WDAYS, WLINES, PAD_MAX, PAD_LEN = 200, 30, 20000, 50, 255
GC.WBLOCK, GC.WDAYS, GC.WLINES, GC.PAD_MAX = WBLOCK, WDAYS, WLINES, PAD_MAX
GC.WCap = WLINES -- hard cap of the loose (unpacked) list per conversation
local wsession = {} -- the conversations while "Keep whisper history" is off (never written)

local function wkeep() local S = ns.Settings; return not (S and S.Get and S.Get("keepWhispers") == false) end
local function flat(s) return (tostring(s):gsub("[\t\r\n]", " ")) end
-- a name on our own realm is the same conversation with or without "-Realm"; other realms keep their suffix
function GC.WKey(name)
    local n = tostring(name):lower():gsub(" ", "-") -- "First Surname" (roster) and "First-Surname" (chat) are one conversation
    local f = _G.GetNormalizedRealmName or _G.GetRealmName
    local realm = type(f) == "function" and pc(f)
    if type(realm) == "string" and realm ~= "" then
        local mine = realm:lower():gsub("[%s%-']", "")
        local base, r = n:match("^(.-)%-(.+)$")
        if base and r:gsub("[%s%-']", "") == mine then return base end
    end
    return n
end
function GC.WEnc(r)
    return table.concat({ string.format("%.0f", r.t), "w", r.mine and "m" or "", "", flat(r.author or ""), "", "", flat(r.evt or "WHISPER"), "", flat(r.text or "") }, "\t")
end
function GC.WDec(line)
    if type(line) ~= "string" then return nil end
    local f, pos = {}, 1
    for i = 1, 9 do
        local e = line:find("\t", pos, true)
        if not e then return nil end
        f[i] = line:sub(pos, e - 1); pos = e + 1
    end
    f[10] = line:sub(pos)
    local t = tonumber(f[1])
    if not t or f[2] ~= "w" then return nil end
    return { t = t, mine = f[3]:find("m", 1, true) ~= nil, author = f[5], evt = f[8], text = f[10] }
end
local function chatDB()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.chat) ~= "table" then c.chat = {} end
    if type(c.chat.w) ~= "table" then c.chat.w = {} end
    return c.chat
end
-- the conversation table: saved when kept (session lines merge in when the setting comes back on), else session only
function GC.WStore()
    if not wkeep() then return wsession end
    local w = chatDB().w
    if next(wsession) then
        for k, c in pairs(wsession) do
            local d = w[k] or { name = c.name, last = 0, loose = {}, blocks = {} }
            w[k] = d
            for _, l in ipairs(c.loose) do d.loose[#d.loose + 1] = l end
            d.last = math.max(d.last or 0, c.last or 0)
            while #d.loose > GC.WCap do table.remove(d.loose, 1) end
        end
        wsession = {}
    end
    return w
end
-- one whisper line. false for secret / protected / test text and for an unreadable (secret) name: those are never saved.
function GC.WRecord(name, text, mine, opts)
    opts = opts or {}
    if opts.test or secret(name) or type(name) ~= "string" or name == "" then return false end
    local m = GC.Clean(text)
    if not m then return false end
    local t = tonumber(opts.t) or now()
    local w, key = GC.WStore(), GC.WKey(name)
    local c = w[key]
    if not c then c = { name = name, last = 0, loose = {}, blocks = {} }; w[key] = c end
    if type(c.loose) ~= "table" then c.loose = {} end
    if type(c.blocks) ~= "table" then c.blocks = {} end
    c.closed = nil -- a new line reopens a closed tab
    c.last = math.max(c.last or 0, t)
    while #c.loose >= GC.WCap do table.remove(c.loose, 1) end -- a hard cap on the session list
    c.loose[#c.loose + 1] = GC.WEnc({ t = t, mine = mine, author = mine and (pc(_G.UnitName, "player") or "") or short(name), text = m, evt = mine and "WHISPER_INFORM" or "WHISPER" })
    return true
end

local function nlines(blocks) local n = 0; for _, b in ipairs(blocks) do for _ in b:gmatch("[^\n]+") do n = n + 1 end end return n end
-- blocks + loose lines -> new block list (the last block topped up to WBLOCK lines first); the inputs are not changed
function GC.WJoin(blocks, loose)
    local out = {}
    for i, b in ipairs(blocks) do out[i] = b end
    local cur = out[#out]
    local n = cur and nlines({ cur }) or 0
    local buf = {}
    if cur and n < WBLOCK then buf[1] = cur; out[#out] = nil else n = 0 end
    for _, l in ipairs(loose) do
        buf[#buf + 1] = l; n = n + 1
        if n >= WBLOCK then out[#out + 1] = table.concat(buf, "\n"); buf, n = {}, 0 end
    end
    if #buf > 0 then out[#out + 1] = table.concat(buf, "\n") end
    return out
end
local function pack(c)
    if #c.loose == 0 then return end
    local before = nlines(c.blocks)
    local nb = GC.WJoin(c.blocks, c.loose)
    if nlines(nb) ~= before + #c.loose then return false end -- keep the loose lines, try again next time
    c.blocks, c.loose = nb, {}
    return true
end
-- drop lines older than WDAYS, then the oldest beyond WLINES (blocks only; loose lines are this session's)
function GC.WTrim(t)
    local w = chatDB().w
    local cut, total, refs = (t or now()) - WDAYS * DAY, 0, {}
    local lines = {}
    for k, c in pairs(w) do
        local l = {}
        for _, b in ipairs(c.blocks or {}) do for x in b:gmatch("[^\n]+") do l[#l + 1] = x end end
        lines[k] = l
        total = total + #l + #(c.loose or {})
    end
    for k, l in pairs(lines) do for i, x in ipairs(l) do refs[#refs + 1] = { tonumber(x:match("^(%-?%d+)\t")) or 0, k, i } end end
    table.sort(refs, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end if a[2] ~= b[2] then return a[2] < b[2] end return a[3] < b[3] end)
    local drop, over = {}, total - WLINES
    for _, r in ipairs(refs) do
        if r[1] < cut or over > 0 then drop[r[2]] = drop[r[2]] or {}; drop[r[2]][r[3]] = true; over = over - 1 else break end
    end
    for k, d in pairs(drop) do
        local keepl = {}
        for i, x in ipairs(lines[k]) do if not d[i] then keepl[#keepl + 1] = x end end
        w[k].blocks = GC.WJoin({}, keepl)
    end
    for k, c in pairs(w) do if nlines(c.blocks or {}) + #(c.loose or {}) == 0 then w[k] = nil end end
end
-- PLAYER_LOGOUT: pack every conversation (one failing does not stop the others), then trim. Returns how many failed.
function GC.WPack(t)
    local bad = 0
    for _, c in pairs(chatDB().w) do -- always pack what is already in the saved table (never leave unpacked lines in the file); the session-only store is never written
        if type(c) == "table" and type(c.loose) == "table" and type(c.blocks) == "table" then
            local ok, r = pcall(pack, c)
            if not ok or r == false then bad = bad + 1 end
        end
    end
    local ok = pcall(GC.WTrim, t)
    bad = bad + (ok and 0 or 1)
    GC.packFailed = bad
    if bad > 0 and ns.Diagnostics and ns.Diagnostics.Record then pcall(ns.Diagnostics.Record, "TorporSim whisper history: " .. string.format("%.0f", bad) .. " conversation(s) not packed at logout", nil, { module = "GuildChat" }) end
    return bad
end
-- the newest n lines of a conversation, oldest first: { t, mine, author, text, evt }
function GC.WLoad(key, n)
    local c = GC.WStore()[key]
    if not c then return {} end
    local raw = {}
    for i = #(c.loose or {}), 1, -1 do if #raw < n then raw[#raw + 1] = c.loose[i] end end
    for i = #(c.blocks or {}), 1, -1 do
        if #raw >= n then break end
        local l = {}
        for x in c.blocks[i]:gmatch("[^\n]+") do l[#l + 1] = x end
        for j = #l, 1, -1 do if #raw < n then raw[#raw + 1] = l[j] end end
    end
    local out = {}
    for i = #raw, 1, -1 do local r = GC.WDec(raw[i]); if r then out[#out + 1] = r end end
    return out
end
-- counts only: { lines, convs, oldest (epoch | nil) }
function GC.WStats()
    local st = { lines = 0, convs = 0 }
    for _, c in pairs(GC.WStore()) do
        local n = nlines(c.blocks or {}) + #(c.loose or {})
        if n > 0 then
            st.lines, st.convs = st.lines + n, st.convs + 1
            local first = (c.blocks and c.blocks[1] or (c.loose or {})[1] or ""):match("^(%-?%d+)\t")
            first = tonumber(first)
            if first and (not st.oldest or first < st.oldest) then st.oldest = first end
        end
    end
    return st
end
-- "Clear whisper history": the first click arms, a second within 5 s deletes (this character's whispers only)
local armed
function GC.WClearClick()
    local t = now()
    if armed and t - armed <= 5 then
        armed = nil
        GC.WClear()
        return "cleared"
    end
    armed = t
    return "armed"
end
function GC.WClear()
    wsession = {}
    if type(_G.TorporSimCharDB) == "table" and type(_G.TorporSimCharDB.chat) == "table" then _G.TorporSimCharDB.chat.w = {} end
    GC.PadClear()
    local v = GC.view
    if v and type(v.sel) == "string" and v.sel:find("^w:") then v.sel = "guild"; if v.input then v.input:SetText("") end end
    if GC.changed then GC.changed() end
end
-- open conversations, most recent first: { key, name, last, closed = false }
function GC.Tabs()
    local out = {}
    for k, c in pairs(GC.WStore()) do
        if not c.closed then out[#out + 1] = { key = k, name = c.name or k, last = c.last or 0 } end
    end
    table.sort(out, function(a, b) if a.last ~= b.last then return a.last > b.last end return a.key < b.key end)
    return out
end
function GC.OpenWhisper(name)
    if secret(name) or type(name) ~= "string" or name == "" then return nil end
    local w, key = GC.WStore(), GC.WKey(name)
    if not w[key] then w[key] = { name = name, last = now(), loose = {}, blocks = {} } end
    w[key].closed = nil
    return key
end
function GC.CloseWhisper(key)
    local c = GC.WStore()[key]
    if c then c.closed = true end
    if GC.view and GC.view.sel == "w:" .. tostring(key) then
        GC.PadClear(); GC.view.sel = "guild"
        if GC.view.input then GC.view.input:SetText("") end
    end
    if GC.changed then GC.changed() end
end

---------------------------------------------------------------- F087: the paste pad (many pasted lines -> one send per Enter)
-- The input line itself is the pad: a multi-line paste is cut into sendable lines, the first goes out on that Enter and the next is put in
-- the box, so every send is the player's own hardware Enter. Nothing is sent in combat or while the client locks chat messages.
local pad = { q = {} }
function GC.PadSplit(text)
    local out = {}
    if secret(text) or type(text) ~= "string" then return out end
    text = text:gsub("|K.-|k", ""):gsub("[%z\1-\8\11\12\14-\31]", ""):gsub("\r\n", "\n"):gsub("\r", "\n")
    for line in (text .. "\n"):gmatch("(.-)\n") do
        line = line:gsub("\t", " "):gsub("^%s+", ""):gsub("%s+$", "")
        while #line > PAD_LEN do
            local cut = PAD_LEN
            for i = PAD_LEN, math.floor(PAD_LEN / 2), -1 do if line:sub(i, i) == " " then cut = i; break end end
            out[#out + 1] = (line:sub(1, cut):gsub("%s+$", "")); line = line:sub(cut + 1):gsub("^%s+", "")
            if #out >= PAD_MAX then return out end
        end
        if line ~= "" then out[#out + 1] = line end
        if #out >= PAD_MAX then return out end
    end
    return out
end
local function locked()
    if pc(_G.InCombatLockdown) then return true end
    local C = _G.C_ChatInfo
    return C and pc(C.InChatMessagingLockdown) and true or false
end
GC.Locked = locked
function GC.PadClear() pad = { q = {} } end
-- load pasted text for a chat type ("WHISPER" + target, "GUILD"); returns the first line (what goes in the box)
function GC.PadLoad(text, ctype, target)
    local l = GC.PadSplit(text)
    if ctype == "WHISPER" and (type(target) ~= "string" or target == "") then l = {} end -- a whisper pad always has its target
    pad = { q = l, ct = ctype, target = target }
    pad.cur = table.remove(pad.q, 1)
    return pad.cur
end
function GC.PadLeft() return (pad.cur and 1 or 0) + #pad.q end
function GC.PadActive() return pad.cur ~= nil end
function GC.PadTarget() return pad.ct, pad.target end
function GC.PadEdit(text) if pad.cur and type(text) == "string" and not text:find("^%s*$") then pad.cur = text:sub(1, PAD_LEN) end end
-- send the current line (call from the Enter handler only); -> the next line | nil when done, or nil, "locked" (nothing sent, queue kept)
function GC.PadSend()
    if not pad.cur then return nil, "empty" end
    if locked() then return nil, "locked" end
    if pad.ct == "WHISPER" and (type(pad.target) ~= "string" or pad.target == "") then return nil, "failed" end
    if not GC.SendChat(pad.cur, pad.ct or "GUILD", pad.target) then return nil, "failed" end
    pad.cur = table.remove(pad.q, 1)
    return pad.cur
end

---------------------------------------------------------------- the client's guild club stream (when Forever gives readable text)
local function guildStream()
    local C = _G.C_Club
    if type(C) ~= "table" then return nil end
    local club = pc(C.GetGuildClubId)
    if not club then return nil end
    local streams = pc(C.GetStreams, club)
    for _, s in ipairs(type(streams) == "table" and streams or {}) do
        if type(s) == "table" and (s.streamType == 1 or s.name == "Guild") then return club, s.streamId end -- Enum.ClubStreamType.Guild = 1
    end
    return nil
end
-- client messages ({ messageId = { epoch (us) }, author = { name }, content }) -> lines
function GC.FromClub(msgs)
    local out = {}
    for _, m in ipairs(type(msgs) == "table" and msgs or {}) do
        if type(m) == "table" and not m.destroyed and type(m.messageId) == "table" and tonumber(NS(m.messageId.epoch)) then
            out[#out + 1] = { t = math.floor(m.messageId.epoch / 1e6), n = m.author and m.author.name, m = m.content, c = "g" }
        end
    end
    return out
end
function GC.Pull()
    local C, club, stream = _G.C_Club, guildStream()
    if not club then return 0 end
    local n = 0
    local ranges = pc(C.GetMessageRanges, club, stream)
    for _, r in ipairs(type(ranges) == "table" and ranges or {}) do
        if type(r) == "table" and r.oldestMessageId and r.newestMessageId then
            n = n + GC.Add(GC.FromClub(pc(C.GetMessagesInRange, club, stream, r.oldestMessageId, r.newestMessageId)))
            GC.oldest = GC.oldest or r.oldestMessageId
        end
    end
    return n
end
-- scrolled to the top: ask the client for older stream messages (they arrive with CLUB_MESSAGE_HISTORY_RECEIVED)
function GC.LoadOlder()
    local C, club, stream = _G.C_Club, guildStream()
    if not (club and GC.oldest) then return false end
    pc(C.RequestMoreMessagesBefore, club, stream, GC.oldest, 50)
    return true
end

---------------------------------------------------------------- roster
local function lastOnline(i)
    local y, mo, d, h = pc(_G.GetGuildRosterLastOnline, i)
    y, mo, d, h = tonumber(y), tonumber(mo), tonumber(d), tonumber(h)
    if (y or 0) > 0 then return y .. "y" elseif (mo or 0) > 0 then return mo .. "mo" elseif (d or 0) > 0 then return d .. "d" elseif (h or 0) > 0 then return h .. "h" end
    return y and "<1h" or "?"
end
-- online first, then rank (0 = guild master), level high to low, name
function GC.SortRoster(list)
    table.sort(list, function(a, b)
        if (a.online and 1 or 0) ~= (b.online and 1 or 0) then return a.online and true or false end
        if a.rank ~= b.rank then return a.rank < b.rank end
        if a.level ~= b.level then return a.level > b.level end
        return a.name < b.name
    end)
    return list
end
-- -> members {name, rank, rankName, level, class, zone, note, online, last}, online count, total
function GC.Roster(showOffline)
    local list, on = {}, 0
    local was = pc(_G.GetGuildRosterShowOffline)
    if was == false then pc(_G.SetGuildRosterShowOffline, true) end -- read everyone; the game's own setting is put back
    local total = tonumber((pc(_G.GetNumGuildMembers))) or 0
    for i = 1, math.min(total, 1000) do
        local ok, full, rankName, rankIndex, level, _, zone, note, _, online, _, classFile = pcall(_G.GetGuildRosterInfo, i)
        full = ok and NS(full)
        if type(full) == "string" and full ~= "" then
            local m = { name = short(full), full = full, rank = tonumber(NS(rankIndex)) or 9, rankName = NS(rankName), level = tonumber(NS(level)) or 0,
                class = NS(classFile), zone = NS(zone), note = NS(note), online = NS(online) and true or false }
            if m.online then on = on + 1 else m.last = lastOnline(i) end
            if m.online or showOffline then list[#list + 1] = m end
        end
    end
    if was == false then pc(_G.SetGuildRosterShowOffline, false) end
    return GC.SortRoster(list), on, total
end

-- one chat line for the message frame: "[19:30] [Name]: text" (date in front on another day), the name a class-coloured player link
function GC.Format(l, classOf, t)
    local T = ns.Theme
    local d = (_G.date or os.date)
    local stamp = d("%Y%m%d", l.t) == d("%Y%m%d", t or now()) and d("%H:%M", l.t) or d("%d %b %H:%M", l.t)
    local hex = T and T.ClassColor and classOf and classOf[l.n] and T.ClassColor(classOf[l.n]).hex or "40FF40"
    local tag = l.c == "o" and "|cff40c040[Officer]|r " or ""
    return string.format("|cff808080[%s]|r %s|Hplayer:%s|h|cff%s[%s]|r|h: %s", stamp, tag, l.n, hex, l.n, l.m)
end

-- a stranger's text is shown, never interpreted: every "|" is doubled, then only a complete item/spell/quest/achievement/enchant/talent link
-- (colour + |H..|h[label]|h|r) is turned back into a real link
local function esc(x) return (tostring(x):gsub("|", "||")) end
local function safe(x)
    x = esc(x)
    x = x:gsub("||c(%x%x%x%x%x%x%x%x)||H(%a+):([^|]*)||h%[([^|]*)%]||h||r", function(c, k, d, l)
        if k == "item" or k == "spell" or k == "quest" or k == "achievement" or k == "enchant" or k == "talent" then
            return "|c" .. c .. "|H" .. k .. ":" .. d .. "|h[" .. l .. "]|h|r"
        end
        return "||c" .. c .. "||H" .. k .. ":" .. d .. "||h[" .. l .. "]||h||r"
    end)
    return x
end
-- a saved whisper line for the message frame: "[19:30] Name: text" (pink; our own lines say "You")
function GC.WFormat(r, t)
    local d = (_G.date or os.date)
    local stamp = d("%Y%m%d", r.t) == d("%Y%m%d", t or now()) and d("%H:%M", r.t) or d("%d %b %H:%M", r.t)
    local who = r.mine and "You" or (r.author ~= "" and r.author or "?")
    return string.format("|cff808080[%s]|r |cffff80ff%s:|r %s", stamp, esc(who), safe(r.text))
end

---------------------------------------------------------------- 4.20.1: the channel rail, per-channel lines, unread, levels, the send target
-- One page: the rail lists Guild, Officer (when readable), Party/Raid, Say, every whisper conversation and the joined numbered channels.
-- Guild/Officer read this file's store, whispers this file's whisper store, everything else the chat bridge's conversations (Chat.lua,
-- kept by ChatHistory.lua). View keys: "guild", "officer", "party", "raid", "say", "ch:<name>", "w:<whisper key>" (the prefix keeps a
-- player named "Raid" apart from the Raid channel). Clean-room: built from the owner's screenshots and spec only.
local SHOW = 500 -- lines drawn per channel (older ones stay in the store)
GC.SHOW = SHOW
local GREEN, OFFC, PINK = { 0.25, 1, 0.25 }, { 0.25, 0.75, 0.25 }, { 1, 0.5, 1 }
local function nkey(n)
    if type(n) ~= "string" or n == "" then return nil end
    local k = ns.NameKey and ns.NameKey(n)
    return k or n:lower()
end
local function kindLines(key)
    local want, out = key == "officer" and "o" or "g", {}
    for _, l in ipairs(GC.Lines()) do if (l.c or "g") == want then out[#out + 1] = l end end
    return out
end
-- the client's state the rail needs: in guild/group/raid, officer, joined channels { [key] = number } and { [key] = { num, name } }
function GC.Ctx()
    local C = ns.Chat
    local ctx = C and C.Context and C.Context() or { inGuild = pc(_G.IsInGuild) and true or false, inGroup = pc(_G.IsInGroup) and true or false,
        inRaid = pc(_G.IsInRaid) and true or false, channels = {} }
    ctx.joined = C and C.ReadChannels and C.ReadChannels() or {}
    return ctx
end
function GC.Unread(key)
    if key:find("^w:") then return GC.unread and GC.unread[key:sub(3)] or 0 end
    local c = ns.Chat and ns.Chat.Conv and ns.Chat.Conv(key)
    return c and tonumber(c.unread) or 0
end
function GC.MarkRead(key)
    if type(key) ~= "string" then return end
    if key:find("^w:") then if GC.unread then GC.unread[key:sub(3)] = nil end return end
    local c = ns.Chat and ns.Chat.Conv and ns.Chat.Conv(key)
    if c then c.unread, c.mention = 0, 0 end
end
-- -> { { key, label, num?, unread, whisper? } } in rail order
function GC.Rail(ctx)
    local out = {}
    local function add(key, label, num) out[#out + 1] = { key = key, label = label, num = num, unread = GC.Unread(key), whisper = key:find("^w:") and true or nil } end
    if ctx.inGuild then
        add("guild", L["Guild"])
        if ctx.officer == true or (ctx.officer == nil and #kindLines("officer") > 0) then add("officer", L["Officer"]) end
    end
    if ctx.inRaid then add("raid", L["Raid"]) elseif ctx.inGroup then add("party", L["Party"]) end
    add("say", L["Say"])
    for _, w in ipairs(GC.Tabs()) do -- Forever: "First-Surname" reads "First Surname"; a same-realm "Name-Realm" reads "Name"
        local nm = w.key:find("-", 1, true) and tostring(w.name) or short(w.name)
        add("w:" .. w.key, (nm:gsub("%-", " ")))
    end
    local ch = {}
    for key, j in pairs(ctx.joined or {}) do ch[#ch + 1] = { key = key, num = j.num, name = j.name } end
    table.sort(ch, function(a, b) return a.num < b.num end)
    local C = ns.Chat
    for _, j in ipairs(ch) do add(j.key, C and C.ChannelLabel and C.ChannelLabel(j.name) or j.name, j.num) end
    return out
end
-- where the input sends for a view key: chat type + target, or nil when that channel cannot take a line now (never a fallback)
local FIXED = { guild = "GUILD", officer = "OFFICER", say = "SAY", party = "PARTY", raid = "RAID" }
function GC.SendTarget(key, ctx)
    if type(key) ~= "string" then return nil end
    if key:find("^w:") then local c = GC.WStore()[key:sub(3)]; if c then return "WHISPER", (tostring(c.name):gsub(" ", "-")) end return nil end -- Forever: First-Surname
    if key:find("^ch:") then local n = ctx.channels and ctx.channels[key]; if n then return "CHANNEL", n end return nil end
    local ct = FIXED[key]
    if (ct == "GUILD" or ct == "OFFICER") and not ctx.inGuild then return nil end
    if ct == "OFFICER" and ctx.officer == false then return nil end
    if ct == "PARTY" and not ctx.inGroup then return nil end
    if ct == "RAID" and not ctx.inRaid then return nil end
    return ct
end
-- level: the guild roster, then the chat's cache (friends list), then the who / LFG cache; nil when unknown
function GC.LevelOf(name, levels)
    local k = nkey(name)
    if not k then return nil end
    local l = levels and levels[k]
    local C = ns.Chat
    if not l and C and C.Level then l = C.Level(name) or C.Level(k) end
    local F = ns.LFG
    if not l and F and type(F.levels) == "table" then l = F.levels[k] end
    l = tonumber(l)
    return l and l > 0 and l or nil
end
-- the guild's message of the day: once per new text, at the time it was first seen (TorporSimDB.guildMotd; session only when not kept)
-- keyed by guild name (alts in other guilds keep their own); one record per guild
local motdSession = {}
local function motdStore()
    local db = _G.TorporSimDB
    if not (keep() and type(db) == "table") then return motdSession end
    if type(db.guildMotd) ~= "table" or db.guildMotd.m then db.guildMotd = {} end
    return db.guildMotd
end
local function guildName() local g = pc(_G.GetGuildInfo, "player"); return type(g) == "string" and g ~= "" and g or nil end -- nil: not known yet
function GC.Motd()
    local g = guildName()
    local r = g and motdStore()[g]
    return type(r) == "table" and type(r.m) == "string" and tonumber(r.t) and r or nil
end
function GC.NoteMotd(text, t)
    local m = GC.Clean(text)
    if not m then return end
    local g = guildName()
    if not g then return end
    local cur = GC.Motd()
    if cur and cur.m == m then return end
    motdStore()[g] = { t = tonumber(t) or now(), m = m }
end
-- the newest n records of a view key, oldest first, in the chat bridge's record shape (ChatView.Render draws them).
-- who = { level = { [name key] = level }, class = { [name key] = class } } from the roster.
function GC.Records(key, who, n)
    who, n = who or {}, n or SHOW
    local C, out = ns.Chat, {}
    if not who.level then who = GC.Who() end
    local function speech(t, author, body, colour, mine)
        local k = nkey(author)
        return { time = t, kind = "speech", author = author, body = body, text = body, target = tostring(author):gsub(" ", "-"), ltype = "player", colour = colour, mine = mine,
            class = (k and who.class and who.class[k]) or (C and C.Class and C.Class(author)) or nil, level = GC.LevelOf(author, who.level) }
    end
    if key == "guild" or key == "officer" then
        local l = kindLines(key)
        for i = math.max(1, #l - n + 1), #l do out[#out + 1] = speech(l[i].t, l[i].n, l[i].m, key == "guild" and GREEN or OFFC) end
        local m = key == "guild" and GC.Motd()
        if m then
            local at = #out + 1
            for i, r in ipairs(out) do if r.time > m.t then at = i; break end end
            table.insert(out, at, { time = m.t, kind = "line", text = string.format(L["Guild Message of the Day: \"%s\""], m.m), body = "", colour = GREEN })
        end
    elseif key:find("^w:") then
        local me = pc(_G.UnitName, "player") or L["You"]
        for _, r in ipairs(GC.WLoad(key:sub(3), n)) do out[#out + 1] = speech(r.t, r.mine and me or r.author, safe(r.text), PINK, r.mine) end
    else
        local c = C and C.Conv and C.Conv(key)
        local h = c and c.history or {}
        for i = math.max(1, #h - n + 1), #h do
            local r = h[i]
            if not r.secret and r.kind == "speech" and not r.level then -- a copy with the level filled in; the bridge's record stays as it is
                local x = {}
                for k2, v2 in pairs(r) do x[k2] = v2 end
                x.level = GC.LevelOf(r.author, who.level)
                r = x
            end
            out[#out + 1] = r
        end
    end
    return out
end
-- the roster as lookups { level = {}, class = {} } by name key (offline members too)
function GC.Who()
    local who = { level = {}, class = {} }
    for _, m in ipairs((GC.Roster(true))) do
        local k = nkey(m.full)
        if k then who.level[k], who.class[k] = m.level, m.class end
        local s = nkey(m.name)
        if s and not who.level[s] then who.level[s], who.class[s] = m.level, m.class end
    end
    return who
end
-- records -> { { text, r, g, b } } for the message frame: icon, HH:MM, (level), name, text; a day line before each new day
function GC.RenderLines(recs)
    local V = ns.ChatView
    if V and V.Render then return V.Render(recs, { layout = "line", hour24 = true, dayFirst = true, iconSize = 14 }) end
    local out, d = {}, (_G.date or os.date)
    for _, r in ipairs(recs) do
        local c = r.colour or {}
        out[#out + 1] = { text = d("%H:%M", r.time) .. " " .. (r.kind == "speech" and (tostring(r.author) .. ": " .. tostring(r.body)) or tostring(r.text)), r = c[1], g = c[2], b = c[3] }
    end
    return out
end
-- one send through the client's chat API (C_ChatInfo first, the old global as a fallback); only ever from the player's Enter
local function sendChat(msg, ct, tgt)
    local C = _G.C_ChatInfo
    local f = (type(C) == "table" and type(C.SendChatMessage) == "function" and C.SendChatMessage) or _G.SendChatMessage
    if type(f) ~= "function" then return false end
    return (pcall(f, msg, ct, nil, tgt))
end
GC.SendChat = sendChat

---------------------------------------------------------------- events
function GC.OnEvent(e, msg, author)
    if e == "CHAT_MSG_GUILD" and ns.Service then pcall(ns.Service.Offer, author, msg) end -- F086: live guild lines only
    if e == "CHAT_MSG_GUILD" or e == "CHAT_MSG_OFFICER" then GC.Add({ { t = now(), n = author, m = msg, c = e == "CHAT_MSG_OFFICER" and "o" or "g" } })
    elseif e == "CHAT_MSG_WHISPER" or e == "CHAT_MSG_WHISPER_INFORM" then
        -- from others: msg, author; our own: msg, target (both arrive in the same argument slot)
        local mine = e == "CHAT_MSG_WHISPER_INFORM"
        if GC.WRecord(author, msg, mine) then
            local v, key = GC.view, GC.WKey(author)
            if not (v and v.sel == "w:" .. key and v.pane and v.pane:IsVisible()) and not mine then GC.unread = GC.unread or {}; GC.unread[key] = (GC.unread[key] or 0) + 1 end
            if GC.changed then GC.changed() end
        end
    elseif e == "PLAYER_LOGOUT" then pcall(GC.WPack)
    elseif e == "PLAYER_REGEN_ENABLED" then if GC.view and GC.view.keysOff then GC.Keys() end
    elseif e == "CLUB_MESSAGE_HISTORY_RECEIVED" or e == "INITIAL_CLUBS_LOADED" then GC.Pull()
    elseif e == "GUILD_ROSTER_UPDATE" or e == "GUILD_MOTD" then
        if e == "GUILD_MOTD" then GC.NoteMotd(msg) else GC.NoteMotd(pc(_G.GetGuildRosterMOTD)) end -- the name may arrive after the MOTD event
        if GC.rosterChanged then GC.rosterChanged() end
    end
end
-- Chat.lua calls this for every new line of any conversation. At most every 0.3 s while the page is open: the rail's unread counts,
-- and the lines only when the selected channel got one (no roster scan here: that follows GUILD_ROSTER_UPDATE)
function GC.OnRecord(c)
    local v = GC.view
    if not (v and v.pane and v.pane:IsVisible() and v.railList) then return end
    if type(c) == "table" and c.key == v.sel then v.linesDirty = true end
    local function run()
        v.wait = false
        if not v.pane:IsVisible() then return end
        GC.Light()
    end
    local after = _G.C_Timer and _G.C_Timer.After
    if not after then return run() end
    if v.wait then return end
    v.wait = true
    if not pcall(after, 0.3, run) then v.wait = false end
end
local ef = _G.CreateFrame and _G.CreateFrame("Frame")
if ef then
    for _, e in ipairs({ "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CLUB_MESSAGE_HISTORY_RECEIVED", "INITIAL_CLUBS_LOADED", "GUILD_ROSTER_UPDATE", "GUILD_MOTD", "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM", "PLAYER_LOGOUT", "PLAYER_REGEN_ENABLED" }) do
        pcall(ef.RegisterEvent, ef, e)
    end
    ef:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("guildchat", function(_, e, ...) GC.OnEvent(e, ...) end))
end

---------------------------------------------------------------- the page
-- left: the channel rail; centre: the selected channel's lines and the input; right: the guild roster (two-line rows)
local RAILW, ROSTERW, ROSTERW_S, ROWH, RROWH, RAILH = 160, 250, 200, 20, 30, 22 -- ROSTERW_S: the roster in a narrow window
GC.RAILW, GC.ROSTERW = RAILW, ROSTERW
local function classIcon(tex, class)
    local tc = _G.CLASS_ICON_TCOORDS and class and _G.CLASS_ICON_TCOORDS[class]
    if tc then tex.tex:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"); tex.tex:SetTexCoord(tc[1], tc[2], tc[3], tc[4]); tex:Show()
    else tex:Hide() end
end
-- the chat's place goes back to the chat (a rail click from Groups / Games / Players / Applicants)
local function chatMode(v)
    if v.gmode then GC.SetGroups(false) end
    if v.games then GC.ShowGames(false) end
    if v.players then v.players = false; v.psel = nil; if v.plist then v.plist.show(false) end; if v.hint then v.hint:Hide() end end
    local LC = ns.LFGCards
    if LC and LC.shown then LC.shown = false; pcall(LC.Paint) end
end
local function build(pane)
    local T, P = ns.Theme, ns.Panels
    local v = { off = false, open = false, pane = pane }
    GC.view = v
    local X0 = RAILW + 8 -- where the chat column starts
    -- top strip: message of the day, guild information behind "Info"
    v.motd = T.Text(pane, "", T.C.gold); v.motd:SetPoint("TOPLEFT", 0, -4); v.motd:SetPoint("RIGHT", pane, "RIGHT", -196, 0)
    v.motd:SetJustifyH("LEFT"); v.motd:SetJustifyV("TOP")
    v.info = T.Text(pane, "", T.C.text); v.info:SetPoint("TOPLEFT", v.motd, "BOTTOMLEFT", 0, -4); v.info:SetPoint("RIGHT", pane, "RIGHT", -196, 0)
    v.info:SetJustifyH("LEFT"); v.info:SetJustifyV("TOP")
    v.more = T.Button(pane, "Info", 60, function() v.open = not v.open; GC.Refresh() end, false, 18); v.more:SetPoint("TOPRIGHT", 0, -2)
    v.more.tip = "Message of the day in full and the guild information"
    local PM = ns.PlayerMarks
    if PM then -- F266: the player marks list takes the chat's place (no new window)
        v.playersB = T.Button(pane, "Players", 64, function() if v.gmode then GC.SetGroups(false) end; local LC = ns.LFGCards; if LC and LC.shown then LC.shown = false; LC.Paint() end; v.players = not v.players; v.games = false; v.psel = nil; v.input:SetText(""); GC.Refresh() end, false, 18)
        v.playersB:SetPoint("TOPRIGHT", -64, -2)
        v.playersB.tip = "Players you grouped with (last 50) and players you marked Like or Avoid, with a note. This computer only."
    end
    v.groupsB = T.Button(pane, "Groups", 60, function() GC.SetGroups(not v.gmode) end, false, 18); v.groupsB:SetPoint("TOPRIGHT", -132, -2)
    v.groupsB.tip = "Who is looking for a group right now (LFG chat) and the groups you ran with before. Memory only, never uploaded."
    local GM = ns.Games
    if GM and GM.Build then -- F338: the mini-games view takes the chat's place (no new window)
        v.gamesB = T.Button(pane, "Games", 56, function() GC.ShowGames(not v.games) end, false, 18)
        v.gamesB:SetPoint("TOPRIGHT", -196, -2)
        v.gamesB.tip = "Dice duel, tic-tac-toe and trivia against a guildmate who runs TorporSim"
    end
    -- F420: with TorporSim Chat on, the guild conversation also lives in the chat window (reads this store; no second copy)
    v.openChat = T.Button(pane, L["Open in chat"], 84, function() local X = ns.ChatSocial; if X and X.OpenGuild then X.OpenGuild() end end, false, 18)
    v.openChat:SetPoint("TOPRIGHT", -262, -2); v.openChat:Hide()
    v.openChat.tip = L["Open the guild conversation in TorporSim Chat"]
    v.body = _G.CreateFrame("Frame", nil, pane); v.body:SetPoint("BOTTOMRIGHT", 0, 0)
    -- left: the channel rail (click: show that channel and send there; right-click a whisper: close it)
    v.rail = _G.CreateFrame("Frame", nil, v.body)
    v.rail:SetPoint("TOPLEFT", 0, 0); v.rail:SetPoint("BOTTOMLEFT", 0, 0); v.rail:SetWidth(RAILW)
    local rbg = T.Fill(v.rail, { 0, 0, 0, 0.3 }, "BACKGROUND"); rbg:SetAllPoints()
    v.railHead = T.Text(v.rail, L["CHANNELS"], T.C.muted); v.railHead:SetPoint("TOPLEFT", 8, -5)
    v.railRows = {}
    v.railList = P.NewList(v.rail, "TorporSimGuildChatRail", 10, RAILH, function(p)
        local r = T.Row(p, RAILH)
        r.icon:Hide()
        r.name:ClearAllPoints(); r.name:SetPoint("LEFT", 8, 0); r.name:SetPoint("RIGHT", r.val, "LEFT", -2, 0); r.name:SetWidth(0)
        r.val:SetWidth(24)
        r.mark = T.Fill(r, T.C.gold, "ARTWORK"); r.mark:SetPoint("TOPLEFT"); r.mark:SetPoint("BOTTOMLEFT"); r.mark:SetWidth(2); r.mark:Hide()
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn)
            local e = self.e
            if not e then return end
            if btn == "RightButton" then if e.whisper then GC.CloseWhisper(e.key:sub(3)) end return end
            GC.Select(e.key)
        end)
        return r
    end, function(r, i)
        local e = v.railRows[i]
        r.e = e
        local on = e.key == v.sel
        r.bg:SetShown(on); r.mark:SetShown(on)
        local num = e.num and ("|cff808080" .. string.format("%.0f", e.num) .. "|r  ") or ""
        r.name:SetText(num .. e.label); T.SetColor(r.name, on and T.C.gold or e.whisper and PINK or T.C.text)
        r.val:SetText(e.unread > 0 and (e.unread > 99 and "99+" or string.format("%.0f", e.unread)) or "")
        r.tip = { e.num and (string.format("%.0f. ", e.num) .. e.label) or e.label,
            e.whisper and L["Click: show and whisper here - right-click: close (the history stays)"] or L["Click: show this channel and type here"] }
    end, 0, -20, RAILW).fill(18, 26)
    v.clr = T.Button(v.rail, "Clear whispers", RAILW - 12, function()
        local r = GC.WClearClick()
        v.clr:SetText(r == "armed" and "Click again" or "Clear whispers"); GC.armedShown = r == "armed"
        if r == "cleared" then GC.armedShown = false; GC.Refresh() end
    end, false, 18)
    v.clr:SetPoint("BOTTOMLEFT", 6, 4)
    v.clr.tip = "Delete the saved whisper history of this character (this computer only). Click twice within 5 seconds."
    -- right: roster, two lines a member (name + level, then zone)
    v.rcol = _G.CreateFrame("Frame", nil, v.body); v.rcol:SetPoint("TOPRIGHT", 0, 0); v.rcol:SetPoint("BOTTOMRIGHT", 0, 0); v.rcol:SetWidth(ROSTERW)
    v.count = T.Text(v.rcol, "", T.C.gold); v.count:SetPoint("TOPLEFT", 0, -2)
    v.offB = T.Button(v.rcol, "Show offline", 84, function() v.off = not v.off; v.list.scrollTo(0); GC.Refresh() end, false, 18)
    v.offB:SetPoint("TOPRIGHT", v.rcol, "TOPRIGHT", 0, 0)
    v.rbox = _G.CreateFrame("Frame", nil, v.rcol); v.rbox:SetPoint("TOPLEFT", 0, -22); v.rbox:SetPoint("BOTTOMRIGHT", 0, 0)
    v.list = P.NewList(v.rbox, "TorporSimGuildChatRoster", 10, RROWH, function(p)
        local r = T.Row(p, RROWH)
        r.name:ClearAllPoints(); r.name:SetPoint("TOPLEFT", r.icon, "TOPRIGHT", 6, 5); r.name:SetPoint("RIGHT", r.val, "LEFT", -4, 0); r.name:SetWidth(0)
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetPoint("RIGHT", r, "RIGHT", -8, 0)
        r.val:ClearAllPoints(); r.val:SetPoint("TOPRIGHT", -8, -4); r.val:SetWidth(26)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn) -- left: whisper (opens the chat box), right: invite to group
            local m = self.m
            if not m then return end
            if _G.IsShiftKeyDown and _G.IsShiftKeyDown() and ns.Guild and ns.Guild.BadOn and ns.Guild.BadOn() then -- shift-click: avoid list on/off (F165)
                local G = ns.Guild
                if G.BadHas(m.name) then G.BadRemove(m.name) else G.BadAdd(m.name, "", m.class) end
                return GC.Refresh()
            end
            if btn == "RightButton" then
                local inv = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
                pc(inv, m.full)
            elseif _G.IsShiftKeyDown and _G.IsShiftKeyDown() then pc(_G.ChatFrame_SendTell, m.full) -- the game's own whisper box
            else GC.SelectWhisper(m.full, true) end
        end)
        return r
    end, function(r, i)
        local m = v.roster[i]
        r.m = m
        r.bg:SetShown(i % 2 == 0)
        classIcon(r.icon, m.class)
        r.icon:SetAlpha(m.online and 1 or 0.4)
        local bad = ns.Guild and ns.Guild.BadHas and ns.Guild.BadOn() and ns.Guild.BadHas(m.name) -- F165: red name, private
        r.name:SetText(m.name); T.SetColor(r.name, bad and { 1, 0.25, 0.25 } or m.online and T.ClassColor(m.class) or T.C.muted)
        local GS = ns.GearScore -- 4.20 F237: the score they shared (consent "gear"), kept while they are offline
        local gs = GS and GS.Of(m.full)
        local gc = gs and ns.Raid and select(2, ns.Raid.Grade(gs.s / 10, gs.l)) -- F063: the grade colour
        local where = m.online and (m.zone or "") or ("last on " .. (m.last or "?"))
        r.sub:SetText(gs and (string.format(gc and ("|cff" .. gc .. "GS %.0f|r") or "GS %.0f", gs.s / 10) .. "  " .. where) or where)
        r.val:SetText(tostring(m.level))
        r.tip = { m.full, string.format("Level %d %s - %s", m.level, tostring(m.class or ""):lower(), tostring(m.rankName or "")),
            m.online and m.zone or ("Last online " .. (m.last or "?") .. " ago"), GS and GS.Line(m.full) or false, (m.note and m.note ~= "") and ("Note: " .. m.note) or false, -- false, not nil: ipairs stops at a hole
            bad and ("On your private avoid list" .. ((bad.note or "") ~= "" and (": " .. bad.note) or "")) or false,
            "Click: whisper here - right-click: invite" .. (ns.Guild and ns.Guild.BadOn and ns.Guild.BadOn() and " - shift-click: avoid list" or " - shift-click: game whisper box") }
    end, 0, 0, ROSTERW - 22).fill(22, 0)
    -- centre: the selected channel's name, its lines (mouse wheel; at the top of Guild it asks the client for older lines) and the input
    v.title = T.Text(v.body, "", T.C.gold, true); v.title:SetPoint("TOPLEFT", X0, -3); v.title:SetWordWrap(false)
    v.chat = _G.CreateFrame("ScrollingMessageFrame", nil, v.body)
    v.chat:SetPoint("TOPLEFT", X0, -24); v.chat:SetPoint("BOTTOMRIGHT", v.rcol, "BOTTOMLEFT", -10, 72)
    v.status = T.Text(v.body, "", T.C.muted); v.status:SetPoint("BOTTOMLEFT", v.body, "BOTTOMLEFT", X0 + 6, 30)
    v.status:SetPoint("RIGHT", v.chat, "RIGHT", 0, 0); v.status:SetJustifyH("LEFT")
    pcall(function()
        local okF = pcall(v.chat.SetFontObject, v.chat, _G.TorporBodyBig or "GameFontHighlight")
        if not okF then v.chat:SetFontObject("GameFontHighlight") end
        v.chat:SetJustifyH("LEFT"); v.chat:SetFading(false); v.chat:SetMaxLines(SHOW + 200)
        v.chat:SetHyperlinksEnabled(true); v.chat:EnableMouseWheel(true); v.chat:SetIndentedWordWrap(true)
    end)
    v.chat:SetScript("OnMouseWheel", function(self, delta)
        if delta > 0 then
            if self.AtTop and self:AtTop() and v.sel == "guild" then GC.LoadOlder() end
            self:ScrollUp()
        else self:ScrollDown() end
    end)
    -- a name: left click whispers here, right click opens the game's own player menu (SetItemRef); item and other links: the game's tooltip
    v.chat:SetScript("OnHyperlinkClick", function(self, link, text, button)
        local name = type(link) == "string" and link:match("^player:([^:]+)")
        if name and button ~= "RightButton" then
            if GC.SelectWhisper(name, true) == nil then pc(_G.ChatFrame_SendTell, name) end
            return
        end
        local V = ns.ChatView
        if V and V.HyperClick then V.HyperClick(self, link, text, button)
        else pc(_G.SetItemRef, link, text, button, _G.DEFAULT_CHAT_FRAME) end
    end)
    v.chat:SetScript("OnHyperlinkEnter", function(self, link) local V = ns.ChatView; if V and V.HyperEnter then V.HyperEnter(self, link) end end)
    v.chat:SetScript("OnHyperlinkLeave", function() local V = ns.ChatView; if V and V.HyperLeave then V.HyperLeave() end end)
    local bg = T.Fill(v.chat, { 0, 0, 0, 0.25 }, "BACKGROUND"); bg:SetAllPoints()
    v.chatBg = bg
    local ok, eb = pcall(_G.CreateFrame, "EditBox", "TorporSimGuildChatInput", v.body, "InputBoxTemplate")
    if not ok then eb = _G.CreateFrame("EditBox", nil, v.body) end
    eb:SetHeight(22); eb:SetPoint("BOTTOMLEFT", X0 + 6, 4); eb:SetPoint("RIGHT", v.chat, "RIGHT", 0, 0); eb:SetAutoFocus(false)
    pcall(eb.SetFontObject, eb, _G.TorporBodyBig or "GameFontHighlight")
    pcall(eb.SetMaxLetters, eb, 2000) -- room for a paste; the pad cuts it into sendable lines
    v.ph = T.Text(eb, L["Click or press Enter to chat"], T.C.muted); v.ph:SetPoint("LEFT", 4, 0)
    local function ph() v.ph:SetShown((eb:GetText() or "") == "" and not (eb.HasFocus and eb:HasFocus())) end
    eb:SetScript("OnEditFocusGained", function() v.ph:Hide() end)
    eb:SetScript("OnEditFocusLost", ph)
    eb:SetScript("OnEnterPressed", function(self) -- only ever the player's own Enter sends
        if v.players then -- the Players view: Enter saves the note of the selected, marked player; nothing is sent
            local s = self:GetText() or ""
            local m = v.psel and PM.Get(v.psel)
            if m then PM.Set(v.psel, m.k, s) end
            self:SetText(""); self:ClearFocus()
            return
        end
        GC.Enter(self)
    end)
    eb:SetScript("OnEscapePressed", function(self) GC.PadClear(); self:SetText(""); GC.PadStatus(); self:ClearFocus() end)
    eb:SetScript("OnTextChanged", function(self, user) ph(); if user and not v.players then GC.PadStatus(self:GetText()) end end)
    v.input = eb
    -- Enter while the page is open (and nothing has the keyboard): the cursor goes to our input. Every other key passes on to the game.
    -- Only out of combat: the keyboard is taken only once "pass on" is set; after Enter the flag goes back to "pass on" on the next
    -- frame, and if a fight started in between the page lets go of the keyboard (taken again after the fight, GC.Keys).
    v.keyFrame = pane
    pcall(pane.SetScript, pane, "OnKeyDown", function(self, key)
        if key ~= "ENTER" or not eb:IsShown() or pc(_G.InCombatLockdown) then return end
        if not pcall(self.SetPropagateKeyboardInput, self, false) then return end
        pcall(eb.SetFocus, eb)
        local function back()
            if pc(_G.InCombatLockdown) or not pcall(self.SetPropagateKeyboardInput, self, true) then pcall(self.EnableKeyboard, self, false); v.keysOff = true end
        end
        local after = _G.C_Timer and _G.C_Timer.After
        if not (after and pcall(after, 0, back)) then back() end
    end)
    GC.Keys()
    if ns.Service and ns.Service.Build then -- F086: the service desk strip folds into this page, no window of its own (the row under the lines)
        local sv = ns.Service.Build(v.body)
        if sv then
            sv.icon:SetPoint("TOPLEFT", v.chat, "BOTTOMLEFT", 4, -3); sv.text:SetPoint("LEFT", sv.icon, "RIGHT", 6, 0)
            sv.skip:SetPoint("TOPRIGHT", v.chat, "BOTTOMRIGHT", 0, -2); sv.act:SetPoint("RIGHT", sv.skip, "LEFT", -4, 0)
            sv.text:SetPoint("RIGHT", sv.act, "LEFT", -4, 0); pcall(sv.text.SetWordWrap, sv.text, false); ns.Service.Refresh()
        end
    end
    if PM then
        v.hint = T.Text(v.body, "", T.C.muted); v.hint:SetPoint("BOTTOMLEFT", eb, "TOPLEFT", -4, 4); v.hint:SetPoint("RIGHT", v.chat, "RIGHT", 0, 0)
        v.hint:SetJustifyH("LEFT")
        v.plist = P.NewList(v.body, "TorporSimPlayerMarks", 10, ROWH, function(p)
            local r = T.Row(p, ROWH)
            r.name:SetWidth(120); r.val:SetWidth(50)
            r.strip = T.Fill(r, T.C.green, "ARTWORK"); r.strip:SetPoint("TOPLEFT", 0, 0); r.strip:SetPoint("BOTTOMLEFT", 0, 0); r.strip:SetWidth(2)
            r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            r:SetScript("OnClick", function(self, btn) -- left: like, right: avoid; the same again clears; selects the row for the note
                local x = self.p
                if not x then return end
                local kind = btn == "RightButton" and "avoid" or "like"
                local m = PM.Get(x.n)
                v.psel = x.n
                PM.Set(x.n, not (m and m.k == kind) and kind or nil, nil, x.c)
                local cur = PM.Get(x.n)
                v.input:SetText(cur and cur.note or "")
                GC.Refresh()
            end)
            return r
        end, function(r, i)
            local x = v.prows[i]
            r.p = x
            local m = x.m
            r.bg:SetShown(i % 2 == 0 or x.n == v.psel)
            classIcon(r.icon, x.c)
            r.name:SetText(x.n); T.SetColor(r.name, x.c and T.ClassColor(x.c) or T.C.text)
            local ago = x.t and math.max(0, now() - x.t)
            local when = ago and (ago < 3600 and "grouped today" or ago < 86400 and string.format("grouped %.0fh ago", ago / 3600)
                or string.format("grouped %.0fd ago", ago / 86400)) or ""
            r.sub:SetText((m and m.note and m.note ~= "") and m.note or when)
            r.val:SetText(m and (m.k == "like" and "|cff4cc26aLike|r" or "|cffd92b2bAvoid|r") or "")
            if m then local c = m.k == "like" and T.C.green or T.C.red; pcall(r.strip.SetColorTexture, r.strip, c[1], c[2], c[3], 1); r.strip:Show() else r.strip:Hide() end
            r.tip = { x.n, when ~= "" and when or false, (m and m.note and m.note ~= "") and ("Note: " .. m.note) or false,
                "Click: Like - right-click: Avoid - again: clear", "Then type a note below and press Enter" }
        end, X0, 0, 300).fill(ROSTERW + 32, 50)
        v.plist.show(false)
        PM.changed = function() if pane:IsShown() and v.players then GC.Refresh() end end
    end
    GC.BuildGroups(v)
    if ns.LFGCards and ns.LFGCards.Mount then pcall(ns.LFGCards.Mount, v); pcall(ns.LFGCards.Enable) end -- F197: Applicants toggle over the chat
    if GM and GM.Build then v.gpane = _G.CreateFrame("Frame", nil, v.body); v.gpane:SetPoint("TOPLEFT", X0, 0); v.gpane:SetPoint("BOTTOMRIGHT", v.rcol, "BOTTOMLEFT", -10, 0); GM.Build(v.gpane); v.gpane:Hide() end
    GC.changed = function() if pane:IsVisible() then GC.Refresh() end end -- visible, not just shown: unread counts only clear in view
    GC.rosterChanged = function() v.who = nil; GC.changed() end
    local G = _G.C_GuildInfo
    pc(G and G.GuildRoster or _G.GuildRoster) -- a fresh roster (the server answers at most every 10 s)
    local C, club, stream = _G.C_Club, guildStream()
    if club then pc(C.FocusStream, club, stream) end
    GC.Pull()
    GC.Refresh()
end

-- take the keyboard for "press Enter to chat" (out of combat only; else after the fight, PLAYER_REGEN_ENABLED)
function GC.Keys()
    local v = GC.view
    local f = v and v.keyFrame
    if not f then return end
    v.keysOff = true
    if pc(_G.InCombatLockdown) then return end
    if pcall(f.SetPropagateKeyboardInput, f, true) and pcall(f.EnableKeyboard, f, true) then v.keysOff = false end
end
-- where the input line sends: the selected rail entry (nil: nothing is sent)
local function target()
    local v = GC.view
    return GC.SendTarget(v and v.sel or "guild", GC.Ctx())
end
function GC.PadStatus(text)
    local v = GC.view
    if not (v and v.status) then return end
    local n = GC.PadLeft()
    if n > 0 then v.status:SetText(string.format("%.0f line(s) left: Enter sends the next, Esc drops them", n))
    elseif type(text) == "string" and #text > 0 then
        local c = #GC.PadSplit(text)
        v.status:SetText(c > 1 and string.format("%.0f lines pasted: Enter sends one line at a time", c) or "")
    else v.status:SetText("") end
end
-- the input's Enter: a single short line goes out as typed; pasted text / long text goes out one line per Enter. Nothing is sent
-- in combat or under chat lockdown (the text stays in the box).
function GC.Enter(eb)
    local v = GC.view
    local s = eb:GetText() or ""
    local ct, tgt = target()
    if not ct then
        GC.PadClear()
        if v and v.sel and v.sel:find("^w:") then -- private text must not sit in the box under another channel
            eb:SetText("")
            v.sel = "guild"; GC.Refresh(); GC.PadStatus(); v.status:SetText("That whisper conversation is gone: nothing was sent, your text was cleared")
        elseif v and v.status then v.status:SetText(L["You cannot talk in this channel right now: nothing was sent, your text is kept"]) end
        return
    end
    if GC.PadActive() then
        local pct, ptgt = GC.PadTarget()
        if pct ~= ct or ptgt ~= tgt then -- the paste belongs to another conversation: never send it from here
            GC.PadClear(); eb:SetText(""); GC.PadStatus()
            if v and v.status then v.status:SetText("That paste belonged to another conversation: dropped, nothing sent") end
            return
        end
    end
    local function failMsg() if v and v.status then v.status:SetText("Could not send: your text is kept") end end
    local function lockedMsg() if v and v.status then v.status:SetText("Chat is locked (combat): nothing was sent, your text is kept") end end
    if GC.PadActive() then
        if s:find("^%s*$") then GC.PadClear(); eb:SetText(""); GC.PadStatus(); return end
        GC.PadEdit(s)
        local nxt, why = GC.PadSend()
        if why == "locked" then lockedMsg(); return elseif why then failMsg(); return end
        eb:SetText(nxt or ""); GC.PadStatus(nxt)
        if not nxt then eb:ClearFocus() end
        return
    end
    if s:find("^%s*$") then eb:SetText(""); eb:ClearFocus(); return end
    local lines = GC.PadSplit(s)
    if #lines > 1 or (#lines == 1 and lines[1] ~= s) then
        local first = GC.PadLoad(s, ct, tgt)
        local nxt, why = GC.PadSend()
        if why then eb:SetText(first or ""); GC.PadStatus(first); if why == "locked" then lockedMsg() else failMsg() end return end
        eb:SetText(nxt or ""); GC.PadStatus(nxt)
        return
    end
    if GC.Locked() then lockedMsg(); return end
    if not sendChat(s, ct, tgt) then failMsg(); return end
    eb:SetText(""); eb:ClearFocus(); GC.PadStatus()
end
-- show a conversation (opening it when new); focus = put the cursor in the input
function GC.SelectWhisper(name, focus)
    local key = GC.OpenWhisper(name)
    if not key then return nil end
    GC.Select("w:" .. key)
    local v = GC.view
    if focus and v and v.input and v.input.SetFocus then pcall(v.input.SetFocus, v.input) end
    return key
end
function GC.Select(key)
    local v = GC.view
    if not v then return end
    if v.sel ~= key then GC.PadClear(); if v.input then v.input:SetText("") end end
    chatMode(v)
    v.sel = key
    GC.MarkRead(key)
    GC.PadStatus()
    GC.Refresh()
end

-- at most n bytes, never cutting a UTF-8 character in half
function GC.Cut8(str, n)
    if #str <= n then return str end
    while n > 0 do
        local b = str:byte(n + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        n = n - 1
    end
    return str:sub(1, n)
end
-- the rail: every entry, the selection kept on screen (a gone channel or conversation falls back to Guild, else Say)
local function rail(v)
    local list = GC.Rail(GC.Ctx())
    local has = false
    for _, e in ipairs(list) do if e.key == v.sel then has = true end end
    if not has then
        local first = list[1] and list[1].key or "say"
        if v.sel ~= first then GC.PadClear(); if v.input then v.input:SetText("") end end
        v.sel = first
    end
    v.railRows = list
    v.railList.update(#list)
    local cur
    for _, e in ipairs(list) do if e.key == v.sel then cur = e end end
    v.title:SetWidth(0)
    v.title:SetText(cur and ((cur.num and string.format("%.0f. ", cur.num) or (cur.whisper and (L["Whisper"] .. ": ") or "")) .. cur.label) or "")
    local room = (tonumber(v.chat:GetWidth()) or 400) - 190 -- clear of the Applicants button (it sits 102 px in from the right)
    v.title:SetWidth(math.max(60, math.min(room, (tonumber(v.title:GetStringWidth()) or 60) + 4)))
    local whispers = 0
    for _, e in ipairs(list) do if e.whisper then whispers = whispers + 1 end end
    v.clr:SetShown(whispers > 0)
    if not GC.armedShown then v.clr:SetText("Clear whispers") end
    return list
end
GC.armedShown = false

function GC.ShowGames(on)
    local v = GC.view
    if not (v and v.gpane) then return end
    v.games = on and true or false
    if v.games then
        v.players = false
        if v.gmode then GC.SetGroups(false) end
        local LC = ns.LFGCards; if LC and LC.shown then LC.shown = false; LC.Paint() end
    end
    GC.Refresh()
end

-- blank lines after the content so a short channel starts at the top of the pane (the message frame fills from the bottom). The lines
-- are measured with a hidden font string of the frame's font and width, newest first, stopping once the pane is full.
local function padLines(v, out)
    local c = v.chat
    local h, w = tonumber(c:GetHeight()) or 0, tonumber(c:GetWidth()) or 0
    if h <= 0 or w <= 0 then return 0 end
    local m = v.measure
    if not m then
        m = c:CreateFontString(nil, "BACKGROUND"); m:Hide()
        if not pcall(m.SetFontObject, m, _G.TorporBodyBig or "GameFontHighlight") then pcall(m.SetFontObject, m, "GameFontHighlight") end
        v.measure = m
    end
    m:SetWidth(w - 4)
    m:SetText("Xg")
    local lh = tonumber(m:GetStringHeight()) or 12
    if lh <= 0 then return 0 end
    local used = 0
    for i = #out, 1, -1 do
        m:SetText(out[i].text)
        used = used + math.max(lh, tonumber(m:GetStringHeight()) or lh)
        if used >= h then return 0 end
    end
    return math.floor((h - used) / lh) - 2 -- two lines spare: a short guess leaves a small gap, a long one would hide the first line
end
-- draw the selected channel: kept at the bottom (newest) unless the player scrolled up, then the same lines stay in view
local function paint(v)
    GC.MarkRead(v.sel) -- read: the lines are on screen
    for i, e in ipairs(v.railRows or {}) do if e.key == v.sel and e.unread > 0 then e.unread = 0; v.railList.update(#v.railRows) end end
    local recs = GC.Records(v.sel, v.who)
    local out = GC.RenderLines(recs)
    local c = v.chat
    local atBottom = not (c.AtBottom and v.lastSel == v.sel) or c:AtBottom()
    local off = (not atBottom and c.GetScrollOffset) and (pc(c.GetScrollOffset, c) or 0) or 0
    c:Clear()
    for _, l in ipairs(out) do c:AddMessage(l.text, l.r, l.g, l.b) end
    if #recs == 0 then
        local msg = v.sel == "guild" and L["No guild chat yet. Lines are kept from now on (14 days, this computer only)."]
            or v.sel:find("^w:") and L["No whispers yet. Lines are kept across /reload (30 days, this computer only)."]
            or L["Nothing here yet. New lines show as they arrive and are kept on this computer."]
        c:AddMessage("|cff808080" .. msg .. "|r"); out = { { text = msg } }
    end
    if atBottom then
        for _ = 1, math.min(80, padLines(v, out)) do c:AddMessage(" ") end
        pc(c.ScrollToBottom, c)
    elseif c.SetScrollOffset then -- the lines added since the last draw (found by the last line we drew, so it works at the cap too)
        local added = #out - (v.lastN or #out)
        if #recs >= SHOW then -- at the cap old lines drop off the top too: find the last line we drew
            added = 0
            for i = #out, 1, -1 do if out[i].text == v.lastText then added = #out - i; break end end
        end
        pc(c.SetScrollOffset, c, off + added)
    end
    v.lastSel, v.lastText, v.lastN = v.sel, out[#out] and out[#out].text, #out
end
-- a new line somewhere (GC.OnRecord): the rail's counts, and the lines when the selected channel changed; the chat view only
function GC.Light()
    local v = GC.view
    if not (v and v.railList) then return end
    if v.players or v.gmode or v.games or (ns.LFGCards and ns.LFGCards.shown) then rail(v); return end
    local sel = v.sel
    rail(v)
    if v.linesDirty or v.sel ~= sel then v.linesDirty = false; paint(v) end
end

function GC.Refresh()
    if ns.Service and ns.Service.Refresh then pcall(ns.Service.Refresh) end -- the strip's enabled state and expiry follow the page
    local v = GC.view
    if not v then return end
    local motd = GC.Clean(pc(_G.GetGuildRosterMOTD)) or ""
    local info = GC.Clean(pc(_G.GetGuildInfoText)) or ""
    if motd ~= "" then GC.NoteMotd(motd) end
    v.motd:SetText(motd ~= "" and ("Message of the day: " .. motd) or "No message of the day")
    v.motd:SetWordWrap(v.open); v.info:SetText(v.open and info or ""); v.info:SetShown(v.open and info ~= "")
    v.more:SetText(v.open and "Less" or "Info")
    local X = ns.ChatSocial
    v.openChat:SetShown(X and X.CanOpenGuild and X.CanOpenGuild() and true or false)
    local top = v.open and math.min(150, 26 + (tonumber(v.motd:GetStringHeight()) or 12) + (info ~= "" and (tonumber(v.info:GetStringHeight()) or 0) or 0)) or 22
    v.body:ClearAllPoints(); v.body:SetPoint("TOPLEFT", 0, -top); v.body:SetPoint("BOTTOMRIGHT", 0, 0)
    -- roster (narrower in a small window so the chat keeps its room)
    local pw = tonumber(v.pane and v.pane.GetWidth and v.pane:GetWidth()) or 0
    v.rcol:SetWidth(pw > 0 and pw < 900 and ROSTERW_S or ROSTERW)
    local list, on, total = GC.Roster(v.off)
    v.roster = list
    v.who = v.who or GC.Who()
    v.count:SetText(total > 0 and string.format("%d/%d online", on, total) or "Not in a guild")
    v.offB:SetText(v.off and "Hide offline" or "Show offline")
    v.list.update(#list)
    rail(v)
    if v.gpane then -- F338: Games view in the chat's place
        v.gamesB:SetText(v.games and "Chat" or "Games")
        v.gpane:SetShown(v.games and true or false)
        if v.games then
            v.chat:Hide(); v.input:SetShown(false); v.title:Hide()
            if v.plist then v.plist.show(false); v.hint:Hide() end
            ns.Games.Refresh()
            return
        end
        v.input:SetShown(not v.gmode); v.chat:SetShown(not v.players and not v.gmode and not (ns.LFGCards and ns.LFGCards.shown))
    end
    v.title:SetShown(not v.players and not v.gmode and not (ns.LFGCards and ns.LFGCards.shown))
    if v.plist then -- F266: Players view in the chat's place
        v.playersB:SetText(v.players and "Chat" or "Players")
        v.chat:SetShown(not v.players and not v.gmode and not (ns.LFGCards and ns.LFGCards.shown)); v.input:SetShown(not v.gmode); v.hint:SetShown(v.players and true or false)
        if v.players then
            v.prows = ns.PlayerMarks.Rows()
            v.plist.update(#v.prows)
            v.hint:SetText(#v.prows == 0 and "No players yet: the last 50 players you group with show here."
                or v.psel and ("Note for " .. v.psel .. (ns.PlayerMarks.Get(v.psel) and " (Enter saves)" or ": mark them Like or Avoid first"))
                or "Click: Like - right-click: Avoid - then type a note and press Enter. Kept on this computer only.")
            return
        end
        v.plist.show(false)
    end
    paint(v)
    local sv = ns.Service and ns.Service.view -- the service desk line: the whole row when it offers no action
    if sv and sv.text and sv.act and sv.text:GetParent() == v.body then
        sv.text:ClearAllPoints(); sv.text:SetPoint("LEFT", sv.icon, "RIGHT", 6, 0)
        if sv.act:IsShown() then sv.text:SetPoint("RIGHT", sv.act, "LEFT", -4, 0) else sv.text:SetPoint("RIGHT", v.chat, "RIGHT", 0, 0) end
    end
    if v.gmode then GC.RefreshGroups() end
end

---------------------------------------------------------------- Groups view (F052): "Looking now" + "Run again" in place of the history
-- One code path in the Guild > Chat page, no new window. The list is the LFG chat bulletin (LFGChat.lua, memory only); the saved groups
-- come from the run history. Left click on a post: whisper (opens the edit box, never sends); right click: invite. One invite per click.
local WHY = { wait = "Wait a moment: one invite per click", combat = "Not in combat", quiet = "Held during the fight", leader = "Only the party leader can invite",
    full = "The party is full", none = "Everyone from this group is invited or already in your party", failed = "The invite did not go out",
    gone = "That post has expired", ["no api"] = "Whisper is not available" }
-- F316: one code path, two hosts. v is the Guild > Chat page (leaves room for the roster) or the Group Finder window's Browse pane
-- (LFGWindow.lua: { body = frame, noRoster = true, active = function() -> shown }). Every host is redrawn by GC.RefreshGroups.
GC.hosts = GC.hosts or {}
local function hostActive(h)
    if type(h.active) == "function" then local ok, a = pcall(h.active); return ok and a and true or false end
    return h == GC.view and h.gmode and true or false
end
function GC.BuildGroups(v)
    local LF, T, P = ns.LFG, ns.Theme, ns.Panels
    if not (LF and T and P and P.NewList) then return end
    local g = _G.CreateFrame("Frame", nil, v.body)
    g:SetPoint("TOPLEFT", v.noRoster and 0 or (RAILW + 8), 0)
    if v.rcol then g:SetPoint("BOTTOMRIGHT", v.rcol, "BOTTOMLEFT", -10, 0) else g:SetPoint("BOTTOMRIGHT", v.body, "BOTTOMRIGHT", v.noRoster and 0 or -(ROSTERW + 10), 0) end
    if not v.noRoster then g:Hide() end
    v.gbox, v.band = g, true
    local known = false
    for _, h in ipairs(GC.hosts) do if h == v then known = true end end
    if not known then GC.hosts[#GC.hosts + 1] = v end
    v.gHead = T.Text(g, "", T.C.gold); v.gHead:SetPoint("TOPLEFT", 0, -3)
    v.gOn = T.Button(g, "", 96, function() LF.Set("on", not LF.On()); GC.RefreshGroups() end, false, 18); v.gOn:SetPoint("TOPRIGHT", 0, 0)
    v.gOn.tip = "Read the LFG and World channels and guild chat for people forming groups. Off until you switch it on. Nothing is saved or sent."
    v.gBand = T.Button(g, "For my level", 84, function() v.band = not v.band; v.gcat = nil; GC.RefreshGroups() end, false, 18); v.gBand:SetPoint("TOPLEFT", 0, -22)
    v.gBand.tip = "Only dungeons within 5 levels of you (click again for every dungeon)"
    v.gJoin = T.Button(g, "Join LFG channel", 104, function() if not LF.JoinChannel() then GC.GroupsStatus("Could not join the channel") end end, false, 18)
    v.gJoin:SetPoint("LEFT", v.gBand, "RIGHT", 6, 0)
    v.gJoin.tip = "Joins the LFG chat channel (only when you click). TorporSim never joins channels by itself."
    v.gStatus = T.Text(g, "", T.C.muted); v.gStatus:SetPoint("LEFT", v.gJoin, "RIGHT", 8, 0); v.gStatus:SetPoint("RIGHT", g, "RIGHT", 0, 0); v.gStatus:SetJustifyH("LEFT")
    v.gStatus:SetWordWrap(false)
    -- F345: the thin filter bar (roles, class, level, guild, marks); shared with the Applicants view
    local FL = ns.LFGFilter
    if FL and FL.Mount then
        v.gFilter = FL.Mount(g, function() GC.RefreshGroups() end)
        if v.gFilter then v.gFilter:SetPoint("TOPLEFT", 0, -44); v.gFilter:SetPoint("RIGHT", g, "RIGHT", 0, 0) end
    end
    -- Looking now (top)
    local top = _G.CreateFrame("Frame", nil, g)
    top:SetPoint("TOPLEFT", 0, -68); top:SetPoint("BOTTOMRIGHT", g, "BOTTOMRIGHT", 0, 150)
    v.gList = P.NewList(top, "TorporSimGuildChatLooking", 6, ROWH, function(p)
        local r = T.Row(p, ROWH)
        r.name:SetWidth(110); r.val:SetWidth(26)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn)
            local row = self.m
            if not row then return end
            local ok, why
            if btn == "RightButton" then ok, why = LF.Invite(row.who) else ok, why = LF.Whisper(row.who) end
            if not ok then GC.GroupsStatus(WHY[why] or tostring(why)) else GC.GroupsStatus(btn == "RightButton" and ("Invited " .. row.who) or ("Whisper to " .. row.who)) end
        end)
        return r
    end, function(r, i)
        local m = v.gRows[i]
        r.m = m
        r.bg:SetShown(i % 2 == 0)
        local tc = _G.CLASS_ICON_TCOORDS and m.class and _G.CLASS_ICON_TCOORDS[m.class]
        if tc then r.icon.tex:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"); r.icon.tex:SetTexCoord(tc[1], tc[2], tc[3], tc[4]); r.icon:Show()
        else r.icon:Hide() end
        r.name:SetText(m.name); T.SetColor(r.name, m.class and T.ClassColor(m.class) or T.C.text)
        r.sub:SetText(m.sub); r.val:SetText(m.age)
        local tip = {}
        for k, l in ipairs(m.tip) do tip[k] = l end
        tip[#tip + 1] = "Click: whisper - right-click: invite (one per click)"
        r.tip = tip
    end, 0, 0, 400).fill(22, 0)
    -- Run again (bottom)
    local bot = _G.CreateFrame("Frame", nil, g)
    bot:SetPoint("BOTTOMLEFT", 0, 0); bot:SetPoint("BOTTOMRIGHT", 0, 0); bot:SetHeight(146)
    v.gRunHead = T.Text(bot, "Run again - click a group: invites the next member (one per click, 1.5 s apart)", T.C.gold); v.gRunHead:SetPoint("TOPLEFT", 0, -3)
    local rb = _G.CreateFrame("Frame", nil, bot)
    rb:SetPoint("TOPLEFT", 0, -22); rb:SetPoint("BOTTOMRIGHT", 0, 0)
    v.gRun = P.NewList(rb, "TorporSimGuildChatRunAgain", 5, ROWH, function(p)
        local r = T.Row(p, ROWH)
        r.name:SetWidth(130); r.val:SetWidth(26)
        r:SetScript("OnClick", function(self)
            local grp = self.m
            if not grp then return end
            local who, why = LF.InviteNext(grp)
            GC.GroupsStatus(who and ("Invited " .. who .. ". Click again for the next member") or (WHY[why] or tostring(why)))
        end)
        return r
    end, function(r, i)
        local grp = v.gSaved[i]
        r.m = grp
        r.bg:SetShown(i % 2 == 0)
        r.icon.tex:SetTexture("Interface\\Icons\\INV_Misc_Map_02"); r.icon.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92); r.icon:Show()
        local names, noFull = {}, 0
        for _, m in ipairs(grp.members) do names[#names + 1] = m.label; if not m.full then noFull = noFull + 1 end end
        r.name:SetText(grp.inst); T.SetColor(r.name, T.C.text)
        r.sub:SetText(table.concat(names, ", ")); r.val:SetText(LF.AgeText(now() - grp.when))
        r.tip = { grp.inst, table.concat(names, ", "), noFull > 0 and string.format("%.0f without a saved full name (older run): they cannot be invited from here", noFull) or false,
            "Click: invite the next member (one per click)" }
    end, 0, 0, 400).fill(22, 0)
    v.gRows, v.gSaved = {}, {}
    LF.changed = function() GC.GroupsDirty() end
    LF.openView = function(dungeon) return GC.OpenGroups(dungeon) end
end
function GC.GroupsStatus(t) for _, v in ipairs(GC.hosts) do if v.gStatus then v.gStatus:SetText(t or "") end end end
-- redraw at most once per second while open (chat lines mark it dirty)
function GC.GroupsDirty()
    local any = false
    for _, h in ipairs(GC.hosts) do if hostActive(h) then any = true end end
    if not any then return end
    local v = GC.hosts[1]
    if v.gWait then v.gAgain = true; return end
    GC.RefreshGroups()
    local after = _G.C_Timer and _G.C_Timer.After
    if after then
        v.gWait = true
        pcall(after, 1, function() v.gWait = false; if v.gAgain then v.gAgain = false; GC.GroupsDirty() end end)
    end
end
function GC.SetGroups(on)
    local v = GC.view
    if not (v and v.gbox) then return end
    v.gmode = on and true or false
    if v.gmode and v.games then v.games = false; if v.gpane then v.gpane:Hide() end; if v.gamesB then v.gamesB:SetText("Games") end end
    if v.gmode and ns.LFGCards and ns.LFGCards.shown then ns.LFGCards.shown = false; ns.LFGCards.Paint() end
    if v.gmode and v.players then v.players = false; v.psel = nil; if v.plist then v.plist.show(false) end; if v.hint then v.hint:Hide() end; if v.playersB then v.playersB:SetText("Players") end end
    v.gbox:SetShown(v.gmode); v.chat:SetShown(not v.gmode); v.chatBg:SetShown(not v.gmode); v.input:SetShown(not v.gmode)
    v.groupsB:SetText(v.gmode and "History" or "Groups")
    if v.gmode then GC.RefreshGroups(); GC.GroupsTick() end
end
-- the lazy 30 s clean-up while the view is open (no OnUpdate)
function GC.GroupsTick()
    local v, after = GC.hosts[1] or GC.view, _G.C_Timer and _G.C_Timer.After
    if not (v and after) or v.gTicking then return end
    local function any() for _, h in ipairs(GC.hosts) do if hostActive(h) then return true end end return false end
    if not any() then return end
    v.gTicking = true
    pcall(after, 30, function() v.gTicking = false; if any() then GC.RefreshGroups(); GC.GroupsTick() end end)
end
-- Guild > Chat > Groups, filtered to a dungeon (John's lfg.open, a dungeon card's Shift-click)
function GC.OpenGroups(dungeon)
    local U = ns.UI
    if not (U and U.Open) then return false end
    pcall(U.Open, "gchat")
    local v = GC.view
    if not (v and v.gbox) then return false end
    v.gcat = (type(dungeon) == "string" and dungeon ~= "") and dungeon or nil
    GC.SetGroups(true)
    return true
end
local function guildFullOf()
    local map = {}
    for _, m in ipairs((GC.Roster(true))) do if m.full and m.name then map[m.name:lower()] = map[m.name:lower()] and false or m.full end end
    return function(name) return map[tostring(name):lower()] or nil end
end
function GC.RefreshGroups()
    for _, h in ipairs(GC.hosts) do if h.gbox and hostActive(h) then GC.RefreshGroupsOf(h) end end
end
function GC.RefreshGroupsOf(v)
    local LF = ns.LFG
    if not (v and v.gbox and LF) then return end
    LF.Sweep()
    local on = LF.On()
    v.gOn:SetText(on and "Watching: on" or "Watching: off")
    local rows = on and LF.Rows({ cat = v.gcat, band = (v.band and not v.gcat) or nil }) or {}
    local FL, hidden = ns.LFGFilter, 0
    if FL and #rows > 0 then -- F345: filter and order (guild, liked, the rest, avoided last); marks never leave this computer
        local items = {}
        for i, r in ipairs(rows) do local it = FL.FromChat(LF.Get(r.who) or { who = r.who, class = r.class }); it.row = r; items[i] = it end
        local kept = {}
        for i, it in ipairs(FL.Apply(items, FL.Get())) do kept[i] = it.row end
        hidden, rows = #rows - #kept, kept
    end
    if v.gFilter then v.gFilter.Refresh() end
    v.gRows = rows
    local head = on and string.format("Looking now: %.0f%s%s", #rows, v.gcat and (" - " .. v.gcat) or "", hidden > 0 and string.format(" (%.0f hidden by filters)", hidden) or "") or "Looking now: switch Watching on to read the LFG chat"
    local mine = on and LF.MyPost()
    if mine then head = head .. " - your post is live" end
    v.gHead:SetText(head)
    v.gBand:SetText(v.gcat and "All dungeons" or (v.band and "For my level" or "All levels"))
    v.gBand:SetScript("OnClick", function() if v.gcat then v.gcat = nil else v.band = not v.band end; GC.RefreshGroups() end)
    v.gList.update(#rows)
    v.gSaved = LF.SavedGroups(guildFullOf())
    v.gRunHead:SetText(#v.gSaved > 0 and "Run again - click a group: invites the next member (one per click, 1.5 s apart)" or "Run again: no five-man groups in your run history yet")
    v.gRun.update(#v.gSaved)
end

local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then
    U.AddTab("gchat", L["Chat"], build, function() GC.Refresh() end)
end
return GC
