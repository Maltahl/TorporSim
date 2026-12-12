-- 4.20 F083 (naowh-gear-sets + blackthornes-equipment): set swaps queued out of combat, automatic situational sets with an exact
-- put-back, trinket queue, combat weapons macro, backup weapon set, one-click outfit swap, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local worn, sent, env
local TWO = { [900] = true }
local function setup(o)
    o = o or {}
    Mock.reset(); Mock.combat = false
    _G.TorporSimCharDB, _G.TorporSimDB = { gearSets = o.sets or {} }, nil
    worn, sent = o.worn or {}, {}
    env = { mounted = false, taxi = false, drinking = false, dead = false, casting = false, cursor = false, now = 1000, cd = {}, buff = {}, bags = o.bags or {} }
    _G.GetInventoryItemLink = function(_, s) return worn[s] and ("|Hitem:" .. worn[s] .. ":0|h[x]|h") or nil end
    _G.GetItemInfoInstant = function(id) return id, "Weapon", "x", TWO[id] and "INVTYPE_2HWEAPON" or "INVTYPE_WEAPON" end
    _G.C_Item = { EquipItemByName = function(id, slot) sent[#sent + 1] = { id, slot }; worn[slot] = id end }
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsMounted = function() return env.mounted end
    _G.UnitOnTaxi = function() return env.taxi end
    _G.UnitIsDeadOrGhost = function() return env.dead end
    _G.UnitCastingInfo = function() return env.casting and "Cast" or nil end
    _G.CursorHasItem = function() return env.cursor end
    _G.GetTime = function() return env.now end
    local ns = Mock.load("Tools", "GearSets")
    return ns, ns.GearSets
end
local function sets() return { { name = "Mount", spec = "?", items = { [13] = 700 } }, { name = "Main", spec = "?", items = { [16] = 900, [17] = nil } } } end

function T.test_equip_out_of_combat_sends_changed_slots_only()
    local _, G = setup({ worn = { [16] = 500, [17] = 600 } })
    eq(G.Equip({ [16] = 500, [17] = 601 }, { hand = true }), "now")
    eq(#sent, 1); eq(sent[1][2], 17)
end

function T.test_combat_request_deferred_last_wins()
    local _, G = setup({ worn = {} })
    Mock.combat = true
    eq(G.Equip({ [13] = 1 }, { hand = true }), "queued"); eq(G.Equip({ [13] = 2 }, { hand = true }), "queued")
    eq(#sent, 0)
    Mock.combat = false
    G.Flush()
    eq(#sent, 1); eq(sent[1][1], 2)
end

function T.test_mount_swap_and_return()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true
    G.AutoStep(env)
    eq(worn[13], 700, "mount trinket on")
    env.mounted = false
    G.AutoStep(env)
    eq(worn[13], 400, "previous trinket back")
    eq(G.Record(), nil, "record dropped")
end

function T.test_hand_pick_wins_after_auto()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    G.Equip({ [13] = 800 }, { hand = true })
    env.mounted = false; G.AutoStep(env)
    eq(worn[13], 800, "hand pick kept")
end

function T.test_taxi_not_mounted()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; env.taxi = true
    eq(G.Situation(env), nil); G.AutoStep(env); eq(worn[13], 400)
end

function T.test_priority_mounted_over_resting()
    local _, G = setup()
    env.mounted = true; env.resting = true
    eq(G.Situation(env), "mounted"); env.mounted = false; eq(G.Situation(env), "resting")
end

function T.test_return_survives_relog()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    local db = _G.TorporSimDB
    local ns2, G2 = setup({ worn = { [13] = 700 } })
    _G.TorporSimDB = db
    env.mounted = false; G2.Cfg().on = true
    G2.AutoStep(env)
    eq(worn[13], 400, "account record used after relog")
end

function T.test_two_hander_keeps_offhand_alone()
    local _, G = setup({ worn = { [16] = 500, [17] = 600 } })
    G.Cfg().on = true; G.Cfg().auto.dungeon = { [16] = 900 }
    env.dungeon = true; G.AutoStep(env)
    eq(worn[16], 900)
    -- back: record says 16=500, 17 untouched
    env.dungeon = false; worn[17] = nil
    G.AutoStep(env)
    eq(worn[16], 500)
end

function T.test_refused_retry_schedule()
    local _, G = setup()
    eq(G.RetryDelay(1), 1); eq(G.RetryDelay(2), 2); eq(G.RetryDelay(3), 3); eq(G.RetryDelay(4), 20); eq(G.RetryDelay(99), 20)
end

function T.test_return_held_while_busy()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    env.mounted = false; env.casting = true
    G.AutoStep(env); eq(worn[13], 700, "casting: held")
    env.casting = false; G.AutoStep(env); eq(worn[13], 400)
end

function T.test_trinket_queue_ready_within_30()
    local _, G = setup({ worn = { [13] = 1 }, bags = { [2] = true } })
    G.Cfg().slotQueue[13] = { 2, 1 }
    env.cd[2] = 25
    eq(#G.TrinketPass(env).swaps, 1); eq(worn[13], 2)
    local _, G2 = setup({ worn = { [13] = 1 }, bags = { [2] = true } })
    G2.Cfg().slotQueue[13] = { 2, 1 }
    env.cd[2] = 40
    local r = G2.TrinketPass(env)
    eq(#r.swaps, 0); eq(worn[13], 1); eq(r.wake, 10, "timer for when it is within 30 s")
end

function T.test_trinket_buff_keeps_worn()
    local _, G = setup({ worn = { [13] = 1 }, bags = { [2] = true } })
    G.Cfg().slotQueue[13] = { 2, 1 }
    env.buff[1] = true
    eq(#G.TrinketPass(env).swaps, 0); eq(worn[13], 1)
end

function T.test_worn_trinket_outside_queue_stays()
    local _, G = setup({ worn = { [13] = 9 }, bags = { [2] = true } })
    G.Cfg().slotQueue[13] = { 2 }
    eq(#G.TrinketPass(env).swaps, 0)
end

function T.test_trinket_pick_in_combat_waits()
    local _, G = setup({ worn = { [13] = 1 }, bags = { [2] = true } })
    Mock.combat = true
    eq(G.PickTrinket(13, 2), "queued"); eq(#sent, 0)
    eq(G.PickTrinket(13, 2), "cancelled", "same item again cancels")
    G.PickTrinket(13, 2); Mock.combat = false; G.Flush()
    eq(worn[13], 2)
end

function T.test_empty_slot_no_item_action()
    local _, G = setup({ worn = {} })
    eq(G.TrinketButton(13), nil, "empty slot: no use action")
    worn[13] = 5
    eq(G.TrinketButton(13).item, "item:5")
end

function T.test_combat_macro_weapons_only_and_cached_names()
    local _, G = setup()
    _G.GetItemInfo = function(id) return ({ [500] = "Axe", [600] = "Shield" })[id] end
    local m = G.CombatMacro({ [13] = 700, [16] = 500, [17] = 600, [18] = 999 })
    eq(m, "/equipslot [combat] 16 Axe\n/equipslot [combat] 17 Shield", "trinket and uncached ranged left out")
end

function T.test_backup_pair_2h_vs_1h_oh()
    local _, G = setup()
    local own = { { id = 1, loc = "INVTYPE_2HWEAPON", score = 50 }, { id = 2, loc = "INVTYPE_WEAPON", score = 30 },
        { id = 3, loc = "INVTYPE_SHIELD", score = 15 }, { id = 4, loc = "INVTYPE_WEAPON", score = 20 }, { id = 5, loc = "INVTYPE_2HWEAPON", score = 40 } }
    local b = G.BackupPick(own, "2h")
    eq(b.style, "1h+oh"); eq(b.items[16], 2); eq(b.items[17], 3); eq(b.score, 45)
    local c = G.BackupPick(own, "1h+oh")
    eq(c.style, "2h"); eq(c.items[16], 1)
    eq(G.BackupPick(own, "always").style, "2h", "hunters/warriors keep their best pair")
    eq(G.BackupPick({ own[1] }, "2h"), nil, "no other style owned")
end

function T.test_backup_off_by_default_banner_when_it_wins()
    local _, G = setup()
    eq(G.Cfg().backupSet, false)
    eq(G.BackupBanner(45, 50), nil, "off: no banner")
    G.Cfg().backupSet = true
    assert(G.BackupBanner(45, 50), "banner"); eq(G.BackupBanner(50, 45), nil)
end

function T.test_backup_items_are_in_a_set_so_never_sold()
    local _, G = setup()
    G.Cfg().backupSet = true
    G.SaveBackup({ style = "2h", items = { [16] = 77 }, score = 1 })
    eq(G.SetOf(77), "Backup weapons")
    G.SaveBackup({ style = "2h", items = { [16] = 78 }, score = 1 })
    eq(#G.All(), 1, "replaced, not piled up")
end

function T.test_outfit_swap_there_and_back_restores_shield()
    local sts = { { name = "Main", spec = "?", items = { [16] = 500, [17] = 600 } }, { name = "Off", spec = "?", items = { [16] = 900 } } }
    local _, G = setup({ sets = sts, worn = { [16] = 500, [17] = 600 } })
    G.Cfg().outfit = { main = "Main", off = "Off" }
    eq(G.OutfitSwap(), "Off"); eq(worn[16], 900)
    worn[17] = nil -- the shield went to the bags with the two-hander
    eq(G.OutfitSwap(), "Main"); eq(worn[16], 500); eq(worn[17], 600, "shield back")
end

function T.test_outfit_swap_queued_in_combat()
    local sts = { { name = "Main", spec = "?", items = { [16] = 500 } }, { name = "Off", spec = "?", items = { [16] = 900 } } }
    local _, G = setup({ sets = sts, worn = { [16] = 500 } })
    G.Cfg().outfit = { main = "Main", off = "Off" }
    Mock.combat = true; eq(G.OutfitSwap(), "Off"); eq(#sent, 0); Mock.combat = false; G.Flush(); eq(worn[16], 900)
end

function T.test_helm_cloak_probe_guarded()
    local _, G = setup()
    eq(G.Look({ helm = false }), false, "globals absent: nothing applied")
    local got
    _G.ShowHelm = function(v) got = v end
    eq(G.Look({ helm = false }), true); eq(got, false)
end

function T.test_tools_registered_and_safe()
    local ns = setup()
    for _, n in ipairs({ "gear.sets", "gear.trinkets", "gear.backup", "gear.equip_set", "gear.outfit_swap" }) do assert(ns.Tools.reg[n], n) end
    eq(ns.Tools.reg["gear.equip_set"].kind, "prepare"); eq(ns.Tools.reg["gear.outfit_swap"].kind, "prepare")
end

-- review round 1
local function async()
    local later = {}
    _G.C_Item.EquipItemByName = function(id, slot) sent[#sent + 1] = { id, slot }; later[#later + 1] = function() worn[slot] = id end end
    return function() for _, f in ipairs(later) do f() end later = {} end
end

function T.test_two_hand_to_one_hand_and_shield_with_async_equip()
    local sts = { { name = "Main", spec = "?", items = { [16] = 500, [17] = 600 } } }
    local _, G = setup({ sets = sts, worn = { [16] = 900 } })
    local land = async()
    G.Equip(sts[1].items, { hand = true })
    eq(#sent, 2, "main hand and shield both sent although the worn 2H has not left yet")
    land(); eq(worn[17], 600)
end

function T.test_two_hand_target_skips_offhand()
    local _, G = setup({ worn = { [16] = 500, [17] = 600 } })
    async()
    G.Equip({ [16] = 900, [17] = 600 }, { hand = true })
    eq(#sent, 1); eq(sent[1][2], 16)
end

function T.test_later_situation_records_extra_slots()
    local _, G = setup({ worn = { [13] = 400, [16] = 500 } })
    local land = async()
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }; G.Cfg().auto.drinking = { [13] = 701, [16] = 800 }
    env.mounted = true; G.AutoStep(env); land()
    env.mounted = false; env.drinking = true; G.AutoStep(env); land()
    eq(G.Record().items[16], 500, "the weapon the drink set replaced is recorded, not the mount trinket")
    eq(G.Record().items[13], 400, "first record of a slot kept")
    env.drinking = false; G.AutoStep(env); land()
    eq(worn[16], 500); eq(worn[13], 400)
end

function T.test_trinket_in_other_slot_is_skipped()
    local _, G = setup({ worn = { [13] = 1, [14] = 2 }, bags = { [2] = true } })
    G.Cfg().slotQueue[13] = { 2, 1 }
    eq(#G.TrinketPass(env).swaps, 0)
end

function T.test_queued_pick_drops_record_and_pending_is_a_copy()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    Mock.combat = true
    G.PickTrinket(13, 5); assert(G.Record().hand[13], "the picked slot is marked, the record stays")
    local it = { [13] = 6 }
    G.Equip(it, { hand = true }); it[13] = 7
    eq(G.pending.items[13], 6)
end

function T.test_record_cap_and_stale_record_cleared_when_off()
    local _, G = setup({ worn = { [13] = 400 } })
    _G.TorporSimDB = { restore_plan = {} }
    for i = 1, 60 do _G.TorporSimDB.restore_plan["k" .. i] = { items = {}, at = i } end
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    local n = 0; for _ in pairs(_G.TorporSimDB.restore_plan) do n = n + 1 end
    assert(n <= 51, n)
    G.Cfg().on = false; G.AutoStep(env); eq(G.Record(), nil)
end

-- review round 2
function T.test_hand_pick_keeps_other_slots_owed_and_is_not_rerecorded()
    local _, G = setup({ worn = { [13] = 400, [16] = 500 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700, [16] = 800 }
    env.mounted = true; G.AutoStep(env)
    Mock.combat = true; G.PickTrinket(13, 9); Mock.combat = false
    G.Flush(env) -- after combat the situation runs first, then the pick
    eq(worn[13], 9, "hand pick wins")
    eq(G.Record().items[13], 400, "not re-recorded as 700")
    env.mounted = false; G.AutoStep(env)
    eq(worn[13], 9, "hand slot stays"); eq(worn[16], 500, "other slot returned"); eq(G.Record(), nil)
end

function T.test_hand_equip_same_slotwise_and_auto_skips_it()
    local _, G = setup({ worn = { [13] = 400, [16] = 500 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700, [16] = 800 }; G.Cfg().auto.drinking = { [13] = 701 }
    env.mounted = true; G.AutoStep(env)
    G.Equip({ [13] = 9 }, { hand = true })
    env.mounted = false; env.drinking = true; G.AutoStep(env)
    eq(worn[13], 9, "a later situation does not overwrite a hand slot")
end

function T.test_retry_chain_is_single()
    local _, G = setup({ worn = {} })
    local queued = {}
    _G.C_Timer = { After = function(t, f) queued[#queued + 1] = t end }
    Mock.combat = true
    G.Cfg().on = true; G.Equip({ [13] = 1 }, { hand = true })
    G.EventPass(); G.EventPass(); G.EventPass()
    eq(#queued, 1, "events do not pile retry chains"); eq(queued[1], 1)
    _G.C_Timer = nil
end

function T.test_partial_set_does_not_knock_off_a_worn_two_hander()
    local _, G = setup({ worn = { [16] = 900 } })
    G.Equip({ [17] = 600 }, { hand = true })
    eq(#sent, 0)
end

function T.test_switched_off_returns_gear_first()
    local _, G = setup({ worn = { [13] = 400 } })
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    G.Cfg().on = false
    Mock.combat = true; eq(G.AutoStep(env), "held"); assert(G.Record(), "record kept in combat")
    Mock.combat = false; env.mounted = true; G.AutoStep(env)
    eq(worn[13], 400, "gear back although still mounted"); eq(G.Record(), nil)
end

function T.test_gear_sets_buttons_in_two_rows_other_pages_unchanged()
    local ns = Mock.load("Json", "Panels", "ArmoryView")
    local AV = ns.ArmoryView
    local function fr() local f = { pts = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetPoint" then return function(x, ...) x.pts[#x.pts + 1] = { ... } end end
            if k == "GetHeight" then return function() return 300 end end
            if k == "CreateTexture" or k == "CreateFontString" then return function() return fr() end end
            return function(x) return x end end }) end
    _G.CreateFrame = function() return fr() end
    local function model() local b = {}
        for i = 1, 7 do b[i] = { "B" .. i, function() end } end
        return { left = {}, right = {}, btns = b, title = "T" } end
    local two = AV.Split(fr(), model, { btnRows = 2 })
    eq(#two.btns, 7)
    eq(two.btns[5].pts[1][3], -50, "5th button on the second row"); eq(two.btns[1].pts[1][3], -28)
    local one = AV.Split(fr(), model, {})
    eq(#one.btns, 3); eq(one.btns[1].pts[1][3], -6, "other pages keep one row")
    _G.CreateFrame = nil
end

-- review round 3
function T.test_two_hander_situation_return_brings_shield_back_async()
    local _, G = setup({ worn = { [16] = 500, [17] = 600 } })
    local land = async()
    G.Cfg().on = true; G.Cfg().auto.mounted = { [16] = 900 }
    env.mounted = true; G.AutoStep(env); land()
    eq(worn[16], 900); worn[17] = nil -- the shield went to the bags with the 2H
    env.mounted = false; G.AutoStep(env)
    land()
    eq(worn[16], 500); eq(worn[17], 600, "shield sent although the 2H was still worn when sent")
end

function T.test_stale_retry_timer_does_not_start_a_second_chain()
    local _, G = setup({ worn = {} })
    local timers = {}
    _G.C_Timer = { After = function(t, f) timers[#timers + 1] = f end }
    Mock.combat = true
    G.Cfg().on = true; G.Equip({ [13] = 1 }, { hand = true })
    G.EventPass(); eq(#timers, 1)
    Mock.combat = false; G.EventPass() -- done: the first timer is stale
    Mock.combat = true; G.Equip({ [13] = 2 }, { hand = true }); G.EventPass(); eq(#timers, 2)
    timers[1]() -- the old timer fires
    eq(#timers, 2, "old timer starts nothing")
    _G.C_Timer = nil
end

function T.test_enable_false_retries_a_held_return()
    local _, G = setup({ worn = { [13] = 400 } })
    local timers = {}
    _G.C_Timer = { After = function(t, f) timers[#timers + 1] = f end }
    G.Cfg().on = true; G.Cfg().auto.mounted = { [13] = 700 }
    env.mounted = true; G.AutoStep(env)
    Mock.combat = true; G.Enable(false)
    eq(#timers, 1, "held return arms a retry")
    _G.C_Timer = nil
end

-- the Equip / Swap outfit buttons promise "goes on after the fight" even with the automatic sets off (G.Enable never called)
function T.test_combat_equip_runs_after_the_fight_with_auto_sets_off()
    local frames = {}
    local real, realTimer = _G.CreateFrame, _G.C_Timer
    _G.CreateFrame = function()
        local f = { ev = {} }
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:SetScript(_, fn) self.fn = fn end
        frames[#frames + 1] = f
        return f
    end
    _G.C_Timer = { After = function(_, fn) fn() end }
    local _, G = setup({ worn = {} })
    Mock.combat = true
    eq(G.Equip({ [13] = 5 }, { hand = true }), "queued")
    Mock.combat = false
    for _, f in ipairs(frames) do if f.ev.PLAYER_REGEN_ENABLED and f.fn then f.fn(f, "PLAYER_REGEN_ENABLED") end end
    _G.CreateFrame, _G.C_Timer = real, realTimer
    eq(#sent, 1, "put on after the fight"); eq(sent[1][1], 5)
end
return T
