-- Arrange.lua (F216): arrange mode for TorporSim's own HUD parts. Clean-room spec wow-forever-cleanroom/specs/naowh-unlock-mode.md
-- section 9. Runs on the widget layer (wow_frames.lua) so anchors resolve like the client; 1920x1080 at UI scale 1: 1 unit = 1 pixel.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}

local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function near(a, b, what) assert(math.abs(a - b) < 0.01, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W
local function setup()
    Mock.reset()
    _G.TorporSimDB = {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.IsShiftKeyDown = function() return false end
    local ns = Mock.load("Arrange", "Tools")
    return ns, ns.Arrange
end
-- a module's frame of w x h at the screen centre, attached to the element `key`
local function part(A, key, w, h)
    local f = W.CreateFrame("Frame", nil, _G.UIParent)
    f:SetSize(w, h); f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
    A.Attach(key, f)
    return f
end

T.test_parts_are_registered_centrally = function()
    local _, A = setup()
    for _, k in ipairs({ "tracker", "flight", "session", "john", "guide", "calls", "farms", "alerts" }) do assert(A.parts[k], k) end
end

T.test_place_is_whole_pixels = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    local l, b = A.Rect("session")
    A.Drop("session", l + 10.4, b - 3.6, true)
    local p = A.Place("session")
    eq(p.x, 10, "x"); eq(p.y, -4, "y")
    near(f:GetLeft(), l + 10, "frame moved")
end

T.test_snap_to_screen_centre_and_free_drag = function()
    local _, A = setup()
    part(A, "session", 190, 110)
    local l, b = A.Rect("session")
    A.Drop("session", l + 40, b + 4, false) -- centre y 4 px off the screen centre line: snaps back to 0
    eq(A.Place("session").y, 0, "snapped y")
    A.Drop("session", l + 40, b + 4, true) -- modifier held: no snap
    eq(A.Place("session").y, 4, "free y")
end

T.test_drop_onto_an_edge_docks = function()
    local _, A = setup()
    local tr = part(A, "tracker", 250, 120)
    local se = part(A, "session", 190, 110)
    local tl, tb = A.Rect("tracker")
    A.Drop("session", tl + 20, tb - 110 - 3, false) -- top edge 3 px under the tracker's bottom edge: docks below it
    local p = A.Place("session")
    eq(p.anchor, "tracker"); eq(p.side, "BOTTOM"); eq(p.gap, 0)
    near(se:GetTop(), tr:GetBottom(), "abuts")
end

T.test_anchor_pushes_on_growth = function()
    local _, A = setup()
    local tr = part(A, "tracker", 250, 120)
    local se = part(A, "session", 190, 110)
    A.Drop("tracker", 800, 600, true) -- placed by us: the tracker keeps its top edge (grows from TOP)
    assert(A.Anchor("session", "tracker", "BOTTOM", 6, 0))
    local top = se:GetTop()
    tr:SetHeight(150) -- the tracker grows 30 px taller from its top (grows from TOP)
    near(top - se:GetTop(), 30, "pushed down")
    near(tr:GetBottom() - se:GetTop(), 6, "gap kept")
end

T.test_anchor_cycle_refused = function()
    local _, A = setup()
    part(A, "tracker", 250, 120); part(A, "session", 190, 110)
    assert(A.Anchor("session", "tracker", "BOTTOM", 0, 0))
    local ok, why = A.Anchor("tracker", "session", "TOP", 0, 0)
    eq(ok, nil); eq(why, "cycle")
    eq(A.Anchor("tracker", "tracker", "TOP", 0, 0), nil, "self")
end

T.test_missing_anchor_falls_back_to_last_spot = function()
    local ns, A = setup()
    local se = part(A, "session", 190, 110)
    A.Drop("session", 100, 100, true)
    local store = A.Store()
    store.place.session.anchor, store.place.session.side = "gone", "TOP"
    A.Apply("session")
    near(se:GetLeft(), 100, "left"); near(se:GetBottom(), 100, "bottom")
end

T.test_grow_corner_kept = function()
    local _, A = setup()
    local fl = part(A, "flight", 240, 58) -- grows from TOP
    local l, b = A.Rect("flight")
    A.Drop("flight", l + 50, b + 50, true)
    local top = fl:GetTop()
    fl:SetHeight(90)
    near(fl:GetTop(), top, "top edge kept")
end

T.test_nudge_run_one_undo = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.Drop("session", 300, 300, true)
    A.Select("session")
    for _ = 1, 5 do A.Nudge(1, 0) end
    A.Nudge(0, 10)
    near(f:GetLeft(), 305, "nudged x"); near(f:GetBottom(), 310, "nudged y")
    assert(A.Undo())
    near(f:GetLeft(), 300, "back in one step"); near(f:GetBottom(), 300)
end

T.test_undo_cap_50 = function()
    local _, A = setup()
    part(A, "session", 190, 110)
    for i = 1, 60 do A.Drop("session", 100 + i, 100, true) end
    local n = 0
    while A.Undo() do n = n + 1 end
    eq(n, 50)
end

T.test_redo_after_undo = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.Drop("session", 100, 100, true); A.Drop("session", 200, 100, true)
    A.Undo(); near(f:GetLeft(), 100)
    assert(A.Redo()); near(f:GetLeft(), 200)
    eq(A.Redo(), false, "nothing left")
end

T.test_revert_restores_entry_state = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    local l0 = f:GetLeft()
    assert(A.Enter())
    A.Drop("session", 100, 100, true); A.Drop("session", 400, 100, true)
    A.Revert()
    eq(A.Place("session"), nil, "no place again")
    near(f:GetLeft(), l0, "module's own spot")
    A.Undo(); near(f:GetLeft(), 400, "revert is undoable")
    A.Exit()
end

T.test_layout_save_load_roundtrip = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.Drop("session", 100, 100, true)
    assert(A.SaveLayout("Raid night"))
    eq(A.SaveLayout("Raid night"), nil, "no silent replace")
    A.Drop("session", 500, 500, true)
    assert(A.LoadLayout("Raid night"))
    near(f:GetLeft(), 100)
    eq(A.Layouts()[1], "Raid night")
    assert(A.RenameLayout("Raid night", "Raids")); eq(A.Layouts()[1], "Raids")
    assert(A.DeleteLayout("Raids")); eq(#A.Layouts(), 0)
end

T.test_layout_limits = function()
    local _, A = setup()
    assert(A.SaveLayout(string.rep("x", 40))); eq(#A.Layouts()[1], 20, "name capped")
    for i = 2, 10 do assert(A.SaveLayout("L" .. i)) end
    local ok, why = A.SaveLayout("L11"); eq(ok, nil); eq(why, "10 layouts at most")
    eq(A.SaveLayout("|cffff0000|r"), nil, "empty after cleaning")
end

T.test_layout_load_is_undoable = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.Drop("session", 100, 100, true); A.SaveLayout("a")
    A.Drop("session", 300, 100, true)
    A.LoadLayout("a"); near(f:GetLeft(), 100)
    A.Undo(); near(f:GetLeft(), 300)
end

T.test_layouts_are_per_profile_and_kept = function()
    local _, A = setup()
    part(A, "session", 190, 110)
    A.SaveLayout("mine")
    _G.TorporSimDB.profileActive = "Alt"
    eq(#A.Layouts(), 0, "other profile")
    _G.TorporSimDB.settings = { tips = false } -- a preset or a pasted profile replaces the settings
    _G.TorporSimDB.profileActive = nil
    eq(A.Layouts()[1], "mine", "kept")
end

T.test_combat_exits_mode = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.parts.session.secure = true
    assert(A.Enter())
    A.Drop("session", 100, 100, true)
    W.S.combat = true
    W.Fire("PLAYER_REGEN_DISABLED")
    eq(A.IsActive(), false, "closed")
    local l = f:GetLeft()
    A.Store().place.session.x = A.Store().place.session.x + 50
    A.Apply("session")
    near(f:GetLeft(), l, "secure part not moved in combat")
    eq(A.Enter(), nil, "refused in combat")
    W.S.combat = false
    W.Fire("PLAYER_REGEN_ENABLED")
    near(f:GetLeft(), l + 50, "applied after combat")
end

T.test_drawer_part_is_secure_and_waits_for_combat = function()
    local _, A = setup()
    local f = part(A, "drawer", 130, 26)
    assert(A.parts.drawer.secure, "the strip anchors protected buttons")
    W.S.combat = true
    A.Apply("drawer")
    assert(A.pending.drawer, "move waits for PLAYER_REGEN_ENABLED")
    W.S.combat = false
    W.Fire("PLAYER_REGEN_ENABLED")
    assert(not A.pending.drawer)
end

T.test_no_blizzard_frames_touched = function()
    local _, A = setup()
    local calls = 0
    _G.EditModeManagerFrame = setmetatable({}, { __index = function() calls = calls + 1; return function() end end })
    part(A, "session", 190, 110)
    assert(A.Enter()); A.Drop("session", 100, 100, false); A.Select("session"); A.Nudge(1, 1); A.ToggleGrid(); A.Undo(); A.Exit()
    _G.EditModeManagerFrame = nil
    eq(calls, 0)
end

T.test_keys_nudge_and_escape = function()
    local _, A = setup()
    local f = part(A, "session", 190, 110)
    A.Drop("session", 100, 100, true)
    assert(A.Enter()); A.Select("session")
    local ov = A.overlay
    W.Run(ov, "OnKeyDown", "RIGHT"); near(f:GetLeft(), 101)
    _G.IsShiftKeyDown = function() return true end
    W.Run(ov, "OnKeyDown", "UP"); near(f:GetBottom(), 110)
    W.Run(ov, "OnKeyDown", "A") -- any other key goes to the game
    W.Run(ov, "OnKeyDown", "ESCAPE")
    eq(A.IsActive(), false)
end

T.test_pick_clears_note_layouts_hint_and_drag_only_update = function()
    local _, A = setup()
    part(A, "session", 190, 110)
    assert(A.Enter())
    local lay
    for _, b in ipairs({ A.bar:GetChildren() }) do if b.GetText and b:GetText() == "Layouts" then lay = b end end
    lay:Click()
    eq(A.note, "No saved layouts yet: type a name in the box and click Save", "empty layouts hint")
    A.Select("session")
    eq(A.note, nil, "picking a part brings the help back")
    assert(A.status:GetText():find("arrows 1 px", 1, true), A.status:GetText())
    local p = A.plates.session
    eq(p:GetScript("OnUpdate"), nil, "no per-frame work while not dragging")
    W.Run(p, "OnDragStart"); assert(p:GetScript("OnUpdate"), "guides follow the drag")
    W.Run(p, "OnDragStop"); eq(p:GetScript("OnUpdate"), nil, "off again after the drop")
    A.Exit()
end

T.test_alert_stack_order = function()
    local ns, A = setup()
    local Th = ns.Theme
    local a = Th.Toast("one", "", true, nil, true); local b = Th.Toast("two", "", true, nil, true); local c = Th.Toast("three", "", true, nil, true)
    assert(c.frame:GetTop() > b.frame:GetTop() and b.frame:GetTop() > a.frame:GetTop(), "newest on top")
    local slot = c.frame:GetTop() - b.frame:GetTop()
    Th.ToastRemove(b)
    near(c.frame:GetTop() - a.frame:GetTop(), slot, "gap closed")
    local l, bt = A.Rect("alerts")
    A.Drop("alerts", l - 300, bt - 200, true)
    near(c.frame:GetLeft(), l - 300, "the stack follows its mover")
end

T.test_john_tools = function()
    local ns, A = setup()
    part(A, "session", 190, 110)
    local TL = ns.Tools
    W.Fire("PLAYER_LOGIN") -- Arrange loads before Tools.lua: its tools register at login
    for _, n in ipairs({ "arrange.parts", "arrange.layouts", "arrange.open", "arrange.close", "arrange.save_layout", "arrange.load_layout", "arrange.undo", "arrange.reset_part" }) do
        assert(TL.reg[n], n)
    end
    eq(TL.Call("arrange.open").ok, true); eq(A.IsActive(), true)
    eq(TL.Call("arrange.save_layout", { name = "solo" }).ok, true)
    eq(TL.Call("arrange.layouts").r[1], "solo")
    A.Drop("session", 100, 100, true)
    eq(TL.Call("arrange.reset_part", { key = "session" }).ok, true); eq(A.Place("session"), nil)
    eq(TL.Call("arrange.reset_part", { key = "nope" }).ok, false)
    local parts = TL.Call("arrange.parts").r
    eq(#parts, 2, "only loaded modules: the session card and the alerts")
    eq(TL.Call("arrange.close").ok, true); eq(A.IsActive(), false)
    W.S.combat = true
    eq(TL.Call("arrange.open").ok, false, "never in combat")
end

-- review r1: a pull while arranging must not pop the options window back up mid-fight
T.test_combat_exit_does_not_reopen_settings = function()
    local ns, A = setup()
    local opened = 0
    local panel = W.CreateFrame("Frame", nil, _G.UIParent); panel:Show()
    ns.Settings = { panel = panel, standalone = true, Open = function() opened = opened + 1 end }
    assert(A.Enter())
    eq(panel:IsShown(), false, "options step aside")
    W.S.combat = true
    W.Fire("PLAYER_REGEN_DISABLED")
    eq(A.IsActive(), false, "closed")
    eq(opened, 0, "options not reopened in combat")
end

-- review r1: on a 4K screen (2 physical px per UIParent unit) an arrow is one physical pixel, not two
T.test_nudge_is_one_physical_pixel = function()
    local _, A = setup()
    _G.GetPhysicalScreenSize = function() return 3840, 2160 end
    local f = part(A, "session", 190, 110)
    A.Drop("session", 300, 300, true)
    A.Select("session")
    A.Nudge(1, 0)
    near(f:GetLeft(), 300.5, "half a unit = one pixel")
end

T.test_settings_row_and_slash = function()
    local ns, A = setup()
    local f = W.CreateFrame("Frame", nil, _G.UIParent); f:SetSize(380, 400)
    local h = A.SettingsRows(f, -10)
    assert(h > 0 and A.settingsBtn)
    W.Run(A.settingsBtn, "OnClick"); eq(A.IsActive(), true)
    A.Command(""); eq(A.IsActive(), false, "toggles")
    A.Command("save Raid"); eq(A.Layouts()[1], "Raid")
end

-- the only suite on the widget layer: put every global back (W.install's FauxScrollFrame_Update & co. change other files' paths)
for k, fn in pairs(T) do
    T[k] = function()
        local before = {}
        for g, v in pairs(_G) do before[g] = v end
        local ok, err = pcall(fn)
        for g in pairs(_G) do if before[g] == nil then _G[g] = nil end end
        for g, v in pairs(before) do _G[g] = v end
        assert(ok, err)
    end
end
return T
