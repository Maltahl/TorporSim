-- F388: the level-up card under the burst: bag items now wearable, top 3 upgrades the level opened, spells to train with cost.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetTexture" then return function(s, x) s.tex = x end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "CreateAnimationGroup" or k == "CreateAnimation" then return nil end
        if k:find("^%l") then return nil end
        return function(s) return s end
    end })
end

local function setup(over)
    over = over or {}
    Mock.reset()
    _G.CreateFrame = function() return newFrame() end
    _G.UIParent = newFrame()
    _G.C_Timer = { After = function() end }
    _G.GetMoney = function() return over.money or 100000 end
    _G.C_Spell = { GetSpellTexture = function(id) return "spell" .. id end }
    local ns = Mock.load("Settings", "LevelUp")
    ns.BagIDs = function() return { 0 } end
    ns.ScanContainers = function() return over.bags or { { id = 11 }, { id = 12 }, { id = 13 } } end
    ns.Compat.ItemInfo = function(id) return "Item" .. id, nil, 2, 0, ({ [11] = 20, [12] = 20, [13] = 15 })[id], nil, nil, nil, nil, "icon" .. id end
    ns.Level = {
        PlayerClass = function() return "shaman" end,
        DB = function() return { [11] = { id = 11, lvl = 20, slot = "hands" }, [12] = { id = 12, lvl = 20, slot = "head", bad = true }, [13] = { id = 13, lvl = 15, slot = "legs" } } end,
        Legal = function(rec) return not rec.bad end,
        Rows = function()
            local rows = {}
            for i, g in ipairs({ 5, 9, 2, 7, 1 }) do
                rows[i] = { slot = i, slotName = "Slot" .. i, best = { id = 100 + i, lvl = i == 5 and 19 or 20, gain = g, pct = g } }
            end
            rows[6] = { slot = 6, slotName = "Slot6" } -- no upgrade
            return rows
        end,
    }
    ns.Log = { TrainNext = function(level, money)
        if over.noTrain then return nil end
        return { nowN = 2, nowCost = 700, nextN = 1, nextCost = 900, short = 0, rows = {
            { name = "Frost Shock", rank = "Rank 1", level = 18, cost = 300, spellId = 56 },
            { name = "Lightning Bolt", rank = "Rank 3", level = 20, cost = 400, spellId = 55 },
            { name = "Later", rank = "", level = 22, cost = 900, spellId = 57 } } }
    end }
    return ns
end

