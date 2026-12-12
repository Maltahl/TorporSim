-- ChatHistory.lua (F418): the per-character archive (blocks packed at logout, trimmed), Up/Down recall, scroll-back (load older),
-- search (from:/in:/has:link/date filters, lazy, 500 lines per frame), copy box text, John's chat.search (counts only).
-- Pure parts run on plain records; the window parts run on the widget layer (wow_frames.lua).
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, ns, C, V, H, printed
local pristine = {}
for k, v in pairs(_G) do pristine[k] = v end -- every test puts the client's globals back, so the files after this one see what they always saw
local NOW = 1796904000
local DAY = 86400

local function link(name) return "|Hplayer:" .. name .. ":123:GUILD|h[" .. name .. "]|h" end

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    _G.TorporSimCharDB = opts.charDb
    W = dofile(here .. "/wow_frames.lua").install()
    printed = {}
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    _G.time = function(t) if t then return os.time(t) end return NOW end
    _G.GetCVar = function() return nil end
    _G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
    _G.CLASS_ICON_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 } }
    _G.NUM_CHAT_WINDOWS = 2
    _G.COMBAT_LOG = "Combat Log"
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInGuild = function() return true end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.IsAltKeyDown = function() return opts.alt and true or false end
    _G.GetChannelList = function() return unpack(opts.channels or {}) end
    _G.UnitNameUnmodified = function() return "Maltahl", "Vale" end
    _G.hooksecurefunc = function() end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return opts.lockdown and true or false end }
    _G.C_AddOns = { IsAddOnLoaded = function() return false end }
    _G.GetChatWindowInfo = function(i) return i == 2 and "Combat Log" or "General", 14, 1, 1, 1, 1, 1, i end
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
    ns = Mock.load("Json", "Settings", "Swap", "Tools", "GuildChat", "Chat", "ChatView", "ChatHistory")
    C, V, H = ns.Chat, ns.ChatView, ns.ChatHistory
    C.Reset()
    return ns
end

local function rec(o)
    local r = { time = NOW, kind = "speech", author = "Bo Stone", body = "hi", text = "hi", mine = false, mention = false, old = false,
        class = "WARRIOR", event = "PARTY" }
    for k, v in pairs(o or {}) do r[k] = v end
    return r
end
local function nlines(s) local n = 0; for _ in (s .. "\n"):gmatch("(.-)\n") do n = n + 1 end; return s == "" and 0 or n end
local function countBlocks(cs) local n = 0; for _, b in ipairs(cs.blocks) do n = n + nlines(b) end; return n end
local function line(t, body, author) return H.Line(rec({ time = t, body = body or ("line " .. t), text = body or ("line " .. t), author = author or "Bo Stone" })) end
-- n lines, times t0 .. t0 + n - 1
local function lines(n, t0, prefix) local out = {}; for i = 1, n do out[i] = line(t0 + i - 1, (prefix or "msg ") .. i) end; return out end
local function convStore(key) local s = H.Store(); s.convs[key] = s.convs[key] or { blocks = {}, loose = {} }; return s.convs[key] end

---------------------------------------------------------------- the line format
function T.test_line_roundtrip_and_tabs_become_spaces()
    setup()
    local r = rec({ time = NOW - 5, mine = true, mention = true, level = 60, target = "Bo-Realm:12:PARTY", ltype = "player", colour = { 1, 0.5, 0 },
        body = "tab\there\nnewline", text = "tab\there\nnewline" })
    local s = H.Line(r)
    assert(not s:find("\n"), "no newline in a line")
    local _, tabs = s:gsub("\t", "")
    eq(tabs, 9, "ten tab-separated fields")
    local d = H.Decode(s, "party")
    eq(d.body, "tab here newline"); eq(d.time, NOW - 5); eq(d.kind, "speech"); eq(d.mine, true); eq(d.mention, true); eq(d.class, "WARRIOR")
    eq(d.author, "Bo Stone"); eq(d.level, 60); eq(d.ltype, "player"); eq(d.target, "Bo-Realm:12:PARTY"); eq(d.event, "PARTY")
    eq(d.old, true); eq(d.conv, "party"); eq(d.colour[1], 1); eq(math.floor(d.colour[2] * 100 + 0.5), 50)
end

