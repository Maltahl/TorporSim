-- Scout.lua (F263, clean-room spec naowh-scout.md + blackthornes-pets.md B1): mob scout lines on the unit tooltip. One summary line
-- (armor and physical cut, tameable); with the held key also the creature's combat casts (client names and icons), immunities a
-- player can use, and what a beast teaches (green higher rank, white known, grey new). Data is ours (ns.ScoutData, filled by the guild
-- pack); no row for a creature = nothing added. Secrets: a hidden creature id adds nothing, a hidden level is read through the
-- secret reader (Secrets.Number) or dropped (abilities only). Added with hooksecurefunc / a post-call, never replacing Blizzard code,
-- and never refreshing the unit tooltip. Hunters get one toast per taught rank per session. No combat log.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local SC = {}
ns.Scout = SC

local DIM, GREEN, RED = "|cff9aa0a6", "|cff59db6b", "|cffff5959"
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function pc(f, ...) if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function setting(k) local S = ns.Settings; return S and S.Get and S.Get(k) end

local data
function SC.SetData(d) data = d end
local function D() return data or ns.ScoutData or {} end

function SC.IsOn() return setting("scoutOn") == true end
function SC.SetOn(v) local S = ns.Settings; if S and S.Set then S.Set("scoutOn", v and true or false) end end

---------------------------------------------------------------- pure logic
-- classic physical damage cut: armor / (armor + 400 + 85 x attacker level), at most 75 %
function SC.ArmorCut(armor, atk)
    armor, atk = tonumber(armor) or 0, tonumber(atk) or 0
    if armor <= 0 then return 0 end
    return math.min(75, 100 * armor / (armor + 400 + 85 * atk))
end

-- "??" (level <= 0): world boss = 63, else the player's level + 10
function SC.LevelFor(level, class, plvl)
    level = tonumber(level)
    if level and level > 0 then return level end
    if class == "worldboss" then return 63 end
    return (tonumber(plvl) or 0) + 10
end

local PLAYER_MECH = { stun = true, fear = true, root = true, snare = true, silence = true, sleep = true, charm = true, polymorph = true,
    banish = true, disorient = true, interrupt = true, bleed = true, shackle = true, disarm = true }
