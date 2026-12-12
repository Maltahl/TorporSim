-- TorporSim: party quest grid (F227, spec naowh-party-quests.md 4.1): the dungeon's quests down the side, the group across the top, one cell
-- each: on it / ready / done / can pick up / not for them / unknown. Pure model (Grid) + a tiny party-lane protocol (Comm kind "Y").
-- Share all, ask to share, auto-accept and the pick-up route are other rows and not here.
-- Privacy: my quest states go to party members only after consent "partyquests" (Consent.lua) AND the setting partyQuestGrid; nothing else
-- leaves (no names, no gold, no alts). Without the addon on the other side the cell comes from the game (C_QuestLog.IsUnitOnQuest, a probe:
-- every call guarded, secret/absent/error = unknown). Nothing is sent in combat or chat lockdown; a refused ask is retried on the next trigger.
-- Messages (one Comm frame each, body <= 220 bytes, ";" separated, GUIDs from the client):
--   ask     a;<asker GUID>;<dungeon key>
--   answer  r;<asker GUID>;<my GUID>;<dungeon key>;<part>/<parts>;<codes | ->      codes = letter + quest id, "," separated
--           letters o on it (not complete), r ready to hand in, d done, p can pick up. Part 1 replaces what the receiver knew, later parts add.
-- Limits: 8 parts, 200 codes, an unknown letter or a damaged part drops that member's whole state. Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local PQ = {}
ns.PartyQuests = PQ

PQ.KIND = "Y"
PQ.MAX_PARTS, PQ.MAX_CODES = 8, 200
PQ.FRESH = 600          -- an answer older than this is unknown again (s)
PQ.ANSWER_GAP = 2       -- same asker, same dungeon: one answer per this many seconds
PQ.ASK_GAP = 1          -- never ask twice for a dungeon inside this
PQ.DRAW_GAP = 5         -- a redraw of the grid asks again only after this long
PQ.REASK = 1            -- re-ask this long after a member's quest log changed
PQ.DRAWN_WINDOW = 300   -- only re-ask while the grid was drawn this recently
PQ.MAX_ASKERS = 40      -- answered-at memory, forgotten whole beyond this
PQ.LETTER = { o = "on", r = "ready", d = "done", p = "pick" }
local BODY_MAX = 220

local state = {}        -- member GUID -> { key, codes = { [questId] = letter }, n, last, total, t }
local answered = {}     -- asker GUID .. key -> time
local nAnswered = 0
local lastAsk = {}      -- key -> time
local drawn = {}        -- key -> { t, inst }
local reaskPending = false
local redrawPending = false
local lastConsentAsk
local regs = {}
local recent       -- set below

function PQ.Now() return (_G.GetTime or os.clock)() end
local function now() return PQ.Now() end
local function call(f, ...)
    if type(f) ~= "function" then return nil end
    local r = { pcall(f, ...) }
    if r[1] then return r[2] end
end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function inCombat() return call(_G.InCombatLockdown) and true or false end

-- the dungeon key on the wire: lowercase letters, digits and single spaces
function PQ.Key(name)
    local k = tostring(name or ""):lower():gsub("[^%w ]", ""):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    return k:sub(1, 30)
end

---------------------------------------------------------------- switches
-- "off" (setting off) | "unanswered" (consent not asked or answered yet) | "no" (consent answered No) | "on"
function PQ.Status()
    local S, C = ns.Settings, ns.Consent
    if not (S and S.Get and S.Get("partyQuestGrid") == true) then return "off" end
    if not (C and C.Answered and C.Answered("partyquests")) then return "unanswered" end
    return C.Get("partyquests") and "on" or "no"
end
function PQ.Active()
    local S, C = ns.Settings, ns.Consent
    return (S and S.Get and S.Get("partyQuestGrid") == true and C and C.Get and C.Get("partyquests") == true) and true or false
end
-- never in combat, never in chat lockdown (a secret answer counts as locked)
local function blocked()
    if inCombat() then return true end
    local c = _G.C_ChatInfo
    if c and type(c.InChatMessagingLockdown) == "function" then
        local ok, v = pcall(c.InChatMessagingLockdown)
        if not ok or secret(v) or v then return true end
    end
    local G = ns.Governor
    if G and G.MayComm and not G.MayComm() then return true end
    return false
