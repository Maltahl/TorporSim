-- ClassHelp.lua pet care (F081, spec blackthornes-pets.md s3, s5, s6): food picker, feed state, pet key macro, food reserve, stone bar, Misdirection.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function load(...)
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    return Mock.load(...)
end
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function food(bag, slot, id, count, lvl, o)
    local t = { bag = bag, slot = slot, itemID = id, count = count, itemLevel = lvl, eats = true }
    for k, v in pairs(o or {}) do t[k] = v end
    return t
end

function T.test_pickfood_lowest_full_effect()
    local P = load("ClassHelp").ClassHelp.Pet
    local pick = P.PickFood({ food(0, 1, 10, 5, 45), food(0, 2, 11, 5, 30), food(0, 3, 12, 5, 20) }, 35)
    eq(pick.itemID, 11, "level 30 is the lowest with item level >= pet level - 10... 20 is too low")
    eq(P.PickFood({ food(0, 1, 10, 5, 25), food(0, 2, 11, 5, 45) }, 35).itemID, 10, "25 >= 35-10 is full effect and cheaper")
end

function T.test_pickfood_fallback_highest_when_none_full()
    local P = load("ClassHelp").ClassHelp.Pet
    eq(P.PickFood({ food(0, 1, 10, 5, 5), food(0, 2, 11, 5, 12) }, 40).itemID, 11)
    eq(P.PickFood({}, 40), nil)
end

function T.test_pickfood_skips_uneatable_and_unknown_buff()
    local P = load("ClassHelp").ClassHelp.Pet
    eq(P.PickFood({ food(0, 1, 10, 5, 40, { eats = false }) }, 40), nil, "pet does not eat it")
    eq(P.PickFood({ food(0, 1, 10, 5, 40, { buff = "unknown" }) }, 40), nil, "tooltip not loaded: skipped this pass")
end

function T.test_pickfood_buff_food_last_or_never()
    local P = load("ClassHelp").ClassHelp.Pet
    local items = { food(0, 1, 10, 5, 40, { buff = true }), food(0, 2, 11, 5, 5) }
    eq(P.PickFood(items, 40).itemID, 11, "plain food wins even when weak")
    eq(P.PickFood({ items[1] }, 40).itemID, 10, "only buff food: it is used")
    eq(P.PickFood({ items[1] }, 40, { neverBuffFood = true }), nil, "never")
end

function T.test_pickfood_ties_normal_bags_before_reagent_then_small_stack()
    local P = load("ClassHelp").ClassHelp.Pet
    eq(P.PickFood({ food(5, 1, 10, 2, 40), food(0, 1, 10, 9, 40) }, 40).bag, 0, "bag 5 last")
    eq(P.PickFood({ food(0, 1, 10, 9, 40), food(1, 1, 10, 3, 40) }, 40).bag, 1, "smaller stack first")
end

function T.test_countfood_full_effect_units_across_bags()
    local P = load("ClassHelp").ClassHelp.Pet
    eq(P.CountFood({ food(0, 1, 10, 4, 40), food(5, 1, 10, 3, 35), food(0, 2, 11, 9, 5), food(0, 3, 12, 6, 40, { eats = false }) }, 40), 7)
end

function T.test_mood_states()
    local P = load("ClassHelp").ClassHelp.Pet
    local m = P.Mood(3, 125); eq(m.state, "happy"); eq(m.pct, 125)
    eq(P.Mood(2, 100).state, "content"); eq(P.Mood(1, 75).state, "unhappy")
    eq(P.Mood(nil, nil).state, "unknown")
    eq(P.Mood(1).pct, 75, "damage % from the state when the game gave none")
end

function T.test_card_lines()
    local P = load("ClassHelp").ClassHelp.Pet
    local lines = P.CardLines({ name = "Rex", level = 30, family = "Wolf", happiness = 2, damage = 100, loyalty = "Companion",
        tpTotal = 40, tpUsed = 12, diet = { "Meat", "Fish" }, health = 1200, armor = 800, ap = 90, dmin = 20, dmax = 30, speed = 1.5 })
    local all = table.concat(lines, "\n")
    assert(all:find("Rex") and all:find("Wolf") and all:find("Companion"), all)
    assert(all:find("28") and all:find("40"), "training points free/total: " .. all)
    assert(all:find("Meat, Fish"), all)
    assert(all:find("1.5"), all)
    assert(not all:find("nan"))
end

