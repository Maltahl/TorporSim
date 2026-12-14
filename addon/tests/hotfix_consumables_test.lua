-- 4.21 P5.2: the Dec 11-12 consumables hotfix (master prompt PHASE 5.2). 30-minute stat elixirs became 1-hour, so the
-- raid kits' elixir counts halve (3 -> 2) in both O.KITS and the site's orders.js KITS; the Craftsman's Writs are now
-- 175 rep / 1g, 225 rep / 2.5g (Lv20) and 300 rep / 6g (Lv35), one time each.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "Orders", "Favor")
    return ns, ns.Orders, ns.Favor
end

local function elixirRows(kit)
    local out = {}
    for _, tier in ipairs({ "bis", "budget" }) do
        for _, l in ipairs(kit[tier] or {}) do if nsOrders.ELIXIRS[l[1]] then out[#out + 1] = l end end
    end
    return out
end

function T.test_kit_elixir_counts_are_halved_for_the_one_hour_elixirs()
    local _, O = setup()
    nsOrders = O
    eq(O.ElixirQty(3), 2, "3 -> 2")
    eq(O.ElixirQty(5), 3, "5 -> 3")
    eq(O.ElixirQty(1), 1, "1 stays 1")
    eq(O.ELIXIRS[13452], true); eq(O.ELIXIRS[250334], true)
    for _, key in ipairs(O.KIT_ORDER) do
        local kit = O.KITS[key]
        local rows = elixirRows(kit)
        assert(#rows > 0, key .. " has an elixir line to halve")
        for _, l in ipairs(rows) do eq(l[2], O.ElixirQty(3), key .. " elixir " .. l[1]) end
    end
end

function T.test_site_kits_match_the_addon_kits()
    local _, O = setup()
    nsOrders = O
    local f = io.open((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../../site/guild/orders.js")
    assert(f, "site/guild/orders.js")
    local src = f:read("*a") f:close()
    for _, key in ipairs(O.KIT_ORDER) do
        for _, tier in ipairs({ "bis", "budget" }) do
            for _, l in ipairs(O.KITS[key][tier] or {}) do
                local pat = "%[" .. l[1] .. ", " .. l[2] .. "%]"
                assert(src:find(pat, 1, true) or src:find("[" .. l[1] .. ", " .. l[2] .. "]", 1, true),
                    "site kit " .. key .. "." .. tier .. " missing [" .. l[1] .. ", " .. l[2] .. "]")
            end
        end
    end
end

function T.test_writ_tiers_are_the_dec_11_12_values()
    local _, _, F = setup()
    eq(#F.WRIT_TIERS, 3)
    eq(F.WRIT_TIERS[1][2], 175); eq(F.WRIT_TIERS[1][3], 1)
    eq(F.WRIT_TIERS[2][2], 225); eq(F.WRIT_TIERS[2][3], 2.5); eq(F.WRIT_LEVELS[F.WRIT_TIERS[2][1]], 20)
    eq(F.WRIT_TIERS[3][2], 300); eq(F.WRIT_TIERS[3][3], 6); eq(F.WRIT_LEVELS[F.WRIT_TIERS[3][1]], 35)
    eq(F.WritGold(F.WRIT_TIERS[1]), "1g")
    eq(F.WritGold(F.WRIT_TIERS[2]), "2.5g")
    eq(F.WritGold(F.WRIT_TIERS[3]), "6g")
end

return T