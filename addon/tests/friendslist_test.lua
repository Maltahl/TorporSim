-- F404: FriendsList.lua replaces FriendsFrame's friends list (swap F306). Groups in order: characters (C_FriendList), Battle.net
-- favourites, other Real ID, BattleTag-only; online first; every Battle.net friend shows (not only favourites); search; collapse
-- with counts; whisper / invite from a click; John tools (counts only, invite is a prepared button).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local CHARS = {
    { name = "Ada Brook", connected = false, className = "Mage", level = 41, area = nil, notes = "alt" },
    { name = "Bo Stone", connected = true, className = "Warrior", level = 60, area = "Orgrimmar", notes = "tank" },
}
local function game(o)
    local g = { gameAccountID = 7, clientProgram = "WoW", isOnline = true, wowProjectID = 99, characterName = "Cara Vale", realmName = "PvE",
        realmDisplayName = "PvE", factionName = "Horde", className = "Priest", classFilename = "PRIEST", areaName = "Thunder Bluff", characterLevel = 33 }
    for k, v in pairs(o or {}) do g[k] = v end
    return g
end
local BN = {
    { bnetAccountID = 1, accountName = "Real Name One", battleTag = "One#1", isBattleTagFriend = false, isFavorite = false, lastOnlineTime = 0,
        note = "", gameAccountInfo = game() },
    { bnetAccountID = 2, accountName = "Tag Two", battleTag = "Two#2", isBattleTagFriend = true, isFavorite = false, lastOnlineTime = 1000,
        note = "", gameAccountInfo = { clientProgram = "", isOnline = false } },
    { bnetAccountID = 3, accountName = "Fav Three", battleTag = "Three#3", isBattleTagFriend = true, isFavorite = true, lastOnlineTime = 0,
        note = "raid lead", gameAccountInfo = game({ characterName = "Dax Holt", classFilename = "ROGUE", wowProjectID = 2 }) },
    { bnetAccountID = 4, accountName = "Real Off", battleTag = "Four#4", isBattleTagFriend = false, isFavorite = false, lastOnlineTime = 500,
        note = "", gameAccountInfo = { clientProgram = "", isOnline = false } },
}
local sent
local function setup(over)
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.WOW_PROJECT_ID = 99
    _G.time = function() return 1000 + 3 * 86400 end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.LOCALIZED_CLASS_NAMES_MALE = { MAGE = "Mage", WARRIOR = "Warrior", PRIEST = "Priest" }
    _G.C_FriendList = { GetNumFriends = function() return #CHARS end, GetFriendInfoByIndex = function(i) return CHARS[i] end, ShowFriends = function() end }
    _G.BNGetNumFriends = function() return #BN, 2 end
    _G.C_BattleNet = { GetFriendAccountInfo = function(i) return BN[i] end }
    sent = {}
    _G.ChatFrame_SendTell = function(n) sent[#sent + 1] = "tell " .. n end
    _G.ChatFrame_SendBNetTell = function(n) sent[#sent + 1] = "bn " .. n end
    _G.C_PartyInfo = { InviteUnit = function(n) sent[#sent + 1] = "invite " .. n end }
    for k, v in pairs(over or {}) do _G[k] = v end
    return Mock.load("Json", "Settings", "Swap", "Tools", "FriendsList")
end

function T.test_groups_in_order_online_first_and_every_bnet_friend()
    local ns = setup()
    local g = ns.FriendsList.Collect()
    eq(#g, 4, "four groups")
    eq(g[1].key, "chars"); eq(g[2].key, "fav"); eq(g[3].key, "realid"); eq(g[4].key, "tag")
    eq(#g[1].list, 2); eq(g[1].list[1].name, "Bo Stone", "online first"); eq(g[1].list[1].class, "WARRIOR", "localized class -> token")
    eq(g[2].list[1].account, "Fav Three"); eq(g[2].list[1].note, "raid lead")
    eq(#g[3].list, 2, "non-favourite Real ID friends are listed"); eq(g[3].list[1].account, "Real Name One", "online Real ID first")
    eq(g[3].list[1].char, "Cara Vale"); eq(g[3].list[1].ours, true, "same WoW project"); eq(g[3].list[1].faction, "Horde")
    eq(g[2].list[1].ours, false, "another WoW project")
    eq(#g[4].list, 1, "BattleTag-only friends are listed"); eq(g[4].list[1].online, false)
    eq(g[1].online, 1); eq(g[3].online, 1)
end

function T.test_bnet_count_without_bngetnumfriends_walks_the_index()
    local ns = setup({ BNGetNumFriends = false })
    _G.BNGetNumFriends = nil
    local g = ns.FriendsList.Collect()
    eq(#g[3].list + #g[2].list + #g[4].list, 4)
end

function T.test_rows_search_collapse_and_counts()
    local ns = setup()
    local F = ns.FriendsList
    local rows = F.Rows(F.Collect(), "", {})
    eq(rows[1].header, true); eq(rows[1].text, "Characters (1/2)")
    eq(#rows, 4 + 6, "4 headers + 6 friends")
    rows = F.Rows(F.Collect(), "", { chars = true })
    eq(rows[2].header, true, "collapsed group shows no friends"); eq(rows[1].collapsed, true)
    rows = F.Rows(F.Collect(), "thunder", {})
    local n = 0
    for _, r in ipairs(rows) do if not r.header then n = n + 1 end end
    eq(n, 2, "zone search: Cara and Dax are in Thunder Bluff")
    rows = F.Rows(F.Collect(), "tank", {})
    eq(rows[2].e.name, "Bo Stone", "note search")
end

function T.test_rows_skip_empty_groups_and_say_why_empty()
    local ns = setup()
    local F = ns.FriendsList
    local rows = F.Rows(F.Collect(), "tank", {})
    eq(#rows, 2, "only the Characters header and Bo: groups with no match have no header")
    rows = F.Rows(F.Collect(), "zzz", {})
    eq(#rows, 1); eq(rows[1].empty, true); eq(rows[1].text, "No friend matches 'zzz'")
    rows = F.Rows(F.Collect(), "", { chars = true, fav = true, realid = true, tag = true })
    eq(#rows, 4, "all collapsed: headers only, no empty row")
    ns = setup({ C_FriendList = { GetNumFriends = function() return 0 end }, BNGetNumFriends = function() return 0 end })
    rows = ns.FriendsList.Rows(ns.FriendsList.Collect(), "", {})
    eq(#rows, 1, "no headers for empty groups"); eq(rows[1].text, "No friends yet: /friend Name")
end

-- the mouse wheel only scrolls: it re-reads no friend (the window has a fake client; _G is put back after)
function T.test_wheel_scrolls_without_recollecting()
    local G0, fmt0 = {}, string.format
    for k, v in pairs(_G) do G0[k] = v end
    local ok, err = pcall(function()
        local W = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_frames.lua")
        Mock.reset(); W.install({}); Mock.client(W)
        _G.print = function() end
        local reads = 0
        _G.C_FriendList = { GetNumFriends = function() return #CHARS end, ShowFriends = function() end,
            GetFriendInfoByIndex = function(i) reads = reads + 1; return CHARS[i] end }
        _G.BNGetNumFriends = function() return 0 end
        local ns = Mock.load("Json", "Settings", "Swap", "Tools", "FriendsList")
        local F = ns.FriendsList
        F.Open()
        assert(reads > 0, "opening reads the list")
        reads = 0
        local list = F.rows[1]:GetParent()
        list:GetScript("OnMouseWheel")(list, -1); list:GetScript("OnMouseWheel")(list, 1)
        eq(reads, 0, "wheel notches re-read no friend")
        F.Refresh()
        assert(reads > 0, "a refresh (event, show) reads again")
    end)
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
    if not ok then error(err, 0) end
end

function T.test_last_online_and_detail()
    local ns = setup()
    local F = ns.FriendsList
    local g = F.Collect()
    local tag = g[4].list[1]
    eq(F.Detail(tag):find("3d ago", 1, true) ~= nil, true, "last online: " .. F.Detail(tag))
    local cara = g[3].list[1]
    local d = F.Detail(cara)
    assert(d:find("WoW Forever", 1, true) and d:find("PvE", 1, true) and d:find("Horde", 1, true), d)
    assert(F.Detail(g[2].list[1]):find("WoW", 1, true), "other WoW project still says WoW")
end

function T.test_whisper_and_invite_from_a_click()
    local ns = setup()
    local F = ns.FriendsList
    local g = F.Collect()
    F.Whisper(g[1].list[1]); F.Whisper(g[3].list[1])
    eq(sent[1], "tell Bo-Stone", "the client's First-Surname form"); eq(sent[2], "bn Real Name One")
    eq(F.CanInvite(g[3].list[1]), true); eq(F.CanInvite(g[2].list[1]), false, "other project: no invite")
    eq(F.CanInvite(g[1].list[2]), false, "offline: no invite")
    F.Invite(g[3].list[1]); eq(sent[3], "invite Cara-Vale", "First-Surname, no realm tail")
    F.Invite(g[1].list[1]); eq(sent[4], "invite Bo-Stone")
    Mock.combat = true
    eq(F.Invite(g[1].list[1]), false, "never in combat")
    Mock.combat = false
end

function T.test_swap_registration_and_john_tools()
    local ns = setup()
    local r = ns.Swap.regs.friends
    assert(r, "registered with Swap")
    eq(r.frame, "FriendsFrame"); eq(r.mode, "hide"); eq(r.label, "friends list")
    local TL = ns.Tools
    for _, n in ipairs({ "friends.summary", "friends.open", "friends.invite" }) do assert(TL.reg[n], n) end
    eq(TL.reg["friends.invite"].kind, "prepare")
    local res = TL.Call("friends.summary", {})
    eq(res.ok, true); eq(res.r.groups[1].n, 2); eq(res.r.groups[1].on, 1)
    local enc = ns.Json.encode(res.r)
    assert(not enc:find("Real Name", 1, true) and not enc:find("#", 1, true), "no real names or BattleTags to John: " .. enc)
    res = TL.Call("friends.invite", { name = "Cara Vale" })
    eq(res.ok, true); eq(#sent, 0, "prepared, not run")
    TL.Click(1); eq(sent[1], "invite Cara-Vale", "the player's click invites")
    eq(TL.Call("friends.invite", { name = "Nobody" }).ok, false)
end

return T
