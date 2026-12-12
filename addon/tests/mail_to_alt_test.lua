-- F362 mail-to-alt shortcuts (clean-room spec alts-views 4.6): right-click "Send to <alt>" lists the alts that need the item for a queued
-- craft, a skill-up or its mail mark; a click records one Transfer job (the mailbox pre-fills one letter per click); John gets counts only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local CHARS = {
    ["Me-Realm"] = { name = "Me", realm = "Realm", faction = "Alliance" },
    ["Ann-Realm"] = { name = "Ann", surname = "Smith", realm = "Realm", faction = "Alliance" },
    ["Bob-Realm"] = { name = "Bob", realm = "Realm", faction = "Alliance" },
    ["Cid-Realm"] = { name = "Cid", realm = "Realm", faction = "Alliance", bags = { { 10, 2 } } },
    ["Hord-Realm"] = { name = "Hord", realm = "Realm", faction = "Horde" },
    ["Hid-Realm"] = { name = "Hid", realm = "Realm", faction = "Alliance", hidden = true },
}
local function ctx(o)
    o = o or {}
    return { me = "Me-Realm", chars = CHARS, needs = o.needs or {}, learn = o.learn or function() return {} end, markTarget = o.markTarget or function() end }
end
local function load() Mock.reset(); _G.print = function() end; return Mock.load("Transfer").Transfer end

