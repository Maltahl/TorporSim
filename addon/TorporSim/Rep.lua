-- TorporSim: reputation helpers shared by the journal's battleground cards (Journal.lua), the Characters snapshot (Chars.lua) and
-- the Reputation page (Armory.lua). Reads the client through Compat.lua (Forever's C_Reputation); a test's own api table keeps the
-- classic names. Standing ids are the game's: 1 Hated .. 4 Neutral, 5 Friendly .. 8 Exalted. Item lists use the packs' 4 Friendly .. 7 Exalted.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local R = {}
ns.Rep = R

local function lc(s) return tostring(s or ""):lower() end
local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function cp(name, api, classic, ...)
    local CP = ns.Compat
    if (api == nil or api == _G) and CP and CP[name] then return CP[name](...) end
    return call((api or _G)[classic], ...)
end

-- pack standing (4 Friendly .. 7 Exalted) -> label
R.STANDING = { [0] = "Any standing", [3] = "Neutral", [4] = "Friendly", [5] = "Honored", [6] = "Revered", [7] = "Exalted" }
-- game standing id -> label (the client's own FACTION_STANDING_LABELn first)
local GAME = { "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }
function R.Label(st) st = tonumber(st) or 4; return _G["FACTION_STANDING_LABEL" .. st] or GAME[st] or ("standing " .. st) end
-- game standing id -> colour (red hostile, yellow neutral, green friendly and up, teal exalted)
local COL = { { 0.8, 0.13, 0.13 }, { 1, 0, 0 }, { 0.93, 0.4, 0.13 }, { 1, 1, 0 }, { 0, 0.6, 0.1 }, { 0, 0.7, 0.3 }, { 0, 0.75, 0.55 }, { 0, 0.8, 0.8 } }
function R.Color(st) local c = COL[tonumber(st) or 4] or COL[4]; return { c[1], c[2], c[3], hex = string.format("%02X%02X%02X", c[1] * 255, c[2] * 255, c[3] * 255) } end

-- every faction row of the reputation list: { name, st, label, cur, max (within the standing), head (the header above it), id, val (raw) }.
-- Collapsed headers hide their factions from the client's list: those are simply absent.
function R.All(api)
    api = api or _G
    local n = tonumber((cp("NumFactions", api, "GetNumFactions"))) or 0
    local out, head = {}, nil
    for i = 1, math.min(n, 300) do
        local name, _, st, lo, hi, val, _, _, isHeader, _, hasRep, _, isChild, id = cp("FactionInfo", api, "GetFactionInfo", i)
        if name then
            if isHeader and not isChild then head = name end
            if not isHeader or hasRep then
                st = tonumber(st) or 4
                out[#out + 1] = { name = name, st = st, label = R.Label(st), cur = (tonumber(val) or 0) - (tonumber(lo) or 0),
                    max = (tonumber(hi) or 0) - (tonumber(lo) or 0), head = head, id = tonumber(id), val = tonumber(val) }
            end
        end
    end
    return out
end

-- your standing with one faction (by name, any case) -> the R.All row or nil
function R.Standing(name, api)
    for _, f in ipairs(R.All(api)) do if lc(f.name) == lc(name) then return f end end
end

-- reward items grouped by the standing they need: { { st (4..7), label, met, items } } in standing order.
-- rep: your R.Standing row (nil = not met); st 0 (no standing needed) is always met. item.st is the pack's 4 Friendly .. 7 Exalted (the game's id is one higher).
function R.Group(items, rep)
    local by, groups = {}, {}
    for _, it in ipairs(items or {}) do
        local st = tonumber(it.st) or 4
        if not by[st] then
            by[st] = { st = st, label = R.STANDING[st] or ("standing " .. st), met = st <= 0 or (rep and rep.st and rep.st >= st + 1) or false, items = {} }
            groups[#groups + 1] = by[st]
        end
        table.insert(by[st].items, it)
    end
    table.sort(groups, function(a, b) return a.st < b.st end)
    return groups
end

---------------------------------------------------------------- F277: the reputation bar at max level + the watch list
-- Watch list (per character, TorporSimCharDB.watch): ordered keys "f:<factionID>", "c:<currencyID>", "i:<itemID>", at most WATCH_MAX.
-- Item counts = the bags (the client's own count, bank flag off: Forever's bank flag is not trusted) + TorporSimCharDB.bank_stock,
-- our own snapshot of this character's bank taken when the bank opens (Chars.SnapBank). The snapshot never leaves this machine.
R.WATCH_MAX, R.BANK_MAX = 20, 500
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    return _G.TorporSimCharDB
end
local function parseKey(key)
    local k, id = tostring(key):match("^([fci]):(%d+)$")
    id = tonumber(id)
    if k and id and id >= 1 and id < 2 ^ 31 then return k, id end
end
function R.WatchList()
    local c = cdb()
    if type(c.watch) ~= "table" then c.watch = {} end
    return c.watch
end
function R.WatchAdd(key)
    local k, id = parseKey(key)
    if not k then return nil, "bad key" end
    key = k .. ":" .. string.format("%.0f", id)
    local w = R.WatchList()
    for _, x in ipairs(w) do if x == key then return nil, "already" end end
    if #w >= R.WATCH_MAX then return nil, "full" end
    w[#w + 1] = key
    R.Dirty()
    return true
end
function R.WatchRemove(key)
    local w = R.WatchList()
    for i, x in ipairs(w) do if x == key then table.remove(w, i); R.Dirty(); return true end end
end

-- items of the bank (as Chars reads them: { { id, n } }) -> bank_stock[id] = n summed over stacks; replaces the last snapshot; capped
function R.SnapBankItems(items)
    local want = {}
    for _, key in ipairs(R.WatchList()) do local k, id = parseKey(key); if k == "i" then want[id] = true end end
    local stock, n = {}, 0
    local function pass(watchedOnly)
        for _, it in ipairs(items or {}) do
            local id, c = tonumber(it[1]), tonumber(it[2]) or 1
            if id and (not watchedOnly or want[id]) and (watchedOnly or not want[id]) then
                if stock[id] then stock[id] = stock[id] + c
                elseif n < R.BANK_MAX then stock[id] = c; n = n + 1 end
            end
        end
    end
    pass(true); pass(false) -- watched ids first, so the cap never drops them
    if n == 0 and type(cdb().bank_stock) == "table" and next(cdb().bank_stock) then return 0 end -- an empty scan keeps the last snapshot
    cdb().bank_stock = stock
    R.Dirty()
    return n
end
function R.ItemCount(id)
    local CP = ns.Compat
    local bags = tonumber(CP and CP.ItemCount and CP.ItemCount(id, false)) or 0
    local s = cdb().bank_stock
    return bags + (type(s) == "table" and tonumber(s[id]) or 0)
end

local function itemRow(id)
    local CP = ns.Compat
    local name, tex
    if CP and CP.ItemInfo then name, _, _, _, _, _, _, _, _, tex = CP.ItemInfo(id) end
    if not tex and CP and CP.ItemIcon then tex = CP.ItemIcon(id) end
    return { kind = "i", id = id, name = name or ("item:" .. string.format("%.0f", id)), icon = tex, itemId = id, count = R.ItemCount(id) }
end
local function factionRow(id, api)
    for _, f in ipairs(R.All(api)) do if f.id == id then f.kind = "f"; f.color = R.Color(f.st); return f end end
    local name, _, st, lo, hi, val = cp("FactionInfoByID", api or _G, "GetFactionInfoByID", id)
    if not name then return { kind = "f", id = id, name = "faction:" .. string.format("%.0f", id), st = 4, label = R.Label(4), cur = 0, max = 0, color = R.Color(4) } end
    st = tonumber(st) or 4
    return { kind = "f", id = id, name = name, st = st, label = R.Label(st), cur = (tonumber(val) or 0) - (tonumber(lo) or 0), max = (tonumber(hi) or 0) - (tonumber(lo) or 0), color = R.Color(st) }
end
local function currencyRow(id)
    local C = _G.C_CurrencyInfo
    local d = C and call(C.GetCurrencyInfo, id)
    if type(d) ~= "table" then return { kind = "c", id = id, name = "currency:" .. string.format("%.0f", id), count = 0 } end
    local m = tonumber(d.maxQuantity) or 0
    return { kind = "c", id = id, name = d.name or "?", icon = d.iconFileID, count = tonumber(d.quantity) or 0, max = m > 0 and m or nil }
end
-- the watch list as display rows (one per key), in list order
function R.WatchRows(api)
    local out = {}
    for _, key in ipairs(R.WatchList()) do
        local k, id = parseKey(key)
        if k == "f" then out[#out + 1] = factionRow(id, api)
        elseif k == "c" then out[#out + 1] = currencyRow(id)
        elseif k == "i" then out[#out + 1] = itemRow(id) end
    end
    return out
end

-- the bar that takes the XP bar's place at max level: { name, label, color, cur, max, text } | nil. level comes from the caller
-- (PLAYER_LEVEL_UP's argument; UnitLevel lags), instanceType "pvp"/"arena" hides it. Decided by level, not by swapping setups.
function R.BarModel(level, instanceType)
    level = tonumber(level)
    local maxl = tonumber((call(_G.GetMaxLevelForPlayerExpansion)))
    if not level or not maxl or level < maxl then return nil end
    if instanceType == "pvp" or instanceType == "arena" then return nil end
    local C = _G.C_Reputation
    local d = C and call(C.GetWatchedFactionData)
    if type(d) ~= "table" or not d.name then return nil end
    local st = tonumber(d.reaction) or 4
    local lo, hi, val = tonumber(d.currentReactionThreshold) or 0, tonumber(d.nextReactionThreshold) or 0, tonumber(d.currentStanding) or 0
    local cur, max = val - lo, hi - lo
    local label = R.Label(st)
    return { name = d.name, id = tonumber(d.factionID), st = st, label = label, color = R.Color(st), cur = cur, max = max,
        text = string.format("%s: %s %.0f / %.0f", d.name, label, cur, max) }
end

-- bursts of faction / currency / bag events redraw once per frame
local queued = false
function R.Dirty()
    if queued then return end
    local T = _G.C_Timer
    if not (T and T.After) then if R.OnDraw then R.OnDraw() end return end
    queued = true
    T.After(0, function() queued = false; if R.OnDraw then R.OnDraw() end end)
end

-- the bar itself: one thin status bar at the bottom of the screen; the Blizzard bars are never touched
local bar
local function level() return R.level or tonumber((call(_G.UnitLevel, "player"))) end
function R.OnDraw()
    if type(_G.CreateFrame) ~= "function" then return end
    local inst = select(2, call(_G.IsInInstance))
    local m = R.BarModel(level(), inst)
    if not m then if bar then bar:Hide() end return end
    if not bar then
        local ok, f = pcall(_G.CreateFrame, "StatusBar", "TorporSimRepBar", _G.UIParent)
        if not ok or not f then return end
        bar = f
        bar:SetSize(420, 12); bar:SetPoint("BOTTOM", _G.UIParent, "BOTTOM", 0, 4)
        bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
        bar.txt = bar:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); bar.txt:SetPoint("CENTER")
    end
    bar:SetMinMaxValues(0, math.max(m.max, 1)); bar:SetValue(m.cur)
    bar:SetStatusBarColor(m.color[1], m.color[2], m.color[3]); bar.txt:SetText(m.text); bar:Show()
end

local ev = type(_G.CreateFrame) == "function" and select(2, pcall(_G.CreateFrame, "Frame"))
if type(ev) == "table" and ev.RegisterEvent then
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LEVEL_UP", "UPDATE_FACTION", "CURRENCY_DISPLAY_UPDATE", "BAG_UPDATE_DELAYED" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", function(_, e, lvl)
        if e == "PLAYER_LEVEL_UP" then R.level = tonumber(lvl) elseif e == "PLAYER_ENTERING_WORLD" then R.level = nil end
        R.Dirty()
    end)
end

---------------------------------------------------------------- John tools (F300): own character only, no names, gold or alt data
local Tools = ns.Tools
if Tools and Tools.Register then
    local KIND = { faction = "f", currency = "c", item = "i" }
    local KINDS = { "faction", "currency", "item" }
    local function key(a) return KIND[a.kind] .. ":" .. string.format("%.0f", a.id) end
    Tools.Register("rep.watched", { kind = "read", desc = "The watched reputation: standing and progress (the bar at max level)",
        returns = "{ name, label, cur, max, bar } | false",
        run = function()
            local m = R.BarModel(R.level or tonumber((call(_G.UnitLevel, "player"))), nil)
            if m then return { name = m.name, label = m.label, cur = m.cur, max = m.max, bar = true } end
            local C = _G.C_Reputation
            local d = C and call(C.GetWatchedFactionData)
            if type(d) ~= "table" or not d.name then return false end
            return { name = d.name, label = R.Label(d.reaction), cur = (tonumber(d.currentStanding) or 0) - (tonumber(d.currentReactionThreshold) or 0),
                max = (tonumber(d.nextReactionThreshold) or 0) - (tonumber(d.currentReactionThreshold) or 0), bar = false }
        end })
    Tools.Register("rep.watch_list", { kind = "read", desc = "This character's watch list: reputations and currencies with values; items only as ids (counts stay local)",
        returns = "{ rows = { { kind, id, name?, count?, cur?, max?, label? } } }",
        run = function()
            local rows = {}
            for _, r in ipairs(R.WatchRows()) do if r.kind == "i" then rows[#rows + 1] = { kind = "i", id = r.id } -- item names and counts (bags + bank) never reach the server
            else rows[#rows + 1] = { kind = r.kind, id = r.id, name = r.name, count = r.count, cur = r.cur, max = r.max, label = r.label } end end
            return { rows = rows }
        end })
    local args = { kind = { type = "enum", values = KINDS, req = true }, id = { type = "id", req = true } }
    Tools.Register("rep.watch_add", { kind = "action", desc = "Add a reputation (faction id), currency or item to the watch list (max 20)",
        args = args, run = function(a) return R.WatchAdd(key(a)) or false end })
    Tools.Register("rep.watch_remove", { kind = "action", desc = "Remove a reputation, currency or item from the watch list",
        args = args, run = function(a) return R.WatchRemove(key(a)) or false end })
end

---------------------------------------------------------------- learned facts (F231)
-- TorporSimDB.learned = { vendors = { [npcId] = { name, zone, x, y, at, items = { [itemId] = copper }, need = { [itemId] = "Requires ..." } } },
--   trainers = { [CLASS] = { { npcId, name, zone, x, y, maxLevel, at } } }, quests = { [questId] = { rewards = { itemId.. }, lvl, zone, x, y, at } } }.
-- Account-wide game facts only (no character names, gold or mail), so they are safe to keep and to sum; coordinates are 0-100 of the zone map.
-- Nothing here is sent anywhere by itself. Every list is capped; the oldest entry goes first.
R.VENDORS_MAX, R.ITEMS_MAX, R.TRAINERS_MAX, R.QUESTS_MAX, R.REWARDS_MAX = 150, 120, 12, 400, 8

local function learned()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.learned) ~= "table" then d.learned = {} end
    local l = d.learned
    for _, k in ipairs({ "vendors", "trainers", "quests" }) do if type(l[k]) ~= "table" then l[k] = {} end end
    return l
end
local function now() return tonumber((call(_G.time))) or os.time() end
local function npcOf(api)
    local g = call(api.UnitGUID or _G.UnitGUID, "npc")
    if type(g) ~= "string" then return nil end
    local kind, id = g:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)")
    if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
    return tonumber(id)
end
-- where the player stands: zone name and 0-100 map coordinates (nil when the map API is not there)
local function spot(api)
    local W = ns.Way
    local _, x, y = call(W and W.PlayerPos)
    return call(api.GetRealZoneText or _G.GetRealZoneText), x and tonumber(string.format("%.1f", x)), y and tonumber(string.format("%.1f", y))
end
local function dropOldest(t, max)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    while n > max do
        local oldK, oldAt
        for k, v in pairs(t) do if not oldAt or (tonumber(v.at) or 0) < oldAt then oldK, oldAt = k, tonumber(v.at) or 0 end end
        t[oldK] = nil; n = n - 1
    end
end
local function isGear(api, id)
    local f = api.GetItemInfoInstant or _G.GetItemInfoInstant
    local _, _, _, loc, _, cls = call(f, id)
    if type(loc) == "string" and loc ~= "" and loc ~= "INVTYPE_BAG" and loc ~= "INVTYPE_AMMO" and loc ~= "INVTYPE_QUIVER" then return true end
    return false
end
-- the "Requires ..." line of a merchant row's tooltip (rank, standing, level), when the client has the tooltip API; guarded, never an error
local function needLine(api, i)
    local T = api.C_TooltipInfo
    if type(T) ~= "table" or type(T.GetMerchantItem) ~= "function" then return nil end
    local ok, tip = pcall(T.GetMerchantItem, i)
    if not ok or type(tip) ~= "table" or type(tip.lines) ~= "table" then return nil end
    for k = 1, math.min(#tip.lines, 30) do
        local l = tip.lines[k]
        local s = type(l) == "table" and l.leftText
        if type(s) == "string" and s:find("^Requires") then return s:sub(1, 48) end
    end
end

-- MERCHANT_SHOW: remember the gear this NPC sells, what it costs (copper) and where it stands -> number of gear items stored
function R.LearnMerchant(api, at)
    api = api or _G
    local n = tonumber((call(api.GetMerchantNumItems or _G.GetMerchantNumItems))) or 0
    local npc = npcOf(api)
    if n == 0 or not npc then return 0 end
    local items, need, cnt = {}, {}, 0
    for i = 1, math.min(n, 300) do
        if cnt >= R.ITEMS_MAX then break end
        local id = tonumber((call(api.GetMerchantItemID or _G.GetMerchantItemID, i)))
        if id and isGear(api, id) then
            local _, _, price = cp("MerchantItemInfo", api, "GetMerchantItemInfo", i)
            items[id] = tonumber(price) or 0; cnt = cnt + 1
            local nl = needLine(api, i)
            if nl then need[id] = nl end
        end
    end
    if cnt == 0 then return 0 end
    local zone, x, y = spot(api)
    local l = learned()
    l.vendors[npc] = { name = call(api.UnitName or _G.UnitName, "npc"), zone = zone, x = x, y = y, at = at or now(), items = items, need = next(need) and need or nil }
    dropOldest(l.vendors, R.VENDORS_MAX)
    return cnt
end

-- TRAINER_SHOW at a class trainer: spot and teach range. services = { { level }.. } (Log.TrainerServices); -> true when stored
function R.LearnTrainer(api, services, at)
    api = api or _G
    local npc = npcOf(api)
    local _, cls = call(api.UnitClass or _G.UnitClass, "player")
    if not npc or type(cls) ~= "string" then return false end
    local mx = 0
    for _, s in ipairs(type(services) == "table" and services or {}) do mx = math.max(mx, tonumber(type(s) == "table" and s.level) or 0) end
    local zone, x, y = spot(api)
    local l = learned()
    l.trainers[cls] = type(l.trainers[cls]) == "table" and l.trainers[cls] or {}
    local list = l.trainers[cls]
    local row
    for _, r in ipairs(list) do if r.npcId == npc then row = r end end
    if not row then row = { npcId = npc }; list[#list + 1] = row end
    row.name, row.zone, row.x, row.y, row.maxLevel, row.at = call(api.UnitName or _G.UnitName, "npc"), zone, x, y, mx, at or now()
    while #list > R.TRAINERS_MAX do table.remove(list, 1) end
    return true
end

-- QUEST_DETAIL / QUEST_COMPLETE (quest frame open): the gear a quest gives (choices and fixed rewards) -> items stored
function R.LearnQuest(api, at)
    api = api or _G
    local q = tonumber((call(api.GetQuestID or _G.GetQuestID)))
    if not q then return 0 end
    local rewards = {}
    for _, kind in ipairs({ "choice", "reward" }) do
        local nfn = kind == "choice" and (api.GetNumQuestChoices or _G.GetNumQuestChoices) or (api.GetNumQuestRewards or _G.GetNumQuestRewards)
        for i = 1, math.min(tonumber((call(nfn))) or 0, R.REWARDS_MAX) do
            local link = call(api.GetQuestItemLink or _G.GetQuestItemLink, kind, i)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id and isGear(api, id) and #rewards < R.REWARDS_MAX then rewards[#rewards + 1] = id end
        end
    end
    if #rewards == 0 then return 0 end
    local zone, x, y = spot(api)
    local l = learned()
    l.quests[q] = { rewards = rewards, lvl = tonumber((call(api.UnitLevel or _G.UnitLevel, "player"))), zone = zone, x = x, y = y, at = at or now() }
    dropOldest(l.quests, R.QUESTS_MAX)
    return #rewards
end

-- vendors that were seen selling an item: { { npcId, name, zone, x, y, price, need } }, nearest-learned first
function R.SoldWhere(itemId)
    local out = {}
    for npc, v in pairs(learned().vendors) do
        local p = type(v.items) == "table" and v.items[itemId]
        if p then out[#out + 1] = { npcId = npc, name = v.name, zone = v.zone, x = v.x, y = v.y, price = p, need = type(v.need) == "table" and v.need[itemId] or nil, at = v.at } end
    end
    table.sort(out, function(a, b) return (a.at or 0) > (b.at or 0) end)
    return out
end

function R.LearnedSummary()
    local l, s = learned(), { vendors = 0, items = 0, trainers = 0, quests = 0 }
    for _, v in pairs(l.vendors) do s.vendors = s.vendors + 1; for _ in pairs(v.items or {}) do s.items = s.items + 1 end end
    for _, t in pairs(l.trainers) do s.trainers = s.trainers + #t end
    for _ in pairs(l.quests) do s.quests = s.quests + 1 end
    return s
end

-- events: the learners run behind pcall; MERCHANT_SHOW reads the tooltip API only when it exists
do
    local okf, fr = pcall(_G.CreateFrame or function() end, "Frame")
    if okf and type(fr) == "table" and fr.RegisterEvent and fr.SetScript then
        for _, e in ipairs({ "MERCHANT_SHOW", "TRAINER_SHOW", "QUEST_DETAIL", "QUEST_COMPLETE" }) do pcall(fr.RegisterEvent, fr, e) end
        fr:SetScript("OnEvent", function(_, ev)
            if ev == "MERCHANT_SHOW" then pcall(R.LearnMerchant, _G)
            elseif ev == "TRAINER_SHOW" then
                if call(_G.IsTradeskillTrainer) then return end
                local L = ns.Log
                local svc = L and L.TrainerServices and call(L.TrainerServices) or {}
                pcall(R.LearnTrainer, _G, svc)
            else pcall(R.LearnQuest, _G) end
        end)
    end
end

return R
