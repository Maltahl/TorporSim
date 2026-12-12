-- LFGFilter.lua (F345): the filter engine for LFG chat posts, group finder applicants and board rows. Pure logic over the data shapes of
-- LFGChat.lua (F052 live entries), LFGCards.lua (F197 applicant records and board rows) and PlayerMarks.lua (F266). Fake marks, fake lockdown.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "PlayerMarks", "LFGFilter")
    return ns, ns.LFGFilter
end
-- an F052 live entry, an F197 applicant record, an F197 board row
local function chat(who, o) o = o or {}; return { who = who, class = o.class, offer = o.offer or {}, need = {}, src = o.src, cats = { "Wailing Caverns" }, text = { "lfg" }, first = 1, last = 1 } end
local function app(from, o) o = o or {}; return { id = "n1", from = from, cls = o.cls, lvl = o.lvl, roles = o.roles, score = o.score, guild = o.guild, state = "new", t = 1 } end
local function names(list, f) local o = {}; for i, x in ipairs(list) do o[i] = f(x) end return table.concat(o, ",") end

function T.test_default_passes_everyone_and_is_inactive()
    local ns, F = setup()
    local f = F.Default()
    assert(F.Pass(F.FromChat(chat("Aaa Bbb")), f))
    assert(F.Pass(F.FromApplicant(app("Ccc Ddd")), f))
    eq(F.Active(f), 0)
end

function T.test_role_filter_ors_roles_and_fails_open_when_unknown()
    local ns, F = setup()
    local f = F.Normalize({ roles = { tank = true, heal = true } })
    assert(F.Pass(F.FromChat(chat("A B", { offer = { tank = true } })), f))
    assert(not F.Pass(F.FromChat(chat("C D", { offer = { dps = true } })), f))
    assert(F.Pass(F.FromChat(chat("E F")), f), "no role said: kept")
    assert(F.Pass(F.FromApplicant(app("G H", { roles = "TD" })), f), "applicant letters T H D")
    assert(not F.Pass(F.FromApplicant(app("I J", { roles = "D" })), f))
    assert(F.Pass(F.FromApplicant(app("K L")), f), "unknown role: kept")
    eq(F.Active(f), 1)
    eq(F.Active(F.Normalize({ roles = { tank = true, heal = true, dps = true } })), 0, "all roles = no filter")
end

function T.test_level_range_inclusive_swapped_and_unknown_kept()
    local ns, F = setup()
    local f = F.Normalize({ minLevel = 20, maxLevel = 25 })
    assert(F.Pass(F.FromApplicant(app("A B", { lvl = 20 })), f) and F.Pass(F.FromApplicant(app("A C", { lvl = 25 })), f))
    assert(not F.Pass(F.FromApplicant(app("A D", { lvl = 19 })), f) and not F.Pass(F.FromApplicant(app("A E", { lvl = 26 })), f))
    assert(F.Pass(F.FromChat(chat("A F")), f), "chat posts carry no level: kept")
    local g = F.Normalize({ minLevel = 30, maxLevel = 20 })
    eq(g.minLevel, 20, "min above max is lowered to max"); eq(g.maxLevel, 20)
    local h = F.Normalize({ minLevel = -3, maxLevel = "x" })
    eq(h.minLevel, 0); eq(h.maxLevel, 0)
end

