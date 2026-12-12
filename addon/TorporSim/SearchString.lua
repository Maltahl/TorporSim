-- TorporSim: AH search strings + saved searches (F375, clean-room spec tsm-ah-shopping.md S1-S3; merged F092 stat search + vendor
-- search box). One text box: parts separated by '/', the first is the name ("=name" exact), the rest are filters in any order:
--   10-20 | lvl 10-20 (required level) · ilvl 50-60 | ilvl 50 · poor..legendary | q0..q5 · usable · a category path (armor/cloth)
--   max <price string> (PriceString.lua: 5g20s, 90% mv) · qty 20 · upgrade (the plan's EP) · stat agi (F092: the item has the stat)
-- ';' runs several searches one after another; the results merge, each item once at its cheapest, gear variants grouped per row.
-- An unknown part blocks the search with a hint. Recent strings per character (30), named saved searches per account (100, rename,
-- reorder, import/export one per line "name: text"). Grammar and names are ours; no TradeSkillMaster source of any kind.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local SS = { RECENT = 30, SAVED_MAX = 100, TEXT_MAX = 300 }
ns.SearchString = SS

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end
local function split(s, sep) -- keeps empty pieces ("/armor" -> "", "armor")
    local out, i = {}, 1
    while true do
        local j = s:find(sep, i, true)
        if not j then out[#out + 1] = s:sub(i); return out end
        out[#out + 1] = s:sub(i, j - 1); i = j + 1
    end
end

SS.QUALITY = { poor = 0, common = 1, uncommon = 2, rare = 3, epic = 4, legendary = 5 }
-- F092: stat names -> GetItemStats keys
local ST = { str = "STRENGTH", agi = "AGILITY", sta = "STAMINA", int = "INTELLECT", spi = "SPIRIT", hit = "HIT_RATING", crit = "CRIT_RATING",
    ap = "ATTACK_POWER", sp = "SPELL_POWER", def = "DEFENSE_SKILL_RATING", mp5 = "MANA_REGENERATION", armor = "ARMOR", block = "BLOCK_RATING", dodge = "DODGE_RATING" }
local LONG = { strength = "str", agility = "agi", stamina = "sta", intellect = "int", spirit = "spi", defense = "def", ["attack power"] = "ap", ["spell power"] = "sp" }
SS.STATS = {}
for k, v in pairs(ST) do SS.STATS[k] = (k == "armor" and "RESISTANCE0_NAME") or ("ITEM_MOD_" .. v .. "_SHORT") end
for k, v in pairs(LONG) do SS.STATS[k] = SS.STATS[v] end

---------------------------------------------------------------- categories (AuctionCategories tree)
local function findCat(level, p)
    if type(level) ~= "table" then return nil end
    for _, c in ipairs(level) do if type(c) == "table" and type(c.name) == "string" and c.name:lower() == p then return c end end
    for _, c in ipairs(level) do if type(c) == "table" and type(c.name) == "string" and c.name:lower():sub(1, #p) == p then return c end end
end
-- walk s.catPath in the tree -> s (filters, catName) | nil, err
function SS.Resolve(s, cats)
    if not s.catPath then return s end
    if type(cats) ~= "table" then return nil, string.format(L["unknown filter: %s (categories show once the auction house has been opened)"], s.catPath[1]) end
    local level, c = cats, nil
    for _, p in ipairs(s.catPath) do
        c = findCat(level, p)
        if not c then return nil, string.format(L["unknown filter: %s"], p) end
        level = c.subCategories
    end
    s.filters, s.catName, s.catPath = c.filters, c.name, nil
    return s
end

---------------------------------------------------------------- the grammar (pure)
local function range(p, pre)
    local a, b = p:match("^" .. pre .. "(%d+)%s*%-%s*(%d+)$")
    if a then return num(a), num(b) end
    if pre ~= "" then a = p:match("^" .. pre .. "(%d+)$"); if a then return num(a), nil end end
end
-- one search: "name/part/part" -> s | nil, err. cats nil: words that are no filter are kept as a category path (SS.Resolve later)
function SS.ParseOne(raw, cats)
    local parts = split(trim(raw), "/")
    local name = trim(parts[1]):lower()
    local s = { raw = trim(raw), text = name }
    if name:sub(1, 1) == "=" then s.exact, s.text = true, trim(name:sub(2)) end
    local level, inCat = cats, false
    for i = 2, #parts do
        local p = trim(parts[i]):lower():gsub("%s+", " ")
        local a, b = range(p, "")
        if not a then a, b = range(p, "lvl ?") end
        local ia, ib = range(p, "ilvl ?")
        if p == "" then -- "a//b": nothing
        elseif ia then
            if ib and ib < ia then return nil, string.format(L["bad range: %s"], p) end
            s.minIlvl, s.maxIlvl = ia, ib
        elseif a then
            if b and b < a then return nil, string.format(L["bad range: %s"], p) end
            s.minLevel, s.maxLevel = a, b
        elseif SS.QUALITY[p] or p:match("^q[0-5]$") then s.quality = SS.QUALITY[p] or num(p:sub(2))
        elseif p == "usable" then s.usable = true
        elseif p == "upgrade" then s.upgrade = true
        elseif p:match("^max ") then
            local e = trim(p:sub(5))
            local PS = ns.PriceString
            local ok, err = true, nil
            if PS and PS.Check then ok, err = PS.Check(e) end
            if not ok then return nil, string.format(L["bad price: %s"], tostring(err)) end
            s.max = e
        elseif p:match("^qty %d+$") then s.qty = num(p:sub(5))
        elseif p:match("^stat ") then
            local k = SS.STATS[trim(p:sub(6))]
            if not k then return nil, string.format(L["unknown stat: %s"], trim(p:sub(6))) end
            s.stats = s.stats or {}; s.stats[#s.stats + 1] = k
        elseif cats then -- a category path: each part one level deeper
            local c = findCat(inCat and level or cats, p)
            if not c then return nil, string.format(L["unknown filter: %s"], p) end
            s.filters, s.catName, level, inCat = c.filters, c.name, c.subCategories, true
        elseif not p:find("%d") then s.catPath = s.catPath or {}; s.catPath[#s.catPath + 1] = p
        else return nil, string.format(L["unknown filter: %s"], p) end
    end
    return s
end
-- the whole box: "a; b/common" -> {s, ...} | nil, err (empty searches dropped)
function SS.Parse(text, cats)
    local out = {}
    for _, piece in ipairs(split(tostring(text or ""), ";")) do
        if trim(piece) ~= "" then
            local s, e = SS.ParseOne(piece, cats)
            if not s then return nil, e end
            out[#out + 1] = s
        end
    end
    return out
end
-- Parse + Resolve every category path
function SS.ParseAll(text, cats)
    local l, e = SS.Parse(text, cats)
    if not l then return nil, e end
    for _, s in ipairs(l) do local ok, err = SS.Resolve(s, cats); if not ok then return nil, err end end
    return l
end

---------------------------------------------------------------- results (pure)
-- does a result row pass s's post-filters? o.info(id) -> name, itemLevel, reqLevel; o.stats(id) -> {KEY = n}; o.price(text, id) -> copper
function SS.Keep(row, s, o)
    if not s then return true end
    o = o or {}
    local n, il, req
    if o.info then n, il, req = o.info(row.id) end
    if s.exact and tostring(row.name or n or ""):lower() ~= s.text then return false end
    if s.minIlvl or s.maxIlvl then
        local lv = (num(row.level) or 0) > 0 and num(row.level) or num(il)
        if not lv or (s.minIlvl and lv < s.minIlvl) or (s.maxIlvl and lv > s.maxIlvl) then return false end
    end
    req = num(req)
    if req and ((s.minLevel and req < s.minLevel) or (s.maxLevel and req > s.maxLevel)) then return false end
    if s.stats then
        local st = o.stats and o.stats(row.id)
        for _, k in ipairs(s.stats) do if not (type(st) == "table" and (num(st[k]) or 0) > 0) then return false end end
    end
    if s.upgrade and row.ep == nil then return false end
    if s.max then
        local v = o.price and o.price(s.max, row.id)
        if not (num(v) and num(row.min) and row.min <= v) then return false end
    end
    return true
end
local function vkey(r) local k = type(r.key) == "table" and r.key or {}; return tostring(num(k.itemLevel) or r.level or 0) .. ":" .. tostring(k.itemSuffix or 0) end
-- merge rows into acc ({by = {[id] = row}, list}): each item once, its cheapest variant shown, row.variants = {{key, min, level, avail}}
-- cheapest first; the same item key twice (another search, another page) is no new variant
function SS.Merge(acc, rows)
    acc = acc or { by = {}, list = {} }
    for _, r in ipairs(rows or {}) do
        local vs = r.variants or { { key = r.key, level = r.level, min = r.min, avail = num(r.avail) or 0 } } -- a merged row brings its own
        local g = acc.by[r.id]
        if not g then g = r; g.variants, g.seen = {}, {}; acc.by[r.id] = g; acc.list[#acc.list + 1] = g end
        for _, x in ipairs(vs) do
            local k = vkey(x)
            local v = g.seen[k]
            if not v then v = { key = x.key, level = x.level, min = x.min, avail = x.avail }; g.seen[k] = v; g.variants[#g.variants + 1] = v
            elseif num(x.min) and (not num(v.min) or x.min < v.min) then v.min = x.min end
        end
        if r ~= g and r.want then g.want = r.want end
        table.sort(g.variants, function(a, b) return (num(a.min) or math.huge) < (num(b.min) or math.huge) end)
        local best, total = g.variants[1], 0
        for _, x in ipairs(g.variants) do total = total + (x.avail or 0) end
        g.min, g.key, g.level, g.avail = best.min, best.key, best.level, total
        local ref = num(g.mv) or num(g.tsm)
        g.pct = (num(g.min) and ref and ref > 0) and math.floor((g.min / ref - 1) * 100 + 0.5) or nil
    end
    return acc
end

---------------------------------------------------------------- recent (per character) and saved (per account)
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    c.browse = type(c.browse) == "table" and c.browse or {}
    c.browse.recent = type(c.browse.recent) == "table" and c.browse.recent or {}
    return c.browse
end
function SS.Recent() return cdb().recent end
function SS.Remember(text)
    text = trim(text):sub(1, SS.TEXT_MAX)
    if text == "" then return end
    local r = cdb().recent
    for i = #r, 1, -1 do if r[i] == text then table.remove(r, i) end end
    table.insert(r, 1, text)
    while #r > SS.RECENT do table.remove(r) end
end
local function adb()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ahSearches) ~= "table" then d.ahSearches = {} end
    return d.ahSearches
end
function SS.Saved() return adb() end
local function cleanName(n) return trim(tostring(n or ""):gsub(":", "")):sub(1, 40) end
-- save (or replace by name) -> index | nil, err. Categories are checked when the search runs (the tree needs the AH once)
function SS.Save(name, text)
    text = trim(text)
    name = cleanName(name ~= nil and name ~= "" and name or text)
    if text == "" or name == "" then return nil, L["empty search"] end
    if #text > SS.TEXT_MAX then return nil, string.format(L["at most %d letters"], SS.TEXT_MAX) end -- SavedVariables stay bounded
    local ok, e = SS.Parse(text, nil)
    if not ok then return nil, e end
    local l = adb()
    for i, x in ipairs(l) do if x.name == name then x.text = text; return i end end
    if #l >= SS.SAVED_MAX then return nil, string.format(L["at most %d saved searches"], SS.SAVED_MAX) end
    l[#l + 1] = { name = name, text = text }
    return #l
end
-- edit row i in place (same checks as Save) -> i | nil, err
function SS.Edit(i, name, text)
    local x = adb()[i]
    if not x then return nil, L["empty search"] end
    text = trim(text)
    if text == "" then return nil, L["empty search"] end
    if #text > SS.TEXT_MAX then return nil, string.format(L["at most %d letters"], SS.TEXT_MAX) end
    local ok, e = SS.Parse(text, nil)
    if not ok then return nil, e end
    SS.Rename(i, name); x.text = text
    return i
end
function SS.Rename(i, name) local x = adb()[i]; name = cleanName(name); if x and name ~= "" then x.name = name; return true end end
function SS.Remove(i) if adb()[i] then table.remove(adb(), i); return true end end
function SS.Move(i, d)
    local l, j = adb(), i + d
    if not (l[i] and l[j]) then return false end
    l[i], l[j] = l[j], l[i]
    return true
end
function SS.Export()
    local out = {}
    for _, x in ipairs(adb()) do out[#out + 1] = x.name .. ": " .. x.text end
    return table.concat(out, "\n")
end
-- one saved search per line, "name: text" or just the text -> added, {err}
function SS.Import(text)
    local n, errs = 0, {}
    for _, line in ipairs(split(tostring(text or ""):gsub("\r", ""), "\n")) do
        line = trim(line)
        if line ~= "" then
            local name, t = line:match("^([^:]-):%s+(.+)$")
            local ok, e = SS.Save(name or line, t or line)
            if ok then n = n + 1 else errs[#errs + 1] = line .. ": " .. tostring(e) end
        end
    end
    return n, errs
end
-- Search All: every search of the saved lines (all, or ticked[i]) -> {s}, {err}
function SS.AllSearches(ticked, cats)
    local out, errs = {}, {}
    for i, x in ipairs(adb()) do
        if not ticked or ticked[i] then
            local l, e = SS.ParseAll(x.text, cats)
            if l then for _, s in ipairs(l) do s.saved = x.name; out[#out + 1] = s end else errs[#errs + 1] = x.name .. ": " .. tostring(e) end
        end
    end
    return out, errs
end

---------------------------------------------------------------- vendor search box (F092): the same grammar over a merchant's items
-- item = {id, name, price (copper per buy), q, usable}; stats(id) optional
function SS.VendorKeep(item, s, stats)
    if not s then return true end
    local n = tostring(item.name or ""):lower()
    if s.exact then if n ~= s.text then return false end
    elseif s.text ~= "" and not n:find(s.text, 1, true) then return false end
    if s.quality and (num(item.q) or 0) < s.quality then return false end
    if s.usable and item.usable == false then return false end
    if s.max then
        local PS = ns.PriceString
        local v = PS and PS.Value and PS.Value(s.max, item.id)
        if not (v and num(item.price) and item.price <= v) then return false end
    end
    if s.stats then
        local st = stats and stats(item.id)
        for _, k in ipairs(s.stats) do if not (type(st) == "table" and (num(st[k]) or 0) > 0) then return false end end
    end
    return true
end

-- the client: a box over the merchant's items; items that do not match fade, Enter turns to the first page with a match
local function pc(f, ...) if type(f) ~= "function" then return nil end local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2) end end
local function merchantItem(i)
    local CM = _G.C_MerchantFrame
    local name, price, usable
    if CM and CM.GetItemInfo then
        local t = pc(CM.GetItemInfo, i)
        if type(t) == "table" then name, price, usable = t.name, t.price, t.isUsable end
    else
        local r = { pc(_G.GetMerchantItemInfo, i) }
        name, price, usable = r[1], r[3], r[7]
    end
    if not name then return nil end
    local link = pc(_G.GetMerchantItemLink, i)
    local id = link and num(tostring(link):match("item:(%d+)"))
    local q = link and select(3, pc(_G.GetItemInfo, link))
    return { id = id, name = name, price = num(price), q = num(q), usable = usable, link = link }
end
local function statsOf(id) local f = (_G.C_Item and _G.C_Item.GetItemStats) or _G.GetItemStats; return id and f and pc(f, "item:" .. id) end
SS.vendor = { s = nil }
function SS.VendorPaint()
    local V, MF = SS.vendor, _G.MerchantFrame
    if not (MF and V.box) then return end
    local per = num(_G.MERCHANT_ITEMS_PER_PAGE) or 10
    local page = num(MF.page) or 1
    local onBuy = (MF.selectedTab or 1) == 1
    local hits, pages = 0, {}
    if V.s and onBuy then
        for i = 1, num(pc(_G.GetMerchantNumItems)) or 0 do
            local it = merchantItem(i)
            if it and SS.VendorKeep(it, V.s, statsOf) then hits = hits + 1; pages[math.floor((i - 1) / per) + 1] = true end
        end
    end
    for k = 1, per do
        local b = _G["MerchantItem" .. k]
        if b and b.SetAlpha then
            local it = V.s and onBuy and merchantItem((page - 1) * per + k)
            pcall(b.SetAlpha, b, (it and not SS.VendorKeep(it, V.s, statsOf)) and 0.25 or 1)
        end
    end
    local pl = {}
    for p in pairs(pages) do pl[#pl + 1] = p end
    table.sort(pl)
    V.pages = pl
    if V.hint then V.hint:SetText(V.err and ("|cffD92B2B" .. V.err .. "|r") or (V.s and string.format(L["%d found, page %s"], hits, #pl > 0 and table.concat(pl, ", ") or "-")) or "") end
end
function SS.VendorSearch(text)
    local V = SS.vendor
    local l, e = SS.Parse(text, nil)
    V.err = not l and e or nil
    V.s = l and l[1] and not l[1].catPath and l[1] or nil
    if l and l[1] and l[1].catPath then V.err = string.format(L["unknown filter: %s"], l[1].catPath[1]) end
    SS.VendorPaint()
end
function SS.VendorBuild()
    local MF, Th = _G.MerchantFrame, ns.Theme
    if SS.vendor.box or not (MF and _G.CreateFrame) then return end
    local ok, box = pcall(_G.CreateFrame, "EditBox", nil, MF, "InputBoxTemplate")
    if not ok or not box then return end
    box:SetSize(150, 20); box:SetPoint("TOPRIGHT", MF, "TOPRIGHT", -40, -32); box:SetAutoFocus(false)
    box:SetScript("OnTextChanged", function(self) SS.VendorSearch(self:GetText()) end)
    box:SetScript("OnEscapePressed", function(self) self:SetText(""); self:ClearFocus() end)
    box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
        local p = SS.vendor.pages and SS.vendor.pages[1]
        if p and MF.page ~= p and _G.MerchantFrame_Update then MF.page = p; pcall(_G.MerchantFrame_Update) end
    end)
    box.tip = L["Search the vendor: name/max 5s/uncommon/usable/stat sta"]
    local hint = box:CreateFontString(nil, "OVERLAY", Th and "TorporMuted" or "GameFontNormalSmall")
    hint:SetPoint("TOPRIGHT", box, "BOTTOMRIGHT", 0, -1)
    SS.vendor.box, SS.vendor.hint = box, hint
    if _G.hooksecurefunc and _G.MerchantFrame_Update then pcall(_G.hooksecurefunc, "MerchantFrame_Update", function() pcall(SS.VendorPaint) end) end
end
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    pcall(fr.RegisterEvent, fr, "MERCHANT_SHOW")
    fr:SetScript("OnEvent", function() pcall(SS.VendorBuild); pcall(SS.VendorPaint) end)
end

---------------------------------------------------------------- John's tools (F300): searching is safe; buying stays a click in Browse
local TL = ns.Tools
if TL and TL.Register then
    local function cats() return type(_G.AuctionCategories) == "table" and _G.AuctionCategories or nil end
    TL.Register("ahsearch.check", { kind = "read", desc = "Check an AH search string (name/10-20/ilvl 50-60/uncommon/usable/armor/cloth/max 90% mv/qty 20/upgrade/stat agi; ';' = several)",
        args = { text = { type = "string", req = true, max = 300 } }, returns = "{ ok, err, n }",
        run = function(a) local l, e = SS.ParseAll(a.text, cats()); return { ok = l and true or false, err = e, n = l and #l or 0 } end })
    TL.Register("ahsearch.recent", { kind = "read", desc = "The player's recent AH search strings, newest first", returns = "{ text }",
        run = function() return SS.Recent() end })
    TL.Register("ahsearch.saved", { kind = "read", desc = "The player's named saved AH searches in their order", returns = "{ { name, text } }",
        run = function() local out = {}; for i, x in ipairs(SS.Saved()) do out[i] = { name = x.name, text = x.text } end return out end })
    TL.Register("ahsearch.save", { kind = "action", desc = "Save an AH search string under a name (same name replaces)",
        args = { name = { type = "string", req = true, max = 40 }, text = { type = "string", req = true, max = 300 } }, returns = "{ index }",
        run = function(a) local i, e = SS.Save(a.name, a.text); if not i then error(e, 0) end return { index = i } end })
    TL.Register("ahsearch.run", { kind = "action", desc = "Run an AH search string on the Browse page (live with the AH open, else the last scan)",
        args = { text = { type = "string", req = true, max = 300 } }, returns = "{ status }",
        run = function(a)
            local B = ns.Browse
            if not (B and B.Run) then error("no Browse page", 0) end
            local ok, e = B.Run(a.text)
            if not ok then error(e or "not run", 0) end
            return { status = B.V.status }
        end })
    TL.Register("ahsearch.run_saved", { kind = "action", desc = "Run one saved AH search by name, or all of them (Search All: each item once, cheapest)",
        args = { name = { type = "string", max = 40 } }, returns = "{ status }",
        run = function(a)
            local B = ns.Browse
            if not (B and B.RunSaved) then error("no Browse page", 0) end
            local tick
            if a.name then for i, x in ipairs(SS.Saved()) do if x.name == a.name then tick = { [i] = true } end end; if not tick then error("no saved search of that name", 0) end end
            local ok, e = B.RunSaved(tick)
            if not ok then error(e or "not run", 0) end
            return { status = B.V.status }
        end })
    TL.Register("ahsearch.results", { kind = "read", desc = "The Browse page's current results (up to 10): item id, name, lowest, variants",
        returns = "{ { id, name, min, variants } }", run = function()
            local B, out = ns.Browse, {}
            for i, r in ipairs(B and B.V and B.V.rows or {}) do
                if i > 10 then break end
                out[i] = { id = r.id, name = r.name, min = r.min, variants = r.variants and #r.variants or 1 }
            end
            return out
        end })
end

return SS
