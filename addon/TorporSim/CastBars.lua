-- TorporSim: cast bars replacement (F326 + merged F256 focus interrupt bar). Clean-room specs: plater-unit-frames.md s2 (cast bars
-- as sinks), plater-nameplates.md 3b (cast bar), naowh-combat-hud.md s4 "Focus cast bar". Our bars replace PlayerCastingBarFrame,
-- TargetFrameSpellBar and FocusFrameSpellBar; Blizzard's are parked by the swap helper (Swap.Park, F306: alpha 0, mouse off, a
-- hidden parent, events kept), so switching back is a /reload, like the unit frames (F319).
-- Secrets: a cast whose times are plain numbers (always our own) runs on our OnUpdate with a time text and a latency zone (the
-- SENT -> START gap); a secret cast hands UnitCastingDuration / UnitChannelDuration straight to StatusBar:SetTimerDuration and its
-- notInterruptible straight to C_CurveUtil / SetAlphaFromBoolean; name and icon go to SetText / SetTexture. No Lua branch on a secret.
-- Focus (F256): colour by interrupt state (ready / on cooldown / not interruptible wins) and a mark where my kick comes back.
-- Settings > Frames > Cast bars; John tools (F300) at the bottom. TorporSimDB.castbars (account), castbars_on (new installs on).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CB = { bars = {}, built = false }
ns.CastBars = CB

CB.LIST = {
    { unit = "player", w = 240, h = 20, blizz = "PlayerCastingBarFrame", spot = { "CENTER", 0, -250 }, label = "My cast bar" },
    { unit = "target", w = 220, h = 16, blizz = "TargetFrameSpellBar", spot = { "CENTER", 280, -160 }, label = "Target cast bar" },
    { unit = "focus", w = 240, h = 22, blizz = "FocusFrameSpellBar", spot = { "CENTER", 520, -25 }, label = "Focus cast bar (interrupt colours)" },
}
CB.KEYS = { "player", "target", "focus" }
-- interrupts by class, first known wins (Forever cannot tell spec); rank 1 ids, the cooldown is shared by all ranks
CB.KICKS = { WARRIOR = { 6552, 72 }, ROGUE = { 1766 }, MAGE = { 2139 }, SHAMAN = { 8042 }, PRIEST = { 15487 }, DRUID = { 16979 } }
CB.HOLD = 0.6 -- seconds the interrupted look stays
CB.COL = { cast = { 0.94, 0.73, 0.22 }, channel = { 0.30, 0.76, 0.42 }, enemy = { 0.85, 0.55, 0.20 }, ready = { 0.30, 0.76, 0.42 },
    cooldown = { 0.85, 0.40, 0.20 }, shield = { 0.55, 0.55, 0.60 }, interrupted = { 0.85, 0.17, 0.17 }, lat = { 0.85, 0.17, 0.17, 0.55 } }
local DEF = { latency = true, kick = true }

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e, g, h, i, j = pcall(f, ...); if ok then return a, b, c, d, e, g, h, i, j end end
local function now() return (_G.GetTime and _G.GetTime()) or 0 end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end

function CB.Cfg()
    local a = acct()
    if type(a.castbars) ~= "table" then a.castbars = {} end
    local c = a.castbars
    for k, v in pairs(DEF) do if type(c[k]) ~= type(v) then c[k] = v end end
    if type(c.bars) ~= "table" then c.bars = {} end
    for _, k in ipairs(CB.KEYS) do if type(c.bars[k]) ~= "boolean" then c.bars[k] = true end end
    return c
end
function CB.On() return acct().castbars_on == true end
function CB.ReloadPending() return CB.pendingReload == true end

---------------------------------------------------------------- the interrupt (F256)
function CB.Kick()
    local _, cls = pc(_G.UnitClass, "player")
    local B = _G.C_SpellBook
    for _, id in ipairs(CB.KICKS[cls] or {}) do
        if (B and pc(B.IsSpellKnown, id)) or pc(_G.IsPlayerSpell, id) then return id end
    end
