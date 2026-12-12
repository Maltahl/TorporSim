-- TorporSim: collection tracker (F343). Mounts (C_MountJournal), companion pets (C_PetJournal), known recipes (the Professions.lua
-- cache, read from C_TradeSkillUI) and titles per character, each with a missing-source hint. Folded into the Characters page
-- (Chars.lua draws Collections.Lines in the detail; no window of its own), the character export (`collections`: counts only) and
-- John's read tools. No toys: C_ToyBox is absent on Forever. Every journal call under pcall; an absent API leaves its part out.
-- Missing lists are bounded (MISS_MAX per kind) and live only in TorporSimDB.chars[key].coll; they never go on the wire.
-- Hints: the client's own source text when it has one, else the Farms data (a mob that drops the item), else a generic line.
-- Built from the owner's inventory row and specs/PATTERNS.md only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Co = {}
ns.Collections = Co

Co.MISS_MAX, Co.SHOW_EACH, Co.HINT_MAX = 40, 4, 70
local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, f2, g, h, i, j, k, l, m = pcall(f, ...)
    if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(f2), NS(g), NS(h), NS(i), NS(j), NS(k), NS(l), NS(m) end end

local GENERIC = {
    mount = "Not collected yet: ask the guild or check a vendor or drop list",
    pet = "Not collected yet: look for it in the wild, at a vendor or as a drop",
    title = "Earned by an achievement, a rank or a quest",
    recipe = "Learn it from a trainer, a vendor or a drop",
}
-- journal text -> one clean line (no colour codes, no line breaks)
local function clean(s)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|n", " "):gsub("[%c]+", " "):gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    if s == "" then return nil end
    if #s > Co.HINT_MAX then s = s:sub(1, Co.HINT_MAX - 3) .. "..." end
    return s
end

-- kind: "mount" | "pet" | "title" | "recipe"; name; src = the client's source text
function Co.Hint(kind, name, src)
    local c = clean(src)
    if c then return c end
    local GD = ns.GD
    local d = GD and GD.Data and pc(GD.Data)
    local farms = type(d) == "table" and type(d.farms) == "table" and d.farms
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if farms and name and (kind == "mount" or kind == "pet") then
        for _, r in ipairs(farms) do
            for _, dr in ipairs(type(r[7]) == "table" and r[7] or {}) do
                if type(dr) == "table" and pc(info, dr[1]) == name then
                    return clean("Drops from " .. tostring(r[2]) .. " in " .. tostring(r[3]))
                end
            end
        end
    end
    return GENERIC[kind] or GENERIC.recipe
end

local function addMiss(t, kind, id, name, icon, src)
    if #t.miss < Co.MISS_MAX then t.miss[#t.miss + 1] = { id = id, name = tostring(name or "?"), icon = icon, hint = Co.Hint(kind, name, src) } end
end

local function mounts()
    local J = _G.C_MountJournal
    if type(J) ~= "table" then return nil end
    local ids = pc(J.GetMountIDs)
    if type(ids) ~= "table" then return nil end
    local t = { n = 0, total = 0, miss = {} }
    for _, id in ipairs(ids) do
        local name, spell, icon, _, _, _, _, _, _, hidden, have = pc(J.GetMountInfoByID, id)
        if name and not hidden then
            t.total = t.total + 1
            if have then t.n = t.n + 1
            else
                local _, _, src = pc(J.GetMountInfoExtraByID, id)
                addMiss(t, "mount", spell or id, name, icon, src)
            end
        end
    end
    return t
end

local function pets()
    local J = _G.C_PetJournal
    if type(J) ~= "table" then return nil end
    local num = pc(J.GetNumPets)
    num = tonumber(num)
    if not num then return nil end
    local t, seen = { n = 0, total = 0, miss = {} }, {}
    for i = 1, math.min(num, 3000) do
        local _, species, owned, _, _, _, _, name, icon, _, _, src = pc(J.GetPetInfoByIndex, i)
        if name and not seen[species or name] then
            seen[species or name] = true
            t.total = t.total + 1
            if owned then t.n = t.n + 1 else addMiss(t, "pet", species, name, icon, src) end
        end
    end
    return t
end

