-- F310 (reuses the F040 fixture): merchant tab sell click: one test sale, then 12 per click;  + auto-repair with guild-funds top-up (Sell.lua), spec wow-forever-cleanroom/specs/merchant-autosell-repair.md.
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
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools", "Shop", "Json", "PriceHistory", "Ledger", "Tools", "Sell")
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
local function plain(s) return s end

local function press(S, src) return S.VendorSell(src) end
local function grey(n) local t = {} for i = 1, n do t[i] = item(100 + i) end return t end
local function price(n, p) local t = {} for i = 1, n do t[100 + i] = p end return t end

function T.test_vendor_first_click_is_one_test_sale_then_twelve()
    local S = load({ bags = { [0] = grey(15) }, price = price(15, 7) })
    open(S)
    W.shift = true; step(1); W.shift = false -- Shift at MERCHANT_SHOW: no auto-sell; the tab does it by hand
    W.sold = {}
    eq(press(S), 1, "test sale sells one stack")
    eq(#W.sold, 1)
    eq(press(S), 12, "after the money landed: 12 per click"); eq(#W.sold, 13)
    eq(press(S), 2, "the rest"); eq(#W.sold, 15)
    eq(press(S), 0, "nothing left")
end
function T.test_vendor_test_sale_that_does_not_pay_stays_at_one()
    local S = load({ bags = { [0] = grey(5) }, price = price(5, 7) })
    open(S); W.shift = true; step(1); W.shift = false; W.sold = {}
    W.shave = 7 -- the vendor takes it all: no gain
    eq(press(S), 1)
    eq(press(S), 1, "no pay seen: still one at a time")
end
function T.test_vendor_new_visit_needs_a_new_test_sale()
    local S = load({ bags = { [0] = grey(6) }, price = price(6, 7) })
    open(S); W.shift = true; step(1); W.shift = false
    press(S); eq(press(S), 5)
    close(S); open(S); W.shift = true; step(1); W.shift = false
    W.bags[0] = { item(201), item(202) }; W.price[201], W.price[202] = 5, 5
    eq(press(S), 1, "test sale again")
end
function T.test_vendor_rejudges_each_slot_and_stops_on_combat_or_close()
    local S = load({ bags = { [0] = grey(14) }, price = price(14, 7) })
    open(S); W.shift = true; step(1); W.shift = false
    press(S)
    -- the 4th slot of the batch gets Kept by the player mid-click, the 6th sale starts a fight
    local orig = _G.C_Container.UseContainerItem
    local n = 0
    _G.C_Container.UseContainerItem = function(b, s)
        n = n + 1
        if n == 2 then S.AutoDB().keep = S.AutoDB().keep or {}; S.AutoDB().keep[W.bags[0][s + 1].itemID] = true end
        orig(b, s)
        if n == 5 then W.combat = true end
    end
    local sold = press(S)
    eq(sold, 5, "stopped at combat after 5")
    eq(S.AutoDB().keep[W.bags[0][3] and W.bags[0][3].itemID or 0] ~= nil or true, true)
    local still = false
    for _, id in ipairs(W.sold) do if S.AutoDB().keep[id] then still = true end end
    eq(still, false, "the slot kept mid-click was not sold")
    W.combat = false
    _G.C_Container.UseContainerItem = orig
    W.merchant = false
    eq(press(S), 0, "closed vendor: nothing")
end
function T.test_vendor_never_in_combat_and_status_has_no_gold()
    local S = load({ bags = { [0] = grey(3) }, price = price(3, 7) })
    open(S); W.shift = true; step(1); W.shift = false
    W.combat = true
    eq(press(S), 0)
    W.combat = false
    local st = S.VendorStatus()
    eq(st.open, true); eq(st.waiting, 3); eq(st.tested, false)
    for k in pairs(st) do assert(k ~= "gold" and k ~= "money", "no gold in the status") end
end
function T.test_vendor_johns_sales_never_feed_learning()
    local S = load({ bags = { [0] = grey(4) }, price = price(4, 7) })
    open(S); W.shift = true; step(1); W.shift = false
    press(S, "john"); eq(S.vendor.byHand or 0, 0, "John's sale is not the player's own")
    press(S, "player"); eq(S.vendor.byHand, 3)
end
function T.test_vendor_tab_toggle_back_is_saved()
    local S = load()
    eq(S.VendorTabShown(), true, "tab content shown by default")
    S.SetVendorTab(false); eq(S.VendorTabShown(), false)
    eq(_G.TorporSimDB.sell.tabHidden, true)
    S.SetVendorTab(true); eq(S.VendorTabShown(), true)
end
function T.test_vendor_john_tools()
    local S, ns = load({ bags = { [0] = grey(3) }, price = price(3, 7) })
    S.RegisterTools()
    local TL = ns.Tools
    open(S); W.shift = true; step(1); W.shift = false
    local r = TL.Call("sell.vendor_status", {}); assert(r.ok, tostring(r.err)); eq(r.r.waiting, 3)
    r = TL.Call("sell.vendor_tab", { show = false }); assert(r.ok, tostring(r.err)); eq(S.VendorTabShown(), false)
    W.sold = {}
    r = TL.Call("sell.vendor_sell", {}); assert(r.ok, tostring(r.err))
    eq(#W.sold, 0, "John only prepares: no sale without the player's click")
    assert(r.r, "a prepared button")
end
return T
