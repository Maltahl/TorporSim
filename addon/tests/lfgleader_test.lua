-- LFGLeader.lua (F415): leader applicant cards from whispers. Pure logic first (roles, slots, sort, templates, state), then the whisper
-- intake, the one-click actions, the strip in the Applicants panel and John's tools. Fake chat, fake clock.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW
local sent, invites

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function setup(o)
    o = o or {}
    Mock.reset()
    NOW = 5000
    sent, invites = {}, {}
    _G.print = function() end
    _G.time = function() return 1796799600 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return o.combat or false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return o.lockdown or false end }
    _G.GetPlayerInfoByGUID = function(g) local c = ({ g1 = "SHAMAN", g2 = "PRIEST", g3 = "WARRIOR", g4 = "MAGE", g5 = "PALADIN" })[g]; if c then return c, c, "", "", "", "x" end end
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "RoleRules", "RoleTools", "LFGCards", "LFGLeader")
    local L = ns.LFGLeader
    L.now = function() return NOW end
    L.send = function(text, to) sent[#sent + 1] = { text = text, to = to }; return true end
    L.invite = function(name) invites[#invites + 1] = name; return true end
    L.active = function() return true end
    L.dungeon = function() return "Deadmines" end
    L.provider = { dungeons = function() return { { n = "Deadmines", lv = "17-24" }, { n = "Sunken Temple", lv = "50-56" }, { n = "Blackrock Depths", lv = "52-60" } } end }
    return ns, L
end
local function whisper(L, text, who, guid) L.OnWhisper(text, who or "Aaa Bbb", guid or "g1") end

---------------------------------------------------------------- pure: role from text and spec
function T.test_role_from_text()
    local _, L = setup()
    eq(L.RoleFromText("hi can i join as tank?"), "tank")
    eq(L.RoleFromText("healer here, lvl 31"), "heal")
    eq(L.RoleFromText("can offheal if needed"), "heal")
    eq(L.RoleFromText("inv dps"), "dps")
    eq(L.RoleFromText("fire mage, inv"), "dps")
    eq(L.RoleFromText("hello"), nil)
    eq(L.RoleFromText("the tankard is empty"), nil, "whole words only")
end
function T.test_role_from_spec()
    local _, L = setup()
    eq(L.RoleFromSpec("PALADIN", "Protection"), "tank")
    eq(L.RoleFromSpec("PRIEST", "Holy"), "heal")
    eq(L.RoleFromSpec("MAGE", "Fire"), "dps")
    eq(L.RoleFromSpec("MAGE", nil), nil)
end
function T.test_level_from_text()
    local _, L = setup()
    eq(L.LevelFromText("lvl 38 ret pally"), 38)
    eq(L.LevelFromText("level 21 mage"), 21)
    eq(L.LevelFromText("33 hunter"), nil, "a bare number is not a level")
    eq(L.LevelFromText("lvl 99 x"), nil, "out of range")
end

---------------------------------------------------------------- pure: slots and sort
function T.test_slots_text_and_missing()
    local _, L = setup()
    local s = L.Slots({ tank = 1, heal = 1, dps = 3 }, { tank = 0, heal = 1, dps = 2 })
    eq(L.SlotText(s), "Tank 0/1, Heal 1/1, DPS 2/3")
    local m = L.Missing(s)
    eq(m.tank, true); eq(m.heal, nil); eq(m.dps, true)
    eq(L.Full(s), false)
    eq(L.Full(L.Slots({ tank = 1, heal = 1, dps = 3 }, { tank = 1, heal = 1, dps = 3 })), true)
    eq(L.SlotText(L.Slots({ tank = 1, heal = 1, dps = 3 }, { tank = 2, heal = 0, dps = 0 })), "Tank 1/1, Heal 0/1, DPS 0/3", "over-full is capped")
end
function T.test_sort_fills_missing_role_first_by_rank()
    local _, L = setup()
    local slots = L.Slots({ tank = 1, heal = 1, dps = 3 }, { tank = 0, heal = 1, dps = 2 })
    local cards = {
        { key = "a", role = "dps", t = 1, friend = true, score = 900 },
        { key = "b", role = "tank", tag = "can tank here", rank = 3, t = 5 },
        { key = "c", role = "tank", tag = "dedicated", rank = 1, t = 9 },
        { key = "d", role = "heal", tag = "healer", rank = 1, t = 2 },
        { key = "e", role = "dps", t = 3, guild = true },
        { key = "f", role = "dps", t = 4, score = 1500 },
    }
    local out = L.Sort(cards, slots)
    local ks = {}; for i, c in ipairs(out) do ks[i] = c.key end
    -- tank is missing: dedicated before can-tank; then the dps (still missing) friend, guild, score; healer slot is full: last
    eq(table.concat(ks, ","), "c,b,a,e,f,d")
end
function T.test_sort_after_role_friend_guild_score_then_oldest()
    local _, L = setup()
    local slots = L.Slots({ dps = 3 }, { dps = 0 })
    local out = L.Sort({
        { key = "old", role = "dps", t = 1 }, { key = "new", role = "dps", t = 9 },
        { key = "hi", role = "dps", t = 5, score = 2000 }, { key = "lo", role = "dps", t = 5, score = 1000 },
        { key = "gld", role = "dps", t = 7, guild = true }, { key = "fr", role = "dps", t = 8, friend = true } }, slots)
    local ks = {}; for i, c in ipairs(out) do ks[i] = c.key end
    eq(table.concat(ks, ","), "fr,gld,hi,lo,old,new")
end
function T.test_unknown_role_sorts_after_known_and_none_dropped()
    local _, L = setup()
    local slots = L.Slots({ tank = 1, dps = 3 }, { tank = 0, dps = 0 })
    local out = L.Sort({ { key = "u", t = 1 }, { key = "t", role = "tank", rank = 1, t = 2 } }, slots)
    eq(#out, 2); eq(out[1].key, "t")
end

---------------------------------------------------------------- pure: templates
function T.test_decline_template_polite_and_bounded()
    local _, L = setup()
    local t = L.DeclineText("tank")
    assert(#t > 10 and #t <= 255, "short polite line")
    assert(t:find("tank", 1, true), "names the role")
    assert(L.DeclineText("dps"):find("DPS", 1, true) or L.DeclineText("dps"):lower():find("dps", 1, true))
    local f = L.FullText()
    assert(#f <= 255 and f:lower():find("full", 1, true))
    L.SetTemplate("decline", "Sorry {role} is taken, thanks!")
    eq(L.DeclineText("heal"), "Sorry heal is taken, thanks!")
    L.SetTemplate("decline", string.rep("x", 300))
    assert(#L.DeclineText("tank") <= 255, "an over-long custom text falls back to the default")
end

---------------------------------------------------------------- whisper intake
function T.test_whisper_makes_one_card_with_role_class_and_name_privacy()
    local _, L = setup()
    L.provider.guild = function() return false end
    whisper(L, "inv tank lvl 38", "Cor Dem", "g3")
    local list = L.Cards()
    eq(#list, 1)
    eq(list[1].role, "tank"); eq(list[1].cls, "WARRIOR"); eq(list[1].level, 38)
    eq(L.Label(list[1]), "Non-guild Warrior", "non-guild by class")
    whisper(L, "and again", "Cor Dem", "g3")
    eq(#L.Cards(), 1, "one card per whisperer")
end
function T.test_guildmate_shown_by_name_and_friend_badge()
    local _, L = setup()
    L.provider.guild = function() return true end
    L.provider.friend = function() return true end
    L.provider.mark = function() return "like" end
    L.provider.score = function() return 1523 end
    whisper(L, "heal here", "Pri Est", "g2")
    local c = L.Cards()[1]
    eq(L.Label(c), "Pri Est"); eq(c.guild, true); eq(c.friend, true); eq(c.mark, "like"); eq(c.score, 1523)
    local line = L.Line(c)
    assert(line:find("Heal", 1, true) and line:find("GS 152", 1, true) and line:find("Friend", 1, true) and line:find("Liked", 1, true), line)
end
function T.test_role_tag_uses_role_rules()
    local _, L = setup()
    -- a shaman whispering tank in an open dungeon fills the slot; the same in a late dungeon is "tank?"
    L.provider.dungeons = function() return { { n = "Deadmines", lv = "17-24" }, { n = "Sunken Temple", lv = "50-56" }, { n = "Blackrock Depths", lv = "52-60" } } end
    L.dungeon = function() return "Deadmines" end
    whisper(L, "tank", "Sha Man", "g1")
    local c = L.Cards()[1]
    eq(c.role, "tank"); eq(c.tag, "can tank here"); eq(c.fills, true)
    L.Reset()
    L.dungeon = function() return "Blackrock Depths" end
    whisper(L, "tank", "Sha Man", "g1")
    c = L.Cards()[1]
    eq(c.tag, "tank?"); eq(c.fills, false)
end
function T.test_not_collected_when_no_post_or_listing()
    local _, L = setup()
    L.active = function() return false end
    whisper(L, "inv", "Aaa Bbb")
    eq(#L.Cards(), 0)
end
function T.test_secret_whisper_never_read_or_keyed()
    local _, L = setup()
    local s = Mock.SECRET
    assert(s ~= nil, "mock secret value")
    L.OnWhisper(s, "Aaa Bbb", "g1")
    L.OnWhisper("hi", s, "g1")
    eq(#L.Cards(), 0)
    eq(L.Unreadable(), 2, "counted, never shown by value")
end
function T.test_cap_and_age_sweep()
    local _, L = setup()
    for i = 1, 60 do L.OnWhisper("inv", "Name Num" .. i, "g1") end
    assert(#L.Cards() <= L.MAX)
    NOW = NOW + L.LIFE + 1
    eq(#L.Cards(), 0, "old whispers lapse")
end
function T.test_age_text()
    local _, L = setup()
    eq(L.AgeText(20), "now"); eq(L.AgeText(130), "2m"); eq(L.AgeText(7300), "2h")
end

---------------------------------------------------------------- actions: one click each, shared lock, never automatic
function T.test_invite_one_click_collapses_to_invited()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb")
    local c = L.Cards()[1]
    local ok = L.Invite(c.key)
    eq(ok, true); eq(#invites, 1); eq(invites[1], "Aaa Bbb"); eq(c.state, "invited")
    eq(L.Collapsed(c), true)
    NOW = NOW + 3
    local ok2, why = L.Invite(c.key)
    eq(ok2, nil); assert(why, "already answered has a reason"); eq(#invites, 1)
end
function T.test_two_clicks_inside_lock_second_refused()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb"); whisper(L, "inv", "Ccc Ddd", "g2")
    local a, b = L.Cards()[1], L.Cards()[2]
    eq(L.Invite(a.key), true)
    local ok, why = L.Invite(b.key)
    eq(ok, nil); assert(why:find("wait", 1, true), why); eq(#invites, 1)
    NOW = NOW + 2.5
    eq(L.Invite(b.key), true)
end
function T.test_no_invite_in_combat_or_lockdown()
    local _, L = setup({ combat = true })
    whisper(L, "inv", "Aaa Bbb")
    local ok, why = L.Invite(L.Cards()[1].key)
    eq(ok, nil); assert(why:find("combat", 1, true)); eq(#invites, 0)
    local _, L2 = setup({ lockdown = true })
    whisper(L2, "inv", "Aaa Bbb")
    eq(L2.Invite(L2.Cards()[1].key), nil); eq(#invites, 0)
    eq(L2.Decline(L2.Cards()[1].key), nil); eq(#sent, 0)
end
function T.test_decline_once_sends_template_then_collapses()
    local _, L = setup()
    whisper(L, "inv tank", "Aaa Bbb")
    L.have = function() return { tank = 1, heal = 0, dps = 0 } end -- the tank slot is filled: the role line fits
    local c = L.Cards()[1]
    eq(L.Decline(c.key), true)
    eq(#sent, 1); eq(sent[1].to, "Aaa Bbb"); assert(sent[1].text:lower():find("tank", 1, true))
    eq(c.state, "declined"); eq(L.Collapsed(c), true)
    NOW = NOW + 5
    eq(L.Decline(c.key), nil); eq(#sent, 1, "never a second decline")
    whisper(L, "pls?", "Aaa Bbb")
    eq(L.Cards()[1].state, "declined", "a new whisper does not reopen it")
    eq(#sent, 1)
end
function T.test_hold_pins_no_message_and_sorts_first_among_equals()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb"); whisper(L, "inv", "Ccc Ddd", "g2")
    local b = L.Cards()[2]
    eq(L.Hold(b.key), true); eq(#sent, 0); eq(#invites, 0)
    eq(b.state, "held")
    local slots = L.Slots({ dps = 3 }, { dps = 0 })
    eq(L.Sort(L.Cards(), slots)[1].key, b.key, "held cards stay on top")
    eq(L.Hold(b.key), true); eq(b.state, "new", "hold toggles")
end
function T.test_group_full_offers_reply_only_on_click()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb"); whisper(L, "inv", "Ccc Ddd", "g2")
    L.needs = function() return { tank = 0, heal = 0, dps = 1 } end
    L.have = function() return { tank = 0, heal = 0, dps = 1 } end
    eq(L.GroupFull(), true)
    eq(#sent, 0, "nothing sent on its own")
    local c = L.Cards()[1]
    eq(L.FullReply(c.key), true)
    eq(#sent, 1); assert(sent[1].text:lower():find("full", 1, true)); eq(c.state, "declined")
    NOW = NOW + 3
    eq(L.FullReply(c.key), nil, "once per person")
    L.have = function() return { tank = 0, heal = 0, dps = 0 } end
    eq(L.FullReply(L.Cards()[2].key), nil, "only offered when the group is full")
end
function T.test_invited_card_returns_when_invite_lapses()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb")
    local c = L.Cards()[1]
    L.Invite(c.key)
    NOW = NOW + L.INVITE_LAPSE + 1
    eq(L.Cards()[1].state, "new", "the invite lapsed")
end
function T.test_invited_card_gone_when_they_join()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb")
    L.Invite(L.Cards()[1].key)
    L.inGroup = function(name) return name == "Aaa Bbb" end
    eq(L.Cards()[1].state, "joined")
    eq(L.Collapsed(L.Cards()[1]), true)
end

---------------------------------------------------------------- slots from the group, F316 seam
function T.test_default_needs_five_man_and_seam_override()
    local _, L = setup()
    local n = L.Needs()
    eq(n.tank, 1); eq(n.heal, 1); eq(n.dps, 3)
    L.board = { needs = function() return { tank = 1, heal = 2, dps = 7 } end } -- F316 seam: the game's board listing, not built here
    n = L.Needs()
    eq(n.heal, 2); eq(n.dps, 7)
    L.board = nil
    L.SetNeeds({ tank = 2, heal = 1, dps = 2 })
    eq(L.Needs().tank, 2)
end
function T.test_have_counts_group_roles_by_assignment()
    local _, L = setup()
    L.members = function() return { { role = "tank" }, { role = "heal" }, { role = "dps" }, { role = nil } } end
    local h = L.Have()
    eq(h.tank, 1); eq(h.heal, 1); eq(h.dps, 2, "unassigned counts as damage")
end

---------------------------------------------------------------- the strip in the Applicants panel, John tools
function T.test_strip_folds_into_applicants_panel()
    local ns, L = setup()
    local C = ns.LFGCards
    ns.Consent.Set("lfgcards", true)
    _G.TorporSimCharDB.lfg = { on = true, share = {} }
    local function frame()
        local f = { scripts = {}, shown = true }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "SetShown" then return function(s, x) s.shown = x end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    ns.Theme.Button = function(_, label, _, fn) local b = frame(); b.text = label; b.click = fn; return b end
    ns.Theme.Text = function() return frame() end
    ns.Theme.C = { muted = {}, text = {}, gold = {} }
    local v = { body = frame(), chat = frame() }
    C.Mount(v)
    C.shown = true
    whisper(L, "inv tank lvl 30", "Aaa Bbb", "g3")
    C.Paint()
    assert(v.leadSlots, "slot line exists in the same panel")
    eq(v.leadSlots.text, "Tank 0/1, Heal 0/1, DPS 0/3")
    local r
    for _, row in ipairs(v.appRows) do if type(row.rec) == "table" and row.rec.key then r = row end end
    assert(r, "a whisper card row")
    assert(r.text.text:find("Non-guild Warrior", 1, true), r.text.text)
    assert(r.hold and r.inv and r.dec)
    r.inv.click()
    eq(#invites, 1)
    NOW = NOW + 3
    C.Paint()
    assert(r.text.text:find("invited", 1, true), "collapsed row says invited: " .. tostring(r.text.text))
end
function T.test_john_tools_read_only_and_no_names()
    local ns, L = setup()
    whisper(L, "inv tank", "Aaa Bbb", "g3"); whisper(L, "heal pls", "Ccc Ddd", "g2")
    local reg = ns.Tools.reg
    assert(reg["lfg.summarise_applicants"] and reg["lfg.recommend"])
    eq(reg["lfg.summarise_applicants"].kind, "read"); eq(reg["lfg.recommend"].kind, "read")
    local call = ns.Tools.Call("lfg.summarise_applicants", {})
    assert(call.ok, call.err)
    local s = call.r
    eq(s.slots, "Tank 0/1, Heal 0/1, DPS 0/3"); eq(s.n, 2)
    local blob = ns.Json.Encode and ns.Json.Encode(s) or tostring(s.slots)
    assert(not blob:find("Aaa", 1, true) and not blob:find("Bbb", 1, true), "no whisperer names in John's result")
    local r = ns.Tools.Call("lfg.recommend", {}).r
    assert(#r.picks >= 1 and r.picks[1].reason, "a pick with a reason")
    eq(#invites, 0); eq(#sent, 0)
end

---------------------------------------------------------------- DM strip and friends badge (read-only text, the clicks stay on the card)
function T.test_dm_strip_and_friend_badge_text()
    local _, L = setup()
    assert(L.StripFor("Aaa Bbb") == nil, "no card, no strip")
    whisper(L, "inv tank lvl 30", "Aaa Bbb", "g3")
    local s = L.StripFor("Aaa Bbb")
    assert(s and s:find("Tank", 1, true) and s:find("Applicants", 1, true), s)
    assert(not s:find("Aaa", 1, true), "non-guild name stays out of the strip")
    eq(L.StripFor("aaa bbb") ~= nil, true, "case-insensitive")
    eq(L.Badge("Aaa Bbb"), "whispered your group")
    eq(L.Badge("Zzz Yyy"), nil)
    L.Invite(L.Cards()[1].key)
    eq(L.Badge("Aaa Bbb"), nil, "answered cards drop the badge")
end

---------------------------------------------------------------- review round 1
function T.test_hold_survives_for_f197_application()
    local ns, L = setup()
    local C = ns.LFGCards
    C.Applicants = function() return { { id = "n1", from = "Zed Zed", cls = "MAGE", t = 1, state = "new", roles = "dps" } } end
    local k = L.All()[1].key
    eq(L.Hold(k), true)
    eq(L.All()[1].state, "held", "held survives the rebuild")
    eq(L.Hold(k), true)
    eq(L.All()[1].state, "new", "toggles back")
end
function T.test_consent_hint_and_more_line_and_row_layout()
    local ns, L = setup()
    local C = ns.LFGCards
    local function frame()
        local f = { shown = true, pts = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "SetShown" then return function(s, x) s.shown = x end end
            if k == "SetPoint" then return function(s, ...) s.pts[#s.pts + 1] = { ... } return s end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    ns.Theme.Button = function(_, label, _, fn) local b = frame(); b.click = fn; return b end
    ns.Theme.Text = function() return frame() end
    ns.Theme.C = { muted = {}, text = {}, gold = {} }
    local v = { body = frame(), chat = frame() }
    C.Mount(v); C.shown = true
    C.Paint()
    assert(v.appHelp.text:find("Settings > Privacy", 1, true), "consent hint when cards are off: " .. tostring(v.appHelp.text))
    local helpY = v.appHelp.pts[1][#v.appHelp.pts[1]]
    local rowY = v.appRows[1].pts[1][#v.appRows[1].pts[1]]
    assert(rowY < helpY - 12, "row 1 sits below the help line")
    ns.Consent.Set("lfgcards", true); _G.TorporSimCharDB.lfg = { on = true, share = {} }
    for i = 1, 14 do whisper(L, "inv", "Nam Num" .. i, "g1") end
    C.Paint()
    assert(v.appHelp.text:find("+4 more", 1, true), v.appHelp.text)
end
function T.test_collapsed_last_and_read_only_lookup_with_realm_key()
    local _, L = setup()
    whisper(L, "inv", "Aaa Bbb"); whisper(L, "inv", "Ccc Ddd", "g2")
    L.Invite(L.Cards()[1].key)
    eq(L.All()[2].state, "invited", "answered cards sort last")
    assert(L.StripFor("Ccc-Ddd") ~= nil, "name-realm style finds the card")
end
function T.test_neutral_decline_when_role_still_missing()
    local _, L = setup()
    whisper(L, "inv tank", "Aaa Bbb", "g3")
    L.Decline(L.Cards()[1].key)
    assert(not sent[1].text:lower():find("full on", 1, true), sent[1].text)
end

function T.test_reset_clears_hold_on_f197_card()
    local ns, L = setup()
    ns.LFGCards.Applicants = function() return { { id = "n1", from = "Zed Zed", cls = "MAGE", t = 1, state = "new", roles = "dps" } } end
    L.Hold(L.All()[1].key)
    eq(L.All()[1].state, "held")
    L.Reset()
    eq(L.All()[1].state, "new", "Reset clears held")
    eq(rawget(_G, "heldIds"), nil, "no global written")
end

return T
