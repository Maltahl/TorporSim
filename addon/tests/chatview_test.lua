-- ChatView.lua (F417): grouping, day dividers, combined view, gold mentions, link tooltips, the window (list, messages, composer with
-- Blizzard's edit box, toggle back) on the widget layer. Pure drawing functions run on plain records.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, ns, C, V
local NOW = 1796904000
local DAY = 86400

local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "#"):gsub("|A.-|a", "#")) end
local function texts(lines) local t = {}; for i, l in ipairs(lines) do t[i] = plain(l.text) end return t end
local function rec(o)
    local r = { time = NOW, kind = "speech", author = "Bo Stone", body = "hi", text = "hi", mine = false, mention = false, old = false, conv = "guild", seq = 1,
        class = "WARRIOR", event = "GUILD" }
    for k, v in pairs(o or {}) do r[k] = v end
    return r
end

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    _G.GetCVar = function(n) return opts.cvars and opts.cvars[n] or nil end
    _G.RAID_CLASS_COLORS = { WARRIOR = { r = 0.78, g = 0.61, b = 0.43 }, SHAMAN = { r = 0, g = 0.44, b = 0.87 } }
    _G.CLASS_ICON_TCOORDS = { WARRIOR = { 0, 0.25, 0, 0.25 }, SHAMAN = { 0.25, 0.5, 0.25, 0.5 } }
    _G.NUM_CHAT_WINDOWS = 2
    _G.COMBAT_LOG = "Combat Log"
    _G.IsInGuild = function() return true end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.GetChannelList = function() return end
    _G.UnitNameUnmodified = function() return "Maltahl", "Vale" end
    _G.hooksecurefunc = function() end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end }
    _G.C_AddOns = { IsAddOnLoaded = function() return false end }
    _G.GetChatWindowInfo = function(i) return i == 2 and "Combat Log" or "General", 14, 1, 1, 1, 1, 1, i end
    for i = 1, 2 do
        local f = _G.CreateFrame("ScrollingMessageFrame", "ChatFrame" .. i, _G.UIParent)
        f:SetPoint("BOTTOMLEFT", 10, 10); f:SetSize(400, 100); f:EnableMouse(true); f:EnableMouseWheel(true)
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "Tab", _G.UIParent)
        _G.CreateFrame("Frame", "ChatFrame" .. i .. "ButtonFrame", _G.UIParent)
        local e = _G.CreateFrame("EditBox", "ChatFrame" .. i .. "EditBox", _G.UIParent)
        e:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 5); e:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, 5)
        e:SetAttribute("chatType", "SAY"); e:SetAttribute("stickyType", "SAY")
        f.editBox = e
    end
    _G.DEFAULT_CHAT_FRAME = _G.ChatFrame1
    ns = Mock.load("Json", "Settings", "Swap", "Tools", "Chat", "ChatView")
    C, V = ns.Chat, ns.ChatView
    C.Reset()
    return ns
end
local function login()
    C.Baseline(); C.RestoreSelection(); C.RegisterSwap()
    W.Advance(0.2)
end

---------------------------------------------------------------- grouping, dividers, combined view
function T.test_group_breaks_after_5_minutes()
    setup()
    local a = rec({ time = NOW })
    assert(V.ShouldGroup(a, rec({ time = NOW + 299 })), "inside 5 minutes")
    assert(V.ShouldGroup(a, rec({ time = NOW + 300 })), "exactly 5 minutes still groups")
    assert(not V.ShouldGroup(a, rec({ time = NOW + 301 })), "after 5 minutes: a new group")
    assert(not V.ShouldGroup(nil, a))
    -- consecutive notices of the same conversation group; a notice never groups with speech
    local n1, n2 = rec({ kind = "line", author = "" }), rec({ kind = "line", author = "", time = NOW + 10 })
    assert(V.ShouldGroup(n1, n2)); assert(not V.ShouldGroup(n1, a))
end
function T.test_group_breaks_on_other_author()
    setup()
    local a = rec()
    assert(not V.ShouldGroup(a, rec({ author = "Cy Dale" })), "other author")
    assert(V.ShouldGroup(a, rec({ author = "bo stone" })), "case does not matter")
    assert(not V.ShouldGroup(a, rec({ conv = "party" })), "other conversation")
    assert(not V.ShouldGroup(a, rec({ mine = true })), "mine is another speaker")
    assert(not V.ShouldGroup(rec({ secret = true }), rec({ secret = true })), "secret lines never group")
