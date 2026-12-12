-- TorporSim: cooldown text (F331). Turns the client's own cooldown countdown on (the countdownForCooldowns CVar, saved and given back
-- through QoL.lua's CVar helpers, F264) and styles the numbers: font, size, colour by time left, and a threshold under which short
-- cooldowns (the global cooldown) show no number. Clean-room: torpor-specs naowh-interface-small.md (X15 line) + inventory row F331.
-- Secrets: a cooldown's start/duration can be secret (SecretWhenCooldownsRestricted); the hook never compares one, it leaves that
-- cooldown to the native look. hooksecurefunc on the Cooldown class only; no Blizzard function is replaced.
-- Settings > QoL > Cooldown text; John tools (F300) at the bottom. TorporSimDB.cooldowns (account).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local C = { fonts = {} }
ns.Cooldowns = C

C.CVAR = "countdownForCooldowns"
C.FONTS = { "game", "number" } -- the game's text font, or its number font
C.FILES = { game = "Fonts\\FRIZQT__.TTF", number = "Fonts\\ARIALN.TTF" }
C.TIERS = { { "soon", 5 }, { "mid", 60 } } -- left <= 5 s, <= 60 s, else long
C.COL = { soon = { 1, 0.25, 0.2 }, mid = { 1, 0.82, 0.2 }, long = { 0.95, 0.95, 0.95 } }
C.OFF = "long" -- the one look while colours are off
local DEF = { on = false, font = "game", size = 14, hideBelow = 2, colours = true }

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function now() return (_G.GetTime and _G.GetTime()) or 0 end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function clamp(v, lo, hi) v = tonumber(v); if not v or v ~= v then return nil end return math.max(lo, math.min(hi, v)) end

function C.Cfg()
    local a = acct()
    if type(a.cooldowns) ~= "table" then a.cooldowns = {} end
    local c = a.cooldowns
    for k, v in pairs(DEF) do if type(c[k]) ~= type(v) then c[k] = v end end
    if not C.FILES[c.font] then c.font = DEF.font end
    return c
end
function C.On() return C.Cfg().on == true end

---------------------------------------------------------------- the CVar (through QoL.lua's save-and-give-back)
local function cvarNow() local G = _G.C_CVar; local v = G and G.GetCVar and pc(G.GetCVar, C.CVAR); if v == nil then v = pc(_G.GetCVar, C.CVAR) end return v end
function C.CVarOn() return cvarNow() == "1" end
local function syncCVar()
    local Q = ns.QoL
    if not (Q and Q.ApplyCVar and Q.RestoreCVar) then return end
    if C.On() then Q.ApplyCVar(C.CVAR, "1") else Q.RestoreCVar(C.CVAR) end
end

---------------------------------------------------------------- styling
function C.Tier(left)
    for _, t in ipairs(C.TIERS) do if left <= t[2] then return t[1] end end
    return "long"
end
local function fontFor(tier)
    local cfg = C.Cfg()
    local name = "TorporSimCD_" .. tier
    local fo = _G[name]
    if not fo and type(_G.CreateFont) == "function" then fo = _G.CreateFont(name) end
    if fo then
        local col = C.COL[tier]
        pcall(fo.SetFont, fo, C.FILES[cfg.font], cfg.size, "OUTLINE")
        pcall(fo.SetTextColor, fo, col[1], col[2], col[3], 1)
    end
    return name, fo
end
function C.Repaint() if not C.On() then return end for _, t in ipairs(C.TIERS) do fontFor(t[1]) end; fontFor("long") end

local function style(cd, start, dur)
    local cfg = C.Cfg()
    cd._tsGen = (cd._tsGen or 0) + 1
    local gen = cd._tsGen
    -- only ever hide a number ourselves, and give back only what we hid: a frame another addon hid on purpose stays hidden
    if dur < cfg.hideBelow then
        if cd.SetHideCountdownNumbers then pcall(cd.SetHideCountdownNumbers, cd, true); cd._tsHid = true end
        return
    end
    if cd._tsHid and cd.SetHideCountdownNumbers then pcall(cd.SetHideCountdownNumbers, cd, false); cd._tsHid = nil end
    local left = start + dur - now()
    if left <= 0 then return end
    local tier = cfg.colours and C.Tier(left) or C.OFF
    local name, fo = fontFor(tier)
    if cd.SetCountdownFont then pcall(cd.SetCountdownFont, cd, name) end
    if not cfg.colours then return end
    -- re-style where it crosses into the next colour
    local nxt
    for i = #C.TIERS, 1, -1 do if left > C.TIERS[i][2] then nxt = C.TIERS[i][2]; break end end
    if nxt and _G.C_Timer and _G.C_Timer.After then
        _G.C_Timer.After(left - nxt + 0.05, function()
            if cd._tsGen == gen and C.On() then style(cd, start, dur) end
        end)
    end
end

-- called after every Cooldown:SetCooldown(start, duration)
-- a reused frame that we styled before goes back to the native look when the new cooldown is secret, cleared or unreadable
local function unstyle(cd)
    cd._tsGen = (cd._tsGen or 0) + 1 -- cancels a pending re-style
    if cd._tsHid and cd.SetHideCountdownNumbers then pcall(cd.SetHideCountdownNumbers, cd, false); cd._tsHid = nil end
end
function C.OnSetCooldown(cd, start, dur)
    if not C.On() then return end
    if secret(start) or secret(dur) then return unstyle(cd) end -- native look; no compare on a secret
    if type(start) ~= "number" or type(dur) ~= "number" or start ~= start or dur ~= dur then return unstyle(cd) end
    if dur <= 0 then return unstyle(cd) end
    style(cd, start, dur)
end

function C.SetOn(on)
    C.Cfg().on = on and true or false
    syncCVar()
    C.Repaint()
    return C.On()
end
function C.SetHideBelow(s) local v = clamp(s, 0, 10); if v then C.Cfg().hideBelow = v end return C.Cfg().hideBelow end
function C.SetSize(n) local v = clamp(n, 10, 28); if v then C.Cfg().size = math.floor(v); C.Repaint() end return C.Cfg().size end
function C.SetFont(f) if not C.FILES[f] then return nil end C.Cfg().font = f; C.Repaint(); return f end
function C.SetColours(on) C.Cfg().colours = on and true or false; return C.Cfg().colours end

---------------------------------------------------------------- hook + events
local hooked = false
function C.Hook()
    if hooked or type(_G.CreateFrame) ~= "function" or type(_G.hooksecurefunc) ~= "function" then return end
    local ok, f = pcall(_G.CreateFrame, "Cooldown")
    if not ok or not f then return end
    local mt = getmetatable(f)
    local cls = type(mt) == "table" and mt.__index
    if type(cls) ~= "table" or type(cls.SetCooldown) ~= "function" then return end
    if pcall(_G.hooksecurefunc, cls, "SetCooldown", function(self, s, d) C.OnSetCooldown(self, s, d) end) then hooked = true end
end

local ev = _G.CreateFrame and _G.CreateFrame("Frame")
if ev then
    for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", function(_, e)
        if e == "PLAYER_LOGIN" then C.Hook() end
        if e == "PLAYER_ENTERING_WORLD" and C.On() then syncCVar() end -- the game can reset it at login
        if e == "PLAYER_REGEN_ENABLED" then C.Repaint() end
    end)