end

---------------------------------------------------------------- the group
-- me first, then party1..party4: { unit, guid, name, me }; a secret or missing GUID leaves the member out
function PQ.Members()
    local out = {}
    local mine = call(_G.UnitGUID, "player")
    if type(mine) ~= "string" or secret(mine) or mine == "" then return out, nil end
    out[1] = { unit = "player", guid = mine, name = "You", me = true }
    if not call(_G.IsInGroup) or call(_G.IsInRaid) then return out, mine end
    local n = math.min(4, tonumber(call(_G.GetNumSubgroupMembers)) or 0)
    for i = 1, n do
        local u = "party" .. i
        local g = call(_G.UnitGUID, u)
        if type(g) == "string" and not secret(g) and g ~= "" and #g <= 40 then
            local nm = call(_G.UnitName, u)
            out[#out + 1] = { unit = u, guid = g, name = (type(nm) == "string" and not secret(nm) and nm ~= "") and nm or "?" }
        end
    end
    return out, mine
end
local function member(guid)
    for _, m in ipairs(PQ.Members()) do if m.guid == guid and not m.me then return m end end
end

---------------------------------------------------------------- my own states
local function level() local l = call(_G.UnitLevel, "player"); return type(l) == "number" and not secret(l) and l or 1 end
local function eligible(J, q, lvl)
    if not J.ForPlayer(q) then return false end
    local e = ns.QuestGraph and ns.QuestGraph.Entry and ns.QuestGraph.Entry(q.id) or {}
    if lvl < (tonumber(e.m) or tonumber(q.m) or tonumber(q.lv) or 0) then return false end
    local h = J.QuestHelp(q)
    if h.closed or h.notOffered then return false end
    for _, r in ipairs(type(q.pre) == "table" and q.pre or {}) do if J.QuestStatus(r) ~= "done" then return false end end
    for _, r in ipairs(type(e.pg) == "table" and e.pg or {}) do if J.QuestStatus(r) ~= "done" then return false end end
    if type(e.ps) == "table" and #e.ps > 0 then
        local any = false
        for _, r in ipairs(e.ps) do if J.QuestStatus(r) == "done" then any = true end end
        if not any then return false end
    end
    return true
end
-- -> ordered { { id, letter } } of the quests of inst I am on / ready / done / can pick up (the rest is "not for me")
function PQ.MyStates(inst)
    local J, out = ns.Journal, {}
    if not J then return out end
    local lvl = level()
    for _, q in ipairs(inst and inst.q or {}) do
        local st = J.QuestStatus(q.id)
        local letter
        if st == "done" then letter = "d"
        elseif st == "log" then
            local C = _G.C_QuestLog
            local ready = call(C and C.IsComplete or _G.IsQuestComplete, q.id)
            letter = (ready == true and not secret(ready)) and "r" or "o"
        elseif eligible(J, q, lvl) then letter = "p" end
        if letter then out[#out + 1] = { id = q.id, letter = letter } end
    end
    return out
end

---------------------------------------------------------------- wire format
local function parseCodes(s)
    local codes, n = {}, 0
    if s == "-" then return codes, 0 end
    for c in (s .. ","):gmatch("([^,]*),") do
        local l, id = c:match("^([ordp])(%d+)$")
        if not l or #id > 9 then return nil end
        n = n + 1
        if n > PQ.MAX_CODES then return nil end
        codes[tonumber(id)] = l
    end
    return codes, n
end
-- an answer split into parts that fit one frame (body <= 220); at most MAX_PARTS parts and MAX_CODES codes
function PQ.AnswerParts(asker, me, key, states)
    local head = "r;" .. asker .. ";" .. me .. ";" .. key .. ";"
    local budget = BODY_MAX - #head - 4 -- "n/m;"
    local parts, cur = {}, {}
    local curLen = 0
    local count = 0
    for _, s in ipairs(states) do
        count = count + 1
        if count > PQ.MAX_CODES then break end
        local code = s.letter .. string.format("%.0f", s.id)
        local add = #code + (#cur > 0 and 1 or 0)
        if curLen + add > budget and #cur > 0 then
            parts[#parts + 1] = table.concat(cur, ",")
            cur, curLen, add = {}, 0, #code
        end
        cur[#cur + 1] = code
        curLen = curLen + add
    end
    if #cur > 0 or #parts == 0 then parts[#parts + 1] = #cur > 0 and table.concat(cur, ",") or "-" end
    while #parts > PQ.MAX_PARTS do parts[#parts] = nil end
    local out = {}
    for i, p in ipairs(parts) do out[i] = string.format("%s%d/%d;%s", head, i, #parts, p) end
    return out
end

local function send(body)
    local C = ns.Comm
    if not (C and C.SendGroup) then return nil end
    return C.SendGroup(PQ.KIND, body)
end

---------------------------------------------------------------- instances
local function instances()
    local GD = ns.GD
    local ok, d = pcall(function() return GD and GD.Data and GD.Data() end)
    return ok and type(d) == "table" and type(d.inst) == "table" and d.inst or {}
end
function PQ.FindInst(name)
    local want, loose = PQ.Key(name), nil
    if want == "" then return nil end
    for _, i in ipairs(instances()) do
        local k = PQ.Key(i.n)
        if k == want then return i end
        if not loose and k:find(want, 1, true) then loose = i end
    end
    return loose
end

---------------------------------------------------------------- receiving
local function onAsk(sender, asker, key, guid)
    if not PQ.Active() or not guid or asker ~= guid then return end
    if not member(guid) then return end
    if blocked() then return end
    local inst
    for _, i in ipairs(instances()) do if PQ.Key(i.n) == key then inst = i; break end end
    if not inst then return end
    local t, rk = now(), guid .. key
    if answered[rk] and t - answered[rk] < PQ.ANSWER_GAP then return end
    local _, me = PQ.Members()
    if not me then return end
    local parts = PQ.AnswerParts(guid, me, key, PQ.MyStates(inst))
    local sentAny = false
    for _, body in ipairs(parts) do if send(body) then sentAny = true end end
    if sentAny then
        if not answered[rk] then
            if nAnswered >= PQ.MAX_ASKERS then answered, nAnswered = {}, 0 end
            nAnswered = nAnswered + 1
        end
        answered[rk] = t
    end
end

-- an answer changed the grid: one redraw 0.2 s later, only while the grid was drawn recently and never in combat
redrawPending = false
local function redrawSoon()
    if redrawPending or not recent() then return end
    local C = _G.C_Timer
    if not (C and C.After) then return end
    redrawPending = true
    C.After(0.2, function()
        redrawPending = false
        local JV = ns.JournalView
        if JV and JV.Refresh and not inCombat() then pcall(JV.Refresh) end
    end)
end
local function onAnswer(sender, recip, from, key, part, total, codes, guid)
    local _, me = PQ.Members()
    if not me or recip ~= me or not guid or from ~= guid or not member(guid) then return end
    part, total = tonumber(part), tonumber(total)
    if not part or not total or total < 1 or total > PQ.MAX_PARTS or part < 1 or part > total then state[guid] = nil; return end
    local parsed, n = parseCodes(codes)
    if not parsed then state[guid] = nil; return end
    if part == 1 then state[guid] = { key = key, codes = parsed, n = n, last = 1, total = total, t = now() }; redrawSoon(); return end
    local s = state[guid]
    if not (s and s.key == key and s.total == total and s.last == part - 1) then return end
    for id, l in pairs(parsed) do s.codes[id] = l end
    s.n = s.n + n
    if s.n > PQ.MAX_CODES then state[guid] = nil; return end
    s.last, s.t = part, now()
    redrawSoon()
end

-- Comm handler (party lane): sender, body, frame, the GUID Comm verified for the sender
function PQ.OnMessage(sender, body, _, guid)
    if secret(body) or type(body) ~= "string" or #body > BODY_MAX or type(guid) ~= "string" then return end
    local asker, key = body:match("^a;([^;]+);([^;]+)$")
    if asker then return onAsk(sender, asker, key, guid) end
    local recip, from, k, part, total, codes = body:match("^r;([^;]+);([^;]+);([^;]+);(%d+)/(%d+);(.*)$")
    if recip then return onAnswer(sender, recip, from, k, part, total, codes, guid) end
end

---------------------------------------------------------------- asking
-- ask the group for inst's quests; -> true | nil, why
function PQ.Ask(inst)
    if not PQ.Active() then return nil, "off" end
    local key = PQ.Key(inst and inst.n)
    if key == "" then return nil, "dungeon" end
    local mem, me = PQ.Members()
    if #mem < 2 then return nil, "no group" end
    if blocked() then return nil, "later" end
    local t = now()
    if lastAsk[key] and t - lastAsk[key] < PQ.ASK_GAP then return nil, "gap" end
    if not send("a;" .. me .. ";" .. key) then return nil, "comms" end
    lastAsk[key] = t
    return true
end
-- the grid for inst was drawn: remember it (re-asks follow member changes for a while) and ask
function PQ.OnGridDrawn(inst)
    local key = PQ.Key(inst and inst.n)
    if key == "" then return nil end
    local t = now()
    drawn[key] = { t = t, inst = inst }
    -- the consent question could not be asked in combat or an instance (Consent.Ask): ask again from here, at most every 30 s, never after an answer
    local S, C = ns.Settings, ns.Consent
    if S and S.Get and S.Get("partyQuestGrid") == true and C and C.Answered and not C.Answered("partyquests") and C.Ask
        and (not lastConsentAsk or t - lastConsentAsk >= 30) then
        lastConsentAsk = t
        pcall(C.Ask, "partyquests", function() PQ.Sync() end)
    end
    if lastAsk[key] and t - lastAsk[key] < PQ.DRAW_GAP then return nil end
    return (PQ.Ask(inst))
end

function recent()
    local t, any = now(), false
    for k, d in pairs(drawn) do if t - d.t > PQ.DRAWN_WINDOW then drawn[k] = nil else any = true end end
    return any
end
local function reaskSoon(delay)
    if reaskPending or not recent() then return end
    local C = _G.C_Timer
    if not (C and C.After) then return end
    reaskPending = true
    C.After(delay or PQ.REASK, function()
        reaskPending = false
        if not PQ.Active() then return end
        local t = now()
        for _, d in pairs(drawn) do if t - d.t <= PQ.DRAWN_WINDOW then PQ.Ask(d.inst) end end
    end)
end

function PQ.OnEvent(ev, unit)
    if ev == "UNIT_QUEST_LOG_CHANGED" then
        if type(unit) == "string" and unit:find("^party%d$") then reaskSoon(PQ.REASK) end
    elseif ev == "GROUP_ROSTER_UPDATE" then
        local mem, missing = PQ.Members(), false
        local here = {}
        for _, m in ipairs(mem) do here[m.guid] = true; if not m.me and not state[m.guid] then missing = true end end
        for g in pairs(state) do if not here[g] then state[g] = nil end end
        if missing then reaskSoon(PQ.REASK) end
        PQ.Sync()
    end
end

---------------------------------------------------------------- listeners: none unless the option and the consent are on
local function reg(event, want)
    local f = PQ.frame
    if not f then return end
    if want and not regs[event] then pcall(f.RegisterEvent, f, event); regs[event] = true
    elseif not want and regs[event] then pcall(f.UnregisterEvent, f, event); regs[event] = nil end
end
function PQ.Wipe() state, answered, nAnswered, lastAsk, drawn, reaskPending, redrawPending, lastConsentAsk = {}, {}, 0, {}, {}, false, false, nil end
function PQ.Sync()
    local setting = ns.Settings and ns.Settings.Get and ns.Settings.Get("partyQuestGrid") == true
    local C = ns.Consent
    if setting and C and C.Answered and not C.Answered("partyquests") and C.Ask then pcall(C.Ask, "partyquests", function() PQ.Sync() end) end
    local on = PQ.Active()
    if on and not PQ.frame and type(_G.CreateFrame) == "function" then
        local ok, f = pcall(_G.CreateFrame, "Frame")
        if ok and f then PQ.frame = f; pcall(f.SetScript, f, "OnEvent", function(_, ev, ...) pcall(PQ.OnEvent, ev, ...) end) end
    end
    reg("GROUP_ROSTER_UPDATE", on)
    reg("UNIT_QUEST_LOG_CHANGED", on and call(_G.IsInGroup) and true or false)
    if not on then PQ.Wipe() end
    return on
end

---------------------------------------------------------------- the grid model
-- a member's live "on it" from the game; true only on a plain true, never in combat; secret / missing / error = not known
local function liveOn(unit, id)
    if inCombat() then return false end
    local C = _G.C_QuestLog
    local f = C and C.IsUnitOnQuest
    if type(f) ~= "function" then return false end
    local ok, v = pcall(f, unit, id)
    return ok and not secret(v) and v == true
end
-- -> { key, members = { { guid, name, unit, me } }, rows = { { id, name, cells = { state per member }, share } }, counts }
-- cell: "on" | "ready" | "done" | "pick" | "not" | "unknown"
function PQ.Grid(inst)
    local J = ns.Journal
    local key = PQ.Key(inst and inst.n)
    local members = PQ.Members()
    local mine = {}
    for _, s in ipairs(PQ.MyStates(inst)) do mine[s.id] = s.letter end
    local t = now()
    local g = { key = key, members = members, rows = {}, counts = { on = 0, ready = 0, done = 0, pick = 0, ["not"] = 0, unknown = 0 } }
    for _, q in ipairs(J and J.Quests and J.Quests(inst) or {}) do
        local row = { id = q.id, name = q.n, cells = {} }
        local pickAny = false
        for i, m in ipairs(members) do
            local cell
            if m.me then cell = PQ.LETTER[mine[q.id] or ""] or "not"
            else
                local s = state[m.guid]
                local fresh = s and s.key == key and t - s.t <= PQ.FRESH
                local complete = fresh and s.last == s.total -- until the last part is in, a quest not listed may still come
                local code = fresh and s.codes[q.id]
                local live = false
                if not code or code == "p" then live = liveOn(m.unit, q.id) end -- the game is asked only when the answer does not settle it
                if code then
                    cell = PQ.LETTER[code]
                    if code == "p" and live then cell = "on" end
                elseif complete then cell = live and "on" or "not"
                else cell = live and "on" or "unknown" end
                if cell == "pick" then pickAny = true end
            end
            row.cells[i] = cell
            g.counts[cell] = g.counts[cell] + 1
        end
        row.share = (pickAny and (mine[q.id] == "o" or mine[q.id] == "r")) or nil
        g.rows[#g.rows + 1] = row
    end
    return g
end

---------------------------------------------------------------- John tools (F300): counts only, never names or GUIDs
local TL = ns.Tools
if TL and TL.Register then
    local function dungeon(a)
        local inst = PQ.FindInst(a.dungeon)
        if not inst then error("no such dungeon", 0) end
        return inst
    end
    TL.Register("party.quest_grid", { kind = "read", desc = "Party quest grid of a dungeon as counts of cells (on it, ready, done, can pick up, unknown) over you and your party; no names",
        args = { dungeon = { type = "string", req = true, max = 60 } }, returns = "{ dungeon, members, quests, on, ready, done, canPick, unknown }",
        run = function(a)
            local inst = dungeon(a)
            local g = PQ.Grid(inst)
            local c = g.counts
            return { dungeon = tostring(inst.n):sub(1, 30), members = #g.members, quests = #g.rows, on = c.on, ready = c.ready, done = c.done, canPick = c.pick, unknown = c.unknown }
        end })
    TL.Register("party.ask_grid", { kind = "action", desc = "Ask your party's TorporSim for their quest states of a dungeon (needs the party quest grid option and consent)",
        args = { dungeon = { type = "string", req = true, max = 60 } }, returns = "{ asked, why }",
        run = function(a)
            local ok, why = PQ.Ask(dungeon(a))
            return { asked = ok and true or false, why = why }
        end })
end

---------------------------------------------------------------- wiring
if ns.Codec and ns.Codec.MAX_CHUNKS then ns.Codec.MAX_CHUNKS[PQ.KIND] = 1 end
if ns.Comm and ns.Comm.Register then ns.Comm.Register(PQ.KIND, PQ.OnMessage, "partyquests", function() return PQ.Active() end, { group = true }) end
if ns.On then ns.On("CONSENT", function() PQ.Sync() end) end
do -- one look after login whether the option is on (then listeners; off: none)
    local ok, f = pcall(_G.CreateFrame or error, "Frame")
    if ok and f and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_ENTERING_WORLD")
        f:SetScript("OnEvent", function(self) self:UnregisterEvent("PLAYER_ENTERING_WORLD"); pcall(PQ.Sync) end)
    end
end
return PQ
