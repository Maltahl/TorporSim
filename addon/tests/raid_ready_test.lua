-- F177: raid durability / resistance / key item readiness over the group lane (out of combat only); John read tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local sent, roster, over
local function setup(o)
    Mock.reset({ name = "Maltahl" })
    over = o or {}
    sent = {}
    roster = { player = "Maltahl", raid1 = "Maltahl", raid2 = "Brannoc", raid3 = "Stranger" }
    _G.UnitName = function(u) return roster[u] end
    _G.UnitGUID = function(u) return "G-" .. tostring(roster[u]) end
    _G.UnitIsUnit = function(a, b) return a == b or (roster[a] and roster[a] == roster[b]) end
    _G.UnitClass = function(u) if u == "raid3" then return "Rogue", "ROGUE" end return "Shaman", "SHAMAN" end
    _G.IsInRaid = function() return true end
    _G.IsInGroup = function() return true end
    _G.GetNumGroupMembers = function() return 3 end
    _G.InCombatLockdown = function() return over.combat or false end
    _G.GetTime = function() return over.clock or 100 end
    _G.IsGuildMember = function(n) return n == "Brannoc" end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return over.lockdown or false end,
        RegisterAddonMessagePrefix = function() return true end,
        SendAddonMessage = function(p, text, dist) sent[#sent + 1] = { p = p, text = text, dist = dist }; return 0 end }
    local dur = over.dur or { [1] = { 90, 100 }, [5] = { 40, 100 }, [16] = { 100, 100 } }
    _G.GetInventoryItemDurability = function(s) local d = dur[s]; if d then return d[1], d[2] end end
    _G.UnitResistance = function(_, i) return 0, (over.res or { [2] = 15, [3] = 0, [4] = 30, [5] = 10 })[i] or 0 end
    _G.GetItemCount = function(id) return over.items and over.items[id] or 0 end
    _G.CreateFrame = function() return setmetatable({}, { __index = function() return function() end end }) end
    local ns = Mock.load("Export", "Attune", "Consent", "Raid", "RaidHelp", "Tools")
    _G.TorporSimDB = { comms = { consent = { raidprep = true } } } -- wave 8 review: sending needs the raidprep Yes
    return ns
end

function T.test_own_snapshot()
    local ns = setup({ items = { [16309] = 1 } })
    local p = ns.Raid.Prep()
    assert(p.dur == 40, "worst durability percent " .. tostring(p.dur))
    assert(p.res.fire == 15 and p.res.nature == 0 and p.res.frost == 30 and p.res.shadow == 10, "resistances")
    assert(p.keys.onyxia == true and not p.keys.ubrs, "key items")
end

function T.test_wire_roundtrip_and_validation()
    local ns = setup({})
    local R = ns.Raid
    local body = R.PrepEncode({ dur = 40, res = { fire = 15, nature = 0, frost = 30, shadow = 10 }, keys = { onyxia = true } })
    assert(#body <= 40, "small payload: " .. #body)
    local back = R.PrepDecode(body)
    assert(back and back.dur == 40 and back.res.frost == 30 and back.keys.onyxia and not back.keys.ubrs)
    for _, bad in ipairs({ "", "x", "1|101|0,0,0,0|0", "1|50|0,0,0|0", "1|50|a,0,0,0|0", "1|-5|0,0,0,0|0", "1|50|0,0,0,99999|0", "2|50|0,0,0,0|0", string.rep("1", 60) }) do
        assert(R.PrepDecode(bad) == nil, "rejects " .. bad)
    end
end

function T.test_send_never_in_combat_and_only_on_ready_check()
    local ns = setup({ combat = true })
    ns.Raid.PrepOnEvent("READY_CHECK")
    assert(#sent == 0, "no comms in combat")
    over.combat = false
    ns.Raid.PrepOnEvent("READY_CHECK")
    assert(#sent == 1 and sent[1].text:sub(1, 1) == "P", "own snapshot sent after ready check")
    over.clock = 101
    ns.Raid.PrepOnEvent("READY_CHECK")
    assert(#sent == 1, "throttled")
end

function T.test_receive_names_non_guild_by_class_and_bounds()
    local ns = setup({})
    local R, RH = ns.Raid, ns.RaidHelp
    local body = R.PrepEncode({ dur = 20, res = { fire = 1, nature = 2, frost = 3, shadow = 4 }, keys = {} })
    RH.Lane.OnAddon(RH.Lane.PREFIX, "P11" .. body, nil, "Brannoc")
    RH.Lane.OnAddon(RH.Lane.PREFIX, "P11" .. body, nil, "Stranger")
    RH.Lane.OnAddon(RH.Lane.PREFIX, "P11" .. body, nil, "Outsider") -- not in my group
    local rows = R.PrepRows()
    assert(#rows == 2, "group members only: " .. #rows)
    local names = {}
    for _, r in ipairs(rows) do names[r.name] = r end
    assert(names["Brannoc"], "guild member by name")
    assert(names["Non-guild Rogue"] and not names["Stranger"], "non-guild shown as class only")
    assert(names["Brannoc"].dur == 20 and names["Brannoc"].frost == 3)
end

function T.test_tools_registered_read_only()
    local ns = setup({})
    local want = { "raid.durability", "raid.resists", "raid.keyitems" }
    for _, n in ipairs(want) do
        local d = ns.Tools.reg[n]
        assert(d and d.kind == "read", n)
        assert(not ns.Tools.ProtectedName(n), n)
    end
    local r = ns.Tools.Call("raid.durability", {})
    assert(r.ok and r.r.me == 40, tostring(r.err))
    r = ns.Tools.Call("raid.resists", {})
    assert(r.ok and r.r.me.frost == 30)
    r = ns.Tools.Call("raid.keyitems", {})
    assert(r.ok and type(r.r.me) == "table")
end

function T.test_no_excluded_raids_in_keys()
    local ns = setup({})
    for _, id in ipairs(ns.Raid.PREP_KEYS) do assert(id ~= "mc" and id ~= "bwl" and id ~= "zg" and id ~= "aq20" and id ~= "aq40", id) end
end
function T.test_card_line_and_key_icons()
    local ns = setup({})
    local R = ns.Raid
    local p = R.PrepDecode(R.PrepEncode({ dur = 40, res = { fire = 1, nature = 2, frost = 3, shadow = 4 }, keys = { onyxia = true, dm = true } }))
    local l = R.PrepLine(p)
    assert(l:find("Dur 40%%") and l:find("Frost 3") and l:find("Shadow 4"), l)
    assert(not l:find("\226"), "ASCII only (font lacks the check, approx and arrow glyphs)")
    local items = R.PrepKeyItems(p)
    assert(#items == 2 and items[1] == 16309 and items[2] == 18249, "key item ids for icons")
    assert(R.PrepLine(nil) == nil)
end
-- no leak into later test files: put back every global a test touched (setup stubs CreateFrame, GetTime, UnitName...)
for name, fn in pairs(T) do
    T[name] = function()
        local before = {}
        for k, v in pairs(_G) do before[k] = v end
        local ok, err = pcall(fn)
        for k in pairs(_G) do if before[k] == nil then _G[k] = nil end end
        for k, v in pairs(before) do _G[k] = v end
        if not ok then error(err, 0) end
    end
end

return T
