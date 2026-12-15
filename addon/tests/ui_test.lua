-- UI shell: slash, import/export tab, minimap, UISpecialFrames. Real Json/Import/Wanted + fixture plan.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local root = Mock.addon_dir .. "/../.."
local function fixture() local f = assert(io.open(root .. "/tests/fixtures/plan-export.txt", "rb")); local s = f:read("*a"); f:close(); return s end

local function newFrame()
    local f = { text = "", shown = false, scripts = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "CreateFontString" or k == "CreateTexture" then return function() return newFrame() end end
        if k == "GetChecked" then return function() return false end end
        return function(s) return s end
    end })
end

local printed
local function setup(withMinimap)
    Mock.reset()
    _G.GameTooltip = nil
    printed = {}
    local made = {}
    _G.CreateFrame = function(_, name) local f = newFrame(); made[#made + 1] = name or false; return f end
    _G.UIParent = newFrame()
    _G.Minimap = withMinimap and newFrame() or nil
    _G.UISpecialFrames = {}
    _G.SlashCmdList = {}
    local ns = Mock.load("Json", "Export", "Track", "Import", "Wanted", "UI")
    return ns, made
end

function T.test_slash_export_in_edit()
    local ns = setup()
    ns.UI.Slash("export")
    assert(ns.UI.edit.text:find("^TSIM%-CHAR1:[%w+/=]+%.%x%x%x%x%x%x%x%x$"), tostring(ns.UI.edit.text))
    assert(SLASH_TORPORSIM1 == "/tsim" and SlashCmdList.TORPORSIM)
end

function T.test_slash_simexport_shows_sim_text()
    local ns = setup()
    ns.UI.Slash("simexport")
    assert(ns.UI.edit.text:find("^TSIM%-SIM1\n"), tostring(ns.UI.edit.text))
    assert(ns.UI.edit.text:find("link: https://wowsim.torpor.dk/#", 1, true))
end

function T.test_failed_import_keeps_text_and_shows_error()
    local ns = setup()
    ns.UI.ShowImport()
    ns.UI.edit:SetText("TSIM1:abc.00000000")
    ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.edit.text == "TSIM1:abc.00000000", ns.UI.edit.text)
    assert(ns.UI.status.text:find("Checksum") or ns.UI.status.text:find("Ugyldig"), ns.UI.status.text)
end

function T.test_successful_import_switches_to_gear()
    local ns = setup()
    local built = 0
    ns.UI.AddTab("gear", "Gear", function() built = built + 1 end, function() end)
    ns.UI.ShowImport()
    ns.UI.edit:SetText(fixture())
    ns.UI.importBtn.scripts.OnClick()
    assert(ns.UI.status.text:find("^Plan for .* imported"), ns.UI.status.text)
    assert(ns.UI.edit.text == "" and built == 1 and TorporSimDB.ui.tab == "gear", tostring(TorporSimDB.ui.tab))
end

