-- TorporSim: /tsim dump - copies what the client exposes (API names, maps, instances, PvP, factions, calendar, professions, quests,
-- items, talents, guild club) into TorporSimDB.dump, read from SavedVariables after /reload (tools/read-dump.mjs).
-- No coroutine: WoW cannot yield across pcall/C calls. Each part is a stack of small steps; a frame runs steps (each under pcall)
-- until about D.BUDGET client calls are made, then stops between steps. Paused in combat. Errors are counted per API and part.
-- Game data only: no chat text, no notes, other players only as counts. Never exported (TSIM-*) and never synced.
local _, ns = ...
local D = {}
ns.Dump = D

D.BUDGET = 200
D.PARTS = { "api", "maps", "instances", "pvp", "factions", "calendar", "professions", "quests", "items", "talents", "club", "combat", "secrets", "stats", "auras" }
local MAXID = { maps = 3000, lfg = 3000, quests = 30000, factions = 2500, items = 20000 }
D.MAXID = MAXID

local function say(msg) pcall(print, "|cffF0B938TorporSim dump:|r " .. msg) end
local function root()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB.dump
    if type(d) ~= "table" then d = { v = 2, parts = {}, merchants = {} }; _G.TorporSimDB.dump = d end
    d.parts = type(d.parts) == "table" and d.parts or {}
    d.merchants = type(d.merchants) == "table" and d.merchants or {}
    return d
end
local function now() local ok, t = pcall(_G.GetTime or os.clock); return ok and tonumber(t) or 0 end
local function g(path) -- "C_Map.GetMapInfo" -> function or nil
    local v = _G
    for k in path:gmatch("[^.]+") do if type(v) ~= "table" then return nil end v = v[k] end
    return v
end

-- only what SavedVariables can hold (and no secret values), depth-bounded
local function clean(v, depth)
    if type(_G.issecretvalue) == "function" and _G.issecretvalue(v) then return nil end
    local t = type(v)
    if t == "string" or t == "boolean" then return v end
    if t == "number" then return v == v and v or nil end
    if t ~= "table" or (depth or 0) > 6 then return nil end
    local o = {}
    for k, x in pairs(v) do
        if type(k) == "string" or type(k) == "number" then o[k] = clean(x, (depth or 0) + 1) end
    end
    return o
end
local function pack(...)
    local o = { n = select("#", ...) }
    for i = 1, o.n do o[i] = clean((select(i, ...))) end
    return o
end
local function count(t) local n = 0; for _ in pairs(type(t) == "table" and t or {}) do n = n + 1 end return n end