function T.test_suggest_craft_need_is_shortfall_capped_by_what_i_hold()
    local X = load()
    local s = X.Suggest(10, 3, ctx({ needs = { ["Cid-Realm"] = { [10] = 9 }, ["Ann-Realm"] = { [11] = 4 } } }))
    eq(#s, 1, "only Cid needs item 10"); eq(s[1].key, "Cid-Realm"); eq(s[1].why, "craft"); eq(s[1].qty, 3, "short 7 (holds 2), I hold 3")
    eq(X.Suggest(10, 100, ctx({ needs = { ["Cid-Realm"] = { [10] = 9 } } }))[1].qty, 7, "the shortfall")
    eq(#X.Suggest(10, 3, ctx({ needs = { ["Cid-Realm"] = { [10] = 2 } } })), 0, "already holds enough")
end

function T.test_suggest_skillup_mark_dedupe_and_filters()
    local X = load()
    local s = X.Suggest(10, 4, ctx({ needs = { ["Ann-Realm"] = { [10] = 4 } }, learn = function() return { "Bob-Realm", "Ann-Realm", "Hord-Realm", "Hid-Realm", "Me-Realm" } end,
        markTarget = function() return "Ann-Realm" end }))
    eq(#s, 2, "Ann once; Hord (other faction), Hid (hidden) and me never")
    eq(s[1].key, "Ann-Realm"); eq(s[1].why, "craft,skillup,mark", "reasons joined in spec order"); eq(s[1].qty, 4)
    eq(s[2].key, "Bob-Realm"); eq(s[2].why, "skillup"); eq(s[2].qty, 4, "skill-up and mark: the whole stack")
    eq(s[1].name, "Ann Smith", "First Surname")
    eq(#X.Suggest(10, 0, ctx({ markTarget = function() return "Ann-Realm" end })), 0, "nothing in the bags: nothing to send")
end

function T.test_send_to_records_one_job_and_refuses_duplicates_and_soulbound()
    local X = load()
    local jobs = {}
    local j = assert(X.SendTo(jobs, { item = 10, qty = 3, from = "Me-Realm", to = "Cid-Realm" }, { name = "Linen", bind = 0 }, CHARS))
    eq(#jobs, 1); eq(j.state, "open"); eq(j.place, "bags"); eq(j.qty, 3)
    local again, why = X.SendTo(jobs, { item = 10, qty = 3, from = "Me-Realm", to = "Cid-Realm" }, { name = "Linen", bind = 0 }, CHARS)
    eq(again, j, "the same open job comes back"); eq(why, "Already planned"); eq(#jobs, 1)
    local n, w = X.SendTo(jobs, { item = 11, qty = 1, from = "Me-Realm", to = "Cid-Realm" }, { bound = true }, CHARS)
    eq(n, nil); eq(w, "Soulbound: it can't be mailed"); eq(#jobs, 1)
    -- one letter per click: a job and its stack make exactly one pending mail
    X.BagCount = nil
end

function T.test_john_tools_counts_only_and_prepare_never_runs()
    Mock.reset(); _G.print = function() end
    _G.time = function() return 1 end
    local ns = Mock.load("Transfer", "Tools")
    local X, TL = ns.Transfer, ns.Tools
    _G.TorporSimDB = { settings = {}, tools = {} }
    X.SuggestCtx = function() return ctx({ needs = { ["Cid-Realm"] = { [10] = 9 } }, markTarget = function() return "Ann-Realm" end }) end
    X.BagCount = function() return 5 end
    X.Facts = function() return { name = "Linen", bind = 0 } end
    X.Me = function() return "Me-Realm" end
    X.Chars = function() return CHARS end
    X.DB = function() _G.TorporSimDB.transfers = _G.TorporSimDB.transfers or {}; return _G.TorporSimDB.transfers end
    local r = TL.Call("transfer.suggest", { item = 10 })
    assert(r.ok, tostring(r.err)); eq(r.r.n, 2); eq(r.r.craft, 1); eq(r.r.mark, 1); eq(r.r.skillup, 0)
    local p = TL.Call("transfer.plan_alt", { item = 10, pick = 1 })
    assert(p.ok, tostring(p.err)); eq(p.r.planned, true); eq(#X.DB(), 1)
    local flat = require and tostring(ns.Json and ns.Json.Encode and ns.Json.Encode(r.r) or "")
    for _, name in ipairs({ "Cid", "Ann", "Realm" }) do
        assert(not tostring(flat .. tostring(p.r.planned)):find(name), "no alt names in a result") end
    for k, v in pairs(p.r) do assert(type(v) == "boolean" or type(v) == "number", "result field " .. k .. " is a count or a flag") end
    for k, v in pairs(r.r) do assert(type(v) == "boolean" or type(v) == "number", "result field " .. k .. " is a count or a flag") end
    eq(TL.Call("transfer.plan_alt", { item = 10, pick = 9 }).err, "no such shortcut")
    local pr = TL.Call("transfer.prepare_letter", {})
    local def = TL.reg["transfer.prepare_letter"]
    eq(def.kind, "prepare", "sending needs the player's click, John never runs it")
    for _, n in ipairs({ "transfer.suggest", "transfer.plan_alt" }) do assert(not TL.ProtectedName(n), n) end
end

-- the bag window's Alt+right-click (a post-hook on the game's item button) lists the suggestions; with no menu API it plans the first
function T.test_bag_window_shortcut_lists_and_plans()
    local G0, fmt0 = {}, string.format
    for k, v in pairs(_G) do G0[k] = v end
    local function clean() for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end; for k, v in pairs(G0) do _G[k] = v end; string.format = fmt0 end
    local ok, err = pcall(function()
    Mock.reset(); _G.print = function() end
    _G.TorporSimDB = { settings = {} }
    local ns = Mock.load("Transfer", "Bags")
    local X, Bg = ns.Transfer, ns.Bags
    X.SuggestFor = function() return { { key = "Cid-Realm", name = "Cid", why = "craft", qty = 3 }, { key = "Ann-Realm", name = "Ann Smith", why = "mark", qty = 5 } } end
    X.Facts = function() return { name = "Linen", bind = 0 } end
    X.Me = function() return "Me-Realm" end
    X.Chars = function() return CHARS end
    X.DB = function() _G.TorporSimDB.transfers = _G.TorporSimDB.transfers or {}; return _G.TorporSimDB.transfers end
    local e = Bg.ShortcutEntries(10)
    eq(#e, 2); eq(e[1].text, "Send to Cid (crafter needs)"); eq(e[2].text, "Send to Ann Smith (marked mail)")
    e[2].func()
    eq(#X.DB(), 1); eq(X.DB()[1].to, "Ann-Realm"); eq(X.DB()[1].qty, 5)
    _G.MenuUtil = nil; _G.EasyMenu = nil
    eq(Bg.SendToMenu(nil, 10), "planned", "no menu API: the first suggestion is planned")
    eq(#X.DB(), 2)
    X.SuggestFor = function() return {} end
    eq(Bg.SendToMenu(nil, 10), "none")
    end)
    clean()
    if not ok then error(err, 0) end
end

-- review round 1
function T.test_craft_shortfall_not_widened_and_pending_jobs_subtracted()
    local X = load()
    local c = ctx({ needs = { ["Cid-Realm"] = { [10] = 9 } }, markTarget = function() return "Cid-Realm" end })
    local s = X.Suggest(10, 50, c)
    eq(s[1].why, "craft,mark"); eq(s[1].qty, 7, "craft shortfall kept, not the whole stack of 50")
    c.jobs = { { item = 10, to = "Cid-Realm", qty = 4, state = "open" } }
    eq(X.Suggest(10, 50, c)[1].qty, 3, "an open job of 4 counts as held")
    c.jobs = { { item = 10, to = "Cid-Realm", qty = 4, state = "sent" } }
    eq(X.Suggest(10, 50, c)[1].qty, 3, "so does a sent one that has not arrived")
    c.jobs = { { item = 10, to = "Cid-Realm", qty = 7, state = "open" } }
    eq(X.Suggest(10, 50, c)[1].qty, 50, "craft done: only the mark remains, the whole stack")
    c.markTarget = function() end
    eq(#X.Suggest(10, 50, c), 0)
end

local function slotsOf(X, list) X.BagSlots = function() return list end end
function T.test_facts_come_from_the_live_slot_and_block_unmailable_items()
    local X = load()
    X.BagCount = function() return 5 end
    X.SuggestCtx = function() return ctx({ markTarget = function() return "Ann-Realm" end }) end
    slotsOf(X, { { bag = 0, slot = 1, id = 10, count = 5, bound = true, bind = 2 } })
    assert(X.Facts(10).bound, "already-bound BoE")
    eq(#X.SuggestFor(10), 0, "bound: no shortcut")
    slotsOf(X, { { bag = 0, slot = 1, id = 10, count = 5, bound = true }, { bag = 0, slot = 2, id = 10, count = 5 } })
    eq(#X.SuggestFor(10), 1, "one unbound stack is enough")
    slotsOf(X, { { bag = 0, slot = 1, id = 10, count = 5, quest = true } })
    eq(#X.SuggestFor(10), 0, "quest item")
    slotsOf(X, { { bag = 0, slot = 1, id = 10, count = 5, bind = 1 } })
    X.Facts = nil
end
function T.test_plan_shortcut_refuses_bound_item()
    local X = load()
    _G.TorporSimDB = { transfers = {} }
    X.DB = function() return _G.TorporSimDB.transfers end
    X.Me = function() return "Me-Realm" end
    X.Chars = function() return CHARS end
    X.SuggestFor = function() return { { key = "Cid-Realm", name = "Cid", why = "craft", qty = 3 } } end
    X.Facts = function() return { bound = true } end
    local j, why = X.PlanShortcut(10, 1)
    eq(j, nil); eq(why, "Soulbound: it can't be mailed"); eq(#X.DB(), 0)
end

return T
