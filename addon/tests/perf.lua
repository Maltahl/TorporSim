-- F222: perf/garbage harness for combat paths. Perf.measure(fn) warms up 10 runs, then times 200 runs with the collector stopped:
-- -> {ms = average ms per run, kb = KB of garbage per run}. Perf.check(name, fn, budget) asserts both against budget * SLACK
-- (env TSIM_PERF_SLACK, default 2: CI and the capped dev box are slower). Perf.widgets(frame) counts widget calls on a stub frame,
-- so "an update with nothing changed makes no SetPoint/SetText" can be tested.
local Perf = {}
Perf.SLACK = tonumber(os.getenv("TSIM_PERF_SLACK")) or 2

function Perf.measure(fn, runs)
    runs = runs or 200
    for _ = 1, 10 do fn() end
    collectgarbage("collect"); collectgarbage("stop")
    local kb0, t0 = collectgarbage("count"), os.clock()
    for _ = 1, runs do fn() end
    local t1, kb1 = os.clock(), collectgarbage("count")
    collectgarbage("restart")
    return { ms = (t1 - t0) * 1000 / runs, kb = (kb1 - kb0) / runs }
end

-- budget = {ms = ..., kb = ...}; kb = 0 means "no garbage" (a few bytes of timer noise allowed)
function Perf.check(name, fn, budget)
    local r = Perf.measure(fn)
    local ms, kb = budget.ms * Perf.SLACK, math.max(budget.kb * Perf.SLACK, 0.01)
    assert(r.ms <= ms, string.format("%s: %.4f ms per run > budget %.4f ms", name, r.ms, ms))
    assert(r.kb <= kb, string.format("%s: %.3f KB garbage per run > budget %.3f KB", name, r.kb, kb))
    return r
end

-- wraps the widget setters of a stub frame; -> counter table {SetPoint = n, ...}, reset with Perf.zero(counter)
local SETTERS = { "SetPoint", "ClearAllPoints", "SetSize", "SetWidth", "SetHeight", "SetText", "SetFont", "SetTextColor", "SetTexture", "Show", "Hide" }
function Perf.widgets(frame)
    local c = {}
    for _, m in ipairs(SETTERS) do
        local orig = frame[m]
        if type(orig) == "function" then
            c[m] = 0
            frame[m] = function(self, ...) c[m] = c[m] + 1; return orig(self, ...) end
        end
    end
    return c
end
function Perf.total(c) local n = 0; for _, v in pairs(c) do n = n + v end; return n end
function Perf.zero(c) for k in pairs(c) do c[k] = 0 end end
return Perf
