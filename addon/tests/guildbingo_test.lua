-- 3x3 weekly guild bingo on the addon's Challenges page (F098 parity): the server's challenges sync update carries the guild-level card
-- (aggro server/sync.js challengesOf -> bingoView, no names), Updates.Challenges passes it through, and GuildData.ChallengeModel shows it as a
-- "Guild bingo" section of nine progress cards with the line/bingo/full summary. Pure data: fake payloads only.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local function send(ns, payload)
    local frames = assert(ns.Codec.Frames("U", ns.Codec.NewId(), payload))
    for _, f in ipairs(frames) do ns.Comm.OnAddonMsg("TorporSim", f, "GUILD", "Alice-Realm") end
end

local function card(done)
    local cells, n = {}, 0
    for i = 1, 9 do
        local d = done and (i <= 3) or false -- row 0 done in the first case
        if d then n = n + 1 end
        cells[i] = { id = "b-" .. i, name = "Cell " .. i, desc = "Guild does thing " .. i .. ".", icon = "e", have = d and 10 or 2, need = 10, done = d }
    end
    return { week = 362, key = "2026-W50", done = n, bingo = false, full = false, cells = cells }
end

local function chal()
    return { pool = { a = { n = "Boss Snack", d = "Kill 3 bosses.", t = "Quick", r = { type = "bosses", n = 3 } } }, week = { [362] = { "a" } }, month = {} }
end

function T.test_bingo_update_passes_through_updates_challenges()
    local ns = F.setup()
    local c = chal()
    eq(ns.Updates.Challenges(c), c, "nothing received: untouched")
    send(ns, F.signed({ v = 1, id = "c1", ts = F.NOW - 5, kind = "challenges", d = { week = { ["363"] = { "a" } }, bingo = card(false) } }))
    local out = ns.Updates.Challenges(c)
    eq(out.week[362][1], "a", "rotation overlay still works")
    assert(out.bingo and type(out.bingo.cells) == "table" and #out.bingo.cells == 9, "the 9-cell card survives the overlay")
    eq(out.bingo.key, "2026-W50")
    -- a malformed card never reaches the page
    send(ns, F.signed({ v = 1, id = "c2", ts = F.NOW - 4, kind = "challenges", d = { bingo = { key = "2026-W50", cells = { { id = "x" } } } } }))
    eq(ns.Updates.Challenges(c).bingo, nil, "a card without 9 cells is dropped")
end

function T.test_challenges_page_shows_the_guild_bingo_section()
    local ns = F.setup()
    send(ns, F.signed({ v = 1, id = "c1", ts = F.NOW - 5, kind = "challenges", d = { week = { ["363"] = { "a" } }, bingo = card(true) } }))
    _G.TorporSimGuildData = { chal = chal() }
    local GDns = F.Mock.load("Json", "Import", "Ed25519", "Crypto", "Codec", "Consent", "Comm", "SiteKey", "Updates", "GuildData")
    local GD, U = GDns.GD, GDns.Updates
    local m = GD.ChallengeModel(_G.TorporSimGuildData, "week", 1797249600, {}, nil)
    local r = m.rows
    eq(r[1].k, "sec", "the bingo section comes first")
    assert(r[1].name:find("Guild bingo", 1, true) and r[1].name:find("2026-W50", 1, true), r[1].name)
    assert(r[1].sub:find("3/9 cells", 1, true) and r[1].sub:find("1/8 lines", 1, true), "summary recomputed from the cells: " .. tostring(r[1].sub))
    local names = {}
    for i = 2, 10 do names[#names + 1] = r[i].name; eq(r[i].k, "chal") end
    eq(table.concat(names, ","), "Cell 1,Cell 2,Cell 3,Cell 4,Cell 5,Cell 6,Cell 7,Cell 8,Cell 9", "nine cards in row-major order")
    eq(r[2].have, 10); eq(r[2].need, 10); eq(r[2].done, true); eq(r[2].state, "done")
    eq(r[5].have, 2); eq(r[5].done, false); eq(r[5].state, "active")
    assert(type(r[5].icon) == "string" and r[5].icon ~= "", "card icons")
    assert(r[2].sub:find("thing 1", 1, true), "the cell description travels")
    eq(r[11].k, "sec", "the regular challenge sections follow")
    -- no update, no card: the page is exactly as before
    _G.TorporSimDB = {}
    local GD2 = F.Mock.load("Json", "Settings", "GuildData").GD
    local m2 = GD2.ChallengeModel({ chal = chal() }, "week", 1797249600, {}, nil)
    eq(m2.rows[1].name, "Quick", "without a bingo update the challenges page is unchanged")
end

return T