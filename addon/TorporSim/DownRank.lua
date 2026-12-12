-- TorporSim: downranked-spell updater (4.20, F043; spec trainer-planner.md 4.8, our own design, clean room). After you learn a new rank,
-- bar slots that still hold an older rank of the same spell are counted (one line on the Where next page, "Train next" block). Nothing
-- is rewritten until you click "Update bars": then, out of combat, each slot gets the best known rank (pick up, place, clear cursor);
-- combat starting mid-way stops the run at once. Macros and items are never touched. Slots in keepLow (right-click a row; healers keep
-- low ranks on purpose) are skipped. Never automatic, never on a timer: PlaceAction is a protected action-bar change.
-- Rank source: the account trainer catalog (Log.lua, F042) filtered by "known", plus ranks learned this session.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local D = {}
ns.DownRank = D
D.SLOTS = 180 -- 15 bar pages of 12: the client's action ids

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end

local function spellName(id) local C = _G.C_Spell; return C and pc(C.GetSpellName, id) or pc(_G.GetSpellInfo, id) end
local function rankOf(id)
    local C = _G.C_Spell
    local t = C and pc(C.GetSpellSubtext, id) or pc(_G.GetSpellSubtext, id)
    return type(t) == "string" and tonumber(t:match("(%d+)")) or nil
end
local function known(id)
    local B = _G.C_SpellBook
    local k = B and pc(B.IsSpellKnown, id)
    if k == nil then k = pc(_G.IsSpellKnown, id) end
    return k == true
end
local function icon(id) local C = _G.C_Spell; return (C and pc(C.GetSpellTexture, id)) or pc(_G.GetSpellTexture, id) end
local function plan()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then c = {}; _G.TorporSimCharDB = c end
    if type(c.trainerPlan) ~= "table" then c.trainerPlan = {} end
    if type(c.trainerPlan.keepLow) ~= "table" then c.trainerPlan.keepLow = {} end
    return c.trainerPlan
end

D.learned = {} -- spell id -> true, learned this session
function D.IsKept(slot) return plan().keepLow[slot] == true end
function D.KeepLow(slot, on)
    slot = tonumber(slot)
    if not slot then return false end
    plan().keepLow[slot] = on and true or nil
    return true
end

-- name -> { id, rank }: the highest known rank per spell name
function D.Best()
    local best = {}
    local function see(id)
        local name, r = spellName(id), rankOf(id)
        if type(name) ~= "string" or not r or not known(id) then return end
        if not best[name] or best[name].rank < r then best[name] = { id = id, rank = r } end
    end
    local _, cls = pc(_G.UnitClass, "player")
    local a = _G.TorporSimDB
    local cat = type(a) == "table" and type(a.trainerCatalog) == "table" and a.trainerCatalog[cls]
    if type(cat) == "table" then for id in pairs(cat) do see(id) end end
    for id in pairs(D.learned) do see(id) end
    return best
end

-- bar slots holding an older rank of a spell: { { slot, id, name, rank, newId, newRank, keep } } by slot. No GetActionInfo: empty.
function D.Stale()
    local out = {}
    if type(_G.GetActionInfo) ~= "function" then return out end
    local best = D.Best()
    for s = 1, D.SLOTS do
        local kind, id = pc(_G.GetActionInfo, s)
        if kind == "spell" and type(id) == "number" and not secret(id) then
            local name, r = spellName(id), rankOf(id)
            local b = type(name) == "string" and best[name]
            if b and r and r < b.rank then
                out[#out + 1] = { slot = s, id = id, name = name, rank = r, newId = b.id, newRank = b.rank, keep = D.IsKept(s) }
            end
        end
    end
    return out
end

-- number of slots Update would rewrite (keepLow ones are not counted)
function D.Count() local n = 0; for _, r in ipairs(D.Stale()) do if not r.keep then n = n + 1 end end return n end
function D.Line()
    local n = D.Count()
    if n == 0 then return nil end
    return n == 1 and "1 bar slot uses an old rank" or (string.format("%.0f", n) .. " bar slots use an old rank")
end
function D.Tip(r)
    return string.format("%s: Rank %.0f on bar slot %.0f, Rank %.0f known.\nRight-click: %s", r.name, r.rank, r.slot, r.newRank,
        r.keep and "put this slot back on the update list" or "keep this slot on the low rank")
end
-- one row of the Levelling block: the spell's icon where it shows
function D.RowText(r)
    local tex = icon(r.newId)
    return string.format("%sSlot %.0f  %s  Rank %.0f, now Rank %.0f%s", tex and ("|T" .. tostring(tex) .. ":14|t ") or "", r.slot, r.name, r.rank, r.newRank, r.keep and "  (kept)" or "")
end

-- the player's click (hardware event, out of combat) -> placed, why | nil. Stops at once when combat starts.
function D.Update()
    if inCombat() then return 0, "combat" end
    local n = 0
    for _, r in ipairs(D.Stale()) do
        if inCombat() then return n, "combat" end
        if not r.keep then
            local C = _G.C_Spell
            local pick = C and C.PickupSpell or _G.PickupSpell
            if type(pick) ~= "function" or type(_G.PlaceAction) ~= "function" then return n, "no api" end
            pcall(pick, r.newId)
            pcall(_G.PlaceAction, r.slot)
            if type(_G.ClearCursor) == "function" then pcall(_G.ClearCursor) end
            n = n + 1
        end
    end
    if n > 0 and ns.Where and ns.Where.Refresh then pcall(ns.Where.Refresh) end
    return n
end

function D.OnEvent(e, id)
    if (e == "LEARNED_SPELL_IN_SKILL_LINE" or e == "LEARNED_SPELL_IN_TAB") and type(id) == "number" and not secret(id) then D.learned[id] = true end
    if ns.Where and ns.Where.Refresh and not inCombat() then pcall(ns.Where.Refresh) end
end

if _G.CreateFrame then
    local ok, fr = pcall(_G.CreateFrame, "Frame")
    if ok and fr then
        fr:RegisterEvent("LEARNED_SPELL_IN_SKILL_LINE")
        fr:RegisterEvent("SPELLS_CHANGED")
        fr:SetScript("OnEvent", (ns.Guard or function(_, fn) return fn end)("DownRank.OnEvent", function(_, e, id) D.OnEvent(e, id) end))
    end
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("trainer.old_ranks", { kind = "read", desc = "Action-bar slots that hold an older rank of a spell than the best rank you know",
        returns = "{ n, slots = { { slot, name, rank, now, kept } } (8 at most) }",
        run = function()
            local l, rows = D.Stale(), {}
            for i, r in ipairs(l) do if i <= 8 then rows[i] = { slot = r.slot, name = r.name, rank = r.rank, now = r.newRank, kept = r.keep } end end
            return { n = #l, slots = rows }
        end })
    Tools.Register("trainer.keep_low", { kind = "action", desc = "Keep (or stop keeping) an action-bar slot on its low spell rank, so the bar update skips it",
        args = { slot = { type = "id", req = true, max = D.SLOTS }, on = { type = "boolean", req = true } }, returns = "true",
        run = function(a) return D.KeepLow(a.slot, a.on) end })
    Tools.Register("trainer.update_bars", { kind = "prepare", desc = "Prepare a button that puts the best known rank on every bar slot holding an older rank (slots kept low are skipped); the player clicks it out of combat",
        returns = "{ prepared = label }",
        run = function()
            local n = D.Count()
            if n == 0 then error("no old ranks on the bars", 0) end
            return { label = string.format("Update %.0f action bar slots", n), click = function() D.Update() end }
        end })
end

return D
