-- TorporSim: Blizzard frame swap helper (F306). When one of our views replaces a Blizzard window, the Blizzard frame's own
-- OnShow post-hook hands over to ours. Taint rules: HookScript only (never SetScript, never replace a Blizzard function, never
-- unregister its events, never write fields into it). Modes:
--   "hide"  : HideUIPanel from the OnShow hook (friends, LFG). Switching back reopens it with ShowUIPanel, out of combat.
--   "cover" : alpha 0 + our own mouse shield over it (AH, mail, merchant, bank, trainer: their OnHide ends the session).
--   "fade"  : alpha 0 + mouse off (chat frames: they must keep running).
-- Session frames are never hidden, whatever the caller asks. In combat Blizzard's frame is left alone: ours opens beside it,
-- the takeover waits for PLAYER_REGEN_ENABLED. Settings > Windows: "Use Blizzard's <label>" per frame (TorporSimDB.swap).
--
-- Later waves: ns.Swap.Register(key, { frame = "GlobalName", label = "auction house", mode = "cover",
--   show = function(blizzFrame) open ours (may be called twice) end, hide = function() close ours end,
--   stepAside = function(blizzFrame) return "why" to leave theirs this session, or nil end, tip = "extra Settings tooltip line",
--   skip = function(blizzFrame) true: leave this showing of theirs alone end (all three optional) })
-- or, for a set of frames the module parks itself (F323 bags): ns.Swap.Register(key, { label =, custom = function(useBlizzard) end })
-- then ns.Swap.Switch(key) from the one-click switch button on our view, ns.Swap.Restore(key) on our own close path.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local W = {}
ns.Swap = W

W.NEVER_HIDE = { AuctionHouseFrame = true, AuctionFrame = true, MailFrame = true, MerchantFrame = true, BankFrame = true, GuildBankFrame = true,
    ClassTrainerFrame = true, TradeFrame = true }
local regs, order, pending = {}, {}, {}
W.regs = regs

local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function saved()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    if type(_G.TorporSimDB.swap) ~= "table" then _G.TorporSimDB.swap = {} end
    return _G.TorporSimDB.swap
end

function W.UseBlizzard(key)
    local r = regs[key]
    if r and r.session ~= nil then return r.session end
    return type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.swap) == "table" and _G.TorporSimDB.swap[key] == true
end

local function shield(r, f)
    if not r.shield then
        local s = _G.CreateFrame("Frame", nil, _G.UIParent)
        s:SetAllPoints(f)
        s:SetFrameStrata(f:GetFrameStrata() or "HIGH")
        s:SetFrameLevel(math.min(10000, (f:GetFrameLevel() or 1) + 200))
        s:EnableMouse(true); s:EnableMouseWheel(true) -- clicks into the invisible Blizzard frame land here; draws nothing
        r.shield = s
    end
    return r.shield
end

local function take(r, f)
    r.taken = true -- before HideUIPanel: its OnHide must know we did it
    if r.mode == "hide" then (_G.HideUIPanel or f.Hide)(f)
    else
        f:SetAlpha(0)
        if r.mode == "fade" then f:EnableMouse(false) else shield(r, f):Show() end
    end
end
-- Blizzard's frame back as it was; hide mode reopens it only when asked (a switch), never in combat
local function give(r, f, reopen)
    if r.mode == "hide" then
        if reopen and not combat() and not f:IsShown() then pcall(_G.ShowUIPanel or f.Show, f) end
    else
        pcall(f.SetAlpha, f, 1)
        if r.mode == "fade" then pcall(f.EnableMouse, f, true) end
        if r.shield then r.shield:Hide() end
    end
    r.taken = false
end

local function apply(r, reopen)
    local f = _G[r.frame]
    if type(f) ~= "table" then return end
    if W.UseBlizzard(r.key) then
        local was = r.open
        -- hide mode cannot reopen theirs in combat: keep ours until PLAYER_REGEN_ENABLED instead of leaving no window
        if reopen and was and r.mode == "hide" and combat() then pending[r.key] = "reopen"; return end
        if was then r.open = false; pcall(r.hide) end
        if r.taken or reopen then give(r, f, reopen and was) end
        return
    end
    if not f:IsShown() then return end
    -- e.g. FriendsFrame on its Who tab (/who while ours is open too): theirs stays, ours is left as it is
    if r.skip then local ok, s = pcall(r.skip, f); if ok and s then return end end
    -- stepAside(f) -> reason: leave theirs for this session (gamepad UI, another addon already replaced it); said once per reason
    local okA, aside = true, nil
    if not r.open and not r.taken and r.stepAside then okA, aside = pcall(r.stepAside, f) end
    if okA and type(aside) == "string" then
        r.session, r.said = true, r.said or {}
        if not r.said[aside] then r.said[aside] = true; say(aside) end
        return
    end
    if not r.open then
        local ok, err = pcall(r.show, f)
        if not ok then
            if r.taken then give(r, f) end
            r.session = true -- this session only: the game's window
            return say("showing the game's " .. r.label .. " (" .. tostring(err):sub(1, 80) .. ")")
        end
        r.open = true
    end
    if r.taken then return end
    if combat() then pending[r.key] = true; return end
    take(r, f)
end

local function onHide(r)
    if r.mode == "hide" and r.taken then r.taken = false; return end -- we hid it ourselves: ours stays
    if r.taken then give(r, _G[r.frame]) end
    if r.open then r.open = false; pcall(r.hide) end
    r.session = nil -- the next open follows the setting again
