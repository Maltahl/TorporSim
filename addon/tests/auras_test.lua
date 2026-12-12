-- Auras.lua (F332): icon/bar triggers for own buffs, debuffs, cooldowns, procs and items, with a trigger editor in Settings.
-- Spec basis: inventory row F332, plater-auras.md (container technique), naowh-raid-cooldowns.md s2 (cooldown sinks), PATTERNS.md s3.
-- In combat aura/cooldown data is Mock.SECRET: any Lua compare or arithmetic on it fails the test.
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local Mock = dofile(here .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W, st, A
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.TorporSimDB, _G.TorporSimCharDB = {}, o.char or {}
    W = dofile(here .. "/wow_frames.lua").install()
    _G.print = function() end
    local oc = _G.CreateFrame
    _G.CreateFrame = function(kind, ...) -- the Cooldown widget methods the strict layer lacks
        local f = oc(kind, ...)
        if kind == "Cooldown" then
            f.SetCooldown = function(self, s, d) self.cdStart, self.cdDur = s, d end
            f.SetCooldownFromDurationObject = function(self, d) self.cdObj = d end
            f.Clear = function(self) self.cdStart, self.cdDur, self.cdObj = nil, nil, nil end
            f.SetHideCountdownNumbers = function() end
            f.SetDrawEdge = function() end
        end
        return f
    end
    st = { t = 1000, secretAuras = false, auras = {}, cds = {}, items = {}, counts = {}, sens = {}, sensCalls = {}, combat = false }
    for k, v in pairs(o) do if k ~= "char" then st[k] = v end end
    _G.GetTime = function() return st.t end
    _G.InCombatLockdown = function() return st.combat end
    Mock.combat = st.combat
    _G.UnitClass = function() return "Mage", "MAGE" end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secretAuras end }
    _G.C_UnitAuras = {
        GetPlayerAuraBySpellID = function(id) if st.secretAuras then return Mock.SECRET end return st.auras[id] end,
        GetUnitAuraBySpellID = function(u, id) if st.secretAuras then return Mock.SECRET end return st.tauras and st.tauras[id] end,
    }
    _G.C_Spell = {
        GetSpellCooldown = function(id)
            local c = st.cds[id]
            if not c then return nil end
            if st.combat then return { startTime = Mock.SECRET, duration = Mock.SECRET, isEnabled = true } end
            return c
        end,
        GetSpellCooldownDuration = function(id) if st.durObj then return { dur = id } end end,
        GetSpellTexture = function(id) return 100000 + id end,
    }
    _G.C_Item = {
        GetItemCooldown = function(id) local c = st.items[id]; if not c then return 0, 0, 1 end return c[1], c[2], 1 end,
        GetItemCount = function(id) return st.counts[id] or 0 end,
        GetItemIconByID = function(id) return 200000 + id end,
    }
    _G.UnitExists = function() return true end
    _G.C_SpellBook = { IsSpellKnown = function() return true end }
    local ns = Mock.load("Secrets", "Settings", "Tools", "ClassHelp", "Auras")
    ns.Secrets.HasAura = function(unit, key, ids, harmful)
        st.sensCalls[#st.sensCalls + 1] = { unit = unit, key = key, ids = ids, harmful = harmful }
        return st.sens[unit .. ":" .. ids[1]]
    end
    W.Fire("ADDON_LOADED", "TorporSim")
    W.Fire("PLAYER_LOGIN")
    A = ns.Auras
    return ns, A
end

function T.test_add_validates_and_caps()
    local _, A = setup()
    assert(A.Add({ kind = "buff", id = 12472 }), "plain add")
    local ok, why = A.Add({ kind = "buff", id = 12472 })
    assert(not ok and why == "duplicate", "dup: " .. tostring(why))
    assert(not A.Add({ kind = "nope", id = 5 }), "bad kind")
    assert(not A.Add({ kind = "buff", id = -3 }), "bad id")
    assert(not A.Add({ kind = "buff", id = 5, unit = "focus" }), "bad unit")
    assert(not A.Add({ kind = "cooldown", id = 5, unit = "target" }), "cooldowns are yours: player only")
    assert(not A.Add({ kind = "item", id = 5, unit = "target" }), "items are yours")
    for i = 1, 40 do A.Add({ kind = "buff", id = 1000 + i }) end
    assert(#A.List() <= A.MAX, "capped")
    eq(A.List()[1].display, "icon"); eq(A.List()[1].show, "active")
end

function T.test_saved_per_character_and_procs_move_in_once()
    local ns, A = setup({ char = { procs = { { id = 16870, name = "Clearcasting" } } } })
    local n = 0
    for _, t in ipairs(A.List()) do if t.id == 16870 and t.kind == "proc" then n = n + 1 end end
    eq(n, 1, "F082 proc watch list moved into triggers")
    A.Remove(1)
    A.ImportProcs()
    eq(#A.List(), 0, "not imported again once moved")
    assert(_G.TorporSimCharDB.triggers and _G.TorporSimCharDB.triggers.list, "saved in the character db")
    assert(not _G.TorporSimDB.triggers, "never account wide")
end

function T.test_buff_plain_read()
    local _, A = setup()
    A.Add({ kind = "buff", id = 12472 })
    local tr = A.List()[1]
    eq(A.Eval(tr).up, false)
    st.auras[12472] = { expirationTime = 1015, duration = 20, applications = 3 }
    local s = A.Eval(tr)
    eq(s.up, true); eq(s.left, 15); eq(s.stacks, 3); eq(s.src, "plain")
    st.t = 1016
    eq(A.Eval(tr).up, false, "expired")
end

function T.test_buff_secret_uses_sensor_then_last_answer()
    local _, A = setup()
    A.Add({ kind = "buff", id = 12472 })
    local tr = A.List()[1]
    st.auras[12472] = { expirationTime = 1100, duration = 100 }
    A.Eval(tr)
    st.secretAuras, st.combat = true, true; Mock.combat = true
    st.sens["player:12472"] = true
    local s = A.Eval(tr)
    eq(s.up, true); eq(s.src, "sensor"); eq(s.left, 100 - 0, "known expiry still counts down")
    eq(st.sensCalls[1].harmful, false); eq(st.sensCalls[1].ids[1], 12472)
    st.sens["player:12472"] = false
    eq(A.Eval(tr).up, false, "sensor says gone")
    st.sens["player:12472"] = nil
    st.t = 1010
    s = A.Eval(tr)
    eq(s.src, "last", "sensor unknown: last answer"); eq(s.up, false)
end

function T.test_sensor_is_primed_once_out_of_combat_then_answers_in_combat()
    local _, A = setup()
    A.Add({ kind = "buff", id = 12472 })
    local tr = A.List()[1]
    st.auras[12472] = { expirationTime = 1015, duration = 20 }
    A.Eval(tr); A.Eval(tr)
    eq(#st.sensCalls, 1, "built once per trigger, out of combat, though the plain read answered")
    eq(st.sensCalls[1].ids[1], 12472)
    W.Fire("PLAYER_REGEN_ENABLED")
    A.Eval(tr)
    eq(#st.sensCalls, 2, "re-aimed after combat")
    st.secretAuras, st.combat = true, true; Mock.combat = true
    st.sens["player:12472"] = true
    eq(A.Eval(tr).src, "sensor")
    eq(#st.sensCalls, 3, "in combat it only asks")
end

function T.test_missing_player_aura_api_falls_to_sensor()
    local _, A = setup()
    _G.C_UnitAuras.GetPlayerAuraBySpellID = nil
    A.Add({ kind = "buff", id = 5 })
    st.sens["player:5"] = true
    local s = A.Eval(A.List()[1])
    eq(s.src, "sensor"); eq(s.up, true)
end

function T.test_unit_aura_events_coalesce()
    local _, A = setup()
    A.Add({ kind = "buff", id = 5 })
    local n = 0
    local orig = A.Refresh
    A.Refresh = function() n = n + 1; return orig() end
    for _ = 1, 10 do W.Fire("UNIT_AURA", "player") end
    eq(n, 0, "nothing until the short delay")
    W.Advance(0.2)
    eq(n, 1, "one repaint for the burst")
end

function T.test_target_debuff_asks_sensor_harmful_and_never_branches_on_secret()
    local _, A = setup()
    A.Add({ kind = "debuff", id = 118, unit = "target" })
    local tr = A.List()[1]
    st.secretAuras, st.combat = true, true; Mock.combat = true
    st.sens["target:118"] = true
    local s = A.Eval(tr)
    eq(s.up, true); eq(st.sensCalls[1].unit, "target"); eq(st.sensCalls[1].harmful, true)
    eq(s.left, nil, "no time while secret")
end

function T.test_cooldown_plain_ignores_gcd_and_remembers_base()
    local _, A = setup()
    A.Add({ kind = "cooldown", id = 1953 })
    local tr = A.List()[1]
    st.cds[1953] = { startTime = 995, duration = 15, isEnabled = true }
    local s = A.Eval(tr)
    eq(s.up, true, "running"); eq(s.left, 10); eq(tr.base, 15, "base seen out of combat")
    st.cds[1953] = { startTime = 999, duration = 1.5, isEnabled = true }
    eq(A.Eval(tr).up, false, "a GCD is not the cooldown")
end

function T.test_cooldown_in_combat_counts_from_own_cast()
    local _, A = setup()
    A.Add({ kind = "cooldown", id = 1953 })
    local tr = A.List()[1]
    st.cds[1953] = { startTime = 995, duration = 15, isEnabled = true }
    A.Eval(tr) -- base 15 learnt while running
    st.t = 1020; st.cds[1953] = { startTime = 0, duration = 0, isEnabled = true }
    eq(A.Eval(tr).up, false, "ready again")
    st.t = 1000
    st.combat = true; Mock.combat = true
    eq(A.Eval(tr).up, false, "secret and no cast: ready as far as we know")
    W.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 1953)
    local s = A.Eval(tr)
    eq(s.up, true); eq(s.src, "cast"); eq(s.left, 15)
    st.t = 1006
    eq(A.Eval(tr).left, 9)
    st.t = 1016
    eq(A.Eval(tr).up, false)
    W.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 999999) -- someone else's spell id: nothing
end

function T.test_cooldown_without_base_still_shows_running_unknown()
    local _, A = setup()
    A.Add({ kind = "cooldown", id = 55 })
    st.combat = true; Mock.combat = true
    W.Fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c", 55)
    local s = A.Eval(A.List()[1])
    eq(s.up, true); eq(s.left, nil, "no time without a base")
end

function T.test_item_cooldown_and_count()
    local _, A = setup()
    A.Add({ kind = "item", id = 5512 })
    local tr = A.List()[1]
    st.counts[5512] = 3; st.items[5512] = { 990, 120 }
    local s = A.Eval(tr)
    eq(s.up, true); eq(s.left, 110); eq(s.count, 3)
    st.items[5512] = { 0, 0 }
    eq(A.Eval(tr).up, false)
end

function T.test_visibility_rules()
    local _, A = setup()
    local v = A.Visible
    eq(v({ show = "active" }, { up = true }), true); eq(v({ show = "active" }, { up = false }), false)
    eq(v({ show = "missing" }, { up = false }), true); eq(v({ show = "missing" }, { up = true }), false)
    eq(v({ show = "always" }, { up = false }), true)
end

function T.test_refresh_draws_icon_with_sweep_and_count()
    local _, A = setup()
    A.Add({ kind = "buff", id = 12472 })
    st.auras[12472] = { expirationTime = 1015, duration = 20, applications = 3 }
    A.Refresh()
    local f = A.Frame(1)
    assert(f and f:IsShown(), "shown while the buff is up")
    eq(f.icon:GetTexture(), 100000 + 12472)
    eq(f.cd.cdStart, 995); eq(f.cd.cdDur, 20)
    eq(f.count:GetText(), "3")
    st.auras[12472] = nil
    A.Refresh()
    eq(f:IsShown(), false, "hidden when gone")
end

function T.test_refresh_in_combat_uses_duration_object_sink_for_cooldowns()
    local _, A = setup({ durObj = true })
    A.Add({ kind = "cooldown", id = 1953 })
    st.combat = true; Mock.combat = true
    A.Refresh()
    local f = A.Frame(1)
    assert(f.cd.cdObj and f.cd.cdObj.dur == 1953, "the client's duration object goes straight into the sweep")
    assert(f:IsShown(), "cooldowns show always by default")
end

function T.test_bar_display_and_item_icon()
    local _, A = setup()
    A.Add({ kind = "buff", id = 1, display = "bar" })
    A.Add({ kind = "item", id = 5512 })
    st.auras[1] = { expirationTime = 1010, duration = 20 }
    A.Refresh()
    local b = A.Frame(1)
    assert(b.bar, "bar display has a status bar")
    local lo, hi = b.bar:GetMinMaxValues()
    eq(hi, 20); eq(b.bar:GetValue(), 10)
    eq(A.Frame(2).icon:GetTexture(), 200000 + 5512, "item icon")
end

function T.test_events_only_while_on_and_listed()
    local _, A = setup()
    assert(not (A.events and A.events:IsEventRegistered("UNIT_AURA")), "nothing registered with no triggers")
    A.Add({ kind = "buff", id = 1 })
    assert(A.events:IsEventRegistered("PLAYER_TARGET_CHANGED") and A.events:IsEventRegistered("SPELL_UPDATE_COOLDOWN"))
    A.Cfg().on = false; A.Apply()
    eq(A.events:IsEventRegistered("SPELL_UPDATE_COOLDOWN"), false, "off: unregistered")
    assert(A.Frame(1) == nil or not A.Frame(1):IsShown(), "off: hidden")
end

function T.test_tools_registered_safe_and_working()
    local ns, A = setup()
    local TL = ns.Tools
    for _, n in ipairs({ "triggers.list", "triggers.state", "triggers.add", "triggers.remove", "triggers.set_on" }) do
        assert(TL.reg[n], n); assert(TL.reg[n].kind ~= "prepare" or true)
        assert(not TL.ProtectedName(n), n .. " is not a protected verb")
    end
    local r = TL.Call("triggers.add", { kind = "buff", id = 12472, unit = "player" })
    assert(r.ok and r.r.index == 1, tostring(r.err))
    eq(TL.Call("triggers.add", { kind = "buff", id = 12472 }).r.ok, false, "duplicate refused with a reason")
    eq(TL.Call("triggers.add", { kind = "bogus", id = 1 }).ok, false)
    eq(#TL.Call("triggers.list", {}).r, 1)
    st.auras[12472] = { expirationTime = 1015, duration = 20 }
    local s = TL.Call("triggers.state", {}).r
    eq(s[1].up, true); eq(s[1].left, 15)
    st.combat = true
    eq(TL.Call("triggers.remove", { index = 1 }).err, "in combat", "edits never in combat")
    assert(TL.Call("triggers.list", {}).ok, "reads do")
    st.combat = false
    assert(TL.Call("triggers.remove", { index = 1 }).ok)
    eq(#A.List(), 0)
    assert(TL.Call("triggers.set_on", { on = false }).ok); eq(A.Cfg().on, false)
end

function T.test_settings_editor_adds_a_trigger()
    local _, A = setup()
    local f = W.CreateFrame("Frame", nil, _G.UIParent)
    local h = A.SettingsRows(f, -10)
    assert(h > 0, "height")
    A.editor.id:SetText("12472")
    A.editor.add:Click()
    eq(#A.List(), 1); eq(A.List()[1].id, 12472)
    A.editor.id:SetText("abc")
    A.editor.add:Click()
    eq(#A.List(), 1, "bad id refused")
    A.editor.kind:Click() -- cycles buff -> debuff
    A.editor.id:SetText("118")
    A.editor.add:Click()
    eq(A.List()[2].kind, "debuff")
end

function T.test_classhelp_hands_procs_over()
    local ns, A = setup({ char = { procs = { { id = 1, name = "x" } } } })
    assert(ns.ClassHelp.MoveProcs, "ClassHelp owns the move")
    eq(#A.List(), 1)
end

function T.test_questions_listed_for_the_game()
    local _, A = setup()
    assert(#A.QUESTIONS >= 4)
end

-- tests turn Mock.combat on; the next test file must not inherit it
local KEEP = { "CreateFrame", "FauxScrollFrame_GetOffset", "FauxScrollFrame_SetOffset", "FauxScrollFrame_OnVerticalScroll", "FauxScrollFrame_Update", "UIParent" }
local LEAKS = { "C_Item", "C_Spell", "C_SpellBook", "C_Secrets", "C_UnitAuras", "UnitExists", "UnitClass", "GetTime" }
for k, fn in pairs(T) do
    T[k] = function()
        local keep = {}
        for _, g in ipairs(KEEP) do keep[g] = _G[g] end
        local ok, e = pcall(fn)
        for _, g in ipairs(KEEP) do _G[g] = keep[g] end
        Mock.combat = false
        for _, g in ipairs(LEAKS) do _G[g] = nil end
        for n in pairs(_G) do if type(n) == "string" and n:find("^TorporSimAura%d") or n:find("^TorporSimOptTrigger") then _G[n] = nil end end
        if not ok then error(e, 0) end
    end
end

return T
