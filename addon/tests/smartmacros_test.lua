-- F193: smart consumable macros (TS Heal / TS Mana / TS Food / TS Drink / TS Bandage on the best carried item, written out of combat
-- only, after the first PLAYER_ENTERING_WORLD) and the macro checker. Spec: wow-forever-cleanroom/specs/naowh-smart-macros.md (9).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a tiny ladder set (Macros.lua reads ns.MacroData)
local DATA = {
    potion = { { 13446, 45, 1750, "" }, { 3928, 35, 1000, "" }, { 929, 12, 455, "" }, { 858, 5, 180, "" }, { 118, 1, 90, "" }, { 17348, 45, 1400, "" }, { 241650, 60, 3500, "s" } },
    mana = { { 6149, 31, 700, "" }, { 3385, 14, 400, "" }, { 2455, 5, 170, "" } },
    stone = { { 5512, 1, 100, "c" } },
    bandage = { { 14530, 52, 222, "", 240 }, { 8545, 46, 160, "", 210 }, { 1251, 1, 66, "", 1 }, { 19066, 45, 313, "a", 225 } },
    food = { { 4599, 35, 61, "" }, { 8076, 45, 120, "c" }, { 117, 1, 4, "" }, { 2683, 25, 36, "" } },
    drink = { { 1645, 35, 100, "" }, { 8079, 45, 200, "c" }, { 159, 1, 25, "" } },
}
local bags, macros, calls, combat, level, cls, firstAid
local function setup()
    Mock.reset()
    bags, macros, calls, combat, level, cls, firstAid = {}, {}, { create = 0, edit = 0, delete = 0 }, false, 20, "PRIEST", nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, { macros = { on = true } }
    _G.InCombatLockdown = function() return combat end
    _G.UnitLevel = function() return level end
    _G.UnitClass = function() return "X", cls end
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and 16 or 0 end,
        GetContainerItemID = function(b, s) return b == 0 and bags[s] and bags[s][1] or nil end,
        GetContainerItemInfo = function(b, s) local e = b == 0 and bags[s]; return e and { itemID = e[1], stackCount = e[2] } or nil end }
    _G.C_Item = { IsUsableItem = function(id) return id ~= 17348 end }
    _G.GetNumMacros = function() local n = 0; for _ in pairs(macros) do n = n + 1 end; return n, 0 end
    _G.GetMacroIndexByName = function(n) return macros[n] and macros[n].i or 0 end
    _G.GetMacroBody = function(i) for _, m in pairs(macros) do if m.i == i then return m.body end end end
    _G.CreateMacro = function(n, icon, body) calls.create = calls.create + 1; local i = 0; for _ in pairs(macros) do i = i + 1 end; macros[n] = { i = i + 1, body = body }; return i + 1 end
    _G.EditMacro = function(i, n, icon, body) calls.edit = calls.edit + 1; for _, m in pairs(macros) do if m.i == i then m.body = body end end end
    _G.DeleteMacro = function(n) calls.delete = calls.delete + 1; macros[n] = nil end
    _G.C_Timer = nil
    _G.CreateFrame = nil
    local ns = Mock.load("Macros")
    ns.MacroData = DATA
    local M = ns.Macros
    M.FirstAid = function() return firstAid end
    M.world = true -- as after the first PLAYER_ENTERING_WORLD (which would also sync at once)
    return M, ns
end
local function carry(list) bags = {}; for i, e in ipairs(list) do bags[i] = type(e) == "table" and e or { e, 1 } end end

