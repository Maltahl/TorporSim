-- TorporSim: John's tool registry (F300). Every module registers its read queries and safe, non-protected actions here, each with
-- a typed args schema and a described result. John's answer (inbox, John.lua) may carry `tools = { { name =, args = { ... } } }`:
-- each call is checked against the schema and run, and the compact results ride on the next question's strip as `tr`.
-- Rules: protected actions (post, cancel, buy, cast, invite, delete, equip, ...) are never run by John: their tools are kind
-- "prepare" and only put a button in the John window that the player clicks (one hardware click each). Actions and prepared buttons
-- never run in combat; reads do. A per-tool allow-list (/john tools) turns tools off. Every call is logged locally (TorporSimDB).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local T = { reg = {}, prepared = {} }
ns.Tools = T
T.LOG_MAX, T.PREPARED_MAX, T.CALLS_MAX, T.RESULT_MAX = 50, 3, 5, 160

local KINDS = { read = true, action = true, prepare = true }
local TYPES = { string = true, number = true, id = true, boolean = true, enum = true }
-- ponytail: verb list by name; a module that hides a protected call under another verb is caught only in review
local PROTECTED = { post = true, cancel = true, buy = true, bid = true, cast = true, invite = true, delete = true, equip = true, use = true,
    sell = true, mail = true, send = true, trade = true, accept = true, decline = true, kick = true, leave = true, learn = true, train = true,
    craft = true, target = true, roll = true, loot = true, disenchant = true, destroy = true }

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.tools) ~= "table" then d.tools = {} end
    if type(d.tools.off) ~= "table" then d.tools.off = {} end
    if type(d.tools.log) ~= "table" then d.tools.log = {} end
    return d.tools
end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function now() return (_G.time or os.time)() end

-- true when the verb part of "module.verb_more" names a protected action
function T.ProtectedName(name)
    local verb = tostring(name):match("%.(.+)$") or ""
    for w in verb:gmatch("[^_]+") do if PROTECTED[w] then return true end end
    return false
end

-- def = { kind = "read" | "action" | "prepare", desc =, returns =, args = { key = { type =, req =, min =, max =, values = } }, run = fn(args) }
-- a prepare tool's run returns { label =, click = fn } (the button); -> true | nil, why
function T.Register(name, def)
    if type(name) ~= "string" or not name:match("^[a-z]+%.[a-z_]+$") then return nil, "bad name" end
    if T.reg[name] then return nil, "duplicate" end
    if type(def) ~= "table" or not KINDS[def.kind] then return nil, "bad kind" end
    if type(def.run) ~= "function" then return nil, "no run" end
    if def.kind ~= "prepare" and T.ProtectedName(name) then return nil, "protected: prepare only" end
    for k, a in pairs(def.args or {}) do
        if type(a) ~= "table" or not TYPES[a.type] or (a.type == "enum" and type(a.values) ~= "table") then return nil, "bad arg " .. tostring(k) end
    end
    def.name, def.args, def.returns = name, def.args or {}, def.returns or "true"
    T.reg[name] = def
    return true
end

local function check(spec, v)
    local t = spec.type
    if t == "string" then
        if type(v) ~= "string" then return "not a string" end
        if #v > (spec.max or 100) then return "too long" end
    elseif t == "number" or t == "id" then
        if type(v) ~= "number" or v ~= v then return t == "id" and "not an id" or "not a number" end
        if t == "id" and (v < 1 or v ~= math.floor(v)) then return "not an id" end
        if (spec.min and v < spec.min) or (spec.max and v > spec.max) then return "out of range" end
    elseif t == "boolean" then
        if type(v) ~= "boolean" then return "not a boolean" end
    elseif t == "enum" then
        for _, x in ipairs(spec.values) do if x == v then return nil end end
        return "not one of " .. table.concat(spec.values, ", ")
    end
end

