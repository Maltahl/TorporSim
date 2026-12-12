-- TorporSim: Mover.lua (F329). Move and scale Blizzard's own windows (mail, merchant, trainer, character, professions, quest, bank)
-- outside Edit Mode, which keeps the HUD. Shift + drag a window to move it, Ctrl + mouse wheel over it to scale it; the place and scale
-- are remembered and put back every time the window opens. Clean-room: built from PATTERNS.md (2 safe hooking, 8 secure frames) and the
-- inventory row only. Rules: HookScript only (OnShow, OnMouseDown, OnMouseUp, OnMouseWheel), never replace a Blizzard function, never
-- Hide() a Blizzard window (the AH / mail / bank sessions end on OnHide). A protected window is never moved, re-anchored or scaled in
-- combat: the change waits for PLAYER_REGEN_ENABLED. Saved data: at most one small entry per known window (TorporSimDB.mover),
-- cleaned on load. One click resets (Settings, or John's mover.reset). John tools (F300) at the bottom; the HUD stays with Arrange (F216).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local Mv = { attached = {}, orig = {}, pending = {}, pendingReset = {}, moving = {} }
ns.Mover = Mv

-- key, label, candidate global names (the first that exists wins; professions moved names between client builds)
Mv.FRAMES = {
    { key = "mail", label = "Mail", names = { "MailFrame" } },
    { key = "merchant", label = "Merchant", names = { "MerchantFrame" } },
    { key = "trainer", label = "Trainer", names = { "ClassTrainerFrame" } },
    { key = "character", label = "Character", names = { "CharacterFrame" } },
    { key = "professions", label = "Professions", names = { "TradeSkillFrame", "ProfessionsFrame" } },
    { key = "quest", label = "Quest", names = { "QuestFrame" } },
    { key = "bank", label = "Bank", names = { "BankFrame" } },
}
Mv.SCALE_MIN, Mv.SCALE_MAX, Mv.SCALE_STEP, Mv.POS_MAX = 0.5, 1.5, 0.05, 4000
local POINTS = { TOPLEFT = 1, TOP = 1, TOPRIGHT = 1, LEFT = 1, CENTER = 1, RIGHT = 1, BOTTOMLEFT = 1, BOTTOM = 1, BOTTOMRIGHT = 1 }
local BY_KEY = {}
for _, r in ipairs(Mv.FRAMES) do BY_KEY[r.key] = r end

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function round(v) return math.floor(v + 0.5) end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function clampPos(v) return math.max(-Mv.POS_MAX, math.min(Mv.POS_MAX, round(v))) end
local function clampScale(s) s = math.max(Mv.SCALE_MIN, math.min(Mv.SCALE_MAX, s)); return round(s * 20) / 20 end

-- a protected window (or one whose protection cannot be read) is off limits in combat
local function protected(f) local p = pc(f.IsProtected, f); return p == nil or p and true or false end
local function blocked(f) return combat() and protected(f) end

---------------------------------------------------------------- saved data (bounded, cleaned)
local loaded = false
local function root()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.mover) ~= "table" then d.mover = {} end
    local m = d.mover
    if type(m.frames) ~= "table" then m.frames = {} end
    if not loaded then
        loaded = true
        if type(m.lock) ~= "boolean" then m.lock = false end
        for k, e in pairs(m.frames) do
            local ok = BY_KEY[k] and type(e) == "table"
            if ok then
                local sc = num(e.scale)
                local clean = { scale = sc and clampScale(sc) or nil }
                if e.point ~= nil then
                    if POINTS[e.point] and POINTS[e.rp] and num(e.x) and num(e.y) then
                        clean.point, clean.rp, clean.x, clean.y = e.point, e.rp, clampPos(e.x), clampPos(e.y)
                    else ok = false end
                end
                if ok and (clean.point or clean.scale) then m.frames[k] = clean else ok = false end
            end
            if not ok then m.frames[k] = nil end
        end
    end
    return m
end
function Mv.Get(key) return root().frames[key] end
function Mv.Locked() return root().lock == true end
function Mv.SetLock(on) root().lock = on and true or false; if Mv.lockBox then pc(Mv.lockBox.SetChecked, Mv.lockBox, root().lock) end; return true end
function Mv.Attached(key) return Mv.attached[key] and true or false end

local function frameOf(key)
    local r = BY_KEY[key]
    if not r then return nil end
    for _, n in ipairs(r.names) do local f = _G[n]; if type(f) == "table" then return f end end
end

