-- TorporSim 4.20 (F237, spec wow-forever-cleanroom/specs/naowh-gear-score.md): one gear number on the item-level scale, shared on the
-- guild lane. Every worn item becomes "the item level of an epic with the same stat budget" (quality lines), weighed by its slot's
-- share of the budget; a full set of level-L epics scores L. Constants: our own fit (tools/build-naowh-gear-score-fit.mjs, 2026-12-11,
-- wowsims-forever db.json, MIT), not the source addon's.
-- Sharing: Comm kind G, consent "gear", sent at login, once per gear-swap burst and when a guildmate asks; Comm itself waits out combat,
-- instances and chat lockdown, and takes nothing from outside the guild. Guildmates' last scores are kept for the offline roster
-- (Guild > Chat): TorporSimDB.gsGuild[nameKey] = { s = tenths, l = level, t = time }, 400 at most, 45 days.
-- The grade colour, the inspect queue and the tooltip/inspect/raid chips are F063/F198 (another 4.20 group): they read GS.Own / GS.Of.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local GS = {}
ns.GearScore = GS

-- inventory slot -> budget weight relative to the chest (16: one-hand, 17: off-hand item; a two-hander takes both)
GS.W = { [1] = 1.00, [7] = 1.00, [5] = 1.00, [6] = 0.78, [3] = 0.77, [10] = 0.76, [8] = 0.76, [17] = 0.76, [9] = 0.57, [15] = 0.56,
    [2] = 0.52, [11] = 0.50, [12] = 0.50, [16] = 0.48, [13] = 0.42, [14] = 0.42, [18] = 0.30 }
local TOTAL = 0
for _, w in pairs(GS.W) do TOTAL = TOTAL + w end
-- quality -> epic item levels: a * ilvl + b (green 0.70/-5.2, blue 0.82/-2.0; epic and better 1/0; poor/common half the green line)
local LINE = { [2] = { 0.70, -5.2 }, [3] = { 0.82, -2.0 } }
function GS.Epic(q, il)
    q, il = tonumber(q) or 0, tonumber(il) or 0
    local v
    if q >= 4 then v = il
    elseif LINE[q] then v = LINE[q][1] * il + LINE[q][2]
    else v = (0.70 * il - 5.2) * 0.5 end
    return math.max(0, v)
end

-- items = { [invSlot] = { q = quality, il = itemLevel, loc = equipLoc } } -> score (one decimal is shown)
function GS.ScoreOf(items)
    local t = 0
    local main = items[16]
    local two = main and main.loc == "INVTYPE_2HWEAPON"
    for inv, w in pairs(GS.W) do
        local it = items[inv]
        if inv == 16 and two then t = t + (w + GS.W[17]) * GS.Epic(it.q, it.il)
        elseif not (inv == 17 and two) and it then t = t + w * GS.Epic(it.q, it.il) end
    end
    return t / TOTAL
end

