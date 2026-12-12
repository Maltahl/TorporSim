-- TorporSim: the quest prerequisite graph behind /john quest <id|name> and the quest names shown for quest ids. Data only: the guild data's
-- qg table (tools/build-guild-addon.mjs questGraph: QuestieDB data tables, GPL-3.0; no Questie code). q[id] = { n, l (quest level),
-- m (min level), pg (all of these first), ps (one of these first), b (a breadcrumb to that quest), c (class mask), s (starter key into who = { name, zone, x, y }), x (quests that close
-- it), sk ({skill line, rank}), mn ({faction id, min reputation}) }; fac[id] = faction name.
-- Pure functions (no frames); every client call goes through Journal.QuestStatus. Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local QG = {}
ns.QuestGraph = QG

local function lc(s) return tostring(s or ""):lower() end
local function qg()
    local GD = ns.GD
    local ok, d = pcall(function() return GD and GD.Data and GD.Data() end)
    return ok and type(d) == "table" and type(d.qg) == "table" and d.qg or nil, ok and d or nil
end

-- a quest's name from the guild data (nil when unknown): quest ids are shown by name wherever the addon has the data
function QG.Name(id)
    local g = qg()
    local e = g and type(g.q) == "table" and g.q[tonumber(id) or -1]
    return e and e.n or nil
end
-- a quest's gate record (n, l, m, pg, ps, x = quests that close it, sk = {skill line, rank}, mn = {faction id, min rep}) or nil
function QG.Entry(id) local g = qg(); return g and type(g.q) == "table" and g.q[tonumber(id) or -1] or nil end
-- a faction id -> its name from the guild data (nil when unknown)
function QG.Faction(id) local g = qg(); return g and type(g.fac) == "table" and g.fac[tonumber(id) or -1] or nil end
-- the whole quest table (nil without the guild data): the pre-run checklist walks chains in it (Journal.Prerun)
function QG.Graph() local g = qg(); return g end
-- "Name" or "quest 123"
function QG.Label(id) return QG.Name(id) or ("quest " .. tostring(id)) end

-- an id ("4", 4) or a name: exact (any case) first, else the lowest id whose name contains it; nil when nothing matches
function QG.Find(q, query)
    if type(q) ~= "table" then return nil end
    local id = tonumber(query)
    if id then return q[id] and id or nil end
    local want = lc(query):gsub("^%s+", ""):gsub("%s+$", "")
    if want == "" then return nil end
    local part
    for k, e in pairs(q) do
        local n = lc(e.n)
        if n == want then return k end
        if n:find(want, 1, true) and (not part or k < part) then part = k end
    end
    return part
end

