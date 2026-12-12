-- F395 Grind picker + zone mob board (Where.lua 'Grind' chip, lead line in Session.lua's farm run, John tools in Tools.lua; spec
-- blackthornes-farmer.md 3.5): level window, rares out, style orders, move-on threshold, all-zones keeps the local same-name mob, skip list
-- (bounded, kept across reloads), secure target button (attributes only out of combat, raid marker only through the secure type), tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- level 20 in Hillsbrad; row = { kind, name, zone, lo, hi, spawns, { {item, pct, qty} }, "x,y;x,y" }
local function row(name, zone, lv, item) return { "m", name, zone, lv, lv, 10, { { item, 100, 1 } }, "40,40;41,41" } end
local PRICE = { [1] = 6000, [2] = 6000, [3] = 5000, [4] = 1000, [5] = 99999, [6] = 3000, [7] = 9000 }
local function rows()
    return {
        row("Murloc", "Hillsbrad", 19, 1), row("Boar", "Hillsbrad", 21, 2), row("Wolf", "Hillsbrad", 22, 3), row("Rat", "Hillsbrad", 17, 4),
        row("Old Bite", "Hillsbrad", 20, 5), row("Bear", "Hillsbrad", 23, 6), row("Crab", "Hillsbrad", 16, 6),
        { "d", "Deadmines", "Westfall", 18, 22, 0, {}, "" },
    }
end
local function opts(extra)
    local o = { level = 20, zone = "Hillsbrad", style = "gph", price = function(id) return PRICE[id], "ah" end, own = {},
        isRare = function(n) return n == "Old Bite" end }
    for k, v in pairs(extra or {}) do o[k] = v end
    return o
end
local function setup()
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return Mock.combat end
    Mock.combat = false
    local ns = Mock.load("Json", "Zones", "Farms", "Where")
    return ns.Where, ns
end
local function names(list) local o = {}; for i, r in ipairs(list) do o[i] = r.name end return table.concat(o, ",") end

