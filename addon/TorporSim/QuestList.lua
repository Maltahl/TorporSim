-- TorporSim: Levelling > "Quests" (4.20, F204; spec naowh-quest-atlas.md, clean room). Every quest of a zone for this character with
-- its status and why-not reason, the zone's done count, the chain step; the same page lists the zone's rares (Rares.lua) with killed
-- marks. Data: the guild data's quest graph qg (z = zone, QuestieDB GPL-3.0). One snapshot read (completed quests, quest log,
-- professions, reputations) per refresh: when an event marks it stale or after 60 s. Where next's zone cards show the done count.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local QL = {}
ns.QuestList = QL

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local MAX_AGE = 60

---------------------------------------------------------------- status (pure over an env snapshot)
-- key, label, colour, legend; the list order (open work first, done and lost last)
QL.STATUS = {
    { "log", "In log", "F0B938", "in your quest log" },
    { "open", "Open", "FFFFFF", "you can take it now" },
    { "earlier", "Needs earlier", "C080FF", "do the quests it needs first" },
    { "skill", "Profession", "66B3FF", "needs a profession or more skill" },
    { "rep", "Reputation", "66B3FF", "needs more reputation" },
    { "high", "Later", "9AA0AD", "from a higher level" },
    { "done", "Done", "4CC26A", "turned in" },
    { "closed", "Closed", "D92B2B", "lost: you took another choice" },
    { "gone", "Not on Forever", "9AA0AD", "Forever does not offer it" },
}
local RANK, STATUS_OF = {}, {}
for i, s in ipairs(QL.STATUS) do RANK[s[1]] = i; STATUS_OF[s[1]] = s end
QL.STATUS_OF = STATUS_OF
local UNCOUNTED = { closed = true, gone = true }

local function graph() local QG = ns.QuestGraph; local g = QG and QG.Graph and QG.Graph(); return g and type(g.q) == "table" and g or nil end
local function name(q, id) local e = q and q[id]; return e and e.n or ("quest " .. tostring(id)) end

