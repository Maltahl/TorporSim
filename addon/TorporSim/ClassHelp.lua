-- TorporSim: small class helpers next to the minimap (4.20, no window of their own).
--   Track (F206, spec naowh-tracking-reminder.md): one icon per racial/class tracking you know but have not turned on. Left click turns it
--     on (minimap slot, else a secure cast), right click hides the row until the next zone. Hidden in combat, dead, on a taxi, without
--     control and (by default) in instances. Strip.lua stays John's screenshot channel; this row is ours.
--   Drawer (F179, spec naowh-combat-small.md): one small strip of flyouts for totems, portals, poisons, food and water, gadgets.
--   The paladin bless bar (F195) is in Blessings.lua and docks under this row.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CH = {}
ns.ClassHelp = CH

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 7) end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function char() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end

---------------------------------------------------------------- tracking reminder (F206)
local TR = {}
CH.Track = TR
-- spell ids checked in the Forever client (wago SpellName, 1.60.1.71309); race/class are game facts
TR.CANDIDATES = {
    { id = 2481, kind = "racial", race = "Dwarf" },
    { id = 1494, class = "HUNTER" }, { id = 19883, class = "HUNTER" }, { id = 19884, class = "HUNTER" }, { id = 19885, class = "HUNTER" },
    { id = 19880, class = "HUNTER" }, { id = 19878, class = "HUNTER" }, { id = 19882, class = "HUNTER" }, { id = 19879, class = "HUNTER" },
    { id = 5225, class = "DRUID", cat = true }, { id = 5502, class = "PALADIN" }, { id = 5500, class = "WARLOCK" },
}
TR.GATHER = { [2383] = true, [2580] = true, [43308] = true } -- not reminded, but they count as the one running tracking
local CAT_FORM = 1

function TR.Cfg()
    local c = char()
    if type(c.trackRemind) ~= "table" then c.trackRemind = {} end
    local d = c.trackRemind
    if d.racial == nil then d.racial = true end
    if d.class == nil then d.class = true end
    if type(d.off) ~= "table" then d.off = {} end
    return d
end

-- minimap tracking slots: spellID -> { slot, active }. GetTrackingInfo may return a table or the older value list.
function TR.Slots()
    local M = _G.C_Minimap
    local out = {}
    if not M then return out end
    for i = 1, tonumber((pc(M.GetNumTrackingTypes))) or 0 do
        local a, _, active, _, _, spellID = pc(M.GetTrackingInfo, i)
        if type(a) == "table" then active, spellID = a.active, a.spellID end
        if tonumber(spellID) and not secret(spellID) then out[spellID] = { slot = i, active = (not secret(active)) and active and true or false } end
    end
    return out
end
local lastAura = {} -- spell -> last readable "is on" for slot-less tracking
local function auraOn(id)
    local C = _G.C_Secrets
    if C and pc(C.ShouldAurasBeSecret) then return lastAura[id] end
    local UA = _G.C_UnitAuras
    local a = UA and pc(UA.GetPlayerAuraBySpellID, id)
    if secret(a) then return lastAura[id] end
    lastAura[id] = a ~= nil
    return lastAura[id]
end
local function known(id) local B = _G.C_SpellBook; return B and pc(B.IsSpellKnown, id) and true or false end

