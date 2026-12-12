-- TorporSim fight tracker: mana per fight, last 20 kept in TorporSimDB.manaLog
-- UnitPower is a secret value in combat on some clients (compare/arith raises): reads go through ns.Safe. A fight whose power
-- turns out secret stops the OnUpdate sampler, is logged with secret=true and keeps only what is readable (duration, manaStart
-- from the last out-of-combat reading, manaEnd at PLAYER_REGEN_ENABLED).
TorporSim = TorporSim or {}
local ns = TorporSim
local Track = {}
ns.Track = Track
local MAX, BIG, cur, acc, ooc, frame = 20, 250, nil, 0, nil, nil -- BIG: a single gain above this is a potion/rune, the engine adds those itself

function Track.Log()
  TorporSimDB = TorporSimDB or {}
  TorporSimDB.manaLog = TorporSimDB.manaLog or {}
  return TorporSimDB.manaLog
end

-- player power as a plain number; nil when secret or the API is missing
local function pw(f)
  if type(f) ~= "function" then return nil end
  local ok, v = pcall(f, "player", 0)
  return ok and ns.Safe(v) or nil
end
local function now() local ok, v = pcall(GetTime); return ok and ns.Safe(v) or 0 end

local function stop() if frame then frame:SetScript("OnUpdate", nil) end end
local function arm()
  if frame then frame:SetScript("OnUpdate", ns.Guard("Track.OnUpdate", function(_, el) Track.OnUpdate(el) end, stop)) end
end

local function sample()
  local p, max = pw(UnitPower), pw(UnitPowerMax)
  if not p then cur.secret = true; stop(); return end
  if p < cur.manaMin then cur.manaMin = p end
  local d = p - cur.last
  if d < 0 then cur.spent = cur.spent - d elseif d > BIG then cur.big = cur.big + 1 -- ponytail: a potion hidden by same-sample spending is counted as regen
  else cur.regen = cur.regen + d end
  cur.last = p
  if not cur.oomAt and max and max > 0 and p < max * 0.05 then cur.oomAt = now() - cur.t0 end
end

