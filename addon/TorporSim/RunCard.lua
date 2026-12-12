-- TorporSim: run history, trophies, appearance cache, party text and the one-time import of Podium data. Needs toc lines after
-- Awards.lua (Tracker.lua calls ns.RunCard lazily). Storage (shape shared with the guild site):
--   TorporSimDB.chars["Name-Realm"].runs     = { {id, inst, title, when, dur, bosses, deaths, flawless, src, slots = {...}} } newest last, 200 max
--   TorporSimDB.chars["Name-Realm"].trophies = { {id, name, when, inst, title, stat} }
--   TorporSimDB.looks[name] = {race, sex}
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local RC = {}
ns.RunCard = RC
local CAP = 200

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function db() _G.TorporSimDB = _G.TorporSimDB or {}; return _G.TorporSimDB end
local function key() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function me()
    local d = db()
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = key()
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    return d.chars[k]
end
local function list(e, f) if type(e[f]) ~= "table" then e[f] = {} end return e[f] end

-- the card toggle: Settings key "runCard" (on when Settings is not loaded)
function RC.Enabled()
    local S = ns.Settings
    local v = S and S.Get and S.Get("runCard")
    return v ~= false
end

---------------------------------------------------------------- appearance cache (members who left still get their race/sex)
function RC.Look(name, unit)
    local d = db()
    if type(d.looks) ~= "table" then d.looks = {} end
    if unit then
        local race = select(2, pc(_G.UnitRace, unit))
        local sex = pc(_G.UnitSex, unit)
        if type(race) == "string" then d.looks[name] = { race = race, sex = tonumber(sex) } end
    end
    return d.looks[name]
end

---------------------------------------------------------------- store a finished run
local function slotsOf(rec)
    local out = {}
    for _, a in ipairs(rec.awards or {}) do
        local look = RC.Look(a.who, a.unit) or {}
        -- F052 "Run again": the full First Surname of a member (UnitName gives the first name only), kept with this character's own run history
        local full = a.unit and not a.me and ns.UnitFullName and ns.UnitFullName(a.unit) or nil
        out[#out + 1] = { name = a.who, full = full, class = a.class, race = look.race, sex = look.sex, me = a.me or nil, guild = a.guild and true or false,
            award = { id = a.id, name = a.name, desc = a.desc, tier = ns.Awards.Tier(a.id) }, stat = a.stat }
    end
    return out
end

