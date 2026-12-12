-- Marks.lua F255: quest area tint (the map's quest objective blob gets our own fill/edge textures) and the sizable/movable world
-- map. Clean-room spec wow-forever-cleanroom/specs/naowh-map-and-town.md ("Quest area tint", "Sizable map", section 5).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local realPrint = _G.print
local KEYS = { "WorldMapFrame", "UIParent", "InCombatLockdown", "C_InputInterfaceStyle", "GetCursorPosition" }
local function wrap(f) return function()
    local ok, err = pcall(f)
    _G.print = realPrint
    for _, k in ipairs(KEYS) do _G[k] = nil end
    assert(ok, err)
end end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 1e-6, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- a quest blob pin that records every setter call
local function blob()
    local p = { calls = 0 }
    function p:SetFillTexture(t) self.fill = t; self.calls = self.calls + 1 end
    function p:SetBorderTexture(t) self.border = t; self.calls = self.calls + 1 end
    function p:SetFillAlpha(a) self.fa = a; self.calls = self.calls + 1 end
    function p:SetBorderAlpha(a) self.ba = a; self.calls = self.calls + 1 end
    return p
end
-- a fake world map: pins by template (the canvas pool's active set, iterated like pairs), points, scale, maximised flag
local function fakeMap(pins)
    local WM = { pts = {}, scale = 1, max = false, left = 100, top = 700 }
    WM.orig = { "CENTER", "UIParent", "CENTER", 0, 20 }
    WM.pts[1] = WM.orig
    function WM:EnumeratePinsByTemplate(tpl)
        local set = {}
        if tpl == "QuestBlobPinTemplate" then for _, p in ipairs(pins) do set[p] = true end end
        return next, set, nil
    end
    function WM:ClearAllPoints() self.pts = {} end
    function WM:SetPoint(...) self.pts[#self.pts + 1] = { ... } end
    function WM:GetNumPoints() return #self.pts end
    function WM:GetPoint(i) local p = self.pts[i or 1]; if p then return unpack(p) end end
    function WM:SetScale(s) self.scale = s end
    function WM:GetScale() return self.scale end
    function WM:IsMaximized() return self.max end
    function WM:GetLeft() return self.left / self.scale end
    function WM:GetTop() return self.top / self.scale end
    return WM
end
local function load(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.UIParent = { name = "UIParent" }
    local ns = Mock.load("Json", "Settings", "Zones", "Way", "Marks", "Tools")
    return ns, ns.Marks
end

T.test_quest_tint_off_restores_defaults_and_untouched_when_never_on = wrap(function()
    local _, M = load()
    local a, b = blob(), blob()
    _G.WorldMapFrame = fakeMap({ a, b })
    eq(M.ApplyTint(), 0, "never turned on: nothing touched")
    eq(a.calls, 0)
    assert(M.SetTint("green"))
    eq(_G.TorporSimDB.map.questTint, "green", "saved per account")
    local s = M.TintSpec("green")
    eq(a.fill, s.fill); eq(a.border, s.border); eq(a.fa, s.fa); eq(a.ba, s.ba)
    eq(b.fill, s.fill, "every quest blob")
    assert(a.fill:find("Interface\\AddOns\\TorporSim\\Media\\", 1, true), "our own media")
    assert(M.SetTint("off"))
    eq(_G.TorporSimDB.map.questTint, nil)
    eq(a.fill, M.TINT_DEFAULT.fill, "game default back"); eq(a.border, M.TINT_DEFAULT.border)
    eq(a.fa, M.TINT_DEFAULT.fa); eq(a.ba, M.TINT_DEFAULT.ba)
    local n = a.calls
    M.ApplyTint()
    eq(a.calls, n, "after the restore the pins are left alone again")
end)

T.test_tint_unknown_colour_and_missing_map = wrap(function()
    local _, M = load()
    local ok, why = M.SetTint("pink")
    eq(ok, nil); assert(why)
    eq(((_G.TorporSimDB or {}).map or {}).questTint, nil, "nothing saved")
    _G.WorldMapFrame = nil
    assert(M.SetTint("gold"), "saved even before the map exists")
    eq(M.ApplyTint(), 0)
end)

T.test_tint_media_files_exist = wrap(function()
    local _, M = load()
    for _, name in ipairs(M.TINTS) do
        local s = M.TintSpec(name)
        for _, path in ipairs({ s.fill, s.border }) do
            local file = Mock.addon_dir .. "/" .. path:gsub("^Interface\\AddOns\\TorporSim\\", ""):gsub("\\", "/") .. ".tga"
            local f = io.open(file, "rb")
            assert(f, "missing " .. file)
            local head = f:read(18); f:close()
            eq(head:byte(3), 2, "uncompressed true-colour TGA"); eq(head:byte(17), 32, "32 bit with alpha")
        end
    end
end)

T.test_snap_scale_steps_and_limits = wrap(function()
    local _, M = load()
    near(M.SnapScale(0.5), 0.6, "min 60%"); near(M.SnapScale(1.7), 1.5, "max 150%")
    near(M.SnapScale(1.03), 1.05, "5% steps"); near(M.SnapScale(0.97), 0.95)
    near(M.SnapScale("x"), 1, "nonsense = 100%")
    -- the corner grip: dragging right and down grows the map in proportion to its width
    near(M.GripScale(1, 100, -100, 1000), 1.1)
    near(M.GripScale(1, -200, 200, 1000), 0.8)
    near(M.GripScale(1.2, 10000, -10000, 1000), 1.5, "clamped")
end)

T.test_sizable_map_places_saved_spot_and_scale = wrap(function()
    local _, M = load()
    local WM = fakeMap({})
    _G.WorldMapFrame = WM
    eq(M.PlaceMap(), false, "off by default: the map is never touched")
    eq(WM.scale, 1); eq(WM.pts[1], WM.orig)
    M.SetSizable(true)
    M.MoveMapTo(200, 650)
    eq(_G.TorporSimDB.map.mapPos.x, 200); eq(_G.TorporSimDB.map.mapPos.y, 650)
    M.SetMapScale(1.2)
    near(_G.TorporSimDB.map.mapScale, 1.2)
    near(WM.scale, 1.2)
    local pt, rel, rp, x, y = WM:GetPoint(1)
    eq(pt, "TOPLEFT"); eq(rel, _G.UIParent); eq(rp, "BOTTOMLEFT")
    near(x, 200 / 1.2, "offsets in the map's own scale"); near(y, 650 / 1.2)
    -- maximised: our scale stands down
    WM.max = true
    M.PlaceMap()
    eq(WM.scale, 1, "maximised map ignores our scale")
end)

T.test_sizable_map_stands_down_in_combat_and_gamepad = wrap(function()
    local _, M = load({ combat = true })
    local WM = fakeMap({})
    _G.WorldMapFrame = WM
    M.SetSizable(true)
    _G.TorporSimDB.map.mapScale = 1.3
    eq(M.PlaceMap(), false, "never moves the map in combat")
    eq(WM.scale, 1)
    _G.InCombatLockdown = function() return false end
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end }
    eq(M.PlaceMap(), false, "gamepad interface style: mover stands down")
    _G.C_InputInterfaceStyle = nil
    eq(M.PlaceMap(), true)
    near(WM.scale, 1.3)
end)

T.test_reset_puts_the_game_spot_back = wrap(function()
    local _, M = load()
    local WM = fakeMap({})
    _G.WorldMapFrame = WM
    M.SetSizable(true)
    M.MoveMapTo(10, 500); M.SetMapScale(0.8)
    M.ResetMap()
    eq(_G.TorporSimDB.map.mapPos, nil); eq(_G.TorporSimDB.map.mapScale, nil)
    eq(WM.scale, 1)
    local pt, rel, rp, x, y = WM:GetPoint(1)
    eq(pt, "CENTER"); eq(rel, "UIParent"); eq(rp, "CENTER"); eq(x, 0); eq(y, 20)
end)

T.test_reset_in_combat_runs_after_combat = wrap(function()
    local _, M = load()
    local WM = fakeMap({})
    _G.WorldMapFrame = WM
    M.SetSizable(true)
    M.MoveMapTo(10, 500); M.SetMapScale(1.3)
    near(WM.scale, 1.3)
    _G.InCombatLockdown = function() return true end
    M.SetSizable(false) -- the drawer box or /tsim map move off, mid-fight
    near(WM.scale, 1.3, "nothing moves in combat")
    _G.InCombatLockdown = function() return false end
    M.OnCombatEnd()
    eq(WM.scale, 1, "the reset waits for the end of combat, then runs")
    local pt = WM:GetPoint(1)
    eq(pt, "CENTER", "the game's spot back")
end)

T.test_map_tools_for_john = wrap(function()
    local ns = load()
    local Tl = ns.Tools
    local WM = fakeMap({ blob() })
    _G.WorldMapFrame = WM
    for _, n in ipairs({ "map.state", "map.tint", "map.size", "map.reset" }) do assert(Tl.reg[n], n) end
    eq(Tl.reg["map.state"].kind, "read")
    local r = Tl.Call("map.tint", { colour = "blue" })
    assert(r.ok, r.err); eq(_G.TorporSimDB.map.questTint, "blue")
    eq(Tl.Call("map.tint", { colour = "pink" }).ok, false, "schema rejects other colours")
    r = Tl.Call("map.size", { percent = 120 })
    assert(r.ok, r.err); near(_G.TorporSimDB.map.mapScale, 1.2); eq(_G.TorporSimDB.map.sizable, true, "sizing turns the mover on")
    eq(Tl.Call("map.size", { percent = 200 }).ok, false, "60-150 only")
    r = Tl.Call("map.state")
    eq(r.r.tint, "blue"); eq(r.r.percent, 120); eq(r.r.sizable, true)
    assert(Tl.Call("map.reset").ok)
    eq(_G.TorporSimDB.map.mapScale, nil)
    _G.InCombatLockdown = function() return true end
    eq(Tl.Call("map.tint", { colour = "off" }).err, "in combat")
end)

return T
