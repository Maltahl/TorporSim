-- SpellEff.lua (F260): mana efficiency per spell rank. Description parse, the tooltip line (cached cost, secret gate, once per build),
-- the rank table with the best-per-mana star, John tools. Fake spell API: no client needed.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(type(a) == "number" and math.abs(a - b) < 0.01, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- spells = { [id] = { name, rank, desc, cost, cast (ms), dur (s), known } }
local function setup(spells, opts)
    opts = opts or {}
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = { settings = {} }, {}
    _G.InCombatLockdown = function() return opts.combat or false end
    _G.issecretvalue = function(v) return type(v) == "table" and v.secret == true end
    _G.C_Secrets = { ShouldUnitStatsBeSecret = function() return opts.secret or false end }
    _G.C_Spell = {
        GetSpellName = function(id) return spells[id] and spells[id].name end,
        GetSpellSubtext = function(id) return spells[id] and spells[id].rank end,
        GetSpellDescription = function(id) return spells[id] and spells[id].desc end,
        GetSpellPowerCost = function(id) local s = spells[id]; return s and s.cost and { { type = 0, cost = s.cost } } or {} end,
        GetSpellInfo = function(id) local s = spells[id]; return s and { name = s.name, castTime = s.cast or 0, duration = s.dur, iconID = 100 + id } end,
        GetSpellTexture = function(id) return 100 + id end,
    }
    _G.C_SpellBook = { IsSpellKnown = function(id) return spells[id] and spells[id].known ~= false end }
    local ns = Mock.load("Json", "Settings", "Tools", "SpellEff")
    ns.SpellEff.Reset()
    ns.Tools.reg, ns.Tools.prepared = {}, {}
    return ns, ns.SpellEff
end

function T.test_description_parse_range_middle()
    local _, E = setup({})
    near(E.ParseAmount("Heals a friendly target for 47 to 58."), 52.5)
end

function T.test_description_parse_drops_duration()
    local _, E = setup({})
    near(E.ParseAmount("Heals for 125 over 15 sec.", 15), 125)
    near(E.ParseAmount("Heals 125 over 15 sec.", 15), 125)
end

function T.test_thousands_separators_all_locales()
    local _, E = setup({})
    for _, s in ipairs({ "Heals for 1,407.", "Heals for 1.407.", "Heals for 1 407.", "Heals for 1\194\160407.", "Heals for 1\226\128\175407." }) do
        near(E.ParseAmount(s), 1407, s)
    end
    near(E.ParseAmount("Heals for 12,5 more"), 12.5, "decimal comma")
    eq(E.ParseAmount("Heals a lot"), nil, "no digits")
end

function T.test_parse_ambiguous_gives_nothing()
    local _, E = setup({})
    eq(E.ParseAmount("Deals 10 and 20 and 30 damage."), nil)
end

function T.test_no_line_without_mana_cost()
    local ns, E = setup({ [1] = { name = "Rage Thing", rank = "Rank 1", desc = "Deals 100 damage.", cost = nil, cast = 0 } })
    eq(E.Line(1), nil)
end

function T.test_line_numbers_and_per_second_floor_is_gcd()
    -- 1 s cast heals 100 for 50 mana: GCD floor 1.5 s -> 66.7/s
    local _, E = setup({ [1] = { name = "Quick Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 1000 } })
    local r = E.Calc(1)
    near(r.amount, 100); near(r.mana, 50); near(r.perMana, 2); near(r.perSec, 100 / 1.5); near(r.perManaSec, 100 / 1.5 / 50)
    local l = E.Line(1)
    assert(l[1]:find("100", 1, true) and l[1]:find("2.0", 1, true), l[1])
    assert(not l[1]:find("[\226]"), "ASCII only (font lacks check, approx, arrow)")
end

function T.test_instant_without_periodic_has_no_per_second()
    local _, E = setup({ [1] = { name = "Zap", rank = "Rank 1", desc = "Deals 100 damage.", cost = 20, cast = 0 } })
    local r = E.Calc(1)
    near(r.amount, 100); eq(r.perSec, nil)
end

function T.test_instant_periodic_uses_duration()
    local _, E = setup({ [1] = { name = "Rejuv", rank = "Rank 1", desc = "Heals 120 over 12 sec.", cost = 40, cast = 0, dur = 12 } })
    near(E.Calc(1).perSec, 10)
end

function T.test_low_level_penalty_applies_under_20_only()
    local _, E = setup({})
    near(E.Penalty(10), 1 - (20 - 10) * 0.0375)
    near(E.Penalty(20), 1)
    near(E.Penalty(40), 1)
end

function T.test_no_line_when_stats_secret()
    local _, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } }, { secret = true })
    eq(E.Line(1), nil)
end

function T.test_secret_description_gives_no_line()
    local _, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = { secret = true }, cost = 50, cast = 2000 } })
    eq(E.Line(1), nil)