-- -> a clean copy of args | nil, "key: why"
function T.Validate(name, args)
    local def = T.reg[name]
    if not def then return nil, "unknown tool" end
    if args == nil then args = {} end
    if type(args) ~= "table" then return nil, "args: not a table" end
    for k in pairs(args) do if not def.args[k] then return nil, tostring(k) .. ": unknown arg" end end
    local out, keys = {}, {}
    for k in pairs(def.args) do keys[#keys + 1] = k end
    table.sort(keys) -- the same args always give the same first error
    for _, k in ipairs(keys) do
        local spec, v = def.args[k], args[k]
        if v == nil then
            if spec.req then return nil, k .. ": required" end
        else
            local why = check(spec, v)
            if why then return nil, k .. ": " .. why end
            out[k] = v
        end
    end
    return out
end

function T.Allowed(name) return not db().off[name] end
function T.SetAllowed(name, on) db().off[name] = (not on) or nil end
function T.Log() return db().log end
function T.Prepared() return T.prepared end

local function log(name, ok, err)
    local l = db().log
    l[#l + 1] = { t = now(), name = tostring(name), ok = ok, err = err }
    while #l > T.LOG_MAX do table.remove(l, 1) end
end

-- -> { ok = true, r = result } | { ok = false, err = why }; every call is logged
function T.Call(name, args)
    local def, err, r = T.reg[name], nil, nil
    local clean
    if not def then err = "unknown tool"
    elseif not T.Allowed(name) then err = "turned off in settings"
    elseif def.kind ~= "read" and inCombat() then err = "in combat"
    else clean, err = T.Validate(name, args) end
    if clean then
        local ok, v = pcall(def.run, clean)
        if not ok then err = tostring(v)
        elseif def.kind == "prepare" then
            if type(v) ~= "table" or type(v.click) ~= "function" or type(v.label) ~= "string" then err = "prepare gave no button"
            else
                table.insert(T.prepared, { name = name, label = v.label, click = v.click })
                while #T.prepared > T.PREPARED_MAX do table.remove(T.prepared, 1) end
                r = { prepared = type(v.public) == "string" and v.public or v.label } -- public: what may reach the server (no alt names)
            end
        else r = v == nil and true or v end
    end
    log(name, err == nil, err)
    if err then return { ok = false, err = err } end
    return { ok = true, r = r }
end

-- the player's click on prepared button i (hardware event): runs it once, out of combat
function T.Click(i)
    local p = T.prepared[i]
    if not p or inCombat() then return false end
    table.remove(T.prepared, i)
    local ok, e = pcall(p.click)
    log(p.name .. " (click)", ok, not ok and tostring(e) or nil)
    if ns.John and ns.John.Refresh then pcall(ns.John.Refresh) end
    return ok
end

-- an answer's tool calls -> T.Results(): { { n = name, r = result | e = why } } for the next strip (at most CALLS_MAX, each small)
function T.RunAll(calls)
    local out = {}
    for _, c in ipairs(type(calls) == "table" and calls or {}) do
        if #out >= T.CALLS_MAX then break end
        if type(c) ~= "table" or type(c.name) ~= "string" then out[#out + 1] = { n = "?", e = "bad call" }
        else
            local res = T.Call(c.name, c.args)
            local e = { n = c.name:sub(1, 40) }
            if res.ok then
                local ok, j = pcall(ns.Json and ns.Json.encode or tostring, res.r)
                e.r = (ok and #tostring(j) <= T.RESULT_MAX) and res.r or "too big"
            else e.e = res.err:sub(1, 80) end
            out[#out + 1] = e
        end
    end
    T.results = out
    return out
end
function T.Results() return T.results end

-- the registry for John's training rows and the site: { { name, kind, desc, args, returns } } sorted by name
function T.List()
    local out = {}
    for _, d in pairs(T.reg) do out[#out + 1] = { name = d.name, kind = d.kind, desc = d.desc, args = d.args, returns = d.returns } end
    table.sort(out, function(a, b) return a.name < b.name end)
    return out
end

---------------------------------------------------------------- seed tools of the modules that predate the registry
-- New modules register their own tools in their own file (inventory rule "+ John tools").
local function need(m) local v = ns[m]; if not v then error(m .. " not loaded", 0) end return v end
local function cut(s, n) s = tostring(s or ""); return #s > n and s:sub(1, n) or s end
local R = T.Register
local function call_unit_level() local f = _G.UnitLevel; local ok, v = pcall(f or function() end, "player"); return ok and tonumber(v) or nil end

-- F134: deterministic math for John: the number comes from code, never from the model. A recursive-descent parser over
-- digits, + - * / and parentheses; commas only as thousands groups (no loadstring, no identifiers). Whole results print with %.0f (Forever: %d overflows).
function T.Calc(src)
    if type(src) ~= "string" or #src > 80 or not src:match("^[%d%s%+%-%*/%(%)%.,]+$") or src:find("**", 1, true) then return nil, "bad expression" end
    local pos, depth = 1, 0
    local function skip() pos = src:find("%S", pos) or #src + 1 end
    local expr
    local function atom()
        skip()
        local c = src:sub(pos, pos)
        if c == "(" then
            depth = depth + 1
            if depth > 10 then return nil end
            pos = pos + 1
            local v = expr()
            skip()
            if v == nil or src:sub(pos, pos) ~= ")" then return nil end
            pos = pos + 1
            depth = depth - 1
            return v
        end
        -- same number grammar as the site: 1,200 | 12 | 1.5 | .5 ; "1." and "1,5" are errors
        local ip = src:match("^[%d,]+", pos)
        if ip then
            if ip:find(",", 1, true) then
                local head, tail = ip:match("^(%d%d?%d?)(.*)$")
                if not head or tail == "" or tail:gsub(",%d%d%d", "") ~= "" then return nil end
            end
            pos = pos + #ip
        end
        local f = src:match("^%.%d+", pos)
        if f then pos = pos + #f end
        if not ip and not f then return nil end
        return tonumber((ip or "0"):gsub(",", "") .. (f or ""))
    end
    local function unary()
        skip()
        local c = src:sub(pos, pos)
        if c == "-" then pos = pos + 1; local v = unary(); return v and -v end
        if c == "+" then pos = pos + 1; return unary() end
        return atom()
    end
    local function term()
        local v = unary()
        while v do
            skip()
            local c = src:sub(pos, pos)
            if c ~= "*" and c ~= "/" then break end
            pos = pos + 1
            local r = unary()
            if r == nil or (c == "/" and r == 0) then return nil end
            v = c == "*" and v * r or v / r
        end
        return v
    end
    expr = function()
        local v = term()
        while v do
            skip()
            local c = src:sub(pos, pos)
            if c ~= "+" and c ~= "-" then break end
            pos = pos + 1
            local r = term()
            if r == nil then return nil end
            v = c == "+" and v + r or v - r
        end
        return v
    end
    local v = expr()
    skip()
    if v == nil or pos <= #src or v ~= v or math.abs(v) >= 1e15 then return nil, "bad expression" end
    if v == 0 then v = 0 end -- -0 -> 0
    return v
end
R("calc.eval", { kind = "read", desc = "Exact arithmetic (+ - * / and parentheses) for sums John must not guess; the addon prints numbers without thousands separators (the site shows 1,200)", args = { expr = { type = "string", req = true, max = 80 } },
    returns = "{ value, text } | { err }",
    run = function(a)
        local v, why = T.Calc(a.expr)
        if v == nil then return { err = why } end
        local text
        if v == math.floor(v) then text = string.format("%.0f", v)
        else
            text = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
            if tonumber(text) == 0 then -- tiny non-zero: keep ~6 significant digits, never "0"
                text = string.format("%.6g", v)
                if text:find("e", 1, true) then text = string.format("%.14f", v):gsub("0+$", "") end
            end
        end
        return { value = v, text = text }
    end })
-- F139: John reads the smart macro ladder (Macros.lua + MacroData.lua) for this character's level; nothing is written to the macro book
R("macro.ladder", { kind = "read", desc = "The smart macro text TorporSim would make for a consumable kind at the player's level (read only; item ids from client data)",
    args = { kind = { type = "enum", req = true, values = { "heal", "mana", "bandage", "food", "drink" } } }, returns = "{ body, ids }",
    run = function(a)
        local body, ids = need("Macros").Body(a.kind, nil, true)
        return { body = body, ids = ids }
    end })
R("tools.list", { kind = "read", desc = "How many tools there are and which ones the player turned off", returns = "{ n, off = { name } }",
    run = function()
        local off = {}
        for k in pairs(db().off) do off[#off + 1] = k end
        table.sort(off)
        local n = 0
        for _ in pairs(T.reg) do n = n + 1 end
        return { n = n, off = off }
    end })
R("addons.usage", { kind = "read", desc = "Memory (and CPU when the player's profiling is already on) of TorporSim and the biggest other loaded addons, folder names only",
    returns = "{ lines = { text } }", run = function() return { lines = need("Diagnostics").AddonLines({ top = 3 }) } end })
-- F245 (BiS.lua): where to run next for the most gain
R("bis.run_next", { kind = "read", desc = "Up to 3 places (dungeon, vendor, quest, craft) ranked by the summed gain of the BiS picks you lack",
    returns = "{ places = { { n = place, k = dungeon | vendor | quest | craft, g = summed gain points, c = picks } } }",
    run = function()
        local out = {}
        for i, p in ipairs(need("BiS").RunNext(3)) do out[i] = { n = cut(p.name, 10), k = p.kind, g = math.floor(p.gain + 0.5), c = p.n } end
        return { places = out }
    end })
-- F412 (LFGBadges.lua): chips of a dungeon, Raid-Helper events as cards, one click to the site event
R("lfg.badges", { kind = "read", desc = "Group finder chips for a dungeon: quest you hold, BiS drops, route length", args = { dungeon = { type = "string", req = true, max = 60 } },
    returns = "{ chips = { text } }",
    run = function(a)
        local out = {}
        for i, c in ipairs(need("LFGBadges").Chips(a.dungeon)) do out[i] = cut(c.text, 40) end
        return { chips = out }
    end })
R("lfg.events", { kind = "read", desc = "Upcoming Raid-Helper guild events (from the site pack) with how many signed up", returns = "{ events = { { t, at, n } } }",
    run = function()
        local out = {}
        for i, e in ipairs(need("LFGBadges").EventCards()) do out[i] = { t = cut(e.title, 24), at = e.start, n = e.signed } end
        return { events = out }
    end })
R("lfg.signup_event", { kind = "prepare", desc = "Put a Sign up button for upcoming event number n in the John window (shows the site event link)",
    args = { n = { type = "number", req = true, min = 1, max = 5 } },
    run = function(a)
        local LB = need("LFGBadges")
        local card = LB.EventCards()[math.floor(a.n)]
        if not card then error("no such event") end
        return { label = "Sign up: " .. cut(card.title, 24), click = function() LB.SignUp(card) end }
    end })
R("ui.open", { kind = "action", desc = "Open the TorporSim window on a tab", args = { tab = { type = "string", req = true, max = 24 } },
    run = function(a) need("UI").Open(a.tab); return true end })
R("patch.changes", { kind = "read", desc = "Vendor prices and trainer costs, levels or spells that differ from what this account saw before (patch changes), newest first",
    returns = "{ n, rows = { { kind, id, name, old, new } x8 } }",
    run = function()
        local l = need("Log").PatchChanges()
        local rows = {}
        for i = #l, math.max(1, #l - 7), -1 do local c = l[i]; rows[#rows + 1] = { kind = c.kind, id = c.id, name = c.name and cut(c.name, 30) or nil, old = c.old, new = c.new } end
        return { n = #l, rows = rows }
    end })
R("patch.clear", { kind = "action", desc = "Forget the logged patch changes (after the player has read them)", run = function() need("Log").ClearPatch(); return true end })
-- F231 (Rep.lua): what the game showed at vendors, trainers and quest frames
R("rep.sold_where", { kind = "read", desc = "Vendors seen selling a gear item (name, zone, spot, price in copper)", args = { item = { type = "id", req = true } },
    returns = "{ n, vendors = { { npcId, name, zone, x, y, price, need } } } (at most 5)",
    run = function(a)
        local l = need("Rep").SoldWhere(a.item)
        local out = {}
        for i = 1, math.min(#l, 5) do local v = l[i]; out[i] = { npcId = v.npcId, name = cut(v.name, 30), zone = cut(v.zone, 30), x = v.x, y = v.y, price = v.price, need = v.need } end
        return { n = #l, vendors = out }
    end })
R("rep.learned", { kind = "read", desc = "How many vendors, gear items, trainers and quests the addon has learned from the game", returns = "{ vendors, items, trainers, quests }",
    run = function() return need("Rep").LearnedSummary() end })
-- F146 (Journey.lua): owner-only personal records and scrapbook; read-only, nothing leaves the machine
R("journey.records", { kind = "read", desc = "The player's own personal records (fastest level, biggest AH sale, boss kills, deaths)", returns = "{ lines = { text } }",
    run = function() local L = need("Journey").RecordLines(); for i = 1, #L do L[i] = cut(L[i], 100) end return { lines = L } end })
R("journey.scrapbook", { kind = "read", desc = "The newest milestones in the player's scrapbook", returns = "{ n, last = { text } }",
    run = function()
        local sb, last = need("Journey").Scrapbook(), {}
        for i = math.max(1, #sb - 4), #sb do last[#last + 1] = cut(sb[i].tx or sb[i].k, 80) end
        return { n = #sb, last = last }
    end })
R("guide.list", { kind = "read", desc = "The active guide and the last guides (titles)", returns = "{ active, history = { title } }",
    run = function()
        local G, h = need("Guide"), {}
        for i, g in ipairs(G.History()) do if i <= 5 then h[i] = cut(g.title, 40) end end
        local a = G.Active()
        return { active = a and cut(a.title, 40) or nil, history = h }
    end })
R("guide.step", { kind = "read", desc = "The active guide's current step", returns = "{ i, n, text } | false",
    run = function()
        local G = need("Guide")
        local a, st = G.Active(), G.Step()
        if not (a and st) then return false end
        return { i = a.i, n = #a.steps, text = cut(st.text, 80) }
    end })
R("guide.resume", { kind = "action", desc = "Resume guide number index of guide.list's history", args = { index = { type = "id", req = true, max = 10 } },
    returns = "true | false", run = function(a) return need("Guide").Resume(a.index) and true or false end })
-- F143 (Guide.lua): the quest tour optimizer over the running guide's remaining pickups and hand-ins
local function tourNow()
    local G = need("Guide")
    local env = G.Env({})
    return G, G.Tour(G.TourStops(), { map = env.map, x = env.x, y = env.y })
end
R("guide.tour", { kind = "read", desc = "The shortest order for the pickups and hand-ins left in the running guide (first 8 stops)",
    returns = "{ n, length, listed, stops = { kind, quest, text } }",
    run = function()
        local _, t = tourNow()
        local s = {}
        for i, x in ipairs(t.order) do if i <= 8 then s[i] = { kind = x.kind, quest = x.quest, text = cut(x.text, 60) } end end
        return { n = #t.order, length = math.floor(t.length + 0.5), listed = math.floor(t.listed + 0.5), stops = s }
    end })
R("guide.tour_start", { kind = "action", desc = "Run that tour as the guide (accept and hand-in steps in the shortest order)", returns = "true | false",
    run = function()
        local G, t = tourNow()
        return G.TourStart(t) and true or false
    end })
R("guide.open", { kind = "action", desc = "Show the guide window", run = function() need("Guide").Open(); return true end })
R("guide.next", { kind = "action", desc = "Move the active guide to its next step", returns = "true | false", run = function() return need("Guide").Next() and true or false end })
R("guide.back", { kind = "action", desc = "Move the active guide back one step", returns = "true | false", run = function() return need("Guide").Back() and true or false end })
R("guide.clear", { kind = "action", desc = "End the active guide (it stays in the history)", run = function() need("Guide").Clear(); return true end })
-- F293 (Guide.lua): the Torpor levelling guides from the guild data
R("guide.torpor_list", { kind = "read", desc = "The Torpor levelling guides in the guild data and the route part running now",
    returns = "{ guides = { adventure | speedrun | hardcore }, running = part id | nil, step, steps }",
    run = function()
        local G = need("Guide")
        local tg, a, gs = G.TorporData(), G.Active(), {}
        for _, k in ipairs(G.TORPOR) do if tg and type(tg.names) == "table" and tg.names[k] then gs[#gs + 1] = k end end
        local t = a and a.torpor
        return { guides = gs, running = t and t.id or nil, step = t and a.i or nil, steps = t and #a.steps or nil }
    end })
R("guide.torpor_start", { kind = "action", desc = "Start a Torpor levelling guide at the part for the player's race and level: step list, map markers and the arrow",
    args = { guide = { type = "enum", values = { "adventure", "speedrun", "hardcore" } } }, returns = "{ title, steps } | { err }",
    run = function(a)
        local G = need("Guide")
        local ok, msg = G.TorporStart(a.guide)
        if not ok then return { err = cut(msg, 80) } end
        local g = G.Active()
        return { title = cut(g.title, 60), steps = #g.steps }
    end })
-- F294: back after a break, the Torpor guide again from the live quest log and the completed quests
R("guide.torpor_rejoin", { kind = "action", desc = "Pick the Torpor levelling guide up from the player's live quest log and completed quests (the running guide, else the given one, else Adventure)",
    args = { guide = { type = "enum", values = { "adventure", "speedrun", "hardcore" } } }, returns = "{ title, part, step, steps, from = log | level } | { err }",
    run = function(a)
        local G = need("Guide")
        local ok, msg = G.TorporRejoin(a.guide)
        if not ok then return { err = cut(msg, 80) } end
        local g = G.Active()
        return { title = cut(g.title, 60), part = g.torpor and g.torpor.id, step = g.i, steps = #g.steps, from = G.lastFrom }
    end })
-- 4.20.1 ItemScan.lua: the "Scan server" state (starting one is the player's click: about 50 min of requests)
R("items.scan_status", { kind = "read", desc = "The server item scan: running or not, items found, percent, the last finished scan's size and changes", args = {},
    returns = "{ running, paused, found, pct, last = { n, at } | nil }",
    run = function()
        local d = need("ItemScan").DB()
        local r = d.run
        return { running = r ~= nil, paused = r and r.paused or false, found = r and r.found or 0, pct = r and math.min(100, math.floor((r.done or 0) * 100 / math.max(1, r.total or 0))) or nil, -- the bar's percent
            last = d.at and { n = d.n, at = d.at } or nil }
    end })
R("market.price", { kind = "read", desc = "Market value of an item (copper) from the scans and the site", args = { item = { type = "id", req = true } },
    returns = "{ item, name, price | nil }",
    run = function(a) local M = need("Market"); return { item = a.item, name = cut(M.NameOf(a.item), 40), price = M.Price(a.item) } end })
-- F390 (PriceHistory.lua, PriceRule.lua): random-suffix items are priced per "id:suffix"
R("price.suffixes", { kind = "read", desc = "The random-suffix variants of an item with a price of their own (lowest buyout, listed, your My price)",
    args = { item = { type = "id", req = true } }, returns = "{ { suffix, min, qty, my | nil } }",
    run = function(a)
        local PH, R2, out = need("PriceHistory"), need("PriceRule"), {}
        for i, v in ipairs(PH.Suffixes(a.item)) do if i <= 8 then out[i] = { suffix = v.suffix, min = v.min, qty = v.qty, my = R2.My(v.key) } end end
        return out
    end })
R("price.set_my", { kind = "action", desc = "Set (or with copper 0 clear) your own price for an item, or for one random suffix of it, in copper",
    args = { item = { type = "id", req = true }, suffix = { type = "number", min = -99999, max = 99999 }, copper = { type = "number", req = true, min = 0, max = 100000000 } },
    returns = "true", run = function(a)
        local PH, R2 = need("PriceHistory"), need("PriceRule")
        R2.SetMy(PH.Key(a.item, a.suffix), a.copper)
        return true
    end })
R("craft.queue_add", { kind = "action", desc = "Add n crafts of a recipe (spell id) to the craft queue; the player still clicks Craft",
    args = { spell = { type = "id", req = true }, n = { type = "number", min = 1, max = 200 } }, returns = "{ added }",
    run = function(a) local Q = need("Queue"); return { added = Q.Add(a.spell, math.floor(a.n or 1), Q.WindowEnv()) } end })
-- F152 (Crafts.lua): total reagents for a stack of n crafts (enchants), with what the bags lack and what buying it costs
R("crafts.stack", { kind = "read", desc = "Total reagents for n crafts of a recipe (spell id): each reagent's item and amount, how much is still to get, and the price of buying that",
    args = { spell = { type = "id", req = true }, n = { type = "number", min = 1, max = 999 } }, returns = "{ crafts, mats = { { i = item, n = total, g = to get } } (4 first), short, buy | nil } | false",
    run = function(a)
        local C = need("Crafts")
        local data = C.Data()
        local rec, prof = C.StackFind(data, a.spell)
        if not rec then return false end
        local ranks = C.MyRanks()
        local s = C.Stack(rec, prof, a.n or 1, C.Env(data, ranks), ranks)
        if not s then return false end
        local mats = {}
        for i, m in ipairs(s.mats) do if i <= 4 then mats[i] = { i = m.id, n = m.need, g = m.toget } end end
        return { crafts = s.crafts, mats = mats, short = s.missing, buy = (not s.partial) and s.buy or nil }
    end })
-- F391 (Disenchant.lua): my own disenchant outcomes and the profit on items bought to disenchant
R("disenchant.outcomes", { kind = "read", desc = "My own disenchant results per quality, item-level band and armor (a) / weapon (w): how many, and whether the average has replaced the table (10 results)",
    returns = "{ bands = { { key, n, salvN, observed } }, priceBy = plain | salv }",
    run = function()
        local D, out = need("Disenchant"), {}
        for i, b in ipairs(D.Outcomes()) do if i <= 20 then out[i] = b end end
        return { bands = out, priceBy = D.PriceBy() }
    end })
R("disenchant.profit", { kind = "read", desc = "Profit on items bought to disenchant: today, 7 days, 30 days, all (copper, at current prices)",
    returns = "{ today|d7|d30|all = { bought, broken, paid, value, profit } }",
    run = function()
        local D, M = need("Disenchant"), ns.Market
        return D.Pnl(nil, M and M.Price and function(id) return M.Price(id) end or nil)
    end })
R("disenchant.salvager", { kind = "action", desc = "Say whether the Arcane Salvager buff is up for disenchant results (auto = look for the buff)",
    args = { mode = { type = "enum", values = { "on", "off", "auto" }, req = true } },
    run = function(a) need("Disenchant").SetSalvager(a.mode); return true end })
R("disenchant.price_by", { kind = "action", desc = "Value disenchants by my plain results or by my Salvager results",
    args = { by = { type = "enum", values = { "plain", "salv" }, req = true } },
    run = function(a) need("Disenchant").SetPriceBy(a.by); return true end })
-- F380 (Queue.lua): restock from the groups' craft operations, and the queue's profit after the cut and the deposit
local function restockOut(r)
    local lines, skipped = {}, {}
    for i, l in ipairs(r.lines) do if i <= 5 then lines[i] = { item = l.itemId, name = cut(l.name, 30), qty = l.qty, why = cut(l.why, 60) } end end
    for i, s in ipairs(r.skipped) do if i <= 5 then skipped[i] = { item = s.id, why = cut(s.why, 50) } end end
    return { lines = lines, skipped = skipped, more = math.max(0, #r.lines - 5), net = r.net, added = r.added }
end
local GROUP = { type = "string", max = 120 }
R("craft.restock_preview", { kind = "read", desc = "What 'Queue restock' would queue for a group (path; none = every group): qty and why, skipped items and why, total profit after cut and deposit",
    args = { path = GROUP }, returns = "{ lines = { { item, name, qty, why } }, skipped = { { item, why } }, more, net }",
    run = function(a) return restockOut(need("Queue").RestockPreview(a.path)) end })
R("craft.queue_restock", { kind = "action", desc = "Queue restock: fill the craft queue from a group's craft operations (replaces its old restock lines; mats go to Shopping); the player still clicks Craft",
    args = { path = GROUP }, returns = "{ added, lines, skipped, net }",
    run = function(a) return restockOut(need("Queue").QueueRestock(a.path)) end })
R("craft.queue_profit", { kind = "read", desc = "The craft queue's profit per line and in total, after the 5% cut and the deposit (copper)",
    returns = "{ lines = { { name, qty, net | nil } }, net, unpriced }",
    run = function()
        local Q = need("Queue")
        local rows, tot = Q.Profit(Q.Items(), Q.LiveEnv(), Q.SellText)
        local out = {}
        for i, r in ipairs(rows) do if i <= 8 then out[i] = { name = cut(r.line.name, 30), qty = r.line.qty, net = r.net } end end
        return { lines = out, net = tot.net, unpriced = tot.unpriced }
    end })
-- F393 (Disenchant.lua + Butler.lua): the one disenchanter per account, greens for Enchanting skill points, the disenchant bucket.
-- The cast itself is protected: disenchant.prepare_next only shows the next stack on the Disenchant page (the page's button casts, one click each).
R("disenchant.route", { kind = "read", desc = "Disenchanter routing: whether a disenchanter is chosen, whether this character is it, whether it can cast Disenchant, whether greens for Enchanting skill points are on, and how many stacks wait in the disenchant bucket (never the character's name)",
    returns = "{ set, me, knows, skill, bucket }",
    run = function()
        local D, B = need("Disenchant"), ns.Butler
        local r = D.Route()
        return { set = r.set, me = r.me, knows = r.knows, skill = D.SkillOn(), bucket = B and B.DisenchantBucket and #B.DisenchantBucket() or 0 }
    end })
R("disenchant.set_disenchanter", { kind = "action", desc = "Choose the account's one disenchanter (Name or Name-Realm; empty clears). Greens and blues that pay more broken are then mailed to it, or put in the bucket on it",
    args = { name = { type = "string", req = true, max = 60 } }, returns = "{ set }",
    run = function(a)
        local D = need("Disenchant")
        if not D.SetDisenchanter(a.name) then error("not a character name", 0) end
        return { set = D.Disenchanter() ~= nil }
    end })
R("disenchant.set_skill", { kind = "action", desc = "Greens for an Enchanting skill point: break them while selling would pay at most twice what breaking does (on or off)",
    args = { on = { type = "boolean", req = true } }, returns = "{ on }",
    run = function(a) local D = need("Disenchant"); D.SetSkill(a.on); return { on = D.SkillOn() } end })
R("disenchant.prepare_next", { kind = "prepare", desc = "A button that shows the next stack of the disenchant bucket on the Disenchant page; the page's own button casts Disenchant, one click each",
    run = function()
        local B = ns.Butler
        local bucket = B and B.DisenchantBucket and B.DisenchantBucket() or {}
        if #bucket == 0 then error("nothing in the disenchant bucket", 0) end
        return { label = string.format((ns.L and ns.L["Disenchant next (%d)"]) or "Disenchant next (%d)", #bucket), click = function() B.PrepareDisenchant() end }
    end })
R("way.set", { kind = "action", desc = "Put a map pin and the arrow on a place",
    args = { zone = { type = "string", req = true, max = 60 }, x = { type = "number", req = true, min = 0, max = 100 },
        y = { type = "number", req = true, min = 0, max = 100 }, label = { type = "string", max = 60 } }, returns = "{ placed }",
    run = function(a) return { placed = need("Marks").Set({ { zone = a.zone, x = a.x, y = a.y, label = a.label or "" } }, false) or 0 } end })
-- F167 (Leyline.lua): Skyborne ley line / convergence spots
R("leyline.spots", { kind = "read", desc = "Skyborne ley line and convergence spots known on a map (shipped + this account's finds)", returns = "{ n, spots = { x, y, kind } }",
    args = { map = { type = "number", req = true, min = 1, max = 99999 } },
    run = function(a) local pts = need("Leyline").Points(a.map); local out = {}; for i = 1, math.min(#pts, 8) do out[i] = { x = math.floor(pts[i].x + 0.5), y = math.floor(pts[i].y + 0.5), kind = pts[i].kind } end return { n = #pts, spots = out } end })
R("leyline.show", { kind = "action", desc = "Pin the known ley line and convergence spots of a map on the world map", args = { map = { type = "number", req = true, min = 1, max = 99999 } },
    run = function(a) return { pinned = need("Leyline").Show(a.map) } end })
R("way.clear", { kind = "action", desc = "Clear John's map marks", run = function() need("Marks").Clear(true); return true end })
-- F161 (Where.lua): zone exploration guide
R("where.explore", { kind = "read", desc = "How much of a zone you have explored and the 3 nearest unexplored areas (default: the zone you are in)",
    args = { zone = { type = "string", max = 60 } }, returns = "{ zone, done, total, pct, next = { { n, x, y } } } | { zone, why }",
    run = function(a)
        local r = need("Where").ExploreZone(a.zone, 3)
        local nx = {}
        for i, p in ipairs(r.next or {}) do nx[i] = { n = cut(p.n, 40), x = p.x, y = p.y } end
        r.next = r.next and nx
        return r
    end })
R("where.explore_pin", { kind = "action", desc = "Put the arrow on the nearest unexplored area of a zone (default: the zone you are in)",
    args = { zone = { type = "string", max = 60 } }, returns = "{ placed = area name | false, why }",
    run = function(a)
        local r = need("Where").ExploreZone(a.zone, 1)
        local p = r.next and r.next[1]
        if not p then return { placed = false, why = r.why or "everything explored" } end
        need("Marks").Set({ { zone = r.zone, x = p.x, y = p.y, label = p.n } }, false)
        return { placed = p.n }
    end })
-- F255 (Marks.lua): quest area colour and the movable/sizable world map
R("map.state", { kind = "read", desc = "World map: quest area tint colour, map size in percent, whether the map can be moved and sized",
    returns = "{ tint | nil, percent, sizable }",
    run = function()
        local c = need("Marks").MapCfg()
        return { tint = c.questTint, percent = math.floor((c.mapScale or 1) * 100 + 0.5), sizable = c.sizable == true }
    end })
R("map.tint", { kind = "action", desc = "Colour the quest objective areas on the world map (off = the game's own look)",
    args = { colour = { type = "enum", req = true, values = { "off", "gold", "green", "blue", "red", "purple" } } },
    run = function(a) return need("Marks").SetTint(a.colour) == true end })
R("map.size", { kind = "action", desc = "Make the world map movable and set its size in percent (60-150, 5% steps)",
    args = { percent = { type = "number", req = true, min = 60, max = 150 } }, returns = "{ percent }",
    run = function(a) local M = need("Marks"); M.SetSizable(true); M.SetMapScale(a.percent / 100); return { percent = math.floor(M.SnapScale(a.percent / 100) * 100 + 0.5) } end })
R("map.reset", { kind = "action", desc = "Put the world map back at the game's size and place", run = function() need("Marks").ResetMap(); return true end })
-- F250 (Journal.lua): quests that reward a missing BiS pick
R("quests.bis_rewards", { kind = "read", desc = "Quests (not yet done) that reward a BiS pick you still miss, biggest upgrade first (top 8)",
    returns = "{ { quest, dungeon, text = \"+6% Head\" | \"BiS pick\" } }",
    run = function()
        local out = {}
        for i, r in ipairs(need("Journal").BisQuests()) do if i <= 8 then out[i] = { quest = cut(r.q, 40), dungeon = cut(r.inst, 30), text = r.text } end end
        return out
    end })

-- F235 (QuestPins.lua): quest giver / objective pins, tooltip lines, nameplate marks, party objective sharing. Hidden quests are
-- per character and owner only (only a count is read); party data never leaves the session; the party switch never grants consent.
R("qpins.state", { kind = "read", desc = "Quest pin switches (givers, objectives, minimap, tooltips, nameplates, party, only_chains, pvp, dungeonTint), how many quests are hidden and whether party sharing is consented",
    returns = "{ switches..., hidden, partyConsent }",
    run = function()
        local QP = need("QuestPins")
        local c, out, n = QP.Cfg(), {}, 0
        for _, k in ipairs(QP.SWITCHES) do out[k] = c[k] == true end
        for _ in pairs(QP.Hidden()) do n = n + 1 end
        out.hidden, out.partyConsent = n, ns.Consent and ns.Consent.Get("qparty") == true or false
        return out
    end })
R("qpins.set", { kind = "action", desc = "Turn one quest pin switch on or off (party sharing also needs the player's own Yes in Settings > Privacy)",
    args = { key = { type = "enum", req = true, values = { "givers", "objectives", "minimap", "tooltips", "nameplates", "party", "only_chains", "pvp", "dungeonTint" } },
        on = { type = "boolean", req = true } }, returns = "true",
    run = function(a) local ok, why = need("QuestPins").Set(a.key, a.on); if not ok then error(why, 0) end; return true end })
R("qpins.hide", { kind = "action", desc = "Hide a quest from the quest pins (this character only)", args = { quest = { type = "id", req = true } },
    run = function(a) return need("QuestPins").Hide(a.quest) == true end })
R("qpins.unhide_all", { kind = "action", desc = "Show every hidden quest on the pins again", returns = "{ shown }",
    run = function() return { shown = need("QuestPins").UnhideAll() } end })
R("qpins.spots", { kind = "read", desc = "Where the open objectives of a logged quest are (map id, x, y in map percent), at most 6 spots; a finished quest gives its hand-in",
    args = { quest = { type = "id", req = true } }, returns = "{ { map, x, y, hand } }",
    run = function(a)
        local QP, out = need("QuestPins"), {}
        local log = QP.ReadLog()
        for _, p in ipairs(QP.ObjectivePins({ [a.quest] = log[a.quest] }, nil, {})) do
            if #out < 6 then out[#out + 1] = { map = p.map, x = math.floor(p.x * 10 + 0.5) / 10, y = math.floor(p.y * 10 + 0.5) / 10, hand = p.kind == "handin" or nil } end
        end
        return out
    end })

R("gear.plan", { kind = "read", desc = "The gear planner's planned items by inventory slot", returns = "{ { s = slot, i = item } }",
    run = function()
        local out = {}
        local LV = ns.Level
        local function read() for inv, id in pairs(need("Planner").Plan()) do out[#out + 1] = { s = inv, i = id } end end
        if LV and LV.PlanTarget() then LV.Real(read) else read() end -- your plan, never the alt's being planned
        table.sort(out, function(x, y) return x.s < y.s end)
        return out
    end })
R("gear.sets", { kind = "read", desc = "The saved gear sets (names, in order)", returns = "{ name }",
    run = function() local out = {}; for i, s in ipairs(need("GearSets").All()) do if i <= 8 then out[i] = cut(s.name, 30) end end; return out end })
R("gear.load_set", { kind = "action", desc = "Put saved gear set number index on the planner (nothing is equipped)",
    args = { index = { type = "id", req = true, max = 50 } }, returns = "true | false",
    run = function(a) local GS = need("GearSets"); local s = GS.All()[a.index]; if not s then return false end; local LV = ns.Level; if LV and LV.PlanTarget and LV.PlanTarget() then return false end; GS.Load(s); return true end })
R("export.sim_info", { kind = "read", desc = "What the sim export would hold: class, level, worn items, active consumables, whether talents read (the text itself stays in the window)",
    returns = "{ class, level, gear, consumables, talents }", run = function() return need("Export").SimInfo() end })
R("export.sim_open", { kind = "action", desc = "Open Import/Export with the sim text string (gear, talents, consumables) and the wowsim.torpor.dk link, ready to copy",
    returns = "true | false (stats hidden in combat)", run = function() return need("UI").ShowSim() and true or false end })

R("gear.mana_weights", { kind = "read", desc = "Healer mana pricing: mp5 worth of one Spirit and one Intellect point and your casting regen in mp5 (own character, last good out-of-combat read)",
    returns = "{ spi, int, pool, on } | false",
    run = function()
        local LV = need("Level")
        local m = LV.ManaPrice()
        if not m then return false end
        local function r(x) return math.floor(x * 1000 + 0.5) / 1000 end
        local o = _G.TorporSimDB and _G.TorporSimDB.settings
        return { spi = r(m.spi), int = r(m.int), pool = r(m.pool), on = type(o) == "table" and o.healerRegen == true }
    end })
R("runs.best", { kind = "read", desc = "The player's own fastest full clear per dungeon (Hall of fame qualifying runs: not partial, every boss down)", args = { n = { type = "number", min = 1, max = 5 } },
    returns = "{ { inst, title, dur (s), tier } }",
    run = function(a)
        local out = {}
        for _, r in ipairs(need("RunCard").Best(math.floor(a.n or 3))) do out[#out + 1] = { inst = r.inst, title = cut(r.title, 40), dur = r.dur, tier = r.tier } end
        return out
    end })
-- F097: the week of the Hall of fame races, own runs only. Counts, never names (the Hall of fame page does the ranking, from the server)
R("runs.week", { kind = "read", desc = "How many dungeon runs, flawless runs and minutes the player has this week (Monday to Monday, UTC)", args = { now = { type = "number", min = 0 } },
    returns = "{ runs, flawless, minutes }",
    run = function(a) return need("RunCard").Week(a.now) end })
-- F248 (Enchants.lua): best and planned enchant per worn slot. John results ride to the server, and planned enchants are owner-only:
-- enchant.plan and enchant.queue_best answer true/false only, never an id or spell. enchant.best is the generic best from game data and
-- the player's weights. enchant.queue_best only fills the craft queue (data); the player still crafts with a click.
R("enchant.best", { kind = "read", desc = "The best enchant for your weights and level per worn slot that has a better one (first 6), or for one slot",
    args = { slot = { type = "id", max = 19 } }, returns = "{ { s = inventory slot, i = enchant id, sp = recipe spell, v = value gain } }",
    run = function(a)
        local E, out = need("Enchants"), {}
        local env = E.Env()
        for _, inv in ipairs(a.slot and { a.slot } or E.ORDER) do
            local b = E.Enchantable(inv) and E.Better(inv, env)
            if b and #out < 6 then out[#out + 1] = { s = inv, i = b.id, sp = b.spell, v = tonumber(string.format("%.1f", b.value - E.WornValue(inv, env))) } end
        end
        return out
    end })
R("enchant.plan", { kind = "action", desc = "Plan an enchant for a worn slot (enchant id; leave it out for the best one, 0 to clear); nothing is cast",
    args = { slot = { type = "id", req = true, max = 19 }, enchant = { type = "number", min = 0, max = 99999 } }, returns = "true | false",
    run = function(a)
        local E = need("Enchants")
        local id = a.enchant
        if id == 0 then E.SetPlanned(a.slot, nil); return true end
        if id == nil then local b = E.Better(a.slot, E.Env()); id = b and b.id end
        if id == nil then return false end -- nothing better: an existing plan stays
        return E.SetPlanned(a.slot, math.floor(id)) ~= nil
    end })
R("enchant.queue_best", { kind = "action", desc = "Add the planned (else best) enchant of a worn slot to the craft queue; the player still crafts it",
    args = { slot = { type = "id", req = true, max = 19 } }, returns = "true | false",
    run = function(a)
        local r = need("Enchants").Queue(a.slot)
        return r ~= nil and r.added > 0
    end })
-- 4.21 P5.10 Enchant Stack: the planned-enchants stack over the worn ones (Enchants.lua E.StackRows).
R("enchant.stack", { kind = "read", desc = "The planned-enchants stack: one row per decided slot, worn or planned",
    args = {}, returns = "{ pending, { { inv, slot, wornId, plannedId, plannedName, status } } }",
    run = function()
        local E = need("Enchants")
        local rows = E.StackRows()
        return { pending = rows[1] and rows[1].k == "step" or false, rows = rows }
    end })
R("runs.list", { kind = "read", desc = "The player's newest dungeon runs", args = { n = { type = "number", min = 1, max = 5 } },
    returns = "{ { inst, dur (s), when } }",
    run = function(a)
        local out = {}
        for _, x in ipairs(need("History").Runs()) do
            if #out >= math.floor(a.n or 3) then break end
            local r = x.r or {}
            out[#out + 1] = { inst = r.inst, dur = r.dur, when = r.when }
        end
        return out
    end })
-- F102: raid runs and their podiums (RunCard.lua). Names only for guildmates, everyone else "Non-guild <Class>" (RunCard.PodiumRows)
R("runs.raids", { kind = "read", desc = "The player's newest raid runs (size, bosses, wipes, time)", args = { n = { type = "number", min = 1, max = 5 } },
    returns = "{ { title, size, bosses, wipes, dur (s), when, guild } }",
    run = function(a)
        local out = {}
        for _, r in ipairs(need("RunCard").RaidRuns(math.floor(a.n or 3))) do
            out[#out + 1] = { title = cut(r.title, 30), size = r.size, bosses = r.bosses, wipes = r.wipes or 0, dur = r.dur, when = r.when, guild = r.guild or false }
        end
        return out
    end })
R("runs.podium", { kind = "read", desc = "Top 3 damage / healing of the newest raid run (or dungeon run when no raid), outsiders as Non-guild <Class>",
    returns = "{ title, lines = { text } }",
    run = function()
        local RC = need("RunCard")
        local r = RC.RaidRuns(1)[1]
        if not r then for _, x in ipairs(need("History").Runs()) do if x.r and x.r.podium then r = x.r; break end end end
        if not r then return { lines = {} } end
        local lines = RC.PodiumLines(r)
        for i, l in ipairs(lines) do lines[i] = cut(l, 100) end
        return { title = cut(r.title, 30), lines = lines }
    end })
R("runs.open_raids", { kind = "action", desc = "Open Dungeons & Raids on the raid runs", run = function() need("RunCard").Open("raids"); return true end })
-- F063: the party inspect cards (Raid.lua); names only for guildmates, the rest as "Non-guild <Class>"
R("raid.scores", { kind = "read", desc = "Inspected group members' gear score, % of the best for their level and missing enchants, lowest first",
    args = { n = { type = "number", min = 1, max = 3 } }, returns = "{ { w = who, s = score, p = pct, e = missing enchants } }",
    run = function(a)
        local Rd, C, l = need("Raid"), ns.Comm, {}
        for _, c in ipairs(Rd.Cards()) do
            local share = c.score and Rd.Grade(c.score, c.level)
            if share then
                local cls = tostring(c.class or "?"):lower():gsub("^%l", string.upper)
                local who = (C and C.InGuild and C.InGuild(c.name)) and cut(c.name, 18) or ("Non-guild " .. cls)
                l[#l + 1] = { w = who, s = math.floor(c.score + 0.5), p = math.floor(share * 100 + 0.5), e = c.ench and (c.enchOf - c.ench) or nil }
            end
        end
        table.sort(l, function(x, y) return x.p < y.p end)
        for i = #l, math.floor(a.n or 3) + 1, -1 do l[i] = nil end
        return l
    end })
-- F175 (Raid.lua): the sign-ups of the next raid on the Calendar page. The read carries counts and my own state only, no names
R("raid.signups", { kind = "read", desc = "The next raid's sign-ups on the Guild calendar: counts per answer and role, and the player's own answer",
    returns = "{ event, start, yes, maybe, no, roles = { tank, healer, melee, ranged }, mine = yes|maybe|no | nil } | false",
    run = function()
        local s = need("Raid").Summaries()[1]
        if not s then return false end
        return { event = cut(s.event, 40), start = s.start, yes = s.counts.yes, maybe = s.counts.maybe, no = s.counts.no, roles = s.roles, mine = s.mine }
    end })
R("raid.invite_signed", { kind = "prepare", desc = "Prepare a button that invites the next signed-up player of the next raid (one per click)", returns = "{ prepared = label }",
    run = function()
        local Rd = need("Raid")
        local n = Rd.ToInvite()
        if n < 1 then error("nobody left to invite", 0) end
        return { label = string.format("Invite signed-up (%.0f left)", n), click = function() Rd.InviteNext() end }
    end })
R("raid.inspect_group", { kind = "action", desc = "Open Raid tools > Group and read every member's gear (one inspect at a time, out of combat)",
    run = function()
        need("UI").Open("raid")
        if ns.RaidView and ns.RaidView.ShowGroup then ns.RaidView.ShowGroup() end
        local Rd = need("Raid")
        if not Rd.BoardIsOpen() then Rd.BoardOpen() end
        if ns.RaidView and ns.RaidView.Refresh then ns.RaidView.Refresh() end -- the button reads "Stop inspecting" now
        return true
    end })
-- F276: the group XP panel (Raid.lua, consent "groupxp"); members' own numbers only, outsiders as "Non-guild <Class>"
R("raid.group_xp", { kind = "read", desc = "Group members' level and XP progress as shared by their TorporSim (members without it, and max level, have no row)",
    returns = "{ { w = who, l = level, p = % of the level } }",
    run = function()
        local l = {}
        for i, r in ipairs(need("Raid").XPRows()) do if i <= 40 then l[i] = { w = cut(r.label, 18), l = r.level, p = r.pct } end end
        return l
    end })
R("raid.group_xp_ask", { kind = "action", desc = "Ask the group's TorporSim to share their XP for the group XP panel (needs the groupxp consent, out of combat, one ask per 2 s)",
    returns = "true | false", run = function() return need("Raid").XPAsk() == true end })
-- F212: the raid cooldown list and the AOE-taunt hold line (Raid.lua Cds). Names: guild and you, else "Non-guild <Class>"
local function cds() local C = need("Raid").Cds; if not C then error("raid cooldowns not loaded", 0) end return C end
R("raid.cooldowns", { kind = "read", desc = "Raid cooldown list: tracked defensives, externals, taunts and interrupts of the group with seconds left (first 12)",
    returns = "{ on, list, taunt, hidden (casts the game hid), rows = { { who, spell, left (0 = ready), src = cast|shared } } }",
    run = function() return cds().Status() end })
R("raid.taunt_line", { kind = "read", desc = "Running AOE-taunt holds (Challenging Shout / Roar): who holds and the seconds left, newest first",
    returns = "{ { who, left } }",
    run = function()
        local out = {}
        for _, h in ipairs(cds().Taunts()) do out[#out + 1] = { who = h.who, left = h.left } end
        return out
    end })
R("raid.set_cooldown_list", { kind = "action", desc = "Turn the raid cooldown list and the AOE-taunt line (a column of the run window) on or off",
    args = { on = { type = "boolean", req = true } }, returns = "{ list, taunt }",
    run = function(a)
        local H = need("RaidHelp")
        local c = H.Cfg()
        c.parts.list, c.parts.taunt = a.on and true or false, a.on and true or false
        pcall(cds().Watch)
        return { list = H.PartOn("list"), taunt = H.PartOn("taunt") }
    end })
-- F347: cauldron and feast tracker. The read returns counts and spell ids only (results go to the server); the say line is a prepared click
local function feast() local F = need("Raid").Feast; if not F then error("feast tracker not loaded", 0) end return F end
R("raid.feast", { kind = "read", desc = "Cauldron and feast tracker: how many are up, their spell ids and estimated seconds left (no names)",
    returns = "{ on, probe, active, hidden, items = { { id, kind, left, guild } } }",
    run = function() return feast().Status() end })
R("raid.feast_say", { kind = "prepare", desc = "Prepare a button that says the newest feast or cauldron line in raid chat (your click sends it)",
    returns = "{ prepared = label }",
    run = function()
        local F = feast()
        if not F.SayText() then error("no feast or cauldron is up", 0) end
        return { label = "Say feast line in raid chat", click = function() F.Say() end }
    end })
R("raid.set_feast_track", { kind = "action", desc = "Turn the cauldron and feast line in the run window on or off",
    args = { on = { type = "boolean", req = true } }, returns = "{ feast }",
    run = function(a)
        local H = need("RaidHelp")
        H.Cfg().parts.feast = a.on and true or false
        pcall(need("Raid").Cds.Watch)
        return { feast = H.PartOn("feast") }
    end })
-- F107: the comp layout. The group moves are protected (one hardware click each, never in combat): John only reads the plan size
-- or prepares the button; names never leave the addon.
R("raid.layout_plan", { kind = "read", desc = "How many raid members still need to move to the comp group the officers saved (leader or assistant only)",
    returns = "{ moves } | false", run = function()
        local p = need("Raid").LayoutPlan()
        if not p then return false end
        return { moves = #p }
    end })
R("raid.layout_prepare", { kind = "prepare", desc = "Prepare a button that moves the next raid member to the comp group (one move per click)",
    returns = "{ prepared = label }", run = function()
        local Rd = need("Raid")
        local p = Rd.LayoutPlan()
        if not p or #p == 0 then error("no moves to make", 0) end
        return { label = "Move to comp group (" .. #p .. " to go)", click = function() Rd.ApplyLayout() end }
    end })
-- F213: raid debuff sounds (Raid.lua); the game plays the sound, registered out of combat on raid zone-in
R("raid.debuffsound_list", { kind = "read", desc = "Spell IDs whose debuff plays a sound in raids, and whether it is on and registered",
    returns = "{ spells = { id }, on, api, registered }",
    run = function()
        local Rd = need("Raid")
        local st = Rd.DebuffState()
        return { spells = Rd.DebuffList(), on = st.on, api = st.api, registered = st.registered }
    end })
R("raid.debuffsound_add", { kind = "action", desc = "Play a sound in raids when this debuff lands on you (needs the Raid debuff sound setting on)",
    args = { spell = { type = "id", req = true } }, run = function(a) return need("Raid").DebuffAdd(a.spell) and true or false end })
R("raid.debuffsound_remove", { kind = "action", desc = "Stop the raid debuff sound for a spell ID",
    args = { spell = { type = "id", req = true } }, run = function(a) return need("Raid").DebuffRemove(a.spell) and true or false end })
R("runs.pull", { kind = "read", desc = "The live dungeon run's first pull (local time) and whether its clock follows the party leader's pull",
    returns = "{ on (follow setting), start, leader, inst }", run = function() return need("Tracker").PullStatus() end })
R("runs.defeated", { kind = "read", desc = "Boss-defeated state of the live dungeon run: each boss killed / defeated earlier (remembered 30 minutes after leaving) / alive, and the trash count against the learned total",
    returns = "{ zone, bosses = { { name, state } }, trash, learned, memory, ttl }", run = function() return need("Tracker").Defeated() end })
R("runs.nova", { kind = "read", desc = "Whether Nova Instance Tracker reset notices from the party leader are accepted (receive only), and the last one received this session",
    returns = "{ on, count, at, instance }", run = function() return need("Tracker").NovaStatus() end })
-- F053: five-second rule spark (Track.lua); counts and booleans only, never a mana amount
R("fsr.state", { kind = "read", desc = "Five-second rule spark: whether it is on, ticks mode, a window running, cached mana-spell and pending counts",
    returns = "{ active, spark, ticks, running, cached, pending }", run = function() return need("Track").FSR.State() end })
R("fsr.set_spark", { kind = "action", desc = "Turn the five-second rule spark on the player mana bar on or off", args = { on = { type = "boolean", req = true } },
    run = function(a) return need("Track").FSR.SetOpt("spark", a.on) end })
R("fsr.set_ticks", { kind = "action", desc = "Turn the estimated 2 s regen ticks after the five-second window on or off", args = { on = { type = "boolean", req = true } },
    run = function(a) return need("Track").FSR.SetOpt("ticks", a.on) end })
local function label(key)
    for _, c in ipairs(need("Settings").CHECKS or {}) do if c[1] == key then return c[2] end end
end
-- F157: where an item drops (boss / dungeon / raid / vendor / quest from the shipped data), the stat / resist / level-band finder, and the wishlist jump
local function insts() local GD = need("GD"); local d = GD.Data and GD.Data(); return d and d.inst or {} end
R("journal.sources", { kind = "read", desc = "Where an item comes from (boss, dungeon, vendor, quest) in the shipped data, likeliest first",
    args = { item = { type = "id", req = true } }, returns = "{ n, more, s = { { k = kind, t = text, p = chance } } }",
    run = function(a)
        local list, more = need("Journal").Sources(a.item, insts(), 3)
        local s = {}
        for i, x in ipairs(list) do s[i] = { k = x.kind, t = cut(x.text, 40), p = x.p } end
        return { n = #list, more = more, s = s }
    end })
R("journal.find", { kind = "read", desc = "Loot in the dungeon journal by stat / resist (all must match) and level band (1-20, 21-30, 31-40, 41-50, 51-60, mine)",
    args = { stat = { type = "string", max = 12 }, resist = { type = "string", max = 12 }, band = { type = "string", max = 6 }, n = { type = "number", min = 1, max = 5 } },
    returns = "{ total, items = { { id, inst, boss } } }",
    run = function(a)
        local J = need("Journal")
        local function known(v, list) if v == nil then return end for _, k in ipairs(list) do if k == v then return end end error("unknown value " .. cut(v, 12), 0) end
        known(a.stat, J.STATS); known(a.resist, J.RESISTS); known(a.band, J.BANDS)
        local lv = call_unit_level()
        local f = { stats = a.stat and { a.stat } or nil, resists = a.resist and { a.resist } or nil, bands = a.band and { a.band } or nil, level = lv }
        local rows, more = J.FindLoot(insts(), f)
        local out = {}
        for i = 1, math.min(a.n or 3, #rows) do out[i] = { id = rows[i].id, inst = cut(rows[i].inst, 24), boss = cut(rows[i].boss, 24) } end
        return { total = #rows + more, items = out }
    end })
R("journal.wishlist_jump", { kind = "action", desc = "Add an item to the wishlist (favourites star) and show the favourites list in the journal",
    args = { item = { type = "id", req = true } }, run = function(a) return need("Journal").WishlistJump(a.item) end })
R("settings.get", { kind = "read", desc = "A setting's value, default and what it does", args = { key = { type = "string", req = true, max = 40 } },
    returns = "{ value, default, label }",
    run = function(a)
        local S = need("Settings")
        local d = S.Defaults()[a.key]
        if d == nil then error("unknown setting", 0) end
        return { value = S.Get(a.key), default = d, label = label(a.key) and cut(label(a.key), 80) }
    end })
R("settings.toggle", { kind = "prepare", desc = "Prepare a button that turns an on/off setting on or off", args = { key = { type = "string", req = true, max = 40 } },
    returns = "{ prepared = label }",
    run = function(a)
        local S = need("Settings")
        local d = S.Defaults()[a.key]
        if d == nil then error("unknown setting", 0) end
        if type(d) ~= "boolean" then error("not an on/off setting", 0) end
        local to = not S.Get(a.key)
        return { label = (to and "Turn on: " or "Turn off: ") .. cut(label(a.key) or a.key, 40), click = function() S.Set(a.key, to) end }
    end })

-- F123: the site's synced gear sim (TSIM-PLAN1 plan.up) as a per-item number
R("sim.item_pct", { kind = "read", desc = "The site's simulated gain of an item over the worn gear in percent (from the imported plan; nothing when it was not simulated for this class and spec or other gear is worn now)",
    args = { id = { type = "id", req = true } }, returns = "{ pct, metric = dps | hps | tps } | false",
    run = function(a)
        local pct, metric = need("Rolls").SimPct(a.id)
        if not pct then return false end
        return { pct = pct, metric = metric } -- already rounded by Rolls.SimPct
    end })

-- F114 (Calls.lua): calls to arms. Sending stays a typed command for officers (guild network message), not a John tool.
R("calls.list", { kind = "read", desc = "The active calls to arms (guild officers' calls, site calls, world buff warnings), newest first",
    returns = "{ { title, zone, minutesLeft, wb } }", run = function()
        local C, now, out = need("Calls"), now(), {}
        for i, c in ipairs(C.Active(now)) do
            if i > 5 then break end
            out[#out + 1] = { title = cut(c.title, 60), zone = cut(c.zone or "", 30), minutesLeft = math.max(0, math.ceil((c.untilTs - now) / 60)), wb = c.wb and true or nil }
        end
        return out
    end })
R("calls.bosses", { kind = "read", desc = "The world bosses an officer can call with /tsim call boss <name> [zone]", returns = "{ name }",
    run = function() return need("Calls").BossNames() end })
R("calls.dismiss", { kind = "action", desc = "Hide the call to arms banner showing now (the call stays in /tsim calls)", returns = "true | false",
    run = function()
        local C = need("Calls")
        local c = C.Pick()
        if not c then return false end
        C.Dismiss(c.id)
        return true
    end })

-- F101: the Reputation race and Class War chart is opt-in (consent "rep"); John learns only whether it is on and where the page is,
-- never a standing, a name, gold or mail
R("rep.race_status", { kind = "read", desc = "Whether this player shares reputations in the guild's Reputation race and Class War chart (opt-in, off by default) and where the page is",
    returns = "{ on, page }",
    run = function()
        local C = ns.Consent
        return { on = C and C.Get and C.Get("rep") or false, page = "#/rep/race" }
    end })

-- F118: the facts the public "Join us" page (site #/join) shows, for John to pitch the guild: name, size, class counts. Never a name.
R("guild.pitch", { kind = "read", desc = "Guild name, member count and class counts for a recruitment pitch (no member names) and the site's Join us page",
    returns = "{ guild, n, classes = { CLASS = count }, page }",
    run = function()
        local gok, name = pcall(_G.GetGuildInfo or error, "player")
        if not gok then name = nil end
        if type(name) ~= "string" or name == "" then error("not in a guild", 0) end
        local total = tonumber((select(2, pcall(_G.GetNumGuildMembers)))) or 0
        local classes, n = {}, 0
        for i = 1, math.min(total, 1000) do
            local ok, _, _, _, _, _, _, _, _, _, _, cf = pcall(_G.GetGuildRosterInfo, i)
            if ok and type(cf) == "string" and cf ~= "" then classes[cf] = (classes[cf] or 0) + 1; n = n + 1 end
        end
        return { guild = cut(name, 40), n = n, classes = classes, page = "#/join" }
    end })

-- F150: the writ plan (counts and gold only: no standing, no gold carried)
R("favor.plan", { kind = "read", desc = "A writ plan for a reputation goal: how many writs, their price and reputation, how many could not be priced",
    args = { rep = { type = "number", req = true, min = 0, max = 100000 } }, returns = "{ n, rep, cost, unpriced, short }",
    run = function(a)
        local p = need("Favor").PlanNow(a.rep)
        return { n = #p.orders, rep = p.rep, cost = p.cost, unpriced = p.unpriced, short = p.short }
    end })
R("favor.left", { kind = "read", desc = "How many goods are still to buy for the saved writ plan", returns = "{ items, units }",
    run = function() return need("Favor").LeftNow() end })
R("favor.route_show", { kind = "action", desc = "Show the saved writ plan's hand-in route (nearest customer first) as waypoints on the map", returns = "{ stops } | false",
    run = function()
        local F = need("Favor")
        local list = {}
        for _, s in ipairs(F.PlanRoute()) do list[#list + 1] = { zone = s.zone, x = s.x, y = s.y, text = s.n } end
        if #list == 0 or not F.Pin(list) then return false end
        return { stops = #list }
    end })

-- F388 (LevelUp.lua): the level-up card
R("levelup.card", { kind = "read", desc = "What a level opened: bag items now wearable, the top 3 gear upgrades and the spells to train with cost (defaults to your level)",
    args = { level = { type = "number", min = 1, max = 80 } },
    returns = "{ level, wear = n, wearNames = { name }, ups = { { name, slot, gain } }, train = { n, cost (copper) } | nil }",
    run = function(a)
        local LU = need("LevelUp")
        local lv = a.level or (ns.Level and ns.Level.PlayerLevel and ns.Level.PlayerLevel()) or 1
        local c = LU.Card(lv)
        local names, ups = {}, {}
        for i, w in ipairs(c.wear) do if i <= 5 then names[i] = cut(w.name, 40) end end
        for i, u in ipairs(c.ups) do ups[i] = { name = cut(u.name, 40), slot = cut(u.slotName, 20), gain = u.gain } end
        return { level = c.level, wear = #c.wear, wearNames = names, ups = ups,
            train = c.train and { n = c.train.n, cost = c.train.cost } or nil } -- never a field derived from the player's money (it would reach the server)
    end })
R("levelup.show", { kind = "action", desc = "Show the level-up card again for your level (it closes on a click)", returns = "true | false",
    run = function() local lv = ns.Level and ns.Level.PlayerLevel and ns.Level.PlayerLevel() or 1; return need("LevelUp").OnLevel(lv) and true or false end })
-- F278: the personal invite list (Raid.lua). Reads give counts only, never names (John results reach the server); invite and disband
-- are prepared buttons (one hardware click each); the disband click only leaves the group or opens the strip's secure button.
R("raid.list_count", { kind = "read", desc = "How many names are on the player's personal invite list (never the names), how many are still to invite, the limit",
    returns = "{ n, left, max }",
    run = function() local Rd = need("Raid"); return { n = Rd.ListCount(), left = Rd.ListToInvite(), max = Rd.LIST_MAX } end })
R("raid.list_invite", { kind = "prepare", desc = "Prepare a button that invites the next name of the personal invite list (one invite per click)", returns = "{ prepared = label }",
    run = function()
        local Rd = need("Raid")
        local left = Rd.ListToInvite()
        if left == 0 then error("nobody left to invite", 0) end
        return { label = string.format("Invite next: %.0f left to invite", left), click = function() Rd.ListInviteNext() end }
    end })
R("raid.group_disband", { kind = "prepare", desc = "Prepare a button that opens the Calendar page where the Disband button is (removing members needs its own click there)",
    returns = "{ prepared = label }",
    run = function()
        return { label = "Open the Disband button", click = function() local UI = ns.UI; if UI and UI.Open then pcall(UI.Open, "gcalendar") end end }
    end })

-- F058 (Farms.lua / Session.lua): the farm run and the Mine list. Own numbers only: mob names, counts, per-kill and per-hour values, never
-- a wallet, a character name or a mail. Start / pause / stop only move the run clock (no protected call).
local function mineRows(F, n)
    local price = F.Valuer({ src = F.Sources(nil) })
    local out = {}
    for _, e in ipairs(F.Mine(F.Own(), { price = price })) do
        if #out >= n then break end
        if e.name:sub(1, 1) ~= "#" then out[#out + 1] = { name = cut(e.name, 40), perKill = math.floor(e.perKill), kills = e.kills, measured = not e.learning, star = e.star or nil,
            killSecs = e.kt and math.floor(e.kt) or nil, perHour = e.gph and math.floor(e.gph) or nil } end -- "#<npcId>" rows are not John's business
    end
    return out
end
R("farm.run", { kind = "read", desc = "The farm run now: clock, kills, value, gold per hour (after 5 minutes) and pace against the usual in the zone",
    returns = "{ running, secs, kills, value, perHour, usual, paceDelta, zone } | false",
    run = function()
        local r = need("Session").FarmStats(need("Farms"))
        if not r then return false end
        return { running = r.running, secs = math.floor(r.secs), kills = r.kills, value = math.floor(r.value), perHour = r.gph and math.floor(r.gph) or nil,
            usual = r.usual and math.floor(r.usual) or nil, paceDelta = r.paceDelta and math.floor(r.paceDelta * 100) / 100 or nil, zone = cut(r.zone, 40) }
    end })
R("farm.mine", { kind = "read", desc = "The player's own best mobs by value per kill (their own kills, 20+ measured first): per kill, kills, kill time, gold per hour",
    args = { n = { type = "number", min = 1, max = 8 } }, returns = "{ { name, perKill, kills, measured, star, killSecs, perHour } }",
    run = function(a) return mineRows(need("Farms"), math.floor(a.n or 5)) end })
R("farm.run_start", { kind = "action", desc = "Start the farm run clock (loot from open-world corpses counts from now)", returns = "true",
    run = function() need("Session").FarmStart(); return true end })
R("farm.run_pause", { kind = "action", desc = "Pause the farm run clock (loot while paused does not count)", returns = "true | false",
    run = function() return need("Session").FarmPause() end })
R("farm.run_stop", { kind = "action", desc = "End the farm run and write its recap (runs under 2 minutes write none)", returns = "true",
    run = function() need("Session").FarmStop(); return true end })
R("farm.keep", { kind = "action", desc = "Star (or unstar) a mob as a saved farm", args = { mob = { type = "string", req = true, max = 60 } }, returns = "true when now saved",
    run = function(a) return need("Farms").Keep(a.mob, nil) end })
R("farm.hide", { kind = "action", desc = "Hide a mob from the farm lists (on false: show it again)",
    args = { mob = { type = "string", req = true, max = 60 }, on = { type = "boolean", req = true } }, returns = "true",
    run = function(a) need("Farms").Hide("mob", a.mob, a.on); return true end })
-- F069 (Palette.lua): search the pages, settings, dungeons; the changed-from-default settings and a per-setting reset (own settings only)
R("palette.search", { kind = "read", desc = "Search TorporSim's pages, settings, dungeons and commands by a few letters (up to 7 hits)",
    args = { q = { type = "string", req = true, max = 40 } }, returns = "{ { kind = tab | setting | dungeon | command, label } }",
    run = function(a)
        local out = {}
        for i, e in ipairs(need("Palette").Search(a.q)) do out[i] = { kind = e.kind, label = cut(e.label, 50) } end
        return out
    end })
R("palette.changed", { kind = "read", desc = "Which settings differ from their default (keys) and how many", returns = "{ n, keys }",
    run = function() local k = need("Palette").Changed(); local o = {}; for i = 1, math.min(#k, 20) do o[i] = k[i] end; return { n = #k, keys = o } end })
R("palette.reset_setting", { kind = "prepare", desc = "Prepare a button that puts one setting back to its default (the player clicks it)",
    args = { key = { type = "string", req = true, max = 40 } }, returns = "{ prepared = label }",
    run = function(a)
        local S = need("Settings")
        if S.Defaults()[a.key] == nil then error("unknown setting", 0) end
        return { label = "Reset: " .. cut(label(a.key) or a.key, 40), click = function() need("Palette").ResetSetting(a.key) end }
    end })
-- F075 smart context tooltips (Tooltip.lua + Farms.lua): reads only; the tooltip settings change through settings.toggle
R("tip.item", { kind = "read", desc = "The market, source, farm, craft and attunement lines of an item tooltip (plain text; never alt counts, mail or ids)", args = { item = { type = "id", req = true } },
    returns = "{ item, lines = { text } }",
    run = function(a)
        local out = {}
        for i, l in ipairs(need("Tooltip").Lines(a.item, true, nil, need("Tooltip").JOHN_SAFE)) do
            if i > 8 then break end
            out[i] = cut((tostring(l[1]):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")), 90)
        end
        return { item = a.item, lines = out }
    end })
R("tip.settings", { kind = "read", desc = "The item tooltip budget: lines shown, the full-detail key, lines in combat", returns = "{ budget, key, combat }",
    run = function() local TT = need("Tooltip"); return { budget = tonumber(need("Settings").Get("tipBudget")) or 3, key = TT.Key(), combat = tonumber(need("Settings").Get("tipCombat")) or 1 } end })
R("farm.where", { kind = "read", desc = "The best place to farm a trade good for the player's level and zone: mob, zone, drop chance (percent)", args = { item = { type = "id", req = true } },
    returns = "{ item, place, zone, rate } (place nil without a source)",
    run = function(a)
        local _, w = need("Farms").ItemTipLine(a.item)
        return { item = a.item, place = w and cut(w.name, 40) or nil, zone = w and cut(w.zone, 40) or nil, rate = w and w.rate or nil }
    end })
R("farm.mob", { kind = "read", desc = "Your own kill record of a mob: kills, average kill time in seconds (after 5 fights)", args = { name = { type = "string", req = true, max = 60 } },
    returns = "{ name, kills, kill_secs }",
    run = function(a)
        local F = need("Farms")
        local r = F.Own()[a.name]
        return { name = cut(a.name, 40), kills = r and tonumber(r.k) or 0, kill_secs = F.KillTime(r) }
    end })
-- F104 (FightReplay.lua): the in-game boss fight replay. Counts only: no boss, player or place ever leaves in a result
R("fight.replays", { kind = "read", desc = "How many boss fight replays are kept: fights, kills, wipes, fights with places, deaths", returns = "{ kept, kills, wipes, placed, deaths }",
    run = function() return need("FightReplay").Summary() end })
R("fight.replay_pick", { kind = "action", desc = "Choose which fight the replay view shows next", args = { which = { type = "enum", req = true, values = { "last", "previous", "kill", "wipe" } } },
    returns = "true, or an error when no such fight is kept", run = function(a) if not need("FightReplay").Pick(a.which) then error("no such fight", 0) end return true end })
R("fight.replay_speed", { kind = "action", desc = "Set the replay speed (1, 2, 4 or 8 times)", args = { speed = { type = "number", req = true, min = 1, max = 8 } },
    returns = "true", run = function(a) if not need("FightReplay").SetSpeed(a.speed) then error("speed is 1, 2, 4 or 8", 0) end return true end })
R("fight.replay_show", { kind = "action", desc = "Open the newest fight's replay in Dungeons & Raids, History", returns = "{ shown }",
    run = function() return { shown = need("FightReplay").Open() and 1 or 0 } end })
-- F151 (Crafts.lua): the Crafted Tier 1 planner. Results carry item ids, counts and costs only: never an alt's name (alts-datastore rule 2)
local function tier1(n)
    local C = need("Crafts")
    local data = C.Data()
    local list = C.Tier1List(data)
    local known = C.Known()
    return C, C.Tier1Plan(list, data or {}, { known = known, env = C.Env(data or {}, C.MyRanks()), ranks = C.MyRanks() }), n
end
R("crafts.tier_one_plan", { kind = "read", desc = "The crafted gear that is Tier 1 on Forever: what to craft, which profession, whether you or an alt can, and the material cost. known = false means no confirmed list yet; u = true marks an unconfirmed row",
    args = { n = { type = "number", min = 1, max = 8 } }, returns = "{ known, n, me, alt, nobody, norecipe, total (copper), rows = { { i = item, p = profession, c = cost, w = me | alt | nobody | none, u = unconfirmed } } }",
    run = function(a)
        local _, p = tier1()
        local rows = {}
        for _, r in ipairs(p.rows) do
            if #rows >= math.floor(a.n or 5) then break end
            local b = r.best
            rows[#rows + 1] = { i = r.id, p = b and b.prof or nil, c = b and b.cost or nil, w = r.state == "norecipe" and "none" or r.state, u = r.v ~= true or nil }
        end
        return { known = p.known, n = p.n, me = p.me, alt = p.alt, nobody = p.nobody, norecipe = p.norecipe, total = p.total, rows = rows }
    end })
R("crafts.tier_one_open", { kind = "action", desc = "Open Market > Crafts > Every Recipe with the Forever Tier 1 filter on", run = function() return need("Crafts").OpenTier1() end })
R("crafts.tier_one_queue", { kind = "prepare", desc = "Prepare a button that adds one craft of a Tier 1 item you know to the craft queue; the player clicks it",
    args = { item = { type = "id", req = true } }, returns = "{ prepared = label }",
    run = function(a)
        local _, p = tier1()
        local row
        for _, r in ipairs(p.rows) do if r.id == a.item and r.best and r.best.who == "" and r.best.rec.s then row = r end end
        if not row then error("not a Tier 1 craft you know", 0) end
        local spell, name = row.best.rec.s, cut(row.best.rec.n, 40)
        return { label = "Queue craft: " .. name, click = function() local Q = need("Queue"); Q.Add(spell, 1, Q.WindowEnv()) end }
    end })
-- F269: bulk buy past one stack. Protected (a purchase): only a prepared button; the click runs one capped plan.
R("sell.buy_bulk", { kind = "prepare", desc = "Prepare a button that buys qty of the open merchant's item number index, past one stack, as far as gold and bag room allow",
    args = { index = { type = "id", req = true, max = 200 }, qty = { type = "number", req = true, min = 1, max = 1000 } }, returns = "{ prepared = label }",
    run = function(a)
        local S = need("Sell")
        if not S.MerchantOpen() then error("no merchant open", 0) end
        local nm = (ns.Compat.MerchantItemInfo(a.index))
        if not nm then error("no such merchant item", 0) end
        return { label = "Buy " .. string.format("%.0f", a.qty) .. " " .. cut(nm, 30), click = function() S.BulkBuy(a.index, a.qty) end }
    end })

-- F275 (AltTasks.lua): counts and booleans only; alt names, gold and mail never ride to the server
R("alttasks.summary", { kind = "read", desc = "The alt task list in numbers: characters with a ready profession cooldown, characters with mail waiting, shopping list items, and whether the list is on",
    returns = "{ cd, mail, shop, on }", run = function() return need("AltTasks").Summary() end })
R("alttasks.ignore_now", { kind = "action", desc = "Stop listing the first other character's tasks until that character logs in again",
    returns = "true | false (none to ignore)",
    run = function()
        local A = need("AltTasks")
        for _, r in ipairs(A.Rows()) do if not r.mine then A.Ignore(r.key); return true end end
        return false
    end })

R("bank.get_mats", { kind = "prepare", desc = "Prepare a button at the bank that withdraws the craft queue's missing reagents (one move per event, out of combat)",
    returns = "{ prepared = label }",
    run = function()
        local X = need("Transfer")
        if not X.atBank then error("open your bank first", 0) end
        local n = #X.CraftShortfall(X.CurrentNeeds(), X.BagCount)
        return { label = n > 0 and string.format(n == 1 and "Get mats (%d reagent short)" or "Get mats (%d reagents short)", n) or "Get mats", click = function() X.GetMats() end }
    end })

-- F116: nicknames + alt-main mapper (Nicknames.lua, guild-only opt-in). Counts only: nicknames and alt names never reach John or the server
R("nicks.status", { kind = "read", desc = "Whether guild nicknames and the alt-main mapper are on, and how many nicknames and alt links are set (no names)",
    returns = "{ on, nicks, alts }", run = function() return need("Nicknames").Status() end })
R("nicks.set_enabled", { kind = "action", desc = "Turn guild nicknames and the alt-main mapper on or off (off by default)",
    args = { on = { type = "boolean", req = true } }, returns = "{ on }",
    run = function(a) return { on = need("Nicknames").SetEnabled(a.on) } end })
-- F129 (Transfer.lua, FlightTimer.lua): the micro-dock lines. Read only; they name planned mail targets (alt names), so they stay
-- on this client; John results reach the server, so only counts leave here (alts-datastore rule 2)
R("dock.mailbox", { kind = "read", desc = "How many planned mails and bank take-outs wait on this character (counts only)",
    returns = "{ mails, bank }",
    run = function()
        local X, n, b = need("Transfer"), 0, 0
        for _, l in ipairs(X.Lines(X.DB(), X.Me(), tostring)) do
            if l.kind == "mail" then n = n + 1 elseif l.kind == "bank" then b = l.n end
        end
        return { mails = n, bank = b }
    end })
R("dock.flight", { kind = "read", desc = "The hearthstone's wait in minutes and how many flight routes were learned",
    returns = "{ routes, hearth_min | nil }",
    run = function()
        local FT = need("FlightTimer")
        local left = FT.HearthLeft()
        return { routes = FT.RouteCount(), hearth_min = left > 0 and math.ceil(left / 60) or nil }
    end })
-- F087 (GuildChat.lua): whisper history and the paste pad. Counts only: whisper names and text are personal and never reach John.
R("chat.history_stats", { kind = "read", desc = "How many whisper lines and conversations are saved on this computer (counts only)",
    returns = "{ lines, convs }",
    run = function() local st = need("GuildChat").WStats(); return { lines = st.lines, convs = st.convs } end })
R("chat.pad_clear", { kind = "action", desc = "Drop the lines still waiting in the chat paste pad (nothing is sent)", returns = "{ dropped }",
    run = function() local G = need("GuildChat"); local n = G.PadLeft(); G.PadClear(); return { dropped = n } end })
R("chat.clear_history", { kind = "prepare", desc = "Prepare a button that deletes the saved whisper history of this character (this computer only)",
    returns = "{ prepared = label }",
    run = function() local G = need("GuildChat"); return { label = "Delete saved whisper history", click = function() G.WClear() end } end })
-- F061 (Orders.lua): the consumable kit checklist and "Order missing kit" (prepared only: the player edits the draft and clicks Create order)
local KITS = { "melee", "hunter", "caster", "healer", "tank" }
R("orders.kit_check", { kind = "read", desc = "Consumable kit checklist from your bags: kit lines stocked and the items still short (item id:count)",
    args = { kit = { type = "enum", req = true, values = KITS }, tier = { type = "enum", values = { "bis", "budget" } } },
    returns = "{ k, t, have, of, units, short = \"id:n,...\" }",
    run = function(a)
        local c = need("Orders").KitCheck(a.kit, a.tier or "bis")
        if not c then error("no such kit", 0) end
        local sh = {}
        for _, l in ipairs(c.lines) do if l.short > 0 then sh[#sh + 1] = string.format("%.0f:%.0f", l.id, l.short) end end
        return { k = a.kit, t = a.tier or "bis", have = c.have, of = #c.lines, units = c.units, short = table.concat(sh, ",") }
    end })
R("orders.kit_missing", { kind = "prepare", desc = "Prepare a button that opens the guild order draft for the part of a kit your bags lack; the player confirms the order",
    args = { kit = { type = "enum", req = true, values = KITS }, tier = { type = "enum", values = { "bis", "budget" } } }, returns = "{ prepared = label }",
    run = function(a)
        local O, tier = need("Orders"), a.tier or "bis"
        local c = O.KitCheck(a.kit, tier)
        if not c then error("no such kit", 0) end
        if c.complete then error("nothing missing", 0) end
        return { label = string.format("Draft order: %s kit, %.0f items short", cut(O.KITS[a.kit].label, 20), c.units),
            click = function() O.OrderMissing(a.kit, tier); if ns.UI and ns.UI.Open then pcall(ns.UI.Open, "orders") end end }
    end })
-- F072 (Import.lua TS1): pasted signed payloads and shared farm counts. Reads give counts only; applying and removing a farm import are
-- buttons the player clicks (they change saved data); signed payloads are never applied by John (they come from a paste + a signature)
R("import.status", { kind = "read", desc = "Pasted farm strings: the preview waiting to be applied, how many imports there are, signed pastes applied",
    returns = "{ pending = { mobs, kills, items } | nil, imports, signed }",
    run = function()
        local TS, d = need("TS1"), type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
        local p, out = TS.Pending(), { imports = #TS.FarmImports(), signed = 0 }
        for _ in pairs(type(d.ts1) == "table" and type(d.ts1.seen) == "table" and d.ts1.seen or {}) do out.signed = out.signed + 1 end
        if p then
            local mobs, kills, items = 0, 0, 0
            for _, r in pairs(p.m) do
                mobs, kills = mobs + 1, kills + r.k
                for _, q in pairs(r.i) do items = items + q end
            end
            out.pending = { mobs = mobs, kills = kills, items = items }
        end
        return out
    end })
R("import.farm_apply", { kind = "prepare", desc = "Prepare a button that adds the pasted farm string's counts (the preview that is waiting)", returns = "{ prepared = label }",
    run = function()
        local TS = need("TS1")
        if not TS.Pending() then error("no farm string waiting: paste one first", 0) end
        return { label = "Add the pasted farm counts", click = function() local _, msg = TS.ApplyFarm(); pcall(print, "TorporSim: " .. tostring(msg)) end }
    end })
R("import.farm_remove", { kind = "prepare", desc = "Prepare a button that backs one farm import out exactly (hash from import.farm_list)",
    args = { hash = { type = "string", req = true, max = 16 } }, returns = "{ prepared = label }",
    run = function(a)
        local TS = need("TS1")
        return { label = "Remove farm import " .. cut(a.hash, 8), click = function() local _, msg = TS.RemoveFarm(a.hash); pcall(print, "TorporSim: " .. tostring(msg)) end }
    end })
R("import.farm_list", { kind = "read", desc = "The farm imports, newest first (hash, mobs, kills, items)", returns = "{ { h, mobs, kills, items } }",
    run = function()
        local out = {}
        for i, e in ipairs(need("TS1").FarmImports()) do if i <= 5 then out[i] = { h = e.hash, mobs = e.mobs, kills = e.kills, items = e.items } end end
        return out
    end })
R("import.farm_csv", { kind = "action", desc = "Put the farm record as CSV in John's copy box (select and Ctrl-C); returns the row count", returns = "{ rows }",
    run = function()
        local csv = need("TS1").CopyFarmCsv()
        local _, n = csv:gsub("\n", "")
        return { rows = n }
    end })
-- F258 (RaidHelp.lua): the co-tank frame; the click-to-target button stays the player's own click
R("cotank.state", { kind = "read", desc = "Co-tank frame: whether it is on, the icon limit, whether I tank now and whether another tank is in the group",
    returns = "{ on, icons, tanking, other }",
    run = function()
        local C = need("RaidHelp").CoTank
        local cfg = C.Cfg()
        return { on = cfg.on == true, icons = cfg.maxIcons, tanking = C.Tanking() == true, other = C.OtherTank() ~= nil }
    end })
R("cotank.set", { kind = "action", desc = "Turn the co-tank frame (the other tank's health and debuffs, shown while you tank) on or off and set its debuff icon limit (a new limit takes effect after /reload)",
    args = { on = { type = "boolean", req = true }, icons = { type = "number", min = 1, max = 10 } }, returns = "{ on, icons }",
    run = function(a)
        local C = need("RaidHelp").CoTank
        local cfg = C.Cfg()
        cfg.on = a.on and true or false
        if a.icons then cfg.maxIcons = math.floor(a.icons) end
        pcall(C.Apply)
        return { on = cfg.on, icons = C.Cfg().maxIcons }
    end })
-- F236: counts and the newest few quest lines of this character (titles cut); read only, nothing is written
R("quests.history", { kind = "read", desc = "How many quest accept/turn-in/abandon/level lines this character has logged, and the newest three",
    returns = "{ n, by = { kind = count }, recent = { { k, q, tx } } }",
    run = function()
        local J, n = need("Journey"), 0
        local by = J.QuestCounts()
        for _, c in pairs(by) do n = n + c end
        local recent = {}
        for i, e in ipairs(J.QuestHistory(3)) do recent[i] = { k = e.k, q = e.q, tx = e.tx and cut(e.tx, 40) or nil } end
        return { n = n, by = by, recent = recent }
    end })
-- F090 (Session.lua, FlightTimer.lua): own levelling numbers; owner-only data, nothing about other players
R("session.xp", { kind = "read", desc = "This session's XP: rate, kills to level, XP by source (kills, quests, other), XP of completed quests not yet handed in, pet XP",
    returns = "{ xph, ttl (s), kills2lvl, rested (% of level), src = { kill, quest, other }, questDone, pet = { cur, max } }",
    run = function()
        local S = need("Session")
        local r = S.Stats()
        if not r then error("no session yet", 0) end
        local pet = S.PetXP()
        return { xph = r.xph, ttl = r.ttl, kills2lvl = r.kills2lvl, rested = r.rested, src = r.src, questDone = r.questDone,
            pet = pet and { cur = pet.cur, max = pet.max } or nil }
    end })
R("session.splits", { kind = "read", desc = "Played seconds this character spent at level N-1 (level=N is the ding that ended it, ding to ding) against its fastest other character; kills-to-level numbers are Azeroth mobs only",
    args = { level = { type = "id", req = true, max = 70 } }, returns = "{ mine (s), best (s), slower } | false",
    run = function(a) return need("Session").SplitCompare(a.level) or false end })
R("flight.chime", { kind = "action", desc = "Turn the chime 10 seconds before a flight lands on or off",
    args = { on = { type = "boolean", req = true } }, returns = "true",
    run = function(a) need("Settings").Set("flightChime", a.on); return true end })

-- F156: recipes that use a reagent; where a recipe is learned (the data's own recipes, nothing per character is sent)
R("recipes.by_reagent", { kind = "read", desc = "Recipes that use a reagent item id: yours first, with the amount per craft",
    args = { item = { type = "id", req = true } }, returns = "{ { n = product name, p = profession, c = amount per craft, k = you know it } } (2 max)",
    run = function(a)
        local C = need("Crafts")
        local out = {}
        for i, r in ipairs(C.ByReagent(C.Entries(C.Data()), a.item)) do
            if i > 2 then break end
            out[i] = { n = cut(r.rec.n, 18), p = cut(r.prof, 6), c = r.n, k = r.learned or false }
        end
        return out
    end })
R("recipes.source", { kind = "read", desc = "Where the recipe that makes an item id is learned (trainer, vendor, drop, quest)",
    args = { item = { type = "id", req = true } }, returns = "{ { prof, req = skill needed, where = text } } (1 max) | false",
    run = function(a)
        local C = need("Crafts")
        local d, out = C.Data(), {}
        for pname, pd in pairs(d and d.profs or {}) do
            for _, rec in ipairs(pd.recipes) do
                if rec.i == a.item then out[#out + 1] = { prof = pname, req = rec.req, where = cut(C.SourceText(rec, pd), 50) } end
            end
        end
        table.sort(out, function(x, y) return x.prof < y.prof end)
        for i = #out, 2, -1 do out[i] = nil end
        return out[1] and out or false
    end })
-- F165: the private avoid list (Guild.lua G.Bad*). Owner-only: results carry counts, guildmates' names and "Non-guild <Class>", never
-- notes or other players' names (tool results ride to the server as John's strip).
local function badWho(e)
    local C = ns.Comm
    local cls = tostring(e.class or "?"):gsub("^%l", string.upper)
    if C and C.InGuild and C.InGuild(e.name) then
        if e.guid then -- a stored GUID decides: a same-named stranger is not the guildmate
            if C.GUIDOf and C.GUIDOf(e.name, "GUILD") == e.guid then return cut(e.name, 18) end
        else return cut(e.name, 18) end
    end
    return "Non-guild " .. cls
end
R("badlist.status", { kind = "read", desc = "Whether the private avoid list is on and how many players it holds (never names)", returns = "{ on, n }",
    run = function() local G = need("Guild"); return { on = G.BadOn(), n = #G.BadList() } end })
R("badlist.list", { kind = "read", desc = "The avoid list's newest players: guildmates by name, others as Non-guild <Class> (never notes)",
    args = { n = { type = "number", min = 1, max = 5 } }, returns = "{ who }",
    run = function(a)
        local out, G = {}, need("Guild")
        if not G.BadOn() then return out end
        for i, e in ipairs(G.BadList()) do if i <= math.floor(a.n or 3) then out[i] = badWho(e) end end
        return out
    end })
-- add/remove only prepare a button (the player's click does it); the turn-on switch is settings.toggle. The label never says whether the
-- name was listed, so John cannot probe the list.
R("badlist.add", { kind = "prepare", desc = "Prepare a button that puts a player on the private avoid list by name (list must be on)",
    args = { name = { type = "string", req = true, max = 40 }, note = { type = "string", max = 120 } }, returns = "{ prepared = label }",
    run = function(a)
        local G = need("Guild")
        return { label = "Avoid list: add " .. cut(a.name, 30), click = function() G.BadAdd(a.name, a.note) end }
    end })
R("badlist.remove", { kind = "prepare", desc = "Prepare a button that takes a player off the private avoid list by name",
    args = { name = { type = "string", req = true, max = 40 } }, returns = "{ prepared = label }",
    run = function(a)
        local G = need("Guild")
        return { label = "Avoid list: remove " .. cut(a.name, 30), click = function() G.BadRemove(a.name) end }
    end })
-- F217: first-run setup. Safe, local only: read the status, open the setup, skip it (nothing leaves the machine, nothing protected)
R("setup.status", { kind = "read", desc = "Whether the first-run setup was done, whether it or the new-character question is open, and the default pick",
    returns = "{ seen, state, ask, pick }",
    run = function()
        local Su = need("Setup")
        return { seen = Su.IsSeen(), state = Su.State(), ask = Su.PendingAsk(), pick = Su.DefaultPick() }
    end })
R("setup.start", { kind = "action", desc = "Open the TorporSim setup (preset, look, parts) on the Home page; nothing changes until the player presses Apply",
    run = function() local ok, why = need("Setup").Start(); if not ok then error(why or "could not open", 0) end; return true end })
R("setup.skip", { kind = "action", desc = "Close the first-run setup without changing anything (it will not open again by itself)",
    run = function() need("Setup").Skip(); return true end })
-- F239 (StatWeights.lua): weights are personal. John's results reach the server, so nothing here returns a weight or a profile name
-- (counts only); changing anything is a prepared button the player clicks; the profile pick itself is made on the Weights page.
R("weights.list", { kind = "read", desc = "The spec the Gear Planner weighs for, and how many weights profiles and changed weights the player has (counts only)",
    returns = "{ spec, profiles, changed, every_spec }",
    run = function()
        local SW, LV = need("StatWeights"), need("Level")
        local key = SW.Key(LV.PlayerClass(), LV.SpecIndex())
        local n = 0
        for _ in pairs(SW.Changes(key)) do n = n + 1 end
        return { spec = key and cut(LV.SpecName(), 30) or nil, profiles = key and #SW.Profiles(key) or 0, changed = n, every_spec = SW.Opt("every_spec") }
    end })
R("weights.open", { kind = "action", desc = "Open the Weights page (Gear tab) where the player edits, imports and exports stat weights",
    run = function() need("UI").Open("weights"); return true end })
R("weights.reset_default", { kind = "prepare", desc = "Prepare a button that puts the player's spec back on the built-in default weights (profiles stay)",
    returns = "{ prepared = label }",
    run = function()
        local SW, LV = need("StatWeights"), need("Level")
        local key = SW.Key(LV.PlayerClass(), LV.SpecIndex())
        if not key then error("no spec", 0) end
        return { label = "Use the default weights", click = function() SW.ResetDefault(key) end }
    end })
R("weights.every_spec", { kind = "prepare", desc = "Prepare a button that turns the item tooltip lines for every spec of the class on or off",
    returns = "{ prepared = label }",
    run = function()
        local SW = need("StatWeights")
        local to = not SW.Opt("every_spec")
        return { label = (to and "Turn on" or "Turn off") .. ": tooltip lines for every spec", click = function() SW.SetOpt("every_spec", to) end }
    end })
-- F395 (Where.lua): the grind board. Own numbers only (mob names, levels, per-kill and per-hour copper); the skip list lives on this character.
-- Targeting a mob (the secure button) is the player's own click, never a tool.
R("grind.board", { kind = "read", desc = "Near-level mobs in the player's zone in the chosen style's order (names and levels only)",
    args = { n = { type = "number", min = 1, max = 8 } }, returns = "{ style, lead, rows = { { name, level } } }",
    run = function(a) -- tool results reach the server: no own kill counts, copper or kill times, only names and levels from the shared pack
        local W = need("Where")
        local rows, c = W.GrindNow()
        local out = { style = c and c.style or W.GrindStore().style, rows = {} }
        for i = 1, math.min(math.floor(a.n or 5), #rows) do out.rows[i] = { name = cut(rows[i].name, 40), level = rows[i].level } end
        out.lead = rows[1] and ("Next: " .. cut(rows[1].name, 40)) or nil
        return out
    end })
R("grind.style", { kind = "action", desc = "Pick the grind board's style", args = { style = { type = "enum", req = true, values = { "gph", "gpk", "xp", "easy", "new" } } },
    returns = "true", run = function(a) need("Where").GrindStore().style = a.style; return true end })
R("grind.skip", { kind = "action", desc = "Skip a mob (with its zone) or a whole zone on the grind board; on false: bring it back",
    args = { mob = { type = "string", max = 60 }, zone = { type = "string", req = true, max = 60 }, on = { type = "boolean", req = true } }, returns = "true",
    run = function(a)
        local W = need("Where")
        if a.mob then return W.GrindSkip("mob", W.SkipKey(a.mob, a.zone), a.on) end
        return W.GrindSkip("zone", a.zone, a.on)
    end })

-- F131 (Session.lua): "wife aggro" AFK. Toggling and the digest are safe; the party/guild note is a prepared button (one click)
R("session.afk", { kind = "action", desc = "Turn the family-AFK mode on or off (nothing is rolled, left or posted for the player)",
    args = { on = { type = "boolean", req = true } }, returns = "{ afk }", run = function(a) return { afk = need("Session").AfkToggle(a.on) } end })
R("session.digest", { kind = "read", desc = "What happened while the player was AFK: XP, quests, kills, deaths, loot, gold (copper)",
    returns = "{ dur, xp, levels, quests, kills, deaths, loot, gain, spent } | false",
    run = function() return need("Session").Digest() or false end })
R("session.afk_post", { kind = "prepare", desc = "Prepare a button that posts the short AFK note to party or guild when the player clicks it",
    args = { channel = { type = "enum", req = true, values = { "PARTY", "GUILD" } } }, returns = "{ prepared = label }",
    run = function(a)
        local Se = need("Session")
        if not Se.Afk() then error("not afk", 0) end
        return { label = "Post AFK note to " .. (a.channel == "PARTY" and "party" or "guild"), click = function() Se.AfkPost(a.channel) end }
    end })

-- F163 (Rolls.lua): read-only advice about the open group loot rolls; never rolls (the player clicks the roll button)
local function openRolls()
    local Ro, out = need("Rolls"), {}
    local ids = {}
    for id, o in pairs(Ro.open) do if o.f and o.a and not o.done then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do if #out < 5 then out[#out + 1] = Ro.open[id] end end
    return out
end
R("rolls.compare", { kind = "read", desc = "Open group loot rolls: disenchant mats against vendor (and AH) value, and which is better; advice only, never rolls",
    returns = "{ { id, best = de | vendor | ah, de, vendor, delta } }",
    run = function()
        local l = {}
        for _, o in ipairs(openRolls()) do
            local c = o.a.cmp
            if c then l[#l + 1] = { id = o.f.id, best = c.best, de = c.de, vendor = c.vendor, delta = c.delta } end
        end
        return l
    end })
R("rolls.role_tags", { kind = "read", desc = "Open group loot rolls: which roles (tank, healer, dps) the item's stats serve and whether that is the player's role; advice only",
    returns = "{ { id, tags = { role }, mine = bool } }",
    run = function()
        local l = {}
        for _, o in ipairs(openRolls()) do
            if o.a.tags and #o.a.tags > 0 then l[#l + 1] = { id = o.f.id, tags = o.a.tags, mine = o.a.prio == "mine" } end
        end
        return l
    end })

-- F360: show or hide the cross-alt reputation grid on the Characters page (an on/off view switch; the result carries no alt data)
R("chars.rep_grid", { kind = "action", desc = "Show or hide the cross-alt reputation grid on the Characters page", args = { on = { type = "boolean", req = true } },
    returns = "true", run = function(a) need("Chars").SetGrid(a.on); if ns.UI and ns.UI.Open then ns.UI.Open("chars") end; return true end })

-- F362 mail-to-alt shortcuts: counts and flags only (alt names, gold and mail stay on this client); the job is a plan, sending is the player's click
R("transfer.suggest", { kind = "read", desc = "How many of your characters could use an item from your bags: for a queued craft, a skill-up or its mail mark (counts only)",
    args = { item = { type = "id", req = true } }, returns = "{ n, craft, skillup, mark }",
    run = function(a)
        local out = { n = 0, craft = 0, skillup = 0, mark = 0 }
        for _, s in ipairs(need("Transfer").SuggestFor(a.item)) do
            out.n = out.n + 1
            for w in s.why:gmatch("[^,]+") do if out[w] then out[w] = out[w] + 1 end end
        end
        return out
    end })
R("transfer.plan_alt", { kind = "action", desc = "Record a Transfer job for one suggested alt (1 = the first suggestion) to receive an item from your bags; nothing is sent",
    args = { item = { type = "id", req = true }, pick = { type = "number", min = 1, max = 20 } }, returns = "{ planned, already }",
    run = function(a)
        local j, why = need("Transfer").PlanShortcut(a.item, a.pick or 1)
        if not j then error(why == "No such shortcut" and "no such shortcut" or tostring(why), 0) end
        return { planned = true, already = why ~= nil }
    end })
R("transfer.prepare_letter", { kind = "prepare", desc = "At a mailbox: a button that fills the Send tab with the next planned letter (you press Send)",
    returns = "{ prepared = label }",
    run = function()
        local X = need("Transfer")
        if not X.atMail then error("open a mailbox first", 0) end
        return { label = X.MailButtonText(), click = X.PrepareMail }
    end })

-- F055 + F357: no alts.* read tools; John results reach the server and alt names, gold and mail never may (alts-datastore rule 2)


-- F062 dungeon pre-flight: the pick-up route and the quests inside, by dungeon name (guild data); the pin is a safe action (Way.Set, no protected call)
local function instByName(name)
    local J, GD = need("Journal"), need("GD")
    local d = GD.Data()
    for _, inst in ipairs(type(d) == "table" and d.inst or {}) do
        for _, k in ipairs(J.NameKeys(inst.n)) do for _, w in ipairs(J.NameKeys(name)) do if k == w then return inst end end end
    end
    error("dungeon not in the guild data", 0)
end
local function myLevel() local ok, l = pcall(_G.UnitLevel, "player"); return tonumber(ok and l) or 1 end
R("journal.route", { kind = "read", desc = "Pick-up route for a dungeon: the quest givers to visit outside, nearest first", args = { dungeon = { type = "string", req = true, max = 40 } },
    returns = "{ stops = { giver, zone, quests = { name } }, skipped }",
    run = function(a)
        local r = need("Journal").PickupRoute(instByName(a.dungeon), myLevel())
        local out = {}
        for i, st in ipairs(r.stops) do if i <= 8 then out[i] = { giver = cut(st.giver, 24), zone = cut(st.zone, 20), quests = { cut(st.quests[1], 30), #st.quests > 1 and ("+" .. (#st.quests - 1)) or nil } } end end
        return { stops = out, skipped = r.skipped }
    end })
R("journal.inside", { kind = "read", desc = "Quests inside a dungeon with done marks", args = { dungeon = { type = "string", req = true, max = 40 } },
    returns = "{ done, total, door = bool, list = { { n, done } } }",
    run = function(a)
        local r = need("Journal").InsideQuests(instByName(a.dungeon))
        local l = {}
        for i, q in ipairs(r.list) do if i <= 8 then l[i] = { n = cut(q.n, 30), done = q.done or false } end end
        return { done = r.done, total = r.total, door = r.door and true or false, list = l }
    end })
R("journal.route_pin", { kind = "action", desc = "Pin the first giver of a dungeon's pick-up route on the map (the rest queue)", args = { dungeon = { type = "string", req = true, max = 40 } },
    returns = "{ pinned }", run = function(a)
        local r = need("Journal").PickupRoute(instByName(a.dungeon), myLevel())
        if #r.points == 0 then return { pinned = 0 } end
        need("Way").Set(r.points)
        return { pinned = #r.points }
    end })
R("journal.door_pin", { kind = "action", desc = "Pin a dungeon's entrance (go to the door)", args = { dungeon = { type = "string", req = true, max = 40 } },
    returns = "{ pinned }", run = function(a)
        local e = need("Journal").Entrance(instByName(a.dungeon))
        if not e then return { pinned = 0 } end
        need("Way").Set({ e })
        return { pinned = 1 }
    end })
-- F109: guild bank ledger tools live in Guild.lua (it loads before this registry)
if ns.Guild and ns.Guild.RegisterTools then ns.Guild.RegisterTools(T) end
-- F111: guild bounty board tools live in War.lua
if ns.War and ns.War.RegisterTools then ns.War.RegisterTools(T) end
-- F177 (Raid.lua): durability, resistance and key item reads
if ns.Raid and ns.Raid.RegisterPrepTools then ns.Raid.RegisterPrepTools(R, cut) end

return T
