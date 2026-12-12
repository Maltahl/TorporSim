-- TorporSim: /tsim raid. Inspects the raid/party members in range one at a time (NotifyInspect -> INSPECT_READY, throttled,
-- timeout per member), skips members out of range or offline, reports progress in chat and exports everyone as one
-- TSIM-RAID1 string (docs/addon-strings.md). Inspecting is not a protected action; nothing is sent to chat channels.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local R = {}
ns.Raid = R

local DELAY, TIMEOUT = 1.5, 4 -- seconds between inspects; seconds to wait for INSPECT_READY

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local function pc(f, ...)
    if type(f) ~= "function" then return nil end
    local ok, a, b, c, d = pcall(f, ...)
    if ok then return NS(a), NS(b), NS(c), NS(d) end
end
local function after(sec, fn)
    local T = _G.C_Timer
    if T and T.After then T.After(sec, fn) return true end
end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end

-- one member: {name (first), surname, realm (type slug), realmName, region, class, level, race, talents, items = {{id, enchant, suffix, slot}}} (+ bags for yourself)
function R.Member(unit, inspect)
    local who = ns.Identity and ns.Identity(unit) or {}
    local _, cls = pc(_G.UnitClass, unit)
    local _, race = pc(_G.UnitRace, unit)
    if race == "Scourge" then race = "Undead" end
    local items = {}
    for _, it in ipairs(ns.CollectGear and ns.CollectGear(unit, true) or {}) do
        items[#items + 1] = { id = it.id, enchant = it.enchant, suffix = it.random_suffix, slot = it.slot }
    end
    local m = { name = who.name ~= "" and who.name or "?", surname = who.surname, realm = who.realm or "", realmName = who.realmName,
        region = who.region, class = (cls or ""):lower(), level = tonumber((pc(_G.UnitLevel, unit))) or 0,
        race = race or "", items = items,
        talents = (inspect and ns.InspectTalents and ns.InspectTalents()) or (not inspect and ns.CollectTalents and ns.CollectTalents()) or "" }
    if unit == "player" and ns.CollectBags then
        m.bags = {}
        for _, it in ipairs(ns.CollectBags()) do
            m.bags[#m.bags + 1] = { id = it.id, enchant = it.enchant, suffix = it.random_suffix, count = it.count, loc = it.loc }
        end
    end
    return m
end

function R.Encode(members, at, by)
    local json = ns.Json.encode({ v = 1, at = at or pc(_G.time) or 0, by = by or "", members = members })
    return ns.PackString("TSIM-RAID1", json)
end

-- -> table | nil, error
function R.Decode(s)
    local json, err = ns.UnpackString(s, { "TSIM-RAID1" })
    if not json then return nil, err end
    local ok, t = pcall(ns.JsonDecode, json)
    if not ok or type(t) ~= "table" or t.v ~= 1 or type(t.members) ~= "table" then return nil, L["Not a TSIM-RAID1 string"] end
    return t
end

local function groupUnits()
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    local out = {}
    if pc(_G.IsInRaid) then for i = 1, n do out[#out + 1] = "raid" .. i end
    else for i = 1, math.max(0, n - 1) do out[#out + 1] = "party" .. i end end
    return out
end
-- 1 = inspect distance (28 yards)
local function inRange(u) return pc(_G.CheckInteractDistance, u, 1) and pc(_G.CanInspect, u) end

local run
function R.Running() return run end

function R.Finish()
    local r = run
    if not r then return end
    run = nil
    local me = (pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")
    R.last = R.Encode(r.members, nil, me)
    say("TorporSim raid: done, %d members exported (%d skipped)", #r.members, #r.skipped)
    local U = ns.UI
    if U and U.Show then U.Show(R.last, L["Raid export to wowsim.torpor.dk"]) end
end

function R.Next()
    local r = run
    if not r then return end
    local u = table.remove(r.queue, 1)
    if not u then return R.Finish() end
    local name = pc(_G.UnitName, u) or u
    if not inRange(u) then -- moved away since the start
        r.skipped[#r.skipped + 1] = name
        say("TorporSim raid: skipped %s (out of range)", name)
        return R.Next()
    end
    r.token = r.token + 1
    local tok = r.token
    r.pending = { unit = u, guid = pc(_G.UnitGUID, u), name = name }
    pc(_G.NotifyInspect, u)
    after(TIMEOUT, function()
        if run == r and r.token == tok and r.pending then
            r.skipped[#r.skipped + 1] = name; r.pending = nil
            say("TorporSim raid: skipped %s (no answer)", name)
            R.Next()
        end
    end)
end

function R.OnInspectReady(guid)
    local r = run
    if not r or not r.pending then return R.BoardReady(guid) end
    if guid and r.pending.guid and guid ~= r.pending.guid then return end -- someone else's inspect
    local p = r.pending
    local m = R.Member(p.unit, true)
    -- items the client has not cached yet give an id but no link at INSPECT_READY: read again once, a second later
    local want = 0
    for _, slot in ipairs(ns.SLOT_ORDER or {}) do if pc(_G.GetInventoryItemID, p.unit, slot) then want = want + 1 end end
    r.token = r.token + 1
    if #m.items < want and not p.retried then
        p.retried = true
        local tok = r.token
        if after(1, function() if run == r and r.token == tok and r.pending == p then R.OnInspectReady(p.guid) end end) then return end
    end
    r.pending = nil
    r.members[#r.members + 1] = m
    local IF = _G.InspectFrame -- the player's own open inspect window keeps its data
    if not (IF and IF.IsShown and IF:IsShown()) then pc(_G.ClearInspectPlayer) end
    r.done = r.done + 1
    if #m.items < want then say("TorporSim raid: %d/%d %s (%d of %d items, the rest did not load)", r.done, r.total, p.name, #m.items, want)
    else say("TorporSim raid: %d/%d %s (%d items)", r.done, r.total, p.name, #m.items) end
    if not after(DELAY, R.Next) then R.Next() end
end

function R.Start()
    if run then return say("TorporSim raid: already running (%d/%d)", run.done, run.total) end
    local r = { queue = {}, skipped = {}, members = { R.Member("player", false) }, done = 0, token = 0 }
    for _, u in ipairs(groupUnits()) do
        local name = pc(_G.UnitName, u) or u
        if pc(_G.UnitIsUnit, u, "player") then -- yourself: already added
        elseif not pc(_G.UnitIsConnected, u) then r.skipped[#r.skipped + 1] = name; say("TorporSim raid: skipped %s (offline)", name)
        elseif not inRange(u) then r.skipped[#r.skipped + 1] = name; say("TorporSim raid: skipped %s (out of range)", name)
        else r.queue[#r.queue + 1] = u end
    end
    r.total = #r.queue
    run = r
    say("TorporSim raid: inspecting %d members in range, one every %.1f s", r.total, DELAY)
    R.Next()
end

---------------------------------------------------------------- Raid-Helper sign-ups in game (4.20)
-- The signed "signups" update (server sync.js; TorporSync writes it into Sync.lua, Updates.IngestSync takes it): items { event, start, who
-- (full name), status yes|maybe|no, role?, cls?, miss? } soonest first, comp { event, start, groups = 8 lists of names } for the next raid.
-- Nothing here runs by itself: one InviteUnit per click (R.INVITE_GAP apart), the layout on click.
R.INVITE_GAP = 1.5
local invited = {} -- name key -> true, this session
local listInvited = {} -- the same for the personal list
local lastInvite
local function clock() return tonumber((pc(_G.GetTime))) or 0 end
local function same(a, b) return ns.SameName and ns.SameName(a, b) or tostring(a):lower() == tostring(b):lower() end

-- -> { event, start, list = { items of that raid }, comp | nil } or nil when no raid is coming
function R.NextRaid()
    local U = ns.Updates
    local i = U and U.Get and U.Get("signups")
    local items = type(i) == "table" and type(i.d) == "table" and type(i.d.items) == "table" and i.d.items or {}
    local now, best = tonumber((pc(_G.time))) or 0, nil
    for _, e in ipairs(items) do
        if type(e) == "table" and type(e.event) == "string" and type(e.who) == "string" and tonumber(e.start) and e.start >= now - 3 * 3600
            and (not best or e.start < best.start) then best = { event = e.event, start = e.start } end
    end
    if not best then return nil end
    best.list = {}
    for _, e in ipairs(items) do
        if type(e) == "table" and e.event == best.event and e.start == best.start and type(e.who) == "string" then best.list[#best.list + 1] = e end
    end
    local c = i.d.comp
    if type(c) == "table" and c.event == best.event and c.start == best.start and type(c.groups) == "table" then best.comp = c end
    return best
end

-- Every coming raid's sign-ups, soonest first, for the Calendar day popup and John (4.20, F175). -> { { event, start, counts = { yes, maybe, no },
-- roles = { tank, healer, melee, ranged } (not counting declined), mine = "yes"|"maybe"|"no"|nil, rows = { { who, role, cls, status } } } }.
-- A signer outside the guild shows as "Non-guild <Class>" (Comm.InGuild); bad rows are skipped; at most R.SUM_MAX raids and R.SUM_ROWS rows each.
R.SUM_MAX, R.SUM_ROWS = 4, 12
local STATUS = { yes = 1, maybe = 2, no = 3 }
local function shownName(who, cls)
    local C = ns.Comm
    if (ns.IsMe and ns.IsMe(who)) or (C and C.InGuild and C.InGuild(who)) then return who end
    local c = tostring(cls or ""):lower():gsub("^%l", string.upper)
    return "Non-guild " .. (c ~= "" and c or "player")
end
function R.Summaries()
    local U = ns.Updates
    local i = U and U.Get and U.Get("signups")
    local items = type(i) == "table" and type(i.d) == "table" and type(i.d.items) == "table" and i.d.items or {}
    local now, by, order = tonumber((pc(_G.time))) or 0, {}, {}
    for _, e in ipairs(items) do
        if type(e) == "table" and type(e.event) == "string" and type(e.who) == "string" and tonumber(e.start) and e.start >= now - 3 * 3600 and STATUS[e.status] then
            local key = e.event .. "\n" .. e.start
            local s = by[key]
            if not s then
                s = { event = e.event, start = e.start, counts = { yes = 0, maybe = 0, no = 0 }, roles = { tank = 0, healer = 0, melee = 0, ranged = 0 }, rows = {}, all = {} }
                by[key] = s; order[#order + 1] = s
            end
            s.counts[e.status] = s.counts[e.status] + 1
            if e.status ~= "no" and s.roles[e.role] then s.roles[e.role] = s.roles[e.role] + 1 end
            if ns.IsMe and ns.IsMe(e.who) then s.mine = e.status end
            s.all[#s.all + 1] = e
        end
    end
    table.sort(order, function(a, b) if a.start ~= b.start then return a.start < b.start end return a.event < b.event end)
    for k = #order, R.SUM_MAX + 1, -1 do order[k] = nil end
    for _, s in ipairs(order) do
        table.sort(s.all, function(a, b) if a.status ~= b.status then return STATUS[a.status] < STATUS[b.status] end return a.who < b.who end)
        for k, e in ipairs(s.all) do
            if k > R.SUM_ROWS then break end
            s.rows[k] = { who = shownName(e.who, e.cls), role = e.role, cls = e.cls, status = e.status }
        end
        s.all = nil
    end
    return order
end

local function inGroup(who)
    local raid, n = pc(_G.IsInRaid), tonumber((pc(_G.GetNumGroupMembers))) or 0
    for k = 1, raid and n or math.max(0, n - 1) do
        local u = (raid and "raid" or "party") .. k
        local a, b = pc(_G.UnitName, u)
        if a and same(who, ns.FullName and ns.FullName(a, b) or a) then return true end
    end
    return false
end
-- signed-up (yes) players of the next raid still to invite: not me, not in my group, not invited this session
local function pending()
    local n, out = R.NextRaid(), {}
    for _, e in ipairs(n and n.list or {}) do
        if e.status == "yes" and not (ns.IsMe and ns.IsMe(e.who)) and not invited[e.who:lower()] and not inGroup(e.who) then out[#out + 1] = e.who end
    end
    return out
end
function R.ToInvite() return #pending() end
-- one click = one invite -> the name invited, or nil (nobody left, or the last invite was under R.INVITE_GAP s ago)
function R.InviteNext()
    if lastInvite and clock() - lastInvite < R.INVITE_GAP then return nil end
    local who = pending()[1]
    if not who then return nil end
    local inv = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
    if type(inv) ~= "function" then return nil end
    pcall(inv, (who:gsub(" ", "-"))) -- the client's name form, as the guild roster gives it (GuildChat.lua)
    invited[who:lower()], lastInvite = true, clock()
    return who
end
function R.ResetInvites() invited, listInvited, lastInvite = {}, {}, nil end

---------------------------------------------------------------- personal invite list + invite all + disband (F278; spec naowh-questing-small.md section 3)
-- The player's own short list of character names (regular dungeon friends, alts): TorporSimDB.inviteList, local only, at most LIST_MAX
-- names, never sent to the server, never on a comm lane, never in a John read result (counts only). Invite all: one InviteUnit per
-- click (R.INVITE_GAP apart), stops at a full party, never converts to a raid. Disband: UninviteUnit is protected even out of combat,
-- so addon code never calls it; a secure /uninvite macro button (SecureActionButtonTemplate) runs it, its macro built when the mouse
-- reaches it (never in combat); with nobody to remove (not the leader) the click leaves the group through the safe API instead.
R.LIST_MAX = 40
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function listStore()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.inviteList) ~= "table" then d.inviteList = {} end
    return d.inviteList
end
local function listKey(n) return n:lower() end
-- -> a sorted copy of the names ("First Surname")
function R.List()
    local out = {}
    for _, n in ipairs(listStore()) do if type(n) == "string" then out[#out + 1] = n end end
    table.sort(out, function(a, b) return a:lower() < b:lower() end)
    return out
end
function R.ListCount() return #R.List() end
-- -> true | nil, "bad name" | "duplicate" | "full"
function R.ListAdd(name)
    if type(name) ~= "string" then return nil, "bad name" end
    local full = ns.FullName and ns.FullName(name) or name:gsub("^%s+", ""):gsub("%s+$", "")
    -- first ASCII letter of each word up, its ASCII rest down; a word that starts non-ASCII ("Elodie" with an accent) stays as typed
    if type(full) == "string" then full = full:gsub("[^ %-]+", function(w) if w:find("^%a") then return w:sub(1, 1):upper() .. w:sub(2):lower() end end) end
    if type(full) ~= "string" or full == "" or #full > 40 or full:find("[%c|]") then return nil, "bad name" end
    local st = listStore()
    for _, n in ipairs(st) do if listKey(n) == listKey(full) then return nil, "duplicate" end end
    if #st >= R.LIST_MAX then return nil, "full" end
    st[#st + 1] = full
    return true
end
function R.ListRemove(name)
    local full = type(name) == "string" and (ns.FullName and ns.FullName(name) or name)
    if not full then return false end
    full = full:lower()
    local st = listStore()
    for i, n in ipairs(st) do if listKey(n) == listKey(full) then table.remove(st, i); listInvited[listKey(n)] = nil; return true end end
    return false
end
function R.ListClear() local st = listStore(); for i = #st, 1, -1 do st[i] = nil end; listInvited = {} end

local function listPending()
    local out = {}
    for _, n in ipairs(R.List()) do
        if not (ns.IsMe and ns.IsMe(n)) and not listInvited[listKey(n)] and not inGroup(n) then out[#out + 1] = n end
    end
    return out
end
function R.ListToInvite() return #listPending() end
local function groupFull()
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    if pc(_G.IsInRaid) then return n >= 40 end
    return n >= 5
end
-- one click = one invite -> the name invited, or nil (nobody left, party full, or the last invite was under R.INVITE_GAP s ago)
function R.ListInviteNext()
    if lastInvite and clock() - lastInvite < R.INVITE_GAP then return nil end
    if groupFull() then return nil end
    local who = listPending()[1]
    if not who then return nil end
    local inv = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
    if type(inv) ~= "function" then return nil end
    pcall(inv, (who:gsub(" ", "-")))
    listInvited[listKey(who)], lastInvite = true, clock()
    return who
end

local function amLeader() return pc(_G.UnitIsGroupLeader, "player") and true or false end
-- the macro of one Disband click: "/uninvite First Surname" per member (not me), as many as fit the 255 character limit; the next
-- click takes the rest. nil when I am not the leader or nobody else is there.
function R.DisbandMacro()
    if not amLeader() then return nil end
    local raid, n = pc(_G.IsInRaid), tonumber((pc(_G.GetNumGroupMembers))) or 0
    local lines, len = {}, 0
    for k = 1, raid and n or math.max(0, n - 1) do
        local u = (raid and "raid" or "party") .. k
        local a, b = pc(_G.UnitName, u)
        local full = a and ns.FullName and ns.FullName(a, b)
        if full and not (ns.IsMe and ns.IsMe(full)) then
            local line = "/uninvite " .. full
            if len + #line + 1 > 255 then break end
            lines[#lines + 1] = line; len = len + #line + 1
        end
    end
    if #lines == 0 then return nil end
    return table.concat(lines, "\n")
end
-- leave the group through the game's own call (not protected); false in combat or when the client has none
function R.LeaveGroup()
    if inCombat() then return false end
    local P = _G.C_PartyInfo
    local fn = (P and P.LeaveParty) or _G.LeaveParty
    if type(fn) ~= "function" then return false end
    return (pcall(fn))
end
-- sets the secure button's macro; never in combat (attributes of a secure frame are locked then) -> true when it has a macro now
function R.ArmDisband(b)
    if inCombat() or not b then return false end
    local m = R.DisbandMacro()
    pcall(function() b:SetAttribute("macrotext", m) end)
    b.armed = m ~= nil
    return b.armed
end
-- the secure button over `over` (or UIParent): type macro, the macro built when the mouse reaches it, no addon call of UninviteUnit.
-- A click with no macro (not the leader) leaves the group instead, from the insecure PostClick.
function R.DisbandButton(parent, over)
    if inCombat() or not _G.CreateFrame then return nil end
    local ok, b = pcall(_G.CreateFrame, "Button", "TorporSimDisbandButton", parent or _G.UIParent, "SecureActionButtonTemplate")
    if not ok or not b then return nil end
    pcall(function() b:RegisterForClicks("LeftButtonUp") end)
    pcall(function() b:SetAttribute("type", "macro") end)
    if over then pcall(function() b:SetAllPoints(over) end) end
    b.secure = true
    if b.HookScript then
        b:HookScript("OnEnter", function(self)
            R.ArmDisband(b)
            if over and over.tip and _G.GameTooltip then -- the overlay covers the button: show its tip here
                _G.GameTooltip:SetOwner(self, "ANCHOR_TOP"); _G.GameTooltip:AddLine(over.tip, 1, 1, 1, true); _G.GameTooltip:Show()
            end
        end)
        b:HookScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
        b:HookScript("PostClick", function()
            if not amLeader() then R.LeaveGroup() end -- live check: the group may have changed since OnEnter
            after(1, function() R.ArmDisband(b) end)
        end)
    end
    return b
end

-- /tsim invitelist [add <name> | target | remove <name> | clear | list]
function R.ListCommand(rest)
    local w, arg = tostring(rest or ""):match("^(%S*)%s*(.-)$")
    w = w:lower()
    local function why(r) return r == "full" and "the list is full (40 names)" or r == "duplicate" and "already on the list" or "not a valid name" end
    if w == "add" or w == "target" then
        if w == "target" then
            local a, b = pc(_G.UnitName, "target")
            arg = pc(_G.UnitIsPlayer, "target") and a and (ns.FullName and ns.FullName(a, b)) or ""
        end
        local ok, r = R.ListAdd(arg)
        say("TorporSim invite list: %s", ok and ("added " .. arg) or why(r))
    elseif w == "remove" then
        say("TorporSim invite list: %s", R.ListRemove(arg) and ("removed " .. arg) or "not on the list")
    elseif w == "clear" then R.ListClear(); say("TorporSim invite list: %s", "cleared")
    else
        local l = R.List()
        say("TorporSim invite list: %s", #l == 0 and "empty (/tsim invitelist add <name>, or target)" or table.concat(l, ", "))
    end
end

-- the consumable kit of my sign-up role (Orders.lua KITS, the site's kits)
local KIT_OF = { tank = "tank", healer = "healer", melee = "melee" }
local function myKit(n)
    local K = ns.Orders and ns.Orders.KITS
    if not K then return nil end
    for _, e in ipairs(n.list) do
        if ns.IsMe and ns.IsMe(e.who) then
            local k = KIT_OF[e.role] or (e.role == "ranged" and (e.cls == "hunter" and "hunter" or "caster")) or nil
            return k and K[k]
        end
    end
end
-- -> { "warning", ... }: attunements the signed-up players lack (from their own exports, server side), and an empty kit in my bags
function R.Warnings(n)
    local out = {}
    if not n then return out end
    local miss, order = {}, {}
    for _, e in ipairs(n.list) do
        if e.status ~= "no" and type(e.miss) == "string" then
            if not miss[e.miss] then miss[e.miss] = {}; order[#order + 1] = e.miss end
            table.insert(miss[e.miss], e.who)
        end
    end
    for _, m in ipairs(order) do out[#out + 1] = m .. " attunement missing: " .. table.concat(miss[m], ", ") end
    local kit = myKit(n)
    local count = _G.C_Item and _G.C_Item.GetItemCount
    if kit and type(count) == "function" then
        local have = 0
        for _, tier in ipairs({ kit.bis or {}, kit.budget or {} }) do
            for _, it in ipairs(tier) do have = have + (tonumber((pc(count, it[1], false))) or 0) end
        end
        if have == 0 then out[#out + 1] = "Consumables: none of the " .. tostring(kit.label) .. " kit in your bags" end
    end
    return out
end

-- the comp's groups as a list of moves, simulated on the live roster (raid leader or assistant): a member moves to the group the comp
-- names when it has room, else swaps with someone there who belongs elsewhere. Names not in the comp stay. Moves nobody.
-- -> { { i =, j = (swap), name =, to = }, ... } or nil when not allowed / no comp
function R.LayoutPlan()
    local n = R.NextRaid()
    if not (n and n.comp) or not pc(_G.IsInRaid) or not (pc(_G.UnitIsGroupLeader, "player") or pc(_G.UnitIsGroupAssistant, "player")) then return nil end
    local want = function(name)
        for g, list in ipairs(n.comp.groups) do
            for _, x in ipairs(type(list) == "table" and list or {}) do if type(x) == "string" and same(x, name) then return g end end
        end
    end
    local roster, size, count = {}, {}, _G.GetRaidRosterInfo and tonumber((pc(_G.GetNumGroupMembers))) or 0
    for i = 1, count do
        local name, _, sub = pc(_G.GetRaidRosterInfo, i)
        if name and sub then roster[i] = { name = name, sub = sub, want = want(name) }; size[sub] = (size[sub] or 0) + 1 end
    end
    local plan = {}
    for i = 1, count do
        local r = roster[i]
        if r and r.want and r.want ~= r.sub and r.want <= 8 then
            if (size[r.want] or 0) < 5 then
                plan[#plan + 1] = { i = i, name = r.name, to = r.want }
                size[r.sub], size[r.want] = size[r.sub] - 1, (size[r.want] or 0) + 1
                r.sub = r.want
            else
                for j = 1, count do
                    local o = roster[j]
                    if o and o.sub == r.want and o.want ~= r.want then
                        plan[#plan + 1] = { i = i, j = j, name = r.name, to = r.want }
                        o.sub, r.sub = r.sub, r.want
                        break
                    end
                end
            end
        end
    end
    return plan
end

-- ONE move of the plan per call: SetRaidSubgroup / SwapRaidSubgroup are protected, so each needs its own hardware click (the button's
-- OnClick, never an event or a timer) and none runs in combat. -> moves still to go after this one, or nil when not allowed / in combat
function R.ApplyLayout()
    if pc(_G.InCombatLockdown) then return nil end
    local plan = R.LayoutPlan()
    if not plan then return nil end
    local m = plan[1]
    if not m then return 0 end
    if m.j then pc(_G.SwapRaidSubgroup, m.i, m.j) else pc(_G.SetRaidSubgroup, m.i, m.to) end
    return #plan - 1
end

-- the invite strip at the bottom of the Calendar page (GuildTabs.lua): next raid, how many to invite, the two buttons, the warnings
R.STRIP_H = 40
function R.Strip(parent)
    local T = ns.Theme
    if not (T and _G.CreateFrame) then return nil end
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetHeight(R.STRIP_H)
    f.text = T.Text(f, "", T.C.text); f.text:SetPoint("TOPLEFT", 0, -4); f.text:SetPoint("RIGHT", f, "RIGHT", -256, 0); f.text:SetWordWrap(false)
    f.warn = T.Text(f, "", T.C.gold); f.warn:SetPoint("TOPLEFT", 0, -24); f.warn:SetPoint("RIGHT", f, "RIGHT", -212, 0); f.warn:SetWordWrap(false)
    f.lay = T.Button(f, "Apply groups", 124, function()
        local m = R.ApplyLayout()
        if m == nil then say("TorporSim raid: groups need a saved comp, a raid group, you as leader or assistant, and no combat")
        elseif m == 0 then say("TorporSim raid: everyone is in their comp group")
        else say("TorporSim raid: moved one, %d to go (click again)", m) end
        R.StripRefresh(f)
    end, true, 20)
    f.lay:SetPoint("TOPRIGHT", 0, 0)
    f.lay.tip = "Moves one raid member per click into the group the officers saved on the site (raid leader or assistant, not in combat)"
    f.inv = T.Button(f, "Invite signed-up", 124, function()
        local who = R.InviteNext()
        if who then say("TorporSim raid: invited %s", who) end
        R.StripRefresh(f)
    end, true, 20)
    f.inv:SetPoint("RIGHT", f.lay, "LEFT", -6, 0)
    f.inv.tip = "Invites the next signed-up player: one per click"
    -- the personal list (F278): invite all (one per click) and disband (a secure /uninvite macro button laid over the button)
    f.dis = T.Button(f, "Disband", 70, function() end, false, 20)
    f.dis:SetPoint("BOTTOMRIGHT", 0, 0)
    f.dis.tip = "Removes everyone from your group (you must lead it); not the leader: leaves the group. One click each."
    f.dis.tipBase = f.dis.tip
    f.dis.secure = R.DisbandButton(f, f.dis)
    if not f.dis.secure then f.dis.tip = f.dis.tipBase .. "\nNot available in combat" end
    f.list = T.Button(f, "Invite list", 124, function()
        local who = R.ListInviteNext()
        if who then say("TorporSim invite list: invited %s", who) end
        R.StripRefresh(f)
    end, false, 20)
    f.list:SetPoint("RIGHT", f.dis, "LEFT", -6, 0)
    f.list.tip = "Invites the next name of your personal list: one per click, up to a full party (/tsim invitelist add <name>)"
    f:Hide()
    return f
end
-- -> true when there is a next raid to show
function R.StripRefresh(f)
    if not f then return false end
    local n = R.NextRaid()
    local mine = R.ListCount()
    if not n and mine == 0 then f:Hide(); return false end
    local left = mine > 0 and R.ListToInvite() or 0
    if f.list then
        f.list:SetText(left > 0 and ("Invite list (" .. left .. ")") or "Invite list")
        if f.list.SetEnabled then f.list:SetEnabled(left > 0) end
        f.list:SetShown(mine > 0)
    end
    if f.dis and not f.dis.secure and not inCombat() then -- built in combat: try again now
        f.dis.secure = R.DisbandButton(f, f.dis); f.dis.tip = f.dis.tipBase
    end
    if f.dis then f.dis:SetShown(mine > 0 or n ~= nil) end
    if not n then
        f.text:SetText(string.format("Invite list: %.0f names, %.0f to invite", mine, left))
        f.inv:Hide(); f.lay:Hide(); f.warn:SetText(""); f.warn.tip = nil
        f:Show()
        return true
    end
    f.inv:Show(); f.lay:Show()
    local yes = 0
    for _, e in ipairs(n.list) do if e.status == "yes" then yes = yes + 1 end end
    local left = R.ToInvite()
    f.text:SetText(string.format("Next raid: %s, %s - %d signed up, %d to invite", n.event, (_G.date or os.date)("%a %d %b %H:%M", n.start), yes, left))
    f.inv:SetText(left > 0 and ("Invite signed-up (" .. left .. ")") or "Invite signed-up")
    if f.inv.SetEnabled then f.inv:SetEnabled(left > 0) end
    local plan = R.LayoutPlan()
    f.lay:SetText(plan and #plan > 0 and ("Apply groups (" .. #plan .. ")") or "Apply groups")
    if f.lay.SetEnabled then f.lay:SetEnabled(n.comp ~= nil) end
    local w = R.Warnings(n)
    f.warn:SetText(table.concat(w, " - "))
    f.warn.tip = #w > 0 and w or nil
    f:Show()
    return true
end

---------------------------------------------------------------- party inspect cards (F198; spec naowh-group-inspect.md, score per naowh-gear-score.md)
-- While the Raid page's card view is open: one inspect at a time (DELAY apart, TIMEOUT for the answer), never in combat, never over
-- the player's own inspect window or a running /tsim raid export. Members who run TorporSim (they answered the lane's version ask)
-- go last. A card: score (epic-equivalent item level), item level, enchanted x/11, TorporSim version ("ask them to update" when older).
R.STALE = 600 -- F063: a read is kept 10 min
R.SWAP_GRACE = 5
-- slot weights and quality lines: our own fit (wow-forever-cleanroom/tools/build-naowh-gear-score-fit.mjs, 2026-12-11)
R.WEIGHT = { [1] = 1, [7] = 1, [5] = 1, [6] = 0.78, [3] = 0.77, [10] = 0.76, [8] = 0.76, [17] = 0.76, [9] = 0.57, [15] = 0.56, [2] = 0.52,
    [11] = 0.5, [12] = 0.5, [16] = 0.48, [13] = 0.42, [14] = 0.42, [18] = 0.30 }
local LINE = { [2] = { 0.70, -5.2 }, [3] = { 0.82, -2.0 } }
local WSUM = 0
for _, w in pairs(R.WEIGHT) do WSUM = WSUM + w end
local function info(l)
    local f = (_G.C_Item and _G.C_Item.GetItemInfo) or _G.GetItemInfo
    if type(f) ~= "function" then return nil end
    local ok, _, _, q, il, _, _, _, _, loc = pcall(f, l) -- 9 returns: Raid.lua's pc() keeps only 4
    if not ok then return nil end
    local d = _G.C_Item and _G.C_Item.GetDetailedItemLevelInfo
    il = tonumber((d and pc(d, l))) or tonumber(NS(il))
    return tonumber(NS(q)), il, NS(loc)
end
local function epicLevel(q, il)
    if q >= 4 then return il end
    local g = LINE[2]
    local ln = LINE[q] or { g[1] * 0.5, g[2] * 0.5 } -- poor and common: half the green line
    return math.max(0, ln[1] * il + ln[2])
end
-- -> score (one decimal scale of item level) | nil while an item is not loaded
function R.Score(unit)
    local sum, twoHand = 0, false
    for _, slot in ipairs({ 16, 17, 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 18 }) do
        local l = pc(_G.GetInventoryItemLink, unit, slot)
        if l and not (slot == 17 and twoHand) then
            local q, il, loc = info(l)
            if not q or not il then return nil end
            local w = R.WEIGHT[slot]
            if slot == 16 and loc == "INVTYPE_2HWEAPON" then twoHand, w = true, R.WEIGHT[16] + R.WEIGHT[17] end
            sum = sum + w * epicLevel(q, il)
        end
    end
    return sum / WSUM
end
-- F063 grade: share of the reference for the level, coloured like item quality (grey <20%, white, green 40%, blue 60%, purple 80%,
-- orange 95%). Reference = a full epic set at your level, floored at full blues 5 levels ahead (low levels).
-- ponytail: reference by formula; best(level) from the item table (spec s4) once the raid-exclusion list filters that table
local GRADE = { { 0.95, "ff8000" }, { 0.8, "a335ee" }, { 0.6, "0070dd" }, { 0.4, "1eff00" }, { 0.2, "ffffff" }, { 0, "9d9d9d" } }
-- -> share (0..1), "rrggbb" | nil
function R.Grade(score, level)
    score, level = tonumber(score), tonumber(level)
    if not score then return nil end
    level = math.max(1, level or 60)
    local share = math.min(1, score / math.max(level, 0.82 * (level + 5) - 2))
    for _, g in ipairs(GRADE) do if share >= g[1] - 1e-9 then return share, g[2] end end
end
-- the roster chip: "Score 52.3" with the number in its grade colour
function R.Chip(score, level)
    local _, c = R.Grade(score, level)
    if not c then return "Score -" end
    return string.format("Score |cff%s%.1f|r", c, score)
end
-- plain average of the worn items' levels (when C_PaperDollInfo.GetInspectItemLevel is missing)
function R.AvgItemLevel(unit)
    local sum, n = 0, 0
    for slot in pairs(R.WEIGHT) do
        local l = pc(_G.GetInventoryItemLink, unit, slot)
        local il
        if l then local _; _, il = info(l) end -- not `l and info(l)`: that keeps one value
        if il then sum, n = sum + il, n + 1 end
    end
    return n > 0 and sum / n or nil
end
local ENCH_SLOTS = { 1, 3, 15, 5, 9, 10, 7, 8, 16, 17, 18 }
local ENCH_OFF = { INVTYPE_WEAPON = true, INVTYPE_SHIELD = true, INVTYPE_WEAPONOFFHAND = true }
local ENCH_RANGED = { INVTYPE_RANGED = true, INVTYPE_RANGEDRIGHT = true }
-- -> enchanted, enchantable (an empty slot, a held off-hand, wands and relics do not count)
function R.Enchants(unit)
    local have, of = 0, 0
    for _, slot in ipairs(ENCH_SLOTS) do
        local l = pc(_G.GetInventoryItemLink, unit, slot)
        if l then
            local _, _, loc = info(l)
            local can = (slot == 17 and ENCH_OFF[loc]) or (slot == 18 and ENCH_RANGED[loc]) or (slot ~= 17 and slot ~= 18)
            if can then
                of = of + 1
                if (tonumber(tostring(l):match("item:%d+:(%d*)")) or 0) > 0 then have = have + 1 end
            end
        end
    end
    return have, of
end
local function vparts(v) local a, b, c = tostring(v or ""):match("^(%d+)%.(%d+)%.?(%d*)"); return tonumber(a), tonumber(b), tonumber(c) or 0 end
-- a older than b, number by number ("0.5.22" < "0.5.24"; "-dev" suffixes ignored)
function R.Older(a, b)
    local a1, a2, a3 = vparts(a)
    local b1, b2, b3 = vparts(b)
    if not (a1 and b1) then return false end
    if a1 ~= b1 then return a1 < b1 end
    if a2 ~= b2 then return a2 < b2 end
    return a3 < b3
end
local function myVersion()
    local get = (_G.C_AddOns and _G.C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    return tostring(pc(get, "TorporSim", "Version") or "0.0.0")
end

local board = { open = false, recs = {}, nextAt = 0 }
local versions, lastAnswer = {}, -math.huge
local function lane() return ns.RaidHelp and ns.RaidHelp.Lane end
-- the lane's kind V: "?" asks, anything else is the sender's version (answered at most once per 10 s)
function R.OnVersion(sender, body)
    local RH = ns.RaidHelp
    if body == "?" then
        if clock() - lastAnswer >= 10 and lane() then lastAnswer = clock(); lane().Send("V", myVersion()) end
        return
    end
    if not tostring(body):match("^%d+%.%d+[%.%d]*[%w%-]*$") or #body > 20 then return end
    local u = RH and RH.UnitOf(sender)
    local g = u and pc(_G.UnitGUID, u)
    if g then versions[g] = body end
end
local function members()
    local out = {}
    for _, u in ipairs(groupUnits()) do
        local g = pc(_G.UnitGUID, u)
        if g and not pc(_G.UnitIsUnit, u, "player") then
            local rec = board.recs[g] or { guid = g }
            board.recs[g] = rec
            rec.unit, rec.name = u, pc(_G.UnitName, u) or u
            local _, cls = pc(_G.UnitClass, u)
            rec.class, rec.level = cls, pc(_G.UnitLevel, u)
            rec.version = versions[g]
            rec.old = rec.version and R.Older(rec.version, myVersion()) or false
            out[#out + 1] = rec
        end
    end
    return out
end
function R.Cards() return members() end
function R.BoardIsOpen() return board.open end
local ticker
function R.BoardOpen()
    board.open = true
    if lane() then lane().Send("V", "?") end
    local T = _G.C_Timer
    if not ticker and T and T.NewTicker then ticker = T.NewTicker(0.5, function() pcall(R.BoardTick) end) end
    R.BoardTick()
end
function R.BoardClose()
    board.open, board.pending = false, nil
    if ticker then ticker:Cancel(); ticker = nil end
end
-- re-inspect one member now (the card's button)
function R.Reinspect(guid) local r = board.recs[guid]; if r then r.readAt = nil; board.nextAt = 0; R.BoardTick() end end
function R.BoardTick()
    if board.open and R.BoardShown and not R.BoardShown() then R.BoardClose() end -- scan only while the card view is on screen
    if not board.open or run or pc(_G.InCombatLockdown) then return end
    local IF = _G.InspectFrame
    if IF and IF.IsShown and IF:IsShown() then return end
    local t = clock()
    local p = board.pending
    if p then
        if t - p.at < TIMEOUT then return end
        if board.recs[p.guid] then board.recs[p.guid].state = "no answer" end
        board.pending, board.nextAt = nil, t + DELAY
    end
    if t < board.nextAt then return end
    local pick
    for _, rec in ipairs(members()) do
        local fresh = rec.readAt and t - rec.readAt <= R.STALE
        if not fresh and pc(_G.UnitIsConnected, rec.unit) and inRange(rec.unit) then
            if not pick or (pick.version and not rec.version) then pick = rec end
        elseif not fresh then rec.state = pc(_G.UnitIsConnected, rec.unit) and "too far" or "offline" end
    end
    if not pick then return end
    pick.state = "being inspected"
    board.pending = { guid = pick.guid, unit = pick.unit, at = t }
    pc(_G.NotifyInspect, pick.unit)
end
-- a member's gear changed (UNIT_INVENTORY_CHANGED): their kept read goes stale now, not after 10 min (spec naowh-gear-score s5)
function R.OnInventoryChanged(unit)
    local g = NS(pc(_G.UnitGUID, unit))
    local rec = g and board.recs[g]
    -- the inspect itself can fire it as their items arrive: ignore the first seconds after a read, or the walk never ends
    if rec and rec.readAt and clock() - rec.readAt > R.SWAP_GRACE then rec.readAt = nil end
end
function R.BoardReady(guid)
    local p = board.pending
    if not p or guid ~= p.guid then return end -- another addon's inspect
    local rec = board.recs[guid]
    board.pending = nil
    board.nextAt = clock() + DELAY
    if not rec then return end
    rec.score = R.Score(p.unit)
    local avg = _G.C_PaperDollInfo and _G.C_PaperDollInfo.GetInspectItemLevel
    rec.ilvl = tonumber((avg and pc(avg, p.unit))) or R.AvgItemLevel(p.unit)
    rec.ench, rec.enchOf = R.Enchants(p.unit)
    rec.readAt, rec.state = clock(), "done"
    local IF = _G.InspectFrame
    if not (IF and IF.IsShown and IF:IsShown()) then pc(_G.ClearInspectPlayer) end
    if R.OnCards then pcall(R.OnCards) end
end

---------------------------------------------------------------- inspect side pane: Stats strip (F352; spec irs-stats s3.2.9, s10, s11)
-- A pane beside Blizzard's InspectFrame (hooked, never replaced): their headline statistics from the achievement comparison request
-- (Stats.lua), with "you" beside them when Compare is on. Opening Inspect queues the request after the gear inspect (1.5 s, never
-- in parallel); closing Inspect cancels the request it started. Their sheet is saved on this computer only.
R.STATS_DELAY = 1.5 -- ponytail: fixed wait for the gear inspect; chain on INSPECT_READY if probes show the two overlapping
local function statsOnInspect() return not (type(_G.TorporSimDB) == "table" and _G.TorporSimDB.statsInspect == false) end
local pane
function R.OnInspectShow()
    local IF, S = _G.InspectFrame, ns.Stats
    if R.StatsPane then pcall(R.StatsPane) end
    if not (S and IF and IF.unit) or not statsOnInspect() then return R.StatsPaneRefresh() end
    local ok, why, secs = S.Request(IF.unit, "inspect", R.STATS_DELAY)
    if pane then pane.state = why end
    R.StatsPaneRefresh(secs)
end
function R.OnInspectHide()
    local S = ns.Stats
    local p = S and S.Pending()
    if p and p.by == "inspect" then S.Cancel("closed") end
end
-- the pane (built the first time Inspect opens, parented to it so it hides with it)
function R.StatsPane()
    local IF, T = _G.InspectFrame, ns.Theme
    if pane or not (IF and IF.CreateFontString and T and _G.CreateFrame) then return pane end
    local f = T.Panel(IF, T.C.panel, T.C.border)
    f:SetSize(236, 196); f:SetPoint("TOPLEFT", IF, "TOPRIGHT", 4, -24)
    f.head = T.Heading(f, "Statistics", 13); f.head:SetPoint("TOPLEFT", 10, -8)
    f.who = T.Text(f, "", T.C.muted); f.who:SetPoint("TOPLEFT", 10, -26); f.who:SetPoint("RIGHT", -10, 0); f.who:SetWordWrap(false)
    f.colThem = T.Text(f, "", T.C.muted); f.colThem:SetPoint("TOPRIGHT", -66, -42); f.colThem:SetJustifyH("RIGHT")
    f.colYou = T.Text(f, "", T.C.muted); f.colYou:SetPoint("TOPRIGHT", -10, -42); f.colYou:SetJustifyH("RIGHT")
    f.rows = {}
    for i = 1, #ns.Stats.HEAD do
        local y = -56 - (i - 1) * 16
        local r = { label = T.Text(f, "", T.C.text), them = T.Text(f, "", T.C.white), you = T.Text(f, "", T.C.gold) }
        r.label:SetPoint("TOPLEFT", 10, y); r.label:SetWidth(104); r.label:SetWordWrap(false)
        r.you:SetPoint("TOPRIGHT", -10, y); r.you:SetWidth(52); r.you:SetJustifyH("RIGHT"); r.you:SetWordWrap(false)
        r.them:SetPoint("TOPRIGHT", -66, y); r.them:SetWidth(54); r.them:SetJustifyH("RIGHT"); r.them:SetWordWrap(false)
        f.rows[i] = r
    end
    f.status = T.Text(f, "", T.C.muted); f.status:SetPoint("BOTTOMLEFT", 10, 34); f.status:SetPoint("RIGHT", -10, 0); f.status:SetWordWrap(false)
    f.load = T.Button(f, "Load stats", 104, function()
        local u = _G.InspectFrame and _G.InspectFrame.unit
        if not u then return end
        local ok, why, secs = ns.Stats.Request(u, "button")
        f.state = why
        R.StatsPaneRefresh(secs)
    end, true, 20)
    f.load:SetPoint("BOTTOMLEFT", 8, 8)
    f.load.tip = "Ask the game for their lifetime statistics (one request at a time, 5 s apart). Saved on this computer only."
    f.cmp = T.Button(f, "", 112, function() ns.Stats.SetCompare(not ns.Stats.CompareOn()); R.StatsPaneRefresh() end, false, 20)
    f.cmp:SetPoint("BOTTOMRIGHT", -8, 8)
    f.cmp.tip = "Show your own number beside theirs (gains since last time are hidden while comparing)"
    pane = f
    ns.Stats.OnCompare = function() pcall(R.StatsPaneRefresh) end
    return f
end
-- the sheet shown: the last answer for the inspected GUID, else their newest saved sheet
local function shownSheet(guid)
    local S = ns.Stats
    local l = S.LastCompare()
    if l and l.sheet and l.guid == guid then return l.sheet end
    local h = S.History(guid)
    return h[#h]
end
function R.StatsPaneRefresh(secs)
    local f, S = pane, ns.Stats
    if not (f and S) then return end
    local unit = _G.InspectFrame and _G.InspectFrame.unit
    local guid = unit and NS(pc(_G.UnitGUID, unit))
    local sheet = guid and shownSheet(guid)
    local cmpOn = S.CompareOn()
    f.cmp:SetText(cmpOn and "Compare: on" or "Compare with me")
    local mine = cmpOn and sheet and not sheet.own and S.ReadOwn() or nil
    local age = sheet and sheet.at and sheet.at > 0 and S.Since(math.max(0, (tonumber((pc(_G.GetServerTime))) or sheet.at) - sheet.at))
    if age and age ~= "just now" and age ~= "yesterday" then age = age .. " ago" end
    f.who:SetText(sheet and ((sheet.name or "?") .. (age and (" - read " .. age) or "")) or "No statistics loaded yet")
    f.colThem:SetText(mine and "them" or ""); f.colYou:SetText(mine and "you" or "")
    local rows = sheet and S.Strip(sheet, mine) or {}
    for i, r in ipairs(f.rows) do
        local x = rows[i]
        local h = S.HEAD[i]
        r.label:SetText(h[2]); r.them:SetText(x and x.them or "-")
        r.you:SetText(x and (x.you or x.gain) or "")
        if x and x.you then ns.Theme.SetColor(r.you, ns.Theme.C.gold) elseif x then ns.Theme.SetColor(r.you, ns.Theme.C.green) end
    end
    local p = S.Pending()
    local l = S.LastCompare()
    local st
    if p and p.guid == guid then st = p.sent and "Loading statistics..." or string.format("Loads in %.0f s", math.max(1, secs or (p.at - (tonumber((pc(_G.GetTime))) or 0))))
    elseif l and l.guid == guid and l.why then st = S.MSG[l.why] or l.why
    elseif f.state and S.MSG[f.state] then st = S.MSG[f.state]
    elseif sheet and not sheet.own then st = "Saved on this computer only" end
    f.status:SetText(st or "")
    f:Show()
end
function R.HookInspect()
    local IF = _G.InspectFrame
    if R.inspectHooked or not (IF and IF.HookScript) or pc(_G.InCombatLockdown) then return end
    R.inspectHooked = true
    IF:HookScript("OnShow", function() pcall(R.OnInspectShow) end)
    IF:HookScript("OnHide", function() pcall(R.OnInspectHide) end)
end

---------------------------------------------------------------- F213 debuff sound: the game plays a sound when a chosen debuff lands on you
-- C_UnitAuras.AddAuraSound / RemoveAuraSound are HasRestrictions (naowh-raid-tools.md s2): registered out of combat on zone-in to a raid
-- instance, removed on leave. The game plays the sound, so no aura is read. Every call is pcall'd; a missing or refused API does nothing.
local SOUND_KIT = 8959 -- SOUNDKIT.RAID_WARNING fallback
local dsReg = {} -- [spellID] = true while registered with the client
local dsRetry = false -- a zone event came in combat: try again when combat ends
local DS_MAX = 40 -- cap on the saved spell list
local function dsList(create)
    local db = _G.TorporSimDB
    if type(db) ~= "table" then return {} end
    if type(db.raidDebuffSounds) ~= "table" then
        if not create then return {} end -- a read never writes SavedVariables
        db.raidDebuffSounds = {}
    end
    return db.raidDebuffSounds
end
local function dsOn()
    local S = ns.Settings
    return S and S.Get and S.Get("debuffSound") == true
end
local function dsApi()
    local A = _G.C_UnitAuras
    return type(A) == "table" and type(A.AddAuraSound) == "function" and type(A.RemoveAuraSound) == "function" and A or nil
end
local function dsInRaid()
    local f = _G.IsInInstance
    if type(f) ~= "function" then return false end
    local ok, inst, kind = pcall(f)
    return ok and NS(inst) and NS(kind) == "raid" or false
end
local function dsInCombat() return pc(_G.InCombatLockdown) and true or false end
local function dsValid(id) return type(id) == "number" and id == id and id >= 1 and id == math.floor(id) end

function R.DebuffList() local out = {}; for i, v in ipairs(dsList()) do out[i] = v end return out end
function R.DebuffAdd(id)
    if not dsValid(id) then return false end
    local l = dsList(true)
    for _, v in ipairs(l) do if v == id then return true end end
    if #l >= DS_MAX then return false end
    l[#l + 1] = id
    pcall(R.DebuffZone) -- a new spell takes effect in the raid now
    return true
end
function R.DebuffRemove(id)
    local l, hit = dsList(), false
    for i = #l, 1, -1 do if l[i] == id then table.remove(l, i); hit = true end end
    if dsReg[id] then
        if dsInCombat() then dsRetry = true -- DebuffZone drops the stale registration after combat
        else pcall(R.DebuffZone) end
    end
    return hit
end
function R.DebuffState()
    local n = 0
    for _ in pairs(dsReg) do n = n + 1 end
    return { api = dsApi() ~= nil, on = dsOn(), registered = n, listed = #dsList(), retry = dsRetry }
end
local function dsClear()
    local A = dsApi()
    for id in pairs(dsReg) do
        if A then pcall(A.RemoveAuraSound, id, "player") end
        dsReg[id] = nil
    end
end
-- zone change / login / combat end: in a raid and on -> every listed spell registered once; otherwise all removed. Nothing in combat.
function R.DebuffZone()
    dsRetry = false
    local A = dsApi()
    if not A then return false end
    if dsInCombat() then dsRetry = true return false end
    if not (dsOn() and dsInRaid()) then dsClear() return true end
    local kit = _G.SOUNDKIT and tonumber(NS(_G.SOUNDKIT.RAID_WARNING)) or SOUND_KIT
    local listed = {}
    for _, id in ipairs(dsList()) do listed[id] = true end
    for id in pairs(dsReg) do -- registered but no longer listed
        if not listed[id] then pcall(A.RemoveAuraSound, id, "player"); dsReg[id] = nil end
    end
    for _, id in ipairs(dsList()) do
        if not dsReg[id] then
            -- unknown-probe: argument order is a Forever question (evidence file); a refusal leaves the spell unregistered
            local ok, res = pcall(A.AddAuraSound, id, "player", kit)
            if ok and res ~= false then dsReg[id] = true end
        end
    end
    return true
end
function R.DebuffOnEvent(ev)
    if ev == "PLAYER_REGEN_ENABLED" and not dsRetry then return end
    R.DebuffZone()
end

---------------------------------------------------------------- F276: group XP panel (spec naowh-xp-and-rep.md 4.6)
-- Comm group lane, kind "X", consent "groupxp". Body "1;<level>;<xp>;<max>" (own numbers only, %.0f) or "?" (everyone send yours).
-- At most one frame per 2 s (the latest numbers win), nothing in combat (sent when it ends), rows by GUID of a current group member,
-- outsiders as "Non-guild <Class>", at most XP_MAX rows, a member who leaves leaves nothing behind. Session only, never saved.
R.XP_GAP, R.XP_MAX = 2, 40
local xpm, lastXP, xpTimer, xpDirty, xpN = {}, -math.huge, false, false, nil
local function maxLevel() local m = tonumber((pc(_G.GetMaxLevelForPlayerExpansion))); return m and m > 0 and m or nil end
function R.XPBody(level, xp, max) return string.format("1;%.0f;%.0f;%.0f", level, xp, max) end
function R.XPParse(body)
    if type(body) ~= "string" or #body > 40 then return nil end
    local l, x, m = body:match("^1;(%d+);(%d+);(%d+)$")
    l, x, m = tonumber(l), tonumber(x), tonumber(m)
    if not l or l < 1 or l > 100 or m < 1 or x > m then return nil end
    return { level = l, xp = x, max = m }
end
-- my level, xp, max | nil, why ("max level", "no xp")
function R.XPOwn(levelArg)
    local level = tonumber(levelArg) or tonumber((pc(_G.UnitLevel)))
    local xp, max = tonumber((pc(_G.UnitXP))), tonumber((pc(_G.UnitXPMax)))
    local top = maxLevel()
    if not level or (top and level >= top) then return nil, "max level" end
    if not xp or not max or max < 1 or pc(_G.IsXPUserDisabled) then return nil, "no xp" end
    return level, math.min(xp, max), max
end
local function inCombat() return (pc(_G.InCombatLockdown)) and true or false end
local function xpSend(body)
    if not (ns.Consent and ns.Consent.Get("groupxp")) then return nil, "consent" end
    if not (ns.Comm and ns.Comm.SendGroup) then return nil, "no comms" end
    if inCombat() then xpDirty = true; return nil, "combat" end
    local wait = R.XP_GAP - (clock() - lastXP)
    if wait > 0 then
        xpDirty = true
        if not xpTimer and after(wait + 0.05, function() xpTimer = false; if xpDirty then R.XPShare() end end) then xpTimer = true end
        return nil, "later"
    end
    local mid, why = ns.Comm.SendGroup("X", body)
    if mid or why == "later" then lastXP = clock(); xpDirty = false end
    return mid and true or nil, why
end
function R.XPShare(levelArg)
    local l, x, m = R.XPOwn(levelArg)
    if not l then xpDirty = false; return nil, x end
    return xpSend(R.XPBody(l, x, m))
end
function R.XPAsk() return xpSend("?") end

local function groupGuids()
    local g = {}
    for _, u in ipairs(groupUnits()) do local id = pc(_G.UnitGUID, u); if id then g[id] = u end end
    return g
end
function R.OnXPMsg(sender, body, _, guid)
    if type(guid) ~= "string" or not (ns.Consent and ns.Consent.Get("groupxp")) then return end -- the panel is part of the opt-in
    local g = groupGuids()
    if not g[guid] then return end
    if body == "?" then R.XPShare(); return end
    local p = R.XPParse(body)
    if not p then return end
    local top = maxLevel()
    if top and p.level >= top then xpm[guid] = nil; return end
    local n = 0
    for _ in pairs(xpm) do n = n + 1 end
    if not xpm[guid] and n >= R.XP_MAX then return end
    p.guild = ns.Comm and ns.Comm.InGuild and ns.Comm.InGuild(sender) and true or false
    xpm[guid] = p
    if R.OnCards then R.OnCards() end
end
function R.XPCount() local n = 0; for _ in pairs(xpm) do n = n + 1 end; return n end
function R.XPPrune()
    local g = groupGuids()
    for id in pairs(xpm) do if not g[id] then xpm[id] = nil end end
end
-- { { guid, label, class, level, xp, max, pct } } in group order; labels name guildmates, outsiders are "Non-guild <Class>"
function R.XPRows()
    local out = {}
    for _, u in ipairs(groupUnits()) do
        local id = pc(_G.UnitGUID, u)
        local p = id and xpm[id]
        if p then
            local _, cls = pc(_G.UnitClass, u)
            local nice = tostring(cls or "player"):lower():gsub("^%l", string.upper)
            out[#out + 1] = { guid = id, label = p.guild and tostring(pc(_G.UnitName, u) or "?") or ("Non-guild " .. nice), class = cls,
                level = p.level, xp = p.xp, max = p.max, pct = math.floor(p.xp * 100 / p.max + 0.5) }
        end
    end
    return out
end
function R.XPVisible() return #R.XPRows() > 0 end
function R.OnEvent(ev, arg)
    if ev == "PLAYER_XP_UPDATE" or ev == "PLAYER_LEVEL_UP" then
        if pc(_G.IsInGroup) then R.XPShare(ev == "PLAYER_LEVEL_UP" and arg or nil) end
    elseif ev == "PLAYER_REGEN_ENABLED" then
        if xpDirty then R.XPShare() end
    elseif ev == "GROUP_ROSTER_UPDATE" then
        R.XPPrune()
        local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
        if pc(_G.IsInGroup) and (not xpN or n > xpN) then R.XPShare() end -- someone joined: they ask nothing, I say mine
        xpN = n
        if R.OnCards then R.OnCards() end
    end
end

---------------------------------------------------------------- F177: raid readiness (durability, resistances, key items)
-- On a ready check each TorporSim sends one small "P" message on the group lane (RaidHelp.Lane, held while chat is locked down, never
-- sent in combat): worst durability percent, fire/nature/frost/shadow resistance, and a bit per key item. The numbers are read with
-- plain APIs for yourself only. A received row is kept in memory per group member (bounded, never saved); a player outside the guild
-- shows as "Non-guild <Class>". Spec: naowh-raid-tools.md s1 (ready check), PATTERNS.md (read your own, share small).
R.PREP_KEYS = { "onyxia", "ubrs", "scholo", "strat", "dm", "kroldok" } -- the Forever chains with a key item (Attune.lua); no excluded raid
R.PREP_RES = { "fire", "nature", "frost", "shadow" }
R.PREP_MAX, R.PREP_GAP = 40, 10
local prep, prepAt = {}, -math.huge

local function keyItem(id)
    for _, c in ipairs(ns.Attune and ns.Attune.CHAINS or {}) do if c.id == id then return c.item end end
end
R.KeyItem = keyItem
-- -> { dur = worst percent 0-100 | nil, res = { fire, nature, frost, shadow }, keys = { [chain id] = true } } for yourself
function R.Prep()
    local worst
    for slot = 1, 19 do
        local cur, max = pc(_G.GetInventoryItemDurability, slot)
        cur, max = tonumber(cur), tonumber(max)
        if cur and max and max > 0 then
            local p = math.floor(cur * 100 / max)
            if not worst or p < worst then worst = p end
        end
    end
    local res = {}
    for i, k in ipairs(R.PREP_RES) do
        local _, v = pc(_G.UnitResistance, "player", i + 1)
        res[k] = math.max(0, math.min(999, math.floor(tonumber(v) or 0)))
    end
    local keys = {}
    for _, id in ipairs(R.PREP_KEYS) do
        local item = keyItem(id)
        if item and ns.Attune and ns.Attune.HasItem and ns.Attune.HasItem(item) then keys[id] = true end
    end
    return { dur = worst, res = res, keys = keys }
end

-- "1|<dur 0-100, - unknown>|<fire>,<nature>,<frost>,<shadow>|<key bit mask>"
function R.PrepEncode(p)
    local mask = 0
    for i, id in ipairs(R.PREP_KEYS) do if p.keys and p.keys[id] then mask = mask + 2 ^ (i - 1) end end
    local r = {}
    for i, k in ipairs(R.PREP_RES) do r[i] = string.format("%.0f", math.max(0, math.min(999, tonumber(p.res and p.res[k]) or 0))) end
    return string.format("1|%s|%s|%.0f", p.dur and string.format("%.0f", math.max(0, math.min(100, p.dur))) or "-", table.concat(r, ","), mask)
end
-- -> table | nil (anything that is not exactly the format is dropped)
function R.PrepDecode(s)
    if type(s) ~= "string" or #s > 40 then return nil end
    local d, r1, r2, r3, r4, m = s:match("^1|(%-?%d*)|(%d+),(%d+),(%d+),(%d+)|(%d+)$")
    if not d then return nil end
    local out = { res = {}, keys = {} }
    if d ~= "-" then
        if #d == 0 or #d > 3 or d:sub(1, 1) == "-" then return nil end
        out.dur = tonumber(d)
        if out.dur > 100 then return nil end
    end
    for i, v in ipairs({ r1, r2, r3, r4 }) do
        if #v > 3 then return nil end
        out.res[R.PREP_RES[i]] = tonumber(v)
    end
    if #m > 3 then return nil end
    m = tonumber(m)
    if m >= 2 ^ #R.PREP_KEYS then return nil end
    for i, id in ipairs(R.PREP_KEYS) do if math.floor(m / 2 ^ (i - 1)) % 2 == 1 then out.keys[id] = true end end
    return out
end

-- never in combat; throttled; the lane itself waits while chat is locked down
function R.PrepSend()
    if not (ns.Consent and ns.Consent.Get and ns.Consent.Get("raidprep")) then return false end -- personal gear state: only after the player's own Yes (Settings > Privacy)
    if pc(_G.InCombatLockdown) or not pc(_G.IsInGroup) or not lane() then return false end
    if clock() - prepAt < R.PREP_GAP then return false end
    prepAt = clock()
    lane().Send("P", R.PrepEncode(R.Prep()))
    return true
end
function R.PrepOnEvent(e) if e == "READY_CHECK" then return R.PrepSend() end end

-- a "P" message from sender: kept only for members of my group
function R.OnPrep(sender, body)
    local p = R.PrepDecode(body)
    local RH = ns.RaidHelp
    local u = p and RH and RH.UnitOf(sender)
    local g = u and pc(_G.UnitGUID, u)
    if not g then return end
    if not prep[g] then
        local n = 0
        for _ in pairs(prep) do n = n + 1 end
        if n >= R.PREP_MAX then prep = {} end -- bounded: drop old rows rather than grow
    end
    p.unit, p.at = u, clock()
    prep[g] = p
end
function R.PrepFor(guid) return prep[guid] end
-- one card line: "Dur 40%  Fire 0  Nat 0  Frost 30  Shadow 10" (plain ASCII; durability under 50 percent in orange); nil until they answered
function R.PrepLine(p)
    if not p then return nil end
    local d = p.dur and string.format("Dur %.0f%%", p.dur) or "Dur -"
    if p.dur and p.dur < 50 then d = "|cffff9f1c" .. d .. "|r" end
    local r = p.res or {}
    return string.format("%s  Fire %.0f  Nat %.0f  Frost %.0f  Shadow %.0f", d, r.fire or 0, r.nature or 0, r.frost or 0, r.shadow or 0)
end
-- key item ids this member carries, in PREP_KEYS order
function R.PrepKeyItems(p)
    local out = {}
    for _, id in ipairs(R.PREP_KEYS) do local it = p and p.keys and p.keys[id] and keyItem(id); if it then out[#out + 1] = it end end
    return out
end
local function guildMember(name)
    if ns.Comm and ns.Comm.InGuild and pc(ns.Comm.InGuild, name) then return true end
    local GI = _G.C_GuildInfo
    return ((GI and GI.MemberExistsByName and pc(GI.MemberExistsByName, name)) or pc(_G.IsGuildMember, name)) and true or false
end
-- -> { { name, class, dur, fire, nature, frost, shadow, keys } } for the members of my group that answered
function R.PrepRows()
    local out = {}
    for _, u in ipairs(groupUnits()) do
        local g = pc(_G.UnitGUID, u)
        local p = g and prep[g]
        if p and not pc(_G.UnitIsUnit, u, "player") then
            local nm = pc(_G.UnitName, u)
            local cname, cls = pc(_G.UnitClass, u)
            local shown = nm and guildMember(nm) and nm or ("Non-guild " .. tostring(cname or cls or "?"))
            out[#out + 1] = { name = shown, class = cls, dur = p.dur, fire = p.res.fire, nature = p.res.nature, frost = p.res.frost,
                shadow = p.res.shadow, keys = p.keys, guid = g }
        end
    end
    return out
end

-- John read tools (F300); called from Tools.lua, which loads after this file. Nothing here is protected.
function R.RegisterPrepTools(reg, cut)
    reg("autolog.status", { kind = "read", desc = "Whether the combat log to file (WoWCombatLog.txt) is on, whether the raid auto-start setting is on, and if we started it",
        returns = "{ setting, logging, known, ours, raid }", run = function() return R.AutoLogStatus() end })
    for _, v in ipairs({ { "enable", true, "Turn on" }, { "disable", false, "Turn off" } }) do
        reg("autolog." .. v[1], { kind = "prepare", desc = v[3] .. " the setting that logs raids to the combat log file (a button for the player to press)",
            returns = "{ prepared = label }",
            run = function()
                if not ns.Settings then error("settings not loaded", 0) end
                return { label = v[3] .. ": combat log to file in raids", click = function() ns.Settings.Set("autoCombatLog", v[2]); R.AutoLogUpdate() end }
            end })
    end
    reg("raid.durability", { kind = "read", desc = "Your worst equipped-item durability percent and the group members' who answered a ready check (names: guild only)",
        returns = "{ me = percent | nil, group = { { name, dur } } }",
        run = function()
            local g = {}
            for i, r in ipairs(R.PrepRows()) do if i <= 10 then g[#g + 1] = { name = cut(r.name, 24), dur = r.dur } end end
            return { me = R.Prep().dur, group = g }
        end })
    reg("raid.resists", { kind = "read", desc = "Your fire, nature, frost and shadow resistance and the group members' who answered a ready check",
        returns = "{ me = { fire, nature, frost, shadow }, group = { { name, fire, nature, frost, shadow } } }",
        run = function()
            local g = {}
            for i, r in ipairs(R.PrepRows()) do
                if i <= 8 then g[#g + 1] = { name = cut(r.name, 24), fire = r.fire, nature = r.nature, frost = r.frost, shadow = r.shadow } end
            end
            return { me = R.Prep().res, group = g }
        end })
    reg("raid.keyitems", { kind = "read", desc = "Which dungeon and raid key items you carry (bags, bank, keyring) and how many group members carry each",
        returns = "{ me = { chain id = true }, group = { chain id = count } }",
        run = function()
            local n = {}
            for _, r in ipairs(R.PrepRows()) do for id in pairs(r.keys or {}) do n[id] = (n[id] or 0) + 1 end end
            return { me = R.Prep().keys, group = n }
        end })
end

-- F183: auto /combatlog to the client's file (WoWCombatLog.txt) while inside a raid instance. Setting autoCombatLog (default off).
-- Starts on entering, stops on leaving, only when the state differs; a log the player already had on is never turned off.
-- Addons still get no combat events: this only asks the client to write its own file. All client calls under pcall, never in combat.
local function logState()
    local C = _G.C_ChatInfo
    if C and type(C.IsLoggingCombat) == "function" then
        local ok, v = pcall(C.IsLoggingCombat)
        if ok and type(v) == "boolean" then return v end
    end
    if type(_G.LoggingCombat) == "function" then
        local ok, v = pcall(_G.LoggingCombat)
        if ok and type(v) == "boolean" then return v end
        if ok and v == 1 then return true end
    end
    return nil -- unknown: touch nothing
end
local function logSet(on)
    if type(_G.LoggingCombat) ~= "function" then return false end
    pcall(_G.LoggingCombat, on and true or false)
    return logState() == (on and true or false)
end
local function alDb()
    if type(_G.TorporSimDB) ~= "table" then return {} end
    if type(_G.TorporSimDB.autolog) ~= "table" then _G.TorporSimDB.autolog = {} end
    return _G.TorporSimDB.autolog
end
local function alWanted() return ns.Settings and ns.Settings.Get and ns.Settings.Get("autoCombatLog") == true end
local function inRaidInstance()
    local ok, inst, kind = pcall(function() return _G.IsInInstance() end)
    if not ok then return false end
    inst, kind = NS(inst), NS(kind)
    return inst == true and kind == "raid"
end
local function inFight() return type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() and true or false end

function R.AutoLogStatus()
    local want, now, d = alWanted(), logState(), alDb()
    return { setting = want, logging = now == true, known = now ~= nil, ours = d.ours == true, raid = inRaidInstance() }
end

function R.AutoLogUpdate()
    local ok = pcall(function()
        local d, want, raid = alDb(), alWanted(), inRaidInstance()
        if inFight() then return end -- out of combat only; PLAYER_REGEN_ENABLED calls again
        local now = logState()
        if now == nil then return end
        if want and raid then
            if not now then
                if logSet(true) then d.ours = true; say("Combat log to file: on for this raid (stops when you leave).")
                else say("Combat log to file: could not be started.") end
            end
        elseif d.ours then
            if now then
                if logSet(false) then say("Combat log to file: off.") else return end
            end
            d.ours = nil
        end
    end)
    return ok
end
-- F183 end

---------------------------------------------------------------- Party loot method keeper (F279)
-- spec naowh-questing-small.md s4. Off by default (setting lootKeep). When you lead a PARTY (never a raid) and the loot method is not the
-- one you chose (lootKeepMethod, free-for-all unless changed), set it again from a group event. Never in combat (retried when combat
-- ends), never as a non-leader, at most one try per LOOT_GAP seconds. C_PartyInfo.SetLootMethod is HasRestrictions in the ledger
-- (forever_api unknown-probe): missing API, HasRestrictions() true, or a throwing call just means "do nothing".
R.LOOT_GAP = 5
R.LootKeepEvents = { GROUP_ROSTER_UPDATE = true, PARTY_LEADER_CHANGED = true, PARTY_LOOT_METHOD_CHANGED = true, PLAYER_REGEN_ENABLED = true }
local lootLast
local lootGap = R.LOOT_GAP -- grows when the method is changed right after our own set (someone or something reverts it)
local ENUM_NAME = { [0] = "freeforall", [1] = "roundrobin", [2] = "master", [3] = "group", [4] = "needbeforegreed" } -- Enum.LootMethod (probe on Forever)
-- the current method name, or "unknown" (no getter, or an enum we cannot name)
function R.LootCurrent()
    local cur = pc(_G.GetLootMethod)
    local CP = _G.C_PartyInfo
    if cur == nil and type(CP) == "table" and type(CP.GetLootMethod) == "function" then cur = pc(CP.GetLootMethod) end
    if type(cur) == "number" then cur = ENUM_NAME[cur] end
    return type(cur) == "string" and cur or "unknown"
end
local function opt(k) local S = ns.Settings; return S and S.Get and S.Get(k) end

function R.LootKeepMethod()
    local m = opt("lootKeepMethod")
    return (m == "freeforall" or m == "roundrobin" or m == "group" or m == "needbeforegreed") and m or "freeforall"
end

-- -> true (set), or false, why
function R.LootKeepTick()
    if not opt("lootKeep") then return false, "off" end
    if type(_G.InCombatLockdown) == "function" and pc(_G.InCombatLockdown) then return false, "combat" end
    if not pc(_G.IsInGroup) then return false, "no group" end
    if pc(_G.IsInRaid) then return false, "raid" end
    if not pc(_G.UnitIsGroupLeader, "player") then return false, "not leader" end
    local CP = _G.C_PartyInfo
    if type(CP) ~= "table" or type(CP.SetLootMethod) ~= "function" then return false, "no api" end
    if type(CP.HasRestrictions) == "function" and pc(CP.HasRestrictions) then return false, "restricted" end
    local want = R.LootKeepMethod()
    local cur = R.LootCurrent()
    if cur == "unknown" then return false, "unknown" end -- never set blindly
    if cur == want then lootGap = R.LOOT_GAP; return false, "already" end
    local t = clock()
    if lootLast and t - lootLast < lootGap then return false, "throttled" end
    lootLast = t
    -- the client takes Enum.LootMethod (a number), never the name; the live enum when the client has it, else the table above
    local en = type(_G.Enum) == "table" and type(_G.Enum.LootMethod) == "table" and _G.Enum.LootMethod or nil
    local num = en and en[({ freeforall = "Freeforall", roundrobin = "Roundrobin", group = "Group", needbeforegreed = "Needbeforegreed" })[want]]
    if type(num) ~= "number" then for k, v in pairs(ENUM_NAME) do if v == want then num = k end end end
    if not pcall(CP.SetLootMethod, num) then return false, "refused" end
    return true
end

function R.OnLootEvent(ev)
    if not R.LootKeepEvents[ev] then return end
    if ev == "PARTY_LOOT_METHOD_CHANGED" and lootLast and clock() - lootLast < lootGap and R.LootCurrent() ~= R.LootKeepMethod() then
        lootGap = math.min(lootGap * 2, 60) -- changed right after our own set: back off
    end
    return R.LootKeepTick()
end

-- John tools (F300): read the state, set the preference. The addon logic above does the SetLootMethod; John never does.
-- Tools.lua loads after this file, so this runs from the login events (idempotent: Register refuses a duplicate).
local METHODS = { "freeforall", "roundrobin", "group", "needbeforegreed" }
function R.RegisterTools()
    local Tools = ns.Tools
    if not (Tools and Tools.Register) then return end
    Tools.Register("party.keeper_get", { kind = "read", desc = "Party loot method keeper: is it on, which method, and the current group state",
        returns = "{ on, method, current | nil, leader, raid, group }",
        run = function()
            return { on = opt("lootKeep") and true or false, method = R.LootKeepMethod(), current = R.LootCurrent(),
                leader = pc(_G.UnitIsGroupLeader, "player") and true or false, raid = pc(_G.IsInRaid) and true or false,
                group = pc(_G.IsInGroup) and true or false }
        end })
    Tools.Register("party.keeper_set", { kind = "action", desc = "Turn the party loot method keeper off and/or choose its method (turning it on is the player's click in Settings) (the addon applies it when you lead a party)",
        args = { on = { type = "boolean" }, method = { type = "enum", values = METHODS } }, returns = "true",
        run = function(a)
            local S = ns.Settings
            if not (S and S.Set) then error("no settings", 0) end
            if a.on == true then error("turning it on is a click in Settings", 0) end
            if a.method ~= nil then S.Set("lootKeepMethod", a.method) end
            if a.on == false then S.Set("lootKeep", false) end
            return true
        end })
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    f:RegisterEvent("INSPECT_READY")
    f:RegisterEvent("UNIT_INVENTORY_CHANGED")
    f:RegisterEvent("ADDON_LOADED")
    f:RegisterEvent("PLAYER_LOGIN")
    f:RegisterEvent("PLAYER_REGEN_ENABLED")
    f:RegisterEvent("PLAYER_ENTERING_WORLD")
    f:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    pcall(f.RegisterEvent, f, "READY_CHECK")
    for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ZONE_CHANGED_NEW_AREA" }) do pcall(f.RegisterEvent, f, e) end -- F183
    for _, e in ipairs({ "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "GROUP_ROSTER_UPDATE" }) do pcall(f.RegisterEvent, f, e) end -- F276 group XP
    for e in pairs(R.LootKeepEvents) do if e ~= "PLAYER_REGEN_ENABLED" then pcall(f.RegisterEvent, f, e) end end
    f:SetScript("OnEvent", Guard("Raid.OnEvent", function(_, ev, arg)
        if ev == "PLAYER_REGEN_ENABLED" or ev == "PLAYER_ENTERING_WORLD" or ev == "ZONE_CHANGED_NEW_AREA" then pcall(R.DebuffOnEvent, ev) end
        if ev == "PLAYER_ENTERING_WORLD" or ev == "ZONE_CHANGED_NEW_AREA" then R.AutoLogUpdate(); after(2, R.AutoLogUpdate); return end -- F183: again once the instance info settles
        if R.LootKeepEvents[ev] then pcall(R.OnLootEvent, ev) end
        if ev == "ADDON_LOADED" or ev == "PLAYER_LOGIN" then pcall(R.RegisterTools) end
        if ev == "PLAYER_XP_UPDATE" or ev == "PLAYER_LEVEL_UP" or ev == "GROUP_ROSTER_UPDATE" then R.OnEvent(ev, NS(arg)) -- F276 group XP (the loot keeper above also sees GROUP_ROSTER_UPDATE)
        elseif ev == "READY_CHECK" then R.PrepOnEvent(ev)
        elseif ev == "UNIT_INVENTORY_CHANGED" then R.OnInventoryChanged(arg)
        elseif ev == "ADDON_LOADED" or ev == "PLAYER_LOGIN" or ev == "PLAYER_REGEN_ENABLED" then R.HookInspect(); R.OnEvent(ev); R.AutoLogUpdate()
        elseif R.LootKeepEvents[ev] then -- handled above (the loot keeper)
        else R.OnInspectReady(NS(arg)) end
    end))
end

---------------------------------------------------------------- raid cooldown list + AOE-taunt hold line (F212)
-- Spec naowh-raid-cooldowns.md s4.1/4.2/4.5/4.6, clean-room. Nothing here needs an addon message during a fight: a member's cooldown starts
-- from their UNIT_SPELLCAST_SUCCEEDED (payload may be secret: the spell id is then read from the cast GUID's 6th dash field, else the
-- cast is only counted), is replaced by what that member shares (lane kind "C", outside the chat lockdown), and an unknown row says
-- "ready?", never "ready". Own cooldowns in combat: last cast + the duration learned out of combat; the secret cooldown is never read.
-- The list and the taunt line are drawn as a column of the Tracker run window (Tracker.CdLines), names stay local.
local C = {}
R.Cds = C
C.HOLD, C.MIN_CD, C.MAX_CD, C.USES_MAX = 6, 5, 1800, 300 -- AOE-taunt hold (s, re-measure on Forever); cooldown clamp; uses kept per session
C.GROUPS = { "ext", "def", "util", "taunt", "kick" } -- list order: externals, defensives, utility, AOE taunts, interrupts and stuns
-- cd in seconds (game facts, rank ids from the Forever client; the wago check is open, see the evidence file). buff: leaves an aura the presence sensor can see
C.SPELLS = {
    { key = "powerinfusion", name = "Power Infusion", cd = 180, group = "ext", class = "PRIEST", ids = { 10060 }, buff = true },
    { key = "innervate", name = "Innervate", cd = 360, group = "ext", class = "DRUID", ids = { 29166 }, buff = true },
    { key = "protection", name = "Blessing of Protection", cd = 300, group = "ext", class = "PALADIN", ids = { 1022, 5599, 10278 }, buff = true },
    { key = "shieldwall", name = "Shield Wall", cd = 1800, group = "def", class = "WARRIOR", ids = { 871 }, buff = true },
    { key = "laststand", name = "Last Stand", cd = 600, group = "def", class = "WARRIOR", ids = { 12975 }, buff = true },
    { key = "frenzied", name = "Frenzied Regeneration", cd = 180, group = "def", class = "DRUID", ids = { 22842, 22895, 22896 }, buff = true },
    { key = "barkskin", name = "Barkskin", cd = 60, group = "def", class = "DRUID", ids = { 22812 }, buff = true },
    { key = "divineshield", name = "Divine Shield", cd = 300, group = "def", class = "PALADIN", ids = { 642, 1020 }, buff = true },
    { key = "iceblock", name = "Ice Block", cd = 300, group = "def", class = "MAGE", ids = { 45438 }, buff = true },
    { key = "evasion", name = "Evasion", cd = 300, group = "def", class = "ROGUE", ids = { 5277, 26669 }, buff = true },
    { key = "fearward", name = "Fear Ward", cd = 180, group = "util", class = "PRIEST", ids = { 6346 }, buff = true },
    { key = "tranquility", name = "Tranquility", cd = 600, group = "util", class = "DRUID", ids = { 740, 8918, 9862, 9863 } },
    { key = "recklessness", name = "Recklessness", cd = 1800, group = "util", class = "WARRIOR", ids = { 1719 }, buff = true },
    { key = "challengingshout", name = "Challenging Shout", cd = 600, group = "taunt", class = "WARRIOR", ids = { 1161 }, taunt = true },
    { key = "challengingroar", name = "Challenging Roar", cd = 600, group = "taunt", class = "DRUID", ids = { 5209 }, taunt = true },
    { key = "pummel", name = "Pummel", cd = 10, group = "kick", class = "WARRIOR", ids = { 6552, 6554 } },
    { key = "kick", name = "Kick", cd = 10, group = "kick", class = "ROGUE", ids = { 1766, 1767, 1768, 1769 } },
    { key = "counterspell", name = "Counterspell", cd = 30, group = "kick", class = "MAGE", ids = { 2139 } },
    { key = "earthshock", name = "Earth Shock", cd = 6, group = "kick", class = "SHAMAN", ids = { 8042, 8044, 8045, 8046, 10412, 10413, 10414 } },
}
local BY_ID, BY_KEY, GROUP_AT = {}, {}, {}
for i, g in ipairs(C.GROUPS) do GROUP_AT[g] = i end
for _, sp in ipairs(C.SPELLS) do
    BY_KEY[sp.key] = sp
    for _, id in ipairs(sp.ids) do BY_ID[id] = sp end
end
C.BY_ID, C.BY_KEY = BY_ID, BY_KEY

local function secretv(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function ctime() return tonumber((pc(_G.GetTime))) or 0 end
local function wall() return tonumber((pc(_G.time or os.time))) or 0 end
local function rh() return ns.RaidHelp end
local function partOn(p) local H = rh(); return H and H.PartOn and H.PartOn(p) and true or false end
local function active() return partOn("list") or partOn("taunt") or partOn("feast") end
local function inCombatNow() return pc(_G.InCombatLockdown) and true or false end

local rows, holds, uses, seen, learned = {}, {}, {}, {}, {} -- session only: guid -> row; guid..key -> hold; cast log; cast guids; own learned durations
local hidden, lastSig, nSeen = 0, nil, 0
function C.Reset() rows, holds, uses, seen, learned, hidden, lastSig, nSeen = {}, {}, {}, {}, {}, 0, nil, 0 end
function C.Hidden() return hidden end

-- "Cast-3-0-0-0-871-0000A" -> 871 (the 6th dash field); nil when the GUID is secret or has no id there
function C.IdFromGUID(g)
    if type(g) ~= "string" or secretv(g) then return nil end
    local n = 0
    for f in (g .. "-"):gmatch("([^-]*)-") do
        n = n + 1
        if n == 6 then return tonumber(f) end
    end
end
-- base cooldown, flat seconds and percent from talents (4.4; the inspect that fills them is open), clamped 5..1800
function C.Effective(base, flat, pct)
    local v = ((tonumber(base) or 0) + (tonumber(flat) or 0)) * (1 + (tonumber(pct) or 0))
    return math.min(C.MAX_CD, math.max(C.MIN_CD, v))
end
local function guidOf(unit) local g = pc(_G.UnitGUID, unit); return type(g) == "string" and not secretv(g) and g or nil end
local function pretty(cls) cls = tostring(cls or "?"):lower(); return (cls:gsub("^%l", string.upper)) end
local function rowOf(unit, make)
    local g = guidOf(unit)
    if not g then return nil end
    local r = rows[g]
    if not r and make then
        local _, cls = pc(_G.UnitClass, unit)
        local nm = (ns.UnitFullName and ns.UnitFullName(unit)) or pc(_G.UnitName, unit)
        if type(nm) ~= "string" or secretv(nm) then nm = "?" end
        r = { guid = g, name = nm, class = cls or "?", guild = unit == "player" or (pc(_G.UnitIsInMyGuild, unit) and true or false), spells = {} }
        rows[g] = r
    end
    if r then r.unit = unit end
    return r, g
end
local function refresh() local TR = ns.Tracker; if TR and TR.Refresh then pcall(TR.Refresh) end end

-- seconds left (0 = ready) and its source "cast" | "shared"; nil = no data (never claim ready)
function C.Left(unit, key)
    local r = rowOf(unit)
    local s = r and r.spells[key]
    if not s then return nil end
    return math.max(0, s.readyAt - ctime()), s.src
end
function C.Shares(unit) local r = rowOf(unit); return r and r.shares and true or false end

-- one cast of a group unit: UNIT_SPELLCAST_SUCCEEDED(unit, castGUID, spellID)
function C.OnCast(unit, castGUID, spellID)
    local id = (not secretv(spellID) and type(spellID) == "number") and spellID or C.IdFromGUID(castGUID)
    if not id then hidden = hidden + 1; return end
    local sp = BY_ID[id]
    if not sp then return end
    local r = rowOf(unit, true)
    if not r then hidden = hidden + 1; return end -- a secret GUID is never a key
    if type(castGUID) == "string" and not secretv(castGUID) then -- the same cast counts once
        if seen[castGUID] then return end
        if nSeen > 200 then seen, nSeen = {}, 0 end
        seen[castGUID], nSeen = true, nSeen + 1
    end
    local mine = unit == "player"
    local cd = C.Effective((mine and learned[sp.key]) or sp.cd, 0, 0)
    local t = ctime()
    r.spells[sp.key] = { readyAt = t + cd, src = "cast" }
    uses[#uses + 1] = { key = sp.key, id = sp.ids[1], guid = r.guid, name = r.name, class = r.class, guild = r.guild, at = wall() }
    if #uses > C.USES_MAX then table.remove(uses, 1) end
    if sp.taunt then holds[r.guid .. sp.key] = { who = r.name, key = sp.key, id = sp.ids[1], at = t } end
    if mine then
        local T = _G.C_Timer
        if T and T.After then
            T.After(0.3, function() pcall(C.Send) end)
            if not inCombatNow() then T.After(0.2, function() pcall(C.LearnOwn) end) end
        end
    end
    refresh()
end

-- the cooldown table {startTime, duration, ...}: both plain numbers, else nil (a secret one is never read)
local function plainCd(t)
    if type(t) ~= "table" then return nil end
    local st, d = t.startTime, t.duration
    if secretv(st) or secretv(d) or type(st) ~= "number" or type(d) ~= "number" then return nil end
    return st, d
end
local function known(sp)
    local B = _G.C_SpellBook
    for _, id in ipairs(sp.ids) do
        if (B and pc(B.IsSpellKnown, id)) or (not B and pc(_G.IsSpellKnown, id)) then return true end
    end
    return false
end
-- out of combat: learn my real durations (talents included) and what is running now. A GCD-long duration is not a cooldown.
function C.LearnOwn()
    if inCombatNow() then return end
    local S = _G.C_Spell
    local me = rowOf("player", true)
    if not (S and S.GetSpellCooldown and me) then return end
    for _, sp in ipairs(C.SPELLS) do
        if known(sp) then
            for _, id in ipairs(sp.ids) do
                local st, d = plainCd(pc(S.GetSpellCooldown, id))
                if st then
                    if d > 1.5 then
                        learned[sp.key] = d
                        me.spells[sp.key] = { readyAt = ctime() + math.max(0, st + d - ctime()), src = "cast" }
                    elseif d == 0 and not me.spells[sp.key] then me.spells[sp.key] = { readyAt = 0, src = "cast" } end
                    break
                end
            end
        end
    end
end
-- the live duration object of one of my spells (a display sink for Cooldown:SetCooldownFromDurationObject; never read as a number)
function C.OwnDuration(key)
    local sp, S = BY_KEY[key], _G.C_Spell
    if not (sp and S and S.GetSpellCooldownDuration) then return nil end
    local ok, d = pcall(S.GetSpellCooldownDuration, sp.ids[#sp.ids], true)
    return ok and d or nil
end

---------------------------------------------------------------- shared state (lane kind "C"): "spellID:ready_in,..." of the sender's own list
local function parse(body)
    local out = {}
    if type(body) ~= "string" or #body > 600 then return out end
    for id, left in body:gmatch("(%d+):(%d+)") do
        id, left = tonumber(id), tonumber(left)
        if BY_ID[id] and left <= 86400 and #out < 40 then out[#out + 1] = { sp = BY_ID[id], left = left } end
    end
    return out
end
function C.OnShared(sender, body)
    local H = rh()
    local unit = H and H.UnitOf and H.UnitOf(sender)
    if not unit then return end -- only my group is heard
    local r = rowOf(unit, true)
    if not r then return end
    r.shares = true
    local t = ctime()
    for _, e in ipairs(parse(body)) do
        r.spells[e.sp.key] = { readyAt = t + e.left, src = "shared" }
        local started = e.sp.cd - e.left
        local k = r.guid .. e.sp.key
        if e.sp.taunt and started >= 0 and started < 3 and not holds[k] then holds[k] = { who = r.name, key = e.sp.key, id = e.sp.ids[1], at = t - started } end
    end
    refresh()
end

-- my own list: "id:left,..." and the signature (each spell's absolute ready time rounded to 1 s)
local function ownBody()
    local me = rowOf("player")
    if not me then return nil end
    local parts, sig, t = {}, {}, ctime()
    for _, sp in ipairs(C.SPELLS) do
        local s = me.spells[sp.key]
        if s and known(sp) then
            local left = math.max(0, math.floor(s.readyAt - t + 0.5))
            parts[#parts + 1] = sp.ids[1] .. ":" .. left
            sig[#sig + 1] = sp.ids[1] .. "=" .. (left == 0 and 0 or math.floor(s.readyAt + 0.5))
        end
    end
    if #parts == 0 then return nil end
    return table.concat(parts, ","), table.concat(sig, ",")
end
-- hand my state to the lane (it holds it while the chat is locked down and retries a refused send); unchanged state is not resent
function C.Send()
    local H = rh()
    if not (H and H.Lane and active() and pc(_G.IsInGroup)) then return end
    local body, sig = ownBody()
    if not body or sig == lastSig then return end
    lastSig = sig
    H.Lane.Send("C", body)
end
-- at the release moments a held body is rebuilt first: its "ready_in" must be right at the flush, not at the hold
local function rebuild()
    local H = rh()
    if H and H.Lane and H.Lane.pending and H.Lane.pending.C then
        local body = ownBody()
        if body then H.Lane.pending.C = body else H.Lane.pending.C = nil end
    end
end

---------------------------------------------------------------- the AOE-taunt line
-- newest first: { who, left (whole seconds), key, id }
function C.Taunts()
    local t, out = ctime(), {}
    for k, h in pairs(holds) do
        local left = C.HOLD - (t - h.at)
        if left > 0 then out[#out + 1] = { who = h.who, left = math.ceil(left), key = h.key, id = h.id, at = h.at } else holds[k] = nil end
    end
    table.sort(out, function(a, b) return a.at > b.at end)
    return out
end

---------------------------------------------------------------- presence of a defensive / external buff on a member (F295 R3), nil = unknown
local PRES = { def = "cdDef", ext = "cdExt" }
function C.Up(unit, kind)
    local S = ns.Secrets
    if not (S and S.HasAura and PRES[kind]) then return nil end
    local ids = {}
    for _, sp in ipairs(C.SPELLS) do if sp.buff and sp.group == kind then for _, id in ipairs(sp.ids) do ids[#ids + 1] = id end end end
    local ok, v = pcall(S.HasAura, unit, PRES[kind], ids, false)
    if ok and type(v) == "boolean" then return v end
    return nil
end

---------------------------------------------------------------- the list (lines for the Tracker column)
local F -- the F347 tracker, built below
local function icon(sp)
    local S = _G.C_Spell
    local tex = S and S.GetSpellTexture and pc(S.GetSpellTexture, sp.ids[#sp.ids])
    return type(tex) == "number" and ("|T" .. tex .. ":12|t ") or ""
end
local function clock(s) s = math.max(0, math.floor(s + 0.5)); return string.format("%d:%02d", math.floor(s / 60), s % 60) end
local function units()
    local H = rh()
    local u = H and H.GroupUnits and H.GroupUnits() or {}
    local out = {}
    for _, x in ipairs(u) do out[#out + 1] = x end
    if not pc(_G.IsInRaid) then out[#out + 1] = "player" end
    return out
end
-- -> { { text, r, g, b, key } }: the hold lines first (newest on top), then the cooldown rows by group (known state, soonest first),
-- then "ready?" rows for members with no data on externals, defensives and AOE taunts. Never more than max.
function C.Lines(max)
    max = tonumber(max) or 14
    local out = {}
    if partOn("taunt") then
        for _, h in ipairs(C.Taunts()) do
            local sp = BY_KEY[h.key]
            out[#out + 1] = { text = icon(sp) .. h.who .. " holds, " .. h.left .. "s", r = 1, g = 0.55, b = 0.2, key = h.key }
        end
    end
    if partOn("list") then
        local known_, unknown = {}, {}
        for _, u in ipairs(units()) do
            local r = rowOf(u, true)
            if r then
                for _, sp in ipairs(C.SPELLS) do
                    if sp.class == r.class then
                        local s = r.spells[sp.key]
                        if s then known_[#known_ + 1] = { sp = sp, r = r, left = math.max(0, s.readyAt - ctime()) }
                        elseif sp.group == "ext" or sp.group == "def" or sp.group == "taunt" then unknown[#unknown + 1] = { sp = sp, r = r } end
                    end
                end
            end
        end
        table.sort(known_, function(a, b)
            if GROUP_AT[a.sp.group] ~= GROUP_AT[b.sp.group] then return GROUP_AT[a.sp.group] < GROUP_AT[b.sp.group] end
            if a.left ~= b.left then return a.left < b.left end
            return a.r.name < b.r.name
        end)
        table.sort(unknown, function(a, b)
            if GROUP_AT[a.sp.group] ~= GROUP_AT[b.sp.group] then return GROUP_AT[a.sp.group] < GROUP_AT[b.sp.group] end
            return a.r.name < b.r.name
        end)
        for _, e in ipairs(known_) do
            if e.left <= 0 then out[#out + 1] = { text = icon(e.sp) .. e.r.name .. " " .. e.sp.name .. " ready", r = 0.4, g = 0.9, b = 0.4, key = e.sp.key }
            else out[#out + 1] = { text = icon(e.sp) .. e.r.name .. " " .. e.sp.name .. " " .. clock(e.left), r = 0.9, g = 0.9, b = 0.9, key = e.sp.key } end
        end
        for _, e in ipairs(unknown) do out[#out + 1] = { text = icon(e.sp) .. e.r.name .. " " .. e.sp.name .. " ready?", r = 0.5, g = 0.5, b = 0.5, key = e.sp.key } end
    end
    local fl = F and F.Lines(3) or {} -- F347: after the cooldown rows, up to 3 of the cap
    while #out > max - #fl do table.remove(out) end
    for _, l in ipairs(fl) do out[#out + 1] = l end
    return out
end

-- the run's cooldown uses, one entry per (member, spell): { spell, key, name, class, guild, n }; names: the player's and guildmates',
-- everyone else "Non-guild <Class>" (TorporSync only forwards that). Window = wall time [t0, t1].
function C.RunSummary(t0, t1)
    local by, list = {}, {}
    for _, u in ipairs(uses) do
        if u.at >= (t0 or 0) and u.at <= (t1 or math.huge) then
            local k = u.guid .. u.key
            local e = by[k]
            if not e then
                e = { spell = u.id, key = u.key, name = u.guild and u.name or ("Non-guild " .. pretty(u.class)), class = u.class, guild = u.guild and true or false, n = 0 }
                by[k] = e; list[#list + 1] = e
            end
            e.n = e.n + 1
        end
    end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.spell < b.spell end)
    while #list > 60 do table.remove(list) end
    return list
end

-- my known tracked spells of the defensive, external and taunt groups, up to 4: { key, tex } for the swipe icons
function C.OwnSpells()
    local out, S = {}, _G.C_Spell
    for _, sp in ipairs(C.SPELLS) do
        if #out < 4 and (sp.group == "def" or sp.group == "ext" or sp.group == "taunt") and known(sp) then
            local tex = S and S.GetSpellTexture and pc(S.GetSpellTexture, sp.ids[#sp.ids])
            if tex then out[#out + 1] = { key = sp.key, tex = tex } end
        end
    end
    return out
end

-- John / Settings reads: privacy as in the run record
function C.Status()
    local out = { on = active(), list = partOn("list"), taunt = partOn("taunt"), hidden = hidden, rows = {} }
    for _, u in ipairs(units()) do
        local r = rowOf(u)
        if r then
            for _, sp in ipairs(C.SPELLS) do
                local s = r.spells[sp.key]
                if s then out.rows[#out.rows + 1] = { who = r.guild and r.name or ("Non-guild " .. pretty(r.class)), spell = sp.name, left = math.floor(math.max(0, s.readyAt - ctime()) + 0.5), src = s.src } end
            end
        end
    end
    while #out.rows > 12 do table.remove(out.rows) end
    return out
end


---------------------------------------------------------------- cauldron and feast tracker (F347)
-- A group member's cast of a feast or cauldron spell (UNIT_SPELLCAST_SUCCEEDED, same watch frame as the cooldown list): who placed it
-- and an estimated time left from a duration table. PROBE: no feast or cauldron spell id exists in our client data yet, so IDS is empty
-- and a plain (never secret) spell id is classified by its spell NAME ("Cauldron" / "Feast") instead; confirmed ids go into F.IDS.
-- Names are local only: the say line, the John tools and anything else beyond the screen use "Non-guild <Class>" for non-guild players.
F = { PROBE = true, MAX = 10, MAX_NAMES = 60 }
R.Feast = F
F.KINDS = { feast = { name = "Feast", dur = 600 }, cauldron = { name = "Cauldron", dur = 900 } } -- seconds, ESTIMATES until measured on Forever
F.IDS = {} -- spell id -> "feast" | "cauldron"; empty on purpose (probe)
local fact, fnames, fnameN, fseen, fseenN, fhidden = {}, {}, 0, {}, 0, 0 -- active (newest last), id -> key|false, cast guids
function F.Reset() fact, fnames, fnameN, fseen, fseenN, fhidden = {}, {}, 0, {}, 0, 0 end
function F.Hidden() return fhidden end
function F.AddProbe(key, id) if F.KINDS[key] and type(id) == "number" then F.IDS[id] = key end end
local function fon() return partOn("feast") end
-- spell id -> "feast" | "cauldron" | nil (bounded name cache; the name is read only from a plain id)
local function classify(id)
    if F.IDS[id] then return F.IDS[id] end
    local c = fnames[id]
    if c ~= nil then return c or nil end
    local S = _G.C_Spell
    local info = S and S.GetSpellInfo and pc(S.GetSpellInfo, id)
    local nm = type(info) == "table" and info.name or nil
    if type(nm) ~= "string" or secretv(nm) then return nil end -- not cached: the data may load later
    local l, key = nm:lower(), false
    if l:find("cauldron", 1, true) then key = "cauldron" elseif l:find("feast", 1, true) then key = "feast" end
    if fnameN >= F.MAX_NAMES then fnames, fnameN = {}, 0 end
    fnames[id], fnameN = key, fnameN + 1
    return key or nil
end
local function prune()
    local t, keep = ctime(), {}
    for _, e in ipairs(fact) do if e.at + e.dur > t then keep[#keep + 1] = e end end
    fact = keep
end
function F.OnCast(unit, castGUID, spellID)
    if not fon() then return end
    local id = (not secretv(spellID) and type(spellID) == "number") and spellID or C.IdFromGUID(castGUID)
    if not id then fhidden = fhidden + 1; return end
    local key = classify(id)
    if not key then return end
    local r = rowOf(unit, true)
    if not r then fhidden = fhidden + 1; return end
    if type(castGUID) == "string" and not secretv(castGUID) then
        if fseen[castGUID] then return end
        if fseenN > 100 then fseen, fseenN = {}, 0 end
        fseen[castGUID], fseenN = true, fseenN + 1
    end
    prune()
    fact[#fact + 1] = { key = key, id = id, name = r.name, class = r.class, guild = r.guild, at = ctime(), dur = F.KINDS[key].dur }
    while #fact > F.MAX do table.remove(fact, 1) end
    refresh()
end
-- newest first
function F.Active()
    prune()
    local out = {}
    for i = #fact, 1, -1 do out[#out + 1] = fact[i] end
    return out
end
local function fwho(e) return e.guild and e.name or ("Non-guild " .. pretty(e.class)) end
local function fleft(e) return math.max(0, e.at + e.dur - ctime()) end
function F.Lines(max)
    local out = {}
    if not fon() then return out end
    for _, e in ipairs(F.Active()) do
        if #out >= (tonumber(max) or 4) then break end
        out[#out + 1] = { text = e.name .. " put down a " .. F.KINDS[e.key].name:lower() .. ", about " .. clock(fleft(e)) .. " left", r = 0.95, g = 0.8, b = 0.4, key = "feast" }
    end
    return out
end
-- John read: counts and spell ids only, no names
function F.Status()
    local out = { on = fon(), probe = F.PROBE, active = 0, hidden = fhidden, items = {} }
    for _, e in ipairs(F.Active()) do
        out.active = out.active + 1
        out.items[#out.items + 1] = { id = e.id, kind = e.key, left = math.floor(fleft(e) + 0.5), guild = e.guild and true or false }
    end
    return out
end
function F.SayText()
    local e = F.Active()[1]
    if not e then return nil end
    return string.format("%s put down a %s, about %.0f min left", fwho(e), F.KINDS[e.key].name:lower(), math.max(1, math.floor(fleft(e) / 60 + 0.5)))
end
-- user click only. Refused (false, reason) in combat, under the chat lockdown, or with nothing to say; never queued, never retried
function F.Say(channel)
    local text = F.SayText()
    if not text then return false, "none" end
    if inCombatNow() then return false, "locked" end
    local CI = _G.C_ChatInfo
    if CI and CI.InChatMessagingLockdown and pc(CI.InChatMessagingLockdown) then return false, "locked" end
    if not _G.SendChatMessage then return false, "none" end
    local ch = channel or (pc(_G.IsInRaid) and "RAID" or (pc(_G.IsInGroup) and "PARTY" or "SAY"))
    local ok = pcall(_G.SendChatMessage, text, ch)
    return ok and true or false, ok and nil or "failed"
end

---------------------------------------------------------------- events
local watch
-- the one frame: unit casts of the group (registered per unit token, only while a part is on and I am grouped) and the roster/fight edges
function C.Watch()
    if not _G.CreateFrame then return nil end
    if not watch then
        local ok, f = pcall(_G.CreateFrame, "Frame")
        if not (ok and f and f.RegisterEvent) then return nil end
        watch = f
        f:SetScript("OnEvent", function(_, e, a, b, c) pcall(C.OnEvent, e, NS(a), b, c) end)
    end
    pcall(watch.UnregisterAllEvents, watch)
    for _, e in ipairs({ "PLAYER_LOGIN", "GROUP_ROSTER_UPDATE", "PLAYER_ENTERING_WORLD" }) do pcall(watch.RegisterEvent, watch, e) end
    if not (active() and pc(_G.IsInGroup)) then return watch end
    for _, e in ipairs({ "ENCOUNTER_END", "PLAYER_REGEN_ENABLED", "ADDON_RESTRICTION_STATE_CHANGED", "ZONE_CHANGED_NEW_AREA" }) do pcall(watch.RegisterEvent, watch, e) end
    local us = { "player" }
    for _, u in ipairs(units()) do if u ~= "player" and #us < 41 then us[#us + 1] = u end end
    pcall(watch.RegisterUnitEvent, watch, "UNIT_SPELLCAST_SUCCEEDED", unpack(us))
    return watch
end
function C.OnEvent(e, a, b, c)
    if e == "UNIT_SPELLCAST_SUCCEEDED" then F.OnCast(a, b, c); return C.OnCast(a, b, c) end
    if e == "ENCOUNTER_END" or e == "PLAYER_REGEN_ENABLED" or e == "ADDON_RESTRICTION_STATE_CHANGED" then
        rebuild()
        if not inCombatNow() then pcall(C.LearnOwn) end
    elseif e == "GROUP_ROSTER_UPDATE" or e == "PLAYER_ENTERING_WORLD" or e == "ZONE_CHANGED_NEW_AREA" or e == "PLAYER_LOGIN" then
        if not pc(_G.IsInGroup) then rows, holds, lastSig = {}, {}, nil end -- left the group: state wiped
        C.Watch()
        local T = _G.C_Timer
        if T and T.After and active() then T.After(3, function() pcall(C.Send) end) end
    end
end
pcall(C.Watch)
