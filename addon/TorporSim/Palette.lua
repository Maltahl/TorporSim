-- TorporSim: F069 Ctrl+K command palette / global search (spec naowh-core-small A; behaviour only). One small overlay, up to 7 results
-- over TorporSim's pages, settings, dungeons (with short aliases) and a few commands; Enter runs the hit. The index is built from what
-- the addon already declares (UI tabs, Settings.CHECKS), so it cannot drift from what the panels show. Nothing is saved; nothing
-- personal is indexed. Ctrl+K is an override binding to a hidden button, set out of combat only; the palette never opens in combat
-- and never takes the key while an edit box has focus. Also the changed-from-default count and per-setting reset (John tools).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = { MAX = 7, entries = nil }
ns.Palette = P

local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a = pcall(f, ...); if ok then return a end end

-- dungeons and the Forever raids (Onyxia, Hyjal, Barrow Deeps) with the short names players type
local DUNGEONS = {
    { "Ragefire Chasm", "rfc" }, { "Wailing Caverns", "wc" }, { "The Deadmines", "dm vc deadmines" }, { "Shadowfang Keep", "sfk" },
    { "Blackfathom Deeps", "bfd" }, { "The Stockade", "stocks stockades" }, { "Gnomeregan", "gnomer" }, { "Razorfen Kraul", "rfk" },
    { "Scarlet Monastery", "sm" }, { "Razorfen Downs", "rfd" }, { "Uldaman", "ulda" }, { "Zul'Farrak", "zf" }, { "Maraudon", "mara" },
    { "The Sunken Temple", "st atal hakkar" }, { "Blackrock Depths", "brd" }, { "Lower Blackrock Spire", "lbrs" },
    { "Upper Blackrock Spire", "ubrs" }, { "Dire Maul", "dme dmn dmw" }, { "Stratholme", "strat" }, { "Scholomance", "scholo" },
    { "Onyxia's Lair", "ony onyxia" }, { "Hyjal Summit", "hyjal" }, { "The Barrow Deeps", "barrow" },
}
-- commands: label, hidden words, function. Safe, non-protected, out of combat only (Run checks)
local COMMANDS = {
    { "Open settings", "options config preferences", function() return ns.Settings and ns.Settings.Open() end },
    { "Ask John", "help assistant", function() return ns.John and ns.John.Open() end },
    { "Open the guide window", "levelling steps", function() return ns.Guide and ns.Guide.Open() end },
}
-- old and plain names of settings: hidden search words (key -> words)
local SETTING_WORDS = { timer = "run clock medal", flightTimer = "taxi", toasts = "notifications banner", reduceMotion = "animation", tips = "newbie hints" }
P.KIND_ICON = { tab = "Interface\\Icons\\INV_Misc_Book_09", setting = "Interface\\Icons\\INV_Misc_Gear_01",
    dungeon = "Interface\\Icons\\INV_Misc_Map_01", command = "Interface\\Icons\\INV_Misc_Note_01" }

