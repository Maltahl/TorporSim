-- TorporSim: /tsim guild. The guild roster, offline members included, as TSIM-GUILD1 strings for aggro.torpor.dk (POST /api/import,
-- officers). Asks for a fresh roster (C_GuildInfo.GuildRoster, else GuildRoster) with offline members shown
-- (SetGuildRosterShowOffline(true), put back afterwards), reads it on GUILD_ROSTER_UPDATE (or after TIMEOUT s from what the client
-- has: the server answers at most every 10 s). Every client call runs under pcall; nothing protected is called.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local G = {}
ns.Guild = G

local TIMEOUT = 5
local CHUNK_JSON = 180000 -- as TSIM-AH1: base64 stays under the server's 256 KB
local MAX_MEMBERS = 1000  -- the server's member cap per TSIM-GUILD1 string

local Guard = ns.Guard or function(_, f) return f end
local NS = ns.NoSecret or function(v) return v end -- secret values read as absent
local Safe = ns.Safe or tonumber
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return NS(a), NS(b), NS(c), NS(d) end end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end
local function after(sec, fn) local T = _G.C_Timer; if T and T.After then pcall(T.After, sec, fn) end end

-- roster names may carry "-Realm"; only the player's own realm name is stripped (surnames can hold "-")
local function strip(name, realms)
    for _, r in ipairs(realms) do
        if type(r) == "string" and r ~= "" and #name > #r + 1 and name:sub(-#r - 1) == "-" .. r then return name:sub(1, -#r - 2) end
    end
    return name
end

-- member i -> {name, surname, rank, class, level, online | lastOnline}, rank name; nil when unreadable
local function read(i, at, realms)
    local ok, full, rankName, rankIndex, level, _, _, _, _, online, _, classFile = pcall(_G.GetGuildRosterInfo, i)
    if not ok then return nil end
    full, rankIndex, level, classFile = NS(full), Safe(rankIndex), Safe(level), NS(classFile)
    if type(full) ~= "string" or not rankIndex then return nil end
    local first, surname = ns.SplitName(strip(full, realms))
    if not first then return nil end
    local m = { name = first, surname = surname, rank = rankIndex, level = level or 0, class = type(classFile) == "string" and classFile:lower() or "" }
    if NS(online) then m.online = true
    else
        local y, mo, d, h = pc(_G.GetGuildRosterLastOnline, i)
        y, mo, d, h = Safe(y), Safe(mo), Safe(d), Safe(h)
        -- ponytail: months as 30 days, years as 365; the client gives no exact time
        if y or mo or d or h then m.lastOnline = at - (((y or 0) * 365 + (mo or 0) * 30 + (d or 0)) * 24 + (h or 0)) * 3600 end
    end
    return m, type(NS(rankName)) == "string" and rankName or nil
end