end
-- seconds until my kick is back: 0 = ready, nil = no kick known or unreadable (secret)
local function kickLeft()
    local id = CB.Kick()
    local S = _G.C_Spell
    if not (id and S and S.GetSpellCooldownDuration) then return nil end
    local d = pc(S.GetSpellCooldownDuration, id, true)
    if d == nil then return 0 end -- no duration object = not on cooldown
    local r = pc(d.GetRemainingDuration, d)
    if r == nil or secret(r) then return nil end
    return r > 0 and r or 0
end
-- "shield" | "ready" | "cooldown" | "neutral" (no kick, or kick state unreadable); "unknown" when notInterruptible is secret
function CB.State(b) return b and b.state end

---------------------------------------------------------------- bars
local function Th() return ns.Theme end
local function tex(f, layer, c)
    local t = f:CreateTexture(nil, layer or "ARTWORK")
    t:SetTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    if c then t:SetVertexColor(c[1], c[2], c[3], c[4] or 1) end
    return t
end
local EVENTS = { "UNIT_SPELLCAST_START", "UNIT_SPELLCAST_STOP", "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_INTERRUPTED", "UNIT_SPELLCAST_DELAYED",
    "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_CHANNEL_UPDATE", "UNIT_SPELLCAST_INTERRUPTIBLE",
    "UNIT_SPELLCAST_NOT_INTERRUPTIBLE", "UNIT_SPELLCAST_SENT" }

local function make(d)
    local f = _G.CreateFrame("Frame", "TorporSimCB_" .. d.unit, _G.UIParent)
    f.unit, f.def = d.unit, d
    f:SetSize(d.w + d.h + 2, d.h)
    f:SetFrameStrata("MEDIUM")
    f.icon = f:CreateTexture(nil, "ARTWORK"); f.icon:SetSize(d.h, d.h); f.icon:SetPoint("LEFT")
    local b = _G.CreateFrame("StatusBar", nil, f)
    b:SetPoint("TOPLEFT", d.h + 2, 0); b:SetPoint("BOTTOMRIGHT"); b:SetSize(d.w, d.h)
    b:SetStatusBarTexture((Th() and Th().WHITE8) or "Interface\\Buttons\\WHITE8X8")
    b:SetMinMaxValues(0, 1); b:SetValue(0)
    local bg = tex(b, "BACKGROUND", { 0.08, 0.08, 0.10, 0.85 }); bg:SetAllPoints()
    f.bar = b
    f.lat = tex(b, "OVERLAY", CB.COL.lat); f.lat:SetPoint("TOP"); f.lat:SetPoint("BOTTOM"); f.lat:Hide()
    f.tick = tex(b, "OVERLAY", { 1, 1, 1, 0.9 }); f.tick:SetSize(2, d.h + 4); f.tick:Hide()
    f.shield = tex(f, "OVERLAY", { 0.8, 0.8, 0.85, 0.9 }); f.shield:SetSize(3, d.h); f.shield:SetPoint("RIGHT", f.icon, "RIGHT", 2, 0); f.shield:SetAlpha(0)
    f.name = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.name:SetPoint("LEFT", 4, 0); f.name:SetPoint("RIGHT", -36, 0)
    f.name:SetJustifyH("LEFT"); f.name:SetWordWrap(false)
    f.time = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.time:SetPoint("RIGHT", -4, 0); f.time:SetJustifyH("RIGHT")
    for _, e in ipairs(EVENTS) do
        if d.unit == "player" or e ~= "UNIT_SPELLCAST_SENT" then
            if f.RegisterUnitEvent then pcall(f.RegisterUnitEvent, f, e, d.unit) else pcall(f.RegisterEvent, f, e) end
        end
    end
    f:SetScript("OnEvent", function(self, e, u) CB.OnUnitEvent(self, e, u) end)
    f:SetScript("OnUpdate", function(self) CB.Update(self) end)
    f:SetPoint(d.spot[1], _G.UIParent, d.spot[1], d.spot[2], d.spot[3])
    f:Hide()
    return f
end

