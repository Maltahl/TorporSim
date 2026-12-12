-- F078 (Attempts.lua): attempt counts per rare / mount / Library Book (owner-only, this character), kill marks feeding them, rare scan by
-- vignette and nameplate (guarded), shared rare timers strictly opt-in (setting + consent, both off by default; non-guild players only as
-- "Non-guild <Class>"), John tools. Spec: naowh-rare-hunter.md + PATTERNS.md (secret values, comms locked in combat).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local RARES = { ["Elwynn Forest"] = { { id = 61, n = "Thuros Lightfingers", lv = "11", sp = { { 52.7, 58.9 } } } },
    Westfall = { { id = 573, n = "Foe Reaper 4000", lv = "20", e = 1, sp = { { 44, 40 } } } } }
local function guid(id, spawn) return "Creature-0-1-2-3-" .. id .. "-" .. (spawn or "00AA") end
local clock, U, sent, gsent, guildies, consent
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    _G.CreateFrame = nil
    _G.TorporSimCharDB = {}
    _G.TorporSimDB = { settings = o.settings or {} }
    clock, U, sent, gsent = 1000, {}, {}, {}
    guildies = o.guildies or {}
    consent = o.consent or {}
    _G.GetTime = function() return clock end
    _G.time = function() return clock end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.UnitClassification = function(u) return U[u] and U[u].cls or "normal" end
    _G.UnitGUID = function(u) return U[u] and U[u].guid end
    _G.UnitIsDead = function(u) return U[u] and U[u].dead or false end
    _G.UnitClass = function(n) return "Rogue", "ROGUE" end
    _G.SetRaidTarget = function() error("SetRaidTarget is protected on Forever") end
    _G.C_VignetteInfo = o.vignette
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "Rares", "Attempts")
    ns.GD = { Data = function() return { rares = { z = RARES } } end }
    ns.Consent.Get = function(k) return consent[k] == true end
    ns.Comm = { Register = function() end, InGuild = function(s) return guildies[s] == true end,
        Send = function(k, b) sent[#sent + 1] = { k, b }; return "m" end, SendGroup = function(k, b) gsent[#gsent + 1] = { k, b }; return "m" end,
        Lockdown = function() return false end }
    return ns.Attempts, ns
end
local function on() return { settings = { rareTimers = true }, consent = { raretimers = true } } end

function T.test_attempts_owner_only_in_char_db()
    local A = setup()
    A.Track("mount", 458, "Brown Horse", { 61 })
    A.Add("mount", 458); A.Add("mount", 458)
    eq((A.Get("mount", 458)), 2)
    A.Got("mount", 458, true)
    local n, got = A.Get("mount", 458)
    eq(n, 2); assert(got, "got flag")
    assert(_G.TorporSimCharDB.attempts, "stored per character")
    assert(not _G.TorporSimDB.attempts, "never in the shared db")
    A.Add("book", 8000); eq((A.Get("book", 8000)), 1, "books need no tracking")
    A.Reset("book", 8000); eq((A.Get("book", 8000)), 0)
end

function T.test_rare_attempts_are_its_kills()
    local A, ns = setup()
    eq((A.Get("rare", 61)), 0)
    ns.Rares.CountKill(61, guid(61, "A")); ns.Rares.CountKill(61, guid(61, "B"))
    eq((A.Get("rare", 61)), 2)
end

function T.test_tracked_mount_counts_kill_of_its_rare_once_per_guid()
    local A, ns = setup()
    A.Track("mount", 458, "Brown Horse", { 61 })
    ns.Rares.CountKill(61, guid(61, "A"))
    eq((A.Get("mount", 458)), 1)
    ns.Rares.CountKill(61, guid(61, "A"))
    eq((A.Get("mount", 458)), 1, "same corpse again")
    ns.Rares.CountKill(61, guid(61, "B"))
    eq((A.Get("mount", 458)), 2)
    A.Got("mount", 458, true)
    ns.Rares.CountKill(61, guid(61, "C"))
    eq((A.Get("mount", 458)), 2, "stops counting once you have it")
end

function T.test_vignette_scan_guarded()
    local info = { objectGUID = guid(61), name = "Thuros Lightfingers" }
    local A = setup({ vignette = { GetVignetteInfo = function() return info end } })
    assert(A.OnVignette("v1"), "known rare via vignette")
    assert(A.Seen(61), "recorded")
    info.objectGUID = guid(99999); assert(not A.OnVignette("v2"), "not a known rare")
    info.objectGUID = Mock.SECRET; assert(not A.OnVignette("v3"), "secret guid skipped")
    A = setup({ vignette = nil })
    assert(not A.OnVignette("v1"), "no C_VignetteInfo: nothing, no error")
    A = setup({ vignette = { GetVignetteInfo = function() error("boom") end } })
    assert(not A.OnVignette("v1"), "pcall")
end

function T.test_unit_scan_classification_first()
    local A = setup()
    local calls = 0
    _G.UnitClassification = function() calls = calls + 1; return "normal" end
    _G.UnitGUID = function() calls = calls + 100; return guid(61) end
    assert(not A.OnUnit("nameplate1")); eq(calls, 1)
    U.target = { cls = "rare", guid = guid(61) }
    _G.UnitClassification = function(u) return U[u] and U[u].cls or "normal" end
    _G.UnitGUID = function(u) return U[u] and U[u].guid end
    assert(A.OnUnit("target"))
    U.target = { cls = "rare", guid = guid(61), dead = true }
    A.timers = {}
    assert(not A.OnUnit("target"), "dead: not a live sighting")
    U.target = { cls = Mock.SECRET, guid = guid(61) }
    assert(not A.OnUnit("target"), "secret classification skipped")
end

function T.test_shared_timers_off_by_default_sends_nothing()
    local A = setup()
    A.Seen(61)
    eq(#sent + #gsent, 0)
    local A2 = setup({ settings = { rareTimers = true } })
    A2.Seen(61); eq(#sent + #gsent, 0, "setting alone is not consent")
    local A3 = setup({ consent = { raretimers = true } })
    A3.Seen(61); eq(#sent + #gsent, 0, "consent alone is not enough either")
end

function T.test_shared_timers_send_when_opted_in_never_in_combat_and_throttled()
    local A = setup(on())
    Mock.combat = true
    A.Seen(61); eq(#sent + #gsent, 0, "no comms in combat")
    Mock.combat = false
    A.Seen(61); eq(#sent, 1); eq(#gsent, 1, "guild lane and group lane")
    assert(sent[1][2]:find("^1;61;s"), sent[1][2])
    A.Seen(61); eq(#sent, 1, "once per minute per rare")
    clock = clock + 61
    A.Seen(61, "k"); eq(#sent, 2)
    assert(sent[2][2]:find("^1;61;k"), sent[2][2])
end

function T.test_receive_labels_and_validation()
    local A = setup(on())
    guildies["Gil-Realm"] = true
    assert(A.OnShared("Gil-Realm", "1;61;s"))
    assert(A.OnShared("Stranger-Realm", "1;573;k"))
    local t = A.Timers()
    eq(#t, 2)
    local by = {}
    for _, x in ipairs(t) do by[x.id] = x end
    eq(by[61].who, "Gil-Realm"); eq(by[573].who, "Non-guild Rogue")
    eq(by[573].state, "k")
    assert(not A.OnShared("Gil-Realm", "1;99999;s"), "unknown rare")
    assert(not A.OnShared("Gil-Realm", "2;61;s"), "bad version")
    assert(not A.OnShared("Gil-Realm", "1;61;x"), "bad state")
    assert(not A.OnShared("Gil-Realm", "1;61"), "short")
    assert(not A.OnShared("Gil-Realm", Mock.SECRET), "secret payload")
    local B = setup()
    assert(not B.OnShared("Gil-Realm", "1;61;s"), "off: ignored")
    eq(#B.Timers(), 0)
end

function T.test_own_sightings_listed_as_you_and_expire()
    local A = setup()
    A.Seen(61)
    local t = A.Timers(); eq(#t, 1); eq(t[1].who, "you")
    clock = clock + A.KEEP + 1
    eq(#A.Timers(), 0, "old timers drop")
end

function T.test_never_marks_and_consent_text_registered()
    local _, ns = setup()
    assert(ns.Consent.TEXT.raretimers and ns.Consent.TEXT.raretimers:find("Off by default", 1, true))
    assert(ns.Settings.Get("rareTimers") ~= true, "setting default off")
end

function T.test_john_tools()
    local A, ns = setup()
    local R = ns.Tools.reg
    assert(R["attempts.list"] and R["attempts.list"].kind == "read")
    assert(R["attempts.add"] and R["attempts.add"].kind == "action")
    assert(R["attempts.got"] and R["attempts.reset"] and R["rares.timers"])
    assert(not R["attempts.set_share"], "privacy switches change only by the player's own click")
    A.Track("mount", 458, "Brown Horse", { 61 })
    assert(R["attempts.add"].run({ kind = "mount", id = 458 }))
    eq((A.Get("mount", 458)), 1)
    assert(not R["attempts.add"].run({ kind = "mount", id = 999 }), "untracked mount refused")
    assert(not R["attempts.add"].run({ kind = "book", id = 8000 }), "book not in the Books data refused")
    ns.Books = { Data = function() return { { id = 8000, n = "A Fine Book" } } end }
    assert(R["attempts.add"].run({ kind = "book", id = 8000 }))
    eq((A.Get("book", 8000)), 1)
    local l = R["attempts.list"].run({})
    eq(l.items, nil, "no per-character names or ids go to John")
    assert(l.entries == 2 and l.tries == 2 and l.got == 0, "counts only")
    assert(not R["attempts.add"].run({ kind = "bogus", id = 1 }), "bad kind refused")
end

function T.test_rares_timers_tool_hides_who_and_needs_sharing()
    local A, ns = setup(on())
    A.Seen(61)
    guildies["Gil-Realm"] = true
    A.OnShared("Gil-Realm", "1;573;k")
    local r = ns.Tools.reg["rares.timers"].run({})
    eq(#r.items, 2)
    for _, x in ipairs(r.items) do assert(x.name and x.state and x.minutes and x.who == nil, "name, state, minutes only") end
    local B, ns2 = setup()
    B.Seen(61)
    eq(ns2.Tools.reg["rares.timers"].run({}), false, "sharing off: nothing")
end

function T.test_entries_capped()
    local A = setup()
    for i = 1, A.MAX_ENTRIES do assert(A.Track("mount", i, "m")) end
    assert(not A.Track("mount", A.MAX_ENTRIES + 1, "m"), "new key past the cap refused")
    assert(not A.Add("book", 99999), "Add cannot create past the cap")
    assert(A.Track("mount", 1, "renamed"), "an existing key still updates")
end

function T.test_pending_send_after_combat_and_mount_refresh()
    local A, ns = setup(on())
    Mock.combat = true
    A.Seen(61); eq(#sent, 0)
    Mock.combat = false
    A.Flush(); eq(#sent, 1, "the sighting held in combat goes out after it")
    A.Flush(); eq(#sent, 1, "only once")
    _G.C_MountJournal = { GetMountFromSpell = function() return 7 end, GetMountInfoByID = function() return "n", 1, 2, 3, 4, 5, 6, 7, 8, 9, true end }
    A.Track("mount", 458, "Brown Horse")
    assert(select(2, A.Get("mount", 458)), "Track refreshes got from the journal")
    _G.C_MountJournal = nil
end

function T.test_books_view_logs_attempts_and_pins_timers()
    local A, ns = setup()
    ns.Books = nil
    local ns2 = Mock.load("Json", "Settings", "Consent", "Tools", "Rares", "Attempts", "Books")
    local Bk = ns2.Books
    local book = { id = 8000, n = "A Fine Book" }
    eq(Bk.AttemptLine(book), nil, "no tries, no line")
    assert(Bk.LogAttempt(book)); assert(Bk.LogAttempt(book))
    eq(Bk.AttemptLine(book), "Attempts: 2")
    eq((ns2.Attempts.Get("book", 8000)), 2)
    local pinned
    ns2.Way = { Set = function(o) pinned = o end, MapByName = function() return 1 end }
    ns2.GD = { Data = function() return { rares = { z = RARES } } end }
    ns2.Attempts.Seen(61)
    eq(Bk.PinSeenRares(), 1)
    eq(pinned[1].text, "Thuros Lightfingers")
end

return T
