-- Palette.lua (F069): Ctrl+K command palette. Search over tabs + settings + commands + dungeon aliases (spec naowh-core-small A), the
-- changed-from-default count, the per-setting reset, the key guard (edit box / combat) and the John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function fresh()
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "Palette")
    local P = ns.Palette
    -- a small fixed world: tabs through a UI stub
    ns.UI = { AllTabKeys = function() return { "market", "io" } end, TabLabel = function(k) return ({ market = "Market", io = "Import/Export" })[k] end,
        Open = function(k) ns.UI.opened = k end }
    P.Reset()
    return ns, P
end
local function labels(r) local o = {}; for i, e in ipairs(r) do o[i] = e.label end; return o end
local function has(r, pat) for _, e in ipairs(r) do if e.label:find(pat, 1, true) then return e end end end

function T.test_word_start_match()
    local _, P = fresh()
    assert(has(P.Search("tool"), "Tooltip") or has(P.Search("flig"), "Flight timer"), "word start finds a setting")
    assert(has(P.Search("flig"), "Flight timer"))
    assert(not has(P.Search("zzzq"), "Flight"), "garbage matches nothing")
end

function T.test_loose_match_needs_three_letters()
    local _, P = fresh()
    assert(has(P.Search("flt"), "Flight timer"), "3 letters, in order, same first letter")
    eq(#P.Search("ft"), 0, "two letters loose: nothing")
end

function T.test_exact_before_loose()
    local _, P = fresh()
    local r = P.Search("tips")
    assert(r[1] and r[1].label:lower():find("tips", 1, true), "the word-start hit first: " .. tostring(r[1] and r[1].label))
end

function T.test_tab_name_alone_matches_nothing()
    local _, P = fresh()
    for _, e in ipairs(P.Search("market")) do assert(e.kind ~= "setting" or e.label:lower():find("market", 1, true), "a tab name alone lists no settings: " .. e.label) end
    assert(has(P.Search("market"), "Market"), "the tab itself is found")
end

function T.test_help_text_word_start_only()
    local _, P = fresh()
    P.Add({ kind = "setting", label = "Zork switch", help = "hurls goblins", run = function() end })
    assert(has(P.Search("goblins"), "Zork"), "help word start")
    eq(#P.Search("gbn"), 0, "help is never matched loosely")
end

function T.test_max_seven_results()
    local _, P = fresh()
    assert(#P.Search("a") <= 7)
    assert(#P.Search("s") <= 7)
end

function T.test_dungeon_aliases_and_exclusions()
    local ns, P = fresh()
    local e = has(P.Search("sfk"), "Shadowfang")
    assert(e and e.kind == "dungeon", "alias sfk")
    assert(has(P.Search("brd"), "Blackrock Depths"))
    assert(has(P.Search("ony"), "Onyxia"))
    assert(has(P.Search("hyjal"), "Hyjal"))
    assert(has(P.Search("barrow"), "Barrow Deeps"))
    local f = assert(io.open(Mock.addon_dir .. "/Palette.lua")):read("*a"):lower()
    for _, bad in ipairs({ "molten core", "blackwing", "zul'gurub", "ruins of ahn", "temple of ahn", "aq20", "aq40", "bwl", "zg" }) do
        assert(not f:find(bad, 1, true), "excluded raid in Palette.lua: " .. bad)
    end
    for _, q in ipairs({ "mc", "bwl", "molten", "blackwing", "zg", "aq40" }) do
        for _, r in ipairs(P.Search(q)) do assert(r.kind ~= "dungeon", "no excluded raid via " .. q) end
    end
end

function T.test_run_opens_tab_and_refuses_in_combat()
    local ns, P = fresh()
    local r = has(P.Search("market"), "Market")
    assert(P.Run(r)); eq(ns.UI.opened, "market")
    _G.InCombatLockdown = function() return true end
    ns.UI.opened = nil
    local ok, why = P.Run(r)
    assert(not ok and why == "in combat"); eq(ns.UI.opened, nil)
    _G.InCombatLockdown = nil
end

function T.test_changed_count_and_reset()
    local ns, P = fresh()
    eq(P.ChangedCount(), 0)
    ns.Settings.Set("tips", false)
    ns.Settings.Set("timerDefault", 60)
    eq(P.ChangedCount(), 2)
    local keys = P.Changed()
    eq(keys[1], "timerDefault"); eq(keys[2], "tips") -- sorted
    assert(P.ResetSetting("tips")); eq(ns.Settings.Get("tips"), true)
    eq(P.ChangedCount(), 1)
    assert(not P.ResetSetting("noSuchKey"))
    eq(P.ResetAll(), 1); eq(P.ChangedCount(), 0)
end

function T.test_key_guard()
    local _, P = fresh()
    assert(P.KeyAllowed(), "idle: allowed")
    _G.GetCurrentKeyBoardFocus = function() return { GetObjectType = function() return "EditBox" end } end
    assert(not P.KeyAllowed(), "typing in an edit box: not stolen")
    _G.GetCurrentKeyBoardFocus = nil
    _G.InCombatLockdown = function() return true end
    assert(not P.KeyAllowed(), "combat: not opened")
    _G.InCombatLockdown = nil
end

function T.test_john_tools_registered_safe()
    local ns = fresh()
    for _, n in ipairs({ "palette.search", "palette.changed", "palette.reset_setting" }) do assert(ns.Tools.reg[n], n) end
    eq(ns.Tools.reg["palette.search"].kind, "read")
    local r = ns.Tools.Call("palette.search", { q = "flig" })
    assert(r.ok and type(r.r) == "table" and r.r[1], "search result")
    ns.Settings.Set("tips", false)
    local c = ns.Tools.Call("palette.changed", {})
    assert(c.ok and c.r.n == 1 and c.r.keys[1] == "tips")
    eq(ns.Tools.reg["palette.reset_setting"].kind, "prepare", "a reset needs the player's click")
    local pr = ns.Tools.Call("palette.reset_setting", { key = "tips" })
    assert(pr.ok and pr.r.prepared:find("Reset"), "prepared button")
    eq(ns.Settings.Get("tips"), false, "not reset before the click")
    assert(ns.Tools.Click(1)); eq(ns.Settings.Get("tips"), true)
end

function T.test_no_reset_all_command_and_bind_on_setting_change()
    local ns, P = fresh()
    assert(not has(P.Search("reset"), "Reset changed"), "no reset-all in the palette")
    local binds = 0
    P.Bind = function() binds = binds + 1 end
    ns.Settings.Set("palette", false)
    eq(binds, 1, "Bind runs when the palette setting changes")
end

function T.test_no_personal_data_in_results()
    local ns, P = fresh()
    for _, e in ipairs(P.Search("a")) do assert(not e.label:find("Non%-guild")) end
    local r = ns.Tools.Call("palette.search", { q = "a" })
    for _, x in ipairs(r.r) do eq(type(x.label), "string"); eq(x.run, nil, "no functions in a John result") end
end

return T
