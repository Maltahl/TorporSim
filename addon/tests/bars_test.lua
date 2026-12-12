-- bars_test.lua (F318): Bars.lua replaces MainMenuBar / MultiBar* with SecureActionButtonTemplate bars (off by default).
-- Runs on the widget layer (wow_frames.lua). Secure writes (attributes, SetPoint, Show/Hide, parking) queue to PLAYER_REGEN_ENABLED.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, S
local BLIZZ = { "MainMenuBar", "MultiBarBottomLeft", "MultiBarBottomRight", "MultiBarRight", "MultiBarLeft" }
-- S: what the fake client says about action slots: inrange[slot], usable[slot] = { usable, noMana }, tex[slot], keys[command]
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    _G.TorporSimDB = opts.db or {}
    for k in pairs(_G) do if type(k) == "string" and (k:find("^TorporSimBars") or k:find("^TorporSimOptBars_")) then _G[k] = nil end end
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    S = { inrange = {}, usable = {}, tex = {}, keys = {}, drivers = {} }
    _G.InCombatLockdown = function() return Mock.combat end
    _G.RegisterStateDriver = function(f, state, expr) S.drivers[#S.drivers + 1] = { f = f, state = state, expr = expr } end
    _G.GetBindingKey = function(cmd) return S.keys[cmd] end
    _G.IsActionInRange = function(slot) return S.inrange[slot] end
    _G.IsUsableAction = function(slot) local u = S.usable[slot]; if u then return u[1], u[2] end return true, false end
    _G.GetActionTexture = function(slot) return S.tex[slot] end
    _G.HasAction = function(slot) return S.tex[slot] ~= nil end
    _G.GetActionCooldown = function() return 0, 0, 1 end
    for _, n in ipairs(BLIZZ) do
        if opts.only == nil or opts.only[n] then
            local f = W.CreateFrame("Frame", n, _G.UIParent)
            f:SetSize(400, 40); f:SetPoint("CENTER"); f:RegisterEvent("ACTIONBAR_SLOT_CHANGED")
        end
    end
    Mock.combat = opts.combat or false
    local ns = Mock.load("Secrets", "Settings", "Swap", "Arrange", "Tools", "Bars")
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    return ns, ns.Bars
end
local function btn(key, i) return _G["TorporSimBarsBtn_" .. key .. "_" .. i] end

function T.test_off_by_default_even_new_install()
    local _, B = setup()
    eq(B.On(), false, "new install: off")
    assert(not btn("main", 1), "nothing built")
    eq(_G.MainMenuBar:GetAlpha(), 1, "Blizzard's untouched")
    _, B = setup({ db = { lastSeenVersion = "4.19.5" } })
    eq(B.On(), false, "upgrade: off")
    eq(_G.TorporSimDB.bars_on, false)
end

function T.test_seton_builds_secure_buttons_with_attributes()
    local _, B = setup()
    eq(B.SetOn(true), true)
    eq(B.On(), true)
    for i = 1, 12 do
        local b = btn("main", i)
        assert(b, "button " .. i)
        eq(b:GetAttribute("type"), "action", "type " .. i)
        eq(b:GetAttribute("action"), i, "action " .. i)
        assert(b.icon, "icon texture")
    end
    assert(not btn("main", 13), "12 buttons")
    assert(not btn("b1", 1), "extra bars are off until chosen")
    assert(_G.TorporSimBarsBar_main:IsShown(), "bar shown")
end

function T.test_seton_in_combat_queues_until_regen()
    local _, B = setup({ combat = true })
    B.SetOn(true)
    eq(B.On(), true, "setting saved")
    assert(not btn("main", 1), "no secure frame built in combat")
    eq(_G.MainMenuBar:GetAlpha(), 1, "Blizzard's left alone in combat")
    eq(B.Pending(), true)
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    assert(btn("main", 1), "built at regen")
    eq(btn("main", 1):GetAttribute("action"), 1)
    eq(_G.MainMenuBar:GetAlpha(), 0, "parked at regen")
    eq(B.Pending(), false)
end

function T.test_blizzard_parked_then_restored_on_off()
    local _, B = setup()
    local parent = _G.MainMenuBar:GetParent()
    B.SetOn(true)
    eq(_G.MainMenuBar:GetAlpha(), 0, "alpha 0")
    eq(_G.MainMenuBar:IsVisible(), false, "under the hidden parent")
    eq(_G.MainMenuBar:IsEventRegistered("ACTIONBAR_SLOT_CHANGED"), true, "events kept")
    assert(_G.MainMenuBar:GetParent() ~= parent, "reparented")
    eq(_G.MultiBarBottomLeft:GetAlpha(), 1, "bars not chosen stay Blizzard's")
    B.SetOn(false)
    eq(_G.MainMenuBar:GetAlpha(), 1, "alpha back")
    eq(_G.MainMenuBar:GetParent(), parent, "parent back")
    eq(_G.MainMenuBar:IsVisible(), true, "visible again")
    eq(_G.TorporSimBarsBar_main:IsShown(), false, "ours hidden")
    B.SetOn(true)
    eq(_G.MainMenuBar:GetAlpha(), 0, "parked again, no reload needed")
end

function T.test_toggle_off_in_combat_queues()
    local _, B = setup()
    B.SetOn(true)
    Mock.combat = true
    B.SetOn(false)
    eq(_G.MainMenuBar:GetAlpha(), 0, "still parked in combat")
    assert(_G.TorporSimBarsBar_main:IsShown(), "our secure bar not hidden in combat")
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(_G.MainMenuBar:GetAlpha(), 1, "restored at regen")
    eq(_G.TorporSimBarsBar_main:IsShown(), false)
end

function T.test_main_bar_alias_when_only_mainactionbar_exists()
    local _, B = setup({ only = { MultiBarLeft = true } })
    _G.MainActionBar = W.CreateFrame("Frame", "MainActionBar", _G.UIParent)
    B.SetOn(true)
    eq(_G.MainActionBar:GetAlpha(), 0, "MainActionBar parked when MainMenuBar is absent")
end

function T.test_extra_bars_map_to_multibar_slot_ranges()
    local _, B = setup()
    B.SetOn(true)
    eq(B.SetCount(4), true)
    local first = { b1 = 61, b2 = 49, b3 = 25, b4 = 37 }
    local blizz = { b1 = "MultiBarBottomLeft", b2 = "MultiBarBottomRight", b3 = "MultiBarRight", b4 = "MultiBarLeft" }
    for k, s in pairs(first) do
        eq(btn(k, 1):GetAttribute("action"), s, k .. " first slot")
        eq(btn(k, 12):GetAttribute("action"), s + 11, k .. " last slot")
        eq(btn(k, 1):GetAttribute("type"), "action")
        eq(_G[blizz[k]]:GetAlpha(), 0, blizz[k] .. " parked")
    end
    B.SetCount(1)
    eq(_G.MultiBarBottomRight:GetAlpha(), 1, "bar 2 back to Blizzard's")
    eq(_G.TorporSimBarsBar_b2:IsShown(), false)
    eq(_G.MultiBarBottomLeft:GetAlpha(), 0)
    eq(B.SetCount(5), false, "max four extra bars")
    eq(B.SetBar("nope", true), false)
    eq(B.SetBar("b3", true), true)
    eq(B.Cfg().bars.b3, true)
end

function T.test_set_count_in_combat_queues()
    local _, B = setup()
    B.SetOn(true)
    Mock.combat = true
    B.SetCount(2)
    assert(not btn("b1", 1) or not _G.TorporSimBarsBar_b1:IsShown(), "nothing shown in combat")
    eq(_G.MultiBarBottomLeft:GetAlpha(), 1)
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(_G.TorporSimBarsBar_b1:IsShown(), true)
    eq(_G.MultiBarBottomLeft:GetAlpha(), 0)
end

function T.test_range_and_oom_tint()
    local _, B = setup()
    S.tex[1], S.tex[2], S.tex[3], S.tex[4] = 11, 12, 13, 14
    S.inrange[2] = false
    S.usable[3] = { true, true }   -- usable but no mana
    S.usable[4] = { false, false } -- not usable
    B.SetOn(true)
    B.UpdateAll()
    local function col(i) return btn("main", i).icon._vc end
    eq(col(1)[1], 1, "in range, usable: normal"); eq(col(1)[2], 1)
    assert(col(2)[1] > col(2)[2] and col(2)[2] < 0.5, "out of range: red")
    assert(col(3)[3] > col(3)[1], "no mana: blue")
    assert(col(4)[1] < 0.6 and col(4)[1] == col(4)[2], "unusable: grey")
    eq(btn("main", 1).icon._tex, 11, "icon from the action texture")
    S.inrange[2] = nil -- no range (no target / not a ranged action)
    B.UpdateAll()
    eq(col(2)[2], 1, "nil range: normal")
end

function T.test_secret_range_and_usable_are_never_branched_on()
    local _, B = setup()
    S.tex[1] = 11
    S.inrange[1] = Mock.SECRET
    _G.IsUsableAction = function() return Mock.SECRET, Mock.SECRET end
    B.SetOn(true)
    local ok, err = pcall(B.UpdateAll)
    assert(ok, "no Lua branch on a secret: " .. tostring(err))
    eq(btn("main", 1).icon._vc[2], 1, "secret: left untinted")
    _G.GetActionCooldown = function() return Mock.SECRET, Mock.SECRET, Mock.SECRET end
    ok, err = pcall(B.UpdateAll)
    assert(ok, "secret cooldown: " .. tostring(err))
    local src = assert(io.open(here .. "/../TorporSim/Bars.lua")):read("*a")
    assert(src:find("issecretvalue", 1, true), "guarded with issecretvalue")
end

function T.test_keybind_text_abbreviation()
    local _, B = setup()
    eq(B.Abbrev("SHIFT-1"), "S1")
    eq(B.Abbrev("CTRL-F"), "CF")
    eq(B.Abbrev("ALT-CTRL-SHIFT-Q"), "ACSQ")
    eq(B.Abbrev("BUTTON3"), "M3")
    eq(B.Abbrev("SHIFT-MOUSEWHEELUP"), "SWU")
    eq(B.Abbrev("MOUSEWHEELDOWN"), "WD")
    eq(B.Abbrev("NUMPAD7"), "N7")
    eq(B.Abbrev("SPACE"), "Sp")
    eq(B.Abbrev(nil), "")
    S.keys.ACTIONBUTTON1 = "SHIFT-1"
    S.keys.MULTIACTIONBAR1BUTTON3 = "ALT-X"
    B.SetOn(true); B.SetCount(1)
    B.UpdateAll()
    eq(btn("main", 1).hotkey:GetText(), "S1")
    eq(btn("b1", 3).hotkey:GetText(), "AX")
    eq(btn("main", 2).hotkey:GetText(), "", "unbound")
    eq(B.Command("main", 5), "ACTIONBUTTON5")
    eq(B.Command("b4", 2), "MULTIACTIONBAR4BUTTON2")
end

function T.test_paging_driver_string_and_registration()
    local _, B = setup()
    local d = B.PagingDriver(false)
    assert(d:find("[bonusbar:1]", 1, true), "stance / form page")
    assert(d:find("[bonusbar:4]", 1, true), "bonus bar 4")
    assert(d:match("%s1$"), "default page 1 last")
    assert(not d:find("mod:shift", 1, true), "shift paging off by default")
    assert(B.PagingDriver(true):find("[mod:shift]", 1, true), "optional shift page")
    B.SetOn(true)
    local n = 0
    for _, r in ipairs(S.drivers) do if r.f == _G.TorporSimBarsBar_main then n = n + 1; eq(r.state, "page"); eq(r.expr, B.PagingDriver(false)) end end
    eq(n, 1, "main bar registered once")
    assert(_G.TorporSimBarsBar_main:GetAttribute("_onstate-page"), "page snippet set")
    eq(B.PageSlot(1, 3), 3); eq(B.PageSlot(7, 1), 73)
    for _, r in ipairs(S.drivers) do assert(r.f ~= _G.TorporSimBarsBar_b1, "extra bars do not page") end
end

function T.test_arrange_parts_registered()
    local ns, B = setup()
    B.SetOn(true)
    local A = ns.Arrange
    assert(A.parts.bars_main and A.parts.bars_b1 and A.parts.bars_b4, "parts")
    eq(A.parts.bars_main.mod, "Bars")
    assert(A.parts.bars_main.w > 12 * 30, "width of 12 buttons")
    eq(A.parts.bars_main.frame, _G.TorporSimBarsBar_main, "attached")
end

function T.test_swap_registered_and_use_blizzard_toggle()
    local ns, B = setup()
    assert(ns.Swap.regs.bars, "registered with the swap helper")
    B.SetOn(true)
    eq(_G.MainMenuBar:GetAlpha(), 0)
    ns.Swap.SetUseBlizzard("bars", true)
    eq(_G.MainMenuBar:GetAlpha(), 1, "Use Blizzard's action bars: back at once")
    eq(B.Active(), false)
    ns.Swap.SetUseBlizzard("bars", false)
    eq(_G.MainMenuBar:GetAlpha(), 0)
end

function T.test_john_tools_registered_with_schemas()
    local ns, B = setup()
    local R = ns.Tools.reg
    for k, kind in pairs({ ["bars.status"] = "read", ["bars.set_on"] = "action", ["bars.set_count"] = "action", ["bars.set_bar"] = "action", ["bars.unlock"] = "action" }) do
        assert(R[k], "tool " .. k); eq(R[k].kind, kind, k)
    end
    eq(R["bars.set_on"].args.on.type, "boolean")
    eq(R["bars.set_count"].args.n.type, "number"); eq(R["bars.set_count"].args.n.max, 4)
    eq(R["bars.set_bar"].args.bar.type, "enum")
    local st = R["bars.status"].run()
    eq(st.on, false); eq(st.bars.main, true); eq(st.active, false)
    R["bars.set_on"].run({ on = true })
    eq(B.On(), true)
    R["bars.set_count"].run({ n = 2 })
    eq(B.Cfg().bars.b2, true); eq(B.Cfg().bars.b3, false)
    R["bars.set_bar"].run({ bar = "main", on = false })
    eq(B.Cfg().bars.main, false)
    eq(R["bars.status"].run().on, true)
end

function T.test_arrange_parts_are_secure_and_queue_in_combat()
    local ns, B = setup()
    B.SetOn(true)
    local A = ns.Arrange
    for _, k in ipairs({ "bars_main", "bars_b1", "bars_b2", "bars_b3", "bars_b4" }) do eq(A.parts[k].secure, true, k .. " secure") end
    Mock.combat = true
    local bar = _G.TorporSimBarsBar_main
    local n = bar:GetNumPoints()
    A.Apply("bars_main")
    eq(A.pending.bars_main, true, "queued in combat")
    eq(bar:GetNumPoints(), n)
end

function T.test_leave_vehicle_button_kept_visible_when_main_parked()
    local _, B = setup()
    local host = _G.MainMenuBar
    local leave = W.CreateFrame("Button", "MainMenuBarVehicleLeaveButton", host)
    local orig = leave:GetParent()
    B.SetOn(true)
    eq(leave:GetParent(), _G.UIParent, "reparented out of the parked bar")
    eq(leave:GetAlpha(), 1)
    B.SetOn(false)
    eq(leave:GetParent(), orig, "back in Blizzard's bar")
    -- in combat the move waits
    B.SetOn(true)
    B.SetOn(false)
    Mock.combat = true
    B.SetOn(true)
    eq(leave:GetParent(), orig, "not touched in combat")
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(leave:GetParent(), _G.UIParent, "moved at regen")
end

function T.test_set_shift_in_combat_queues_driver()
    local _, B = setup()
    B.SetOn(true)
    local n = #S.drivers
    Mock.combat = true
    B.SetShift(true)
    eq(#S.drivers, n, "no driver change in combat")
    eq(B.Pending(), true)
    Mock.combat = false; W.Fire("PLAYER_REGEN_ENABLED")
    eq(S.drivers[#S.drivers].expr, B.PagingDriver(true))
end

function T.test_size_and_gap_clamped()
    local _, B = setup({ db = { actionbars = { size = 500, gap = -3 } } })
    eq(B.Cfg().size, 64); eq(B.Cfg().gap, 0)
    _G.TorporSimDB.actionbars.size, _G.TorporSimDB.actionbars.gap = 2, 99
    eq(B.Cfg().size, 16); eq(B.Cfg().gap, 16)
end

function T.test_settings_rows()
    local _, B = setup()
    local p = W.CreateFrame("Frame", nil, _G.UIParent)
    p:SetSize(600, 400)
    local used = B.SettingsRows(p, -10)
    assert(used > 80, "rows height " .. tostring(used))
    assert(_G.TorporSimOptBars_on and _G.TorporSimOptBars_main and _G.TorporSimOptBars_b1 and _G.TorporSimOptBars_b4, "boxes")
    _G.TorporSimOptBars_on:GetScript("OnClick")(_G.TorporSimOptBars_on)
end

function T.test_module_listed_in_settings_toc_and_seam()
    local s = assert(io.open(Mock.addon_dir .. "/Settings.lua")):read("*a")
    assert(s:find("ns.Bars", 1, true), "Settings.lua module list")
    local toc = assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a")
    assert(toc:find("\nBars.lua", 1, true), "in the toc")
end

function T.test_source_rules()
    local src = assert(io.open(Mock.addon_dir .. "/Bars.lua")):read("*a")
    for _, w in ipairs({ "Molten Core", "Blackwing", "Zul'Gurub", "Ahn'Qiraj", "AQ20", "AQ40", "Naxx" }) do assert(not src:find(w, 1, true), w) end
    assert(not src:find("SendAddonMessage", 1, true) and not src:find("SendChatMessage", 1, true) and not src:find("COMBAT_LOG", 1, true), "no comms, no combat log")
    assert(not src:find("format%([\"'][^\"'\n]*%%d"), "no %d in a format (overflow on Forever): use %.0f")
    for _, ch in ipairs({ "\226\156\147", "\226\137\136", "\226\134\146" }) do assert(not src:find(ch, 1, true), "glyph the fonts lack") end
    -- never Hide a Blizzard frame, never replace its functions: park with the swap helper, hooksecurefunc only
    assert(not src:find("MainMenuBar[%w_%.%]%[\"]*:Hide", 1), "no Hide on MainMenuBar")
    assert(not src:find("MultiBar[%w_%.%]%[\"]*:Hide", 1), "no Hide on MultiBar*")
    assert(not src:find("_G%[[^%]]*blizz[^%]]*%]:Hide") and not src:find("blizz[%w_]*:Hide"), "no Hide on a Blizzard frame")
    assert(not src:find("MainMenuBar%.%w+%s*=") and not src:find("MultiBar%w*%.%w+%s*="), "no function replaced on a Blizzard bar")
    assert(src:find("W.Park(", 1, true) and src:find("W.Unpark(", 1, true) and src:find("ns.Swap", 1, true), "parks through F306")
    assert(not src:find("%.Hide%(_G"), "no Hide(_G...)")
end

-- leave _G as it was: later suites must not see our fake client
for k, fn in pairs(T) do
    T[k] = function()
        local snap = {}
        for g, v in pairs(_G) do snap[g] = v end
        local ok, err = pcall(fn)
        for g in pairs(_G) do if snap[g] == nil then _G[g] = nil end end
        for g, v in pairs(snap) do _G[g] = v end
        if not ok then error(err, 0) end
    end
end

return T
