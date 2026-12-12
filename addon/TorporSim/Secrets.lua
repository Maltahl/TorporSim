-- TorporSim: the Forever secret-value readers (F295, spec naowh-secret-readers.md; owner decision 2026-12-11 "take all tricks").
-- In combat the client hands addons secret values (other units' auras, threat, health). Code may draw them but not branch on them.
-- The client's own layout and hit-testing can do the comparison for us and return a plain boolean:
--   R0 geometry: a hidden bar's fill height, if the layout leaks it (expected closed: probed, then skipped)
--   R1 compare:  IsMouseOver on a frame pinned to a hidden StatusBar's fill edge, inset so the cursor sits on the threshold line
--   R2 number:   bisection on R1 (decade bracket first for big numbers)
--   R3 aura_presence: the game's own aura container filtered to spell ids; a laid-out aura makes it span the screen
--   R4 select:   C_CurveUtil.EvaluateColorValueFromBoolean as a branch-free if-then-else on a secret flag
-- Every entry point returns a plain answer or nil (= unknown, today's rule for a secret). Each reader has a self-test (login, first
-- restriction change, /tsim dump), live spot checks against plain values, a Settings toggle (default on) and an error budget.
-- No UI, no protected calls: every frame here is a plain frame. Behaviour only from the spec; nothing copied from NaowhForever.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = {}
ns.Secrets = S

S.READERS = { "geometry", "compare", "number", "aura_presence", "select" }
S.H = 200              -- hidden bar height in UI units (1 px = 0.5 % of the range)
S.CALL_CAP, S.FRAME_CAP = 24, 200
S.SENSOR_CAP = 160     -- 40 units x 4 spell sets
S.spotEvery = 50       -- plain reads also run through the reader once per this many
S.ERR_CAP, S.DRIFT_CAP = 5, 3
local WIDE = 100000

local cap, errs, drift = {}, {}, {} -- session: reader -> "ok" | "off" | "hidden"; error and drift counts
local bar, probe
local sensors, nSensors = {}, 0
local frameKey, frameSteps, spotN = nil, 0, 0
local cache = {}

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function inCombat() local f = _G.InCombatLockdown; local ok, v = pcall(f or function() end); return ok and v and true or false end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.secret_readers) ~= "table" then d.secret_readers = {} end
    local r = d.secret_readers
    if type(r.last_probe) ~= "table" then r.last_probe = {} end
    return r
end
local function note(r, state, reason)
    local lp = db().last_probe
    lp[r] = { state = state, reason = reason }
    if state ~= "pass" and ns.Diagnostics and ns.Diagnostics.Record then
        pcall(ns.Diagnostics.Record, "TorporSim secret reader " .. r .. " " .. state .. ": " .. tostring(reason or ""), nil, { module = "Secrets" })
    end
end
local function turnOff(r, reason) cap[r] = "off"; note(r, "fail", reason) end

-- usable: not failed, hidden or errored this session. On: usable + the master and per-reader switches.
local function usable(r) return cap[r] ~= "off" and cap[r] ~= "hidden" end
-- true for a secret value (names, GUIDs, numbers in restricted combat); callers skip those instead of comparing or storing them
function S.IsSecret(v) return secret(v) end
function S.IsOn(r) local d = db(); return d.on ~= false and (r == nil or d[r] ~= false) end
local function on(r) return S.IsOn(r) and usable(r) end
function S.SetOn(r, v) if r == nil then db().on = v and true or false else db()[r] = v and true or false end end
function S.State(r) return cap[r] or "ok" end
function S.Reset() cap, errs, drift, sensors, nSensors, cache = {}, {}, {}, {}, 0, {} end -- tests, /tsim dump

local function fail(r, e)
    errs[r] = (errs[r] or 0) + 1
    if errs[r] >= S.ERR_CAP then turnOff(r, "errors: " .. tostring(e):sub(1, 120)) end
end

---------------------------------------------------------------- the hidden bar (R0-R2)
local function now() local f = _G.GetTime; local ok, t = pcall(f or function() return 0 end); return ok and t or 0 end
local function step()
    local k = now()
    if k ~= frameKey then frameKey, frameSteps, cache = k, 0, {} end
    if frameSteps >= S.FRAME_CAP then return false end
    frameSteps = frameSteps + 1
    return true