---------------------------------------------------------------- apply, save, reset
local function capture(key, f)
    if Mv.orig[key] then return end
    local p, rel, rp, x, y = pc(f.GetPoint, f, 1)
    local sc = num(pc(f.GetScale, f)) or 1
    if p then Mv.orig[key] = { point = p, rel = rel, rp = rp, x = x, y = y, scale = sc }
    elseif f ~= nil then Mv.orig[key] = { scale = sc } end
end

local function place(f, e)
    if e.scale then pc(f.SetScale, f, e.scale) end -- scale first: offsets are in the frame's own scale
    if e.point then
        pc(f.ClearAllPoints, f)
        pc(f.SetPoint, f, e.point, e.rel or _G.UIParent, e.rp, e.x, e.y)
    end
end

-- put the saved place back -> true | nil, why
function Mv.Apply(key)
    local f, e = frameOf(key), Mv.Get(key)
    if not f then return nil, "no window" end
    if not e then return nil, "nothing saved" end
    if blocked(f) then Mv.pending[key] = true; return nil, "combat" end
    place(f, e)
    Mv.pending[key] = nil
    return true
end

local function save(key, f)
    local p, rel, rp, x, y = pc(f.GetPoint, f, 1)
    if not (p and POINTS[p] and POINTS[rp or p] and num(x) and num(y)) then return nil end
    if rel ~= nil and rel ~= _G.UIParent then return nil end -- only places measured from the screen are remembered
    local e = Mv.Get(key) or {}
    e.point, e.rp, e.x, e.y = p, rp or p, clampPos(x), clampPos(y)
    root().frames[key] = e
    return true
end

function Mv.SetScale(key, s)
    if not BY_KEY[key] then return nil end
    s = num(s)
    if not s then return nil end
    s = clampScale(s)
    local e = Mv.Get(key) or {}
    local old = e.scale or 1
    if e.point and old ~= s then -- offsets are in the frame's own scale: convert so the window stays where it is
        e.x, e.y = clampPos(e.x * old / s), clampPos(e.y * old / s)
    end
    e.scale = s
    root().frames[key] = e
    if frameOf(key) then Mv.Apply(key) end
    return s
end

-- forget one window (or all) and put Blizzard's own place back -> true/false for a key, a count for all
function Mv.Reset(key)
    local m = root()
    local function one(k)
        local had = m.frames[k] ~= nil
        m.frames[k] = nil
        Mv.pending[k] = nil
        local f, o = frameOf(k), Mv.orig[k]
        if f and o then
            if blocked(f) then Mv.pendingReset[k] = true
            else place(f, o); Mv.pendingReset[k] = nil end
        end
        return had
    end
    if key then return BY_KEY[key] and one(key) or false end
    local n = 0
    for _, r in ipairs(Mv.FRAMES) do if one(r.key) then n = n + 1 end end
    return n
end

---------------------------------------------------------------- hooks
local function onShow(key, f)
    capture(key, f)
    if Mv.Get(key) then Mv.Apply(key) end
end
local function onDown(key, f, button)
    if button ~= "LeftButton" or Mv.Locked() then return end
    if not pc(_G.IsShiftKeyDown) or blocked(f) then return end
    capture(key, f)
    Mv.moving[key] = true
    pc(f.StartMoving, f)
end
local function onUp(key, f)
    if not Mv.moving[key] then return end
    Mv.moving[key] = nil
    pc(f.StopMovingOrSizing, f)
    save(key, f)
end
local function onWheel(key, f, delta)
    if Mv.Locked() or not pc(_G.IsControlKeyDown) or blocked(f) then return end
    delta = num(delta)
    if not delta or delta == 0 then return end
    local cur = (Mv.Get(key) or {}).scale or num(pc(f.GetScale, f)) or 1
    Mv.SetScale(key, cur + (delta > 0 and 1 or -1) * Mv.SCALE_STEP)
end

-- hook one window if it exists yet -> true | nil
function Mv.Attach(key)
    if Mv.attached[key] then return true end
    local f = frameOf(key)
    if not f or type(f.HookScript) ~= "function" then return nil end
    if blocked(f) then return nil end -- SetMovable/Clamp/Wheel on a protected window: retried after combat
    capture(key, f)
    pc(f.SetMovable, f, true)
    pc(f.SetClampedToScreen, f, true)
    local function hook(script, fn)
        if type(f.HasScript) == "function" and not pc(f.HasScript, f, script) then return end
        pc(f.HookScript, f, script, function(self, ...) pcall(fn, key, self, ...) end)
    end
    hook("OnShow", onShow)
    hook("OnMouseDown", onDown)
    hook("OnMouseUp", onUp)
    pc(f.EnableMouseWheel, f, true)
    hook("OnMouseWheel", onWheel)
    Mv.attached[key] = true
    if Mv.Get(key) and pc(f.IsShown, f) then Mv.Apply(key) end
    return true
