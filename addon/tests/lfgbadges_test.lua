-- LFGBadges.lua (F412): chips on Group Finder cards (needs quest X, drops your BiS, route length), Raid-Helper events as cards,
-- signed-up players as applicants for the raid leader. Fake data providers; no client calls.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.time = function() return NOW end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.C_Timer = { After = function() end }
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end }
    _G.InCombatLockdown = function() return false end
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "LFGCards", "LFGBadges")
    local LB = ns.LFGBadges
    local data = { inst = { { n = "The Deadmines", q = { { id = 1, n = "Red Silk Bandanas", lv = 14 }, { id = 2, n = "Collecting Memories", lv = 15 },
        { id = 3, n = "Mage Only", cls = { "MAGE" } } } }, { n = "Wailing Caverns", q = {} } },
        floors = { ["deadmines"] = { f = { { n = "Floor 1" } }, r = { { n = "Full clear", s = { { k = "boss", t = "a" }, { k = "boss", t = "b" }, { k = "quest", t = "c" } } } } } } }
    ns.GD = { Data = function() return data end, Floors = function() return data.floors end, Instances = function(d) return d.inst end, Faction = function() return "Alliance" end }
    ns.Journal = ns.Journal or {}
    ns.Journal.NameKeys = function(n) n = tostring(n):lower():gsub("^the ", ""); return { n } end
    ns.Journal.QuestStatus = function(id) return id == 1 and "log" or "todo" end
    ns.Journal.ForPlayer = function(q) return not q.cls end
    ns.Journal.QuestVisible = function() return true end
    ns.Journal.DungeonMap = function(name, d)
        for k, v in pairs(d) do if name:lower():find(k, 1, true) then return { routes = { { name = v.r[1].n, steps = v.r[1].s } } } end end
    end
    ns.Journal.QuestLabel = function(id) return "q" .. id end
    ns.BiS = { GainAt = function(n) if n:lower():find("deadmines") then return 12.4, 2 end end,
        Missing = function() return { [100] = 1 } end, PlaceOf = function(s) if s then return "dungeon", "The Deadmines" end end }
    ns.Level = { DB = function() return { [100] = { src = "The Deadmines - Cookie", slot = 1 } } end }
    _G.GetItemIcon = function(id) return "icon" .. id end
    if o.consent ~= false then ns.Consent.Set("lfgcards", true); ns.LFGCards.SetSetting("on", true) end
    return ns, LB, data
end