local function paint(b, c) b:SetStatusBarColor(c[1], c[2], c[3]) end
-- colour: a plain notInterruptible picks in Lua; a secret one goes through the client's curve helper per channel
local function colour(f, base, notInt)
    local CU = _G.C_CurveUtil
    if secret(notInt) then
        f.state = "unknown"
        local s = CB.COL.shield
        if CU and CU.EvaluateColorValueFromBoolean then
            local r = pc(CU.EvaluateColorValueFromBoolean, notInt, s[1], base[1])
            local g = pc(CU.EvaluateColorValueFromBoolean, notInt, s[2], base[2])
            local bl = pc(CU.EvaluateColorValueFromBoolean, notInt, s[3], base[3])
            pcall(f.bar.SetStatusBarColor, f.bar, r, g, bl)
        else paint(f.bar, base) end
        if f.shield.SetAlphaFromBoolean then pcall(f.shield.SetAlphaFromBoolean, f.shield, notInt, 1, 0) end
        return
    end
    if notInt then f.state = "shield"; paint(f.bar, CB.COL.shield); f.shield:SetAlpha(1)
    else paint(f.bar, base); f.shield:SetAlpha(0) end
end

function CB.Start(f, channel)
    local cfg = CB.Cfg()
    if not cfg.bars[f.unit] then f:Hide(); return end
    local u = f.unit
    local name, _, icon, s, e, _, _, notInt
    if channel then name, _, icon, s, e, _, notInt = pc(_G.UnitChannelInfo, u)
    else name, _, icon, s, e, _, _, notInt = pc(_G.UnitCastingInfo, u) end
    if rawequal(name, nil) then return false end
    f.channel, f.held = channel, nil
    f.name:SetText(name); f.name:SetTextColor(1, 1, 1)
    pcall(f.icon.SetTexture, f.icon, icon)
    f.tick:Hide(); f.lat:Hide(); f.time:SetText("")
    f.plain = not secret(s) and not secret(e) and tonumber(s) and tonumber(e) and e > s
    if f.plain then
        f.s, f.e = s / 1000, e / 1000
        f.bar:SetMinMaxValues(0, 1)
    else
        local d = pc(channel and _G.UnitChannelDuration or _G.UnitCastingDuration, u)
        local E = _G.Enum and _G.Enum.StatusBarTimerDirection
        local dir = E and (channel and E.RemainingTime or E.ElapsedTime)
        if d ~= nil and f.bar.SetTimerDuration then pcall(f.bar.SetTimerDuration, f.bar, d, nil, dir) end
    end
    -- base colour, then the focus interrupt state, then not-interruptible wins
    local base = u == "player" and (channel and CB.COL.channel or CB.COL.cast) or CB.COL.enemy
    f.state = "neutral"
    if u == "focus" and cfg.kick then
        local left = kickLeft()
        if left == 0 then f.state, base = "ready", CB.COL.ready
        elseif left then
            f.state, base = "cooldown", CB.COL.cooldown
            if f.plain and not secret(notInt) and not notInt then -- mark where the kick comes back, when it lands inside the cast
                local at = (now() - f.s + left) / (f.e - f.s)
                if at < 1 then f.tick:ClearAllPoints(); f.tick:SetPoint("CENTER", f.bar, "LEFT", f.bar:GetWidth() * at, 0); f.tick:Show() end
            end
        end
    end
    local st = f.state
    local ni = false -- no and/or on notInt: that truth-tests a secret
    if u ~= "player" then ni = notInt end
    colour(f, base, ni)
    if f.state ~= "shield" and f.state ~= "unknown" then f.state = st end
    if u == "player" and f.plain and cfg.latency and CB.sent and now() - CB.sent < 1 then
        local frac = math.min(1, (now() - CB.sent) / (f.e - f.s))
        f.lat:ClearAllPoints(); f.lat:SetPoint("TOP"); f.lat:SetPoint("BOTTOM")
        f.lat:SetPoint(channel and "LEFT" or "RIGHT")
        f.lat:SetWidth(math.max(1, f.bar:GetWidth() * frac)); f.lat:Show()
    end
    CB.sent = u == "player" and nil or CB.sent
    f:Show()
    CB.Update(f)
    return true
end

function CB.Update(f)
    if f.held then if now() >= f.held then f.held = nil; f:Hide() end return end
    if not f.plain then return end
    local t = now()
    local p = (t - f.s) / (f.e - f.s)
    if p >= 1 then f:Hide(); return end
    f.bar:SetValue(f.channel and (1 - p) or p)
    f.time:SetText(string.format("%.1f", f.e - t))
end

