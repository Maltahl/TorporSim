-- TorporSim: gathering journal (4.20, F077; specs naowh-glimmer.md and blackthornes-farmer.md, clean room, behaviour and interface only).
-- Per node type: how many you gathered and what it gave (LOOT_READY + GetLootSourceInfo, a GameObject source only), a toast for the
-- first node of a kind, zone loops (a run = gathers in one zone with no gap over RUN_GAP, runs per zone), and a respawn time learned from
-- your own revisits to the same spot ("back in ~N min" once you have come back 3 times). The skill colour (red/orange/yellow/green/grey)
-- comes from the farm data's node skills only (Farms rows kind h/o, low skill); without that data nothing is tinted.
-- Sparkle (off by default): the soft-interact nameplate CVars, written only out of combat, the player's prior values saved and
-- restored. No minimap node detection (the tooltip text is secret on Forever). Shown on the Farm page (Farms.lua) and in John's tools.
-- The journal is account-wide in TorporSimDB.gather and bounded (MAX_* below); nothing leaves the machine.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = {}
ns.Gather = G

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function now() return num(pc(_G.time)) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local floor = math.floor

G.MAX_NODES, G.MAX_RUNS, G.MAX_ZONES, G.MAX_SPOTS, G.MAX_ITEMS, G.VISITS = 200, 20, 60, 150, 20, 6
G.RUN_GAP, G.MIN_REVISIT, G.REVISITS = 600, 60, 3 -- seconds between gathers that end a run; shortest gap that counts as a revisit
G.CVARS = { { "SoftTargetInteract", "3" }, { "SoftTargetIconGameObject", "1" }, { "SoftTargetNameplateInteract", "1" } }

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.gather) ~= "table" then d.gather = {} end
    local g = d.gather
    for _, k in ipairs({ "nodes", "zones", "spots" }) do if type(g[k]) ~= "table" then g[k] = {} end end
    if type(g.runs) ~= "table" then g.runs = {} end
    return g
end
-- drop the entries with the oldest `last` until at most `cap` are left
local function trim(t, cap)
    local n = 0
    for _ in pairs(t) do n = n + 1 end
    while n > cap do
        local oldK, oldT
        for k, v in pairs(t) do local at = type(v) == "table" and num(v.last) or 0; if not oldT or at < oldT then oldK, oldT = k, at end end
        t[oldK] = nil; n = n - 1
    end
end

---------------------------------------------------------------- node skills from the farm data
local idx, idxOf
local function index()
    local F = ns.Farms
    local d = F and F.Data and pc(F.Data)
    if d ~= idxOf then
        idx, idxOf = {}, d
        for _, r in ipairs(type(d) == "table" and type(d.rows) == "table" and d.rows or {}) do
            if (r[1] == "h" or r[1] == "o") and type(r[2]) == "string" then idx[r[2]:lower()] = { kind = r[1] == "h" and "herb" or "ore", skill = num(r[4]) } end
        end
    end
    return idx or {}
end
function G.SkillOf(name) local e = index()[tostring(name or ""):lower()]; return e and e.skill or nil end
function G.KindOf(name) local e = index()[tostring(name or ""):lower()]; return e and e.kind or nil end
-- the classic skill-up colour: your skill P against the node's S
function G.Tint(p, s)
    p, s = num(p), num(s)
    if not p or not s then return nil end
    if p < s then return "red" elseif p < s + 25 then return "orange" elseif p < s + 50 then return "yellow" elseif p < s + 100 then return "green" end
    return "grey"
end
G.RGB = { red = { 1, .25, .2 }, orange = { 1, .5, .1 }, yellow = { 1, .9, .2 }, green = { .3, .9, .3 }, grey = { .6, .6, .6 } }

---------------------------------------------------------------- the journal
function G.Pos()
    local M = _G.C_Map
    local m = M and pc(M.GetBestMapForUnit, "player")
    local p = m and pc(M.GetPlayerMapPosition, m, "player")
    if type(p) == "table" and p.GetXY then local x, y = p:GetXY(); return num(x), num(y) end