local function titles()
    local n = tonumber((pc(_G.GetNumTitles)))
    if not (n and n > 0 and type(_G.IsTitleKnown) == "function") then return nil end
    local t = { n = 0, total = 0, miss = {} }
    for i = 1, math.min(n, 400) do
        local raw = pc(_G.GetTitleName, i)
        if type(raw) == "string" and raw ~= "" then
            t.total = t.total + 1
            if pc(_G.IsTitleKnown, i) == 1 or pc(_G.IsTitleKnown, i) == true then t.n = t.n + 1
            else addMiss(t, "title", i, (raw:gsub("%s*%%s%s*", " "):gsub("^%s+", ""):gsub("%s+$", "")), nil, nil) end
        end
    end
    return t
end

-- known recipes: the Professions.lua cache of the open trade skill windows (C_TradeSkillUI); the total is not knowable, so no missing list
local function recipes()
    local P = ns.Professions
    local list = P and P.Export and pc(P.Export)
    if type(list) ~= "table" then return nil end
    local t = { n = 0, profs = 0 }
    for _, p in ipairs(list) do t.n = t.n + #(p.recipes or {}); t.profs = t.profs + 1 end
    return t
end

-- -> { at, mounts, pets, titles, recipes } (a part is nil when its API is absent)
function Co.Scan()
    return { at = tonumber((pc(_G.time))) or 0, mounts = mounts(), pets = pets(), titles = titles(), recipes = recipes() }
end

-- the character entry keeps its last scan (bounded: MISS_MAX per kind); a failed scan keeps the old one
function Co.Save(e)
    local s = Co.Scan()
    if not (s.mounts or s.pets or s.titles or s.recipes) then return e and e.coll or s end
    if type(e) == "table" then e.coll = s end
    return s
end

-- the export field: counts only (no names, no missing lists)
function Co.Export(e)
    local c = type(e) == "table" and e.coll or Co.Scan()
    local out
    for _, k in ipairs({ "mounts", "pets", "titles" }) do
        if type(c[k]) == "table" then out = out or {}; out[k] = { n = c[k].n, total = c[k].total } end
    end
    if type(c.recipes) == "table" then out = out or {}; out.recipes = { n = c.recipes.n } end
    return out
end

-- the Characters detail: label / "n / total" rows and the first few missing ones per kind with icon and hint
function Co.Lines(e)
    local c = type(e) == "table" and e.coll
    if type(c) ~= "table" then return { rows = nil, missing = {} } end
    local rows, miss = {}, {}
    local function row(label, t) rows[#rows + 1] = { label = L[label], text = t } end
    local function of(label, t) if t then row(label, t.n .. " / " .. t.total) end end
    of("Mounts", c.mounts); of("Companion pets", c.pets)
    if c.recipes then row("Recipes", string.format("%d in %d", c.recipes.n, c.recipes.profs or 0)) end
    of("Titles", c.titles)
    for _, k in ipairs({ { "mounts", "mount" }, { "pets", "pet" }, { "titles", "title" } }) do
        for i, m in ipairs(c[k[1]] and c[k[1]].miss or {}) do
            if i > Co.SHOW_EACH then break end
            miss[#miss + 1] = { kind = k[2], name = m.name, icon = m.icon, hint = m.hint }
        end
    end
    return { rows = #rows > 0 and rows or nil, missing = miss }
end

---------------------------------------------------------------- John tools (F300): read only
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("collections.summary", { kind = "read", desc = "How many mounts, companion pets and titles this character has, and the recipes it knows",
        returns = "{ mounts = 'n/total', pets, titles, recipes = n }",
        run = function()
            local c = Co.Scan()
            local function f(t) return t and (t.n .. "/" .. t.total) or nil end
            return { mounts = f(c.mounts), pets = f(c.pets), titles = f(c.titles), recipes = c.recipes and c.recipes.n or nil }
        end })
    Tools.Register("collections.missing", { kind = "read", desc = "A few mounts, pets or titles this character is missing, with where to get them",
        args = { kind = { type = "enum", values = { "mount", "pet", "title" }, req = true } }, returns = "{ { name, hint } x5 }",
        run = function(a)
            local c = Co.Scan()
            local t = c[a.kind .. "s"]
            local out = {}
            for i, m in ipairs(t and t.miss or {}) do if i <= 5 then out[i] = { name = m.name, hint = m.hint } end end
            return out
        end })
end
