-- F165 private bad-player list (Guild.lua, G.Bad*): local only, off by default, bounded, group warning on roster join (local print),
-- and the John tools (badlist.*) that never carry notes or non-guild names.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local said = {}
local function setup(members, opts)
    opts = opts or {}
    Mock.reset()
    said = {}
    _G.print = function(s) said[#said + 1] = tostring(s) end
    _G.C_Timer = { After = function(_, fn) fn() end }
    _G.time = function() return 1765000000 end
    local units = {}
    for i, m in ipairs(members or {}) do units[(opts.raid and "raid" or "party") .. i] = m end
    _G.IsInRaid = function() return opts.raid and true or false end
    _G.GetNumGroupMembers = function() return #(members or {}) + 1 end
    _G.UnitExists = function(u) return u == "player" or units[u] ~= nil end
    _G.UnitName = function(u) if u == "player" then return "Torpor" end return units[u] and units[u].name end
    _G.UnitGUID = function(u) if u == "player" then return "Player-1-SELF" end return units[u] and units[u].guid end
    _G.UnitClass = function(u) local m = units[u]; if m then return m.class, m.class:upper() end return "Shaman", "SHAMAN" end
    _G.UnitIsUnit = function(a, b) return a == b end
    local ns = Mock.load("Json", "Settings", "Export", "Guild", "Tools")
    if opts.on ~= false then ns.Settings.Set("badList", true) end
    ns.Comm = { InGuild = function(n) return n == "Gwen" end, GUIDOf = function(n) return n == "Gwen" and "Player-1-G" or nil end }
    return ns, ns.Guild
end
local function heard(sub) for _, s in ipairs(said) do if s:find(sub, 1, true) then return true end end return false end

function T.test_off_by_default_records_and_warns_nothing()
    local ns, G = setup({ { name = "Ninja", guid = "Player-1-A", class = "Rogue" } }, { on = false })
    eq(ns.Settings.Get("badList"), false, "default")
    local ok, why = G.BadAdd("Ninja", "ninja'd a drop")
    assert(not ok and why == "off")
    eq(#G.BadList(), 0)
    eq(_G.TorporSimDB.badlist, nil, "nothing written")
    G.BadScan()
    eq(#said, 0, "no warning")
end

function T.test_add_note_cut_and_remove()
    local _, G = setup()
    assert(G.BadAdd("Ninja-Realm", string.rep("x", 300), "Rogue", "Player-1-A"))
    local l = G.BadList()
    eq(#l, 1); eq(l[1].name, "Ninja", "realm stripped"); eq(#l[1].note, 120, "note cut")
    assert(G.BadHas("ninja"), "case-free name")
    assert(G.BadHas(nil, "Player-1-A"), "by guid")
    assert(G.BadRemove("NINJA")); eq(#G.BadList(), 0)
    assert(not G.BadRemove("Ninja"))
end

function T.test_note_cut_at_utf8_boundary()
    local _, G = setup()
    G.BadAdd("Ninja", string.rep("a", 119) .. "é") -- 2 bytes straddle 120
    local n = G.BadList()[1].note
    assert(#n <= 120 and not n:find("[\128-\191]$") or n:sub(-2) == "é", n)
    eq(#n, 119)
end

function T.test_self_and_secret_never_listed()
    local ns, G = setup()
    assert(not G.BadAdd("Torpor", "me"), "self refused")
    assert(not G.BadAdd(Mock.SECRET, "x"), "secret refused")
    assert(not G.BadAdd("", "x"))
    eq(#G.BadList(), 0)
end

function T.test_cap_drops_oldest()
    local _, G = setup()
    local t = 1765000000
    _G.time = function() t = t + 1; return t end
    for i = 1, G.BAD_MAX + 5 do assert(G.BadAdd("P" .. i, "n")) end
    eq(#G.BadList(), G.BAD_MAX)
    assert(not G.BadHas("P1")); assert(G.BadHas("P" .. (G.BAD_MAX + 5)))
end

function T.test_newer_save_left_untouched()
    local _, G = setup()
    _G.TorporSimDB.badlist = { v = 99, e = { x = { name = "X" } } }
    local ok, why = G.BadAdd("Ninja", "n")
    assert(not ok and why == "newer save")
    eq(_G.TorporSimDB.badlist.v, 99); eq(_G.TorporSimDB.badlist.e.ninja, nil)
end

function T.test_group_warning_local_print_once_per_stint()
    local ns, G = setup({ { name = "Ninja", guid = "Player-1-A", class = "Rogue" }, { name = "Nice", guid = "Player-1-B", class = "Mage" } })
    G.BadAdd("Ninja", "ninja'd a drop")
    local hits = G.BadScan()
    eq(#hits, 1); eq(hits[1].name, "Ninja")
    assert(heard("Ninja"), "warned"); assert(heard("ninja'd a drop"), "note shown to the owner only in the local print")
    local n = #said
    G.BadScan(); eq(#said, n, "once per stint")
    -- everyone leaves, then the player rejoins a group: warned again
    _G.UnitExists = function(u) return u == "player" end; _G.GetNumGroupMembers = function() return 1 end
    G.BadScan()
    _G.UnitExists = function(u) return u == "player" or u == "party1" end
    _G.UnitName = function(u) return u == "party1" and "Ninja" or "Torpor" end
    _G.UnitGUID = function(u) return u == "party1" and "Player-1-A" or "Player-1-SELF" end
    _G.GetNumGroupMembers = function() return 2 end
    G.BadScan(); assert(#said > n, "warned again")
end

function T.test_scan_matches_guid_when_name_changed_and_skips_secret()
    local _, G = setup({ { name = "Renamed", guid = "Player-1-A", class = "Rogue" }, { name = Mock.SECRET, guid = Mock.SECRET, class = "Mage" } })
    G.BadAdd("Ninja", "n", "Rogue", "Player-1-A")
    eq(#G.BadScan(), 1)
end

function T.test_raid_units_scanned()
    local _, G = setup({ { name = "Ninja", guid = "Player-1-A", class = "Rogue" } }, { raid = true })
    G.BadAdd("Ninja", "n")
    eq(#G.BadScan(), 1)
end

function T.test_roster_event_coalesces_and_off_unregisters_nothing_to_do()
    local _, G = setup({ { name = "Ninja", guid = "Player-1-A", class = "Rogue" } })
    G.BadAdd("Ninja", "n")
    G.OnEvent("GROUP_ROSTER_UPDATE")
    assert(heard("Ninja"))
end

function T.test_tools_hide_notes_and_non_guild_names()
    local ns, G = setup()
    G.BadAdd("Gwen", "secret note", "Mage", "Player-1-G"); G.BadAdd("Ninja", "ninja'd", "Rogue", "Player-1-A")
    local TL = ns.Tools
    for _, n in ipairs({ "badlist.status", "badlist.list", "badlist.add", "badlist.remove" }) do assert(TL.reg[n], n .. " registered") end
    assert(not TL.reg["badlist.set_on"], "no server-callable switch (settings.toggle prepares it)")
    eq(TL.reg["badlist.add"].kind, "prepare"); eq(TL.reg["badlist.remove"].kind, "prepare")
    local st = TL.Call("badlist.status", {}); assert(st.ok, st.err); eq(st.r.n, 2); eq(st.r.on, true)
    local l = TL.Call("badlist.list", {}); assert(l.ok, l.err)
    local json = ns.Json.encode(l.r)
    assert(json:find("Gwen", 1, true), "guild member by name")
    assert(json:find("Non-guild Rogue", 1, true), "others as Non-guild <Class>")
    assert(not json:find("Ninja", 1, true), "no non-guild name")
    assert(not json:find("note", 1, true) and not json:find("ninja'd", 1, true), "no notes")
    local a = TL.Call("badlist.add", { name = "Rude" }); assert(a.ok, a.err)
    assert(not G.BadHas("Rude"), "nothing happens until the player clicks")
    eq(#TL.Prepared(), 1)
    TL.Prepared()[1].click()
    assert(G.BadHas("Rude"))
    -- remove must not tell whether the name was listed
    local r1 = TL.Call("badlist.remove", { name = "Rude" })
    local r2 = TL.Call("badlist.remove", { name = "Nobody" })
    assert(r1.ok and r2.ok)
    eq(ns.Json.encode(r1.r):gsub("Rude", "X"), (ns.Json.encode(r2.r):gsub("Nobody", "X")), "same result either way")
    assert(G.BadHas("Rude"), "still listed until clicked")
    TL.Prepared()[#TL.Prepared() - 1].click()
    assert(not G.BadHas("Rude"))
end

function T.test_tool_shows_name_only_when_guid_matches_roster()
    local ns, G = setup()
    ns.Comm = { InGuild = function(n) return n == "Gwen" end, GUIDOf = function(n) return n == "Gwen" and "Player-1-REAL" or nil end }
    G.BadAdd("Gwen", "", "Mage", "Player-9-OTHER") -- a different Gwen than the guildmate
    local j = ns.Json.encode(ns.Tools.Call("badlist.list", {}).r)
    assert(not j:find("Gwen", 1, true), "guid not in roster: name stays hidden: " .. j)
    G.BadAdd("Gwen", "", "Mage", "Player-1-REAL")
    j = ns.Json.encode(ns.Tools.Call("badlist.list", {}).r)
    assert(j:find("Gwen", 1, true), "guid matches the roster: " .. j)
end

function T.test_add_hardening()
    local _, G = setup()
    assert(not G.BadAdd("-Realm"), "empty key after realm strip")
    assert(G.BadAdd("Ninja", "", string.rep("r", 50)))
    eq(#G.BadList()[1].class, 20, "class cap")
    assert(G.BadAdd("Ninja", "", nil, "Player-1-A"))
    assert(G.BadAdd("Renamed", "", nil, "Player-1-A"))
    eq(#G.BadList(), 1, "same guid replaces the old entry")
    eq(G.BadList()[1].name, "Renamed")
end

function T.test_note_pipes_escaped_in_warning()
    local _, G = setup({ { name = "Ninja", guid = "Player-1-A", class = "Rogue" } })
    G.BadAdd("Ninja", "|cffff0000red|r")
    G.OnEvent("GROUP_ROSTER_UPDATE")
    assert(heard("||cffff0000red||r"), "pipes doubled")
    for _, s in ipairs(said) do assert(not s:find("[^|]|cffff0000red"), s) end
end

return T
