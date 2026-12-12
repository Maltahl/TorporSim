-- TorporSim: gear upgrades at every level. Candidates come from the item table (Data.lua, filtered to the player's class when
-- first used) plus the items in your bags and in the bank (alt store); they are scored with the plan's Pawn weights or the spec's
-- default weights and compared with what you wear. Also: the bank cache, the "Upgrades" tab and the tooltip line for items
-- that are not in the plan.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local LV = {}
ns.Level = LV

local SOON = 5 -- "soon" = the next 1..5 levels

-- class rules: site/planner.js (wowsims-forever sim/core/character_constants.go, bulk/item_rules.go)
local A = { cloth = 0, leather = 1, mail = 2, plate = 3 }
local ARMOR_MAX = { warrior = 3, paladin = 3, hunter = 2, shaman = 2, rogue = 1, druid = 1, priest = 0, mage = 0, warlock = 0 }
local W = { -- weapon type -> 1 when the class can use the two-hand version
    warrior = { axe = 1, dagger = 0, fist = 0, mace = 1, offhand = 0, polearm = 1, shield = 0, staff = 1, sword = 1 },
    paladin = { axe = 1, mace = 1, offhand = 0, polearm = 1, shield = 0, sword = 1 },
    hunter = { axe = 1, dagger = 0, fist = 0, polearm = 1, staff = 1, sword = 1 },
    rogue = { axe = 0, dagger = 0, fist = 0, mace = 0, offhand = 0, sword = 0 },
    druid = { dagger = 0, fist = 0, mace = 1, offhand = 0, polearm = 1, staff = 1 },
    shaman = { axe = 1, dagger = 0, fist = 0, mace = 1, offhand = 0, shield = 0, staff = 1 },
    mage = { dagger = 0, offhand = 0, staff = 1, sword = 0 },
    priest = { dagger = 0, mace = 0, offhand = 0, staff = 1 },
    warlock = { dagger = 0, offhand = 0, staff = 1, sword = 0 },
}
local RANGED = { warrior = { bow = 1, crossbow = 1, gun = 1, thrown = 1 }, hunter = { bow = 1, crossbow = 1, gun = 1 },
    rogue = { bow = 1, crossbow = 1, gun = 1, thrown = 1 }, druid = { idol = 1 }, paladin = { libram = 1 }, shaman = { totem = 1 },
    priest = { wand = 1 }, mage = { wand = 1 }, warlock = { wand = 1 } }
local DW = { warrior = true, rogue = true, hunter = true }
local WEAPON = { mainHand = true, oneHand = true, twoHand = true, offHand = true }

-- item slot -> inventory slots; paper-doll order of the rows
local INV = { head = { 1 }, neck = { 2 }, shoulder = { 3 }, back = { 15 }, chest = { 5 }, wrist = { 9 }, hands = { 10 }, waist = { 6 },
    legs = { 7 }, feet = { 8 }, finger = { 11, 12 }, trinket = { 13, 14 }, mainHand = { 16 }, oneHand = { 16, 17 }, twoHand = { 16 },
    offHand = { 17 }, ranged = { 18 } }
local PAPERDOLL = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local EQUIPLOC = { INVTYPE_HEAD = "head", INVTYPE_NECK = "neck", INVTYPE_SHOULDER = "shoulder", INVTYPE_CLOAK = "back",
    INVTYPE_CHEST = "chest", INVTYPE_ROBE = "chest", INVTYPE_WRIST = "wrist", INVTYPE_HAND = "hands", INVTYPE_WAIST = "waist",
    INVTYPE_LEGS = "legs", INVTYPE_FEET = "feet", INVTYPE_FINGER = "finger", INVTYPE_TRINKET = "trinket", INVTYPE_WEAPON = "oneHand",
    INVTYPE_2HWEAPON = "twoHand", INVTYPE_WEAPONMAINHAND = "mainHand", INVTYPE_WEAPONOFFHAND = "offHand", INVTYPE_SHIELD = "offHand",
    INVTYPE_HOLDABLE = "offHand", INVTYPE_RANGED = "ranged", INVTYPE_RANGEDRIGHT = "ranged", INVTYPE_THROWN = "ranged", INVTYPE_RELIC = "ranged" }
-- GetItemStats keys -> our keys (equipped/bag items with a random suffix, or not in the item table)
local STATMAP = { ITEM_MOD_STRENGTH_SHORT = "str", ITEM_MOD_AGILITY_SHORT = "agi", ITEM_MOD_STAMINA_SHORT = "sta",
    ITEM_MOD_INTELLECT_SHORT = "int", ITEM_MOD_SPIRIT_SHORT = "spi", ITEM_MOD_ATTACK_POWER_SHORT = "ap",
    ITEM_MOD_RANGED_ATTACK_POWER_SHORT = "rap", ITEM_MOD_SPELL_POWER_SHORT = "sp", ITEM_MOD_SPELL_DAMAGE_DONE_SHORT = "sp",
    ITEM_MOD_SPELL_HEALING_DONE_SHORT = "healing", ITEM_MOD_HIT_RATING_SHORT = "hit", ITEM_MOD_CRIT_RATING_SHORT = "crit",
    ITEM_MOD_MANA_REGENERATION_SHORT = "mp5", ITEM_MOD_POWER_REGEN0_SHORT = "mp5", ITEM_MOD_DAMAGE_PER_SECOND_SHORT = "dps",
    RESISTANCE0_NAME = "armor", ITEM_MOD_DEFENSE_SKILL_RATING_SHORT = "defense", ITEM_MOD_DODGE_RATING_SHORT = "dodge",
    ITEM_MOD_PARRY_RATING_SHORT = "parry", ITEM_MOD_BLOCK_RATING_SHORT = "block", ITEM_MOD_BLOCK_VALUE_SHORT = "blockValue" }
LV.INV, LV.PAPERDOLL, LV.EQUIPLOC, LV.DW = INV, PAPERDOLL, EQUIPLOC, DW
LV.W, LV.RANGED = W, RANGED -- weapon types per class (StatWeights.lua offers a multiplier for each)
local SLOTNAME = { [1] = "Head", [2] = "Neck", [3] = "Shoulder", [15] = "Back", [5] = "Chest", [9] = "Wrist", [10] = "Hands",
    [6] = "Waist", [7] = "Legs", [8] = "Feet", [11] = "Ring 1", [12] = "Ring 2", [13] = "Trinket 1", [14] = "Trinket 2",
    [16] = "Main Hand", [17] = "Off Hand", [18] = "Ranged" }

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b, c, d, e, g, h, i, j = pcall(f, ...)
    if ok then return NS(a), NS(b), NS(c), NS(d), NS(e), NS(g), NS(h), NS(i), NS(j) end
end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function suffixOf(link)
    local p = type(link) == "string" and link:match("item:([%-%d:]+)")
    if not p then return nil end
    local n = 0
    for f in (p .. ":"):gmatch("([^:]*):") do n = n + 1; if n == 7 then return (tonumber(f) or 0) ~= 0 end end
end
local function slotName(inv) return L[SLOTNAME[inv] or tostring(inv)] end
LV.SlotName = slotName

---------------------------------------------------------------- player
local levelOverride -- PLAYER_LEVEL_UP passes the new level before UnitLevel has it
-- 4.20 F241 plan for another character: while `alt` is set, class, level, spec, worn gear, bags, bank and stats come from that alt's
-- saved record (TorporSimDB.chars[key], written by Chars.lua) instead of the logged-in character. Nothing here leaves the client.
local alt -- { key =, rec =, pick = spec index the planner chose | nil }
local function chars() local d = _G.TorporSimDB; return type(d) == "table" and type(d.chars) == "table" and d.chars or {} end
function LV.PlanTarget() return alt and alt.key or nil end
function LV.PlanRec() return alt and alt.rec or nil end
function LV.PlayerClass()
    if alt then return type(alt.rec.class) == "string" and alt.rec.class:lower() or "" end
    local _, c = pc(_G.UnitClass, "player"); return type(c) == "string" and c:lower() or ""
