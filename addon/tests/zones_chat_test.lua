-- 4.20 F262: zones in chat (a known speaker's zone tag) and subzone -> zone in /who lines (QoL.lua, spec naowh-chat-social.md).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- area IDs (wago): 44 Redridge Mountains, 69 Lakeshire, 12 Elwynn Forest, 87 Goldshire, 40 Westfall; 500/501 one client name in two zones
local AREAS = { [44] = "Redridge Mountains", [69] = "Lakeshire", [12] = "Elwynn Forest", [87] = "Goldshire", [40] = "Westfall",
    [500] = "The Barn", [501] = "The Barn" }
local W
local function zns(o)
    o = o or {}
    Mock.reset()
    W = { now = 1000, areaCalls = 0, rosterAsks = 0, roster = o.roster or {}, group = o.group or {}, friends = o.friends or {}, who = o.who or {} }
    _G.time = function() return W.now end
    _G.UnitName = function(u) if u == "player" then return "Me", "Myself" end end
    _G.C_Map = { GetAreaInfo = function(id) W.areaCalls = W.areaCalls + 1; return AREAS[id] end }
    _G.GetNumGuildMembers = function() return #W.roster end
    _G.GetGuildRosterInfo = function(i) local r = W.roster[i]; if r then return r[1], "Member", 1, r[3] or 30, "Warrior", r[2], "", "", r[4] ~= false, 0, "WARRIOR" end end
    _G.C_GuildInfo = { GuildRoster = function() W.rosterAsks = W.rosterAsks + 1 end }
    _G.GetNumGroupMembers = function() return #W.group end
    _G.GetRaidRosterInfo = function(i) local r = W.group[i]; if r then return r[1], 0, 1, r[3] or 30, "Mage", "MAGE", r[2], true end end
    _G.C_FriendList = {
        GetNumFriends = function() return #W.friends end,
        GetFriendInfoByIndex = function(i) local r = W.friends[i]; if r then return { name = r[1], area = r[2], level = r[3], connected = true } end end,
        GetNumWhoResults = function() return #W.who end,
        GetWhoInfo = function(i) local r = W.who[i]; if r then return { fullName = r[1], area = r[2], level = r[3] } end end,
    }
    _G.WHO_LIST_FORMAT = "|Hplayer:%s|h[%s]|h: Level %d %s %s - %s"
    _G.WHO_LIST_GUILD_FORMAT = "|Hplayer:%s|h[%s]|h: Level %d %s %s <%s> - %s"
    _G.TorporSimGuildData = { meta = {}, who = { [69] = 44, [87] = 12, [500] = 12, [501] = 40 } }
    if o.pack == false then _G.TorporSimGuildData = nil end
    _G.C_AddOns = nil
    _G.TorporSimDB, _G.TorporSimCharDB = nil, nil
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "Tools", "GuildData", "GuildChat", "QoL")
    _G.CreateFrame = cf
    return ns.QoL, ns
end
-- a chat line through the zone filter: -> the shown text (nil = untouched)
local function say(Q, ev, msg, author)
    local hide, m = Q.ZoneFilter(nil, ev, msg, author, "", "", "", "", 0, 0, "", 0, 99, "Player-1-0001")
    eq(hide, false, "zones never hide a line")
    return m
end
local function who(Q, name, area, guild)
    local f = guild and _G.WHO_LIST_GUILD_FORMAT or _G.WHO_LIST_FORMAT
    local line = guild and string.format(f, name, name, 34, "Human", "Warrior", guild, area) or string.format(f, name, name, 34, "Human", "Warrior", area)
    local hide, m = Q.WhoFilter(nil, "CHAT_MSG_SYSTEM", line)
    eq(hide, false, "who lines are never hidden")
    return m and plain(m), line
end

function T.test_known_guildmate_line_gets_zone_tag()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood", 28 } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    eq(plain(say(Q, "CHAT_MSG_GUILD", "LF healer", "Bob-Smith")), "[Duskwood 28] LF healer")
    eq(plain(say(Q, "CHAT_MSG_CHANNEL", "WTB ore", "Bob-Smith")), "[Duskwood 28] WTB ore", "trade too")
