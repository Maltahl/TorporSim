-- Scout.lua (F263, spec naowh-scout.md s9): armor cut, immunities, tameable, taught ranks, alert once, secrets, held key, no refresh.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function guid(id) return "Creature-0-1-2-3-" .. id .. "-00AA" end

local DATA = {
    mech = { [1] = "Stun", [2] = "Fear", [4] = "Infected", [8] = "Bleed" },
    creatures = {
        [100] = { armor = 3000, mech = 3, school = 0, tame = true, tl = 20, fam = "Cat",
            spells = { { id = 11, rank = 1 }, { id = 12, rank = 2 }, { id = 21 }, { id = 99 } } },
        [101] = { mech = 4, school = 0, tame = true, tl = 70, fam = "Cat" },
        [102] = { school = 32 },
    },
    beasts = { [100] = { { ab = "Bite", rank = 4 }, { ab = "Claw", rank = 2 }, { ab = "Dash", rank = 1 } } },
}
local NAMES = { [11] = "Fireblast", [12] = "Fireblast", [21] = "Slow" } -- 99: no name from the client
local env, SC, ns, shown

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB = { settings = o.settings or { scoutOn = true } }
    _G.InCombatLockdown = function() return Mock.combat end
    _G.C_Spell = { GetSpellName = function(id) return NAMES[id] end, GetSpellTexture = function(id) return 100 + id end }
    env = { guid = guid(100), level = 20, class = "normal", pet = { Bite = 3, Claw = 2 }, shift = false }
    _G.UnitGUID = function() return env.guid end
    _G.UnitLevel = function(u) if u == "player" then return 20 end; return env.level end
    _G.UnitClassification = function() return env.class end
    _G.UnitCanAttack = function() return true end
    _G.IsShiftKeyDown = function() return env.shift end
    _G.IsAltKeyDown, _G.IsControlKeyDown = function() return false end, function() return false end
    ns = Mock.load("Settings", "Tools", "Scout")
    SC = ns.Scout
    SC.SetData(DATA)
    SC.SetPetRank(function(ab) return env.pet[ab] end)
    shown = 0
end

function T.test_armor_cut_formula_capped_75()
    setup()
    eq(string.format("%.0f", SC.ArmorCut(400, 60)), "7", "400 armor vs 60") -- 400/(400+400+5100)=6.8%
    eq(string.format("%.1f", SC.ArmorCut(5900, 60)), "51.8", "5900 armor")
    eq(SC.ArmorCut(900000, 60), 75, "cap")
    eq(SC.ArmorCut(0, 60), 0, "none")
end

function T.test_unknown_level_world_boss_63()
    setup()
    eq(SC.LevelFor(-1, "worldboss", 40), 63)
    eq(SC.LevelFor(-1, "elite", 40), 50, "player + 10")
    eq(SC.LevelFor(0, "normal", 33), 43)
    eq(SC.LevelFor(25, "normal", 33), 25)
end

