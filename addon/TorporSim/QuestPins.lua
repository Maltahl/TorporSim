-- TorporSim: quest giver + objective pins, quest tooltip lines, nameplate quest marks and party objective sharing (F235).
-- Clean-room spec torpor-specs/specs/naowh-quest-pins.md (behaviour only; nothing copied from NaowhForever; blackthornes-farmer is
-- interface only: the objective count has its own side on the plate, the kill tag keeps the other).
-- This file is the logic and the hooks; the pin frames are drawn from QP.GiverPins / QP.ObjectivePins by Marks.lua's layer (open: the
-- `qspots` data pack must exist first, until then QP.Data() is nil and every list is empty).
-- Data (QP.Data()): { quests = { [qid] = { title, level, objectives = { { item, index (within its kind, 0 = unknown), text,
--   sources = { { kind, id, name, map, camps = { {x, y} (map percent) } } } } }, handin = { npc, map, x, y } } },
--   rev = { creature|object|item = { [id] = { { qid, objective number } } } } }
-- Log state (QP.ReadLog()): { [qid] = { complete, failed, objectives = { { have, need, finished, type } } } }
-- Forever: no pin setter is ever called (pass-through is overridden), GUID/name reads check issecretvalue, party messages never in
-- combat, chat lockdown or a raid, and only with the "qparty" consent (off until the player says Yes).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local QP = {}
ns.QuestPins = QP
local lastN = 0 -- group size at the last roster update

