-- TorporSim: rares per zone with killed marks and the rare-nearby alert (4.20, F204 rare half + merged F233; spec naowh-rare-hunter.md,
-- clean room). Data: the guild data's rares.z (QuestieDB GPL-3.0; spot -1,-1 = location not known yet). Kills are this character's
-- own record (the game keeps none): your target dies while not tapped by others, or you loot its corpse; each creature counts once.
-- Alert (Settings, off by default): a rare's nameplate, your target or your mouseover -> a card; left-click on it targets the rare
-- through a secure macro button (/cleartarget, /targetexact). Our Lua never marks (SetRaidTarget is protected on Forever) and never
-- touches the secure button in combat. Every unit read checks issecretvalue; a secret value skips that sighting.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local R = {}
ns.Rares = R

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function opt(k) local S = ns.Settings; return S and S.Get and S.Get(k) == true end
R.QUIET = 300 -- seconds between two alerts for the same rare
R.STAY = 20 -- seconds the card stays

---------------------------------------------------------------- data + kills
function R.Data() local GD = ns.GD; local d = GD and GD.Data and pc(GD.Data); return type(d) == "table" and type(d.rares) == "table" and type(d.rares.z) == "table" and d.rares.z or nil end
local index, indexOf
local function byNpc()
    local d = R.Data()
    if d ~= indexOf then
        index, indexOf = {}, d
        for zone, list in pairs(d or {}) do for _, x in ipairs(list) do index[x.id] = { x, zone } end end
    end
    return index
end
function R.ByNpc(id) local e = byNpc()[tonumber(id) or -1]; if e then return e[1], e[2] end end
function R.Zones() local out = {}; for z in pairs(R.Data() or {}) do out[#out + 1] = z end; table.sort(out); return out end
function R.Zone(z) local d = R.Data(); return d and d[z] or {} end
-- a spawn spot the data really has (QuestieDB gives -1,-1 for "somewhere")
function R.Known(x) local p = x and x.sp and x.sp[1]; return p and tonumber(p[1]) and p[1] >= 0 and true or false end
local function kills()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.rares) ~= "table" then c.rares = {} end
    if type(c.rares.kills) ~= "table" then c.rares.kills = {} end
    return c.rares.kills
end
-- kill count, 0 = ticked by hand, nil = not killed
function R.Killed(id) local k = kills()[tonumber(id) or -1]; return k and tonumber(k.n) or nil end
function R.Tick(id, on)
    id = tonumber(id)
    if not id then return end
    local k = kills()
    if on then k[id] = k[id] or { n = 0, at = pc(_G.time) } else k[id] = nil end
end
-- -> killed, total for a zone (nil without rares there)
function R.Count(z)
    local list = R.Zone(z)
    if #list == 0 then return nil end
    local n = 0
    for _, x in ipairs(list) do if R.Killed(x.id) then n = n + 1 end end
    return n, #list
