-- Field.lua (F205/F168): the field journal's counting rules, sections, progress, John tools. No client: fakes for the loot and cast APIs.
local dir = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local FISH, HERB, DISH = 6291, 2447, 2538
local DATA = { field = {
    fish = { { 6291, 1 }, { 6303, 75 }, { 13422, 225 }, { 8365, 330 }, { 13754, nil, true } }, -- id, skill, pool only
    herb = { { 2447, 1 }, { 3820, 125 } },
    dish = { { 2538, 1 }, { 6412, 100 } },
} }
local W

local function load(on)
    _G.TorporSim = nil
    _G.TorporSimDB = { settings = { fieldCount = on }, chars = {} }
    local frames, subs = {}, {}
    _G.CreateFrame = function()
        local f = { ev = {} }
        function f:RegisterEvent(e) self.ev[e] = true end
        function f:RegisterUnitEvent(e) self.ev[e] = true end
        function f:UnregisterEvent(e) self.ev[e] = nil end
        function f:SetScript(_, fn) self.fn = fn end
        frames[#frames + 1] = f
        return f
    end
    _G.TorporSim = { On = function(ev, fn) subs[ev] = fn end, CharKey = function() return "Me-Realm" end,
        GD = { Data = function() return DATA end } }
    W = { slots = {}, fishing = nil, secret = {}, t = 100 }
    _G.GetTime = function() return W.t end
    _G.GetNumLootItems = function() return #W.slots end
    _G.GetLootSlotLink = function(i) return W.slots[i] and W.slots[i].link end
    _G.GetLootSlotInfo = function(i) local s = W.slots[i]; return nil, nil, s.qty end
    _G.GetLootSourceInfo = function(i) return W.slots[i].guid, W.slots[i].qty end
    _G.IsFishingLoot = function() return W.fishing end
    _G.issecretvalue = function(v) return W.secret[v] == true end
    assert(loadfile(dir .. "/../TorporSim/Field.lua"))("TorporSim", _G.TorporSim)
    local Fd = _G.TorporSim.Field
    local function fire(e, ...) for _, f in ipairs(frames) do if f.ev[e] and f.fn then f.fn(f, e, ...) end end end
    return Fd, fire, frames, subs
end
local function slot(id, qty, guid) return { link = "|cff1eff00|Hitem:" .. id .. "::::::::|h[x]|h|r", qty = qty or 1, guid = guid or "Creature-0-1-1-1-100-1" } end
local NODE = "GameObject-0-1-1-1-1617-1"
local function counts() return _G.TorporSimDB.chars["Me-Realm"] and _G.TorporSimDB.chars["Me-Realm"].field end

function T.test_nothing_registered_while_off()
    local Fd, _, frames = load(false)
    Fd.Apply()
    for _, f in ipairs(frames) do assert(next(f.ev) == nil, "no events while off") end
    _G.TorporSimDB.settings.fieldCount = true
    Fd.Apply()
    local on = false
    for _, f in ipairs(frames) do if f.ev.LOOT_OPENED and f.ev.LOOT_SLOT_CLEARED then on = true end end
    assert(on, "loot events while on")
    _G.TorporSimDB.settings.fieldCount = false
    Fd.Apply()
    for _, f in ipairs(frames) do assert(next(f.ev) == nil, "unregistered again") end
end

function T.test_fish_counts_on_slot_cleared_not_on_open()
    local Fd, fire = load(true); Fd.Apply()
    W.fishing = true; W.slots = { slot(FISH, 2, NODE) }
    fire("LOOT_OPENED"); assert(not counts() or not counts().fish or not counts().fish[FISH], "not on open")
    fire("LOOT_SLOT_CLEARED", 1)
    eq(counts().fish[FISH], 2, "quantity counted")
    fire("LOOT_CLOSED"); fire("LOOT_SLOT_CLEARED", 1)
    eq(counts().fish[FISH], 2, "snapshot dropped on close")
end

function T.test_fish_left_in_water_not_counted()
    local Fd, fire = load(true); Fd.Apply()
    W.fishing = true; W.slots = { slot(FISH) }
    fire("LOOT_OPENED"); fire("LOOT_CLOSED")
    assert(not counts() or not (counts().fish or {})[FISH])
end

function T.test_fish_needs_fishing_loot()
    local Fd, fire = load(true); Fd.Apply()
    W.fishing = false; W.slots = { slot(FISH, 1, NODE) }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().fish or {})[FISH], "IsFishingLoot false: not a catch")
