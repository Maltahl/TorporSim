-- TorporSim: aura and trigger tools (F332, inventory row; TellMeWhen/WeakAuras-lite behaviour only, nothing copied).
-- A trigger watches one thing and draws one icon or bar for it: your own buff, a debuff on the target, a proc (a buff you
-- expect to flash), a spell cooldown or an item cooldown. It covers the cooldown-tracker and CC-duration asks (X15) for self and target.
-- Forever rules: no combat log; aura data and cooldowns are secret in combat. So the data path is, in order:
--   1. plain read (C_UnitAuras / C_Spell / C_Item) when the client gives numbers;
--   2. in combat, auras: the F295 presence sensor (Secrets.HasAura: the game's own aura container filtered to the spell id), which says
--      yes/no but not how long; the last known expiry still counts down;
--   3. in combat, cooldowns: the player's own UNIT_SPELLCAST_SUCCEEDED plus the base length seen out of combat; the client's duration
--      object goes straight into the Cooldown sweep as a sink and is never read.
-- Unknown stays unknown: we never guess a time we have not seen. Triggers are saved per character (TorporSimCharDB.triggers), never
-- synced, never in John's dataset. Frames are plain frames (no secure parts), so showing and hiding in combat is allowed.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local A = {}
ns.Auras = A

A.MAX = 24
A.GCD = 1.5 -- a cooldown of this length or less is the global cooldown, not the spell's
A.KINDS = { "buff", "debuff", "proc", "cooldown", "item" }
A.UNITS = { "player", "target" }
A.DISPLAYS = { "icon", "bar" }
A.SHOWS = { "active", "always", "missing" }
local AURA = { buff = true, debuff = true, proc = true }
local ICON, BAR_W, BAR_H = 36, 150, 16

-- what only the game can answer; the evidence file lists them for the in-game checks
A.QUESTIONS = {
    "Does C_UnitAuras.GetUnitAuraBySpellID(unit, id) exist on 16001, and is it plain out of combat for the target?",
    "Does Secrets.HasAura (CustomAuraContainerTemplate, spell-id filter) answer for unit 'target' with a HARMFUL filter, and can it filter to the player's own debuffs (PLAYER)?",
    "Is the spell id (arg 3 or the cast GUID's 6th dash field) of UNIT_SPELLCAST_SUCCEEDED for 'player' readable in combat?",
    "Does Cooldown:SetCooldownFromDurationObject accept C_Spell.GetSpellCooldownDuration(id) in combat, and what does it return for a spell with charges?",
    "Is C_Item.GetItemCooldown secret in combat, and does BAG_UPDATE_COOLDOWN still fire there?",
    "Can an aura duration object for a target debuff be had without reading the aura (CC duration display)?",
}

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 7) end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function num(v) return type(v) == "number" and not secret(v) and v == v and v or nil end
local function now() return tonumber((pc(_G.GetTime))) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function char() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function has(list, v) for _, x in ipairs(list) do if x == v then return true end end return false end

---------------------------------------------------------------- the saved list
function A.Cfg()
    local c = char()
    if type(c.triggers) ~= "table" then c.triggers = {} end
    local d = c.triggers
    if d.on == nil then d.on = true end
    if type(d.list) ~= "table" then d.list = {} end
    return d
end
function A.List() return A.Cfg().list end

