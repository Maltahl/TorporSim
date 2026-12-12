-- PlayerMarks.lua (F266): like/avoid + note per player (saved, this computer only), the last 50 players you grouped with, a one-line
-- warning when an avoided player joins your group, the LFG order (like first, avoid last, avoid hidden when "hide avoided"), John's
-- tools (no notes, non-guild players only as "Non-guild <Class>") and the privacy rule: marks never reach an export string.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local said
local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    said = {}
    _G.print = function(s) said[#said + 1] = s end
    local ns = Mock.load("Json", "Settings", "Export", "Tools", "PlayerMarks")
    return ns, ns.PlayerMarks
end
-- the group: { { name, class } } as party1..n (the player is "Torpor")
local function group(list)
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return list and (#list + 1) or 0 end
    _G.UnitName = function(u)
        if u == "player" then return "Torpor" end
        local m = list and list[tonumber(tostring(u):match("^party(%d)$") or 0)]
        return m and m[1]
    end
    _G.UnitClass = function(u)
        local m = list and list[tonumber(tostring(u):match("^party(%d)$") or 0)]
        if m then return m[2], m[2] end
    end
end

function T.test_key_folds_the_hyphen_and_never_takes_a_first_name_alone()
    local _, PM = setup()
    eq(PM.Key("Ada-Brook"), "Ada Brook")
    eq(PM.Key("  Ada Brook "), "Ada Brook")
    eq(PM.Key("Ada"), nil, "first name alone")
    eq(PM.Key(Mock.SECRET), nil, "secret")
    eq(PM.Key(5), nil)
end

function T.test_set_get_clear_and_note_cleaned()
    local _, PM = setup()
    assert(PM.Set("Ada-Brook", "avoid", "left mid |cffff0000run|r", "ROGUE"))
    local m = PM.Get("Ada Brook")
    eq(m.k, "avoid"); eq(m.c, "ROGUE"); eq(m.t, NOW)
    assert(not m.note:find("|", 1, true), "no escape codes kept: " .. m.note)
    assert(PM.Set("Ada Brook", "like")) -- note kept when only the mark changes
    eq(PM.Get("Ada-Brook").k, "like"); assert(PM.Get("Ada-Brook").note:find("left mid"))
    PM.Set("Ada Brook", "like", string.rep("x", 300))
    eq(#PM.Get("Ada Brook").note, PM.NOTE_MAX, "note cut")
    assert(not PM.Set("Ada Brook", "hate"), "unknown mark")
    assert(not PM.Set("Ada", "like"), "no first name alone")
    PM.Set("Ada Brook", nil)
    eq(PM.Get("Ada Brook"), nil, "cleared")
end

function T.test_order_like_first_avoid_last_and_hidden_by_default()
    local ns, PM = setup()
    PM.Set("Bo Stone", "like"); PM.Set("Cy Vale", "avoid")
    local l = { { n = "Ada Brook" }, { n = "Cy Vale" }, { n = "Dax Holt" }, { n = "Bo Stone" } }
    local function names(x) local o = {} for _, r in ipairs(x) do o[#o + 1] = r.n end return table.concat(o, ",") end
    eq(names(PM.Order(l, function(r) return r.n end)), "Bo Stone,Ada Brook,Dax Holt", "avoid hidden (default on)")
    ns.Settings.Set("hideAvoided", false)
    eq(names(PM.Order(l, function(r) return r.n end)), "Bo Stone,Ada Brook,Dax Holt,Cy Vale", "avoid sinks last")
end

function T.test_roster_keeps_the_last_50_and_warns_once_per_join()
    local _, PM = setup()
    PM.Set("Cy Vale", "avoid", "ninja looted", "MAGE")
    group({ { "Ada Brook", "WARRIOR" }, { "Cy-Vale", "MAGE" } })
    PM.OnRoster()
    eq(#said, 1, "one warning")
    assert(said[1]:find("Cy Vale", 1, true) and said[1]:find("ninja looted", 1, true), said[1])
    PM.OnRoster()
    eq(#said, 1, "no repeat while they stay")
    local r = PM.Recent()
    eq(#r, 2); eq(r[1].n, "Ada Brook"); eq(r[1].c, "WARRIOR")
    for _, x in ipairs(r) do assert(x.n ~= "Torpor", "never yourself") end
    group(nil); PM.OnRoster()
    group({ { "Cy Vale", "MAGE" } }); PM.OnRoster()
    eq(#said, 2, "warns again after they left and joined again")
    eq(PM.Recent()[1].n, "Cy Vale", "newest first, no duplicate"); eq(#PM.Recent(), 2)
    for i = 1, 60 do group({ { "Pug Number" .. i, "PRIEST" } }); PM.OnRoster() end
    eq(#PM.Recent(), PM.RECENT_MAX, "capped")
    eq(PM.Recent()[1].n, "Pug Number60")
end

function T.test_secret_names_are_skipped()
    local _, PM = setup()
    group({ { Mock.SECRET, "MAGE" } })
    PM.OnRoster()
    eq(#PM.Recent(), 0); eq(#said, 0)
end

function T.test_john_tools_without_notes_and_non_guild_masked()
    local ns, PM = setup()
    ns.Comm = { InGuild = function(n) return n == "Bo Stone" end }
    PM.Set("Bo Stone", "like", "great tank", "WARRIOR"); PM.Set("Cy Vale", "avoid", "PRIVATENOTE", "MAGE")
    local TL = ns.Tools
    local r = TL.Call("lfg.marks", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.like, 1); eq(r.r.avoid, 1)
    local j = ns.Json.encode(r.r)
    assert(j:find("Bo Stone", 1, true) and j:find("Non-guild Mage", 1, true), j)
    assert(not j:find("Cy Vale", 1, true) and not j:find("PRIVATENOTE", 1, true) and not j:find("great tank", 1, true), j)
    group({ { "Cy Vale", "MAGE" } })
    local g = TL.Call("lfg.group_marks", {})
    assert(g.ok and g.r.avoid == 1 and ns.Json.encode(g.r):find("Non-guild Mage", 1, true), ns.Json.encode(g.r))
    assert(TL.Call("lfg.mark_player", { name = "Dax Holt", mark = "avoid" }).ok)
    eq(PM.Get("Dax Holt").k, "avoid")
    assert(TL.Call("lfg.mark_player", { name = "Dax Holt", mark = "clear" }).ok)
    eq(PM.Get("Dax Holt"), nil)
    assert(not TL.Call("lfg.mark_player", { name = "Dax", mark = "like" }).ok, "first name alone refused")
end

-- the Players page: the recent list (newest first), then marked players you have not grouped with lately, by name
function T.test_rows_recent_then_other_marked()
    local _, PM = setup()
    PM.Set("Zed Moor", "like", nil, "PALADIN"); PM.Set("Ann Moor", "avoid")
    group({ { "Bo Stone", "WARRIOR" }, { "Zed Moor", "PALADIN" } }); PM.OnRoster()
    local o = {}
    for _, r in ipairs(PM.Rows()) do o[#o + 1] = r.n .. ":" .. (r.m and r.m.k or "-") .. ":" .. (r.t and "t" or "") end
    eq(table.concat(o, ","), "Bo Stone:-:t,Zed Moor:like:t,Ann Moor:avoid:")
end

function T.test_export_never_contains_marks()
    local ns, PM = setup()
    PM.Set("Cy Vale", "avoid", "SECRETMARKNOTE")
    local out = ns.BuildExport({})
    assert(type(out) == "string" and not out:find("SECRETMARKNOTE", 1, true) and not out:find("playerMarks", 1, true))
end

-- Forever's UnitName(unit) returns first name, surname (Export.lua ns.FullName); senders may add a "-PvP" ruleset tail
function T.test_roster_reads_forever_unitname_first_and_surname()
    local _, PM = setup()
    PM.Set("Cy Vale", "avoid", "ninja", "MAGE")
    group(nil)
    _G.GetNumGroupMembers = function() return 3 end
    _G.UnitName = function(u)
        if u == "player" then return "Torpor", "Moss" end
        if u == "party1" then return "Cy", "Vale" end
        if u == "party2" then return "Ada", "Brook" end
    end
    PM.OnRoster()
    eq(#PM.Recent(), 2, "both read"); eq(#said, 1, "avoid warning fires")
    eq(PM.Key("Cy Vale-PvP"), "Cy Vale", "ruleset tail dropped")
    eq(PM.Key("Cy-PvP"), nil, "first name + ruleset is not a surname")
end

return T