QP.MERGE_PCT, QP.MAX_SOURCES = 3, 4
QP.MAX_QUESTS, QP.MAX_OBJS, QP.MAX_COUNT, QP.MAX_BODY = 35, 10, 999, 240
QP.SETTLE = 2
QP.KIND = "Q"
QP.PlateSide = "right" -- the kill tag (Farms/Blackthornes row) keeps the left
QP.SWITCHES = { "givers", "objectives", "minimap", "tooltips", "nameplates", "party", "only_chains", "pvp", "dungeonTint" }
QP.members = {}  -- guid -> { name, guild, class, [qid] = { [objective position] = { have, need, isItem } } }; session only

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function pc(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return r[2], r[3], r[4] end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function sorted(t) local k = {}; for key in pairs(t) do k[#k + 1] = key end; table.sort(k); return k end

---------------------------------------------------------------- settings (ours) and hidden quests (per character, owner only)
local DEFAULTS = { givers = false, objectives = false, minimap = false, tooltips = false, nameplates = false, party = false,
    only_chains = false, pvp = true, dungeonTint = true, size = 1 }
function QP.Cfg()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.settings) ~= "table" then d.settings = {} end
    if type(d.settings.qpins) ~= "table" then d.settings.qpins = {} end
    local c = d.settings.qpins
    for k, v in pairs(DEFAULTS) do if c[k] == nil then c[k] = v end end
    return c
end
function QP.Set(key, on)
    local ok = false
    for _, k in ipairs(QP.SWITCHES) do if k == key then ok = true end end
    if not ok then return nil, "unknown switch" end
    QP.Cfg()[key] = on and true or false
    if key == "party" and on then lastN = 0; QP.sent = nil; QP.forceSnap = true; QP.Dirty() end -- re-announce to a group we are already in
    return true
end
function QP.Hidden()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    local key = ns.CharKey and ns.CharKey() or "me"
    d.chars = type(d.chars) == "table" and d.chars or {}
    d.chars[key] = type(d.chars[key]) == "table" and d.chars[key] or {}
    local c = d.chars[key]
    c.qatlas = type(c.qatlas) == "table" and c.qatlas or {}
    c.qatlas.hidden = type(c.qatlas.hidden) == "table" and c.qatlas.hidden or {}
    return c.qatlas.hidden
end
function QP.Hide(qid) qid = tonumber(qid); if not qid then return nil end; QP.Hidden()[qid] = true; return true end
function QP.UnhideAll() local h = QP.Hidden(); local n = 0; for k in pairs(h) do h[k] = nil; n = n + 1 end; return n end

---------------------------------------------------------------- data and the quest log
QP.data = nil
function QP.Data() return QP.data end
-- ponytail: the lazy `qspots` pack is built by tools/ (open); until it ships the lists are empty
local function quests() local d = QP.Data(); return d and d.quests or {} end
local function rev(kind, id) local d = QP.Data(); local r = d and d.rev and d.rev[kind]; return r and r[id] or nil end

function QP.ReadLog()
    local Q = _G.C_QuestLog
    local out = {}
    if type(Q) ~= "table" then return out end
    local n = pc(Q.GetNumQuestLogEntries) or 0
    for i = 1, math.min(tonumber(n) or 0, 100) do
        local info = pc(Q.GetInfo, i)
        local qid = type(info) == "table" and not info.isHeader and tonumber(info.questID)
        if qid and not secret(qid) then
            local objs = pc(Q.GetQuestObjectives, qid) or {}
            local list = {}
            for j, o in ipairs(objs) do
                local ok = not (secret(o.numFulfilled) or secret(o.numRequired) or secret(o.finished))
                local have, need = ok and tonumber(o.numFulfilled) or 0, ok and tonumber(o.numRequired) or 0
                list[j] = { have = have, need = need, finished = ok and o.finished == true, type = not secret(o.type) and o.type or nil }
            end
            out[qid] = { complete = pc(Q.IsComplete, qid) == true, failed = pc(Q.IsFailed, qid) == true, objectives = list }
        end
    end
    return out
end

---------------------------------------------------------------- pins
-- The map calls CheckMouseButtonPassthrough on every pin; its setter is protected, so the default makes our refresh blocked in
-- combat. Our pins override it as a no-op. -> the same table
function QP.MakePin(pin)
    pin = pin or {}
    pin.CheckMouseButtonPassthrough = function() end
    return pin
end

-- greedy clusters of points within `pct` map percent; items = payloads of the merged points
local function cluster(points, pct)
    local cl = {}
    for _, p in ipairs(points) do
        local hit
        for _, c in ipairs(cl) do
            local dx, dy = c.x - p[1], c.y - p[2]
            if dx * dx + dy * dy <= pct * pct then hit = c; break end
        end
        if hit then
            hit.x, hit.y = (hit.x * hit.n + p[1]) / (hit.n + 1), (hit.y * hit.n + p[2]) / (hit.n + 1)
            hit.n = hit.n + 1; hit.items[#hit.items + 1] = p.item
        else cl[#cl + 1] = { x = p[1], y = p[2], n = 1, items = { p.item } } end
    end
    return cl
end
function QP.MergeCamps(points, pct)
    local r = cluster(points, pct or QP.MERGE_PCT)
    for _, c in ipairs(r) do c.items = nil end
    return r
end

-- sources on `map` when any are there (item droppers are listed world-wide), at most `max`, most spawns first
function QP.PickSources(sources, map, max)
    local here = {}
    for _, s in ipairs(sources or {}) do if s.map == map then here[#here + 1] = s end end
    local list = {}
    for _, s in ipairs(#here > 0 and here or sources or {}) do list[#list + 1] = s end
    table.sort(list, function(a, b)
        local x, y = #(a.camps or {}), #(b.camps or {})
        if x ~= y then return x > y end
        return (a.id or 0) < (b.id or 0)
    end)
    for i = #list, (max or QP.MAX_SOURCES) + 1, -1 do list[i] = nil end
    return list
end

-- the objective's position in the game's list (pairing by index within its kind: items apart from kills/uses) | nil when unknown
local function posOf(o, list, isItem)
    if not o.index or o.index == 0 then return nil end
    local n = 0
    for i, g in ipairs(list) do
        if (isItem(g) and true or false) == (o.item and true or false) then
            n = n + 1
            if n == o.index then return i end
        end
    end
end
local function logItem(g) return g.type == "item" end
local function partyItem(g) return g.isItem == true end
QP.PosOf = posOf

-- an objective's pins stay until its game objective is done; unknown position: until every objective of that kind is
local function unfinished(o, gobjs)
    local i = posOf(o, gobjs, logItem)
    if i then return not gobjs[i].finished end
    local seen = false
    for _, g in ipairs(gobjs) do
        if logItem(g) == (o.item and true or false) then seen = true; if not g.finished then return true end end
    end
    return not seen
end

-- -> pins for the map: { map, x, y, kind = "obj" | "handin", quests = { { qid, title, text } } }
function QP.ObjectivePins(log, mapId, hidden)
    hidden = hidden or {}
    local pts, hand = {}, {}
    for _, qid in ipairs(sorted(log or {})) do
        local st, q = log[qid], quests()[qid]
        if q and not hidden[qid] and not st.failed then
            local done = st.complete or #(q.objectives or {}) == 0 or #(st.objectives or {}) == 0
            if done then
                local h = q.handin
                if h and (mapId == nil or h.map == mapId) then hand[#hand + 1] = { h.x, h.y, map = h.map, item = { qid = qid, title = q.title } } end
            else
                for _, o in ipairs(q.objectives) do
                    if unfinished(o, st.objectives) then
                        for _, s in ipairs(QP.PickSources(o.sources, q.handin and q.handin.map or mapId, QP.MAX_SOURCES)) do
                            if mapId == nil or s.map == mapId then
                                for _, c in ipairs(s.camps or {}) do pts[#pts + 1] = { c[1], c[2], map = s.map, item = { qid = qid, title = q.title, text = o.text } } end
                            end
                        end
                    end
                end
            end
        end
    end
    local out = {}
    local function emit(points, kind)
        local byMap, maps = {}, {}
        for _, p in ipairs(points) do if not byMap[p.map] then byMap[p.map] = {}; maps[#maps + 1] = p.map end; table.insert(byMap[p.map], { p[1], p[2], item = p.item }) end
        table.sort(maps)
        for _, m in ipairs(maps) do
            for _, c in ipairs(cluster(byMap[m], QP.MERGE_PCT)) do
                local list, seen = {}, {}
                for _, it in ipairs(c.items) do
                    local k = it.qid .. "|" .. tostring(it.text)
                    if not seen[k] then seen[k] = true; list[#list + 1] = { qid = it.qid, title = it.title, text = it.text } end
                end
                out[#out + 1] = { map = m, x = c.x, y = c.y, kind = kind, quests = list }
            end
        end
    end
    emit(pts, "obj"); emit(hand, "handin")
    return out
end

function QP.Listed(log, hidden)
    local out = {}
    for _, qid in ipairs(sorted(log or {})) do
        local q = quests()[qid]
        if q then out[#out + 1] = { qid = qid, title = q.title, hidden = (hidden or {})[qid] == true } end
    end
    return out
end

-- giver pins of one map: every giver whose quest is Open (status(g)) and not hidden. A map with no giver is skipped before any lookup.
-- g = { qid, map, x, y, repeatable, dungeon, pvp, chain }
function QP.GiverPins(givers, mapId, status, hidden, cfg)
    local out = {}
    if not (cfg and cfg.givers) then return out end
    local here = false
    for _, g in ipairs(givers or {}) do if g.map == mapId then here = true; break end end
    if not here then return out end
    hidden = hidden or {}
    for _, g in ipairs(givers) do
        if g.map == mapId and not hidden[g.qid] and not (g.pvp and cfg.pvp == false)
            and not (cfg.only_chains and not (g.chain or g.dungeon)) and status(g) == "open" then
            out[#out + 1] = { qid = g.qid, map = g.map, x = g.x, y = g.y,
                style = g.dungeon and "dungeon" or g.pvp and "plain" or g.repeatable and "repeat" or "gold" }
        end
    end
    return out
end

-- minimap: own copies; givers inside the game's own mark radius are skipped (a grey one only while low-level tracking is on)
function QP.MinimapFilter(pins, px, py, radius, lowTracking)
    local out = {}
    for _, p in ipairs(pins or {}) do
        local dx, dy = p.x - px, p.y - py
        local marked = dx * dx + dy * dy <= radius * radius and (not p.grey or lowTracking)
        if not marked then local c = {}; for k, v in pairs(p) do c[k] = v end; out[#out + 1] = c end
    end
    return out
end

-- quest XP when you are over the quest: 6 levels over 80 %, 7 over 60 %, more 50 %; nothing at the level cap
function QP.XPScale(level, qlevel, xp, maxLevel)
    if not (tonumber(level) and tonumber(qlevel) and tonumber(xp)) then return nil end
    if maxLevel and level >= maxLevel then return nil end
    local d = level - qlevel
    local f = d <= 5 and 1 or d == 6 and 0.8 or d == 7 and 0.6 or 0.5
    return math.floor(xp * f + 0.5)
end

---------------------------------------------------------------- what needs this creature / object / item
-- -> { { qid, title, text, have, need } } for my unfinished objectives
function QP.Needs(kind, id, log)
    local out = {}
    for _, r in ipairs(rev(kind, id) or {}) do
        local qid, n = r[1], r[2]
        local q, st = quests()[qid], log and log[qid]
        local o = q and q.objectives and q.objectives[n]
        if o and st and not st.complete and not st.failed and unfinished(o, st.objectives) then
            local i = posOf(o, st.objectives, logItem)
            local g = i and st.objectives[i]
            if not g then for _, x in ipairs(st.objectives) do if logItem(x) == (o.item and true or false) and not x.finished then g = x; break end end end
            out[#out + 1] = { qid = qid, title = q.title, text = o.text, have = g and g.have or 0, need = g and g.need or 0 }
        end
    end
    return out
end

local function who(m)
    if m.guild == true and type(m.name) == "string" then return m.name end
    return "Non-guild " .. (m.class and tostring(m.class):lower():gsub("^%l", string.upper) or "Player") -- house rule: outsiders by class only
end
-- party lines: members' counts on the same objectives
function QP.PartyLines(kind, id, party)
    local out = {}
    for _, guid in ipairs(sorted(party or {})) do
        local m = party[guid]
        for _, r in ipairs(rev(kind, id) or {}) do
            local q = quests()[r[1]]
            local o = q and q.objectives and q.objectives[r[2]]
            local mine = m[r[1]]
            if o and type(mine) == "table" then
                local plist = {}
                for i = 1, QP.MAX_OBJS do plist[i] = mine[i] or { isItem = false } end
                local i = posOf(o, plist, partyItem)
                local g = i and mine[i]
                if g then out[#out + 1] = string.format("%s - %s %.0f/%.0f", who(m), q.title, g.have, g.need) end
            end
        end
    end
    table.sort(out)
    return out
end

-- tooltip lines. With a quest line from the game on the tooltip, only party progress is added. cfg nil = on (the live caller passes QP.Cfg())
function QP.TooltipLines(kind, id, log, gameHasQuestLine, party, cfg)
    if cfg and cfg.tooltips == false then return {} end
    local out = {}
    if not gameHasQuestLine then
        for _, n in ipairs(QP.Needs(kind, id, log)) do out[#out + 1] = string.format("%s - %s %.0f/%.0f", n.title, n.text, n.have, n.need) end
    end
    for _, l in ipairs(QP.PartyLines(kind, id, party)) do out[#out + 1] = l end
    return out
end

---------------------------------------------------------------- nameplates
function QP.PlateNpc(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    return tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
end
function QP.PlateWants(guid, forbidden, log)
    if forbidden then return false end
    local npc = QP.PlateNpc(guid)
    return npc ~= nil and #QP.Needs("creature", npc, log) > 0
end
-- "3/8" for the first objective this creature still serves (the kill tag is another string on the other side)
function QP.PlateText(npc, log)
    local n = QP.Needs("creature", npc, log)[1]
    return n and string.format("%.0f/%.0f", n.have, n.need) or nil
end

---------------------------------------------------------------- party objective sharing (Comm kind "Q", group lane)
-- body: "S;100:1=2/3/0,2=0/1/1;101:-" = header (S snapshot start, M more of a snapshot, D delta, A ask), then ";"-separated quests
-- "qid:" + "pos=have/need/isItem" list, or "qid:-" (quest gone, deltas only)
local function packQuest(st)
    local parts = {}
    for i, g in ipairs(st.objectives or {}) do
        if i > QP.MAX_OBJS then break end
        parts[#parts + 1] = string.format("%d=%.0f/%.0f/%d", i, math.min(g.have, QP.MAX_COUNT), math.min(g.need, QP.MAX_COUNT), logItem(g) and 1 or 0)
    end
    return table.concat(parts, ",")
end
function QP.Pack(log)
    local cur, n = {}, 0
    for _, qid in ipairs(sorted(log or {})) do
        local s = packQuest(log[qid])
        if s ~= "" and n < QP.MAX_QUESTS then cur[qid] = s; n = n + 1 end
    end
    return cur
end
local function split(first, entries)
    local out, cur = {}, nil
    for _, e in ipairs(entries) do
        if cur and #cur + 1 + #e > QP.MAX_BODY then out[#out + 1] = cur; cur = nil end
        if not cur then cur = (#out == 0 and first or (first == "S" and "M" or first)) .. ";" .. e else cur = cur .. ";" .. e end
    end
    if cur then out[#out + 1] = cur elseif first == "S" then out[1] = "S;" end
    return out
end

-- -> kind, { { qid, objs | false } } | nil when any field is bad (the whole message is dropped)
function QP.Parse(body, into)
    if type(body) ~= "string" or secret(body) or #body > 255 then return nil end
    local kind = body:sub(1, 1)
    if kind == "A" then return body == "A" and "A" or nil end
    if not (kind == "S" or kind == "M" or kind == "D") or body:sub(2, 2) ~= ";" then return nil end
    local list, n = {}, 0
    for q in (body:sub(3) .. ";"):gmatch("([^;]*);") do
        if q ~= "" then
            n = n + 1
            if n > QP.MAX_QUESTS then return nil end
            local qid, rest = q:match("^(%d+):(.+)$")
            qid = tonumber(qid)
            if not qid or qid > 999999 then return nil end
            if rest == "-" then
                if kind ~= "D" then return nil end
                list[#list + 1] = { qid, false }
            else
                local objs, c = {}, 0
                for o in (rest .. ","):gmatch("([^,]*),") do
                    local pos, have, need, item = o:match("^(%d+)=(%d+)/(%d+)/([01])$")
                    pos, have, need = tonumber(pos), tonumber(have), tonumber(need)
                    c = c + 1
                    if not pos or pos < 1 or pos > QP.MAX_OBJS or c > QP.MAX_OBJS or have > QP.MAX_COUNT or need > QP.MAX_COUNT then return nil end
                    objs[pos] = { have = have, need = need, isItem = item == "1" }
                end
                list[#list + 1] = { qid, objs }
            end
        end
    end
    if into then
        if kind == "S" then for k in pairs(into) do into[k] = nil end end
        for _, e in ipairs(list) do
            if e[2] then local arr = {}; for pos, o in pairs(e[2]) do arr[pos] = o end; into[e[1]] = arr else into[e[1]] = nil end
        end
    end
    return kind, list
end

local function consentOn() return ns.Consent and ns.Consent.Get("qparty") == true end
local function lockdown()
    local C = _G.C_ChatInfo
    return inCombat() or (C and pc(C.InChatMessagingLockdown) == true) or false
end
local function partyOn() return consentOn() and QP.Cfg().party == true end
-- nil when a party message may go out now, else why not
function QP.Gate()
    if not partyOn() then return "off" end
    if not pc(_G.IsInGroup) then return "no group" end
    if pc(_G.IsInRaid) then return "raid" end
    if lockdown() then return "later" end
    return nil
end

-- gated here first, so Comm's own hold-and-flush-after-combat queue (which would not know a raid from a party) is never used
QP.send = function(body)
    if QP.Gate() then return nil end
    return ns.Comm and ns.Comm.SendGroup and ns.Comm.SendGroup(QP.KIND, body)
end
QP.sent, QP.forceSnap, QP.pending, QP.needAsk = nil, false, false, false

-- one snapshot (first send, after a refused send, a new member's ask), later only what changed. -> messages sent
function QP.Flush(forceSnapshot)
    QP.pending = false
    if forceSnapshot then QP.forceSnap = true end -- kept until a snapshot really goes out (a refused gate must not lose it)
    local why = QP.Gate()
    if why then if why == "later" then QP.pending = true end; return 0 end
    if QP.needAsk then QP.needAsk = false; QP.send("A") end -- a join we could not announce yet
    local cur = QP.Pack(QP.ReadLog())
    local bodies
    if QP.forceSnap or not QP.sent then
        local e = {}
        for _, qid in ipairs(sorted(cur)) do e[#e + 1] = qid .. ":" .. cur[qid] end
        bodies = split("S", e)
    else
        local e = {}
        for _, qid in ipairs(sorted(cur)) do if QP.sent[qid] ~= cur[qid] then e[#e + 1] = qid .. ":" .. cur[qid] end end
        for _, qid in ipairs(sorted(QP.sent)) do if cur[qid] == nil then e[#e + 1] = qid .. ":-" end end
        if #e == 0 then return 0 end
        bodies = split("D", e)
    end
    local n = 0
    for _, b in ipairs(bodies) do
        if not QP.send(b) then QP.sent, QP.forceSnap = nil, true; return n end -- refused: the next send is a full snapshot
        n = n + 1
    end
    QP.sent, QP.forceSnap = cur, false
    return n
end

-- quest log changed: send once things settle (2 s)
function QP.Dirty()
    if QP.timer or not partyOn() then return end
    local T = _G.C_Timer
    if not (T and T.After) then QP.pending = true; return end
    QP.timer = true
    T.After(QP.SETTLE, function() QP.timer = nil; QP.Flush() end)
end

local function wipe(t) for k in pairs(t) do t[k] = nil end end
-- -> true when taken (or answered)
function QP.OnMessage(sender, body, _, guid)
    if not partyOn() or pc(_G.IsInRaid) then return false end
    if type(guid) ~= "string" or secret(guid) or type(sender) ~= "string" or secret(sender) then return false end
    local C = ns.Comm
    local want = C and C.GUIDOf and C.GUIDOf(sender, "PARTY")
    if want ~= guid then return false end -- sender and GUID must be the same party member
    local kind, list = QP.Parse(body)
    if not kind then return false end
    if kind == "A" then
        local t = (_G.GetTime or os.clock)()
        if QP.lastAnswer and t - QP.lastAnswer < QP.SETTLE then return true end -- answered one ask just now
        QP.lastAnswer, QP.forceSnap = t, true
        QP.Flush(true)
        return true
    end
    local m = QP.members[guid]
    if not m or kind == "S" then -- a delta or more-of-a-snapshot keeps the member we have
        m = { name = sender:gsub("%-.*$", ""), guild = C.InGuild and C.InGuild(sender) == true or false }
        local loc, file = pc(_G.GetPlayerInfoByGUID, guid)
        m.class = type(file) == "string" and file or type(loc) == "string" and loc or nil
    end
    local trial = {}
    for k, v in pairs(m) do if type(k) == "number" and kind ~= "S" then trial[k] = v end end
    for _, e in ipairs(list) do trial[e[1]] = e[2] or nil end
    local total = 0
    for _ in pairs(trial) do total = total + 1 end
    if total > QP.MAX_QUESTS then return false end
    if kind == "S" then for k in pairs(m) do if type(k) == "number" then m[k] = nil end end end
    for _, e in ipairs(list) do
        if e[2] then local arr = {}; for pos, o in pairs(e[2]) do arr[pos] = o end; m[e[1]] = arr else m[e[1]] = nil end
    end
    QP.members[guid] = m
    return true
end

-- GROUP_ROSTER_UPDATE: left the group -> drop everything; a member joined -> ask once and send a snapshot
function QP.OnGroupUpdate()
    if not pc(_G.IsInGroup) then wipe(QP.members); QP.sent, QP.forceSnap, lastN = nil, false, 0; return end
    local n = tonumber(pc(_G.GetNumGroupMembers)) or 0
    if n >= 2 and n > lastN and not pc(_G.IsInRaid) then -- a member joined (also solo -> pair): ask once, owe a snapshot
        QP.forceSnap, QP.needAsk = true, true -- owed even when the gate refuses now; Flush pays it
        if not QP.Gate() then QP.needAsk = false; QP.send("A") end
        QP.Dirty()
    end
    lastN = n
    local here = {}
    for i = 1, 4 do local g = pc(_G.UnitGUID, "party" .. i); if type(g) == "string" and not secret(g) then here[g] = true end end
    for guid in pairs(QP.members) do if not here[guid] then QP.members[guid] = nil end end
end

---------------------------------------------------------------- live hooks (feature-detected; in-game checks listed in the evidence)
-- unit tooltips: one post-call, added on first use, a no-op while the switch is off (post-calls cannot be removed)
local tipHooked = false
function QP.HookTooltips()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    if tipHooked or not (TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Unit) then return false end
    tipHooked = true
    pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Unit, function(tip, data)
        pcall(function()
            local c = QP.Cfg()
            if not c.tooltips or inCombat() or type(data) ~= "table" then return end
            local guid = data.guid
            if type(guid) ~= "string" or secret(guid) then return end
            local npc = tonumber(guid:match("^Creature%-%d+%-%d+%-%d+%-%d+%-(%d+)"))
            if not npc then return end
            local has = false
            local LT = E.TooltipDataLineType
            for _, l in ipairs(data.lines or {}) do
                if LT and (l.type == LT.QuestObjective or l.type == LT.QuestTitle) then has = true; break end
            end
            for _, line in ipairs(QP.TooltipLines("creature", npc, QP.ReadLog(), has, QP.members, c)) do tip:AddLine(line, 0.9, 0.8, 0.3) end
        end)
    end)
    return true
end

-- nameplate marks: our own small frame per plate, kept in our table (never written into the game's plate frame)
local marks = setmetatable({}, { __mode = "k" })
local function paint(unit, log)
    local NP = _G.C_NamePlate
    local plate = NP and NP.GetNamePlateForUnit and pc(NP.GetNamePlateForUnit, unit)
    if not plate or not _G.CreateFrame then return end
    local guid = pc(_G.UnitGUID, unit)
    local forbidden = plate.IsForbidden and pc(plate.IsForbidden, plate) == true
    local m = marks[plate]
    if not (QP.Cfg().nameplates and not inCombat() and QP.PlateWants(guid, forbidden, log)) then
        if m then m:Hide() end
        return
    end
    if not m then
        m = _G.CreateFrame("Frame", nil, plate)
        m:SetSize(40, 14)
        m.text = m:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        m.text:SetAllPoints()
        marks[plate] = m
    end
    m:ClearAllPoints()
    m:SetPoint("LEFT", plate, "RIGHT", 2, 0) -- QP.PlateSide: right; the kill tag keeps the left
    m.text:SetText(QP.PlateText(QP.PlateNpc(guid), log) or "")
    m:Show()
end
function QP.OnPlate(e, unit) if e == "NAME_PLATE_UNIT_ADDED" then if QP.Cfg().nameplates then paint(unit, QP.ReadLog()) end elseif marks and unit then
    local NP = _G.C_NamePlate; local plate = NP and NP.GetNamePlateForUnit and pc(NP.GetNamePlateForUnit, unit); if plate and marks[plate] then marks[plate]:Hide() end end end
function QP.RepaintPlates()
    local NP = _G.C_NamePlate
    local log = QP.ReadLog() -- once per event
    for _, plate in ipairs(NP and NP.GetNamePlates and pc(NP.GetNamePlates) or {}) do
        local u = plate.namePlateUnitToken
        if u and not secret(u) then paint(u, log) end
    end
end

---------------------------------------------------------------- events
function QP.OnEvent(e, unit)
    if e == "QUEST_LOG_UPDATE" then QP.Dirty(); if QP.Cfg().nameplates then QP.RepaintPlates() end
    elseif e == "NAME_PLATE_UNIT_ADDED" or e == "NAME_PLATE_UNIT_REMOVED" then QP.OnPlate(e, unit)
    elseif e == "GROUP_ROSTER_UPDATE" then QP.OnGroupUpdate()
    elseif e == "PLAYER_REGEN_ENABLED" and QP.pending then QP.Dirty() end
end
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS[QP.KIND] = 1 end
if ns.Comm and ns.Comm.Register then ns.Comm.Register(QP.KIND, QP.OnMessage, "qparty", nil, { group = true }) end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        for _, e in ipairs({ "QUEST_LOG_UPDATE", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_ENABLED", "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED" }) do pcall(f.RegisterEvent, f, e) end
        pcall(f.SetScript, f, "OnEvent", function(_, e, u) pcall(QP.OnEvent, e, u) end)
    end
end
QP.HookTooltips()
return QP
