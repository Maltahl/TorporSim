-- F071: sync-freshness dot + "Sync & Reload" toast. Only where TorporSync runs on this PC (TorporSimSync.syncer): the guild data
-- loaded at the last /reload ages; past 30 min a reload in downtime (taxi, inn, AH/mail just closed; never in combat, a group or
-- a queue: Governor.Downtime) syncs both ways. Never reloads by itself: the toast's button is the player's click.
local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local toasts, down
local function setup(age)
    local ns = F.setup()
    _G.TorporSimSync = age and { syncer = true, ts = F.NOW - age } or nil
    toasts, down = {}, true
    ns.Governor = { Downtime = function() return down end }
    ns.Theme.Toast = function(title, text) toasts[#toasts + 1] = title .. ": " .. text; return { frame = nil } end
    return ns.Updates
end

function T.test_state_by_age()
    local U = setup(nil)
    eq(U.SyncState().state, "none", "not a syncer: no dot")
    U = setup(600); local s = U.SyncState(); eq(s.state, "fresh"); eq(s.age, 600)
    U = setup(3600); eq(U.SyncState().state, "stale")
    eq(U.SyncLine(U.SyncState()), "Guild data loaded 1 h ago. TorporSync runs here: a /reload syncs it (TorporSim asks in downtime).")
    eq(U.SyncLine({ state = "none" }), nil)
end

function T.test_age_wording()
    local U = setup(20)
    eq(U.SyncLine(U.SyncState()), "Guild data loaded just now. TorporSync runs here: a /reload syncs it (TorporSim asks in downtime).", "not 0 min")
    U = setup(600); assert(U.SyncLine(U.SyncState()):find("loaded 10 min ago.", 1, true))
    U = setup(47 * 3600); assert(U.SyncLine(U.SyncState()):find("loaded 47 h ago.", 1, true))
    U = setup(5 * 86400 + 7200); assert(U.SyncLine(U.SyncState()):find("loaded 5 d ago.", 1, true), U.SyncLine(U.SyncState()))
    U.SyncNudge(); assert(toasts[1]:find("Guild data loaded 5 d ago.", 1, true), toasts[1])
end

function T.test_nudge_only_stale_in_downtime_once()
    local U = setup(600)
    eq(U.SyncNudge(), false, "fresh: nothing"); eq(#toasts, 0)
    U = setup(3600)
    down = false
    eq(U.SyncNudge(), false, "not downtime (combat, group, queue or busy)")
    down = true
    eq(U.SyncNudge(), true); eq(#toasts, 1)
    assert(toasts[1]:find("Sync & Reload", 1, true), toasts[1])
    eq(U.SyncNudge(), false, "once per 30 min")
    F.NOW = F.NOW + 1801
    eq(U.SyncNudge(), true, "again after 30 min")
    F.NOW = F.NOW - 1801
end

function T.test_never_reloads_by_itself()
    local U = setup(3600)
    local reloaded = false
    _G.ReloadUI = function() reloaded = true end
    _G.C_UI = { Reload = function() reloaded = true end }
    U.SyncNudge()
    eq(reloaded, false)
end

return F.wrap(T)
