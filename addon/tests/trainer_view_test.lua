-- F311: our trainer plan inside ClassTrainerFrame (TrainerView.lua). Planned/next/skip/downrank marks beside the rows, a cost total
-- strip, hooksecurefunc on the update function only, never Hide a Blizzard frame, graceful no-op when the frame is missing, toggle back.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local T = {}
local G0 = {}
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

-- id, name, rank, state, level, cost
local SVC = { { 0, "Heal", "Rank 1", "used", 1, 0 }, { 101, "Heal", "Rank 2", "available", 4, 100 }, { 203, "Smite", "Rank 3", "available", 20, 300 },
    { 301, "Bolt", "Rank 1", "unavailable", 22, 500 }, { 400, "Far", "Rank 1", "unavailable", 30, 900 } }

local function setup(o)
    o = o or {}
    clean()
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.UnitLevel = function() return 20 end
    _G.UnitClass = function() return "Priest", "PRIEST" end
    _G.GetMoney = function() return o.money or 450 end
    _G.InCombatLockdown = function() return false end
    _G.IsTradeskillTrainer = function() return false end
    _G.GetNumTrainerServices = function() return #SVC end
    _G.GetTrainerServiceInfo = function(i) local s = SVC[i]; return s[2], s[4], s[3] end
    _G.GetTrainerServiceLevelReq = function(i) return SVC[i][5] end
    _G.GetTrainerServiceCost = function(i) return SVC[i][6] end
    _G.C_TooltipInfo = { GetTrainerService = function(i) return { id = SVC[i][1] } end }
    local ns = Mock.load("Settings", "Tools", "Log", "DownRank", "TrainerView")
    return ns, ns.TrainerView
end

-- a Blizzard-like trainer frame with 3 rows and an update function; Hide/SetScript on it are errors
local function blizz()
    local f = _G.CreateFrame("Frame", "ClassTrainerFrame", _G.UIParent)
    f:Show()
    local rows = {}
    for i = 1, 3 do
        local r = _G.CreateFrame("Button", "ClassTrainerSkill" .. i, f)
        r:SetID(i + 0) -- service index
        r:Show()
        rows[i] = r
    end
    local calls = 0
    _G.ClassTrainerFrame_Update = function() calls = calls + 1 end
    local orig = _G.ClassTrainerFrame_Update
    f.Hide = function() error("Hide() on a Blizzard frame") end
    return f, rows, orig, function() return calls end
end

function T.test_build_marks_totals_skip_short()
    local ns, V = setup()
    local p = V.Build({ level = 20, money = 450 })
    eq(p.rows[2].kind, "planned"); eq(p.rows[3].kind, "planned"); eq(p.rows[4].kind, "next")
    eq(p.rows[1], nil, "learned row has no mark"); eq(p.rows[5], nil, "later rows have no mark")
    eq(p.planned.n, 2); eq(p.planned.cost, 400); eq(p.next.n, 1); eq(p.next.cost, 500)
    eq(p.short, 450, "900 needed, 450 held")
    V.Skip(203, true)
    p = V.Build({ level = 20, money = 450 })
    eq(p.rows[3].kind, "skip"); eq(p.planned.cost, 100, "skipped rows leave the total"); eq(p.skipped, 1); eq(p.short, 150)
    assert(_G.TorporSimCharDB.trainerPlan.ignore[203], "skip lives in the character DB (trainerPlan.ignore)")
end

function T.test_downrank_mark_from_bar_slots()
    local ns, V = setup()
    ns.DownRank.Stale = function() return { { name = "Heal", slot = 3, rank = 1, newRank = 2 } } end
    local p = V.Build({ level = 20, money = 0 })
    eq(p.rows[2].down, true, "bars hold an older Heal rank"); eq(p.rows[3].down, nil)
    eq(p.down, 1)
end

