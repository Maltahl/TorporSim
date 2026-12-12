-- F309 (merged F367): the mail window's Send tab (MailSend.lua). Postage from GetSendMailPrice after each attach, Send greyed with a
-- reason, SendMail only from the click, COD only with an item and C_Mail.IsCODEnabled, COD suggestion from guild/AH prices, own-alt warning.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local MF = dofile(here .. "/mail_fake.lua")
local T = {}
-- the widget layer installs a whole fake client into _G: put _G (and string.format) back after each test for the files after this one
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function has(list, s) for _, x in ipairs(list) do if x == s then return true end end return false end
local function count(list, pre) local n = 0; for _, x in ipairs(list) do if x:sub(1, #pre) == pre then n = n + 1 end end return n end

local function setup(opts)
    opts = opts or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = opts.db or {}, {}
    _G.print = function() end
    local st = MF.install(W, opts)
    local ns = Mock.load("Swap", "Orders", "Tools", "Ledger", "MailSend", "MailView")
    st.open()
    ns.MailView.ShowTab("send")
    return ns, ns.MailSend, st
end

function T.test_postage_from_client_only()
    local ns, S, st = setup()
    eq(S.Postage(), 30, "one letter")
    st.attach(1, 2447, 20); st.attach(2, 2449, 5)
    eq(S.Postage(), 60, "re-read after MAIL_SEND_INFO_UPDATE")
    st.rate = 45; W.Fire("MAIL_SEND_INFO_UPDATE")
    eq(S.Postage(), 90, "never a hardcoded rate")
    assert(S.PostageText():find("Postage", 1, true) and S.PostageText():find("2 items", 1, true), S.PostageText())
end

function T.test_send_greyed_with_reason()
    local ns, S, st = setup()
    local ok, why = S.Check(); eq(ok, false); assert(why:find("To", 1, true), why)
    S.form.to = _G.UnitName("player")
    ok, why = S.Check(); eq(ok, false); eq(why, "That is you")
    S.form.to = "Bo Stone"
    ok, why = S.Check(); eq(ok, false); eq(why, "Type a subject", "nothing to name the letter by")
    S.form.subject = "Hi"
    eq((S.Check()), true)
    S.form.money = 2000000 -- 200g
    _G.GetMoney = function() return 1999999 end
    ok, why = S.Check(); eq(ok, false); assert(why:find("Not enough money", 1, true), why)
    _G.GetMoney = function() return 5000000 end
    eq((S.Check()), true)
    W.Fire("MAIL_LOCK_SEND_ITEMS")
    ok, why = S.Check(); eq(ok, false)
    W.Fire("MAIL_UNLOCK_SEND_ITEMS")
    eq((S.Check()), true)
end

function T.test_send_only_from_click_one_in_flight()
    local ns, S, st = setup()
    _G.GetMoney = function() return 5000000 end
    S.form.to, S.form.money = "Bo Stone", 10000
    eq(count(st.calls, "SendMail:"), 0, "filling never sends")
    W.Fire("MAIL_SEND_INFO_UPDATE")
    eq(count(st.calls, "SendMail:"), 0)
    S.sendBtn:Click()
    eq(count(st.calls, "SendMail:"), 1)
    assert(has(st.calls, "SetSendMailMoney:10000"), "money set right before the send")
    assert(has(st.calls, "SendMail:Bo Stone:Gold: 1g:"), "auto subject for gold")
    S.sendBtn:Click()
    eq(count(st.calls, "SendMail:"), 1, "no second send while one is in flight")
    st.sent()
    eq(S.form.to, "", "form cleared after success"); eq(S.form.money, 0)
end

function T.test_failed_keeps_form()
    local ns, S, st = setup()
    _G.GetMoney = function() return 5000000 end
    S.form.to, S.form.subject = "Bo Stone", "Hi"
    S.sendBtn:Click()
    W.Fire("MAIL_FAILED")
    eq(S.form.to, "Bo Stone", "kept"); eq((S.Check()), true, "can retry")
end

function T.test_auto_subject_first_item()
    local ns, S, st = setup()
    st.attach(1, 2447, 20, "Peacebloom")
    S.form.to = "Bo Stone"
    eq(S.Subject(), "Peacebloom")
end

function T.test_cod_only_with_item_and_enabled()
    local ns, S, st = setup()
    eq(S.CodAllowed(), false, "no item")
    st.attach(1, 2447, 20)
    eq(S.CodAllowed(), true)
    st.codOn = false
    eq(S.CodAllowed(), false, "C_Mail.IsCODEnabled false")
    st.codOn = true
    S.SetMode("cod"); S.form.cod = 5000; S.form.money = 0
    S.SetMode("gold")
    eq(S.form.cod, 0, "switching clears the other")
end

function T.test_cod_send_sets_cod_not_money()
    local ns, S, st = setup()
    _G.GetMoney = function() return 5000000 end
    st.attach(1, 2447, 20)
    S.form.to = "Bo Stone"; S.SetMode("cod"); S.form.cod = 7000
    S.sendBtn:Click()
    assert(has(st.calls, "SetSendMailCOD:7000"), "COD set"); assert(has(st.calls, "SetSendMailMoney:0"), "gold zeroed")
end

function T.test_cod_suggest_sum_and_unpriced_warning()
    local ns, S, st = setup()
    st.attach(1, 2447, 20); st.attach(2, 13444, 5); st.attach(3, 999, 1)
    S.UnitPrice = function(id) if id == 2447 then return 100, "guild" elseif id == 13444 then return 2000, "ah" end end
    local s = S.CodSuggest(100, false)
    eq(s.total, 20 * 100 + 5 * 2000); eq(s.unpriced, 1)
    eq(s.lines[1].src, "guild"); eq(s.lines[3].unit, nil)
    s = S.CodSuggest(90, true)
    eq(s.total, math.floor((20 * 100 + 5 * 2000) * 0.9 + 0.5) + S.Postage(), "x % then + postage")
end

function T.test_unit_price_guild_first()
    local ns, S = setup()
    ns.GuildPrices = { Source = function(id) if id == 1 then return "Guild (Bo, 1 min ago)", 70 end end }
    ns.PriceRule = { Suggest = function(id) return 90 end }
    eq(select(1, S.UnitPrice(1)), 70); eq(select(2, S.UnitPrice(1)), "guild")
    eq(select(1, S.UnitPrice(2)), 90); eq(select(2, S.UnitPrice(2)), "ah")
end

function T.test_cod_to_own_alt_warns()
    local ns, S, st = setup({ db = { chars = { ["Alty-Realm"] = {} } } })
    st.attach(1, 2447, 20)
    S.form.to = "Alty"; S.SetMode("cod"); S.form.cod = 100
    assert(S.Warning() and S.Warning():find("your own character", 1, true), tostring(S.Warning()))
    S.form.to = "Bo Stone"
    eq(S.Warning(), nil)
end

function T.test_fill_from_transfer()
    local ns, S, st = setup()
    S.Fill({ to = "Alty", subject = "Mats", money = 0, cod = 3000 })
    eq(S.form.to, "Alty"); eq(S.form.subject, "Mats"); eq(S.form.cod, 3000); eq(S.form.mode, "cod")
end

function T.test_john_tools()
    local ns, S, st = setup()
    st.attach(1, 2447, 20)
    S.UnitPrice = function() return 10, "ah" end
    local r = ns.Tools.Call("mail.postage")
    eq(r.ok, true); eq(r.r.postage, 30); eq(r.r.items, 1)
    r = ns.Tools.Call("mail.cod_suggest", { pct = 100 })
    eq(r.ok, true); eq(r.r.total, 200); eq(r.r.unpriced, 0)
end

---------------------------------------------------------------- F056 send queue: next letter filled after each success, one click = one SendMail
local function setupQ(opts)
    opts = opts or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = opts.db or {}, { mailQueue = opts.queue }
    _G.print = function() end
    opts.bags = opts.bags or { [0] = {} }
    local st = MF.install(W, opts)
    local ns = Mock.load("Compat", "Swap", "Orders", "Tools", "Ledger", "Transfer", "MailSend", "MailView")
    _G.GetMoney = function() return 5000000 end
    st.open()
    ns.MailView.ShowTab("send")
    W.Advance(0.1)
    return ns, ns.MailSend, st
end
local function letter(to, ids, why) local l = { to = to, items = {}, money = 0, why = why or "test", subject = "TorporSim: x" }; for _, id in ipairs(ids) do l.items[#l.items + 1] = { id = id, count = 1 } end return l end
local function attached(st) local n = 0; for _ in pairs(st.send) do n = n + 1 end return n end

function T.test_attach_chain_waits_for_info_update()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 12 }, { 13 } } }, queue = { letter("Brin Ashford", { 11, 12, 13 }) }, noInfo = true })
    st.noInfo = true
    eq(S.form.to, "Brin Ashford", "filled when the tab opens"); eq(attached(st), 1, "one stack, then wait")
    W.Advance(1); eq(attached(st), 1, "no MAIL_SEND_INFO_UPDATE: still one")
    W.Fire("MAIL_SEND_INFO_UPDATE"); W.Advance(0.1); eq(attached(st), 2)
    st.noInfo = false
    W.Fire("MAIL_SEND_INFO_UPDATE"); W.Advance(0.1); eq(attached(st), 3, "the rest follow their events")
    eq(count(st.calls, "SendMail:"), 0, "filling never sends")
