-- TorporSim: own error log. Wraps the global error handler (always chains to the previous one), keeps only errors that mention
-- "TorporSim" (message or stack), deduped by message, newest 30 in TorporSimDB.errors. /tsim bug shows a copyable report.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local D = {}
ns.Diagnostics = D
D.MAX, D.CUT = 30, 800

local function wall() return (_G.time or os.time)() end
local function cut(s) return (tostring(s):sub(1, D.CUT)) end

-- extra (optional): fields kept on the entry, e.g. { module = "Rolls", trips = 1 } from the Governor's breaker (always kept)
function D.Record(msg, stack, extra)
    pcall(function()
        msg = tostring(msg)
        stack = stack and tostring(stack) or ""
        if not (extra or msg:find("TorporSim", 1, true) or stack:find("TorporSim", 1, true)) then return end
        if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
        local db = _G.TorporSimDB
        if type(db.errors) ~= "table" then db.errors = {} end
        local errs, now, m = db.errors, wall(), cut(msg)
        for i, e in ipairs(errs) do
            if e.msg == m then
                e.count = (tonumber(e.count) or 1) + 1; e.last = now
                for k, v in pairs(extra or {}) do e[k] = v end
                table.remove(errs, i); errs[#errs + 1] = e -- newest last
                return
            end
        end
        local e = { msg = m, stack = cut(stack), count = 1, first = now, last = now }
        for k, v in pairs(extra or {}) do e[k] = v end
        errs[#errs + 1] = e
        while #errs > D.MAX do table.remove(errs, 1) end
    end)
end

function D.Hook()
    if D.hooked or type(_G.geterrorhandler) ~= "function" or type(_G.seterrorhandler) ~= "function" then return end
    local ok, prev = pcall(_G.geterrorhandler)
    if not ok then return end
    D.hooked = true
    pcall(_G.seterrorhandler, function(msg, ...)
        local st
        if _G.debugstack then st = select(2, pcall(_G.debugstack, 2)) end
        D.Record(msg, st)
        if type(prev) == "function" then return prev(msg, ...) end
    end)
end

---------------------------------------------------------------- F164: addon memory / CPU lines
-- Every WoW call is guarded (pcall + type checks): Forever may miss an API or return nil/strings. Only folder names of LOADED
-- addons are listed (no titles, paths, account or character names); a name that is not a plain folder name is left out.
D.USAGE_TOP, D.USAGE_NAME_MAX, D.USAGE_REFRESH_GAP = 5, 48, 5
local function num(v) v = tonumber(v); if v and v == v and v >= 0 and v < math.huge then return v end end
-- KB -> "512 KB" below 1 MB, else "1.5 MB"; "?" when the value is missing (never %d: values are floats)
function D.FormatKB(kb)
    kb = num(kb)
    if not kb then return "?" end
    if kb < 1024 then return string.format("%.0f KB", kb) end
    return string.format("%.1f MB", kb / 1024)
end
function D.FormatMs(ms)
    ms = num(ms)
    return ms and string.format("%.1f ms", ms) or "?"
end
local function api(name) -- C_AddOns first, classic global second
    local c = type(_G.C_AddOns) == "table" and _G.C_AddOns[name]
    if type(c) == "function" then return c end
    local g = _G[name]
    return type(g) == "function" and g or nil
end
local function callp(f, ...) if f then local ok, a, b = pcall(f, ...); if ok then return a, b end end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and select(2, pcall(f)) and true or false end
-- loaded addon folder names, safe to share
function D.LoadedAddons()
    local out, n = {}, tonumber((callp(api("GetNumAddOns")))) or 0
    local info, loaded = api("GetAddOnInfo"), api("IsAddOnLoaded")
    for i = 1, math.min(n, 1000) do
        local name = callp(info, i)
        if type(name) == "table" then name = name.name end
        if type(name) == "string" and #name <= D.USAGE_NAME_MAX and name:match("^[%w_%-%.]+$") and callp(loaded, name) then out[#out + 1] = name end
    end
    return out
end
local function profiling()
    local v = callp(_G.GetCVar, "scriptProfile")
    return v == "1" or v == 1 or v == true
end
-- opts.top = how many other addons beside TorporSim. Refreshes memory (never in combat, at most every few seconds) and, with the
-- scriptProfile CVar already on, CPU; never changes the CVar. -> { "Addon memory: ...", "Addon CPU: ..." }
function D.AddonLines(opts)
    local top = math.max(0, math.min(tonumber(opts and opts.top) or D.USAGE_TOP, 20))
    local names = D.LoadedAddons()
    local t = tonumber((callp(_G.GetTime)))
    local combat = inCombat()
    if not combat and not (t and D.usageAt and t - D.usageAt < D.USAGE_REFRESH_GAP) then
        callp(api("UpdateAddOnMemoryUsage"))
        D.usageAt = t
    end
    local cpuOn = profiling()
    if cpuOn and not combat then callp(api("UpdateAddOnCPUUsage")) end
    local getMem, getCpu = api("GetAddOnMemoryUsage"), api("GetAddOnCPUUsage")
    local function line(label, getter, fmt)
        local rows = {}
        for _, n in ipairs(names) do if n ~= "TorporSim" then rows[#rows + 1] = { n = n, v = num(callp(getter, n)) } end end
        table.sort(rows, function(a, b) if (a.v or -1) ~= (b.v or -1) then return (a.v or -1) > (b.v or -1) end return a.n < b.n end)
        local parts = { "TorporSim " .. fmt(callp(getter, "TorporSim")) }
        for i = 1, math.min(top, #rows) do if rows[i].v then parts[#parts + 1] = rows[i].n .. " " .. fmt(rows[i].v) end end
        return label .. parts[1] .. (#parts > 1 and "; " .. table.concat(parts, ", ", 2) or "")
    end
    local out = { line("Addon memory: ", getMem, D.FormatKB) }
    out[2] = cpuOn and line("Addon CPU: ", getCpu, D.FormatMs) or "Addon CPU: CPU profiling off"
    return out
end

function D.Report()
    local out, build, locale = {}, "?", "?"
    pcall(function() local v, b = _G.GetBuildInfo(); build = tostring(v) .. " (" .. tostring(b) .. ")" end)
    pcall(function() locale = tostring(_G.GetLocale()) end)
    local ver = ns.Comm and ns.Comm.Version and select(2, pcall(ns.Comm.Version)) or "?"
    out[#out + 1] = "TorporSim " .. tostring(ver)
    out[#out + 1] = "Client " .. build .. ", locale " .. locale
    local G = ns.Governor
    local paused = G and G.Paused and G.Paused() or {}
    if #paused > 0 then -- Governor.lua's circuit breaker: parts switched off after repeated errors, retried later
        out[#out + 1] = string.format("\n%d part%s paused after errors:", #paused, #paused == 1 and "" or "s")
        for _, p in ipairs(paused) do
            local ago = math.max(0, (tonumber(_G.GetTime and _G.GetTime()) or 0) - (p.openedAt or 0))
            out[#out + 1] = string.format("  %s: %s, %d trip%s, %.0f s ago - %s", p.name, p.state == "open" and "paused" or "retrying",
                p.trips or 0, p.trips == 1 and "" or "s", ago, tostring(p.lastErr or ""))
        end
    end
    if ns.Secrets and ns.Secrets.DumpLines then -- the secret-value readers' last self-test (F295)
        local ok, lines = pcall(ns.Secrets.DumpLines)
        if ok then for _, l in ipairs(lines) do out[#out + 1] = l end end
    end
    if ns.Stats and ns.Stats.Api then -- F348: the statistics APIs (not in the API ledger) and whether StatsData matches this build
        local ok, api, checked = pcall(ns.Stats.Api)
        if ok then
            local miss = {}
            for _, k in ipairs(ns.Stats.API) do if api[k] ~= "function" then miss[#miss + 1] = k .. " missing" end end
            out[#out + 1] = "Statistics API: " .. (#miss == 0 and "all " .. #ns.Stats.API .. " present" or table.concat(miss, ", "))
                .. "; data " .. (checked and "checked for this build" or "not checked for this build")
        end
    end
    local okU, usage = pcall(D.AddonLines) -- F164: one memory refresh per report
    if okU then for _, l in ipairs(usage) do out[#out + 1] = l end end
    local errs = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.errors
    if type(errs) ~= "table" or #errs == 0 then out[#out + 1] = "No TorporSim errors recorded."; return table.concat(out, "\n") end
    out[#out + 1] = #errs .. " error(s), newest first:"
    for i = #errs, 1, -1 do
        local e = errs[i]
        out[#out + 1] = string.format("\n[%dx, first %s, last %s]\n%s", tonumber(e.count) or 1, tostring(e.first), tostring(e.last), tostring(e.msg))
        if e.stack and e.stack ~= "" then out[#out + 1] = tostring(e.stack) end
    end
    return table.concat(out, "\n")
end

-- the one muted Settings line: "N parts paused after errors (/tsim bug)", nil when nothing is paused
function D.PausedLine()
    local G = ns.Governor
    local n = G and G.Paused and #G.Paused() or 0
    if n == 0 then return nil end
    return string.format("%d part%s paused after errors (/tsim bug)", n, n == 1 and "" or "s")
end

function D.Command(rest)
    pcall(function()
        if (rest or ""):lower() == "clear" then
            if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.errors = {} end
            return print("TorporSim: error log cleared")
        end
        if ns.UI and ns.UI.Show then ns.UI.Show(D.Report(), "TorporSim bug report") else print(D.Report()) end
    end)
end

D.Hook()

-- "<addon> has been blocked from an action only available to the Blizzard UI": the game names the function in the event; log it
-- (any addon, so a shared cause shows up) and say it once per function, so the popup can be traced to a line
D.blocked = {}
function D.OnBlocked(event, addon, func)
    local key = tostring(addon) .. ":" .. tostring(func)
    if D.blocked[key] then return end
    D.blocked[key] = true
    local st = type(_G.debugstack) == "function" and _G.debugstack(3) or ""
    D.Record("TorporSim saw " .. tostring(event) .. ": " .. tostring(addon) .. " called " .. tostring(func), st)
    print(string.format("|cffff6060TorporSim: %s was blocked calling %s|r (/tsim bug for details)", tostring(addon), tostring(func)))
end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        for _, e in ipairs({ "ADDON_ACTION_BLOCKED", "ADDON_ACTION_FORBIDDEN" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a, fn) pcall(D.OnBlocked, e, a, fn) end)
    end
end

---------------------------------------------------------------- F234: /tsim itemprobe (dev tool)
-- The client has a row for every Classic item, but the server only sends Forever's; an unsent item shows a placeholder and an
-- endless tooltip. Ask for every journal item in batches of 50, wait up to 5 s per batch for ITEM_DATA_LOAD_RESULT (an item still
-- unanswered then counts as loaded if it has a name), and save TorporSimDB.itemProbe = {build, at, loaded, refused} for a tools
-- script ("not in Forever yet"). Each wait is registered before its request: the result can fire inside the request.
D.PROBE_BATCH, D.PROBE_WAIT, D.PROBE_MAX = 50, 5, 20000
local function sortedIds(list)
    local seen, out = {}, {}
    for _, id in ipairs(list or {}) do
        id = tonumber(id)
        if id and id >= 1 and id < 2 ^ 31 and id == math.floor(id) and not seen[id] and #out < D.PROBE_MAX then seen[id] = true; out[#out + 1] = id end
    end
    table.sort(out)
    return out
end
-- the item ids of the guild journal (TorporSim_Guild: inst -> bosses -> loot)
function D.JournalItemIDs(d)
    local ids = {}
    for _, inst in ipairs(type(d) == "table" and type(d.inst) == "table" and d.inst or {}) do
        for _, b in ipairs(type(inst.b) == "table" and inst.b or {}) do
            for _, l in ipairs(type(b.l) == "table" and b.l or {}) do if type(l) == "table" then ids[#ids + 1] = l.id end end
        end
    end
    return sortedIds(ids)
end
local function finish(p)
    local bi = { pcall(_G.GetBuildInfo or function() end) }
    local build = bi[1] and bi[2] and (tostring(bi[2]) .. (bi[3] and ("." .. tostring(bi[3])) or "")) or "?"
    if type(_G.TorporSimDB) == "table" then _G.TorporSimDB.itemProbe = { build = build, at = wall(), loaded = p.loaded, refused = p.refused } end
    D.probe = nil
    print(string.format("TorporSim: item probe done (build %s): %d sent by the server, %d not", build, #p.loaded, #p.refused))
end
local function closeBatch(p)
    if D.probe ~= p then return end
    local names = _G.C_Item and _G.C_Item.GetItemNameByID
    local left = {}
    for id in pairs(p.wait) do left[#left + 1] = id end
    table.sort(left)
    for _, id in ipairs(left) do
        local ok, n = pcall(names or function() end, id)
        local list = (ok and type(n) == "string" and n ~= "") and p.loaded or p.refused
        list[#list + 1] = id
    end
    p.wait = {}
    D.ProbeNext(p)
end
function D.ProbeNext(p)
    if D.probe ~= p then return end
    if p.i > #p.ids then return finish(p) end
    p.batch = (p.batch or 0) + 1
    local b, req = p.batch, _G.C_Item and _G.C_Item.RequestLoadItemDataByID
    local chunk = {}
    for k = p.i, math.min(#p.ids, p.i + D.PROBE_BATCH - 1) do chunk[#chunk + 1] = p.ids[k]; p.wait[p.ids[k]] = true end -- register first
    p.i = p.i + #chunk
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(D.PROBE_WAIT, function() if p.batch == b then closeBatch(p) end end) end
    for _, id in ipairs(chunk) do if D.probe == p and p.batch == b then pcall(req or function() end, id) end end
end
function D.OnItemLoaded(id, success)
    local p = D.probe
    id = tonumber(id)
    if not (p and id and p.wait[id]) then return end
    p.wait[id] = nil
    local list = success and p.loaded or p.refused
    list[#list + 1] = id
    if next(p.wait) == nil then closeBatch(p) end
end
function D.ItemProbe(ids)
    local p = { ids = sortedIds(ids), i = 1, wait = {}, loaded = {}, refused = {} }
    D.probe = p
    print(string.format("TorporSim: item probe of %d items, %d per batch (up to %d s each)", #p.ids, D.PROBE_BATCH, D.PROBE_WAIT))
    D.ProbeNext(p)
    return #p.ids
end
function D.ItemProbeCommand()
    if _G.InCombatLockdown and _G.InCombatLockdown() then return print("TorporSim: not in combat") end
    local GD = ns.GD
    local d = GD and GD.Installed and GD.Installed() and GD.Data() or nil
    if not d then return print("TorporSim: item probe needs TorporSim_Guild (the journal's item list)") end
    D.ItemProbe(D.JournalItemIDs(d))
end
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        pcall(f.RegisterEvent, f, "ITEM_DATA_LOAD_RESULT")
        f:SetScript("OnEvent", function(_, _, id, success) if D.probe then pcall(D.OnItemLoaded, id, success) end end)
    end
end
---------------------------------------------------------------- F199: /tsim probe threat (spec naowh-threat-meter.md s11)
-- For the owner: target a mob (or the tank) and run it before a pull; it reads for 10 s, once a second, every group unit against the
-- target (and boss1), logging per return plain value | "secret" | nil, the restriction state per Enum.AddOnRestrictionType, the
-- threat events (arg secret?, fires per second), the mob checks of a friendly target and the shapeshift form. Saved in
-- TorporSimDB.diagnostics.threat (newest D.THREAT_MAX); /reload writes it to disk for the paste.
D.THREAT_MAX, D.THREAT_SECS = 300, 10
local function pv(v)
    local f = _G.issecretvalue
    if f and f(v) then return "secret" end
    local t = type(v)
    if t == "number" or t == "boolean" or t == "string" then return v end
    return nil
end
local function restrictions()
    local R, E, out = _G.C_RestrictedActions, _G.Enum and _G.Enum.AddOnRestrictionType, {}
    if not (R and type(R.GetAddOnRestrictionState) == "function" and type(E) == "table") then return { api = "missing" } end
    for k, t in pairs(E) do local ok, st = pcall(R.GetAddOnRestrictionState, t); out[tostring(k)] = ok and pv(st) or "error" end
    return out
end
-- one read of unit vs mob -> record
function D.ThreatProbeOnce(unit, mob)
    local rec = { t = wall(), unit = unit, mob = mob, restrict = restrictions() }
    local ok, tank, status, scaled, raw, val = pcall(_G.UnitDetailedThreatSituation or error, unit, mob)
    if not ok then rec.err = cut(tank); return rec end
    rec.tank, rec.status, rec.scaled, rec.raw, rec.val = pv(tank), pv(status), pv(scaled), pv(raw), pv(val)
    local ok2, s2 = pcall(_G.UnitThreatSituation or error, unit, mob)
    rec.situation = ok2 and pv(s2) or "error"
    return rec
end
function D.ThreatProbeLog(rec)
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local db = _G.TorporSimDB
    db.diagnostics = type(db.diagnostics) == "table" and db.diagnostics or {}
    local log = type(db.diagnostics.threat) == "table" and db.diagnostics.threat or {}
    db.diagnostics.threat = log
    log[#log + 1] = rec
    while #log > D.THREAT_MAX do table.remove(log, 1) end
end
local function call1(f, ...) if type(f) ~= "function" then return "missing" end local ok, v = pcall(f, ...); return ok and pv(v) or "error" end
local function probeUnits()
    local u = { "player", "pet" }
    local n = tonumber(pv(call1(_G.GetNumGroupMembers))) or 0
    local raid = call1(_G.IsInRaid) == true
    for i = 1, raid and n or math.max(0, n - 1) do u[#u + 1] = (raid and "raid" or "party") .. i; u[#u + 1] = (raid and "raidpet" or "partypet") .. i end
    return u
end
local tev -- the threat-event counter frame of a running probe
function D.ThreatProbe()
    if D.threatProbe then print("TorporSim: threat probe already running"); return false end
    local p = { left = D.THREAT_SECS, events = {} }
    D.threatProbe = p
    local enum = {}
    for k, v in pairs(_G.Enum and type(_G.Enum.AddOnRestrictionType) == "table" and _G.Enum.AddOnRestrictionType or {}) do enum[tostring(k)] = pv(v) end
    local forms = {}
    for i = 1, tonumber(pv(call1(_G.GetNumShapeshiftForms))) or 0 do
        local ok, _, active, castable, spell = pcall(_G.GetShapeshiftFormInfo, i)
        forms[#forms + 1] = ok and { i = i, active = pv(active), castable = pv(castable), spell = pv(spell) } or { i = i, err = true }
    end
    D.ThreatProbeLog({ t = wall(), kind = "start", enum = enum, formID = call1(_G.GetShapeshiftFormID), forms = forms,
        combat = call1(_G.InCombatLockdown), situationNoMob = call1(_G.UnitThreatSituation, "player") })
    if not tev and type(_G.CreateFrame) == "function" then
        local ok, f = pcall(_G.CreateFrame, "Frame")
        if ok and f then
            tev = f
            f:SetScript("OnEvent", function(_, e, unit)
                local q = D.threatProbe
                if not q then return end
                local sec = _G.issecretvalue and _G.issecretvalue(unit) or false
                local key = e .. ":" .. (sec and "secret" or tostring(unit))
                q.events[key] = (q.events[key] or 0) + 1
            end)
        end
    end
    if tev then for _, e in ipairs({ "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" }) do pcall(tev.RegisterEvent, tev, e) end end
    local function tick()
        if D.threatProbe ~= p then return end
        local mobs = { "target" }
        if call1(_G.UnitExists, "boss1") == true then mobs[2] = "boss1" end
        for _, mob in ipairs(mobs) do
            for _, u in ipairs(probeUnits()) do
                if call1(_G.UnitExists, u) == true then D.ThreatProbeLog(D.ThreatProbeOnce(u, mob)) end
            end
        end
        D.ThreatProbeLog({ t = wall(), kind = "mob", combat = call1(_G.InCombatLockdown), isUnitTarget = call1(_G.UnitIsUnit, "target", "target"),
            ttExists = call1(_G.UnitExists, "targettarget"), ttAttack = call1(_G.UnitCanAttack, "player", "targettarget"),
            ttCombat = call1(_G.UnitAffectingCombat, "targettarget"), situation = call1(_G.UnitThreatSituation, "player", "target") })
        p.left = p.left - 1
        if p.left > 0 and _G.C_Timer and _G.C_Timer.After then return _G.C_Timer.After(1, tick) end
        if tev then pcall(tev.UnregisterAllEvents, tev) end
        local ev = {}
        for k, n in pairs(p.events) do ev[k] = n / D.THREAT_SECS end -- fires per second
        D.ThreatProbeLog({ t = wall(), kind = "end", eventsPerSec = ev })
        D.threatProbe = nil
        print("TorporSim: threat probe done; /reload saves it (TorporSimDB.diagnostics.threat)")
    end
    print(string.format("TorporSim: threat probe for %d s (hit the mob now)", D.THREAT_SECS))
    tick()
    return true
end

return D
