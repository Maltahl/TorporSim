-- TorporSim: /tsim war. The guild's world PvP lists from the Warlords Forever addon (bounties and claims, Kill On Sight, blacklist,
-- members' kill counts, title ladder, war effort) as TSIM-WAR1 strings for aggro.torpor.dk (POST /api/pvp/import, officers).
-- Reads the global WarlordsForeverDB (its guild book "<Faction>:<Guild>" and kosSeen) under pcall and only reads it: every entry is
-- copied (scalar fields only) before it is encoded, nothing is ever written back. Without Warlords Forever it says so.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local W = {}
ns.War = W

local CHUNK_JSON = 180000 -- as TSIM-AH1 / TSIM-GUILD1: base64 stays under the server's 256 KB
local MAX_ROWS = 2000     -- the server takes at most 5000 rows per string
local COLLS = { "bl", "bounty", "claim", "kos", "pvp", "title", "cfg", "war", "wcount" }

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return NS(a), NS(b), NS(c) end end
local function say(fmt, ...) print(string.format(L[fmt], ...)) end

-- a copy with only string/number/boolean fields
local function scalars(e)
    local o = {}
    for k, v in pairs(e) do
        local t = type(v)
        if type(k) == "string" and (t == "string" or t == "number" or t == "boolean") then o[k] = v end
    end
    return o
end

