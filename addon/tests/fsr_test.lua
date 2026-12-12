-- Five-second rule spark + regen ticks (F053, spec five-second-rule.md s6). Fake clock, fake APIs. luajit addon/tests/fsr_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local t, regs, made = 0, 0, 0
function GetTime() return t end
local function newFrame()
  local f = {shown = false, scripts = {}, events = {}}
  return setmetatable(f, {__index = function(s, k)
    if k == "RegisterEvent" or k == "RegisterUnitEvent" then return function(self, e) regs = regs + 1; self.events[e] = true end end
    if k == "UnregisterEvent" then return function(self, e) self.events[e] = nil end end
    if k == "SetScript" then return function(self, n, fn) self.scripts[n] = fn end end
    if k == "Show" then return function(self) self.shown = true end end
    if k == "Hide" then return function(self) self.shown = false end end
    if k == "IsShown" then return function(self) return self.shown end end
    if k == "SetValue" then return function(self, v) self.value = v end end
    return function(self) return self end
  end})
end
local frames = {}
function CreateFrame() made = made + 1; local f = newFrame(); frames[#frames + 1] = f; return f end
UIParent = newFrame()
TorporSim = {}
loadfile(here .. "/TorporSim/Json.lua")("TorporSim", TorporSim)
loadfile(here .. "/TorporSim/Theme.lua")("TorporSim", TorporSim)
function TorporSim.BuildExport() return "EXPORT" end
dofile(here .. "/TorporSim/Track.lua")
local Track = TorporSim.Track
local F = Track.FSR
local function eq(a, b, m) if a ~= b then error((m or "") .. " got " .. tostring(a) .. " want " .. tostring(b), 2) end end

local costs, passes, deferred, combat, display
local function setup(class, o)
  t, regs, made = 0, 0, 0
  costs, passes, deferred, combat, display = {}, 0, {}, false, "MANA"
  TorporSimCharDB = {}
  TorporSimDB = {}
  local env = {
    class = class or "PRIEST",
    now = function() return t end,
    cost = function(id) return costs[id] end,
    book = function() passes = passes + 1; local l = {} for id in pairs(costs) do l[#l + 1] = id end return l end,
    inCombat = function() return combat end,
    defer = function(fn) deferred[#deferred + 1] = fn end,
    displayPower = function() return display end,
  }
  for k, v in pairs(o or {}) do env[k] = v end
  F.Reset()
  return F.Setup(env)
end
local function flush() local d = deferred; deferred = {}; for _, fn in ipairs(d) do fn() end end
local function cast(id) F.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "player", "g", id) end
local MANA = {{type = 0, cost = 50}}

function test_mana_cast_starts_window()
  setup(); costs[100] = MANA
  t = 10; cast(100)
  local s, e = F.Window()
  eq(s, 10); eq(e, 15); assert(F.SparkShown())
end
function test_default_in_combat_follows_the_client()
  setup("PRIEST", {inCombat = false})
  _G.InCombatLockdown = function() return true end
  eq(F.Busy(), true, "no injected env: busy follows InCombatLockdown")
  _G.InCombatLockdown = function() return false end
  eq(F.Busy(), false)
  _G.InCombatLockdown = nil
end
function test_carried_window_ends_at_its_real_end()
  setup(); costs[100] = MANA
  t = 6; cast(100)          -- window 6..11
  t = 10; F.FightBegin(10)  -- pull 1 s before it ends
  local r = F.FightEnd(30, 20)
  eq(r.secs, 1, "only the 1 s of the carried window inside the fight")
end
function test_second_cast_restarts()
  setup(); costs[100] = MANA
  t = 10; cast(100); t = 13; cast(100)
  eq(select(2, F.Window()), 18)
end
function test_non_mana_cast_ignored()
  setup(); costs[100] = {{type = 1, cost = 30}}; costs[101] = {{type = 0, cost = 0}}
  t = 10; cast(100); cast(101)
  eq(F.Window(), nil); assert(not F.SparkShown())
end
function test_secret_cost_uses_cache()
  setup()
  local realSecret = _G.issecretvalue
  local sec = {}
  _G.issecretvalue = function(v) return v == sec end
  costs[100] = {{type = 0, cost = sec}}
  TorporSimCharDB.fsr.costs[100] = true
  t = 10; cast(100)
  eq(F.Window(), 10, "cached true opens window")
  setup(); costs[100] = {{type = 0, cost = sec}}
  t = 10; cast(100)
  eq(F.Window(), nil, "no cache, no window"); assert(F.Pending()[100])
  _G.issecretvalue = realSecret
end
function test_pending_resolved_after_combat()
  setup()
  local sec = {}
  _G.issecretvalue = function(v) return v == sec end
  costs[100] = {{type = 0, cost = sec}}
  cast(100); assert(F.Pending()[100])
  costs[100] = MANA
  F.OnEvent("PLAYER_REGEN_ENABLED")
  eq(TorporSimCharDB.fsr.costs[100], true); eq(next(F.Pending()), nil)
  _G.issecretvalue = nil
end
function test_cache_never_downgrades_true()
  setup(); TorporSimCharDB.fsr.costs[100] = true
  costs[100] = {{type = 1, cost = 5}}
  cast(100); F.OnEvent("SPELLS_CHANGED"); flush()
  eq(TorporSimCharDB.fsr.costs[100], true)
end
function test_rebuild_coalesced()
  setup(); costs[100] = MANA
  for _ = 1, 5 do F.OnEvent("SPELLS_CHANGED") end
  eq(passes, 0); flush(); eq(passes, 1)
  combat = true
  F.OnEvent("SPELLS_CHANGED"); flush(); eq(passes, 1, "none in combat")
  combat = false
  F.OnEvent("PLAYER_REGEN_ENABLED"); flush(); eq(passes, 2)
end
local function ticksOn() F.SetOpt("ticks", true) end
function test_ticks_chain_without_drift()
  setup(); costs[100] = MANA; ticksOn()
  t = 10; cast(100)
  t = 15.02; F.Update()
  eq(F.Sweep(), 15, "first sweep from window end, not now")
  t = 15.5; F.OnEvent("UNIT_POWER_UPDATE", "player", "MANA")
  t = 17.02; F.Update()
  eq(F.Sweep(), 17, "chained")
  t = 17.3; F.OnEvent("UNIT_POWER_UPDATE", "player", "MANA")
  t = 19.01; F.Update(); eq(F.Sweep(), 19)
end
function test_ticks_stop_when_full()
  setup(); costs[100] = MANA; ticksOn()
  t = 10; cast(100); t = 15; F.Update(); t = 15.5; F.OnEvent("UNIT_POWER_UPDATE", "player", "MANA")
  t = 17; F.Update(); t = 19; F.Update()
  eq(F.Sweep(), nil, "idle"); assert(not F.SparkShown()); assert(not F.Running())
end
function test_ticks_restart_after_hitch()
  setup(); costs[100] = MANA; ticksOn()
  t = 10; cast(100); t = 15; F.Update(); t = 15.5; F.OnEvent("UNIT_POWER_UPDATE", "player", "MANA")
  t = 20; F.Update()
  eq(F.Sweep(), 20, "restart from now")
end
function test_warrior_registers_nothing()
  local ok = setup("WARRIOR")
  eq(ok, false); eq(regs, 0); eq(made, 0)
end
function test_form_switch_hides_keeps_timer()
  setup("DRUID"); costs[100] = MANA
  t = 10; cast(100)
  t = 11; display = "ENERGY"; F.OnEvent("UNIT_DISPLAYPOWER", "player")
  assert(not F.SparkShown()); eq(select(2, F.Window()), 15)
  t = 12; display = "MANA"; F.OnEvent("UNIT_DISPLAYPOWER", "player")
  assert(F.SparkShown()); eq(F.Progress(), 2 / 5)
end
function test_never_reads_power_amount()
  UnitPower = function() error("UnitPower read") end
  UnitPowerMax = function() error("UnitPowerMax read") end
  setup(); costs[100] = MANA; ticksOn()
  t = 10; cast(100); t = 15; F.Update(); t = 15.5; F.OnEvent("UNIT_POWER_UPDATE", "player", "MANA"); t = 17; F.Update(); t = 19; F.Update()
  UnitPower, UnitPowerMax = nil, nil
end
function test_track_regen_share()
  setup(); costs[100] = MANA
  t = 100; Track.OnEvent("PLAYER_REGEN_DISABLED")
  t = 110; cast(100); t = 113; cast(100)
  t = 160; Track.OnEvent("PLAYER_REGEN_ENABLED")
  local e = Track.Log()[#Track.Log()]
  eq(e.fsrCasts, 2); eq(e.fsrSecs, 8); eq(e.regenShare, 87)
end
function test_tools_state_counts_only()
  setup(); costs[100] = MANA; cast(100)
  local s = F.State()
  eq(type(s.active), "boolean"); eq(type(s.cached), "number"); eq(type(s.pending), "number")
  for k, v in pairs(s) do assert(type(v) == "boolean" or type(v) == "number", k) end
end
function test_john_tools_registry()
  loadfile(here .. "/TorporSim/Tools.lua")("TorporSim", TorporSim)
  setup(); costs[100] = MANA; cast(100)
  local r = TorporSim.Tools.Call("fsr.state", {})
  assert(r.ok, tostring(r.err)); eq(r.r.running, true); eq(r.r.cached, 1)
  for k, v in pairs(r.r) do assert(type(v) == "boolean" or type(v) == "number", k) end
  assert(TorporSim.Tools.Call("fsr.set_ticks", { on = true }).ok); eq(F.State().ticks, true)
  assert(TorporSim.Tools.Call("fsr.set_spark", { on = false }).ok); eq(F.State().spark, false)
  assert(not TorporSim.Tools.Call("fsr.set_ticks", { on = "yes" }).ok, "schema")
  for _, t in ipairs(TorporSim.Tools.List()) do if t.name:find("^fsr%.") then assert(t.kind ~= "prepare") end end
end
-- wave 13 review r1: the cast event is registered whatever the spark option says (spark switched on at runtime, per-fight record with it off)
function test_cast_event_registered_with_the_spark_off()
  for k in pairs(frames) do frames[k] = nil end
  setup(); costs[100] = MANA
  TorporSimCharDB.fsr = { costs = {}, opts = { spark = false } }
  for k in pairs(frames) do frames[k] = nil end
  F.Reset(); eq(F.Setup({ class = "PRIEST", now = function() return t end, cost = function(id) return costs[id] end, book = function() return {} end,
    inCombat = function() return false end, defer = function(fn) fn() end, displayPower = function() return "MANA" end }), true)
  local got
  for _, f in ipairs(frames) do if f.events.UNIT_SPELLCAST_SUCCEEDED then got = true end end
  assert(got, "UNIT_SPELLCAST_SUCCEEDED not registered with the spark off")
  F.SetOpt("spark", true); t = 10; cast(100)
  assert(F.SparkShown(), "spark switched on at runtime shows on the next cast")
end
local run = {}
for k, v in pairs(_G) do if k:find("^test_") then run[k] = v end end
if not arg or not (arg[0] or ""):find("run.lua") then
  local names = {} for k in pairs(run) do names[#names + 1] = k end table.sort(names)
  local bad = 0
  for _, n in ipairs(names) do local ok, e = pcall(run[n]); print((ok and "ok   " or "FAIL ") .. n .. (ok and "" or ": " .. tostring(e))); if not ok then bad = bad + 1 end end
  os.exit(bad == 0 and 0 or 1)
end