-- the prerequisite chain of quest `id`, prerequisites first (depth first, post order), each quest once.
-- status(id) -> "done" | "log" | "todo" (Journal.QuestStatus); level = the player's level.
-- step.state: "done" | "log" (in your quest log) | "available" (prerequisites done, your level is high enough) | "low" (prerequisites done,
-- min level above yours: never offered as available) | "locked" (prerequisites missing) | "unknown" (an id the data does not have).
-- ps (one of): breadcrumbs to this quest (b) are left out; a done one satisfies the group and only it is listed; else the first one in the data
-- (and passing the optional fits(entry)) is listed with the others as step.oneOf.
-- A loop in the data is cut at its back edge (chain.cycle = true). -> { target, steps, missing = not done, unknown, cycle }
function QG.Chain(q, id, status, level, fits)
    level = tonumber(level) or 1
    local memo, seen, onStack, steps = {}, {}, {}, {}
    local out = { target = id, steps = steps, missing = 0, unknown = 0 }
    local function st(x) local s = memo[x]; if not s then s = status(x) or "todo"; memo[x] = s end; return s end
    local function needs(e, self)
        local list, oneOf = {}, nil
        for _, p in ipairs(e.pg or {}) do list[#list + 1] = p end
        local ps = {} -- F410: a breadcrumb (b = the quest it points at) is never needed: you can pick the quest up directly
        for _, p in ipairs(e.ps or {}) do if not (q[p] and q[p].b == self) then ps[#ps + 1] = p end end
        if #ps > 0 then
            local pick
            for _, p in ipairs(ps) do if st(p) == "done" then pick = p; break end end
            if not pick then
                -- F410: list one you can take (in the Alliance graph, fits(entry) e.g. your class) before a Horde or other-class one
                local k = 1
                for i, p in ipairs(ps) do if q[p] and (not fits or fits(q[p])) then k = i; break end end
                pick = ps[k]
                oneOf = {}
                for i, p in ipairs(ps) do if i ~= k then oneOf[#oneOf + 1] = p end end
            end
            list[#list + 1] = pick
            return list, pick, oneOf
        end
        return list
    end
    local stateOf = {}
    -- iterative DFS (a 5000-quest chain would overflow the C stack recursively)
    local stack = { { id = id, i = 0 } }
    onStack[id] = true
    while #stack > 0 do
        local top = stack[#stack]
        local e = q[top.id]
        if not top.list then
            if e then top.list, top.pick, top.oneOf = needs(e, top.id) else top.list = {} end
        end
        top.i = top.i + 1
        local nx = top.list[top.i]
        if nx then
            if onStack[nx] then out.cycle = true
            elseif not seen[nx] then onStack[nx] = true; stack[#stack + 1] = { id = nx, i = 0, oneOfParent = top.pick == nx and top.oneOf or nil } end
        else
            stack[#stack] = nil
            onStack[top.id] = nil
            if not seen[top.id] then
                seen[top.id] = true
                local s
                if not e then s = "unknown"; out.unknown = out.unknown + 1
                else
                    local qs = st(top.id)
                    if qs == "done" or qs == "log" then s = qs
                    else
                        local ready = true
                        for _, p in ipairs(top.list) do if stateOf[p] ~= "done" and st(p) ~= "done" then ready = false; break end end
                        if not ready then s = "locked" elseif (tonumber(e.m) or 1) > level then s = "low" else s = "available" end
                    end
                end
                stateOf[top.id] = s
                if s ~= "done" then out.missing = out.missing + 1 end
                steps[#steps + 1] = { id = top.id, n = e and e.n or ("quest " .. top.id), l = e and e.l, m = e and e.m, s = e and e.s, state = s, oneOf = top.oneOfParent }
            end
        end
    end
    return out
end

local TAG = { done = "[done]", log = "[in log]", available = "[next]", low = "[later]", locked = "[locked]", unknown = "[?]" }
-- the /john quest answer: { text, pins } for the John window (plain text, ASCII only)
function QG.Answer(query, level)
    local g, d = qg()
    if not g or type(g.q) ~= "table" then
        return { text = "No quest data: install or update TorporSim_Guild from aggro.torpor.dk (guild members)." }
    end
    local id = QG.Find(g.q, query)
    if not id then return { text = string.format("No quest called \"%s\" in the guild data. Try its id: /john quest 123", tostring(query)) } end
    local J = ns.Journal
    local status = function(x) return J and J.QuestStatus and J.QuestStatus(x) or "todo" end
    local c = QG.Chain(g.q, id, status, level)
    local e, who = g.q[id], type(g.who) == "table" and g.who or {}
    local L, pins = {}, {}
    L[#L + 1] = string.format("%s (quest %d, level %s, from level %s)", e.n, id, tostring(e.l or "?"), tostring(e.m or "?"))
    L[#L + 1] = #c.steps <= 1 and "No prerequisites." or string.format("%d step(s), %d still to do:", #c.steps, c.missing)
    for _, s in ipairs(c.steps) do
        local line = TAG[s.state] .. " " .. s.n .. (s.l and (" (lvl " .. s.l .. ")") or "")
        if s.state == "low" then line = line .. string.format(" - from level %d", s.m) end
        local w = s.s and who[s.s]
        if w and s.state ~= "done" then
            line = line .. string.format(" - from %s, %s (%.1f, %.1f)", w[1], w[2], tonumber(w[3]) or 0, tonumber(w[4]) or 0)
            if tonumber(w[3]) and #pins < 10 then pins[#pins + 1] = { zone = w[2], x = tonumber(w[3]), y = tonumber(w[4]) } end
        end
        if s.oneOf and #s.oneOf > 0 then
            local alt = {}
            for _, o in ipairs(s.oneOf) do alt[#alt + 1] = g.q[o] and g.q[o].n or ("quest " .. o) end
            line = line .. " (or: " .. table.concat(alt, ", ") .. ")"
        end
        L[#L + 1] = line
    end
    local ok = c.unknown == 0 and not c.cycle
    L[#L + 1] = string.format("Source: %s data tables (GPL-3.0) in TorporSim_Guild %s; %s", tostring(g.credit or "QuestieDB"),
        tostring(d and d.meta and d.meta.build or ""), ok and "verified against the quest data, not checked in game"
            or "unconfirmed: " .. (c.cycle and "the data has a loop" or string.format("%d prerequisite(s) missing from the data", c.unknown)))
    return { text = table.concat(L, "\n"), pins = #pins > 0 and pins or nil, id = id, chain = c }
end

return QG
