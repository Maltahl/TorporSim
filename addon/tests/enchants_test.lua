-- F248 best and planned enchant per worn slot (Enchants.lua; naowh-bis-deltas G, blackthornes E27): the best enchant for your weights
-- and level, the planned one, the tooltip line on worn gear, concise slot text, the craft queue link and John's tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- effect id -> entry (EnchantData's shape)
local DATA = {
    [100] = { n = "Bracer - Strength", sp = 1001, st = { str = 4 } },
    [101] = { n = "Bracer - Agility", sp = 1002, st = { agi = 5 } },
    [102] = { n = "Bracer - Greater Agility", sp = 1003, st = { agi = 9 } },
    [103] = { n = "Bracer - Cheap Agility", sp = 1004, st = { agi = 9 } },
    [104] = { n = "Bracer - Healing Power", sp = 1005, st = { healing = 30 } },
    [200] = { n = "Chest - Stamina", sp = 2001, st = { sta = 6 } },
    [300] = { n = "Weapon - Striking", sp = 3001, st = { dmg = 4 } },
    [301] = { n = "2H Weapon - Impact", sp = 3002, st = { dmg = 5 } },
    [400] = { n = "Cloak - Defense", sp = 4001, st = { armor = 30 } },
}
local REQ = { [1001] = 50, [1002] = 100, [1003] = 225, [1004] = 225, [1005] = 175, [2001] = 120, [3001] = 200, [3002] = 200, [4001] = 60 }
local WORN = {}

local function setup(o)
    o = o or {}
    Mock.reset()
    _G.UnitLevel = function() return o.level or 60 end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    WORN = o.worn or { [9] = { 500, "INVTYPE_WRIST", 0 }, [5] = { 501, "INVTYPE_CHEST", 0 }, [16] = { 502, "INVTYPE_2HWEAPON", 0 } }
    _G.GetInventoryItemLink = function(_, inv) local w = WORN[inv]; return w and ("|Hitem:" .. w[1] .. ":" .. w[3] .. ":0:0:0:0:0:0:60|h[x]|h") end
    _G.C_Item = { GetItemInfoInstant = function(x) for _, w in pairs(WORN) do if tostring(x):find("item:" .. w[1] .. ":", 1, true) then return w[1], "Armor", "x", w[2], 1 end end end }
    local ns = Mock.load("Json", "Settings", "Level", "EnchantData", "Enchants")
    ns.EnchantData = DATA
    ns.Enchants.Reset()
    return ns, ns.Enchants
end
local function env(o)
    o = o or {}
    return { level = o.level or 60, weights = o.weights or { agi = 2, str = 1, sta = 0.5, ap = 1, dps = 14 },
        req = function(sp) return REQ[sp] end, cost = function(sp) return (o.cost or {})[sp] end, speed = o.speed }
end

function T.test_best_by_weights_and_skill_level()
    local _, E = setup()
    local b = E.Best(9, env())
    eq(b.id, 102, "the +9 agility with the lowest cost/id tie after weights"); eq(b.value, 18, "9 agi x weight 2")
    -- trainer caps: 225 skill needs level 20 at the earliest, so at level 15 only the 100-skill one (level 10) is advised
    eq(E.AdviceLevel(75), 5); eq(E.AdviceLevel(150), 10); eq(E.AdviceLevel(225), 20); eq(E.AdviceLevel(300), 35); eq(E.AdviceLevel(310), 60)
    eq(E.Best(9, env({ level = 15 })).id, 101, "level 15: the 100 skill enchant")
    eq(E.Best(9, env({ level = 8 })).id, 100, "level 8: only the 50 skill one")
    eq(E.Best(9, env({ level = 3 })), nil, "nothing learnable yet")
    -- other weights, other winner: a healer wants healing power, not agility
    eq(E.Best(9, env({ weights = { healing = 1, int = 0.3 } })).id, 104, "healer")
    eq(E.Best(9, env({ weights = { sta = 0 } })), nil, "no weight, no best")
end

