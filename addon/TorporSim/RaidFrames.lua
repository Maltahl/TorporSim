-- TorporSim: raid frames replacement (F320; spec wow-forever-cleanroom/specs/plater-unit-frames.md, section 1 hands raid to F320).
-- One SecureGroupHeaderTemplate grid (8 groups x 5) of SecureUnitButtonTemplate buttons replaces CompactRaidFrameContainer, which the
-- swap helper parks (Swap.Park, F306: alpha 0, mouse off, hidden parent, events kept; switching back is a /reload, like F319).
-- All 40 buttons are made and styled once, out of combat (the startingIndex pre-create trick), so a raider joining mid-fight only
-- changes a button's "unit" attribute, set by the header's own secure code. Buttons reuse the F319 parts (UnitFrames.C / .kit):
-- health through MobHealth sinks, power bar, aggro border via the F295 compare reader. Dispel highlight (X15 dispel helper): the
-- AuraFilter container glow (HARMFUL|RAID_PLAYER_DISPELLABLE, presence drawn by the client, no Lua read) aimed at the button's unit
-- out of combat; a unit change in combat turns that glow off until combat ends, then it is re-aimed. Without containers: the
-- client's HARMFUL|RAID filter, presence only. No auto-dispel: a cast is always the player's click. Settings > Frames > Raid frames;
-- John tools (F300) at the bottom. On/off per account TorporSimDB.raidframes_on (new installs on, upgrades off); group-by per profile.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local RF = { buttons = {}, byUnit = {}, built = false }
ns.RaidFrames = RF

RF.W, RF.H, RF.GAP = 72, 36, 4
RF.GROUP_BY = { GROUP = { "GROUP", "1,2,3,4,5,6,7,8" }, CLASS = { "CLASS", "WARRIOR,PALADIN,DRUID,PRIEST,SHAMAN,MAGE,WARLOCK,ROGUE,HUNTER" },
    ROLE = { "ASSIGNEDROLE", "TANK,HEALER,DAMAGER,NONE" } }
RF.BY = { "GROUP", "CLASS", "ROLE" }
local BY_LABEL = { GROUP = "group", CLASS = "class", ROLE = "role" }
local DEF = { aggro = true, dispel = true, power = true }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function UF() return ns.UnitFrames end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
-- group-by lives in the F319 per-profile table (raidBy)
local function cfg() local c = UF().Cfg(); if not RF.GROUP_BY[c.raidBy] then c.raidBy = "GROUP" end; return c end
function RF.On() return acct().raidframes_on == true end
function RF.ReloadPending() return RF.pendingReload == true end
function RF.Buttons() return RF.buttons end
function RF.ButtonFor(unit) return RF.byUnit[unit] end

---------------------------------------------------------------- buttons
-- the dispel glow follows the button's unit: aimed out of combat, off in combat until it can be re-aimed
local function aim(b)
    local g = b.glowC
    if not g then return end
    if b.unit and not combat() then pcall(g.SetUnit, g, b.unit); pcall(g.Show, g); b.glow = g
    else pcall(g.Hide, g); b.glow = nil end
end
function RF.SetUnit(b, unit)
    if type(unit) ~= "string" then unit = nil end
    if b.unit and RF.byUnit[b.unit] == b then RF.byUnit[b.unit] = nil end
    b.unit = unit
    if unit then RF.byUnit[unit] = b end
    aim(b)
    if unit then UF().Refresh(b) end
end

local function style(b)
    local K = UF().kit
    b.def, b.key = DEF, "raid"
    b:SetSize(RF.W, RF.H)
    pcall(b.RegisterForClicks, b, "AnyUp")
    local bg = K.tex(b, "BACKGROUND", K.col("track")); bg:SetAllPoints()
    b.edges = K.edges(b)
    b.health = K.bar(b)
    b.health:SetPoint("TOPLEFT"); b.health:SetPoint("BOTTOMRIGHT", 0, 5)
    b.power = K.bar(b, 4)
    b.power:SetPoint("BOTTOMLEFT"); b.power:SetPoint("BOTTOMRIGHT")
    b.name = K.text(b.health, "GameFontHighlightSmall", "TOPLEFT", 3, -3)
    b.name:SetPoint("RIGHT", b.health, "RIGHT", -2, 0)
    b.hpText = K.text(b.health, "GameFontHighlightSmall", "BOTTOMRIGHT", -2, 2)
    for _, fs in ipairs({ b.name, b.hpText }) do fs:SetShadowColor(0, 0, 0, 1); fs:SetShadowOffset(1, -1) end -- white text on a priest's white bar
    b.dispel = K.tex(b, "OVERLAY", K.col("dispel")) -- a ring over the edges (the bars, child frames, cover its middle)
    b.dispel:SetPoint("TOPLEFT", -3, 3); b.dispel:SetPoint("BOTTOMRIGHT", 3, -3); b.dispel:SetAlpha(0.8); b.dispel:Hide()
    b:HookScript("OnAttributeChanged", function(self, k, v) if k == "unit" then RF.SetUnit(self, v) end end)
    RF.SetUnit(b, b:GetAttribute("unit"))
