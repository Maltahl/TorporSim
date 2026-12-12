-- F224 boss kill log per encounter ID (Journal.lua; spec naowh-dungeon-runs.md "Boss kill log"): count, fight length, fastest,
-- last 10 kills with a group line and the drops (winner and roll), the John read tool and the encounter ID from the journal.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local said, realprint = {}, print
local clock = { t = 1796500000, g = 5000 }
local function setup(party, guild)
    Mock.reset({ name = "Maltahl" })
    for k in pairs(said) do said[k] = nil end
    _G.print = function(s, ...) if type(s) == "string" and s:find("TorporSim") then said[#said + 1] = s else realprint(s, ...) end end
    _G.time = function() return clock.t end
    _G.GetTime = function() return clock.g end
    party = party or {}
    _G.IsInRaid = function() return false end
    _G.UnitExists = function(u) return u == "player" or party[u] ~= nil end
    _G.UnitName = function(u) if u == "player" then return "Maltahl" end; return party[u] and party[u][1] end
    _G.UnitClass = function(u) if u == "player" then return "Shaman", "SHAMAN" end; local p = party[u]; return p and p[2], p and p[2]:upper() end
    _G.IsInGuild = function() return true end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Tools", "GuildData", "QuestGraph", "Journal")
    ns.Comm = { InGuild = function(n) return (guild or {})[n] == true end }
    return ns, ns.Journal
end
local function done() _G.print = realprint; _G.time, _G.GetTime = nil, nil end

local function kill(J, enc, name, secs)
    J.OnBossEvent("ENCOUNTER_START", enc, name, 1, 5)
    clock.g, clock.t = clock.g + secs, clock.t + secs
    J.OnBossEvent("ENCOUNTER_END", enc, name, 1, 5, 1)
end

function T.test_boss_log_keeps_10_count_and_fastest_continue()
    local _, J = setup()
    kill(J, 1144, "Hogger", 90)
    kill(J, 1144, "Hogger", 61) -- the fastest, later pushed out of the last 10
    for i = 1, 10 do kill(J, 1144, "Hogger", 70 + i) end
    local e = J.BossKills(1144)
    assert(e.n == 12, "count goes on past 10: " .. tostring(e.n))
    assert(#e.recent == 10, "last 10 kept: " .. #e.recent)
    assert(e.fastest == 61, "fastest survives the cut: " .. tostring(e.fastest))
    assert(e.recent[1].secs == 80, "newest first: " .. tostring(e.recent[1].secs))
    assert(e.name == "Hogger")
    done()
end

function T.test_new_fastest_prints_old_and_new_first_kill_silent()
    local _, J = setup()
    kill(J, 1144, "Hogger", 90)
    assert(#said == 0, "first kill is not a record: " .. tostring(said[1]))
    kill(J, 1144, "Hogger", 95)
    assert(#said == 0, "slower kill says nothing")
    kill(J, 1144, "Hogger", 72)
    assert(#said == 1 and said[1]:find("1:12", 1, true) and said[1]:find("1:30", 1, true), tostring(said[1]))
    done()
end

function T.test_wipe_secret_and_unpulled_kills()
    local _, J = setup()
    J.OnBossEvent("ENCOUNTER_START", 1144, "Hogger", 1, 5)
    J.OnBossEvent("ENCOUNTER_END", 1144, "Hogger", 1, 5, 0)
    assert(J.BossKills(1144) == nil, "a wipe is not a kill")
    J.OnBossEvent("ENCOUNTER_END", Mock.SECRET, "Hogger", 1, 5, 1)
    assert(next(_G.TorporSimCharDB.bossLog or {}) == nil, "secret encounter id skipped, never guessed")
    J.OnBossEvent("ENCOUNTER_END", 1145, "Smite", 1, 5, 1) -- reload mid-fight: no pull seen
    local e = J.BossKills(1145)
    assert(e.n == 1 and e.fastest == nil and e.recent[1].secs == nil, "counted without a length")
    done()
end

function T.test_group_line_names_guildmates_only()
    local _, J = setup({ party1 = { "Bo", "Warrior" }, party2 = { "Rando", "Mage" } }, { Bo = true })
    kill(J, 1144, "Hogger", 60)
    local g = J.BossKills(1144).recent[1].group
    assert(g:find("Maltahl", 1, true) and g:find("Bo", 1, true), g)
    assert(not g:find("Rando", 1, true) and g:find("Non-guild Mage", 1, true), g)
    done()
end

function T.test_drop_attached_to_nearest_kill_within_15_min()
    local _, J = setup()
    local drops = {}
    _G.C_LootHistory = { GetSortedInfoForDrop = function(enc, key) return drops[key] end }
    kill(J, 1144, "Hogger", 60)
    clock.t = clock.t + 3600; clock.g = clock.g + 3600
    kill(J, 1144, "Hogger", 60)
    clock.t = clock.t + 30
    drops[1] = { itemHyperlink = "|cff0070dd|Hitem:2|h[Hogger's Paw]|h|r", winner = { playerName = "Rando", playerClass = "Mage", roll = 88 } }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 1)
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 1) -- the same drop again: once
    drops[2] = { itemHyperlink = "|cff1eff00|Hitem:3|h[Gnoll Ear]|h|r", winner = { playerName = "Maltahl", isSelf = true, roll = 12 } }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 2)
    drops[3] = { itemHyperlink = "|cff1eff00|Hitem:4|h[Undecided]|h|r" }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 3)
    local e = J.BossKills(1144)
    assert(e.recent[1].drops == "Hogger's Paw > Non-guild Mage 88, Gnoll Ear > you 12", tostring(e.recent[1].drops))
    assert(e.recent[2].drops == nil, "the older kill keeps none")
    clock.t = clock.t + 901
    drops[4] = { itemHyperlink = "|cff1eff00|Hitem:5|h[Late]|h|r", allPassed = true }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 4)
    assert(not e.recent[1].drops:find("Late", 1, true), "past 15 min: dropped")
    _G.C_LootHistory = nil
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 5) -- no loot history on this client: nothing
    done()