end

function T.test_attach_skips_changed_slot()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 12 }, { 13 } } }, queue = { letter("Brin Ashford", { 11, 12, 13 }) }, noInfo = true })
    eq(attached(st), 1)
    -- the second planned slot changes before its turn: the chain skips it
    st.bags[0][2] = { 99 }
    st.noInfo = false
    W.Fire("MAIL_SEND_INFO_UPDATE"); W.Advance(0.5)
    eq(attached(st), 2, "11 and 13 only")
    for _, a in pairs(st.send) do assert(a[1] ~= 99, "never the changed slot") end
end

function T.test_attach_never_into_used_slot_or_over_my_letter()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 12 } } } })
    st.send[1] = { 555, 1 }
    _G.TorporSimCharDB.mailQueue = { letter("Brin Ashford", { 11, 12 }) }
    S.FillNext(); W.Advance(0.5)
    eq(S.cur, nil, "the player's own letter is never overwritten"); eq(S.form.to, "")
    st.send = {}
    S.FillNext(); W.Advance(0.5)
    eq(attached(st), 2)
    for _, c in ipairs(st.calls) do if c:find("ClickSendMailItemButton:") then assert(c == "ClickSendMailItemButton:1" or c == "ClickSendMailItemButton:2", c) end end
end

function T.test_reopen_send_tab_never_attaches_twice()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 11 }, { 11 } } }, queue = { letter("Brin Ashford", { 11 }) } })
    W.Advance(0.5); eq(attached(st), 1)
    ns.MailView.ShowTab("inbox"); ns.MailView.ShowTab("send"); W.Advance(0.5)
    eq(attached(st), 1, "the letter on the form is not filled again")
