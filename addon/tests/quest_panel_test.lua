-- F315: quest log + journal. Our quest list (F204) is the quest side panel of our world map (F308); JournalView takes the Adventure
-- Guide key (Forever's EncounterJournal has 0 tiers) with a toggle back to Blizzard's (Swap, F306); John tools (F300).
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local MAPS = { [1429] = { mapID = 1429, name = "Elwynn Forest", mapType = 3, parentMapID = 1415 },
    [1415] = { mapID = 1415, name = "Eastern Kingdoms", mapType = 2, parentMapID = 947 },
    [947] = { mapID = 947, name = "Azeroth", mapType = 1, parentMapID = 0 } }
local LAYER = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }
-- 1 in log, 2 open, 3 needs 2, 4 done, 5 level 40 (later), 6..20 more open ones (cap test)
local Q = {
    [1] = { n = "Wolves", l = 2, m = 1, z = "Elwynn Forest" },
    [2] = { n = "Kobolds", l = 4, m = 2, z = "Elwynn Forest" },
    [3] = { n = "More Kobolds", l = 6, m = 4, pg = { 2 }, z = "Elwynn Forest" },
    [4] = { n = "Old News", l = 1, m = 1, z = "Elwynn Forest" },
    [5] = { n = "Far Away", l = 40, m = 30, z = "Elwynn Forest" },
}
for i = 6, 20 do Q[i] = { n = "Chore " .. i, l = 5, m = 1, z = "Elwynn Forest" } end

