-- TorporSim: the journal's "Item sets" sub-nav (F229, spec naowh-journal-deltas.md D). Page model only; JournalView.lua draws it.
-- Built on shipped data and nothing invented: ns.ItemSets (id -> "name;piece ids"), ns.ItemData (slot + "Place - Boss" source text per piece),
-- the armory pack's bonuses when the guild data carries them, your own bags / bank / worn (ns.OwnedItems) and the journal wishlist stars.
-- Sets of raids that are not on Forever are left out. No combat log, no Blizzard frame is opened.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.JournalSets = S

-- raids not on WoW Forever (owner list, same set as tools/build-dungeon-floors.mjs): a set with a piece sourced there is not offered
S.EXCLUDED_RAIDS = { "molten core", "blackwing lair", "zul'gurub", "ruins of ahn'qiraj", "ahn'qiraj", "naxxramas" } -- excluded-raid filter
S.KIND_ORDER = { "dungeon", "raid", "pvp", "crafted", "quest", "other" }
S.KIND_NAME = { dungeon = "Dungeon", raid = "Raid", pvp = "PvP", crafted = "Crafted", quest = "Quest", other = "Other" }

local function lc(s) return tostring(s or ""):lower() end
local function excluded(src)
    local l = lc(src)
    for _, n in ipairs(S.EXCLUDED_RAIDS) do if l:find(n, 1, true) then return true end end
    return false
end

