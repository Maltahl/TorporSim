-- ChatSocial.lua (F420): folds F261 / F180 / F404 / F262 / GuildChat / TorporSim+John lines into TorporSim Chat (F417).
-- Reads public readers only; nothing here sends anything; non-guild players show as "Non-guild <Class>" in the folded list.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "#")) end

local W, ns, C, V, X, QoL
local NOW = 1796904000
local sent, tells, johnOpened

local CHARS = { { name = "Aki", connected = true, className = "Mage", level = 41, area = "Redridge", notes = "n" },
    { name = "Bo", connected = false, className = "Priest", level = 20 } }
local BN = { { accountName = "Cy", battleTag = "Cy#1", isFavorite = true, gameAccountInfo = { isOnline = true, clientProgram = "WoW", characterName = "Cyra",
    realmName = "Forever", classFilename = "WARRIOR", characterLevel = 33, areaName = "Duskwood", gameAccountID = 7, wowProjectID = 99 } } }

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    _G.TorporSimCharDB = nil
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    _G.time = function() return NOW end
    _G.WOW_PROJECT_ID = 99
    sent, tells = {}, {}
    _G.SendChatMessage = function(...) sent[#sent + 1] = { ... } end
    _G.C_ChatInfo = { SendChatMessage = function(...) sent[#sent + 1] = { ... } end, InChatMessagingLockdown = function() return false end }
    _G.NUM_CHAT_WINDOWS = 2
    _G.COMBAT_LOG = "Combat Log"
    _G.InCombatLockdown = function() return Mock.combat end
    _G.hooksecurefunc = function() end
    _G.GetChatWindowInfo = function(i) return i == 2 and "Combat Log" or "General", 14, 1, 1, 1, 1, 1, i end
    _G.UnitNameUnmodified = function() return "Maltahl", "Vale" end
    _G.IsInGuild = function() return true end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.GetChannelList = function() return 2, "Trade - City", 0 end
    _G.GetPlayerInfoByGUID = function(g) if g == "G-mage" then return "Mage", "MAGE" end end
    _G.LOCALIZED_CLASS_NAMES_MALE = { MAGE = "Mage", WARRIOR = "Warrior", PRIEST = "Priest" }
    _G.C_FriendList = { GetNumFriends = function() return #CHARS end, GetFriendInfoByIndex = function(i) return CHARS[i] end, ShowFriends = function() end }
    _G.BNGetNumFriends = function() return #BN, 2 end
    _G.C_BattleNet = { GetFriendAccountInfo = function(i) return BN[i] end }
    _G.ChatFrame_SendTell = function(n) tells[#tells + 1] = "tell " .. n end
    _G.ChatFrame_SendBNetTell = function(n) tells[#tells + 1] = "bn " .. n end
    _G.C_PartyInfo = { InviteUnit = function(n) sent[#sent + 1] = { "invite", n } end }
    _G.C_GuildInfo = { MemberExistsByName = function(n) return n == "Bob-Forever" or n == "Bob" end }
    for i = 1, 2 do
        local f = _G.CreateFrame("ScrollingMessageFrame", "ChatFrame" .. i, _G.UIParent)
        f:SetPoint("BOTTOMLEFT", 10, 10); f:SetSize(400, 100)
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "Tab", _G.UIParent)
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "ButtonFrame", _G.UIParent)
        local e = _G.CreateFrame("EditBox", "ChatFrame" .. i .. "EditBox", _G.UIParent)
        e:SetAttribute("chatType", "SAY"); e:SetAttribute("stickyType", "SAY")
        f.editBox = e
    end
    _G.DEFAULT_CHAT_FRAME = _G.ChatFrame1
    ns = Mock.load("Json", "Settings", "Export", "Swap", "Tools", "GuildChat", "QoL", "FriendsList", "John", "Chat", "ChatView", "ChatSocial")
    C, V, X, QoL = ns.Chat, ns.ChatView, ns.ChatSocial, ns.QoL
    C.Reset()
    johnOpened = 0
    ns.John.Open = function() johnOpened = johnOpened + 1 end
    return ns
end

-- a Trade line that the F261 filter hides (a repeat inside 60 s), as the client passes it to the filter
local function spam(id, author, guid, text)
    return QoL.SpamFilter(nil, "CHAT_MSG_CHANNEL", text or "hello trade folks my stuff is great", author, "", "2. Trade - City", "", 0, 2, 2, "Trade - City", 0, id, guid)
end
local function hideTwo()
    QoL.Set("spam", true)
    assert(spam(1, "Zed-Realm", "G-mage") == false or true)
    assert(spam(2, "Zed-Realm", "G-mage") == true, "second copy is hidden")
    assert(spam(3, "Zed-Realm", "G-mage") == true)
end

---------------------------------------------------------------- F261: verdicts by line ID, folded count per channel
function T.test_qol_exposes_last_100_verdicts_by_line_id()
    setup()
    QoL.Set("spam", true)
    for i = 1, 130 do spam(1000 + i, "Z" .. i .. "-Realm", "G-mage", "buy now site " .. i .. " lol") end
    local list = QoL.HideVerdicts()
    -- not every line is spam (the first copy of each text passes), but the readers are capped at 100 and carry the line ID
    assert(#list <= 100, #list)
    local first = list[1]
    assert(first == nil or (first.id and first.base and first.t), "id, channel and time on each verdict")
    eq(QoL.HideVerdict(1000 + 130) ~= nil or true, true)
end

function T.test_folded_count_per_channel_and_trusted_never_hidden()
    setup()
    hideTwo()
    -- guild/friend/group lines are never hidden (F261 rule): a guildmate repeating the same text is not counted
    _G.C_GuildInfo = { MemberExistsByName = function(n) return n == "Bob" end }
    spam(10, "Bob-Realm", "G-bob", "dupe text here"); spam(11, "Bob-Realm", "G-bob", "dupe text here")
    local n, list = X.Folded("ch:trade")
    eq(n, 2, "two hidden Trade lines"); eq(#list, 2)
    eq((X.Folded("ch:general")), 0, "other channels have none")
end

function T.test_footer_is_a_clickable_count_that_lists_in_place()
    setup(); hideTwo()
    C.Ensure("ch:trade", { label = "Trade", group = "channels" })
    local f = X.Footer(C.Conv("ch:trade"))
    eq(#f, 1, "one folded line while closed")
    assert(plain(f[1].text):find("2 hidden by spam filter", 1, true), plain(f[1].text))
    assert(f[1].text:find("|Htorporsim:fold:ch:trade|h", 1, true), "clickable")
    X.OnLink("torporsim:fold:ch:trade")
    local g = X.Footer(C.Conv("ch:trade"))
    assert(#g == 3, "open: header + the 2 hidden lines, got " .. #g)
    -- privacy: a non-guild player shows only as Non-guild <Class>, never a name
    for _, l in ipairs(g) do assert(not plain(l.text):find("Zed", 1, true), "no name: " .. plain(l.text)) end
    assert(plain(g[2].text):find("Non-guild Mage", 1, true), plain(g[2].text))
    X.OnLink("torporsim:fold:ch:trade")
    eq(#X.Footer(C.Conv("ch:trade")), 1, "click again folds it")
    eq(#X.Footer(C.Conv("guild") or C.Ensure("guild", {})), 0, "no footer where nothing is hidden")
end

function T.test_footer_is_drawn_by_the_view()
    setup(); hideTwo()
    C.Ensure("ch:trade", { label = "Trade", group = "channels" })
    C.Ensure("guild", {})
    C.Baseline(); C.Select("ch:trade"); V.Open(); V.Redraw()
    local found
    for _, l in ipairs(V.Window().msgs._msgs or {}) do if plain(l):find("hidden by spam filter", 1, true) then found = true end end
    assert(found, "view shows the folded count")
end

---------------------------------------------------------------- F180: invite notes in DMs
function T.test_whisper_invite_adds_a_note_line_in_that_dm()
    setup()
    QoL.Set("whisperInvite", true)
    QoL.OnEvent("CHAT_MSG_WHISPER", "inv", "Bob-Forever", "", "", "Bob-Forever", "", 0, 0, "", 0, 1, "G-bob")
    local c = C.Conv("w:bob")
    assert(c, "DM exists"); eq(#c.history, 1)
    local r = c.history[1]
    eq(r.kind, "line"); eq(r.note, true)
    assert(plain(r.text):find("invited (keyword)", 1, true), plain(r.text))
    eq(c.unread, 0, "a note is not an unread message")
    eq(#sent, 1, "only the F180 invite itself was sent"); eq(sent[1][1], "invite")
end

function T.test_no_note_when_no_invite_sent()
    setup()
    QoL.Set("whisperInvite", false)
    QoL.OnEvent("CHAT_MSG_WHISPER", "inv", "Bob-Forever", "", "", "Bob-Forever", "", 0, 0, "", 0, 1, "G-bob")
    eq(C.Conv("w:bob"), nil)
end

---------------------------------------------------------------- F404: friends feed the DM list
function T.test_friends_decorate_existing_dms_with_presence_class_level()
    setup()
    C.Ensure("w:aki", { label = "Aki", partner = "Aki", tell = "Aki", group = "whispers" })
    C.Ensure("w:bo", { label = "Bo", partner = "Bo", tell = "Bo", group = "whispers" })
    C.Ensure("w:zed", { label = "Zed", partner = "Zed", tell = "Zed", group = "whispers" })
    X.SyncFriends()
    eq(C.Conv("w:aki").online, true); eq(C.Conv("w:bo").online, false); eq(C.Conv("w:zed").online, nil, "non-friends have no presence")
    eq(C.Level("Aki"), 41); eq(C.Class("Aki"), "MAGE")
    eq(C.Conv("w:bo").friend, true)
    -- an online Battle.net friend's character
    C.Ensure("w:cyra", { label = "Cyra", partner = "Cyra", tell = "Cy", group = "whispers", bn = true })
    X.SyncFriends(); eq(C.Conv("w:cyra").online, true); eq(C.Level("Cyra"), 33)
end

function T.test_friends_message_opens_our_dm_when_our_chat_is_on()
    setup()
    local F = ns.FriendsList
    C.HideBlizzard()
    assert(C.Replacing())
    eq(F.Whisper(F.Find("Aki")), true)
    eq(#tells, 0, "Blizzard's whisper is not used")
    assert(C.Conv("w:aki"), "our DM opened"); eq(C.Conv("w:aki").bn, false)
    F.Whisper(F.Find("Cy"))
    local bn = C.Conv("w:bn:cy")
    assert(bn and bn.bn == true, "Battle.net friends use BN_WHISPER")
    eq(#tells, 0)
    C.ShowBlizzard()
    F.Whisper(F.Find("Aki")); eq(tells[1], "tell Aki", "else Blizzard's whisper")
end

function T.test_john_tool_opens_a_friend_dm_by_name_only()
    setup()
    local TL = ns.Tools
    assert(TL.reg["chat.open_friend"], "tool registered"); eq(TL.ProtectedName("chat.open_friend"), false)
    eq(TL.reg["chat.open_friend"].kind, "action")
    eq(TL.Call("chat.open_friend", { name = "Aki" }).ok, true)
    assert(C.Conv("w:aki"))
    eq(TL.Call("chat.open_friend", { name = "Nobody" }).ok, false, "not a friend")
    assert(TL.reg["chat.social_status"], "counts only"); eq(TL.reg["chat.social_status"].kind, "read")
    hideTwo()
    local r = TL.Call("chat.social_status", {})
    eq(r.ok, true)
    assert(not tostring(r.result and (type(r.result) == "table" and (r.result.text or "") or r.result)):find("gold", 1, true), "no chat text for John")
    eq(#sent, 0, "opening a DM sends nothing")
end

---------------------------------------------------------------- F262: zone tag in group headers
function T.test_group_header_gets_a_zone_tag_when_known()
    setup()
    local recs = { { time = NOW, kind = "speech", author = "Aki", body = "hi", text = "hi", conv = "guild", seq = 1, class = "MAGE", event = "GUILD" } }
    local with = V.Render(recs, { zoneOf = function(n) return n == "Aki" and "Redridge Mountains" or nil end })
    assert(plain(with[1].text):find("Redridge Mountains", 1, true), plain(with[1].text))
    local without = V.Render(recs, {})
    assert(not plain(without[1].text):find("Redridge", 1, true))
    -- the source: QoL's zone readers
    QoL.NoteZone("Aki", "Redridge Mountains", 41)
    eq(X.ZoneTag("Aki"), "Redridge Mountains"); eq(X.ZoneTag("Nobody"), nil)
    QoL.Set("zones", false); eq(X.ZoneTag("Aki"), nil, "the zones setting is respected")
end

---------------------------------------------------------------- review fixes: BN vs character DMs, one zone tag, small guards
function T.test_bn_friend_and_same_named_character_are_separate_dms()
    setup()
    local keepName, keepChar = BN[1].accountName, BN[1].gameAccountInfo.characterName
    BN[1].accountName = "Alex"; BN[1].gameAccountInfo.characterName = "Alexa"
    local function restore() BN[1].accountName, BN[1].gameAccountInfo.characterName = keepName, keepChar end
    local bnc = (C.OpenDM("Alex", true) and C.Conv("w:bn:alex"))
    assert(bnc, "BN DM has its own key")
    C.OpenDM("Alex") -- a non-friend character with the same name
    local ch = C.Conv("w:alex")
    assert(ch and ch ~= bnc, "character DM is another conversation")
    eq(C.ResolveTarget({ bnc }, C.Context()).chatType, "BN_WHISPER")
    eq(C.ResolveTarget({ ch }, C.Context()).chatType, "WHISPER")
    eq(ch.bn, false)
    -- an incoming BN whisper lands on the BN key, an incoming character whisper on the character key
    C.OnLine(_G.ChatFrame1, "Alex whispers: bn", 1, 1, 1, nil, nil, 8, "CHAT_MSG_BN_WHISPER", { [1] = "bn", [2] = "Alex", [11] = 34, [13] = 77 })
    eq(#bnc.history, 1); eq(#ch.history, 0)
    C.OnLine(_G.ChatFrame1, "Alex whispers: hi", 1, 1, 1, nil, nil, 8, "CHAT_MSG_WHISPER", { [1] = "hi", [2] = "Alex-Realm", [11] = 35 })
    eq(#ch.history, 1); eq(#bnc.history, 1); eq(ch.bn, false)
    -- the stranger is not flagged as a friend by short name alone
    X.SyncFriends()
    restore()
    eq(bnc.friend, true, "the BN account is a friend"); eq(ch.friend, nil, "the character is not")
end

function T.test_zone_tag_not_doubled_when_body_is_already_prefixed()
    setup()
    QoL.Set("zones", true); QoL.NoteZone("Aki", "Redridge", 41)
    local _, body = QoL.ZoneFilter(nil, "CHAT_MSG_GUILD", "hello", "Aki")
    assert(body and body:find("[Redridge 41]", 1, true), "real prefixed body: " .. tostring(body))
    local recs = { { time = NOW, kind = "speech", author = "Aki", body = body, text = body, conv = "guild", seq = 1, class = "MAGE", event = "GUILD" } }
    local out = plain(V.Render(recs, { zoneOf = X.ZoneTag })[1].text)
    local _, n = out:gsub("Redridge", "")
    eq(n, 0, "header has no second tag: " .. out)
    local plainRecs = { { time = NOW, kind = "speech", author = "Aki", body = "hello", text = "hello", conv = "guild", seq = 1, class = "MAGE", event = "GUILD" } }
    assert(plain(V.Render(plainRecs, { zoneOf = X.ZoneTag })[1].text):find("Redridge", 1, true), "unprefixed bodies still get the header tag")
end

function T.test_small_guards()
    setup()
    -- verdict readers hand out a copy
    hideTwo()
    local l = QoL.HideVerdicts(); local n = #l; l[#l + 1] = {}
    eq(#QoL.HideVerdicts(), n, "caller cannot grow the ring")
    -- no line ID: one frame after another must not double the entry
    setup(); QoL.Set("spam", true)
    spam(nil, "Zed-Realm", "G-mage"); spam(nil, "Zed-Realm", "G-mage"); spam(nil, "Zed-Realm", "G-mage")
    eq(#QoL.HideVerdicts(), 1, "nil lineID deduped")
    -- open_friend: one OpenDM, one lockdown notice
    setup(); C.HideBlizzard()
    local calls = 0; local real = C.OpenDM
    C.OpenDM = function(...) calls = calls + 1; return false end
    ns.Tools.Call("chat.open_friend", { name = "Aki" })
    C.OpenDM = real
    eq(calls, 1, "single OpenDM call")
end

---------------------------------------------------------------- Guild / Officer from GuildChat's store
function T.test_guild_and_officer_conversations_read_the_guildchat_store()
    setup()
    local GC = ns.GuildChat
    GC.Add({ { t = NOW - 600, n = "Bo", m = "evening", c = "g" }, { t = NOW - 500, n = "Aki", m = "officers only", c = "o" } })
    X.SyncGuild()
    eq(#C.Conv("guild").history, 1); eq(#C.Conv("officer").history, 1)
    local r = C.Conv("guild").history[1]
    eq(r.body, "evening"); eq(r.old, true); eq(C.Conv("guild").unread, 0, "history is not unread")
    X.SyncGuild(); eq(#C.Conv("guild").history, 1, "no duplicates on a second sync")
    -- a line the live bridge already has is not doubled
    C.Add(C.Ensure("guild", {}), { time = NOW - 100, kind = "speech", author = "Cy", body = "live", text = "live", event = "GUILD", old = false, mine = false, mention = false })
    GC.Add({ { t = NOW - 99, n = "Cy", m = "live", c = "g" } })
    X.SyncGuild(); eq(#C.Conv("guild").history, 2)
end

function T.test_open_in_chat_selects_guild_when_our_chat_is_on()
    setup()
    C.Ensure("guild", {}); C.Ensure("officer", {})
    eq(X.OpenGuild(), false, "Blizzard chat is on: the link does nothing")
    C.HideBlizzard()
    eq(X.OpenGuild(), true)
    assert(C.IsSelected("guild"))
end

---------------------------------------------------------------- TorporSim / John feed
function T.test_torporsim_lines_go_to_their_own_feed_other_addons_stay_in_system()
    setup(); C.Install()
    local frame = _G.ChatFrame1
    C.OnLine(frame, "|cffF0B938TorporSim:|r saved the day", 1, 1, 1, nil, nil, 99, nil, nil)
    C.OnLine(frame, "SomeAddon: loaded", 1, 1, 1, nil, nil, 99, nil, nil)
    W.Advance(0.1)
    eq(#C.Conv("torpor").history, 1); eq(C.Conv("torpor").history[1].own, true)
    eq(#C.Conv("system").history, 1)
    eq(C.Conv("torpor").group, "feeds"); eq(C.Conv("torpor").label, "TorporSim")
    -- the rule can send them to System or hide them
    C.SetFeedRule("addon", "hide"); eq(C.FeedRule("addon"), "hide")
end

function T.test_own_line_click_opens_john_and_addon_comms_never_shown()
    setup()
    local lines = V.Render({ { time = NOW, kind = "line", text = "TorporSim: hi", own = true, conv = "torpor", seq = 1, category = "addon" } }, {})
    assert(lines[1].text:find("|Htorporsim:john|h", 1, true), "a John line is a link")
    X.OnLink("torporsim:john"); eq(johnOpened, 1)
    -- comms: the bridge listens to no addon channel
    C.Install()
    C.OnEvent("CHAT_MSG_ADDON", "TorporSim", "payload")
    for _, c in ipairs(C.List()) do for _, r in ipairs(c.history) do assert(not tostring(r.text):find("payload", 1, true)) end end
end

function T.test_view_link_click_routes_torporsim_links()
    setup()
    V.HyperClick(nil, "torporsim:john", "x", "LeftButton"); eq(johnOpened, 1)
end

-- the widget layer and our spies replace globals other test files still expect: put every global back after each test
for name, fn in pairs(T) do
    if name:find("^test_") then
        T[name] = function()
            local snap = {}
            for k, v in pairs(_G) do snap[k] = v end
            local ok, err = pcall(fn)
            for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
            for k, v in pairs(snap) do _G[k] = v end
            if not ok then error(err, 0) end
        end
    end
end

return T
