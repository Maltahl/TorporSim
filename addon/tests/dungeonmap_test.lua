-- 4.21 P3B.2: the floating/dockable dungeon floor map window (master prompt PHASE 3B.2). DungeonMapWindow.lua:
-- main route polyline from the entrance through every boss, optional side branches, circular boss portrait pins with
-- states (next = gold ring, defeated = green check, BiS star, quest badge, rare ring), the control row, and the 10 Hz
-- player arrow + party dots over the floors table. Behaviour only; frames are a permissive mock.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local FLOORS = {
    f = { { n = "The Halls", u = 310 }, { n = "The Vault", u = 311 } },
    entrance = { floor = 1, x = 0.5, y = 0.5 },
    p = { { "Commander Springvale", 1, 0.2804, 0.5973 }, { "Baron Silverlaine", 2, 0.3044, 0.774 } },
    branches = { { { floor = 1, x = 0.5, y = 0.5 }, { floor = 1, x = 0.8, y = 0.2 } } },
    rare = { ["Razorclaw the Butcher"] = true },
    quests = { { boss = "Baron Silverlaine", quest = 1234 } },
    bis = { ["Baron Silverlaine"] = true },
}

local function setup()
    local ns = F.setup()
    assert(loadfile(F.Mock.addon_dir .. "/Positions.lua"))("TorporSim", ns)
    assert(loadfile(F.Mock.addon_dir .. "/DungeonMapWindow.lua"))("TorporSim", ns)
    return ns, ns.DungeonMapWindow
end

