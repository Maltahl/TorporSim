-- F061: consumable checklist of a kit (counts in the bags) and "Order missing kit" (a draft the player confirms). luajit addon/tests/run.lua
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(counts)
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.print = function() end
    _G.InCombatLockdown = function() return false end
    local ns = Mock.load("Json", "Settings", "Export", "Track", "Import", "Wanted", "UI", "Panels", "Orders", "Tools")
    ns.Panels.GetItem = function(id) return "Item " .. id, nil, 1000 + id end
    _G.C_Item.GetItemCount = function(id) return counts[id] or 0 end
    return ns, ns.Orders, ns.Tools
end

function T.test_kit_check_counts_have_need_short()
    local _, O = setup({ [13511] = 1, [250341] = 1, [13444] = 9 })
    local c = O.KitCheck("healer", "bis") -- 13511 x1, 250341 x2, 13452 x2, 13931 x5, 13444 x5, 20748 x2 (Dec 11-12: elixirs halved)
    assert(c and #c.lines == 6, "one line per kit item")
    local by = {}
    for _, l in ipairs(c.lines) do by[l.id] = l end
    eq(by[13511].have, 1); eq(by[13511].short, 0)
    eq(by[250341].have, 1); eq(by[250341].short, 1)
    eq(by[13444].have, 9); eq(by[13444].short, 0, "more than needed is not negative")
    eq(by[13452].short, 2)
    eq(c.missing, 4, "lines still short"); eq(c.units, 1 + 2 + 5 + 2, "units short")
    assert(not c.complete and by[13511].icon == 1000 + 13511 and by[13511].name == "Item 13511", "icons and names")
    assert(O.KitCheck("nope", "bis") == nil and O.KitCheck("healer", "x") == nil)
end

function T.test_kit_check_complete_when_stocked()
    local counts = {}
    local _, O = setup(counts)
    for _, x in ipairs(O.KITS.tank.budget) do counts[x[1]] = x[2] end
    local c = O.KitCheck("tank", "budget")
    assert(c.complete and c.missing == 0 and c.units == 0)
    eq(O.OrderMissing("tank", "budget"), nil, "nothing to order")
end

function T.test_order_missing_is_a_draft_not_an_order()
    local _, O = setup({ [250341] = 1 })
    local d = O.OrderMissing("healer", "bis")
    assert(d and O.draft == d, "the draft is open for the player")
    local q = {}
    for _, l in ipairs(d.lines) do q[l.id] = l.qty end
    eq(q[250341], 1, "only what is short"); eq(q[13511], 1); assert(#d.lines == 6)
    assert(d.why:find("missing", 1, true), d.why)
    eq(next(_G.TorporSimDB.ordersOut or {}), nil, "nothing queued until Create order")
end

function T.test_kit_rows_show_have_and_missing_toggle()
    local _, O = setup({ [13511] = 1 })
    O.kitPick = true
    local row
    for _, r in ipairs(O.GuildRows("all")) do if r.kit == "healer" then row = r end end
    assert(row and row.right:find("1/6", 1, true), "lines stocked of the BIS kit: " .. tostring(row and row.right))
    local tip = O.KitTip("healer", "bis")
    assert(tip:find("1/1 x Item 13511", 1, true) and tip:find("0/2 x Item 250341", 1, true), tip)
    -- the BIS button drafts the whole kit, or only the missing part when the toggle is on
    O.kitMissing = true
    for _, r in ipairs(O.GuildRows("all")) do if r.kit == "healer" then r.a[2]() end end
    local n = 0; for _ in ipairs(O.draft.lines) do n = n + 1 end
    eq(n, 5, "missing only: the stocked flask is left out")
end

function T.test_missing_only_with_complete_kit_does_not_draft_everything()
    local _, O = setup({})
    _G.C_Item.GetItemCount = function() return 999 end
    local found = 0
    for kit, k in pairs(O.KITS) do for tier in pairs(k) do
        if type(k[tier]) == "table" and O.KitCheck(kit, tier) and O.KitCheck(kit, tier).complete then
            found = found + 1
            O.kitMissing, O.draft = true, nil
            eq(O.OrderKit(kit, tier), nil, "complete kit + missing only: no draft")
            eq(O.draft, nil)
        end
    end end
    assert(found > 0, "a complete kit was exercised")
end

function T.test_counts_readable_in_combat_and_secret_safe()
    local _, O = setup({ [13511] = 1 })
    _G.InCombatLockdown = function() return true end
    eq(O.KitCheck("healer", "bis").lines[1].have, 1, "GetItemCount is readable in combat")
    _G.InCombatLockdown = function() return false end
    _G.C_Item.GetItemCount = function() return "secret" end
    eq(O.KitCheck("healer", "bis").lines[1].have, 0, "an odd value counts as none")
end

function T.test_john_tools_check_and_prepare()
    local ns, O, TL = setup({ [250341] = 1 })
    local r = TL.Call("orders.kit_check", { kit = "healer", tier = "bis" })
    assert(r.ok, tostring(r.err))
    eq(r.r.of, 6); eq(r.r.have, 0, "no line fully stocked"); eq(r.r.units, 16)
    assert(r.r.short:find("250341:1", 1, true) and r.r.short:find("13511:1", 1, true), r.r.short)
    for _, k in ipairs(O.KIT_ORDER) do
        for _, tier in ipairs({ "bis", "budget" }) do
            local res = TL.RunAll({ { name = "orders.kit_check", args = { kit = k, tier = tier } } })
            assert(res[1].r and res[1].r ~= "too big", k .. " " .. tier .. " result within 160 chars")
        end
    end
    eq(TL.Call("orders.kit_check", { kit = "nope" }).ok, false)
    -- the order is only prepared: a button, then a draft; John never creates the order
    local p = TL.Call("orders.kit_missing", { kit = "healer", tier = "bis" })
    assert(p.ok and p.r.prepared, tostring(p.err))
    eq(O.draft, nil, "nothing before the click")
    assert(TL.Click(1)); assert(O.draft and O.draft.kit == "healer", "the click opens the draft")
    eq(next(_G.TorporSimDB.ordersOut or {}), nil, "still not ordered")
    local def
    for _, t in ipairs(TL.List()) do if t.name == "orders.kit_missing" then def = t end end
    eq(def.kind, "prepare")
    _G.InCombatLockdown = function() return true end
    eq(TL.Call("orders.kit_missing", { kit = "healer" }).err, "in combat")
    assert(TL.Call("orders.kit_check", { kit = "healer" }).ok, "reads work in combat")
    _G.InCombatLockdown = function() return false end
end
-- Forever (owner, in game 2026-12-12): an elixir's Intellect / Spirit does not stack with Arcane Intellect / Divine Spirit, so the caster and
-- healer kits take Elixir of the Mongoose, and say why (same kits as site/guild/orders.js)
function T.test_caster_healer_kits_take_mongoose_with_reason()
    local _, O = setup({})
    local INT_SPI = { [9179] = 1, [13447] = 1, [250337] = 1, [3383] = 1, [250328] = 1, [250330] = 1, [250331] = 1, [250332] = 1, [250333] = 1, [250353] = 1, [250354] = 1 }
    for _, k in ipairs({ "caster", "healer" }) do
        for _, t in ipairs({ "bis", "budget" }) do
            local mong = false
            for _, x in ipairs(O.KITS[k][t]) do assert(not INT_SPI[x[1]], k .. " " .. t .. ": " .. x[1]); mong = mong or x[1] == 13452 end
            assert(mong, k .. " " .. t .. " has Mongoose")
        end
        local tip = O.KitTip(k, "bis")
        assert(tip:find("Greater Intellect doesn't stack with Arcane Intellect on Forever", 1, true), tip)
    end
    assert(not O.KitTip("melee", "bis"):find("stack", 1, true), "no reason line on other kits")
end

return T
