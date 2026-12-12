-- 4.20 F237 (naowh-gear-score): one number on the item-level scale, shared on the guild lane (consent "gear", out of combat), and the
-- last known score of guildmates kept for the offline roster (cap 400, 45 days).
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}

local SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }
local function set(q, il, over)
    local t = {}
    for _, s in ipairs(SLOTS) do t[s] = { q = q, il = il, loc = s == 16 and "INVTYPE_WEAPON" or "INVTYPE_X" } end
    for k, v in pairs(over or {}) do t[k] = v or nil end
    return t
end
local function setup(opts)
    local ns = F.setup(opts)
    assert(loadfile(F.Mock.addon_dir .. "/GearScore.lua"))("TorporSim", ns)
    return ns, ns.GearScore
end
local function near(a, b) assert(a and math.abs(a - b) < 1e-6, tostring(a) .. " ~= " .. tostring(b)) end

function T.test_full_epic_set_scores_its_level()
    local _, GS = setup()
    near(GS.ScoreOf(set(4, 40)), 40)
end

function T.test_two_hander_takes_both_hand_weights()
    local _, GS = setup()
    near(GS.ScoreOf(set(4, 40, { [16] = { q = 4, il = 40, loc = "INVTYPE_2HWEAPON" }, [17] = false })), 40)
end

function T.test_blue_below_epic_green_below_blue()
    local _, GS = setup()
    local e, b, g = GS.ScoreOf(set(4, 60)), GS.ScoreOf(set(3, 60)), GS.ScoreOf(set(2, 60))
    assert(e > b and b > g, e .. " " .. b .. " " .. g)
    near(b, 0.82 * 60 - 2.0); near(g, 0.70 * 60 - 5.2)
end

function T.test_empty_chest_costs_more_than_empty_ring()
    local _, GS = setup()
    assert(GS.ScoreOf(set(4, 40, { [5] = false })) < GS.ScoreOf(set(4, 40, { [11] = false })))
end

function T.test_shirt_tabard_ignored_and_nothing_worn_is_zero()
    local _, GS = setup()
    local t = set(4, 40); t[4] = { q = 4, il = 300 }; t[19] = { q = 4, il = 300 }
    near(GS.ScoreOf(t), 40)
    near(GS.ScoreOf({}), 0)
end

function T.test_negative_line_floors_at_zero()
    local _, GS = setup()
    near(GS.ScoreOf(set(1, 5)), 0) -- starter whites: the line goes negative, counts 0
end

function T.test_unloaded_item_incomplete_not_shared()
    local ns, GS = setup()
    ns.Consent.Set("gear", true)
    _G.GetInventoryItemLink = function(_, s) return s == 1 and "|Hitem:1:0|h[x]|h" or nil end
    _G.C_Item = { GetItemInfo = function() return nil end }
    local s, why = GS.Own()
    assert(s == nil and why == "incomplete")
    assert(GS.Share() == false and #F.sent == 0)
end

local function wearEpics()
    _G.GetInventoryItemLink = function(_, s) return (s ~= 4 and s ~= 19 and s <= 18) and ("|Hitem:" .. (100 + s) .. ":0|h[x]|h") or nil end
    _G.C_Item = { GetItemInfo = function(l) local id = tonumber(tostring(l):match("item:(%d+)")) or l
        return "x", nil, 4, 52, nil, nil, nil, nil, id == 116 and "INVTYPE_WEAPON" or "INVTYPE_HEAD" end }
end

function T.test_share_needs_consent()
    local ns, GS = setup()
    wearEpics()
    assert(GS.Share() == false)
    ns.Comm.Pump(5000)
    assert(#F.sent == 0, "no consent: nothing sent")
    ns.Consent.Set("gear", true)
    assert(GS.Share() == true)
    ns.Comm.Pump(5001)
    assert(#F.sent == 1 and F.sent[1]:find("|G|", 1, true) and F.sent[1]:find("520;", 1, true), tostring(F.sent[1]))
end

function T.test_share_once_per_swap_burst()
    local q = {}
    local ns, GS = setup()
    _G.C_Timer = { After = function(_, fn) q[#q + 1] = fn end }
    ns.Consent.Set("gear", true); wearEpics()
    local n = 0
    local real = GS.Share
    GS.Share = function() n = n + 1; return real() end
    for _ = 1, 5 do GS.OnEvent("PLAYER_EQUIPMENT_CHANGED") end
    for _, fn in ipairs(q) do fn() end
    assert(n == 1, n)
end

function T.test_share_waits_combat()
    local ns, GS = setup()
    ns.Consent.Set("gear", true); wearEpics()
    F.combat = true
    assert(GS.Share() == false and GS.waiting)
    GS.OnEvent("PLAYER_REGEN_ENABLED")
    F.combat = false
    GS.OnEvent("PLAYER_REGEN_ENABLED")
    ns.Comm.Pump(5000)
    assert(#F.sent == 1)
end

function T.test_receive_saves_guildmates_and_answers_asks_once_a_minute()
    local ns, GS = setup()
    ns.Consent.Set("gear", true); wearEpics()
    assert(GS.OnMsg("Alice-Realm", "1;423;58"))
    local r = GS.Of("Alice-Realm")
    assert(r and r.s == 423 and r.l == 58 and r.t == F.NOW)
    assert(GS.Line("Alice-Realm") == "Gear score 42.3", tostring(GS.Line("Alice-Realm")))
    for _, bad in ipairs({ "1;abc;5", "1;99999;5", "1;5;0", "2;10;10", "1;10;10;x", "" }) do assert(not GS.OnMsg("Bob-Realm", bad), bad) end
    assert(GS.Of("Bob-Realm") == nil)
    -- an ask: answered once, the next ask within 60 s is not
    F.clock = 2000
    assert(GS.OnMsg("Bob-Realm", "R") == true)
    F.clock = 2030
    assert(GS.OnMsg("Cy-Realm", "R") == false)
    F.clock = 2061
    assert(GS.OnMsg("Cy-Realm", "R") == true)
end

function T.test_saved_guild_scores_cap_and_age()
    local ns, GS = setup()
    _G.TorporSimDB = _G.TorporSimDB or {}
    local db = {}
    for i = 1, 400 do db["p" .. i] = { s = 100, l = 60, t = F.NOW - 1000 + i } end
    db.old = { s = 1, l = 1, t = F.NOW - 46 * 86400 }
    db.bad = "x"
    _G.TorporSimDB.gsGuild = db
    assert(GS.OnMsg("Alice-Realm", "1;423;58"))
    local n = 0
    for _ in pairs(_G.TorporSimDB.gsGuild) do n = n + 1 end
    assert(n == 400, n)
    assert(db.old == nil and db.bad == nil and db.p1 == nil and db.p2 ~= nil)
    -- an offline guildmate's saved score shows its age
    _G.TorporSimDB.gsGuild[GS.Key("Bob-Realm")] = { s = 300, l = 50, t = F.NOW - 3 * 86400 }
    assert(GS.Line("Bob-Realm") == "Gear score 30.0 (3 d ago)", tostring(GS.Line("Bob-Realm")))
    assert(ns)
end

return F.wrap(T)
