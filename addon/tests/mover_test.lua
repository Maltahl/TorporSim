-- Mover.lua (F329): drag, scale and remember Blizzard windows outside Edit Mode. Out of combat only for protected frames,
-- re-applied on OnShow (HookScript), bounded SavedVariables, John tools, never Hide() a Blizzard frame.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local combat, shift, ctrl, frames
local function fake(name, protected)
    local f = { name = name, hooks = {}, pt = { "CENTER", "UIParent", "CENTER", 0, 0 }, scale = 1, protected = protected, calls = {} }
    function f:GetName() return self.name end
    function f:IsProtected() return self.protected, true end
    function f:HookScript(n, fn) self.hooks[n] = self.hooks[n] or {}; table.insert(self.hooks[n], fn) end
    function f:HasScript() return true end
    function f:SetMovable() self.touched = true end
    function f:EnableMouse() end
    function f:EnableMouseWheel() self.touched = true end
    function f:SetClampedToScreen() self.touched = true end
    function f:StartMoving() self.moving = true end
    function f:StopMovingOrSizing() self.moving = false end
    function f:ClearAllPoints() self.pt = nil end
    function f:SetPoint(p, rel, rp, x, y) self.pt = { p, rel, rp, x, y }; self.sets = (self.sets or 0) + 1 end
    function f:GetPoint() local p = self.pt; if p then return p[1], (p[2] == "UIParent" and _G.UIParent or p[2]), p[3], p[4], p[5] end end
    function f:SetScale(s) self.scale = s end
    function f:GetScale() return self.scale end
    function f:Hide() error("Hide() on a Blizzard frame") end
    function f:fire(n, ...) for _, h in ipairs(self.hooks[n] or {}) do h(self, ...) end end
    return f
end
local function setup()
    Mock.reset()
    _G.TorporSimDB = {}
    combat, shift, ctrl = false, false, false
    _G.UIParent = { GetName = function() return "UIParent" end }
    _G.InCombatLockdown = function() return combat end
    _G.IsShiftKeyDown = function() return shift end
    _G.IsControlKeyDown = function() return ctrl end
    for _, n in ipairs({ "MailFrame", "MerchantFrame", "ClassTrainerFrame", "CharacterFrame", "TradeSkillFrame", "QuestFrame", "BankFrame" }) do
        _G[n] = fake(n, n ~= "ClassTrainerFrame")
    end
    local ns = Mock.load("Tools", "Mover")
    return ns, ns.Mover
end
local function drag(f, x, y)
    shift = true
    f:fire("OnMouseDown", "LeftButton")
    eq(f.moving, true, "moving")
    f.pt = { "TOPLEFT", "UIParent", "BOTTOMLEFT", x, y }
    f:fire("OnMouseUp", "LeftButton")
    shift = false
end

T.test_seven_windows_known = function()
    local _, M = setup()
    local keys = {}
    for _, r in ipairs(M.FRAMES) do keys[r.key] = true end
    for _, k in ipairs({ "mail", "merchant", "trainer", "character", "professions", "quest", "bank" }) do assert(keys[k], k) end
end

T.test_shift_drag_saves_and_onshow_reapplies = function()
    local _, M = setup()
    M.AttachAll()
    drag(_G.MailFrame, 120.4, 640.6)
    local s = M.Get("mail")
    eq(s.x, 120, "x whole"); eq(s.y, 641, "y whole"); eq(s.point, "TOPLEFT")
    _G.MailFrame.pt = { "TOPLEFT", "UIParent", "TOPLEFT", 16, -116 } -- Blizzard re-anchors on show
    _G.MailFrame:fire("OnShow")
    eq(_G.MailFrame.pt[4], 120, "re-applied"); eq(_G.MailFrame.pt[5], 641)
end

T.test_plain_click_does_not_move = function()
    local _, M = setup()
    M.AttachAll()
    _G.MailFrame:fire("OnMouseDown", "LeftButton")
    assert(not _G.MailFrame.moving)
end

