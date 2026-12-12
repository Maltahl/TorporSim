-- 4.20 forever-fixes (F400, F401): WoW Forever has no DoTradeSkill / GetTradeSkill* and no classic auction browse API
-- (QueryAuctionItems, CanSendAuctionQuery, GetAuctionItemInfo, GetNumAuctionItems, AUCTION_ITEM_LIST_UPDATE, AUCTION_OWNED_LIST_UPDATE).
-- The fake client here keeps the legacy globals defined so a call to one shows up; the real client has none of them.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function quiet(f) local p = _G.print; local said = {}; _G.print = function(s) said[#said + 1] = s end; local ok, e = pcall(f); _G.print = p; assert(ok, e); return said end
local LEGACY = { "DoTradeSkill", "SelectTradeSkill", "TradeSkillFrame_SetSelection", "GetNumTradeSkills", "GetTradeSkillLine", "GetTradeSkillInfo",
    "QueryAuctionItems", "CanSendAuctionQuery", "GetAuctionItemInfo", "GetNumAuctionItems" }
local called
local function legacyTrap() called = {}; for _, k in ipairs(LEGACY) do _G[k] = function() called[#called + 1] = k; return 1, 1 end end end
local C_ITEM = _G.C_Item
local function clear() for _, k in ipairs(LEGACY) do _G[k] = nil end; _G.C_TradeSkillUI, _G.C_AuctionHouse, _G.C_Item = nil, nil, C_ITEM end

-- a Forever profession window: one learned recipe (spell 100 -> item 1000, 2 of item 7 each, 6 in the bags)
local function forever(craft)
    _G.C_Item = { GetItemInfo = function(id) return "Item" .. id end, GetItemCount = function(id) return id == 7 and 6 or 0 end }
    _G.C_TradeSkillUI = {
        IsTradeSkillReady = function() return true end,
        GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 50, maxSkillLevel = 75 } end,
        GetAllRecipeIDs = function() return { 100 } end,
        GetRecipeInfo = function(id) return { name = "Elixir", learned = true, relativeDifficulty = 0 } end,
        GetRecipeSchematic = function() return { outputItemID = 1000, quantityMin = 1, reagentSlotSchematics = { { quantityRequired = 2, reagents = { { itemID = 7 } } } } } end,
        CraftRecipe = craft,
    }
end
local function queueNs()
    Mock.reset({ name = "Maltahl" })
    _G.InCombatLockdown = function() return false end
    _G.TorporSimCharDB = { queue = { items = { { spellId = 100, itemId = 1000, name = "Elixir", qty = 5 } } } }
    return Mock.load("Json", "Import", "Queue")
end

---------------------------------------------------------------- F400: the craft queue on C_TradeSkillUI only
function T.test_compat_never_calls_the_classic_trade_skill_api()
    Mock.reset(); clear()
    local CP = Mock.load().Compat
    legacyTrap()
    eq(CP.Craft(100, 1), false, "no C_TradeSkillUI: nothing crafts")
    eq(CP.Select(100), false, "no C_TradeSkillUI: nothing selects")
    eq(CP.TradeSkill(), nil, "no C_TradeSkillUI: no window")
    eq(#called, 0, "legacy calls: " .. table.concat(called, ","))
    clear()
end

function T.test_craft_next_is_one_craftrecipe_batch_per_click()
    local ns = queueNs(); clear(); legacyTrap()
    local calls = {}
    forever(function(id, n) calls[#calls + 1] = { id, n } end)
    assert(ns.Queue.CraftNext())
    eq(#calls, 1, "one batch"); eq(calls[1][1], 100); eq(calls[1][2], 3, "min(6/2, qty 5)")
    eq(#called, 0, "legacy calls: " .. table.concat(called, ","))
    clear()
end

function T.test_craft_next_refused_says_cannot_craft_here()
    local ns = queueNs(); clear()
    forever(function() error("Interface action failed because of an AddOn") end)
    eq(ns.Queue.CraftNext(), false)
    eq(ns.Queue.blocked, "Cannot craft here", "a refused craft is a message, not a Lua error")
    clear()
end

---------------------------------------------------------------- F401: no classic auction browse
function T.test_ah_scan_has_no_classic_mode()
    Mock.reset(); clear()
    _G.time = function() return 1765000000 end
    local ns = Mock.load("Json", "Export", "Import", "Professions", "AH")
    legacyTrap()
    local A = ns.AH
    A.OnEvent("AUCTION_HOUSE_SHOW")
    local ok = A.Ready()
    eq(ok, false, "only C_AuctionHouse scans")
    quiet(function() A.Start(); A.OnEvent("AUCTION_ITEM_LIST_UPDATE") end)
    eq(A.Running(), false)
    eq(#called, 0, "legacy calls: " .. table.concat(called, ","))
    clear()
end

function T.test_shop_next_never_types_into_blizzards_search_bar()
    Mock.reset(); clear()
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Settings", "AH", "Market", "PriceRule", "AuctionTools")
    _G.CreateFrame = cf
    local A, sent = ns.AuctionTools, nil
    ns.Browse = nil
    _G.AuctionHouseFrame = { SearchBar = { SearchBox = { SetText = function() error("Blizzard's search bar") end }, StartSearch = function() error("Blizzard's search bar") end } }
    _G.C_AuctionHouse = { SendBrowseQuery = function(q) sent = q end }
    A.ShopList = function() return { "Linen Cloth" } end
    quiet(function() A.ShopNext() end)
    eq(sent and sent.searchString, "Linen Cloth", "throttled C_AuctionHouse browse")
    _G.AuctionHouseFrame = nil; clear()
end

-- no module code names an API Forever lacks (Dump.lua and UI.lua probe lists name them on purpose: they test for absence)
function T.test_no_module_uses_an_absent_api()
    local dir = Mock.addon_dir
    local p = io.popen('ls "' .. dir .. '"/*.lua')
    local bad = {}
    for f in p:lines() do
        local base = f:match("([^/]+)%.lua$")
        if base ~= "Dump" and base ~= "UI" then
            local n = 0
            for line in io.lines(f) do
                n = n + 1
                local code = line:gsub("%-%-.*$", "")
                for _, k in ipairs({ "DoTradeSkill", "SelectTradeSkill", "GetTradeSkillIcon", "QueryAuctionItems", "CanSendAuctionQuery", "GetAuctionItemInfo",
                    "GetNumAuctionItems", "AUCTION_ITEM_LIST_UPDATE", "AUCTION_OWNED_LIST_UPDATE" }) do
                    if code:find(k, 1, true) then bad[#bad + 1] = base .. ":" .. n .. " " .. k end
                end
            end
        end
    end
    p:close()
    eq(#bad, 0, table.concat(bad, "; "))
end

return T
