-- F307: the TorporSim Market is the auction house window. Swap.lua "cover": AuctionHouseFrame stays shown at alpha 0 under our
-- shield (never Hide: its OnHide ends the AH session), our window opens over it, "Game AH" / "TorporSim Market" switch this visit,
-- our close ends the session, the old dock and the "TorporSim scan" button on Blizzard's frame are gone.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W
-- the widget layer, a stand-in AuctionHouseFrame (made after load, like the load-on-demand UI), a stand-in main window
local function setup(o)
    o = o or {}
    W = dofile(here .. "/wow_frames.lua").install()
    Mock.reset()
    _G.print = function() end
    _G.hooksecurefunc = function(t, name, fn)
        if type(t) == "string" then t, name, fn = _G, t, name end
        local orig = t[name]
        assert(type(orig) == "function", "hooksecurefunc on a non-function")
        t[name] = function(...) local r = { orig(...) }; fn(...); return unpack(r) end
    end
    _G.TorporSimDB = o.db or {}
    _G.C_AddOns = { IsAddOnLoaded = function(n) return o.tsm and n == "TradeSkillMaster" or false end }
    local st = { closes = 0 }
    _G.C_AuctionHouse = {
        CloseAuctionHouse = function() st.closes = st.closes + 1; if _G.AuctionHouseFrame then _G.AuctionHouseFrame:Hide() end end,
        IsThrottledMessageSystemReady = function() return true end,
        QueryOwnedAuctions = function() end,
    }
    local ns = Mock.load("Json", "Settings", "Swap", "AH", "Market", "AuctionTools", "Tools")
    local f = W.CreateFrame("Frame", "TorporSimFrame", _G.UIParent); f:SetSize(900, 600); f:SetPoint("CENTER"); f:Hide()
    ns.UI = { frame = f, Open = function(k) st.opened = k; f:Show() end }
    if o.open then f:Show() end
    local ah = W.CreateFrame("Frame", "AuctionHouseFrame", _G.UIParent); ah:SetSize(800, 540); ah:SetPoint("TOPLEFT", 16, -116); ah:Hide()
    st.hides = 0
    local hide = ah.Hide
    ah.Hide = function(self) st.hides = st.hides + 1; return hide(self) end
    W.Fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
    return ns, ah, f, st
end
local function open(ah) ah:Show(); W.Fire("AUCTION_HOUSE_SHOW") end

function T.test_takeover_covers_and_never_hides()
    local ns, ah, f, st = setup()
    open(ah)
    eq(ah:GetAlpha(), 0, "Blizzard's frame invisible"); eq(ah:IsShown(), true, "but still shown"); eq(st.hides, 0, "never Hide()")
    eq(st.opened, "market"); eq(f:IsShown(), true, "ours open")
    eq(math.floor(f:GetLeft() + 0.5), math.floor(ah:GetLeft() + 0.5), "ours placed on the AH")
    eq(math.floor(f:GetTop() + 0.5), math.floor(ah:GetTop() + 0.5))
    assert(ns.Market.Takeover(), "takeover on")
    eq(ns.Market.AHMode(), "replace")
end

function T.test_game_ah_switch_and_back()
    local ns, ah, f, st = setup()
    open(ah)
    ns.Market.SwitchAH()
    eq(ah:GetAlpha(), 1, "theirs back"); eq(f:IsShown(), false, "ours hidden"); eq(st.closes, 0, "the session stays open")
    local b = ns.Market.switchButton
    assert(b and b:IsShown(), "the TorporSim Market button on their frame")
    W.Run(b, "OnClick")
    eq(ah:GetAlpha(), 0); eq(f:IsShown(), true); eq(b:IsShown(), false)
    eq(st.closes, 0)
end

function T.test_our_close_ends_the_session()
    local ns, ah, f, st = setup()
    open(ah)
    f:Hide()
    eq(st.closes, 1, "CloseAuctionHouse once"); eq(ah:GetAlpha(), 1, "alpha back"); assert(not ns.Market.Takeover())
end

function T.test_walking_away_closes_ours_but_keeps_one_that_was_open()
    local _, ah, f, st = setup()
    open(ah)
    ah:Hide(); W.Fire("AUCTION_HOUSE_CLOSED")
    eq(f:IsShown(), false, "opened by the AH: closed with it"); eq(ah:GetAlpha(), 1); eq(st.closes, 0, "the game closed it: no CloseAuctionHouse of ours")
    local _, ah2, f2 = setup({ open = true })
    open(ah2)
    ah2:Hide(); W.Fire("AUCTION_HOUSE_CLOSED")
    eq(f2:IsShown(), true, "open before the AH: stays open")
