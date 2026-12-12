-- F316: the TorporSim Group Finder window (LFGWindow.lua) replaces Blizzard's LFGParentFrame through Swap (F306); the Groups view is
-- one code path with two hosts (the window and Guild > Chat); Create Listing hand-off with a 15 s wait; John tools. Fake clock, fake frames.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock
local function fake(name)
    local f = { shown = false, hooks = {}, hides = 0, name = name }
    function f:HookScript(n, fn) self.hooks[n] = self.hooks[n] or {}; table.insert(self.hooks[n], fn) end
    function f:SetScript() error("SetScript on a Blizzard frame") end
    local function run(self, n, ...) for _, fn in ipairs(self.hooks[n] or {}) do fn(self, ...) end end
    f.run = run
    function f:Show() if not self.shown then self.shown = true; run(self, "OnShow") end end
    function f:Hide() self.hides = self.hides + 1; if self.shown then self.shown = false; run(self, "OnHide") end end
    function f:IsShown() return self.shown end
    function f:SetAlpha() end
    function f:EnableMouse() end
    if name then _G[name] = f end
    return f
end
local function setup(o)
    o = o or {}
    Mock.reset()
    clock = 100
    _G.GetTime = function() return clock end
    _G.time = function() return 1796799600 + math.floor(clock) end
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return Mock.combat end
    _G.HideUIPanel = function(f) f:Hide() end
    _G.ShowUIPanel = function(f) f:Show() end
    _G.C_ChatInfo = { InChatMessagingLockdown = function() return o.lockdown or false end }
    _G.issecretvalue = function() return false end
    for _, n in ipairs({ "LFGParentFrame", "FriendsFrame" }) do _G[n] = nil end
    if o.blizz ~= false then fake("LFGParentFrame") end
    local ns = Mock.load("Json", "Settings", "Swap", "Tools", "LFGChat", "LFGCards", "LFGWindow")
    return ns, ns.LFGWindow
end

function T.test_registered_with_swap_hide_mode_on_lfgparentframe()
    local ns, W = setup()
    local r = ns.Swap.regs.lfg
    assert(r, "registered with Swap")
    eq(r.frame, "LFGParentFrame"); eq(r.mode, "hide"); eq(r.label, "group finder")
end

