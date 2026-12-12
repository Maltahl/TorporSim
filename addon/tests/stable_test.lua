-- ClassHelp.lua stable ledger (F386, spec blackthornes-pets.md s4.2): every owned pet, per character, read-only on the pet card.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function load(...)
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local ns = Mock.load(...)
    ns.CharKey = ns.CharKey or function() return "Me Surname-R" end
    return ns
end
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end return n end

function T.test_key_is_slot_family_name()
    local St = load("ClassHelp").ClassHelp.Stable
    eq(St.Key(3, "Wolf", "Fang"), "3:Wolf:Fang")
    eq(St.Key(nil, "Wolf", "Fang"), nil, "no slot, no key")
end

function T.test_roster_slot_replaced_not_duplicated()
    local St = load("ClassHelp").ClassHelp.Stable
    local r = {}
    St.Put(r, { slot = 3, family = "Wolf", name = "Fang", level = 20, where = "stabled" }, 100)
    St.Put(r, { slot = 3, family = "Wolf", name = "Fang", level = 21, where = "stabled" }, 200)
    eq(count(r), 1, "same pet updates in place")
    eq(r["3:Wolf:Fang"].level, 21); eq(r["3:Wolf:Fang"].seen, 200)
    St.Put(r, { slot = 3, family = "Cat", name = "Mew", level = 5, where = "stabled" }, 300)
    eq(count(r), 1, "the slot's old pet (released) does not linger")
    assert(r["3:Cat:Mew"] and not r["3:Wolf:Fang"])
    St.Put(r, { slot = 4, family = "Cat", name = "Mew", level = 5, where = "stabled" }, 300)
    eq(count(r), 2, "same name in another slot is a second pet")
end

function T.test_put_ignores_secret_or_garbage_fields()
    local St = load("ClassHelp").ClassHelp.Stable
    local r = {}
    eq(St.Put(r, { slot = 1, family = nil, name = "X" }, 1), nil, "no family: not stored")
    eq(St.Put(r, "junk", 1), nil)
    St.Put(r, { slot = 1, family = "Boar", name = "Hog", level = "7x", loyalty = 5, diet = "meat", where = "bogus" }, 1)
    local e = r["1:Boar:Hog"]
    eq(e.level, nil, "bad level dropped"); eq(e.loyalty, nil); eq(e.diet, nil); eq(e.where, "stabled", "unknown where falls back")
end

function T.test_out_pet_update_keeps_stable_fields()
    local St = load("ClassHelp").ClassHelp.Stable
    local r = {}
    St.Put(r, { slot = 1, family = "Wolf", name = "Fang", level = 20, where = "out", icon = 123 }, 1)
    St.Put(r, { slot = 1, family = "Wolf", name = "Fang", level = 21, loyalty = "Bonded", speed = 1.5, diet = { "Meat" }, ranks = { [17253] = 2 }, where = "out" }, 2)
    local e = r["1:Wolf:Fang"]
    eq(e.icon, 123, "icon from the stable read survives the live update"); eq(e.loyalty, "Bonded"); eq(e.ranks[17253], 2); eq(e.diet[1], "Meat")
end

