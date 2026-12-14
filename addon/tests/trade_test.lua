-- F064 Trade.lua: TradeHelper. Valuation of both sides from the AH price (vendor price as fallback), the underpay and stranger-gold
-- guards, the Accept lock (our cover; AcceptTrade stays the player's click), Load Guild Deal from an loaded order, the local trade
-- ledger rows, John tools. Secret values in the trade reads are skipped.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local CF0 = _G.CreateFrame -- setup() clears it for the module under test; test_zz_restore puts it back
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock, mine, theirs, pmoney, tmoney, partner, friends, roster
local PRICE = { [2589] = 100, [14047] = 5000, [13444] = 40000 } -- linen cloth, runecloth, major mana potion
local function link(id) return "|cffffffff|Hitem:" .. id .. "::::::::60:::::|h[Item " .. id .. "]|h|r" end
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimCharDB = {}
    _G.TorporSimDB = { settings = o.settings or {}, chars = {} }
    clock, mine, theirs, pmoney, tmoney, partner, friends, roster = 1000, {}, {}, 0, 0, o.partner or "Stranger", {}, {}
    _G.GetTime = function() return clock end
    _G.time = function() return clock end
    _G.InCombatLockdown = function() return false end
    _G.UnitName = function(u) if u == "NPC" then return partner end return "Me" end
    _G.GetTradePlayerItemLink = function(i) return mine[i] and link(mine[i][1]) or nil end
    _G.GetTradeTargetItemLink = function(i) return theirs[i] and link(theirs[i][1]) or nil end
    _G.GetTradePlayerItemInfo = function(i) return nil, nil, mine[i] and mine[i][2] or 0 end
    _G.GetTradeTargetItemInfo = function(i) return nil, nil, theirs[i] and theirs[i][2] or 0 end
    _G.GetPlayerTradeMoney = function() return pmoney end
    _G.GetTargetTradeMoney = function() return tmoney end
    _G.C_FriendList = { GetNumFriends = function() return #friends end, GetFriendInfoByIndex = function(i) return { name = friends[i] } end }
    _G.GetNumGuildMembers = function() return #roster end
    _G.GetGuildRosterInfo = function(i) return roster[i] end
    local ns = Mock.load("Json", "Settings", "Tools", "Ledger", "Trade")
    ns.Market = { Price = function(id) return PRICE[id] end }
    return ns.Trade, ns
end

function T.test_valuation_prices_both_sides()
    local X = setup()
    mine = { { 14047, 10 } }; theirs = { { 13444, 1 } }; pmoney = 0; tmoney = 1000
    local v = X.Judge(X.Read())
    eq(v.give.value, 50000); eq(v.get.value, 41000)
    eq(v.give.unpriced, 0)
    X = setup()
    mine = { { 99999, 3 } }
    v = X.Judge(X.Read())
    eq(v.give.unpriced, 1); eq(v.give.value, 0)
end

function T.test_secret_reads_are_skipped()
    local X, ns = setup()
    local s = {}
    _G.issecretvalue = function(v) return v == s end
    _G.GetPlayerTradeMoney = function() return s end
    ns.IsSecret = function(v) return v == s end
    mine = { { 14047, 1 } }
    local snap = X.Read()
    eq(snap.giveMoney, 0)
    _G.issecretvalue = nil
end

function T.test_underpay_guard_locks()
    local X = setup()
    friends = { "Stranger" } -- a known partner: only the price check is in play
    mine = { { 14047, 10 } }; tmoney = 20000 -- 5g for 5g? value 50000 vs 20000
    local v = X.Judge(X.Read())
    assert(v.lock, "underpay locks")
    eq(v.flags[1].kind, "underpay")
    tmoney = 50000
    v = X.Judge(X.Read())
    eq(v.lock, false)
    tmoney = 41000 -- 82%: inside the 80% margin
    eq(X.Judge(X.Read()).lock, false)
end

function T.test_no_underpay_when_my_price_unknown()
    local X = setup()
    mine = { { 99999, 1 } }; tmoney = 0
    eq(X.Judge(X.Read()).lock, false, "no price, no verdict")
end

function T.test_stranger_gold_locks_but_friend_and_guild_do_not()
    local X = setup()
    theirs = {}; mine = { { 14047, 1 } }; tmoney = 10000
    local v = X.Judge(X.Read())
    assert(v.lock)
    local kinds = {}
    for _, f in ipairs(v.flags) do kinds[f.kind] = true end
    assert(kinds.stranger, "stranger gold flagged")
    friends = { "Stranger" }
    eq(X.Judge(X.Read()).lock, false, "friend")
    friends = {}; roster = { "Stranger-Realm" }
    eq(X.Judge(X.Read()).lock, false, "guild member")
    roster = {}
    _G.TorporSimDB.mail = { trust = { stranger = true } }
    eq(X.Judge(X.Read()).lock, false, "trusted")
end

function T.test_own_character_never_locks()
    local X = setup({ partner = "Altchar" })
    _G.TorporSimDB.chars = { ["Altchar-Realm"] = { name = "Altchar" } }
    mine = { { 14047, 10 } }; tmoney = 1
    eq(X.Judge(X.Read()).lock, false)
end

function T.test_accept_lock_needs_two_clicks_and_relocks_on_change()
    local X = setup()
    mine = { { 14047, 10 } }; tmoney = 0
    X.Refresh()
    assert(X.Locked())
    eq(X.Unlock(), "armed")
    assert(X.Locked())
    clock = clock + 2
    eq(X.Unlock(), true)
    assert(not X.Locked())
    X.OnEvent("TRADE_MONEY_CHANGED") -- the other side changed the offer: the check runs again
    assert(X.Locked(), "a change re-locks")
    eq(X.Unlock(), "armed")
    clock = clock + 6 -- armed for 5 s only
    eq(X.Unlock(), "armed")
    assert(X.Locked())
end

function T.test_lock_off_by_setting_and_never_calls_accept()
    local X = setup({ settings = { tradeGuard = false } })
    _G.AcceptTrade = function() error("AcceptTrade is the player's click") end
    mine = { { 14047, 10 } }; tmoney = 0
    X.Refresh()
    assert(not X.Locked())
    X = setup()
    _G.AcceptTrade = function() error("AcceptTrade is the player's click") end
    X.Refresh(); X.Unlock(); clock = clock + 1; X.Unlock()
end

function T.test_load_guild_deal_from_order()
    local X = setup({ partner = "Crafty" })
    _G.TorporSimCharDB.orders = { ["7"] = { orderId = 7, recipient = "Me", lines = { { itemId = 13444, qty = 5, maxCopperEach = 45000, paidQty = 2 } },
        claims = { { from = "Crafty", itemId = 13444, qty = 4, copperEach = 40000 } } } }
    local d = X.LoadDeal("Crafty")
    assert(d, "deal found")
    eq(d.get[13444], 3, "limited by what is left on the line")
    eq(d.maxPay, 3 * 45000)
    eq(X.LoadDeal("Nobody"), nil)
    X.LoadDeal("Crafty")
    friends = { "Crafty" }
    theirs = { { 13444, 3 } }; pmoney = 120000
    local v = X.Judge(X.Read())
    eq(v.lock, false)
    pmoney = 200000 -- more than the order's cap
    v = X.Judge(X.Read())
    assert(v.lock); eq(v.flags[#v.flags].kind, "deal")
    pmoney = 120000; theirs = { { 13444, 3 }, { 14047, 1 } } -- an item that is not on the order
    assert(X.Judge(X.Read()).lock)
end

function T.test_deal_is_for_its_partner_only()
    local X = setup({ partner = "Crafty" })
    _G.TorporSimCharDB.orders = { ["7"] = { orderId = 7, recipient = "Me", lines = { { itemId = 13444, qty = 1, maxCopperEach = 45000 } },
        claims = { { from = "Crafty", itemId = 13444, qty = 1, copperEach = 40000 } } } }
    X.LoadDeal("Crafty")
    partner = "Someone"
    friends = { "Someone" }
    theirs = { { 13444, 1 } }; pmoney = 100
    eq(X.Judge(X.Read()).lock, false, "the loaded deal is not applied to a different partner")
end

function T.test_ledger_trade_row_on_complete()
    local X = setup()
    mine = { { 14047, 10 } }; tmoney = 50000
    X.Refresh()
    X.OnEvent("TRADE_ACCEPT_UPDATE", 1, 1)
    mine, tmoney = {}, 0 -- the window empties as it closes
    X.OnEvent("UI_INFO_MESSAGE", 0, _G.ERR_TRADE_COMPLETE or "Trade complete.")
    local rows = X.Rows()
    eq(#rows, 1)
    eq(rows[1].gm, 0); eq(rows[1].tm, 50000); eq(rows[1].gv, 50000)
    eq(rows[1].with, "Stranger")
    X.OnEvent("UI_INFO_MESSAGE", 0, _G.ERR_TRADE_COMPLETE or "Trade complete.")
    eq(#X.Rows(), 1, "once")
end

function T.test_cancelled_trade_records_nothing()
    local X = setup()
    mine = { { 14047, 10 } }; tmoney = 50000
    X.Refresh(); X.OnEvent("TRADE_ACCEPT_UPDATE", 1, 0); X.OnEvent("TRADE_CLOSED")
    eq(#X.Rows(), 0)
end

function T.test_rows_are_capped()
    local X = setup()
    for i = 1, X.ROWS_MAX + 5 do X.AddRow({ t = i, with = "A", gm = 0, tm = i, gv = 0, tv = 0 }) end
    eq(#X.Rows(), X.ROWS_MAX)
    eq(X.Rows()[#X.Rows()].tm, X.ROWS_MAX + 5)
end

function T.test_john_tools_are_safe()
    local X, ns = setup()
    ns.Ledger.toolsDone = nil
    for _, n in ipairs({ "trade.value", "trade.recent", "trade.deal" }) do
        local d = ns.Tools.reg[n]
        assert(d, n)
        assert(d.kind ~= "prepare" and not ns.Tools.ProtectedName(n), n)
    end
    assert(ns.Tools.reg["trade.deal"].kind == "action")
    friends = { "Stranger" }
    mine = { { 14047, 10 } }; tmoney = 50000
    X.Refresh()
    local r = ns.Tools.reg["trade.value"].run({})
    eq(r.give, 50000); eq(r.get, 50000); eq(r.locked, false)
    local rec = ns.Tools.reg["trade.recent"].run({})
    eq(rec.n, 0)
    assert(rec.with == nil, "no names")
end

function T.test_no_percent_d_and_no_blizzard_replacement()
    local h = assert(io.open(Mock.addon_dir .. "/Trade.lua")); local src = h:read("*a"); h:close()
    assert(not src:find("format%([^\n]*%%d"), "no %d in a format: it overflows on Forever")
    assert(not src:find("TradeFrame%.[%w_]+ *="), "never replaces a Blizzard function")
    assert(not src:find("AcceptTrade%("), "AcceptTrade is the player's click")
    assert(not src:find("TradeFrame:Hide"), "never hides the Blizzard frame")
end

function T.test_load_deal_from_synced_commissions_and_offers()
    local X, ns = setup()
    ns.Orders = {
        CraftSynced = function() return {
            { id = 9, i = 13444, q = 2, by = "Stranger", tk = "Me", st = "taken", tip = 500 }, -- they ordered, I take it
            { id = 8, i = 14047, q = 1, by = "Me", tk = "Stranger", st = "open", tip = 100 }, -- open: no live deal yet
        } end,
        MatSynced = function() return {
            { id = 5, i = 2589, q = 10, p = 30, gives = { { id = 2592, qty = 4 } }, by = "Stranger", st = "accepted", acc = "Me" }, -- they offered, I accepted
            { id = 4, i = 2592, q = 5, p = 50, by = "Stranger", st = "open" },
        } end,
    }
    local d = X.LoadDeal("Stranger")
    assert(d, "a live commission and an accepted offer are a deal")
    eq(d.get[2589], 10, "the material they hand over"); eq(d.maxPay, 300, "the gold I pay")
    eq(d.give[13444], 2, "the commissioned item I hand over"); eq(d.give[2592], 4, "the give item")
    eq(d.recv, 500, "the tip I get")
    local function dealFlags(v) local n = 0; for _, f in ipairs(v.flags or {}) do if f.kind == "deal" then n = n + 1 end end; return n end
    -- the trade matches the deal: no deal flag
    friends = { "Stranger" }
    mine = { { 13444, 2 }, { 2592, 4 } }; theirs = { { 2589, 10 } }; pmoney = 300; tmoney = 500
    eq(dealFlags(X.Judge(X.Read())), 0, "the trade matches the deal")
    -- the deal's item missing from my side: flagged
    mine = { { 13444, 2 } }
    assert(dealFlags(X.Judge(X.Read())) > 0, "missing deal item flags")
    -- they pay less than the deal says: flagged
    mine = { { 13444, 2 }, { 2592, 4 } }; tmoney = 400
    local found = false
    for _, f in ipairs(X.Judge(X.Read()).flags or {}) do if f.kind == "deal" and f.text:find("deal says") then found = true end end
    assert(found, "underpaying the deal flags")
    -- open rows are no live deal
    ns.Orders.CraftSynced = function() return { { id = 8, i = 14047, q = 1, by = "Me", tk = "Stranger", st = "open", tip = 100 } } end
    ns.Orders.MatSynced = function() return { { id = 4, i = 2592, q = 5, p = 50, by = "Stranger", st = "open" } } end
    X.deal = nil
    eq(X.LoadDeal("Stranger"), nil, "open rows are no deal")
end

function T.test_zz_restore_createframe() _G.CreateFrame = CF0 end -- no leak into later test files (trail_consent needs it)
return T
