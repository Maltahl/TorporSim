-- F363 (+ merged F366): the mailbox inbox engine (Mailbox.lua). Spec wow-forever-cleanroom/specs/mail-inbox.md section 10.
-- A fake inbox server: an emptied letter is deleted and the rest move up, 50 shown at most (the rest wait for CheckInbox), the
-- command-pending flag, MAIL_FAILED, bags with stacks and the reagent bag 5.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, m) if a ~= b then error((m or "") .. ": expected " .. tostring(b) .. ", got " .. tostring(a), 2) end end
local NOW = 1000000

-- letters: { sender, subject, money, cod, days, items = { {id, count} }, gm, canReply (default true), returned, inv }
local S
local function server(letters, o)
    o = o or {}
    S = { all = letters, cap = o.cap or 50, calls = {}, pending = false, checks = 0, can = o.can ~= false, wait = o.wait or 0,
        bags = o.bags or { [0] = { n = 16, items = {} } }, ui = {} }
    local function call(s) S.calls[#S.calls + 1] = s end
    local function shown() return math.min(#S.all, S.view or S.cap) end
    S.view = math.min(#S.all, S.cap)
    local function L(i) if i <= shown() then return S.all[i] end end
    local function gone(i)
        local m = S.all[i]
        if m and (m.money or 0) == 0 and #(m.items or {}) == 0 and not m.keep then table.remove(S.all, i); S.view = S.view - 1 end
    end
    _G.GetInboxNumItems = function() return shown(), #S.all end
    _G.GetInboxHeaderInfo = function(i)
        local m = L(i)
        if not m then return nil end
        return nil, nil, m.sender, m.subject or "", m.money or 0, m.cod or 0, m.days or 30, #(m.items or {}) > 0 and #m.items or nil, m.read or false,
            m.returned or false, false, m.canReply ~= false, m.gm or false
    end
    _G.GetInboxItem = function(i, a) local it = L(i) and (L(i).items or {})[a]; if it then return "Item" .. it[1], it[1], "tex", it[2], 2, true end end
    _G.GetInboxItemLink = function(i, a) local it = L(i) and (L(i).items or {})[a]; if it then return "|Hitem:" .. it[1] .. "|h[x]|h" end end
    _G.GetInboxInvoiceInfo = function(i) return L(i) and L(i).inv end
    _G.InboxItemCanDelete = function(i) local m = L(i); return m and m.canReply ~= false or false end
    _G.ATTACHMENTS_MAX_RECEIVE = 16
    _G.AUCTION_SOLD_MAIL_SUBJECT, _G.AUCTION_EXPIRED_MAIL_SUBJECT = "Auction successful: %s", "Auction expired: %s"
    _G.AUCTION_REMOVED_MAIL_SUBJECT, _G.AUCTION_OUTBID_MAIL_SUBJECT = "Auction cancelled: %s", "Outbid on %s"
    -- bags: [bag] = { n = slots, family = 0, items = { [slot] = {id, count} } }
    local function free(b) local x = S.bags[b]; if not x then return 0, 0 end local c = 0; for s = 1, x.n do if not x.items[s] then c = c + 1 end end return c, x.family or 0 end
    _G.C_Container = {
        GetContainerNumSlots = function(b) return S.bags[b] and S.bags[b].n or 0 end,
        GetContainerNumFreeSlots = free,
        GetContainerItemInfo = function(b, s) local it = S.bags[b] and S.bags[b].items[s]; if it then return { itemID = it[1], stackCount = it[2] } end end,
    }
    _G.C_Item = { GetItemMaxStackSizeByID = function(id) return id >= 2000 and 20 or 1 end,
        GetItemInfoInstant = function(id) return id, "x", "y", "", "tex", id >= 2000 and id < 3000 and 7 or 0 end, GetItemFamily = function() return 0 end }
    local function put(id, n)
        for b = 0, 5 do local x = S.bags[b]; if x then for s = 1, x.n do local it = x.items[s]; if it and it[1] == id and it[2] + n <= 20 then it[2] = it[2] + n; return end end end end
        for b = 0, 5 do local x = S.bags[b]; if x and (b ~= 5 or (id >= 2000 and id < 3000)) then for s = 1, x.n do if not x.items[s] then x.items[s] = { id, n }; return end end end end
    end
    _G.TakeInboxMoney = function(i) call("money" .. i .. ":" .. (L(i).money or 0)); L(i).money = 0; gone(i) end
    _G.TakeInboxItem = function(i, a)
        if S.fail and S.fail(i, a) then return end
        local m = L(i); local it = table.remove(m.items, a); call("item" .. it[1]); put(it[1], it[2]); gone(i)
    end
    _G.AutoLootMailItem = function(i)
        local m = L(i); call("loot" .. i .. ":" .. (m.money or 0) .. ":" .. #(m.items or {}))
        for _, it in ipairs(m.items or {}) do put(it[1], it[2]) end
        m.items, m.money = {}, 0; gone(i)
    end
    _G.ReturnInboxItem = function(i) call("return" .. i); table.remove(S.all, i); S.view = S.view - 1 end
    _G.DeleteInboxItem = function(i) call("delete" .. i); table.remove(S.all, i); S.view = S.view - 1 end
    _G.CheckInbox = function() call("check"); S.checks = S.checks + 1; S.view = math.min(#S.all, S.cap) end
    _G.C_Mail = { IsCommandPending = function() return S.pending end, CanCheckInbox = function() return S.can, S.wait end }
    _G.InCombatLockdown = function() return S.combat or false end
    _G.time = function() return NOW end
    _G.UnitName = function() return "Torpor" end
    _G.C_FriendList = { GetNumFriends = function() return 1 end, GetFriendInfoByIndex = function() return { name = "Pal Friend" } end }
    _G.GetNumGuildMembers = function() return 1 end
    _G.GetGuildRosterInfo = function() return "Guildie Mate-Realm" end
end
local function load(letters, o)
    Mock.reset()
    _G.TorporSimDB = { chars = { ["Torpor-Realm"] = { name = "Torpor" }, ["Bank-Realm"] = { name = "Bank", surname = "Alt" } } }
    server(letters, o)
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns = Mock.load("Json", "Settings", "Tools", "Export", "Chars", "Ledger", "Mailbox", "Alts")
    _G.CreateFrame = cf
    ns.Mailbox.OnEvent("MAIL_SHOW")
    return ns.Mailbox, ns
end
-- step the run: t seconds in 0.05 s ticks
local clock = 0
local function run(B, t)
    for _ = 1, math.floor((t or 10) / 0.05 + 0.5) do clock = clock + 0.05; B.Step(clock) end
end
local function took() return table.concat(S.calls, ",") end

function T.test_kinds_order_cod_first()
    local B = load({ { sender = "Bob", cod = 50, inv = "seller", items = { { 1, 1 } } }, { sender = "GM", gm = true, money = 1 },
        { sender = "Auction House", subject = "Auction successful: Linen", inv = "seller", money = 900 }, { sender = "Auction House", inv = "buyer", items = { { 5, 1 } } },
        { sender = "Auction House", subject = "Auction expired: Wool", items = { { 6, 1 } } }, { sender = "Auction House", subject = "Auction cancelled: Silk", items = { { 7, 1 } } },
        { sender = "Auction House", subject = "Outbid on Linen", money = 300, canReply = false }, { sender = "Postmaster", subject = "Hi", canReply = false, money = 5 },
        { sender = "Bob", returned = true, items = { { 1, 1 } } }, { sender = "Bank Alt", money = 7 }, { sender = "Bob", money = 7 },
        { sender = "Bob", items = { { 1, 1 } } }, { sender = "Bob", subject = "hi" } })
    local want = { "cod", "gm", "ah_sold", "ah_won", "ah_expired", "ah_cancelled", "ah_outbid", "system", "returned", "own", "player_gold", "player_items", "player_letter" }
    local ls = B.Letters()
    for i, k in ipairs(want) do eq(ls[i].kind, k, "letter " .. i); eq(B.KindOf(i), k) end
    eq(B.KindOf(99), nil, "gone")
    eq(ls[5].item, "Wool", "the item name from the subject")
end

function T.test_subject_patterns_from_globals()
    local B = load({ { sender = "Hôtel des ventes", subject = "Vente réussie : Lin (2)", canReply = false, money = 5 } })
    _G.AUCTION_SOLD_MAIL_SUBJECT = "Vente réussie : %s (%d)" -- the game localises the subjects
    local m = B.Letters()[1]
    eq(m.kind, "ah_sold"); eq(m.item, "Lin")
    eq(("axb"):match(B.Pat("a.%s", "")), nil, "magic characters escaped")
end

function T.test_key_survives_index_shift()
    local B = load({ { sender = "Auction House", subject = "Auction successful: A", money = 10, inv = "seller" }, { sender = "Bob", subject = "x" },
        { sender = "Bob", subject = "x" } })
    local ls = B.Letters()
    eq(ls[2].key ~= ls[3].key, true, "a repeat key gets #2")
    local k = ls[2].key
    _G.TakeInboxMoney(1) -- letter 1 emptied: deleted, the rest move up
    local m = B.Find(k)
    eq(m.i, 1, "found again by key at its new index")
    eq(B.Find("nope"), nil)
end

function T.test_gold_first_then_items()
    local B = load({ { sender = "Auction House", subject = "Auction expired: Wool", items = { { 12, 1 } } }, { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 500 },
        { sender = "Bank Alt", money = 100, items = { { 14, 1 } } } }, { bags = { [0] = { n = 2, items = {} } } })
    B.Collect("all"); run(B, 5)
    eq(took(), "money2:500,loot2:100:1,loot1:0:1", "gold first; a whole letter that fits goes in one AutoLootMailItem")
    eq(B.run, nil, "done")
    assert(B.status:find("3 of 3"), B.status)
end

-- F382: the repost loop (F363) waits for "collect done" with the kind that ran, and the kind row reads "Cancelled + expired"
function T.test_collect_done_event_and_cancelled_expired_label()
    local B, ns = load({ { sender = "Auction House", subject = "Auction expired: Wool", items = { { 12, 1 } } },
        { sender = "Auction House", subject = "Auction cancelled: Linen", items = { { 13, 1 } } },
        { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 500 } }, { bags = { [0] = { n = 4, items = {} } } })
    local label
    for _, g in ipairs(B.GROUPS) do if g[1] == "ah_back" then label = g[2] end end
    eq(label, "Cancelled + expired", "kind row label")
    local fired, info = 0, nil
    if not ns.On then local subs = {}; ns.On = function(e, f) subs[e] = f end; ns.Fire = function(e) if subs[e] then subs[e](e) end end end -- Wanted.lua's bus
    ns.On("MAIL_COLLECT_DONE", function() fired = fired + 1; info = B.lastDone end)
    B.Collect("ah_back"); run(B, 5)
    eq(fired, 1, "one event per finished run")
    eq(info.group, "ah_back"); eq(info.letters, 2); eq(info.items, 2); eq(info.gold, 0)
    eq(info.complete, true, "everything taken")
    -- stopping by hand is not "done": the repost loop must not start on half a collect
    local r = ns.Tools.Call("mailbox.last_done")
    eq(r.ok, true); eq(r.r.complete, true); eq(r.r.gold, nil, "no gold amount for John")
    B.Collect("all"); B.Stop(); eq(fired, 1, "Stop does not fire")
end

function T.test_waits_while_command_pending()
    local B = load({ { sender = "Postmaster", canReply = false, money = 1 }, { sender = "Postmaster", canReply = false, money = 2 }, { sender = "Postmaster", canReply = false, money = 3 } })
    S.pending = true
    B.Collect("all"); run(B, 1); eq(#S.calls, 0, "waits while a command is pending")
    S.pending = false; run(B, 0.05); eq(#S.calls, 1, "one take")
    run(B, 0.1); eq(#S.calls, 1, "the pace: not before 0.15 s"); run(B, 0.05); eq(#S.calls, 2)
    _G.TorporSimDB.settings = { mailPace = 0.5 } -- the knob
    run(B, 0.25); eq(#S.calls, 2, "slower pace from settings"); run(B, 0.3); eq(#S.calls, 3)
end

function T.test_skip_cod_and_gm_always()
    local B = load({ { sender = "Shady", cod = 900, items = { { 15, 1 } } }, { sender = "GM", gm = true, money = 5, items = { { 16, 1 } } }, { sender = "Postmaster", canReply = false, money = 1 } })
    B.Collect("all"); run(B, 3)
    eq(took(), "money3:1"); eq(#S.all, 2, "COD and GM stay")
    B.TakeLetter(B.Letters()[1].key); run(B, 3)
    eq(#S.calls, 1, "not even from Take all on one letter")
end

function T.test_keep_player_letters()
    local B = load({ { sender = "Pal Friend", money = 50 }, { sender = "Pal Friend", subject = "hello" }, { sender = "Postmaster", canReply = false, money = 1 } })
    B.Collect("all"); run(B, 3)
    eq(took(), "money3:1", "All leaves player letters while Keep player letters is on")
    B.Collect("players"); run(B, 3)
    eq(took(), "money3:1,money1:50", "From players on purpose; the text-only letter stays")
    eq(#S.all, 1)
end

function T.test_bags_full_keeps_taking_gold()
    local B = load({ { sender = "Bank Alt", money = 100, items = { { 14, 1 }, { 15, 1 } } }, { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 700 } },
        { bags = { [0] = { n = 1, items = { { 99, 1 } } } } })
    B.Collect("all"); run(B, 3)
    eq(took(), "money1:100,money2:700", "gold taken, items stay")
    assert(B.status:find("Bags full: 2 items stayed"), B.status)
end

function T.test_no_attachment_probe_when_header_says_none()
    local B = load({ { sender = "Postmaster", canReply = false, money = 5 }, { sender = "Bank Alt", items = { { 14, 1 } } } })
    local n, gi = 0, _G.GetInboxItem
    _G.GetInboxItem = function(i, a) n = n + 1; return gi(i, a) end
    B.Read(1); eq(n, 0, "header says no items: no slot probe")
    local m = B.Read(2); eq(m.items, 1); eq(m.att[1].id, 14, "letters with items still read their slots")
end

function T.test_done_counts_only_emptied_letters()
    local B = load({ { sender = "Bank Alt", money = 100, items = { { 14, 1 }, { 15, 1 } } }, { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 700 } },
        { bags = { [0] = { n = 1, items = { { 99, 1 } } } } })
    B.Collect("all"); run(B, 3)
    assert(B.status:find("Done: 1 of 2 letters", 1, true), "the letter whose items stayed is not done: " .. B.status)
end

function T.test_room_partial_stack_and_reagent_bag()
    local B = load({}, { bags = { [0] = { n = 1, items = { { 2001, 15 } } }, [5] = { n = 1, items = {} } } })
    local room = B.Room()
    eq(B.Fits(room, 2001, 5), true, "a partial stack with room 5")
    eq(B.Fits(B.Room(), 2001, 6), true, "no stack room, but the reagent bag takes a reagent")
    eq(B.Fits(B.Room(), 50, 1), false, "the reagent bag never takes a non-reagent")
    room = B.Room()
    eq(B.Fits(room, 2500, 3), true); eq(B.Fits(room, 2501, 3), false, "the room is used up as it plans")
end

function T.test_mail_failed_item_skipped_and_no_item_stops()
    local B = load({ { sender = "Bank Alt", items = { { 20, 1 }, { 21, 1 } } } }, { bags = { [0] = { n = 1, items = {} } } })
    local failed = false
    S.fail = function(i, a) if S.all[i].items[a][1] == 20 and not failed then failed = true; B.OnEvent("MAIL_FAILED", 20); return true end end
    B.Collect("all"); run(B, 3)
    eq(took(), "item21", "the refused item is skipped, the next one taken")
    eq(B.run, nil)
    B = load({ { sender = "Postmaster", canReply = false, money = 5 }, { sender = "Postmaster", canReply = false, money = 6 } })
    _G.TakeInboxMoney = function() S.calls[#S.calls + 1] = "x"; B.OnEvent("MAIL_FAILED") end
    B.Collect("all"); run(B, 3)
    eq(#S.calls, 1); eq(B.run, nil, "a failure without an item stops"); assert(B.status:find("server said no"), B.status)
end

local function many(n) local t = {} for k = 1, n do t[k] = { sender = "Postmaster", subject = "s" .. k, canReply = false, money = k } end return t end
function T.test_cap_wait_uses_cancheckinbox_then_resumes()
    local B = load(many(52), { can = false, wait = 3 })
    eq(select(2, _G.GetInboxNumItems()), 52)
    B.Collect("all"); run(B, 9)
    eq(#S.calls, 50, "the shown 50"); eq(S.checks, 0, "not allowed yet")
    assert(B.status:find("Waiting for the server"), B.status)
    S.can = true; run(B, 3)
    eq(S.checks, 1, "one CheckInbox when the wait ends")
    B.OnEvent("MAIL_INBOX_UPDATE"); run(B, 1)
    eq(#S.calls, 53, "50 + check + the 2 that came"); eq(S.all[1], nil)
end

function T.test_cap_gives_up_after_two_empty_checks()
    local B = load(many(3), { cap = 2 })
    S.cap = 0 -- the server shows nothing more after the first page
    B.Collect("all"); run(B, 1)
    eq(S.checks, 1); B.OnEvent("MAIL_INBOX_UPDATE"); run(B, 1)
    eq(S.checks, 2); B.OnEvent("MAIL_INBOX_UPDATE"); run(B, 1)
    eq(S.checks, 2, "never in a loop"); eq(B.run, nil)
    assert(B.status:find("1 more letters are on the server"), B.status)
end

function T.test_stranger_gold_held_and_logged()
    local B = load({ { sender = "Shady Seller", money = 15000000 }, { sender = "Pal Friend", money = 5 }, { sender = "Guildie Mate", money = 6 },
        { sender = "Bank Alt", money = 7 }, { sender = "Postmaster", canReply = false, money = 1 } })
    local ls = B.Letters()
    eq(ls[1].held, true); eq(ls[2].held, false, "friend"); eq(ls[3].held, false, "guild"); eq(ls[4].held, false, "own alt")
    eq(B.HeldCount(), 1)
    B.OnEvent("MAIL_INBOX_UPDATE")
    local log = _G.TorporSimDB.mail.log
    eq(#log, 1); eq(log[1].kind, "held"); eq(log[1].sender, "Shady Seller"); eq(log[1].money, 15000000)
    B.OnEvent("MAIL_INBOX_UPDATE"); eq(#log, 1, "logged once")
    B.Collect("players"); run(B, 3)
    eq(took(), "money2:5,money2:6", "even From players never takes held gold")
    assert(B.Banner():find("1 letter with 1500g from someone you don't know"), B.Banner())
    -- Take anyway: two clicks
    local k = B.Letters()[1].key
    eq(B.TakeAnyway(k), false, "the first click arms"); eq(B.TakeAnyway(k), true)
    run(B, 1); eq(S.calls[#S.calls], "money1:15000000")
    eq(log[#log].kind, "taken")
    assert(B.LogText():find("Shady Seller"), "copy as text")
    eq(_G.TorporSimDB.mail.log ~= nil and B.SYNC == nil, true)
end

function T.test_trust_then_collect()
    local B = load({ { sender = "New Buyer", money = 400 } })
    _G.TorporSimDB.settings = { mailKeepPlayer = false }
    B.Collect("all"); run(B, 1); eq(#S.calls, 0, "held")
    local k = B.Letters()[1].key
    B.Trust(k); B.Trust(k)
    eq(_G.TorporSimDB.mail.trust["new buyer"], true)
    B.Collect("all"); run(B, 1); eq(took(), "money1:400")
    eq(_G.TorporSimDB.mail.log[#_G.TorporSimDB.mail.log].kind, "trusted")
end

function T.test_return_only_when_can_reply()
    local B = load({ { sender = "Postmaster", canReply = false, money = 5 }, { sender = "Shady Seller", money = 70 }, { sender = "Bob", subject = "text only" } })
    local ls = B.Letters()
    eq(B.Return(ls[1].key), false, "system mail cannot be returned"); eq(B.Return(ls[3].key), false, "nothing to return")
    eq(B.Return(ls[2].key), false, "armed"); eq(B.Return(ls[2].key), true)
    eq(took(), "return2"); eq(_G.TorporSimDB.mail.log[#_G.TorporSimDB.mail.log].kind, "returned")
end

function T.test_delete_asks_when_attachments()
    local B = load({ { sender = "Bob", subject = "old", items = { { 3, 1 } } }, { sender = "Shady", cod = 9, items = { { 3, 1 } } } })
    local ls = B.Letters()
    eq(B.Delete(ls[2].key), false, "never an unpaid COD")
    eq(B.Delete(ls[1].key), false); assert(B.DeleteAsk(ls[1].key):find("Delete 1 items"), B.DeleteAsk(ls[1].key))
    eq(B.Delete(ls[1].key), true); eq(took(), "delete1")
end

function T.test_select_mode_batch_one_confirm()
    local B = load({ { sender = "Bob", subject = "a" }, { sender = "Postmaster", canReply = false, subject = "b" }, { sender = "Bob", subject = "c" } })
    local ls = B.Letters()
    B.Toggle(ls[1].key); B.Toggle(ls[3].key)
    eq(B.RunSelected("delete"), false, "one confirm for the batch"); eq(B.RunSelected("delete"), true)
    run(B, 2)
    eq(took(), "delete1,delete2", "re-found by key after the first went"); eq(#S.all, 1); eq(S.all[1].subject, "b")
end

function T.test_combat_pause_resume_same_visit()
    local B = load({ { sender = "Postmaster", canReply = false, money = 1 }, { sender = "Postmaster", canReply = false, money = 2 } })
    B.Collect("all"); run(B, 0.1); eq(#S.calls, 1)
    S.combat = true; run(B, 2); eq(#S.calls, 1, "paused in combat"); assert(B.status:find("combat"), B.status)
    local v = B.run.visit
    S.combat = false; run(B, 1); eq(#S.calls, 2, "resumed"); eq(v, B.visit)
    B.Collect("all"); B.OnEvent("MAIL_CLOSED"); eq(B.run, nil, "closing stops")
end

function T.test_snapshot_one_writer_alt_store_shape()
    local B = load({ { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 5000, days = 1.5 }, { sender = "Bank Alt", days = 2.9, items = { { 9, 4 }, { 9, 2 } } } })
    B.OnEvent("MAIL_INBOX_UPDATE")
    local e = _G.TorporSimDB.chars["Torpor-Realm"]
    eq(#e.mailIn, 2); eq(e.mailIn[1].from, "Auction House"); eq(e.mailIn[1].money, 5000); eq(e.mailIn[1].expiresAt, NOW + 36 * 3600)
    eq(e.mailIn[2].items, 6); eq(e.mailIn[1].subject, nil, "headers only"); eq(e.loc.mail[1][1], 9); eq(e.loc.mail[1][2], 6)
    B.OnEvent("MAIL_CLOSED"); S.all = {}
    B.OnEvent("MAIL_INBOX_UPDATE"); eq(#e.mailIn, 2, "outside a mailbox the snapshot stays")
end

function T.test_counts_and_john_tools()
    local B, ns = load({ { sender = "Auction House", subject = "Auction successful: L", inv = "seller", money = 5 }, { sender = "Auction House", subject = "Auction expired: W", items = { { 1, 1 } } },
        { sender = "Shady", cod = 5, items = { { 1, 1 } } }, { sender = "Stranger", money = 9 } })
    local c = B.Counts()
    eq(c.all, 2); eq(c.ah_sold, 1); eq(c.ah_back, 1); eq(c.gold, 1, "held gold is not collectable"); eq(c.held, 1)
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns2 = Mock.load("Json", "Settings", "Tools", "Ledger", "Mailbox")
    _G.CreateFrame = cf
    ns2.Mailbox.OnEvent("MAIL_SHOW")
    local TL = ns2.Tools
    assert(TL.reg["mailbox.counts"] and TL.reg["mailbox.collect"].kind == "prepare" and TL.reg["mailbox.stop"].kind == "action")
    local r = TL.reg["mailbox.counts"].run({})
    eq(r.held, 1); eq(r.all, 2)
    for k in pairs(r) do assert(k ~= "senders" and k ~= "log", "no names to John") end
    local btn = TL.reg["mailbox.collect"].run({ group = "ah_sold" })
    assert(btn.label:find("Auction: sold"), btn.label); btn.click(); assert(ns2.Mailbox.run, "the click starts the run")
    _ = ns
end

-- Ledger, PriceHistory and AuctionTools read kinds through the one classifier (localised subjects, own = "First Surname" too)
function T.test_consumers_share_the_classifier()
    local _, ns = load({ { sender = "Hôtel des ventes", subject = "Enchère expirée : Laine", canReply = false, items = { { 2592, 1 } } }, { sender = "Bank Alt", money = 7 },
        { sender = "Hôtel des ventes", subject = "Vente réussie : Lin", canReply = false, money = 90, inv = "seller" } })
    _G.AUCTION_EXPIRED_MAIL_SUBJECT, _G.AUCTION_SOLD_MAIL_SUBJECT = "Enchère expirée : %s", "Vente réussie : %s"
    _G.GetInboxInvoiceInfo = function(i) if i == 3 then return "seller", "Lin", "Buyer", 0, 100, 0, 5, 0, 0, 1 end end
    _G.GetItemInfo = function() return nil end
    local cf = _G.CreateFrame; _G.CreateFrame = nil
    local ns2 = Mock.load("Json", "Settings", "Export", "Chars", "AH", "PriceHistory", "Market", "AuctionTools", "Ledger", "Mailbox")
    _G.CreateFrame = cf
    eq(ns2.Ledger.Kind(1), "ah_expired"); eq(ns2.Ledger.Kind(2), "own", "First Surname of an alt"); eq(ns2.Ledger.Kind(3), "ah_sold")
    ns2.AuctionTools.ScanMail()
    local rows = _G.TorporSimDB.ledger and _G.TorporSimDB.ledger.rows or {}
    local kinds = {}
    for _, r in ipairs(rows) do kinds[#kinds + 1] = r.kind .. ":" .. r.name end
    table.sort(kinds)
    eq(table.concat(kinds, ","), "expired:Laine,sold:Lin", "AuctionTools reads localised subjects through the classifier")
    local out = ns2.PriceHistory.ReadMail(NOW)
    local pk = {}
    for _, r in ipairs(out) do pk[#pk + 1] = r.k end
    table.sort(pk)
    eq(table.concat(pk, ","), "expired,sold")
    _ = ns
end

-- secret money is "hidden": never taken by a run (no TakeInboxMoney, no AutoLootMailItem); its items still come one by one
function T.test_hidden_money_never_taken()
    local B = load({ { sender = "Auction House", subject = "Auction expired: Wool", money = Mock.SECRET, items = { { 12, 1 } } } })
    B.Collect("all"); run(B, 2)
    eq(took(), "item12")
end

-- a /reload with the mailbox open: no MAIL_SHOW, but MailFrame is shown, so the next inbox update opens the visit
function T.test_reload_with_mailbox_open_counts_as_open()
    local B = load({ { sender = "Postmaster", canReply = false, money = 1 } })
    B.OnEvent("MAIL_CLOSED")
    _G.MailFrame = { IsShown = function() return true end }
    B.OnEvent("MAIL_INBOX_UPDATE")
    eq(B.open, true)
    _G.MailFrame = nil
end

-- a secret COD is still a COD: never taken by a run (TakeInboxItem on a COD letter pays it), never deleted
function T.test_secret_cod_is_still_cod()
    local B = load({ { sender = "Shady", cod = Mock.SECRET, items = { { 12, 1 } } } })
    local m = B.Letters()[1]
    eq(m.kind, "cod"); eq(B.CanDelete(m), false)
    B.Collect("players"); run(B, 2)
    eq(took(), "")
end

-- a batch Delete's confirm says how many items go with the letters
function T.test_batch_delete_ask_names_items()
    local B = load({ { sender = "Bob", subject = "a", items = { { 3, 1 }, { 4, 1 } } }, { sender = "Bob", subject = "b" } })
    for _, m in ipairs(B.Letters()) do B.Toggle(m.key) end
    eq(B.RunSelected("delete"), false)
    assert(B.status:find("2 letters") and B.status:find("2 items"), B.status)
end

return T
