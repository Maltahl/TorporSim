-- TorporSim: the field journal (F205, merged F168 fishing tracker; clean-room spec naowh-field-journal). Fish, herbs and dishes with
-- caught / picked / cooked counts per character, grouped by the skill they need. Listing works with counting off; only counting waits for
-- the setting fieldCount (off by default): the loot events are registered only while it is on, the cast event only while the
-- profession window is open. Counts: TorporSimDB.chars[me].field = { fish = {[item]=n}, herb = {[item]=n}, dish = {[spell]=n} }
-- (owner only: never sent, never given to John beyond counts). n = 0 is a tick by hand. Every client value is checked with issecretvalue.
-- Data: the guild pack's `field` table { fish = { {item, skill, poolOnly} }, herb = { {item, skill} }, dish = { {spell, skill} } } (lazy;
-- builder open), herbs fall back to the Farms herb rows. The page is a Journal view in Market > Farm (Farms.lua), no new window.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Fd = {}
ns.Field = Fd

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function clean(v) if v == nil or secret(v) then return nil end return v end

Fd.PAGES = { fish = true, herb = true, dish = true }
Fd.FISH_WINDOW = 2 -- seconds after the Fishing channel ended that a loot window still counts as a catch (when IsFishingLoot is absent)
Fd.BANDS = { { "75", 75 }, { "150", 150 }, { "225", 225 }, { "above", math.huge } }

local function root() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end
function Fd.On() local s = root().settings; return type(s) == "table" and s.fieldCount == true end
local function mine(create)
    local d = root()
    if not create then
        local c = type(d.chars) == "table" and d.chars[ns.CharKey and ns.CharKey() or "?"]
        return type(c) == "table" and type(c.field) == "table" and c.field or nil
    end
    d.chars = type(d.chars) == "table" and d.chars or {}
    local k = ns.CharKey and ns.CharKey() or "?"
    d.chars[k] = type(d.chars[k]) == "table" and d.chars[k] or {}
    local c = d.chars[k]
    c.field = type(c.field) == "table" and c.field or {}
    for p in pairs(Fd.PAGES) do c.field[p] = type(c.field[p]) == "table" and c.field[p] or {} end
    return c.field
end
function Fd.Counts(page) local f = mine(false); return f and f[page] or {} end

-- data and lookups (built on first need)
function Fd.Data()
    local GD = ns.GD
    local d = GD and GD.Data and pc(GD.Data)
    return type(d) == "table" and type(d.field) == "table" and d.field or {}
end
local cache
local function lookups()
    local data = Fd.Data()
    if cache and cache.src == data then return cache end
    cache = { src = data, fish = {}, herb = {}, dish = {} }
    for p in pairs(Fd.PAGES) do for _, e in ipairs(type(data[p]) == "table" and data[p] or {}) do if num(e[1]) then cache[p][e[1]] = e end end end
    if not next(cache.herb) then -- no field pack: the herbs the Farms rows list
        local fd = ns.Farms and ns.Farms.Data and pc(ns.Farms.Data)
        for _, r in ipairs(fd and fd.rows or {}) do
            if r[1] == "h" then for _, d in ipairs(r[7] or {}) do if num(d[1]) then cache.herb[d[1]] = cache.herb[d[1]] or { d[1], num(r[4]) } end end end
        end
    end
    return cache
end

-- by hand: a tick is 0; a second shift-click removes a tick; a real count is never touched
function Fd.Tick(page, id)
    id = num(id)
    if not (Fd.PAGES[page] and id and lookups()[page][id]) then return nil end
    local t = mine(true)[page]
    if t[id] == nil then t[id] = 0 elseif t[id] == 0 then t[id] = nil end
    return t[id]
end
local function add(page, id, n)
    local t = mine(true)[page]
    t[id] = (t[id] or 0) + n
end