-- one quest: -> status key, why (nil when the quest is not this character's: class mask). env = QL.Env()
function QL.Status(id, e, env)
    if env.cb and (tonumber(e.c) or 0) > 0 and math.floor(e.c / env.cb) % 2 ~= 1 then return nil end
    if env.done[id] then return "done" end
    if env.log[id] then return "log" end
    local J = ns.Journal
    if J and J.NOT_OFFERED and J.NOT_OFFERED[id] then return "gone", L["Forever does not offer it (yet)"] end
    for _, x in ipairs(type(e.x) == "table" and e.x or {}) do
        if env.done[x] or env.log[x] then return "closed", string.format(L["Closed: you took %s"], name(env.q, x)) end
    end
    if type(e.sk) == "table" and tonumber(e.sk[1]) then
        local line, need = tonumber(e.sk[1]), tonumber(e.sk[2]) or 1
        local pname = J and J.SKILL and J.SKILL[line] or ("skill " .. line)
        local have = env.skill[line] or env.skill[pname]
        if not have or have < need then return "skill", string.format(L["Needs %s %.0f"], pname, need) end
    end
    if type(e.mn) == "table" and tonumber(e.mn[1]) then
        local fid, need = tonumber(e.mn[1]), tonumber(e.mn[2]) or 0
        local have = env.rep[fid]
        if not have or have < need then
            local QG = ns.QuestGraph
            local fname = QG and QG.Faction and QG.Faction(fid) or ("faction " .. fid)
            local st = J and J.StandingOf and J.StandingOf(need)
            return "rep", string.format(L["Needs %s with %s"], (ns.Rep and st and ns.Rep.Label(st)) or tostring(need), fname)
        end
    end
    local miss = {}
    for _, p in ipairs(type(e.pg) == "table" and e.pg or {}) do if not env.done[p] then miss[#miss + 1] = name(env.q, p) end end
    local ps, any = {}, false
    for _, p in ipairs(type(e.ps) == "table" and e.ps or {}) do
        local pe = env.q[p]
        if not (pe and pe.b == id) then ps[#ps + 1] = p; if env.done[p] then any = true end end -- a breadcrumb to it is never needed
    end
    if #ps > 0 and not any then miss[#miss + 1] = name(env.q, ps[1]) .. (#ps > 1 and (" " .. L["or another"]) or "") end
    if #miss > 0 then
        local show = {}
        for i = 1, math.min(3, #miss) do show[i] = miss[i] end
        return "earlier", L["Needs first:"] .. " " .. table.concat(show, ", ") .. (#miss > 3 and string.format(L[" (+%d more)"], #miss - 3) or "")
    end
    -- some sources give a required level far below the quest's: never more than 10 below it
    local m, l = tonumber(e.m) or 1, tonumber(e.l)
    if l and m < l - 10 then m = l - 10 end
    if m > env.level then return "high", string.format(L["From level %.0f"], m) end
    return "open"
end

---------------------------------------------------------------- the snapshot
local env, stale = nil, true
function QL.Stale() stale = true end
-- -> { q, done = {[id] = true}, log = {[id] = true}, level, cb (class bit), skill = {[line|name] = rank}, rep = {[faction id] = value}, at }
function QL.Env()
    local t = clock()
    if env and not stale and t - env.at < MAX_AGE then return env end
    local g = graph()
    local e = { q = g and g.q or {}, done = {}, log = {}, skill = {}, rep = {}, at = t, zc = {} }
    local C = _G.C_QuestLog
    local ids = C and pc(C.GetAllCompletedQuestIDs)
    if type(ids) == "table" then for _, id in ipairs(ids) do e.done[id] = true end
    else local m = pc(_G.GetQuestsCompleted); if type(m) == "table" then for id, v in pairs(m) do if v then e.done[id] = true end end end end
    local CP = ns.Compat
    for i = 1, math.min(CP and CP.NumQuestLogEntries and CP.NumQuestLogEntries() or 0, 100) do
        local _, _, header, id = CP.QuestLogEntry(i)
        if not header and tonumber(id) then e.log[tonumber(id)] = true end
    end
    for _, p in ipairs(CP and CP.Professions and pc(CP.Professions) or {}) do
        if p.skillLine then e.skill[p.skillLine] = tonumber(p.rank) end
        if p.name then e.skill[p.name] = tonumber(p.rank) end
    end
    for _, f in ipairs(ns.Rep and ns.Rep.All and pc(ns.Rep.All) or {}) do if f.id then e.rep[f.id] = tonumber(f.val) end end
    e.level = tonumber((pc(_G.UnitLevel, "player"))) or 1
    local J = ns.Journal
    e.cb = J and J.CLASS_BIT and J.PlayerClass and J.CLASS_BIT[J.PlayerClass() or ""]
    env, stale = e, false
    return e
end

-- zone name -> { quest id }: one pass over a quest graph table, kept while that table lives (the guild data never edits it)
local zoneIndex = setmetatable({}, { __mode = "k" })
function QL.ByZone(q)
    local x = zoneIndex[q]
    if x then return x end
    x = {}
    for id, e in pairs(q) do
        local z = e.z
        if type(z) == "string" then x[z] = x[z] or {}; table.insert(x[z], id) end
    end
    zoneIndex[q] = x
    return x
end
-- every zone with quests in the data, by name
function QL.Zones()
    local out = {}
    for z in pairs(QL.ByZone(QL.Env().q)) do out[#out + 1] = z end
    table.sort(out)
    return out
end
-- one zone: { rows = {{id, e, st, why}} (list order), done, total } - closed and not-on-Forever quests get rows, never counts; cached per snapshot
function QL.Zone(zone)
    local e = QL.Env()
    local c = e.zc[zone]
    if c then return c end
    c = { rows = {}, done = 0, total = 0 }
    for _, id in ipairs(QL.ByZone(e.q)[zone] or {}) do
        local q = e.q[id]
        local st, why = QL.Status(id, q, e)
        if st then
            c.rows[#c.rows + 1] = { id = id, e = q, st = st, why = why }
            if not UNCOUNTED[st] then c.total = c.total + 1; if st == "done" then c.done = c.done + 1 end end
        end
    end
    table.sort(c.rows, function(a, b)
        if a.st ~= b.st then return RANK[a.st] < RANK[b.st] end
        local la, lb = tonumber(a.e.l) or 0, tonumber(b.e.l) or 0
        if la ~= lb then return la < lb end
        return a.id < b.id
    end)
    e.zc[zone] = c
    return c
end
-- -> done, total (nil for a zone without quests in the data)
function QL.Count(zone)
    local c = QL.Zone(zone)
    if #c.rows == 0 then return nil end
    return c.done, c.total
end
-- "Chain 2/4" for a quest with prerequisites (the step you are on / steps), nil for a single quest
function QL.Step(id)
    local QG, e = ns.QuestGraph, QL.Env()
    if not (QG and QG.Chain and e.q[id]) then return nil end
    local ch = QG.Chain(e.q, id, function(x) return e.done[x] and "done" or e.log[x] and "log" or "todo" end, e.level)
    if #ch.steps <= 1 then return nil end
    local on = #ch.steps
    for i, s in ipairs(ch.steps) do if s.state ~= "done" then on = i; break end end
    return string.format(L["Chain %.0f/%.0f"], on, #ch.steps)
end
-- the quest's giver as a map point { map, x, y, text } (nil when unknown)
function QL.Giver(id)
    local g, W = graph(), ns.Way
    local e = g and g.q[id]
    local w = e and e.s and type(g.who) == "table" and g.who[e.s]
    if not (w and tonumber(w[3]) and W and W.MapByName) then return nil, w end
    local map = W.MapByName(w[2])
    return map and { map = map, x = tonumber(w[3]), y = tonumber(w[4]), text = e.n } or nil, w
end
function QL.CurrentZone()
    local z = pc(_G.GetRealZoneText) or pc(_G.GetZoneText)
    return type(z) == "string" and z ~= "" and z or nil
end

---------------------------------------------------------------- the map's quest side panel (F315): rows, track, abandon
local PANEL_ICON = { log = "Interface\\GossipFrame\\ActiveQuestIcon", open = "Interface\\GossipFrame\\AvailableQuestIcon" }
-- one zone for the map panel: in-log quests first, then the ones you can take now (status order), capped.
-- -> { rows = {{id, name, level, st, icon, step, tracked}}, more = n not shown, done, total }; a name without quests: no rows
function QL.MapRows(zone, limit)
    local out = { rows = {}, more = 0, done = 0, total = 0 }
    if type(zone) ~= "string" or zone == "" then return out end
    local c = QL.Zone(zone)
    out.done, out.total = c.done, c.total
    limit = tonumber(limit) or 12
    for _, r in ipairs(c.rows) do
        if r.st == "log" or r.st == "open" then
            if #out.rows < limit then
                out.rows[#out.rows + 1] = { id = r.id, name = r.e.n, level = tonumber(r.e.l), st = r.st, icon = PANEL_ICON[r.st], step = QL.Step(r.id),
                    tracked = r.st == "log" and QL.Tracked(r.id) or false }
            else out.more = out.more + 1 end
        end
    end
    return out
end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function logIndex(id)
    local C = _G.C_QuestLog
    local i = C and pc(C.GetLogIndexForQuestID, id) or pc(_G.GetQuestLogIndexByID, id)
    return tonumber(i) and i > 0 and i or nil
end
function QL.Tracked(id)
    local i = logIndex(id)
    if not i then return false end
    local C = _G.C_QuestLog
    -- C_QuestLog takes the quest ID (catalog: AddQuestWatch/RemoveQuestWatch(questID), GetQuestWatchType(questID)); only the old globals take the log index
    local v
    if C and C.GetQuestWatchType then v = pc(C.GetQuestWatchType, id) ~= nil
    elseif C and C.IsQuestWatched then v = pc(C.IsQuestWatched, id)
    else v = pc(_G.IsQuestWatched, i) end
    return v and true or false
end
-- track / untrack a quest of the log: Blizzard's own watch call, one click, never in combat -> true when called
function QL.Track(id)
    local i = logIndex(id)
    if not i or inCombat() then return false end
    local C = _G.C_QuestLog
    local tracked = QL.Tracked(id)
    local f, arg
    if C and C.AddQuestWatch and C.RemoveQuestWatch then f, arg = tracked and C.RemoveQuestWatch or C.AddQuestWatch, id
    else f, arg = tracked and _G.RemoveQuestWatch or _G.AddQuestWatch, i end
    if type(f) ~= "function" then return false end
    return pcall(f, arg) and true or false
end
-- abandon: Blizzard's select + SetAbandonQuest + its own confirm popup (the quest goes only on their Yes); one click, never in combat
function QL.Abandon(id)
    local i = logIndex(id)
    if not i or inCombat() then return false end
    local C = _G.C_QuestLog
    if C and C.SetSelectedQuest then pc(C.SetSelectedQuest, id) elseif _G.SelectQuestLogEntry then pc(_G.SelectQuestLogEntry, i) else return false end
    local sa = (C and C.SetAbandonQuest) or _G.SetAbandonQuest
    if type(sa) ~= "function" or not pcall(sa) then return false end
    local nm = pc(_G.GetAbandonQuestName) or ""
    return type(_G.StaticPopup_Show) == "function" and pcall(_G.StaticPopup_Show, "ABANDON_QUEST", nm) or false
end

---------------------------------------------------------------- the page (list/detail: zones left, quests or rares right)
function QL.Build(parent)
    local Th, P = ns.Theme, ns.Panels
    if not (_G.CreateFrame and Th and P and P.NewList) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints()
    local cdb = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or nil
    local S = { zones = {}, rows = {}, mode = "quests", hideDone = cdb and cdb.questsHideDone or false }
    local LW = 230
    local R = function() return ns.Rares end
    local function zoneCount(z)
        if S.mode == "rares" then local r = R(); if r then return r.Count(z) end return nil end
        return QL.Count(z)
    end
    -- zones
    local function zrow(p)
        local r = Th.Row(p, 22)
        r.name:SetWidth(LW - 80)
        r.val:SetWidth(56)
        r:SetScript("OnClick", function(self) if self.zone then S.zone = self.zone; f:Refresh() end end)
        return r
    end
    local function zrender(r, i)
        local z = S.zones[i]
        r.zone = z.name
        r.icon:Hide()
        r.name:SetText(z.name); Th.SetColor(r.name, z.name == S.zone and Th.C.gold or Th.C.text)
        r.sub:SetText("")
        r.val:SetText(z.t and string.format("%.0f/%.0f", z.d, z.t) or "")
        if z.name == S.zone then r.bg:Show() else r.bg:Hide() end
    end
    local zlist = P.NewList(f, "TorporSimQuestZones", 10, 22, zrow, zrender, 4, -30, LW).fill(nil, 30)
    zlist.sf:ClearAllPoints(); zlist.sf:SetPoint("TOPLEFT", f, "TOPLEFT", 4, -30); zlist.sf:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 4, 30); zlist.sf:SetWidth(LW)
    -- mode buttons
    local qB, rB, hB
    qB = Th.Button(f, L["Quests"], 80, function() S.mode = "quests"; f:Refresh() end, false, 22); qB:SetPoint("TOPLEFT", 4, -2)
    rB = Th.Button(f, L["Rares"], 80, function() S.mode = "rares"; f:Refresh() end, false, 22); rB:SetPoint("LEFT", qB, "RIGHT", 4, 0)
    hB = Th.Button(f, L["Hide done"], 90, function()
        S.hideDone = not S.hideDone
        if type(_G.TorporSimCharDB) == "table" then _G.TorporSimCharDB.questsHideDone = S.hideDone or nil end -- kept per character
        f:Refresh()
    end, false, 22); hB:SetPoint("LEFT", rB, "RIGHT", 4, 0)
    local head = Th.Text(f, "", Th.C.gold); head:SetPoint("TOPLEFT", LW + 30, -6); head:SetPoint("RIGHT", f, "RIGHT", -8, 0); head:SetWordWrap(false)
    -- quests / rares
    local function makeRow(p)
        local r = Th.Row(p, 32)
        r.val:SetWidth(100)
        -- two lines: the quest on top, the reason / chain step / giver under it (one line cut them off in an 840 px window)
        r.name:ClearAllPoints(); r.name:SetPoint("BOTTOMLEFT", r.icon, "RIGHT", 6, 1); r.name:SetPoint("RIGHT", r.val, "LEFT", -6, 0)
        r.sub:ClearAllPoints(); r.sub:SetPoint("TOPLEFT", r.icon, "RIGHT", 6, -2); r.sub:SetPoint("RIGHT", r.val, "LEFT", -6, 0)
        pcall(r.RegisterForClicks, r, "LeftButtonUp", "RightButtonUp")
        r:SetScript("OnClick", function(self, btn)
            local d = self.d
            if not d then return end
            if d.rare then
                local Rr = R()
                if btn == "RightButton" then Rr.Tick(d.rare.id, not Rr.Killed(d.rare.id)); f:Refresh() else Rr.Pins(d.rare, S.zone) end
            elseif d.q then
                local pt = QL.Giver(d.q.id)
                if pt and ns.Way and ns.Way.Set then ns.Way.Set({ pt }) end
            end
        end)
        return r
    end
    local function render(r, i)
        local d = S.rows[i]
        r.d, r.tip = d, d.tip
        r.icon:Show(); r.icon:SetItem(d.icon, 1)
        r.name:SetText(d.name); Th.SetColor(r.name, Th.C.text)
        r.sub:SetText(d.sub or "")
        r.val:SetText(d.val or "")
    end
    local list = P.NewList(f, "TorporSimQuestRows", 10, 32, makeRow, render, LW + 16, -30, 520).fill(nil, 30)
    local foot = Th.Text(f, "", Th.C.muted); foot:SetPoint("BOTTOMLEFT", LW + 16, 8); foot:SetPoint("RIGHT", f, "RIGHT", -8, 0); foot:SetWordWrap(false)
    local zfoot = Th.Text(f, "", Th.C.muted); zfoot:SetPoint("BOTTOMLEFT", 4, 8); zfoot:SetWidth(LW); zfoot:SetWordWrap(false)

    local function questRows()
        local c, rows = QL.Zone(S.zone), {}
        for _, x in ipairs(c.rows) do
            if not (S.hideDone and x.st == "done") then
                local st = STATUS_OF[x.st]
                local step = (x.st ~= "done" and x.st ~= "gone") and QL.Step(x.id) or nil
                local _, w = QL.Giver(x.id)
                local sub = x.why or step or (w and string.format(L["from %s"], w[1])) or ""
                if x.why and step then sub = step .. " - " .. x.why end
                rows[#rows + 1] = { q = x, icon = "Interface\\Icons\\INV_Misc_Note_01", name = string.format("[%s] %s", tostring(x.e.l or "?"), x.e.n), sub = sub,
                    val = "|cff" .. st[3] .. L[st[2]] .. "|r",
                    tip = { x.e.n, L[st[4]], x.why, step, w and string.format(L["Giver: %s, %s (%.1f, %.1f)"], w[1], w[2], tonumber(w[3]) or 0, tonumber(w[4]) or 0) or nil,
                        w and L["Click: map pin and arrow to the giver"] or nil } }
            end
        end
        local txt = string.format(L["%s: %.0f/%.0f quests done"], S.zone, c.done, c.total)
        return rows, txt
    end
    local function rareRows()
        local Rr, rows = R(), {}
        if not Rr then return rows, "" end
        local list_ = Rr.Zone(S.zone)
        local k = 0
        for _, x in ipairs(list_) do
            local n = Rr.Killed(x.id)
            if n then k = k + 1 end
            if not (S.hideDone and n) then
                local known = Rr.Known(x)
                rows[#rows + 1] = { rare = x, icon = "Interface\\Icons\\Ability_Hunter_SniperShot",
                    name = string.format("[%s] %s%s", tostring(x.lv or "??"), x.n, x.e and (" " .. L["(elite)"]) or ""),
                    sub = known and string.format(L["%.0f spawn spot(s)"], #x.sp) or L["location not known yet"],
                    val = n and (n > 0 and string.format("|cff4CC26A" .. L["Killed x%.0f"] .. "|r", n) or "|cff4CC26A" .. L["Killed (ticked)"] .. "|r") or "|cff9AA0AD" .. L["Not killed"] .. "|r",
                    tip = { x.n, string.format(L["Level %s %s"], tostring(x.lv or "??"), x.e and L["rare elite"] or L["rare"]),
                        known and L["Click: map pins on its spawn spots"] or L["location not known yet"], L["Right-click: tick or untick as killed"] } }
            end
        end
        return rows, string.format(L["%s: %.0f/%.0f rares killed"], S.zone, k, #list_)
    end

    function f.Refresh()
        local ok, err = pcall(function()
            local names = S.mode == "rares" and (R() and R().Zones() or {}) or QL.Zones()
            S.zones = {}
            local here = QL.CurrentZone()
            local has = {}
            for _, z in ipairs(names) do local d, t = zoneCount(z); S.zones[#S.zones + 1] = { name = z, d = d, t = t }; has[z] = true end
            if not (S.zone and has[S.zone]) then S.zone = (here and has[here]) and here or (names[1]) end
            zlist.update(#S.zones)
            qB:SetText((S.mode == "quests" and "|cffF0B938" or "") .. L["Quests"]); rB:SetText((S.mode == "rares" and "|cffF0B938" or "") .. L["Rares"])
            hB:SetText((S.hideDone and "|cffF0B938" or "") .. (S.mode == "rares" and L["Hide killed"] or L["Hide done"]))
            local rows, txt = {}, ""
            if S.zone then if S.mode == "rares" then rows, txt = rareRows() else rows, txt = questRows() end end
            local allHidden = S.mode == "quests" and S.hideDone and #rows == 0 and S.zone and #QL.Zone(S.zone).rows > 0
            S.rows = rows
            head:SetText(txt)
            list.update(#rows)
            zfoot:SetText(here and string.format(L["You are in %s"], here) or "")
            foot:SetText(#S.zones == 0 and (ns.GD and ns.GD.INSTALL or L["Install TorporSim_Guild for the quest list"])
                or allHidden and L["Everything here is done: click Hide done to show it"]
                or S.mode == "rares" and L["Rares from QuestieDB (GPL-3.0); kills are counted on this computer"] or L["Quests from QuestieDB (GPL-3.0); statuses from your quest log"])
        end)
        f.err = not ok and err or nil
    end
    QL.page = f
    return f
end

---------------------------------------------------------------- wiring
if _G.CreateFrame then
    local fr = _G.CreateFrame("Frame")
    for _, e in ipairs({ "QUEST_ACCEPTED", "QUEST_TURNED_IN", "QUEST_REMOVED", "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "UPDATE_FACTION" }) do pcall(fr.RegisterEvent, fr, e) end
    local pending = false
    fr:SetScript("OnEvent", function()
        QL.Stale()
        if pending or not (QL.page and QL.page:IsVisible()) then return end
        pending = true -- redraw coalesced: a turn-in fires several events
        local function go() pending = false; if QL.page and QL.page:IsVisible() then QL.page:Refresh() end end
        if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(0.2, go) else go() end
    end)
end
local U = ns.UI
if U and U.AddTab then
    local pg
    U.AddTab("zquests", L["Quests"], function(pane) pg = QL.Build(pane); if pg then pg:Refresh() end end, function() if pg then pg:Refresh() end end)
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("quests.zone", { kind = "read", desc = "Quests of a zone for this character: done count and the next open ones (default: your zone)",
        args = { zone = { type = "string", max = 60 } }, returns = "{ zone, done, total, next = {name x3} } | false",
        run = function(a)
            local z = a.zone or QL.CurrentZone()
            local c = z and QL.Zone(z)
            if not c or #c.rows == 0 then return false end
            local nx = {}
            for _, r in ipairs(c.rows) do if r.st == "open" and #nx < 3 then nx[#nx + 1] = r.e.n end end
            return { zone = z, done = c.done, total = c.total, next = nx }
        end })
    Tools.Register("quests.map", { kind = "read", desc = "The quest side panel of the world map: quests in your log and open ones for a zone (default: your zone)",
        args = { zone = { type = "string", max = 60 } }, returns = "{ zone, done, total, more, rows = {{id, name, level, st, tracked}} }",
        run = function(a)
            local z = a.zone or QL.CurrentZone()
            local m = QL.MapRows(z, 12)
            local rows = {}
            for i, r in ipairs(m.rows) do rows[i] = { id = r.id, name = r.name, level = r.level, st = r.st, tracked = r.tracked } end
            return { zone = z, done = m.done, total = m.total, more = m.more, rows = rows }
        end })
    Tools.Register("quests.track", { kind = "action", desc = "Track or untrack a quest of your log (Blizzard's watch call; not in combat)",
        args = { id = { type = "id", req = true } }, run = function(a)
            if not QL.Track(a.id) then error("not in your quest log, or in combat", 0) end
            return true
        end })
end

return QL
