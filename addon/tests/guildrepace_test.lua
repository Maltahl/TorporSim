-- Reputation race + class war on the addon's Rep race page (F101 parity with aggro's site/guild rep-race.js and server/rep-race.js):
-- the signed sync update of kind "rep" carries flat standing rows ("who:tier:value:max:standing"), Updates stores it under kind "rep",
-- and GuildData.RepRaceModel renders faction sections of progress cards plus a class-war section. Pure data: fake payloads only.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function send(ns, payload)
    local frames = assert(ns.Codec.Frames("U", ns.Codec.NewId(), payload))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
end

-- the server's flat shape: cut() drops objects 4 levels deep, so each standing is one string inside its faction row
local function rep()
    return { contributors = 5, min = 5,
        race = { { faction = "Darnassus", e = { "Cera:2:1999:6000:", "Dorn:1:500:3000:" } },
            { faction = "Stormwind", e = { "Torpor:7:21000:21000:Exalted", "Bobby:3:5725:12000:Honored" } } },
        classWar = { { class = "mage", members = 2, exalted = 2, factions = 4 } } }
end

function T.test_rep_update_is_accepted_and_stored()
    local ns = F.setup()
    eq(ns.Updates.Get("rep"), nil, "nothing before any update")
    send(ns, F.signed({ v = 1, id = "r1", ts = F.NOW - 5, kind = "rep", d = rep() }))
    local u = ns.Updates.Get("rep")
    assert(u and u.d and u.d.contributors == 5, "the rep update is stored under its kind")
    eq(u.d.race[2].faction, "Stormwind")
    send(ns, F.signed({ v = 1, id = "r2", ts = F.NOW - 4, kind = "nosuchkind", d = rep() }))
    eq(ns.Updates.Get("nosuchkind"), nil, "kinds outside U.KINDS stay out")
end

function T.test_rep_race_page_lists_factions_and_class_war()
    local ns = F.setup()
    send(ns, F.signed({ v = 1, id = "r1", ts = F.NOW - 5, kind = "rep", d = rep() }))
    local u = ns.Updates.Get("rep")
    local GD = F.Mock.load("Json", "Settings", "Updates", "GuildData").GD
    local m = GD.RepRaceModel(u.d)
    eq(m.btns and #m.btns or 0, 0, "no Week/Month buttons on this page")
    local secs, i = {}, 0
    for _, r in ipairs(m.rows) do if r.k == "sec" then secs[#secs + 1] = r.name end end
    eq(table.concat(secs, ","), "Reputation race,Darnassus,Stormwind,Class war", "faction sections in the server's order, then class war")
    assert(m.rows[1].sub:find("5 contributors", 1, true), m.rows[1].sub)
    local byName = {}
    for _, r in ipairs(m.rows) do if r.k == "chal" then byName[r.name] = r end end
    local t = byName["Torpor"]
    assert(t, "a standing card per row")
    eq(t.have, 21000); eq(t.need, 21000); eq(t.done, true); eq(t.state, "done"); eq(t.sub, "Exalted")
    local b = byName["Bobby"]
    eq(b.have, 5725); eq(b.need, 12000); eq(b.done, false); eq(b.state, "active"); eq(b.sub, "Honored")
    local c = byName["Cera"]
    eq(c.sub, "Unfriendly", "an empty standing falls back to the tier name")
    local mage = byName["Mage"]
    assert(mage, "class war card")
    eq(mage.have, 2); eq(mage.need, 2); eq(mage.done, true)
    assert(mage.sub:find("2 members", 1, true) and mage.sub:find("2 exalted", 1, true), mage.sub)
    -- nothing synced: an empty page with a hint, never a crash
    local e = GD.RepRaceModel(nil)
    eq(#e.rows, 0); assert(e.head and #e.head > 0, "empty page says why")
    -- garbage rows are skipped, out-of-range tiers are clamped
    local g = GD.RepRaceModel({ contributors = 5, min = 5, race = { { faction = "X", e = { "junk", "Zed:9:1:2:Exalted" } } } })
    local n = 0
    for _, r in ipairs(g.rows) do if r.k == "chal" then n = n + 1; eq(r.done, true, "tier 9 clamps to exalted"); eq(r.name, "Zed") end end
    eq(n, 1, "the malformed row is dropped")
end

function T.test_rep_race_page_dispatches_from_the_tab_model()
    local ns = F.setup()
    local GDns = F.Mock.load("Json", "Settings", "Ed25519", "Crypto", "Codec", "Comm", "Consent", "SiteKey", "Import", "Updates", "GuildData")
    GDns.SiteKeys[1] = { fp = F.fp, pk = GDns.Ed25519.ToHex(F.pk) } -- the fixture key, as F.setup registers it on its own ns
    GDns.Comm.RefreshRoster() -- this instance has its own roster table
    _G.TorporSimDB = {} -- saved variables the update stores into; reset before, not after, the send
    send(GDns, F.signed({ v = 1, id = "r1", ts = F.NOW - 5, kind = "rep", d = rep() }))
    _G.TorporSimGuildData = { meta = {} }
    local m = GDns.GD.Model("repace", 1797249600)
    assert(m and m.rows and #m.rows > 0, "the Rep race tab renders the synced race")
    eq(m.rows[1].name, "Reputation race")
    _G.TorporSimDB = nil
    _G.TorporSimGuildData = nil
end

return T