end

function T.test_header_strip_and_game_ah_button()
    local ns, ah = setup()
    _G.GetMoney = function() return 123456 end
    open(ah)
    local s = ns.Market.ahStrip
    assert(s and s:IsShown(), "strip shown in the takeover")
    assert(s.text:GetText():find("Ready", 1, true), s.text:GetText())
    W.Run(s.game, "OnClick")
    eq(ah:GetAlpha(), 1, "Game AH switches")
end

function T.test_mode_migration()
    local ns = setup({ db = { settings = { marketWithAH = false } } })
    ns.Market.MigrateAHMode()
    eq(_G.TorporSimDB.swap.ah, true, "old 'no market with the AH' -> use Blizzard's"); eq(ns.Market.AHMode(), "off")
    ns.Swap.SetUseBlizzard("ah", false)
    ns.Market.MigrateAHMode()
    eq(ns.Market.AHMode(), "replace", "runs once: the player's later choice stays")
    local ns2 = setup()
    ns2.Market.MigrateAHMode()
    eq(ns2.Market.AHMode(), "replace", "true / unset -> Replace")
end

function T.test_use_blizzard_beside_and_off()
    local ns, ah, f = setup({ db = { swap = { ah = true } } })
    open(ah)
    eq(ah:GetAlpha(), 1); eq(ns.Market.AHMode(), "beside"); eq(f:IsShown(), true, "beside: ours next to it")
    local _, ah2, f2 = setup({ db = { swap = { ah = true }, settings = { marketWithAH = false } } })
    open(ah2)
    eq(ah2:GetAlpha(), 1); eq(f2:IsShown(), false, "off: the game's AH only")
end

-- 4.20.1: TSM loaded (prices) is not TSM's AH window showing. Its window up (the game's AH pushed off screen): ours beside it, this
-- visit only; the game's AH back on screen (TSM's default-UI button, or its AH UI off): ours takes over.
function T.test_tsm_window_has_the_ah_ours_beside_then_takes_over()
    local ns, ah, f = setup({ tsm = true })
    open(ah)
    ah:SetScale(0.001) -- TSM's own AH window is up
    W.Advance(1, 0.1)
    eq(ah:GetAlpha(), 1, "TSM's window has the AH: no takeover"); eq(f:IsShown(), true, "ours beside")
    eq(ns.Swap.UseBlizzard("ah"), true, "this visit only")
    assert(ns.Swap.Reason("ah"):find("TradeSkillMaster", 1, true), "Settings > Windows says why")
    ah:SetScale(1) -- TSM's default-UI button
    W.Advance(1, 0.1)
    eq(ah:GetAlpha(), 0, "ours takes over"); eq(ns.Swap.Reason("ah"), nil)
end
-- release review 4.20.1: the stand-aside poll (every W.POLL s) must not reopen ours once the player closed it this visit
function T.test_tsm_window_has_the_ah_closed_beside_stays_closed()
    local ns, ah, f = setup({ tsm = true })
    open(ah)
    ah:SetScale(0.001)
    W.Advance(1, 0.1)
    eq(f:IsShown(), true, "ours beside")
    f:Hide()
    W.Advance(2, 0.1)
    eq(f:IsShown(), false, "closed by the player: the poll leaves it closed")
end
function T.test_tsm_loaded_default_ui_ours_takes_over()
    local ns, ah = setup({ tsm = true })
    open(ah)
    W.Advance(1, 0.1)
    eq(ah:GetAlpha(), 0, "TSM loaded for prices only: ours")
end

function T.test_post_warning_confirms_our_pending_post()
    local ns = setup()
    local posted, confirmed
    _G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { b = b, s = s } end }
    _G.C_AuctionHouse.PostItem = function(...) posted = { ... }; return true end
    _G.C_AuctionHouse.ConfirmPostItem = function(...) confirmed = { ... } end
    ns.FindInBags = function() return 0, 3 end
    _G.StaticPopupDialogs = { AUCTION_HOUSE_POST_WARNING = { OnAccept = function() end, OnCancel = function() end } }
    W.Fire("AUCTION_HOUSE_SHOW")
    ns.AuctionTools.SellAll(42, { price = 100, confirmed = true, dur = 1 })
    assert(posted, "posted")
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnAccept()
    assert(confirmed, "the popup's Accept confirms our post in the same click")
    eq(confirmed[2], 1, "duration"); eq(confirmed[3], 1, "quantity"); eq(confirmed[5], 100, "buyout")
    confirmed = nil
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnAccept()
    eq(confirmed, nil, "confirmed once")
    ns.AuctionTools.SellAll(42, { price = 100, confirmed = true, dur = 1 })
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnCancel()
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnAccept()
    eq(confirmed, nil, "cancelled: not posted")
