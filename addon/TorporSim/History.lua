-- TorporSim: the Dungeons & Raids History page's data. The runs themselves are RunCard.lua's (TorporSimDB.chars[me].runs: inst,
-- title, when, dur, bosses, deaths, splits); this file adds what a run card does not keep, recorded while ns.Tracker has a run:
--   TorporSimCharDB.hist[t0] = { t0, start, mobs, xp, gold (copper), loot = { {id, link, who} }, rolls = { {id, link, who, roll, kind} } }
--   ledger = { {id, link, boss, how = "roll" | "de", winner, roll, picks, allPassed, value, at} }: one record per decided drop, 40 max (F047;
--     Rolls.lua writes it from the loot history, the chat lines below fill in when the history is silent; "de" = a disenchant roll won)
--   mine = { {id, link, pick, john, why, value, auto} }: your own roll choices and John's verdict (Rolls.lua; personal data)
-- No combat log on Forever: mobs and XP come from the XP chat line, gold from PLAYER_MONEY, loot and rolls from CHAT_MSG_LOOT.
-- ponytail: the chat patterns are the English client's; other locales record no mobs/loot/rolls (runs still show).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local H = {}
ns.History = H
local CAP, LOOTCAP, PENDCAP = 60, 40, 200

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function cdb() _G.TorporSimCharDB = _G.TorporSimCharDB or {}; local c = _G.TorporSimCharDB; c.hist = type(c.hist) == "table" and c.hist or {}; return c.hist end
local function key() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function runs()
    local c = type(_G.TorporSimDB) == "table" and type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars[key()]
    return c and type(c.runs) == "table" and c.runs or {}
end