---------------------------------------------------------------- packing
function T.test_pack_blocks_of_200_lines()
    setup()
    local cs = convStore("party")
    cs.loose = lines(450, NOW - 1000)
    local res = H.Pack(NOW)
    eq(#cs.blocks, 3); eq(nlines(cs.blocks[1]), 200); eq(nlines(cs.blocks[2]), 200); eq(nlines(cs.blocks[3]), 50); eq(#cs.loose, 0)
    eq(res.failed, 0)
end

function T.test_pack_tops_up_last_block()
    setup()
    local cs = convStore("party")
    cs.blocks = { table.concat(lines(200, NOW - 5000), "\n"), table.concat(lines(150, NOW - 4000), "\n") }
    cs.loose = lines(100, NOW - 1000)
    H.Pack(NOW)
    eq(#cs.blocks, 3); eq(nlines(cs.blocks[2]), 200, "the part-filled block was topped up"); eq(nlines(cs.blocks[3]), 50)
    eq(countBlocks(cs), 450); eq(#cs.loose, 0)
end

function T.test_pack_keeps_loose_lines_on_count_mismatch()
    setup()
    local good, bad, broken = convStore("party"), convStore("raid"), convStore("say")
    good.loose = lines(10, NOW - 100)
    -- a loose entry that holds a newline would split into two lines when joined: the count no longer matches
    bad.blocks = { table.concat(lines(5, NOW - 900), "\n") }
    bad.loose = { line(NOW - 50, "a"), "x\ny", line(NOW - 40, "b") }
    broken.loose = { line(NOW - 30, "c"), {} } -- not even a string: the join raises
    local res = H.Pack(NOW)
    eq(#bad.loose, 3, "loose lines stay"); eq(#bad.blocks, 1); eq(nlines(bad.blocks[1]), 5, "old blocks untouched")
    eq(#broken.loose, 2); eq(#broken.blocks, 0)
    eq(#good.loose, 0, "one bad conversation does not stop the others"); eq(countBlocks(good), 10)
    eq(res.failed, 2)
    -- the next pack with a fixed list works
    bad.loose = { line(NOW - 50, "a") }
    H.Pack(NOW)
    eq(#bad.loose, 0); eq(countBlocks(bad), 6)
end

function T.test_trim_30_days_and_20000_lines()
    setup()
    local a = convStore("party")
    a.loose = lines(100, NOW - 40 * DAY) -- older than 30 days
    for i = 1, 4800 do a.loose[#a.loose + 1] = line(NOW - 3600 + i, "p" .. i) end
    local total = 0
    for _, k in ipairs({ "raid", "say", "instance", "ch:trade" }) do -- 5 conversations x 4,800 = 24,000 recent lines, each under the per-conversation cap
        local c = convStore(k)
        for i = 1, 4800 do c.loose[#c.loose + 1] = line(NOW - 3600 + i, k .. i) end
    end
    H.Pack(NOW)
    for _, k in ipairs({ "party", "raid", "say", "instance", "ch:trade" }) do total = total + H.Count(k) end
    eq(total, 20000, "capped at 20,000 lines")
    local info = H.Info()
    eq(info.lines, 20000)
    assert(info.oldest >= NOW - 30 * DAY, "nothing older than 30 days is kept")
    -- the newest lines survive in both
    local last = H.Decode(H.Newest("party", 1)[1], "party")
    eq(last.body, "p4800")
    -- only the 30-day rule
    setup()
    local c = convStore("party")
    c.loose = lines(10, NOW - 31 * DAY)
    for _, l in ipairs(lines(5, NOW - 29 * DAY)) do c.loose[#c.loose + 1] = l end
    H.Pack(NOW)
    eq(H.Count("party"), 5)
end

function T.test_secret_and_test_lines_not_saved()
    setup(); C.Install()
    local S = Mock.SECRET
    C.OnLine(_G.ChatFrame1, S, 1, 1, 1, nil, nil, 4, S, { [1] = S, [2] = S, [11] = S, [12] = S })
    C.Test("party")
    C.Test("whisper")
    eq(H.Count("system"), 0); eq(H.Count("party"), 0); eq(H.Count("w:testy"), 0)
    eq(H.Record(C.Ensure("party", {}), rec({ secret = true })), false)
    eq(H.Record(C.Ensure("party", {}), rec({ test = true })), false)
    eq(H.Record(C.Ensure("party", {}), rec({ old = true })), false, "lines loaded back are not saved twice")
    -- a real line is saved
    C.OnLine(_G.ChatFrame1, link("Bo") .. ": hello there", 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = "hello there", [2] = "Bo", [11] = 0 })
    eq(H.Count("party"), 1)
    for _, cs in pairs(H.Store().convs) do
        for _, l in ipairs(cs.loose) do assert(not l:find("secret"), "no secret marker") end
    end
end

function T.test_guild_and_officer_read_from_guildchat_never_stored_twice()
    setup({ db = { guildChat = { { t = NOW - 200, n = "Bo", m = "hello guild", c = "g" }, { t = NOW - 100, n = "Cy", m = "officer words", c = "o" } } } })
    C.Install()
    C.OnLine(_G.ChatFrame1, link("Bo") .. ": new guild line", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = "new guild line", [2] = "Bo", [11] = 0 })
    eq(H.Count("guild"), 0, "guild lines are not archived here"); eq(H.Store().convs.guild, nil)
    local g = C.Ensure("guild", {})
    eq(g.history[1].body, "hello guild"); eq(g.history[1].old, true); eq(g.history[1].kind, "speech"); eq(g.history[1].author, "Bo")
    eq(C.Ensure("officer", {}).history[1].body, "officer words")
    eq(#g.history, 2, "the old line plus the new one")
    eq(g.history[2].body ~= nil, true)
    H.Pack(NOW); eq(H.Store().convs.guild, nil)
end

---------------------------------------------------------------- load back and scroll-back
function T.test_conversation_creation_loads_newest_300()
    setup()
    local cs = convStore("party")
    cs.blocks = { table.concat(lines(200, NOW - 2000), "\n"), table.concat(lines(200, NOW - 1800), "\n"), table.concat(lines(50, NOW - 1600), "\n") }
    local c = C.Ensure("party", {})
    eq(#c.history, 300)
    eq(c.history[300].body, "msg 50"); eq(c.history[300].old, true)
    eq(c.history[1].time <= c.history[300].time, true)
    eq(c.unread, 0, "old lines never count")
    eq(H.HasOlder(c), true)
    eq(H.LoadOlder(c), 150); eq(#c.history, 450); eq(H.HasOlder(c), false)
    eq(c.history[1].time <= c.history[2].time, true)
    eq(H.LoadOlder(c), 0)
end

function T.test_load_older_pulls_300_at_a_time()
    setup()
    local cs = convStore("raid")
    local blocks = {}
    for b = 1, 4 do blocks[b] = table.concat(lines(200, NOW - 10000 + b * 1000), "\n") end
    cs.blocks = blocks -- 800 lines
    local c = C.Ensure("raid", {})
    eq(#c.history, 300)
    eq(H.LoadOlder(c), 300); eq(#c.history, 600)
    eq(H.LoadOlder(c), 200); eq(#c.history, 800); eq(H.HasOlder(c), false)
    eq(c.extra, 800, "the view keeps every line it loaded back, the first 300 too")
end

function T.test_live_lines_never_trim_loaded_back_lines()
    setup()
    local cs = convStore("raid")
    cs.blocks = { table.concat(lines(200, NOW - 10000), "\n"), table.concat(lines(200, NOW - 9000), "\n") } -- 400 saved
    local c = C.Ensure("raid", {})
    eq(#c.history, 300)
    for i = 1, 100 do C.Add(c, { text = "live " .. i, time = NOW, kind = "msg" }) end
    local old = 0
    for _, r in ipairs(c.history) do if r.old then old = old + 1 end end
    eq(old, 300, "the 300 loaded-back lines are still there after 100 live lines")
    eq(H.LoadOlder(c), 100)
    eq(#c.history, 500)
end

function T.test_old_long_channel_names_merge_by_time()
    setup()
    convStore("ch:trade - city").blocks = { table.concat({ line(100, "a"), line(300, "c") }, "\n") }
    convStore("ch:trade").blocks = { table.concat({ line(200, "b"), line(400, "d") }, "\n") }
    local c = C.Ensure("ch:trade", {})
    eq(#c.history, 4)
    eq(c.history[1].body .. c.history[2].body .. c.history[3].body .. c.history[4].body, "abcd")
end

---------------------------------------------------------------- open DMs, selection, targets
function T.test_restore_dms_selection_and_targets_at_login()
    setup({ charDb = { chatHistory = { convs = {}, recall = {}, state = {
        sel = { "w:bo" },
        dms = { ["w:bo"] = { label = "Bo", partner = "Bo", tell = "Bo-Realm", tag = "BO", closed = false },
            ["w:cy"] = { label = "Cy", partner = "Cy", tell = "Cy", tag = "CY", closed = true } },
        targets = { guild = { chatType = "GUILD" } } } } } })
    H.Restore()
    assert(C.Conv("w:bo"), "an open DM is back"); eq(C.Conv("w:bo").tell, "Bo-Realm"); eq(C.Conv("w:cy"), nil, "a closed DM stays closed")
    eq(C.Db().sel[1], "w:bo"); eq(C.Db().targets.guild.chatType, "GUILD")
    C.RestoreSelection()
    eq(C.SelKeys(), "w:bo")
    -- save back: selection, DMs with their closed flag, targets
    C.CloseDM("w:bo")
    H.SaveState()
    local st = H.Store().state
    eq(st.dms["w:bo"].closed, true); eq(st.sel[1], "w:bo")
end

function T.test_clear_history_wipes_the_archive_only_for_this_character()
    setup()
    convStore("party").blocks = { table.concat(lines(10, NOW - 100), "\n") }
    convStore("raid").loose = lines(3, NOW - 50)
    H.Clear()
    eq(H.Count("party"), 0); eq(H.Count("raid"), 0); eq(H.Info().lines, 0)
    -- the two-click confirm: the first call only arms
    convStore("party").loose = lines(3, NOW - 50)
    eq(H.ClearConfirm(), false); eq(H.Count("party"), 3)
    eq(H.ClearConfirm(), true); eq(H.Count("party"), 0)
end

---------------------------------------------------------------- recall
local function box() return _G.ChatFrame1EditBox end
local function press(e, key) W.Run(e, "OnKeyDown", key) end
local function say(text, chatType, extra)
    local e = box()
    e:SetAttribute("chatType", chatType or "SAY")
    for k, v in pairs(extra or {}) do e:SetAttribute(k, v) end
    e:SetText(text); press(e, "ENTER"); e:SetText("")
end

function T.test_recall_up_down_restores_draft_and_target()
    setup(); H.InstallEdit()
    say("first"); say("second", "WHISPER", { tellTarget = "Bo-Realm" }); say("third", "PARTY")
    local e = box()
    e:SetText("my draft"); e:SetAttribute("chatType", "SAY")
    press(e, "UP"); eq(e:GetText(), "third"); eq(e:GetAttribute("chatType"), "PARTY")
    press(e, "UP"); eq(e:GetText(), "second"); eq(e:GetAttribute("chatType"), "WHISPER"); eq(e:GetAttribute("tellTarget"), "Bo-Realm")
    press(e, "UP"); eq(e:GetText(), "first")
    press(e, "UP"); eq(e:GetText(), "first", "stops at the oldest")
    press(e, "DOWN"); eq(e:GetText(), "second")
    press(e, "DOWN"); press(e, "DOWN"); eq(e:GetText(), "my draft", "past the newest restores the draft")
    eq(e:GetCursorPosition(), #"my draft")
end

function T.test_recall_dedupes_and_keeps_50()
    setup(); H.InstallEdit()
    for i = 1, 60 do say("line " .. i) end
    eq(#H.Store().recall, 50); eq(H.Store().recall[50].text, "line 60"); eq(H.Store().recall[1].text, "line 11")
    say("line 20"); eq(#H.Store().recall, 50); eq(H.Store().recall[50].text, "line 20", "same text + target replaces the old entry")
    say("line 20", "PARTY"); eq(#H.Store().recall, 51 > 50 and 50 or 51, "a different target is its own entry")
    say("/dance"); eq(H.Store().recall[#H.Store().recall].ct, nil, "slash commands are remembered without a target")
end

function T.test_recall_skips_protected_command()
    setup(); H.InstallEdit()
    say("/cast Fireball"); say("/use 13"); say("/target Bo"); say("/click Foo"); say("/startattack"); say("/focus"); say("/petattack")
    say("/wm 1"); say("  /CAST [mod] X"); say("/dance"); say("hello")
    eq(#H.Store().recall, 2, "only the harmless ones are remembered")
    -- one injected into the saved list (older save, other source) is still skipped on recall
    table.insert(H.Store().recall, 1, { text = "/cast Smite" })
    local e = box(); e:SetText("")
    press(e, "UP"); eq(e:GetText(), "hello"); press(e, "UP"); eq(e:GetText(), "/dance"); press(e, "UP"); eq(e:GetText(), "/dance")
    -- Blizzard's own secure-command check is asked first when present
    _G.IsSecureCmd = function(c) return c == "/dance" end
    eq(H.IsProtected("/dance now"), true); eq(H.IsProtected("/zzz"), false)
    _G.IsSecureCmd = nil
    eq(H.IsProtected("/cast x"), true); eq(H.IsProtected("hello"), false); eq(H.IsProtected("/g hello"), false)
end

function T.test_recall_off_in_lockdown()
    local lock = false
    setup({ lockdown = false }); H.InstallEdit()
    say("hello")
    local e = box(); e:SetText("")
    _G.C_ChatInfo.InChatMessagingLockdown = function() return lock end
    lock = true
    press(e, "UP"); eq(e:GetText(), "", "nothing recalled in chat lockdown")
    local says = 0
    for _, p in ipairs(printed) do if p:find("Alt%+Up") then says = says + 1 end end
    eq(says, 1, "told once")
    press(e, "UP"); eq(e:GetText(), "")
    says = 0
    for _, p in ipairs(printed) do if p:find("Alt%+Up") then says = says + 1 end end
    eq(says, 1, "only once")
    -- a secret answer counts as locked
    _G.C_ChatInfo.InChatMessagingLockdown = function() return Mock.SECRET end
    press(e, "UP"); eq(e:GetText(), "")
    -- and nothing is remembered while locked either? Enter still remembers (a plain read of the box); a secret text is never kept
    lock = false; _G.C_ChatInfo.InChatMessagingLockdown = function() return false end
    press(e, "UP"); eq(e:GetText(), "hello")
    -- the setting turns it off
    V.SetOpt("recall", false)
    e:SetText(""); press(e, "UP"); eq(e:GetText(), "", "setting off")
end

function T.test_recall_channel_by_name_not_number()
    local chans = { 5, "Trade - City", false }
    setup({ channels = chans }); H.InstallEdit()
    say("WTS cloth", "CHANNEL", { channelTarget = 5 })
    eq(H.Store().recall[1].ch, "Trade - City"); eq(H.Store().recall[1].num, nil, "the number is never kept")
    -- the channel moves to number 7
    _G.GetChannelList = function() return 7, "Trade - City", false end
    local e = box(); e:SetText("")
    press(e, "UP")
    eq(e:GetText(), "WTS cloth"); eq(e:GetAttribute("chatType"), "CHANNEL"); eq(e:GetAttribute("channelTarget"), 7)
    -- not joined any more: the entry is not shown
    _G.GetChannelList = function() return end
    e:SetText(""); e:SetAttribute("chatType", "SAY")
    press(e, "DOWN"); press(e, "UP"); eq(e:GetText(), "", "a channel that is not joined is skipped")
end

function T.test_recall_does_nothing_with_alt_or_autocomplete_or_secret_text()
    setup({ alt = true }); H.InstallEdit()
    say("hello")
    local e = box(); e:SetText("")
    press(e, "UP"); eq(e:GetText(), "", "Alt held: Blizzard's own recall")
    _G.IsAltKeyDown = function() return false end
    _G.AutoCompleteBox = { IsShown = function() return true end }
    press(e, "UP"); eq(e:GetText(), "", "the name list is open: arrows pick names")
    _G.AutoCompleteBox = nil
    local real = e.GetText
    e.GetText = function() return Mock.SECRET end
    press(e, "ENTER"); eq(#H.Store().recall, 1, "secret text is never remembered")
    press(e, "UP"); eq(real(e), "", "and never recalled over")
    e.GetText = real
    e:SetText("")
    press(e, "UP"); eq(e:GetText(), "hello")
    _G.AutoCompleteBox = nil
end

---------------------------------------------------------------- search
local function seed()
    local s = convStore("party")
    s.blocks = { table.concat({
        H.Line(rec({ time = NOW - 500, author = "Bo Stone", body = "WTS |cff0070dd|Hitem:19019::::::::|h[Thunderfury]|h|r cheap zzquux", text = "x" })),
        H.Line(rec({ time = NOW - 400, author = "Cy Dune", body = "thunderfury anyone?", text = "x" })),
        H.Line(rec({ time = NOW - 300, author = "Bo Stone", body = "no match here", text = "x", mention = true })),
    }, "\n") }
    local r = convStore("ch:trade")
    r.loose = { H.Line(rec({ time = NOW - 200, author = "Dee Vale", body = "buying thunderfury", text = "x", event = "CHANNEL" })),
        H.Line(rec({ time = NOW - 100 * DAY, author = "Bo Stone", body = "ancient thunderfury", text = "x", event = "CHANNEL" })) }
end

function T.test_search_from_filter_and_links_as_labels()
    setup(); seed()
    local hits = H.Search("thunderfury from:bo after:2026-11-30", { scope = "all" })
    eq(#hits, 1, "Bo's linked line only")
    eq(hits[1].author, "Bo Stone")
    eq(#H.Search("thunderfury from:cy", { scope = "all" }), 1)
    eq(#H.Search("[thunderfury]", { scope = "all" }), 1, "the label as drawn, brackets and all")
    eq(#H.Search("hitem", { scope = "all" }), 0, "the link target is not searchable, only its label")
end

function T.test_search_words_filters_and_labels()
    setup(); seed()
    local function n(q, o) return #H.Search(q, o or { scope = "all" }) end
    eq(n("thunderfury"), 4, "link labels are searched, case-insensitive")
    eq(n("THUNDERFURY from:bo"), 2, "from: matches the author")
    eq(n("thunderfury from:bo after:2026-11-30"), 1, "the ancient line is dropped by a date")
    eq(n("Hitem"), 0, "link codes are not searchable")
    eq(n("19019"), 0)
    eq(n("cheap thunderfury"), 1, "all words must match")
    eq(n("thunderfury in:trade"), 2, "in: names a conversation")
    eq(n("in:party"), 3)
    eq(n("has:link"), 1)
    eq(n("mention"), 1)
    eq(n("thunderfury before:2026-12-01"), 1)
    eq(#H.Search("thunderfury", { scope = "all" }), 4)
    local hits = H.Search("has:link", { scope = "all" })
    eq(hits[1].conv, "party")
    local newestFirst = H.Search("thunderfury", { scope = "all" })
    eq(newestFirst[1].time >= newestFirst[2].time, true, "newest first")
    -- the selected conversations only
    C.Ensure("party", {}); C.Select("party")
    eq(n("thunderfury", { scope = "selected" }), 2)
end

function T.test_search_never_returns_secret()
    setup(); C.Install()
    local S = Mock.SECRET
    C.OnLine(_G.ChatFrame1, S, 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = S, [2] = S, [11] = S })
    C.OnLine(_G.ChatFrame1, link("Bo") .. ": plain hello", 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = "plain hello", [2] = "Bo", [11] = 0 })
    for _, q in ipairs({ "", "protected", "hello", "has:link", "from:bo" }) do
        for _, h in ipairs(H.Search(q, { scope = "all" })) do
            eq(h.secret, nil, "no secret hit for '" .. q .. "'")
            eq(type(h.body), "string"); assert(not tostring(h.body):find("protected"), "no protected text")
        end
    end
    eq(#H.Search("hello", { scope = "all" }), 1)
    eq(#H.Search("", { scope = "all" }), 1, "the secret line is not there to find")
end

function T.test_search_is_lazy_500_lines_per_frame_and_stops_at_200_hits()
    setup()
    local s = convStore("party"); local out = {}
    for i = 1, 1300 do out[i] = line(NOW - 5000 + i, i % 2 == 0 and "alpha beta" or "gamma") end
    s.blocks = {}
    for i = 1, #out, 200 do local part = {}; for j = i, math.min(#out, i + 199) do part[#part + 1] = out[j] end; s.blocks[#s.blocks + 1] = table.concat(part, "\n") end
    local job = H.SearchStart("nomatch", { scope = "all" })
    H.SearchStep(job); eq(job.scanned, 500); eq(job.done, false)
    H.SearchStep(job); eq(job.scanned, 1000); eq(job.done, false)
    H.SearchStep(job); eq(job.scanned, 1300); eq(job.done, true, "all read"); eq(#job.hits, 0)
    job = H.SearchStart("beta", { scope = "all" })
    H.SearchStep(job); eq(#job.hits, 200, "the hit cap is reached inside one frame"); eq(job.done, true); eq(job.capped, true)
    -- the frame loop drives it
    job = H.SearchStart("nomatch", { scope = "all" })
    H.Tick(0.1); eq(job.scanned, 500, "one step per frame")
end

function T.test_search_includes_guild_store_and_this_session()
    setup({ db = { guildChat = { { t = NOW - 200, n = "Bo", m = "raid tonight at eight", c = "g" }, { t = NOW - 100, n = "Cy", m = "raid is cancelled", c = "o" } } } })
    C.Install()
    C.OnLine(_G.ChatFrame1, link("Dee") .. ": raid in party chat", 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = "raid in party chat", [2] = "Dee", [11] = 0 })
    eq(#H.Search("raid", { scope = "all" }), 3)
    eq(#H.Search("raid in:officer", { scope = "all" }), 1)
    eq(#H.Search("raid in:guild", { scope = "all" }), 1)
end

---------------------------------------------------------------- John: counts only
function T.test_john_search_tool_returns_counts_never_text()
    setup(); seed()
    local TL = ns.Tools
    assert(TL.reg["chat.search"], "registered"); eq(TL.reg["chat.search"].kind, "action"); eq(TL.ProtectedName("chat.search"), false)
    local r = TL.Call("chat.search", { words = "thunderfury", from = "bo" })
    eq(r.ok, true)
    eq(r.r.hits, 2); eq(type(r.r.conversations), "table")
    local function walk(v)
        if type(v) == "string" then assert(not v:lower():find("zzquux") and not v:lower():find("cheap") and not v:lower():find("anyone"), "message text leaked: " .. v)
        elseif type(v) == "table" then for _, x in pairs(v) do walk(x) end end
    end
    walk(r.r)
    -- nothing about the text, nor the authors, in the log either
    for _, l in ipairs(TL.Log()) do assert(not tostring(l.err or ""):find("zzquux")) end
    -- the results opened in the player's view
    local win = V.Window(); assert(win, "the chat window was opened")
    eq(V.Results() ~= nil, true); eq(#V.Results().hits, 2)
    -- a bad arg is refused by the registry
    eq(TL.Call("chat.search", { words = ("x"):rep(300) }).ok, false)
    eq(TL.Call("chat.search", { words = "a", bogus = 1 }).ok, false)
    -- not in combat
    Mock.combat = true
    eq(TL.Call("chat.search", { words = "thunderfury" }).ok, false)
    Mock.combat = false
end

-- review w19 r1: John's results reach the server; a whisper partner's name (or Battle.net tag) is another player's name and never leaves
function T.test_john_search_never_returns_whisper_partner_names()
    setup(); seed()
    convStore("w:zorbo").blocks = { H.Line(rec({ time = NOW - 50, author = "Zorbo", body = "thunderfury for you", text = "x", conv = "w:zorbo" })) }
    convStore("w:bn:zed#1234").blocks = { H.Line(rec({ time = NOW - 40, author = "Zed", body = "thunderfury too", text = "x", conv = "w:bn:zed#1234" })) }
    local r = ns.Tools.Call("chat.search", { words = "thunderfury" })
    eq(r.ok, true)
    eq(r.r.whispers, 2, "the whisper conversations are counted")
    local function walk(v)
        if type(v) == "string" then assert(not v:lower():find("zorbo") and not v:lower():find("zed"), "whisper partner leaked: " .. v)
        elseif type(v) == "table" then for _, x in pairs(v) do walk(x) end end
    end
    walk(r.r)
end

---------------------------------------------------------------- copy
function T.test_copy_text_of_the_current_view()
    setup()
    local recs = {
        rec({ time = NOW, author = "Bo Stone", body = "see |cff0070dd|Hitem:19019::::::::|h[Thunderfury]|h|r now", conv = "party", text = "x" }),
        rec({ time = NOW + 60, kind = "line", author = "", body = "", text = "|cffffff00You receive loot|r", conv = "loot", event = "LOOT" }),
        rec({ time = NOW + 120, secret = true, kind = "line", author = "", body = "", text = "SECRET-TEXT", conv = "party" }),
    }
    local s = H.CopyText(recs, { convs = { party = { label = "Party" }, loot = { label = "Loot" } }, mode = "24" })
    local rows = {}
    for l in (s .. "\n"):gmatch("(.-)\n") do rows[#rows + 1] = l end
    eq(#rows, 3)
    assert(rows[1]:find("%[Party%] Bo Stone: see %[Thunderfury%] now"), rows[1])
    assert(rows[1]:find("^%d%d:%d%d "), "time first: " .. rows[1])
    assert(rows[2]:find("%[Loot%] You receive loot"), rows[2])
    assert(rows[3]:find("%[protected message%]") and not rows[3]:find("SECRET"), rows[3])
    assert(not s:find("|c") and not s:find("|H"), "codes reduced to text")
    -- single conversation: no [conversation]
    local one = H.CopyText({ recs[1] }, {})
    assert(not one:find("%[Party%]"), one)
    -- at most 1,000 lines, the newest
    local many = {}
    for i = 1, 1200 do many[i] = rec({ time = NOW + i, body = "m" .. i, conv = "party" }) end
    local t = H.CopyText(many, {})
    local n = 0; for _ in t:gmatch("[^\n]+") do n = n + 1 end
    eq(n, 1000); assert(t:find("m1200", 1, true) and not t:find("m200\n", 1, true))
end

---------------------------------------------------------------- the window: search, copy, load older, back
function T.test_window_search_bar_results_back_and_copy_box()
    setup(); seed(); C.Install()
    local win = V.Open()
    assert(win.searchBtn and win.copyBtn, "Search and Copy buttons in the header")
    eq(win.searchBar:IsShown(), false)
    win.searchBtn:GetScript("OnClick")(win.searchBtn)
    eq(win.searchBar:IsShown(), true)
    win.searchBox:SetText("thunderfury from:bo after:2026-11-30")
    W.Run(win.searchBox, "OnEnterPressed")
    for _ = 1, 4 do W.Advance(0.1) end
    local res = V.Results()
    assert(res, "results mode"); eq(#res.hits, 1)
    local shown = {}
    for _, l in ipairs(win.msgs._msgs) do shown[#shown + 1] = l end
    local blob = table.concat(shown, "\n")
    assert(blob:find("Thunderfury", 1, true) and not blob:find("Hitem", 1, true) == false, "result line drawn with its link")
    eq(win.backBtn:IsShown(), true)
    -- a click on a result jumps to its conversation
    local link1 = blob:match("|H(tsimchat:%d+)|h")
    assert(link1, "a result line is clickable: " .. blob)
    V.HyperClick(win.msgs, link1, "", "LeftButton")
    eq(V.Results(), nil); eq(C.SelKeys(), "party")
    -- search again, then Back
    W.Run(win.searchBox, "OnEnterPressed"); for _ = 1, 4 do W.Advance(0.1) end
    assert(V.Results())
    win.backBtn:GetScript("OnClick")(win.backBtn)
    eq(V.Results(), nil)
    -- copy opens a box with the view, all selected; read-only; Escape closes
    win.copyBtn:GetScript("OnClick")(win.copyBtn)
    local box = H.CopyBox()
    assert(box and box:IsShown(), "copy box open")
    local txt = box.edit:GetText()
    assert(txt:find("Thunderfury", 1, true), txt)
    box.edit:SetText("typed over"); eq(box.edit:GetText(), txt, "read-only: typing puts the text back")
    W.Run(box.edit, "OnEscapePressed"); eq(box:IsShown(), false)
end

function T.test_window_load_older_row()
    setup()
    local cs = convStore("party")
    cs.blocks = { table.concat(lines(200, NOW - 2000), "\n"), table.concat(lines(200, NOW - 1800), "\n") }
    C.Install()
    local win = V.Open()
    C.Ensure("party", {}); C.Select("party"); V.Redraw()
    assert(win.older and win.older:IsShown(), "a Load older row at the top")
    win.older:GetScript("OnClick")(win.older)
    eq(#C.Conv("party").history, 400); eq(win.older:IsShown(), false, "nothing older is left")
end

function T.test_slash_history_search_copy()
    setup(); seed(); C.Install()
    C.Command("history")
    local said = table.concat(printed, "\n")
    assert(said:find("5 lines") and said:find("2 conversations"), said)
    printed = {}
    C.Command("search thunderfury from:bo")
    for _ = 1, 4 do W.Advance(0.1) end
    assert(V.Results() and #V.Results().hits == 2)
    C.Command("copy"); assert(H.CopyBox() and H.CopyBox():IsShown())
    C.Command("history clear"); eq(H.Count("party"), 3, "first call only arms")
    C.Command("history clear"); eq(H.Count("party"), 0)
end

function T.test_privacy_history_stays_local()
    setup(); seed()
    -- the saved variable is per character, never in the account database nor in an export
    assert(_G.TorporSimCharDB and _G.TorporSimCharDB.chatHistory, "per-character store")
    eq(_G.TorporSimDB.chatHistory, nil)
    local toc = io.open(Mock.addon_dir .. "/TorporSim.toc"):read("*a")
    assert(toc:find("SavedVariablesPerCharacter: TorporSimCharDB", 1, true))
    local src = io.open(Mock.addon_dir .. "/ChatHistory.lua"):read("*a")
    for _, bad in ipairs({ "SendAddonMessage", "SendChatMessage", "SendCommMessage", "C_ChatInfo.SendChatMessage" }) do
        assert(not src:find(bad, 1, true), "ChatHistory never sends: " .. bad)
    end
    assert(not src:find("[^%.]hooksecurefunc%(_G") , "no replacing")
end

for name, fn in pairs(T) do
    T[name] = function()
        local ok, err = pcall(fn)
        for k in pairs(_G) do if pristine[k] == nil then _G[k] = nil end end
        for k, v in pairs(pristine) do _G[k] = v end
        if not ok then error(err, 0) end
    end
end

return T
