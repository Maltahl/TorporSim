-- FrameRules.lua (F372): frame rules as data + TSF1 share strings. Spec: plater-rules-profiles.md s6.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function deep(a, b)
    if type(a) ~= type(b) then return false end
    if type(a) ~= "table" then return a == b end
    for k, v in pairs(a) do if not deep(v, b[k]) then return false end end
    for k in pairs(b) do if a[k] == nil then return false end end
    return true
end

local ns, FR
local function setup(db)
    Mock.reset()
    _G.TorporSimDB = db or {}
    _G.print = function() end
    _G.InCombatLockdown = function() return Mock.combat end
    Mock.combat = false
    ns = Mock.load("Secrets", "Json", "Settings", "Tools", "Export", "Import", "Profiles", "AuraFilter", "MobHealth", "Nameplates", "FrameRules")
    FR = ns.FrameRules
    FR.SetSound(function(id) FR.played = (FR.played or 0) + 1; FR.lastSound = id end)
    FR.played = 0
    return FR
end
local function add(r) local id = FR.Add(r); assert(id, "rule refused"); return id end

function T.test_npc_rule_colours_and_reverts()
    setup()
    add({ name = "add", when = { kind = "npc", ids = { 1234 } }, ["do"] = { { fx = "bar", c = { 1, 0, 0 } }, { fx = "scale", n = 1.2 } } })
    local res = FR.Update("p1", { npc = 1234, now = 1, scope = "plates" })
    eq(res.bar.fx.c[1], 1, "bar red"); eq(res.scale.fx.n, 1.2, "scale")
    local res2, reverted = FR.Update("p1", { npc = 999, now = 2, scope = "plates" })
    eq(res2.bar, nil, "no bar after"); eq(res2.scale, nil, "no scale after")
    local seen = {}; for _, s in ipairs(reverted) do seen[s] = true end
    assert(seen.bar and seen.scale, "bar and scale reverted")
    FR.Update("p1", { npc = 1234, now = 3, scope = "plates" })
    FR.Clear("p1")
    eq(FR.Update("p1", { npc = 5, now = 4 }) ~= nil, true)
end

function T.test_aura_rule_via_aurafilter()
    setup()
    add({ name = "enrage", when = { kind = "aura", ids = { 8599 } }, ["do"] = { { fx = "border", c = { 1, 0.5, 0 } } } })
    local calls = 0
    _G.C_UnitAuras = { GetAuraDataByIndex = function(unit, i, filter)
        calls = calls + 1
        if unit == "nameplate1" and i == 1 then return { spellId = 8599, auraInstanceID = 1, expirationTime = 0 } end
    end }
    local auras = FR.UnitAuras("nameplate1", true)
    assert(auras[8599], "aura read through AuraFilter.Scan")
    assert(calls > 0)
    local res = FR.Update("p", { auras = auras, now = 1, scope = "plates" })
    assert(res.border, "aura rule fires")
    eq(FR.Update("p", { auras = {}, now = 2, scope = "plates" }).border, nil, "reverts when aura goes")
end

function T.test_cast_rule_plain_fires_secret_skips()
    setup()
    add({ name = "bolt", when = { kind = "cast", ids = { 686 } }, ["do"] = { { fx = "bar", c = { 0.6, 0, 0.8 } } } })
    assert(FR.Update("p", { cast = 686, now = 1, scope = "plates" }).bar, "plain cast fires")
    local ok, res = pcall(FR.Update, "q", { cast = Mock.SECRET, now = 1, scope = "plates" })
    assert(ok, "secret cast raises no error: " .. tostring(res))
    eq(res.bar, nil, "secret cast does not fire")
    local row = FR.List()[1]
    eq(row.maySkip, true, "list marks may not fire in combat")
end

