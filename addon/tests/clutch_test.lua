-- Clutch / last-10% survival awards (F105): own health low, own defensive aura, award, bounded log, John tools.
-- Standalone: luajit addon/tests/clutch_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local T = {}
local SEC = {}
local function boom() error("attempt to compare/arith a secret (test)", 2) end
for _, k in ipairs({ "__lt", "__le", "__add", "__sub", "__mul", "__div", "__unm", "__concat", "__eq", "__len" }) do SEC[k] = boom end
local function secret(v) return setmetatable({ v = v }, SEC) end
local function load()
  local ns = {}
  _G.TorporSim = ns
  _G.TorporSimDB = {}
  _G.issecretvalue = function(v) return getmetatable(v) == SEC end
  _G.UnitHealth, _G.UnitHealthMax = function() return 100 end, function() return 1000 end
  for _, f in ipairs({ "Compat", "Awards", "RunCard", "Tools" }) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  return ns, ns.Awards.Clutch
end

function T.test_reads_plain_health_fraction()
  local ns, CL = load()
  local p, state = CL.Read("player")
  assert(p == 0.1 and state == "plain", tostring(p) .. tostring(state))
end

function T.test_secret_health_without_reader_is_blocked_and_never_compared()
  local ns, CL = load()
  _G.UnitHealth, _G.UnitHealthMax = function() return secret(50) end, function() return secret(1000) end
  local p, state = CL.Read("player")
  assert(p == nil and state == "blocked", tostring(p) .. tostring(state))
  local rec = {}
  CL.Sample(rec, 10)            -- must not error
  assert(rec.clutch and rec.clutch.blocked == 1 and rec.clutch.low == nil)
end

function T.test_secret_health_via_adapter_reader()
  local ns, CL = load()
  _G.UnitHealth = function() return secret(50) end
  CL.reader = function() return 0.05, "secret" end -- adapter: a secret-safe reader (Secrets.lua) answers in fractions
  local rec = {}
  CL.Sample(rec, 10)
  assert(rec.clutch.low == 0.05 and rec.clutch.blocked == nil)
end

function T.test_sample_keeps_the_lowest_and_counts_a_burn_only_when_low()
  local ns, CL = load()
  local rec, hp, aura = {}, 0.5, false
  CL.reader = function() return hp, "plain" end
  CL.auraReader = function() return aura end
  CL.Sample(rec, 1); assert(rec.clutch.low == 0.5 and not rec.clutch.burn)
  hp, aura = 0.08, true; CL.Sample(rec, 2)
  assert(rec.clutch.low == 0.08 and rec.clutch.burn == true)
  hp, aura = 0.9, true; CL.Sample(rec, 3)
  assert(rec.clutch.low == 0.08)
  local r2 = {}
  hp, aura = 0.5, true; CL.Sample(r2, 1)
  assert(not r2.clutch.burn, "a defensive aura at high health is no clutch burn")
end

function T.test_off_switch_stops_sampling()
  local ns, CL = load()
  CL.SetOn(false)
  CL.reader = function() return 0.01, "plain" end
  local rec = {}
  CL.Sample(rec, 1)
  assert(rec.clutch == nil)
end

function T.test_lastdance_and_clutchburn_awards_for_me_only()
  local ns = load()
  local ms = {
    { name = "Me", class = "WARRIOR", unit = "player", me = true, dmg = 1e5, heal = 0, taken = 1e5, deaths = 0, loot = 0, ups = 0, clutch = { low = 0.06, burn = false } },
    { name = "Ann", class = "PRIEST", unit = "party1", dmg = 2e5, heal = 3e5, taken = 1e5, deaths = 0, loot = 0, ups = 0, clutch = { low = 0.01, burn = true } },
  }
  local def = {}
  for _, d in ipairs(ns.Awards.DEFS) do def[d[1]] = d[7] end
  local function sc(id, m) return def[id](m, {}) end
  assert(sc("lastdance", ms[1]) > 0 and sc("clutchburn", ms[1]) == 0)
  assert(sc("lastdance", ms[2]) == 0 and sc("clutchburn", ms[2]) == 0, "other players' clutch data is never read")
  ms[1].clutch.burn = true
  assert(sc("clutchburn", ms[1]) > 0)
  ms[1].deaths = 1
  assert(sc("lastdance", ms[1]) == 0 and sc("clutchburn", ms[1]) == 0)
  -- minor weights: they never outrank Top Dog in a tie-level pick
  local a = ns.Awards.Compute({ members = ms, dead = 2, total = 2, secs = 600 })
  for _, x in ipairs(a) do assert(x.who ~= "Me" or (x.id ~= "lastdance" and x.id ~= "clutchburn"), x.id) end
end

function T.test_catalogue_has_the_awards()
  local ns = load()
  local n = 0
  for _, c in ipairs(ns.Awards.CATALOGUE) do if c.id == "lastdance" or c.id == "clutchburn" then n = n + 1 end end
  assert(n == 2, n)
