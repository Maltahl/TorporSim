-- TorporSim Chat history (F418): the per-character archive, Up/Down input recall, scroll-back, search, the copy box and John's chat.search.
-- PRIVACY: everything here stays in TorporSimCharDB.chatHistory on this computer. It is never put in an export string, never sent over
-- addon comms, never uploaded, never shown on the site and never used to train John. John's search tool returns counts and conversation
-- names, never message text. Secret lines and test lines are never saved. Nothing in this file calls a send function.
-- Format: one text line per record (tab-separated: time, kind, flags, class, author, link target, colour, event, level, text). During
-- a session lines append to a loose list per conversation; at PLAYER_LOGOUT they are joined, 200 to a string (one string per line would
-- hit the client's limit of distinct constants in a saved file), the last part-filled block is topped up, and the loose list is only
-- cleared when the line count of the new blocks matches exactly. Guild and Officer are read from GuildChat.lua's store, never stored twice.
-- Clean-room from torpor-specs chat-history-alerts.md and chat-torporsim.md; no outside code. Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local H = {}
ns.ChatHistory = H

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function sec(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function str(v) return not sec(v) and type(v) == "string" and v ~= "" and v or nil end
local function num(v) return not sec(v) and type(v) == "number" and v or nil end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function lower(s) return (tostring(s):lower()) end
local function trim(s) return (tostring(s):gsub("^%s+", ""):gsub("%s+$", "")) end
local function Cc() return ns.Chat end
local function Vv() return ns.ChatView end

local DAY = 86400
H.PER_CONV = 5000 -- 4.20.1: one busy channel (Trade, world) never pushes the quiet ones out
H.DAYS, H.MAX_LINES, H.BLOCK, H.LOAD, H.RECALL_MAX, H.HITS, H.FRAME, H.COPY_MAX = 30, 20000, 200, 300, 50, 200, 500, 1000

---------------------------------------------------------------- the per-character store
function H.Store()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.chatHistory) ~= "table" then d.chatHistory = {} end
    local s = d.chatHistory
    for _, k in ipairs({ "convs", "recall", "state" }) do if type(s[k]) ~= "table" then s[k] = {} end end
    return s
end
local function convStore(key)
    local s = H.Store()
    local cs = s.convs[key]
    if type(cs) ~= "table" then cs = {}; s.convs[key] = cs end
    if type(cs.blocks) ~= "table" then cs.blocks = {} end
    if type(cs.loose) ~= "table" then cs.loose = {} end
    return cs
end
local function opt(k, default, lo, hi)
    local v = H.Store()[k]
    if type(v) ~= "number" or v ~= v then return default end
    return math.max(lo, math.min(hi, v))
end
function H.Days() return opt("days", H.DAYS, 1, 365) end
function H.MaxLines() return opt("maxLines", H.MAX_LINES, 500, 50000) end

local function nlines(s)
    if s == "" then return 0 end
    local _, n = s:gsub("\n", "")
    return n + 1
end
local function splitLines(s)
    local t = {}
    if type(s) ~= "string" or s == "" then return t end
    for l in (s .. "\n"):gmatch("(.-)\n") do t[#t + 1] = l end
    return t
end
local function lineTime(l) return tonumber(type(l) == "string" and l:match("^(%-?%d+)\t") or nil) end

---------------------------------------------------------------- one record <-> one line
local function clean(s) return (tostring(s):gsub("[\t\r\n]", " ")) end
local function hexOf(c)
    if type(c) ~= "table" or sec(c[1]) or type(c[1]) ~= "number" or type(c[2]) ~= "number" or type(c[3]) ~= "number" then return "" end
    local function b(x) return math.max(0, math.min(255, math.floor(x * 255 + 0.5))) end
    return string.format("%02X%02X%02X", b(c[1]), b(c[2]), b(c[3]))
end
-- -> the saved line, or nil when the record is not saveable (secret, test, no time, no text)
function H.Line(rec)
    if type(rec) ~= "table" or rec.secret or rec.test then return nil end
    local t = num(rec.time)
    if not t then return nil end
    local body = rec.kind == "speech" and rec.body or (rec.body ~= "" and rec.body or rec.text)
    if not str(body) then body = rec.text end
    if not str(body) then return nil end
    for _, f in ipairs({ rec.author, rec.class, rec.target, rec.ltype, rec.event }) do if f ~= nil and (sec(f) or type(f) ~= "string") then return nil end end
    local target = str(rec.target) and ((str(rec.ltype) or "player") .. ":" .. rec.target) or ""
    local flags = (rec.mine and "m" or "") .. (rec.mention and "n" or "")
    local lvl = num(rec.level)
    return table.concat({ string.format("%.0f", t), rec.kind == "speech" and "speech" or "line", flags, clean(rec.class or ""), clean(rec.author or ""),
        clean(target), hexOf(rec.colour), clean(rec.event or ""), lvl and string.format("%.0f", lvl) or "", clean(body) }, "\t")
end

function H.Decode(line, key)
    if type(line) ~= "string" then return nil end
    local f, pos = {}, 1
    for i = 1, 9 do
        local s = line:find("\t", pos, true)
        if not s then return nil end
        f[i] = line:sub(pos, s - 1); pos = s + 1
    end
    f[10] = line:sub(pos)
    local t = tonumber(f[1])
    if not t then return nil end
    local r = { time = t, kind = f[2] == "speech" and "speech" or "line", mine = f[3]:find("m", 1, true) and true or false,
        mention = f[3]:find("n", 1, true) and true or false, class = f[4] ~= "" and f[4] or nil, author = f[5], body = f[10], text = f[10],
        event = f[8] ~= "" and f[8] or nil, level = tonumber(f[9]), conv = key, old = true, saved = true }
    r.category = r.event
    if f[6] ~= "" then r.ltype, r.target = f[6]:match("^(%a+):(.*)$") end
    if #f[7] == 6 then
        local rr, gg, bb = tonumber(f[7]:sub(1, 2), 16), tonumber(f[7]:sub(3, 4), 16), tonumber(f[7]:sub(5, 6), 16)
        if rr and gg and bb then r.colour = { rr / 255, gg / 255, bb / 255 } end
    end
    return r
end

---------------------------------------------------------------- recording (Chat.lua's add() calls this for every new record)
local NOT_STORED = { guild = true, officer = true, hidden = true } -- Guild/Officer: GuildChat.lua's store is the one copy
function H.Record(c, rec)
    if type(c) ~= "table" or type(rec) ~= "table" or rec.secret or rec.test or rec.old then return false end
    if NOT_STORED[c.key] then return false end
    local l = H.Line(rec)
    if not l then return false end
    local cs = convStore(c.key)
    cs.loose[#cs.loose + 1] = l
    return true
end

---------------------------------------------------------------- packing and trimming (PLAYER_LOGOUT)
local function packConv(cs)
    if #cs.loose == 0 then return true end
    local pending, blocks, before = cs.loose, {}, 0
    for i, b in ipairs(cs.blocks) do blocks[i] = b; before = before + nlines(b) end
    local expect, i = before + #pending, 1
    local last = blocks[#blocks]
    if last and nlines(last) < H.BLOCK then
        local take = math.min(H.BLOCK - nlines(last), #pending)
        local part = { last }
        for j = 1, take do part[#part + 1] = pending[j] end
        blocks[#blocks] = table.concat(part, "\n") -- raises on a non-string entry: the caller's pcall keeps the loose list
        i = take + 1
    end
    while i <= #pending do
        local j = math.min(#pending, i + H.BLOCK - 1)
        blocks[#blocks + 1] = table.concat(pending, "\n", i, j)
        i = j + 1
    end
    local after = 0
    for _, b in ipairs(blocks) do after = after + nlines(b) end
    if after ~= expect then return false, "line count " .. after .. " ~= " .. expect end
    cs.blocks, cs.loose = blocks, {}
    return true
end

local function sortedKeys(t) local k = {}; for key in pairs(t) do k[#k + 1] = key end; table.sort(k); return k end

-- 30 days, 5,000 lines per conversation and 20,000 lines per character, whichever comes first (the oldest go)
function H.Trim(t)
    t = t or now()
    local s = H.Store()
    local cutoff, keys, lists, total = t - H.Days() * DAY, sortedKeys(s.convs), {}, 0
    local changed = {}
    for ci, key in ipairs(keys) do
        local cs = s.convs[key]
        if type(cs) == "table" and type(cs.blocks) == "table" then
            local kept, dropped = {}, false
            for _, b in ipairs(cs.blocks) do
                for _, l in ipairs(splitLines(b)) do
                    local lt = lineTime(l)
                    if lt and lt >= cutoff then kept[#kept + 1] = l else dropped = true end
                end
            end
            local room = H.PER_CONV - #(cs.loose or {})
            if #kept > room then -- the newest PER_CONV per conversation (the loose lines are this session's and the newest)
                local from = #kept - math.max(0, room) + 1
                local t2 = {}
                for i = from, #kept do t2[#t2 + 1] = kept[i] end
                kept, dropped = t2, true
            end
            lists[ci] = kept; changed[ci] = dropped
            total = total + #kept + #(cs.loose or {})
        else lists[ci] = {} end
    end
    local over = total - H.MaxLines()
    if over > 0 then
        local all = {}
        for ci, kept in ipairs(lists) do for pos, l in ipairs(kept) do all[#all + 1] = { lineTime(l) or 0, ci, pos } end end
        table.sort(all, function(a, b) if a[1] ~= b[1] then return a[1] < b[1] end; if a[2] ~= b[2] then return a[2] < b[2] end; return a[3] < b[3] end)
        local gone = {}
        for i = 1, math.min(over, #all) do
            local e = all[i]
            gone[e[2]] = gone[e[2]] or {}; gone[e[2]][e[3]] = true; changed[e[2]] = true
        end
        for ci, set in pairs(gone) do
            local out = {}
            for pos, l in ipairs(lists[ci]) do if not set[pos] then out[#out + 1] = l end end
            lists[ci] = out
        end
    end
    for ci, key in ipairs(keys) do
        local cs = s.convs[key]
        if changed[ci] and type(cs) == "table" then
            local blocks, kept = {}, lists[ci]
            for i = 1, #kept, H.BLOCK do blocks[#blocks + 1] = table.concat(kept, "\n", i, math.min(#kept, i + H.BLOCK - 1)) end
            cs.blocks = blocks
            if #blocks == 0 and #(cs.loose or {}) == 0 then s.convs[key] = nil end
        end
    end
end

-- everything the logout needs: pack each conversation on its own (one bad one never stops the others), then trim, then the state
function H.Pack(t)
    local res = { packed = 0, failed = 0 }
    local s = H.Store()
    for _, key in ipairs(sortedKeys(s.convs)) do
        local ok, a, why = pcall(packConv, convStore(key))
        if ok and a then res.packed = res.packed + 1
        else res.failed = res.failed + 1; res.why = tostring(ok and why or a) end
    end
    pcall(H.Trim, t)
    return res
end

---------------------------------------------------------------- counting, newest lines, info, clear
local function strCursor(cs, upto)
    local li, bi, cur, ci = upto or #cs.loose, #cs.blocks, nil, 0
    return function()
        while li > 0 do
            local l = cs.loose[li]; li = li - 1
            if type(l) == "string" then return l end
        end
        while true do
            if cur and ci > 0 then local l = cur[ci]; ci = ci - 1; return l end
            if bi < 1 then return nil end
            cur = splitLines(cs.blocks[bi]); ci = #cur; bi = bi - 1
        end
    end
end

function H.Count(key)
    local cs = H.Store().convs[key]
    if type(cs) ~= "table" then return 0 end
    local n = 0
    for _, b in ipairs(cs.blocks or {}) do n = n + nlines(b) end
    for _, l in ipairs(cs.loose or {}) do if type(l) == "string" then n = n + 1 end end
    return n
end
-- the newest n saved line strings of a conversation, oldest first
function H.Newest(key, n)
    local cs = H.Store().convs[key]
    local out = {}
    if type(cs) ~= "table" then return out end
    local it = strCursor(cs)
    for _ = 1, n or 1 do local l = it(); if not l then break end; table.insert(out, 1, l) end
    return out
end
function H.Info()
    local s, lines, convs, oldest = H.Store(), 0, 0, nil
    for key, cs in pairs(s.convs) do
        local n = H.Count(key)
        if n > 0 then
            convs = convs + 1; lines = lines + n
            local it = strCursor(cs)
            local last
            for l in it do last = l end -- the last one read is the oldest
            local lt = last and lineTime(last)
            if lt and (not oldest or lt < oldest) then oldest = lt end
        end
    end
    return { lines = lines, convs = convs, oldest = oldest }
end
function H.Clear()
    local s = H.Store()
    s.convs, s.recall = {}, {}
    H.loaders = {}
    H.armed = nil
    local C = Cc()
    if C then for _, c in ipairs(C.Convs and C.Convs() or {}) do c.extra = nil end end
end
-- the two-click confirm: the first call arms (10 s), the second one inside that time clears
function H.ClearConfirm()
    local t = now()
    if H.armed and t - H.armed <= 10 then H.Clear(); return true end
    H.armed = t
    return false
end

---------------------------------------------------------------- readers: stored lines and the guild store as record cursors
local function canonKey(k)
    if k:find("^ch:") then
        local C = Cc()
        local ck = C and C.ChannelKey(k:sub(4))
        if ck then return ck end
    end
    return k
end
local function guildKind(key) return key == "guild" and "g" or key == "officer" and "o" or nil end

local function cursorOf(iter)
    local head = iter()
    return { Peek = function() return head end, Next = function() local r = head; head = iter(); return r end }
end
local function mergeCursors(list)
    local function best()
        local b, bh
        for _, c in ipairs(list) do
            local h = c.Peek()
            if h and (not bh or (h.time or 0) > (bh.time or 0)) then b, bh = c, h end
        end
        return b, bh
    end
    return { Peek = function() local _, h = best(); return h end, Next = function() local b = best(); return b and b.Next() end }
end

local function storedCursor(key, cs, upto, as)
    local it = strCursor(cs, upto)
    return cursorOf(function()
        while true do
            local l = it()
            if not l then return nil end
            local r = H.Decode(l, as or key)
            if r then return r end
        end
    end)
end
local function guildCursor(key)
    local GC = ns.GuildChat
    if not (GC and GC.Lines) then return nil end
    local want, list = guildKind(key), {}
    local ok, all = pcall(GC.Lines)
    if not ok or type(all) ~= "table" then return nil end
    for _, l in ipairs(all) do if (l.c or "g") == want and type(l.m) == "string" and type(l.t) == "number" then list[#list + 1] = l end end
    local i, C = #list, Cc()
    local me, meFull = C and C.MyFirst(), C and C.MyFull and C.MyFull()
    return cursorOf(function()
        if i < 1 then return nil end
        local l = list[i]; i = i - 1
        local n = tostring(l.n or "")
        return { time = l.t, kind = "speech", author = n, body = l.m, text = l.m, conv = key, old = true, saved = true, mine = (me and lower(n) == lower(me)) or (meFull and lower(n) == lower(meFull)) or false,
            mention = false, event = want == "g" and "GUILD" or "OFFICER" }
    end)
end

-- all the cursors that feed one conversation (older long channel names merge in by time)
local function sourcesFor(key, upto)
    if guildKind(key) then local g = guildCursor(key); return g and { g } or {} end
    local out = {}
    for _, k in ipairs(sortedKeys(H.Store().convs)) do
        local cs = H.Store().convs[k]
        if type(cs) == "table" and canonKey(k) == key then
            cs.blocks, cs.loose = type(cs.blocks) == "table" and cs.blocks or {}, type(cs.loose) == "table" and cs.loose or {}
            out[#out + 1] = storedCursor(k, cs, k == key and upto or nil, key)
        end
    end
    return out
end

---------------------------------------------------------------- loading back into a conversation (creation + "Load older")
H.loaders = {}
local seqLow = -1
-- put records (oldest first) in front of a conversation's history; they carry negative arrival numbers so session lines sort after them
local function prepend(c, recs)
    for i = #recs, 1, -1 do recs[i].seq = seqLow; recs[i].conv = c.key; seqLow = seqLow - 1 end
    local h = c.history
    local n = #recs
    for i = #h, 1, -1 do h[i + n] = h[i] end
    for i = 1, n do h[i] = recs[i] end
    if c.newFrom then c.newFrom = c.newFrom + n end
    local C = Cc()
    if C then C.dirtyView = true end
end
local function take(c, n)
    local ld = H.loaders[c.key]
    if not ld then return 0 end
    local recs = {}
    for _ = 1, n do local r = ld.Next(); if not r then break end; table.insert(recs, 1, r) end
    if #recs > 0 then prepend(c, recs); c.extra = (c.extra or 0) + #recs end -- the view keeps what it loaded back; live lines trim only live ones
    return #recs
end
-- a conversation was just created: bring its newest 300 saved lines back (old: no counts, no alerts, never saved again)
function H.OnConv(c)
    if type(c) ~= "table" or c.key == "hidden" or H.loaders[c.key] then return 0 end
    H.loaders[c.key] = mergeCursors(sourcesFor(c.key))
    return take(c, H.LOAD)
end
function H.Load(c, n) return take(c, n or H.LOAD) end
function H.HasOlder(c)
    local ld = type(c) == "table" and H.loaders[c.key]
    return ld and ld.Peek() ~= nil or false
end
function H.LoadOlder(c)
    return take(c, H.LOAD)
end

---------------------------------------------------------------- per-character state: open DMs, selection, send targets
local function copyTable(t)
    if type(t) ~= "table" then return t end
    local o = {}
    for k, v in pairs(t) do o[k] = copyTable(v) end
    return o
end
function H.SaveState()
    local C = Cc()
    if not C then return end
    local st = H.Store().state
    local sel = C.Selection()
    st.sel = copyTable(#sel > 0 and sel or C.Db().sel)
    st.targets = copyTable(C.Db().targets)
    local dms = {}
    for _, c in ipairs(C.Convs and C.Convs() or {}) do
        if c.group == "whispers" and str(c.key) then
            dms[c.key] = { label = c.label, partner = c.partner, tell = c.tell, tag = c.tag, bn = c.bn, closed = c.closed and true or false }
        end
    end
    st.dms = dms
end
-- at login, before Chat restores its selection: our per-character copy wins over the account one
function H.Restore()
    local C = Cc()
    pcall(H.InstallEdit)
    if not C then return end
    local st = H.Store().state
    if type(st.targets) == "table" then C.Db().targets = copyTable(st.targets) end
    if type(st.dms) == "table" then
        for _, key in ipairs(sortedKeys(st.dms)) do
            local d = st.dms[key]
            if type(d) == "table" and not d.closed and type(key) == "string" and key:find("^w:") then
                C.Ensure(key, { label = str(d.label) or key:sub(3), partner = d.partner, tell = d.tell, tag = d.tag, bn = d.bn })
            end
        end
    end
    if type(st.sel) == "table" and #st.sel > 0 then
        local sel = {}
        for _, k in ipairs(st.sel) do if type(k) == "string" then sel[#sel + 1] = k end end
        if #sel > 0 then C.Db().sel = sel end
    end
end

function H.Logout()
    pcall(H.SaveState)
    return H.Pack(now())
end

---------------------------------------------------------------- recall (Up / Down in the edit box)
-- written by us from the macro command docs: commands an addon must never put into the edit box (the game refuses them)
local PROTECTED = {}
for w in ([[cast castrandom castsequence spell use useitem userandom equip equipslot equipset unequip target targetexact targetenemy
    targetfriend targetparty targetraid targetlasttarget targetlastenemy targetlastfriend cleartarget focus clearfocus assist maintank
    mainassist startattack stopattack stopcasting stopspellcast click petattack petfollow petstay petpassive petdefensive petassist
    petaggressive petautocaston petautocastoff petautocasttoggle petdismiss cancelaura cancelform dismount leavevehicle exitvehicle
    changeactionbar swapactionbar wm worldmarker clearworldmarker tm targetmarker raidtarget tmarker stopmacro castglobal castsequence
    follow assist startattack equipset focus]]):gmatch("%S+") do PROTECTED[w] = true end

function H.IsProtected(text)
    if not str(text) then return false end
    local cmd = text:match("^%s*(/%S+)")
    if not cmd then return false end
    cmd = lower(cmd)
    local f = _G.IsSecureCmd
    if type(f) == "function" then
        local ok, v = pcall(f, cmd)
        if ok and not sec(v) and v then return true end
    end
    return PROTECTED[cmd:sub(2)] and true or false
end

local function recallOn()
    local V = Vv()
    if V and V.Opt then return V.Opt("recall") end
    return true
end
local states, hookedEdit, saidLock = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" }), false
function H.ResetRecall(e) states[e] = nil end

local function channelNameOf(num_)
    local C = Cc()
    num_ = tonumber(num_)
    if not (C and num_) then return nil end
    for _, j in pairs(C.ReadChannels()) do if j.num == num_ then return j.name end end
end
function H.Remember(e)
    if not recallOn() then return false end
    local text = pc(e.GetText, e)
    if sec(text) or type(text) ~= "string" or trim(text) == "" then return false end
    if H.IsProtected(text) then return false end
    local entry = { text = text }
    if not text:match("^%s*/") then
        local ct = e:GetAttribute("chatType")
        if sec(ct) or type(ct) ~= "string" then return false end
        entry.ct = ct
        if ct == "WHISPER" or ct == "BN_WHISPER" then
            local tt = e:GetAttribute("tellTarget")
            if not str(tt) then return false end
            entry.tt = tt
        elseif ct == "CHANNEL" then
            local name = channelNameOf(e:GetAttribute("channelTarget"))
            if not name then return false end
            entry.ch = name -- the name, never the number: numbers change between sessions
        end
    end
    local list = H.Store().recall
    for i = #list, 1, -1 do
        local x = list[i]
        if x.text == entry.text and x.ct == entry.ct and x.tt == entry.tt and x.ch == entry.ch then table.remove(list, i) end
    end
    list[#list + 1] = entry
    while #list > H.RECALL_MAX do table.remove(list, 1) end
    return true
end

-- why recall does nothing right now (nil = go ahead)
function H.RecallBlocked(e)
    if not recallOn() then return "off" end
    if pc(_G.IsAltKeyDown) then return "alt" end -- Blizzard's own recall
    local ac = _G.AutoCompleteBox
    if type(ac) == "table" and pc(ac.IsShown, ac) then return "autocomplete" end
    local C = Cc()
    if C and C.Lockdown() then return "lockdown" end
    local text = pc(e.GetText, e)
    if sec(text) then return "secret" end
    return nil
end

-- dir -1 = Up (older), +1 = Down (newer). -> true when the box changed
function H.Step(e, dir)
    local why = H.RecallBlocked(e)
    if why then
        if why == "lockdown" and not saidLock then
            saidLock = true
            say(L["Chat is locked right now, so the Up and Down keys do nothing here. Alt+Up still works."])
        end
        return false, why
    end
    local C = Cc()
    local list = H.Store().recall
    local ctx = C.Context()
    local st = states[e]
    if st and st.idx and e:GetText() ~= st.shown then st = nil; states[e] = nil end -- the player typed over it: start again
    local function usable(i)
        local x = list[i]
        if type(x) ~= "table" or not str(x.text) or H.IsProtected(x.text) then return false end
        if x.ch and not ctx.channels[C.ChannelKey(x.ch)] then return false end -- a channel is shown only while it is joined
        return true
    end
    local function show(i)
        local x = list[i]
        if x.ch then C.WriteTarget(e, { chatType = "CHANNEL", channelTarget = ctx.channels[C.ChannelKey(x.ch)] })
        elseif x.ct then C.WriteTarget(e, { chatType = x.ct, tellTarget = x.tt }) end
        e:SetText(x.text); e:SetCursorPosition(#x.text)
        st.idx, st.shown = i, x.text
    end
    if dir < 0 then
        local i = (st and st.idx or (#list + 1)) - 1
        while i >= 1 and not usable(i) do i = i - 1 end
        if i < 1 then return false end
        if not st then
            st = { draft = e:GetText(), attrs = { chatType = e:GetAttribute("chatType"), tellTarget = e:GetAttribute("tellTarget"), channelTarget = e:GetAttribute("channelTarget") } }
            states[e] = st
        end
        show(i)
        return true
    end
    if not st or not st.idx then return false end
    local i = st.idx + 1
    while i <= #list and not usable(i) do i = i + 1 end
    if i > #list then
        C.WriteTarget(e, st.attrs)
        e:SetText(st.draft or ""); e:SetCursorPosition(#(st.draft or ""))
        states[e] = nil
        return true
    end
    show(i)
    return true
end

local function onKey(e, key)
    pcall(function()
        if key == "ENTER" or key == "NUMPADENTER" then H.Remember(e); states[e] = nil
        elseif key == "UP" then H.Step(e, -1)
        elseif key == "DOWN" then H.Step(e, 1) end
    end)
end
function H.InstallEdit()
    local n = 0
    for i = 1, tonumber(_G.NUM_CHAT_WINDOWS) or 10 do
        local e = _G["ChatFrame" .. i .. "EditBox"]
        if type(e) == "table" and not hookedEdit[e] and type(e.HookScript) == "function" then
            -- post-hooks only: Blizzard's own scripts keep running. (SetAltArrowKeyMode is left alone: see the evidence notes.)
            if pcall(e.HookScript, e, "OnKeyDown", onKey) then
                hookedEdit[e] = true; n = n + 1
                pcall(e.HookScript, e, "OnEditFocusLost", function(self) states[self] = nil end)
            end
        end
    end
    return n
end

---------------------------------------------------------------- search
local function norm(s) return (lower(s):gsub("[^%w]", "")) end
local function dayStart(y, m, d) return (_G.time or os.time)({ year = tonumber(y), month = tonumber(m), day = tonumber(d), hour = 0 }) end
local function parseDate(s)
    local y, m, d = tostring(s):match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)$")
    if not y then y, m, d = tostring(s):match("^(%d%d%d%d)(%d%d)(%d%d)$") end
    if not y then return nil end
    local ok, t = pcall(dayStart, y, m, d)
    return ok and t or nil
end
-- "thunderfury from:bo in:trade has:link before:2026-12-01 after:2026-11-01 mention" -> a query table
function H.ParseQuery(q)
    local out = { words = {}, raw = tostring(q or "") }
    for tok in tostring(q or ""):gmatch("%S+") do
        local k, v = tok:match("^(%a+):(.+)$")
        k = k and lower(k)
        if k == "from" then out.from = norm(v)
        elseif k == "in" then out.inc = norm(v)
        elseif k == "has" and lower(v) == "link" then out.link = true
        elseif k == "before" and parseDate(v) then out.before = parseDate(v)
        elseif k == "after" and parseDate(v) then out.after = parseDate(v) + DAY
        elseif lower(tok) == "mention" then out.mention = true
        else out.words[#out.words + 1] = lower(tok) end
    end
    return out
end

local function convLabel(key)
    local C = Cc()
    local c = C and C.Conv(key)
    if c and c.label then return c.label end
    return (key:gsub("^ch:", ""):gsub("^w:", ""))
end
H.ConvLabel = convLabel

local function matches(q, rec)
    if rec.secret then return false end
    if q.before and rec.time >= q.before then return false end
    if q.after and rec.time < q.after then return false end
    if q.mention and not rec.mention then return false end
    if q.from and not norm(rec.author or ""):find(q.from, 1, true) then return false end
    if q.inc and not (norm(convLabel(rec.conv)):find(q.inc, 1, true) or norm(rec.conv):find(q.inc, 1, true)) then return false end
    if q.link and not tostring(rec.body):find("|H", 1, true) then return false end
    if #q.words > 0 then
        local C = Cc()
        local text = lower(C.Readable(rec.body))
        for _, w in ipairs(q.words) do if not text:find(w, 1, true) then return false end end
    end
    return true
end
H.Matches = matches

-- scope "all": every saved conversation of this character plus Guild/Officer from GuildChat's store; "selected": what the view shows
function H.SearchStart(qs, o)
    o = o or {}
    local C = Cc()
    local keys, seen = {}, {}
    local function addKey(k) k = canonKey(k); if not seen[k] then seen[k] = true; keys[#keys + 1] = k end end
    if o.scope == "selected" then
        for _, k in ipairs(C.Selection()) do addKey(k) end
    else
        for _, k in ipairs(sortedKeys(H.Store().convs)) do addKey(k) end
        if ns.GuildChat then addKey("guild"); addKey("officer") end
    end
    local curs = {}
    for _, k in ipairs(keys) do for _, c in ipairs(sourcesFor(k)) do curs[#curs + 1] = c end end
    local job = { q = H.ParseQuery(qs), text = tostring(qs or ""), cur = mergeCursors(curs), hits = {}, scanned = 0, done = false, capped = false }
    H.job = job
    return job
end
function H.SearchStep(job, n)
    if job.done then return job end
    for _ = 1, n or H.FRAME do
        local rec = job.cur.Next()
        if not rec then job.done = true; break end
        job.scanned = job.scanned + 1
        if matches(job.q, rec) then
            job.hits[#job.hits + 1] = rec
            if #job.hits >= H.HITS then job.done, job.capped = true, true; break end
        end
    end
    return job
end
-- the whole search in one go (John's tool, tests); the player's own search is lazy (Tick)
function H.Search(qs, o)
    local saved = H.job
    local job = H.SearchStart(qs, o)
    while not job.done do H.SearchStep(job, H.FRAME) end
    H.job = saved
    return job.hits, job
end

local tickAcc = 0
function H.Tick()
    local job = H.job
    if not job or job.done then return end
    H.SearchStep(job, H.FRAME)
    local V = Vv()
    if V and V.SetResults and V.Results and V.Results() and V.Results().job == job then pcall(V.SetResults, job) end
end

-- the player's search: the lazy job drives the results view frame by frame
function H.RunSearch(qs, scope)
    qs = trim(qs or "")
    local job = H.SearchStart(qs, { scope = scope or "all" })
    local V = Vv()
    if V and V.BeginResults then V.BeginResults(job) end
    return job
end

---------------------------------------------------------------- copy
function H.CopyText(recs, o)
    o = o or {}
    local C, V = Cc(), Vv()
    local mode = o.mode or (V and V.TimeMode and V.TimeMode()) or "24"
    local first = math.max(1, #recs - H.COPY_MAX + 1)
    local out = {}
    for i = first, #recs do
        local r = recs[i]
        local t = V and V.TimeText and V.TimeText(r.time, mode) or (_G.date or os.date)("%H:%M", r.time)
        local tag = (o.convs and o.convs[r.conv]) and ("[" .. tostring(o.convs[r.conv].label) .. "] ") or ""
        local line = r.secret and "[protected message]" or C.CopyText(r)
        out[#out + 1] = (t .. " " .. tag .. line):gsub("[\r\n]+", " ")
    end
    return table.concat(out, "\n")
end

local copyBox
function H.CopyBox() return copyBox end
function H.OpenCopy()
    local V = Vv()
    if not (V and V.ViewRecords) then return false end
    local recs, convs = V.ViewRecords()
    local text = H.CopyText(recs, { convs = convs })
    local Th = ns.Theme
    if not copyBox then
        local f = _G.CreateFrame("Frame", "TorporSimChatCopy", _G.UIParent, "BackdropTemplate")
        f:SetSize(470, 300); f:SetPoint("CENTER"); f:SetFrameStrata("DIALOG"); f:SetClampedToScreen(true)
        Th.Backdrop(f, Th.C.bg, Th.C.border)
        local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
        title:SetPoint("TOPLEFT", 10, -8); title:SetText(L["Copy chat: Ctrl+C copies, Escape closes"])
        local sf = _G.CreateFrame("ScrollFrame", "TorporSimChatCopyScroll", f, "UIPanelScrollFrameTemplate")
        sf:SetPoint("TOPLEFT", 10, -30); sf:SetPoint("BOTTOMRIGHT", -30, 36)
        local edit = _G.CreateFrame("EditBox", nil, sf)
        edit:SetMultiLine(true); edit:SetAutoFocus(false); edit:SetFontObject("GameFontHighlightSmall"); edit:SetWidth(420)
        sf:SetScrollChild(edit)
        f.scroll, f.edit = sf, edit
        edit:SetScript("OnTextChanged", function(self) -- read-only: typing puts the text back
            if f.text and self:GetText() ~= f.text then self:SetText(f.text) end
        end)
        edit:SetScript("OnEscapePressed", function() f:Hide() end)
        local close = Th.Button(f, L["Close"], 70, function() f:Hide() end, false, 20)
        close:SetPoint("BOTTOMRIGHT", -10, 8)
        copyBox = f
    end
    copyBox.text = text
    copyBox.edit:SetText(text)
    copyBox:Show()
    pcall(copyBox.edit.HighlightText, copyBox.edit)
    pcall(copyBox.edit.SetFocus, copyBox.edit)
    local T = _G.C_Timer
    if T and T.After then
        T.After(0, function()
            local sf = copyBox.scroll
            local r = pc(sf.GetVerticalScrollRange, sf)
            if num(r) then pc(sf.SetVerticalScroll, sf, r) end -- scrolled to the newest
        end)
    end
    return true
end

---------------------------------------------------------------- slash: /tsim chat history | search <words> | copy
local function date(f, t) return (_G.date or os.date)(f, t) end
function H.Command(verb, arg)
    arg = trim(arg or "")
    if verb == "history" then
        if lower(arg) == "clear" then
            if H.ClearConfirm() then say(L["Chat history cleared for this character."])
            else say(L["This deletes the saved chat history of this character. Type /tsim chat history clear again within 10 seconds to confirm."]) end
            return
        end
        local i = H.Info()
        say(string.format(L["Chat history: %.0f lines in %.0f conversations saved on this computer, oldest %s. Guild and officer chat is kept in the guild chat history. File: WTF/Account/<account>/<realm>/<character>/SavedVariables/TorporSim.lua"],
            i.lines, i.convs, i.oldest and date("%Y-%m-%d", i.oldest) or "-"))
    elseif verb == "search" then
        if arg == "" then
            local V = Vv()
            if V and V.OpenSearch then V.OpenSearch() else say(L["/tsim chat search <words>  (from:name in:chat has:link before:2026-12-01 after:2026-11-01 mention)"]) end
            return
        end
        local V = Vv()
        if V and V.Open and not V.IsShown() then pcall(V.Open) end
        H.RunSearch(arg, "all")
    elseif verb == "copy" then
        local V = Vv()
        if V and V.Open and not V.IsShown() then pcall(V.Open) end
        if not H.OpenCopy() then say(L["Nothing to copy: TorporSim Chat is not open."]) end
    end
end

---------------------------------------------------------------- John tool (F300): counts and conversation names, never text
local function toolQuery(a)
    local parts = { trim(a.words or "") }
    if str(a.from) then parts[#parts + 1] = "from:" .. a.from:gsub("%s+", "_") end
    if str(a["in"]) then parts[#parts + 1] = "in:" .. a["in"]:gsub("%s+", "_") end
    if str(a.since) then
        if not parseDate(a.since) then error("since: use YYYY-MM-DD", 0) end
        parts[#parts + 1] = "after:" .. a.since
    end
    return trim(table.concat(parts, " "))
end
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("chat.search", { kind = "action", returns = "{ hits, capped, conversations = { channel and party names, never whisper partners }, whispers = count }",
        desc = "Search the player's saved chat history (words, from, in, since). The results open in the player's chat view; you get the hit count and the conversation names only, never the text",
        args = { words = { type = "string", req = true, max = 200 }, from = { type = "string", max = 60 }, ["in"] = { type = "string", max = 60 },
            since = { type = "string", max = 10 } },
        run = function(a)
            local V = Vv()
            if not (V and V.Open) then error("the chat window is not loaded", 0) end
            local S = ns.Swap
            if S and S.regs and S.regs.chat and S.UseBlizzard and S.UseBlizzard("chat") then error("the player uses the game's chat: /tsim chat ours", 0) end
            local q = toolQuery(a)
            local hits, job = H.Search(q, { scope = "all" })
            if not V.IsShown() then V.Open() end
            if V.ShowResults then V.ShowResults(hits, q, true, job) end
            -- John's results reach the server: a whisper partner's name is another player's name, so DMs are only counted
            local names, seen, dms, dmSeen = {}, {}, 0, {}
            for _, h in ipairs(hits) do
                if tostring(h.conv):find("^w:") then
                    if not dmSeen[h.conv] then dmSeen[h.conv] = true; dms = dms + 1 end
                else
                    local n = convLabel(h.conv)
                    if not seen[n] then seen[n] = true; names[#names + 1] = n end
                end
            end
            table.sort(names)
            return { hits = #hits, capped = job.capped and true or false, conversations = names, whispers = dms }
        end })
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        pcall(f.RegisterEvent, f, "PLAYER_LOGOUT")
        f:SetScript("OnEvent", function(_, e)
            if e == "PLAYER_LOGOUT" then pcall(H.Logout) end
        end)
        f:SetScript("OnUpdate", function() pcall(H.Tick) end)
        H.frame = f
    end)
end

return H
