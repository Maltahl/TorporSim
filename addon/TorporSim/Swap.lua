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
--   stepAside = function(blizzFrame) return "why" [, quiet] to leave theirs this showing, or nil end, tip = "extra Settings tooltip line",
--   reason = function() return "why" ours stands down whatever frame is showing, or nil end (Settings > Windows shows it),
--   others = { "TradeSkillMaster" } addons whose own window may replace theirs: being loaded is not enough (TSM stays loaded for prices);
--     ours waits SETTLE s, then stands aside only while theirs is off screen (faded, shrunk, moved, hidden parent), and takes over
--     when it comes back (the other addon's "default UI" button / its option off); otherAside(name) runs when it stands aside,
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

-- gamepad mode: the gamepad interface style (Compat.GamepadStyle), never "gamepad support on"
function W.Gamepad() local CP = ns.Compat; return CP and CP.GamepadStyle and CP.GamepadStyle() or false end

-- a Blizzard frame the player can actually see: shown, not faded, not shrunk to nothing, not moved off screen
local function num(v) v = tonumber(v); if v and v == v then return v end end
local function call(f, m) local fn = f[m]; if type(fn) == "function" then local ok, v = pcall(fn, f); if ok then return v end end end
function W.OnScreen(f)
    if type(f) ~= "table" or not call(f, "IsVisible") then return false end
    if (num(call(f, "GetEffectiveAlpha") or call(f, "GetAlpha")) or 1) < 0.99 then return false end
    local U = _G.UIParent
    local fs, us = num(call(f, "GetEffectiveScale")) or 1, type(U) == "table" and num(call(U, "GetEffectiveScale")) or 1
    if fs < 0.2 * us then return false end
    local l, r, t, b = num(call(f, "GetLeft")), num(call(f, "GetRight")), num(call(f, "GetTop")), num(call(f, "GetBottom"))
    local w, h = type(U) == "table" and num(call(U, "GetRight")), type(U) == "table" and num(call(U, "GetTop"))
    if not (l and r and t and b and w and h) then return true end -- no layout yet: IsVisible decides
    return not (r * fs < 0 or l * fs > w * us or t * fs < 0 or b * fs > h * us)
end

W.SETTLE, W.POLL = 0.3, 0.25
local function otherLoaded(r)
    local A = _G.C_AddOns
    local loaded = (type(A) == "table" and A.IsAddOnLoaded) or _G.IsAddOnLoaded
    for _, n in ipairs(r.others or {}) do local ok, v = pcall(loaded, n); if ok and v then return n end end
end
local apply
-- while theirs shows and ours stands aside for another addon's window, ask again every POLL s
local function poll(r)
    local f = _G[r.frame]
    if r.open or not r.byOther or type(f) ~= "table" or not call(f, "IsShown") then r.polling = false; return end
    W.Retry(r.key)
    local C = _G.C_Timer
    if r.open or not r.byOther or not (C and C.After) then r.polling = false; return end
    C.After(W.POLL, function() poll(r) end)
end
local function startPoll(r)
    local C = _G.C_Timer
    if r.polling or not (C and C.After) then return end
    r.polling = true
    C.After(W.POLL, function() poll(r) end)
end
-- -> why ours stays off for this showing (quiet: no chat line) when another addon's window may have theirs
local function othersAside(r, f)
    local n = otherLoaded(r)
    if not n then return end
    local now = num(_G.GetTime and _G.GetTime()) or 0
    r.shownAt = r.shownAt or now
    if now - r.shownAt < W.SETTLE then r.byOther, r.waiting = true, true; startPoll(r); return "Waiting for " .. n, true end
    r.waiting = false
    if not W.OnScreen(f) then
        r.byOther = true; startPoll(r)
        if r.otherAside then pcall(r.otherAside, n) end
        return n .. "'s window has the " .. tostring(r.label)
    end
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

function apply(r, reopen)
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
    local okA, aside, quiet = true, nil, nil
    local ask = not r.open and not r.taken and r.session ~= false -- false: the player switched to ours this session
    r.byOther = false -- only an "others" stand-aside is polled (never an error or a gamepad one)
    if ask and r.others then okA, aside, quiet = pcall(othersAside, r, f) end
    if ask and okA and aside == nil and r.stepAside then okA, aside, quiet = pcall(r.stepAside, f) end
    if okA and type(aside) == "string" then
        r.session, r.aside, r.said = true, aside, r.said or {}
        if not quiet and not r.said[aside] then r.said[aside] = true; say(aside) end
        return
    end
    if not r.open then
        local ok, err = pcall(r.show, f)
        if not ok then
            if r.taken then give(r, f) end
            r.session, r.aside = true, "error: " .. tostring(err):sub(1, 80) -- this session only: the game's window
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
    r.session, r.aside, r.shownAt, r.waiting = nil, nil, nil, false -- the next open follows the setting again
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
    if r then r.session, r.aside, r.byOther, r.waiting = nil, nil, false, false; if r.custom then pcall(r.custom, W.UseBlizzard(key)) else pcall(apply, r, true) end end
end
-- one-click switch on our view or on theirs: this session only
function W.Switch(key)
    local r = regs[key]
    if not r then return end
    r.session, r.aside, r.byOther, r.waiting = not W.UseBlizzard(key), nil, false, false
    if r.custom then pcall(r.custom, r.session) else pcall(apply, r, true) end
end
-- our own close path (after it ends the session, or when ours closes alone): Blizzard's frame back to normal
function W.Restore(key)
    local r = regs[key]
    local f = r and _G[r.frame]
    if type(f) == "table" and r.taken then give(r, f) end
    if r then r.open, r.session, r.aside, r.byOther, r.waiting = false, nil, nil, false, false end
end
-- a module whose stepAside may change its mind while theirs shows (mail: TSM's window closed): ask again, take over if it says so
function W.Retry(key)
    local r = regs[key]
    if not (r and r.aside) then return end
    r.session, r.aside = nil, nil
    apply(r)
end
-- why ours is standing down right now (Settings > Windows), nil when it is not or the player chose Blizzard's
function W.Reason(key)
    local r = regs[key]
    if not r then return nil end
    if r.aside then return r.aside end
    if W.UseBlizzard(key) then return nil end
    if r.reason then local ok, why = pcall(r.reason); if ok and type(why) == "string" then return why end end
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
        -- the live stand-down reason beside the box: "Off: Gamepad mode: using the game's bags"
        local why = parent:CreateFontString("TorporSimOptSwap_" .. key .. "Why", "ARTWORK", "GameFontHighlightSmall")
        why:SetPoint("LEFT", t or cb, "RIGHT", 10, 0); why:SetWidth(420); why:SetJustifyH("LEFT"); why:SetWordWrap(false)
        why:SetTextColor(1, 0.6, 0.2)
        local function paint()
            cb:SetChecked(saved()[key] == true)
            local w = W.Reason(key)
            why:SetText(w and ("Off: " .. w) or "")
        end
        paint()
        cb:SetScript("OnShow", paint)
        cb:SetScript("OnClick", function(self) W.SetUseBlizzard(key, self:GetChecked() and true or false); paint() end)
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
