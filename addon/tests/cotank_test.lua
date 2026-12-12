-- RaidHelp.lua co-tank frame (F258, spec naowh-combat-hud.md s4 "Co-tank frame" and s9): the other tank's health bar (secret values go
-- straight to the status bar) and debuff row (the client's aura container); click-to-target is a secure button built out of combat only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local made, frames, over
local function obj(kind)
    local f = { kind = kind, pts = {}, shown = true, alpha = 1, scripts = {}, ev = {}, attrs = {}, calls = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function(self, ...) t.calls[k] = { ... } end end end })
    function f:SetPoint(...) self.pts[#self.pts + 1] = { ... } end
    function f:ClearAllPoints() self.pts = {} end
    function f:SetAlpha(a) self.alpha = a end
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetShown(v) self.shown = v and true or false end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:RegisterUnitEvent(e, u) self.ev[e] = u end
    function f:UnregisterAllEvents() self.ev = {} end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:SetAttribute(k, v) if _G.InCombatLockdown() then error("protected: SetAttribute in combat") end self.attrs[k] = v end
    function f:SetMinMaxValues(a, b) self.min, self.max = a, b end
    function f:SetValue(v) self.value = v end
    function f:SetText(s) self.text = s end
    function f:CreateTexture() return obj("Texture") end
    function f:CreateFontString() return obj("FontString") end
    return f
end
local function setup(char, o)
    Mock.reset()
    made, frames, over = {}, {}, o or {}
    _G.TorporSimCharDB = { cotank = char }
    _G.InCombatLockdown = function() return over.combat or false end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return over.secret or false end }
    _G.C_AddOns = { LoadAddOn = function() return true end }
    _G.C_Spell = { GetSpellTexture = function(id) return 1000 + id end }
    _G.UIParent = obj("Frame")
    _G.IsInGroup = function() return over.group ~= false end
    _G.IsInRaid = function() return over.raid or false end
    _G.GetNumGroupMembers = function() return over.n or 3 end
    _G.UnitExists = function(u) return (over.units or {})[u] ~= nil end
    _G.UnitIsUnit = function(a, b) return a == b or (a == "player" and (over.units or {})[b] == "ME") or (b == "player" and (over.units or {})[a] == "ME") end
    _G.UnitGroupRolesAssigned = function(u) if u == "player" then return over.myRole or "NONE" end local r = (over.units or {})[u]; return r == "ME" and (over.myRole or "NONE") or r or "NONE" end
    _G.GetPartyAssignment = function(a, u) return over.mainTank == u end
    _G.GetShapeshiftFormID = function() return over.form end
    _G.UnitGUID = function(u) return (over.guid or {})[u] or ("G-" .. u) end
    _G.UnitName = function(u) return (over.names or {})[u] or ("Name-" .. u) end
    _G.UnitHealth = function() if over.combat then return Mock.SECRET end return 4000 end
    _G.UnitHealthMax = function() if over.combat then return Mock.SECRET end return 5000 end
    _G.C_UnitAuras = { GetPlayerAuraBySpellID = function(id) if over.fury == "secret" then return Mock.SECRET end if over.fury and id == 25780 then return { spellId = id } end end }
    _G.CreateFrame = function(kind, _, _, template)
        if kind == "AuraContainer" then
            if over.containerFails then error("no such frame type") end
            local c = obj(kind); c.template = template; c.slots = {}
            function c:AddAuraSlot(key, filter, opts) self.slots[#self.slots + 1] = { key = key, filter = filter, opts = opts } end
            function c:AddAuraGroup(key, opts) self.slots[#self.slots + 1] = { key = key, filter = opts.filter, opts = opts } end
            function c:SetEnabled(v) self.enabled = v end
            function c:SetUnit(u) self.unit = u end
            made[#made + 1] = c
            return c
        end
        local f = obj(kind); f.template = template; frames[#frames + 1] = f
        return f
    end
    local ns = Mock.load("Secrets", "RaidHelp")
    ns.Diagnostics = { Record = function() end }
    return ns.RaidHelp.CoTank, ns
end
local function regen() _G.InCombatLockdown = function() return false end; over.combat = false end

function T.test_off_builds_nothing()
    local CT = setup({ on = false }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    assert(CT.frame == nil and CT.button == nil and #made == 0, "nothing built while off")
end

function T.test_other_tank_by_role_or_main_tank_assignment_never_me()
    local CT = setup({ on = true }, { myRole = "TANK", raid = true, n = 4, units = { raid1 = "ME", raid2 = "HEALER", raid3 = "TANK", raid4 = "DAMAGER" } })
    assert(CT.OtherTank() == "raid3", "role TANK that is not me")
    CT = setup({ on = true }, { myRole = "TANK", raid = true, n = 3, units = { raid1 = "ME", raid2 = "DAMAGER", raid3 = "DAMAGER" }, mainTank = "raid3" })
    assert(CT.OtherTank() == "raid3", "Main Tank assignment counts")
    CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "HEALER", party2 = "DAMAGER" } })
    assert(CT.OtherTank() == nil, "nobody else tanks")
    CT = setup({ on = true }, { myRole = "TANK", raid = true, n = 2, units = { raid1 = "ME", raid2 = "HEALER" } })
    assert(CT.OtherTank() == nil, "my own raid slot is never the co-tank")
end

function T.test_cotank_only_when_i_tank()
    local u = { party1 = "TANK" }
    local CT = setup({ on = true }, { myRole = "DAMAGER", units = u })
    assert(CT.Tanking() == false, "no tank role, no form")
    CT = setup({ on = true }, { myRole = "NONE", form = 5, units = u }); assert(CT.Tanking() == true, "bear form")
    CT = setup({ on = true }, { myRole = "NONE", form = 8, units = u }); assert(CT.Tanking() == true, "dire bear form")
    CT = setup({ on = true }, { myRole = "NONE", form = 18, units = u }); assert(CT.Tanking() == true, "defensive stance")
    CT = setup({ on = true }, { myRole = "NONE", form = 17, units = u }); assert(CT.Tanking() == false, "battle stance")
    CT = setup({ on = true }, { myRole = "TANK", units = u }); assert(CT.Tanking() == true, "tank role")
    CT = setup({ on = true }, { myRole = "NONE", fury = true, units = u }); assert(CT.Tanking() == true, "Righteous Fury")
    -- hidden while I do not tank: frame alpha 0, nothing else touched
    CT = setup({ on = true }, { myRole = "DAMAGER", units = u })
    CT.Apply()
    assert(not CT.frame or CT.frame.alpha == 0, "frame hidden when I do not tank")
end

function T.test_righteous_fury_last_answer_stands_while_auras_secret()
    local CT = setup({ on = true }, { myRole = "NONE", fury = true, units = { party1 = "TANK" } })
    assert(CT.Tanking() == true)
    over.fury = "secret"; over.secret = true
    assert(CT.Tanking() == true, "secret aura read keeps the last answer")
    over.secret = false; over.fury = nil
    assert(CT.Tanking() == false, "readable again: no fury")
end

function T.test_secure_build_deferred_in_combat()
    local CT = setup({ on = true }, { myRole = "TANK", combat = true, units = { party1 = "TANK" } })
    CT.Apply()
    assert(CT.frame == nil and CT.button == nil and #made == 0, "no secure button and no container made in combat")
    regen()
    CT.OnEvent("PLAYER_REGEN_ENABLED")
    local btn = CT.button
    assert(btn and btn.template and btn.template:find("SecureUnitButtonTemplate"), "secure unit button")
    assert(btn.attrs.unit == "party1" and btn.attrs.type1 == "target", "click targets the co-tank")
    assert(#made == 1 and made[1].unit == "party1" and made[1].template == "CustomAuraContainerTemplate")
end

function T.test_unit_change_in_combat_waits_for_regen()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    assert(CT.button.attrs.unit == "party1")
    over.units = { party2 = "TANK" }; over.combat = true
    CT.OnEvent("GROUP_ROSTER_UPDATE") -- must not call SetAttribute (the stub raises in combat)
    assert(CT.button.attrs.unit == "party1", "unit kept until combat ends")
    regen()
    CT.OnEvent("PLAYER_REGEN_ENABLED")
    assert(CT.button.attrs.unit == "party2" and made[1].unit == "party2", "re-aimed after combat")
end

function T.test_health_secret_goes_straight_to_the_bar()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    over.combat = true
    CT.OnEvent("UNIT_HEALTH", "party1") -- reads secret health and max; any arithmetic or compare raises
    assert(rawequal(CT.bar.value, Mock.SECRET) and rawequal(CT.bar.max, Mock.SECRET), "same secret objects handed to the bar")
    assert(CT.bar.min == 0)
end

function T.test_in_combat_hide_is_alpha_only()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    assert(CT.frame.alpha == 1)
    over.myRole = "DAMAGER"; over.combat = true
    local shown = CT.frame.shown
    CT.OnEvent("GROUP_ROSTER_UPDATE") -- Hide/Show of a secure frame would be blocked; alpha is safe
    assert(CT.frame.alpha == 0 and CT.frame.shown == shown, "alpha 0, not Hide")
end

function T.test_debuff_row_one_group_skips_harmless_limit_icons()
    local CT = setup({ on = true, maxIcons = 4 }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    local c = made[1]
    assert(#c.slots == 1 and c.slots[1].filter == "HARMFUL", "a single filter group spans the whole row")
    local o = c.slots[1].opts
    assert(o.maxCount == 4, "icon limit from the setting spans the group")
    local ex = {}
    for _, id in ipairs(o.candidateFilters.excludeSpellIDs or {}) do ex[id] = true end
    for _, id in ipairs({ 6788, 11196, 15007, 25771 }) do assert(ex[id], "harmless debuff " .. id .. " is excluded") end
end

function T.test_missing_container_marks_unavailable_and_keeps_bar()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" }, containerFails = true })
    CT.Apply()
    assert(CT.Unavailable() == true, "marked unavailable")
    assert(CT.bar, "health bar still works without the debuff row")
end

function T.test_anchor_falls_back_to_screen()
    local CT = setup({ on = true, anchor = "NoSuchFrame" }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    assert(CT.frame.pts[1] and CT.frame.pts[1][2] == _G.UIParent, "anchored to the screen when the named frame is missing")
end

function T.test_john_tools_registered_and_safe()
    local _, ns = setup({ on = false }, { myRole = "TANK", units = { party1 = "TANK" } })
    ns = Mock.load("Json", "Settings", "Secrets", "RaidHelp", "Tools")
    local TL = ns.Tools
    local st, set = TL.reg["cotank.state"], TL.reg["cotank.set"]
    assert(st and st.kind == "read" and set and set.kind == "action", "state is a read, set a safe action")
    assert(not TL.ProtectedName("cotank.set") and not TL.ProtectedName("cotank.state"))
    local r = TL.Call("cotank.state", {})
    assert(r.ok, tostring(r.err))
    local r2 = TL.Call("cotank.set", { on = true })
    assert(r2.ok, tostring(r2.err))
    assert(_G.TorporSimCharDB.cotank.on == true, "setting written")
end

function T.test_hidden_out_of_combat_when_off_or_not_tanking()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply(); assert(CT.frame.shown)
    over.myRole = "DAMAGER"; CT.OnEvent("PLAYER_ROLES_ASSIGNED")
    assert(CT.frame.shown == false and CT.button.attrs.unit == "party1" or CT.frame.shown == false, "hidden, not only faded")
    over.myRole = "TANK"; CT.OnEvent("PLAYER_ROLES_ASSIGNED"); assert(CT.frame.shown)
    _G.TorporSimCharDB.cotank.on = false; CT.Apply()
    assert(CT.frame.shown == false, "off hides")
end
function T.test_off_in_combat_hides_after_regen()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    over.combat = true; _G.TorporSimCharDB.cotank.on = false; CT.Apply()
    assert(CT.frame.shown, "cannot hide in combat")
    regen(); CT.OnEvent("PLAYER_REGEN_ENABLED")
    assert(CT.frame.shown == false, "hidden at regen")
end
function T.test_righteous_fury_change_reapplies()
    local CT = setup({ on = true }, { myRole = "NONE", units = { party1 = "TANK" } })
    CT.Apply(); assert(CT.frame == nil or CT.frame.alpha == 0)
    over.fury = true; CT.OnEvent("UNIT_AURA", "player")
    assert(CT.frame and CT.frame.shown and CT.frame.alpha == 1, "fury gained: frame shows")
end
function T.test_same_token_new_player_reaims()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" }, guid = { party1 = "A" }, names = { party1 = "Ann" } })
    CT.Apply(); assert(CT.name.text == "Ann")
    over.guid.party1 = "B"; over.names.party1 = "Bob"; CT.OnEvent("GROUP_ROSTER_UPDATE")
    assert(CT.name.text == "Bob", "label follows the new player")
end
function T.test_cotank_leaves_in_combat_fades()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    CT.Apply()
    over.units = { party2 = "TANK" }; over.combat = true; CT.OnEvent("GROUP_ROSTER_UPDATE")
    assert(CT.frame.alpha == 0, "stale token faded")
    regen(); CT.OnEvent("PLAYER_REGEN_ENABLED")
    assert(CT.frame.alpha == 1 and CT.button.attrs.unit == "party2")
end
function T.test_unknown_answers_are_not_a_tank()
    local CT = setup({ on = true }, { myRole = "TANK", units = { party1 = "TANK" } })
    _G.UnitIsUnit = function() error("boom") end
    assert(CT.OtherTank() == nil, "UnitIsUnit failure is unknown, not 'not me'")
    _G.UnitIsUnit = function() return false end
    _G.UnitGroupRolesAssigned = function(u) if u == "player" then return "TANK" end return Mock.SECRET end
    assert(CT.OtherTank() == nil, "secret role is skipped")
end

return T
