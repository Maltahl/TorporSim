-- TorporSim: one bag + bank window that replaces Blizzard's container frames (F323; clean-room specs bank-window.md and
-- bank-categories-search.md). Taint rules: the bag toggles are post-hooked (hooksecurefunc), never replaced; Blizzard's container
-- frames are parked under a hidden parent by the swap helper (Swap.Park, F306) with their events kept, and back on toggle-off;
-- BankFrame is covered (Swap "cover": alpha 0 + mouse shield), never hidden (its OnHide ends the bank session). Item buttons are the
-- game's ContainerFrameItemButtonTemplate, parented per bag (holder id = bag id, button id = slot), so the game's own click handler
-- uses, equips, sells, mails and banks with no addon code in the click path. Buttons are only made, moved or shown out of combat
-- (pool pre-filled at login); in combat the window still shows/hides and repaints, the layout waits for PLAYER_REGEN_ENABLED.
-- Stands down in gamepad mode and when another bag addon is loaded. Settings > Windows: "Use Blizzard's bags" / "... bank".
-- Butler's disposition tint (F085) and Overlay's rank marks (F247) draw on our buttons. John tools (F300) at the bottom.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Bg = { active = false, bank = false, pendingLayout = false, query = "" }
ns.Bags = Bg
Bg.KEY, Bg.BANK_KEY = "bags", "bank"

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function low(s) return type(s) == "string" and s:lower() or "" end
local function enum(k) local E = _G.Enum; local g = type(E) == "table" and E.BagIndex; return type(g) == "table" and num(g[k]) or nil end
local function CC() return _G.C_Container or {} end
local function itemInfo(x) local CP = ns.Compat; if CP and CP.ItemInfo then return CP.ItemInfo(x) end end

function Bg.cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.bags) ~= "table" then d.bags = {} end
    return d.bags
end
local function ui(k, default) local d = _G.TorporSimDB; local v = type(d) == "table" and type(d.ui) == "table" and d.ui[k]; if v == nil then return default end return v end

---------------------------------------------------------------- categories and search (pure)
Bg.CATS = { { "new", "New" }, { "junk", "Junk" }, { "quest", "Quest" }, { "equipment", "Equipment" }, { "consumable", "Consumables" },
    { "tradegoods", "Trade goods" }, { "recipe", "Recipes" }, { "reagent", "Reagents" }, { "key", "Keys" },
    { "container", "Containers" }, { "other", "Other" }, { "empty", "Empty" } }
local CLASS = { [0] = "consumable", [1] = "container", [2] = "equipment", [4] = "equipment", [5] = "reagent", [6] = "reagent", [7] = "tradegoods",
    [9] = "recipe", [11] = "container", [12] = "quest", [13] = "key" }
-- x: { classID, quality, sell, new, junk, keyring, hasLoot, quest } -> category key; first match wins. No class yet (uncached) -> other
function Bg.Category(x)
    if x.new then return "new" end
    if x.keyring or x.classID == 13 then return "key" end
    if x.quest or x.classID == 12 then return "quest" end
    if x.junk or (x.quality == 0 and (num(x.sell) or 0) > 0) then return "junk" end
    if x.hasLoot then return "container" end
    return CLASS[x.classID] or "other"
end

local QUALITY = { poor = 0, common = 1, uncommon = 2, rare = 3, epic = 4, legendary = 5 }
local QNAME = {}
for k, v in pairs(QUALITY) do QNAME[v] = k end
local function cmp(a, op, b)
    if not (a and b) then return false end
    if op == ">=" then return a >= b elseif op == "<=" then return a <= b elseif op == ">" then return a > b elseif op == "<" then return a < b end
    return a == b
end
local function word(x, w)
    local field, op, n = w:match("^(i?lvl)([<>]=?)(%d+)$")
    if not field then field, op, n = w:match("^(i?lvl)(=)(%d+)$") end
    if field then return cmp(num(field == "ilvl" and x.ilvl or x.minLevel), op, num(n)) end
    local q = w:match("^q:(%w+)$")
    if q then return x.quality == (num(q) or QUALITY[q]) end
    if w == "boe" then return x.bindType == 2 and not x.bound end
    if w == "bop" then return x.bindType == 1 end
    if w == "soulbound" then return x.bound and true or false end
    if w == "junk" then return Bg.Category({ junk = x.junk, quality = x.quality, sell = x.sell }) == "junk" end
    if w == "new" then return x.new and true or false end
    if w == "quest" then return (x.quest or x.classID == 12) and true or false end
    local slot = x.equipLoc and _G[x.equipLoc]
    local hay = table.concat({ low(x.name), low(x.type), low(x.subType), low(type(slot) == "string" and slot or ""), QNAME[x.quality] or "" }, " ")
    return hay:find(w, 1, true) ~= nil -- plain find: "[" or "%" never errors