end

function T.test_cost_cached_out_of_combat_used_in_combat()
    local spells = { [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } }
    local ns, E = setup(spells)
    near(E.Cost(1), 50)
    eq(_G.TorporSimCharDB.spellCost[1], 50, "cached per character")
    -- in combat the live cost is secret: the cache answers
    _G.InCombatLockdown = function() return true end
    spells[1].cost = nil
    near(E.Cost(1), 50)
    E.Reset()
    near(E.Cost(1), 50, "cache survives a runtime reset")
end

function T.test_excluded_weapon_shot_has_no_line()
    local _, E = setup({ [1] = { name = "Steady Shot", rank = "Rank 1", desc = "Deals 150 damage.", cost = 60, cast = 1500 } })
    eq(E.Line(1), nil)
end

function T.test_area_spell_marked_per_target()
    local _, E = setup({ [1] = { name = "Prayer of Healing", rank = "Rank 1", desc = "Heals for 300 to 340.", cost = 400, cast = 3000 } })
    assert(E.Line(1)[1]:find("/target", 1, true), E.Line(1)[1])
end

function T.test_amount_under_90_percent_of_estimate_rejected()
    local _, E = setup({})
    eq(E.Accept(10, 100), nil)
    near(E.Accept(95, 100), 95)
    near(E.Accept(50, nil), 50)
end

local function ranks()
    return {
        [10] = { name = "Lesser Heal", rank = "Rank 1", desc = "Heals for 50 to 50.", cost = 30, cast = 2000 },
        [11] = { name = "Lesser Heal", rank = "Rank 2", desc = "Heals for 100 to 100.", cost = 45, cast = 2000 },
        [12] = { name = "Lesser Heal", rank = "Rank 3", desc = "Heals for 150 to 150.", cost = 90, cast = 2000 },
        [13] = { name = "Lesser Heal", rank = "Rank 3", desc = "Heals for 150 to 150.", cost = 90, cast = 2000 }, -- duplicate set
        [20] = { name = "Renew", rank = "Rank 1", desc = "Heals 120 over 12 sec.", cost = 40, cast = 0, dur = 12 },
    }
end

