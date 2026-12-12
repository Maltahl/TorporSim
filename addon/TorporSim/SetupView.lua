-- TorporSim: the Home page (F217). One page in the main window with three states, all drawn from Setup.lua's decisions:
-- idle (a short status + "Run setup again" / "Restore previous setup"), "ask" (the new-character card: same as my main, or fresh)
-- and "setup" (the first-run steps as sub-nav: Preset, Look, Parts, Summary). No new window, no reload (parts switch live).
-- Widgets come from small pools (nothing is built before the page first opens); text is laid out from measured height and tried
-- again next frame while the title still measures 0 (Setup.Relayout).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local V = {}
ns.SetupView = V
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

local STEPS = { "Preset", "Look", "Parts", "Summary" }
local state = {}

local function T() return ns.Theme end
local function Su() return ns.Setup end

local function btn(i, label, w, fn, primary, x, y)
    local b = state.btns[i]
    if not b then b = T().Button(state.pane, label, w, nil, primary); state.btns[i] = b end
    b:SetSize(w, 22); b:SetText(label); b:SetScript("OnClick", fn)
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, y); b:Show()
    return b
end
local function txt(i, text, x, y, w, c, big)
    local f = state.txts[i]
    if not f then f = T().Text(state.pane, "", c, big); state.txts[i] = f end
    f:ClearAllPoints(); f:SetPoint("TOPLEFT", x, y); f:SetWidth(w or 420); f:SetJustifyH("LEFT"); f:SetText(text); f:Show()
    return f
end
-- the drawn look preview: a small panel in the theme's colours with a sample at that look's text size
local function preview(i, look, x, y)
    local p = state.prev[i]
    if not p then
        p = T().Panel(state.pane, T().C.bg, T().C.border)
        p:SetSize(64, 22)
        p.s = p:CreateFontString(nil, "OVERLAY", "GameFontNormal"); p.s:SetPoint("CENTER")
        state.prev[i] = p
    end
    p:ClearAllPoints(); p:SetPoint("TOPLEFT", x, y)
    pcall(p.s.SetFont, p.s, _G.STANDARD_TEXT_FONT or "Fonts\\FRIZQT__.TTF", math.floor(10 * look.fontScale / 100 + 0.5), "")
    p.s:SetText("Sample"); p:Show()
end

local function hideAll()
    for _, t in ipairs({ state.btns, state.txts, state.prev }) do for _, w in pairs(t) do w:Hide() end end
end

local function paintIdle(S)
    local y = -60
    txt(1, S.IsSeen() and L["Setup is done. You can run it again; nothing changes until you press Apply."]
        or L["Welcome to TorporSim. A short setup picks what is on."], 0, y, 440, nil, true)
    btn(1, L["Run setup"], 120, function() S.Start() end, true, 0, y - 44)
    if type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.account) == "table" and _G.TorporSimDB.account.setupBackup then
        btn(2, L["Restore previous setup"], 170, function()
            local ok, err = S.Restore()
            if not ok then pcall(print, "|cffF0B938TorporSim:|r " .. tostring(err)) end
            V.Paint()
        end, false, 130, y - 44)
    end
end

local function paintAsk(S)
    local g = S.MainGuid and _G.UnitGUID and select(2, pcall(_G.UnitGUID, "player"))
    local main = g and S.MainGuid(g)
    local acc = _G.TorporSimDB and _G.TorporSimDB.account
    local mname = main and acc and acc.charName and acc.charName[main] or L["your main"]
    txt(2, L["New character"], 0, -60, 440, nil, true)
    txt(3, string.format(L["This character is new here. Use the same setup as %s, or set this one up on its own?"], mname), 0, -84, 440)
    btn(3, L["Same as my main"], 150, function() S.CopyMain(); V.Paint() end, true, 0, -130)
    btn(4, L["Set this one up"], 150, function() S.StartFresh(); V.Paint() end, false, 160, -130)
    btn(5, "X", 24, function() S.CloseAsk(); V.Paint() end, false, 320, -130)
end

