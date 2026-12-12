-- TorporSim: /tsim session. This login's time played, XP (rate, time to level, rested %), levels, quests, kills, gold, loot (uncommon+),
-- deaths in a small movable panel; per-character records ("New record!"); a parent timer (/tsim session 30); lastSession + a 60-entry
-- history (sessions >= 2 min, {start, durationS, xp}) in TorporSimCharDB.session, exported by Progress.lua. Every client call under pcall.
-- F057: gold comes from ns.Ledger (own-character mail is a transfer), plus gold/hour (mailbox money left out), burn and the next
-- gold goal's countdown; lastSession.goldCopper is the net (may be negative), spentCopper the spending, perHourCopper the gold/hour.
-- F090 (spec naowh-xp-and-rep): kills to level (Azeroth mob XP = 5 x level + 45, doubled while rested lasts; none from level 60: Outland mobs pay differently), XP by source (kills from the
-- XP chat line, quests from the hand-in, the rest "other"), XP of completed quests not yet handed in, per-level splits
-- (TorporSimDB.ding_times[guid][level] = played seconds at the ding, TorporSimCharDB.levels[n] = seconds level n took), and a hunter
-- pet XP line that only exists where GetPetExperience does (probe; absent = no row).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Session = S

local HIST, LOOTCAP, MINHIST, MINXPH = 60, 20, 120, 300
local QUAL = { ["1eff00"] = 2, ["0070dd"] = 3, ["a335ee"] = 4, ["ff8000"] = 5 }
local st -- the running session

local function now() return (_G.time or os.time)() end
local function call(name, ...)
    local f = _G[name]
    if type(f) ~= "function" then return nil end
    local ok, a = pcall(f, ...)
    if ok then return a end
end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end
local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.session) ~= "table" then d.session = {} end
    d.session.records = type(d.session.records) == "table" and d.session.records or {}
    return d.session
end

local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end

-- F090: mob XP of your own level, a game fact (5 x level + 45)
function S.MobXP(level) level = num(level); return level and level > 0 and 5 * level + 45 or nil end
-- kills of a level-`level` mob to earn `remaining` XP; while `rested` XP lasts each kill pays double
function S.KillsToLevel(level, remaining, rested)
    local base = num(level) and level < 60 and S.MobXP(level) -- Azeroth mobs only; Outland pays more and we hold no zone data
    remaining = num(remaining)
    if not base or not remaining then return nil end
    if remaining <= 0 then return 0 end
    rested = math.max(0, num(rested) or 0)
    local k1 = math.floor(rested / base) -- kills that earn the full bonus
    local boosted = 2 * base * k1
    if remaining <= boosted then return math.ceil(remaining / (2 * base)) end
    return k1 + math.ceil((remaining - boosted) / base)
end

-- XP of completed quests not yet handed in, XP of the open ones (hidden entries skipped) -> done, open | nil when the API is absent
local qc
function S.QuestXP()
    if qc and now() - qc.at < 5 then return qc.done, qc.open end
    local d, o = S.QuestXPScan()
    if d then qc = { at = now(), done = d, open = o } end
    return d, o
end
function S.QuestXPScan()
    local Q = _G.C_QuestLog
    if type(Q) ~= "table" or type(Q.GetNumQuestLogEntries) ~= "function" or type(Q.GetQuestIDForLogIndex) ~= "function"
        or type(Q.IsComplete) ~= "function" or type(Q.GetQuestLogRewardXP) ~= "function" then return nil end
    local ok, n = pcall(Q.GetNumQuestLogEntries)
    if not ok or not num(n) then return nil end
    local done, open = 0, 0
    for i = 1, n do
        local _, id = pcall(Q.GetQuestIDForLogIndex, i)
        id = num(id)
        if id and id > 0 then
            local hidden = type(Q.IsQuestFlaggedHidden) == "function" and select(2, pcall(Q.IsQuestFlaggedHidden, id))
            if not hidden then
                local xp = num(select(2, pcall(Q.GetQuestLogRewardXP, id))) or 0
                if select(2, pcall(Q.IsComplete, id)) then done = done + xp else open = open + xp end
            end
        end
    end
    return done, open
end

