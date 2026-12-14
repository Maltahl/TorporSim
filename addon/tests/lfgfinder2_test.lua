-- 4.21 P4.4: the two-pane window frames (master prompt PHASE 4.4). W.Build2Pane creates the 960x580 resizable frame:
-- a four-entry category bar, a left column (quick chips, Groups cards, Players rows, Run again) filled by W.Refresh2
-- from the pure builders, and a right column tab bar with five panes switched by W.SetTab. Frames are guarded: a
-- missing client method never errors, and nothing is built in combat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function frameFactory()
    local made = {}
    local function frame()
        local f = { calls = {} }
        local mt = { __index = function(t, k)
            local v = rawget(t, k)
            if v ~= nil then return v end
            local fn = function(_, a, b) t.calls[#t.calls + 1] = { k, a, b } end
            rawset(t, k, fn); return fn
        end }
        setmetatable(f, mt)
        made[#made + 1] = f
        return f
    end
    return frame, made
end

local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return false end
    local frame, made = frameFactory()
    _G.CreateFrame = frame
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "LFGCards", "LFGWindow")
    return ns, ns.LFGWindow, made
end

local DUNGEONS = {
    { name = "Deadmines", min = 15, max = 24, forever = true, wings = { "GY", "Lib", "Arm", "Cath" } },
    { name = "Stockade", min = 12, max = 20, forever = true },
    { name = "Razorfen Kraul", min = 24, max = 34 },
}

function T.test_build2pane_creates_the_resizable_two_pane_frame()
    local _, W, made = setup()
    _G.UnitLevel = function() return 18 end
    assert(W.Build2Pane(nil))
    local root = W.f2.root
    assert(root, "the root frame exists")
    local size = false
    for _, c in ipairs(root.calls) do if c[1] == "SetSize" then size = c[2] == 960 and c[3] == 580 end end
    assert(size, "the frame is 960x580")
    local resizable = false
    for _, c in ipairs(root.calls) do if c[1] == "SetResizable" then resizable = true end end
    assert(resizable, "the frame is resizable")
    eq(#W.f2.cats, 4, "Dungeons / Raids / Quests & Zones / PvP")
    eq(#W.f2.tabs, 5, "the five right-column tabs")
    eq(W.f2.catLabels[1], "Dungeons"); eq(W.f2.catLabels[4], "PvP")
end

function T.test_refresh2_fills_chips_groups_players_and_run_again()
    local ns, W, made = setup()
    _G.UnitLevel = function() return 18 end
    W.dungeons = DUNGEONS
    W.posts = { { n = "Bo Smith", r = "tank" } }
    W.guild = { { n = "Al Wolf", r = "dps" } }
    W.kills = { ["Stockade"] = 2, ["Deadmines"] = 5 }
    ns.LFGCards.Board = function()
        return {
            { id = 1, leader = "Lead-Realm", leaderLevel = 60, people = { { name = "a" }, { name = "b" } } },
            { id = 2, leader = "Solo-Realm", leaderLevel = 60, members = 1, people = { { name = "Solo-Realm", level = 60 } } },
        }
    end
    assert(W.Build2Pane(nil))
    W.Refresh2()
    eq(#W.f2.chips, 4, "For your level, All, Deadmines, Stockade")
    eq(#W.f2.groups, 2)
    eq(#W.f2.players, 3, "the solo listing plus the chat and guild posts")
    eq(#W.f2.run, 2, "Run again lists the killed instances")
    eq(W.f2.groupTexts[1].leader, "Lead-Realm")
    eq(W.f2.players[1].source, "board")
end

function T.test_settab_switches_panes_and_in_combat_builds_nothing()
    local _, W = setup()
    _G.UnitLevel = function() return 18 end
    assert(W.Build2Pane(nil))
    eq(W.SetTab("filters"), "filters")
    eq(W.tab, "filters")
    eq(W.SetTab("bogus"), nil); eq(W.tab, "filters", "an unknown tab keeps the current one")
    _G.InCombatLockdown = function() return true end
    eq(W.Build2Pane(nil), false, "never built inside a pull")
end

return T