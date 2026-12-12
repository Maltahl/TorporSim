-- TorporSim: LFG filters (4.20 F345, spec lfg-listings.md section 7, clean-room). Filter the people and groups the Groups view and the
-- Applicants view show by role, level, class, guild, score and our own like/avoid marks (F266). Pure logic over three data shapes:
--   F052 chat post  (LFGChat.lua L.List entry: who, class, offer = {tank,heal,dps}, src = "guild" | channel)
--   F197 applicant  (LFGCards.lua C.Applicants record: from, cls, lvl, roles "THD" letters, score in tenths, guild)
--   F197 board row  (LFGCards.lua C.Sorted row: leader, delisted; no class/level/roles are read from the board there)
-- Rules: every filter applies to what is known and FAILS OPEN on an unreadable value (spec 7). Marks stay on this computer: a filter
-- result never carries a mark out, and John's tools return counts only. Board and applicant data are not read in chat lockdown
-- (F.Locked), our own chat list is. Saved per character (TorporSimCharDB.lfgFilter), never account-wide.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local F = {}
ns.LFGFilter = F

local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }
local CLASSSET = {}
for _, c in ipairs(CLASSES) do CLASSSET[c] = true end
F.CLASSES = CLASSES
local ROLES = { "tank", "heal", "dps" }
F.ROLES = ROLES
local LETTER = { T = "tank", H = "heal", D = "dps" }
local MARKS = { any = true, like = true } -- "like": only players I marked like

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function str(v) return type(v) == "string" and not secret(v) and v ~= "" and v or nil end
local function num(v) if type(v) ~= "number" or secret(v) or v ~= v or v < -1e9 or v > 1e9 then return nil end return v end

function F.Locked()
    local C = _G.C_ChatInfo
    local f = C and C.InChatMessagingLockdown
    if type(f) ~= "function" then return false end
    local ok, r = pcall(f)
    return ok and r == true
end

local function hideAvoidedDefault()
    local S = ns.Settings
    return not (S and S.Get and S.Get("hideAvoided") == false)
end

function F.Default() return { hideAvoided = hideAvoidedDefault(), marks = "any" } end

