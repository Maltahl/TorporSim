-- TorporSim: crafting money, docked to the trade skill window (no window of its own). Per recipe: material cost (market) against the
-- sell price, profit, 7-day trend and a "craft or sell the mats" hint; a skill-up planner (cheapest expected cost per skill point,
-- next 5 crafts); guild orders (Orders.lua data) as cards with a claim/craft/mail/done flow. Pure maths first (tested), then the
-- panel. Every client call under pcall. One click = one craft / one mail attach; nothing is sent or crafted by itself.
-- Art (Media/craft_*.tga, order_*.tga) comes later: plain text and colour fallbacks until then.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.Craft = C

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function AT() return ns.AuctionTools end
local function MK() return ns.Market end

---------------------------------------------------------------- profit, hints (pure)
-- row: {sell (unit price of the product or nil), made, mats = {{price, n}}} -> profit, cost, partial
function C.Profit(r) return AT().Profit((r.sell or 0) * (r.made or 1), r.mats) end
-- "craft" when the product sells for more than the mats would (both after the AH cut), else "sell the mats"
function C.MatsHint(r)
    if not r.sell then return nil end
    local profit, cost, partial = C.Profit(r)
    if partial then return nil end
    return profit >= 0 and L["Craft it"] or L["Sell the mats instead"]
end

-- skill-up chance by recipe colour (classic: orange always, yellow often, green sometimes, grey never)
C.CHANCE = { optimal = 1, medium = 0.75, easy = 0.25, trivial = 0 }
-- rows: {name, diff, cost, grey (skill where it turns grey; default = target)}; -> {steps = {{name, crafts, points, cost}}, total, next = {names}}
-- Cheapest expected copper per point first; each recipe covers points until it turns grey. Colours are as of the open window.
-- skill-up chance of a scanned row (F155): the game's orange is 100% and grey 0% whatever the data says; yellow and green follow the
-- data's line (Crafts.Chance: (grey - skill) / (grey - yellow)) when the recipe has one, else the colour's table value
function C.ChanceOf(row, skill, rec)
    if row.diff == "optimal" then return 1 end
    if row.diff == "trivial" then return 0 end
    local CB = ns.Crafts
    local d = rec and CB and CB.Chance and num(skill) and CB.Chance(skill, rec) or 0
    return d > 0 and d or (C.CHANCE[row.diff] or 0)
end
-- the next step: the recipe with the lowest expected copper per skill point -> {name, chance, colour, per} | nil
function C.NextStep(rows, skill, recOf)
    local best
    for _, r in ipairs(rows) do
        local ch = C.ChanceOf(r, skill, recOf and recOf(r))
        local cost = num(r.cost)
        if ch > 0 and cost then
            local per = cost / ch
            if not best or per < best.per then best = { name = r.name, chance = ch, colour = r.diff, per = per } end
        end
    end
    return best
