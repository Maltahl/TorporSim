-- TorporSim: enemy player radar and kill-on-sight list (4.20, F079; spec naowh-pvp.md section 5 "Nearby enemies", clean room).
-- Sightings: a nameplate added, your target or your mouseover that is an enemy player, OPEN WORLD ONLY (instances and battlegrounds
-- empty the list and drop the events). Key: the GUID only (first names are not unique); a secret or unreadable value skips the sighting.
-- Privacy: a non-guild player is only ever "Non-guild <Class>" (no name is ever shown or saved; an enemy player cannot be a
-- guildmate, so there is no guild branch). The KOS list is account-wide (TorporSimDB.kos[guid] = { l = label, n = seq }),
-- bounded, owner-only, and never sent anywhere or used to train John. The "targets you" warning is dropped (Forever hides target-of-unit).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local R = {}
ns.Radar = R

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function opt(k) local S = ns.Settings; return S and S.Get and S.Get(k) == true end
local function str(v) if type(v) == "string" and v ~= "" and not secret(v) then return v end end
R.CAP = 8 -- entries in the list
R.EXPIRE = 300 -- seconds unseen before an entry drops, and before the same enemy may alert again
R.KOS_MAX = 100 -- the account-wide list stays bounded

local list, alerted, plates = {}, {}, {} -- guid -> entry; guid -> last seen; token -> guid

local function kosDB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.kos) ~= "table" then _G.TorporSimDB.kos = {} end
    return _G.TorporSimDB.kos
end
function R.IsKos(guid) return guid ~= nil and kosDB()[guid] ~= nil end
function R.KosCount() local n = 0; for _ in pairs(kosDB()) do n = n + 1 end; return n end

-- open world only: IsInInstance's second value is "none" outside every instance; anything else (or unknown) is not
local function openWorld()
    if type(_G.IsInInstance) ~= "function" then return false end
    local _, kind = pc(_G.IsInInstance)
    return kind == "none"
end

-- one unit -> { guid, label, class, level } or nil. Every value is checked plain; any miss skips the unit.
local function read(unit)
    if not str(unit) then return nil end
    local player, friend = pc(_G.UnitIsPlayer, unit), pc(_G.UnitIsFriend, "player", unit)
    if secret(player) or secret(friend) or player ~= true or friend then return nil end
    local guid = str(pc(_G.UnitGUID, unit))
    local class = str((pc(_G.UnitClass, unit)))
    if not guid or not class then return nil end
    local lvl = pc(_G.UnitLevel, unit)
    if secret(lvl) or type(lvl) ~= "number" then lvl = nil end
    return { guid = guid, label = "Non-guild " .. class, class = class, level = lvl }
end

local function order(a, b)
    if a.kos ~= b.kos then return a.kos end
    if a.inRange ~= b.inRange then return a.inRange end
    if a.seenAt ~= b.seenAt then return a.seenAt > b.seenAt end
    return a.guid < b.guid
