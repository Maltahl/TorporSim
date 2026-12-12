-- TorporSim: group threat list and pull warning (F199, spec naowh-threat-meter.md; threat part of X10). Shown inside the run
-- window (Tracker.lua): one line per group member with a thin bar, the aggro line (the threat at which you pull) and "you N% to
-- pull" in its head line. A sound plays once when you pass the warning level (re-armed when you drop below it or the mob changes).
-- Forever declares UnitDetailedThreatSituation SecretWhenUnitThreatValuesRestricted: a secret threat, scaled % or raw % goes to
-- the F295 number reader, a secret tanking flag through secret select + number; unknown = that unit is skipped, never 0.
-- Off (default): only a PLAYER_LOGIN listener. On: target/roster/combat events; the two threat events only while there is a mob;
-- every trigger coalesces into one refresh 0.2 s later; a 0.5 s ticker only for a mob followed through a friendly target in combat.
-- Behaviour from the spec; nothing copied from NaowhForever.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local TH = {}
ns.Threat = TH

TH.DEFAULTS = { on = false, source = "target", pets = true, warn = true, alarmPct = 90, quietAsTank = true, show = "combat", rows = 5,
    aggroLine = true, pct = "pull" }
TH.COALESCE, TH.FOLLOW = 0.2, 0.5
-- Bear Form, Dire Bear Form, Defensive Stance (all ranks; naowh-combat-spells.json family tankForms, wago build 1.60.1.71309)
local TANK_FORMS = {}
for _, id in ipairs({ 5487, 5488, 7090, 18309, 19030, 19179, 27543, 426694, 1289546, 1294092, 9634, 1289137, 71, 1612, 7164 }) do TANK_FORMS[id] = true end
local TANK_FORM_IDS = { [5] = true, [8] = true, [18] = true } -- GetShapeshiftFormID fallback (their claim: probe 12)

