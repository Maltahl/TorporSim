-- F313: Characters, Gear planner and Sim plan as tabs of CharacterFrame, an inspect pane in InspectFrame, main-window tabs hide while on.
-- Fakes: loose frames (any method is a no-op returning the frame), CharacterFrame/InspectFrame that refuse SetScript (Blizzard's frames).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function newFrame(blizz)
    local f = { text = "", shown = false, scripts = {}, hooks = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true; for _, fn in ipairs(s.hooks.OnShow or {}) do fn(s) end end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetParent" then return function(s, p) s.parent = p end end
        if k == "HookScript" then return function(s, n, fn) s.hooks[n] = s.hooks[n] or {}; table.insert(s.hooks[n], fn) end end
        if k == "SetScript" then return function(s, n, fn) if blizz then error("SetScript on a Blizzard frame") end; s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

local hooked, st
local function setup(o)
    Mock.reset({ name = "Maltahl" })
    st = { combat = false, notified = 0, gear = {}, inspectShown = true }
    for k, v in pairs(o or {}) do st[k] = v end
    hooked = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); f.name = name; if name then _G[name] = f end; return f end
    _G.UIParent = newFrame()
    _G.UISpecialFrames = {}
    _G.SlashCmdList = {}
    _G.GameTooltip = nil
    _G.InCombatLockdown = function() return st.combat end
    _G.hooksecurefunc = function(n) hooked[#hooked + 1] = n end
    _G.CharacterFrame = newFrame(true)
    _G.InspectFrame = newFrame(true); _G.InspectFrame.unit = "target"; _G.InspectFrame.shown = st.inspectShown
    _G.NotifyInspect = function() st.notified = st.notified + 1 end
    _G.UnitName = function() return "Brannoc" end
    _G.UnitClass = function() return "Warrior", "WARRIOR" end
    _G.UnitLevel = function() return 60 end
    _G.GetInventoryItemLink = function(u, slot) return st.gear[slot] end
    _G.C_Item = { GetItemInfo = function(l) return "I", l, 4, 60, 60, "Armor", "Plate", 1, "INVTYPE_CHEST" end }
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "Swap", "UI", "Raid", "Tools", "CharTabs")
    return ns, ns.CharTabs
end
local function addTabs(ns)
    local built = {}
    for _, k in ipairs({ "chars", "level", "gear", "bis" }) do
        ns.UI.AddTab(k, "T-" .. k, function(pane) built[k] = (built[k] or 0) + 1 end, function() end)
    end
    return built
end

function T.test_on_by_default_hides_hosted_tabs_from_main_window()
    local ns, CT = setup()
    addTabs(ns)
    CT.Apply()
    assert(CT.On())
    for _, k in ipairs({ "chars", "level", "gear" }) do assert(not ns.UI.IsTabVisible(k), k) end
    assert(ns.UI.IsTabVisible("bis"))
end

function T.test_toggle_back_shows_the_tabs_again_and_hides_ours()
    local ns, CT = setup()
    addTabs(ns)
    CT.Apply()
    CT.Set(false)
    for _, k in ipairs({ "chars", "level", "gear" }) do assert(ns.UI.IsTabVisible(k), k) end
    for _, b in pairs(CT.buttons) do assert(not b:IsShown()) end
    assert(_G.TorporSimDB.charTabs == false)
    CT.Set(true)
    assert(not ns.UI.IsTabVisible("level"))
end

function T.test_three_tab_buttons_on_character_frame_and_click_builds_once()
    local ns, CT = setup()
    local built = addTabs(ns)
    CT.Apply()
    assert(#CT.order == 3 and CT.buttons.chars and CT.buttons.level and CT.buttons.gear)
    CT.Select("level"); CT.Select("gear"); CT.Select("level")
    assert(built.level == 1 and built.gear == 1 and not built.chars, tostring(built.level))
    assert(CT.current == "level")
    assert(ns.UI.Pane("level").parent ~= nil)
end

function T.test_blizzard_subframe_switch_hides_our_pane_via_post_hook()
    _G.CharacterFrame_ShowSubFrame = function() end
    local ns, CT = setup()
    addTabs(ns)
    CT.Apply()
    CT.Select("chars")
    assert(CT.current == "chars")
    CT.OnBlizzardTab()
    assert(CT.current == nil)
    local seen = false
    for _, n in ipairs(hooked) do if n == "CharacterFrame_ShowSubFrame" then seen = true end end
    assert(seen, "post-hook on CharacterFrame_ShowSubFrame")
    _G.CharacterFrame_ShowSubFrame = nil
end

function T.test_never_sets_script_on_character_or_inspect_frame()
    local ns, CT = setup()
    addTabs(ns)
    assert(pcall(CT.Apply))
    assert(pcall(CT.HookInspect))
    assert(#_G.CharacterFrame.hooks.OnShow >= 1)
end

function T.test_ui_open_of_a_hosted_tab_goes_to_the_character_frame()
    local ns, CT = setup()
    addTabs(ns)
    CT.Apply()
    local shown
    _G.ShowUIPanel = function(f) shown = f; f:Show() end
    ns.UI.Open("level")
    assert(shown == _G.CharacterFrame and CT.current == "level")
end

function T.test_combat_defers_pane_build_to_regen()
    local ns, CT = setup({ combat = true })
    local built = addTabs(ns)
    CT.Apply()
    CT.Select("gear")
    assert(not built.gear and CT.pendingTab == "gear")
    st.combat = false
    CT.OnEvent("PLAYER_REGEN_ENABLED")
    assert(built.gear == 1 and CT.current == "gear")
end

function T.test_combat_open_of_a_closed_sheet_waits_for_regen()
    local ns, CT = setup({ combat = true })
    addTabs(ns)
    CT.Apply()
    local shown = 0
    _G.ShowUIPanel = function(f) shown = shown + 1; f:Show() end
    assert(not CT.Open("gear"), "in combat with the sheet closed: false, no error")
    assert(shown == 0, "ShowUIPanel is not called in combat")
    st.combat = false
    CT.OnEvent("PLAYER_REGEN_ENABLED")
    assert(shown == 1 and _G.CharacterFrame:IsShown(), "the sheet opens when combat ends")
    assert(CT.current == "gear", "and lands on the requested page")
end

function T.test_inspect_card_reads_the_open_inspect_and_never_asks()
    local ns, CT = setup()
    for _, s in ipairs({ 1, 3, 5, 7 }) do st.gear[s] = "|cffa335ee|Hitem:" .. (1000 + s) .. ":0::::::::60:::::|h[I]|h|r" end
    local c = CT.InspectCard()
    assert(c and c.name == "Brannoc" and c.score and c.ilvl and c.enchOf == 4 and c.ench == 0)
    assert(st.notified == 0)
end

function T.test_inspect_card_nothing_when_inspect_is_not_shown()
    local ns, CT = setup({ inspectShown = false })
    local c, why = CT.InspectCard()
    assert(c == nil and why, tostring(why))
    assert(st.notified == 0)
end

function T.test_john_tools_registered_and_safe()
    local ns, CT = setup()
    addTabs(ns)
    local R = ns.Tools
    for _, n in ipairs({ "chartabs.status", "chartabs.set", "chartabs.open", "inspect.summary" }) do assert(R.reg[n], n) end
    assert(R.reg["chartabs.status"].kind == "read" and R.reg["chartabs.set"].kind == "action")
    local r = R.reg["chartabs.status"].run({})
    assert(r.on == true and #r.tabs == 3)
    R.reg["chartabs.set"].run({ on = false })
    assert(not CT.On())
end

function T.test_chartabs_open_tool_never_double_queues_in_combat()
    -- 4.22.1 review: CT.Open queues to PLAYER_REGEN_ENABLED and returns false; the tool must not also queue the
    -- main window, or "TorporSim opens after combat" prints while the character sheet is what actually opens
    local ns, CT = setup({ combat = true })
    addTabs(ns)
    local opened = 0
    ns.UI.Open = function() opened = opened + 1 end
    assert(ns.Tools.reg["chartabs.open"].run({ page = "chars" }))
    assert(CT.pendingOpen == "chars", tostring(CT.pendingOpen))
    assert(opened == 0, "a queued open must not also queue the main window, got " .. opened)
    -- out of combat with the pages back off the sheet: the tool still falls back to the main window
    local ns2, CT2 = setup()
    addTabs(ns2)
    CT2.Set(false)
    local opened2 = 0
    ns2.UI.Open = function() opened2 = opened2 + 1 end
    ns2.Tools.reg["chartabs.open"].run({ page = "chars" })
    assert(opened2 == 1, "a page not on the sheet opens in the main window, got " .. opened2)
end

function T.test_settings_row_reports_height()
    local ns, CT = setup()
    local h = CT.SettingsRows(newFrame(), -10)
    assert(type(h) == "number" and h > 0)
end

return T