T.test_protected_frame_in_combat_waits = function()
    local _, M = setup()
    M.AttachAll()
    drag(_G.MerchantFrame, 50, 500)
    _G.MerchantFrame.pt = { "TOPLEFT", "UIParent", "TOPLEFT", 0, 0 }
    combat = true
    _G.MerchantFrame.sets = 0
    _G.MerchantFrame:fire("OnShow")
    eq(_G.MerchantFrame.sets, 0, "no SetPoint on a protected frame in combat")
    shift = true; _G.MerchantFrame.moving = nil; _G.MerchantFrame:fire("OnMouseDown", "LeftButton"); eq(_G.MerchantFrame.moving, nil, "no drag in combat")
    combat = false
    M.OnEvent("PLAYER_REGEN_ENABLED")
    eq(_G.MerchantFrame.pt[4], 50, "applied after combat")
end

T.test_unprotected_frame_moves_in_combat = function()
    local _, M = setup()
    M.AttachAll()
    drag(_G.ClassTrainerFrame, 10, 20) -- fake marks the trainer as not protected
    _G.ClassTrainerFrame.pt = { "CENTER", "UIParent", "CENTER", 0, 0 }
    combat = true
    _G.ClassTrainerFrame:fire("OnShow")
    eq(_G.ClassTrainerFrame.pt[4], 10)
end

T.test_scale_clamped_and_applied = function()
    local _, M = setup()
    M.AttachAll()
    eq(M.SetScale("mail", 9), 1.5, "clamped high")
    eq(M.SetScale("mail", 0.1), 0.5, "clamped low")
    eq(M.SetScale("mail", 1.23), 1.25, "0.05 steps")
    eq(_G.MailFrame.scale, 1.25)
    ctrl = true; _G.MailFrame:fire("OnMouseWheel", 1)
    eq(M.Get("mail").scale, 1.3, "ctrl wheel steps 0.05")
end

T.test_lock_blocks_drag_not_apply = function()
    local _, M = setup()
    M.AttachAll()
    drag(_G.MailFrame, 30, 40)
    M.SetLock(true)
    shift = true; _G.MailFrame.moving = nil; _G.MailFrame:fire("OnMouseDown", "LeftButton")
    eq(_G.MailFrame.moving, nil, "locked: no drag")
    _G.MailFrame.pt = { "CENTER", "UIParent", "CENTER", 0, 0 }
    _G.MailFrame:fire("OnShow")
    eq(_G.MailFrame.pt[4], 30, "locked still re-applies")
end

T.test_reset_restores_original_and_forgets = function()
    local _, M = setup()
    _G.MailFrame.pt = { "TOPLEFT", "UIParent", "TOPLEFT", 16, -116 }
    M.AttachAll()
    drag(_G.MailFrame, 300, 300); M.SetScale("mail", 1.2)
    eq(M.Reset("mail"), true)
    eq(M.Get("mail"), nil, "forgotten")
    eq(_G.MailFrame.pt[4], 16); eq(_G.MailFrame.pt[5], -116); eq(_G.MailFrame.scale, 1)
    drag(_G.BankFrame, 1, 2); drag(_G.QuestFrame, 3, 4)
    eq(M.Reset(), 2, "reset all counts")
end

T.test_late_loaded_frame_attaches_on_addon_loaded = function()
    local _, M = setup()
    local late = _G.TradeSkillFrame; _G.TradeSkillFrame = nil
    M.AttachAll()
    eq(M.Attached("professions"), false)
    _G.TradeSkillFrame = late
    M.OnEvent("ADDON_LOADED", "Blizzard_TradeSkillUI")
    eq(M.Attached("professions"), true)
end

T.test_saved_data_is_bounded_and_sanitised = function()
    local _, M = setup()
    _G.TorporSimDB.mover = { frames = { mail = { point = "evil", x = 1e9, y = "a", scale = 40 }, junk1 = { x = 1 }, junk2 = { x = 1 } }, lock = "yes" }
    M.AttachAll()
    local s = M.Get("mail")
    eq(s, nil, "a bad point is dropped")
    eq(_G.TorporSimDB.mover.frames.junk1, nil, "unknown keys pruned")
    eq(M.Locked(), false, "lock must be a real boolean")
    drag(_G.MailFrame, 1e9, -1e9)
    eq(M.Get("mail").x, 4000, "clamped"); eq(M.Get("mail").y, -4000)