end

function T.test_fishing_fallback_channel_just_ended()
    local Fd, fire = load(true); _G.IsFishingLoot = nil; Fd.Apply()
    W.slots = { slot(FISH, 1, NODE) }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1); fire("LOOT_CLOSED")
    assert(not counts() or not (counts().fish or {})[FISH], "no channel, no catch")
    fire("UNIT_SPELLCAST_CHANNEL_STOP", "player"); W.t = W.t + 1.5
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1); fire("LOOT_CLOSED")
    eq(counts().fish[FISH], 1, "within 2 s of the channel end")
    W.t = W.t + 5
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    eq(counts().fish[FISH], 1, "too late")
end

function T.test_herb_from_creature_not_counted()
    local Fd, fire = load(true); Fd.Apply()
    W.slots = { slot(HERB, 1, "Creature-0-1-1-1-100-1") }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().herb or {})[HERB])
end

function T.test_herb_from_node_counted_with_quantity()
    local Fd, fire = load(true); Fd.Apply()
    W.slots = { slot(HERB, 3, NODE) }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    eq(counts().herb[HERB], 3)
end

function T.test_herb_fished_up_not_a_pick()
    local Fd, fire = load(true); Fd.Apply()
    W.fishing = true; W.slots = { slot(HERB, 1, NODE) }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().herb or {})[HERB])
end

function T.test_dish_counted_only_with_profession_window_open()
    local Fd, fire = load(true); Fd.Apply()
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", DISH)
    assert(not counts() or not (counts().dish or {})[DISH], "window closed")
    fire("TRADE_SKILL_SHOW")
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", DISH)
    fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "x", DISH)
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 99999)
    eq(counts().dish[DISH], 1); assert(counts().dish[99999] == nil, "unknown recipe")
    fire("TRADE_SKILL_CLOSE")
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", DISH)
    eq(counts().dish[DISH], 1, "closed again")
end

function T.test_secret_link_skipped()
    local Fd, fire = load(true); Fd.Apply()
    local s = slot(HERB, 1, NODE); W.secret[s.link] = true
    W.slots = { s }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().herb or {})[HERB], "secret link")
    local s2 = slot(HERB, 1, NODE); W.secret[NODE] = true; W.secret[s.link] = nil
    W.slots = { s2 }; fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().herb or {})[HERB], "secret guid")
    W.secret = { [3] = true }; W.slots = { slot(HERB, 3, NODE) }
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().herb or {})[HERB], "secret quantity")
    fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", DISH) -- secret spell id must not error
    W.secret = { [DISH] = true }; fire("TRADE_SKILL_SHOW"); fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", DISH)
    assert(not counts() or not (counts().dish or {})[DISH])
end

function T.test_manual_tick_zero_never_clears_real_count()
    local Fd = load(false)
    Fd.Tick("fish", FISH); eq(counts().fish[FISH], 0, "ticked")
    Fd.Tick("fish", FISH); eq(counts().fish[FISH], nil, "second shift-click clears a tick")
    counts().fish[FISH] = 4
    Fd.Tick("fish", FISH); eq(counts().fish[FISH], 4, "a real count stays")
    Fd.Tick("nonsense", FISH); Fd.Tick("fish", "x")
end

