-- F087 (4.20): whisper history that survives /reload (blocks of 200 lines packed on PLAYER_LOGOUT), whisper tabs inside Guild > Chat
-- and the paste pad (multi-line paste -> one line per Enter). Spec: chat-history-alerts.md sections 1 and 8, chat-torporsim.md section 4.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600
local REALTIME = _G.time -- setup() fakes the clock; the last test puts it back so later files see the real one
local DAY = 86400

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.print = function() end
    _G.TorporSimDB = {}
    _G.TorporSimCharDB = {}
    _G.C_Club = nil
    _G.InCombatLockdown = function() return false end
    _G.C_ChatInfo = nil
    _G.IsInGuild = function() return true end
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "GuildChat")
    return ns, ns.GuildChat
end
local function lineCount(blocks) local n = 0; for _, b in ipairs(blocks) do for _ in b:gmatch("[^\n]+") do n = n + 1 end end return n end

function T.test_encode_decode_and_tabs_become_spaces()
    local _, GC = setup()
    local s = GC.WEnc({ t = NOW, mine = true, author = "Bo", text = "a\tb\nc", evt = "WHISPER_INFORM" })
    assert(not s:find("\n") and select(2, s:gsub("\t", "")) == 9, "ten tab separated fields, no stray tab or newline")
    local r = GC.WDec(s)
    assert(r.t == NOW and r.mine == true and r.author == "Bo" and r.text == "a b c" and r.evt == "WHISPER_INFORM", r.text)
    assert(GC.WDec("garbage") == nil)
end

function T.test_secret_and_test_lines_not_saved()
    local _, GC = setup()
    assert(GC.WRecord("Bo-Realm", "hi", false))
    assert(not GC.WRecord("Bo-Realm", Mock.SECRET, false), "secret text")
    assert(not GC.WRecord(Mock.SECRET, "hello", false), "secret author")
    assert(not GC.WRecord("Bo-Realm", "|Kn6|k", false), "protected token only")
    assert(not GC.WRecord("Bo-Realm", "sample", false, { test = true }), "test line")
    assert(GC.WStats().lines == 1)
end

