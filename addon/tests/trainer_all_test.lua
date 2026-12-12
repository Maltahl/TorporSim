-- F044 Train-all button on the class trainer (Trainer.lua): the batch from the one trainer scan (class trainer only, available, not
-- ignored, no profession rows), the guard at accept (same ids, rows, costs), buy from the last row up, 5 s timer restarted by learned
-- events, one chat report, the John tool trainer.prepare_all (kind prepare), the setting (off by default).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local rows, bought, timers, lines
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    rows, bought, timers, lines = opts.rows or {
        { ret = { "Frostbolt", "available", nil, nil, "Rank 2" }, lv = 8, cost = 2000, id = 205 },
        { ret = { "Blink", "available", nil, nil, "Rank 1" }, lv = 20, cost = 10000, id = 1953 },
        { ret = { "Fireball", "unavailable", nil, nil, "Rank 3" }, lv = 22, cost = 9000, id = 145 },
    }, {}, {}, {}
    _G.GetNumTrainerServices = function() return #rows end
    _G.GetTrainerServiceInfo = function(i) return unpack(rows[i].ret, 1, 6) end
    _G.GetTrainerServiceLevelReq = function(i) return rows[i].lv end
    _G.GetTrainerServiceCost = function(i) return rows[i].cost or 0 end
    _G.C_TooltipInfo = { GetTrainerService = function(i) return rows[i].id and { id = rows[i].id } or nil end }
    _G.UnitLevel = function() return 20 end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.IsTradeskillTrainer = function() return opts.trade or false end
    _G.GetMoney = function() return opts.money or 50000 end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.BuyTrainerService = function(i) bought[#bought + 1] = i end
    _G.C_Timer = { After = function(s, f) timers[#timers + 1] = { s = s, f = f } end }
    _G.print = function(...) lines[#lines + 1] = table.concat({ ... }, " ") end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Log", "Tools", "Trainer")
    _G.CreateFrame = cf
    ns.Settings.Set("trainAll", true)
    return ns
end
local function fire(timersAll) -- run every pending timer (the latest generation decides)
    local t = timers; timers = {}
    for _, x in ipairs(t) do x.f() end
end

function T.test_setting_off_by_default()
    eq(setup().Settings.Defaults().trainAll, false)
end

function T.test_batch_is_available_rows_only()
    local TR = setup().Trainer
    local b = assert(TR.Batch())
    eq(b.n, 2); eq(b.total, 12000); eq(b.items[1].index, 1); eq(b.items[2].index, 2)
end

function T.test_no_profession_batch()
    local TR = setup({ trade = true }).Trainer
    local b, why = TR.Batch()
    eq(b, nil); eq(why, "profession trainer")
end

function T.test_profession_guard_fails_closed()
    local TR = setup().Trainer
    _G.IsTradeskillTrainer = nil
    eq(TR.Batch(), nil, "API missing: no batch")
    _G.IsTradeskillTrainer = function() error("boom") end
    eq(TR.Batch(), nil, "API throws: no batch")
    _G.IsTradeskillTrainer = function() return 1 end
    eq(TR.Batch(), nil, "truthy: no batch")
    _G.IsTradeskillTrainer = function() return nil end
    assert(TR.Batch(), "falsy result is a class trainer")
end

function T.test_rows_without_spell_id_never_batched()
    local TR = setup({ rows = {
        { ret = { "Frostbolt", "available", nil, nil, "Rank 2" }, lv = 8, cost = 2000 },
        { ret = { "Blink", "available", nil, nil, "Rank 1" }, lv = 20, cost = 10000, id = 1953 } } }).Trainer
    local b = assert(TR.Batch())
    eq(b.n, 1); eq(b.items[1].spellId, 1953)
end

function T.test_disabled_setting_refuses_press_accept_prepare()
    local ns = setup()
    local TR = ns.Trainer
    local b = TR.Batch()
    ns.Settings.Set("trainAll", false)
    eq(TR.Accept(b), false); eq(#bought, 0)
    local shown; TR.Confirm = function() shown = true end
    TR.Press(); eq(shown, nil, "no confirm when turned off")
    local out = ns.Tools.RunAll({ { name = "trainer.prepare_all" } })
    assert(out[1].e and tostring(out[1].e):find("turned off in settings", 1, true), tostring(out[1].e))
end

function T.test_no_timer_api_buys_nothing()
    local ns = setup()
    local TR = ns.Trainer
    _G.C_Timer = nil
    eq(TR.Accept(TR.Batch()), false); eq(#bought, 0); eq(TR.Pending(), false)
end

function T.test_trainer_closed_clears_pending()
    local TR = setup().Trainer
    TR.Accept(TR.Batch())
    eq(TR.Pending(), true)
    TR.OnEvent("TRAINER_CLOSED")
    eq(TR.Pending(), false)
end

function T.test_mount_on_update_and_when_toggled()
    local ns = setup()
    local TR = ns.Trainer
    local n = 0
    TR.Mount = function() n = n + 1 end
    TR.OnEvent("TRAINER_UPDATE"); eq(n, 1, "mounts on TRAINER_UPDATE")
    TR.OnEvent("TRAINER_SHOW"); eq(n, 2)
    ns.Settings.Set("trainAll", false); TR.OnEvent("TRAINER_UPDATE"); eq(n, 2, "off: no mount")
    ns.Settings.Set("trainAll", true); eq(n, 3, "toggled on: mounts")
end

function T.test_ignored_and_empty_and_combat()
    local ns = setup()
    _G.TorporSimCharDB.trainerPlan = { ignore = { [205] = true } }
    local b = ns.Trainer.Batch()
    eq(b.n, 1); eq(b.total, 10000)
    _G.TorporSimCharDB.trainerPlan = { ignore = { [205] = true, [1953] = true } }
    eq(ns.Trainer.Batch(), nil)
    _G.TorporSimCharDB.trainerPlan = nil
    Mock.combat = true
    eq(select(2, ns.Trainer.Batch()), "in combat")
end

function T.test_train_all_batch_guard()
    local ns = setup()
    local TR = ns.Trainer
    local b = TR.Batch()
    rows[#rows + 1] = { ret = { "Polymorph", "available", nil, nil, "Rank 1" }, lv = 18, cost = 100, id = 118 } -- a third row appears
    eq(TR.Accept(b), false); eq(#bought, 0, "list changed: nothing bought")
    local b2 = TR.Batch()
    eq(TR.Accept(b2), true)
    eq(bought[1], 4); eq(bought[2], 2); eq(bought[3], 1) -- last row first
end

function T.test_guard_on_cost_and_money()
    local ns = setup()
    local b = ns.Trainer.Batch()
    rows[1].cost = 2500
    eq(ns.Trainer.Accept(b), false, "a cost changed"); eq(#bought, 0)
    local ns2 = setup({ money = 100 })
    local b2 = ns2.Trainer.Batch()
    eq(b2.short, 11900)
    eq(ns2.Trainer.Accept(b2), false, "cannot afford the batch"); eq(#bought, 0)
end

function T.test_pending_locks_and_report()
    local ns = setup()
    local TR = ns.Trainer
    eq(TR.Accept(TR.Batch()), true)
    eq(TR.Pending(), true)
    eq(TR.Accept(TR.Batch()), false, "locked while a batch is pending"); eq(#bought, 2)
    TR.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 1953)
    eq(TR.Pending(), true)
    TR.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 205)
    eq(TR.Pending(), false)
    eq(#lines, 1)
    assert(lines[1]:find("2 ", 1, true) and lines[1]:find("1g 20s", 1, true), lines[1])
end

function T.test_train_all_timeout()
    local ns = setup()
    local TR = ns.Trainer
    TR.Accept(TR.Batch())
    eq(timers[#timers].s, 5)
    fire()
    eq(TR.Pending(), false, "closed after 5 s")
    timers = {}
    assert(lines[1], "reports what was learned (none)")
    -- a learned event restarts the timer
    TR.Accept(TR.Batch())
    TR.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 1)
    eq(TR.Pending(), true)
    eq(#timers, 2)
    timers[1].f() -- the timer from before the learned event: stale, does nothing
    eq(TR.Pending(), true, "stale timer ignored after the restart")
    eq(timers[2].s, 5, "restarted at 5 s")
    timers[2].f()
    eq(TR.Pending(), false)
end

function T.test_updates_coalesced_while_pending()
    local ns = setup()
    local TR = ns.Trainer
    local n = 0
    local scan = ns.Log.TrainerServices
    ns.Log.TrainerServices = function() n = n + 1; return scan() end
    TR.Accept(TR.Batch())
    local before = n
    TR.OnEvent("TRAINER_UPDATE"); TR.OnEvent("TRAINER_UPDATE")
    eq(n, before, "no rescan while a batch is pending")
end

function T.test_john_tool_is_prepare_and_click_buys()
    local ns = setup()
    local TL = ns.Tools
    eq(TL.ProtectedName("trainer.prepare_all"), false)
    local def = TL.reg["trainer.prepare_all"]
    assert(def and def.kind == "prepare", "registered as prepare")
    local out = TL.RunAll({ { name = "trainer.prepare_all" } })
    assert(out[1].r and out[1].r.prepared, "prepared a button")
    eq(#bought, 0, "John bought nothing")
    local j = ns.Json.encode(out[1].r); assert(#j <= 160, #j)
    local accepted
    ns.Trainer.Confirm = function(b, onAccept) accepted = b; onAccept() end
    eq(TL.Click(1), true)
    eq(accepted.n, 2); eq(#bought, 2, "the player's click bought")
end

function T.test_john_tool_refuses_without_batch()
    local ns = setup({ trade = true })
    local out = ns.Tools.RunAll({ { name = "trainer.prepare_all" } })
    assert(out[1].e, "error result")
    eq(#ns.Tools.Prepared(), 0)
end

function T.test_gold_no_overflow()
    local TR = setup().Trainer
    local s = TR.Gold(3000000000)
    assert(s:find("300000g", 1, true), s)
end

return T