-- spec = { kind, id, unit?, display?, show?, name? } -> index | nil, why
function A.Add(spec)
    if type(spec) ~= "table" then return nil, "no spec" end
    local kind, id = spec.kind, num(spec.id)
    if not has(A.KINDS, kind) then return nil, "bad kind" end
    if not id or id < 1 or id ~= math.floor(id) then return nil, "bad id" end
    local unit = spec.unit or "player"
    if not has(A.UNITS, unit) then return nil, "bad unit" end
    if unit == "target" and not (kind == "buff" or kind == "debuff") then return nil, "player only" end
    local display, show = spec.display or "icon", spec.show or ((AURA[kind]) and "active" or "always")
    if not has(A.DISPLAYS, display) then return nil, "bad display" end
    if not has(A.SHOWS, show) then return nil, "bad show" end
    local list = A.List()
    if #list >= A.MAX then return nil, "full" end
    for _, t in ipairs(list) do if t.kind == kind and t.id == id and t.unit == unit then return nil, "duplicate" end end
    list[#list + 1] = { kind = kind, id = id, unit = unit, display = display, show = show,
        name = type(spec.name) == "string" and spec.name:sub(1, 40) or nil }
    if A.ready then pcall(A.Apply) end
    return #list
end
function A.Remove(i)
    local list = A.List()
    if not list[i] then return false end
    table.remove(list, i)
    if A.ready then pcall(A.Apply) end
    return true
end

-- F082's proc watch list (ClassHud.Procs, TorporSimCharDB.procs) moves in once: each watched buff becomes a "proc" trigger
function A.ImportProcs()
    local d = A.Cfg()
    if d.procsMoved then return 0 end
    d.procsMoved = true
    local n = 0
    for _, w in ipairs(type(char().procs) == "table" and char().procs or {}) do
        if type(w) == "table" and num(w.id) and A.Add({ kind = "proc", id = w.id, name = type(w.name) == "string" and w.name or nil }) then n = n + 1 end
    end
    return n
end

---------------------------------------------------------------- reading one trigger
local rt = setmetatable({}, { __mode = "k" }) -- per trigger, session only: last answer, ready time
local function R(tr) local s = rt[tr]; if not s then s = {}; rt[tr] = s end return s end

local function fromLast(tr, s, src, t)
    local l = s.last or {}
    local up = l.up and (l.expires == nil or t < l.expires) and true or false
    return { up = up, left = (up and l.expires) and (l.expires - t) or nil, stacks = up and l.stacks or nil, dur = l.dur, src = src }
end

local function auraRead(tr, t)
    local s = R(tr)
    local unit, id = tr.unit, tr.id
    local ex = _G.UnitExists and pc(_G.UnitExists, unit)
    if _G.UnitExists and ex == false then s.last = { up = false }; return { up = false, src = "plain" } end
    -- out of combat the sensor can still be built: ask it once per trigger so it exists when combat starts
    if not s.primed and not inCombat() and ns.Secrets and ns.Secrets.HasAura then
        s.primed = true
        pcall(ns.Secrets.HasAura, unit, "trg" .. id, { id }, tr.kind == "debuff")
    end
    local plain, a = false, nil
    local C = _G.C_Secrets
    local sec = C and pc(C.ShouldAurasBeSecret) and true or false
    local UA = _G.C_UnitAuras
    if not sec and UA then
        local fn
        if unit == "player" then fn = UA.GetPlayerAuraBySpellID else fn = UA.GetUnitAuraBySpellID end
        if type(fn) == "function" then
            local ok, r
            if unit == "player" then ok, r = pcall(fn, id) else ok, r = pcall(fn, unit, id) end
            if ok and not secret(r) then plain, a = true, r end
        end
    end
    if plain then
        if type(a) == "table" then
            local exp, dur = num(a.expirationTime), num(a.duration)
            if exp == 0 then exp = nil end
            s.last = { up = true, expires = exp, dur = dur and dur > 0 and dur or nil, stacks = num(a.applications) }
        else s.last = { up = false } end
        local r = fromLast(tr, s, "plain", t)
        return r
    end
    local hit = ns.Secrets and ns.Secrets.HasAura and ns.Secrets.HasAura(unit, "trg" .. id, { id }, tr.kind == "debuff")
    if hit == true then
        local l = s.last or {}
        s.last = { up = true, expires = (l.expires and t < l.expires) and l.expires or nil, dur = l.dur, stacks = l.stacks }
        local r = fromLast(tr, s, "sensor", t)
        return r
    elseif hit == false then
        s.last = { up = false }
        return { up = false, src = "sensor" }
    end
    return fromLast(tr, s, "last", t)
