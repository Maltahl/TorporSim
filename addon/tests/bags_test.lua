-- F323: one TorporSim bag + bank window replaces Blizzard's container frames (Bags.lua). Post-hooks only, Blizzard's frames parked
-- under a hidden parent (Swap.Park, events kept) and back on toggle-off; game container buttons parented per bag id; no layout in
-- combat; bank half on a banker (BankFrame covered, never hidden); categories, search, sort, Butler tint + rank marks on our buttons.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ENUM = { Keyring = -1, Characterbanktab = -2, Backpack = 0, Bag_1 = 1, Bag_2 = 2, Bag_3 = 3, Bag_4 = 4, ReagentBag = 5 }
for i = 1, 9 do ENUM["CharacterBankTab_" .. i] = 5 + i end

-- a client with two container frames, the bag toggles, a bank frame, bags { [bag] = { item ids } } and slot counts
local function setup(o)
    o = o or {}
    Mock.reset()
    W.install({})
    local st = Mock.client(W)
    _G.Enum.BagIndex = ENUM
    _G.TorporSimDB, _G.TorporSimCharDB = o.db or {}, {}
    local said = {}
    _G.print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
    local sizes = o.sizes or { [0] = 16, [1] = 10, [5] = 4, [-1] = 6, [6] = 8, [7] = 8 }
    local bags = o.bags or { [0] = { 2589, 4865, 0, 818 }, [1] = { 6948 }, [5] = { 2447 }, [-1] = { 5396 }, [6] = { 4306 }, [7] = { 2772 } }
    st.items[2589] = { name = "Linen Cloth", quality = 1, classID = 7, type = "Trade Goods", subType = "Cloth", sell = 13 }
    st.items[4865] = { name = "Ruined Pelt", quality = 0, classID = 15, type = "Miscellaneous", subType = "Junk", sell = 25 }
    st.items[818] = { name = "Tigerseye", quality = 2, classID = 7, sell = 100 }
    st.items[6948] = { name = "Hearthstone", quality = 1, classID = 15, sell = 0 }
    st.items[2447] = { name = "Peacebloom", quality = 1, classID = 7, sell = 5 }
    st.items[5396] = { name = "Key to Searing Gorge", quality = 1, classID = 13, sell = 0 }
    st.items[4306] = { name = "Silk Cloth", quality = 1, classID = 7, sell = 150 }
    st.items[2772] = { name = "Iron Ore", quality = 1, classID = 7, sell = 150 }
    local CC = _G.C_Container
    CC.GetContainerNumSlots = function(bag) return sizes[bag] or 0 end
    CC.GetContainerItemInfo = function(bag, slot)
        local id = bags[bag] and bags[bag][slot]
        if id and id ~= 0 then return { stackCount = 1, itemID = id, hyperlink = st.link(id), quality = (st.items[id] or {}).quality or 1, iconFileID = 134400, isLocked = false } end
    end
    CC.GetContainerItemLink = function(bag, slot) local id = bags[bag] and bags[bag][slot]; return id and id ~= 0 and st.link(id) or nil end
    CC.GetContainerItemID = function(bag, slot) local id = bags[bag] and bags[bag][slot]; return id ~= 0 and id or nil end
    st.sorted = 0
    CC.SortBags = function() st.sorted = st.sorted + 1 end
    _G.GetKeyRingSize = function() return sizes[-1] end
    _G.C_NewItems = { IsNewItem = function(bag, slot) return (o.new or {})[bag * 100 + slot] or false end, RemoveNewItem = function() end, ClearAll = function() st.cleared = true end }
    st.closedBank = 0
    _G.C_Bank = { CloseBankFrame = function() st.closedBank = st.closedBank + 1; if _G.BankFrame:IsShown() then _G.BankFrame:Hide() end end }
    -- Blizzard's container frames and toggles (the real ones show/hide them; we only post-hook)
    _G.NUM_CONTAINER_FRAMES = 2
    for i = 1, 2 do local f = W.CreateFrame("Frame", "ContainerFrame" .. i, _G.UIParent); f:Hide(); f:RegisterEvent("BAG_UPDATE") end
    _G.BankFrame = W.CreateFrame("Frame", "BankFrame", _G.UIParent); _G.BankFrame:SetSize(386, 430); _G.BankFrame:SetPoint("TOPLEFT", 20, -100); _G.BankFrame:Hide()
    _G.OpenAllBags = function() _G.ContainerFrame1:Show(); _G.ContainerFrame2:Show() end
    _G.CloseAllBags = function() _G.ContainerFrame1:Hide(); _G.ContainerFrame2:Hide() end
    _G.ToggleAllBags = function() if _G.ContainerFrame1:IsShown() then _G.CloseAllBags() else _G.OpenAllBags() end end
    _G.ToggleBackpack = function() _G.ContainerFrame1:SetShown(not _G.ContainerFrame1:IsShown()) end
    _G.C_AddOns = { IsAddOnLoaded = function(n) return (o.addons or {})[n] or false end }
    if o.before then o.before(st) end
    local ns = Mock.load("Swap", "Tools", "Bags")
    W.Fire("PLAYER_LOGIN")
    return ns, st, said
