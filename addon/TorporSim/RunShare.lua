-- TorporSim: run share string + compare against a run (F225; spec naowh-dungeon-runs.md "Run sharing (opt-in)"). Pure logic, no WoW frames.
--   "TSIM-RUN1:" base64(json) "." crc32 (ns.PackString; no compression, so no decompression bomb), at most MAX_STRING characters.
--   json = { v = 1, i = instance, s = start (epoch), d = seconds, k = bosses killed, n = bosses, x = deaths, p = 1 when partial,
--            f = sender (your current character, max 40), sp = { { encounter (npc) id, seconds from the first pull } },
--            g = { { CLASS, guild member name | nil } } (at most 10) }
-- Never in the string: loot, rolls, gold, mail, alt names, anyone outside the guild by name (they read "Non-guild <Class>").
-- The decoder is strict (known keys only, whole numbers, 0-4 h, depth 3, 200 values, encounters of that instance only), never raises
-- and never evals. Imports are stored apart in TorporSimCharDB.runImports (last 10, never a best, never in totals);
-- TorporSimCharDB.runCompare[inst] = { start, from } names the one the run window compares to instead of your bests.
-- Opt-in: Settings key "runShare" (off). Sharing is copy and paste only; nothing is sent anywhere.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local RS = {}
ns.RunShare = RS

RS.PREFIX, RS.VERSION, RS.MAX_STRING, RS.MAX_SECS, RS.MAX_VALUES, RS.MAX_DEPTH, RS.KEEP, RS.MAX_GROUP, RS.MAX_NAME =
    "TSIM-RUN1", 1, 4000, 4 * 3600, 200, 3, 10, 10, 40
local MAXN = 1e9

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function cdb() _G.TorporSimCharDB = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB or {}; return _G.TorporSimCharDB end
local function whole(v, lo, hi) return type(v) == "number" and v == v and v == math.floor(v) and v >= lo and v <= hi end

function RS.Enabled()
    local S = ns.Settings
    return S and S.Get and S.Get("runShare") == true or false
end

local function clean(s, max)
    if type(s) ~= "string" then return nil end
    s = s:gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    s = s:sub(1, max or RS.MAX_NAME)
    return s ~= "" and s or nil
end
local function mmss(sec) sec = math.max(0, sec or 0); return string.format("%.0f:%02.0f", math.floor(sec / 60), sec % 60) end
local function classWord(c) c = tostring(c):lower(); return c:sub(1, 1):upper() .. c:sub(2) end

---------------------------------------------------------------- instances
local function instOf(z) local MAP = ns.Panels and ns.Panels.MapIds or {}; return MAP[z] or z end
-- the zone key of a stored instance id -> zone, { name, { {npc, boss, items} } }
local function zoneOf(inst)
    for z, d in pairs(ns.Instances or {}) do if instOf(z) == inst then return z, d end end
end
local function bossesOf(inst) local _, d = zoneOf(inst); return d and d[2] or {} end

