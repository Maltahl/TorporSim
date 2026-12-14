-- 4.21 P3B.3: the in-dungeon run cockpit data (master prompt PHASE 3B.3). Tracker.lua gains the banner + lockout pill,
-- the route-ordered boss portrait row, the 4-column live telemetry strip (time/pace, mobs+XP/hr, gold+Gold/hr, status),
-- the snap-docked Quests and Loot rolls drawer rows, and the [Compact Text | Full Cockpit] toggle. Pure data only;
-- the frames that draw it are Tracker's window and are out of scope for this suite.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset({ level = 60 })
    _G.time = function() return 100 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.CreateFrame = function()
        local f = { scripts = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            return function(s) return s end
        end })
    end
    _G.UIParent, _G.SlashCmdList = { }, {}
    local ns = { Instances = {}, OwnedItems = function() return {} end }
    _G.TorporSim = ns
    assert(loadfile(Mock.addon_dir .. "/Tracker.lua"))("TorporSim", ns)
    ns.Rolls = nil
    return ns, ns.Tracker
end

function T.test_banner_and_lockout_pill()
    local _, TR = setup()
    local b = TR.Banner("Blackrock Spire", 3, 6)
    eq(b.title, "Blackrock Spire"); eq(b.count, "3/6")
    eq(TR.Banner(nil, 0, 0).count, "0/0")
    eq(TR.LockoutPill(1, 5), "1/5")
    eq(TR.LockoutPill(5, 5), "5/5")
end

function T.test_boss_portrait_row_is_route_ordered_with_marks()
    local ns, TR = setup()
    ns.Instances["Blackrock Spire"] = { "Blackrock Spire", {
        { 10376, "Goraluk Rockcrusher", { 18403 } },
        { 10509, "Rend Blackhand", { 18583 } },
    } }
    local bosses = TR.Bosses("Blackrock Spire", { [10376] = true })
    local row = TR.BossRow(bosses, { bis = { ["Rend Blackhand"] = true } })
    eq(#row, 2)
    eq(row[1].name, "Goraluk Rockcrusher"); eq(row[1].state, "done"); eq(row[1].killed, true)
    eq(row[2].name, "Rend Blackhand"); eq(row[2].state, "next"); eq(row[2].bis, true)
    eq(TR.BossRow(nil, {}), nil)
end

function T.test_telemetry_strip_rates_per_hour_and_status_column()
    local _, TR = setup()
    local run = { start = 100, finished = 400 } -- 300 s
    local st = { mobs = 42, learned = 9, xp = 1500, gold = 100000, deaths = 1, mana = 87, threat = 34, lockout = { 1, 5 } }
    local tel = TR.Telemetry(run, st)
    eq(tel.mobs.trash, 42); eq(tel.mobs.learned, 9); eq(tel.mobs.xp, 1500)
    eq(tel.mobs.xphr, 1500 / 300 * 3600)
    eq(tel.gold.copper, 100000); eq(tel.gold.goldhr, 100000 / 300 * 3600)
    eq(tel.status.deaths, 1); eq(tel.status.mana, 87); eq(tel.status.threat, 34)
    eq(tel.status.lockouts, "1/5")
    -- a fresh run never divides by zero: the rate floor is one minute
    local tel2 = TR.Telemetry({ start = 100 }, { xp = 600, gold = 600 })
    eq(tel2.mobs.xphr, 36000); eq(tel2.gold.goldhr, 36000)
    eq(TR.Telemetry(nil, nil).status.lockouts, "0/5")
end

function T.test_quests_drawer_rows_mark_missing_and_progress()
    local _, TR = setup()
    local rows = TR.QuestDrawer({
        { name = "Return to Kor", state = "done" },
        { name = "The Culling", state = "active", progress = { 3, 10 } },
        { name = "One Tough Commando", state = "missing" },
    })
    eq(rows[1].text, "✓ Return to Kor"); eq(rows[1].done, true)
    eq(rows[2].text, "The Culling 3/10"); eq(rows[2].missing, nil)
    eq(rows[3].text, "! One Tough Commando — Not in your quest log"); eq(rows[3].missing, true)
end

function T.test_rolls_drawer_uses_johns_verdict_pills()
    local ns, TR = setup()
    ns.Rolls = { Decide = function(f) return { verdict = f.v, reason = "r", value = f.value or 0 } end }
    local rows = TR.RollDrawer({
        { item = "Ebon Hand", link = "item:18403", v = "need", value = 25000 },
        { item = "Junk", link = "item:1", v = "de" },
    })
    eq(#rows, 2)
    eq(rows[1].item, "Ebon Hand"); eq(rows[1].verdict, "need"); eq(rows[1].pill, "Need +2.5%")
    eq(rows[2].verdict, "de"); eq(rows[2].pill, "DE")
end

function T.test_compact_toggle_persists()
    local _, TR = setup()
    eq(TR.Compact(), false, "default is the full cockpit")
    TR.SetCompact(true)
    eq(TR.Compact(), true)
    eq(_G.TorporSimDB.cockpitCompact, true, "the toggle survives a reload")
    TR.SetCompact(false)
    eq(TR.Compact(), false)
end

return T