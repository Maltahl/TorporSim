-- F387 owned-elsewhere upgrades (clean-room spec blackthornes-equipment.md section 7, interface only): the best upgrade sitting in the bank or on an
-- alt, a "Helps <alt>" tooltip line, a skip flag for crafting alts. Reads the alt store (Chars.lua records) only; no second roster.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- item lines: id;slot;level;kind;classes;stats;source. 200 shaman-worn; 401/402 mage-only hats; 410 a shaman hat; 420 a mage-only wand-less cloak
local DATA = { "200;head;20;leather;;sta=5;Quest: A", "400;head;10;cloth;mage;int=10,sp=5;Quest: Hat", "401;head;15;cloth;mage;int=20,sp=10;Quest: Better Hat",
    "402;head;25;cloth;mage;int=30,sp=15;Quest: Far Hat", "410;head;20;leather;;agi=40;Quest: Bank Helm", "411;head;20;leather;;agi=60;Quest: Bound Helm",
    "430;neck;20;;;agi=30;Quest: Neck", "431;neck;20;;;agi=0.1;Quest: Weak Neck", "412;head;20;leather;;agi=50;Quest: Alt Helm" }
local BIND = { [411] = 1, [430] = 2 } -- 0 = none (default), 1 = bind on pickup, 2 = bind on equip
local KEY, ME = "Mira Dale-Realm", "Torpor-Realm"
local function setup(chars)
    Mock.reset({ globals = { UnitLevel = function() return 30 end } })
    _G.TorporSimCharDB, _G.TorporSimDB = nil, nil
    _G.time = function() return 2000000000 end
    _G.UnitFactionGroup = function() return "Alliance" end
    _G.InCombatLockdown = function() return false end
    _G.GetItemInfo = function(id) id = tonumber(id); return "Item " .. id, "|Hitem:" .. id .. "|h[Item]|h", 2, 20, 1, "Armor", "Cloth", 1, "INVTYPE_HEAD", 134400, 10, 4, 1, BIND[id] or 0 end
    _G.C_Item = nil
    _G.GetInventoryItemLink = function(_, s) local id = ({ [1] = 200 })[s]; return id and ("|Hitem:" .. id .. ":0:0:0:0:0:0:0:30|h[x]|h") end
    local ns = Mock.load("Json", "Settings", "Export", "Track", "Import", "Wanted", "Panels", "Data", "Level", "BiS", "Chars", "Tooltip", "Tools", "ArmoryView", "Planner", "Alts")
    ns.ItemData = DATA
    ns.CharKey = function() return ME end
    ns.RealmName = function() return "Realm" end
    ns.Journal = { FavIds = function() return {} end, IsFav = function() return false end }
    _G.TorporSimDB = { settings = {}, chars = chars or {
        [ME] = { name = "Torpor", realm = "Realm", faction = "Alliance", class = "shaman", level = 30, gear = { [1] = 200 } },
        [KEY] = { name = "Mira", surname = "Dale", realm = "Realm", faction = "Alliance", class = "mage", level = 22, spec = "Frost", gear = { [1] = 400 },
            plan = { stats = { 20, 20, 40, 90, 30 }, hit = 2 } } } }
    ns.Level.Invalidate()
    return ns
end
local function helps(ns, id, full) ns.Tooltip.ForgetHelps(); local o = {}; for i, l in ipairs(ns.Tooltip.providers.helps(id, full)) do o[i] = plain(l[1]) end; return o end