end

function T.test_send_only_from_click_one_of_n()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 12 } } }, queue = { letter("Brin Ashford", { 11 }), letter("Bella Hearth", { 12 }) } })
    W.Advance(0.5)
    eq(count(st.calls, "SendMail:"), 0, "never on a timer")
    eq(S.sendBtn:GetText(), "Send (1 of 2)")
    S.sendBtn:Click()
    eq(count(st.calls, "SendMail:"), 1)
    S.sendBtn:Click()
    eq(count(st.calls, "SendMail:"), 1, "one letter in flight")
    st.sent(); W.Advance(0.5)
    eq(#S.Queue(), 1, "ticked off"); eq(S.form.to, "Bella Hearth", "the next letter filled after MAIL_SEND_SUCCESS"); eq(attached(st), 1)
    eq(count(st.calls, "SendMail:"), 1, "still no send without a click")
    eq(S.sendBtn:GetText(), "Send (1 of 1)")
end

function T.test_success_ticks_transfer_job()
    local db = { transfers = { jobs = {} } }
    local ns, S, st = setupQ({ db = db, bags = { [0] = { { 2589, 20 } } } })
    local X = ns.Transfer
    local me = X.Me()
    db.chars = { [me] = { name = "Torpor", realm = "R" }, ["Brin-R"] = { name = "Brin", surname = "Ashford", realm = "R" } }
    X.Plan(X.DB(), { item = 2589, qty = 20, from = me, place = "bags", to = "Brin-R" }, {}, db.chars)
    S.Plan(); W.Advance(0.5)
    eq(#S.Queue(), 1); eq(S.Queue()[1].why, "Transfer"); eq(S.form.to, "Brin Ashford")
    S.sendBtn:Click(); st.sent(); W.Advance(1)
    eq(X.DB()[1].state, "sent", "the Transfer job is ticked"); eq(#S.Queue(), 0)
end

function T.test_failed_keeps_letter_and_stops_autofill()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 }, { 12 } } }, queue = { letter("Brin Ashford", { 11 }), letter("Bella Hearth", { 12 }) } })
    W.Advance(0.5)
    S.sendBtn:Click(); W.Fire("MAIL_FAILED"); W.Advance(0.5)
    eq(#S.Queue(), 2, "kept"); eq(S.stopped, "failed"); eq(S.Queue()[1].to, "Brin Ashford")
    assert(S.retryBtn:IsShown() and S.skipBtn:IsShown(), "Retry and Skip show")
    S.skipBtn:Click(); W.Advance(0.5)
    eq(S.Queue()[1].to, "Bella Hearth", "Skip moves it to the end"); eq(S.Queue()[2].to, "Brin Ashford"); eq(S.stopped, nil)
    eq(S.form.to, "Bella Hearth", "and fills the next")
    eq(count(st.calls, "SendMail:"), 1)
end

function T.test_no_answer_timeout_30s()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 } } }, queue = { letter("Brin Ashford", { 11 }) } })
    W.Advance(0.5)
    S.sendBtn:Click()
    W.Advance(29); eq(S.flight, true)
    W.Advance(2)
    eq(S.flight, nil); eq(S.stopped, "noanswer"); eq(#S.Queue(), 1, "the letter stays")
    assert(S.reasonText:GetText():find("check your Sent items", 1, true), S.reasonText:GetText())
    eq(count(st.calls, "SendMail:"), 1, "never resent by itself")
end

function T.test_queue_john_tools()
    local ns, S, st = setupQ({ bags = { [0] = { { 11 } } }, queue = { letter("Brin Ashford", { 11 }, "crafter needs") } })
    local r = ns.Tools.Call("mail.queue")
    eq(r.ok, true); eq(r.r.letters, 1); eq(r.r.list[1].to, nil, "alt names never reach John's strip"); eq(r.r.list[1].why, "crafter needs")
    eq(ns.Tools.reg["mail.queue_plan"].kind, "action", "planning letters is safe: it never sends")
    r = ns.Tools.Call("mail.queue_skip"); eq(r.ok, true)
    r = ns.Tools.Call("mail.preset_set", { preset = "boe", on = true }); eq(r.ok, true)
    eq(ns.Transfer.Rules().on.boe, true)
end

function T.test_plan_from_rules_and_needs_mirror()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = { { 7, 3 }, { 2589, 20 }, { 2589, 5 } } } })
    local X = ns.Transfer
    local me = X.Me()
    db.chars = { [me] = { name = "Torpor", surname = "Vale", realm = "R" }, ["Vault-R"] = { name = "Vault", surname = "Keeper", realm = "R" },
        ["Brin-R"] = { name = "Brin", surname = "Ashford", realm = "R" } }
    _G.TorporSimCharDB.marks = { [7] = "mail" }
    local r = X.Rules(); r.on.marked, r.on.crafter, r.roles.bank = true, true, "Vault-R"
    X.DB(); db.transfers.needs = { ["Brin-R"] = { [2589] = 20 } }
    eq(S.Plan(), 2)
    local by = {}; for _, l in ipairs(S.Queue()) do by[l.to] = l end
    eq(by["Vault Keeper"].items[1].id, 7, "marked mail to the bank alt"); eq(by["Brin Ashford"].items[1].count, 20, "the crafter's shortfall")
    eq(S.form.to, S.Queue()[1].to, "the first is filled")
    -- the crafter's side: its queue's reagents mirrored per account
    eq(X.QueueNeeds({ { spellId = 1, qty = 3 } }, function() return { r = { 2589, 2, 2320, 1 } } end)[2589], 6)
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); clean(); if not ok then error(e, 0) end end end
---------------------------------------------------------------- F382 groups as a preset source: bank stacks, keep gold, John tools
local function groupsStub(op)
    return { ItemOp = function(id) if id == 8 then return op, "Ore" end end }
