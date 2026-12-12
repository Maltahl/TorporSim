-- Import.lua TS1 (F072): signed pasted payloads apply without /reload (waypoints, shopping, SRs, gear presets, order claims); the unsigned
-- "farm" kind is counts only, previewed, idempotent by hash, backed out exactly; CSV cells that start = + - @ are neutralised.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function setup()
    local ns = F.setup()
    ns.Ed25519.after = function(fn) fn() end -- the slices run at once
    return ns
end
-- a TS1 paste: signed with the test key under the TS1 domain (or another domain / key)
local function ts1(ns, m, o)
    o = o or {}
    local json = o.json or ns.Json.encode(m)
    local sig = ns.Ed25519.Sign(o.seed or F.seed, (o.domain or ns.TS1.DOMAIN) .. (o.signed or json), F.pk)
    return "TS1:" .. (o.fp or F.fp) .. "." .. ns.Ed25519.ToB64(sig) .. "." .. ns.Ed25519.ToB64(json)
end
local function msg(kind, d, id, ts) return { v = 1, id = id or ("m-" .. kind), ts = ts or F.NOW - 60, kind = kind, d = d } end

function T.test_signed_shopping_applies_without_reload_and_only_once()
    local ns = setup()
    local lines, added = {}, 0
    ns.Shop = { Lines = function() return lines end, Add = function(l, id, q, src) added = added + 1; l[#l + 1] = { id = id, need = q, src = src }; return l[#l] end }
    local s = ts1(ns, msg("shopping", { items = { { 2589, 20 }, { 2592, 5 }, { "x", 3 }, { 7, 0 }, { 8, 1e9 } } }))
    local ok, m = ns.ImportPlan(s)
    assert(ok, m); eq(#lines, 2, "bad rows are dropped"); eq(lines[1].src, "manual")
    local ok2, m2 = ns.ImportPlan(s)
    eq(ok2, false); eq(m2, "Already applied"); eq(#lines, 2, "a replayed paste adds nothing")
end

function T.test_forged_wrong_domain_unknown_key_and_tampered_are_refused()
    local ns = setup()
    local n = 0
    ns.Shop = { Lines = function() return {} end, Add = function() n = n + 1; return {} end }
    local d = { items = { { 1, 1 } } }
    local function refused(s, why) local ok, m = ns.ImportPlan(s); eq(ok, false, why); eq(n, 0, why .. ": nothing applied"); return m end
    refused(ts1(ns, msg("shopping", d, "a"), { domain = "TSIM-UPD1\n" }), "a site update signature is not a paste signature")
    refused(ts1(ns, msg("shopping", d, "b"), { seed = string.rep("\1", 32) }), "wrong key")
    refused(ts1(ns, msg("shopping", d, "c"), { fp = "0123456789abcdef" }), "unknown fingerprint")
    local m = ns.Json.encode(msg("shopping", d, "d"))
    refused(ts1(ns, nil, { json = m:gsub('"qty"', '"qty"'):gsub("1%]", "9]"), signed = m }), "tampered json")
    -- a farm string can not carry a signed kind, and a signed kind can not skip the signature through the farm door
    local fake = ns.PackString("TS1-FARM", ns.Json.encode(msg("shopping", d, "e")))
    eq((ns.ImportPlan(fake)), false); eq(n, 0)
    F.combat = true
    refused(ts1(ns, msg("shopping", d, "f")), "in combat")
end

function T.test_old_future_and_bad_kind_refused()
    local ns = setup()
    ns.Shop = { Lines = function() return {} end, Add = function() return {} end }
    local d = { items = { { 1, 1 } } }
    eq((ns.ImportPlan(ts1(ns, msg("shopping", d, "old", F.NOW - 40 * 86400)))), false)
    eq((ns.ImportPlan(ts1(ns, msg("shopping", d, "fut", F.NOW + 5 * 86400)))), false)
    eq((ns.ImportPlan(ts1(ns, msg("farm", d, "k")))), false)
    eq((ns.ImportPlan(ts1(ns, msg("shopping", d, "bad id!")))), false)
end

function T.test_waypoints_srs_gear_orders_apply_bounded()
    local ns = setup()
    local pts
    ns.Marks = { Set = function(p) pts = p; return #p end }
    local pp = {}
    for i = 1, 40 do pp[i] = { zone = "Elwynn|cffff0000 Forest|r", x = 40, y = 50, label = "|Hitem:1|h[X]|h" .. i } end
    pp[41] = { zone = "Z", x = 101, y = 1 }
    assert(ns.ImportPlan(ts1(ns, msg("waypoints", { points = pp }, "w1"))))
    eq(#pts, 24, "capped"); eq(pts[1].zone, "Elwynn Forest"); assert(not pts[1].label:find("|", 1, true), pts[1].label)
    local srs = {}
    for i = 1, 60 do srs[i] = { "P" .. i, 1000 + i } end
    assert(ns.ImportPlan(ts1(ns, msg("srs", { raid = "Karazhan", list = srs }, "s1"))))
    eq(#TorporSimDB.ts1.srs[1].list, 40)
    for i = 2, 6 do assert(ns.ImportPlan(ts1(ns, msg("srs", { raid = "R" .. i, list = { { "A", 5 } } }, "s" .. i)))) end
    eq(#TorporSimDB.ts1.srs, 3, "newest three raids")
    local sets = {}
    ns.GearSets = { All = function() return sets end }
    assert(ns.ImportPlan(ts1(ns, msg("gear", { sets = { { name = "Tank", spec = "Prot", items = { ["1"] = 100, ["99"] = 5, ["5"] = 200 } } } }, "g1"))))
    eq(sets[1].items[1], 100); eq(sets[1].items[5], 200); eq(sets[1].items[99], nil)
    assert(ns.ImportPlan(ts1(ns, msg("gear", { sets = { { name = "Tank", spec = "Prot", items = { ["1"] = 101 } } } }, "g2"))))
    eq(#sets, 1, "same name and spec replaces"); eq(sets[1].items[1], 101)
    TorporSimCharDB = { orders = { ["77"] = { lines = {}, claims = {} } } }
    assert(ns.ImportPlan(ts1(ns, msg("orders", { orderId = 77, claims = { { from = "Bob", itemId = 5, qty = 2, copperEach = 100 }, { from = "", itemId = 5, qty = 1 } } }, "o1"))))
    eq(#TorporSimCharDB.orders["77"].claims, 1)
    local ok, m = ns.ImportPlan(ts1(ns, msg("orders", { orderId = 78, claims = { { from = "Bob", itemId = 5, qty = 2 } } }, "o2")))
    eq(ok, false); assert(m:find("not loaded"), m)
end

function T.test_seen_ids_are_bounded()
    local ns = setup()
    ns.Shop = { Lines = function() return {} end, Add = function() return {} end }
    for i = 1, 80 do assert(ns.ImportPlan(ts1(ns, msg("shopping", { items = { { 1, 1 } } }, "id" .. i, F.NOW - 1000 + i)))) end
    local n = 0
    for _ in pairs(TorporSimDB.ts1.seen) do n = n + 1 end
    eq(n, 64)
end

local function farm(ns, m) return ns.PackString("TS1-FARM", ns.Json.encode({ v = 1, kind = "farm", d = { m = m } })) end

function T.test_farm_preview_then_apply_idempotent_and_exact_remove()
    local ns = setup()
    TorporSimDB = { farmLoot = { Boar = { k = 5, c = 300, i = { [100] = 2 } } } }
    local s = farm(ns, { Boar = { k = 10, i = { ["100"] = 3, ["200"] = 4 } }, ["Wolf|cffff0000X|r"] = { k = 7, i = {} } })
    local ok, m = ns.ImportPlan(s)
    assert(ok and m:find("Preview: 2 mob%(s%), 17 kill%(s%), 7 item%(s%)"), m)
    eq(TorporSimDB.farmLoot.Boar.k, 5, "preview changes nothing")
    ok, m = ns.ImportPlan(s)
    assert(ok and m:find("Added 2 mob"), m)
    -- imported counts never enter the own record (OWN_MIN, OwnValue, guild share read farmLoot)
    eq(TorporSimDB.farmLoot.Boar.k, 5); eq(TorporSimDB.farmLoot.Boar.i[200], nil); eq(TorporSimDB.farmLoot.WolfX, nil)
    local k, items = ns.TS1.ImportedOf("Boar"); eq(k, 10); eq(items[200], 4)
    eq((ns.TS1.ImportedOf("WolfX")), 7)
    ok, m = ns.ImportPlan(s)
    eq(ok, false); assert(m:find("Already imported"), m); eq((ns.TS1.ImportedOf("Boar")), 10, "same text twice adds nothing")
    TorporSimDB.farmLoot.Boar.k = 6 -- own loot meanwhile
    local imp = ns.TS1.FarmImports(); eq(#imp, 1)
    assert(ns.TS1.RemoveFarm(imp[1].hash:sub(1, 6)))
    eq(TorporSimDB.farmLoot.Boar.k, 6); eq(TorporSimDB.farmLoot.Boar.i[100], 2); eq(TorporSimDB.farmLoot.Boar.c, 300)
    eq(ns.TS1.ImportedOf("Boar"), nil); eq(#ns.TS1.FarmImports(), 0)
    ok = ns.TS1.RemoveFarm("nope"); eq(ok, false)
    assert(ns.ImportPlan(s)); assert(ns.ImportPlan(s))
end

function T.test_farm_huge_counts_stay_out_of_own_data_and_message_has_no_overflow()
    local ns = setup()
    TorporSimDB = { farmLoot = { Boar = { k = 1, c = 0, i = {} } } }
    local m = {}
    for i = 1, 200 do m["M" .. i] = { k = 1000000, i = { ["1"] = 1000000 } } end
    local s = farm(ns, m)
    local _, msg = ns.ImportPlan(s)
    assert(msg:find("200 mob%(s%), 200000000 kill%(s%)"), msg)
    ns.ImportPlan(s)
    eq(TorporSimDB.farmLoot.Boar.k, 1); eq(TorporSimDB.farmLoot.M1, nil, "no mob record from an import")
    local n = 0
    for _ in pairs(TorporSimDB.farmLoot) do n = n + 1 end
    eq(n, 1)
end

function T.test_farm_bounds_and_damaged_strings()
    local ns = setup()
    TorporSimDB = {}
    local big = {}
    for i = 1, 300 do big["Mob" .. string.format("%03d", i)] = { k = 1e12, i = { ["1"] = 1e12 } } end
    assert(ns.ImportPlan(farm(ns, big))); assert(ns.ImportPlan(farm(ns, big)))
    local n = 0
    for _, e in pairs(TorporSimDB.farmImports[ns.TS1.FarmImports()[1].hash].m) do n = n + 1; assert(e.k <= 1000000 and e.i[1] <= 1000000) end
    eq(n, 200, "mob cap")
    eq((ns.ImportPlan("TS1-FARM:abc.00000000")), false)
    eq((ns.ImportPlan(ns.PackString("TS1-FARM", "{\"v\":1}"))), false)
    for i = 1, 12 do ns.ImportPlan(farm(ns, { ["M" .. i] = { k = i } })); ns.ImportPlan(farm(ns, { ["M" .. i] = { k = i } })) end
    assert(#ns.TS1.FarmImports() <= 10)
end

function T.test_combat_after_verify_defers_without_applying()
    local ns = setup()
    local n = 0
    ns.Shop = { Lines = function() return {} end, Add = function() n = n + 1; return {} end }
    local s = ts1(ns, msg("shopping", { items = { { 1, 1 } } }, "late"))
    local real = ns.Ed25519.Verify
    ns.Ed25519.Verify = function(...) F.combat = true; return real(...) end -- combat starts while the signature is checked
    local ok = ns.ImportPlan(s); eq(ok, false); eq(n, 0)
    F.combat = false; ns.Ed25519.Verify = real
    assert(ns.ImportPlan(s)); eq(n, 1, "not remembered as seen")
end

function T.test_csv_cells_are_neutralised()
    local ns = setup()
    local C = ns.TS1.CsvCell
    eq(C("=1+1"), "'=1+1"); eq(C("+SUM(A1)"), "'+SUM(A1)"); eq(C("-2"), "'-2"); eq(C("@cmd"), "'@cmd")
    eq(C("Boar"), "Boar"); eq(C('a,"b"'), '"a,""b"""')
    local csv = ns.TS1.FarmCsv({ ["=evil()"] = { k = 2, c = 5, i = { [10] = 3 } }, Hidden = { k = 1, i = {} }, Boar = { k = 1, c = 0, i = {} } }, { Hidden = true })
    assert(csv:find("'=evil%(%),2,5,10,3"), csv); assert(not csv:find("Hidden")); assert(csv:find("Boar,1,0,,"))
    assert(csv:sub(1, 25) == "mob,kills,copper,item,qty")
end

function T.test_john_tools_for_ts1()
    local ns = setup()
    local chunk = assert(loadfile(F.Mock.addon_dir .. "/Tools.lua")); chunk("TorporSim", ns)
    local TL = ns.Tools
    TorporSimDB = {}
    for _, n in ipairs({ "import.status", "import.farm_apply", "import.farm_remove", "import.farm_list", "import.farm_csv" }) do assert(TL.reg[n], n) end
    eq(TL.reg["import.farm_apply"].kind, "prepare"); eq(TL.reg["import.farm_remove"].kind, "prepare")
    local s = farm(ns, { Boar = { k = 3, i = {} } })
    assert(ns.ImportPlan(s))
    local r = TL.Call("import.status"); assert(r.ok and r.r.pending.kills == 3, "status")
    r = TL.Call("import.farm_apply"); assert(r.ok); eq(#ns.TS1.FarmImports(), 0, "John only prepares the button")
    assert(TL.Click(1)); eq((ns.TS1.ImportedOf("Boar")), 3)
    r = TL.Call("import.farm_list"); eq(#r.r, 1)
    local h = r.r[1].h
    assert(TL.Call("import.farm_remove", { hash = h }).ok); eq((ns.TS1.ImportedOf("Boar")), 3, "not removed until the click")
    assert(TL.Click(1)); eq(ns.TS1.ImportedOf("Boar"), nil)
    assert(TL.Call("import.farm_csv").ok)
    F.combat = true
    eq(TL.Call("import.farm_csv").ok, false, "an action never runs in combat")
end

return F.wrap(T)
