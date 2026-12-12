-- Talents tab: layout data (TalentData.lua from OneForAll) in string order, grid states, next talent, unknown-class fallback,
-- grid fits the pane at the minimum window size, and the tab builds and refreshes with mock frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "GetWidth" then return function() return 546 end end
        if k == "GetHeight" then return function() return 280 end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        return function(s) return s end
    end })
end

local function load(withUI)
    Mock.reset()
    _G.TorporSimCharDB, _G.TorporSimDB, _G.CreateFrame, _G.GetNumTalents, _G.GetTalentInfo = nil, nil, nil, nil, nil
    local ns = {}
    local tab
    if withUI then
        _G.CreateFrame = function() return newFrame() end
        ns.UI = { AddTab = function(key, label, build, refresh, count) tab = { key = key, build = build, refresh = refresh, count = count } end }
    end
    for _, f in ipairs({ "Theme", "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    return ns, tab
end

local SHAMAN = { -- wow_mock.lua TREE (0-based row, col) per tree
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{3,0},{3,1},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,0},{0,1},{0,2},{1,0},{1,1},{1,2},{2,0},{2,2},{2,3},{3,0},{3,1},{3,2},{3,3},{4,0},{4,1},{4,2},{5,2},{6,1} },
    { {0,1},{0,2},{1,0},{1,1},{1,2},{1,3},{2,0},{2,1},{2,2},{3,0},{3,1},{3,2},{4,1},{4,2},{5,2},{6,1} },
}
local CLASSES = { "WARRIOR", "PALADIN", "HUNTER", "ROGUE", "PRIEST", "SHAMAN", "MAGE", "WARLOCK", "DRUID" }

