-- TorporSim: boss assignment cards (F106). Each boss of the run's dungeon or raid has a card of short assignment lines ("MT: Tank",
-- "Healers: spread"). The Tracker run window shows the next boss's card; every line is a button and ONE click sends ONE line, to
-- raid warning (/rw) when you lead or assist the raid, else /raid, else /party. Never in combat (addon chat is locked there and the
-- window is for the pull before). Nothing is sent without a click: John's tools only edit cards and prepare a send button.
-- Storage: TorporSimDB.bossCards[tostring(zone)][boss] = { line, ... }; a card is yours, it never leaves the machine here.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local B = { MAX_LINES = 8, MAX_LEN = 250, MAX_BOSSES = 30, MAX_ZONES = 60 }
ns.BossCards = B

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end

local function store(create)
    if type(_G.TorporSimDB) ~= "table" then if not create then return nil end _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.bossCards) ~= "table" then if not create then return nil end d.bossCards = {} end
    return d.bossCards
end

function B.Lines(zone, boss)
    local s = store(false)
    local z = s and s[tostring(zone)]
    local l = z and z[boss]
    local out = {}
    for i, v in ipairs(type(l) == "table" and l or {}) do out[i] = v end
    return out
end

-- lines -> true | nil. Blank lines drop, each line is trimmed and cut to what one chat message holds, at most MAX_LINES.
function B.Set(zone, boss, lines)
    if zone == nil or type(boss) ~= "string" or boss == "" or type(lines) ~= "table" then return nil end
    local clean = {}
    for _, v in ipairs(lines) do
        if type(v) == "string" then
            v = v:gsub("[%c]", " "):match("^%s*(.-)%s*$")
            if v ~= "" and #clean < B.MAX_LINES then
                v = v:gsub("|", "||"):sub(1, B.MAX_LEN) -- escape pipes so a chat send has no invalid escape; keep pairs whole
                local trail = #v:match("|*$")
                if trail % 2 == 1 then v = v:sub(1, -2) end
                if v ~= "" then clean[#clean + 1] = v end
            end
        end
    end
    local s = store(true)
    local k = tostring(zone)
    if #clean == 0 then
        if s[k] then s[k][boss] = nil; if not next(s[k]) then s[k] = nil end end
        return true
    end
    if type(s[k]) ~= "table" then
        local zones = 0
        for _ in pairs(s) do zones = zones + 1 end
        if zones >= B.MAX_ZONES then return nil end
    elseif s[k][boss] == nil then
        local bosses = 0
        for _ in pairs(s[k]) do bosses = bosses + 1 end
        if bosses >= B.MAX_BOSSES then return nil end
    end
    s[k] = type(s[k]) == "table" and s[k] or {}
    s[k][boss] = clean
    return true
end

function B.Clear(zone, boss) return B.Set(zone, boss, {}) end

-- bosses of a zone that have a card -> { { boss =, n = }, ... } sorted by name
function B.Bosses(zone)
    local s, out = store(false), {}
    for boss, l in pairs(s and s[tostring(zone)] or {}) do out[#out + 1] = { boss = boss, n = #l } end
    table.sort(out, function(a, b) return a.boss < b.boss end)
    return out
end

-- the channel one line goes to now: RAID_WARNING for the raid leader or an assistant, RAID, PARTY (no /rw in a party), nil outside a group
function B.Channel()
    if pc(_G.IsInRaid) then
        if pc(_G.UnitIsGroupLeader, "player") or pc(_G.UnitIsGroupAssistant, "player") then return "RAID_WARNING" end
        return "RAID"
    end
    if pc(_G.IsInGroup) then return "PARTY" end
    return nil
end

-- sends line `i` of the card. This is the one chat message a click makes. -> true | nil, why
function B.Send(zone, boss, i)
    if inCombat() then return nil, "in combat" end
    local l = B.Lines(zone, boss)[tonumber(i) or 0]
    if not l then return nil, "no such line" end
    local ch = B.Channel()
    if not ch then return nil, "not in a group" end
    if type(_G.SendChatMessage) ~= "function" then return nil, "send failed" end
    local ok = pcall(_G.SendChatMessage, l, ch)
    if not ok then return nil, "send failed" end
    return true
end

-- the run window's rows for a boss: { { text =, click = fn }, ... }
function B.Rows(zone, boss)
    local out = {}
    for i, text in ipairs(B.Lines(zone, boss)) do
        out[i] = { text = text, click = function() return B.Send(zone, boss, i) end }
    end
    return out
end

---------------------------------------------------------------- John tools (F300)
local TL = ns.Tools
if TL and TL.Register then
    local L = ns.L
    TL.Register("bosscards.list", { kind = "read", desc = "Boss assignment cards of a dungeon or raid (zone id): bosses with their lines",
        args = { zone = { type = "id", req = true } }, returns = "{ { boss, lines } }",
        run = function(a)
            local out = {}
            for _, b in ipairs(B.Bosses(a.zone)) do out[#out + 1] = { boss = b.boss, lines = B.Lines(a.zone, b.boss) } end
            return out
        end })
    TL.Register("bosscards.set_lines", { kind = "action", desc = "Write a boss's assignment card; lines are separated by | (max 8, an empty text clears it)",
        args = { zone = { type = "id", req = true }, boss = { type = "string", req = true, max = 60 }, lines = { type = "string", req = true, max = 2000 } },
        run = function(a)
            local l = {}
            for part in (a.lines .. "|"):gmatch("(.-)|") do l[#l + 1] = part end
            if not B.Set(a.zone, a.boss, l) then error("bad card", 0) end
            return true
        end })
    TL.Register("bosscards.clear_boss", { kind = "action", desc = "Delete a boss's assignment card",
        args = { zone = { type = "id", req = true }, boss = { type = "string", req = true, max = 60 } },
        run = function(a) B.Clear(a.zone, a.boss); return true end })
    TL.Register("bosscards.send_line", { kind = "prepare", desc = "A button that sends one line of a boss card to raid warning, raid or party (one line per click)",
        args = { zone = { type = "id", req = true }, boss = { type = "string", req = true, max = 60 }, line = { type = "number", req = true, min = 1, max = 8 } },
        run = function(a)
            local l = B.Lines(a.zone, a.boss)[a.line]
            if not l then error("no such line", 0) end
            return { label = L["Send"] .. ": " .. l:sub(1, 40), click = function() return B.Send(a.zone, a.boss, a.line) end }
        end })
end
