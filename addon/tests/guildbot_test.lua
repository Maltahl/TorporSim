-- GuildBot.lua (F142): the opt-in "!john" guild chat responder: off by default, guild channel only, never in combat,
-- rate limited (global gap, per-sender gap, hourly cap), local canned answers only, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local NOW = 1796799600

local function setup(on)
    Mock.reset()
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    _G.GetServerTime = function() return NOW end
    _G.UnitName = function() return "Me" end
    local sent = {}
    _G.SendChatMessage = function(text, chan) sent[#sent + 1] = { text = text, chan = chan } end
    local ns = Mock.load("Json", "Settings", "Tools", "GuildBot")
    if on then ns.Settings.Set("guildBot", true) end
    return ns, ns.GuildBot, sent
end

function T.test_off_by_default_and_parse()
    local ns, B, sent = setup(false)
    assert(ns.Settings.Get("guildBot") == false)
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Bo-Realm")
    assert(#sent == 0, "silent while the setting is off")
    local cmd, arg = B.Parse("  !John   time  now ")
    assert(cmd == "time" and arg == "now")
    assert(B.Parse("!john") == "help")
    assert(B.Parse("hello !john") == nil and B.Parse("!johnny") == nil)
end

function T.test_answers_guild_only_once()
    local _, B, sent = setup(true)
    B.OnEvent("CHAT_MSG_OFFICER", "!john help", "Bo")
    assert(#sent == 0, "officer chat is never answered")
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Bo-Realm")
    assert(#sent == 1 and sent[1].chan == "GUILD" and sent[1].text:find("^%[John%]"), sent[1] and sent[1].text)
    assert(#sent[1].text <= 255)
end

function T.test_never_in_combat_and_not_self_or_secret()
    local _, B, sent = setup(true)
    _G.InCombatLockdown = function() return true end
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Bo")
    _G.InCombatLockdown = function() return false end
    assert(#sent == 0, "no reply in combat")
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Me-Realm")
    assert(#sent == 0, "own lines are ignored")
    B.OnEvent("CHAT_MSG_GUILD", 5, "Bo")
    B.OnEvent("CHAT_MSG_GUILD", "!john help", nil)
    assert(#sent == 0)
end

function T.test_rate_limits()
    local _, B, sent = setup(true)
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Bo")
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Cy")
    assert(#sent == 1, "global gap: a second ask 0 s later is dropped")
    NOW = NOW + B.GAP + 1
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Bo")
    assert(#sent == 1, "per-sender gap")
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Cy")
    assert(#sent == 2)
    -- hourly cap
    for i = 1, B.HOURLY + 2 do
        NOW = NOW + B.PERSENDER + 1
        B.OnEvent("CHAT_MSG_GUILD", "!john help", "P" .. i)
    end
    assert(#sent == B.HOURLY, "hourly cap " .. #sent)
    NOW = NOW + 3700
    B.OnEvent("CHAT_MSG_GUILD", "!john help", "Zed")
    assert(#sent == B.HOURLY + 1, "the cap resets after an hour")
    NOW = 1796799600
end

function T.test_unknown_command_is_silent_and_time_works()
    local _, B, sent = setup(true)
    B.OnEvent("CHAT_MSG_GUILD", "!john sell my gold", "Bo")
    assert(#sent == 0, "unknown commands get no reply (no spam)")
    B.OnEvent("CHAT_MSG_GUILD", "!john time", "Cy")
    assert(#sent == 1 and sent[1].text:find("%d%d:%d%d"), sent[1] and sent[1].text)
end

function T.test_tools()
    local ns, B = setup(false)
    local r = ns.Tools.Call("guildbot.status", {})
    assert(r.ok and r.r.on == false)
    assert(ns.Tools.Call("guildbot.set_enabled", { on = true }).ok)
    assert(ns.Settings.Get("guildBot") == true)
    assert(ns.Tools.Call("guildbot.status", {}).r.on == true)
end

return T