-- the recorder's entry for the tracker's live run (nil outside a run)
local function live()
    local TR = ns.Tracker
    local r = TR and TR.Run and TR.Run()
    if type(r) ~= "table" or not r.t0 or r.finished then return nil end
    local h = cdb()
    local e = h[r.t0]
    if not e then
        e = { t0 = r.t0, mobs = 0, xp = 0, gold = 0, loot = {}, rolls = {}, pend = {} }
        h[r.t0] = e
        local ks = {}
        for t in pairs(h) do ks[#ks + 1] = t end
        table.sort(ks)
        for i = 1, #ks - CAP do h[ks[i]] = nil end
    end
    e.start = r.start or r.t0
    return e
end

H.Live = live -- Rolls.lua writes your own roll choices (e.mine) into the live run
H.Entries = cdb

-- F047: the run's loot & disenchant ledger. Cap LOOTCAP; the same item won by the same player within 60 s is one record
-- (the loot history and the chat line describe the same drop).
-- the class token of a group member by name (nil when not found); pcall-wrapped
local function classOf(name)
    if not name then return nil end
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    for i = 1, math.max(0, math.min(n, 40)) do
        for _, u in ipairs({ "party" .. i, "raid" .. i }) do
            if pc(_G.UnitName, u) == name then
                local ok, a, b = pcall(_G.UnitClass, u)
                if ok and type(b) == "string" then return b end
            end
        end
    end
end
local function nonGuild(cls)
    if type(cls) ~= "string" or cls == "" then return "Non-guild player" end
    return "Non-guild " .. cls:sub(1, 1):upper() .. cls:sub(2):lower()
end
-- the winner's name as it may leave the machine (tool results, export): yours, a guild member's, else "Non-guild <Class>"
local function shownWinner(r, guild)
    local w = r.winner
    if not w or w == pc(_G.UnitName, "player") then return w end
    if type(guild) == "function" and pc(guild, w) then return w end
    return nonGuild(r.cls)
end
function H.LedgerAdd(e, rec)
    if type(e) ~= "table" or type(rec) ~= "table" or not tonumber(rec.id) then return false end
    e.ledger = type(e.ledger) == "table" and e.ledger or {}
    if #e.ledger >= LOOTCAP then return false end
    local at = tonumber(rec.at) or 0
    for _, o in ipairs(e.ledger) do
        if o.id == rec.id and o.winner == rec.winner and math.abs((tonumber(o.at) or 0) - at) <= 60 then return false end
    end
    if rec.cls == nil and rec.winner then rec.cls = classOf(rec.winner) end
    e.ledger[#e.ledger + 1] = rec
    return true
end

function H.Ledger(h) return type(h) == "table" and type(h.ledger) == "table" and h.ledger or {} end

-- -> { n, roll, de, passed, mine, value (copper), text } | nil when the run has no ledger
function H.LedgerSummary(h)
    local l = H.Ledger(h)
    if #l == 0 then return nil end
    local me = pc(_G.UnitName, "player")
    local s = { n = #l, roll = 0, de = 0, passed = 0, mine = 0, value = 0 }
    for _, r in ipairs(l) do
        if r.how == "de" then s.de = s.de + 1 else s.roll = s.roll + 1 end
        if r.allPassed then s.passed = s.passed + 1 end
        if r.winner and r.winner == me then s.mine = s.mine + 1 end
        s.value = s.value + (tonumber(r.value) or 0)
    end
    local t = { string.format("%.0f drops", s.n) }
    if s.de > 0 then t[#t + 1] = string.format("%.0f disenchanted", s.de) end
    if s.passed > 0 then t[#t + 1] = string.format("%.0f all passed", s.passed) end
    if s.mine > 0 then t[#t + 1] = string.format("%.0f yours", s.mine) end
    if s.value > 0 then t[#t + 1] = string.format("%.0fg", math.floor(s.value / 10000)) end
    s.text = table.concat(t, " · ")
    return s
end

-- the ledger as TorporSync's run-history export carries it: no links, a winner outside the guild only as "Non-guild player"
-- (the ledger keeps no class), your own character as yourself. guild(name) -> true for a guild member
function H.LedgerExport(h, guild)
    local out = {}
    for _, r in ipairs(H.Ledger(h)) do
        out[#out + 1] = { id = r.id, boss = r.boss or "?", how = r.how or "roll", winner = shownWinner(r, guild), roll = r.roll, allPassed = r.allPassed or nil, at = r.at }
    end
    return out
end

local function ledgerTool(h, id)
    local s, items, n = H.LedgerSummary(h), {}, 0
    for _, r in ipairs(H.Ledger(h)) do
        if not id or r.id == id then
            n = n + 1
            if #items < 5 then items[#items + 1] = { i = r.id, how = r.how, boss = r.boss, w = shownWinner(r, ns.Chars and ns.Chars.InGuild), roll = r.roll } end
        end
    end
    return { n = n, de = s and s.de or 0, mine = s and s.mine or 0, items = items }
end
local toolsDone
function H.RegisterTools()
    local T = ns.Tools
    if toolsDone or not (T and T.Register) then return end
    toolsDone = true
    T.Register("loot.ledger", { kind = "read", desc = "The live run's loot and disenchant ledger: drops, disenchants, yours, the first 5 records",
        returns = "{ n, de, mine, items = { { i = item, how = 'roll' | 'de', boss, w = winner, roll } } }", run = function() return ledgerTool(live()) end })
    T.Register("loot.ledger_item", { kind = "read", desc = "What the live run's ledger says about one item id (who won it, how)",
        args = { item = { type = "id", req = true } }, returns = "{ n, de, mine, items = { { i, how, boss, w, roll } } }",
        run = function(a) return ledgerTool(live(), a.item) end })
end

local money
local function itemId(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
function H.OnEvent(ev, msg)
    if ev == "PLAYER_MONEY" then
        local m = tonumber(pc(_G.GetMoney))
        local e = live()
        if m and money and e and m > money then e.gold = e.gold + (m - money) end
        money = m
        return
    end
    local e = live()
    if not e or type(msg) ~= "string" then return end
    if ev == "CHAT_MSG_COMBAT_XP_GAIN" then
        local xp = tonumber(msg:match("dies, you gain (%d+) experience"))
        if xp then e.mobs, e.xp = e.mobs + 1, e.xp + xp end
    elseif ev == "CHAT_MSG_LOOT" then
        local link = msg:match("(|c%x+|Hitem:.-|h|r)")
        local id = itemId(link)
        if not id then return end
        local kind, roll, by = msg:match("^(%a+) Roll %- (%d+) for .- by (.+)$")
        if kind then
            e.pend = e.pend or {}
            local who = by == "You" and (pc(_G.UnitName, "player") or by) or by
            local key = id .. ":" .. who
            if not e.pend[key] then
                if (e.pendN or 0) >= PENDCAP then return end -- unresolved rolls (all passed) cannot pile up in SavedVariables
                e.pendN = (e.pendN or 0) + 1
            end
            e.pend[key] = { roll = tonumber(roll), kind = kind:lower() }
            return
        end
        local winner = msg:match("^(.-) won: ")
        if winner then
            if winner == "You" then winner = pc(_G.UnitName, "player") or winner end
            local p = (e.pend or {})[id .. ":" .. winner] or {}
            if #e.rolls < LOOTCAP then e.rolls[#e.rolls + 1] = { id = id, link = link, who = winner, roll = p.roll, kind = p.kind } end
            H.LedgerAdd(e, { id = id, link = link, boss = "?", how = p.kind == "disenchant" and "de" or "roll", winner = winner, roll = p.roll, at = tonumber(pc(_G.time)) })
            local pre = id .. ":" -- the item is decided: its roll lines are done
            for k in pairs(e.pend or {}) do if k:sub(1, #pre) == pre then e.pend[k] = nil; e.pendN = math.max(0, (e.pendN or 1) - 1) end end
            return
        end
        local who = msg:match("^You receive loot") and (pc(_G.UnitName, "player") or "You") or msg:match("^(.-) receives? loot")
        if who and #e.loot < LOOTCAP then e.loot[#e.loot + 1] = { id = id, link = link, who = who } end
    end
end

-- the recorder's entry for a stored run: the newest one that began at or before the run's start (within 3 hours)
local function extras(r)
    local best
    local s = r.start or r.when or 0
    for t, e in pairs(cdb()) do
        if (e.start == s or (t <= s and t >= s - 3 * 3600)) and (not best or t > best.t0) then best = e end
    end
    return best
end

-- the player's runs, newest first: { { r = RunCard entry, h = recorder extras or nil } }
function H.Runs()
    local out, rs = {}, runs()
    for i = #rs, 1, -1 do out[#out + 1] = { r = rs[i], h = extras(rs[i]) } end
    return out
end

-- runs of one instance: { n, best (s), avg (s) }
function H.Aggregate(list, inst)
    local n, sum, best = 0, 0, nil
    for _, r in ipairs(list) do
        r = r.r or r
        if r.inst == inst and (r.dur or 0) > 0 then
            n, sum = n + 1, sum + r.dur
            if not best or r.dur < best then best = r.dur end
        end
    end
    return { n = n, best = best, avg = n > 0 and math.floor(sum / n + 0.5) or nil }
end

-- F355: how many runs of a dungeon (by its name) our own logs hold; never mixed into the game's statistics count (Stats.DungeonLine)
function H.Count(title)
    local n = 0
    for _, r in ipairs(runs()) do if r.title == title then n = n + 1 end end
    return n
end

function H.Delete(id)
    local rs = runs()
    for i, r in ipairs(rs) do
        if r.id == id then
            local e = extras(r)
            if e then cdb()[e.t0] = nil end
            table.remove(rs, i)
            return true
        end
    end
end

if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "PLAYER_MONEY", "PLAYER_ENTERING_WORLD", "CHAT_MSG_COMBAT_XP_GAIN", "CHAT_MSG_LOOT", "PLAYER_LOGIN" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, ev, msg)
            if ev == "PLAYER_LOGIN" then pcall(H.RegisterTools); return end
            if ev == "PLAYER_ENTERING_WORLD" then money = tonumber(pc(_G.GetMoney)); return end
            pcall(H.OnEvent, ev, msg)
        end)
    end
end
