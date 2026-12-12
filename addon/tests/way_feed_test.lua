-- Way.lua guide feed (F219, clean-room spec naowh-core-small.md D): follow Polestar's public API target; off by default,
-- same target not placed twice, off clears only our pin, missing guide stops waiting, John tools (F300).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local c, cb, printed -- c: fake client; cb: the callback Polestar was given
local function setup(o)
    o = o or {}
    Mock.reset()
    printed = {}
    c = { sets = 0, clears = 0, follow = 0, unfollow = 0, pin = nil }
    cb = nil
    _G.print = function(s) printed[#printed + 1] = tostring(s) end
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function() return false end }
    _G.GetItemCount = function() return 0 end
    _G.UnitFactionGroup = function() return "Alliance", "Alliance" end
    _G.InCombatLockdown = function() return false end
    _G.UiMapPoint = { CreateFromCoordinates = function(m, x, y) return { uiMapID = m, position = { x = x, y = y } } end }
    _G.C_Map = {
        SetUserWaypoint = function(p) c.sets = c.sets + 1; c.pin = { m = p.uiMapID, x = p.position.x, y = p.position.y } end,
        ClearUserWaypoint = function() c.clears = c.clears + 1; c.pin = nil end,
        HasUserWaypoint = function() return c.pin ~= nil end,
        GetUserWaypoint = function() if c.pin then return { uiMapID = c.pin.m, position = { x = c.pin.x, y = c.pin.y } } end end,
        GetBestMapForUnit = function() return 1429 end,
        GetPlayerMapPosition = function() return { GetXY = function() return 0.5, 0.5 end } end,
        GetMapInfo = function(id) return ({ [1429] = { name = "Elwynn Forest", mapType = 3 }, [1453] = { name = "Stormwind City", mapType = 3 } })[id] end,
    }
    _G.C_SuperTrack = { SetSuperTrackedUserWaypoint = function() end }
    _G.WorldMapFrame = nil
    _G.Polestar = nil
    if not o.noGuide then
        _G.Polestar = { API = { version = o.version or 1,
            Follow = function(fn) c.follow = c.follow + 1; cb = fn; return "tok" end,
            Unfollow = function(tok) c.unfollow = c.unfollow + 1; assert(tok == "tok"); cb = nil end,
            Dismiss = function() c.dismissed = true end } }
        if o.broken then _G.Polestar.API.Follow = function() error("boom") end end
    end
    return Mock.load("Json", "Export", "Settings", "Attune", "Way", "Pin", "Tools", "WayTools")
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function wrap(f) return function()
    local p = _G.print
    local ok, err = pcall(f)
    _G.print = p
    for _, k in ipairs({ "Polestar", "UiMapPoint", "C_Map", "C_SuperTrack", "InCombatLockdown", "C_QuestLog" }) do _G[k] = nil end
    assert(ok, err)
end end

local STORM = { map = 1453, x = 50.5, y = 60.2, title = "Innkeeper", key = "q1" }

T.test_feed_off_by_default = wrap(function()
    local ns = setup()
    eq(ns.Settings.Get("followPolestar"), false, "default")
    ns.Way.FeedLogin()
    eq(c.follow, 0, "does not subscribe while off")
    eq(c.sets, 0)
end)

T.test_follow_places_guide_target = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    eq(c.follow, 1, "subscribed once")
    cb(STORM)
    eq(c.sets, 1, "pin placed")
    eq(c.pin.m, 1453, "map")
    assert(math.abs(c.pin.x - 0.505) < 1e-6, "x as fraction")
end)

T.test_same_target_not_replaced = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    cb(STORM); cb({ map = 1453, x = 50.5, y = 60.2, title = "Innkeeper", key = "q1" })
    eq(c.sets, 1, "second identical target not placed")
    cb({ map = 1453, x = 10, y = 10, title = "Next", key = "q2" })
    eq(c.sets, 2, "a new target is placed")
end)

T.test_off_clears_only_own_pin = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    cb(STORM)
    ns.Way.FeedSet(false)
    eq(c.pin, nil, "our pin cleared")
    eq(c.unfollow, 1, "unfollowed")
    -- a pin someone else placed stays when the feed is off
    ns.Way.FeedSet(true)
    c.pin = { m = 1429, x = 0.1, y = 0.1 }
    local clears = c.clears
    ns.Way.FeedSet(false)
    eq(c.clears, clears, "never clears a pin we did not place")
    assert(c.pin, "foreign pin kept")
end)

T.test_dismissed_target_releases = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    cb(STORM)
    cb(nil)
    eq(c.pin, nil, "guide dismissed: pin gone")
end)

T.test_missing_guide_stops_waiting = wrap(function()
    local ns = setup({ noGuide = true })
    ns.Settings.Set("followPolestar", true)
    ns.Way.FeedLogin()
    eq(ns.Way.FeedStatus().state, "missing")
    _G.Polestar = { API = { version = 1, Follow = function() c.follow = c.follow + 1; return "t" end, Unfollow = function() end } }
    ns.Way.FeedLogin()
    eq(c.follow, 0, "no second attempt after the guide was missing at login")
end)