-- -> TSIM-WAR1 table, or nil and a reason. every: the whole guild book (raid warnings too; TSIM-ALL1), not just what the site reads
function W.Build(at, every)
    local db = rawget(_G, "WarlordsForeverDB")
    if type(db) ~= "table" then return nil, "Warlords Forever is not installed or not loaded" end
    local gname = pc(_G.GetGuildInfo, "player")
    if type(gname) ~= "string" or gname == "" then return nil, "you are not in a guild" end
    local faction = pc(_G.UnitFactionGroup, "player")
    local key = tostring(faction or "?") .. ":" .. gname
    local book = type(db.books) == "table" and db.books[key]
    if type(book) ~= "table" then return nil, "Warlords Forever has no guild lists for " .. key .. " yet" end
    local rows, colls = {}, COLLS
    if every then colls = {}; for c in pairs(book) do if type(c) == "string" then colls[#colls + 1] = c end end end
    for _, c in ipairs(colls) do
        if type(book[c]) == "table" then
            for k, e in pairs(book[c]) do
                if type(k) == "string" and type(e) == "table" then rows[#rows + 1] = { c = c, k = k, e = scalars(e) } end
            end
        end
    end
    if type(db.kosSeen) == "table" then
        for k, t in pairs(db.kosSeen) do if type(k) == "string" and type(t) == "number" then rows[#rows + 1] = { c = "seen", k = k, e = { t = t } } end end
    end
    table.sort(rows, function(a, b) if a.c ~= b.c then return a.c < b.c end return a.k < b.k end)
    local me = ns.Identity and ns.Identity("player") or {}
    return { v = 1, exportedAt = at, entries = rows,
        guild = { name = gname, region = me.region, realm = me.realm, realmName = me.realmName, faction = type(faction) == "string" and faction:lower() or nil } }
end

-- -> list of TSIM-WAR1 strings (raw: the JSON texts), each with the guild, exportedAt, part, parts and a share of the rows
function W.Strings(d, raw)
    local J, head = ns.Json, {}
    for k, v in pairs(d) do if k ~= "entries" then head[k] = v end end
    head.entries, head.part, head.parts = {}, 999, 999
    local room = CHUNK_JSON - #J.encode(head)
    local chunks, cur, size = {}, {}, 0
    for _, r in ipairs(d.entries) do
        local n = #J.encode(r) + 1
        if #cur > 0 and (size + n > room or #cur >= MAX_ROWS) then chunks[#chunks + 1] = cur; cur, size = {}, 0 end
        cur[#cur + 1] = r; size = size + n
    end
    chunks[#chunks + 1] = cur
    local out = {}
    for i, c in ipairs(chunks) do
        head.entries, head.part, head.parts = c, i, #chunks
        out[i] = raw and J.encode(head) or ns.PackString("TSIM-WAR1", J.encode(head))
    end
    return out
end

function W.Show(n)
    local list = W.last or {}
    if #list == 0 then return say("TorporSim war: nothing read yet, type /tsim war") end
    n = math.max(1, math.min(math.floor(tonumber(n) or 1), #list))
    local title = string.format(L["PvP lists for aggro.torpor.dk: part %d of %d"], n, #list)
    if n < #list then title = title .. string.format(L[" (next: /tsim war %d)"], n + 1) end
    local U = ns.UI
    if U and U.Show then U.Show(list[n], title) end
    return list[n]
end

-- /tsim war: read Warlords Forever's lists and show them; /tsim war N: part N of the last read
function W.Command(arg)
    local n = tonumber(arg)
    if n and W.last then return W.Show(n) end
    local ok, d, why = pcall(W.Build, tonumber((pc(_G.time))) or 0)
    if not ok then return say("TorporSim war: could not read Warlords Forever: %s", tostring(d)) end
    if not d then return say("TorporSim war: %s", why) end
    W.last = W.Strings(d)
    say("TorporSim war: %d entries", #d.entries)
    return W.Show(1)
end

---------------------------------------------------------------- F111: wanted board (local only; nothing here is sent anywhere)
-- The guild's open bounties from Warlords Forever's book, read-only. A target is named only when the book says it is in our guild;
-- everyone else shows as "Non-guild <Class>". Sighting spots (where you last stood with a bounty target selected) stay in this
-- character's saved variables and are never exported.
local function bountyBook()
    local db = rawget(_G, "WarlordsForeverDB")
    if type(db) ~= "table" or type(db.books) ~= "table" then return nil end
    local gname = pc(_G.GetGuildInfo, "player")
    if type(gname) ~= "string" or gname == "" then return nil end
    local book = db.books[tostring(pc(_G.UnitFactionGroup, "player") or "?") .. ":" .. gname]
    return type(book) == "table" and type(book.bounty) == "table" and book.bounty or nil, gname
end
local function classWord(c)
    if type(c) ~= "string" or c == "" then return "player" end
    return (c:lower():gsub("^%l", string.upper))
end
-- reward text from the book is free text: kept only as plain coin amounts ("10s", "1g 50s")
local function coins(r)
    if type(r) ~= "string" or #r > 24 then return nil end
    local rest = r:gsub("%d+%s*[gGsScC]", ""):gsub("%s", "")
    if rest ~= "" or not r:find("%d") then return nil end
    return r
end
local MAX_SPOTS = 50
local function spots()
    local db = _G.TorporSimCharDB
    if type(db) ~= "table" then return {} end
    if type(db.warSpots) ~= "table" then db.warSpots = {} end
    return db.warSpots
end

-- -> { { key, name, class, reward, recurring, by, spotted } } sorted by key; open bounties only
function W.Board()
    local bk, gname = bountyBook()
    local out = {}
    if not bk then return out end
    local sp, openKeys = spots(), {}
    for k, e in pairs(bk) do
        if type(k) == "string" and type(e) == "table" and not e.del and not e.claimedBy and not e.closed and e.open ~= false then
            openKeys[k] = true
            local inGuild = type(e.guild) == "string" and e.guild == gname and type(e.name) == "string"
            out[#out + 1] = { key = k, name = inGuild and e.name or ("Non-guild " .. classWord(e.class)), class = type(e.class) == "string" and e.class or nil,
                reward = coins(e.reward), recurring = e.recurring and true or false,
                by = type(e.by) == "string" and e.by or nil, spotted = sp[k] ~= nil }
        end
    end
    table.sort(out, function(a, b) return a.key < b.key end)
    -- keep only spots of open bounties, newest MAX_SPOTS
    local keep = {}
    for k, v in pairs(sp) do if openKeys[k] then keep[#keep + 1] = k else sp[k] = nil end end
    if #keep > MAX_SPOTS then
        table.sort(keep, function(a, b) return (tonumber(sp[a].t) or 0) > (tonumber(sp[b].t) or 0) end)
        for i = MAX_SPOTS + 1, #keep do sp[keep[i]] = nil end
        for _, r in ipairs(out) do r.spotted = sp[r.key] ~= nil end
    end
    return out
end

-- the selected player, when they carry an open bounty: remember where you stand (not their exact spot) -> true | false
function W.Spot()
    if not (pc(_G.UnitExists, "target") and pc(_G.UnitIsPlayer, "target")) then return false end
    local nm = pc(_G.UnitName, "target")
    if type(nm) ~= "string" then return false end
    local key = "p:" .. nm:lower()
    local bk = bountyBook()
    local e = bk and bk[key]
    if type(e) ~= "table" or e.del or e.claimedBy or e.closed or e.open == false then return false end
    local map, x, y = nil, nil, nil
    if ns.Way and ns.Way.PlayerPos then map, x, y = ns.Way.PlayerPos() end
    if not map then return false end
    spots()[key] = { map = map, x = x, y = y, t = tonumber((pc(_G.time))) or 0 }
    return true
end

-- pin the n-th board row's last spot through the one map pin (Pin.lua) -> true | false (no spot, no pin API)
function W.Ping(n)
    local row = W.Board()[math.floor(tonumber(n) or 0)]
    local s = row and spots()[row.key]
    if not s or not (ns.Pin and ns.Pin.Request) then return false end
    local h = 5381
    for i = 1, #row.key do h = (h * 33 + row.key:byte(i)) % 4294967296 end
    local placed = ns.Pin.Request("bounty", { map = s.map, x = s.x, y = s.y, key = string.format("bounty:%.0f", h), title = L["Bounty: "] .. row.name })
    return placed ~= false
end

function W.Unpin()
    return ns.Pin and ns.Pin.Release and ns.Pin.Release("bounty") or false
end

-- John tools (F300): counts and display names only (outsiders anonymised); no coordinates leave the addon
function W.RegisterTools(TL)
    if not (TL and TL.Register) then return end
    TL.Register("war.bounties", { kind = "read", desc = "The guild's open bounties from Warlords Forever: how many, and up to 6 targets (guild members by name, others as Non-guild Class) with reward and whether a sighting spot is kept",
        returns = "{ open, spotted, list = { { n, name, reward?, spotted } } }",
        run = function()
            local b, r, sp = W.Board(), { list = {} }, 0
            for i, e in ipairs(b) do
                if e.spotted then sp = sp + 1 end
                if i <= 6 then r.list[i] = { n = i, name = e.name, reward = e.reward, spotted = e.spotted } end
            end
            r.open, r.spotted = #b, sp
            return r
        end })
    TL.Register("war.bounty_spot", { kind = "action", desc = "If the selected player has an open guild bounty, remember where you stand as their last sighting spot (this character only)",
        returns = "true when kept", run = function() return W.Spot() end })
    TL.Register("war.bounty_ping", { kind = "action", desc = "Put the map pin on the last sighting spot of bounty n from war.bounties",
        args = { n = { type = "number", req = true, min = 1, max = 6 } }, returns = "true when pinned", run = function(a) return W.Ping(a.n) end })
    TL.Register("war.bounty_unpin", { kind = "action", desc = "Remove the map pin TorporSim placed for a bounty",
        returns = "true when removed", run = function() return W.Unpin() and true or false end })
end
if ns.Tools then W.RegisterTools(ns.Tools) end
