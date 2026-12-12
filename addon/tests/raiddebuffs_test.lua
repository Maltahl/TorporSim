-- RaidHelp.lua raid debuff row (F194, spec naowh-raid-debuffs.md s9): the client's aura container draws the live debuffs;
-- addon code only builds it (out of combat, not while auras are secret) and fades the row.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local made, frames, events, diag
local function obj(kind)
    local f = { kind = kind, pts = {}, shown = true, alpha = 1, scripts = {}, ev = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function(self, ...) t["_" .. k] = { ... } end end end })
    function f:SetPoint(...) self.pts[#self.pts + 1] = { ... } end
    function f:ClearAllPoints() self.pts = {} end
    function f:SetAlpha(a) self.alpha = a end
    function f:GetAlpha() return self.alpha end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetShown(v) self.shown = v and true or false end
    function f:RegisterEvent(e) self.ev[e] = true; events[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:CreateTexture() local t = obj("Texture"); return t end
    function f:SetVertexColor(...) self.color = { ... } end
    function f:SetDesaturated(v) self.desat = v end
    return f
end
local function setup(char, over)
    Mock.reset()
    made, frames, events, diag = {}, {}, {}, {}
    over = over or {}
    _G.TorporSimCharDB = { raid_debuffs = char }
    _G.InCombatLockdown = function() return over.combat or false end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return over.secret or false end }
    _G.C_AddOns = { LoadAddOn = function() return true end }
    _G.C_Spell = { GetSpellTexture = function(id) return 1000 + id end }
    _G.UIParent = obj("Frame"); _G.TargetFrame = obj("Frame")
    _G.UnitExists = function() return true end
    _G.UnitCanAttack = function() if over.hostileSecret then return Mock.SECRET end return over.hostile ~= false end
    _G.IsInInstance = function() return over.inst ~= "none", over.inst or "raid" end
    _G.IsInGroup = function() return over.group ~= false end
    _G.CreateFrame = function(kind, _, _, template)
        if kind == "AuraContainer" then
            if over.containerFails then error("no such frame type") end
            local c = obj(kind); c.template = template; c.slots = {}
            function c:AddAuraSlot(key, filter, opts) self.slots[#self.slots + 1] = { key = key, filter = filter, opts = opts } end
            function c:SetEnabled(v) self.enabled = v end
            function c:SetUnit(u) self.unit = u end
            made[#made + 1] = c
            return c
        end
        local f = obj(kind); frames[#frames + 1] = f
        return f
    end
    local ns = Mock.load("Secrets", "RaidHelp")
    ns.Diagnostics = { Record = function(m) diag[#diag + 1] = m end }
    ns.Secrets.HasAura = function() return nil end -- the boss1 uptime sensors: their own test below
    return ns.RaidHelp.Debuffs, ns
end
local function fire(RD, e) RD.OnEvent(e) end

function T.test_off_builds_nothing()
    local RD = setup({ on = false })
    RD.Apply()
    assert(#made == 0, "no container while off")
    for e in pairs(RD.frame and RD.frame.ev or {}) do error("event registered while off: " .. e) end
end

function T.test_slot_per_family_ids()
    local RD = setup({ on = true })
    RD.Apply()
    local fams = {}
    for _, c in ipairs(made) do
        assert(c.template == "CustomAuraContainerTemplate" and c.unit == "target")
        assert(#c.slots == 1 and c.slots[1].filter == "HARMFUL")
        fams[c.slots[1].key] = c.slots[1].opts.candidateFilters.includeSpellIDs
    end
    assert(fams.armorSunder and #fams.armorSunder == 16, "Sunder: every id with the name")
    assert(fams.faerie and #fams.faerie == 15 and fams.curseShadow[1] == 402791)
    assert(fams.thunder and fams.demoRoar and fams.armorExpose and fams.curseReck and fams.curseElements)
    assert(RD.containers.hunterMark.enabled == false and RD.containers.faerie.enabled == true, "extra families are off by default")
end

function T.test_disabled_family_slot_disabled()
    local RD = setup({ on = true })
    RD.Apply()
    local n = #made
    _G.TorporSimCharDB.raid_debuffs.families.thunder = false
    RD.Apply()
    assert(#made == n, "slots are never removed or rebuilt")
    local th
    for _, c in ipairs(made) do if c.slots[1].key == "thunder" then th = c end end
    assert(th.enabled == false and not th.shown, "thunder slot disabled")
    local w = RD.Width()
    _G.TorporSimCharDB.raid_debuffs.families.thunder = true
    RD.Apply()
    assert(RD.Width() > w, "a disabled family takes no width")
end

function T.test_build_deferred_in_combat()
    local RD = setup({ on = true }, { combat = true })
    RD.Apply()
    assert(#made == 0, "0 container calls in combat")
    _G.InCombatLockdown = function() return false end
    fire(RD, "PLAYER_REGEN_ENABLED")
    assert(#made > 0, "built after combat")
end

function T.test_build_deferred_while_auras_secret()
    local RD = setup({ on = true }, { secret = true })
    RD.Apply()
    assert(#made == 0)
    fire(RD, "PLAYER_REGEN_ENABLED")
    assert(#made == 0, "still secret")
    _G.C_Secrets.ShouldAurasBeSecret = function() return false end
    fire(RD, "ADDON_RESTRICTION_STATE_CHANGED")
    assert(#made > 0)
end

function T.test_highlight_missing_look()
    local RD = setup({ on = true, flipMissing = true })
    RD.Apply()
    local ic = RD.icons.armorSunder
    assert(ic.tex.alpha == 1 and not ic.tex.desat and ic.edge.shown, "missing icon bright with red edge")
    local c = RD.containers.armorSunder
    local btn = obj("Button"); btn.Icon = obj("Texture")
    c.slots[1].opts.init(btn)
    assert(btn.ground and btn.ground.shown and btn.Icon.alpha < 1, "slot icon dim over an opaque ground")
    local RD2 = setup({ on = true })
    RD2.Apply()
    local ic2 = RD2.icons.armorSunder
    assert(ic2.tex.desat and ic2.tex.alpha < 1 and not ic2.edge.shown, "normal: missing icon dim and grey")
end

function T.test_fade_bg_in_raid_group()
    local RD = setup({ on = true, show = "raid" }, { inst = "pvp" })
    RD.Apply(); RD.Fade()
    assert(RD.frame.alpha == 0)
end

function T.test_fade_dungeon_group_rule()
    local RD = setup({ on = true, show = "group" }, { inst = "party" })
    RD.Apply(); RD.Fade()
    assert(RD.frame.alpha == 1)
    local RD2 = setup({ on = true, show = "raid" }, { inst = "party" })
    RD2.Apply(); RD2.Fade()
    assert(RD2.frame.alpha == 0, "a dungeon with show=raid hides")
end

function T.test_secret_hostility_keeps_alpha()
    local RD = setup({ on = true, show = "always" })
    RD.Apply(); RD.Fade()
    assert(RD.frame.alpha == 1)
    _G.UnitCanAttack = function() return Mock.SECRET end
    RD.frame.alpha = 0.5
    fire(RD, "PLAYER_TARGET_CHANGED")
    assert(RD.frame.alpha == 0.5, "unchanged")
end

function T.test_container_failure_degrades()
    local RD = setup({ on = true }, { containerFails = true })
    RD.Apply()
    assert(#diag == 1, "one diagnostics line, got " .. #diag)
    RD.Apply(); fire(RD, "PLAYER_REGEN_ENABLED")
    assert(#diag == 1 and RD.Unavailable(), "no further calls")
end

function T.test_uptime_line_from_presence_sensor()
    local RD, ns = setup({ on = true })
    RD.Apply()
    local up = { armorSunder = { true, true, true, false }, faerie = {} }
    local i = 0
    ns.Secrets.HasAura = function(unit, key)
        assert(unit == "boss1")
        local l = up[key]
        if not l then return false end
        if #l == 0 then return nil end
        return l[i]
    end
    fire(RD, "ENCOUNTER_START")
    for k = 1, 4 do i = k; RD.Sample() end
    fire(RD, "ENCOUNTER_END")
    local line = RD.UptimeLine()
    assert(line:find("Sunder Armor 75%", 1, true), line)
    assert(line:find("Faerie Fire unknown", 1, true), line)
end

return Mock.sandbox(T)