function T.test_window_is_minus_three_to_plus_two_and_rares_are_out()
    local W = setup()
    local l = W.GrindRows(rows(), opts({ style = "easy" }))
    eq(names(l), "Rat,Murloc,Boar,Wolf", "L17..L22 for level 20; Crab L16, Bear L23, the rare and the dungeon are out")
    local w = W.GrindRows(rows(), opts({ style = "easy", window = { -4, 3 } }))
    eq(#w, 6, "the window is an option")
end

function T.test_styles_order_the_same_rows_differently()
    local W = setup()
    local own = { Murloc = { k = 30, c = 39801, i = { [1] = 30 } }, Boar = { k = 5, c = 0, i = {} }, Rat = { k = 5, c = 0, i = {} } }
    local function by(s) return names(W.GrindRows(rows(), opts({ style = s, own = own }))) end
    eq(by("gph"), "Murloc,Boar,Wolf,Rat", "gold per hour")
    eq(by("gpk"), "Boar,Murloc,Wolf,Rat", "gold per kill")
    eq(by("xp"), "Wolf,Murloc,Boar,Rat", "XP speed")
    eq(by("easy"), "Rat,Murloc,Boar,Wolf", "lowest level first")
    eq(by("new"), "Wolf,Boar,Rat,Murloc", "fewest own kills first, then name")
    local m = W.GrindRows(rows(), opts({ own = own }))
    local byName = {}
    for _, r in ipairs(m) do byName[r.name] = r end
    eq(byName.Murloc.guess, false, "20+ own kills: measured"); eq(byName.Wolf.guess, true, "site estimate: guessed (shown with ~)")
    eq(byName.Rat.kills, 5)
end

function T.test_hidden_mobs_and_unknown_numbers_are_not_rows()
    local W, ns = setup()
    ns.Farms.Hide("mob", "Boar", true)
    local l = W.GrindRows(rows(), opts({ style = "easy" }))
    assert(not names(l):find("Boar"), "a hidden mob is not offered")
    local r = rows(); r[#r + 1] = row("#77", "Hillsbrad", 20, 1)
    assert(not names(W.GrindRows(r, opts())):find("#"), "an unknown npc id is not a board row")
end

function T.test_move_on_needs_twenty_percent_better_or_an_outgrown_mob()
    local W = setup()
    local function r(n, g) return { name = n, zone = "Z", level = 20, gph = g, perKill = g, xph = g } end
    local rowsA = { r("Best", 120), r("Cur", 100) }
    local l = W.GrindLead(rowsA, "Cur", "gph")
    eq(l.move, true, "exactly 20% better: move on"); eq(l.mob, "Best")
    assert(l.text:find("Move on", 1, true) and l.text:find("Best", 1, true))
    l = W.GrindLead({ r("Best", 119), r("Cur", 100) }, "Cur", "gph")
    eq(l.move, false, "19% is not enough"); assert(l.text:find("Next: Best", 1, true), l.text)
    l = W.GrindLead({ r("Best", 100) }, "Gone", "gph")
    eq(l.move, true, "the mob you farm left the window (outgrown): move on")
    l = W.GrindLead({ r("Best", 100) }, nil, "gph")
    eq(l.move, false); eq(l.text, "Next: Best")
    eq(W.GrindLead({}, "Cur", "gph"), nil, "nothing fits: no lead (the board lists zones)")
    for i = 1, #l.text do assert(l.text:byte(i) < 128, "no glyphs the font lacks") end
end

function T.test_xp_per_kill_follows_the_level_difference()
    local W = setup()
    eq(W.XPKill(20, 20), 145, "45 + 5 x level at the same level")
    assert(W.XPKill(22, 20) > W.XPKill(21, 20) and W.XPKill(21, 20) > W.XPKill(20, 20))
    assert(W.XPKill(17, 20) < W.XPKill(19, 20) and W.XPKill(19, 20) < W.XPKill(20, 20))
    eq(W.XPKill(10, 20), 0, "grey mobs give nothing")
end

function T.test_all_zones_keeps_the_local_same_named_mob()
    local W = setup()
    local r = rows()
    r[#r + 1] = { "m", "Murloc", "Westfall", 20, 20, 10, { { 7, 100, 1 } }, "10,10" } -- richer, but not here
    r[#r + 1] = row("Gnoll", "Westfall", 20, 6)
    local local1 = W.GrindRows(r, opts())
    assert(not names(local1):find("Gnoll"), "this zone only by default")
    local all = W.GrindRows(r, opts({ allZones = true }))
    assert(names(all):find("Gnoll"), "all zones adds near-level mobs elsewhere")
    local n = 0
    for _, x in ipairs(all) do if x.name == "Murloc" then n = n + 1; eq(x.zone, "Hillsbrad", "the local Murloc stays") end end
    eq(n, 1, "one row per name")
    local far = W.GrindRows(r, opts({ allZones = true, zone = "Silverpine" }))
    local m
    for _, x in ipairs(far) do if x.name == "Murloc" then m = x end end
    assert(m, "no local one: a Murloc from somewhere is still offered")
end

function T.test_skip_list_is_kept_across_reload_and_restores()
    local W = setup()
    W.GrindSkip("mob", "Boar|Hillsbrad", true)
    W.GrindSkip("zone", "Westfall", true)
    local W2 = Mock.load("Json", "Zones", "Farms", "Where").Where -- a reload: the saved table is read again
    eq(W2.GrindSkipCount(), 2)
    local l = W2.GrindRows(rows(), opts({ style = "easy", skip = W2.GrindStore().skip }))
    assert(not names(l):find("Boar"), "skipped mob is out")
    local z = W2.GrindRows({ row("Fox", "Westfall", 20, 1) }, opts({ zone = "Westfall", skip = W2.GrindStore().skip }))
    eq(#z, 0, "skipped zone is out")
    local list = W2.GrindSkipList()
    eq(#list, 2); eq(list[1].kind == "mob" or list[2].kind == "mob", true)
    W2.GrindSkip("mob", "Boar|Hillsbrad", false)
    eq(W2.GrindSkipCount(), 1, "restored")
end

function T.test_skip_list_is_bounded_and_keeps_the_newest()
    local W = setup()
    for i = 1, W.SKIP_CAP + 25 do W.GrindSkip("mob", "Mob" .. i .. "|Z", true) end
    eq(W.GrindSkipCount(), W.SKIP_CAP, "capped")
    local s = W.GrindStore().skip.mob
    assert(s["Mob" .. (W.SKIP_CAP + 25) .. "|Z"], "the newest is kept"); assert(not s["Mob1|Z"], "the oldest is dropped")
    _G.TorporSimCharDB.grind = { style = 7, allZones = "x", skip = { mob = { a = "x" }, zone = 5 } }
    local st = W.GrindStore()
    eq(st.style, "gph", "a damaged table is reset"); eq(W.GrindSkipCount(), 0)
end

function T.test_zones_that_fit_are_listed_when_no_mob_does()
    local W, ns = setup()
    local z = W.GrindZones(20)
    assert(#z > 0 and z[1].name, "the levelling zone list (W.WhereToQuest) answers")
    W.GrindSkip("zone", z[1].name, true)
    local z2 = W.GrindZones(20)
    assert(z2[1] == nil or z2[1].name ~= z[1].name, "a skipped zone is not suggested")
    assert(ns.Zones)
end

function T.test_target_button_is_secure_attributes_only_and_never_in_combat()
    local W = setup()
    local made, setAttr, raid = 0, {}, 0
    _G.UIParent = {}
    _G.SetRaidTarget = function() raid = raid + 1 end
    _G.CreateFrame = function(_, _, _, tmpl)
        made = made + 1
        local b = { tmpl = tmpl }
        setmetatable(b, { __index = function() return function() end end })
        b.SetAttribute = function(_, k, v) setAttr[k] = v end
        return b
    end
    Mock.combat = true
    eq(W.GrindButton(1, "Boar"), nil, "no button work in combat")
    eq(made, 0)
    Mock.combat = false
    local b = W.GrindButton(1, "Boar")
    assert(b and made == 1, "built out of combat"); eq(b.tmpl, "SecureActionButtonTemplate")
    eq(setAttr.type1, "macro"); assert(setAttr.macrotext1:find("/targetexact Boar", 1, true))
    eq(setAttr["shift-type1"], "raidtarget", "the skull is the secure type, one click = one action")
    eq(setAttr["shift-marker1"], 8)
    assert(not setAttr.macrotext1:find("/tm", 1, true))
    W.GrindButton(1, "Wolf\n/run bad()|r")
    assert(not setAttr.macrotext1:find("\n/run", 1, true) and not setAttr.macrotext1:find("|", 1, true), "a name cannot add a macro line")
    local before = 0
    for _ in pairs(setAttr) do before = before + 1 end
    Mock.combat = true
    eq(W.GrindButton(1, "Rat"), nil); eq(setAttr.macrotext1:find("Rat", 1, true), nil, "attributes untouched in combat")
    Mock.combat = false
    eq(raid, 0, "SetRaidTarget is never called from Lua")
    eq(W.GrindMacro("Boar"), "/targetexact Boar")
end

function T.test_lead_line_in_the_farm_run_stats()
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 20 end
    _G.GetRealZoneText = function() return "Hillsbrad" end
    _G.IsInInstance = function() return false end
    local ns = Mock.load("Json", "Settings", "Zones", "Session", "Farms", "Where", "Tools")
    ns.GD = { Data = function() return { farms = { rows = rows(), items = {} } } end }
    local W, S, F = ns.Where, ns.Session, ns.Farms
    W.price = function() return function(id) return PRICE[id], "ah" end end -- the valuer the page uses, here the fixture's
    S.FarmStart()
    _G.TorporSimCharDB.farmRun.mobs = { Rat = { k = 12, i = {} } }
    _G.TorporSimCharDB.farmRun.kills = 12
    local st = S.FarmStats(F)
    assert(st.lead and st.lead.text, "the run stats carry the lead")
    eq(st.lead.move, true, "Rat farms 3 levels under you: something better is in reach")
    assert(F.LeadLine(st):find("Move on", 1, true))
    eq(F.LeadLine(nil), nil)
    -- John
    for _, n in ipairs({ "grind.board", "grind.style", "grind.skip" }) do assert(ns.Tools.reg[n], "registered: " .. n) end
    eq(ns.Tools.reg["grind.board"].kind, "read"); eq(ns.Tools.reg["grind.style"].kind, "action")
    local b = ns.Tools.Call("grind.board", { n = 3 }).r
    eq(#b.rows, 3); assert(b.rows[1].name and b.rows[1].level, "name and level")
    local blob = ns.Json.encode(b)
    assert(not blob:find("perKill") and not blob:find("perHour") and not blob:find("kills") and not blob:find("%d%d%d%d"), "no own numbers leave: " .. blob)
    assert(not ns.Json.encode(b):find("%d+,%d+;"), "no spot lists")
    eq(ns.Tools.Call("grind.style", { style = "xp" }).r, true); eq(W.GrindStore().style, "xp")
    eq(ns.Tools.Call("grind.skip", { mob = "Rat", zone = "Hillsbrad", on = true }).r, true)
    eq(W.GrindSkipCount(), 1)
    local longName = string.rep("n", 60)
    eq(ns.Tools.Call("grind.skip", { mob = longName, zone = string.rep("z", 60), on = true }).r, true)
    assert(W.GrindStore().skip.mob[W.SkipKey(longName, string.rep("z", 60))], "tool and rows cut the key the same way")
end

-- the folded-in page: the Grind section draws rows with item icons and ASCII only, a skipped mob moves to the Skipped list, combat redraws nothing
local texts = {}
local function newFrame()
    local f = { text = "", shown = false, scripts = {}, attrs = {} }
    texts[#texts + 1] = f
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "SetAttribute" then return function(s, a, v) s.attrs[a] = v end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "ScrollBar" then return nil end
        return function(s) return s end
    end })
end
local function alltext() local t = {}; for _, f in ipairs(texts) do t[#t + 1] = tostring(f.text) end return table.concat(t, "\n") end
function T.test_page_grind_section_rows_skip_and_combat()
    Mock.reset()
    texts = {}
    _G.print = function() end
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent, _G.Minimap, _G.UISpecialFrames, _G.SlashCmdList, _G.GameTooltip = newFrame(), nil, {}, {}, nil
    _G.UnitLevel = function() return 20 end
    _G.GetRealZoneText = function() return "Hillsbrad" end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return Mock.combat end
    Mock.combat = false
    local errs = {}
    _G.geterrorhandler = function() return function(e) errs[#errs + 1] = e end end
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Zones", "Farms", "Rares", "Where", "Journal", "JournalView")
    ns.GD = { Data = function() return { farms = { rows = rows(), items = {} }, rares = { z = { Hillsbrad = { { id = 1, n = "Old Bite", lv = "20", sp = { { 1, 1 } } } } } } } end, Installed = function() return false end }
    ns.Where.price = function() return function(id) return PRICE[id], "ah" end end
    ns.UI.Open("where")
    ns.Where.SetGrind(true)
    ns.Where.Refresh()
    assert(#errs == 0, tostring(errs[1]))
    local txt = alltext()
    assert(txt:find("Grind: mobs near your level", 1, true) and txt:find("Boar", 1, true) and txt:find("Next: Murloc", 1, true), txt:gsub("\n+", " | "):sub(1, 900))
    assert(txt:find("Click a mob to target it", 1, true))
    for i = 1, #txt do assert(txt:byte(i) < 128 or txt:byte(i) == 194 or txt:byte(i) == 183, "no glyphs the font lacks") end
    local sec = ns.Where.buttons[1]
    assert(sec and sec.attrs.type1 == "macro" and sec.attrs.macrotext1:find("/targetexact", 1, true), "rows are secure buttons")
    ns.Where.GrindSkip("mob", "Murloc|Hillsbrad", true)
    ns.Where.Refresh()
    assert(not alltext():find("Next: Murloc", 1, true) or alltext():find("Skipped (1)", 1, true))
    local n0 = #texts
    Mock.combat = true
    ns.Where.Refresh()
    eq(#texts, n0, "nothing is drawn or moved in combat")
    eq(ns.Where.dirty, true, "redrawn when combat ends")
    -- Grind off but secure buttons exist: still no Hide in combat, and the redraw is queued
    ns.Where.SetGrind(false); ns.Where.dirty = nil
    local hid = 0
    for _, b in pairs(ns.Where.buttons) do b.Hide = function() hid = hid + 1 end end
    ns.Where.Refresh()
    eq(hid, 0, "no Hide on a secure button in combat"); eq(ns.Where.dirty, true, "dirty even with Grind off")
    Mock.combat = false
    ns.Where.Refresh()
    assert(hid > 0, "hidden once out of combat")
    -- early-return states hide the stale row buttons
    ns.Where.SetGrind(true); ns.Where.Refresh()
    local shownRows = 0
    for _, b in pairs(ns.Where.buttons) do b.Show = function(s) s.shown = true end; b.Hide = function(s) s.shown = false end; b.shown = true end
    ns.Where.GrindSkip("zone", "Hillsbrad", true) -- nothing fits: early return
    ns.Where.Refresh()
    for _, b in pairs(ns.Where.buttons) do if b.shown then shownRows = shownRows + 1 end end
    eq(shownRows, 0, "no stale clickable row over the zone list")
    _G.geterrorhandler = nil
end

return T