local SCHOOLS = { { 1, "Physical" }, { 2, "Holy" }, { 4, "Fire" }, { 8, "Nature" }, { 16, "Frost" }, { 32, "Shadow" }, { 64, "Arcane" } }
local function has(mask, bit) return math.floor(mask / bit) % 2 == 1 end
-- names of what a creature ignores that a player can apply (mechanics from the data's bit map, then schools)
function SC.Immunities(mech, school)
    local out, bits = {}, {}
    mech, school = tonumber(mech) or 0, tonumber(school) or 0
    for bit in pairs(D().mech or {}) do bits[#bits + 1] = bit end
    table.sort(bits)
    for _, bit in ipairs(bits) do
        local name = D().mech[bit]
        if type(name) == "string" and PLAYER_MECH[name:lower()] and has(mech, bit) then out[#out + 1] = name end
    end
    for _, s in ipairs(SCHOOLS) do if has(school, s[1]) then out[#out + 1] = s[2] end end
    return out
end

-- "Tameable" / "tameable at N" (red above `ref`); ref nil = the creature's level is unknown: "not at your level" (red). nil = not tameable
function SC.TameText(rec, ref)
    if type(rec) ~= "table" or not rec.tame then return nil end
    if not ref then return "Tameable: not at your level", true end
    local tl = tonumber(rec.tl) or 0
    if tl > ref then return string.format("tameable at %.0f", tl), true end
    return "Tameable", false
end

-- rows { name, rank, state } state: higher (pet has a lower rank), known, new (pet has no rank of it: not "higher")
function SC.Taught(teach, petRank)
    local rows = {}
    for _, t in ipairs(teach or {}) do
        local have
        if type(petRank) == "function" then have = petRank(t.ab) elseif type(petRank) == "table" then have = petRank[t.ab] end
        have = tonumber(have)
        local state = not have and "new" or (t.rank > have and "higher" or "known")
        rows[#rows + 1] = { name = t.ab, rank = t.rank, state = state }
    end
    return rows
end
function SC.AnyHigher(rows) for _, r in ipairs(rows) do if r.state == "higher" then return true end end; return false end

local petFn
function SC.SetPetRank(f) petFn = f end
-- the pet's highest known rank of an ability: F208's pet_spells store is not built yet, so read the pet spellbook from our rank map
local function petRank(ab)
    if petFn then return petFn(ab) end
    local ranks = (D().abilities or {})[ab]
    local E = _G.Enum
    local bank = E and E.SpellBookSpellBank and E.SpellBookSpellBank.Pet
    local sb = _G.C_SpellBook
    if not (ranks and bank and sb and sb.IsSpellKnown) then return nil end
    local best
    for rank, id in pairs(ranks) do
        if pc(sb.IsSpellKnown, id, bank) == true and (not best or rank > best) then best = rank end
    end
    return best
end

-- the creature's combat casts with client names and icons, newest rank per name
function SC.Abilities(rec)
    local byName, order = {}, {}
    for _, sp in ipairs(rec and rec.spells or {}) do
        local C = _G.C_Spell
        local name = C and pc(C.GetSpellName, sp.id)
        if type(name) == "string" and name ~= "" and not secret(name) then
            local cur = byName[name]
            if not cur then order[#order + 1] = name end
            if not cur or (sp.rank or 0) >= (cur.rank or 0) then byName[name] = { id = sp.id, rank = sp.rank, icon = C and pc(C.GetSpellTexture, sp.id) } end
        end
    end
    local out = {}
    for _, n in ipairs(order) do out[#out + 1] = { name = n, id = byName[n].id, icon = byName[n].icon } end
    return out
end

---------------------------------------------------------------- reading the unit (secrets first)
function SC.NpcOf(guid)
    if secret(guid) or type(guid) ~= "string" then return nil end
    return tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end
-- a plain level, or the secret reader's answer, or nil
local function plainLevel(v)
    if v == nil then return nil end
    if not secret(v) then return tonumber(v) end
    local R = ns.Secrets
    if R and R.Number then local n = pc(R.Number, v, 1, 63, 1, "scoutlvl"); return tonumber(n) end
    return nil
end

local KEYFN = { SHIFT = "IsShiftKeyDown", ALT = "IsAltKeyDown", CTRL = "IsControlKeyDown" }
function SC.Key() local k = setting("scoutKey"); return KEYFN[k] and k or "SHIFT" end
function SC.KeyHeld() return pc(_G[KEYFN[SC.Key()]]) == true end

local function line(t, r, g, b) return { t, r or 0.85, g or 0.85, b or 0.88 } end

-- the lines for a unit: summary first; full adds casts, immunities, teaches and the data footer
function SC.Lines(unit, full)
    local out = {}
    local id = SC.NpcOf(pc(_G.UnitGUID, unit))
    local rec = id and (D().creatures or {})[id]
    if not rec then return out end
    local plvl = plainLevel(pc(_G.UnitLevel, "player"))
    local lvl = plainLevel(pc(_G.UnitLevel, unit))
    local class = pc(_G.UnitClassification, unit)
    if secret(class) then class = nil end
    local eff = lvl and plvl and SC.LevelFor(lvl, class, plvl)
    local parts = {}
    if eff then
        local armor, approx = tonumber(rec.armor), ""
        if not armor then armor, approx = (D().expArmor or {})[eff], "~" end
        if armor and armor > 0 then parts[#parts + 1] = string.format("Armor %s%.0f (%.0f%% cut)", approx, armor, SC.ArmorCut(armor, plvl)) end
    end
    local tt, red = SC.TameText(rec, lvl and lvl > 0 and plvl or nil)
    if tt then parts[#parts + 1] = (red and RED or GREEN) .. tt .. "|r" end
    if #parts > 0 then out[#out + 1] = line("Scout: " .. table.concat(parts, ", ")) end
    local mode = setting("tipTeach")
    local beast = (D().beasts or {})[id]
    local rows = beast and SC.Taught(beast, petRank)
    local function teach()
        local t = {}
        for _, r in ipairs(rows) do
            local c = r.state == "higher" and GREEN or r.state == "new" and DIM or ""
            t[#t + 1] = string.format("%s%s %.0f%s", c, r.name, r.rank, c ~= "" and "|r" or "")
        end
        out[#out + 1] = line("Teaches: " .. table.concat(t, ", "))
    end
    if rows and #rows > 0 and mode == "always" and not full then teach() end
    if not full then return out end
    local ab = SC.Abilities(rec)
    for _, a in ipairs(ab) do
        out[#out + 1] = line((a.icon and string.format("|T%s:14|t ", tostring(a.icon)) or "") .. a.name)
    end
    local im = SC.Immunities(rec.mech, rec.school)
    if #im > 0 then out[#out + 1] = line("Immune: " .. table.concat(im, ", ")) end
    if rows and #rows > 0 and mode ~= "off" then teach() end
    out[#out + 1] = line(DIM .. "classic data|r")
    return out
end

---------------------------------------------------------------- hunters: one toast per taught rank per session
local alerted, toastFn = {}, nil
function SC.SetToast(f) toastFn = f end
local function toast(text)
    if toastFn then toastFn(text); return end
    local G, T = ns.Governor, ns.Theme
    local fn = function() if T and T.Toast then T.Toast("Higher rank", text, nil, nil, false) end end
    if G and G.Toast then G.Toast(fn, text) else fn() end
end
function SC.Alert(unit)
    if not (SC.IsOn() and setting("scoutAlert")) or inCombat() then return false end
    local _, cls = pc(_G.UnitClass, "player")
    if cls ~= "HUNTER" then return false end
    local id = SC.NpcOf(pc(_G.UnitGUID, unit))
    local rec = id and (D().creatures or {})[id]
    local beast = id and (D().beasts or {})[id]
    local plvl = plainLevel(pc(_G.UnitLevel, "player"))
    if not (rec and beast and rec.tame and plvl and (tonumber(rec.tl) or 0) <= plvl) then return false end
    local fresh = {}
    for _, r in ipairs(SC.Taught(beast, petRank)) do
        local key = r.name .. " " .. string.format("%.0f", r.rank)
        if r.state == "higher" and not alerted[key] then alerted[key] = true; fresh[#fresh + 1] = key end
    end
    if #fresh == 0 then return false end
    toast("A tameable beast teaches " .. table.concat(fresh, ", "))
    return true
end

---------------------------------------------------------------- the hook (hooksecurefunc; post-call for world units)
local drawn, hooked = setmetatable({}, { __mode = "k" }), false
local function render(tip)
    if not SC.IsOn() or type(tip) ~= "table" then return 0 end
    if tip.IsForbidden then local ok, f = pcall(tip.IsForbidden, tip); if not ok or f then return 0 end end
    local ok, _, unit = pcall(tip.GetUnit, tip)
    if not ok or type(unit) ~= "string" or secret(unit) then return 0 end
    if tip.HasScript and drawn[tip] then return 0 end
    local lines = SC.Lines(unit, SC.KeyHeld())
    for _, l in ipairs(lines) do tip:AddLine(l[1], l[2], l[3], l[4]) end
    if #lines > 0 then
        if tip.HasScript then drawn[tip] = true end
        if tip.Show then pcall(tip.Show, tip) end
    end
    return #lines
end
SC.Render = render
function SC.Hook()
    if hooked then return false end
    local tip = _G.GameTooltip
    if type(tip) ~= "table" or type(_G.hooksecurefunc) ~= "function" then return false end
    hooked = true
    pcall(_G.hooksecurefunc, tip, "SetUnit", function(t) pcall(render, t) end)
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Unit then
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Unit, function(t) if t == tip then pcall(render, t) end end)
    end
    if tip.HookScript then
        local function clear(t) drawn[t] = nil end
        pcall(tip.HookScript, tip, "OnTooltipCleared", clear)
        pcall(tip.HookScript, tip, "OnHide", clear)
    end
    return true
end
-- the key is read when the tooltip is built; pressing it later does not rebuild a unit tooltip (that re-runs Blizzard's unit code
-- under taint): hold it, then hover
function SC.OnModifier() return 0 end

local EV = { NAME_PLATE_UNIT_ADDED = true, PLAYER_TARGET_CHANGED = true, UPDATE_MOUSEOVER_UNIT = true, PLAYER_LOGIN = true }
function SC.OnEvent(e, unit)
    if e == "PLAYER_LOGIN" then SC.Hook(); return end
    if e == "PLAYER_TARGET_CHANGED" then unit = "target" elseif e == "UPDATE_MOUSEOVER_UNIT" then unit = "mouseover" end
    if type(unit) == "string" and not secret(unit) then pcall(SC.Alert, unit) end
end
SC.Hook()
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        for e in pairs(EV) do pcall(f.RegisterEvent, f, e) end
        pcall(f.SetScript, f, "OnEvent", function(_, e, unit) SC.OnEvent(e, unit) end)
    end
end

---------------------------------------------------------------- John tools (F300): safe read and toggle
local function plain(s) return (tostring(s):gsub("|T[^|]*|t ?", ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("scout.mob", { kind = "read", desc = "The mob scout lines for your target (armor cut, tameable, casts, immunities, teaches)",
        returns = "{ on, lines = { text } }",
        run = function()
            local t = {}
            if SC.IsOn() then for _, l in ipairs(SC.Lines("target", true)) do t[#t + 1] = plain(l[1]) end end
            return { on = SC.IsOn(), lines = t }
        end })
    Tools.Register("scout.set_on", { kind = "action", desc = "Turn the mob scout tooltip on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) SC.SetOn(a.on); return SC.IsOn() end })
end
return SC
