-- F399 upgrade arrival notice + opt-in auto put-on (Overlay.lua): pure decisions, no game.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function O() return Mock.load("Overlay").Overlay end

local function cur(...) local t = {}; for i, id in ipairs({ ... }) do t[i] = { id = id, link = "|Hitem:" .. id .. "|h[x]|h", bag = 0, slot = i } end return t end
local function env(o)
    o = o or {}
    return { gain = function(id) return (o.gain or { [10] = 2 })[id] end, removed = function(id) return (o.removed or {})[id] end,
        seen = o.seen or {} }
end

function T.test_moving_between_bags_is_no_arrival()
    local o = O()
    eq(#o.ArrivalDiff({ [10] = 1 }, cur(10), env()), 0, "same count")
end
function T.test_unequip_then_rebag_is_no_arrival()
    local o = O()
    eq(#o.ArrivalDiff({}, cur(10), env({ removed = { [10] = true } })), 0, "just unequipped")
end
function T.test_looted_upgrade_is_one_arrival_once_per_session()
    local o, e = O(), env()
    local a = o.ArrivalDiff({}, cur(10), e)
    eq(#a, 1, "one"); eq(a[1].id, 10)
    eq(#o.ArrivalDiff({}, cur(10), e), 0, "same link twice: once")
end
function T.test_non_upgrade_is_no_arrival()
    eq(#O().ArrivalDiff({}, cur(11), env()), 0, "no gain")
end

local function auto(o)
    local e = { autoEquip = true, combat = false, boe = function() return false end, reserved = function() return false end,
        queued = function() return false end, offOn = false, inSet = function() return false end }
    for k, v in pairs(o or {}) do e[k] = v end
    return e
end
local A = { id = 10, link = "|Hitem:10|h[x]|h", bag = 0, slot = 1 }

function T.test_auto_is_off_by_default()
    local o = O()
    eq(o.AutoPick({ A }, auto({ autoEquip = false })), nil, "setting off")
    eq(o.AutoPick({ A }, auto({ autoEquip = "on" })), nil, "only a real true turns it on")
end
function T.test_auto_skips_in_combat_boe_reserved_queued_offspec_set()
    local o = O()
    eq(o.AutoPick({ A }, auto()), A, "baseline")
    eq(o.AutoPick({ A }, auto({ combat = true })), nil, "combat")
    eq(o.AutoPick({ A }, auto({ boe = function() return true end })), nil, "boe")
    eq(o.AutoPick({ A }, auto({ reserved = function(id) return id == 10 end })), nil, "goal reserved")
    eq(o.AutoPick({ A }, auto({ queued = function(id) return id == 10 end })), nil, "queued craft")
    eq(o.AutoPick({ A }, auto({ offOn = true })), nil, "off-spec outfit worn")
    eq(o.AutoPick({ A }, auto({ inSet = function() return true end })), nil, "in a gear set")
end
function T.test_auto_picks_one_per_trigger()
    local o = O()
    local B = { id = 11, link = "|Hitem:11|h[y]|h", bag = 0, slot = 2 }
    eq(o.AutoPick({ A, B }, auto({ reserved = function(id) return id == 10 end })), B, "next free one")
    eq(o.AutoPick({ A, B }, auto()), A, "first only")
end

function T.test_put_on_one_equip_never_in_combat()
    local o = O()
    local n, args = 0, nil
    local e = { combat = false, equip = function(link, slot) n = n + 1; args = { link, slot } end }
    eq(o.PutOn({ id = 10, link = "L", bag = 0, slot = 1, inv = 12 }, e), "now"); eq(n, 1); eq(args[2], 12, "weaker ring slot")
    e.combat = true
    eq(o.PutOn({ id = 10, link = "L", inv = 12 }, e), "combat"); eq(n, 1, "no equip in combat")
end
function T.test_hand_link_parses_bag_and_slot()
    local b, s = O().ParseEquipLink("tsim:equip:0:7")
    eq(b, 0); eq(s, 7)
    eq(O().ParseEquipLink("tsim:equip:x:7"), nil)
end
function T.test_pending_waits_for_regen_and_fires_once()
    local o = O()
    local n = 0
    local e = { combat = true, equip = function() n = n + 1 end }
    o.Queue({ id = 10, link = "L", inv = 11 })
    eq(o.Flush(e), false, "still in combat"); eq(n, 0)
    e.combat = false
    eq(o.Flush(e), true); eq(n, 1); eq(o.Flush(e), false, "once"); eq(n, 1)
end
function T.test_put_on_is_a_prepare_tool_not_an_action()
    local ns = Mock.load("Tools", "Overlay"); ns.Overlay.RegisterTools()
    local d = ns.Tools.reg["gear.put_on"]
    assert(d and d.kind == "prepare", "prepare tool")
    local r = ns.Tools.reg["gear.arrivals"]
    assert(r and r.kind == "read", "read tool")
end

function T.test_tool_run_functions_work()
    local ns = Mock.load("Tools", "Overlay"); local o = ns.Overlay; o.RegisterTools()
    o.arrivals = { { id = 10, link = "L", bag = 0, slot = 1, inv = 12 } }
    local r = ns.Tools.reg["gear.arrivals"].run({})
    eq(r.n, 1); eq(r.auto, false); eq(r.items[1].i, 10)
    local n = 0
    _G.C_Item = { EquipItemByName = function() n = n + 1 end }
    _G.InCombatLockdown = function() return false end
    local b = ns.Tools.reg["gear.put_on"].run({})
    assert(type(b.click) == "function", "button"); b.click()
    _G.C_Item = nil; _G.InCombatLockdown = nil
    assert(n <= 1, "at most one equip")
end
function T.test_recheck_skips_when_no_longer_an_upgrade_or_worn()
    local o = O()
    local a = { id = 10, link = "L", inv = 12 }
    eq(o.Recheck(a, { gain = function() return 1 end, worn = function() return false end }), true)
    eq(o.Recheck(a, { gain = function() return nil end, worn = function() return false end }), false, "no longer an upgrade")
    eq(o.Recheck(a, { gain = function() return 1 end, worn = function() return true end }), false, "already worn")
end
function T.test_arrival_lines_capped_per_scan()
    local o = O()
    local e = env({ gain = { [1] = 1, [2] = 1, [3] = 1, [4] = 1, [5] = 1 } })
    eq(#o.ArrivalDiff({}, cur(1, 2, 3, 4, 5), e), 3, "cap 3")
end
function T.test_quiet_just_after_login()
    local o = O()
    eq(o.Quiet(100, 102), true); eq(o.Quiet(100, 110), false); eq(o.Quiet(nil, 110), false)
end
-- the live glue (liveEnv.boe): GetItemInfo's 14th value is the bind type; an unbound bind-on-equip is never put on by itself
function T.test_live_scan_auto_equip_skips_unbound_boe()
    Mock.reset({ name = "Maltahl Furyvein" })
    local keep = {}
    for _, k in ipairs({ "NUM_BAG_SLOTS", "C_Container", "InCombatLockdown", "GetItemInfo", "C_Item", "ItemLocation", "TorporSimDB" }) do keep[k] = _G[k] end
    local ns = Mock.load("Overlay"); local o = ns.Overlay
    local bag = {}
    local n = 0
    _G.NUM_BAG_SLOTS = 0
    _G.C_Container = { GetContainerNumSlots = function() return 4 end, GetContainerItemLink = function(_, s) return bag[s] end }
    _G.InCombatLockdown = function() return false end
    _G.GetItemInfo = function(id) return "x", "l", 3, 10, 1, "t", "s", 1, "INVTYPE_FINGER", 1, 100, 0, 0, 2 end -- 14th: bindType 2 = BoE
    _G.C_Item = { EquipItemByName = function() n = n + 1 end, IsBound = function() return false end }
    _G.ItemLocation = { CreateFromBagAndSlot = function() return {} end }
    ns.Level = { UpgradeGain = function() return 2, 11 end }
    _G.TorporSimDB = { gear = { opts = { autoEquip = true, arrivalChat = false } } }
    o.ArrivalScan() -- primes the snapshot
    bag[1] = "|Hitem:10|h[x]|h"
    o.ArrivalScan()
    eq(n, 0, "unbound BoE: no equip")
    _G.C_Item.IsBound = function() return true end
    bag[2] = "|Hitem:12|h[y]|h"
    o.ArrivalScan()
    for _, k in ipairs({ "NUM_BAG_SLOTS", "C_Container", "InCombatLockdown", "GetItemInfo", "C_Item", "ItemLocation", "TorporSimDB" }) do _G[k] = keep[k] end
    eq(n, 1, "bound item: equipped")
end
return T
