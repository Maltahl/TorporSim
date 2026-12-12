-- F222: static module-boundary test. A line that runs at load (column 0, not a function body) may use a module only when the TOC
-- loads that module earlier, or behind a nil guard ("ns.X and", "if ns.X then", "ns.X or"). Otherwise a module loaded later, or one
-- that failed to load, breaks this file at login, and with it every part after it.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function toc()
    local files = {}
    for l in assert(io.open(Mock.addon_dir .. "/TorporSim.toc")):read("*a"):gmatch("[^\r\n]+") do
        local f = l:match("^([%w_]+)%.lua$"); if f then files[#files + 1] = f end
    end
    return files
end
local function read(f) local h = io.open(Mock.addon_dir .. "/" .. f .. ".lua"); if not h then return nil end; local s = h:read("*a"); h:close(); return s end

-- -> {"File:line ns.X (defined in Y)"} for every unguarded load-time use of a module not yet loaded
function T.Violations(files, src)
    local defAt = {}
    for i, f in ipairs(files) do
        local s = src(f)
        if s then for m in ("\n" .. s):gmatch("\nns%.([%w_]+)%s*=[^=]") do defAt[m] = defAt[m] or i end end
    end
    local bad = {}
    for i, f in ipairs(files) do
        local s, n = src(f), 0
        for line in ((s or "") .. "\n"):gmatch("(.-)\n") do
            n = n + 1
            local code = line:gsub("%-%-.*$", ""):gsub("function%s*%b()(.-)end", "") -- inline function bodies run later
            if code:match("^%S") and not code:match("^local function") and not code:match("^function") and not code:match("^end") then
                for m in code:gmatch("ns%.([%w_]+)%.") do
                    local d = defAt[m]
                    local guarded = code:find("ns%." .. m .. " and") or code:find("if ns%." .. m .. " then") or code:find("ns%." .. m .. " or")
                    if (not d or d > i) and not guarded then bad[#bad + 1] = f .. ":" .. n .. " ns." .. m .. " (defined in " .. tostring(d and files[d]) .. ")" end
                end
            end
        end
    end
    return bad
end

function T.test_load_time_uses_only_loaded_modules()
    local bad = T.Violations(toc(), read)
    assert(#bad == 0, "unguarded load-time use of a later module:\n" .. table.concat(bad, "\n"))
end

function T.test_checker_catches_a_later_module()
    local src = { A = "local _, ns = ...\nns.A = {}\nns.B.Go()\nif ns.B then ns.B.Go() end\nlocal x = ns.B and ns.B.y\n", B = "local _, ns = ...\nns.B = {}\nns.A.Go()\n" }
    local bad = T.Violations({ "A", "B" }, function(f) return src[f] end)
    assert(#bad == 1 and bad[1]:find("^A:3 ns%.B"), table.concat(bad, "; "))
end

return { test_load_time_uses_only_loaded_modules = T.test_load_time_uses_only_loaded_modules, test_checker_catches_a_later_module = T.test_checker_catches_a_later_module }
