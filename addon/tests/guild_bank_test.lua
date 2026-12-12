-- F109 guild bank ledger + deficit alerts (Guild.lua): consent gate, probe gate, capture, ledger, deficits, privacy, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local said = {}

local function setup(o)
    o = o or {}
    Mock.reset({ globals = { GetRealmName = function() return "EU PvP" end, GetCurrentRegion = function() return 3 end } })
    said = {}
    _G.GetGuildBankTabInfo, _G.GetCurrentGuildBankTab, _G.GetTime, _G.C_Timer = nil, nil, nil, nil
    _G.InCombatLockdown = function() return Mock.combat end
    _G.print = function(s) said[#said + 1] = tostring(s) end
    _G.time = function() return 1765000000 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetNormalizedRealmName = function() return "EUPvP" end
    _G.IsInGuild = function() return true end
    _G.GetGuildInfo = function() return "Aggro Guild", "Officer", 1 end
    local st = { money = o.money or 5000000, tabs = o.tabs or { { [1] = { 2589, 40 }, [2] = { 2589, 20 }, [5] = { 2592, 7 } } },
        log = o.log or {}, queried = 0 }
    if not o.noApi then
        _G.C_GuildBank = { IsGuildBankEnabled = function() return not o.disabled end }
        _G.GetNumGuildBankTabs = function() return st.numTabs or #st.tabs end
        _G.GetGuildBankMoney = function() return st.money end
        _G.QueryGuildBankTab = function() st.queried = st.queried + 1 end
        _G.GetGuildBankItemInfo = function(tab, slot) local s = st.tabs[tab] and st.tabs[tab][slot]; if s then return "tex", s[2] end end
        _G.GetGuildBankItemLink = function(tab, slot) local s = st.tabs[tab] and st.tabs[tab][slot]; if s then return "|cffffffff|Hitem:" .. s[1] .. "::::::::|h[x]|h|r" end end
        _G.GetNumGuildBankMoneyTransactions = function() return #st.log end
        _G.GetGuildBankMoneyTransaction = function(i) local l = st.log[i]; return l[1], l[2], l[3], l.y or 0, l.mo or 0, l.d or 0, l.h or 1 end
    end
    _G.GetNumGuildMembers = function() return 2, 2 end
    _G.GetGuildRosterInfo = function(i) return ({ "Bob-EUPvP", "Eve-EUPvP" })[i], "Member", 3, 60, "x", "z", "", "", true, 0, "WARRIOR" end
    local ns = Mock.load("Json", "Wanted", "Export", "Settings", "Consent", "Guild", "Tools")
    return ns, st
end

function T.test_no_capture_without_consent()
    local ns = setup()
    assert(ns.Guild.BankCapture() == nil, "consent off: nothing read")
    assert(not (_G.TorporSimDB.guildbank and next(_G.TorporSimDB.guildbank)), "nothing stored")
end

function T.test_no_capture_without_probe()
    local ns = setup({ disabled = true })
    ns.Consent.Set("guildbank", true)
    assert(ns.Guild.BankCapture() == nil, "guild bank not enabled on this realm: nothing")
    local ns2 = setup({ noApi = true })
    ns2.Consent.Set("guildbank", true)
    assert(ns2.Guild.BankCapture() == nil, "API absent: nothing")
end

function T.test_capture_totals_by_item()
    local ns, st = setup()
    ns.Consent.Set("guildbank", true)
    assert(ns.Guild.BankOpen())
    local r = ns.Guild.BankCapture()
    assert(r and r.money == 5000000 and r.items[2589] == 60 and r.items[2592] == 7, ns.Json.encode(r or {}))
    assert(st.queried >= 1, "asked for the tab")
    assert(#_G.TorporSimDB.guildbank["Aggro Guild-EUPvP"].hist == 1)
end

function T.test_ledger_dedupes_and_hides_non_guild()
    local ns, st = setup({ log = { { "deposit", "Bob", 100000 }, { "withdraw", "Stranger", 5000 }, { "deposit", "Eve", 2000 } } })
    ns.Consent.Set("guildbank", true)
    ns.Guild.BankCapture(); ns.Guild.BankCapture() -- same log twice
    local led = ns.Guild.BankLedger()
    assert(#led == 3, #led)
    local who = {}
    for _, l in ipairs(led) do who[l.who] = true end
    assert(who["Bob"] and who["Eve"] and who["Non-guild Player"] and not who["Stranger"], ns.Json.encode(led))
end

function T.test_deficits_and_alert_once()
    local ns, st = setup()
    ns.Consent.Set("guildbank", true)
    assert(ns.Guild.SetGoal(2589, 100) and ns.Guild.SetGoal(2592, 5))
    ns.Guild.SetMoneyGoal(6000000)
    ns.Guild.BankCapture()
    local d = ns.Guild.BankDeficits()
    assert(d.money == 1000000 and #d.items == 1 and d.items[1].id == 2589 and d.items[1].have == 60 and d.items[1].want == 100, ns.Json.encode(d))
    local n = 0
    for _, s in ipairs(said) do if s:find("short", 1, true) then n = n + 1 end end
    assert(n == 1, "one alert line, got " .. n)
    ns.Guild.BankCapture()
    local m = 0
    for _, s in ipairs(said) do if s:find("short", 1, true) then m = m + 1 end end
    assert(m == 1, "same deficit is not alerted twice")
    assert(not ns.Guild.SetGoal(0, 5) and not ns.Guild.SetGoal(2589, -1), "bad goal refused")
end

function T.test_no_alert_in_combat()
    local ns = setup()
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2589, 100)
    Mock.combat = true
    ns.Guild.BankCapture()
    Mock.combat = false
    for _, s in ipairs(said) do assert(not s:find("short", 1, true), "no chat in combat") end
end

function T.test_john_tools_registered_without_leaks()
    local ns, st = setup({ log = { { "deposit", "Bob", 100000 } } })
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2589, 100)
    ns.Guild.BankCapture()
    local reg = ns.Tools.reg
    assert(reg["guildbank.status"] and reg["guildbank.deficits"] and reg["guildbank.set_goal"], "tools")
    assert(reg["guildbank.set_goal"].kind == "action")
    local s = ns.Json.encode(reg["guildbank.status"].run({}))
    local d = ns.Json.encode(reg["guildbank.deficits"].run({}))
    assert(not s:find("Bob") and not d:find("Bob") and not s:find("5000000") , "no names, no gold: " .. s)
end

function T.test_not_exported()
    local ns = setup()
    ns.Consent.Set("guildbank", true)
    ns.Guild.BankCapture()
    local d = ns.Guild.Build(1)
    assert(not ns.Json.encode(d):find("hist"), "roster string carries no bank data")
end

-- review round 1
local function toolsList(ns) local n = 0 for _ in pairs(ns.Tools.reg) do n = n + 1 end return n end

function T.test_bank_events_refresh_while_open()
    local ns, st = setup()
    ns.Consent.Set("guildbank", true)
    local timers = {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    ns.Guild.BankOpen()
    for _, e in ipairs({ "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANK_UPDATE_MONEY", "GUILDBANKLOG_UPDATE" }) do
        timers = {}
        st.money = st.money + 1
        ns.Guild.OnEvent(e)
        assert(#timers == 1, e .. ": a read is scheduled")
        timers[1]()
        assert(_G.TorporSimDB.guildbank["Aggro Guild-EUPvP"].money == st.money, e .. ": read")
    end
end

function T.test_ledger_survives_captures_at_other_times()
    local ns, st = setup({ log = { { "deposit", "Bob", 100000, h = 1 }, { "deposit", "Bob", 100000, d = 2, h = 3 } } })
    ns.Consent.Set("guildbank", true)
    ns.Guild.BankCapture()
    _G.time = function() return 1765000000 + 7200 end
    ns.Guild.BankCapture()
    _G.time = function() return 1765000000 + 86400 end
    ns.Guild.BankCapture()
    local led = ns.Guild.BankLedger()
    assert(#led == 2, "same lines, not re-added: " .. #led)
    assert(led[1].t == 1765000000 - ((2 * 24) + 3) * 3600, "days count in the age: " .. led[1].t)
end

function T.test_no_alert_on_partial_read_and_tab_kept()
    local ns, st = setup({ tabs = { { [1] = { 2589, 10 } }, {} } })
    st.tabs[2] = nil -- tab 2 not loaded yet: reads as nothing
    st.numTabs = 2
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2592, 5)
    ns.Guild.BankOpen()
    ns.Guild.BankCapture()
    for _, s in ipairs(said) do assert(not s:find("short", 1, true), "no alert while a tab is unloaded") end
    st.tabs[2] = { [3] = { 2592, 9 } }
    ns.Guild.BankCapture()
    local d = ns.Guild.BankDeficits()
    assert(#d.items == 0, "tab 2 counted once loaded")
    st.tabs[2] = nil -- reads empty again: the last read of the tab stands
    ns.Guild.BankCapture()
    assert(#ns.Guild.BankDeficits().items == 0)
end

function T.test_consent_off_hides_and_clears()
    local ns = setup()
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2589, 100)
    ns.Guild.BankCapture()
    ns.Consent.Set("guildbank", false)
    assert(_G.TorporSimDB.guildbank == nil, "ledger deleted")
    assert(ns.Guild.SetGoal(2589, 5) == false and ns.Guild.SetMoneyGoal(5) == false, "setters need consent")
    assert(#ns.Tools.reg["guildbank.deficits"].run({}) == 0)
    assert(ns.Tools.reg["guildbank.status"].run({}).ready == false)
    assert(ns.Consent.TEXT.guildbank:find("John", 1, true), "text names John")
    local found
    for _, r in ipairs(ns.Consent.PRIVACY_ROWS) do if r[1] == "guildbank" then found = true end end
    assert(found, "Settings > Privacy row")
end

function T.test_log_names_with_realm_and_roster_not_loaded()
    local ns, st = setup({ log = { { "deposit", "Bob-EUPvP", 5 } } })
    ns.Consent.Set("guildbank", true)
    _G.GetNumGuildMembers = function() return 0, 0 end
    ns.Guild.BankCapture()
    assert(#ns.Guild.BankLedger() == 0, "roster not loaded: log read later")
    _G.GetNumGuildMembers = function() return 2, 2 end
    ns.Guild.BankCapture()
    local led = ns.Guild.BankLedger()
    assert(#led == 1 and led[1].who == "Bob", led[1] and led[1].who)
end

function T.test_nothing_in_combat()
    local ns, st = setup()
    ns.Consent.Set("guildbank", true)
    Mock.combat = true
    assert(ns.Guild.BankCapture() == nil)
    local q = st.queried
    ns.Guild.BankOpen()
    assert(st.queried == q, "no tab query in combat")
    Mock.combat = false
end

-- review round 2
function T.test_offline_guildmates_are_not_non_guild()
    local ns, st = setup({ log = { { "deposit", "Bob", 5 } } })
    ns.Consent.Set("guildbank", true)
    local show, sets = false, {}
    _G.GetGuildRosterShowOffline = function() return show end
    _G.SetGuildRosterShowOffline = function(v) show = v; sets[#sets + 1] = v end
    _G.GetNumGuildMembers = function() return 2, 1 end
    _G.GetGuildRosterInfo = function(i)
        local names = { "Bob-EUPvP", "Eve-EUPvP" }
        if i == 1 and not show then return nil end -- Bob is offline: readable only with offline shown
        return names[i], "Member", 3, 60, "x", "z", "", "", i == 2, 0, "WARRIOR"
    end
    ns.Guild.BankCapture()
    local led = ns.Guild.BankLedger()
    assert(#led == 1 and led[1].who == "Bob", led[1] and led[1].who)
    assert(show == false and sets[#sets] == false, "player's setting put back")
end

function T.test_unreadable_roster_defers_labelling()
    local ns = setup({ log = { { "deposit", "Bob", 5 } } })
    ns.Consent.Set("guildbank", true)
    _G.GetNumGuildMembers = function() return 5, 5 end -- 5 members, only 2 rows readable
    ns.Guild.BankCapture()
    assert(#ns.Guild.BankLedger() == 0, "not labelled from a partial roster")
end

function T.test_other_bank_events_do_not_mark_a_tab_answered()
    local ns, st = setup({ tabs = { { [1] = { 2589, 10 } }, {} } })
    st.numTabs = 2; st.tabs[2] = nil
    st.cur = 1
    _G.GetCurrentGuildBankTab = function() return st.cur end
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2592, 5)
    local timers = {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    ns.Guild.BankOpen()
    for _, f in ipairs(timers) do f() end -- tab 2 is asked a second later; the client is still on tab 1
    timers = {}
    ns.Guild.OnEvent("GUILDBANKBAGSLOTS_CHANGED") -- tab 1's own refresh / a deposit: not tab 2's answer
    ns.Guild.OnEvent("GUILDBANKBAGSLOTS_CHANGED")
    for _, f in ipairs(timers) do f() end
    local e = _G.TorporSimDB.guildbank["Aggro Guild-EUPvP"]
    assert(e.tabs[1] and not e.tabs[2], "tab 2 never loaded: not read as empty")
    for _, s in ipairs(said) do assert(not s:find("short", 1, true), "no false shortfall") end
end

function T.test_unviewable_tab_is_skipped_so_the_read_completes()
    local ns, st = setup({ tabs = { { [1] = { 2589, 10 } }, {} } })
    st.numTabs = 2; st.tabs[2] = nil
    _G.GetGuildBankTabInfo = function(t) return "T" .. t, "icon", t == 1 end
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2589, 50)
    ns.Guild.BankCapture()
    assert(_G.TorporSimDB.guildbank["Aggro Guild-EUPvP"].complete == true, "complete without the hidden tab")
    local n = 0
    for _, s in ipairs(said) do if s:find("short", 1, true) then n = n + 1 end end
    assert(n == 1, "alert once")
end

function T.test_stale_tab_blocks_alerts_and_only_three_guilds_kept()
    local ns, st = setup()
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2589, 500)
    ns.Guild.BankCapture()
    local e = _G.TorporSimDB.guildbank["Aggro Guild-EUPvP"]
    e.tabsT = { [1] = 1765000000 - 3 * 86400 } -- tab 1 read three days ago
    e.tabs[1] = { [2589] = 1 }
    _G.GetGuildBankItemLink = function() return nil end -- nothing visible now, tab not answered
    said = {}; ns.Guild.BankCapture()
    for _, s in ipairs(said) do assert(not s:find("short", 1, true), "no alert on a stale tab") end
    for i = 1, 4 do
        _G.GetGuildInfo = function() return "G" .. i, "Officer", 1 end
        _G.time = function() return 1765000000 + i * 10 end
        ns.Guild.SetGoal(1, 1)
    end
    local n = 0
    for _ in pairs(_G.TorporSimDB.guildbank) do n = n + 1 end
    assert(n == 3, "kept " .. n)
    assert(_G.TorporSimDB.guildbank["Aggro Guild-EUPvP"] == nil, "oldest dropped")
end

-- review round 3
function T.test_member_named_realms_is_still_non_guild_or_guild_correctly()
    local ns = setup({ log = { { "deposit", "realms", 5 } } })
    ns.Consent.Set("guildbank", true)
    _G.GetNumGuildMembers = function() return 1, 1 end
    _G.GetGuildRosterInfo = function() return "Bob-EUPvP", "Member", 3, 60, "x", "z", "", "", true, 0, "WARRIOR" end
    ns.Guild.BankCapture()
    local led = ns.Guild.BankLedger()
    assert(#led == 1 and led[1].who == "Non-guild Player", "a stranger called realms is not a guildmate: " .. tostring(led[1] and led[1].who))
end

function T.test_viewable_empty_tab_completes_after_its_slot()
    local ns, st = setup({ tabs = { { [1] = { 2589, 10 } }, {} } })
    st.numTabs = 2; st.tabs[2] = nil
    local clock = 100
    _G.GetTime = function() return clock end
    _G.GetCurrentGuildBankTab = function() return 1 end -- the client never reports tab 2 as current
    local timers = {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    ns.Consent.Set("guildbank", true)
    ns.Guild.SetGoal(2592, 5)
    ns.Guild.BankOpen()
    ns.Guild.BankCapture()
    assert(not _G.TorporSimDB.guildbank["Aggro Guild-EUPvP"].complete, "tab 2 asked just now: not yet")
    for _, f in ipairs(timers) do f() end -- tab 2 asked
    clock = 102 -- its 1 s slot has passed
    ns.Guild.BankCapture()
    local e = _G.TorporSimDB.guildbank["Aggro Guild-EUPvP"]
    assert(e.complete == true and next(e.tabs[2]) == nil, "tab 2 counts as empty")
    local n = 0
    for _, m in ipairs(said) do if m:find("short", 1, true) then n = n + 1 end end
    assert(n == 1, "the shortfall is now alerted")
end

return T
