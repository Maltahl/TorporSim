-- F242 upgrade marks on merchant and AH rows (Overlay.lua): the bag mark's upgrade part ("#N" / "+x%", off-spec colour) on the
-- merchant's item buttons, on our Market browse rows (the AH replacement) and on Blizzard's AH item cells (probe-guarded hook);
-- cleared when the "shopMarks" setting is off; John tools shop.marks / shop.mark.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function env(o)
    o = o or {}
    return {
        wanted = function(id) return (o.wanted or {})[id] end, delta = function(id) return (o.delta or {})[id] end,
        gain = function(id) return (o.gain or {})[id] end, pct = function(g) return g and g * 2 or nil end,
        off = function(_, id) return (o.off or {})[id] end, setOf = function(id) return (o.sets or {})[id] end,
    }
end

-- a region that remembers what was painted on it
local function region()
    local r = { shown = false }
    function r:SetAllPoints() end
    function r:SetPoint() end
    function r:SetSize() end
    function r:SetTexture() end
    function r:SetColorTexture(...) self.color = { ... } end
    function r:SetText(t) self.text = t end
    function r:SetTextColor() end
    function r:Show() self.shown = true end
    function r:Hide() self.shown = false end
    return r
end
local function button()
    local b = { regions = {} }
    function b:CreateTexture() local t = region(); t.kind = "tex"; self.regions[#self.regions + 1] = t; return t end
    function b:CreateFontString() local t = region(); t.kind = "fs"; self.regions[#self.regions + 1] = t; return t end
    return b
end
local function shownText(b)
    for _, r in ipairs(b.regions) do if r.kind == "fs" and r.shown then return r.text end end
end

local function load()
    Mock.reset()
    _G.CreateFrame, _G.hooksecurefunc, _G.C_Timer = nil, nil, nil
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Overlay", "Tools")
    ns.Overlay.BagEnv = env({ gain = { [20] = 1.6 }, wanted = { [21] = { rank = 2 } }, delta = { [21] = 4 }, sets = { [22] = "Resto" },
        off = { [23] = { pct = 4 } } })
    return ns
end

function T.test_shop_mark_is_the_upgrade_part_only()
    local ns = load()
    local O = ns.Overlay
    eq(O.ShopMark(20).text, "+3.2%", "levelling upgrade %")
    eq(O.ShopMark(21).text, "#2", "plan rank")
    eq(O.ShopMark(22), nil, "a gear-set piece is no shop mark")
    eq(O.ShopMark(23).off, true, "off-spec upgrade keeps its colour flag")
    eq(O.ShopMark(99), nil, "no upgrade")
    eq(O.ShopMark(nil), nil, "no id")
    ns.Settings.Set("shopMarks", false)
    eq(O.ShopMark(20), nil, "setting off: no mark")
end

function T.test_shop_prefix_for_market_rows()
    local ns = load()
    local s = ns.Overlay.ShopPrefix(20)
    assert(s:find("^|cff%x+%+3%.2%%|r $"), s)
    eq(ns.Overlay.ShopPrefix(99), "", "no mark: empty")
    ns.Settings.Set("shopMarks", false)
    eq(ns.Overlay.ShopPrefix(20), "", "setting off")
end

function T.test_merchant_rows_marked_and_cleared_when_off()
    local ns = load()
    local items = { 20, 99, 21 }
    _G.MERCHANT_ITEMS_PER_PAGE = 3
    _G.MerchantFrame = { page = 1, selectedTab = 1 }
    _G.GetMerchantItemID = function(i) return items[i] end
    for i = 1, 3 do _G["MerchantItem" .. i .. "ItemButton"] = button() end
    ns.Overlay.RefreshMerchant()
    eq(shownText(_G.MerchantItem1ItemButton), "+3.2%", "row 1"); eq(shownText(_G.MerchantItem2ItemButton), nil, "row 2 no upgrade")
    eq(shownText(_G.MerchantItem3ItemButton), "#2", "row 3 plan rank")
    ns.Settings.Set("shopMarks", false) -- clears now, not on the next page turn
    eq(shownText(_G.MerchantItem1ItemButton), nil, "cleared when off")
    ns.Settings.Set("shopMarks", true)
    eq(shownText(_G.MerchantItem1ItemButton), "+3.2%", "back on")
    _G.MerchantFrame.selectedTab = 2 -- buyback: nothing to buy, no marks
    ns.Overlay.RefreshMerchant()
    eq(shownText(_G.MerchantItem1ItemButton), nil, "buyback tab")
    for i = 1, 3 do _G["MerchantItem" .. i .. "ItemButton"] = nil end
    _G.MerchantFrame, _G.GetMerchantItemID = nil, nil
end

function T.test_blizzard_ah_cell_hook_probe()
    local ns = load()
    local hooks = {}
    _G.hooksecurefunc = function(t, k, f) if type(t) == "table" then hooks[k] = f end end
    eq(ns.Overlay.InstallAH(), "absent", "no Blizzard AH UI loaded")
    _G.AuctionHouseTableCellItemDisplayMixin = { Populate = function() end }
    eq(ns.Overlay.InstallAH(), "ok", "hooked")
    eq(ns.Overlay.InstallAH(), "ok", "once")
    local cell = button()
    hooks.Populate(cell, { itemKey = { itemID = 20 } })
    eq(shownText(cell), "+3.2%", "AH cell marked")
    hooks.Populate(cell, { itemKey = { itemID = 99 } }) -- the scroll list reuses cells
    eq(shownText(cell), nil, "reused cell cleared")
    hooks.Populate(cell, nil) -- odd rows never error
    _G.AuctionHouseTableCellItemDisplayMixin, _G.hooksecurefunc = nil, nil
end

function T.test_john_tools()
    local ns = load()
    ns.Overlay.RegisterTools()
    local items = { 20, 99 }
    _G.MERCHANT_ITEMS_PER_PAGE = 2
    _G.GetMerchantNumItems = function() return 2 end
    _G.GetMerchantItemID = function(i) return items[i] end
    local r = ns.Tools.Call("shop.marks", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.on, true); eq(r.r.n, 1, "one marked"); eq(r.r.items[1].i, 20); eq(r.r.items[1].t, "+3.2%")
    r = ns.Tools.Call("shop.mark", { item = 21 })
    assert(r.ok, tostring(r.err)); eq(r.r.t, "#2")
    eq(ns.Tools.Call("shop.mark", { item = 99 }).r.t, nil, "no upgrade")
    eq(ns.Tools.reg["shop.marks"].kind, "read"); eq(ns.Tools.reg["shop.mark"].kind, "read")
    -- the on/off switch is a declared setting, so settings.toggle (prepare: one click) covers it
    eq(ns.Settings.Defaults().shopMarks, true)
    _G.GetMerchantNumItems, _G.GetMerchantItemID = nil, nil
end

return T