-- podium lists with a guild flag per name (TorporSync names only guild members; the rest go up as "Non-guild <Class>")
local function pods(rec)
    local g = {}
    for _, m in ipairs(rec.members or {}) do if m.guild then g[m.name] = true end end
    local function top(l)
        if type(l) ~= "table" then return nil end
        local o = {}
        for i = 1, math.min(3, #l) do local x = l[i]; o[i] = { name = x.name, class = x.class, v = x.v, guild = g[x.name] or false } end
        return #o > 0 and o or nil
    end
    local pod = {}
    for k, l in pairs(type(rec.podium) == "table" and rec.podium or {}) do pod[k] = top(l) end
    local bp = {}
    for i, p in ipairs(type(rec.bossPods) == "table" and rec.bossPods or {}) do
        if i > 40 then break end
        bp[#bp + 1] = { boss = p.boss, dmg = top(p.dmg), heal = top(p.heal) }
    end
    return next(pod) and pod or nil, #bp > 0 and bp or nil
end

function RC.Entry(rec)
    local deaths = 0
    for _, m in ipairs(rec.members or {}) do deaths = deaths + (m.deaths or 0) end
    local pod, bp = pods(rec)
    local when = rec.when or 0
    return { id = tostring(rec.inst or rec.zone or 0) .. "-" .. when, inst = rec.inst or rec.zone, title = rec.name, when = when, dur = rec.secs or 0,
        bosses = rec.dead or 0, total = rec.total, deaths = deaths, flawless = deaths == 0 and (rec.dead or 0) > 0 and rec.dead == rec.total, src = "ts", slots = slotsOf(rec),
        start = rec.start, partial = rec.partial or nil, splits = rec.splits, wipes = rec.wipes or 0, tier = rec.tier, par = rec.par,
        raid = rec.raid or nil, size = rec.size, guild = rec.guild or nil, podium = pod, bossPods = bp, cds = rec.cds }
end

local function put(e, entry)
    local runs = list(e, "runs")
    for i, r in ipairs(runs) do if r.id == entry.id then runs[i] = entry; return end end
    runs[#runs + 1] = entry
    while #runs > CAP do table.remove(runs, 1) end
end

function RC.Store(rec)
    if type(rec) ~= "table" or not rec.when then return nil end
    local e, entry = me(), RC.Entry(rec)
    put(e, entry)
    local tr = list(e, "trophies")
    for i = #tr, 1, -1 do if tr[i].when == entry.when and not tr[i].src then table.remove(tr, i) end end -- a run stored again (numbers re-read) replaces its trophies
    for _, s in ipairs(entry.slots) do
        if s.me and s.stat then -- only real, measured awards of yours become trophies (fillers carry no stat)
            local id = s.award.id .. "-" .. entry.when
            local dup
            for _, t in ipairs(tr) do if t.key == id then dup = true end end
            if not dup then tr[#tr + 1] = { id = s.award.id, name = s.award.name, when = entry.when, inst = entry.inst, title = entry.title, stat = s.stat, key = id } end
        end
    end
    return entry
end

---------------------------------------------------------------- text
-- one party/chat line (255 bytes): "TorporSim awards: Top Dog: You, Lucky Hands: Ann"
function RC.PartyText(rec)
    local head = string.format(L["TorporSim awards, %s:"], rec.name or "?")
    local t = ns.Awards and ns.Awards.Text(rec, 255 - #head - 1) or ""
    return t == "" and head or head .. " " .. t
end

function RC.Send(rec)
    if not rec or not _G.SendChatMessage then return false end
    if not pc(_G.IsInGroup) then print(L["TorporSim: you are not in a group"]); return false end
    return pcall(_G.SendChatMessage, RC.PartyText(rec), pc(_G.IsInRaid) and "RAID" or "PARTY")
end

function RC.TrophyLines()
    local out = {}
    for i = #list(me(), "trophies"), 1, -1 do
        local t = me().trophies[i]
        out[#out + 1] = string.format("%s - %s%s%s", t.name or t.id, t.title or "?", t.stat and (" (" .. t.stat .. ")") or "", t.when and (" " .. (_G.date or os.date)("%Y-%m-%d", t.when)) or "")
    end
    return out
end

---------------------------------------------------------------- trophy shelf (icons standing on Media/shelf.tga)
local MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
RC.SHELF_COLS = 6
-- n trophies -> rows of {first, last} indexes, `cols` per shelf (the last shelf may be short)
function RC.ShelfRows(n, cols)
    cols = cols or RC.SHELF_COLS
    local out = {}
    for first = 1, n, cols do out[#out + 1] = { first, math.min(n, first + cols - 1) } end
    return out
end
-- (row, col) 1-based of the i-th trophy
function RC.ShelfCell(i, cols) cols = cols or RC.SHELF_COLS; return math.floor((i - 1) / cols) + 1, (i - 1) % cols + 1 end
-- newest first: { icon = texture path, tip = {name, desc, dungeon, date} }; the award's own art, else the medal of its tier
function RC.ShelfItems()
    local out, A = {}, ns.Awards
    for i = #list(me(), "trophies"), 1, -1 do
        local t = me().trophies[i]
        local icon = A and A.Icon and A.Icon(t.id)
        if not icon then icon = MEDIA .. "medal_" .. ((A and A.Tier and A.Tier(t.id)) or "bronze") .. ".tga" end
        local desc
        for _, c in ipairs(A and A.CATALOGUE or {}) do if c.id == t.id then desc = c.desc end end
        out[#out + 1] = { icon = icon, tip = { t.name or t.id, desc, (t.title or "?") .. (t.stat and (" (" .. t.stat .. ")") or ""), t.when and (_G.date or os.date)("%Y-%m-%d", t.when) or nil } }
    end
    return out
end

-- the shelf as drawn: earned trophies, then up to 2 "next to earn" hints, then empty slots to the end of the last row; all unearned slots use trophy_empty
function RC.Shelf()
    local items, A = RC.ShelfItems(), ns.Awards
    local have, ghost = {}, MEDIA .. "trophy_empty.tga"
    for _, t in ipairs(list(me(), "trophies")) do have[t.id] = true end
    local hints = 0
    for _, c in ipairs(A and A.CATALOGUE or {}) do
        if hints < 2 and not have[c.id] and not tostring(c.id):find("^afk_") then
            hints = hints + 1; items[#items + 1] = { icon = ghost, empty = true, tip = { L["Next to earn"] .. ": " .. c.name, c.desc } }
        end
    end
    while #items % RC.SHELF_COLS ~= 0 do items[#items + 1] = { icon = ghost, empty = true, tip = { L["Empty slot"] } } end
    return items
end

local shelves = setmetatable({}, { __mode = "k" }) -- list row -> its shelf frame
function RC.HideShelf(row) if shelves[row] then shelves[row]:Hide() end end
-- draw shelf row d ({items = {...}}) on list row `row`: the shelf art behind, one icon per item; false when textures fail (the text stays)
function RC.BindShelf(row, d)
    local s = shelves[row]
    if not s then
        local ok
        ok, s = pcall(function()
            local s = _G.CreateFrame("Frame", nil, row)
            s:SetAllPoints()
            s.bg = s:CreateTexture(nil, "BACKGROUND"); s.bg:SetAllPoints(); s.bg:SetTexture(MEDIA .. "shelf.tga")
            s.b = {}
            return s
        end)
        if not ok then return false end
        shelves[row] = s
    end
    s:Show()
    for i = 1, math.max(#d.items, #s.b) do
        local it, b = d.items[i], s.b[i]
        if it and not b then
            b = _G.CreateFrame("Frame", nil, s)
            b:SetSize(20, 20); b:EnableMouse(true)
            b.t = b:CreateTexture(nil, "ARTWORK"); b.t:SetAllPoints()
            b:SetScript("OnEnter", function(self)
                local G = _G.GameTooltip
                if G and self.tip then
                    G:SetOwner(self, "ANCHOR_RIGHT")
                    for k, l in ipairs(self.tip) do if l and l ~= "" then if k == 1 then G:AddLine(l, 1, 0.82, 0, true) else G:AddLine(l, 0.8, 0.8, 0.8, true) end end end
                    G:Show()
                end
            end)
            b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
            s.b[i] = b
        end
        if b then
            if it then b.t:SetTexture(it.icon); b.tip = it.tip; b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", s, "BOTTOMLEFT", 24 + (i - 1) * 48, 4); b:Show() else b:Hide() end
        end
    end
    return true
end

-- the player's own fastest qualifying clear per dungeon (not partial; every par boss down, any kill when there is no par), fastest first.
-- Own runs only: no names, nothing from other players
function RC.Best(n)
    local best, order = {}, {}
    for _, r in ipairs(list(me(), "runs")) do
        local need = r.par and r.par.bosses or 1
        if not r.partial and (r.bosses or 0) >= need and (r.bosses or 0) > 0 and r.inst then
            local o = best[r.inst]
            if not o then order[#order + 1] = r.inst end
            if not o or (r.dur or 0) < (o.dur or 0) then best[r.inst] = r end
        end
    end
    local out = {}
    for _, k in ipairs(order) do out[#out + 1] = best[k] end
    table.sort(out, function(x, y) return (x.dur or 0) < (y.dur or 0) end)
    while #out > (n or 5) do table.remove(out) end
    return out
end

-- F097: the player's own runs of the week (Monday 00:00 UTC to the next Monday): counts only, no names. now = unix seconds (default time())
function RC.Week(now)
    now = now or (time and time() or 0)
    local day = math.floor(now / 86400)
    local mon = (day - ((day + 3) % 7)) * 86400 -- 1970-01-01 was a Thursday, so (day + 3) % 7 is 0 on Mondays
    local out = { runs = 0, flawless = 0, minutes = 0 }
    local secs = 0
    for _, r in ipairs(list(me(), "runs")) do
        if (r.when or 0) >= mon and (r.when or 0) < mon + 7 * 86400 then
            out.runs = out.runs + 1; secs = secs + (r.dur or 0)
            if r.flawless then out.flawless = out.flawless + 1 end
        end
    end
    out.minutes = math.floor(secs / 60 + 0.5)
    return out
end

function RC.RunLines(n)
    local runs, out = list(me(), "runs"), {}
    for i = #runs, math.max(1, #runs - (n or 10) + 1), -1 do
        local r = runs[i]
        out[#out + 1] = string.format("%d. %s%s  %d bosses  %d:%02d  %d deaths%s%s%s", #runs - i + 1, r.raid and string.format(L["[Raid %d] "], r.size or 0) or "", r.title or "?", r.bosses or 0, math.floor((r.dur or 0) / 60), (r.dur or 0) % 60, r.deaths or 0,
            (r.wipes or 0) > 0 and string.format(L["  %d wipes"], r.wipes) or "", r.flawless and "  flawless" or "", r.guild and ("  " .. L["guild run"]) or "")
    end
    return out
end

-- F102: raid runs in History. Newest first; { entry, ... } (raid = true runs only)
function RC.RaidRuns(n)
    local runs, out = list(me(), "runs"), {}
    for i = #runs, 1, -1 do
        if runs[i].raid then out[#out + 1] = runs[i]; if #out >= (n or 20) then break end end
    end
    return out
end

local FIELDS = { { "dmg", "Damage" }, { "heal", "Healing" }, { "taken", "Taken" }, { "int", "Interrupts" }, { "disp", "Dispels" } }
local function classWord(c) c = tostring(c or "player"):lower(); return (c:gsub("^%l", string.upper)) end
-- the name to show or send: only entries flagged guild = true keep their name; the rest (and old entries without a flag) are "Non-guild <Class>"
local function who(x) return x.guild == true and tostring(x.name or "?") or ("Non-guild " .. classWord(x.class)) end
local function shortv(v) return ns.Awards and ns.Awards.Short and ns.Awards.Short(v) or string.format("%.0f", tonumber(v) or 0) end

-- a run's top 3 per field as structured rows: { { field, label, top = { { who, v } } } }, outsiders anonymous
function RC.PodiumRows(r)
    local out = {}
    for _, f in ipairs(FIELDS) do
        local l = type(r) == "table" and type(r.podium) == "table" and r.podium[f[1]]
        if type(l) == "table" and #l > 0 then
            local top = {}
            for i = 1, math.min(3, #l) do top[i] = { who = who(l[i]), v = l[i].v } end
            out[#out + 1] = { field = f[1], label = L[f[2]], top = top }
        end
    end
    return out
end

-- one text line per field: "Damage: 1. Ann 52K, 2. Non-guild Rogue 41K, 3. Bob 30K"
function RC.PodiumLines(r)
    local out = {}
    for _, row in ipairs(RC.PodiumRows(r)) do
        local parts = {}
        for i, x in ipairs(row.top) do parts[i] = string.format("%.0f. %s %s", i, x.who, shortv(x.v)) end
        out[#out + 1] = row.label .. ": " .. table.concat(parts, ", ")
    end
    return out
end

local function raidLine(r)
    return string.format(L["[Raid %.0f] "], r.size or 0) .. (r.title or "?") .. string.format("  %.0f/%.0f bosses  %.0f:%02.0f", r.bosses or 0, r.total or r.bosses or 0, math.floor((r.dur or 0) / 60), (r.dur or 0) % 60)
        .. ((r.wipes or 0) > 0 and string.format(L["  %.0f wipes"], r.wipes) or "") .. (r.guild and ("  " .. L["guild run"]) or "")
end
function RC.RaidRows(n)
    local out = {}
    for _, r in ipairs(RC.RaidRuns(n)) do
        out[#out + 1] = raidLine(r)
        for _, l in ipairs(RC.PodiumLines(r)) do out[#out + 1] = "   " .. l end
    end
    return out
end

-- for the main window's dungeon page (no window of our own): { {title, rows = {text...}}, ... }
function RC.Sections() return { { key = "trophies", title = L["Trophies"], shelf = RC.Shelf(), rows = RC.TrophyLines(), empty = L["No trophies yet"] }, { key = "runs", title = L["Run history"], rows = RC.RunLines(20), empty = L["No runs yet"] }, { key = "raids", title = L["Raid runs"], rows = RC.RaidRows(8), empty = L["No raid runs yet"] } } end

---------------------------------------------------------------- one-time import of the owner's Podium data (needs Podium loaded once)
local function secs(sub)
    local h, m, s = tostring(sub or ""):match("(%d+):(%d+):(%d+)")
    if h then return h * 3600 + m * 60 + s end
    m, s = tostring(sub or ""):match("(%d+):(%d+)")
    return m and (m * 60 + s) or 0
end

function RC.ImportPodium(P)
    P = P or _G.PodiumCharDB
    local e = me()
    if type(P) ~= "table" or e.podiumImported then return 0 end
    local n = 0
    for _, h in ipairs(type(P.history) == "table" and P.history or {}) do
        if type(h) == "table" and h.when then
            local inst = tonumber(tostring(h.inst or ""):match("^(%d+)"))
            local sub = tostring(h.sub or "")
            local slots = {}
            for _, s in ipairs(type(h.slots) == "table" and h.slots or {}) do
                local aw = type(s.award) == "table" and s.award or {}
                local look = RC.Look(s.name) or {}
                slots[#slots + 1] = { name = s.name, class = s.class, race = look.race, sex = look.sex, me = s.me or nil, award = { id = (tostring(aw.id or ""):lower():gsub("[^a-z0-9_]", "")), name = aw.name }, stat = s.stat }
            end
            put(e, { id = tostring(inst or 0) .. "-" .. h.when, inst = inst, title = h.title, when = h.when, dur = secs(sub), bosses = tonumber(sub:match("(%d+) boss")) or 0,
                deaths = tonumber(sub:match("(%d+) death")) or 0, flawless = tostring(h.banner or ""):upper():find("FLAWLESS", 1, true) and true or false, src = "podium", slots = slots })
            n = n + 1
        end
    end
    local tr = list(e, "trophies")
    for _, t in ipairs(type(P.trophies) == "table" and P.trophies or {}) do
        if type(t) == "table" and t.id then tr[#tr + 1] = { id = tostring(t.id):lower(), name = t.name, when = t.when, inst = tonumber(tostring(t.inst or ""):match("^(%d+)")), title = t.place, stat = t.stat, key = t.id .. "-" .. tostring(t.when), src = "podium" }; n = n + 1 end
    end
    e.podiumImported = true
    return n
end

---------------------------------------------------------------- commands
function RC.Command(r, rec)
    local a, b = tostring(r or ""):match("^%s*(%S*)%s*(.-)%s*$")
    if a == "send" then RC.Send(rec or (ns.Tracker and ns.Tracker.CardRec and ns.Tracker.CardRec()))
    elseif a == "import" then print(string.format(L["TorporSim: %d Podium entries imported"], RC.ImportPodium())) end
end

-- /tsim trophies | runs | raids: the main window's Dungeons page, that section first
function RC.Open(sec)
    if ns.GD then ns.GD.state = ns.GD.state or {}; ns.GD.state.sec = sec end
    if ns.UI and ns.UI.Open then ns.UI.Open("gdungeons") else print(L["Not loaded"]) end
end

if _G.CreateFrame then
    local ev = _G.CreateFrame("Frame")
    ev:RegisterEvent("PLAYER_LOGIN")
    ev:SetScript("OnEvent", function() pcall(RC.ImportPodium) end)
end