end

function T.test_snapshot_gives_clutch_to_me_only()
  local ns, CL = load()
  _G.UnitExists = function(u) return u == "player" or u == "party1" end
  _G.UnitName = function(u) return u == "player" and "Me" or "Ann" end
  local r = { clutch = { low = 0.04, burn = true }, deaths = {} }
  local ms = ns.Awards.Snapshot(r)
  for _, m in ipairs(ms) do
    if m.me then assert(m.clutch and m.clutch.low == 0.04) else assert(m.clutch == nil) end
  end
  _G.UnitExists, _G.UnitName = nil, nil
end

function T.test_record_is_bounded_owner_only_and_has_no_names()
  local ns, CL = load()
  for i = 1, CL.LOG_MAX + 15 do CL.Record({ clutch = { low = 0.05, burn = true }, inst = "Dungeon" .. i, when = i }, true) end
  local log = _G.TorporSimDB.clutch.log
  assert(#log == CL.LOG_MAX, #log)
  assert(log[#log].inst == "Dungeon" .. (CL.LOG_MAX + 15), log[#log].inst)
  for _, e in ipairs(log) do for k in pairs(e) do assert(({ t = 1, low = 1, burn = 1, inst = 1, survived = 1 })[k], k) end end
  assert(log[1].low == 5, log[1].low) -- whole percent, never a float
  CL.Record({ clutch = { low = 0.5 }, when = 1 }, true)
  assert(#_G.TorporSimDB.clutch.log == CL.LOG_MAX) -- a run that never went low is not logged
  CL.Record({}, true)
end

function T.test_john_tools()
  local ns, CL = load()
  CL.RegisterTools()
  local TL = ns.Tools
  for _, n in ipairs({ "clutch.recent", "clutch.set_tracking", "clutch.forget" }) do assert(TL.reg[n], n) end
  assert(TL.reg["clutch.recent"].kind == "read")
  CL.Record({ clutch = { low = 0.07, burn = true }, inst = "Deadmines", when = 5 }, true)
  local r = TL.reg["clutch.recent"].run({})
  assert(#r.runs == 1 and r.runs[1].low == 7 and r.runs[1].burn == true and r.on == true)
  TL.reg["clutch.set_tracking"].run({ on = false })
  assert(CL.IsOn() == false)
  TL.reg["clutch.forget"].run({})
  assert(#_G.TorporSimDB.clutch.log == 0)
  CL.RegisterTools() -- idempotent
end

function T.test_record_skips_a_run_where_the_player_died()
  -- real shape: TR.EndRun never sets rec.deaths; the own death lives on the m.me member (AW.Snapshot merges the L["You"] count)
  local ns, CL = load()
  CL.Record({ clutch = { low = 0.05 }, members = { { name = "Me", me = true, deaths = 1 }, { name = "Ann", deaths = 0 } }, inst = "X", when = 1 }, true)
  assert(not _G.TorporSimDB.clutch or #_G.TorporSimDB.clutch.log == 0, "a death run is not a survival")
  CL.Record({ clutch = { low = 0.05 }, members = { { name = "Me", me = true, deaths = 0 }, { name = "Ann", deaths = 2 } }, inst = "X", when = 2 }, true)
  assert(#_G.TorporSimDB.clutch.log == 1, "another member's death does not matter")
end

function T.test_sample_skips_dead_or_ghost_and_zero_health()
  local ns, CL = load()
  local rec = {}
  CL.reader = function() return 0, "plain" end
  _G.UnitIsDeadOrGhost = function() return true end
  CL.Sample(rec, 1)
  assert(rec.clutch == nil or rec.clutch.low == nil, "dead player is not a low")
  _G.UnitIsDeadOrGhost = function() return false end
  CL.Sample(rec, 2)
  assert(rec.clutch == nil or rec.clutch.low == nil, "zero health is not a low")
  CL.reader = function() return 0.05, "plain" end
  CL.Sample(rec, 3)
  assert(rec.clutch.low == 0.05)
  _G.UnitIsDeadOrGhost = nil
end

function T.test_read_with_secret_reader_value_does_not_touch_it()
  local ns, CL = load()
  CL.reader = function() return secret(0.5), "secret" end
  _G.UnitHealth = function() return secret(5) end
  local p, st = CL.Read("player")
  assert(p == nil and st == "blocked", tostring(p) .. tostring(st))
end

function T.test_clutch_weights_stay_below_existing_pve_headliners()
  local ns = load()
  local w = {}
  for _, c in ipairs(ns.Awards.DEFS or {}) do w[c[1]] = c[6] end
  assert(w.lastdance, "AW.DEFS must be exposed")
  assert(w.lastdance < w.topdog and w.clutchburn < w.topdog and w.clutchburn < w.carry, w.lastdance .. "/" .. w.clutchburn)
end

return T