function T.test_immunities_only_player_mechanics()
    setup()
    local l = SC.Immunities(1 + 2 + 4 + 8, 32 + 4)
    local s = table.concat(l, ",")
    assert(s:find("Stun") and s:find("Fear") and s:find("Bleed"), s)
    assert(not s:find("Infected"), "not a player effect: " .. s)
    assert(s:find("Shadow") and s:find("Fire"), s)
    eq(#SC.Immunities(0, 0), 0)
end

function T.test_tameable_above_level_red()
    setup()
    local t, red = SC.TameText(DATA.creatures[101], 20)
    assert(t:find("tameable at 70") and red, t)
    local t2, red2 = SC.TameText(DATA.creatures[100], 20)
    assert(t2:find("Tameable") and not red2, t2)
    local t3, red3 = SC.TameText(DATA.creatures[100], nil)
    assert(red3 and t3:find("not at your level"), t3)
    eq(SC.TameText(DATA.creatures[102], 20), nil, "not tameable")
end

function T.test_higher_rank_green_only_if_pet_has_ability()
    setup()
    local rows = SC.Taught(DATA.beasts[100], env.pet)
    eq(rows[1].state, "higher", "Bite 4 over 3")
    eq(rows[2].state, "known", "Claw 2 = 2")
    eq(rows[3].state, "new", "Dash: pet has none, not higher")
    eq(SC.AnyHigher(rows), true)
    eq(SC.AnyHigher({ rows[3] }), false)
end

function T.test_alert_once_per_spell_per_session()
    setup()
    local toasts = {}
    SC.SetToast(function(line) toasts[#toasts + 1] = line end)
    _G.UnitClass = function() return "Hunter", "HUNTER" end
    eq(SC.Alert("target"), true)
    eq(SC.Alert("target"), false, "second sighting")
    eq(#toasts, 1)
    -- a new spell (Dash 1 is not higher) -> still once; a different beast with Bite 4 only: already alerted
    DATA.creatures[103] = { tame = true, tl = 10 }; DATA.beasts[103] = { { ab = "Bite", rank = 4 } }
    env.guid = guid(103)
    eq(SC.Alert("target"), false, "same spell Bite 4 already alerted")
    DATA.beasts[103] = { { ab = "Bite", rank = 5 } }
    eq(SC.Alert("target"), true, "Bite 5 is a new spell")
    _G.UnitClass = function() return "Mage", "MAGE" end
    DATA.beasts[103] = { { ab = "Bite", rank = 6 } }
    eq(SC.Alert("target"), false, "hunters only")
    DATA.creatures[103], DATA.beasts[103] = nil, nil
end

function T.test_hidden_creature_id_adds_nothing()
    setup()
    env.guid = Mock.SECRET
    eq(#SC.Lines("mouseover", true), 0)
    env.guid = nil
    eq(#SC.Lines("mouseover", true), 0)
    env.guid = guid(555) -- unknown creature: nothing, no error
    eq(#SC.Lines("mouseover", true), 0)
end

function T.test_hidden_level_gives_abilities_only()
    setup()
    env.level = Mock.SECRET
    local l = SC.Lines("mouseover", true)
    local s = ""
    for _, x in ipairs(l) do s = s .. x[1] .. "\n" end
    assert(s:find("Fireblast"), s)
    assert(not s:find("cut"), "no armor cut without a level: " .. s)
end

local function tooltip()
    local tip = { lines = {}, setunit = 0, refresh = 0 }
    function tip:AddLine(t, r, g, b) self.lines[#self.lines + 1] = t end
    function tip:GetUnit() return "Cat", "mouseover" end
    function tip:SetUnit() self.setunit = self.setunit + 1 end
    function tip:RefreshData() self.refresh = self.refresh + 1 end
    function tip:Show() end
    function tip:IsForbidden() return false end
    return tip
end

local function withTip(body)
    local tip = tooltip()
    _G.GameTooltip = tip
    _G.hooksecurefunc = function(o, name, fn)
        if type(o) ~= "table" then return end
        local orig = o[name]
        o[name] = function(...) local r = orig(...); fn(...); return r end
    end
    local ok, err = pcall(body, tip)
    _G.GameTooltip, _G.hooksecurefunc = nil, nil
    if not ok then error(err, 0) end
end

function T.test_details_only_while_key_held()
    setup()
    withTip(function(tip)
        SC.Hook()
        tip:SetUnit("mouseover")
        local n0 = #tip.lines
        assert(n0 >= 1 and n0 <= 2, "summary only: " .. n0)
        tip.lines = {}
        env.shift = true
        tip:SetUnit("mouseover")
        assert(#tip.lines > n0, "details with the key: " .. #tip.lines)
        local all = table.concat(tip.lines, "\n")
        assert(all:find("|T", 1, true) and all:find("Fireblast") and not all:find("Slow\n.*Slow"), all)
        tip.lines = {}
        SC.SetOn(false)
        tip:SetUnit("mouseover")
        eq(#tip.lines, 0, "off adds nothing")
    end)
end

function T.test_never_refreshes_unit_tooltip()
    setup()
    withTip(function(tip)
        SC.Hook()
        tip:SetUnit("mouseover")
        eq(tip.setunit, 1)
        SC.OnModifier("LSHIFT")
        eq(tip.refresh, 0, "RefreshData")
        eq(tip.setunit, 1, "SetUnit again")
    end)
    local src = assert(io.open(Mock.addon_dir .. "/Scout.lua")):read("*a")
    assert(not src:find("[:%.]RefreshData") and not src:find("COMBAT_LOG"), "no refresh, no combat log")
end

function T.test_john_tools_read_and_toggle()
    setup()
    local r = ns.Tools.Call("scout.mob", {})
    eq(r.ok, true, "scout.mob: " .. tostring(r.err))
    eq(r.r.on, true)
    assert(r.r.lines and #r.r.lines >= 1, "lines")
    local ok = ns.Tools.Call("scout.set_on", { on = false })
    eq(ok.ok, true, tostring(ok.err))
    eq(SC.IsOn(), false)
    Mock.combat = true
    eq(ns.Tools.Call("scout.set_on", { on = true }).ok, false, "action refused in combat")
    eq(ns.Tools.Call("scout.mob", {}).ok, true, "read works in combat")
    Mock.combat = false
end

return T