function T.test_rank_table_star_on_best_known()
    local _, E = setup(ranks())
    local groups = E.Table({ 10, 11, 12, 20 })
    eq(#groups, 2); eq(groups[1].name, "Lesser Heal"); eq(groups[2].name, "Renew", "name order")
    local g = groups[1]
    eq(#g.rows, 3)
    local star
    for _, r in ipairs(g.rows) do if r.star then eq(star, nil, "one star"); star = r end end
    eq(star.id, 11, "100/45 is the best per mana")
    eq(g.rows[1].rank, "Rank 1")
end

function T.test_duplicate_rank_text_shown_once()
    local _, E = setup(ranks())
    local g = E.Table({ 10, 11, 12, 13 })[1]
    eq(#g.rows, 3)
end

function T.test_rank_table_sort_columns()
    local _, E = setup(ranks())
    local g = E.Table({ 10, 11, 12 }, "perMana")[1]
    eq(g.rows[1].id, 11, "numbers high first"); eq(g.rows[3].id, 12)
    g = E.Table({ 12, 10, 11 }, "rank")[1]
    eq(g.rows[1].id, 10, "rank low first")
end

function T.test_rank_table_empty_state_without_mana_spells()
    local _, E = setup({ [1] = { name = "Strike", rank = "Rank 1", desc = "Hits for 50.", cost = nil } })
    eq(#E.Table({ 1 }), 0)
    assert(E.TableText({ 1 })[1]:find("No mana spells", 1, true))
end

function T.test_unknown_rank_text_requests_load()
    local spells = ranks(); spells[11].rank = nil
    local _, E = setup(spells)
    local asked = {}
    _G.C_Spell.RequestLoadSpellData = function(id) asked[#asked + 1] = id end
    E.Table({ 10, 11 })
    eq(asked[1], 11)
end

function T.test_line_added_once_per_build()
    local ns, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } })
    _G.TorporSimDB.settings.effLine = true
    local tip = { lines = {}, scripts = {} }
    function tip.HookScript(t, n, fn) t.scripts[n] = fn end
    function tip.AddLine(t, text) t.lines[#t.lines + 1] = text end
    function tip.IsForbidden() return false end
    eq(E.Render(tip, 1), 1)
    eq(E.Render(tip, 1), 0, "same build again adds nothing")
    tip.scripts.OnTooltipCleared(tip)
    eq(E.Render(tip, 1), 1, "a fresh build draws again")
    eq(#tip.lines, 2)
end

function T.test_line_off_by_default_and_shift_shows_it()
    local ns, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } })
    local tip = { lines = {}, scripts = {} }
    function tip.HookScript(t, n, fn) t.scripts[n] = fn end
    function tip.AddLine(t, text) t.lines[#t.lines + 1] = text end
    eq(E.Render(tip, 1), 0, "off")
    E.Cleared(tip)
    _G.IsShiftKeyDown = function() return true end
    eq(E.Render(tip, 1), 1, "Shift shows it")
end

function T.test_memoised_per_spell_no_second_description_read()
    local n = 0
    local ns, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } })
    local get = _G.C_Spell.GetSpellDescription
    _G.C_Spell.GetSpellDescription = function(id) n = n + 1; return get(id) end
    E.Calc(1); E.Calc(1); E.Calc(1)
    eq(n, 1)
end

function T.test_john_tools_are_reads_without_character_data()
    local ns, E = setup(ranks())
    E.RegisterTools()
    local def = ns.Tools.reg["spells.efficiency"]
    assert(def and def.kind == "read", "spells.efficiency is a read")
    local r = ns.Tools.Call("spells.efficiency", { spell = 11 })
    assert(r.ok, tostring(r.err))
    near(r.r.perMana, 100 / 45)
    assert(ns.Tools.reg["spells.ranks"] and ns.Tools.reg["spells.ranks"].kind == "read")
    for _, d in pairs(ns.Tools.reg) do assert(d.kind == "read", d.name) end
end

function T.test_toc_lists_spelleff_after_tools()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local a, b = text:find("\nTools.lua", 1, true), text:find("\nSpellEff.lua", 1, true)
    assert(a and b and b > a, "SpellEff.lua after Tools.lua in the TOC")
end

function T.test_settings_declare_the_eff_keys()
    local ns = setup({})
    local d = ns.Settings.Defaults()
    eq(d.effLine, false); eq(d.effParts, "eff_both"); eq(d.effUsePower, true); eq(d.effUseTalents, true); eq(d.effDecimals, 1)
    eq(ns.Settings.Set("effParts", "bogus"), "eff_both")
    eq(ns.Settings.Set("effParts", "eff_time"), "eff_time")
    eq(ns.Settings.Set("effDecimals", 9), 2)
end

