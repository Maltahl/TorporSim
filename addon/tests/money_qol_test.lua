-- 4.20 money-qol group: lockpicking line on lockboxes (F270, Tooltip.lua), collect mail by kind (F289, now Mailbox.lua F363),
-- writ/crate auto accept + hand-in (F284), trade spam filter (F261), QoL game settings (F264), Undermine Real (F154) (QoL.lua).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

---------------------------------------------------------------- F270 lockbox line
local function tipNS(skill)
    Mock.reset()
    _G.C_Item = nil
    _G.C_SkillInfo = skill ~= false and { GetSkillLineInfoByID = function(id) if id == 633 and skill then return { skillLineRank = skill[1], skillLineModifier = skill[2] or 0 } end end } or nil
    return Mock.load("Diagnostics", "Json", "Settings", "AH", "Market", "Tooltip")
end
function T.test_lockbox_line_colours_by_skill()
    local ns = tipNS({ 100, 5 })
    local TT = ns.Tooltip
    local l = TT.providers.lockbox(4636)[1] -- Strong Iron Lockbox: 125
    eq(plain(l[1]), "Needs Lockpicking 125 (you 105)"); eq(l[5], 1, "actionable")
    assert(l[2] > 0.9 and l[3] < 0.5, "red when under")
    local ok = TT.providers.lockbox(4634)[1] -- Iron Lockbox: 70
    assert(ok[3] > 0.7 and ok[2] < 0.5, "green at or above")
    eq(#TT.providers.lockbox(2589), 0, "not a lockbox: nothing")
    ns = tipNS(nil) -- the character has no Lockpicking
    local n = ns.Tooltip.providers.lockbox(4636)[1]
    eq(plain(n[1]), "Needs Lockpicking 125"); assert(math.abs(n[2] - n[3]) < 0.1, "neutral grey")
    local found = false
    for _, line in ipairs(ns.Tooltip.Lines(4636, false, 3)) do if plain(line[1]):find("Lockpicking 125", 1, true) then found = true end end
    assert(found, "the line survives the compact budget")
end

-- F289 collect mail by kind: moved to Mailbox.lua (F363), tests in mailbox_test.lua

---------------------------------------------------------------- QoL.lua shared fake client
local QW
local function qolNS(o)
    o = o or {}
    Mock.reset()
    _G.C_Item = nil
    QW = { calls = {}, cvars = o.cvars or {}, combat = false, shift = false, now = 1000, out = {} }
    local function rec(name) return function(...) QW.calls[#QW.calls + 1] = name .. "(" .. table.concat({ tostring((...)) }, ",") .. ")" end end
    _G.time = function() return QW.now end
    _G.InCombatLockdown = function() return QW.combat end
    _G.IsShiftKeyDown = function() return QW.shift end
    _G.print = function(x) QW.out[#QW.out + 1] = plain(x) end
    _G.C_CVar = { GetCVar = function(k) return QW.cvars[k] end, SetCVar = function(k, v) if QW.cvars[k] == nil then return false end QW.cvars[k] = tostring(v); return true end }
    _G.C_GossipInfo = {
        GetActiveQuests = function() return QW.active or {} end, GetAvailableQuests = function() return QW.available or {} end,
        SelectActiveQuest = rec("SelectActiveQuest"), SelectAvailableQuest = rec("SelectAvailableQuest"),
    }
    _G.GetQuestID = function() return QW.quest end
    _G.AcceptQuest, _G.CompleteQuest, _G.GetQuestReward = rec("AcceptQuest"), rec("CompleteQuest"), rec("GetQuestReward")
    _G.IsQuestCompletable = function() return QW.completable end
    _G.GetNumQuestChoices = function() return QW.choices or 0 end
    _G.C_DateAndTime = { GetSecondsUntilDailyReset = function() return QW.reset or 3600 end }
    _G.TorporSimGuildData = { favor = { writs = { { id = 1, q = 900 }, { id = 2, q = 901 } }, sealed = { { tier = "a", q = 950 } } } }
    _G.C_AddOns = nil
    _G.TorporSimDB, _G.TorporSimCharDB = o.db, o.cdb
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Export", "Settings", "GuildData", "Favor", "QoL")
    _G.CreateFrame = cf
    ns.GD = ns.GD or {}
    ns.GD.Data = function() return _G.TorporSimGuildData end
    return ns.QoL, ns
end

---------------------------------------------------------------- F284 writ and crate auto accept + hand-in
function T.test_handin_off_by_default()
    local Q = qolNS()
    QW.available = { { questID = 900 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(#QW.calls, 0)
end
function T.test_handin_only_listed_quests()
    local Q = qolNS(); Q.Set("writAuto", true)
    QW.active, QW.available = { { questID = 77, isComplete = true } }, { { questID = 78 }, { questID = 901 } }
    Q.OnEvent("GOSSIP_SHOW"); eq(table.concat(QW.calls, ","), "SelectAvailableQuest(901)")
    QW.calls = {}; QW.active = { { questID = 77, isComplete = true }, { questID = 950, isComplete = true } }
    Q.OnEvent("GOSSIP_SHOW"); eq(table.concat(QW.calls, ","), "SelectActiveQuest(950)", "a finished crate quest first")
    QW.calls = {}; QW.quest = 78; Q.OnEvent("QUEST_DETAIL"); eq(#QW.calls, 0, "another quest on the same NPC is untouched")
    QW.quest = 901; Q.OnEvent("QUEST_DETAIL"); eq(table.concat(QW.calls, ","), "AcceptQuest(nil)")
    QW.calls = {}; QW.completable = true; Q.OnEvent("QUEST_PROGRESS"); eq(table.concat(QW.calls, ","), "CompleteQuest(nil)")
end
function T.test_handin_no_reward_choice_only()
    local Q = qolNS(); Q.Set("writAuto", true)
    QW.quest, QW.choices = 950, 2
    Q.OnEvent("QUEST_COMPLETE"); eq(#QW.calls, 0, "a reward choice blocks auto-complete")
    QW.choices = 0; Q.OnEvent("QUEST_COMPLETE"); eq(table.concat(QW.calls, ","), "GetQuestReward(0)")
end
function T.test_handin_shift_and_combat_skip()
    local Q = qolNS(); Q.Set("writAuto", true)
    QW.available = { { questID = 900 } }
    QW.shift = true; Q.OnEvent("GOSSIP_SHOW"); eq(#QW.calls, 0, "Shift skips")
    QW.shift, QW.combat = false, true; Q.OnEvent("GOSSIP_SHOW"); eq(#QW.calls, 0, "never in combat")
end

---------------------------------------------------------------- F261 trade spam filter
local function line(Q, msg, author, o)
    o = o or {}
    return Q.SpamFilter(nil, "CHAT_MSG_CHANNEL", msg, author or "Seller-Realm", "", "2. Trade - City", "", "", o.chan or 2, 2, o.base or "Trade - City", 0, o.id or math.random(1e9), o.guid or "Player-1-0001")
end
function T.test_spam_gold_boost_port_recruit_hidden()
    local Q = qolNS()
    eq(line(Q, "WTS cheap gold, fast delivery visit www goldshop com"), true, "gold seller")
    eq(line(Q, "Selling Deadmines boost, 5g per run"), true, "boost")
    eq(line(Q, "WTS portals to Darnassus 2g"), true, "port for gold")
    eq(line(Q, "<Night Watch> is recruiting all classes for raids, whisper for info"), true, "guild recruit")
    eq(line(Q, "LF guild, casual mage lvl 40"), false, "a guild seeker is not hidden")
    eq(line(Q, "WTS [Linen Cloth] x20 PST"), false, "a plain trade post stays")
end
function T.test_dark_portal_group_not_hidden()
    local Q = qolNS()
    eq(line(Q, "LFM Hellfire, at the Dark Portal, summons available"), false)
end
function T.test_whole_word_port_not_in_report()
    local Q = qolNS()
    eq(line(Q, "Please report the bot in Westfall, 2g reward lol"), false)
end
function T.test_friend_guild_party_never_hidden()
    local Q = qolNS()
    _G.UnitName = function() return "Torpor" end
    _G.IsGuildMember = function(n) return n == "Guildie" end
    _G.UnitInParty = function(n) return n == "Partner" end
    _G.C_FriendList = { IsFriend = function(g) return g == "Player-1-F" end }
    for _, w in ipairs({ { "Torpor-Realm" }, { "Guildie-Realm" }, { "Partner-Realm" }, { "Pal-Realm", "Player-1-F" } }) do
        eq(line(Q, "WTS boost carry runs cheap", w[1], { guid = w[2] }), false, w[1])
    end
end
function T.test_forever_names_guild_and_self_never_hidden()
    -- Forever: chat senders say "First-Surname", the roster "First Surname", UnitName "First", "Surname"
    local Q = qolNS()
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    _G.IsInGuild = function() return true end
    _G.IsGuildMember = function() return false end
    local ns = _G.TorporSim
    ns.Comm = { InGuild = function(s) return ns.NameKey(s) == "ann ironfoot" end } -- Comm.lua's roster keys (NameKey)
    eq(line(Q, "WTS boost carry runs cheap", "Ann-Ironfoot"), false, "a guildmate")
    eq(line(Q, "WTS boost carry runs cheap", "Maltahl-Furyvein"), false, "me")
    eq(line(Q, "WTS boost carry runs cheap", "Maltahl-Otherguy"), true, "another Maltahl is not me")
end
function T.test_two_tabs_one_decision()
    local Q = qolNS()
    local calls = 0
    local real = Q.SpamVerdict
    Q.SpamVerdict = function(...) calls = calls + 1; return real(...) end
    eq(line(Q, "WTS boost", nil, { id = 42 }), true); eq(line(Q, "WTS boost", nil, { id = 42 }), true)
    eq(calls, 1, "the second chat frame reuses the verdict of line 42")
    Q.SpamVerdict = real
end
function T.test_repeat_within_60s_hidden()
    local Q = qolNS()
    eq(line(Q, "WTS [Copper Bar] stacks"), false)
    QW.now = QW.now + 30
    eq(line(Q, "WTS [Copper Bar] stacks"), true, "same sender, same text within 60 s")
    QW.now = QW.now + 90
    eq(line(Q, "WTS [Copper Bar] stacks"), false, "after 60 s it shows again")
end
function T.test_secret_author_skipped_and_general_off()
    local Q = qolNS()
    eq(Q.SpamFilter(nil, "CHAT_MSG_CHANNEL", "WTS boost", Mock.SECRET, "", "", "", "", 2, 2, "Trade", 0, 7, "g"), false)
    eq(line(Q, "WTS boost", nil, { chan = 1, base = "General" }), false, "General only with the extra option")
    Q.Set("spamGeneral", true)
    eq(line(Q, "WTS boost", nil, { chan = 1, base = "General" }), true)
    Q.Set("spam", false)
    eq(line(Q, "WTS boost"), false, "off")
    assert(#Q.Hidden() >= 1, "hidden lines kept for /tsim spam")
end

---------------------------------------------------------------- F264 QoL game settings
function T.test_never_touched_when_never_on()
    local Q = qolNS({ cvars = { showTutorials = "1", SpellQueueWindow = "400" } })
    Q.OnEvent("PLAYER_ENTERING_WORLD"); Q.OnEvent("PLAYER_REGEN_DISABLED"); Q.OnEvent("PLAYER_REGEN_ENABLED")
    eq(QW.cvars.showTutorials, "1"); eq(QW.cvars.SpellQueueWindow, "400"); eq(_G.TorporSimDB.qolSaved, nil)
end
function T.test_prior_tutorial_value_survives_reload()
    local Q = qolNS({ cvars = { showTutorials = "1" } })
    Q.SetCVarOpt("tutorials", true); eq(QW.cvars.showTutorials, "0")
    local db = _G.TorporSimDB
    Q = qolNS({ cvars = { showTutorials = "0" }, db = db }) -- /reload: the game keeps 0
    Q.SetCVarOpt("tutorials", true) -- applied again: the saved prior value is not overwritten by our own 0
    Q.SetCVarOpt("tutorials", false); eq(QW.cvars.showTutorials, "1", "the player's own value comes back")
    eq((_G.TorporSimDB.qolSaved or {}).showTutorials, nil, "and is forgotten")
end
function T.test_restore_after_crash_on_login()
    local Q = qolNS({ cvars = { ClipCursor = "0" } })
    Q.SetCVarOpt("clip", true)
    eq(QW.cvars.ClipCursor, "0", "not clipped out of combat")
    Q.OnEvent("PLAYER_REGEN_DISABLED"); eq(QW.cvars.ClipCursor, "1")
    local db = _G.TorporSimDB -- the game crashes mid-fight: ClipCursor stays 1
    Q = qolNS({ cvars = { ClipCursor = "1" }, db = db })
    Q.OnEvent("PLAYER_ENTERING_WORLD"); eq(QW.cvars.ClipCursor, "0", "restored at the next login")
end
function T.test_never_overwrites_saved_value()
    local Q = qolNS({ cvars = { ClipCursor = "0" } })
    Q.SetCVarOpt("clip", true)
    Q.OnEvent("PLAYER_REGEN_DISABLED"); Q.OnEvent("PLAYER_REGEN_DISABLED")
    eq(_G.TorporSimDB.qolSaved.ClipCursor, "0", "a second enter keeps the first saved value")
    Q.OnEvent("PLAYER_REGEN_ENABLED"); eq(QW.cvars.ClipCursor, "0")
end
function T.test_missing_cvar_no_row()
    local Q = qolNS({ cvars = { showTutorials = "1", UnitNamePlayerGuild = "1" } })
    local keys = {}
    for _, r in ipairs(Q.CVarRows()) do keys[r.key] = true end
    assert(keys.tutorials and keys.guildNames, "rows for CVars the client has")
    assert(not keys.petNames, "no row for a CVar the client lacks")
end
function T.test_pet_names_reapplied_once_per_session()
    local Q = qolNS({ cvars = { UnitNameFriendlyPetName = "1" } })
    Q.SetCVarOpt("petNames", true); eq(QW.cvars.UnitNameFriendlyPetName, "0")
    QW.cvars.UnitNameFriendlyPetName = "1" -- the game resets it at login
    Q.OnEvent("PLAYER_ENTERING_WORLD"); eq(QW.cvars.UnitNameFriendlyPetName, "0", "applied again once")
    QW.cvars.UnitNameFriendlyPetName = "1" -- the player changed it in the game's options
    Q.OnEvent("PLAYER_ENTERING_WORLD"); eq(QW.cvars.UnitNameFriendlyPetName, "1", "a later change stands")
end
function T.test_cvar_waits_out_combat()
    local Q = qolNS({ cvars = { SpellQueueWindow = "400" } })
    QW.combat = true
    Q.SetSpellQueue(150); eq(QW.cvars.SpellQueueWindow, "400", "nothing changes in combat")
    QW.combat = false; Q.OnEvent("PLAYER_REGEN_ENABLED"); eq(QW.cvars.SpellQueueWindow, "150")
    Q.SetSpellQueue(nil); eq(QW.cvars.SpellQueueWindow, "400", "off restores the game value")
end

---------------------------------------------------------------- F154 Tarnished Undermine Real
local function realNS()
    local Q, ns = qolNS()
    QW.inst = 230
    _G.GetInstanceInfo = function() return "Blackrock Depths", "party", 1, "", 5, 0, false, QW.inst end
    _G.GetNumLootItems = function() return #(QW.loot or {}) end
    _G.GetLootSlotLink = function(i) return QW.loot[i].link end
    _G.GetLootSourceInfo = function(i) return QW.loot[i].guid, 1 end
    return Q, ns
end
local function corpse(npc) return "Creature-0-1-230-1-" .. npc .. "-0000ABCDEF" end
function T.test_first_kill_today_blinks()
    local Q = realNS()
    Q.OnEvent("ENCOUNTER_END", 227, "Bael'gar", 1, 5, 1)
    eq(Q.RealPending() and Q.RealPending().enc, 227)
end
function T.test_second_kill_same_day_silent()
    local Q = realNS()
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1); Q.RealClick()
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1); eq(Q.RealPending(), nil)
end
function T.test_daily_reset_rearms()
    local Q = realNS()
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1); Q.RealClick()
    QW.now = QW.now + 3601
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1); eq(Q.RealPending().enc, 227)
end
function T.test_failed_encounter_ignored()
    local Q = realNS()
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 0); eq(Q.RealPending(), nil)
    QW.inst = 36 -- the Deadmines: not a Real dungeon
    Q.OnEvent("ENCOUNTER_END", 1, "x", 1, 5, 1); eq(Q.RealPending(), nil)
end
function T.test_learns_npc_from_real_in_loot()
    local Q = realNS()
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1)
    QW.loot = { { link = "|Hitem:2589|h[Linen]|h", guid = corpse(9016) }, { link = "|Hitem:226404|h[Tarnished Undermine Real]|h", guid = corpse(9016) } }
    Q.OnEvent("LOOT_OPENED"); eq(Q.RealPending(), nil, "the Real's corpse clears it")
    eq(_G.TorporSimDB.realLearn[227], 9016, "boss npc learned")
end
function T.test_loot_matching_npc_clears_other_keeps()
    local Q = realNS()
    _G.TorporSimDB = { realLearn = { [227] = 9016 } }
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1)
    QW.loot = { { link = "|Hitem:2589|h[Linen]|h", guid = corpse(8888) } }
    Q.OnEvent("LOOT_OPENED"); eq(Q.RealPending().enc, 227, "another corpse keeps it")
    QW.loot = { { link = "|Hitem:2589|h[Linen]|h", guid = corpse(9016) } }
    Q.OnEvent("LOOT_OPENED"); eq(Q.RealPending(), nil, "the boss corpse clears it")
end
function T.test_click_and_leave_clear_three_misses_drop()
    local Q = realNS()
    for d = 1, 3 do
        Q.OnEvent("ENCOUNTER_END", 300, "x", 1, 5, 1); assert(Q.RealPending(), "kill " .. d)
        QW.inst = 0; Q.OnEvent("PLAYER_ENTERING_WORLD"); eq(Q.RealPending(), nil, "leaving clears")
        QW.inst = 230; QW.now = QW.now + 4000
    end
    Q.OnEvent("ENCOUNTER_END", 300, "x", 1, 5, 1); eq(Q.RealPending(), nil, "three kills without a Real: no more reminders")
end

function T.test_reals_chip_on_character_cards()
    local Q, ns = realNS()
    _G.C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3469 then return { quantity = 7 } end end }
    _G.TorporSimDB = { realLearn = { [227] = 9016, [228] = 9017, [229] = 9018 } }
    Q.OnEvent("ENCOUNTER_END", 227, "x", 1, 5, 1)
    eq(Q.RealsOwned(), 7); eq(Q.RealsLeft(), 2, "three learned bosses, one killed today")
    assert(loadfile(Mock.addon_dir .. "/Chars.lua"))("TorporSim", ns)
    local e = ns.Chars.Snap({})
    eq(e.reals, 7); eq(e.realLeft, 2)
    _G.TorporSimDB.chars = { ["Alt-Realm"] = { name = "Alt", realm = "Realm", reals = 3, realLeft = 4, realReset = QW.now - 1 },
        ["Main-Realm"] = { name = "Main", realm = "Realm", reals = 9, realLeft = 1, realReset = QW.now + 100 } }
    local by = {}
    for _, c in ipairs(ns.Chars.Cards({})) do by[c.name] = c end
    eq(by.Alt.reals, 3); eq(by.Alt.realLeft, nil, "after the daily reset an alt's count is unknown")
    eq(by.Main.realLeft, 1)
    eq(plain(ns.Chars.RealChip(by.Main)), "9 · 1 left today"); eq(plain(ns.Chars.RealChip(by.Alt)), "3")
    eq(ns.Chars.RealChip({}), nil, "no Reals: no chip")
end

return T
