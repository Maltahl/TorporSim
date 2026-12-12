-- MinimapSkin.lua (F325): the Blizzard minimap kept and restyled in place: square/round mask, addon-button tray, coordinates, wheel zoom.
-- Spec: owner decision 2026-12-11 (X15); Minimap:SetMaskTexture, LibDBIcon-style children ("LibDBIcon10_*"); nothing protected.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, st
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSimMM") or k:find("^TorporSimOptCB_")) then _G[k] = nil end end
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    st = { zoom = 0, mask = nil, pos = { 0.4321, 0.8770 } }
    _G.InCombatLockdown = function() return Mock.combat end
    local mm = W.CreateFrame("Frame", "Minimap", _G.UIParent)
    mm:SetSize(140, 140); mm:SetPoint("TOPRIGHT", -20, -20)
    function mm:SetMaskTexture(t) st.mask = t end
    function mm:GetZoom() return st.zoom end
    function mm:SetZoom(z) st.zoom = z end
    function mm:GetZoomLevels() return 6 end
    _G.Minimap = mm
    for _, n in ipairs(opts.buttons or { "LibDBIcon10_Foo", "LibDBIcon10_Bar" }) do
        local b = W.CreateFrame("Button", n, mm); b:SetSize(31, 31); b:SetPoint("TOPLEFT", 0, 0)
    end
    local other = W.CreateFrame("Button", "MiniMapMailFrame", mm); other:SetSize(30, 30) -- Blizzard's own: never collected
    _G.C_Map = { GetBestMapForUnit = function() return st.noMap and nil or 1453 end,
        GetPlayerMapPosition = function() if st.noPos then return nil end return { GetXY = function() return st.pos[1], st.pos[2] end } end }
    Mock.combat = opts.combat or false
    local ns = Mock.load("Tools", "MinimapSkin")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.MinimapSkin
end

function T.test_default_changes_nothing()
    local _, M = setup()
    eq(st.mask, nil, "mask untouched")
    eq(_G.Minimap:IsMouseWheelEnabled(), false, "wheel untouched")
    eq(_G.GetMinimapShape, nil, "no shape global")
    eq(_G.LibDBIcon10_Foo:GetParent(), _G.Minimap, "buttons stay")
    eq(M.Cfg().shape, "round", "round default")
end

function T.test_square_mask_and_shape_global()
    local _, M = setup()
    eq(M.SetShape("square"), true)
    assert(st.mask and st.mask:find("WHITE8X8"), "square mask: " .. tostring(st.mask))
    eq(_G.GetMinimapShape(), "SQUARE", "LibDBIcon shape global")
    M.SetShape("round")
    assert(st.mask and st.mask:find("MinimapMask"), "round mask: " .. tostring(st.mask))
    eq(_G.GetMinimapShape(), "ROUND")
    eq(M.SetShape("hexagon"), nil, "bad shape refused")
end

function T.test_shape_applies_on_login_when_saved()
    setup({ db = { minimapskin = { shape = "square" } } })
    assert(st.mask and st.mask:find("WHITE8X8"), "saved square applied")
end

function T.test_wheel_zoom_hooks_not_replaces()
    local _, M = setup()
    local orig = function() end
    _G.Minimap._scripts.OnMouseWheel = orig
    M.SetWheel(true)
    eq(_G.Minimap:IsMouseWheelEnabled(), true)
    eq(_G.Minimap:GetScript("OnMouseWheel"), orig, "script not replaced")
    local fire = function(d) for _, h in ipairs(_G.Minimap._hooks and _G.Minimap._hooks.OnMouseWheel or {}) do h(_G.Minimap, d) end end
    fire(1); eq(st.zoom, 1, "wheel up zooms in")
    fire(1); fire(1); fire(1); fire(1); fire(1); fire(1); eq(st.zoom, 5, "clamped at max")
    fire(-1); eq(st.zoom, 4, "wheel down zooms out")
    for _ = 1, 9 do fire(-1) end; eq(st.zoom, 0, "clamped at min")
end

