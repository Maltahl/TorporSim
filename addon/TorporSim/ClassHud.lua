-- TorporSim: class HUD (4.20, F082; specs naowh-swing-timer.md, naowh-combat-hud.md, PATTERNS.md 3 and 10).
--   Swing  : main/off/ranged/target swing bars from the server's own PLAYER_SWING (no combat log), parry haste, end window,
--            Auto Shot window, queued-attack colour, paladin seal count. Pure math first; the bars are a thin layer below.
--   Pips   : combo points, shaman totems, weapon imbues. Druid: form and the mana bar a cat/bear hides.
--   Procs  : a short watch list of own buffs; aura reads stop while C_Secrets says auras are secret, the last answer stands.
-- No OnUpdate while idle, no combat log, no Blizzard frame is hidden or replaced. Secret values are never compared or formatted.
-- Settings live in TorporSimCharDB.swing / .hudPips / .procs (per character). John reads them through hud.* tools.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.ClassHud = H

local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, 9) end end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function num(v) if type(v) == "number" and not secret(v) and v == v then return v end end
local function now() return tonumber((pc(_G.GetTime))) or 0 end
local function char() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
local function class() local _, c = pc(_G.UnitClass, "player"); return type(c) == "string" and c or nil end
local function sub(key, defaults)
    local c = char()
    if type(c[key]) ~= "table" then c[key] = {} end
    for k, v in pairs(defaults) do if c[key][k] == nil then c[key][k] = v end end
    return c[key]
end

---------------------------------------------------------------- swing timer (naowh-swing-timer.md)
local S = { GRACE = 0.1, SHOT_WINDOW = 0.5, SEAL_SEC = 30 }
H.Swing = S
S.TYPE = { mh = 0, oh = 1, ranged = 2 } -- Enum.PlayerSwingType
local KEYS = { [0] = "mh", [1] = "oh", [2] = "ranged" }
-- the classic next-swing attacks (wago SpellName 1.60.1.71309: names, every rank shares them)
S.QUEUE = { WARRIOR = { "Heroic Strike", "Cleave" }, DRUID = { "Maul" }, HUNTER = { "Raptor Strike" } }
S.SEALS = { ["Seal of Righteousness"] = true, ["Seal of the Crusader"] = true, ["Seal of Command"] = true, ["Seal of Justice"] = true,
    ["Seal of Light"] = true, ["Seal of Wisdom"] = true, ["Seal of Fury"] = true, ["Seal of Martyrdom"] = true } -- Fury/Martyrdom: check in game
S.PHYSICAL = { HIT = true, BLOCK = true, PARRY = true, DODGE = true, MISS = true, ABSORB = true, DEFLECT = true, EVADE = true, IMMUNE = true }
local bars, lastSpeed, seal = {}, {}, nil

function S.Cfg()
    local c = sub("swing", { on = false, hideIdle = true, rangeDim = true, endWindow = false, endWindowSec = 0.4, shotBand = true,
        castTick = false, queueColour = true, seals = true, addLatency = true })
    if type(c.bars) ~= "table" then c.bars = { mh = true, oh = true, ranged = true, target = false } end
    return c
end
-- the client must have all three (spec s2 "feature switch"); otherwise the settings row says so
function S.Supported()
    return type(_G.C_SwingTimer) == "table" and type(_G.Enum) == "table" and type(_G.Enum.PlayerSwingType) == "table"
        and type(_G.C_DurationUtil) == "table"
end
local function bkey(ty) if type(ty) == "string" then return ty end return KEYS[ty] end -- bar name ("mh", "target") or Enum type
function S.Bar(ty) return bars[bkey(ty)] end
function S.Reset() bars, lastSpeed, seal = {}, {}, nil end

-- a swing starts: the server's length already holds haste, parry haste and resets. The range flag is only ever turned ON.
function S.OnSwing(dur, ty, t)
    if not S.Supported() then return nil end
    local k = KEYS[ty]
    dur = num(dur)
    if not k or not dur or dur <= 0 then return nil end
    t = t or now()
    bars[k] = { dur = dur, start = t }
    pc(_G.C_SwingTimer.EnableRangeCheck, ty, true)
    if ty <= 1 and not lastSpeed[ty] then lastSpeed[ty] = dur end -- a swing proves the weapon exists
    return true