function T.test_feedstate_rules()
    local P = load("ClassHelp").ClassHelp.Pet
    local s = P.FeedState({ happiness = 1, hasFood = true, eatLeft = 0 })
    assert(s.show and s.enabled and s.label == "Feed")
    s = P.FeedState({ happiness = 3, hasFood = true, eatLeft = 0 })
    assert(not s.show, "content or better: hidden unless always")
    assert(P.FeedState({ happiness = 3, hasFood = true, eatLeft = 0, always = true }).show)
    s = P.FeedState({ happiness = 1, hasFood = true, eatLeft = 12.4 })
    assert(s.show and not s.enabled and s.label == "12", "eating: countdown, click does nothing: " .. tostring(s.label))
    s = P.FeedState({ happiness = 1, hasFood = false, eatLeft = 0 })
    assert(not s.show and s.why, "no food: hidden with a reason")
    assert(not P.FeedState({ noPet = true, happiness = 1, hasFood = true }).show)
end

function T.test_keymacro_hunter()
    local P = load("ClassHelp").ClassHelp.Pet
    local m = P.KeyMacro({ class = "HUNTER", alive = false, petOut = false })
    assert(m:match("^/cast %[combat,@pet,nodead%] Mend Pet"), "Mend Pet is first: " .. m)
    assert(m:find("%[nocombat%] Call Pet"), m)
    assert(P.KeyMacro({ class = "HUNTER", petOut = true, petDead = true }):find("Revive Pet"))
    local f = P.KeyMacro({ class = "HUNTER", petOut = true, feed = { bag = 1, slot = 4 } })
    assert(f:find("Feed Pet") and f:find("%[nocombat%] 1 4"), f)
    local nofeed = P.KeyMacro({ class = "HUNTER", petOut = true, eating = true, feed = { bag = 1, slot = 4 } })
    assert(not nofeed:find("Feed Pet"), "pet key skips feeding while it eats: " .. nofeed)
end

function T.test_keymacro_warlock_last_demon_and_dismiss()
    local P = load("ClassHelp").ClassHelp.Pet
    local m = P.KeyMacro({ class = "WARLOCK", petOut = false, lastDemon = "Voidwalker" })
    assert(m:find("Summon Voidwalker") and not m:find("Mend Pet"), m)
    assert(P.KeyMacro({ class = "WARLOCK", petOut = false }) == "", "no demon seen yet: nothing")
    assert(P.DismissMacro():find("Dismiss Pet"))
end

