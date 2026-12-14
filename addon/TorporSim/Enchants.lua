-- TorporSim: best and planned enchant per worn slot (F248; specs naowh-bis-deltas G, blackthornes E27). The best enchant is the one
-- from EnchantData.lua with the highest value for your weights (Level.lua's weight units) that your level can learn; of two equal
-- the cheaper recipe wins. The recipe's skill turns into an advice level through the trainer caps (75/150/225/300 at levels
-- 5/10/20/35; a recipe above 300 is endgame, level 60). Planned enchants live per character (TorporSimCharDB.plannerEnch) and
-- count against the worn enchant on the Gear Planner's stats bar; the score ignores enchants. The worn enchant's stats come from the
-- link's enchant id (GetItemStats leaves them out). Queueing adds the recipe to the craft queue (data only: the player crafts).
-- Slot text on the character frame (Overlay.lua), the tooltip line on worn gear (Tooltip.lua) and John's enchant.* tools
-- (Tools.lua) all read from here. Weapon damage enchant: damage per hit x dps weight / swing speed.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local E = {}
ns.Enchants = E

-- enchantable inventory slots: neck stays until Forever confirms (open question 1 of naowh-bis-deltas)
E.Slots = { [2] = true, [5] = true, [8] = true, [9] = true, [10] = true, [15] = true, [16] = true, [17] = true }
E.ORDER = { 2, 5, 9, 10, 8, 15, 16, 17 }
function E.Enchantable(inv) return E.Slots[inv] == true end

