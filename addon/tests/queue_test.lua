-- Queue.lua: TSIM-QUEUE1 import, the trade skill panel, Craft next, counting down.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function newFrame()
    local f = { text = "", shown = false, scripts = {}, events = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "RegisterEvent" then return function(s, e) s.events[e] = true end end
        if k == "UnregisterEvent" then return function(s, e) s.events[e] = nil end end
        if k == "SetWidth" then return function(s, x) s.width = x end end
        if k == "SetEnabled" then return function(s, v) s.enabled = v end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if type(k) == "string" and k:match("^[A-Z]") then return function(s) return s end end
    end })
end

local ITEMS = '[{"spellId":100,"itemId":1000,"name":"Elixir","qty":5,"orderId":42},{"spellId":200,"itemId":2000,"name":"Potion","qty":2},{"spellId":300,"itemId":3000,"name":"Mystery","qty":1}]'
local function str(ns, char, items, crcFix)
    local json = '{"v":1,"at":"2026-12-07","char":' .. (char or '{"name":"Maltahl","realm":"R"}') .. ',"items":' .. (items or ITEMS) .. '}'
    local s = ns.PackString("TSIM-QUEUE1", json)
    if crcFix then s = s:sub(1, -2) .. (s:sub(-1) == "0" and "1" or "0") end
    return s
end