end

function T.test_repeat_kill_same_session_reuses_drop_key()
    local _, J = setup()
    local drops = {}
    _G.C_LootHistory = { GetSortedInfoForDrop = function(enc, key) return drops[key] end }
    kill(J, 1144, "Hogger", 60)
    drops[1] = { itemHyperlink = "|cff0070dd|Hitem:2|h[Hogger's Paw]|h|r", allPassed = true }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 1)
    clock.t = clock.t + 3600; clock.g = clock.g + 3600 -- reset and farm the dungeon again
    kill(J, 1144, "Hogger", 60)
    drops[1] = { itemHyperlink = "|cff1eff00|Hitem:3|h[Gnoll Ear]|h|r", allPassed = true }
    J.OnBossEvent("LOOT_HISTORY_UPDATE_DROP", 1144, 1)
    local e = J.BossKills(1144)
    assert(e.recent[1].drops == "Gnoll Ear > all passed", "second kill keeps its drop: " .. tostring(e.recent[1].drops))
    assert(e.recent[2].drops == "Hogger's Paw > all passed", tostring(e.recent[2].drops))
    _G.C_LootHistory = nil
    done()
end

function T.test_lookup_by_name_when_the_id_is_unknown()
    local _, J = setup()
    kill(J, 1144, "Hogger", 60)
    assert(J.BossKills(nil, "hogger").n == 1, "by name, any case")
    assert(J.BossKills(9999, "Hogger").n == 1, "an id we never saw falls back to the name")
    assert(J.BossKills(nil, "Nobody") == nil)
    done()
end

function T.test_ej_bosses_carry_the_encounter_id()
    local _, J = setup()
    local api = {
        EJ_GetNumTiers = function() return 1 end, EJ_SelectTier = function() end,
        EJ_GetInstanceByIndex = function(i, raid) if i == 1 and not raid then return 63, "The Deadmines" end end,
        EJ_SelectInstance = function() end,
        EJ_GetEncounterInfoByIndex = function(i) if i == 1 then return "Rhahk'Zor", "", 89, 0, "", 63, 1443 end end,
        EJ_GetCreatureInfo = function() return 1, "Rhahk'Zor", "", 1234, "icon" end,
    }
    local b = J.EJBosses("The Deadmines", api)
    assert(b and b[1].enc == 1443, "dungeonEncounterID from the 7th return: " .. tostring(b and b[1].enc))
    done()
end

function T.test_john_tool_reads_the_log()
    local ns, J = setup()
    kill(J, 1144, "Hogger", 75)
    local TL = ns.Tools
    assert(TL.reg["journal.boss_kills"] and TL.reg["journal.boss_kills"].kind == "read")
    assert(not TL.ProtectedName("journal.boss_kills"))
    local r = TL.Call("journal.boss_kills", { boss = "Hogger" })
    local v = r.ok and r.r
    assert(type(v) == "table" and v.n == 1 and v.fastest == 75 and #v.recent == 1, ns.Json and ns.Json.Encode and ns.Json.Encode(r) or tostring(r))
    local miss = TL.Call("journal.boss_kills", { boss = "Nobody" })
    assert(miss.ok == false and miss.err:find("no kills", 1, true), tostring(miss.err))
    done()
end

return T