function T.test_surplus_keeps_n_in_pick_order()
    local P = load("ClassHelp").ClassHelp.Pet
    local items = { food(0, 1, 10, 8, 40), food(0, 2, 11, 4, 20) }
    local out = P.Surplus(items, 40, 10)
    local n = 0; for _, s in ipairs(out) do n = n + s.qty end
    eq(n, 2, "12 edible full effect, keep 10: send 2")
    eq(#P.Surplus(items, 40, 0), 0, "0 = reserve off, nothing planned")
    eq(#P.Surplus(items, 40, 50), 0)
end

function T.test_surplus_job_goes_to_transfer_not_sent()
    local ns = load("Transfer", "ClassHelp")
    local P = ns.ClassHelp.Pet
    _G.TorporSimDB.chars = { ["Me-R"] = { name = "Me" }, ["Bank-R"] = { name = "Bank" } }
    local jobs = {}
    local made = P.PlanSurplus(jobs, { { bag = 0, slot = 1, itemID = 10, qty = 3 } }, "Me-R", "Bank-R", _G.TorporSimDB.chars)
    eq(#jobs, 1); eq(made, 1); eq(jobs[1].item, 10); eq(jobs[1].qty, 3); eq(jobs[1].state, "open")
end

function T.test_stonebar_model()
    local P = load("ClassHelp").ClassHelp.Stones
    local m = P.Model({ shards = 2, healthstone = true, soulstone = { holder = "Tank", left = 1500 }, firestone = false, spellstone = true, drainSoul = true })
    eq(m.lowShards, true, "red edge")
    local by = {}; for _, e in ipairs(m.slots) do by[e.key] = e end
    eq(by.soulstone.text, "Tank 25m", "holder and time"); eq(by.healthstone.have, true); eq(by.firestone.have, false)
    eq(#m.slots, 5 - 0)
    eq(P.Model({ shards = 2, drainSoul = false }).lowShards, false, "warn only once Drain Soul is known")
    eq(P.Model({ shards = 20, drainSoul = true }).lowShards, false)
    eq(P.TimeText(45), "45s"); eq(P.TimeText(3700), "1h")
end

function T.test_stonebar_click_uses_or_creates()
    local P = load("ClassHelp").ClassHelp.Stones
    local a = P.ClickAction({ key = "healthstone", have = true, itemID = 5509 })
    eq(a.type, "item"); eq(a.item, "item:5509")
    local c = P.ClickAction({ key = "healthstone", have = false, create = 5699 })
    eq(c.type, "spell"); eq(c.spell, 5699)
    eq(P.ClickAction({ key = "firestone", have = false }), nil, "no stone, no spell known")
end

function T.test_misdirect_target_pick()
    local M = load("ClassHelp").ClassHelp.Misdirect
    local roster = { { name = "Mage", role = "DAMAGER" }, { name = "Tank", role = "TANK" }, { name = "Tank2", role = "TANK", mt = true } }
    eq(M.PickTarget(roster, { pet = true }), "Tank2", "assigned main tank first")
    eq(M.PickTarget({ roster[1], roster[2] }, {}), "Tank")
    eq(M.PickTarget({ roster[1] }, { pet = true }), "pet", "no tank: the pet")
    eq(M.PickTarget({ roster[1] }, {}), nil)
    eq(M.PickTarget(roster, { pick = "Mage" }), "Mage", "chosen name stays when still in the group")
end

function T.test_misdirect_macro()
    local M = load("ClassHelp").ClassHelp.Misdirect
    eq(M.Macro("Tank"), "/cast [@Tank,nodead] Misdirection")
    eq(M.Macro("pet"), "/cast [@pet,nodead] Misdirection")
    eq(M.Macro(nil), "")
    eq(M.Macro("Bad;Name\n/run x"), "", "names are checked, no macro injection")
end

function T.test_secure_attributes_not_touched_in_combat()
    local ns = load("ClassHelp")
    local set = {}
    local P = ns.ClassHelp.Pet
    _G.InCombatLockdown = function() return true end
    local b = { SetAttribute = function(_, k, v) set[k] = v end }
    eq(P.ApplyAttributes(b, "/cast x"), false)
    assert(next(set) == nil)
    _G.InCombatLockdown = function() return false end
    eq(P.ApplyAttributes(b, "/cast x"), true)
    eq(set.type, "macro"); eq(set.macrotext, "/cast x")
end

function T.test_john_tools_registered()
    local ns = load("ClassHelp", "Tools")
    ns.ClassHelp.Pet.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["pet.status"].kind, "read")
    eq(TL.reg["pet.food"].kind, "read")
    eq(TL.reg["pet.foodtoalt"].kind, "prepare")
    eq(TL.reg["misdirect.who"].kind, "read")
    eq(TL.reg["stones.status"].kind, "read")
    -- never a protected verb: nothing casts or feeds by itself
    for n in pairs(TL.reg) do assert(not (n:find("^pet%.feed$") or n:find("%.cast")), n) end
end

function T.test_bindings_file_and_toc()
    local dir = (debug.getinfo(1, "S").source:match("^@(.*)/tests/[^/]*$") or ".") .. "/TorporSim/"
    local f = assert(io.open(dir .. "Bindings.xml", "r"))
    local x = f:read("*a"); f:close()
    assert(x:find("CLICK TorporSimPetKey:LeftButton") and x:find("CLICK TorporSimPetDismiss:LeftButton"), "two bindings")
end


local function toolsEnv()
    local ns = load("Transfer", "ClassHelp", "Tools")
    ns.ClassHelp.Pet.RegisterTools()
    _G.TorporSimDB.chars = { ["Me-R"] = { name = "Me", realm = "R" }, ["Bank-R"] = { name = "Bank", realm = "R" }, ["Far-X"] = { name = "Far", realm = "X" } }
    _G.TorporSimDB.pet = { reserve = 1 }
    ns.Transfer.Me = function() return "Me-R" end
    _G.UnitClass = function() return "X", "HUNTER" end
    _G.UnitLevel = function() return 30 end
    _G.C_PetInfo = { CanPetEatItem = function() return true end }
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 1 or 0 end,
        GetContainerItemInfo = function() return { itemID = 10, stackCount = 5 } end }
    _G.GetItemInfo = function() return "f", nil, 1, 30 end
    return ns
end

function T.test_foodtoalt_public_label_has_no_alt_name()
    local ns = toolsEnv()
    local r = ns.Tools.Call("pet.foodtoalt", { to = "Bank-R" })
    assert(r.ok, tostring(r.err))
    assert(not tostring(r.r.prepared):find("Bank"), "alt name rides to the server: " .. tostring(r.r.prepared))
    assert(ns.Tools.Prepared()[1].label:find("Bank"), "local button still names the alt")
end

function T.test_foodtoalt_rejects_bad_destination()
    local ns = toolsEnv()
    for _, to in ipairs({ "Me-R", "Far-X", "Nobody-R" }) do
        local r = ns.Tools.Call("pet.foodtoalt", { to = to })
        assert(not r.ok, to .. " accepted")
    end
end

function T.test_plansurplus_time_not_gettime()
    local ns = load("Transfer", "ClassHelp")
    _G.GetTime = function() return 5 end
    _G.time = function() return 1700000000 end
    local jobs = {}
    ns.ClassHelp.Pet.PlanSurplus(jobs, { { itemID = 10, qty = 1 } }, "Me-R", "Bank-R", { ["Me-R"] = { realm = "R" }, ["Bank-R"] = { realm = "R" } })
    eq(jobs[1].at, 1700000000)
end

function T.test_misdirect_who_is_generic()
    local ns = load("ClassHelp", "Tools")
    ns.ClassHelp.Pet.RegisterTools()
    _G.GetNumGroupMembers = function() return 2 end
    _G.IsInRaid = function() return false end
    _G.UnitName = function(u) return u == "party1" and "Secretname" or "Me" end
    _G.UnitGroupRolesAssigned = function(u) return u == "party1" and "TANK" or "DAMAGER" end
    local r = ns.Tools.Call("misdirect.who", {})
    assert(r.ok and not tostring(r.r.target):find("Secretname"), tostring(r.r.target))
    eq(r.r.target, "tank")
end

function T.test_surplus_nil_level_and_clamps()
    local P = load("ClassHelp").ClassHelp.Pet
    eq(#P.Surplus({ food(0, 1, 10, 8, 40) }, nil, 2), 1, "nil pet level does not error")
    eq(#P.Surplus({ food(0, 1, 10, 8, nil) }, 40, 2), 0, "food without item level skipped")
    _G.TorporSimDB = { pet = { reserve = 99999 } }
    eq(P.Cfg().reserve, 200)
    _G.TorporSimDB = { pet = { reserve = -4 } }
    eq(P.Cfg().reserve, 0)
end

function T.test_lastdemon_capped_and_soulstone_boolean()
    local ns = load("ClassHelp")
    local P, S = ns.ClassHelp.Pet, ns.ClassHelp.Stones
    eq(P.KeyMacro({ class = "WARLOCK", lastDemon = string.rep("a", 30) }), "")
    local m = S.Model({ soulstone = true })
    eq(m.slots[3].have, true)
end

function T.test_info_cache_resets_on_pet_change()
    local P = load("ClassHelp").ClassHelp.Pet
    local name, tp = "Rex", 9
    _G.UnitName = function() return name end
    _G.UnitCreatureFamily = function() return "Wolf" end
    _G.C_PetInfo = { GetPetTrainingPoints = function() return tp, 0 end }
    eq(P.Info().tpTotal, 9)
    name, tp = "Fido", nil
    eq(P.Info().tpTotal, nil, "old pet's training points must not show on the new pet")
end

function T.test_registerevent_failure_tolerated()
    local ns = load("ClassHelp")
    _G.UnitClass = function() return "X", "HUNTER" end
    _G.CreateFrame = function()
        local f = {}
        function f:RegisterEvent(e) if e == "PET_BAR_UPDATE" then error("unknown event") end; self.n = (rawget(self, "n") or 0) + 1 end
        function f:SetScript() end
        return setmetatable(f, { __index = function() return function() end end })
    end
    ns.ClassHelp.Pet.Apply()
    assert(ns.ClassHelp.Pet.events.n >= 6, "events after the bad one still registered")
end

-- seam with the unit frames replacement (F319): Swap.Park hides the Blizzard PetFrame for the session (new installs), so a Feed strip
-- parented to it would be invisible; it hangs on UIParent and anchors to our pet frame instead
function T.test_feed_strip_survives_petframe_parked()
    local ns = load("ClassHelp")
    local saved = { UnitClass = _G.UnitClass, UnitExists = _G.UnitExists, UnitLevel = _G.UnitLevel, CreateFrame = _G.CreateFrame, PetFrame = _G.PetFrame, UIParent = _G.UIParent }
    local function frame(parent)
        local f = { parent = parent or false }
        function f:GetParent() return self.parent end
        return setmetatable(f, { __index = function(_, k) if k:find("^Create") then return function() return setmetatable({}, { __index = function() return function() end end }) end end return function() end end })
    end
    _G.UIParent = frame()
    _G.PetFrame = frame(_G.UIParent)
    _G.CreateFrame = function(_, _, parent) return frame(parent or _G.UIParent) end
    _G.UnitClass = function() return "X", "HUNTER" end
    _G.UnitExists = function() return true end
    _G.UnitLevel = function() return 30 end
    local P = ns.ClassHelp.Pet
    P.Refresh()
    local b, p = P.strip, nil
    if b then p = b:GetParent(); while p and p ~= _G.PetFrame do p = p:GetParent() end end
    for k, v in pairs(saved) do _G[k] = v end -- nothing leaks into the next test file
    assert(b, "strip built")
    assert(not p, "the Feed strip must not be a child of PetFrame (parked = hidden)")
end

return T