end
-- kos first, then in range, then most recently seen; copies the entries
function R.List()
    local out = {}
    for _, e in pairs(list) do
        out[#out + 1] = { guid = e.guid, label = e.label, class = e.class, level = e.level, kos = R.IsKos(e.guid), inRange = e.token ~= nil, seenAt = e.seenAt }
    end
    table.sort(out, order)
    return out
end

local function alert(e)
    if R.IsKos(e.guid) then
        pc(_G.print, string.format(L["Radar: kill-on-sight enemy near (%s)"], e.label))
        if opt("radarSound") then pc(_G.PlaySound, 8959) end
        pc(_G.FlashClientIcon)
    elseif opt("radarSound") then pc(_G.PlaySound, 8959) end
end

-- a sighting of `unit`; `token` is the nameplate unit token (nil for target/mouseover) -> the entry, or nil when skipped
function R.OnSighting(unit, token)
    if not opt("radar") or not openWorld() then return nil end
    local r = read(unit)
    if not r then return nil end
    local t = clock()
    local e = list[r.guid]
    if not e then e = { guid = r.guid }; list[r.guid] = e end
    e.label, e.class, e.level, e.seenAt = r.label, r.class, r.level, t
    e.token = token or e.token -- a target or mouseover sighting never clears the plate; only OnPlateRemoved does
    if token then plates[token] = r.guid end
    local prev = alerted[r.guid]
    alerted[r.guid] = t
    if not prev or t - prev > R.EXPIRE then alert(e) end
    -- past the cap, the entry last in the display order goes
    local all = R.List()
    -- (the one just seen is never the one dropped)
    local i = #all
    while #all > R.CAP and i >= 1 do
        if all[i].guid ~= r.guid then list[all[i].guid] = nil; table.remove(all, i) end
        i = i - 1
    end
    return e
end

-- the plate went: from now "seen N min ago" counts. Uses the stored token only; nothing is read from the game.
function R.OnPlateRemoved(token)
    local g = plates[token]
    plates[token] = nil
    local e = g and list[g]
    if e and e.token == token then e.token, e.seenAt = nil, clock() end
end

function R.Prune()
    local t = clock()
    for g, e in pairs(list) do if not e.token and t - e.seenAt > R.EXPIRE then list[g] = nil end end
    for g, at in pairs(alerted) do if not list[g] and t - at > R.EXPIRE then alerted[g] = nil end end
end

function R.Forget() list, alerted, plates = {}, {}, {} end

---------------------------------------------------------------- the kill-on-sight list
-- adds the enemy player on `unit` (default your target); stores the GUID and the "Non-guild <Class>" label, never a name -> true
function R.AddKos(unit)
    local r = read(unit or "target")
    if not r then return false end
    local db = kosDB()
    local top, count = 0, 0
    for g, v in pairs(db) do
        if type(v) ~= "table" then db[g] = nil else count = count + 1; top = math.max(top, tonumber(v.n) or 0) end
    end
    if db[r.guid] == nil then
        while count >= R.KOS_MAX do
            local oldest, on
            for g, v in pairs(db) do if not on or (tonumber(v.n) or 0) < on then oldest, on = g, tonumber(v.n) or 0 end end
            if not oldest then break end
            db[oldest] = nil; count = count - 1
        end
    end
    db[r.guid] = { l = r.label, n = top + 1 }
    pcall(R.RefreshTags)
    return true
end
function R.RemoveKos(guid) if guid then kosDB()[guid] = nil; pcall(R.RefreshTags) end end
function R.ClearKos() kosDB(); _G.TorporSimDB.kos = {}; pcall(R.RefreshTags) end

---------------------------------------------------------------- events and the nameplate tag
-- the tag text a plate carries (nil = none): a KOS enemy
function R.Tag(guid) if opt("radar") and opt("radarTag") and R.IsKos(guid) then return L["KOS"] end end
local tags = {} -- plate frame -> our tag frame
local function tagPlate(token, g)
    if not (_G.C_NamePlate and _G.C_NamePlate.GetNamePlateForUnit and _G.CreateFrame) then return end
    local plate = pc(_G.C_NamePlate.GetNamePlateForUnit, token)
    if not plate then return end
    local f = tags[plate]
    if not (g and R.Tag(g)) then if f then f:Hide() end return end
    if not f then
        local ok, fr = pcall(_G.CreateFrame, "Frame", nil, plate)
        if not (ok and fr) then return end
        local fs = fr:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        fs:SetPoint("BOTTOM", fr, "TOP", 0, 2); fs:SetTextColor(1, 0.2, 0.2)
        fr.fs = fs; fr:SetSize(1, 1); fr:SetPoint("TOP", plate, "TOP", 0, 0)
        f = fr; tags[plate] = f
    end
    f.fs:SetText(R.Tag(g)); f:Show()
end
-- repaints every tag of the plates we know: after the KOS list or the options change, and when a plate goes
function R.RefreshTags()
    for _, f in pairs(tags) do f:Hide() end
    for token, g in pairs(plates) do pcall(tagPlate, token, g) end
end
if type(_G.hooksecurefunc) == "function" and ns.Settings and ns.Settings.Set then
    pcall(_G.hooksecurefunc, ns.Settings, "Set", function(k) if k == "radar" or k == "radarTag" then pcall(R.RefreshTags) end end)
end

function R.OnEvent(e, unit)
    if e == "NAME_PLATE_UNIT_ADDED" then R.OnSighting(unit, unit); if plates[unit] then pcall(tagPlate, unit, plates[unit]) end
    elseif e == "NAME_PLATE_UNIT_REMOVED" then R.OnPlateRemoved(unit); pcall(R.RefreshTags)
    elseif e == "PLAYER_TARGET_CHANGED" then R.OnSighting("target")
    elseif e == "UPDATE_MOUSEOVER_UNIT" then R.OnSighting("mouseover")
    elseif e == "PLAYER_ENTERING_WORLD" then R.Forget() end -- every loading screen empties the list
end

if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "PLAYER_ENTERING_WORLD" }) do pcall(fr.RegisterEvent, fr, e) end
    local G = ns.Guard or function(_, fn) return fn end
    fr:SetScript("OnEvent", G("Radar.OnEvent", function(_, e, unit) R.OnEvent(e, unit) end))
    if _G.C_Timer and _G.C_Timer.NewTicker then pcall(_G.C_Timer.NewTicker, 10, G("Radar.Prune", R.Prune)) end
end

---------------------------------------------------------------- John tools (F300): labels only, never a GUID or a name
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("radar.nearby", { kind = "read", desc = "Enemy players seen nearby in the open world (class labels only, KOS first)",
        returns = "{ n, list = { { label, level, kos, inRange } x8 } }",
        run = function()
            local out = {}
            for _, e in ipairs(R.List()) do out[#out + 1] = { label = e.label, level = e.level, kos = e.kos, inRange = e.inRange } end
            return { n = #out, list = out }
        end })
    Tools.Register("radar.kos_count", { kind = "read", desc = "How many enemy players are on your kill-on-sight list", returns = "{ n }",
        run = function() return { n = R.KosCount() } end })
    Tools.Register("radar.kos_mark", { kind = "action", desc = "Put your current target (an enemy player) on your kill-on-sight list",
        run = function() return R.AddKos("target") end })
    Tools.Register("radar.kos_clear", { kind = "action", desc = "Empty your kill-on-sight list", run = function() R.ClearKos(); return true end })
end

return R