function T.test_capture_reads_stable_lists_and_marks_where()
    local ns = load("ClassHelp")
    local St = ns.ClassHelp.Stable
    _G.C_StableInfo = {
        GetActivePetList = function() return { { slot = 1, name = "Fang", level = 30, familyName = "Wolf", icon = 11 } } end,
        GetStabledPetList = function() return { { slot = 5, name = "Mew", level = 12, familyName = "Cat", icon = 12 }, { slot = 6, name = "Hog", level = 3, familyName = "Boar", icon = 13 } } end,
    }
    _G.UnitClass = function() return "X", "HUNTER" end
    eq(St.Capture(50), true)
    local rows = St.Rows()
    eq(#rows, 3)
    eq(rows[1].where, "with you", "active list first"); eq(rows[2].where, "stabled")
    eq(rows[1].icon, 11)
end

function T.test_capture_without_api_or_with_throwing_api_is_quiet()
    local St = load("ClassHelp").ClassHelp.Stable
    _G.C_StableInfo = nil
    eq(St.Capture(1), false, "no C_StableInfo: nothing, no error")
    _G.C_StableInfo = { GetActivePetList = function() error("boom") end, GetStabledPetList = function() return "x" end }
    eq(St.Capture(1), false)
    eq(#St.Rows(), 0)
end

function T.test_capture_removes_pets_no_longer_in_the_lists()
    local St = load("ClassHelp").ClassHelp.Stable
    local list = { { slot = 5, name = "Mew", level = 12, familyName = "Cat" }, { slot = 6, name = "Hog", level = 3, familyName = "Boar" } }
    _G.C_StableInfo = { GetActivePetList = function() return {} end, GetStabledPetList = function() return list end }
    St.Capture(1); eq(#St.Rows(), 2)
    list = { list[1] }
    St.Capture(2); eq(#St.Rows(), 1, "released or abandoned pet goes (a full read is authoritative)")
end

function T.test_capture_keeps_live_out_pet_row()
    local St = load("ClassHelp").ClassHelp.Stable
    _G.C_StableInfo = { GetActivePetList = function() return {} end, GetStabledPetList = function() return {} end }
    St.Put(St.Roster(), { slot = 1, family = "Wolf", name = "Fang", level = 20, where = "out" }, 1)
    St.Capture(2)
    eq(#St.Rows(), 1, "the pet that is out is not in the stable lists but stays on the ledger")
end

function T.test_rows_sorted_out_first_then_with_you_then_level()
    local St = load("ClassHelp").ClassHelp.Stable
    local r = St.Roster()
    St.Put(r, { slot = 6, family = "Boar", name = "A", level = 3, where = "stabled" }, 1)
    St.Put(r, { slot = 5, family = "Cat", name = "B", level = 40, where = "stabled" }, 1)
    St.Put(r, { slot = 2, family = "Bear", name = "C", level = 10, where = "with you" }, 1)
    St.Put(r, { slot = 1, family = "Wolf", name = "D", level = 1, where = "out" }, 1)
    local o = St.Rows()
    eq(o[1].name, "D"); eq(o[2].name, "C"); eq(o[3].name, "B"); eq(o[4].name, "A")
end

local CATALOG = { [17253] = { name = "Bite", ranks = { { rank = 1, level = 1 }, { rank = 2, level = 8 }, { rank = 3, level = 16 }, { rank = 4, level = 24 } } },
    [1] = { name = "Dash", ranks = { { rank = 1, level = 30 } } } }

function T.test_missing_ranks_by_pet_level()
    local St = load("ClassHelp").ClassHelp.Stable
    local m = St.Missing({ level = 18, ranks = { [17253] = 1 } }, CATALOG)
    eq(m.total, 5); eq(m.known, 1)
    eq(#m.list, 4)
    -- learnable now (rank 2 and 3), later (rank 4 at 24, Dash at 30)
    local by = {}
    for _, x in ipairs(m.list) do by[x.name .. x.rank] = x end
    eq(by.Bite2.state, "now"); eq(by.Bite3.state, "now"); eq(by.Bite4.state, "later"); eq(by.Bite4.level, 24); eq(by.Dash1.state, "later")
    eq(m.list[1].state, "now", "learnable first")
end

function T.test_missing_ranks_without_catalog_or_ranks_says_unknown()
    local St = load("ClassHelp").ClassHelp.Stable
    eq(St.Missing({ level = 18, ranks = { [17253] = 1 } }, nil), nil, "no rank data: no guess")
    eq(St.Missing({ level = 18 }, CATALOG), nil, "ranks never read for this pet (stabled, not yet seen out): not marked missing")
    local m = St.Missing({ level = 40, ranks = { [17253] = 4, [1] = 1 } }, CATALOG)
    eq(m.total, 5); eq(m.known, 5); eq(#m.list, 0)
end

function T.test_ledger_lines_show_all_columns_without_missing_glyphs()
    local St = load("ClassHelp").ClassHelp.Stable
    local line = St.Line({ name = "Fang", family = "Wolf", level = 30, loyalty = "Bonded", diet = { "Meat", "Fish" }, speed = 1.5, where = "stabled", ranks = { [17253] = 2, [1] = 1 } })
    for _, s in ipairs({ "Fang", "Wolf", "30", "Bonded", "Meat", "1.5", "stabled", "2 ranks" }) do assert(line:find(s, 1, true), s .. " in: " .. line) end
    assert(not line:find("\226"), "no non-ASCII glyphs the font lacks")
    local bare = St.Line({ name = "Hog", family = "Boar", level = 3, where = "stabled" })
    assert(bare:find("Hog") and not bare:find("nil"), bare)
end

function T.test_live_pet_writes_roster_on_capture_out()
    local ns = load("ClassHelp")
    local St = ns.ClassHelp.Stable
    _G.UnitExists = function() return true end
    _G.UnitName = function() return "Fang" end
    _G.UnitLevel = function() return 31 end
    _G.UnitCreatureFamily = function() return "Wolf" end
    _G.C_PetInfo = { GetPetLoyalty = function() return "Bonded" end, GetPetFoodTypes = function() return { "Meat" } end }
    _G.UnitAttackSpeed = function() return 1.5 end
    St.Put(St.Roster(), { slot = 1, family = "Wolf", name = "Fang", level = 30, where = "with you", icon = 9 }, 1)
    eq(St.CaptureOut(5), true)
    local e = St.Roster()["1:Wolf:Fang"]
    eq(e.level, 31); eq(e.where, "out"); eq(e.loyalty, "Bonded"); eq(e.speed, 1.5); eq(e.icon, 9)
    eq(count(St.Roster()), 1, "matched the active slot, no duplicate")
end

function T.test_data_is_per_character_and_local()
    local ns = load("ClassHelp")
    local St = ns.ClassHelp.Stable
    ns.CharKey = function() return "Me Surname-R" end
    St.Put(St.Roster(), { slot = 1, family = "Wolf", name = "Fang", level = 1, where = "out" }, 1)
    assert(_G.TorporSimDB.chars["Me Surname-R"].pets.roster["1:Wolf:Fang"], "spec shape TorporSimDB.chars[me].pets.roster")
end

function T.test_tools_private_no_pet_or_alt_names()
    local ns = load("ClassHelp", "Tools")
    _G.UnitClass = function() return "X", "HUNTER" end
    ns.ClassHelp.Pet.RegisterTools()
    local TL = ns.Tools
    eq(TL.reg["stable.status"].kind, "read"); eq(TL.reg["stable.missing"].kind, "read")
    local St = ns.ClassHelp.Stable
    St.Put(St.Roster(), { slot = 1, family = "Wolf", name = "SecretFang", level = 30, loyalty = "Bonded", where = "stabled", ranks = { [17253] = 1 } }, 1)
    St.Put(St.Roster(), { slot = 2, family = "Cat", name = "Mew", level = 12, where = "stabled" }, 1)
    local r = TL.Call("stable.status", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.total, 2); eq(r.r.stabled, 2)
    local function dump(t, acc) acc = acc or {}; for k, v in pairs(t) do acc[#acc + 1] = tostring(k); if type(v) == "table" then dump(v, acc) else acc[#acc + 1] = tostring(v) end end return table.concat(acc, " ") end
    assert(not dump(r.r):find("SecretFang") and not dump(r.r):find("Mew"), "pet names stay on this machine")
    local m = TL.Call("stable.missing", {})
    assert(m.ok, tostring(m.err))
    eq(m.r.catalog, false, "no rank data pack on this build: says so instead of guessing")
end

local function stub()
    local f = {}
    return setmetatable(f, { __index = function(t, k)
        if k == "RegisterEvent" then return function(self) self.n = (rawget(self, "n") or 0) + 1 end end
        if not k:find("^%u") then return nil end
        return function(self, ...) if k:find("^Create") then return stub() end end
    end })
end

function T.test_pane_rows_icons_and_click_for_missing_ranks()
    local ns = load("ClassHelp")
    local St = ns.ClassHelp.Stable
    _G.CreateFrame = function() return stub() end
    _G.PetStableFrame = stub()
    _G.UnitClass = function() return "X", "HUNTER" end
    eq(St.AttachPane(), true)
    assert(St.pane, "pane frame")
    eq(St.AttachPane(), false, "attached once")
    St.Put(St.Roster(), { slot = 5, family = "Cat", name = "Mew", level = 12, icon = 77, where = "stabled", ranks = { [17253] = 1 } }, 1)
    St.Refresh()
    eq(#St.pane.rows, 1); eq(St.pane.rows[1].key, "5:Cat:Mew")
    ns.PetSkills = { catalog = CATALOG }
    St.selected = "5:Cat:Mew"
    St.Refresh()
    local txt
    St.pane.foot.SetText = function(_, t) txt = t end
    St.Refresh()
    assert(txt and txt:find("1 of 5") and txt:find("Bite 2: learn now"), tostring(txt))
end

function T.test_events_register_and_stable_events_capture_for_hunters_only()
    local ns = load("ClassHelp")
    _G.CreateFrame = function() return stub() end
    _G.UnitClass = function() return "X", "HUNTER" end
    ns.ClassHelp.Pet.Apply()
    local ev = ns.ClassHelp.Pet.events
    assert(ev.n >= 8, "stable events registered too: " .. tostring(ev.n))
    local St = ns.ClassHelp.Stable
    _G.C_StableInfo = { GetActivePetList = function() return {} end, GetStabledPetList = function() return { { slot = 5, name = "Mew", level = 1, familyName = "Cat" } } end }
    St.OnEvent("PET_STABLE_SHOW")
    eq(#St.Rows(), 1)
    _G.UnitClass = function() return "X", "MAGE" end
    _G.C_StableInfo = { GetActivePetList = function() return {} end, GetStabledPetList = function() return {} end }
    St.OnEvent("PET_STABLE_SHOW")
    eq(#St.Rows(), 1, "other classes never touch the ledger")
end

function T.test_card_text_appends_ledger_as_last_seen()
    local ns = load("ClassHelp")
    local St, P = ns.ClassHelp.Stable, ns.ClassHelp.Pet
    assert(not P.CardText():find("All pets"), "empty ledger adds nothing")
    St.Put(St.Roster(), { slot = 5, family = "Cat", name = "Mew", level = 12, where = "stabled" }, 1)
    local t = P.CardText()
    assert(t:find("All pets %(as last seen") and t:find("Mew"), t)
end

function T.test_secret_values_do_not_error_in_okstr_oknum()
    local St = load("ClassHelp").ClassHelp.Stable
    local sec = setmetatable({}, { __len = function() error("secret len") end, __eq = function() error("secret eq") end })
    _G.issecretvalue = function(v) return v == sec or rawequal(v, sec) end
    local r = {}
    local ok = pcall(St.Put, r, { slot = 1, family = sec, name = "X", level = sec }, 1)
    assert(ok, "secret family must not throw")
    ok = pcall(St.Put, r, { slot = 1, family = "Wolf", name = "X", level = sec, loyalty = sec, speed = sec }, 1)
    assert(ok, "secret level must not throw")
    eq(r["1:Wolf:X"].level, nil)
    _G.issecretvalue = nil
end

function T.test_capture_with_both_lists_empty_does_not_wipe()
    local St = load("ClassHelp").ClassHelp.Stable
    St.Put(St.Roster(), { slot = 5, family = "Cat", name = "Mew", level = 1, where = "stabled" }, 1)
    _G.C_StableInfo = { GetActivePetList = function() return {} end, GetStabledPetList = function() return {} end }
    eq(St.Capture(2), false, "nothing read: stable not loaded yet")
    eq(#St.Rows(), 1)
end

function T.test_capture_overlapping_slots_keeps_both()
    local St = load("ClassHelp").ClassHelp.Stable
    _G.C_StableInfo = {
        GetActivePetList = function() return { { slot = 1, name = "Fang", level = 9, familyName = "Wolf" } } end,
        GetStabledPetList = function() return { { slot = 1, name = "Mew", level = 3, familyName = "Cat" } } end }
    eq(St.Capture(1), true)
    eq(#St.Rows(), 2, "active and stabled lists may reuse slot numbers")
end

function T.test_roster_capped_and_no_row_without_char_key()
    local ns = load("ClassHelp")
    local St = ns.ClassHelp.Stable
    for i = 1, 230 do St.Put(St.Roster(), { slot = i, family = "Cat", name = "P" .. i, level = 1, where = "stabled" }, i) end
    assert(#St.Rows() <= 200, "cap " .. #St.Rows())
    assert(St.Roster()["230:Cat:P230"] and not St.Roster()["1:Cat:P1"], "oldest dropped")
    ns.CharKey = function() return nil end
    _G.TorporSimDB.chars = nil
    eq(St.Roster(), nil, "no key, no roster")
    eq(St.Capture(1), false); eq(St.CaptureOut(1), false)
    eq(_G.TorporSimDB.chars == nil or _G.TorporSimDB.chars["?"] == nil, true)
end

function T.test_only_hunters_get_pane_and_tools_and_card_is_capped()
    local ns = load("ClassHelp", "Tools")
    local St = ns.ClassHelp.Stable
    _G.PetStableFrame = {}
    _G.UnitClass = function() return "X", "MAGE" end
    eq(St.AttachPane(), false)
    ns.ClassHelp.Pet.RegisterTools()
    eq(ns.Tools.reg["stable.status"], nil)
    for i = 1, 12 do St.Put(St.Roster(), { slot = i, family = "Cat", name = "P" .. i, level = i, where = "stabled" }, 1) end
    local l = St.CardLines()
    eq(#l, 10, "title + 8 + more line")
    assert(l[#l]:find("%+4 more"), l[#l])
end

return T