end
local function bucket(v) return floor((num(v) or 0) * 50 + 0.5) end -- 2 % of the map
local function spotKey(zone, obj, x, y) return zone .. "|" .. obj .. "|" .. bucket(x) .. "|" .. bucket(y) end
local function objOf(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    return tonumber(guid:match("^GameObject%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end
function G.Node(obj) return db().nodes[obj] end
function G.Runs() return db().runs end
function G.Zone(z) return db().zones[z] end

local function median(t) table.sort(t); return t[floor((#t + 1) / 2)] end
local function revisit(g, zone, obj, t)
    local x, y = G.Pos()
    if not x or not y then return end
    local k = spotKey(zone, obj, x, y)
    local s = g.spots[k] or { v = {} }
    g.spots[k] = s
    local lastV = s.v[#s.v]
    if lastV and t - lastV < G.MIN_REVISIT then return end
    s.v[#s.v + 1] = t; s.last = t
    while #s.v > G.VISITS do table.remove(s.v, 1) end
    trim(g.spots, G.MAX_SPOTS)
end
-- minutes this spot took to come back, from the median gap of your own visits; nil until you have revisited it REVISITS times
function G.Respawn(zone, obj, x, y)
    if not x then x, y = G.Pos() end
    local s = x and y and db().spots[spotKey(zone, obj, x, y)]
    if not s or #s.v - 1 < G.REVISITS then return nil end
    local gaps = {}
    for i = 2, #s.v do gaps[#gaps + 1] = s.v[i] - s.v[i - 1] end
    return floor(median(gaps) / 60 + 0.5)
end
function G.BackIn(zone, obj, x, y) local m = G.Respawn(zone, obj, x, y); return m and string.format(L["back in about %d min"], m) or nil end

-- one gathered node: src = { guid =, name =, zone = }, items = { { id =, qty = } } -> true when counted
local lastGuid
function G.OnLoot(src, items)
    local obj = type(src) == "table" and objOf(src.guid)
    if not obj or src.guid == lastGuid then return false end
    lastGuid = src.guid
    local g, t = db(), now()
    local zone = tostring(src.zone or "?")
    local n = g.nodes[obj]
    local new = n == nil
    if new then n = { count = 0, items = {}, first = t }; g.nodes[obj] = n end
    n.name = n.name or src.name
    n.kind = n.kind or G.KindOf(n.name) or "other"
    n.count, n.last = n.count + 1, t
    for _, it in ipairs(items or {}) do
        local id, q = num(it.id), num(it.qty) or 1
        if id then
            local c = 0
            for _ in pairs(n.items) do c = c + 1 end
            if n.items[id] or c < G.MAX_ITEMS then n.items[id] = (n.items[id] or 0) + q end
        end
    end
    local z = g.zones[zone] or { runs = 0, nodes = 0 }
    g.zones[zone] = z
    z.nodes, z.last = z.nodes + 1, t
    local r = g.runs[#g.runs]
    if not r or r.zone ~= zone or t - r.last > G.RUN_GAP then
        r = { zone = zone, start = t, last = t, n = 0 }
        g.runs[#g.runs + 1] = r
        z.runs = z.runs + 1
        while #g.runs > G.MAX_RUNS do table.remove(g.runs, 1) end
    end
    r.n, r.last = r.n + 1, t
    revisit(g, zone, obj, t)
    trim(g.nodes, G.MAX_NODES); trim(g.zones, G.MAX_ZONES)
    if new then
        local line = string.format(L["New node: %s"], n.name or ("#" .. obj))
        local Gov = ns.Governor
        local fn = function() pc(_G.print, "|cffF0B938TorporSim|r " .. line) end
        if Gov and Gov.Toast then Gov.Toast(fn, line) else fn() end
    end
    return true
end

-- the open loot window: its first GameObject source plus the items that came from it
function G.OnLootReady()
    local F = ns.Farms
    local slots = F and F.ReadLoot and pc(F.ReadLoot) or {}
    local src, items = nil, {}
    for _, s in ipairs(slots) do
        local guid = s.sources and s.sources[1] and s.sources[1].guid
        if objOf(guid) then
            src = src or { guid = guid }
            if s.id then items[#items + 1] = { id = s.id, qty = s.qty } end
        end
    end
    if not src then return false end
    local obj = pc(_G.UnitName, "softinteract")
    local ug = pc(_G.UnitGUID, "softinteract")
    if type(obj) == "string" and not secret(obj) and type(ug) == "string" and not secret(ug) and ug == src.guid then src.name = obj end
    src.zone = pc(_G.GetRealZoneText) or pc(_G.GetZoneText)
    return G.OnLoot(src, items)
end

---------------------------------------------------------------- the page lines (Farm page) and tint of the soft target
function G.Lines()
    local g = db()
    local kinds, total, types = {}, 0, 0
    for _, n in pairs(g.nodes) do kinds[n.kind or "other"] = (kinds[n.kind or "other"] or 0) + n.count; total = total + n.count; types = types + 1 end
    if total == 0 then return nil end
    local sub = string.format(L["%d nodes of %d kinds: %d herb, %d ore"], total, types, kinds.herb or 0, kinds.ore or 0)
    local r = g.runs[#g.runs]
    local line = r and string.format(L["Last run: %d nodes in %s"], r.n, r.zone) or ""
    local x, y = G.Pos()
    local best
    for k, s in pairs(g.spots) do
        local z, o, bx, by = k:match("^(.*)|(%d+)|(%-?%d+)|(%-?%d+)$")
        local m = z and #s.v - 1 >= G.REVISITS and G.Respawn(z, tonumber(o), tonumber(bx) / 50, tonumber(by) / 50)
        if m and (not best or s.last > best.last) then best = { last = s.last, m = m, z = z, o = tonumber(o) } end
    end
    if best then local nm = g.nodes[best.o]; line = line .. "  ·  " .. (nm and nm.name or "?") .. " " .. string.format(L["back in about %d min"], best.m) end
    return sub, line
end
function G.Summary()
    local g = db()
    local out = { nodes = 0, kinds = {}, runs = #g.runs, zones = {} }
    for obj, n in pairs(g.nodes) do out.nodes = out.nodes + n.count; out.kinds[n.kind or "other"] = (out.kinds[n.kind or "other"] or 0) + n.count end
    for z, v in pairs(g.zones) do out.zones[#out.zones + 1] = { zone = z, runs = v.runs, nodes = v.nodes } end
    table.sort(out.zones, function(a, b) return a.nodes > b.nodes end)
    for i = #out.zones, 4, -1 do out.zones[i] = nil end
    return out
end

---------------------------------------------------------------- sparkle: the soft-interact CVars (out of combat, restored on off)
local pending
function G.Sparkle() return db().sparkle == true end
function G.SetSparkle(on)
    on = on and true or false
    if inCombat() then pending = on and "on" or "off"; return false end
    local g = db()
    if on then
        if type(g.saved) ~= "table" then
            g.saved = {}
            for _, c in ipairs(G.CVARS) do local v = pc(_G.GetCVar, c[1]); if v ~= nil then g.saved[c[1]] = tostring(v) end end
        end
        for _, c in ipairs(G.CVARS) do if g.saved[c[1]] ~= nil then pc(_G.SetCVar, c[1], c[2]) end end
    elseif type(g.saved) == "table" then
        for k, v in pairs(g.saved) do pc(_G.SetCVar, k, v) end
        g.saved = nil
    end
    g.sparkle = on
    pending = nil
    return true
end
function G.OnRegenEnabled() if pending then G.SetSparkle(pending == "on") end end

-- the soft target's skill colour on its nameplate (a glow texture on the pooled plate; hidden in combat and when nothing is lit)
local glow
local function hideGlow() if glow then pcall(glow.Hide, glow) end end
function G.OnSoftTarget()
    hideGlow()
    if not G.Sparkle() or inCombat() or not _G.CreateFrame then return end
    local name = pc(_G.UnitName, "softinteract")
    if type(name) ~= "string" or secret(name) then return end
    local tint = G.Tint(G.PlayerSkill(G.KindOf(name)), G.SkillOf(name))
    local plate = tint and _G.C_NamePlate and pc(_G.C_NamePlate.GetNamePlateForUnit, "softinteract")
    if not plate then return end
    if not glow then glow = plate:CreateTexture(nil, "OVERLAY"); glow:SetTexture("Interface\\Buttons\\WHITE8x8") end
    local c = G.RGB[tint]
    glow:SetParent(plate); glow:ClearAllPoints(); glow:SetPoint("BOTTOM", plate, "TOP", 0, 2); glow:SetSize(14, 4)
    glow:SetVertexColor(c[1], c[2], c[3], .9); glow:Show()
end
-- your skill in Herbalism / Mining (rank + modifier)
function G.PlayerSkill(kind)
    local want = kind == "herb" and "herbalism" or kind == "ore" and "mining" or nil
    if not want then return nil end
    local ps = { pc(_G.GetProfessions) }
    for i = 1, 6 do
        local i = ps[i]
        if i then
        local nm, _, rank, _, _, _, _, mod = pc(_G.GetProfessionInfo, i)
        if type(nm) == "string" and nm:lower() == want then return (num(rank) or 0) + (num(mod) or 0) end
        end
    end
end

---------------------------------------------------------------- events and John tools (F300)
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "LOOT_READY", "PLAYER_SOFT_INTERACT_CHANGED", "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_LOGIN", "NAME_PLATE_UNIT_REMOVED" }) do pcall(fr.RegisterEvent, fr, e) end
    local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end
    fr:SetScript("OnEvent", GW("Gather", function(_, e)
        if e == "LOOT_READY" then G.OnLootReady()
        elseif e == "PLAYER_SOFT_INTERACT_CHANGED" then G.OnSoftTarget()
        elseif e == "PLAYER_REGEN_ENABLED" then G.OnRegenEnabled()
        elseif e == "PLAYER_REGEN_DISABLED" or e == "NAME_PLATE_UNIT_REMOVED" then hideGlow()
        elseif e == "PLAYER_LOGIN" then if G.Sparkle() then G.SetSparkle(true) end end
    end))
end
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("gather.summary", { kind = "read", desc = "Gathering journal: nodes gathered by kind, runs, the busiest zones",
        returns = "{ nodes, kinds = { herb, ore }, runs, zones = { {zone, runs, nodes} x3 } }", run = function() return G.Summary() end })
    Tools.Register("gather.sparkle", { kind = "action", desc = "Light herbs and ore with the soft-interact nameplate (out of combat; your own settings are restored when off)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return G.SetSparkle(a.on) end })
end

return G