end

---------------------------------------------------------------- Settings > QoL > Cooldown text
local function check(parent, key, x, y, label, get, set, tip)
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptCD_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", x, y)
    local t = cb.Text or _G["TorporSimOptCD_" .. key .. "Text"]
    if t then t:SetText(label) end
    cb.tooltipText = tip
    cb:SetChecked(get())
    cb:SetScript("OnShow", function(self) self:SetChecked(get()) end)
    cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
    return cb
end
function C.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Cooldown text")
    local dy = y - 34
    check(parent, "on", 16, dy, "Show cooldown numbers and style them", C.On, C.SetOn,
        "Turns on the game's own cooldown countdown and styles it. Your own value comes back when you clear the box.")
    dy = dy - 28
    check(parent, "colours", 32, dy, "Colour by time left (red under 5 s, gold under a minute)", function() return C.Cfg().colours end, C.SetColours)
    dy = dy - 28
    local Tm = ns.Theme
    if Tm and Tm.Button then
        local fb, sb, hb
        local function paint()
            fb:SetText("Font: " .. C.Cfg().font); sb:SetText("Size: " .. C.Cfg().size)
            hb:SetText(string.format("No number under %.0f s", C.Cfg().hideBelow))
        end
        fb = Tm.Button(parent, "", 110, function() local i = 1; for k, v in ipairs(C.FONTS) do if v == C.Cfg().font then i = k end end; C.SetFont(C.FONTS[i % #C.FONTS + 1]); paint() end)
        sb = Tm.Button(parent, "", 90, function() local n = C.Cfg().size + 2; C.SetSize(n > 28 and 10 or n); paint() end)
        hb = Tm.Button(parent, "", 150, function() local n = C.Cfg().hideBelow + 1; C.SetHideBelow(n > 10 and 0 or n); paint() end)
        fb:SetPoint("TOPLEFT", 32, dy); sb:SetPoint("TOPLEFT", 150, dy); hb:SetPoint("TOPLEFT", 250, dy)
        paint()
        dy = dy - 32
    end
    return y - dy
end

---------------------------------------------------------------- John tools (F300): settings only, never a cast
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("cooldowns.status", { kind = "read", desc = "TorporSim cooldown text: on, the game's countdown CVar, font, size, colours, hide threshold",
        returns = "{ on, cvar, font, size, colours, hide_below }",
        run = function() local c = C.Cfg(); return { on = c.on, cvar = C.CVarOn(), font = c.font, size = c.size, colours = c.colours, hide_below = c.hideBelow } end })
    Tools.Register("cooldowns.set_on", { kind = "action", desc = "Turn the cooldown numbers on (the game's own countdown, styled) or off (your value comes back)",
        args = { on = { type = "boolean", req = true } }, run = function(a) return C.SetOn(a.on) end })
    Tools.Register("cooldowns.set_hide_below", { kind = "action", desc = "Hide the number on cooldowns shorter than this many seconds (0 = hide none, 2 hides the global cooldown)",
        args = { seconds = { type = "number", req = true, min = 0, max = 10 } }, run = function(a) return C.SetHideBelow(a.seconds) end })
    Tools.Register("cooldowns.set_font", { kind = "action", desc = "Font for cooldown numbers",
        args = { font = { type = "enum", req = true, values = C.FONTS } }, run = function(a) return C.SetFont(a.font) end })
    Tools.Register("cooldowns.set_size", { kind = "action", desc = "Size of cooldown numbers (10 to 28)",
        args = { size = { type = "number", req = true, min = 10, max = 28 } }, run = function(a) return C.SetSize(a.size) end })
    Tools.Register("cooldowns.set_colours", { kind = "action", desc = "Colour cooldown numbers by time left",
        args = { on = { type = "boolean", req = true } }, run = function(a) return C.SetColours(a.on) end })
end

return C