end
local function ensureBar()
    if bar then return bar end
    local CF, UP = _G.CreateFrame, _G.UIParent
    local b = CF("StatusBar", nil, UP)
    b:SetSize(1, S.H); b:SetPoint("BOTTOMLEFT", UP, "BOTTOMLEFT", -20, 0) -- just off-screen: layout still runs
    b:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8"); b:SetOrientation("VERTICAL"); b:SetAlpha(0); b:EnableMouse(false)
    local p = CF("Frame", nil, b)
    p:SetWidth(1); p:SetPoint("BOTTOM", b, "BOTTOM"); p:SetPoint("TOP", b:GetStatusBarTexture(), "TOP")
    p:EnableMouse(false)
    bar, probe = b, p
    return b
end
-- R1 core, no switches: v >= t on the bar range [lo, hi]? -> true | false | nil
local function compareRaw(v, t, lo, hi)
    if not step() then return nil end
    local ok, r = pcall(function()
        local b = ensureBar()
        b:SetMinMaxValues(lo, hi); b:SetValue(v)
        local bottom = b:GetBottom()
        local _, cy = _G.GetCursorPosition()
        local scale = _G.UIParent:GetEffectiveScale() -- every call: the UI scale may change mid-session
        if secret(bottom) or secret(cy) or secret(scale) or not (tonumber(bottom) and tonumber(cy) and tonumber(scale)) or scale == 0 then return "nil" end
        local line = bottom + S.H * (t - lo) / (hi - lo)
        local hit = probe:IsMouseOver(cy / scale - line, -WIDE, -WIDE, WIDE)
        if secret(hit) then return "hidden" end
        return hit and true or false
    end)
    if not ok then fail("compare", r); return nil end
    if r == "hidden" then cap.compare = "hidden"; note("compare", "hidden", "IsMouseOver returned a secret"); return nil end
    if r == "nil" then return nil end
    return r
