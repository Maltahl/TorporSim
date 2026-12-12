-- GuildChat.lua: client history + recorded lines merged without duplicates, cap/prune, protected text dropped, the "keep" setting,
-- roster order, and the privacy rule: guild chat never reaches an export string.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    _G.C_Club = nil
    local ns = Mock.load("Json", "Settings", "Export", "GuildChat")
    return ns, ns.GuildChat
end

function T.test_merge_dedupes_client_history_and_events()
    local _, GC = setup()
    local list = {}
    assert(GC.Merge(list, { { t = NOW - 30, n = "Bo-Realm", m = "hi all", c = "g" }, { t = NOW - 10, n = "Aki", m = "inv pls" } }) == 2)
    -- the same lines again from the client's stream (a few seconds off) are not added twice; a repeat an hour later is
    assert(GC.Merge(list, { { t = NOW - 28, n = "Bo", m = "hi all", c = "g" }, { t = NOW - 3600, n = "Bo", m = "hi all", c = "g" } }) == 1)
    assert(#list == 3 and list[1].t == NOW - 3600 and list[2].n == "Bo" and list[3].m == "inv pls", "oldest first, realm stripped")
    -- officer and guild lines with the same text are different lines
    assert(GC.Merge(list, { { t = NOW - 10, n = "Aki", m = "inv pls", c = "o" } }) == 1)
    -- protected club text and secret values are never kept
    assert(GC.Merge(list, { { t = NOW, n = "Cy", m = "|Kn6|k" }, { t = NOW, n = "Cy", m = 5 } }) == 0)
    assert(GC.Clean("see |Kq1|k here") == "see  here")
end

function T.test_prune_cap_and_days()
    local _, GC = setup()
    local list = {}
    for i = 1, 2100 do list[i] = { t = NOW - 2100 + i, n = "A", m = tostring(i), c = "g" } end
    table.insert(list, 1, { t = NOW - 15 * 86400, n = "Old", m = "x", c = "g" })
    GC.Prune(list, NOW)
    assert(#list == GC.CAP and list[1].m == "101" and list[#list].m == "2100", #list .. " " .. list[1].m)
end

function T.test_events_record_kept_or_session_only_and_clear()
    local ns, GC = setup()
    GC.OnEvent("CHAT_MSG_GUILD", "raid at 8", "Bo-Realm")
    GC.OnEvent("CHAT_MSG_OFFICER", "promote Aki", "Bo")
    local db = _G.TorporSimDB.guildChat
    assert(#db == 2 and db[1].c == "g" and db[2].c == "o" and db[1].n == "Bo")
    ns.Settings.Set("keepGuildChat", false)
    GC.OnEvent("CHAT_MSG_GUILD", "later", "Aki")
    assert(_G.TorporSimDB.guildChat == nil and #GC.Lines() == 3, "setting off: nothing on disk, the session keeps them")
    ns.Settings.Set("keepGuildChat", true)
    assert(#GC.Lines() == 3 and #_G.TorporSimDB.guildChat == 3)
    GC.Clear()
    assert(_G.TorporSimDB.guildChat == nil and #GC.Lines() == 0)
end

function T.test_client_stream_messages_become_lines()
    local _, GC = setup()
    local asked
    local msgs = { { messageId = { epoch = (NOW - 60) * 1e6, position = 1 }, author = { name = "Bo" }, content = "from history" },
        { messageId = { epoch = NOW * 1e6 }, author = { name = "Cy" }, content = "|Kx|k" }, { destroyed = true, messageId = { epoch = 1 } } }
    _G.C_Club = { GetGuildClubId = function() return 7 end, GetStreams = function() return { { streamId = 3, streamType = 1 } } end,
        GetMessageRanges = function() return { { oldestMessageId = "a", newestMessageId = "b" } } end, GetMessagesInRange = function() return msgs end,
        RequestMoreMessagesBefore = function(c, s, id, n) asked = { c, s, id, n } end }
    assert(GC.Pull() == 1 and GC.Lines()[1].m == "from history" and GC.Lines()[1].t == NOW - 60)
    assert(GC.LoadOlder() and asked[1] == 7 and asked[3] == "a")
end

function T.test_roster_online_first_then_rank_level_name()
    local _, GC = setup()
    local l = GC.SortRoster({ { name = "Zed", rank = 2, level = 60 }, { name = "Amy", rank = 4, level = 20, online = true },
        { name = "Bo", rank = 0, level = 10, online = true }, { name = "Cy", rank = 4, level = 30, online = true } })
    local n = {}
    for _, m in ipairs(l) do n[#n + 1] = m.name end
    assert(table.concat(n, ",") == "Bo,Cy,Amy,Zed", table.concat(n, ","))
end

function T.test_export_never_contains_guild_chat()
    local ns, GC = setup()
    GC.OnEvent("CHAT_MSG_GUILD", "SECRETGUILDLINE", "Bo")
    assert(#_G.TorporSimDB.guildChat == 1)
    local out = ns.BuildExport({})
    assert(type(out) == "string" and not out:find("SECRETGUILDLINE", 1, true) and not out:find("guildChat", 1, true))
end

-- the page on catch-all frames: -> ns, GC, view, lists (rows per list name), sent, pane. extra: more addon files loaded first
local function page(...)
    local ns, GC = setup()
    for _, f in ipairs({ ... }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    local function frame()
        local f = { scripts = {}, shown = true, msgs = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "AddMessage" then return function(s, x) s.msgs[#s.msgs + 1] = x end end
            if k == "Clear" then return function(s) s.msgs = {} end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "SetShown" then return function(s, on) s.shown = on and true or false end end
            if k:find("Height$") or k:find("Width$") then return function() return 100 end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built, lists, sent = nil, {}, {}
    ns.UI = { AddTab = function(key, _, build, refresh) built = { key, build, refresh } end }
    ns.Panels = { NewList = function(_, name, _, _, makeRow, render)
        local rows = {}
        lists[name] = rows
        local l = { scrollTo = function() end, show = function() end }
        l.fill = function() return l end
        l.update = function(n) for i = #rows, 1, -1 do rows[i] = nil end; for i = 1, n do local r = makeRow(frame()); render(r, i); rows[i] = r end end
        return l
    end }
    assert(loadfile(Mock.addon_dir .. "/Theme.lua"))("TorporSim", ns)
    local Th = ns.Theme
    Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); r.icon.tex = frame(); return r end
    Th.SetColor = function() end
    local roster = { { "Bo-Realm", "Officer", 1, 60, "Warrior", "Ironforge", "tank", "", true, 0, "WARRIOR" },
        { "Aki-Realm", "Member", 4, 22, "Mage", "", "", "", false, 0, "MAGE" } }
    _G.GetNumGuildMembers = function() return #roster end
    _G.GetGuildRosterInfo = function(i) return unpack(roster[i]) end
    _G.GetGuildRosterLastOnline = function() return 0, 0, 3, 2 end
    _G.GetGuildRosterMOTD = function() return "Raid at 8" end
    _G.IsInGuild = function() return true end
    _G.GetGuildInfo = function() return "Aggro" end
    _G.SendChatMessage = function(m, ch) sent[#sent + 1] = { m, ch } end
    GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    assert(built and built[1] == "gchat")
    GC.OnEvent("CHAT_MSG_GUILD", "hello", "Bo-Realm")
    local pane = frame()
    built[2](pane); built[3]()
    return ns, GC, GC.view, lists, sent
end
local function unpage() _G.CreateFrame, _G.GetNumGuildMembers, _G.GetGuildRosterInfo, _G.GetGuildRosterLastOnline, _G.GetGuildRosterMOTD, _G.SendChatMessage, _G.IsInGuild, _G.GetGuildInfo = nil, nil, nil, nil, nil, nil, nil, nil end

-- the page builds and refreshes on catch-all frames: roster rows, "x/y online", chat lines; Enter sends only what was typed
function T.test_page_builds_roster_and_chat_on_fake_frames()
    local _, GC, v, lists, sent = page()
    local rows = lists.TorporSimGuildChatRoster
    assert(v.count.text == "1/2 online" and #rows == 1 and rows[1].name.text == "Bo", tostring(v.count.text))
    local all = table.concat(v.chat.msgs, "\n")
    assert(v.motd.text:find("Raid at 8", 1, true) and all:find("Bo: hello", 1, true) and all:find("Message of the Day: \"Raid at 8\"", 1, true), all)
    v.off = true; GC.Refresh()
    assert(#rows == 2 and rows[2].sub.text == "last on 3d")
    assert(#sent == 0, "nothing is sent by itself")
    v.input.text = "hi guild"; v.input.scripts.OnEnterPressed(v.input)
    assert(sent[1][1] == "hi guild" and sent[1][2] == "GUILD" and v.input.text == "")
    unpage()
end

-- F338: "Games" swaps the chat for the mini-games view (no new window): challenge by name, accept, play; refused in combat
function T.test_games_view_challenge_accept_and_combat_refusal()
    local sentm = {}
    local ns, GC, v = page("Games")
    local G = ns.Games
    ns.Comm = { InGuild = function() return true end, Send = function(_, p) sentm[#sentm + 1] = p; return "id1" end }
    assert(v.gamesB and v.gpane, "Games button and pane")
    v.gamesB.scripts.OnClick(v.gamesB)
    assert(v.games and v.chat.shown == false and v.gpane.shown, "the Games view takes the chat's place")
    local u = G.ui
    u.name.text = "Bo"
    _G.InCombatLockdown = function() return true end
    u.btn.dice.scripts.OnClick(u.btn.dice)
    assert(#sentm == 0 and u.status.text:find("combat", 1, true), tostring(u.status.text))
    _G.InCombatLockdown = function() return false end
    u.btn.dice.scripts.OnClick(u.btn.dice)
    assert(#sentm == 1 and sentm[1]:find("^C;%w+;Bo;dice$"), tostring(sentm[1]))
    assert(u.status.text:find("Waiting for Bo", 1, true), tostring(u.status.text))
    -- an offer comes in: Accept / Decline show, Accept starts the game
    G.eng.g = nil
    G.eng:OnMessage("Bo-Realm", "C;q1;" .. G.eng:me() .. ";ttt")
    GC.Refresh()
    assert(u.status.text:find("Bo challenges you", 1, true) and u.accept.shown and u.decline.shown, tostring(u.status.text))
    u.accept.scripts.OnClick(u.accept)
    GC.Refresh()
    assert(G.eng:View().phase == "playing" and u.cells[1].shown, "the board shows")
    u.cells[1].scripts.OnClick(u.cells[1]) -- the guest moves second: refused, the board stays empty
    assert(G.eng:View().board[1] == "")
    v.gamesB.scripts.OnClick(v.gamesB)
    assert(not v.games and v.chat.shown, "Chat button brings the chat back")
    unpage()
end

-- F266: "Players" swaps the chat for the player marks list (recent 50 + marked); click = like, right-click = avoid, Enter = the note
-- for the selected player (never sent to chat); the roster tooltip carries a guildmate's mark
-- F420: "Open in chat" on Guild > Chat opens the guild conversation in TorporSim Chat, only while our chat is the chat window
function T.test_open_in_chat_button_follows_our_chat()
    local ns, GC, v = page()
    assert(v.openChat, "the button exists")
    local opened = 0
    ns.ChatSocial = { CanOpenGuild = function() return ns.__on end, OpenGuild = function() opened = opened + 1; return true end }
    ns.__on = false; GC.Refresh(); assert(v.openChat.shown == false, "hidden while Blizzard's chat is on")
    ns.__on = true; GC.Refresh(); assert(v.openChat.shown == true, "shown while our chat is on")
    v.openChat.scripts.OnClick(v.openChat); assert(opened == 1, "click opens the guild conversation")
    unpage()
end

function T.test_players_view_marks_and_note()
    local ns, _, v, lists, sent = page("PlayerMarks")
    local PM = ns.PlayerMarks
    PM.Set("Bo", "like") -- a first name alone is never a key: no mark
    PM.Set("Cy Vale", "avoid", "left mid run", "MAGE")
    _G.IsInRaid, _G.GetNumGroupMembers = function() return false end, function() return 2 end
    _G.UnitName = function(u) if u == "party1" then return "Ada-Brook" end return "Torpor" end
    _G.UnitClass = function(u) if u == "party1" then return "Warrior", "WARRIOR" end end
    PM.OnRoster()
    assert(v.playersB, "Players button")
    v.playersB.scripts.OnClick(v.playersB)
    assert(v.players and v.chat.shown == false, "chat hidden in the Players view")
    local rows = lists.TorporSimPlayerMarks
    assert(rows and #rows == 2 and rows[1].name.text == "Ada Brook" and rows[2].name.text == "Cy Vale", rows and #rows)
    assert(rows[2].val.text:find("Avoid", 1, true) and rows[2].sub.text:find("left mid run", 1, true))
    rows[1].scripts.OnClick(rows[1], "LeftButton")
    assert(PM.Get("Ada Brook").k == "like")
    rows = lists.TorporSimPlayerMarks
    assert(rows[1].val.text:find("Like", 1, true))
    rows[1].scripts.OnClick(rows[1], "LeftButton")
    assert(PM.Get("Ada Brook") == nil, "click again clears")
    rows = lists.TorporSimPlayerMarks
    rows[1].scripts.OnClick(rows[1], "RightButton")
    assert(PM.Get("Ada Brook").k == "avoid")
    v.input.text = "pulls everything"; v.input.scripts.OnEnterPressed(v.input)
    assert(PM.Get("Ada Brook").note == "pulls everything" and #sent == 0, "note saved, nothing sent")
    v.playersB.scripts.OnClick(v.playersB)
    assert(not v.players and v.chat.shown == true, "back to chat")
    unpage()
end

return T