local function count(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end return n end
local function nonneg(v) v = num(v); return v and math.max(0, math.min(math.floor(v), 100000)) or 0 end

-- a clean copy: unknown keys dropped, level ends sane (min above max is lowered to max), all roles / all classes = no filter
function F.Normalize(f)
    f = type(f) == "table" and f or {}
    local o = F.Default()
    if f.hideAvoided ~= nil then o.hideAvoided = f.hideAvoided and true or false end
    if MARKS[f.marks] then o.marks = f.marks end
    o.guildOnly = f.guildOnly and true or nil
    o.hideDelisted = f.hideDelisted and true or nil
    local lo, hi = nonneg(f.minLevel), nonneg(f.maxLevel)
    if lo > 0 and hi > 0 and lo > hi then lo = hi end
    o.minLevel, o.maxLevel = lo, hi
    o.minScore = nonneg(f.minScore)
    local r = {}
    for _, k in ipairs(ROLES) do if type(f.roles) == "table" and f.roles[k] then r[k] = true end end
    if count(r) > 0 and count(r) < #ROLES then o.roles = r end
    local c = {}
    for k in pairs(type(f.classes) == "table" and f.classes or {}) do if CLASSSET[k] and f.classes[k] then c[k] = true end end
    if count(c) > 0 and count(c) < #CLASSES then o.classes = c end
    return o
end

-- how many filters differ from the defaults (the header warning)
function F.Active(f)
    f = F.Normalize(f)
    local d, n = F.Default(), 0
    if f.roles then n = n + 1 end
    if f.classes then n = n + 1 end
    if f.minLevel > 0 or f.maxLevel > 0 then n = n + 1 end
    if f.minScore > 0 then n = n + 1 end
    if f.guildOnly then n = n + 1 end
    if f.hideDelisted then n = n + 1 end
    if f.marks ~= "any" then n = n + 1 end
    if f.hideAvoided ~= d.hideAvoided then n = n + 1 end
    return n
end

---------------------------------------------------------------- adapters: one flat item per row, nil = unknown
-- { name, class, level, roles = {tank,heal,dps} | nil, score (tenths), guild, delisted, src = the source row }
function F.FromChat(e)
    e = type(e) == "table" and e or {}
    local roles
    if type(e.offer) == "table" and (e.offer.tank or e.offer.heal or e.offer.dps) then roles = { tank = e.offer.tank, heal = e.offer.heal, dps = e.offer.dps } end
    local who = str(e.who)
    local LC = ns.LFGCards -- a guildmate posting in the LFG channel is still a guildmate (src is only "guild" for guild chat)
    local guild = e.src == "guild" or (who and LC and LC.guildMember and LC.guildMember(who) == true) or false
    return { name = who, class = str(e.class), roles = roles, guild = guild, src = e }
end
function F.FromApplicant(r)
    r = type(r) == "table" and r or {}
    local roles
    local letters = str(r.roles)
    if letters then
        for ch in letters:gmatch(".") do if LETTER[ch] then roles = roles or {}; roles[LETTER[ch]] = true end end
    end
    local g = r.guild
    return { name = str(r.from), class = str(r.cls), level = num(r.lvl), roles = roles, score = num(r.score), guild = g == true, src = r }
end
-- board rows read only leader, age, members and delisted (class, level and roles of members are not read there)
function F.FromBoard(row)
    row = type(row) == "table" and row or {}
    return { name = str(row.leader), delisted = row.delisted == true, src = row }
end

---------------------------------------------------------------- the engine
local function mark(it)
    local PM = ns.PlayerMarks
    if not (PM and PM.Get and it.name) then return nil end
    local m = PM.Get(it.name)
    return m and m.k or nil
end

function F.Pass(it, f)
    f = f and F.Normalize(f) or F.Default()
    if f.roles and it.roles then
        local hit = false
        for k in pairs(f.roles) do if it.roles[k] then hit = true end end
        if not hit then return false end
    end
    if f.classes and it.class and not f.classes[it.class] then return false end
    if it.level then
        if f.minLevel > 0 and it.level < f.minLevel then return false end
        if f.maxLevel > 0 and it.level > f.maxLevel then return false end
    end
    if f.minScore > 0 and it.score and it.score < f.minScore then return false end
    if f.guildOnly and not it.guild then return false end
    if f.hideDelisted and it.delisted then return false end
    local m = mark(it)
    if f.hideAvoided and m == "avoid" then return false end
    if f.marks == "like" and m ~= "like" then return false end
    return true
end

-- filter, then the order of spec section 6 inside the result: guildmates, players I liked, everyone else, avoided last (stable)
function F.Apply(items, f)
    f = F.Normalize(f)
    local out = {}
    for i, it in ipairs(items or {}) do
        if F.Pass(it, f) then
            local m = mark(it)
            local w = it.guild and 1 or (m == "like" and 2) or (m == "avoid" and 4) or 3
            out[#out + 1] = { it = it, w = w, i = i }
        end
    end
    table.sort(out, function(a, b) if a.w ~= b.w then return a.w < b.w end return a.i < b.i end)
    for i, x in ipairs(out) do out[i] = x.it end
    return out
end

---------------------------------------------------------------- saved per character
local function sdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
function F.Get() return F.Normalize(sdb().lfgFilter) end
local KEYS = { roles = true, classes = true, minLevel = true, maxLevel = true, minScore = true, guildOnly = true, hideDelisted = true, hideAvoided = true, marks = true }
F.KEYS = KEYS
-- -> true | nil; an unknown key is refused
function F.Set(key, value)
    if not KEYS[key] then return nil end
    local cur = F.Get()
    cur[key] = value
    sdb().lfgFilter = F.Normalize(cur)
    if F.changed then pcall(F.changed) end
    return true
end
function F.Reset()
    sdb().lfgFilter = nil
    if F.changed then pcall(F.changed) end
end

---------------------------------------------------------------- the thin filter bar (folded into the Groups and Applicants views; no window)
local LEVELS, SCORES = { 0, 10, 20, 30, 40, 50, 60 }, { 0, 1000, 1500, 2000, 2500, 3000 } -- score in the card's tenths: GS 100 = 1000
local function cycle(list, cur)
    for i, v in ipairs(list) do if v == cur then return list[i % #list + 1] end end
    return list[1]
end
local function title(c) return c:sub(1, 1) .. c:sub(2):lower() end
-- parent: the view's frame; onChange(): the host redraws. -> bar frame (18 high, about 460 wide), bar.Refresh() repaints the labels
function F.Mount(parent, onChange)
    local T = ns.Theme
    if not (T and T.Button and _G.CreateFrame) then return nil end
    local bar = _G.CreateFrame("Frame", nil, parent)
    bar:SetHeight(18)
    local prev
    local btns = {}
    local function add(key, w, tip, fn)
        local b = T.Button(bar, key, w, function() fn(F.Get()); if onChange then onChange() end; bar.Refresh() end, false, 18)
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 3, 0) else b:SetPoint("LEFT", bar, "LEFT", 0, 0) end
        b.tip = tip
        prev = b
        btns[key] = b
        return b
    end
    local function toggleRole(r) return function(f) local t = {}; for k in pairs(f.roles or {}) do t[k] = true end; t[r] = not t[r] or nil; F.Set("roles", t) end end
    local rb = {
        add("Tank", 36, "Only players offering Tank (click again to clear). Players who did not say stay shown.", toggleRole("tank")),
        add("Heal", 36, "Only players offering Heal", toggleRole("heal")),
        add("DPS", 34, "Only players offering DPS", toggleRole("dps")),
    }
    local cls = add("Class", 76, "Only one class (click for the next). Players with no known class stay shown.", function(f)
        local cur = f.classes and next(f.classes)
        local nxt
        for i, c in ipairs(CLASSES) do if c == cur then nxt = CLASSES[i + 1] end end
        if not cur then nxt = CLASSES[1] end
        F.Set("classes", nxt and { [nxt] = true } or nil)
    end)
    local lv = add("Lv", 54, "Minimum level (click for the next step). Posts without a level stay shown.", function(f) F.Set("minLevel", cycle(LEVELS, f.minLevel)) end)
    local gs = add("GS", 62, "Minimum gear score of applicants who share one (click for the next step)", function(f) F.Set("minScore", cycle(SCORES, f.minScore)) end)
    local gd = add("Guild", 46, "Only guildmates", function(f) F.Set("guildOnly", not f.guildOnly or nil) end)
    local lk = add("Liked", 46, "Only players you marked Like (marks stay on this computer)", function(f) F.Set("marks", f.marks == "like" and "any" or "like") end)
    local av = add("Avoided", 58, "Show or hide players you marked Avoid (they sink to the bottom when shown)", function(f) F.Set("hideAvoided", not f.hideAvoided) end)
    add("Reset", 42, "Reset the filters", function() F.Reset() end)
    function bar.Refresh()
        local f = F.Get()
        local function on(b, t, yes) b:SetText(yes and ("|cffF0B938" .. t .. "|r") or t) end
        on(rb[1], "Tank", f.roles and f.roles.tank); on(rb[2], "Heal", f.roles and f.roles.heal); on(rb[3], "DPS", f.roles and f.roles.dps)
        local c = f.classes and next(f.classes)
        on(cls, c and title(c) or "Class", c)
        on(lv, f.minLevel > 0 and ("Lv " .. string.format("%.0f", f.minLevel) .. "+") or "Lv", f.minLevel > 0)
        on(gs, f.minScore > 0 and ("GS " .. string.format("%.0f", f.minScore / 10) .. "+") or "GS", f.minScore > 0)
        on(gd, "Guild", f.guildOnly); on(lk, "Liked", f.marks == "like")
        on(av, f.hideAvoided and "Avoided" or "+Avoided", not f.hideAvoided)
    end
    bar.Refresh()
    return bar
end

---------------------------------------------------------------- John's tools (F300): the filter itself and counts; never a name or a mark
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("lfg.filter", { kind = "read", desc = "The LFG filter in use (roles, level range, classes, guild only, minimum score, marks) and how many filters are on",
        returns = "{ active, roles, classes, minLevel, maxLevel, minScore, guildOnly, hideAvoided }",
        run = function()
            local f = F.Get()
            local r, c = {}, {}
            for k in pairs(f.roles or {}) do r[#r + 1] = k end
            for k in pairs(f.classes or {}) do c[#c + 1] = k end
            table.sort(r); table.sort(c)
            return { active = F.Active(f), roles = r, classes = c, minLevel = f.minLevel, maxLevel = f.maxLevel, minScore = f.minScore,
                guildOnly = f.guildOnly == true, hideAvoided = f.hideAvoided, marks = f.marks }
        end })
    TL.Register("lfg.filter_set", { kind = "action", desc = "Set one LFG filter: roles (tank,heal,dps), classes (MAGE,PRIEST), minLevel, maxLevel, minScore, guildOnly, hideAvoided, hideDelisted (true/false), marks (any or like). Empty value clears it.",
        args = { key = { type = "enum", values = { "roles", "classes", "minLevel", "maxLevel", "minScore", "guildOnly", "hideAvoided", "hideDelisted", "marks" } },
            value = { type = "string", max = 80 } }, returns = "{ active }",
        run = function(a)
            local k, v = a.key, a.value or ""
            if k == "roles" or k == "classes" then
                local t = {}
                for w in v:gmatch("[^,%s]+") do w = k == "roles" and w:lower() or w:upper(); if (k == "roles" and (w == "tank" or w == "heal" or w == "dps")) or (k == "classes" and CLASSSET[w]) then t[w] = true end end
                v = next(t) and t or nil
            elseif k == "minLevel" or k == "maxLevel" or k == "minScore" then
                v = v == "" and 0 or tonumber(v)
                if not v then error("not a number") end
            elseif k == "marks" then
                if not MARKS[v] then error("any or like") end
            else
                if v ~= "true" and v ~= "false" then error("true or false") end
                v = v == "true"
            end
            F.Set(k, v)
            return { active = F.Active(F.Get()) }
        end })
    TL.Register("lfg.filter_reset", { kind = "action", desc = "Reset the LFG filters to the defaults", returns = "{ active }",
        run = function() F.Reset(); return { active = F.Active(F.Get()) } end })
end
return F
