-- TorporSim: groups + operations (F376, clean-room spec tsm-ah-auctioning.md A1/A2; merged F288 posting floors + ask before a bad
-- post). Items sit in a tree of named groups ("Herbs/Classic"); an item is in at most one group, ungrouped items are the implicit
-- base group (never auctioned by default). Each group names one operation per kind (auction, shop, snipe, craft, mail); a sub-group
-- inherits its parent's unless it sets its own. An operation is a named, shared settings set; its price fields are price strings
-- (PriceString.lua, F373) checked at save. F288's per-item floors (TorporSimDB.post[id].floor) import as the group "Posting" whose
-- auction operation's min is the price-string source `floor`. Posting under an item's min asks first (the popup's Yes is the
-- hardware click that posts). The post scan, sniper, restock and mail presets (F377-F382) read these operations; this file only
-- holds the model, the Groups page in the Market tab, and John's tools. Nothing here posts, buys or sends.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = { MAX_GROUPS = 200, MAX_ITEMS = 2000 }
ns.Groups = G

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end

---------------------------------------------------------------- operations: kinds, defaults (Forever), field types
G.KINDS = { "auction", "shop", "snipe", "craft", "mail" }
G.KIND_LABEL = { auction = "Auction", shop = "Shop", snipe = "Snipe", craft = "Craft", mail = "Mail" }
-- price-string fields per kind (checked at save; an invalid one marks the operation red)
G.PRICE = {
    auction = { min = true, normal = true, max = true, undercut = true, repost = true },
    shop = { max = true }, snipe = { max = true }, craft = { minProfit = true, sell = true }, mail = {},
}
G.ENUMS = { belowMin = { "skip", "min", "normal", "ignore" }, aboveMax = { "max", "normal", "min", "skip" } }
G.DEFAULTS = {
    auction = { duration = 2, postCap = 1, stackSize = 0, keep = 0, maxExpires = 0,
        min = "max(vendorsell * 1.05 / 0.95, 50% avg7)", normal = "max(avg7, 120% mv)", max = "200% avg7", undercut = "0",
        belowMin = "skip", aboveMax = "max", bidPct = 100, ignoreShort = 0, whitelist = "", cancelUndercut = true,
        cancelHigher = true, repost = "max(5% mv, 1s)", keepPosted = 0 },
    shop = { max = "110% mv", restock = 0, haveBank = true, haveAlts = true, haveMail = true, haveAuctions = true },
    snipe = { max = "80% mv" },
    craft = { minProfit = "max(5% craftcost, 10s)", restock = 0, maxCraft = 0, sell = "first(mv, avg7)" },
    mail = { target = "", keep = 0, max = 0, fromBank = false },
}
-- the order fields show in the editor
G.FIELDS = {
    auction = { "min", "normal", "max", "undercut", "belowMin", "aboveMax", "postCap", "stackSize", "keep", "duration", "bidPct",
        "maxExpires", "ignoreShort", "whitelist", "cancelUndercut", "cancelHigher", "repost", "keepPosted" },
    shop = { "max", "restock", "haveBank", "haveAlts", "haveMail", "haveAuctions" },
    snipe = { "max" },
    craft = { "minProfit", "sell", "restock", "maxCraft" },
    mail = { "target", "keep", "max", "fromBank" },
}
G.FIELD_LABEL = { min = "Min price", normal = "Normal price", max = "Max price", undercut = "Undercut", belowMin = "Below min",
    aboveMax = "Above max", postCap = "Post cap", stackSize = "Stack size (0 = max)", keep = "Keep", duration = "Duration (1-3)",
    bidPct = "Bid %", maxExpires = "Max expires", ignoreShort = "Ignore short", whitelist = "Whitelist", cancelUndercut = "Cancel undercut",
    cancelHigher = "Repost higher", repost = "Repost threshold", keepPosted = "Keep posted", restock = "Restock to",
    haveBank = "Count bank", haveAlts = "Count alts", haveMail = "Count mail", haveAuctions = "Count auctions",
    minProfit = "Min profit", sell = "Sell price", maxCraft = "Craft at most", target = "Send to", fromBank = "Also from bank" }
G.FLOOR_OP, G.FLOOR_GROUP = "Posting floors", "Posting"

---------------------------------------------------------------- storage: TorporSimDB.groups = {tree = {path -> {items, ops}}, ops = {kind -> {name -> fields}}}
function G.DB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.groups) ~= "table" then d.groups = {} end
    local g = d.groups
    if type(g.tree) ~= "table" then g.tree = {} end
    if type(g.ops) ~= "table" then g.ops = {} end
    for _, k in ipairs(G.KINDS) do if type(g.ops[k]) ~= "table" then g.ops[k] = {} end end
    return g
end
-- item -> path, rebuilt when the saved table changes under us (login, /reload, a test)
local idx, idxFor
local function index()
    local g = G.DB()
    if idxFor ~= g then
        idx, idxFor = {}, g
        for p, e in pairs(g.tree) do for id in pairs(type(e.items) == "table" and e.items or {}) do idx[id] = p end end
    end
    return idx
end

