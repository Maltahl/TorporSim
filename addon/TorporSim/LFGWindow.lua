-- TorporSim: the Group Finder window (F316). A plain frame (not a UI panel: opens and closes in combat and on Escape) with three panes,
-- Browse / Your group / Post, that replaces Blizzard's group finder (LFGParentFrame) through Swap.lua (F306): its OnShow post-hook
-- closes theirs with HideUIPanel out of combat (never in combat) and opens ours. We never show, embed or drive Blizzard's finder panels
-- from code (they are secure); the one exception is our own "Create listing" button, which reopens it on its Create Listing tab (the
-- player's click) and hands back to us when the post click is answered by LFG_LIST_ACTIVE_ENTRY_UPDATE within 15 s.
-- Browse is the GuildChat Groups view (GC.BuildGroups): one code path, two hosts. Your group lists F197 applicants (LFGCards.lua).
-- Toggle back: Settings > Windows "Use Blizzard's group finder", the header switch button, `/tsim lfg blizzard` (and `ours`).
-- In Blizzard mode LFGCards decorates Blizzard's own rows (its LFGBrowseSearchEntry_Update post-hook); a small side tab on
-- Blizzard's finder opens ours. C_LFGList info may be secret in lockdown: the cards keep their last list (stale), Apply and Invite stay clicks.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.LFGWindow = W

W.KEY, W.FRAME = "lfg", "LFGParentFrame"
W.PANES = { "browse", "group", "post" }
W.WAIT = 15 -- seconds the hand-off waits for LFG_LIST_ACTIVE_ENTRY_UPDATE after the post click
W.pane = "browse"
local WIDTH, HEIGHT = 600, 440

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function now() return tonumber(pc(_G.GetTime)) or os.time() end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function paneOk(p) for _, n in ipairs(W.PANES) do if n == p then return true end end return false end

---------------------------------------------------------------- Create Listing hand-off
local H = { at = nil }
W.HandOff = H
function H.Begin()
    H.at = now()
    local after = _G.C_Timer and _G.C_Timer.After
    local mine = H.at
    if after then pcall(after, W.WAIT + 0.5, function() if H.at == mine then H.at = nil; W.SetStatus("") end end) end
    W.SetStatus(L["Waiting for the game to list your group..."])
end
function H.waiting() return H.at ~= nil and now() - H.at <= W.WAIT end
-- the answer to our post click: take over (Your group), or ignore a late one
function H.Answer()
    local ok = H.waiting()
    H.at = nil
    if not ok then return false end
    W.pane = "group"
    if ns.Swap and ns.Swap.UseBlizzard(W.KEY) then ns.Swap.Switch(W.KEY) end -- ours again; Swap waits for the end of combat itself
    W.SetStatus(L["Your group is listed."])
    W.Refresh()
    return true
end
local hooked = setmetatable({}, { __mode = "k" })
-- post-hook on Blizzard's post button (HookScript only: their script is never replaced)
function W.HookPostButton(btn)
    if type(btn) ~= "table" or hooked[btn] or type(btn.HookScript) ~= "function" then return false end
    hooked[btn] = true
    btn:HookScript("OnClick", function() H.Begin() end)
    return true
end
-- the button's frame names on the Forever client are a probe question (P-LFG-5): try the known paths, ignore a miss
function W.FindPostButton()
    local lf = _G.LFGListFrame
    local b = type(lf) == "table" and type(lf.EntryCreation) == "table" and lf.EntryCreation.ListGroupButton
    return b or _G.LFGListEntryCreationListGroupButton
end

---------------------------------------------------------------- state the panes draw
function W.Notice() return ns.LFGCards and ns.LFGCards.Notice and ns.LFGCards.Notice() or nil end
function W.SetStatus(t) if W.status then pc(W.status.SetText, W.status, t or "") end end

-- one command word for the slash entry and John: blizzard | ours | open | browse | group | post
function W.Command(rest)
    local w = tostring(rest or ""):match("^%s*(%a*)"):lower()
    local S = ns.Swap
    if w == "blizzard" then
        if S then S.SetUseBlizzard(W.KEY, true) end
        return say(L["Group finder: the game's window. /tsim lfg ours switches back."])
    elseif w == "ours" then
        if S then S.SetUseBlizzard(W.KEY, false) end
        return say(L["Group finder: TorporSim's window."])
    elseif w == "" or w == "open" then return W.Open()
    elseif paneOk(w) then return W.Open(w)
    end
    return say(L["/tsim lfg [open|browse|group|post|blizzard|ours]"])
end

---------------------------------------------------------------- the window
local win, panes, tabs = nil, {}, {}
local function showPane()
    for _, n in ipairs(W.PANES) do
        if panes[n] then panes[n]:SetShown(n == W.pane) end
        if tabs[n] and tabs[n].SetEnabled then tabs[n]:SetEnabled(n ~= W.pane) end
    end
end
function W.IsShown() return win ~= nil and win:IsShown() end
function W.Refresh()
    if not W.IsShown() then return end
    local GC = ns.GuildChat
    if W.pane == "browse" and GC and GC.RefreshGroups then GC.RefreshGroups() end
    if W.pane == "group" and W.glist then
        W.rows = ns.LFGCards and ns.LFGCards.Applicants() or {}
        W.glist.update(#W.rows)
        W.ghead:SetText(#W.rows > 0 and string.format(L["Applicants: %.0f (best score first)"], #W.rows) or L["No applicants yet. List your group on the Post pane."])
    end
    local n = W.Notice()
    if n and W.pane ~= "post" then W.SetStatus(n) end
end

local function build()
    local T, P, GC, C = ns.Theme, ns.Panels, ns.GuildChat, ns.LFGCards
    local f = T.Panel(_G.UIParent, T.C.bg, T.C.border)
    _G.TorporSimGroupFinder = f
    f:SetSize(WIDTH, HEIGHT); f:SetFrameStrata("HIGH"); f:SetClampedToScreen(true)
    f:SetPoint("TOPLEFT", 16, -116)
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    local h = T.Heading(f, L["Group Finder"]); h:SetPoint("TOPLEFT", 12, -12)
    local x = T.Button(f, "x", 22, function() f:Hide() end); x:SetPoint("TOPRIGHT", -8, -8); x.tip = L["Close"]
    local sw = T.Button(f, L["Blizzard's finder"], 110, function() if ns.Swap then ns.Swap.Switch(W.KEY) end end)
    sw:SetPoint("RIGHT", x, "LEFT", -6, 0); sw.tip = L["Open the game's group finder instead (this visit only)"]
    for i, n in ipairs(W.PANES) do
        local label = n == "browse" and L["Browse"] or (n == "group" and L["Your group"] or L["Post"])
        local b = T.Button(f, label, 90, function() W.pane = n; showPane(); W.Refresh() end)
        b:SetPoint("TOPLEFT", 12 + (i - 1) * 96, -40); tabs[n] = b
    end
    W.status = T.Text(f, "", T.C.muted); W.status:SetPoint("BOTTOMLEFT", 12, 8); W.status:SetPoint("BOTTOMRIGHT", -12, 8)
    W.status:SetJustifyH("LEFT"); W.status:SetWordWrap(false)
    local function pane()
        local p = _G.CreateFrame("Frame", nil, f)
        p:SetPoint("TOPLEFT", 12, -68); p:SetPoint("BOTTOMRIGHT", -12, 28)
        return p
    end
    -- Browse: the Groups view of Guild > Chat, same code (GC.BuildGroups), plus our own Search button
    panes.browse = pane()
    if GC and GC.BuildGroups then
        W.host = { body = panes.browse, noRoster = true, active = function() return W.IsShown() and W.pane == "browse" end }
        GC.BuildGroups(W.host)
        if W.host.gOn then
            local s = T.Button(W.host.gbox, L["Search board"], 90, function()
                if not (C and C.SearchClick and C.SearchClick()) then W.SetStatus(L["The board search is not available now"]) end
            end, false, 18)
            s:SetPoint("RIGHT", W.host.gOn, "LEFT", -6, 0)
            s.tip = L["Searches the game's group finder (one click, one search)"]
        end
    end
    -- Your group: applicants, best score first; click invites, right-click declines (one per click)
    panes.group = pane()
    W.ghead = T.Text(panes.group, "", T.C.gold); W.ghead:SetPoint("TOPLEFT", 0, -3)
    if P and P.NewList then
        local lf = _G.CreateFrame("Frame", nil, panes.group)
        lf:SetPoint("TOPLEFT", 0, -24); lf:SetPoint("BOTTOMRIGHT", 0, 0)
        W.glist = P.NewList(lf, "TorporSimGroupFinderApplicants", 12, 22, function(p)
            local r = T.Row(p, 22)
            r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            r:SetScript("OnClick", function(self, btn)
                local m = self.m
                if not (m and C) then return end
                local ok, why
                if btn == "RightButton" then ok, why = C.Decline(m.id) else ok, why = C.Invite(m.id) end
                W.SetStatus(ok and (btn == "RightButton" and L["Declined"] or L["Invited"]) or tostring(why))
                W.Refresh()
            end)
            return r
        end, function(r, i)
            local m = W.rows[i]
            r.m = m
            r.name:SetText(C.Line(m)); r.sub:SetText(""); r.val:SetText(m.state == "invited" and L["Invited"] or "")
            r.tip = { C.Label(m), L["Click: invite (one per click). Right-click: decline."] }
        end, 0, 0, WIDTH - 40).fill(22, 0)
    end
    -- Post: Blizzard's own Create Listing tab does the listing; we take over after its post click
    panes.post = pane()
    local t = T.Text(panes.post, L["Listing a group uses the game's own Create Listing tab. Click below, press its post button, and this window takes over with Your group."], T.C.text)
    t:SetPoint("TOPLEFT", 0, -4); t:SetPoint("RIGHT", panes.post, "RIGHT", 0, 0); t:SetJustifyH("LEFT"); t:SetWordWrap(true)
    local cl = T.Button(panes.post, L["Create listing"], 130, function() W.StartPost() end, true)
    cl:SetPoint("TOPLEFT", 0, -64)
    cl.tip = L["Opens the game's group finder (this visit only). It may need a click on one of its tabs afterwards."]
    f:SetScript("OnShow", function() showPane(); W.Refresh() end)
    T.EscClose(f)
    win = f
    return f
end

function W.Open(pane)
    if not (_G.CreateFrame and ns.Theme and ns.Theme.Panel) then return false end
    if paneOk(pane) then W.pane = pane end
    if not win then build() end
    win:Show(); showPane(); W.Refresh()
    if ns.GuildChat and ns.GuildChat.GroupsTick then pcall(ns.GuildChat.GroupsTick) end -- the 30 s sweep for the window host too
    return true
end
-- the swap helper closes ours (switch to Blizzard's): not our own close path, so no Restore
function W.Close()
    if not win then return end
    W.swapping = true; win:Hide(); W.swapping = false
end
-- the Post pane's button (a player's click): the game's finder, then H.Begin from its post-button hook
function W.StartPost()
    if combat() then return say(L["Not in combat"]) end
    if ns.Swap and not ns.Swap.UseBlizzard(W.KEY) then ns.Swap.Switch(W.KEY) end
    W.HookBlizzard()
end

---------------------------------------------------------------- Blizzard's finder: side tab + post-button hook (our own child frames)
local sideTab
function W.HookBlizzard()
    W.HookPostButton(W.FindPostButton())
    local f = _G[W.FRAME]
    if sideTab or type(f) ~= "table" or not _G.CreateFrame then return end
    local ok, b = pcall(_G.CreateFrame, "Button", nil, f)
    if not ok or type(b) ~= "table" then return end
    sideTab = b
    pc(b.SetSize, b, 90, 24); pc(b.SetPoint, b, "TOPLEFT", f, "TOPRIGHT", 2, -40)
    local fs = pc(b.CreateFontString, b, nil, "OVERLAY", "GameFontNormalSmall")
    if fs then pc(fs.SetPoint, fs, "CENTER"); pc(fs.SetText, fs, L["TorporSim"]) end
    pc(b.SetScript, b, "OnClick", function() W.Open() end) -- our own button: never touches their frame
end

if ns.Swap and ns.Swap.Register then
    ns.Swap.Register(W.KEY, { frame = W.FRAME, label = "group finder", mode = "hide",
        show = function() return W.Open() end, hide = function() return W.Close() end,
        tip = "In the game's finder TorporSim decorates the group rows (score, Apply) instead." })
    local f = _G[W.FRAME]
    if type(f) == "table" and type(f.HookScript) == "function" then f:HookScript("OnShow", function() pcall(W.HookBlizzard) end) end
end
if ns.LFGCards and ns.LFGCards.listeners then table.insert(ns.LFGCards.listeners, function() W.Refresh() end) end

function W.OnEvent(e, a1)
    if e == "LFG_LIST_ACTIVE_ENTRY_UPDATE" then H.Answer()
    elseif e == "ADDON_LOADED" and a1 == "Blizzard_GroupFinder_VanillaStyle" then pcall(W.HookBlizzard) end
end
if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        for _, e in ipairs({ "LFG_LIST_ACTIVE_ENTRY_UPDATE", "ADDON_LOADED" }) do pcall(ev.RegisterEvent, ev, e) end
        ev:SetScript("OnEvent", function(_, e, a1) pcall(W.OnEvent, e, a1) end)
    end)
end

---------------------------------------------------------------- John tools (F300): safe UI actions; posting and inviting stay clicks
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("lfg.window", { kind = "action", desc = "Open the TorporSim Group Finder window on a pane (browse, group, post); the player clicks Search, Invite and Post",
        args = { pane = { type = "enum", values = W.PANES } }, returns = "{ opened }",
        run = function(a) return { opened = W.Open(a.pane) and true or false } end })
    TL.Register("lfg.switch_window", { kind = "action", desc = "Switch between TorporSim's group finder and the game's for this visit",
        returns = "true", run = function() if ns.Swap then ns.Swap.Switch(W.KEY) end return true end })
end
return W
