-- TorporSim: healer mana list (F257, spec naowh-combat-hud.md "Healer mana"; behaviour only, nothing copied).
-- A small movable list of the group's healers with their mana share and a "drinking" mark. In combat Forever hands us secret
-- values: the share is drawn with UnitPowerPercent -> SetFormattedText (secret-accepting), never compared or added in Lua.
-- Sorting and colours use the share only while it is a plain number (or while the F295 readers can answer); else the last order stands.
-- The drink aura is read only while auras are not secret (C_Secrets.ShouldAurasBeSecret); the last answer stands otherwise.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.HealerMana = H

H.COALESCE = 0.25                 -- seconds: bursts of events become one redraw
H.LOW, H.OUT = 60, 30             -- design values: under 60 = running low, under 30 = nearly out
H.MAX_ROWS = 8
H.DRINK_SPELL_ID = 430            -- Drink (rank 1); we look up its name once so the client language decides the text (in-game check)
H.DRINK_IDS = { 430, 431, 432, 1133, 1135, 1137 } -- fallback ids for the F295 aura reader
H.HEALING_CLASSES = { PRIEST = true, PALADIN = true, SHAMAN = true, DRUID = true }
H.COLOURS = { ok = { 0.45, 0.85, 0.45 }, low = { 1, 0.8, 0.2 }, out = { 1, 0.3, 0.25 }, unknown = { 0.8, 0.8, 0.8 } }
local UNIT_EVENTS = { "UNIT_POWER_UPDATE", "UNIT_MAXPOWER", "UNIT_DISPLAYPOWER", "UNIT_AURA", "UNIT_CONNECTION" }

local state = { order = {}, drink = {}, last = {}, dirty = false, acc = 0, rows = {}, watchers = {}, healers = {} }
H.state = state

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return a, b end return nil end
local function inCombat() return call(_G.InCombatLockdown) and true or false end

---------------------------------------------------------------- settings
local function charDb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.hud) ~= "table" then d.hud = {} end
    if type(d.hud.pos) ~= "table" then d.hud.pos = {} end
    return d.hud
end
function H.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.hud) ~= "table" then d.hud = {} end
    if type(d.hud.heal_mana) ~= "table" then d.hud.heal_mana = {} end
    local c = d.hud.heal_mana
    if c.on == nil then c.on = true end
    if c.onlyInGroup == nil then c.onlyInGroup = true end
    if c.incl_me == nil then c.incl_me = false end
    if c.markDrinking == nil then c.markDrinking = true end
    if c.growUp == nil then c.growUp = false end
    return c
end
H.OPTIONS = { "on", "onlyInGroup", "incl_me", "markDrinking", "growUp" }
function H.SetOption(k, v)
    local ok = false
    for _, o in ipairs(H.OPTIONS) do if o == k then ok = true end end
    if not ok or type(v) ~= "boolean" then return nil, "bad option" end
    H.Cfg()[k] = v
    H.Refresh()
    return true
end

---------------------------------------------------------------- who heals
-- role HEALER, or no role and a healing class
function H.IsHealer(unit)
    local role = call(_G.UnitGroupRolesAssigned, unit)
    if role == "HEALER" then return true end
    if role and role ~= "NONE" then return false end
    local _, c = call(_G.UnitClass, unit)
    return c ~= nil and H.HEALING_CLASSES[c] == true
end