local function stop(f) if not f.held then f:Hide() end end
local function interrupted(f)
    if not CB.Cfg().bars[f.unit] then return end -- switched off: stays hidden
    f.held = now() + CB.HOLD
    f.plain = false
    f.tick:Hide(); f.lat:Hide(); f.time:SetText("")
    f.name:SetText("Interrupted"); f.name:SetTextColor(1, 0.8, 0.8)
    paint(f.bar, CB.COL.interrupted); f.bar:SetValue(1)
    f:Show()
end
-- the current cast of a unit that just changed (target / focus swap): rebuild or hide
function CB.Refresh(f)
    if not f then return end
    f.held = nil
    if not (CB.Start(f, false) or CB.Start(f, true)) then f:Hide() end
end

function CB.OnUnitEvent(f, e, u)
    if not secret(u) and u ~= nil and u ~= f.unit then return end -- RegisterUnitEvent filters in the client; this is for older ones
    if e == "UNIT_SPELLCAST_SENT" then CB.sent = now()
    elseif e == "UNIT_SPELLCAST_START" then CB.Start(f, false)
    elseif e == "UNIT_SPELLCAST_CHANNEL_START" then CB.Start(f, true)
    elseif e == "UNIT_SPELLCAST_DELAYED" or e == "UNIT_SPELLCAST_CHANNEL_UPDATE" or e == "UNIT_SPELLCAST_INTERRUPTIBLE"
        or e == "UNIT_SPELLCAST_NOT_INTERRUPTIBLE" then
        if f:IsShown() and not f.held then CB.Start(f, f.channel) end
    elseif e == "UNIT_SPELLCAST_INTERRUPTED" then interrupted(f)
    else stop(f) end -- STOP, FAILED, CHANNEL_STOP
end

---------------------------------------------------------------- build, park Blizzard's, arrange
local function park()
    if combat() then CB.pendingPark = true; return end
    CB.pendingPark = nil
    local W = ns.Swap
    for _, d in ipairs(CB.LIST) do if CB.Cfg().bars[d.unit] and W and W.Park then W.Park(_G[d.blizz]) end end