end
function T.test_unknown_name_untouched()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood" } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    eq(say(Q, "CHAT_MSG_CHANNEL", "hi", "Stranger-Person"), nil)
end
function T.test_own_line_untouched()
    local Q = zns({ roster = { { "Me Myself", "Stormwind City" } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    eq(say(Q, "CHAT_MSG_GUILD", "hi", "Me-Myself"), nil)
end
function T.test_secret_author_skipped()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood" } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    eq(say(Q, "CHAT_MSG_GUILD", "hi", Mock.SECRET), nil)
    eq(say(Q, "CHAT_MSG_GUILD", Mock.SECRET, "Bob-Smith"), nil)
end
function T.test_stale_entry_untouched_and_guild_line_asks_roster()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood" } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    W.now = W.now + 16 * 60
    eq(say(Q, "CHAT_MSG_GUILD", "hi", "Bob-Smith"), nil, "older than 15 min: no tag")
    eq(W.rosterAsks, 1, "a stale guildmate asks the game for the roster")
end
function T.test_group_friends_and_who_fill_the_cache()
    local Q = zns({ group = { { "Ann Lee", "Westfall", 19 } }, friends = { { "Cid Moe", "Ironforge", 40 } }, who = { { "Dot Fay", "Lakeshire", 22 } } })
    Q.OnEvent("GROUP_ROSTER_UPDATE"); Q.OnEvent("FRIENDLIST_UPDATE"); Q.OnEvent("WHO_LIST_UPDATE")
    eq(plain(say(Q, "CHAT_MSG_WHISPER", "inv", "Ann-Lee")), "[Westfall 19] inv")
    eq(plain(say(Q, "CHAT_MSG_WHISPER", "yo", "Cid-Moe")), "[Ironforge 40] yo")
    eq(plain(say(Q, "CHAT_MSG_CHANNEL", "LFG", "Dot-Fay")), "[Lakeshire 22] LFG")
    eq(Q.ZoneOf("Dot Fay").zone, "Lakeshire")
end
function T.test_setting_off_untouched()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood" } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    Q.Set("zones", false)
    eq(say(Q, "CHAT_MSG_GUILD", "hi", "Bob-Smith"), nil)
end

function T.test_who_line_subzone_gets_zone()
    local Q = zns()
    eq((who(Q, "Bob-Smith", "Lakeshire")), "|Hplayer:Bob-Smith|h[Bob-Smith]|h: Level 34 Human Warrior - Lakeshire, Redridge Mountains")
    eq((who(Q, "Bob-Smith", "Goldshire", "Torpor")), "|Hplayer:Bob-Smith|h[Bob-Smith]|h: Level 34 Human Warrior <Torpor> - Goldshire, Elwynn Forest", "guild form")
    eq(Q.ZoneOf("Bob Smith").zone, "Elwynn Forest", "a one-result /who line fills the cache with the zone")
end
function T.test_who_line_without_guild_format_global()
    local Q = zns()
    _G.WHO_LIST_GUILD_FORMAT = nil
    eq((who(Q, "Bob-Smith", "Lakeshire")), "|Hplayer:Bob-Smith|h[Bob-Smith]|h: Level 34 Human Warrior - Lakeshire, Redridge Mountains")
end
function T.test_who_line_already_zone_untouched()
    local Q = zns()
    eq((who(Q, "Bob-Smith", "Redridge Mountains")), nil)
    eq(Q.Get("who"), true, "on by default")
    Q.Set("who", false)
    eq((who(Q, "Bob-Smith", "Lakeshire")), nil, "setting off")
end
function T.test_ambiguous_subzone_name_dropped()
    local Q = zns()
    eq((who(Q, "Bob-Smith", "The Barn")), nil)
end
function T.test_lookup_built_once_on_first_who()
    local Q = zns()
    eq(W.areaCalls, 0, "nothing built before the first /who")
    who(Q, "Bob-Smith", "Lakeshire")
    local n = W.areaCalls
    assert(n > 0, "built on the first /who")
    who(Q, "Bob-Smith", "Goldshire")
    eq(W.areaCalls, n, "not rebuilt")
end
function T.test_no_pack_who_line_untouched()
    local Q = zns({ pack = false })
    eq((who(Q, "Bob-Smith", "Lakeshire")), nil)
end

function T.test_john_tools_read_zone_and_subzone()
    local Q, ns = zns({ roster = { { "Bob Smith", "Duskwood", 28 } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    local TL = ns.Tools
    assert(TL.reg["chat.zone_of"] and TL.reg["chat.zone_of"].kind == "read")
    assert(TL.reg["chat.who_zone"] and TL.reg["chat.who_zone"].kind == "read")
    assert(TL.reg["chat.set_zones"] and TL.reg["chat.set_zones"].kind == "action")
    local z = TL.reg["chat.zone_of"].run({ name = "Bob Smith" })
    eq(z.zone, "Duskwood"); eq(z.level, 28)
    eq(TL.reg["chat.zone_of"].run({ name = "Nobody" }), nil)
    eq(TL.reg["chat.who_zone"].run({ subzone = "Lakeshire" }), "Redridge Mountains")
    TL.reg["chat.set_zones"].run({ on = false }); eq(Q.Get("zones"), false)
end

-- review round 1: John sees zones of guildmates only (non-guild players never go up by name)
function T.test_john_zone_of_guildmates_only()
    local Q, ns = zns({ roster = { { "Bob Smith", "Duskwood", 28 } }, friends = { { "Cid Moe", "Ironforge", 40 } }, who = { { "Dot Fay", "Lakeshire", 22 } } })
    Q.OnEvent("GUILD_ROSTER_UPDATE"); Q.OnEvent("FRIENDLIST_UPDATE"); Q.OnEvent("WHO_LIST_UPDATE")
    local run = ns.Tools.reg["chat.zone_of"].run
    eq(run({ name = "Bob Smith" }).zone, "Duskwood")
    eq(run({ name = "Cid Moe" }), nil, "friend not in the guild")
    eq(run({ name = "Dot Fay" }), nil, "/who stranger")
    eq(plain(say(Q, "CHAT_MSG_WHISPER", "yo", "Cid-Moe")), "[Ironforge 40] yo", "the chat tag stays local and still shows")
end
-- review round 1: the roster event never flips the player's "show offline" setting (it fires on every status change)
function T.test_roster_event_leaves_show_offline_alone()
    local Q = zns({ roster = { { "Bob Smith", "Duskwood", 28 } } })
    local flips = 0
    _G.GetGuildRosterShowOffline = function() return false end
    _G.SetGuildRosterShowOffline = function() flips = flips + 1 end
    Q.OnEvent("GUILD_ROSTER_UPDATE")
    eq(flips, 0, "show-offline untouched")
    eq(Q.ZoneOf("Bob Smith").zone, "Duskwood")
end

return T
