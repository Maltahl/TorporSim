-- F054 service gossip skip + fast loot (QoL.lua), off by default; the John tools for both settings (Tools.lua, F300).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end

local W
local ICON = { vendor = 1001, trainer = 1002, banker = 1003, binder = 1004, generic = 1005, taxi = 1006 }
local PATH = { ["Interface\\GossipFrame\\VendorGossipIcon"] = 1001, ["Interface\\GossipFrame\\TrainerGossipIcon"] = 1002,
    ["Interface\\GossipFrame\\BankerGossipIcon"] = 1003, ["Interface\\GossipFrame\\BinderGossipIcon"] = 1004,
    ["Interface\\GossipFrame\\TaxiGossipIcon"] = 1006 }
local function mk(o)
    o = o or {}
    Mock.reset()
    _G.C_Item = nil
    W = { sel = {}, loot = {}, combat = false, shift = false, timers = {}, out = {} }
    _G.InCombatLockdown = function() return W.combat end
    _G.IsShiftKeyDown = function() return W.shift end
    _G.time = function() return 1000 end
    _G.GetFileIDFromPath = (not o.noids) and function(p) return PATH[p] end or nil
    _G.C_GossipInfo = {
        GetOptions = function() return W.options or {} end, GetActiveQuests = function() return W.active or {} end,
        GetAvailableQuests = function() return W.available or {} end,
        SelectOption = function(id) W.sel[#W.sel + 1] = id end,
        SelectActiveQuest = function() end, SelectAvailableQuest = function() end,
    }
    _G.C_Timer = { After = function(s, f) W.timers[#W.timers + 1] = { s = s, f = f } end }
    _G.GetNumLootItems = function() return #W.loot end
    _G.GetLootSlotInfo = function(i) local s = W.loot[i]; return "icon", "name", 1, nil, 1, s.locked end
    _G.GetLootSlotType = function(i) return W.loot[i].type or 1 end
    _G.LootSlot = function(i) W.took = W.took or {}; W.took[#W.took + 1] = i end
    _G.C_Container = { GetContainerNumFreeSlots = function() return W.free or 5, 0 end }
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "Tools", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end
local function opt(id, kind) return { gossipOptionID = id, name = "x", icon = ICON[kind] } end
local function run() local t = W.timers; W.timers = {}; for _, x in ipairs(t) do x.f() end end

function T.test_defaults_off()
    local Q = mk()
    eq(Q.Get("gossipSkip"), false); eq(Q.Get("fastLoot"), false)
    W.options = { opt(11, "vendor") }
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "off: nothing selected")
    W.loot = { {} }; Q.OnEvent("LOOT_READY"); run(); eq(W.took, nil, "off: nothing looted")
end
function T.test_single_service_option_selected_once()
    local Q = mk(); Q.Set("gossipSkip", true)
    W.options = { opt(11, "vendor") }
    Q.OnEvent("GOSSIP_SHOW"); eq(table.concat(W.sel, ","), "11")
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 1, "one select per dialog")
    Q.OnEvent("GOSSIP_CLOSED"); Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 2, "a new dialog may skip again")
end
function T.test_never_with_quests_or_several_options()
    local Q = mk(); Q.Set("gossipSkip", true)
    W.options = { opt(11, "vendor") }; W.available = { { questID = 5 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "an available quest")
    W.available, W.active = nil, { { questID = 6, isComplete = false } }
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "an active quest")
    W.active = nil; W.options = { opt(11, "vendor"), opt(12, "trainer") }
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "two options: the player picks")
end
function T.test_only_service_icons()
    local Q = mk(); Q.Set("gossipSkip", true)
    for _, k in ipairs({ "binder", "generic", "taxi" }) do
        W.options = { opt(20, k) }; Q.OnEvent("GOSSIP_CLOSED"); Q.OnEvent("GOSSIP_SHOW")
    end
    eq(#W.sel, 0, "innkeeper bind, generic and taxi icons are left alone")
    W.options = { opt(21, "banker") }; Q.OnEvent("GOSSIP_CLOSED"); Q.OnEvent("GOSSIP_SHOW"); eq(table.concat(W.sel, ","), "21")
end
function T.test_fails_closed()
    local Q = mk({ noids = true }); Q.Set("gossipSkip", true)
    W.options = { opt(11, "vendor") }; Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "no icon ids: do nothing")
    Q = mk(); Q.Set("gossipSkip", true); _G.C_GossipInfo.GetAvailableQuests = nil
    W.options = { opt(11, "vendor") }; Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "quest list unreadable: do nothing")
end
function T.test_gossip_shift_combat_secret()
    local Q = mk(); Q.Set("gossipSkip", true)
    W.options = { opt(11, "vendor") }
    W.shift = true; Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "Shift pauses")
    W.shift, W.combat = false, true; Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "never in combat")
    W.combat = false; _G.issecretvalue = function() return true end
    Q.OnEvent("GOSSIP_SHOW"); eq(#W.sel, 0, "secret payload ignored")
end
function T.test_fast_loot_takes_every_slot_paced()
    local Q = mk(); Q.Set("fastLoot", true)
    W.loot = { {}, {}, { type = 2 } }
    Q.OnEvent("LOOT_READY"); eq(W.took, nil, "paced by timers, not inline")
    run(); eq(table.concat(W.took, ","), "1,2,3")
    W.timers = {}; W.took = nil; Q.OnEvent("LOOT_READY"); eq(#W.timers, 3)
    Q.OnEvent("LOOT_CLOSED"); run(); eq(W.took, nil, "a closed window stops it")
end
function T.test_fast_loot_leaves_locked_full_bags_shift()
    local Q = mk(); Q.Set("fastLoot", true)
    W.loot = { { locked = true }, {}, { type = 0 } }
    Q.OnEvent("LOOT_READY"); run(); eq(table.concat(W.took, ","), "2", "locked and empty slots stay")
    W.took, W.free = nil, 0; W.loot = { {}, { type = 2 } }
    Q.OnEvent("LOOT_READY"); run(); eq(table.concat(W.took, ","), "2", "full bags: coin only, the item stays in the window")
    W.took, W.free, W.shift = nil, 5, true; Q.OnEvent("LOOT_READY"); run(); eq(W.took, nil, "Shift pauses")
end
function T.test_fast_loot_master_loot_window_left_alone()
    local Q = mk(); Q.Set("fastLoot", true)
    W.loot = { {}, {} }
    _G.GetLootMethod = function() return "master" end
    Q.OnEvent("LOOT_READY"); run(); eq(W.took, nil, "master looter: the player picks the candidate")
    _G.GetLootMethod = function() return "group" end
    Q.OnEvent("LOOT_READY"); run(); eq(table.concat(W.took, ","), "1,2")
end
function T.test_john_tools()
    local Q, ns = mk()
    local r = ns.Tools.Call("qol.set_gossip_skip", { on = true }); eq(r.ok, true); eq(Q.Get("gossipSkip"), true)
    r = ns.Tools.Call("qol.set_quick_take", { on = true }); eq(r.ok, true, tostring(r.err)); eq(Q.Get("fastLoot"), true)
    r = ns.Tools.Call("qol.service_skips", {}); eq(r.ok, true); eq(r.r.gossipSkip, true); eq(r.r.fastLoot, true)
    W.combat = true; eq(ns.Tools.Call("qol.set_gossip_skip", { on = false }).ok, false, "actions never in combat")
end
return Mock.sandbox(T)
