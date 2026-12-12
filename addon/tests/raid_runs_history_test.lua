-- F102: raid runs in History with their podium, privacy-safe podium reads, John tools runs.raids / runs.podium / runs.open_raids.
-- luajit addon/tests/raid_runs_history_test.lua
local here = ((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$")) or ".") .. "/.."
local T = {}

local function load()
  local ns = {}
  _G.TorporSim = ns
  _G.TorporSimDB = {}
  _G.TorporSimCharDB = nil
  for _, f in ipairs({ "Compat", "Json", "Settings", "Awards", "RunCard", "History", "Tools" }) do assert(loadfile(here .. "/TorporSim/" .. f .. ".lua"))("TorporSim", ns) end
  return ns
end

local function seed(ns)
  local db = _G.TorporSimDB
  db.chars = { ["Me-Realm"] = { runs = {
    { id = "1-100", inst = 1, title = "Deadmines", when = 100, dur = 900, bosses = 4, deaths = 0, slots = {} },
    { id = "2-200", inst = 2, title = "Karazhan", when = 200, dur = 3600, bosses = 5, total = 11, deaths = 4, raid = true, size = 10, guild = true, wipes = 2, slots = {},
      podium = { dmg = { { name = "Ann", class = "MAGE", v = 52000, guild = true }, { name = "Zed", class = "ROGUE", v = 41000, guild = false }, { name = "Bob", class = "WARRIOR", v = 30000, guild = true } },
                 heal = { { name = "Cy", class = "PRIEST", v = 9000 } } },
      bossPods = { { boss = "Attumen", dmg = { { name = "Zed", class = "ROGUE", v = 9000, guild = false } } } } },
  } } }
  ns.CharKey = function() return "Me-Realm" end
end

function T.test_raid_runs_lists_only_raids_newest_first_with_podium_lines()
  local ns = load(); seed(ns)
  local rr = ns.RunCard.RaidRuns(5)
  assert(#rr == 1 and rr[1].title == "Karazhan" and rr[1].size == 10 and rr[1].wipes == 2, "only the raid run")
  local lines = ns.RunCard.PodiumLines(rr[1])
  assert(lines[1]:find("Damage", 1, true) and lines[1]:find("1. Ann 52K", 1, true), lines[1])
  assert(lines[1]:find("2. Non-guild Rogue 41K", 1, true) and not lines[1]:find("Zed", 1, true), "outsider anonymous: " .. lines[1])
end

function T.test_sections_has_a_raid_runs_section()
  local ns = load(); seed(ns)
  local found
  for _, s in ipairs(ns.RunCard.Sections()) do if s.key == "raids" then found = s end end
  assert(found and found.title and #found.rows >= 2, "raid section with run row and podium row")
  assert(found.rows[1]:find("Karazhan", 1, true) and found.rows[1]:find("10", 1, true))
  for _, r in ipairs(found.rows) do assert(not r:find("Zed", 1, true) and not r:find("%%d")) end
end

function T.test_entries_without_guild_flag_are_anonymous()
  local ns = load(); seed(ns)
  local e = { podium = { dmg = { { name = "Old", class = "HUNTER", v = 1000 } } } }
  local l = ns.RunCard.PodiumLines(e)
  assert(l[1]:find("Non-guild Hunter", 1, true) and not l[1]:find("Old", 1, true), l[1])
end

function T.test_john_tools_for_raid_runs()
  local ns = load(); seed(ns)
  local TL = ns.Tools
  for _, n in ipairs({ "runs.raids", "runs.podium", "runs.open_raids" }) do assert(TL.reg[n], n .. " registered"); assert(not TL.ProtectedName(n) or TL.reg[n].kind == "prepare") end
  assert(TL.reg["runs.raids"].kind == "read" and TL.reg["runs.podium"].kind == "read")
  local r = TL.Call("runs.raids", { n = 3 })
  assert(r.ok and #r.r == 1 and r.r[1].title == "Karazhan" and r.r[1].size == 10, tostring(r.err))
  r = TL.Call("runs.podium", {})
  assert(r.ok and r.r.title == "Karazhan", tostring(r.err))
  local txt = ns.Json and ns.Json.Encode and ns.Json.Encode(r.r) or table.concat(r.r.lines, "|")
  assert(txt:find("Non-guild Rogue", 1, true) and not txt:find("Zed", 1, true), txt)
end

return T