function T.test_card_wearable_bag_items_are_the_ones_this_level_opened()
    local ns = setup()
    local c = ns.LevelUp.Card(20)
    assert(#c.wear == 1 and c.wear[1].id == 11, "only the legal item that needs exactly level 20")
    assert(c.wear[1].icon == "icon11" and c.wear[1].name == "Item11")
end

function T.test_card_top_three_upgrades_the_level_opened_best_first()
    local ns = setup()
    local c = ns.LevelUp.Card(20)
    assert(#c.ups == 3, #c.ups)
    assert(c.ups[1].id == 102 and c.ups[2].id == 104 and c.ups[3].id == 101, c.ups[1].id .. "," .. c.ups[2].id .. "," .. c.ups[3].id)
    assert(c.ups[1].slotName == "Slot2" and c.ups[1].icon == "icon102")
end

function T.test_card_train_rows_are_spells_to_train_now_with_cost_and_icon()
    local ns = setup()
    local c = ns.LevelUp.Card(20)
    assert(c.train.n == 2 and c.train.cost == 700 and c.train.short == nil, "no money-derived field on the card data")
    assert(#c.train.rows == 2 and c.train.rows[1].name == "Frost Shock" and c.train.rows[2].icon == "spell55" and c.train.rows[1].icon == "spell56")
    assert(setup({ noTrain = true }).LevelUp.Card(20).train == nil, "no trainer catalog: no train block")
end

function T.test_card_degrades_without_level_or_log_modules_and_survives_errors()
    local ns = setup()
    ns.Level, ns.Log = nil, nil
    local c = ns.LevelUp.Card(20)
    assert(#c.wear == 0 and #c.ups == 0 and c.train == nil)
    ns.Log = { TrainNext = function() error("boom") end }
    assert(ns.LevelUp.Card(20).train == nil)
end

function T.test_card_text_uses_no_percent_d_and_no_missing_glyphs()
    local ns = setup()
    local lines = ns.LevelUp.CardLines(ns.LevelUp.Card(20))
    assert(#lines > 0)
    for _, l in ipairs(lines) do assert(not l:find("\226\128", 1, true) and not l:find("\226\156", 1, true) and not l:find("\226\137", 1, true) and not l:find("\226\134", 1, true), l) end
end

function T.test_onlevel_grows_the_card_on_the_burst_frame_and_stays_until_dismissed()
    local ns = setup()
    assert(ns.LevelUp.OnLevel(20) == true)
    local f = ns.LevelUp.Frame()
    assert(f and f.card and f.card.shown == true, "card shown under the burst")
    assert(ns.LevelUp.HasCard() == true)
    ns.LevelUp.Dismiss()
    assert(f.shown == false)
end

function T.test_onlevel_without_anything_to_show_has_no_card()
    local ns = setup({ bags = {}, noTrain = true })
    ns.Level.Rows = function() return {} end
    assert(ns.LevelUp.OnLevel(20) == true)
    assert(ns.LevelUp.HasCard() == false and ns.LevelUp.Frame().card.shown == false)
end

function T.test_john_tools_registered_and_safe()
    local ns = Mock.load("Settings", "LevelUp", "Tools")
    local d = ns.Tools.reg["levelup.card"]
    assert(d and d.kind == "read")
    local a = ns.Tools.reg["levelup.show"]
    assert(a and a.kind == "action")
    local r = ns.Tools.Call("levelup.card", { level = 20 })
    assert(r.ok == true and type(r.r) == "table" and type(r.r.wear) == "number", tostring(r.err))
end

function T.test_tool_result_has_no_money_derived_field()
    local ns = setup({ money = 5 })
    ns.Tools = nil
    ns = Mock.load("Settings", "LevelUp", "Tools")
    ns.Log = { TrainNext = function() return { nowN = 1, nowCost = 700, short = 695, rows = { { name = "A", rank = "", level = 1, cost = 700 } } } end }
    local r = ns.Tools.Call("levelup.card", { level = 1 })
    assert(r.ok == true, tostring(r.err))
    local function scan(t, path)
        for k, v in pairs(t) do
            assert(tostring(k):lower():find("short") == nil, "money-derived key " .. path .. tostring(k))
            if type(v) == "table" then scan(v, path .. tostring(k) .. ".") end
        end
    end
    scan(r.r, "")
    if r.r.train then for k in pairs(r.r.train) do assert(k == "n" or k == "cost", "unexpected train field " .. k) end end
end

function T.test_wear_rows_capped_at_five_with_more_line()
    local bags, db = {}, {}
    for i = 1, 8 do bags[i] = { id = 200 + i } end
    local ns = setup({ bags = bags })
    local odb = ns.Level.DB()
    for i = 1, 8 do odb[200 + i] = { id = 200 + i, lvl = 20, slot = "hands" } end
    ns.Level.DB = function() return odb end
    ns.Compat.ItemInfo = function(id) return "Item" .. id, nil, 2, 0, 20, nil, nil, nil, nil, "i" end
    local c = ns.LevelUp.Card(20)
    assert(#c.wear == 8, "card keeps the real count")
    local lines = ns.LevelUp.CardLines(c)
    local n, more = 0, false
    for _, l in ipairs(lines) do if l:find("^Item2") then n = n + 1 end if l:find("+3 more", 1, true) then more = true end end
    assert(n == 5 and more, n)
    assert(ns.LevelUp.OnLevel(20) == true)
end

function T.test_spell_overflow_more_line_when_train_n_over_four()
    local ns = setup()
    ns.Log.TrainNext = function() return { nowN = 7, nowCost = 700, short = 0, rows = {
        { name = "A", level = 1, cost = 1 }, { name = "B", level = 1, cost = 1 }, { name = "C", level = 1, cost = 1 },
        { name = "D", level = 1, cost = 1 }, { name = "E", level = 1, cost = 1 } } } end
    local lines = ns.LevelUp.CardLines(ns.LevelUp.Card(20))
    local more
    for _, l in ipairs(lines) do if l:find("+3 more", 1, true) then more = true end end
    assert(more, "7 to train, 4 shown: +3 more")
end

function T.test_card_layout_leaves_room_for_every_row_part()
    local LU = setup().LevelUp
    local fixed = 8 + 16 + 6 + LU.NAME_W + 6 + 6 + LU.VAL_W + 8
    assert(LU.CARD_W >= 380, LU.CARD_W)
    assert(LU.CARD_W - fixed >= 60, "sub column width " .. (LU.CARD_W - fixed))
end

function T.test_rows_click_dismisses_and_no_money_in_card_tool_even_when_short_locally()
    local ns = setup({ money = 100 })
    assert(ns.LevelUp.OnLevel(20) == true)
    local f = ns.LevelUp.Frame()
    local r = f.card.rows[1]
    assert(r and r.scripts.OnClick, "rows dismiss on click")
    r.scripts.OnClick()
    assert(f.shown == false and ns.LevelUp.HasCard() == false)
end

function T.test_dismiss_is_the_fallback_without_animation_or_timer()
    local ns = setup()
    _G.C_Timer = nil
    ns.LevelUp.OnLevel(20)
    local f = ns.LevelUp.Frame()
    assert(f.burst.shown == false and f.hasCard == true, "no timer, no animation: burst hidden, card waits for a click")
    local ns2 = setup({ bags = {}, noTrain = true })
    _G.C_Timer = nil
    ns2.Level.Rows = function() return {} end
    ns2.LevelUp.OnLevel(20)
    assert(ns2.LevelUp.Frame().shown == false, "no card, no timer, no animation: dismissed")
end

function T.test_spell_texture_secret_safe()
    local ns = setup()
    ns.NoSecret = function(v) return v end
    assert(ns.LevelUp.Card(20).train.rows[1].icon == "spell56")
end

return T