-- split into lower-case words; digits and apostrophes stay in the word (apostrophes drop: "Zul'Farrak" -> zulfarrak and zul farrak)
local function words(s, out)
    out = out or {}
    s = tostring(s or ""):lower()
    for w in s:gmatch("[%w']+") do
        out[#out + 1] = w:gsub("'", "")
        if w:find("'", 1, true) then for part in w:gmatch("[^']+") do out[#out + 1] = part end end
    end
    return out
end

function P.Add(e)
    if type(e) ~= "table" or type(e.label) ~= "string" or type(e.run) ~= "function" then return false end
    e.kind = e.kind or "command"
    e.w = words(e.label, words(e.words))
    e.hw = words(e.help)
    e.sw = words(e.scope)
    P.entries = P.entries or {}
    P.entries[#P.entries + 1] = e
    return true
end

function P.Reset() P.entries = nil end

local function uiOpen(key) return function() if not (ns.UI and ns.UI.Open) then return false end; ns.UI.Open(key); return true end end

function P.Build()
    P.entries = {}
    local U = ns.UI
    for _, k in ipairs(U and U.AllTabKeys and call(U.AllTabKeys) or {}) do
        local lab = U.TabLabel and call(U.TabLabel, k)
        if type(lab) == "string" and lab ~= "" then P.Add({ kind = "tab", label = lab, scope = "pages", key = k, run = uiOpen(k) }) end
    end
    local S = ns.Settings
    for _, c in ipairs(S and S.CHECKS or {}) do
        P.Add({ kind = "setting", label = c[2], key = c[1], words = SETTING_WORDS[c[1]], scope = "settings",
            run = function() return S.Open() end })
    end
    for _, d in ipairs(DUNGEONS) do
        P.Add({ kind = "dungeon", label = d[1], words = d[2], scope = "dungeons raids",
            run = function() local JV = ns.JournalView; if JV and JV.Open then JV.Open(d[1]); return true end; return uiOpen("gdungeons")() end })
    end
    for _, c in ipairs(COMMANDS) do P.Add({ kind = "command", label = c[1], words = c[2], scope = "commands", run = c[3] }) end
    return P.entries
end

-- typed word q against target word t: 0 exact (word start), 1 loose (same first letter, letters in order, t at most twice q, q >= 3), nil no
local function wordScore(q, t, loose)
    if t:sub(1, #q) == q then return 0 end
    if not loose or #q < 3 or #q > 12 or #t > 2 * #q or t:byte(1) ~= q:byte(1) then return nil end
    local pos = 1
    for i = 2, #q do
        pos = t:find(q:sub(i, i), pos + 1, true)
        if not pos then return nil end
    end
    return 1 + (#t - #q) / 100 -- the more fully typed target first
end
local function best(q, list, loose)
    local b
    for i = 1, #list do local s = wordScore(q, list[i], loose); if s and (not b or s < b) then b = s end end
    return b
end

-- -> score (lower is better) | nil. Every typed word must hit the label/hidden words/help; scope words only narrow (never match alone)
function P.Score(qw, e)
    local total, own = 0, false
    for i = 1, #qw do
        local q = qw[i]
        local s = best(q, e.w, true)
        local h = s == nil and best(q, e.hw, false) or nil
        if s or h then own = true; total = total + (s or 1.5 + h)
        else
            local sc = best(q, e.sw, false)
            if not sc then return nil end
        end
    end
    if not own then return nil end
    return total
end

function P.Search(q)
    if not P.entries then P.Build() end
    local qw = words(q)
    if #qw == 0 then return {} end
    local hits = {}
    for i, e in ipairs(P.entries) do
        local s = P.Score(qw, e)
        if s then hits[#hits + 1] = { e = e, s = s, i = i } end
    end
    table.sort(hits, function(a, b) if a.s ~= b.s then return a.s < b.s end; return a.i < b.i end)
    local out = {}
    for i = 1, math.min(P.MAX, #hits) do out[i] = hits[i].e end
    return out
end

-- -> true | nil, why. Never in combat (a hit may open windows or settings)
function P.Run(e)
    if inCombat() then return nil, "in combat" end
    if type(e) ~= "table" or type(e.run) ~= "function" then return nil, "no entry" end
    local ok, v = pcall(e.run)
    if not ok then return nil, tostring(v) end
    return v ~= false or nil
end

---------------------------------------------------------------- changed from default, per-setting reset
function P.Changed()
    local S, keys = ns.Settings, {}
    if not S then return keys end
    for k, d in pairs(S.Defaults()) do if S.Get(k) ~= d then keys[#keys + 1] = k end end
    table.sort(keys)
    return keys
end
function P.ChangedCount() return #P.Changed() end
function P.ResetSetting(key)
    local S = ns.Settings
    local d = S and S.Defaults()[key]
    if d == nil then return false end
    S.Set(key, d)
    return true
end
function P.ResetAll() local n = 0; for _, k in ipairs(P.Changed()) do if P.ResetSetting(k) then n = n + 1 end end; return n end

---------------------------------------------------------------- key guard and overlay
-- false while typing in an edit box, in combat, or when the player turned the palette off
function P.KeyAllowed()
    if inCombat() then return false end
    if ns.Settings and ns.Settings.Get("palette") == false then return false end
    local f = call(_G.GetCurrentKeyBoardFocus)
    if type(f) == "table" and call(f.GetObjectType, f) == "EditBox" then return false end
    return true
end

local rows = {}
local function paint()
    local f = P.frame
    if not f then return end
    for i = 1, P.MAX do
        local r, e = rows[i], P.hits and P.hits[i]
        if e then
            r.icon:SetTexture(P.KIND_ICON[e.kind]); r.text:SetText(e.label)
            r.tag:SetText(e.kind == "setting" and "Settings" or e.kind == "tab" and "Page" or e.kind == "dungeon" and "Dungeons & Raids" or "Command")
            r.sel:SetShown(i == P.sel); r:Show()
        else r:Hide() end
    end
end
local function runSel()
    local e = P.hits and P.hits[P.sel or 1]
    if not e then return end
    P.running = true
    if P.frame then P.frame:Hide() end
    local ok, why = P.Run(e)
    P.running = false
    if not ok and why == "in combat" then pcall(print, "|cffF0B938TorporSim:|r the palette waits until combat ends") end
end
local function build()
    if P.frame then return P.frame end
    local T = ns.Theme
    if not (T and _G.CreateFrame and _G.UIParent) then return nil end
    local f = T.Panel(_G.UIParent, T.C.panel, T.C.gold)
    f:SetSize(420, 40 + 28 * P.MAX); f:SetPoint("TOP", _G.UIParent, "TOP", 0, -140); f:SetFrameStrata("DIALOG"); f:Hide()
    local eb = _G.CreateFrame("EditBox", nil, f, "InputBoxTemplate")
    eb:SetSize(390, 22); eb:SetPoint("TOP", 0, -10); eb:SetAutoFocus(false); eb:SetMaxLetters(40)
    eb:SetScript("OnTextChanged", function(self) P.hits = P.Search(self:GetText()); P.sel = 1; paint() end)
    eb:SetScript("OnEscapePressed", function() f:Hide() end)
    eb:SetScript("OnEditFocusLost", function() if not P.running then f:Hide() end end) -- clicking away closes it
    eb:SetScript("OnEnterPressed", runSel)
    eb:SetScript("OnKeyDown", function(_, k)
        if k == "DOWN" and P.hits and #P.hits > 0 then P.sel = (P.sel or 1) % #P.hits + 1; paint()
        elseif k == "UP" and P.hits and #P.hits > 0 then P.sel = ((P.sel or 1) - 2) % #P.hits + 1; paint() end
    end)
    f.edit = eb
    for i = 1, P.MAX do
        local r = _G.CreateFrame("Button", nil, f)
        r:SetSize(400, 26); r:SetPoint("TOPLEFT", 10, -38 - 28 * (i - 1))
        r.sel = T.Fill(r, T.C.panel2, "BACKGROUND"); r.sel:SetAllPoints(); r.sel:Hide()
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(22, 22); r.icon:SetPoint("LEFT", 2, 0)
        r.text = T.Text(r, "", T.C.text); r.text:SetPoint("LEFT", r.icon, "RIGHT", 6, 0); r.text:SetPoint("RIGHT", -110, 0); r.text:SetWordWrap(false); r.text:SetJustifyH("LEFT")
        r.tag = T.Text(r, "", T.C.muted); r.tag:SetPoint("RIGHT", -4, 0)
        r:SetScript("OnClick", function() P.sel = i; runSel() end) -- a click is its own hardware event
        rows[i] = r
    end
    P.frame = f
    return f
end

function P.Open()
    if inCombat() then return false end
    P.Reset()
    local f = build()
    if not f then return false end
    P.hits, P.sel = {}, 1
    f.edit:SetText(""); paint(); f:Show(); f.edit:SetFocus()
    return true
end
function P.Toggle()
    if P.frame and P.frame:IsShown() then P.frame:Hide(); return true end
    return P.Open()
end

-- Ctrl+K: an override binding on a hidden button, set out of combat (override bindings are protected in combat); the click re-checks the guard
function P.Bind()
    if inCombat() or not _G.CreateFrame or not _G.SetOverrideBindingClick then return false end
    if not P.btn then
        P.btn = _G.CreateFrame("Button", "TorporSimPaletteButton", _G.UIParent)
        P.btn:SetScript("OnClick", function() if P.KeyAllowed() then P.Toggle() end end)
    end
    if ns.Settings and ns.Settings.Get("palette") == false then
        if _G.ClearOverrideBindings then pcall(_G.ClearOverrideBindings, P.btn) end
        return false
    end
    return pcall(_G.SetOverrideBindingClick, P.btn, false, "CTRL-K", "TorporSimPaletteButton") and true or false
end
if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED" }) do pcall(ev.RegisterEvent, ev, e) end
        ev:SetScript("OnEvent", function() pcall(P.Bind) end)
        P.events = ev
    end)
end

return P
