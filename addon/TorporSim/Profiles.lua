-- TorporSim: settings profiles + share string (F215; clean-room spec wow-forever-cleanroom/specs/naowh-profile-share.md).
-- Profiles are account-wide (TorporSimDB.profiles[name] = {settings, look}); each character points at one by GUID
-- (TorporSimDB.profileOf), a character first seen at TorporSimDB.profileDefault. The active profile's settings live in
-- TorporSimDB.settings (what Settings.Get reads), so a switch saves them back and loads the other's.
-- Share string "TSIM-PROF1:" (Import.lua PackString: base64 JSON + CRC32, no compression): {v = 1, name, made, parts = {settings, look}}.
-- A pasted string is a stranger's input: size cap before parsing, depth/values/finite-number caps, only declared settings of the
-- declared type (Settings.Defaults), switches that act for the player (Settings.ACTING) arrive off unless ticked, a preview first,
-- one-step undo, nothing in combat. Never in a profile: window positions, consent answers, keys, lists or anything personal.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.Profiles = P

P.PREFIX, P.MAX_STRING, P.MAX_VALUES, P.NAME_MAX = "TSIM-PROF1", 256 * 1024, 50000, 64
local DEF = "Default"

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function A() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function me() local f = _G.UnitGUID; local ok, g = pcall(f or function() end, "player"); return ok and type(g) == "string" and g ~= "" and g or nil end
local function copy(t) local o = {}; for k, v in pairs(type(t) == "table" and t or {}) do o[k] = v end; return o end
local function S() return ns.Settings end
local function finite(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

-- free text from a string: colour codes, links, textures, control characters and "|" removed, trimmed, capped
function P.Clean(s, max)
    if type(s) ~= "string" then return nil end
    s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("[%c|]", " ")
    s = s:gsub("%s+", " "):gsub("^ ", ""):gsub(" $", ""):sub(1, max or P.NAME_MAX)
    return s ~= "" and s or nil
end

function P.Current()
    local a = _G.TorporSimDB
    local of = type(a) == "table" and type(a.profileOf) == "table" and a.profileOf[me() or ""]
    local d = type(a) == "table" and type(a.profileDefault) == "string" and a.profileDefault or DEF
    local pr = type(a) == "table" and type(a.profiles) == "table" and a.profiles
    if type(of) == "string" and (not pr or pr[of]) then return of end
    return d
end
local function active() local a = A(); return type(a.profileActive) == "string" and a.profileActive or DEF end
local function scale() local u = A().ui; return type(u) == "table" and tonumber(u.scale) or nil end
local function setScale(v)
    if not finite(v) then return end
    local U = ns.UI
    if U and U.SetScale then U.SetScale(v) else local a = A(); a.ui = type(a.ui) == "table" and a.ui or {}; a.ui.scale = v end
end
local function save()
    local a = A()
    a.profiles = type(a.profiles) == "table" and a.profiles or {}
    a.profiles[active()] = { settings = copy(a.settings), look = { scale = scale() } }
end
local function load(name)
    local a, pr = A(), A().profiles[name]
    a.settings = copy(pr and pr.settings)
    if pr and type(pr.look) == "table" then setScale(pr.look.scale) end
    a.profileActive = name
    if ns.Arrange and ns.Arrange.ApplyAll then pcall(ns.Arrange.ApplyAll) end -- F216: this profile's spots
    if ns.UnitFrames and ns.UnitFrames.Apply then pcall(ns.UnitFrames.Apply) end -- F319: this profile's unit frames
    if ns.Nameplates and ns.Nameplates.Apply then pcall(ns.Nameplates.Apply) end -- F322: this profile's nameplates
end
local function point(name) local a = A(); local g = me(); if g then a.profileOf = type(a.profileOf) == "table" and a.profileOf or {}; a.profileOf[g] = name end end

function P.List()
    local out = {}
    for k in pairs(type(A().profiles) == "table" and A().profiles or {}) do out[#out + 1] = k end
    if #out == 0 then out[1] = active() end
    table.sort(out)
    return out
end
-- -> true | nil, reason
function P.Switch(name)
    if combat() then return nil, "Not in combat" end
    save()
    if not A().profiles[name] then return nil, "No such profile" end
    if name ~= active() then load(name) end
    point(name)
    return true
end
local function unique(name)
    local pr, n, out = A().profiles or {}, 1, name
    while pr[out] do n = n + 1; out = name .. " " .. n end
    return out
end
-- a new profile: a copy of the current settings, this character switched to it
function P.New(name)
    if combat() then return nil, "Not in combat" end
    name = P.Clean(name) or "Profile"
    save()
    name = unique(name)
    A().profiles[name] = { settings = copy(A().settings), look = { scale = scale() } }
    return P.Switch(name)
end
function P.Delete(name)
    if combat() then return nil, "Not in combat" end
    save()
    local a = A()
    if not a.profiles[name] then return nil, "No such profile" end
    local left = {}
    for k in pairs(a.profiles) do if k ~= name then left[#left + 1] = k end end
    if #left == 0 then return nil, "The last profile stays" end
    table.sort(left)
    a.profiles[name] = nil
    if (a.profileDefault or DEF) == name then a.profileDefault = left[1] end
    for g, v in pairs(type(a.profileOf) == "table" and a.profileOf or {}) do if v == name then a.profileOf[g] = nil end end
    if active() == name then load(P.Current()) end
    return true
end
-- login: load this character's profile when another one is loaded
function P.OnLogin()
    local want = P.Current()
    if want == active() then return end
    save()
    if not A().profiles[want] then return end
    load(want)
end

---------------------------------------------------------------- share string
local function typed(src)
    local d, out, n = S() and S().Defaults and S().Defaults() or {}, {}, 0
    for k, v in pairs(type(src) == "table" and src or {}) do
        if type(k) == "string" and d[k] ~= nil and type(v) == type(d[k]) and (type(v) ~= "number" or finite(v)) then out[k] = v; n = n + 1 end
    end
    return out, n, d
end
-- -> string | nil, reason. parts = {settings = true, look = true}
function P.Export(parts)
    if combat() then return nil, "Not in combat" end
    parts = parts or { settings = true, look = true }
    local body = { v = 1, name = P.Current(), made = (_G.date or os.date)("%Y-%m-%d"), parts = {} }
    if parts.settings then
        local st = typed(A().settings)
        st.badList = nil -- the private avoid list switch never leaves this computer
        body.parts.settings = st
    end
    if parts.look then body.parts.look = { scale = scale() } end
    local J = ns.Json
    if not (J and ns.PackString) then return nil, "Not loaded" end
    return ns.PackString(P.PREFIX, J.encode(body))
end
-- every value finite, keys strings or numbers, at most MAX_VALUES -> true | nil
local function sane(t)
    local n, ok = 0, true
    local function walk(x)
        if not ok then return end
        for k, v in pairs(x) do
            n = n + 1
            if n > P.MAX_VALUES or (type(k) ~= "string" and not finite(k)) then ok = false; return end
            if type(v) == "table" then walk(v) elseif type(v) == "number" and not finite(v) then ok = false; return end
        end
    end
    walk(t)
    return ok
end
-- -> {name, settings, look, acting = {keys}, n} | nil, reason (one plain sentence)
function P.Preview(s)
    if type(s) ~= "string" then return nil, "Not a TorporSim profile string" end
    s = s:gsub("^%s+", ""):gsub("%s+$", "")
    if #s > P.MAX_STRING then return nil, "The string is too big" end
    if not (ns.UnpackString and ns.JsonDecode) then return nil, "Not loaded" end
    local json = ns.UnpackString(s, { P.PREFIX }, P.MAX_STRING)
    if not json then return nil, "Not a TorporSim profile string (copy all of it again)" end
    local ok, t = pcall(ns.JsonDecode, json)
    if not (ok and type(t) == "table" and sane(t)) then return nil, "The profile string is damaged" end
    if finite(t.v) and t.v > 1 then return nil, "Update TorporSim first: this profile is from a newer version" end
    if t.v ~= 1 or type(t.parts) ~= "table" then return nil, "The profile string is damaged" end
    local settings, n, d = typed(t.parts.settings)
    local acting = {}
    for k in pairs(S() and S().ACTING or {}) do if settings[k] == true and d[k] == false then acting[#acting + 1] = k end end
    table.sort(acting)
    local look = {}
    local lk = type(t.parts.look) == "table" and t.parts.look or {}
    if finite(lk.scale) and lk.scale >= 0.5 and lk.scale <= 1.5 then look.scale = lk.scale end
    return { name = P.Clean(t.name) or "Imported", settings = settings, look = look, acting = acting, n = n }
end
-- opts.acting: the player ticked "also switch on" (else those arrive off). -> true, profile name | nil, reason
function P.Import(s, opts)
    opts = opts or {}
    if combat() then return nil, "Not in combat" end
    local pv, err = P.Preview(s)
    if not pv then return nil, err end
    if not opts.acting then for _, k in ipairs(pv.acting) do pv.settings[k] = false end end
    save()
    local a = A()
    local name = unique(pv.name)
    a.profileBackup = { active = active(), settings = copy(a.settings), scale = scale(), ptr = a.profileOf and a.profileOf[me() or ""], created = name }
    a.profiles[name] = { settings = copy(a.settings), look = { scale = scale() } }
    load(name); point(name)
    local St = S()
    for k, v in pairs(pv.settings) do if St and St.Set then St.Set(k, v) end end
    if pv.look.scale then setScale(pv.look.scale) end
    save()
    if St and St.Refresh then pcall(St.Refresh) end
    return true, name
end
-- one step back: the profile made by the last import goes, the settings before it return
function P.Undo()
    local a = A()
    local b = a.profileBackup
    if type(b) ~= "table" then return nil, "Nothing to undo" end
    if combat() then return nil, "Not in combat" end
    if a.profiles then a.profiles[b.created] = nil end
    a.settings = copy(b.settings); a.profileActive = b.active
    if a.profiles then a.profiles[b.active] = { settings = copy(b.settings), look = { scale = b.scale } } end
    if type(a.profileOf) == "table" and me() then a.profileOf[me()] = b.ptr end
    if b.scale then setScale(b.scale) end
    a.profileBackup = nil
    local St = S()
    if St and St.Refresh then pcall(St.Refresh) end
    return true
end

---------------------------------------------------------------- Settings panel: the Profiles section (no new window)
local ACT_LABEL = { rollAutoGreed = "loot rolls: auto greed", rollAutoPass = "loot rolls: auto pass" }
function P.PreviewText(pv)
    local parts = {}
    if pv.n > 0 then parts[#parts + 1] = pv.n .. (pv.n == 1 and " setting" or " settings") end
    if pv.look.scale then parts[#parts + 1] = string.format("window scale %.0f%%", pv.look.scale * 100) end
    return "\"" .. pv.name .. "\": " .. (#parts > 0 and table.concat(parts, ", ") or "nothing TorporSim knows") .. ". Apply makes it a new profile; Undo import goes back."
end
function P.ActingText(list)
    local t = {}
    for _, k in ipairs(list) do t[#t + 1] = ACT_LABEL[k] or k end
    return "Also switch on: " .. table.concat(t, ", ")
end
-- rows from y down in the options panel f -> height used
function P.SettingsRows(f, y)
    y = y - 10 -- a gap under the sharing boxes
    local CF = _G.CreateFrame
    local function btn(name, text, w, fn)
        local b = CF("Button", name, f, "UIPanelButtonTemplate"); b:SetSize(w, 22); b:SetText(text)
        b:SetScript("OnClick", function() local ok, err = fn(); if ok == nil and err then P.say(err) end; P.Paint() end)
        return b
    end
    local h = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); h:SetPoint("TOPLEFT", 16, y); h:SetText("Profiles")
    local cur = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); cur:SetPoint("TOPLEFT", 20, y - 24)
    local nx = btn("TorporSimProfNext", "Next profile", 100, function()
        local l, c = P.List(), P.Current()
        for i, n in ipairs(l) do if n == c then return P.Switch(l[i % #l + 1]) end end
        return P.Switch(l[1])
    end)
    nx:SetPoint("TOPLEFT", 20, y - 42)
    local nw = btn("TorporSimProfNew", "New (copy)", 90, function() return P.New(P.Current()) end); nw:SetPoint("LEFT", nx, "RIGHT", 6, 0)
    local dl = btn("TorporSimProfDelete", "Delete", 70, function() return P.Delete(P.Current()) end); dl:SetPoint("LEFT", nw, "RIGHT", 6, 0)
    local box = CF("EditBox", "TorporSimProfBox", f, "InputBoxTemplate")
    box:SetMultiLine(false); box:SetAutoFocus(false); box:SetSize(330, 22); box:SetMaxLetters(0)
    box:SetPoint("TOPLEFT", 26, y - 72)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local ex = btn("TorporSimProfExport", "Export", 70, function()
        local s, err = P.Export({ settings = true, look = true })
        if s then box:SetText(s); box:HighlightText(); box:SetFocus(); P.say("Ctrl+C copies the profile string") end
        return s and true, err
    end)
    ex:SetPoint("TOPLEFT", 20, y - 98)
    local pv
    local ap, act, note
    local im = btn("TorporSimProfImport", "Import", 70, function()
        local err
        pv, err = P.Preview(box:GetText())
        act:SetChecked(false) -- cleared every time (a cached panel kept the last tick)
        return pv and true, err
    end)
    im:SetPoint("LEFT", ex, "RIGHT", 6, 0)
    local un = btn("TorporSimProfUndo", "Undo import", 100, function() return P.Undo() end); un:SetPoint("LEFT", im, "RIGHT", 6, 0)
    note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); note:SetPoint("TOPLEFT", 20, y - 126); note:SetWidth(340); note:SetJustifyH("LEFT")
    act = CF("CheckButton", "TorporSimProfActing", f, "InterfaceOptionsCheckButtonTemplate"); act:SetPoint("TOPLEFT", 16, y - 154)
    ap = btn("TorporSimProfApply", "Apply", 70, function()
        local ok, err = P.Import(box:GetText(), { acting = act:GetChecked() and true or false })
        if ok then pv = nil; box:SetText(""); P.say("Profile imported: " .. tostring(err)) end
        return ok, not ok and err or nil
    end)
    ap:SetPoint("TOPLEFT", 20, y - 182)
    -- F217: the first-run setup again, and the snapshot it took (Home only shows while a setup is open)
    local rs = btn("TorporSimSetupRun", "Run setup again", 120, function() local Su = ns.Setup; if Su and Su.Start then return Su.Start() end; return nil, "Not loaded" end)
    rs:SetPoint("TOPLEFT", 20, y - 214)
    local rr = btn("TorporSimSetupRestore", "Restore previous setup", 160, function() local Su = ns.Setup; if Su and Su.Restore then return Su.Restore() end; return nil, "Not loaded" end)
    rr:SetPoint("LEFT", rs, "RIGHT", 6, 0)
    function P.Paint()
        rr:SetEnabled(type(A().account) == "table" and type(A().account.setupBackup) == "table")
        cur:SetText("Profile: " .. P.Current() .. "  (" .. #P.List() .. " on this account)")
        dl:SetEnabled(#P.List() > 1)
        un:SetEnabled(type(A().profileBackup) == "table")
        note:SetText(pv and P.PreviewText(pv) or "Paste a TSIM-PROF1 string and press Import to see what it holds first.")
        local t = act.Text or _G.TorporSimProfActingText
        if pv and #pv.acting > 0 then if t then t:SetText(P.ActingText(pv.acting)) end; act:Show() else act:Hide() end
        ap:SetEnabled(pv ~= nil)
    end
    P.Paint()
    return 250
end
function P.say(m) pcall(print, "|cffF0B938TorporSim:|r " .. tostring(m)) end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        f:RegisterEvent("PLAYER_LOGIN")
        f:SetScript("OnEvent", function() pcall(P.OnLogin) end)
    end)
end
return P
