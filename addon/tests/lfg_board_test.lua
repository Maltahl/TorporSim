-- F413 guild LFG board, addon side (Lfg.lua): consent "lfg" (off by default, its own Privacy row), the guild cards TorporSync writes into the
-- TorporSim_Guild pack (read, validated, greyed after 30 min, gone after 24 h), the player's own live post (stored and exported only under the
-- consent, own character only), John's read tools (counts only, no names, no protected verbs).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
-- the excluded raids' names are built from pieces: they never appear in this file
local EXCL = { "Mol" .. "ten Core", "Black" .. "wing Lair", "Zul'" .. "Gurub", "Ruins of Ahn'" .. "Qiraj", "Temple of Ahn'" .. "Qiraj" }
local NOW = 1800000000

local function setup()
    Mock.reset()
    _G.time = function() return NOW end
    _G.UnitName = function() return "Maltahl", "Furyvein" end
    _G.TorporSimDB = {}
    local ns = Mock.load("Wanted", "Json", "Settings", "Consent", "Tools", "Lfg")
    return ns, ns.Lfg
end
local function pack(posts) return { at = NOW, posts = posts } end

function T.test_lfg_consent_key_is_off_by_default_with_a_privacy_row()
    local ns = setup()
    local C = ns.Consent
    assert(C.TEXT.lfg and C.TEXT.lfg:find("Off by default", 1, true) and C.TEXT.lfg:find("TorporSync", 1, true), "text names TorporSync and off by default")
    assert(C.TEXT.lfg:find("24 hours", 1, true) and C.TEXT.lfg:find("guild", 1, true) and C.TEXT.lfg:find("John", 1, true), "text names the 24 h life, the guild and John")
    eq(C.Get("lfg"), false, "off by default")
    eq(C.Answered("lfg"), false)
    local row
    for _, r in ipairs(C.PRIVACY_ROWS) do if r[1] == "lfg" then row = r end end
    assert(row and row[2]:find("looking", 1, true), "a Privacy row")
    C.Set("lfg", true); eq(C.Get("lfg"), true)
end