end

-- a cooldown reading: start, duration (plain numbers) or nil when secret / missing
local function cdRead(tr)
    if tr.kind == "item" then
        local f = _G.C_Item and _G.C_Item.GetItemCooldown or _G.GetItemCooldown
        local st, d = pc(f, tr.id)
        if type(st) == "table" then st, d = st.startTime, st.duration end
        if num(st) and num(d) then return st, d end
        return nil
    end
    local C = _G.C_Spell
    local c = C and pc(C.GetSpellCooldown, tr.id)
    if type(c) == "table" and num(c.startTime) and num(c.duration) then return c.startTime, c.duration end
    return nil
end
local function cdState(tr, t)
    local s = R(tr)
    local st, d = cdRead(tr)
    local src
    if st then
        s.unknown = false
        if st > 0 and d > A.GCD then
            tr.base = d
            s.readyAt, s.dur = st + d, d
        elseif d > 0 and d <= A.GCD and s.readyAt and s.readyAt > t and s.fromCast then
            -- a GCD answer while we still know a longer cooldown from the cast: keep ours
        else s.readyAt, s.dur = nil, nil end
        src = "plain"
    else src = s.fromCast and "cast" or "last" end
    local up = (s.readyAt and t < s.readyAt) or s.unknown or false
    local r = { up = up and true or false, left = (s.readyAt and t < s.readyAt) and (s.readyAt - t) or nil, dur = s.dur or tr.base, src = src }
    if tr.kind == "item" then
        local c = _G.C_Item and pc(_G.C_Item.GetItemCount, tr.id)
        r.count = num(c)
    end
    return r
end

-- -> { up, left, stacks, count, dur, src = "plain" | "sensor" | "last" | "cast" }
function A.Eval(tr, t)
    t = t or now()
    if AURA[tr.kind] then return auraRead(tr, t) end
    return cdState(tr, t)
end

function A.Visible(tr, st)
    local show = tr.show or "active"
    if show == "always" then return true end
    if show == "missing" then return not st.up end
    return st.up and true or false
end

-- our own cast of a tracked spell: start its timer from the base length seen out of combat
local function castId(spell, guid)
    if num(spell) then return spell end
    if type(guid) == "string" and not secret(guid) then return tonumber(guid:match("^[^-]*%-[^-]*%-[^-]*%-[^-]*%-[^-]*%-(%d+)")) end
end
function A.OnCast(spell, guid)
    local id = castId(spell, guid)
    if not id then return end
    local t = now()
    for _, tr in ipairs(A.List()) do
        if tr.kind == "cooldown" and tr.id == id then
            local s = R(tr)
            s.fromCast = true
            if tr.base then s.readyAt, s.dur, s.unknown = t + tr.base, tr.base, false
            else s.readyAt, s.unknown = nil, true end
        end
    end
end

---------------------------------------------------------------- drawing
local frames = {}
local function icon(tr)
    local I, C = _G.C_Item, _G.C_Spell
    if tr.kind == "item" then return I and pc(I.GetItemIconByID, tr.id) or 134400 end
    return C and pc(C.GetSpellTexture, tr.id) or 134400
end
function A.Frame(i) return frames[i] end
local function build(i)
    local CF = _G.CreateFrame
    if not CF then return nil end
    local f = CF("Frame", "TorporSimAura" .. i, _G.UIParent)
    f:SetSize(ICON, ICON)
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -150 - (i - 1) * (ICON + 4))
    f:SetFrameStrata("MEDIUM")
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetAllPoints()
    f.cd = CF("Cooldown", nil, f); f.cd:SetAllPoints()
    f.count = f:CreateFontString(nil, "OVERLAY", "NumberFontNormal"); f.count:SetPoint("BOTTOMRIGHT", -2, 2)
    f.bar = CF("StatusBar", nil, f)
    f.bar:SetPoint("LEFT", f, "RIGHT", 4, 0); f.bar:SetSize(BAR_W, BAR_H)
    f.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8"); f.bar:SetMinMaxValues(0, 1); f.bar:SetValue(1)
    f.text = f.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.text:SetPoint("CENTER")
    f:EnableMouse(false)
    f:Hide()
    frames[i] = f
    return f
