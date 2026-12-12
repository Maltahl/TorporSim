-- AltTasks.lua (F275): the alt task list. Ready profession cooldowns (a shared timer is one row), mail waiting, the shopping list;
-- out of combat only; ignore until login; two-click clear; John tools carry counts and booleans only (no alt names, gold, mail).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local NOW = 1000000
local function setup(chars, over)
    over = over or {}
    Mock.reset()
    _G.print = function() end
    _G.time = function() return NOW end
    _G.InCombatLockdown = function() return over.combat or false end
    _G.TorporSimDB = { chars = chars or {} }
    _G.TorporSimCharDB = { shopping = { lines = over.shop or {} } }
    local ns = Mock.load("Json", "Settings", "Tools", "AltTasks")
    ns.CharKey = function() return "Me-Realm" end
    return ns, ns.AltTasks
end

local function alts()
    return {
        ["Me-Realm"] = { name = "Me", cds = { [1] = NOW - 5 } },
        ["Bob-Realm"] = { name = "Bob", cds = { [10] = NOW - 100, [11] = NOW - 100, [12] = NOW + 5000 }, mailIn = { { items = 1, money = 0 } } },
        ["Cy-Realm"] = { name = "Cy", mailIn = { { items = 0, money = 0 } } },
    }
end

function T.test_shared_timer_cooldowns_one_row()
    local _, A = setup(alts())
    local rows = A.Rows(NOW)
    local bob
    for _, r in ipairs(rows) do if r.kind == "cd" and r.key == "Bob-Realm" then bob = r end end
    assert(bob, "bob has a ready cooldown row")
    eq(bob.more, 1, "two recipes on one timer = first + 1 more")
end

function T.test_ready_when_read_counts_as_read_time()
    local _, A = setup({ ["Me-Realm"] = { cds = { [1] = NOW } } })
    local rows = A.Rows(NOW)
    eq(#rows, 1, "ready exactly at the read time")
    eq(rows[1].readyAt, NOW)
    local _, A2 = setup({ ["Me-Realm"] = { cds = { [1] = NOW + 1 } } })
    eq(#A2.Rows(NOW), 0, "one second early is not ready")
end

function T.test_expired_letters_are_not_waiting()
    local c = { ["Old-Realm"] = { name = "Old", mailIn = { { items = 2, money = 0, expiresAt = NOW - 10 } } },
                ["New-Realm"] = { name = "New", mailIn = { { items = 2, money = 0, expiresAt = NOW + 1000 } } } }
    local _, A = setup(c)
    local kinds = {}
    for _, r in ipairs(A.Rows(NOW)) do kinds[r.kind .. ":" .. r.key] = true end
    assert(not kinds["mail:Old-Realm"], "a letter past its expiry is gone")
    assert(kinds["mail:New-Realm"], "a live letter still waits")
end

function T.test_mail_waiting_and_shopping_rows_mine_first()
    local _, A = setup(alts(), { shop = { { id = 5, need = 3 } } })
    local rows = A.Rows(NOW)
    local kinds = {}
    for _, r in ipairs(rows) do kinds[r.kind .. ":" .. r.key] = r end
    assert(kinds["mail:Bob-Realm"], "mail with an item waits")
    assert(not kinds["mail:Cy-Realm"], "an empty letter is nothing")
    assert(kinds["shop:Me-Realm"], "shopping list")
    assert(rows[1].mine and rows[1].now, "the logged-in character acts first: do-this-now card")
    assert(not rows[#rows].mine and rows[#rows].logout, "others carry a log-out hint")
end

function T.test_hidden_in_combat()
    local _, A = setup(alts(), { combat = true })
    eq(#A.Rows(NOW), 0, "no rows in combat")
    eq(A.NextDue(NOW), nil, "no timer in combat")
end

function T.test_no_timer_when_off()
    local ns, A = setup(alts())
    eq(A.NextDue(NOW), 5000, "next due cooldown")
    ns.Settings.Set("altTasks", false)
    eq(#A.Rows(NOW), 0, "off = empty")
    eq(A.NextDue(NOW), nil, "off = no timer")
end

function T.test_ignore_until_that_character_logs_in()
    local _, A = setup(alts())
    A.Ignore("Bob-Realm")
    for _, r in ipairs(A.Rows(NOW)) do assert(r.key ~= "Bob-Realm", "ignored") end
    A.OnLogin("Bob-Realm")
    local seen = false
    for _, r in ipairs(A.Rows(NOW)) do if r.key == "Bob-Realm" then seen = true end end
    assert(seen, "back after its login")
end

function T.test_two_click_clear_of_a_cooldown_row()
    local ns, A = setup(alts())
    local row
    for _, r in ipairs(A.Rows(NOW)) do if r.kind == "cd" and r.key == "Bob-Realm" then row = r end end
    eq(A.Clear(row, NOW), "armed", "first click arms")
    assert(_G.TorporSimDB.chars["Bob-Realm"].cds[10], "nothing gone yet")
    eq(A.Clear(row, NOW + 1), "cleared", "second click clears")
    assert(not _G.TorporSimDB.chars["Bob-Realm"].cds[10] and not _G.TorporSimDB.chars["Bob-Realm"].cds[11], "both recipes of the timer")
    assert(_G.TorporSimDB.chars["Bob-Realm"].cds[12], "the later cooldown stays")
    local _, A2 = setup(alts())
    local r2
    for _, r in ipairs(A2.Rows(NOW)) do if r.kind == "cd" and r.key == "Bob-Realm" then r2 = r end end
    A2.Clear(r2, NOW)
    eq(A2.Clear(r2, NOW + 60), "armed", "an old arm expires")
end

function T.test_john_tools_counts_only_no_alt_data()
    local ns = setup(alts(), { shop = { { id = 5, need = 3 } } })
    local TL = ns.Tools
    local r = TL.Call("alttasks.summary", {})
    assert(r.ok, tostring(r.err))
    eq(r.r.cd, 2, "chars with a ready cooldown")
    eq(r.r.mail, 1, "chars with mail")
    eq(r.r.shop, 1, "shopping lines")
    eq(r.r.on, true)
    local j = ns.Json.encode(r.r)
    for _, bad in ipairs({ "Bob", "Cy", "Me", "Realm", "gold", "money" }) do assert(not j:find(bad, 1, true), "no " .. bad .. " in " .. j) end
    -- tool kinds: read + safe action, none prepared-only names
    eq(TL.List and true, true)
    local names = {}
    for _, t in ipairs(TL.List()) do names[t.name] = t end
    eq(names["alttasks.summary"].kind, "read")
    eq(names["alttasks.ignore_now"].kind, "action")
    eq(TL.Call("alttasks.ignore_now", {}).r, true, "ignores the first other-character task")
    eq(TL.Call("alttasks.ignore_now", {}).r, false, "nothing left from other characters")
end

function T.test_private_fields_never_in_alt_task_export()
    local _, A = setup(alts())
    for _, f in ipairs(A.PRIVATE_SEEN or {}) do assert(f ~= "gold") end
    -- the task store holds keys only for ignore state, nothing from the alt records
    A.Ignore("Bob-Realm")
    local s = _G.TorporSimDB.altTasks
    for k, v in pairs(s.ignored) do eq(v, true, k) end
end

return T
