-- TorporSim: Group Finder role rules (F411, clean-room spec lfg-group-finder.md section 5). PURE: no frames, no saved data, no
-- events. Everything is passed in (a candidate table, a context with the dungeon rows) or read through an injected `api`.
--   candidate p = { class = "PALADIN", tree = "Protection" | tree index, taunt = bool, claims = bool }  (all optional)
--     taunt:  knows a taunt spell (RR.HasTaunt, read in game from the spellbook; never a class list)
--     claims: the player shared that they tank (F197 card); a whisper alone never sets it
--   ctx = { dungeons = guild-data rows { n =, lv = "lo-hi", r = raid flag }, dungeon = name, anchors = { tank =, heal = } (optional) }
-- Tank rank: 1 dedicated, 2 taunt, 3 can tank here (or "tank" for a stranger in an open dungeon), 4 "tank?".
-- Heal rank: 1 healer, 2 offheal, 3 "heal?". A "?" tag never fills a slot on its own. Nobody is hidden.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local RR = {}
ns.RoleRules = RR

RR.TANK_SLOT_MAX, RR.HEAL_SLOT_MAX = 3, 2
-- the two cutoffs are data: dungeon names (any alias) matched in the dungeon order, default per the owner; a Settings choice may replace them
RR.ANCHORS = {
    tank = { "sunken temple", "temple of atal'hakkar" },
    heal = { "scarlet monastery - cathedral", "scarlet monastery: cathedral", "scarlet monastery cathedral", "cathedral" },
}
-- tree tags by class token (our talent data's tree names, TalentData.lua); not named "taunt": taunts come from the spellbook
RR.TREES = {
    WARRIOR = { Arms = "damage", Fury = "damage", Protection = "tank" },
    PALADIN = { Holy = "heal", Protection = "tank", Retribution = "damage" },
    HUNTER = { ["Beast Mastery"] = "damage", Marksmanship = "damage", Survival = "damage" },
    ROGUE = { Assassination = "damage", Combat = "damage", Subtlety = "damage" },
    PRIEST = { Discipline = "heal", Holy = "heal", Shadow = "damage" },
    SHAMAN = { Elemental = "damage", Enhancement = "damage", Restoration = "heal" },
    MAGE = { Arcane = "damage", Fire = "damage", Frost = "damage" },
    WARLOCK = { Affliction = "damage", Demonology = "damage", Destruction = "damage" },
    DRUID = { Balance = "damage", Feral = "tank", Restoration = "heal" },
}
RR.TREE_ORDER = {
    WARRIOR = { "Arms", "Fury", "Protection" }, PALADIN = { "Holy", "Protection", "Retribution" },
    HUNTER = { "Beast Mastery", "Marksmanship", "Survival" }, ROGUE = { "Assassination", "Combat", "Subtlety" },
    PRIEST = { "Discipline", "Holy", "Shadow" }, SHAMAN = { "Elemental", "Enhancement", "Restoration" },
    MAGE = { "Arcane", "Fire", "Frost" }, WARLOCK = { "Affliction", "Demonology", "Destruction" },
    DRUID = { "Balance", "Feral", "Restoration" },
}
-- "can tank low" (owner): they may tank the open dungeons without a taunt; a class with a healing tree can offheal
RR.CAN_TANK_LOW = { WARRIOR = true, PALADIN = true, DRUID = true, SHAMAN = true }
RR.HEAL_CLASSES = { PRIEST = true, DRUID = true, SHAMAN = true, PALADIN = true }

local function lc(s) return tostring(s or ""):lower() end
local function norm(s) return (lc(s):gsub("^the ", ""):gsub("%s+", " ")) end
RR.Norm = norm
local function range(lv)
    local lo = tonumber(tostring(lv or ""):match("^(%d+)")) or 0
    local hi = tonumber(tostring(lv or ""):match("(%d+)%s*$")) or lo
    return lo, hi
end

-- dungeons by suggested minimum level, then maximum, then name; raids are not part of the order
function RR.Order(dungeons)
    local out = {}
    for _, d in ipairs(dungeons or {}) do
        if type(d) == "table" and d.n and not d.r then
            local lo, hi = range(d.lv)
            out[#out + 1] = { n = d.n, lo = lo, hi = hi }
        end
    end
    table.sort(out, function(a, b)
        if a.lo ~= b.lo then return a.lo < b.lo end
        if a.hi ~= b.hi then return a.hi < b.hi end
        return a.n < b.n
    end)
    return out
end

local function matches(name, aliases)
    local k = norm(name)
    for _, a in ipairs(aliases) do if k == a or k == norm(a) then return true end end
end
local function indexOf(order, aliases)
    for i, d in ipairs(order) do if matches(d.n, aliases) then return i end end
end
-- a user name for an anchor (Settings choice) is one alias
local function anchorAliases(role, anchors)
    local a = anchors and anchors[role]
    if type(a) == "string" and a ~= "" then return { norm(a) } end
    return RR.ANCHORS[role] or {}
end
-- the name a dungeon is known by in the data, also for the shorter names players write ("Sunken Temple")
local function find(order, name)
    local k = norm(name)
    for i, d in ipairs(order) do if norm(d.n) == k then return i end end
    for role, al in pairs(RR.ANCHORS) do -- the anchor aliases double as dungeon names
        if matches(name, al) then local i = indexOf(order, al); if i then return i end end
    end
end

-- true when the dungeon sits at or before the role's anchor in the level order; false for a raid, an unknown dungeon, or an anchor
-- the data does not hold (then nothing is open and the leader judges)
function RR.Open(role, dungeons, dungeon, anchors)
    local order = RR.Order(dungeons)
    local at = find(order, dungeon)
    local cut = indexOf(order, anchorAliases(role, anchors))
    return (at and cut and at <= cut) and true or false
end

function RR.TreeRole(class, tree)
    local trees = RR.TREES[class]
    if not trees then return nil end
    if type(tree) == "number" then tree = (RR.TREE_ORDER[class] or {})[tree] end
    return trees[tree]
end

-- points per tree (left to right) -> index of the tree with the most spent points; leftmost on a tie; nil with no points
function RR.MainTree(points)
    if type(points) ~= "table" then return nil end
    local best, bi = 0, nil
    for i = 1, 3 do
        local v = tonumber(points[i]) or 0
        if v > best then best, bi = v, i end
    end
    return bi
end

-- IsSpellKnown (else IsPlayerSpell) of any taunt id; every call under pcall. api defaults to _G. Cache per character is the caller's.
function RR.HasTaunt(api, ids)
    api = api or _G
    ids = ids or (ns.TauntSpells and ns.TauntSpells.ids) or {}
    for _, id in ipairs(ids) do
        for _, fn in ipairs({ "IsSpellKnown", "IsPlayerSpell" }) do
            local f = api[fn]
            if type(f) == "function" then
                local ok, v = pcall(f, id)
                if ok and v then return true end
            end
        end
    end
    return false
end

local function treeRole(p) return RR.TreeRole(p.class, p.tree) end

-- -> rank, tag
function RR.Tank(p, ctx)
    p = p or {}
    local role = treeRole(p)
    if p.taunt then return role == "tank" and 1 or 2, role == "tank" and "dedicated" or "taunt" end
    local open = RR.Open("tank", ctx and ctx.dungeons, ctx and ctx.dungeon, ctx and ctx.anchors)
    if p.class == nil then return open and 3 or 4, open and "tank" or "tank?" end -- a stranger
    if RR.CAN_TANK_LOW[p.class] or role == "tank" then
        if open or p.claims or role == "tank" then return 3, "can tank here" end
    end
    return 4, "tank?"
end

function RR.Heal(p, ctx)
    p = p or {}
    if p.class == nil then
        local open = RR.Open("heal", ctx and ctx.dungeons, ctx and ctx.dungeon, ctx and ctx.anchors)
        return open and 2 or 3, open and "heal" or "heal?"
    end
    if treeRole(p) == "heal" then return 1, "healer" end
    if not RR.HEAL_CLASSES[p.class] then return nil, nil end
    if RR.Open("heal", ctx and ctx.dungeons, ctx and ctx.dungeon, ctx and ctx.anchors) then return 2, "offheal" end
    return 3, "heal?"
end

local function rankOf(role, p, ctx)
    if role == "tank" then return RR.Tank(p, ctx) end
    return RR.Heal(p, ctx)
end

-- does this rank fill a slot by itself ("?" tags wait for the leader)
function RR.Fills(role, rank, tag)
    if not rank or tostring(tag or ""):find("?", 1, true) then return false end
    return rank <= (role == "tank" and RR.TANK_SLOT_MAX or RR.HEAL_SLOT_MAX)
end

-- a role word from chat or a whisper ("tank", "heal", "offheal") for a candidate -> { role, rank, tag, fills }
function RR.Resolve(word, p, ctx)
    local role = lc(word) == "tank" and "tank" or ((lc(word) == "heal" or lc(word) == "healer" or lc(word) == "offheal") and "heal" or nil)
    if not role then return nil end
    local rank, tag = rankOf(role, p, ctx)
    return { role = role, rank = rank, tag = tag, fills = RR.Fills(role, rank, tag) }
end

-- candidates best first inside the role; no rank sorts last, never dropped; stable; the input is not changed
function RR.Sort(list, role, ctx)
    local rows = {}
    for i, p in ipairs(list or {}) do
        local rank = rankOf(role, p, ctx)
        rows[i] = { p = p, rank = rank or 9, i = i }
    end
    table.sort(rows, function(a, b) if a.rank ~= b.rank then return a.rank < b.rank end return a.i < b.i end)
    local out = {}
    for i, r in ipairs(rows) do out[i] = r.p end
    return out
end

-- composer: the hybrid roles the player may offer for ctx.dungeon -> { { role =, hint = } }; never refuses a pick, above the cutoff it hints
function RR.Offers(p, ctx)
    p = p or {}
    local out = {}
    if p.taunt or RR.CAN_TANK_LOW[p.class] or treeRole(p) == "tank" then
        local open = p.taunt or RR.Open("tank", ctx and ctx.dungeons, ctx and ctx.dungeon, ctx and ctx.anchors)
        out[#out + 1] = { role = "tank", hint = (not open and treeRole(p) ~= "tank") and "hybrid, can tank" or nil }
    end
    if RR.HEAL_CLASSES[p.class] then
        local open = treeRole(p) == "heal" or RR.Open("heal", ctx and ctx.dungeons, ctx and ctx.dungeon, ctx and ctx.anchors)
        out[#out + 1] = { role = "heal/offheal", hint = (not open) and "hybrid, can offheal" or nil }
    end
    return out
end