-- the candidates to show now (not snoozed / hidden rules: those are Visible's)
function TR.Shown()
    local cfg = TR.Cfg()
    local _, cls = pc(_G.UnitClass, "player")
    local _, race = pc(_G.UnitRace, "player")
    local slots = TR.Slots()
    local classBusy = false
    for id, s in pairs(slots) do
        if s.active and (TR.GATHER[id]) then classBusy = true end
    end
    local list = {}
    for _, c in ipairs(TR.CANDIDATES) do
        local mine = (c.race and c.race == race) or (c.class and c.class == cls)
        if mine and known(c.id) then
            local s = slots[c.id]
            local active = s and s.active or (not s and auraOn(c.id)) or false
            if c.class and active then classBusy = true end
            list[#list + 1] = { id = c.id, slot = s and s.slot, active = active, c = c }
        end
    end
    local out = {}
    for _, e in ipairs(list) do
        local c = e.c
        local want = (c.kind == "racial" and cfg.racial) or (c.class and cfg.class)
        if want and not cfg.off[e.id] and not e.active and not (c.class and classBusy)
            and not (c.cat and tonumber((pc(_G.GetShapeshiftFormID))) ~= CAT_FORM) then out[#out + 1] = e end
    end
    return out
end

local snoozed = false
function TR.Visible()
    local cfg = TR.Cfg()
    if not cfg.on or snoozed or inCombat() then return false end
    if pc(_G.UnitIsDeadOrGhost, "player") or pc(_G.UnitOnTaxi, "player") then return false end
    if _G.HasFullControl and not pc(_G.HasFullControl) then return false end
    if pc(_G.IsInInstance) and not cfg.inside_instances then return false end
    return true
end

TR.buttons = {}
local function row()
    if TR.row then return TR.row end
    local r = _G.CreateFrame("Frame", "TorporSimTrackRemind", _G.UIParent)
    local mm = _G.Minimap
    if mm then r:SetPoint("TOPRIGHT", mm, "BOTTOMRIGHT", 0, -18) else r:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -20, -200) end
    r:SetSize(1, 26)
    TR.row = r
    return r
end
local function button(i)
    local b = TR.buttons[i]
    if b then return b end
    b = _G.CreateFrame("Button", "TorporSimTrack" .. i, row(), "SecureActionButtonTemplate")
    b:SetSize(24, 24)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp") -- mouse-up only: acting on both would toggle twice
    b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetAllPoints()
    b:HookScript("OnClick", function(self, btn, down) pcall(TR.OnClick, self, btn, down) end)
    b:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if not tip then return end
        tip:SetOwner(self, "ANCHOR_BOTTOMLEFT")
        local sp = _G.C_Spell
        tip:AddLine((sp and pc(sp.GetSpellName, self.spell)) or "Tracking", 1, 1, 1)
        tip:AddLine("Left click: turn it on. Right click: hide until the next zone.", 0.8, 0.8, 0.8, true)
        tip:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    TR.buttons[i] = b
    return b
end
-- rebuild the icons (secure attributes: out of combat only)
-- the row parents secure buttons, so it is protected: no Show/Hide/SetSize in combat (hidden at PLAYER_REGEN_DISABLED, rebuilt at ENABLED)
function TR.Refresh()
    if inCombat() then return end
    local r = row()
    if not TR.Visible() then r:Hide(); return end
    local list = TR.Shown()
    for i, e in ipairs(list) do
        local b = button(i)
        b.spell, b.slot = e.id, e.slot
        local sp = _G.C_Spell
        b.icon:SetTexture(sp and pc(sp.GetSpellTexture, e.id) or 134400)
        if e.slot then b:SetAttribute("type1", nil); b:SetAttribute("spell1", nil)
        else b:SetAttribute("type1", "spell"); b:SetAttribute("spell1", e.id) end
        b:ClearAllPoints(); b:SetPoint("TOPRIGHT", r, "TOPRIGHT", -(i - 1) * 26, 0)
        b:Show()
    end
    for i = #list + 1, #TR.buttons do TR.buttons[i]:Hide() end
    r:SetSize(math.max(1, #list * 26), 26)
    if #list > 0 then r:Show() else r:Hide() end
end
function TR.OnClick(b, btn, down)
    if down then return end
    if btn == "RightButton" then snoozed = true; if TR.row then TR.row:Hide() end; return end
    if b.slot then
        local M = _G.C_Minimap
        if M and M.SetTracking then pc(M.SetTracking, b.slot, true) end -- on, never a toggle that could turn it off
    end
    -- slot-less: the secure button already cast the spell; the icon clears when the aura shows
end

local EVENTS = { "MINIMAP_UPDATE_TRACKING", "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA",
    "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST", "PLAYER_CONTROL_LOST", "PLAYER_CONTROL_GAINED" }
function TR.OnEvent(e)
    if e == "ZONE_CHANGED_NEW_AREA" or e == "PLAYER_ENTERING_WORLD" then snoozed = false end
    if e == "PLAYER_REGEN_DISABLED" then if TR.row then TR.row:Hide() end; return end
    TR.Refresh() -- in combat it only hides and marks the rebuild pending
end
-- event registration exists only while the option is on (UNIT_AURA for the player; the form event only for a druid)
function TR.Apply()
    local on = TR.Cfg().on and true or false
    if not on and not TR.events then return end
    local f = TR.events or _G.CreateFrame("Frame")
    TR.events = f
    f:SetScript("OnEvent", function(_, e) pcall(TR.OnEvent, e) end)
    for _, e in ipairs(EVENTS) do if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end end
    if on then
        if f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, "UNIT_AURA", "player") end
        local _, cls = pc(_G.UnitClass, "player")
        if cls == "DRUID" and known(5225) then f:RegisterEvent("UPDATE_SHAPESHIFT_FORM") end
        TR.Refresh()
    else
        f:UnregisterEvent("UNIT_AURA"); f:UnregisterEvent("UPDATE_SHAPESHIFT_FORM")
        if TR.row and not inCombat() then TR.row:Hide() end
    end
end

---------------------------------------------------------------- GCD strip + downtime % (F259, spec naowh-combat-hud.md s4)
-- Own casts are never secret: every successful cast puts its icon on a strip that scrolls left over `seconds`; casts within 0.25 s
-- stack into lanes. Under the icons an activity bar marks the time spent casting or on the GCD. After each fight the share of active
-- time is kept (last 10, this character) and, for fights of 20 s and more, said in one chat line. Off by default (Settings, John).
local G = { strip = {}, spans = {}, KEEP = 10, QUIET = 5, LANE_GAP = 0.25, LANES = 3, SUMMARY_MIN = 20, W = 200, ICON = 18 }
CH.Gcd = G
-- Forever has no GCD spell: a rank-1 spell per class with no cooldown of its own (wago SpellCooldowns wowf 1.60.1.71346:
-- StartRecoveryTime only, 1500 ms; Sinister Strike 1000 ms) is the probe
G.BASE = { WARRIOR = 6673, PALADIN = 635, HUNTER = 1978, ROGUE = 1752, PRIEST = 585, SHAMAN = 403, MAGE = 133, WARLOCK = 686, DRUID = 5176 }
local function now() return tonumber((pc(_G.GetTime))) or 0 end

function G.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.hud) ~= "table" then d.hud = {} end
    if type(d.hud.gcd) ~= "table" then d.hud.gcd = {} end
    local c = d.hud.gcd
    if c.summary == nil then c.summary = true end
    if c.onlyInCombat == nil then c.onlyInCombat = true end
    if type(c.seconds) ~= "number" then c.seconds = 4 end
    return c
end
function G.Fights()
    local c = char()
    if type(c.gcd) ~= "table" then c.gcd = {} end
    if type(c.gcd.fights) ~= "table" then c.gcd.fights = {} end
    return c.gcd.fights
end
function G.Last() return G.Fights()[1] end

-- -> on the GCD now (unknown counts as yes), GCD length (last readable, else 1.5 s; rogue 1 s)
local lastLen
function G.Probe()
    local _, cls = pc(_G.UnitClass, "player")
    local sp, id = _G.C_Spell, G.BASE[cls]
    local cd = sp and id and pc(sp.GetSpellCooldown, id)
    if type(cd) ~= "table" then return true, lastLen or (cls == "ROGUE" and 1.0 or 1.5) end
    local d = cd.duration
    if not secret(d) and type(d) == "number" and d > 0 and d <= 2 then lastLen = d end
    local on = cd.isOnGCD
    return secret(on) or on ~= false, lastLen or (cls == "ROGUE" and 1.0 or 1.5)
end
function G.Len() return select(2, G.Probe()) end

-- busy time as merged spans (events arrive in order, so only the last span can overlap)
local function busy(a, b)
    local s = G.spans
    local l = s[#s]
    if l and a <= l.b then
        if b > l.b then l.b = b end
        if a < l.a then l.a = a end
    else s[#s + 1] = { a = a, b = b } end
end
local function prune(t)
    local secs = G.Cfg().seconds
    local keep = t - secs
    if G.fight and G.fight.t0 < keep then keep = G.fight.t0 end
    local s = G.strip
    while s[1] and s[1].t < t - secs do table.remove(s, 1) end
    s = G.spans
    while s[1] and s[1].b < keep do table.remove(s, 1) end
end

function G.Push(spell, t)
    local s = G.strip
    local l = s[#s]
    local lane = (l and t - l.t < G.LANE_GAP) and math.min(l.lane + 1, G.LANES) or 1
    s[#s + 1] = { t = t, spell = spell, lane = lane }
    if G.fight then G.fight.casts = G.fight.casts + 1 end
    G.Wake()
end

function G.EndFight(t)
    local f = G.fight
    G.fight = nil
    if not f then return end
    local dur, act = t - f.t0, 0
    for _, s in ipairs(G.spans) do
        local a, b = math.max(s.a, f.t0), math.min(s.b, t)
        if b > a then act = act + b - a end
    end
    local pct = dur > 0 and math.floor(act / dur * 100 + 0.5) or 0
    local l = G.Fights()
    table.insert(l, 1, { dur = dur, active = act, pct = pct, casts = f.casts, when = (_G.time or os.time)() })
    for i = #l, G.KEEP + 1, -1 do l[i] = nil end
    if dur >= G.SUMMARY_MIN and G.Cfg().summary then
        pcall(print, string.format("|cffF0B938TorporSim:|r active %.0f%% of %.0f s (%.0f casts)", pct, dur, f.casts))
    end
    if G.frame and G.Cfg().onlyInCombat then G.frame:Hide() end
end

local quietUntil, casting, castId, castAt, channel, chanAt = 0, nil, nil, 0, nil, 0
-- our cast: same castGUID when both are known (a key pressed again mid-cast fires FAILED with its own castGUID), else same spell
local function ours(id, spell) if not casting then return false end if castId and id then return id == castId end return spell == casting end
function G.OnEvent(e, unit, id, spell)
    local t = now()
    if e == "PLAYER_ENTERING_WORLD" then quietUntil = t + G.QUIET; casting, channel = nil, nil; return end
    if not G.Cfg().on then return end
    if e == "PLAYER_REGEN_DISABLED" then G.fight = { t0 = t, casts = 0 }; G.Show(); return end
    if e == "PLAYER_REGEN_ENABLED" then return G.EndFight(t) end
    if unit ~= "player" or t < quietUntil then return end -- login and loading screens fire fake casts
    if e == "UNIT_SPELLCAST_START" then
        casting, castId, castAt = spell, id, t
        local on, len = G.Probe()
        if on then busy(t, t + len) end -- the GCD starts with the cast
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" then
        if channel and spell == channel then return end -- channel tick
        if ours(id, spell) then busy(castAt, t); casting = nil
        else
            -- ponytail: an off-GCD instant inside another spell's GCD reads "on GCD" and adds up to one GCD; per-spell GCD data if it matters
            local on, len = G.Probe()
            if on then busy(t, t + len) end
        end
        G.Push(spell, t)
    elseif e == "UNIT_SPELLCAST_FAILED" or e == "UNIT_SPELLCAST_INTERRUPTED" then
        if ours(id, spell) then busy(castAt, t); casting = nil end
    elseif e == "UNIT_SPELLCAST_CHANNEL_START" then
        channel, chanAt = spell, t
        local on, len = G.Probe()
        if on then busy(t, t + len) end
        local l = G.strip[#G.strip]
        if not (l and l.spell == spell and t - l.t < 0.3) then G.Push(spell, t) end -- its SUCCEEDED may come first
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" then
        if channel then busy(chanAt, t) end
        channel = nil
    end
end

-- drawing: pooled icons and activity segments; OnUpdate at 40 Hz only while the strip holds something
local acc = 0
local function texPool(f, list, i, layer)
    local x = list[i]
    if not x then x = f:CreateTexture(nil, layer); list[i] = x end
    return x
end
function G.Draw()
    local f = G.frame
    if not f then return end
    local t, secs, W, I = now(), G.Cfg().seconds, G.W, G.ICON
    local sp = _G.C_Spell
    for i, c in ipairs(G.strip) do
        local x = texPool(f, f.icons, i, "ARTWORK")
        if x.spell ~= c.spell then x.spell = c.spell; x:SetTexture(sp and pc(sp.GetSpellTexture, c.spell) or 134400) end
        x:SetSize(I, I); x:ClearAllPoints()
        x:SetPoint("TOPRIGHT", f, "TOPRIGHT", -((t - c.t) / secs) * (W - I), -(c.lane - 1) * (I / 2))
        x:Show()
    end
    for i = #G.strip + 1, #f.icons do f.icons[i]:Hide() end
    local n = 0
    for _, s in ipairs(G.spans) do
        local a, b = math.max(s.a, t - secs), math.min(s.b, t)
        if b > a then
            n = n + 1
            local x = texPool(f, f.segs, n, "OVERLAY")
            x:SetColorTexture(0.94, 0.73, 0.22, 0.9); x:ClearAllPoints()
            x:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -((t - b) / secs) * W, 0)
            x:SetSize(math.max(1, (b - a) / secs * W), 4)
            x:Show()
        end
    end
    for i = n + 1, #f.segs do f.segs[i]:Hide() end
end
function G.Tick()
    prune(now())
    G.Draw()
    if #G.strip == 0 then G.ticking = false; if G.frame then G.frame:SetScript("OnUpdate", nil) end end
end
function G.Wake()
    if G.ticking then return end
    G.ticking = true
    if G.frame then
        acc = 0
        G.frame:SetScript("OnUpdate", function(_, el) acc = acc + (el or 0); if acc >= 0.025 then acc = 0; pcall(G.Tick) end end)
    end
end
function G.Frame()
    if G.frame or not _G.CreateFrame then return G.frame end
    local f = _G.CreateFrame("Frame", "TorporSimGcdStrip", _G.UIParent)
    f:SetSize(G.W, G.ICON * 2 + 6)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -160)
    f:EnableMouse(false)
    local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0, 0, 0, 0.35)
    local rail = f:CreateTexture(nil, "BORDER"); rail:SetPoint("BOTTOMLEFT"); rail:SetPoint("BOTTOMRIGHT"); rail:SetHeight(4); rail:SetColorTexture(1, 1, 1, 0.12)
    f.icons, f.segs = {}, {}
    f:Hide()
    G.frame = f
    if ns.Arrange and ns.Arrange.Attach then pcall(ns.Arrange.Attach, "gcd", f) end
    return f
end
function G.Show()
    local f = G.Frame()
    if not f then return end
    f:Show()
    if #G.strip > 0 then G.ticking = false; G.Wake() end
end

function G.RegisterTools()
    local TL = ns.Tools
    if not TL or G.toolsDone then return end
    G.toolsDone = true
    TL.Register("gcd.fights", { kind = "read", desc = "The player's last fights: length, share of time casting or on the GCD, casts (newest first)",
        args = { n = { type = "number", min = 1, max = 10 } }, returns = "{ { dur (s), pct, casts } }",
        run = function(a)
            local out = {}
            for i, x in ipairs(G.Fights()) do
                if i > math.floor(a.n or 3) then break end
                out[i] = { dur = math.floor(x.dur + 0.5), pct = x.pct, casts = x.casts }
            end
            return out
        end })
    TL.Register("gcd.toggle", { kind = "prepare", desc = "Prepare a button that turns the GCD strip and downtime line on or off",
        returns = "{ prepared = label }",
        run = function()
            local to = not G.Cfg().on
            return { label = to and "Turn on: GCD strip" or "Turn off: GCD strip", click = function() G.Cfg().on = to; pcall(G.Apply) end }
        end })
end

local GEV = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_SUCCEEDED", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP" }
-- events only while on; the player's own casts only (RegisterUnitEvent)
function G.Apply()
    local c = G.Cfg()
    if not c.on and not G.events then return end
    local f = G.events or _G.CreateFrame("Frame")
    G.events = f
    f:SetScript("OnEvent", function(_, e, ...) pcall(G.OnEvent, e, ...) end)
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do
        if c.on then f:RegisterEvent(e) else f:UnregisterEvent(e) end
    end
    for _, e in ipairs(GEV) do
        if c.on and f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, e, "player") else f:UnregisterEvent(e) end
    end
    if c.on and not c.onlyInCombat then G.Show() elseif G.frame and not (c.on and G.fight) then G.frame:Hide() end
end

---------------------------------------------------------------- campfire, sleeping bag, profession cooldowns (F201)
-- Spec naowh-buff-reminders.md (campfire, sleeping bag, profession cooldowns) and blackthornes-butler row 36. HUD pieces, no window of their own.
-- Aura reads happen only while C_Secrets.ShouldAurasBeSecret() is false (the last readable answer is kept); everything here is out of combat.
-- Names, not spell ids, find the auras and the bag (ids are not confirmed on Forever: in-game check listed in the evidence file).
local CAMP = { BENEFITS = "Camp Benefits", NEARBY = "Campfire Nearby", WELCOMING = "Welcoming Campfire", REST = "Well-Rested",
    GREEN_ABOVE = 30 * 60, YELLOW_ABOVE = 5 * 60, RETRY = 5 }
CH.Camp = CAMP
local BAG = { NAME = "Cozy Sleeping Bag", REST_UNDER = 15 * 60, MAX_LEVEL = 60, GCD = 1.5, WRAP = 4294967.296 }
CH.Bag = BAG
local PROF = { MIN_COOLDOWN = 60, PREFIX = { "^Transmute", "Mooncloth", "Salt Shaker" } }
CH.Prof = PROF

local function inInstance() local r = pc(_G.IsInInstance); return r and true or false end
local function dbRoot() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end

-- one pass over the player's helpful auras by name -> { [name] = { exp, inst, dur } }; nil while auras are secret
local function ownAuras()
    local C = _G.C_Secrets
    if C and pc(C.ShouldAurasBeSecret) then return nil end
    local UA = _G.C_UnitAuras
    if not (UA and UA.GetAuraDataByIndex) then return nil end
    local out = {}
    for i = 1, 80 do
        local a = pc(UA.GetAuraDataByIndex, "player", i, "HELPFUL")
        if type(a) ~= "table" then break end
        if type(a.name) == "string" and not secret(a.name) then out[a.name] = { exp = tonumber(a.expirationTime) or 0, inst = a.auraInstanceID or i, dur = tonumber(a.duration) or 0, index = i } end
    end
    return out
end

function CAMP.Cfg()
    local d = dbRoot()
    if type(d.hud) ~= "table" then d.hud = {} end
    if type(d.hud.camp) ~= "table" then d.hud.camp = {} end
    local c = d.hud.camp
    if c.on == nil then c.on = true end
    return c
end
local campLast = { benefits = false, nearby = false, welcoming = false, bonuses = {} }
local bonusFor, bonusTry
-- -> { benefits, nearby, welcoming, left (s or nil), bonuses = {lines} }; frozen while auras are secret
function CAMP.Read()
    local au = ownAuras()
    if not au then return campLast end
    local b = au[CAMP.BENEFITS]
    local r = { benefits = b ~= nil, nearby = au[CAMP.NEARBY] ~= nil, welcoming = au[CAMP.WELCOMING] ~= nil, bonuses = campLast.bonuses }
    if b then
        r.left = b.exp > 0 and math.max(0, b.exp - now()) or nil
        if bonusFor ~= b.inst then
            -- once per Camp Benefits instance; an empty read is retried at most every 5 s
            if not (bonusFor == false and bonusTry and now() - bonusTry < CAMP.RETRY) then
                bonusTry = now()
                local TI = _G.C_TooltipInfo
                local t = TI and TI.GetUnitAura and pc(TI.GetUnitAura, "player", b.index)
                local lines = {}
                if type(t) == "table" and type(t.lines) == "table" then
                    for i, l in ipairs(t.lines) do
                        if i > 1 and type(l) == "table" and type(l.leftText) == "string" and not secret(l.leftText) and l.leftText ~= "" then lines[#lines + 1] = l.leftText end
                    end
                end
                r.bonuses = lines
                bonusFor = #lines > 0 and b.inst or false
            end
        end
    else
        bonusFor, r.bonuses = nil, {}
    end
    campLast = r
    return r
end
-- ring colour by time left: green above 30 min, yellow above 5 min, red below
function CAMP.Colour(left)
    left = tonumber(left) or 0
    if left > CAMP.GREEN_ABOVE then return "green" elseif left > CAMP.YELLOW_ABOVE then return "yellow" end
    return "red"
end
function CAMP.Visible()
    if not CAMP.Cfg().on or inCombat() then return false end
    if inInstance() and not CAMP.Cfg().in_instances then return false end
    return true
end
-- click to sit: only with a fire in range and out of combat (a plain click handler: PerformEmote is restricted otherwise; probe in game)
function CAMP.Sit()
    if inCombat() or not CAMP.Read().nearby then return false end
    local CI = _G.C_ChatInfo
    if not (CI and CI.PerformEmote) then return false end
    return pc(CI.PerformEmote, "SIT") and true or false
end

-- the bag item by name in the carried bags (bag 5 is the reagent bag on Forever: scanned too)
local function bagSlot()
    local C = _G.C_Container
    if not C then return nil end
    for b = 0, 5 do
        for s = 1, tonumber(pc(C.GetContainerNumSlots, b)) or 0 do
            local i = pc(C.GetContainerItemInfo, b, s)
            if type(i) == "table" and i.itemName == BAG.NAME then return b, s, i.itemID end
        end
    end
end
-- seconds of bag cooldown left; a start that wrapped (2^32 ms) is corrected, 1.5 s or less is the GCD
function BAG.CooldownLeft()
    local C = _G.C_Container
    local b, _, id = bagSlot()
    if not (b and id and C and C.GetItemCooldown) then return 0 end
    local start, dur = pc(C.GetItemCooldown, id)
    start, dur = tonumber(start), tonumber(dur)
    if not start or not dur or secret(start) or dur <= BAG.GCD then return 0 end
    local t = now()
    if start > t + 1 then start = start - BAG.WRAP end -- wrapped: the real start is one wrap earlier
    return math.max(0, start + dur - t)
end
function BAG.Ready()
    if inCombat() or inInstance() then return false end
    if pc(_G.UnitIsDeadOrGhost, "player") or pc(_G.IsResting) then return false end
    if (tonumber((pc(_G.UnitLevel, "player"))) or 0) >= BAG.MAX_LEVEL then return false end
    if not bagSlot() or BAG.CooldownLeft() > 0 then return false end
    local au = ownAuras()
    local r = au and au[CAMP.REST]
    if r and r.exp > 0 and r.exp - now() >= BAG.REST_UNDER then return false end
    return true
end

-- profession cooldowns: readyAt (server time) per character, owner-only (never sent anywhere, alt names never reach the server)
local function me()
    if ns.CharKey then local k = pc(ns.CharKey); if type(k) == "string" and k ~= "" then return k end end
    local n = pc(_G.UnitName, "player"); local r = pc(_G.GetRealmName); return (n or "?") .. "-" .. (r or "?") end
local function stamp() return tonumber((pc(_G.GetServerTime))) or 0 end
local function tracked(name)
    if type(name) ~= "string" or secret(name) then return false end
    for _, p in ipairs(PROF.PREFIX) do if name:find(p) then return true end end
    return false
end
function PROF.Db() local d = dbRoot(); if type(d.profCd) ~= "table" then d.profCd = {} end return d.profCd end
-- a cast of a tracked recipe: the client's own cooldown is the truth (read once, out of combat)
function PROF.OnCast(spellID)
    if inCombat() then return end
    local S = _G.C_Spell
    local name = S and pc(S.GetSpellName, spellID)
    if not tracked(name) then return end
    local cd = S and pc(S.GetSpellCooldown, spellID)
    if type(cd) ~= "table" then return end
    local start, dur = cd.startTime, cd.duration
    if secret(start) or secret(dur) then return end
    start, dur = tonumber(start), tonumber(dur)
    if not start or not dur or dur <= PROF.MIN_COOLDOWN then return end
    local left = math.max(0, start + dur - now())
    local list = PROF.Db()[me()] or {}
    PROF.Db()[me()] = list
    local readyAt = stamp() + left
    for _, e in ipairs(list) do if e.name == name then if math.abs((tonumber(e.readyAt) or 0) - readyAt) > 60 then e.readyAt = readyAt end return end end -- write only when it moved by over 60 s
    list[#list + 1] = { name = name, readyAt = readyAt }
end
-- every saved cooldown: { char, name, ready, left }
function PROF.List()
    local out, t = {}, stamp()
    for ch, list in pairs(PROF.Db()) do
        for _, e in ipairs(list) do
            local left = math.max(0, (tonumber(e.readyAt) or 0) - t)
            out[#out + 1] = { char = ch, name = e.name, ready = left <= 0, left = left, mine = ch == me() }
        end
    end
    table.sort(out, function(a, b) if a.char ~= b.char then return a.char < b.char end return tostring(a.name) < tostring(b.name) end)
    return out
end
-- what the strip shows: ready ones only, out of combat and in the open world
function PROF.Strip()
    local out = {}
    if inCombat() or inInstance() then return out end
    for _, e in ipairs(PROF.List()) do if e.ready then out[#out + 1] = e end end
    return out
end
function PROF.Forget(char)
    local db = PROF.Db()
    if db[char] == nil then return false end
    db[char] = nil
    return true
end
function PROF.OnEvent(e, unit, _, spellID)
    if e == "UNIT_SPELLCAST_SUCCEEDED" and unit == "player" then PROF.OnCast(spellID) end
end

-- the icon row: sleeping bag (secure item click) and ready profession cooldowns; campfire shows time left and sits on click
local REM = { buttons = {} }
CH.Reminders = REM
function REM.Items()
    local out = {}
    if CAMP.Visible() then
        local c = CAMP.Read()
        if c.benefits or c.nearby then out[#out + 1] = { kind = "camp", camp = c, colour = c.benefits and CAMP.Colour(c.left) or "grey" } end
    end
    if BAG.Ready() then out[#out + 1] = { kind = "bag" } end
    for _, e in ipairs(PROF.Strip()) do if e.mine then out[#out + 1] = { kind = "prof", prof = e } end end
    return out
end
function REM.Refresh()
    if inCombat() or not _G.CreateFrame then return end
    local r = REM.row
    if not r then
        r = _G.CreateFrame("Frame", "TorporSimReminderStrip", _G.UIParent)
        r:SetSize(1, 26)
        if _G.Minimap then r:SetPoint("TOPRIGHT", _G.Minimap, "BOTTOMRIGHT", 0, -48) else r:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -20, -230) end
        REM.row = r
    end
    local list = REM.Items()
    for i, it in ipairs(list) do
        local b = REM.buttons[i]
        if not b then
            b = _G.CreateFrame("Button", "TorporSimReminder" .. i, r, "SecureActionButtonTemplate")
            b:SetSize(24, 24)
            b:RegisterForClicks("LeftButtonUp")
            b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetAllPoints()
            b:HookScript("OnClick", function(self) if self.kind == "camp" then pcall(CAMP.Sit) end end)
            REM.buttons[i] = b
        end
        b.kind = it.kind
        if b.icon and b.icon.SetTexture then
            local tex = 134400
            if it.kind == "bag" then tex = (_G.GetItemIcon and pcall(_G.GetItemIcon, BAG.NAME) and select(2, pcall(_G.GetItemIcon, BAG.NAME))) or 134400
            elseif it.kind == "camp" then tex = 135805 end
            b.icon:SetTexture(tex or 134400)
        end
        if it.kind == "bag" then b:SetAttribute("type1", "item"); b:SetAttribute("item1", BAG.NAME) else b:SetAttribute("type1", nil); b:SetAttribute("item1", nil) end
        b:ClearAllPoints(); b:SetPoint("TOPRIGHT", r, "TOPRIGHT", -(i - 1) * 26, 0)
        b:Show()
    end
    for i = #list + 1, #REM.buttons do REM.buttons[i]:Hide() end
    r:SetSize(math.max(1, #list * 26), 26)
    if #list > 0 then r:Show() else r:Hide() end
end
local REV = { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_UPDATE_RESTING", "BAG_UPDATE_COOLDOWN", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }
function REM.Apply()
    if not CAMP.Cfg().on and not REM.events then return end
    local f = REM.events or _G.CreateFrame("Frame")
    REM.events = f
    local on = CAMP.Cfg().on
    f:SetScript("OnEvent", function(_, e, ...)
        if e == "PLAYER_REGEN_DISABLED" then if REM.row then REM.row:Hide() end return end
        if e == "UNIT_SPELLCAST_SUCCEEDED" then pcall(PROF.OnEvent, e, ...); return end
        pcall(REM.Refresh)
    end)
    for _, e in ipairs(REV) do if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end end
    if on and f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, "UNIT_AURA", "player"); pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player")
    elseif not on then f:UnregisterEvent("UNIT_AURA"); f:UnregisterEvent("UNIT_SPELLCAST_SUCCEEDED") end
    if on then REM.Refresh() elseif REM.row and not inCombat() then REM.row:Hide() end
end

CAMP.Apply = REM.Apply

function CH.RegisterReminderTools()
    local TL = ns.Tools
    if not TL or REM.toolsDone then return end
    REM.toolsDone = true
    TL.Register("camp.status", { kind = "read", desc = "The campfire: whether you are in range of one, Camp Benefits time left (minutes) and the bonus lines",
        returns = "{ nearby, benefits, minutes_left, colour, bonuses }",
        run = function()
            local c = CAMP.Read()
            return { nearby = c.nearby, benefits = c.benefits, minutes_left = c.left and math.floor(c.left / 60) or nil,
                colour = c.benefits and CAMP.Colour(c.left) or nil, bonuses = c.bonuses }
        end })
    TL.Register("camp.sit", { kind = "prepare", desc = "Prepare a button that sits you down at the campfire in range", returns = "{ prepared = label }",
        run = function() return { label = "Sit at the campfire", click = function() CAMP.Sit() end } end })
    TL.Register("bag.sleeping", { kind = "read", desc = "Is the Cozy Sleeping Bag carried and ready (cooldown over, Well-Rested missing or short)",
        returns = "{ carried, ready, cooldown_minutes }",
        run = function() return { carried = bagSlot() ~= nil, ready = BAG.Ready(), cooldown_minutes = math.ceil(BAG.CooldownLeft() / 60) } end })
    TL.Register("prof.cooldowns", { kind = "read", desc = "Profession cooldowns (transmute, mooncloth, salt shaker) of this character: ready or hours left. Other characters are only counted",
        returns = "{ { name, ready, hours_left } }, others = count",
        run = function()
            local out, others = {}, 0
            for _, e in ipairs(PROF.List()) do
                if e.mine then out[#out + 1] = { name = e.name, ready = e.ready, hours_left = math.ceil(e.left / 360) / 10 } else others = others + 1 end
            end
            return { cooldowns = out, others = others }
        end })
end
---------------------------------------------------------------- PvP target/focus aura panel (F283, spec naowh-pvp.md "Target and focus aura panel")
-- Display only. An enemy player on target or focus gets one aura container (the client's CustomAuraContainerTemplate, via
-- AuraFilter.Acquire) with two groups the client fills even when the auras are secret: crowd control, then short Magic buffs.
-- Lua never reads a secret value: without containers the Lua path (AuraFilter.Scan) runs only while C_Secrets.ShouldAurasBeSecret
-- says no, and skips secret entries. Off by default; one small frame, no window. Probes (unverified on Forever): see docs/evidence.
local PV = { UNITS = { "target", "focus" }, BUFF_SECS = 15, MAX = 3, ICON = 24, FADE = 0.35 }
CH.Pvp = PV
PV.holders, PV.sets = {}, {}
local PEVENTS = { "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED" }

function PV.Cfg()
    local c = char()
    if type(c.pvp) ~= "table" then c.pvp = {} end
    if c.pvp.auras == nil then c.pvp.auras = false end
    return c.pvp
end
-- the fixed groups: CC first, then Magic buffs of at most BUFF_SECS (the spec's "N s" is a hint: measure it)
function PV.Groups()
    return {
        { row = "S", filter = "HARMFUL|CROWD_CONTROL", cand = {}, max = PV.MAX },
        { row = "S", filter = "HELPFUL", cand = { includeDispelTypes = { "Magic" }, maxDuration = PV.BUFF_SECS }, max = PV.MAX },
    }
end
local function auraSecret()
    local C = _G.C_Secrets
    if not (C and C.ShouldAurasBeSecret) then return false end
    local ok, v = pcall(C.ShouldAurasBeSecret)
    return (not ok) or secret(v) or v and true or false
end
-- an enemy player we may show: every answer must be readable, a secret one is not guessed
local function isEnemyPlayer(u)
    if not pc(_G.UnitExists, u) then return false end
    local pl, en = pc(_G.UnitIsPlayer, u), pc(_G.UnitCanAttack, "player", u)
    if secret(pl) or secret(en) then return false end
    return pl and en and true or false
end

function PV.Frame()
    if PV.frame or not _G.CreateFrame then return PV.frame end
    local f = _G.CreateFrame("Frame", "TorporSimPvpAuras", _G.UIParent)
    f:SetSize(PV.ICON * PV.MAX * 2 + 8, PV.ICON * 2 + 12)
    local uf = ns.UnitFrames and ns.UnitFrames.frames and ns.UnitFrames.frames.target
    if uf then f:SetPoint("TOPLEFT", uf, "BOTTOMLEFT", 0, -4) else f:SetPoint("CENTER", _G.UIParent, "CENTER", 280, -250) end
    f:EnableMouse(false)
    f:Hide()
    PV.frame = f
    for i, u in ipairs(PV.UNITS) do
        local h = _G.CreateFrame("Frame", nil, f)
        h:SetSize(PV.ICON * PV.MAX * 2, PV.ICON)
        h:SetPoint("TOPLEFT", f, "TOPLEFT", 0, -(i - 1) * (PV.ICON + 4))
        h.unit, h.icons = u, {}
        PV.holders[u] = h
    end
    return f
end
function PV.Shown(u) return PV.sets[u] end
function PV.IconCount(u)
    local n, h = 0, PV.holders[u]
    for _, x in ipairs(h and h.icons or {}) do if x.shown then n = n + 1 end end
    return n
end
local function clearIcons(h) for _, x in ipairs(h.icons) do x:Hide() end end
local function release(u)
    local set, AF = PV.sets[u], ns.AuraFilter
    if set and AF then AF.Release(set) end
    PV.sets[u] = nil
    if PV.holders[u] then clearIcons(PV.holders[u]); PV.holders[u]:Hide() end
end
-- Lua path: readable auras only, never while the game hides them
local function paintIcons(u)
    local h, AF = PV.holders[u], ns.AuraFilter
    clearIcons(h)
    if not AF or auraSecret() then return end
    local r = AF.Scan(u, "pvpAura", true)
    local n = 0
    for _, a in ipairs(r.S) do
        n = n + 1
        local x = h.icons[n]
        if not x then
            x = h:CreateTexture(nil, "ARTWORK"); h.icons[n] = x
            x:SetSize(PV.ICON, PV.ICON); x:SetPoint("LEFT", h, "LEFT", (n - 1) * (PV.ICON + 2), 0)
        end
        x:SetTexture((a.icon and not secret(a.icon)) and a.icon or 134400); x:Show()
    end
end
function PV.Update(u)
    local on = PV.Cfg().auras and isEnemyPlayer(u)
    if not on then
        release(u)
        local any = false
        for _, v in ipairs(PV.UNITS) do if PV.holders[v] and PV.holders[v]:IsShown() then any = true end end
        if PV.frame and not any then PV.frame:Hide() end
        return
    end
    PV.Frame()
    local h, AF = PV.holders[u], ns.AuraFilter
    if not h then return end
    PV.frame:Show(); h:Show()
    if not PV.sets[u] and AF and AF.HasContainers() then
        local set = AF.Acquire(h, u, "pvpAura", true)
        if set then
            PV.sets[u] = set
            pcall(function() set.S:ClearAllPoints(); set.S:SetPoint("TOPLEFT", h, "TOPLEFT", 0, 0) end)
        end
    elseif PV.sets[u] then
        pcall(function() PV.sets[u].S:SetUnit(u) end)
    end
    if not PV.sets[u] then paintIcons(u) end
    if u == "focus" then -- the focus panel fades while focus is the target; a secret answer keeps it shown
        local same = pc(_G.UnitIsUnit, "focus", "target")
        h:SetAlpha((not secret(same)) and same == true and PV.FADE or 1)
    end
end
function PV.UpdateAll() for _, u in ipairs(PV.UNITS) do PV.Update(u) end end
function PV.OnEvent(e, a1)
    if e == "UNIT_AURA" then
        if secret(a1) or (a1 ~= "target" and a1 ~= "focus") then return end
        if not PV.sets[a1] then pcall(PV.Update, a1) end -- container sets repaint themselves
        return
    end
    if e == "PLAYER_TARGET_CHANGED" then PV.Update("target"); PV.Update("focus") -- focus fade depends on the target
    elseif e == "PLAYER_FOCUS_CHANGED" then PV.Update("focus")
    else PV.UpdateAll() end
end
function PV.Apply()
    local on = PV.Cfg().auras and true or false
    if not on and not PV.events then return end
    local f = PV.events or _G.CreateFrame("Frame")
    PV.events = f
    f:SetScript("OnEvent", function(_, e, ...) pcall(PV.OnEvent, e, ...) end)
    local AF = ns.AuraFilter
    for _, e in ipairs(PEVENTS) do if on then pcall(f.RegisterEvent, f, e) else pcall(f.UnregisterEvent, f, e) end end
    -- UNIT_AURA only on the Lua path: containers repaint themselves
    local lua = on and not (AF and AF.HasContainers and AF.HasContainers())
    if lua and f.RegisterUnitEvent then
        pcall(f.RegisterUnitEvent, f, "UNIT_AURA", "target", "focus") -- one call: a second would replace the first filter
    else f:UnregisterEvent("UNIT_AURA") end
    if on then
        if AF and AF.Prebuild then pcall(AF.Prebuild, 2) end
        PV.UpdateAll()
    else
        for _, u in ipairs(PV.UNITS) do release(u) end
        if PV.frame then PV.frame:Hide() end
    end
end

function PV.RegisterTools()
    local TL = ns.Tools
    if not TL or PV.toolsDone then return end
    PV.toolsDone = true
    TL.Register("pvpauras.status", { kind = "read", desc = "Whether the PvP target/focus aura panel is on, its draw path and which units show it",
        returns = "{ on, path = container|lua, secret, target, focus }",
        run = function()
            local AF = ns.AuraFilter
            return { on = PV.Cfg().auras and true or false, path = (AF and AF.HasContainers and AF.HasContainers()) and "container" or "lua",
                secret = auraSecret(), target = PV.sets.target ~= nil or PV.IconCount("target") > 0, focus = PV.sets.focus ~= nil or PV.IconCount("focus") > 0 }
        end })
    TL.Register("pvpauras.toggle", { kind = "prepare", desc = "Prepare a button that turns the PvP target/focus aura panel on or off",
        returns = "{ prepared = label }",
        run = function()
            local to = not PV.Cfg().auras
            return { label = to and "Turn on: PvP aura panel" or "Turn off: PvP aura panel", click = function() PV.Cfg().auras = to; pcall(PV.Apply) end }
        end })
end

-- the Settings rows: tracking reminder on/off and "also in instances", the GCD strip and its chat line -> height used
-- the flight point reminder's line (F281, Travel.lua decides what to say): one text under the track row, hidden after `secs`
function CH.FlightAlert(text, secs)
    if not _G.CreateFrame or type(text) ~= "string" then return end
    if not CH.flightFrame then
        local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimFlightPointAlert", _G.UIParent)
        if not (ok and f) then return end
        pcall(f.SetSize, f, 260, 16)
        local mm = _G.Minimap
        if mm then pcall(f.SetPoint, f, "TOPRIGHT", mm, "BOTTOMRIGHT", 0, -76) else pcall(f.SetPoint, f, "TOPRIGHT", _G.UIParent, "TOPRIGHT", -20, -230) end
        CH.flightFrame = f
        CH.flightText = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        pcall(CH.flightText.SetAllPoints, CH.flightText, f)
    end
    CH.flightText:SetText(text); CH.flightFrame:Show()
    local mark = (pc(_G.GetTime) or 0) + (secs or 10)
    CH.flightUntil = mark
    if _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(secs or 10, function()
            if CH.flightUntil == mark and CH.flightFrame then CH.flightFrame:Hide() end
        end)
    end
end


---------------------------------------------------------------- hunter / warlock pet care (F081, spec blackthornes-pets.md)
-- Pure rules first (tested in tests/petcare_test.lua), then guarded readers, the secure Feed button + strip under PetFrame, the pet card
-- beside Character > Pet, the pet key (Bindings.xml), the warlock stone bar and the Misdirection helper. Secure attributes are written out of
-- combat only. Forever API checks still to do in game: see docs/evidence/4.20/hunter-warlock-pet-misdi.md.
local P = {}
CH.Pet = P
local S, M, St = {}, {}, {}
CH.Stones, CH.Misdirect = S, M
local floor, ceil, max = math.floor, math.ceil, math.max

function P.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.pet) ~= "table" then d.pet = {} end
    local c = d.pet
    if c.strip == nil then c.strip = true end
    if c.always == nil then c.always = false end
    if c.neverBuff == nil then c.neverBuff = false end
    if type(c.reserve) ~= "number" or c.reserve ~= c.reserve then c.reserve = 0 end
    c.reserve = math.min(200, math.max(0, floor(c.reserve))) -- N food to keep; 0 = off
    return c
end

---------- food picker (A2): items {bag, slot, itemID, count, itemLevel, eats, buff (true | "unknown" | nil)}
local function stackOrder(a, b)
    local ra, rb = a.bag == 5 and 1 or 0, b.bag == 5 and 1 or 0
    if ra ~= rb then return ra < rb end
    return (a.count or 0) < (b.count or 0)
end
local function edible(items, opts, wantBuff)
    local out = {}
    for _, it in ipairs(items or {}) do
        if it.eats and tonumber(it.itemLevel) and it.buff ~= "unknown" and ((it.buff == true) == wantBuff) and not (wantBuff and opts and opts.neverBuffFood) then out[#out + 1] = it end
    end
    return out
end
local function bestOf(list, petLevel)
    local full, rest = {}, {}
    for _, it in ipairs(list) do
        if (tonumber(it.itemLevel) or 0) >= (tonumber(petLevel) or 0) - 10 then full[#full + 1] = it else rest[#rest + 1] = it end
    end
    local best
    for _, it in ipairs(full) do -- lowest item level that still gives full effect
        if not best or it.itemLevel < best.itemLevel or (it.itemLevel == best.itemLevel and stackOrder(it, best)) then best = it end
    end
    if best then return best end
    for _, it in ipairs(rest) do -- nothing gives full effect: the highest that helps
        if not best or it.itemLevel > best.itemLevel or (it.itemLevel == best.itemLevel and stackOrder(it, best)) then best = it end
    end
    return best
end
-- -> the stack to feed, or nil. Plain food first; buff food only when nothing else is left (and never with neverBuffFood)
function P.PickFood(items, petLevel, opts)
    return bestOf(edible(items, opts, false), petLevel) or bestOf(edible(items, opts, true), petLevel)
end
-- edible units at full effect across bags 0-5 (for the low-food warning)
function P.CountFood(items, petLevel, opts)
    local n = 0
    for _, wb in ipairs({ false, true }) do
        for _, it in ipairs(edible(items, opts, wb)) do
            if (tonumber(it.itemLevel) or 0) >= (tonumber(petLevel) or 0) - 10 then n = n + (it.count or 0) end
        end
    end
    return n
end

---------- food reserve (A6): keep N, the rest is offered as a mail-to-bank-alt job. Keep order = the picker's order (spend cheap first).
function P.Surplus(items, petLevel, keepN)
    petLevel = tonumber(petLevel) or 0
    keepN = floor(tonumber(keepN) or 0)
    if keepN < 1 then return {} end
    local list = edible(items, nil, false)
    table.sort(list, function(a, b)
        local fa, fb = (a.itemLevel or 0) >= petLevel - 10, (b.itemLevel or 0) >= petLevel - 10
        if fa ~= fb then return fa end
        if a.itemLevel ~= b.itemLevel then if fa then return a.itemLevel < b.itemLevel end return a.itemLevel > b.itemLevel end
        return stackOrder(a, b)
    end)
    local kept, out = 0, {}
    for _, it in ipairs(list) do
        local c = it.count or 0
        local keep = math.min(c, max(0, keepN - kept))
        kept = kept + keep
        if c - keep > 0 then out[#out + 1] = { bag = it.bag, slot = it.slot, itemID = it.itemID, qty = c - keep } end
    end
    return out
end
-- surplus -> Transfer.lua jobs (state "open"; nothing is sent here: the mailbox "Prepare mail" and the player's click do that). -> jobs made
function P.PlanSurplus(jobs, surplus, from, to, chars)
    local X = ns.Transfer
    if not X or not X.Plan then return 0 end
    local n, byItem = 0, {}
    for _, s in ipairs(surplus or {}) do byItem[s.itemID] = (byItem[s.itemID] or 0) + s.qty end
    for id, qty in pairs(byItem) do
        if X.Plan(jobs, { item = id, qty = qty, from = from, to = to, place = "bags", at = tonumber((pc(_G.time))) or 0 }, {}, chars) then n = n + 1 end
    end
    return n
end

---------- mood / card (A1)
local MOOD = { [1] = { "unhappy", "Unhappy", 75 }, [2] = { "content", "Content", 100 }, [3] = { "happy", "Happy", 125 } }
function P.Mood(happiness, damage)
    local m = MOOD[tonumber(happiness)]
    if not m then return { state = "unknown", label = "Unknown" } end
    return { state = m[1], label = m[2], pct = tonumber(damage) or m[3] }
end
function P.CardLines(i)
    i = i or {}
    local m = P.Mood(i.happiness, i.damage)
    local out = { string.format("%s  level %.0f %s", tostring(i.name or "Pet"), tonumber(i.level) or 0, tostring(i.family or "")) }
    out[#out + 1] = m.pct and string.format("Mood: %s (%.0f%% damage)", m.label, m.pct) or ("Mood: " .. m.label)
    if i.loyalty then out[#out + 1] = "Loyalty: " .. tostring(i.loyalty) end
    if tonumber(i.tpTotal) then out[#out + 1] = string.format("Training points: %.0f free of %.0f", max(0, i.tpTotal - (tonumber(i.tpUsed) or 0)), i.tpTotal) end
    if type(i.diet) == "table" and #i.diet > 0 then out[#out + 1] = "Diet: " .. table.concat(i.diet, ", ") end
    if tonumber(i.health) then out[#out + 1] = string.format("Health %.0f  Armor %.0f  Attack power %.0f", i.health, tonumber(i.armor) or 0, tonumber(i.ap) or 0) end
    if tonumber(i.dmin) and tonumber(i.dmax) then out[#out + 1] = string.format("Damage %.0f - %.0f  Speed %.1f s", i.dmin, i.dmax, tonumber(i.speed) or 0) end
    return out
end

---------- feed button state (A3)
function P.FeedState(s)
    s = s or {}
    if s.noPet then return { show = false, enabled = false, label = "Feed", why = "no pet" } end
    if not s.hasFood then return { show = false, enabled = false, label = "Feed", why = "no food the pet eats in your bags" } end
    if (tonumber(s.eatLeft) or 0) > 0 then return { show = true, enabled = false, label = string.format("%.0f", s.eatLeft) } end
    local hungry = tonumber(s.happiness) ~= nil and s.happiness < 2.5
    if not hungry and not s.always then return { show = false, enabled = true, label = "Feed" } end
    return { show = true, enabled = true, label = "Feed" }
end

---------- pet key (A5): one macro, Mend Pet first for combat, the rest only out of combat
local function word(s) s = tostring(s or ""); if #s <= 24 and s:match("^[%a' ]+$") then return s end end
function P.KeyMacro(s)
    s = s or {}
    if s.class == "WARLOCK" then
        local d = word(s.lastDemon)
        if s.petOut or not d then return "" end
        return "/cast [nocombat] Summon " .. d
    end
    if s.class ~= "HUNTER" then return "" end
    local l = { "/cast [combat,@pet,nodead] Mend Pet" }
    if not s.petOut then l[#l + 1] = "/cast [nocombat] Call Pet"
    elseif s.petDead then l[#l + 1] = "/cast [nocombat] Revive Pet"
    elseif s.feed and not s.eating then
        l[#l + 1] = "/cast [nocombat] Feed Pet"
        l[#l + 1] = string.format("/use [nocombat] %.0f %.0f", s.feed.bag, s.feed.slot)
    end
    return table.concat(l, "\n")
end
function P.DismissMacro() return "/cast [nocombat] Dismiss Pet" end
-- secure attributes: out of combat only -> true when written
function P.ApplyAttributes(b, text)
    if inCombat() or not b or not b.SetAttribute then return false end
    b:SetAttribute("type", "macro"); b:SetAttribute("macrotext", text or "")
    return true
end

---------- readers (guarded; unverified Forever bits are pcall'd and fall back to nothing)
function P.Items()
    local out, C = {}, _G.C_Container
    if not C then return out end
    local PI, TT = _G.C_PetInfo, _G.C_TooltipInfo
    for bag = 0, 5 do
        for slot = 1, tonumber((pc(C.GetContainerNumSlots, bag))) or 0 do
            local info = pc(C.GetContainerItemInfo, bag, slot)
            local id = type(info) == "table" and tonumber(info.itemID)
            if id and not secret(id) then
                local eats = PI and pc(PI.CanPetEatItem, id)
                if eats then
                    local lvl = select(4, pc(_G.GetItemInfo, id)) -- GetItemInfo returns a list; pc keeps 6
                    local buff = false
                    local tip = TT and TT.GetBagItem and pc(TT.GetBagItem, bag, slot)
                    if not TT or not TT.GetBagItem then buff = false -- no tooltip API: nothing can be told apart
                    elseif type(tip) ~= "table" then buff = "unknown"
                    else for _, ln in ipairs(tip.lines or {}) do if type(ln.leftText) == "string" and ln.leftText:find("Well Fed") then buff = true end end end
                    out[#out + 1] = { bag = bag, slot = slot, itemID = id, count = tonumber(info.stackCount) or 1, itemLevel = tonumber(lvl) or 0, eats = true, buff = buff }
                end
            end
        end
    end
    return out
end
local last, lastPet = {}, nil
local function keep(k, ...) local v = ...; if v ~= nil and not secret(v) then last[k] = v end return last[k] end
function P.Info()
    local PI = _G.C_PetInfo
    local who = pc(_G.UnitGUID, "pet") or pc(_G.UnitName, "pet")
    if who ~= nil and not secret(who) and who ~= lastPet then last, lastPet = {}, who end -- a new pet starts with a clean cache
    local info = { name = keep("name", pc(_G.UnitName, "pet")), level = keep("level", pc(_G.UnitLevel, "pet")),
        family = keep("family", pc(_G.UnitCreatureFamily, "pet")) }
    local h, dmg = nil, nil
    if PI then h, dmg = pc(PI.GetPetHappiness) end
    info.happiness, info.damage = keep("happy", h), keep("dmg", dmg)
    info.loyalty = keep("loyalty", PI and pc(PI.GetPetLoyalty))
    local tp, used = nil, nil
    if PI then tp, used = pc(PI.GetPetTrainingPoints) end
    info.tpTotal, info.tpUsed = keep("tp", tp), keep("tpu", used)
    local diet = PI and pc(PI.GetPetFoodTypes)
    if type(diet) == "table" then last.diet = diet end
    info.diet = last.diet
    info.health = keep("hp", pc(_G.UnitHealthMax, "pet")); info.armor = keep("armor", select(2, pc(_G.UnitArmor, "pet")) or pc(_G.UnitArmor, "pet"))
    info.ap = keep("ap", pc(_G.UnitAttackPower, "pet"))
    local lo, hi = pc(_G.UnitDamage, "pet")
    info.dmin, info.dmax = keep("dmin", lo), keep("dmax", hi)
    info.speed = keep("speed", pc(_G.UnitAttackSpeed, "pet"))
    return info
end
local function petOut() return pc(_G.UnitExists, "pet") and true or false end
local function eatLeft()
    local UA = _G.C_UnitAuras
    local a = UA and UA.GetAuraDataBySpellName and pc(UA.GetAuraDataBySpellName, "pet", "Feed Pet Effect", "HELPFUL")
    if type(a) ~= "table" or secret(a.expirationTime) then return 0 end
    return max(0, (tonumber(a.expirationTime) or 0) - now())
end
function P.State()
    local items = P.Items()
    local info = P.Info()
    local cfg = P.Cfg()
    local pick = P.PickFood(items, tonumber(info.level) or 1, { neverBuffFood = cfg.neverBuff })
    local _, cls = pc(_G.UnitClass, "player")
    local c = char()
    local dead = pc(_G.UnitIsDead, "pet") and true or false
    return { items = items, info = info, pick = pick, class = cls, petOut = petOut(), petDead = dead, eatLeft = eatLeft(),
        feed = pick and { bag = pick.bag, slot = pick.slot } or nil, lastDemon = c.lastDemon }
end

---------- the strip + secure Feed button under PetFrame (A3, A8) and the pet key button (A5)
P.keyButton = nil
local function secureBtn(name, parent)
    if not _G.CreateFrame then return nil end
    local ok, b = pcall(_G.CreateFrame, "Button", name, parent or _G.UIParent, "SecureActionButtonTemplate")
    if ok then return b end
end
function P.Refresh()
    if inCombat() then return end
    local st = P.State()
    local c = char()
    if st.class == "WARLOCK" and st.petOut then
        local fam = st.info.family
        if type(fam) == "string" and word(fam) then c.lastDemon = fam end
    end
    st.lastDemon = c.lastDemon
    P.keyButton = P.keyButton or secureBtn("TorporSimPetKey")
    P.dismissButton = P.dismissButton or secureBtn("TorporSimPetDismiss")
    if P.keyButton then P.ApplyAttributes(P.keyButton, P.KeyMacro(st)) end
    if P.dismissButton then P.ApplyAttributes(P.dismissButton, P.DismissMacro()) end
    if st.class ~= "HUNTER" or not P.Cfg().strip then if P.strip then P.strip:Hide() end return st end
    local fs = P.FeedState({ noPet = not st.petOut, happiness = st.info.happiness, hasFood = st.pick ~= nil, eatLeft = st.eatLeft, always = P.Cfg().always })
    P.strip = P.strip or secureBtn("TorporSimFeed", _G.UIParent) -- not a child of PetFrame: our unit frames park it (hidden) for the session
    local b = P.strip
    if not b then return st end
    if not b.built then
        b.built = true
        b:SetSize(60, 18)
        b:RegisterForClicks("LeftButtonUp")
        b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.text:SetAllPoints()
        if b.CreateTexture then local t = b:CreateTexture(nil, "BACKGROUND"); t:SetAllPoints(); t:SetColorTexture(0, 0, 0, 0.5) end
    end
    local anchor, W, UF = _G.PetFrame or _G.UIParent, ns.Swap, ns.UnitFrames
    if W and W.IsParked and W.IsParked(_G.PetFrame) and UF and UF.frames and UF.frames.pet then anchor = UF.frames.pet end -- F319 replaced PetFrame: ours
    if b.anchor ~= anchor then b:ClearAllPoints(); b:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 40, 4); b.anchor = anchor end
    if fs.show then
        b.text:SetText(fs.label)
        P.ApplyAttributes(b, fs.enabled and st.pick and P.KeyMacro({ class = "HUNTER", petOut = true, feed = st.feed }):gsub("^/cast %[combat.-\n", "") or "")
        b:Show()
    else b:Hide() end
    P.lastFeed = fs
    return st
end

---------- pet card beside Character > Pet (A1): lines under the pet paper doll; fallback is a Levelling block (not built here)
function P.CardText()
    local l = P.CardLines(P.Info())
    for _, x in ipairs(St.CardLines()) do l[#l + 1] = x end -- the ledger, read-only ("as last seen")
    return table.concat(l, "\n")
end
function P.AttachCard()
    local pf = _G.PetPaperDollFrame
    if not pf or P.card or not _G.CreateFrame then return false end
    local f = _G.CreateFrame("Frame", "TorporSimPetCard", pf)
    f:SetSize(220, 150)
    f:SetPoint("TOPLEFT", pf, "TOPRIGHT", 8, -20)
    f.text = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.text:SetPoint("TOPLEFT", 6, -6); f.text:SetJustifyH("LEFT")
    f:SetScript("OnShow", function(self) pcall(function() self.text:SetText(P.CardText()) end) end)
    P.card = f
    return true
end

---------- Stable ledger (F386, spec blackthornes-pets.md s4.2): every pet you own (out, with you, stabled), kept per character, local only.
-- TorporSimDB.chars[me].pets.roster[petKey]; petKey = slot:family:name, so a pet that leaves its slot does not linger as a second entry.
-- Pet names stay on this machine (the John tools return counts and families only). Rank data (which ranks a pet knows, which exist) comes
-- from the F208 pack: until it is there, St.Missing says "no rank data" instead of guessing. Forever checks: docs/evidence/4.20/stable-ledger-every-owne.md
CH.Stable = St
local WHERE = { out = 1, ["with you"] = 2, stabled = 3 }
local function okstr(v, n) if secret(v) then return false end return type(v) == "string" and v ~= "" and #v <= n end
local function oknum(v) if secret(v) then return nil end v = tonumber(v); if v and v == v then return v end end
St.MAX = 200
local function isHunter() local _, cls = pc(_G.UnitClass, "player"); return cls == "HUNTER" end

function St.Key(slot, family, name)
    if not oknum(slot) or not okstr(family, 40) or not okstr(name, 40) then return nil end
    return string.format("%.0f:%s:%s", slot, family, name)
end

function St.Roster()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.chars) ~= "table" then d.chars = {} end
    local k = ns.CharKey and pc(ns.CharKey)
    if not okstr(k, 80) then return nil end -- no identity (or secret): no ledger, never a "?" row
    if type(d.chars[k]) ~= "table" then d.chars[k] = {} end
    local c = d.chars[k]
    if type(c.pets) ~= "table" then c.pets = {} end
    if type(c.pets.roster) ~= "table" then c.pets.roster = {} end
    return c.pets.roster
end

-- store one pet (fields we cannot trust are dropped, fields not given keep their old value); returns the stored entry
function St.Put(r, e, now)
    if type(r) ~= "table" or type(e) ~= "table" then return nil end
    local slot = oknum(e.slot)
    local key = St.Key(slot, e.family, e.name)
    if not key then return nil end
    local stab = (WHERE[e.where] and e.where or (type(r[key]) == "table" and r[key].where) or "stabled") == "stabled"
    for k, old in pairs(r) do -- the slot's earlier pet is gone (active and stabled slot numbers are separate)
        if k ~= key and type(old) == "table" and old.slot == slot and (old.where == "stabled") == stab then r[k] = nil end
    end
    local o = type(r[key]) == "table" and r[key] or {}
    local n = { slot = slot, family = e.family, name = e.name, seen = oknum(now) or o.seen }
    n.level = oknum(e.level) or o.level
    n.where = WHERE[e.where] and e.where or o.where or "stabled"
    n.loyalty = okstr(e.loyalty, 24) and e.loyalty or o.loyalty
    n.speed = oknum(e.speed) or o.speed
    n.icon = (type(e.icon) == "number" or okstr(e.icon, 200)) and e.icon or o.icon
    n.diet = o.diet
    if type(e.diet) == "table" then
        local d = {}
        for _, v in ipairs(e.diet) do if okstr(v, 24) and #d < 8 then d[#d + 1] = v end end
        n.diet = d
    end
    n.ranks = o.ranks
    if type(e.ranks) == "table" then
        local rk = {}
        for id, v in pairs(e.ranks) do if oknum(id) and oknum(v) then rk[id] = oknum(v) end end
        n.ranks = rk
    end
    r[key] = n
    local cnt = 0
    for _ in pairs(r) do cnt = cnt + 1 end
    while cnt > St.MAX do -- hard cap: the oldest sighting goes
        local ok, oldest = nil, math.huge
        for k, x in pairs(r) do if k ~= key and type(x) == "table" and (x.seen or 0) < oldest then ok, oldest = k, x.seen or 0 end end
        if not ok then break end
        r[ok] = nil; cnt = cnt - 1
    end
    return n
end

function St.Rows()
    local out = {}
    for _, e in pairs(St.Roster() or {}) do if type(e) == "table" then out[#out + 1] = e end end
    table.sort(out, function(a, b)
        local wa, wb = WHERE[a.where] or 9, WHERE[b.where] or 9
        if wa ~= wb then return wa < wb end
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return tostring(a.name) < tostring(b.name)
    end)
    return out
end

-- one read of the game's stable: the active ("with you") and stabled lists are authoritative for what you own
local function petsOf(list, base, where, now, r, seen)
    if type(list) ~= "table" then return false end
    for i, p in ipairs(list) do
        if type(p) == "table" then
            local e = St.Put(r, { slot = p.slot or p.petNumber or p.stableSlot or (base + i), name = p.name, level = p.level,
                family = p.familyName or p.family or p.creatureFamily, icon = p.icon or p.iconFileID or p.texture, where = where }, now)
            if e then seen[#seen + 1] = e end
        end
    end
    return true
end
function St.Capture(now)
    local SI = _G.C_StableInfo
    if type(SI) ~= "table" then return false end
    local a = SI.GetActivePetList and pc(SI.GetActivePetList)
    local s = SI.GetStabledPetList and pc(SI.GetStabledPetList)
    if type(a) ~= "table" or type(s) ~= "table" then return false end -- a failed read never wipes the ledger
    local r, seen = St.Roster(), {}
    if not r then return false end
    -- the pet that is out keeps its "out" mark until the live read says otherwise
    local was = {}
    for k, e in pairs(r) do if type(e) == "table" and e.where == "out" then was[k] = true end end
    petsOf(a, 0, "with you", now, r, seen)
    petsOf(s, 100, "stabled", now, r, seen)
    if #seen == 0 then return false end -- both lists empty: the stable has not loaded, nothing is authoritative yet
    local keep = {}
    for _, e in ipairs(seen) do keep[St.Key(e.slot, e.family, e.name)] = true; if was[St.Key(e.slot, e.family, e.name)] then e.where = "out" end end
    for k, e in pairs(r) do
        if not keep[k] and type(e) == "table" then
            local dup = false -- a slot-0 row written from the live pet before the stable was read
            if e.slot == 0 then for _, x in ipairs(seen) do if x.family == e.family and x.name == e.name then dup = true end end end
            if dup or e.where ~= "out" then r[k] = nil end
        end
    end
    return true
end

-- the pet that is out: live level, loyalty, diet, speed (and ranks when the F208 reader is installed)
function St.RankReader() return nil end
function St.CaptureOut(now)
    if not pc(_G.UnitExists, "pet") then return false end
    local name, family, level = pc(_G.UnitName, "pet"), pc(_G.UnitCreatureFamily, "pet"), pc(_G.UnitLevel, "pet")
    if not okstr(name, 40) or not okstr(family, 40) then return false end
    local r, slot = St.Roster(), nil
    if not r then return false end
    for _, e in pairs(r) do
        if type(e) == "table" and e.name == name and e.family == family and e.where ~= "stabled" then slot = e.slot end
    end
    if slot == nil then for _, e in pairs(r) do if type(e) == "table" and e.name == name and e.family == family then slot = e.slot end end end
    for _, e in pairs(r) do if type(e) == "table" and e.where == "out" then e.where = "with you" end end
    local PI = _G.C_PetInfo
    St.Put(r, { slot = slot or 0, name = name, family = family, level = level, where = "out",
        loyalty = PI and pc(PI.GetPetLoyalty), diet = PI and pc(PI.GetPetFoodTypes), speed = pc(_G.UnitAttackSpeed, "pet"),
        ranks = pc(St.RankReader) }, now)
    return true
end

-- Missing ranks: against the F208 pack catalog { [abilityID] = { name, ranks = { { rank, level } } } }
function St.Catalog()
    local p = ns.PetSkills
    return type(p) == "table" and type(p.catalog) == "table" and p.catalog or nil
end
function St.Missing(e, catalog)
    if type(e) ~= "table" or type(catalog) ~= "table" or type(e.ranks) ~= "table" then return nil end
    local m = { total = 0, known = 0, list = {} }
    local lvl = tonumber(e.level) or 0
    for id, a in pairs(catalog) do
        for _, rk in ipairs(a.ranks or {}) do
            m.total = m.total + 1
            if (tonumber(e.ranks[id]) or 0) >= rk.rank then m.known = m.known + 1
            else m.list[#m.list + 1] = { id = id, name = a.name, rank = rk.rank, level = rk.level, state = lvl >= (rk.level or 0) and "now" or "later" } end
        end
    end
    table.sort(m.list, function(a, b)
        if a.state ~= b.state then return a.state == "now" end
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) < (b.level or 0) end
        if a.name ~= b.name then return tostring(a.name) < tostring(b.name) end
        return a.rank < b.rank
    end)
    return m
end

function St.Line(e)
    local t = { tostring(e.name or "?"), tostring(e.family or "?"), string.format("level %.0f", tonumber(e.level) or 0) }
    if e.loyalty then t[#t + 1] = e.loyalty end
    if type(e.diet) == "table" and #e.diet > 0 then t[#t + 1] = table.concat(e.diet, "/") end
    if tonumber(e.speed) then t[#t + 1] = string.format("%.1f s", e.speed) end
    if type(e.ranks) == "table" then local n = 0; for _ in pairs(e.ranks) do n = n + 1 end t[#t + 1] = string.format("%.0f ranks", n) end
    t[#t + 1] = e.where or "stabled"
    return table.concat(t, "  ")
end

-- read-only copy for the pet card: "as last seen"
function St.CardLines()
    local out = {}
    for _, e in ipairs(St.Rows()) do out[#out + 1] = St.Line(e) end
    if #out == 0 then return out end
    if #out > 8 then local n = #out - 8; for i = #out, 9, -1 do out[i] = nil end; out[9] = string.format("+%.0f more", n) end
    table.insert(out, 1, "All pets (as last seen at a stable):")
    return out
end

-- pane on the right of the game's stable window: icon + line per pet; click a row for its missing ranks (below, same pane)
function St.Refresh()
    local f = St.pane
    if not f then return end
    local rows = St.Rows()
    f.rows = f.rows or {}
    for i = 1, math.max(#rows, #f.rows) do
        local e = rows[i]
        local b = f.rows[i]
        if e and not b and _G.CreateFrame then
            b = _G.CreateFrame("Button", nil, f)
            b:SetSize(300, 20); b:SetPoint("TOPLEFT", 8, -28 - (i - 1) * 22)
            b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetSize(18, 18); b.icon:SetPoint("LEFT", 0, 0)
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.text:SetPoint("LEFT", 22, 0); b.text:SetJustifyH("LEFT")
            b:SetScript("OnClick", function(self) St.selected = self.key; St.Refresh() end)
            f.rows[i] = b
        end
        if b then
            if e then
                b.key = St.Key(e.slot, e.family, e.name)
                b.icon:SetTexture(e.icon or 134400)
                b.text:SetText(St.Line(e)); b:Show()
            else b:Hide() end
        end
    end
    f.title:SetText(#rows == 0 and "Your pets: open the stable to list them" or string.format("Your pets (%.0f)", #rows))
    local sel
    for _, e in ipairs(rows) do if St.Key(e.slot, e.family, e.name) == St.selected then sel = e end end
    local txt = "Click a pet to find its missing ranks."
    if sel then
        local m = St.Missing(sel, St.Catalog())
        if not m then txt = "No rank data for this pet yet (it must be out once, and the pet skills pack must be loaded)."
        elseif #m.list == 0 then txt = string.format("%.0f of %.0f ranks known.", m.known, m.total)
        else
            local l = { string.format("%.0f of %.0f ranks known. Missing:", m.known, m.total) }
            for i = 1, math.min(8, #m.list) do
                local x = m.list[i]
                l[#l + 1] = string.format("%s %.0f: %s", tostring(x.name), x.rank, x.state == "now" and "learn now" or string.format("at level %.0f", tonumber(x.level) or 0))
            end
            txt = table.concat(l, "\n")
        end
    end
    f.foot:SetText(txt)
    f.foot:ClearAllPoints(); f.foot:SetPoint("TOPLEFT", 8, -34 - #rows * 22)
    f:SetHeight(80 + #rows * 22 + 14 * 6)
end
function St.AttachPane()
    local sf = _G.PetStableFrame
    if not sf or not isHunter() or St.pane or not _G.CreateFrame then return false end
    local f = _G.CreateFrame("Frame", "TorporSimStableLedger", sf)
    f:SetSize(330, 200)
    f:SetPoint("TOPLEFT", sf, "TOPRIGHT", 4, -20)
    f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOPLEFT", 8, -8)
    f.foot = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.foot:SetJustifyH("LEFT"); f.foot:SetWidth(310)
    St.pane = f
    f:SetScript("OnShow", function() pcall(St.Refresh) end)
    pcall(St.Refresh)
    return true
end
function St.OnEvent(ev)
    local _, cls = pc(_G.UnitClass, "player")
    if cls ~= "HUNTER" then return end
    local now = tonumber(pc(_G.time)) or 0
    if ev == "PET_STABLE_SHOW" or ev == "PET_STABLE_UPDATE" then pcall(St.AttachPane); pcall(St.Capture, now) end
    pcall(St.CaptureOut, now)
    pcall(St.Refresh)
end

function St.RegisterTools(TL)
    if not isHunter() then return end
    TL.Register("stable.status", { kind = "read", desc = "Your pet ledger counts: how many pets you own, out, with you, stabled, and their families (no pet names)",
        returns = "{ total, out, withYou, stabled, families }",
        run = function()
            local r = { total = 0, out = 0, withYou = 0, stabled = 0 }
            local fam = {}
            for _, e in ipairs(St.Rows()) do
                r.total = r.total + 1
                if e.where == "out" then r.out = r.out + 1 elseif e.where == "with you" then r.withYou = r.withYou + 1 else r.stabled = r.stabled + 1 end
                fam[e.family] = (fam[e.family] or 0) + 1
            end
            local l = {}
            for k, n in pairs(fam) do l[#l + 1] = string.format("%s %.0f", k, n) end
            table.sort(l)
            r.families = table.concat(l, ", ")
            return r
        end })
    TL.Register("stable.missing", { kind = "read", desc = "How many pet skill ranks your pets still lack, and how many could be learned now (needs the pet skills pack)",
        returns = "{ catalog, pets, missing, now }",
        run = function()
            local cat = St.Catalog()
            if not cat then return { catalog = false } end
            local r = { catalog = true, pets = 0, missing = 0, now = 0 }
            for _, e in ipairs(St.Rows()) do
                local m = St.Missing(e, cat)
                if m and #m.list > 0 then
                    r.pets = r.pets + 1; r.missing = r.missing + #m.list
                    for _, x in ipairs(m.list) do if x.state == "now" then r.now = r.now + 1 end end
                end
            end
            return r
        end })
end


---------- Soul shards, stones (D2, D3): model is pure; slots show holder + time for the Soulstone
function S.TimeText(sec)
    sec = tonumber(sec) or 0
    if sec >= 3600 then return string.format("%.0fh", floor(sec / 3600)) end
    if sec >= 60 then return string.format("%.0fm", floor(sec / 60)) end
    return string.format("%.0fs", floor(sec))
end
S.LOW = 3
function S.Model(s)
    s = s or {}
    local ss = s.soulstone
    local slots = {
        { key = "shards", have = (tonumber(s.shards) or 0) > 0, text = string.format("%.0f", tonumber(s.shards) or 0) },
        { key = "healthstone", have = s.healthstone and true or false, itemID = s.healthstoneID, create = s.createHealthstone },
        { key = "soulstone", have = ss ~= nil and ss ~= false, text = type(ss) == "table" and ((ss.holder and (ss.holder .. " ") or "") .. S.TimeText(ss.left)) or nil,
            itemID = s.soulstoneID, create = s.createSoulstone },
        { key = "firestone", have = s.firestone and true or false, itemID = s.firestoneID, create = s.createFirestone },
        { key = "spellstone", have = s.spellstone and true or false, itemID = s.spellstoneID, create = s.createSpellstone },
    }
    return { slots = slots, lowShards = s.drainSoul == true and (tonumber(s.shards) or 0) < S.LOW }
end
-- click: carried stone -> use it; none -> create the best known one; neither -> nothing
function S.ClickAction(e)
    if not e then return nil end
    if e.have and e.itemID then return { type = "item", item = "item:" .. e.itemID } end
    if e.create then return { type = "spell", spell = e.create } end
end

---------- Misdirection (hunter): pick whom to cover; the macro is only ever written out of combat
M.SPELL = 34477
local function nameOk(n) return type(n) == "string" and #n <= 40 and (n:match("^[%w\128-\255_%-]+$") ~= nil) end
-- roster {{name, role, mt}}; opts {pet = true, pick = "Name"} -> name | "pet" | nil
function M.PickTarget(roster, opts)
    opts = opts or {}
    roster = roster or {}
    if opts.pick then for _, r in ipairs(roster) do if r.name == opts.pick then return r.name end end end
    for _, r in ipairs(roster) do if r.mt and r.role == "TANK" then return r.name end end
    for _, r in ipairs(roster) do if r.mt then return r.name end end
    for _, r in ipairs(roster) do if r.role == "TANK" then return r.name end end
    if opts.pet then return "pet" end
end
function M.Macro(target)
    if not nameOk(target) then return "" end
    return "/cast [@" .. target .. ",nodead] Misdirection"
end

---------- John tools (F300): reads and one prepared button; nothing here feeds, casts or mails by itself
function P.RegisterTools()
    local TL = ns.Tools
    if not TL or P.toolsDone then return end
    P.toolsDone = true
    TL.Register("pet.status", { kind = "read", desc = "The pet card: name, level, family, mood and damage %, loyalty, training points, diet (last readable values)",
        returns = "{ name, level, family, mood, damage, loyalty, tpFree, diet }",
        run = function()
            local i = P.Info()
            return { name = i.name, level = i.level, family = i.family, mood = P.Mood(i.happiness, i.damage).state, damage = i.damage, loyalty = i.loyalty,
                tpFree = tonumber(i.tpTotal) and max(0, i.tpTotal - (tonumber(i.tpUsed) or 0)) or nil, diet = i.diet }
        end })
    TL.Register("pet.food", { kind = "read", desc = "Which carried food the pet would be fed (lowest with full effect, buff food last) and how many full-effect units are carried",
        returns = "{ itemID, bag, slot, count, units }",
        run = function()
            local st = P.State()
            local lvl = tonumber(st.info.level) or 1
            local o = { neverBuffFood = P.Cfg().neverBuff }
            return { itemID = st.pick and st.pick.itemID, bag = st.pick and st.pick.bag, slot = st.pick and st.pick.slot, count = st.pick and st.pick.count,
                units = P.CountFood(st.items, lvl, o) }
        end })
    TL.Register("pet.foodtoalt", { kind = "prepare", desc = "Prepare a button that plans the pet food above your reserve as mail jobs to your bank alt (nothing is sent)",
        args = { to = { type = "string", req = true, max = 80 } }, returns = "{ prepared = label }",
        run = function(a)
            local st = P.State()
            local out = P.Surplus(st.items, tonumber(st.info.level) or 1, P.Cfg().reserve)
            if #out == 0 then return nil, "no surplus: reserve is off or nothing above it" end
            local X = ns.Transfer
            if not (X and X.Destinations and X.Me and X.Chars) then return nil, "transfer not loaded" end
            local from, chars, dest = X.Me(), X.Chars(), nil
            for _, d in ipairs(X.Destinations(chars, from)) do if d.key == a.to then dest = d end end
            if not dest or a.to == from then return nil, "not one of your other characters on this realm" end
            local n = 0; for _, s in ipairs(out) do n = n + s.qty end
            -- label names the alt for the local button only; `public` is all the server-side result carries (alt names never leave the client)
            return { label = string.format("Plan mail: %.0f pet food to %s", n, dest.name), public = string.format("Plan mail: %.0f pet food to an alt", n), click = function()
                P.PlanSurplus(X.DB(), out, from, dest.key, X.Chars())
            end }
        end })
    TL.Register("stones.status", { kind = "read", desc = "Warlock stone bar: shards, Healthstone, Soulstone holder and time left, Firestone, Spellstone",
        returns = "{ shards, healthstone, soulstone, firestone, spellstone, lowShards }",
        run = function()
            local s = S.Read()
            local m = S.Model(s)
            local r = { lowShards = m.lowShards }
            for _, e in ipairs(m.slots) do r[e.key] = e.text or e.have end
            return r
        end })
    pcall(St.RegisterTools, TL)
    TL.Register("misdirect.who", { kind = "read", desc = "Whom Misdirection would cover now: assigned main tank, else a tank, else the pet",
        returns = "{ target = \"tank\" | \"pet\" | \"none\" } (no player names: they never reach the server)",
        run = function()
            local t = M.PickTarget(M.Roster(), { pet = petOut() })
            return { target = t == "pet" and "pet" or (t and "tank" or "none") }
        end })
end

local SHARD, STONES = 6265, { healthstone = "Healthstone", firestone = "Firestone", spellstone = "Spellstone", soulstone = "Soulstone" }
function S.Read()
    local CI = _G.C_Item
    local s = { shards = tonumber(CI and pc(CI.GetItemCount, SHARD)) or 0 }
    local B = _G.C_SpellBook
    s.drainSoul = B and pc(B.IsSpellKnown, 1120) and true or false
    for k, nm in pairs(STONES) do
        s[k] = (CI and tonumber(pc(CI.GetItemCount, nm)) or 0) > 0
    end
    return s
end
function M.Roster()
    local out = {}
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    local raid = pc(_G.IsInRaid) and true or false
    for i = 1, n do
        local unit = raid and ("raid" .. i) or (i < n and ("party" .. i) or "player")
        local name = pc(_G.UnitName, unit)
        if type(name) == "string" and not secret(name) then
            out[#out + 1] = { name = name, role = pc(_G.UnitGroupRolesAssigned, unit), mt = pc(_G.GetPartyAssignment, "MAINTANK", unit) and true or false }
        end
    end
    return out
end

-- coalesce bursts (bag and pet events come in dozens): one Refresh 0.2 s after the last
function P.Queue()
    if P.queued then return end
    P.queued = true
    local function go() P.queued = false; pcall(P.Refresh) end
    local T = _G.C_Timer
    if T and T.After then pcall(T.After, 0.2, go) else go() end
end
local PEV = { "UNIT_PET", "UNIT_HAPPINESS", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_ENABLED", "PET_BAR_UPDATE", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "PET_STABLE_SHOW", "PET_STABLE_UPDATE" }
function P.Apply()
    local _, cls = pc(_G.UnitClass, "player")
    if (cls ~= "HUNTER" and cls ~= "WARLOCK") or not _G.CreateFrame then return end
    local f = P.events or _G.CreateFrame("Frame")
    P.events = f
    f:SetScript("OnEvent", function(_, ev) pcall(St.OnEvent, ev); P.Queue() end)
    for _, e in ipairs(PEV) do pcall(f.RegisterEvent, f, e) end -- an event this client lacks must not stop the rest
    pcall(P.AttachCard)
    pcall(St.AttachPane)
    pcall(P.Refresh)
end
_G.BINDING_HEADER_TORPORSIM = "TorporSim"
_G.BINDING_NAME_TORPORSIM_PASTE = "Open the paste box: TS1/TSIM strings apply without reload"
_G["BINDING_NAME_CLICK TorporSimPetKey:LeftButton"] = "Pet care (call, revive, feed, Mend Pet)"
_G["BINDING_NAME_CLICK TorporSimPetDismiss:LeftButton"] = "Dismiss pet"


---------------------------------------------------------------- drawer strip (F179, spec naowh-combat-small.md s A)
-- One small strip of group buttons (totems, portals, poisons, food and water, gadgets); a click opens that group's flyout of secure
-- buttons. Our own frames only, never a Blizzard bar. The flyouts parent secure buttons, so they are protected: buttons, attributes,
-- show/hide and layout change out of combat only (contents are frozen in combat, rebuilt at PLAYER_REGEN_ENABLED). In combat only
-- counts, cooldowns and a fade for an item that ran out are touched. Spell and item ids are game facts, checked in the Forever client.
local D = { buttons = {}, slot = {}, nslots = 0, heads = {}, flys = {}, SIZE = 26, MAX_EXTRA = 12 }
CH.Drawer = D
local ORDER = { "totems", "portals", "poisons", "food", "gadgets" }
D.LABELS = { totems = "Totems", portals = "Portals", poisons = "Poisons", food = "Food and water", gadgets = "Gadgets" }
-- rank-1 spell ids; the button casts by spell name, which the client resolves to the highest rank you know
D.SPELLS = {
    totems = { class = "SHAMAN", 3599, 5730, 5394, 5675, 8177, 8143, 8512, 8835, 8075, 8071, 1535, 8190, 16190 },
    portals = { class = "MAGE", 3561, 3562, 3565, 3567, 3563, 3566, 10059, 11416, 11419, 11417, 11418, 11420 },
}
-- poison ladders, lowest rank first: the strip shows the highest rank you carry
D.LADDERS = {
    { 6947, 6949, 6950, 8926, 8927, 8928, 21927 }, -- instant
    { 2892, 2893, 8984, 8985, 20844, 22053, 22054 }, -- deadly
    { 3775, 3776 }, -- crippling
    { 5237, 6951, 9186 }, -- mind-numbing
    { 10918, 10920, 10921, 10922 }, -- wound
}
D.CLASS = { poisons = "ROGUE" }

function D.Cfg()
    local c = char()
    if type(c.drawer) ~= "table" then c.drawer = {} end
    local d = c.drawer
    if type(d.on) ~= "boolean" then d.on = false end
    if type(d.off) ~= "table" then d.off = {} end
    if type(d.extra) ~= "table" then d.extra = {} end
    local ex = d.extra
    local ok = #ex <= D.MAX_EXTRA
    for i = 1, #ex do
        local v = ex[i]
        if not (type(v) == "number" and v == v and v >= 1 and v == math.floor(v)) then ok = false; break end
    end
    if ok then return d end -- nothing to trim: no allocation
    local clean = {}
    for i = 1, #ex do
        local v = ex[i]
        if type(v) == "number" and v == v and v >= 1 and v == math.floor(v) and #clean < D.MAX_EXTRA then clean[#clean + 1] = v end
    end
    d.extra = clean
    return d
end
local function count(id)
    local I = _G.C_Item
    local n = I and I.GetItemCount and pc(I.GetItemCount, id)
    if secret(n) or type(n) ~= "number" then return 0 end
    return n
end
local function spellName(id) local sp = _G.C_Spell; return sp and sp.GetSpellName and pc(sp.GetSpellName, id) end

-- the groups with something in them: { { key, label, entries = { { key, kind, id, count } } } }
function D.Build()
    local cfg = D.Cfg()
    local _, cls = pc(_G.UnitClass, "player")
    local out, seen = {}, {}
    local function add(list, e)
        if seen[e.key] then return end
        seen[e.key] = true
        list[#list + 1] = e
    end
    for _, key in ipairs(ORDER) do
        if not cfg.off[key] then
            local list = {}
            local sp = D.SPELLS[key]
            if sp then
                if sp.class == cls then
                    for _, id in ipairs(sp) do
                        if known(id) then add(list, { key = "spell:" .. id, kind = "spell", id = id }) end
                    end
                end
            elseif key == "poisons" then
                if cls == D.CLASS.poisons then
                    for _, ladder in ipairs(D.LADDERS) do
                        for i = #ladder, 1, -1 do
                            local n = count(ladder[i])
                            if n > 0 then add(list, { key = "item:" .. ladder[i], kind = "item", id = ladder[i], count = n, poison = true }); break end
                        end
                    end
                end
            elseif key == "food" then
                local M = ns.Macros
                local p = M and M.Pick and select(2, pcall(M.Pick, "food"))
                if type(p) == "table" then
                    for i = 1, 2 do
                        local id = p[i]
                        local n = id and count(id) or 0
                        if n > 0 then add(list, { key = "item:" .. id, kind = "item", id = id, count = n }) end
                    end
                end
            elseif key == "gadgets" then
                for _, id in ipairs(cfg.extra) do
                    local n = count(id)
                    if n > 0 then add(list, { key = "item:" .. id, kind = "item", id = id, count = n }) end
                end
            end
            if #list > 0 then out[#out + 1] = { key = key, label = D.LABELS[key], entries = list } end
        end
    end
    return out
end

-- the player's own gadget ids (engineering trinkets and the like): whole item ids only
function D.AddItem(id)
    if type(id) ~= "number" or id ~= id or id < 1 or id > 2147483647 or id ~= math.floor(id) then return false end
    local l = D.Cfg().extra
    for _, x in ipairs(l) do if x == id then return false end end
    if #l >= D.MAX_EXTRA then return false end
    l[#l + 1] = id
    pcall(D.Refresh)
    return true
end
function D.RemoveItem(id)
    local l = D.Cfg().extra
    for i, x in ipairs(l) do
        if x == id then table.remove(l, i); pcall(D.Refresh); return true end
    end
    return false
end

local function strip()
    if D.strip then return D.strip end
    local f = _G.CreateFrame("Frame", "TorporSimDrawer", _G.UIParent)
    f:SetSize(1, D.SIZE)
    local mm = _G.Minimap
    if mm then f:SetPoint("TOPRIGHT", mm, "BOTTOMRIGHT", 0, -52) else f:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", -20, -230) end
    D.strip = f
    if ns.Arrange and ns.Arrange.Attach then pcall(ns.Arrange.Attach, "drawer", f) end
    return f
end
local function head(i)
    local h = D.heads[i]
    if h then return h end
    h = _G.CreateFrame("Button", "TorporSimDrawerGroup" .. i, strip())
    h:SetSize(D.SIZE - 2, D.SIZE - 2)
    h.icon = h:CreateTexture(nil, "ARTWORK"); h.icon:SetAllPoints()
    h:SetScript("OnClick", function(self) pcall(D.Toggle, self.group) end)
    h:SetScript("OnEnter", function(self)
        local tip = _G.GameTooltip
        if not tip then return end
        tip:SetOwner(self, "ANCHOR_BOTTOMLEFT"); tip:AddLine(D.LABELS[self.group] or "Drawer", 1, 1, 1); tip:Show()
    end)
    h:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    D.heads[i] = h
    return h
end
local function fly(key)
    local f = D.flys[key]
    if f then return f end
    f = _G.CreateFrame("Frame", "TorporSimDrawerFly" .. key, strip())
    f:SetSize(D.SIZE, D.SIZE)
    f:Hide()
    D.flys[key] = f
    return f
end
-- one named button per entry key, never re-created: a keybinding on it keeps pointing at the same item or spell
local function button(key, group)
    local n = D.slot[key]
    if not n then D.nslots = D.nslots + 1; n = D.nslots; D.slot[key] = n end
    local b = D.buttons[n]
    if not b then
        b = _G.CreateFrame("Button", "TorporSimDrawerBtn" .. n, fly(group), "SecureActionButtonTemplate")
        b:SetSize(D.SIZE - 2, D.SIZE - 2)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b.icon = b:CreateTexture(nil, "ARTWORK"); b.icon:SetAllPoints()
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        if b.count.SetPoint then b.count:SetPoint("BOTTOMRIGHT", -1, 1) end
        local ok, cd = pcall(_G.CreateFrame, "Cooldown", nil, b, "CooldownFrameTemplate")
        b.cd = ok and cd or nil
        b:SetScript("OnEnter", function(self)
            local tip = _G.GameTooltip
            if not tip or not self.entry then return end
            tip:SetOwner(self, "ANCHOR_RIGHT")
            if self.entry.kind == "item" and tip.SetItemByID then pcall(tip.SetItemByID, tip, self.entry.id)
            elseif tip.SetSpellByID then pcall(tip.SetSpellByID, tip, self.entry.id) end
            tip:Show()
        end)
        b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        D.buttons[n] = b
    elseif b.group ~= group then b:SetParent(fly(group)) end
    b.group = group
    return b
end
local function iconOf(e)
    if e.kind == "item" then
        local I = _G.C_Item
        return I and I.GetItemIconByID and pc(I.GetItemIconByID, e.id) or 134400
    end
    local sp = _G.C_Spell
    return sp and sp.GetSpellTexture and pc(sp.GetSpellTexture, e.id) or 134400
end
local function aim(b, e)
    b.entry = e
    b:SetAttribute("type1", nil); b:SetAttribute("type2", nil); b:SetAttribute("type", nil)
    if e.poison then
        -- left click: this poison on the main hand; right click: on the off hand (use the item, then use it on the slot)
        b:SetAttribute("type1", "macro"); b:SetAttribute("macrotext1", "/use item:" .. e.id .. "\n/use 16")
        b:SetAttribute("type2", "macro"); b:SetAttribute("macrotext2", "/use item:" .. e.id .. "\n/use 17")
    elseif e.kind == "item" then
        b:SetAttribute("type", "item"); b:SetAttribute("item", "item:" .. e.id)
    else
        b:SetAttribute("type", "spell"); b:SetAttribute("spell", spellName(e.id) or e.id)
    end
    b.icon:SetTexture(iconOf(e))
end

-- counts, the fade for an item that ran out, cooldown swipes: plain widget calls, fine in combat
function D.Update()
    for _, b in ipairs(D.buttons) do
        local e = b.entry
        if e and b.live then
            if e.kind == "item" then
                local n = count(e.id)
                b.count:SetText(n > 1 and string.format("%.0f", n) or "")
                b:SetAlpha(n > 0 and 1 or 0.35)
                local C = _G.C_Container
                local start, dur = C and C.GetItemCooldown and pc(C.GetItemCooldown, e.id)
                if b.cd and type(start) == "number" and type(dur) == "number" and not secret(start) and not secret(dur) and b.cd.SetCooldown then
                    if dur > 1.5 then b.cd:SetCooldown(start, dur) else b.cd:SetCooldown(0, 0) end -- 1.5 s or less is the GCD, not the item
                end
            else
                local sp = _G.C_Spell
                local cd = sp and sp.GetSpellCooldown and pc(sp.GetSpellCooldown, e.id)
                if b.cd and type(cd) == "table" and not secret(cd.startTime) and not secret(cd.duration)
                    and type(cd.startTime) == "number" and type(cd.duration) == "number" and b.cd.SetCooldown then
                    if cd.duration > 1.5 then b.cd:SetCooldown(cd.startTime, cd.duration) else b.cd:SetCooldown(0, 0) end
                end
            end
        end
    end
end

-- rebuild the strip (secure attributes, show/hide): out of combat only; in combat it only marks the rebuild pending
function D.Refresh()
    if inCombat() then D.pending = true; return end
    D.pending = false
    if not D.Cfg().on then
        if D.strip then D.strip:Hide() end
        return
    end
    local groups = D.Build()
    local f = strip()
    local live = {}
    for gi, g in ipairs(groups) do
        local h = head(gi)
        h.group = g.key
        h.icon:SetTexture(iconOf(g.entries[1]))
        h:ClearAllPoints(); h:SetPoint("TOPRIGHT", f, "TOPRIGHT", -(gi - 1) * D.SIZE, 0)
        h:Show()
        local fl = fly(g.key)
        fl:ClearAllPoints(); fl:SetPoint("TOPRIGHT", h, "BOTTOMRIGHT", 0, -2)
        fl:SetSize(D.SIZE, math.max(1, #g.entries * D.SIZE))
        for i, e in ipairs(g.entries) do
            local b = button(e.key, g.key)
            aim(b, e)
            b.live = true
            live[b] = true
            b:ClearAllPoints(); b:SetPoint("TOPRIGHT", fl, "TOPRIGHT", 0, -(i - 1) * D.SIZE)
            b:Show()
        end
        if D.open == g.key then fl:Show() else fl:Hide() end
    end
    for i = #groups + 1, #D.heads do D.heads[i]:Hide() end
    for _, b in ipairs(D.buttons) do if not live[b] then b.live = false; b:Hide() end end
    for key, fl in pairs(D.flys) do
        local used = false
        for _, g in ipairs(groups) do if g.key == key then used = true end end
        if not used then fl:Hide() end
    end
    if D.open then
        local used = false
        for _, g in ipairs(groups) do if g.key == D.open then used = true end end
        if not used then D.open = nil end
    end
    f:SetSize(math.max(1, #groups * D.SIZE), D.SIZE)
    if #groups > 0 then f:Show() else f:Hide() end
    D.Update()
end

-- open or close one group's flyout: a protected frame, so out of combat only -> true when it ran
function D.Toggle(key)
    if inCombat() then return false end
    D.open = (D.open ~= key) and key or nil
    D.Refresh()
    return true
end

function D.OnEvent(e)
    if e == "PLAYER_REGEN_DISABLED" then return end
    if e == "SPELL_UPDATE_COOLDOWN" or e == "BAG_UPDATE_COOLDOWN" then return D.Update() end
    if inCombat() then D.pending = true; return D.Update() end -- bags and spells changed in combat: counts now, contents after
    if D.Cfg().on then D.Refresh() else D.Apply() end -- off: hide, then let go of the events
end
local DEV = { "BAG_UPDATE_DELAYED", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE_COOLDOWN" }
-- events exist only while the strip is on
function D.Apply()
    local on = D.Cfg().on
    if not on and not D.events then return end
    local f = D.events or _G.CreateFrame("Frame")
    D.events = f
    f:SetScript("OnEvent", function(_, e) pcall(D.OnEvent, e) end)
    D.Refresh() -- in combat it marks the rebuild pending
    -- turned off in combat: the hide still waits for PLAYER_REGEN_ENABLED, so that event stays until the rebuild has run
    for _, e in ipairs(DEV) do
        if on or (D.pending and e == "PLAYER_REGEN_ENABLED") then f:RegisterEvent(e) else f:UnregisterEvent(e) end
    end
end

function D.RegisterTools()
    local TL = ns.Tools
    if not TL or D.toolsDone then return end
    D.toolsDone = true
    TL.Register("drawer.state", { kind = "read", desc = "The drawer strip: whether it is on and how many buttons each group holds now",
        returns = "{ on, groups = { totems | portals | poisons | food | gadgets = n } }",
        run = function()
            local g = {}
            for _, x in ipairs(D.Build()) do g[x.key] = #x.entries end
            return { on = D.Cfg().on, groups = g }
        end })
    TL.Register("drawer.toggle", { kind = "prepare", desc = "Prepare a button that turns the drawer strip (totems, portals, poisons, food, gadgets) on or off",
        returns = "{ prepared = label }",
        run = function()
            local to = not D.Cfg().on
            return { label = to and "Turn on: drawer strip" or "Turn off: drawer strip", click = function() D.Cfg().on = to; pcall(D.Apply) end }
        end })
    TL.Register("drawer.add_item", { kind = "action", desc = "Add an item id (engineering trinket, gadget) to the drawer's gadget group; it shows while carried",
        args = { item = { type = "id", req = true } }, returns = "true | false",
        run = function(a) return D.AddItem(a.item) and true or false end })
end

---------------------------------------------------------------- Low Health cue (F282, spec naowh-buff-reminders.md "Low Health")
-- The best carried healthstone or potion (the TS Heal ladder, Macros.lua) as an icon that shows when your health is at or below
-- the threshold. Alpha by MobHealth.Indicator: plain compare, else a step alpha curve through UnitHealthPercent -> SetAlpha, never a
-- branch on a secret (plater-mob-health.md C1/C2). The sound needs a yes/no, so it plays only when MobHealth.Below answers (plain,
-- or the F295 reader), once per dip. Display only, no click: an alpha-0 secure button would still catch clicks; TS Heal uses it.
local L = { PCT = 35, SIZE = 40 }
CH.Low = L
function L.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.hud) ~= "table" then d.hud = {} end
    if type(d.hud.low) ~= "table" then d.hud.low = {} end
    local c = d.hud.low
    if c.on == nil then c.on = false end -- opt-in (spec hpCue.on=false): a raid-warning sound nobody asked for is not a default
    if c.sound == nil then c.sound = true end
    if type(c.pct) ~= "number" then c.pct = L.PCT end
    return c
end
function L.Frame()
    if L.frame or not _G.CreateFrame then return L.frame end
    local f = _G.CreateFrame("Frame", "TorporSimLowHealth", _G.UIParent)
    f:SetSize(L.SIZE, L.SIZE)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -100)
    f:EnableMouse(false)
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetAllPoints()
    f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); f.count:SetPoint("BOTTOMRIGHT", -2, 2)
    f:SetAlpha(0)
    f:Hide()
    L.frame = f
    if ns.Arrange and ns.Arrange.Attach then pcall(ns.Arrange.Attach, "lowhp", f) end
    return f
end
-- the item to offer (bag reads are plain, fine in combat) and shown or not; a plain frame, so Show/Hide in combat is allowed
function L.Refresh()
    local f = L.Frame()
    if not f then return end
    local M = ns.Macros
    local ok, ids = pcall(M and M.Pick or error, "heal")
    L.item = ok and type(ids) == "table" and ids[1] or nil
    if not L.Cfg().on or not L.item or pc(_G.UnitIsDeadOrGhost, "player") then f:Hide(); return end
    local I = _G.C_Item
    f.icon:SetTexture(I and pc(I.GetItemIconByID, L.item) or 134400)
    local n = tonumber(I and pc(I.GetItemCount, L.item)) or 0
    f.count:SetText(n > 1 and string.format("%.0f", n) or "")
    f:Show()
    L.Health()
end
function L.Health()
    local MH, f, c = ns.MobHealth, L.frame, L.Cfg()
    if not (MH and f) then return end
    MH.Indicator({ f }, "player", c.pct, 1)
    local low = MH.Below("player", c.pct)
    if low == true and not L.dipped then
        L.dipped = true
        if c.sound and f:IsShown() then pc(_G.PlaySound, _G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING or 8959) end
    elseif low == false then L.dipped = false end
    L.low = low
end
function L.OnEvent(e, unit)
    if e == "UNIT_HEALTH" or e == "UNIT_MAXHEALTH" then
        if unit == "player" then L.Health() end
    else L.Refresh() end
end
local LEV = { "BAG_UPDATE_DELAYED", "PLAYER_ENTERING_WORLD", "PLAYER_DEAD", "PLAYER_ALIVE", "PLAYER_UNGHOST" }
-- events only while on (the player's own health only)
function L.Apply()
    local on = L.Cfg().on and true or false
    if not on and not L.events then return end
    local f = L.events or _G.CreateFrame("Frame")
    L.events = f
    f:SetScript("OnEvent", function(_, e, u) pcall(L.OnEvent, e, u) end)
    for _, e in ipairs(LEV) do if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end end
    for _, e in ipairs({ "UNIT_HEALTH", "UNIT_MAXHEALTH" }) do
        if on and f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, e, "player") else f:UnregisterEvent(e) end
    end
    L.Refresh()
end
function L.RegisterTools()
    local TL = ns.Tools
    if not TL or L.toolsDone then return end
    L.toolsDone = true
    TL.Register("lowhealth.status", { kind = "read", desc = "The Low Health cue: on, threshold %, the healing item it offers, health at or below it now",
        returns = "{ on, pct, sound, item | nil, low | nil }",
        run = function() local c = L.Cfg(); return { on = c.on, pct = c.pct, sound = c.sound, item = L.item, low = L.low } end })
    TL.Register("lowhealth.set_threshold", { kind = "action", desc = "Set the health % at or below which the Low Health cue shows",
        args = { pct = { type = "number", req = true, min = 10, max = 80 } }, returns = "{ pct }",
        run = function(a) L.Cfg().pct = math.floor(a.pct + 0.5); pcall(L.Health); return { pct = L.Cfg().pct } end })
    TL.Register("lowhealth.toggle", { kind = "prepare", desc = "Prepare a button that turns the Low Health cue on or off",
        returns = "{ prepared = label }",
        run = function()
            local to = not L.Cfg().on
            return { label = to and "Turn on: Low Health cue" or "Turn off: Low Health cue", click = function() L.Cfg().on = to; pcall(L.Apply) end }
        end })
end

---------------------------------------------------------------- aura and trigger tools (F332)
-- F082's proc tracker (the watch list in TorporSimCharDB.procs that ClassHud.Procs keeps) moves into the trigger tools: each watched
-- buff becomes a "proc" trigger in Auras.lua, once per character. The triggers, editor and John tools live in Auras.lua.
function CH.MoveProcs()
    local A = ns.Auras
    return A and A.ImportProcs and A.ImportProcs() or 0
end

-- the Settings rows: tracking reminder on/off and "also in instances", the GCD strip and its chat line, the Low Health cue -> height used
function CH.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local rows = { { "on", "Tracking reminder: icons under the minimap for tracking you know but have off", TR },
        { "inside_instances", "Tracking reminder: also in dungeons and raids", TR },
        { "on", "GCD strip: your casts and time on the GCD during fights", G, "Gcd" },
        { "summary", "GCD strip: \"active X% of N s\" in chat after fights over 20 s", G, "Gcd" },
        { "on", "Drawer strip: totems, portals, poisons, food and water, gadgets as one small strip", D, "Drawer" },
        { "always", "Pet: keep the Feed button under the pet frame even when the pet is content", P, "Pet" },
        { "neverBuff", "Pet: never feed buff food", P, "Pet" },
        { "auras", "PvP: CC and short magic buffs of an enemy player on target and focus", PV, "Pvp" },
        { "on", "Low Health cue: your best healthstone or potion shows when health is low", L, "Low" },
        { "sound", "Low Health cue: a warning sound once each time health drops low", L, "Low" },
        { "on", "Campfire, sleeping bag and profession cooldown reminders next to the minimap", CAMP, "Camp" } }
    for i, r in ipairs(rows) do
        local name = "TorporSimOpt" .. (r[4] or "Track") .. r[1]
        local cb = CF("CheckButton", name, f, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y - (i - 1) * 26)
        local t = cb.Text or _G[name .. "Text"]
        if t then t:SetText(r[2]) end
        cb:SetChecked(r[3].Cfg()[r[1]] and true or false)
        cb:SetScript("OnClick", function(self) r[3].Cfg()[r[1]] = self:GetChecked() and true or false; pcall(r[3].Apply) end)
    end
    return #rows * 26 + 8
end

if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function() pcall(TR.Apply); pcall(G.Apply); pcall(G.RegisterTools); pcall(D.Apply); pcall(D.RegisterTools); pcall(L.Apply); pcall(L.RegisterTools); pcall(P.Apply); pcall(P.RegisterTools) ; pcall(REM.Apply); pcall(CH.RegisterReminderTools); pcall(PV.Apply); pcall(PV.RegisterTools); pcall(CH.MoveProcs) end)
    end
end

return CH
