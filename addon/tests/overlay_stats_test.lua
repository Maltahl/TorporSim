-- F251: spec stat rows on the character side panel (Overlay.lua): weighted stats only, sqrt bars, secret totals straight to SetText.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function fs() -- a FontString that records what it was given, untouched
    local f = { texts = {} }
    function f:SetText(v) self.last = v; self.raw = true end
    return f
end
local function load(w, class)
    Mock.reset()
    _G.TorporSimDB = { ui = {} }
    local ns = { On = function() end, Level = { Weights = function() return w end, PlayerClass = function() return class or "shaman" end } }
    ns.Tools = Mock.load("Json", "Settings", "Tools").Tools
    ns.Tools.reg, ns.Tools.prepared = {}, {}
    assert(loadfile(Mock.addon_dir .. "/Overlay.lua"))("TorporSim", ns)
    return ns, ns.Overlay
end
local function keys(rows) local t = {} for _, r in ipairs(rows) do t[#t + 1] = r.key end return table.concat(t, ",") end

function T.test_spec_stats_only_weighted()
    local _, O = load({ sp = 1, int = 0.3, crit = 14, hit = 14, spi = 0.1, mp5 = 0.5, str = 0 })
    local rows, title = O.StatRows({ sp = 1, int = 0.3, crit = 14, hit = 14, spi = 0.1, mp5 = 0.5, str = 0 }, "mage")
    -- strength has weight 0: no row; spell damage is the yardstick (weight 1) and titles the list; it has no readable total row
    assert(not keys(rows):find("str"), keys(rows))
    assert(keys(rows):find("int") and keys(rows):find("hit") and keys(rows):find("crit") and keys(rows):find("spi"), keys(rows))
    eq(title, "Spell damage", "yardstick titles the list")
    -- rogues and warriors get no mana from intellect and spirit
    local r2 = O.StatRows({ agi = 1, int = 0.5, spi = 0.5, ap = 1 }, "rogue")
    eq(keys(r2), "agi", "no int/spi rows for a rogue")
    local r3 = O.StatRows({ agi = 1, int = 0.5 }, "druid")
    eq(keys(r3), "agi,int")
    -- nothing weighed: no rows
    eq(#O.StatRows({}, "mage"), 0)
    eq(#O.StatRows(nil, "mage"), 0)
end

function T.test_bar_sqrt_share()
    local _, O = load({})
    local rows = O.StatRows({ hit = 16, crit = 4, int = 1 }, "mage")
    local by = {}
    for _, r in ipairs(rows) do by[r.key] = r end
    eq(by.hit.share, 1, "heaviest fills the bar")
    assert(math.abs(by.crit.share - 0.5) < 1e-9, by.crit.share)      -- sqrt(4/16)
    assert(math.abs(by.int.share - 0.25) < 1e-9, by.int.share)       -- sqrt(1/16): small weights still show
    eq(rows[1].key, "hit", "heaviest first")
end

function T.test_secret_total_passthrough_or_dash()
    local _, O = load({ str = 2, agi = 1, hit = 14 }, "warrior")
    local rows = O.StatRows({ str = 2, agi = 1, hit = 14 }, "warrior")
    local by = {}
    for _, r in ipairs(rows) do by[r.key] = r end
    -- plain: formatted with %.0f (a %d would overflow), hit with one decimal
    _G.UnitStat = function(_, i) return 3000000000, 3000000000, 0, 0 end
    _G.GetHitModifier = function() return 3 end
    local f = fs()
    O.SetStatText(f, by.str)
    eq(f.last, "3000000000", "%.0f, no %d overflow")
    _G.GetCombatRatingBonus = function() return 7.25 end
    O.SetStatText(f, by.hit)
    eq(f.last, "10.3", "rating 7.25 + modifier 3, one decimal")
    -- secret in combat: the secret itself goes to SetText, never compared, formatted or concatenated
    Mock.combat = true
    _G.UnitStat = function() return Mock.SECRET, Mock.SECRET, 0, 0 end
    _G.GetCombatRatingBonus = function() return Mock.SECRET end
    f = fs()
    O.SetStatText(f, by.str)
    assert(rawequal(f.last, Mock.SECRET), "secret passed straight through")
    f = fs()
    O.SetStatText(f, by.hit) -- the talent hit modifier (3) is plain: adding it to a secret is maths we cannot do
    eq(f.last, "-", "secret rating + plain modifier = dash")
    _G.GetHitModifier = function() return 0 end
    f = fs()
    O.SetStatText(f, by.hit)
    assert(rawequal(f.last, Mock.SECRET), "secret hit with nothing to add passed straight through")
    _G.GetHitModifier = function() return Mock.SECRET end
    f = fs(); O.SetStatText(f, by.hit); eq(f.last, "-", "two secrets: dash")
    _G.GetHitModifier = nil
    -- unreadable (nil): a dash
    _G.UnitStat, _G.GetCombatRatingBonus = nil, nil
    f = fs(); O.SetStatText(f, by.str); eq(f.last, "-")
    -- the plain-text reader (John tool, anything that needs maths) shows a dash for a secret
    _G.UnitStat = function() return Mock.SECRET, Mock.SECRET, 0, 0 end
    eq(O.StatText(by.str), "-")
    _G.UnitStat = function() return 120, 130, 0, 0 end
    eq(O.StatText(by.str), "130", "effective stat")
end

function T.test_spirit_card_no_mana_class()
    local _, O = load({})
    _G.GetHealthRegenFromSpirit = function() return 8 end
    _G.GetManaRegenFromSpirit = function() return 4 end
    local c = O.SpiritCard("priest")
    eq(c.health5, "30", "8 x 0.75 x 5")
    eq(c.mana5, "20", "4 x 5")
    local w = O.SpiritCard("warrior")
    eq(w.health5, "30"); eq(w.mana5, nil, "warrior has no mana")
    eq(O.SpiritCard("rogue").mana5, nil)
    -- a secret regen shows a dash, never maths on it
    _G.GetHealthRegenFromSpirit = function() return Mock.SECRET end
    eq(O.SpiritCard("priest").health5, "-")
    _G.GetHealthRegenFromSpirit, _G.GetManaRegenFromSpirit = nil, nil
    eq(O.SpiritCard("priest").health5, "-")
end

function T.test_stat_tools_registered()
    local ns, O = load({ str = 2, agi = 1, hit = 14 }, "warrior")
    O.RegisterTools()
    local TL = ns.Tools
    local rd, act = TL.reg["gear.stat_rows"], TL.reg["gear.stat_panel"]
    assert(rd and rd.kind == "read" and rd.desc ~= "" and rd.returns, "read tool documents itself")
    assert(act and act.kind == "action" and not TL.ProtectedName("gear.stat_panel"), "panel tool is a safe action")
    _G.UnitStat = function() return 100, 110, 0, 0 end
    _G.GetCombatRatingBonus = function() return 5 end
    local r = TL.Call("gear.stat_rows", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.n, 3); eq(r.r.rows[1], "hit 8.0", "rating 5 + modifier 3")
    -- secret totals never ride in a tool result: dash
    Mock.combat = true
    _G.UnitStat = function() return Mock.SECRET, Mock.SECRET, 0, 0 end
    _G.GetCombatRatingBonus = function() return Mock.SECRET end
    r = TL.Call("gear.stat_rows", {})
    assert(r.ok, tostring(r.err))
    for _, row in ipairs(r.r.rows) do assert(row:find(" %-$"), row) end
    -- the action is refused in combat and takes a boolean
    _G.InCombatLockdown = function() return true end
    eq(TL.Call("gear.stat_panel", { show = true }).err, "in combat")
    _G.InCombatLockdown = function() return false end
    eq(TL.Call("gear.stat_panel", { show = "yes" }).err, "show: not a boolean")
    assert(TL.Call("gear.stat_panel", { show = false }).ok)
    _G.InCombatLockdown = nil
end

-- review round 1 --------------------------------------------------------------------------------------------------
function T.test_spirit_card_unit_api_names()
    local _, O = load({})
    _G.GetUnitHealthRegenRateFromSpirit = function(u) assert(u == "player"); return 6.4 end
    _G.GetUnitManaRegenRateFromSpirit = function(u) assert(u == "player"); return 2 end
    local c = O.SpiritCard("priest")
    eq(c.health5, "24", "6.4 x 0.75 x 5"); eq(c.mana5, "10")
    _G.GetUnitHealthRegenRateFromSpirit, _G.GetUnitManaRegenRateFromSpirit = nil, nil
end

function T.test_spell_crit_school_follows_the_weights()
    local _, O = load({})
    local rows = O.StatRows({ fire = 1, sp = 1, crit = 10 }, "mage")
    local seen
    _G.GetSpellCritChance = function(s) seen = s; return 12.5 end
    eq(O.StatText(rows[1]), "12.5"); eq(seen, 3, "fire school")
    rows = O.StatRows({ shadow = 1, sp = 1, crit = 10 }, "warlock")
    O.StatText(rows[1]); eq(seen, 6, "shadow school")
    rows = O.StatRows({ healing = 1, crit = 10 }, "priest")
    O.StatText(rows[1]); eq(seen, 2, "healers: holy")
    _G.GetSpellCritChance = nil
end

function T.test_secret_rating_is_never_compared()
    local _, O = load({ hit = 14 }, "warrior")
    local r = O.StatRows({ hit = 14, str = 2 }, "warrior")[1]
    -- a secret that raises on ANY comparison, == nil included
    local trap = setmetatable({}, { __eq = function() error("compared a secret") end })
    local real = _G.issecretvalue
    _G.issecretvalue = function(v) return rawequal(v, trap) or real(v) end
    _G.GetCombatRatingBonus = function() return trap end
    _G.GetHitModifier = function() return nil end
    local f = fs(); O.SetStatText(f, r); assert(rawequal(f.last, trap), "passed straight through")
    _G.GetCombatRatingBonus = nil
end

function T.test_yardstick_and_bar_scale_ignore_unlisted_weights()
    local _, O = load({})
    local rows, title = O.StatRows({ ap = 1, agi = 1, str = 2, crit = 14, hit = 14, dps = 14 }, "warrior")
    eq(title, "Attack power", "ap is the yardstick, not agility")
    eq(rows[1].share, 1, "heaviest shown stat fills the bar")
    rows = O.StatRows({ crit = 14, str = 2, dps = 40, rangedDps = 40 }, "warrior")
    eq(rows[1].share, 1, "weapon dps has no row, so it does not shrink the bars")
end

function T.test_tool_reports_unavailable_not_secret_and_panel_shown_means_visible()
    local ns, O = load({ str = 2 }, "warrior")
    O.RegisterTools()
    _G.UnitStat = nil
    local r = ns.Tools.Call("gear.stat_rows", {}).r
    eq(r.unavailable, true); eq(r.secret, nil)
end

function T.test_a_broken_stat_block_does_not_stop_the_panel()
    local ns, O = load({})
    ns.Level.Weights = function() error("bad plan") end
    _G.CharacterFrame = setmetatable({}, { __index = function(t, k) return function(s) return s end end })
    _G.CreateFrame = function() return setmetatable({ lines = {}, IsShown = function() return false end },
        { __index = function(t, k) return function(s) return s end end }) end
    local shown
    local f = _G.CreateFrame()
    f.Show = function() shown = true end
    _G.CreateFrame = function() return f end
    O.TogglePanel()
    O.SetPanel(true)
    assert(shown, "the panel still opens")
    _G.CharacterFrame, _G.CreateFrame = nil, nil
end

-- review round 2 --------------------------------------------------------------------------------------------------
function T.test_unknown_event_does_not_abort_the_module_load()
    Mock.reset()
    _G.TorporSimDB = { ui = {} }
    _G.CreateFrame = function()
        return setmetatable({}, { __index = function(t, k)
            if k == "RegisterEvent" then return function(_, e) if e == "ADDON_RESTRICTION_STATE_CHANGED" then error("unknown event") end end end
            return function(s) return s end
        end })
    end
    local on = {}
    local ns = { On = function(e) on[e] = true end }
    assert(loadfile(Mock.addon_dir .. "/Overlay.lua"))("TorporSim", ns)
    assert(on.PLAN and on.OWNED and on.OPTIONS, "the ns.On hooks still installed")
    _G.CreateFrame = nil
end

function T.test_spirit_card_secret_is_a_dash_and_skips_the_fallback()
    local _, O = load({})
    local called = false
    _G.GetHealthRegenFromSpirit = function() return Mock.SECRET end
    _G.GetUnitHealthRegenRateFromSpirit = function() called = true; return 5 end
    eq(O.SpiritCard("priest").health5, "-"); eq(called, false, "no fallback after a secret")
    _G.GetHealthRegenFromSpirit, _G.GetUnitHealthRegenRateFromSpirit = nil, nil
end

function T.test_equal_school_weights_pick_the_same_school_every_time()
    local _, O = load({})
    for _ = 1, 20 do eq(O.StatRows({ fire = 1, frost = 1, sp = 1, crit = 5 }, "mage")[1].school, 3, "lowest index wins a tie") end
end

-- review round 3 --------------------------------------------------------------------------------------------------
function T.test_stat_rows_result_fits_the_strip_and_survives_runall()
    local W = { sp = 1, int = 0.3, crit = 14, hit = 14, spi = 0.1 }
    local ns, O = load(W, "mage")
    ns.Json = Mock.load("Json").Json
    O.RegisterTools()
    _G.UnitStat = function() return 1234, 1234, 0, 0 end
    _G.GetCombatRatingBonus = function() return 8.5 end
    _G.GetSpellCritChance = function() return 12.5 end
    local r = ns.Tools.Call("gear.stat_rows", {}).r
    assert(#ns.Json.encode(r) <= ns.Tools.RESULT_MAX, #ns.Json.encode(r))
    assert(r.rows[1] and r.n == 4, "still names the rows")
    local out = ns.Tools.RunAll({ { name = "gear.stat_rows", args = {} } })
    assert(ns.Tools.Results()[1].r ~= "too big", "RunAll keeps it")
end

function T.test_panel_refreshes_when_the_sheet_reopens_and_set_panel_reports_the_truth()
    local ns, O = load({ str = 2 }, "warrior")
    local scripts, visible, shown = {}, false, false
    local f
    f = setmetatable({ lines = {} }, { __index = function(t, k)
        if k == "IsShown" then return function() return shown end end
        if k == "IsVisible" then return function() return visible end end
        if k == "Show" then return function() shown = true end end
        if k == "Hide" then return function() shown = false end end
        if k == "HookScript" or k == "SetScript" then return function(_, ev, fn) scripts[ev] = fn end end
        return function(s) return s end
    end })
    _G.CharacterFrame = f
    _G.CreateFrame = function() return f end
    O.SetPanel(true)
    assert(scripts.OnShow, "the panel repaints from its own OnShow")
    visible = false; shown = true
    eq(O.SetPanel(true), false, "sheet closed: honest")
    _G.CharacterFrame, _G.CreateFrame = nil, nil
end

function T.test_missing_reader_is_a_dash_not_the_melee_one()
    local _, O = load({})
    local r = O.StatRows({ sp = 1, hit = 14, crit = 14 }, "mage")
    _G.GetCombatRatingBonus = function() return 5 end
    _G.GetHitModifier = function() return 3 end -- the melee reader must not stand in for GetSpellHitModifier
    _G.GetCritChance = function() return 20 end
    _G.GetSpellHitModifier, _G.GetSpellCritChance = nil, nil
    for _, row in ipairs(r) do eq(O.StatText(row), "-", row.key) end
    local h = O.StatRows({ rap = 1, agi = 2, crit = 14 }, "hunter")[1]
    _G.GetRangedCritChance = nil
    eq(O.StatText(h), "-", "no melee crit under a ranged label")
    _G.GetCombatRatingBonus, _G.GetHitModifier, _G.GetCritChance = nil, nil, nil
end

function T.test_school_only_plan_is_a_caster()
    local _, O = load({})
    local r = O.StatRows({ fire = 1, hit = 14, crit = 14 }, "mage")
    assert(r[1].spell and r[1].school == 3, "FireSpellDamage alone still reads the spell readers")
end

return T