end
local function place(f, tr, i)
    if tr.x and tr.y then f:ClearAllPoints(); f:SetPoint("CENTER", _G.UIParent, "CENTER", tr.x, tr.y) end
end
local function drawOne(i, tr)
    local f = frames[i] or build(i)
    if not f then return false end
    f.tr = tr
    place(f, tr, i)
    local t = now()
    local s = A.Eval(tr, t)
    if not A.Visible(tr, s) then f:Hide(); return false end
    f.icon:SetTexture(icon(tr))
    local bar = tr.display == "bar"
    if bar then f.bar:Show(); f.text:Show() else f.bar:Hide(); f.text:Hide() end
    local n = s.stacks or s.count
    f.count:SetText((n and n > 1) and string.format("%.0f", n) or "")
    local cd = f.cd
    if cd and cd.SetCooldown then
        local sink = (tr.kind == "cooldown") and s.src ~= "plain" and inCombat() and _G.C_Spell and pc(_G.C_Spell.GetSpellCooldownDuration, tr.id)
        if sink and cd.SetCooldownFromDurationObject then pcall(cd.SetCooldownFromDurationObject, cd, sink)
        elseif s.left and s.dur then pcall(cd.SetCooldown, cd, t + s.left - s.dur, s.dur)
        elseif cd.Clear then pcall(cd.Clear, cd) end
    end
    if bar then
        local hi = s.dur or 1
        f.bar:SetMinMaxValues(0, hi)
        f.bar:SetValue(s.left or hi)
        f.text:SetText(s.left and string.format("%.0f", s.left) or "")
        if tr.kind == "cooldown" and not s.left and f.bar.SetTimerDuration and _G.C_Spell and inCombat() then
            local d = pc(_G.C_Spell.GetSpellCooldownDuration, tr.id)
            if d then pcall(f.bar.SetTimerDuration, f.bar, d) end
        end
    end
    f:SetAlpha((tr.kind == "cooldown" or tr.kind == "item") and not s.up and 0.6 or 1)
    f:Show()
    return s.left ~= nil
end
local armed
function A.Refresh()
    local d = A.Cfg()
    local timed = false
    for i, tr in ipairs(d.list) do
        if d.on and drawOne(i, tr) then timed = true end
    end
    for i = #d.list + 1, #frames do frames[i]:Hide() end
    if not d.on then for _, f in ipairs(frames) do f:Hide() end end
    -- a 4 Hz repaint only while some shown trigger has a time to count down
    if timed and not armed and _G.C_Timer and _G.C_Timer.After then
        armed = true
        _G.C_Timer.After(0.25, function() armed = false; pcall(A.Refresh) end)
    end
end

---------------------------------------------------------------- events
local EVENTS = { "PLAYER_ENTERING_WORLD", "PLAYER_TARGET_CHANGED", "SPELL_UPDATE_COOLDOWN", "BAG_UPDATE_COOLDOWN", "BAG_UPDATE_DELAYED",
    "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED" }
local UEVENTS = { "UNIT_AURA", "UNIT_SPELLCAST_SUCCEEDED" }
local dirty
function A.OnEvent(e, unit, guid, spell)
    if e == "UNIT_SPELLCAST_SUCCEEDED" then A.OnCast(spell, guid) end
    if e == "PLAYER_REGEN_ENABLED" or e == "PLAYER_ENTERING_WORLD" then for _, tr in ipairs(A.List()) do R(tr).primed = nil end end
    -- bursts (UNIT_AURA, cooldown updates) repaint once, 0.1 s later
    if dirty then return end
    dirty = true
    local C = _G.C_Timer
    if C and C.After then C.After(0.1, function() dirty = false; pcall(A.Refresh) end)
    else dirty = false; A.Refresh() end
