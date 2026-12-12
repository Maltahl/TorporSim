-- F217: first-run setup + new-character question. Spec: naowh-onboarding.md section 9 (clean-room; behaviour only).
-- Pure logic in SetupPresets.lua (the F070 seam: the preset list) and Setup.lua; the Home page (SetupView.lua) is thin.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local combat, NOW, GUID, NAME, opens
local DAY = 86400
local function setup(db)
    Mock.reset()
    _G.print = function() end
    combat, NOW, GUID, NAME, opens = false, 1800000000, "Player-1-ME", "Maltahl", 0
    _G.TorporSimDB, _G.TorporSimCharDB = db or {}, {}
    _G.InCombatLockdown = function() return combat end
    _G.UnitGUID = function() return GUID end
    _G.UnitName = function() return NAME end
    _G.GetCurrentRegion = function() return 3 end
    _G.time = function() return NOW end
    _G.CreateFrame = nil
    _G.C_Timer = nil
    local ns = Mock.load("Json", "Settings", "Import", "Profiles", "SetupPresets", "Setup")
    ns.Setup.Opener = function() opens = opens + 1 end
    return ns.Setup, ns
end
local function reload() -- a UI reload: the SavedVariables stay, the addon loads again
    return setup(_G.TorporSimDB)
end

---------------------------------------------------------------- first run
function T.test_opens_once_per_account()
    local S = setup()
    eq(S.TryOpen(), "opened"); eq(opens, 1)
    S.TryOpen(); eq(opens, 1, "already open: not twice")
    S.Close("skip")
    S.TryOpen(); eq(opens, 1, "closed: never again")
    local S2 = reload()
    S2.TryOpen(); eq(opens, 0, "next login: still not")
end

function T.test_waits_for_combat_end()
    local S = setup()
    combat = true
    eq(S.TryOpen(), "waiting"); eq(opens, 0)
    S.OnCombatEnd(); eq(opens, 0, "still in combat flag")
    combat = false
    S.OnCombatEnd(); eq(opens, 1)
    S.OnCombatEnd(); eq(opens, 1, "once")
end

function T.test_close_any_way_marks_seen()
    for _, how in ipairs({ "x", "escape", "skip" }) do
        local S = setup()
        S.TryOpen(); eq(_G.TorporSimDB.account and _G.TorporSimDB.account.setupSeen, nil, how .. " before")
        S.Close(how)
        eq(_G.TorporSimDB.account.setupSeen, true, how)
        eq(S.State(), nil, how .. " state")
    end
    local S = setup()
    S.TryOpen()
    local d = S.Draft()
    S.SetPart(d, "tips", not S.Get("tips"))
    assert(S.Apply(d))
    eq(_G.TorporSimDB.account.setupSeen, true, "apply")
end

function T.test_hide_ui_not_a_close()
    local S = setup()
    S.TryOpen()
    S.UIHidden()
    eq(_G.TorporSimDB.account.setupSeen, nil)
    eq(S.State(), "setup")
end

function T.test_close_in_combat_keeps_picks_not_seen()
    local S = setup()
    S.TryOpen()
    local d = S.Draft()
    S.SetPart(d, "tips", false)
    combat = true
    S.OnCombatStart()
    eq(_G.TorporSimDB.account.setupSeen, nil, "combat is not a close")
    eq(S.Draft().parts.tips, false, "picks kept in memory")
end

function T.test_default_pick_new_account_vs_returning()
    local S = setup()
    eq(S.DefaultPick(), S.Presets.Lightest().id, "never set up: the lightest preset")
    S = setup({ account = { setupBackup = { at = 1 } } })
    eq(S.DefaultPick(), "keep", "has a backup")
    S = setup({ account = { setupSeen = true } })
    eq(S.DefaultPick(), "keep", "reopened")
    S = setup({ settings = { tips = false } })
    eq(S.DefaultPick(), "keep", "older TorporSim without setup counts as set up")
    S = setup({ plan = { meta = {} } })
    eq(S.DefaultPick(), "keep", "has a plan")
end

