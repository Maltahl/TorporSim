-- F116 guild nicknames + alt-main mapper + roster badges (Nicknames.lua). Guild-only, opt-in, local-only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local GUILD = { Alpha = true, Bravo = true, Charlie = true }
local function load(...)
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", ...)
    ns.Comm = { InGuild = function(n) return GUILD[tostring(n):gsub("%-.*", "")] == true end }
    return ns
end

function T.test_off_by_default_refuses_everything()
    local ns = load("Nicknames"); local N = ns.Nicknames
    eq(N.Enabled(), false)
    assert(not N.SetNick("Alpha", "Boss")); assert(not N.SetMain("Bravo", "Alpha"))
    eq(N.Display("Alpha", "Mage"), "Alpha", "off: real name")
end

function T.test_nick_for_guildmates_only_and_sanitised()
    local ns = load("Nicknames"); local N = ns.Nicknames
    N.SetEnabled(true)
    assert(N.SetNick("Alpha", "Big Al"))
    eq(N.Display("Alpha", "Mage"), "Big Al (Alpha)")
    local ok, why = N.SetNick("Stranger", "Bob"); assert(not ok); eq(why, "not in guild")
    assert(not N.SetNick("Alpha", "|cffff0000red|r"));
    eq(N.Display("Stranger", "Rogue"), "Non-guild Rogue", "non-guild never by name")
    eq(N.Display("Stranger", nil), "Non-guild player")
    assert(N.SetNick("Alpha", ""), "empty clears") ; eq(N.Display("Alpha", "Mage"), "Alpha")
end

function T.test_alt_main_mapper_and_badges()
    local ns = load("Nicknames"); local N = ns.Nicknames
    N.SetEnabled(true)
    assert(N.SetMain("Bravo", "Alpha")); assert(N.SetMain("Charlie", "Alpha"))
    eq(N.Badge("Bravo"), "Alt of Alpha"); eq(N.Badge("Alpha"), "Main (2 alts)"); eq(N.Badge("Zed"), nil)
    eq(#N.AltsOf("Alpha"), 2); eq(N.MainOf("Bravo"), "Alpha")
    local ok, why = N.SetMain("Alpha", "Alpha"); assert(not ok); eq(why, "self")
    ok, why = N.SetMain("Alpha", "Bravo"); assert(not ok); eq(why, "main is an alt")
    ok, why = N.SetMain("Zed", "Alpha"); assert(not ok); eq(why, "not in guild")
    assert(N.SetMain("Bravo", nil)); eq(N.Badge("Bravo"), nil)
    N.SetEnabled(false); eq(N.Badge("Alpha"), nil, "off hides badges")
end

function T.test_guild_roster_export_carries_no_nicks_or_alts()
    local ns = load("Nicknames", "Guild"); local N = ns.Nicknames
    N.SetEnabled(true); N.SetNick("Alpha", "SECRETNICK"); N.SetMain("Bravo", "Alpha")
    local json = ns.Json.encode(ns.Guild.Build(1000) or {})
    assert(not json:find("SECRETNICK") and not json:find("Bravo"))
    eq(#N.PRIVATE > 0, true)
    local blob = ns.Json.encode(N.Status())
    assert(not blob:find("SECRETNICK") and not blob:find("Bravo") and not blob:find("Alpha"), "status is counts only")
end

function T.test_john_tools_counts_only_and_toggle()
    local ns = load("Nicknames", "Tools"); local TL = ns.Tools
    assert(TL.reg["nicks.status"] and TL.reg["nicks.set_enabled"])
    eq(TL.reg["nicks.set_enabled"].kind, "action")
    TL.reg["nicks.set_enabled"].run({ on = true }); eq(ns.Nicknames.Enabled(), true)
    ns.Nicknames.SetNick("Alpha", "SECRETNICK")
    local r = TL.reg["nicks.status"].run({})
    assert(not ns.Json.encode(r):find("SECRETNICK")); eq(r.on, true); eq(r.nicks, 1)
end
return T