function H.Units()
    local list = {}
    local inRaid = call(_G.IsInRaid)
    local n = call(_G.GetNumGroupMembers) or 0
    if inRaid then
        for i = 1, math.min(n, 40) do
            local u = "raid" .. i
            if not call(_G.UnitIsUnit, u, "player") then list[#list + 1] = u end
        end
    else for i = 1, 4 do list[#list + 1] = "party" .. i end end
    if H.Cfg().incl_me then list[#list + 1] = "player" end
    return list
end

function H.Healers()
    local out = {}
    for _, u in ipairs(H.Units()) do
        if call(_G.UnitExists, u) and H.IsHealer(u) then out[#out + 1] = u end
    end
    return out
end

---------------------------------------------------------------- the share
-- the mana share 0..100, plain or secret; nil when the unit is not on mana now (a druid in a form keeps the last share)
function H.Share(unit)
    local pt = call(_G.UnitPowerType, unit)
    if pt ~= nil and pt ~= 0 then return state.last[unit] end
    local scale = _G.CurveConstants and _G.CurveConstants.ScaleTo100
    local v = call(_G.UnitPowerPercent, unit, 0, false, scale)
    if v == nil then return state.last[unit] end
    state.last[unit] = v
    return v
end

-- colour class for a share: "ok" | "low" | "out" | "unknown". A secret share is asked of the F295 compare reader, never compared here.
function H.Level(v)
    if v == nil then return "unknown" end
    if secret(v) then
        local S = ns.Secrets
        if not (S and S.AtLeast) then return "unknown" end
        local lowOk = S.AtLeast(v, H.LOW, 0, 100)
        if lowOk == nil then return "unknown" end
        if lowOk then return "ok" end
        local outOk = S.AtLeast(v, H.OUT, 0, 100)
        if outOk == nil then return "low" end
        return outOk and "low" or "out"
    end
    if type(v) ~= "number" then return "unknown" end
    if v < H.OUT then return "out" end
    if v < H.LOW then return "low" end
    return "ok"
end

-- order: plain shares sort high to low; any secret share freezes the order (last order kept, newcomers appended)
function H.Order(units, shares)
    local anySecret = false
    for _, u in ipairs(units) do if secret(shares[u]) or type(shares[u]) ~= "number" then anySecret = true end end
    local out, seen = {}, {}
    if anySecret then
        for _, u in ipairs(state.order) do
            for _, w in ipairs(units) do if w == u and not seen[u] then out[#out + 1] = u; seen[u] = true end end
        end
        for _, u in ipairs(units) do if not seen[u] then out[#out + 1] = u; seen[u] = true end end
    else
        for i, u in ipairs(units) do out[i] = u end
        local idx = {}
        for i, u in ipairs(out) do idx[u] = i end
        table.sort(out, function(a, b) if shares[a] ~= shares[b] then return shares[a] > shares[b] end return idx[a] < idx[b] end)
    end
    state.order = out
    return out
end

---------------------------------------------------------------- drinking
local drinkName
local function drinkLabel()
    if drinkName == nil then
        local CS = _G.C_Spell
        local n = CS and call(CS.GetSpellName, H.DRINK_SPELL_ID)
        if n == nil then local info = CS and call(CS.GetSpellInfo, H.DRINK_SPELL_ID); n = type(info) == "table" and info.name or false end
        drinkName = n or false
    end
    return drinkName or nil
end
local function aurasSecret()
    local CS = _G.C_Secrets
    return CS and call(CS.ShouldAurasBeSecret) and true or false
end
-- true | false; while auras are restricted the last answer stands (nil = never known)
function H.IsDrinking(unit)
    if aurasSecret() then
        local S = ns.Secrets
        if S and S.HasAura and S.IsOn and S.IsOn("aura_presence") then
            local r = call(S.HasAura, unit, "drink", H.DRINK_IDS, false)
            if r ~= nil then state.drink[unit] = r and true or false end
        end
        return state.drink[unit]
    end
    local name = drinkLabel()
    if not name then return state.drink[unit] end
    local CU = _G.C_UnitAuras
    local a = CU and call(CU.GetAuraDataBySpellName, unit, name, "HELPFUL")
    if a ~= nil and secret(a) then return state.drink[unit] end
    state.drink[unit] = (a ~= nil)
    return state.drink[unit]
end

---------------------------------------------------------------- frames
local frame, event
local function make(kind, parent)
    return call(_G.CreateFrame, kind, nil, parent)
end
local function ensureFrame()
    if frame then return frame end
    if type(_G.CreateFrame) ~= "function" then return nil end
    frame = call(_G.CreateFrame, "Frame", "TorporSimHealerMana", _G.UIParent)
    if not frame then return nil end
    call(frame.SetSize, frame, 130, 16)
    local p = charDb().pos.heal_mana
    if type(p) == "table" and p.point then call(frame.SetPoint, frame, p.point, _G.UIParent, p.rel or p.point, p.x or 0, p.y or 0)
    else call(frame.SetPoint, frame, "TOPLEFT", _G.UIParent, "TOPLEFT", 20, -220) end
    call(frame.SetMovable, frame, true)
    call(frame.EnableMouse, frame, true)
    call(frame.RegisterForDrag, frame, "LeftButton")
    call(frame.SetScript, frame, "OnDragStart", function(f) if not inCombat() then call(f.StartMoving, f) end end)
    call(frame.SetScript, frame, "OnDragStop", function(f)
        call(f.StopMovingOrSizing, f)
        local point, _, rel, x, y = call(f.GetPoint, f)
        if point then charDb().pos.heal_mana = { point = point, rel = rel, x = x, y = y } end
    end)
    return frame
end
local function row(i)
    local r = state.rows[i]
    if r then return r end
    local f = ensureFrame()
    if not f then return nil end
    r = {}
    r.name = call(f.CreateFontString, f, nil, "OVERLAY", "GameFontNormalSmall")
    r.pct = call(f.CreateFontString, f, nil, "OVERLAY", "GameFontNormalSmall")
    if not (r.name and r.pct) then return nil end
    state.rows[i] = r
    return r
end

local function show(units, shares)
    local f = ensureFrame()
    if not f then return end
    local cfg = H.Cfg()
    local step = cfg.growUp and 14 or -14
    for i = 1, H.MAX_ROWS do
        local r = state.rows[i]
        local u = units[i]
        if u then
            r = row(i)
            if r then
                local nm = call(_G.UnitName, u) or "?"
                if cfg.markDrinking and H.IsDrinking(u) then nm = nm .. " (drink)" end
                local _, class = call(_G.UnitClass, u)
                local col = _G.RAID_CLASS_COLORS and class and _G.RAID_CLASS_COLORS[class]
                call(r.name.ClearAllPoints, r.name)
                call(r.name.SetPoint, r.name, "TOPLEFT", f, "TOPLEFT", 0, (i - 1) * step)
                call(r.pct.ClearAllPoints, r.pct)
                call(r.pct.SetPoint, r.pct, "TOPRIGHT", f, "TOPRIGHT", 0, (i - 1) * step)
                call(r.name.SetText, r.name, nm)
                if col then call(r.name.SetTextColor, r.name, col.r, col.g, col.b) end
                -- the share goes to SetFormattedText whether plain or secret; %.0f, never %d
                if shares[u] ~= nil then call(r.pct.SetFormattedText, r.pct, "%.0f%%", shares[u]) else call(r.pct.SetText, r.pct, "?") end
                local c = H.COLOURS[H.Level(shares[u])]
                call(r.pct.SetTextColor, r.pct, c[1], c[2], c[3])
                call(r.name.Show, r.name); call(r.pct.Show, r.pct)
            end
        elseif r then call(r.name.Hide, r.name); call(r.pct.Hide, r.pct) end
    end
end

function H.Wanted()
    local c = H.Cfg()
    if not c.on then return false end
    if c.onlyInGroup and not (call(_G.IsInGroup)) then return false end
    return true
end

function H.Redraw()
    state.dirty = false
    if not H.Wanted() then
        if frame then call(frame.Hide, frame) end
        return
    end
    local units = H.Healers()
    state.healers = units
    local shares = {}
    for _, u in ipairs(units) do shares[u] = H.Share(u) end
    local ordered = H.Order(units, shares)
    if #ordered == 0 then if frame then call(frame.Hide, frame) end return end
    show(ordered, shares)
    if frame then call(frame.Show, frame) end
end

-- units we watch: one watcher per healer, registered only for that unit's events
function H.Watch()
    local want = {}
    for _, u in ipairs(H.Wanted() and H.Healers() or {}) do want[u] = true end
    for u, w in pairs(state.watchers) do
        if not want[u] then call(w.UnregisterAllEvents, w); state.watchers[u] = nil end
    end
    for u in pairs(want) do
        if not state.watchers[u] then
            local w = call(_G.CreateFrame, "Frame")
            if w then
                for _, e in ipairs(UNIT_EVENTS) do call(w.RegisterUnitEvent, w, e, u) end
                call(w.SetScript, w, "OnEvent", function() H.Dirty() end)
                state.watchers[u] = w
            end
        end
    end
end

-- coalesce: the OnUpdate runs on an always-shown driver frame (WoW never runs OnUpdate on a hidden frame, and the list hides itself)
-- and only while a redraw is pending
local function tick(_, dt)
    state.acc = state.acc + (dt or 0)
    if state.acc >= H.COALESCE then
        state.dirty = false
        if state.driver then call(state.driver.SetScript, state.driver, "OnUpdate", nil) end
        H.Redraw()
    end
end
function H.Dirty()
    if state.dirty then return end
    state.dirty = true
    state.acc = 0
    if not state.driver then H.Init() end
    if state.driver then call(state.driver.SetScript, state.driver, "OnUpdate", tick) end
end

function H.Refresh() H.Watch(); H.Dirty() end

local ROSTER = { "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD", "PLAYER_ROLES_ASSIGNED", "PLAYER_REGEN_ENABLED" }
function H.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" or e == "GROUP_ROSTER_UPDATE" or e == "PLAYER_ENTERING_WORLD" or e == "PLAYER_ROLES_ASSIGNED" then H.Refresh() end
end
function H.Init()
    if event or type(_G.CreateFrame) ~= "function" then return end
    event = call(_G.CreateFrame, "Frame")
    if not event then return end
    state.driver = event
    for _, e in ipairs(ROSTER) do call(event.RegisterEvent, event, e) end
    call(event.SetScript, event, "OnEvent", function(_, e) H.OnEvent(e) end)
end

---------------------------------------------------------------- John tools (F300): plain facts only; no names leave the machine
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("healermana.status", { kind = "read", desc = "Healer mana list: on, how many healers, each class with its mana share when readable (unknown in combat)",
        returns = "{ on, healers = { { class, pct|nil, drinking|nil } } }",
        run = function()
            local out = {}
            for _, u in ipairs(state.healers) do
                local v = state.last[u]
                local _, class = call(_G.UnitClass, u)
                out[#out + 1] = { class = class or "?", pct = (type(v) == "number" and not secret(v)) and math.floor(v + 0.5) or nil, drinking = state.drink[u] }
            end
            return { on = H.Cfg().on, healers = out }
        end })
    Tools.Register("healermana.set_option", { kind = "action", desc = "Healer mana list setting: on, only in group, include me, drinking mark, grow up",
        args = { option = { type = "enum", req = true, values = H.OPTIONS }, value = { type = "boolean", req = true } },
        run = function(a) return H.SetOption(a.option, a.value) end })
end

H.Init()
return H
