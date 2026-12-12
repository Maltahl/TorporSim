-- TorporSim CVars (4.20 F335): a CVar browser in Settings > QoL. Search every console variable, edit one, reset it to the game's
-- default, pin favourites. Secure and read-only CVars are shown but cannot be edited. Nothing is written in combat, nothing is
-- written unless the player clicks Set/Reset (or John's reset action, which only goes back to the game default).
-- Machine and account CVars (monitor, adapter, API, resolution, sound devices, locale, realm, last character) are never listed.
-- Lessons from torpor-specs naowh-interface-small.md J: enumerate with ConsoleGetAllCommands (CVar type), read on open,
-- compare defaults numerically ("0.080000" == "0.08"), validate names (one word <= 64) and values (<= 255, no control chars or |).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local C = {}
ns.CVars = C
C.FAV_MAX, C.NAME_MAX, C.VALUE_MAX, C.RESULT_MAX = 40, 64, 255, 25

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function fighting() local f = _G.InCombatLockdown; if type(f) ~= "function" then return true end local ok, v = pcall(f); return not ok or v and true or false end
local function adb() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end return _G.TorporSimDB end

-- never listed, never written: they belong to the machine or the account, not to a play style
local MACHINE = { "^gx", "^monitor", "^adapter", "^resolution", "^window", "^fullscreen", "^displayfrequency", "^render", "^sound_output",
    "^sound_input", "^sound_.*device", "^locale", "^audiolocale", "^textlocale", "^realm", "^portal", "^lastcharacter", "^account",
    "^wow_account", "^lastrealm", "^savedaccount", "^bnet", "^lastcharacter", "^gamelocale", "^sound_outputdriver", "^gpu", "^vsync", "^hdr", "^uiscale$", "^useuiscale$", "^lastvaultcharacter" }
function C.IsMachine(name)
    local n = tostring(name):lower()
    for _, p in ipairs(MACHINE) do if n:find(p) then return true end end
    return false
end

function C.ValidName(name) return type(name) == "string" and #name >= 1 and #name <= C.NAME_MAX and name:match("^[%w_]+$") ~= nil end
function C.ValidValue(v)
    if type(v) == "number" then v = tostring(v) end
    return type(v) == "string" and #v >= 1 and #v <= C.VALUE_MAX and not v:find("[%c|]") and true or false
end

local function infoOf(name)
    local CV = _G.C_CVar
    if CV and CV.GetCVarInfo then
        local v, d, _, _, _, secure, ro = pc(CV.GetCVarInfo, name)
        if v ~= nil then return v, d, (secure or ro) and true or false end
    end
    local v = CV and CV.GetCVar and pc(CV.GetCVar, name) or pc(_G.GetCVar, name)
    if v == nil then return nil end
    local d = CV and CV.GetCVarDefault and pc(CV.GetCVarDefault, name) or pc(_G.GetCVarDefault, name)
    return v, d, false
end

local function same(a, b)
    if a == nil or b == nil then return a == b end
    local x, y = num(a), num(b)
    if x and y then return math.abs(x - y) < 1e-9 end
    return tostring(a) == tostring(b)
end

-- -> { name, value, default, modified, locked } | nil when the client has no such CVar
function C.Info(name)
    if not C.ValidName(name) then return nil end
    local v, d, locked = infoOf(name)
    if v == nil then return nil end
    return { name = name, value = tostring(v), default = d ~= nil and tostring(d) or nil, modified = d ~= nil and not same(v, d), locked = locked }
end

---------------------------------------------------------------- favourites
local function favs() local d = adb(); d.cvarFav = type(d.cvarFav) == "table" and d.cvarFav or {}; return d.cvarFav end
function C.IsFav(name) return favs()[name] ~= nil end
-- -> true (now a favourite) | false (removed) | nil, why
function C.ToggleFav(name)
    local f = favs()
    if f[name] ~= nil then f[name] = nil; return false end
    if not C.ValidName(name) or C.IsMachine(name) or not C.Info(name) then return nil, "no such CVar" end
    for k, t in pairs(f) do if type(t) ~= "number" or not C.ValidName(k) then f[k] = nil end end
    while true do
        local n, oldest, oldK = 0, math.huge, nil
        for k, t in pairs(f) do n = n + 1; if t < oldest then oldest, oldK = t, k end end
        if n < C.FAV_MAX or not oldK then break end
        f[oldK] = nil
    end
    C.favSeq = (C.favSeq or 0) + 1
    f[name] = (num(pc(_G.time)) or os.time()) * 1000 + C.favSeq % 1000
    return true
end

---------------------------------------------------------------- search
local function allNames()
    local out, seen = {}, {}
    local list = pc(_G.ConsoleGetAllCommands)
    for _, c in ipairs(type(list) == "table" and list or {}) do
        local n = type(c) == "table" and c.command
        if type(c) == "table" and c.commandType == 0 and type(n) == "string" and not seen[n] and C.ValidName(n) then seen[n] = true; out[#out + 1] = n end
    end
    return out
end

-- -> rows { name, value, default, modified, locked, fav } : favourites first, then by name; capped by limit (default RESULT_MAX)
function C.Search(q, limit)
    q = tostring(q or ""):lower()
    local out = {}
    for _, n in ipairs(allNames()) do
        if not C.IsMachine(n) and (q == "" or n:lower():find(q, 1, true)) then
            local i = C.Info(n)
            if i then i.fav = C.IsFav(n); out[#out + 1] = i end
        end
    end
    table.sort(out, function(a, b) if a.fav ~= b.fav then return a.fav end return a.name:lower() < b.name:lower() end)
    limit = num(limit) or C.RESULT_MAX
    while #out > limit do out[#out] = nil end
    return out
end

---------------------------------------------------------------- write (player click or John reset only)
local function writable(name)
    if not C.ValidName(name) or C.IsMachine(name) then return nil, "not a CVar this browser edits" end
    local i = C.Info(name)
    if not i then return nil, "no such CVar" end
    if i.locked then return nil, "secure or read-only" end
    if fighting() then return nil, "not in combat" end
    return i
end
local function write(name, v)
    local CV = _G.C_CVar
    local fn = CV and CV.SetCVar or _G.SetCVar
    if type(fn) ~= "function" then return nil, "the game refused it" end
    local ok, res = pcall(fn, name, v) -- Blizzard signals a refusal by returning false
    if not ok or res == false then return nil, "the game refused it" end
    return true
end
function C.Set(name, value)
    if type(value) == "number" then value = tostring(value) end
    if not C.ValidValue(value) then return nil, "bad value" end
    local i, why = writable(name)
    if not i then return nil, why end
    return write(name, value)
end
function C.Reset(name)
    local i, why = writable(name)
    if not i then return nil, why end
    if not i.modified or i.default == nil then return nil, "already the default" end
    return write(name, i.default)
end

---------------------------------------------------------------- UI: one small panel opened from Settings > QoL
local panel
local function build()
    local Th = ns.Theme
    local f = _G.CreateFrame("Frame", "TorporSimCVarBrowser", _G.UIParent, "BackdropTemplate")
    f:SetSize(460, 420); f:SetPoint("CENTER"); f:SetFrameStrata("DIALOG"); f:Hide()
    if f.SetBackdrop then pcall(f.SetBackdrop, f, { bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12 }); pcall(f.SetBackdropColor, f, 0, 0, 0, 0.9) end
    if Th and Th.EscClose then Th.EscClose(f) end -- F221: Esc closes it (not UISpecialFrames: taint)
    local t = f:CreateFontString(nil, "ARTWORK", "GameFontNormal"); t:SetPoint("TOPLEFT", 14, -12); t:SetText(L["CVar browser"])
    local box = _G.CreateFrame("EditBox", "TorporSimCVarSearch", f, "InputBoxTemplate")
    box:SetSize(200, 20); box:SetPoint("TOPLEFT", 20, -34); box:SetAutoFocus(false)
    local rows, ROWS = {}, 12
    local function paint()
        local res = C.Search(box:GetText())
        for i = 1, ROWS do
            local r, d = rows[i], res[i]
            if d then
                r.name = d.name
                r.text:SetText((d.fav and "* " or "") .. d.name .. " = " .. d.value .. (d.modified and " (" .. L["default"] .. " " .. tostring(d.default) .. ")" or "") .. (d.locked and "  [" .. L["read-only"] .. "]" or ""))
                r:Show()
            else r:Hide() end
        end
    end
    box:SetScript("OnTextChanged", paint)
    for i = 1, ROWS do
        local r = _G.CreateFrame("Button", nil, f)
        r:SetSize(420, 18); r:SetPoint("TOPLEFT", 20, -62 - (i - 1) * 20)
        r.text = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); r.text:SetPoint("LEFT")
        if r.RegisterForClicks then pcall(r.RegisterForClicks, r, "LeftButtonUp", "RightButtonUp") end
        r:SetScript("OnClick", function(self, btn)
            if not self.name then return end
            if btn == "RightButton" then C.ToggleFav(self.name) else box.pick = self.name; if f.edit then f.edit:SetText((C.Info(self.name) or {}).value or "") end end
            paint()
        end)
        rows[i] = r
    end
    local edit = _G.CreateFrame("EditBox", "TorporSimCVarValue", f, "InputBoxTemplate")
    edit:SetSize(160, 20); edit:SetPoint("BOTTOMLEFT", 20, 16); edit:SetAutoFocus(false); f.edit = edit
    local function btn(label, x, fn)
        local b = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(80, 22); b:SetPoint("BOTTOMLEFT", x, 14); b:SetText(label); b:SetScript("OnClick", function() fn(); paint() end)
    end
    btn(L["Set"], 190, function() if box.pick then C.Set(box.pick, edit:GetText()) end end)
    btn(L["Reset"], 275, function() if box.pick then C.Reset(box.pick) end end)
    f:SetScript("OnShow", paint)
    return f
end
function C.Toggle()
    if not panel then panel = build() end
    if panel:IsShown() then panel:Hide() else panel:Show() end
end

-- one row under Settings > QoL (QoL.SettingsRows runs first; this one is listed after QoL in Settings.lua)
function C.SettingsRows(parent, y)
    if type(_G.CreateFrame) ~= "function" then return 0 end
    local b = _G.CreateFrame("Button", "TorporSimOptCVarBrowser", parent, "UIPanelButtonTemplate")
    b:SetSize(260, 22); b:SetPoint("TOPLEFT", 20, y - 2)
    b:SetText(L["Open the CVar browser"])
    b:SetScript("OnClick", C.Toggle)
    return 30
end

---------------------------------------------------------------- John (F300): reads, plus a reset to the game default; no arbitrary writes
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("cvars.search", { kind = "read", desc = "Find game settings (CVars) by name part; favourites first. Machine settings are never listed",
        args = { q = { type = "string", max = 40 } }, returns = "up to 25 names",
        run = function(a)
            local out = {}
            for _, r in ipairs(C.Search(a.q or "", 10)) do out[#out + 1] = r.name end
            return out
        end })
    TL.Register("cvars.info", { kind = "read", desc = "One CVar: value, game default, and whether it is read-only",
        args = { name = { type = "string", req = true, max = C.NAME_MAX } }, returns = "{ value, default, modified, locked } | false",
        run = function(a)
            if C.IsMachine(a.name) then return false end
            local i = C.Info(a.name)
            return i and { value = i.value, default = i.default, modified = i.modified, locked = i.locked } or false
        end })
    TL.Register("cvars.reset", { kind = "action", desc = "Put one CVar back to the game's default (not in combat, not read-only)",
        args = { name = { type = "string", req = true, max = C.NAME_MAX } }, returns = "true | false",
        run = function(a) return C.Reset(a.name) and true or false end })
    TL.Register("cvars.favourite", { kind = "action", desc = "Pin or unpin one CVar in the browser's favourites",
        args = { name = { type = "string", req = true, max = C.NAME_MAX } }, returns = "true (pinned) | false (unpinned or no such CVar)",
        run = function(a) return C.ToggleFav(a.name) and true or false end })
end

return C