function T.test_route_runs_entrance_then_every_boss_in_order()
    local _, D = setup()
    local r = D.Route(FLOORS)
    eq(#r, 3)
    eq(r[1].floor, 1); eq(r[1].x, 0.5); eq(r[1].y, 0.5, "starts at the entrance")
    eq(r[2].boss, "Commander Springvale"); eq(r[3].boss, "Baron Silverlaine")
    eq(r[3].floor, 2)
    -- no floors data: the route is empty, never a crash
    eq(#D.Route(nil), 0); eq(#D.Route({}), 0)
end

function T.test_branches_are_the_side_polylines_or_none()
    local _, D = setup()
    local b = D.Branches(FLOORS)
    eq(#b, 1); eq(#b[1], 2); eq(b[1][2].x, 0.8)
    eq(#D.Branches({}), 0)
end

function T.test_boss_pins_carry_states_and_marks()
    local _, D = setup()
    local pins = D.Pins(FLOORS, { ["Commander Springvale"] = true }, { bis = { ["Baron Silverlaine"] = true } })
    eq(#pins, 2)
    eq(pins[1].state, "killed"); eq(pins[1].bis, false)
    eq(pins[2].state, "next", "first alive boss is the next one"); eq(pins[2].bis, true); eq(pins[2].quest, 1234)
    -- rare ring comes from the floors table's rare set
    local pins2 = D.Pins({ p = { { "Razorclaw the Butcher", 1, 0.47, 0.27 } }, rare = { ["Razorclaw the Butcher"] = true } }, {}, {})
    eq(pins2[1].rare, true); eq(pins2[1].state, "next")
    -- a boss nobody killed is next, not open
    local pins3 = D.Pins(FLOORS, {}, {})
    eq(pins3[1].state, "next"); eq(pins3[2].state, "open")
end

function T.test_window_opens_with_controls_and_a_floor_tab_per_floor()
    local made = 0
    local function frame()
        made = made + 1
        local f = { scripts = {}, shown = false }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "RegisterEvent" then return function() end end
            if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "CreateFrame" then return function() return frame() end end
            return function(s) return s end
        end })
    end
    local ns, D = setup()
    _G.CreateFrame = function() return frame() end
    _G.UIParent = frame()
    local w = D.Open("Shadowfang Keep", FLOORS)
    eq(w.inst, "Shadowfang Keep"); eq(w.shown, true)
    eq(#w.tabs, 2, "one tab per floor"); eq(w.tabs[2].name, "The Vault")
    eq(#w.controls, 6, "map/world/follow/fit/gear/close")
    eq(w.floor, 1)
    D.Close()
    eq(D.Opened(), nil)
end

function T.test_tick_moves_the_player_arrow_and_rings_it_by_tier()
    local pts
    local function tex()
        local t = {}
        return setmetatable(t, { __index = function(tt, k)
            if k == "SetSize" then return function(s, w, h) s._size = { w, h } end end
            if k == "SetPoint" then return function(s, ...) s._pt = { ... } end end
            if k == "SetAllPoints" then return function(s) s._all = true end end
            if k == "SetTexture" then return function(s, p) s._tex = p end end
            if k == "SetColorTexture" then return function(s, r, g, b, a) s._color = { r, g, b, a } end end
            if k == "SetVertexColor" then return function(s, r, g, b, a) s._vc = { r, g, b, a } end end
            return function(s) return s end
        end })
    end
    local function frame()
        local f = { scripts = {}, shown = false }
        return setmetatable(f, { __index = function(_, k)
            if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
            if k == "SetPoint" then return function(s, ...) if s.tag then pts = pts or {}; pts[#pts + 1] = { s.tag, ... } end end end
            if k == "RegisterEvent" then return function() end end
            if k == "SetShown" then return function(s, v) s.shown = v and true or false end end
            if k == "IsShown" then return function(s) return s.shown end end
            if k == "CreateFrame" then return function() return frame() end end
            if k == "CreateTexture" then return function(s) -- review r2: a real texture object, so ring and tint behaviour is testable
                local list = rawget(s, "textures") -- rawget: the __index fallback would hand back a function for any unknown field
                if not list then list = {}; rawset(s, "textures", list) end
                local t = tex()
                list[#list + 1] = t
                return t
            end end
            return function(s) return s end
        end })
    end
    local ns, D = setup()
    _G.CreateFrame = function() return frame() end
    _G.UIParent = frame()
    _G.C_Map = { GetPlayerMapPosition = function() return { GetXY = function() return 0.42, 0.61 end } end }
    _G.GetPlayerFacing = function() return 0 end
    _G.GetUnitSpeed = function() return 7 end
    local w = D.Open("Shadowfang Keep", FLOORS)
    D.Tick(1, { mapPos = function() return 0.42, 0.61 end, facing = function() return 0 end, speed = function() return 7 end })
    local arrow = w.arrow
    eq(arrow.shown, true)
    -- review r2: the art and the ring are textures and the tier tint lands on them — frames have no
    -- SetVertexColor in the client and a texture with no asset draws nothing in game
    local arrowTex, ringTex = w.arrowTex, w.ringTex
    assert(arrowTex and ringTex and ringTex ~= arrowTex, "arrow art and ring are separate textures")
    eq(arrowTex._tex, "Interface\\AddOns\\TorporSim\\Media\\map_me.tga", "the arrow carries the map_me art")
    eq(ringTex._size[1], 40, "the locator ring is 40x40")
    eq(arrowTex._vc[1] > 0.9 and arrowTex._vc[2] > 0.8, true, "gold tint on the arrow when exact (tier 1)")
    eq(ringTex._color[1] > 0.9 and ringTex._color[2] > 0.8, true, "gold ring when exact (tier 1)")
    -- the arrow offset must scale the 0..1 map fractions by the canvas size (review r1: raw fractions
    -- locked the arrow to the canvas centre)
    local ax, ay
    for _, p in ipairs(pts or {}) do if p[1] == "arrow" then ax, ay = p[#p - 1], p[#p] end end
    assert(ax and ay, "the arrow SetPoint was recorded")
    eq(ax, (0.42 - 0.5) * 420, "x offset = (mapX - 0.5) * canvas width")
    eq(ay, (0.5 - 0.61) * 420, "y offset = (0.5 - mapY) * canvas height")
    D.Tick(2, { mapPos = function() return nil end, facing = function() return 0 end, speed = function() return 7 end })
    eq(ringTex._color[3], 1, "cyan ring when dead-reckoned (tier 2): blue up")
    assert(ringTex._color[1] < 0.5)
    assert(arrowTex._vc[1] < 0.5, "the arrow tint follows the tier too")
end

function T.test_party_dots_come_from_positions_and_dim_when_stale()
    local ns, D = setup()
    ns.Positions.pos.alice = { who = "Alice", m = 310, x = 0.4, y = 0.4, t = F.NOW - 5, class = "MAGE" }
    ns.Positions.pos.bob = { who = "Bob", m = 310, x = 0.6, y = 0.6, t = F.NOW - 400, class = "ROGUE" }
    ns.Positions.pos.cara = { who = "Cara", m = 999, x = 0.1, y = 0.1, t = F.NOW, class = "WARRIOR" }
    local dots = D.PartyDots(310, F.NOW)
    eq(#dots, 2, "only this floor's dots")
    eq(dots[1].who, "Alice"); eq(dots[1].dim, false)
    eq(dots[2].who, "Bob"); eq(dots[2].dim, true, "stale dots dim, they never pop out")
end

return F.wrap(T)