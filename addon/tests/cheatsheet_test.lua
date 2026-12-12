-- CheatSheet.lua (F074): /john target boss cheat-sheet from the encounters data (empty -> "no mechanics yet", verified false),
-- /john item verdict from the BiS lists, John tools john.cheat_sheet / john.item_verdict (reads only), no excluded raids.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local printed
local function setup(target)
    Mock.reset()
    printed = {}
    _G.print = function(s) printed[#printed + 1] = tostring(s) end
    _G.UnitExists = function(u) return u == "target" and target ~= nil end
    _G.UnitName = function(u) if u == "target" and target then return target.name end return "Torpor" end
    _G.UnitIsPlayer = function() return target and target.player or false end
    _G.UnitIsInMyGuild = function() return target and target.guild or false end
    _G.UnitClass = function() return target and target.class or "Shaman", target and target.token or "SHAMAN" end
    _G.UnitLevel = function() return 60 end
    return Mock.load("Json", "Settings", "Tools", "CheatSheet")
end

local DATA = { { name = "Ragnaros", instance = "Molten Core", verified = true, mechanics = { "Knockback" } },
    { name = "Onyxia", instance = "Onyxia's Lair", verified = true,
      mechanics = { "Phase 2: stay out of Fireball splash", "Phase 3: spread for Bellowing Roar" },
      roles = { tank = "Face her away from the raid", healer = "Top up the Deep Breath targets" } },
    { name = "Anub'Rekhan", instance = "Hyjal Summit", verified = false } }

function T.test_empty_data_says_no_mechanics_yet_not_verified()
    local ns = setup({ name = "Onyxia" })
    ns.CheatSheet.SetData({})
    local r = ns.CheatSheet.Target()
    eq(r.verified, false); eq(r.name, "Onyxia")
    assert(r.text:find("no mechanics yet", 1, true), r.text)
end

function T.test_known_boss_lists_mechanics_and_roles()
    local ns = setup({ name = "Onyxia" })
    ns.CheatSheet.SetData(DATA)
    local r = ns.CheatSheet.Target()
    eq(r.verified, true)
    assert(r.text:find("Fireball splash", 1, true) and r.text:find("Face her away", 1, true), r.text)
end

function T.test_unverified_entry_stays_unverified()
    local ns = setup({ name = "Anub'Rekhan" })
    ns.CheatSheet.SetData(DATA)
    local r = ns.CheatSheet.Target()
    eq(r.verified, false)
    assert(r.text:find("no mechanics yet", 1, true))
end

function T.test_excluded_raids_never_served()
    local ns = setup({ name = "Ragnaros" })
    ns.CheatSheet.SetData(DATA)
    local r = ns.CheatSheet.Target()
    eq(r.verified, false)
    assert(not r.text:find("Knockback", 1, true), r.text)
    for _, e in ipairs(ns.CheatSheet.Entries()) do assert(e.instance ~= "Molten Core") end
end

function T.test_player_target_is_never_named()
    local ns = setup({ name = "Stranger", player = true, guild = false, class = "Mage", token = "MAGE" })
    local r = ns.CheatSheet.Target()
    eq(r.name, "Non-guild Mage")
    assert(not r.text:find("Stranger", 1, true))
end

function T.test_no_target()
    local ns = setup(nil)
    assert(ns.CheatSheet.Target().text:find("target", 1, true))
end

function T.test_item_verdict_uses_bis_rank()
    local ns = setup({ name = "Onyxia" })
    ns.BiS = { RankOf = function(id) if id == 100 then return 1, "Raid BiS" end end }
    local v = ns.CheatSheet.Item("|cffa335ee|Hitem:100:0|h[Thing]|h|r")
    eq(v.rank, 1); assert(v.text:find("Raid BiS", 1, true), v.text)
    local w = ns.CheatSheet.Item("200")
    eq(w.rank, nil); assert(w.text:find("Not on your", 1, true), w.text)
    assert(ns.CheatSheet.Item("junk").text:find("item", 1, true))
end

function T.test_john_tools_are_reads()
    local ns = setup({ name = "Onyxia" })
    eq(ns.Tools.reg["john.cheat_sheet"].kind, "read")
    eq(ns.Tools.reg["john.item_verdict"].kind, "read")
    ns.CheatSheet.SetData(DATA)
    local r = ns.Tools.Call("john.cheat_sheet", {})
    assert(r.ok ~= false and not r.err, tostring(r.err))
end

function T.test_slash_target_prints_sheet()
    local ns = setup({ name = "Onyxia" })
    ns.CheatSheet.SetData(DATA)
    ns.CheatSheet.Slash("target")
    assert(table.concat(printed, "\n"):find("Fireball splash", 1, true))
end

-- self-review: tool results ride on John's next strip to the server; a player-typed BiS list name must not
function T.test_item_tool_result_carries_no_list_name()
    local ns = setup({ name = "Onyxia" })
    ns.BiS = { RankOf = function() return 2, "Zed's secret list" end }
    local r = ns.Tools.reg["john.item_verdict"].run({ id = 100 })
    eq(r.rank, 2); eq(r.list, nil); assert(not r.text:find("secret", 1, true), r.text)
end

-- review round 2 (Important 1): the excluded-raid filter normalizes case and apostrophes and covers aliases
function T.test_excluded_raids_robust_to_case_apostrophes_aliases()
    local ns = setup({ name = "X" })
    local bad = { "MOLTEN CORE", "Blackwing Lair", "Zul\226\128\153Gurub", "Ruins of Ahn\226\128\153Qiraj", "Temple of Ahn'Qiraj",
        "Ahn'Qiraj", "Ahn'Qiraj Temple", "AQ20", "AQ40", "  Molten Core ", "Blackwing Lair (Raid)" }
    local d = {}
    for i, inst in ipairs(bad) do d[#d + 1] = { name = "Bad" .. i, instance = inst, verified = true, mechanics = { "x" } } end
    d[#d + 1] = { name = "NoInst", verified = true, mechanics = { "x" } }
    d[#d + 1] = { name = "EmptyInst", instance = "", verified = true, mechanics = { "x" } }
    for _, inst in ipairs({ "Onyxia's Lair", "Hyjal Summit", "Barrow Deeps" }) do d[#d + 1] = { name = "Ok " .. inst, instance = inst, verified = true, mechanics = { "x" } } end
    ns.CheatSheet.SetData(d)
    local names = {}
    for _, e in ipairs(ns.CheatSheet.Entries()) do names[#names + 1] = e.name end
    eq(table.concat(names, "|"), "Ok Onyxia's Lair|Ok Hyjal Summit|Ok Barrow Deeps")
end

-- Important 2: secret booleans from the unit queries are unknown, never an error
function T.test_secret_unit_booleans_never_error()
    local ns = setup({ name = "Onyxia" })
    ns.CheatSheet.SetData(DATA)
    _G.UnitExists = function() return Mock.SECRET end
    local r = ns.CheatSheet.Target()
    eq(r.verified, false); assert(r.text:find("No target", 1, true), r.text)
    _G.UnitExists = function() return true end
    _G.UnitIsPlayer = function() return Mock.SECRET end
    local r2 = ns.CheatSheet.Target()
    eq(r2.verified, true) -- unknown player-ness: treated as a creature
    _G.UnitIsPlayer = function() return true end
    _G.UnitIsInMyGuild = function() return Mock.SECRET end
    local r3 = ns.CheatSheet.Target()
    assert(r3.name:find("Non%-guild"), tostring(r3.name))
end

-- minor fixes
function T.test_setdata_nil_falls_back_to_forever()
    local ns = setup({ name = "Onyxia" })
    ns.CheatSheet.SetData(DATA)
    ns.EncountersForever = { { name = "Fallback", instance = "Hyjal Summit", verified = true, mechanics = { "m" } } }
    ns.CheatSheet.SetData(nil)
    eq(#ns.CheatSheet.Entries(), 1); eq(ns.CheatSheet.Entries()[1].name, "Fallback")
end

function T.test_item_rank_non_number_does_not_error()
    local ns = setup({ name = "Onyxia" })
    ns.BiS = { RankOf = function() return "high", "L" end }
    local r = ns.CheatSheet.Item("item:100")
    assert(r.text, "text")
end

function T.test_john_item_dispatch_only_for_item_like_argument()
    local ns = setup({ name = "Onyxia" })
    assert(ns.CheatSheet.LooksLikeItem("item:123") and ns.CheatSheet.LooksLikeItem("123") and ns.CheatSheet.LooksLikeItem("|cff|Hitem:19019::|h[x]|h|r"))
    assert(not ns.CheatSheet.LooksLikeItem("") and not ns.CheatSheet.LooksLikeItem("is great"))
end

return T