local sent, frames
-- rows: window recipes { name, itemId, spellId, reagents = { {need, have} } }
local function setup(o)
    o = o or {}
    Mock.reset({ name = "Maltahl" })
    _G.TorporSimCharDB = nil
    sent, frames = {}, {}
    _G.print = function(s) sent[#sent + 1] = s end
    _G.CreateFrame = function() local f = newFrame(); frames[#frames + 1] = f; return f end
    _G.UIParent, _G.SlashCmdList = newFrame(), {}
    _G.InCombatLockdown = function() return o.combat or false end
    local rec = o.recipes or {
        { name = "Elixir", itemId = 1000, spellId = 100, reagents = { { 2, 7 }, { 1, 3 } } },
        { name = "Potion", itemId = 2000, spellId = 200, reagents = { { 1, 1 } } },
    }
    -- Forever's profession window (C_TradeSkillUI): reagent r of recipe s is item s * 10 + r
    local have, by = {}, {}
    for _, r in ipairs(rec) do by[r.spellId] = r; for k, x in ipairs(r.reagents) do have[r.spellId * 10 + k] = x[2] end end
    local CI = _G.C_Item or {}
    _G.C_Item = setmetatable({ GetItemCount = function(id) return have[id] or 0 end }, { __index = CI })
    _G.C_TradeSkillUI = { IsTradeSkillReady = function() return true end,
        GetBaseProfessionInfo = function() return { professionName = "Alchemy" } end,
        GetAllRecipeIDs = function() local t = {}; for _, r in ipairs(rec) do t[#t + 1] = r.spellId end; return t end,
        GetRecipeInfo = function(id) return { name = by[id].name, learned = true } end,
        GetRecipeSchematic = function(id) local sl = {}
            for k, x in ipairs(by[id].reagents) do sl[k] = { quantityRequired = x[1], reagents = { { itemID = id * 10 + k } } } end
            return { outputItemID = by[id].itemId, quantityMin = 1, reagentSlotSchematics = sl } end,
        CraftRecipe = function(id, n) sent.do_ = { id, n } end }
    _G.GetItemIcon = function(id) if id == 2000 then error("no") end return "icon" .. id end
    local ns = Mock.load("Json", "Import", "Queue")
    return ns
end

function T.test_import_queue_string()
    local ns = setup()
    local ok, msg = ns.ImportPlan(str(ns)) -- the Import box routes through ImportPlan
    assert(ok, msg)
    eq(#_G.TorporSimCharDB.queue.items, 3); eq(_G.TorporSimCharDB.queue.items[1].orderId, 42)
end

function T.test_wrong_char_refused()
    local ns = setup()
    local ok, msg = ns.Queue.Import(str(ns, '{"name":"Other","realm":"R"}'))
    assert(not ok and msg == "This queue is for Other", tostring(msg))
    assert(not _G.TorporSimCharDB or not _G.TorporSimCharDB.queue)
end

function T.test_bad_crc_refused()
    local ns = setup()
    local ok, msg = ns.Queue.Import(str(ns, nil, nil, true))
    assert(not ok and msg:find("Checksum mismatch"), tostring(msg))
end

function T.test_panel_lists_profession_lines()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    _G.TorporSimCharDB.professions = { Tailoring = { recipes = { { spellId = 300 } } } } -- Mystery belongs to another profession
    ns.Queue.Open(true)
    local P = ns.Queue.Panel()
    assert(P.shown and P.rows[1].line:find("Elixir x5") and P.rows[1].line:find("7/2 3/1"), tostring(P.rows[1].line))
    assert(P.rows[2].line:find("Potion x2"), P.rows[2].line)
    assert(not P.rows[3].line, "other-profession line hidden")
    local v = ns.Queue.View()
    eq(v[1].icon, "icon1000"); eq(v[2].icon, "Interface\\Icons\\INV_Misc_QuestionMark", "icon fallback")
    _G.TorporSimCharDB.professions = nil
    ns.Queue.Refresh()
    assert(P.rows[3].line:find("not known"), tostring(P.rows[3].line))
    assert(P.title.text:find("Alchemy"), P.title.text)
end

function T.test_craft_next_calls_craftrecipe_with_reagent_limit()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    assert(ns.Queue.CraftNext())
    eq(sent.do_[1], 100, "the recipe id"); eq(sent.do_[2], 3, "min(7/2, 3/1, qty 5)")
end

function T.test_decrement_on_create()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    for _ = 1, 4 do ns.Queue.OnCast(100); ns.Queue.OnLoot("You create: |cff|Hitem:1000:0|h[Elixir]|h|r.") end
    eq(ns.Queue.Items()[1].qty, 1, "cast + loot count once")
    ns.Queue.OnLoot("You create: |cff|Hitem:1000:0|h[Elixir]|h|r.") -- loot only (no cast seen)
    eq(ns.Queue.Items()[1].name, "Potion", "done line removed")
    assert(sent[1] and sent[1]:find("Order #42 done") and sent[1]:find("mail it"), tostring(sent[1]))
    ns.Queue.OnCast(200); eq(ns.Queue.Items()[1].qty, 1)
end

function T.test_combat_no_action()
    local ns = setup({ combat = true })
    assert(ns.Queue.Import(str(ns)))
    assert(not ns.Queue.CraftNext()); assert(sent.do_ == nil)
    ns.Queue.OnCast(100); eq(ns.Queue.Items()[1].qty, 5)
end

function T.test_craft_events_only_while_window_open_and_anchor_fallback()
    local ns = setup()
    local f
    for _, x in ipairs(frames) do if x.events.TRADE_SKILL_SHOW then f = x end end -- Queue's frame (Governor's loads first)
    assert(not f.events.CHAT_MSG_LOOT and not f.events.UNIT_SPELLCAST_SUCCEEDED, "idle: no craft events")
    f.scripts.OnEvent(f, "TRADE_SKILL_SHOW")
    assert(f.events.CHAT_MSG_LOOT, "window open: registered")
    f.scripts.OnEvent(f, "TRADE_SKILL_CLOSE")
    assert(not f.events.CHAT_MSG_LOOT and not f.events.UNIT_SPELLCAST_SUCCEEDED, "closed: unregistered")
    -- no TradeSkillFrame (replaced by another addon): panel still anchors on screen, no error
    _G.TradeSkillFrame = nil
    assert(ns.Queue.Import(str(ns))); ns.Queue.Open(true)
    assert(ns.Queue.Panel().shown)
end

-- F312: the queue is a tab of the professions window; "Beside" goes back
local function tabSetup()
    local ns = setup()
    _G.TorporSimDB = nil
    _G.TradeSkillFrame = newFrame(); _G.TradeSkillFrame.GetRight = function() return 500 end
    ns = Mock.load("Json", "Import", "Queue")
    assert(ns.Queue.Import(str(ns)))
    return ns
end
function T.test_queue_is_a_tab_by_default()
    local ns = tabSetup()
    eq(ns.Queue.Mode(), "tab")
    ns.Queue.Open(true)
    eq(ns.Queue.Panel().placed, "tab"); assert(ns.Queue.Tab() and ns.Queue.Tab().shown, "tab button shown")
    ns.Queue.ToggleTab(); assert(not ns.Queue.Panel().shown, "tab click closes the drawer")
    ns.Queue.ToggleTab(); assert(ns.Queue.Panel().shown, "and opens it again")
end
function T.test_toggle_back_to_beside_and_saved()
    local ns = tabSetup()
    ns.Queue.Open(true)
    assert(ns.Queue.SetMode("beside")); eq(_G.TorporSimDB.craft.queueDock, "beside")
    eq(ns.Queue.Panel().placed, "beside"); assert(not ns.Queue.Tab().shown, "tab gone in beside mode")
    assert(not ns.Queue.SetMode("sideways"))
    ns.Queue.SetMode("tab"); eq(ns.Queue.Panel().placed, "tab")
end
function T.test_tab_without_window_falls_back_on_screen()
    local ns = tabSetup()
    _G.TradeSkillFrame, _G.ProfessionsFrame = nil, nil
    ns.Queue.Open(true); eq(ns.Queue.Panel().placed, "screen"); assert(ns.Queue.Panel().shown)
end
function T.test_queue_john_tools()
    Mock.reset({ name = "Maltahl" })
    local ns = tabSetup()
    ns = Mock.load("Json", "Import", "Queue", "Tools")
    assert(ns.Queue.Import(str(ns)))
    ns.Queue.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["queue.status"].kind, "read"); eq(TL.reg["queue.set_dock"].kind, "action"); eq(TL.reg["queue.craft_next"].kind, "prepare")
    local r = TL.Call("queue.status", {})
    assert(r.ok and r.r.lines == 3 and r.r.dock == "tab", tostring(r.err))
    assert(TL.Call("queue.set_dock", { mode = "beside" }).ok); eq(ns.Queue.Mode(), "beside")
    assert(not TL.Call("queue.set_dock", { mode = "x" }).ok)
end

-- F312 review fixes
function T.test_craft_dock_folds_into_the_same_drawer()
    local ns = tabSetup()
    local dock = newFrame(); dock.shown = true; _G.TorporSimCraftDock = dock
    ns.Queue.Open(true)
    eq(dock.placed, "tab"); assert(dock.shown, "dock in the drawer")
    eq(ns.Queue.Panel().placed, "tab"); assert(ns.Queue.Panel().below == dock, "queue sits under the dock, one drawer")
    ns.Queue.ToggleTab(); assert(not dock.shown and not ns.Queue.Panel().shown, "tab click closes both")
    ns.Queue.ToggleTab(); assert(dock.shown and ns.Queue.Panel().shown)
    ns.Queue.SetMode("beside"); eq(dock.placed, "beside"); assert(dock.shown, "beside keeps the old dock")
    _G.TorporSimCraftDock = nil
end
function T.test_empty_queue_hides_tab_and_drawer()
    local ns = tabSetup()
    ns.Queue.Open(true); assert(ns.Queue.Tab().shown and ns.Queue.Panel().shown)
    _G.TorporSimCharDB.queue.items = {}
    ns.Queue.Open(true)
    assert(not ns.Queue.Tab().shown, "tab hidden on empty queue"); assert(not ns.Queue.Panel().shown, "drawer hidden")
end
function T.test_refresh_syncs_tab()
    local ns = tabSetup()
    ns.Queue.Open(true); assert(ns.Queue.Tab().shown)
    _G.TorporSimCharDB.queue.items = {}
    ns.Queue.Refresh()
    assert(not ns.Queue.Tab().shown, "refresh hides the tab when the queue emptied"); assert(not ns.Queue.Panel().shown)
end
function T.test_title_width_capped_for_mode_button()
    local ns = tabSetup()
    ns.Queue.Open(true)
    local w = ns.Queue.Panel().title.width
    assert(w and w <= 140, "title width " .. tostring(w))
end
function T.test_no_room_below_falls_back_to_beside()
    local ns = tabSetup()
    _G.TradeSkillFrame.GetBottom = function() return 100 end
    ns.Queue.Open(true); eq(ns.Queue.Panel().placed, "beside")
    _G.TradeSkillFrame.GetBottom = function() return 900 end
    ns.Queue.Open(true); eq(ns.Queue.Panel().placed, "tab")
end

-- round 2
function T.test_autoshow_off_update_keeps_dock_open()
    local ns = setup()
    _G.TorporSimDB = nil
    _G.TradeSkillFrame = newFrame(); _G.TradeSkillFrame.GetRight = function() return 500 end
    ns = Mock.load("Json", "Import", "Settings", "Queue")
    assert(ns.Queue.Import(str(ns)))
    ns.Settings.Set("queueAutoShow", false)
    local dock = newFrame(); dock.shown = true; _G.TorporSimCraftDock = dock
    local f
    for _, x in ipairs(frames) do if x.events.TRADE_SKILL_SHOW then f = x end end
    f.scripts.OnEvent(f, "TRADE_SKILL_SHOW")
    assert(dock.shown, "dock stays open on show"); assert(not ns.Queue.Panel() or not ns.Queue.Panel().shown, "queue panel waits")
    ns.Queue.ToggleTab() -- user opens the tab
    assert(dock.shown and ns.Queue.Panel().shown, "tab opens the drawer")
    f.scripts.OnEvent(f, "TRADE_SKILL_UPDATE")
    assert(dock.shown, "dock stays open after UPDATE"); assert(ns.Queue.Panel().shown, "panel stays open after UPDATE")
    _G.TorporSimCraftDock = nil
end
function T.test_room_below_counts_queue_panel_before_it_is_built()
    local ns = tabSetup()
    _G.TradeSkillFrame.GetBottom = function() return 400 end -- fits the 24 gap + dock (388), not the panel too
    local dock = newFrame(); dock.shown = true; _G.TorporSimCraftDock = dock
    ns.Queue.PlaceDock(); eq(dock.placed, "beside") -- the panel is not built yet: its height still counts
    ns.Queue.Open(true); eq(ns.Queue.Panel().placed, "beside")
    _G.TorporSimCraftDock = nil
end
function T.test_tab_label_names_the_craft_helper()
    local ns = tabSetup()
    ns.Queue.Open(true)
    eq(ns.Queue.Tab().text.text, "Craft/Queue")
end

-- round 3
local function showFrame(ns)
    local f
    for _, x in ipairs(frames) do if x.events.TRADE_SKILL_SHOW then f = x end end
    return f
end
function T.test_autoshow_off_beside_fallback_still_shows_panel()
    local ns = setup()
    _G.TorporSimDB = nil
    _G.TradeSkillFrame = newFrame(); _G.TradeSkillFrame.GetRight = function() return 500 end
    _G.TradeSkillFrame.GetBottom = function() return 400 end
    ns = Mock.load("Json", "Import", "Settings", "Queue")
    assert(ns.Queue.Import(str(ns)))
    ns.Settings.Set("queueAutoShow", false)
    local dock = newFrame(); dock.shown = true; _G.TorporSimCraftDock = dock -- dock + panel do not fit below at 400
    showFrame(ns).scripts.OnEvent(showFrame(ns), "TRADE_SKILL_SHOW")
    assert(not ns.Queue.panelOff, "no stuck panelOff when not tabbed")
    ns.Queue.Open(true)
    assert(ns.Queue.Panel().shown, "panel shown beside"); eq(ns.Queue.Panel().placed, "beside")
    _G.TorporSimCraftDock = nil
end
function T.test_add_from_window_clears_panel_off()
    local ns = tabSetup()
    ns.Queue.panelOff = true; ns.Queue.tabClosed = true
    ns.Queue.Add = function() return 1 end
    ns.Queue.AddFromWindow(1, 1)
    assert(not ns.Queue.panelOff and not ns.Queue.tabClosed, "flags cleared")
    assert(ns.Queue.Panel().shown, "panel shown")
end
function T.test_trade_skill_show_resets_flags_in_combat()
    local ns = tabSetup()
    ns.Queue.panelOff = true; ns.Queue.tabClosed = true
    _G.InCombatLockdown = function() return true end
    showFrame(ns).scripts.OnEvent(showFrame(ns), "TRADE_SKILL_SHOW")
    assert(not ns.Queue.panelOff and not ns.Queue.tabClosed, "reset despite combat")
end

function T.test_toc_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local p, q = text:find("Professions.lua\nQueue.lua\n", 1, true)
    assert(p, "Queue.lua right after Professions.lua")
end
-- setup() replaces print: give it back after each test so run.lua can report
-- F380: each line's profit after the 5% cut and the deposit, and the queue's total
function T.test_panel_shows_profit()
    local ns = setup()
    assert(ns.Queue.Import(str(ns)))
    ns.PriceString = { Value = function(text, id)
        if text == "craftcost" then return id == 1000 and 4000 or nil end
        if id == 1000 then return 10000 end
    end }
    ns.Queue.Open(true)
    local P = ns.Queue.Panel()
    -- Elixir x5: 50000 - 2500 cut - 20000 cost = 27500 (2.8g); Potion has no cost: no profit shown
    assert(P.rows[1].line:find("+", 1, true) and P.rows[1].line:find("2.8g", 1, true), P.rows[1].line)
    assert(not P.rows[2].line:find("+", 1, true), P.rows[2].line)
    assert(P.profit.line:find("2.8", 1, true) and P.profit.line:find("2 without a price", 1, true), P.profit.line)
end

local realPrint = print
for k, fn in pairs(T) do
    T[k] = function() local ok, err = pcall(fn); _G.print = realPrint; _G.TradeSkillFrame = nil; if not ok then error(err, 0) end end
end
return T
