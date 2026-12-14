-- 4.21 P1.4: crafting commissions and materials barter in Orders.lua: the same signed update ("orders") carries d.craft and d.mat
-- besides d.items. Parsing, the outbox kinds (craft, craftstatus, mat, mataccept, matdone, matcancel, matcounter), reconcile when the
-- server lists them, the Orders tab sections with their buttons, the counter draft, toasts and the COD mail forms.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = 1765000000

local synced, crafts, mats
-- the guild-roster globals outlive Mock.reset (only the UI-harness client installs them): put back what we found
local OLD_N, OLD_R = _G.GetNumGuildMembers, _G.GetGuildRosterInfo
local function setup(o)
    o = o or {}
    Mock.reset({ name = o.me or "Maltahl" })
    _G.GetNumGuildMembers, _G.GetGuildRosterInfo = OLD_N, OLD_R
    _G.TorporSimDB, _G.TorporSimCharDB, _G.TorporSimSync = nil, nil, nil
    _G.time = function() return NOW end
    _G.GetItemInfo = function(id) return "Item" .. id end
    synced, crafts, mats = o.rows or {}, o.craft or {}, o.mat or {}
    local ns = Mock.load("Json", "Export", "Transfer", "Orders")
    ns.Updates = { Get = function(kind) if kind == "orders" then return { ts = NOW, d = { items = synced, craft = crafts, mat = mats } } end end }
    ns.Crafts = { Known = function() return {} end }
    ns.PriceRule = { Suggest = function(id) return nil, { mv = 777 } end }
    return ns, ns.Orders
