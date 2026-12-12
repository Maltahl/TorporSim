-- 4.20.1 Guild > Chat redesign: the channel rail (routing), unread counts, day separators, the level lookup, the send target and the
-- per-channel history cap. Pure parts on plain values; the page itself on the widget layer (wow_frames.lua).
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local pristine = {}
for k, v in pairs(_G) do pristine[k] = v end
local function restore() for k in pairs(_G) do if pristine[k] == nil then _G[k] = nil end end; for k, v in pairs(pristine) do _G[k] = v end end

local NOW = os.time({ year = 2026, month = 12, day = 12, hour = 6, min = 48 }) -- a Saturday
local ns, GC, C, V, H, W, sent

local function setup(opts)
    opts = opts or {}
    restore()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.time = function(t) if t then return os.time(t) end return NOW end
    _G.GetCVar = function() return nil end
    _G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, MAGE = { r = 0.25, g = 0.78, b = 0.92 } }
    _G.CLASS_ICON_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 }, MAGE = { 0.25, 0.5, 0, 0.25 } }
    _G.InCombatLockdown = function() return false end
    _G.IsInGuild = function() return opts.guild ~= false end
    _G.IsInGroup = function() return opts.group and true or false end
    _G.IsInRaid = function() return opts.raid and true or false end
    _G.GetChannelList = function() return 1, "General - Elwynn Forest", false, 2, "Trade - City", false, 4, "world", false end
    _G.hooksecurefunc = function() end
    sent = {}
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end,
        SendChatMessage = function(m, ct, lang, tgt) sent[#sent + 1] = { m, ct, lang, tgt } end }
    _G.C_GuildInfo = { IsGuildOfficer = function() return opts.officer and true or false end }
    _G.GetNumGuildMembers = function() return 2 end
    local roster = { { "Bo Stone", "Officer", 1, 46, "Warrior", "Stormwind", "", "", true, 0, "WARRIOR" },
        { "Aki Vale", "Member", 4, 22, "Mage", "Ironforge", "", "", false, 0, "MAGE" } }
    _G.GetGuildRosterInfo = function(i) return unpack(roster[i]) end
    _G.GetGuildRosterLastOnline = function() return 0, 0, 3, 2 end
    _G.GetGuildRosterMOTD = function() return opts.motd end
    _G.GetGuildInfo = function() return opts.guildName or (opts.guild ~= false and "Torpor" or nil) end
    ns = Mock.load("Json", "Settings", "Export", "Swap", "Tools", "GuildChat", "Chat", "ChatView", "ChatHistory")
    GC, C, V, H = ns.GuildChat, ns.Chat, ns.ChatView, ns.ChatHistory
    C.Reset()
    return ns
end
local function keys(rail) local t = {}; for _, e in ipairs(rail) do t[#t + 1] = e.key end; return table.concat(t, ",") end

---------------------------------------------------------------- routing: the rail and where each entry's lines come from
function T.test_rail_lists_guild_group_say_whispers_and_numbered_channels()
    setup()
    GC.OnEvent("CHAT_MSG_WHISPER", "psst", "Raid-Realm") -- a player named Raid: their conversation never collides with the Raid channel
    local rail = GC.Rail(GC.Ctx())
    eq(keys(rail), "guild,say,w:raid,ch:general,ch:trade,ch:world", "not grouped, not an officer")
    eq(rail[4].num, 1); eq(rail[4].label, "General"); eq(rail[5].num, 2); eq(rail[6].num, 4)
    setup({ officer = true, group = true })
    eq(keys(GC.Rail(GC.Ctx())), "guild,officer,party,say,ch:general,ch:trade,ch:world", "officer + party")
    setup({ group = true, raid = true, guild = false })
    eq(keys(GC.Rail(GC.Ctx())), "raid,say,ch:general,ch:trade,ch:world", "raid instead of party, no guild entries outside a guild")
    -- officer lines already read and the client does not say (no IsGuildOfficer): the entry shows
    setup()
    _G.C_GuildInfo = nil
    GC.OnEvent("CHAT_MSG_OFFICER", "promote Aki", "Bo")
    assert(keys(GC.Rail(GC.Ctx())):find("guild,officer", 1, true))
    restore()
end

function T.test_records_come_from_the_selected_channel_only()
    setup()
    GC.OnEvent("CHAT_MSG_GUILD", "raid at 8", "Bo Stone")
    GC.OnEvent("CHAT_MSG_OFFICER", "secret plans", "Bo Stone")
    local trade = C.Ensure("ch:trade", { label = "Trade" })
    C.Add(trade, { time = NOW, kind = "speech", author = "Cy Dorn", body = "WTS ore", text = "WTS ore", class = "MAGE", event = "CHANNEL" })
    local g = GC.Records("guild")
    eq(#g, 1); eq(g[1].body, "raid at 8"); eq(g[1].class, "WARRIOR", "class from the roster"); eq(g[1].level, 46, "level from the roster")
    local o = GC.Records("officer")
    eq(#o, 1); eq(o[1].body, "secret plans")
    local t = GC.Records("ch:trade")
    eq(#t, 1); eq(t[1].body, "WTS ore")
    eq(#GC.Records("ch:general"), 0)
    GC.OnEvent("CHAT_MSG_WHISPER", "hello", "Aki Vale")
    local w = GC.Records("w:" .. GC.WKey("Aki Vale"))
    eq(#w, 1); eq(w[1].body, "hello"); eq(w[1].level, 22)
    restore()
end

---------------------------------------------------------------- unread counts
function T.test_unread_counts_per_entry_and_cleared_on_view()
    setup()
    local trade = C.Ensure("ch:trade", { label = "Trade" })
    for i = 1, 3 do C.Add(trade, { time = NOW, kind = "speech", author = "Cy", body = "x" .. i, text = "x" .. i, event = "CHANNEL" }) end
    GC.OnEvent("CHAT_MSG_WHISPER", "one", "Aki Vale")
    GC.OnEvent("CHAT_MSG_WHISPER", "two", "Aki Vale")
    local by = {}
    for _, e in ipairs(GC.Rail(GC.Ctx())) do by[e.key] = e.unread end
    eq(by["ch:trade"], 3, "trade"); eq(by["w:aki-vale"], 2, "whisper"); eq(by.guild, 0, "guild")
    GC.MarkRead("ch:trade"); GC.MarkRead("w:aki-vale")
    for _, e in ipairs(GC.Rail(GC.Ctx())) do by[e.key] = e.unread end
    eq(by["ch:trade"], 0); eq(by["w:aki-vale"], 0)
    restore()
end

---------------------------------------------------------------- day separators, the MOTD line, the line format
function T.test_day_separators_motd_and_line_format()
    setup({ motd = "Raid sign ups are up" })
    local fri = NOW - 86400
    GC.Add({ { t = fri + 3600, n = "Bo Stone", m = "late night", c = "g" }, { t = NOW + 60, n = "Bo Stone", m = "morning", c = "g" } })
    GC.NoteMotd("Raid sign ups are up", NOW)
    GC.NoteMotd("Raid sign ups are up", NOW + 500) -- the same text again: not a second line
    local out = GC.RenderLines(GC.Records("guild"))
    local text = {}
    for i, l in ipairs(out) do text[i] = l.text end
    local all = table.concat(text, "\n")
    assert(text[1]:find("Friday, December 11", 1, true), "a separator before the first day: " .. text[1])
    assert(all:find("Saturday, December 12", 1, true), all)
    local motd, line
    for i, s in ipairs(text) do if s:find("Message of the Day", 1, true) then motd = i end; if s:find("morning", 1, true) then line = s end end
    assert(motd and text[motd]:find("06:48", 1, true) and text[motd]:find("Raid sign ups are up", 1, true), "MOTD inline at its time")
    eq(out[motd].g, 1, "MOTD in green")
    -- class icon, HH:MM, (level), the class-coloured name as a player link, then the text
    assert(line:find("|T", 1, true) and line:find("06:49", 1, true) and line:find("(46)", 1, true) and line:find("|Hplayer:Bo-Stone|h", 1, true)
        and line:find("morning", 1, true), line)
    restore()
end

---------------------------------------------------------------- level lookup
function T.test_level_from_roster_then_chat_cache_then_who()
    setup()
    eq(GC.LevelOf("Bo Stone", { ["bo stone"] = 46 }), 46, "roster first")
    C.NoteLevel("Cy Dorn", 33)
    eq(GC.LevelOf("Cy Dorn", {}), 33, "the chat's level cache (friends / who)")
    ns.LFG = { levels = { [ns.NameKey("Di Moor")] = 18 } }
    eq(GC.LevelOf("Di Moor", {}), 18, "the who / LFG cache")
    eq(GC.LevelOf("Nobody Here", {}), nil)
    restore()
end

---------------------------------------------------------------- the send target
function T.test_send_target_per_entry_and_never_a_fallback()
    setup({ group = true })
    local ctx = GC.Ctx()
    eq(GC.SendTarget("guild", ctx), "GUILD"); eq(GC.SendTarget("say", ctx), "SAY"); eq(GC.SendTarget("party", ctx), "PARTY")
    eq(GC.SendTarget("raid", ctx), nil, "not in a raid: nothing, never Say")
    local ct, n = GC.SendTarget("ch:trade", ctx)
    eq(ct, "CHANNEL"); eq(n, 2)
    eq(GC.SendTarget("ch:lookingforgroup", ctx), nil, "a channel we left")
    GC.OnEvent("CHAT_MSG_WHISPER", "hi", "Aki Vale")
    local wct, who = GC.SendTarget("w:aki-vale", ctx)
    eq(wct, "WHISPER"); eq(who, "Aki-Vale", "Forever whisper targets are First-Surname")
    eq(GC.SendTarget("w:nobody", ctx), nil)
    eq(GC.WKey("Aki Vale"), GC.WKey("Aki-Vale"), "a roster click and a chat whisper are one conversation")
    restore()
end

---------------------------------------------------------------- the page: rail click selects, Enter sends there, unread clears on view
function T.test_page_rail_click_sends_to_the_selected_channel()
    setup()
    local pane = W.CreateFrame("Frame", nil, _G.UIParent); pane:SetSize(1000, 600); pane:SetPoint("TOPLEFT")
    local built
    ns.UI = { AddTab = function(key, _, build) if key == "gchat" then built = build end end }
    assert(loadfile(Mock.addon_dir .. "/Panels.lua"))("TorporSim", ns)
    ns.UI = { AddTab = function(key, _, build) if key == "gchat" then built = build end end }
    GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    local trade = C.Ensure("ch:trade", { label = "Trade" })
    C.Add(trade, { time = NOW, kind = "speech", author = "Cy Dorn", body = "WTS ore", text = "WTS ore", event = "CHANNEL" })
    built(pane)
    local v = GC.view
    eq(v.sel, "guild")
    local row
    for _, e in ipairs(v.railRows) do if e.key == "ch:trade" then row = e end end
    assert(row and row.unread == 1, "trade shows one unread")
    GC.Select("ch:trade")
    eq(v.sel, "ch:trade"); eq(C.Conv("ch:trade").unread, 0, "cleared on view")
    local found = false
    for _, m in ipairs(v.chat._msgs or v.chat.msgs or {}) do if m:find("WTS ore", 1, true) then found = true end end
    assert(found, "the message pane shows trade")
    v.input:SetText("WTB herbs")
    v.input:GetScript("OnEnterPressed")(v.input)
    eq(#sent, 1); eq(sent[1][1], "WTB herbs"); eq(sent[1][2], "CHANNEL"); eq(sent[1][4], 2)
    restore()
end

---------------------------------------------------------------- history: every channel kept, capped per channel
function T.test_history_capped_per_channel()
    setup()
    local s = H.Store()
    local function lines(n, tag) local out = {}; for i = 1, n do out[i] = H.Line({ time = NOW - 3600 + i, kind = "speech", author = "Cy", body = tag .. i, text = tag .. i, event = "CHANNEL" }) end; return out end
    s.convs["ch:trade"] = { blocks = {}, loose = lines(H.PER_CONV + 50, "t") }
    s.convs["say"] = { blocks = {}, loose = lines(10, "s") }
    H.Pack(NOW)
    eq(H.Count("ch:trade"), H.PER_CONV, "trade capped on its own")
    eq(H.Count("say"), 10, "a quiet channel keeps all")
    eq(H.Decode(H.Newest("ch:trade", 1)[1], "ch:trade").body, "t" .. (H.PER_CONV + 50), "the newest stay")
    restore()
end

---------------------------------------------------------------- review round 1
-- a Forever guild sender "First-Surname" keeps the surname: the link, the whisper and the roster level all use the full name
function T.test_forever_sender_keeps_surname()
    setup()
    GC.OnEvent("CHAT_MSG_GUILD", "raid at 8", "Bo-Stone")
    local g = GC.Records("guild")
    eq(g[1].author, "Bo Stone"); eq(g[1].target, "Bo-Stone"); eq(g[1].level, 46); eq(g[1].class, "WARRIOR")
    restore()
end
-- a multi-line paste goes through C_ChatInfo too (a client without the old global)
function T.test_paste_uses_c_chatinfo()
    setup()
    _G.SendChatMessage = nil
    GC.PadLoad("one\ntwo", "CHANNEL", 2)
    eq(GC.PadSend(), "two")
    eq(#sent, 1); eq(sent[1][1], "one"); eq(sent[1][2], "CHANNEL"); eq(sent[1][4], 2)
    restore()
end
-- officer: a demoted player (IsGuildOfficer false) neither sees nor sends to Officer, even with old officer lines kept
function T.test_officer_never_when_not_officer()
    setup({ officer = false })
    _G.C_GuildInfo.IsGuildOfficer = function() return false end
    GC.OnEvent("CHAT_MSG_OFFICER", "old", "Bo")
    local ctx = GC.Ctx()
    assert(not keys(GC.Rail(ctx)):find("officer", 1, true))
    eq(GC.SendTarget("officer", ctx), nil)
    restore()
end
-- the page built in combat never takes the keyboard (it would eat every key); after the fight it does
local function buildPage()
    local pane = W.CreateFrame("Frame", nil, _G.UIParent); pane:SetSize(1000, 600); pane:SetPoint("TOPLEFT")
    local built
    ns.UI = { AddTab = function(key, _, build) if key == "gchat" then built = build end end }
    assert(loadfile(Mock.addon_dir .. "/Panels.lua"))("TorporSim", ns)
    ns.UI = { AddTab = function(key, _, build) if key == "gchat" then built = build end end }
    GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    built(pane)
    return pane, GC.view
end
function T.test_keyboard_only_out_of_combat()
    setup()
    local inCombat = true
    _G.InCombatLockdown = function() return inCombat end
    local pane, v = buildPage()
    assert(not pane._kbd and v.keysOff, "no keyboard taken in combat")
    inCombat = false
    GC.OnEvent("PLAYER_REGEN_ENABLED")
    assert(not v.keysOff and pane._kbd, "taken after the fight")
    restore()
end
-- a line in another channel only updates the rail's count; the selected channel's lines are not rebuilt
function T.test_other_channel_line_updates_rail_only()
    setup()
    local _, v = buildPage()
    local trade = C.Ensure("ch:trade", { label = "Trade" })
    local painted = 0
    local clear = v.chat.Clear
    v.chat.Clear = function(...) painted = painted + 1; return clear(...) end
    _G.C_Timer = nil
    C.Add(trade, { time = NOW, kind = "speech", author = "Cy", body = "x", text = "x", event = "CHANNEL" })
    eq(painted, 0, "guild lines not rebuilt")
    local row
    for _, e in ipairs(v.railRows) do if e.key == "ch:trade" then row = e end end
    eq(row.unread, 1)
    GC.Select("ch:trade"); painted = 0
    C.Add(trade, { time = NOW, kind = "speech", author = "Cy", body = "y", text = "y", event = "CHANNEL" })
    eq(painted, 1, "the selected channel repaints")
    eq(trade.unread, 0, "read: it is on screen")
    restore()
end

---------------------------------------------------------------- review round 2
-- a line saved before 4.20.1 ("Bo") and the same line from the client's history now ("Bo-Stone") are one line
function T.test_old_first_name_line_not_doubled()
    setup()
    _G.TorporSimDB.guildChat = { { t = NOW - 30, n = "Bo", m = "raid at 8", c = "g" } }
    eq(GC.Add({ { t = NOW - 28, n = "Bo-Stone", m = "raid at 8", c = "g" } }), 0)
    eq(#GC.Lines(), 1)
    -- two members with one first name saying the same thing together are two lines
    eq(GC.Add({ { t = NOW, n = "Bo-Stone", m = "gz", c = "g" }, { t = NOW + 10, n = "Bo-Hill", m = "gz", c = "g" } }), 2)
    eq(GC.Add({ { t = NOW + 5, n = "Bo-Hill", m = "gz", c = "g" } }), 0, "the same member again within 90 s: one line")
    restore()
end
-- the MOTD waits for the guild name (never a shared slot), and each guild keeps its own
function T.test_motd_per_guild_and_not_before_the_name()
    setup()
    _G.GetGuildInfo = function() return nil end
    GC.NoteMotd("hello", NOW)
    eq(GC.Motd(), nil, "unknown guild: nothing stored")
    _G.GetGuildInfo = function() return "A" end
    GC.NoteMotd("motd A", NOW)
    _G.GetGuildInfo = function() return "B" end
    eq(GC.Motd(), nil, "another guild does not see A's")
    GC.NoteMotd("motd B", NOW)
    _G.GetGuildInfo = function() return "A" end
    eq(GC.Motd().m, "motd A")
    -- a MOTD event before the guild name: the next roster update stores it
    _G.GetGuildInfo = function() return nil end
    GC.OnEvent("GUILD_MOTD", "motd C")
    _G.GetGuildInfo = function() return "C" end
    _G.GetGuildRosterMOTD = function() return "motd C" end
    GC.OnEvent("GUILD_ROSTER_UPDATE")
    eq(GC.Motd().m, "motd C")
    restore()
end
-- our own guild line stored as "First Surname" is still ours in the chat history view
function T.test_own_full_name_guild_line_is_mine()
    setup()
    C.MyFirst = function() return "Maltahl" end
    C.MyFull = function() return "Maltahl Furyvein" end
    GC.OnEvent("CHAT_MSG_GUILD", "hi", "Maltahl-Furyvein")
    local conv = C.NewConv("guild")
    H.OnConv(conv)
    assert(conv.history[1] and conv.history[1].mine == true, "mine")
    restore()
end

return T
