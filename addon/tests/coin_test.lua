-- owner 2026-12-09: gold, silver and copper colours on every price. One formatter (Theme.Coin / CoinShort; Market.Coin,
-- Panels.Money and Journal.Money go through it) and no page builds its own "12g 34s" text. Orders.Money stays plain: it is
-- for chat lines and edit boxes.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local DIR = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/../TorporSim/"

function T.test_one_coin_formatter_with_the_coin_colours()
    Mock.reset()
    local ns = Mock.load("Json", "Panels", "Market")
    local Th = ns.Theme
    assert(Th.Coin(554385) == "|cffF0B93855g|r |cffC7C7CF43s|r", Th.Coin(554385)) -- from 10g no copper (owner 2026-12-11)
    assert(Th.Coin(94385) == "|cffF0B9389g|r |cffC7C7CF43s|r |cffC8834B85c|r", "under 10g the copper stays")
    assert(Th.CoinShort(484000) == "|cffF0B93848.4g|r" and Th.CoinShort(1400) == "|cffC7C7CF14s|r" and Th.CoinShort(86) == "|cffC8834B86c|r")
    assert(Th.Coin(0) == "|cffC8834B0c|r" and Th.Coin(-250):find("^%-"))
    for _, f in ipairs({ ns.Market.Coin, ns.Panels.Money }) do assert(f(554385) == Th.Coin(554385), "routed through Theme.Coin") end
    assert(ns.Market.CoinShort(1400) == Th.CoinShort(1400))
end

-- owner 2026-12-11 (F008): from 10g exactly the copper goes (and with it a 0s), under it stays
function T.test_coin_drops_copper_from_10g_exactly()
    Mock.reset()
    local Th = Mock.load("Json", "Panels", "Market").Theme
    local plain = function(c) return (Th.Coin(c):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    assert(plain(99999) == "9g 99s 99c", plain(99999))
    assert(plain(100000) == "10g", plain(100000))
    assert(plain(100005) == "10g", "10g 0s 5c: no copper, no 0s: " .. plain(100005))
    assert(plain(100105) == "10g 1s", plain(100105))
    assert(plain(1234567) == "123g 45s", plain(1234567))
    assert(plain(-100005) == "-10g", plain(-100005))
    local short = function(c) return (Th.CoinShort(c):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
    assert(short(5) == "5c" and short(0) == "0c" and short(99) == "99c", "under 1s the short form is copper, never 0s: " .. short(5))
    assert(short(300) == "3s" and short(150) == "1.5s" and short(1400) == "14s" and short(100000) == "10.0g", short(100000))
    assert(plain(5) == "5c" and plain(105) == "1s 5c" and plain(10005) == "1g 0s 5c", plain(10005)) -- under 10g a 0s between g and c stays
end
-- the money row (F008): label left, value right-aligned, 8 px between; the label gives way, the value never
function T.test_money_row_keeps_8px_between_label_and_value()
    Mock.reset()
    local Th = Mock.load("Json", "Panels", "Market").Theme
    local lw, vw = Th.MoneyRowWidths(200, 60.4)
    assert(vw == 61 and lw == 200 - 61 - 8, lw .. " " .. vw)
    lw, vw = Th.MoneyRowWidths(50, 80)
    assert(vw == 50 and lw == 0, "a value wider than the row takes it all: " .. lw .. " " .. vw)
    assert(Th.MONEY_GAP == 8)
end

-- no money text built by hand outside the formatter (Orders.lua: plain chat text on purpose)
function T.test_no_page_builds_its_own_money_text()
    local bad = {}
    local pats = { '"%%dg', "%%dg %%ds", "GetCoinText", "GetMoneyString", "GetCoinTextureString", '%.%. "g"', '%.%. "s" end' }
    for name in io.popen('ls "' .. DIR .. '"'):lines() do
        if name:match("%.lua$") and name ~= "Orders.lua" and name ~= "Theme.lua" then
            local n = 0
            for line in io.lines(DIR .. name) do
                n = n + 1
                local c = line:gsub("%-%-.*$", "")
                for _, p in ipairs(pats) do if c:find(p) then bad[#bad + 1] = name .. ":" .. n .. ": " .. line end end
            end
        end
    end
    assert(#bad == 0, "money text built by hand:\n" .. table.concat(bad, "\n"))
end

return T
