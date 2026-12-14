-- Guild Yearbook on the addon's Yearbook page (F101 parity with aggro's site/guild week.js yearbook section and server/yearbook.js):
-- the signed sync update of kind "yearbook" carries the kept milestones (level60, firstkill, raidclear, loot), Updates stores it under
-- kind "yearbook", and GuildData.YearbookModel renders one section per milestone kind. Pure data: fake payloads only.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function send(ns, payload)
    local frames = assert(ns.Codec.Frames("U", ns.Codec.NewId(), payload))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
end

-- the server's shape: one object per kept milestone, newest first, name capped at 200 chars server-side
local function yb()
    return { rows = {
        { at = 1797249600, kind = "level60", detail = "60", name = "Torpor" },
        { at = 1797163200, kind = "firstkill", detail = "Lucifron · Molten Core", name = "Torpor, Bobby" },
        { at = 1797076800, kind = "raidclear", detail = "Molten Core", name = "" },
        { at = 1796990400, kind = "loot", detail = "19019:41", name = "Bobby" },
        { at = 1796904000, kind = "weird", detail = "x", name = "Zed" } } }
end

function T.test_yearbook_update_is_accepted_and_stored()
    local ns = F.setup()
    eq(ns.Updates.Get("yearbook"), nil, "nothing before any update")
    send(ns, F.signed({ v = 1, id = "y1", ts = F.NOW - 5, kind = "yearbook", d = yb() }))
    local u = ns.Updates.Get("yearbook")
    assert(u and u.d and u.d.rows and #u.d.rows == 5, "the yearbook update is stored under its kind")
end

function T.test_yearbook_page_lists_kept_milestones()
    local ns = F.setup()
    send(ns, F.signed({ v = 1, id = "y1", ts = F.NOW - 5, kind = "yearbook", d = yb() }))
    local u = ns.Updates.Get("yearbook")
    local GD = F.Mock.load("Json", "Settings", "Updates", "GuildData").GD
    local m = GD.YearbookModel(u.d)
    eq(m.btns and #m.btns or 0, 0, "no Week/Month buttons on this page")
    local secs, i = {}, 0
    for _, r in ipairs(m.rows) do if r.k == "sec" then secs[#secs + 1] = r.name end end
    eq(table.concat(secs, ","), "Yearbook,Level 60,First kills,Raid clears,Loot awards", "one section per milestone kind, unknown kinds skipped")
    assert(m.rows[1].sub:find("4 milestones", 1, true), m.rows[1].sub)
    local byName = {}
    for _, r in ipairs(m.rows) do if r.k == "chal" then byName[r.name] = r end end
    local t = byName["Torpor"]
    assert(t, "a card per milestone")
    eq(t.done, true); eq(t.state, "done"); eq(t.val, "Lv 60")
    assert(t.sub:find("Dec", 1, true), "the date travels: " .. tostring(t.sub))
    local fk = byName["Lucifron · Molten Core"]
    assert(fk and fk.sub == "Torpor, Bobby", "the co-killers travel: " .. tostring(fk and fk.sub))
    local rc = byName["Molten Core"]
    assert(rc and rc.sub == "Full clear")
    local lo = byName["Item #19019"]
    assert(lo and lo.sub == "Bobby", "the loot award names its winner: " .. tostring(lo and lo.sub))
    -- nothing synced: an empty page with a hint, never a crash
    local e = GD.YearbookModel(nil)
    eq(#e.rows, 0); assert(e.head and #e.head > 0, "empty page says why")
end

function T.test_yearbook_page_dispatches_from_the_tab_model()
    local ns = F.setup()
    local GDns = F.Mock.load("Json", "Settings", "Ed25519", "Crypto", "Codec", "Comm", "Consent", "SiteKey", "Import", "Updates", "GuildData")
    GDns.SiteKeys[1] = { fp = F.fp, pk = GDns.Ed25519.ToHex(F.pk) } -- the fixture key, as F.setup registers it on its own ns
    GDns.Comm.RefreshRoster() -- this instance has its own roster table
    _G.TorporSimDB = {} -- saved variables the update stores into; reset before, not after, the send
    send(GDns, F.signed({ v = 1, id = "y1", ts = F.NOW - 5, kind = "yearbook", d = yb() }))
    _G.TorporSimGuildData = { meta = {} }
    local m = GDns.GD.Model("ybook", 1797249600)
    assert(m and m.rows and #m.rows > 0, "the Yearbook tab renders the synced milestones")
    eq(m.rows[1].name, "Yearbook")
    _G.TorporSimDB = nil
    _G.TorporSimGuildData = nil
end

return T