function T.test_attach_hooks_update_fn_only_and_marks_rows()
    local ns, V = setup()
    local f, rows, orig, calls = blizz()
    local hooked = {}
    local real = _G.hooksecurefunc
    _G.hooksecurefunc = function(n, fn) hooked[#hooked + 1] = n; return real(n, fn) end
    eq(V.Attach(), true)
    eq(#hooked, 1); eq(hooked[1], "ClassTrainerFrame_Update", "the update function only")
    eq(_G.ClassTrainerFrame_Update ~= orig, true, "hooksecurefunc wraps the global (the original runs inside): fine")
    _G.ClassTrainerFrame_Update() -- Blizzard updates its list: our hook refreshes the marks
    eq(calls(), 1, "Blizzard's own function still ran")
    local m2, m3 = V.MarkFor(2), V.MarkFor(3)
    assert(m2 and m2:IsShown(), "row 2 has a mark"); assert(m3 and m3:IsShown())
    eq(m2.kind, "planned"); eq(V.MarkFor(1) == nil or not V.MarkFor(1):IsShown(), true, "learned row: no mark")
    local s = V.Strip()
    assert(s and s.text:GetText():find("2 planned", 1, true), "strip: " .. tostring(s and s.text:GetText()))
    assert(s.text:GetText():find("g", 1, true) or s.text:GetText():find("s", 1, true), "cost total is coin text")
    eq(f:IsShown(), true, "Blizzard frame left showing")
    local p = V.Probe()
    eq(p.frame, true); eq(p.fn, "ClassTrainerFrame_Update"); eq(p.rows, 3)
    assert(_G.TorporSimDB.trainerView.seen, "frame seen once: remembered")
end

-- 4.20.1: Forever's ClassTrainerFrame (Blizzard_TrainerUI/Mainline) lists services in a tree ScrollBox: unnamed pooled rows, the service
-- index in the row's element data (node.data.skillIndex), category header rows without one; rows are re-initialised on scroll
-- (ClassTrainerFrame_InitServiceButton). The marks must follow those rows.
function T.test_forever_scrollbox_rows_get_marks()
    local ns, V = setup()
    local f = _G.CreateFrame("Frame", "ClassTrainerFrame", _G.UIParent); f:Show()
    local rows = {}
    local function row(data) local r = _G.CreateFrame("Button", nil, f); r:Show(); r.GetElementData = function() return { data = data } end; rows[#rows + 1] = r; return r end
    row({ categoryInfo = { name = "Holy" } }); row({ skillIndex = 2 }); row({ skillIndex = 3 }); row({ skillIndex = 4 })
    f.ScrollBox = { ForEachFrame = function(_, fn) for _, r in ipairs(rows) do fn(r) end end }
    _G.ClassTrainerFrame_Update = function() end
    _G.ClassTrainerFrame_InitServiceButton = function(btn, data) btn.GetElementData = function() return data end end
    eq(V.Attach(), true)
    assert(V.MarkFor(2) and V.MarkFor(2):IsShown(), "row for service 2 marked"); eq(V.MarkFor(2).kind, "planned")
    eq(V.MarkFor(4).kind, "next")
    eq(V.Probe().rows, 4)
    -- scrolling: the pool re-uses the row of service 2 for service 3's neighbour 4... and back
    _G.ClassTrainerFrame_InitServiceButton(rows[2], { data = { skillIndex = 4 } }); _G.ClassTrainerFrame_InitServiceButton(rows[4], { data = { skillIndex = 2 } })
    W.Advance(0.1)
    eq(V.MarkFor(2).kind, "planned"); eq(V.MarkFor(4).kind, "next")
    assert(V.MarkFor(2) == V.state.marks[rows[4]], "the mark moved with the re-used row")
    -- the list shrinks (a category collapsed): the pool releases a row; its mark must not stay on screen
    local gone = table.remove(rows, 2)
    _G.ClassTrainerFrame_InitServiceButton(rows[2], { data = { skillIndex = 3 } }); W.Advance(0.1)
    eq(V.state.marks[gone]:IsShown(), false, "a released row's mark is hidden")
end

function T.test_no_frame_is_a_quiet_noop()
    local ns, V = setup()
    eq(V.Attach(), false)
    V.Refresh() -- no error
    eq(V.Probe().frame, false)
    eq(V.Active(), false); eq(V.Replaces(), false, "no frame: the Levelling copy stays")
end

function T.test_frame_without_update_fn_still_marks_on_show_events()
    local ns, V = setup()
    local f = blizz(); _G.ClassTrainerFrame_Update = nil
    eq(V.Attach(), true, "frame alone is enough (events drive refresh)")
    V.OnEvent("TRAINER_UPDATE")
    assert(V.MarkFor(2) and V.MarkFor(2):IsShown())
    eq(V.Probe().fn, nil)
end

function T.test_toggle_back_hides_marks_and_restores_levelling_copy()
    local ns, V = setup()
    blizz(); V.Attach(); V.Refresh()
    local m = V.MarkFor(2)
    eq(V.Replaces(), true, "seen + on: the Levelling page defers to the trainer window")
    V.SetEnabled(false)
    eq(V.Replaces(), false, "off: the Levelling copy is back")
    assert(not m:IsShown(), "marks hidden")
    eq(V.Strip().text:GetText(), "", "no plan text")
    assert(V.Strip().btn, "the toggle stays reachable to switch on again")
    V.SetEnabled(true)
    assert(V.MarkFor(2):IsShown(), "marks back")
    eq(_G.ClassTrainerFrame:IsShown(), true, "Blizzard frame untouched throughout")
end

function T.test_mark_click_right_toggles_skip()
    local ns, V = setup()
    blizz(); V.Attach(); V.Refresh()
    V.MarkFor(3):GetScript("OnClick")(V.MarkFor(3), "RightButton")
    assert(_G.TorporSimCharDB.trainerPlan.ignore[203], "right-click skips the spell")
    eq(V.MarkFor(3).kind, "skip")
    V.MarkFor(3):GetScript("OnClick")(V.MarkFor(3), "RightButton")
    eq(_G.TorporSimCharDB.trainerPlan.ignore[203], nil, "again: back on the plan")
end

function T.test_tools_registered_safe()
    local ns, V = setup()
    for _, n in ipairs({ "trainer.plan", "trainer.skip", "trainer.overlay", "trainer.probe" }) do
        local d = ns.Tools.reg[n]; assert(d, n .. " registered"); assert(d.kind ~= "prepare", n .. " is not a protected action")
    end
    local r = ns.Tools.reg["trainer.plan"].run({})
    eq(r.planned, 2); eq(r.cost, 900); assert(#r.rows <= 8)
    eq(ns.Tools.reg["trainer.skip"].run({ id = 203, on = true }), true)
    eq(ns.Tools.reg["trainer.plan"].run({}).planned, 1)
    eq(ns.Tools.reg["trainer.overlay"].run({ on = false }), true)
    eq(V.Enabled(), false)
end

function T.test_no_forbidden_glyphs_or_percent_d()
    local h = assert(io.open(Mock.addon_dir .. "/TrainerView.lua")); local s = h:read("*a"); h:close()
    assert(not s:find("\226\156\147") and not s:find("\226\134\146") and not s:find("\226\137\136"), "no check, arrow, approx glyph")
    assert(not s:find("%%d"), "%.0f, never %d")
    assert(not s:find("ClassTrainerFrame:Hide") and not s:find("f:Hide%(%)"), "never Hide a Blizzard frame")
end

function T.test_levelling_page_defers_to_overlay()
    local ns, V = setup()
    blizz(); V.Attach()
    local Where = ns.Where
    -- Where.lua is not loaded here: the helper that decides is Replaces(); Where tests cover the page
    eq(V.Replaces(), true)
end
-- review (Important, perf): the update hook fires on every scroll; the trainer is scanned once per TRAINER_UPDATE/SHOW, not per hook call
function T.test_hook_refresh_reuses_the_scan()
    local ns, V = setup()
    blizz(); V.Attach()
    local scans = 0
    local real = ns.Log.TrainerServices
    ns.Log.TrainerServices = function(...) scans = scans + 1; return real(...) end
    V.OnEvent("TRAINER_UPDATE"); eq(scans, 1, "event: one scan")
    for _ = 1, 5 do _G.ClassTrainerFrame_Update() end
    eq(scans, 1, "five scroll updates reuse the scan")
    V.Skip(203, true); eq(scans, 1, "a skip needs no rescan")
    V.OnEvent("TRAINER_UPDATE"); eq(scans, 2)
end

-- leave _G as found: later test files start from a bare mock
for k, f in pairs(T) do
    T[k] = function() local ok, e = pcall(f); clean(); Mock.reset(); if not ok then error(e, 0) end end
end
return T
