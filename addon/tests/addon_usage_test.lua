-- F164: addon memory/CPU lines in the /tsim bug report. Pure formatting + guarded collection + John read tool.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ADDONS = { "TorporSim", "Details", "WeakAuras", "Bagnon", "Plater", "Off", "Dead" }
local function setup(o)
    o = o or {}
    Mock.reset()
    _G.print = function() end
    local ns = Mock.load("Json", "Settings", "Tools", "Diagnostics")
    local calls = { upd = 0, cpuupd = 0 }
    local mem = o.mem or { TorporSim = 2560, Details = 51200, WeakAuras = 20480, Bagnon = 4096, Plater = 8192, Off = 999999, Dead = 1 }
    _G.C_AddOns = {
        GetNumAddOns = function() return #ADDONS end,
        GetAddOnInfo = function(i) return ADDONS[i], "T" .. i end,
        IsAddOnLoaded = function(n) return n ~= "Off" end,
        GetAddOnMemoryUsage = function(n) return mem[n] end,
        GetAddOnCPUUsage = function(n) return (o.cpu or {})[n] end,
        UpdateAddOnMemoryUsage = function() calls.upd = calls.upd + 1 end,
        UpdateAddOnCPUUsage = function() calls.cpuupd = calls.cpuupd + 1 end,
    }
    _G.GetCVar = function(k) if k == "scriptProfile" then return o.profile or "0" end end
    _G.InCombatLockdown = function() return o.combat or false end
    _G.GetTime = function() return 0 end
    return ns.Diagnostics, calls, ns
end

function T.test_format_kb_mb_never_d()
    local D = setup()
    eq(D.FormatKB(512.4), "512 KB"); eq(D.FormatKB(0), "0 KB")
    eq(D.FormatKB(1536), "1.5 MB"); eq(D.FormatKB(51200), "50.0 MB")
    eq(D.FormatKB(2560.7), "2.5 MB")
    eq(D.FormatKB(nil), "?"); eq(D.FormatKB("x"), "?"); eq(D.FormatKB(0 / 0), "?"); eq(D.FormatKB(-5), "?")
    eq(D.FormatMs(12.34), "12.3 ms"); eq(D.FormatMs(nil), "?")
end

function T.test_lines_memory_top_others_and_cpu_off()
    local D, calls = setup()
    local lines = D.AddonLines({ top = 3 })
    local s = table.concat(lines, "\n")
    eq(calls.upd, 1, "memory refreshed once")
    assert(lines[1]:find("TorporSim", 1, true) and lines[1]:find("2.5 MB", 1, true), s)
    assert(s:find("CPU profiling off", 1, true), s)
    assert(s:find("Details", 1, true) and s:find("WeakAuras", 1, true) and s:find("Plater", 1, true), s)
    assert(not s:find("Bagnon", 1, true), "only the top 3: " .. s)
    assert(not s:find("Off", 1, true), "not loaded addons are left out")
    assert(s:find("Details") < s:find("WeakAuras"), "biggest first")
    assert(not s:find("%%d"), s)
end

function T.test_cpu_only_when_profiling_on()
    local D, calls = setup({ profile = "1", cpu = { TorporSim = 12.34, Details = 400, WeakAuras = 80 } })
    local s = table.concat(D.AddonLines({ top = 2 }), "\n")
    assert(s:find("12.3 ms", 1, true) and s:find("400.0 ms", 1, true), s)
    assert(not s:find("profiling off", 1, true), s)
    eq(calls.cpuupd, 1)
    local D2, c2 = setup({ profile = "0", cpu = { TorporSim = 5 } })
    D2.AddonLines({})
    eq(c2.cpuupd, 0, "CPU never touched with the CVar off")
    eq(_G.GetCVar("scriptProfile"), "0", "CVar never forced")
end

function T.test_no_refresh_in_combat_and_once_per_report()
    local D, calls = setup({ combat = true })
    local s = table.concat(D.AddonLines({}), "\n")
    eq(calls.upd, 0, "no UpdateAddOnMemoryUsage in combat")
    assert(s:find("TorporSim", 1, true), "still reads the last values")
    local D2, c2 = setup()
    D2.Report(); eq(c2.upd, 1, "report refreshes once")
end

function T.test_missing_apis_and_values_never_throw()
    local D = setup({ mem = { TorporSim = nil, Details = "junk" } })
    local s = table.concat(D.AddonLines({}), "\n")
    assert(s:find("TorporSim: ?", 1, true) or s:find("TorporSim ?", 1, true), s)
    _G.C_AddOns = nil; _G.GetNumAddOns = nil
    local lines = D.AddonLines({})
    assert(type(lines) == "table" and #lines >= 1)
    _G.C_AddOns = { GetNumAddOns = function() error("boom") end }
    assert(type(D.AddonLines({})) == "table")
    assert(type(D.Report()) == "string")
end

function T.test_privacy_folder_names_only()
    ADDONS[#ADDONS + 1] = "Bad\nName|cffff0000 C:\\Users\\Jane\\x"
    local D = setup()
    local s = table.concat(D.AddonLines({ top = 20 }), "\n")
    ADDONS[#ADDONS] = nil
    assert(not s:find("\\", 1, true) and not s:find("|", 1, true) and not s:find("Jane", 1, true), s)
    assert(not s:find("T1", 1, true), "titles are not listed")
end

function T.test_john_tool_is_a_read()
    local _, _, ns = setup()
    local def = ns.Tools.reg["addons.usage"]
    assert(def and def.kind == "read", "addons.usage registered as read")
    local r = ns.Tools.Call("addons.usage", {})
    assert(r and r.ok, "tool runs")
    assert(type(r.r.lines) == "table")
end
return T