-- "  Herbs / Classic " -> "Herbs/Classic"; nil, why for an empty part
function G.Norm(path)
    if type(path) ~= "string" then return nil, "empty name" end
    local parts = {}
    for part in (path .. "/"):gmatch("([^/]*)/") do
        part = part:gsub("^%s+", ""):gsub("%s+$", "")
        if part == "" then return nil, "empty name" end
        parts[#parts + 1] = part
    end
    return table.concat(parts, "/")
end
function G.Parent(path) return path:match("^(.*)/[^/]*$") end
function G.Exists(path) local p = G.Norm(path); return p and G.DB().tree[p] ~= nil or false end

local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end
-- creates the group and its missing parents -> path | nil, why
function G.Create(path)
    local p, e = G.Norm(path)
    if not p then return nil, e end
    local tree, want, q = G.DB().tree, {}, p
    while q do if not tree[q] then want[#want + 1] = q end; q = G.Parent(q) end
    if count(tree) + #want > G.MAX_GROUPS then return nil, string.format("at most %d groups", G.MAX_GROUPS) end
    for _, w in ipairs(want) do tree[w] = { items = {}, ops = {} } end
    return p
end
-- the group and its sub-groups; their items go back to the base group
function G.Delete(path)
    local p = G.Norm(path)
    if not p then return false end
    local tree, ix = G.DB().tree, index()
    for q, e in pairs(tree) do
        if q == p or q:sub(1, #p + 1) == p .. "/" then
            for id in pairs(e.items or {}) do ix[id] = nil end
            tree[q] = nil
        end
    end
    return true
end
-- adds (or moves) the item -> true | nil, why
function G.Add(path, id)
    local p = G.Norm(path)
    id = num(id)
    local tree, ix = G.DB().tree, index()
    if not (p and tree[p]) then return nil, "no such group" end
    if not id or id < 1 or id ~= math.floor(id) then return nil, "not an item" end
    if not ix[id] and count(ix) >= G.MAX_ITEMS then return nil, string.format("at most %d items", G.MAX_ITEMS) end
    G.Remove(id)
    tree[p].items[id], ix[id] = true, p
    return true
end
function G.Remove(id)
    id = num(id)
    local ix = index()
    local p = id and ix[id]
    if p then local e = G.DB().tree[p]; if e then e.items[id] = nil end; ix[id] = nil end
end
function G.GroupOf(id) return index()[num(id)] end
function G.Items(path)
    local e = G.DB().tree[G.Norm(path) or ""]
    local out = {}
    for id in pairs(e and e.items or {}) do out[#out + 1] = id end
    table.sort(out)
    return out
end
-- every path, a child right under its parent (compared part by part)
function G.Paths()
    local out = {}
    for p in pairs(G.DB().tree) do out[#out + 1] = p end
    local function parts(p) local t = {}; for s in p:gmatch("[^/]+") do t[#t + 1] = s:lower() end return t end
    table.sort(out, function(a, b)
        local x, y = parts(a), parts(b)
        for i = 1, math.min(#x, #y) do if x[i] ~= y[i] then return x[i] < y[i] end end
        return #x < #y
    end)
    return out
end
function G.Depth(path) local _, n = path:gsub("/", ""); return n end
-- the tree's first shown row (0-based) for n paths, `rows` fitting the page: never past the last row
function G.TreeTop(n, top, rows) return math.max(0, math.min(math.floor(num(top) or 0), n - rows)) end

---------------------------------------------------------------- operations
local function known(kind) return G.DEFAULTS[kind] ~= nil end
-- one field's value -> clean value | nil, why
local function checkField(kind, k, v)
    local def = G.DEFAULTS[kind][k]
    if def == nil then return nil, "unknown field" end
    if G.PRICE[kind][k] then
        if type(v) ~= "string" then return nil, "not a price string" end
        local PS = ns.PriceString
        local ok, e = true, nil
        if PS and PS.Check then ok, e = PS.Check(v) end
        if not ok then return nil, e end
        return v
    elseif G.ENUMS[k] then
        for _, x in ipairs(G.ENUMS[k]) do if x == v then return v end end
        return nil, "not one of " .. table.concat(G.ENUMS[k], ", ")
    elseif type(def) == "number" then
        local n = num(v)
        if not n or n < 0 then return nil, "not a number of 0 or more" end
        return n
    elseif type(def) == "boolean" then
        if v == true or v == "true" or v == "on" then return true end
        if v == false or v == "false" or v == "off" then return false end
        return nil, "not on or off"
    end
    if type(v) ~= "string" or #v > 200 then return nil, "not a text" end
    return v
end
-- saves fields over the operation's own (made if new) -> true | nil, "field: why" (nothing saved on any error)
function G.SaveOp(kind, name, fields)
    if not known(kind) then return nil, "unknown kind" end
    if type(name) ~= "string" or name:gsub("%s", "") == "" or #name > 40 then return nil, "empty name" end
    local clean = {}
    for k, v in pairs(type(fields) == "table" and fields or {}) do
        local c, e = checkField(kind, k, v)
        if c == nil then return nil, tostring(k) .. ": " .. tostring(e) end
        clean[k] = c
    end
    local ops = G.DB().ops[kind]
    local o = type(ops[name]) == "table" and ops[name] or {}
    for k, v in pairs(clean) do o[k] = v end
    ops[name] = o
    return true
end
-- the operation with defaults filled in (a copy) | nil
function G.GetOp(kind, name)
    local o = known(kind) and G.DB().ops[kind][name]
    if type(o) ~= "table" then return nil end
    local out = {}
    for k, v in pairs(G.DEFAULTS[kind]) do out[k] = v end
    for k, v in pairs(o) do if G.DEFAULTS[kind][k] ~= nil then out[k] = v end end
    return out
end
function G.OpNames(kind)
    local out = {}
    for n in pairs(known(kind) and G.DB().ops[kind] or {}) do out[#out + 1] = n end
    table.sort(out)
    return out
end
-- true | false, "field: why" (red in the editor; items using it are skipped with "price string invalid")
function G.OpValid(kind, name)
    local o = G.GetOp(kind, name)
    if not o then return false, "no such operation" end
    local PS = ns.PriceString
    for _, k in ipairs(G.FIELDS[kind]) do
        if G.PRICE[kind][k] and PS and PS.Check then
            local ok, e = PS.Check(o[k])
            if not ok then return false, k .. ": " .. tostring(e) end
        end
    end
    return true
end
function G.DeleteOp(kind, name)
    if not known(kind) then return end
    local g = G.DB()
    g.ops[kind][name] = nil
    for _, e in pairs(g.tree) do if type(e.ops) == "table" and e.ops[kind] == name then e.ops[kind] = nil end end
end
-- name | nil clears it (the group then inherits)
function G.SetOp(path, kind, name)
    local p = G.Norm(path)
    local g = G.DB()
    if not (p and g.tree[p]) then return nil, "no such group" end
    if not known(kind) then return nil, "unknown kind" end
    if name ~= nil and type(g.ops[kind][name]) ~= "table" then return nil, "no such operation" end
    g.tree[p].ops = type(g.tree[p].ops) == "table" and g.tree[p].ops or {}
    g.tree[p].ops[kind] = name
    return true
end
-- the operation a group uses -> name, the path that sets it (a parent's when inherited) | nil
function G.Op(path, kind)
    local tree, p = G.DB().tree, G.Norm(path)
    while p do
        local e = tree[p]
        local n = e and type(e.ops) == "table" and e.ops[kind]
        if n then return n, p end
        p = G.Parent(p)
    end
end
function G.InheritText(path, kind)
    local n, from = G.Op(path, kind)
    if n and from ~= G.Norm(path) then return string.format(L["inherited from %s"], from) end
end
function G.UsedBy(kind, name)
    local out = {}
    for p, e in pairs(G.DB().tree) do if type(e.ops) == "table" and e.ops[kind] == name then out[#out + 1] = p end end
    table.sort(out)
    return out
end
-- the item's operation of a kind -> fields, name, from-path | nil (base group: none)
function G.ItemOp(id, kind)
    local p = G.GroupOf(id)
    if not p then return nil end
    local n, from = G.Op(p, kind)
    local o = n and G.GetOp(kind, n)
    if o then return o, n, from end
end
-- one price field of the item's operation -> copper | nil, why ("no operation", "price string invalid", nil = no data)
function G.Price(id, kind, field, ah)
    local o, n = G.ItemOp(id, kind)
    if not o then return nil, "no operation" end
    local PS = ns.PriceString
    if not (PS and PS.Check and PS.Value) then return nil, "price string invalid" end
    if not PS.Check(o[field]) then return nil, "price string invalid" end
    local v = PS.Value(o[field], id, ah)
    return v, nil, n
end

---------------------------------------------------------------- F288: posting floors -> the "Posting" group, and the ask
-- price-string source `floor`: the item's F288 posting floor (TorporSimDB.post[id].floor)
local PSmod = ns.PriceString
if PSmod and type(PSmod.SOURCES) == "table" then
    PSmod.SOURCES.floor = function(id)
        local d = _G.TorporSimDB
        local e = type(d) == "table" and type(d.post) == "table" and d.post[num(id)]
        local v = type(e) == "table" and num(e.floor)
        return v and v > 0 and v or nil
    end
end
-- -> imported count, skipped (already in another group: left where the player put it)
function G.ImportFloors()
    local d = _G.TorporSimDB
    local post = type(d) == "table" and type(d.post) == "table" and d.post or {}
    local ids = {}
    for id, e in pairs(post) do if type(e) == "table" and num(e.floor) and e.floor > 0 and num(id) then ids[#ids + 1] = num(id) end end
    if #ids == 0 then return 0, 0 end
    table.sort(ids)
    if not G.Exists(G.FLOOR_GROUP) and not G.Create(G.FLOOR_GROUP) then return 0, #ids end
    if not G.GetOp("auction", G.FLOOR_OP) then G.SaveOp("auction", G.FLOOR_OP, { min = "floor", belowMin = "skip" }) end
    if not G.Op(G.FLOOR_GROUP, "auction") then G.SetOp(G.FLOOR_GROUP, "auction", G.FLOOR_OP) end
    local n, skipped = 0, 0
    for _, id in ipairs(ids) do
        local at = G.GroupOf(id)
        if at == nil then if G.Add(G.FLOOR_GROUP, id) then n = n + 1 else skipped = skipped + 1 end
        elseif at ~= G.FLOOR_GROUP then skipped = skipped + 1 end
    end
    return n, skipped
end
local function coin(c) local Th = ns.Theme; return Th and Th.Coin and Th.Coin(c) or tostring(c) end
-- before a post: nil when fine, else why to ask (under the min, or the min has no value / a broken string: hold it)
function G.UnderMin(id, price, ah)
    local o, n, from = G.ItemOp(id, "auction")
    if not o then return nil end
    local v, e = G.Price(id, "auction", "min", ah)
    local where = string.format("%s · %s", G.GroupOf(id), n)
    if e then return string.format(L["%s: the min price string is invalid"], where) end
    if not v then return string.format(L["%s: the min price (%s) has no value yet (no data)"], where, o.min) end
    price = num(price)
    if price and price < v then return string.format(L["%s each is under your min %s (%s)"], coin(price), coin(v), where) end
    return nil
end
-- asks "Post under your min price?" and runs go() on Yes -> true when it asked (or could not ask: then nothing posts)
function G.Confirm(id, price, ah, go)
    local why = G.UnderMin(id, price, ah)
    if not why then return false end
    local D = _G.StaticPopupDialogs
    if type(D) ~= "table" or type(_G.StaticPopup_Show) ~= "function" then return true end
    D.TORPORSIM_UNDER_MIN = { text = L["Post under your min price?"] .. "\n%s", button1 = _G.YES or L["Yes"], button2 = _G.NO or L["No"],
        OnAccept = function() go() end, timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3 }
    _G.StaticPopup_Show("TORPORSIM_UNDER_MIN", why)
    return true
end

---------------------------------------------------------------- John's tools (F300): reads and safe edits (nothing posts)
local TL = ns.Tools
if TL and TL.Register then
    local KIND = { type = "enum", values = G.KINDS }
    local PATH = { type = "string", req = true, max = 120 }
    local function res(ok, e) return { ok = ok and true or false, err = e } end
    TL.Register("groups.list", { kind = "read", desc = "The item groups (tree paths), their item counts and the operations each sets",
        returns = "{ { path, items, ops = { kind = name } } }",
        run = function()
            local out = {}
            for _, p in ipairs(G.Paths()) do
                local e = G.DB().tree[p]
                local ops = {}
                for k, v in pairs(type(e.ops) == "table" and e.ops or {}) do ops[k] = v end
                out[#out + 1] = { path = p, items = #G.Items(p), ops = ops }
            end
            return out
        end })
    TL.Register("groups.item", { kind = "read", desc = "An item's group and the operation of each kind it uses (from = the group that sets it)",
        args = { item = { type = "id", req = true } }, returns = "{ group | nil, ops = { kind = { name, from } } }",
        run = function(a)
            local ops = {}
            for _, k in ipairs(G.KINDS) do local _, n, from = G.ItemOp(a.item, k); if n then ops[k] = { name = n, from = from } end end
            return { group = G.GroupOf(a.item), ops = ops }
        end })
    TL.Register("groups.ops", { kind = "read", desc = "The named operations of a kind, the groups using each, and whether their price strings are valid",
        args = { kind = KIND }, returns = "{ { kind, name, used, valid, err } }",
        run = function(a)
            local out = {}
            for _, k in ipairs(a.kind and { a.kind } or G.KINDS) do
                for _, n in ipairs(G.OpNames(k)) do
                    local ok, e = G.OpValid(k, n)
                    out[#out + 1] = { kind = k, name = n, used = G.UsedBy(k, n), valid = ok, err = e }
                end
            end
            return out
        end })
    TL.Register("groups.create", { kind = "action", desc = "Make a group (path like 'Herbs/Classic'; parents are made too)",
        args = { path = PATH }, run = function(a) local p, e = G.Create(a.path); return res(p, e) end })
    TL.Register("groups.add_item", { kind = "action", desc = "Put an item in a group (moves it out of any other group)",
        args = { path = PATH, item = { type = "id", req = true } }, run = function(a) return res(G.Add(a.path, a.item)) end })
    TL.Register("groups.remove_item", { kind = "action", desc = "Take an item out of its group (back to the base group)",
        args = { item = { type = "id", req = true } }, run = function(a) G.Remove(a.item); return res(true) end })
    TL.Register("groups.save_op", { kind = "action", desc = "Set one field of a named operation (made if new); price fields are price strings, checked here",
        args = { kind = { type = "enum", values = G.KINDS, req = true }, name = { type = "string", req = true, max = 40 },
            field = { type = "string", req = true, max = 20 }, value = { type = "string", req = true, max = 200 } },
        run = function(a) return res(G.SaveOp(a.kind, a.name, { [a.field] = a.value })) end })
    TL.Register("groups.set_op", { kind = "action", desc = "Give a group an operation of a kind (no name: inherit from the parent)",
        args = { path = PATH, kind = { type = "enum", values = G.KINDS, req = true }, name = { type = "string", max = 40 } },
        run = function(a) return res(G.SetOp(a.path, a.kind, a.name)) end })
    TL.Register("groups.import_floors", { kind = "action", desc = "Import the posting floors (F288) as the group 'Posting' with min price = floor",
        run = function() local n, s = G.ImportFloors(); return { imported = n, skipped = s } end })
end

---------------------------------------------------------------- the Groups page (Market tab): tree left, the group's operations, items and the operation editor right
-- ids from pasted text: item links (|Hitem:123:...) and bare numbers -> { id }
function G.ParseIds(text)
    local out, seen = {}, {}
    local s = tostring(text or ""):gsub("|Hitem:(%d+)[^|]*|h", " %1 ")
    for d in s:gmatch("%d+") do local id = num(d); if id and id > 0 and not seen[id] then seen[id] = true; out[#out + 1] = id end end
    return out
end
-- unbound, non-quest items in the bags (Sell.ReadBags) -> { id }
function G.BagIds()
    local S, out = ns.Sell, {}
    for id, e in pairs(S and S.ReadBags and pc(S.ReadBags) or {}) do if not e.bound and not e.quest then out[#out + 1] = id end end
    table.sort(out)
    return out
end
-- the Queue restock result: one message line, and per item the why shown on its row -> text, {[id] = why}
function G.RestockText(r)
    local why = {}
    for _, l in ipairs(r.lines) do why[l.itemId] = string.format(L["queued x%.0f: %s"], l.qty, l.why) end
    for _, x in ipairs(r.skipped) do why[x.id] = string.format(L["skipped: %s"], x.why) end
    local t = string.format(L["Queued %.0f (profit %s after cut + deposit)"], r.added or #r.lines, coin(r.net or 0))
    if #r.skipped > 0 then t = t .. ", " .. string.format(L["skipped %.0f"], #r.skipped) end
    return t .. L[": the reasons are on the item rows"], why
end
-- the shown text of one field's value
function G.FieldText(v) if type(v) == "boolean" then return v and L["on"] or L["off"] end return tostring(v) end

function G.Build(parent)
    local Th, M = ns.Theme, ns.Market
    if not (_G.CreateFrame and Th) then return nil end
    local CF = _G.CreateFrame
    local f = CF("Frame", nil, parent)
    f:SetAllPoints()
    local V = { sel = nil, kind = "auction", op = nil, msg = "" }
    f.V = V
    local LW = 220
    local function edit(p, w)
        local ok, eb = pcall(CF, "EditBox", nil, p, "InputBoxTemplate")
        if not ok or not eb then return nil end
        eb:SetSize(w, 20); eb:SetAutoFocus(false)
        eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        return eb
    end
    local function info(id) if M and M.Info then return M.Info(id) end end
    -- left: new group, the tree, import
    local newEB = edit(f, LW - 60); if newEB then newEB:SetPoint("TOPLEFT", 10, -6) end
    local newB = Th.Button(f, L["New"], 44, function()
        local p, e = G.Create(newEB and newEB:GetText() or "")
        if p then V.sel = p; if newEB then newEB:SetText(""); newEB:ClearFocus() end; V.msg = "" else V.msg = e end
        f:Paint()
    end, true, 20)
    newB:SetPoint("TOPLEFT", 10 + LW - 54, -6)
    newB.tip = L["Make a group: type a path like Herbs/Classic (parents are made too)"]
    if newEB then newEB:SetScript("OnEnterPressed", function() newB:Click() end) end
    local impB = Th.Button(f, L["Import posting floors"], LW - 8, function()
        local n, s = G.ImportFloors()
        V.msg = string.format(L["Imported %.0f items into Posting (%.0f already in other groups)"], n, s)
        if G.Exists(G.FLOOR_GROUP) then V.sel, V.kind, V.op = G.FLOOR_GROUP, "auction", G.Op(G.FLOOR_GROUP, "auction") end
        f:Paint()
    end, false, 20)
    impB:SetPoint("BOTTOMLEFT", 6, 6)
    impB.tip = L["Your per-item posting floors become the group Posting; its auction operation's min price is the floor"]
    local tree = {}
    V.top = 0
    f:EnableMouseWheel(true) -- the tree scrolls (the right side is its own scroll frame, above f)
    f:SetScript("OnMouseWheel", function(_, d) V.top = (V.top or 0) - d * 3; f:Paint() end)
    local function treeRow(i)
        local r = tree[i]
        if r then return r end
        r = Th.Row(f, 20)
        r:SetPoint("TOPLEFT", 4, -32 - (i - 1) * 20); r:SetWidth(LW - 4)
        r.icon:Hide(); r.sub:Hide(); r.val:SetWidth(40)
        r:SetScript("OnClick", function(self) V.sel = self.path; V.msg, V.err, V.why = "", nil, nil; V.op = G.Op(self.path, V.kind); f:Paint() end)
        tree[i] = r
        return r
    end
    -- right: a scrolling body
    local sc = CF("ScrollFrame", nil, f, "UIPanelScrollFrameTemplate")
    sc:SetPoint("TOPLEFT", f, "TOPLEFT", LW + 8, -4); sc:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -26, 4)
    local body = CF("Frame", nil, sc)
    body:SetSize(560, 1200)
    sc:SetScrollChild(body)
    local title = Th.Heading(body, "", 15); title:SetPoint("TOPLEFT", 4, -4)
    local facts = Th.Text(body, "", Th.C.muted); facts:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -3); facts:SetPoint("RIGHT", body, "RIGHT", -4, 0); facts:SetWordWrap(true)
    local msg = Th.Text(body, "", Th.C.gold); msg:SetPoint("TOPLEFT", facts, "BOTTOMLEFT", 0, -3); msg:SetPoint("RIGHT", body, "RIGHT", -4, 0); msg:SetWordWrap(true)
    local delB = Th.Button(body, L["Delete group"], 96, function()
        if V.sel then G.Delete(V.sel); V.msg = string.format(L["Deleted %s: its items are back in the base group"], V.sel); V.sel = nil end
        f:Paint()
    end, false, 20)
    delB:SetPoint("TOPRIGHT", -4, -4)
    delB.tip = L["Deletes the group and its sub-groups; the items go back to the base group"]
    -- F380: fill the craft queue from this group's craft operations (Queue.lua); the message says what and why
    local restockB = Th.Button(body, L["Queue restock"], 104, function()
        local Q = ns.Queue
        if not (V.sel and Q and Q.QueueRestock) then return end
        V.msg, V.why = G.RestockText(Q.QueueRestock(V.sel))
        f:Paint()
    end, false, 20)
    restockB:SetPoint("RIGHT", delB, "LEFT", -6, 0)
    restockB.tip = L["Craft operations: queue each item under its restock target whose profit (after the 5% cut and the deposit) reaches the min profit; the mats go to Shopping. Crafting stays one click (Craft next)."]
    f.restockB = restockB
    -- operations of the group: kind, the operation (click: next one, none = inherit), inherited/red notes, Edit
    local opsH = Th.Section(body, L["Operations"], 4, -62)
    local opRows = {}
    for i, k in ipairs(G.KINDS) do
        local y = -84 - (i - 1) * 24
        local lab = Th.Text(body, L[G.KIND_LABEL[k]], Th.C.text); lab:SetPoint("TOPLEFT", 8, y - 4); lab:SetWidth(60)
        local b = Th.Button(body, "", 150, function()
            if not V.sel then return end
            local names, cur = G.OpNames(k), (G.DB().tree[V.sel].ops or {})[k]
            local nxt
            if cur == nil then nxt = names[1] else for j, n in ipairs(names) do if n == cur then nxt = names[j + 1] end end end
            G.SetOp(V.sel, k, nxt); V.kind, V.op = k, nxt or G.Op(V.sel, k); f:Paint()
        end, false, 20)
        b:SetPoint("TOPLEFT", 72, y)
        b.tip = L["Click: the next operation of this kind (after the last: none, so the group inherits its parent's)"]
        local note = Th.Text(body, "", Th.C.muted); note:SetPoint("LEFT", b, "RIGHT", 8, 0); note:SetWidth(200); note:SetWordWrap(false)
        local ed = Th.Button(body, L["Edit"], 50, function() V.kind = k; V.op = V.sel and G.Op(V.sel, k) or nil; f:Paint() end, false, 20)
        ed:SetPoint("TOPRIGHT", -4, y)
        opRows[k] = { b = b, note = note, ed = ed }
    end
    -- items: add box (ids or links, or drop an item here), from bags, the rows
    local itY = -84 - #G.KINDS * 24 - 8
    local itH = Th.Section(body, L["Items"], 4, itY)
    local addEB = edit(body, 220); if addEB then addEB:SetPoint("TOPLEFT", 10, itY - 22) end
    local addB = Th.Button(body, L["Add"], 50, function()
        if not V.sel then return end
        local n, last = 0, nil
        for _, id in ipairs(G.ParseIds(addEB and addEB:GetText() or "")) do local ok, e = G.Add(V.sel, id); if ok then n = n + 1 else last = e end end
        V.msg = last and string.format(L["Added %.0f (%s)"], n, last) or string.format(L["Added %.0f"], n)
        if addEB then addEB:SetText(""); addEB:ClearFocus() end
        f:Paint()
    end, true, 20)
    addB:SetPoint("TOPLEFT", 240, itY - 22)
    addB.tip = L["Item ids or shift-clicked links; you can also drop an item from your bags on this page"]
    if addEB then addEB:SetScript("OnEnterPressed", function() addB:Click() end) end
    local bagB = Th.Button(body, L["Add from bags"], 104, function()
        if not V.sel then return end
        local n = 0
        for _, id in ipairs(G.BagIds()) do if not G.GroupOf(id) and G.Add(V.sel, id) then n = n + 1 end end
        V.msg = string.format(L["Added %.0f ungrouped items from your bags"], n); f:Paint()
    end, false, 20)
    bagB:SetPoint("LEFT", addB, "RIGHT", 6, 0)
    bagB.tip = L["Every unbound item in your bags that is in no group yet"]
    local function onDrop()
        local kind, id = pc(_G.GetCursorInfo)
        if kind == "item" and V.sel and num(id) then G.Add(V.sel, id); pc(_G.ClearCursor); f:Paint() end
    end
    body:EnableMouse(true); body:SetScript("OnReceiveDrag", onDrop); body:SetScript("OnMouseUp", onDrop)
    local items = {}
    local function itemRow(i)
        local r = items[i]
        if r then return r end
        r = Th.Row(body, 22)
        r.x = Th.Button(r, "x", 20, function(self) local d = self:GetParent().id; if d then G.Remove(d); f:Paint() end end, false, 18)
        r.x:SetPoint("RIGHT", -2, 0); r.x.tip = L["Take it out of the group (back to the base group)"]
        r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", r.x, "LEFT", -6, 0)
        items[i] = r
        return r
    end
    -- the operation editor
    local edH = Th.Section(body, L["Operation"], 4, 0)
    local opName = edit(body, 160)
    local edKind = Th.Button(body, "", 70, function()
        for j, k in ipairs(G.KINDS) do if k == V.kind then V.kind = G.KINDS[j % #G.KINDS + 1]; break end end
        V.op = nil; f:Paint()
    end, false, 20)
    edKind.tip = L["Operation kind (click: next kind)"]
    local saveB, delOpB
    local used = Th.Text(body, "", Th.C.muted)
    local edErr = Th.Text(body, "", Th.C.red); edErr:SetWordWrap(true)
    local fields = {}
    local function fieldRow(k)
        local r = fields[k]
        if r then return r end
        r = { lab = Th.Text(body, k, Th.C.text) }
        r.lab:SetWidth(110); r.lab:SetWordWrap(false)
        if G.ENUMS[k] or type(G.DEFAULTS[V.kind][k]) == "boolean" then -- a field name has one type in every kind
            r.b = Th.Button(body, "", 120, function(self)
                if G.ENUMS[k] then
                    local list = G.ENUMS[k]
                    for j, x in ipairs(list) do if x == self.v then self.v = list[j % #list + 1]; break end end
                else self.v = not self.v end
                self:SetText(G.FieldText(self.v))
            end, false, 20)
        else r.eb = edit(body, 260) end
        fields[k] = r
        return r
    end
    saveB = Th.Button(body, L["Save"], 60, function()
        local name = opName and opName:GetText() or ""
        local vals = {}
        for _, k in ipairs(G.FIELDS[V.kind]) do
            local r = fields[k]
            if r and r.b then vals[k] = r.b.v elseif r and r.eb then vals[k] = r.eb:GetText() end
        end
        local ok, e = G.SaveOp(V.kind, name, vals)
        if ok then V.op = name; V.err = nil; V.msg = string.format(L["Saved %s"], name)
            if V.sel and not G.Op(V.sel, V.kind) then G.SetOp(V.sel, V.kind, name) end
        else V.err = e end
        f:Paint()
    end, true, 20)
    saveB.tip = L["Save the operation; every group using it changes. Price fields are price strings (e.g. 90% mv, first(avg7, mv), 5g20s)"]
    delOpB = Th.Button(body, L["Delete"], 60, function()
        if V.op then G.DeleteOp(V.kind, V.op); V.msg = string.format(L["Deleted operation %s"], V.op); V.op = nil end
        f:Paint()
    end, false, 20)
    delOpB.tip = L["Delete this operation; groups using it then inherit"]

    function f.Paint()
        local paths = G.Paths()
        if V.sel and not G.Exists(V.sel) then V.sel = nil end
        if not V.sel and paths[1] then V.sel = paths[1]; V.op = V.op or G.Op(V.sel, V.kind) end
        local h = num(f:GetHeight()) or 0
        local rows = h > 100 and math.max(1, math.floor((h - 66) / 20)) or #paths -- between the New box and Import
        V.top = G.TreeTop(#paths, V.top, rows)
        local shownN = math.min(rows, #paths - V.top)
        for i = 1, shownN do
            local p = paths[V.top + i]
            local r = treeRow(i)
            r.path = p
            r.name:SetText(string.rep("   ", G.Depth(p)) .. (p:match("[^/]+$") or p))
            r.name:SetWidth(LW - 60)
            r.val:SetText(tostring(#G.Items(p)))
            r.bg:SetShown(p == V.sel)
            r:Show()
        end
        for i = shownN + 1, #tree do tree[i]:Hide() end
        msg:SetText(V.msg or "")
        local p = V.sel
        delB:SetShown(p ~= nil); restockB:SetShown(p ~= nil)
        if not p then
            title:SetText(L["Groups"])
            facts:SetText(L["No groups yet. Type a path like Herbs/Classic and click New, or import your posting floors."])
        else
            title:SetText(p)
            local ids = G.Items(p)
            local have, value = 0, 0
            local PS = ns.PriceString
            for _, id in ipairs(ids) do
                local n = num(pc((_G.C_Item and _G.C_Item.GetItemCount) or _G.GetItemCount, id, true)) or 0
                have = have + n
                local v = PS and PS.Value and PS.Value("first(mv, avg7)", id)
                if v then value = value + v * n end
            end
            facts:SetText(string.format(L["%.0f items · %.0f in bags and bank"], #ids, have) .. (value > 0 and (" · " .. string.format(L["worth %s"], coin(value))) or ""))
        end
        for _, k in ipairs(G.KINDS) do
            local o = opRows[k]
            local own = p and (G.DB().tree[p].ops or {})[k]
            local n = p and G.Op(p, k)
            o.b:SetText(own or (n and ("(" .. n .. ")")) or L["none"])
            local note = p and G.InheritText(p, k) or ""
            if n and not G.OpValid(k, n) then note = "|cffD92B2B" .. L["price string invalid"] .. "|r" end
            o.note:SetText(note or "")
            o.b:SetEnabled(p ~= nil)
        end
        -- items
        local ids = p and G.Items(p) or {}
        addB:SetEnabled(p ~= nil); bagB:SetEnabled(p ~= nil)
        local y = itY - 48
        for i, id in ipairs(ids) do
            local r = itemRow(i)
            r.id = id
            r:ClearAllPoints(); r:SetPoint("TOPLEFT", body, "TOPLEFT", 4, y); r:SetPoint("RIGHT", body, "RIGHT", -4, 0)
            local n, ic, q = info(id)
            r.icon:SetItem(ic, q)
            r.name:SetText(n or ("#" .. id))
            local c = q and Th.QualityColor(q) or Th.C.text
            r.name:SetTextColor(c[1], c[2], c[3])
            local mn = G.Price(id, "auction", "min")
            r.sub:SetText("")
            local why = V.why and V.why[id] -- F380: after Queue restock the row says why (queued x3: profit.., have 0 of 5 / skipped: ...)
            r.name:SetWidth(why and 130 or 210); r.val:SetWidth(why and 250 or 96)
            r.val:SetText(why or (mn and string.format(L["min %s"], coin(mn))) or "")
            r.bg:SetShown(i % 2 == 0)
            r:Show()
            y = y - 22
        end
        for i = #ids + 1, #items do items[i]:Hide() end
        if #ids == 0 and p then y = y - 4 end
        -- editor
        y = y - 12
        edH:ClearAllPoints(); edH:SetPoint("TOPLEFT", 4, y)
        y = y - 24
        edKind:ClearAllPoints(); edKind:SetPoint("TOPLEFT", 8, y); edKind:SetText(L[G.KIND_LABEL[V.kind]])
        local o = V.op and G.GetOp(V.kind, V.op)
        if V.op and not o then V.op, o = nil, nil end
        if opName then
            opName:ClearAllPoints(); opName:SetPoint("LEFT", edKind, "RIGHT", 10, 0)
            if not (opName.HasFocus and opName:HasFocus()) then opName:SetText(V.op or "") end
        end
        saveB:ClearAllPoints(); saveB:SetPoint("LEFT", edKind, "RIGHT", 180, 0)
        delOpB:ClearAllPoints(); delOpB:SetPoint("LEFT", saveB, "RIGHT", 6, 0); delOpB:SetShown(o ~= nil)
        o = o or G.DEFAULTS[V.kind]
        y = y - 26
        used:ClearAllPoints(); used:SetPoint("TOPLEFT", 8, y)
        used:SetText(V.op and string.format(L["Used by: %s"], (#G.UsedBy(V.kind, V.op) > 0 and table.concat(G.UsedBy(V.kind, V.op), ", ") or L["no group"]))
            or L["New operation: type a name, set the fields, Save (the group gets it when it has none)"])
        y = y - 18
        local valid, why = true, nil
        if V.op then valid, why = G.OpValid(V.kind, V.op) end
        edErr:ClearAllPoints(); edErr:SetPoint("TOPLEFT", 8, y); edErr:SetPoint("RIGHT", body, "RIGHT", -4, 0)
        edErr:SetText(V.err or (not valid and why) or "")
        if (V.err or not valid) then y = y - 18 end
        local shown = {}
        for _, k in ipairs(G.FIELDS[V.kind]) do
            local r = fieldRow(k)
            shown[r] = true
            r.lab:ClearAllPoints(); r.lab:SetPoint("TOPLEFT", 8, y - 4); r.lab:SetText(V.kind == "mail" and k == "max" and L["Send at most"] or L[G.FIELD_LABEL[k] or k]); r.lab:Show()
            local w = r.b or r.eb
            if w then
                w:ClearAllPoints(); w:SetPoint("TOPLEFT", 124, y); w:Show()
                if r.b then r.b.v = o[k]; r.b:SetText(G.FieldText(o[k]))
                elseif not (r.eb.HasFocus and r.eb:HasFocus()) then r.eb:SetText(G.FieldText(o[k])) end
            end
            y = y - 24
        end
        for _, r in pairs(fields) do
            if not shown[r] then r.lab:Hide(); if r.b then r.b:Hide() end; if r.eb then r.eb:Hide() end end
        end
        body:SetHeight(-y + 20)
        local w = tonumber(sc:GetWidth())
        if w and w > 100 then body:SetWidth(w) end
    end
    f.Refresh = f.Paint
    return f
end

local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("groups", L["Groups"], function(pane) pg = G.Build(pane); if pg then pg:Paint() end end, function() if pg then pg:Paint() end end)
end