end
-- every word must match (plain lowercase substring or a token: ilvl>=N, lvl<=N, q:rare|q:3, boe, bop, soulbound, junk, new, quest)
function Bg.Match(x, q)
    for w in low(q):gmatch("%S+") do if not word(x, w) then return false end end
    return true
end

---------------------------------------------------------------- what to stand down for
Bg.OTHER = { "Baganator", "Bagnon", "ArkInventory", "AdiBags", "OneBag3", "Baggins", "ClassicUIForever_Bags" }
function Bg.StandDown()
    local GP = _G.C_GamePad
    if (GP and GP.IsEnabled and pc(GP.IsEnabled)) or pc(_G.GetCVarBool, "GamePadEnable") then return L["Gamepad mode: using the game's bags"] end
    local A = _G.C_AddOns
    local loaded = (A and A.IsAddOnLoaded) or _G.IsAddOnLoaded
    for _, n in ipairs(Bg.OTHER) do
        if pc(loaded, n) then return string.format(L["Another bag addon is active: %s. Turn it off to use TorporSim bags."], n) end
    end
end

---------------------------------------------------------------- reading the slots (one record per slot, reused)
local recs = {}
local function bagIDs() local t = {}; for _, b in ipairs(ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }) do t[#t + 1] = b end; return t end
local function keyring() return enum("Keyring") end
-- the character bank tabs (6-14 on Forever; account tabs ignored), only those with slots
function Bg.BankIDs()
    local t = {}
    for i = 1, 9 do
        local b = enum("CharacterBankTab_" .. i)
        if not b then break end
        if (num(pc(CC().GetContainerNumSlots, b)) or 0) > 0 then t[#t + 1] = b end
    end
    return t
end
local function slots(bag)
    if bag == keyring() and type(_G.GetKeyRingSize) == "function" then return num(pc(_G.GetKeyRingSize)) or 0 end
    return num(pc(CC().GetContainerNumSlots, bag)) or 0
end
local function junkList() local S = ns.Sell; local d = S and S.AutoDB and pc(S.AutoDB); return type(d) == "table" and type(d.junk) == "table" and d.junk or {} end
function Bg.Slot(bag, slot) return recs[bag] and recs[bag][slot] end
function Bg.ReadBag(bag, junk)
    local n = slots(bag)
    local t = recs[bag] or {}
    recs[bag] = t
    for s = 1, n do
        local r = t[s] or { bag = bag, slot = s }
        t[s] = r
        local d = pc(CC().GetContainerItemInfo, bag, s)
        local id = type(d) == "table" and num(d.itemID)
        r.id, r.link, r.count, r.icon, r.locked, r.bound, r.hasLoot = id, id and d.hyperlink, id and (num(d.stackCount) or 1), id and d.iconFileID, id and d.isLocked, id and d.isBound, id and d.hasLoot
        r.name, r.type, r.subType, r.equipLoc, r.ilvl, r.minLevel, r.sell, r.classID, r.bindType = nil, nil, nil, nil, nil, nil, nil, nil, nil
        r.quality = id and num(d.quality)
        if id then
            local name, _, q, il, ml, ty, sub, _, eq, ic, sell, cls, _, bind = itemInfo(r.link or id)
            r.name, r.type, r.subType, r.equipLoc, r.ilvl, r.minLevel, r.sell, r.classID, r.bindType = name, ty, sub, eq, num(il), num(ml), num(sell), num(cls), num(bind)
            r.quality, r.icon = r.quality or num(q), r.icon or ic
            if not name then pc(ns.Compat and ns.Compat.RequestItem, id) end
        end
        r.keyring = bag == keyring()
        r.new = id and bag >= 0 and bag <= 5 and pc(_G.C_NewItems and _G.C_NewItems.IsNewItem, bag, s) and true or false
        r.junk = id and junk[id] and true or false
        r.cat = id and Bg.Category(r) or "empty"
    end
    for s = n + 1, #t do t[s] = nil end
    return t, n
end
-- the ids shown: carried bags + keyring, and the bank tabs while the bank is open
function Bg.IDs(withBank)
    local t = bagIDs()
    local k = keyring()
    if k then t[#t + 1] = k end
    if withBank then for _, b in ipairs(Bg.BankIDs()) do t[#t + 1] = b end end
    return t
end
function Bg.Read()
    local junk = junkList()
    for _, b in ipairs(Bg.IDs(Bg.bank)) do Bg.ReadBag(b, junk) end
end

-- free plain slots of bags 0-4, the reagent bag separately, items on the keyring
function Bg.Space()
    local s, rb, k = { free = 0, total = 0, reagentFree = 0, reagentTotal = 0, keys = 0 }, enum("ReagentBag"), keyring()
    for _, b in ipairs(bagIDs()) do
        for sl = 1, slots(b) do
            local used = pc(CC().GetContainerItemID, b, sl) ~= nil
            if b == rb then s.reagentTotal = s.reagentTotal + 1; if not used then s.reagentFree = s.reagentFree + 1 end
            else s.total = s.total + 1; if not used then s.free = s.free + 1 end end
        end
    end
    if k then for sl = 1, slots(k) do if pc(CC().GetContainerItemID, k, sl) then s.keys = s.keys + 1 end end end
    return s
end

---------------------------------------------------------------- F362 "Send to <alt>" (spec alts-views 4.6)
-- Alt+right-click on an item (a HookScript after the game's own click, which still runs; never a replaced handler) lists the alts that need
-- the item for a queued craft, a skill-up or its mail mark; a choice records one Transfer job (the mailbox pre-fills one letter per click).
-- Needs the game's context-menu API (MenuUtil or EasyMenu); with neither it plans the first suggestion and says so.
function Bg.ShortcutEntries(id)
    local X, out = ns.Transfer, {}
    if not X or not X.Mailable(X.Facts(id)) then return out end
    for _, g in ipairs(pc(X.SuggestFor, id) or {}) do
        out[#out + 1] = { text = string.format(L["Send to %s (%s)"], g.name, L[X.SHORTCUT_WHY[(g.why:match("^[^,]+"))] or g.why]),
            func = function()
                local j, why = X.SendTo(X.DB(), { item = id, qty = g.qty, from = X.Me(), to = g.key, at = pc(_G.time) }, X.Facts(id), X.Chars())
                if j and not why then say(string.format(L["Planned: %.0f to %s. Open a mailbox and press Prepare mail."], g.qty, g.name))
                else say(why or L["Already planned"]) end
            end }
    end
    return out
end
-- -> "menu" | "planned" | "none"
function Bg.SendToMenu(owner, id)
    local e = Bg.ShortcutEntries(id)
    if #e == 0 then say(L["No other character needs this."]); return "none" end
    local MU = _G.MenuUtil
    if type(MU) == "table" and MU.CreateContextMenu and owner then
        if pcall(MU.CreateContextMenu, owner, function(_, root)
            for _, x in ipairs(e) do root:CreateButton(x.text, x.func) end
        end) then return "menu" end
    end
    if type(_G.EasyMenu) == "function" and type(_G.CreateFrame) == "function" and owner then
        local list = { { text = L["Send to..."], isTitle = true, notCheckable = true } }
        for _, x in ipairs(e) do list[#list + 1] = { text = x.text, func = x.func, notCheckable = true } end
        local ok, host = pcall(_G.CreateFrame, "Frame", "TorporSimBagSendMenu", _G.UIParent, "UIDropDownMenuTemplate")
        if ok and pcall(_G.EasyMenu, list, host, "cursor", 0, 0, "MENU") then return "menu" end
    end
    e[1].func()
    return "planned"
end

---------------------------------------------------------------- buttons (secure template; made out of combat only)
local holders, buttons = {}, {}
Bg.buttons = buttons
local function holder(bag)
    if not holders[bag] then
        local h = _G.CreateFrame("Frame", nil, Bg.frame)
        h:SetID(bag); h:SetAllPoints(Bg.frame)
        holders[bag] = h
    end
    return holders[bag]
end
-- -> the button for bag/slot; make = true creates it when missing (never in combat: a button made in combat is tainted)
function Bg.Button(bag, slot, make)
    local t = buttons[bag]
    local b = t and t[slot]
    if b or not make or combat() or not Bg.frame then return b end
    local name = "TorporSimBagItem" .. (bag + 100) .. "_" .. slot
    local ok, nb = pcall(_G.CreateFrame, "ItemButton", name, holder(bag), "ContainerFrameItemButtonTemplate")
    if not ok then ok, nb = pcall(_G.CreateFrame, "Button", name, holder(bag), "ContainerFrameItemButtonTemplate") end
    if not ok then return nil end
    nb:SetID(slot); nb:Hide()
    nb.tsBg = nb:CreateTexture(nil, "BACKGROUND"); nb.tsBg:SetAllPoints(nb); nb.tsBg:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
    nb.tsNew = nb:CreateTexture(nil, "OVERLAY"); nb.tsNew:SetAllPoints(nb); nb.tsNew:SetColorTexture(0.94, 0.73, 0.22, 0.25); nb.tsNew:Hide()
    nb.tsFree = nb:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); nb.tsFree:SetPoint("CENTER"); nb.tsFree:Hide()
    if nb.HookScript then
        nb:HookScript("OnEnter", function(self)
            local r = Bg.Slot(bag, self:GetID())
            if r and r.new then r.new = false; self.tsNew:Hide(); pc(_G.C_NewItems and _G.C_NewItems.RemoveNewItem, bag, self:GetID()) end
        end)
        nb:HookScript("OnClick", function(self, btn)
            if btn ~= "RightButton" or combat() or not pc(_G.IsAltKeyDown) then return end
            local r = Bg.Slot(bag, self:GetID())
            if r and r.id then Bg.SendToMenu(self, r.id) end
        end)
    end
    buttons[bag] = t or {}
    buttons[bag][slot] = nb
    return nb
end
function Bg.Prefill(ids)
    if combat() then return end
    for _, b in ipairs(ids or Bg.IDs(false)) do for s = 1, slots(b) do Bg.Button(b, s, true) end end
end

local function paint(btn, r, freeText)
    local icon = r and r.id and (r.icon or 134400) or nil
    if type(_G.SetItemButtonTexture) == "function" then pc(_G.SetItemButtonTexture, btn, icon) elseif btn.icon then btn.icon:SetTexture(icon) end
    local n = r and r.id and r.count or 0
    if type(_G.SetItemButtonCount) == "function" then pc(_G.SetItemButtonCount, btn, n)
    elseif btn.Count then btn.Count:SetText(n > 1 and tostring(n) or "") end
    if type(_G.SetItemButtonDesaturated) == "function" then pc(_G.SetItemButtonDesaturated, btn, r and r.locked) end
    if type(_G.SetItemButtonQuality) == "function" then pc(_G.SetItemButtonQuality, btn, r and r.quality, r and r.link) end
    if r and r.new then btn.tsNew:Show() else btn.tsNew:Hide() end
    if freeText then btn.tsFree:SetText(freeText); btn.tsFree:Show() else btn.tsFree:Hide() end
    -- F085 tint and F247 marks: the same sources and settings as on Blizzard's bags
    local B, O, id = ns.Butler, ns.Overlay, r and r.id
    if B and B.TintButton then pc(B.TintButton, btn, id and B.TintOf and pc(B.TintOf, id) or nil) end
    if O and O.PaintBag then pc(O.PaintBag, btn, id and ui("bags", false) and O.BagMark and pc(O.BagMark, id, r.link) or nil) end
    btn:SetAlpha((not id or Bg.query == "" or Bg.Match(r, Bg.query)) and 1 or 0.25)
end

---------------------------------------------------------------- layout
Bg.STEP, Bg.PAD, Bg.TOP = 41, 10, 74
local heads = {}
local function head(i)
    if not heads[i] then local Th = ns.Theme; heads[i] = Th and Th.Heading(Bg.frame, "", 11) or Bg.frame:CreateFontString(nil, "OVERLAY", "GameFontNormal") end
    return heads[i]
end
local CATN = {}
for i, c in ipairs(Bg.CATS) do CATN[c[1]] = i end
local function byQuality(a, b)
    if (a.quality or 0) ~= (b.quality or 0) then return (a.quality or 0) > (b.quality or 0) end
    if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
    if a.bag ~= b.bag then return a.bag < b.bag end
    return a.slot < b.slot
end
-- ids -> sections { { label, list = { rec | { rec, free = n } } } } in category order (or per bag in bag view)
function Bg.Sections(ids, view)
    local out = {}
    if view == "bag" then
        for _, b in ipairs(ids) do
            local t = recs[b]
            if t and #t > 0 then
                local list = {}
                for _, r in ipairs(t) do list[#list + 1] = r end
                out[#out + 1] = { label = b == keyring() and L["Keyring"] or b == enum("ReagentBag") and L["Reagent bag"] or b == 0 and L["Backpack"] or b > 5 and string.format(L["Bank tab %.0f"], b - 5) or string.format(L["Bag %.0f"], b), list = list }
            end
        end
        return out
    end
    local groups, free = {}, {}
    local rb = enum("ReagentBag")
    for _, b in ipairs(ids) do
        for _, r in ipairs(recs[b] or {}) do
            if r.id then groups[r.cat] = groups[r.cat] or {}; table.insert(groups[r.cat], r)
            elseif not r.keyring then -- one tile per bag family (plain, reagent bag), the first free slot, with a count
                local fam = b == rb and "reagent" or "plain"
                local e = free[fam]
                if e then e.free = e.free + 1 else free[fam] = { r, free = 1 }; free[#free + 1] = free[fam] end
            end
        end
    end
    for _, c in ipairs(Bg.CATS) do
        local g = c[1] == "empty" and free or groups[c[1]]
        if g and #g > 0 then
            if c[1] ~= "empty" then table.sort(g, byQuality) end
            out[#out + 1] = { label = c[1] == "empty" and L[c[2]] or (L[c[2]] .. " (" .. #g .. ")"), list = g }
        end
    end
    return out
end

local placed = {}
-- place one half's sections from x, y in a grid gridW wide: a section that fits one row shares the line with the next ones
-- (Baganator-style flow, at least 3 cells wide so the header reads); -> the lowest y used
local function place(sections, x, y, cols, hi)
    local gridW = cols * Bg.STEP - 4
    local cx, lineRows = 0, 0
    local function newLine() if cx > 0 then y = y - 16 - lineRows * Bg.STEP - 6; cx, lineRows = 0, 0 end end
    for _, s in ipairs(sections) do
        local n = #s.list
        local rows, w = math.ceil(n / cols), math.max(math.min(n, cols), 3)
        if rows > 1 or cx + w * Bg.STEP - 4 > gridW then newLine() end
        hi = hi + 1
        local h = head(hi)
        h:ClearAllPoints(); h:SetPoint("TOPLEFT", Bg.frame, "TOPLEFT", x + cx, y); h:SetWidth(w * Bg.STEP - 4); h:SetWordWrap(false)
        h:SetText(s.label); h:Show()
        for i, e in ipairs(s.list) do
            local r = e.bag and e or e[1]
            local btn = Bg.Button(r.bag, r.slot, true)
            if btn then
                btn:ClearAllPoints()
                btn:SetPoint("TOPLEFT", Bg.frame, "TOPLEFT", x + cx + ((i - 1) % cols) * Bg.STEP, y - 16 - math.floor((i - 1) / cols) * Bg.STEP)
                btn:Show()
                placed[btn] = e.free and tostring(e.free) or false
            end
        end
        lineRows = math.max(lineRows, rows)
        if rows > 1 then cx = gridW + 1 else cx = cx + w * Bg.STEP + 8 end
        if rows > 1 then newLine() end
    end
    newLine()
    return y, hi
end

function Bg.Draw()
    local f = Bg.frame
    if not f then return end
    Bg.Read()
    local cfg = Bg.cfg()
    local cols, view = num(cfg.cols) or 10, cfg.view == "bag" and "bag" or "cat"
    if combat() then -- repaint what is placed; moving secure buttons waits for the end of combat
        Bg.pendingLayout = true
        for btn, free in pairs(placed) do local r = Bg.Slot(btn:GetParent():GetID(), btn:GetID()); paint(btn, r, free or nil) end
        Bg.Header()
        return
    end
    Bg.pendingLayout = false
    for btn in pairs(placed) do btn:Hide() end
    placed = {}
    for _, h in ipairs(heads) do h:Hide() end
    local gridW = cols * Bg.STEP - 4
    local x, hi, low_ = Bg.PAD, 0, -Bg.TOP
    if Bg.bank then
        local tab = Bg.bankTab
        local y
        y, hi = place(Bg.Sections({ tab }, view), x, -Bg.TOP, cols, hi)
        low_ = math.min(low_, y)
        x = x + gridW + 2 * Bg.PAD
    end
    local ids = Bg.IDs(false)
    local y
    y, hi = place(Bg.Sections(ids, view), x, -Bg.TOP, cols, hi)
    low_ = math.min(low_, y)
    for btn, free in pairs(placed) do paint(btn, Bg.Slot(btn:GetParent():GetID(), btn:GetID()), free or nil) end
    f:SetSize(x + gridW + Bg.PAD, -low_ + Bg.PAD)
    Bg.Header(x)
end

-- the bag half's header row sits over the bag half; bank tab buttons over the bank half
function Bg.Header(x)
    local f = Bg.frame
    if not f then return end
    local Th = ns.Theme
    if x then
        f.title:ClearAllPoints(); f.title:SetPoint("TOPLEFT", f, "TOPLEFT", x, -10)
        f.search:ClearAllPoints(); f.search:SetPoint("TOPLEFT", f, "TOPLEFT", x + 4, -40)
    end
    local s = Bg.Space()
    local parts = { string.format(L["%.0f/%.0f free"], s.free, s.total) }
    if s.reagentTotal > 0 then parts[#parts + 1] = string.format(L["reagents %.0f/%.0f"], s.reagentFree, s.reagentTotal) end
    if s.keys > 0 then parts[#parts + 1] = string.format(L["keys %.0f"], s.keys) end
    f.free:SetText(table.concat(parts, " · "))
    f.money:SetText(Th and Th.Coin and Th.Coin(num(pc(_G.GetMoney)) or 0) or "")
    f.viewBtn:SetText(Bg.cfg().view == "bag" and L["Categories"] or L["Bag order"])
    for _, b in ipairs(f.tabs) do b:Hide() end
    if Bg.bank and x then
        local tx = Bg.PAD
        for i, bag in ipairs(Bg.BankIDs()) do
            local b = f.tabs[i]
            if not b then
                b = Th.Button(f, "", 52, function(self) Bg.ShowTab(self.bag) end, false, 20)
                f.tabs[i] = b
            end
            b.bag = bag; b:SetText(string.format(L["Tab %.0f"], i))
            Th.Backdrop(b, bag == Bg.bankTab and Th.C.panel or Th.C.panel2, bag == Bg.bankTab and Th.C.gold or Th.C.border)
            b:ClearAllPoints(); b:SetPoint("TOPLEFT", f, "TOPLEFT", tx, -40); b:Show()
            tx = tx + 56
        end
        f.bankTitle:Show()
    else f.bankTitle:Hide() end
end

---------------------------------------------------------------- the window
function Bg.Build()
    if Bg.frame then return Bg.frame end
    local Th = ns.Theme
    local f = _G.CreateFrame("Frame", "TorporSimBagFrame", _G.UIParent, "BackdropTemplate")
    Bg.frame = f
    f:SetSize(430, 300); f:SetFrameStrata("HIGH"); f:EnableMouse(true); f:SetMovable(true); f:SetClampedToScreen(true); f:Hide()
    Th.Backdrop(f, Th.C.bg, Th.C.border)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", function(self) if not Bg.bank then self:StartMoving() end end)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local p, _, rp, x, y = self:GetPoint(1)
        Bg.cfg().point = { p, rp, x, y }
    end)
    f.title = Th.Heading(f, L["Bags"], 16)
    f.bankTitle = Th.Heading(f, L["Bank"], 16); f.bankTitle:SetPoint("TOPLEFT", f, "TOPLEFT", Bg.PAD, -10); f.bankTitle:Hide()
    f.close = Th.Button(f, "X", 24, function() f:Hide() end, false, 22); f.close:SetPoint("TOPRIGHT", -8, -8)
    f.close.tip = L["Close your bags"]
    f.switch = Th.Button(f, L["Blizzard"], 70, function() if ns.Swap then ns.Swap.Switch(Bg.KEY) end end, false, 22)
    f.switch:SetPoint("RIGHT", f.close, "LEFT", -4, 0)
    f.switch.tip = L["Use the game's bags for this session (Settings > Windows to keep it)"]
    f.money = Th.Text(f, "", nil, true); f.money:SetPoint("RIGHT", f.switch, "LEFT", -10, 0); f.money:SetJustifyH("RIGHT")
    f.search = _G.CreateFrame("EditBox", "TorporSimBagSearch", f, "SearchBoxTemplate")
    f.search:SetSize(150, 20); f.search:SetAutoFocus(false)
    f.search:HookScript("OnTextChanged", function(self) Bg.Search(self:GetText() or "") end)
    f.sort = Th.Button(f, L["Sort"], 50, function() Bg.Sort() end, false, 20); f.sort:SetPoint("LEFT", f.search, "RIGHT", 6, 0)
    f.sort.tip = L["Sort with the game's bag sort (not in combat)"]
    f.viewBtn = Th.Button(f, L["Bag order"], 80, function()
        local c = Bg.cfg(); c.view = c.view ~= "bag" and "bag" or nil; Bg.Draw()
    end, false, 20)
    f.viewBtn:SetPoint("LEFT", f.sort, "RIGHT", 4, 0)
    f.free = Th.Text(f, "", Th.C.muted); f.free:SetPoint("LEFT", f.title, "RIGHT", 10, -1); f.free:SetPoint("RIGHT", f.money, "LEFT", -8, 0)
    f.free:SetJustifyH("LEFT"); f.free:SetWordWrap(false)
    f.tabs = {}
    if Th.EscClose then Th.EscClose(f) end
    f:SetScript("OnHide", function() Bg.OnHide() end)
    Bg.Place()
    return f
end
function Bg.Place()
    local f, p = Bg.frame, Bg.cfg().point
    f:ClearAllPoints()
    if Bg.bank and _G.BankFrame then f:SetPoint("TOPLEFT", _G.BankFrame, "TOPLEFT", 0, 0)
    elseif type(p) == "table" and p[1] then f:SetPoint(p[1], _G.UIParent, p[2] or p[1], num(p[3]) or 0, num(p[4]) or 0)
    else f:SetPoint("BOTTOMRIGHT", _G.UIParent, "BOTTOMRIGHT", -80, 110) end
end

-- the game's container frames (each ContainerFrameN and the combined bag)
local function blizzFrames()
    local t = {}
    for i = 1, num(_G.NUM_CONTAINER_FRAMES) or 13 do local f = _G["ContainerFrame" .. i]; if type(f) == "table" then t[#t + 1] = f end end
    if type(_G.ContainerFrameCombinedBags) == "table" then t[#t + 1] = _G.ContainerFrameCombinedBags end
    return t
end
local function blizzOpen()
    for _, f in ipairs(blizzFrames()) do if pc(f.IsShown, f) then return true end end
    return false
end

-- after any bag toggle: ours is shown exactly when one of Blizzard's is "shown" (true under the hidden parent) or the bank is open
function Bg.Sync()
    local f = Bg.frame
    if not (Bg.active and f) then return end
    local want = blizzOpen() or Bg.bank
    if want and not f:IsShown() then f:Show(); Bg.Draw()
    elseif not want and f:IsShown() then Bg.syncing = true; f:Hide(); Bg.syncing = false end
end
function Bg.OnHide()
    pc(_G.C_NewItems and _G.C_NewItems.ClearAll)
    if Bg.syncing then return end
    Bg.syncing = true
    if Bg.bank then pc((_G.C_Bank and _G.C_Bank.CloseBankFrame) or _G.CloseBankFrame) end
    pc(_G.CloseAllBags)
    Bg.syncing = false
end

-- on = ours; parks or restores Blizzard's container frames (out of combat; else after it)
function Bg.Apply(useBlizzard)
    local why = Bg.StandDown()
    if why and not Bg.said then Bg.said = true; say(why) end
    local on = not useBlizzard and not why
    if combat() then
        Bg.pendingApply = true
        return say(L["Bags: the change applies after combat."])
    end
    Bg.pendingApply = false
    local W = ns.Swap
    for _, f in ipairs(blizzFrames()) do if on then pc(W and W.Park, f) else pc(W and W.Unpark, f) end end
    if on then
        Bg.Build(); Bg.Prefill()
        Bg.active = true
        Bg.Sync()
    else
        Bg.active = false
        -- at the banker: hand the covered BankFrame back (alpha, shield) or it stays open but invisible
        if Bg.bank then Bg.bank = false; pc(W and W.Restore, Bg.BANK_KEY) end
        if Bg.frame and Bg.frame:IsShown() then Bg.syncing = true; Bg.frame:Hide(); Bg.syncing = false end
    end
end

function Bg.Search(q)
    Bg.query = tostring(q or "")
    for btn, free in pairs(placed) do paint(btn, Bg.Slot(btn:GetParent():GetID(), btn:GetID()), free or nil) end
end
function Bg.Sort()
    if combat() or pc(_G.UnitIsDeadOrGhost, "player") then say(L["Sort waits: not in combat or while dead."]); return false end
    local C = CC()
    pc(C.SortBags)
    if Bg.bank then pc(C.SortBank or C.SortBankBags) end
    return true
end
function Bg.ShowTab(bag) Bg.bankTab = bag; Bg.Draw() end

-- the bank (Swap "cover"): our window with the bank half, over where BankFrame sits
function Bg.BankOpen()
    if not Bg.active then error("bags off", 0) end -- Swap then leaves the game's bank on for this visit
    Bg.bank = true
    local ids = Bg.BankIDs()
    local ok = false
    for _, b in ipairs(ids) do if b == Bg.bankTab then ok = true end end
    if not ok then Bg.bankTab = ids[1] end
    Bg.Prefill(ids)
    Bg.Place()
    if Bg.frame:IsShown() then Bg.Draw() else Bg.frame:Show(); Bg.Draw() end
end
function Bg.BankClosed()
    Bg.bank = false
    if not Bg.frame then return end
    Bg.Place()
    Bg.Sync()
    if Bg.frame:IsShown() then Bg.Draw() end
end

local queued
function Bg.Dirty()
    if queued or not (Bg.frame and Bg.frame:IsShown()) then return end
    queued = true
    local C = _G.C_Timer
    local function run() queued = false; pc(Bg.Draw) end
    if C and C.After then C.After(0, run) else run() end
end

function Bg.OnEvent(e)
    if e == "PLAYER_LOGIN" then
        Bg.Apply(ns.Swap and ns.Swap.UseBlizzard(Bg.KEY))
    elseif e == "PLAYER_REGEN_ENABLED" then
        if Bg.pendingApply then Bg.Apply(ns.Swap and ns.Swap.UseBlizzard(Bg.KEY)) end
        if Bg.active then Bg.Prefill() end
        if Bg.pendingLayout and Bg.frame and Bg.frame:IsShown() then Bg.Draw() end
    elseif Bg.active then
        Bg.Dirty()
    end
end

---------------------------------------------------------------- hooks, swap registrations, events
for _, n in ipairs({ "OpenAllBags", "CloseAllBags", "ToggleAllBags", "ToggleBackpack", "OpenBackpack", "ToggleBag", "OpenBag", "CloseBag" }) do
    if type(_G[n]) == "function" and type(_G.hooksecurefunc) == "function" then
        pcall(_G.hooksecurefunc, n, function() if Bg.active then pc(Bg.Sync) end end)
    end
end
if ns.Swap and ns.Swap.Register then
    ns.Swap.Register(Bg.KEY, { label = "bags", custom = function(useBlizzard) Bg.Apply(useBlizzard) end,
        tip = L["Gamepad mode and other bag addons (Baganator, Bagnon, ...) always use their own bags."] })
    ns.Swap.Register(Bg.BANK_KEY, { frame = "BankFrame", label = "bank", mode = "cover",
        show = function() Bg.BankOpen() end, hide = function() Bg.BankClosed() end,
        stepAside = function() return Bg.StandDown() end })
end

---------------------------------------------------------------- John tools (F300): find, space, open, the switch; sort as a button
local Tl = ns.Tools
if Tl and Tl.Register then
    Tl.Register("bags.find", { kind = "read", desc = "Find items in the bags, reagent bag and keyring (and the bank while it is open) by name or tokens (ilvl>=N, q:rare, boe, junk, new, quest)",
        args = { q = { type = "string", req = true, max = 60 } }, returns = "{ n, items = { { i = item, bag, slot, c = count } } (first 3) }",
        run = function(a)
            Bg.Read()
            local out, n = {}, 0
            for _, b in ipairs(Bg.IDs(Bg.bank)) do
                for _, r in ipairs(recs[b] or {}) do
                    if r.id and Bg.Match(r, a.q) then n = n + 1; if #out < 3 then out[#out + 1] = { i = r.id, bag = b, slot = r.slot, c = r.count } end end
                end
            end
            return { n = n, items = out }
        end })
    Tl.Register("bags.space", { kind = "read", desc = "Free bag slots: plain bags, the reagent bag, keys on the keyring",
        returns = "{ free, total, reagentFree, reagentTotal, keys }", run = function() return Bg.Space() end })
    Tl.Register("bags.show", { kind = "action", desc = "Open the bags (TorporSim's bag window when it is on)", returns = "true",
        run = function() pc(_G.OpenAllBags); return true end })
    Tl.Register("bags.switch_window", { kind = "action", desc = "Switch between TorporSim's and the game's bags for this session", returns = "true",
        run = function() if ns.Swap then ns.Swap.Switch(Bg.KEY) end; return true end })
    Tl.Register("bags.prepare_sort", { kind = "prepare", desc = "A button that sorts the bags (and the open bank) with the game's sort",
        run = function() return { label = L["Sort bags"], click = Bg.Sort } end })
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "BAG_UPDATE_DELAYED", "BAG_CONTAINER_UPDATE", "ITEM_LOCK_CHANGED", "BAG_NEW_ITEMS_UPDATED",
            "PLAYERBANKSLOTS_CHANGED", "BANK_TABS_CHANGED", "PLAYER_MONEY", "GET_ITEM_INFO_RECEIVED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(Bg.OnEvent, e) end)
        Bg.events = f
    end)
end

return Bg