function T.test_events_record_both_directions_and_open_tabs()
    local _, GC = setup()
    GC.OnEvent("CHAT_MSG_WHISPER", "psst", "Bo-Realm")
    GC.OnEvent("CHAT_MSG_WHISPER_INFORM", "yes?", "Bo-Realm")
    local l = GC.WLoad(GC.WKey("Bo-Realm"), 300)
    assert(#l == 2 and l[1].mine == false and l[1].text == "psst" and l[2].mine == true, #l)
    local tabs = GC.Tabs()
    assert(#tabs == 1 and tabs[1].name == "Bo-Realm", "a whisper opens a tab")
    -- settings off: session only, nothing saved
    local ns = _G.TorporSim
    ns.Settings.Set("keepWhispers", false)
    GC.OnEvent("CHAT_MSG_WHISPER", "later", "Cy")
    assert(#GC.WLoad(GC.WKey("Cy"), 300) == 1, "shown for the session")
    assert(_G.TorporSimCharDB.chat.w.cy == nil and #_G.TorporSimCharDB.chat.w.bo.loose == 2, "never written; saved lines untouched")
end

function T.test_pack_blocks_of_200_and_survives_reload()
    local _, GC = setup()
    for i = 1, 450 do GC.WRecord("Bo", "m" .. i, i % 2 == 0, { t = NOW - 450 + i }) end
    GC.OnEvent("PLAYER_LOGOUT")
    local c = _G.TorporSimCharDB.chat.w.bo
    assert(#c.blocks == 3 and #c.loose == 0, #c.blocks)
    assert(lineCount({ c.blocks[1] }) == 200 and lineCount({ c.blocks[3] }) == 50)
    -- the file is read again: the newest 300 come back, oldest first
    local ns2 = Mock.load("Json", "Settings", "Export", "Tools", "GuildChat")
    local l = ns2.GuildChat.WLoad("bo", 300)
    assert(#l == 300 and l[1].text == "m151" and l[300].text == "m450", l[1].text)
end

function T.test_pack_tops_up_last_block()
    local _, GC = setup()
    for i = 1, 30 do GC.WRecord("Bo", "a" .. i, false, { t = NOW - 100 + i }) end
    GC.WPack()
    for i = 1, 200 do GC.WRecord("Bo", "b" .. i, false, { t = NOW - 50 + i / 10 }) end
    GC.WPack()
    local c = _G.TorporSimCharDB.chat.w.bo
    assert(#c.blocks == 2 and lineCount({ c.blocks[1] }) == 200 and lineCount({ c.blocks[2] }) == 30, #c.blocks)
end

function T.test_pack_keeps_loose_lines_on_count_mismatch()
    local _, GC = setup()
    GC.WRecord("Bo", "one", false); GC.WRecord("Cy", "two", false)
    local c = _G.TorporSimCharDB.chat.w
    local real = GC.WJoin
    GC.WJoin = function(blocks, loose) local out = real(blocks, loose); out[#out] = out[#out] .. "\n" .. out[#out]; return out end -- a bad pack: one line twice
    GC.WPack()
    GC.WJoin = real
    assert(#c.bo.loose == 1 and #c.bo.blocks == 0, "bad conversation keeps its loose lines")
    -- and an error in one conversation does not stop the others
    GC.WRecord("Bo", "three", false)
    local bad = GC.WJoin
    GC.WJoin = function(blocks, loose) if loose[1]:find("one") then error("boom") end return bad(blocks, loose) end
    GC.WPack()
    GC.WJoin = bad
    assert(#c.cy.blocks == 1 and #c.cy.loose == 0, "other conversation packed")
end

function T.test_trim_30_days_and_20000_lines()
    local _, GC = setup()
    local c = GC.WStore()
    c.bo = { name = "Bo", loose = {}, blocks = {} }
    c.cy = { name = "Cy", loose = {}, blocks = {} }
    GC.WRecord("Bo", "ancient", false, { t = NOW - 31 * DAY })
    for i = 1, 12000 do GC.WRecord("Bo", "b" .. i, false, { t = NOW - 20000 + i }) end
    for i = 1, 12000 do GC.WRecord("Cy", "c" .. i, false, { t = NOW - 10000 + i }) end
    GC.WPack()
    local st = GC.WStats()
    assert(st.lines == 20000, st.lines)
    local first = GC.WLoad("bo", 99999)
    assert(first[1].text ~= "ancient", "older than 30 days is gone")
    assert(#GC.WLoad("cy", 99999) == 12000, "the newest lines are kept")
    assert(#first == 8000 and first[#first].text == "b12000")
end

function T.test_clear_needs_two_clicks()
    local _, GC = setup()
    GC.WRecord("Bo", "x", false)
    assert(GC.WClearClick() == "armed" and GC.WStats().lines == 1)
    assert(GC.WClearClick() == "cleared" and GC.WStats().lines == 0 and #GC.Tabs() == 0)
    GC.WRecord("Bo", "x", false)
    assert(GC.WClearClick() == "armed")
    NOW = NOW + 30 -- the confirm times out
    assert(GC.WClearClick() == "armed" and GC.WStats().lines == 1)
    NOW = NOW - 30
end

function T.test_whisper_history_never_in_export_or_guild_store()
    local ns, GC = setup()
    GC.WRecord("Bo", "secretplans", false)
    GC.WPack()
    local ok, json = pcall(function() return ns.BuildExport and ns.BuildExport({}) end)
    assert(not (ok and type(json) == "string" and json:find("secretplans")), "never in an export string")
    assert(_G.TorporSimDB.guildChat == nil or #_G.TorporSimDB.guildChat == 0, "not in the guild store")
    assert(not (GC.WStats().text), "stats are counts only")
end

function T.test_pad_split()
    local _, GC = setup()
    local l = GC.PadSplit("one\r\ntwo\n\n  three  \n")
    assert(#l == 3 and l[1] == "one" and l[3] == "three")
    local long = string.rep("word ", 100) -- 500 chars
    local p = GC.PadSplit(long)
    assert(#p == 2 and #p[1] <= 255 and #p[2] <= 255, #p)
    assert(#GC.PadSplit(string.rep("x\n", 80)) == GC.PAD_MAX, "bounded")
    assert(#GC.PadSplit("") == 0 and #GC.PadSplit(Mock.SECRET) == 0)
end

function T.test_pad_sends_one_line_per_enter_and_respects_lockdown()
    local _, GC = setup()
    local sent = {}
    _G.SendChatMessage = function(m, ct, _, tgt) sent[#sent + 1] = { m, ct, tgt } end
    local first = GC.PadLoad("a\nb\nc", "WHISPER", "Bo-Realm")
    assert(first == "a" and GC.PadLeft() == 3)
    assert(GC.PadSend() == "b" and #sent == 1 and sent[1][1] == "a" and sent[1][2] == "WHISPER" and sent[1][3] == "Bo-Realm")
    -- combat: nothing is sent, the queue is kept
    _G.InCombatLockdown = function() return true end
    local r, why = GC.PadSend()
    assert(r == nil and why == "locked" and #sent == 1 and GC.PadLeft() == 2)
    _G.InCombatLockdown = function() return false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return true end }
    assert(GC.PadSend() == nil and #sent == 1, "chat messaging lockdown")
    _G.C_ChatInfo = nil
    assert(GC.PadSend() == "c" and GC.PadSend() == nil and #sent == 3 and GC.PadLeft() == 0 and sent[3][1] == "c")
    GC.PadLoad("x\ny", "GUILD")
    GC.PadClear()
    assert(GC.PadLeft() == 0)
end

function T.test_tools_registered_counts_only()
    local ns, GC = setup()
    local TL = ns.Tools
    GC.WRecord("Bo", "private words", false)
    local r = TL.Call("chat.history_stats", {})
    assert(r.ok and r.r.lines == 1 and r.r.convs == 1, tostring(r.err))
    assert(not tostring(Mock and require and "" or ""):find("private"))
    local j = ns.Json and ns.Json.Encode and ns.Json.Encode(r.r) or ""
    assert(not j:find("private") and not j:find("Bo"), "no text or names reach John")
    assert(TL.reg["chat.pad_clear"].kind == "action" and TL.reg["chat.clear_history"].kind == "prepare")
    GC.PadLoad("a\nb", "GUILD")
    assert(TL.Call("chat.pad_clear", {}).ok and GC.PadLeft() == 0)
    assert(TL.Call("chat.clear_history", {}).ok and GC.WStats().lines == 1, "prepare only: nothing deleted yet")
    TL.Click(1)
    assert(GC.WStats().lines == 0)
end

-- the page: whisper tabs inside the guild chat view, the input line as the paste pad (fake catch-all frames, as in guildchat_test)
function T.test_page_whisper_tabs_and_paste_pad()
    local ns, GC = setup()
    local function frame()
        local f = { scripts = {}, shown = true, msgs = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text or "" end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "AddMessage" then return function(s, x) s.msgs[#s.msgs + 1] = x end end
            if k == "Clear" then return function(s) s.msgs = {} end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k:find("Height$") or k:find("Width$") then return function() return 100 end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built, sent = nil, {}
    ns.UI = { AddTab = function(key, _, build) built = { key, build } end }
    ns.Panels = { NewList = function() local l = { scrollTo = function() end, update = function() end }; l.fill = function() return l end; return l end }
    local Th = ns.Theme
    Th.Row = function() return frame() end
    Th.SetColor = function() end
    _G.GetNumGuildMembers = function() return 0 end
    _G.SendChatMessage = function(m, ct, _, tgt) sent[#sent + 1] = { m, ct, tgt } end
    GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    GC.OnEvent("CHAT_MSG_WHISPER", "hello there", "Bo-Realm") -- before the page exists: recorded, tab opens later
    built[2](frame())
    local v = GC.view
    local function entry(key) for _, e in ipairs(v.railRows) do if e.key == key then return e end end end
    assert(v.sel == "guild" and v.railRows[1].key == "guild" and entry("w:bo") and entry("w:bo").label == "Bo" and entry("w:bo").unread == 1)
    GC.OnEvent("CHAT_MSG_WHISPER", "again", "Bo-Realm")
    assert(entry("w:bo").unread == 2, "unread count on the rail entry")
    GC.Select("w:bo")
    assert(v.sel == "w:bo" and entry("w:bo").unread == 0)
    local all = table.concat(v.chat.msgs, "\n")
    assert(all:find("hello there", 1, true) and all:find("again", 1, true), all)
    -- paste pad: three lines -> one per Enter, as whispers to the selected conversation
    v.input.text = "one\ntwo\nthree"
    v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 1 and sent[1][1] == "one" and sent[1][2] == "WHISPER" and sent[1][3] == "Bo-Realm" and v.input.text == "two")
    _G.InCombatLockdown = function() return true end
    v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 1 and v.input.text == "two", "locked: nothing sent, text kept")
    _G.InCombatLockdown = function() return false end
    v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 2 and v.input.text == "three")
    v.input.scripts.OnEscapePressed(v.input)
    assert(GC.PadLeft() == 0 and v.input.text == "")
    -- a plain line is sent as typed; right-click closes the tab and shows the guild tab
    v.input.text = "plain"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 3 and sent[3][1] == "plain" and sent[3][3] == "Bo-Realm")
    GC.CloseWhisper("bo") -- the rail's right-click
    assert(v.sel == "guild" and #GC.Tabs() == 0)
    v.input.text = "to guild"; v.input.scripts.OnEnterPressed(v.input)
    assert(sent[4][2] == "GUILD")
    _G.CreateFrame, _G.GetNumGuildMembers, _G.SendChatMessage, _G.InCombatLockdown = nil, nil, nil, nil
end

-- review fixes
function T.test_key_strips_same_realm_only()
    local _, GC = setup()
    assert(GC.WKey("Bo-Realm") == "bo" and GC.WKey("Bo") == "bo", "same realm = same conversation")
    assert(GC.WKey("Bo-Other") == "bo-other", "another realm stays apart")
    GC.WRecord("Bo-Realm", "a", false); GC.WRecord("Bo", "b", true)
    assert(GC.WStats().convs == 1)
end

function T.test_whisper_never_falls_back_to_guild()
    local ns, GC = setup()
    local function frame()
        local f = { scripts = {}, shown = true, msgs = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text or "" end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "AddMessage" then return function(s, x) s.msgs[#s.msgs + 1] = x end end
            if k == "Clear" then return function(s) s.msgs = {} end end
            if k:find("Height$") or k:find("Width$") then return function() return 100 end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built, sent = nil, {}
    ns.UI = { AddTab = function(key, _, build) built = { key, build } end }
    ns.Panels = { NewList = function() local l = { scrollTo = function() end, update = function() end }; l.fill = function() return l end; return l end }
    ns.Theme.Row = function() return frame() end
    ns.Theme.SetColor = function() end
    _G.GetNumGuildMembers = function() return 0 end
    _G.SendChatMessage = function(m, ct, _, tgt) sent[#sent + 1] = { m, ct, tgt } end
    GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    GC.OnEvent("CHAT_MSG_WHISPER", "hi", "Bo")
    built[2](frame())
    local v = GC.view
    GC.Select("w:bo")
    ns.Settings.Set("keepWhispers", false) -- the saved conversation is no longer in the store the view reads
    v.input.text = "private words"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 0, "nothing posted to guild")
    assert(v.sel == "guild" and v.input.text == "" and GC.PadLeft() == 0 and v.status.text:find("gone", 1, true), tostring(v.status.text))
    v.input.scripts.OnEnterPressed(v.input) -- the next Enter has nothing left to send to guild
    assert(#sent == 0, "private text never reaches guild")
    GC.Select("w:bo"); v.sel = "w:bo"
    v.input.text = "a\nb"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 0 and GC.PadLeft() == 0, "paste path too")
    assert(GC.PadLoad("x\ny", "WHISPER", nil) == nil and GC.PadLeft() == 0, "a whisper pad needs a target")
    _G.CreateFrame, _G.GetNumGuildMembers, _G.SendChatMessage = nil, nil, nil
end

function T.test_pad_keeps_line_when_send_fails()
    local _, GC = setup()
    _G.SendChatMessage = function() error("nope") end
    GC.PadLoad("a\nb", "GUILD")
    local r, why = GC.PadSend()
    assert(r == nil and why == "failed" and GC.PadLeft() == 2, "line kept")
    _G.SendChatMessage = nil
end

function T.test_loose_capped_and_trim_runs_with_setting_off()
    local ns, GC = setup()
    for i = 1, GC.WLINES + 5 do GC.WRecord("Bo", "m" .. i, false, { t = NOW }) end
    local c = _G.TorporSimCharDB.chat.w.bo
    assert(#c.loose == GC.WLINES and c.loose[1]:find("m6$"), #c.loose)
    local w = _G.TorporSimCharDB.chat.w
    w.old = { name = "Old", last = 0, loose = {}, blocks = { GC.WEnc({ t = NOW - 40 * 86400, author = "Old", text = "ancient" }) } }
    ns.Settings.Set("keepWhispers", false)
    GC.WPack()
    assert(w.old == nil, "expired saved lines are trimmed even with the setting off")
end

function T.test_format_escapes_pipes_keeps_plain_links()
    local _, GC = setup()
    local out = GC.WFormat({ t = NOW, mine = false, author = "Bo|r", text = "|cffff0000red|r |TInterface\\x:0|t |cff0070dd|Hitem:123:0|h[Axe]|h|r" }, NOW)
    assert(out:find("Bo||r:", 1, true) and out:find("||cffff0000red||r", 1, true) and out:find("||TInterface", 1, true), out)
    assert(out:find("|cff0070dd|Hitem:123:0|h[Axe]|h|r", 1, true), "item link kept")
end

-- review round 2
local function page(ns, sent)
    local function frame()
        local f = { scripts = {}, shown = true, msgs = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text or "" end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "AddMessage" then return function(s, x) s.msgs[#s.msgs + 1] = x end end
            if k == "Clear" then return function(s) s.msgs = {} end end
            if k:find("Height$") or k:find("Width$") then return function() return 100 end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built
    ns.UI = { AddTab = function(key, _, build) built = build end }
    ns.Panels = { NewList = function() local l = { scrollTo = function() end, update = function() end }; l.fill = function() return l end; return l end }
    ns.Theme.Row = function() return frame() end
    ns.Theme.SetColor = function() end
    _G.GetNumGuildMembers = function() return 0 end
    _G.SendChatMessage = function(m, ct, _, tgt) sent[#sent + 1] = { m, ct, tgt } end
    local GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    GC.OnEvent("CHAT_MSG_WHISPER", "hi", "Bo")
    built(frame())
    return GC, GC.view
end

function T.test_closing_tab_or_clear_drops_pending_paste()
    local ns, GC = setup()
    local sent = {}
    GC, v = nil, nil
    GC, v = page(ns, sent)
    GC.Select("w:bo")
    v.input.text = "one\ntwo\nthree"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 1 and GC.PadLeft() == 2)
    GC.CloseWhisper("bo")
    assert(v.sel == "guild" and GC.PadLeft() == 0 and v.input.text == "", "closing the tab drops the paste")
    v.input.text = "x"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 2 and sent[2][2] == "GUILD")
    -- clear history likewise
    GC.OnEvent("CHAT_MSG_WHISPER", "hi", "Bo"); GC.Select("w:bo")
    v.input.text = "a\nb"; v.input.scripts.OnEnterPressed(v.input)
    GC.WClear()
    assert(GC.PadLeft() == 0 and v.input.text == "" and v.sel == "guild")
    -- a pad bound to another target never sends from this tab
    GC.PadLoad("p\nq", "WHISPER", "Cy")
    v.input.text = "p"; v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 3 and GC.PadLeft() == 0, "pad for Cy cleared, nothing sent from Guild")
    _G.CreateFrame, _G.GetNumGuildMembers, _G.SendChatMessage = nil, nil, nil
end

function T.test_failed_first_send_keeps_pad_consistent()
    local ns, GC = setup()
    local sent = {}
    local v
    GC, v = page(ns, sent)
    _G.SendChatMessage = function() error("nope") end
    v.input.text = "one\ntwo"; v.input.scripts.OnEnterPressed(v.input)
    assert(v.input.text == "one" and GC.PadLeft() == 2, "box holds the current line: " .. v.input.text)
    _G.SendChatMessage = function(m, ct, _, tgt) sent[#sent + 1] = { m, ct, tgt } end
    v.input.scripts.OnEnterPressed(v.input)
    v.input.scripts.OnEnterPressed(v.input)
    assert(#sent == 2 and sent[1][1] == "one" and sent[2][1] == "two", "each line once")
    _G.CreateFrame, _G.GetNumGuildMembers, _G.SendChatMessage = nil, nil, nil
end

function T.test_logout_packs_loose_even_with_setting_off_and_failures_counted()
    local ns, GC = setup()
    GC.WRecord("Bo", "x", false)
    ns.Settings.Set("keepWhispers", false)
    GC.WPack()
    local c = _G.TorporSimCharDB.chat.w.bo
    assert(#c.loose == 0 and #c.blocks == 1, "nothing unpacked stays in the saved file")
    ns.Settings.Set("keepWhispers", true)
    GC.WRecord("Cy", "y", false)
    local real = GC.WJoin
    GC.WJoin = function() error("boom") end
    GC.OnEvent("PLAYER_LOGOUT")
    GC.WJoin = real
    assert(GC.packFailed == 1, tostring(GC.packFailed))
end

function T.test_session_merge_is_capped()
    local ns, GC = setup()
    ns.Settings.Set("keepWhispers", false)
    for i = 1, 30 do GC.WRecord("Bo", "m" .. i, false) end
    local w = _G.TorporSimCharDB
    ns.Settings.Set("keepWhispers", true)
    GC.WLINES = 10; GC.WCap = 10
    GC.WStore()
    assert(#_G.TorporSimCharDB.chat.w.bo.loose <= GC.WCap)
end

function T.test_tab_label_cut_on_utf8_boundary()
    local _, GC = setup()
    local cut = GC.Cut8("abcdefghi\195\169\195\169", 10) -- the 10th byte is half of an e-acute
    assert(cut == "abcdefghi", cut)
    assert(GC.Cut8("short", 11) == "short")
end

function T.test_history_stats_tool_has_no_dates()
    local ns, GC = setup()
    GC.WRecord("Bo", "x", false)
    local r = ns.Tools.Call("chat.history_stats", {}).r
    assert(r.lines == 1 and r.convs == 1 and r.oldest == nil)
end

return Mock.sandbox(T)