---------------------------------------------------------------- encode
-- a stored run (RunCard entry) -> string | nil, why
function RS.Encode(r, sender)
    if type(r) ~= "table" or type(r.inst) ~= "number" or not zoneOf(r.inst) then return nil, L["Not a run you can share"] end
    local dur = tonumber(r.dur)
    if not dur or dur < 1 or dur > RS.MAX_SECS then return nil, L["Not a run you can share"] end
    local from = clean(sender or pc(_G.UnitName, "player"), RS.MAX_NAME) or "Unknown"
    local npcOf = {}
    for _, b in ipairs(bossesOf(r.inst)) do npcOf[b[2]] = b[1] end
    local sp = {}
    for _, s in ipairs(type(r.splits) == "table" and r.splits or {}) do
        local npc, t = npcOf[s.boss], tonumber(s.t)
        if npc and t and t >= 0 and t <= RS.MAX_SECS then sp[#sp + 1] = { npc, math.floor(t + 0.5) } end
    end
    local g = {}
    for _, m in ipairs(type(r.slots) == "table" and r.slots or {}) do
        if not m.me and #g < RS.MAX_GROUP and type(m.class) == "string" and m.class:find("^%a+$") and #m.class <= 12 then
            local name = m.guild and clean(m.name) or nil -- a non-guild player is only ever their class
            g[#g + 1] = name and { m.class:upper(), name } or { m.class:upper() }
        end
    end
    local p = { v = RS.VERSION, i = r.inst, s = math.floor(tonumber(r.start or r.when) or 0), d = math.floor(dur + 0.5),
        k = math.min(#sp, tonumber(r.bosses) or #sp), n = tonumber(r.total) or #sp, x = tonumber(r.deaths) or 0, f = from, sp = sp, g = #g > 0 and g or nil }
    if r.partial then p.p = 1 end
    if p.s < 1 then return nil, L["Not a run you can share"] end
    if p.k < #sp then p.k = #sp end
    if p.n < p.k then p.n = p.k end
    if not (ns.Json and ns.PackString) then return nil, L["Import is not loaded"] end
    local s = ns.PackString(RS.PREFIX, ns.Json.encode(p))
    if #s > RS.MAX_STRING then return nil, L["The run is too big to share"] end
    return s
end

---------------------------------------------------------------- decode
local function budget(v, depth, st)
    if type(v) == "table" then
        if depth > RS.MAX_DEPTH then return false end
        for k, x in pairs(v) do
            st.n = st.n + 1
            if st.n > RS.MAX_VALUES then return false end
            if type(k) ~= "string" and type(k) ~= "number" then return false end
            if not budget(x, depth + 1, st) then return false end
        end
    end
    return true
end

-- -> run record | nil, why. Pure: nothing is stored.
function RS.Decode(s)
    if type(s) ~= "string" then return nil, L["Not a TorporSim string"] end
    if #s > RS.MAX_STRING + 64 then return nil, L["The string is too long"] end
    if not ns.UnpackString or not ns.JsonDecode then return nil, L["Import is not loaded"] end
    local okU, json, err = pcall(ns.UnpackString, s, { RS.PREFIX }, RS.MAX_STRING)
    if not okU or not json then return nil, okU and err or L["Not a TorporSim string"] end
    if #json > RS.MAX_STRING then return nil, L["The string is too long"] end
    local ok, p = pcall(ns.JsonDecode, json)
    local bad = L["Invalid run string: copy the whole string again"]
    if not ok or type(p) ~= "table" then return nil, bad end
    if not whole(p.v, 1, 1e6) then return nil, bad end
    if p.v > RS.VERSION then return nil, L["Update TorporSim first: this string is from a newer version"] end
    if not budget(p, 1, { n = 0 }) then return nil, bad end
    if not whole(p.i, 1, MAXN) or not zoneOf(p.i) then return nil, L["That dungeon is not known here"] end
    if not whole(p.s, 1, 4294967295) or not whole(p.d, 1, RS.MAX_SECS) then return nil, bad end
    if not whole(p.k, 0, MAXN) or not whole(p.n, 0, MAXN) or not whole(p.x, 0, MAXN) or p.k > p.n then return nil, bad end
    local from = type(p.f) == "string" and clean(p.f) or nil
    if not from then return nil, bad end
    local known = {}
    for _, b in ipairs(bossesOf(p.i)) do known[b[1]] = true end
    local sp, seen = {}, {}
    if p.sp ~= nil and type(p.sp) ~= "table" then return nil, bad end
    for _, e in ipairs(p.sp or {}) do
        if type(e) ~= "table" or not known[e[1]] or seen[e[1]] or not whole(e[2], 0, RS.MAX_SECS) then return nil, bad end
        seen[e[1]] = true
        sp[#sp + 1] = { npc = e[1], t = e[2] }
    end
    if #sp > p.k then return nil, bad end
    local group = {}
    if p.g ~= nil and type(p.g) ~= "table" then return nil, bad end
    for _, e in ipairs(p.g or {}) do
        if #group >= RS.MAX_GROUP then return nil, bad end
        if type(e) ~= "table" or type(e[1]) ~= "string" or not e[1]:find("^%a+$") or #e[1] > 12 or (e[2] ~= nil and type(e[2]) ~= "string") then return nil, bad end
        local name = clean(e[2])
        group[#group + 1] = { class = e[1]:upper(), label = name or ("Non-guild " .. classWord(e[1])) }
    end
    return { inst = p.i, start = p.s, dur = p.d, bosses = p.k, total = p.n, deaths = p.x, partial = p.p == 1 or nil, from = from, splits = sp, group = group }
end

---------------------------------------------------------------- stored imports and the comparison
local function imports()
    local c = cdb()
    if type(c.runImports) ~= "table" then c.runImports = {} end
    return c.runImports
end
local function compares()
    local c = cdb()
    if type(c.runCompare) ~= "table" then c.runCompare = {} end
    return c.runCompare
end

function RS.Imports() return imports() end

-- paste: decode, store apart (last 10; same instance + start + sender replaces) and make it the dungeon's comparison -> true, text | false, why
function RS.Import(s)
    if not RS.Enabled() then return false, L["Run sharing is off: turn it on in the TorporSim settings"] end
    if type(_G.InCombatLockdown) == "function" and _G.InCombatLockdown() then return false, L["Not in combat"] end
    local rec, why = RS.Decode(s)
    if not rec then return false, why end
    local list = imports()
    for i = #list, 1, -1 do
        local x = list[i]
        if x.inst == rec.inst and x.start == rec.start and x.from == rec.from then table.remove(list, i) end
    end
    table.insert(list, 1, rec)
    while #list > RS.KEEP do table.remove(list) end
    compares()[rec.inst] = { start = rec.start, from = rec.from }
    return true, string.format(L["Run of %s imported: it is now the comparison for %s"], rec.from, (select(2, zoneOf(rec.inst)) or {})[1] or "?")
end

function RS.Delete(inst, start, from)
    local list = imports()
    for i = #list, 1, -1 do
        local x = list[i]
        if x.inst == inst and (start == nil or x.start == start) and (from == nil or x.from == from) then table.remove(list, i) end
    end
    local c = compares()[inst]
    if c then
        local keep
        for _, x in ipairs(list) do if x.inst == inst and x.start == c.start and x.from == c.from then keep = true end end
        if not keep then compares()[inst] = nil end
    end
    return true
end

-- the imported run the dungeon compares to; nil when the option is off or it was deleted (back to your bests)
function RS.Compare(inst)
    if not RS.Enabled() then return nil end
    local c = compares()[inst]
    if type(c) ~= "table" then return nil end
    for _, x in ipairs(imports()) do
        if x.inst == inst and x.start == c.start and x.from == c.from then return x end
    end
end

-- the same shape as the tracker's best: { total, splits = { [boss name] = seconds }, from }
function RS.Best(inst)
    local x = RS.Compare(inst)
    if not x then return nil end
    local nameOf = {}
    for _, b in ipairs(bossesOf(inst)) do nameOf[b[1]] = b[2] end
    local sp = {}
    for _, s in ipairs(x.splits or {}) do if nameOf[s.npc] then sp[nameOf[s.npc]] = s.t end end
    return { total = x.dur, splits = sp, from = x.from }
end

-- your run against an imported one: positive = you were slower
function RS.Diff(mine, imp)
    if type(mine) ~= "table" or type(imp) ~= "table" then return nil end
    local theirs = {}
    for _, b in ipairs(bossesOf(imp.inst)) do
        for _, s in ipairs(imp.splits or {}) do if s.npc == b[1] then theirs[b[2]] = s.t end end
    end
    local d = { finish = (tonumber(mine.dur) or 0) - (imp.dur or 0), bosses = {} }
    for _, s in ipairs(type(mine.splits) == "table" and mine.splits or {}) do
        local th = theirs[s.boss]
        if th then d.bosses[#d.bosses + 1] = { boss = s.boss, mine = s.t, theirs = th, delta = s.t - th } end
    end
    return d
end

local function signed(sec) return (sec < 0 and "-" or "+") .. mmss(math.abs(sec)) end
-- what the History page draws for a run: { from, head, bosses = { { boss, text } } } | nil
function RS.Rows(mine)
    local imp = type(mine) == "table" and RS.Compare(mine.inst)
    if not imp then return nil end
    local d = RS.Diff(mine, imp)
    local out = { from = imp.from, bosses = {} }
    out.head = string.format(L["Compared with %s: %s against %s (%s)"], imp.from, mmss(mine.dur), mmss(imp.dur), signed(d.finish))
    for _, b in ipairs(d.bosses) do out.bosses[#out.bosses + 1] = { boss = b.boss, text = string.format("%s  vs  %s  (%s)", mmss(b.mine), mmss(b.theirs), signed(b.delta)), delta = b.delta } end
    return out
end

---------------------------------------------------------------- John tools (F300): safe reads and settings only; copying and pasting stay with the player
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("runshare.list", { kind = "read", desc = "Imported runs of other players you compare against (newest first)",
        returns = "{ on, runs = { { inst, from, dur, deaths } } } (at most 5)",
        run = function()
            local out = {}
            for i, x in ipairs(imports()) do if i <= 5 then out[#out + 1] = { inst = x.inst, from = x.from, dur = x.dur, deaths = x.deaths } end end
            return { on = RS.Enabled(), runs = out }
        end })
    Tools.Register("runshare.compare", { kind = "read", desc = "Your newest run of a dungeon against the imported run it compares to",
        args = { inst = { type = "id", req = true } }, returns = "{ from, finish (seconds, + = slower), bosses } | false",
        run = function(a)
            local imp = RS.Compare(a.inst)
            local H = ns.History
            if not imp or not (H and H.Runs) then return false end
            for _, e in ipairs(H.Runs()) do
                if e.r.inst == a.inst then local d = RS.Diff(e.r, imp); return { from = imp.from, finish = d.finish, bosses = #d.bosses } end
            end
            return false
        end })
    Tools.Register("runshare.set_enabled", { kind = "action", desc = "Turn run sharing and run comparison on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) if ns.Settings and ns.Settings.Set then ns.Settings.Set("runShare", a.on) end; return true end })
    Tools.Register("runshare.forget", { kind = "action", desc = "Delete the imported runs of a dungeon (back to your own bests)",
        args = { inst = { type = "id", req = true } }, run = function(a) return RS.Delete(a.inst) end })
end

return RS
