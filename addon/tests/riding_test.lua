-- Progress.lua (4.20): riding and known mounts for the site's mount goals (aggro server/mount-goal.js). riding = the Riding skill rank from
-- the Forever riding spells (33388 Apprentice = 75, 33391 Journeyman = 150; Butler.lua B.RIDING). No mount journal list: it is account-wide.
-- Fake client by default.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    _G.IsPlayerSpell, _G.IsSpellKnown = nil, nil
    return Mock.load("Progress")
end

function T.test_riding_rank_from_the_riding_spells()
    local ns = setup()
    local known = { [33388] = true }
    _G.IsPlayerSpell = function(id) return known[id] == true end
    assert(ns.Progress.Export().riding == 75, "Apprentice Riding")
    known[33391] = true
    assert(ns.Progress.Export().riding == 150, "Journeyman Riding")
    known = {}
    assert(ns.Progress.Export().riding == 0, "none known: 0")
end

function T.test_no_api_no_field()
    local ns = setup()
    local p = ns.Progress.Export() or {}
    assert(p.riding == nil)
end

return T
