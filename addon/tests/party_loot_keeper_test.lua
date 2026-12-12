-- F279 Party loot method keeper (Raid.lua), spec naowh-questing-small.md s4: while you lead a PARTY (never a raid) re-apply the
-- loot method you chose when the group forms or changes. Off by default; never in combat; never as a non-leader; throttled.
-- C_PartyInfo.SetLootMethod is HasRestrictions (forever_api unknown-probe): every call is guarded and pcall'd.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local calls, now, st
local function setup(o)
    o = o or {}
    Mock.reset({ name = "Maltahl" })
    _G.print = function() end
    calls, now = {}, 100
    st = { group = true, raid = false, leader = true, method = "group", restricted = false }
    for k, v in pairs(o.state or {}) do st[k] = v end
    _G.TorporSimDB = { settings = o.settings or { lootKeep = true, lootKeepMethod = "freeforall" } }
    _G.IsInGroup = function() return st.group end
    _G.IsInRaid = function() return st.raid end
    _G.UnitIsGroupLeader = function() return st.leader end
    _G.GetLootMethod = function() return st.method end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.GetTime = function() return now end
    -- the client's signature (catalog: C_PartyInfo.SetLootMethod(method: Enum.LootMethod, lootMaster?)): a NUMBER, a string is a bad argument
    local NAMES = { [0] = "freeforall", [1] = "roundrobin", [3] = "group", [4] = "needbeforegreed" }
    _G.C_PartyInfo = { SetLootMethod = function(m) if type(m) ~= "number" or not NAMES[m] then error("bad argument #1: Enum.LootMethod expected") end; calls[#calls + 1] = m; st.method = NAMES[m] end }
    if o.restricted ~= nil then _G.C_PartyInfo.HasRestrictions = function() return o.restricted end end
    if o.noapi then _G.C_PartyInfo = nil end
    return Mock.load("Json", "Settings", "Raid", "Tools")
end

function T.test_ffa_set_only_as_party_leader()
    local ns = setup()
    local R = ns.Raid
    eq(R.LootKeepTick(), true, "leader of a party, method differs")
    eq(#calls, 1); eq(calls[1], 0, "Enum.LootMethod.Freeforall")
    ns = setup({ state = { leader = false } }); R = ns.Raid
    local ok, why = R.LootKeepTick(); eq(ok, false); eq(why, "not leader"); eq(#calls, 0)
    ns = setup({ state = { group = false } }); R = ns.Raid
    eq(select(2, R.LootKeepTick()), "no group"); eq(#calls, 0)
end

function T.test_raid_left_alone()
    local ns = setup({ state = { raid = true } })
    local ok, why = ns.Raid.LootKeepTick()
    eq(ok, false); eq(why, "raid"); eq(#calls, 0)
end

function T.test_off_by_default_and_never_in_combat()
    local ns = setup({ settings = {} })
    eq(ns.Settings.Get("lootKeep"), false, "default off")
    eq(select(2, ns.Raid.LootKeepTick()), "off"); eq(#calls, 0)
    ns = setup(); Mock.combat = true
    eq(select(2, ns.Raid.LootKeepTick()), "combat"); eq(#calls, 0)
    Mock.combat = false
    eq(ns.Raid.LootKeepTick(), true); eq(#calls, 1, "after combat")
end

function T.test_already_right_and_throttle()
    local ns = setup({ state = { method = "freeforall" } })
    eq(select(2, ns.Raid.LootKeepTick()), "already"); eq(#calls, 0)
    ns = setup(); local R = ns.Raid
    eq(R.LootKeepTick(), true)
    st.method = "group"; now = now + 1 -- changed again within the gap
    eq(select(2, R.LootKeepTick()), "throttled"); eq(#calls, 1)
    now = now + R.LOOT_GAP
    eq(R.LootKeepTick(), true); eq(#calls, 2)
end

function T.test_missing_api_restrictions_and_errors_are_safe()
    local ns = setup({ noapi = true })
    eq(select(2, ns.Raid.LootKeepTick()), "no api")
    ns = setup({ restricted = true })
    eq(select(2, ns.Raid.LootKeepTick()), "restricted"); eq(#calls, 0)
    ns = setup()
    _G.C_PartyInfo.SetLootMethod = function() error("ADDON_ACTION_FORBIDDEN") end
    local ok, why = ns.Raid.LootKeepTick(); eq(ok, false); eq(why, "refused")
    -- no global getter: the C_PartyInfo one may return an Enum number; map it, and never set blindly when it is unknown
    ns = setup(); _G.GetLootMethod = nil; _G.C_PartyInfo.GetLootMethod = function() return 0 end
    eq(select(2, ns.Raid.LootKeepTick()), "already", "enum 0 is free-for-all"); eq(#calls, 0)
    ns = setup(); _G.GetLootMethod = nil; _G.C_PartyInfo.GetLootMethod = function() return 3 end
    eq(ns.Raid.LootKeepTick(), true, "enum 3 is group, differs"); eq(calls[1], 0)
    ns = setup(); _G.GetLootMethod = nil; _G.C_PartyInfo.GetLootMethod = function() return 99 end
    eq(select(2, ns.Raid.LootKeepTick()), "unknown"); eq(#calls, 0)
    ns = setup(); _G.GetLootMethod = nil
    eq(select(2, ns.Raid.LootKeepTick()), "unknown", "no getter at all"); eq(#calls, 0)
end

function T.test_change_right_after_our_own_set_backs_off()
    local ns = setup(); local R = ns.Raid
    eq(R.LootKeepTick(), true)
    st.method = "group"; now = now + 1
    R.OnLootEvent("PARTY_LOOT_METHOD_CHANGED") -- reverted at once: throttled, and the gap grows
    eq(#calls, 1)
    now = now + R.LOOT_GAP + 1
    eq(select(2, R.LootKeepTick()), "throttled", "second try waits longer after a revert"); eq(#calls, 1)
    now = now + 3 * R.LOOT_GAP
    eq(R.LootKeepTick(), true); eq(#calls, 2)
end

function T.test_method_choice_is_checked_and_master_refused()
    local ns = setup({ settings = { lootKeep = true, lootKeepMethod = "master" } })
    eq(ns.Raid.LootKeepMethod(), "freeforall", "master looter needs a target: falls back")
    ns.Settings.Set("lootKeepMethod", "roundrobin"); eq(ns.Raid.LootKeepMethod(), "roundrobin")
    ns.Settings.Set("lootKeepMethod", "junk"); eq(ns.Raid.LootKeepMethod(), "freeforall")
end

function T.test_john_tools_read_and_set_preference_only()
    local ns = setup({ settings = {} })
    ns.Raid.RegisterTools()
    local TL = ns.Tools
    for _, n in ipairs({ "party.keeper_get", "party.keeper_set" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["party.keeper_set"].kind, "action"); eq(TL.reg["party.keeper_get"].kind, "read")
    assert(not TL.reg["party.set_loot_method"], "no protected-looking verb")
    local r = TL.Call("party.keeper_set", { on = true, method = "roundrobin" })
    eq(r.ok, false, "John never turns it on: that stays a click in Settings"); eq(ns.Settings.Get("lootKeep"), false)
    r = TL.Call("party.keeper_set", { method = "roundrobin" })
    assert(r.ok, "choosing the method is allowed"); eq(ns.Settings.Get("lootKeepMethod"), "roundrobin")
    ns.Settings.Set("lootKeep", true) -- the player's click
    eq(#calls, 0, "the tool only stores the preference; the addon logic applies it")
    local g = TL.reg["party.keeper_get"].run({})
    eq(g.on, true); eq(g.method, "roundrobin"); eq(g.leader, true); eq(g.raid, false); eq(g.current, "group")
    Mock.combat = true
    eq(TL.Call("party.keeper_set", { on = false }).err, "in combat", "actions refuse in combat")
    Mock.combat = false
    assert(TL.Call("party.keeper_set", { on = false }).ok); eq(ns.Settings.Get("lootKeep"), false, "John may turn it off")
    ns.Settings.Set("lootKeep", true); Mock.combat = true; eq(ns.Settings.Get("lootKeep"), true)
    Mock.combat = false
end

function T.test_event_handler_runs_keeper()
    local ns = setup()
    local R = ns.Raid
    eq(R.LootKeepEvents.GROUP_ROSTER_UPDATE, true); eq(R.LootKeepEvents.PARTY_LOOT_METHOD_CHANGED, true)
    eq(R.LootKeepEvents.PLAYER_REGEN_ENABLED, true, "retry once combat ends")
    R.OnLootEvent("PARTY_LOOT_METHOD_CHANGED"); eq(#calls, 1)
end

return Mock.sandbox(T)