local function NS(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i, j end end
-- your own score | nil, "incomplete" while a worn item is not loaded yet (never shared or cached then)
function GS.Own()
    local R = ns.Raid
    if R and R.Score and R.WEIGHT then -- F198's party cards (Raid.lua) carry the same fitted maths: one number for both, never two
        local ok, v = pcall(R.Score, "player")
        if ok and v then return v end
        if ok then return nil, "incomplete" end
    end
    local items = {}
    local info = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    for inv in pairs(GS.W) do
        local link = NS(pc(_G.GetInventoryItemLink, "player", inv))
        if type(link) == "string" then
            local _, _, q, il, _, _, _, _, loc = pc(info, link)
            q, il = tonumber(NS(q)), tonumber(NS(il))
            local dil = _G.C_Item and _G.C_Item.GetDetailedItemLevelInfo and tonumber(NS(pc(_G.C_Item.GetDetailedItemLevelInfo, link)))
            if not q or not (dil or il) then return nil, "incomplete" end
            items[inv] = { q = q, il = dil or il, loc = NS(loc) }
        end
    end
    return GS.ScoreOf(items)
end

---------------------------------------------------------------- sharing (Comm kind G)
GS.ANSWER_GAP, GS.CAP, GS.MAX_AGE = 60, 400, 45 * 86400
local function wall() return (_G.time or os.time)() end
local function clock() return ns.Comm and ns.Comm.Now and ns.Comm.Now() or os.clock() end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function key(name) return (ns.NameKey and ns.NameKey(name)) or tostring(name or ""):lower() end
GS.Key = key
local function store()
    local db = _G.TorporSimDB
    if type(db) ~= "table" then db = {}; _G.TorporSimDB = db end
    if type(db.gsGuild) ~= "table" then db.gsGuild = {} end
    return db.gsGuild
end
-- drop damaged and old records, then the oldest past the cap
local function prune(s)
    local now, keys = wall(), {}
    for k, r in pairs(s) do
        if type(r) ~= "table" or not tonumber(r.s) or not tonumber(r.t) or now - r.t > GS.MAX_AGE then s[k] = nil else keys[#keys + 1] = k end
    end
    if #keys <= GS.CAP then return end
    table.sort(keys, function(a, b) return s[a].t < s[b].t end)
    for i = 1, #keys - GS.CAP do s[keys[i]] = nil end
end

-- send your score (consent "gear"; out of combat; not while an item is loading) -> true when queued
function GS.Share()
    if not (ns.Consent and ns.Consent.Get("gear") and ns.Comm) then return false end
    if inCombat() then GS.waiting = true; return false end
    local s = GS.Own()
    if not s then return false end
    GS.waiting = false
    local level = tonumber(NS(pc(_G.UnitLevel, "player"))) or 0
    return ns.Comm.Send("G", string.format("1;%.0f;%.0f", math.max(0, math.min(9999, s * 10)), level)) ~= nil
end
-- ask the guild once a session (their answers fill the roster)
function GS.Ask()
    if GS.asked or not (ns.Consent and ns.Consent.Get("gear") and ns.Comm) then return false end
    GS.asked = true
    return ns.Comm.Send("G", "R") ~= nil
end

local lastAnswer
-- Comm handler: "1;<tenths>;<level>" a guildmate's score, "R" a guildmate asks -> true when taken / answered
function GS.OnMsg(sender, body)
    if body == "R" then
        local t = clock()
        if lastAnswer and t - lastAnswer < GS.ANSWER_GAP then return false end
        lastAnswer = t
        local A = _G.C_Timer and _G.C_Timer.After
        if A then A(math.random(0, 3), GS.Share) else GS.Share() end
        return true
    end
    local s, l = tostring(body):match("^1;(%d+);(%d+)$")
    s, l = tonumber(s), tonumber(l)
    if not s or s > 9999 or not l or l < 1 or l > 100 then return false end
    local st = store()
    st[key(sender)] = { s = s, l = l, t = wall() }
    prune(st)
    if ns.Fire then pcall(ns.Fire, "GEARSCORE") end
    return true
end
function GS.Of(name)
    local r = store()[key(name)]
    if type(r) ~= "table" or not tonumber(r.s) or not tonumber(r.t) or wall() - r.t > GS.MAX_AGE then return nil end
    return r
end
-- "Gear score 42.3" (its age when older than a day: an offline guildmate's last known score) | nil
function GS.Line(name)
    local r = GS.Of(name)
    if not r then return nil end
    local days = math.floor((wall() - r.t) / 86400)
    return string.format(L["Gear score %.1f"], r.s / 10) .. (days >= 1 and string.format(L[" (%d d ago)"], days) or "")
end

---------------------------------------------------------------- events: login, gear-swap bursts (1 s after the last), combat end
local gen = 0
function GS.OnEvent(ev)
    if ev == "PLAYER_EQUIPMENT_CHANGED" or ev == "PLAYER_ENTERING_WORLD" then
        if ev == "PLAYER_ENTERING_WORLD" then if GS.loggedIn then return end GS.loggedIn = true end
        gen = gen + 1
        local mine = gen
        local function run() if mine == gen then GS.Share(); GS.Ask() end end
        local A = _G.C_Timer and _G.C_Timer.After
        if A then A(ev == "PLAYER_ENTERING_WORLD" and 20 or 1, run) else run() end
    elseif ev == "PLAYER_REGEN_ENABLED" then
        if GS.waiting and not inCombat() then GS.Share() end
    end
end

if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS.G = 1 end
if ns.Comm then ns.Comm.Register("G", GS.OnMsg, "gear") end
if type(_G.CreateFrame) == "function" then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_EQUIPMENT_CHANGED", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
        f:SetScript("OnEvent", GW("GearScore", function(_, ev) GS.OnEvent(ev) end))
    end)
end
return GS