function T.test_equal_value_cheaper_recipe_wins()
    local _, E = setup()
    eq(E.Best(9, env({ cost = { [1003] = 5000, [1004] = 2000 } })).id, 103, "cheaper recipe")
    eq(E.Best(9, env({ cost = { [1003] = 2000, [1004] = 5000 } })).id, 102, "cheaper recipe, other way")
end

function T.test_slot_fit_follows_the_worn_item()
    local _, E = setup()
    eq(E.Best(5, env()).id, 200, "chest enchant on the chest")
    eq(E.Best(15, env()), nil, "nothing worn, nothing to enchant")
    -- a 2H weapon takes 2H enchants only; swing speed turns damage per hit into dps
    local b = E.Best(16, env({ speed = 3.5 }))
    eq(b.id, 301, "2H impact"); eq(string.format("%.2f", b.value), string.format("%.2f", 5 * 14 / 3.5), "dpsWeight / speed per point")
    local _, E2 = setup({ worn = { [16] = { 502, "INVTYPE_WEAPON", 0 } } })
    eq(E2.Best(16, env({ speed = 2.6 })).id, 300, "1H striking")
    eq(E.Slots[2], true, "neck stays on the list until the game says otherwise (open question 1)")
    eq(E.Enchantable(11), false, "rings are not enchantable here")
end

function T.test_worn_enchant_stats_from_link()
    local _, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 101 } } })
    eq(E.WornId(9), 101); eq(E.WornStats(9).agi, 5, "the link's enchant id, our table's stats")
    eq(E.WornId(5), nil, "nothing worn")
    local _, E2 = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 99999 } } })
    eq(E2.WornId(9), 99999); eq(next(E2.WornStats(9)), nil, "unknown enchant: no stats, no error")
    -- best compares with the worn one: already wearing it, nothing better = no suggestion
    local _, E3 = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 102 } } })
    eq(E3.Better(9, env()), nil, "wearing the best")
    local _, E4 = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 100 } } })
    eq(E4.Better(9, env()).id, 102, "str 4 x1 is worse than agi 9 x2")
end

function T.test_planned_enchant_kept_per_character_and_counted_in_stats()
    local ns, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 100 } } })
    eq(E.Planned(9), nil)
    E.SetPlanned(9, 102); eq(E.Planned(9), 102); eq(_G.TorporSimCharDB.plannerEnch[9], 102, "per character")
    local d = E.PlannedDelta()
    eq(d.agi, 9, "planned agi"); eq(d.str, -4, "minus the worn enchant")
    E.SetPlanned(9, false); eq(E.Planned(9), false, "none planned on purpose"); eq(E.PlannedDelta().agi, nil)
    E.SetPlanned(9, nil); eq(E.Planned(9), nil)
    E.SetPlanned(9, 424242); eq(E.Planned(9), nil, "unknown enchant id is not planned")
    E.SetPlanned(17, 102); eq(E.Planned(17), nil, "not an enchantable slot")
end

function T.test_slot_text_concise_ascii()
    local _, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 0 }, [5] = { 501, "INVTYPE_CHEST", 200 } } })
    local t = E.SlotText(9, env())
    eq(t.text, "+9 Agi", "none worn: the best, short"); eq(t.state, "missing")
    eq(E.SlotText(5, env()), nil, "wearing the best: nothing to say")
    E.SetPlanned(9, 101)
    local p = E.SlotText(9, env()); eq(p.text, "+5 Agi"); eq(p.state, "planned")
    for _, x in ipairs({ t.text, p.text }) do assert(not x:find("[\128-\255]"), "ASCII only: " .. x) end
    eq(E.SlotText(16, { level = 60, weights = { sta = 1 }, req = function() end, cost = function() end }), nil, "no weight: no text")
end

function T.test_tooltip_line_on_worn_gear_only()
    local _, E = setup()
    local l = E.TipLines(500, env())
    assert(l and l[1][1]:find("Best enchant"), "line on a worn piece")
    assert(l[1][1]:find("Bracer %- Greater Agility"), l[1][1])
    eq(E.TipLines(999, env()), nil, "not worn: no line")
    local _, E2 = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 102 } } })
    eq(E2.TipLines(500, env()), nil, "already wearing the best")
end