end

function T.test_post_hooks_only_and_not_in_uispecialframes()
    local src = assert(io.open(Mock.addon_dir .. "/Bags.lua")):read("*a")
    for _, n in ipairs({ "OpenAllBags", "CloseAllBags", "ToggleAllBags", "ToggleBackpack", "OpenBackpack", "ToggleBag", "OpenBag", "CloseBag" }) do
        assert(not src:find("_G%." .. n .. "%s*="), n .. " replaced")
    end
    assert(not src:find("UISpecialFrames", 1, true), "never UISpecialFrames")
    assert(not src:find("UnregisterAllEvents", 1, true), "never strips Blizzard events")
    local ns = setup()
    assert(_G.TorporSimBagFrame, "window built"); eq(_G.TorporSimBagFrame:IsShown(), false, "closed at login")
    assert(ns.Swap.regs.bags and ns.Swap.regs.bank, "both registered with the swap helper (Settings > Windows)")
    clean()
end

function T.test_visibility_mirrors_blizzard_shown_state()
    setup()
    local f = _G.TorporSimBagFrame
    _G.OpenAllBags(); eq(f:IsShown(), true, "open all -> ours")
    _G.CloseAllBags(); eq(f:IsShown(), false, "close all -> ours closes")
    _G.ToggleBackpack(); eq(f:IsShown(), true, "the backpack alone also opens ours")
    _G.ToggleBackpack(); eq(f:IsShown(), false)
    _G.OpenAllBags(); f:Hide() -- our close button / Escape
    eq(_G.ContainerFrame1:IsShown(), false, "closing ours closes Blizzard's state (CloseAllBags)")
    clean()
end

function T.test_blizzard_frames_parked_events_kept_and_restored()
    local ns = setup()
    local cf = _G.ContainerFrame1
    assert(cf:GetParent() ~= _G.UIParent, "parked under a hidden parent"); eq(cf:GetParent():IsShown(), false)
    eq(cf:GetAlpha(), 0); eq(cf:IsEventRegistered("BAG_UPDATE"), true, "events kept")
    ns.Swap.SetUseBlizzard("bags", true)
    eq(cf:GetParent(), _G.UIParent, "back under UIParent"); eq(cf:GetAlpha(), 1)
    _G.OpenAllBags(); eq(_G.TorporSimBagFrame:IsShown(), false, "Blizzard's bags in use: ours stays shut")
    ns.Swap.SetUseBlizzard("bags", false)
    assert(cf:GetParent() ~= _G.UIParent, "parked again")
    clean()
end

function T.test_toggle_in_combat_deferred()
    local ns, _, said = setup()
    Mock.combat = true
    ns.Swap.SetUseBlizzard("bags", true)
    assert(_G.ContainerFrame1:GetParent() ~= _G.UIParent, "nothing moved in combat")
    assert(table.concat(said, "\n"):find("after combat", 1, true), "a note says when")
    Mock.combat = false
    W.Fire("PLAYER_REGEN_ENABLED")
    eq(_G.ContainerFrame1:GetParent(), _G.UIParent, "applied after combat")
    clean()
end

