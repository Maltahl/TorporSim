-- F365: the mail address book + To autocomplete (MailBook.lua). Spec: wow-forever-cleanroom/specs/mail-send.md section 2.
-- My characters (same realm + faction, level, gold, free slots), other-account alts, recent 20 per realm-faction, guild, friends,
-- contacts with notes; full "First Surname" names; last recipient per character pre-fills a blank To; never to self.
local here = (debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".")
local Mock = dofile(here .. "/wow_mock.lua")
local W = dofile(here .. "/wow_frames.lua")
local MF = dofile(here .. "/mail_fake.lua")
local T = {}
local G0, fmt0 = {}, string.format
for k, v in pairs(_G) do G0[k] = v end
local function clean()
    for k in pairs(_G) do if G0[k] == nil then _G[k] = nil end end
    for k, v in pairs(G0) do _G[k] = v end
    string.format = fmt0
end
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local function names(list) local o = {}; for _, e in ipairs(list) do o[#o + 1] = e.name end; return table.concat(o, ",") end

local NOW = 1765000000
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.time = function() return NOW end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Vale" end end
    _G.TorporSimDB, _G.TorporSimCharDB = opts.db or {}, {}
    _G.TorporSimDB.chars = opts.chars or {
        ["Torpor Vale-Realm"] = { name = "Torpor", surname = "Vale", realm = "Realm", faction = "Alliance", level = 60 },
        ["Brin Ashford-Realm"] = { name = "Brin", surname = "Ashford", realm = "Realm", faction = "Alliance", level = 42, money = 1234500, free = 17, class = "mage",
            profs = { { "Tailoring", 225, 300 } } },
        ["Old-Realm"] = { name = "Old", realm = "Realm", faction = "Alliance", level = 12 },
        ["Horde Guy-Realm"] = { name = "Horde", surname = "Guy", realm = "Realm", faction = "Horde", level = 60 },
        ["Far Away-Other"] = { name = "Far", surname = "Away", realm = "Other", faction = "Alliance", level = 60 },
    }
    _G.print = function() end
    _G.GetNumGuildMembers = function() return 2 end
    local roster = { { "Bo Stone-Realm", "Officer", 1, 55, nil, "Ironforge", "", nil, true, nil, "WARRIOR" },
        { "Torpor Vale-Realm", "Member", 3, 60, nil, "", "", nil, true, nil, "SHAMAN" } }
    _G.GetGuildRosterInfo = function(i) local r = roster[i]; if r then return unpack(r, 1, 11) end end
    _G.C_FriendList = { GetNumFriends = function() return 1 end,
        GetFriendInfoByIndex = function(i) if i == 1 then return { name = "Bonnie Reed", connected = false, className = "Priest", level = 30 } end end }
    local st = MF.install(W, opts)
    local ns = Mock.load("Swap", "Orders", "Tools", "Ledger", "Export", "Chars", "GuildChat", "MailSend", "MailBook", "MailView")
    return ns, ns.MailBook, ns.MailSend, st
end

function T.test_sources_full_names_and_my_characters()
    local ns, B = setup()
    local list = B.Entries()
    local by = {}
    for _, e in ipairs(list) do by[e.name] = e end
    local brin = by["Brin Ashford"]
    assert(brin and brin.src == "mine", "same realm-faction alt, full First Surname name")
    eq(brin.level, 42); eq(brin.money, 1234500); eq(brin.free, 17)
    assert(by["Old"] and by["Old"].short, "first name only: flagged for 'log in once'")
    eq(list[1].name, "Brin Ashford", "my characters: highest level first"); eq(list[2].name, "Old")
    assert(not by["Horde Guy"], "other faction left out"); assert(not by["Far Away"], "other realm left out")
    eq(by["Bo Stone"] and by["Bo Stone"].src, "guild", "guild roster read live, realm stripped")
    eq(by["Bonnie Reed"] and by["Bonnie Reed"].src, "friend")
    assert(not by["Torpor Vale"] and not by["Torpor"], "never self")
    assert(not (_G.TorporSimDB.mail.book or {})["Realm-Alliance"] or not _G.TorporSimDB.mail.book["Realm-Alliance"].guild, "guild never stored")
end

function T.test_autocomplete_order_and_full_names()
    local ns, B = setup()
    B.AddContact("Bob Marsh", "buys leather")
    B.AddOther("Bea Other")
    B.Sent("Bram Kettle")
    eq(names(B.Complete("b")), "Brin Ashford,Bea Other,Bram Kettle,Bo Stone,Bonnie Reed,Bob Marsh", "mine, other, recent, guild, friends, contacts")
    eq(names(B.Complete("ash")), "Brin Ashford", "matches the surname")
    eq(names(B.Complete("BRIN A")), "Brin Ashford", "matches First Surname, any case")
    eq(names(B.Complete("")), "", "nothing before one character")
    eq(names(B.Complete("tor")), "", "never self")
    local c = B.Complete("bob")[1]
    eq(c.note, "buys leather", "contact note")
end

function T.test_recent_capped_20_per_realm()
    local ns, B = setup()
    for i = 1, 25 do B.Sent("Pal" .. i .. " Smith") end
    B.Sent("Pal3 Smith")
    local r = B.Store().recent
    eq(#r, 20, "capped"); eq(r[1].name, "Pal3 Smith", "newest first, no duplicate")
    local n = 0
    for _, e in ipairs(r) do if e.name == "Pal3 Smith" then n = n + 1 end end
    eq(n, 1)
    _G.UnitFactionGroup = function() return "Horde", "Horde" end
    eq(#B.Store().recent, 0, "per realm-faction")
end

function T.test_never_to_self()
    local ns, B, S = setup()
    B.Sent("Torpor Vale"); B.Sent("Torpor")
    eq(#B.Store().recent, 0, "self never recorded")
    S.form.to = "Torpor"
    local ok, why = S.Check(); eq(ok, false); eq(why, "That is you")
end

function T.test_remember_last_recipient_per_character_prefills()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    S.form.to, S.form.subject = "Bo Stone", "Hi"
    _G.GetMoney = function() return 5000000 end
    S.Refresh(); S.sendBtn:Click(); st.sent()
    eq(S.form.to, "", "cleared after success")
    eq(B.Store().recent[1].name, "Bo Stone", "recent on success")
    ns.MailView.ShowTab("inbox"); ns.MailView.ShowTab("send")
    eq(S.form.to, "Bo Stone", "blank To pre-fills the last recipient")
    eq(S.toBox:GetText(), "Bo Stone")
    S.form.to = "Bonnie Reed"; ns.MailView.ShowTab("send")
    eq(S.form.to, "Bonnie Reed", "a typed To is never replaced")
    S.form.to = ""; B.Store().last = {}; _G.TorporSimDB.mail.rememberLast = false
    B.Sent("Bo Stone"); ns.MailView.ShowTab("send")
    eq(S.form.to, "", "switch off: no pre-fill")
end

function T.test_failed_send_not_recent()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    S.form.to, S.form.subject = "Bo Stone", "Hi"
    _G.GetMoney = function() return 5000000 end
    S.Refresh(); S.sendBtn:Click(); assert(S.flight, "sent"); W.Fire("MAIL_FAILED")
    eq(#B.Store().recent, 0)
end

function T.test_contacts_other_remove_and_notes()
    local ns, B = setup()
    B.AddContact("bob marsh", "x")
    eq(B.Store().contacts["bob marsh"], "x", "stored by the typed name")
    B.AddContact("Bob Marsh", "leather"); B.SetNote("Bob Marsh", "skins")
    eq(B.Store().contacts["Bob Marsh"], "skins"); eq(B.Store().contacts["bob marsh"], nil, "one contact per name, any case")
    B.Remove("contact", "Bob Marsh"); eq(B.Store().contacts["Bob Marsh"], nil)
    B.Sent("Bram Kettle"); B.Remove("recent", "Bram Kettle"); eq(#B.Store().recent, 0)
    B.AddOther("Bea Other"); B.Remove("other", "Bea Other"); eq(#B.Store().other, 0)
    eq(B.AddContact("Torpor", "me"), nil, "never self")
end

function T.test_dropdown_tab_takes_top()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    S.toBox:SetText("br"); W.Run(S.toBox, "OnTextChanged", true)
    assert(B.drop and B.drop:IsShown(), "drop-down after one character")
    eq(B.dropRows[1].entry.name, "Brin Ashford")
    W.Run(S.toBox, "OnTabPressed")
    eq(S.form.to, "Brin Ashford", "Tab takes the top match")
    assert(not B.drop:IsShown(), "closed after taking")
end

function T.test_book_panel_groups_and_fill()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    B.AddContact("Bob Marsh", "leather")
    B.ToggleBook()
    assert(B.panel and B.panel:IsShown(), "book shows over the Send tab (no new window)")
    local rows = B.BookRows("")
    eq(rows[1].head, "My characters", "grouped by source")
    local fill
    for _, r in ipairs(rows) do if r.entry and r.entry.name == "Bob Marsh" then fill = r end end
    assert(fill, "contact listed")
    B.Pick(fill.entry)
    eq(S.form.to, "Bob Marsh"); assert(not B.panel:IsShown(), "book closes on pick")
end

function T.test_book_empty_search_says_so()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    B.ToggleBook()
    B.panel.search:SetText("zzz")
    local r = B.panel.rows[1]
    assert(r:IsShown(), "one row explains the empty list")
    eq(r.name:GetText(), "No one matches 'zzz': Add contact puts the name in the book")
    eq(r.entry, nil, "the row picks nobody")
    eq(B.panel.rows[2]:IsShown(), false)
end

-- the Book button sits between To and the Subject label, never over it (round-1 review)
function T.test_book_button_leaves_subject_label_visible()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    local subj
    for _, r in ipairs({ S.pane:GetRegions() }) do if r.GetText and r:GetText() == "Subject" then subj = r end end
    assert(subj, "Subject label")
    assert(S.bookBtn:GetRight() <= subj:GetLeft(), "Book button " .. S.bookBtn:GetRight() .. " covers Subject at " .. subj:GetLeft())
end

-- John (F300): names come back only for my characters and the guild; friends, recent and contacts are counted, never named;
-- no gold, free slots or notes ever reach the server (alts-datastore rule 2, privacy)
function T.test_john_tools_private()
    local ns, B, S, st = setup()
    st.open(); ns.MailView.ShowTab("send")
    B.AddContact("Bob Marsh", "leather")
    local r = ns.Tools.Call("mail.book_find", { text = "b" })
    eq(r.ok, true, tostring(r.err))
    local seen = {}
    for _, e in ipairs(r.r.names) do seen[e] = true end
    assert(seen["Brin Ashford"] and seen["Bo Stone"], "own alts + guild named")
    assert(not seen["Bob Marsh"] and not seen["Bonnie Reed"], "friends and contacts never named")
    eq(r.r.others, 2, "counted")
    local blob = ns.Json and ns.Json.encode(r.r) or ""
    assert(not blob:find("1234500") and not blob:find("leather"), "no gold, no notes")
    r = ns.Tools.Call("mail.book_fill", { name = "Brin Ashford" })
    eq(r.ok, true, tostring(r.err)); eq(S.form.to, "Brin Ashford")
    r = ns.Tools.Call("mail.book_fill", { name = "Torpor Vale" })
    eq(r.r, false, "never self")
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); clean(); if not ok then error(e, 0) end end end
return T