end
local function arrange()
    local A = ns.Arrange
    if not (A and A.parts and A.Attach) then return end
    for _, d in ipairs(CB.LIST) do
        local k = "cb_" .. d.unit
        if not A.parts[k] then
            A.parts[k] = { key = k, name = d.label, mod = "CastBars", w = d.w + d.h + 2, h = d.h, grow = "CENTER",
                def = { d.spot[1], d.spot[1], d.spot[2], d.spot[3] } }
            A.ORDER[#A.ORDER + 1] = k
        end
        pcall(A.Attach, k, CB.bars[d.unit])
    end
end
function CB.Build()
    if CB.built then park(); return true end
    for _, d in ipairs(CB.LIST) do CB.bars[d.unit] = make(d) end
    CB.built = true
    park()
    arrange()
    return true
end

function CB.SetOn(v)
    acct().castbars_on = v and true or false
    if v then CB.pendingReload = nil; return CB.Build() end
    if CB.built then CB.pendingReload = true; for _, f in pairs(CB.bars) do f:Hide() end end
    if CB.Paint then pcall(CB.Paint) end
    return true
end
function CB.SetBar(k, on)
    local ok = false
    for _, kk in ipairs(CB.KEYS) do if kk == k then ok = true end end
    if not ok then return false end
    CB.Cfg().bars[k] = on and true or false
    if not on and CB.bars[k] then CB.bars[k]:Hide() end
    if on and CB.built then park() end
    return true
end
function CB.SetLatency(on) CB.Cfg().latency = on and true or false; return true end
function CB.SetFocusKick(on) CB.Cfg().kick = on and true or false; return true end
function CB.Reload()
    if combat() then return false end
    local f = (_G.C_UI and _G.C_UI.Reload) or _G.ReloadUI
    if type(f) ~= "function" then return false end
    f()
    return true
end

function CB.OnEvent(e, a1)
    if e == "ADDON_LOADED" and a1 == "TorporSim" then
        local a = acct()
        if a.castbars_on == nil then a.castbars_on = a.lastSeenVersion == nil end -- new install: on; upgrades switch it on in Settings
    elseif e == "PLAYER_LOGIN" then if CB.On() then CB.Build() end
    elseif e == "PLAYER_REGEN_ENABLED" then if CB.pendingPark and CB.On() then park() end; if CB.Paint then pcall(CB.Paint) end
    elseif not (CB.built and CB.On()) then return
    elseif e == "PLAYER_TARGET_CHANGED" then CB.Refresh(CB.bars.target)
    elseif e == "PLAYER_FOCUS_CHANGED" then CB.Refresh(CB.bars.focus) end
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "PLAYER_REGEN_ENABLED", "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a1) CB.OnEvent(e, a1) end)
        CB.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Frames > Cast bars
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptCB_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptCB_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
function CB.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Cast bars")
    local dy = y - 34
    local master = check(parent, "on", 16, dy, "TorporSim cast bars (me, target, focus)", CB.On, function(v) CB.SetOn(v) end,
        "Replaces Blizzard's player, target and focus cast bars. Switching back to Blizzard's needs a reload.")
    local Tm = Th()
    local rb = Tm and Tm.Button and Tm.Button(parent, "Reload now", 100, function() CB.Reload() end)
    if rb then rb:SetPoint("TOPLEFT", 420, dy - 2) end
    function CB.Paint()
        master:SetChecked(CB.On())
        if rb then rb:SetShown(CB.ReloadPending()); if rb.SetEnabled then rb:SetEnabled(not combat()) end end
    end
    CB.Paint()
    dy = dy - 28
    for i, d in ipairs(CB.LIST) do
        check(parent, d.unit, 32, dy - (i - 1) * 26, d.label, function() return CB.Cfg().bars[d.unit] end, function(v) CB.SetBar(d.unit, v) end,
            "Off: our bar stays hidden (Blizzard's comes back after a reload).")
    end
    dy = dy - #CB.LIST * 26
    check(parent, "latency", 32, dy, "Latency zone on my cast bar", function() return CB.Cfg().latency end, CB.SetLatency,
        "A red zone at the end of my cast: the time my key press took to reach the server. Start the next cast when the bar enters it.")
    check(parent, "kick", 300, dy, "Focus: interrupt colours + ready mark", function() return CB.Cfg().kick end, CB.SetFocusKick,
        "Green: my interrupt is ready. Orange: on cooldown, with a white mark where it comes back. Grey: cannot be interrupted.")
    dy = dy - 30
    if Tm and Tm.Button then
        local mb = Tm.Button(parent, "Move cast bars", 150, function()
            local A = ns.Arrange
            if A and A.Enter then A.Enter() end
        end)
        mb:SetPoint("TOPLEFT", 32, dy)
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("castbars.status", { kind = "read", desc = "TorporSim cast bars: on, reload pending, which bars, latency zone, focus interrupt colours, my interrupt",
        returns = "{ on, reload_pending, bars = { player, target, focus }, latency, focus_kick, kick_spell }",
        run = function()
            local c = CB.Cfg()
            return { on = CB.On(), reload_pending = CB.ReloadPending(), bars = { player = c.bars.player, target = c.bars.target, focus = c.bars.focus },
                latency = c.latency, focus_kick = c.kick, kick_spell = CB.Kick() }
        end })
    Tools.Register("castbars.set_on", { kind = "action", desc = "Turn TorporSim cast bars on (now) or off (Blizzard's come back after a reload)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return CB.SetOn(a.on) end })
    Tools.Register("castbars.set_bar", { kind = "action", desc = "Show or hide one of our cast bars",
        args = { bar = { type = "enum", req = true, values = CB.KEYS }, on = { type = "boolean", req = true } }, run = function(a) return CB.SetBar(a.bar, a.on) end })
    Tools.Register("castbars.set_latency", { kind = "action", desc = "Latency zone on my cast bar",
        args = { on = { type = "boolean", req = true } }, run = function(a) return CB.SetLatency(a.on) end })
    Tools.Register("castbars.set_focus_colours", { kind = "action", desc = "Interrupt colours and the ready mark on the focus cast bar",
        args = { on = { type = "boolean", req = true } }, run = function(a) return CB.SetFocusKick(a.on) end })
    Tools.Register("castbars.unlock", { kind = "action", desc = "Open arrange mode to move the cast bars",
        run = function() local A = ns.Arrange; local ok, why = A and A.Enter and A.Enter(); if not ok then error(why or "arrange mode missing", 0) end; return true end })
end

return CB
