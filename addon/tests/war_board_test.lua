-- F111: the guild's open bounties as a local wanted board (War.lua): read from Warlords Forever's book, never written back; names only for
-- guild members ("Non-guild <Class>" otherwise); a sighting spot kept on this character only; a map pin through Pin.lua; John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local c
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(o)
    o = o or {}
    Mock.reset()
    c = { sets = 0, pin = nil }
    _G.print = function() end
    _G.time = function() return 1796500000 end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.GetGuildInfo = function() return "Aggro", "Officer", 1 end
    _G.InCombatLockdown = function() return false end
    _G.GetItemCount = function() return 0 end
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y } } end }
    _G.C_Map = {
        SetUserWaypoint = function(p) c.sets = c.sets + 1; c.pin = { m = p.uiMapID, x = p.position.x, y = p.position.y } end,
        ClearUserWaypoint = function() c.pin = nil end, HasUserWaypoint = function() return c.pin ~= nil end,
        GetUserWaypoint = function() if c.pin then return { uiMapID = c.pin.m, position = { x = c.pin.x, y = c.pin.y } } end end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.25, 0.75 end } end,
        GetMapInfo = function(id) return { name = "Elwynn Forest", mapType = 3 } end,
    }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.WorldMapFrame = nil
    _G.TorporSimCharDB = {}
    _G.UnitExists = function(u) return u == "target" and o.target ~= nil end
    _G.UnitIsPlayer = function() return true end
    _G.UnitName = function(u) if u == "target" then return o.target end return "Me" end
    _G.WarlordsForeverDB = { books = { ["Alliance:Aggro"] = { bounty = {
        ["p:opti ma"] = { id = "p:opti ma", kind = "player", name = "Opti Ma", class = "ROGUE", guild = "Other Guild", reward = "10s", by = "Xenn", t = 5 },
        ["p:buddy"] = { id = "p:buddy", kind = "player", name = "Buddy", class = "MAGE", guild = "Aggro", reward = "1g", by = "Xenn", t = 6 },
        ["p:old"] = { id = "p:old", kind = "player", name = "Old", class = "PRIEST", del = true, t = 1 },
    } } } }
    return Mock.load("Json", "Export", "Settings", "Attune", "Way", "Pin", "War", "Tools")
end