function T.test_lfg_cards_validated_greyed_and_expired()
    local _, L = setup()
    _G.TorporSimGuildLfg = pack({
        { n = "Bo Smith", d = "Deadmines", r = "tank", need = { "healer", "dps" }, t = "lvl 18 ok", at = NOW - 60, src = "game", c = "WARRIOR", l = 19 },
        { n = "Al Wolf", d = "Stockade", r = "dps", at = NOW - 40 * 60, src = "site" },
        { n = "Old One", d = "Deadmines", r = "dps", at = NOW - 25 * 3600, src = "site" },
        { n = "Cy Fut", d = "Deadmines", r = "dps", at = NOW + 7200, src = "site" },
        { n = "", d = "Deadmines", r = "dps", at = NOW, src = "site" },
        { n = "Bad Role", d = "Deadmines", r = "god", at = NOW, src = "site" },
        { n = "Bad Src", d = "Deadmines", r = "dps", at = NOW, src = "evil" },
        { n = "Long " .. string.rep("x", 60), d = "Deadmines", r = "dps", at = NOW, src = "site" },
        "not a table", 42 })
    local cards = L.Cards(NOW)
    eq(#cards, 2, "expired, future, malformed, over-long and unknown-source posts dropped")
    eq(cards[1].n, "Bo Smith", "newest first"); eq(cards[1].stale, false)
    eq(cards[1].age, 60); eq(cards[1].need[1], "healer"); eq(cards[1].t, "lvl 18 ok")
    eq(cards[2].n, "Al Wolf"); eq(cards[2].stale, true, "greyed after 30 min")
    eq(L.AgeText(NOW - 60, NOW), "1 min ago"); eq(L.AgeText(NOW - 5, NOW), "just now"); eq(L.AgeText(NOW - 2 * 3600, NOW), "2 h ago"); eq(L.AgeText(NOW - 95 * 60, NOW), "1 h 35 min ago")
    eq(#L.Cards(NOW + 27 * 3600), 0, "all gone after 24 h")
end

function T.test_lfg_dungeon_variants_normalised()
    local V = { "Zul-" .. "Gurub", "Zul." .. "Gurub", "Black Wing " .. "Lair", "Molten-" .. "Core", "Ahn-" .. "Qiraj", "MOLTEN_" .. "CORE" }
    local ns, L = setup()
    ns.Consent.Set("lfg", true)
    for _, d in ipairs(V) do eq((L.SetLive({ d = d, r = "dps" })), false, d) end
    eq((L.SetLive({ d = "Onyxia\226\128\153s Lair", r = "dps" })), true, "other names pass")
end

function T.test_lfg_cards_never_name_excluded_raids_and_cap_sizes()
    local _, L = setup()
    local posts = {}
    for i, d in ipairs(EXCL) do posts[i] = { n = "Bo Smith", d = d, r = "dps", at = NOW - i, src = "site" } end
    posts[#posts + 1] = { n = "Bo Smith", d = "Deadmines", r = "dps", t = string.rep("n", 400), at = NOW, src = "site" }
    for i = 1, 80 do posts[#posts + 1] = { n = "P" .. string.rep("a", 3) .. i, d = "Deadmines", r = "dps", at = NOW - 100 - i, src = "site" } end
    _G.TorporSimGuildLfg = pack(posts)
    local cards = L.Cards(NOW)
    eq(#cards, L.MAX, "capped")
    for _, c in ipairs(cards) do for _, d in ipairs(EXCL) do assert(c.d ~= d, "excluded raid listed") end end
    for _, c in ipairs(cards) do assert(c.n ~= "Bo Smith", "the post with a 400 character note is refused") end
    eq(cards[1].d, "Deadmines")
    _G.TorporSimGuildLfg = nil
    eq(#L.Cards(NOW), 0, "no pack, no cards")
end

function T.test_lfg_live_post_needs_consent_and_is_own_character_only()
    local ns, L = setup()
    local ok, why = L.SetLive({ d = "Deadmines", r = "tank", need = { "healer" }, t = "lfm" })
    eq(ok, false); eq(why, "consent", "without a Yes nothing is stored")
    eq(L.Live(), nil)
    eq(L.Export(NOW), nil, "nothing to upload")
    ns.Consent.Set("lfg", true)
    ok = L.SetLive({ d = "Deadmines", r = "tank", need = { "healer" }, t = "lfm" })
    eq(ok, true)
    eq(L.Live().n, "Maltahl Furyvein", "the player's own character, First Surname")
    local e = L.Export(NOW + 60)
    eq(#e.posts, 1)
    eq(e.posts[1].n, "Maltahl Furyvein"); eq(e.posts[1].dungeon, "Deadmines"); eq(e.posts[1].role, "tank"); eq(e.posts[1].at, NOW); eq(e.posts[1].note, "lfm")
    eq(e.posts[1].need[1], "healer")
    for k in pairs(e.posts[1]) do assert(({ n = 1, dungeon = 1, role = 1, need = 1, note = 1, at = 1 })[k], "unexpected field " .. k) end
    eq(L.Export(NOW + 25 * 3600), nil, "expired after 24 h")
    for _, bad in ipairs({ { d = EXCL[1], r = "dps" }, { d = "Deadmines", r = "god" }, { d = "<b>", r = "dps" }, { d = "Deadmines", r = "dps", t = "a\nb" },
        { d = "Deadmines", r = "dps", t = string.rep("x", 200) }, { d = "Deadmines", r = "dps", need = { "tank", "tank", "dps", "healer" } }, "x" }) do
        eq((L.SetLive(bad)), false, "refused")
    end
    eq(L.Live().d, "Deadmines", "a refused post leaves the last one alone")
end

function T.test_lfg_consent_withdrawn_clears_the_live_post()
    local ns, L = setup()
    ns.Consent.Set("lfg", true)
    L.SetLive({ d = "Deadmines", r = "dps" })
    assert(L.Live())
    ns.Consent.Set("lfg", false) -- the CONSENT event
    eq(L.Live(), nil, "withdrawn: the local post goes, TorporSync deletes the uploaded one")
    eq(L.Export(NOW), nil)
    L.ClearLive() -- idempotent
end

function T.test_lfg_john_tools_are_read_only_counts_without_names()
    local ns, L = setup()
    local Tl = ns.Tools
    _G.TorporSimGuildLfg = pack({ { n = "Bo Smith", d = "Deadmines", r = "tank", need = { "healer" }, t = "secret note", at = NOW - 60, src = "game" },
        { n = "Al Wolf", d = "Deadmines", r = "dps", at = NOW - 3600, src = "site" }, { n = "Cy Fox", d = "Stockade", r = "healer", at = NOW - 120, src = "site" } })
    local def = Tl.reg["lfg.board"]
    assert(def and def.kind == "read", "lfg.board is a read tool")
    assert(Tl.reg["lfg.status"] and Tl.reg["lfg.status"].kind == "read", "lfg.status is a read tool")
    for name, d in pairs(Tl.reg) do if name:match("^lfg%.") then eq(d.kind, name == "lfg.signup_event" and "prepare" or "read", name); eq(Tl.ProtectedName(name), false, name) end end
    local r = def.run({})
    eq(r.total, 3); eq(r.fresh, 2)
    eq(r.by[1].d, "Deadmines"); eq(r.by[1].n, 2); eq(r.by[1].fresh, 1)
    local blob = ns.Json.encode(r)
    for _, s in ipairs({ "Bo", "Smith", "Wolf", "secret" }) do assert(not blob:find(s, 1, true), "leaked " .. s) end
    local one = def.run({ dungeon = "Stockade" })
    eq(one.total, 1); eq(one.by[1].d, "Stockade")
    local st = Tl.reg["lfg.status"].run({})
    eq(st.consent, false); eq(st.live, false)
end
return T
