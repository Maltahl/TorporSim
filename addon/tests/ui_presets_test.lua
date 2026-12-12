-- UIPresets.lua (F070): Leveler/Goblin/Raider/Officer page presets, level-gated pages, John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function load(level)
    Mock.reset()
    _G.print = function() end
    _G.TorporSimCharDB = {}
    _G.UnitLevel = function() return level or 60 end
    local ns = Mock.load("Json", "Settings", "Tools", "UIPresets")
    return ns, ns.UIPresets
end

function T.test_four_presets_with_page_lists()
    local _, P = load()
    for _, n in ipairs({ "Leveler", "Goblin", "Raider", "Officer" }) do
        assert(P.Pages(n) and #P.Pages(n) > 3, n)
        assert(P.IsPage(n, "io") == true, "Settings always kept: " .. n)
    end
    eq(P.Pages("Nope"), nil)
    assert(P.IsPage("Leveler", "where") and not P.IsPage("Leveler", "ledger"), "leveler: quests yes, ledger no")
    assert(P.IsPage("Goblin", "ledger") and not P.IsPage("Goblin", "where"))
end

function T.test_apply_hides_other_pages_and_keeps_undo()
    local _, P = load()
    local hidden = {}
    P.SetHidden = function(k, off) hidden[k] = off end
    P.AllKeys = function() return { "where", "ledger", "io", "raid" } end
    assert(P.Apply("Leveler"))
    eq(hidden.ledger, true); eq(hidden.where, false); eq(hidden.io, nil)
    eq(TorporSimCharDB.preset, "Leveler")
    assert(P.Restore()); eq(hidden.ledger, false)
    eq(select(2, P.Apply("Nope")), "unknown preset")
end

function T.test_no_apply_in_combat()
    local _, P = load()
    _G.InCombatLockdown = function() return true end
    local why = select(2, P.Apply("Goblin"))
    _G.InCombatLockdown = nil
    eq(why, "in combat")
end

function T.test_level_gate_hides_pages_until_level()
    local _, P = load(20)
    eq(P.Gated("raid"), true, "raid page waits for level")
    eq(P.Gated("gear"), false)
    local _, P2 = load(60)
    eq(P2.Gated("raid"), false)
    local _, P3 = load(nil); _G.UnitLevel = nil
    eq(P3.Gated("raid"), false, "unknown level: nothing hidden")
end

function T.test_no_excluded_raid_pages()
    local _, P = load()
    for _, n in ipairs(P.Names()) do for _, k in ipairs(P.Pages(n)) do
        assert(not k:find("^mc") and not k:find("bwl") and not k:find("zg") and not k:find("aq"), k)
    end end
end

function T.test_john_tools_registered_safe()
    local ns = load()
    local TL = ns.Tools
    local r = TL.Call("ui.presets", {}); assert(r.ok and r.r.presets[1] == "Leveler")
    TL.prepared = {}
    r = TL.Call("ui.apply_preset", { name = "Raider" }); assert(r.ok, tostring(r.err))
    eq(TorporSimCharDB.preset, "Raider")
    r = TL.Call("ui.apply_preset", { name = "Bogus" }); assert(not r.ok, "bad name refused by schema")
end

function T.test_second_apply_keeps_original_backup()
    local _, P = load()
    local hidden = { ledger = false, where = true }
    P.SetHidden = function(k, off) hidden[k] = off; TorporSimCharDB.tabs = TorporSimCharDB.tabs or {}; TorporSimCharDB.tabs[k] = off and false or nil end
    P.AllKeys = function() return { "where", "ledger", "io" } end
    TorporSimCharDB.tabs = { where = false }
    assert(P.Apply("Leveler")); assert(P.Apply("Goblin"))
    assert(P.Restore())
    eq(hidden.where, true, "original hidden page restored"); eq(hidden.ledger, false)
    eq(TorporSimCharDB.presetBackup, nil)
end

function T.test_manual_page_change_forgets_preset()
    local _, P = load()
    P.SetHidden = function() end; P.AllKeys = function() return { "gear" } end
    assert(P.Apply("Raider"))
    P.Forget()
    eq(P.Current(), nil); eq(TorporSimCharDB.presetBackup, nil)
    eq(select(2, P.Restore()), "nothing to restore")
end
return T
