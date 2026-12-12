-- F043: the downranked-spell action-bar updater (DownRank.lua). Detect after a learned event, report one line, rewrite slots only on
-- the player's click, out of combat, never keepLow slots, stop at once when combat starts. Fake spell and action-bar APIs.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local TOUCH = { "TorporSimDB", "TorporSimCharDB", "TorporSim", "UnitClass", "InCombatLockdown", "GetActionInfo", "C_Spell", "C_SpellBook", "PlaceAction",
    "ClearCursor", "GetNumTrainerServices", "CreateFrame", "issecretvalue", "UnitName", "UnitFullName", "GetRealmName", "UnitRace", "UnitLevel" }
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- spells: id -> { name, rank }; known: id set; bar: slot -> { type, id }
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "Tools", "DownRank")
    _G.CreateFrame = cf
    local fx = { spells = { [100] = { "Heal", 1 }, [101] = { "Heal", 2 }, [102] = { "Heal", 3 }, [200] = { "Smite", 1 }, [201] = { "Smite", 2 } },
        known = { [100] = true, [101] = true, [102] = true, [200] = true, [201] = true }, bar = {}, placed = {}, cursor = nil, combat = false, cleared = 0 }
    for k, v in pairs(o.bar or {}) do fx.bar[k] = v end
    _G.UnitClass = function() return "Priest", "PRIEST" end
    _G.InCombatLockdown = function() return fx.combat end
    _G.GetActionInfo = function(s) local b = fx.bar[s]; if b then return b[1], b[2], "spell" end end
    _G.C_Spell = { GetSpellName = function(id) return fx.spells[id] and fx.spells[id][1] end,
        GetSpellSubtext = function(id) return fx.spells[id] and ("Rank " .. fx.spells[id][2]) or nil end,
        PickupSpell = function(id) fx.cursor = id end }
    _G.C_SpellBook = { IsSpellKnown = function(id) return fx.known[id] == true end }
    _G.PlaceAction = function(s) fx.placed[#fx.placed + 1] = { s, fx.cursor }; fx.bar[s] = { "spell", fx.cursor }; if o.combatAfter and #fx.placed >= o.combatAfter then fx.combat = true end end
    _G.ClearCursor = function() fx.cursor = nil; fx.cleared = fx.cleared + 1 end
    _G.GetNumTrainerServices = nil
    _G.TorporSimDB.trainerCatalog = { PRIEST = { [101] = { name = "Heal", rank = "Rank 2", level = 4, cost = 100 }, [102] = { name = "Heal", rank = "Rank 3", level = 10, cost = 300 } } }
    return ns, ns.DownRank, fx
end
local function bar3() return { [1] = { "spell", 100 }, [5] = { "spell", 101 }, [9] = { "spell", 100 } } end

function T.test_downrank_detect_only()
    local ns, D, fx = setup({ bar = { [5] = { "spell", 101 } } })
    D.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 102)
    eq(#D.Stale(), 1, "one old slot")
    eq(D.Line(), "1 bar slot uses an old rank")
    eq(#fx.placed, 0, "no PlaceAction without a click")
    fx.bar = bar3()
    eq(D.Line(), "3 bar slots use an old rank")
end

function T.test_nothing_stale_no_line()
    local ns, D, fx = setup({ bar = { [5] = { "spell", 102 }, [6] = { "macro", 7 }, [7] = { "item", 4 } } })
    eq(D.Line(), nil, "rank 3 on the bar, macro and item ignored")
    eq(#D.Stale(), 0)
end

function T.test_update_click_keeplow_and_combat_stop()
    local ns, D, fx = setup({ bar = bar3() })
    D.KeepLow(9, true)
    local n = D.Update()
    eq(n, 2, "3 slots, one keepLow: 2 placements")
    eq(fx.bar[5][2], 102); eq(fx.bar[1][2], 102); eq(fx.bar[9][2], 100, "keepLow slot untouched")
    eq(fx.cleared, 2, "cursor cleared after each slot")
    eq(fx.cursor, nil)
    ns, D, fx = setup({ bar = bar3(), combatAfter = 1 })
    local n2, why = D.Update()
    eq(n2, 1, "combat starts after the first: stops"); eq(why, "combat")
    eq(#fx.placed, 1)
end

function T.test_no_update_in_combat()
    local ns, D, fx = setup({ bar = bar3() })
    fx.combat = true
    local n, why = D.Update()
    eq(n, 0); eq(why, "combat"); eq(#fx.placed, 0, "never a PlaceAction in combat")
end

function T.test_keeplow_persists_and_right_click_toggle()
    local ns, D, fx = setup({ bar = bar3() })
    D.KeepLow(5, true)
    eq(_G.TorporSimCharDB.trainerPlan.keepLow[5], true)
    eq(D.IsKept(5), true)
    eq(D.Line(), "2 bar slots use an old rank", "kept slots are not counted")
    D.KeepLow(5, false)
    eq(D.IsKept(5), false)
end

function T.test_no_api_is_quiet()
    local ns, D = setup()
    _G.GetActionInfo = nil
    eq(#D.Stale(), 0); eq(D.Line(), nil); eq(D.Update(), 0)
end

function T.test_tools_registered_and_safe()
    local ns, D, fx = setup({ bar = bar3() })
    local TL = ns.Tools
    eq(TL.reg["trainer.old_ranks"].kind, "read")
    eq(TL.reg["trainer.keep_low"].kind, "action")
    eq(TL.reg["trainer.update_bars"].kind, "prepare", "PlaceAction waits for the player's click")
    local r = TL.Call("trainer.old_ranks", {})
    eq(r.ok, true); eq(r.r.n, 3)
    local c = TL.Call("trainer.update_bars", {})
    eq(c.ok, true); eq(#fx.placed, 0, "preparing places nothing")
    eq(TL.Click(1), true); eq(#fx.placed, 3, "the click does")
    fx.combat = true
    eq(TL.Call("trainer.keep_low", { slot = 1, on = true }).err, "in combat")
end

function T.test_gold_free_line_no_glyphs()
    local ns, D, fx = setup({ bar = bar3() })
    local s = D.Line() .. D.Tip(D.Stale()[1])
    assert(not s:find("\226\156\147") and not s:find("\226\134\146") and not s:find("\226\137\136"), "no check, arrow or approx glyph")
    assert(not s:find("%%d"))
end

-- every test puts the globals it touched back: a later test file must not see a fake combat state or action bar
for k, f in pairs(T) do
    T[k] = function()
        local saved = {}
        for _, g in ipairs(TOUCH) do saved[g] = _G[g] end
        local ok, e = pcall(f)
        for _, g in ipairs(TOUCH) do _G[g] = saved[g] end
        if not ok then error(e, 0) end
    end
end
return T