function T.test_buttons_parent_id_is_bag_and_slot()
    local ns = setup()
    _G.OpenAllBags()
    local b = ns.Bags.Button(1, 1)
    assert(b and b._containerItem, "the game's container item template")
    eq(b:GetID(), 1, "slot"); eq(b:GetParent():GetID(), 1, "bag id on the parent")
    eq(ns.Bags.Button(-1, 1):GetParent():GetID(), -1, "keyring holder")
    eq(ns.Bags.Button(5, 1):GetParent():GetID(), 5, "reagent bag 5")
    assert(ns.Bags.Button(1, 1):IsShown(), "Hearthstone shown")
    clean()
end

function T.test_pool_prefilled_out_of_combat_none_made_in_combat()
    local ns = setup()
    assert(ns.Bags.Button(0, 16), "backpack prefilled at login"); assert(ns.Bags.Button(-1, 6), "keyring sized from GetKeyRingSize")
    Mock.combat = true
    eq(ns.Bags.Button(3, 1, true), nil, "no secure button is made in combat")
    clean()
end

function T.test_no_layout_in_combat_queued()
    local ns, st = setup()
    _G.OpenAllBags()
    local b = ns.Bags.Button(0, 1)
    local _, _, _, x0, y0 = b:GetPoint(1)
    Mock.combat = true
    ns.Bags.cfg().view = "bag"
    ns.Bags.Draw()
    local _, _, _, x1, y1 = b:GetPoint(1)
    eq(x1, x0, "x frozen"); eq(y1, y0, "y frozen"); eq(ns.Bags.pendingLayout, true, "queued")
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(ns.Bags.pendingLayout, false, "laid out after combat")
    clean()
end

function T.test_categories_pure()
    local ns = setup()
    local C = ns.Bags.Category
    eq(C({ classID = 4 }), "equipment"); eq(C({ classID = 2 }), "equipment")
    eq(C({ classID = 0 }), "consumable"); eq(C({ classID = 7 }), "tradegoods"); eq(C({ classID = 9 }), "recipe")
    eq(C({ classID = 12 }), "quest"); eq(C({ classID = 13 }), "key"); eq(C({ classID = 15, keyring = true }), "key", "keyring")
    eq(C({ classID = 15, quality = 0, sell = 25 }), "junk", "grey with a price"); eq(C({ classID = 7, junk = true }), "junk", "junk list")
    eq(C({ classID = 15, hasLoot = true }), "container", "clams and lockboxes"); eq(C({ classID = 1 }), "container")
    eq(C({ classID = 6 }), "reagent", "ammo"); eq(C({ classID = 5 }), "reagent")
    eq(C({ classID = 4, new = true }), "new", "new first")
    eq(C({}), "other", "uncached: other for now")
    for _, c in ipairs(ns.Bags.CATS) do assert(type(c[2]) == "string") end
    clean()
end

function T.test_search_literal_and_tokens()
    local ns = setup()
    local M = ns.Bags.Match
    local x = { name = "Linen Cloth", type = "Trade Goods", subType = "Cloth", quality = 1, ilvl = 5, minLevel = 0, bindType = 0 }
    eq(M(x, ""), true); eq(M(x, "linen"), true); eq(M(x, "linen cloth"), true, "all words"); eq(M(x, "linen silk"), false)
    eq(M(x, "[%"), false, "pattern chars are literal, no error"); eq(M({ name = "[Old] 100%" }, "[old] 100%"), true)
    eq(M({ name = "Axe", ilvl = 30 }, "ilvl>=30"), true); eq(M({ name = "Axe", ilvl = 30 }, "ilvl<30"), false)
    eq(M({ name = "Axe", quality = 3 }, "q:rare"), true); eq(M({ name = "Axe", quality = 2 }, "q:3"), false)
    eq(M({ name = "Axe", bindType = 2 }, "boe"), true); eq(M({ name = "Axe", bindType = 1 }, "boe"), false)
    eq(M({ name = "Pelt", junk = true }, "junk"), true); eq(M({ name = "Ring", new = true }, "new"), true)
    clean()
end

function T.test_search_dims_non_matches_across_reagent_bag_and_keyring()
    local ns = setup()
    _G.OpenAllBags()
    ns.Bags.Search("peacebloom")
    eq(ns.Bags.Button(5, 1):GetAlpha(), 1, "reagent bag match"); eq(ns.Bags.Button(0, 1):GetAlpha(), 0.25, "linen dimmed")
    ns.Bags.Search("key to")
    eq(ns.Bags.Button(-1, 1):GetAlpha(), 1, "keyring searched")
    clean()
