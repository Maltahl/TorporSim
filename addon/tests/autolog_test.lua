-- F183: auto combat log to file inside raid instances (Raid.lua), setting autoCombatLog (default off), John tools autolog.*.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local logging, calls, lines, combat, inst

local function setup(o)
    o = o or {}
    Mock.reset({ name = "Maltahl" })
    inst = nil
    _G.IsInInstance = function() if inst then return true, inst end return false, "none" end
    logging, calls, lines, combat = o.logging or false, {}, {}, false
    _G.LoggingCombat = function(v)
        if o.noLog then return nil end
        if v ~= nil then calls[#calls + 1] = v and "on" or "off"; if not o.stuck then logging = v and true or false end end
        return logging
    end
    _G.InCombatLockdown = function() return combat end
    _G.print = function(s) lines[#lines + 1] = s end
    _G.CreateFrame = function() return setmetatable({}, { __index = function() return function() end end }) end
    local ns = Mock.load("Settings", "Raid", "Tools")
    _G.TorporSimDB = { settings = { autoCombatLog = o.on ~= false } }
    return ns
end
local function enter(_, kind) inst = kind end

function T.test_default_off_and_checkbox()
    local ns = setup({ on = false })
    _G.TorporSimDB = {}
    assert(ns.Settings.Defaults().autoCombatLog == false, "default off")
    local found
    for _, c in ipairs(ns.Settings.CHECKS) do if c[1] == "autoCombatLog" then found = true end end
    assert(found, "settings checkbox")
end

function T.test_starts_in_raid_stops_on_leave_one_line_each()
    local ns = setup()
    enter(st, "raid"); ns.Raid.AutoLogUpdate()
    assert(logging and #calls == 1 and calls[1] == "on", "started")
    assert(#lines == 1, "one chat line")
    ns.Raid.AutoLogUpdate()
    assert(#calls == 1, "only toggle when state differs")
    enter(st, nil); ns.Raid.AutoLogUpdate()
    assert(not logging and calls[2] == "off" and #lines == 2, "stopped on leave")
end

function T.test_dungeon_and_off_setting_untouched()
    local ns = setup()
    enter(st, "party"); ns.Raid.AutoLogUpdate()
    assert(#calls == 0, "dungeon is not a raid")
    ns = setup({ on = false })
    enter(st, "raid"); ns.Raid.AutoLogUpdate()
    assert(#calls == 0 and #lines == 0, "setting off: nothing")
end

function T.test_user_already_logging_stays_on()
    local ns = setup({ logging = true })
    enter(st, "raid"); ns.Raid.AutoLogUpdate()
    assert(#calls == 0, "no toggle")
    enter(st, nil); ns.Raid.AutoLogUpdate()
    assert(#calls == 0 and logging, "user's own log is not turned off")
end

function T.test_not_in_combat_retry_after()
    local ns = setup()
    combat = true; enter(st, "raid"); ns.Raid.AutoLogUpdate()
    assert(#calls == 0, "waits for out of combat")
    combat = false; ns.Raid.AutoLogUpdate()
    assert(#calls == 1, "starts after combat")
end

function T.test_missing_api_and_failure_are_quiet()
    local ns = setup({ noLog = true })
    enter(st, "raid"); ns.Raid.AutoLogUpdate()
    assert(#calls == 0 and #lines == 0, "no API: nothing")
    ns = setup({ stuck = true })
    enter(st, "raid"); assert(pcall(ns.Raid.AutoLogUpdate))
    assert(#lines == 1 and not ns.Raid.AutoLogStatus().ours, "failed start: one line, not ours")
    _G.LoggingCombat = function() error("boom") end
    assert(pcall(ns.Raid.AutoLogUpdate))
end

function T.test_disable_while_in_raid_stops_ours()
    local ns = setup()
    enter(st, "raid"); ns.Raid.AutoLogUpdate()
    _G.TorporSimDB.settings.autoCombatLog = false
    ns.Raid.AutoLogUpdate()
    assert(not logging and calls[2] == "off", "off when the user disables it")
end

function T.test_john_tools()
    local ns = setup({ on = false })
    local d = ns.Tools.reg["autolog.status"]
    assert(d and d.kind == "read" and not ns.Tools.ProtectedName("autolog.status"))
    local r = ns.Tools.Call("autolog.status", {})
    assert(r.ok and r.r.setting == false and r.r.logging == false, tostring(r.err))
    assert(ns.Tools.reg["autolog.enable"] and ns.Tools.reg["autolog.disable"], "enable/disable registered")
    assert(not ns.Tools.ProtectedName("autolog.enable") and not ns.Tools.ProtectedName("autolog.disable"))
end

function T.test_no_excluded_raid_names()
    for _, f in ipairs({ "Raid.lua" }) do
        local h = io.open(Mock.addon_dir .. "/" .. f):read("*a")
        local blk = h:match("F183.-F183 end") or ""
        for _, w in ipairs({ "Molten", "Blackwing", "Zul", "Ahn" }) do assert(not blk:find(w), w) end
    end
end
return T