function T.test_unknown_arg_prints_help_no_export()
    local ns = setup()
    local called, realPrint = false, print
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    ns.BuildExport = function() called = true; return "X" end
    ns.UI.Slash("nonsense")
    local n0 = #printed; _G.print = realPrint
    assert(not called and n0 == 1 and printed[1]:find("Unknown command"), n0)
    _G.print = function(...) printed[#printed + 1] = table.concat({ ... }, " ") end
    printed = {}; ns.UI.Slash("hjælp"); local n = #printed
    _G.print = realPrint; assert(n >= 6)
end

function T.test_minimap_command_toggles()
    local ns = setup()
    ns.UI.Slash("minimap"); assert(TorporSimDB.ui.minimap == false)
    ns.UI.Slash("minimap"); assert(TorporSimDB.ui.minimap == true)
end

function T.test_special_frames_and_minimap_nil()
    local ns, made = setup(false)
    ns.UI.Show("hello")
    local found
    for _, n in ipairs(UISpecialFrames) do if n == "TorporSimFrame" then found = true end end
    assert(not found, "F221: not in UISpecialFrames (taints CloseAllWindows); EscClose handles Escape")
    assert(not ns.UI.button)
    -- login with Minimap nil creates no button
    for _, n in ipairs(made) do assert(n ~= "TorporSimMinimapButton") end
end

function T.test_minimap_button_created_on_login()
    local ns, made = setup(true)
    local ev
    for _, n in ipairs(made) do assert(n ~= "TorporSimMinimapButton", "no button at load") end
    ns.UI.MinimapButton()
    assert(ns.UI.button)
end

function T.test_sidebar_lists_pages_with_counts_and_marks_active()
    local ns = setup()
    ns.UI.AddTab("gear", "Sim plan", function() end, function() end, function() return "3/16" end)
    ns.UI.AddTab("bad", "Broken count", function() end, function() end, function() error("x") end)
    ns.UI.Open("gear")
    local keys = ns.UI.TabKeys()
    assert(keys[#keys] == "io", "Import/Export last")
    assert(ns.UI.CountOf("gear") == "3/16" and ns.UI.CountOf("bad") == "" and ns.UI.CountOf("io") == "")
    assert(ns.UI.side, "sidebar")
end

function T.test_plan_line_never_shows_question_marks()
    local ns = setup()
    assert(ns.UI.PlanLine({ char = "Maltahl", spec = "shaman-enhancement" }) == "Plan: Maltahl · shaman-enhancement")
    assert(ns.UI.PlanLine({ char = "Maltahl", spec = "x", at = "2026-12-05" }) == "Plan: Maltahl · x · imported 2026-12-05")
    assert(not ns.UI.PlanLine({ char = "?", at = "?" }):find("?", 1, true))
    ns.UI.Open("io")
    TorporSimDB.plan = { meta = { char = "Maltahl", spec = "enh" } }
    ns.UI.Refresh()
    assert(not ns.UI.header.text:find("?", 1, true) and ns.UI.footer.text == "", ns.UI.footer.text)
end

function T.test_tab_build_error_is_retried_not_cached()
    local ns = setup()
    local n = 0
    _G.geterrorhandler = function() return function() end end
    ns.UI.AddTab("bad", "Bad", function() n = n + 1; error("boom") end, function() end)
    ns.UI.Open("bad"); ns.UI.Open("bad")
    _G.geterrorhandler = nil
    assert(n == 2, n)
end

function T.test_probe_twice_creates_no_extra_frames()
    local ns = setup()
    local n = 0
    _G.CreateFrame = function() n = n + 1; return newFrame() end
    ns.UI.Probe(); local first = n
    ns.UI.Probe(); ns.UI.Probe()
    assert(n == first, n .. " vs " .. first)
end

function T.test_probe_lists_new_dependencies()
    local ns = setup()
    local s = ns.UI.Probe()
    for _, k in ipairs({ "TooltipDataProcessor", "Item:", "LootFrame_Update", "ContainerFrame_Update", "GroupLootFrame1", "BackdropTemplate", "SearchBoxTemplate" }) do
        assert(s:find(k, 1, true), k)
    end
end

function T.test_net_tip_lines_plain_words()
    local ns = setup()
    ns.Comm = { Health = function() return { state = "off", peers = 0, syncers = {}, me = false } end }
    assert(ns.UI.NetTipLines()[1]:find("/tsim comms net on", 1, true))
    ns.Comm.Health = function() return { state = "ok", peers = 4, syncers = { "Bob" }, me = false } end
    ns.Activity = { List = function() return { { line = "Bob \194\183 reached level 32 \194\183 4m" } } end }
    local l = ns.UI.NetTipLines()
    assert(l[1]:find("4 guildmates with TorporSim online. TorporSync: via Bob", 1, true), l[1])
    assert(l[2]:find("Recent guild activity", 1, true) and l[3]:find("reached level 32", 1, true))
    ns.Comm.Health = function() return { state = "partial", peers = 1, syncers = {}, me = false } end
    assert(ns.UI.NetTipLines()[1]:find("nobody online", 1, true))
end

-- 4.21 P5: "Copy TS1: to Addon" zero-reload paste — Ctrl+K opens the paste box focused (Bindings.xml TORPORSIM_PASTE)
function T.test_quick_paste_opens_the_import_box_focused_and_empty()
    local ns = setup()
    ns.UI.QuickPaste()
    assert(ns.UI.frame and ns.UI.frame.shown, "the import frame is shown")
    assert(ns.UI.edit.text == "", "the paste box starts empty")
    assert(ns.UI.hint.text:find("Ctrl-V", 1, true), tostring(ns.UI.hint.text))
    assert(ns.UI.hint.text:find("TS1", 1, true), "the hint names the TS1 kind too: " .. tostring(ns.UI.hint.text))
end

function T.test_paste_key_default_is_set_once_and_survives()
    local ns = setup()
    local keys = {}
    _G.GetBindingKey = function(n) return keys[n] end
    _G.SetBinding = function(n, k) keys[n] = k end
    ns.UI.SetPasteKeyDefault()
    assert(keys.TORPORSIM_PASTE == "CTRL-K", tostring(keys.TORPORSIM_PASTE))
    keys.TORPORSIM_PASTE = "ALT-K" -- the player re-bound it: a reload must not steal it back
    ns.UI.SetPasteKeyDefault()
    assert(keys.TORPORSIM_PASTE == "ALT-K")
end

-- 4.22.2 (NaowhForever 2.1.5): an edit box draws nothing once its text is long enough (44 KB came up empty,
-- 11 KB shows). Long exports are split into <= 10 KB parts with Previous/Next navigation; each part is
-- copied with Ctrl+A + Ctrl+C and pasted after the previous one. Parts always concatenate back to the
-- original text (review r3 nit: blank lines survived at the start and at flush boundaries).
function T.test_copy_parts_rules()
    local ns = setup()
    local C = ns.UI.CopyParts
    local p = C("short")
    assert(#p == 1 and p[1] == "short")
    p = C("")
    assert(#p == 1 and p[1] == "", "empty text still yields one part")
    local one = string.rep("a", 25000)
    p = C(one)
    assert(#p == 3 and #p[1] == 10000 and #p[2] == 10000 and #p[3] == 5000, "a single long line hard-splits at 10000")
    assert(table.concat(p, "") == one, "single-line parts reassemble with no separator")
    local lines = {}
    for i = 1, 10 do lines[i] = string.rep(string.char(97 + i % 26), 3000) end
    local multi = table.concat(lines, "\n")
    p = C(multi)
    assert(#p >= 3, "multi-line text splits into several parts")
    for _, part in ipairs(p) do assert(#part <= 10000, "part over the cap: " .. #part) end
    assert(table.concat(p, "") == multi, "multi-line parts reassemble by plain concatenation")
    -- review r3 nit 1: a leading blank line must survive the split
    local lead = "\n" .. string.rep("b", 10000)
    p = C(lead)
    assert(table.concat(p, "") == lead, "a leading blank line reassembles")
    -- review r3 nit 1: a blank line at a flush boundary must survive too
    local boundary = string.rep("a", 10000) .. "\n\nb"
    p = C(boundary)
    assert(#p >= 2, "the boundary text still splits")
    assert(table.concat(p, "") == boundary, "a blank line at a flush boundary reassembles")
    -- and the general case: any text concatenates back exactly
    local mixed = table.concat({ "", "x", "", string.rep("y", 9999), "", "z" }, "\n")
    p = C(mixed)
    assert(table.concat(p, "") == mixed, "blank lines anywhere reassemble by concatenation")
    -- review r3 nit 2: a multi-byte char straddling the cap is never cut in half
    local mb = string.rep("a", 9999) .. "\xc3\xa9" .. string.rep("b", 500)
    p = C(mb)
    assert(#p >= 2, "the multi-byte text splits")
    assert(table.concat(p, "") == mb, "the multi-byte text reassembles")
    for _, part in ipairs(p) do
      local b = part:byte(1)
      assert(not (b and b >= 0x80 and b < 0xC0), "a part starts mid-character")
    end
end

function T.test_long_export_gets_copy_part_navigation()
    local ns = setup()
    local long = string.rep("Qx7$", 7000) -- 28000 chars: the packed TSIM-CHAR1 is > 10 KB
    ns.BuildExport = function() return long end
    ns.UI.Slash("export")
    local packed = ns.PackString("TSIM-CHAR1", long)
    local parts = ns.UI.CopyParts(packed)
    assert(#parts > 1, "a > 10 KB export splits")
    assert(ns.UI.edit.text == parts[1], "the box shows part 1")
    assert(ns.UI.partPrev.shown == false and ns.UI.partNext.shown == true, "Previous hidden on part 1, Next shown")
    assert(ns.UI.hint.text:find("Part 1 of " .. #parts, 1, true), tostring(ns.UI.hint.text))
    ns.UI.partNext.scripts.OnClick()
    assert(ns.UI.edit.text == parts[2], "Next shows part 2")
    assert(ns.UI.partPrev.shown == true and ns.UI.partNext.shown == true, "both shown in the middle")
    ns.UI.partPrev.scripts.OnClick()
    assert(ns.UI.edit.text == parts[1], "Previous goes back")
    -- a short export keeps the plain single-box UX: no navigation
    ns.BuildExport = function() return "small" end
    ns.UI.Slash("export")
    assert(ns.UI.partPrev.shown == false and ns.UI.partNext.shown == false, "short export hides the navigation")
    assert(ns.UI.edit.text:sub(1, 11) == "TSIM-CHAR1:", tostring(ns.UI.edit.text))
    -- switching to the paste box hides the navigation again
    ns.UI.ShowImport()
    assert(ns.UI.partPrev.shown == false and ns.UI.partNext.shown == false)
    -- UI.Show (sim text, bug reports, ...) chunks long text the same way
    ns.UI.Show(string.rep("z", 25000), "Long")
    assert(ns.UI.edit.text == string.rep("z", 10000), "UI.Show chunks long text too")
    assert(ns.UI.partNext.shown == true, "UI.Show long text offers the navigation")
end

return T