end
function Mv.AttachAll()
    root()
    local n = 0
    for _, r in ipairs(Mv.FRAMES) do if Mv.Attach(r.key) then n = n + 1 end end
    return n
end

function Mv.OnEvent(e, arg1)
    if e == "PLAYER_LOGIN" then Mv.AttachAll()
    elseif e == "ADDON_LOADED" then
        if type(arg1) == "string" and arg1:find("^Blizzard_") then Mv.AttachAll() end -- the professions and character windows load on demand
    elseif e == "PLAYER_REGEN_ENABLED" then
        Mv.AttachAll() -- windows that loaded in combat
        for k in pairs(Mv.pending) do Mv.Apply(k) end
        for k in pairs(Mv.pendingReset) do
            local f, o = frameOf(k), Mv.orig[k]
            if f and o and not Mv.Get(k) then place(f, o) end
            Mv.pendingReset[k] = nil
        end
    end
end

-- the windows, for John and the settings view
function Mv.List()
    local out = {}
    for _, r in ipairs(Mv.FRAMES) do
        local e = Mv.Get(r.key)
        out[#out + 1] = { key = r.key, label = r.label, attached = Mv.Attached(r.key), moved = e and e.point and true or false,
            scale = e and e.scale or 1, x = e and e.x, y = e and e.y }
    end
    return out
end

---------------------------------------------------------------- settings (Settings.lua module list; Settings > Windows area)
function Mv.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 16, y); head:SetText(L["Move Blizzard windows"])
    local cb = CF("CheckButton", "TorporSimOptMoverLock", f, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y - 28)
    local t = cb.Text or _G.TorporSimOptMoverLockText
    if type(t) == "table" then t:SetText(L["Lock window positions (no dragging or scaling)"]) end
    cb:SetChecked(Mv.Locked())
    cb:SetScript("OnClick", function(self) Mv.SetLock(self:GetChecked() and true or false) end)
    Mv.lockBox = cb
    local b = CF("Button", "TorporSimOptMoverReset", f, "UIPanelButtonTemplate")
    b:SetSize(180, 22); b:SetPoint("TOPLEFT", 32, y - 58); b:SetText(L["Reset window positions"])
    b:SetScript("OnClick", function() Mv.Reset() end)
    Mv.resetBtn = b
    local note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetPoint("TOPLEFT", 20, y - 86); note:SetWidth(340); note:SetJustifyH("LEFT")
    note:SetText(L["Shift + drag a window to move it. Ctrl + mouse wheel scales it. Not in combat. Edit Mode keeps the HUD."])
    return 120
end

---------------------------------------------------------------- John tools (F300): safe actions only, never a protected call
local Tl = ns.Tools
if Tl and Tl.Register then
    local keys = {}
    for _, r in ipairs(Mv.FRAMES) do keys[#keys + 1] = r.key end
    Tl.Register("mover.list", { kind = "read", desc = "Blizzard windows TorporSim can move: which are hooked, moved, their scale; lock state",
        returns = "{ lock, windows = { { key, label, attached, moved, scale, x, y } } }",
        run = function() return { lock = Mv.Locked(), windows = Mv.List() } end })
    Tl.Register("mover.reset", { kind = "action", desc = "Put one Blizzard window (or all) back where the game opens it",
        args = { key = { type = "enum", values = keys } }, returns = "count or true",
        run = function(a) local r = Mv.Reset(a.key); if a.key then return r and true or "nothing saved" end return r end })
    Tl.Register("mover.set_lock", { kind = "action", desc = "Lock or unlock window dragging and scaling",
        args = { on = { type = "boolean", req = true } }, run = function(a) return Mv.SetLock(a.on) end })
    Tl.Register("mover.set_scale", { kind = "action", desc = "Scale one Blizzard window (0.5 to 1.5)",
        args = { key = { type = "enum", req = true, values = keys }, scale = { type = "number", req = true, min = 0.5, max = 1.5 } },
        returns = "the scale set", run = function(a) return Mv.SetScale(a.key, a.scale) or error("could not scale", 0) end })
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "ADDON_LOADED", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a) pcall(Mv.OnEvent, e, a) end)
        Mv.events = f
    end)
end

return Mv
