-- TorporSim 4.20 (F060): your own raid readiness for a raid, the same maths as the site's Roster matrix (site/guild/readiness.js):
-- level 60 is a gate, then attunement (35), item level against the raid's target (35) and enchants (30); a part with no data earns
-- nothing. Weights and targets are ours (tunable). Raids: only the WoW: Forever raids with an attunement chain; the raids not on Forever
-- (owner's ruling 2026-12-11, tools/build-dungeon-floors.mjs EXCLUDED_UNCONFIRMED) never appear. The count of
-- enchantable slots (11) is UNCONFIRMED in game: it is flagged wherever it is shown. Nothing is sent anywhere from here; the
-- site's own numbers come from the normal character export (item enchants, attunements). John tool: raid.readiness (read).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.Readiness = R

R.RAIDS = { { id = "onyxia", name = "Onyxia's Lair", ilvl = 60 }, { id = "ubrs", name = "Upper Blackrock Spire", ilvl = 58 } }
R.ENCHANT_SLOTS = { count = 11, unconfirmed = true }
local W = { attune = 35, gear = 35, enchants = 30 }

local function raidOf(id)
    for _, r in ipairs(R.RAIDS) do if r.id == id then return r end end
end
local function round(x) return math.floor(x + 0.5) end

-- m = { level, ilvl, gear = { worn, enchanted }, attune = { [chain] = { done, step, of } } } -> { score, line, gaps, known, parts } | nil
function R.Score(m, raidId)
    local raid = raidOf(raidId)
    if not raid or type(m) ~= "table" then return nil end
    local gaps, known, pts = {}, {}, 0
    local lvlOk = (tonumber(m.level) or 0) >= 60
    if not lvlOk then gaps[#gaps + 1] = string.format("Level %.0f, needs 60", tonumber(m.level) or 0) end
    local a = type(m.attune) == "table" and m.attune[raidId] or nil
    known.attune = a ~= nil
    if not a then gaps[#gaps + 1] = "Attunement not reported"
    elseif a.done then pts = pts + W.attune
    else
        pts = pts + round(W.attune * math.min(1, (a.step or 0) / ((a.of or 0) > 0 and a.of or 1)) * 0.5)
        gaps[#gaps + 1] = string.format("Attunement %.0f/%.0f", a.step or 0, a.of or 0)
    end
    local il = tonumber(m.ilvl)
    known.gear = il ~= nil
    if not il then gaps[#gaps + 1] = "Item level not reported"
    else
        pts = pts + round(W.gear * math.max(0, math.min(1, il / raid.ilvl)))
        if il < raid.ilvl then gaps[#gaps + 1] = string.format("ilvl %.0f, target %.0f", il, raid.ilvl) end
    end
    local en = type(m.gear) == "table" and tonumber(m.gear.enchanted) or nil
    known.enchants = en ~= nil
    local n = R.ENCHANT_SLOTS.count
    if not en then gaps[#gaps + 1] = "Enchants not reported"
    else
        pts = pts + round(W.enchants * math.min(1, en / n))
        if en < n then gaps[#gaps + 1] = string.format("Enchants %.0f/%.0f (count unconfirmed)", en, n) end
    end
    local score = lvlOk and pts or 0
    return { score = score, line = string.format("%s %.0f/100", raid.name, score), gaps = gaps, known = known }
end

local function NS(v) if ns.NoSecret then return ns.NoSecret(v) end return v end
-- your own data in the Score shape (nil parts when a reader is missing)
function R.Own()
    local m = {}
    if type(_G.UnitLevel) == "function" then local ok, v = pcall(_G.UnitLevel, "player"); if ok then m.level = NS(v) end end
    if type(_G.GetAverageItemLevel) == "function" then
        local ok, _, equipped = pcall(_G.GetAverageItemLevel)
        if ok then m.ilvl = NS(equipped) end
    end
    if ns.CollectGear then
        local ok, items = pcall(ns.CollectGear, "player")
        if ok and type(items) == "table" and #items > 0 then
            local e = 0
            for _, it in ipairs(items) do if (it.enchant or 0) > 0 then e = e + 1 end end
            m.gear = { worn = #items, enchanted = e }
        end
    end
    if ns.Attune and ns.Attune.Export then local ok, a = pcall(ns.Attune.Export); if ok then m.attune = a end end
    return m
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("raid.readiness", { kind = "read", desc = "Your own raid readiness 0-100 for a Forever raid (attunement, item level, enchants) and what is missing",
        args = { raid = { type = "enum", req = true, values = { "onyxia", "ubrs" } } },
        returns = "{ score, line, gaps = { text }, unconfirmed_enchant_count = true }",
        run = function(a)
            local s = R.Score(R.Own(), a.raid)
            if not s then return false end
            return { score = s.score, line = s.line, gaps = s.gaps, unconfirmed_enchant_count = true }
        end })
end
return R
