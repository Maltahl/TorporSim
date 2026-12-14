-- TorporSim: click-cast on our own unit frames (F319) and raid frames (F320) (F321).
-- A binding is a mouse button + modifiers -> a spell, a macro, or a plain action (target, unit menu, focus), written as the secure
-- button attributes "<alt-ctrl-shift->type<N>" + "spell<N>" / "macrotext<N>" on every unit button. Attributes are never changed in
-- combat: a change made then is queued and applied on PLAYER_REGEN_ENABLED. The cast itself is always the player's own click.
-- Blizzard's frames are not ours: Settings only opens the game's own Click Casting window for those. C_ClickBindings.ExecuteBinding
-- is never called (HasRestrictions on Forever). Per profile: TorporSimDB.clickcast[profile] = list of bindings. Settings >
-- Frames > Click casting; John tools (F300) at the bottom.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CC = { applied = setmetatable({}, { __mode = "k" }) }
ns.ClickCast = CC

CC.BUTTONS = { "Left", "Right", "Middle", "Button 4", "Button 5" }
CC.KINDS = { "spell", "macro", "target", "menu", "focus" }
CC.MODS = { "none", "shift", "ctrl", "alt", "shift-ctrl", "shift-alt", "ctrl-alt", "shift-ctrl-alt" }
local TYPE_OF = { spell = "spell", macro = "macro", target = "target", menu = "togglemenu", focus = "focus" }
local MAX_ROWS, UNKNOWN_ICON = 12, 134400

local function combat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function acct() if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end; return _G.TorporSimDB end
local function profile() local P = ns.Profiles; local n = P and P.Current and call(P.Current); return type(n) == "string" and n or "Default" end
local EMPTY = {}
-- read: never creates anything in the saved variables (a shared empty table when nothing is bound)
local function list()
    local c = acct().clickcast
    local l = type(c) == "table" and c[profile()]
    return type(l) == "table" and l or EMPTY
end
-- write: only Set creates the profile's list
local function listForWrite()
    local a = acct()
    if type(a.clickcast) ~= "table" then a.clickcast = {} end
    local p = profile()
    if type(a.clickcast[p]) ~= "table" then a.clickcast[p] = {} end
    return a.clickcast[p]
end

