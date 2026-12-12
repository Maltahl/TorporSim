-- TorporSim: F052 LFG chat bulletin "Looking now" and saved groups "Run again" (the Groups view in Guild > Chat, GuildChat.lua).
-- This file is the logic: a pure parser (text -> dungeon words, needed/offered roles, class words), the live list and the click rules.
-- The view code is in GuildChat.lua. Clean room: built from the specs and our own instance table (ns.Instances / the guild pack),
-- no tag table, code or string of another addon.
-- PRIVACY: the list is public chat held in MEMORY only (never saved, never sent, never in John's results beyond counts). Saved
-- variables hold only the switches (TorporSimCharDB.lfg: on, timeout, channels). Saved groups are derived from the run history
-- TorporSim already keeps; non-guild players are labelled "Non-guild <Class>".
-- Rules: off until switched on; chat text/sender/guid/channel secret, chat lockdown, text < 4 chars, a first name alone, our own
-- lines and lines the F261 trade spam filter hid never reach the list; one live post per person; a line from the same person within
-- 10 s is appended; hidden after the timeout (150 s, min 30 s), deleted at 3x. Whisper only opens the edit box; an invite is one
-- hardware click each (shared 2 s lock; "Run again" one member per click, 1.5 s apart); joining the LFG channel only on a click.
-- The five raids Forever does not have are dropped wherever they are named. Every client call under pcall. Lua 5.1 only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = {}
ns.LFG = L

L.MERGE, L.CAP, L.MAXLINES, L.INVITE_GAP, L.DEFAULT_TIMEOUT, L.MIN_TIMEOUT = 10, 200, 3, 1.5, 150, 30
L.LFG_CHANNEL_ID, L.LFG_CHANNEL = 26, "LookingForGroup" -- probe P-LFG-3: the id and name are read from the client first

local function now() return (_G.time or os.time)() end
local function clock() local f = _G.GetTime; return type(f) == "function" and f() or now() end
local function pcr(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function str(v) return type(v) == "string" and not secret(v) and v or nil end
local function fighting() return pcr(_G.InCombatLockdown) and true or false end

---------------------------------------------------------------- saved switches (nothing else is saved)
local watchers = {}
-- one change signal for every view: the Groups page (L.changed) and the chat cards (L.Watch)
local function fire()
    if L.changed then L.changed() end
    for _, f in ipairs(watchers) do pcall(f) end
end
function L.Watch(f) if type(f) == "function" then watchers[#watchers + 1] = f end end
local function sdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.lfg) ~= "table" then d.lfg = {} end
    return d.lfg
end
function L.Opt(k) return sdb()[k] end
function L.Set(k, v)
    if k == "on" then v = v and true or false
    elseif k == "timeout" then v = math.max(L.MIN_TIMEOUT, tonumber(v) or L.DEFAULT_TIMEOUT)
    elseif k == "cards" then v = v and true or false
    elseif k == "channels" then v = type(v) == "table" and v or nil
    else return end
    sdb()[k] = v
    fire()
end
function L.On() return sdb().on == true end
function L.CardsOn() return sdb().cards ~= false end -- F416: the LFG channel as cards in TorporSim Chat (default on)
function L.Timeout() return math.max(L.MIN_TIMEOUT, tonumber(sdb().timeout) or L.DEFAULT_TIMEOUT) end

---------------------------------------------------------------- our words (own short lists)
local function set(list) local t = {}; for _, w in ipairs(list) do t[w] = true end return t end
local MARKER = set({ "lf", "lfm", "lfg", "need", "needs", "looking", "lookin", "seeking" })
local BLOCK = set({ "wts", "wtb", "wtt", "selling", "buying", "boost", "boosts", "boosting", "carry", "carries", "recruiting", "recruit",
    "recruits", "recruitment", "layer", "gold" })
local SUMMON = set({ "summon", "summons", "summoning", "port", "ports", "portal", "portals" })
local ROLE = { tank = "tank", tanks = "tank", tnk = "tank", heal = "heal", healer = "heal", healers = "heal", heals = "heal", healing = "heal", hlr = "heal",
    dps = "dps", dd = "dps", dmg = "dps", damage = "dps", mdps = "dps", rdps = "dps" }
local CLASS = { warrior = "WARRIOR", warr = "WARRIOR", paladin = "PALADIN", pala = "PALADIN", pally = "PALADIN", hunter = "HUNTER", hunt = "HUNTER",
    rogue = "ROGUE", priest = "PRIEST", shaman = "SHAMAN", sham = "SHAMAN", shammy = "SHAMAN", mage = "MAGE", warlock = "WARLOCK",
    lock = "WARLOCK", druid = "DRUID" }
-- the five raids Forever does not have: any line naming one is dropped (Onyxia, Hyjal and Barrow Deeps are fine)
local EXCLUDED_WORDS = set({ "mc", "bwl", "zg", "aq", "aq20", "aq40", "molten core", "blackwing lair", "zul gurub", "zulgurub", "ahn qiraj", "ahnqiraj", "naxx", "naxxramas", -- excluded-raid filter
    "ruins of ahn qiraj", "temple of ahn qiraj", "ruins of ahnqiraj", "temple of ahnqiraj" }) -- excluded-raid filter
local function excludedName(n)
    local s = tostring(n or ""):lower():gsub("[^%a]", "")
    return s:find("moltencore", 1, true) or s:find("blackwinglair", 1, true) or s:find("zulgurub", 1, true) or s:find("ahnqiraj", 1, true) or s:find("naxxramas", 1, true) -- excluded-raid filter
end
L.ExcludedName = excludedName
-- short forms (ours): form -> candidate instance names (lowercase, "the" dropped); the first one the data has wins.
-- "dm" is by level (Deadmines below 40); a name with no ":" stands for the instance or all its wings.
local ABBREV = {
    rfc = { "ragefire chasm" }, wc = { "wailing caverns" }, vc = { "deadmines" }, deadmines = { "deadmines" }, sfk = { "shadowfang keep" },
    bfd = { "blackfathom deeps" }, stockade = { "stockade" }, stocks = { "stockade" }, gnome = { "gnomeregan" }, gnomer = { "gnomeregan" },
    rfk = { "razorfen kraul" }, rfd = { "razorfen downs" }, sm = { "scarlet monastery" }, gy = { "scarlet monastery: graveyard" },
    lib = { "scarlet monastery: library" }, arm = { "scarlet monastery: armory" }, cath = { "scarlet monastery: cathedral" },
    ulda = { "uldaman" }, zf = { "zulfarrak" }, mara = { "maraudon" }, st = { "sunken temple", "temple of atalhakkar" }, sunken = { "sunken temple", "temple of atalhakkar" },
    brd = { "blackrock depths" }, lbrs = { "lower blackrock spire", "blackrock spire" }, ubrs = { "upper blackrock spire", "blackrock spire" },
    brs = { "blackrock spire", "lower blackrock spire" }, strat = { "stratholme" }, scholo = { "scholomance" }, dme = { "dire maul: east" }, dmw = { "dire maul: west" },
    dmn = { "dire maul: north" }, ony = { "onyxias lair" }, onyxia = { "onyxias lair" }, hyjal = { "hyjal summit" },
    barrow = { "barrow deeps" },
}
local DM = { "deadmines", "dire maul" } -- the "dm" ambiguity
local function plain(s) return (tostring(s or ""):lower():gsub("[\226\128\152\226\128\153`']", ""):gsub("^the ", "")) end

---------------------------------------------------------------- normalise and word forms
-- text -> lowercase, colours and links dropped (a dungeon named inside an item link never counts), raid icons gone, apostrophes unified
function L.Strip(text)
    local t = tostring(text or "")
    t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h.-|h", " "):gsub("%b{}", " "):lower()
    t = t:gsub("\226\128[\152\153]", "'"):gsub("`", "'")
    return t
end
-- -> forms[i] = { word, variants... } per word in order, and the set of every form
function L.Words(text)
    local t = L.Strip(text):gsub("'", ""):gsub("[^%w]+", " ")
    local forms, all = {}, {}
    for w in t:gmatch("%S+") do
        local f = { w }
        local a, b = w:match("^(%a+)%d+(%a+)$") -- lf1m -> lfm, lf m
        if a then f[#f + 1] = a .. b; f[#f + 1] = a; f[#f + 1] = b end
        local c, n = w:match("^(%a%a+)(%d+)$") -- sm2 -> sm 2
        if c then f[#f + 1] = c; f[#f + 1] = n end
        local n2, d = w:match("^(%d+)(%a+)$") -- 25bwl -> 25 bwl
        if n2 then f[#f + 1] = n2; f[#f + 1] = d end
        if #w >= 4 and w:sub(-1) == "s" and w:sub(-2, -2) ~= "s" then f[#f + 1] = w:sub(1, -2) end -- runs -> run
        for _, x in ipairs(f) do all[x] = true end
        forms[#forms + 1] = f
    end
    return forms, all
end

---------------------------------------------------------------- the instance index
-- list of { n =, lo =, hi =, raid = }; "Parent: Wing" names make wings. Called by the page and by tests.
function L.SetInstances(list)
    local inst, byName, groups = {}, {}, {}
    for _, i in ipairs(type(list) == "table" and list or {}) do
        if type(i) == "table" and type(i.n) == "string" and not excludedName(i.n) then
            local e = { n = i.n, lo = tonumber(i.lo), hi = tonumber(i.hi) or tonumber(i.lo), raid = i.raid and true or nil, key = plain(i.n) }
            e.parent = i.n:match("^(.-):%s")
            e.pkey = e.parent and plain(e.parent) or nil
            inst[#inst + 1] = e; byName[e.key] = e
            if e.pkey then groups[e.pkey] = groups[e.pkey] or {}; table.insert(groups[e.pkey], e) end
        end
    end
    -- phrase index: normalised phrase (words joined by one space) -> { entries }
    local idx, wordCount = {}, {}
    local function add(phrase, e)
        phrase = phrase:gsub("[^%w]+", " "):gsub("^%s+", ""):gsub("%s+$", "")
        if phrase == "" then return end
        idx[phrase] = idx[phrase] or {}
        for _, x in ipairs(idx[phrase]) do if x == e then return end end
        table.insert(idx[phrase], e)
    end
    local function target(e) if e.pkey then return groups[e.pkey] end return e end
    for _, e in ipairs(inst) do
        add(e.key, e)
        if e.pkey then add(e.pkey .. " " .. e.key:match(":%s*(.+)$"), e); local w = e.key:match(":%s*(%a+)$"); if w and #w >= 5 then add(w, e) end end
        local first = e.key:match("^(%a+)")
        if first and #first >= 6 and not e.pkey then wordCount[first] = (wordCount[first] or 0) + 1 end
    end
    for _, e in ipairs(inst) do -- the first word of a one-parent name ("onyxia") only when no other instance starts with it
        local first = e.key:match("^(%a+)")
        if first and #first >= 6 and wordCount[first] == 1 and not e.pkey then add(first, e) end
    end
    for g, wings in pairs(groups) do for _, w in ipairs(wings) do add(g, w) end end -- the parent name stands for every wing
    local ab = {}
    for form, names in pairs(ABBREV) do
        for _, name in ipairs(names) do
            local k = plain(name)
            local hit = byName[k] and { byName[k] } or groups[k]
            if hit then ab[form] = hit; break end
        end
    end
    local dm = {}
    for _, k in ipairs(DM) do local hit = byName[k] and { byName[k] } or groups[k]; if hit then dm[#dm + 1] = hit end end
    L.index = { inst = inst, byName = byName, groups = groups, idx = idx, ab = ab, dm = dm }
    return #inst
end
-- the data: the guild pack's instances (names and level bands) when installed, else the names in ns.Instances
local function fromData()
    local out = {}
    local GD = ns.GD
    local d = GD and GD.Installed and GD.Installed() and GD.Data and GD.Data()
    if type(d) == "table" and type(d.inst) == "table" then
        for _, i in ipairs(d.inst) do
            local lo, hi = tostring(i.lv or ""):match("^(%d+)%D*(%d*)")
            out[#out + 1] = { n = i.n, lo = tonumber(lo), hi = tonumber(hi) or tonumber(lo), raid = i.r and true or nil }
        end
    end
    if #out == 0 and type(ns.Instances) == "table" then
        for _, i in pairs(ns.Instances) do if type(i) == "table" and type(i[1]) == "string" then out[#out + 1] = { n = i[1] } end end
        table.sort(out, function(a, b) return a.n < b.n end)
    end
    return out
end
local function index()
    if not L.index or (#L.index.inst == 0 and not L.indexTried) then L.indexTried = true; L.SetInstances(fromData()) end
    return L.index
end
function L.Instances() return index().inst end
function L.ParentOf(name) return tostring(name or ""):match("^(.-):%s") end
local function mid(e) return ((e.lo or 0) + (e.hi or e.lo or 0)) / 2 end
-- the wing whose band centre is closest to the level (first listed on a tie); no level or no bands: the first
local function pickWing(list, level)
    local best
    for _, e in ipairs(list) do
        if not best then best = e
        elseif level and e.lo and best.lo and math.abs(mid(e) - level) < math.abs(mid(best) - level) then best = e end
    end
    return best
end
L.levels = {}
function L.NoteLevel(name, level)
    local k = ns.NameKey and ns.NameKey(name)
    if k and tonumber(level) then L.levels[k] = tonumber(level) end
end
local function myLevel() return tonumber(pcr(_G.UnitLevel, "player")) or 1 end

---------------------------------------------------------------- the parser (pure apart from the index)
-- -> result { cats = { instance name | "travel" | "other" }, need = {tank=true}, offer = {}, wantClass = {}, class, marker, request, size }
--    or nil, reason ("short", "block", "excluded", "no marker")
-- opts: src = "guild" | channel base name, lfg = true on the LFG channel, level = the poster's level when known
function L.Parse(text, opts)
    opts = opts or {}
    if type(text) ~= "string" or #text < 4 then return nil, "short" end
    local X = index()
    local forms, all = L.Words(text)
    local n = #forms
    if n == 0 then return nil, "short" end
    local marker, offering = false, false
    for w in pairs(all) do if MARKER[w] then marker = true end end
    if all.lfg or (all.looking and all.group) or (all.lf and all.group) or all.im or all.my then offering = true end
    for w in pairs(all) do
        if BLOCK[w] and not (opts.src == "guild" and w == "gold") then return nil, "block" end
    end
    if opts.src ~= "guild" and all.guild then return nil, "block" end
    local need, offer, wantClass, class = {}, {}, {}, nil
    local cats, seen, groupsHit = {}, {}, {}
    local size
    local function addCat(c) if not seen[c] and #cats < 3 then seen[c] = true; cats[#cats + 1] = c end end
    local i = 1
    while i <= n do
        local took = 1
        local matched
        for len = math.min(4, n - i + 1), 2, -1 do -- phrases first: the longest wins and the words inside it are used up
            local parts = {}
            for k = 0, len - 1 do parts[#parts + 1] = forms[i + k][1] end
            local ph = table.concat(parts, " ")
            if EXCLUDED_WORDS[ph] then return nil, "excluded" end
            local hit = X.idx[ph]
            if hit then matched = hit; took = len; break end
        end
        if not matched then
            for _, w in ipairs(forms[i]) do
                if EXCLUDED_WORDS[w] then return nil, "excluded" end
                if w == "dm" then matched = { dm = true }; break end
                local hit = X.ab[w] or X.idx[w]
                if hit then matched = hit; break end
            end
        end
        if matched then
            if matched.dm then
                local lvl = tonumber(opts.level) or myLevel()
                local pick = X.dm[lvl < 40 and 1 or 2] or X.dm[1] or X.dm[2]
                if pick then if #pick == 1 then addCat(pick[1].n) else groupsHit[#groupsHit + 1] = pick end end
            elseif #matched == 1 then addCat(matched[1].n) -- one instance or one wing named
            else groupsHit[#groupsHit + 1] = matched end -- a parent or a short form for several wings
        else
            for _, w in ipairs(forms[i]) do
                local r = ROLE[w]
                if r then if offering then offer[r] = true else need[r] = true end end
                local c = CLASS[w]
                if c then
                    if offering then class = class or c else wantClass[c] = true end
                end
                if (w == "10" or w == "20" or w == "40") and not size then size = tonumber(w) end
                if SUMMON[w] then opts.summon = true end
            end
        end
        i = i + took
    end
    -- parents without a wing named: the wing that fits the poster's level (else ours)
    for _, wings in ipairs(groupsHit) do
        local named = false
        for _, c in ipairs(cats) do
            local ci = X.byName[plain(c)]
            if ci and ci.pkey and wings[1] and ci.pkey == wings[1].pkey then named = true end
        end
        if not named then
            local lvl = tonumber(opts.level) or myLevel()
            local w = #wings == 1 and wings[1] or pickWing(wings, lvl)
            if w then addCat(w.n) end
        end
    end
    local hasRole = next(need) or next(offer)
    local hasClass = next(wantClass) or class
    if opts.src == "guild" and not marker then return nil, "no marker" end
    local request = marker or hasRole or hasClass or (opts.lfg and #cats > 0) or false
    if #cats == 0 then
        if opts.summon and not marker then cats[1] = "travel"
        elseif marker then cats[1] = "other" end
    end
    return { cats = cats, need = need, offer = offer, wantClass = wantClass, class = class, marker = marker, request = request, size = size }
end

---------------------------------------------------------------- identity, the live list
local live, byName, byGuid, guildFull, mine = {}, {}, {}, {}, nil
local nlive, nfull = 0, 0
function L.Reset() live, byName, byGuid, guildFull, mine, nlive, nfull = {}, {}, {}, {}, nil, 0, 0 end

local function hasSurname(n) return type(n) == "string" and n:find("%S%s+%S") ~= nil end
-- -> who (as received, a full name), key, id; nil when the sender is only a first name and no guid knows more
local function identify(sender, guid)
    local full = ns.FullName and ns.FullName(sender) or sender
    local who = sender
    if not hasSurname(full) then
        local known = guid and guildFull[guid]
        if not known then return nil end
        who, full = known, ns.FullName and ns.FullName(known) or known
    elseif guid and not guildFull[guid] then
        if nfull > 500 then guildFull, nfull = {}, 0 end
        guildFull[guid] = sender; nfull = nfull + 1
    end
    local nk = full:lower():gsub("%-", " ")
    local id
    if guid then id = "g:" .. guid else id = byName[nk] or ("n:" .. nk) end
    return who, nk, id
end
local function isMe(sender, guid)
    local g = str(pcr(_G.UnitGUID, "player"))
    if guid and g and guid == g then return true end
    return ns.IsMe and ns.IsMe(sender) and true or false
end

local function cleanLine(text)
    local t = tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("[%z\1-\31]", " ")
    t = t:gsub("\226\156\147", ""):gsub("\226\137\136", ""):gsub("\226\134\146", "") -- the font has no check, approx or arrow glyph
    return t:sub(1, 255)
end
local function union(dst, src) for k in pairs(src) do dst[k] = true end end
local function sweep(t)
    local dead = t - 3 * L.Timeout()
    for id, e in pairs(live) do if e.last < dead then live[id] = nil; nlive = nlive - 1 end end
end
function L.Sweep() sweep(now()) end

local function add(id, who, nk, guid, res, text, src)
    local t = now()
    local e = live[id]
    local line = cleanLine(text)
    if e and t - e.last <= L.MERGE then -- a follow-up line: appended (max 3), identical repeats not
        local dup = false
        for _, x in ipairs(e.text) do if x == line then dup = true end end
        if not dup and #e.text < L.MAXLINES then e.text[#e.text + 1] = line end
        for _, c in ipairs(res.cats) do
            local has = false
            for _, x in ipairs(e.cats) do if x == c then has = true end end
            if not has and #e.cats < 3 and c ~= "other" then e.cats[#e.cats + 1] = c end
        end
        if #e.cats > 1 then for i = #e.cats, 1, -1 do if e.cats[i] == "other" then table.remove(e.cats, i) end end end
        union(e.need, res.need); union(e.offer, res.offer); union(e.wantClass, res.wantClass)
        e.class = res.class or e.class
    else
        if e then
            local overlap = false
            for _, c in ipairs(e.cats) do for _, d in ipairs(res.cats) do if c == d then overlap = true end end end
            if overlap then res.first = e.first end
        else nlive = nlive + 1 end
        e = { first = res.first or t, cats = res.cats, need = res.need, offer = res.offer, wantClass = res.wantClass, class = res.class, text = { line }, size = res.size }
        live[id] = e
    end
    e.who, e.key, e.guid, e.src, e.last = who, nk, guid, src, t
    if guid and not e.class then
        local _, cf = pcr(_G.GetPlayerInfoByGUID, guid)
        e.class = str(cf)
    end
    byName[nk] = id
    if guid then byGuid[guid] = id end
    if nlive > L.CAP then
        local oldest, oid
        for k, v in pairs(live) do if not oldest or v.last < oldest then oldest, oid = v.last, k end end
        if oid then live[oid] = nil; nlive = nlive - 1 end
    end
    return e
end

---------------------------------------------------------------- channels
function L.LfgChannel()
    local C = _G.C_ChatInfo
    local n = C and str(pcr(C.GetChannelShortcutForChannelID, L.LFG_CHANNEL_ID))
    return (n and n ~= "") and n or L.LFG_CHANNEL
end
-- the base names watched, lowercase, in order: the saved list, else the LFG channel and World
function L.Channels()
    local out, c = {}, sdb().channels
    if type(c) ~= "table" or #c == 0 then c = { L.LfgChannel(), "World" } end
    for _, n in ipairs(c) do if type(n) == "string" then out[#out + 1] = n:lower() end end
    return out
end
local function watched(base)
    for _, n in ipairs(L.Channels()) do if n == base:lower() then return true end end
    return false
end
-- the player's click only: joining is never automatic
function L.JoinChannel()
    local f = _G.JoinPermanentChannel
    if type(f) ~= "function" then return false end
    return pcall(f, L.LfgChannel()) and true or false
end

---------------------------------------------------------------- chat in
local function lockdown() local C = _G.C_ChatInfo; return C and pcr(C.InChatMessagingLockdown) == true end
-- CHAT_MSG_CHANNEL / CHAT_MSG_GUILD / CHAT_MSG_OFFICER arguments (text, sender, lang, channelName, target, flags, zoneChannelID, channelIndex,
-- channelBaseName, unused, lineID, guid). -> the entry, or nil, why
function L.OnEvent(e, text, sender, _, _, _, _, zoneChan, _, base, _, lineID, guid)
    if not L.On() then return nil, "off" end
    if secret(text) or secret(sender) or secret(base) or secret(guid) or secret(lineID) or secret(zoneChan) then return nil, "secret" end
    if type(text) ~= "string" or type(sender) ~= "string" or sender == "" or #text < 4 then return nil, "short" end
    if lockdown() then return nil, "lockdown" end
    local guild = e == "CHAT_MSG_GUILD" or e == "CHAT_MSG_OFFICER"
    local src
    if guild then src = "guild"
    else
        if type(base) ~= "string" or base == "" or not watched(base) then return nil, "unwatched" end
        src = base
        local Q = ns.QoL
        if Q and Q.SpamFilter and pcr(Q.SpamFilter, nil, nil, text, sender, nil, nil, nil, nil, zoneChan, nil, base, nil, lineID, guid) == true then return nil, "spam" end
    end
    if type(guid) ~= "string" then guid = nil end
    local who, nk, id = identify(sender, guid)
    if not who then return nil, "first name only" end
    local lvl = L.levels[nk]
    local res, why = L.Parse(text, { src = src, lfg = not guild and base:lower() == L.LfgChannel():lower(), level = lvl })
    if not res then return nil, why end
    if isMe(sender, guid) then
        mine = { who = who, cats = res.cats, text = { cleanLine(text) }, first = now(), last = now() }
        fire()
        return nil, "own"
    end
    local cur = live[id]
    if not (cur and now() - cur.last <= L.MERGE and res.request) then
        if #res.cats == 0 or not res.request then return nil, "no request" end
    end
    local entry = add(id, who, nk, guid, res, text, src)
    if nlive > 0 and nlive % 50 == 0 then sweep(now()) end
    fire()
    return entry
end
function L.MyPost()
    if mine and now() - mine.last <= L.Timeout() then return mine end
    return nil
end

---------------------------------------------------------------- reading the list
function L.Get(who)
    local k = ns.FullName and ns.FullName(who) or who
    k = tostring(k):lower():gsub("%-", " ")
    local id = byName[k]
    return id and live[id] or nil
end
local function catLo(c)
    local e = index().byName[plain(c)]
    if c == "travel" then return 1001 elseif c == "other" or not e then return 1000 end
    return e.lo or 999
end
local function inBand(e, lvl)
    for _, c in ipairs(e.cats) do
        local i = index().byName[plain(c)]
        if i and not i.lo then return true end
        if i and i.lo and lvl >= i.lo - 5 and lvl <= (i.hi or i.lo) + 5 then return true end
    end
    return false
end
-- the visible posts (inside the timeout), dungeon level order then newest first.
-- filter: { cat = dungeon or parent name, band = true (within 5 levels of me) }
function L.List(filter)
    filter = filter or {}
    local t, to, out = now(), L.Timeout(), {}
    local lvl = myLevel()
    for _, e in pairs(live) do
        if t - e.last <= to then
            local ok = true
            if filter.cat then
                ok = false
                for _, c in ipairs(e.cats) do if c == filter.cat or L.ParentOf(c) == filter.cat then ok = true end end
            end
            if ok and filter.band and not inBand(e, lvl) then ok = false end
            if ok then out[#out + 1] = e end
        end
    end
    table.sort(out, function(a, b)
        local la, lb = catLo(a.cats[1]), catLo(b.cats[1])
        if la ~= lb then return la < lb end
        if a.last ~= b.last then return a.last > b.last end
        return a.who < b.who
    end)
    return out
end
-- how many people are looking for a dungeon right now (a parent name counts every wing); 0 while off
function L.Count(dungeon)
    if not L.On() then return 0 end
    return #L.List({ cat = dungeon })
end
function L.AgeText(sec)
    sec = math.max(0, tonumber(sec) or 0)
    if sec < 60 then return string.format("%.0fs", math.floor(sec)) end
    if sec < 3600 then return string.format("%.0fm", math.floor(sec / 60)) end
    return string.format("%.0fh", math.floor(sec / 3600))
end
local ROLEORDER = { "tank", "heal", "dps" }
local function roleText(t)
    local o = {}
    for _, r in ipairs(ROLEORDER) do if t[r] then o[#o + 1] = r end end
    return table.concat(o, ", ")
end
-- rows for the view: { who, name, sub, age, class, tip = { lines } }
function L.Rows(filter)
    local out, t = {}, now()
    for _, e in ipairs(L.List(filter)) do
        local sub = table.concat(e.cats, ", ")
        local need, offer = roleText(e.need), roleText(e.offer)
        if need ~= "" then sub = sub .. " - needs " .. need end
        if offer ~= "" then sub = sub .. " - offers " .. offer end
        local tip = { e.who }
        for _, l in ipairs(e.text) do tip[#tip + 1] = l end
        if e.first < e.last - 60 then tip[#tip + 1] = "First posted " .. L.AgeText(t - e.first) .. " ago" end
        out[#out + 1] = { who = e.who, name = e.who, sub = sub, age = L.AgeText(t - e.last), class = e.class, tip = tip }
    end
    return out
end

---------------------------------------------------------------- actions (hardware click each; never automatic)
local G = function() return ns.Governor end
local function blocked()
    if fighting() then return "combat" end
    local g = G()
    if g and g.Quiet and g.Quiet() then return "quiet" end
    return nil
end
local function grouped() return pcr(_G.IsInGroup) and true or false end
local function leaderOrSolo() return not grouped() or pcr(_G.UnitIsGroupLeader, "player") == true end
local function members() return tonumber(pcr(_G.GetNumGroupMembers)) or (grouped() and 2 or 1) end
local function inviteCall(name)
    local f = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
    if type(f) ~= "function" then return false end
    return (pcall(f, name))
end
-- the row's Invite: the shared 2 s lock starts only when an invite went out
function L.Invite(who)
    local e = L.Get(who)
    if not e then return nil, "gone" end
    local why = blocked()
    if why then return nil, why end
    local g = G()
    if g and g.CanAct and not g.CanAct() then return nil, "wait" end
    if not leaderOrSolo() then return nil, "leader" end
    if members() >= 5 then return nil, "full" end
    if not inviteCall(e.who) then return nil, "failed" end
    if g and g.Acted then g.Acted() end
    return true
end
-- the row's Whisper: opens the edit box prefilled with the name, never sends text; no lock of its own
function L.Whisper(who)
    local e = L.Get(who)
    if not e then return nil, "gone" end
    if fighting() then return nil, "combat" end
    local g = G()
    if g and g.CanAct and not g.CanAct() then return nil, "wait" end
    local f = (_G.ChatFrameUtil and _G.ChatFrameUtil.SendTell) or _G.ChatFrame_SendTell
    if type(f) ~= "function" then return nil, "no api" end
    if not pcall(f, e.who) then return nil, "failed" end
    return true
end

---------------------------------------------------------------- saved groups: "Run again" (derived from the run history, nothing new kept)
local function titleCase(c) c = tostring(c or ""); return c ~= "" and (c:sub(1, 1):upper() .. c:sub(2):lower()) or nil end
local function runsOf()
    local k = ns.CharKey and pcr(ns.CharKey)
    local db = _G.TorporSimDB
    local c = type(db) == "table" and type(db.chars) == "table" and k and db.chars[k]
    return type(c) == "table" and type(c.runs) == "table" and c.runs or {}
end
-- -> up to 10 distinct five-man parties, newest first: { id, inst, when, members = { { name, full, class, guild, label } } }
-- guildFull(name) -> a full name for a guildie recorded by first name only (older runs), supplied by the page
function L.SavedGroups(guildFullName)
    local out, seen = {}, {}
    for _, r in ipairs(runsOf()) do
        if type(r) == "table" and not r.raid and (tonumber(r.size) or #(r.slots or {})) <= 5 and type(r.slots) == "table" then
            local ms, keys = {}, {}
            for _, s in ipairs(r.slots) do
                if type(s) == "table" and not s.me and type(s.name) == "string" then
                    local full = type(s.full) == "string" and s.full ~= "" and s.full or nil
                    if not full and s.guild and guildFullName then full = guildFullName(s.name) end
                    local cls = titleCase(s.class)
                    ms[#ms + 1] = { name = s.name, full = full, class = s.class, guild = s.guild and true or false,
                        label = s.guild and s.name or ("Non-guild " .. (cls or "player")) }
                    keys[#keys + 1] = s.name
                end
            end
            table.sort(keys)
            local key = table.concat(keys, "|")
            if #ms > 0 and not seen[key] then
                seen[key] = true
                out[#out + 1] = { id = key, inst = tostring(r.title or r.inst or "?"), when = tonumber(r.when) or 0, members = ms }
            end
        end
    end
    table.sort(out, function(a, b) return a.when > b.when end)
    while #out > 10 do table.remove(out) end
    return out
end
function L.SavedGroupLines(guildFullName)
    local out, t = {}, now()
    for _, g in ipairs(L.SavedGroups(guildFullName)) do
        local names = {}
        for _, m in ipairs(g.members) do names[#names + 1] = m.label end
        out[#out + 1] = string.format("%s, %s ago: %s", g.inst, L.AgeText(t - g.when), table.concat(names, ", "))
    end
    return out
end
-- "Run again": ONE member per click, 1.5 s apart; stops when the party is full or you are no longer the leader.
-- -> the invited full name | nil, "wait" | "combat" | "quiet" | "leader" | "full" | "none"
local lastInv, invited = -1e9, {}
function L.InviteNext(g)
    local why = blocked()
    if why then return nil, why end
    if clock() < lastInv + L.INVITE_GAP then return nil, "wait" end
    if not leaderOrSolo() then return nil, "leader" end
    if members() >= 5 then return nil, "full" end
    local t = now()
    for k, at in pairs(invited) do if t - at > 300 then invited[k] = nil end end
    for _, m in ipairs(type(g) == "table" and g.members or {}) do
        if m.full and not invited[m.full] and not (pcr(_G.UnitInParty, m.full) or pcr(_G.UnitInParty, m.name)) then
            if inviteCall(m.full) then
                invited[m.full] = t
                lastInv = clock()
                local gv = G()
                if gv and gv.Acted then gv.Acted() end
                return m.full
            end
            return nil, "failed"
        end
    end
    return nil, "none"
end
function L.ResetInvites() invited, lastInv = {}, -1e9 end

---------------------------------------------------------------- F416: the LFG channel as cards inside TorporSim Chat
-- A view provider for the chat window's channel list: when the player picks the LFG channel (and the bulletin is on, cards are on) the
-- window's message area shows one compact card per live post instead of the raw lines. The cards come from the same parsed list as the
-- Groups page (F052), so a line F261 hid never arrives, a secret / lockdown line is never read, and the raw line is only the hover text.
-- Invite and Ask to join are buttons: one hardware click, one action each (the same rules as the Groups page).
local ROLE_ATLAS = { tank = "UI-LFG-RoleIcon-Tank", heal = "UI-LFG-RoleIcon-Healer", dps = "UI-LFG-RoleIcon-DPS" }
local ROLE_LETTER = { tank = "T", heal = "H", dps = "D" }
-- a role as a small icon when the client has the atlas, else a plain letter (no special glyphs: the font lacks them)
function L.RoleIcon(role, size)
    local at, A = ROLE_ATLAS[role], _G.C_Texture
    if at and type(A) == "table" and type(A.GetAtlasInfo) == "function" and pcr(A.GetAtlasInfo, at) then
        local s = string.format("%.0f", size or 14)
        return "|A:" .. at .. ":" .. s .. ":" .. s .. "|a"
    end
    return "[" .. (ROLE_LETTER[role] or "?") .. "]"
end
local function roleIcons(t, size)
    local o = {}
    for _, r in ipairs(ROLEORDER) do if t[r] then o[#o + 1] = L.RoleIcon(r, size) end end
    return table.concat(o, " ")
end
-- the cards, newest category order as in List: { who, dungeon, cats, roles = { need, offer (text) }, needIcons, offerIcons, age, class, raw = { lines } }
function L.Cards(filter)
    local out, t = {}, now()
    if not L.On() then return out end
    for _, e in ipairs(L.List(filter)) do
        local raw = {}
        for _, l in ipairs(e.text) do raw[#raw + 1] = l end
        out[#out + 1] = { who = e.who, dungeon = e.cats[1] or "?", cats = e.cats, class = e.class, age = L.AgeText(t - e.last), first = e.first, last = e.last,
            roles = { need = roleText(e.need), offer = roleText(e.offer) }, needIcons = roleIcons(e.need), offerIcons = roleIcons(e.offer),
            raw = raw, invite = true, ask = true }
    end
    return out
end
local CARDWHY = { wait = "Wait a moment: one invite per click", combat = "Not in combat", quiet = "Held during the fight", leader = "Only the party leader can invite",
    full = "The party is full", failed = "The invite did not go out", gone = "That post has expired", ["no api"] = "Whisper is not available" }
function L.CardAction(kind, who)
    local ok, why
    if kind == "invite" then ok, why = L.Invite(who) else ok, why = L.Whisper(who) end
    if ok then return true, (kind == "invite" and "Invited " or "Whisper to ") .. who end
    return false, CARDWHY[why] or tostring(why)
end

local CARD_H, MAXCARDS = 38, 30
local P = { key = "lfg" }
L.ChatProvider = P
function P.Match(conv)
    local C = ns.Chat
    return conv ~= nil and C and C.ChannelKey and conv.key == C.ChannelKey(L.LfgChannel()) or false
end
function P.Active(conv) return L.On() and L.CardsOn() and P.Match(conv) end
function P.Build(win)
    local T, V = ns.Theme, ns.ChatView
    if not (T and win and type(_G.CreateFrame) == "function") then return nil end
    local f = T.Panel(win, T.C.panel, T.C.border)
    f.offset, f.rows = 0, {}
    if f.SetClipsChildren then pcall(f.SetClipsChildren, f, true) end
    f.count = T.Text(f, "", T.C.gold); f.count:SetPoint("TOPLEFT", 6, -4); f.count:SetJustifyH("LEFT")
    f.status = T.Text(f, "", T.C.muted); f.status:SetPoint("LEFT", f.count, "RIGHT", 10, 0); f.status:SetPoint("TOP", f, "TOP", 0, -4); f.status:SetPoint("RIGHT", f, "RIGHT", -70, 0); f.status:SetJustifyH("LEFT")
    f:SetScript("OnSizeChanged", function(self) P.Refresh(self) end)
    f.linesB = T.Button(f, "Lines", 54, function() L.Set("cards", false); if ns.Chat then ns.Chat.dirtyView = true end end, false, 18)
    f.linesB:SetPoint("TOPRIGHT", -4, -2); f.linesB.tip = "Show the channel's raw lines instead of cards"
    f.empty = T.Text(f, "Nobody is looking right now.", T.C.muted); f.empty:SetPoint("TOP", f, "TOP", 0, -40)
    f:EnableMouseWheel(true)
    f:SetScript("OnMouseWheel", function(self, d) self.offset = math.max(0, self.offset - d); P.Refresh(self) end)
    local function tip(row)
        local G = _G.GameTooltip
        if not (G and row.card) then return end
        pcall(G.SetOwner, G, row, "ANCHOR_RIGHT")
        pcall(G.AddLine, G, row.card.who, 1, 1, 1)
        for _, l in ipairs(row.card.raw) do pcall(G.AddLine, G, l, 0.8, 0.8, 0.8, true) end
        pcall(G.Show, G)
    end
    for i = 1, MAXCARDS do
        local r = _G.CreateFrame("Button", nil, f)
        r:SetHeight(CARD_H - 2)
        r:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -22 - (i - 1) * CARD_H); r:SetPoint("TOPRIGHT", f, "TOPRIGHT", -4, -22 - (i - 1) * CARD_H)
        r.bg = T.Fill(r, { 1, 1, 1, 0.04 }, "BACKGROUND"); r.bg:SetAllPoints()
        r.title = T.Text(r, "", T.C.text); r.title:SetPoint("TOPLEFT", 6, -4); r.title:SetJustifyH("LEFT")
        r.sub = T.Text(r, "", T.C.muted); r.sub:SetPoint("TOPLEFT", 6, -19); r.sub:SetJustifyH("LEFT")
        r.age = T.Text(r, "", T.C.gold); r.age:SetJustifyH("RIGHT")
        r.invite = T.Button(r, "Invite", 50, function() P.Act(f, r, "invite") end, false, 18)
        r.ask = T.Button(r, "Ask to join", 74, function() P.Act(f, r, "ask") end, false, 18)
        r.ask:SetPoint("TOPRIGHT", -2, -2); r.invite:SetPoint("RIGHT", r.ask, "LEFT", -3, 0); r.age:SetPoint("RIGHT", r.invite, "LEFT", -8, 0)
        r.title:SetPoint("RIGHT", r.age, "LEFT", -6, 0); r.sub:SetPoint("RIGHT", r, "RIGHT", -6, 0)
        r.invite.tip = "Invite to your party (one click, one invite)"; r.ask.tip = "Open the whisper box with their name (nothing is sent)"
        r:SetScript("OnEnter", tip)
        r:SetScript("OnLeave", function() local G = _G.GameTooltip; if G then pcall(G.Hide, G) end end)
        r:Hide()
        f.rows[i] = r
    end
    return f
end
function P.Act(f, row, kind)
    if not row.card then return end
    local _, msg = L.CardAction(kind, row.card.who)
    f.status:SetText(msg or "")
end
function P.Refresh(f)
    if not f then return end
    local cards = L.Cards()
    local V = ns.ChatView
    local h = f:GetHeight() or 0
    local visible = h > 0 and math.floor((h - 22) / CARD_H) or MAXCARDS -- only the rows that fit the panel
    visible = math.max(1, math.min(MAXCARDS, visible))
    local maxOff = math.max(0, #cards - visible)
    f.offset = math.max(0, math.min(f.offset or 0, maxOff))
    local size = 14
    for i, r in ipairs(f.rows) do
        local c = i <= visible and cards[f.offset + i] or nil
        r.card = c
        if not c then r:Hide()
        else
            r:Show()
            local icon = V and V.ClassIcon and V.ClassIcon(c.class, size) or ""
            r.title:SetText((icon ~= "" and (icon .. " ") or "") .. c.who)
            local need = c.needIcons ~= "" and ("  needs " .. c.needIcons) or ""
            local offer = c.offerIcons ~= "" and ("  offers " .. c.offerIcons) or ""
            r.sub:SetText("|TInterface\\Icons\\INV_Misc_Map_02:14|t " .. table.concat(c.cats, ", ") .. need .. offer)
            r.age:SetText(c.age)
        end
    end
    f.empty:SetShown(#cards == 0)
    f.count:SetText(#cards > 0 and string.format("%.0f looking now", #cards) or "")
end

---------------------------------------------------------------- events (chat only; the page draws)
local ef = type(_G.CreateFrame) == "function" and _G.CreateFrame("Frame")
if ef and type(ef.RegisterEvent) == "function" then
    for _, e in ipairs({ "CHAT_MSG_CHANNEL", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER" }) do pcall(ef.RegisterEvent, ef, e) end
    pcall(ef.SetScript, ef, "OnEvent", (ns.Guard or function(_, f) return f end)("lfg", function(_, e, ...) L.OnEvent(e, ...) end))
end

---------------------------------------------------------------- John's tools (F300): counts and safe switches only. A tool result rides to the server,
-- so poster names and chat text never go in one (bulletin data stays in memory).
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("lfg.count", { kind = "read", desc = "How many people are looking for a dungeon in the LFG chat bulletin right now (counts only, no names)",
        args = { dungeon = { type = "string", req = true, max = 60 } }, returns = "{ n }",
        run = function(a) return { n = L.Count(a.dungeon) } end })
    TL.Register("lfg.list", { kind = "read", desc = "The LFG chat bulletin by dungeon: how many are looking now (top 5, no names)",
        returns = "{ on, total, top = { { dungeon, n } } }",
        run = function()
            local by, total = {}, 0
            for _, e in ipairs(L.On() and L.List() or {}) do
                total = total + 1
                local c = e.cats[1]
                by[c] = (by[c] or 0) + 1
            end
            local top = {}
            for c, n in pairs(by) do top[#top + 1] = { dungeon = c, n = n } end
            table.sort(top, function(x, y) if x.n ~= y.n then return x.n > y.n end return x.dungeon < y.dungeon end)
            while #top > 5 do table.remove(top) end
            return { on = L.On(), total = total, top = top }
        end })
    TL.Register("lfg.saved", { kind = "read", desc = "How many saved groups (people you ran five-man dungeons with) Run again offers, with the dungeons (no names)",
        returns = "{ n, dungeons }",
        run = function()
            local g, d = L.SavedGroups(), {}
            for i, x in ipairs(g) do if i <= 5 then d[#d + 1] = x.inst end end
            return { n = #g, dungeons = d }
        end })
    TL.Register("lfg.watch", { kind = "action", desc = "Turn the LFG chat bulletin on or off (memory only; it reads the watched channels and guild chat)",
        args = { on = { type = "boolean", req = true } }, returns = "{ on }",
        run = function(a) L.Set("on", a.on); return { on = L.On() } end })
    TL.Register("lfg.cards", { kind = "action", desc = "Show the LFG channel in TorporSim Chat as cards (on) or as the raw lines (off)",
        args = { on = { type = "boolean", req = true } }, returns = "{ on }",
        run = function(a) L.Set("cards", a.on); if ns.Chat then ns.Chat.dirtyView = true end return { on = L.CardsOn() } end })
    TL.Register("lfg.open", { kind = "action", desc = "Open Guild > Chat > Groups, optionally filtered to a dungeon (the player clicks Invite and Whisper)",
        args = { dungeon = { type = "string", max = 60 } }, returns = "{ opened }",
        run = function(a)
            if L.openView then return { opened = L.openView(a.dungeon) and true or false } end
            return { opened = false }
        end })
end
return L
