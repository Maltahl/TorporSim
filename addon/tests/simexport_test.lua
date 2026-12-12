-- F344: external sim export. A plain text string (class, race, level, talents, gear, consumables) and a wowsim.torpor.dk link,
-- built from Export.lua readers; John tools export.sim_info / export.sim_open; nothing private leaves the text.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function has(s, sub) assert(s and s:find(sub, 1, true), "missing " .. sub .. " in " .. tostring(s)) end
local function lacks(s, sub) assert(not s:find(sub, 1, true), "leaked " .. sub) end
local function setup(over) Mock.reset(over); return Mock.load("Json", "Export") end

function T.test_sim_text_has_character_gear_talents_consumables()
    local ns = setup({ auras = { 17628, 11334 }, weaponEnchant = { true, 2684 } })
    local txt = assert(ns.SimText())
    assert(txt:match("^TSIM%-SIM1\n"), "header line")
    has(txt, "race: Dwarf\n")
    has(txt, "level: 60\n")
    has(txt, "talents: 0530031-053030310051212251-05\n")
    has(txt, "head: 12345\n")
    has(txt, "mainhand: 23456 enchant=2564 suffix=12\n")
    has(txt, "buffs: 17628,11334\n")
    has(txt, "weapon_enchant: 2684\n")
    has(txt, "link: https://wowsim.torpor.dk/#")
end

function T.test_sim_link_hash_matches_site_gear_format()
    local ns = setup()
    local link = ns.SimLink()
    has(link, "g=head:12345:0,mainhand:23456:2564:12")
    lacks(link, ":-")
    has(link, "b=0530031-053030310051212251-05")
end

function T.test_sim_text_keeps_private_data_out()
    local ns = setup({ name = "Secretname" })
    _G.TorporSimDB = { chars = { ["Bank Alt-PvP"] = { money = 987654321 } }, mail = { { from = "Zed", money = 55555 } } }
    Mock.with_bags({ "|Hitem:777:0:0:0:0:0:0:0:60|h[Bag]|h" })
    local txt = ns.SimText() .. ns.SimLink()
    for _, w in ipairs({ "Secretname", "Bank Alt", "987654321", "55555", "777", "Zed" }) do lacks(txt, w) end
    _G.TorporSimDB = nil
end

function T.test_sim_text_waits_when_stats_secret_and_survives_missing_apis()
    local ns = setup({ globals = { C_Secrets = { ShouldUnitStatsBeSecret = function() return true end } } })
    local txt, why = ns.SimText()
    assert(txt == nil and why == "secret")
    ns = setup({ globals = {} })
    _G.GetInventoryItemLink = function() error("boom") end
    _G.UnitBuff = nil; _G.C_Traits = nil; _G.C_ClassTalents = nil
    local ok, out = pcall(ns.SimText)
    assert(ok, out)
    assert(out:match("^TSIM%-SIM1\n"))
end

function T.test_john_tools_registered_and_safe()
    Mock.reset(); _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Export", "Tools")
    local TL = ns.Tools
    local names = {}
    for _, t in ipairs(TL.List()) do names[t.name] = t end
    assert(names["export.sim_info"] and names["export.sim_info"].kind == "read")
    assert(names["export.sim_open"] and names["export.sim_open"].kind == "action")
    for _, n in ipairs({ "export.sim_info", "export.sim_open" }) do assert(not TL.ProtectedName(n), n) end
    local r = TL.Call("export.sim_info", {})
    assert(r.ok, tostring(r.err))
    assert(r.r.gear == 2 and r.r.level == 60, "summary counts")
    assert(not tostring(r.r.link or ""):find("Torpor"), "no name")
end

function T.test_link_spec_ids_exist_on_the_site()
    local f = assert(io.open(Mock.addon_dir .. "/../../site/specs/index.js")); local src = f:read("*a"); f:close()
    local ids = {}
    for id in src:match("SPEC_IDS = %[(.-)%]"):gmatch('"([%w%-]+)"') do ids[id] = true end
    -- direct: warrior arms tree must name a real site spec
    local ns = setup({ talents = "5555555", globals = { UnitClass = function() return "Warrior", "WARRIOR" end } })
    local spec = ns.SimLink():match("spec=([%w%-]+)")
    assert(spec and ids[spec], "spec id on the site: " .. tostring(spec))
end

return T
