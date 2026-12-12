-- F324 ChatSkin.lua: Blizzard chat frames restyled in place (font size, short channel names, class colours, URL copy, copy box).
-- hooksecurefunc and message event filters only; secret lines are never parsed.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local filters, frames, lockdown, colorCalls, popups
local function newFrame(i)
    local f = { id = i, font = "Fonts\\FRIZQT__.TTF", size = 12, flags = "", msgs = {} }
    function f:GetFont() return self.font, self.size, self.flags end
    function f:SetFont(p, s, fl) self.font, self.size, self.flags = p, s, fl end
    function f:GetNumMessages() return #self.msgs end
    function f:GetMessageInfo(n) return self.msgs[n] end
    return f
end

local function setup(o)
    o = o or {}
    Mock.reset()
    filters, frames, lockdown, colorCalls = {}, {}, false, {}
    for i = 1, 3 do frames[i] = newFrame(i); _G["ChatFrame" .. i] = frames[i] end
    _G.NUM_CHAT_WINDOWS = 3
    _G.ChatFrame_AddMessageEventFilter = function(ev, fn) filters[#filters + 1] = { ev = ev, fn = fn } end
    _G.ChatFrame_RemoveMessageEventFilter = function(ev, fn) for i = #filters, 1, -1 do if filters[i].ev == ev and filters[i].fn == fn then table.remove(filters, i) end end end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return lockdown end }
    _G.FCF_SetChatWindowFontSize = function(_, cf, size) cf:SetFont(cf.font, size, cf.flags) end
    _G.SetItemRef = function() end
    _G.ChatTypeInfo = { SAY = { colorNameByClass = false }, GUILD = { colorNameByClass = true }, CHANNEL = { colorNameByClass = false } }
    _G.ToggleChatColorNamesByClassGroup = function(on, g) colorCalls[#colorCalls + 1] = g .. "=" .. tostring(on); _G.ChatTypeInfo[g].colorNameByClass = on end
    local function fake()
        local f = { texts = {} }
        return setmetatable(f, { __index = function(t, k)
            if k == "SetText" then return function(s, v) s.text = v end end
            if k == "CreateFontString" then return function() return fake() end end
            return function() return fake() end
        end })
    end
    _G.CreateFrame = function() return fake() end
    _G.UIParent = fake()
    _G.hooksecurefunc = function(name, fn) local orig = _G[name]; _G[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end end
    _G.TorporSimDB = nil
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "ChatSkin")
    return ns.ChatSkin, ns
end

-- one filter call: event, msg, author, lang, channelString, target, flags, zoneChanID, channelIndex, baseName
local function run(CS, event, msg, ...)
    local r = { CS.Filter({}, event, msg, ...) }
    return r
end

-- the fake frame factory is only installed while a test runs: later test files expect a bare client
local function clean(fn) return function() local ok, e = pcall(fn); _G.CreateFrame, _G.UIParent, _G.hooksecurefunc = nil, nil, nil; if not ok then error(e, 0) end end end

function T.test_off_by_default_changes_nothing()
    local CS = setup()
    CS.Install()
    assert(#filters == 0, "no filters while the skin is off")
    assert(frames[1].size == 12)
end

function T.test_install_registers_filters_once_and_off_removes_them()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    CS.Install(); CS.Install()
    local n = #filters
    assert(n > 5, "channel, say, guild... filters: " .. n)
    ns.Settings.Set("chatSkin", false)
    assert(#filters == 0, "off removes them: " .. #filters)
end

function T.test_short_channel_name_changes_base_name_only()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    local r = run(CS, "CHAT_MSG_CHANNEL", "lfm", "Bob-Realm", "", "2. Trade - City", "", "", 0, 2, "Trade")
    assert(r[1] == false and r[2] == "lfm" and r[3] == "Bob-Realm", "text and author untouched")
    assert(r[10] == "T", tostring(r[10]))
    assert(r[5] == "2. Trade - City")
    r = run(CS, "CHAT_MSG_CHANNEL", "x", "A", "", "1. General - City", "", "", 0, 1, "General")
    assert(r[10] == "G")
    r = run(CS, "CHAT_MSG_CHANNEL", "x", "A", "", "5. MyChan", "", "", 0, 5, "MyChan")
    assert(r[10] == "MyChan", "custom channels unchanged")
    ns.Settings.Set("chatSkinShort", false)
    r = run(CS, "CHAT_MSG_CHANNEL", "x", "A", "", "", "", "", 0, 2, "Trade")
    assert(r[10] == "Trade", "short names off")
end

function T.test_url_becomes_our_link_outside_existing_links()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    local r = run(CS, "CHAT_MSG_SAY", "see https://example.com/a?b=1, ok", "A")
    assert(r[2]:find("|Htorporurl:https://example.com/a?b=1|h", 1, true), r[2])
    assert(r[2]:find(", ok$"), "trailing comma stays outside the link: " .. r[2])
    r = run(CS, "CHAT_MSG_SAY", "go to www.example.org now", "A")
    assert(r[2]:find("|Htorporurl:www.example.org|h", 1, true), r[2])
    -- an existing link is not touched
    local msg = "|cffffffff|Hitem:1:::|h[http://x.y/z]|h|r"
    assert(run(CS, "CHAT_MSG_SAY", msg, "A")[2] == msg, "links stay")
    assert(run(CS, "CHAT_MSG_SAY", "no link here", "A")[2] == "no link here")
    ns.Settings.Set("chatSkinUrl", false)
    assert(run(CS, "CHAT_MSG_SAY", "https://a.bc", "A")[2] == "https://a.bc")
end

function T.test_secret_or_lockdown_lines_pass_untouched()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    local S = Mock.SECRET
    local r = run(CS, "CHAT_MSG_SAY", S, "A")
    assert(r[1] == false and rawequal(r[2], S), "secret text passes as is")
    r = run(CS, "CHAT_MSG_CHANNEL", "http://a.bc", S, "", "", "", "", 0, 2, S)
    assert(rawequal(r[10], S), "secret channel name passes through")
    lockdown = true
    r = run(CS, "CHAT_MSG_SAY", "http://a.bc", "A")
    assert(r[2] == "http://a.bc", "no parsing in messaging lockdown")
end

function T.test_link_click_opens_copy_box_with_url_via_hook()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    CS.Install()
    _G.SetItemRef("torporurl:https://example.com", "x", "LeftButton")
    assert(CS.box and CS.boxText == "https://example.com", tostring(CS.boxText))
    local before = CS.boxText
    _G.SetItemRef("item:5:::", "x", "LeftButton")
    assert(CS.boxText == before, "other links ignored")
    -- the hook never replaced the Blizzard function: calling through still works
    assert(type(_G.SetItemRef) == "function")
end

function T.test_copy_text_plain_and_secret_lines_protected()
    local CS = setup()
    frames[1].msgs = { "|cffff0000Red|r |Hitem:1:::|h[Sword]|h hi", Mock.SECRET, "plain |TInterface\\x:0|t end" }
    local t = CS.CopyText(1)
    assert(t == "Red [Sword] hi\n[protected message]\nplain  end", t)
    assert(CS.CopyText(99) == nil)
    assert(CS.CopyText(1, 1) == "plain  end" or CS.CopyText(1, 1) == "plain  end", "last n lines")
end

function T.test_font_size_applied_and_restored_and_reapplied_after_blizzard()
    local CS, ns = setup()
    ns.Settings.Set("chatSkinSize", 15)
    ns.Settings.Set("chatSkin", true)
    CS.Install()
    for i = 1, 3 do assert(frames[i].size == 15, i .. ":" .. frames[i].size) end
    assert(frames[1].font == "Fonts\\FRIZQT__.TTF", "path kept")
    _G.FCF_SetChatWindowFontSize(nil, frames[2], 12) -- Blizzard re-applies its own size
    assert(frames[2].size == 15, "hooked, ours wins: " .. frames[2].size)
    ns.Settings.Set("chatSkin", false)
    assert(frames[1].size == 12 and frames[2].size == 12, "restored")
    ns.Settings.Set("chatSkinSize", 99)
    assert(ns.Settings.Get("chatSkinSize") == 20)
end

function T.test_class_colours_on_off_restores_previous()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    CS.Install()
    assert(_G.ChatTypeInfo.SAY.colorNameByClass == true and _G.ChatTypeInfo.CHANNEL.colorNameByClass == true)
    ns.Settings.Set("chatSkin", false)
    assert(_G.ChatTypeInfo.SAY.colorNameByClass == false, "restored to what it was")
    assert(_G.ChatTypeInfo.GUILD.colorNameByClass == true, "was on before: stays on")
end

function T.test_class_colours_revert_after_simulated_reload()
    local CS, ns = setup()
    ns.Settings.Set("chatSkin", true)
    CS.Install()
    assert(_G.ChatTypeInfo.SAY.colorNameByClass == true)
    local db = _G.TorporSimDB
    -- reload: the game keeps its chat settings, our memory is gone, SavedVariables stay
    local info = _G.ChatTypeInfo
    local toggle = _G.ToggleChatColorNamesByClassGroup
    Mock.reset()
    _G.TorporSimDB = db
    _G.ChatTypeInfo, _G.ToggleChatColorNamesByClassGroup = info, toggle
    local ns2 = Mock.load("Json", "Settings", "Tools", "ChatSkin")
    ns2.Settings.Set("chatSkin", false)
    assert(_G.ChatTypeInfo.SAY.colorNameByClass == false, "reverted after reload")
    assert(_G.ChatTypeInfo.CHANNEL.colorNameByClass == false)
    assert(_G.ChatTypeInfo.GUILD.colorNameByClass == true, "never ours: stays on")
    local n = 0
    for _ in pairs(_G.TorporSimDB.chatSkinColors or {}) do n = n + 1 end
    assert(n == 0, "list emptied")
end

function T.test_plain_keeps_literal_double_pipe_raid()
    local CS = setup()
    _G.ChatFrame1.msgs = { "|cffff0000say ||raid now|r done" }
    local t = CS.CopyText(1)
    assert(t == "say |raid now done", t)
end

function T.test_john_tools_registered_safe_and_json_small()
    local CS, ns = setup()
    local T_ = ns.Tools
    for _, n in ipairs({ "chatskin.state", "chatskin.set", "chatskin.copy_box" }) do
        assert(T_.reg[n] and T_.reg[n].kind ~= "prepare", n)
    end
    assert(T_.reg["chatskin.state"].kind == "read")
    local r = T_.RunAll({ { name = "chatskin.set", args = { on = true } }, { name = "chatskin.state", args = {} },
        { name = "chatskin.copy_box", args = { frame = 1 } } })
    for i, e in ipairs(r) do assert(e.e == nil and e.r ~= "too big", i .. ":" .. tostring(e.e or e.r)) end
    assert(#ns.Json.encode(r[2].r) <= 160)
    assert(ns.Settings.Get("chatSkin") == true)
    assert(CS.box ~= nil, "copy box built")
    local st = T_.reg["chatskin.state"].run({})
    assert(st.on == true and #ns.Json.encode(st) <= 160)
end

for k, v in pairs(T) do if k:find("^test_") then T[k] = clean(v) end end
return Mock.sandbox(T)