end
function A.Apply()
    local d = A.Cfg()
    local on = d.on and #d.list > 0
    if not on and not A.events then A.Refresh(); return end
    local f = A.events or _G.CreateFrame("Frame")
    A.events = f
    f:SetScript("OnEvent", function(_, e, ...) pcall(A.OnEvent, e, ...) end)
    for _, e in ipairs(EVENTS) do if on then f:RegisterEvent(e) else f:UnregisterEvent(e) end end
    for _, e in ipairs(UEVENTS) do
        if on and f.RegisterUnitEvent then
            if e == "UNIT_AURA" then pcall(f.RegisterUnitEvent, f, e, "player", "target") else pcall(f.RegisterUnitEvent, f, e, "player") end
        else f:UnregisterEvent(e) end
    end
    A.Refresh()
end

---------------------------------------------------------------- Settings: the trigger editor
A.editor = {}
local function cycle(list, v) for i, x in ipairs(list) do if x == v then return list[i % #list + 1] end end return list[1] end
function A.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local e = A.editor
    local cb = CF("CheckButton", "TorporSimOptTriggersOn", f, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local tx = cb.Text or _G.TorporSimOptTriggersOnText
    if tx then tx:SetText("Aura and cooldown triggers: icons or bars for your buffs, debuffs, procs, cooldowns and items") end
    cb:SetChecked(A.Cfg().on and true or false)
    cb:SetScript("OnClick", function(self) A.Cfg().on = self:GetChecked() and true or false; pcall(A.Apply) end)
    -- the editor row: spell or item id, then kind, unit, display and show cycle buttons, then Add
    local sy = y - 28
    e.state = { kind = "buff", unit = "player", display = "icon", show = "active" }
    e.id = CF("EditBox", "TorporSimOptTriggerId", f, "InputBoxTemplate")
    e.id:SetSize(70, 20); e.id:SetPoint("TOPLEFT", 24, sy); e.id:SetAutoFocus(false); e.id:SetNumeric(false)
    local function btn(key, list, x)
        local b = CF("Button", "TorporSimOptTrigger" .. key, f, "UIPanelButtonTemplate")
        b:SetSize(76, 22); b:SetPoint("TOPLEFT", x, sy + 1)
        b:SetText(e.state[key])
        b:SetScript("OnClick", function(self)
            e.state[key] = cycle(list, e.state[key]); self:SetText(e.state[key])
            if key == "kind" and e.state.kind ~= "buff" and e.state.kind ~= "debuff" then e.state.unit = "player"; e.unitBtn:SetText("player") end
        end)
        e[key] = b
        return b
    end
    btn("kind", A.KINDS, 100); e.unitBtn = btn("unit", A.UNITS, 180); e.unit = e.unitBtn
    btn("display", A.DISPLAYS, 260); btn("show", A.SHOWS, 340)
    e.unit:SetScript("OnClick", function(self)
        if e.state.kind == "buff" or e.state.kind == "debuff" then e.state.unit = cycle(A.UNITS, e.state.unit) end
        self:SetText(e.state.unit)
    end)
    e.add = CF("Button", "TorporSimOptTriggerAdd", f, "UIPanelButtonTemplate")
    e.add:SetSize(60, 22); e.add:SetPoint("TOPLEFT", 420, sy + 1); e.add:SetText("Add")
    e.msg = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    e.msg:SetPoint("TOPLEFT", 24, sy - 24)
    e.rows = {}
    local function relist()
        for _, r in ipairs(e.rows) do r.fs:Hide(); r.rm:Hide() end
        for i, tr in ipairs(A.List()) do
            local r = e.rows[i]
            if not r then
                r = { fs = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"), rm = CF("Button", nil, f, "UIPanelButtonTemplate") }
                r.fs:SetPoint("TOPLEFT", 24, sy - 44 - (i - 1) * 20)
                r.rm:SetSize(60, 18); r.rm:SetPoint("TOPLEFT", 420, sy - 42 - (i - 1) * 20); r.rm:SetText("Remove")
                e.rows[i] = r
            end
            r.fs:SetText(string.format("%s %.0f (%s, %s, %s)", tr.name or tr.kind, tr.id, tr.unit, tr.display, tr.show))
            r.rm:SetScript("OnClick", function() A.Remove(i); relist() end)
            r.fs:Show(); r.rm:Show()
        end
    end
    e.add:SetScript("OnClick", function()
        if inCombat() then e.msg:SetText("Not in combat."); return end
        local id = tonumber(e.id:GetText() or "")
        local ok, why = A.Add({ kind = e.state.kind, id = id, unit = e.state.unit, display = e.state.display, show = e.state.show })
        e.msg:SetText(ok and "Added." or ("Not added: " .. tostring(why)))
        if ok then e.id:SetText("") end
        relist()
    end)
    relist()
    return 28 + 48 + math.min(#A.List(), 8) * 20 + 12
end

---------------------------------------------------------------- John tools (F300)
function A.RegisterTools()
    local TL = ns.Tools
    if not TL or A.toolsDone then return end
    A.toolsDone = true
    TL.Register("triggers.list", { kind = "read", desc = "The aura and cooldown triggers you set up: kind, spell or item id, unit, display",
        returns = "{ { kind, id, unit, display, show } }",
        run = function()
            local out = {}
            for i, tr in ipairs(A.List()) do out[i] = { kind = tr.kind, id = tr.id, unit = tr.unit, display = tr.display, show = tr.show } end
            return out
        end })
    TL.Register("triggers.state", { kind = "read", desc = "Each trigger now: up (aura present or cooldown running), seconds left when known, stacks or item count, where the answer came from",
        returns = "{ { kind, id, up, left, stacks, src } }",
        run = function()
            local out = {}
            for i, tr in ipairs(A.List()) do
                local s = A.Eval(tr)
                out[i] = { kind = tr.kind, id = tr.id, up = s.up, left = s.left and math.floor(s.left) or nil, stacks = s.stacks or s.count, src = s.src }
            end
            return out
        end })
    TL.Register("triggers.add", { kind = "action", desc = "Add a trigger: an icon or bar for your buff, a debuff on the target, a proc, a spell cooldown or an item",
        args = { kind = { type = "enum", values = A.KINDS, req = true }, id = { type = "id", req = true },
            unit = { type = "enum", values = A.UNITS }, display = { type = "enum", values = A.DISPLAYS }, show = { type = "enum", values = A.SHOWS } },
        returns = "{ ok, index | why }",
        run = function(a)
            local i, why = A.Add(a)
            if i then return { ok = true, index = i } end
            return { ok = false, why = why }
        end })
    TL.Register("triggers.remove", { kind = "action", desc = "Remove a trigger by its number in triggers.list",
        args = { index = { type = "number", req = true, min = 1, max = A.MAX } }, returns = "{ removed }",
        run = function(a) return { removed = A.Remove(math.floor(a.index)) } end })
    TL.Register("triggers.set_on", { kind = "action", desc = "Turn all triggers on or off",
        args = { on = { type = "boolean", req = true } }, returns = "{ on }",
        run = function(a) A.Cfg().on = a.on; pcall(A.Apply); return { on = a.on } end })
end

if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function()
            pcall(A.ImportProcs); pcall(A.RegisterTools)
            A.ready = true
            pcall(A.Apply)
        end)
    end
end

return A