function T.test_layout_in_string_order_per_class()
    local ns = load()
    for _, cls in ipairs(CLASSES) do
        local lay = assert(ns.Talents.Layout(cls), cls)
        assert(#lay == 3, cls)
        for t, tree in ipairs(lay) do
            assert(#tree.talents >= 10 and tree.rows >= 5 and tree.rows <= 11, cls .. t)
            local seen = {}
            for i, c in ipairs(tree.talents) do
                assert(c.col >= 1 and c.col <= 4 and c.max >= 1 and c.max <= 5 and c.name, cls .. t .. ":" .. i)
                local key = c.row * 10 + c.col
                assert(not seen[key], cls .. " duplicate square " .. c.name); seen[key] = true
                local p = tree.talents[i - 1]
                assert(not p or p.row < c.row or (p.row == c.row and p.col < c.col), cls .. " order " .. c.name)
            end
        end
    end
    -- shaman squares = the client's trait positions the string is read from
    local lay = ns.Talents.Layout("shaman")
    for t = 1, 3 do
        assert(#lay[t].talents == #SHAMAN[t], t)
        for i, rc in ipairs(SHAMAN[t]) do assert(lay[t].talents[i].row == rc[1] + 1 and lay[t].talents[i].col == rc[2] + 1, t .. ":" .. i) end
    end
    assert(lay[2].talents[2].name == "Thundering Strikes" and lay[2].talents[2].spellId, "spell id from TalentSpellIDs")
end

function T.test_grid_states_and_diff()
    local ns = load()
    local TL = ns.Talents
    local g = TL.Grid("05-0530", "05-0350-1", "SHAMAN")
    local e = g[2].cells
    assert(e[2].have == 5 and e[2].want == 3 and e[2].state == "extra")
    assert(e[3].have == 3 and e[3].want == 5 and e[3].state == "need")
    assert(e[1].state == "none" and g[1].cells[2].state == "ok")
    assert(g[3].cells[1].state == "need" and g[3].cells[1].want == 1)
    assert(g[2].have == 8 and g[2].want == 8 and g[3].want == 1)
    local none = TL.Grid("05", nil, "SHAMAN")
    assert(none[1].cells[2].state == "ok" and none[1].cells[2].want == nil and none[1].want == nil)
    -- Diff names come from the layout now; 2 + 2 + 1 points differ
    local d = TL.Diff("05-0530", "05-0350-1")
    assert(#d == 3 and d[1].name == "Thundering Strikes" and d[1].max == 5, d[1].name)
    assert(TL.DiffPoints("05-0530", "05-0350-1") == 5)
end

function T.test_next_talent_tree_with_most_points_lowest_row_first()
    local ns = load()
    local TL = ns.Talents
    -- Enhancement (2nd tree) has most recommended points: its first missing point, rows before later rows
    local n, rank, tree = TL.NextTalent("5", "5-0530-1", "SHAMAN")
    assert(n == "Thundering Strikes" and rank == 1 and tree == 2, tostring(n))
    n, rank = TL.NextTalent("5-02", "5-0530-1", "SHAMAN")
    assert(n == "Thundering Strikes" and rank == 3)
    n = TL.NextTalent("5-053", "5-0530-1", "SHAMAN")
    assert(n == "Improved Healing Wave", tostring(n)) -- then the next tree
    assert(TL.NextTalent("5-053-1", "5-0530-1", "SHAMAN") == nil)
    assert(TL.NextTalent("5", nil, "SHAMAN") == nil)
end

function T.test_unknown_class_falls_back_to_plain_diff()
    local ns = load()
    local TL = ns.Talents
    assert(TL.Layout("FOO") == nil and TL.Grid("1", "2", "FOO") == nil)
    _G.UnitClass = function() return "Foo", "FOO" end
    local n, rank, tree = TL.NextTalent("0-1", "0-13", "FOO")
    assert(n == "talent 2" and rank == 1 and tree == 2, tostring(n))
end

function T.test_grids_fit_pane_at_min_window()
    local ns = load()
    local TL = ns.Talents
    local W, H = 720 - 150 - 24, 460 - 30 - 40 - 28 - 8 -- UI.MIN_W - SIDE_W - 24; MIN_H - title - head - foot - 8
    for _, cls in ipairs(CLASSES) do
        local rows = 0
        for _, tr in ipairs(TL.Layout(cls)) do rows = math.max(rows, tr.rows) end
        for _, bottom in ipairs({ TL.BOTTOM, TL.BOTTOM_ADV }) do
            local h = H - TL.TOP - bottom
            local cs = TL.CellSize(W, h, rows)
            assert(cs >= 20, cls .. " cell " .. cs)
            assert(12 * cs + 2 * TL.GAP <= W and TL.HEAD + rows * cs <= h, cls)
        end
    end
end

function T.test_tab_builds_refreshes_and_counts()
    local ns, tab = load(true)
    assert(tab and tab.key == "talents" and tab.count)
    local cur = "5-0530"
    ns.CollectTalents = function() return cur end
    local pane = newFrame()
    tab.build(pane)
    tab.refresh()
    assert(tab.count() == "")
    TorporSimDB = { plan = { talents = "5-0550-1" } }
    tab.refresh()
    assert(tab.count() == 3)
    assert(ns.Talents.SetRecommended("5-0530"))
    tab.refresh()
    assert(tab.count() == "")
    _G.UnitClass = function() return "Foo", "FOO" end -- no layout: the plain list
    tab.refresh()
    _G.CreateFrame = nil
end

-- guild Talents page: a build string -> per-talent ranks on the class layout, marked as a build, with level notes; the tree view
-- draws it, shows the build's rank text and lights a talent on Highlight
function T.test_build_grid_maps_string_to_ranks_and_view_draws_it()
    local ns = load(true)
    local TL = ns.Talents
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    local str = "053503001-055030310051002051-03"
    local g = TL.BuildGrid("0-5", str, nil, { ["Thundering Strikes"] = "lvl 10-14" })
    assert(g[1].want == 17 and g[2].want == 31 and g[3].want == 3, g[1].want .. "/" .. g[2].want .. "/" .. g[3].want)
    local c = g[2].cells[2]
    assert(c.name == "Thundering Strikes" and c.want == 5 and c.have == 0 and c.state == "need" and c.build and c.note == "lvl 10-14")
    assert(g[1].cells[2].want == 5 and g[2].cells[1].want == 0 and g[2].cells[1].have == 5 and g[2].cells[1].state == "extra")
    assert(g[2].cells[1].note == nil and g[3].cells[16].want == 0)
    for t, part in ipairs({ "053503001", "055030310051002051", "03" }) do -- every digit lands on its talent, the rest are 0
        for i, cell in ipairs(g[t].cells) do assert(cell.want == (tonumber(part:sub(i, i)) or 0), t .. ":" .. i) end
    end
    assert(TL.BuildGrid("", "1", "FOO") == nil, "no layout: nil")
    local v = TL.NewTrees(newFrame())
    v.Set(g)
    local b = v.cells[2][2]
    assert(b.data == c and b.rank.text == "5/5" and v.heads[2].pts.text:find("31"), tostring(b.rank.text))
    local marked
    b.mark.SetShown = function(_, on) marked = on end
    v.Highlight("Thundering Strikes"); assert(marked == true)
    v.Highlight(nil); assert(marked == false)
    _G.CreateFrame, _G.UnitClass = nil, nil
end

-- F208: next-talent glow (pure parts, button lookup retry, John tool)
local function glowSetup()
    local ns = load(false)
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    return ns, ns.Talents
end

function T.test_next_cell_uses_current_rank()
    local ns, TL = glowSetup()
    local rec = "2-0-0"
    local c1 = TL.NextCell("", rec, "SHAMAN")
    assert(c1 and c1.have == 0 and c1.want >= 1 and c1.spellId, "first point")
    local c2 = TL.NextCell("1", rec, "SHAMAN") -- an unapplied click raised currentRank
    assert(c2 and c2.name == c1.name and c2.have == 1, "same talent rank 2 or the next one")
    assert(TL.NextCell("2-0-0", rec, "SHAMAN") == nil, "nothing missing")
    assert(TL.NextCell("", nil, "SHAMAN") == nil, "no build")
    _G.UnitClass = nil
end

function T.test_glow_targets_pulse_and_preview()
    local ns, TL = glowSetup()
    local g = TL.GlowTargets("", "2-1-0", "SHAMAN", false, true)
    assert(#g == 1 and g[1].kind == "next" and g[1].pulse == true, "pulse when a point is free")
    g = TL.GlowTargets("", "2-1-0", "SHAMAN", false, false)
    assert(g[1].pulse == false and g[1].locked == true, "still glow, locked, when no point")
    g = TL.GlowTargets("", "2-1-0", "SHAMAN", true, true)
    assert(#g >= 3 and g[1].kind == "next", "preview adds the whole build")
    local sum = 0
    for _, e in ipairs(g) do if e.kind == "build" then assert(e.taken and e.total); sum = sum + e.total end end
    assert(sum >= 2)
    _G.UnitClass = nil
end

function T.test_button_retry_limit()
    local ns, TL = glowSetup()
    local looks, waits = 0, 0
    local ok = TL.FindButtonRetry(function() looks = looks + 1; return nil end, function(fn) waits = waits + 1; fn() end)
    assert(ok == false and looks == 20, "20 lookups, then quiet: " .. looks)
    looks = 0
    local btn = {}
    local got = TL.FindButtonRetry(function() looks = looks + 1; if looks == 3 then return btn end end, function(fn) fn() end)
    assert(got == btn and looks == 3)
    _G.UnitClass = nil
end

function T.test_node_for_spell_and_tool()
    local ns, TL = glowSetup()
    _G.C_ClassTalents = { GetActiveConfigID = function() return 7 end }
    _G.C_Traits = {
        GetConfigInfo = function() return { treeIDs = { 1 } } end,
        GetTreeNodes = function() return { 11, 12 } end,
        GetNodeInfo = function(_, n) return { entryIDs = { n * 10 } } end,
        GetEntryInfo = function(_, e) return { definitionID = e + 1 } end,
        GetDefinitionInfo = function(d) return { spellID = d == 111 and 555 or 666 } end,
    }
    assert(TL.NodeForSpell(555) == 11 and TL.NodeForSpell(666) == 12 and TL.NodeForSpell(1) == nil)
    ns.Tools = nil
    local reg = {}
    ns.Tools = { Register = function(n, d) reg[n] = d; return true end }
    TL.RegisterTools()
    assert(reg["talents.next"] and reg["talents.next"].kind == "read")
    assert(TL.SetRecommended("2-0-0"))
    local want = TL.NextCell("", "2-0-0", "SHAMAN")
    local r = reg["talents.next"].run({})
    assert(type(r) == "table")
    assert(r.name == want.name and r.rank == want.have + 1 and r.tree == want.tree and r.free == false,
        "tool fields: " .. tostring(r.name) .. "/" .. tostring(r.rank) .. "/" .. tostring(r.tree) .. "/" .. tostring(r.free))
    _G.C_ClassTalents, _G.C_Traits, _G.UnitClass = nil, nil, nil
end

-- review round 1
local function hookSetup()
    local ns, TL = glowSetup()
    local calls, timers = 0, {}
    TL.RedrawGlow = function() calls = calls + 1 end
    _G.hooksecurefunc = function() end
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    return ns, TL, function() return calls end, timers
end
local function runTimers(timers) local n = 0; while #timers > 0 and n < 50 do n = n + 1; table.remove(timers, 1)() end end

function T.test_hookwindow_retries_until_map_has_buttons()
    local ns, TL, calls, timers = hookSetup()
    local onShow
    _G.PlayerSpellsFrame = { nodeIDToButton = {}, HookScript = function(_, _, fn) onShow = fn end }
    TL.HookWindow()
    assert(onShow, "hooked")
    onShow()
    for _ = 1, 3 do table.remove(timers, 1)() end
    assert(calls() == 0 and #timers == 1, "empty map keeps retrying, no redraw")
    _G.PlayerSpellsFrame.nodeIDToButton[11] = {}
    runTimers(timers)
    assert(calls() == 1, "redraw once the map has a button: " .. calls())
    _G.PlayerSpellsFrame, _G.hooksecurefunc, _G.C_Timer, _G.UnitClass = nil, nil, nil, nil
end

function T.test_hookwindow_tries_all_candidates()
    local ns, TL = hookSetup()
    local got
    _G.PlayerSpellsFrame = { HookScript = function() error("boom") end }
    _G.ClassTalentFrame = { HookScript = function(_, _, fn) got = fn end }
    TL.HookWindow()
    assert(got, "second candidate hooked after the first failed")
    local n = 0
    _G.ClassTalentFrame.HookScript = function() n = n + 1 end
    TL.HookWindow()
    assert(n == 0, "hooked once")
    _G.PlayerSpellsFrame, _G.ClassTalentFrame, _G.hooksecurefunc, _G.C_Timer, _G.UnitClass = nil, nil, nil, nil, nil
end

function T.test_hookwindow_failed_hook_not_marked()
    local ns, TL = hookSetup()
    _G.PlayerSpellsFrame = { HookScript = function() error("boom") end }
    TL.HookWindow()
    local got
    _G.PlayerSpellsFrame = { HookScript = function(_, _, fn) got = fn end }
    TL.HookWindow()
    assert(got, "a failed hook can be retried")
    _G.PlayerSpellsFrame, _G.hooksecurefunc, _G.C_Timer, _G.UnitClass = nil, nil, nil, nil
end

local function glowWorld(shown)
    local ns, TL = glowSetup()
    assert(TL.SetRecommended("2-0-0"))
    local want = TL.NextCell("", "2-0-0", "SHAMAN")
    _G.C_ClassTalents = { GetActiveConfigID = function() return 7 end }
    _G.C_Traits = {
        GetConfigInfo = function() return { treeIDs = { 1 } } end,
        GetTreeNodes = function() return { 11 } end,
        GetNodeInfo = function() return { entryIDs = { 1 } } end,
        GetEntryInfo = function() return { definitionID = 2 } end,
        GetDefinitionInfo = function() return { spellID = want.spellId } end,
    }
    _G.UnitCharacterPoints = function() return 1 end
    local rec = { btnAnim = 0, texAnim = 0, alphaErr = false }
    local function tex()
        local t = newFrame()
        t.CreateAnimationGroup = function()
            rec.texAnim = rec.texAnim + 1
            return { CreateAnimation = function() return { SetFromAlpha = function() error("x") end, SetToAlpha = function() error("x") end, SetDuration = function() end } end,
                SetLooping = function() end, Play = function() end, Stop = function() end }
        end
        return t
    end
    local btn = { CreateTexture = function() rec.tex = rec.tex or tex(); return rec.tex end,
        CreateFontString = function() return newFrame() end,
        CreateAnimationGroup = function() rec.btnAnim = rec.btnAnim + 1; return {} end }
    _G.PlayerSpellsFrame = { nodeIDToButton = { [11] = btn }, IsShown = function() return shown end }
    return ns, TL, rec
end
local function glowClean()
    _G.PlayerSpellsFrame, _G.C_ClassTalents, _G.C_Traits, _G.UnitCharacterPoints, _G.UnitClass, _G.C_Timer = nil, nil, nil, nil, nil, nil
end

function T.test_glow_pulse_on_own_texture_and_alpha_pcall()
    local ns, TL, rec = glowWorld(true)
    TL.RedrawGlow()
    assert(rec.tex, "glow texture drawn")
    assert(rec.btnAnim == 0, "no animation on the Blizzard button")
    assert(rec.texAnim == 1, "pulse on our texture")
    glowClean()
end

function T.test_glow_skipped_when_window_hidden()
    local ns, TL, rec = glowWorld(false)
    TL.RedrawGlow()
    assert(rec.tex == nil, "nothing drawn on a hidden window")
    glowClean()
end

function T.test_trait_node_changed_debounced()
    local ns, TL, rec = glowWorld(true)
    local timers = {}
    _G.C_Timer = { After = function(_, fn) timers[#timers + 1] = fn end }
    TL.QueueRedraw(); TL.QueueRedraw(); TL.QueueRedraw()
    assert(#timers == 1, "one pending redraw: " .. #timers)
    assert(rec.tex == nil, "not drawn yet")
    timers[1]()
    assert(rec.tex, "drawn after the delay")
    TL.QueueRedraw()
    assert(#timers == 2, "can queue again")
    glowClean()
end

function T.test_trait_event_register_error_does_not_kill_tab()
    Mock.reset()
    _G.TorporSimCharDB, _G.TorporSimDB = nil, nil
    local regs = {}
    _G.CreateFrame = function()
        local f = newFrame()
        rawset(f, "RegisterEvent", function(_, e)
            if e == "TRAIT_NODE_CHANGED" then error("unknown event") end
            regs[e] = true
        end)
        return f
    end
    local tab
    local ns = { UI = { AddTab = function(key) tab = key end } }
    for _, f in ipairs({ "Theme", "TalentData", "TalentSpellIDs", "Talents" }) do assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns) end
    assert(tab == "talents", "Talents tab still registered")
    assert(regs.PLAYER_REGEN_ENABLED, "redraw after combat")
    _G.CreateFrame = nil
end

function T.test_glow_retry_lasts_beyond_half_second()
    local ns, TL = glowWorld(true)
    local timers = {}
    local n = 0
    TL.FindButtonRetry(function() n = n + 1 end, function(fn) timers[#timers + 1] = fn end)
    for _ = 1, 40 do local t = table.remove(timers, 1); if not t then break end; t() end
    assert(n >= 20, "retries beyond 0.5s: " .. n)
    glowClean()
end

function T.test_node_map_not_cached_when_empty()
    local ns, TL = glowWorld(true)
    local want = TL.NextCell("", "2-0-0", "SHAMAN")
    local nodes = {}
    local orig = _G.C_Traits.GetTreeNodes
    _G.C_Traits.GetTreeNodes = function() return nodes end
    assert(TL.NodeForSpell(want.spellId) == nil)
    nodes[1] = 11
    assert(TL.NodeForSpell(want.spellId) == 11, "empty map was not cached")
    glowClean()
end

-- F314: the plan as an overlay + side pane on the game's talent window (draw only; learning stays Blizzard's)
local function paneWorld(opts)
    opts = opts or {}
    local ns, TL = glowSetup()
    local made = {}
    _G.CreateFrame = function(kind, name, parent)
        local f = newFrame(); f.name, f.parent = name, parent
        f.IsShown = function(s) return s.shown end
        made[#made + 1] = f
        return f
    end
    local win = { shown = opts.shown ~= false, IsShown = function(s) return s.shown end, nodeIDToButton = { [11] = {} },
        CreateFontString = function() return newFrame() end }
    _G.PlayerSpellsFrame = win
    _G.InCombatLockdown = function() return opts.combat or false end
    if opts.off then ns.Swap = { UseBlizzard = function() return true end, Register = function() end } end
    return ns, TL, win, made
end
local function paneClean() _G.PlayerSpellsFrame, _G.CreateFrame, _G.InCombatLockdown, _G.UnitClass = nil, nil, nil, nil end

function T.test_pane_model_lists_what_differs_and_the_next_point()
    local ns, TL = glowSetup()
    local m = TL.PaneModel("", "2-0-0", "SHAMAN")
    assert(m.head:find("2 points"), m.head)
    assert(m.nextText and m.nextText:find(TL.NextCell("", "2-0-0", "SHAMAN").name, 1, true), tostring(m.nextText))
    assert(#m.rows >= 1 and m.rows[1].have == 0 and m.rows[1].want >= 1)
    local none = TL.PaneModel("", nil, "SHAMAN")
    assert(#none.rows == 0 and none.nextText == nil and none.head:find("No plan"), none.head)
    local same = TL.PaneModel("2-0-0", "2-0-0", "SHAMAN")
    assert(#same.rows == 0 and same.head:find("matches"), same.head)
    local big = TL.PaneModel("", "5555555555555555-5555555555555555-5555555555555555", "SHAMAN")
    assert(#big.rows <= 10 and big.more > 0, "capped: " .. #big.rows)
    _G.UnitClass = nil
end

function T.test_overlay_is_on_by_default_and_follows_the_swap_setting()
    local ns, TL = glowSetup()
    assert(TL.On() == true)
    ns.Swap = { UseBlizzard = function(k) return k == "talents" end }
    assert(TL.On() == false, "Use Blizzard's talent window: overlay off")
    _G.UnitClass = nil
end

function T.test_side_pane_shows_on_the_open_game_window_only_when_on()
    local ns, TL, win, made = paneWorld()
    TL.RefreshPane()
    local pane = _G.TorporSimTalentPane or made[#made]
    assert(pane and pane.parent == win and pane.shown == true, "pane child of the game window, shown")
    win.shown = false; TL.RefreshPane()
    assert(pane.shown == false, "window closed: pane hidden")
    paneClean()
    ns, TL, win, made = paneWorld({ off = true })
    TL.RefreshPane()
    assert(#made == 0, "off: nothing built")
    paneClean()
end

function T.test_side_pane_leaves_combat_alone()
    local ns, TL, win, made = paneWorld({ combat = true })
    TL.RefreshPane()
    assert(#made == 0, "no frames built in combat")
    paneClean()
end

function T.test_our_talents_tab_hides_while_the_overlay_is_on_and_the_game_window_exists()
    local ns, TL = glowSetup()
    local hide
    ns.UI = { AddTab = function() end, SetTabAutoHide = function(k, fn) assert(k == "talents"); hide = fn end, layoutTabs = function() end }
    TL.RegisterTabHide()
    assert(hide, "registered")
    assert(hide() == false, "no game talent window: tab stays")
    _G.PlayerSpellsFrame = { nodeIDToButton = {} }
    assert(hide() == true, "overlay on + game window: tab hidden")
    ns.Swap = { UseBlizzard = function() return true end }
    assert(hide() == false, "Use Blizzard's: tab back")
    _G.PlayerSpellsFrame, _G.UnitClass = nil, nil
end

function T.test_ui_auto_hide_removes_the_tab_from_the_bar_and_back()
    Mock.reset()
    local ns = Mock.load("Settings", "UI")
    ns.UI.AddTab("zz_t", "ZZ", function() end, function() end)
    assert(ns.UI.IsTabVisible("zz_t") == true)
    local off = false
    ns.UI.SetTabAutoHide("zz_t", function() return not off end)
    assert(ns.UI.IsTabVisible("zz_t") == false, "auto hidden")
    off = true
    assert(ns.UI.IsTabVisible("zz_t") == true, "back")
end

function T.test_swap_registration_and_john_tools()
    local ns, TL = glowSetup()
    local got
    ns.Swap = { Register = function(k, o) got = { k = k, o = o } end, UseBlizzard = function() return false end }
    TL.RegisterSwap()
    assert(got and got.k == "talents" and type(got.o.custom) == "function" and got.o.label == "talent plan overlay", "swap row")
    local reg, set = {}, nil
    ns.Tools = { Register = function(n, d) reg[n] = d; return true end }
    ns.Swap.SetUseBlizzard = function(k, v) set = { k, v } end
    TL.RegisterTools()
    assert(reg["talents.set_overlay"] and reg["talents.set_overlay"].kind == "action")
    assert(reg["talents.set_overlay"].run({ on = false }) == true and set[1] == "talents" and set[2] == true, "off = use Blizzard's")
    assert(reg["talents.set_overlay"].run({ on = true }) == true and set[2] == false)
    _G.UnitClass = nil
end

function T.test_pane_follows_points_even_with_the_glow_switched_off()
    local ns, TL, win, made = paneWorld()
    _G.TorporSimCharDB = { glow = false }
    TL.RedrawGlow()
    local pane = made[#made]
    assert(pane and pane.shown == true, "RedrawGlow refreshes the pane with glow off")
    paneClean(); _G.TorporSimCharDB = nil
end

return T