end

T.test_never_hides_and_nil_api_is_safe = function()
    local _, M = setup()
    _G.InCombatLockdown = nil; _G.IsShiftKeyDown = nil; _G.IsControlKeyDown = nil
    for k in pairs({ "MailFrame", "BankFrame" }) do local _ = k end
    _G.MailFrame.IsProtected = nil
    M.AttachAll()
    _G.MailFrame:fire("OnShow")
    _G.MailFrame:fire("OnMouseDown", "LeftButton") -- no modifier API: no drag, no error
    M.Reset()
end

T.test_john_tools = function()
    local ns, M = setup()
    M.AttachAll()
    local Tl = ns.Tools
    drag(_G.MailFrame, 5, 6)
    local r = Tl.Call("mover.list"); assert(r.ok, r.err)
    assert(type(r.r) == "table" and #r.r.windows == 7 and r.r.windows[1].key)
    r = Tl.Call("mover.set_lock", { on = true }); assert(r.ok, r.err); eq(M.Locked(), true)
    r = Tl.Call("mover.set_scale", { key = "mail", scale = 1.1 }); assert(r.ok, r.err); eq(M.Get("mail").scale, 1.1)
    r = Tl.Call("mover.set_scale", { key = "nope", scale = 1 }); assert(not r.ok)
    r = Tl.Call("mover.reset", {}); assert(r.ok, r.err); eq(M.Get("mail"), nil)
    combat = true
    r = Tl.Call("mover.reset", {}); assert(not r.ok and r.err == "in combat")
end

T.test_settings_rows = function()
    local ns, M = setup()
    local made = {}
    local function obj() local o = {}; setmetatable(o, { __index = function(_, k) return function() end end }); return o end
    local f = obj()
    f.CreateFontString = function() return obj() end
    _G.CreateFrame = function(kind, name) local o = obj(); made[#made + 1] = kind; o.SetScript = function(self, n, fn) self[n] = fn end; return o end
    local h = M.SettingsRows(f, -10)
    assert(h > 0 and #made >= 2)
    assert(M.resetBtn and M.lockBox)
    M.AttachAll()
    drag(_G.MailFrame, 5, 6)
    M.resetBtn.OnClick(M.resetBtn)
    eq(M.Get("mail"), nil)
end

T.test_attach_in_combat_waits_for_regen = function()
    local _, M = setup()
    combat = true
    eq(M.AttachAll(), 1, "only the unprotected trainer attaches in combat")
    eq(_G.MailFrame.touched, nil, "no SetMovable/Clamp/Wheel in combat")
    eq(M.Attached("trainer"), true, "an unprotected frame may attach")
    combat = false
    M.OnEvent("PLAYER_REGEN_ENABLED")
    eq(M.Attached("mail"), true); eq(_G.MailFrame.touched, true)
    M.OnEvent("PLAYER_REGEN_ENABLED") -- idempotent: no second hook
    eq(#_G.MailFrame.hooks.OnShow, 1)
end

T.test_scale_change_keeps_the_window_in_place = function()
    local _, M = setup()
    M.AttachAll()
    drag(_G.MailFrame, 100, 300)
    M.SetScale("mail", 1.5)
    eq(M.Get("mail").x, 67, "offset converted"); eq(M.Get("mail").y, 200)
    eq(_G.MailFrame.pt[4], 67)
end

T.test_reset_keeps_original_anchor_frame = function()
    local _, M = setup()
    local other = {}
    _G.MailFrame.pt = { "TOPLEFT", other, "TOPLEFT", 16, -116 }
    M.AttachAll()
    drag(_G.MailFrame, 5, 5)
    M.Reset("mail")
    assert(_G.MailFrame.pt[2] == other, "relativeTo kept")
end

-- put every global back: the fakes (UIParent, the Blizzard frames) must not leak into other suites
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