end

function RF.RefreshAll() for _, b in ipairs(RF.buttons) do if b.unit then UF().Refresh(b) end end end

---------------------------------------------------------------- header (secure: attributes out of combat only)
local function groupAttrs(h)
    local g = RF.GROUP_BY[cfg().raidBy]
    h:SetAttribute("groupBy", g[1]); h:SetAttribute("groupingOrder", g[2])
end
-- -> "applied" | "queued" | false (unknown value)
function RF.SetGroupBy(by)
    if not RF.GROUP_BY[by] then return false end
    cfg().raidBy = by
    if not RF.built then return "applied" end
    if combat() then RF.pendingApply = true; return "queued" end
    groupAttrs(RF.header)
    return "applied"
end

local INIT = ("self:SetWidth(%d) self:SetHeight(%d) self:SetAttribute('*type1', 'target') self:SetAttribute('*type2', 'togglemenu')"):format(RF.W, RF.H)
local SPOT = { "TOPLEFT", "TOPLEFT", 24, -200 }
function RF.Build()
    if RF.built then return true end
    if combat() then RF.pendingBuild = true; return false end
    if not (UF() and UF().kit) then return false end
    RF.pendingBuild = nil
    local h = _G.CreateFrame("Frame", "TorporSimRaidHeader", _G.UIParent, "SecureGroupHeaderTemplate")
    RF.header = h
    h:SetPoint(SPOT[1], _G.UIParent, SPOT[2], SPOT[3], SPOT[4])
    h:SetSize(8 * (RF.W + RF.GAP), 5 * (RF.H + RF.GAP))
    for _, a in ipairs({ { "template", "SecureUnitButtonTemplate" }, { "initialConfigFunction", INIT }, { "point", "TOP" },
        { "yOffset", -RF.GAP }, { "columnAnchorPoint", "LEFT" }, { "columnSpacing", RF.GAP }, { "maxColumns", 8 }, { "unitsPerColumn", 5 },
        { "sortMethod", "INDEX" }, { "showRaid", true }, { "showParty", false }, { "showPlayer", true } }) do h:SetAttribute(a[1], a[2]) end
    groupAttrs(h)
    -- pre-create all 40 buttons now: spare (fake) units, solo included, then back to the real roster
    h:SetAttribute("showSolo", true); h:SetAttribute("startingIndex", -39); h:Show()
    h:SetAttribute("startingIndex", 1); h:SetAttribute("showSolo", false)
    for i = 1, 40 do
        local b = h:GetAttribute("child" .. i)
        if type(b) == "table" and b ~= h then RF.buttons[#RF.buttons + 1] = b; style(b) end
    end
    local W = ns.Swap
    if W and W.Park then W.Park(_G.CompactRaidFrameContainer) end
    RF.built = true
    local A = ns.Arrange
    if A and A.parts and A.Attach then
        if not A.parts.raid_frames then
            A.parts.raid_frames = { key = "raid_frames", name = "Raid frames", mod = "RaidFrames", w = 8 * (RF.W + RF.GAP), h = 5 * (RF.H + RF.GAP),
                grow = "CENTER", def = SPOT, secure = true }
            A.ORDER[#A.ORDER + 1] = "raid_frames"
        end
        pcall(A.Attach, "raid_frames", h)
    end
    RF.Rebuild()
    if ns.ClickCast then ns.ClickCast.Apply() end -- F321: click-cast attributes on the 40 buttons
    local CT = _G.C_Timer
    if CT and CT.NewTicker and not RF.ticker then RF.ticker = CT.NewTicker(UF().TICK, function() pcall(RF.Tick) end) end
    return true
end

-- container glows, one per button (client with aura containers, out of combat); stale ones re-aimed
function RF.Rebuild()
    if not RF.built or combat() then return end
    local AF = ns.AuraFilter
    if not (AF and AF.HasContainers and AF.HasContainers()) then return end
    for _, b in ipairs(RF.buttons) do
        if not b.glowC then b.glowC = AF.DispelGlow(b.health, false, b.unit) or nil end
        if not b.glow then aim(b) end
        UF().C.dispel(b)
    end
end

-- range alpha (shared F319 rule, secret-safe)
function RF.Tick() for _, b in ipairs(RF.buttons) do if b.unit and b:IsShown() then UF().Range(b, b.unit) end end end

---------------------------------------------------------------- on/off, events
function RF.SetOn(v)
    acct().raidframes_on = v and true or false
    if v then RF.pendingReload = nil; return RF.Build() end
    if RF.built then RF.pendingReload = true end
    if RF.Paint then pcall(RF.Paint) end
    return true
end

function RF.OnEvent(e, a1)
    if e == "ADDON_LOADED" and a1 == "TorporSim" then
        local a = acct()
        if a.raidframes_on == nil then a.raidframes_on = a.lastSeenVersion == nil end -- new install: on
    elseif e == "PLAYER_LOGIN" then if RF.On() then RF.Build() end
    elseif e == "PLAYER_REGEN_ENABLED" then
        if RF.pendingBuild and RF.On() then RF.Build() end
        if RF.pendingApply and RF.built then RF.pendingApply = nil; groupAttrs(RF.header) end
        RF.Rebuild()
        if RF.Paint then pcall(RF.Paint) end
    elseif not RF.built or e == "PLAYER_REGEN_DISABLED" then return
    elseif e:find("^UNIT_") then local b = RF.byUnit[a1]; if b then UF().OnUnitEvent(b, e, a1) end
    else RF.RefreshAll() end -- GROUP_ROSTER_UPDATE, PLAYER_ENTERING_WORLD, PARTY_LEADER_CHANGED
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED",
            "GROUP_ROSTER_UPDATE", "PARTY_LEADER_CHANGED", "UNIT_HEALTH", "UNIT_MAXHEALTH", "UNIT_POWER_UPDATE", "UNIT_MAXPOWER",
            "UNIT_DISPLAYPOWER", "UNIT_NAME_UPDATE", "UNIT_CONNECTION", "UNIT_FLAGS", "UNIT_AURA", "UNIT_THREAT_SITUATION_UPDATE" }) do
            pcall(f.RegisterEvent, f, e)
        end
        f:SetScript("OnEvent", function(_, e, a1) RF.OnEvent(e, a1) end)
        RF.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Frames > Raid frames
