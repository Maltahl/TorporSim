-- TorporSim: player marks (4.20 F266, spec lfg-ui-forever.md section 3). Like / avoid + a short note per player, the last 50 players
-- you grouped with, and a one-line chat warning when a player you marked avoid joins your group. The group finder (F316/F345) orders
-- its rows through PM.Order: like first, avoid last, avoid hidden while "hide avoided" is on (default).
-- Names (spec 4.5): "First Surname", chat links carry "First-Surname": one hyphen folds to a space; a first name alone is never a key.
-- PRIVACY: TorporSimDB.playerMarks stays on this computer: never in an export string, never sent or synced. John's tools see counts
-- and guildmates' names only; everyone else is "Non-guild <Class>", notes never. The page is Guild > Chat > "Players" (GuildChat.lua).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local PM = { NOTE_MAX = 100, RECENT_MAX = 50 }
ns.PlayerMarks = PM
local KINDS = { like = true, avoid = true }
local NS = ns.NoSecret or function(v) return v end
local function now() return (_G.time or os.time)() end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return NS(a), NS(b) end end

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.playerMarks) ~= "table" then d.playerMarks = {} end
    local m = d.playerMarks
    if type(m.marks) ~= "table" then m.marks = {} end
    if type(m.recent) ~= "table" then m.recent = {} end
    return m
end

-- "First-Surname" / " First Surname " / "First Surname-PvP" / UnitName's (first, surname) -> "First Surname"; nil for a secret,
-- a non-string or a first name alone. The shared ns.FullName (Export.lua) folds the hyphen and drops a ruleset/realm tail.
function PM.Key(name, surname)
    name, surname = NS(name), NS(surname)
    if type(name) ~= "string" then return nil end
    if ns.FullName then name = ns.FullName(name, surname) or "" end
    local k = name:gsub("^%s+", ""):gsub("%s+$", ""):gsub("%s+", " ")
    if not k:find(" ", 1, true) then k = k:gsub("^([^%-]+)%-([^%-]+)$", "%1 %2") end
    if not k:find("^%S+ %S+$") or #k > 77 then return nil end
    return k
end

function PM.Get(name) local k = PM.Key(name); return k and db().marks[k] or nil end

-- kind "like" | "avoid" | nil (clear). A nil note keeps the old one. -> true | nil
function PM.Set(name, kind, note, class)
    local k = PM.Key(name)
    if not k or (kind ~= nil and not KINDS[kind]) then return nil end
    local marks = db().marks
    if kind == nil then marks[k] = nil
    else
        local m = marks[k] or {}
        m.k, m.t = kind, now()
        if type(note) == "string" then m.note = note:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[|\r\n]", " "):sub(1, PM.NOTE_MAX) end
        if type(NS(class)) == "string" then m.c = class end
        marks[k] = m
    end
    if PM.changed then PM.changed() end
    return true
end

-- 4.21 P4.3: auto-tracked history. Grouped() and Whispered() stamp the time and count the event; Set() and Star()
-- never wipe them, so the Players page can show "grouped 3x, whispered 1x" beside like/avoid and the stars.
function PM.Grouped(name)
    local k = PM.Key(name)
    if not k then return nil end
    local marks = db().marks
    local m = marks[k] or {}
    m.g, m.gn = now(), (m.gn or 0) + 1
    marks[k] = m
    if PM.changed then PM.changed() end
    return true
end
function PM.Whispered(name)
    local k = PM.Key(name)
    if not k then return nil end
    local marks = db().marks
    local m = marks[k] or {}
    m.w, m.wn = now(), (m.wn or 0) + 1
    marks[k] = m
    if PM.changed then PM.changed() end
    return true
end
-- 0-3 stars; 0 clears, anything above 3 clamps. The mark kind and note are untouched.
function PM.Star(name, n)
    local k = PM.Key(name)
    if not k then return nil end
    n = math.floor(tonumber(n) or 0)
    if n < 0 then n = 0 elseif n > 3 then n = 3 end
    local marks = db().marks
    local m = marks[k]
    if n == 0 then
        if m then m.s = nil end
    else
        m = m or {}; m.s = n; marks[k] = m
    end
    if PM.changed then PM.changed() end
    return true
end

function PM.Recent() return db().recent end