function T.test_onshow_posthook_closes_blizzards_out_of_combat_and_opens_ours()
    local ns, W = setup()
    local opened = 0
    W.Open = function() opened = opened + 1; return true end
    local f = _G.LFGParentFrame
    f:Show()
    eq(f.shown, false, "HideUIPanel from the OnShow post-hook"); eq(opened, 1, "ours opened")
    assert(#f.hooks.OnShow >= 1 and not f.hooks.OnShow.replaced, "HookScript only")
end

function T.test_in_combat_blizzards_left_alone()
    local ns, W = setup()
    W.Open = function() return true end
    Mock.combat = true
    _G.LFGParentFrame:Show()
    eq(_G.LFGParentFrame.shown, true, "theirs untouched in combat")
    Mock.combat = false
end

function T.test_toggle_back_command_and_setting()
    local ns, W = setup()
    W.Open = function() return true end
    W.Command("blizzard")
    eq(ns.Swap.UseBlizzard("lfg"), true); eq(_G.TorporSimDB.swap.lfg, true, "saved per account (Settings > Windows)")
    _G.LFGParentFrame:Show()
    eq(_G.LFGParentFrame.shown, true, "Blizzard mode leaves theirs open")
    W.Command("ours")
    eq(ns.Swap.UseBlizzard("lfg"), false)
end

function T.test_ui_slash_routes_lfg_blizzard_but_keeps_the_activity_note()
    local src = io.open(Mock.addon_dir .. "/UI.lua"):read("*a")
    assert(src:find('LFGWindow', 1, true), "UI.lua routes /tsim lfg blizzard")
end

function T.test_create_listing_handoff_waits_15s_for_active_entry_update()
    local ns, W = setup()
    W.Open = function() return true end
    local btn = fake()
    W.HookPostButton(btn)
    assert(btn.hooks.OnClick and #btn.hooks.OnClick == 1, "post-hook on the post button (HookScript)")
    W.Command("blizzard") -- the player is on Blizzard's Create Listing tab
    btn:run("OnClick")
    eq(W.HandOff.waiting(), true, "armed")
    clock = clock + 5
    W.OnEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    eq(W.HandOff.waiting(), false, "answered")
    eq(ns.Swap.UseBlizzard("lfg"), false, "we take over after the post click")
    eq(W.pane, "group", "Your group pane")
end

function T.test_handoff_times_out_after_15s()
    local ns, W = setup()
    W.Open = function() return true end
    local btn = fake(); W.HookPostButton(btn)
    W.Command("blizzard"); btn:run("OnClick")
    clock = clock + 16
    W.OnEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    eq(ns.Swap.UseBlizzard("lfg"), true, "late event ignored: Blizzard's tab stays")
    eq(W.HandOff.waiting(), false)
end

function T.test_john_tools_registered_and_window_refused_in_combat()
    local ns, W = setup()
    W.Open = function(pane) W.pane = pane or W.pane; return true end
    local TL = ns.Tools
    for _, n in ipairs({ "lfg.window", "lfg.switch_window" }) do assert(TL.reg[n], n) end
    local r = TL.Call("lfg.window", { pane = "post" })
    eq(r.ok, true); eq(r.r.opened, true); eq(W.pane, "post")
    eq(TL.Call("lfg.window", { pane = "nonsense" }).ok, false, "schema rejects an unknown pane")
    Mock.combat = true
    r = TL.Call("lfg.window", { pane = "browse" })
    assert(not (r.ok and r.r.opened), "never UI changes in combat")
    Mock.combat = false
end

function T.test_lockdown_keeps_stale_cards_and_says_so()
    local ns, W = setup({ lockdown = true })
    local C = ns.LFGCards
    C.Refresh()
    eq(W.Notice(), C.Notice(), "the window shows the cards' own stale notice")
end

-- the Groups view: one code path, two hosts
local function frame()
    local f = { scripts = {}, shown = true, msgs = {} }
    return setmetatable(f, { __index = function(_, k)
        if k == "SetText" then return function(s, x) s.text = x end end
        if k == "GetText" then return function(s) return s.text end end
        if k == "SetScript" then return function(s, n, fn) s.scripts[n] = fn end end
        if k == "SetShown" then return function(s, x) s.shown = x and true or false end end
        if k == "Show" then return function(s) s.shown = true end end
        if k == "Hide" then return function(s) s.shown = false end end
        if k == "IsShown" then return function(s) return s.shown end end
        if k:find("Height$") or k:find("Width$") then return function() return 100 end end
        if k:find("^Create") then return function() return frame() end end
        return function(s) return s end
    end })
end
function T.test_groups_view_two_hosts_one_code_path()
    local ns, W = setup({ blizz = false })
    _G.CreateFrame = function() return frame() end
    local lists = {}
    ns.UI = { AddTab = function() end, Open = function() end }
    ns.Panels = { NewList = function(_, name, _, _, makeRow, render)
        local l = { rows = {}, name = name }
        l.fill = function() return l end
        l.update = function(n) l.rows = {}; for i = 1, n do local r = makeRow(frame()); render(r, i); l.rows[i] = r end end
        lists[#lists + 1] = l
        return l
    end }
    local Th = ns.Theme
    Th.Row = function() local r = frame(); r.icon, r.name, r.sub, r.val, r.bg = frame(), frame(), frame(), frame(), frame(); r.icon.tex = frame(); return r end
    Th.SetColor = function() end
    _G.GetNumGuildMembers = function() return 0 end
    local GC = assert(loadfile(Mock.addon_dir .. "/GuildChat.lua"))("TorporSim", ns)
    local h = { body = frame(), noRoster = true, active = function() return true end }
    GC.BuildGroups(h)
    assert(h.gbox and h.gList and h.gRun, "the window host got the same widgets as the chat page")
    ns.LFG.Set("on", true)
    GC.RefreshGroups()
    assert(h.gHead.text:find("Looking now", 1, true), "refreshed through the same function: " .. tostring(h.gHead.text))
    GC.GroupsStatus("hello")
    eq(h.gStatus.text, "hello", "status reaches the window host")
    h.active = function() return false end
    h.gHead.text = "stale"; GC.RefreshGroups()
    eq(h.gHead.text, "stale", "a closed host is not redrawn")
end

function T.test_window_refresh_survives_lfgcards_mount_reassigning_ondraw()
    local ns, W = setup()
    local C = ns.LFGCards
    C.onDraw = function() end -- what LFGCards.Mount does (C.onDraw = C.Paint) after the window loaded
    local n = 0
    W.Refresh = function() n = n + 1 end
    C.OnEvent("LFG_LIST_ACTIVE_ENTRY_UPDATE")
    eq(n, 1, "the window still redraws when applicants or the board change")
end

return T
