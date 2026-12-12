-- F277: reputation bar at max level + watch list (reputations, currencies, items with bank-inclusive counts) + John tools.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local SAVED = {} -- the globals these tests fake; test_zz_restore puts them back (a leaked GetItemCount broke shop_test)
for _, k in ipairs({ "GetNumFactions", "GetFactionInfo", "GetFactionInfoByID", "C_Reputation", "GetItemCount", "GetItemInfo", "GetMaxLevelForPlayerExpansion", "C_Timer", "InCombatLockdown" }) do SAVED[k] = _G[k] end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup(over)
    Mock.reset(over)
    _G.print = function() end
    _G.TorporSimCharDB = {}
    local ns = Mock.load("Json", "Settings", "Tools", "Rep")
    return ns, ns.Rep, ns.Tools
end
local function factions()
    local facs = { { "Argent Dawn", 6, 9000, 21000, 12000, 529 } }
    _G.GetNumFactions = function() return #facs end
    _G.GetFactionInfo = function(i) local f = facs[i]; return f[1], nil, f[2], f[3], f[4], f[5], false, false, false, false, false, false, false, f[6] end
    _G.GetFactionInfoByID = function(id) local f = facs[1]; if id == 529 then return f[1], nil, f[2], f[3], f[4], f[5] end end
    _G.C_Reputation = nil
end