-- the Players page: { n, c, t (last grouped), m (mark) }: the recent list newest first, then other marked players by name
function PM.Rows()
    local d, out, had = db(), {}, {}
    for _, r in ipairs(d.recent) do had[r.n] = true; out[#out + 1] = { n = r.n, c = r.c, t = r.t, m = d.marks[r.n] } end
    local rest = {}
    for k, m in pairs(d.marks) do if not had[k] then rest[#rest + 1] = { n = k, c = m.c, m = m } end end
    table.sort(rest, function(a, b) return a.n < b.n end)
    for _, r in ipairs(rest) do out[#out + 1] = r end
    return out
end

-- the order for LFG rows: like first, then unmarked, then avoid (dropped while "hide avoided" is on); stable otherwise
function PM.Order(list, nameOf)
    local S = ns.Settings
    local hide = not (S and S.Get and S.Get("hideAvoided") == false)
    local rank, out = { like = 1, avoid = 3 }, {}
    for i, r in ipairs(list) do
        local m = PM.Get(nameOf(r))
        local w = m and rank[m.k] or 2
        if not (hide and w == 3) then out[#out + 1] = { r = r, w = w, i = i } end
    end
    table.sort(out, function(a, b) if a.w ~= b.w then return a.w < b.w end return a.i < b.i end)
    for i, x in ipairs(out) do out[i] = x.r end
    return out
end

-- the group now: { { n = key, c = classFile } } without yourself
function PM.Group()
    local raid = pc(_G.IsInRaid)
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    local me = PM.Key(pc(_G.UnitName, "player"))
    local out = {}
    for i = 1, raid and n or math.max(0, n - 1) do
        local u = (raid and "raid" or "party") .. i
        local k = PM.Key(pc(_G.UnitName, u)) -- Forever: first name, surname
        if k and k ~= me then out[#out + 1] = { n = k, c = select(2, pc(_G.UnitClass, u)) } end
    end
    return out
end

local inGroup = {} -- keys seen in the group since they last joined (the warning fires once per join)
function PM.OnRoster()
    local d, seen = db(), {}
    local g = PM.Group()
    for i = #g, 1, -1 do -- backwards: party1 ends up on top of the recent list
        local p = g[i]
        seen[p.n] = true
        local r = d.recent
        for i = #r, 1, -1 do if r[i].n == p.n then table.remove(r, i) end end
        table.insert(r, 1, { n = p.n, c = p.c, t = now() })
        while #r > PM.RECENT_MAX do table.remove(r) end
        local m = d.marks[p.n]
        if not inGroup[p.n] and m and m.k == "avoid" then
            print("|cffF0B938TorporSim:|r |cffff6060" .. p.n .. " joined your group - you marked them Avoid" .. ((m.note and m.note ~= "") and (": " .. m.note) or "") .. "|r")
        end
    end
    inGroup = seen
    if PM.changed then PM.changed() end
end

local ef = _G.CreateFrame and _G.CreateFrame("Frame")
if ef then
    pcall(ef.RegisterEvent, ef, "GROUP_ROSTER_UPDATE")
    ef:SetScript("OnEvent", (ns.Guard or function(_, f) return f end)("playermarks", function() PM.OnRoster() end))
end

---------------------------------------------------------------- John's tools (F300): counts, guildmates by name, nobody else by name, no notes
local function who(k, class)
    local C = ns.Comm
    if C and C.InGuild and C.InGuild(k) then return k end
    return "Non-guild " .. (type(class) == "string" and (class:sub(1, 1):upper() .. class:sub(2):lower()) or "player")
end
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("lfg.marks", { kind = "read", desc = "How many players you marked like / avoid, and the newest few (guildmates by name)",
        returns = "{ like, avoid, newest = { { w = who, k = like|avoid } } }",
        run = function()
            local all, like, avoid = {}, 0, 0
            for k, m in pairs(db().marks) do
                if m.k == "like" then like = like + 1 else avoid = avoid + 1 end
                all[#all + 1] = { k = k, m = m }
            end
            table.sort(all, function(a, b) return (a.m.t or 0) > (b.m.t or 0) end)
            local newest = {}
            for i = 1, math.min(3, #all) do newest[i] = { w = who(all[i].k, all[i].m.c), k = all[i].m.k } end
            return { like = like, avoid = avoid, newest = newest }
        end })
    Tools.Register("lfg.group_marks", { kind = "read", desc = "Marked players in your group now (guildmates by name)",
        returns = "{ like, avoid, marked = { { w = who, k = like|avoid } } }",
        run = function()
            local out = { like = 0, avoid = 0, marked = {} }
            for _, p in ipairs(PM.Group()) do
                local m = db().marks[p.n]
                if m then
                    out[m.k] = out[m.k] + 1
                    if #out.marked < 4 then out.marked[#out.marked + 1] = { w = who(p.n, p.c or m.c), k = m.k } end
                end
            end
            return out
        end })
    Tools.Register("lfg.mark_player", { kind = "action", desc = "Mark a player (First Surname) like or avoid, or clear the mark",
        args = { name = { type = "string", req = true, max = 77 }, mark = { type = "enum", req = true, values = { "like", "avoid", "clear" } } },
        run = function(a)
            if not PM.Set(a.name, a.mark ~= "clear" and a.mark or nil) then error("needs First Surname", 0) end
            return true
        end })
end
return PM