function T.test_board_lists_open_and_hides_outsider_names()
    local ns = setup()
    local b = ns.War.Board()
    eq(#b, 2, "deleted bounty not listed")
    local names = {}
    for _, r in ipairs(b) do names[#names + 1] = r.name end
    table.sort(names)
    eq(names[1], "Buddy", "guild member by name")
    eq(names[2], "Non-guild Rogue", "outsider anonymised")
    local blob = ns.Json.encode(b)
    assert(not blob:find("Opti", 1, true), "outsider name never in the board")
end

function T.test_no_addon_empty_board()
    local ns = setup()
    _G.WarlordsForeverDB = nil
    eq(#ns.War.Board(), 0)
end

function T.test_spot_and_ping()
    local ns = setup({ target = "Opti Ma" })
    eq(ns.War.Spot(), true, "target is a bounty: spot kept")
    eq(_G.TorporSimCharDB.warSpots["p:opti ma"].map, 1429)
    local spotted = false
    for _, r in ipairs(ns.War.Board()) do if r.spotted then spotted = true end end
    assert(spotted, "board shows spotted")
    local idx
    for i, r in ipairs(ns.War.Board()) do if r.spotted then idx = i end end
    eq(ns.War.Ping(idx), true)
    eq(c.sets, 1, "pin placed")
    eq(c.pin.m, 1429)
    assert(math.abs(c.pin.x - 0.25) < 1e-6, "x")
end

function T.test_spot_ignores_non_bounty()
    local ns = setup({ target = "Stranger" })
    eq(ns.War.Spot(), false)
    eq(next(_G.TorporSimCharDB.warSpots or {}), nil)
end

function T.test_ping_without_spot_says_no()
    local ns = setup()
    eq(ns.War.Ping(1), false)
    eq(c.sets, 0)
end

function T.test_john_tools()
    local ns = setup({ target = "Opti Ma" })
    local r = ns.Tools.Call("war.bounties", {})
    eq(r.ok, true, r.err)
    eq(r.r.open, 2)
    assert(not ns.Json.encode(r.r):find("Opti", 1, true), "no outsider name to John")
    eq(ns.Tools.Call("war.bounty_spot", {}).r, true)
    local idx
    for i, r in ipairs(ns.War.Board()) do if r.spotted then idx = i end end
    local p = ns.Tools.Call("war.bounty_ping", { n = idx })
    eq(p.ok, true, p.err)
    eq(p.r, true)
    eq(c.sets, 1)
    eq(ns.Pin.req.bounty.title, "Bounty: Non-guild Rogue", "the spotted row was pinned")
    eq(ns.Tools.Call("war.bounty_unpin", {}).ok, true)
    eq(c.pin, nil)
end

local PT = { map = 1429, x = 10, y = 10 }
function T.test_reward_sanitised()
    local ns = setup()
    local bk = _G.WarlordsForeverDB.books["Alliance:Aggro"].bounty
    bk["p:opti ma"].reward = "kill Opti Ma 10s"
    bk["p:buddy"].reward = "1g 50s"
    local by = {}
    for _, r in ipairs(ns.War.Board()) do by[r.key] = r.reward end
    eq(by["p:opti ma"], nil, "free text dropped")
    eq(by["p:buddy"], "1g 50s")
    local r = ns.Tools.Call("war.bounties", {})
    assert(not ns.Json.encode(r.r):find("kill", 1, true))
end

function T.test_ping_key_has_no_name()
    local ns = setup({ target = "Opti Ma" })
    ns.War.Spot()
    local idx
    for i, r in ipairs(ns.War.Board()) do if r.spotted then idx = i end end
    ns.War.Ping(idx)
    local k = ns.Pin.req.bounty.key
    assert(k and not k:lower():find("opti", 1, true), tostring(k))
end

function T.test_spots_pruned_and_capped()
    local ns = setup()
    local sp = {}
    sp["p:gone"] = { map = 1, x = 1, y = 1, t = 1 }
    sp["p:buddy"] = { map = 1, x = 1, y = 1, t = 1 }
    _G.TorporSimCharDB.warSpots = sp
    ns.War.Board()
    eq(_G.TorporSimCharDB.warSpots["p:gone"], nil, "closed bounty spot pruned")
    assert(_G.TorporSimCharDB.warSpots["p:buddy"])
    local bk = _G.WarlordsForeverDB.books["Alliance:Aggro"].bounty
    for i = 1, 80 do bk["p:x" .. i] = { name = "X" .. i, class = "MAGE" }; _G.TorporSimCharDB.warSpots["p:x" .. i] = { map = 1, x = 1, y = 1, t = i } end
    ns.War.Board()
    local n = 0
    for _ in pairs(_G.TorporSimCharDB.warSpots) do n = n + 1 end
    assert(n <= 50, n)
end

function T.test_closed_variants_excluded()
    local ns = setup()
    local bk = _G.WarlordsForeverDB.books["Alliance:Aggro"].bounty
    bk["p:a"] = { name = "A", class = "MAGE", claimedBy = "Z" }
    bk["p:b"] = { name = "B", class = "MAGE", closed = true }
    bk["p:c"] = { name = "C", class = "MAGE", open = false }
    eq(#ns.War.Board(), 2)
end

function T.test_bounty_pin_priority()
    local ns = setup()
    local P = ns.Pin
    P.Request("attune", PT); P.Request("smart", PT); P.Request("paste", PT)
    P.Request("bounty", PT)
    eq(P.Owner(), "bounty", "outranks paste/smart/attune")
    P.Request("marks", PT)
    eq(P.Owner(), "marks", "marks outrank bounty")
    P.Release("marks")
    eq(P.Owner(), "bounty")
    P.Release("bounty")
    eq(P.Owner(), "paste", "released")
end

function T.test_tools_row_cap()
    local ns = setup()
    local bk = _G.WarlordsForeverDB.books["Alliance:Aggro"].bounty
    for i = 1, 9 do bk["p:m" .. i] = { name = "M" .. i, class = "MAGE" } end
    local r = ns.Tools.Call("war.bounties", {})
    eq(#r.r.list, 6)
    eq(r.r.open, 11)
end

function T.test_spot_guild_member_nonstring_name_nil_pos()
    local ns = setup({ target = "Buddy" })
    eq(ns.War.Spot(), true, "guild-member target")
    _G.UnitName = function() return 42 end
    eq(ns.War.Spot(), false, "non-string name")
    _G.UnitName = function() return "Buddy" end
    ns.Way.PlayerPos = function() return nil end
    _G.TorporSimCharDB.warSpots = {}
    eq(ns.War.Spot(), false, "no position")
    eq(next(_G.TorporSimCharDB.warSpots), nil)
end

return T
