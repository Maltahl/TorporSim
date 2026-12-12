-- F416: LFG posts as a channel view in TorporSim Chat. The LFG channel drawn as cards (dungeon, roles, age, Invite / Ask to join),
-- the raw line on hover, F261-hidden spam never arrives, protected actions only on a click, cards off = the raw lines.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local INST = {
    { n = "Ragefire Chasm", lo = 13, hi = 18 }, { n = "Wailing Caverns", lo = 15, hi = 25 }, { n = "The Deadmines", lo = 18, hi = 24 },
    { n = "Shadowfang Keep", lo = 22, hi = 30 },
}
local W, ns, C, V, L, tipLines
-- every global as this file found it, put back by the last test so later files see what they saw before (the frame mock adds many)
local SAVED = {}
for k, v in pairs(_G) do SAVED[k] = v end
local clock, BASE, invites, tells, o
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", "#"):gsub("|A.-|a", "#")) end

local function setup(opts)
    o = opts or {}
    Mock.reset()
    clock, BASE, invites, tells = 0, 1796799600, {}, {}
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    _G.GetTime = function() return clock end
    _G.time = function() return BASE + math.floor(clock) end
    _G.GetCVar = function() return nil end
    _G.RAID_CLASS_COLORS = { PRIEST = { r = 1, g = 1, b = 1 }, WARRIOR = { r = 0.78, g = 0.61, b = 0.43 } }
    _G.CLASS_ICON_TCOORDS = { PRIEST = { 0.5, 0.75, 0, 0.25 }, WARRIOR = { 0, 0.25, 0, 0.25 } }
    _G.NUM_CHAT_WINDOWS = 1
    _G.COMBAT_LOG = "Combat Log"
    _G.IsInGuild = function() return false end
    _G.IsInGroup = function() return false end
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 1 end
    _G.UnitIsGroupLeader = function() return true end
    _G.UnitLevel = function() return 20 end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.GetChannelList = function() return 26, "LookingForGroup", false end
    _G.UnitNameUnmodified = function() return "Maltahl", "Vale" end
    _G.hooksecurefunc = function() end
    _G.InviteUnit = function(n) invites[#invites + 1] = n end
    _G.C_PartyInfo = nil
    _G.ChatFrameUtil = nil
    _G.ChatFrame_SendTell = function(n) tells[#tells + 1] = n end
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return o.lockdown or false end, GetChannelShortcutForChannelID = function() return "LookingForGroup" end }
    _G.C_AddOns = { IsAddOnLoaded = function() return false end }
    _G.GetChatWindowInfo = function(i) return "General", 14, 1, 1, 1, 1, 1, i end
    _G.GetPlayerInfoByGUID = function(g) if g == "Player-1" then return "Priest", "PRIEST" end end
    local f = _G.CreateFrame("ScrollingMessageFrame", "ChatFrame1", _G.UIParent)
    f:SetPoint("BOTTOMLEFT", 10, 10); f:SetSize(400, 100)
    _G.CreateFrame("Frame", "ChatFrame1Tab", _G.UIParent); _G.CreateFrame("Frame", "ChatFrame1ButtonFrame", _G.UIParent)
    local e = _G.CreateFrame("EditBox", "ChatFrame1EditBox", _G.UIParent)
    e:SetPoint("BOTTOMLEFT", f, "TOPLEFT", 0, 5); e:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", 0, 5)
    e:SetAttribute("chatType", "SAY"); e:SetAttribute("stickyType", "SAY"); f.editBox = e
    _G.DEFAULT_CHAT_FRAME = f
    ns = Mock.load("Json", "Settings", "Swap", "Export", "Tools", "QoL", "LFGChat", "Chat", "ChatView")
    C, V, L = ns.Chat, ns.ChatView, ns.LFG
    C.Reset(); L.SetInstances(INST); L.Set("on", true)
    return ns
end
local function post(text, who, guid, id)
    return L.OnEvent("CHAT_MSG_CHANNEL", text, who, "", "", "", "", 0, 0, "LookingForGroup", 0, id, guid)
end
local function open()
    C.Baseline(); C.RestoreSelection(); C.RegisterSwap(); W.Advance(0.2)
    C.RefreshChannels()
    V.Open()
    C.Select("ch:lookingforgroup")
    C.dirtyList, C.dirtyView = true, true
    W.Advance(0.3)
    return V.Window()
end

function T.test_cards_model_dungeon_roles_age_and_raw()
    setup()
    post("LFM wc need tank and heal", "Aki Bear", "Player-1", 1)
    clock = 125
    local cards = L.Cards()
    eq(#cards, 1); local c = cards[1]
    eq(c.dungeon, "Wailing Caverns"); eq(c.age, "2m"); eq(c.class, "PRIEST"); eq(c.roles.need, "tank, heal")
    assert(c.raw[1]:find("LFM wc", 1, true), "the raw line rides along for the hover")
    assert(c.invite and c.ask, "both actions offered")
end

function T.test_hidden_spam_never_becomes_a_card()
    setup()
    ns.QoL.SpamFilter = function(_, _, msg) return msg:find("cheap") ~= nil end
    post("LFM wc cheap gold here", "Bo Wolf", nil, 2)
    eq(#L.Cards(), 0, "F261-hidden line never arrives")
end

function T.test_secret_and_lockdown_lines_make_no_card()
    setup()
    post("SECRET", "Aki Bear", nil, 3); eq(#L.Cards(), 0)
    o.lockdown = true; post("LFM wc", "Bo Wolf", nil, 4); eq(#L.Cards(), 0, "no chat fields read in lockdown")
end

function T.test_lfg_channel_selected_draws_cards_with_actions()
    setup()
    post("LFM wc need heal", "Aki Bear", "Player-1", 1)
    post("LFM sfk tank", "Bo Wolf", nil, 2)
    tipLines = {}
    _G.GameTooltip = { SetOwner = function() end, AddLine = function(_, l) tipLines[#tipLines + 1] = l end, Show = function() end, Hide = function() end }
    local win = open()
    assert(win.cards, "cards panel built inside the chat window, no new window")
    assert(win.cards:IsShown(), "cards shown for the LFG channel")
    assert(not win.msgs:IsShown(), "raw lines hidden behind the cards")
    local r1 = win.cards.rows[1]
    assert(r1:IsShown() and r1.invite and r1.ask, "row with Invite and Ask to join")
    r1.invite:Click()
    eq(#invites, 1, "one invite on one click")
    r1.ask:Click(); eq(#tells, 0, "the shared 2 s lock holds a second action")
    clock = 3; W.Advance(3); r1.ask:Click(); eq(#tells, 1, "ask to join whispers via the edit box, never sends")
    assert(plain(r1.sub:GetText()):find("Wailing") or plain(r1.sub:GetText()):find("Shadowfang"), plain(r1.sub:GetText()))
    -- hover shows the raw line
    r1:GetScript("OnEnter")(r1)
    local found = false
    for _, l in ipairs(tipLines) do if tostring(l):find("LFM", 1, true) then found = true end end
    assert(found, "raw line on hover")
end

function T.test_other_channels_and_cards_off_show_raw_lines()
    setup()
    post("LFM wc", "Aki Bear", nil, 1)
    local win = open()
    L.Set("cards", false); C.dirtyView = true; W.Advance(0.3)
    assert(win.msgs:IsShown() and not win.cards:IsShown(), "cards off: the channel's raw lines")
    L.Set("cards", true); C.dirtyView = true; W.Advance(0.3)
    assert(win.cards:IsShown())
    C.Ensure("guild", {}); C.Select("guild"); C.dirtyView = true; W.Advance(0.3)
    assert(win.msgs:IsShown() and not win.cards:IsShown(), "other conversations unchanged")
    C.Select("ch:lookingforgroup"); L.Set("on", false); C.dirtyView = true; W.Advance(0.3)
    assert(win.msgs:IsShown(), "bulletin off: raw lines")
end

function T.test_actions_blocked_in_combat_and_expired()
    setup()
    post("LFM wc", "Aki Bear", nil, 1)
    local win = open()
    o.combat = true
    win.cards.rows[1].invite:Click(); eq(#invites, 0, "no invite in combat")
    assert(plain(win.cards.status:GetText()):find("combat"), win.cards.status:GetText())
end

function T.test_john_tool_switches_cards_and_registered_safe()
    setup()
    local TL = ns.Tools
    local t = TL.reg["lfg.cards"]; assert(t and t.kind == "action", "lfg.cards tool")
    local r = t.run({ on = false }); eq(L.Opt("cards"), false); eq(r.on, false)
    t.run({ on = true }); eq(L.Opt("cards"), true)
    assert(TL.reg["lfg.cards"].kind ~= "prepare")
end

function T.test_age_refreshes_without_new_chat()
    setup()
    post("LFM wc", "Aki Bear", nil, 1)
    local win = open()
    clock = 130; W.Advance(6)
    assert(plain(win.cards.rows[1].age:GetText()):find("2m"), win.cards.rows[1].age:GetText())
end
function T.test_only_rows_that_fit_are_shown_and_scroll_is_clamped()
    setup()
    for i = 1, 12 do post("LFM wc", "Poster" .. string.char(64 + i) .. " Bear", nil, i) end
    local win = open()
    local h = win.cards:GetHeight()
    assert(h > 0, "panel has a height")
    local fit = math.floor((h - 22) / 38)
    assert(fit >= 1 and fit < 12, "fit " .. fit)
    local shown = 0
    for _, r in ipairs(win.cards.rows) do if r:IsShown() then shown = shown + 1 end end
    eq(shown, fit, "no card drawn past the panel")
    win.cards:GetScript("OnMouseWheel")(win.cards, -50)
    eq(win.cards.offset, 12 - fit, "scroll stops at the last card")
    shown = 0
    for _, r in ipairs(win.cards.rows) do if r:IsShown() then shown = shown + 1 end end
    eq(shown, fit)
end

function T.test_count_and_action_message_are_separate_and_cards_come_back()
    setup()
    post("LFM wc", "Aki Bear", nil, 1)
    local win = open()
    assert(plain(win.cards.count:GetText()):find("1 looking"), win.cards.count:GetText())
    win.cards.rows[1].invite:Click()
    assert(plain(win.cards.status:GetText()):find("Invited"), "action message")
    assert(plain(win.cards.count:GetText()):find("1 looking"), "count kept")
    L.Set("cards", false); C.dirtyView = true; W.Advance(0.3)
    assert(win.cardsBtn and win.cardsBtn:IsShown(), "a way back to Cards from the raw lines")
    win.cardsBtn:Click(); W.Advance(0.3)
    assert(win.cards:IsShown() and L.CardsOn(), "cards again")
    C.Ensure("guild", {}); C.Select("guild"); C.dirtyView = true; W.Advance(0.3)
    assert(not win.cardsBtn:IsShown(), "button only on the LFG channel")
end

function T.test_zz_restore_globals()
    local drop = {}
    for k in pairs(_G) do if SAVED[k] == nil then drop[#drop + 1] = k end end
    for _, k in ipairs(drop) do _G[k] = nil end
    for k, v in pairs(SAVED) do _G[k] = v end
end
return T