-- id -> { slot, src } from the item table (cached per table; the strings stay in ns.ItemData)
local idx, idxFor
local function items()
    local data = ns.ItemData
    if type(data) ~= "table" then return {} end
    if idx and idxFor == data then return idx end
    idx, idxFor = {}, data
    for _, line in ipairs(data) do
        local id, slot, src = line:match("^(%d+);([^;]*);~?%d+;[^;]*;[^;]*;[^;]*;([^;]*)")
        if id then
            id = tonumber(id)
            local e = idx[id]
            if e then e.all[#e.all + 1] = src else idx[id] = { slot = slot, src = src, all = { src } } end -- every line of a piece is a source
        end
    end
    return idx
end
local sets, setsFor
local function raw()
    local data = ns.ItemSets
    if type(data) ~= "table" then return {} end
    if sets and setsFor == data then return sets end
    sets, setsFor = {}, data
    for id, v in pairs(data) do
        local name, ids = tostring(v):match("^(.-);(.*)$")
        if name then
            local pcs = {}
            for x in ids:gmatch("%d+") do pcs[#pcs + 1] = tonumber(x) end
            sets[#sets + 1] = { id = id, name = name, ids = pcs }
        end
    end
    table.sort(sets, function(a, b) if a.name ~= b.name then return a.name < b.name end return a.id < b.id end)
    return sets
end

-- "Scholomance - Kirtonos (+2 more)" -> inst, boss, extra; "Quest: ..." / "PvP: ..." -> kind only
function S.Place(src)
    src = tostring(src or "")
    local inst, rest = src:match("^(.-) %- (.+)$")
    if inst and not inst:find(":", 1, true) then return { inst = inst, boss = (rest:gsub("%s*%(%+%d+ more%)$", "")), text = src } end
    local k = lc(src)
    local kind = k:find("^pvp") and "pvp" or k:find("^crafted") and "crafted" or (k:find("^quest") or k:find("^vendor") or k:find("^reputation")) and "quest" or nil
    return { kind = kind, text = src }
end
local function isRaid(inst)
    local J = ns.Journal
    return J and J.RaidSize and J.RaidSize(inst) and true or false
end
-- the set's kind: a raid or dungeon piece wins over its quest / crafted pieces; else the most common piece kind
local function kindOf(pieces)
    local n, inst = {}, nil
    for _, p in ipairs(pieces) do
        if p.inst then inst = inst or p.inst; if isRaid(p.inst) then return "raid" end
        elseif p.kind then n[p.kind] = (n[p.kind] or 0) + 1 end
    end
    if inst then return "dungeon" end
    local best, bn = "other", 0
    for _, k in ipairs({ "pvp", "crafted", "quest" }) do if (n[k] or 0) > bn then best, bn = k, n[k] end end
    return best
end

local function owned() return ns.OwnedItems and ns.OwnedItems() or {} end
local function favs(id) local J = ns.Journal; return J and J.IsFav and J.IsFav(id) or false end
local function icon(id) local CP = ns.Compat; local ok, t = pcall(CP and CP.ItemIcon or function() end, id); return ok and type(t) == "string" and t or (ok and type(t) == "number" and t) or nil end

local function build(r)
    local rec, own, pieces, anyX = items(), owned(), {}, false
    for _, id in ipairs(r.ids) do
        local it = rec[id]
        local pl = S.Place(it and it.src)
        for _, x in ipairs(it and it.all or {}) do if excluded(x) then anyX = true end end -- "A / B" texts: excluded() reads the whole text
        pieces[#pieces + 1] = { id = id, slot = it and it.slot or "", place = it and it.src ~= "" and it.src or nil, inst = pl.inst, boss = pl.boss,
            kind = pl.kind, owned = own[id] and true or false, fav = favs(id) }
    end
    if anyX then return nil end
    local have, wished = 0, 0
    for _, p in ipairs(pieces) do if p.owned then have = have + 1 end; if p.fav then wished = wished + 1 end end
    return { id = r.id, name = r.name, kind = kindOf(pieces), pieces = pieces, have = have, total = #pieces, wished = wished }
end

-- opts { q = name part, kind, started = at least one piece, wished = a wishlisted piece } -> rows { id, name, kind, have, total, wished, first }
function S.List(opts)
    opts = opts or {}
    local q, out = lc(opts.q), {}
    for _, r in ipairs(raw()) do
        if q == "" or lc(r.name):find(q, 1, true) then
            local s = build(r)
            if s and (not opts.kind or s.kind == opts.kind) and (not opts.started or s.have > 0) and (not opts.wished or s.wished > 0) then
                s.first = s.pieces[1] and s.pieces[1].id
                out[#out + 1] = s
            end
        end
    end
    return out
end
-- the kinds that have at least one set (no empty picks), in display order
function S.Kinds()
    local has, out = {}, {}
    for _, s in ipairs(S.List({})) do has[s.kind] = true end
    for _, k in ipairs(S.KIND_ORDER) do if has[k] then out[#out + 1] = k end end
    return out
end
-- bonuses from the armory pack (guild data) by set id: { { p, text, on } }; none shipped = none shown
local function bonusesOf(id, have)
    local A = ns.Armory
    local d = A and A.Data and A.Data()
    local out = {}
    for _, s in ipairs(d and d.sets or {}) do
        if s.id == id then
            for _, b in ipairs(s.b or {}) do out[#out + 1] = { p = b[1], text = b[2], on = have >= (tonumber(b[1]) or 99) } end
            break
        end
    end
    return out
end
function S.Detail(id)
    for _, r in ipairs(raw()) do
        if r.id == id then
            local s = build(r)
            if not s then return nil end
            for _, p in ipairs(s.pieces) do p.icon = icon(p.id) end
            s.bonuses = bonusesOf(id, s.have)
            return s
        end
    end
end
function S.ToggleFav(id) local J = ns.Journal; if J and J.ToggleFav then return J.ToggleFav(id) end end

---------------------------------------------------------------- John tools (F300): names and counts only, never piece ids
local function cut(s, n) s = tostring(s or ""); return #s > n and s:sub(1, n) or s end
if ns.Tools and ns.Tools.Register then
    ns.Tools.Register("sets.list", { kind = "read", desc = "Item sets in the journal: names with pieces owned / total (counts only)",
        returns = "{ n, sets = { { n = name, h = owned, t = total } } } (first 5)",
        args = { q = { type = "string", max = 30 }, kind = { type = "enum", values = S.KIND_ORDER } },
        run = function(a)
            local l, out = S.List({ q = a.q, kind = a.kind }), {}
            for i = 1, math.min(5, #l) do out[i] = { n = cut(l[i].name, 24), h = l[i].have, t = l[i].total } end
            return { n = #l, sets = out }
        end })
    ns.Tools.Register("sets.open", { kind = "action", desc = "Open the journal's Item sets page, on a set by name",
        args = { name = { type = "string", max = 40 } },
        run = function(a)
            local GD = ns.GD
            if not (GD and GD.state) then error("journal not loaded", 0) end
            local jv = GD.state.jv or { kind = "dungeon", tab = "bosses", chains = {} }
            GD.state.jv = jv
            jv.kind, jv.open = "sets", nil
            jv.sets = jv.sets or {}
            jv.sets.sel = nil
            if a.name then local l = S.List({ q = a.name }); jv.sets.sel = l[1] and l[1].id end
            if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "gdungeons") end
            if ns.JournalView and ns.JournalView.Refresh then pcall(ns.JournalView.Refresh, true) end
            return true
        end })
end