end
function T.test_group_from_bank_plans_bags_and_reports_bank_stacks()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = { { 8, 20 } } } })
    local X = ns.Transfer
    db.chars = { [X.Me()] = { name = "Torpor", realm = "R", bank = { { 8, 20 }, { 8, 15 } } }, ["Brin-R"] = { name = "Brin", surname = "Ashford", realm = "R" } }
    ns.Groups = groupsStub({ target = "Brin Ashford", keep = 0, max = 0, fromBank = true })
    eq(S.Plan(), 1, "a letter for what is in the bags")
    eq(#S.Queue()[1].items, 1); eq(S.Queue()[1].items[1].bank, nil, "never a bank stack in a letter: it cannot be attached from here")
    eq(S.bankPlan.stacks, 2, "the bank's stacks wait for a take-out"); eq(S.bankPlan.count, 35)
    eq(count(st.calls, "SendMail:"), 0)
    local r = ns.Tools.Call("mail.queue")
    eq(r.r.bankStacks, 2, "the John read says how many")
    ns.Groups = groupsStub({ target = "Brin Ashford", keep = 0, max = 0, fromBank = false })
    S.Plan(); eq(S.bankPlan.stacks, 0, "flag off: the bank is not touched")
end

function T.test_keep_gold_send_rest_per_character()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = {} } })
    local X = ns.Transfer
    local me = X.Me()
    db.chars = { [me] = { name = "Torpor", realm = "R" }, ["Vault-R"] = { name = "Vault", surname = "Keeper", realm = "R" } }
    eq(S.Plan(), 0, "no floor set: no gold letter")
    assert(S.SetGold(1000000, "Vault Keeper"), "set")
    eq(db.mail.gold[me].keep, 1000000, "per character, in the account DB")
    _G.GetMoney = function() return 5000000 end
    eq(S.Plan(), 1, "one gold letter")
    local l = S.Queue()[1]
    eq(l.to, "Vault Keeper"); eq(#l.items, 0); eq(l.gold, true)
    eq(l.money, 5000000 - 1000000 - 30, "everything above the floor minus postage")
    W.Advance(0.5)
    eq(S.form.to, "Vault Keeper"); eq(S.form.money, 3999970)
    -- the amount is re-planned at the click: the wallet changed since Plan
    S.Clear(); _G.GetMoney = function() return 2000000 end
    S.FillNext(); W.Advance(0.5)
    eq(S.form.money, 2000000 - 1000000 - 30)
    eq(count(st.calls, "SendMail:"), 0, "filling never sends")
    S.sendBtn:Click(); eq(count(st.calls, "SendMail:"), 1, "one click, one letter")
    -- under the floor: nothing to send
    st.sent(); W.Advance(0.5)
    _G.GetMoney = function() return 900000 end
    eq(S.Plan(), 0, "under the floor: no letter")
    -- never to myself
    assert(not S.SetGold(1000000, "Torpor"), "refused")
    db.mail.gold[me].to = "Torpor" -- even when the DB was edited by hand
    _G.GetMoney = function() return 5000000 end
    eq(S.Plan(), 0, "gold to this character is refused")
end

function T.test_gold_topup_for_alts_under_their_floor()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = {} } })
    local X = ns.Transfer
    local me = X.Me()
    db.chars = { [me] = { name = "Torpor", realm = "R" },
        ["Brin-R"] = { name = "Brin", surname = "Ashford", realm = "R", money = 200000 },
        ["Bella-R"] = { name = "Bella", surname = "Hearth", realm = "R", money = 900000 } }
    db.mail = { gold = { [me] = { keep = 1000000 }, ["Brin-R"] = { keep = 500000 }, ["Bella-R"] = { keep = 500000 } } }
    _G.GetMoney = function() return 1250000 end -- 25g above my floor
    eq(S.Plan(), 1, "Bella holds 90g, over her floor: only Brin is topped up")
    local l = S.Queue()[1]
    eq(l.to, "Brin Ashford"); eq(l.money, 250000 - 30, "what I can spare after postage, less than the 30g she lacks")
    eq(l.why, "top-up to the gold floor")