T.test_too_old_or_broken_guide_degrades = wrap(function()
    local ns = setup({ version = 0 })
    ns.Way.FeedSet(true)
    eq(ns.Way.FeedStatus().state, "old")
    eq(c.follow, 0)
    local ns2 = setup({ broken = true })
    ns2.Way.FeedSet(true)
    eq(ns2.Way.FeedStatus().state, "missing", "a throwing API is treated as unavailable")
end)

T.test_bad_target_ignored = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    cb({ map = "x", x = "a", y = 1 }); cb("nope"); cb({ map = 1453, x = 0/0, y = 5 })
    eq(c.sets, 0)
end)

T.test_tools_registered_and_safe = wrap(function()
    local ns = setup()
    local TL = ns.Tools
    assert(TL.reg["way.follow_guide_status"] and TL.reg["way.follow_guide_status"].kind == "read")
    assert(TL.reg["way.follow_guide_set"] and TL.reg["way.follow_guide_set"].kind == "action")
    local r = TL.Call("way.follow_guide_set", { on = true })
    assert(r.ok, tostring(r.err))
    cb(STORM)
    local s = TL.Call("way.follow_guide_status", {})
    assert(s.ok and s.r.on == true and s.r.state == "following", "status")
    TL.Call("way.follow_guide_set", { on = false })
    eq(c.pin, nil)
end)

-- review round 1
T.test_checkbox_drives_feed = wrap(function()
    local ns = setup()
    _G.CreateFrame = function(_, name)
        local b = { scripts = {}, checked = false, Text = { SetText = function() end } }
        setmetatable(b, { __index = function() return function(self) return self end end })
        function b:SetScript(k, f) self.scripts[k] = f end
        function b:GetScript(k) return self.scripts[k] end
        function b:SetChecked(v) self.checked = v and true or false end
        function b:GetChecked() return self.checked end
        if name then _G[name] = b end
        return b
    end
    ns.Settings.panel = nil -- rebuilt with the fake frames
    ns.Settings.Open(true)
    local box = ns.Settings.boxes.followPolestar
    assert(box, "checkbox built")
    box:SetChecked(true); box:GetScript("OnClick")(box)
    eq(c.follow, 1, "ticking subscribes at once")
    cb(STORM)
    eq(c.sets, 1, "pin placed without relogin")
    box:SetChecked(false); box:GetScript("OnClick")(box)
    eq(c.unfollow, 1, "unticking unfollows")
    eq(c.pin, nil, "unticking drops the pin")
    eq(ns.Settings.Get("followPolestar"), false)
    _G.CreateFrame = nil
end)

T.test_target_ignored_when_setting_off = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    local keep = cb
    ns.Settings.Set("followPolestar", false)
    keep(STORM)
    eq(c.sets, 0, "FeedTarget respects the setting")
end)

T.test_sync_target_inside_follow_not_dropped = wrap(function()
    local ns = setup()
    _G.Polestar.API.Follow = function(fn) c.follow = c.follow + 1; cb = fn; fn(STORM); return "tok" end
    ns.Way.FeedSet(true)
    eq(c.sets, 1, "target delivered synchronously inside Follow is placed")
    eq(ns.Way.FeedStatus().state, "following")
    local ns2 = setup()
    _G.Polestar.API.Follow = function(fn) fn(STORM); error("boom") end
    ns2.Way.FeedSet(true)
    eq(ns2.Way.FeedStatus().state, "missing", "failed Follow reverts")
end)

T.test_foreign_arrow_not_cleared = wrap(function()
    local ns = setup()
    local clears = 0
    ns.Marks = { points = {}, Clear = function() clears = clears + 1 end,
        Set = function(pts) ns.Marks.points = { { map = pts[1].map, x = pts[1].x, y = pts[1].y } }; return 1 end }
    ns.Way.FeedSet(true)
    cb(STORM)
    ns.Marks.points = { { map = 1429, x = 1, y = 2 } } -- someone else's arrow now
    cb(nil)
    eq(clears, 0, "foreign arrow kept")
    cb(STORM)
    ns.Marks.Set({ { map = 1453, x = 50.5, y = 60.2 } })
    cb(nil)
    eq(clears, 1, "our own arrow cleared")
    local ns2 = setup()
    ns2.Marks = { points = {}, Clear = function() end, Set = function() return 0 end }
    ns2.Way.FeedSet(true); cb(STORM)
    eq(ns2.Way.feed.arrow, nil, "no arrow when Marks drew nothing")
end)

T.test_key_bound_and_map_positive = wrap(function()
    local ns = setup()
    ns.Way.FeedSet(true)
    cb({ map = 0, x = 5, y = 5 }); cb({ map = -3, x = 5, y = 5 }); cb({ map = 0.5, x = 5, y = 5 })
    eq(c.sets, 0, "map must be a positive integer")
    cb({ map = 1453, x = 5, y = 5, key = string.rep("k", 500) })
    eq(#ns.Way.feed.key, 64, "key bounded")
end)

return T
