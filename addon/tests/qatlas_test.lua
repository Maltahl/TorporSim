-- F204 quest list per zone (QuestList.lua, spec naowh-quest-atlas.md): every quest of a zone for this character with its status and
-- why-not reason, the zone's done count, the chain step; one snapshot read per refresh (stale flag or 60 s); John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a small Elwynn: 1 done, 2 needs 1 (open), 3 needs 2 (needs earlier), 4 closed by 5 (in log), 6 mage only, 7 level 30, 8 skill gate,
-- 9 not offered on Forever, 10 in Westfall
local Q = {
    [1] = { n = "Wolves", l = 2, m = 1, z = "Elwynn Forest" },
    [2] = { n = "Kobolds", l = 4, m = 2, pg = { 1 }, z = "Elwynn Forest" },
    [3] = { n = "More Kobolds", l = 6, m = 4, pg = { 2 }, z = "Elwynn Forest" },
    [4] = { n = "Red Choice", l = 7, m = 5, x = { 5 }, z = "Elwynn Forest" },
    [5] = { n = "Blue Choice", l = 7, m = 5, x = { 4 }, z = "Elwynn Forest" },
    [6] = { n = "Arcane Lessons", l = 5, m = 4, c = 128, z = "Elwynn Forest" },
    [7] = { n = "Far Away", l = 32, m = 30, z = "Elwynn Forest" },
    [8] = { n = "Smithing", l = 10, m = 5, sk = { 164, 50 }, z = "Elwynn Forest" },
    [9] = { n = "Gone Quest", l = 3, m = 1, z = "Elwynn Forest" },
    [10] = { n = "Westfall One", l = 12, m = 10, z = "Westfall" },
    [11] = { n = "Deep Chain", l = 8, m = 6, pg = { 3 }, ps = { 12, 13 }, z = "Elwynn Forest" },
    [12] = { n = "Alt A", l = 5, m = 1 }, [13] = { n = "Alt B", l = 5, m = 1 },
    [14] = { n = "Old Quest", l = 40, m = 1, z = "Elwynn Forest" },
}
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimCharDB = {}
    _G.UnitClass = function() return "Warrior", "WARRIOR", 1 end
    _G.UnitLevel = function() return o.level or 6 end
    local reads = { done = 0 }
    _G.C_QuestLog = {
        GetAllCompletedQuestIDs = function() reads.done = reads.done + 1; return o.done or { 1 } end,
        GetNumQuestLogEntries = function() return #(o.log or { 5 }) end,
        GetInfo = function(i) return { questID = (o.log or { 5 })[i], isHeader = false } end,
    }
    _G.GetProfessions = function() return nil end
    local ns = Mock.load("Json", "Settings", "Tools", "Journal", "QuestGraph", "QuestList")
    ns.GD = { Data = function() return { qg = { q = Q, who = {} } } end }
    ns.Journal.NOT_OFFERED[9] = true
    ns.QuestList.Stale()
    return ns, reads
end

function T.test_status_order_and_reasons()
    local ns = setup()
    local QL = ns.QuestList
    local z = QL.Zone("Elwynn Forest")
    local by = {}
    for _, r in ipairs(z.rows) do by[r.id] = r end
    eq(by[1].st, "done", "1"); eq(by[2].st, "open", "2"); eq(by[3].st, "earlier", "3")
    assert(by[3].why:find("Kobolds", 1, true), by[3].why)
    eq(by[5].st, "log", "5"); eq(by[4].st, "closed", "4"); assert(by[4].why:find("Blue Choice", 1, true), by[4].why)
    eq(by[6], nil, "a mage quest is not a warrior's")
    eq(by[7].st, "high", "7"); assert(by[7].why:find("30", 1, true))
    eq(by[8].st, "skill", "8"); assert(by[8].why:find("Blacksmithing", 1, true), by[8].why)
    eq(by[9].st, "gone", "9")
    eq(by[10], nil, "Westfall quest not in Elwynn")
end

function T.test_needs_earlier_lists_three_names()
    local ns = setup({ done = {} })
    local QL = ns.QuestList
    -- 11 needs 3 (not done) and one of 12/13
    local st, why = QL.Status(11, Q[11], QL.Env())
    eq(st, "earlier")
    local n = select(2, why:gsub(",", ",")) + 1
    assert(n <= 3, why)
end

function T.test_zone_count_leaves_out_closed_and_gone_and_reaches_100()
    local ns = setup()
    local z = ns.QuestList.Zone("Elwynn Forest")
    -- counted: 1 done, 2, 3, 5 log, 7, 8, 11, 14 = 8; done = 1 (log is not done)
    eq(z.total, 8, "total"); eq(z.done, 1, "done")
    ns = setup({ done = { 1, 2, 3, 5, 7, 8, 11, 14 }, log = {}, level = 60 })
    z = ns.QuestList.Zone("Elwynn Forest")
    eq(z.done, z.total, "100 %")
