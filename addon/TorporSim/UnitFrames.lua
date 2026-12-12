-- TorporSim: unit frames replacement (F319 + merged F340, clean-room spec wow-forever-cleanroom/specs/plater-unit-frames.md).
-- Our SecureUnitButtonTemplate frames replace PlayerFrame, TargetFrame (+ target of target), FocusFrame (+ focus target), PetFrame
-- and the party frames. Made once, at login, out of combat (in combat: after PLAYER_REGEN_ENABLED, Blizzard's show until then).
-- Blizzard's frames are parked by the swap helper (Swap.Park, F306): alpha 0, mouse off, a hidden parent; never unregistered, so
-- switching back is a /reload. Secrets: health goes through MobHealth (F370: calculator -> StatusBar sinks, text ladder), power
-- straight into the StatusBar, threat through the F295 compare reader; no Lua branch on a secret. Look: Theme.FRAME tokens shared
-- with the nameplates (F322). Classification border (gold elite, silver rare, gold + silver rare-elite, red boss) with "dragon"
-- wings on elite kinds (F340, our own shapes), execute mark (MobHealth.Indicator), party dispel highlight (AuraFilter F369 glow,
-- else the client's HARMFUL|RAID filter) and aggro border. Settings > Frames > Unit frames; John tools (F300) at the bottom.
-- Per profile: TorporSimDB.unitframes[profile]; on/off per account: TorporSimDB.unitframes_on (new installs on, upgrades off).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local UF = { frames = {}, built = false }
ns.UnitFrames = UF

-- key = Settings / profile key; one entry per unit token. size w x h; parts the frame carries
UF.LIST = {
    { unit = "player", key = "player", w = 220, h = 44, portrait = true, power = true, status = true, dispel = true, aggro = true },
    { unit = "target", key = "target", w = 220, h = 44, portrait = true, power = true, class = true, exec = true, auras = true },
    { unit = "targettarget", key = "tot", w = 110, h = 20, poll = true },
    { unit = "focus", key = "focus", w = 170, h = 34, portrait = true, power = true, class = true, exec = true, auras = true },
    { unit = "focustarget", key = "fot", w = 110, h = 20, poll = true },
    { unit = "pet", key = "pet", w = 130, h = 26, power = true, happy = true },
    { unit = "party1", key = "party", w = 160, h = 34, power = true, party = true, dispel = true, aggro = true },
    { unit = "party2", key = "party", w = 160, h = 34, power = true, party = true, dispel = true, aggro = true },
    { unit = "party3", key = "party", w = 160, h = 34, power = true, party = true, dispel = true, aggro = true },
    { unit = "party4", key = "party", w = 160, h = 34, power = true, party = true, dispel = true, aggro = true },
}
UF.KEYS = { "player", "target", "tot", "focus", "fot", "pet", "party" }
UF.LABEL = { player = "Player", target = "Target", tot = "Target of target", focus = "Focus", fot = "Focus target", pet = "Pet", party = "Party" }
-- the Blizzard frames each key replaces (missing names are skipped: Forever has either PartyFrame or PartyMemberFrameN)
UF.BLIZZARD = { player = { "PlayerFrame" }, target = { "TargetFrame" }, focus = { "FocusFrame" }, pet = { "PetFrame" },
    party = { "PartyFrame", "PartyMemberFrame1", "PartyMemberFrame2", "PartyMemberFrame3", "PartyMemberFrame4" } }
UF.HEALTH_MODES = { "percent", "current", "both", "curmax", "missing", "off" }
UF.RANGE_ALPHA, UF.TICK = 0.55, 0.25
local DEF = { health = "percent", power = "percent", color = "class", partyInRaid = false, execute = 20, auras = true }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function yes(v) return not secret(v) and v == true end -- a plain true; a secret counts as unknown (false)
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function Th() return ns.Theme end

---------------------------------------------------------------- settings (per profile) + on/off (per account)
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function profile() local P = ns.Profiles; local n = P and P.Current and call(P.Current); return type(n) == "string" and n or "Default" end
function UF.Cfg()
    local a = acct()
    if type(a.unitframes) ~= "table" then a.unitframes = {} end
    local c = a.unitframes[profile()]
    if type(c) ~= "table" then c = {}; a.unitframes[profile()] = c end
    for k, v in pairs(DEF) do if type(c[k]) ~= type(v) then c[k] = v end end
    if type(c.frames) ~= "table" then c.frames = {} end
    for _, k in ipairs(UF.KEYS) do if type(c.frames[k]) ~= "boolean" then c.frames[k] = true end end
    return c
end
function UF.On() return acct().unitframes_on == true end
function UF.ReloadPending() return UF.pendingReload == true end

---------------------------------------------------------------- frame parts
local C = {}
local function col(name) local t = Th(); return t and t.FRAME and t.FRAME[name] or { 1, 1, 1 } end
UF.CLASS_COLOURS = setmetatable({}, { __index = function(_, k) return col(k == "rareelite" and "elite" or k) end })

local function tex(f, layer, c, sub)
    local t = f:CreateTexture(nil, layer or "ARTWORK", nil, sub)
    t:SetTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    if c then t:SetVertexColor(c[1], c[2], c[3], c[4] or 1) end
    return t
end
-- 2 px edges just outside the frame: 1 top, 2 bottom, 3 left, 4 right
local function edges(f)
    local e = {}
    for i, p in ipairs({ { "TOPLEFT", -2, 2, "TOPRIGHT", 2, 2, "h" }, { "BOTTOMLEFT", -2, -2, "BOTTOMRIGHT", 2, -2, "h" },
        { "TOPLEFT", -2, 2, "BOTTOMLEFT", -2, -2, "w" }, { "TOPRIGHT", 2, 2, "BOTTOMRIGHT", 2, -2, "w" } }) do
        local t = tex(f, "BORDER", col("edge"))
        t:SetPoint(p[1], f, p[1], p[2], p[3]); t:SetPoint(p[4], f, p[4], p[5], p[6])
        if p[7] == "h" then t:SetHeight(2) else t:SetWidth(2) end
        e[i] = t
    end
    return e
end
local function paintEdges(f, top, side)
    for i, t in ipairs(f.edges) do local c = i <= 2 and top or side; t:SetVertexColor(c[1], c[2], c[3], 1) end
end
-- F340 "dragon" wings: three diamonds per side climbing out of the top corners (our own shapes, no Blizzard art)
local function wings(f)
    local w = {}
    for side = -1, 1, 2 do
        for i, s in ipairs({ 14, 10, 7 }) do
            local t = tex(f, "BORDER")
            t:SetSize(s, s); t:SetRotation(math.pi / 4)
            t:SetPoint("CENTER", f, side < 0 and "TOPLEFT" or "TOPRIGHT", side * (i * 7 - 4), 2 + i * 4)
            t:Hide()
            w[#w + 1] = t
        end
    end
    return w
end

local function bar(f, h)
    local b = _G.CreateFrame("StatusBar", nil, f)
    b:SetStatusBarTexture(Th() and Th().FRAME and Th().FRAME.bar or "Interface\\Buttons\\WHITE8X8")
    b:SetMinMaxValues(0, 1); b:SetValue(0)
    local bg = tex(b, "BACKGROUND", col("track")); bg:SetAllPoints()
    if h then b:SetHeight(h) end
    return b
end
local function text(f, tmpl, point, x, y)
    local fs = f:CreateFontString(nil, "OVERLAY", tmpl or "GameFontHighlightSmall")
    fs:SetPoint(point, x or 0, y or 0)
    fs:SetJustifyH(point:find("RIGHT") and "RIGHT" or point:find("LEFT") and "LEFT" or "CENTER")
    fs:SetWordWrap(false)
    return fs
end

local UNIT_EVENTS = { "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", "UNIT_NAME_UPDATE",
    "UNIT_LEVEL", "UNIT_FACTION", "UNIT_CLASSIFICATION_CHANGED", "UNIT_PORTRAIT_UPDATE", "UNIT_CONNECTION", "UNIT_FLAGS", "UNIT_AURA",
    "UNIT_THREAT_SITUATION_UPDATE" }

local function make(d)
    local f = _G.CreateFrame("Button", "TorporSimUF_" .. d.unit, _G.UIParent, "SecureUnitButtonTemplate")
    f.unit, f.def, f.key = d.unit, d, d.key
    f:SetAttribute("unit", d.unit)
    f:SetAttribute("*type1", "target")
    f:SetAttribute("*type2", "togglemenu") -- the secure unit menu: never UnitPopup from our Lua (taint)
    if d.unit == "player" then f:SetAttribute("toggleForVehicle", true) end
    call(f.RegisterForClicks, f, "AnyUp")
    f:SetSize(d.w, d.h)
    local bg = tex(f, "BACKGROUND", col("track")); bg:SetAllPoints()
    f.edges = edges(f)
    local left = 0
    if d.portrait then
        f.portrait = f:CreateTexture(nil, "ARTWORK")
        f.portrait:SetSize(d.h, d.h); f.portrait:SetPoint("TOPLEFT")
        left = d.h + 1
    end
    local ph = d.power and math.floor(d.h * 0.25 + 0.5) or 0
    f.health = bar(f)
    f.health:SetPoint("TOPLEFT", left, 0); f.health:SetPoint("BOTTOMRIGHT", 0, ph > 0 and ph + 1 or 0)
    if d.power then
        f.power = bar(f, ph)
        f.power:SetPoint("BOTTOMLEFT", left, 0); f.power:SetPoint("BOTTOMRIGHT", 0, 0)
        f.powerText = text(f.power, "GameFontHighlightSmall", "RIGHT", -3, 0)
        f.powerText:SetHeight(ph)
        if ph < 10 then f.powerText:Hide() end
    end
    f.name = text(f.health, d.h < 26 and "GameFontHighlightSmall" or "GameFontHighlight", "LEFT", 4, 0)
    f.name:SetPoint("RIGHT", f.health, "RIGHT", -52, 0)
    f.hpText = text(f.health, "GameFontHighlightSmall", "RIGHT", -4, 0)
    if d.h < 26 then f.hpText:Hide() end
    if d.portrait then
        f.level = text(f, "GameFontNormalSmall", "BOTTOMLEFT", 2, 2)
        f.raid = f:CreateTexture(nil, "OVERLAY"); f.raid:SetSize(16, 16); f.raid:SetPoint("CENTER", f, "TOP", 0, 0); f.raid:Hide()
    end
    if d.party or d.unit == "player" then
        f.leader = f:CreateTexture(nil, "OVERLAY"); f.leader:SetSize(14, 14); f.leader:SetPoint("CENTER", f, "TOPLEFT", 2, 0)
        f.leader:SetTexture("Interface\\GroupFrame\\UI-Group-LeaderIcon"); f.leader:Hide()
    end
    if d.status then
        f.state = f:CreateTexture(nil, "OVERLAY"); f.state:SetSize(18, 18); f.state:SetPoint("CENTER", f.portrait, "BOTTOMRIGHT", -2, 2)
        f.state:SetTexture("Interface\\CharacterFrame\\UI-StateIcon"); f.state:Hide()
    end
    if d.class then f.wings = wings(f) end
    if d.exec then
        local pct = UF.Cfg().execute
        f.exec = tex(f.health, "OVERLAY", col("execute")); f.exec:SetAllPoints(); f.exec:SetAlpha(0)
        f.execLine = tex(f.health, "OVERLAY", col("execute"))
        f.execLine:SetWidth(1); f.execLine:SetPoint("TOP", f.health, "TOPLEFT", (d.w - left) * pct / 100, 0); f.execLine:SetPoint("BOTTOM", f.health, "BOTTOMLEFT", (d.w - left) * pct / 100, 0)
        f.execLine:SetAlpha(0.6)
    end
    if d.dispel then -- Lua-path glow (the AuraFilter container glow replaces it when the client has containers)
        f.dispel = tex(f, "BACKGROUND", col("dispel"), -1)
        f.dispel:SetPoint("TOPLEFT", -4, 4); f.dispel:SetPoint("BOTTOMRIGHT", 4, -4); f.dispel:SetAlpha(0.8); f.dispel:Hide()
    end
    if d.happy then f.happy = text(f.health, "GameFontNormalSmall", "RIGHT", -4, 0) end
    if d.unit == "target" or d.unit == "focus" then -- F326 cast bars dock here
        f.castAnchor = _G.CreateFrame("Frame", nil, f); f.castAnchor:SetSize(d.w, 14); f.castAnchor:SetPoint("TOP", f, "BOTTOM", 0, -6)
    end
    for _, e in ipairs(UNIT_EVENTS) do call(f.RegisterUnitEvent, f, e, d.unit) end
    f:SetScript("OnEvent", function(self, e, unit) UF.OnUnitEvent(self, e, unit) end)
    return f
end

---------------------------------------------------------------- refresh (no Lua decision on a secret anywhere below)
local POWER = { MANA = { 0, 0.55, 1 }, RAGE = { 0.9, 0.15, 0.15 }, ENERGY = { 1, 0.85, 0.1 }, FOCUS = { 1, 0.5, 0.25 } }
local function exists(u) return yes(call(_G.UnitExists, u) and true or false) end
local function offline(u) local v = call(_G.UnitIsConnected, u); return not secret(v) and v == false end

function C.health(f)
    local u, cfg = f.unit, UF.Cfg()
    local MH = ns.MobHealth
    if MH then MH.Fill(f.health, u) else f.health:SetMinMaxValues(0, call(_G.UnitHealthMax, u) or 1); f.health:SetValue(call(_G.UnitHealth, u) or 0) end
    local c
    f.off = offline(u)
    if f.off then c = col("offline")
    elseif yes(call(_G.UnitIsTapDenied, u)) then c = col("tapped")
    elseif yes(call(_G.UnitIsPlayer, u)) then
        local _, cls = call(_G.UnitClass, u)
        c = cfg.color == "class" and type(cls) == "string" and not secret(cls) and Th().ClassColor(cls) or col("health")
    else
        local r = call(_G.UnitReaction, u, "player")
        c = (type(r) ~= "number" or secret(r)) and col("health") or r <= 3 and col("hostile") or r == 4 and col("neutral") or col("friendly")
    end
    f.health:SetStatusBarColor(c[1], c[2], c[3], 1)
    if f.hpText then
        if f.off then f.hpText:SetText("Offline")
        elseif MH then MH.Text(f.hpText, u, cfg.health)
        else f.hpText:SetText("") end
    end
    if f.exec and MH and MH.Indicator then MH.Indicator({ f.exec }, u, cfg.execute, 0.35) end
end

function C.power(f)
    if not f.power then return end
    local u = f.unit
    local max, cur = call(_G.UnitPowerMax, u), call(_G.UnitPower, u)
    f.power:SetMinMaxValues(0, max or 1)
    f.power:SetValue(cur or 0) -- a secret goes straight into the sink
    local _, tok = call(_G.UnitPowerType, u)
    local pc = _G.PowerBarColor and type(tok) == "string" and not secret(tok) and _G.PowerBarColor[tok]
    local c = (type(pc) == "table" and pc.r and { pc.r, pc.g, pc.b }) or POWER[tok] or POWER.MANA
    if offline(u) then c = col("offline") end
    f.power:SetStatusBarColor(c[1], c[2], c[3], 1)
    local fs, mode = f.powerText, UF.Cfg().power
    if not fs then return end
    if mode == "off" then fs:SetText(""); return end
    if not secret(max) and not secret(cur) then
        if type(max) ~= "number" or max <= 0 or type(cur) ~= "number" then fs:SetText(""); return end
        fs:SetText(mode == "current" and string.format("%.0f", cur) or string.format("%.0f%%", cur / max * 100))
    elseif not pcall(function() fs:SetText(_G.AbbreviateNumbers(cur)) end) then fs:SetText("") end -- F370 T2: the secret into SetText
end

function C.info(f)
    local u, d = f.unit, f.def
    local n = call(_G.UnitName, u)
    if not pcall(f.name.SetText, f.name, n or "") then f.name:SetText("") end
    if f.level then
        local l = call(_G.UnitLevel, u)
        f.level:SetText((type(l) ~= "number" or secret(l)) and "" or l > 0 and string.format("%.0f", l) or "??")
    end
    if f.portrait then call(_G.SetPortraitTexture, f.portrait, u) end
    if f.raid then
        local i = call(_G.GetRaidTargetIndex, u)
        if type(i) == "number" and not secret(i) and i >= 1 and i <= 8 then
            local c, r = (i - 1) % 4, math.floor((i - 1) / 4)
            f.raid:SetTexture("Interface\\TargetingFrame\\UI-RaidTargetingIcons")
            f.raid:SetTexCoord(c / 4, (c + 1) / 4, r / 4, (r + 1) / 4); f.raid:Show()
        else f.raid:Hide() end
    end
    if f.leader then f.leader:SetShown(yes(call(_G.UnitIsGroupLeader, u))) end
    if f.state then
        if yes(call(_G.UnitAffectingCombat, "player")) then f.state:SetTexCoord(0.5, 1, 0, 0.484375); f.state:Show()
        elseif yes(call(_G.IsResting)) then f.state:SetTexCoord(0, 0.5, 0, 0.421875); f.state:Show()
        else f.state:Hide() end
    end
    if f.happy then
        local P = _G.C_PetInfo
        local h = P and call(P.GetPetHappiness)
        local w = type(h) == "number" and not secret(h) and ({ "Unhappy", "Content", "Happy" })[h]
        f.happy:SetText(w or "")
    end
    if d.class then C.class(f) end
end

-- F340: elite gold, rare silver, rare-elite gold top/bottom + silver sides, boss red; wings on the three elite/rare kinds
local KIND = { elite = "elite", worldboss = "boss", rare = "rare", rareelite = "rareelite" }
function C.class(f)
    local v = call(_G.UnitClassification, f.unit)
    local k = type(v) == "string" and not secret(v) and KIND[v] or nil
    f.classKind = k
    if k == "rareelite" then paintEdges(f, col("elite"), col("rare"))
    elseif k then local c = col(k); paintEdges(f, c, c)
    else f.classKind = nil; C.border(f) end
    for i, w in ipairs(f.wings or {}) do
        local c = (k == "rare" or (k == "rareelite" and i > 3)) and col("rare") or col("elite")
        w:SetVertexColor(c[1], c[2], c[3], 1)
        w:SetShown(k ~= nil and k ~= "boss")
    end
end

-- threat 2-3 = has aggro; a secret status goes through the F295 compare reader (off or failed = no border)
function C.aggro(f)
    if not f.def.aggro then return end
    local v = call(_G.UnitThreatSituation, f.unit)
    local on
    if secret(v) then local S = ns.Secrets; on = S and S.AtLeast and S.AtLeast(v, 2, 0, 3) == true or false
    else on = type(v) == "number" and v >= 2 end
    f.aggro = on
    C.border(f)
end
function C.border(f)
    if f.classKind then return end
    local c = f.aggro and col("aggro") or col("edge")
    paintEdges(f, c, c)
end

-- party/player dispel: the AuraFilter container glow when the client has it (no Lua read), else the client's own RAID filter
-- (HARMFUL|RAID = debuffs I can dispel): presence only, nothing compared
function C.dispel(f)
    if not f.dispel then return end
    if f.glow then f.dispel:Hide(); return end
    local U = _G.C_UnitAuras
    local ok, a = pcall(U and U.GetAuraDataByIndex or error, f.unit, 1, "HARMFUL|RAID")
    f.dispel:SetShown(ok and not secret(a) and type(a) == "table")
end

-- RaidFrames.lua (F320) builds its buttons from the same parts and refreshes them with the same functions
UF.C, UF.kit = C, { tex = tex, edges = edges, bar = bar, text = text, col = col }

function UF.Refresh(f)
    if not exists(f.unit) then return end
    C.info(f); C.health(f); C.power(f); C.aggro(f); C.dispel(f)
end
function UF.RefreshUnit(u) local f = UF.frames[u]; if f then UF.Refresh(f) end end
function UF.RefreshAll() for _, f in pairs(UF.frames) do UF.Refresh(f) end end

local PART = { UNIT_HEALTH = C.health, UNIT_MAXHEALTH = C.health, UNIT_POWER_UPDATE = C.power, UNIT_MAXPOWER = C.power,
    UNIT_DISPLAYPOWER = C.power, UNIT_AURA = C.dispel, UNIT_THREAT_SITUATION_UPDATE = C.aggro, UNIT_CLASSIFICATION_CHANGED = C.info }
function UF.OnUnitEvent(f, e, unit)
    if unit ~= f.unit then return end -- the fake client and RegisterUnitEvent without a unit filter
    local p = PART[e]
    if p then p(f) else UF.Refresh(f) end
end

---------------------------------------------------------------- visibility (secure: out of combat only)
local function cond(unit)
    local c = "[@" .. unit .. ",exists] show; hide"
    if unit:find("^party") and not UF.Cfg().partyInRaid then c = "[group:raid] hide; " .. c end
    return c
end
local function unwatch(f)
    if f.watched == "unitwatch" then call(_G.UnregisterUnitWatch, f) elseif f.watched == "statedriver" then call(_G.UnregisterStateDriver, f, "visibility") end
    f.watched = nil
end
-- RegisterUnitWatch is FrameXML (absent from the generated ledger): probe, else a state driver on "visibility"
local function watch(f)
    unwatch(f)
    if f.unit == "player" then f:Show(); return "always" end
    local raidRule = f.unit:find("^party") and not UF.Cfg().partyInRaid
    if type(_G.RegisterUnitWatch) == "function" and not (raidRule and type(_G.RegisterStateDriver) == "function") then
        _G.RegisterUnitWatch(f); f.watched = "unitwatch"
    elseif type(_G.RegisterStateDriver) == "function" then
        _G.RegisterStateDriver(f, "visibility", cond(f.unit)); f.watched = "statedriver"
    else f:Show(); f.watched = nil; return "none" end
    return f.watched
end

-- (re)apply the active profile's frame set; in combat it waits -> "applied" | "queued" | "off"
function UF.Apply()
    if not UF.built then return "off" end
    if combat() then UF.pendingApply = true; return "queued" end
    UF.pendingApply = nil
    local cfg, W = UF.Cfg(), ns.Swap
    -- park Blizzard's twin of every frame that is on (a frame switched on later too); one switched off stays parked until a /reload
    for key, names in pairs(UF.BLIZZARD) do
        if cfg.frames[key] then for _, n in ipairs(names) do if W and W.Park then W.Park(_G[n]) end end end
    end
    UF.watch = nil
    for _, d in ipairs(UF.LIST) do
        local f = UF.frames[d.unit]
        if cfg.frames[d.key] then
            local how = watch(f)
            if how ~= "always" then UF.watch = UF.watch or how end -- the first non-player frame (target): what /tsim dump reports
        else unwatch(f); f:Hide() end
    end
    UF.RefreshAll()
    return "applied"
end

-- aura rows (target/focus) and the container dispel glow (party/player): built when the client has aura containers, out of combat
function UF.Rebuild()
    if not UF.built or combat() then return end
    local AF = ns.AuraFilter
    if not (AF and AF.HasContainers and AF.HasContainers()) then return end
    for _, f in pairs(UF.frames) do
        if f.def.dispel and not f.glow then f.glow = AF.DispelGlow(f.health, false, f.unit) or nil; C.dispel(f) end
        -- ponytail: target/focus rows use the hostile direction fixed at acquire; re-acquire per target when friendly rows matter
        if f.def.auras and UF.Cfg().auras and not f.auraSet then
            local s = AF.Acquire(f, f.unit, f.unit, true)
            if s then
                f.auraSet = s
                pcall(function()
                    s.A:ClearAllPoints(); s.A:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 0, -24)
                    s.B:ClearAllPoints(); s.B:SetPoint("TOPLEFT", s.A, "BOTTOMLEFT", 0, -2)
                    s.S:ClearAllPoints(); s.S:SetPoint("LEFT", f, "RIGHT", 6, 0)
                end)
            end
        end
    end
end

---------------------------------------------------------------- build (once, out of combat) + Blizzard's frames parked
local SPOT = { player = { "CENTER", "CENTER", -280, -200 }, target = { "CENTER", "CENTER", 280, -200 }, focus = { "CENTER", "CENTER", 520, -60 },
    party1 = { "LEFT", "LEFT", 24, 160 } }
local PARTS = { player = "uf_player", target = "uf_target", focus = "uf_focus", party1 = "uf_party" }
local function place(f)
    local u = f.unit
    if SPOT[u] then f:SetPoint(SPOT[u][1], _G.UIParent, SPOT[u][2], SPOT[u][3], SPOT[u][4])
    elseif u == "targettarget" then f:SetPoint("TOPRIGHT", UF.frames.target, "BOTTOMRIGHT", 0, -8)
    elseif u == "focustarget" then f:SetPoint("TOPRIGHT", UF.frames.focus, "BOTTOMRIGHT", 0, -8)
    elseif u == "pet" then f:SetPoint("TOPLEFT", UF.frames.player, "BOTTOMLEFT", 0, -10)
    else f:SetPoint("TOPLEFT", UF.frames["party" .. (tonumber(u:sub(6)) - 1)], "BOTTOMLEFT", 0, -16) end
end
local function arrange()
    local A = ns.Arrange
    if not (A and A.parts and A.Attach) then return end
    for u, k in pairs(PARTS) do
        local f = UF.frames[u]
        if not A.parts[k] then
            A.parts[k] = { key = k, name = (u == "party1" and "Party frames" or (UF.LABEL[f.key] .. " frame")), mod = "UnitFrames", w = f.def.w,
                h = f.def.h, grow = "CENTER", def = SPOT[u], secure = true }
            A.ORDER[#A.ORDER + 1] = k
        end
        pcall(A.Attach, k, f)
    end
end

function UF.Build()
    if UF.built then return true end
    if combat() then UF.pendingBuild = true; return false end
    UF.pendingBuild = nil
    for _, d in ipairs(UF.LIST) do UF.frames[d.unit] = make(d) end
    for _, d in ipairs(UF.LIST) do place(UF.frames[d.unit]) end
    UF.built = true
    arrange()
    UF.Apply()
    UF.Rebuild()
    if ns.ClickCast then ns.ClickCast.Apply() end -- F321: click-cast attributes on the new buttons
    local CT = _G.C_Timer
    if CT and CT.NewTicker and not UF.ticker then UF.ticker = CT.NewTicker(UF.TICK, function() pcall(UF.Tick) end) end
    return true
end

-- the one shared ticker: party range alpha (UnitInRange is secret-returning: SetAlphaFromBoolean when it is) and the polled
-- target-of-target / focus-target bars (no unit events for them)
function UF.Range(f, unit)
    local inR, checked = call(_G.UnitInRange, unit)
    if secret(inR) then if f.SetAlphaFromBoolean then pcall(f.SetAlphaFromBoolean, f, inR, 1, UF.RANGE_ALPHA) end
    else f:SetAlpha((checked == true and inR == false) and UF.RANGE_ALPHA or 1) end
end
function UF.Tick()
    for _, d in ipairs(UF.LIST) do
        local f = UF.frames[d.unit]
        if f and f:IsShown() then
            if d.poll then UF.Refresh(f)
            elseif d.party then UF.Range(f, d.unit) end
        end
    end
end

---------------------------------------------------------------- on/off, reload
-- on: built now (or after combat); off: Blizzard's frames come back only with a /reload, so it just marks the reload as pending
function UF.SetOn(v)
    acct().unitframes_on = v and true or false
    if v then UF.pendingReload = nil; return UF.Build() end
    if UF.built then UF.pendingReload = true end
    if UF.Paint then pcall(UF.Paint) end
    return true
end
function UF.Reload()
    if combat() then return false end
    local f = (_G.C_UI and _G.C_UI.Reload) or _G.ReloadUI
    if type(f) ~= "function" then return false end
    f()
    return true
end

function UF.OnEvent(e, a1)
    if e == "ADDON_LOADED" and a1 == "TorporSim" then
        local a = acct()
        if a.unitframes_on == nil then a.unitframes_on = a.lastSeenVersion == nil; UF.fresh = not a.unitframes_on end -- new install: on
    elseif e == "PLAYER_LOGIN" then
        if UF.On() then UF.Build()
        elseif UF.fresh and not acct().unitframes_told then
            acct().unitframes_told = true
            say("4.20: TorporSim unit frames (player, target, focus, pet, party) - turn them on in Settings > Frames > Unit frames.")
        end
        local em = _G.EditModeManagerFrame
        if type(em) == "table" and em.HookScript then
            pcall(em.HookScript, em, "OnShow", function() if UF.built then say("TorporSim unit frames are on; move them with /tsim arrange.") end end)
        end
    elseif e == "PLAYER_ENTERING_WORLD" then UF.Rebuild(); if UF.built then UF.RefreshAll() end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if UF.pendingBuild and UF.On() then UF.Build() end
        if UF.pendingApply then UF.Apply() end
        UF.Rebuild()
        UF.RefreshUnit("player")
        if UF.Paint then pcall(UF.Paint) end
    elseif not UF.built then return
    elseif e == "PLAYER_REGEN_DISABLED" or e == "PLAYER_UPDATE_RESTING" then UF.RefreshUnit("player")
    elseif e == "PLAYER_TARGET_CHANGED" then UF.RefreshUnit("target"); UF.RefreshUnit("targettarget")
    elseif e == "PLAYER_FOCUS_CHANGED" then UF.RefreshUnit("focus"); UF.RefreshUnit("focustarget")
    elseif e == "UNIT_TARGET" then if a1 == "target" then UF.RefreshUnit("targettarget") elseif a1 == "focus" then UF.RefreshUnit("focustarget") end
    elseif e == "UNIT_PET" then if a1 == "player" then UF.RefreshUnit("pet") end
    else UF.RefreshAll() end -- GROUP_ROSTER_UPDATE, RAID_TARGET_UPDATE, PARTY_LEADER_CHANGED
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
            "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UNIT_TARGET", "UNIT_PET", "GROUP_ROSTER_UPDATE", "RAID_TARGET_UPDATE",
            "PARTY_LEADER_CHANGED", "PLAYER_UPDATE_RESTING" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1) UF.OnEvent(e, a1) end)
        UF.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Frames > Unit frames
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptUF_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptUF_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
local MODE_LABEL = { percent = "percent", current = "current", both = "current + percent", curmax = "current / max", missing = "missing", off = "off" }
function UF.SetHealthText(mode)
    for _, m in ipairs(UF.HEALTH_MODES) do if m == mode then UF.Cfg().health = mode; if UF.built then UF.RefreshAll() end; return true end end
    return false
end
function UF.SetFrame(key, on)
    if not UF.LABEL[key] then return false end
    UF.Cfg().frames[key] = on and true or false
    UF.Apply()
    return true
end
function UF.SetPartyInRaid(on) UF.Cfg().partyInRaid = on and true or false; UF.Apply(); return true end

function UF.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Unit frames")
    local dy = y - 34
    local master = check(parent, "on", 16, dy, "TorporSim unit frames (player, target, focus, pet, party)", UF.On, function(v) UF.SetOn(v) end,
        "Replaces Blizzard's player, target, focus, pet and party frames. Switching back to Blizzard's frames needs a reload.")
    local Tm = Th()
    local rb = Tm and Tm.Button and Tm.Button(parent, "Reload now", 100, function() UF.Reload() end)
    if rb then rb:SetPoint("TOPLEFT", 420, dy - 2); rb.tip = "Blizzard's frames come back after a reload (not in combat)." end
    local note = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 48, dy - 26); note:SetText("Needs a reload to switch back to Blizzard's frames.")
    function UF.Paint()
        master:SetChecked(UF.On())
        if rb then rb:SetShown(UF.ReloadPending()); if rb.SetEnabled then rb:SetEnabled(not combat()) end end
        note:SetText(UF.ReloadPending() and "Off after a reload: Blizzard's frames come back then." or "Needs a reload to switch back to Blizzard's frames.")
    end
    UF.Paint()
    dy = dy - 48
    for i, k in ipairs(UF.KEYS) do
        local x, row = (i % 2 == 1) and 32 or 260, math.floor((i - 1) / 2)
        check(parent, k, x, dy - row * 26, UF.LABEL[k], function() return UF.Cfg().frames[k] end, function(v) UF.SetFrame(k, v) end,
            "Off: our frame stays hidden (Blizzard's comes back after a reload).")
    end
    dy = dy - math.ceil(#UF.KEYS / 2) * 26 - 4
    check(parent, "raid", 32, dy, "Party frames in a raid too", function() return UF.Cfg().partyInRaid end, function(v) UF.SetPartyInRaid(v) end,
        "Off: raids use the raid frames.")
    check(parent, "class", 260, dy, "Class colours on health bars", function() return UF.Cfg().color == "class" end,
        function(v) UF.Cfg().color = v and "class" or "flat"; if UF.built then UF.RefreshAll() end end)
    dy = dy - 32
    if Tm and Tm.Button then
        local hb
        hb = Tm.Button(parent, "Health text: " .. MODE_LABEL[UF.Cfg().health], 200, function()
            local cur, nxt = UF.Cfg().health, UF.HEALTH_MODES[1]
            for i, m in ipairs(UF.HEALTH_MODES) do if m == cur then nxt = UF.HEALTH_MODES[i % #UF.HEALTH_MODES + 1] end end
            UF.SetHealthText(nxt); hb:SetText("Health text: " .. MODE_LABEL[nxt])
        end)
        hb:SetPoint("TOPLEFT", 32, dy)
        local mb = Tm.Button(parent, "Move unit frames", 150, function()
            local A = ns.Arrange
            if A and A.Enter then local ok, why = A.Enter(); if not ok then say(why or "not now") end end
        end)
        mb:SetPoint("LEFT", hb, "RIGHT", 12, 0)
        mb.tip = "Opens arrange mode (/tsim arrange); unit frames move out of combat only."
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a click or a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("unitframes.status", { kind = "read", desc = "TorporSim unit frames: on, reload pending, which frames, health text, party in raid",
        returns = "{ on, reload_pending, built, watch, frames = { key = on }, health_text, party_in_raid }",
        run = function()
            local c = UF.Cfg()
            local fr = {}
            for _, k in ipairs(UF.KEYS) do fr[k] = c.frames[k] end
            return { on = UF.On(), reload_pending = UF.ReloadPending(), built = UF.built, watch = UF.watch, frames = fr, health_text = c.health, party_in_raid = c.partyInRaid }
        end })
    Tools.Register("unitframes.set_on", { kind = "action", desc = "Turn TorporSim unit frames on (now) or off (Blizzard's come back after a reload)",
        args = { on = { type = "boolean", req = true } }, run = function(a) UF.SetOn(a.on); return true end })
    Tools.Register("unitframes.set_frame", { kind = "action", desc = "Show or hide one of our unit frames",
        args = { frame = { type = "enum", req = true, values = UF.KEYS }, on = { type = "boolean", req = true } },
        run = function(a) return UF.SetFrame(a.frame, a.on) end })
    Tools.Register("unitframes.set_health_text", { kind = "action", desc = "Health text on the unit frames",
        args = { mode = { type = "enum", req = true, values = UF.HEALTH_MODES } }, run = function(a) return UF.SetHealthText(a.mode) end })
    Tools.Register("unitframes.set_party_in_raid", { kind = "action", desc = "Show the party frames in a raid too",
        args = { on = { type = "boolean", req = true } }, run = function(a) return UF.SetPartyInRaid(a.on) end })
    Tools.Register("unitframes.unlock", { kind = "action", desc = "Open arrange mode to move the unit frames",
        run = function() local A = ns.Arrange; local ok, why = A and A.Enter and A.Enter(); if not ok then error(why or "arrange mode missing", 0) end; return true end })
end

return UF
