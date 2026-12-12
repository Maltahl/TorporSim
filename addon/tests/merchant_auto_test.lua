-- F040: merchant auto-sell junk + auto-repair with guild-funds top-up (Sell.lua), spec wow-forever-cleanroom/specs/merchant-autosell-repair.md.
-- Fake client: bags, prices, money, merchant open flag, a fake C_Timer that steps by hand.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W -- the fake world
local function link(id, tag) return "|cff9d9d9d|Hitem:" .. id .. "::::::::60|h[Item" .. id .. (tag or "") .. "]|h|r" end
local function item(id, o)
    o = o or {}
    return { itemID = id, quality = o.q or 0, isLocked = o.locked or false, hasNoValue = o.novalue or false, stackCount = o.n or 1, hyperlink = link(id, o.tag) }
end
local function load(o)
    o = o or {}
    Mock.reset()
    W = { bags = o.bags or { [0] = {} }, price = o.price or {}, money = o.money or 0, sold = {}, repairs = {}, cost = o.cost or 0, timers = {}, now = 0,
        shift = false, combat = false, out = {}, guild = o.guild, canGuild = o.canGuild }
    _G.time = function() return 1000 end
    _G.C_Timer = { After = function(d, fn) W.timers[#W.timers + 1] = { at = W.now + d, fn = fn } end }
    _G.C_Container = {
        GetContainerNumSlots = function(b) local t = W.bags[b]; return t and 16 or 0 end,
        GetContainerItemInfo = function(b, s) local t = W.bags[b]; return t and t[s] end,
        GetContainerItemLink = function(b, s) local t = W.bags[b]; return t and t[s] and t[s].hyperlink end,
        UseContainerItem = function(b, s)
            local it = W.bags[b] and W.bags[b][s]
            if not (W.merchant and it) then return end
            W.sold[#W.sold + 1] = it.itemID
            W.money = W.money + (W.price[it.itemID] or 0) * it.stackCount - (W.shave or 0)
            W.bags[b][s] = nil
        end,
    }
    _G.C_Item = nil -- the classic global below (a C_Item left behind would leak into later suites)
    _G.GetItemInfo = function(id) return "Item" .. id, link(id), 1, 1, 1, "Misc", "Junk", 1, "", 1, W.price[id] or 0 end
    _G.GetMoney = function() return W.money end
    _G.IsShiftKeyDown = function() return W.shift end
    _G.IsAltKeyDown = function() return W.alt end
    _G.IsControlKeyDown = function() return W.ctrl end
    _G.InCombatLockdown = function() return W.combat end
    _G.UnitAffectingCombat = function() return W.combat end
    _G.MerchantFrame = { IsShown = function() return W.merchant end }
    _G.CanMerchantRepair = function() return true end
    _G.GetRepairAllCost = function() return W.cost, W.cost > 0 end
    _G.IsInGuild = function() return W.guild end
    _G.CanGuildBankRepair = function() return W.canGuild end
    _G.RepairAllItems = function(useGuild)
        W.repairs[#W.repairs + 1] = useGuild and "guild" or "own"
        if useGuild then W.cost = W.guildLeft or 0 else W.money = W.money - W.cost; W.cost = 0 end
    end
    _G.print = function(s) W.out[#W.out + 1] = tostring(s) end
    local cf = _G.CreateFrame
    _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Json", "PriceHistory", "Ledger", "Sell")
    _G.CreateFrame = cf
    _G.TorporSimCharDB = { sell = { junk = o.junk or {}, keep = o.keep or {}, auto = o.auto } }
    if o.wanted then ns.Wanted = function(id) return o.wanted[id] and {} or nil end end
    return ns.Sell, ns
end
-- run every timer due within dt seconds, in order (timers added while running run too when due)
local function step(dt)
    local stop = W.now + dt
    while true do
        table.sort(W.timers, function(a, b) return a.at < b.at end)
        local t = W.timers[1]
        if not t or t.at > stop then break end
        table.remove(W.timers, 1)
        W.now = t.at
        t.fn()
    end
    W.now = stop
end
local function open(S) W.merchant = true; S.OnAutoEvent("MERCHANT_SHOW") end
local function close(S) W.merchant = false; S.OnAutoEvent("MERCHANT_CLOSED") end
local function plain(s) return (s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
local function said(pat) for _, l in ipairs(W.out) do if plain(l):find(pat) then return l end end end

function T.test_scan_picks_grey_and_listed()
    local S = load({ junk = { [2] = true }, price = { [1] = 5, [2] = 20, [3] = 9, [4] = 5, [5] = 5, [6] = 0 },
        bags = { [0] = { item(1), item(2, { q = 1 }), item(3, { q = 1 }), item(4, { locked = true }), item(5, { novalue = true }), item(6) } } })
    local q = S.AutoQueue(S.AutoSlots(), S.AutoCtx())
    eq(#q, 2, "A and B"); eq(q[1].id, 1, "grey first"); eq(q[2].id, 2, "listed second")
end

function T.test_scan_respects_keep_and_wanted()
    local S = load({ junk = { [2] = true }, keep = { [2] = true }, wanted = { [7] = true }, price = { [2] = 20, [7] = 5 },
        bags = { [0] = { item(2, { q = 1 }), item(7) } } })
    eq(#S.AutoQueue(S.AutoSlots(), S.AutoCtx()), 0)
    local S2 = load({ price = { [6948] = 1 }, bags = { [0] = { item(6948) } } })
    eq(#S2.AutoQueue(S2.AutoSlots(), S2.AutoCtx()), 0, "the hearthstone is never sold")
end

function T.test_listed_items_last_and_capped_at_12()
    local bags, junk, price = { [0] = {}, [1] = {} }, {}, {}
    for i = 1, 5 do bags[0][i] = item(100 + i); price[100 + i] = 1 end
    for i = 1, 15 do bags[1][i] = item(200 + i, { q = 1 }); junk[200 + i] = true; price[200 + i] = 1 end
    local S = load({ bags = bags, junk = junk, price = price })
    local q, left = S.AutoQueue(S.AutoSlots(), S.AutoCtx())
    eq(#q, 17, "5 greys + 12 listed"); eq(left, 3, "3 left")
    for i = 1, 5 do eq(q[i].grey, true, "greys first") end
    open(S); step(5)
    eq(#W.sold, 17); assert(said("3 junk%-list stacks left"), table.concat(W.out, "\n"))
end

function T.test_batches_of_ten()
    local bags, price = { [0] = {}, [1] = {} }, {}
    for i = 1, 25 do local b = i <= 16 and 0 or 1; bags[b][i <= 16 and i or i - 16] = item(300 + i); price[300 + i] = 1 end
    local S = load({ bags = bags, price = price })
    open(S)
    step(0.2); eq(#W.sold, 10, "tick 1")
    step(0.2); eq(#W.sold, 20, "tick 2")
    step(0.2); eq(#W.sold, 25, "tick 3")
end

function T.test_recheck_skips_moved_item()
    local S = load({ price = { [1] = 5, [2] = 5, [8] = 500 }, bags = { [0] = { item(1), item(2), item(1, { tag = "x" }) } } })
    open(S)
    W.bags[0][3] = item(8, { q = 3 }) -- the player moved a blue item into (0,3) after the scan
    step(3)
    eq(#W.sold, 2); for _, id in ipairs(W.sold) do assert(id ~= 8, "the blue item was sold") end
end

function T.test_stops_on_close_and_error()
    local bags, price = { [0] = {} }, {}
    for i = 1, 16 do bags[0][i] = item(400 + i); price[400 + i] = 1 end
    local S = load({ bags = bags, price = price })
    open(S); step(0.2); eq(#W.sold, 10)
    close(S); step(3); eq(#W.sold, 10, "no sale after close")
    local S2 = load({ bags = bags, price = price })
    for i = 1, 16 do W.bags[0][i] = item(400 + i) end
    open(S2); step(0.2); S2.OnAutoEvent("UI_ERROR_MESSAGE", 1, "You can't sell that"); step(3)
    eq(#W.sold, 10, "no sale after an error")
end

function T.test_shift_pauses_visit()
    local S = load({ price = { [1] = 5 }, bags = { [0] = { item(1) } }, cost = 100, money = 1000 })
    W.shift = true; open(S); W.shift = false; step(3)
    eq(#W.sold, 0); eq(#W.repairs, 0)
end

function T.test_report_uses_money_delta()
    local S = load({ price = { [1] = 120 }, bags = { [0] = { item(1) } } })
    W.shave = 2 -- the server pays 118c, not the 120c estimate
    open(S); step(3)
    assert(said("1s 18c") and not said("1s 20c"), table.concat(W.out, "\n"))
end

function T.test_big_total_formatting()
    local S = load()
    local t = S.AutoReport(3, 3000000000, 0)
    assert(t:find("300000g"), t)
end

function T.test_repair_personal_ok_and_short()
    local S = load({ cost = 500, money = 600 })
    open(S); step(3)
    eq(table.concat(W.repairs, ","), "own"); eq(W.money, 100)
    local S2 = load({ cost = 500, money = 400 })
    open(S2); step(3)
    eq(#W.repairs, 0, "no repair without the gold"); assert(said("5s"), table.concat(W.out, "\n"))
end

function T.test_repair_guild_partial_topup()
    local S, ns = load({ cost = 900, money = 1000, guild = true, canGuild = true, auto = { guildRepair = true } })
    W.guildLeft = 300
    open(S); step(3)
    eq(table.concat(W.repairs, ","), "guild,own")
    assert(said("guild 6s") and said("you 3s"), table.concat(W.out, "\n"))
    eq(ns.Ledger.GuildRepaired(), 600, "the guild part is an information row in the ledger")
    for _, e in ipairs(_G.TorporSimDB.ledger.ev) do assert(e.k ~= "repair" or e.a ~= 600, "guild money is not your spend") end
end

function T.test_repair_stale_visit()
    local S = load({ cost = 900, money = 1000, guild = true, canGuild = true, auto = { guildRepair = true } })
    W.guildLeft = 300
    open(S); step(0.25) -- the guild call has run
    eq(table.concat(W.repairs, ","), "guild")
    close(S); step(3)
    eq(table.concat(W.repairs, ","), "guild", "no personal top-up after the merchant closed")
end

function T.test_toggle_chord()
    local S = load({ bags = { [0] = { item(1), item(2, { q = 1 }) } } })
    local db = _G.TorporSimCharDB.sell
    W.alt = true
    S.OnModifiedClick(0, 2, "RightButton"); eq(db.junk[2], true, "added")
    S.OnModifiedClick(0, 2, "RightButton"); eq(db.junk[2], nil, "removed")
    S.OnModifiedClick(0, 1, "RightButton"); eq(db.junk[1], nil, "greys never stored"); assert(said("always"), table.concat(W.out, "\n"))
    W.alt = false
    S.OnModifiedClick(0, 2, "RightButton"); eq(db.junk[2], nil, "a plain right-click uses the item")
end

function T.test_combat_defers()
    local S = load({ price = { [1] = 5 }, bags = { [0] = { item(1) } } })
    W.combat = true; open(S); step(3); eq(#W.sold, 0)
    W.combat = false; S.OnAutoEvent("PLAYER_REGEN_ENABLED"); step(3); eq(#W.sold, 1)
end

function T.test_off_does_nothing()
    local S = load({ price = { [1] = 5 }, bags = { [0] = { item(1) } }, cost = 100, money = 1000, auto = { sellJunk = false, repair = false } })
    open(S); step(3); eq(#W.sold, 0); eq(#W.repairs, 0)
end

-- F383: learn from your choices at the merchant. A stand-in Butler records what Sell tells it.
local function fakeHook() -- the game's hooksecurefunc: the original first, then the hook (suites before this one may have removed the mock's)
    _G.hooksecurefunc = function(t, name, fn)
        if type(t) == "string" then t, name, fn = _G, t, name end
        local orig = t[name]
        assert(type(orig) == "function", "hooksecurefunc on a non-function")
        t[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
    end
end
local function learner(S, ns)
    local got = { sold = {}, back = {}, keep = {} }
    ns.Butler = { LearnSold = function(id) got.sold[#got.sold + 1] = id; return #got.sold >= 2 and { id = id, kind = "sell" } or nil end,
        LearnBuyback = function(id) got.back[#got.back + 1] = id; return true end, LearnedOf = function(id) return got.keep[id] and "keep" or nil end }
    return got
end
function T.test_f383_hand_sale_is_learned_but_not_johns_own()
    local S, ns = load({ price = { [1] = 5, [2] = 5, [3] = 9 }, bags = { [0] = { item(1), item(2, { q = 1 }), item(3, { q = 1 }) } } })
    fakeHook()
    local got = learner(S, ns)
    open(S); step(3) -- John's own junk sale (item 1, grey): not learned
    eq(#got.sold, 0, "John's own sales are not choices")
    S.OnHandUse(0, 2); eq(#got.sold, 0, "a click alone is not a sale yet")
    W.bags[0][2] = nil; S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(got.sold[1], 2, "the slot emptied: it sold")
    close(S); S.OnHandUse(0, 3); S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(#got.sold, 1, "no merchant: not a sale")
    -- through the real post-hook: John's own queue is skipped, the player's right-click is not
    eq(S.HookUse(), true); eq(S.HookUse(), true, "once")
    W.bags[0][4], W.bags[0][5] = item(1, { tag = "b" }), item(2, { q = 1, tag = "b" })
    open(S); step(3); local n = #got.sold
    _G.C_Container.UseContainerItem(0, 5); S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(#got.sold, n + 1, "a hand sale through the hook"); eq(got.sold[n + 1], 2)
end
function T.test_f383_hand_sale_id_comes_from_before_the_click()
    local S, ns = load({ price = { [2] = 5 }, bags = { [0] = { item(2, { q = 1 }) } }, auto = { sellJunk = false } })
    local got = learner(S, ns)
    open(S); step(1)
    W.bags[0][2 - 1] = nil -- the sale already emptied the slot when the post-hook runs
    S.OnHandUse(0, 1); S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(got.sold[1], 2, "the slot snapshot knows what was there")
    S.OnHandUse(0, 5); S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(#got.sold, 1, "an empty slot, nothing known: ignored")
end
function T.test_f383_a_click_that_sold_nothing_is_not_counted()
    local S, ns = load({ price = { [2] = 5 }, bags = { [0] = { item(2, { q = 1 }) } }, auto = { sellJunk = false } })
    local got = learner(S, ns)
    open(S); step(1)
    S.OnHandUse(0, 1) -- "You can't sell that": the slot still holds it
    S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(#got.sold, 0, "same item still there")
    W.bags[0][1] = nil; S.OnAutoEvent("BAG_UPDATE_DELAYED"); eq(#got.sold, 0, "the pending click was settled at the first update")
end
function T.test_f383_buyback_list_diff()
    local S = load()
    eq(#S.BuybackTaken({ 1, 2, 3 }, { 1, 3 }), 1); eq(S.BuybackTaken({ 1, 2, 3 }, { 1, 3 })[1], 2)
    eq(#S.BuybackTaken({ 1, 2 }, { 3, 1, 2 }), 0, "a sale grows the list")
    eq(#S.BuybackTaken(a, { 1, 2 }), 0, "nil-safe")
    local full = {}; for i = 1, 12 do full[i] = i end
    local pushed = {}; for i = 1, 12 do pushed[i] = i + 1 end
    eq(#S.BuybackTaken(full, pushed), 0, "the oldest falling off a full list is not a buyback")
    eq(S.BuybackTaken({ 7, 7, 8 }, { 7, 8 })[1], 7, "one of two equal stacks")
end
function T.test_f383_buyback_by_c_merchantframe_when_no_global()
    local S, ns = load({ bags = { [0] = {} } })
    local got = learner(S, ns)
    local list = { 11, 12, 13 }
    _G.C_MerchantFrame = { GetBuybackItemID = function(i) return list[i] end }
    _G.BuybackItem = nil
    eq(S.HookBuyback(), false, "no BuybackItem: detect on MERCHANT_UPDATE")
    open(S)
    list = { 11, 13 }; S.OnAutoEvent("MERCHANT_UPDATE")
    eq(got.back[1], 12, "bought back: keep"); eq(#got.back, 1)
    list = { 11, 13 }; S.OnAutoEvent("MERCHANT_UPDATE"); eq(#got.back, 1, "same list again: nothing new")
    list = { 20, 11, 13 }; S.OnAutoEvent("MERCHANT_UPDATE"); eq(#got.back, 1, "a sale is not a buyback")
    close(S); list = { 20 }; S.OnAutoEvent("MERCHANT_UPDATE"); eq(#got.back, 1, "closed: nothing")
    _G.C_MerchantFrame = nil
end
function T.test_f383_buyback_hook_when_the_global_exists()
    local S, ns = load({ bags = { [0] = {} } })
    local got = learner(S, ns)
    local list = { 11, 12, 13 }
    _G.C_MerchantFrame = { GetBuybackItemID = function(i) return list[i] end }
    _G.BuybackItem = function(i) table.remove(list, i) end
    fakeHook()
    eq(S.HookBuyback(), true); eq(S.HookBuyback(), true, "idempotent")
    open(S)
    _G.BuybackItem(2); eq(#got.back, 0, "the call alone is not proof")
    S.OnAutoEvent("MERCHANT_UPDATE"); eq(got.back[1], 12, "the list shrank: it did come back"); eq(#got.back, 1)
    S.OnAutoEvent("MERCHANT_UPDATE"); eq(#got.back, 1, "not counted twice")
    -- a failed buyback (no money, bags full): the list does not change
    _G.BuybackItem = function() end; S.buybackHooked = nil; fakeHook(); S.HookBuyback()
    _G.BuybackItem(1); S.OnAutoEvent("MERCHANT_UPDATE"); eq(#got.back, 1, "a failed buyback learns nothing")
    _G.BuybackItem, _G.C_MerchantFrame = nil, nil
end
function T.test_f383_button_sales_are_johns_own()
    local S, ns = load({ price = { [2] = 5 }, bags = { [0] = { item(2, { q = 1 }) } }, auto = { sellJunk = false } })
    fakeHook(); local got = learner(S, ns)
    _G.MerchantFrame = { IsShown = function() return true end }
    ns.FindInBags = function() return 0, 1 end
    open(S); S.HookUse()
    eq(S.VendorOne(2), true); eq(#got.sold, 0, "Sell's row button is John's sale")
end

function T.test_f383_no_buyback_api_at_all_is_quiet()
    local S, ns = load({ bags = { [0] = {} } })
    learner(S, ns)
    _G.C_MerchantFrame, _G.BuybackItem = nil, nil
    open(S); S.OnAutoEvent("MERCHANT_UPDATE"); eq(S.HookBuyback(), false)
end
function T.test_f383_bought_back_item_is_not_auto_sold_again()
    local S, ns = load({ price = { [1] = 5 }, bags = { [0] = { item(1) } } })
    local got = learner(S, ns); got.keep[1] = true
    open(S); step(3); eq(#W.sold, 0, "a grey you bought back stays")
end

return T
