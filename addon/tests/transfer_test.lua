-- Transfer.lua (planned moves between characters) with a fake client: job creation, the bound-item block, mail batching to 12,
-- tick-off on send, the to-do lines on the source and the receiver, the bank take-out, gold.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function load() Mock.reset(); local ns = Mock.load("Transfer"); return ns.Transfer end
local CHARS = {
    ["Main-Realm"] = { name = "Maltahl", realm = "Realm", faction = "Alliance", bags = { { 1, 2 } } },
    ["Alt-Realm"] = { name = "Alt", realm = "Realm", faction = "Alliance", bank = { { 1, 40 } } },
    ["Horde-Realm"] = { name = "Grunt", realm = "Realm", faction = "Horde" },
    ["Far-Other"] = { name = "Far", realm = "Other", faction = "Alliance" },
    ["New-Realm"] = { name = "Newbie", realm = "Realm" },
}

function T.test_destinations_same_realm_and_faction()
    local X = load()
    local d = X.Destinations(CHARS, "Alt-Realm")
    local names = {}
    for _, c in ipairs(d) do names[#names + 1] = c.name end
    eq(table.concat(names, ","), "Maltahl,Newbie", "same realm; the other faction and realm left out; faction not seen yet: offered")
end

function T.test_job_creation_and_bound_block()
    local X = load()
    local jobs = {}
    local j = assert(X.Plan(jobs, { item = 1, qty = 5, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, { name = "Linen", bind = 0 }, CHARS))
    eq(#jobs, 1); eq(j.item, 1); eq(j.qty, 5); eq(j.from, "Alt-Realm"); eq(j.place, "bank"); eq(j.to, "Main-Realm"); eq(j.state, "open")
    eq(j.toName, "Maltahl"); eq(j.fromName, "Alt"); eq(j.baseTo, 2, "the receiver has 2 already: done when it has 7")
    local ok, why = X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Sword", bound = true }, CHARS)
    eq(ok, nil); eq(why, "Soulbound: it can't be mailed")
    eq(select(2, X.Plan(jobs, { item = 3, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Helm", bind = 1 }, CHARS)), "Soulbound: it can't be mailed", "bind on pickup")
    eq(select(2, X.Plan(jobs, { item = 4, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Note", bind = 4 }, CHARS)), "Quest items can't be mailed")
    assert(X.Plan(jobs, { item = 5, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, { name = "Boots", bind = 2 }, CHARS), "BoE is fine")
    eq(select(2, X.Plan(jobs, { item = 1, qty = 0, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)), "Pick a quantity")
    eq(select(2, X.Plan(jobs, { item = 1, qty = 1, from = "Alt-Realm", place = "bags", to = "Alt-Realm" }, {}, CHARS)), "Pick another character")
    eq(#jobs, 2)
    local g = assert(X.PlanGold(jobs, { gold = 50 * 10000, from = "Alt-Realm", to = "Main-Realm" }, CHARS))
    eq(g.gold, 500000); eq(#jobs, 3)
end

function T.test_mail_batching_to_12()
    local X = load()
    local jobs = {}
    for id = 1, 14 do X.Plan(jobs, { item = id, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS) end
    X.Plan(jobs, { item = 99, qty = 25, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, {}, CHARS) -- still in the bank: not mailed yet
    X.PlanGold(jobs, { gold = 1000, from = "Alt-Realm", to = "Main-Realm" }, CHARS)
    local function stacks(id) return { { bag = 0, slot = id, count = 1 } } end
    local mails = X.Mails(jobs, "Alt-Realm", stacks)
    eq(#mails, 2, "14 attachments: 12 + 2"); eq(#mails[1].items, 12); eq(#mails[2].items, 2)
    eq(mails[1].to, "Maltahl"); eq(mails[1].subject, "TorporSim: 12 items"); eq(mails[1].postage, 12 * 30, "30c per item")
    eq(mails[1].money, 1000, "the gold rides on the first mail"); eq(mails[2].money, 0)
    -- stacks: the smallest that cover the planned quantity
    local j2 = {}
    X.Plan(j2, { item = 7, qty = 15, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    local m2 = X.Mails(j2, "Alt-Realm", function() return { { bag = 0, slot = 1, count = 20 }, { bag = 0, slot = 2, count = 10 }, { bag = 1, slot = 1, count = 5 } } end)
    eq(#m2[1].items, 2, "10 + 5"); eq(m2[1].items[1].count + m2[1].items[2].count, 15)
    eq(#X.Mails(j2, "Main-Realm", stacks), 0, "nothing to mail from the receiver")
end

function T.test_tick_off_on_send_and_receive()
    local X = load()
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 5, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    local mails = X.Mails(jobs, "Alt-Realm", function(id) return { { bag = 0, slot = id, count = id == 1 and 5 or 1 } } end)
    local m = mails[1]
    m.before = { [1] = 5, [2] = 1 }
    eq(X.TickSent(jobs, m, function(id) return id == 1 and 0 or 1 end), 1, "only the items that left the bags")
    eq(jobs[1].state, "sent"); eq(jobs[2].state, "open", "item 2 is still in the bags")
    -- receiver: incoming until the items arrive (it had 2)
    eq(X.TickReceived(jobs, "Main-Realm", function() return 4 end, 0), 0); eq(jobs[1].state, "sent")
    eq(X.TickReceived(jobs, "Main-Realm", function() return 7 end, 0), 1); eq(#jobs, 1, "the arrived job is gone")
end

function T.test_todo_lines_on_source_and_receiver()
    local X = load()
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bank", to = "Main-Realm" }, {}, CHARS)
    X.Plan(jobs, { item = 2, qty = 2, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.PlanGold(jobs, { gold = 500000, from = "Alt-Realm", to = "Main-Realm" }, CHARS)
    local coin = function(c) return c .. "c" end
    local src = X.Lines(jobs, "Alt-Realm", coin)
    eq(src[1].text, "Take out of the bank: 3 items"); eq(src[1].kind, "bank")
    eq(src[2].text, "Mail to Maltahl: 5 items and 500000c"); eq(src[2].kind, "mail")
    eq(#X.Lines(jobs, "Main-Realm", coin), 0, "nothing incoming before it is sent")
    for _, j in ipairs(jobs) do j.state = "sent" end
    local rcv = X.Lines(jobs, "Main-Realm", coin)
    eq(rcv[1].text, "Incoming from Alt: 5 items and 500000c (check your mail)")
    eq(#X.Lines(jobs, "Alt-Realm", coin), 0, "sent: off the source's list")
    -- take out of the bank: one stack per click, the job moves to the bags when all is out
    local j = jobs[1]; j.state = "open"
    local nextSlot = X.BankNext(jobs, "Alt-Realm", function() return { { bag = -1, slot = 4, count = 2 }, { bag = 5, slot = 1, count = 1 } } end)
    eq(nextSlot.bag, -1); eq(nextSlot.slot, 4)
    X.OnTaken(j, 2); eq(j.place, "bank"); X.OnTaken(j, 1); eq(j.place, "bags", "all out")
end

-- F129 micro-dock lines under the mailbox / bank window
function T.test_dock_line_mail_and_bank()
    local X = load()
    local coin = function(c) return c .. "c" end
    local jobs = {
        { id = 1, from = "Alt-Realm", to = "Main-Realm", fromName = "Alt", toName = "Maltahl", item = 1, qty = 3, state = "open", place = "bank" },
        { id = 2, from = "Alt-Realm", to = "Main-Realm", fromName = "Alt", toName = "Maltahl", gold = 500, state = "open" },
        { id = 3, from = "Alt-Realm", to = "New-Realm", fromName = "Alt", toName = "Newbie", item = 1, qty = 2, state = "open", place = "bags" },
    }
    assert(X.DockLine(jobs, "Alt-Realm", "mail", coin) == "Mail to Maltahl: 3 items and 500c (+1 more)", X.DockLine(jobs, "Alt-Realm", "mail", coin))
    eq(X.DockLine(jobs, "Alt-Realm", "bank", coin), "Take out of the bank: 3 items")
    eq(X.DockLine(jobs, "Main-Realm", "bank", coin), nil, "nothing for the bank on the other character")
    eq(X.DockLine({}, "Alt-Realm", "mail", coin), nil, "nothing planned: no dock")
    eq(X.DockLine(jobs, "Alt-Realm", "nope", coin), nil, "unknown window")
end

function T.test_dock_frame_never_hides_blizzard_frames()
    local X = load()
    local hidden = false
    local anchor = setmetatable({ Hide = function() hidden = true end }, { __index = function() return function() end end })
    X.Dock(anchor, "hello")
    assert(not hidden, "the dock must not hide its anchor")
    X.Dock(anchor, nil)
end

function T.test_dock_per_anchor_text_and_owner()
    local X = load()
    local a, b = {}, {}
    X.Dock(a, "bank line"); X.Dock(b, "mail line")
    local o, t, sh = X.DockState()
    eq(o, b); eq(t, "mail line"); eq(sh, true)
    X.Dock(a, nil) -- a closes while b is still open: b's strip stays
    o, t, sh = X.DockState(); eq(o, b); eq(t, "mail line"); eq(sh, true, "closing a non-owner keeps the strip")
    X.Dock(b, nil)
    o, t, sh = X.DockState(); eq(sh, false, "the owner closing hides it")
    X.Dock(a, "one"); X.Dock(b, "two"); X.Dock(b, nil)
    o, t, sh = X.DockState(); eq(o, a, "falls back to the other open window"); eq(t, "one"); eq(sh, true)
end

function T.test_dock_refreshes_after_send_and_bank_takeout()
    Mock.reset()
    local ns = Mock.load("Transfer"); local X = ns.Transfer
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 5, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.DB = function() return jobs end; X.Me = function() return "Alt-Realm" end
    _G.MailFrame, _G.BankFrame = {}, {}
    _G.C_Timer = nil
    X.OnEvent(nil, "MAIL_SHOW")
    local _, t = X.DockState(); eq(t, "Mail to Maltahl: 5 items")
    jobs[1].state = "sent" -- what TickSent does after MAIL_SEND_SUCCESS
    X.pending = { before = {} }; X.TickSent = function() end
    X.OnEvent(nil, "MAIL_SEND_SUCCESS")
    _, t = X.DockState(); eq(t, nil, "nothing left to mail: the stale line is gone")
    X.OnEvent(nil, "MAIL_CLOSED")
    -- bank take-out refreshes on bag updates
    jobs[1].state, jobs[1].place = "open", "bank"
    X.OnEvent(nil, "BANKFRAME_OPENED")
    _, t = X.DockState(); eq(t, "Take out of the bank: 5 items")
    jobs[1].place = "bags"
    X.OnEvent(nil, "BAG_UPDATE_DELAYED")
    _, t = X.DockState(); eq(t, nil, "bank line refreshed after the take-out")
end

local function coin(c) return c .. "c" end
function T.test_handoff_banner_incoming_next_and_dismiss()
    local X = load()
    local jobs = {}
    eq(X.Handoff(jobs, "Main-Realm", CHARS, coin), nil, "nothing pending: no banner")
    X.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    X.PlanGold(jobs, { gold = 500, from = "Alt-Realm", to = "Main-Realm" }, CHARS)
    eq(X.Handoff(jobs, "Main-Realm", CHARS, coin), nil, "not sent yet: nothing waits at the mailbox")
    for _, j in ipairs(jobs) do j.state = "sent" end
    local b = X.Handoff(jobs, "Main-Realm", CHARS, coin)
    eq(b.kind, "incoming"); eq(b.text, "Mail from Alt waiting: 3 items and 500c")
    local b2 = X.Handoff(jobs, "Alt-Realm", CHARS, coin)
    eq(b2.kind, "next"); eq(b2.text, "Next: log on to Maltahl (mail sent: 3 items and 500c)", "the sender is pointed at the receiver")
    -- dismissed: gone until the content changes
    eq(X.Handoff(jobs, "Main-Realm", CHARS, coin, b.sig), nil)
    X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    jobs[#jobs].state = "sent"
    local b3 = X.Handoff(jobs, "Main-Realm", CHARS, coin, b.sig)
    assert(b3 and b3.sig ~= b.sig, "new mail: the banner comes back")
end

function T.test_handoff_two_senders_named_and_sig_short_single()
    local X = load()
    local chars = { ["Main-Realm"] = { name = "Maltahl" }, ["A-Realm"] = { name = "Aa" }, ["B-Realm"] = { name = "Bb" }, ["C-Realm"] = { name = "Cc" } }
    local jobs = {}
    X.Plan(jobs, { item = 1, qty = 3, from = "A-Realm", place = "bags", to = "Main-Realm" }, {}, chars)
    X.Plan(jobs, { item = 2, qty = 2, from = "B-Realm", place = "bags", to = "Main-Realm" }, {}, chars)
    for _, j in ipairs(jobs) do j.state = "sent" end
    local b = X.Handoff(jobs, "Main-Realm", chars, coin)
    eq(b.text, "Mail from Aa, Bb waiting: 5 items", "every sender is named for the total")
    X.Plan(jobs, { item = 3, qty = 1, from = "C-Realm", place = "bags", to = "Main-Realm" }, {}, chars)
    jobs[3].state = "sent"
    eq(X.Handoff(jobs, "Main-Realm", chars, coin).text, "Mail from Aa, Bb +1 more waiting: 6 items")
    assert(#b.sig <= 12, "short sig: " .. b.sig)
    for i = 4, 60 do jobs[i] = { id = i, from = "A-Realm", to = "Main-Realm", state = "sent", item = 1, qty = 1 } end
    assert(#X.Handoff(jobs, "Main-Realm", chars, coin).sig <= 12, "sig stays short with many jobs")
end

function T.test_handoff_dismiss_keeps_one_sig_and_ignores_old_shape()
    local X = load()
    local jobs = X.DB()
    _G.TorporSimDB.chars = CHARS
    _G.TorporSimDB.transfers.dismiss = { ["Main-Realm"] = { ["in:1"] = true, ["in:1,2"] = true } } -- the first shape
    X.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    jobs[1].state = "sent"
    assert(X.HandoffNow("Main-Realm", coin), "old table shape ignored")
    X.DismissHandoff("Main-Realm", coin)
    eq(type(_G.TorporSimDB.transfers.dismiss["Main-Realm"]), "string", "one sig per character")
    X.Plan(jobs, { item = 2, qty = 1, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    jobs[2].state = "sent"
    assert(X.HandoffNow("Main-Realm", coin)); X.DismissHandoff("Main-Realm", coin)
    local n = 0; for _ in pairs(_G.TorporSimDB.transfers.dismiss) do n = n + 1 end
    eq(n, 1, "no growth")
end

function T.test_handoff_dismiss_stored_per_character()
    local X = load()
    local jobs = X.DB()
    X.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bags", to = "Main-Realm" }, {}, CHARS)
    jobs[1].state = "sent"
    _G.TorporSimDB.chars = CHARS
    local b = X.HandoffNow("Main-Realm", coin)
    assert(b)
    X.DismissHandoff("Main-Realm")
    eq(X.HandoffNow("Main-Realm", coin), nil, "dismissed")
    assert(X.HandoffNow("Alt-Realm", coin), "the other character's banner is its own")
end

function T.test_handoff_tools_registered_and_private()
    Mock.reset()
    local ns = Mock.load("Json", "Settings", "Transfer", "Tools")
    ns.Transfer.RegisterTools()
    local TL = ns.Tools
    for _, n in ipairs({ "transfer.handoff", "transfer.dismiss_handoff", "transfer.show_handoff" }) do assert(TL.reg[n], n .. " registered") end
    eq(TL.reg["transfer.handoff"].kind, "read"); eq(TL.reg["transfer.dismiss_handoff"].kind, "action")
    local jobs = ns.Transfer.DB()
    ns.Transfer.Plan(jobs, { item = 1, qty = 3, from = "Alt-Realm", place = "bags", to = "Me-Realm" }, {}, CHARS)
    jobs[1].state = "sent"
    _G.TorporSimDB.chars = CHARS
    ns.CharKey = function() return "Me-Realm" end
    local r = TL.reg["transfer.handoff"].run({})
    eq(r.pending, true)
    for k, v in pairs(r) do assert(type(v) == "boolean", "only booleans leave: " .. k) end
    eq(TL.reg["transfer.dismiss_handoff"].run({}), true)
    eq(TL.reg["transfer.handoff"].run({}).pending, false)
end

---------------------------------------------------------------- F056 smart alt-routing (rules -> letters), pure
local RCH = {
    ["Me-Realm"] = { name = "Torpor", surname = "Vale", realm = "Realm", faction = "Alliance" },
    ["Tailor-Realm"] = { name = "Brin", surname = "Ashford", realm = "Realm", faction = "Alliance", bags = { { 2589, 10 } } },
    ["Smith-Realm"] = { name = "Bella", surname = "Hearth", realm = "Realm", faction = "Alliance" },
    ["Ench-Realm"] = { name = "Dusty", surname = "Moor", realm = "Realm", faction = "Alliance" },
    ["Bank-Realm"] = { name = "Vault", surname = "Keeper", realm = "Realm", faction = "Alliance" },
}
local function slot(bag, s, id, count, o) local t = { bag = bag, slot = s, id = id, count = count or 1 }; for k, v in pairs(o or {}) do t[k] = v end return t end
local function rctx(o)
    local c = { me = "Me-Realm", chars = RCH, roles = { bank = "Bank-Realm", ah = "Bank-Realm", disenchanter = "Ench-Realm" },
        on = { crafter = true, boe = true, recipes = true, marked = true }, needs = {}, verdict = function() return "sell" end,
        inSet = function() return false end, marked = function() return false end, groupRule = function() return nil end,
        recipeFor = function() return nil end, profs = {}, knows = function() return false end }
    for k, v in pairs(o or {}) do c[k] = v end
    return c
end
local function sum(l) local n = 0; for _, it in ipairs(l.items) do n = n + it.count end return n end

function T.test_preset_crafter_resolves_role()
    local X = load()
    -- the tailor's queue needs 30 linen (it holds 10): 20 go; the smith needs none; the rest stays
    local c = rctx({ needs = { ["Tailor-Realm"] = { [2589] = 30 }, ["Smith-Realm"] = { [2589] = 4 } } })
    local L = X.Route({ slot(0, 1, 2589, 20), slot(0, 2, 2589, 20), slot(0, 3, 2589, 5) }, c)
    eq(#L, 1); eq(L[1].to, "Brin Ashford", "full name for the To box"); eq(L[1].toKey, "Tailor-Realm")
    eq(sum(L[1]), 20, "need 30 - holds 10"); eq(L[1].why, "crafter needs")
    -- no exact fit: the pick that sends less (20 + 20 = 40 for 30, not 20 + 5 + 20 = 45)
    c.needs = { ["Tailor-Realm"] = { [2589] = 40 } }
    eq(sum(X.Route({ slot(0, 1, 2589, 20), slot(0, 2, 2589, 20), slot(0, 3, 2589, 5) }, c)[1]), 40)
    c.on.crafter = false
    eq(#X.Route({ slot(0, 1, 2589, 20) }, c), 0, "off: nothing")
    c.on.crafter = true; c.needs = { ["Me-Realm"] = { [2589] = 99 } }
    eq(#X.Route({ slot(0, 1, 2589, 20) }, c), 0, "never to myself")
end

function T.test_boe_flow_respects_butler_keep_and_gear_sets()
    local X = load()
    local boe = { bind = 2, quality = 2, cls = 4 }
    local v = { [100] = "auction", [101] = "sell", [102] = "keep", [103] = "auction", [104] = "look" }
    local c = rctx({ verdict = function(s) return v[s.id] end, inSet = function(id) return id == 103 end })
    local L = X.Route({ slot(0, 1, 100, 1, boe), slot(0, 2, 101, 1, boe), slot(0, 3, 102, 1, boe), slot(0, 4, 103, 1, boe), slot(0, 5, 104, 1, boe),
        slot(0, 6, 105, 1, { bind = 2, quality = 2, cls = 4, bound = true }), slot(0, 7, 106, 1, { bind = 2, quality = 1, cls = 4 }) }, c)
    eq(#L, 2)
    local by = {}; for _, l in ipairs(L) do by[l.toKey] = l end
    eq(#by["Bank-Realm"].items, 1); eq(by["Bank-Realm"].items[1].id, 100, "auction verdict to the AH alt"); eq(by["Bank-Realm"].why, "BoE to AH alt")
    eq(#by["Ench-Realm"].items, 1); eq(by["Ench-Realm"].items[1].id, 101, "no auction verdict: the disenchanter")
    c.roles.ah = nil
    L = X.Route({ slot(0, 1, 100, 1, boe) }, c)
    eq(#L, 0, "no AH alt set: it stays")
end

function T.test_recipes_to_who_can_learn_them()
    local X = load()
    local c = rctx({ profs = { ["Tailor-Realm"] = { Tailoring = true }, ["Smith-Realm"] = { Blacksmithing = true } },
        recipeFor = function(s) if s.id == 500 then return { prof = "Tailoring", name = "Red Linen Robe" } elseif s.id == 501 then return { prof = "Tailoring", name = "Known Shirt" } end end,
        knows = function(key, prof, name) return name == "Known Shirt" end })
    local L = X.Route({ slot(0, 1, 500, 1, { cls = 9 }), slot(0, 2, 500, 1, { cls = 9 }), slot(0, 3, 501, 1, { cls = 9 }) }, c)
    eq(#L, 1); eq(L[1].toKey, "Tailor-Realm"); eq(#L[1].items, 1, "one copy each; nobody gets one they know")
end

function T.test_marked_and_group_rules_keep_n_whole_stacks()
    local X = load()
    local c = rctx({ marked = function(id) return id == 7 end,
        groupRule = function(id) if id == 8 then return { to = "Smith-Realm", keep = 15, why = "Ore" } end end })
    local L = X.Route({ slot(0, 1, 7, 3), slot(0, 2, 8, 20), slot(0, 3, 8, 10), slot(0, 4, 8, 20) }, c)
    local by = {}; for _, l in ipairs(L) do by[l.toKey] = l end
    eq(by["Bank-Realm"].items[1].id, 7, "marked mail -> bank alt")
    eq(sum(by["Smith-Realm"]), 30, "keep 15: the smallest whole stack holding 15 (a 20) stays, 30 go"); eq(by["Smith-Realm"].why, "Ore")
    -- a group rule names a character that is not mine: a plain name goes through as typed
    c.groupRule = function() return { to = "Bo Stone", keep = 0 } end
    L = X.Route({ slot(0, 1, 9, 1) }, c)
    eq(L[1].to, "Bo Stone"); eq(L[1].toKey, nil)
end

function T.test_group_keep_is_not_sent_by_later_rules()
    local X = load()
    -- the group keeps 20 ore here; the smith's craft queue wants ore too: the kept stack still stays
    local c = rctx({ needs = { ["Smith-Realm"] = { [8] = 100 } }, marked = function(id) return id == 8 end,
        groupRule = function(id) if id == 8 then return { to = "Tailor-Realm", keep = 20, why = "Ore" } end end })
    local L = X.Route({ slot(0, 1, 8, 20), slot(0, 2, 8, 10) }, c)
    local n = 0; for _, l in ipairs(L) do n = n + sum(l) end
    eq(n, 10, "only the stack past Keep goes")
end

-- F382: a group's mail operation "Also from bank": the bank stacks join the pool (Keep and Send at most count them too) and the
-- letters carry them marked bank = true; without the flag the bank is ignored
function T.test_group_from_bank_pools_keep_and_max()
    local X = load()
    local bank = { slot("bank", 1, 8, 20, { bank = true }), slot("bank", 2, 8, 20, { bank = true }) }
    local c = rctx({ groupRule = function(id) if id == 8 then return { to = "Smith-Realm", keep = 20, max = 40, fromBank = true, why = "Ore" } end end,
        bankSlots = function(id) return id == 8 and bank or {} end })
    local L = X.Route({ slot(0, 1, 8, 20), slot(0, 2, 8, 20) }, c)
    eq(#L, 1); eq(sum(L[1]), 40, "4 stacks of 20, keep one stack, max 40: two go")
    local nb = 0; for _, it in ipairs(L[1].items) do if it.bank then nb = nb + 1 end end
    eq(#L[1].items, 2, "two stacks"); eq(nb, 1, "the kept stack is a bag stack; one bank stack goes")
    -- flag off: the bank never joins
    c.groupRule = function(id) if id == 8 then return { to = "Smith-Realm", keep = 0, fromBank = false } end end
    L = X.Route({ slot(0, 1, 8, 20) }, c)
    eq(sum(L[1]), 20, "bags only"); eq(L[1].items[1].bank, nil)
    -- the bank stack goes first when it is all that is left of the pool after keep
    c.groupRule = function(id) if id == 8 then return { to = "Smith-Realm", keep = 20, fromBank = true } end end
    L = X.Route({ slot(0, 1, 8, 20) }, c)
    eq(sum(L[1]), 40, "keep 20 holds the bag stack; both bank stacks go")
    eq(L[1].items[1].bank, true, "marked as bank stacks")
end

function T.test_queue_splits_over_12()
    local X = load()
    local c = rctx({ marked = function() return true end })
    local s = {}
    for i = 1, 14 do s[#s + 1] = slot(0, i, 1000 + i, 1) end
    local L = X.Route(s, c)
    eq(#L, 2, "14 stacks: 12 + 2"); eq(#L[1].items, 12); eq(#L[2].items, 2); eq(L[2].to, L[1].to)
    eq(L[1].subject, "TorporSim: 12 items")
end

-- F358: withdraw for the craft queue (bank-transfer 4.3)
function T.test_craft_queue_shortfall_minus_bag_count()
    local X = load()
    local s = X.CraftShortfall({ [10] = 8, [11] = 3, [12] = 5 }, function(id) return ({ [10] = 3, [11] = 3, [12] = 0 })[id] or 0 end)
    eq(#s, 2, "an id already covered is left out"); eq(s[1].id, 10); eq(s[1].short, 5); eq(s[2].id, 12); eq(s[2].short, 5)
end

function T.test_craft_withdraw_splits_when_room()
    local X = load()
    local bank = function(id) return id == 10 and { { bag = -1, slot = 4, count = 20 } } or {} end
    local m = X.MatsMove({ { id = 10, short = 5 } }, bank, true)
    eq(m.slot, 4); eq(m.split, 5, "split to the shortfall"); eq(m.id, 10)
    local m2 = X.MatsMove({ { id = 10, short = 5 } }, function() return { { bag = -1, slot = 4, count = 8 } } end, false)
    eq(m2.split, nil, "no room: the whole stack when it is at most 2x the shortfall"); eq(m2.count, 8)
    local m3, why = X.MatsMove({ { id = 10, short = 5 } }, bank, false)
    eq(m3, nil); eq(why, "no room to split")
    local m4 = X.MatsMove({ { id = 10, short = 30 } }, bank, true)
    eq(m4.split, nil, "the stack is smaller than the shortfall: take it all"); eq(m4.count, 20)
end

function T.test_still_short_names_alt_from_cache()
    local X = load()
    local chars = { ["Main-Realm"] = { name = "Maltahl", bank = { { 10, 99 } } },
        ["Alt-Realm"] = { name = "Alt", bank = { { 10, 12 } } }, ["Alt2-Realm"] = { name = "Bob", bank = { { 10, 2 } } } }
    local L = X.StillShort({ { id = 10, short = 4 } }, function() return 0 end, chars, "Main-Realm")
    eq(#L, 1); eq(L[1].id, 10); eq(L[1].short, 4); eq(L[1].alt, "Alt-Realm"); eq(L[1].altName, "Alt"); eq(L[1].n, 12, "the richest other character; never this one")
    local L2 = X.StillShort({ { id = 10, short = 4 } }, function() return 3 end, chars, "Main-Realm")
    eq(L2[1].short, 1, "the bank covered 3 of 4")
    eq(#X.StillShort({ { id = 10, short = 4 } }, function() return 4 end, chars, "Main-Realm"), 0)
end

local function env(o)
    local e = { open = true, combat = false, visit = 1, locked = false, bag = {}, bankS = {}, room = true, moved = {}, t = 0 }
    for k, v in pairs(o or {}) do e[k] = v end
    e.needs = e.needs or function() return { [10] = 5 } end
    e.bagCount = function(id) return e.bag[id] or 0 end
    e.bankStacks = function(id) return e.bankS[id] or {} end
    e.hasRoom = function() return e.room end
    e.isLocked = function() return e.locked end
    e.atBank = function() return e.open end
    e.inCombat = function() return e.combat end
    e.visitNo = function() return e.visit end
    e.now = function() return e.t end
    e.move = function(m) e.moved[#e.moved + 1] = m end
    return e
end

function T.test_run_one_move_per_step_and_done()
    local X = load()
    local e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } })
    local run = X.MatsStart(e)
    eq(X.MatsStep(run, e), "moved"); eq(#e.moved, 1); eq(e.moved[1].split, 5)
    e.locked = true
    eq(X.MatsStep(run, e), "wait", "a lock is still up: no second move"); eq(#e.moved, 1)
    e.locked = false; e.bag[10] = 5
    eq(X.MatsStep(run, e), "done")
end

function T.test_run_ends_on_bank_close_and_combat()
    local X = load()
    local e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } })
    local run = X.MatsStart(e); e.open = false
    eq(X.MatsStep(run, e), "stop"); eq(run.why, "bank closed"); eq(#e.moved, 0)
    e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } }); run = X.MatsStart(e); e.combat = true
    eq(X.MatsStep(run, e), "stop"); eq(run.why, "combat")
    e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } }); run = X.MatsStart(e); e.visit = 2
    eq(X.MatsStep(run, e), "stop", "a new bank visit ends the old run"); eq(run.why, "bank closed")
    e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } }); run = X.MatsStart(e); e.t = 11
    eq(X.MatsStep(run, e), "stop"); eq(run.why, "no progress", "watchdog 10 s")
end

function T.test_run_stops_when_bank_has_none_left()
    local X = load()
    local e = env()
    local run = X.MatsStart(e)
    eq(X.MatsStep(run, e), "done"); eq(#run.short, 1, "still short is kept for the list")
end

function T.test_get_mats_tool_prepares_a_button_without_names()
    Mock.reset()
    local ns = Mock.load("Tools", "Transfer")
    local X = ns.Transfer
    _G.TorporSimDB = { chars = { ["Alt-Realm"] = { name = "Secretalt", bank = { { 10, 9 } } } } }
    X.atBank = false
    local r = ns.Tools.Call("bank.get_mats", {})
    eq(r.ok, false, "needs an open bank")
    X.atBank = true
    X.CurrentNeeds = function() return { [10] = 5 } end
    r = ns.Tools.Call("bank.get_mats", {})
    eq(r.ok, true); assert(r.r.prepared:find("1 reagent short"), r.r.prepared); assert(not tostring(r.r.prepared):find("Secretalt"))
end

function T.test_get_mats_click_moves_once_and_second_run_waits()
    Mock.reset()
    local ns = Mock.load("Transfer")
    local X = ns.Transfer
    _G.print = function() end
    X.atBank = true
    X.CurrentNeeds = function() return { [10] = 5 } end
    local calls = {}
    _G.C_Container = { GetContainerNumSlots = function(b) return b == -1 and 2 or 2 end,
        GetContainerItemInfo = function(b, sl) if b == -1 and sl == 1 then return { itemID = 10, stackCount = 5 } end end,
        UseContainerItem = function(b, sl) calls[#calls + 1] = b .. ":" .. sl end }
    ns.BagIDs = function() return { 0 } end
    ns.BankBagIDs = function() return { -1 } end
    eq(X.GetMats(), true); eq(#calls, 1); eq(calls[1], "-1:1")
    eq(X.GetMats(), false, "a second run waits for the first"); eq(#calls, 1)
end

function T.test_run_stops_when_a_move_changes_nothing()
    local X = load()
    local e = env({ bankS = { [10] = { { bag = -1, slot = 4, count = 20 } } } })
    local run = X.MatsStart(e)
    eq(X.MatsStep(run, e), "moved")
    eq(X.MatsStep(run, e), "stop"); eq(run.why, "no progress", "same shortfall after an unlocked step: no re-issue"); eq(#e.moved, 1)
end

function T.test_split_never_targets_specialty_bag_and_clears_cursor()
    Mock.reset()
    local ns = Mock.load("Transfer")
    local X = ns.Transfer
    _G.print = function() end
    X.atBank = true
    X.CurrentNeeds = function() return { [10] = 5 } end
    local picked, cleared = {}, 0
    _G.C_Container = { GetContainerNumSlots = function(b) return 2 end,
        GetContainerNumFreeSlots = function(b) return 2, b == 0 and 8 or 0 end, -- bag 0 is a specialty bag here
        GetContainerItemInfo = function(b, sl) if b == -1 and sl == 1 then return { itemID = 10, stackCount = 20 } end end,
        SplitContainerItem = function() end, PickupContainerItem = function(b, sl) picked[#picked + 1] = b .. ":" .. sl end }
    _G.CursorHasItem = function() return true end
    _G.ClearCursor = function() cleared = cleared + 1 end
    ns.BagIDs = function() return { 0, 1 } end
    ns.BankBagIDs = function() return { -1 } end
    eq(X.GetMats(), true)
    eq(picked[1], "1:1", "the specialty bag 0 is skipped"); eq(cleared, 1, "a failed pickup puts the stack back")
end

function T.test_get_mats_drops_a_stale_run()
    Mock.reset()
    local ns = Mock.load("Transfer")
    local X = ns.Transfer
    _G.print = function() end
    X.atBank = true
    X.mats = { at = -100, moves = 1 }
    _G.GetTime = function() return 50 end
    X.CurrentNeeds = function() return {} end
    _G.C_Container = { GetContainerNumSlots = function() return 0 end }
    ns.BagIDs = function() return { 0 } end
    ns.BankBagIDs = function() return { -1 } end
    X.GetMats()
    assert(X.mats ~= nil and X.mats.at ~= -100, "a new run replaced the stale one")
end

function T.test_stacks_for_many_for_materials_mail()
    Mock.reset()
    local ns = Mock.load("Transfer")
    local X = ns.Transfer
    local bags = { { itemID = 2589, stackCount = 6 }, { itemID = 2592, stackCount = 4 }, nil, { itemID = 13444, stackCount = 3 } }
    ns.BagIDs = function() return { 0 } end
    _G.C_Container = { GetContainerNumSlots = function(b) return b == 0 and #bags or 0 end,
        GetContainerItemInfo = function(b, s) return b == 0 and bags[s] or nil end }
    local st = X.StacksForMany({ { id = 2589, qty = 6 }, { id = 2592, qty = 4 } })
    assert(st, "exact fits for both specs")
    local got = {}
    for _, x in ipairs(st) do got[x.id] = (got[x.id] or 0) + x.count end
    eq(got[2589], 6); eq(got[2592], 4)
    eq(X.StacksForMany({ { id = 2589, qty = 7 } }), nil, "short: nil")
    eq(X.StacksForMany({ { id = 2592, qty = 3 } }), nil, "a bigger stack and no split: nil")
    eq(X.StacksForMany({ { id = 2589, qty = 6 }, { id = 9999, qty = 1 } }), nil, "no stacks of the other: nil")
    for i = 1, 12 do bags[#bags + 1] = { itemID = 200 + i, stackCount = 1 } end
    local many = {}
    for i = 1, 13 do many[#many + 1] = { id = 200 + i, qty = 1 } end
    eq(X.StacksForMany(many), nil, "13 attachments: over one mail")
    many[#many] = nil
    assert(X.StacksForMany(many), "12 attachments: one mail")
end

return T