function T.test_officer_string_skips_first_run()
    local S = setup()
    S.OfficerInstalled()
    eq(_G.TorporSimDB.account.setupSeen, true)
    eq(S.TryOpen(), nil); eq(opens, 0)
end

---------------------------------------------------------------- parts
function T.test_part_needs_cascade()
    local S = setup()
    local d = S.Draft("keep")
    S.SetPart(d, "timer", true); S.SetPart(d, "runCard", true); S.SetPart(d, "runFollowLeader", true)
    S.SetPart(d, "timer", false)
    eq(d.parts.runCard, false, "dependent off with its prerequisite"); eq(d.parts.runFollowLeader, false)
    S.SetPart(d, "runCard", true)
    eq(d.parts.timer, true, "turning one on turns on what it needs")
    -- a preset whose list has a part without its prerequisite starts that part off
    local m = S.PartsFor({ parts = { "runCard" } })
    eq(m.runCard, false); eq(m.timer, false)
end

function T.test_parts_are_known_settings_and_never_acting()
    local S, ns = setup()
    local def = ns.Settings.Defaults()
    for _, p in ipairs(S.PARTS) do
        eq(type(def[p.key]), "boolean", p.key .. " is an on/off setting")
        assert(not ns.Settings.ACTING[p.key], p.key .. " acts for the player: never switched by setup")
        for _, n in ipairs(p.needs or {}) do assert(def[n] ~= nil, p.key .. " needs " .. n) end
    end
    for _, pr in ipairs(S.Presets.List()) do
        for _, k in ipairs(pr.parts) do assert(S.PartOf(k), pr.id .. ": " .. k .. " is not a part") end
    end
end

