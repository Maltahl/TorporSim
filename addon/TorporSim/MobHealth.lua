-- TorporSim: mob health display with Forever fallbacks (F370, spec plater-mob-health.md). Shared by nameplates, unit frames,
-- the tooltip bar and the target cue: nobody else reads unit health. In combat UnitHealth is secret: Lua may hand it to sinks
-- (StatusBar, FontString, SetAlpha) but never compare it. The ladders, first rung that works wins:
--   fill  C0: heal-prediction calculator -> StatusBar sinks (else UnitHealth/UnitHealthMax -> sinks)
--   text  T1 plain Lua format, T2 AbbreviateNumbers/format with the secret -> SetText (probed), T3 F295 readers,
--         T4 "~" estimate from the learned max, T5 unknown (hidden or "?")
--   flag  C1 plain compare, C2 step colour curve alpha -> SetAlpha (display only), C3 F295 R1 compare (behaviour), C4 unknown
-- Learned max health per NPC id + level, out of combat only (TorporSimDB.mobhealth, cleared when the client build moves).
-- Behaviour from the spec; nothing copied from Plater.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local MH = {}
ns.MobHealth = MH
MH.CAP = 20000          -- learned NPC-level pairs; over it the least recently used half goes
MH.BUDGET = 0.25        -- seconds between F295 reads of one unit
MH.PLATE_READS = 5      -- nameplates with reader text at once (target, focus, mouseover always)

local probe = { t2 = "untried", c2 = "untried" } -- session: "untried" | "works" | "error"
local cache = {}                                   -- unit -> { t, guid, cur, max, pct, miss, est }
local scale100, flagCurves

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function plain(v) return type(v) == "number" and not secret(v) end
local function now() local f = _G.GetTime; return f and f() or 0 end
local function inCombat() local f = _G.InCombatLockdown; return f and f() and true or false end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a = pcall(f, ...); if ok then return a end end

---------------------------------------------------------------- learned max health
local function buildKey() local v = call(_G.GetBuildInfo); return type(v) == "string" and (v:match("^(%d+%.%d+)") or v) or "?" end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d, b = _G.TorporSimDB.mobhealth, buildKey()
    if type(d) ~= "table" or d.v ~= 1 or d.build ~= b then
        d = { v = 1, build = b, n = {}, count = 0, seq = 0, learn = type(d) == "table" and d.learn or nil }
        _G.TorporSimDB.mobhealth = d
    end
    return d
end
function MH.LearnOn() return db().learn ~= false end
function MH.SetLearn(on) db().learn = on and true or false end
function MH.Count() return db().count end
function MH.Forget() local d = db(); d.n, d.count = {}, 0 end
local function npcOf(guid)
    if type(guid) ~= "string" or secret(guid) then return nil end
    local kind, id = guid:match("^(%a+)%-%d+%-%d+%-%d+%-%d+%-(%d+)%-")
    if kind == "Creature" or kind == "Vehicle" then return tonumber(id) end
end
local function levelOf(unit) local l = call(_G.UnitLevel, unit); if not plain(l) then return nil end return l > 0 and l or -1 end

function MH.Learned(npc, level)
    local d = db()
    local e = d.n[npc]
    if not (e and e.l[level]) then return nil end
    d.seq = d.seq + 1; e.u = d.seq
    return e.l[level]