function T.test_watch_list_add_remove_validates_dedupes_and_caps()
    local _, R = setup()
    assert(R.WatchAdd("f:529")); assert(R.WatchAdd("i:13444")); assert(R.WatchAdd("c:1"))
    eq(select(2, R.WatchAdd("f:529")), "already", "no duplicates")
    eq(select(2, R.WatchAdd("x:1")), "bad key"); eq(select(2, R.WatchAdd("i:abc")), "bad key"); eq(select(2, R.WatchAdd("i:0")), "bad key")
    eq(table.concat(R.WatchList(), ","), "f:529,i:13444,c:1", "order kept")
    for i = 1, 40 do R.WatchAdd("i:" .. (1000 + i)) end
    eq(#R.WatchList(), R.WATCH_MAX, "capped")
    eq(select(2, R.WatchAdd("i:99999")), "full")
    assert(R.WatchRemove("i:13444")); eq(R.WatchRemove("i:13444"), nil, "gone")
    eq(_G.TorporSimCharDB.watch[1], "f:529", "per character, in TorporSimCharDB")
end

function T.test_watch_list_item_count_includes_bank_snapshot()
    local ns, R = setup()
    _G.GetItemCount = function(id, bank) return id == 13444 and (bank and 99 or 4) or 0 end -- the client's bank flag is not trusted
    R.SnapBankItems({ { 13444, 20 }, { 13444, 5 }, { 8766, 3 } })
    eq(_G.TorporSimCharDB.bank_stock[13444], 25, "stacks summed")
    eq(R.ItemCount(13444), 29, "bags 4 + bank 25")
    eq(R.ItemCount(8766), 3, "bank only")
    eq(R.ItemCount(5), 0)
    R.SnapBankItems({ { 8766, 1 } })
    eq(R.ItemCount(13444), 4, "a visit replaces the snapshot")
    R.SnapBankItems({})
    eq(R.ItemCount(8766), 1, "an empty scan never wipes the last snapshot")
end

function T.test_bank_snapshot_is_capped()
    local _, R = setup()
    local items = {}
    for i = 1, R.BANK_MAX + 200 do items[i] = { i, 1 } end
    R.SnapBankItems(items)
    local n = 0
    for _ in pairs(_G.TorporSimCharDB.bank_stock) do n = n + 1 end
    eq(n, R.BANK_MAX)
end

function T.test_bank_cap_keeps_watched_items_first()
    local _, R = setup()
    R.WatchAdd("i:99999")
    local items = {}
    for i = 1, R.BANK_MAX + 50 do items[i] = { i, 1 } end
    items[#items + 1] = { 99999, 3 }
    R.SnapBankItems(items)
    eq(_G.TorporSimCharDB.bank_stock[99999], 3, "watched id survives the cap")
end

function T.test_john_watch_list_has_no_item_counts()
    local _, R, TL = setup()
    factions()
    _G.GetItemCount = function() return 4 end
    R.SnapBankItems({ { 12359, 30 } })
    TL.Call("rep.watch_add", { kind = "item", id = 12359 }); TL.Call("rep.watch_add", { kind = "faction", id = 529 })
    local r = TL.Call("rep.watch_list", {}); assert(r.ok)
    for _, row in ipairs(r.r.rows) do
        if row.kind == "i" then eq(row.count, nil, "no item count to the server"); eq(row.name, nil, "nor item name") else assert(row.cur, "faction values stay") end
    end
end

function T.test_watch_rows_have_icons_counts_and_standing_colour()
    local _, R = setup()
    factions()
    _G.GetItemCount = function() return 2 end
    _G.GetItemInfo = function(id) return "Thorium Bar", nil, 1, nil, nil, nil, nil, nil, nil, "Interface\\Icons\\thorium" end
    R.WatchAdd("f:529"); R.WatchAdd("i:12359")
    local rows = R.WatchRows()
    eq(#rows, 2)
    eq(rows[1].kind, "f"); eq(rows[1].name, "Argent Dawn"); eq(rows[1].cur, 3000); eq(rows[1].max, 12000); assert(rows[1].color.hex, "standing colour")
    eq(rows[2].kind, "i"); eq(rows[2].count, 2); eq(rows[2].name, "Thorium Bar"); eq(rows[2].icon, "Interface\\Icons\\thorium", "icon wherever items show")
end

function T.test_rep_bar_replaces_xp_bar_at_max_level()
    local _, R = setup()
    factions()
    _G.GetMaxLevelForPlayerExpansion = function() return 60 end
    _G.C_Reputation = { GetWatchedFactionData = function() return { factionID = 529, name = "Argent Dawn", reaction = 6, currentReactionThreshold = 9000, nextReactionThreshold = 21000, currentStanding = 12000 } end }
    local m = R.BarModel(60)
    eq(m.name, "Argent Dawn"); eq(m.cur, 3000); eq(m.max, 12000); eq(m.label, "Honored")
    eq(R.BarModel(59), nil, "below max level the XP bar stays")
    eq(R.BarModel(nil), nil, "unknown level: no bar")
    m = R.BarModel(60); assert(m.text:find("3000 / 12000", 1, true), m.text)
    _G.C_Reputation.GetWatchedFactionData = function() return nil end
    eq(R.BarModel(60), nil, "no watched faction: no bar")
end

function T.test_rep_bar_level_comes_from_the_event_argument_and_hidden_in_pvp()
    local _, R = setup()
    factions()
    _G.GetMaxLevelForPlayerExpansion = function() return 60 end
    _G.C_Reputation = { GetWatchedFactionData = function() return { factionID = 529, name = "Argent Dawn", reaction = 6, currentReactionThreshold = 0, nextReactionThreshold = 10, currentStanding = 5 } end }
    _G.UnitLevel = function() return 59 end -- lags behind PLAYER_LEVEL_UP
    assert(R.BarModel(60), "the level argument wins over UnitLevel")
    eq(R.BarModel(60, "pvp"), nil, "battleground"); eq(R.BarModel(60, "arena"), nil, "arena")
end

function T.test_watch_bar_xp_without_secrets_uses_numbers_not_d()
    local _, R = setup()
    factions()
    _G.C_Reputation = { GetWatchedFactionData = function() return { factionID = 1, name = "Big", reaction = 8, currentReactionThreshold = 0, nextReactionThreshold = 3e9, currentStanding = 2.5e9 } end }
    _G.GetMaxLevelForPlayerExpansion = function() return 60 end
    local m = R.BarModel(60)
    assert(m.text:find("2500000000", 1, true), m.text)
end

function T.test_watch_burst_one_redraw()
    local _, R = setup()
    local pending, drew = {}, 0
    _G.C_Timer = { After = function(_, f) pending[#pending + 1] = f end }
    R.OnDraw = function() drew = drew + 1 end
    for _ = 1, 10 do R.Dirty() end
    eq(#pending, 1, "one scheduled flush")
    pending[1]()
    eq(drew, 1)
    R.Dirty(); eq(#pending, 2, "rearmed")
end

function T.test_john_tools_registered_read_only_and_private()
    local ns, R, TL = setup()
    for _, n in ipairs({ "rep.watched", "rep.watch_list", "rep.watch_add", "rep.watch_remove" }) do assert(TL.reg[n], n) end
    eq(TL.reg["rep.watched"].kind, "read"); eq(TL.reg["rep.watch_list"].kind, "read")
    eq(TL.reg["rep.watch_add"].kind, "action"); eq(TL.reg["rep.watch_remove"].kind, "action")
    for _, n in ipairs({ "rep.watched", "rep.watch_list", "rep.watch_add", "rep.watch_remove" }) do assert(not TL.ProtectedName(n), n) end
    factions()
    _G.GetItemCount = function() return 2 end
    local r = TL.Call("rep.watch_add", { kind = "faction", id = 529 }); assert(r.ok and r.r == true, tostring(r.err))
    r = TL.Call("rep.watch_add", { kind = "item", id = 12359 }); assert(r.ok)
    eq(TL.Call("rep.watch_add", { kind = "bogus", id = 1 }).ok, false)
    r = TL.Call("rep.watch_list", {}); assert(r.ok); eq(#r.r.rows, 2)
    local s = ns.Json and ns.Json.Encode and ns.Json.Encode(r.r) or ""
    assert(not s:find(UnitName("player"), 1, true), "no character name in a tool result")
    eq(r.r.rows[2].count, nil, "item counts stay local")
    Mock.combat = true; _G.InCombatLockdown = function() return true end
    eq(TL.Call("rep.watch_remove", { kind = "item", id = 12359 }).err, "in combat", "actions never in combat")
    assert(TL.Call("rep.watch_list", {}).ok, "reads do")
    _G.InCombatLockdown = nil
end

function T.test_armory_reputation_page_pins_watch_list_section()
    Mock.reset(); _G.print = function() end; _G.TorporSimCharDB = {}
    local ns = Mock.load("Armory")
    ns.GD = { Data = function() return { armory = { sets = {}, rep = {} } } end, INSTALL = "x" }
    ns.OwnedItems = function() return {} end
    factions()
    _G.GetItemCount = function() return 7 end
    _G.GetItemInfo = function() return "Thorium Bar", nil, 1, nil, nil, nil, nil, nil, nil, "Interface\\Icons\\thorium" end
    ns.Rep.WatchAdd("i:12359"); ns.Rep.WatchAdd("f:529")
    local m = ns.Armory.RepModel({})
    eq(m.left[1].k, "sec"); eq(m.left[1].name, "Watch list")
    eq(m.left[2].itemId, 12359, "item row carries its id (icon)"); eq(m.left[2].count, 7)
    eq(m.left[3].name, "Argent Dawn")
end
function T.test_zz_restore_globals() for k, v in pairs(SAVED) do _G[k] = v end; for _, k in ipairs({ "GetNumFactions", "GetFactionInfo", "GetFactionInfoByID", "C_Reputation", "GetItemCount", "GetItemInfo", "GetMaxLevelForPlayerExpansion", "C_Timer", "InCombatLockdown" }) do _G[k] = SAVED[k] end end
return T