---------------------------------------------------------------- normalising
-- "shift+ctrl", "Ctrl-Shift", "" -> "ctrl-shift" in the secure handler's prefix order (alt, ctrl, shift) -> "alt-ctrl-shift" | "" | nil
function CC.NormMod(m)
    if m == nil or m == "" or m == "none" then return "" end
    if type(m) ~= "string" then return nil end
    local has = {}
    for tok in m:lower():gmatch("[^%+%-%s]+") do
        if tok ~= "alt" and tok ~= "ctrl" and tok ~= "shift" then return nil end
        has[tok] = true
    end
    local out = {}
    for _, k in ipairs({ "alt", "ctrl", "shift" }) do if has[k] then out[#out + 1] = k end end
    return table.concat(out, "-")
end
local function sameKey(b, button, mod) return b.button == button and b.mod == mod end

local function spellName(id)
    local C = _G.C_Spell
    local n = C and call(C.GetSpellName, id) or call(_G.GetSpellInfo, id)
    return type(n) == "string" and n ~= "" and n or nil
end
local function spellId(name)
    local C = _G.C_Spell
    local i = C and call(C.GetSpellInfo, name)
    return type(i) == "table" and tonumber(i.spellID) or nil
end

-- the picture shown wherever a binding shows: the spell's own icon, or the question mark
function CC.Icon(b)
    if type(b) ~= "table" or b.kind ~= "spell" then return UNKNOWN_ICON end
    local C = _G.C_Spell
    local t = C and call(C.GetSpellTexture, b.id or b.spell) or call(_G.GetSpellTexture, b.id or b.spell)
    if not t and C then local i = call(C.GetSpellInfo, b.id or b.spell); t = type(i) == "table" and i.iconID or nil end
    return t or UNKNOWN_ICON
end
function CC.Label(b)
    local m = b.mod ~= "" and (b.mod:gsub("^%l", string.upper):gsub("%-(%l)", function(c) return " + " .. c:upper() end) .. " + ") or ""
    local what = b.kind == "spell" and b.spell or b.kind == "macro" and "macro" or b.kind == "menu" and "unit menu" or b.kind
    return m .. (CC.BUTTONS[b.button] or "?") .. ": " .. tostring(what)
end

---------------------------------------------------------------- the attributes (out of combat only)
local function frames()
    local out = {}
    local UF, RF = ns.UnitFrames, ns.RaidFrames
    if UF and UF.frames then for _, f in pairs(UF.frames) do out[#out + 1] = f end end
    if RF and RF.buttons then for _, f in ipairs(RF.buttons) do out[#out + 1] = f end end
    return out
end
local function keysOf(b)
    local p, n = (b.mod ~= "" and (b.mod .. "-") or ""), tostring(b.button)
    local k = { [p .. "type" .. n] = TYPE_OF[b.kind] }
    if b.kind == "spell" then k[p .. "spell" .. n] = b.spell elseif b.kind == "macro" then k[p .. "macrotext" .. n] = b.macro end
    return k
end
-- -> "applied" | "queued"
function CC.Apply()
    if combat() then CC.pending = true; return "queued" end
    CC.pending = nil
    for _, f in ipairs(frames()) do
        local old = CC.applied[f]
        if old then for k in pairs(old) do f:SetAttribute(k, nil) end end
        local mine = {}
        for _, b in ipairs(list()) do for k, v in pairs(keysOf(b)) do f:SetAttribute(k, v); mine[k] = true end end
        CC.applied[f] = mine
    end
    CC.Paint()
    return "applied"
end
function CC.Pending() return CC.pending == true end
function CC.List() return list() end

-- b = { button = 1..5, mod, kind, spell | macro } -> "applied" | "queued" | false, why
function CC.Set(a)
    if type(a) ~= "table" then return false, "no binding" end
    local button, mod, kind = tonumber(a.button), CC.NormMod(a.mod), a.kind
    if not (button and button >= 1 and button <= 5 and button % 1 == 0) then return false, "button 1 to 5" end
    if not mod then return false, "modifier: shift, ctrl, alt or a mix" end
    if not TYPE_OF[kind] then return false, "kind: " .. table.concat(CC.KINDS, ", ") end
    local b = { button = button, mod = mod, kind = kind }
    if kind == "spell" then
        local s = type(a.spell) == "string" and a.spell:match("^%s*(.-)%s*$") or tonumber(a.spell)
        if s == "" or s == nil then return false, "spell name or id" end
        if tonumber(s) then b.id = tonumber(s); b.spell = spellName(b.id) else b.spell = s; b.id = spellId(s) end
        if not b.spell then return false, "unknown spell id" end
    elseif kind == "macro" then
        if type(a.macro) ~= "string" or a.macro:match("^%s*$") then return false, "macro text" end
        if #a.macro > 255 then return false, "macro over 255 characters" end
        b.macro = a.macro
    end
    local l = listForWrite()
    for i = #l, 1, -1 do if sameKey(l[i], button, mod) then table.remove(l, i) end end
    if #l >= 60 then return false, "too many bindings" end
    l[#l + 1] = b
    local warn = kind == "spell" and not b.id and ("Saved, but no spell named \"" .. tostring(b.spell) .. "\" was found: check the spelling.") or nil
    return CC.Apply(), warn
end
function CC.Remove(button, mod)
    mod = CC.NormMod(mod); button = tonumber(button)
    if not (mod and button) then return false, "no such binding" end
    local l, hit = list(), false
    for i = #l, 1, -1 do if sameKey(l[i], button, mod) then table.remove(l, i); hit = true end end
    if not hit then return false, "no such binding" end
    return CC.Apply()
end

-- Blizzard's frames: the game's own Click Casting window (we only show it; never ExecuteBinding). In combat the show is
-- blocked, so the open waits for PLAYER_REGEN_ENABLED and returns false now.
function CC.OpenGameUI()
    local AO = _G.C_AddOns
    local load = AO and AO.LoadAddOn or _G.LoadAddOn
    if not _G.ClickBindingFrame then call(load, "Blizzard_ClickBindingUI") end
    local f = _G.ClickBindingFrame
    if not f then return false end
    if combat() then CC.pendingOpen = true; return false end
    if type(_G.ShowUIPanel) == "function" and pcall(_G.ShowUIPanel, f) then return true end
    return pcall(f.Show, f) and true or false
end

function CC.OnEvent(e)
    if e == "PLAYER_LOGIN" or e == "PLAYER_ENTERING_WORLD" then CC.Apply()
    elseif e == "PLAYER_REGEN_ENABLED" then
        if CC.pendingOpen then CC.pendingOpen = nil; CC.OpenGameUI() end
        if CC.pending then CC.Apply() end
    end
end
if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) CC.OnEvent(e) end)
        CC.eventFrame = f
    end)
end

---------------------------------------------------------------- Settings > Frames > Click casting (no extra window)
local ED = { button = 1, mod = 1, kind = 1 }
function CC.Paint()
    local r = CC.rows
    if not r then return end
    local l = list()
    for i = 1, MAX_ROWS do
        local row, b = r[i], l[i]
        if b then
            row.icon:SetTexture(CC.Icon(b)); row.text:SetText(CC.Label(b)); row.icon:Show(); row.text:Show(); if row.rm then row.rm:Show() end
        else row.icon:Hide(); row.text:Hide(); if row.rm then row.rm:Hide() end end
    end
    if CC.note then
        CC.note:SetText(#l > MAX_ROWS and ("Showing the first " .. MAX_ROWS .. " of " .. #l .. ".") or (#l == 0 and "No bindings yet: left click targets, right click opens the unit menu." or ""))
    end
    if CC.status then CC.status:SetText(CC.pending and "Waiting for combat to end..." or (CC.msg or "")) end
end

function CC.SettingsRows(parent, y)
    local Tm = ns.Theme
    local h = parent:CreateFontString(nil, "ARTWORK", "GameFontNormal")
    h:SetPoint("TOPLEFT", 16, y - 10); h:SetText("Frames > Click casting")
    local info = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    info:SetPoint("TOPLEFT", 32, y - 32); info:SetWidth(320); info:SetJustifyH("LEFT")
    info:SetText("A click on TorporSim unit and raid frames casts a spell or runs a macro. Changes wait until combat ends.")
    local dy = y - 62
    CC.rows = {}
    for i = 1, MAX_ROWS do
        local row = {}
        row.icon = parent:CreateTexture(nil, "ARTWORK"); row.icon:SetSize(18, 18); row.icon:SetPoint("TOPLEFT", 32, dy)
        row.text = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); row.text:SetPoint("LEFT", row.icon, "RIGHT", 6, 0)
        row.text:SetWidth(210); row.text:SetJustifyH("LEFT")
        if Tm and Tm.Button then
            row.rm = Tm.Button(parent, "Remove", 60, function() local b = list()[i]; if b then CC.Result(CC.Remove(b.button, b.mod)) end end, false, 18)
            row.rm:SetPoint("LEFT", row.text, "RIGHT", 6, 0)
        end
        CC.rows[i] = row; dy = dy - 20
    end
    CC.note = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); CC.note:SetPoint("TOPLEFT", 32, dy); dy = dy - 20
    if Tm and Tm.Button then
        local function cycler(key, items, label, x, w)
            local b
            b = Tm.Button(parent, label(items[ED[key]]), w, function() ED[key] = ED[key] % #items + 1; b:SetText(label(items[ED[key]])) end)
            b:SetPoint("TOPLEFT", x, dy)
            return b
        end
        local function cap(s) return (s:gsub("^%l", string.upper)) end
        cycler("button", CC.BUTTONS, function(s) return s end, 32, 80)
        cycler("mod", CC.MODS, function(s) return s == "none" and "No modifier" or cap(s) end, 118, 110)
        cycler("kind", CC.KINDS, function(s) return cap(s) end, 234, 70)
        dy = dy - 28
        local eb = _G.CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
        eb:SetSize(220, 20); eb:SetPoint("TOPLEFT", 38, dy); eb:SetAutoFocus(false); eb:SetMaxLetters(255)
        CC.edit = eb
        local add = Tm.Button(parent, "Add", 60, function()
            local kind, text = CC.KINDS[ED.kind], eb:GetText()
            CC.Result(CC.Set({ button = ED.button, mod = CC.MODS[ED.mod], kind = kind, spell = text, macro = text }))
        end, true)
        add:SetPoint("LEFT", eb, "RIGHT", 10, 0)
        add.tip = "Spell name or id (or macro text for Macro; ignored for Target, Menu, Focus). Replaces the same button and modifier."
        dy = dy - 28
        CC.status = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); CC.status:SetPoint("TOPLEFT", 32, dy); dy = dy - 20
        local openBtn = Tm.Button(parent, "Open the game's Click Casting", 200, function()
            if not CC.OpenGameUI() then say("The game's Click Casting window is not available here; in combat it opens when combat ends.") end
        end)
        openBtn:SetPoint("TOPLEFT", 32, dy)
        openBtn.tip = "For Blizzard's own frames. Opens the game's window; nothing is bound from here."
        dy = dy - 32
    end
    CC.Paint()
    return y - dy
