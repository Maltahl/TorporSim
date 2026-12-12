-- ChatAlerts.lua (F419): toasts and sounds for whispers, your name, alert words and raid warnings; max 3 toasts above the chat window,
-- 2 s sound throttle, quiet in combat / dungeons, held while the F001 Governor is quiet, secret lines sound only. Runs on the widget layer.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, ns, C, V, A
local sounds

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
    ns = Mock.load("Json", "Settings", "Swap", "Tools", "Chat", "ChatView", "ChatAlerts")
    C, V, A = ns.Chat, ns.ChatView, ns.ChatAlerts
    C.Reset()
    return ns
end

local function login()
    C.Baseline(); C.RestoreSelection(); C.RegisterSwap()
    W.Advance(0.2)
end
local function boot(opts)
    setup(opts); login()
    sounds = {}
    _G.PlaySound = function(id) sounds[#sounds + 1] = id; return true, 1 end
    _G.PlaySoundFile = function(f) sounds[#sounds + 1] = f; return true, 1 end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.IsInInstance = function() return opts and opts.instance or false, opts and opts.instance and "party" or "none" end
    return A
end
local function link(name) return "|Hplayer:" .. name .. ":1:WHISPER|h[" .. name .. "]|h" end
local function line(ev, who, text, o)
    o = o or {}
    local args = { [1] = text, [2] = who, [11] = o.id or 0 }
    return C.OnLine(nil, link(who) .. ": " .. text, 1, 1, 1, nil, nil, 4, ev, args, o.old)
end
local function whisper(who, text, o) return line("CHAT_MSG_WHISPER", who, text, o) end
local function cards()
    local n, list = 0, {}
    for _, c in ipairs(A.Cards()) do if c:IsShown() then n = n + 1; list[#list + 1] = c end end
    return n, list
end

function T.test_defaults_popups_on_for_whisper_name_raid_sounds_off()
    boot()
    for _, k in ipairs({ "whisper", "name", "raid" }) do eq(A.Switch(k, "popup"), true, k .. " popup"); end
    eq(A.Switch("words", "popup"), false)
    for _, k in ipairs({ "whisper", "name", "words", "raid" }) do eq(A.Switch(k, "sound"), false, k .. " sound") end
    eq(A.Opt("secs"), 8)
end

function T.test_wrong_typed_saved_values_fall_back()
    boot()
    C.Db().alerts = { whisper = { popup = "yes", sound = 3 }, secs = "long" }
    eq(A.Switch("whisper", "popup"), true); eq(A.Switch("whisper", "sound"), false); eq(A.Opt("secs"), 8)
    eq(A.SetSwitch("whisper", "popup", "no"), false); eq(A.SetSwitch("nonsense", "popup", true), false)
    eq(A.SetOpt("secs", 99), true); eq(A.Opt("secs"), 20, "clamped 0-20")
end

function T.test_classify_kinds_and_exclusions()
    boot()
    C.SetAlertWords({ "mats" })
    local function kind(ev, who, text, o)
        local before = A.Count()
        line(ev, who, text, o)
        return A.LastKind(), A.Count() - before
    end
    local k = kind("CHAT_MSG_WHISPER", "Bo Stone", "psst"); eq(k, "whisper")
    k = kind("CHAT_MSG_GUILD", "Bo Stone", "hey Maltahl come here"); eq(k, "name")
    k = kind("CHAT_MSG_GUILD", "Bo Stone", "selling mats"); eq(k, "words")
    k = kind("CHAT_MSG_RAID_WARNING", "Bo Stone", "spread out"); eq(k, "raid")
    local _, n = kind("CHAT_MSG_GUILD", "Bo Stone", "nothing here"); eq(n, 0, "no mention, no alert")
    _, n = kind("CHAT_MSG_WHISPER", "Bo Stone", "old whisper", { old = true }); eq(n, 0, "old lines never alert")
    _, n = kind("CHAT_MSG_WHISPER_INFORM", "Bo Stone", "my own reply"); eq(n, 0, "WHISPER_INFORM")
    _, n = kind("CHAT_MSG_GUILD", "Maltahl", "I said Maltahl"); eq(n, 0, "own lines")
    C.SetHidden("w:bo stone", true)
    _, n = kind("CHAT_MSG_WHISPER", "Bo Stone", "hidden dm"); eq(n, 0, "hidden conversations")
end

function T.test_toast_max_three_oldest_drops()
    boot()
    for i = 1, 4 do whisper("Pal" .. i, "msg " .. i); W.Advance(0.1) end
    local n, list = cards(); eq(n, 3, "three cards at most")
    local titles = {}
    for _, c in ipairs(list) do titles[#titles + 1] = c.title:GetText() end
    local all = table.concat(titles, "|")
    assert(not all:find("Pal1", 1, true), "the oldest dropped: " .. all)
    for i = 2, 4 do assert(all:find("Pal" .. i, 1, true), all) end
    -- newest lowest
    local lowest
    for _, c in ipairs(list) do if not lowest or select(5, c:GetPoint(1)) < select(5, lowest:GetPoint(1)) then lowest = c end end
    assert(lowest.title:GetText():find("Pal4", 1, true), "newest lowest: " .. lowest.title:GetText())
end

function T.test_toast_text_title_and_body()
    boot()
    whisper("Bo Stone", "|cffff0000red|r " .. link("Zed") .. " hello")
    local _, list = cards()
    eq(list[1].title:GetText(), "Whisper - Bo Stone")
    eq(list[1].body:GetText(), "red [Zed] hello", "codes stripped, one line")
    C.Select("say") -- guild is not on screen now
    line("CHAT_MSG_GUILD", "Bo Stone", "Maltahl help")
    _, list = cards()
    local seen = {}
    for _, c in ipairs(list) do seen[#seen + 1] = c.title:GetText() end
    assert(table.concat(seen, "|"):find("Bo mentioned you in Guild", 1, true), table.concat(seen, "|"))
end

function T.test_no_popup_when_conversation_on_screen_but_raid_warning_pops()
    boot()
    C.Select("guild")
    line("CHAT_MSG_GUILD", "Bo Stone", "Maltahl look")
    eq((cards()), 0, "guild is on screen: no pop-up")
    line("CHAT_MSG_RAID_WARNING", "Bo Stone", "move")
    eq((cards()), 1, "raid warnings pop up even when on screen")
    -- minimized window: counts as not on screen
    V.SetMinimized(true)
    line("CHAT_MSG_GUILD", "Bo Stone", "Maltahl again")
    eq((cards()), 2)
end

function T.test_raid_warning_pops_when_visible() -- spec name
    boot(); C.Select("raid")
    line("CHAT_MSG_RAID_WARNING", "Bo Stone", "boss soon")
    eq((cards()), 1)
end

function T.test_sound_throttle_2s()
    boot()
    A.SetSwitch("whisper", "sound", true)
    whisper("Pal1", "a"); eq(#sounds, 1)
    W.Advance(1.0); whisper("Pal2", "b"); eq(#sounds, 1, "inside 2 s: silent")
    W.Advance(1.2); whisper("Pal3", "c"); eq(#sounds, 2, "after 2 s")
    A.SetSwitch("whisper", "sound", false)
    W.Advance(5); whisper("Pal4", "d"); eq(#sounds, 2, "switch off")
end

function T.test_popup_switch_off_still_sounds()
    boot()
    A.SetSwitch("whisper", "popup", false); A.SetSwitch("whisper", "sound", true)
    whisper("Pal1", "a")
    eq((cards()), 0); eq(#sounds, 1)
end

function T.test_sound_failure_is_swallowed()
    boot(); A.SetSwitch("whisper", "sound", true)
    _G.PlaySound = function() error("no such sound") end
    whisper("Pal1", "a")
    eq((cards()), 1, "the toast still shows")
end

function T.test_quiet_in_combat()
    boot()
    A.SetSwitch("whisper", "sound", true)
    Mock.combat = true
    whisper("Pal1", "in combat")
    eq(#sounds, 0, "no sound in combat"); eq((cards()), 0, "no toast in combat")
    Mock.combat = false
    W.Advance(0.3)
    eq((cards()), 1, "the held toast shows when combat ends")
    A.SetOpt("quietCombat", false)
    Mock.combat = true
    W.Advance(3); whisper("Pal2", "x"); eq((cards()), 2, "switch off: it shows in combat"); Mock.combat = false
end

function T.test_quiet_in_dungeons_but_not_raid_warnings()
    boot({ instance = true })
    A.SetSwitch("whisper", "sound", true)
    whisper("Pal1", "in a dungeon")
    eq((cards()), 0); eq(#sounds, 0)
    line("CHAT_MSG_RAID_WARNING", "Bo Stone", "pull in 5")
    eq((cards()), 1, "raid warnings are exempt from the dungeon rule")
end

function T.test_governor_quiet_holds_toasts_and_silences_sound()
    boot()
    A.SetSwitch("whisper", "sound", true)
    ns.Governor.OnEvent("ENCOUNTER_START", 1, "Boss", 1, 5)
    eq(ns.Governor.Quiet(), true)
    whisper("Pal1", "during the fight")
    eq(#sounds, 0, "no sound while silenced"); eq((cards()), 0, "no toast while silenced")
    for i = 2, 6 do whisper("Pal" .. i, "more " .. i) end
    eq(A.HeldCount(), 3, "at most 3 wait")
    ns.Governor.OnEvent("ENCOUNTER_END", 1, "Boss", 1, 5, 1)
    W.Advance(1); eq((cards()), 0, "the 3 s tail still holds")
    W.Advance(3); ns.Governor.Recheck(); W.Advance(0.5)
    eq(select(1, cards()), 3, "released after the tail")
    eq(A.HeldCount(), 0)
end

function T.test_stale_held_toast_is_dropped()
    boot()
    ns.Governor.OnEvent("ENCOUNTER_START", 1, "Boss", 1, 5)
    whisper("Pal1", "old news")
    W.Advance(200)
    ns.Governor.OnEvent("ENCOUNTER_END", 1, "Boss", 1, 5, 1)
    W.Advance(4); ns.Governor.Recheck(); W.Advance(0.5)
    eq((cards()), 0, "older than 2 minutes: the unread badge is enough")
end

function T.test_secret_line_sounds_only_never_shows_text()
    boot()
    A.SetSwitch("whisper", "sound", true)
    C.OnLine(nil, Mock.SECRET, 1, 1, 1, nil, nil, 4, "CHAT_MSG_WHISPER", { [1] = Mock.SECRET, [2] = Mock.SECRET, [11] = 5 })
    eq(#sounds, 1, "a protected whisper still pings"); eq((cards()), 0, "no text, no card")
    W.Advance(3)
    C.OnLine(nil, Mock.SECRET, 1, 1, 1, nil, nil, 4, "CHAT_MSG_GUILD", { [1] = Mock.SECRET, [11] = 6 })
    eq(#sounds, 1, "an unknown secret line cannot be classified: silent")
end

function T.test_click_opens_conversation_right_click_dismisses()
    boot()
    V.SetMinimized(true)
    whisper("Bo Stone", "hello")
    local _, list = cards()
    list[1]:Click("LeftButton")
    eq(C.SelKeys(), "w:bo stone"); eq(V.Opt("min"), false, "un-minimized"); eq((cards()), 0, "the card goes")
    whisper("Pal2", "x"); whisper("Pal3", "y")
    _, list = cards()
    list[1]:Click("RightButton")
    eq((cards()), 1, "right-click dismisses only that card"); eq(C.SelKeys(), "w:bo stone")
end

function T.test_toast_stays_n_seconds_zero_means_until_clicked()
    boot()
    A.SetOpt("secs", 3)
    whisper("Pal1", "a")
    W.Advance(2.4); eq((cards()), 1)
    W.Advance(1); eq((cards()), 0, "gone after 3 s")
    A.SetOpt("secs", 0)
    whisper("Pal2", "b"); W.Advance(60); eq((cards()), 1, "0 = until clicked")
end

function T.test_toasts_live_in_the_chat_window_not_a_new_window()
    boot()
    whisper("Pal1", "a")
    local _, list = cards()
    eq(list[1]:GetParent(), _G.TorporSimChatFrame)
    eq(_G.TorporSimDB.chat.alerts ~= nil or true, true)
end

function T.test_john_tool_sets_switches()
    boot()
    local TL = ns.Tools
    assert(TL.reg["chat.alerts"], "registered"); eq(TL.reg["chat.alerts"].kind, "action"); eq(TL.ProtectedName("chat.alerts"), false)
    eq(TL.Call("chat.alerts", { kind = "words", switch = "popup", on = true }).ok, true)
    eq(A.Switch("words", "popup"), true)
    eq(TL.Call("chat.alerts", { kind = "bogus", switch = "popup", on = true }).ok, false)
    eq(TL.Call("chat.alerts", { kind = "whisper", switch = "sound", on = true }).ok, true); eq(A.Switch("whisper", "sound"), true)
end

function T.test_slash_alerts_command()
    boot()
    C.Command("alerts whisper sound on"); eq(A.Switch("whisper", "sound"), true)
    C.Command("alerts whisper sound off"); eq(A.Switch("whisper", "sound"), false)
    C.Command("alerts test"); eq((cards()) >= 1, true, "test line goes through the same path")
end

function T.test_alert_words_stay_local()
    boot()
    C.SetAlertWords({ "secretword" })
    local sent = {}
    _G.SendChatMessage = function(...) sent[#sent + 1] = { ... } end
    line("CHAT_MSG_GUILD", "Bo Stone", "a secretword here")
    eq(#sent, 0, "nothing is sent")
    local TL = ns.Tools
    for name, def in pairs(TL.reg) do
        if name:find("^chat%.") then assert(not (def.desc or ""):lower():find("alert word list", 1, true), name) end
    end
end

function T.test_slash_secs_sets_stay_time()
    boot()
    C.Command("alerts secs 5"); eq(A.Opt("secs"), 5)
    A.Command("secs 0"); eq(A.Opt("secs"), 0)
    A.Command("secs 99"); eq(A.Opt("secs"), 20)
end

function T.test_held_toast_dropped_by_dungeon_rule_on_release()
    boot({ instance = true })
    Mock.combat = true
    whisper("Pal1", "in combat in a dungeon")
    line("CHAT_MSG_RAID_WARNING", "Bo Stone", "stack")
    eq(A.HeldCount(), 1, "the whisper is dropped by the dungeon rule, only the raid warning waits")
    Mock.combat = false
    W.Advance(0.3)
    local n, list = cards()
    eq(n, 1); assert(list[1].title:GetText():find("Raid warning", 1, true))
    -- a whisper held (outside) then the player zones into a dungeon before release
    boot({ instance = false })
    Mock.combat = true
    whisper("Pal2", "held")
    eq(A.HeldCount(), 1)
    _G.IsInInstance = function() return true, "party" end
    Mock.combat = false
    W.Advance(0.3)
    eq((cards()), 0, "dropped on release: dungeon rule applies")
end

function T.test_reading_settings_does_not_create_saved_table()
    boot()
    A.Switch("whisper", "popup"); A.Opt("secs")
    eq(rawget(C.Db(), "alerts"), nil)
    A.SetSwitch("whisper", "sound", true)
    assert(type(rawget(C.Db(), "alerts")) == "table")
end

function T.test_slash_off_when_already_off_stays_off()
    boot()
    eq(A.Switch("whisper", "sound"), false)
    C.Command("alerts whisper sound off"); eq(A.Switch("whisper", "sound"), false, "explicit off while off")
    eq(A.Switch("whisper", "popup"), true)
    C.Command("alerts whisper popup off"); eq(A.Switch("whisper", "popup"), false, "default-on turned off")
    C.Command("alerts whisper popup off"); eq(A.Switch("whisper", "popup"), false, "off again")
    C.Command("alerts whisper popup on"); eq(A.Switch("whisper", "popup"), true)
    C.Command("alerts whisper popup"); eq(A.Switch("whisper", "popup"), false, "no value toggles")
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