---------------------------------------------------------------- client calls (counted, pcall'd, errors per label in the current part)
local part -- the part table steps write into
local calls = 0
D.lastTickCalls = 0
local function note(kind, label, msg)
    if not part then return end
    part[kind] = part[kind] or {}
    if kind == "missing" then part.missing[label] = true; return end
    local e = part[kind][label] or { n = 0, msg = tostring(msg):sub(1, 200) }
    e.n = e.n + 1; part[kind][label] = e
end
local function packn(...) return { n = select("#", ...), ... } end
local function raw(label, ...) -- {ok, ...} or nil when missing/failed
    calls = calls + 1
    local f = g(label)
    if type(f) ~= "function" then note("missing", label); return nil end
    local r = packn(pcall(f, ...))
    if r[1] then return r end
    -- "Usage: ..." = called with the wrong arguments: the signature itself is the finding, kept apart from real errors
    note(tostring(r[2]):find("Usage:", 1, true) and "usage" or "err", label, r[2])
    return nil
end
local function call(label, ...) local r = raw(label, ...); if r then return unpack(r, 2, r.n) end end
local function callp(label, ...) local r = raw(label, ...); if r and r[2] ~= nil then return pack(unpack(r, 2, r.n)) end end
local function num(label, ...) return tonumber((call(label, ...))) end
local function has(label) return type(g(label)) == "function" end
local function first(...) for i = 1, select("#", ...) do local l = select(i, ...); if has(l) then return l end end end

---------------------------------------------------------------- step stack
-- A step returns true to run again (a loop), "wait" to run again next frame, anything else when done. Steps pushed while a step
-- runs go on top of it, in push order: they finish before it continues, like nested code.
local stack, pending, run = {}, nil, nil
local function push(f) pending[#pending + 1] = { f = f, part = part } end
local function progress(frac)
    if not run then return end
    local pct = math.floor(((run.i - 1) + math.min(frac, 1)) / #run.parts * 100)
    local tenth = math.floor(pct / 10) * 10
    if tenth > run.lastPct and tenth < 100 then run.lastPct = tenth; say(string.format("%d%% (%s)", tenth, run.parts[run.i])) end
end
-- for i = a, b do f(i) end, one i per step
local function loop(a, b, f)
    local i = a - 1
    push(function()
        i = i + 1
        if i > b then return false end
        f(i)
        if i % 100 == 0 then progress((i - a) / math.max(b - a, 1)) end
        return i < b
    end)
end
local function each(list, f) loop(1, #list, function(i) f(list[i], i) end) end
local function later(f) push(f) end

---------------------------------------------------------------- parts (each sets up steps; nothing here yields)
local P = {}

local WANT = { "EJ_GetNumTiers", "EJ_GetInstanceByIndex", "GetNumBattlegroundTypes", "GetLFGDungeonInfo", "GetNumSavedInstances", "GetProfessions",
    "GetTradeSkillInfo", "GetCraftInfo", "IsQuestFlaggedCompleted", "GetQuestsCompleted", "GetFactionInfo", "GetFactionInfoByID", "GetNumFactions",
    "GetMerchantItemInfo", "GetTalentInfo", "GetNumTalentTabs", "GetItemInfo", "GetItemCount", "GetItemInfoInstant", "GetContainerNumSlots",
    "GetNumSkillLines", "GetSkillLineInfo", "GetNumQuestLogEntries", "GetQuestLogTitle", "GetSpellInfo", "GetNumSpellTabs",
    "CombatLogGetCurrentEventInfo", "SendAddonMessage", "GuildRoster", "DoTradeSkill", "UnitPVPRank", "GetHonorCurrency",
    "C_Club", "C_TradeSkillUI", "C_Map", "C_QuestLog", "C_Calendar", "C_Reputation", "C_PvP", "C_LFGList", "C_AuctionHouse", "C_Container",
    "C_Traits", "C_ClassTalents", "C_Seasons", "C_EncounterJournal", "C_Item", "C_MerchantFrame", "C_DateAndTime", "C_CombatLog", "C_ChatInfo" }
function P.api(o)
    -- ponytail: one pass over _G in one step (pure Lua, no client calls, a few ms); splitting it would need next() across frames
    local nsl, fns = {}, {}
    for k, v in pairs(_G) do
        if type(k) == "string" then
            if type(v) == "table" and k:find("^C_") then nsl[k] = v
            elseif type(v) == "function" then fns[#fns + 1] = k end
        end
    end
    table.sort(fns)
    o.globals, o.ns = fns, {}
    for k, t in pairs(nsl) do
        local l = {}
        for fk, fv in pairs(t) do if type(fk) == "string" and type(fv) == "function" then l[#l + 1] = fk end end
        table.sort(l)
        o.ns[k] = l
    end
    o.want = {}
    for _, k in ipairs(WANT) do o.want[k] = _G[k] ~= nil end
    o.build = pack(call("GetBuildInfo"))
    o.n = #fns + count(o.ns)
end

function P.maps(o)
    o.list, o.art, o.groups = {}, {}, {}
    if not has("C_Map.GetMapInfo") then return note("missing", "C_Map.GetMapInfo") end
    loop(1, MAXID.maps, function(id)
        local m = call("C_Map.GetMapInfo", id)
        if type(m) ~= "table" then return end
        o.list[id] = { n = clean(m.name), t = clean(m.mapType), p = clean(m.parentMapID), f = clean(m.flags) }
        if (tonumber(m.mapType) or 9) <= 4 then -- cosmic/world/continent/zone/dungeon
            local layers = call("C_Map.GetMapArtLayers", id)
            local a = { layers = clean(layers), tex = {}, artID = call("C_Map.GetMapArtID", id) }
            for li = 1, math.min(type(layers) == "table" and #layers or 1, 8) do a.tex[li] = clean(call("C_Map.GetMapArtLayerTextures", id, li)) end
            o.art[id] = a
        end
        local gid = call("C_Map.GetMapGroupID", id)
        if gid and not o.groups[gid] then o.groups[gid] = clean(call("C_Map.GetMapGroupMembersInfo", gid)) or {} end
    end)
    later(function() o.n = count(o.list) end)
end

function P.instances(o)
    o.saved, o.lfg = {}, {}
    if has("EJ_GetNumTiers") then
        o.ej = {}
        loop(1, math.min(num("EJ_GetNumTiers") or 0, 50), function(t)
            call("EJ_SelectTier", t)
            local tier = { name = clean(call("EJ_GetTierInfo", t)), inst = {} }
            o.ej[t] = tier
            for _, raid in ipairs({ false, true }) do
                for i = 1, 100 do -- ponytail: one tier per step (EJ selection is global state); Forever has 0 tiers today
                    local r = callp("EJ_GetInstanceByIndex", i, raid)
                    if not r or not r[1] then break end
                    local inst = { r = r, raid = raid, enc = {} }
                    tier.inst[#tier.inst + 1] = inst
                    call("EJ_SelectInstance", r[1])
                    for e = 1, 60 do
                        local er = callp("EJ_GetEncounterInfoByIndex", e, r[1])
                        if not er or not er[1] then break end
                        local enc = { r = er, cre = {} }
                        inst.enc[e] = enc
                        for c = 1, 12 do
                            local cr = callp("EJ_GetCreatureInfo", c, er[3])
                            if not cr or not cr[1] then break end
                            enc.cre[c] = cr
                        end
                    end
                end
            end
        end)
    end
    later(function() loop(1, math.min(num("GetNumSavedInstances") or 0, 100), function(i) o.saved[i] = callp("GetSavedInstanceInfo", i) end) end)
    if has("GetLFGDungeonInfo") then
        loop(1, MAXID.lfg, function(id) local r = callp("GetLFGDungeonInfo", id); if r and r[1] then o.lfg[id] = r end end)
    else note("missing", "GetLFGDungeonInfo") end
    later(function() o.n = count(o.lfg) + count(o.saved) + count(o.ej) end)
end

local BG_FACTIONS = { 509, 510, 729, 730, 889, 890 } -- Arathor/Defilers, Frostwolf/Stormpike, Warsong/Silverwing
local PVP_LEGACY = { "GetPVPLifetimeStats", "GetPVPSessionStats", "GetPVPYesterdayStats", "GetPVPThisWeekStats", "GetPVPLastWeekStats",
    "GetPVPRankProgress", "GetHonorCurrency" }
local PVP_UNIT = { "UnitHonor", "UnitHonorLevel", "UnitHonorMax", "UnitPVPRank", "UnitPVPName" }
local GETTER = { "^Get", "^Is", "^Has", "^Can", "^Are", "^Does" }
function P.pvp(o)
    o.bg, o.cpvp, o.legacy, o.factions = {}, {}, {}, {}
    local nbg = math.min(num("GetNumBattlegroundTypes") or 0, 50)
    local bgf = first("C_PvP.GetBattlegroundInfo", "GetBattlegroundInfo")
    if bgf then loop(1, nbg, function(i) o.bg[i] = bgf:find("^C_") and clean(call(bgf, i)) or callp(bgf, i) end) end
    -- every C_PvP getter once with no arguments; the ones that need arguments answer "Usage: ..." (kept in o.usage as their signature)
    local C = _G.C_PvP
    if type(C) == "table" then
        local names = {}
        for k, v in pairs(C) do
            if type(k) == "string" and type(v) == "function" then
                for _, pat in ipairs(GETTER) do if k:find(pat) then names[#names + 1] = k; break end end
            end
        end
        table.sort(names)
        each(names, function(k) o.cpvp[k] = callp("C_PvP." .. k) or false end)
        later(function() loop(0, 1, function(f) o.cpvp["GetTeamInfo(" .. f .. ")"] = callp("C_PvP.GetTeamInfo", f) or false end) end)
    end
    later(function()
        for _, k in ipairs(PVP_UNIT) do o.legacy[k] = callp(k, "player") or false end
        for _, k in ipairs(PVP_LEGACY) do o.legacy[k] = callp(k) or false end
        local rank = o.legacy.UnitPVPRank and o.legacy.UnitPVPRank[1]
        if rank then o.legacy.GetPVPRankInfo = callp("GetPVPRankInfo", rank) or false end
        local by = first("C_Reputation.GetFactionDataByID", "GetFactionInfoByID")
        for _, id in ipairs(BG_FACTIONS) do o.factions[id] = by and (by:find("^C_") and clean(call(by, id)) or callp(by, id)) or false end
        o.n = count(o.bg) + count(o.cpvp)
    end)
end

function P.factions(o)
    o.list, o.byId = {}, {}
    local modern = has("C_Reputation.GetNumFactions")
    local n = math.min((modern and num("C_Reputation.GetNumFactions") or num("GetNumFactions")) or 0, 500)
    loop(1, n, function(i) o.list[i] = modern and clean(call("C_Reputation.GetFactionDataByIndex", i)) or callp("GetFactionInfo", i) end)
    local by = first("C_Reputation.GetFactionDataByID", "GetFactionInfoByID")
    if by then
        loop(1, MAXID.factions, function(id)
            local r
            if by:find("^C_") then r = clean(call(by, id)) else r = callp(by, id) end
            if r and (r[1] or r.name) then o.byId[id] = r end
        end)
    else note("missing", "C_Reputation.GetFactionDataByID") end
    later(function() o.n = count(o.byId) end)
end

-- holidays/resets/lockouts in full; player and guild events (their text and invitees are people's) only as type + time
local PUBLIC_CAL = { HOLIDAY = true, RAID_LOCKOUT = true, RAID_RESET = true, SYSTEM = true }
function P.calendar(o)
    o.months, o.private = {}, 0
    call("C_Calendar.OpenCalendar")
    loop(0, 1, function(off)
        local mi = clean(call("C_Calendar.GetMonthInfo", off))
        local mo = { info = mi, days = {} }
        o.months[off + 1] = mo
        loop(1, math.min(tonumber(mi and mi.numDays) or 31, 31), function(day)
            for i = 1, math.min(num("C_Calendar.GetNumDayEvents", off, day) or 0, 30) do
                local e = call("C_Calendar.GetDayEvent", off, day, i)
                if type(e) == "table" then
                    if PUBLIC_CAL[e.calendarType] then
                        local c = clean(e); c.invitedBy = nil
                        c.holiday = clean(call("C_Calendar.GetHolidayInfo", off, day, i))
                        mo.days[#mo.days + 1] = { day = day, e = c }
                    else
                        o.private = o.private + 1
                        mo.days[#mo.days + 1] = { day = day, e = { calendarType = clean(e.calendarType), startTime = clean(e.startTime) } }
                    end
                end
            end
        end)
    end)
    later(function() o.n = count(o.months[1] and o.months[1].days) + count(o.months[2] and o.months[2].days) end)
end

local function scanCrafts(o, key, prefix) -- classic GetTradeSkill*/GetCraft* window (whichever is open)
    local n = math.min(num("GetNum" .. prefix .. "s") or 0, 1000)
    if n == 0 then return end
    local t = { line = callp(prefix == "TradeSkill" and "GetTradeSkillLine" or "GetCraftDisplaySkillLine"), rows = {} }
    o[key] = t
    loop(1, n, function(i)
        local r = { info = callp("Get" .. prefix .. "Info", i), link = call("Get" .. prefix .. "ItemLink", i), recipe = call("Get" .. prefix .. "RecipeLink", i), reag = {} }
        for j = 1, math.min(num("Get" .. prefix .. "NumReagents", i) or 0, 12) do
            r.reag[j] = { info = callp("Get" .. prefix .. "ReagentInfo", i, j), link = call("Get" .. prefix .. "ReagentItemLink", i, j) }
        end
        t.rows[i] = r
    end)
end
function P.professions(o)
    o.prof, o.skills, o.lines = {}, {}, {}
    local pi = has("GetProfessions") and pack(call("GetProfessions")) or { n = 0 }
    for i = 1, pi.n do if pi[i] then o.prof[#o.prof + 1] = callp("GetProfessionInfo", pi[i]) end end
    loop(1, math.min(num("GetNumSkillLines") or 0, 100), function(i) o.skills[i] = callp("GetSkillLineInfo", i) end)
    local lines = call("C_TradeSkillUI.GetAllProfessionTradeSkillLines")
    if type(lines) == "table" then
        each(lines, function(id) o.lines[id] = clean(call("C_TradeSkillUI.GetProfessionInfoBySkillLineID", id)) or false end)
    end
    scanCrafts(o, "trade", "TradeSkill")
    scanCrafts(o, "craft", "Craft")
    if has("C_TradeSkillUI.GetAllRecipeIDs") then
        local ids = call("C_TradeSkillUI.GetAllRecipeIDs")
        o.recipes = {}
        o.base = clean(call("C_TradeSkillUI.GetBaseProfessionInfo"))
        if type(ids) == "table" then
            each(ids, function(id)
                o.recipes[id] = { info = clean(call("C_TradeSkillUI.GetRecipeInfo", id)), schematic = clean(call("C_TradeSkillUI.GetRecipeSchematic", id, false)) }
            end)
        end
    end
    later(function()
        o.open = (o.trade or o.craft or (o.recipes and next(o.recipes))) and true or false
        o.n = #o.prof + count(o.lines) + count(o.trade and o.trade.rows) + count(o.craft and o.craft.rows) + count(o.recipes)
    end)
end

function P.quests(o)
    o.log, o.completed = {}, {}
    local modern = has("C_QuestLog.GetInfo")
    local n = math.min((modern and num("C_QuestLog.GetNumQuestLogEntries") or num("GetNumQuestLogEntries")) or 0, 100)
    loop(1, n, function(i)
        if modern then
            local q = clean(call("C_QuestLog.GetInfo", i))
            if q and q.questID then q.obj = clean(call("C_QuestLog.GetQuestObjectives", q.questID)) end
            o.log[i] = q or false
        else
            local e = { r = callp("GetQuestLogTitle", i), obj = {} }
            for j = 1, math.min(num("GetNumQuestLeaderBoards", i) or 0, 20) do e.obj[j] = callp("GetQuestLogLeaderBoard", j, i) end
            o.log[i] = e
        end
    end)
    local all = call("C_QuestLog.GetAllCompletedQuestIDs")
    if type(all) == "table" then
        for _, id in ipairs(all) do if tonumber(id) then o.completed[#o.completed + 1] = tonumber(id) end end
        table.sort(o.completed)
        o.source = "C_QuestLog.GetAllCompletedQuestIDs"
    else
        local f = first("C_QuestLog.IsQuestFlaggedCompleted", "IsQuestFlaggedCompleted")
        if f then
            o.source = f
            loop(1, MAXID.quests, function(id) if call(f, id) then o.completed[#o.completed + 1] = id end end)
        else note("missing", "C_QuestLog.IsQuestFlaggedCompleted") end
    end
    later(function() o.n = #o.completed end)
end

-- item ids the addon already knows: the imported plan (top lists, set, drops), bank scans, the market, the guild data pack (loot)
local ID_KEYS = { id = true, i = true, item = true, itemId = true, itemID = true }
local function idSet()
    local set = {}
    local function add(v) v = tonumber(v); if v and v > 0 and v < 1e7 and v % 1 == 0 then set[v] = true end end
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    local p = type(db.plan) == "table" and db.plan or {}
    for _, list in pairs(type(p.top) == "table" and p.top or {}) do
        for _, e in ipairs(type(list) == "table" and list or {}) do if type(e) == "table" then add(e[1]) end end
    end
    for _, id in pairs(type(p.set) == "table" and p.set or {}) do add(id) end
    for _, e in ipairs(type(p.drops) == "table" and p.drops or {}) do if type(e) == "table" then add(e[1]) end end
    return set, add
end
-- generic walker over nested tables (id-ish keys, "item:123" strings), N nodes per step, resumable with next()
local function walker(t, add, stepNodes)
    local todo, seen = { { t = t } }, { [t] = true }
    return function()
        local budget = stepNodes
        while budget > 0 do
            local top = todo[#todo]
            if not top then return false end
            local k, v = next(top.t, top.k)
            if k == nil then todo[#todo] = nil
            else
                top.k = k; budget = budget - 1
                if type(v) == "table" then if not seen[v] and #todo < 14 then seen[v] = true; todo[#todo + 1] = { t = v } end
                elseif ID_KEYS[k] then add(v)
                elseif type(v) == "string" then for id in v:gmatch("item:(%d+)") do add(id) end end
            end
        end
        calls = calls + 1 -- a big walk shares the frame budget
        return true
    end
end
function D.KnownItemIds(stepNodes) -- synchronous variant (tests, small data)
    local set, add = idSet()
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    for _, t in ipairs({ db.bank, db.market, _G.TorporSimGuildData }) do
        if type(t) == "table" then local w = walker(t, add, stepNodes or 1e9); while w() do end end
    end
    local l = {}
    for id in pairs(set) do l[#l + 1] = id end
    table.sort(l)
    return l
end
function P.items(o)
    o.info, o.notLoaded = {}, {}
    local set, add = idSet()
    local db = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    for _, t in ipairs({ db.bank, db.market, _G.TorporSimGuildData }) do if type(t) == "table" then push(walker(t, add, 400)) end end
    local info = first("C_Item.GetItemInfo", "GetItemInfo")
    if not info then return note("missing", "C_Item.GetItemInfo") end
    later(function()
        local ids = {}
        for id in pairs(set) do ids[#ids + 1] = id end
        table.sort(ids)
        while #ids > MAXID.items do ids[#ids] = nil end
        o.ids = #ids
        local miss = {}
        each(ids, function(id)
            local r = callp(info, id)
            if r and r[1] then o.info[id] = r else miss[#miss + 1] = id; call("C_Item.RequestLoadItemDataByID", id) end
        end)
        later(function()
            if #miss == 0 then return end
            local untilT = now() + 3 -- let the queued loads arrive, then one retry
            push(function() if now() < untilT then return "wait" end end)
            later(function()
                each(miss, function(id)
                    local r = callp(info, id)
                    if r and r[1] then o.info[id] = r else o.notLoaded[#o.notLoaded + 1] = id end
                end)
            end)
        end)
    end)
    later(function() o.n = count(o.info) end)
end

function P.talents(o)
    if has("C_ClassTalents.GetActiveConfigID") and type(_G.C_Traits) == "table" then
        local cid = call("C_ClassTalents.GetActiveConfigID")
        local cfg = cid and clean(call("C_Traits.GetConfigInfo", cid))
        o.traits = { config = cfg, trees = {} }
        each(cfg and cfg.treeIDs or {}, function(tree)
            local nodes = {}
            o.traits.trees[tree] = { currency = clean(call("C_Traits.GetTreeCurrencyInfo", cid, tree, false)), nodes = nodes }
            each(call("C_Traits.GetTreeNodes", tree) or {}, function(nid)
                local ni = clean(call("C_Traits.GetNodeInfo", cid, nid))
                if ni then
                    ni.entries = {}
                    for _, eid in ipairs(ni.entryIDs or {}) do
                        local e = clean(call("C_Traits.GetEntryInfo", cid, eid))
                        if e and e.definitionID then e.def = clean(call("C_Traits.GetDefinitionInfo", e.definitionID)) end
                        ni.entries[eid] = e
                    end
                end
                nodes[nid] = ni or false
            end)
        end)
    end
    o.legacy = {}
    loop(1, math.min(num("GetNumTalentTabs") or 0, 5), function(t)
        local tab = { info = callp("GetTalentTabInfo", t), talents = {} }
        for i = 1, math.min(num("GetNumTalents", t) or 0, 60) do tab.talents[i] = callp("GetTalentInfo", t, i) end
        o.legacy[t] = tab
    end)
    later(function() o.n = #o.legacy + (o.traits and count(o.traits.trees) or 0) end)
end

-- guild club: game-side shape only. Member and message contents are never stored: counts and a readable yes/no.
local CLUB_KEYS = { "clubId", "name", "shortName", "clubType", "memberCount", "avatarId", "crossFaction" }
function P.club(o)
    if type(_G.C_Club) ~= "table" then return note("missing", "C_Club.GetGuildClubId") end
    local id = call("C_Club.GetGuildClubId")
    o.guild = id ~= nil
    o.subscribed = count(call("C_Club.GetSubscribedClubs"))
    if not id then return end
    local info = call("C_Club.GetClubInfo", id)
    o.info = {}
    if type(info) == "table" then for _, k in ipairs(CLUB_KEYS) do o.info[k] = clean(info[k]) end end
    o.members = count(call("C_Club.GetClubMembers", id))
    o.streams = {}
    local streams = call("C_Club.GetStreams", id) or {}
    for i, s in ipairs(streams) do
        if type(s) == "table" then o.streams[i] = { streamId = clean(s.streamId), name = clean(s.name), streamType = clean(s.streamType), leadersAndModeratorsOnly = clean(s.leadersAndModeratorsOnly) } end
    end
    o.readable = false
    local s1 = streams[1]
    if type(s1) == "table" and s1.streamId then
        local ranges = call("C_Club.GetMessageRanges", id, s1.streamId)
        local last = type(ranges) == "table" and ranges[#ranges]
        local newest = type(last) == "table" and last.newestMessageId
        local msgs = newest and call("C_Club.GetMessagesBefore", id, s1.streamId, newest, 1, 0)
        o.readable = type(msgs) == "table" and type(msgs[1]) == "table" and type(msgs[1].content) == "string" or false
    end
    o.n = #o.streams
end
-- combat-log paths on this client: which events a frame may register, the combat log readers, the damage meter's and the death
-- recap's real shapes (best after a fight). Death recap keeps spell/amount only (a PvP killer is a player: no names).
-- No COMBAT_LOG_EVENT(_UNFILTERED): callback-only on Forever, a RegisterEvent probe is ADDON_ACTION_FORBIDDEN (Blizzard's popup).
local COMBAT_EVENTS = { "UNIT_COMBAT", "UNIT_HEALTH", "PLAYER_DEAD", "COMBAT_TEXT_UPDATE",
    "DAMAGE_METER_COMBAT_SESSION_UPDATED", "DAMAGE_METER_CURRENT_SESSION_UPDATED", "DAMAGE_METER_RESET", "PLAYER_REGEN_DISABLED" }
function P.combat(o)
    o.events, o.readers = {}, {}
    local f = _G.CreateFrame and select(2, pcall(_G.CreateFrame, "Frame"))
    for _, e in ipairs(COMBAT_EVENTS) do
        if type(f) == "table" and f.RegisterEvent then
            calls = calls + 1
            local ok, err = pcall(f.RegisterEvent, f, e)
            o.events[e] = ok and true or tostring(err):sub(1, 160)
            pcall(f.UnregisterEvent, f, e)
        else o.events[e] = "no frame" end
    end
    for _, k in ipairs({ "CombatLogGetCurrentEventInfo", "C_CombatLog.GetCurrentEventInfo", "C_CombatText.GetCurrentEventInfo" }) do o.readers[k] = has(k) end
    o.meterAvailable = pack(call("C_DamageMeter.IsDamageMeterAvailable"))
    o.meterSessions = clean(call("C_DamageMeter.GetAvailableCombatSessions"))
    o.meter = {}
    loop(0, 2, function(st)
        o.meter[st] = { dur = clean(call("C_DamageMeter.GetSessionDurationSeconds", st)), types = {} }
        for ty = 0, 1 do
            local sess = clean(call("C_DamageMeter.GetCombatSessionFromType", st, ty))
            if type(sess) == "table" and type(sess.combatSources) == "table" then -- others in the group: counts and numbers, no names
                for _, src in pairs(sess.combatSources) do if type(src) == "table" and not src.isLocalPlayer then src.name, src.sourceGUID = nil, nil end end
            end
            o.meter[st].types[ty] = sess or false
        end
    end)
    o.meterFight = ns.Compat and clean(ns.Compat.MeterFight()) or nil
    o.recap = { has = clean(call("C_DeathRecap.HasRecapEvents")), max = clean(call("C_DeathRecap.GetRecapMaxHealth")) }
    local ev = call("C_DeathRecap.GetRecapEvents")
    if type(ev) == "table" then
        o.recap.n, o.recap.keys, o.recap.first = #ev, {}, {}
        for k in pairs(type(ev[1]) == "table" and ev[1] or {}) do o.recap.keys[#o.recap.keys + 1] = tostring(k) end
        for i = 1, math.min(#ev, 5) do
            local e = ev[i]
            if type(e) == "table" then o.recap.first[i] = { spellId = clean(e.spellId), amount = clean(e.amount), event = clean(e.event), school = clean(e.school) } end
        end
    end
    later(function() o.n = count(o.events) end)
end
-- the secret-value readers' self-test (Secrets.lua, F295) and the aura container widget's method names (naowh-secret-readers.md s12,
-- naowh-raid-debuffs.md s11 probe 1)
function P.secrets(o)
    local S = ns.Secrets
    if not S then o.missing = true; return end
    if S.Probe then pcall(S.Probe) end
    later(function()
        o.lines = S.DumpLines and S.DumpLines() or {}
        o.health = ns.MobHealth and ns.MobHealth.DumpLines and ns.MobHealth.DumpLines() or nil -- F370 probes 1-2 (spec plater-mob-health.md s9)
        local CA = _G.C_AddOns
        o.loadAuraContainer = CA and CA.LoadAddOn and clean(pack(pcall(CA.LoadAddOn, "Blizzard_AuraContainer"))) or "no C_AddOns.LoadAddOn"
        local ok, c = pcall(_G.CreateFrame, "AuraContainer", nil, _G.UIParent, "CustomAuraContainerTemplate")
        if ok and type(c) == "table" then
            o.auraContainer = {}
            local mt = getmetatable(c)
            local idx = type(mt) == "table" and mt.__index
            for k, v in pairs(type(idx) == "table" and idx or {}) do if type(v) == "function" and tostring(k):find("Aura") then o.auraContainer[#o.auraContainer + 1] = tostring(k) end end
            for k, v in pairs(c) do if type(v) == "function" and tostring(k):find("Aura") then o.auraContainer[#o.auraContainer + 1] = tostring(k) end end
            table.sort(o.auraContainer)
            pcall(c.Hide, c)
        else o.auraContainer = "refused: " .. tostring(c):sub(1, 160) end
        o.secretsApi = { ShouldAurasBeSecret = has("C_Secrets.ShouldAurasBeSecret"), EvaluateColorValueFromBoolean = has("C_CurveUtil.EvaluateColorValueFromBoolean"),
            InChatMessagingLockdown = has("C_ChatInfo.InChatMessagingLockdown"), GetTrackingInfo = has("C_Minimap.GetTrackingInfo"),
            SetTracking = has("C_Minimap.SetTracking"), UnitCastingDuration = has("UnitCastingDuration"), GetShapeshiftFormID = has("GetShapeshiftFormID"),
            GetInspectItemLevel = has("C_PaperDollInfo.GetInspectItemLevel"), ClearInspectPlayer = has("ClearInspectPlayer") }
    end)
end
-- F348 statistics API probe (spec irs-stats s2, s12): each API's type, one own read with issecretvalue, and the criteria-less boss
-- statistics (Stats.PROBE) logged now and, for the rest of this session, at every ENCOUNTER_START / ENCOUNTER_END: a kill shows whether
-- they move. /reload saves the log and ends the watch (statWatch is not saved), so no boss ever prints again by itself.
-- Values are the client's strings (40 bytes), "secret" or "nil"; never a secret value itself. TorporSimDB.dump.statProbe, 40 kept.
local statWatch -- this session only
local function isSecret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function statSample(why)
    local d = root()
    d.statProbe = type(d.statProbe) == "table" and d.statProbe or {}
    local log, ids = d.statProbe, ns.Stats and ns.Stats.PROBE or {}
    local s = { at = call("time"), why = why, combat = call("InCombatLockdown") and true or false, v = {} }
    for _, id in ipairs(ids) do
        local r = raw("GetStatistic", id)
        local v = r and r[2]
        s.v[id] = isSecret(v) and "secret" or v == nil and "nil" or tostring(v):sub(1, 40)
    end
    local prev, moved = log[#log], {}
    log[#log + 1] = s
    while #log > 40 do table.remove(log, 1) end
    for _, id in ipairs(ids) do if prev and prev.v[id] ~= s.v[id] then moved[#moved + 1] = id .. ": " .. tostring(prev.v[id]) .. " -> " .. s.v[id] end end
    say("statistics " .. why .. ": " .. (#moved > 0 and table.concat(moved, ", ") or prev and "no change" or "logged"))
end
function P.stats(o)
    local S = ns.Stats
    if not S then o.missing = true; return end
    local api, checked = S.Api()
    o.api, o.checked = api, checked
    for _, k in ipairs(S.API) do say("statistics: " .. k .. " " .. api[k]) end
    if api.GetStatistic == "function" then -- one own read: Total deaths
        local r = raw("GetStatistic", 60)
        local v = r and r[2]
        local sec = type(_G.issecretvalue) ~= "function" and "no issecretvalue" or isSecret(v)
        o.own = { id = 60, secret = sec, value = sec ~= true and clean(v) or nil, hidden = r and clean(r[3]) or nil }
        say("statistics: own read (60) " .. (sec == true and "secret" or tostring(o.own.value)) .. ", issecretvalue " .. tostring(sec))
    else o.own = false end
    say("statistics: data " .. (checked and "checked for this build" or "not checked for this build (run tools/build-stats-data.mjs)"))
    statWatch = true
    later(function() statSample("dump") end)
    later(function() say("statistics: kill a boss now; each pull and kill is logged. /reload to save") end)
end
-- F369 aura filter engine: template probe, which client tokens AddAuraGroup accepts, container methods missing (plater-auras.md s11)
function P.auras(o)
    local A = ns.AuraFilter
    if not A then o.missing = true; return end
    o.lines = A.DumpLines()
end
-- F301 proximity voice probe (spec proximity-voice.md). Not in "all": it logs in to voice, joins the guild voice stream and
-- touches one member's volume and the talk mode; both are read back and restored at once. No member GUIDs or names are kept.
D.VOICE_WAIT = 10 -- seconds to wait for voice login and for the join
local function vc(name, ...) return call("C_VoiceChat." .. name, ...) end
local function voiceStream()
    local club = call("C_Club.GetGuildClubId")
    if not club then return nil end
    local list, pick = call("C_Club.GetStreams", club) or {}, nil
    for _, want in ipairs({ function(x) return x.name == "Torpor Voice" end, function(x) return x.streamType == 1 end, function() return true end }) do
        for _, x in ipairs(list) do if not pick and type(x) == "table" and x.streamId and want(x) then pick = x end end
    end
    return pick and { club = club, id = pick.streamId, name = clean(pick.name), streamType = clean(pick.streamType) } or nil
end
local function joinedTo(st)
    local ch = st and vc("GetChannelForCommunityStream", st.club, st.id)
    return type(ch) == "table" and ch.channelID and (ch.isActive or vc("GetActiveChannelID") == ch.channelID) and true or false
end
local function waitFor(test, done) -- runs test each frame for up to D.VOICE_WAIT s, then done(passed, seconds)
    local t0 = now()
    push(function()
        local ok = test()
        if ok or now() - t0 > D.VOICE_WAIT then done(ok and true or false, math.floor((now() - t0) * 10) / 10); return false end
        return "wait"
    end)
end
local function posSample()
    local y, x, _, inst = call("UnitPosition", "player")
    local inInst, kind = call("IsInInstance")
    local s = { at = call("time"), ok = x ~= nil, x = x and math.floor(x + 0.5), y = y and math.floor(y + 0.5), instanceID = clean(inst),
        inInstance = inInst and true or false, kind = clean(kind), zone = clean(call("GetRealZoneText")), map = clean(call("C_Map.GetBestMapForUnit", "player")),
        taxi = clean(call("UnitOnTaxi", "player")), group = call("UnitPosition", "party1") ~= nil or call("UnitPosition", "raid1") ~= nil }
    local d = root()
    d.voicePos = type(d.voicePos) == "table" and d.voicePos or {}
    table.insert(d.voicePos, s)
    while #d.voicePos > 30 do table.remove(d.voicePos, 1) end
    return s
end
local function yn(v) return v == nil and "?" or v and "yes" or "no" end
function P.voice(o)
    root().voiceOn = true -- the event log (lockdown timing) runs from now on, until /tsim dump voice off
    o.enabled, o.parental = clean(vc("IsEnabled")), clean(vc("IsParentalDisabled"))
    o.provider, o.status = clean(vc("GetActiveVoiceProviderID")), clean(vc("GetCurrentVoiceChatConnectionStatusCode"))
    o.lockdown = clean(call("C_ChatInfo.InChatMessagingLockdown"))
    o.pos = posSample()
    o.loggedIn = clean(vc("IsLoggedIn"))
    if not o.loggedIn and o.enabled then
        o.login = { status = clean(vc("Login")) }
        waitFor(function() return vc("IsLoggedIn") end, function(ok, secs) o.loggedIn, o.login.secs = ok, secs end)
    end
    later(function()
        local st = voiceStream()
        if not st then o.stream = false; return end
        o.stream = { name = st.name, streamType = st.streamType }
        if joinedTo(st) then o.joinNoClick = { already = true, joined = true }; return end
        if not o.loggedIn then return end
        -- from an OnUpdate step: no hardware event, so this is the "without a click" case
        o.joinNoClick = { called = raw("C_VoiceChat.RequestJoinAndActivateCommunityStreamChannel", st.club, st.id) ~= nil }
        waitFor(function() return joinedTo(st) end, function(ok, secs) o.joinNoClick.joined, o.joinNoClick.secs = ok, secs end)
    end)
    later(function()
        local chId = vc("GetActiveChannelID")
        local ch = chId and vc("GetChannel", chId)
        local PL = _G.PlayerLocation
        if type(ch) ~= "table" or type(ch.members) ~= "table" or not (PL and PL.CreateFromGUID) then o.volume = { skipped = true }; return end
        o.members = #ch.members
        local me, guid, self = vc("GetLocalPlayerMemberID", chId), nil, false
        for _, m in ipairs(ch.members) do if m.memberID ~= me then guid = vc("GetMemberGUID", m.memberID, chId); if guid then break end end end
        if not guid and me then guid, self = vc("GetMemberGUID", me, chId), true end
        if not guid then o.volume = { skipped = true }; return end
        local ok, loc = pcall(PL.CreateFromGUID, PL, guid)
        if not ok then o.volume = { skipped = true }; return end
        local v = { self = self, before = clean(vc("GetMemberVolume", loc)) }
        if v.before == nil then o.volume = { skipped = true, unreadable = true }; return end -- no baseline: never change what cannot be restored
        v.set = v.before == 50 and 40 or 50
        v.setOk = raw("C_VoiceChat.SetMemberVolume", loc, v.set) ~= nil
        v.readBack = clean(vc("GetMemberVolume", loc))
        v.restored = raw("C_VoiceChat.SetMemberVolume", loc, v.before) ~= nil
        o.volume = v
    end)
    later(function() -- push-to-talk and back; never switches to open mic
        local ptt = _G.Enum and _G.Enum.CommunicationMode and _G.Enum.CommunicationMode.PushToTalk or 0
        local m = { before = clean(vc("GetCommunicationMode")) }
        if m.before == nil then m.ptt = false; o.mode = m; return end -- no baseline: leave the player's talk mode alone
        m.setOk = raw("C_VoiceChat.SetCommunicationMode", ptt) ~= nil
        m.readBack = clean(vc("GetCommunicationMode"))
        if m.before ~= ptt then raw("C_VoiceChat.SetCommunicationMode", m.before) end
        m.ptt = m.readBack == ptt
        o.mode = m
    end)
    later(function()
        local j = o.joinNoClick or {}
        local vol = o.volume or {}
        o.pass = (j.joined or (o.joinClick and o.joinClick.joined)) and vol.setOk and vol.readBack == vol.set and not vol.self or false
        say(string.format("voice: enabled %s, parental block %s, logged in %s, stream %s", yn(o.enabled), yn(o.parental), yn(o.loggedIn),
            type(o.stream) == "table" and tostring(o.stream.name) or "none (an officer makes one in the guild Communities window)"))
        say("voice: join without a click " .. (j.already and "skipped (already in it)" or j.called == nil and "not tried" or j.joined and "worked" or "did nothing"))
        say("voice: member volume " .. (vol.skipped and "not tested (no channel or no member)" or string.format("%s -> set %s -> read %s%s",
            tostring(vol.before), tostring(vol.set), tostring(vol.readBack), vol.self and " (only on yourself)" or "")))
        say("voice: push-to-talk " .. (o.mode.ptt and "set and read back" or "not confirmed") .. ", chat lockdown now " .. yn(o.lockdown))
        say("voice: UnitPosition " .. (o.pos.ok and "works" or "nil") .. " here (" .. tostring(o.pos.zone) .. ", " .. tostring(o.pos.kind) .. ")")
        say("voice: " .. (o.pass and "PASS" or "NOT YET") .. ". Next: leave guild voice, then type /tsim dump voice join (with a click); "
            .. "/tsim dump voice pos in a city, on a boat, in a 5-man and a raid; pull a mob and a boss for the lockdown log; /reload to save")
    end)
end
-- typed into chat: runs inside the Enter keypress, a hardware event (the "with a click" case)
function D.VoiceJoin()
    local o = root().parts.voice
    if type(o) ~= "table" then o = {}; root().parts.voice = o end
    root().voiceOn = true
    local st = voiceStream()
    if not st then return say("voice: no guild stream") end
    part = o
    o.joinClick = { called = raw("C_VoiceChat.RequestJoinAndActivateCommunityStreamChannel", st.club, st.id) ~= nil, at = now() }
    part = nil
    say("voice: join asked " .. (o.joinClick.called and "(waiting for the game)" or "but refused: see /reload dump"))
end
-- voice/lockdown events while root().voiceOn: time, lockdown state, plain args (capped at 80 entries)
D.VOICE_EVENTS = { "VOICE_CHAT_LOGIN", "VOICE_CHAT_LOGOUT", "VOICE_CHAT_CHANNEL_JOINED", "VOICE_CHAT_CHANNEL_ACTIVATED", "VOICE_CHAT_CHANNEL_DEACTIVATED",
    "VOICE_CHAT_CHANNEL_REMOVED", "VOICE_CHAT_ERROR", "ADDON_ACTION_BLOCKED", "ADDON_RESTRICTION_STATE_CHANGED", "ENCOUNTER_START", "ENCOUNTER_END",
    "CHALLENGE_MODE_START", "CHALLENGE_MODE_COMPLETED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED", "ZONE_CHANGED_NEW_AREA" }
local function voiceLog(ev, ...)
    local d = _G.TorporSimDB and _G.TorporSimDB.dump
    if type(d) ~= "table" or not d.voiceOn then return end
    local isVoice = false
    for _, e in ipairs(D.VOICE_EVENTS) do if e == ev then isVoice = true end end
    if not isVoice then return end
    local okL, lock = pcall(function() return _G.C_ChatInfo.InChatMessagingLockdown() end)
    local args = pack(...)
    d.voiceLog = type(d.voiceLog) == "table" and d.voiceLog or {}
    table.insert(d.voiceLog, { t = now(), ev = ev, lock = okL and clean(lock) or nil, args = args })
    while #d.voiceLog > 80 do table.remove(d.voiceLog, 1) end
    if ev == "VOICE_CHAT_CHANNEL_JOINED" then
        local o = d.parts and d.parts.voice
        if type(o) == "table" and o.joinClick then o.joinClick.joined = args[1] == 0; o.joinClick.status = args[1] end
        say("voice: channel joined (status " .. tostring(args[1]) .. ")")
    elseif ev == "VOICE_CHAT_ERROR" or ev == "ADDON_ACTION_BLOCKED" then say("voice: " .. ev .. " " .. tostring(args[1]))
    end
end
D.P = P

---------------------------------------------------------------- merchant (event-driven while dump.merchantsOn)
local tip
local function tipLines(i)
    if not tip and _G.CreateFrame then pcall(function() tip = _G.CreateFrame("GameTooltip", "TorporSimDumpTip", nil, "GameTooltipTemplate") end) end
    if not tip then return nil end
    local out = {}
    pcall(function()
        tip:SetOwner(_G.WorldFrame, "ANCHOR_NONE")
        tip:SetMerchantItem(i)
        for l = 2, math.min(tip:NumLines() or 0, 30) do
            local fs = _G["TorporSimDumpTipTextLeft" .. l]
            local t = fs and fs:GetText()
            if type(t) == "string" and (t:find("Requires") or t:find("^Rank") or t:find("Honored") or t:find("Revered") or t:find("Exalted") or t:find("Friendly")) then
                local r, gr, b = fs:GetTextColor()
                out[#out + 1] = { t = t, red = (r and r > 0.9 and gr < 0.2 and b < 0.2) or nil }
            end
        end
        tip:Hide()
    end)
    return out[1] and out or nil
end
-- one vendor, synchronously (a few hundred calls at most, when the window opens)
function D.Merchant()
    local d = _G.TorporSimDB and _G.TorporSimDB.dump
    if type(d) ~= "table" or not d.merchantsOn then return nil end
    local saved = part
    part = { items = {} }
    local name = call("UnitName", "npc") or "?"
    local guid = call("UnitGUID", "npc")
    part.npcId = guid and tonumber(tostring(guid):match("^%a+%-%d+%-%d+%-%d+%-%d+%-(%d+)")) or nil
    part.zone = call("GetRealZoneText")
    part.at = call("time")
    local modern = has("C_MerchantFrame.GetItemInfo")
    for i = 1, math.min(num("GetMerchantNumItems") or 0, 300) do
        local it = { link = call("GetMerchantItemLink", i), id = call("GetMerchantItemID", i), cost = {} }
        if modern then it.info = clean(call("C_MerchantFrame.GetItemInfo", i)) else it.info = callp("GetMerchantItemInfo", i) end
        if not it.id and it.link then it.id = tonumber(it.link:match("item:(%d+)")) end
        for j = 1, math.min(num("GetMerchantItemCostInfo", i) or 0, 5) do it.cost[j] = callp("GetMerchantItemCostItem", i, j) end
        it.req = tipLines(i)
        part.items[i] = it
    end
    d.merchants[name] = part
    part = saved
    say(string.format("merchant %s: %d items", name, #d.merchants[name].items))
    return d.merchants[name]
end

---------------------------------------------------------------- run
local function inCombat() local f = _G.InCombatLockdown; local ok, v = pcall(f or function() end); return ok and v and true or false end
function D.Running() return run ~= nil end
local paused = false
function D.Paused() return paused end

local function stopRun() run, stack, part = nil, {}, nil end
local function finished()
    local errs = 0
    for _, nm in ipairs(run.parts) do errs = errs + count(root().parts[nm] and root().parts[nm].err) end
    local d = root()
    d.at, d.build = call("time"), pack(call("GetBuildInfo"))
    stopRun()
    say(string.format("done (%d API%s with errors), /reload to save", errs, errs == 1 and "" or "s"))
end

-- one frame: steps until the call budget is spent, a step asks to wait, or the run ends
function D.Tick()
    if not run or paused or inCombat() then return end
    calls = 0
    while calls < D.BUDGET do
        local top = stack[#stack]
        if not top then finished(); break end
        pending, part = {}, top.part
        local ok, again = pcall(top.f)
        if not ok then note("err", "(step)", again); again = false end
        if again ~= true and again ~= "wait" then stack[#stack] = nil end
        for i = #pending, 1, -1 do stack[#stack + 1] = pending[i] end
        pending, part = nil, nil
        if again == "wait" then break end
    end
    D.lastTickCalls = calls
end

local driver
local function ensureDriver()
    if driver or not _G.CreateFrame then return end
    pcall(function()
        driver = _G.CreateFrame("Frame")
        driver:RegisterEvent("PLAYER_REGEN_DISABLED")
        driver:RegisterEvent("PLAYER_REGEN_ENABLED")
        driver:RegisterEvent("MERCHANT_SHOW")
        for _, e in ipairs(D.VOICE_EVENTS) do pcall(driver.RegisterEvent, driver, e) end -- some may not exist on this client
        driver:SetScript("OnEvent", function(_, ev, ...) D.OnEvent(ev, ...) end)
    end)
end

function D.OnEvent(ev, ...)
    voiceLog(ev, ...)
    if statWatch and (ev == "ENCOUNTER_START" or ev == "ENCOUNTER_END") then -- F348: only after /tsim dump stats ran this session
        local name = clean((select(2, ...)))
        pcall(statSample, (ev == "ENCOUNTER_START" and "before " or "after ") .. (type(name) == "string" and name or "boss"))
    end
    if ev == "PLAYER_REGEN_DISABLED" then
        if run and not paused then say("paused (combat)") end
        paused = true
    elseif ev == "PLAYER_REGEN_ENABLED" then
        if run and paused then say("resumed") end
        paused = false
    elseif ev == "MERCHANT_SHOW" then
        if not inCombat() then D.Merchant() end
    end
end

function D.Start(parts)
    if run then return say("already running") end
    if inCombat() then return say("not in combat; try again after the fight") end
    run, stack, paused = { parts = parts, i = 1, lastPct = 0 }, {}, false
    local d = root()
    for idx = #parts, 1, -1 do -- bottom of the stack = last part
        local name = parts[idx]
        stack[#stack + 1] = { f = function()
            run.i = idx
            local o = { at = call("time") }
            d.parts[name] = o
            part = o
            P[name](o)
            push(function() o.done = true end)
        end }
    end
    ensureDriver()
    if driver then pcall(driver.SetScript, driver, "OnUpdate", function() if run then D.Tick() else driver:SetScript("OnUpdate", nil) end end) end
    say("started: " .. table.concat(parts, ", ") .. " (" .. D.BUDGET .. " calls per frame)")
    return true
end

function D.Clear()
    stopRun()
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.dump = nil end
    say("cleared")
end

function D.Command(rest)
    rest = tostring(rest or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    if rest == "clear" then return D.Clear() end
    if rest == "stop" then stopRun(); return say("stopped") end
    local m = rest:match("^merchants?%s*(%a*)$")
    if m then
        if m == "on" or m == "off" then root().merchantsOn = m == "on" or nil end
        return say("merchants " .. (root().merchantsOn and "on: every merchant you open is saved" or "off") .. " (" .. count(root().merchants) .. " saved)")
    end
    if rest == "voice join" then return D.VoiceJoin() end
    if rest == "voice pos" then local p = posSample(); return say("voice: UnitPosition " .. (p.ok and "works" or "nil") .. " (" .. tostring(p.zone) .. ", " .. tostring(p.kind) .. "), " .. #root().voicePos .. " saved") end
    if rest == "voice off" then root().voiceOn = nil; return say("voice: event log off") end
    if rest == "voice" then return D.Start({ "voice" }) end
    if rest == "" or rest == "all" then return D.Start(D.PARTS) end
    for _, p in ipairs(D.PARTS) do if p == rest then return D.Start({ p }) end end
    say("parts: all, " .. table.concat(D.PARTS, ", ") .. ", voice [join|pos|off], merchants on|off, clear, stop")
end

---------------------------------------------------------------- wiring (like Fights.lua: no change to UI.lua's table)
local UI = ns.UI
if UI and UI.Slash then
    local old = UI.Slash
    UI.Slash = function(msg)
        local w, r = tostring(msg or ""):match("^%s*(%S*)%s*(.-)$")
        if w:lower() == "dump" then return D.Command(r) end
        return old(msg)
    end
    if _G.SlashCmdList then _G.SlashCmdList["TORPORSIM"] = UI.Slash end
    if type(UI.Commands) == "table" then
        UI.Commands[#UI.Commands + 1] = { "Settings", { "dump" }, "/tsim dump [part|voice [join|pos|off]|merchants on|clear]", "copy what the client exposes into SavedVariables (for the site team; never exported)", function(r) return D.Command(r) end }
    end
end
ensureDriver() -- MERCHANT_SHOW checks dump.merchantsOn itself (SavedVariables are not loaded yet here)