function T.test_best_potion_by_level()
    local M = setup()
    carry({ 858, 929, 13446 }) -- req 5, 12, 45 at level 20
    eq(M.Body("mana"), "#showtooltip")
    local seq = M.Pick("heal")
    eq(seq[1], 929, "req 12 first; the req 45 one is excluded"); eq(seq[2], 858); eq(#seq, 2)
end

function T.test_heal_sequence_steps_and_cap()
    local M = setup()
    level = 60
    carry({ 5512, 13446, 3928, 929, 858, 118 })
    eq(M.Body("heal"), "#showtooltip\n/castsequence reset=combat item:5512, item:13446, item:3928, item:929, item:858, item:118")
    M.Settings().potionFirst = true
    eq(M.Pick("heal")[2], 5512, "potionFirst puts the stone second")
    local many = {}
    for i = 1, 9 do many[i] = { id = 1000 + i } end
    eq(#M.Cap(many), 8, "8 steps at most")
end

function T.test_single_step_is_plain_use()
    local M = setup()
    carry({ 929 })
    eq(M.Body("heal"), "#showtooltip\n/use item:929")
end

function T.test_area_locked_and_unusable_excluded()
    local M = setup()
    level = 60; firstAid = 300
    carry({ 19066, 17348 })
    eq(M.Body("bandage"), "#showtooltip", "battleground bandage never chosen")
    eq(M.Body("heal"), "#showtooltip", "a draught the client calls unusable here is out")
end

function T.test_bandage_needs_first_aid_rank()
    local M = setup()
    level = 60; firstAid = 150
    carry({ 14530, 1251 })
    eq(M.Body("bandage"), "#showtooltip\n/use [@player] item:1251", "skill 240 bandage skipped at First Aid 150")
    firstAid = nil
    eq(M.Body("bandage"), "#showtooltip\n/use [@player] item:14530", "rank unknown: kept")
end

function T.test_food_and_drink()
    local M = setup()
    level = 45
    carry({ 4599, 8076, 1645, 8079 })
    eq(M.Body("food"), "#showtooltip\n/use item:8076\n/use item:8079", "conjured first (default)")
    M.Settings().conjuredFirst = false
    eq(M.Body("food"), "#showtooltip\n/use item:4599\n/use item:1645", "toggle re-points at once")
    cls = "ROGUE"
    eq(M.Body("food"), "#showtooltip\n/use item:4599", "no drink line for a rogue")
    eq(M.Body("drink"), "#showtooltip", "no drink macro body for a rogue")
end

function T.test_food_tie_takes_smaller_stack()
    local M = setup()
    level = 30
    carry({ { 2683, 20 }, { 2683, 3 } })
    eq(M.Body("food"), "#showtooltip\n/use item:2683")
end

function T.test_no_write_when_unchanged()
    local M = setup()
    carry({ 929 })
    M.Sync(); M.Sync()
    eq(calls.create, 5, "one macro per kind")
    eq(calls.edit, 0, "same body twice: no EditMacro")
    carry({ 858 })
    M.Sync()
    eq(calls.edit, 1, "TS Heal re-pointed")
end

function T.test_combat_defers()
    local M = setup()
    carry({ 929 })
    combat = true
    M.Dirty()
    eq(calls.create, 0, "nothing in combat")
    combat = false
    M.OnEvent("PLAYER_REGEN_ENABLED")
    eq(calls.create, 5, "one pass after combat")
end

function T.test_nothing_before_world()
    local M = setup()
    M.world = false
    carry({ 929 })
    M.Dirty()
    eq(calls.create, 0)
end

function T.test_full_list_warns_once_then_creates_on_room()
    local M = setup()
    for i = 1, 120 do macros["Other " .. i] = { i = i, body = "" } end
    carry({ 929 })
    M.Sync(); M.Sync()
    eq(calls.create, 0); eq(M.warned.full, 1, "warned once")
    for i = 1, 10 do macros["Other " .. i] = nil end
    M.OnEvent("UPDATE_MACROS")
    eq(calls.create, 5)
end

function T.test_lookup_miss_marks_lost()
    local M = setup()
    _G.GetMacroIndexByName = function() return 0 end
    carry({ 929 })
    M.Sync()
    eq(calls.create, 5)
    M.OnEvent("UPDATE_MACROS")
    eq(calls.create, 5, "a lost macro is not created again this session")
end

function T.test_foreign_macro_untouched_and_delete_only_own()
    local M = setup()
    macros["Heal"] = { i = 50, body = "/cast Heal" }
    carry({ 929 })
    M.Sync()
    eq(macros.Heal.body, "/cast Heal")
    M.SetOn(false)
    eq(calls.delete, 5, "switching off deletes our five"); eq(macros.Heal ~= nil, true)
end

function T.test_off_never_deletes_without_own_switch()
    local M = setup()
    carry({ 929 })
    M.Sync()
    eq(calls.create, 5)
    _G.TorporSimCharDB = { macros = { on = false } } -- an alt that never ticked it: the account macros belong to the main
    M.Sync()
    eq(calls.delete, 0, "a character with the feature off never deletes the account's TS macros")
    M.SetOn(false)
    eq(calls.delete, 5, "the player's own switch-off deletes them")
end

function T.test_off_in_combat_deletes_after_combat()
    local M = setup()
    local reg = {}
    M.frame = { RegisterEvent = function(_, e) reg[e] = true end, UnregisterEvent = function(_, e) reg[e] = nil end }
    carry({ 929 })
    M.Sync()
    combat = true
    M.SetOn(false)
    eq(calls.delete, 0, "nothing in combat")
    eq(reg.PLAYER_REGEN_ENABLED, true, "still listening for the end of combat")
    combat = false
    M.OnEvent("PLAYER_REGEN_ENABLED")
    eq(calls.delete, 5, "deleted after combat")
    eq(reg.PLAYER_REGEN_ENABLED, nil, "then no events at all")
end

function T.test_extra_lines()
    local M = setup()
    carry({ 929 })
    M.Settings().extra = { heal = "/say Drinking up" }
    eq(M.Body("heal"), "#showtooltip\n/use item:929\n/say Drinking up")
    M.Settings().extra = { heal = "/run print(1)" }
    eq(M.Body("heal"), "#showtooltip\n/use item:929", "script commands are dropped")
    M.Settings().extra = { heal = "/say " .. string.rep("x", 300) }
    eq(M.Body("heal"), "#showtooltip\n/use item:929", "over 255 bytes: dropped")
end

-- the checker
function T.test_byte_counter_utf8()
    local M = setup()
    eq(M.Check("/say \195\166\195\184").bytes, 9, "two 2-byte letters")
    assert(M.Check(string.rep("a", 256)).over, "over 255")
end
function T.test_unknown_command_warned_not_error()
    local M = setup()
    local c = M.Check("/cast Heal\n/frobnicate x\nplain text", { cast = true })
    eq(c.lines[1].kind, "ok"); eq(c.lines[2].kind, "warn"); assert(c.lines[2].text:find("frobnicate"), c.lines[2].text)
    eq(c.lines[3].kind, "warn", "a line without / is chat text")
end
function T.test_unknown_condition_flagged()
    local M = setup()
    local c = M.Check("/cast [@mouseover,harm,nodead,flubber] Heal", { cast = true })
    eq(c.lines[1].kind, "warn"); assert(c.lines[1].text:find("flubber"), c.lines[1].text)
end
function T.test_rank_read_from_cast_line()
    local M = setup()
    eq(M.Rank("/cast Heal(Rank 3)"), 3)
    eq(M.Rank("/cast Heal"), nil, "no rank: the best")
end

return T
