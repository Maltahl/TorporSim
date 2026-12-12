-- TorporSim: friends list (F404). Replaces FriendsFrame's friends list through the swap helper (F306: "Use Blizzard's friends list"
-- in Settings > Windows, a one-click "Blizzard's list" button here). Groups in order: in-game character friends (C_FriendList),
-- Battle.net favourites, other Real ID friends, BattleTag-only friends; online first in each. Every Battle.net friend shows (the
-- game's list hides non-favourites today). Whisper and invite only from the player's click, never in combat. Nothing is saved but
-- which groups are collapsed; names, notes and real names never leave this window (John gets counts only).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local F = {}
ns.FriendsList = F

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function str(v) return type(v) == "string" and v ~= "" and v or nil end
local function combat() return pc(_G.InCombatLockdown) and true or false end
-- "First Surname" -> "First-Surname", the client's name form for tells and invites (Raid.lua, RaidHelp.lua)
local function clientName(n) return (tostring(n or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub(" ", "-")) end
local function now() return tonumber(pc(_G.time)) or os.time() end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.friends) ~= "table" then d.friends = {} end
    if type(d.friends.collapsed) ~= "table" then d.friends.collapsed = {} end
    return d.friends
end

F.GROUPS = { { "chars", L["Characters"] }, { "fav", L["Favourites"] }, { "realid", L["Real ID"] }, { "tag", L["BattleTag"] } }
F.MAX_BN = 500 -- ponytail: walk cap when BNGetNumFriends is missing; Battle.net allows fewer friends than this

-- localized class name ("Mage") -> token ("MAGE"); English or unknown names upper-cased
local function token(name)
    if not str(name) then return nil end
    for _, t in ipairs({ _G.LOCALIZED_CLASS_NAMES_MALE, _G.LOCALIZED_CLASS_NAMES_FEMALE }) do
        if type(t) == "table" then for k, v in pairs(t) do if v == name then return k end end end
    end
    return (name:upper():gsub("%s", ""))
end

local function charEntry(c)
    return { kind = "char", name = str(c.name) or "?", online = c.connected and true or false, class = token(c.className),
        level = tonumber(c.level), zone = str(c.area), note = str(c.notes), afk = c.afk, dnd = c.dnd }
end

local function bnEntry(a)
    local g = type(a.gameAccountInfo) == "table" and a.gameAccountInfo or {}
    local online = g.isOnline and true or false
    local e = { kind = "bn", account = str(a.accountName) or str(a.battleTag) or "?", tag = str(a.battleTag), online = online, note = str(a.note),
        last = tonumber(a.lastOnlineTime), fav = a.isFavorite and true or false, btag = a.isBattleTagFriend and true or false,
        program = online and str(g.clientProgram) or nil, afk = a.isAFK or g.isGameAFK, dnd = a.isDND }
    if online and g.clientProgram == "WoW" then
        e.char, e.realm, e.faction = str(g.characterName), str(g.realmDisplayName) or str(g.realmName), str(g.factionName)
        e.class, e.level, e.zone, e.gameID = str(g.classFilename) or token(g.className), tonumber(g.characterLevel), str(g.areaName), g.gameAccountID
        e.ours = g.wowProjectID ~= nil and g.wowProjectID == _G.WOW_PROJECT_ID
    end
    e.name = e.account
    return e
end

local function before(a, b)
    if a.online ~= b.online then return a.online end
    return tostring(a.name):lower() < tostring(b.name):lower()
end

-- -> { { key, label, list = { entry }, online = n } } in F.GROUPS order
function F.Collect()
    local by, out = {}, {}
    for _, g in ipairs(F.GROUPS) do by[g[1]] = { key = g[1], label = g[2], list = {}, online = 0 }; out[#out + 1] = by[g[1]] end
    local C = _G.C_FriendList
    if C and C.GetFriendInfoByIndex then
        for i = 1, tonumber(pc(C.GetNumFriends)) or 0 do
            local c = pc(C.GetFriendInfoByIndex, i)
            if type(c) == "table" then table.insert(by.chars.list, charEntry(c)) end
        end
    end
    local B = _G.C_BattleNet
    if B and B.GetFriendAccountInfo then
        local n = tonumber(pc(_G.BNGetNumFriends))
        for i = 1, n or F.MAX_BN do
            local a = pc(B.GetFriendAccountInfo, i)
            if type(a) == "table" then
                local e = bnEntry(a)
                table.insert(by[e.fav and "fav" or (e.btag and "tag" or "realid")].list, e)
            elseif not n then break end -- no count: the first gap ends the walk
        end
    end
    for _, g in ipairs(out) do
        table.sort(g.list, before)
        for _, e in ipairs(g.list) do if e.online then g.online = g.online + 1 end end
    end
    return out
end

function F.Ago(t)
    local s = now() - (tonumber(t) or 0)
    if not t or t <= 0 or s < 0 then return nil end
    if s < 3600 then return string.format(L["%.0fm ago"], math.max(1, math.floor(s / 60))) end
    if s < 86400 then return string.format(L["%.0fh ago"], math.floor(s / 3600)) end
    return string.format(L["%.0fd ago"], math.floor(s / 86400))
end

local PROGRAM = { App = "Battle.net", BSAp = "Battle.net", WoW = "WoW" }
-- the muted second line: game + realm + faction, zone, note; offline: last online
function F.Detail(e)
    local p = {}
    local function add(v) if v then p[#p + 1] = v end end
    if not e.online then add(e.last and (L["Last online"] .. " " .. (F.Ago(e.last) or "?")) or L["Offline"])
    elseif e.kind == "bn" then
        if e.char then add(e.ours and L["WoW Forever"] or L["WoW"]); add(e.realm); add(e.faction); add(e.zone)
        else add(PROGRAM[e.program or ""] or e.program) end
    else add(e.zone) end
    add(e.note)
    return table.concat(p, " - ")
end

local function hay(e)
    return table.concat({ e.name or "", e.char or "", e.tag or "", e.zone or "", e.note or "", e.realm or "" }, "\0"):lower()
end
-- flat rows for the list: a header per group ("Characters (1/2)", collapsed or not), then its friends matching the search.
-- A group with no friends (or none matching the search) has no header; an empty list gets one row that says why.
function F.Rows(groups, query, collapsed)
    local q = tostring(query or ""):lower()
    local rows = {}
    for _, g in ipairs(groups) do
        local shut = collapsed[g.key] and q == "" -- a search opens every group
        local hits = {}
        for _, e in ipairs(g.list) do
            if q == "" or hay(e):find(q, 1, true) then hits[#hits + 1] = { e = e } end
        end
        if #hits > 0 then
            rows[#rows + 1] = { header = true, key = g.key, collapsed = collapsed[g.key] and true or false,
                text = string.format("%s (%.0f/%.0f)", g.label, g.online, #g.list) }
            if not shut then for _, r in ipairs(hits) do rows[#rows + 1] = r end end
        end
    end
    if #rows == 0 then
        rows[1] = { empty = true, text = q ~= "" and string.format(L["No friend matches '%s'"], query) or L["No friends yet: /friend Name"] }
    end
    return rows
end

---------------------------------------------------------------- actions (from a click only)
function F.Whisper(e)
    -- F420: with TorporSim Chat on, "Message" opens our DM (Battle.net friends through BN_WHISPER); else Blizzard's whisper below
    local X = ns.ChatSocial
    if X and X.OpenFriend and X.OpenFriend(e) then return true end
    if e.kind == "bn" then
        local fn = (_G.ChatFrameUtil and _G.ChatFrameUtil.SendBNetTell) or _G.ChatFrame_SendBNetTell
        return pc(fn, e.account) ~= false
    end
    local fn = (_G.ChatFrameUtil and _G.ChatFrameUtil.SendTell) or _G.ChatFrame_SendTell
    return pc(fn, clientName(e.name)) ~= false
end
function F.CanInvite(e)
    if not e.online then return false end
    return e.kind == "char" or (e.char ~= nil and e.ours == true)
end
function F.Invite(e)
    if combat() or not F.CanInvite(e) then return false end
    if e.kind == "bn" and type(_G.BNInviteFriend) == "function" and e.gameID then return pcall(_G.BNInviteFriend, e.gameID) end
    local P = _G.C_PartyInfo
    local fn = (P and P.InviteUnit) or _G.InviteUnit
    -- Forever: the surname sits in the realm slot, so a "First Surname" character gets no realm tail
    local who = e.kind == "bn" and e.char or e.name
    if e.kind == "bn" and e.realm and not who:find(" ", 1, true) then who = who .. "-" .. e.realm:gsub("%s", "") end
    return (pcall(fn, clientName(who)))
end
function F.Find(name)
    local n = tostring(name or ""):lower()
    for _, g in ipairs(F.Collect()) do
        for _, e in ipairs(g.list) do if tostring(e.name):lower() == n or (e.char and e.char:lower() == n) then return e end end
    end
end

---------------------------------------------------------------- the window (built on first show)
local T = ns.Theme
local ROW_H, W, H = 30, 380, 540
local win, rows, offset, model, groups = nil, {}, 0, {}, nil

local function menu(owner, e)
    local list = { { L["Whisper"], function() F.Whisper(e) end } }
    if F.CanInvite(e) then list[#list + 1] = { L["Invite"], function() F.Invite(e) end } end
    list[#list + 1] = { L["Use Blizzard's list"], function() if ns.Swap then ns.Swap.Switch("friends") end end }
    local MU = _G.MenuUtil
    if type(MU) == "table" and type(MU.CreateContextMenu) == "function" then
        pcall(MU.CreateContextMenu, owner, function(_, root) for _, x in ipairs(list) do root:CreateButton(x[1], x[2]) end end)
    end
end

local CLASSES = "Interface\\TargetingFrame\\UI-Classes-Circles"
local BNET = "Interface\\FriendsFrame\\Battlenet-Battleneticon"
-- fresh: read the friends again (show, list events, search); a scroll or collapse reuses the last read
local function draw(fresh)
    if not win then return end
    if fresh or not groups then groups = F.Collect() end
    model = F.Rows(groups, win.search and win.search:GetText() or "", db().collapsed)
    local on, n = 0, 0
    for _, g in ipairs(groups) do on, n = on + g.online, n + #g.list end
    win.sub:SetText(string.format(L["%.0f of %.0f online"], on, n))
    offset = math.max(0, math.min(offset, #model - #rows))
    for i, row in ipairs(rows) do
        local r = model[i + offset]
        row.data = r
        if not r then row:Hide()
        else
            row:Show(); row.invite:Hide(); row.tip = nil
            if r.empty then
                row.icon:Hide(); row.bg:Hide()
                row.name:ClearAllPoints(); row.name:SetPoint("LEFT", 8, 0)
                row.name:SetText(r.text); T.SetColor(row.name, T.C.muted)
                row.sub:SetText(""); row.val:SetText("")
            elseif r.header then
                row.icon:Hide(); row.bg:Show()
                row.name:ClearAllPoints(); row.name:SetPoint("LEFT", 8, 0)
                row.name:SetText((r.collapsed and "+ " or "- ") .. r.text); T.SetColor(row.name, T.C.gold)
                row.sub:SetText(""); row.val:SetText("")
            else
                local e = r.e
                row.icon:Show(); row.bg:Hide()
                row.name:ClearAllPoints(); row.name:SetPoint("TOPLEFT", row.icon, "TOPRIGHT", 6, 1)
                local tc = _G.CLASS_ICON_TCOORDS and e.class and _G.CLASS_ICON_TCOORDS[e.class]
                if tc then row.icon.tex:SetTexture(CLASSES); row.icon.tex:SetTexCoord(tc[1], tc[2], tc[3], tc[4])
                else row.icon.tex:SetTexture(e.kind == "bn" and BNET or "Interface\\Icons\\INV_Misc_QuestionMark"); row.icon.tex:SetTexCoord(.08, .92, .08, .92) end
                pcall(row.icon.tex.SetDesaturated, row.icon.tex, not e.online)
                local cc = e.class and T.ClassColor(e.class) or T.C.text
                local label = e.kind == "bn" and e.char and (e.name .. " (" .. T.Hex(cc, e.char) .. ")") or e.name
                row.name:SetText(label); T.SetColor(row.name, e.online and (e.kind == "char" and cc or T.C.text) or T.C.muted)
                local LL = ns.LFGLeader -- F415: a friend who whispered your group listing
                local badge = LL and LL.Badge and LL.Badge(e.char or e.name)
                row.sub:SetText(F.Detail(e) .. (badge and ("  " .. badge) or ""))
                row.val:SetText(e.level and (L["Lvl"] .. " " .. string.format("%.0f", e.level)) or "")
                if F.CanInvite(e) then row.invite:Show() end
                row.tip = { e.name, e.tag ~= e.name and e.tag or "", F.Detail(e), L["Click: whisper. Right-click: menu."] }
            end
        end
    end
end
F.Refresh = function() draw(true) end
F.rows = rows -- the pooled rows (the UI harness clicks them)

local function build()
    local f = T.Panel(_G.UIParent, T.C.bg, T.C.border)
    _G.TorporSimFriends = f
    f:SetSize(W, H); f:SetFrameStrata("HIGH"); f:SetClampedToScreen(true)
    local p = db().pos
    if type(p) == "table" and p[1] then f:SetPoint("TOPLEFT", _G.UIParent, "BOTTOMLEFT", p[1], p[2]) else f:SetPoint("TOPLEFT", 16, -116) end
    f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); db().pos = { self:GetLeft(), self:GetTop() } end)
    local h = T.Heading(f, L["Friends"]); h:SetPoint("TOPLEFT", 12, -12)
    f.sub = T.Text(f, "", T.C.muted); f.sub:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -4)
    local x = T.Button(f, "x", 22, function() f:Hide() end); x:SetPoint("TOPRIGHT", -8, -8); x.tip = L["Close"]
    local sw = T.Button(f, L["Blizzard's list"], 100, function() if ns.Swap then ns.Swap.Switch("friends") end end)
    sw:SetPoint("RIGHT", x, "LEFT", -6, 0); sw.tip = L["Open the game's friends list instead (this visit only)"]
    local ok, sb = pcall(_G.CreateFrame, "EditBox", nil, f, "SearchBoxTemplate")
    if ok and sb then
        sb:SetSize(W - 32, 20); sb:SetPoint("TOPLEFT", 18, -56); sb:SetAutoFocus(false)
        sb:HookScript("OnTextChanged", function() offset = 0; draw(true) end)
        f.search = sb
    end
    local list = _G.CreateFrame("Frame", nil, f)
    list:SetPoint("TOPLEFT", 8, -84); list:SetPoint("BOTTOMRIGHT", -8, 8)
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, d) offset = offset - d * 3; draw() end)
    for i = 1, math.floor((H - 92) / ROW_H) do
        local r = T.Row(list, ROW_H)
        r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H); r:SetPoint("RIGHT", list, "RIGHT", 0, 0)
        r.icon:SetSize(20, 20)
        r.name:SetWidth(W - 176) -- anchored per row kind in draw()
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.name, "BOTTOMLEFT", 0, -2); r.sub:SetWidth(W - 176)
        r.val:ClearAllPoints(); r.val:SetPoint("RIGHT", -64, 0); r.val:SetWidth(48)
        r.invite = T.Button(r, L["Invite"], 50, function(self) local d = self:GetParent().data; if d and d.e then F.Invite(d.e) end end, false, 18)
        r.invite:SetPoint("RIGHT", -8, 0)
        r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, button)
            local d = self.data
            if not d or d.empty then return end
            if d.header then db().collapsed[d.key] = not db().collapsed[d.key] or nil; draw()
            elseif button == "RightButton" then menu(self, d.e)
            else F.Whisper(d.e) end
        end)
        rows[i] = r
    end
    f:SetScript("OnShow", function() pc(_G.C_FriendList and _G.C_FriendList.ShowFriends); draw(true) end)
    f:SetScript("OnHide", function() if not F.swapping and ns.Swap then ns.Swap.Restore("friends") end end)
    T.EscClose(f)
    win = f
    return f
end

function F.Open()
    if not _G.CreateFrame then return end
    if not win then build() end
    win:Show(); draw(true)
end
-- the swap helper closes ours (switch to Blizzard's): not our own close path, so no Restore
function F.Close()
    if not win then return end
    F.swapping = true; win:Hide(); F.swapping = false
end
function F.IsShown() return win ~= nil and win:IsShown() end

if ns.Swap then
    ns.Swap.Register("friends", { frame = "FriendsFrame", label = L["friends list"], mode = "hide", show = F.Open, hide = F.Close,
        -- only the Friends tab: /who, raid and the other tabs of the same frame stay Blizzard's
        skip = function(f)
            local t = (_G.PanelTemplates_GetSelectedTab and pc(_G.PanelTemplates_GetSelectedTab, f)) or f.selectedTab
            return t ~= nil and t ~= 1
        end })
end

if _G.CreateFrame then
    pcall(function()
        local ev = _G.CreateFrame("Frame")
        for _, e in ipairs({ "FRIENDLIST_UPDATE", "BN_FRIEND_INFO_CHANGED", "BN_FRIEND_LIST_SIZE_CHANGED", "BN_FRIEND_ACCOUNT_ONLINE",
            "BN_FRIEND_ACCOUNT_OFFLINE", "BN_CONNECTED", "BN_DISCONNECTED" }) do pcall(ev.RegisterEvent, ev, e) end
        local queued
        ev:SetScript("OnEvent", function()
            if not F.IsShown() or queued then return end
            queued = true -- coalesce bursts (a login fires one per friend)
            local C = _G.C_Timer
            if C and C.After then C.After(0.3, function() queued = false; pcall(draw, true) end) else queued = false; pcall(draw, true) end
        end)
    end)
end

---------------------------------------------------------------- John tools (F300): counts only, never names, notes or BattleTags
local TL = ns.Tools
if TL then
    TL.Register("friends.summary", { kind = "read", desc = "How many friends are in each group of the friends list and how many are online",
        returns = "{ groups = { { g, n, on } }, on }", run = function()
            local out, on = {}, 0
            for _, g in ipairs(F.Collect()) do out[#out + 1] = { g = g.key, n = #g.list, on = g.online }; on = on + g.online end
            return { groups = out, on = on }
        end })
    TL.Register("friends.open", { kind = "action", desc = "Open the TorporSim friends list", run = function() F.Open(); return true end })
    TL.Register("friends.invite", { kind = "prepare", desc = "Prepare a button that invites an online friend (character name) to the group",
        args = { name = { type = "string", req = true, max = 60 } }, returns = "{ prepared = label }", run = function(a)
            local e = F.Find(a.name)
            if not e then error("not on the friends list", 0) end
            if not F.CanInvite(e) then error("not online in WoW Forever", 0) end
            return { label = L["Invite"] .. " " .. (e.char or e.name), click = function() F.Invite(e) end }
        end })
end

return F
