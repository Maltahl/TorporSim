-- TorporSim: the presets and looks the first-run setup offers (F217). This file is the SEAM for F070 (UI profiles/presets):
-- F070 is not built yet, so a small data table stands here; when F070 ships, it calls SetupPresets.Supply(list) once at load and
-- nothing else changes (Setup.lua only reads List/Get/Lightest/Looks).
-- A preset = { id, name, desc, weight (lower = lighter; the lightest is the default pick for a never-set-up account),
--              parts = { setting keys switched ON; every other part is off } }. Part keys are Setup.PARTS keys (on/off settings that
-- never act for the player: no auto-sell, auto-accept, auto-greed). A look = { id, name, fontScale }: the Settings fontScale steps.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.SetupPresets = P

local DEFAULT_LIST = {
    { id = "leveler", name = "Leveler", weight = 1, desc = "Tips, map help, flight timer and BiS alerts while you level.",
      parts = { "tips", "toasts", "levelBurst", "mapTown", "mapLevels", "flightTimer", "flightArrow", "bisAlert", "rareAlert" } },
    { id = "goblin", name = "Goblin", weight = 2, desc = "Market and farming first: upgrade marks, farm popups, world buff warnings.",
      parts = { "toasts", "mapTown", "flightTimer", "shopMarks", "farmPopup", "farmTips", "wbuffAlerts" } },
    { id = "raider", name = "Raider", weight = 3, desc = "Dungeon timer, run card, loot roll advice and BiS alerts.",
      parts = { "toasts", "flightTimer", "bisAlert", "timer", "runCard", "runFollowLeader", "rollAdvice", "rollBars", "wbuffAlerts" } },
    { id = "officer", name = "Officer", weight = 4, desc = "The raider set plus market marks and farm popups for guild bank runs.",
      parts = { "toasts", "mapTown", "flightTimer", "bisAlert", "timer", "runCard", "runFollowLeader", "rollAdvice", "rollBars",
          "wbuffAlerts", "shopMarks", "farmPopup", "farmTips" } },
}
local LOOKS = {
    { id = "small", name = "Compact", fontScale = 90 },
    { id = "standard", name = "Standard", fontScale = 100 },
    { id = "large", name = "Large", fontScale = 115 },
    { id = "xlarge", name = "Extra large", fontScale = 130 },
}
local list = DEFAULT_LIST

local function valid(p)
    if type(p) ~= "table" or type(p.id) ~= "string" or type(p.name) ~= "string" or type(p.parts) ~= "table" then return false end
    for _, k in ipairs(p.parts) do if type(k) ~= "string" then return false end end
    return true
end
function P.List() return list end
function P.Get(id) for _, p in ipairs(list) do if p.id == id then return p end end end
-- the lightest preset (lowest weight, then id): the default pick for an account never set up
function P.Lightest()
    local best
    for _, p in ipairs(list) do
        local w = tonumber(p.weight) or 99
        if not best or w < (tonumber(best.weight) or 99) or (w == (tonumber(best.weight) or 99) and p.id < best.id) then best = p end
    end
    return best
end
-- F070 hook: replace the list; entries that are not well formed are dropped. -> number kept
function P.Supply(l)
    local out = {}
    for _, p in ipairs(type(l) == "table" and l or {}) do if valid(p) then out[#out + 1] = p end end
    if #out > 0 then list = out end
    return #out
end
function P.Looks() return LOOKS end
function P.Look(id) for _, l in ipairs(LOOKS) do if l.id == id then return l end end end