local WEAPON = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_2HWEAPON = true }
-- the word before " - " in an enchant name -> the equip locations it fits (enUS names; the client's own wording is not parsed)
local FIT = { Bracer = { INVTYPE_WRIST = true }, Chest = { INVTYPE_CHEST = true, INVTYPE_ROBE = true }, Cloak = { INVTYPE_CLOAK = true },
    Boots = { INVTYPE_FEET = true }, Gloves = { INVTYPE_HAND = true }, Shield = { INVTYPE_SHIELD = true }, Weapon = WEAPON,
    ["2H Weapon"] = { INVTYPE_2HWEAPON = true }, Necklace = { INVTYPE_NECK = true }, ["Off-Hand"] = { INVTYPE_HOLDABLE = true } }
local LABEL = { str = "Str", agi = "Agi", sta = "Sta", int = "Int", spi = "Spi", ap = "AP", rap = "RAP", mp5 = "MP5", sp = "SP",
    healing = "Heal", defense = "Def", armor = "Armor", dmg = "Dmg" }

local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b = pcall(f, ...)
    if not ok then return nil end
    local NS = ns.NoSecret
    if NS then return NS(a), NS(b) end
    return a, b
end
local function data() return type(ns.EnchantData) == "table" and ns.EnchantData or {} end
local function cdb() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function num(v) return type(v) == "number" and v == v and v or nil end

function E.Reset() end -- the table is read live; kept for callers that swap ns.EnchantData

-- the advice level of a recipe's required skill (trainer caps are game facts)
function E.AdviceLevel(req)
    req = tonumber(req) or 0
    if req <= 75 then return 5 elseif req <= 150 then return 10 elseif req <= 225 then return 20 elseif req <= 300 then return 35 end
    return 60
end

---------------------------------------------------------------- what is worn
local function link(inv) return pc(_G.GetInventoryItemLink, "player", inv) end
local function idOf(l) return type(l) == "string" and tonumber(l:match("item:(%d+)")) or nil end
local function locOf(inv)
    local l = link(inv)
    if not l then return nil end
    local f = (_G.C_Item and _G.C_Item.GetItemInfoInstant) or _G.GetItemInfoInstant
    local ok, _, _, _, loc = pcall(f or function() end, l)
    return ok and type(loc) == "string" and loc or nil
end
-- the enchant id in the worn item's link (field 2), nil when none
function E.WornId(inv)
    local l = link(inv)
    local f = type(l) == "string" and l:match("item:%-?%d+:(%-?%d+)")
    f = tonumber(f)
    return f and f > 0 and f or nil
end
function E.WornStats(inv)
    local e = data()[E.WornId(inv) or -1]
    local out = {}
    for k, v in pairs(e and e.st or {}) do out[k] = v end
    return out
end

---------------------------------------------------------------- value
local function slotWord(name) return type(name) == "string" and name:match("^(.-) %- ") end
function E.Fits(name, loc) local s = FIT[slotWord(name) or ""]; return (s and loc and s[loc]) and true or false end

local function weights() local LV = ns.Level; return LV and LV.Weights and (LV.Weights()) or {} end
-- the weapon swing speed in the slot: the character's own attack speed, else a typical one by hand type (open question: item speed)
local function speedOf(inv, loc)
    local main, off = pc(_G.UnitAttackSpeed, "player")
    local s = inv == 17 and num(off) or (inv == 16 and num(main)) or nil
    if s and s > 0 then return s end
    return loc == "INVTYPE_2HWEAPON" and 3.4 or 2.6
end
local function valueOf(st, w, env, inv, loc)
    local t = 0
    for k, v in pairs(st or {}) do
        if k == "dmg" then
            local sp = num(env.speed) or speedOf(inv, loc)
            t = t + v * (w.dps or 0) / sp
        else t = t + v * (w[k] or 0) end
    end
    return t
end
function E.WornValue(inv, env)
    env = env or E.Env()
    return valueOf(E.WornStats(inv), env.weights, env, inv, locOf(inv))
end

-- the default environment: your level and weights, recipe skill and cost from the guild data and market, strict when the data is there
function E.Env()
    local LV, CB, Q, M = ns.Level, ns.Crafts, ns.Queue, ns.Market
    local cd = CB and CB.Data and pc(CB.Data)
    local bySpell
    local function index()
        if bySpell then return bySpell end
        bySpell = {}
        for _, r in ipairs(type(cd) == "table" and cd.profs and cd.profs.Enchanting and cd.profs.Enchanting.recipes or {}) do if r.s then bySpell[r.s] = r end end
        return bySpell
    end
    return { level = LV and LV.PlayerLevel and LV.PlayerLevel() or 1, weights = weights(), strict = type(cd) == "table",
        req = function(sp) local r = index()[sp]; return r and num(r.req) end,
        cost = function(sp)
            local r = index()[sp]
            local x, total = r and r.r, 0
            if not (x and M and M.Price) then return nil end
            for i = 1, #x - 1, 2 do local p = num(pc(M.Price, x[i])); if not p then return nil end; total = total + p * x[i + 1] end
            return total
        end }
end

-- every enchant that fits what is worn in `inv`, learnable at the env's level, worth something: best first.
-- -> { { id, name, spell, value, req, level, st } }
function E.Candidates(inv, env)
    local out = {}
    if not E.Slots[inv] then return out end
    local loc = locOf(inv)
    if not loc then return out end
    env = env or E.Env()
    local w = env.weights or {}
    for id, e in pairs(data()) do
        if E.Fits(e.n, loc) then
            local req = env.req and env.req(e.sp)
            local lvl = req and E.AdviceLevel(req) or (env.strict and 60 or 0)
            local v = valueOf(e.st, w, env, inv, loc)
            if lvl <= (env.level or 60) and v > 1e-9 then
                out[#out + 1] = { id = id, name = e.n, spell = e.sp, value = v, req = req, level = lvl, st = e.st,
                    cost = env.cost and env.cost(e.sp) or nil }
            end
        end
    end
    table.sort(out, function(a, b)
        if math.abs(a.value - b.value) > 1e-9 then return a.value > b.value end
        if a.cost and b.cost and a.cost ~= b.cost then return a.cost < b.cost end
        if (a.req or 0) ~= (b.req or 0) then return (a.req or 0) < (b.req or 0) end
        return a.id < b.id
    end)
    return out
end
function E.Best(inv, env) return E.Candidates(inv, env)[1] end
-- the best one only when it beats what is worn
function E.Better(inv, env)
    env = env or E.Env()
    local b = E.Best(inv, env)
    if not b or b.id == E.WornId(inv) then return nil end
    if b.value <= E.WornValue(inv, env) + 1e-9 then return nil end
    return b
end

---------------------------------------------------------------- planned enchants (per character)
local function plans() local c = cdb(); if type(c.plannerEnch) ~= "table" then c.plannerEnch = {} end return c.plannerEnch end
-- number = planned enchant id, false = none on purpose, nil = not decided
function E.Planned(inv) return plans()[inv] end
function E.SetPlanned(inv, id)
    if not E.Slots[inv] then return nil end
    if id == nil or id == false then plans()[inv] = id; return id end
    local e = data()[id]
    if not (e and E.Fits(e.n, locOf(inv))) then return nil end -- it must fit what is worn there
    plans()[inv] = id
    return id
end
function E.ClearPlanned() cdb().plannerEnch = {} end
-- the stats the planned enchants add against the worn ones: { stat = delta }
-- a plan only stands while its enchant fits what is worn in the slot
local function stands(inv, id)
    local e = type(id) == "number" and data()[id]
    return e and E.Fits(e.n, locOf(inv)) and true or false
end
-- drop plans that no longer fit (gear changed, slot emptied); "none on purpose" stays. Called on PLAYER_EQUIPMENT_CHANGED.
-- Only a readable link counts: a nil or secret link or an item the client has not loaded (weapon swap) keeps the plan.
function E.Prune()
    for inv, id in pairs(plans()) do
        if type(id) == "number" and locOf(inv) and not stands(inv, id) then plans()[inv] = nil end
    end
end
-- a planned item in the slot (Gear Planner): the item swap owns the stats there
local function itemPlanned(inv) local P = ns.Planner; return P and P.Plan and P.Plan()[inv] ~= nil end
function E.PlannedDelta()
    local out = {}
    for inv, id in pairs(plans()) do
        local e = type(id) == "number" and data()[id]
        if e and not itemPlanned(inv) and stands(inv, id) and E.WornId(inv) ~= id then
            for k, v in pairs(e.st) do out[k] = (out[k] or 0) + v end
            for k, v in pairs(E.WornStats(inv)) do out[k] = (out[k] or 0) - v end
        end
    end
    return out
end

-- the planned-enchants stack (4.21 P5.10): one row per decided slot, saying whether the plan differs from what is worn.
-- "None on purpose" (false) is a decision, not a stack entry. While nothing is planned the view says pending.
function E.StackRows()
    local slots = {}
    for inv, id in pairs(plans()) do if type(id) == "number" then slots[#slots + 1] = inv end end
    table.sort(slots)
    local out = {}
    for _, inv in ipairs(slots) do
        local id = plans()[inv]
        local e = data()[id]
        local worn = E.WornId(inv)
        out[#out + 1] = { inv = inv, slot = locOf(inv), wornId = worn, plannedId = id,
            plannedName = e and e.n, status = worn == id and "worn" or "planned" }
    end
    if #out == 0 then
        out[1] = { k = "step", name = "Enchant stack - pending: data not parsed yet", sub = "", val = "" }
    end
    return out
end

---------------------------------------------------------------- text
-- "+9 Agi": the stat that counts most for these weights
function E.Short(e, env)
    local w, bk, bv = (env and env.weights) or weights(), nil, -1
    local keys = {}
    for k in pairs(e.st) do keys[#keys + 1] = k end
    table.sort(keys)
    for _, k in ipairs(keys) do
        local v = e.st[k] * (k == "dmg" and (w.dps or 0) or (w[k] or 0))
        if v > bv then bk, bv = k, v end
    end
    return string.format("+%.0f %s", e.st[bk], LABEL[bk] or bk)
end
-- what a character-frame slot says (ASCII only; the font lacks the symbols): { text, state } | nil
-- state: "planned" (a planned enchant not worn yet), "missing" (nothing worn, a best exists), "better" (worn one is worse than the best)
function E.SlotText(inv, env)
    if not (E.Slots[inv] and link(inv)) then return nil end
    env = env or E.Env()
    local p = E.Planned(inv)
    if type(p) == "number" and stands(inv, p) and p ~= E.WornId(inv) then return { text = E.Short(data()[p], env), state = "planned", id = p } end
    if p == false then return nil end
    local b = E.Better(inv, env)
    if not b then return nil end
    return { text = E.Short(b, env), state = E.WornId(inv) and "better" or "missing", id = b.id }
end

-- the tooltip provider line for a worn piece: { { text, r, g, b, weight } } | nil
function E.TipLines(id, env)
    local ui = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.ui
    if type(ui) == "table" and ui.tip == "off" then return nil end
    id = tonumber(id)
    if not id then return nil end
    for _, inv in ipairs(E.ORDER) do
        if idOf(link(inv)) == id then
            env = env or E.Env()
            local b = E.Better(inv, env)
            if not b then return nil end
            local gain = b.value - E.WornValue(inv, env)
            local t = "|TInterface\\Icons\\Trade_Engraving:12|t " .. L["Best enchant"] .. string.format(": %s (%+.1f)", b.name, gain)
            if E.Planned(inv) == b.id then t = t .. " - " .. L["planned"] end
            return { { t, 0.95, 0.72, 0.22, 1 } }
        end
    end
    return nil
end

---------------------------------------------------------------- queue
-- Window env of the craft queue, with a recipe of our own for an enchant the open window does not list (the data's reagents, else none)
local function queueEnv(Q, spell, name)
    local win = Q.WindowEnv()
    local env = { maker = win.maker, price = win.price, have = win.have }
    env.recipe = function(s)
        local r = win.recipe(s)
        if r then return r end
        if s ~= spell then return nil end
        local d = Q.RecipeOf and Q.RecipeOf(s, win)
        local rs = d and d.reagents or {}
        return { spellId = s, name = "Enchant " .. name, made = 1, reagents = rs }
    end
    return env
end
-- queue the planned enchant of `inv`, else the best one, into the craft queue; the queue is data, the player still crafts (hardware click).
-- -> { id, spell, name, added } | nil, why
function E.Queue(inv, env)
    if not E.Slots[inv] then return nil, "slot" end
    if inCombat() then return nil, "combat" end
    local Q = ns.Queue
    if not (Q and Q.Add and Q.WindowEnv) then return nil, "no queue" end
    env = env or E.Env()
    local p = E.Planned(inv)
    local id = type(p) == "number" and stands(inv, p) and p or nil
    if not id then
        local b = E.Better(inv, env)
        id = b and b.id
    end
    local e = id and data()[id]
    if not e then return nil, "nothing" end
    local ok, added = pcall(Q.Add, e.sp, 1, queueEnv(Q, e.sp, e.n))
    if not ok then return nil, "queue" end
    if E.Planned(inv) == nil then E.SetPlanned(inv, id) end
    return { id = id, spell = e.sp, name = e.n, added = tonumber(added) or 0 }
end

return E