end
-- "Creature-0-1-2-3-<npc>-<spawn>" -> npc id
function R.NpcOf(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    return (kind == "Creature" or kind == "Vehicle") and tonumber(id) or nil
end
-- +1 for a known rare, once per creature (the last guid is kept: a re-loot after /reload does not count again) -> true when counted
function R.CountKill(id, guid)
    if not R.ByNpc(id) then return false end
    local k = kills()
    local e = k[id]
    if e and guid and e.guid == guid then return false end
    k[id] = { n = (e and tonumber(e.n) or 0) + 1, at = pc(_G.time), guid = guid }
    if R.shown and R.shown.id == id then R.Hide() end
    if ns.Attempts and ns.Attempts.OnKill then pcall(ns.Attempts.OnKill, id, guid) end -- F078: mount tries, kill timer
    return true
end
function R.OnTargetHealth()
    local g = pc(_G.UnitGUID, "target")
    local id = R.NpcOf(g)
    if not id or not R.ByNpc(id) then return false end
    local dead, denied = pc(_G.UnitIsDead, "target"), pc(_G.UnitIsTapDenied, "target")
    if secret(dead) or secret(denied) or not dead or denied then return false end
    return R.CountKill(id, g)
end
function R.OnLoot()
    local g = pc(_G.GetLootSourceInfo, 1)
    local id = R.NpcOf(g)
    return id and R.CountKill(id, g) or false
end

---------------------------------------------------------------- the alert
local last = {}
-- a sighting of `unit` -> the rare to alert about ({id, n, lv, e, sp} or a stand-in for a rare our data lacks) or nil.
-- Classification first: every nameplate passes through here.
function R.Sighting(unit)
    local c = pc(_G.UnitClassification, unit)
    if secret(c) or (c ~= "rare" and c ~= "rareelite") then return nil end
    if not opt("rareAlert") then return nil end
    local dead, friend = pc(_G.UnitIsDead, unit), pc(_G.UnitIsFriend, "player", unit)
    if secret(dead) or secret(friend) or dead or friend then return nil end
    local id = R.NpcOf(pc(_G.UnitGUID, unit))
    if not id then return nil end
    local name = pc(_G.UnitName, unit)
    if secret(name) then return nil end
    if R.Killed(id) and not opt("rareAlertKilled") then return nil end
    local t = clock()
    if last[id] and t - last[id] < R.QUIET then return nil end
    last[id] = t
    local x = R.ByNpc(id)
    return x or { id = id, n = type(name) == "string" and name or ("NPC " .. id), lv = nil, sp = {}, e = c == "rareelite" and 1 or nil }
end
-- sound only when on, and never inside a dungeon or raid (battlegrounds count as outside)
function R.SoundOK()
    if not opt("rareAlertSound") then return false end
    local _, kind = pc(_G.IsInInstance)
    return kind ~= "party" and kind ~= "raid"
end
-- the secure button's macro: clear the target first (an out-of-range rare leaves nothing targeted), then target by exact name
function R.Macro(name) return "/cleartarget\n/targetexact " .. tostring(name) end
-- the secure Target button, on UIParent over the card (not its child, so the card can show and hide in combat); nil in combat
local btn
function R.TargetButton(name)
    if inCombat() or not _G.CreateFrame then return nil end
    if not btn then
        btn = _G.CreateFrame("Button", "TorporSimRareTarget", _G.UIParent, "SecureActionButtonTemplate")
        pcall(btn.RegisterForClicks, btn, "LeftButtonUp", "RightButtonUp")
        pcall(btn.SetAttribute, btn, "type1", "macro")
        pcall(btn.HookScript, btn, "OnClick", function(_, b) if b == "RightButton" then R.Hide() end end)
    end
    btn:SetAttribute("macrotext1", R.Macro(name))
    return btn
end

local card
local function makeCard()
    local Th = ns.Theme
    if card or not (_G.CreateFrame and Th) then return card end
    card = _G.CreateFrame("Frame", "TorporSimRareCard", _G.UIParent, "BackdropTemplate")
    card:SetSize(280, 62); card:SetPoint("TOP", _G.UIParent, "TOP", 0, -140) -- ponytail: fixed spot; the HUD mover when players ask to move it
    card:SetFrameStrata("HIGH")
    Th.Backdrop(card)
    card.icon = Th.Icon(card, 36); card.icon:SetPoint("LEFT", 9, 0)
    card.name = Th.Text(card, "", Th.C.gold); card.name:SetPoint("TOPLEFT", card.icon, "TOPRIGHT", 8, -1); card.name:SetPoint("RIGHT", card, "RIGHT", -8, 0); card.name:SetWordWrap(false)
    card.sub = Th.Text(card, "", Th.C.muted); card.sub:SetPoint("TOPLEFT", card.name, "BOTTOMLEFT", 0, -3); card.sub:SetPoint("RIGHT", card, "RIGHT", -8, 0); card.sub:SetWordWrap(false)
    card.hint = Th.Text(card, "", Th.C.muted); card.hint:SetPoint("TOPLEFT", card.sub, "BOTTOMLEFT", 0, -3); card.hint:SetPoint("RIGHT", card, "RIGHT", -8, 0); card.hint:SetWordWrap(false)
    card:EnableMouse(true)
    card:SetScript("OnMouseUp", function(_, b) if b == "RightButton" then R.Hide() end end)
    card:Hide()
    return card
end
function R.Hide()
    R.shown = nil
    if card then card:Hide() end
    if btn and not inCombat() then btn:Hide() end
end
function R.Show(x)
    local c = makeCard()
    if not c then return end
    R.shown = x
    local _, zone = R.ByNpc(x.id)
    c.icon:SetItem("Interface\\Icons\\Ability_Hunter_SniperShot", 1)
    c.name:SetText(string.format(L["Rare nearby: %s"], x.n))
    local n = R.Killed(x.id)
    local b = R.TargetButton(x.n)
    c.sub:SetText((x.lv and (L["Level"] .. " " .. x.lv .. (zone and " · " or "")) or "") .. (zone or "") .. (n and (" · " .. L["killed before"]) or ""))
    c.hint:SetText(b and L["Left-click: target · right-click: close"] or L["In combat: target it yourself"])
    c:Show()
    if b then b:ClearAllPoints(); b:SetPoint("TOP", _G.UIParent, "TOP", 0, -140); b:SetSize(280, 62); b:SetFrameStrata("DIALOG"); b:Show() end
    if R.SoundOK() then pc(_G.PlaySound, 8959) end -- RAID_WARNING
    local shown = x
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(R.STAY, function() if R.shown == shown then R.Hide() end end) end
end
function R.OnSighting(unit)
    -- F422: the route recorder gets every rare sighting (not the alert's quiet time), guid and class only, secret values dropped
    if ns.RouteRec and ns.RouteRec.OnSighting then
        pcall(function()
            local g, c = pc(_G.UnitGUID, unit), pc(_G.UnitClassification, unit)
            if not secret(g) and not secret(c) then ns.RouteRec.OnSighting(g, c) end
        end)
    end
    if ns.Attempts and ns.Attempts.OnUnit then pcall(ns.Attempts.OnUnit, unit) end -- F078: seen-alive timer (own classification check first)
    local x = R.Sighting(unit); if x then R.Show(x) end
end

-- map pins on a rare's known spawn spots (Way.Set) -> the number pinned
function R.Pins(x, zone)
    local W = ns.Way
    if not (W and W.Set and W.MapByName and R.Known(x)) then return 0 end
    local map = W.MapByName(zone or select(2, R.ByNpc(x.id)))
    if not map then return 0 end
    local out = {}
    for _, p in ipairs(x.sp) do if tonumber(p[1]) and p[1] >= 0 then out[#out + 1] = { map = map, x = p[1], y = p[2], text = x.n } end end
    if #out > 0 then W.Set(out) end
    return #out
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "LOOT_READY", "PLAYER_REGEN_DISABLED" }) do pcall(fr.RegisterEvent, fr, e) end
    if not pcall(fr.RegisterUnitEvent, fr, "UNIT_HEALTH", "target") then pcall(fr.RegisterEvent, fr, "UNIT_HEALTH") end
    local G = ns.Guard or function(_, fn) return fn end
    fr:SetScript("OnEvent", G("Rares.OnEvent", function(_, e, unit)
        if e == "NAME_PLATE_UNIT_ADDED" then R.OnSighting(unit)
        elseif e == "PLAYER_TARGET_CHANGED" then R.OnSighting("target")
        elseif e == "UPDATE_MOUSEOVER_UNIT" then R.OnSighting("mouseover")
        elseif e == "UNIT_HEALTH" then if unit == "target" then R.OnTargetHealth() end
        elseif e == "LOOT_READY" then R.OnLoot()
        elseif e == "PLAYER_REGEN_DISABLED" then if btn then btn:Hide() end end -- still allowed: lockdown starts after this event
    end))
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    local function here() local z = pc(_G.GetRealZoneText) or pc(_G.GetZoneText); return type(z) == "string" and z ~= "" and z or nil end
    Tools.Register("rares.zone", { kind = "read", desc = "Rares of a zone: how many this character killed and the ones still to kill (default: your zone)",
        args = { zone = { type = "string", max = 60 } }, returns = "{ zone, killed, total, left = {name x5} } | false",
        run = function(a)
            local z = a.zone or here()
            local k, n = R.Count(z)
            if not n then return false end
            local left = {}
            for _, x in ipairs(R.Zone(z)) do if not R.Killed(x.id) and #left < 5 then left[#left + 1] = x.n end end
            return { zone = z, killed = k, total = n, left = left }
        end })
    Tools.Register("rares.mark", { kind = "action", desc = "Tick (or untick) a rare as killed by this character",
        args = { id = { type = "id", req = true }, killed = { type = "boolean", req = true } },
        run = function(a) if not R.ByNpc(a.id) then return false end R.Tick(a.id, a.killed); return true end })
    Tools.Register("rares.pin", { kind = "action", desc = "Map pins and the arrow on a rare's spawn spots",
        args = { id = { type = "id", req = true } },
        run = function(a) local x = R.ByNpc(a.id); return x and R.Pins(x) > 0 or false end })
end

return R