end

local function attach(r)
    if r.custom then return end -- F323 bags: no single Blizzard frame to hook; the module follows the setting itself
    local f = _G[r.frame]
    if r.hooked == f or type(f) ~= "table" or type(f.HookScript) ~= "function" then return end
    r.hooked = f
    f:HookScript("OnShow", function() pcall(apply, r) end)
    f:HookScript("OnHide", function() pcall(onHide, r) end)
    if f:IsShown() then pcall(apply, r) end -- a /reload with it open
end

function W.Register(key, o)
    local r = regs[key] or {}
    for k, v in pairs(o) do r[k] = v end
    r.key, r.label = key, r.label or key
    if W.NEVER_HIDE[r.frame] then r.mode = r.mode == "fade" and "fade" or "cover"
    elseif tostring(r.frame):match("^ChatFrame") then r.mode = "fade"
    elseif r.mode ~= "cover" and r.mode ~= "fade" then r.mode = "hide" end
    if not regs[key] then regs[key] = r; order[#order + 1] = key end
    attach(r)
    return r
end

-- F319 unit frames: a Blizzard frame ours replaces for the whole session (back only after a /reload): alpha 0, mouse off, parented to
-- a hidden holder so its own Show calls draw nothing. Out of combat only; its events stay registered and Edit Mode keeps its spot.
local parked = setmetatable({}, { __mode = "k" }) -- frame -> { parent, alpha, mouse } for W.Unpark
function W.Park(f)
    if type(f) ~= "table" or combat() then return false end
    if not W.holder then W.holder = _G.CreateFrame("Frame", nil, _G.UIParent); W.holder:Hide() end
    if not parked[f] then
        local function get(m) local fn = f[m]; if type(fn) == "function" then local ok, v = pcall(fn, f); if ok then return v end end end
        parked[f] = { parent = get("GetParent"), alpha = get("GetAlpha"), mouse = get("IsMouseEnabled") }
    end
    pcall(f.SetAlpha, f, 0); pcall(f.EnableMouse, f, false); pcall(f.SetParent, f, W.holder)
    return true
end
-- F323 bags: a parked frame back where it was (out of combat only)
function W.Unpark(f)
    local o = type(f) == "table" and parked[f]
    if not o or combat() then return false end
    parked[f] = nil
    pcall(f.SetParent, f, o.parent or _G.UIParent); pcall(f.SetAlpha, f, o.alpha or 1)
    if o.mouse ~= nil then pcall(f.EnableMouse, f, o.mouse) end
    return true
end
function W.IsParked(f) return parked[f] ~= nil end

-- Settings > Windows box: saved per account, applies now (out of combat; else after it)
function W.SetUseBlizzard(key, v)
    saved()[key] = v and true or nil
    local r = regs[key]
    if r then r.session = nil; if r.custom then pcall(r.custom, W.UseBlizzard(key)) else pcall(apply, r, true) end end
end
-- one-click switch on our view or on theirs: this session only
function W.Switch(key)
    local r = regs[key]
    if not r then return end
    r.session = not W.UseBlizzard(key)
    if r.custom then pcall(r.custom, r.session) else pcall(apply, r, true) end
end
-- our own close path (after it ends the session, or when ours closes alone): Blizzard's frame back to normal
function W.Restore(key)
    local r = regs[key]
    local f = r and _G[r.frame]
    if type(f) == "table" and r.taken then give(r, f) end
    if r then r.open, r.session = false, nil end
end

function W.OnEvent(e, a1)
    if e == "ADDON_LOADED" then for _, k in ipairs(order) do attach(regs[k]) end
    elseif e == "PLAYER_REGEN_ENABLED" then
        for k, v in pairs(pending) do pending[k] = nil; if regs[k] then pcall(apply, regs[k], v == "reopen") end end
    end
end

-- Settings > Windows: one "Use Blizzard's X" box per registered frame -> height used
function W.SettingsRows(parent, y)
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Windows")
    local dy = y - 34
    if #order == 0 then
        local t = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        t:SetPoint("TOPLEFT", 20, dy); t:SetText("No TorporSim window replaces a game window yet.")
        return 34 + 20
    end
    for _, key in ipairs(order) do
        local r = regs[key]
        local cb = _G.CreateFrame("CheckButton", "TorporSimOptSwap_" .. key, parent, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, dy)
        local t = cb.Text or _G["TorporSimOptSwap_" .. key .. "Text"]
        if t then t:SetText("Use Blizzard's " .. r.label) end
        cb.tooltipText = "Off: TorporSim's window opens in its place (a button on it switches back for this visit)." .. (r.tip and ("\n" .. r.tip) or "")
        cb:SetChecked(saved()[key] == true)
        cb:SetScript("OnShow", function(self) self:SetChecked(saved()[key] == true) end)
        cb:SetScript("OnClick", function(self) W.SetUseBlizzard(key, self:GetChecked() and true or false) end)
        dy = dy - 28
    end
    return y - dy
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "ADDON_LOADED", "PLAYER_REGEN_ENABLED" }) do f:RegisterEvent(e) end
        f:SetScript("OnEvent", function(_, e, a1) pcall(W.OnEvent, e, a1) end)
        W.frame = f
    end)
end

return W
