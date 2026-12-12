-- TorporSim 4.20.1 "Scan server" (owner 2026-12-11): every item the game server knows, read once into TorporSimDB.itemScan so
-- TorporSync can upload it for the guild site and John (hotfix checks: a changed item or recipe is flagged against the last scan).
--   Start: Settings > "Scan server" or /tsim items [pause|stop|status]. No window: progress shows in the AH scan bar (AH.lua).
--   Count: first the ids the client has a row for (C_Item.DoesItemExistByID, COUNT per frame, a few seconds) = the bar's 100 %.
--   Walk: ids 1..MAX_ID; ids the client has no row for are skipped without a request. Each other id is
--   asked for (C_Item.RequestLoadItemDataByID) at RATE per second, at most INFLIGHT unanswered; ITEM_DATA_LOAD_RESULT reads it, an id
--   unanswered for WAIT s is read anyway (name or nothing). Slow frames (> SLOW s) quarter the rate. Held in combat and while the
--   Governor holds an encounter, after a loading screen for SETTLE s; the position is saved, so /reload and logout resume it.
--   Record (one string, tab-separated): name, quality, ilvl, required level, classID, subclassID, equip slot (no INVTYPE_), vendor
--   price, stats (C_Item.GetItemStats: KEY=v sorted, ITEM_MOD_ and _SHORT cut), then the tooltip lines (C_TooltipInfo, "left [right]")
--   without the name, durability, level and sell price lines. Recipes (the open profession window, read only): recipeID ->
--   "outputItem*made:reagent*n,...:name".
--   Diff: a new scan keeps changed[id] = the previous record ("" = new since the last scan); recipes likewise in rchanged.
-- Game data only: no names of players. Guild-only on the server; tools/build-itemscan-pack.mjs drops the excluded raids for packs.
-- Only read APIs; nothing protected, no input automation.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local I = {}
ns.ItemScan = I

I.DATA_MAX = 500000 -- top item id in TorporSim_Data / site/data/items.json is 290333 (2026-12-12); unknown ids cost one client check
I.MAX_ID = I.DATA_MAX
I.RATE, I.INFLIGHT, I.WAIT, I.CHECKS, I.SLOW, I.SETTLE, I.COUNT = 40, 60, 5, 2000, 0.1, 8, 3000
I.DONE_SHOW, I.LINE_MAX, I.LINES_MAX = 8, 160, 30

local function plain(v) local f = _G.issecretvalue; if type(f) == "function" and f(v) then return nil end return v end
local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local r = { pcall(f, ...) }
    if not r[1] then return nil end
    return unpack(r, 2, table.maxn(r))
end
local function now() return tonumber((pc(_G.GetTime))) or os.clock() end
local function wall() return tonumber((pc(_G.time))) or os.time() end
local function say(s) pcall(print, "|cffF0B938TorporSim:|r " .. s) end
local function commas(n) local s = tostring(math.floor(n or 0)); repeat local k; s, k = s:gsub("^(%d+)(%d%d%d)", "%1,%2") until k == 0; return s end
local function C() return type(_G.C_Item) == "table" and _G.C_Item or {} end
local function mmss(t) t = math.max(0, math.floor(t)); return string.format("%d:%02d", math.floor(t / 60), t % 60) end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB.itemScan
    if type(d) ~= "table" then d = { v = 1 }; _G.TorporSimDB.itemScan = d end
    for _, k in ipairs({ "items", "changed", "recipes", "rchanged" }) do if type(d[k]) ~= "table" then d[k] = {} end end
    return d
end
I.DB = db

---------------------------------------------------------------- one item -> its record string (nil: no name yet, or secret)
local function clean(s)
    s = plain(s)
    if type(s) ~= "string" then return "" end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("%c", " ") -- every control character: the server refuses them
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end
-- at most LINE_MAX bytes, never half a UTF-8 character (TorporSync reads TorporSim.lua as UTF-8: one broken byte and it skips the whole file)
function I.Cut(t)
    if #t <= I.LINE_MAX then return t end
    t = t:sub(1, I.LINE_MAX)
    local lead = t:find("[\192-\255][\128-\191]*$")
    if lead then
        local c, need = t:byte(lead), 2
        if c >= 240 then need = 4 elseif c >= 224 then need = 3 end
        if #t - lead + 1 < need then t = t:sub(1, lead - 1) end
    end
    return t
end
local function pat(fmt, en)
    fmt = type(fmt) == "string" and fmt or en
    fmt = fmt:gsub("[%^%$%(%)%.%[%]%*%+%-%?]", "%%%0"):gsub("%%d", "%%d+"):gsub("%%s", ".+")
    return "^" .. fmt
