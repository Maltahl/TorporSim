-- F339 ChatSkin.lua emotes: :name: codes shown as our own art (Media/emote_*.tga) through a message event filter.
-- Only the local display changes; nothing is sent. Secret text and messaging lockdown pass untouched.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local filters, lockdown

local function setup()
    Mock.reset()
    filters, lockdown = {}, false
    _G.NUM_CHAT_WINDOWS = 1
    _G.ChatFrame_AddMessageEventFilter = function(ev, fn) filters[#filters + 1] = { ev = ev, fn = fn } end
    _G.ChatFrame_RemoveMessageEventFilter = function(ev, fn) for i = #filters, 1, -1 do if filters[i].ev == ev and filters[i].fn == fn then table.remove(filters, i) end end end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return lockdown end }
    _G.TorporSimDB = nil
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "ChatSkin")
    return ns.ChatSkin, ns
end
local function run(CS, event, msg, ...) return { CS.EmoteFilter({}, event, msg, ...) } end
local ART = "|TInterface\\AddOns\\TorporSim\\Media\\emote_smile.tga:16|t"

function T.test_off_by_default_no_filter_no_change()
    local CS, ns = setup()
    CS.Apply()
    assert(ns.Settings.Get("chatEmotes") == false)
    assert(#filters == 0, "no filters while off")
    assert(run(CS, "CHAT_MSG_SAY", "hi :smile:", "A")[2] == "hi :smile:")
end

function T.test_code_becomes_our_art_case_insensitive_and_text_kept()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    local r = run(CS, "CHAT_MSG_SAY", "hi :smile: and :SMILE:!", "Bob")
    assert(r[1] == false and r[3] == "Bob", "author untouched")
    assert(r[2] == "hi " .. ART .. " and " .. ART .. "!", r[2])
    assert(run(CS, "CHAT_MSG_SAY", "a :nosuchthing: b", "A")[2] == "a :nosuchthing: b", "unknown codes stay text")
    assert(run(CS, "CHAT_MSG_SAY", "time 10:30:45 ok", "A")[2] == "time 10:30:45 ok")
end

function T.test_art_files_are_ours_and_named_by_the_table()
    local CS = setup()
    assert(#CS.EMOTES >= 10 and #CS.EMOTES <= 40)
    for _, n in ipairs(CS.EMOTES) do
        assert(n:find("^[a-z]+$"), n)
        assert(CS.EmoteArt(n) == "Interface\\AddOns\\TorporSim\\Media\\emote_" .. n .. ".tga", n)
        local f = io.open("addon/TorporSim/Media/emote_" .. n .. ".tga", "rb") or io.open("TorporSim/Media/emote_" .. n .. ".tga", "rb")
        assert(f, "missing art for " .. n); f:close()
    end
end

function T.test_text_fallback_when_art_off()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true); ns.Settings.Set("chatEmotesArt", false)
    local r = run(CS, "CHAT_MSG_SAY", "hi :smile:", "A")
    assert(r[2] == "hi |cffffd100[smile]|r", r[2])
end

function T.test_existing_links_and_escapes_untouched_and_count_capped()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    local msg = "|cffffffff|Hitem:1:::|h[:smile:]|h|r"
    assert(run(CS, "CHAT_MSG_SAY", msg, "A")[2] == msg)
    local many = string.rep(":smile:", 30)
    local r = run(CS, "CHAT_MSG_SAY", many, "A")[2]
    local _, n = r:gsub("|T", "")
    assert(n == CS.EMOTE_MAX, "capped: " .. n)
end

function T.test_secret_and_lockdown_pass_untouched()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    local S = Mock.SECRET
    local r = run(CS, "CHAT_MSG_SAY", S, "A")
    assert(r[1] == false and rawequal(r[2], S))
    lockdown = true
    assert(run(CS, "CHAT_MSG_SAY", ":smile:", "A")[2] == ":smile:")
end

function T.test_install_adds_filters_once_and_off_removes_them()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    CS.Apply(); CS.Apply()
    local n = #filters
    assert(n > 5, tostring(n))
    ns.Settings.Set("chatEmotes", false)
    assert(#filters == 0, tostring(#filters))
end

function T.test_emotes_work_without_the_chat_skin_and_skin_off_keeps_them()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    assert(ns.Settings.Get("chatSkin") == false)
    assert(run(CS, "CHAT_MSG_GUILD", ":smile:", "A")[2] == ART)
    ns.Settings.Set("chatSkin", true); ns.Settings.Set("chatSkin", false)
    assert(#filters > 5, "emote filters survive the skin going off")
end

function T.test_john_tools_safe_and_small()
    local CS, ns = setup()
    local T_ = ns.Tools
    for _, n in ipairs({ "chatemotes.list", "chatemotes.set" }) do assert(T_.reg[n] and T_.reg[n].kind ~= "prepare", n) end
    assert(T_.reg["chatemotes.list"].kind == "read")
    assert(T_.reg["chatemotes.set"].kind == "action", tostring(T_.reg["chatemotes.set"].kind))
    local r = T_.RunAll({ { name = "chatemotes.set", args = { on = true } }, { name = "chatemotes.list", args = {} } })
    for i, e in ipairs(r) do assert(e.e == nil and e.r ~= "too big", i .. ":" .. tostring(e.e or e.r)) end
    assert(ns.Settings.Get("chatEmotes") == true)
    assert(#ns.Json.encode(r[2].r) <= 160, #ns.Json.encode(r[2].r))
end

function T.test_digit_before_code_skipped_and_code_after_colour_escape_works()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    assert(run(CS, "CHAT_MSG_SAY", "at 10:smile: ok", "A")[2] == "at 10:smile: ok")
    assert(run(CS, "CHAT_MSG_SAY", "|cff00ff00:smile:|r", "A")[2] == "|cff00ff00" .. ART .. "|r")
    assert(run(CS, "CHAT_MSG_SAY", "|cff00ff00x|r:smile:", "A")[2] == "|cff00ff00x|r" .. ART)
    assert(run(CS, "CHAT_MSG_SAY", ":smile::smile:", "A")[2] == ART .. ART)
end

function T.test_rejected_code_does_not_eat_the_closing_colon()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    assert(run(CS, "CHAT_MSG_SAY", ":foo:smile:", "A")[2] == ":foo" .. ART, run(CS, "CHAT_MSG_SAY", ":foo:smile:", "A")[2])
end

function T.test_art_off_cap_percent_and_link_then_code()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true); ns.Settings.Set("chatEmotesArt", false)
    local r = run(CS, "CHAT_MSG_SAY", string.rep(":smile:", 30), "A")[2]
    local _, n = r:gsub("%[smile%]", "")
    assert(n == CS.EMOTE_MAX, "art-off capped: " .. n)
    assert(run(CS, "CHAT_MSG_SAY", "100% :smile: %d", "A")[2] == "100% |cffffd100[smile]|r %d")
    ns.Settings.Set("chatEmotesArt", true)
    assert(run(CS, "CHAT_MSG_SAY", "100% :smile: %s", "A")[2] == "100% " .. ART .. " %s")
    local link = "|cffffffff|Hitem:1:::|h[:smile:]|h|r"
    assert(run(CS, "CHAT_MSG_SAY", link .. " :smile:", "A")[2] == link .. " " .. ART)
end

function T.test_copy_box_text_keeps_the_code_of_an_emote()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    local shown = run(CS, "CHAT_MSG_SAY", "hi :smile:", "A")[2]
    local cf = { GetNumMessages = function() return 1 end, GetMessageInfo = function() return shown end }
    _G.ChatFrame1 = cf
    assert(CS.CopyText(1) == "hi :smile:", tostring(CS.CopyText(1)))
end

function T.test_nothing_new_is_stored()
    local CS, ns = setup()
    ns.Settings.Set("chatEmotes", true)
    run(CS, "CHAT_MSG_SAY", ":smile:", "A")
    assert(_G.TorporSimDB.chatEmotes == nil and _G.TorporSimDB.emotes == nil, "no per-message storage")
end
return Mock.sandbox(T)