-- hunter pet XP by pet GUID; nil when the pet APIs are absent, no pet, or the pet is maxed (max 0)
function S.PetXP()
    if type(_G.GetPetExperience) ~= "function" then return nil end
    if type(_G.HasPetUI) == "function" and not call("HasPetUI") then return nil end
    local ok, cur, max = pcall(_G.GetPetExperience)
    cur, max = ok and num(cur), ok and num(max)
    if not (cur and max and max > 0) then return nil end
    local guid = call("UnitGUID", "pet")
    local p = { cur = cur, max = max, guid = guid, gain = 0 }
    if st and type(guid) == "string" then
        st.pets = st.pets or {}
        local r = st.pets[guid]
        if not r then r = { first = cur, last = cur, lastMax = max, gain = 0 }; st.pets[guid] = r end
        r.gain = r.gain + (cur >= r.last and cur - r.last or math.max(0, r.lastMax - r.last) + cur) -- a pet level-up wraps the bar
        r.last, r.lastMax = cur, max
        p.gain = r.gain
    end
    return p
end

local function dingDB()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.ding_times) ~= "table" then d.ding_times = {} end
    return d.ding_times
end
local function charDB()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.levels) ~= "table" then d.levels = {} end
    return d
end
-- the split of level `level` (ding L-1 to ding L) for guid (default: this character) against the fastest of the other characters
-- -> { mine, best, slower } | nil
function S.SplitCompare(level, guid)
    level = num(level)
    guid = guid or call("UnitGUID", "player")
    local all = dingDB()
    local function split(g)
        local t = all[g]
        if type(t) ~= "table" then return nil end
        local a, b = num(t[level]), num(t[level - 1])
        return a and b and a > b and a - b or nil
    end
    local mine = level and split(guid)
    if not mine then return nil end
    local best = mine
    for g in pairs(all) do
        if g ~= guid then local v = split(g); if v and v < best then best = v end end
    end
    return { mine = mine, best = best, slower = mine > best }
end
-- quiet /played request (Alts mutes the chat lines); the answer arrives as TIME_PLAYED_MSG
function S.RequestPlayed() local A = ns.Alts; if A and A.RequestPlayed then return A.RequestPlayed() end end
local function onPlayed(total, lvlTime)
    total, lvlTime = num(total), num(lvlTime)
    if not total then return end
    local guid = call("UnitGUID", "player")
    local d = st and st.dingLevel
    local L = d and now() - d.at <= 30 and d.level -- an answer older than ~30 s is not this ding's
    if d then st.dingLevel = nil end
    if L and type(guid) == "string" then
        local t = dingDB()
        t[guid] = type(t[guid]) == "table" and t[guid] or {}
        local prev = num(t[guid][L - 1])
        local took = prev and total > prev and total - prev
        if not took and st.base then took = st.base.lvl + (now() - st.base.at) - (lvlTime or 0) end
        t[guid][L] = total
        if took and took > 0 and L > 1 then charDB().levels[L - 1] = math.floor(took + 0.5) end
        if ns.LevelUp and ns.LevelUp.Refresh then pcall(ns.LevelUp.Refresh, L) end
    end
    if lvlTime then st = st or S.Begin(); st.base = { lvl = lvlTime, at = now() } end
end

function S.Begin()
    local cur = tonumber(call("UnitXP", "player")) or 0
    st = { start = now(), xp = 0, lastXP = cur, lastMax = tonumber(call("UnitXPMax", "player")) or 0, levels = 0, quests = 0, kills = 0,
        gain = 0, spent = 0, loot = {}, lootN = 0, deaths = 0, src = { kill = 0, quest = 0 }, money = tonumber(call("GetMoney")), announced = {} }
    return st
end