end
function S.Remaining(ty, t)
    local b = bars[bkey(ty)]
    if not b then return 0 end
    local r = b.start + b.dur - (t or now())
    return r > 0 and r or 0
end
-- a bar waits GRACE past the predicted end before it goes idle (no flicker between swings)
function S.Active(ty, t)
    local b = bars[bkey(ty)]
    return b ~= nil and (t or now()) < b.start + b.dur + S.GRACE
end
-- attack speed: keep the last readable one (SecretWhenUnitStatsRestricted)
function S.Speed(hand)
    local mh, oh = pc(_G.UnitAttackSpeed, "player")
    if num(mh) and mh > 0 then lastSpeed[0] = mh end
    if num(oh) and oh > 0 then lastSpeed[1] = oh end
    return lastSpeed[hand]
end
-- tenths, always rounded up: 0.0 never shows just before the swing
function S.Countdown(r)
    r = num(r) or 0
    if r <= 0 then return "0.0" end
    return string.format("%.1f", math.ceil(r * 10 - 1e-9) / 10)
end
-- parry haste on the target (classic rule, check in game): over 60 % left -> minus 40 % of the swing; 20..60 % -> 20 %; under -> same
function S.ParryHaste(remaining, total)
    if not (num(remaining) and num(total)) or total <= 0 then return remaining end
    local f = remaining / total
    if f > 0.6 then return remaining - 0.4 * total end
    if f >= 0.2 then return 0.2 * total end
    return remaining
end
-- the band at the landing end of a melee bar, as fractions of its width
function S.EndWindow(dur, win, filling)
    local w = (num(dur) and dur > 0 and num(win)) and math.min(1, win / dur) or 0
    if filling then return 1 - w, 1 end
    return 0, w
end
local function latency() local _, _, home, world = pc(_G.GetNetStats); return (num(world) or num(home) or 0) / 1000 end
-- Auto Shot window: the last 0.5 s of the ranged cycle; green standing, red moving
function S.ShotWindow(moving)
    if not S.Active(2) then return nil end
    local r = S.Remaining(2)
    local lat = S.Cfg().addLatency and latency() or 0
    if r > S.SHOT_WINDOW + lat then return nil end
    return moving and "red" or "green"
end
function S.NeedsQueueEvent() return S.QUEUE[class() or ""] ~= nil end
-- the target's swing at you: restart on a physical hit taken; the length is its attack speed
function S.TargetSwing(dur, action, t)
    if type(action) ~= "string" or secret(action) or not S.PHYSICAL[action:upper()] then return nil end
    dur = num(dur)
    if not dur or dur <= 0 then return nil end
    bars.target = { dur = dur, start = t or now() }
    return true
end
-- paladin seal: the last seal cast. Judgement leaves it in place (Forever), so only seal names count. A secret name changes nothing.
function S.OnCast(name, t)
    if type(name) ~= "string" or secret(name) or not S.SEALS[name] then return nil end
    seal = { name = name, at = t or now() }
    return true
end
function S.Seal() return seal end
function S.SealLeft(t)
    if not seal then return 0 end
    local r = seal.at + S.SEAL_SEC - (t or now())
    return r > 0 and r or 0
end
-- is a queued attack (Heroic Strike, Maul, ...) current? false when the class has none
function S.Queued()
    local list, C = S.QUEUE[class() or ""], _G.C_Spell
    if not list or not C then return false end
    for _, n in ipairs(list) do if pc(C.IsCurrentSpell, n) then return true end end
    return false
end

---------------------------------------------------------------- pips (combo, totems, imbues) and druid
local P = { COMBO_MAX = 5, TOTEM_SLOTS = 4 }
H.Pips = P
local lastCombo = 0
function P.Combo()
    local v = pc(_G.GetComboPoints, "player", "target")
    if num(v) then lastCombo = v end
    return { have = lastCombo, max = P.COMBO_MAX }
