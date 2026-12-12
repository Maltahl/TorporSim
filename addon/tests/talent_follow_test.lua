-- F091: followed talent build (spend new points on the recommended build, out of combat), tree revisions, respec guard.
-- Fakes for C_Traits / C_ClassTalents; spec naowh-training.md 4.1, 4.3, 9.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function load()
    Mock.reset()
    _G.TorporSimCharDB, _G.TorporSimDB, _G.CreateFrame = nil, nil, nil
    local ns = {}
    for _, f in ipairs({ "Theme", "Diagnostics", "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.InCombatLockdown = function() return Mock.combat end
    return ns, ns.Talents
end

-- fake client tree: node id = spell id of the first tree's talents; `points` free, `ranks` the live ranks
local function world(ns, TL, points)
    local w = { points = points or 5, ranks = {}, bought = 0, commits = 0, purchases = {}, ids = {} }
    local nodes = {}
    for _, tree in ipairs(TL.Layout("SHAMAN")) do
        for _, c in ipairs(tree.talents) do if c.spellId then nodes[#nodes + 1] = c.spellId; w.ids[c.name] = c.spellId end end
    end
    _G.C_ClassTalents = { GetActiveConfigID = function() return 7 end }
    _G.C_Traits = {
        GetConfigInfo = function() return { treeIDs = { 1 } } end,
        GetTreeNodes = function() return nodes end,
        GetNodeInfo = function(_, n)
            return { entryIDs = { n }, currentRank = w.ranks[n] or 0, canPurchaseRank = w.points > 0 }
        end,
        GetEntryInfo = function(_, e) return { definitionID = e } end,
        GetDefinitionInfo = function(d) return { spellID = d } end,
        PurchaseRank = function(_, n)
            if w.points <= 0 then return false end
            w.points = w.points - 1; w.ranks[n] = (w.ranks[n] or 0) + 1; w.bought = w.bought + 1
            w.purchases[#w.purchases + 1] = n
            return true
        end,
        CommitConfig = function() w.commits = w.commits + 1; if w.onCommit then w.onCommit() end return true end,
    }
    TL.ResetNodes()
    return w
end

local function names(pts) local o = {} for i, p in ipairs(pts) do o[i] = p.name end return o end

function T.test_build_points_order_and_ranks()
    local ns, TL = load()
    local lay = TL.Layout("SHAMAN")
    local pts, dropped = TL.BuildPoints("11-0-0", "SHAMAN")
    assert(#pts == 2 and #dropped == 0, "two points")
    assert(pts[1].name == lay[1].talents[1].name and pts[2].name == lay[1].talents[2].name, "string order within a row")
    assert(pts[1].spellId == lay[1].talents[1].spellId)
end

function T.test_build_rules_reject()
    local ns, TL = load()
    local lay = TL.Layout("SHAMAN")
    local idx
    for i, c in ipairs(lay[1].talents) do if c.row == 2 then idx = i; break end end
    local s = string.rep("0", idx - 1) .. "1-0-0"
    local pts, dropped = TL.BuildPoints(s, "SHAMAN")
    assert(#pts == 0 and #dropped == 1, "row 2 point with no points above is dropped")
    local ok, why = TL.CheckBuild(s, "SHAMAN")
    assert(ok == false and why, "imported string refused")
    assert(TL.CheckBuild("11-0-0", "SHAMAN") == true)
    assert(TL.CheckBuild("1111111111111111111-5555555555555555555-5555555555555555555", "SHAMAN") == false, "over 51 points refused")
end

function T.test_revision_drops_repurposed()
    local ns, TL = load()
    local lay = TL.Layout("SHAMAN")
    local first = lay[1].talents[1].name
    TL.REVISIONS.SHAMAN = { rev = 2, repurposed = { [2] = { first } } }
    local old = TL.BuildPoints("21-0-0", "SHAMAN", 1)
    assert(#old == 1 and old[1].name == lay[1].talents[2].name,
        "re-purposed node dropped, later points kept in order: " .. table.concat(names(old), ","))
    assert(#TL.BuildPoints("21-0-0", "SHAMAN", 2) == 3 and #TL.BuildPoints("21-0-0", "SHAMAN") == 3, "built on / read against today's tree")
    assert(TL.Revision("SHAMAN") == 2 and TL.Revision("MAGE") == 1)
end

function T.test_unknown_spell_dropped_with_diag()
    local ns, TL = load()
    local w = world(ns, TL)
    w.ids = nil
    local lay = TL.Layout("SHAMAN")
    local gone = lay[1].talents[1].spellId
    local base = C_Traits_GetTreeNodes
    local nodes = _G.C_Traits.GetTreeNodes()
    local kept = {}
    for _, n in ipairs(nodes) do if n ~= gone then kept[#kept + 1] = n end end
    _G.C_Traits.GetTreeNodes = function() return kept end
    TL.ResetNodes()
    local m = TL.NodeWant("11-0-0", "SHAMAN")
    local n = 0 for _ in pairs(m) do n = n + 1 end
    assert(n == 1, "the missing talent is dropped")
    local errs = _G.TorporSimDB and _G.TorporSimDB.errors
    assert(errs and #errs == 1 and errs[1].msg:find("TorporSim", 1, true), "one diag line")
end

local function follow(ns, TL, rec, points)
    local w = world(ns, TL, points)
    assert(TL.SetRecommended(rec))
    TL.SetFollow(true)
    return w
end

function T.test_follow_learns_out_of_combat_only()
    local ns, TL = load()
    local w = follow(ns, TL, "11-0-0", 5)
    Mock.combat = true
    assert(TL.LearnPass() == nil and w.bought == 0, "no PurchaseRank in combat")
    TL.OnFollowEvent("TRAIT_TREE_CURRENCY_INFO_UPDATED")
    assert(w.bought == 0 and w.commits == 0)
    Mock.combat = false
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(w.bought == 2 and w.commits == 1, "buys the build, commits once: " .. w.bought .. "/" .. w.commits)
    Mock.combat = false
end

function T.test_follow_stops_at_first_refusal_and_never_unfollowed()
    local ns, TL = load()
    local w = world(ns, TL, 1)
    assert(TL.SetRecommended("11-0-0"))
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(w.bought == 0, "not following: nothing bought")
    TL.SetFollow(true)
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(w.bought == 1 and w.commits == 1, "one free point, one purchase, one commit")
    assert(TL.Following() == true)
end

function T.test_follow_reentry_guard()
    local ns, TL = load()
    local w = follow(ns, TL, "11-0-0", 5)
    local passes = 0
    local orig = _G.C_Traits.PurchaseRank
    _G.C_Traits.PurchaseRank = function(...) passes = passes + 1; return orig(...) end
    w.onCommit = function() TL.OnFollowEvent("TRAIT_TREE_CURRENCY_INFO_UPDATED"); TL.OnFollowEvent("PLAYER_REGEN_ENABLED") end
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(passes == 2 and w.commits == 1, "a commit's own events start no second pass: " .. passes .. "/" .. w.commits)
end

function T.test_respec_guard_stops_follow()
    local ns, TL = load()
    local w = follow(ns, TL, "11-0-0", 5)
    local lay = TL.Layout("SHAMAN")
    local other = lay[1].talents[5].spellId
    w.ranks[other] = 1 -- a live point the build does not hold
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(TL.Following() == false, "follow stopped")
    assert(w.bought == 0 and w.commits == 0, "never buys, never refunds")
    local line = TL.FollowLine()
    assert(type(line) == "string" and line ~= "" and not line:find("\n"), "one line")
end

function T.test_follow_guards_class_and_config()
    local ns, TL = load()
    local w = follow(ns, TL, "11-0-0", 5)
    _G.UnitClass = function() return "Mage", "MAGE" end
    assert(TL.LearnPass() == nil and w.bought == 0, "class without layout/match")
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.C_ClassTalents.GetActiveConfigID = function() return nil end
    assert(TL.LearnPass() == nil and w.bought == 0, "no active config")
end

function T.test_follow_tools()
    local ns, TL = load()
    local reg = {}
    ns.Tools = { Register = function(n, d) reg[n] = d; return true end }
    TL.RegisterTools()
    assert(reg["talents.follow_status"] and reg["talents.follow_status"].kind == "read")
    assert(reg["talents.follow"] and reg["talents.follow"].kind == "action")
    local r = reg["talents.follow_status"].run({})
    assert(r.on == false and r.rev == 1)
    assert(TL.SetRecommended("11-0-0"))
    reg["talents.follow"].run({ on = true })
    assert(TL.Following() == true and reg["talents.follow_status"].run({}).on == true)
    reg["talents.follow"].run({ on = false })
    assert(TL.Following() == false)
end

function T.test_export_build_fields()
    local ns, TL = load()
    assert(TL.SetRecommended("11-0-0"))
    TL.SetFollow(true)
    local e = TL.Export()
    assert(e.follow == true and e.rev == 1 and e.points == 2, "follow, revision, point count only")
    assert(e.line == nil and e.string == nil, "no build string or private text")
end

function T.test_follow_events_registered_on_login_from_saved_db()
    Mock.reset()
    local frames = {}
    _G.TorporSimCharDB = nil
    _G.CreateFrame = function()
        local f = { ev = {}, scripts = {} }
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:UnregisterEvent(e) self.ev[e] = nil end
        function f:SetScript(n, fn) self.scripts[n] = fn end
        frames[#frames + 1] = f
        return f
    end
    local ns = {}
    for _, f in ipairs({ "Theme", "Diagnostics", "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    assert(_G.TorporSimCharDB == nil, "no DB created at file load")
    _G.TorporSimCharDB = { follow = true } -- SavedVariables arrive after load
    for _, f in ipairs(frames) do if f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_LOGIN") end end
    local got
    for _, f in ipairs(frames) do if f.ev.TRAIT_TREE_CURRENCY_INFO_UPDATED then got = f end end
    assert(got and got.ev.PLAYER_REGEN_ENABLED, "follow events registered after login")
    _G.TorporSimCharDB.follow = nil
    for _, f in ipairs(frames) do if f.scripts.OnEvent then f.scripts.OnEvent(f, "PLAYER_ENTERING_WORLD") end end
    assert(not got.ev.TRAIT_TREE_CURRENCY_INFO_UPDATED, "re-synced on entering world")
end

function T.test_follow_tolerates_nil_purchase_return()
    local ns, TL = load()
    local w = follow(ns, TL, "11-0-0", 5)
    local orig = _G.C_Traits.PurchaseRank
    _G.C_Traits.PurchaseRank = function(...) orig(...) end -- returns nil like some clients
    TL.OnFollowEvent("PLAYER_REGEN_ENABLED")
    assert(w.bought == 2 and w.commits == 1, "nil return judged by currentRank: " .. w.bought .. "/" .. w.commits)
end

return Mock.sandbox(T)