local calls
local function setup()
    clean()
    Mock.reset()
    W.install({})
    Mock.client(W)
    calls = {}
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.UnitClass = function() return "x", "WARRIOR" end
    _G.UnitLevel = function() return 10 end
    _G.GetProfessions = function() return nil end
    _G.CreateVector2D = function(x, y) return { x = x, y = y } end
    _G.C_Map = {
        GetMapInfo = function(id) return MAPS[id] end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return nil end,
        GetMapArtLayers = function(id) if MAPS[id] then return { LAYER } end end,
        GetMapArtLayerTextures = function(id) local t = {}; for i = 1, 12 do t[i] = id * 100 + i end return t end,
        GetMapChildrenInfo = function() return {} end,
        GetMapRectOnMap = function() end,
        GetMapInfoAtPosition = function(id) return MAPS[id] end,
    }
    _G.C_QuestLog = {
        GetAllCompletedQuestIDs = function() return { 4 } end,
        GetNumQuestLogEntries = function() return 1 end,
        GetInfo = function(i) return { questID = 1, isHeader = false } end,
        GetLogIndexForQuestID = function(id) if id == 1 then return 3 end end,
        GetQuestWatchType = function() if calls.watched then return 0 end end, -- the client: no IsQuestWatched on C_QuestLog
        AddQuestWatch = function(id) calls[#calls + 1] = "add" .. id; calls.watched = true end, -- C_QuestLog.AddQuestWatch(questID)
        RemoveQuestWatch = function(id) calls[#calls + 1] = "rm" .. id; calls.watched = false end,
        SetSelectedQuest = function(id) calls[#calls + 1] = "sel" .. id end,
        SetAbandonQuest = function() calls[#calls + 1] = "setab" end,
    }
    _G.GetAbandonQuestName = function() return "Wolves" end
    _G.StaticPopup_Show = function(w, n) calls[#calls + 1] = "popup:" .. w .. ":" .. tostring(n) end
    local WM = _G.WorldMapFrame
    WM.GetMapID = function() return 1429 end
    WM.OnMapChanged = function() end
    _G.ToggleWorldMap = function() if WM:IsShown() then _G.HideUIPanel(WM) else _G.ShowUIPanel(WM) end end
    local ns = Mock.load("Json", "Settings", "Swap", "Zones", "Way", "Pin", "Marks", "MapLayer", "Tools", "Journal", "QuestGraph", "QuestList", "Map")
    ns.GD = { Data = function() return { qg = { q = Q, who = {} } } end }
    ns.QuestList.Stale()
    ns.MapData = { ["Elwynn Forest"] = { m = { 42, 65 }, s = {}, v = {} } }
    return ns, ns.Map, ns.QuestList
end

function T.test_map_rows_log_first_then_open_capped()
    local ns, MP, QL = setup()
    local r = QL.MapRows("Elwynn Forest", 12)
    eq(r.rows[1].id, 1, "in the log first"); eq(r.rows[1].st, "log")
    eq(r.rows[2].st, "open")
    eq(#r.rows, 12, "capped")
    eq(r.more, 5, "the rest counted") -- 1 log + 1 open + 15 chores = 17 workable (3 earlier, 4 done, 5 later excluded)
    eq(r.done, 1); eq(r.total, 20)
    for _, x in ipairs(r.rows) do assert(x.st == "log" or x.st == "open", x.st); assert(x.icon and x.icon ~= "", "icon on " .. x.name) end
    eq(QL.MapRows("Eastern Kingdoms", 12).rows[1], nil, "a continent has no quest rows")
end

function T.test_track_and_abandon_are_blizzard_calls_on_click()
    local ns, MP, QL = setup()
    eq(QL.Track(1), true); eq(calls[1], "add1", "added by quest id (log index is 3)")
    eq(QL.Track(1), true); eq(calls[2], "rm1", "tracked again: removed")
    eq(QL.Track(2), false, "not in the log: nothing to track")
    eq(QL.Abandon(1), true)
    eq(calls[3], "sel1"); eq(calls[4], "setab"); eq(calls[5], "popup:ABANDON_QUEST:Wolves", "Blizzard's own confirm")
    Mock.combat = true
    eq(QL.Track(1), false, "never in combat"); eq(QL.Abandon(1), false)
    Mock.combat = false
end

function T.test_side_panel_follows_map_and_toggles()
    local ns, MP = setup()
    MP.Open(1429)
    local p = MP.QuestPanelState()
    eq(p.shown, true, "on by default"); eq(p.zone, "Elwynn Forest"); eq(p.count, 12)
    MP.TogglePanel(); eq(MP.QuestPanelState().shown, false)
    eq(_G.TorporSimDB.worldMap.questPanel, false, "remembered")
    MP.TogglePanel(); MP.SetMap(1415)
    eq(MP.QuestPanelState().count, 0, "continent: no rows")
end

function T.test_panel_clicks_track_and_abandon()
    local ns, MP = setup()
    MP.Open(1429)
    local d = MP.QuestPanelState().rows[1]
    eq(d.id, 1)
    eq(MP.PanelClick(d, "RightButton"), true); eq(calls[1], "add1", "right-click tracks")
    _G.IsShiftKeyDown = function() return true end
    eq(MP.PanelClick(d, "RightButton"), true); eq(calls[#calls], "popup:ABANDON_QUEST:Wolves", "shift+right-click: Blizzard's confirm")
    eq(MP.PanelClick(MP.QuestPanelState().rows[2], "RightButton"), false, "an open quest is not in the log")
    eq(MP.QuestPanelState().rows[1].icon ~= nil, true, "icon")
end

function T.test_john_tools()
    local ns, MP = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "quests.map", "quests.track", "map.quests" }) do assert(TL.reg[n], n) end
    assert(not TL.reg["quests.abandon"], "abandon is not a tool")
    local res = TL.Call("quests.map", { zone = "Elwynn Forest" })
    eq(res.ok, true, tostring(res.err)); eq(res.r.rows[1].name, "Wolves")
    eq(TL.Call("quests.track", { id = 1 }).ok, true)
    eq(TL.Call("map.quests", {}).ok, true)
end

-- the Adventure Guide key: ours opens, key again closes, switch hands over to Blizzard's and back
function T.test_adventure_guide_key()
    Mock.reset()
    local opened, closed, blizz = 0, 0, 0
    local EJ = _G.CreateFrame and nil
    _G.TorporSimDB = {}
    _G.print = function() end
    _G.ToggleEncounterJournal = function() blizz = blizz + 1 end
    _G.hooksecurefunc = function(name, fn) local o = _G[name]; _G[name] = function(...) local r = o(...); fn(...); return r end end
    local ns = Mock.load("Swap", "Tools", "Journal", "JournalView")
    local JV = ns.JournalView
    ns.UI = { frame = { IsShown = function() return JV._shown end, Hide = function() JV._shown = false; closed = closed + 1 end } }
    JV.Show = function() JV._shown = true; opened = opened + 1 end -- the page opener, stubbed
    assert(ns.Swap.regs.journal, "registered with Swap"); eq(ns.Swap.regs.journal.frame, "EncounterJournal")
    _G.ToggleEncounterJournal()
    eq(opened, 1, "the key opens ours"); eq(blizz, 1)
    Mock.advance = nil
    JV.guideAt = -5
    _G.ToggleEncounterJournal()
    eq(closed, 1, "key again closes ours")
    _G.ToggleEncounterJournal(); eq(opened, 2)
    JV.GuideSwitch()
    eq(closed, 2, "switch closes ours"); eq(ns.Swap.UseBlizzard("journal"), true)
    eq(blizz, 4, "and asks the game's guide to open")
    local before = opened
    _G.ToggleEncounterJournal(); eq(opened, before, "with Blizzard's chosen ours stays shut")
    JV.GuideSwitch(); eq(ns.Swap.UseBlizzard("journal"), false, "toggle back"); eq(opened, before + 1, "and ours opens")
    for _, n in ipairs({ "journal.guide", "journal.switch" }) do assert(ns.Tools.reg[n], n) end
end
-- review: a real OnHide hook must not undo the switch (CloseGuide is programmatic), and an already shown EncounterJournal is not toggled shut
function T.test_switch_survives_onhide_hook_and_no_double_toggle()
    Mock.reset()
    _G.TorporSimDB = {}; _G.print = function() end
    local blizz = 0
    _G.ToggleEncounterJournal = function() blizz = blizz + 1 end
    _G.EncounterJournal = { IsShown = function() return true end }
    local ns = Mock.load("Swap", "Tools", "Journal", "JournalView")
    local JV = ns.JournalView
    local hook, shown = nil, false
    ns.UI = { frame = { IsShown = function() return shown end,
        Hide = function() shown = false; if hook then hook() end end,
        HookScript = function(_, _, fn) hook = fn end } }
    JV.Show = function() shown = true end
    JV.OpenGuide()
    assert(hook, "OnHide hooked")
    JV.GuideSwitch()
    eq(ns.Swap.UseBlizzard("journal"), true, "the OnHide hook did not wipe the session")
    eq(blizz, 0, "EncounterJournal already shown: no second toggle")
    shown = true; JV.guide = true; hook() -- the player closes ours with Esc: back to normal
    eq(ns.Swap.UseBlizzard("journal"), false, "a player close restores ours")
end
-- put the globals back after each test (the fake client replaces many)
for k, f in pairs(T) do
    T[k] = function() local ok, e = pcall(f); clean(); if not ok then error(e, 0) end end
end
return T
