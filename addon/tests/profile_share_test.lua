-- F215: settings profiles (account-wide, one per character by GUID) + the TSIM-PROF1 share string: typed import against the defaults,
-- acting switches arrive off unless ticked, preview before apply, one-step undo, nothing in combat, window positions never touched.
-- Spec: wow-forever-cleanroom/specs/naowh-profile-share.md (section 9).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local combat
local function setup()
    Mock.reset()
    combat = false
    _G.TorporSimDB, _G.TorporSimCharDB = { ui = { pos = { "CENTER", "CENTER", 10, 20 }, scale = 1 } }, {}
    _G.InCombatLockdown = function() return combat end
    _G.UnitGUID = function() return "Player-1-ME" end
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Import", "Profiles")
    return ns.Profiles, ns.Settings, ns
end
local function count(t) local n = 0; for _ in pairs(t or {}) do n = n + 1 end; return n end
local function json(ns, t) return ns.PackString("TSIM-PROF1", ns.Json.encode(t)) end

function T.test_roundtrip_settings()
    local P, S = setup()
    S.Set("tips", false); S.Set("timerDefault", 45); S.Set("johnFont", "large")
    local s = assert(P.Export({ settings = true }))
    assert(s:find("^TSIM%-PROF1:"), s)
    S.Set("tips", true); S.Set("timerDefault", 30); S.Set("johnFont", "normal")
    local ok, err = P.Import(s, { acting = false })
    assert(ok, err)
    eq(S.Get("tips"), false); eq(S.Get("timerDefault"), 45); eq(S.Get("johnFont"), "large")
    eq(P.Current(), "Default 2", "lands as a new profile beside its namesake, this character switched to it")
end

function T.test_badlist_never_exported_and_arrives_off()
    local P, S, ns = setup()
    assert(S.ACTING.badList, "badList is an acting switch")
    S.Set("badList", true)
    local s = assert(P.Export({ settings = true }))
    local body = ns.JsonDecode(ns.UnpackString(s, { "TSIM-PROF1" }))
    local st = body and body.parts and body.parts.settings or {}
    eq(st.badList, nil, "not in the share string")
end

function T.test_pasted_badlist_on_arrives_off()
    local P, S, ns = setup()
    S.Set("badList", false)
    local ok, err = P.Import(json(ns, { v = 1, name = "X", parts = { settings = { badList = true, tips = false } } }), { acting = false })
    assert(ok, err)
    eq(S.Get("badList"), false)
end

function T.test_oversize_refused_unparsed()
    local P, _, ns = setup()
    local called = false
    local un = ns.UnpackString
    ns.UnpackString = function(...) called = true; return un(...) end
    local ok, err = P.Preview("TSIM-PROF1:" .. string.rep("A", 300 * 1024))
    eq(ok, nil); assert(err:find("too big"), err); eq(called, false, "decoder never called")
end

function T.test_newer_version_refused()
    local P, _, ns = setup()
    local ok, err = P.Preview(json(ns, { v = 2, name = "X", parts = {} }))
    eq(ok, nil); assert(err:find("[Uu]pdate TorporSim"), err)
end

function T.test_wrong_type_dropped_and_unknown_dropped()
    local P, S, ns = setup()
    local ok = P.Import(json(ns, { v = 1, name = "X", parts = { settings = { tips = 5, toasts = false, nosuch = true }, nosuchpart = { a = 1 } } }), {})
    assert(ok)
    eq(S.Get("tips"), true, "a number where a boolean belongs: default kept")
    eq(S.Get("toasts"), false)
    eq(_G.TorporSimDB.settings.nosuch, nil, "unknown key dropped")
end