function T.test_helps_line_names_the_alt_slot_and_gain()
    local ns = setup()
    local l = helps(ns, 401)
    eq(#l, 1, "one compact line")
    assert(l[1]:find("Helps Mira Dale", 1, true) and l[1]:find("Head", 1, true) and l[1]:find("%+%d"), l[1])
    assert(not l[1]:find("at level", 1, true), l[1])
end

function T.test_item_that_helps_you_gets_no_helps_line()
    local ns = setup()
    eq(#helps(ns, 410), 0, "410 is an upgrade for you: the wanted provider says so, not this one")
end

function T.test_bound_item_is_never_offered_to_an_alt()
    local ns = setup()
    ns.Level.PlanFor(nil)
    BIND[401] = 1
    eq(#helps(ns, 401), 0, "bind on pickup cannot be mailed")
    BIND[401] = 3
    eq(#helps(ns, 401), 0, "bind on use is bound too")
    BIND[401] = nil
    eq(#helps(ns, 401), 1, "unbound: offered again")
end

function T.test_skipped_alt_gets_nothing()
    local ns = setup()
    ns.Chars.SetSkip(KEY, true)
    eq(ns.Chars.IsSkip(_G.TorporSimDB.chars[KEY]), true)
    eq(#helps(ns, 401), 0, "a crafting alt's gear is never judged")
    ns.Chars.SetSkip(KEY, false)
    eq(#helps(ns, 401), 1)
end

function T.test_wrong_faction_realm_hidden_and_blank_realm_alts_get_nothing()
    local ns = setup()
    local e = _G.TorporSimDB.chars[KEY]
    e.faction = "Horde"; ns.Level.Invalidate(); eq(#helps(ns, 401), 0, "other faction cannot get the mail")
    e.faction = "Alliance"; e.realm = "Other"; eq(#helps(ns, 401), 0, "other realm")
    e.realm = ""; eq(#helps(ns, 401), 0, "blank realm: a stale record")
    e.realm = "Realm"; e.hidden = true; eq(#helps(ns, 401), 0, "hidden alt")
    e.hidden = nil; _G.TorporSimDB.settings.hiddenAlts = { [KEY] = true }; eq(#helps(ns, 401), 0, "hidden in settings")
    _G.TorporSimDB.settings.hiddenAlts = nil
    eq(#helps(ns, 401), 1)
end

function T.test_alt_below_the_required_level_gets_at_level_n()
    local ns = setup()
    local l = helps(ns, 402) -- level 25 hat, Mira is 22
    eq(#l, 1)
    assert(l[1]:find("at level 25", 1, true), l[1])
    _G.TorporSimDB.chars[KEY].level = 15
    eq(#helps(ns, 402), 0, "more than 5 levels away: nothing")
end

function T.test_helps_does_not_disturb_your_own_planning_state()
    local ns = setup()
    _G.TorporSimDB.chars["Ann Bo-Realm"] = { name = "Ann", surname = "Bo", realm = "Realm", faction = "Alliance", class = "mage", level = 22, gear = { [1] = 400 } }
    ns.Level.PlanFor("Ann Bo-Realm")
    helps(ns, 401)
    eq(ns.Level.PlanTarget(), "Ann Bo-Realm", "the pick that was set is restored")
    ns.Level.PlanFor(nil)
    helps(ns, 401)
    eq(ns.Level.PlanTarget(), nil); eq(ns.Level.PlayerClass(), "shaman")
end

function T.test_helps_stays_off_in_combat_and_when_turned_off()
    local ns = setup()
    _G.InCombatLockdown = function() return true end
    eq(#helps(ns, 401), 0, "no alt scoring in combat")
    _G.InCombatLockdown = function() return false end
    _G.TorporSimDB.settings.tipHelps = false
    eq(#helps(ns, 401), 0, "Settings: off")
end

function T.test_helps_is_in_the_tooltip_order_and_full_mode_lists_more()
    local ns = setup()
    local found = false
    for _, n in ipairs(ns.Tooltip.ORDER) do if n == "helps" then found = true end end
    assert(found, "helps is a provider")
    _G.TorporSimDB.chars["Ann Bo-Realm"] = { name = "Ann", surname = "Bo", realm = "Realm", faction = "Alliance", class = "mage", level = 22, gear = { [1] = 400 } }
    eq(#helps(ns, 401, false), 1, "compact: the best alt only")
    eq(#helps(ns, 401, true), 2, "key held: every alt it helps")
end

function T.test_empty_worn_read_does_not_wipe_the_saved_gear()
    local ns = setup()
    _G.TorporSimDB.chars[ME].gear = { [1] = 200 }
    _G.GetInventoryItemLink = function() return nil end
    local e = ns.Chars.Save()
    eq(e.gear[1], 200, "an empty read on logout keeps the saved gear")
end

function T.test_skip_flag_is_alt_store_private()
    local ns = setup()
    local found = false
    for _, k in ipairs(ns.Alts.PRIVATE) do if k == "skip" then found = true end end
    assert(found, "skip is in Alts.PRIVATE")
    ns.Chars.SetSkip(ME, true)
    local e = ns.Chars.Save(); e.skip = true
    ns.Chars.Cache()
    local j = _G.TorporSimDB.chars[ME].charJson
    assert(type(j) == "string" and #j > 10, "export built")
    assert(not j:find('"skip"', 1, true) and not j:find("Mira", 1, true), "charJson carries the skip flag or an alt name")
    eq(ns.Alts.StripPrivate(e).skip, nil)
    eq(ns.Chars.SetSkip("Nobody-Realm", true), false, "unknown character")
end

function T.test_elsewhere_lists_bank_then_unbound_alt_items_and_never_bound_ones()
    local ns = setup()
    local d = _G.TorporSimDB.chars
    d[ME].bank, d[ME].bankAt = { { 410, 1 } }, 1999999000 -- a helm in your own bank: upgrade over the sta 5 helm
    d[KEY].bags = { { 430, 1 }, { 411, 1 } } -- an unbound neck and a bound helm (bind on pickup) sitting on Mira
    local list = ns.Level.Elsewhere()
    local by = {}
    for _, r in ipairs(list) do by[r.id] = r end
    assert(by[410], "the bank helm is listed"); eq(by[410].where, "bank"); eq(by[410].slot, 1)
    assert(by[430], "the neck on the alt is listed"); eq(by[430].where, "alt"); eq(by[430].key, KEY)
    eq(by[411], nil, "a bound item on an alt is never offered")
    for _, r in ipairs(list) do assert(r.pct == nil or r.pct > 0, "gain") end
end

function T.test_elsewhere_skips_slots_with_a_bag_upgrade_and_weak_items()
    local ns = setup()
    local d = _G.TorporSimDB.chars
    d[KEY].bags = { { 431, 1 }, { 412, 1 } } -- a weak neck (no upgrade) and an unbound helm on Mira
    ns.ScanContainers = function() return { { id = 410, loc = "bag" } } end -- you carry a better helm already
    ns.Level.Invalidate()
    local list = ns.Level.Elsewhere()
    for _, r in ipairs(list) do
        assert(r.id ~= 431, "a weak neck is no upgrade")
        assert(r.slot ~= 1, "the head slot already has an upgrade in your bags: nothing waits elsewhere for it")
    end
end

function T.test_elsewhere_from_a_skipped_alt_is_kept_for_the_other()
    local ns = setup()
    _G.TorporSimDB.chars[KEY].bags = { { 430, 1 } }
    ns.Chars.SetSkip(KEY, true)
    local n = 0
    for _, r in ipairs(ns.Level.Elsewhere()) do if r.id == 430 then n = n + 1 end end
    eq(n, 1, "an unbound upgrade sitting on a crafting alt is still listed for you")
end

function T.test_elsewhere_is_empty_while_planning_an_alt()
    local ns = setup()
    _G.TorporSimDB.chars[KEY].bags = { { 430, 1 } }
    ns.Level.PlanFor(KEY)
    eq(#ns.Level.Elsewhere(), 0, "yours only")
    eq(ns.Level.PlanTarget(), KEY)
end

function T.test_planner_suggested_tab_has_a_waiting_elsewhere_section_with_icons()
    local ns = setup()
    _G.TorporSimDB.chars[KEY].bags = { { 430, 1 } }
    local rows = ns.Planner.Rows({ tab = "sug" })
    local sec, item
    for _, r in ipairs(rows) do
        if r.k == "sec" and tostring(r.name):find("elsewhere", 1, true) then sec = r end
        if r.itemId == 430 then item = r end
    end
    assert(sec, "a 'waiting elsewhere' header"); assert(sec.name:find("1", 1, true), sec.name)
    assert(item, "the neck row carries its item id (icon)")
    assert(plain(item.sub):find("on Mira Dale", 1, true), item.sub)
end

function T.test_john_tools_skip_by_index_and_elsewhere_counts_only()
    local ns = setup()
    _G.TorporSimDB.chars[KEY].bags = { { 430, 1 } }
    local r = ns.Tools.Call("chars.skip_upgrades", { n = 1, on = true })
    assert(r.ok, tostring(r.err)); eq(r.r.ok, true)
    eq(ns.Chars.IsSkip(_G.TorporSimDB.chars[KEY]), true)
    local u = ns.Tools.Call("chars.upgrades_waiting", {})
    assert(u.ok, tostring(u.err)); eq(u.r.n, 1); eq(u.r.alt, 1)
    for _, v in ipairs({ r.r, u.r }) do for _, x in pairs(v) do assert(not tostring(x):find("Mira"), "alt name in a tool result") end end
    eq(ns.Tools.Call("chars.skip_upgrades", { n = 9, on = true }).r.ok, false, "no such alt")
end

return T