function T.test_tooltip_installs_spell_and_macro_post_calls_once()
    local calls = {}
    Mock.reset(); _G.print = function() end
    _G.Enum = { TooltipDataType = { Item = 0, Spell = 1, Macro = 25 } }
    _G.TooltipDataProcessor = { AddTooltipPostCall = function(kind, fn) calls[#calls + 1] = { kind = kind, fn = fn } end }
    local ns = Mock.load("Json", "Settings", "Tools", "SpellEff", "Tooltip")
    local kinds = {}
    for _, c in ipairs(calls) do kinds[c.kind] = (kinds[c.kind] or 0) + 1 end
    eq(kinds[1], 1, "spell"); eq(kinds[25], 1, "macro"); eq(kinds[0], 1, "item")
    ns.Tooltip.Hook(); ns.Tooltip.Hook()
    eq(#calls, 3, "install once")
    -- off by default: the post-call adds nothing
    local tip = { n = 0 }; function tip.AddLine(t) t.n = t.n + 1 end
    for _, c in ipairs(calls) do if c.kind == 1 then c.fn(tip, { id = 1 }) end end
    eq(tip.n, 0)
end

function T.test_level_page_exposes_the_rank_table()
    local ns = setup(ranks())
    package.loaded = package.loaded
    assert(loadfile(Mock.addon_dir .. "/Level.lua"))("TorporSim", ns)
    assert(type(ns.Level.RankLines) == "function")
    local lines = ns.Level.RankLines()
    assert(type(lines) == "table" and #lines >= 1)
end

function T.test_memo_does_not_bypass_secret_or_settings()
    local spells = { [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } }
    local secretNow = false
    local ns, E = setup(spells)
    _G.C_Secrets.ShouldUnitStatsBeSecret = function() return secretNow end
    assert(E.Calc(1), "computed")
    secretNow = true
    eq(E.Calc(1), nil, "memoised, yet no number while stats are secret")
    eq(E.Line(1), nil)
    secretNow = false
    assert(E.Calc(1))
    _G.TorporSimDB.settings.effUsePower = false
    eq(E.Calc(1), nil, "setting off after memo")
    ns.Tools.reg = {}; E.RegisterTools()
    secretNow = true; _G.TorporSimDB.settings.effUsePower = true
    eq(ns.Tools.Call("spells.efficiency", { spell = 1 }).r, false, "John tool honours the gate")
end

function T.test_unknown_duration_overtime_is_not_a_range()
    local _, E = setup({})
    eq(E.ParseAmount("Heals 8 over 12 sec."), nil, "no duration known: not a range")
    near(E.ParseAmount("Heals 8 over 12 sec.", 12), 8)
    near(E.ParseAmount("Heals for 47 to 58."), 52.5)
    local spells = { [1] = { name = "Rejuv", rank = "Rank 1", desc = "Heals 8 over 12 sec.", cost = 40, cast = 0 } } -- no duration field
    local _, E2 = setup(spells)
    eq(E2.Calc(1), nil)
end

function T.test_table_kind_uses_description_when_duration_missing()
    local spells = {
        [1] = { name = "Mend", rank = "Rank 1", desc = "Heals 120 over 12 sec.", cost = 40, cast = 0, dur = 12 },
        [2] = { name = "Mend", rank = "Rank 2", desc = "Heals for 100 to 100.", cost = 40, cast = 0 } }
    local _, E = setup(spells)
    eq(#E.Table({ 1, 2 }), 2, "direct and over time are separate groups")
    eq(E.IsOverTime("Heals 8 over 12 sec."), true)
    eq(E.IsOverTime("Heals 8 to 12."), false)
end

function T.test_memo_expires_after_two_seconds()
    local n, now = 0, 0
    local ns, E = setup({ [1] = { name = "Heal", rank = "Rank 1", desc = "Heals for 100 to 100.", cost = 50, cast = 2000 } })
    _G.GetTime = function() return now end
    local get = _G.C_Spell.GetSpellDescription
    _G.C_Spell.GetSpellDescription = function(id) n = n + 1; return get(id) end
    E.Calc(1); now = 1; E.Calc(1); eq(n, 1)
    now = 2.5; E.Calc(1); eq(n, 2, "re-read after the TTL (spell power may have changed)")
end

function T.test_empty_description_not_memoised_and_requests_not_repeated_after_reset()
    local spells = { [1] = { name = "Heal", rank = nil, desc = "", cost = 50, cast = 2000 } }
    local ns, E = setup(spells)
    eq(E.Calc(1), nil)
    spells[1].desc = "Heals for 100 to 100."
    assert(E.Calc(1), "desc arrived: computed")
    local asked = 0
    _G.C_Spell.RequestLoadSpellData = function() asked = asked + 1 end
    E.Table({ 1 }); E.Reset(); E.Table({ 1 })
    eq(asked, 1, "asked survives Reset")
end

function T.test_events_include_talent_points_changed()
    local ev = {}
    Mock.reset(); _G.print = function() end
    local fr = setmetatable({}, { __index = function(t, k) return function(self, a) if k == "RegisterEvent" then ev[a] = true end; return self end end })
    _G.CreateFrame = function() return fr end
    Mock.load("Json", "Settings", "Tools", "SpellEff")
    assert(ev.CHARACTER_POINTS_CHANGED and ev.SPELLS_CHANGED)
end
return T