function S.Stats()
    if not st then return nil end
    local dur = math.max(0, now() - st.start)
    local r = { dur = dur, xp = st.xp, levels = st.levels, quests = st.quests, kills = st.kills, gain = st.gain, spent = st.spent,
        net = st.gain - st.spent, loot = #st.loot, deaths = st.deaths }
    if dur >= 60 and st.xp > 0 then r.xph = math.floor(st.xp / dur * 3600) end -- blank until the first XP gain
    r.src = { kill = st.src.kill, quest = st.src.quest, other = math.max(0, st.xp - st.src.kill - st.src.quest) }
    -- F057: gold from the ledger when loaded (gold between your own characters is a transfer, not income); gold/hour leaves
    -- mailbox money out, burn = spending per hour
    local G = ns.Ledger
    local p
    if G and G.Pace and G.Me and G.DB then
        -- ponytail: Tick reads Stats a few times a second; one scan per 5 s or new money event is enough
        local key = math.floor(now() / 5) .. ":" .. #G.DB().ev
        if st.paceKey ~= key then st.paceKey, st.paceVal = key, select(2, pcall(G.Pace, st.start, now(), G.Me(), true)) end
        p = st.paceVal
    end
    if type(p) == "table" then r.gain, r.spent, r.net, r.gph, r.burn, r.pace = p.inSum, p.outSum, p.net, p.perHour, p.burnHour, p end
    local cur, max = tonumber(call("UnitXP", "player")), tonumber(call("UnitXPMax", "player"))
    if cur and max and max > 0 then
        r.pct = math.floor(cur / max * 100)
        if r.xph and r.xph > 0 then r.ttl = math.floor((max - cur) / r.xph * 3600) end
        local rest = tonumber(call("GetXPExhaustion"))
        if rest then r.rested = math.floor(rest / max * 100) end
        local lvl = num(call("UnitLevel", "player"))
        if lvl and max > cur then r.kills2lvl = S.KillsToLevel(lvl, max - cur, rest) end
        local done = S.QuestXP()
        if done and done > 0 then r.questDone, r.questDonePct = done, math.floor(done / max * 100) end
    end
    return r
end

local function hm(sec)
    if sec >= 3600 then return string.format("%.0fh%02.0fm", math.floor(sec / 3600), math.floor(sec % 3600 / 60)) end
    return string.format("%.0fm", math.floor(sec / 60))
end
local function gold(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or tostring(c) end -- the coin colours

function S.Text()
    local r = S.Stats()
    if not r then return "No session yet" end
    local l = { "Played " .. hm(r.dur) }
    if st.afk then l[#l + 1] = "AFK (family): away " .. hm(math.max(0, now() - st.afk.t)) end
    l[#l + 1] = "XP " .. r.xp .. (r.xph and (" (" .. r.xph .. "/h)") or "") .. (r.levels > 0 and (", +" .. r.levels .. " lvl") or "")
    if r.ttl then l[#l + 1] = "Next level in ~" .. hm(r.ttl) end
    if r.rested then l[#l + 1] = "Rested " .. r.rested .. "% of level" end
    if r.kills2lvl then l[#l + 1] = "~" .. r.kills2lvl .. " kills to level (Azeroth mobs)" end
    if r.questDone then l[#l + 1] = "Quests ready to hand in: +" .. r.questDone .. " XP (" .. r.questDonePct .. "% of level)" end
    if r.xp > 0 then l[#l + 1] = string.format("XP by source: kills %.0f, quests %.0f, other %.0f", r.src.kill, r.src.quest, r.src.other) end
    local pet = S.PetXP()
    if pet then l[#l + 1] = string.format("Pet XP %.0f/%.0f", pet.cur, pet.max) .. (pet.gain > 0 and string.format(" (+%.0f)", pet.gain) or "") end
    l[#l + 1] = string.format("Quests %.0f  Kills %.0f  Deaths %.0f", r.quests, r.kills, r.deaths)
    l[#l + 1] = "Gold +" .. gold(r.gain) .. " / -" .. gold(r.spent) .. "  Loot " .. r.loot
    if r.gph then l[#l + 1] = "Gold/h " .. (r.gph < 0 and "-" or "") .. gold(math.abs(r.gph)) .. "  burn " .. gold(r.burn or 0) .. "/h" end
    local g = S.Goal(r)
    if g then l[#l + 1] = "Goal: " .. g.label .. (g.eta and (" in ~" .. hm(g.eta)) or (", " .. gold(g.toGo) .. " to go")) end
    local fl = ns.Fights and ns.Fights.Text()
    if fl and fl ~= "" then l[#l + 1] = fl end
    local tl = S.TimerLeft()
    if tl then l[#l + 1] = "Timer: " .. hm(math.max(0, tl)) .. " left" end
    return table.concat(l, "\n")
end

-- F057: the next unmet gold goal and its countdown at this session's pace, read at most once a minute (Butler reads trainer data)
function S.Goal(r)
    local G = ns.Ledger
    if not (st and r and r.pace and G and G.NextGoal) then return nil end
    if not st.goalAt or now() - st.goalAt >= 60 then
        local ok, g = pcall(G.NextGoal, r.pace)
        st.goal, st.goalAt = ok and g or nil, now()
    elseif st.goal then st.goal.eta = G.GoalEta(st.goal.toGo, r.pace) end
    return st.goal
end

-- records: announce once per kind per session when a stored (non-zero) record is beaten; first value is stored silently
function S.CheckRecords()
    local r = S.Stats()
    if not r then return end
    local rec = db().records
    local function try(kind, v, label)
        if not v or v <= 0 then return end
        local old = rec[kind]
        if old and v > old then
            rec[kind] = v
            if not st.announced[kind] then st.announced[kind] = true; say("New record! " .. label .. ": " .. v) end
        elseif not old then rec[kind] = v end
    end
    if r.dur >= MINXPH then try("xph", r.xph, "best XP/hour") end
    try("gold", r.gain, "most gold in a session (copper)")
    try("longest", r.dur, "longest session (seconds)")
end

function S.Last()
    local r = S.Stats()
    if not r or r.dur < 60 then return nil end
    local loot = {}
    for i = 1, math.min(#st.loot, LOOTCAP) do loot[i] = { id = st.loot[i].id, q = st.loot[i].q } end
    return { start = st.start, durationS = r.dur, xp = r.xp, levels = r.levels, quests = r.quests, kills = r.kills, goldCopper = r.net, spentCopper = r.spent, perHourCopper = r.gph, loot = loot, deaths = r.deaths }
end

function S.Finish()
    if not st or st.finished then return end
    st.finished = true
    S.CheckRecords()
    local d = db()
    d.last = S.Last()
    local r = S.Stats()
    if r.dur >= MINHIST then
        d.history = type(d.history) == "table" and d.history or {}
        d.history[#d.history + 1] = { start = st.start, durationS = r.dur, xp = r.xp }
        while #d.history > HIST do table.remove(d.history, 1) end
    end
end

function S.History() local h = db().history; return (type(h) == "table" and #h > 0) and h or nil end
function S.LastSession() local l = db().last; return type(l) == "table" and l or nil end

---------------------------------------------------------------- Farm run (F058 / F384): open-world kills, loot and value, run clock
-- TorporSimCharDB.farmRun = { secs (played), segAt (segment start, nil while paused), paused, resume, kills, coin, value, items = {[id] = n},
--   mobs = {[name] = {k, i}}, series (gold/hour, 1/min, max 240), zone, lastLoot, est }; TorporSimDB.farmRuns = last 60 recaps
-- {at, day, secs, value, coin, kills, zone}. Only loot inside the clock counts; a run under 2 minutes writes no recap; the gold/hour
-- shows after 5 minutes; "usual" = the median gold/hour of the last runs in that zone (3+ runs). Kept between logins (the offline time
-- is not run time). Farm focus: the Governor holds toasts while the clock runs (Governor.FarmFocus).
local FARM_MIN_SHOW, FARM_MIN_RECAP, FARM_IDLE, FARM_RUNS, FARM_SERIES, FARM_PACE_RUNS = 300, 120, 600, 60, 240, 3
local function acct()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    return _G.TorporSimDB
end
local function farmRun() local c = _G.TorporSimCharDB; return type(c) == "table" and type(c.farmRun) == "table" and c.farmRun or nil end
local function setFarmRun(r) if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end _G.TorporSimCharDB.farmRun = r end
local function focus(on)
    local G = ns.Governor
    if G and G.FarmFocus then pcall(G.FarmFocus, on) end
end
local function farmSecs(r, t) return (r.secs or 0) + (r.segAt and math.max(0, (t or now()) - r.segAt) or 0) end
function S.FarmRuns() local d = acct(); d.farmRuns = type(d.farmRuns) == "table" and d.farmRuns or {}; return d.farmRuns end

function S.FarmStart()
    if farmRun() then return farmRun() end
    local r = { secs = 0, segAt = now(), lastLoot = now(), kills = 0, coin = 0, value = 0, items = {}, mobs = {}, series = {}, zone = call("GetRealZoneText") or call("GetZoneText") }
    setFarmRun(r); focus(true)
    return r
end
function S.FarmPause()
    local r = farmRun()
    if not (r and r.segAt) then return false end
    r.secs, r.segAt = farmSecs(r), nil
    focus(false)
    return true
end
function S.FarmResume()
    local r = farmRun()
    if not r or r.segAt then return false end
    r.segAt, r.resume, r.lastLoot = now(), nil, now() -- the idle clock starts again: a pause is not idle time
    focus(true)
    return true
end
function S.FarmRunning() local r = farmRun(); return r and r.segAt ~= nil or false end

-- one loot window: out.mobs[name] = {k, c (copper), i = {[itemId] = n}}; F.RunValue(out) -> copper value (coin + items), items unpriced
function S.FarmLoot(out, F)
    if not (out and out.mobs) then return false end
    local inst = call("IsInInstance")
    if inst then return false end -- instances: the dungeon timer and run card are the place for those
    local cfg = ns.Settings
    local r = farmRun()
    if not r then
        if cfg and cfg.Get and cfg.Get("farmAuto") == false then return false end
        r = S.FarmStart()
    end
    if not r.segAt then return false end
    local v, unpriced = 0, 0
    if F and F.RunValue then v, unpriced = F.RunValue(out) end
    r.value = r.value + (tonumber(v) or 0)
    if (tonumber(unpriced) or 0) > 0 then r.est = true end
    for name, m in pairs(out.mobs) do
        r.kills = r.kills + (m.k or 0); r.coin = r.coin + (m.c or 0)
        local mob = r.mobs[name]
        if not mob then mob = { k = 0, i = {} }; r.mobs[name] = mob end
        mob.k = mob.k + (m.k or 0)
        for id, n in pairs(m.i or {}) do mob.i[id] = (mob.i[id] or 0) + n; r.items[id] = (r.items[id] or 0) + n end
    end
    r.lastLoot = now()
    return true
end

local function median(l)
    table.sort(l)
    local n = #l
    if n == 0 then return nil end
    return n % 2 == 1 and l[(n + 1) / 2] or (l[n / 2] + l[n / 2 + 1]) / 2
end
local function usual(zone)
    local l = {}
    for _, x in ipairs(S.FarmRuns()) do
        if x.zone == zone and (x.secs or 0) > 0 then l[#l + 1] = x.value / x.secs * 3600 end
    end
    if #l < FARM_PACE_RUNS then return nil end
    return median(l)
end

-- the live numbers for the Farm page; nil without a run
function S.FarmStats(F)
    local r = farmRun()
    if not r then return nil end
    local secs = farmSecs(r)
    local o = { secs = secs, kills = r.kills, coin = r.coin, value = r.value, zone = r.zone, running = r.segAt ~= nil, est = r.est, items = r.items,
        series = r.series }
    if secs >= FARM_MIN_SHOW then o.gph = r.value / secs * 3600 end
    o.usual = usual(r.zone)
    if o.gph and o.usual and o.usual > 0 then o.paceDelta = o.gph / o.usual - 1 end
    local own = F and F.Own and F.Own() or {}
    o.cards = {}
    for name, m in pairs(r.mobs) do
        local total = own[name] and own[name].k or m.k
        local items = {}
        for id, n in pairs(m.i) do items[#items + 1] = { id = id, n = n } end
        table.sort(items, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.id < b.id end)
        o.cards[#o.cards + 1] = { name = name, runKills = m.k, total = total, frac = math.min(1, total / ((F and F.OWN_MIN) or 20)), items = items }
    end
    table.sort(o.cards, function(a, b) if a.runKills ~= b.runKills then return a.runKills > b.runKills end return a.name < b.name end)
    -- F395: the grind lead ("Next: <mob>" / "Move on: <mob>") from the mob you killed most this run; a failure leaves the strip as it was
    local Wh = ns.Where
    if Wh and Wh.GrindLeadNow then
        local ok, lead = pcall(Wh.GrindLeadNow, o.cards[1] and o.cards[1].name)
        if ok and type(lead) == "table" then o.lead = lead end
    end
    return o
end

function S.FarmRecapText(x)
    if not x then return nil end
    return string.format("Farm run: %s, %s, %.0f kills, %s an hour%s", hm(x.secs), gold(x.value), x.kills,
        gold(x.secs > 0 and x.value / x.secs * 3600 or 0), x.zone and (" in " .. x.zone) or "")
end

-- ends the run; secs = the played seconds to keep (idle cut). -> the recap when the run was 2+ minutes, else nil
function S.FarmStop(cutIdle)
    local r = farmRun()
    if not r then return nil end
    local secs = farmSecs(r)
    if cutIdle and cutIdle > 0 then secs = math.max(0, secs - cutIdle) end
    setFarmRun(nil)
    focus(false)
    local G = ns.Governor
    if G and G.Drain then pcall(G.Drain) end
    if secs < FARM_MIN_RECAP then return nil end
    local x = { at = now(), day = _G.date and _G.date("%Y-%m-%d", now()) or nil, secs = secs, value = r.value, coin = r.coin, kills = r.kills, zone = r.zone }
    local runs = S.FarmRuns()
    runs[#runs + 1] = x
    while #runs > FARM_RUNS do table.remove(runs, 1) end
    return x
end

function S.FarmTick()
    local r = farmRun()
    if not (r and r.segAt) then return end
    local t = now()
    local last = r.lastLoot or r.segAt -- a run that never looted still ends (Farm focus must not hold toasts forever)
    if t - last >= FARM_IDLE then
        local x = S.FarmStop(t - last)
        if x then say(S.FarmRecapText(x)) end
        return
    end
    local secs = farmSecs(r, t)
    if secs >= FARM_MIN_SHOW and secs - (r.sampleAt or 0) >= 60 then
        r.sampleAt = secs
        r.series[#r.series + 1] = math.floor(r.value / secs * 3600)
        while #r.series > FARM_SERIES do table.remove(r.series, 1) end
    end
end
-- logout / reload: fold the running segment so the offline time never counts; the login resumes it
function S.FarmSave()
    local r = farmRun()
    if r and r.segAt then r.secs, r.segAt, r.resume = farmSecs(r), nil, true; focus(false) end
end
function S.FarmLogin()
    local r = farmRun()
    if r and r.resume and not r.segAt then r.segAt, r.resume, r.lastLoot = now(), nil, now(); focus(true) end -- the offline gap is not idle
end

-- parent timer
function S.SetTimer(min)
    if not st then S.Begin() end
    if not min or min <= 0 then st.timerEnd = nil; return end
    st.timerEnd, st.warned = now() + min * 60, min <= 5
end
function S.TimerLeft() return st and st.timerEnd and (st.timerEnd - now()) or nil end
local function banner(msg)
    say(msg)
    if _G.UIErrorsFrame then pcall(_G.UIErrorsFrame.AddMessage, _G.UIErrorsFrame, msg, 1, 0.82, 0.2, 1) end
end
---------------------------------------------------------------- LibDataBroker source + John tool (F265)
-- "TorporSim XP/h": this login's XP per hour for any broker display. Absent LibStub/LDB: nothing happens.
local srcXP
function S.UpdateSource()
    if not srcXP then
        local ok, lib = pcall(function() return _G.LibStub and _G.LibStub("LibDataBroker-1.1", true) end)
        if not (ok and type(lib) == "table" and lib.NewDataObject) then return end
        local ok2, o = pcall(lib.NewDataObject, lib, "TorporSim XP/h", { type = "data source", text = "-", label = "XP/h", icon = "Interface\\Icons\\INV_Misc_Book_09",
            OnClick = function() S.Toggle() end })
        if not (ok2 and type(o) == "table") then return end
        srcXP = o
    end
    local r = st and S.Stats()
    local txt = r and r.xph and string.format("%.0f/h", r.xph) or "-"
    if srcXP.text ~= txt then srcXP.text = txt end
end
function S.RegisterTools()
    local Tools = ns.Tools
    if Tools and Tools.Register then
        Tools.Register("session.xp_per_hour", { kind = "read", desc = "This login's XP per hour (needs a minute of play)",
            returns = "{ xph, xp, seconds } | false",
            run = function() local r = st and S.Stats(); if not (r and r.xph) then return false end return { xph = r.xph, xp = r.xp, seconds = r.dur } end })
    end
end
S.RegisterTools()

function S.Tick()
    pcall(S.UpdateSource)
    local left = S.TimerLeft()
    if left then
        if left <= 0 then
            st.timerEnd = nil
            banner("Time's up, hero - your partner's aggro table is waiting. Safe travels!")
        elseif left <= 300 and not st.warned then
            st.warned = true
            banner("5 minutes left on your session timer - good time to find a safe spot and wrap up.")
        end
    end
    if S.Last() then
        S.CheckRecords()
        db().last = S.Last()
    end
    S.FarmTick()
    if S.frameText then pcall(S.frameText.SetText, S.frameText, S.Text()) end
end

function S.OnEvent(e, a, b)
    if e == "TIME_PLAYED_MSG" then return onPlayed(a, b) end
    if e == "PLAYER_ENTERING_WORLD" then
        S.FarmLogin()
        if not st then S.Begin() end
        S.RegisterTools() -- Tools.lua loads after this file
        pcall(S.UpdateSource)
        local cfg = ns.Settings
        if cfg and not st.panelAuto and cfg.Get("sessionPanel") then st.panelAuto = true; S.Toggle(true) end
        return
    end
    if e == "PLAYER_LOGOUT" then S.FarmSave(); return S.Finish() end
    if not st then return end
    if e == "PLAYER_XP_UPDATE" then
        local cur, max = tonumber(call("UnitXP", "player")), tonumber(call("UnitXPMax", "player"))
        if not cur then return end
        st.xp = st.xp + (cur >= st.lastXP and cur - st.lastXP or math.max(0, st.lastMax - st.lastXP) + cur)
        st.lastXP, st.lastMax = cur, max or st.lastMax
    elseif e == "PLAYER_LEVEL_UP" then
        st.levels = st.levels + 1
        st.dingLevel = { level = num(a) or ((num(call("UnitLevel", "player")) or 0) + 1), at = now() } -- the event's level; UnitLevel lags; the newest ding wins
        S.RequestPlayed()
    elseif e == "QUEST_TURNED_IN" then
        st.quests = st.quests + 1
        local x = num(b)
        if x and x > 0 then st.src.quest = st.src.quest + x end
    elseif e == "UNIT_PET_EXPERIENCE" then S.PetXP()
    elseif e == "CHAT_MSG_COMBAT_XP_GAIN" then
        local ok, gained = pcall(function() return type(a) == "string" and a:find(" dies", 1, true) and a:match("gain (%d+) experience") end) -- a secret string errors here
        gained = ok and num(gained)
        if gained then st.kills, st.src.kill = st.kills + 1, st.src.kill + gained end
    elseif e == "PLAYER_DEAD" then st.deaths = st.deaths + 1
    elseif e == "PLAYER_MONEY" then
        local m = tonumber(call("GetMoney"))
        if m and st.money then
            if m > st.money then st.gain = st.gain + m - st.money else st.spent = st.spent + st.money - m end
        end
        st.money = m or st.money
    elseif e == "CHAT_MSG_LOOT" then
        if type(a) ~= "string" or a:find("receives", 1, true) then return end
        local col, id = a:match("|cff(%x%x%x%x%x%x)|Hitem:(%d+)")
        local q = col and QUAL[col:lower()]
        if q then
            st.loot[#st.loot + 1] = { id = tonumber(id), q = q }
            st.lootN = st.lootN + 1
            if #st.loot > LOOTCAP then table.remove(st.loot, 1) end
        end
    end
end

-- F131 "wife aggro": the player marks themselves away for family. It only counts what happens (the events above; no combat log
-- on Forever) and never rolls, leaves a group or queue, or posts. The short note goes out only through S.AfkPost, which runs from
-- the player's click (panel button, bound key or the John button) and never in combat or chat lockdown.
local AFKLOCK = 2
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end
local function snap()
    local r = S.Stats() or {}
    return { t = now(), xp = r.xp or 0, levels = r.levels or 0, quests = r.quests or 0, kills = r.kills or 0, deaths = r.deaths or 0,
        gain = r.gain or 0, spent = r.spent or 0, loot = st and st.lootN or 0 }
end
function S.Afk() return st ~= nil and st.afk ~= nil end
function S.AfkToggle(on)
    if not st then S.Begin() end
    if on == nil then on = not st.afk end
    if on and not st.afk then st.afk = snap()
    elseif not on and st.afk then say("Welcome back. " .. S.DigestText()); st.afk = nil end
    if S.frameText then pcall(S.frameText.SetText, S.frameText, S.Text()) end
    if S.afkButton then pcall(S.afkButton.SetText, S.afkButton, st.afk and "Back" or "AFK") end
    return S.Afk()
end
-- what happened since the toggle (nil when not away); money is net of the session's ledger rule
function S.Digest()
    if not (st and st.afk) then return nil end
    local a, c = st.afk, snap()
    return { dur = math.max(0, c.t - a.t), xp = c.xp - a.xp, levels = c.levels - a.levels, quests = c.quests - a.quests,
        kills = c.kills - a.kills, deaths = c.deaths - a.deaths, gain = math.max(0, c.gain - a.gain), spent = math.max(0, c.spent - a.spent), loot = c.loot - a.loot }
end
function S.DigestText()
    local d = S.Digest()
    if not d then return "Not away" end
    local l = { "Away " .. hm(d.dur) .. ": XP " .. d.xp .. (d.levels > 0 and (", +" .. d.levels .. " lvl") or ""),
        string.format("Quests %.0f  Kills %.0f  Deaths %.0f  Loot %.0f", d.quests, d.kills, d.deaths, d.loot),
        "Gold +" .. gold(d.gain) .. " / -" .. gold(d.spent) }
    return table.concat(l, " | ")
end
function S.AfkNote() return "AFK for a bit (family), back soon - TorporSim" end
-- the player's click (hardware event): one short note to PARTY or GUILD. -> true | false, why
function S.AfkPost(channel)
    if not S.Afk() then return false, "not afk" end
    if channel ~= "PARTY" and channel ~= "GUILD" then return false, "bad channel" end
    if pc(_G.InCombatLockdown) then return false, "in combat" end
    local ci = _G.C_ChatInfo
    if ci and pc(ci.InChatMessagingLockdown) then return false, "chat locked" end
    if channel == "PARTY" and not pc(_G.IsInGroup) then return false, "not in group" end
    if channel == "GUILD" and not pc(_G.IsInGuild) then return false, "not in guild" end
    if st.afkPostAt and now() - st.afkPostAt < AFKLOCK then return false, "wait" end
    if type(_G.SendChatMessage) ~= "function" then return false, "no chat" end
    local ok = pcall(_G.SendChatMessage, S.AfkNote(), channel)
    if not ok then return false, "send failed" end
    st.afkPostAt = now() -- the lock starts only when something was sent
    return true
end
_G.BINDING_HEADER_TORPORSIM = "TorporSim"
_G.BINDING_NAME_TORPORSIM_AFK = "Wife aggro: toggle AFK"
_G.BINDING_NAME_TORPORSIM_AFKPOST = "Wife aggro: post AFK note to party"
function S.BindingPost() local ok, why = S.AfkPost("PARTY"); if not ok then say("AFK note not posted: " .. tostring(why)) end end

-- panel (built on first /tsim session, position saved)
function S.Toggle(forceShow)
    if not _G.CreateFrame then return say("panel not available") end
    local d = db()
    if not S.panel then
        local f = _G.CreateFrame("Frame", "TorporSimSessionPanel", _G.UIParent)
        pcall(function()
            f:SetSize(190, 164); f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton"); f:SetClampedToScreen(true)
            local p = d.panel or { "CENTER", "CENTER", 300, 0 }
            f:SetPoint(p[1], _G.UIParent, p[2], p[3], p[4])
            f:SetScript("OnDragStart", f.StartMoving)
            f:SetScript("OnDragStop", function(s)
                s:StopMovingOrSizing()
                local a, _, b, x, y = s:GetPoint()
                d.panel = { a, b, math.floor(x or 0), math.floor(y or 0) }
            end)
            local t = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            t:SetPoint("TOPLEFT", 6, -6); t:SetJustifyH("LEFT"); t:SetWidth(178); t:SetWordWrap(true) -- F057: a long goal name wraps
            S.frameText = t
            -- F131: AFK toggle + note buttons fold into this panel (clicks are the hardware events the post needs)
            local b = _G.CreateFrame("Button", "TorporSimAfkButton", f, "UIPanelButtonTemplate")
            b:SetSize(56, 18); b:SetPoint("BOTTOMLEFT", 6, 6); b:SetText(S.Afk() and "Back" or "AFK")
            b:SetScript("OnClick", function() S.AfkToggle() end)
            local n = _G.CreateFrame("Button", "TorporSimAfkNoteButton", f, "UIPanelButtonTemplate")
            n:SetSize(56, 18); n:SetPoint("LEFT", b, "RIGHT", 4, 0); n:SetText("Note")
            n:SetScript("OnClick", function() S.BindingPost() end)
            S.afkButton = b
            if ns.Arrange then ns.Arrange.Attach("session", f) end -- F216: arrange mode places it
        end)
        S.panel = f
    end
    local f = S.panel
    local ok, shown = pcall(f.IsShown, f)
    if ok and shown and not forceShow then pcall(f.Hide, f); d.shown = false else pcall(f.Show, f); d.shown = true; S.Tick() end
end

function S.Command(arg)
    arg = (arg or ""):lower()
    local n = tonumber(arg)
    if arg == "afk" then
        local on = S.AfkToggle()
        if on then say("AFK (family) on. Nothing is rolled, left or posted for you; use the Note button or key to tell the group.") end
        return
    end
    if arg == "off" or arg == "stop" then S.SetTimer(0); return say("Session timer off.") end
    if arg == "timer" then n = ns.Settings and ns.Settings.Get("timerDefault") or 30 end
    if n then
        S.SetTimer(n)
        return say(n > 0 and string.format("Session timer set: %.0f minutes. I'll nudge you at 5 minutes left.", n) or "Session timer off.")
    end
    if not st then S.Begin() end
    S.Toggle()
    say((S.Text():gsub("\n", " | ")))
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT", "PLAYER_XP_UPDATE", "PLAYER_LEVEL_UP", "QUEST_TURNED_IN", "CHAT_MSG_COMBAT_XP_GAIN",
            "PLAYER_DEAD", "PLAYER_MONEY", "CHAT_MSG_LOOT", "TIME_PLAYED_MSG", "UNIT_PET_EXPERIENCE" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, a, b) pcall(S.OnEvent, e, a, b) end)
        local acc = 0
        f:SetScript("OnUpdate", function(_, dt) acc = acc + (tonumber(dt) or 0); if acc >= 1 then acc = 0; pcall(S.Tick) end end)
        S.frame = f
    end)
end