end
local function shrink(d)
    local list = {}
    for id, e in pairs(d.n) do list[#list + 1] = { id = id, u = e.u } end
    table.sort(list, function(a, b) return a.u < b.u end)
    for _, x in ipairs(list) do
        if d.count <= MH.CAP / 2 then break end
        for _ in pairs(d.n[x.id].l) do d.count = d.count - 1 end
        d.n[x.id] = nil
    end
end
-- out of combat, a plain max above 1 on an NPC with a plain GUID: keep the highest seen per NPC id + level
function MH.Learn(unit)
    if not MH.LearnOn() or inCombat() then return false end
    if call(_G.UnitIsPlayer, unit) or call(_G.UnitPlayerControlled, unit) then return false end
    local npc, level, max = npcOf(call(_G.UnitGUID, unit)), levelOf(unit), call(_G.UnitHealthMax, unit)
    if not (npc and level and plain(max) and max > 1) then return false end
    local d = db()
    local e = d.n[npc]
    if not e then e = { l = {} }; d.n[npc] = e end
    if not e.l[level] then d.count = d.count + 1 end
    if (e.l[level] or 0) < max then e.l[level] = max end
    d.seq = d.seq + 1; e.u = d.seq
    if d.count > MH.CAP then shrink(d) end
    return true
end
local function learnedFor(unit)
    local npc, level = npcOf(call(_G.UnitGUID, unit)), levelOf(unit)
    return npc and level and MH.Learned(npc, level) or nil
end

---------------------------------------------------------------- fill (C0)
local function curves()
    if scale100 ~= nil then return scale100 end
    scale100 = false
    local C = _G.C_CurveUtil
    local c = C and call(C.CreateCurve)
    if c and pcall(function() c:AddPoint(0, 0); c:AddPoint(1, 100) end) then scale100 = c end
    return scale100
end
local function pctSecret(unit) local c = curves(); if not c then return nil end return call(_G.UnitHealthPercent, unit, true, c) end

-- bar: StatusBar; absorb (optional): a second StatusBar for damage absorbs. Sinks only, works with secrets.
function MH.Fill(bar, unit, absorb)
    if bar._mhCalc == nil then
        local c = call(_G.CreateUnitHealPredictionCalculator)
        if c then pcall(c.SetMaximumHealthMode, c, 0); pcall(c.SetDamageAbsorbClampMode, c, 2) end -- default max, clamp to max health
        bar._mhCalc = c or false
    end
    local c = bar._mhCalc
    if c and pcall(_G.UnitGetDetailedHealPrediction, unit, nil, c) then
        bar:SetMinMaxValues(0, c:GetMaximumHealth())
        bar:SetValue(c:GetCurrentHealth())
        if absorb then absorb:SetMinMaxValues(0, c:GetMaximumHealth()); absorb:SetValue(c:GetTotalDamageAbsorbs()) end
        return "C0"
    end
    bar:SetMinMaxValues(0, call(_G.UnitHealthMax, unit) or 1)
    bar:SetValue(call(_G.UnitHealth, unit) or 0)
    return "C0"
end

---------------------------------------------------------------- text (T1-T5)
-- 12.3k / 1.2M (our formatter, %.0f: %d overflows on Forever)
function MH.Short(n)
    if n >= 1e6 then return string.format("%.1fM", n / 1e6) end
    if n >= 1e3 then return string.format("%.1fk", n / 1e3) end
    return string.format("%.0f", n)
end
local function pctText(p) return string.format("%.0f%%", p) end
local MODES = { percent = true, current = true, both = true, missing = true, curmax = true }

local function lua(fs, mode, cur, max, pct, miss, est)
    local t = est and "~" or ""
    local s
    if mode == "percent" then s = pct and pctText(pct)
    elseif mode == "current" then s = cur and t .. MH.Short(cur)
    elseif mode == "both" then s = cur and pct and t .. MH.Short(cur) .. " - " .. pctText(pct)
    elseif mode == "missing" then s = miss and t .. MH.Short(miss)
    elseif mode == "curmax" then s = cur and max and t .. MH.Short(cur) .. " / " .. MH.Short(max) end
    if s then fs:SetText(s) end
    return s ~= nil
end

local function sinkText(fs, unit, mode, hp, max)
    local A = _G.AbbreviateNumbers
    if mode == "percent" then fs:SetFormattedText("%.0f%%", pctSecret(unit))
    elseif mode == "current" then fs:SetText(A(hp))
    elseif mode == "both" then fs:SetFormattedText("%s - %.0f%%", A(hp), pctSecret(unit))
    elseif mode == "missing" then fs:SetText(A(_G.UnitHealthMissing(unit)))
    else fs:SetFormattedText("%s / %s", A(hp), A(max)) end
end

local function readersOn(opts)
    local S = ns.Secrets
    return opts.readers ~= false and S and (not S.IsOn or S.IsOn()) and S or nil
end
local function plateBudgetFull(unit)
    if not tostring(unit):find("^nameplate") or cache[unit] then return false end
    local n, t = 0, now()
    for u, c in pairs(cache) do if u:find("^nameplate") and t - c.t < 1 then n = n + 1 end end
    return n >= MH.PLATE_READS
end
-- T3/T4: plain pieces from the F295 readers, at most one read per unit per BUDGET; nil when the unit changed mid-read
local function readPieces(S, unit, mode, hp, max, opts)
    local guid = call(_G.UnitGUID, unit)
    local c = cache[unit]
    -- a secret GUID cannot be compared: within the budget window trust the time alone
    if c and now() - c.t < MH.BUDGET and (secret(guid) or secret(c.guid) or c.guid == guid) then return c end
    if plateBudgetFull(unit) then return nil end
    local needCur = mode == "current" or mode == "both" or mode == "curmax"
    local r = { t = now(), guid = guid, max = plain(max) and max or nil }
    if mode == "percent" or mode == "both" then r.pct = S.Number(pctSecret(unit), 0, 100, 1) end
    if needCur then r.cur = S.Large(hp, 0.01) end
    if mode == "curmax" and not r.max then r.max = S.Large(max, 0.01) end
    if mode == "missing" then r.miss = S.Large(call(_G.UnitHealthMissing, unit), 0.01) end
    if opts.estimate ~= false and ((needCur and not r.cur) or (mode == "curmax" and not r.max) or (mode == "missing" and not r.miss)) then
        local lm = learnedFor(unit)
        r.pct = r.pct or S.Number(pctSecret(unit), 0, 100, 1)
        if lm and r.pct then
            r.est = true
            r.max = r.max or lm
            r.cur = r.cur or r.pct / 100 * lm
            r.miss = r.miss or (1 - r.pct / 100) * lm
        end
    end
    local g2 = call(_G.UnitGUID, unit)
    if not (secret(guid) or secret(g2)) and g2 ~= guid then cache[unit] = nil; return nil end
    cache[unit] = r
    return r
end

-- fs: FontString; mode: percent | current | both | missing | curmax | off
-- opts: { readers = true, estimate = true, hideUnknown = true } -> the rung used ("T1".."T5", "dead", "ghost", "off")
function MH.Text(fs, unit, mode, opts)
    opts = opts or {}
    if not MODES[mode] then fs:SetText(""); return "off" end
    if call(_G.UnitIsDead, unit) == true then fs:SetText("Dead"); return "dead" end
    if call(_G.UnitIsGhost, unit) == true then fs:SetText("Ghost"); return "ghost" end -- a released player reads 1 hp
    local hp, max = call(_G.UnitHealth, unit), call(_G.UnitHealthMax, unit)
    if hp == nil or max == nil then fs:SetText(""); return "off" end -- no such unit: never let it trip the T2 probe
    if plain(max) and max <= 1 then fs:SetText(""); return "off" end -- critters, objects
    if plain(hp) and plain(max) then
        lua(fs, mode, hp, max, hp / max * 100, max - hp, false)
        return "T1"
    end
    if probe.t2 ~= "error" then
        if pcall(sinkText, fs, unit, mode, hp, max) then probe.t2 = "works"; return "T2" end
        probe.t2 = "error"
    end
    local S = readersOn(opts)
    local r = S and readPieces(S, unit, mode, hp, max, opts)
    if r and lua(fs, mode, r.cur, r.max, r.pct, r.miss, r.est) then return r.est and "T4" or "T3" end
    fs:SetText(opts.hideUnknown == false and "?" or "")
    return "T5"
end

---------------------------------------------------------------- threshold flag (C1-C4)
local function flagCurve(pct, alpha, high)
    flagCurves = flagCurves or {}
    local key = pct .. ":" .. alpha .. ":" .. tostring(high)
    if flagCurves[key] == nil then
        local C = _G.C_CurveUtil
        local c = C and call(C.CreateColorCurve)
        local ok = c and pcall(function()
            c:SetType(1) -- step
            local on, off = _G.CreateColor(1, 1, 1, alpha), _G.CreateColor(1, 1, 1, 0)
            if high then c:AddPoint(0, off); c:AddPoint(pct / 100, on)
            else c:AddPoint(0, on); c:AddPoint(pct / 100 + 1e-6, off) end
        end)
        flagCurves[key] = ok and c or false
    end
    return flagCurves[key]
end
local function setAlpha(regions, a) for _, r in ipairs(regions) do r:SetAlpha(a) end end

-- display-only execute / low-health indicator: regions get alpha when health is at or below pct (high: at or above). No branch on
-- a secret. -> "C1" | "C2" | "C4"
function MH.Indicator(regions, unit, pct, alpha, high)
    local hp, max = call(_G.UnitHealth, unit), call(_G.UnitHealthMax, unit)
    if plain(hp) and plain(max) and max > 0 then
        local p = hp / max * 100
        setAlpha(regions, ((high and p >= pct) or (not high and p <= pct)) and alpha or 0)
        return "C1"
    end
    local c = flagCurve(pct, alpha, high)
    if c and pcall(function()
        local col = _G.UnitHealthPercent(unit, true, c)
        local _, _, _, a = col:GetRGBA()
        setAlpha(regions, a)
    end) then probe.c2 = "works"; return "C2" end
    probe.c2 = "error"
    setAlpha(regions, 0)
    return "C4"
end

-- for behaviour that must branch (sound, chat, counter): health at or below pct? -> true | false | nil (unknown)
function MH.Below(unit, pct, opts)
    local hp, max = call(_G.UnitHealth, unit), call(_G.UnitHealthMax, unit)
    if plain(hp) and plain(max) and max > 0 then return hp / max * 100 <= pct end
    local S = readersOn(opts or {})
    if not (S and S.AtLeast) then return nil end
    local r = S.AtLeast(pctSecret(unit), pct + 0.01, 0, 100)
    if r == nil then return nil end
    return not r
end

---------------------------------------------------------------- probes, dump, events
function MH.Probe() return { t2 = probe.t2, c2 = probe.c2 } end
function MH.DumpLines()
    local u = "target"
    local hp, max = call(_G.UnitHealth, u), call(_G.UnitHealthMax, u)
    local S = _G.C_Secrets
    return {
        "probe T2 (sink text): " .. probe.t2 .. ", C2 (alpha curve): " .. probe.c2,
        "target UnitHealth " .. (hp == nil and "none" or secret(hp) and "secret" or "plain") .. ", UnitHealthMax " .. (max == nil and "none" or secret(max) and "secret" or "plain")
            .. ", ShouldUnitHealthMaxBeSecret " .. tostring(S and call(S.ShouldUnitHealthMaxBeSecret, u)),
        "calculator " .. tostring(_G.CreateUnitHealPredictionCalculator ~= nil) .. ", AbbreviateNumbers " .. tostring(_G.AbbreviateNumbers ~= nil)
            .. ", curves " .. tostring(curves() ~= false),
        "learned " .. MH.Count() .. " NPC-level pairs (build " .. db().build .. "), learning " .. (MH.LearnOn() and "on" or "off"),
    }
end

local EVENTS = { NAME_PLATE_UNIT_ADDED = true, PLAYER_TARGET_CHANGED = "target", UPDATE_MOUSEOVER_UNIT = "mouseover" }
function MH.OnEvent(e, unit)
    local u = EVENTS[e] == true and unit or EVENTS[e]
    if type(u) == "string" then MH.Learn(u) end
end
do
    local ok, f = pcall(_G.CreateFrame or error, "Frame")
    if ok and f then
        for e in pairs(EVENTS) do pcall(f.RegisterEvent, f, e) end
        pcall(f.SetScript, f, "OnEvent", function(_, e, unit) MH.OnEvent(e, unit) end)
    end
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("health.current", { kind = "read", desc = "Your target's health: percent, max (plain or learned), NPC id and level",
        returns = "{ pct | nil, max | nil, learned, npc, level } | false",
        run = function()
            local u = "target"
            if not call(_G.UnitExists, u) and not call(_G.UnitGUID, u) then return false end
            local hp, max = call(_G.UnitHealth, u), call(_G.UnitHealthMax, u)
            local pct
            if plain(hp) and plain(max) and max > 0 then pct = math.floor(hp / max * 100 + 0.5)
            else local S = readersOn({}); pct = S and S.Number(pctSecret(u), 0, 100, 1) or nil end
            local lm = learnedFor(u)
            return { pct = pct, max = plain(max) and max or lm, learned = not plain(max) and lm ~= nil, npc = npcOf(call(_G.UnitGUID, u)), level = levelOf(u) }
        end })
    Tools.Register("health.learned", { kind = "read", desc = "Learned max health of an NPC id at a level (-1 = boss ??)",
        args = { npc = { type = "id", req = true }, level = { type = "number", req = true, min = -1, max = 100 } }, returns = "{ max | nil }",
        run = function(a) return { max = MH.Learned(a.npc, a.level) } end })
    Tools.Register("health.set_learning", { kind = "action", desc = "Turn learning mob max health on or off",
        args = { on = { type = "boolean", req = true } }, run = function(a) MH.SetLearn(a.on); return true end })
    Tools.Register("health.forget", { kind = "action", desc = "Clear the learned mob max health table", run = function() MH.Forget(); return true end })
end

return MH