function Track.OnEvent(event)
  if event == "PLAYER_REGEN_DISABLED" then
    local p = pw(UnitPower)
    cur = {t0 = now(), manaStart = p or ooc, manaMin = p, last = p, spent = 0, regen = 0, big = 0, secret = not p or nil}
    acc = 0
    Track.FSR.FightBegin(now())
    if p then arm() else stop() end
  elseif event == "PLAYER_REGEN_ENABLED" and cur then
    stop()
    if not cur.secret then sample() end
    local d = now() - cur.t0
    local log = Track.Log()
    local fsr = Track.FSR.FightEnd(now(), d)
    if cur.secret then
      ooc = pw(UnitPower) or ooc
      log[#log + 1] = {duration = d, manaStart = cur.manaStart, manaEnd = ooc, secret = true}
    else
      log[#log + 1] = {duration = d, manaStart = cur.manaStart, manaMin = cur.manaMin, oomAt = cur.oomAt, manaEnd = cur.last,
        spentPerSec = d > 0 and cur.spent / d or 0, regenPerSec = d > 0 and cur.regen / d or 0, bigGains = cur.big}
      ooc = cur.last
    end
    if fsr then local e = log[#log]; e.fsrCasts, e.fsrSecs, e.regenShare = fsr.casts, fsr.secs, fsr.share end
    while #log > MAX do table.remove(log, 1) end
    cur = nil
  elseif event == "PLAYER_LOGIN" then
    pcall(Track.FSR.Setup) -- five-second rule overlay: created at login, out of combat
  elseif not cur and (event == "UNIT_POWER_UPDATE" or event == "PLAYER_ENTERING_WORLD") then
    ooc = pw(UnitPower) or ooc -- the last out-of-combat reading: manaStart of a fight whose power is secret
  end
end

Track.FSR = {} -- five-second rule (F053), filled in below; declared here so the fight hooks above can call it
function Track.OnUpdate(elapsed)
  if not cur or cur.secret then return end
  acc = acc + elapsed
  if acc >= 0.5 then acc = 0; sample() end
end

---------------------------------------------------------------- five-second rule spark + regen ticks (F053)
-- After a mana-costing cast, spirit regen pauses 5 s; the spark sweeps the player mana bar over that window, optional ticks show
-- the ~2 s server regen cadence. Never reads a mana amount (secret in combat): only casts, the cost cache and "MANA" power updates.
-- Cost cache: TorporSimCharDB.fsr.costs[spellID] = true|false, filled out of combat; a secret cost in combat falls back to it.
local FSR = Track.FSR
local WINDOW, TICK = 5, 2
local MANA_CLASS_OFF = { WARRIOR = true, ROGUE = true }
local env, st, fframe, overlay, spark, driver = {}, {}, nil, nil, nil, nil

local function plain(v) local f = _G.issecretvalue; return not (type(f) == "function" and f(v)) end
local function opts()
  if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
  local c = _G.TorporSimCharDB
  if type(c.fsr) ~= "table" then c.fsr = {} end
  if type(c.fsr.costs) ~= "table" then c.fsr.costs = {} end
  if type(c.fsr.opts) ~= "table" then c.fsr.opts = {} end
  if c.fsr.opts.spark == nil then c.fsr.opts.spark = true end
  return c.fsr
end
local function clock() return env.now and env.now() or now() end
local function busy() return env.inCombat and env.inCombat() or false end

function FSR.Busy() return busy() end
function FSR.Reset() env, st, fframe, overlay, spark, driver = {}, {pending = {}, starts = {}}, nil, nil, nil, nil; FSR.active = nil end
FSR.Reset()

-- 1 = costs mana, 0 = does not, nil = unreadable (secret, missing API or an error)
local function classify(id)
  if not env.cost then return nil end
  local ok, list = pcall(env.cost, id)
  if not ok or type(list) ~= "table" or not plain(list) then return nil end
  local sawMana
  for _, e in ipairs(list) do
    if type(e) ~= "table" then return nil end
    local ty, c = e.type, e.cost
    if not plain(ty) or not plain(c) then return nil end
    if ty == 0 and type(c) == "number" and c > 0 then sawMana = true end
  end
  return sawMana and 1 or 0
end
local function learn(id)
  local o, c = opts(), classify(id)
  if c == 1 then o.costs[id] = true
  elseif c == 0 and o.costs[id] == nil then o.costs[id] = false end
  return c
end
local function costsMana(id)
  local c = learn(id)
  if c then return c == 1 end
  if opts().costs[id] == true then return true end
  if opts().costs[id] == nil then st.pending[id] = true end
  return false
end

local function shownNow()
  if not (st.ws or st.sweepS) or st.formOff or busy() or not opts().opts.spark then return false end
  return true
end
function FSR.Window() return st.ws, st.we end
function FSR.Sweep() return st.sweepS end
function FSR.Running() return (st.ws or st.sweepS) and true or false end
function FSR.SparkShown() return shownNow() end
function FSR.Pending() return st.pending end
-- 0..1 across the running window or tick sweep
function FSR.Progress()
  local t = clock()
  if st.ws then return math.min(1, (t - st.ws) / WINDOW) end
  if st.sweepS then return math.min(1, (t - st.sweepS) / TICK) end
  return 0
end
-- counts and booleans only (John tool)
function FSR.State()
  local n, p = 0, 0
  for _ in pairs(opts().costs) do n = n + 1 end
  for _ in pairs(st.pending) do p = p + 1 end
  local o = opts().opts
  return { active = FSR.active == true, spark = o.spark == true, ticks = o.ticks == true, running = FSR.Running(), cached = n, pending = p }
end

local function paint()
  if not overlay then return end
  if shownNow() then
    pcall(overlay.SetValue, overlay, FSR.Progress())
    pcall(overlay.Show, overlay)
  else pcall(overlay.Hide, overlay) end
end
local function drive()
  if not driver then return end
  if FSR.Running() then
    driver:SetScript("OnUpdate", ns.Guard("Track.FSR.OnUpdate", function() FSR.Update() end))
  else driver:SetScript("OnUpdate", nil) end
end
local function startSweep(at) st.ws, st.we, st.sweepS, st.sweepE, st.saw = nil, nil, at, at + TICK, false end
local function idle() st.ws, st.we, st.sweepS, st.sweepE, st.saw = nil, nil, nil, nil, false end

-- advance the window and tick state to the clock; called each frame while running
function FSR.Update()
  local t = clock()
  if st.ws and t >= st.we then
    local e = st.we
    if opts().opts.ticks then startSweep(e) else idle() end
  end
  if st.sweepS and t >= st.sweepE then
    if st.saw then
      local at = st.sweepE
      if t - at >= TICK then at = t end -- hitch or loading screen: restart from now
      startSweep(at)
    else idle() end
  end
  paint(); drive()
end

local function onCast(id)
  if type(id) ~= "number" or not plain(id) then return end
  if not costsMana(id) then return end
  local t = clock()
  st.ws, st.we, st.sweepS, st.sweepE, st.saw = t, t + WINDOW, nil, nil, false
  if st.fight then st.starts[#st.starts + 1] = t end
  paint(); drive()
end

local function rebuild()
  st.dirty, st.queued = false, false
  if busy() or not env.book then st.dirty = true; return end
  local ok, ids = pcall(env.book)
  if not ok or type(ids) ~= "table" then return end
  for _, id in ipairs(ids) do learn(id) end
end
local function queueRebuild()
  st.dirty = true
  if busy() or st.queued then return end
  st.queued = true
  local d = env.defer or (_G.C_Timer and _G.C_Timer.After and function(fn) _G.C_Timer.After(0, fn) end)
  if d then d(function() if st.dirty then rebuild() end st.queued = false end) else rebuild() end
end

local function formCheck()
  local ok, p = pcall(env.displayPower or function() return "MANA" end)
  st.formOff = ok and plain(p) and p ~= nil and p ~= "MANA" and p ~= 0 or false
  paint()
end

function FSR.OnEvent(ev, unit, a, spellID)
  if not FSR.active then return end
  if ev == "UNIT_SPELLCAST_SUCCEEDED" then if unit == "player" then onCast(spellID) end
  elseif ev == "UNIT_POWER_UPDATE" then
    if unit ~= "player" or (a ~= nil and plain(a) and a ~= "MANA") then return end -- the token is read, never the amount
    if st.sweepS then st.saw = true
    elseif not st.ws and opts().opts.ticks then startSweep(clock()); paint(); drive() end
  elseif ev == "SPELLS_CHANGED" or ev == "PLAYER_ENTERING_WORLD" then queueRebuild()
  elseif ev == "PLAYER_REGEN_ENABLED" then
    for id in pairs(st.pending) do if learn(id) then st.pending[id] = nil end end
    if st.dirty then rebuild() end
    paint()
  elseif ev == "UNIT_DISPLAYPOWER" or ev == "UPDATE_SHAPESHIFT_FORM" then formCheck() end
end

-- the game's player mana bar: getter first, then the nested content path
local function manaBar()
  local pf = _G.PlayerFrame
  local b = _G.PlayerFrameManaBar
  if not b and type(pf) == "table" then
    local ok, v = pcall(function() return pf.PlayerFrameContent.PlayerFrameContentMain.ManaBarArea.ManaBar end)
    b = ok and v or nil
  end
  return b
end
local function dock()
  if overlay or busy() or not CreateFrame then return end
  local bar = env.bar or manaBar()
  if not bar then return end -- no bar found: spark off, Track stats still run
  local ok = pcall(function()
    overlay = CreateFrame("StatusBar", nil, bar)
    overlay:SetAllPoints(bar)
    overlay:SetMinMaxValues(0, 1)
    overlay:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
    local fill = overlay:GetStatusBarTexture()
    if fill then fill:SetAlpha(0) end
    spark = overlay:CreateTexture(nil, "OVERLAY")
    spark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
    spark:SetBlendMode("ADD")
    spark:SetSize(16, 32)
    spark:SetPoint("CENTER", fill or overlay, "RIGHT", 0, 0)
    overlay:Hide()
  end)
  if not ok then overlay = nil end
end

local function setPowerEvent()
  if not fframe then return end
  if opts().opts.ticks then pcall(fframe.RegisterUnitEvent, fframe, "UNIT_POWER_UPDATE", "player")
  else pcall(fframe.UnregisterEvent, fframe, "UNIT_POWER_UPDATE") end
end
function FSR.SetOpt(k, v)
  if k ~= "spark" and k ~= "ticks" then return false end
  opts().opts[k] = v and true or false
  if k == "ticks" then setPowerEvent() end
  if k == "ticks" and not v and st.sweepS then idle() drive() end
  paint()
  return true
end

-- env: class, now, cost, book, inCombat, defer, displayPower, bar (tests inject; defaults use the game API)
function FSR.Setup(e)
  FSR.Reset()
  env = e or {}
  env.class = env.class or select(2, pcall(function() return select(2, UnitClass("player")) end))
  if env.class == nil or MANA_CLASS_OFF[env.class] or not CreateFrame then return false end
  if not env.now then env.now = now end
  if not env.inCombat then env.inCombat = function() local f = _G.InCombatLockdown; return f and f() and true or false end end
  if not env.cost then env.cost = function(id) return _G.C_Spell and _G.C_Spell.GetSpellPowerCost and _G.C_Spell.GetSpellPowerCost(id) end end
  if not env.displayPower then env.displayPower = function()
    local f = _G.UnitPowerType; if not f then return "MANA" end
    local _, token = f("player"); return token or "MANA"
  end end
  if not env.book then env.book = function()
    local ids, SB = {}, _G.C_SpellBook
    if not (SB and SB.GetNumSpellBookSkillLines and SB.GetSpellBookSkillLineInfo and SB.GetSpellBookItemInfo) then return ids end
    for line = 1, SB.GetNumSpellBookSkillLines() do
      local info = SB.GetSpellBookSkillLineInfo(line)
      if info then for i = info.itemIndexOffset + 1, info.itemIndexOffset + info.numSpellBookItems do
        local item = SB.GetSpellBookItemInfo(i, 0)
        if item and item.spellID and not item.isPassive then ids[#ids + 1] = item.spellID end
      end end
    end
    return ids
  end end
  opts()
  FSR.active = true
  st.pending, st.starts = {}, {}
  fframe = CreateFrame("Frame")
  driver = CreateFrame("Frame")
  pcall(fframe.RegisterUnitEvent, fframe, "UNIT_SPELLCAST_SUCCEEDED", "player") -- always: the per-fight record needs it and the spark can be switched on at runtime
  for _, ev in ipairs({ "PLAYER_REGEN_ENABLED", "SPELLS_CHANGED", "PLAYER_ENTERING_WORLD" }) do pcall(fframe.RegisterEvent, fframe, ev) end
  pcall(fframe.RegisterUnitEvent, fframe, "UNIT_DISPLAYPOWER", "player") -- unknown on some clients
  setPowerEvent()
  fframe:SetScript("OnEvent", ns.Guard("Track.FSR.OnEvent", function(_, ev, ...) FSR.OnEvent(ev, ...) end))
  dock()
  return true
end

-- per-fight record: windows are the union of the casts' 5 s spans (a restart cuts the previous one), clipped to the fight
function FSR.FightBegin(t0)
  if not FSR.active then return end
  st.fight, st.t0, st.starts = true, t0, {}
  if st.ws then st.carried = st.ws else st.carried = nil end
end
function FSR.FightEnd(t1, dur)
  if not FSR.active or not st.fight then return nil end
  st.fight = false
  local list, n = {}, #st.starts
  if st.carried then list[1] = st.carried end
  for _, s in ipairs(st.starts) do list[#list + 1] = s end
  local secs = 0
  for i, s in ipairs(list) do
    local e = math.min(s + WINDOW, list[i + 1] or math.huge, t1)
    local from = math.max(s, st.t0) -- the end comes from the real start, only the counted part is clipped to the fight
    if e > from then secs = secs + (e - from) end
  end
  secs = math.floor(secs * 10 + 0.5) / 10
  local share = dur > 0 and math.floor((1 - secs / dur) * 100 + 0.5) or nil
  return { casts = n, secs = secs, share = share }
end

if CreateFrame then
  local f = CreateFrame("Frame")
  frame = f
  f:RegisterEvent("PLAYER_REGEN_DISABLED")
  f:RegisterEvent("PLAYER_REGEN_ENABLED")
  f:RegisterEvent("PLAYER_ENTERING_WORLD")
  pcall(f.RegisterUnitEvent, f, "UNIT_POWER_UPDATE", "player") -- unknown event names raise on some clients
  f:SetScript("OnEvent", ns.Guard("Track.OnEvent", function(_, ev) Track.OnEvent(ev) end))
  f:RegisterEvent("PLAYER_LOGIN")
end