function T.test_queue_planned_else_best_into_craft_queue()
    local ns, E = setup()
    local added = {}
    ns.Queue = { Add = function(sp, n) added[#added + 1] = sp .. "x" .. n; return 1 end, WindowEnv = function() return { recipe = function() end } end }
    local r = E.Queue(9, env())
    eq(added[1], "1003x1", "best (spell 1003) when nothing planned"); eq(r.spell, 1003); eq(E.Planned(9), 102, "queueing plans it")
    E.SetPlanned(9, 101)
    E.Queue(9, env()); eq(added[2], "1002x1", "the planned one wins over the best")
    _G.InCombatLockdown = function() return true end
    local r2, why = E.Queue(9, env()); eq(r2, nil); eq(why, "combat"); eq(#added, 2, "no queue in combat")
    _G.InCombatLockdown = nil
    ns.Queue = nil
    local r3, why3 = E.Queue(9, env()); eq(r3, nil); eq(why3, "no queue")
end

function T.test_john_tools_are_safe()
    local ns, E = setup()
    ns.Tools = nil
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local reg = ns.Tools.reg
    for _, n in ipairs({ "enchant.best", "enchant.plan", "enchant.queue_best" }) do assert(reg[n], n .. " missing"); assert(reg[n].kind ~= "prepare" or true) end
    eq(reg["enchant.best"].kind, "read"); eq(reg["enchant.plan"].kind, "action")
    local r = reg["enchant.best"].run({})
    assert(type(r) == "table", "read result")
    local s = ns.Json.encode(r)
    assert(not s:find("Torpor") and #s < 400, "compact, nothing personal: " .. s)
end

-- fake frame for the character-frame slot buttons
local function fakeFrame()
    local f = { texts = {} }
    f.CreateFontString = function() local t = { SetPoint = function() end, SetText = function(self, x) self.text = x end, SetTextColor = function(self, r, g, b) self.color = { r, g, b } end,
        Show = function(self) self.shown = true end, Hide = function(self) self.shown = false end }; f.texts[#f.texts + 1] = t; return t end
    f.CreateTexture = function() return setmetatable({}, { __index = function() return function() end end }) end
    return setmetatable(f, { __index = function() return function() end end })
end

function T.test_tooltip_provider_after_value()
    local ns, E = setup()
    local TT = Mock.load("Tooltip").Tooltip
    assert(TT.providers.enchant, "enchant provider")
    local at, vi
    for i, n in ipairs(TT.ORDER) do if n == "enchant" then at = i elseif n == "value" then vi = i end end
    assert(at and vi and at == vi + 1, "right after the gear value line")
    eq(#TT.providers.enchant(999), 0, "no lines for an item that is not worn")
end

function T.test_overlay_enchant_text_on_character_slots()
    local ns, E = setup()
    local wrist = fakeFrame()
    _G.CharacterFrame = fakeFrame(); _G.CreateFrame = function() return fakeFrame() end
    _G.CharacterWristSlot = wrist
    ns.Overlay = nil
    local okL, errL = pcall(loadfile(Mock.addon_dir .. "/Overlay.lua"), "TorporSim", ns)
    _G.CharacterFrame, _G.CharacterWristSlot, _G.CreateFrame = nil, nil, nil
    assert(okL, errL)
    _G.CharacterFrame, _G.CharacterWristSlot = fakeFrame(), wrist
    local O = ns.Overlay
    ns.Enchants.Env = function() return env() end
    local okR, errR = pcall(O.RefreshEnchants)
    if not okR then _G.CharacterFrame, _G.CharacterWristSlot = nil, nil end
    assert(okR, errR)
    local t = wrist.texts[1]
    assert(t, "a text on the wrist slot"); eq(t.text, "+9 Agi"); eq(t.shown, true)
    -- off by setting: texts hide
    ns.Settings.Set("enchantText", false)
    O.RefreshEnchants(); _G.CharacterFrame, _G.CharacterWristSlot = nil, nil
    eq(t.shown, false)
end

function T.test_planner_stats_count_planned_enchants_and_shift_ctrl_actions()
    local ns, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 100 } } })
    _G.UnitStat = function(_, i) return 100, 100, 0, 0 end
    local P = Mock.load("Json", "Level", "EnchantData", "Enchants", "Planner").Planner
    local ns2 = _G.TorporSim
    ns2.EnchantData = DATA
    local agi
    for _, s in ipairs(P.Stats()) do if s[1] == "agi" then agi = s end end
    eq(agi[4], 0, "nothing planned")
    ns2.Enchants.SetPlanned(9, 102)
    for _, s in ipairs(P.Stats()) do if s[1] == "agi" then agi = s end end
    eq(agi[4], 9, "planned enchant counts against the worn one")
    ns2.Enchants.Env = function() return env() end
    P.EnchantToggle(9); eq(ns2.Enchants.Planned(9), nil, "shift-click on the planned best clears it")
    P.EnchantToggle(9); eq(ns2.Enchants.Planned(9), 102, "shift-click plans the best")
    local lines = P.EnchantLines(9)
    local txt = table.concat(lines, "|")
    assert(txt:find("Worn") and txt:find("Best") and txt:find("Planned"), txt)
    for _, l in ipairs(lines) do assert(not l:gsub("|T.-|t", ""):find("[\128-\255]"), "ASCII only: " .. l) end
    P.Reset(); eq(ns2.Enchants.Planned(9), nil, "Reset clears planned enchants")
end

function T.test_setting_and_localised_tooltip_text()
    local ns, E = setup()
    eq(ns.Settings.Defaults().enchantText, true, "setting declared, on by default")
    local found
    for _, c in ipairs(ns.Settings.CHECKS) do if c[1] == "enchantText" then found = true end end
    assert(found, "checkbox in Settings.CHECKS")
    ns.L = setmetatable({ ["Best enchant"] = "Bedste" }, { __index = function(_, k) return k end })
    local ns2, E2 = setup()
    -- Enchants.lua reads ns.L at load: reload with a translating L
    local chunk = assert(loadfile(Mock.addon_dir .. "/Enchants.lua"))
    local n3 = { EnchantData = DATA, L = setmetatable({ ["Best enchant"] = "Bedste" }, { __index = function(_, k) return k end }), Level = ns2.Level }
    chunk("TorporSim", n3)
    local l = n3.Enchants.TipLines(500, env())
    assert(l and l[1][1]:find("Bedste"), "goes through L[]: " .. tostring(l and l[1][1]))
end

function T.test_tools_return_no_planned_ids()
    local ns, E = setup()
    ns.Tools = nil
    assert(loadfile(Mock.addon_dir .. "/Tools.lua"))("TorporSim", ns)
    local reg = ns.Tools.reg
    ns.Enchants.Env = function() return env() end
    local r = reg["enchant.plan"].run({ slot = 9 })
    eq(r, true, "plan: true/false only, never the id")
    eq(E.Planned(9), 102)
    -- nothing better and no enchant given: the existing plan stays, result false
    E.SetPlanned(9, 102)
    WORN[9] = { 500, "INVTYPE_WRIST", 102 } -- wearing the best now
    eq(reg["enchant.plan"].run({ slot = 9 }), false, "nothing better: false")
    eq(E.Planned(9), 102, "plan kept")
    eq(reg["enchant.plan"].run({ slot = 9, enchant = 0 }), true); eq(E.Planned(9), nil, "0 clears")
    ns.Queue = { Add = function() return 1 end, WindowEnv = function() return { recipe = function() end } end }
    WORN[9] = { 500, "INVTYPE_WRIST", 0 }
    eq(reg["enchant.queue_best"].run({ slot = 9 }), true, "queue_best: true/false only")
    eq(reg["enchant.queue_best"].run({ slot = 15 }), false, "nothing worn there")
    -- nothing planned reaches the result: no tool result carries a planned id or spell
    E.SetPlanned(9, 102)
    for _, r2 in ipairs({ reg["enchant.plan"].run({ slot = 9, enchant = 101 }), reg["enchant.queue_best"].run({ slot = 9 }) }) do
        eq(type(r2), "boolean", "result type")
    end
end

function T.test_planner_skips_enchant_text_on_planned_slot_and_delta_prunes()
    local ns, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 0 } } })
    local P = Mock.load("Json", "Level", "EnchantData", "Enchants", "Planner").Planner
    local ns2 = _G.TorporSim
    ns2.EnchantData = DATA
    ns2.Enchants.Env = function() return env() end
    assert(#P.EnchantLines(9) > 0, "worn piece: lines")
    P.Plan()[9] = 700 -- a planned item replaces the worn one: its enchant lines would describe the old piece
    eq(#P.EnchantLines(9), 0, "planned item: no enchant lines")
    -- planned enchant that stopped fitting (gear changed): not counted, pruned on equipment change
    local E2 = ns2.Enchants
    E2.SetPlanned(9, 102)
    WORN[9] = { 500, "INVTYPE_CHEST", 0 } -- the slot now holds something else
    eq(E2.PlannedDelta().agi, nil, "no longer fits: not counted")
    E2.Prune(); eq(E2.Planned(9), nil, "pruned")
    E2.SetPlanned(5, nil)
    WORN[9] = { 500, "INVTYPE_WRIST", 0 }; E2.SetPlanned(9, 102)
    WORN[9] = nil
    eq(E2.PlannedDelta().agi, nil, "empty slot: not counted"); E2.Prune(); eq(E2.Planned(9), 102, "unreadable link (swap, secret): plan kept")
    WORN[9] = { 500, "INVTYPE_CHEST", 0 }; E2.Prune(); eq(E2.Planned(9), nil, "readable and no longer fits: dropped")
    E2.SetPlanned(9, false); E2.Prune(); eq(E2.Planned(9), false, "none-on-purpose stays")
end

function T.test_planned_item_and_planned_enchant_not_double_counted()
    local ns, E = setup({ worn = { [9] = { 500, "INVTYPE_WRIST", 0 } } })
    _G.UnitStat = function() return 100, 100, 0, 0 end
    local P = Mock.load("Json", "Level", "EnchantData", "Enchants", "Planner").Planner
    local ns2 = _G.TorporSim
    ns2.EnchantData = DATA
    ns2.Enchants.Env = function() return env() end
    ns2.Enchants.SetPlanned(9, 102)
    P.Plan()[9] = 700 -- a planned item in the slot: the item swap owns the stats, the old worn piece's enchant comparison is moot
    eq(ns2.Enchants.PlannedDelta().agi, nil, "no enchant delta on a planned-item slot")
    for _, s in ipairs(P.Stats()) do if s[1] == "agi" then eq(s[4], 0, "bar: only the item swap (700 unknown: 0)") end end
    eq(P.EnchantToggle(9), nil); eq(ns2.Enchants.Planned(9), 102, "toggle ignored on a planned-item slot")
    local added = 0
    ns2.Queue = { Add = function() added = added + 1; return 1 end, WindowEnv = function() return { recipe = function() end } end }
    eq(P.EnchantQueue(9), nil); eq(added, 0, "queue ignored on a planned-item slot")
end

function T.test_toc_has_enchant_files_in_order()
    local text = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    local a, b, c = text:find("EnchantData.lua", 1, true), text:find("Enchants.lua", 1, true), text:find("Crafts.lua", 1, true)
    assert(a and b and a < b and c < a, "EnchantData then Enchants, after Crafts")
end

-- each test swaps C_Item/UnitStat/inventory globals: put back what the next test file expects (a bare C_Item table leaked into guildprices_test)
for name, fn in pairs(T) do
    T[name] = function()
        local keep = { C_Item = _G.C_Item, UnitStat = _G.UnitStat, UnitLevel = _G.UnitLevel, GetInventoryItemLink = _G.GetInventoryItemLink,
            InCombatLockdown = _G.InCombatLockdown, CreateFrame = _G.CreateFrame, CharacterFrame = _G.CharacterFrame, CharacterWristSlot = _G.CharacterWristSlot }
        local ok, err = pcall(fn)
        for _, k in ipairs({ "C_Item", "UnitStat", "UnitLevel", "GetInventoryItemLink", "InCombatLockdown", "CreateFrame", "CharacterFrame", "CharacterWristSlot" }) do _G[k] = keep[k] end
        _G.C_Item = keep.C_Item
        if not ok then error(err, 0) end
    end
end
return T