function T.test_sections_by_skill_75_150_225_above_and_pool_only_last()
    local Fd = load(false)
    local s = Fd.Sections("fish")
    eq(#s, 5)
    eq(s[1].key, "75"); eq(s[1].list[1][1], 6291); eq(s[1].list[2][1], 6303)
    eq(s[2].key, "150"); eq(#s[2].list, 0)
    eq(s[3].key, "225"); eq(s[3].list[1][1], 13422)
    eq(s[4].key, "above"); eq(s[4].list[1][1], 8365)
    eq(s[5].key, "pool"); eq(s[5].list[1][1], 13754)
end

function T.test_progress_had_over_total()
    local Fd = load(false)
    Fd.Tick("herb", 2447)
    local h, n = Fd.Progress("herb"); eq(h, 1); eq(n, 2)
    local h2, n2 = Fd.Progress("fish"); eq(h2, 0); eq(n2, 5)
end

function T.test_listing_works_with_counting_off_and_no_pack()
    local Fd = load(false)
    eq(#Fd.Sections("dish")[1].list, 1); eq(#Fd.Sections("dish")[2].list, 1)
    local save = DATA; DATA = {}
    local Fd2 = load(false)
    local ok, err = pcall(function() eq(#Fd2.Sections("fish")[1].list, 0); local _, n = Fd2.Progress("fish"); eq(n, 0) end)
    DATA = save; assert(ok, err)
end

function T.test_rows_flat_with_heads_counts_and_skipped_empty_sections()
    local Fd = load(false)
    Fd.Tick("fish", 6303); counts().fish[13422] = 7
    local r = Fd.Rows("fish")
    eq(r[1].head, "75"); eq(r[1].n, 2); eq(r[1].had, 1)
    eq(r[2].id, 6291); eq(r[2].count, nil); eq(r[3].id, 6303); eq(r[3].count, 0)
    eq(r[4].head, "225", "the empty 150 section is left out"); eq(r[5].count, 7)
    eq(r[#r - 1].head, "pool"); eq(r[#r].pool, true)
end

function T.test_john_tools_counts_only()
    local Fd = load(true)
    local reg = {}
    _G.TorporSim.Tools = { Register = function(n, d) reg[n] = d end }
    assert(loadfile(dir .. "/../TorporSim/Field.lua"))("TorporSim", _G.TorporSim)
    assert(reg["field.summary"] and reg["field.summary"].kind == "read")
    local r = reg["field.summary"].run()
    eq(r.fish.n, 5); eq(r.count, true); assert(r.fish.had == 0)
end

function T.test_fish_from_creature_in_channel_window_not_a_catch()
    local Fd, fire = load(true); _G.IsFishingLoot = nil; Fd.Apply()
    W.slots = { slot(FISH) }
    fire("UNIT_SPELLCAST_CHANNEL_STOP", "player"); W.t = W.t + 1
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    assert(not counts() or not (counts().fish or {})[FISH], "a mob's fish is not a catch")
end

function T.test_is_fishing_loot_false_ignores_channel_window_so_herb_node_counts()
    local Fd, fire = load(true); Fd.Apply()
    W.fishing = false; W.slots = { slot(HERB, 1, NODE) }
    fire("UNIT_SPELLCAST_CHANNEL_STOP", "player"); W.t = W.t + 1
    fire("LOOT_OPENED"); fire("LOOT_SLOT_CLEARED", 1)
    eq(counts().herb[HERB], 1)
end

function T.test_herbs_fall_back_to_farms_rows_in_lists()
    local save = DATA; DATA = {}
    local Fd = load(false)
    _G.TorporSim.Farms = { Data = function() return { rows = { { "h", "Peacebloom", "Elwynn", 1, 1, 9, { { 2447, 100, 1 } }, "" }, { "m", "x", "y", 1, 1, 1, { { 5, 1, 1 } }, "" } } } end }
    local ok, err = pcall(function()
        eq(#Fd.Sections("herb")[1].list, 1); local h, n = Fd.Progress("herb"); eq(n, 1)
        eq(Fd.Rows("herb")[2].id, 2447); eq(Fd.Tick("herb", 2447), 0)
    end)
    DATA = save; assert(ok, err)
end

function T.test_tools_register_in_toc_order()
    local toc = io.open(dir .. "/../TorporSim/TorporSim.toc"):read("*a")
    local ti, fi = toc:find("\nTools.lua"), toc:find("\nField.lua")
    assert(ti and fi and ti < fi, "Tools.lua loads before Field.lua")
end

function T.test_tick_only_known_ids()
    local Fd = load(false)
    eq(Fd.Tick("fish", 123456789), nil); assert(not counts() or not counts().fish[123456789], "unknown id never stored")
    eq(Fd.Tick("herb", 3820), 0)
end

function T.test_settings_change_unregisters_events()
    local Fd, _, frames, subs = load(true); Fd.Apply()
    assert(subs.OPTIONS, "re-applies on the OPTIONS event")
    _G.TorporSimDB.settings.fieldCount = false; subs.OPTIONS()
    for _, f in ipairs(frames) do assert(next(f.ev) == nil, "unregistered after the setting went off") end
end

function T.test_field_counts_are_owner_only()
    _G.TorporSim = nil
    assert(loadfile(dir .. "/../TorporSim/Alts.lua"))("TorporSim", { On = function() end })
    local ns = _G.TorporSim
    local found
    for _, k in ipairs(ns.Alts and ns.Alts.PRIVATE or {}) do if k == "field" then found = true end end
    assert(found, "field is listed in Alts.PRIVATE")
end

return T
