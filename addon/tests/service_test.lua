-- Service.lua (F086): the service desk queue. Guild chat requests for portals, food/water and enchants, one action per click,
-- locked in combat, session only, John tools (read / action / prepare only for the protected invite).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600
local combat

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    combat = false
    _G.InCombatLockdown = function() return combat end
    local ns = Mock.load("Tools", "Service")
    return ns, ns.Service
end

function T.test_parse_kinds()
    local _, S = setup()
    local r = S.Parse("WTB portal to Orgrimmar pls")
    assert(r and r.kind == "portal" and r.what == "Orgrimmar", tostring(r and r.what))
    r = S.Parse("any mage with a port to stormwind?")
    assert(r and r.kind == "portal" and r.what == "Stormwind")
    assert(S.Parse("need water").kind == "water" and S.Parse("mage food please").kind == "food")
    assert(S.Parse("anyone enchant my weapon? crusader").kind == "enchant")
    assert(S.Parse("lf enchanter for 2h").kind == "enchant")
    assert(S.Parse("good morning all") == nil and S.Parse(nil) == nil and S.Parse(5) == nil)
    -- a warlock group post and the Dark Portal are not a request
    assert(S.Parse("LFM Dark Portal run, summons available") == nil)
    assert(S.Icon("portal") and S.Icon("food") and S.Icon("water") and S.Icon("enchant"), "icons for every kind")
end

