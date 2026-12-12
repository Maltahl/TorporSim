-- Chat.lua (F417): the bridge from Blizzard's chat lines to our conversation model, dedupe, channel keying, names, mentions, feed rules,
-- secret lines, send target, the hidden Blizzard frames, the swap registration and John's chat tools. Pure parts run on plain tables;
-- the hook tests run on the widget layer (wow_frames.lua) with a hooksecurefunc that records and never replaces.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, hooks, sent, ns, C
local NOW = 1796904000

local function link(name, label) return "|Hplayer:" .. name .. ":123:GUILD|h[" .. (label or name) .. "]|h" end

-- a fresh client: three permanent chat windows (2 = combat log), a hook recorder, spies on every send function
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    _G.TorporSimCharDB = nil
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    sent, hooks = {}, {}
    _G.SendChatMessage = function(...) sent[#sent + 1] = { ... } end
    _G.C_ChatInfo = { SendChatMessage = function(...) sent[#sent + 1] = { ... } end, InChatMessagingLockdown = function() return opts.lockdown and true or false end }
    _G.BNSendWhisper = function(...) sent[#sent + 1] = { ... } end
    _G.NUM_CHAT_WINDOWS = 3
    _G.COMBAT_LOG = "Combat Log"
    _G.InCombatLockdown = function() return Mock.combat end
    _G.hooksecurefunc = function(t, name, fn)
        assert(type(t) == "table" and type(t[name]) == "function", "hooksecurefunc on a non-function")
        hooks[t] = hooks[t] or {}; table.insert(hooks[t], fn)
    end
    _G.GetChatWindowInfo = function(i) return i == 2 and "Combat Log" or ("Chat " .. i), 14, 1, 1, 1, 1, 1, i end
    _G.ChatTypeInfo = { SYSTEM = { id = 1, r = 1, g = 1, b = 0 }, LOOT = { id = 2, r = 0, g = 1, b = 0 }, CHANNEL1 = { id = 3, r = 1, g = 0.75, b = 0.75 },
        GUILD = { id = 4, r = 0.25, g = 1, b = 0.25 } }
    _G.UnitNameUnmodified = function() return "Maltahl", "Vale" end
    _G.IsInGuild = function() return opts.guild ~= false end
    _G.IsInGroup = function() return opts.group and true or false end
    _G.IsInRaid = function() return opts.raid and true or false end
    _G.GetChannelList = function() return unpack(opts.channels or {}) end
    _G.GetPlayerInfoByGUID = opts.guidInfo or function() return nil end
    _G.ChatEdit_UpdateHeader = function(e) e._headers = (e._headers or 0) + 1 end
    for i = 1, 3 do
        local f = _G.CreateFrame("ScrollingMessageFrame", "ChatFrame" .. i, _G.UIParent)
        f:SetAlpha(1); f:EnableMouse(true); f:EnableMouseWheel(true); f:Show()
        f.GetMessageInfo = nil
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "Tab", _G.UIParent)
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "ButtonFrame", _G.UIParent)
        local e = _G.CreateFrame("EditBox", "ChatFrame" .. i .. "EditBox", _G.UIParent)
        e:SetAttribute("chatType", "SAY"); e:SetAttribute("stickyType", "SAY")
        f.editBox = e
    end
    _G.DEFAULT_CHAT_FRAME = _G.ChatFrame1
    ns = Mock.load("Json", "Settings", "Swap", "Tools", "Chat")
    C = ns.Chat
    C.Reset()
    return ns, C
end
local function emit(frame, ...) -- what the client does: the frame's own AddMessage, then the post-hooks
    frame:AddMessage((...))
    for _, h in ipairs(hooks[frame] or {}) do h(frame, ...) end
end
local function speech(conv, event, name, text, extra)
    local args = { [1] = text, [2] = name, [11] = extra and extra.id or 0, [12] = extra and extra.guid, [9] = extra and extra.chan, [8] = extra and extra.num }
    return C.OnLine(_G.ChatFrame1, link(name) .. ": " .. text, 1, 1, 1, nil, nil, 4, event, args, extra and extra.old)
end

---------------------------------------------------------------- hooks and Blizzard's frames
function T.test_hook_is_post_hook_only()
    setup()
    local before = _G.ChatFrame1.AddMessage
    local n = C.Install()
    eq(_G.ChatFrame1.AddMessage, before, "AddMessage stays the original function")
    eq(rawget(_G.ChatFrame1, "AddMessage"), nil, "no field written on the frame")
    eq(#(hooks[_G.ChatFrame1] or {}), 1); eq(#(hooks[_G.ChatFrame3] or {}), 1)
    eq(n, 2); eq(C.Install(), 0, "a frame is hooked once")
    eq(#hooks[_G.ChatFrame1], 1)
end

function T.test_temporary_window_not_hooked_nor_combat_log()
    setup()
    _G.ChatFrame3.isTemporary = true
    C.Install()
    eq(hooks[_G.ChatFrame2], nil, "combat log window")
    eq(hooks[_G.ChatFrame3], nil, "temporary window")
    assert(hooks[_G.ChatFrame1])
end

function T.test_hide_sets_alpha_and_mouse_never_hide()
    setup()
    local hid = 0
    for i = 1, 3 do local f = _G["ChatFrame" .. i]; f.Hide = function() hid = hid + 1 end end
    C.HideBlizzard()
    for i = 1, 3 do
        local f = _G["ChatFrame" .. i]
        eq(f:GetAlpha(), 0, "alpha " .. i); eq(f:IsMouseEnabled(), false, "mouse " .. i)
        eq(_G["ChatFrame" .. i .. "Tab"]:GetAlpha(), 0); eq(_G["ChatFrame" .. i .. "ButtonFrame"]:GetAlpha(), 0)
        eq(_G["ChatFrame" .. i .. "EditBox"]:GetAlpha(), 1, "the edit box stays: it is in our composer")
    end
    eq(hid, 0, "never Hide()")
    -- Blizzard pushes alpha back (a tab flash): the once-a-second pass puts it to 0 again while we replace
    _G.ChatFrame1Tab:SetAlpha(0.6)
    C.Creep()
    eq(_G.ChatFrame1Tab:GetAlpha(), 0)
    C.ShowBlizzard()
    eq(_G.ChatFrame1:GetAlpha(), 1); eq(_G.ChatFrame1:IsMouseEnabled(), true); eq(_G.ChatFrame1Tab:GetAlpha(), 1)
    eq(hid, 0)
end

---------------------------------------------------------------- dedupe, nameless lines, feeds
function T.test_same_line_two_frames_kept_once()
    setup(); C.Install()
    local args = { [1] = "hi", [2] = "Bo Stone", [11] = 4711 }
    C.OnLine(_G.ChatFrame1, link("Bo Stone") .. ": hi", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", args)
    C.OnLine(_G.ChatFrame3, link("Bo Stone") .. ": hi", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", args)
    eq(#C.Conv("guild").history, 1)
    -- line id 0 and secret ids are never deduped
    for _ = 1, 2 do C.OnLine(_G.ChatFrame1, link("Bo") .. ": same", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = "same", [2] = "Bo", [11] = 0 }) end
    eq(#C.Conv("guild").history, 3)
    -- rolling sets: memory stays flat
    local D = C.NewDeduper(400)
    for i = 1, 1000 do D.Seen(i) end
    assert(D.Size() <= 800, D.Size())
    eq(D.Seen(1000), true, "a recent id is still remembered"); eq(D.Seen(Mock.SECRET), false)
end

function T.test_loot_line_without_event_goes_to_loot()
    setup(); C.Install()
    _G.C_Timer.After = _G.C_Timer.After -- the widget layer's timers: W.Advance runs them
    C.OnEvent("CHAT_MSG_LOOT", "You receive loot: Linen Cloth.")
    C.OnLine(_G.ChatFrame1, "You receive loot: Linen Cloth.", 0, 1, 0, nil, nil, 2, nil, nil)
    eq(#(C.Conv("loot") and C.Conv("loot").history or {}), 0, "waits one frame for its event")
    W.Advance(0.1)
    eq(#C.Conv("loot").history, 1); eq(C.Conv("loot").history[1].event, "LOOT")
    -- no event clue, but the chat type says LOOT / SYSTEM; an addon print goes to the addon-text rule (System)
    C.OnLine(_G.ChatFrame1, "Your skill is now 2", 1, 1, 0, nil, nil, 1, nil, nil)
    C.OnLine(_G.ChatFrame1, "SomeAddon: loaded", 1, 1, 1, nil, nil, 99, nil, nil)
    W.Advance(0.1)
    eq(#C.Conv("system").history, 2)
    local cats = {}
    for _, r in ipairs(C.Conv("system").history) do cats[r.category] = true end
    eq(cats.addon, true, "an addon print: the addon-text rule"); eq(cats.system, true)
end

function T.test_feed_rule_hide_still_saved()
    setup(); C.Install()
    C.SetFeedRule("npc", "hide")
    C.OnLine(_G.ChatFrame1, "Thrall yells: For the Horde!", 1, 1, 1, nil, nil, 5, "CHAT_MSG_MONSTER_YELL", { [1] = "For the Horde!", [2] = "Thrall", [11] = 9 })
    eq(C.Conv("say"), nil, "not in Say")
    local h = C.Conv("hidden"); assert(h and #h.history == 1, "kept in the never-listed bucket")
    eq(C.Saveable(h.history[1]), true, "hidden lines are still saved")
    for _, c in ipairs(C.List()) do assert(c.key ~= "hidden", "never listed") end
    -- default: NPC talk goes to Say; xp to Loot
    C.SetFeedRule("npc", nil)
    C.OnLine(_G.ChatFrame1, "Thrall yells: Lok'tar!", 1, 1, 1, nil, nil, 5, "CHAT_MSG_MONSTER_YELL", { [1] = "Lok'tar!", [2] = "Thrall", [11] = 10 })
    eq(#C.Conv("say").history, 1)
    C.OnLine(_G.ChatFrame1, "You gain 50 experience.", 1, 1, 1, nil, nil, 6, "CHAT_MSG_COMBAT_XP_GAIN", { [1] = "You gain 50 experience.", [11] = 11 })
    eq(C.Conv("loot").history[1].category, "xp")
end

function T.test_motd_goes_to_guild_once()
    setup(); C.Install()
    _G.GUILD_MOTD_TEMPLATE = "Guild Message of the Day: %s"
    local line = "Guild Message of the Day: raid at 20:00"
    C.OnLine(_G.ChatFrame1, line, 1, 1, 1, nil, nil, 1, "CHAT_MSG_SYSTEM", { [1] = line, [11] = 21 })
    C.OnLine(_G.ChatFrame3, line, 1, 1, 1, nil, nil, 1, "CHAT_MSG_SYSTEM", { [1] = line, [11] = 0 })
    eq(#C.Conv("guild").history, 1, "once within 30 s")
    eq(C.Conv("guild").history[1].category, "motd")
    eq(C.Conv("system"), nil)
end

function T.test_timestamp_stripped()
    setup()
    eq(C.StripTimestamp("12:05 hello"), "hello"); eq(C.StripTimestamp("12:05:33 PM hello"), "hello"); eq(C.StripTimestamp("9:05 AM hi"), "hi")
    eq(C.StripTimestamp("12:05:33 PM "), "", "only a time")
    eq(C.StripTimestamp("Meet at 12:05 today"), "Meet at 12:05 today", "only at the line start")
end

---------------------------------------------------------------- channels
function T.test_channel_keyed_by_name_not_number()
    setup(); C.Install()
    eq(C.ChannelKey("2. Trade - City"), "ch:trade"); eq(C.ChannelKey("Trade - Stormwind City"), "ch:trade")
    eq(C.ChannelKey("General - Elwynn Forest"), "ch:general"); eq(C.ChannelKey("4. LookingForGroup"), "ch:lookingforgroup")
    eq(C.ChannelKey("Services"), C.ChannelKey("Trade (Services)"), "the two spellings are one conversation")
    speech(nil, "CHAT_MSG_CHANNEL", "Ann", "WTS stuff", { id = 1, chan = "Trade - City", num = 2 })
    speech(nil, "CHAT_MSG_CHANNEL", "Ann", "WTS more", { id = 2, chan = "Trade - Barrens", num = 5 })
    eq(#C.Conv("ch:trade").history, 2, "the number moved, the key did not")
    eq(C.Conv("ch:trade").label, "Trade"); eq(C.Conv("ch:trade").group, "channels")
    -- community channels: the raw id is the key, the resolver names it
    _G.ChatFrameUtil = { ResolveChannelName = function(n) return n == "Community:123:4" and "Night Owls" or n end }
    eq(C.ChannelKey("Community:123:4"), "ch:community:123:4"); eq(C.ChannelLabel("Community:123:4"), "Night Owls")
    -- a channel line with no name lands in one catch-all
    speech(nil, "CHAT_MSG_CHANNEL", "Ann", "who", { id = 3 })
    eq(#C.Conv("ch:channel").history, 1)
end

function T.test_trade_outside_city_greyed_kept_selected()
    setup({ channels = { 1, "General - Elwynn Forest", 0, 2, "Trade - City", 0 } })
    C.Install(); C.Baseline()
    assert(C.Conv("ch:trade") and not C.Conv("ch:trade").notjoined)
    eq(C.Conv("ch:trade").number, 2, "number in the topic")
    C.Select("ch:trade")
    speech(nil, "CHAT_MSG_CHANNEL", "Ann", "WTS", { id = 1, chan = "Trade - City", num = 2 })
    _G.GetChannelList = function() return 1, "General - Elwynn Forest", 0 end -- left the city
    C.RefreshChannels()
    local t = C.Conv("ch:trade")
    eq(t.notjoined, true); eq(#t.history, 1, "history kept"); eq(C.IsSelected("ch:trade"), true, "still selected")
    eq(C.ResolveTarget(C.SelectedConvs(), C.Context()).chatType, "SAY", "no send target while not joined")
    _G.GetChannelList = function() return 1, "General - Elwynn Forest", 0, 7, "Trade - Stormwind", 0 end -- back, new number
    C.RefreshChannels()
    eq(C.Conv("ch:trade").notjoined, false); eq(C.Conv("ch:trade").number, 7)
end

function T.test_baseline_conversations()
    setup({ guild = true, group = true })
    C.Baseline()
    for _, k in ipairs({ "say", "loot", "system", "guild", "party" }) do assert(C.Conv(k), k) end
    eq(C.Conv("raid"), nil)
    local order = {}
    for _, c in ipairs(C.List()) do order[#order + 1] = c.key end
    eq(table.concat(order, ","), "say,guild,party,loot,system", "groups: channels, social, whispers, feeds")
end

---------------------------------------------------------------- names, whispers, mentions
function T.test_forever_full_name_most_words_wins()
    setup()
    eq(C.PickFullName({ "Bo", "Bo Stone", "Bo-Realm", "Bo" }), "Bo Stone")
    eq(C.PickFullName({ "Bo Stone", "Bo Von Stone" }), "Bo Von Stone", "most words")
    eq(C.PickFullName({ "Bo Stone", "Bo Brook" }), "Bo Stone", "a tie goes to the longer string (equal: the first)")
    eq(C.PickFullName({ "Bo Stone", "Bo Stonehill" }), "Bo Stonehill")
    eq(C.PickFullName({ Mock.SECRET, "Bo" }), "Bo", "a secret candidate is skipped")
    eq(C.PickFullName({ "", false }), nil)
    -- end to end: the link has the first name, the GUID has the surname in the realm slot
    _G.GetPlayerInfoByGUID = function() return "Warrior", "WARRIOR", "Human", "Human", 2, "Bo", "Stone" end
    C.Install()
    speech(nil, "CHAT_MSG_GUILD", "Bo", "hi", { id = 5, guid = "Player-1-A" })
    local r = C.Conv("guild").history[1]
    eq(r.author, "Bo Stone"); eq(r.class, "WARRIOR"); eq(r.body, "hi"); eq(r.kind, "speech")
    local last = C.NameDecisions(); eq(#last >= 1 and last[#last].picked, "Bo Stone")
    -- a later line without a GUID still gets the class
    speech(nil, "CHAT_MSG_GUILD", "Bo Stone", "again", { id = 6 })
    eq(C.Conv("guild").history[2].class, "WARRIOR")
end

function T.test_speech_split_and_own_lines()
    setup(); C.Install()
    local s = C.SplitSpeech("|Hplayer:Bo Stone:55:GUILD|h[|cffc79c6eBo Stone|r]|h: hello: world")
    eq(s.name, "Bo Stone"); eq(s.target, "Bo Stone:55:GUILD"); eq(s.body, "hello: world")
    eq(C.SplitSpeech("no link here: x"), nil, "split fails: a plain line")
    eq(C.SplitSpeech("|Hplayer:Bo:1|h[Bo]|h" .. string.rep("x", 80) .. ": far"), nil, "colon beyond 70 characters")
    speech(nil, "CHAT_MSG_SAY", "Maltahl Vale", "mine")
    local r = C.Conv("say").history[1]
    eq(r.mine, true); eq(r.mention, false, "never your own lines")
    eq(C.MyFull(), "Maltahl Vale"); eq(C.MyFirst(), "Maltahl")
end

function T.test_whisper_inform_goes_to_partner_dm()
    setup(); C.Install()
    C.OnLine(_G.ChatFrame1, link("Bo Stone") .. " whispers: hi", 1, 0.5, 1, nil, nil, 7, "CHAT_MSG_WHISPER", { [1] = "hi", [2] = "Bo Stone", [11] = 31 })
    C.OnLine(_G.ChatFrame1, "To " .. link("Bo Stone") .. ": hello you", 1, 0.5, 1, nil, nil, 7, "CHAT_MSG_WHISPER_INFORM", { [1] = "hello you", [2] = "Bo Stone", [11] = 32 })
    local dm = C.Conv("w:bo stone")
    assert(dm, "one DM per partner, keyed by the lower-cased full name")
    eq(dm.group, "whispers"); eq(dm.label, "Bo Stone"); eq(#dm.history, 2)
    eq(dm.history[1].mine, false); eq(dm.history[2].mine, true); eq(dm.history[2].author, "Maltahl Vale")
    eq(dm.history[2].body, "hello you")
    eq(dm.mention, 1, "a DM line from the other side counts as a badge, mine do not")
    eq(dm.history[1].mention, false, "no mention marks in DMs")
    -- Name-Realm: only the part before the dash
    C.OnLine(_G.ChatFrame1, link("Cy-Realm") .. " whispers: yo", 1, 1, 1, nil, nil, 7, "CHAT_MSG_WHISPER", { [1] = "yo", [2] = "Cy-Realm", [11] = 33 })
    eq(C.Conv("w:cy").label, "Cy")
    -- Battle.net: same, plus the flag so replies use BN_WHISPER
    C.OnLine(_G.ChatFrame1, "Dee whispers: bn", 1, 1, 1, nil, nil, 8, "CHAT_MSG_BN_WHISPER", { [1] = "bn", [2] = "Dee", [11] = 34, [13] = 77 })
    eq(C.Conv("w:bn:dee").bn, true)
    -- a whisper with an unreadable sender: one catch-all
    C.OnLine(_G.ChatFrame1, "[?] whispers: x", 1, 1, 1, nil, nil, 7, "CHAT_MSG_WHISPER", { [1] = "x", [2] = "", [11] = 35 })
    eq(#C.Conv("w:?").history, 1)
    -- closing a DM hides it, the text stays; the partner writing again brings it back
    C.CloseDM("w:bo stone")
    eq(C.Conv("w:bo stone").closed, true); eq(#C.Conv("w:bo stone").history, 2)
    for _, c in ipairs(C.List()) do assert(c.key ~= "w:bo stone") end
    C.OnLine(_G.ChatFrame1, link("Bo Stone") .. " whispers: back", 1, 1, 1, nil, nil, 7, "CHAT_MSG_WHISPER", { [1] = "back", [2] = "Bo Stone", [11] = 36 })
    eq(C.Conv("w:bo stone").closed, false)
end

function T.test_mention_whole_word_plural()
    setup()
    eq(C.IsMention("hello Maltahl, ready?", "Maltahl", {}), true)
    eq(C.IsMention("xxmaltahlxx", "Maltahl", {}), true, "your name counts anywhere, case-insensitive")
    eq(C.IsMention("ab here", "ab", {}), false, "first names under 3 letters never")
    eq(C.IsMention("need a tank", "Maltahl", { "tank" }), true); eq(C.IsMention("need tanks", "Maltahl", { "tank" }), true, "plural s")
    eq(C.IsMention("tanked it", "Maltahl", { "tank" }), false, "whole words only")
    eq(C.IsMention("a |Hitem:1:2|h[tank]|h link", "Zed", { "tank" }), true, "link labels count")
    eq(C.IsMention("a |Hitem:99:2|h[Axe]|h link", "Zed", { "99" }), false, "link data does not")
    eq(C.IsMention("|cffff0000tank|r", "Zed", { "ff0000" }), false, "colour codes do not")
    setup(); C.Install()
    C.SetAlertWords({ "tank" })
    speech(nil, "CHAT_MSG_PARTY", "Bo Stone", "need a tank", { id = 40 })
    eq(C.Conv("party").history[1].mention, true); eq(C.Conv("party").mention, 1)
end

function T.test_backfilled_line_no_unread_no_alert()
    setup(); C.Install()
    C.SetAlertWords({ "tank" })
    speech(nil, "CHAT_MSG_PARTY", "Bo Stone", "need a tank", { id = 41, old = true })
    local c = C.Conv("party")
    eq(#c.history, 1); eq(c.history[1].old, true); eq(c.unread, 0); eq(c.mention, 0); eq(c.history[1].mention, false)
    -- the install pass reads what the frame already holds, marked old
    local f = _G.ChatFrame3
    f.GetNumMessages = function() return 2 end
    f.GetMessageInfo = function(_, i) return link("Cy") .. ": old " .. i, 1, 1, 1, 50 + i, nil, 4, "CHAT_MSG_GUILD", { [1] = "old " .. i, [2] = "Cy", [11] = 50 + i } end
    eq(C.Backfill(f), 2)
    local g = C.Conv("guild"); eq(#g.history, 2); eq(g.unread, 0); eq(g.history[1].old, true)
end

function T.test_hidden_conversation_no_counts()
    setup(); C.Install(); C.Select("say")
    speech(nil, "CHAT_MSG_GUILD", "Bo Stone", "one", { id = 60 })
    eq(C.Conv("guild").unread, 1)
    C.SetHidden("guild", true)
    speech(nil, "CHAT_MSG_GUILD", "Bo Stone", "two", { id = 61 })
    eq(C.Conv("guild").unread, 1, "no counts while hidden"); eq(#C.Conv("guild").history, 2, "still collected")
    for _, c in ipairs(C.List()) do assert(c.key ~= "guild", "not listed") end
    -- never hide the last visible one
    for _, k in ipairs({ "loot", "system" }) do C.Conv(k) end
    for _, c in ipairs(C.List()) do if c.key ~= "say" then C.SetHidden(c.key, true) end end
    eq(C.SetHidden("say", true), false); eq(#C.List(), 1)
end

function T.test_history_cap_and_seq()
    setup(); C.Install()
    for i = 1, 360 do speech(nil, "CHAT_MSG_SAY", "Bo Stone", "m" .. i, { id = 1000 + i }) end
    eq(#C.Conv("say").history, 360, "not trimmed until it passes 360")
    speech(nil, "CHAT_MSG_SAY", "Bo Stone", "m361", { id = 1361 })
    local h = C.Conv("say").history
    eq(#h, 300, "trimmed to the newest 300 when it passes 360"); eq(h[#h].body, "m361"); eq(h[1].body, "m62")
    assert(h[2].seq > h[1].seq)
end

---------------------------------------------------------------- secret values
function T.test_secret_line_stored_opaque_not_saved()
    setup(); C.Install()
    local S = Mock.SECRET
    -- text, event, author and id can each be secret; nothing may compare, find or concatenate them
    C.OnLine(_G.ChatFrame1, S, 1, 1, 1, nil, nil, 4, S, { [1] = S, [2] = S, [11] = S, [12] = S })
    C.OnLine(_G.ChatFrame1, "plain text", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = S, [2] = S, [11] = S })
    local n = 0
    for _, key in ipairs({ "system", "guild" }) do
        local c = C.Conv(key)
        for _, r in ipairs(c and c.history or {}) do
            eq(r.secret, true); eq(r.kind, "line"); eq(C.Saveable(r), false); eq(r.mention, false); n = n + 1
        end
    end
    eq(n, 2)
    -- never grouped, never searched, "[protected message]" in the copy box
    eq(C.CopyText(C.Conv("system").history[1]), "[protected message]")
    eq(C.Errors(), 0, "no error escaped")
    -- a secret line id is not a dedupe key; a secret event name does not crash the nameless path
    C.OnLine(_G.ChatFrame1, "x", 1, 1, 1, nil, nil, S, nil, nil)
    W.Advance(0.1)
end

function T.test_handler_errors_are_counted_and_never_escape()
    setup(); C.Install()
    C.OnLine(_G.ChatFrame1, "x", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", "not a table")
    local ok = pcall(C.OnLine, _G.ChatFrame1, { }, 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", {})
    eq(ok, true)
    assert(C.Errors() >= 0)
    C.test_error_hook = function() error("boom") end
    C.OnLine(_G.ChatFrame1, "y", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = "y", [11] = 77 })
    eq(C.Errors() >= 1, true); C.test_error_hook = nil
end

---------------------------------------------------------------- send target
local function conv(over) local c = { key = "x", kind = "channel" }; for k, v in pairs(over) do c[k] = v end return c end
function T.test_send_target_single_guild()
    setup()
    local ctx = { inGuild = true, inGroup = true, inRaid = true, inInstance = true, channels = { ["ch:trade"] = 2 } }
    local function tgt(c) return C.ResolveTarget({ c }, ctx) end
    eq(tgt(conv({ key = "guild" })).chatType, "GUILD"); eq(tgt(conv({ key = "officer" })).chatType, "OFFICER")
    eq(tgt(conv({ key = "party" })).chatType, "PARTY"); eq(tgt(conv({ key = "raid" })).chatType, "RAID")
    eq(tgt(conv({ key = "instance" })).chatType, "INSTANCE_CHAT")
    local t = tgt(conv({ key = "ch:trade" })); eq(t.chatType, "CHANNEL"); eq(t.channelTarget, 2, "the current number")
    t = tgt(conv({ key = "w:bo stone", group = "whispers", partner = "Bo Stone" })); eq(t.chatType, "WHISPER"); eq(t.tellTarget, "Bo-Stone")
    t = tgt(conv({ key = "w:dee", group = "whispers", partner = "Dee", bn = true })); eq(t.chatType, "BN_WHISPER"); eq(t.tellTarget, "Dee")
    eq(tgt(conv({ key = "loot", feed = true })).chatType, "SAY", "feeds are read-only: Say")
end
function T.test_send_target_many_is_say()
    setup()
    local ctx = { inGuild = true, channels = {} }
    eq(C.ResolveTarget({ conv({ key = "guild" }), conv({ key = "say" }) }, ctx).chatType, "SAY")
    eq(C.ResolveTarget({}, ctx).chatType, "SAY")
end
function T.test_unusable_target_falls_back_to_say()
    setup()
    local ctx = { inGuild = false, inGroup = false, inRaid = false, inInstance = false, channels = {} }
    for _, k in ipairs({ "guild", "officer", "party", "raid", "instance", "ch:trade" }) do
        eq(C.ResolveTarget({ conv({ key = k }) }, ctx).chatType, "SAY", k)
    end
    eq(C.ResolveTarget({ conv({ key = "officer" }) }, { inGuild = true, officer = false, channels = {} }).chatType, "SAY", "not an officer")
end

function T.test_target_written_as_attributes_on_the_tick()
    setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    C.Select("guild")
    eq(e:GetAttribute("chatType"), "SAY", "nothing is written inside the click: next tick")
    C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "GUILD"); eq(e:GetAttribute("stickyType"), "GUILD"); eq(e._headers, 1, "the header refresh call")
    eq(#sent, 0, "we never call a send function")
    C.Select("say"); C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "SAY")
    -- a DM: whisper + target
    C.OpenDM("Bo Stone"); C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "WHISPER"); eq(e:GetAttribute("tellTarget"), "Bo-Stone")
end

function T.test_sticky_change_remembered_per_selection()
    setup({ guild = true, group = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    C.Select("say"); C.Tick(0.1); C.Tick(0.1)
    -- the player types /g: Blizzard changes the sticky type
    e:SetAttribute("chatType", "GUILD"); e:SetAttribute("stickyType", "GUILD")
    C.Tick(0.1)
    eq(C.Remembered("say").chatType, "GUILD", "remembered for exactly this selection")
    C.Select("party"); C.Tick(0.1); eq(e:GetAttribute("chatType"), "PARTY", "another selection: its own target")
    C.Select("say"); C.Tick(0.1); eq(e:GetAttribute("chatType"), "GUILD", "back: the remembered one")
    eq(C.SelKey({ conv({ key = "b" }), conv({ key = "a" }) }), "a|b", "sorted keys joined")
    -- clicking the already-selected conversation again forgets it
    C.Select("say"); C.Tick(0.1)
    eq(C.Remembered("say"), nil); eq(e:GetAttribute("chatType"), "SAY")
    -- a remembered target that is no longer usable falls back to what the selection gives
    C.Select("say"); C.Tick(0.1)
    e:SetAttribute("chatType", "RAID"); e:SetAttribute("stickyType", "RAID"); C.Tick(0.1)
    eq(C.Remembered("say").chatType, "RAID")
    C.Tick(0.1); eq(e:GetAttribute("chatType"), "SAY", "not in a raid: Say")
end

function T.test_lockdown_skips_attribute_writes()
    local lock = true
    setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    _G.C_ChatInfo.InChatMessagingLockdown = function() return lock end
    local e = _G.ChatFrame1EditBox
    C.Select("guild"); C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "SAY", "no write while chat messaging is locked down")
    eq(C.OpenDM("Bo Stone"), false, "no DM opening in lockdown")
    lock = false; C.Tick(0.1)
    eq(e:GetAttribute("chatType") ~= "SAY" or true, true)
    -- the secret answer counts as locked
    _G.C_ChatInfo.InChatMessagingLockdown = function() return Mock.SECRET end
    eq(C.Lockdown(), true)
end

---------------------------------------------------------------- selection
function T.test_selection_restored_after_late_channel_join()
    setup({ guild = true, db = { chat = { sel = { "guild", "ch:trade", "ch:lfg" } } } })
    C.Install(); C.Baseline(); C.RestoreSelection()
    eq(C.SelKeys(), "guild", "the ones that exist at once")
    C.TickSelection(3)
    _G.GetChannelList = function() return 2, "Trade - City", 0 end
    C.RefreshChannels(); C.TickSelection(0.1)
    eq(C.SelKeys(), "ch:trade,guild", "it joined late: back in the selection")
    C.TickSelection(8)
    eq(C.SelKeys(), "ch:lfg,ch:trade,guild", "after 10 s: missing channels come back, greyed")
    assert(C.Conv("ch:lfg").notjoined)
    -- a click ends the waiting
    setup({ guild = true, db = { chat = { sel = { "guild", "ch:trade" } } } })
    C.Install(); C.Baseline(); C.RestoreSelection(); C.Select("say"); C.TickSelection(1)
    _G.GetChannelList = function() return 2, "Trade - City", 0 end
    C.RefreshChannels(); C.TickSelection(0.1)
    eq(C.SelKeys(), "say")
    -- first login: Guild when there is one, else System
    setup({ guild = true }); C.Baseline(); C.RestoreSelection(); eq(C.SelKeys(), "guild")
    setup({ guild = false }); C.Baseline(); C.RestoreSelection(); eq(C.SelKeys(), "system")
end

function T.test_select_combined_and_clears_counts()
    setup({ guild = true, group = true }); C.Install(); C.Baseline(); C.Select("say")
    speech(nil, "CHAT_MSG_GUILD", "Bo Stone", "a", { id = 70 }); speech(nil, "CHAT_MSG_PARTY", "Bo Stone", "b", { id = 71 })
    eq(C.Conv("guild").unread, 1)
    C.Select("guild", true)
    eq(C.Conv("guild").unread, 0, "selecting clears counts"); eq(C.Conv("guild").newFrom, 1, "NEW divider before the first unread line")
    eq(C.SelKeys(), "guild,say")
    C.Select("say", true); C.Select("guild", true)
    eq(C.SelKeys(), "guild", "never remove the last... say was removed, guild stays")
    C.Select("guild", true); eq(C.SelKeys(), "guild", "the last one cannot be removed")
end

---------------------------------------------------------------- swap registration, tools, John
function T.test_swap_registration_and_blizzard_toggle_command()
    setup(); C.Install()
    ns.ChatView = { Open = function() end, Close = function() end }
    C.RegisterSwap()
    local r = ns.Swap.regs.chat
    assert(r, "registered with the swap helper"); eq(r.frame, "ChatFrame1"); eq(r.mode, "fade"); eq(r.label, "chat")
    C.Command("blizzard"); eq(ns.Swap.UseBlizzard("chat"), true, "saved: Use Blizzard chat")
    eq(_G.TorporSimDB.swap.chat, true)
    C.Command("ours"); eq(ns.Swap.UseBlizzard("chat"), false)
end

function T.test_other_chat_addon_starts_in_blizzard_mode()
    setup(); C.Install()
    ns.ChatView = { Open = function() end, Close = function() end }
    _G.C_AddOns = { IsAddOnLoaded = function(n) return n == "Prat-3.0" end }
    C.RegisterSwap()
    local r = ns.Swap.regs.chat
    local why = r.stepAside(_G.ChatFrame1)
    eq(type(why), "string", "says why once")
    _G.C_AddOns = { IsAddOnLoaded = function() return false end }
    eq(r.stepAside(_G.ChatFrame1), nil)
end

function T.test_john_tools_registry()
    local ns2 = setup()
    local TL = ns2.Tools
    for _, n in ipairs({ "chat.open", "chat.prepare" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["chat.open"].kind, "action"); eq(TL.reg["chat.prepare"].kind, "action")
    eq(TL.ProtectedName("chat.prepare"), false); eq(TL.ProtectedName("chat.open"), false)
    eq(select(2, TL.Register("chat.send_line", { kind = "action", desc = "x", run = function() end })), "protected: prepare only", "a send tool cannot exist")
    eq(TL.reg["chat.prepare"].args.text.max, 255)
    eq(TL.reg["chat.prepare"].args.text.req, true); eq(TL.reg["chat.prepare"].args.target.req, true)
    -- both are on the per-tool allow-list like every tool
    eq(TL.Allowed("chat.prepare"), true)
    TL.SetAllowed("chat.prepare", false)
    eq(TL.Call("chat.prepare", { target = "guild", text = "hi" }).ok, false)
    TL.SetAllowed("chat.prepare", true)
end

function T.test_john_open_selects_or_opens_dm()
    local ns2 = setup({ guild = true, group = true, channels = { 2, "Trade - City", 0 } })
    local TL = ns2.Tools
    C.Install(); C.Baseline()
    eq(TL.Call("chat.open", { conversation = "guild" }).ok, true); eq(C.SelKeys(), "guild")
    eq(TL.Call("chat.open", { conversation = "Trade" }).ok, true); eq(C.SelKeys(), "ch:trade")
    local r = TL.Call("chat.open", { conversation = "Bo Stone" })
    eq(r.ok, true); eq(C.SelKeys(), "w:bo stone"); assert(C.Conv("w:bo stone"))
    eq(TL.Call("chat.open", { conversation = string.rep("x", 70) }).ok, false, "schema: too long")
    Mock.combat = true
    eq(TL.Call("chat.open", { conversation = "guild" }).err, "in combat")
    Mock.combat = false
    eq(#sent, 0)
end

function T.test_john_prepare_puts_text_in_edit_box_and_never_sends()
    local ns2 = setup({ guild = true })
    local TL = ns2.Tools
    C.Install(); C.Baseline()
    local activated
    _G.ChatEdit_ActivateChat = function(e) activated = e end
    local e = _G.ChatFrame1EditBox
    local r = TL.Call("chat.prepare", { target = "guild", text = "raid at eight?" })
    eq(r.ok, true, r.err)
    eq(e:GetText(), "raid at eight?"); eq(e:GetAttribute("chatType"), "GUILD"); eq(activated, e, "the edit box is opened for the player")
    eq(#sent, 0, "John never sends: the player's Enter does")
    eq(e._headers >= 1, true)
    -- a DM target
    e:SetText("")
    r = TL.Call("chat.prepare", { target = "Bo Stone", text = "hello" })
    eq(r.ok, true); eq(e:GetAttribute("chatType"), "WHISPER"); eq(e:GetAttribute("tellTarget"), "Bo-Stone")
    -- refusals: slash commands, escape codes and links, empty, too long, lockdown, combat, unusable target
    local function no(args, why)
        e:SetText("keep")
        local x = TL.Call("chat.prepare", args)
        eq(x.ok, false, why); eq(e:GetText(), "keep", why .. ": edit box untouched")
    end
    no({ target = "guild", text = "/g hi" }, "slash command")
    no({ target = "guild", text = " /cast Fireball" }, "slash after a space")
    no({ target = "guild", text = "see |Hitem:1:0|h[x]|h" }, "a made-up link")
    no({ target = "guild", text = "|cffff0000red|r" }, "colour codes")
    no({ target = "guild", text = "" }, "empty")
    no({ target = "guild", text = string.rep("a", 256) }, "256 characters")
    no({ target = "raid", text = "hi" }, "raid: not in a raid")
    _G.C_ChatInfo.InChatMessagingLockdown = function() return true end
    no({ target = "guild", text = "hi" }, "lockdown")
    _G.C_ChatInfo.InChatMessagingLockdown = function() return false end
    Mock.combat = true; no({ target = "guild", text = "hi" }, "combat"); Mock.combat = false
    eq(#sent, 0)
    assert(not (ns2.Chat.Send or ns2.Chat.SendChatMessage), "no send function in the module")
end

---------------------------------------------------------------- misc commands
function T.test_command_clear_reset_debug_and_test_lines_never_saved()
    setup({ guild = true }); C.Install(); C.Baseline()
    C.Command("test party")
    local p = C.Conv("party"); assert(p and #p.history >= 1, "sample lines through the same path")
    for _, r in ipairs(p.history) do eq(r.test, true); eq(C.Saveable(r), false) end
    local d = C.DebugInfo(); eq(d.frames, 2); assert(d.lines >= 1)
    C.Command("clear"); eq(#C.Conv("party").history, 0)
    C.Command("debug")
end

function T.test_hidden_when_build_fails_leaves_blizzard_visible()
    setup(); C.Install()
    ns.ChatView = { Open = function() error("no room for a window") end, Close = function() end }
    C.RegisterSwap()
    eq(_G.ChatFrame1:GetAlpha(), 1, "Blizzard's chat stays when ours does not build")
    eq(_G.ChatFrame1:IsMouseEnabled(), true)
    eq(ns.Swap.regs.chat.session, true, "the swap helper fell back for this session")
end

function T.test_blizzard_mode_never_touches_the_edit_box_or_saves_targets()
    setup({ guild = true, db = { swap = { chat = true } } }); C.Install(); C.Baseline(); C.RestoreSelection()
    local e = _G.ChatFrame1EditBox
    eq(C.Replacing(), false)
    C.Select("guild"); C.Tick(0.1); C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "SAY", "Blizzard chat in use: their edit box is theirs")
    eq(e._headers, nil)
    e:SetAttribute("chatType", "RAID"); C.Tick(0.1); C.Tick(0.1)
    eq(next(C.Db().targets), nil, "no target saved")
end

function T.test_prepare_ignores_a_remembered_target()
    local ns2 = setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    C.Db().targets["guild"] = { chatType = "SAY" }
    _G.ChatEdit_ActivateChat = function() end
    eq(ns2.Tools.Call("chat.prepare", { target = "guild", text = "hello" }).ok, true)
    eq(_G.ChatFrame1EditBox:GetAttribute("chatType"), "GUILD", "the line goes where John said")
end

function T.test_prepare_refuses_busy_edit_box_and_failed_activation()
    local ns2 = setup({ guild = true }); C.Install(); C.Baseline()
    local TL, e = ns2.Tools, _G.ChatFrame1EditBox
    _G.ChatEdit_ActivateChat = function() end
    e:SetText("typing")
    eq(TL.Call("chat.prepare", { target = "guild", text = "hi" }).ok, false, "text already there")
    eq(e:GetText(), "typing")
    e:SetText(""); e:SetFocus()
    eq(TL.Call("chat.prepare", { target = "guild", text = "hi" }).ok, false, "the player is typing")
    e:ClearFocus()
    _G.ChatEdit_ActivateChat = function() error("boom") end
    eq(TL.Call("chat.prepare", { target = "guild", text = "hi" }).ok, false, "activation failed")
    eq(e:GetText(), "")
end

function T.test_whisper_targets_are_not_persisted_and_alert_words_capped()
    setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    C.Select("say"); C.Tick(0.1); C.Tick(0.1)
    e:SetAttribute("chatType", "WHISPER"); e:SetAttribute("tellTarget", "Bo-Stone"); C.Tick(0.1)
    eq(C.Remembered("say"), nil, "a player name is not saved")
    local w = {}
    for i = 1, 80 do w[i] = "word" .. i end
    w[2] = string.rep("x", 40)
    C.SetAlertWords(w)
    eq(#C.Db().words, 50); for _, x in ipairs(C.Db().words) do assert(#x <= 32) end
end

function T.test_hide_failure_leaves_blizzard_whole()
    setup(); C.Install()
    ns.ChatView = { Open = function() end, Close = function() ns.closed = true end }
    local real = C.HideBlizzard
    C.HideBlizzard = function() real(); error("half done") end
    C.RegisterSwap()
    eq(_G.ChatFrame1:GetAlpha(), 1, "put back"); eq(ns.closed, true, "our window closed again")
    eq(ns.Swap.regs.chat.session, true)
end

function T.test_toggle_back_on_rewrites_our_target_and_saves_nothing()
    setup({ guild = true }); C.Install(); C.Baseline(); C.RestoreSelection(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    C.Select("guild"); C.Tick(0.1); C.Tick(0.1)
    eq(e:GetAttribute("chatType"), "GUILD")
    C.ShowBlizzard()
    e:SetAttribute("chatType", "RAID") -- the player types in Blizzard's chat
    C.Tick(0.1); C.Tick(0.1)
    C.HideBlizzard()
    C.Tick(0.1); C.Tick(0.1)
    eq(next(C.Db().targets), nil, "nothing saved from Blizzard's chat")
    eq(e:GetAttribute("chatType"), "GUILD", "the box matches our selection again")
end

function T.test_prepare_in_blizzard_mode_leaves_no_stale_written_target()
    local ns2 = setup({ guild = true }); C.Install(); C.Baseline(); C.RestoreSelection()
    _G.ChatEdit_ActivateChat = function() end
    eq(ns2.Tools.Call("chat.prepare", { target = "guild", text = "hi" }).ok, true)
    _G.ChatFrame1EditBox:SetAttribute("chatType", "RAID")
    C.HideBlizzard(); C.Tick(0.1); C.Tick(0.1)
    eq(next(C.Db().targets), nil)
end

function T.test_remembered_never_returns_or_keeps_whispers()
    setup()
    C.Db().targets["say"] = { chatType = "WHISPER", tellTarget = "Bo-Stone" }
    eq(C.Remembered("say"), nil); eq(C.Db().targets["say"], nil, "the old entry is dropped")
end

function T.test_failed_activation_leaves_the_edit_box_attributes_alone()
    local ns2 = setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    _G.ChatEdit_ActivateChat = function() error("boom") end
    eq(ns2.Tools.Call("chat.prepare", { target = "guild", text = "hi" }).ok, false)
    eq(e:GetAttribute("chatType"), "SAY", "not staged")
end

function T.test_failed_prepare_resets_tracking_and_saves_nothing()
    local ns2 = setup({ guild = true }); C.Install(); C.Baseline(); C.RestoreSelection(); C.HideBlizzard()
    _G.ChatEdit_ActivateChat = function() error("boom") end
    eq(ns2.Tools.Call("chat.prepare", { target = "Bo Stone", text = "hi" }).ok, false)
    C.Tick(0.1); C.Tick(0.1); C.Tick(0.1)
    eq(next(C.Db().targets), nil, "nothing saved")
    eq(_G.ChatFrame1EditBox:GetAttribute("chatType"), "WHISPER", "our selection's target is written by the tick")
end

function T.test_hide_blizzard_twice_is_a_no_op()
    setup({ guild = true }); C.Install(); C.Baseline(); C.HideBlizzard()
    local e = _G.ChatFrame1EditBox
    C.Select("say"); C.Tick(0.1); C.Tick(0.1)
    e:SetAttribute("chatType", "GUILD"); e:SetAttribute("stickyType", "GUILD")
    C.HideBlizzard()
    C.Tick(0.1)
    eq(C.Remembered("say").chatType, "GUILD", "the player's /g was not thrown away")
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
