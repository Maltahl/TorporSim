-- TorporSim: UI presets (F070; behaviour spec naowh-onboarding.md step 1). Four page presets (Leveler, Goblin, Raider, Officer) choose
-- which pages show in the main window; Apply only flips the per-character page switches the Pages box already owns (no new window),
-- remembers the previous switches for Restore, and never runs in combat. Level-gated pages (dungeons, raid, talents) stay hidden
-- until the character reaches their level; the gate never overwrites the player's own page choice. The Pages box shows the preset
-- buttons; John gets ui.presets (read) and ui.apply_preset (action). Personal data: per character, local only. No excluded raids.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.UIPresets = P

local ORDER = { "Leveler", "Goblin", "Raider", "Officer" }
local PAGES = {
    Leveler = { "level", "gsets", "bis", "gear", "talents", "chars", "rep", "where", "zquests", "glevel", "gtalents", "books", "gdungeons", "crafts", "proflevel", "io" },
    Goblin = { "gear", "john", "market", "stats", "ledger", "browse", "cheap", "shopping", "favor", "sell", "groups", "farms", "crafts", "proflevel", "io" },
    Raider = { "level", "gsets", "bis", "gear", "liste", "talents", "chars", "gdungeons", "attune", "raid", "gchat", "gcalendar", "io" },
    Officer = { "gear", "bis", "chars", "raid", "gchat", "orders", "gcalendar", "gchallenges", "gachievements", "john", "market", "io" },
}
-- pages that wait for a level (hidden below it, shown again on reaching it)
local GATE = { gdungeons = 15, attune = 58, raid = 58, talents = 10, gtalents = 10 }
P.GATE = GATE

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function char() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end; return _G.TorporSimCharDB end

function P.Names() local o = {}; for i, n in ipairs(ORDER) do o[i] = n end; return o end
function P.Pages(name) local p = PAGES[name]; if not p then return nil end; local o = {}; for i, k in ipairs(p) do o[i] = k end; return o end
function P.IsPage(name, key) for _, k in ipairs(PAGES[name] or {}) do if k == key then return true end end; return false end

-- true when the page's level is not reached yet; an unknown level hides nothing
function P.Gated(key)
    local need, f = GATE[key], _G.UnitLevel
    if not need or type(f) ~= "function" then return false end
    local ok, lvl = pcall(f, "player")
    return ok and type(lvl) == "number" and lvl < need or false
end

function P.AllKeys() local U = ns.UI; return U and U.AllTabKeys and U.AllTabKeys() or {} end
function P.SetHidden(key, off) local U = ns.UI; if U and U.SetTabVisible then U.SetTabVisible(key, not off) end end

-- -> true | nil, why
function P.Apply(name)
    if not PAGES[name] then return nil, "unknown preset" end
    if combat() then return nil, "in combat" end
    local c, keep, back = char(), {}, {}
    for _, k in ipairs(PAGES[name]) do keep[k] = true end
    local hid = type(c.tabs) == "table" and c.tabs or {}
    for _, k in ipairs(P.AllKeys()) do
        if k ~= "io" then
            back[k] = hid[k] == false
            P.SetHidden(k, not keep[k])
        end
    end
    if type(c.presetBackup) ~= "table" then c.presetBackup = { was = c.preset, hidden = back } end -- keep the original across applies
    c.preset = name
    return true
end

function P.Restore()
    local c = char()
    local b = c.presetBackup
    if type(b) ~= "table" then return nil, "nothing to restore" end
    if combat() then return nil, "in combat" end
    for k, off in pairs(b.hidden or {}) do P.SetHidden(k, off) end
    c.preset, c.presetBackup = b.was, nil
    return true
end
-- the player changed pages by hand (checkbox, Reset): the preset and its snapshot no longer describe the pages
function P.Forget() local c = char(); c.preset, c.presetBackup = nil, nil end
function P.Current() return char().preset end

-- Pages box row (UI.lua calls this with the box frame and the y it may use): one small button per preset
function P.Rows(f, y)
    local T = ns.Theme
    if not (T and T.Button and f) then return end
    local x = 8
    for _, n in ipairs(ORDER) do
        local b = T.Button(f, n, 52, function() local ok, why = P.Apply(n); if not ok and why then pcall(print, "|cffF0B938TorporSim:|r " .. why) end end, false, 18)
        b:SetPoint("TOPLEFT", x, y); b.tip = n
        x = x + 56
    end
end

local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("ui.presets", { kind = "read", desc = "The page presets and the one in use",
        returns = "{ presets = {names}, current = name | nil }",
        run = function() return { presets = P.Names(), current = P.Current() } end })
    Tools.Register("ui.apply_preset", { kind = "action", desc = "Show only the pages of a preset (Pages box); Restore undoes it",
        args = { name = { type = "enum", values = ORDER, req = true } },
        run = function(a) local ok, why = P.Apply(a.name); if not ok then error(why, 0) end; return true end })
    Tools.Register("ui.restore_pages", { kind = "action", desc = "Undo the last preset: the pages come back as they were",
        run = function() local ok, why = P.Restore(); if not ok then error(why, 0) end; return true end })
end

-- a gated page appears the moment its level is reached
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LEVEL_UP")
        pcall(f.SetScript, f, "OnEvent", function() local U = ns.UI; if U and U.layoutTabs then pcall(U.layoutTabs) end end)
    end
end