end
-- shaman totems: slot 1..4 = fire, earth, water, air (the client's own slot order)
function P.Totems(t)
    t = t or now()
    local out = {}
    for slot = 1, P.TOTEM_SLOTS do
        local have, name, start, dur, icon = pc(_G.GetTotemInfo, slot)
        local left = (have == true and num(start) and num(dur)) and math.max(0, start + dur - t) or 0
        out[slot] = { slot = slot, up = have == true and left > 0, name = (type(name) == "string" and not secret(name)) and name or "",
            left = left, icon = icon }
    end
    return out
end
-- weapon imbues: GetWeaponEnchantInfo gives milliseconds left
function P.Imbues()
    local hm, me, _, _, ho, oe = pc(_G.GetWeaponEnchantInfo)
    local function one(has, ms) local s = num(ms); return { up = has == true and s ~= nil and s > 0, left = s and s / 1000 or 0 } end
    return { mh = one(hm, me), oh = one(ho, oe) }
end
function P.Fmt(n) return string.format("%.0f", num(n) or 0) end -- never %d: it overflows past 2^31
function P.ImbueText(s)
    s = num(s) or 0
    if s >= 60 then return string.format("%.0f", math.floor(s / 60)) .. "m" end
    return string.format("%.0f", math.ceil(s)) .. "s"
end

local D = { IDS = { [1] = "cat", [2] = "tree", [3] = "travel", [4] = "aquatic", [5] = "bear", [8] = "bear", [31] = "moonkin" } }
H.Druid = D
local lastMana = { cur = 0, max = 0, pct = 0 }
function D.Form()
    local id = pc(_G.GetShapeshiftFormID)
    if not num(id) then return "caster" end
    return D.IDS[id] or "other"
end
-- the mana a cat/bear form hides; keep the last readable pair (power is secret in restricted fights)
function D.Mana()
    local cur, max = pc(_G.UnitPower, "player", 0), pc(_G.UnitPowerMax, "player", 0)
    if num(cur) and num(max) and max > 0 then lastMana = { cur = cur, max = max, pct = math.floor(cur * 100 / max + 0.5) } end
    return lastMana
end
function D.ShowManaBar() return class() == "DRUID" and D.Form() ~= "caster" end

---------------------------------------------------------------- aura proc tracker
local R = { MAX = 16 }
H.Procs = R
local watch, wstate, loaded = {}, {}, nil
-- the list is saved per character (TorporSimCharDB.procs = { { id, name } }) and loaded on first use
local function store() local c = char(); if type(c.procs) ~= "table" then c.procs = {} end return c.procs end
local function load()
    if loaded == char() then return end
    loaded, watch, wstate = char(), {}, {}
    for _, w in ipairs(store()) do
        if type(w) == "table" and num(w.id) and not wstate[w.id] and #watch < R.MAX then
            watch[#watch + 1] = { id = w.id, name = type(w.name) == "string" and w.name or "" }
            wstate[w.id] = { up = false }
        end
    end
end
local function save()
    local t = store()
    for i = #t, 1, -1 do t[i] = nil end
    for i, w in ipairs(watch) do t[i] = { id = w.id, name = w.name } end
    if H.ready then pcall(H.Apply) end -- registers or drops UNIT_AURA; not before the first Apply (PLAYER_LOGIN)
end
function R.Watch(id, name)
    load()
    if not num(id) or wstate[id] then return false end
    if #watch >= R.MAX then return false end
    watch[#watch + 1] = { id = id, name = name }
    wstate[id] = { up = false }
    save()
    return true
end
function R.Unwatch(id)
    load()
    for i = #watch, 1, -1 do if watch[i].id == id then table.remove(watch, i) end end
    wstate[id] = nil
    save()
end
function R.List() load(); return watch end
-- read the watched buffs; while auras are secret nothing changes (the last answer stands)
function R.Refresh()
    load()
    local C = _G.C_Secrets
    if C and pc(C.ShouldAurasBeSecret) then return false end
    local UA = _G.C_UnitAuras
    if not UA then return false end
    for _, w in ipairs(watch) do
        local a = pc(UA.GetPlayerAuraBySpellID, w.id)
        if not secret(a) then
            local s = wstate[w.id]
            if type(a) == "table" then
                s.up, s.expires, s.stacks = true, num(a.expirationTime), num(a.applications)
                if s.expires == 0 then s.expires = nil end
            else
                s.up, s.expires, s.stacks = false, nil, nil
            end
        end
    end
    return true
end
function R.State(id, t)
    load()
    local s = wstate[id]
    if not s then return { up = false } end
    t = t or now()
    local up = s.up and (s.expires == nil or t < s.expires)
    return { up = up and true or false, left = (up and s.expires) and (s.expires - t) or nil, stacks = s.stacks }
end

---------------------------------------------------------------- John tools (F300)
function H.RegisterTools()
    local TL = ns.Tools
    if not TL or H.toolsDone then return end
    H.toolsDone = true
    TL.Register("hud.swing", { kind = "read", desc = "The player's swing timers: seconds left per hand, last readable attack speeds, paladin seal",
        returns = "{ supported, mh, oh, ranged (s left), speedMh, speedOh, seal, sealLeft }",
        run = function()
            local r = { supported = S.Supported(), speedMh = S.Speed(0), speedOh = S.Speed(1) }
            for k, ty in pairs(S.TYPE) do r[k] = tonumber(string.format("%.1f", S.Remaining(ty))) end
            local sl = S.Seal()
            if sl then r.seal, r.sealLeft = sl.name, math.floor(S.SealLeft()) end
            return r
        end })
    TL.Register("hud.pips", { kind = "read", desc = "Combo points, shaman totems up, weapon imbue time left, druid form and mana",
        returns = "{ combo, totems = { name = s left }, imbueMh, imbueOh, form, manaPct }",
        run = function()
            local r = { combo = P.Combo().have, totems = {}, form = D.Form() }
            for _, x in ipairs(P.Totems()) do if x.up then r.totems[x.name] = math.floor(x.left) end end
            local i = P.Imbues()
            r.imbueMh, r.imbueOh = math.floor(i.mh.left), math.floor(i.oh.left)
            if D.ShowManaBar() then r.manaPct = D.Mana().pct end
            return r
        end })
    TL.Register("hud.procs", { kind = "read", desc = "The watched buffs (procs) that are up now and their time left; last answer while auras are secret",
        returns = "{ { name, up, left } }",
        run = function()
            local out = {}
            for i, w in ipairs(R.List()) do
                local s = R.State(w.id)
                out[i] = { name = w.name, up = s.up, left = s.left and math.floor(s.left) or nil }
            end
            return out
        end })
    TL.Register("hud.toggle", { kind = "prepare", desc = "Prepare a button that turns the swing bars or the pip row on or off",
        args = { part = { type = "enum", values = { "swing", "pips" } } }, returns = "{ prepared = label }",
        run = function(a)
            local part = a.part or "swing"
            local c = part == "pips" and H.PipCfg() or S.Cfg()
            local to = not c.on
            return { label = (to and "Turn on: " or "Turn off: ") .. (part == "pips" and "class pips" or "swing bars"),
                click = function() c.on = to; pcall(H.Apply) end }
        end })
end

---------------------------------------------------------------- thin UI
function H.PipCfg() return sub("hudPips", { on = false, combo = true, totems = true, imbues = true, druidMana = true }) end

local BAR_H, BAR_W = 12, 180
local COL = { mh = { 0.9, 0.8, 0.3 }, oh = { 0.9, 0.55, 0.2 }, ranged = { 0.4, 0.8, 0.4 }, target = { 0.85, 0.3, 0.3 }, queue = { 0.9, 0.3, 0.9 } }
local ui = {}
local function mkbar(parent, key, i)
    local b = _G.CreateFrame("StatusBar", nil, parent)
    b:SetSize(BAR_W, BAR_H)
    b:SetPoint("TOPLEFT", 0, -(i - 1) * (BAR_H + 2))
    if b.SetStatusBarTexture then b:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar") end
    local c = COL[key]
    if b.SetStatusBarColor then b:SetStatusBarColor(c[1], c[2], c[3]) end
    b.txt = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    b.txt:SetPoint("RIGHT", -2, 0)
    b.key = key
    return b
end
function H.Frame()
    if ui.frame or not _G.CreateFrame or not _G.UIParent then return ui.frame end
    local f = _G.CreateFrame("Frame", "TorporSimClassHud", _G.UIParent)
    f:SetSize(BAR_W, 4 * (BAR_H + 2))
    f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -160)
    ui.frame, ui.bars = f, {}
    for i, k in ipairs({ "mh", "oh", "ranged", "target" }) do ui.bars[k] = mkbar(f, k, i); ui.bars[k]:Hide() end
    if ns.Arrange and ns.Arrange.Attach then pcall(ns.Arrange.Attach, "classhud", f) end
    return f
end
-- the engine animates the fill when the duration object is accepted; otherwise a 20 Hz tick that sleeps when no bar runs
local function paint()
    local c = S.Cfg()
    local t = now()
    local any, queued = false, c.queueColour and S.Queued()
    for k, b in pairs(ui.bars or {}) do
        local on = c.bars[k] and S.Active(k, t)
        if on then
            any = true
            local rem, bar = S.Remaining(k, t), S.Bar(k)
            b:SetMinMaxValues(0, bar.dur); b:SetValue(rem); b.txt:SetText(S.Countdown(rem)); b:Show()
            local col = (queued and (k == "mh" or k == "oh")) and COL.queue or COL[k]
            if b.SetStatusBarColor then b:SetStatusBarColor(col[1], col[2], col[3]) end
        elseif c.hideIdle or not c.bars[k] then b:Hide() end
    end
    return any
end
-- one repaint chain at a time: events call Kick (no-op while a timer is pending); only the timer callback clears the flag
local function arm()
    if _G.C_Timer and _G.C_Timer.After then
        ui.ticking = true
        _G.C_Timer.After(0.05, function() ui.ticking = false; if paint() then arm() end end)
    end
end
function H.Kick()
    if ui.ticking then return end
    if paint() then arm() end
end
H.Tick = H.Kick
function H.OnEvent(e, ...)
    if e == "PLAYER_SWING" then
        if S.OnSwing(...) then H.Frame(); H.Kick() end
    elseif e == "UNIT_SPELLCAST_SUCCEEDED" then
        local _, _, id = ...
        local name = num(id) and pc(_G.C_Spell and _G.C_Spell.GetSpellName, id)
        if name then S.OnCast(name) end
    elseif e == "PLAYER_TOTEM_UPDATE" or e == "UNIT_INVENTORY_CHANGED" or e == "PLAYER_TARGET_CHANGED" or e == "UNIT_POWER_UPDATE"
        or e == "UPDATE_SHAPESHIFT_FORM" or e == "PLAYER_ENTERING_WORLD" then
        pcall(H.RefreshPips)
    elseif e == "ACTIONBAR_UPDATE_STATE" then
        H.Kick()
    elseif e == "UNIT_ATTACK_SPEED" or e == "WEAPON_SLOT_CHANGED" then
        S.Speed(0)
    elseif e == "UNIT_AURA" or e == "ADDON_RESTRICTION_STATE_CHANGED" or e == "PLAYER_REGEN_ENABLED" then
        R.Refresh()
    end
end
function H.RefreshPips()
    local c = H.PipCfg()
    if not c.on or not _G.CreateFrame then return end
    local f = ui.pips
    if not f then
        f = _G.CreateFrame("Frame", "TorporSimClassPips", _G.UIParent)
        f:SetSize(BAR_W, 20)
        f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, -190)
        f.txt = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        f.txt:SetPoint("LEFT")
        ui.pips = f
        if ns.Arrange and ns.Arrange.Attach then pcall(ns.Arrange.Attach, "classpips", f) end
    end
    local cls, parts = class(), {}
    if c.combo and (cls == "ROGUE" or cls == "DRUID") then parts[#parts + 1] = "CP " .. P.Fmt(P.Combo().have) end
    if c.totems and cls == "SHAMAN" then
        for _, x in ipairs(P.Totems()) do if x.up then parts[#parts + 1] = x.name:gsub(" Totem$", "") .. " " .. P.ImbueText(x.left) end end
    end
    if c.imbues and cls == "SHAMAN" then
        local i = P.Imbues()
        if i.mh.up then parts[#parts + 1] = "MH " .. P.ImbueText(i.mh.left) end
        if i.oh.up then parts[#parts + 1] = "OH " .. P.ImbueText(i.oh.left) end
    end
    if c.druidMana and D.ShowManaBar() then parts[#parts + 1] = "Mana " .. P.Fmt(D.Mana().pct) .. "%" end
    f.txt:SetText(table.concat(parts, "  "))
    f:Show()
    -- time left ticks down once a second, only while the row is on and a totem or imbue is up
    local timed = false
    if cls == "SHAMAN" then
        if c.totems then for _, x in ipairs(P.Totems()) do if x.up then timed = true end end end
        local i = P.Imbues()
        if c.imbues and (i.mh.up or i.oh.up) then timed = true end
    end
    if timed and not ui.pipTick and _G.C_Timer and _G.C_Timer.After then
        ui.pipTick = true
        _G.C_Timer.After(1, function() ui.pipTick = false; if H.PipCfg().on then pcall(H.RefreshPips) end end)
    end
end

local SEV = { "PLAYER_SWING", "UNIT_ATTACK_SPEED", "WEAPON_SLOT_CHANGED" } -- range dimming (PLAYER_SWING_RANGE_UPDATE) not built yet
local PEV = { "PLAYER_TOTEM_UPDATE", "UNIT_INVENTORY_CHANGED", "PLAYER_TARGET_CHANGED", "UPDATE_SHAPESHIFT_FORM", "PLAYER_ENTERING_WORLD" }
-- UNIT_POWER_UPDATE is registered per unit (player) in Apply; combo points are power in this client (probe)
local AEV = { "UNIT_AURA", "ADDON_RESTRICTION_STATE_CHANGED", "PLAYER_REGEN_ENABLED" }
-- events only while a part is on; ACTIONBAR_UPDATE_STATE (fires constantly) only for classes with a queued attack
function H.Apply()
    if not _G.CreateFrame then return end
    H.ready = true
    local f = ui.events or _G.CreateFrame("Frame")
    ui.events = f
    f:SetScript("OnEvent", function(_, e, ...) pcall(H.OnEvent, e, ...) end)
    local swing, pips = S.Cfg().on and S.Supported(), H.PipCfg().on
    local function set(list, on) for _, e in ipairs(list) do if on then pcall(f.RegisterEvent, f, e) else pcall(f.UnregisterEvent, f, e) end end end
    set(SEV, swing)
    set(PEV, pips)
    set(AEV, #R.List() > 0)
    set({ "ACTIONBAR_UPDATE_STATE" }, swing and S.NeedsQueueEvent() and S.Cfg().queueColour)
    if f.RegisterUnitEvent then
        if swing then pcall(f.RegisterUnitEvent, f, "UNIT_SPELLCAST_SUCCEEDED", "player") else pcall(f.UnregisterEvent, f, "UNIT_SPELLCAST_SUCCEEDED") end
        if pips then pcall(f.RegisterUnitEvent, f, "UNIT_POWER_UPDATE", "player") else pcall(f.UnregisterEvent, f, "UNIT_POWER_UPDATE") end
    end
    if swing then H.Frame(); if ui.frame then ui.frame:Show() end elseif ui.frame then ui.frame:Hide() end
    if not pips and ui.pips then ui.pips:Hide() end
    if pips then pcall(H.RefreshPips) end
end

function H.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local rows = { { "on", "Swing bars: main hand, off hand and ranged from the server's swing event", S },
        { "on", "Class pips: combo points, totems, weapon imbues, druid mana in form", { Cfg = H.PipCfg, Apply = H.Apply }, "Pips" } }
    if not S.Supported() then rows[1][2] = "Swing bars: this client lacks the swing event" end
    for i, r in ipairs(rows) do
        local name = "TorporSimOptHud" .. (r[4] or "Swing") .. r[1]
        local cb = CF("CheckButton", name, f, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y - (i - 1) * 26)
        local t = cb.Text or _G[name .. "Text"]
        if t then t:SetText(r[2]) end
        cb:SetChecked(r[3].Cfg()[r[1]] and true or false)
        cb:SetScript("OnClick", function(self) r[3].Cfg()[r[1]] = self:GetChecked() and true or false; pcall(H.Apply) end)
    end
    return #rows * 26 + 8
end

if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        f:SetScript("OnEvent", function() pcall(H.Apply); pcall(H.RegisterTools) end)
    end
end

return H