local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function call(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d, e = pcall(f, ...); if ok then return a, b, c, d, e end end
local function yes(f, ...) local v = call(f, ...); return v == true or (v ~= nil and v ~= false and not secret(v) and v ~= 0) end
local function plainNum(v) return type(v) == "number" and not secret(v) end
local function inCombat() return yes(_G.InCombatLockdown) end

local function db()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB.threat
    if type(d) ~= "table" then d = {}; _G.TorporSimCharDB.threat = d end
    for k, v in pairs(TH.DEFAULTS) do if d[k] == nil then d[k] = v end end
    return d
end
function TH.Get(k) return db()[k] end
function TH.On() return db().on == true end

---------------------------------------------------------------- mob and roster
-- the watched unit (target or focus) if attackable, else its target if attackable -> mob token, followed | nil
local function pickMob()
    local w = db().source == "focus" and "focus" or "target"
    if yes(_G.UnitExists, w) and yes(_G.UnitCanAttack, "player", w) then return w, false end
    local t = w .. "target"
    if yes(_G.UnitExists, t) and yes(_G.UnitCanAttack, "player", t) then return t, true end
end

-- group tokens to read, pets after their owner; counted from the group size so empty slots are never read
function TH.Units()
    local out, pets = {}, db().pets
    local n = tonumber((call(_G.GetNumGroupMembers))) or 0
    if yes(_G.IsInRaid) then
        for i = 1, n do out[#out + 1] = "raid" .. i; if pets then out[#out + 1] = "raidpet" .. i end end
    else
        out[1] = "player"
        if pets then out[2] = "pet" end
        for i = 1, math.max(0, n - 1) do out[#out + 1] = "party" .. i; if pets then out[#out + 1] = "partypet" .. i end end
    end
    return out
end
local function ownerOf(u)
    if u == "pet" then return "player" end
    local k, i = u:match("^(%a+)pet(%d+)$")
    return k and (k .. i) or nil
end

---------------------------------------------------------------- reading
local function readers() local S = ns.Secrets; return S and (not S.IsOn or S.IsOn()) and S or nil end

-- one unit vs the mob -> row | nil, wasSecret
local function readUnit(u, mob, S, i)
    local ok, tank, _, scaled, raw, val = pcall(_G.UnitDetailedThreatSituation or error, u, mob)
    if not ok then return nil, false end
    local hid = false
    if secret(val) then hid = true; val = S and S.Large and S.Large(val, 0.01, "th:v:" .. u) or nil end
    if secret(scaled) then hid = true; scaled = S and S.Number and S.Number(scaled, 0, 100, 1, "th:s:" .. u) or nil end
    if secret(raw) then hid = true; raw = S and S.Number and S.Number(raw, 0, 300, 1, "th:r:" .. u) or nil end
    if secret(tank) then
        hid = true
        local sel = S and S.Select and S.Select(tank, 1, 0)
        local n = sel ~= nil and S.Number and S.Number(sel, 0, 1, 0.5, "th:t:" .. u) or nil
        if not plainNum(n) then tank = nil else tank = n >= 0.5 end
    end
    if tank == nil or not plainNum(val) or not plainNum(scaled) then return nil, hid end -- unknown: skip, never 0
    if val <= 0 then return nil, false end
    local owner = ownerOf(u)
    local _, cls = call(_G.UnitClass, owner or u)
    local name = call(_G.UnitName, u)
    return { unit = u, i = i, tank = tank and true or false, scaled = scaled, raw = plainNum(raw) and raw or nil, val = val,
        pet = owner ~= nil, class = not secret(cls) and cls or nil, name = type(name) == "string" and not secret(name) and name or nil }, hid
end

local function tankForm()
    for i = 1, tonumber((call(_G.GetNumShapeshiftForms))) or 0 do
        local _, active, _, spell = call(_G.GetShapeshiftFormInfo, i)
        if active == true and plainNum(spell) and TANK_FORMS[spell] then return true end
    end
    local id = call(_G.GetShapeshiftFormID)
    return plainNum(id) and TANK_FORM_IDS[id] or false
end
local function quiet() return db().quietAsTank and (call(_G.UnitGroupRolesAssigned, "player") == "TANK" or tankForm()) end
-- any addon restriction active (combat, encounter, ...); nil when the client has no such API
local function restricted()
    local R, E = _G.C_RestrictedActions, _G.Enum and _G.Enum.AddOnRestrictionType
    if not (R and type(R.GetAddOnRestrictionState) == "function" and type(E) == "table") then return nil end
    for _, t in pairs(E) do local s = call(R.GetAddOnRestrictionState, t); if s ~= nil and s ~= 0 and s ~= false then return true end end
    return false
end

---------------------------------------------------------------- refresh, warning
local state, armed, lastGuid = nil, true, nil
function TH.State() return state end

local function warn(me)
    local d = db()
    local hot = d.warn and me ~= nil and not me.tank and me.scaled >= (tonumber(d.alarmPct) or 90) and not quiet()
    if not hot then armed = true; return end
    if not armed then return end
    armed = false
    local kit = _G.SOUNDKIT and _G.SOUNDKIT.RAID_WARNING or 8959
    call(_G.PlaySound, kit, "Master")
end

function TH.Refresh()
    if not TH.On() then state = nil; return nil end
    local d = db()
    local mob = pickMob()
    local st = { rows = {}, mob = mob }
    if mob then
        local guid = call(_G.UnitGUID, mob)
        if type(guid) == "string" and not secret(guid) and guid ~= lastGuid then lastGuid = guid; armed = true end
        local S, dropped, me = readers(), 0, nil
        for i, u in ipairs(TH.Units()) do
            if yes(_G.UnitExists, u) then
                local r, hid = readUnit(u, mob, S, i)
                if r then -- in a raid you are a raidN token
                    st.rows[#st.rows + 1] = r
                    if not me and (u == "player" or (not r.pet and call(_G.UnitIsUnit, u, "player") == true)) then me = r; r.me = true end
                elseif hid then dropped = dropped + 1 end
            end
        end
        local tankMode = d.pct == "tank"
        for _, r in ipairs(st.rows) do r.pct = tankMode and r.raw or r.scaled end
        if me and not me.tank and me.scaled > 0 then
            st.mine, st.pullAt = me.scaled, me.val * 100 / me.scaled
            if d.aggroLine then
                local lp = 100 -- "pull" mode: the line is 100 by definition
                if tankMode then lp = me.raw and me.raw * 100 / me.scaled end
                st.rows[#st.rows + 1] = { line = true, i = math.huge, val = st.pullAt, pct = lp }
            end
        end
        table.sort(st.rows, function(a, b) if a.val ~= b.val then return a.val > b.val end return a.i < b.i end)
        local rank = 0
        for _, r in ipairs(st.rows) do if not r.line then rank = rank + 1; r.rank = rank end end
        st.hidden = #st.rows == 0 and dropped > 0 and restricted() ~= false
        st.combat = inCombat() or yes(_G.UnitAffectingCombat, mob)
        warn(me)
    else
        armed = true
    end
    state = st
    if ns.Tracker and ns.Tracker.Refresh then pcall(ns.Tracker.Refresh) end
    return st
end

local pending
function TH.Dirty()
    local T = _G.C_Timer
    if not (T and T.After) then return TH.Refresh() end
    if pending then return end
    pending = true
    T.After(TH.COALESCE, function() pending = false; if TH.On() then TH.Refresh() end end)
end

---------------------------------------------------------------- events
local ev, ticker, mobNow
local BASE = { "PLAYER_TARGET_CHANGED", "PLAYER_FOCUS_CHANGED", "UNIT_TARGET", "UNIT_PET", "GROUP_ROSTER_UPDATE", "PLAYER_REGEN_DISABLED",
    "PLAYER_REGEN_ENABLED", "PLAYER_ENTERING_WORLD", "ADDON_RESTRICTION_STATE_CHANGED" }
local THREAT = { "UNIT_THREAT_LIST_UPDATE", "UNIT_THREAT_SITUATION_UPDATE" }
local function events(list, on)
    if on and not ev then
        local ok, f = pcall(_G.CreateFrame or error, "Frame")
        if not ok or not f then return end
        ev = f
        pcall(f.SetScript, f, "OnEvent", function(_, e, a) local ok2, err = pcall(TH.Event, e, a); if not ok2 and ns.Diagnostics then ns.Diagnostics.Record("TorporSim Threat: " .. tostring(err)) end end)
    end
    if not ev then return end
    for _, e in ipairs(list) do pcall(on and ev.RegisterEvent or ev.UnregisterEvent, ev, e) end
end
local function follow(on)
    if on and ticker then return end
    if ticker then ticker:Cancel(); ticker = nil end
    local T = _G.C_Timer
    if on and T and T.NewTicker then ticker = T.NewTicker(TH.FOLLOW, TH.Dirty) end
end
function TH.Mob() return mobNow end

-- re-pick the mob: threat events only while there is one, the follow ticker only for a followed mob in combat
function TH.Pick()
    if not TH.On() then return end
    local mob, followed = pickMob()
    if mob and mobNow and mob ~= mobNow then armed = true end
    mobNow = mob
    events(BASE, true)
    events(THREAT, mob ~= nil)
    follow(followed and inCombat())
    TH.Dirty()
end

function TH.Event(e, a)
    if e == "PLAYER_LOGIN" then if TH.On() then TH.Pick() end return end
    if not TH.On() then return end
    if e == "UNIT_THREAT_LIST_UPDATE" then
        if not secret(a) and mobNow and call(_G.UnitIsUnit, a, mobNow) == false then return end -- a readable "other mob"
        return TH.Dirty()
    elseif e == "UNIT_THREAT_SITUATION_UPDATE" then
        if secret(a) then return end
        if a == "player" or a == "pet" then return TH.Dirty() end -- raid lists hold you as raidN
        for _, u in ipairs(TH.Units()) do if u == a then return TH.Dirty() end end
        return
    elseif e == "UNIT_TARGET" and not secret(a) and a ~= "target" and a ~= "focus" then return end
    TH.Pick()
end

function TH.SetOn(on)
    db().on = on and true or false
    if on then return TH.Pick() end
    follow(false)
    events(BASE, false); events(THREAT, false)
    state, mobNow, pending = nil, nil, nil
    if ns.Tracker and ns.Tracker.Refresh then pcall(ns.Tracker.Refresh) end
end
local CHOICES = { source = { target = true, focus = true }, show = { combat = true, threat = true, always = true }, pct = { pull = true, tank = true } }
function TH.Set(k, v)
    if k == "on" then return TH.SetOn(v) end
    if TH.DEFAULTS[k] == nil then return end
    if CHOICES[k] and not CHOICES[k][v] then return end
    if k == "alarmPct" then v = math.max(50, math.min(100, tonumber(v) or 90)) end -- scaled % tops out at 100 (= you pull)
    if k == "rows" then v = math.max(1, math.min(10, math.floor(tonumber(v) or 5))) end
    db()[k] = v
    if TH.On() then TH.Pick() end
end

---------------------------------------------------------------- run window lines (Tracker.lua)
local function visible(st)
    local s = db().show
    if s == "always" then return true end
    if s == "threat" then return #st.rows > 0 end
    return st.combat == true
end
-- {text, r, g, b, threat = bar share 0-1}; empty when off, hidden or no mob
function TH.Lines()
    local st = state
    if not (st and TH.On() and st.mob and visible(st)) then return {} end
    if st.hidden then return { { L["Threat hidden here by the game"], 0.7, 0.7, 0.7 } } end
    if #st.rows == 0 then return {} end
    local head = L["Threat"] .. (st.mine and string.format("  " .. L["you %.0f%% to pull"], st.mine) or "")
    local out = { { head, 1, 0.82, 0 } }
    local top, shown, max = st.rows[1].val, 0, db().rows
    local Th = ns.Theme
    for _, r in ipairs(st.rows) do
        local pct = r.pct and string.format("%.0f%%", r.pct) or "?"
        if r.line then
            out[#out + 1] = { "   " .. L["pull at"] .. "  " .. pct, 1, 0.3, 0.3, threat = r.val / top }
        elseif shown < max then
            shown = shown + 1
            local c = Th and Th.ClassColor and r.class and Th.ClassColor(r.class) or { 0.9, 0.9, 0.9 }
            local k = r.pet and 0.6 or 1
            local who = r.me and L["You"] or r.name or (r.pet and L["Pet"]) or "?"
            out[#out + 1] = { string.format("%d. %s%s  %s", r.rank, who, r.tank and ("  " .. L["(tanking)"]) or "", pct),
                c[1] * k, c[2] * k, c[3] * k, threat = r.val / top }
        end
    end
    return out
end

---------------------------------------------------------------- settings (Settings.lua module list)
local BOXES = {
    { "on", "Threat list in the run window (group threat on your target)" },
    { "warn", "Threat: sound when you near pulling (90%)" },
    { "pets", "Threat: list pets" },
    { "quietAsTank", "Threat: no warning as a tank (role, Bear Form, Defensive Stance)" },
    { "source", "Threat: follow my focus instead of my target" },
}
function TH.SettingsRows(f, y)
    local CF = _G.CreateFrame
    if not CF then return 0 end
    local head = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    head:SetPoint("TOPLEFT", 16, y); head:SetText(L["Threat (run window)"])
    for i, row in ipairs(BOXES) do
        local name = "TorporSimOptThreat" .. row[1]
        local cb = CF("CheckButton", name, f, "InterfaceOptionsCheckButtonTemplate")
        cb:SetPoint("TOPLEFT", 16, y - 4 - i * 24)
        local t = cb.Text or _G[name .. "Text"]
        if t then t:SetText(L[row[2]]) end
        if row[1] == "source" then cb:SetChecked(TH.Get("source") == "focus") else cb:SetChecked(TH.Get(row[1]) == true) end
        cb:SetScript("OnClick", function(self)
            local v = self:GetChecked() and true or false
            if row[1] == "source" then TH.Set("source", v and "focus" or "target") else TH.Set(row[1], v) end
        end)
    end
    return 34 + #BOXES * 24 -- heading + the rows + the last box's own height
end

---------------------------------------------------------------- login
do
    local ok, f = pcall(_G.CreateFrame or error, "Frame")
    if ok and f then
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        pcall(f.SetScript, f, "OnEvent", function() pcall(TH.Event, "PLAYER_LOGIN") end)
    end
end

---------------------------------------------------------------- John tools (F300): reads and settings; no names leave the addon
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("threat.list", { kind = "read", desc = "Group threat on your target: your % to pulling, the threat that pulls, and each member's % (class only, no names)",
        returns = "{ on, mob, hidden, mine, pull_at, rows = { 'you 90', 'WARRIOR 100 tank' } }",
        run = function()
            if not TH.On() then return { on = false } end
            local st = TH.State() or TH.Refresh() or { rows = {} } -- the last refresh; a read never re-runs the warning
            local rows = {}
            for _, r in ipairs(st.rows) do
                if not r.line and #rows < 5 then
                    rows[#rows + 1] = (r.me and "you" or (r.pet and "pet" or (r.class or "?"))) .. " " .. string.format("%.0f", r.pct or -1)
                        .. (r.tank and " tank" or "")
                end
            end
            return { on = true, mob = st.mob ~= nil, hidden = st.hidden or nil, mine = st.mine and math.floor(st.mine + 0.5),
                pull_at = st.pullAt and math.floor(st.pullAt + 0.5), rows = rows }
        end })
    Tools.Register("threat.status", { kind = "read", desc = "Threat list settings: on, warning and its level, pets, source, tank quiet",
        returns = "{ on, warn, alarm, pets, source, quiet_tank }",
        run = function() local d = db(); return { on = d.on, warn = d.warn, alarm = d.alarmPct, pets = d.pets, source = d.source, quiet_tank = d.quietAsTank } end })
    Tools.Register("threat.set_on", { kind = "action", desc = "Turn the threat list in the run window on or off",
        args = { on = { type = "boolean", req = true } }, run = function(a) TH.SetOn(a.on); return true end })
    Tools.Register("threat.set_warn", { kind = "action", desc = "Set the pull warning: level in % of pulling (50-100) and/or on/off",
        args = { pct = { type = "number", min = 50, max = 100 }, on = { type = "boolean" } },
        run = function(a) if a.pct then TH.Set("alarmPct", a.pct) end if a.on ~= nil then TH.Set("warn", a.on) end return true end })
    Tools.Register("threat.probe", { kind = "action", desc = "Log what the game gives for threat now (/tsim probe threat, 10 s); /reload saves it",
        run = function() return ns.Diagnostics and ns.Diagnostics.ThreatProbe and ns.Diagnostics.ThreatProbe() and true or false end })
end

return TH