end
function LV.PlayerLevel()
    if alt then return math.max(1, tonumber(alt.rec.level) or 1) end
    return math.max(levelOverride or 0, tonumber((pc(_G.UnitLevel, "player"))) or 1)
end

---------------------------------------------------------------- item table
-- armor rule: mail/plate come at level 40 (`level` nil = any level)
local function legal(rec, cls, level)
    if rec.classes ~= "" and not ("," .. rec.classes .. ","):find("," .. cls .. ",", 1, true) then return false end
    local a = A[rec.kind]
    if a then
        local max = ARMOR_MAX[cls] or 0
        if level and math.max(level, rec.lvl) < 40 and max >= 2 then max = max - 1 end
        return a <= max
    end
    if rec.slot == "ranged" then return rec.kind == "" or (RANGED[cls] or {})[rec.kind] ~= nil end
    if not WEAPON[rec.slot] then return true end
    local cap = W[cls] and W[cls][rec.kind]
    if cap == nil then return false end
    if rec.slot == "twoHand" and cap == 0 then return false end
    if rec.slot == "offHand" and rec.kind ~= "shield" and rec.kind ~= "offhand" and not DW[cls] then return false end
    return true
end
LV.Legal = legal

local function parseStats(s)
    local t = {}
    for k, v in s:gmatch("([%w]+)=([%-%d%.]+)") do t[k] = tonumber(v) end
    return t
end

local dbs, known = {}, nil -- class -> id -> rec (F387: scoring a hat for a mage alt must not rebuild the shaman table on every hover)
-- id -> rec for the items class `cls` can ever wear (per-class filter at first use; the strings stay in ns.ItemData)
function LV.DB(cls)
    cls = cls or LV.PlayerClass()
    if dbs[cls] then return dbs[cls] end
    local data = ns.ItemData
    if not data then known = known or {}; return {} end -- TorporSim_Data not loaded yet (combat): build on a later call, never cache empty
    local db = {}
    known = {}
    for _, line in ipairs(data) do
        local id, slot, est, lvl, kind, classes, stats, src, set = line:match("^(%d+);([^;]*);(~?)(%d+);([^;]*);([^;]*);([^;]*);([^;]*);?(%d*)$")
        if id then -- "~lvl": an estimate (ilvl - 5), the item has no real level requirement and no known quest
            local rec = { id = tonumber(id), slot = slot, lvl = tonumber(lvl), est = est == "~" or nil, kind = kind, classes = classes, src = src, set = tonumber(set) }
            known[rec.id] = true
            if INV[slot] and legal(rec, cls) then rec.stats = parseStats(stats); db[rec.id] = rec end
        end
    end
    dbs[cls] = db
    return db
end
-- true/false when the item table knows the item, nil when it does not (export keeps unknown items)
function LV.CanEverUse(id)
    local d = LV.DB()
    if d[id] then return true end
    if known[id] then return false end
    return nil
end

---------------------------------------------------------------- weights
local UNPAWN = { HitRating = "hit", CritRating = "crit", Intellect = "int", Strength = "str", Agility = "agi", Stamina = "sta",
    Spirit = "spi", Ap = "ap", SpellDamage = "sp", NatureSpellDamage = "nature", FireSpellDamage = "fire", FrostSpellDamage = "frost",
    ShadowSpellDamage = "shadow", ArcaneSpellDamage = "arcane", HolySpellDamage = "holy", Mp5 = "mp5", MeleeDps = "dps",
    HasteRating = "haste", Armor = "armor", DefenseRating = "defense", DodgeRating = "dodge", ParryRating = "parry",
    BlockRating = "block", BlockValue = "blockValue", Healing = "healing", ExpertiseRating = "expertise", Rap = "rap", RangedDps = "rangedDps" }

-- '( Pawn: v1: "name": Class=Shaman, Strength=2, ... )' -> weights, class | nil
function LV.ParsePawn(s)
    local body = type(s) == "string" and s:match('^%s*%(%s*Pawn:%s*v1:%s*"[^"]*":%s*(.-)%s*%)%s*$')
    if not body then return nil end
    local w, n, cls = {}, 0, nil
    for k, v in body:gmatch("(%w+)%s*=%s*([^,%s]+)") do
        if k == "Class" then cls = v:lower()
        elseif UNPAWN[k] and tonumber(v) then w[UNPAWN[k]] = tonumber(v); n = n + 1 end
    end
    if n == 0 then return nil end
    return w, cls
end

-- site/app-input.js defaultWeights, plus weapon dps so weapons count while leveling (ponytail: rough, the sim's weights replace them)
local DEFAULTS = {
    melee = { ap = 1, str = 2, agi = 1, crit = 14, hit = 14, dps = 14, rangedDps = 0 },
    tank = { ap = 1, str = 2, agi = 1, crit = 14, hit = 14, sta = 0.5, dps = 14, rangedDps = 0 },
    hunter = { ap = 0.5, rap = 1, agi = 2, crit = 14, hit = 14, dps = 3, rangedDps = 14 },
    caster = { sp = 1, int = 0.3, crit = 14, hit = 14, spi = 0.1, mp5 = 0.5 },
    healer = { healing = 1, int = 0.3, spi = 0.2, mp5 = 1, crit = 6 },
}
-- role per talent tree, and the tree assumed with no talents spent
local ROLE = { warrior = { "melee", "melee", "tank" }, paladin = { "healer", "tank", "melee" }, hunter = { "hunter", "hunter", "hunter" },
    rogue = { "melee", "melee", "melee" }, priest = { "healer", "healer", "caster" }, shaman = { "caster", "melee", "healer" },
    mage = { "caster", "caster", "caster" }, warlock = { "caster", "caster", "caster" }, druid = { "caster", "melee", "healer" } }
local NOTALENT = { warrior = 1, paladin = 3, hunter = 1, rogue = 1, priest = 3, shaman = 2, mage = 1, warlock = 1, druid = 2 }

-- talent tree names per class (game facts), in tree order
local TREES = { warrior = { "Arms", "Fury", "Protection" }, paladin = { "Holy", "Protection", "Retribution" },
    hunter = { "Beast Mastery", "Marksmanship", "Survival" }, rogue = { "Assassination", "Combat", "Subtlety" },
    priest = { "Discipline", "Holy", "Shadow" }, shaman = { "Elemental", "Enhancement", "Restoration" },
    mage = { "Arcane", "Fire", "Frost" }, warlock = { "Affliction", "Demonology", "Destruction" }, druid = { "Balance", "Feral", "Restoration" } }
LV.Trees = TREES
LV.DEFAULTS, LV.ROLE, LV.UNPAWN = DEFAULTS, ROLE, UNPAWN -- StatWeights.lua derives its per-spec defaults from the role tables
local FERAL_TANK = 4 -- druid only: the bear pick (4.20 F239); tree 2 alone is the cat

-- points per tree of a talent string ("0530031-0530-05") -> {n1, n2, n3}
function LV.Points(talents)
    local pts, i = { 0, 0, 0 }, 0
    for part in ((talents or "") .. "-"):gmatch("([^-]*)-") do
        i = i + 1
        if i > 3 then break end
        for d in part:gmatch("%d") do pts[i] = pts[i] + tonumber(d) end
    end
    return pts
end

-- the spec's name at tree index `idx` ("Feral Tank" is the druid's 4th)
local function specNameAt(cls, idx)
    return (TREES[cls] or {})[idx] or (cls == "druid" and idx == FERAL_TANK and "Feral Tank") or nil
