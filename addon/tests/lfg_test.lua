-- LFGChat.lua (F052): the chat bulletin "Looking now" and the saved groups "Run again". Pure parser + memory-only list + the
-- click rules. Specs: group-finder-bulletin.md 6, lfg-listings.md 4, lfg-actions.md 2 (clean room). Fake clock, fake chat.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local clock, BASE = 0, 1796799600
local sent, tells, invites, joined

local INST = {
    { n = "Ragefire Chasm", lo = 13, hi = 18 }, { n = "Wailing Caverns", lo = 15, hi = 25 }, { n = "The Deadmines", lo = 18, hi = 24 },
    { n = "Shadowfang Keep", lo = 22, hi = 30 }, { n = "Blackfathom Deeps", lo = 24, hi = 32 },
    { n = "Scarlet Monastery: Graveyard", lo = 26, hi = 36 }, { n = "Scarlet Monastery: Library", lo = 29, hi = 39 },
    { n = "Scarlet Monastery: Armory", lo = 32, hi = 42 }, { n = "Scarlet Monastery: Cathedral", lo = 35, hi = 45 },
    { n = "Blackrock Depths", lo = 52, hi = 60 }, { n = "Dire Maul: East", lo = 55, hi = 60 }, { n = "Dire Maul: West", lo = 57, hi = 60 },
    { n = "Onyxia's Lair", lo = 60, hi = 60, raid = true },
    -- the five raids Forever does not have: present in the data on purpose, must never show up
    { n = "Molten Core", lo = 60, hi = 60, raid = true }, { n = "Blackwing Lair", lo = 60, hi = 60, raid = true },
    { n = "Zul'Gurub", lo = 60, hi = 60, raid = true }, { n = "Ruins of Ahn'Qiraj", lo = 60, hi = 60, raid = true },
    { n = "Temple of Ahn'Qiraj", lo = 60, hi = 60, raid = true },
}