-- -> {v, guild = {name, region, realm (type slug), realmName, faction}, exportedAt, ranks = {{index, name}}, members}; nil when not in a guild
function G.Build(at)
    local gname = pc(_G.GetGuildInfo, "player")
    if type(gname) ~= "string" or gname == "" then return nil end
    local me = ns.Identity("player")
    local realms = { me.realmName, (pc(_G.GetNormalizedRealmName)) }
    local ranks, seen = {}, {}
    for i = 1, math.min(Safe((pc(_G.GuildControlGetNumRanks))) or 0, 10) do
        local n = pc(_G.GuildControlGetRankName, i) -- 1-based; GetGuildRosterInfo's rankIndex is 0-based
        if type(n) == "string" and n ~= "" then ranks[#ranks + 1] = { index = i - 1, name = n }; seen[i - 1] = true end
    end
    local members = {}
    for i = 1, Safe((pc(_G.GetNumGuildMembers))) or 0 do
        local m, rankName = read(i, at, realms)
        if m then
            members[#members + 1] = m
            if rankName and not seen[m.rank] then ranks[#ranks + 1] = { index = m.rank, name = rankName }; seen[m.rank] = true end
        end
    end
    table.sort(ranks, function(a, b) return a.index < b.index end)
    local faction = pc(_G.UnitFactionGroup, "player")
    return { v = 1, exportedAt = at, ranks = ranks, members = members,
        guild = { name = gname, region = me.region, realm = me.realm, realmName = me.realmName, faction = type(faction) == "string" and faction:lower() or nil } }
end

-- -> list of TSIM-GUILD1 strings (raw: the JSON texts, for TSIM-ALL1); each holds the guild, ranks, exportedAt, part, parts and a share of the members
function G.Strings(d, raw)
    local J, head = ns.Json, {}
    for k, v in pairs(d) do if k ~= "members" then head[k] = v end end
    head.members, head.part, head.parts = {}, 999, 999
    local room = CHUNK_JSON - #J.encode(head)
    local chunks, cur, size = {}, {}, 0
    for _, m in ipairs(d.members) do
        local n = #J.encode(m) + 1
        if #cur > 0 and (size + n > room or #cur >= MAX_MEMBERS) then chunks[#chunks + 1] = cur; cur, size = {}, 0 end
        cur[#cur + 1] = m; size = size + n
    end
    chunks[#chunks + 1] = cur -- an empty roster still sends one part
    local out = {}
    for i, c in ipairs(chunks) do
        head.members, head.part, head.parts = c, i, #chunks
        out[i] = raw and J.encode(head) or ns.PackString("TSIM-GUILD1", J.encode(head))
    end
    return out
end

function G.Show(n)
    local list = G.last or {}
    if #list == 0 then return say("TorporSim guild: no roster read yet, type /tsim guild") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["Guild roster for aggro.torpor.dk: part %d of %d"], n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim guild %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

local pending -- {prev = the show-offline setting before}
function G.Running() return pending ~= nil end

function G.Finish()
    local p = pending
    pending = nil
    if not p then return end
    local ok, d = pcall(G.Build, tonumber((pc(_G.time))) or 0)
    if p.prev == false then pc(_G.SetGuildRosterShowOffline, false) end -- put the player's setting back
    if not ok then say("TorporSim guild: could not read the roster: %s", tostring(d)); d = nil
    elseif not d then say("TorporSim guild: you are not in a guild")
    else G.last = G.Strings(d); say("TorporSim guild: %d members", #d.members) end
    if p.done then local ok2, err = pcall(p.done, d); if not ok2 then say("TorporSim all: %s", tostring(err)) end; return end -- /tsim all
    if d then return G.Show(1) end
end

-- /tsim guild: read the roster and show it; /tsim guild N: part N of the last read. done(roster | nil): called instead of showing it
function G.Command(arg, done)
    if arg == "bank" then return G.BankReport() end
    local n = tonumber(arg)
    if n and G.last then return G.Show(n) end
    if not pc(_G.IsInGuild) then say("TorporSim guild: you are not in a guild"); if done then done(nil) end; return end
    if pending then say("TorporSim guild: already reading the roster"); if done then done(nil) end; return end
    local p = { prev = pc(_G.GetGuildRosterShowOffline), done = done }
    pending = p
    if p.prev ~= true then pc(_G.SetGuildRosterShowOffline, true) end -- unknown (nil) too: a roster without offline members would mark them all as left on the server
    local C = _G.C_GuildInfo
    if type(C) == "table" and C.GuildRoster then pc(C.GuildRoster) else pc(_G.GuildRoster) end
    say("TorporSim guild: reading the guild roster")
    after(TIMEOUT, function() if pending == p then G.Finish() end end)
end

local bankOpen, lastSig, answered, asked = false, nil, {}, {} -- F109; answered = tabs the client answered since the bank opened; (declared before OnEvent, which reads bankOpen)
local dirty = false
local badPending = false -- F165
function G.OnEvent(e)
    if e == "GUILDBANKBAGSLOTS_CHANGED" and bankOpen and G.BankAnswered then G.BankAnswered() end
    if e == "GROUP_ROSTER_UPDATE" and G.BadOn() and not badPending then
        badPending = true
        after(0.25, function() badPending = false; pcall(G.BadScan) end) -- settled, as the roster events come in bursts
    end
    if e == "GUILD_ROSTER_UPDATE" and pending then G.Finish()
    elseif e == "GUILDBANKFRAME_OPENED" then G.BankOpen(); G.BankCapture()
    elseif e == "GUILDBANKFRAME_CLOSED" then G.BankClose()
    elseif (e == "GUILDBANKBAGSLOTS_CHANGED" or e == "GUILDBANK_UPDATE_MONEY" or e == "GUILDBANKLOG_UPDATE") and bankOpen and not dirty then
        dirty = true -- a burst of events: read once, after it settles
        after(0.5, function() dirty = false; if bankOpen then pcall(G.BankCapture) end end)
    end
end

---------------------------------------------------------------- F109: guild bank ledger + deficit alerts
-- Opt-in (Consent key "guildbank", off until the player says yes) and only where the client says the guild bank works
-- (C_GuildBank.IsGuildBankEnabled(); the Forever probe is still open, see docs/evidence/4.20/guild-bank-ledger-defici.md).
-- Read-only: money, item counts per item id, the money log. Stays in TorporSimDB.guildbank[guild-realm], local to this client: not in the
-- roster string, not in the export, not in any John result with names or gold. Log names that are not on the roster are stored as
-- "Non-guild Player". No bank moves are made here. Alerts are one chat line per new shortfall, never in combat.
-- TorporSimDB.guildbank[key] = { t, money, items = {[id] = n}, hist = {{t, money}} (60), log = {{t, k, who, a}} (100),
--                                goals = {[id] = min}, moneyGoal = copper | nil,
--                                tabs = {[tab] = {[id] = n}} (last read of each viewable tab), tabsT = {[tab] = time of that read},
--                                complete = every viewable tab read within TAB_FRESH seconds (alerts run only then) }
-- Only the 3 most recently read guilds are kept (G.BANK_GUILDS).
G.BANK_HIST, G.BANK_LOG, G.BANK_GOALS, G.BANK_GUILDS, G.TAB_FRESH = 60, 100, 40, 3, 86400

local function guildKey()
    local g = pc(_G.GetGuildInfo, "player")
    if type(g) ~= "string" or g == "" then return nil end
    local realm = pc(_G.GetNormalizedRealmName)
    return g .. "-" .. (type(realm) == "string" and realm or "")
end
local function bankDB(create)
    if not (ns.Consent and ns.Consent.Get and ns.Consent.Get("guildbank")) then return nil end -- no consent: no data is read, written or returned
    local k = guildKey()
    if not k then return nil end
    if type(_G.TorporSimDB) ~= "table" then if not create then return nil end _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.guildbank) ~= "table" then if not create then return nil end d.guildbank = {} end
    local e = d.guildbank[k]
    if type(e) ~= "table" then
        if not create then return nil end
        e = { items = {}, hist = {}, log = {}, goals = {}, tabs = {}, tabsT = {}, t = tonumber((pc(_G.time))) or 0 }
        d.guildbank[k] = e
        local keys = {}
        for kk, v in pairs(d.guildbank) do keys[#keys + 1] = kk end
        while #keys > G.BANK_GUILDS do -- drop the guild read longest ago (the new entry counts as read now)
            local worst
            for _, kk in ipairs(keys) do
                if kk ~= k and (not worst or (tonumber(d.guildbank[kk].t) or 0) < (tonumber(d.guildbank[worst].t) or 0)) then worst = kk end
            end
            d.guildbank[worst] = nil
            for i, kk in ipairs(keys) do if kk == worst then table.remove(keys, i) break end end
        end
    end
    return e
end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

-- consent withdrawn: the stored ledger goes
function G.BankScrub()
    if ns.Consent and ns.Consent.Get and ns.Consent.Get("guildbank") then return end
    bankOpen, lastSig, answered, asked = false, nil, {}, {}
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.guildbank = nil end
end
if ns.On then ns.On("CONSENT", G.BankScrub) end

-- true when the player said yes and the client has a working guild bank
function G.BankReady()
    if not (ns.Consent and ns.Consent.Get and ns.Consent.Get("guildbank")) then return false end
    local C = _G.C_GuildBank
    if type(C) ~= "table" or type(C.IsGuildBankEnabled) ~= "function" then return false end
    if not pc(C.IsGuildBankEnabled) then return false end
    return type(_G.GetNumGuildBankTabs) == "function" and type(_G.GetGuildBankMoney) == "function"
end

local function rosterNames()
    local set = {}
    local me = ns.Identity and ns.Identity("player")
    local realms = {}
    for _, r in ipairs({ me and me.realmName or false, pc(_G.GetNormalizedRealmName) or false }) do if r then realms[#realms + 1] = r end end
    local n, total = 0, Safe((pc(_G.GetNumGuildMembers))) or 0
    local was = pc(_G.GetGuildRosterShowOffline)
    if was == false then pc(_G.SetGuildRosterShowOffline, true) end -- offline guildmates are guildmates too; the player's setting is put back
    for i = 1, math.min(total, 1000) do
        local full = pc(_G.GetGuildRosterInfo, i)
        if type(full) == "string" then set[strip(full, realms)] = true; n = n + 1 end
    end
    if was == false then pc(_G.SetGuildRosterShowOffline, false) end
    return set, n, total, realms
end

-- ask the client for each tab, one a second (the query is throttled by the server)
function G.BankOpen()
    if not G.BankReady() then return false end
    bankOpen = true
    local n = Safe((pc(_G.GetNumGuildBankTabs))) or 0
    local function ask(i) if inCombat() then return end G.bankQ = i; asked[i] = tonumber((pc(_G.GetTime))) or tonumber((pc(_G.time))) or 0; pc(_G.QueryGuildBankTab, i) end
    answered, asked = {}, {}
    for i = 1, math.min(n, 8) do
        if i == 1 then ask(1) else after(i - 1, function() if bankOpen then ask(i) end end) end
    end
    return true
end
function G.BankClose() bankOpen = false end
-- a bank event answers the last query once, and only when the client shows that very tab (a deposit or the tab-1 refresh answers nothing)
function G.BankAnswered()
    local q = G.bankQ
    if not q then return end
    local cur = pc(_G.GetCurrentGuildBankTab)
    if type(cur) == "number" and cur ~= q then return end
    G.bankQ, answered[q] = nil, true
end
local function viewable(tab)
    if type(_G.GetGuildBankTabInfo) ~= "function" then return true end
    local ok, _, _, v = pcall(_G.GetGuildBankTabInfo, tab)
    return not ok or NS(v) ~= false
end

-- one read of what the client has now -> { money, items = {[id] = n}, tabs }; nil when not allowed. Merges the money log into the ledger.
function G.BankCapture()
    if not G.BankReady() then return nil end
    local e = bankDB(true)
    if not e then return nil end
    if inCombat() then return nil end
    local at = tonumber((pc(_G.time))) or 0
    local money = Safe((pc(_G.GetGuildBankMoney))) or 0
    local n = math.min(Safe((pc(_G.GetNumGuildBankTabs))) or 0, 8)
    e.tabs = type(e.tabs) == "table" and e.tabs or {}
    e.tabsT = type(e.tabsT) == "table" and e.tabsT or {}
    for tab = 1, n do if viewable(tab) then -- a tab is replaced only when the client has answered for it (or shows an item); else the last read stands
        local seen, got = {}, false
        for slot = 1, 98 do
            local link = pc(_G.GetGuildBankItemLink, tab, slot)
            local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
            if id then
                local _, count = pc(_G.GetGuildBankItemInfo, tab, slot)
                seen[id] = (seen[id] or 0) + math.max(1, Safe(count) or 1)
                got = true
            end
        end
        -- fallback: the client may never report a never-viewed empty tab as current, so a queried viewable tab with no items
        -- counts as empty once its 1 s slot has passed
        local slot = asked[tab] and (tonumber((pc(_G.GetTime))) or tonumber((pc(_G.time))) or 0) - asked[tab] >= 1
        if got or answered[tab] or slot then e.tabs[tab], e.tabsT[tab] = seen, at end
    end end
    local items, complete = {}, true
    for tab = 1, n do if viewable(tab) then
        if e.tabs[tab] then for id, c in pairs(e.tabs[tab]) do items[id] = (items[id] or 0) + c end end
        if not e.tabs[tab] or at - (tonumber(e.tabsT[tab]) or 0) > G.TAB_FRESH then complete = false end -- unread or stale: no alert rests on it
    end end
    e.t, e.money, e.items, e.complete = at, money, items, complete -- e.t = last read of this guild
    local h = e.hist
    if #h == 0 or h[#h][2] ~= money then h[#h + 1] = { at, money } end
    while #h > G.BANK_HIST do table.remove(h, 1) end
    G.BankMergeLog(e, at)
    if complete then G.BankAlert(e) end -- no alert on a partial read: an unloaded tab would count as empty
    return { money = money, items = items, tabs = n }
end

-- no time in the key: the client's age (hours) changes every read. ponytail: an identical line repeating after its twin left the window is missed
local function lineKey(k, who, a) return k .. "|" .. who .. "|" .. string.format("%.0f", a) end

-- the client's money log is a window of the latest lines; only lines not yet stored are added (counted per identical line)
function G.BankMergeLog(e, at)
    local n = Safe((pc(_G.GetNumGuildBankMoneyTransactions))) or 0
    if n == 0 then return end
    local names, rn, total, realms = rosterNames()
    if rn == 0 or rn < total then return end -- roster not (fully) readable -- roster not loaded yet: not labelling anyone Non-guild now; the log window is read again later
    local cur = {}
    for i = 1, math.min(n, 25) do
        local okT, kind, who, amount, y, mo, d, hours = pcall(_G.GetGuildBankMoneyTransaction, i) -- seven values: pc() keeps four
        if okT then kind, who, amount, y, mo, d, hours = NS(kind), NS(who), NS(amount), NS(y), NS(mo), NS(d), NS(hours) else kind = nil end
        if type(kind) == "string" and tonumber(amount) then
            who = type(who) == "string" and strip(who, realms) or ""
            who = names[who] and who or "Non-guild Player"
            local yy, mm, dd = Safe(y) or 0, Safe(mo) or 0, Safe(d) or 0
            local t = at - (((yy * 365 + mm * 30 + dd) * 24) + (Safe(hours) or 0)) * 3600 -- ponytail: months as 30 days
            local key = lineKey(kind, who, amount)
            cur[key] = cur[key] or {}
            cur[key][#cur[key] + 1] = { t = t, k = kind, who = who, a = tonumber(amount) } -- newest first in the client's list
        end
    end
    local have = {}
    for _, l in ipairs(e.log) do
        local key = lineKey(l.k, l.who, l.a)
        have[key] = (have[key] or 0) + 1
    end
    for key, c in pairs(cur) do
        for j = (have[key] or 0) + 1, #c do e.log[#e.log + 1] = c[j] end
    end
    table.sort(e.log, function(a, b) if a.t ~= b.t then return a.t < b.t end if a.who ~= b.who then return a.who < b.who end return a.a < b.a end)
    while #e.log > G.BANK_LOG do table.remove(e.log, 1) end
end

-- the stored money lines, oldest first
function G.BankLedger()
    local e = bankDB(false)
    return e and e.log or {}
end

function G.SetGoal(id, min)
    id, min = tonumber(id), tonumber(min)
    if not id or id < 1 or id ~= math.floor(id) or not min or min < 0 or min > 1e6 then return false end
    local e = bankDB(true)
    if not e then return false end
    if min == 0 then e.goals[id] = nil return true end
    local n = 0
    for _ in pairs(e.goals) do n = n + 1 end
    if e.goals[id] == nil and n >= G.BANK_GOALS then return false end
    e.goals[id] = math.floor(min)
    return true
end
function G.SetMoneyGoal(copper)
    copper = tonumber(copper)
    local e = bankDB(true)
    if not e or not copper or copper < 0 then return false end
    e.moneyGoal = copper > 0 and math.floor(copper) or nil
    return true
end

-- -> { money = copper short | 0, items = {{id, have, want}} sorted by id }; from the last capture
function G.BankDeficits()
    local out = { money = 0, items = {} }
    local e = bankDB(false)
    if not e then return out end
    if e.moneyGoal and (e.money or 0) < e.moneyGoal then out.money = e.moneyGoal - (e.money or 0) end
    for id, want in pairs(e.goals) do
        local have = e.items[id] or 0
        if have < want then out.items[#out.items + 1] = { id = id, have = have, want = want } end
    end
    table.sort(out.items, function(a, b) return a.id < b.id end)
    return out
end

-- one chat line when the set of shortfalls is new; nothing in combat (checked again on the next capture)
function G.BankAlert()
    local d = G.BankDeficits()
    local parts = {}
    for _, it in ipairs(d.items) do parts[#parts + 1] = string.format("%.0f", it.id) .. ":" .. string.format("%.0f", it.have) end
    local sig = (d.money > 0 and "m" or "") .. table.concat(parts, ",")
    if sig == "" then lastSig = nil return end
    if sig == lastSig or inCombat() then return end
    lastSig = sig
    local bits = {}
    if d.money > 0 then bits[#bits + 1] = string.format("%.0f gold", d.money / 10000) end
    if #d.items > 0 then bits[#bits + 1] = string.format("%.0f items", #d.items) end
    say("TorporSim guild bank: short on %s (/tsim guild bank)", table.concat(bits, ", "))
end

-- /tsim guild bank
function G.BankReport()
    if not G.BankReady() then
        say("TorporSim guild bank: off. Turn it on with /tsim comms guildbank on (needs a guild bank on this realm)")
        return false
    end
    local e = bankDB(false)
    if not e or not e.t then say("TorporSim guild bank: nothing read yet, open the guild bank") return false end
    local d = G.BankDeficits()
    say("TorporSim guild bank: %.0f gold, %.0f items short, %.0f ledger lines", (e.money or 0) / 10000, #d.items, #e.log)
    return true
end

-- John tools (F300): counts only; no names, no gold amounts. Called from Tools.lua once the registry exists.
function G.RegisterTools(TL)
    if not (TL and TL.Register) then return end
    TL.Register("guildbank.status", { kind = "read", desc = "Guild bank ledger: whether capture is on and ready, hours since the last read, goals tracked, shortfalls",
        returns = "{ on, ready, ageH, goals, short, moneyShort }",
        run = function()
            local e = bankDB(false)
            local on = ns.Consent and ns.Consent.Get and ns.Consent.Get("guildbank") or false
            local r = { on = on and true or false, ready = G.BankReady() }
            if e and e.t then
                local g = 0
                for _ in pairs(e.goals) do g = g + 1 end
                local d = G.BankDeficits()
                r.ageH = math.floor(math.max(0, (tonumber((pc(_G.time))) or e.t) - e.t) / 3600)
                r.goals, r.short, r.moneyShort = g, #d.items, d.money > 0
            end
            return r
        end })
    TL.Register("guildbank.deficits", { kind = "read", desc = "Up to 8 guild bank items below the goal set for them (item id, have, want)",
        returns = "{ { id, have, want } }",
        run = function()
            local out = {} -- empty without consent (BankDeficits reads nothing then)
            for i, it in ipairs(G.BankDeficits().items) do if i <= 8 then out[i] = it end end
            return out
        end })
    TL.Register("guildbank.set_goal", { kind = "action", desc = "Set how many of an item the guild bank should hold (0 removes the goal); alerts when it is short",
        args = { id = { type = "id", req = true, min = 1 }, min = { type = "number", req = true, min = 0, max = 1000000 } }, returns = "true | false",
        run = function(a) return G.SetGoal(a.id, a.min) end })
end
if ns.Tools then G.RegisterTools(ns.Tools) end


---------------------------------------------------------------- F165: private bad-player list (owner-only)
-- TorporSimDB.badlist = { v = 1, e = { [lowercased first name] = { name, guid, class, note, at } } }. Local only: nothing here reaches
-- Comm, the export, the server or John (the badlist.* tools in Tools.lua carry counts, guildmates' names and "Non-guild <Class>").
-- Off by default (setting badList). Warning: a local chat line when a listed player is in the group (names/GUIDs read through the
-- secret guard; a secret one is skipped), once per group stint. Never in combat-sensitive paths: only table reads and one print.
G.BAD_MAX, G.BAD_NOTE = 200, 120
local BAD_V = 1
function G.BadOn() local S = ns.Settings; return S ~= nil and S.Get ~= nil and S.Get("badList") == true end
local function badKey(name) -- "Name-Realm" -> "name"; nil for anything that is not a plain string
    if _G.issecretvalue and _G.issecretvalue(name) then return nil end
    if type(name) ~= "string" or name == "" or #name > 60 then return nil end
    local k = (name:gsub("%-.*$", "")):lower()
    if k == "" then return nil end
    return k
end
local function badStore(create)
    local d = _G.TorporSimDB
    if type(d) ~= "table" then if not create then return nil end; _G.TorporSimDB = {}; d = _G.TorporSimDB end
    local b = d.badlist
    if b == nil then
        if not create then return nil end
        b = { v = BAD_V, e = {} }; d.badlist = b
    end
    if type(b) ~= "table" or type(b.e) ~= "table" then return nil end
    if (tonumber(b.v) or 0) > BAD_V then return b, true end -- a save from a newer version: read-only
    return b
end
local function cutUtf8(s, n)
    if #s <= n then return s end
    s = s:sub(1, n)
    while #s > 0 do -- drop a cut multi-byte character
        local i = #s
        while i > 1 and s:byte(i) >= 128 and s:byte(i) < 192 do i = i - 1 end
        local b = s:byte(i)
        local need = b >= 240 and 4 or b >= 224 and 3 or b >= 192 and 2 or 1
        if #s - i + 1 < need then s = s:sub(1, i - 1) end
        break
    end
    return s
end

-- -> true | nil, why ("off", "bad name", "self", "newer save")
function G.BadAdd(name, note, class, guid)
    if not G.BadOn() then return nil, "off" end
    local key = badKey(name)
    if not key then return nil, "bad name" end
    local me = _G.UnitName and NS(pc(_G.UnitName, "player"))
    if type(me) == "string" and badKey(me) == key then return nil, "self" end
    if type(guid) ~= "string" or (_G.issecretvalue and _G.issecretvalue(guid)) or #guid > 40 then guid = nil end
    if guid and _G.UnitGUID and guid == NS(pc(_G.UnitGUID, "player")) then return nil, "self" end
    local b, newer = badStore(true)
    if not b then return nil, "bad save" end
    if newer then return nil, "newer save" end
    if guid then for k, e in pairs(b.e) do if k ~= key and e.guid == guid then b.e[k] = nil end end end -- a renamed player: one entry per GUID
    local old = b.e[key]
    if not old then
        local n, oldestK, oldestAt = 0, nil, math.huge
        for k, e in pairs(b.e) do
            n = n + 1
            local at = tonumber(e.at) or 0
            if at < oldestAt then oldestK, oldestAt = k, at end
        end
        if n >= G.BAD_MAX and oldestK then b.e[oldestK] = nil end -- bounded: the oldest entry goes
    end
    local first = (name:gsub("%-.*$", ""))
    b.e[key] = { name = first, guid = guid or (old and old.guid), class = type(class) == "string" and class:sub(1, 20):lower() or (old and old.class),
        note = cutUtf8(type(note) == "string" and note or "", G.BAD_NOTE), at = tonumber((pc(_G.time))) or 0 }
    return true
end

function G.BadRemove(name)
    local b, newer = badStore(false)
    local key = badKey(name)
    if not b or newer or not key or not b.e[key] then return false end
    b.e[key] = nil
    return true
end

-- the entry for a name or a GUID (works while the list is off: reads only), else nil
function G.BadHas(name, guid)
    local b = badStore(false)
    if not b then return nil end
    local key = badKey(name)
    if key and b.e[key] then return b.e[key] end
    if type(guid) == "string" then for _, e in pairs(b.e) do if e.guid == guid then return e end end end
    return nil
end

-- newest first: { name, guid, class, note, at }
function G.BadList()
    local b, out = badStore(false), {}
    if not b then return out end
    for _, e in pairs(b.e) do out[#out + 1] = e end
    table.sort(out, function(x, y) if (x.at or 0) ~= (y.at or 0) then return (x.at or 0) > (y.at or 0) end return x.name < y.name end)
    return out
end

local warned = {} -- keys warned about in this group stint
local function groupUnits()
    local out, raid = {}, pc(_G.IsInRaid)
    local n = tonumber((pc(_G.GetNumGroupMembers))) or 0
    for i = 1, math.min(raid and 40 or 4, math.max(n, 0)) do out[#out + 1] = (raid and "raid" or "party") .. i end
    return out
end
-- warn about listed players in the group -> the matches. Local print only.
function G.BadScan()
    if not G.BadOn() then warned = {}; return {} end
    local hits, any = {}, false
    for _, u in ipairs(groupUnits()) do
        if pc(_G.UnitExists, u) and not pc(_G.UnitIsUnit, u, "player") then
            any = true
            local name, guid = pc(_G.UnitName, u), pc(_G.UnitGUID, u)
            local e = G.BadHas(type(name) == "string" and name or nil, type(guid) == "string" and guid or nil)
            if e then
                local key = e.name:lower()
                hits[#hits + 1] = e
                if not warned[key] then
                    warned[key] = true
                    local msg = string.format(L["TorporSim: %s is on your private avoid list"], e.name)
                    if e.note and e.note ~= "" then msg = msg .. ": " .. (tostring(e.note):gsub("|", "||")) end
                    print("|cffff4040" .. msg .. "|r")
                end
            end
        end
    end
    if not any then warned = {} end -- everyone left: the next group warns again
    return hits
end

-- the red tag for roster rows (GuildChat.lua); nil when the list is off or the name is not on it
function G.BadTag(name) if G.BadOn() and G.BadHas(name) then return "|cffff4040[avoid]|r" end end

-- /tsim guild bad [add [name] [note] | remove name | list | on | off]; add without a name takes your target
function G.BadCommand(arg)
    arg = arg or ""
    local word, rest = arg:match("^(%S*)%s*(.-)$")
    word = word:lower()
    if word == "on" or word == "off" then
        if ns.Settings and ns.Settings.Set then ns.Settings.Set("badList", word == "on") end
        return say(word == "on" and "TorporSim avoid list: on (this computer only, never shared)" or "TorporSim avoid list: off")
    end
    if not G.BadOn() then return say("TorporSim avoid list: off (/tsim guild bad on turns it on; it stays on this computer)") end
    if word == "add" then
        local name, note = rest:match("^(%S+)%s*(.-)$")
        local class, guid
        if not name then
            local t = pc(_G.UnitName, "target")
            if type(t) ~= "string" or not pc(_G.UnitIsPlayer, "target") then return say("TorporSim avoid list: target a player or type a name") end
            name, note = t, rest
            class = select(2, pc(_G.UnitClass, "target")); guid = pc(_G.UnitGUID, "target")
        end
        local ok, why = G.BadAdd(name, note, class, guid)
        return say(ok and "TorporSim avoid list: added %s" or ("TorporSim avoid list: not added (" .. tostring(why) .. ")"), name)
    elseif word == "remove" or word == "rm" then
        return say(G.BadRemove(rest) and "TorporSim avoid list: removed %s" or "TorporSim avoid list: %s is not on it", rest)
    end
    local l = G.BadList()
    if #l == 0 then return say("TorporSim avoid list: empty") end
    for i = 1, math.min(#l, 20) do print(string.format("  %s%s", l[i].name, l[i].note ~= "" and (" - " .. (l[i].note:gsub("|", "||"))) or "")) end
end

if _G.CreateFrame then
    local f = _G.CreateFrame("Frame")
    for _, e in ipairs({ "GUILD_ROSTER_UPDATE", "GROUP_ROSTER_UPDATE", "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANK_UPDATE_MONEY", "GUILDBANKLOG_UPDATE" }) do pcall(f.RegisterEvent, f, e) end
    f:SetScript("OnEvent", Guard("Guild.OnEvent", function(_, e) G.OnEvent(e) end))
end