function T.test_wheel_off_ignores_scroll()
    local _, M = setup()
    M.SetWheel(true); M.SetWheel(false)
    for _, h in ipairs(_G.Minimap._hooks and _G.Minimap._hooks.OnMouseWheel or {}) do h(_G.Minimap, 1) end
    eq(st.zoom, 0, "off: no zoom")
end

function T.test_coordinates_one_decimal_and_blank_without_position()
    local _, M = setup()
    M.SetCoords(true)
    local fs = M.coordText
    assert(fs, "coord text made")
    M.UpdateCoords()
    eq(fs:GetText(), "43.2, 87.7", "format")
    st.noPos = true; M.UpdateCoords()
    eq(fs:GetText(), "", "no position: blank")
    M.SetCoords(false)
    eq(M.coordText:IsShown(), false, "off: hidden")
end

function T.test_tray_collects_only_libdbicon_buttons_and_restores()
    local _, M = setup()
    M.SetTray(true)
    local tray = M.tray
    assert(tray, "tray made")
    eq(_G.LibDBIcon10_Foo:GetParent(), tray, "foo in tray")
    eq(_G.LibDBIcon10_Bar:GetParent(), tray, "bar in tray")
    eq(_G.MiniMapMailFrame:GetParent(), _G.Minimap, "Blizzard's own stays")
    eq(M.TrayCount(), 2)
    M.SetTray(false)
    eq(_G.LibDBIcon10_Foo:GetParent(), _G.Minimap, "back on the minimap")
    eq(_G.LibDBIcon10_Foo:IsShown(), true)
end

function T.test_release_keeps_a_button_the_user_had_hidden_hidden()
    local _, M = setup()
    _G.LibDBIcon10_Bar:Hide()
    M.SetTray(true)
    M.SetTray(false)
    eq(_G.LibDBIcon10_Foo:IsShown(), true, "shown one stays shown")
    eq(_G.LibDBIcon10_Bar:IsShown(), false, "hidden one stays hidden")
end

function T.test_tray_toggle_button_shows_and_hides_tray()
    local _, M = setup()
    M.SetTray(true)
    eq(M.tray:IsShown(), false, "closed by default")
    M.ToggleTray(); eq(M.tray:IsShown(), true)
    M.ToggleTray(); eq(M.tray:IsShown(), false)
end

function T.test_tray_waits_for_combat()
    local _, M = setup({ combat = true })
    M.SetTray(true)
    eq(_G.LibDBIcon10_Foo:GetParent(), _G.Minimap, "no reparent in combat")
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(_G.LibDBIcon10_Foo:GetParent(), M.tray, "collected after combat")
end

function T.test_late_button_collected_on_next_pass()
    local _, M = setup()
    M.SetTray(true)
    local b = W.CreateFrame("Button", "LibDBIcon10_Late", _G.Minimap); b:SetSize(31, 31)
    M.Collect()
    eq(b:GetParent(), M.tray, "late button")
    eq(M.TrayCount(), 3)
end

function T.test_tools_registered_and_safe()
    local ns, M = setup()
    for _, n in ipairs({ "minimap.status", "minimap.set_shape", "minimap.set_coords", "minimap.set_wheel_zoom", "minimap.set_tray" }) do
        assert(ns.Tools.reg[n], n .. " registered")
    end
    local ok = ns.Tools.reg["minimap.set_shape"].run({ shape = "square" })
    eq(ok, true)
    eq(M.Cfg().shape, "square")
    local s = ns.Tools.reg["minimap.status"].run()
    eq(s.shape, "square")
    eq(s.tray, false)
end

function T.test_settings_rows_make_checks()
    local ns, M = setup()
    local parent = W.CreateFrame("Frame", nil, _G.UIParent)
    local used = M.SettingsRows(parent, -10)
    assert(type(used) == "number" and used > 0, "rows height")
    assert(_G.TorporSimOptCB_mmcoords, "coords check")
end

-- leave no globals behind for the next test file
for name, fn in pairs(T) do
    T[name] = function()
        local saved = {}
        for k, v in pairs(_G) do saved[k] = v end
        local ok, err = pcall(fn)
        for k in pairs(_G) do if saved[k] == nil then _G[k] = nil end end
        for k, v in pairs(saved) do _G[k] = v end
        if not ok then error(err, 0) end
    end
end
return T
