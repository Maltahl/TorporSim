-- F292: John tools of the clickable tour: tour.steps (read) and tour.open (safe action: opens a TorporSim tab, nothing protected)
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

function T.test_tour_tools_register_and_run()
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "Tour")
    local TL = ns.Tools
    local opened
    ns.UI = { Open = function(k) opened = k end }
    local c = TL.Call("tour.steps", {})
    assert(c.ok, c.err)
    local r = c.r
    assert(#r.steps >= 3, "steps")
    eq(r.steps[1].id, "bis")
    local bad = TL.Call("tour.open", { step = "nope" })
    assert(not bad.ok, "bad step refused")
    assert(TL.Call("tour.open", { step = "john" }).ok)
    eq(opened, "john", "UI.Open got the tab key")
    for _, d in ipairs(TL.List()) do if d.name == "tour.open" then eq(d.kind, "action") end end
end
return T