end
local function find(rows, pat) for _, r in ipairs(rows) do if r.text:find(pat) then return r end end end
local function count(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end
local function kinds() local t = {}; for _, e in pairs(_G.TorporSimDB.ordersOut or {}) do t[#t + 1] = e.kind end; table.sort(t); return table.concat(t, ",") end

function T.test_parse_synced_craft_and_mat()
    local _, O = setup({
        craft = {
            { id = 9, i = 13444, q = 2, by = "Mem Ber", at = NOW - 60, st = "open", tip = 500 },
            { id = 8, i = 0, q = 1, by = "Wynna", at = NOW - 120, st = "taken", tk = "Maltahl", e = "Enchant Weapon - Major Agility", tip = 3000 },
            { id = 7, i = 13444, q = 1, by = "Mem Ber", at = NOW, st = "bogus" }, -- an unknown status: not shown
            { id = 6, q = 1, by = "Mem Ber", at = NOW, st = "open" }, -- no item id, not an enchant: not shown
        },
        mat = {
            { id = 5, i = 2589, q = 10, p = 30, g = "2592:4,13444:2", by = "Mem Ber", at = NOW - 60, st = "open" },
            { id = 4, i = 2592, q = 5, by = "Mem Ber", at = NOW - 60, st = "accepted", acc = "Maltahl", pi = 5 },
            { id = 3, i = 2589, q = 1, by = "Grimbo", at = NOW, st = "done" },
            { id = 2, i = 2589, q = 1, at = NOW, st = "open" }, -- no name: not shown
        },
    })
    local c = O.CraftSynced()
    eq(#c, 2, "only the well-formed craft rows")
    eq(c[1].id, 9); eq(c[1].i, 13444); eq(c[1].tip, 500); eq(c[1].st, "open")
    eq(c[2].id, 8); eq(c[2].i, 0); eq(c[2].e, "Enchant Weapon - Major Agility"); eq(c[2].tk, "Maltahl")
    local m = O.MatSynced()
    eq(#m, 3)
    eq(m[1].id, 5); eq(m[1].p, 30); eq(m[2].id, 4); eq(m[2].acc, "Maltahl"); eq(m[2].pi, 5)
    eq(#m[1].gives, 2, "the gives list is parsed")
    eq(m[1].gives[1].id, 2592); eq(m[1].gives[1].qty, 4)
    eq(m[1].gives[2].id, 13444); eq(m[1].gives[2].qty, 2)
end

function T.test_craft_order_queue_validation()
    local _, O = setup()
    local oid = O.CraftOrder({ itemId = 13444, qty = 2 })
    assert(oid, "a craft commission queues")
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "craft"); eq(e.char, "Maltahl"); eq(e.sub, "craft"); eq(e.itemId, 13444); eq(e.qty, 2)
    -- the same commission again: dedupe
    local again, how = O.CraftOrder({ itemId = 13444, qty = 2 })
    eq(again, oid); eq(how, "dupe"); eq(count(_G.TorporSimDB.ordersOut), 1)
    -- enchant: the name is required, the spell id optional
    local eid = O.CraftOrder({ sub = "enchant", enchant = { name = "Enchant Weapon - Major Agility" } })
    assert(eid and eid ~= oid)
    local ee = _G.TorporSimDB.ordersOut[eid]
    eq(ee.sub, "enchant"); eq(ee.enchant.name, "Enchant Weapon - Major Agility"); eq(ee.itemId, nil, "an enchant has no item")
    local bad1, err1 = O.CraftOrder({ sub = "enchant", enchant = { name = "x" } }); assert(not bad1 and err1:find("enchant"), tostring(err1))
    local bad2, err2 = O.CraftOrder({ sub = "enchant" }); assert(not bad2 and err2:find("enchant"), tostring(err2))
    local bad3, err3 = O.CraftOrder({ sub = "smithing", itemId = 1 }); assert(not bad3 and err3:find("kind"), tostring(err3))
    -- gather is like craft on the client (the server refuses unknown item ids)
    local gid = O.CraftOrder({ sub = "gather", itemId = 7910, qty = 5 })
    assert(gid and _G.TorporSimDB.ordersOut[gid].sub == "gather")
    -- validation: quantity, item id, tip
    local b1 = O.CraftOrder({ itemId = 13444, qty = 0 }); assert(not b1)
    local b2 = O.CraftOrder({ itemId = 13444, qty = 1001 }); assert(not b2)
    local b3 = O.CraftOrder({}); assert(not b3, "an item is required")
    local b4 = O.CraftOrder({ itemId = 13444, tip = 2e8 }); assert(not b4, "tip over 2g is refused")
    -- a note: pipes and control characters are stripped (the wire drops such notes), long notes are truncated
    local nid = O.CraftOrder({ itemId = 13444, qty = 1, note = ("a|b\31c"):rep(60) .. string.rep("x", 300) })
    assert(nid)
    local note = _G.TorporSimDB.ordersOut[nid].note
    eq(#note, 200, "truncated to 200")
    eq(note:find("|"), nil, "no pipes"); eq(note:find("\31"), nil, "no control characters")
    eq(note:sub(1, 3), "abc", "the pipes and control characters are out")
end

function T.test_set_craft_status()
    local _, O = setup()
    local r = { id = 9 }
    local oid = O.SetCraftStatus(r, "taken")
    assert(oid)
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "craftstatus"); eq(e.orderId, 9); eq(e.status, "taken"); eq(e.char, "Maltahl")
    local again, how = O.SetCraftStatus(r, "taken")
    eq(again, oid); eq(how, "dupe", "the same status queues once")
    local other = O.SetCraftStatus(r, "crafted")
    assert(other and other ~= oid, "a different status is another entry")
    -- there is no cancelled status on a commission; the requester cannot cancel (the taker releases)
    local bad, err = O.SetCraftStatus(r, "cancelled"); assert(not bad and err, tostring(err))
    local bad2 = O.SetCraftStatus({}, "taken"); assert(not bad2, "a row without an id")
end

function T.test_mat_offer_accept_done_cancel_counter()
    local _, O = setup()
    local oid = O.MatOffer({ itemId = 2589, qty = 10, copperEach = 30, gives = { { itemId = 2592, qty = 4 } }, preferred = "Wynna", note = "need it for the week" })
    assert(oid)
    local e = _G.TorporSimDB.ordersOut[oid]
    eq(e.kind, "mat"); eq(e.itemId, 2589); eq(e.qty, 10); eq(e.copperEach, 30); eq(e.preferred, "Wynna"); eq(e.note, "need it for the week")
    eq(e.gives[1].itemId, 2592); eq(e.gives[1].qty, 4)
    -- validation: item, quantity, price, gives
    assert(not O.MatOffer({}), "an item is required")
    assert(not O.MatOffer({ itemId = 2589, qty = 1001 }), "quantity over 1000")
    assert(not O.MatOffer({ itemId = 2589, qty = 10, copperEach = 2e9 }), "price over 1000000000 each")
    local many = {}
    for i = 1, 6 do many[#many + 1] = { itemId = 200 + i, qty = 1 } end
    assert(not O.MatOffer({ itemId = 2589, qty = 10, gives = many }), "at most 5 give items")
    -- responses carry the offer id
    local a = O.MatAccept({ id = 5 }); assert(a and _G.TorporSimDB.ordersOut[a].kind == "mataccept" and _G.TorporSimDB.ordersOut[a].orderId == 5)
    local d = O.MatDone({ id = 5 }); assert(d and _G.TorporSimDB.ordersOut[d].kind == "matdone")
    local k = O.MatCancel({ id = 5 }); assert(k and _G.TorporSimDB.ordersOut[k].kind == "matcancel")
    assert(not O.MatAccept({}), "a row without an id")
    -- a counter-offer: gold or gives, at least one
    local cid = O.MatCounter({ id = 5 }, { copperEach = 20, preferred = "Wynna" })
    assert(cid and cid ~= a)
    local ce = _G.TorporSimDB.ordersOut[cid]
    eq(ce.kind, "matcounter"); eq(ce.orderId, 5); eq(ce.copperEach, 20); eq(ce.preferred, "Wynna")
    local noGold = O.MatCounter({ id = 5 }, { gives = { { itemId = 2592, qty = 1 } } })
    assert(noGold, "a counter with gives and no gold")
    local neither = O.MatCounter({ id = 5 }, {}); assert(not neither, "a counter needs gold or gives")
    local bad = O.MatCounter({}, { copperEach = 5 }); assert(not bad, "a row without an id")
end

function T.test_reconcile_commissions_and_offers()
    local o = { craft = {}, mat = {} }
    local _, O = setup(o)
    -- queued but not listed yet: stays in the outbox
    local oid = O.CraftOrder({ itemId = 13444, qty = 2 })
    O.Reconcile()
    assert(_G.TorporSimDB.ordersOut[oid], "not listed: still waiting")
    -- listed on the server: leaves the outbox
    o.craft[1] = { id = 9, i = 13444, q = 2, by = "Maltahl", at = NOW, st = "open", o = oid }
    O.Reconcile()
    eq(_G.TorporSimDB.ordersOut[oid], nil, "the listed commission leaves the outbox")
    -- a status update is done when the server lists the new status
    local st = O.SetCraftStatus({ id = 9 }, "taken")
    o.craft[1].st = "taken"
    O.Reconcile()
    eq(_G.TorporSimDB.ordersOut[st], nil, "the listed status leaves the outbox")
    -- a materials offer: accepted / done / cancelled
    local mo = O.MatOffer({ itemId = 2589, qty = 10, copperEach = 30 })
    local acc = O.MatAccept({ id = 7 })
    local done = O.MatDone({ id = 7 })
    local canc = O.MatCancel({ id = 8 })
    o.mat[1] = { id = 7, i = 2589, q = 10, p = 30, by = "Maltahl", at = NOW, st = "accepted", acc = "Wynna" }
    o.mat[2] = { id = 8, i = 2589, q = 10, by = "Grimbo", at = NOW, st = "cancelled" }
    O.Reconcile()
    eq(_G.TorporSimDB.ordersOut[acc], nil, "the accepted offer leaves the outbox")
    eq(_G.TorporSimDB.ordersOut[canc], nil, "the cancelled offer leaves the outbox")
    assert(_G.TorporSimDB.ordersOut[mo], "my offer is still open")
    assert(_G.TorporSimDB.ordersOut[done], "not done yet")
    o.mat[1].st = "done"
    O.Reconcile()
    eq(_G.TorporSimDB.ordersOut[done], nil, "the done offer leaves the outbox")
    -- a counter-offer is done when the server lists a counter to my offer
    local cnt = O.MatCounter({ id = 7 }, { copperEach = 20 })
    o.mat[3] = { id = 20, i = 2589, q = 10, p = 20, by = "Wynna", at = NOW, st = "open", pi = 7 }
    O.Reconcile()
    eq(_G.TorporSimDB.ordersOut[cnt], nil, "the listed counter leaves the outbox")
end

function T.test_notify_craft_and_mat_news()
    local notices = {}
    local ns, O = setup({
        craft = { { id = 9, i = 13444, q = 2, by = "Maltahl", at = NOW - 60, st = "taken", tk = "Wynna" } },
        mat = {
            { id = 5, i = 2589, q = 10, p = 30, by = "Maltahl", at = NOW - 60, st = "accepted", acc = "Wynna" },
            { id = 6, i = 2589, q = 10, p = 40, by = "Wynna", at = NOW - 60, st = "open", pi = 5 },
        },
    })
    ns.Theme = { Notice = function(title, text) notices[#notices + 1] = text end }
    O.Notify()
    local joined = table.concat(notices, "|")
    assert(joined:find("took your commission"), joined)
    assert(joined:find("accepted your materials offer"), joined)
    assert(joined:find("countered"), joined)
    eq(#notices, 3, "three toasts")
    O.Notify()
    eq(#notices, 3, "nothing told twice")
    local seen = _G.TorporSimDB.ordersSeen
    assert(seen["c9"] and seen["m5"] and seen["M6"], "the told states are kept")
end

function T.test_guild_rows_craft_and_mat_sections()
    local ns, O = setup({
        craft = {
            { id = 9, i = 13444, q = 2, by = "Mem Ber", at = NOW - 60, st = "open", tip = 500 },
            { id = 8, i = 0, q = 1, by = "Wynna", at = NOW - 120, st = "taken", tk = "Maltahl", e = "Enchant Weapon - Major Agility" },
            { id = 7, i = 13446, q = 1, by = "Mem Ber", at = NOW, st = "taken", tk = "Brannoc" },
        },
        mat = {
            { id = 5, i = 2589, q = 10, p = 30, by = "Mem Ber", at = NOW - 60, st = "accepted", acc = "Maltahl" },
            { id = 4, i = 2589, q = 10, p = 20, by = "Mem Ber", at = NOW - 60, st = "accepted", acc = "Maltahl", pi = 5 },
            { id = 3, i = 2592, q = 5, p = 500, g = "2589:2", by = "Wynna", at = NOW - 60, st = "open" },
        },
    })
    local rows = O.GuildRows("all")
    -- the crafting commissions section
    local h = find(rows, "Crafting commissions")
    assert(h and h.head and h.text:find("%(3%)"), h and h.text)
    local a = find(rows, "Item13444")
    assert(a.text:find("2 x Item13444 for Mem Ber") and a.text:find("open"), a.text)
    assert(a.right:find("tip 5s"), a.right)
    eq(a.a[1], "Take it")
    local ench = find(rows, "Enchant Weapon")
    assert(ench and ench.text:find("for Wynna") and ench.text:find("taken"), ench and ench.text)
    eq(ench.a[1], "Mark crafted"); eq(ench.b[1], "Release", "the taker can release")
    local other = find(rows, "Item13446")
    eq(other.a, nil, "someone else's taken commission: nothing to do")
    -- the materials barter section: an accepted counter counts once (its parent is hidden)
    local hm = find(rows, "Materials barter")
    assert(hm and hm.head and hm.text:find("%(2%)"), "the accepted counter counts once: " .. (hm and hm.text or ""))
    local mo = find(rows, "Item2592")
    assert(mo.text:find("5 x Item2592 for Wynna") and mo.text:find("open"), mo.text)
    assert(mo.text:find("also wants") and mo.text:find("Item2589"), mo.text)
    assert(mo.right:find("5s each"), mo.right)
    eq(mo.a[1], "Accept"); eq(mo.b[1], "Counter")
    local acc = find(rows, "counter to #5")
    assert(acc and acc.text:find("accepted"), acc and acc.text)
    eq(acc.a[1], "Mark done"); eq(acc.b[1], "Cancel")
    -- filter "mine": only my commissions and my offers
    local mine = O.GuildRows("mine")
    local hm2 = find(mine, "Crafting commissions"); assert(hm2.text:find("%(1%)"), hm2.text)
    local hm3 = find(mine, "Materials barter"); assert(hm3.text:find("%(1%)"), hm3.text)
end

function T.test_mat_counter_draft()
    local ns, O = setup({ mat = { { id = 4, i = 2592, q = 5, p = 50, by = "Wynna", at = NOW - 60, st = "open" } } })
    local rows = O.GuildRows("all")
    local mo = find(rows, "Item2592")
    eq(mo.b[1], "Counter")
    mo.b[2]()
    local d = O.matDraft
    assert(d and d.row.id == 4, "the draft opens on that offer")
    eq(d.line.qty, 5); eq(d.line.price, 50)
    rows = O.GuildRows("all")
    local hd = find(rows, "Counter offer")
    assert(hd and hd.head, "the draft section shows")
    local de
    for _, r in ipairs(rows) do if r.kind == "draftEnd" then de = r end end
    assert(de and de.a and de.a[1] == "Send counter", "the draft has a Send counter button")
    d.line.price = 40
    de.a[2]()
    local e
    for _, x in pairs(_G.TorporSimDB.ordersOut) do if x.kind == "matcounter" then e = x end end
    assert(e, "the counter is queued")
    eq(e.orderId, 4); eq(e.copperEach, 40); eq(e.char, "Maltahl")
    eq(O.matDraft, nil, "the draft closes after sending")
end

function T.test_outbox_rows_for_new_kinds()
    local _, O = setup()
    O.CraftOrder({ itemId = 13444, qty = 2 })
    O.SetCraftStatus({ id = 9 }, "taken")
    O.MatOffer({ itemId = 2589, qty = 10, copperEach = 30 })
    local rows = O.GuildRows("all")
    local h = find(rows, "Outbox")
    assert(h and h.head and h.text:find("%(3%)"), h and h.text)
    assert(find(rows, "commission"), "the craft row is described")
    assert(find(rows, "#9"), "the status row names the commission")
    assert(find(rows, "Item2589"), "the materials row names the item")
end

function T.test_prepare_craft_and_mat_mail()
    local ns, O = setup({
        craft = { { id = 9, i = 13444, q = 2, by = "Mem Ber", at = NOW, st = "crafted", tip = 500 },
                  { id = 8, i = 0, q = 1, by = "Mem Ber", at = NOW, st = "crafted", e = "Enchant Weapon" } },
        mat = { { id = 5, i = 2589, q = 10, p = 30, by = "Maltahl", at = NOW, st = "accepted", acc = "Wynna" } },
    })
    local set, attached, cod = {}, {}, nil
    local function box(k) return { SetText = function(_, v) set[k] = v end } end
    _G.SendMailFrame, _G.SendMailNameEditBox, _G.SendMailSubjectEditBox = {}, box("to"), box("subject")
    _G.SendMailMoney = {}
    _G.SendMailCODButton = { SetChecked = function() end }
    _G.SendMailSendMoneyButton = { SetChecked = function() end }
    _G.MoneyInputFrame_SetCopper = function(f, c) if f == _G.SendMailMoney then cod = c end end
    _G.ClickSendMailItemButton = function(i) attached[#attached + 1] = i end
    _G.C_Container = {
        GetContainerNumSlots = function(b) return b == 0 and 3 or 0 end,
        GetContainerItemInfo = function(b, s) if b == 0 then return ({ { itemID = 13444, stackCount = 2 }, { itemID = 2589, stackCount = 10 }, nil })[s] end end,
        PickupContainerItem = function() end,
    }
    _G.GetNumGuildMembers = function() return 1 end
    _G.GetGuildRosterInfo = function() return "Mem Ber-PvP" end
    ns.Transfer.atMail = true; O.mailOpen = true
    -- the craft mail: the commissioned item to the requester, COD = the tip
    local ok = O.PrepareCraftMail({ id = 9, i = 13444, q = 2, by = "Mem Ber", st = "crafted", tip = 500 })
    assert(ok, "the craft mail is filled")
    eq(set.to, "Mem Ber-PvP", "the roster's mailable name")
    eq(#attached, 1, "the stack of 2")
    eq(cod, 500, "COD = the tip")
    -- an enchant commission has no item to mail
    eq(O.PrepareCraftMail({ id = 8, i = 0, q = 1, by = "Mem Ber", st = "crafted" }), false, "an enchant needs no mail")
    -- the materials mail: the offered item to the acceptor, COD = price x qty
    _G.GetNumGuildMembers = function() return 1 end
    _G.GetGuildRosterInfo = function() return "Wynna-PvP" end
    set, attached, cod = {}, {}, nil
    local ok2 = O.PrepareMatMail({ id = 5, i = 2589, q = 10, p = 30, by = "Maltahl", st = "accepted", acc = "Wynna" })
    assert(ok2, "the materials mail is filled")
    eq(set.to, "Wynna-PvP")
    eq(#attached, 1, "the stack of 10")
    eq(cod, 300, "COD = 10 x 30c")
    -- not at the mailbox: nothing is filled
    ns.Transfer.atMail = false
    set, attached, cod = {}, {}, nil
    assert(not O.PrepareMatMail({ id = 5, i = 2589, q = 10, p = 30, by = "Maltahl", st = "accepted", acc = "Wynna" }), "not at the mailbox")
    _G.GetNumGuildMembers, _G.GetGuildRosterInfo = OLD_N, OLD_R
end

return T