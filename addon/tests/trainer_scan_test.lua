-- F042: the one trainer scan (Log.lua), service kind found by value (Forever puts it 2nd, Classic 3rd), spell id from the
-- tooltip info, the account catalog per class, Butler reading the same scan, and the "Train next" plan.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function trainer(rows, opts)
    opts = opts or {}
    _G.GetNumTrainerServices = function() return #rows end
    _G.GetTrainerServiceInfo = function(i) return unpack(rows[i].ret, 1, rows[i].n or 6) end
    _G.GetTrainerServiceLevelReq = opts.noLevelReq and nil or function(i) return rows[i].lv end
    _G.GetTrainerServiceCost = function(i) return rows[i].cost or 0 end
    _G.C_TooltipInfo = { GetTrainerService = function(i) return rows[i].id and { id = rows[i].id } or nil end }
    _G.UnitLevel = function() return opts.level or 20 end
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.IsTradeskillTrainer = function() return opts.trade or false end
end
local function load()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Sell", "GuildData", "Crafts", "Panels", "Log", "Butler")
    _G.CreateFrame = cf
    return ns
end

function T.test_trainer_kind_found_anywhere()
    local ns = load()
    trainer({
        { ret = { "Frostbolt", "available", nil, nil, "Rank 2" }, lv = 8, cost = 200, id = 205 }, -- Forever order
        { ret = { "Fireball", "Rank 3", "unavailable", 1 }, lv = 22, cost = 900, id = 145 },  -- Classic order
        { ret = { "Arcane Missiles", nil, "available", 12, nil, 136000 }, lv = nil, cost = 300 }, -- level only in the 4th return
        { ret = { "Frost Spells", "header" } },
        { ret = { "Blink", "used" }, lv = 20, id = 1953 },
    })
    local s = ns.Log.TrainerServices()
    eq(#s, 3, "header and used rows are not to-train")
    eq(s[1].name, "Frostbolt"); eq(s[1].state, "available"); eq(s[1].rank, "Rank 2"); eq(s[1].spellId, 205); eq(s[1].level, 8)
    eq(s[2].state, "unavailable"); eq(s[2].rank, "Rank 3"); eq(s[2].level, 22)
    eq(s[3].level, 12, "4th return when no level req"); eq(s[3].rank, "")
end

function T.test_missing_kind_available_at_level()
    local ns = load()
    trainer({ { ret = { "Bandage", nil, nil, nil }, lv = 15, cost = 10 }, { ret = { "Heavy Bandage", nil }, lv = 30, cost = 50 }, { ret = { "No Level" } } }, { level = 20 })
    local s = ns.Log.TrainerServices()
    eq(#s, 2, "a row with no kind and no level is a header")
    eq(s[1].state, "available"); eq(s[2].state, "unavailable")
end

function T.test_scan_feeds_log_butler_and_catalog()
    local ns = load()
    trainer({ { ret = { "Frostbolt", "available", nil, nil, "Rank 2" }, lv = 8, cost = 200, id = 205 }, { ret = { "Blink", "used" }, lv = 20, cost = 1000, id = 1953 } })
    ns.Log.OnEvent("TRAINER_SHOW")
    eq(#_G.TorporSimCharDB.log.trainer.services, 1, "Log keeps the to-train rows (was empty with the 2nd-return kind)")
    ns.Butler.ScanTrainer()
    eq(#ns.Butler.Trainer().services, 1, "Butler reads the same scan")
    local cat = _G.TorporSimDB.trainerCatalog.MAGE
    eq(cat[205].level, 8); eq(cat[205].cost, 200); eq(cat[1953].name, "Blink", "learned spells enter the catalog too")
end

function T.test_profession_trainer_not_in_catalog()
    local ns = load()
    trainer({ { ret = { "Tailoring", "available" }, lv = 5, cost = 10, id = 3908 } }, { trade = true })
    ns.Log.OnEvent("TRAINER_SHOW")
    eq(_G.TorporSimDB.trainerCatalog, nil, "profession trainer never feeds the class catalog")
end

function T.test_catalog_cap()
    local ns = load()
    local rows = {}
    for i = 1, 60 do rows[i] = { ret = { "S" .. i, "unavailable" }, lv = i, cost = i, id = 1000 + i } end
    trainer(rows)
    local cat = { }
    for i = 1, 400 do cat[i] = { level = 1, cost = 1, name = "old" } end
    _G.TorporSimDB.trainerCatalog = { MAGE = cat }
    ns.Log.OnEvent("TRAINER_SHOW")
    local n = 0
    for _ in pairs(_G.TorporSimDB.trainerCatalog.MAGE) do n = n + 1 end
    assert(n <= 400, "catalog capped at 400, got " .. n)
end

function T.test_train_next_plan()
    local ns = load()
    _G.TorporSimDB.trainerCatalog = { MAGE = {
        [1] = { name = "A", level = 20, cost = 1000 }, [2] = { name = "B", level = 21, cost = 2000 },
        [3] = { name = "C", level = 22, cost = 3000 }, [4] = { name = "D", level = 24, cost = 9000 }, [5] = { name = "Known", level = 18, cost = 5 }, [6] = { name = "Known", level = 12, cost = 5 } } }
    _G.C_SpellBook = { IsSpellKnown = function(id) return id == 5 end }
    _G.UnitClass = function() return "Mage", "MAGE" end
    local p = ns.Log.TrainNext(20, 2500)
    eq(p.nowN, 1, "a lower rank of a known spell is not to train"); eq(p.nowCost, 1000)
    eq(p.nextN, 2, "levels 21-22"); eq(p.nextCost, 5000)
    eq(p.short, 3500, "1000 + 5000 - 2500 gold carried")
    eq(#p.rows, 3); eq(p.rows[1].name, "A"); eq(p.rows[3].name, "C")
    eq(ns.Log.TrainNext(20, 1e9).short, 0)
    _G.TorporSimDB.trainerCatalog = nil
    eq(ns.Log.TrainNext(20, 0), nil, "empty catalog: no plan")
end

function T.test_train_next_lines()
    local ns = Mock.load("Where")
    local coin = function(c) return c .. "c" end
    eq(ns.Where.TrainLines(nil, coin), nil, "no catalog: no block (Butler's job says visit the trainer)")
    local p = { nowN = 1, nowCost = 1000, nextN = 2, nextCost = 5000, short = 3500,
        rows = { { name = "A", rank = "Rank 2", level = 20, cost = 1000 }, { name = "B", rank = "", level = 21, cost = 2000 }, { name = "C", level = 22, cost = 3000 } } }
    local l = ns.Where.TrainLines(p, coin, 20)
    eq(l.head, "Train now: 1 spell, 1000c. Next 2 levels: 2 spells, 5000c.")
    eq(l.money, "Short by 3500c", "a plain sentence, no glyphs")
    eq(l.rows[1], "Level 20  A (Rank 2)  1000c"); eq(l.rows[2], "Level 21  B  2000c")
    p.short = 0
    eq(ns.Where.TrainLines(p, coin, 20).money, "You can afford it")
    local many = { nowN = 0, nowCost = 0, nextN = 9, nextCost = 9, short = 0, rows = {} }
    for i = 1, 9 do many.rows[i] = { name = "S" .. i, level = 21, cost = 1 } end
    eq(#ns.Where.TrainLines(many, coin, 20).rows, 7, "6 rows and an 'and 3 more' line")
    eq(ns.Where.TrainLines(many, coin, 20).rows[7], "and 3 more")
    eq(ns.Where.TrainLines({ nowN = 0, nowCost = 0, nextN = 0, nextCost = 0, short = 0, rows = {} }, coin, 20), nil, "nothing to train soon: no block")
end

return T