end

function T.test_render_grouped_layout()
    setup()
    local out = V.Render({ rec({ seq = 1, body = "one" }), rec({ seq = 2, body = "two", time = NOW + 5 }), rec({ seq = 3, author = "Cy Dale", body = "three", time = NOW + 6 }) },
        { layout = "grouped", icons = true, levels = false, hour24 = true })
    local t = texts(out)
    eq(#t, 5, table.concat(t, " / "))
    assert(t[1]:find("Bo Stone", 1, true) and t[1]:find("#", 1, true), "group head: icon, time, name: " .. t[1])
    assert(t[2]:find("one", 1, true) and not t[2]:find("Bo Stone", 1, true), "message under it")
    assert(t[3]:find("two", 1, true))
    assert(t[4]:find("Cy Dale", 1, true), "a new group head")
    -- the name is coloured by class
    assert(out[1].text:find("|cffC79C6E", 1, true), out[1].text)
end
function T.test_render_line_layout_levels_and_icons_off()
    setup()
    local ns2 = ns; ns2.Chat.NoteLevel("Bo Stone", 58)
    local out = V.Render({ rec({ body = "one", level = 58 }), rec({ seq = 2, body = "two", time = NOW + 5, level = 58 }) }, { layout = "line", icons = false, levels = true, hour24 = true })
    local t = texts(out)
    eq(#t, 2)
    for i = 1, 2 do assert(t[i]:find("(58)", 1, true) and t[i]:find("Bo Stone: ", 1, true) and not t[i]:find("#", 1, true), t[i]) end
    out = V.Render({ rec({ level = 58 }) }, { layout = "line", icons = false, levels = false, hour24 = true })
    assert(not texts(out)[1]:find("(58)", 1, true), "levels off")
end
function T.test_notice_lines_use_their_own_colour_and_secret_lines_are_drawn_as_is()
    setup()
    local n = rec({ kind = "line", author = "", body = "You receive loot", text = "You receive loot", colour = { 0, 1, 0 }, conv = "loot" })
    local out = V.Render({ n }, { layout = "grouped", hour24 = true })
    eq(#out, 1); eq(out[1].g, 1); assert(plain(out[1].text):find("You receive loot", 1, true))
    local s = rec({ secret = true, kind = "line", text = Mock.SECRET, colour = { 1, 0, 0 }, author = "", body = "" })
    out = V.Render({ rec(), s, rec({ time = NOW + 1 }) }, { layout = "grouped", hour24 = true })
    local found
    for _, l in ipairs(out) do if rawequal(l.text, Mock.SECRET) then found = l end end
    assert(found, "the secret value itself goes to the message frame, never concatenated"); eq(found.r, 1)
    eq(#out, 5, "the secret line breaks the group: head, body, secret, head, body")
end

function T.test_day_divider_between_days()
    setup()
    local out = V.Render({ rec({ time = NOW }), rec({ seq = 2, time = NOW + 2 * DAY }) }, { layout = "line", hour24 = true, icons = false })
    local t = texts(out)
    eq(#t, 3, table.concat(t, " / "))
    assert(t[2]:find("^%-%-%-%-  %a+, %a+ %d+  %-%-%-%-$"), t[2])
    local same = V.Render({ rec({ time = NOW }), rec({ seq = 2, time = NOW + 5 }) }, { layout = "line", hour24 = true, icons = false })
    eq(#same, 2)
end

function T.test_combined_view_merges_by_time_then_arrival()
    setup(); C.Baseline()
    local g, p = C.Ensure("guild", {}), C.Ensure("party", {})
    local function put(c, time, body, seq) c.history[#c.history + 1] = rec({ conv = c.key, time = time, body = body, seq = seq }) end
    put(g, NOW + 10, "g1", 1); put(p, NOW + 5, "p1", 2); put(g, NOW + 20, "g2", 3); put(p, NOW + 20, "p2", 4)
    local m = V.Merge({ g, p }, 250)
    local order = {}
    for _, r in ipairs(m) do order[#order + 1] = r.body end
    eq(table.concat(order, ","), "p1,g1,g2,p2", "by time, a same-second tie by arrival")
    eq(#V.Merge({ g, p }, 3), 3); eq(V.Merge({ g, p }, 3)[1].body, "g1", "the newest N")
    -- the combined view names the source: a tag in line layout, the conversation on its own line in grouped layout
    local out = V.Render(m, { layout = "line", hour24 = true, icons = false, convs = { guild = g, party = p } })
    assert(texts(out)[1]:find("[P]", 1, true), texts(out)[1])
    out = V.Render(m, { layout = "grouped", hour24 = true, icons = false, convs = { guild = g, party = p } })
    assert(texts(out)[1] == "Party", texts(out)[1])
    eq(V.Title({ g, p }), "Guild + Party"); eq(V.Title({ g, p, C.Ensure("raid", {}), C.Ensure("say", {}) }), "Guild + Party + Raid +1")
end

function T.test_new_divider_and_wheel_and_badge()
    setup()
    local out = V.Render({ rec({ seq = 1 }), rec({ seq = 2, time = NOW + 1 }) }, { layout = "line", hour24 = true, icons = false, newSeq = 2 })
    local t = texts(out)
    eq(#t, 3); assert(t[2]:find("NEW", 1, true), t[2])
    eq(V.Badge(0), nil); eq(V.Badge(7), "7"); eq(V.Badge(99), "99"); eq(V.Badge(100), "99+")
    eq(V.WheelStep(1, false, false), "up"); eq(V.WheelStep(-1, false, false), "down")
    eq(V.WheelStep(1, true, false), "pageup"); eq(V.WheelStep(-1, true, false), "pagedown")
    eq(V.WheelStep(1, false, true), "top"); eq(V.WheelStep(-1, false, true), "bottom")
end

---------------------------------------------------------------- mentions in gold, links
function T.test_gold_name_not_inside_link()
    setup()
    local GOLD = "|cffF0B938"
    local s = V.GoldWrap("Maltahl look |Hitem:1:Maltahl|h[Maltahl's axe]|h and Maltahl", "Maltahl", {})
    eq(s, GOLD .. "Maltahl|r look |Hitem:1:Maltahl|h[Maltahl's axe]|h and " .. GOLD .. "Maltahl|r")
    eq(V.GoldWrap("|cffff0000Maltahl is red|r Maltahl", "Maltahl", {}), "|cffff0000Maltahl is red|r " .. GOLD .. "Maltahl|r", "not inside a colour code")
    eq(V.GoldWrap("half |cffff0000Maltahl", "Maltahl", {}), "half |cffff0000Maltahl", "a half colour code protects to the end")
    eq(V.GoldWrap("need tanks, tank!", "Zed", { "tank" }), "need " .. GOLD .. "tanks|r, " .. GOLD .. "tank|r!", "alert words: whole word, plural s")
    eq(V.GoldWrap("tanked", "Zed", { "tank" }), "tanked")
    eq(V.GoldWrap("nothing here", "Maltahl", {}), "nothing here")
    eq(V.GoldWrap("a |TInterface\\Foo:12|t Maltahl", "Maltahl", {}), "a |TInterface\\Foo:12|t " .. GOLD .. "Maltahl|r", "texture codes protected")
end
function T.test_render_mention_gets_gold_and_bar()
    setup(); C.Ensure("party", {})
    local out = V.Render({ rec({ body = "hey Maltahl", mention = true }) }, { layout = "line", hour24 = true, icons = false, first = "Maltahl", mentionBar = true })
    assert(out[1].text:find("|cffF0B938Maltahl|r", 1, true), out[1].text)
    assert(out[1].text:find("|TInterface\\Buttons\\WHITE8X8", 1, true), "the gold bar")
    out = V.Render({ rec({ body = "hey Maltahl", mention = true }) }, { layout = "line", hour24 = true, icons = false, first = "Maltahl", mentionBar = false })
    assert(not out[1].text:find("|T", 1, true))
end

function T.test_profession_link_never_sets_tooltip_hyperlink()
    setup()
    eq(V.LinkTip("item:1234:0:0"), "tip"); eq(V.LinkTip("quest:55:60"), "tip"); eq(V.LinkTip("spell:133"), "tip")
    eq(V.LinkTip("achievement:12"), "tip"); eq(V.LinkTip("currency:515"), "tip"); eq(V.LinkTip("enchant:7"), "tip")
    eq(V.LinkTip("trade:Player-1-A:2550:300:300:ab"), "plain", "profession links never reach SetHyperlink")
    eq(V.LinkTip("player:Bo Stone:1"), nil)
    local set, lines = {}, {}
    _G.GameTooltip = { SetOwner = function() end, SetHyperlink = function(_, l) set[#set + 1] = l end, AddLine = function(_, l) lines[#lines + 1] = l end,
        Show = function() end, Hide = function() end }
    V.HyperEnter({}, "trade:Player-1-A:2550:300:300:ab"); eq(#set, 0); assert(#lines == 1, "plain 'click to open' line")
    V.HyperEnter({}, "item:1234:0:0"); eq(set[1], "item:1234:0:0")
    -- a click goes to Blizzard's item-ref handler with Blizzard's selected chat frame
    local got
    _G.SetItemRef = function(l, t, b, f) got = { l, t, b, f } end
    V.HyperClick({}, "item:1234:0:0", "[Axe]", "LeftButton")
    eq(got[1], "item:1234:0:0"); eq(got[4], _G.ChatFrame1)
end

function T.test_class_icon_and_time()
    setup()
    local ic = V.ClassIcon("WARRIOR", 14)
    assert(ic:find("^|T") and ic:find(":14:14:", 1, true), ic)
    eq(V.ClassIcon("WARRIOR", 14), ic, "cached")
    eq(V.ClassIcon(nil, 14), "", "unknown class: no icon")
    _G.C_Texture = { GetAtlasInfo = function(a) return a == "classicon-shaman" and { width = 64 } or nil end }
    assert(V.ClassIcon("SHAMAN", 16):find("|A:classicon-shaman:16:16|a", 1, true), V.ClassIcon("SHAMAN", 16))
    assert(V.TimeText(NOW, "24"):match("^%d%d:%d%d$"))
    assert(V.TimeText(NOW, "12"):match("^%d?%d:%d%d [AP]M$"), V.TimeText(NOW, "12"))
    eq(V.TimeText(NOW, "[%H]"), "[" .. os.date("%H", NOW) .. "]", "the game's own timestamp format")
end

function T.test_recent_speakers_for_the_drawer()
    setup()
    local list = {}
    for i = 1, 100 do list[i] = rec({ author = "P" .. (i % 7), seq = i, class = i % 2 == 0 and "WARRIOR" or "SHAMAN" }) end
    list[101] = rec({ kind = "line", author = "" }); list[102] = rec({ secret = true, author = "" })
    local r = V.RecentSpeakers(list, 80)
    eq(#r, 7); eq(r[1].name, "P2", "newest speaker first"); assert(r[1].class)
end

---------------------------------------------------------------- the window
function T.test_window_replaces_blizzard_and_toggle_back_restores()
    setup(); login()
    local win = _G.TorporSimChatFrame
    assert(win and win:IsShown(), "our window is up")
    eq(_G.ChatFrame1:GetAlpha(), 0); eq(_G.ChatFrame1:IsMouseEnabled(), false); eq(_G.ChatFrame1Tab:GetAlpha(), 0)
    eq(_G.ChatFrame1:IsShown(), true, "never Hide()")
    -- header button: one click, this session
    local b = win.blizzButton; assert(b, "a Use Blizzard chat button in the header")
    b:Click()
    eq(win:IsShown(), false, "ours is hidden"); eq(_G.ChatFrame1:GetAlpha(), 1); eq(_G.ChatFrame1:IsMouseEnabled(), true)
    eq(_G.ChatFrame1Tab:GetAlpha(), 1); eq(_G.ChatFrame1:IsShown(), true)
    -- /tsim chat ours: back
    C.Command("ours")
    eq(win:IsShown(), true); eq(_G.ChatFrame1:GetAlpha(), 0)
    -- the saved setting (Settings > Windows)
    C.Command("blizzard")
    eq(win:IsShown(), false); eq(_G.TorporSimDB.swap.chat, true)
end

function T.test_blizzard_edit_box_sits_in_our_composer_and_goes_back()
    setup(); login()
    local win, e = _G.TorporSimChatFrame, _G.ChatFrame1EditBox
    local p1, rel = e:GetPoint(1)
    eq(rel, win.composer, "anchored into the composer strip")
    eq(e:GetAlpha(), 1, "visible: it ignores the hidden parent's alpha")
    eq(e:GetAttribute("chatType"), "GUILD", "the send target follows the selected conversation (Guild is the first-login default)")
    C.Command("blizzard")
    local _, rel2 = e:GetPoint(1)
    eq(rel2, _G.ChatFrame1, "back where Blizzard had it")
    eq(e:GetAttribute("chatType"), "GUILD", "nothing else touched")
end

function T.test_channel_list_rows_counts_and_selection()
    setup({ db = {} }); login()
    local win = _G.TorporSimChatFrame
    C.Ensure("party", {}); C.Ensure("loot", {})
    C.Select("guild")
    for i = 1, 3 do C.OnLine(_G.ChatFrame1, "|Hplayer:Bo Stone:1|h[Bo Stone]|h: m" .. i, 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = "m" .. i, [2] = "Bo Stone", [11] = 100 + i }) end
    for i = 1, 120 do C.OnLine(_G.ChatFrame1, "You loot " .. i, 1, 1, 1, nil, nil, 2, "CHAT_MSG_LOOT", { [11] = 300 + i }) end
    W.Advance(0.2)
    local seen = {}
    for _, row in ipairs(win.rows) do if row:IsShown() and row.key then seen[row.key] = row.badge:GetText() end end
    eq(seen.party, "3"); eq(seen.loot, "99+"); eq(seen.guild, "", "the selected row has no count")
    -- click: show only this one
    for _, row in ipairs(win.rows) do if row.key == "party" then row:Click() end end
    W.Advance(0.2)
    eq(C.SelKeys(), "party"); eq(C.Conv("party").unread, 0)
    eq(win.title:GetText(), "Party")
    local m = _G.TorporSimChatMessages._msgs
    assert(m and #m >= 3, "the messages are drawn")
    -- the circle (or a modifier-click) adds to a combined view
    for _, row in ipairs(win.rows) do if row.key == "guild" then row.circle:Click() end end
    W.Advance(0.2)
    eq(C.SelKeys(), "guild,party"); eq(win.title:GetText(), "Guild + Party")
end

function T.test_list_width_does_not_change_with_counts_and_collapses()
    setup(); login()
    local win = _G.TorporSimChatFrame
    local w0 = win.list:GetWidth()
    assert(w0 >= 142 and w0 <= 230, w0)
    C.Ensure("party", {})
    C.OnLine(_G.ChatFrame1, "x", 1, 1, 1, nil, nil, 4, "CHAT_MSG_PARTY", { [1] = "x", [11] = 5 }); W.Advance(0.2)
    eq(win.list:GetWidth(), w0, "room for the unread number is reserved")
    win.listButton:Click()
    eq(win.list:GetWidth(), 30, "collapsed: short tags only")
    win.listButton:Click()
    eq(win.list:GetWidth(), w0)
end

function T.test_window_saves_position_and_size_and_resets()
    setup({ db = { chat = { view = { w = 600, h = 400 } } } }); login()
    local win = _G.TorporSimChatFrame
    eq(win:GetWidth(), 600); eq(win:GetHeight(), 400)
    win:SetSize(100, 50) -- the grip is bounded: min 380 x 150
    V.OnResized(win)
    eq(win:GetWidth(), 380); eq(win:GetHeight(), 150)
    eq(_G.TorporSimDB.chat.view.w, 380)
    C.Command("reset"); eq(win:GetWidth(), 520); eq(win:GetHeight(), 320)
    -- a saved value of the wrong type is ignored
    setup({ db = { chat = { view = { w = "wide", h = {} } } } }); login()
    eq(_G.TorporSimChatFrame:GetWidth(), 520)
end

function T.test_minimize_keeps_only_the_header()
    setup(); login()
    local win = _G.TorporSimChatFrame
    win.minButton:Click()
    eq(win.list:IsShown(), false); eq(win.msgs:IsShown(), false); eq(win.composer:IsShown(), false); eq(win.header:IsShown(), true)
    win.minButton:Click()
    eq(win.msgs:IsShown(), true)
end

function T.test_build_failure_leaves_blizzard_visible()
    setup()
    local real = _G.CreateFrame
    _G.CreateFrame = function(kind, name, ...)
        if name == "TorporSimChatFrame" then error("no memory for the window") end
        return real(kind, name, ...)
    end
    local ok, err = pcall(login)
    _G.CreateFrame = real -- always put back
    assert(ok, err)
    eq(_G.ChatFrame1:GetAlpha(), 1, "Blizzard's chat stays"); eq(_G.ChatFrame1:IsMouseEnabled(), true)
    eq(_G.ChatFrame1Tab:GetAlpha(), 1); eq(_G.ChatFrame1EditBox:GetAlpha(), 1)
    eq(ns.Swap.regs.chat.session, true)
end

function T.test_jump_to_present_and_scroll_helpers()
    setup(); login()
    local win = _G.TorporSimChatFrame
    local m = _G.TorporSimChatMessages
    m.AtBottom = function() return false end
    W.Advance(0.2)
    eq(win.jump:IsShown(), true, "scrolled up: a Jump to present button")
    local scrolled
    m.ScrollToBottom = function() scrolled = true end
    win.jump:Click(); eq(scrolled, true)
    m.AtBottom = function() return true end; W.Advance(0.2)
    eq(win.jump:IsShown(), false)
end

-- review w16 r1: a new line never yanks a player who scrolled up back to the bottom (and never wipes the view under them)
function T.test_new_line_does_not_pull_a_scrolled_up_reader_to_the_bottom()
    setup(); login()
    local m = _G.TorporSimChatMessages
    C.Select("guild"); W.Advance(0.2)
    local bottom, redraws = 0, 0
    local clear = m.Clear
    m.Clear = function(self) redraws = redraws + 1; return clear(self) end
    m.ScrollToBottom = function() bottom = bottom + 1 end
    m.AtBottom = function() return false end
    C.OnLine(_G.ChatFrame1, "|Hplayer:Bo Stone:1|h[Bo Stone]|h: hi", 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = "hi", [2] = "Bo Stone", [11] = 900 })
    W.Advance(0.3)
    eq(bottom, 0, "scrolled up: the view stays where the reader put it"); eq(redraws, 0, "no redraw under a reader")
    m.AtBottom = function() return true end; W.Advance(0.3)
    assert(redraws >= 1, "back at the bottom the waiting line is drawn")
end

function T.test_settings_strip_changes_apply_live_and_are_saved()
    setup(); login()
    local win = _G.TorporSimChatFrame
    win.gear:Click()
    assert(win.settings:IsShown(), "the gear opens a strip, not another window")
    V.SetOpt("layout", "line"); eq(V.Opt("layout"), "line"); eq(_G.TorporSimDB.chat.view.layout, "line")
    V.SetOpt("opacity", 150); eq(V.Opt("opacity"), 100, "bounded")
    V.SetOpt("font", 3); eq(V.Opt("font"), 10, "text size 10-20")
    V.SetOpt("font", 99); eq(V.Opt("font"), 20)
    _G.TorporSimDB.chat.view.layout = 5; eq(V.Opt("layout"), "grouped", "a wrong type falls back to the default")
end

function T.test_open_is_atomic_when_the_post_build_part_fails()
    setup(); C.Baseline(); C.RestoreSelection()
    local realList = C.List
    local boom = false
    C.List = function(...) if boom then error("list failed") end return realList(...) end
    login()
    local win = _G.TorporSimChatFrame
    V.Close(); C.ShowBlizzard()
    boom = true
    local e = _G.ChatFrame1EditBox
    local ok = pcall(V.Open)
    eq(ok, false); eq(win:IsShown(), false, "window hidden again")
    eq(select(2, e:GetPoint(1)), _G.ChatFrame1, "edit box back where Blizzard had it")
end

function T.test_members_skip_secret_values()
    setup()
    _G.UnitName = function(u) if u == "party1" then return Mock.SECRET end if u == "party2" then return "Bo" end end
    _G.UnitClass = function(u) return "Warrior", u == "party2" and Mock.SECRET or "WARRIOR" end
    C.Baseline()
    local list = V.Members({ key = "party", history = {} })
    eq(#list, 1); eq(list[1].name, "Bo"); eq(list[1].class, nil, "a secret class is dropped")
    _G.GetNumGuildMembers = function() return 2 end
    _G.GetGuildRosterInfo = function(i) if i == 1 then return Mock.SECRET, 0, 0, 0, 0, 0, 0, 0, true, 0, "MAGE" end return "Cy-Realm", 0, 0, 0, 0, 0, 0, 0, true, 0, "MAGE" end
    list = V.Members({ key = "guild", history = {} })
    eq(#list, 1); eq(list[1].name, "Cy")
end

function T.test_saved_size_is_clamped()
    setup({ db = { chat = { view = { w = 99999, h = 5 } } } }); login()
    eq(_G.TorporSimChatFrame:GetWidth(), 1000); eq(_G.TorporSimChatFrame:GetHeight(), 150)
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

return Mock.sandbox(T)