function RF.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Raid frames")
    local dy = y - 34
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptRF_on", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, dy)
    local t = cb.Text or _G.TorporSimOptRF_onText
    if t then t:SetText("TorporSim raid frames (replace Blizzard's raid frames)") end
    cb.tooltipText = "A 40-player grid with dispel highlight. Switching back to Blizzard's raid frames needs a reload."
    cb:SetScript("OnClick", function(self) RF.SetOn(self:GetChecked() and true or false) end)
    local note = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 48, dy - 26)
    function RF.Paint()
        cb:SetChecked(RF.On())
        note:SetText(RF.ReloadPending() and "Off after a reload: Blizzard's raid frames come back then." or "Needs a reload to switch back to Blizzard's raid frames.")
    end
    cb:SetScript("OnShow", function() RF.Paint() end)
    RF.Paint()
    dy = dy - 52
    local Tm = ns.Theme
    if Tm and Tm.Button then
        local gb
        gb = Tm.Button(parent, "Sort raid by: " .. BY_LABEL[cfg().raidBy], 180, function()
            local cur, nxt = cfg().raidBy, RF.BY[1]
            for i, k in ipairs(RF.BY) do if k == cur then nxt = RF.BY[i % #RF.BY + 1] end end
            if RF.SetGroupBy(nxt) == "queued" then say("Raid sort changes after combat.") end
            gb:SetText("Sort raid by: " .. BY_LABEL[nxt])
        end)
        gb:SetPoint("TOPLEFT", 32, dy)
        local mb = Tm.Button(parent, "Move raid frames", 150, function()
            local A = ns.Arrange
            if A and A.Enter then local ok, why = A.Enter(); if not ok then say(why or "not now") end end
        end)
        mb:SetPoint("LEFT", gb, "RIGHT", 12, 0)
        mb.tip = "Opens arrange mode (/tsim arrange); raid frames move out of combat only."
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a click or a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("raidframes.status", { kind = "read", desc = "TorporSim raid frames: on, reload pending, sort, raiders shown",
        returns = "{ on, reload_pending, built, group_by, shown }",
        run = function()
            local n = 0
            for _ in pairs(RF.byUnit) do n = n + 1 end
            return { on = RF.On(), reload_pending = RF.ReloadPending(), built = RF.built, group_by = cfg().raidBy, shown = n }
        end })
    Tools.Register("raidframes.set_on", { kind = "action", desc = "Turn TorporSim raid frames on (now) or off (Blizzard's come back after a reload)",
        args = { on = { type = "boolean", req = true } }, run = function(a) RF.SetOn(a.on); return true end })
    Tools.Register("raidframes.set_group_by", { kind = "action", desc = "Sort the raid frames by group, class or role (after combat when in combat)",
        args = { by = { type = "enum", req = true, values = RF.BY } }, run = function(a) return RF.SetGroupBy(a.by) end })
    Tools.Register("raidframes.unlock", { kind = "action", desc = "Open arrange mode to move the raid frames",
        run = function() local A = ns.Arrange; local ok, why = A and A.Enter and A.Enter(); if not ok then error(why or "arrange mode missing", 0) end; return true end })
end

return RF