function T.test_class_filter_and_all_classes_means_none()
    local ns, F = setup()
    local f = F.Normalize({ classes = { PRIEST = true, PALADIN = true } })
    assert(F.Pass(F.FromChat(chat("A B", { class = "PRIEST" })), f))
    assert(not F.Pass(F.FromApplicant(app("C D", { cls = "MAGE" })), f))
    assert(F.Pass(F.FromChat(chat("E F")), f), "unknown class kept")
    local all = { classes = {} }
    for _, c in ipairs({ "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }) do all.classes[c] = true end
    eq(F.Active(F.Normalize(all)), 0)
end

function T.test_guild_only_and_chat_guild_source()
    local ns, F = setup()
    local f = F.Normalize({ guildOnly = true })
    assert(F.Pass(F.FromChat(chat("A B", { src = "guild" })), f))
    assert(not F.Pass(F.FromChat(chat("C D", { src = "LookingForGroup" })), f))
    assert(F.Pass(F.FromApplicant(app("E F", { guild = true })), f))
    assert(not F.Pass(F.FromApplicant(app("G H", { guild = false })), f))
end

function T.test_min_score_unknown_kept()
    local ns, F = setup()
    local f = F.Normalize({ minScore = 1500 })
    assert(F.Pass(F.FromApplicant(app("A B", { score = 1500 })), f), "score is in tenths on the card; the filter takes the same unit")
    assert(not F.Pass(F.FromApplicant(app("C D", { score = 1499 })), f))
    assert(F.Pass(F.FromApplicant(app("E F")), f), "no score shared: kept")
    assert(F.Pass(F.FromChat(chat("G H")), f))
end

function T.test_marks_avoid_hidden_by_default_like_first()
    local ns, F = setup()
    ns.PlayerMarks.Set("Avo Id", "avoid"); ns.PlayerMarks.Set("Lik Ed", "like")
    local list = { F.FromChat(chat("Xxx Yyy")), F.FromChat(chat("Avo-Id")), F.FromChat(chat("Lik-Ed")), F.FromChat(chat("Gui Ld", { src = "guild" })) }
    local out = F.Apply(list, F.Default())
    eq(names(out, function(i) return i.name end), "Gui Ld,Lik-Ed,Xxx Yyy", "guild, like, rest; avoid dropped")
    local keep = F.Apply(list, F.Normalize({ hideAvoided = false }))
    eq(names(keep, function(i) return i.name end), "Gui Ld,Lik-Ed,Xxx Yyy,Avo-Id", "avoid last when shown")
    local only = F.Apply(list, F.Normalize({ marks = "like" }))
    eq(names(only, function(i) return i.name end), "Lik-Ed", "only players I liked")
end

function T.test_hide_avoided_follows_settings_default()
    local ns, F = setup()
    ns.Settings.Set("hideAvoided", false)
    eq(F.Default().hideAvoided, false)
    ns.Settings.Set("hideAvoided", true)
    eq(F.Default().hideAvoided, true)
end

function T.test_board_rows_fail_open_and_delisted_hidden()
    local ns, F = setup()
    local row = { id = 7, leader = "Lea Der", activity = 10, age = 30, members = 3, delisted = false }
    local f = F.Normalize({ roles = { tank = true }, classes = { MAGE = true }, minLevel = 10, minScore = 900 })
    assert(F.Pass(F.FromBoard(row), f), "a board row with no readable class/level/roles passes")
    row.delisted = true
    assert(F.Pass(F.FromBoard(row), f), "delisted rows are greyed by the list, not hidden by us unless asked")
    assert(not F.Pass(F.FromBoard(row), F.Normalize({ hideDelisted = true })))
    local secret = F.FromBoard({ id = 8, leader = nil, delisted = false })
    assert(F.Pass(secret, f), "unreadable leader: kept")
end

function T.test_unreadable_values_never_become_keys_or_crash()
    local ns, F = setup()
    local it = F.FromApplicant({ id = "n2", from = 42, cls = {}, lvl = "abc", roles = 5, score = {} })
    assert(F.Pass(it, F.Normalize({ roles = { tank = true }, minLevel = 5, minScore = 10, classes = { MAGE = true } })))
    eq(it.name, nil)
end

function T.test_apply_keeps_order_inside_a_rank_and_is_pure()
    local ns, F = setup()
    local list = { F.FromApplicant(app("Aa Aa", { cls = "MAGE" })), F.FromApplicant(app("Bb Bb", { cls = "MAGE" })), F.FromApplicant(app("Cc Cc", { cls = "PRIEST" })) }
    local out = F.Apply(list, F.Normalize({ classes = { MAGE = true } }))
    eq(names(out, function(i) return i.name end), "Aa Aa,Bb Bb")
    eq(#list, 3, "input untouched")
end

function T.test_set_and_saved_per_character()
    local ns, F = setup()
    F.Set("minLevel", 18); F.Set("roles", { tank = true }); F.Set("guildOnly", true)
    local f = F.Get()
    eq(f.minLevel, 18); eq(f.roles.tank, true); eq(f.guildOnly, true)
    assert(_G.TorporSimCharDB.lfgFilter, "kept in the character's saved variables")
    assert(not _G.TorporSimDB.lfgFilter, "never account-wide")
    F.Reset()
    eq(F.Active(F.Get()), 0)
    assert(not F.Set("nonsense", 1), "unknown key refused")
end

function T.test_lockdown_holds_board_reading_only()
    local ns, F = setup()
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return true end }
    assert(F.Locked(), "board and applicant data are unreadable in lockdown")
    eq(#F.Apply({ F.FromChat(chat("A B")) }, F.Default()), 1, "our own chat list still filters")
    _G.C_ChatInfo = nil
end

function T.test_tools_counts_only_no_names_marks_local()
    local ns, F = setup()
    ns.PlayerMarks.Set("Avo Id", "avoid")
    local r = ns.Tools.Call("lfg.filter", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.active, 0)
    assert(not ns.Json.encode(r.r):find("Avo Id", 1, true), "no mark names in a tool result")
    assert(ns.Tools.Call("lfg.filter_set", { key = "minLevel", value = "30" }).ok)
    eq(F.Get().minLevel, 30)
    assert(ns.Tools.Call("lfg.filter_set", { key = "roles", value = "tank,heal" }).ok)
    eq(F.Get().roles.heal, true)
    assert(ns.Tools.Call("lfg.filter_set", { key = "classes", value = "MAGE,nonsense" }).ok)
    eq(F.Get().classes.MAGE, true); eq(F.Get().classes.nonsense, nil)
    assert(not ns.Tools.Call("lfg.filter_set", { key = "minLevel", value = "abc" }).ok, "not a number")
    eq(ns.Tools.Call("lfg.filter", {}).r.active, 3)
    assert(ns.Tools.Call("lfg.filter_reset", {}).ok)
    eq(F.Active(F.Get()), 0)
end

-- the real F052 live entries and the real F197 applicant records go through the same engine
function T.test_real_lfg_entries_and_lfgcards_applicants()
    Mock.reset()
    local now = 1796799600
    _G.print = function() end
    _G.time = function() return now end
    _G.GetTime = function() return 0 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 24 end
    _G.UnitName = function(u) if u == "player" then return "Me", "Self" end end
    _G.UnitGUID = function() return "Player-me" end
    _G.IsInGroup = function() return false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end, GetChannelShortcutForChannelID = function() return "LookingForGroup" end }
    _G.GetPlayerInfoByGUID = function(g) if g == "Player-1" then return "Priest", "PRIEST" end end
    _G.C_Timer = { After = function() end }
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "Consent", "PlayerMarks", "LFGChat", "LFGCards", "LFGFilter")
    local L, C, F = ns.LFG, ns.LFGCards, ns.LFGFilter
    L.SetInstances({ { n = "Shadowfang Keep", lo = 22, hi = 30 } })
    L.Set("on", true)
    local function say(text, who, guid) L.OnEvent("CHAT_MSG_CHANNEL", text, who, "", "", "", "", 0, 0, "LookingForGroup", 0, nil, guid) end
    say("lfg sfk tank", "Aki Bear"); say("lfg sfk heal", "Bo Wolf", "Player-1"); say("lfg sfk dps", "Cy Fox")
    ns.PlayerMarks.Set("Cy Fox", "avoid"); ns.PlayerMarks.Set("Bo Wolf", "like")
    local items = {}
    for _, e in ipairs(L.List()) do items[#items + 1] = F.FromChat(e) end
    eq(#items, 3)
    eq(names(F.Apply(items, F.Default()), function(i) return i.name end), "Bo Wolf,Aki Bear", "liked first, avoided dropped")
    local out = F.Apply(items, F.Normalize({ roles = { tank = true } }))
    eq(names(out, function(i) return i.name end), "Aki Bear", "role from the post's offered roles; Bo offers heal")
    eq(names(F.Apply(items, F.Normalize({ classes = { PRIEST = true } })), function(i) return i.name end), "Bo Wolf,Aki Bear", "class from the GUID; unknown class kept")
    -- applicants: the card exchange's own record shape
    ns.Consent.Set("lfgcards", true)
    _G.TorporSimCharDB.lfg = { on = true }
    local list = { { id = "n1", from = "Dee Doe", cls = "MAGE", lvl = 22, roles = "D", score = 1800, guild = true, state = "new", t = 1 },
        { id = "n2", from = "Eve Egg", cls = "PRIEST", lvl = 40, roles = "H", score = 900, state = "new", t = 2 } }
    local ai = {}
    for i, r in ipairs(list) do ai[i] = F.FromApplicant(r) end
    eq(names(F.Apply(ai, F.Normalize({ minScore = 1000 })), function(i) return i.name end), "Dee Doe")
    eq(names(F.Apply(ai, F.Normalize({ maxLevel = 30 })), function(i) return i.name end), "Dee Doe")
    eq(names(F.Apply(ai, F.Normalize({ roles = { heal = true } })), function(i) return i.name end), "Eve Egg")
    eq(names(F.Apply(ai, F.Normalize({ guildOnly = true })), function(i) return i.name end), "Dee Doe")
    assert(C.Label(list[2]) == "Non-guild Priest", "the view still shows non-guild players as Non-guild <Class>")
end

-- the Groups view: the filter bar hides an avoided poster, counts it, and its buttons change the saved filter
function T.test_groups_view_uses_the_filter_bar()
    Mock.reset()
    _G.print = function() end
    _G.time = function() return 1796799600 end
    _G.GetTime = function() return 0 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 24 end
    _G.UnitName = function(u) if u == "player" then return "Me", "Self" end end
    _G.UnitGUID = function() return "Player-me" end
    _G.IsInGroup = function() return false end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return false end, GetChannelShortcutForChannelID = function() return "LookingForGroup" end }
    _G.GetPlayerInfoByGUID = function() end
    _G.C_Timer = { After = function() end }
    _G.GetNumGuildMembers = function() return 0 end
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
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "PlayerMarks", "LFGChat", "LFGFilter")
    local L, F = ns.LFG, ns.LFGFilter
    L.SetInstances({ { n = "Shadowfang Keep", lo = 22, hi = 30 } })
    L.Set("on", true)
    local built, lists = nil, {}
    ns.UI = { AddTab = function(key, _, build, refresh) built = { key, build, refresh } end, Open = function() end }
    ns.Panels = { NewList = function(_, name, _, _, makeRow, render)
        local l = { rows = {}, name = name, scrollTo = function() end }
        l.fill = function() return l end
        l.show = function() end
        l.update = function(n) l.rows = {}; for i = 1, n do local r = makeRow(frame()); render(r, i); l.rows[i] = r end end
        lists[name] = l
        return l
    end }
    local Th = ns.Theme
    Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); r.icon.tex = frame(); return r end
    Th.SetColor = function() end
    local GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    built[2](frame()); built[3]()
    local v = GC.view
    assert(v.gFilter, "the bar is folded into the Groups view")
    local function say(text, who) L.OnEvent("CHAT_MSG_CHANNEL", text, who, "", "", "", "", 0, 0, "LookingForGroup", 0, nil, nil) end
    say("lfm sfk need tank", "Aki Bear"); say("lfm sfk", "Bo Wolf")
    ns.PlayerMarks.Set("Aki Bear", "avoid")
    GC.SetGroups(true)
    eq(#lists.TorporSimGuildChatLooking.rows, 1, "the avoided poster is hidden")
    assert(v.gHead.text:find("1 hidden by filters", 1, true), v.gHead.text)
    F.Set("hideAvoided", false)
    GC.RefreshGroups()
    eq(#lists.TorporSimGuildChatLooking.rows, 2); eq(lists.TorporSimGuildChatLooking.rows[2].name.text, "Aki Bear", "avoided last")
    F.Set("guildOnly", true)
    GC.RefreshGroups()
    eq(#lists.TorporSimGuildChatLooking.rows, 0)
    F.Reset(); GC.RefreshGroups()
    eq(#lists.TorporSimGuildChatLooking.rows, 1)
end

-- a guildmate who posts in the LFG channel (src = the channel) is still a guildmate: Guild only keeps them and they sort first
function T.test_guildmate_posting_in_the_lfg_channel_counts_as_guild()
    local ns, F = setup()
    ns.LFGCards = { guildMember = function(n) return n == "Gui Ld" end }
    local list = { F.FromChat(chat("Xxx Yyy", { src = "LookingForGroup" })), F.FromChat(chat("Gui Ld", { src = "LookingForGroup" })) }
    eq(names(F.Apply(list, F.Normalize({ guildOnly = true })), function(i) return i.name end), "Gui Ld", "guild only keeps the channel poster who is in the guild")
    eq(names(F.Apply(list, F.Default()), function(i) return i.name end), "Gui Ld,Xxx Yyy", "guildmate first")
end
return T
