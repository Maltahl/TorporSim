-- GearSets.lua Fish section (F271): one-key fishing: one protected step per click (gear, lure, cast), reel on the bobber, temp CVars removed,
-- skill + gear/lure bonus readout, cast-without-lure option, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local POLE, LURE_LOW, LURE_HIGH = 6256, 6529, 6533 -- Fishing Pole, a +25 lure, the +100 lure
-- fake client: worn slots, bag counts, CVars, combat, enchant; returns ns, F, world
local TOUCHED = { "InCombatLockdown", "GetInventoryItemID", "GetItemCount", "C_Item", "GetProfessions", "GetProfessionInfo", "UnitGUID", "GetCVar",
    "C_CVar", "C_EquipmentSet", "SetOverrideBindingClick", "SetOverrideBinding", "ClearOverrideBindings", "TorporSimCharDB", "print" }
local saved = {}
for _, k in ipairs(TOUCHED) do saved[k] = { _G[k] } end
local function restore() for _, k in ipairs(TOUCHED) do _G[k] = saved[k][1] end end
local function world(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    local w = { worn = o.worn or {}, bag = o.bag or {}, cvars = {}, temp = {}, combat = false, enchant = o.enchant or false, skill = o.skill or 100, mod = o.mod or 0,
        sets = {}, soft = nil, bindings = {}, cleared = {}, chat = {}, gamepad = o.gamepad }
    _G.InCombatLockdown = function() return w.combat end
    _G.GetInventoryItemID = function(_, slot) return w.worn[slot] end
    _G.GetItemCount = function(id) return w.bag[id] or 0 end
    _G.C_Item = { GetItemCount = function(id) return w.bag[id] or 0 end, GetWeaponEnchantInfo = function() return w.enchant, 600000, 0, 0 end,
        IsUsableItem = function() return true end }
    _G.GetProfessions = function() return nil, nil, nil, 7 end
    _G.GetProfessionInfo = function() return "Fishing", 1, w.skill, 300, 0, 0, 356, w.mod end
    _G.UnitGUID = function(u) return u == "softinteract" and w.soft or nil end
    _G.GetCVar = function(k) return w.cvars[k] end
    _G.C_CVar = { SetTempCVar = function(k, v) w.temp[k] = v; return true end, RemoveTempCVar = function(k) w.temp[k] = nil end }
    _G.C_EquipmentSet = { GetEquipmentSetID = function(n) return w.sets[n] end }
    _G.SetOverrideBindingClick = function(_, _, key, btn) w.bindings[key] = btn end
    _G.SetOverrideBinding = function(_, _, key, cmd) w.bindings[key] = cmd end
    _G.ClearOverrideBindings = function() w.bindings = {}; w.cleared[#w.cleared + 1] = true end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "GearSets")
    if o.set then w.sets[o.set] = 1; ns.GearSets.Fish.SetGearSet(o.set) end
    local F = ns.GearSets.Fish
    F.Reset()
    return ns, F, w
end
local function btn()
    local b = { a = {} }
    function b:SetAttribute(k, v) self.a[k] = v end
    function b:GetAttribute(k) return self.a[k] end
    return b
end
local BOB = "GameObject-0-1-2-3-35591-0000AB"

function T.test_press_equips_gear_first_then_lure_then_cast()
    local _, F, w = world({ bag = { [POLE] = 1, [LURE_LOW] = 3 }, skill = 100 })
    local b = btn()
    eq(F.PreClick(b), "gear", "no pole on")
    eq(b.a.type, "macro"); assert(tostring(b.a.macrotext):find("equip", 1, true), "equip macro")
    w.worn[16] = POLE
    F.st.requested = nil -- an equipment change clears the one request
    eq(F.PreClick(b), "lure", "pole on, unlured")
    assert(tostring(b.a.macrotext):find("16", 1, true), "applied to the main hand")
    w.enchant = true
    F.st.lureAt = -10
    eq(F.PreClick(b), "cast", "lured")
    eq(b.a.type, "spell")
end

function T.test_gear_request_made_once_until_equipment_changes()
    local _, F, w = world({ bag = { [POLE] = 1 } })
    local b = btn()
    eq(F.PreClick(b), "gear")
    eq(F.PreClick(b), nil, "second press: no jam, nothing to do")
    eq(b.a.type, nil)
    F.OnEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    eq(F.PreClick(b), nil, "an equipment event while the set is not on does not re-arm it")
    F.OnEvent("BAG_UPDATE_DELAYED")
    eq(F.PreClick(b), "gear", "a bag change allows one more request")
end

function T.test_best_lure_respects_required_skill()
    local _, F = world()
    local have = { [LURE_LOW] = 1, [LURE_HIGH] = 1 }
    eq(F.BestLure(100, have).id, LURE_HIGH)
    local low = F.BestLure(0, have)
    assert(low and low.bonus < F.BestLure(100, have).bonus, "skill 0 takes a lure it may use")
    eq(F.BestLure(100, {}), nil, "no lure in the bags")
end

function T.test_lure_skipped_after_three_misses()
    local _, F, w = world({ bag = { [POLE] = 1, [LURE_HIGH] = 2, [LURE_LOW] = 1 }, worn = { [16] = POLE } })
    local b = btn()
    for i = 1, 3 do
        eq(F.PreClick(b), "lure"); eq(F.LastLure(), LURE_HIGH)
        F.st.lureAt = -10 -- settle time passed, enchant still absent: a miss on the next press
    end
    eq(F.PreClick(b), "lure"); eq(F.LastLure(), LURE_LOW, "benched until reload: the next best")
end

function T.test_interrupted_cast_not_a_miss()
    local _, F, w = world({ bag = { [POLE] = 1, [LURE_HIGH] = 2 }, worn = { [16] = POLE } })
    local b = btn()
    for i = 1, 4 do
        F.PreClick(b)
        F.OnEvent("UNIT_SPELLCAST_INTERRUPTED", "player")
        F.st.lureAt = -10
    end
    eq(F.PreClick(b), "lure"); eq(F.LastLure(), LURE_HIGH, "still offered")
end

function T.test_cast_without_lure_option()
    local ns, F, w = world({ bag = { [POLE] = 1, [LURE_HIGH] = 2 }, worn = { [16] = POLE } })
    ns.Settings.Set("fishNoLure", true)
    local b = btn()
    eq(F.PreClick(b), "cast", "lure step left out")
end

function T.test_press_does_nothing_while_channelling_except_reel_on_bobber()
    local _, F, w = world({ bag = { [POLE] = 1 }, worn = { [16] = POLE }, enchant = true })
    F.st.lureAt = -10
    F.Config("KEY")
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    local b = btn()
    eq(F.PreClick(b), nil, "channelling: the button does nothing")
    eq(b.a.type, nil)
    w.soft = BOB
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    eq(F.Reel(), true, "bobber is the soft target")
end

function T.test_reel_ignored_for_non_bobber_soft_target()
    local _, F, w = world({ worn = { [16] = POLE } })
    F.Config("KEY")
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    w.soft = "Creature-0-1-2-3-1234-0000AB"
    eq(F.Reel(), false); eq(w.bindings.KEY, "TorporSimFishButton", "key stays on the secure button, no INTERACTTARGET")
    w.soft = "Player-1-0000AB"
    eq(F.Reel(), false)
    w.soft = BOB
    eq(F.Reel(), true); eq(w.bindings.KEY, "INTERACTTARGET")
end

function T.test_gear_put_back_only_changed_slots()
    local _, F, w = world({ worn = { [16] = 111, [17] = 222, [1] = 333 } })
    F.Note(16, "item:111"); F.Note(17, "item:222")
    w.worn[16], w.worn[17] = POLE, nil
    local p = F.PutBackList()
    eq(p[16], "item:111"); eq(p[17], "item:222"); eq(p[1], nil, "head untouched")
    w.worn[16] = 111 -- back on
    p = F.PutBackList()
    eq(p[16], nil, "a slot lets go once its item is back"); eq(p[17], "item:222")
end

function T.test_manual_pole_removal_forgets_put_back()
    local _, F, w = world({ worn = { [16] = POLE } })
    F.Note(16, "item:111")
    w.worn[16] = nil
    F.OnEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    eq(next(F.PutBackList()), nil, "the player took the pole off: what they put on is theirs")
end

function T.test_combat_start_restores_weapons_and_clears_override()
    local _, F, w = world({ worn = { [16] = POLE } })
    F.Config("KEY")
    F.Note(16, "item:111")
    local b = btn(); b.a.type = "spell"
    F.btn = b
    -- the event arrives with the lockdown already on: attributes and bindings are protected, so the handler must not touch them
    w.combat = true
    local touched = 0
    b.SetAttribute = function() touched = touched + 1 end
    _G.ClearOverrideBindings = function() touched = touched + 1 end
    F.OnEvent("PLAYER_REGEN_DISABLED")
    eq(touched, 0, "no attribute or binding change in combat")
    eq(F.st.restore, true, "weapons put back by the next click out of combat")
end

function T.test_postclick_empties_the_button_out_of_combat()
    local _, F, w = world({ bag = { [POLE] = 1 } })
    local b = btn()
    eq(F.PreClick(b), "gear"); assert(b.a.type, "armed for the click")
    F.PostClick(b)
    eq(b.a.type, nil); eq(b.a.macrotext, nil, "empty between clicks, so lockdown finds it empty")
    w.combat = true
    b.a.type = "x"
    F.PostClick(b)
    eq(b.a.type, "x", "in combat PostClick leaves it alone")
end

function T.test_gear_set_with_unowned_item_and_non_pole_slot16_settles()
    local ns, F, w = world({ bag = { [POLE] = 1, [900] = 1 }, worn = { [16] = POLE } })
    table.insert(ns.GearSets.All(), { name = "Fish", spec = "x", items = { [16] = 777, [1] = 900, [8] = 901 } }) -- 777 not a pole, 901 not owned
    F.SetGearSet("Fish")
    local b = btn()
    eq(F.PreClick(b), "gear", "hat owned but not worn")
    assert(not tostring(b.a.macrotext):find("item:777", 1, true) and not tostring(b.a.macrotext):find("item:901", 1, true), b.a.macrotext)
    w.worn[1] = 900
    F.OnEvent("BAG_UPDATE_DELAYED")
    assert(F.PreClick(b) ~= "gear", "set is on: the unowned boots and the non-pole slot 16 do not ask again")
end

function T.test_late_slot16_event_keeps_the_put_back_list()
    local _, F, w = world({ bag = { [POLE] = 1 }, worn = { [16] = 111 } })
    local b = btn()
    eq(F.PreClick(b), "gear"); eq(_G.TorporSimCharDB.fish.putBack[16], "item:111", "noted before the swap")
    w.worn[16] = nil -- the macro's first step took the old weapon off; the pole is not on yet
    F.OnEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    eq(_G.TorporSimCharDB.fish.putBack[16], "item:111", "not wiped mid-swap")
    w.worn[16] = POLE
    F.OnEvent("PLAYER_EQUIPMENT_CHANGED", 16)
    eq(_G.TorporSimCharDB.fish.putBack[16], "item:111", "still kept: it is what the swap replaced")
end

function T.test_temp_cvars_removed_on_channel_stop_and_on_login()
    local _, F, w = world({ worn = { [16] = POLE } })
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    assert(w.temp.autoLootDefault ~= nil, "auto loot temp set")
    assert(#_G.TorporSimDB.fish.tempCVars > 0, "recorded before use")
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
    F.OnEvent("LOOT_CLOSED")
    eq(next(w.temp), nil, "all removed"); eq(#_G.TorporSimDB.fish.tempCVars, 0)
    -- a /reload mid-cast: the saved list is cleaned at login
    _G.TorporSimDB.fish.tempCVars = { "autoLootDefault", "Sound_SFXVolume" }
    w.temp.autoLootDefault, w.temp.Sound_SFXVolume = "1", "1"
    F.OnEvent("PLAYER_LOGIN")
    eq(next(w.temp), nil, "stale list removed"); eq(#_G.TorporSimDB.fish.tempCVars, 0)
end

function T.test_auto_loot_held_until_loot_closed()
    local _, F, w = world({ worn = { [16] = POLE } })
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_STOP", "player")
    assert(w.temp.autoLootDefault ~= nil, "still on: the loot window has not closed")
    F.OnEvent("LOOT_CLOSED")
    eq(w.temp.autoLootDefault, nil)
end

function T.test_gamepad_support_on_with_mouse_style_still_sets_soft_target_cvars()
    local _, F, w = world({ worn = { [16] = POLE } })
    w.cvars.GamePadEnable = "1"; _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 0 end }
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    _G.C_InputInterfaceStyle = nil
    assert(w.temp.SoftTargetInteractRange ~= nil, "mouse style: ours set (gamepad support alone is not gamepad mode)")
end

function T.test_gamepad_style_leaves_soft_target_cvars()
    local _, F, w = world({ worn = { [16] = POLE } })
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end }
    F.OnEvent("UNIT_SPELLCAST_CHANNEL_START", "player")
    _G.C_InputInterfaceStyle = nil
    eq(w.temp.SoftTargetInteractRange, nil); eq(w.temp.SoftTargetInteractArc, nil)
    assert(w.temp.autoLootDefault ~= nil, "the other temp values still apply")
end

function T.test_readout_skill_and_bonus_no_percent_d()
    local _, F, w = world({ skill = 120, mod = 15, enchant = true, worn = { [16] = POLE } })
    F.st.lure = LURE_HIGH
    local r = F.Readout()
    eq(r.skill, 120); eq(r.gear, 15); eq(r.lure, 100); eq(r.total, 235)
    eq(F.ReadoutText(), "Fishing 120 +15 gear +100 lure = 235")
    w.enchant = false
    eq(F.Readout().lure, 0, "lure gone")
    w.skill = 4294967296 * 2 -- Forever: no %d overflow
    assert(F.ReadoutText():find("8589934592", 1, true), F.ReadoutText())
end

function T.test_nothing_changes_in_combat()
    local _, F, w = world({ bag = { [POLE] = 1 } })
    w.combat = true
    local b = btn()
    eq(F.PreClick(b), nil); eq(b.a.type, nil)
end

function T.test_john_tools_registered_read_only()
    local ns, F, w = world({ skill = 80, worn = { [16] = POLE }, bag = { [LURE_LOW] = 1 } })
    ns.GearSets.RegisterTools(); ns.GearSets.RegisterTools()
    local r = ns.Tools.Call("fish.status", {})
    assert(r.ok, tostring(r.err)); eq(r.r.skill, 80); eq(r.r.step, "lure")
    eq(ns.Tools.reg["fish.status"].kind, "read")
    eq(_G.TorporSimDB.fish == nil, true, "the read set no temp CVar")
end
-- the runner shares one process: every test puts the globals it faked back
for name, fn in pairs(T) do T[name] = function() local ok, err = pcall(fn); restore(); if not ok then error(err, 0) end end end
return T
