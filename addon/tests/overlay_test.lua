local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function frame(rec)
    local f
    f = setmetatable({}, { __index = function(_, k)
        return function(s, ...) if rec then rec[#rec + 1] = k end return s end
    end })
    return f
end
local function load(over)
    Mock.reset(over)
    _G.TorporSimDB = { ui = { bags = over and over.bags } }
    _G.CreateFrame = function() return frame() end
    local ns = { On = function() end }
    ns.OwnedItems = function() return (over and over.owned) or {} end
    ns.Wanted = function(id) return id == 777 and { slot = "1", rank = 2 } or nil end
    ns.Delta = function() return 5 end
    assert(loadfile(Mock.addon_dir .. "/Overlay.lua"))("TorporSim", ns)
    return ns
end

function T.test_badge_for()
    local O = load().Overlay
    assert(O.BadgeFor({ top = { { rank = 1, owned = "equipped" } } }) == "green")
    assert(O.BadgeFor({ top = { { rank = 1 }, { rank = 3, owned = "equipped" } } }) == "yellow")
    assert(O.BadgeFor({ top = { { rank = 1 } } }) == "red")
    assert(O.BadgeFor({ top = {} }) == nil and O.BadgeFor(nil) == nil)
    assert(O.BadgeFor({ badge = "red", top = {} }) == "red")
end

function T.test_load_without_blizzard_frames()
    for _, k in ipairs({ "CharacterFrame", "LootFrame", "ContainerFrame_Update", "hooksecurefunc" }) do _G[k] = nil end
    local ns = load()
    ns.Overlay.OnEvent("PLAYER_LOGIN")
    ns.Overlay.RefreshBadges(); ns.Overlay.RefreshLoot()
end

function T.test_bag_hook_only_when_option_on()
    local calls = {}
    _G.hooksecurefunc = function(n) calls[#calls + 1] = n end
    _G.ContainerFrame_Update = function() end
    load({ bags = false }).Overlay.Install()
    assert(#calls == 0, "installed with option off")
    load({ bags = true }).Overlay.Install()
    assert(#calls == 1 and calls[1] == "ContainerFrame_Update")
    _G.hooksecurefunc, _G.ContainerFrame_Update = nil, nil
end

function T.test_upgrade_notice_once()
    local owned = {}
    local ns = load({ owned = owned })
    local out = {}
    local oldprint = _G.print
    _G.print = function(s) out[#out + 1] = s end
    ns.Overlay.Scan(true)
    owned[777] = true
    ns.Overlay.Scan(); ns.Overlay.Scan()
    owned[777] = nil; ns.Overlay.Scan(); owned[777] = true; ns.Overlay.Scan()
    _G.print = oldprint
    assert(#out == 1, #out)
    assert(out[1]:find("#2"), out[1])
end

function T.test_login_does_not_snapshot_empty_bags()
    local owned = {}
    local ns = load({ owned = owned })
    local out, oldprint = {}, _G.print
    _G.print = function(s) out[#out + 1] = s end
    ns.Overlay.Install() -- PLAYER_LOGIN: bags still empty
    owned[777] = true -- bags fill in; first scan is the baseline, not a "tag den på" notice
    ns.Overlay.Scan()
    _G.print = oldprint
    assert(#out == 0, #out)
end

function T.test_no_setscript_on_blizzard_frames()
    local rec = {}
    _G.CharacterFrame = frame(rec)
    _G.GroupLootFrame1 = frame(rec)
    _G.hooksecurefunc = function() end
    local ns = load()
    ns.Overlay.Install()
    for _, k in ipairs(rec) do assert(k ~= "SetScript", "SetScript on Blizzard frame") end
    local hooks = 0
    for _, k in ipairs(rec) do if k == "HookScript" then hooks = hooks + 1 end end
    assert(hooks >= 2, hooks)
    _G.CharacterFrame, _G.GroupLootFrame1, _G.hooksecurefunc = nil, nil, nil
end

local BQ
local function bigq() if not BQ then BQ = {}; for i = 1, 600 do BQ[i] = { n = "q" .. i } end end return BQ end
-- F076: custom-content badge + tint on the quest frames (quest ids the guild's quest data does not know)
function T.test_quest_kind_needs_data_and_unknown_id()
    local ns = load()
    local O = ns.Overlay
    assert(O.QuestKind(5) == nil, "no quest data: never claim custom")
    ns.QuestGraph = { Graph = function() return { q = bigq() } end, Entry = function(id) return bigq()[id] end }
    assert(O.QuestKind(5) == nil)
    ns.QuestGraph = { Graph = function() return { q = {} } end, Entry = function() return nil end }
    assert(O.QuestKind(99999) == nil, "empty table")
    ns.QuestGraph = { Graph = function() return { q = { [5] = { n = "x" } } } end, Entry = function() return nil end }
    assert(O.QuestKind(99999) == nil, "partial table")
    ns.QuestGraph = { Graph = function() return { q = bigq() } end, Entry = function(id) return bigq()[id] end }
    assert(O.QuestKind(99999) == "custom")
    assert(O.QuestKind(nil) == nil and O.QuestKind("x") == nil and O.QuestKind(0) == nil)
end

function T.test_refresh_quest_badge_tints_and_clears()
    local ns = load()
    local O = ns.Overlay
    ns.QuestGraph = { Graph = function() return { q = bigq() } end, Entry = function(id) return bigq()[id] end }
    local colour, text, shown = nil, nil, nil
    local title = setmetatable({}, { __index = function(_, k) return function(s, ...)
        if k == "SetTextColor" then colour = { ... } elseif k == "SetText" then text = ... elseif k == "Show" then shown = true elseif k == "Hide" then shown = false end
        return s end end })
    _G.QuestInfoTitleHeader = title
    _G.QuestInfoFrame = { questLog = false }
    _G.GetQuestID = function() return 424242 end
    assert(O.RefreshQuestBadge(false) == "custom")
    assert(colour and colour[3] > 0.8 and colour[1] < 0.9, "purple tint")
    assert(shown == true and text == "Not in guild data")
    _G.GetQuestID = function() return nil end
    assert(O.RefreshQuestBadge(false) == nil)
    assert(shown == false and colour[1] == 1 and colour[2] == 0.82 and colour[3] == 0, "default gold restored")
    _G.TorporSimDB.ui.questBadge = false
    _G.GetQuestID = function() return 424242 end
    assert(O.RefreshQuestBadge(false) == nil, "option off")
    _G.QuestInfoTitleHeader, _G.QuestInfoFrame, _G.GetQuestID = nil, nil, nil
end

function T.test_badge_log_mode_combat_and_untouched_title()
    local ns = load()
    local O = ns.Overlay
    ns.QuestGraph = { Graph = function() return { q = bigq() } end, Entry = function(id) return bigq()[id] end }
    local sets = 0
    _G.QuestInfoTitleHeader = setmetatable({}, { __index = function(s, k) return function(self) if k == "SetTextColor" then sets = sets + 1 end return self end end })
    _G.GetQuestLogSelection = function() return 3 end
    _G.GetQuestLogTitle = function() return "t", 1, nil, nil, nil, nil, nil, 424242 end
    assert(O.RefreshQuestBadge(true) == "custom", "log mode reads the selected entry id")
    local n = sets
    _G.InCombatLockdown = function() return true end
    assert(O.RefreshQuestBadge(true) == nil and sets == n, "combat: no repaint")
    _G.InCombatLockdown = function() return false end
    _G.GetQuestLogTitle = function() return "t", 1, nil, nil, nil, nil, nil, 5 end
    assert(O.RefreshQuestBadge(true) == nil) -- known: restores (we painted it)
    local m = sets
    assert(O.RefreshQuestBadge(true) == nil and sets == m, "title we did not paint is left alone")
    _G.QuestInfoTitleHeader, _G.GetQuestLogSelection, _G.GetQuestLogTitle, _G.InCombatLockdown = nil, nil, nil, nil
end

function T.test_quest_badge_hook_and_tools()
    local calls = {}
    _G.hooksecurefunc = function(n) calls[#calls + 1] = n end
    _G.QuestInfo_Display = function() end
    local reg = {}
    local ns = load()
    ns.Tools = { Register = function(n, d) reg[n] = d; return true end }
    ns.Overlay.Install(); ns.Overlay.Install()
    local c = 0
    for _, n in ipairs(calls) do if n == "QuestInfo_Display" then c = c + 1 end end
    assert(c == 1, "hooked once, got " .. c)
    assert(reg["quest.custom"] and reg["quest.custom"].kind == "read")
    assert(reg["quest.badge"] and reg["quest.badge"].kind == "action")
    ns.QuestGraph = { Graph = function() return { q = bigq() } end, Entry = function(id) return bigq()[id] end }
    local r = reg["quest.custom"].run({ quest = 99999 })
    assert(r.custom == true and r.quest == 99999)
    assert(reg["quest.badge"].run({ on = false }) == false and _G.TorporSimDB.ui.questBadge == false)
    assert(reg["quest.badge"].run({ on = "false" }) == false and _G.TorporSimDB.ui.questBadge == false)
    assert(reg["quest.badge"].run({ on = "true" }) == true and _G.TorporSimDB.ui.questBadge == true)
    assert(reg["quest.badge"].run({ on = true }) == true and _G.TorporSimDB.ui.questBadge == true)
    _G.hooksecurefunc, _G.QuestInfo_Display = nil, nil
end

return T