function T.test_text_cleaned()
    local P, _, ns = setup()
    local pv = assert(P.Preview(json(ns, { v = 1, name = "|cffff0000Evil|r|Hitem:1|h[x]|h\nname" .. string.rep("x", 200), parts = { settings = {} } })))
    assert(not pv.name:find("[|%c]"), pv.name)
    assert(#pv.name <= 64, #pv.name)
end

function T.test_acting_switch_defused()
    local P, S, ns = setup()
    local s = json(ns, { v = 1, name = "Greedy", parts = { settings = { rollAutoGreed = true, tips = false } } })
    local pv = assert(P.Preview(s))
    eq(pv.acting[1], "rollAutoGreed", "listed apart")
    assert(P.Import(s, { acting = false }))
    eq(S.Get("rollAutoGreed"), false, "arrives off"); eq(S.Get("tips"), false)
end

function T.test_acting_switch_kept_when_ticked()
    local P, S, ns = setup()
    assert(P.Import(json(ns, { v = 1, name = "Greedy", parts = { settings = { rollAutoGreed = true } } }), { acting = true }))
    eq(S.Get("rollAutoGreed"), true)
end

function T.test_backup_and_undo()
    local P, S, ns = setup()
    S.Set("tips", false)
    local before = ns.Json.encode(_G.TorporSimDB.settings)
    assert(P.Import(json(ns, { v = 1, name = "Other", parts = { settings = { tips = true, toasts = false } } }), {}))
    eq(S.Get("toasts"), false)
    assert(P.Undo())
    eq(ns.Json.encode(_G.TorporSimDB.settings), before, "settings restored byte-equal")
    eq(P.Current(), "Default"); eq(_G.TorporSimDB.profiles.Other, nil, "the imported profile is gone")
    eq(P.Undo(), nil, "one step only")
end

function T.test_combat_refused()
    local P, S, ns = setup()
    combat = true
    local ok, err = P.Import(json(ns, { v = 1, name = "X", parts = { settings = { tips = false } } }), {})
    eq(ok, nil); assert(err:find("combat"), err)
    eq(S.Get("tips"), true); eq(_G.TorporSimDB.profiles, nil, "nothing written")
    eq((P.Export({ settings = true })), nil, "export refused too")
    eq((P.Switch("Default")), nil)
end

function T.test_positions_untouched_by_import()
    local P, _, ns = setup()
    assert(P.Import(json(ns, { v = 1, name = "X", parts = { look = { scale = 1.3, pos = { "TOP", "TOP", 0, 0 } } } }), {}))
    eq(_G.TorporSimDB.ui.pos[3], 10, "window position never imported")
    eq(_G.TorporSimDB.ui.scale, 1.3, "the look part carries the scale")
end

function T.test_nan_and_deep_refused()
    local P, _, ns = setup()
    local deep = "1"
    for _ = 1, 14 do deep = "[" .. deep .. "]" end
    local ok, err = P.Preview(ns.PackString("TSIM-PROF1", '{"v":1,"name":"x","parts":{"settings":{"a":' .. deep .. '}}}'))
    eq(ok, nil, "depth 15 refused"); assert(err)
    ok = P.Preview(ns.PackString("TSIM-PROF1", '{"v":1,"name":"x","parts":{"settings":{"timerDefault":1e999}}}'))
    eq(ok, nil, "infinity refused")
end

function T.test_profiles_per_character_and_delete_default()
    local P, S = setup()
    eq(P.Current(), "Default")
    assert(P.New("Raider")); eq(P.Current(), "Raider", "New switches to it (a copy of the current)")
    S.Set("tips", false)
    assert(P.Switch("Default")); eq(S.Get("tips"), true, "Default kept its own settings")
    assert(P.Switch("Raider")); eq(S.Get("tips"), false)
    _G.UnitGUID = function() return "Player-1-ALT" end
    P.OnLogin(); eq(P.Current(), "Default", "an alt first seen points at the account default")
    eq(S.Get("tips"), true, "and gets its settings")
    assert(P.Delete("Default"))
    eq(_G.TorporSimDB.profileDefault, "Raider", "deleting the default promotes another")
    eq(P.Current(), "Raider")
    eq((P.Delete("Raider")), nil, "the last profile stays")
end

return T