function T.test_queue_one_per_player_and_expiry()
    local _, S = setup()
    assert(S.Offer("Bo-Realm", "need portal to shatt", NOW))
    assert(not S.Offer("Cy", "hello", NOW), "chatter is not queued")
    assert(S.Offer("Bo-Realm", "need portal to orgrimmar", NOW + 5))
    assert(#S.List(NOW + 5) == 1 and S.List(NOW + 5)[1].what == "Orgrimmar" and S.List(NOW + 5)[1].name == "Bo", "newest ask replaces, realm stripped")
    assert(S.Offer("Aki", "water pls", NOW + 6))
    assert(#S.List(NOW + 6) == 2 and S.List(NOW + 6)[1].name == "Bo", "oldest first")
    assert(#S.List(NOW + S.TTL + 100) == 0, "stale asks drop")
    for i = 1, 30 do S.Offer("P" .. i, "need food", NOW + 10 + i) end
    assert(#S.List(NOW + 60) == S.CAP)
end

function T.test_one_action_per_click_and_combat_lock()
    local ns, S = setup()
    local told, invited = {}, {}
    _G.ChatFrame_SendTell = function(n) told[#told + 1] = n end
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    S.Offer("Bo-Realm", "pls portal to org", NOW)
    S.Offer("Aki", "need water", NOW + 1)
    -- portal: invite is the action, one per click, then the entry is served
    assert(S.NextLabel(NOW + 2) == "Invite Bo", S.NextLabel(NOW + 2))
    combat = true
    local ok, why = S.Act(NOW + 2)
    assert(not ok and why == "in combat" and #invited == 0 and #S.List(NOW + 2) == 2, "locked in combat")
    combat = false
    assert(S.Act(NOW + 2) and #invited == 1 and invited[1] == "Bo-Realm" and #S.List(NOW + 2) == 1, "one invite, one click, entry done")
    assert(S.NextLabel(NOW + 2) == "Whisper Aki")
    assert(S.Act(NOW + 2) and told[1] == "Aki" and #invited == 1 and #S.List(NOW + 2) == 0)
    assert(S.NextLabel(NOW + 2) == nil and not S.Act(NOW + 2))
end

function T.test_skip_and_clear_and_session_only()
    local _, S = setup()
    S.Offer("Bo", "need food", NOW); S.Offer("Cy", "need food", NOW + 1)
    assert(S.Skip() and #S.List(NOW + 2) == 1 and S.List(NOW + 2)[1].name == "Cy")
    assert(next(_G.TorporSimDB) == nil, "nothing is stored")
    S.Clear(); assert(#S.List(NOW + 2) == 0)
end

function T.test_john_tools()
    local ns, S = setup()
    local Tl = ns.Tools
    for _, n in ipairs({ "service.queue", "service.skip", "service.clear", "service.invite_next", "service.whisper_next" }) do assert(Tl.reg[n], n) end
    assert(Tl.reg["service.queue"].kind == "read" and Tl.reg["service.skip"].kind == "action" and Tl.reg["service.invite_next"].kind == "prepare")
    S.Offer("Bo", "pls portal to org", NOW)
    local r = Tl.Call("service.queue", {})
    assert(r.ok and tostring(r.r):find("Bo") and tostring(r.r):find("Orgrimmar"), tostring(r.r))
    local invited = {}
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    assert(Tl.Call("service.invite_next", {}).ok and #invited == 0, "John only prepares the button")
    assert(#Tl.Prepared() == 1); Tl.Click(1)
    assert(#invited == 1)
    combat = true
    assert(not Tl.Call("service.skip", {}).ok, "actions locked in combat")
end

function T.test_parser_needs_a_request_cue_and_whole_words()
    local _, S = setup()
    assert(S.Parse("the portal to orgrimmar is up") == nil, "no request cue")
    assert(S.Parse("my enchanted sword is nice") == nil, "enchanted is not enchant")
    assert(S.Parse("enchanting is fun") == nil, "no cue")
    assert(S.Parse("we should grab a drink after the raid") == nil and S.Parse("drinks tonight?") == nil, "ordinary talk")
    assert(S.Parse("the food was great") == nil and S.Parse("water level is low") == nil)
    assert(S.Parse("anyone got a portal to if?") .what == "?", "if is not an abbreviation")
    assert(S.Parse("need an enchant for my cloak").kind == "enchant")
    assert(S.Parse("can i get some mage drinks?").kind == "water")
    assert(S.Parse("pls portal to sw").what == "Stormwind")
end

function T.test_act_refuses_when_head_changed_since_label()
    local _, S = setup()
    local invited, told = {}, {}
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    _G.ChatFrame_SendTell = function(n) told[#told + 1] = n end
    S.Offer("Bo-Realm", "pls portal to org", NOW); S.Offer("Aki-Realm", "need water", NOW + 1)
    local tok = S.Token(NOW + 2)
    assert(tok.full == "Bo-Realm")
    S.Skip() -- head is now Aki
    local ok, why = S.Act(NOW + 2, nil, tok)
    assert(not ok and why == "queue changed" and #invited == 0 and #told == 0 and #S.List(NOW + 2) == 1)
    -- same player asked again: different entry, also refused
    S.Clear(); S.Offer("Bo-Realm", "pls portal to org", NOW); local t1 = S.Token(NOW)
    S.Offer("Bo-Realm", "need portal to sw", NOW + 3)
    ok, why = S.Act(NOW + 3, nil, t1); assert(not ok and why == "queue changed" and #invited == 0)
    -- TTL prune handing the head to the next player
    S.Clear(); S.Offer("Bo-Realm", "pls portal to org", NOW); S.Offer("Cy-Realm", "water pls", NOW + 500)
    local t2 = S.Token(NOW + 100)
    ok, why = S.Act(NOW + 650, nil, t2); assert(not ok and why == "queue changed" and #told == 0 and #invited == 0)
    assert(S.Act(NOW + 650, nil, S.Token(NOW + 650)) and told[1] == "Cy-Realm")
end

function T.test_john_prepare_uses_heads_own_kind_and_checks_head()
    local ns, S = setup()
    local Tl = ns.Tools
    local invited, told = {}, {}
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    _G.ChatFrame_SendTell = function(n) told[#told + 1] = n end
    S.Offer("Aki-Realm", "need food", NOW)
    assert(Tl.Call("service.invite_next", {}).ok)
    Tl.Click(1)
    assert(#invited == 0 and told[1] == "Aki-Realm", "a food asker never gets an invite")
    S.Offer("Bo-Realm", "pls portal to org", NOW)
    assert(Tl.Call("service.whisper_next", {}).ok)
    S.Offer("Cy-Realm", "water pls", NOW); S.Skip() -- head changes after the button was prepared
    Tl.Click(1)
    assert(#invited == 0 and #told == 1 and #S.List() == 1, "stale prepared button does nothing")
end

function T.test_failed_action_keeps_entry()
    local _, S = setup()
    _G.C_PartyInfo = { InviteUnit = function() error("boom") end }
    _G.ChatFrame_SendTell = function() error("nope") end
    S.Offer("Bo-Realm", "pls portal to org", NOW); S.Offer("Aki-Realm", "water pls", NOW)
    local ok, err = S.Act(NOW)
    assert(ok == nil and err and #S.List(NOW) == 2, "invite failure keeps the entry")
    S.Skip()
    ok, err = S.Act(NOW)
    assert(ok == nil and err and #S.List(NOW) == 1, "whisper failure keeps the entry")
end

function T.test_own_lines_skipped_and_full_name_key()
    local _, S = setup() -- the mock player is Torpor-Realm
    assert(not S.Offer("Torpor-Realm", "need water", NOW) and not S.Offer("Torpor", "need water", NOW), "own lines skipped")
    assert(S.Offer("Bo-RealmA", "need water", NOW) and S.Offer("Bo-RealmB", "need water", NOW))
    assert(#S.List(NOW) == 2, "same short name on two realms are two players")
    assert(S.Offer("Bo-RealmA", "need food", NOW + 1) and #S.List(NOW + 1) == 2 and S.List(NOW + 1)[2].kind == "food")
end

function T.test_refresh_on_combat_events_expiry_and_guildchat()
    local ns, S = setup()
    local en, texts = true, {}
    local function widget() return { Hide = function() end, Show = function() end, SetTexture = function() end,
        SetText = function(_, x) texts[#texts + 1] = x end, SetEnabled = function(_, b) en = b end } end
    S.view = { icon = widget(), text = widget(), act = widget(), skip = widget() }
    S.Offer("Bo-Realm", "pls portal to org", NOW)
    S.Refresh(); assert(en == true)
    combat = true; S.OnEvent("PLAYER_REGEN_DISABLED"); assert(en == false, "disabled when combat starts")
    combat = false; S.OnEvent("PLAYER_REGEN_ENABLED"); assert(en == true, "enabled when combat ends")
    _G.time = function() return NOW + S.TTL + 50 end
    S.Tick(100)
    assert(texts[#texts]:find("no asks"), "expired head leaves the strip")
end

function T.test_guildchat_refresh_refreshes_the_strip()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "Service", "GuildChat")
    local n = 0
    ns.Service.Refresh = function() n = n + 1 end
    ns.GuildChat.Refresh()
    assert(n == 1, "GC.Refresh calls Service.Refresh even before the page is built")
end

function T.test_guild_chat_feeds_queue_live_guild_only()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "Service", "GuildChat")
    ns.GuildChat.OnEvent("CHAT_MSG_GUILD", "pls portal to org", "Bo-Realm")
    ns.GuildChat.OnEvent("CHAT_MSG_OFFICER", "need water", "Cy")
    local l = ns.Service.List(NOW)
    assert(#l == 1 and l[1].name == "Bo", "officer chat is not read")
end
return T