local function setup(o)
    o = o or {}
    Mock.reset()
    clock = 0
    sent, tells, invites, joined = 0, {}, {}, {}
    _G.GetTime = function() return clock end
    _G.time = function() return BASE + math.floor(clock) end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.SendChatMessage = function() sent = sent + 1 end
    _G.ChatFrame_SendTell = function(n) tells[#tells + 1] = n end
    _G.InviteUnit = function(n) invites[#invites + 1] = n end
    _G.C_PartyInfo = nil
    _G.JoinPermanentChannel = function(n) joined[#joined + 1] = n end
    _G.UnitLevel = function() return o.level or 34 end
    _G.UnitName = function(u) if u == "player" then return "Me", "Self" end end
    _G.UnitGUID = function() return "Player-me" end
    _G.IsInGroup = function() return o.grouped or false end
    _G.GetNumGroupMembers = function() return o.members or 1 end
    _G.UnitIsGroupLeader = function() return o.leader ~= false end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return o.lockdown or false end,
        GetChannelShortcutForChannelID = function() return "LookingForGroup" end }
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.GetPlayerInfoByGUID = function(g) if g == "Player-1" then return "Priest", "PRIEST" end end
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "QoL", "LFGChat")
    local L = ns.LFG
    L.SetInstances(INST)
    if not o.off then L.Set("on", true) end
    return ns, L
end
local function chat(L, text, who, base, guid, id)
    L.OnEvent("CHAT_MSG_CHANNEL", text, who, "", "", "", "", 0, 0, base or "LookingForGroup", 0, id, guid)
end
local function cats(e) local t = {}; for _, c in ipairs(e.cats) do t[#t + 1] = c end; table.sort(t); return table.concat(t, ",") end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_basic_lfm_line_categorised()
    local _, L = setup()
    chat(L, "LF2M SFK need heal", "Aki Bear")
    local l = L.List()
    eq(#l, 1); eq(l[1].who, "Aki Bear"); eq(cats(l[1]), "Shadowfang Keep"); assert(l[1].need.heal and not l[1].need.tank, "heal needed")
end

function T.test_lf1m_variant_matches_and_plural()
    local _, L = setup()
    chat(L, "lf1m tank wc", "Aki Bear")
    local e = L.List()[1]
    eq(cats(e), "Wailing Caverns"); assert(e.need.tank, "tank needed")
    chat(L, "LFM rfc2 runs", "Bo Wolf")
    eq(#L.List(), 2); eq(cats(L.Get("Bo Wolf")), "Ragefire Chasm")
end

function T.test_item_link_not_a_dungeon()
    local _, L = setup()
    chat(L, "WTS |cff0070dd|Hitem:123:0|h[Scarlet Robe]|h|r", "Aki Bear")
    eq(#L.List(), 0, "blocked")
    chat(L, "LFM tank |Hitem:5:0|h[Wailing Caverns Cloak]|h for rfc", "Bo Wolf")
    eq(cats(L.Get("Bo Wolf")), "Ragefire Chasm", "the item's name is not the dungeon")
end

function T.test_merge_followup_within_10s_and_one_live_post()
    local _, L = setup()
    chat(L, "lfm wc", "Aki Bear"); clock = 4
    chat(L, "need healer", "Aki Bear"); clock = 5
    chat(L, "need healer", "Aki Bear") -- an identical repeat is not added
    local e = L.Get("Aki Bear")
    eq(#e.text, 2, "two lines"); eq(e.first, BASE); eq(e.last, BASE + 5)
    clock = 30
    chat(L, "lfm sfk", "Aki Bear") -- one live post per person: the newer post replaces the older categories
    eq(#L.List(), 1); eq(cats(L.List()[1]), "Shadowfang Keep"); eq(#L.List()[1].text, 1)
    clock = 31; chat(L, "tank pls", "Aki Bear")
    assert(#L.Get("Aki Bear").text == 2 and L.Get("Aki Bear").first == BASE + 30)
end

function T.test_first_name_only_rejected_and_guid_cache()
    local _, L = setup()
    chat(L, "lfm wc", "Aki")
    eq(#L.List(), 0, "bare first name is no identity")
    chat(L, "lfm wc", "Aki Bear", nil, "Player-9")
    clock = 40; chat(L, "lfm sfk", "Aki", nil, "Player-9") -- a later first-name-only line with a known guid uses the cached full name
    eq(#L.List(), 1); eq(L.List()[1].who, "Aki Bear"); eq(cats(L.List()[1]), "Shadowfang Keep")
end

function T.test_guid_wins_over_name()
    local _, L = setup()
    chat(L, "lfm wc", "Aki Bear", nil, "Player-9"); clock = 40
    chat(L, "lfm sfk", "Aki-Bear", nil, "Player-9")
    eq(#L.List(), 1)
    chat(L, "lfm wc", "Aki Bear", nil, "Player-10") -- two people sharing a name key but with different guids never merge
    eq(#L.List(), 2)
end

function T.test_own_lines_hidden_but_kept_for_your_post()
    local _, L = setup()
    chat(L, "lfm wc", "Me Self")
    eq(#L.List(), 0); assert(L.MyPost() and L.MyPost().who == "Me Self")
    chat(L, "lfm sfk", "Other Name", nil, "Player-me")
    eq(#L.List(), 0, "own guid")
end

function T.test_secret_lockdown_short_and_unwatched_dropped()
    local _, L = setup()
    chat(L, "SECRET", "Aki Bear"); chat(L, "lfm wc", "SECRET"); chat(L, "lfm wc", "Aki Bear", "SECRET")
    chat(L, "lfm wc", "Aki Bear", nil, "SECRET")
    chat(L, "lfm", "Aki Bear")
    chat(L, "lfm wc", "Aki Bear", "Trade")
    eq(#L.List(), 0)
    local _, L2 = setup({ lockdown = true })
    chat(L2, "lfm wc", "Aki Bear"); eq(#L2.List(), 0)
    local _, L3 = setup({ off = true })
    chat(L3, "lfm wc", "Aki Bear"); eq(#L3.List(), 0, "off by default parses nothing")
end

function T.test_channels_by_base_name()
    local _, L = setup()
    chat(L, "lfm wc tank", "Aki Bear", "World")
    chat(L, "lfm wc heal", "Bo Wolf", "world")
    chat(L, "lfm wc dps", "Cy Fox", "General")
    eq(#L.List(), 2, "LFG channel by its shortcut name, World by name, General not watched")
    eq(L.Channels()[1], "lookingforgroup")
end

function T.test_f261_hidden_line_never_parsed()
    local ns, L = setup()
    ns.QoL.SpamFilter = function(_, _, msg) return msg:find("cheap") ~= nil end
    chat(L, "lfm wc cheap", "Aki Bear", nil, nil, 77)
    chat(L, "lfm wc", "Bo Wolf", nil, nil, 78)
    eq(#L.List(), 1); eq(L.List()[1].who, "Bo Wolf")
end

function T.test_expiry_hide_then_delete()
    local _, L = setup()
    chat(L, "lfm wc", "Aki Bear")
    clock = 149; eq(#L.List(), 1)
    clock = 151; eq(#L.List(), 0, "hidden after 150 s"); assert(L.Get("Aki Bear"), "still there")
    clock = 451; L.Sweep(); assert(L.Get("Aki Bear") == nil, "deleted at 3x")
    L.Set("timeout", 5); eq(L.Timeout(), 30, "minimum 30 s")
    chat(L, "lfm wc", "Bo Wolf"); clock = 481; eq(#L.List(), 1); clock = 482; eq(#L.List(), 0)
end

function T.test_multiwing_and_dm_by_level()
    local _, L = setup({ level = 34 })
    chat(L, "lfm SM", "Aki Bear")
    eq(cats(L.Get("Aki Bear")), "Scarlet Monastery: Library", "level 34: the wing whose band centre is closest")
    chat(L, "lfm sm armory", "Bo Wolf")
    eq(cats(L.Get("Bo Wolf")), "Scarlet Monastery: Armory", "a named wing wins")
    L.NoteLevel("Cy Fox", 22); L.NoteLevel("Di Owl", 52)
    chat(L, "lfm dm", "Cy Fox"); chat(L, "lfm dm", "Di Owl")
    eq(cats(L.Get("Cy Fox")), "The Deadmines"); eq(cats(L.Get("Di Owl")), "Dire Maul: East")
end

function T.test_excluded_raids_never_appear()
    local ns, L = setup()
    for i, t in ipairs({ "lfm mc 40", "LF BWL raid", "lfm zg", "lfm zul'gurub", "lfm aq20", "lfm aq40 tank", "lfm ruins of ahn'qiraj",
        "lfm temple of ahn qiraj", "lfm molten core", "lfm blackwing lair" }) do chat(L, t, "Aki Bear" .. string.rep("x", i)) end
    eq(#L.List(), 0)
    chat(L, "lfm ony 40", "Bo Wolf"); eq(cats(L.Get("Bo Wolf")), "Onyxia's Lair", "Onyxia is fine")
    for _, i in ipairs(L.Instances()) do
        for _, bad in ipairs({ "molten", "blackwing", "gurub", "qiraj" }) do assert(not i.n:lower():find(bad), i.n) end
    end
end

function T.test_role_needed_vs_offered_and_class()
    local _, L = setup()
    chat(L, "LFM wc need tank and healer, 2 dps", "Aki Bear")
    local e = L.Get("Aki Bear")
    assert(e.need.tank and e.need.heal and e.need.dps and next(e.offer) == nil, "needed")
    chat(L, "lfg wc healer holy priest", "Bo Wolf", nil, "Player-1")
    e = L.Get("Bo Wolf")
    assert(e.offer.heal and next(e.need) == nil, "offered"); eq(e.class, "PRIEST", "class from the readable guid")
    chat(L, "lfm sfk need mage or warlock", "Cy Fox")
    e = L.Get("Cy Fox"); assert(e.wantClass.MAGE and e.wantClass.WARLOCK, "class words wanted")
end

function T.test_travel_and_other_buckets()
    local _, L = setup()
    chat(L, "warlock summon at the stones", "Aki Bear")
    eq(L.Get("Aki Bear").cats[1], "travel")
    chat(L, "lfm anything fun", "Bo Wolf")
    eq(L.Get("Bo Wolf").cats[1], "other")
    chat(L, "nice weather today", "Cy Fox", "World")
    assert(L.Get("Cy Fox") == nil, "no marker: dropped")
    chat(L, "lfm guild recruiting wc", "Di Owl"); assert(L.Get("Di Owl") == nil, "block word")
end

function T.test_list_filters_count_and_order()
    local _, L = setup({ level = 20 })
    chat(L, "lfm sfk", "Aki Bear"); clock = 1
    chat(L, "lfm rfc", "Bo Wolf"); clock = 2
    chat(L, "lfm wc", "Cy Fox"); clock = 3
    chat(L, "lfm brd", "Di Owl")
    local names = {}
    for _, e in ipairs(L.List()) do names[#names + 1] = e.who end
    eq(table.concat(names, ","), "Bo Wolf,Cy Fox,Aki Bear,Di Owl", "dungeon level order")
    names = {}
    for _, e in ipairs(L.List({ band = true })) do names[#names + 1] = e.who end
    eq(table.concat(names, ","), "Bo Wolf,Cy Fox,Aki Bear", "within 5 levels of me")
    eq(L.Count("Wailing Caverns"), 1); eq(L.Count("Scarlet Monastery"), 0)
    eq(#L.List({ cat = "Shadowfang Keep" }), 1)
    clock = 4; chat(L, "lfm sm", "Ed Cat"); L.NoteLevel("Ed Cat", 30)
    chat(L, "lfm sm library", "Fy Elk"); eq(L.Count("Scarlet Monastery"), 2, "a parent counts every wing")
end

function T.test_shared_action_lock_and_whisper_never_sends()
    local _, L = setup()
    chat(L, "lfm wc", "Aki Bear"); chat(L, "lfm sfk", "Bo Wolf")
    assert(L.Invite("Aki Bear")); clock = 1
    assert(not L.Whisper("Bo Wolf"), "inside the 2 s lock"); eq(#tells, 0)
    clock = 2.1
    assert(L.Whisper("Bo Wolf")); eq(#tells, 1); eq(tells[1], "Bo Wolf"); eq(sent, 0, "never sends chat")
    eq(#invites, 1); eq(invites[1], "Aki Bear")
    clock = 3; assert(L.Whisper("Bo Wolf"), "a whisper only opens the box: no lock of its own"); 
    local _, L2 = setup({ combat = true }); chat(L2, "lfm wc", "Aki Bear")
    assert(not L2.Invite("Aki Bear"), "not in combat"); eq(#invites, 0)
    local _, L3 = setup({ grouped = true, leader = false }); chat(L3, "lfm wc", "Aki Bear")
    assert(not L3.Invite("Aki Bear"), "grouped and not the leader"); eq(#invites, 0)
end

local function runs(ns)
    local k = ns.CharKey()
    _G.TorporSimDB.chars = { [k] = { runs = {
        { id = "1", inst = "The Deadmines", when = BASE - 7200, size = 5, slots = {
            { name = "Me", me = true, class = "SHAMAN", guild = true },
            { name = "Aki", full = "Aki Bear", class = "WARRIOR", guild = true },
            { name = "Zed", full = "Zed Stranger", class = "MAGE", guild = false },
            { name = "Old", class = "ROGUE", guild = false } } },
        { id = "2", inst = "Onyxia's Lair", when = BASE - 100, size = 40, raid = true, slots = { { name = "Me", me = true } } },
        { id = "3", inst = "Wailing Caverns", when = BASE - 50, size = 5, slots = {
            { name = "Me", me = true }, { name = "Cy", full = "Cy Fox", class = "DRUID", guild = true } } },
    } } }
end

function T.test_saved_groups_from_runs_privacy_masked()
    local ns, L = setup()
    runs(ns)
    local g = L.SavedGroups()
    eq(#g, 2, "five-man runs only"); eq(g[1].inst, "Wailing Caverns", "newest first"); eq(g[2].inst, "The Deadmines")
    local m = g[2].members
    eq(#m, 3, "not me")
    eq(m[1].label, "Aki"); eq(m[2].label, "Non-guild Mage", "non-guild players only as class"); eq(m[3].label, "Non-guild Rogue")
    assert(m[1].full == "Aki Bear" and m[2].full == "Zed Stranger" and m[3].full == nil, "no full name: not invitable")
    local blob = ""
    for _, x in ipairs(L.SavedGroupLines()) do blob = blob .. x end
    assert(not blob:find("Zed") and not blob:find("Stranger") and blob:find("Non-guild Mage", 1, true), blob)
end

function T.test_run_again_one_invite_per_click_paced_and_stops_when_full()
    local ns, L = setup({ members = 1 })
    runs(ns)
    local mem = 1
    _G.GetNumGroupMembers = function() return mem end
    _G.IsInGroup = function() return mem > 1 end
    local g = L.SavedGroups()[2]
    local r = L.InviteNext(g); eq(r, "Aki Bear"); eq(#invites, 1)
    local r2, why = L.InviteNext(g); assert(r2 == nil and why == "wait", "one invite per click / 1.5 s"); eq(#invites, 1)
    clock = 1.6; mem = 2
    eq(L.InviteNext(g), "Zed Stranger"); eq(#invites, 2)
    clock = 3.2; mem = 5
    local r3, why3 = L.InviteNext(g); assert(r3 == nil and why3 == "full"); eq(#invites, 2)
    mem = 2; _G.UnitInParty = function(n) return n == "Aki" end
    clock = 5
    local g1 = L.SavedGroups()[2]
    assert(L.InviteNext(g1) ~= "Aki Bear", "members already in the party are skipped")
end

function T.test_join_channel_only_on_click()
    local _, L = setup()
    eq(#joined, 0, "never at load or on chat")
    chat(L, "lfm wc", "Aki Bear"); eq(#joined, 0)
    assert(L.JoinChannel()); eq(joined[1], "LookingForGroup")
end

function T.test_no_glyphs_in_rows()
    local ns, L = setup()
    chat(L, "lfm wc tank \226\156\147 \226\137\136 \226\134\146", "Aki Bear")
    runs(ns)
    local blob = ""
    for _, x in ipairs(L.Rows()) do blob = blob .. x.name .. x.sub .. x.age .. table.concat(x.tip, "") end
    for _, x in ipairs(L.SavedGroupLines()) do blob = blob .. x end
    for _, g in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146" }) do assert(not blob:find(g, 1, true), "glyph in output") end
    eq(L.AgeText(45), "45s"); eq(L.AgeText(360), "6m")
end

function T.test_john_tools_registered_safe_and_no_upload()
    local ns, L = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "lfg.list", "lfg.count", "lfg.saved", "lfg.open", "lfg.watch" }) do assert(TL.reg[n], n) end
    for n in pairs(TL.reg) do if n:find("^lfg%.") and n ~= "lfg.signup_event" then assert(TL.reg[n].kind ~= "prepare", n) end end
    chat(L, "lfm wc", "Aki Bear")
    local r = TL.reg["lfg.count"].run({ dungeon = "Wailing Caverns" })
    eq(r.n, 1); assert(not tostring(TL.reg["lfg.list"].run().top):find("Aki"))
    -- bulletin data stays in memory: nothing in the saved variables but the switches
    assert(_G.TorporSimDB.lfg == nil and (_G.TorporSimCharDB.lfg or {}).list == nil)
    local function scan(t, seen)
        seen = seen or {}
        if seen[t] then return end
        seen[t] = true
        for k, v in pairs(t) do
            assert(not (type(v) == "string" and v:find("Aki Bear")), "a poster name reached saved data: " .. tostring(k))
            if type(v) == "table" then scan(v, seen) end
        end
    end
    scan(_G.TorporSimDB); scan(_G.TorporSimCharDB)
end

-- the Groups view in Guild > Chat: built on catch-all frames; Looking now rows, Run again rows, clicks, filters, switch
function T.test_groups_view_in_guild_chat_clicks_and_filter()
    local ns, L = setup({ off = true })
    local function frame()
        local f = { scripts = {}, shown = true, msgs = {} }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetText" then return function(s, x) s.text = x end end
            if k == "GetText" then return function(s) return s.text end end
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "SetShown" then return function(s, x) s.shown = x and true or false end end
            if k == "Show" then return function(s) s.shown = true end end
            if k == "Hide" then return function(s) s.shown = false end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "AddMessage" then return function(s, x) s.msgs[#s.msgs + 1] = x end end
            if k == "Clear" then return function(s) s.msgs = {} end end
            if k:find("Height$") or k:find("Width$") then return function() return 100 end end
            if k:find("^Create") then return function() return frame() end end
            return function(s) return s end
        end })
    end
    _G.CreateFrame = function() return frame() end
    local built, lists = nil, {}
    ns.UI = { AddTab = function(key, _, build, refresh) built = { key, build, refresh } end, Open = function() end }
    ns.Panels = { NewList = function(_, name, _, _, makeRow, render)
        local l = { rows = {}, name = name, scrollTo = function() end }
        l.fill = function() return l end
        l.update = function(n) l.rows = {}; for i = 1, n do local r = makeRow(frame()); render(r, i); l.rows[i] = r end end
        lists[name] = l
        return l
    end }
    local Th = ns.Theme
    Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); r.icon.tex = frame(); return r end
    Th.SetColor = function() end
    _G.GetNumGuildMembers = function() return 0 end
    local GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    local pane = frame()
    built[2](pane); built[3]()
    local v = GC.view
    assert(v.gbox and not v.gmode, "the Groups view is built next to the history and hidden")
    GC.SetGroups(true)
    assert(v.gmode and v.gbox.shown and not v.chat.shown, "Groups replaces the history in the same page")
    assert(v.gOn.text == "Watching: off" and v.gHead.text:find("switch Watching on", 1, true), "off until switched on")
    eq(#lists.TorporSimGuildChatLooking.rows, 0)
    L.Set("on", true)
    chat(L, "lfm bfd need tank", "Aki Bear"); chat(L, "lfm sfk", "Bo Wolf"); chat(L, "lfm brd", "Cy Fox")
    GC.RefreshGroups()
    local rows = lists.TorporSimGuildChatLooking.rows
    eq(#rows, 2, "for my level (34): sfk and bfd; brd is out"); eq(rows[1].name.text, "Bo Wolf")
    v.gcat = "Shadowfang Keep"; GC.RefreshGroups(); eq(#lists.TorporSimGuildChatLooking.rows, 1, "filtered to a dungeon")
    v.gcat = nil; GC.RefreshGroups()
    rows = lists.TorporSimGuildChatLooking.rows
    rows[1].scripts.OnClick(rows[1], "LeftButton")
    eq(tells[1], "Bo Wolf"); eq(sent, 0)
    clock = 3
    rows[2].scripts.OnClick(rows[2], "RightButton")
    eq(invites[1], "Aki Bear"); eq(#invites, 1)
    rows[1].scripts.OnClick(rows[1], "RightButton"); eq(#invites, 1, "the shared lock: still one invite")
    assert(v.gStatus.text:find("one invite per click", 1, true), v.gStatus.text)
    runs(ns); GC.RefreshGroups()
    local run = lists.TorporSimGuildChatRunAgain.rows
    eq(#run, 2); eq(run[2].name.text, "The Deadmines")
    assert(run[2].tip[2]:find("Non-guild Mage", 1, true) and not run[2].tip[2]:find("Zed", 1, true))
    clock = 10
    run[2].scripts.OnClick(run[2]); eq(invites[#invites], "Aki Bear")
    GC.SetGroups(false); assert(v.chat.shown and not v.gbox.shown)
end

-- dungeon cards and "Where next" show "3 looking"; nothing while the bulletin is off
function T.test_dungeon_card_count_from_the_bulletin()
    local ns, L = setup()
    assert(loadfile(Mock.addon_dir .. "/JournalView.lua"))("TorporSim", ns)
    local JV = ns.JournalView
    eq(JV.Looking("Wailing Caverns"), nil)
    chat(L, "lfm wc", "Aki Bear"); chat(L, "lfm wc", "Bo Wolf")
    eq(JV.Looking("Wailing Caverns"), "2 looking")
    local c = { name = "Wailing Caverns", extra = "Reset 3d" }
    JV.AddLooking(c)
    eq(c.extra, "Reset 3d  2 looking"); assert(c.onClick, "Shift-click goes to the Groups view")
    L.Set("on", false)
    eq(JV.Looking("Wailing Caverns"), nil, "off: no count")
end

-- the run history keeps a member's full name (UnitName is the first name only on Forever) so "Run again" can invite
function T.test_run_card_keeps_the_full_name_for_run_again()
    local ns = setup()
    Mock.load("Json", "Settings", "Export", "Awards", "RunCard")
    local ns2 = _G.TorporSim
    _G.UnitName = function(u) if u == "party1" then return "Aki", "Bear" end return "Me", "Self" end
    local e = ns2.RunCard.Entry({ when = BASE, inst = 1, awards = { { id = "top", name = "Top", desc = "d", who = "Aki", unit = "party1", class = "WARRIOR", guild = true },
        { id = "me", name = "Me", desc = "d", who = "Me", unit = "player", me = true } } })
    eq(e.slots[1].full, "Aki Bear"); eq(e.slots[2].full, nil, "not our own")
end

-- 4.20.2 name scan: the guild data says "Sunken Temple" and "Lower/Upper Blackrock Spire"; "st" only knew "Temple of Atal'Hakkar"
-- and "brs" only "Blackrock Spire", so with the guild data installed "LFM ST" and "LFM BRS" were no dungeon at all
function T.test_st_and_brs_with_the_guild_data_names()
    local _, L = setup()
    L.SetInstances({ { n = "Sunken Temple", lo = 50, hi = 60 }, { n = "Lower Blackrock Spire", lo = 55, hi = 60 }, { n = "Upper Blackrock Spire", lo = 59, hi = 60 } })
    chat(L, "LFM ST need tank", "Aki Bear")
    eq(cats(L.Get("Aki Bear")), "Sunken Temple")
    chat(L, "LF2M brs", "Bo Wolf")
    eq(cats(L.Get("Bo Wolf")), "Lower Blackrock Spire") -- "brs" tries Lower before Upper (the 5-man wing)
end

return T
