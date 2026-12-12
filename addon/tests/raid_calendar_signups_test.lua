-- 4.20 F175: raid sign-ups folded into the Guild calendar's day popup (GuildData.lua rows from Raid.lua summaries) and John's read/prepare tools.
-- Fake players only. Non-guild signers show as "Non-guild <Class>"; counts per role; my own state; no sign-up writes (no outbound kind is shipped).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local NOW = 1796644800 -- Monday 2026-12-07 12:00 UTC
local RAID = "Onyxia Friday"
local function su(who, status, role, cls)
    return { event = RAID, start = NOW + 2 * 86400, who = who, status = status, role = role, cls = cls or "warrior" }
end
local function setup(items, guild)
    Mock.reset()
    _G.time = function() return NOW end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" end end
    local ns = Mock.load("Json", "Import", "Export", "Updates", "Raid", "Theme", "GuildData", "Tools")
    ns.Comm = { InGuild = function(n) return guild == nil or guild[n] == true end }
    _G.TorporSimDB = { site = { items = { signups = { id = "s1", ts = NOW - 60, d = { items = items } } } } }
    return ns
end
local LIST = function()
    return { su("Torpor Furyvein", "yes", "healer", "priest"), su("Bob Stone", "yes", "tank"), su("Ann Lee", "maybe", "melee", "rogue"),
        su("Cy Dale", "no", "ranged", "mage"), su("Zed Outsider", "yes", "ranged", "hunter") }
end

function T.test_summary_counts_roles_mine_and_masks_non_guild()
    local ns = setup(LIST(), { ["Torpor Furyvein"] = true, ["Bob Stone"] = true, ["Ann Lee"] = true, ["Cy Dale"] = true })
    local s = ns.Raid.Summaries()
    eq(#s, 1); s = s[1]
    eq(s.event, RAID)
    eq(s.counts.yes, 3); eq(s.counts.maybe, 1); eq(s.counts.no, 1)
    eq(s.roles.tank, 1); eq(s.roles.healer, 1); eq(s.roles.melee, 1); eq(s.roles.ranged, 1, "declined are not counted in the roles")
    eq(s.mine, "yes")
    local names = {}
    for _, r in ipairs(s.rows) do names[#names + 1] = r.who end
    local all = table.concat(names, "|")
    assert(all:find("Bob Stone", 1, true) and not all:find("Zed", 1, true), all)
    assert(all:find("Non-guild Hunter", 1, true), all)
    eq(s.rows[1].status, "yes", "accepted first, declined last"); eq(s.rows[#s.rows].status, "no")
end

function T.test_no_sign_up_no_mine_and_junk_rows_ignored()
    local ns = setup({ su("Bob Stone", "yes", "tank"), { event = RAID }, "junk", su("Cy", "banana", "melee") })
    local s = ns.Raid.Summaries()[1]
    eq(s.mine, nil); eq(s.counts.yes, 1); eq(s.counts.no, 0)
    eq(#setup({}).Raid.Summaries(), 0)
end

function T.test_calendar_day_popup_shows_the_sign_ups_on_their_day()
    local ns = setup(LIST())
    local GD = ns.GD
    GD.state.cal = nil
    local d = { meta = { build = "x", ver = 1, nights = {} } }
    local m = GD.CalendarModel(d, NOW, {})
    local day = GD.KeyOf(NOW + 2 * 86400)
    GD.state.cal.sel = day
    m = GD.CalendarModel(d, NOW, {})
    local txt = {}
    for _, r in ipairs(m.rows) do txt[#txt + 1] = tostring(r.name) .. "|" .. tostring(r.sub) .. "|" .. tostring(r.val) end
    local s = table.concat(txt, "\n")
    assert(s:find("Sign-ups: " .. RAID, 1, true), s)
    assert(s:find("3 accepted", 1, true) and s:find("1 tentative", 1, true) and s:find("1 declined", 1, true), s)
    assert(s:find("Tank 1", 1, true) and s:find("Healer 1", 1, true), s)
    assert(s:find("You: accepted", 1, true), s)
    assert(s:find("Bob Stone", 1, true), s)
    -- another day: nothing of it
    GD.state.cal.sel = GD.KeyOf(NOW)
    m = GD.CalendarModel(d, NOW, {})
    for _, r in ipairs(m.rows) do assert(not tostring(r.name):find("Sign-ups", 1, true), "only on the raid's day") end
end

function T.test_popup_rows_bounded()
    local items = {}
    for i = 1, 60 do items[#items + 1] = su("P" .. i .. " X", "yes", "melee") end
    local ns = setup(items)
    ns.GD.state.cal = nil
    local d = { meta = { build = "x", ver = 1, nights = {} } }
    ns.GD.CalendarModel(d, NOW, {})
    ns.GD.state.cal.sel = ns.GD.KeyOf(NOW + 2 * 86400)
    local m = ns.GD.CalendarModel(d, NOW, {})
    assert(#m.rows <= 22, #m.rows)
end

function T.test_john_tools_read_has_counts_only_and_invite_is_prepare()
    local ns = setup(LIST())
    local TL = ns.Tools
    local def = TL.reg["raid.signups"]
    assert(def and def.kind == "read", "raid.signups read tool")
    local r = def.run({})
    eq(r.yes, 3); eq(r.maybe, 1); eq(r.no, 1); eq(r.mine, "yes"); eq(r.roles.tank, 1); eq(r.event, RAID)
    local enc = ns.Json.encode(r)
    assert(not enc:find("Bob", 1, true) and not enc:find("Zed", 1, true), "no names in a read result: " .. enc)
    local inv = TL.reg["raid.invite_signed"]
    assert(inv and inv.kind == "prepare", "invite is prepare-only")
    eq(setup({}).Tools.reg["raid.signups"].run({}), false, "no raid coming")
end
return T
