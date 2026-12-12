-- LibDataBroker sources (F265): gold across alts, session XP/hour, guild online. Guarded when LibStub is absent.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local clock, xp, money, objs, rosterCalls, online, inCombat

local function setup(withLib, files)
    Mock.reset()
    clock, xp, money, objs, rosterCalls, online, inCombat = 1000000, 0, 5000, {}, 0, 7, false
    _G.time = function() return clock end
    _G.GetTime = function() return clock end
    _G.UnitXP = function() return xp end
    _G.UnitXPMax = function() return 1000 end
    _G.GetMoney = function() return money end
    _G.UnitFactionGroup = function() return "Horde" end
    _G.IsInGuild = function() return true end
    _G.GetNumGuildMembers = function() return 20, online end
    _G.GuildRoster = function() rosterCalls = rosterCalls + 1 end
    _G.C_GuildInfo = nil
    _G.CreateFrame, _G.TorporSimCharDB, _G.TorporSimDB = nil, nil, nil
    _G.LibStub = nil
    if withLib then
        local lib = {}
        function lib:NewDataObject(name, o) objs[name] = o; return o end
        function lib:GetDataObjectByName(name) return objs[name] end
        _G.LibStub = function(n) if n == "LibDataBroker-1.1" then return lib end end
    end
    local ns = Mock.load(unpack(files))
    return ns
end

function T.test_absent_lib_changes_nothing()
    local ns = setup(false, { "Session", "Chars" })
    assert(ns.Chars.GoldText() ~= nil and ns.Session.Stats)
    assert(next(objs) == nil)
end

function T.test_gold_click_opens_characters_tab_not_text_box()
    local ns = setup(true, { "Session", "Chars" })
    local opened, shown
    ns.UI = ns.UI or {}
    ns.UI.Open = function(tab) opened = tab end
    ns.UI.Show = function(txt) shown = txt end
    ns.Chars.UpdateSources()
    objs["TorporSim Gold"].OnClick()
    assert(opened == "chars" and shown == nil, "click must open the chars tab")
end

function T.test_gold_source_sums_this_realm_and_faction()
    local ns = setup(true, { "Session", "Chars" })
    _G.TorporSimDB = { chars = {
        ["Me-Realm"] = { realm = "Realm", faction = "Horde", money = 1 },
        ["A-Realm"] = { realm = "Realm", faction = "Horde", money = 120000 },
        ["B-Realm"] = { realm = "Realm", faction = "Alliance", money = 999999 },
        ["C-Other"] = { realm = "Other", faction = "Horde", money = 999999 },
    } }
    ns.Chars.Save() -- the current one: live money wins over the stored copy
    money = 50000
    ns.Chars.UpdateSources()
    local o = objs["TorporSim Gold"]
    assert(o and o.type == "data source", "gold object")
    assert(o.text == "17g", o.text)
    assert(not o.text:find("A%-Realm"), "no alt names")
end

function T.test_xp_per_hour_source()
    local ns = setup(true, { "Session" })
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    assert(objs["TorporSim XP/h"].type == "data source")
    clock = clock + 1800; xp = 250; ns.Session.OnEvent("PLAYER_XP_UPDATE")
    ns.Session.UpdateSource()
    assert(objs["TorporSim XP/h"].text == "500/h", objs["TorporSim XP/h"].text)
end

function T.test_guild_online_count_and_rate_limit()
    local ns = setup(true, { "Session", "Chars" })
    local C = ns.Chars
    C.RequestRoster(); C.RequestRoster()
    assert(rosterCalls == 1, "second call within 10 s skipped: " .. rosterCalls)
    clock = clock + 9; C.RequestRoster(); assert(rosterCalls == 1)
    clock = clock + 2; C.RequestRoster(); assert(rosterCalls == 2)
    C.UpdateSources()
    assert(objs["TorporSim Guild"].text == "7 online", objs["TorporSim Guild"].text)
    _G.IsInGuild = function() return false end
    C.UpdateSources()
    assert(objs["TorporSim Guild"].text == "No guild", objs["TorporSim Guild"].text)
end

function T.test_guild_secret_count_reads_absent()
    local ns = setup(true, { "Session", "Chars" })
    online = Mock.SECRET
    ns.Chars.UpdateSources()
    assert(objs["TorporSim Guild"].text == "-", objs["TorporSim Guild"].text)
end

function T.test_john_tools_registered_read_only_no_gold()
    local ns = setup(true, { "Tools", "Session", "Chars" })
    local R = ns.Tools.reg
    assert(R["session.xp_per_hour"] and R["session.xp_per_hour"].kind == "read")
    assert(R["guild.online_count"] and R["guild.online_count"].kind == "read")
    assert(not R["chars.gold_total"], "gold is private: not a tool whose result rides to the server")
    ns.Session.OnEvent("PLAYER_ENTERING_WORLD")
    local r = R["guild.online_count"].run({})
    assert(r.online == 7 and r.names == nil)
end

return Mock.sandbox(T)