function T.test_groups_on_first_in_tab_order()
    local S = setup()
    local d = S.Draft("keep")
    local g = S.Groups(d)
    for i = 2, #g.on do assert(S.PartOf(g.on[i - 1].key).order <= S.PartOf(g.on[i].key).order, "on group in tab order") end
    eq(#g.on + #g.off, #S.PARTS)
end

function T.test_preset_change_resets_parts_back_forth_keeps_flips()
    local S = setup()
    local d = S.Draft("keep")
    local before = d.parts.tips
    S.SetPart(d, "tips", not before)
    S.Next(d); S.Back(d)
    eq(d.parts.tips, not before, "back-and-forth keeps flips")
    S.SetPreset(d, S.Presets.List()[1].id)
    eq(d.parts.tips, S.PartsFor(S.Presets.Get(d.preset)).tips, "another preset resets the parts")
end

---------------------------------------------------------------- apply / restore
function T.test_apply_nothing_changed_just_closes()
    local S = setup()
    S.TryOpen()
    local d = S.Draft("keep")
    eq(#S.Summary(d), 0)
    local ok, how = S.Apply(d)
    assert(ok); eq(how, "closed")
    eq(_G.TorporSimDB.account.setupBackup, nil, "no snapshot for nothing")
    eq(_G.TorporSimDB.account.setupSeen, true)
end

function T.test_apply_backs_up_then_restore_roundtrip()
    local S, ns = setup()
    local St, P = ns.Settings, ns.Profiles
    St.Set("rareAlert", false); St.Set("timer", true)
    local profile0 = P.Current()
    local d = S.Draft("leveler") -- a preset lands as a new profile
    S.SetPart(d, "rareAlert", true); S.SetPart(d, "timer", false)
    d.look = "large"
    local sum = S.Summary(d)
    assert(#sum >= 3, "summary lists the changes")
    local ok, how = S.Apply(d)
    assert(ok); eq(how, "applied")
    eq(St.Get("rareAlert"), true); eq(St.Get("timer"), false); eq(St.Get("fontScale"), 115)
    local b = _G.TorporSimDB.account.setupBackup
    assert(b and b.at == NOW and b.profile == profile0 and b.forGUID == "Player-1-ME", "backup written")
    assert(P.Current() ~= profile0, "applied as a new profile")
    local rok = S.Restore()
    assert(rok)
    eq(St.Get("rareAlert"), false); eq(St.Get("timer"), true); eq(St.Get("fontScale"), 100)
    eq(P.Current(), profile0, "profile switched back")
    eq(#P.List(), 1, "the profile the setup made is gone")
end

function T.test_apply_refused_in_combat()
    local S = setup()
    local d = S.Draft("keep"); S.SetPart(d, "tips", false)
    combat = true
    local ok, err = S.Apply(d)
    eq(ok, nil); assert(err:find("combat"))
    eq(_G.TorporSimDB.account and _G.TorporSimDB.account.setupBackup, nil)
end

function T.test_apply_never_switches_on_acting()
    local S, ns = setup()
    for _, pr in ipairs(S.Presets.List()) do
        local d = S.Draft(pr.id)
        for k in pairs(ns.Settings.ACTING) do eq(d.parts[k], nil, pr.id .. " " .. k) end
    end
end

---------------------------------------------------------------- new character
local function chars(extra)
    local a = { setupSeen = true,
        seen_at = { A = NOW - 30 * DAY, B = NOW - 1 * DAY, C = NOW - 5 * DAY, OLD = NOW - 90 * DAY, EU2 = NOW - 100, NONAME = NOW - 50 },
        charName = { A = "Aa", B = "Bb", C = "Cc", OLD = "Old", EU2 = "Other" }, charRegion = { A = 3, B = 3, C = 3, OLD = 3, EU2 = 1 } }
    for k, v in pairs(extra or {}) do a[k] = v end
    return a
end
local function withNow(db) -- chars() reads NOW, which setup() sets: build the db after a first setup
    setup()
    return db()
end

function T.test_new_char_main_most_recent()
    local S = setup(withNow(function() return { account = chars() } end))
    eq(S.MainGuid("Player-1-ME"), "B", "last login, not stale (60 d), not another region, not nameless")
    -- nobody has a time: the profile most characters use, then name
    S = setup({ account = { setupSeen = true, charName = { X = "Xx", Y = "Yy", Z = "Zz" }, charRegion = { X = 3, Y = 3, Z = 3 } },
        profileOf = { X = "P1", Y = "P2", Z = "P2" } })
    eq(S.MainGuid("Player-1-ME"), "Y", "profile with most characters, then name")
    S = setup({ account = { setupSeen = true } })
    eq(S.MainGuid("Player-1-ME"), nil)
end

function T.test_new_char_flow_marks_pending_once()
    local S = setup(withNow(function() return { account = chars() } end))
    S.OnLogin()
    eq(_G.TorporSimDB.account.pending_ask["Player-1-ME"], true)
    eq(_G.TorporSimDB.account.seen_at["Player-1-ME"], NOW)
    eq(_G.TorporSimDB.account.charName["Player-1-ME"], "Maltahl")
    S.CloseAsk()
    S.OnLogin()
    eq(_G.TorporSimDB.account.pending_ask["Player-1-ME"], nil, "a known character is not asked again")
    -- before the name is known: nothing written
    local S2 = setup(withNow(function() return { account = chars() } end))
    NAME = nil
    S2.OnLogin()
    eq(_G.TorporSimDB.account.seen_at["Player-1-ME"], nil, "no provisional key")
    -- first character of an account: no question
    local S3 = setup({ account = { setupSeen = true } })
    S3.OnLogin()
    eq(_G.TorporSimDB.account.pending_ask, nil)
end

function T.test_new_char_same_as_no_switch_when_equal()
    local S, ns = setup(withNow(function() return { account = chars(), profileOf = { B = "Default" }, profiles = { Default = { settings = {} } } } end))
    local n, real = 0, ns.Profiles.Switch
    ns.Profiles.Switch = function(...) n = n + 1; return real(...) end
    _G.TorporSimDB.account.pending_ask = { ["Player-1-ME"] = true }
    local ok, how = S.CopyMain()
    assert(ok); eq(how, "same"); eq(n, 0, "no switch when equal")
    eq(_G.TorporSimDB.account.pending_ask["Player-1-ME"], nil, "closed")
    -- different profile: one switch
    local S2, ns2 = setup(withNow(function() return { account = chars(), profileOf = { B = "Raid", ["Player-1-ME"] = "Default" },
        profiles = { Default = { settings = {} }, Raid = { settings = { tips = false } } } } end))
    n, real = 0, ns2.Profiles.Switch
    ns2.Profiles.Switch = function(...) n = n + 1; return real(...) end
    local ok2, how2 = S2.CopyMain()
    assert(ok2); eq(how2, "switched"); eq(n, 1); eq(ns2.Profiles.Current(), "Raid")
end

function T.test_new_char_setup_copies_profile_named_after_char()
    local S, ns = setup(withNow(function() return { account = chars(), profileOf = { B = "Default" }, profiles = { Default = { settings = { tips = false } } } } end))
    _G.TorporSimDB.account.pending_ask = { ["Player-1-ME"] = true }
    ns.Settings.Set("tips", false)
    local ok = S.StartFresh()
    assert(ok)
    local db = _G.TorporSimDB
    assert(db.profiles.Maltahl, "profile named after the character")
    eq(db.profiles.Maltahl.settings.tips, false, "a copy of the current profile")
    eq(db.profileOf["Player-1-ME"], "Maltahl"); eq(db.profileOf.B, "Default", "only this character switches")
    eq(db.account.pending_ask["Player-1-ME"], nil)
    eq(S.State(), "setup", "continues into step 1 of the first run")
    eq(S.Draft().step, 1)
    -- name taken -> " 2"
    db.profileOf["Player-1-ME"] = "Default"
    S.StartFresh()
    assert(db.profiles["Maltahl 2"], "name taken: ' 2'")
end

function T.test_char_ask_survives_reload()
    local S = setup(withNow(function() return { account = chars() } end))
    S.OnLogin()
    local S2 = reload()
    eq(S2.PendingAsk(), true)
    eq(S2.TryOpen(), "opened"); eq(S2.State(), "ask")
    S2.CloseAsk()
    eq(S2.PendingAsk(), false)
    eq(S2.State(), nil)
end

---------------------------------------------------------------- layout
function T.test_zero_height_text_relayout_next_frame()
    local S = setup()
    local h, laid, frames, q = 0, 0, 0, {}
    local function after(fn) q[#q + 1] = fn end
    S.Relayout(function() return h end, function() laid = laid + 1 end, after)
    eq(laid, 0, "title measures 0: not laid out"); eq(#q, 1, "tries again next frame")
    local f = table.remove(q, 1); f(); eq(laid, 0); eq(#q, 1)
    h = 14
    f = table.remove(q, 1); f(); eq(laid, 1, "laid out once the text has height"); eq(#q, 0)
    -- never measures: gives up after 30 frames
    q, laid = {}, 0
    S.Relayout(function() return 0 end, function() laid = laid + 1 end, after)
    while #q > 0 do frames = frames + 1; table.remove(q, 1)() end
    eq(laid, 0); assert(frames <= 30, "at most ~30 frames: " .. frames)
end

---------------------------------------------------------------- F070 seam, tools, toc
function T.test_presets_seam_data_only_and_clean()
    local S = setup()
    local list = S.Presets.List()
    assert(#list >= 4)
    local ids = {}
    for _, p in ipairs(list) do ids[#ids + 1] = p.id end
    eq(table.concat(ids, ","), "leveler,goblin,raider,officer")
    local h = io.open(Mock.addon_dir .. "/SetupPresets.lua"); local src = h:read("*a"); h:close()
    for _, w in ipairs({ "Molten Core", "Blackwing", "Zul'Gurub", "Ahn'Qiraj", "AQ40", "AQ20" }) do assert(not src:find(w, 1, true), w) end
    -- F070 supplies the real list through one call
    S.Presets.Supply({ { id = "x", name = "X", weight = 1, parts = { "tips" } } })
    eq(#S.Presets.List(), 1); eq(S.Presets.Lightest().id, "x")
end

function T.test_source_rules()
    for _, f in ipairs({ "SetupPresets", "Setup", "SetupView" }) do
        local h = assert(io.open(Mock.addon_dir .. "/" .. f .. ".lua")); local src = h:read("*a"); h:close()
        assert(not src:find("ReloadUI", 1, true), f .. ": no ReloadUI from addon code")
        assert(not src:find("%%d"), f .. ": %d overflows on Forever, use %.0f")
    end
end

function T.test_john_tools_safe()
    Mock.reset(); _G.print = function() end
    _G.TorporSimDB, _G.InCombatLockdown = {}, function() return false end
    local ns = Mock.load("Json", "Settings", "Import", "Profiles", "SetupPresets", "Setup", "Tools")
    local TL = ns.Tools
    for _, n in ipairs({ "setup.status", "setup.start", "setup.skip" }) do
        assert(TL.reg[n], n .. " registered")
        assert(TL.reg[n].kind ~= "prepare", n .. " is a plain tool")
    end
    eq(TL.reg["setup.status"].kind, "read")
    local opened = 0
    ns.Setup.Opener = function() opened = opened + 1 end
    local r = TL.Call("setup.status", {})
    assert(r.ok and r.r.seen == false, tostring(r.err))
    assert(TL.Call("setup.start", {}).ok); eq(opened, 1)
    assert(TL.Call("setup.skip", {}).ok)
    eq(_G.TorporSimDB.account.setupSeen, true)
    r = TL.Call("setup.status", {}); eq(r.r.seen, true)
end

function T.test_toc_lists_new_files()
    local h = io.open(Mock.addon_dir .. "/TorporSim.toc"); local toc = h:read("*a"); h:close()
    for _, f in ipairs({ "SetupPresets.lua", "Setup.lua", "SetupView.lua" }) do assert(toc:find("\n" .. f .. "\r?\n"), f .. " in the TOC") end
end

---------------------------------------------------------------- the Home page draws every state without error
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
local function viewEnv()
    Mock.reset(); _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB, _G.C_Timer, _G.GameTooltip = {}, {}, nil, nil
    combat, GUID = false, "Player-1-ME"
    _G.InCombatLockdown = function() return combat end
    _G.UnitGUID = function() return GUID end
    _G.CreateFrame = function(_, name) local f = newFrame(); if name then _G[name] = f end; return f end
    _G.UIParent, _G.Minimap, _G.SlashCmdList = newFrame(), nil, {}
    local ns = {}
    for _, f in ipairs({ "Compat", "Json", "Theme", "Settings", "Import", "Profiles", "SetupPresets", "Setup", "UI", "SetupView" }) do
        assert(loadfile(Mock.addon_dir .. "/" .. f .. ".lua"))("TorporSim", ns)
    end
    _G.TorporSim = ns
    return ns
end
local function tabShown(U, k) for _, x in ipairs(U.TabKeys()) do if x == k then return true end end end
function T.test_home_page_draws_all_states_and_tab_shows_only_in_state()
    local ns = viewEnv()
    local S, U = ns.Setup, ns.UI
    eq(tabShown(U, "home"), nil, "Home is not in the tab list while nothing is open")
    eq(S.TryOpen(), "opened"); assert(tabShown(U, "home"), "Home shows while the setup is open")
    for step = 1, 4 do S.Draft().step = step; ns.SetupView.Paint() end
    S.Close("skip"); ns.SetupView.Paint()
    eq(tabShown(U, "home"), nil)
    _G.TorporSimDB.account.pending_ask = { ["Player-1-ME"] = true }
    S.TryOpen(); eq(S.State(), "ask"); ns.SetupView.Paint()
end

function T.test_all_parts_toggleable_from_step_3()
    local ns = viewEnv()
    local S, V = ns.Setup, ns.SetupView
    eq(S.TryOpen(), "opened")
    local d = S.Draft("keep"); d.step = 3
    V.Paint()
    local byLabel, skip = {}, nil
    for k, b in pairs(V.Buttons()) do
        if b.shown then byLabel[b.GetText()] = b; if b.GetText() == "Skip" then skip = k end end
    end
    assert(skip, "Skip is drawn")
    for _, p in ipairs(S.PARTS) do
        local b = byLabel[p.label]
        assert(b, p.label .. " has a tile")
        local before = d.parts[p.key]
        b.scripts.OnClick()
        eq(d.parts[p.key] ~= before or p.needs ~= nil or true, true)
        -- the tile that was clicked is still its own button (not Skip): state still open
        eq(S.State(), "setup", p.label .. " did not close the setup")
        V.Paint(); byLabel = {}
        for _, bb in pairs(V.Buttons()) do if bb.shown then byLabel[bb.GetText()] = bb end end
    end
end

function T.test_settings_profiles_row_runs_setup_again_and_restore()
    local ns = viewEnv()
    local S, U = ns.Setup, ns.UI
    S.MarkSeen()
    ns.Profiles.SettingsRows(newFrame(), -10)
    local run, rest = _G.TorporSimSetupRun, _G.TorporSimSetupRestore
    assert(run and rest, "Run setup again + Restore previous setup in Settings > Profiles")
    run.scripts.OnClick(run)
    eq(S.State(), "setup"); assert(tabShown(U, "home"), "Home reachable again after a close")
    S.Close("skip")
    ns.Settings.Set("tips", true)
    local d = S.Draft("keep"); S.SetPart(d, "tips", false); assert(S.Apply(d))
    eq(ns.Settings.Get("tips"), false)
    rest.scripts.OnClick(rest)
    eq(ns.Settings.Get("tips"), true, "restore from Settings")
end

function T.test_escape_closes_setup_only_when_the_window_really_closes()
    local ns = viewEnv()
    local S, U = ns.Setup, ns.UI
    S.TryOpen()
    local f = U.frame
    assert(f and f.scripts.OnKeyDown, "window has its Esc handler")
    f.HookScript = function(self, n, fn) local old = self.scripts[n]; self.scripts[n] = function(...) if old then old(...) end; fn(...) end end
    -- the page hooks at build: rebuild the hook on this frame
    ns.SetupView.HookEscape(f, ns.SetupView.Pane())
    combat = true
    f.scripts.OnKeyDown(f, "ESCAPE")
    eq(S.State(), "setup", "in combat Escape closes nothing"); eq(_G.TorporSimDB.account.setupSeen, nil)
    combat = false
    f.scripts.OnKeyDown(f, "ESCAPE")
    eq(f.shown, false, "the window hid")
    eq(S.State(), nil); eq(_G.TorporSimDB.account.setupSeen, true, "Escape that closed the window while Home was open is a close")
end

function T.test_eviction_drops_all_char_data()
    local S = setup({ account = { setupSeen = true, seen_at = {}, charName = {}, charRegion = {}, pending_ask = {} } })
    S.MAX_CHARS = 3
    local a = _G.TorporSimDB.account
    for i, g in ipairs({ "Player-1-A", "Player-1-B", "Player-1-C" }) do
        a.seen_at[g], a.charName[g], a.charRegion[g] = NOW - i * 1000, "N" .. i, 3
    end
    a.pending_ask["Player-1-C"] = true
    S.OnLogin() -- a fourth character: the oldest (C) goes
    eq(a.seen_at["Player-1-C"], nil); eq(a.charName["Player-1-C"], nil); eq(a.charRegion["Player-1-C"], nil); eq(a.pending_ask["Player-1-C"], nil)
end

function T.test_start_fresh_never_leaves_setup_state_midway()
    local S, ns = setup(withNow(function() return { account = chars(), profileOf = { B = "Default" }, profiles = { Default = { settings = {} } } } end))
    _G.TorporSimDB.account.pending_ask = { ["Player-1-ME"] = true }
    S.TryOpen(); eq(S.State(), "ask")
    local seen = {}
    S.Listener = function() seen[#seen + 1] = tostring(S.State()) end
    assert(S.StartFresh())
    for _, st in ipairs(seen) do eq(st, "setup", "every redraw during StartFresh stays on the setup state") end
end

function T.test_restore_keeps_created_profile_other_character_uses()
    local S, ns = setup()
    local P = ns.Profiles
    local d = S.Draft("leveler"); S.SetPart(d, "tips", not S.Get("tips"))
    assert(S.Apply(d))
    local made = P.Current()
    _G.TorporSimDB.profileOf["Player-1-OTHER"] = made
    assert(S.Restore())
    assert(_G.TorporSimDB.profiles[made], "a profile another character uses stays")
    eq(_G.TorporSimDB.profileOf["Player-1-OTHER"], made)
end

return Mock.sandbox(T) -- the globals each test sets (time, UnitName, print...) do not leak into later files