end
LV.SpecNameAt = specNameAt
-- the tree with most points (the class's leveling tree with none spent)
local function altTree() -- the alt's tree: the planner's pick, else its saved spec name, else the class's no-talent tree
    if alt.pick then return alt.pick end
    local cls = LV.PlayerClass()
    for i, name in ipairs(LV.Trees[cls] or {}) do if name == alt.rec.spec or ("%s-%s"):format(cls, name:lower()) == alt.rec.spec then return i end end
    return NOTALENT[cls] or 1
end
function LV.Tree(cls, talents)
    cls = cls or LV.PlayerClass()
    if alt and cls == LV.PlayerClass() then return altTree() end
    local best, bestN = NOTALENT[cls] or 1, 0
    for i, n in ipairs(LV.Points(talents)) do if n > bestN then best, bestN = i, n end end
    return best
end

-- the spec you play by your talents ("Enhancement"; the Gear Planner's pick wins) | nil: no talent points yet
function LV.PlayedSpec()
    local cls = LV.PlayerClass()
    local t, pick = TREES[cls], LV.SpecPick()
    if not t then return nil end
    if pick then return specNameAt(LV.PlayerClass(), pick) end
    local talents = ns.CollectTalents and ns.CollectTalents() or ""
    local n = 0
    for _, x in ipairs(LV.Points(talents)) do n = n + x end
    return n > 0 and t[LV.Tree(cls, talents)] or nil
end

function LV.Role(cls, talents)
    cls = cls or LV.PlayerClass()
    return (ROLE[cls] or ROLE.warrior)[LV.Tree(cls, talents)] or "melee"
end

-- the player's role: the Gear Planner's spec pick, else the talents (the inputs Weights uses)
function LV.MyRole()
    local cls, pick = LV.PlayerClass(), LV.SpecPick()
    if pick then return (ROLE[cls] or ROLE.warrior)[pick] or "melee" end
    return LV.Role(cls, ns.CollectTalents and ns.CollectTalents() or "")
end

-- "Enhancement": the imported plan's spec when the plan is for this class, else the tree with most points (cached with the weights)
-- the Gear Planner's spec choice (per character): 1..3 = that tree's default weights; nil = the plan's weights, else your talents
function LV.SpecPick()
    if alt then return alt.pick end
    local c = _G.TorporSimCharDB
    local v = type(c) == "table" and tonumber(c.lvSpec)
    local max = LV.PlayerClass() == "druid" and FERAL_TANK or 3
    return v and v >= 1 and v <= max and v == math.floor(v) and v or nil
end
function LV.SetSpecPick(v)
    if alt then alt.pick = v; LV.Invalidate(); return end -- an alt's pick lasts while it is planned for
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    if v ~= nil and v == FERAL_TANK and LV.PlayerClass() ~= "druid" then v = nil end
    _G.TorporSimCharDB.lvSpec = v
    LV.Invalidate()
end
-- the tree index the weights follow: the Gear Planner's pick, else the tree with most points
function LV.SpecIndex()
    return LV.SpecPick() or LV.Tree(LV.PlayerClass(), ns.CollectTalents and ns.CollectTalents() or "")
end
local sCache
function LV.SpecName()
    if alt then local t = TREES[LV.PlayerClass()]; return t and t[altTree()] or "?" end
    if sCache and ns.frame then return sCache end
    local cls = LV.PlayerClass()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local _, pcls = LV.ParsePawn(p and p.pawn)
    local t, pick = TREES[cls], LV.SpecPick()
    if pick then sCache = specNameAt(cls, pick) or "?"; return sCache end
    if p and p.meta and p.meta.spec and pcls == cls then sCache = p.meta.spec; return sCache end
    sCache = t and t[LV.Tree(cls, ns.CollectTalents and ns.CollectTalents() or "")] or "?"
    return sCache
end

local wCache
local opt
local function statsSecret() return ns.StatsSecret and ns.StatsSecret() or false end
-- 4.20 F240 healer mana pricing (naowh-stat-weights): Spirit and Intellect in mp5 from your own regen. Own character, healers only,
-- option "healerRegen". The numbers behind it (0.25 / 0.125 mana per second per Spirit point, 15 mana per Intellect) are the
-- spec's measurements, still to re-measure in game. Spell crit from Intellect is not priced yet (needs the per-level table).
LV.SPI_LOW, LV.SPI_HIGH, LV.SPI_BREAK, LV.INT_MANA, LV.FIGHT = 0.25, 0.125, 50, 15, 180
local lastRegen -- { idle, casting } mana per second, last good out-of-combat read
local lastSpirit
local function num(v) local f = _G.issecretvalue; if f and f(v) == true then return nil end return tonumber(v) end
local function inCombatNow() local f = _G.InCombatLockdown; local ok, v = pcall(f or function() end); return ok and v and true or false end
-- { spi, int, pool } in mp5 per point (pool: your casting regen in mp5) | nil when nothing was ever readable
function LV.ManaPrice()
    if not (inCombatNow() or statsSecret()) then
        local ok, idle, casting = pcall(_G.GetManaRegen or function() end)
        idle, casting = ok and num(idle), ok and num(casting)
        if idle and casting and idle > 0 and casting >= 0 then lastRegen = { idle, casting } end
        local _, eff = pc(_G.UnitStat, "player", 5)
        if num(eff) then lastSpirit = num(eff) end
    end
    if not lastRegen then return nil end
    local share = math.min(1, lastRegen[2] / lastRegen[1])
    local per = (lastSpirit or 0) >= LV.SPI_BREAK and LV.SPI_HIGH or LV.SPI_LOW
    return { spi = per * 5 * share, int = LV.INT_MANA / LV.FIGHT * 5, pool = lastRegen[2] * 5 }
end
-- "+x% mana": the share of your casting regen that an item's Spirit and Intellect add | nil
function LV.ManaGainPct(stats)
    local m = LV.ManaPrice()
    if not (m and m.pool > 0 and stats) then return nil end
    local g = (stats.spi or 0) * m.spi + (stats.int or 0) * m.int
    return g > 0 and g / m.pool * 100 or nil
end

local keyNow -- the played spec's weights key, read once per invalidate (SpecIndex reads the talents)
local wOverride -- 4.20 F239: LV.WithWeights runs a computation under another spec's weights (the "all specs" tooltip lines)
local function specKey()
    if wOverride then return wOverride.key end
    local SW = ns.StatWeights
    if keyNow == nil and SW then keyNow = SW.Key(LV.PlayerClass(), LV.SpecIndex()) or false end
    return keyNow or nil
end
-- weights, label: the player's chosen weights profile for the spec (StatWeights.lua), else the imported plan's Pawn weights (same class),
-- else the spec's default weights
function LV.Weights()
    if wOverride then return wOverride.w, wOverride.label end
    if wCache and ns.frame then return wCache[1], wCache[2] end
    local cls = LV.PlayerClass()
    local p = _G.TorporSimDB and _G.TorporSimDB.plan
    local w, pcls = LV.ParsePawn(p and p.pawn)
    local label
    local pick = LV.SpecPick()
    local planOk = not alt or (pcls == cls and p and p.meta and p.meta.spec == LV.SpecName()) -- the plan is yours: an alt only when same class and spec
    local SW = ns.StatWeights
    local key = SW and specKey()
    local prof = key and SW.Profile(key)
    if prof and prof ~= "default" then
        w, label = SW.Weights(key), string.format(L["weights: %s"], prof)
    elseif w and not pick and planOk and (not pcls or pcls == cls or pcls == "") then label = L["plan weights"]
    elseif key and SW.Default(key) then
        w, label = SW.Weights(key), string.format(L["default %s weights"], L[specNameAt(cls, LV.SpecIndex()) or LV.SpecName()])
    else
        local role = pick and ((ROLE[cls] or ROLE.warrior)[pick] or "melee") or LV.Role(cls, ns.CollectTalents and ns.CollectTalents() or "")
        w, label = DEFAULTS[role], string.format(L["default %s weights"], L[role])
        local m = role == "healer" and opt("healerRegen") and LV.ManaPrice() -- typed/imported weights (plan) are never touched
        if m then
            local c = {}
            for k, v in pairs(w) do c[k] = v end
            c.spi, c.int = m.spi, m.int
            w = c
        end
    end
    wCache = { w, label }
    return w, label
end
-- the weapon-type multiplier of the weights in force (0 = excluded); 1 without StatWeights
local function mult(kind)
    local SW = ns.StatWeights
    if not (SW and kind and kind ~= "") then return 1 end
    local key = specKey()
    return key and SW.Mult(key, kind) or 1
end
LV.Mult = mult

local function score(stats, slot, w)
    local t = 0
    for k, v in pairs(stats or {}) do
        if k == "dps" then
            local f = slot == "ranged" and w.rangedDps or nil
            t = t + v * (f or w.dps or 0)
        else t = t + v * (w[k] or 0) end
    end
    return t
end
LV.Score = score

---------------------------------------------------------------- equipped, bags, bank
-- stats of a link: the item table for plain items, GetItemStats for suffix items and items the table does not know.
-- -> stats, unknown: unknown = true when the client has not loaded the item yet (its data is requested; the load event
-- re-scores). Scoring the base item without its suffix (or {}) instead would make every cheap green look like an upgrade.
local pending = {} -- item id -> true: worn items waiting for their data
LV.pending = pending
local function statsOf(link, rec)
    if rec and not suffixOf(link) then return rec.stats end
    local gs = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats
    local t = gs and pc(gs, link)
    if type(t) ~= "table" or next(t) == nil then
        local id = idOf(link)
        if id then pending[id] = true; pc(_G.C_Item and _G.C_Item.RequestLoadItemDataByID, id) end
        return rec and rec.stats or {}, true
    end
    if type(t) == "table" then
        local out = {}
        for k, v in pairs(t) do if STATMAP[k] then out[STATMAP[k]] = (out[STATMAP[k]] or 0) + v end end
        if rec and rec.stats.dps and not out.dps then out.dps = rec.stats.dps end
        return out
    end
    return rec and rec.stats or {}
end

local eqCache
local function equipped()
    if eqCache and ns.frame then return eqCache end
    local d, w = LV.DB(), LV.Weights()
    local e = {}
    for _, inv in ipairs(PAPERDOLL) do
        local link
        if alt then
            local gid = type(alt.rec.gear) == "table" and tonumber(alt.rec.gear[inv])
            link = gid and ("item:" .. gid) or nil -- saved ids only: no enchant or suffix of the alt's items
        else link = pc(_G.GetInventoryItemLink, "player", inv) end
        local id = idOf(link)
        local rec = id and d[id]
        local st, unknown = nil, nil
        if id then st, unknown = statsOf(link, rec) end
        e[inv] = { id = id, slot = rec and rec.slot, score = id and score(st, inv == 18 and "ranged" or "", w) * mult(rec and rec.kind) or 0, unknown = unknown,
            hit = st and st.hit or 0, stats = st }
    end
    eqCache = e
    return e
end

-- the bank lives in the alt store (Chars.lua writes TorporSimDB.chars[key].bank while it is open, then fires OWNED); F357 retired
-- the TorporSimDB.bank copy this file kept

local function itemInfo(id) return pc((_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo, id) end

local ownCache
-- candidate recs for the items in your bags and the bank cache (source "In your bags"/"In your bank")
local function owned()
    if ownCache and ns.frame then return ownCache end
    local d, cls = LV.DB(), LV.PlayerClass()
    local list
    if alt then -- the alt's saved bags and bank: { id, n, "item:..." | nil }
        list = {}
        for _, where in ipairs({ "bags", "bank" }) do
            for _, x in ipairs(type(alt.rec[where]) == "table" and alt.rec[where] or {}) do
                if tonumber(x[1]) then list[#list + 1] = { id = tonumber(x[1]), loc = where == "bank" and "bank" or "bag", link = type(x[3]) == "string" and x[3] or nil } end
            end
        end
    else
        list = ns.ScanContainers and ns.ScanContainers(ns.BagIDs(), "bag") or {}
        for _, it in ipairs(ns.BankEquippables and ns.BankEquippables() or {}) do list[#list + 1] = it end
    end
    local out, seen = {}, {}
    for _, it in ipairs(list) do
        local rec = d[it.id]
        local link = it.link or it.random_suffix and ("item:" .. it.id .. ":" .. (it.enchant or 0) .. ":0:0:0:0:" .. it.random_suffix) or ("item:" .. it.id)
        local src = it.loc == "bank" and L["In your bank"] or L["In your bags"]
        if alt then src = it.loc == "bank" and L["In its bank"] or L["In its bags"] end
        local c
        if rec then
            c = { id = rec.id, slot = rec.slot, lvl = rec.lvl, est = rec.est, kind = rec.kind, classes = rec.classes, src = src, stats = statsOf(link, rec), loc = it.loc }
            local _, _, _, _, minLvl = itemInfo(it.id)
            if tonumber(minLvl) then c.lvl, c.est = tonumber(minLvl), nil end -- the real requirement, not the table's guess
        else -- not in the table (white items): slot and level from the client, class rules unknown
            local _, _, _, _, minLvl, _, _, _, loc = itemInfo(it.id)
            local slot = EQUIPLOC[loc or ""]
            if slot then c = { id = it.id, slot = slot, lvl = tonumber(minLvl) or 1, kind = "", classes = "", src = src, stats = statsOf(link, nil), loc = it.loc } end
        end
        if c and not seen[c.id] and (not rec or legal(c, cls)) then seen[c.id] = true; out[#out + 1] = c end
    end
    ownCache = out
    return out
end

local ovState = {} -- spec key -> { eq, pow, hit, last }: the caches of a computation under another spec's weights
local lastPower -- 4.20 F238: the last power read while stats were readable (kept for combat; forgotten on any gear/level change)
local powCache, hitCache -- power and hit read once per gear/bag/level/talent change (ponytail: buffs that change after it are not seen until then)
local function invalidate() keyNow = nil; eqCache, ownCache, wCache, sCache, lastPower, powCache, hitCache = nil, nil, nil, nil, nil, nil, nil; ovState = {} end
-- a worn item's data arrived: score the gear again
function LV.OnItemLoaded(id)
    if not (id and pending[id]) then return false end
    pending[id] = nil
    invalidate()
    return true
end
-- inventory slots whose worn item is still loading (the Planner shows them as unknown, not as empty)
function LV.UnknownSlots()
    local out = {}
    for inv, e in pairs(equipped()) do if e.unknown then out[inv] = true end end
    return out
end

-- score of everything worn: the "Gear value" a gain is a percentage of
function LV.GearTotal()
    local t = 0
    for _, e in pairs(equipped()) do t = t + (e.score or 0) end
    return t
end
---------------------------------------------------------------- 4.20 F238: honest upgrade % (naowh-stat-weights)
LV.MIN_PCT = 0.5 -- under 0.5% of your power is "no upgrade"
local PRIMARY = { "str", "agi", "sta", "int", "spi" } -- UnitStat order
local HITCAP = { melee = 8, spell = 17, dual = 27 } -- % vs a level-63 target (Forever sheet: probe at 60)

-- your hit % now and its cap (spell cap for casters/healers; 27 with a weapon in each hand, not hunters) | nil while unreadable
function LV.HitNow()
    if hitCache and ns.frame then return hitCache[1], hitCache[2] end
    if alt then
        local h = type(alt.rec.plan) == "table" and tonumber(alt.rec.plan.hit)
        if not h then return nil end
        local role = LV.Role(LV.PlayerClass())
        local spell = role == "caster" or role == "healer"
        local e, cap = equipped(), spell and HITCAP.spell or HITCAP.melee
        if not spell and LV.PlayerClass() ~= "hunter" and e[16].id and e[17].id and e[17].slot ~= "offHand" and e[16].slot ~= "twoHand" then
            local _, _, _, _, _, _, _, _, loc = itemInfo(e[17].id)
            if e[17].slot == "oneHand" or loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND" then cap = HITCAP.dual end
        end
        hitCache = { h, cap }
        return h, cap
    end
    if statsSecret() then return nil end
    local role = LV.Role(LV.PlayerClass(), ns.CollectTalents and ns.CollectTalents() or "")
    local spell = role == "caster" or role == "healer"
    local cr = spell and 8 or 6 -- CR_HIT_SPELL / CR_HIT_MELEE
    local now = (tonumber((pc(_G.GetCombatRatingBonus, cr))) or 0) + (tonumber((pc(spell and _G.GetSpellHitModifier or _G.GetHitModifier))) or 0)
    local e = equipped()
    local cap = spell and HITCAP.spell or HITCAP.melee
    if not spell and LV.PlayerClass() ~= "hunter" and e[16].id and e[17].id and e[17].slot ~= "offHand" and e[16].slot ~= "twoHand" then
        local _, _, _, _, _, _, _, _, loc = itemInfo(e[17].id)
        if e[17].slot == "oneHand" or loc == "INVTYPE_WEAPON" or loc == "INVTYPE_WEAPONOFFHAND" then cap = HITCAP.dual end
    end
    hitCache = { now, cap }
    return now, cap
end

-- power: weights x your five effective primary stats (race, level, talents, buffs, gear) + the worn items' other stats + hit up to the cap.
-- The denominator of every upgrade %. Without UnitStat (old clients, tests) the worn items' worth. nil while stats are secret and
-- nothing was read since the last gear change.
function LV.Power()
    local saved = alt and type(alt.rec.plan) == "table" and type(alt.rec.plan.stats) == "table" and alt.rec.plan.stats
    if alt and not saved then return LV.GearTotal() end -- an alt never seen with readable stats: its worn items' worth
    if not alt and type(_G.UnitStat) ~= "function" then return LV.GearTotal() end
    if powCache and ns.frame then return powCache end
    if not alt and statsSecret() then return lastPower end
    local w = LV.Weights()
    local t = 0
    for i, k in ipairs(PRIMARY) do
        local eff
        if saved then eff = saved[i] else _, eff = pc(_G.UnitStat, "player", i) end
        t = t + (tonumber(eff) or 0) * (w[k] or 0)
    end
    for _, e in pairs(equipped()) do
        local st = e.stats
        if st then
            local p = (st.hit or 0) * (w.hit or 0)
            for _, k in ipairs(PRIMARY) do p = p + (st[k] or 0) * (w[k] or 0) end
            t = t + e.score - p -- primaries are in UnitStat, hit is counted below
        end
    end
    local now, cap = LV.HitNow()
    if now then t = t + math.min(now, cap) * (w.hit or 0) end
    if t <= 0 then return nil end
    lastPower, powCache = t, t
    return t
end

-- what Chars.lua saves per character so another character can plan for it: { stats = {str, agi, sta, int, spi}, hit } | nil while unreadable
function LV.PlanSnapshot()
    if alt or type(_G.UnitStat) ~= "function" or statsSecret() then return nil end
    local st = {}
    for i = 1, #PRIMARY do
        local _, eff = pc(_G.UnitStat, "player", i)
        eff = tonumber(eff)
        if not eff then return nil end
        st[i] = eff
    end
    local hit = LV.HitNow()
    return { stats = st, hit = hit }
end

function LV.GearPct(g)
    local t = LV.Power()
    return t and t > 0 and g / t * 100 or nil
end
function opt(k) local o = _G.TorporSimDB and _G.TorporSimDB.settings; return type(o) == "table" and o[k] == true end -- Settings.lua keys
-- the % a gain shows: of your power, or (option "percent of item replaced") of the worth that leaves, power when nothing leaves
function LV.PctOf(g, base)
    if opt("replacedPct") and base and base > 0 then return g / base * 100 end
    return LV.GearPct(g)
end
-- an upgrade worth a line: at least MIN_PCT of your power (old 0.05 point rule while power is unknown)
local function isUp(g)
    if not g then return false end
    local pct = LV.GearPct(g)
    if pct then return pct >= LV.MIN_PCT end
    return g > 0.05
end
LV.IsUp = isUp
LV.Invalidate = invalidate
-- run f(...) as the logged-in character with the alt pick suspended (restored after, even on error): every consumer that is not the
-- Gear Planner (rolls, gear sets, John's tools, selling, BiS) must judge and save YOU, never the alt being planned for
function LV.Real(f, ...)
    if not alt then return f(...) end
    local saved = alt
    alt = nil; invalidate()
    local function fin(ok, ...)
        alt = saved; invalidate()
        if not ok then error((...), 0) end
        return ...
    end
    return fin(pcall(f, ...))
end
-- plan for the own alt saved under `key` (nil: back to the logged-in character) -> true | false (not an alt of yours)
function LV.PlanFor(key)
    if key == nil then alt = nil; invalidate(); return true end
    local rec = chars()[key]
    if type(rec) ~= "table" or key == (ns.CharKey and ns.CharKey()) then return false end
    alt = { key = key, rec = rec }
    invalidate()
    return true
end

-- 4.20 F239: fn() under the weights `w` of spec `key` (index `idx`), as if the player played that spec; the caches of the real weights
-- are put back afterwards (also when fn fails). Per-spec caches live until the next invalidate. -> fn's results
function LV.WithWeights(key, w, idx, fn)
    local saved = { eqCache, wCache, lastPower, powCache, hitCache, wOverride }
    local st = ovState[key] or {}
    eqCache, powCache, hitCache, lastPower, wCache = st.eq, st.pow, st.hit, st.last, nil
    wOverride = { w = w, key = key, idx = idx, label = key }
    local r = { pcall(fn) }
    ovState[key] = { eq = eqCache, pow = powCache, hit = hitCache, last = lastPower }
    eqCache, wCache, lastPower, powCache, hitCache, wOverride = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6]
    if not r[1] then error(r[2], 0) end
    return r[2], r[3], r[4]
end
-- the weights changed (profile, value, multiplier): every score and the page counts are stale
function LV.WeightsChanged()
    invalidate()
    if LV.TabRefresh then pcall(LV.TabRefresh) end -- the page count and the planner list
end
---------------------------------------------------------------- candidates and gains
-- every candidate a level-`level` player of class `cls` can wear now (lvl <= level) or soon (lvl <= level + 5), with .score;
-- sorted by score, best first. Your own items replace the table's entry for the same id.
function LV.Candidates(level, cls, soon)
    cls = cls or LV.PlayerClass()
    level = level or LV.PlayerLevel()
    local d, w = LV.DB(cls), LV.Weights()
    local max = level + (soon and SOON or 0)
    local out, mine = {}, {}
    for _, c in ipairs(owned()) do mine[c.id] = c end
    local function add(rec)
        local m = mult(rec.kind)
        if m > 0 and rec.lvl <= max and legal(rec, cls, level) then -- a weapon type with multiplier 0 is no candidate
            local c = {}
            for k, v in pairs(rec) do c[k] = v end
            c.score = score(rec.stats, rec.slot, w) * m
            out[#out + 1] = c
        end
    end
    for id, rec in pairs(d) do if not mine[id] then add(rec) end end
    for _, rec in pairs(mine) do add(rec) end
    table.sort(out, function(a, b) if a.score ~= b.score then return a.score > b.score end return a.id < b.id end)
    return out
end

-- inventory slots a candidate can replace, given what is worn (two-hander in the main hand: no off-hand candidates)
local function targets(c, e, cls)
    if c.slot == "oneHand" and not DW[cls] then return { 16 } end
    local t = {}
    for _, inv in ipairs(INV[c.slot] or {}) do
        if not (inv == 17 and e[16].slot == "twoHand") then t[#t + 1] = inv end
    end
    return t
end
-- score of what the candidate replaces in `inv` (a two-hander replaces both hands); nil while a worn item there is not loaded
local function baseFor(c, inv, e)
    if c.slot == "twoHand" then if e[16].unknown or e[17].unknown then return nil end return e[16].score + e[17].score end
    if e[inv].unknown then return nil end
    return e[inv].score
end

-- hit counted only up to the cap: the candidate's raw gain corrected for the hit it adds and the hit `rem` that leaves with the worn item
local function hitFix(c, rem)
    local add = c.stats and c.stats.hit or 0
    if add == 0 and rem == 0 then return 0 end
    local now, cap = LV.HitNow()
    if not now then return 0 end
    local wh = LV.Weights().hit or 0
    return wh * (math.min(now - rem + add, cap) - math.min(now, cap)) - wh * (add - rem)
end
local function hitOut(c, inv, e)
    if c.slot == "twoHand" then return (e[16].hit or 0) + (e[17].hit or 0) end
    return e[inv].hit or 0
end

-- a one-hander or off-hand item while a two-hander is worn costs you the two-hander: the best item for the other hand from your bags
-- (and bank cache) joins it. -> partner candidate | nil (none, or nothing that adds)
local function partnerFor(c, e, cls)
    if e[16].slot ~= "twoHand" then return nil end
    local want -- the slot the partner fills
    if c.slot == "oneHand" or c.slot == "mainHand" then want = 17
    elseif c.slot == "offHand" then want = 16 else return nil end
    local lvl, best = LV.PlayerLevel(), nil
    local w = LV.Weights()
    for _, o in ipairs(owned()) do
        if o.id ~= c.id and (o.lvl or 1) <= lvl then
            local fits
            if want == 17 then fits = o.slot == "offHand" and (o.kind == "shield" or o.kind == "offhand" or DW[cls]) or (o.slot == "oneHand" and DW[cls])
            else fits = o.slot == "oneHand" or o.slot == "mainHand" end
            if fits then
                local sc = score(o.stats, o.slot, w) * mult(o.kind)
                if sc > 0 and (not best or sc > best.score) then best = { id = o.id, slot = o.slot, stats = o.stats, score = sc } end
            end
        end
    end
    return best
end

-- gain over what is worn: gain, pct (of your power; see LV.PctOf), inv slot, partner id | nil when worn or not wearable there.
-- Rings/trinkets/dual-wield one-handers compare with the weaker of the two.
function LV.GainOf(c)
    local e, cls = equipped(), LV.PlayerClass()
    local p = partnerFor(c, e, cls)
    if p then -- the pair against the two-hander
        if e[16].unknown or e[16].id == c.id then return nil end
        local b = e[16].score + (e[17].score or 0)
        local pc2 = { stats = { hit = (c.stats and c.stats.hit or 0) + (p.stats.hit or 0) } }
        local g = c.score + p.score - b + hitFix(pc2, (e[16].hit or 0) + (e[17].hit or 0))
        return g, LV.PctOf(g, b), c.slot == "offHand" and 17 or 16, p.id
    end
    local bestInv, bestBase
    local tg = targets(c, e, cls)
    for _, inv in ipairs(tg) do if e[inv].id == c.id then return nil end end
    for _, inv in ipairs(tg) do
        local b = baseFor(c, inv, e)
        if b and (not bestBase or b < bestBase) then bestInv, bestBase = inv, b end
    end
    if not bestInv and c.slot == "offHand" and e[16].slot == "twoHand" and not e[16].unknown then -- no bag partner: weighed alone
        bestInv, bestBase = 17, e[16].score + (e[17].score or 0)
    end
    if not bestInv then return nil end
    local g = c.score - bestBase + hitFix(c, hitOut(c, bestInv, e))
    return g, LV.PctOf(g, bestBase), bestInv
end

-- one row per paper-doll slot: {slot, slotName, equippedId, best = candidate + {gain, pct}, soon = candidate + {gain, pct}}
-- best: highest gain at your level; soon: highest gain among items for the next 1..5 levels. Ring 2 / Trinket 2 skip the
-- item that row 1 already suggests.
-- pred(c) (optional): candidates it refuses are never picked, so a slot shows its next best instead of nothing
function LV.Rows(level, pred)
    level = level or LV.PlayerLevel()
    local e, cls = equipped(), LV.PlayerClass()
    local cands = LV.Candidates(level, cls, true)
    if pred then
        local keep = {}
        for _, c in ipairs(cands) do if pred(c) then keep[#keep + 1] = c end end
        cands = keep
    end
    local rows, taken = {}, {}
    for _, inv in ipairs(PAPERDOLL) do
        local row = { slot = inv, slotName = slotName(inv), equippedId = e[inv].id, unknown = e[inv].unknown }
        for _, c in ipairs(cands) do
            local key = c.lvl <= level and "best" or "soon"
            if not row[key] and not taken[c.id] then
                local ok = false
                for _, t in ipairs(targets(c, e, cls)) do if t == inv then ok = true end end
                local worn = false
                for _, t in ipairs(INV[c.slot] or {}) do if e[t].id == c.id then worn = true end end
                local b = ok and not worn and baseFor(c, inv, e)
                if b then
                    local g = c.score - b + hitFix(c, hitOut(c, inv, e))
                    if isUp(g) then
                        local r = {}
                        for k, v in pairs(c) do r[k] = v end
                        r.gain, r.pct = g, LV.PctOf(g, b)
                        row[key] = r
                    end
                end
            end
            if row.best and row.soon then break end
        end
        if row.best then taken[row.best.id] = true end
        if row.soon then taken[row.soon.id] = true end
        rows[#rows + 1] = row
    end
    return rows
end

local function gainText(g, pct)
    if pct then return string.format("+%.1f (+%d%%)", g, math.floor(pct + 0.5)) end
    return string.format("+%.1f", g)
end
LV.GainText = gainText

---------------------------------------------------------------- tooltip
local function tipMode() local ui = _G.TorporSimDB and _G.TorporSimDB.ui; return ui and ui.tip or "on" end
LV.TipMode = tipMode

-- "TorporSim: Upgrade +12.3 (+8%) for Hands" (or "Upgrade at level 23: ...") and the source; nil unless it is an upgrade
-- you can wear now or within 5 levels. O(1): table lookup + cached equipped scores.
function LV.TooltipLines(id)
    if not id or tipMode() == "off" or alt then return nil end -- tooltips are about you, not the alt being planned
    local rec = LV.DB()[id]
    if not rec then return nil end
    local level, cls = LV.PlayerLevel(), LV.PlayerClass()
    if rec.lvl > level + SOON or not legal(rec, cls, level) then return nil end
    local c = { id = rec.id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, LV.Weights()) * mult(rec.kind) }
    local g, pct, inv, partner = LV.GainOf(c)
    if not isUp(g) then return nil end
    local l1
    if rec.lvl > level then l1 = string.format(L["TorporSim: Upgrade at level %s: %s for %s"], (rec.est and "~" or "") .. rec.lvl, gainText(g, pct), slotName(inv))
    else l1 = string.format(L["TorporSim: Upgrade %s for %s"], gainText(g, pct), slotName(inv)) end
    if partner then l1 = l1 .. " " .. string.format(L["(with %s)"], (itemInfo(partner)) or ("item " .. partner)) end
    local own = ns.OwnedItems and ns.OwnedItems()[id]
    local src = own and L["In your bags"] or (rec.src ~= "" and rec.src) or nil
    return l1, src and ("- " .. src) or nil, g
end

-- "TorporSim: Gear value +2.3% (Enhancement)" for any item the table knows and the class can wear (any level); nil when it
-- changes nothing, the tooltip option is off, or only upgrades are wanted and it is not one.
function LV.ValueLine(id)
    local mode = tipMode()
    if not id or mode == "off" or alt then return nil end
    local rec = LV.DB()[id]
    if not rec or not legal(rec, LV.PlayerClass(), math.max(LV.PlayerLevel(), rec.lvl)) then return nil end
    local g = LV.GainOf({ id = rec.id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, LV.Weights()) * mult(rec.kind) })
    local pct = g and LV.GearPct(g)
    if not pct or math.abs(pct) < LV.MIN_PCT or (mode == "upgrades" and pct <= 0) then return nil end
    return string.format(L["TorporSim: Gear value %+.1f%% (%s)"], pct, LV.SpecName()), pct
end

-- set id -> name, how many of its items you own (equipped, bags, bank cache)
function LV.SetInfo(setId)
    local s = setId and ns.ItemSets and ns.ItemSets[setId]
    if not s then return nil end
    local name, ids = s:match("^([^;]*);(.*)$")
    local own, n = ns.OwnedItems and ns.OwnedItems() or {}, 0
    for id in (ids or ""):gmatch("%d+") do if own[tonumber(id)] then n = n + 1 end end
    return name, n
end

-- the best `n` upgrades you can wear now in inventory slot `inv`, best first (Gear Planner, expanded slot)
function LV.SlotList(inv, level, n, cands)
    level = level or LV.PlayerLevel()
    local e, cls = equipped(), LV.PlayerClass()
    local out = {}
    for _, c in ipairs(cands or LV.Candidates(level, cls)) do
        local fits, worn = false, false
        for _, t in ipairs(targets(c, e, cls)) do if t == inv then fits = true end end
        for _, t in ipairs(INV[c.slot] or {}) do if e[t].id == c.id then worn = true end end
        local b = fits and not worn and baseFor(c, inv, e)
        if fits and not worn and not b then break end -- the worn item is not loaded yet: no gains to show
        if b then
            local g = c.score - b + hitFix(c, hitOut(c, inv, e))
            if not isUp(c.score - b) then break end -- sorted by score: nothing further down beats the worn item
            local r = {}
            for k, v in pairs(c) do r[k] = v end
            r.gain, r.pct = g, LV.PctOf(g, b)
            if isUp(g) then out[#out + 1] = r end
            if #out >= (n or 5) then break end
        end
    end
    return out
end

-- loot rolls (Rolls.lua): a candidate for an item link, scored with the link's own stats (random suffix) and weights `w` (nil: yours).
-- -> candidate | nil (the item table does not know it) ; nil, true while the client is still loading the link (wait, never score 0)
function LV.LinkCand(link, w)
    if alt and not w then return nil end
    local id = idOf(link)
    local rec = id and LV.DB()[id]
    if not rec then return nil end
    local st, unknown = statsOf(link, rec)
    if unknown then return nil, true end
    return { id = id, slot = rec.slot, lvl = rec.lvl, kind = rec.kind, classes = rec.classes, stats = st, score = score(st, rec.slot, w or LV.Weights()) * (w and 1 or mult(rec.kind)) }
end
-- the default weights of talent tree `spec` ("Restoration") of your class, nil when it is not one of its trees (off-spec gear sets)
function LV.SpecWeights(spec)
    local cls = LV.PlayerClass()
    local SW = ns.StatWeights
    for i, name in ipairs(TREES[cls] or {}) do
        if name == spec then
            local key = SW and SW.Key(cls, i)
            return key and SW.Weights(key) or DEFAULTS[(ROLE[cls] or ROLE.warrior)[i] or "melee"]
        end
    end
end

-- gain for bag highlight / loot border: >0 when the item is an upgrade you can wear now
function LV.UpgradeGain(id)
    if alt then return nil end
    local rec = id and LV.DB()[id]
    if not rec or rec.lvl > LV.PlayerLevel() or not legal(rec, LV.PlayerClass(), LV.PlayerLevel()) then return nil end
    local g, _, inv = LV.GainOf({ id = rec.id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, LV.Weights()) * mult(rec.kind) })
    if not isUp(g) then return nil end
    return g, inv -- the inventory slot it would take (the weaker ring / trinket)
end

-- F250: gain of an item for the quest rows, at any level (a soon upgrade counts): gain, pct, inv slot | nil when it is no upgrade
function LV.UpgradeInfo(id)
    local rec = id and LV.DB()[id]
    if not rec or not legal(rec, LV.PlayerClass(), math.max(LV.PlayerLevel(), rec.lvl or 0)) then return nil end
    local g, pct, inv = LV.GainOf({ id = rec.id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, LV.Weights()) })
    if not isUp(g) then return nil end
    return g, pct, inv
end

-- gain for an item you can wear only at a later level (the class could wear it then): >0 when it would be an upgrade; nil when it is
-- wearable now (UpgradeGain's case), not legal for the class at its level, or no gain (quest reward judging, F084)
function LV.WaitGain(id)
    local rec = id and LV.DB()[id]
    if not rec or rec.lvl <= LV.PlayerLevel() or not legal(rec, LV.PlayerClass(), rec.lvl) then return nil end
    local g = LV.GainOf({ id = rec.id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, LV.Weights()) })
    return isUp(g) and g or nil
end

---------------------------------------------------------------- 4.20 F387: owned elsewhere (bank, alts)
-- clean-room spec blackthornes-equipment.md section 7 (interface only). Reads the alt store through Chars.Mailable: same realm, same
-- faction, not hidden, no stale record. Bound items are never offered (they cannot be mailed); a skipped crafting alt gets nothing.
-- Nothing here leaves the client.
local function bindOf(id) -- item bind type: 0 none, 1 on pickup, 2 on equip, 3 on use, 4 quest | nil while the client has not loaded it
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if type(f) ~= "function" then return nil end
    local t = { pcall(f, id) }
    return t[1] and tonumber(NS(t[15])) or nil
end
local function mailable(id) local b = bindOf(id); return b == 0 or b == 2 end
-- run f(...) as the saved alt `key` (class, level, spec, worn gear, bags, stats) and put back whatever pick was set, even on error
function LV.With(key, f, ...)
    local saved = alt
    local rec = key and chars()[key]
    if key and type(rec) ~= "table" then return nil end
    alt = key and { key = key, rec = rec } or nil
    invalidate()
    local function fin(ok, ...)
        alt = saved; invalidate()
        if not ok then error((...), 0) end
        return ...
    end
    return fin(pcall(f, ...))
end
local function shortName(e, k) local C = ns.Chars; if C and C.DisplayName then return (select(2, C.DisplayName(e, k))) end return tostring(k):match("^(.-)%-") or tostring(k) end

-- the alts an unbound item would help: { { key, name, inv, slotName, gain, pct, atLevel, est } } best first. Empty when it is bound, helps
-- you (the wanted/gear providers say so), or no eligible alt can wear it within 5 levels and gains at least MIN_PCT (old 0.05 rule without power).
function LV.HelpsAlts(id)
    id = tonumber(id)
    local C = ns.Chars
    if not id or not (C and C.Mailable) or not mailable(id) then return {} end
    return LV.Real(function()
        local mine = LV.DB()[id]
        local lvl = LV.PlayerLevel()
        if mine and mine.lvl <= lvl + SOON and legal(mine, LV.PlayerClass(), lvl) then
            local g = LV.GainOf({ id = id, slot = mine.slot, stats = mine.stats, score = score(mine.stats, mine.slot, LV.Weights()) })
            if isUp(g) then return {} end
        end
        local out = {}
        for _, a in ipairs(C.Mailable(false)) do
            local e = a.e
            local cls, al = type(e.class) == "string" and e.class:lower() or "", tonumber(e.level)
            if al and al >= 1 and type(e.gear) == "table" and next(e.gear) then
                local ar = LV.DB(cls)[id]
                if ar and ar.lvl <= al + SOON and legal(ar, cls, al) then
                    local r = LV.With(a.key, function()
                        local g, pct, inv = LV.GainOf({ id = id, slot = ar.slot, stats = ar.stats, score = score(ar.stats, ar.slot, LV.Weights()) })
                        if inv and isUp(g) then return { gain = g, pct = pct, inv = inv } end
                    end)
                    if r then
                        out[#out + 1] = { key = a.key, name = shortName(e, a.key), inv = r.inv, slotName = slotName(r.inv), gain = r.gain, pct = r.pct,
                            atLevel = ar.lvl > al and ar.lvl or nil, est = ar.est }
                    end
                end
            end
        end
        table.sort(out, function(x, y)
            local px, py = x.pct or x.gain, y.pct or y.gain
            if px ~= py then return px > py end
            return x.key < y.key
        end)
        return out
    end)
end

-- the best upgrade for you per slot that is not in your bags: in your bank cache, or unbound on another character of yours (a skipped
-- crafting alt's bags count: gear it will never wear). A slot that already has a bag upgrade is left out.
-- -> { { id, slot (inventory slot), slotName, gain, pct, where = "bank" | "alt", key, name } } biggest first; empty while planning an alt
function LV.Elsewhere(level)
    if alt then return {} end
    level = level or LV.PlayerLevel()
    local cls, w, d = LV.PlayerClass(), LV.Weights(), LV.DB()
    local bagUp, best = {}, {}
    local function consider(c, where, key, name)
        local g, pct, inv = LV.GainOf(c)
        if not inv or not isUp(g) then return end
        if where == "bag" then bagUp[inv] = true; return end
        local cur = best[inv]
        if not cur or g > cur.gain then
            best[inv] = { id = c.id, slot = inv, slotName = slotName(inv), gain = g, pct = pct, where = where, key = key, name = name }
        end
    end
    for _, c in ipairs(owned()) do
        if (c.lvl or 1) <= level then
            local x = {}
            for k, v in pairs(c) do x[k] = v end
            x.score = score(c.stats, c.slot, w)
            consider(x, c.loc == "bank" and "bank" or "bag")
        end
    end
    local C = ns.Chars
    for _, a in ipairs(C and C.Mailable and C.Mailable(true) or {}) do
        local name = shortName(a.e, a.key)
        local seen = {}
        for _, where in ipairs({ "bags", "bank" }) do
            for _, x in ipairs(type(a.e[where]) == "table" and a.e[where] or {}) do
                local id = tonumber(x[1])
                local rec = id and not seen[id] and d[id]
                if rec and rec.lvl <= level and legal(rec, cls, level) and mailable(id) then
                    seen[id] = true
                    consider({ id = id, slot = rec.slot, stats = rec.stats, score = score(rec.stats, rec.slot, w) }, "alt", a.key, name)
                end
            end
        end
    end
    local out = {}
    for inv, r in pairs(best) do if not bagUp[inv] then out[#out + 1] = r end end
    table.sort(out, function(x, y)
        local px, py = x.pct or x.gain, y.pct or y.gain
        if px ~= py then return px > py end
        return x.slot < y.slot
    end)
    return out
end

---------------------------------------------------------------- Gear Planner rows
local T = {}

-- flat list: a row per slot (best now; an expanded slot adds its top 5), then a "Soon" header and a row per slot with a soon item
function LV.Flat(rows, level, expanded)
    local flat, cands = {}, nil
    for _, r in ipairs(rows) do
        flat[#flat + 1] = { kind = "now", row = r }
        if expanded and expanded[tostring(r.slot)] then
            cands = cands or LV.Candidates(level, LV.PlayerClass()) -- once per refresh, shared by every expanded slot
            local list = LV.SlotList(r.slot, level, 5, cands)
            if #list == 0 then flat[#flat + 1] = { kind = "header", note = true, text = L["Nothing better at your level"] } end
            for _, c in ipairs(list) do flat[#flat + 1] = { kind = "cand", row = r, cand = c } end
        end
    end
    local soon = {}
    for _, r in ipairs(rows) do if r.soon then soon[#soon + 1] = { kind = "soon", row = r } end end
    if #soon > 0 then
        flat[#flat + 1] = { kind = "header", text = string.format(L["Soon (levels %d-%d)"], level + 1, level + SOON) }
        for _, s in ipairs(soon) do flat[#flat + 1] = s end
    end
    return flat
end

-- "+4.0 (+1.2% gear)": the gain and its share of your whole gear value
local function valueText(g, slotPct)
    local pct = LV.GearPct(g)
    if pct then return string.format("%+.1f (%+.1f%%)", g, pct) end
    return gainText(g, slotPct)
end

-- source, then markers: in the plan's set (star), set piece "Set: Name (2 owned)"
local function candSub(c)
    local s = (c.src and c.src ~= "") and c.src or L["Source unknown"]
    local name, n = LV.SetInfo(c.set)
    if name then s = s .. " · " .. string.format(L["Set: %s (%d owned)"], name, n) end
    return s
end

LV.ValueText, LV.CandSub = valueText, candSub -- the Gear Planner's rows (Planner.lua)

-- F260: the rank table (best mana efficiency per known spell rank) for the Level page block; text lines, cheap until asked
function LV.RankTable(sort) local SE = ns.SpellEff; return SE and SE.Table(SE.KnownIDs(), sort) or {} end
function LV.RankLines(sort) local SE = ns.SpellEff; return SE and SE.TableText(SE.KnownIDs(), sort) or { "No mana spells with a readable amount." } end

-- the Gear Planner page (Planner.lua draws it)
function LV.TabRefresh() T.count = nil; if ns.Planner and ns.Planner.Refresh then ns.Planner.Refresh() end end

-- upgrades you can wear at your level (page list count); cached until gear, bags or the plan change
function LV.Count()
    local level = LV.PlayerLevel()
    if not T.count or T.countLvl ~= level then
        local n = 0
        for _, r in ipairs(LV.Rows(level)) do if r.best then n = n + 1 end end
        T.count, T.countLvl = tostring(n), level
    end
    return T.count
end

---------------------------------------------------------------- events
if ns.On then
    local function drop() invalidate(); T.count = nil end
    ns.On("GEAR", drop); ns.On("OWNED", drop); ns.On("PLAN", drop)
end
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LEVEL_UP", "CHARACTER_POINTS_CHANGED", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Level.OnEvent", function(_, ev, arg1)
        if ev == "PLAYER_LEVEL_UP" then levelOverride = tonumber(NS(arg1)); invalidate()
            if ns.UI and ns.UI.Refresh then ns.UI.Refresh() end
        elseif ev == "CHARACTER_POINTS_CHANGED" then invalidate() -- talents pick the default weights
        elseif ev == "GET_ITEM_INFO_RECEIVED" or ev == "ITEM_DATA_LOAD_RESULT" then LV.OnItemLoaded(tonumber(NS(arg1)))
        end
    end))
end
local U = ns.UI
if U and U.AddTab and ns.Panels and ns.Panels.NewList then U.AddTab("level", L["Gear Planner"], function(pane) ns.Planner.Build(pane) end, LV.TabRefresh, LV.Count) end