end

function T.test_gold_tools_are_counts_only_and_set_is_safe()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = {} } })
    local X = ns.Transfer
    db.chars = { [X.Me()] = { name = "Torpor", realm = "R" }, ["Vault-R"] = { name = "Vault", surname = "Keeper", realm = "R" } }
    eq(ns.Tools.reg["mail.gold_keep"].kind, "action", "a setting, never a send")
    local r = ns.Tools.Call("mail.gold_keep", { gold = 100, to = "Vault Keeper" })
    eq(r.ok, true); eq(db.mail.gold[X.Me()].keep, 1000000)
    local blob = ns.Json and ns.Json.encode and ns.Json.encode(r.r) or tostring(r.r)
    assert(not tostring(blob):find("Vault", 1, true) and not tostring(blob):find("100", 1, true), "no name and no gold amount in the result: " .. tostring(blob))
    S.Plan()
    local q = ns.Tools.Call("mail.queue").r
    eq(q.goldLetters, 1)
    for _, e in ipairs(q.list) do eq(e.to, nil, "no recipient names in what John reads") end
end

function T.test_gold_letter_never_leaves_char_under_floor_after_wallet_drop()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = {} } })
    local X = ns.Transfer
    db.chars = { [X.Me()] = { name = "Torpor", realm = "R" }, ["Vault-R"] = { name = "Vault", surname = "Keeper", realm = "R" } }
    assert(S.SetGold(1000000, "Vault Keeper"))
    _G.GetMoney = function() return 5000000 end
    S.Plan(); W.Advance(0.5)
    eq(S.form.money, 3999970)
    _G.GetMoney = function() return 3000000 end -- spent 200g at the mailbox before the click
    local ok = S.Check()
    eq(ok, true); eq(S.form.money, 3000000 - 1000000 - 30, "lowered to what is spare now")
    S.sendBtn:Click()
    assert(st.money + 30 <= 3000000 - 1000000 + 30, "never past the floor")
    st.sent(); W.Advance(0.5)
    S.Plan(); W.Advance(0.5)
    _G.GetMoney = function() return 1000000 end
    S.Clear(); S.FillNext()
    local ok2, why = S.Check()
    eq(ok2, false); assert(why and why ~= "", "a reason")
end

function T.test_gold_keep_tool_only_names_own_characters()
    local db = {}
    local ns, S, st = setupQ({ db = db, bags = { [0] = {} } })
    local X = ns.Transfer
    db.chars = { [X.Me()] = { name = "Torpor", realm = "R" }, ["Vault-R"] = { name = "Vault", surname = "Keeper", realm = "R" } }
    local r = ns.Tools.Call("mail.gold_keep", { gold = 10, to = "Random Stranger" })
    eq(r.ok, false, "a free-text name from John is refused"); eq(db.mail and db.mail.gold and db.mail.gold[X.Me()], nil)
    r = ns.Tools.Call("mail.gold_keep", { gold = 10, to = "Vault Keeper" })
    eq(r.ok, true); eq(db.mail.gold[X.Me()].to, "Vault Keeper")
    assert(not S.SetGold(100, string.rep("x", 60)), "UI path caps the name length")
end

return T