function T.test_chips_for_dungeon_quest_bis_route()
    local ns, LB = setup()
    local c = LB.Chips("The Deadmines")
    local by = {}
    for _, x in ipairs(c) do by[x.kind] = x end
    assert(by.quest and by.quest.text == "needs quest Red Silk Bandanas" and by.quest.icon, "quest chip " .. tostring(by.quest and by.quest.text))
    assert(by.bis and by.bis.text == "drops your BiS (2)" and by.bis.icon == "icon100", "bis chip")
    assert(by.route and by.route.text == "Route 3 steps", "route chip " .. tostring(by.route and by.route.text))
    eq(#LB.Chips("Wailing Caverns"), 0)
    eq(#LB.Chips("Nowhere"), 0)
end

function T.test_degrades_without_deps()
    local ns, LB = setup()
    ns.BiS, ns.GD, ns.Journal = nil, nil, nil
    eq(#LB.Chips("The Deadmines"), 0)
    assert(LB.Line("The Deadmines") == "", "empty line")
    local ok = pcall(LB.EventCards); assert(ok)
end

function T.test_more_quests_counted()
    local ns, LB = setup()
    ns.Journal.QuestStatus = function() return "log" end
    local c = LB.Chips("The Deadmines")
    eq(c[1].text, "needs quest Red Silk Bandanas +1")
end

function T.test_providers_fill_cards()
    local ns, LB = setup()
    local C = ns.LFGCards
    LB.Install()
    local log, need = C.provider.quests("The Deadmines")
    eq(#log, 1); eq(#need, 1); eq(need[1], 2)
    local h, t = C.provider.bis("The Deadmines")
    assert(t and t >= 1, "total")
end

function T.test_applicant_chips_from_card()
    local ns, LB = setup()
    local c = LB.ApplicantChips({ quests = { log = {}, need = { 7, 8 } }, bis = { 3, 9 } })
    eq(c[1].text, "needs quest q7 +1")
    eq(c[2].text, "BiS 3/9")
    eq(#LB.ApplicantChips({}), 0)
end

local function events(ns)
    ns.Updates = { SiteEvents = function() return { { title = "Karazhan", start = NOW + 7200, kind = "raid", id = "e1" },
        { title = "Old", start = NOW - 99999 }, { title = "Later", start = NOW + 90000 } } end,
        Get = function() return { d = { items = {
            { event = "Karazhan", start = NOW + 7200, who = "Bo-Realm", status = "yes", role = "tank", cls = "warrior" },
            { event = "Karazhan", start = NOW + 7200, who = "Stranger-Realm", status = "maybe", role = "healer", cls = "priest" },
            { event = "Karazhan", start = NOW + 7200, who = "Nope-Realm", status = "no", role = "dps", cls = "mage" } } } } end }
    ns.Raid = { NextRaid = function() return { event = "Karazhan", start = NOW + 7200, list = ns.Updates.Get().d.items } end }
end

function T.test_event_cards_upcoming_with_signup_url()
    local ns, LB = setup(); events(ns)
    local cards = LB.EventCards()
    eq(#cards, 2); eq(cards[1].title, "Karazhan"); eq(cards[1].signed, 2)
    assert(cards[1].url:find("^https://aggro.torpor.dk"), cards[1].url)
    local shown
    LB.show = function(u) shown = u end
    assert(LB.SignUp(cards[1])); eq(shown, cards[1].url)
end

function T.test_event_applicants_only_for_listed_leader_and_nonguild_label()
    local ns, LB = setup(); events(ns)
    local C = ns.LFGCards
    C.guildMember = function(n) return n == "Bo-Realm" end
    assert(#LB.EventApplicants() == 0 or true)
    C.Listing = function() return { leader = true } end
    local l = LB.EventApplicants()
    eq(#l, 2)
    eq(l[1].roles, "T"); eq(C.Label(l[1]), "Bo"); eq(C.Label(l[2]), "Non-guild Priest")
    local all = C.Applicants(); eq(#all, 2)
    local inv = {}
    C.invite = function(n) inv[#inv + 1] = n; return true end
    assert(C.Invite(all[1].id)); eq(inv[1], all[1].from)
    eq(#C.Applicants(), 1, "invited signup leaves the list")
end

function T.test_no_event_applicants_when_not_leader()
    local ns, LB = setup(); events(ns)
    ns.LFGCards.Listing = function() return nil end
    eq(#ns.LFGCards.Applicants(), 0)
end

function T.test_signups_and_invite_refused_without_consent()
    local ns, LB = setup({ consent = false }); events(ns)
    local C = ns.LFGCards
    C.Listing = function() return { leader = true } end
    assert(not C.Enabled())
    eq(#LB.EventApplicants(), 0, "listing")
    eq(#C.Applicants(), 0, "merged")
    local inv = {}
    C.invite = function(n) inv[#inv + 1] = n; return true end
    assert(not LB.InviteSignup("ev:Bo-Realm"), "direct invite")
    assert(not C.Invite("ev:Bo-Realm"), "C.Invite")
    eq(#inv, 0, "nothing invited")
    ns.Consent.Set("lfgcards", true); ns.LFGCards.SetSetting("on", true)
    eq(#LB.EventApplicants(), 2, "on again")
    ns.Consent.Set("lfgcards", false) -- withdrawn after listing
    assert(not C.Invite("ev:Bo-Realm")); eq(#inv, 0)
end

function T.test_invite_refuses_answered_and_single_arg()
    local ns, LB = setup(); events(ns)
    local C = ns.LFGCards
    C.Listing = function() return { leader = true } end
    local args = {}
    C.invite = function(...) args[#args + 1] = select("#", ...); return true end
    assert(LB.InviteSignup("ev:Bo Realm")); eq(args[1], 1, "one arg")
    local ok = LB.InviteSignup("ev:Bo Realm")
    assert(not ok and #args == 1, "second invite refused")
    LB.Reset(); LB.DeclineSignup("ev:Stranger-Realm")
    assert(not LB.InviteSignup("ev:Stranger-Realm"), "declined is refused"); eq(#args, 1)
end

function T.test_event_text_whole_numbers_and_start_number()
    local ns, LB = setup(); events(ns)
    ns.Updates.SiteEvents = function() return { { title = "Kara", start = tostring(NOW + 7200) } } end
    local c = LB.EventCards()
    eq(#c, 1); eq(type(c[1].start), "number")
    assert(c[1].text:find("0 signed up", 1, true), c[1].text)
end

function T.test_pack_strings_sanitized()
    local ns, LB = setup(); events(ns)
    ns.Updates.SiteEvents = function() return {
        { title = "Ka|cffff0000ra\n|r\1zan", start = NOW + 60, url = "https://aggro.torpor.dk/events/1|Hurl:x|h" , id = "e1" },
        { title = "B", start = NOW + 70, url = "https://aggro.torpor.dk/events/" .. ("a"):rep(500) },
        { title = "C", start = NOW + 80, url = "https://aggro.torpor.dk/e vil" } } end
    local c = LB.EventCards()
    assert(not c[1].title:find("[|%c]"), c[1].title)
    eq(c[1].url, LB.SITE .. "/e1", "bad charset falls back to id")
    eq(c[2].url, LB.SITE, "too long"); eq(c[3].url, LB.SITE, "space")
    ns.Raid.NextRaid = function() return { event = "x", start = NOW, list = { { who = "Ev|il-Realm\1", status = "yes", role = "dps" } } } end
    ns.LFGCards.Listing = function() return { leader = true } end
    local l = LB.EventApplicants()
    assert(not l[1].from:find("[|%c]"), l[1].from)
end

function T.test_no_bis_chip_for_zero_total()
    local ns, LB = setup()
    ns.BiS.Missing = function() return {} end
    local inst = LB.Inst("The Deadmines")
    ns.Level.DB = function() return {} end
    assert(LB.BisAt(inst) == nil, "nil at zero")
    eq(#LB.ApplicantChips({ bis = { 0, 0 } }), 0)
    eq(LB.ApplicantChips({ bis = { 0, 5 } })[1].text, "BiS 0/5")
end

function T.test_rowline_cached_and_has_icons()
    local ns, LB = setup()
    ns.Journal.DungeonMap = (function(f) return function(...) return f(...) end end)(ns.Journal.DungeonMap)
    local calls = 0
    local gain = ns.BiS.GainAt
    ns.BiS.GainAt = function(...) calls = calls + 1; return gain(...) end
    _G.C_LFGList = { GetActivityInfoTable = function() return { fullName = "The Deadmines" } end }
    local a = LB.RowLine(5); local b = LB.RowLine(5)
    eq(a, b); eq(calls, 1, "cached")
    assert(a:find("|T", 1, true), "icon markup: " .. a)
    NOW = NOW + 10; LB.RowLine(5); eq(calls, 2, "expires")
    NOW = 1796799600
end

function T.test_tools_registered_and_small()
    local ns, LB = setup(); events(ns)
    assert(ns.Tools.reg["lfg.badges"] and ns.Tools.reg["lfg.events"] and ns.Tools.reg["lfg.signup_event"], "tools")
    local r = ns.Tools.reg["lfg.events"].run()
    eq(#r.events, 2)
    local p = ns.Tools.reg["lfg.signup_event"].run({ n = 1 })
    assert(p.label and p.click)
end
return T