end
function CC.Result(r, why)
    if r == false then CC.msg = tostring(why or "not saved"); say(CC.msg)
    elseif r and why then CC.msg = tostring(why); say(CC.msg)
    else CC.msg = "" end
    CC.Paint()
end

---------------------------------------------------------------- John tools (F300): bindings only; the click stays the player's
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("clickcast.list", { kind = "read", desc = "Click-cast bindings on TorporSim unit and raid frames (this profile)",
        returns = "{ bindings = { { button, mod, kind, spell, macro } }, pending }",
        run = function()
            local out = {}
            for i, b in ipairs(list()) do out[i] = { button = b.button, mod = b.mod, kind = b.kind, spell = b.spell, macro = b.macro } end
            return { bindings = out, pending = CC.Pending() }
        end })
    Tools.Register("clickcast.set", { kind = "action", desc = "Bind a mouse button (+ modifiers) on our frames to a spell, macro or action (after combat when in combat)",
        args = { button = { type = "number", req = true, min = 1, max = 5 }, mod = { type = "enum", req = true, values = CC.MODS },
            kind = { type = "enum", req = true, values = CC.KINDS }, spell = { type = "string", max = 80 }, macro = { type = "string", max = 255 } },
        returns = "applied | queued",
        run = function(a) local r, why = CC.Set(a); if not r then error(why or "not saved", 0) end; return r end })
    Tools.Register("clickcast.remove", { kind = "action", desc = "Remove a click-cast binding",
        args = { button = { type = "number", req = true, min = 1, max = 5 }, mod = { type = "enum", req = true, values = CC.MODS } },
        returns = "applied | queued",
        run = function(a) local r, why = CC.Remove(a.button, a.mod); if not r then error(why or "no such binding", 0) end; return r end })
    -- 4.22.1 review: in combat OpenGameUI queues and returns false — report "queued" like clickcast.set/remove
    -- instead of erroring "not available" (the settings button says the window opens when combat ends)
    Tools.Register("clickcast.open_game_ui", { kind = "action", desc = "Open the game's own Click Casting window (for Blizzard's frames; after combat when in combat)",
        returns = "true | queued",
        run = function() if not CC.OpenGameUI() then if CC.pendingOpen then return "queued" end; error("the game's Click Casting window is not available", 0) end; return true end })
end

return CC