local function paintSetup(S)
    local d = S.Draft()
    for i, name in ipairs(STEPS) do -- the three steps + summary as sub-nav
        btn(i, L[name], 90, function() d.step = i; V.Paint() end, d.step == i, (i - 1) * 96, -52)
    end
    local y = -86
    if d.step == 1 then
        txt(1, L["Pick a starting point"], 0, y, 440, nil, true); y = y - 24
        local row = 1
        local list = { { id = "keep", name = L["Keep mine"], desc = L["Change nothing unless you pick something."] } }
        for _, p in ipairs(S.Presets.List()) do list[#list + 1] = p end
        for _, p in ipairs(list) do
            btn(4 + row, (d.preset == p.id and "> " or "") .. p.name, 130, function() S.SetPreset(d, p.id); V.Paint() end, d.preset == p.id, 0, y)
            txt(1 + row, p.desc or "", 140, y - 4, 330, T().C.muted)
            y = y - 28; row = row + 1
        end
    elseif d.step == 2 then
        txt(1, L["Pick a look"], 0, y, 440, nil, true); y = y - 24
        local looks = { { id = "keep", name = L["Keep mine"], fontScale = tonumber(S.Get("fontScale")) or 100 } }
        for _, l in ipairs(S.Presets.Looks()) do looks[#looks + 1] = l end
        for i, l in ipairs(looks) do
            btn(4 + i, (d.look == l.id and "> " or "") .. l.name, 130, function() S.SetLook(d, l.id); V.Paint() end, d.look == l.id, 0, y)
            preview(i, l, 140, y)
            y = y - 28
        end
    elseif d.step == 3 then
        txt(1, L["Parts: on first, off below"], 0, y, 440, nil, true); y = y - 24
        local g, n = S.Groups(d), 0
        local function tiles(list, label)
            txt(2 + (label == "off" and 1 or 0), label == "on" and L["On"] or L["Off"], 0, y, 200, T().C.gold); y = y - 16
            for i, p in ipairs(list) do
                n = n + 1
                local col = (i - 1) % 2
                btn(4 + n, p.label, 200, function() S.SetPart(d, p.key, not d.parts[p.key]); V.Paint() end, d.parts[p.key], col * 206, y)
                if col == 1 or i == #list then y = y - 26 end
            end
            y = y - 6
        end
        tiles(g.on, "on"); tiles(g.off, "off")
    else
        txt(1, L["What will change"], 0, y, 440, nil, true); y = y - 24
        local sum = S.Summary(d)
        if #sum == 0 then txt(2, L["Nothing changes. Apply just closes."], 0, y, 440); y = y - 20
        else for i, s in ipairs(sum) do txt(1 + i, s.text, 0, y, 440); y = y - 16 end; y = y - 8 end
        btn(30, #sum == 0 and L["Close"] or L["Apply"], 110, function()
            local ok, err = S.Apply(d)
            if not ok then pcall(print, "|cffF0B938TorporSim:|r " .. tostring(err)) end
            V.Paint()
        end, true, 0, y - 6)
    end
    btn(100, L["Skip"], 60, function() S.Close("skip"); V.Paint() end, false, 380, -52)
end

function V.Paint()
    local S = Su()
    if not (state.pane and S) then return end
    hideAll()
    local st = S.State()
    if st == "ask" then paintAsk(S) elseif st == "setup" then paintSetup(S) else paintIdle(S) end
end

-- UI.lua's Home tab: build once, refresh on every show
function V.Build(pane)
    state = { pane = pane, btns = {}, txts = {}, prev = {} }
    local S = Su()
    if S then
        S.Listener = function() if state.pane and state.pane:IsShown() then V.Paint() end end
        local title = T().Heading(pane, L["Home"], 18); title:SetPoint("TOPLEFT", 0, -4)
        S.Relayout(function() return title:GetStringHeight() end, function() V.Paint() end)
        V.HookEscape(ns.UI and ns.UI.frame, pane)
    end
    V.Paint()
end
function V.Refresh() V.Paint() end
function V.Buttons() return state.btns or {} end
function V.Pane() return state.pane end
-- Escape: the window's own handler (Theme.EscClose) hides the window first; our hook runs after it. It closes the setup only when
-- that Escape really closed the window while Home was the open page (not in combat, where EscClose does nothing).
function V.HookEscape(f, pane)
    local S = Su()
    if not (f and f.HookScript and S) then return end
    f:HookScript("OnKeyDown", function(self, key)
        if key ~= "ESCAPE" or not pane:IsShown() or not S.State() then return end
        if _G.InCombatLockdown and _G.InCombatLockdown() then return end
        if self:IsShown() then return end
        S.OnEscape()
    end)
end
