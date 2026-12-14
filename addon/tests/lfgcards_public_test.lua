-- 4.21 P4.1: the public LFG board is unblocked out of the box (master prompt PHASE 4.1). Searching and reading the
-- public C_LFGList board sends zero private data, so it must work with the "lfgcards" consent OFF; the consent keeps
-- gating only the TorporSimLFG addon whispers (pings, applies, applicant cards). readOne grows leader + member rows
-- from GetSearchResultLeaderInfo / GetSearchResultPlayerInfo, skipping secret values, and the Blizzard
-- VanillaStyle board auto-loads out of combat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = 1000

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.time = function() return 1796799600 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return o.lockdown or false end }
    _G.InCombatLockdown = function() return o.combat or false end
    _G.Ambiguate = function(n) return (tostring(n):gsub("%-.*$", "")) end
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "LFGCards")
    local C = ns.LFGCards
    C.now = function() return NOW end
    C.raw = function() return true end
    return ns, C
end

-- a fake board: two listings, the second with a secret member name
local function board()
    local info = {
        [11] = { leaderName = "Lead-Realm", activityID = 1, age = 30, numMembers = 2, isDelisted = false },
        [12] = { leaderName = "Other-Realm", activityID = 1, age = 60, numMembers = 2, isDelisted = false },
    }
    local searched = 0
    _G.C_LFGList = {
        Search = function() searched = searched + 1 end,
        GetFilteredSearchResults = function() return 2, { 11, 12 } end,
        GetSearchResultInfo = function(id) return info[id] end,
        GetSearchResultLeaderInfo = function(id)
            if id == 11 then return "Lead-Realm", 60, 7 end
            return "Other-Realm", 58, 3
        end,
        GetSearchResultPlayerInfo = function(id, i)
            if id == 11 and i == 1 then return "Tanky-Realm", 60, 7, 1 end
            if id == 11 and i == 2 then return Mock.SECRET, 60, 8, 2 end
            return "Some-" .. i .. "-Realm", 55, 2, 2
        end,
        HasActiveEntryInfo = function() return false end,
    }
    _G.canaccessvalue = function(v) return not rawequal(v, Mock.SECRET) end
    return info, function() return searched end
end

function T.test_public_board_search_and_refresh_work_with_consent_off()
    local ns, C = setup({ on = false })
    eq(C.Enabled(), false, "consent stays off")
    local _, searches = board()
    C.Refresh() -- the event path reads the public board without consent
    C.Flush()
    eq(#C.Board(), 2, "the public board is read with consent off")
    assert(C.SearchClick(), "click searches with consent off"); eq(searches(), 1)
end

function T.test_read_one_reads_leader_and_member_rows_and_skips_secrets()
    local _, C = setup()
    local info = board()
    info[12].numMembers = 0
    C.Refresh(); C.Flush()
    local a, b = C.Board()[1], C.Board()[2]
    assert(a and b)
    eq(a.leader, "Lead-Realm"); eq(a.leaderName, "Lead-Realm"); eq(a.leaderLevel, 60); eq(a.leaderClass, 7)
    eq(#a.people, 1, "the secret member name is skipped")
    eq(a.people[1].name, "Tanky-Realm"); eq(a.people[1].level, 60); eq(a.people[1].classId, 7)
    eq(b.people, nil, "a solo listing has no member rows")
end

function T.test_consent_still_gates_the_addon_whispers()
    local ns, C = setup({ on = false })
    eq(C.Ping("Lead-Realm"), false, "no ping without consent")
    eq((C.Apply("Lead-Realm", "D", "D", "")), nil, "no apply without consent")
    local id = C.Ping and nil
    ns.Consent.Set("lfgcards", true)
    _G.TorporSimCharDB.lfg = { on = true, share = {} }
    assert(C.Ping("Lead-Realm"), "ping once consent is on")
end

function T.test_vanilla_style_board_auto_loads_out_of_combat()
    local _, C = setup()
    local loaded = {}
    _G.LoadAddOn = function(name) loaded[#loaded + 1] = name end
    eq(C.LoadBlizzard(), true)
    eq(loaded[1], "Blizzard_GroupFinder_VanillaStyle")
    local ns2, C2 = setup({ combat = true })
    local loaded2 = {}
    _G.LoadAddOn = function(name) loaded2[#loaded2 + 1] = name end
    eq(C2.LoadBlizzard(), false, "never inside a dungeon pull")
    eq(#loaded2, 0)
end

return T