end
function C.Plan(rows, skill, target, nextN)
    local c = {}
    for _, r in ipairs(rows) do
        local ch = num(r.chance) or C.CHANCE[r.diff] or 0
        if ch > 0 and num(r.cost) then c[#c + 1] = { r = r, ch = ch, cpp = r.cost / ch } end
    end
    table.sort(c, function(a, b) if a.cpp ~= b.cpp then return a.cpp < b.cpp end return a.r.name < b.r.name end)
    local out = { steps = {}, total = 0, next = {} }
    for i = 1, math.min(nextN or 5, #c) do out.next[i] = c[i].r.name end
    local cur = skill
    for _, e in ipairs(c) do
        if cur >= target then break end
        local to = math.min(target, num(e.r.grey) or target)
        if to > cur then
            local pts = to - cur
            local crafts = math.ceil(pts / e.ch)
            local cost = math.floor(crafts * e.r.cost)
            out.steps[#out.steps + 1] = { name = e.r.name, crafts = crafts, points = pts, cost = cost }
            out.total = out.total + cost
            cur = to
        end
    end
    out.reach = cur
    return out
end

---------------------------------------------------------------- guild orders (pure)
-- open -> claimed -> crafted -> mailed -> done; Unclaim only before crafting
local STEP = { claim = { open = "claimed" }, unclaim = { claimed = "open" }, crafted = { claimed = "crafted" },
    mailed = { crafted = "mailed" }, done = { mailed = "done", crafted = "done" } }
local RANK = { claimed = 1, open = 2, crafted = 0, mailed = 3, done = 4 }
function C.Step(state, action) return STEP[action] and STEP[action][state or "open"] end
-- orders = TorporSimCharDB.orders ({[key] = {recipient, lines = {{itemId, qty, maxCopperEach, paidQty}}, at}}), known(itemId), price(itemId),
-- states[key.."#"..itemId]. -> cards: orders for recipes you know first, then the rest; by status, profit, key
function C.Cards(orders, known, price, states, t)
    local out = {}
    for key, o in pairs(type(orders) == "table" and orders or {}) do
        for _, l in ipairs(type(o) == "table" and type(o.lines) == "table" and o.lines or {}) do
            local left = (num(l.qty) or 0) - (num(l.paidQty) or 0)
            local sk = key .. "#" .. tostring(l.itemId)
            local st = states and states[sk] and states[sk].state or "open"
            if left > 0 or st ~= "open" then
                local each = (num(l.maxCopperEach) or 0) > 0 and l.maxCopperEach or price(l.itemId)
                out[#out + 1] = { key = key, sk = sk, itemId = l.itemId, qty = left, who = o.recipient, state = st, craftable = known(l.itemId) and true or false,
                    each = each, tip = num(l.maxCopperEach) or 0, mats = l.mats ~= nil and l.mats or o.mats, age = num(o.at) and t and (t - o.at) or nil }
            end
        end
    end
    table.sort(out, function(a, b)
        if a.craftable ~= b.craftable then return a.craftable end
        if RANK[a.state] ~= RANK[b.state] then return RANK[a.state] < RANK[b.state] end
        if (a.each or 0) ~= (b.each or 0) then return (a.each or 0) > (b.each or 0) end
        return a.sk < b.sk
    end)
    return out
end

---------------------------------------------------------------- read the open trade skill window
local function idOf(link) return num(tostring(link or ""):match("item:(%d+)")) end
local function charDB() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
function C.Scan()
    local mk = MK()
    local ts = ns.Compat.TradeSkill() -- classic GetTradeSkill* or Forever's C_TradeSkillUI, same rows
    local prof, skill, maxSkill = ts and ts.prof, ts and ts.skill, ts and ts.max
    local rows = {}
    if not ts or not mk then return rows, prof, skill end
    for i = 1, math.min(#ts.rows, 400) do
        local t = ts.rows[i]
        local mats, missing = {}, {}
        for _, rg in ipairs(t.reagents) do
            mats[#mats + 1] = { rg.id and mk.Price(rg.id) or nil, rg.need, name = rg.name, id = rg.id }
            if (rg.have or 0) < rg.need then missing[#missing + 1] = rg.name end
        end
        local id = t.itemId
        local st = id and mk.Stats(mk.Series(id))
        local row = { index = t.index, spellId = t.spellId, name = t.name, diff = t.kind, itemId = id, made = t.made or 1, mats = mats, missing = missing, sell = st and st.last, trend = st and st.change7, ma30 = st and st.ma30 }
        row.profit, row.cost, row.partial = C.Profit(row)
        row.hint = C.MatsHint(row)
        rows[#rows + 1] = row
    end
    C.rows, C.prof, C.skill, C.maxSkill = rows, prof, num(skill), num(maxSkill)
    return rows, prof, skill
end
-- names of mats missing for the craft queue's lines (last scan), for the AH shopping list
function C.Missing()
    local out, byItem = {}, {}
    for _, r in ipairs(C.rows or {}) do if r.itemId then byItem[r.itemId] = r end end
    for _, l in ipairs(ns.Queue and ns.Queue.Items and ns.Queue.Items() or {}) do
        local r = l.itemId and byItem[l.itemId]
        for _, nme in ipairs(r and r.missing or {}) do out[#out + 1] = nme end
    end
    return out
end
function C.Profitable(rows, n)
    local out = {}
    for _, r in ipairs(rows) do if r.sell and not r.partial and r.profit > 0 then out[#out + 1] = r end end
    table.sort(out, function(a, b) return a.profit > b.profit end)
    for i = #out, (n or 6) + 1, -1 do out[i] = nil end
    return out
end
local function known(itemId) for _, r in ipairs(C.rows or {}) do if r.itemId == itemId then return r end end end
-- data recipe of a scanned row (Crafts data by recipe spell id: yellow and grey for the chance line)
local recIdx, recIdxOf
function C.RecOf()
    local CB = ns.Crafts
    local data = CB and CB.Data and CB.Data()
    if not data then return function() end end
    if recIdxOf ~= data then
        recIdx, recIdxOf = {}, data
        for _, pd in pairs(data.profs or {}) do for _, r in ipairs(pd.recipes or {}) do if r.s then recIdx[r.s] = r end end end
    end
    return function(row) return row.spellId and recIdx[row.spellId] or nil end
end
-- the recipe picked in the profession window: Forever's schematic form, else the classic selection index -> scanned row | nil
function C.Selected()
    local pf = _G.ProfessionsFrame
    local sf = type(pf) == "table" and type(pf.CraftingPage) == "table" and pf.CraftingPage.SchematicForm
    local ri = type(sf) == "table" and sf.GetRecipeInfo and pc(sf.GetRecipeInfo, sf)
    local key = type(ri) == "table" and num(ri.recipeID) or num((pc(_G.GetTradeSkillSelectionIndex)))
    for _, r in ipairs(C.rows or {}) do if key and r.index == key then return r end end
end
function C.OrderCards()
    local cdb = charDB()
    return C.Cards(cdb.orders, known, function(id) return MK() and MK().Price(id) end, cdb.orderState, now())
end
function C.Transition(sk, action)
    local cdb = charDB()
    cdb.orderState = type(cdb.orderState) == "table" and cdb.orderState or {}
    local cur = cdb.orderState[sk] and cdb.orderState[sk].state or "open"
    local nxt = C.Step(cur, action)
    if nxt then cdb.orderState[sk] = { state = nxt, t = now() } end
    return nxt
end
-- crafted when the bags hold the quantity; done when Orders.lua has recorded the payment (card qty back to 0)
function C.Sync(cards)
    for _, c in ipairs(cards) do
        if c.state == "claimed" and (num((ns.Compat.ItemCount(c.itemId))) or 0) >= c.qty and c.qty > 0 then C.Transition(c.sk, "crafted")
        elseif c.state == "mailed" and c.qty <= 0 then C.Transition(c.sk, "done") end
    end
end

---------------------------------------------------------------- F392: 'Only upgrades' filter (spec blackthornes-ts R-UPGRADECRAFT)
-- A recipe is an upgrade when Wanted/BiS says its output beats what the character wears (ns.Delta(itemId) > 0). Our own data only.
-- rows -> new list of copies {..., gain}; deltaFn(itemId) -> number|nil (ns.Delta). Never throws; unlisted outputs are not upgrades.
function C.FilterUpgrades(rows, deltaFn)
    local out = {}
    if type(rows) ~= "table" or type(deltaFn) ~= "function" then return out end
    for _, r in ipairs(rows) do
        local id = type(r) == "table" and r.itemId
        local g = id and num((pc(deltaFn, id)))
        if g and g > 0 then
            local c = {}
            for k, v in pairs(r) do c[k] = v end
            c.gain = g
            out[#out + 1] = c
        end
    end
    return out
end
-- the setting: one boolean per character (TorporSimCharDB.craft.onlyUpgrades); anything else reads as off, nothing else is stored
function C.OnlyUpgrades()
    local c = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB.craft
    return type(c) == "table" and c.onlyUpgrades == true
end
function C.SetOnlyUpgrades(on)
    local cdb = charDB()
    if type(cdb.craft) ~= "table" then cdb.craft = {} end
    cdb.craft = { onlyUpgrades = on == true } -- rebuilt: a hand-edited or old table cannot grow
    return cdb.craft.onlyUpgrades
end
-- the toggle only exists when a plan was imported (hidden otherwise, and then it never hides recipes)
function C.UpgradeAvailable() return type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.plan) == "table" and type(ns.Delta) == "function" end
function C.Shown(rows)
    if C.OnlyUpgrades() and C.UpgradeAvailable() then return C.FilterUpgrades(rows, ns.Delta) end
    return rows
end
-- dock views: the profit list is filtered, the skill-up plan and next step always see every recipe (a filtered plan would price wrongly)
function C.Views(all) return C.Shown(all), all end
local UPG_ICON_FALLBACK = "Interface\\Icons\\INV_Misc_QuestionMark"
function C.IconOf(id)
    local ic = ns.Compat.ItemIcon(id)
    if ic == nil or ic == "" then return UPG_ICON_FALLBACK end
    return ic
end
function C.UpgradeCount(rows) return #C.FilterUpgrades(rows or C.rows, ns.Delta) end

---------------------------------------------------------------- docked panel
local MEDIA = "Interface\\AddOns\\TorporSim\\Media\\"
local ORDER_ART = { open = MEDIA .. "order_open", claimed = MEDIA .. "order_claimed", crafted = MEDIA .. "order_claimed", mailed = MEDIA .. "order_mail", done = MEDIA .. "order_done" }
local ui
local function fs(parent, y, h, r, g, b)
    local t = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    t:SetPoint("TOPLEFT", 6, y); t:SetWidth(238); t:SetJustifyH("LEFT"); t:SetJustifyV("TOP"); t:SetHeight(h)
    t:SetTextColor(r or 1, g or 1, b or 1)
    return t
end
local recByItemOrSpell
local function nameOf(id) return (ns.Compat.ItemInfo(id)) or ("item:" .. tostring(id)) end
-- F361: who on this account can craft the picked recipe's item, or could learn it (Crafts.WhoLines); "" when nothing is known
function C.WhoLine(itemId)
    local CB = ns.Crafts
    if not (CB and CB.WhoLines) then return "" end
    local can, learn = CB.WhoLines(itemId)
    local p = {}
    if can then p[#p + 1] = "|cff59DB6B" .. can .. "|r" end
    if learn then p[#p + 1] = "|cffFFD100" .. learn .. "|r" end
    return table.concat(p, "\n")
end
function C.RefreshWho()
    if not ui then return end
    local r = C.Selected()
    ui.who:SetText(C.WhoLine(r and r.itemId))
end
function C.Refresh()
    if not ui then return end
    pcall(function()
        local mk = MK()
        local all, _, skill = C.Scan()
        local profitRows, rows = C.Views(all) -- F392: only the profit list is filtered; the plan below uses every recipe
        local lines = {}
        for _, r in ipairs(C.Profitable(profitRows, 6)) do
            lines[#lines + 1] = string.format("%s|cff4CC26A+%s|r %s %s%s", mk.Icon("craft_profit", 12), mk.Coin(r.profit), r.name, mk.Trend(r.trend) or "", r.hint and (" " .. mk.Icon("craft_or_sell", 12) .. r.hint) or "")
        end
        ui.profit:SetText(#lines > 0 and (L["Craft for profit"] .. "\n" .. table.concat(lines, "\n")) or (profitRows ~= all and L["No upgrade recipes among the profitable ones"]) or L["No profitable recipes known (scan the auction house first)"])
        local sk, target = C.skill or num(skill) or 0, (C.maxSkill or 300)
        local recOf = C.RecOf()
        local hex = ns.Crafts and ns.Crafts.HEX or {}
        local chanceOf = {}
        for _, r in ipairs(rows) do r.chance = C.ChanceOf(r, sk, recOf(r)); chanceOf[r.name] = r end
        local plan = C.Plan(rows, sk, target, 5)
        local names = {}
        for i, n in ipairs(plan.next) do local r = chanceOf[n]; names[i] = string.format("|c%s%s %.0f%%|r", hex[r and r.diff] or "ffffffff", n, (r and r.chance or 0) * 100) end
        local nx = C.NextStep(rows, sk, recOf)
        local nextLine = nx and string.format(L["Next step: |c%s%s|r %.0f%%, %s a point"], hex[nx.colour] or "ffffffff", nx.name, nx.chance * 100, mk.Coin(math.floor(nx.per + 0.5)))
            or L["Next step: no priced recipe gives a point"]
        ui.plan:SetText(mk.Icon("craft_skillup", 14) .. " " .. nextLine .. "\n" .. L["Next 5 crafts"] .. ": " .. (#names > 0 and table.concat(names, ", ") or "-") .. "\n" .. string.format(L["To %.0f: about %s"], plan.reach or sk, mk.Coin(plan.total)))
        C.RefreshUpgrades(all)
        local cards = C.OrderCards()
        C.Sync(cards)
        local mine = 0
        ui.ordersHead:SetText(mk.Icon("craft_orders", 14) .. " " .. L["Guild orders"] .. " (" .. #cards .. ")")
        for i, c in ipairs(cards) do if c.craftable then mine = mine + 1 end end
        for i = 1, 3 do
            local c, row = cards[i], ui.card[i]
            row.bg:SetShown(c ~= nil); row.icon:SetShown(c ~= nil)
            if not c then row.text:SetText("")
            else
                local col = c.state == "open" and "ffF0B938" or c.state == "claimed" and "ff4CC26A" or c.state == "done" and "ff9AA0AD" or "ff7FB8FF"
                local r = known(c.itemId)
                local profit = r and c.each and select(1, AT().Profit(c.each * c.qty, { { r.cost, 1 } })) or nil
                row.icon:SetTexture(ORDER_ART[c.state] or ORDER_ART.open)
                row.text:SetText(string.format("|c%s%s|r %s x%.0f\n%s%s%s%s", col, c.state, nameOf(c.itemId), c.qty, tostring(c.who or "?"),
                    c.mats == true and (" " .. L["mats provided"]) or "", c.tip > 0 and (" |T" .. MEDIA .. "order_tip:12|t" .. mk.Coin(c.tip)) or "", profit and (" -> " .. mk.Coin(profit)) or ""))
            end
        end
        if ui.alts then -- F067: the picked recipe, made from the alts' own stock (names stay on this screen)
            local sel = C.Selected()
            local rec = sel and sel.spellId and recByItemOrSpell(sel.spellId)
            ui.alts:SetText(C.DockLine(rec) or "")
        end
        ui.badge:SetText(mine > 0 and tostring(mine) or "")
        ui.cards = cards
        C.RefreshWho()
    end)
end
-- F392: the toggle + the top upgrade crafts, each with the item icon (inline texture; no icon yet = the "?" art)
function C.RefreshUpgrades(all)
    if not (ui and ui.upgCheck) then return end
    local avail = C.UpgradeAvailable()
    ui.upgCheck:SetShown(avail); ui.upgText:SetShown(avail)
    if not avail then ui.upgText:SetText(""); return end
    pc(ui.upgCheck.SetChecked, ui.upgCheck, C.OnlyUpgrades())
    local ups = C.FilterUpgrades(all, ns.Delta)
    table.sort(ups, function(a, b) if a.gain ~= b.gain then return a.gain > b.gain end return tostring(a.name) < tostring(b.name) end)
    local lines = {}
    for i = 1, math.min(3, #ups) do
        local r = ups[i]
        local ic = C.IconOf(r.itemId)
        lines[i] = string.format("|T%s:12:12|t %s |cff4CC26A+%.1f|r", tostring(ic), tostring(r.name), r.gain)
    end
    ui.upgText:SetText(string.format(L["Only upgrades (%.0f)"], #ups) .. (#lines > 0 and ("\n" .. table.concat(lines, "\n")) or ""))
end
local function firstCard() return ui and ui.cards and ui.cards[1] end
local function act(action, extra)
    return function()
        local c = firstCard()
        if not c then return end
        if action == "select" or action == "craft" then
            local r = known(c.itemId)
            if not r then return print(L["TorporSim: you do not know that recipe in this window"]) end
            if action == "select" then ns.Compat.Select(r.index)
            elseif not ns.Compat.Craft(r.index, 1) then print(L["TorporSim: cannot craft here"]) end
        elseif action == "mail" then
            if not (_G.SendMailNameEditBox and _G.SendMailFrame and _G.SendMailFrame:IsShown()) then return print(L["TorporSim: open the mailbox send tab first"]) end
            pc(_G.SendMailNameEditBox.SetText, _G.SendMailNameEditBox, tostring(c.who or ""))
            local b, s = ns.FindInBags(c.itemId)
            if b then pc(_G.ClearCursor); pc(_G.C_Container and _G.C_Container.PickupContainerItem or _G.PickupContainerItem, b, s); pc(_G.ClickSendMailItemButton); pc(_G.ClearCursor) end
            C.Transition(c.sk, "mailed")
        else C.Transition(c.sk, action) end
        C.Refresh()
    end
end
function C.Mount()
    if ui or not _G.CreateFrame then return end
    local parent = ns.Compat.TradeFrame()
    if not parent then return end
    local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimCraftDock", parent)
    if not ok or not f then return end
    pcall(function()
        f:SetSize(250, 392); f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 2, -10)
        local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        ui = { frame = f }
        ui.profit = fs(f, -8, 110, 0.9, 0.9, 0.9)
        ui.plan = fs(f, -120, 48, 0.94, 0.73, 0.22)
        ui.ordersHead = fs(f, -170, 12, 0.9, 0.9, 0.9)
        ui.card = {}
        for i = 1, 3 do -- art falls back to a flat panel while the textures are missing
            local y = -184 - (i - 1) * 28
            local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetSize(238, 26); bg:SetPoint("TOPLEFT", 6, y); bg:SetTexture(MEDIA .. "order_card_bg")
            local icon = f:CreateTexture(nil, "ARTWORK"); icon:SetSize(20, 20); icon:SetPoint("TOPLEFT", 9, y - 3)
            local text = fs(f, y - 1, 26); text:SetPoint("TOPLEFT", 34, y - 1); text:SetWidth(208)
            ui.card[i] = { bg = bg, icon = icon, text = text }
        end
        ui.badge = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge"); ui.badge:SetPoint("TOPRIGHT", -42, -18); ui.badge:SetTextColor(0.94, 0.73, 0.22)
        local x = 6
        for _, b in ipairs({ { L["Claim"], "claim" }, { L["Unclaim"], "unclaim" }, { L["Select"], "select" }, { L["Craft"], "craft" }, { L["Mail"], "mail" } }) do
            local btn = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
            btn:SetSize(46, 20); btn:SetPoint("TOPLEFT", x, -274); btn:SetText(b[1]); btn:SetScript("OnClick", act(b[2]))
            x = x + 48
        end
        local shop = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        shop:SetSize(120, 20); shop:SetPoint("TOPLEFT", 6, -300); shop:SetText(L["Shopping list: next"])
        local qi = f:CreateTexture(nil, "OVERLAY"); qi:SetSize(14, 14); qi:SetPoint("LEFT", shop, "LEFT", 3, 0); qi:SetTexture(MEDIA .. "craft_queue")
        shop:SetScript("OnClick", function() pcall(function() if AT() then AT().ShopNext() end end) end) -- searches only when the AH is open
        -- F285: the picked recipe into the craft queue (Shift: 5), cheaper intermediate crafts first; missing mats go to the Shopping list
        local add = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        add:SetSize(112, 20); add:SetPoint("TOPLEFT", 132, -300); add:SetText(L["Add to queue"])
        add:SetScript("OnClick", function()
            pcall(function()
                local r = C.Selected()
                if not (r and r.spellId and ns.Queue) then return print(L["TorporSim: pick a recipe in the profession window first"]) end
                ns.Queue.AddFromWindow(r.spellId, pc(_G.IsShiftKeyDown) and 5 or 1)
            end)
        end)
        ui.add = add
        ui.alts = fs(f, -326, 30, 0.7, 0.85, 1)
        ui.who = fs(f, -358, 32)
        -- picking another recipe fires no event: follow Forever's schematic form (post-hook only)
        local pf = _G.ProfessionsFrame
        local sf = type(pf) == "table" and type(pf.CraftingPage) == "table" and pf.CraftingPage.SchematicForm
        if type(sf) == "table" and type(sf.Init) == "function" and _G.hooksecurefunc then
            _G.hooksecurefunc(sf, "Init", function() pcall(C.RefreshWho) end)
        end
        -- F392: 'Only upgrades' (Wanted/BiS), inside the dock; setting kept per character, hidden until a plan is imported
        local cb = _G.CreateFrame("CheckButton", nil, f, "UICheckButtonTemplate")
        cb:SetSize(22, 22); cb:SetPoint("TOPLEFT", 4, -362)
        cb:SetScript("OnClick", function(self)
            C.SetOnlyUpgrades(pc(self.GetChecked, self) and true or false)
            C.Refresh()
        end)
        ui.upgCheck = cb
        ui.upgText = fs(f, -364, 64, 0.9, 0.9, 0.9); ui.upgText:SetPoint("TOPLEFT", 28, -364); ui.upgText:SetWidth(216)
    end)
    pcall(function() if ns.Queue and ns.Queue.Sync then ns.Queue.Sync() end end) -- tab mode: the dock joins the queue's drawer
end

local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end -- Governor.lua breaker
if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "TRADE_SKILL_SHOW", "TRADE_SKILL_UPDATE", "TRADE_SKILL_LIST_UPDATE", "BAG_UPDATE_DELAYED" }) do pcall(f.RegisterEvent, f, e) end
    local busy
    local refresh = GW("Craft", function() C.Refresh() end)
    f:SetScript("OnEvent", GW("Craft", function(_, e)
        if e == "TRADE_SKILL_SHOW" then C.Mount() end
        local tf = ns.Compat.TradeFrame()
        if busy or not ui or not (tf and tf:IsShown()) then return end
        busy = true
        local T = _G.C_Timer
        if T and T.After then pcall(T.After, 0.3, function() busy = false; refresh() end) else busy = false; C.Refresh() end -- busy clears even while the breaker is open
    end))
end

---------------------------------------------------------------- F287 trade-window enchants (spec naowh-guild-crafters, part 3)
-- With the Enchanting window open and someone's item in the trade window's "will not be traded" slot (7): the enchants you know
-- that fit it, the ones they asked for first (enchant links in a whisper/party/instance line), then by grey level. A row is a
-- SecureActionButton of type "click" on their slot button; its PreClick starts the enchant (CraftRecipe), so one hardware click
-- casts it onto their item. Never ClickTargetTradeButton from our code; the game's replace-enchant popup stays the game's.
-- ponytail: fit by the recipe name's slot word ("Enchant Bracer - ...", enUS client); SpellEquippedItems masks if a locale or a
-- Forever-only enchant breaks the naming.
local WEAPON = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true, INVTYPE_WEAPONOFFHAND = true, INVTYPE_2HWEAPON = true }
C.ENCHANT_FIT = { Bracer = { INVTYPE_WRIST = true }, Chest = { INVTYPE_CHEST = true, INVTYPE_ROBE = true }, Cloak = { INVTYPE_CLOAK = true },
    Boots = { INVTYPE_FEET = true }, Gloves = { INVTYPE_HAND = true }, Shield = { INVTYPE_SHIELD = true }, Weapon = WEAPON,
    ["2H Weapon"] = { INVTYPE_2HWEAPON = true } }
local function slotWord(name) return type(name) == "string" and name:match("^Enchant (.-) %- ") end
function C.EnchantFits(name, loc) local s = C.ENCHANT_FIT[slotWord(name) or ""]; return (s and loc and s[loc]) and true or false end

-- session only: { [sender GUID] = { [enchant spell] = true } }; past 20 senders every mark clears
C.asked, C.ASKED_MAX = {}, 20
local function secret(v) return ns.Compat.Secret(v) end
function C.MarkAsk(text, guid)
    if secret(text) or secret(guid) or type(text) ~= "string" or type(guid) ~= "string" or guid == "" then return 0 end
    local n = 0
    for id in text:gmatch("|Henchant:(%d+)") do
        local s = num(id)
        if s then
            if not C.asked[guid] then
                local k = 0
                for _ in pairs(C.asked) do k = k + 1 end
                if k >= C.ASKED_MAX then C.asked = {} end
                C.asked[guid] = {}
            end
            C.asked[guid][s] = true; n = n + 1
        end
    end
    return n
end

-- the item in their slot 7 -> link, item id, equip location
function C.TradeTarget()
    local link = pc(_G.GetTradeTargetItemLink, 7)
    if type(link) ~= "string" or secret(link) then return nil end
    local I = _G.C_Item
    local loc = select(4, pc(I and I.GetItemInfoInstant or _G.GetItemInfoInstant, link)) or select(9, ns.Compat.ItemInfo(link))
    return link, idOf(link), loc
end
-- -> { { spell, name, label, asked, lacking } }: your enchants that fit their item, asked first, then grey level highest first
function C.TradeEnchants()
    local _, _, loc = C.TradeTarget()
    local pf = ns.Compat.TradeFrame()
    local ts = loc and pf and pf:IsShown() and ns.Compat.TradeSkill() -- the Enchanting window must be open (CraftRecipe needs it)
    if not ts then return {} end
    local partner = pc(_G.UnitGUID, "NPC")
    local asked = (not secret(partner) and C.asked[partner or ""]) or {}
    local recOf, out = C.RecOf(), {}
    for _, r in ipairs(ts.rows) do
        if not r.itemId and C.EnchantFits(r.name, loc) then
            local lacking = false
            for _, rg in ipairs(r.reagents) do if (rg.have or 0) < rg.need then lacking = true end end
            local rec = recOf(r)
            out[#out + 1] = { spell = r.spellId, name = r.name, label = r.name:gsub("^Enchant ", ""), asked = asked[r.spellId] or false,
                lacking = lacking, grey = rec and num(rec.gr) or 0 }
        end
    end
    table.sort(out, function(a, b)
        if a.asked ~= b.asked then return a.asked end
        if a.grey ~= b.grey then return a.grey > b.grey end
        return a.name < b.name
    end)
    return out
end

-- PreClick of a row: start the enchant so the secure click on their slot lands it; else turn the click off
function C.TradePreClick(btn)
    if pc(_G.InCombatLockdown) then return false end -- the strip is hidden in combat; attributes are locked there anyway
    btn:SetAttribute("type", nil)
    if not btn.spell then return false end
    if pc(_G.IsModifierKeyDown) or pc(_G.SpellIsTargeting) then return false end -- a modified click / a spell already waiting: nothing
    if not ns.Compat.Craft(btn.spell, 1) then return false end
    btn:SetAttribute("type", "click")
    return true
end

local tp -- the strip: parented to UIParent (a protected frame inside TradeFrame would lock it in combat), anchored beside it
C.TRADE_ROWS = 8
function C.TradePanel() return tp end
local function tradeHide() -- secure children make the strip protected: never Hide() it in combat (PLAYER_REGEN_DISABLED already did)
    if not tp or pc(_G.InCombatLockdown) then return end
    tp:Hide(); tp:ClearAllPoints()
end
function C.TradeRefresh()
    local tf = _G.TradeFrame
    if pc(_G.InCombatLockdown) or not (_G.CreateFrame and tf and _G.TradeRecipientItem7ItemButton) then return end
    local list = C.TradeEnchants()
    if #list == 0 then return tradeHide() end
    if not tp then
        local ok, f = pcall(_G.CreateFrame, "Frame", "TorporSimTradeEnchants", _G.UIParent)
        if not ok or not f then return end
        tp = f
        f:SetSize(220, 24 + C.TRADE_ROWS * 20)
        local bg = f:CreateTexture(nil, "BACKGROUND"); bg:SetAllPoints(); bg:SetColorTexture(0.05, 0.05, 0.08, 0.92)
        f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(14, 14); f.icon:SetPoint("TOPLEFT", 6, -6) -- their item
        f.head = fs(f, -6, 14, 0.94, 0.73, 0.22); f.head:SetPoint("TOPLEFT", 24, -6); f.head:SetWidth(190)
        f.rows, f.off = {}, 0
        for i = 1, C.TRADE_ROWS do
            local b = _G.CreateFrame("Button", "TorporSimTradeEnchant" .. i, f, "SecureActionButtonTemplate")
            b:SetSize(208, 18); b:SetPoint("TOPLEFT", 6, -22 - (i - 1) * 20)
            pcall(b.RegisterForClicks, b, "AnyUp") -- up only: a down+up pair would start the enchant twice
            b:SetAttribute("clickbutton", _G.TradeRecipientItem7ItemButton)
            local ic = b:CreateTexture(nil, "ARTWORK"); ic:SetSize(14, 14); ic:SetPoint("LEFT", 0, 0); ic:SetTexture("Interface\\Icons\\Trade_Engraving")
            b.text = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.text:SetPoint("LEFT", 18, 0); b.text:SetWidth(190); b.text:SetJustifyH("LEFT")
            b:SetScript("PreClick", function(self) C.TradePreClick(self) end)
            f.rows[i] = b
        end
        f:EnableMouseWheel(true)
        f:SetScript("OnMouseWheel", function(_, d) f.off = math.max(0, math.min(#(f.list or {}) - C.TRADE_ROWS, f.off - d)); C.TradeRefresh() end)
    end
    tp.list, tp.off = list, math.max(0, math.min(tp.off, #list - C.TRADE_ROWS))
    local link = C.TradeTarget()
    local I = _G.C_Item
    tp.icon:SetTexture(select(5, pc(I and I.GetItemInfoInstant or _G.GetItemInfoInstant, link or "")) or "Interface\\Icons\\INV_Misc_QuestionMark")
    tp.head:SetText(L["Your enchants for"] .. " " .. (tostring(link or ""):match("%[(.-)%]") or "?"))
    for i, b in ipairs(tp.rows) do
        local e = list[i + tp.off]
        b.spell = e and e.spell
        b:SetShown(e ~= nil)
        if e then
            b.text:SetText((e.asked and ("|cff4CC26A" .. L["asked"] .. "|r ") or "") .. e.label)
            if e.lacking then b.text:SetTextColor(0.5, 0.5, 0.5) else b.text:SetTextColor(1, 1, 1) end
        end
    end
    tp:ClearAllPoints(); tp:SetPoint("TOPLEFT", tf, "TOPRIGHT", 2, -10)
    tp:Show()
end


---------------------------------------------------------------- F067 cross-alt craftable counts, reverse sub-craft tree, crafter names
-- Alt names and their stock stay on this machine: the dock shows them, John's tools return counts only, nothing goes to the server.
-- recipe (Crafts data): {s spell, i item, n name, m made, r = {id, need, id, need ...}}; holders: {{name, items = {{id, n}}}}
local function stockOf(items) local t = {}; for _, e in ipairs(type(items) == "table" and items or {}) do if type(e) == "table" and e[1] then t[e[1]] = (t[e[1]] or 0) + (num(e[2]) or 1) end end return t end
-- how many crafts each holder's own stock allows -> {{name, n}} (n >= 1), most first
function C.AltCounts(rec, holders)
    local out, r = {}, type(rec) == "table" and rec.r or {}
    if #r < 2 then return out end
    for _, h in ipairs(holders or {}) do
        local have, n = stockOf(h.items), nil
        for i = 1, #r - 1, 2 do
            local k = math.floor((have[r[i]] or 0) / math.max(1, r[i + 1]))
            n = n and math.min(n, k) or k
        end
        if n and n >= 1 then out[#out + 1] = { name = h.name, n = n } end
    end
    table.sort(out, function(a, b) if a.n ~= b.n then return a.n > b.n end return tostring(a.name) < tostring(b.name) end)
    return out
end
-- what uses this item as a reagent, and what those make in turn: {{name, spell, item, depth}} depth first in data order, each once
function C.Reverse(itemId, recs, maxDepth)
    local out, seen = {}, {}
    local function walk(id, depth)
        if depth > (maxDepth or 3) then return end
        for _, rec in ipairs(recs or {}) do
            local r = rec.r or {}
            local uses = false
            for i = 1, #r - 1, 2 do if r[i] == id then uses = true end end
            local key = rec.s or rec.i or rec.n
            if uses and not seen[key] then
                seen[key] = true
                out[#out + 1] = { name = rec.n, spell = rec.s, item = rec.i, depth = depth }
                if rec.i then walk(rec.i, depth + 1) end
            end
        end
    end
    walk(itemId, 1)
    return out
end
-- crafted-upgrade source: an alt of mine first (crafters[item] = alt name, "" = me, not a source), else a guild crafter on my realm
-- and faction (guild[item] = {{name, realm, faction}}; names of non-guild players never come in here) -> name | nil
function C.CrafterLabel(itemId, crafters, guild, me)
    local a = crafters and crafters[itemId]
    if type(a) == "string" and a ~= "" then return a end
    for _, g in ipairs(guild and guild[itemId] or {}) do
        if type(g) == "table" and g.name and (not me or (g.realm == me.realm and g.faction == me.faction)) then return g.name end
    end
end
-- the dock line: "Smithy 2, Banky 1" (top 3, "+n" for the rest) | nil
function C.CountsLine(list)
    if type(list) ~= "table" or #list == 0 then return nil end
    local t = {}
    for i = 1, math.min(3, #list) do t[i] = tostring(list[i].name) .. " " .. tostring(list[i].n) end
    return table.concat(t, ", ") .. (#list > 3 and (" +" .. (#list - 3)) or "")
end
-- does this alt's read recipe list (account mirror Crafts.Mirror) hold the recipe? an alt whose list was never read knows nothing here
local function altKnows(key, rec)
    local ca = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.craftAlts) == "table" and _G.TorporSimDB.craftAlts[key]
    for _, p in pairs(type(ca) == "table" and type(ca.profs) == "table" and ca.profs or {}) do
        for _, r in ipairs(type(p) == "table" and type(p.recipes) == "table" and p.recipes or {}) do
            if type(r) == "table" and ((rec.s and r.spellId == rec.s) or (rec.i and r.itemId == rec.i and not r.spellId)) then return true end
        end
    end
    return false
end
local function meInfo()
    return { realm = ns.RealmName and ns.RealmName() or pc(_G.GetRealmName), faction = pc(_G.UnitFactionGroup, "player") }
end
-- alts that know rec, on my realm and faction, with their stock (bags, reagent, bank; locations never seen are skipped, not zero)
function C.Holders(exclude, rec, me)
    local CH, out = ns.Chars, {}
    if not (CH and CH.Rows and CH.Items and rec) then return out end
    me = me or meInfo()
    for _, row in ipairs(CH.Rows()) do
        local e = row.e
        local sameRealm = not me.realm or not e.realm or e.realm == me.realm
        local sameFaction = not me.faction or not e.faction or e.faction == me.faction
        if row.key ~= exclude and sameRealm and sameFaction and altKnows(row.key, rec) then
            local items = {}
            for _, w in ipairs({ "bags", "reagent", "bank" }) do for _, it in ipairs(CH.Items(e, w) or {}) do items[#items + 1] = it end end
            out[#out + 1] = { name = select(2, CH.DisplayName(e, row.key)), items = items }
        end
    end
    return out
end
-- "Alts can craft: Smithy 2" for a recipe | nil
function C.DockLine(rec)
    local line = rec and C.CountsLine(C.AltCounts(rec, C.Holders(ns.CharKey and ns.CharKey(), rec)))
    return line and (L["Alts can craft"] .. ": " .. line) or nil
end
function recByItemOrSpell(spell)
    local CB = ns.Crafts
    local data = CB and CB.Data and CB.Data()
    for _, pd in pairs(data and data.profs or {}) do for _, r in ipairs(pd.recipes or {}) do if r.s == spell then return r, data end end end
end
function C.RecipesAll()
    local CB, out = ns.Crafts, {}
    local data = CB and CB.Data and CB.Data()
    for _, pd in pairs(data and data.profs or {}) do for _, r in ipairs(pd.recipes or {}) do out[#out + 1] = r end end
    return out
end

-- John (F300): which of your enchants fit the item they put in trade; the cast itself is a secure click, never a tool
function C.RegisterTools()
    local TL = ns.Tools
    if C.toolsDone or not (TL and TL.Register) then return end
    C.toolsDone = true
    TL.Register("craft.alt_counts", { kind = "read", desc = "How many of a recipe (spell id) you can craft from your own stock, and how many of your alts could from theirs (counts only, no names)",
        args = { spell = { type = "id", req = true } }, returns = "{ me, alts = n alts that can craft it, total }",
        run = function(a)
            local rec = recByItemOrSpell(a.spell)
            if not rec then return { me = 0, alts = 0, total = 0 } end
            local items = {}
            for i = 1, #(rec.r or {}) - 1, 2 do items[#items + 1] = { rec.r[i], num((ns.Compat.ItemCount(rec.r[i], true))) or 0 } end
            local mine = C.AltCounts(rec, { { name = "me", items = items } })
            local alts, total = C.AltCounts(rec, C.Holders(ns.CharKey and ns.CharKey(), rec)), 0
            for _, e in ipairs(alts) do total = total + e.n end
            return { me = mine[1] and mine[1].n or 0, alts = #alts, total = total + (mine[1] and mine[1].n or 0) }
        end })
    TL.Register("craft.uses", { kind = "read", desc = "What recipes use an item as a reagent, and what those make in turn (depth 1-3, top 12)",
        args = { item = { type = "id", req = true } }, returns = "{ n, list = { { name, spell, depth } } }",
        run = function(a)
            local l, out = C.Reverse(a.item, C.RecipesAll(), 3), {}
            for i = 1, math.min(12, #l) do out[i] = { name = l[i].name, spell = l[i].spell, depth = l[i].depth } end
            return { n = #l, list = out }
        end })
    TL.Register("craft.dock", { kind = "read", desc = "The craft helper beside or under the profession window: whether it is mounted and shown, and where (tab = in the queue drawer, beside)",
        returns = "{ mounted, shown, placed }",
        run = function()
            local d = _G.TorporSimCraftDock
            if type(d) ~= "table" then return { mounted = false, shown = false } end
            return { mounted = true, shown = d:IsShown() and true or false, placed = d.placed } end })
    TL.Register("enchant.fits", { kind = "read", desc = "In a trade: your enchants (spell ids) that fit the item in their will-not-be-traded slot, asked-for first (top 4)",
        returns = "{ item | nil, n, list = { { s = spell, a = asked, m = mats missing } } }",
        run = function()
            local l, out = C.TradeEnchants(), {}
            for i = 1, math.min(4, #l) do out[i] = { s = l[i].spell, a = l[i].asked, m = l[i].lacking } end
            return { item = select(2, C.TradeTarget()), n = #l, list = out }
        end })
    -- F361: counts only; alt names are owner-only data and never reach John
    TL.Register("craft.who", { kind = "read", desc = "Who on this account can craft an item (or learn its recipe): counts of own characters, never their names",
        args = { item = { type = "id", req = true } }, returns = "{ prof, req, me = you know it, can, learn, ready = could learn now } | true (not crafted)",
        run = function(a)
            local w = ns.Crafts and ns.Crafts.WhoCanCraft and ns.Crafts.WhoCanCraft(a.item)
            if not w then return nil end
            local me, ready = false, 0
            for _, r in ipairs(w.can) do if r.me then me = true end end
            for _, r in ipairs(w.learn) do if r.ready then ready = ready + 1 end end
            return { prof = w.prof, req = w.req, me = me, can = #w.can, learn = #w.learn, ready = ready }
        end })
    -- F392: the profession dock's 'Only upgrades' filter. A setting only (one boolean); no craft is started from here.
    TL.Register("craft.upgrades_count", { kind = "read", desc = "Profession dock: how many recipes in the open profession make an upgrade for you (Wanted/BiS), and whether the Only upgrades filter is on",
        returns = "{ n, on, plan = a plan is imported }",
        run = function() return { n = ns.Compat.TradeSkill() and (C.UpgradeAvailable() and C.UpgradeCount() or 0) or nil, on = C.OnlyUpgrades(), plan = C.UpgradeAvailable() } end })
    TL.Register("craft.upgrades_only", { kind = "action", desc = "Turn the profession dock's Only upgrades filter on or off (no arg: flip it)",
        args = { on = { type = "boolean" } },
        returns = "{ on }",
        run = function(a)
            local on = a and a.on
            if type(on) ~= "boolean" then on = not C.OnlyUpgrades() end
            C.SetOnlyUpgrades(on)
            pcall(C.Refresh)
            return { on = C.OnlyUpgrades() }
        end })
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_LOGIN", "TRADE_SHOW", "TRADE_CLOSED", "TRADE_TARGET_ITEM_CHANGED", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_CLOSE", "PLAYER_REGEN_DISABLED",
        "PLAYER_REGEN_ENABLED", "CHAT_MSG_WHISPER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER" }) do
        pcall(f.RegisterEvent, f, e)
    end
    local refresh = GW("Craft", function() if _G.TradeFrame and _G.TradeFrame:IsShown() then C.TradeRefresh() end end)
    f:SetScript("OnEvent", GW("Craft", function(_, e, text, ...)
        if e == "PLAYER_LOGIN" then C.RegisterTools()
        elseif e:find("^CHAT_MSG_") then C.MarkAsk(text, (select(11, ...))) -- arg12: sender GUID
            if tp and tp:IsShown() then C.TradeRefresh() end
        elseif e == "TRADE_CLOSED" or e == "PLAYER_REGEN_DISABLED" then tradeHide()
        elseif e ~= "TRADE_SKILL_LIST_UPDATE" or (_G.TradeFrame and _G.TradeFrame:IsShown()) then
            local T = _G.C_Timer
            if T and T.After then pcall(T.After, 0.2, refresh) else refresh() end -- the slot's item info settles a frame later
        end
    end))
end
