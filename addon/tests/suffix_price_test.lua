-- F390 random-suffix prices: "id:suffix" keys in PriceHistory, a scan that prices every suffix on its own, the own price per
-- suffix, and a suffix with no price of its own never posting from the base item's price (display only, marked).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = 1765000000

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return false end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.GetItemInfo = function() return nil end
    _G.C_AuctionHouse = nil
    _G.TorporSimDB = {}
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "AH", "PriceHistory", "Market", "PriceRule", "MarketStats", "Tools")
    _G.CreateFrame = cf
    return ns
end
-- rows {id, count, buyout, suffix}; the link carries the suffix in its 7th field (empty fields as the client writes them)
local function replicate(rows)
    local asked
    _G.C_AuctionHouse = {
        ReplicateItems = function() asked = true end,
        GetNumReplicateItems = function() return asked and #rows or 0 end,
        GetReplicateItemInfo = function(i) local r = rows[i + 1]; return "Item", 1, r[2], 1, true, 1, nil, 1, 1, r[3], 0, false, nil, "x", "x", 0, r[1], true end,
        GetReplicateItemLink = function(i) local r = rows[i + 1]; return "|cff1eff00|Hitem:" .. r[1] .. "::::::" .. (r[4] or "") .. ":::60|h[x]|h|r" end,
    }
end
local function scan(ns, rows)
    replicate(rows)
    ns.AH.OnEvent("AUCTION_HOUSE_SHOW"); ns.AH.Command(""); ns.AH.OnEvent("REPLICATE_ITEM_LIST_UPDATE")
    local n = 0
    while ns.AH.Running() and n < 100 do ns.AH.Step(); n = n + 1 end
end

function T.test_key_and_link_parser()
    local ns = setup()
    local P = ns.PriceHistory
    eq(P.Key(7, 0), 7, "no suffix: the plain id"); eq(P.Key(7), 7); eq(P.Key("7", "-12"), "7:-12"); eq(P.Key(7, 15), "7:15")
    local id, sfx = P.SplitKey("7:-12"); eq(id, 7); eq(sfx, -12)
    id, sfx = P.SplitKey(7); eq(id, 7); eq(sfx, 0)
    id = P.SplitKey("junk"); eq(id, nil)
    eq(P.SuffixOfLink("|cff1eff00|Hitem:7::::::-12:::60|h[x]|h|r"), -12, "empty fields do not shift the suffix")
    eq(P.SuffixOfLink("|Hitem:7:0:0:0:0:0:15:0:60|h[x]|h"), 15)
    eq(P.SuffixOfLink("|Hitem:7::::::::60|h[x]|h"), 0, "none")
    eq(P.SuffixOfLink(nil), 0); eq(P.SuffixOfLink("garbage"), 0)
    eq(P.KeyOfLink("|Hitem:7::::::-12:::60|h[x]|h"), "7:-12")
end

