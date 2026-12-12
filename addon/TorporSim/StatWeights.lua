-- TorporSim: the stat weights editor (4.20 F239; clean-room specs naowh-stat-weights 3/4/6/10 and blackthornes-equipment 4).
-- Per-spec default weights (28: 27 talent trees + the druid's Feral Tank), named profiles per spec that store ONLY the values that differ
-- from the default (so a later default tuning still reaches players who never touched that stat), six spell-school weights, per-weapon-type
-- multipliers (0 excludes the type), our own export string `TSW1:<class>.<spec>:stat=value,...`, import of a Pawn scale or a wowsims EP
-- export, export as a Pawn scale, the "all specs" tooltip lines and the Weights page in the Gear tab. The active profile drives
-- Level.lua (LV.Weights / LV.SpecWeights / LV.Mult), so every score, upgrade line and mark follows it.
-- Privacy: weights are personal. They live in TorporSimDB.weights on this computer, are never sent anywhere, never reach John (his tools
-- only report counts and need the player's click to change anything) and never go into training rows.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local SW = {}
ns.StatWeights = SW

local LV = ns.Level
SW.MAX_PROFILES, SW.NAME_MAX, SW.IMPORT_MAX, SW.VALUE_MAX, SW.MULT_MAX = 12, 24, 4000, 1000, 10
SW.PLACEHOLDER = true -- the per-spec tweaks below are hand-tuned until the wowsims stat-weight runs (about 28) replace them (spec section 7)
local EPS = 1e-9
local DEFAULT_NAME, NEW_NAME = "default", "My weights"

-- stats a weight can name, in page order: key, label (ASCII only: the game font lacks some symbols)
local STATS = { { "str", "Strength" }, { "agi", "Agility" }, { "sta", "Stamina" }, { "int", "Intellect" }, { "spi", "Spirit" },
    { "ap", "Attack power" }, { "rap", "Ranged attack power" }, { "sp", "Spell power" }, { "healing", "Healing" },
    { "arcane", "Arcane damage" }, { "fire", "Fire damage" }, { "frost", "Frost damage" }, { "shadow", "Shadow damage" },
    { "nature", "Nature damage" }, { "holy", "Holy damage" }, { "hit", "Hit" }, { "crit", "Crit" }, { "haste", "Haste" },
    { "expertise", "Expertise" }, { "mp5", "Mana per 5 s" }, { "armor", "Armor" }, { "defense", "Defense" }, { "dodge", "Dodge" },
    { "parry", "Parry" }, { "block", "Block" }, { "blockValue", "Block value" }, { "dps", "Weapon dps" }, { "rangedDps", "Ranged dps" } }
local VALID, LABEL = {}, {}
for _, s in ipairs(STATS) do VALID[s[1]], LABEL[s[1]] = true, s[2] end
SW.STATS = STATS
local SCHOOLS = { "arcane", "fire", "frost", "shadow", "nature", "holy" }
SW.SCHOOLS = SCHOOLS
-- weapon (and off-hand / ranged) types a multiplier can name
local KINDS = { "axe", "dagger", "fist", "mace", "polearm", "staff", "sword", "shield", "offhand", "bow", "crossbow", "gun", "thrown", "wand" }
local KIND_OK = {}
for _, k in ipairs(KINDS) do KIND_OK[k] = true end
SW.KINDS = KINDS

local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = v end return o end
local function okNum(v, max) return type(v) == "number" and v == v and v >= 0 and v <= (max or SW.VALUE_MAX) end
local function cap(s) return (tostring(s):gsub("^%l", string.upper)) end

---------------------------------------------------------------- specs and keys
local function slug(name) return (name:lower():gsub("[^%w]+", "_")) end
local function specName(cls, idx) return LV and LV.SpecNameAt and LV.SpecNameAt(cls, idx) end
-- "shaman.enhancement" | nil for an unknown class or index
function SW.Key(cls, idx)
    local n = specName(cls, tonumber(idx))
    return n and (cls .. "." .. slug(n)) or nil
end
local INDEX = {} -- key -> { cls, idx, name }
local ORDER = {} -- every key, class by class in tree order
do
    local classes = {}
    for cls in pairs(LV.Trees) do classes[#classes + 1] = cls end
    table.sort(classes)
    for _, cls in ipairs(classes) do
        for idx = 1, #LV.Trees[cls] + (cls == "druid" and 1 or 0) do
            local key = SW.Key(cls, idx)
            INDEX[key] = { cls = cls, idx = idx, name = specName(cls, idx), key = key }
            ORDER[#ORDER + 1] = key
        end
    end
end
function SW.AllKeys() return copy(ORDER) end
-- the specs of a class: { { idx, name, key } } in tree order (druids have a 4th: Feral Tank)
function SW.Specs(cls)
    local out = {}
    for _, k in ipairs(ORDER) do local e = INDEX[k]; if e.cls == cls then out[#out + 1] = { idx = e.idx, name = e.name, key = k } end end
    return out
end
function SW.Info(key) return INDEX[key] end

---------------------------------------------------------------- default weights
-- Hand-tuned placeholders on top of the role tables Level.lua already uses (melee, tank, hunter, caster, healer). A nil/false value
-- removes the stat. Rules: no negative weights, Fury hit above Arms hit (two weapons miss more), hunters weigh ranged attack power over
-- melee, tanks keep survival stats, casters weigh their own school(s).
local SURVIVAL = { sta = 0.5, armor = 0.02, defense = 3, dodge = 14, parry = 14, block = 6, blockValue = 0.3 }
local TUNE = {
    ["warrior.arms"] = { hit = 12 },
    ["warrior.protection"] = SURVIVAL,
    ["paladin.protection"] = SURVIVAL,
    ["druid.feral_tank"] = { agi = 2, str = 1, sta = 1, armor = 0.03, defense = 3, dodge = 14, dps = 1 },
    ["druid.feral"] = { agi = 2, dps = 1 },
    ["rogue.assassination"] = { str = 1, agi = 2 }, ["rogue.combat"] = { str = 1, agi = 2 }, ["rogue.subtlety"] = { str = 1, agi = 2 },
    ["hunter.beast_mastery"] = { rap = 1, ap = 0.5 }, ["hunter.marksmanship"] = { rap = 1, ap = 0.4, crit = 16 }, ["hunter.survival"] = { rap = 1, ap = 0.5, agi = 2.5 },
    ["shaman.elemental"] = { nature = 0.6, fire = 0.3, frost = 0.1 },
    ["mage.arcane"] = { arcane = 1 }, ["mage.fire"] = { fire = 1 }, ["mage.frost"] = { frost = 1 },
    ["warlock.affliction"] = { shadow = 0.8, fire = 0.2 }, ["warlock.demonology"] = { shadow = 0.5, fire = 0.5 },
    ["warlock.destruction"] = { fire = 0.8, shadow = 0.2 },
    ["priest.shadow"] = { shadow = 1 },
    ["druid.balance"] = { nature = 0.5, arcane = 0.5 },
}
local DEF = {}
local function defaultOf(key)
    local e = INDEX[key]
    if not e then return nil end
    if DEF[key] then return DEF[key] end
    local role = (LV.ROLE[e.cls] or {})[e.idx] or (e.cls == "druid" and e.idx == 4 and "tank") or "melee"
    local w = copy(LV.DEFAULTS[role] or LV.DEFAULTS.melee)
    for stat, v in pairs(TUNE[key] or {}) do w[stat] = v or nil end
    for stat, v in pairs(w) do if not (VALID[stat] and okNum(v)) then w[stat] = nil end end -- no negatives, nothing odd
    DEF[key] = w
    return w
end
-- a copy of the built-in weights of a spec | nil
function SW.Default(key) local d = defaultOf(key); return d and copy(d) or nil end

---------------------------------------------------------------- storage: TorporSimDB.weights[key] = { use, profiles = { name = { stat = v } }, mult = { kind = v } }
local gen = 0
local function dbRoot() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
local function entry(key) -- read only: the stored entry or nil (never creates)
    local d = _G.TorporSimDB
    local w = type(d) == "table" and d.weights
    local e = type(w) == "table" and w[key]
    return type(e) == "table" and e or nil
end
local function ensure(key)
    local d = dbRoot()
    if type(d.weights) ~= "table" then d.weights = {} end
    local e = d.weights[key]
    if type(e) ~= "table" then e = {}; d.weights[key] = e end
    if type(e.profiles) ~= "table" then e.profiles = {} end
    if type(e.use) ~= "string" then e.use = DEFAULT_NAME end
    return e
end
local function prune(key)
    local d = _G.TorporSimDB
    local e = type(d) == "table" and type(d.weights) == "table" and d.weights[key]
    if type(e) ~= "table" then return end
    local used = type(e.profiles) == "table" and next(e.profiles) ~= nil
    local m = type(e.mult) == "table" and next(e.mult) ~= nil
    if not used and not m then d.weights[key] = nil end
    if next(d.weights) == nil then d.weights = nil end
end
local batch = 0 -- SW.Import: many writes, one refresh
local function changed()
    if batch > 0 then return end
    gen = gen + 1
    if LV and LV.WeightsChanged then LV.WeightsChanged() end
end

local function profileOf(e)
    if not e or type(e.profiles) ~= "table" then return nil, DEFAULT_NAME end
    local p = e.profiles[e.use]
    if e.use ~= DEFAULT_NAME and type(p) == "table" then return p, e.use end
    return nil, DEFAULT_NAME
end
-- the name of the profile in use ("default" = the built-in weights)
function SW.Profile(key) local _, n = profileOf(entry(key)); return n end
function SW.Profiles(key)
    local e, out = entry(key), {}
    if e and type(e.profiles) == "table" then for n, p in pairs(e.profiles) do if type(n) == "string" and type(p) == "table" then out[#out + 1] = n end end end
    table.sort(out)
    return out
end
-- the stored differences of the profile in use (a copy, valid entries only)
function SW.Changes(key)
    local p, out = profileOf(entry(key)), {}
    for stat, v in pairs(p or {}) do if VALID[stat] and okNum(v) then out[stat] = v end end
    return out
end

local WCACHE = {}
-- the weights of a spec in force: the built-in ones with the profile's changes on top; generic spell power counts at least as much as the
-- sum of the school weights (blackthornes). nil for an unknown spec. Cached until a change; the table is read-only for callers.
function SW.Weights(key)
    local def = defaultOf(key)
    if not def then return nil end
    local e = entry(key)
    local c = WCACHE[key]
    if c and c.gen == gen and c.e == e then return c.w end
    local w = copy(def)
    for stat, v in pairs(SW.Changes(key)) do w[stat] = v end
    local sum = 0
    for _, s in ipairs(SCHOOLS) do sum = sum + (w[s] or 0) end
    -- the floor is for the built-in sp only: a spell power weight the player set (even 0) stays as typed
    if sum > 0 and (w.sp or 0) < sum and SW.Changes(key).sp == nil then w.sp = sum end
    WCACHE[key] = { gen = gen, e = e, w = w }
    return w
end

-- plain text name: colour/link escapes and control characters out, ASCII word characters only, 24 long
local function cleanName(s)
    s = tostring(s or "")
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h", ""):gsub("|h", ""):gsub("|T.-|t", "")
    s = s:gsub("[%c]", " "):gsub("[^%w _%-%.]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    s = s:sub(1, SW.NAME_MAX):gsub(" $", "")
    return s ~= "" and s or "Profile"
end
SW.CleanName = cleanName
local function uniqueName(e, want)
    local base, n = cleanName(want), 1
    if base:lower() == DEFAULT_NAME then base = "Custom" end
    local name = base
    while type(e.profiles[name]) == "table" do
        n = n + 1
        local suffix = " " .. n
        name = base:sub(1, SW.NAME_MAX - #suffix) .. suffix
    end
    return name
end

-- a new empty profile (it starts from the default), now in use -> its name | nil, why
function SW.NewProfile(key, name)
    if not INDEX[key] then return nil, "unknown spec" end
    local e = ensure(key)
    local n = 0
    for _ in pairs(e.profiles) do n = n + 1 end
    if n >= SW.MAX_PROFILES then prune(key); return nil, "too many profiles" end
    name = uniqueName(e, name or NEW_NAME)
    e.profiles[name], e.use = {}, name
    changed()
    return name
end
function SW.UseProfile(key, name)
    if not INDEX[key] then return false end
    if name == DEFAULT_NAME then
        local e = entry(key)
        if e then e.use = DEFAULT_NAME end
        changed()
        return true
    end
    local e = entry(key)
    if not (e and type(e.profiles) == "table" and type(e.profiles[name]) == "table") then return false end
    e.use = name
    changed()
    return true
end
function SW.DeleteProfile(key, name)
    local e = entry(key)
    if not (e and type(e.profiles) == "table" and type(e.profiles[name]) == "table") then return false end
    e.profiles[name] = nil
    if e.use == name then e.use = DEFAULT_NAME end
    prune(key)
    changed()
    return true
end

-- set one weight of the profile in use (a new "My weights" profile when the built-in ones are in use). A value equal to the default
-- stores nothing. -> true | false, why
function SW.Set(key, stat, value)
    local def = defaultOf(key)
    if not def then return false, "unknown spec" end
    if not VALID[stat] then return false, "unknown stat" end
    if not okNum(value) then return false, "value out of range" end
    local same = math.abs(value - (def[stat] or 0)) <= EPS
    local e = entry(key)
    local p = profileOf(e)
    if not p then
        if same then return true end -- nothing to store
        local name = SW.NewProfile(key, NEW_NAME)
        if not name then return false, "too many profiles" end
        p = ensure(key).profiles[name]
    end
    if same then p[stat] = nil else p[stat] = value end
    changed()
    return true
end
-- back to the built-in weights of the spec (profiles stay)
function SW.ResetDefault(key) return SW.UseProfile(key, DEFAULT_NAME) end

---------------------------------------------------------------- weapon-type multipliers (per spec, shared by all its profiles; 0 excludes the type)
function SW.Mult(key, kind)
    local e = entry(key)
    local m = e and type(e.mult) == "table" and e.mult[kind]
    return okNum(m, SW.MULT_MAX) and m or 1
end
function SW.SetMult(key, kind, v)
    if not INDEX[key] or not KIND_OK[kind] or not okNum(v, SW.MULT_MAX) then return false end
    local e = entry(key)
    if math.abs(v - 1) <= EPS then
        if e and type(e.mult) == "table" then e.mult[kind] = nil; if next(e.mult) == nil then e.mult = nil end end
        prune(key)
    else
        e = ensure(key)
        if type(e.mult) ~= "table" then e.mult = {} end
        e.mult[kind] = v
    end
    changed()
    return true
end

---------------------------------------------------------------- options (TorporSimDB.weightsOpt; replacedPct is Settings'; F238)
local OPTS = { every_spec = true }
function SW.Opt(k)
    local d = _G.TorporSimDB
    local o = type(d) == "table" and d.weightsOpt
    return type(o) == "table" and o[k] == true and OPTS[k] == true or false
end
function SW.SetOpt(k, v)
    if not OPTS[k] then return false end
    local d = dbRoot()
    if v == true then
        if type(d.weightsOpt) ~= "table" then d.weightsOpt = {} end
        d.weightsOpt[k] = true
    elseif type(d.weightsOpt) == "table" then
        d.weightsOpt[k] = nil
        if next(d.weightsOpt) == nil then d.weightsOpt = nil end
    else d.weightsOpt = nil end
    return true
end

---------------------------------------------------------------- import
-- wowsims EP names (lower case) -> our key; the melee and spell variants of one stat are summed
local WOW = { strength = "str", agility = "agi", stamina = "sta", intellect = "int", spirit = "spi", attackpower = "ap", meleeattackpower = "ap",
    rangedattackpower = "rap", spellpower = "sp", spelldamage = "sp", healingpower = "healing", healing = "healing",
    hit = "hit", hitrating = "hit", meleehitrating = "hit", rangedhitrating = "hit", spellhitrating = "hit",
    crit = "crit", critrating = "crit", meleecritrating = "crit", rangedcritrating = "crit", spellcritrating = "crit",
    haste = "haste", hasterating = "haste", meleehasterating = "haste", spellhasterating = "haste", rangedhasterating = "haste",
    expertise = "expertise", expertiserating = "expertise", mp5 = "mp5", armor = "armor", defense = "defense", defenserating = "defense",
    dodge = "dodge", dodgerating = "dodge", parry = "parry", parryrating = "parry", block = "block", blockrating = "block",
    blockvalue = "blockValue", dps = "dps", weapondps = "dps", meleedps = "dps", mainhanddps = "dps", offhanddps = "dps", rangeddps = "rangedDps" }
for _, sch in ipairs(SCHOOLS) do WOW[sch .. "spellpower"], WOW[sch .. "spelldamage"] = sch, sch end
for k, v in pairs(LV.UNPAWN or {}) do if WOW[k:lower()] == nil then WOW[k:lower()] = v end end

-- one value of an import: valid weights only (finite, 0..1000); -> number | nil
local function goodValue(v) v = tonumber(v); return okNum(v) and v or nil end

-- '( Tool: v1: "name": Class=Mage, A=1, ... )' -> tool, name, body | nil
local function bracket(s)
    local tool, name, body = s:match('^%s*%(%s*(%w+)%s*:%s*v1%s*:%s*"([^"]*)"%s*:%s*(.-)%s*%)%s*$')
    if tool then return tool, name, body end
end

-- parse any accepted text -> { key =, name =, stats = { stat = v }, mult = { kind = v }, dropped = n, class = } | nil, why
local function parse(text, key)
    if type(text) ~= "string" or text == "" then return nil, "nothing to import" end
    if #text > SW.IMPORT_MAX then return nil, "text too long" end
    local ownKey, body = text:match("^%s*TSW1:([%w_]+%.[%w_]+):([^\n\r]*)%s*$")
    local out = { stats = {}, mult = {}, dropped = 0 }
    if ownKey then
        if not INDEX[ownKey] then return nil, "unknown spec" end
        out.key, out.name = ownKey, "Imported"
        for k, v in (body .. ","):gmatch("%s*([%w_]+)%s*=%s*([^,%s]*)%s*,") do
            local kind = k:match("^x_(.+)$")
            local n = tonumber(v)
            if kind then
                if KIND_OK[kind] and okNum(n, SW.MULT_MAX) then out.mult[kind] = n else out.dropped = out.dropped + 1 end
            elseif VALID[k] and goodValue(n) then out.stats[k] = n
            else out.dropped = out.dropped + 1 end
        end
        out.empty = next(out.stats) == nil and next(out.mult) == nil and out.dropped == 0 -- an export of an unchanged spec: the default
    else
        local tool, name, b = bracket(text)
        if not tool then return nil, "not a weights string" end
        if not key or not INDEX[key] then return nil, "no spec to import into" end
        out.key, out.name = key, cleanName(name)
        local raw, cls = {}, nil
        out.named = {} -- stats the text names, valid or not
        if tool:lower() == "pawn" then local _, pcls = LV.ParsePawn(text); cls = pcls end -- the Pawn reader the plan import uses
        for k, v in b:gmatch("(%w+)%s*=%s*([^,%s]+)") do -- every key of the text, Pawn's and wowsims' names alike
            local lk = k:lower()
            if lk == "class" then cls = v:lower()
            elseif WOW[lk] then
                out.named[WOW[lk]] = true
                local n = goodValue(v) -- negative, non-finite or huge parts are dropped before the variants are summed
                if n == nil then out.dropped = out.dropped + 1
                else raw[WOW[lk]] = (raw[WOW[lk]] or 0) + n end
            else out.dropped = out.dropped + 1 end -- unknown key
        end
        if cls and cls ~= "" and cls ~= INDEX[key].cls then return nil, "class mismatch" end
        for stat, v in pairs(raw) do
            if VALID[stat] and goodValue(v) then out.stats[stat] = v else out.dropped = out.dropped + 1 end
        end
        if next(out.stats) == nil then return nil, "no weights in the text" end
        -- a scale's missing stats are worth 0 (Pawn's meaning): zero every stat with a built-in weight the text does not name
        local school = false
        for _, sc in ipairs(SCHOOLS) do if out.named[sc] then school = true end end
        for stat, d in pairs(defaultOf(key)) do
            if d ~= 0 and not out.named[stat] and out.stats[stat] == nil and not (stat == "sp" and school) then out.stats[stat] = 0 end
        end
    end
    return out
end

-- import into a new profile of `key` (TSW1 strings name their own spec) and use it -> true, { key, name, n, dropped } | nil, why
function SW.Import(text, key)
    local r, why = parse(text, key)
    if not r then return nil, why end
    if r.empty then SW.ResetDefault(r.key); return true, { key = r.key, name = DEFAULT_NAME, n = 0, dropped = 0 } end
    local name, n = nil, 0
    batch = batch + 1
    local ok, err = pcall(function()
        name = SW.NewProfile(r.key, r.name)
        if not name then return end
        for stat, v in pairs(r.stats) do
            if SW.Set(r.key, stat, v) then n = n + 1 end
        end
        for kind, v in pairs(r.mult) do SW.SetMult(r.key, kind, v) end
    end)
    batch = batch - 1 -- always, also after an error
    changed()
    if not ok then return nil, "import failed" end
    if not name then return nil, "too many profiles" end
    return true, { key = r.key, name = name, n = n, dropped = r.dropped }
end

---------------------------------------------------------------- export
-- our own string: only the changed values and multipliers of the spec
function SW.ExportTSW1(key)
    if not INDEX[key] then return nil end
    local ch, parts = SW.Changes(key), {}
    for _, s in ipairs(STATS) do if ch[s[1]] then parts[#parts + 1] = string.format("%s=%.10g", s[1], ch[s[1]]) end end
    for _, k in ipairs(KINDS) do
        local m = SW.Mult(key, k)
        if m ~= 1 then parts[#parts + 1] = string.format("x_%s=%.10g", k, m) end
    end
    return "TSW1:" .. key .. ":" .. table.concat(parts, ",")
end
-- a Pawn scale: three decimals, no exponent, zero stats omitted; hit stands for hit and spell hit (one key)
function SW.ExportPawn(key)
    local e, w = INDEX[key], SW.Weights(key)
    if not (e and w) then return nil end
    local rev, items = {}, {}
    for pk, stat in pairs(LV.UNPAWN) do rev[stat] = pk end
    for stat, v in pairs(w) do
        local pk, txt = rev[stat], string.format("%.3f", v)
        if pk and tonumber(txt) ~= 0 and v < 1e12 then items[#items + 1] = pk .. "=" .. txt end
    end
    table.sort(items)
    return string.format('( Pawn: v1: "TorporSim %s": Class=%s, %s )', e.name, cap(e.cls), table.concat(items, ", "))
end

---------------------------------------------------------------- all specs: tooltip lines
-- one entry per spec of your class that gains from the item: { spec, key, pct, own }, own spec first then the tree order
function SW.SpecLines(id)
    local out = {}
    id = tonumber(id)
    local rec = id and LV and LV.DB()[id]
    if not rec then return out end
    local cls, level = LV.PlayerClass(), LV.PlayerLevel()
    if not LV.Legal(rec, cls, math.max(level, rec.lvl)) then return out end
    local cur = LV.SpecIndex()
    local list = {}
    for _, s in ipairs(SW.Specs(cls)) do if s.idx == cur then table.insert(list, 1, s) else list[#list + 1] = s end end
    local function eval() -- under the weights in force
        local c = { id = rec.id, slot = rec.slot, stats = rec.stats, score = LV.Score(rec.stats, rec.slot, LV.Weights()) * LV.Mult(rec.kind) }
        local g = LV.GainOf(c)
        local pct = g and LV.GearPct(g)
        return g, pct
    end
    for _, s in ipairs(list) do
        local own = s.idx == cur
        local g, pct
        if own then g, pct = eval()
        else g, pct = LV.WithWeights(s.key, SW.Weights(s.key), s.idx, eval) end
        if pct and pct >= LV.MIN_PCT then out[#out + 1] = { spec = s.name, key = s.key, pct = pct, own = own, gain = g } end
    end
    return out
end
-- Tooltip.lua's collector: { { text, r, g, b, weight } } (only with the option "All specs" on)
function SW.TipLines(id)
    local out = {}
    if not SW.Opt("every_spec") then return out end
    for _, x in ipairs(SW.SpecLines(id)) do
        local r, g, b = 0.4, 0.8, 1
        if x.own then r, g, b = 0.2, 1, 0.2 end
        out[#out + 1] = { string.format(L["%s %+.1f%%"], x.spec, x.pct), r, g, b, 2 }
    end
    return out
end

---------------------------------------------------------------- the page
local function weaponKinds(cls)
    local seen, out = {}, {}
    for _, tbl in ipairs({ LV.W[cls] or {}, LV.RANGED[cls] or {} }) do for k in pairs(tbl) do seen[k] = true end end
    for _, k in ipairs(KINDS) do if seen[k] then out[#out + 1] = k end end
    return out
end
-- what the page shows for a spec: rows (stat, label, value, default, changed, frac), weapon types, profile names, the option
function SW.PageModel(key, all)
    local e, def = INDEX[key], defaultOf(key)
    if not (e and def) then return nil end
    local w, ch = SW.Weights(key), SW.Changes(key)
    local rows, top = {}, 0
    for _, s in ipairs(STATS) do
        local k = s[1]
        if all or def[k] ~= nil or ch[k] ~= nil or w[k] ~= nil then
            rows[#rows + 1] = { stat = k, label = s[2], value = w[k] or 0, default = def[k] or 0, changed = ch[k] ~= nil }
            top = math.max(top, w[k] or 0)
        end
    end
    for _, r in ipairs(rows) do r.frac = top > 0 and math.min(1, r.value / top) or 0 end
    local mults = {}
    for _, k in ipairs(weaponKinds(e.cls)) do mults[#mults + 1] = { kind = k, label = cap(k), value = SW.Mult(key, k) } end
    return { key = key, cls = e.cls, specName = e.name, profile = SW.Profile(key), profiles = SW.Profiles(key), rows = rows, mults = mults,
        every_spec = SW.Opt("every_spec"), exportable = true }
end

local V -- the page: { pane, key, all, rows = {...} }
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function currentKey()
    return SW.Key(LV.PlayerClass(), LV.SpecIndex())
end
local function say(msg) if V and V.status then V.status:SetText((msg and msg ~= "") and msg or L["Weights stay on this computer. Defaults are hand-tuned placeholders until the sim runs."]) end end -- idle: the note (the page has no room for a line of its own)
local function fmt(v) return (string.format("%.3f", v):gsub("0+$", ""):gsub("%.$", "")) end

function SW.Refresh()
    if not (V and V.pane) then return end
    local m = SW.PageModel(V.key, V.all)
    if not m then return end
    local T = ns.Theme
    V.title:SetText(m.specName)
    V.prof:SetText(string.format(L["Profile: %s"], m.profile))
    V.every:SetText(m.every_spec and L["All specs on tooltips: on"] or L["All specs on tooltips: off"])
    V.more:SetText(V.all and L["Fewer stats"] or L["All stats"])
    V.dl:SetEnabled(m.profile ~= "default")
    for i, r in ipairs(V.rows) do
        local d = m.rows[i]
        r.frame:SetShown(d ~= nil)
        if d then
            r.stat = d.stat
            r.label:SetText(d.label)
            r.bar:Set(d.frac, 1)
            r.shown = fmt(d.value)
            if not (r.box.HasFocus and r.box:HasFocus()) then r.box:SetText(r.shown) end
            r.hint:SetText(d.changed and string.format(L["(default %s)"], fmt(d.default)) or "")
            if T and T.SetColor then T.SetColor(r.label, d.changed and T.C.gold or T.C.text) end
        end
    end
    for i, b in ipairs(V.mults) do
        local d = m.mults[i]
        b:SetShown(d ~= nil)
        if d then b.kind = d.kind; b:SetText(d.label .. " " .. fmt(d.value)) end
    end
end

local MULT_STEPS = { 1, 0.5, 0, 2 } -- click cycles: normal, half, excluded, double
local function nextMult(v)
    for i, s in ipairs(MULT_STEPS) do if math.abs(s - v) < EPS then return MULT_STEPS[i % #MULT_STEPS + 1] end end
    return 1
end

-- the Weights page: bars + number fields, profile pick, import / export copy box (no window of its own)
function SW.Build(pane)
    local T = ns.Theme
    if not (T and pane and _G.CreateFrame) then return false end
    local CF = _G.CreateFrame
    V = { pane = pane, key = currentKey() or ORDER[1], all = false, rows = {}, mults = {} }
    V.title = T.Heading(pane, "", 13); V.title:SetPoint("TOPLEFT", 0, -2)
    local specBtn = T.Button(pane, L["Next spec"], 90, function()
        local list = SW.Specs(INDEX[V.key].cls)
        for i, s in ipairs(list) do if s.key == V.key then V.key = list[i % #list + 1].key; break end end
        SW.Refresh()
    end, false, 20); specBtn:SetPoint("TOPLEFT", 150, 0)
    specBtn.tip = L["Edit the weights of another spec of your class"]
    V.prof = T.Button(pane, "", 170, function()
        local names = SW.Profiles(V.key)
        table.insert(names, 1, "default")
        local cur = SW.Profile(V.key)
        for i, n in ipairs(names) do if n == cur then SW.UseProfile(V.key, names[i % #names + 1]); break end end
        SW.Refresh()
    end, false, 20); V.prof:SetPoint("LEFT", specBtn, "RIGHT", 6, 0)
    V.prof.tip = L["Switch between the built-in weights and your saved profiles"]
    local newB = T.Button(pane, L["New"], 50, function() SW.NewProfile(V.key, NEW_NAME); SW.Refresh() end, false, 20); newB:SetPoint("LEFT", V.prof, "RIGHT", 6, 0)
    newB.tip = L["A new profile that starts from the built-in weights"]
    V.dl = T.Button(pane, L["Delete"], 56, function() SW.DeleteProfile(V.key, SW.Profile(V.key)); SW.Refresh() end, false, 20); V.dl:SetPoint("LEFT", newB, "RIGHT", 4, 0)
    V.dl.tip = L["Delete the profile in use"]
    local rst = T.Button(pane, L["Default"], 60, function() SW.ResetDefault(V.key); SW.Refresh() end, false, 20); rst:SetPoint("LEFT", V.dl, "RIGHT", 4, 0)
    rst.tip = L["Use the built-in weights (your profiles stay)"]
    -- stat rows: two columns, label + bar + number field + the default when changed
    local COLS, PER = 2, 14
    for i = 1, #STATS do
        local col, row = math.floor((i - 1) / PER), (i - 1) % PER
        local f = CF("Frame", nil, pane)
        f:SetSize(310, 18); f:SetPoint("TOPLEFT", col * 320, -30 - row * 20)
        local r = { frame = f }
        r.label = T.Text(f, "", T.C.text); r.label:SetPoint("LEFT", 0, 0); r.label:SetWidth(112); r.label:SetWordWrap(false)
        r.bar = T.Bar(f, 70, 6); r.bar:SetPoint("LEFT", 116, 0)
        local ok, box = pcall(CF, "EditBox", nil, f, "InputBoxTemplate")
        if not ok then box = CF("EditBox", nil, f) end
        box:SetSize(46, 16); box:SetPoint("LEFT", 192, 0); box:SetAutoFocus(false)
        pc(box.SetMaxLetters, box, 9)
        local function commit(self)
            if self:GetText() == r.shown then return end -- untouched: no phantom profile
            local n = tonumber(self:GetText())
            if r.stat and n then
                local ok2, why = SW.Set(V.key, r.stat, n)
                if not ok2 then say(L["That value is not allowed: use 0 to 1000"]) else say("") end
            end
            SW.Refresh()
        end
        box:SetScript("OnEnterPressed", function(self) commit(self); self:ClearFocus() end)
        box:SetScript("OnEditFocusLost", commit)
        box:SetScript("OnEscapePressed", function(self) self:SetText(r.shown or ""); self:ClearFocus() end)
        r.box = box
        r.hint = T.Text(f, "", T.C.muted); r.hint:SetPoint("LEFT", box, "RIGHT", 6, 0)
        V.rows[i] = r
    end
    V.more = T.Button(pane, "", 90, function() V.all = not V.all; SW.Refresh() end, false, 18); V.more:SetPoint("TOPLEFT", 0, -30 - PER * 20)
    V.more.tip = L["Show every stat, also the ones the spec does not use"]
    -- weapon types: click cycles normal / half / excluded / double
    local mh = T.Text(pane, L["Weapon types (click: 1, 0.5, 0 = skip, 2)"], T.C.muted); mh:SetPoint("TOPLEFT", 100, -30 - PER * 20 - 3)
    for i = 1, #KINDS do
        local b = T.Button(pane, "", 92, function(self)
            if self.kind then SW.SetMult(V.key, self.kind, nextMult(SW.Mult(V.key, self.kind))); SW.Refresh() end
        end, false, 18)
        b:SetPoint("TOPLEFT", ((i - 1) % 7) * 96, -30 - PER * 20 - 20 - math.floor((i - 1) / 7) * 18)
        b.tip = L["Multiplier for this weapon type: 0 leaves it out of the suggestions"]
        V.mults[i] = b
    end
    -- import / export copy box (also the place to paste a Pawn scale or a wowsims export)
    local y = -30 - PER * 20 - 20 - 2 * 18 - 4
    local boxF = CF("EditBox", nil, pane, "BackdropTemplate")
    boxF:SetPoint("TOPLEFT", 0, y); boxF:SetPoint("RIGHT", pane, "RIGHT", 0, 0); boxF:SetHeight(32)
    boxF:SetAutoFocus(false)
    if boxF.SetMultiLine then boxF:SetMultiLine(true) end
    pc(boxF.SetFontObject, boxF, "GameFontHighlightSmall")
    pc(boxF.SetTextInsets, boxF, 6, 6, 4, 4)
    pc(boxF.SetMaxLetters, boxF, SW.IMPORT_MAX)
    T.Backdrop(boxF, T.C.bg, T.C.border)
    boxF:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    V.box = boxF
    local function btn(label, x, tip, fn)
        local b = T.Button(pane, label, 120, fn, false, 20); b:SetPoint("TOPLEFT", x, y - 36); b.tip = tip
        return b
    end
    btn(L["Import"], 0, L["Paste a TorporSim string, a Pawn scale or a wowsims export above, then click"], function()
        local ok, info = SW.Import(V.box:GetText(), V.key)
        if ok then
            V.key = info.key
            say(string.format(L["Imported %.0f weights as %s"], info.n, info.name) .. (info.dropped > 0 and (" - " .. string.format(L["%.0f values skipped"], info.dropped)) or ""))
        else say(string.format(L["Not imported: %s"], tostring(info))) end
        SW.Refresh()
    end)
    btn(L["Export TorporSim"], 126, L["Put the changed weights of this spec in the box (copy it with Ctrl+C)"], function()
        V.box:SetText(SW.ExportTSW1(V.key) or ""); V.box:HighlightText(); V.box:SetFocus()
    end)
    btn(L["Export Pawn"], 252, L["Put these weights in the box as a Pawn scale"], function()
        V.box:SetText(SW.ExportPawn(V.key) or ""); V.box:HighlightText(); V.box:SetFocus()
    end)
    V.every = T.Button(pane, "", 200, function() SW.SetOpt("every_spec", not SW.Opt("every_spec")); SW.Refresh() end, false, 20)
    V.every:SetPoint("TOPLEFT", 380, y - 36)
    V.every.tip = L["Item tooltips: one line for every spec of your class that gains from the item"]
    V.status = T.Text(pane, "", T.C.muted); V.status:SetPoint("TOPLEFT", 0, y - 58); V.status:SetPoint("RIGHT", pane, "RIGHT", 0, 0); V.status:SetWordWrap(false)
    SW.Refresh()
    return true
end
function SW.PageState() return V end -- tests
-- the page's spec follows the played spec when it opens
function SW.Show(key)
    if V then V.key = key or currentKey() or V.key; SW.Refresh() end
end

local U = ns.UI
if U and U.AddTab then
    U.AddTab("weights", L["Weights"], function(pane) SW.Build(pane) end, function() SW.Show() end)
end

return SW