-- sections by the skill needed; fish only from pools last
-- the page's entries: the pack's list, else (herbs) the Farms herb rows
local function list(page)
    local d = Fd.Data()[page]
    if type(d) == "table" and #d > 0 then return d end
    if page ~= "herb" then return {} end
    local out = {}
    for _, e in pairs(lookups().herb) do out[#out + 1] = e end
    table.sort(out, function(a, b) return a[1] < b[1] end)
    return out
end
function Fd.Sections(page)
    local out = {}
    for _, b in ipairs(Fd.BANDS) do out[#out + 1] = { key = b[1], max = b[2], list = {} } end
    local pool = page == "fish" and { key = "pool", list = {} } or nil
    for _, e in ipairs(list(page)) do
        if pool and e[3] then pool.list[#pool.list + 1] = e
        else
            local sk = num(e[2]) or 0
            for _, s in ipairs(out) do if sk <= s.max then s.list[#s.list + 1] = e; break end end
        end
    end
    for _, s in ipairs(out) do table.sort(s.list, function(a, b) return (num(a[2]) or 0) < (num(b[2]) or 0) or ((num(a[2]) or 0) == (num(b[2]) or 0) and a[1] < b[1]) end) end
    if pool then out[#out + 1] = pool end
    return out
end
-- had, total for a page (ticked and counted both count as had)
function Fd.Progress(page)
    local l = list(page)
    local c, had = Fd.Counts(page), 0
    for _, e in ipairs(l) do if c[e[1]] then had = had + 1 end end
    return had, #l
end

-- the page as flat rows for a list: { head = key, had, n } then { id, skill, count } per entry; empty sections left out
function Fd.Rows(page)
    local c, out = Fd.Counts(page), {}
    for _, s in ipairs(Fd.Sections(page)) do
        if #s.list > 0 then
            local had = 0
            for _, e in ipairs(s.list) do if c[e[1]] then had = had + 1 end end
            out[#out + 1] = { head = s.key, had = had, n = #s.list }
            for _, e in ipairs(s.list) do out[#out + 1] = { id = e[1], skill = num(e[2]), pool = e[3] and true or nil, count = c[e[1]] } end
        end
    end
    return out
end

-- name and icon for a row (client calls under pcall; the id when the client has not loaded it yet)
function Fd.Name(page, id)
    if page == "dish" then
        local CS = _G.C_Spell
        local n = pc(CS and CS.GetSpellName or _G.GetSpellInfo, id)
        return type(n) == "string" and n or ("#" .. tostring(id))
    end
    local CI = _G.C_Item
    local n = pc(CI and CI.GetItemNameByID, id)
    return type(n) == "string" and n or ("#" .. tostring(id))
end
function Fd.Icon(page, id)
    local t
    if page == "dish" then t = pc(_G.C_Spell and _G.C_Spell.GetSpellTexture or _G.GetSpellTexture, id)
    else t = pc(_G.C_Item and _G.C_Item.GetItemIconByID, id) or pc(_G.GetItemIcon, id) end
    return t or "Interface\\Icons\\INV_Misc_QuestionMark"
end
Fd.TITLE = { fish = "Fish", herb = "Herbs", dish = "Cooking" }
Fd.HEAD = { ["75"] = "Skill up to 75", ["150"] = "Skill 76 to 150", ["225"] = "Skill 151 to 225", above = "Skill above 225", pool = "Schools only" }

---------------------------------------------------------------- counting (loot: the slot snapshot; cast: the open profession window)
local snap, channelEnd, tradeOpen = nil, nil, false
local function fishingLoot()
    if type(_G.IsFishingLoot) == "function" then return clean(pc(_G.IsFishingLoot)) == true end
    local now = num(pc(_G.GetTime))
    return channelEnd ~= nil and now ~= nil and now - channelEnd >= 0 and now - channelEnd <= Fd.FISH_WINDOW
end
function Fd.OnLootOpened()
    snap = {}
    local L2 = lookups()
    local fishing = fishingLoot()
    local nraw = pc(_G.GetNumLootItems)
    local n = clean(nraw) ~= nil and num(nraw) or 0
    for i = 1, n do
        local link = clean(pc(_G.GetLootSlotLink, i))
        local id = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
        local ok, _, _, q = pcall(_G.GetLootSlotInfo, i)
        local qty = ok and clean(q) ~= nil and num(q) or nil
        if id and qty and qty > 0 then
            local guid = clean(pc(_G.GetLootSourceInfo, i)) -- a catch and a pick both come from a game object (bobber, node)
            if type(guid) == "string" and guid:find("^GameObject%-") then
                if fishing then
                    if L2.fish[id] then snap[i] = { "fish", id, qty } end
                elseif L2.herb[id] then snap[i] = { "herb", id, qty } end
            end
        end
    end
end
function Fd.OnSlotCleared(i)
    local s = snap and snap[clean(i) or -1]
    if not s then return end
    snap[i] = nil
    add(s[1], s[2], s[3])
end
function Fd.OnLootClosed() snap = nil end
function Fd.OnCast(unit, spell)
    if unit ~= "player" or not tradeOpen then return end
    spell = clean(spell)
    if not (spell and num(spell) and lookups().dish[spell]) then return end
    add("dish", spell, 1)
end

local EVENTS = { "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED", "UNIT_SPELLCAST_CHANNEL_STOP", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" }
local frame
local function handler(_, e, a, b, c)
    if not Fd.On() then return end
    if e == "LOOT_OPENED" then Fd.OnLootOpened()
    elseif e == "LOOT_SLOT_CLEARED" then Fd.OnSlotCleared(a)
    elseif e == "LOOT_CLOSED" then Fd.OnLootClosed()
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" then if a == "player" then channelEnd = num(pc(_G.GetTime)) end
    elseif e == "TRADE_SKILL_SHOW" then tradeOpen = true; Fd.Apply()
    elseif e == "TRADE_SKILL_CLOSE" then tradeOpen = false; Fd.Apply()
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" then Fd.OnCast(a, c) end
end
-- register while on, unregister while off (also called when the setting changes)
function Fd.Apply()
    if not _G.CreateFrame then return end
    if not frame then
        frame = _G.CreateFrame("Frame")
        if frame.SetScript then frame:SetScript("OnEvent", function(...) pcall(handler, ...) end) end
    end
    local on = Fd.On()
    for _, e in ipairs(EVENTS) do pcall(on and frame.RegisterEvent or frame.UnregisterEvent, frame, e) end
    -- the cast event only while the profession window is open, for the player only
    if on and tradeOpen then pcall(frame.RegisterUnitEvent or frame.RegisterEvent, frame, "UNIT_SPELLCAST_SUCCEEDED", "player")
    else pcall(frame.UnregisterEvent, frame, "UNIT_SPELLCAST_SUCCEEDED") end
    if not on then snap, tradeOpen = nil, false end
end
if ns.On then ns.On("OPTIONS", function() Fd.Apply() end) end
Fd.Apply()

---------------------------------------------------------------- John tools (F300): counts only, no names of other characters
local TL = ns.Tools
if TL then
    TL.Register("field.summary", { kind = "read", desc = "Field journal: how many fish, herbs and dishes this character has caught, picked or cooked, of the total",
        returns = "{ count, fish = { had, n }, herb = { had, n }, dish = { had, n } }", run = function()
            local out = { count = Fd.On() }
            for _, p in ipairs({ "fish", "herb", "dish" }) do local h, n = Fd.Progress(p); out[p] = { had = h, n = n } end
            return out
        end })
    TL.Register("field.count", { kind = "action", desc = "Turn field journal counting (fish caught, herbs picked, dishes cooked) on or off",
        args = { on = { type = "boolean", req = true } }, returns = "{ count }", run = function(a)
            local s = root().settings; if type(s) ~= "table" then s = {}; root().settings = s end
            s.fieldCount = a.on == true; Fd.Apply()
            return { count = s.fieldCount }
        end })
end

return Fd