end

function T.test_bank_half_on_banker_and_close_once()
    local ns, st = setup()
    _G.BankFrame:Show()
    local f = _G.TorporSimBagFrame
    eq(f:IsShown(), true, "bank opens ours"); eq(ns.Bags.bank, true, "bank half")
    eq(_G.BankFrame:IsShown(), true, "BankFrame never hidden (its OnHide ends the session)"); eq(_G.BankFrame:GetAlpha(), 0, "covered")
    local b = ns.Bags.Button(6, 1)
    assert(b and b:IsShown(), "bank tab 1 slot shown"); eq(b:GetParent():GetID(), 6, "bank tab bag id")
    f:Hide()
    eq(st.closedBank, 1, "closing ours ends the bank session once"); eq(ns.Bags.bank, false, "bags only again")
    eq(_G.BankFrame:IsShown(), false)
    clean()
end

function T.test_switch_to_blizzard_bags_at_the_banker_gives_the_bank_back()
    local ns = setup()
    _G.BankFrame:Show()
    eq(_G.BankFrame:GetAlpha(), 0, "covered by ours")
    ns.Swap.Switch("bags") -- the "Blizzard" button on our window while at the banker
    eq(_G.TorporSimBagFrame:IsShown(), false, "ours closed")
    eq(_G.BankFrame:GetAlpha(), 1, "the game's bank visible again, not an invisible covered frame")
    eq(ns.Swap.regs.bank.shield and ns.Swap.regs.bank.shield:IsShown() or false, false, "no mouse shield left over it")
    eq(_G.BankFrame:IsShown(), true, "bank session kept"); eq(ns.Bags.bank, false)
    clean()
end

function T.test_bank_tabs_switch()
    local ns = setup()
    _G.BankFrame:Show()
    eq(ns.Bags.bankTab, 6)
    ns.Bags.ShowTab(7)
    eq(ns.Bags.Button(7, 1):IsShown(), true, "tab 2 shown"); eq(ns.Bags.Button(6, 1):IsShown(), false, "tab 1 hidden")
    clean()
end

function T.test_other_bag_addon_stands_down()
    local ns, _, said = setup({ addons = { Baganator = true } })
    eq(_G.ContainerFrame1:GetParent(), _G.UIParent, "Blizzard's frames left alone")
    _G.OpenAllBags(); eq(_G.TorporSimBagFrame and _G.TorporSimBagFrame:IsShown() or false, false, "ours stays shut")
    assert(table.concat(said, "\n"):find("Baganator", 1, true), "says which addon")
    eq(ns.Bags.active, false)
    clean()
end

function T.test_gamepad_mode_stands_down()
    -- gamepad mode = the gamepad interface style (what Blizzard's own bags switch on), and Settings > Windows says why
    local ns = setup({ before = function() _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end } end })
    eq(_G.ContainerFrame1:GetParent(), _G.UIParent); eq(ns.Bags.active, false)
    eq(ns.Swap.Reason("bags"), "Gamepad mode: using the game's bags"); eq(ns.Swap.Reason("bank"), "Gamepad mode: using the game's bags")
    clean()
end

-- 4.20.1 (owner's Forever client): gamepad support on, the mouse in use; Blizzard opens ContainerFrameCombinedBags plus the keyring as its
-- own small frame (ContainerFrame7). Ours must take over with both bag settings, and the bank with it.
local function forever(combined)
    return function()
        _G.C_GamePad = { IsEnabled = function() return true end }
        _G.GetCVarBool = function(k) return k == "GamePadEnable" end
        _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 0 end } -- Enum.InputDeviceInterfaceType.Mkb
        _G.NUM_CONTAINER_FRAMES = 7
        for i = 3, 7 do local f = W.CreateFrame("Frame", "ContainerFrame" .. i, _G.UIParent); f:Hide() end
        local cb = W.CreateFrame("Frame", "ContainerFrameCombinedBags", _G.UIParent); cb:SetSize(400, 300); cb:SetPoint("BOTTOMRIGHT", -20, 80); cb:Hide()
        local function frames() if combined then return { cb, _G.ContainerFrame7 } end; local t = {}; for i = 1, 5 do t[i] = _G["ContainerFrame" .. i] end; t[6] = _G.ContainerFrame7; return t end
        _G.OpenAllBags = function() for _, f in ipairs(frames()) do f:Show() end end
        _G.CloseAllBags = function() for _, f in ipairs(frames()) do f:Hide() end end
        _G.ToggleAllBags = function() if frames()[1]:IsShown() then _G.CloseAllBags() else _G.OpenAllBags() end end
    end