end

function T.test_required_level_floor_minus_10()
    local ns = setup({ level = 30 })
    local st = ns.QuestList.Status(14, Q[14], ns.QuestList.Env())
    eq(st, "open", "quest level 40, min level 1 -> 30 is enough")
    ns = setup({ level = 29 })
    eq((ns.QuestList.Status(14, Q[14], ns.QuestList.Env())), "high")
end

function T.test_chain_step()
    local ns = setup({ done = { 1 } })
    local s = ns.QuestList.Step(3)
    eq(s, "Chain 2/3", "1 done, on 2 of 1-2-3")
    eq(ns.QuestList.Step(1), nil, "no chain")
end

function T.test_refresh_only_when_stale_or_60s()
    local ns, reads = setup()
    local QL, t = ns.QuestList, 1000
    _G.GetTime = function() return t end
    QL.Stale(); QL.Env(); QL.Env(); QL.Zone("Elwynn Forest")
    eq(reads.done, 1, "one read")
    t = t + 30; QL.Env(); eq(reads.done, 1, "30 s")
    t = t + 31; QL.Env(); eq(reads.done, 2, "after 60 s")
    QL.Stale(); QL.Env(); eq(reads.done, 3, "stale")
end

function T.test_zones_list_and_count()
    local ns = setup()
    local zs = ns.QuestList.Zones()
    eq(#zs, 2); eq(zs[1], "Elwynn Forest"); eq(zs[2], "Westfall")
    local d, t = ns.QuestList.Count("Elwynn Forest")
    eq(d, 1); eq(t, 8)
    eq(ns.QuestList.Count("Nowhere"), nil)
end

function T.test_zone_index_built_once_per_graph()
    local ns = setup()
    local reads, q = 0, {}
    for id, e in pairs(Q) do -- every quest counts its zone reads
        q[id] = setmetatable({}, { __index = function(_, k) if k == "z" then reads = reads + 1 end; return e[k] end })
    end
    ns.GD = { Data = function() return { qg = { q = q, who = {} } } end }
    ns.QuestList.Stale()
    for _, z in ipairs(ns.QuestList.Zones()) do ns.QuestList.Count(z) end
    ns.QuestList.Stale(); ns.QuestList.Count("Elwynn Forest"); ns.QuestList.Count("Westfall")
    local n = 0
    for _ in pairs(Q) do n = n + 1 end
    assert(reads <= n, "each quest's zone read once per graph, not once per zone: " .. reads .. " reads for " .. n .. " quests")
    eq(ns.QuestList.Count("Westfall"), 0, "Westfall: 0 done"); eq(select(2, ns.QuestList.Count("Elwynn Forest")), 8)
end

function T.test_john_tool_zone()
    local ns = setup()
    local tool = ns.Tools.reg["quests.zone"]
    assert(tool and tool.kind == "read")
    local r = tool.run({ zone = "Elwynn Forest" })
    eq(r.done, 1); eq(r.total, 8); eq(r.next[1], "Kobolds")
end

-- Hide done is kept per character; a zone where everything is done and hidden says so in the foot (fake client, _G put back after)
function T.test_hide_done_persists_and_says_all_done()
    local G0, fmt0 = {}, string.format
    for k, v in pairs(_G) do G0[k] = v end
    local ok, err = pcall(function()
        local W = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_frames.lua")
        Mock.reset(); W.install({}); Mock.client(W)
        _G.TorporSimCharDB = {}
        _G.C_QuestLog = { GetAllCompletedQuestIDs = function() return { 1 } end }
        local function page()
            local ns = Mock.load("Json", "Settings", "Tools", "Panels", "Journal", "QuestGraph", "QuestList")
            ns.GD = { Data = function() return { qg = { q = { [1] = { n = "Wolves", l = 2, m = 1, z = "Elwynn Forest" } }, who = {} } } end }
            ns.QuestList.Stale()
            local f = ns.QuestList.Build(_G.CreateFrame("Frame", nil, _G.UIParent))
            f:Refresh()
            return f
        end
        local function find(f, kind, pat)
            for _, x in ipairs(kind == "btn" and { f:GetChildren() } or { f:GetRegions() }) do
                local t = x.GetText and x:GetText()
                if type(t) == "string" and t:find(pat, 1, true) then return x end
            end
        end
        local f = page()
        find(f, "btn", "Hide done"):Click()
        eq(_G.TorporSimCharDB.questsHideDone, true, "kept per character")
        assert(find(f, "fs", "Everything here is done: click Hide done to show it"), "the foot says why the list is empty")
        f = page() -- next session
        assert(find(f, "fs", "Everything here is done"), "still hidden after a reload")
    end)
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
    if not ok then error(err, 0) end
end

return T
