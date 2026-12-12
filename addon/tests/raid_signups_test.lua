-- 4.20 Raid-Helper in game (Raid.lua): the next raid's sign-ups and comp from the signed "signups" update (TorporSync -> Updates.lua);
-- "Invite signed-up" invites one player per click (and never faster than 1.5 s), skipping me, those in the group and those invited;
-- warnings for a missing attunement and an empty consumable kit; the comp's group layout applied on click (raid leader or assistant).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local NOW, clock = 1800000000, 100
local function setup(items, comp)
    Mock.reset()
    local ns = Mock.load("Json", "Import", "Export", "Updates", "Raid")
    clock = 100
    _G.time = function() return NOW end
    _G.GetTime = function() return clock end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" end end
    _G.TorporSimDB = { site = { items = { signups = { id = "signups-1", ts = NOW - 60, d = { items = items, comp = comp } } } } }
    return ns
end
local RAID = "Onyxia Friday"
local function su(who, status, role, extra)
    local e = { event = RAID, start = NOW + 3600, who = who, status = status or "yes", role = role or "melee", cls = "warrior" }
    for k, v in pairs(extra or {}) do e[k] = v end
    return e
end

function T.test_next_raid_from_the_signed_update()
    local ns = setup({ su("Torpor Furyvein", "yes", "healer", { miss = "Onyxia's Lair" }), su("Bob"), su("Ann Lee", "maybe"),
        { event = "Later", start = NOW + 9 * 86400, who = "Cy", status = "yes" } }, { event = RAID, start = NOW + 3600, groups = { { "Bob", "Torpor Furyvein" }, { "Ann Lee" } } })
    local n = ns.Raid.NextRaid()
    eq(n.event, RAID); eq(#n.list, 3, "only the next raid's sign-ups")
    eq(n.comp.groups[1][1], "Bob")
    eq(setup({}).Raid.NextRaid(), nil, "no sign-ups: no strip")
end

function T.test_invite_one_per_click_skips_me_group_and_invited_and_waits_1_5_s()
    local ns = setup({ su("Torpor Furyvein"), su("Bob Stone"), su("Ann Lee", "maybe"), su("Cy Dale"), su("Di Rex") })
    local invited = {}
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    _G.GetNumGroupMembers = function() return 2 end
    _G.IsInRaid = function() return false end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" elseif u == "party1" then return "Di", "Rex" end end
    eq(ns.Raid.ToInvite(), 2, "Bob and Cy: not me, not Ann (maybe), not Di (in my party)")
    eq(ns.Raid.InviteNext(), "Bob Stone"); eq(invited[1], "Bob-Stone", "one InviteUnit, the client's First-Surname form"); eq(#invited, 1)
    eq(ns.Raid.InviteNext(), nil, "a second click within 1.5 s does nothing"); eq(#invited, 1)
    clock = clock + 1.6
    eq(ns.Raid.InviteNext(), "Cy Dale"); eq(#invited, 2)
    clock = clock + 2
    eq(ns.Raid.InviteNext(), nil, "everyone invited"); eq(ns.Raid.ToInvite(), 0)
    _G.C_PartyInfo, _G.GetNumGroupMembers, _G.IsInRaid = nil, nil, nil
end

function T.test_warnings_attunement_and_consumables()
    local ns = setup({ su("Torpor Furyvein", "yes", "tank", { miss = "Onyxia's Lair" }), su("Bob Stone", "yes", "melee", { miss = "Onyxia's Lair" }), su("Cy Dale") })
    ns.Orders = { KITS = { tank = { label = "Tank", bis = { { 13510, 1 } }, budget = { { 3928, 5 } } } } }
    _G.C_Item = { GetItemCount = function() return 0 end }
    local w = table.concat(ns.Raid.Warnings(ns.Raid.NextRaid()), "\n")
    assert(w:find("Onyxia's Lair attunement missing: Torpor Furyvein, Bob Stone", 1, true), w)
    assert(w:find("none of the Tank kit", 1, true), "my kit is empty: " .. w)
    _G.C_Item = { GetItemCount = function(id) return id == 3928 and 5 or 0 end }
    w = table.concat(ns.Raid.Warnings(ns.Raid.NextRaid()), "\n")
    assert(not w:find("kit", 1, true), "some of the kit in the bags: no consumables warning")
    _G.C_Item = nil
end

function T.test_apply_layout_is_one_move_per_click_and_never_in_combat()
    local ns = setup({ su("Bob Stone") }, { event = RAID, start = NOW + 3600, groups = { { "Bob Stone" }, { "Torpor Furyvein", "Ann Lee" } } })
    local roster = { { "Torpor-Furyvein", 1 }, { "Bob-Stone", 2 }, { "Ann-Lee", 1 }, { "Out-Sider", 3 } }
    _G.IsInRaid = function() return true end
    _G.GetNumGroupMembers = function() return #roster end
    _G.UnitIsGroupLeader = function() return true end
    _G.GetRaidRosterInfo = function(i) local r = roster[i]; if r then return r[1], 2, r[2] end end
    local moves = {}
    _G.SetRaidSubgroup = function(i, g) moves[#moves + 1] = roster[i][1] .. ">" .. g; roster[i][2] = g end
    _G.SwapRaidSubgroup = function(i, j) moves[#moves + 1] = roster[i][1] .. "<>" .. roster[j][1] end
    eq(#ns.Raid.LayoutPlan(), 3, "three moves planned, none made yet")
    eq(#moves, 0, "planning moves nobody")
    _G.InCombatLockdown = function() return true end
    eq(ns.Raid.ApplyLayout(), nil, "no group moves in combat")
    eq(#moves, 0)
    _G.InCombatLockdown = function() return false end
    eq(ns.Raid.ApplyLayout(), 2, "one click, one move, 2 left")
    eq(table.concat(moves, ","), "Torpor-Furyvein>2", "names not in the comp stay put")
    eq(ns.Raid.ApplyLayout(), 1)
    eq(ns.Raid.ApplyLayout(), 0)
    eq(#moves, 3)
    eq(ns.Raid.ApplyLayout(), 0, "nothing left to move")
    eq(#moves, 3)
    _G.UnitIsGroupLeader = function() return false end
    _G.UnitIsGroupAssistant = function() return false end
    eq(ns.Raid.ApplyLayout(), nil, "only the leader or an assistant moves people")
    eq(ns.Raid.LayoutPlan(), nil)
    _G.InCombatLockdown = nil
    _G.IsInRaid, _G.GetNumGroupMembers, _G.UnitIsGroupLeader, _G.UnitIsGroupAssistant, _G.GetRaidRosterInfo, _G.SetRaidSubgroup, _G.SwapRaidSubgroup = nil, nil, nil, nil, nil, nil, nil
end
return T