end
-- bisection on R1 over [lo, hi] until the gap is at most prec (or the caller's step budget runs out)
local function bisect(v, lo, hi, prec, rel, budget)
    local a, b, n = lo, hi, 0
    while (b - a) > (rel and prec * math.max(a, 1e-9) or prec) do
        if n >= budget then return nil end
        local mid = (a + b) / 2
        local r = compareRaw(v, mid, lo, hi)
        n = n + 1
        if r == nil then return nil end
        if r then a = mid else b = mid end
    end
    return (a + b) / 2, n
end
local function geometry(v, lo, hi)
    if not on("geometry") then return nil end
    local ok, h = pcall(function() local b = ensureBar(); b:SetMinMaxValues(lo, hi); b:SetValue(v); return probe:GetHeight() end)
    if not ok then fail("geometry", h); return nil end
    if secret(h) or not tonumber(h) then cap.geometry = "hidden"; return nil end
    return lo + (hi - lo) * h / S.H
end
local function spot(r, plain, got)
    if got == nil then return end
    local same = (type(plain) == "number" and type(got) == "number") and math.abs(plain - got) <= 0.02 * math.max(1, math.abs(plain)) or plain == got
    if same then return end
    drift[r] = (drift[r] or 0) + 1
    if drift[r] >= S.DRIFT_CAP then turnOff(r, "drift") end
end
local function spotDue() spotN = spotN + 1; return S.spotEvery > 0 and spotN % S.spotEvery == 0 end
local function range(lo, hi) return type(lo) == "number" and type(hi) == "number" and hi > lo end

-- "is v at least t?" on the value range [lo, hi] -> true | false | nil
function S.AtLeast(v, t, lo, hi)
    if not range(lo, hi) or type(t) ~= "number" then return nil end
    if not secret(v) then
        if type(v) ~= "number" then return nil end
        if spotDue() and on("compare") then spot("compare", v >= t, compareRaw(v, t, lo, hi)) end
        return v >= t
    end
    if not on("compare") then return nil end
    return compareRaw(v, t, lo, hi)
end

-- "what is v, to within prec?" on [lo, hi] -> number | nil. key (optional): answers are cached per frame by key
function S.Number(v, lo, hi, prec, key)
    if not range(lo, hi) then return nil end
    if not secret(v) then
        if type(v) ~= "number" then return nil end
        if spotDue() and on("number") and usable("compare") then spot("number", v, (bisect(v, lo, hi, prec or 0.01 * (hi - lo), false, S.CALL_CAP))) end
        return v
    end
    if key and cache[key] ~= nil then return cache[key] end
    local g = geometry(v, lo, hi)
    if g then return g end
    if not (on("number") and usable("compare")) then return nil end
    local r = bisect(v, lo, hi, prec or 0.01 * (hi - lo), false, S.CALL_CAP)
    if key then cache[key] = r end
    return r
end

-- a big number (threat, damage, health) to relative precision rel (0.01 = 1 %): decade bracket, then bisection -> number | nil
function S.Large(v, rel, key)
    if not secret(v) then return type(v) == "number" and v or nil end
    if key and cache[key] ~= nil then return cache[key] end
    if not (on("number") and usable("compare")) then return nil end
    local used, lo, hi = 0, 0, nil
    for k = 1, 12 do
        local top = 10 ^ k
        local r = compareRaw(v, top, 0, top)
        used = used + 1
        if r == nil then return nil end
        if not r then lo, hi = (k == 1) and 0 or 10 ^ (k - 1), top; break end
    end
    if not hi then return nil end
    local got = bisect(v, lo, hi, rel or 0.01, lo > 0, S.CALL_CAP - used)
    if key then cache[key] = got end
    return got
end

---------------------------------------------------------------- R3: aura presence
local function addGroup(c, key, ids, harmful)
    local opts = { filter = harmful and "HARMFUL" or "HELPFUL", maxCount = 1, elementWidth = WIDE, elementHeight = 1,
        candidateFilters = { includeSpellIDs = ids } }
    local m = c.AddAuraGroup or c.AddAuraSlot -- the widget's methods are not in the ledger: whichever the client has (probe logs them)
    if type(m) ~= "function" then error("no AddAuraGroup/AddAuraSlot") end
    m(c, key, opts)
end
local function sensor(unit, key, ids, harmful)
    local id = unit .. ":" .. key
    if sensors[id] then return sensors[id] end
    if inCombat() or nSensors >= S.SENSOR_CAP then return nil end -- made and re-aimed out of combat only
    local CA = _G.C_AddOns
    if CA and CA.LoadAddOn then pcall(CA.LoadAddOn, "Blizzard_AuraContainer") end
    local ok, c = pcall(_G.CreateFrame, "AuraContainer", nil, _G.UIParent, "CustomAuraContainerTemplate")
    if not ok or not c then turnOff("aura_presence", "template refused: " .. tostring(c):sub(1, 100)); return nil end
    local ok2, e = pcall(function()
        c:SetSize(1, 1); c:SetPoint("RIGHT", _G.UIParent, "LEFT", -1, 0); c:EnableMouse(false)
        addGroup(c, key, ids, harmful)
        c:SetUnit(unit)
        if c.SetEnabled then c:SetEnabled(true) end
    end)
    if not ok2 then turnOff("aura_presence", "setup: " .. tostring(e):sub(1, 100)); return nil end
    sensors[id], nSensors = c, nSensors + 1
    return c
end
-- does unit carry one of ids (one spell set, named key)? -> true | false | nil. harmful: a debuff set
function S.HasAura(unit, key, ids, harmful)
    if not on("aura_presence") or type(unit) ~= "string" or type(ids) ~= "table" then return nil end
    local c = sensor(unit, tostring(key), ids, harmful)
    if not c then return nil end
    local ok, hit = pcall(c.IsMouseOver, c, WIDE, -WIDE, 0, 0)
    if not ok then fail("aura_presence", hit); return nil end
    if secret(hit) then cap.aura_presence = "hidden"; note("aura_presence", "hidden", "IsMouseOver returned a secret"); return nil end
    return hit and true or false
end
-- re-aim a pooled sensor at another unit (out of combat only) -> true when done
function S.Retarget(unit, key, newUnit)
    local c = sensors[unit .. ":" .. tostring(key)]
    if not c or inCombat() then return false end
    sensors[unit .. ":" .. tostring(key)] = nil
    sensors[newUnit .. ":" .. tostring(key)] = c
    pcall(c.SetUnit, c, newUnit)
    return true
end

---------------------------------------------------------------- R4: secret select
local selectState
-- pick a or b by flag; the result may be secret (draw it, or read it with S.Number). nil when off or coarse.
function S.Select(flag, a, b)
    if not secret(flag) then if flag then return a end return b end
    if not on("select") or selectState == "coarse" then return nil end
    local CU = _G.C_CurveUtil
    local f = CU and CU.EvaluateColorValueFromBoolean
    if type(f) ~= "function" then return nil end
    local ok, r = pcall(f, flag, a, b)
    if not ok then fail("select", r); return nil end
    return r
end
local BYTES = { 0, 1, 48, 85, 127, 200, 254, 255 }
-- exact | close | coarse | hidden | missing
function S.SelfTestSelect()
    local CU = _G.C_CurveUtil
    local f = CU and CU.EvaluateColorValueFromBoolean
    if type(f) ~= "function" then selectState = "missing"; return selectState end
    local yes, no = S.selfTestFlag or true, S.selfTestNo or false
    local worst = 0
    for _, by in ipairs(BYTES) do
        local x = by / 255
        for i = 1, 16 do
            local ok, r
            if i % 2 == 1 then ok, r = pcall(f, yes, x, 0.5) else ok, r = pcall(f, no, 0.5, x) end
            if not ok then selectState = "missing"; return selectState end
            if secret(r) then selectState = "hidden"; return selectState end
            x = r
        end
        worst = math.max(worst, math.abs(x - by / 255))
    end
    selectState = worst == 0 and "exact" or worst <= 1e-6 and "close" or "coarse"
    return selectState
end

---------------------------------------------------------------- self-test
local function lp(r, state, reason)
    if state == "fail" then turnOff(r, reason) elseif state == "hidden" then cap[r] = "hidden"; note(r, state, reason) else note(r, state, reason) end
end
-- runs every reader's self-test on plain values -> { reader = { state, reason } } (aura_presence may fill in half a second later)
function S.Probe()
    local d = db()
    local okb, _, build = pcall(_G.GetBuildInfo)
    d.last_probe = { build = okb and build and tostring(build) or "?", date = (_G.time or os.time)() }
    cap, errs, drift = {}, {}, {}
    frameKey = nil
    -- R1: thresholds just below and above a set value, twice
    local okc = true
    for _ = 1, 2 do
        if compareRaw(0.4, 0.39, 0, 1) ~= true or compareRaw(0.4, 0.41, 0, 1) ~= false then okc = false end
    end
    if cap.compare == "hidden" then lp("compare", "hidden", "IsMouseOver returned a secret")
    elseif okc then lp("compare", "pass") else lp("compare", "fail", "threshold answers wrong") end
    -- R2: three known values within 1 %
    if usable("compare") then
        local okn = true
        for _, v in ipairs({ 0.25, 0.613, 0.9 }) do
            local got = bisect(v, 0, 1, 0.01, false, S.CALL_CAP)
            if not got or math.abs(got - v) > 0.01 then okn = false end
        end
        lp("number", okn and "pass" or "fail", okn and nil or "bisection off by more than 1 %")
    else lp("number", "fail", "needs the threshold check") end
    -- R0: plain read-back only (the secret case is checked live, on its first secret value)
    local okg, h = pcall(function() local b = ensureBar(); b:SetMinMaxValues(0, 1); b:SetValue(0.3); return probe:GetHeight() end)
    if okg and not secret(h) and tonumber(h) and math.abs(h - 0.3 * S.H) < 1 then lp("geometry", "pass", "plain only")
    else lp("geometry", "hidden", "layout height not readable") end
    -- R4: the byte test
    local st = S.SelfTestSelect()
    if st == "exact" or st == "close" then lp("select", "pass", st) elseif st == "hidden" then lp("select", "hidden", "result secret")
    else lp("select", "fail", st) end
    -- R3: a sensor on the player vs a plain read of one of my buffs, both sides (layout settles next frame)
    if not inCombat() then
        local UA = _G.C_UnitAuras
        local okA, a = pcall(UA and UA.GetAuraDataByIndex or function() end, "player", 1, "HELPFUL")
        local id = okA and type(a) == "table" and not secret(a.spellId) and tonumber(a.spellId) or nil
        local no = sensor("player", "probe-no", { 1 })
        local yes = id and sensor("player", "probe-yes", { id })
        if no then
            local function check()
                local n = S.HasAura("player", "probe-no", { 1 })
                local y = yes and S.HasAura("player", "probe-yes", { id })
                if cap.aura_presence == "hidden" or cap.aura_presence == "off" then return end
                if n ~= false or (yes and y ~= true) then lp("aura_presence", "fail", "sensor disagrees with the plain read")
                else lp("aura_presence", "pass", yes and nil or "no buff on you: only the 'no' side tested") end
            end
            local T = _G.C_Timer
            if T and T.After then T.After(0.5, check) else check() end
        end
    end
    return d.last_probe
end

---------------------------------------------------------------- dump + settings
local LABEL = { geometry = "Layout read-back", compare = "Threshold check", number = "Number search", aura_presence = "Buff presence", select = "Hidden yes/no carry" }
S.LABEL = LABEL
function S.ProbeText(r)
    local p = db().last_probe[r]
    if not p then return "not probed yet" end
    local d = db().last_probe.date
    local when = d and (_G.date or os.date)("%Y-%m-%d", d) or ""
    return tostring(p.state) .. (p.reason and (" (" .. p.reason .. ")") or "") .. " " .. when
end
function S.DumpLines()
    local d = db()
    local out = { "Secret readers: " .. (d.on == false and "off" or "on") .. ", build " .. tostring(d.last_probe.build or "?") }
    for _, r in ipairs(S.READERS) do
        local p = d.last_probe[r]
        out[#out + 1] = string.format("  %s: %s%s, now %s%s", r, p and p.state or "not probed", p and p.reason and (" - " .. p.reason) or "",
            S.State(r), d[r] == false and " (switched off)" or "")
    end
    return out
end
-- the Settings rows (Diagnostics part): master + one per reader, each with its last probe -> height used
function S.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 16, y); head:SetText("Secret readers (combat values the game hides)")
    local rows = { { nil, "Secret readers: work out some hidden combat values from screen layout (off: show unknown)" } }
    for _, r in ipairs(S.READERS) do rows[#rows + 1] = { r, LABEL[r] } end
    S.boxes = {}
    for i, row in ipairs(rows) do
        local cb = CF("CheckButton", "TorporSimOptSecret" .. (row[1] or "on"), f, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", row[1] and 32 or 16, y - 4 - i * 24)
        local t = cb.Text or _G["TorporSimOptSecret" .. (row[1] or "on") .. "Text"]
        if t then t:SetText(row[2] .. (row[1] and (": " .. S.ProbeText(row[1])) or "")) end
        cb:SetChecked(S.IsOn(row[1]))
        cb:SetScript("OnClick", function(self) S.SetOn(row[1], self:GetChecked() and true or false) end)
        S.boxes[#S.boxes + 1] = cb
    end
    return 12 + #rows * 24
end

---------------------------------------------------------------- events: probe once at login, again on the first restriction change
local probed, restricted = false, false
function S.OnEvent(e)
    if e == "PLAYER_ENTERING_WORLD" and not probed then
        probed = true
        local T = _G.C_Timer
        if T and T.After then T.After(3, function() if not inCombat() then S.Probe() end end) end
    elseif e == "ADDON_RESTRICTION_STATE_CHANGED" and not restricted and not inCombat() then
        restricted = true; S.Probe()
    end
end
if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f and f.RegisterEvent then
        for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "ADDON_RESTRICTION_STATE_CHANGED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e) pcall(S.OnEvent, e) end)
    end
end

return S
