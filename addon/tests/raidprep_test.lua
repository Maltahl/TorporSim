-- F196 raid prep: reminder timeline engine (load filter, pull schedule, cast/emote/long triggers), strip (deferred layout, pull, marker sink).
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local Mock = F.Mock
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local G
local function setup(o)
    o = o or {}
    Mock.reset({ name = "Ana" })
    local g = _G
    G = { now = 0, timers = {}, chat = {}, counts = {}, sound = 0, combat = false, raid = o.raid, assist = o.assist, set = {}, alpha = {}, shown = {} }
    g.TorporSimDB, g.TorporSimCharDB = nil, nil
    g.GetTime = function() return G.now end
    g.InCombatLockdown = function() return G.combat end
    g.IsInRaid = function() return G.raid == true end
    g.IsInGroup = function() return G.raid == true or o.party == true end
    g.UnitIsGroupLeader = function() return o.leader == true end
    g.UnitIsGroupAssistant = function() return G.assist == true end
    g.UnitClass = function() return "Priest", "PRIEST" end
    g.UnitName = function() return "Ana" end
    g.UnitGroupRolesAssigned = function() return o.role or "HEALER" end
    g.PlaySound = function() G.sound = G.sound + 1 end
    g.SOUNDKIT = { RAID_WARNING = 1 }
    g.C_Timer = { NewTimer = function(dt, fn) local t = { at = G.now + dt, fn = fn }; function t.Cancel() t.off = true end; G.timers[#G.timers + 1] = t; return t end,
        After = function(dt, fn) G.timers[#G.timers + 1] = { at = G.now + dt, fn = fn } end }
    g.C_PartyInfo = { DoCountdown = function(s) G.counts[#G.counts + 1] = s end, DoReadyCheck = function() G.ready = true end }
    g.UnitIsUnit = function() return G.same ~= false end
    g.print = function(...) G.chat[#G.chat + 1] = table.concat({ ... }, " ") end
    local ns = Mock.load("Json", "Settings", "Tools", "RaidPrep")
    ns.RaidPrep.OnShow = function(e) G.shown[#G.shown + 1] = { id = e.rem.id, at = G.now, dur = e.dur } end
    return ns, ns.RaidPrep
end
local function advance(to)
    while true do
        local best
        for _, t in ipairs(G.timers) do if not t.off and not t.done and t.at <= to and (not best or t.at < best.at) then best = t end end
        if not best then break end
        G.now = best.at; best.done = true; best.fn()
    end
    G.now = to
end

function T.test_strip_layout_deferred_in_combat()
    local _, RP = setup()
    local sets, points = 0, 0
    RP.SetAttribute = function() sets = sets + 1 end
    RP.SetPoint = function() points = points + 1 end
    G.combat = true
    RP.Configure({ size = 30 })
    eq(sets, 0, "no SetAttribute in combat"); eq(points, 0, "no SetPoint in combat")
    G.combat = false
    RP.OnEvent("PLAYER_REGEN_ENABLED")
    assert(sets > 0 and points > 0, "applied after combat")
    local s1 = sets
    RP.OnEvent("PLAYER_REGEN_ENABLED")
    eq(sets, s1, "applied once")
end

function T.test_pull_needs_lead_in_raid()
    local _, RP = setup({ raid = true })
    RP.Pull(); eq(#G.counts, 0, "not assist"); eq(#G.chat, 1, "one chat line")
    G.assist = true; RP.Pull(); eq(G.counts[1], 10)
    local _, RP2 = setup({ party = true })
    RP2.Pull(); eq(G.counts[1], 10, "party anyone")
end

function T.test_marker_active_uses_sink()
    local _, RP = setup()
    _G.IsRaidMarkerActive = function() return Mock.SECRET end
    local btn = { SetAlphaFromBoolean = function(_, v, a, b) G.sink = { v, a, b } end }
    RP.PaintMarker(btn, 3)
    assert(rawequal(G.sink[1], Mock.SECRET), "secret went to the sink")
end

function T.test_load_filter_roles_range_class_name()
    local _, RP = setup()
    local function ld(f) local r = RP.Add({ enc = 0, boss = "X", times = { 5 }, roles = f.roles, ranges = f.ranges, classes = f.classes, names = f.names }); return RP.Loads(r, 1, "X") end
    assert(ld({ ranges = { "ranged" } })); assert(ld({ roles = { "healer" } })); assert(ld({ classes = { "PRIEST" } })); assert(ld({ names = { "ana" } }))
    assert(not ld({ ranges = { "melee" } })); assert(not ld({ roles = { "tank" } })); assert(not ld({ names = { "bob" } }))
end

function T.test_match_by_name_when_no_id()
    local _, RP = setup()
    RP.Add({ enc = 0, boss = "X", times = { 5 } })
    RP.Add({ enc = 0, boss = "Y", times = { 5 } })
    RP.OnEvent("ENCOUNTER_START", 999, "X", 1, 10)
    eq(#RP.Loaded(), 1)
    local _, RP2 = setup()
    RP2.Add({ enc = 7, boss = "other", times = { 5 } })
    RP2.OnEvent("ENCOUNTER_START", 7, "X", 1, 10); eq(#RP2.Loaded(), 1, "by id")
end

function T.test_pull_schedule_lead_clamp()
    local _, RP = setup()
    local a = RP.Add({ boss = "X", times = { 5 }, lead = 8 })
    local b = RP.Add({ boss = "X", times = { 20 }, lead = 8 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    advance(0)
    eq(#G.shown, 1, "T<lead shows at once"); eq(G.shown[1].id, a.id); eq(G.shown[1].dur, 5)
    advance(12); eq(#G.shown, 2); eq(G.shown[2].id, b.id); eq(G.shown[2].at, 12, "T - lead")
end

function T.test_end_cancels_all()
    local _, RP = setup()
    RP.Add({ boss = "X", times = { 30 }, lead = 8 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    advance(12)
    RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 0)
    advance(60); eq(#G.shown, 0)
end

function T.test_cast_counted_once()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "cast", castID = 500, times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g1", 500)
    RP.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "boss1", "g1", 500)
    eq(RP.CastCount(500), 1)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", Mock.SECRET, 500)
    RP.OnEvent("UNIT_SPELLCAST_SUCCEEDED", "boss1", Mock.SECRET, 500)
    eq(RP.CastCount(500), 2, "secret GUID: still once per cast")
end

function T.test_count_rules()
    local _, RP = setup()
    local function hits(rule) local t = {}; for n = 1, 5 do if RP.RuleHit(rule, n) then t[#t + 1] = n end end return table.concat(t, ",") end
    eq(hits("odd"), "1,3,5"); eq(hits("even"), "2,4"); eq(hits("2-3"), "2,3"); eq(hits("4+"), "4,5"); eq(hits(""), "1,2,3,4,5"); eq(hits("1,5"), "1,5")
end

function T.test_secret_spell_skipped()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "cast", castID = 500, times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g1", Mock.SECRET)
    advance(1); eq(#G.shown, 0); eq(RP.CastCount(500), 0)
end

function T.test_blank_emote_counts_hidden()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "emote", emote = "", count = "2", times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("CHAT_MSG_RAID_BOSS_EMOTE", Mock.SECRET); advance(1); eq(#G.shown, 0)
    RP.OnEvent("CHAT_MSG_RAID_BOSS_EMOTE", Mock.SECRET); advance(2); eq(#G.shown, 1)
    local _, RP2 = setup()
    RP2.Add({ boss = "X", trigger = "emote", emote = "Breath", times = { 0 }, lead = 0 })
    RP2.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP2.OnEvent("CHAT_MSG_MONSTER_YELL", Mock.SECRET); advance(1); eq(#G.shown, 0, "secret text with a text trigger skips")
    RP2.OnEvent("CHAT_MSG_MONSTER_YELL", "Feel my BREATH"); advance(2); eq(#G.shown, 1)
end

function T.test_long_cast_fires_only_if_still_casting()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "long", long_cast_secs = 5, times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", Mock.SECRET, Mock.SECRET)
    advance(3); RP.OnEvent("UNIT_SPELLCAST_STOP", "boss1"); advance(10); eq(#G.shown, 0, "stopped")
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g2", 1); advance(14); eq(#G.shown, 0, "4 s in")
    advance(16); eq(#G.shown, 1, "5 s in, still casting")
end

function T.test_long_cast_two_tokens_once()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "long", long_cast_secs = 5, times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g", 1); advance(0.2)
    RP.OnEvent("UNIT_SPELLCAST_START", "target", "g", 1)
    advance(10); eq(#G.shown, 1)
end

function T.test_defensive_cue_picks_known()
    local _, RP = setup()
    local function known(set) return function(name) return set[name] end end
    eq(RP.Defensive("WARRIOR", known({ ["Last Stand"] = true })).name, "Last Stand")
    eq(RP.Defensive("WARRIOR", known({ ["Last Stand"] = true, ["Shield Wall"] = true })).name, "Shield Wall")
    eq(RP.Defensive("WARRIOR", known({})).potion, true)
end

function T.test_probe_off_listens_nothing()
    local _, RP = setup()
    RP.Add({ boss = "X", times = { 5 } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    eq(next(RP.Registered()), nil, "no extra events for a pull-only reminder")
    RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 1)
    RP.Add({ boss = "X", trigger = "emote", emote = "a", times = { 0 } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    assert(RP.Registered().CHAT_MSG_MONSTER_YELL, "emote reminder listens")
    RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 1)
    eq(next(RP.Registered()), nil, "unregistered at the end")
end

function T.test_john_tools_registered()
    local ns = setup()
    assert(ns.Tools.reg["raidprep.list"] and ns.Tools.reg["raidprep.set_enabled"])
    assert(ns.Tools.reg["raidprep.pull"] and ns.Tools.reg["raidprep.pull"].kind == "prepare")
    assert(ns.Tools.reg["raidprep.ready_check"].kind == "prepare")
end

-- a permissive fake frame: any method is a recorder; SetParent/SetPoint/Hide/Show/SetHeight are remembered
local function fakeFrame(parent)
    local f = { parent = parent, points = 0, shown = true, hooks = {}, rels = {} }
    return setmetatable(f, { __index = function(t, k)
        if k == "SetParent" then return function(self, p) self.parent = p end end
        if k == "SetPoint" then return function(self, _, rel, _, x, y) self.points = self.points + 1; self.rel = rel; self.x, self.y = x, y; self.rels[#self.rels + 1] = rel end end
        if k == "GetLeft" then return function(self) return self.left end end
        if k == "GetTop" then return function(self) return self.top end end
        if k == "IsShown" then return function(self) return self.shown end end
        if k == "HookScript" then return function(self, ev, fn) self.hooks[ev] = fn end end
        if k == "ClearAllPoints" then return function(self) self.points = 0 end end
        if k == "Hide" then return function(self) self.shown = false end end
        if k == "Show" then return function(self) self.shown = true end end
        if k == "SetHeight" then return function(self, h) self.h = h end end
        if k == "CreateTexture" then return function() return fakeFrame() end end
        return function() end
    end })
end
local function withFrames()
    _G.UIParent = fakeFrame()
    _G.CreateFrame = function(_, _, parent) return fakeFrame(parent) end
end

function T.test_attach_in_combat_then_regen_anchors()
    local _, RP = setup()
    withFrames()
    local tracker = fakeFrame(); tracker.left, tracker.top = 100, 300
    G.combat = true
    RP.Attach(tracker)
    eq(RP.strip, nil, "nothing built in combat")
    G.combat = false
    RP.OnEvent("PLAYER_REGEN_ENABLED")
    assert(RP.strip, "strip built"); eq(RP.strip.parent, _G.UIParent, "independent of the tracker"); eq(RP.strip.rel, _G.UIParent, "never anchored to the tracker"); eq(RP.strip.x, 100); eq(RP.strip.y, 302, "just above its top edge")
    -- strip made on UIParent first, tracker arrives later
    local _, RP2 = setup(); withFrames()
    RP2.Apply(); eq(RP2.strip.parent, _G.UIParent)
    RP2.Attach(tracker); eq(RP2.strip.x, 100, "offset from the tracker, relative to UIParent")
end

function T.test_target_change_keeps_boss_long_cast()
    local _, RP = setup()
    RP.Add({ boss = "X", trigger = "long", long_cast_secs = 5, times = { 0 }, lead = 0 })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g", 1)
    advance(2); RP.OnEvent("PLAYER_TARGET_CHANGED"); RP.OnEvent("PLAYER_FOCUS_CHANGED")
    advance(6); eq(#G.shown, 1, "boss cast unaffected by target change")
    local _, RP2 = setup()
    RP2.Add({ boss = "X", trigger = "long", long_cast_secs = 5, times = { 0 }, lead = 0 })
    RP2.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    RP2.OnEvent("UNIT_SPELLCAST_START", "target", "g", 1)
    advance(2); RP2.OnEvent("PLAYER_TARGET_CHANGED"); advance(8); eq(#G.shown, 0, "target cast cancelled when target moves")
end

function T.test_saved_variable_caps()
    local _, RP = setup()
    local big = {}; for i = 1, 50 do big[i] = i end
    local names = {}; for i = 1, 50 do names[i] = "n" .. i end
    local r = RP.Add({ boss = "X", times = big, roles = names, ranges = names, classes = names, names = names, count = string.rep("a", 500),
        aura_cue = string.rep("b", 500), phase = "evil", sound = { 1 } })
    eq(#r.times, 30); eq(#r.roles, 10); eq(#r.ranges, 10); eq(#r.classes, 10); eq(#r.names, 10)
    eq(#r.count, 80); eq(#r.aura_cue, 80); eq(r.phase, nil); eq(r.sound, nil)
    local r2 = RP.Add({ boss = "X", phase = "2", sound = "567" }); eq(r2.phase, 2); eq(r2.sound, 567)
    for i = 1, 150 do RP.Add({ boss = "Y" }) end
    eq(#RP.db().reminders, 100, "reminder cap")
    _G.TorporSimDB.raidPrep.bar.show = "evil"; RP.Configure({})
    eq(RP.db().bar.show, "raid", "bad show value reset")
end

function T.test_utility_off_hides_buttons_and_height_follows_size()
    local _, RP = setup(); withFrames()
    RP.Configure({ on = true })
    local ready = RP.Button("ready"); assert(ready.shown)
    RP.Configure({ utility = false }); eq(ready.shown, false, "hidden")
    RP.Configure({ utility = true, size = 40 }); eq(ready.shown, true); eq(RP.strip.h, 40)
end

function T.test_default_lead()
    local _, RP = setup()
    eq(RP.Add({ boss = "X" }).lead, nil)
    RP.Add({ boss = "X", times = { 20 } }); RP.Add({ boss = "X", kind = "defensive", times = { 20 } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    advance(20)
    eq(G.shown[2].at, 12); eq(G.shown[3].at, 17, "defensive lead 3")
end

function T.test_login_builds_strip_and_follows_tracker_visibility()
    local _, RP = setup(); withFrames()
    RP.Configure({ on = true }); RP.strip = nil -- nothing built yet, as at login
    RP.OnEvent("PLAYER_LOGIN")
    assert(RP.strip, "built at login without a Tracker"); eq(RP.strip.parent, _G.UIParent)
    local tracker = fakeFrame(); tracker.left, tracker.top = 50, 400; RP.Attach(tracker); eq(RP.strip.x, 50)
    for _, r in ipairs(RP.strip.rels) do assert(r ~= tracker, "no SetPoint relative to the tracker") end
    tracker.shown = false; tracker.hooks.OnHide(); eq(RP.strip.x, 0, "tracker hidden: default spot")
    tracker.shown = true; tracker.left = 70; tracker.hooks.OnShow(); eq(RP.strip.x, 70)
    for _, r in ipairs(RP.strip.rels) do assert(r ~= tracker) end
    local _, RP2 = setup(); withFrames(); G.combat = true
    RP2.OnEvent("PLAYER_LOGIN"); eq(RP2.strip, nil); G.combat = false; RP2.OnEvent("PLAYER_REGEN_ENABLED"); assert(RP2.strip, "after combat")
end

local function longRem(RP) RP.Add({ boss = "X", trigger = "long", long_cast_secs = 5, times = { 0 }, lead = 0 }); RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10) end
function T.test_long_cast_target_first_then_boss_token()
    local _, RP = setup(); longRem(RP)
    RP.OnEvent("UNIT_SPELLCAST_START", "target", "g", 1); advance(0.2)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "g", 1)
    advance(1); RP.OnEvent("PLAYER_TARGET_CHANGED"); advance(6); eq(#G.shown, 1, "boss token keeps it alive")
    local _, RP2 = setup(); longRem(RP2)
    RP2.OnEvent("UNIT_SPELLCAST_START", "target", "g", 1); advance(0.2); RP2.OnEvent("UNIT_SPELLCAST_START", "boss1", "g", 1)
    advance(1); RP2.OnEvent("UNIT_SPELLCAST_STOP", "boss1"); advance(8); eq(#G.shown, 0, "boss1 stop ends the cast")
end

function T.test_long_cast_second_caster_is_independent()
    local _, RP = setup(); longRem(RP)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "a", 1); advance(1)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss2", "b", 2); advance(5.5)
    eq(#G.shown, 1, "boss1's cast was not restarted"); eq(G.shown[1].at, 5)
    advance(7); eq(#G.shown, 2, "boss2 fires at its own 5 s")
end

function T.test_corrupt_saved_variables()
    local _, RP = setup()
    local junk = {}
    for i = 1, 150 do junk[i] = { boss = "Y", id = 1 } end
    junk[3] = "bad"; junk[4] = 42
    _G.TorporSimDB = { raidPrep = { nextId = "x", bar = { on = "yes", size = 1e9, pullSeconds = -5, utility = "no", show = {} }, reminders = junk } }
    local d = RP.db()
    eq(d.bar.on, false); eq(d.bar.size, 48); eq(d.bar.pullSeconds, 3); eq(type(d.bar.utility), "boolean"); eq(d.bar.show, "raid")
    eq(#d.reminders, 100, "truncated, bad entries dropped"); eq(type(d.nextId), "number")
    local seen = {}
    for _, r in ipairs(d.reminders) do assert(not seen[r.id], "unique ids"); seen[r.id] = true; eq(type(r.times), "table") end
    local _, RP2 = setup()
    _G.TorporSimDB = { raidPrep = { nextId = 1, bar = {}, reminders = { { boss = "X", times = "soon", roles = 5, lead = -4 } } } }
    local r = RP2.db().reminders[1]
    eq(#r.times, 1); eq(#r.roles, 0); eq(r.lead, nil, "negative lead dropped")
    local _, RP3 = setup(); _G.TorporSimDB = { raidPrep = { bar = { pullSeconds = 1e9 } } }
    RP3.Pull(); eq(G.counts[1], 30); RP3.Pull(99999); eq(G.counts[2], 30)
end

function T.test_bad_encounter_args_do_not_raise_and_list_copies_times()
    local ns, RP = setup()
    RP.Add({ boss = "X", times = { 5 } })
    RP.db().reminders[1].times = "corrupt-after-load"
    assert(pcall(RP.OnEvent, "ENCOUNTER_START", 1, "X", 1, 10), "OnEvent never raises")
    local fresh = RP.Add({ boss = "Z", times = { 7 } })
    local out = ns.Tools.Call("raidprep.list", {})
    assert(out.ok, tostring(out.err))
    for _, row in ipairs(out.r) do if row.id == fresh.id then row.times[1] = 99 end end
    eq(fresh.times[1], 7, "list gave a copy")
end

function T.test_long_cast_unrelated_target_cast_and_stop_leave_boss_alone()
    local _, RP = setup(); longRem(RP)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "a", 1); advance(1)
    G.same = false
    RP.OnEvent("UNIT_SPELLCAST_START", "target", "t", 9); advance(2)
    RP.OnEvent("UNIT_SPELLCAST_STOP", "target"); advance(3)
    eq(RP.LongGroups(), 1, "boss group untouched by the target's cast")
    advance(6); eq(#G.shown, 1)
end

function T.test_long_cast_two_bosses_within_window_stay_apart()
    local _, RP = setup(); longRem(RP)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "a", 1); advance(0.1)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss2", "b", 2)
    eq(RP.LongGroups(), 2, "two bosses, two casts")
    advance(5.5); eq(#G.shown, 2)
end

function T.test_long_cast_merged_target_stop_keeps_boss_cast()
    local _, RP = setup(); longRem(RP)
    RP.OnEvent("UNIT_SPELLCAST_START", "boss1", "a", 1); advance(0.1)
    RP.OnEvent("UNIT_SPELLCAST_START", "target", "a", 1)
    eq(RP.LongGroups(), 1, "same mob merged")
    advance(1); RP.OnEvent("UNIT_SPELLCAST_STOP", "target"); advance(6); eq(#G.shown, 1, "boss1 still casting")
end

function T.test_long_secs_clamped_and_booleans_coerced()
    local _, RP = setup()
    eq(RP.Add({ boss = "X", long_cast_secs = 99999 }).long_cast_secs, 120)
    eq(RP.Add({ boss = "X", long_cast_secs = -3 }).long_cast_secs, 0)
    RP.Configure({ on = "yes", utility = "no" })
    eq(RP.db().bar.on, false); eq(RP.db().bar.utility, false)
    G.combat = true
    local r = _G.TorporSim.Tools.reg["raidprep.set_strip"].run({ on = true })
    eq(r, "queued until combat ends")
end

-- F209: per-boss big hits (own logs, fitted on the site) counted from ENCOUNTER_START; your class defensive shows `lead` before
local function spells(known, cd)
    _G.C_Spell = { GetSpellInfo = function(n) if known[n] then return { spellID = known[n], iconID = 1000 + known[n] } end end,
        GetSpellCooldown = function(id) return { startTime = cd and cd[id] and 1 or 0, duration = cd and cd[id] or 0 } end }
    _G.IsPlayerSpell = function(id) for _, v in pairs(known) do if v == id then return true end end return false end
end

function T.test_bighits_validated_and_capped()
    local _, RP = setup()
    eq(RP.SetBigHits({ { enc = 5, boss = "Anub", raid = "Hyjal Summit", times = { 30, "x", -1, 10, 9999, 20 } } }), 1)
    local h = RP.BigHits(5, "Anub"); eq(table.concat(h, ","), "10,20,30", "sorted, junk dropped")
    eq(RP.SetBigHits({ { enc = 6, boss = "Ragnaros", raid = "Molten Core", times = { 10 } }, { enc = 7, boss = "Huhuran", raid = "Temple of Ahn'Qiraj", times = { 10 } },
        { enc = 8, boss = "Nef", raid = "Blackwing Lair", times = { 10 } } }), 0, "excluded raids never stored")
    eq(RP.BigHits(6, "Ragnaros"), nil)
    eq(RP.SetBigHits({ { enc = 9, boss = "A", raid = "Temple of Ahn\226\128\153Qiraj", times = { 1 } }, { enc = 10, boss = "B", raid = "Ahn'Qiraj Temple", times = { 1 } },
        { enc = 11, boss = "C", raid = "MOLTEN CORE (10)", times = { 1 } }, { enc = 12, boss = "D", raid = "Zul'Gurub", times = { 1 } },
        { enc = 13, boss = "E", raid = "Blackwing Lair", times = { 1 } }, { enc = 14, boss = "F", times = { 1 } }, { enc = 15, boss = "G", raid = 5, times = { 1 } } }), 0, "variants and missing raid dropped")
    eq(RP.SetBigHits({ { enc = 16, boss = "Hyjal", raid = "Hyjal", times = { 1 } } }), 1)
    eq(RP.SetBigHits("junk"), 1, "non-table keeps the store"); eq(RP.BigHits(16, "Hyjal")[1], 1)
    RP.db().bigHits = { { enc = 1, boss = "X", raid = "Molten Core", times = { 5 } }, { enc = 2, boss = "Y", raid = "Hyjal Summit", times = { 5 } }, { enc = 3, boss = "Z", times = { 5 } } }
    eq(RP.BigHits(1, "X"), nil, "re-checked on read"); eq(RP.BigHits(3, "Z"), nil); assert(RP.BigHits(2, "Y"))
    local many = {}; for i = 1, 200 do many[i] = { enc = 100 + i, boss = "B" .. i, times = { i } } end
    assert(RP.SetBigHits(many) <= 60, "capped")
end

function T.test_bighits_cue_shows_class_defensive_3s_before()
    local _, RP = setup(); spells({ ["Power Word: Shield"] = 17 })
    RP.SetBigHits({ { enc = 1, boss = "X", raid = "Hyjal Summit", times = { 20, 50 } } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10)
    advance(60)
    eq(#G.shown, 2); eq(G.shown[1].at, 17); eq(G.shown[2].at, 47); eq(G.shown[1].dur, 3)
    local e = RP.shown[1]; eq(e.cue.name, "Power Word: Shield"); eq(e.cue.icon, 1017)
end

function T.test_bighits_nothing_known_or_on_cooldown_gives_potion_line()
    local _, RP = setup(); spells({})
    RP.SetBigHits({ { enc = 1, boss = "X", raid = "Hyjal Summit", times = { 10 } } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10); advance(10)
    eq(RP.shown[1].cue.potion, true)
    RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 1)
    spells({ ["Power Word: Shield"] = 17 }, { [17] = 4 }) -- known but cooling down, out of combat
    RP.shown = {}; RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10); advance(20)
    eq(RP.shown[1].cue.potion, true, "on cooldown out of combat")
end

function T.test_bighits_defensive_reminder_wins_and_toggle_off()
    local _, RP = setup(); spells({})
    RP.SetBigHits({ { enc = 1, boss = "X", raid = "Hyjal Summit", times = { 10 } } })
    RP.Add({ boss = "X", kind = "defensive", times = { 30 } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10); advance(40)
    eq(#G.shown, 1, "own defensive reminder replaces the fitted one"); eq(G.shown[1].at, 27)
    RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 1)
    RP.Remove(RP.db().reminders[1].id); RP.SetDefCue(false); G.shown = {}
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10); advance(100); eq(#G.shown, 0, "cue off")
end

function T.test_bighits_cancelled_at_end_and_corrupt_store()
    local _, RP = setup(); spells({})
    RP.SetBigHits({ { enc = 1, boss = "X", raid = "Hyjal Summit", times = { 30 } } })
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10); RP.OnEvent("ENCOUNTER_END", 1, "X", 1, 10, 0); advance(40); eq(#G.shown, 0)
    _G.TorporSimDB.raidPrep.bigHits = "junk"; RP.db().bigHits = "junk"
    RP.OnEvent("ENCOUNTER_START", 1, "X", 1, 10) -- must not raise
    _G.TorporSimDB.raidPrep = { bigHits = { { enc = 1, boss = "X", raid = "Zul'Gurub", times = { 1 } }, "junk" } }
    eq(#RP.db().bigHits, 0, "first-load sanitise drops excluded and junk")
end

function T.test_bighits_john_tools()
    local ns, RP = setup()
    RP.SetBigHits({ { enc = 1, boss = "X", raid = "Hyjal Summit", times = { 10 } } })
    RP.db().bigHits[2] = { enc = 2, boss = "Bad", raid = "Blackwing Lair", times = { 3 } }
    local r = ns.Tools.reg["raidprep.bighits"].run({}); eq(#r, 1, "excluded entry hidden"); eq(r[1].boss, "X"); eq(r[1].times[1], 10)
    eq(ns.Tools.reg["raidprep.bighits"].kind, "read")
    ns.Tools.reg["raidprep.set_defcue"].run({ on = false }); eq(RP.DefCue(), false)
    eq(ns.Tools.reg["raidprep.set_defcue"].kind, "action")
end

return F.wrap(T)
