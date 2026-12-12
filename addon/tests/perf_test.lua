-- F222: the perf/garbage harness (perf.lua) on the paths that run while you play: every addon message (Codec.Parse, Comm.OnAddonMsg),
-- the Escape key handler, and the harness checking itself. Budgets are per run; TSIM_PERF_SLACK scales them (default 2).
local dir = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Perf = dofile(dir .. "/perf.lua")
local F = dofile(dir .. "/comm_fixture.lua")
local T = {}

function T.test_harness_sees_garbage_and_time()
    local keep
    local r = Perf.measure(function() keep = { 1, 2, 3, {} } end)
    assert(r.kb > 0.03, "a table per run is garbage: " .. r.kb)
    local n = 0
    local r2 = Perf.measure(function() n = n + 1 end)
    assert(r2.kb < 0.01, "no allocation, no garbage: " .. r2.kb)
    assert(not pcall(Perf.check, "alloc", function() keep = {} end, { ms = 1, kb = 0 }), "check fails on garbage over budget")
end

function T.test_widget_counter_counts_setters()
    local f = { SetPoint = function() end, SetText = function() end }
    local c = Perf.widgets(f)
    f:SetPoint("TOP"); f:SetText("x"); f:SetText("y")
    assert(c.SetPoint == 1 and c.SetText == 2 and Perf.total(c) == 3)
    Perf.zero(c); assert(Perf.total(c) == 0)
end

function T.test_codec_parse_budget()
    local ns = F.setup()
    local frame = ns.Codec.Frames("P", "abcd1234", "1;2;3;4;5")[1]
    Perf.check("Codec.Parse", function() return ns.Codec.Parse(frame) end, { ms = 0.02, kb = 0.5 })
end

function T.test_comm_receive_budget()
    local ns = F.setup()
    local C = ns.Comm
    C.IN_PER_SENDER, C.IN_TOTAL = 1e9, 1e9 -- the rate cap would drop most runs and make it look cheap
    local hello = "1|H|abcd1234|1|1|4.20.0;;0"
    Perf.check("Comm.OnAddonMsg hello", function() C.OnAddonMsg("TorporSim", hello, "GUILD", "Alice-Realm") end, { ms = 0.1, kb = 2 })
    Perf.check("Comm.OnAddonMsg dropped stranger", function() C.OnAddonMsg("TorporSim", hello, "GUILD", "Stranger-X") end, { ms = 0.05, kb = 0.5 })
end

function T.test_escape_key_no_garbage()
    local ns = F.setup()
    _G.InCombatLockdown = function() return false end
    local f = { EnableKeyboard = function() end, SetPropagateKeyboardInput = function() end, Hide = function() end, scripts = {} }
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:HookScript(n, fn) self.scripts[n] = fn end
    ns.Theme.EscClose(f)
    local key = f.scripts.OnKeyDown
    Perf.check("EscClose OnKeyDown (other key)", function() key(f, "W") end, { ms = 0.005, kb = 0 })
end

return F.wrap(T)