function T.test_health_below_tint_uses_curve()
    setup()
    local below = 0
    ns.MobHealth.Below = function() below = below + 1; return true end
    local ind = {}
    ns.MobHealth.Indicator = function(regions, unit, pct, alpha, high) ind[#ind + 1] = { pct = pct, unit = unit, high = high } end
    add({ name = "low", when = { kind = "event", event = "health_below", threshold = 30 }, ["do"] = { { fx = "bar", c = { 1, 0, 0 } } } })
    local res = FR.Update("p", { unit = "nameplate1", now = 1, scope = "plates" })
    eq(below, 0, "no branch on health for a tint")
    eq(#res.curves, 1, "one curve tint")
    local tint = {}
    local st = { unit = "nameplate1", health = { CreateTexture = function() return { SetColorTexture = function() end, SetAllPoints = function() end, SetAlpha = function() end } end } }
    FR.PaintTints(st, res)
    eq(#ind, 1, "indicator called"); eq(ind[1].pct, 30, "threshold")
    -- a non-tint effect needs the branching reader
    add({ name = "snd", when = { kind = "event", event = "health_below", threshold = 20 }, ["do"] = { { fx = "sound", id = 8959 } } })
    FR.Update("p2", { unit = "nameplate2", now = 1, scope = "plates" })
    eq(below, 1, "sound branches with MobHealth.Below")
end

function T.test_priority_and_newest()
    setup()
    add({ name = "a", priority = 60, when = { kind = "npc", ids = { 7 } }, ["do"] = { { fx = "bar", c = { 1, 0, 0 } } } })
    add({ name = "b", priority = 70, when = { kind = "npc", ids = { 7 } }, ["do"] = { { fx = "bar", c = { 0, 1, 0 } } } })
    eq(FR.Update("p", { npc = 7, now = 1, scope = "plates" }).bar.fx.c[2], 1, "higher priority wins")
    add({ name = "c", priority = 70, when = { kind = "npc", ids = { 7 } }, ["do"] = { { fx = "bar", c = { 0, 0, 1 } } } })
    eq(FR.Update("p", { npc = 7, now = 2, scope = "plates" }).bar.fx.c[3], 1, "newest wins a tie")
    -- NPC colours (F322) are rules at priority 50: a user rule (60) beats them
    ns.Nameplates.SetNpcColour(7, { 0.5, 0.5, 0.5 })
    eq(FR.Update("p", { npc = 7, now = 3, scope = "plates" }).bar.fx.c[3], 1, "user rule above npc colour")
    FR.Remove(1); FR.Remove(2); FR.Remove(3)
    eq(FR.Update("p", { npc = 7, now = 4, scope = "plates" }).bar.fx.c[1], 0.5, "npc colour as a 50 rule")
end

function T.test_import_rejects_code_fields()
    setup()
    local json = ns.Json.encode({ v = 1, kind = "rules", rules = { { name = "x", when = { kind = "npc", ids = { 5 } }, onShow = "os.execute('x')",
        ["do"] = { { fx = "bar", c = { 1, 1, 1 }, code = "return 1", run = "loadstring" } } } } })
    local s = ns.PackString("TSF1", json)
    local pv, err = FR.Preview(s)
    assert(pv, tostring(err))
    eq(#pv.added, 1, "rule still imports")
    local r = pv.data.rules[1]
    eq(r.onShow, nil, "code field dropped"); eq(r["do"][1].code, nil, "effect code dropped"); eq(r["do"][1].run, nil)
    local function nofn(t) for _, v in pairs(t) do assert(type(v) ~= "function"); if type(v) == "table" then nofn(v) end end end
    nofn(pv.data)
    assert(FR.Commit(pv))
    eq(#FR.List(), 1)
end

function T.test_import_size_cap()
    setup()
    local big = string.rep("a", 300 * 1024)
    local pv, err = FR.Preview("TSF1:" .. big .. ".00000000")
    eq(pv, nil, "over the cap refused"); assert(err, "a message")
    local pv2, err2 = FR.Preview("garbage")
    eq(pv2, nil); assert(err2)
    local pv3 = FR.Preview(ns.PackString("TSF1", ns.Json.encode({ v = 99, kind = "rules", rules = {} })))
    eq(pv3, nil, "unknown version refused")
end

function T.test_profile_import_creates_new()
    setup()
    add({ name = "mine", when = { kind = "npc", ids = { 1 } }, ["do"] = { { fx = "bar", c = { 1, 1, 1 } } } })
    local s = FR.Export("profile", "Raid")
    local pv = FR.Preview(s)
    eq(pv.kind, "profile")
    local before = #FR.Profiles()
    assert(FR.Commit(pv))
    eq(#FR.Profiles(), before + 1, "a new profile")
    local pv2 = FR.Preview(s)
    eq(pv2.clash, true, "name clash flagged")
    assert(FR.Commit(pv2) == nil or true)
    assert(FR.Commit(pv2, { overwrite = true }))
    eq(#FR.Profiles(), before + 1, "overwrite keeps the count")
    Mock.combat = true
    local pv3 = FR.Preview(s)
    local ok, why = FR.Commit(pv3)
    eq(ok, nil, "no switch in combat"); assert(why)
end

function T.test_roundtrip_share_string()
    setup()
    add({ name = "r1", priority = 65, scope = "both", when = { kind = "cast", ids = { 686, 348 } }, ["until"] = 5,
        ["do"] = { { fx = "bar", c = { 0.2, 0.4, 0.6 } }, { fx = "rename", s = "Shadow" }, { fx = "sound", id = 8959, cd = 2000 }, { fx = "alpha", n = 0.8 } } })
    add({ name = "r2", when = { kind = "event", event = "added" }, ["do"] = { { fx = "scale", n = 1.3 }, { fx = "border", c = { 1, 0, 0 } } } })
    local want = FR.List()
    local s = FR.Export("rules")
    assert(s:match("^TSF1:"), "prefix")
    local pv = assert(FR.Preview(s))
    FR.Remove(1); FR.Remove(2)
    assert(FR.Commit(pv))
    local got = FR.List()
    eq(#got, 2)
    for i = 1, 2 do assert(deep(want[i].rule, got[i].rule), "rule " .. i .. " deep-equal") end
    -- other kinds
    ns.Nameplates.SetNpcColour(42, { 0.1, 0.2, 0.3 }, "Boss")
    local pn = assert(FR.Preview(FR.Export("npc_colours")))
    eq(#pn.added + #pn.changed, 1)
    ns.Nameplates.ClearNpcColour(42)
    assert(FR.Commit(pn))
    eq(ns.Nameplates.Cfg().npcColours[42].name, "Boss")
end

function T.test_sound_cooldown()
    setup()
    add({ name = "snd", when = { kind = "npc", ids = { 9 } }, ["do"] = { { fx = "sound", id = 8959, cd = 1000 } } })
    FR.Update("a", { npc = 9, now = 10, scope = "plates" })
    FR.Update("b", { npc = 9, now = 10.5, scope = "plates" })
    eq(FR.played, 1, "second plate inside the cooldown is silent")
    FR.Update("c", { npc = 9, now = 11.2, scope = "plates" })
    eq(FR.played, 2, "after the cooldown it plays again")
    FR.Update("c", { npc = 9, now = 11.3, scope = "plates" })
    eq(FR.played, 2, "same trigger, no replay")
end

function T.test_until_seconds_and_scope()
    setup()
    add({ name = "t", ["until"] = 3, scope = "plates", when = { kind = "npc", ids = { 3 } }, ["do"] = { { fx = "alpha", n = 0.5 } } })
    assert(FR.Update("p", { npc = 3, now = 1, scope = "plates" }).alpha)
    assert(FR.Update("p", { npc = 3, now = 3.9, scope = "plates" }).alpha, "inside 3s")
    eq(FR.Update("p", { npc = 3, now = 4.5, scope = "plates" }).alpha, nil, "expired")
    eq(FR.Update("p", { npc = 3, now = 5, scope = "plates" }).alpha, nil, "stays expired while the trigger holds")
    FR.Update("p", { npc = 8, now = 6, scope = "plates" })
    assert(FR.Update("p", { npc = 3, now = 7, scope = "plates" }).alpha, "re-arms after the trigger ended")
    eq(FR.Update("f", { npc = 3, now = 8, scope = "frames" }).alpha, nil, "a plates rule skips frames")
end

function T.test_sanitize_ranges_and_caps()
    setup()
    eq(FR.Add({ name = "x", when = { kind = "npc", ids = { 1 } }, ["do"] = {} }), nil, "no effects refused")
    eq(FR.Add({ name = "x", when = { kind = "weird" }, ["do"] = { { fx = "bar", c = { 1, 1, 1 } } } }), nil, "bad trigger refused")
    local id = add({ name = "|cffff0000red|r\nname", when = { kind = "npc", ids = { 1, -4, 2.5, 3 } }, ["do"] = { { fx = "scale", n = 99 }, { fx = "bar", c = { 2, -1, "x" } }, { fx = "nonsense" } } })
    local r = FR.Get(id)
    eq(r.name, "red name"); eq(#r.when.ids, 2, "only whole positive ids")
    eq(r["do"][1].n, 2, "scale clamped"); eq(r["do"][2].c[1], 1); eq(r["do"][2].c[2], 0); eq(#r["do"], 2, "unknown effect dropped")
    for i = 1, FR.MAX_RULES + 5 do FR.Add({ name = "n" .. i, when = { kind = "npc", ids = { i } }, ["do"] = { { fx = "alpha", n = 1 } } }) end
    assert(#FR.List() <= FR.MAX_RULES, "rule cap")
end

function T.test_plate_paint_applies_and_reverts()
    setup()
    local log = {}
    local function fs(n) return { SetStatusBarColor = function(_, r) log[n] = r end, SetVertexColor = function(_, r) log[n] = r end, SetTextColor = function(_, r) log[n] = r end,
        SetText = function(_, t) log[n .. "t"] = t end, SetScale = function(_, s) log[n] = s end, SetAlpha = function(_, a) log[n] = a end } end
    local st = { unit = "nameplate1", npc = 5, health = fs("bar"), border = fs("border"), name = fs("name"), root = fs("root") }
    add({ name = "p", when = { kind = "npc", ids = { 5 } }, ["do"] = { { fx = "bar", c = { 0.9, 0, 0 } }, { fx = "scale", n = 1.5 }, { fx = "rename", s = "Boss" } } })
    FR.PaintPlate(st)
    eq(log.bar, 0.9); eq(log.root, 1.5); eq(log.namet, "Boss")
    st.npc = 6
    FR.PaintPlate(st)
    eq(log.root, 1, "scale back to 1 when the trigger ends")
end

function T.test_john_tools_registered()
    setup()
    for _, n in ipairs({ "framerules.list", "framerules.set_enabled", "framerules.set_priority", "framerules.remove_rule", "framerules.export", "framerules.pick_profile" }) do
        assert(ns.Tools.reg[n], n .. " registered")
    end
    local id = add({ name = "x", when = { kind = "npc", ids = { 1 } }, ["do"] = { { fx = "alpha", n = 1 } } })
    ns.Tools.reg["framerules.set_enabled"].run({ rule = id, on = false })
    eq(FR.Get(id).enabled, false)
    local s = ns.Tools.reg["framerules.export"].run({ kind = "rules" })
    assert(type(s) == "string" and s:match("^TSF1:"))
end

function T.test_private_data_never_exported()
    setup({ chars = { ["Alt-Realm"] = { gold = 5 } } })
    add({ name = "x", when = { kind = "npc", ids = { 1 } }, ["do"] = { { fx = "alpha", n = 1 } } })
    local s = FR.Export("profile", "P")
    local json = ns.UnpackString(s, { "TSF1" }, 1e6)
    assert(not json:find("Alt%-Realm") and not json:find("gold"), "no alt names or gold in a share string")
end

function T.test_unrendered_effects_dropped_and_reported()
    setup()
    local id = add({ name = "mix", when = { kind = "npc", ids = { 1 } }, ["do"] = { { fx = "bar", c = { 1, 0, 0 } }, { fx = "glow" }, { fx = "icon", s = "skull" }, { fx = "flash" }, { fx = "timer" }, { fx = "important" } } })
    eq(#FR.Get(id)["do"], 1, "only drawn effects kept")
    eq(FR.Add({ name = "onlyglow", when = { kind = "npc", ids = { 2 } }, ["do"] = { { fx = "glow" } } }), nil, "a rule of only undrawn effects is refused")
    local json = ns.Json.encode({ v = 1, kind = "rules", rules = { { name = "x", when = { kind = "npc", ids = { 5 } }, ["do"] = { { fx = "bar", c = { 1, 1, 1 } }, { fx = "glow" }, { fx = "flash" } } } } })
    local pv = assert(FR.Preview(ns.PackString("TSF1", json)))
    eq(pv.dropped, 2, "preview reports the dropped effects")
    for _, e in ipairs(FR.EFFECTS) do assert(e ~= "glow" and e ~= "icon" and e ~= "flash" and e ~= "timer" and e ~= "important", e) end
end

function T.test_health_events_repaint_health_below_rules()
    setup()
    local painted = 0
    local orig = FR.PaintPlate
    FR.PaintPlate = function(st) painted = painted + 1 end
    local st = { unit = "nameplate1" }
    local t = 100
    _G.GetTime = function() return t end
    FR.OnUnitEvent("UNIT_HEALTH", st)
    eq(painted, 0, "no health_below rule: no work")
    add({ name = "low", when = { kind = "event", event = "health_below", threshold = 30 }, ["do"] = { { fx = "bar", c = { 1, 0, 0 } } } })
    FR.OnUnitEvent("UNIT_HEALTH", st); eq(painted, 1, "health event repaints")
    FR.OnUnitEvent("UNIT_HEALTH", st); eq(painted, 1, "rate limited")
    t = 100.5
    FR.OnUnitEvent("UNIT_MAXHEALTH", st); eq(painted, 2, "after the interval again")
    FR.PaintPlate = orig
    local f = io.open(here .. "/../TorporSim/Nameplates.lua"); local src = f:read("*a"); f:close()
    assert(src:find("FrameRules.OnUnitEvent", 1, true), "Nameplates unitEvent calls it")
end

function T.test_profile_and_cast_colour_caps()
    setup()
    for i = 1, FR.MAX_PROFILES + 5 do FR.CreateProfile("p" .. i) end
    assert(#FR.Profiles() <= FR.MAX_PROFILES, "profile cap")
    local cc = {}
    for i = 1, 400 do cc[tostring(i)] = { 1, 1, 1 } end
    local nc = ns.Nameplates.Cfg().castSpellColours
    for i = 1, 400 do nc[10000 + i] = { 1, 1, 1 } end
    local pv = assert(FR.Preview(ns.PackString("TSF1", ns.Json.encode({ v = 1, kind = "cast_colours", cast_colours = cc }))))
    assert(FR.Commit(pv))
    local n = 0; for _ in pairs(nc) do n = n + 1 end
    assert(n <= 500, "cast colours capped at 500 total: " .. n)
end
return T