end
local noise
local function isNoise(t)
    noise = noise or { pat(_G.DURABILITY_TEMPLATE, "Durability %d / %d"), pat(_G.ITEM_LEVEL, "Item Level %d"), pat(_G.ITEM_MIN_LEVEL, "Requires Level %d"),
        pat(_G.SELL_PRICE, "Sell Price") }
    for _, p in ipairs(noise) do if t:find(p) then return true end end
    return false
end
local function num(v) v = tonumber(plain(v)); return v and string.format("%.10g", v) or "" end
function I.Record(id)
    local c = C()
    local name, link, q, ilvl, req, _, _, _, equip, _, sell, cls, sub = pc(c.GetItemInfo or _G.GetItemInfo, id)
    name = clean(name)
    if name == "" then return nil end
    local stats = {}
    local st = type(plain(link)) == "string" and pc(c.GetItemStats or _G.GetItemStats, link)
    if type(st) == "table" then
        for k, v in pairs(st) do
            v = tonumber(plain(v))
            if type(k) == "string" and v then stats[#stats + 1] = k:gsub("^ITEM_MOD_", ""):gsub("_SHORT$", "") .. "=" .. num(v) end
        end
        table.sort(stats)
    end
    equip = clean(equip):gsub("^INVTYPE_", "")
    local f = { name, num(q), num(ilvl), num(req), num(cls), num(sub), equip, num(sell), table.concat(stats, ",") }
    local TI = _G.C_TooltipInfo
    local d = type(TI) == "table" and pc(TI.GetItemByID, id)
    if type(d) == "table" and type(d.lines) == "table" then
        for i, l in ipairs(d.lines) do
            if i > 1 and type(l) == "table" and l.price == nil and #f < 9 + I.LINES_MAX then
                local t, r = clean(l.leftText), clean(l.rightText)
                if r ~= "" then t = t .. " [" .. r .. "]" end
                if t ~= "" and not isNoise(t) then f[#f + 1] = I.Cut(t) end
            end
        end
    end
    return table.concat(f, "\t")
end

---------------------------------------------------------------- the walk
I.wait, I.nwait, I.credit, I.until_ = {}, 0, 0, 0
local frame
local function show(on) if frame then if on then frame:Show() else frame:Hide() end end end
local function busy()
    if pc(_G.InCombatLockdown) or pc(_G.UnitAffectingCombat, "player") then return "combat" end
    local G = ns.Governor
    if G and G.Quiet and pc(G.Quiet) then return "combat" end
    if now() < I.until_ then return "settle" end
    return nil
end
local function exists(id)
    local f = C().DoesItemExistByID
    if type(f) ~= "function" then return true end -- no client check: ask for every id (slower, still bounded by RATE)
    return pc(f, id) and true or false
end
local function finish(d)
    local n, ch = count(d.items), count(d.changed)
    local bi = { pc(_G.GetBuildInfo) }
    d.partial = nil
    d.at, d.n, d.build, d.run = wall(), n, bi[1] and (tostring(bi[1]) .. "." .. tostring(bi[2] or "")) or nil, nil
    I.wait, I.nwait = {}, 0
    I.lastDone = { t = wall(), n = n, changed = ch }
    show(false)
    say(string.format(L["server scan done: %s items, %s changed since the last scan. TorporSync uploads it after /reload or logout."], commas(n), commas(ch)))
end
function I.OnLoaded(id, ok)
    id = tonumber(id)
    if not (id and I.wait[id]) then return end
    I.wait[id] = nil; I.nwait = math.max(0, I.nwait - 1)
    local d = db()
    if d.run then d.run.done = (d.run.done or 0) + 1; if type(d.run.pending) == "table" then d.run.pending[id] = nil end end
    local rec = ok ~= false and I.Record(id) or nil
    if rec and d.items[id] ~= rec then
        if d.prevAt and d.changed[id] == nil then d.changed[id] = d.items[id] or "" end
        d.items[id] = rec
    end
    if d.run and rec then d.run.found = (d.run.found or 0) + 1 end
end
function I.Tick(dt)
    local d = db()
    local r = d.run
    if not r then show(false); return end
    if r.paused then return end
    I.hold = busy()
    if I.hold then return end
    dt = math.max(0, tonumber(dt) or 0)
    local t = now()
    if (r.cnext or r.max + 1) <= r.max then -- the count: no requests yet
        for id = r.cnext, math.min(r.max, r.cnext + I.COUNT - 1) do if exists(id) then r.total = (r.total or 0) + 1 end end
        r.cnext = r.cnext + I.COUNT
        if r.cnext > r.max then I.t0, I.d0 = t, r.done or 0 end
        return
    end
    for id, at in pairs(I.wait) do if t - at >= I.WAIT then I.OnLoaded(id, nil) end end
    I.credit = math.min(I.credit + (dt > I.SLOW and I.RATE / 4 or I.RATE) * math.min(dt, 1), I.INFLIGHT)
    local c, checks = C(), I.CHECKS
    r.pending = type(r.pending) == "table" and r.pending or {}
    local function ask(id)
        I.credit = I.credit - 1
        I.wait[id], I.nwait, r.pending[id] = t, I.nwait + 1, true -- registered first: the answer can fire inside the request
        if pc(c.IsItemDataCachedByID, id) then I.OnLoaded(id, true) else pc(c.RequestLoadItemDataByID, id) end
    end
    while I.redo and #I.redo > 0 and I.credit >= 1 and I.nwait < I.INFLIGHT do ask(table.remove(I.redo)) end -- unanswered at /reload
    while checks > 0 and r.next <= r.max and I.nwait < I.INFLIGHT do
        local id = r.next
        checks = checks - 1
        local e = exists(id)
        if e and I.credit < 1 then break end
        r.next = id + 1
        if e then ask(id) end
    end
    if r.next > r.max and I.nwait == 0 and not (I.redo and #I.redo > 0) then finish(d) end
end

function I.Start()
    local d = db()
    if d.run then
        if d.run.paused then return I.TogglePause() end
        return say(I.Status())
    end
    if not d.partial then d.changed, d.rchanged, d.prevAt = {}, {}, d.at end -- a stopped run's changes stay until a scan finishes
    d.partial = true
    d.run = { next = 1, max = I.MAX_ID, started = wall(), found = 0, done = 0, total = 0, cnext = 1 }
    I.wait, I.nwait, I.credit, I.lastDone, I.redo = {}, 0, 0, nil, nil
    show(true)
    say(L["server scan started: every item, about 10-20 min. It pauses in combat; stay in a quiet spot. Progress shows in the AH scan bar."])
end
function I.Stop()
    local d = db()
    if not d.run then return end
    d.run, I.wait, I.nwait, I.redo = nil, {}, 0, nil
    show(false)
    say(L["server scan stopped (the items read so far are kept)"])
end
function I.TogglePause()
    local r = db().run
    if not r then return end
    r.paused = not r.paused or nil
    if not r.paused then show(true) end
    say(r.paused and L["server scan paused"] or L["server scan resumed"])
end
function I.Running() return db().run ~= nil end

---------------------------------------------------------------- progress (the AH scan bar reads this when no AH scan runs)
function I.Progress(t)
    local d = db()
    local r = d.run
    if r then
        local p = { cancel = true, alpha = 1, onCancel = I.Stop, onPause = I.TogglePause, paused = r.paused and true or nil }
        if (r.cnext or r.max + 1) <= r.max then
            p.pulse, p.text = true, string.format(L["Counting the items the game knows... %d%%"], math.floor((r.cnext - 1) * 100 / math.max(1, r.max)))
            return p
        end
        local frac = math.min(1, (r.done or 0) / math.max(1, r.total or 0))
        p.frac = frac
        if r.paused then p.text = string.format(L["Server scan paused: %s items (%d%%)"], commas(r.found), math.floor(frac * 100))
        else
            p.text = string.format(L["Scanning server items: %s found (%d%%)"], commas(r.found), math.floor(frac * 100))
            local el, n = now() - (I.t0 or now()), (r.done or 0) - (I.d0 or 0)
            if el > 5 and n > 0 and frac < 1 then p.text = p.text .. "  " .. string.format(L["about %s left"], mmss(((r.total or 0) - (r.done or 0)) * el / n)) end
            if I.hold == "combat" then p.text = p.text .. "  |cff9AA0AD" .. L["waits for combat to end"] .. "|r" end
        end
        return p
    end
    local ld = I.lastDone
    t = t or wall()
    if ld and t - ld.t < I.DONE_SHOW then
        return { frac = 1, alpha = math.min(1, (I.DONE_SHOW - (t - ld.t)) / 2),
            text = string.format(L["Server scan done: %s items, %s changed"], commas(ld.n), commas(ld.changed)) }
    end
end
function I.Status()
    local p = I.Progress()
    if p then return p.text end
    local d = db()
    if d.at then return string.format(L["last server scan: %s items, %s changed (%s)"], commas(d.n), commas(count(d.changed)), tostring(pc(_G.date, "%Y-%m-%d %H:%M", d.at) or d.at)) end
    return L["no server scan yet: /tsim items starts one"]
end
function I.Command(rest)
    rest = (rest or ""):lower():match("^%s*(%S*)") or ""
    if rest == "pause" or rest == "resume" then return I.TogglePause()
    elseif rest == "stop" then return I.Stop()
    elseif rest == "status" then return say(I.Status()) end
    return I.Start()
end

---------------------------------------------------------------- recipes: the open profession window (Compat.TradeSkill reads it)
function I.ReadRecipes()
    local CP = ns.Compat
    local ts = CP and CP.TradeSkill and pc(CP.TradeSkill)
    if type(ts) ~= "table" or type(ts.rows) ~= "table" then return 0 end
    local d, n = db(), 0
    for _, row in ipairs(ts.rows) do
        local id = tonumber(row.recipeID)
        if id then
            local parts = {}
            for _, g in ipairs(type(row.reagents) == "table" and row.reagents or {}) do
                if tonumber(g.id) then parts[#parts + 1] = num(g.id) .. "*" .. num(g.need or 1) end
            end
            table.sort(parts)
            local rec = num(row.itemId or 0) .. "*" .. num(row.made or 1) .. ":" .. table.concat(parts, ",") .. ":" .. clean(row.name)
            local old = d.recipes[id]
            if old and old ~= rec and d.rchanged[id] == nil then d.rchanged[id] = old end
            d.recipes[id] = rec
            n = n + 1
        end
    end
    return n
end

---------------------------------------------------------------- Settings > "Scan server" (one button, its state as a line)
function I.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 16, y); head:SetText(L["Server item scan"])
    local b = CF("Button", "TorporSimOptScanServer", f, "UIPanelButtonTemplate")
    b:SetSize(130, 22); b:SetPoint("TOPLEFT", 20, y - 20)
    b.tooltipText = L["Read every item from the game server (about 10-20 min, pauses in combat). TorporSync uploads the finished scan for the guild site and John. Progress shows in the AH scan bar; /tsim items pause|stop."]
    local st = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    st:SetPoint("LEFT", b, "RIGHT", 8, 0); st:SetWidth(210); st:SetJustifyH("LEFT"); st:SetWordWrap(false)
    local function paint()
        local r = db().run
        b:SetText(not r and L["Scan server"] or r.paused and L["Resume scan"] or L["Pause scan"])
        st:SetText(I.Status())
    end
    b:SetScript("OnClick", function() if I.Running() then I.TogglePause() else I.Start() end; paint() end)
    local acc = 0
    b:SetScript("OnUpdate", function(_, e) acc = acc + (e or 0); if acc >= 0.5 then acc = 0; pcall(paint) end end)
    I.settingsBtn, I.settingsText = b, st
    paint()
    return 50
end

---------------------------------------------------------------- events
function I.OnEvent(e, a1, a2)
    if e == "ITEM_DATA_LOAD_RESULT" then return I.OnLoaded(a1, a2)
    elseif e == "PLAYER_ENTERING_WORLD" then
        local r = db().run
        I.until_ = now() + I.SETTLE
        if r then show(true) end
        if r and (a1 or a2) and type(r.pending) == "table" then -- login or /reload: the unanswered ids were lost with the session, ask them again (they stay in pending until answered)
            I.redo = {}
            for id in pairs(r.pending) do id = tonumber(id); if id then I.redo[#I.redo + 1] = id end end
            I.wait, I.nwait, I.credit, I.t0, I.d0 = {}, 0, 0, now() + I.SETTLE, r.done
        end
    elseif e == "TRADE_SKILL_LIST_UPDATE" or e == "TRADE_SKILL_SHOW" then
        if I.recipeSoon or pc(_G.InCombatLockdown) then return end
        I.recipeSoon = true
        local T = _G.C_Timer
        local function go() I.recipeSoon = nil; pc(I.ReadRecipes) end
        if T and T.After then pcall(T.After, 1, go) else go() end
    end
end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        frame = f
        for _, e in ipairs({ "ITEM_DATA_LOAD_RESULT", "PLAYER_ENTERING_WORLD", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_SHOW" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1, a2) pcall(I.OnEvent, e, a1, a2) end)
        f:SetScript("OnUpdate", function(_, dt) pcall(I.Tick, dt) end)
        f:Hide() -- OnUpdate only while a scan runs (Start / resume after a loading screen show it)
    end
end
return I