function T.test_history_keeps_suffix_keys_apart()
    local ns = setup()
    local P, A = ns.PriceHistory, ns.AH
    local st = A.Store("Alliance")
    P.Record(st, { [7] = { min = 100, median = 110, qty = 5, mv = 105 }, ["7:-12"] = { min = 900, median = 950, qty = 1, mv = 900 } }, NOW)
    eq(P.Last(7, "Alliance").min, 100, "base"); eq(P.Last("7:-12", "Alliance").min, 900, "suffix"); eq(P.Last("7:-13", "Alliance"), nil)
    local r = P.Range("7:-12", "Alliance"); eq(#r, 1); eq(r[1].min, 900)
    eq(P.Stats("7:-12", "Alliance", nil, NOW).last.min, 900)
    local ks = P.Suffixes(7, "Alliance"); eq(#ks, 1, "listed under the base item"); eq(ks[1].suffix, -12); eq(ks[1].key, "7:-12"); eq(ks[1].min, 900)
end

function T.test_scan_prices_each_suffix()
    local ns = setup()
    -- base 7 listed at 100 (no suffix), 500 of "-12", 300 of "-12" and 800 of "15"
    scan(ns, { { 7, 1, 100, "" }, { 7, 1, 500, "-12" }, { 7, 1, 300, "-12" }, { 7, 1, 800, "15" } })
    local st = ns.AH.Latest("Alliance")
    eq(st.items[7].min, 100, "the base row keeps meaning every listing of the item")
    assert(st.sfx and st.sfx["7:-12"] and st.sfx["7:15"], "suffix table")
    eq(st.sfx["7:-12"].min, 300); eq(st.sfx["7:-12"].qty, 2); eq(st.sfx["7:15"].min, 800)
    eq(st.sfx[7], nil, "plain listings are not a suffix")
    eq(ns.PriceHistory.Last("7:-12", "Alliance").min, 300, "history under the suffix key")
    eq(ns.PriceHistory.Last("7:15", "Alliance").min, 800)
    eq(#ns.PriceHistory.Suffixes(7, "Alliance"), 2)
end

-- review w16 r1: a secret item link (string ops on it raise) reads as "no suffix"; the scan still finishes with the plain prices
function T.test_secret_replicate_link_does_not_break_the_scan()
    local ns = setup()
    local SECRET = "secret-link"
    _G.issecretvalue = function(v) return v == SECRET end
    local real = ns.PriceHistory.SuffixOfLink
    ns.PriceHistory.SuffixOfLink = function(l) if _G.issecretvalue(l) then error("string op on a secret value") end return real(l) end
    replicate({ { 7, 1, 100, "" } })
    _G.C_AuctionHouse.GetReplicateItemLink = function() return SECRET end
    ns.AH.OnEvent("AUCTION_HOUSE_SHOW"); ns.AH.Command(""); ns.AH.OnEvent("REPLICATE_ITEM_LIST_UPDATE")
    local n = 0
    while ns.AH.Running() and n < 100 do ns.AH.Step(); n = n + 1 end
    _G.issecretvalue = nil
    eq(ns.AH.Latest("Alliance").items[7].min, 100, "plain price saved")
end

function T.test_my_price_per_suffix()
    local ns = setup()
    local R = ns.PriceRule
    R.SetMy(7, 111); R.SetMy("7:-12", 555)
    eq(R.My(7), 111); eq(R.My("7:-12"), 555); eq(R.My("7:15"), nil, "no fallback to the base")
    R.SetMy("7:-12", nil); eq(R.My("7:-12"), nil); eq(R.My(7), 111)
end

function T.test_suffix_never_posts_from_the_base_price()
    local ns = setup()
    local R = ns.PriceRule
    scan(ns, { { 7, 1, 100, "" }, { 7, 1, 500, "-12" } })
    local p, s = R.Suggest("7:-12", "Alliance")
    eq(p, 500, "its own price (avg of its own scan), not the base 100"); assert(not s.fromBase)
    eq(R.CanPost("7:-12", "Alliance"), true)
    -- a suffix nobody listed: the base price shows (marked) but is not a posting price
    p, s = R.Suggest("7:15", "Alliance")
    eq(p, nil, "no posting price"); eq(s.fromBase, true, "marked"); assert(s.basePrice and s.basePrice > 0, "base shown")
    eq(R.CanPost("7:15", "Alliance"), false)
    assert(R.Reason(s):find("base", 1, true), R.Reason(s))
    -- an own price per suffix lets it post
    R.SetMy("7:15", 777)
    p, s = R.Suggest("7:15", "Alliance"); eq(p, 777); eq(s.why, "my"); eq(R.CanPost("7:15", "Alliance"), true)
    -- the plain item is as before
    p = R.Suggest(7, "Alliance"); assert(p, "base item still prices")
end

function T.test_john_tools()
    local ns = setup()
    scan(ns, { { 7, 1, 100, "" }, { 7, 1, 500, "-12" } })
    local TL = ns.Tools
    assert(TL.reg["price.suffixes"] and TL.reg["price.set_my"], "registered")
    eq(TL.reg["price.suffixes"].kind, "read"); eq(TL.reg["price.set_my"].kind, "action")
    local r = TL.reg["price.suffixes"].run({ item = 7 })
    eq(#r, 1); eq(r[1].suffix, -12); eq(r[1].min, 500)
    eq(TL.reg["price.set_my"].run({ item = 7, suffix = -12, copper = 650 }), true)
    eq(ns.PriceRule.My("7:-12"), 650)
end

function T.test_marketstats_lists_suffix_rows_cheapest_first()
    local ns = setup()
    scan(ns, { { 7, 1, 900, "15" }, { 7, 1, 500, "-12" }, { 8, 1, 50, "" } })
    ns.PriceRule.SetMy("7:15", 1000)
    local rows = ns.MarketStats.SuffixRows(7, "Alliance")
    eq(#rows, 2); eq(rows[1].suffix, -12); eq(rows[2].suffix, 15); eq(rows[2].my, 1000); eq(rows[1].my, nil)
    eq(#ns.MarketStats.SuffixRows(8, "Alliance"), 0, "a plain item has none")
end

function T.test_suggest_bad_id_returns_nil_not_overflow()
    local ns = setup()
    local R = ns.PriceRule
    for _, bad in ipairs({ "abc", "", "1:x" }) do
        local p, s = R.Suggest(bad, "Alliance")
        eq(p, nil, "Suggest(" .. bad .. ")"); assert(type(s) == "table" and s.days, "shape"); eq(R.CanPost(bad, "Alliance"), false)
        assert(type(R.Reason(s)) == "string", "Reason")
    end
    local p, s = R.Suggest(nil, "Alliance")
    eq(p, nil, "Suggest(nil)"); assert(type(s) == "table" and s.days, "shape")
    eq(R.CanPost(nil, "Alliance"), false); assert(type(R.Reason(s)) == "string", "Reason")
end

return T