end
for _, combined in ipairs({ true, false }) do
    T["test_forever_mouse_player_with_gamepad_support_gets_ours_" .. (combined and "combined" or "separate")] = function()
        local ns = setup({ before = forever(combined) })
        eq(ns.Bags.active, true, "not stood down: the mouse interface style is in use")
        eq(ns.Swap.Reason("bags"), nil, "no stand-down reason")
        _G.ToggleAllBags()
        for _, n in ipairs({ "ContainerFrameCombinedBags", "ContainerFrame1", "ContainerFrame7" }) do
            eq(_G[n]:IsVisible(), false, n .. " not on screen (no stray Blizzard bag frame)")
        end
        eq(_G.TorporSimBagFrame:IsShown(), true, "ours open")
        _G.BankFrame:Show()
        eq(_G.BankFrame:GetAlpha(), 0, "bank covered by ours"); eq(ns.Bags.bank, true)
        clean()
    end
end

function T.test_butler_tint_and_rank_marks_on_our_buttons()
    local ns = setup({ db = { ui = { bags = true } } }) -- "Mark in bags" on: the same setting as on Blizzard's bags
    local tinted, marked = {}, {}
    ns.Butler = { TintOf = function(id) return id == 4865 and { 1, 0.7, 0.2, 0.3 } or nil end, TintButton = function(btn, c) tinted[btn] = c end }
    ns.Overlay = { BagMark = function(id) return id == 818 and { text = "#1" } or nil end, PaintBag = function(btn, m) marked[btn] = m end }
    _G.OpenAllBags()
    assert(tinted[ns.Bags.Button(0, 2)], "Ruined Pelt tinted on our button"); eq(tinted[ns.Bags.Button(0, 1)], nil, "Linen untinted")
    eq(marked[ns.Bags.Button(0, 4)].text, "#1", "rank mark on our button")
    clean()
end

function T.test_sort_out_of_combat_only()
    local ns, st, said = setup()
    ns.Bags.Sort(); eq(st.sorted, 1, "C_Container.SortBags")
    Mock.combat = true
    ns.Bags.Sort(); eq(st.sorted, 1, "not in combat")
    assert(table.concat(said, "\n"):find("combat", 1, true))
    clean()
end

function T.test_new_items_category_and_cleared_on_close()
    local ns, st = setup({ new = { [1] = true } }) -- bag 0 slot 1
    _G.OpenAllBags()
    eq(ns.Bags.Slot(0, 1).cat, "new")
    _G.CloseAllBags()
    eq(st.cleared, true, "C_NewItems.ClearAll on close")
    clean()
end

function T.test_space_counts_by_family()
    local ns = setup()
    local s = ns.Bags.Space()
    eq(s.free, 26 - 4, "plain bags 0-4"); eq(s.total, 26)
    eq(s.reagentFree, 3); eq(s.reagentTotal, 4); eq(s.keys, 1)
    clean()
end

function T.test_john_tools()
    local ns = setup()
    _G.OpenAllBags()
    local R = ns.Tools.reg
    for _, n in ipairs({ "bags.find", "bags.space", "bags.show", "bags.prepare_sort", "bags.switch_window" }) do assert(R[n], n) end
    local r = R["bags.find"].run({ q = "cloth" })
    eq(r.n, 1, "linen in bags (bank not open: not searched)"); eq(r.items[1].i, 2589)
    eq(R["bags.space"].run({}).free, 22)
    local p = R["bags.prepare_sort"].run({})
    assert(p.label and type(p.click) == "function", "a button the player clicks")
    clean()
end

return T