end

-- only a post the game says needs confirming is armed: a post that failed or went straight through is never confirmed by a later
-- popup Accept (the game's own Sell tab after a switch)
function T.test_post_warning_only_arms_when_confirmation_is_needed()
    local ns = setup()
    local confirmed
    _G.ItemLocation = { CreateFromBagAndSlot = function(_, b, s) return { b = b, s = s } end }
    _G.C_AuctionHouse.PostItem = function() return false end
    _G.C_AuctionHouse.ConfirmPostItem = function(...) confirmed = { ... } end
    ns.FindInBags = function() return 0, 3 end
    _G.StaticPopupDialogs = { AUCTION_HOUSE_POST_WARNING = { OnAccept = function() end, OnCancel = function() end } }
    W.Fire("AUCTION_HOUSE_SHOW")
    ns.AuctionTools.SellAll(42, { price = 100, confirmed = true, dur = 1 })
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnAccept()
    eq(confirmed, nil, "no confirmation needed: nothing armed")
    _G.C_AuctionHouse.PostItem = function() error("item locked") end
    ns.AuctionTools.SellAll(42, { price = 100, confirmed = true, dur = 1 })
    _G.StaticPopupDialogs.AUCTION_HOUSE_POST_WARNING.OnAccept()
    eq(confirmed, nil, "failed post: nothing armed")
end

function T.test_john_tools()
    local ns, ah = setup()
    ns.Market.RegisterTools()
    local TL = ns.Tools
    local r = TL.Call("market.ah_status")
    assert(r.ok, tostring(r.err)); eq(r.r.open, false); eq(r.r.mode, "replace")
    open(ah)
    r = TL.Call("market.ah_status"); eq(r.r.open, true); eq(r.r.shown, "market")
    r = TL.Call("market.ah_switch"); assert(r.ok, tostring(r.err)); eq(ah:GetAlpha(), 1)
    local q
    ns.Browse = { Search = function(s) q = s.text; return true end }
    r = TL.Call("market.ah_search", { name = "Linen Cloth" }); assert(r.ok, tostring(r.err)); eq(q, "Linen Cloth")
    assert(not TL.ProtectedName("market.ah_switch") and not TL.ProtectedName("market.ah_search"))
end

-- F178: John reads the last scan's price ladder (cheapest steps, the cost of n units); read only, no AH needed
function T.test_john_market_ladder_tool()
    local ns = setup()
    ns.Market.RegisterTools()
    local TL = ns.Tools
    ns.AH.Mine = function() return "Alliance" end
    ns.AH.Latest = function() return { at = 1000, dist = { [42] = { 100, 3, 104, 5, 140, 20, 150, 1, 160, 1, 170, 1 }, [43] = { "x", 1 } } } end
    local r = TL.Call("market.ladder", { item = 42, qty = 5 })
    assert(r.ok, tostring(r.err))
    eq(#r.r.tiers, 4, "four cheapest steps"); eq(r.r.tiers[1].unit, 100); eq(r.r.tiers[2].qty, 5)
    eq(r.r.buy.qty, 5); eq(r.r.buy.total, 508); eq(r.r.at, 1000)
    r = TL.Call("market.ladder", { item = 99 }); assert(r.ok); eq(r.r.tiers, nil, "unknown item: no ladder")
    r = TL.Call("market.ladder", { item = 43 }); assert(r.ok); eq(#r.r.tiers, 0, "damaged row gives no steps")
    assert(not TL.ProtectedName("market.ladder"))
end

function T.test_old_dock_and_scan_button_retired()
    local ns = setup()
    eq(ns.Market.Dock, nil, "Market dock gone"); eq(ns.AH.Button, nil, "AH.lua button gone"); eq(ns.AuctionTools.Mount, nil, "dock mount gone")
end

return Mock.sandbox(T)
