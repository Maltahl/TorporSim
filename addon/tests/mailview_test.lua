-- F309: TorporSim's mail window replaces Blizzard's MailFrame (MailView.lua). Fade + cover, never Hide (its hide path ends the
-- session); Close = CloseMail(); Send tab flips Blizzard's hidden tab; steps aside in gamepad mode or when another replacer is on.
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

local said
local function setup(opts)
    opts = opts or {}
    Mock.reset()
    W.install({})
    Mock.client(W)
    _G.TorporSimDB, _G.TorporSimCharDB = opts.db or {}, {}
    said = {}
    _G.print = function(...) said[#said + 1] = table.concat({ ... }, " ") end
    local st = MF.install(W, opts)
    if opts.before then opts.before(st) end
    local ns = Mock.load("Swap", "Orders", "Tools", "Ledger", "MailSend", "MailView", "Mailbox")
    return ns, st, _G.MailFrame
end
local function letters()
    return {
        { sender = "Bo Stone", subject = "Herbs", money = 0, cod = 0, days = 20, items = { { 2447, 20, "Peacebloom" } }, body = "For the potions" },
        { sender = "Alliance Auction House", subject = "Auction successful: Linen Cloth", money = 12345, days = 29 },
        { sender = "Kel Dun", subject = "Order 7", money = 0, cod = 50000, days = 2, items = { { 13444, 5, "Major Mana Potion" } } },
    }
end

function T.test_onshow_fades_not_hides()
    local ns, st, mf = setup({ letters = letters() })
    st.open()
    eq(st.hides, 0, "MailFrame:Hide never called"); eq(mf:IsShown(), true, "the session frame stays shown")
    eq(mf:GetAlpha(), 0, "faded")
    local v = _G.TorporSimMailFrame
    assert(v and v:IsShown(), "ours shown")
    local p, rel = v:GetPoint(1)
    eq(rel, mf, "anchored to MailFrame"); eq(p, "TOPLEFT")
    assert(v:GetWidth() >= mf:GetWidth() and v:GetHeight() >= mf:GetHeight() + 28, "covers MailFrame and its tab strip")
    eq(v:GetFrameStrata(), "HIGH", "above the mailbox, under StaticPopup (DIALOG)")
    assert(not has(_G.UISpecialFrames or {}, "TorporSimMailFrame"), "never in UISpecialFrames")
    eq(ns.MailView.KEY, "mail")
    assert(ns.Swap.regs.mail, "registered with the swap helper")
end

function T.test_close_calls_closemail()
    local ns, st, mf = setup({ letters = letters() })
    st.open()
    ns.MailView.Close()
    assert(has(st.calls, "CloseMail"), "CloseMail called")
    eq(st.hides, 0, "we never Hide() it ourselves")
    eq(mf:IsShown(), false, "Blizzard hid it through its own path"); eq(mf:GetAlpha(), 1, "alpha back")
    eq(_G.TorporSimMailFrame:IsShown(), false, "ours hidden")
end

function T.test_mail_closed_twice_idempotent()
    local ns, st, mf = setup({ letters = letters() })
    st.open()
    _G.CloseMail()
    W.Fire("MAIL_CLOSED"); W.Fire("MAIL_CLOSED")
    eq(_G.TorporSimMailFrame:IsShown(), false); eq(mf:GetAlpha(), 1)
    st.open()
    eq(_G.TorporSimMailFrame:IsShown(), true, "opens again next visit"); eq(mf:GetAlpha(), 0)
end

function T.test_toggle_while_open_restores_alpha()
    local ns, st, mf = setup({ letters = letters() })
    st.open()
    ns.Swap.SetUseBlizzard("mail", true)
    eq(mf:GetAlpha(), 1, "Blizzard's back"); eq(_G.TorporSimMailFrame:IsShown(), false); eq(mf:IsShown(), true, "session open")
    ns.Swap.SetUseBlizzard("mail", false)
    eq(mf:GetAlpha(), 0); eq(_G.TorporSimMailFrame:IsShown(), true)
end

function T.test_switch_button_one_click()
    local ns, st, mf = setup({ letters = letters() })
    st.open()
    local b = ns.MailView.switchBtn
    assert(b and b:IsVisible(), "switch button on our window")
    b:Click()
    eq(mf:GetAlpha(), 1); eq(_G.TorporSimMailFrame:IsShown(), false); eq(mf:IsShown(), true, "mailbox still open")
    eq(_G.TorporSimDB.swap and _G.TorporSimDB.swap.mail, nil, "this visit only")
end

function T.test_error_in_build_restores_blizzard()
    local ns, st, mf = setup({ letters = letters() })
    ns.MailView.Build = function() error("boom") end
    st.open()
    eq(mf:GetAlpha(), 1, "never an invisible mailbox"); eq(st.hides, 0)
end

function T.test_gamepad_steps_aside()
    -- gamepad mode is the gamepad interface style; gamepad support merely being on (C_GamePad.IsEnabled) is not
    local ns, st, mf = setup({ letters = letters() })
    _G.C_GamePad = { IsEnabled = function() return true end }
    _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 1 end }
    st.open()
    eq(mf:GetAlpha(), 1, "gamepad: Blizzard's mailbox"); assert(not (_G.TorporSimMailFrame and _G.TorporSimMailFrame:IsShown()))
    eq(ns.Swap.Reason("mail"), "Gamepad mode: using the game's mailbox", "Settings > Windows shows why")
    _G.CloseMail(); _G.C_InputInterfaceStyle = { GetCurrentStyle = function() return 0 end }
    st.open()
    eq(mf:GetAlpha(), 0, "next visit with the mouse style (gamepad support still on): ours")
end

-- 4.20.1: TradeSkillMaster loaded for prices, its mail window not in use (its default-UI button or its mail off): ours takes over
local function tsm(ns) _G.C_AddOns = { IsAddOnLoaded = function(n) return n == "TradeSkillMaster" end } end
function T.test_tsm_loaded_but_default_ui_ours_takes_over()
    local ns, st, mf = setup({ letters = letters(), before = tsm })
    st.open()
    W.Advance(1, 0.1)
    assert(_G.TorporSimMailFrame and _G.TorporSimMailFrame:IsShown(), "ours open: TSM's own mail window is not showing")
    eq(mf:GetAlpha(), 0, "Blizzard's covered")
    eq(ns.Swap.Reason("mail"), nil)
end

function T.test_tsm_mail_window_showing_steps_aside_then_default_ui_button()
    local ns, st, mf = setup({ letters = letters(), before = tsm })
    st.open()
    mf:SetScale(0.001) -- TSM's window is up: it shrinks the game's mailbox out of sight (any of alpha/scale/offscreen/hidden parent)
    W.Advance(1, 0.1)
    assert(not (_G.TorporSimMailFrame and _G.TorporSimMailFrame:IsShown()), "ours stays off while TSM's mail window shows")
    assert(ns.Swap.Reason("mail"), "Settings shows why")
    mf:SetScale(1) -- the player presses TSM's default-UI button: the game's mailbox is back on screen
    W.Advance(1, 0.1)
    assert(_G.TorporSimMailFrame and _G.TorporSimMailFrame:IsShown(), "ours takes over")
    eq(ns.Swap.Reason("mail"), nil)
    _G.CloseMail()
    eq(_G.TorporSimMailFrame:IsShown(), false)
end

function T.test_other_replacer_steps_aside()
    local ns, st, mf = setup({ letters = letters() })
    mf:SetAlpha(0) -- another addon already faded it
    st.open()
    assert(not (_G.TorporSimMailFrame and _G.TorporSimMailFrame:IsShown()), "ours stays off")
    local n = 0
    for _, s in ipairs(said) do if s:find("Another addon is showing the mailbox", 1, true) then n = n + 1 end end
    eq(n, 1, "said once")
end

function T.test_send_tab_switches_blizzard_tab()
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.MailView.ShowTab("send")
    eq(st.tab, 2, "Blizzard's hidden Send tab"); eq(st.sendShowing, true)
    eq(_G.TorporSimDB.mail.tab, "send", "remembered")
    ns.MailView.ShowTab("inbox")
    eq(st.tab, 1)
    _G.MailFrameTab_OnClick = nil -- fallback
    ns.MailView.ShowTab("send")
    eq(st.sendShowing, true, "SetSendMailShowing fallback")
end

function T.test_reload_with_mailbox_open()
    local ns, st, mf = setup({ letters = letters(), before = function(s) _G.MailFrame:Show() end })
    eq(mf:GetAlpha(), 0, "covered at load"); assert(_G.TorporSimMailFrame:IsShown())
end

function T.test_inbox_rows_and_detail()
    local ns, st = setup({ letters = letters() })
    st.open()
    local rows = ns.MailView.Letters()
    eq(#rows, 3)
    eq(rows[1].sender, "Bo Stone"); eq(rows[2].money, 12345); eq(rows[3].cod, 50000); eq(rows[3].items, 1)
    ns.MailView.Select(1)
    eq(st.letters[1].read, true, "reading marks it read")
    ns.MailView.TakeAll(1)
    assert(has(st.calls, "AutoLootMailItem:1"))
    ns.MailView.TakeAll(3)
    assert(not has(st.calls, "AutoLootMailItem:3"), "never a COD letter in one click")
end

function T.test_cod_take_needs_two_clicks()
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.MailView.TakeItem(3, 1)
    assert(not has(st.calls, "TakeInboxItem:3:1"), "first click arms")
    ns.MailView.TakeItem(3, 1)
    assert(has(st.calls, "TakeInboxItem:3:1"), "second click pays")
end

function T.test_return_and_delete_two_clicks()
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.MailView.Return(1); eq(#st.letters, 3, "armed")
    ns.MailView.Return(1); eq(#st.letters, 2, "returned")
    ns.MailView.Delete(1); ns.MailView.Delete(1)
    eq(#st.letters, 2, "a letter with gold is never deleted")
end

function T.test_two_clicks_survive_days_ticking()
    -- days left is fractional and ticks down between two clicks; the arm key rounds the expiry to the hour (mail-inbox.md 1)
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.MailView.Return(1); st.letters[1].days = 19.9999
    ns.MailView.Return(1); eq(#st.letters, 2, "second click within 5 s returns it")
end

function T.test_secret_money_never_deleted()
    local SECRET = {}
    local ns, st = setup({ letters = letters() })
    _G.issecretvalue = function(v) return v == SECRET end
    _G.InboxItemCanDelete = function() return true end
    st.letters[2].money = SECRET
    st.open()
    ns.MailView.Delete(2); ns.MailView.Delete(2)
    eq(#st.letters, 3, "hidden gold counts as gold: never deleted")
end

function T.test_ledger_line_this_visit()
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.Ledger.VisitMoney("auction", 12345)
    local s = ns.MailView.LedgerLine()
    assert(s:find("This visit", 1, true) and s:find("1g", 1, true), s)
end

function T.test_docks_move_inside_and_back()
    local ns, st = setup({ letters = letters() })
    local f = _G.CreateFrame("Frame", nil, _G.MailFrame)
    ns.MailView.Dock("test", f, function(fr, host) fr:SetPoint("BOTTOMLEFT", host, "BOTTOMLEFT", 0, 0) end)
    st.open()
    eq(f:GetParent(), ns.MailView.docks.test.host, "inside our window")
    _G.CloseMail()
    eq(f:GetParent(), _G.MailFrame, "back on Blizzard's frame")
end

function T.test_john_tools()
    local ns, st = setup({ letters = letters() })
    local Tl = ns.Tools
    eq(Tl.Call("mail.status").r.open, false)
    st.open()
    local r = Tl.Call("mail.status").r
    eq(r.open, true); eq(r.letters, 3); eq(r.cod, 1); eq(r.gold, 12345)
    eq(r.sender, nil, "no names to John")
    eq(Tl.Call("mail.show_tab", { tab = "send" }).ok, true); eq(st.tab, 2)
    Mock.combat = true
    eq(Tl.Call("mail.show_tab", { tab = "inbox" }).ok, false, "actions not in combat")
    Mock.combat = false
    eq(Tl.Call("mail.switch_window").ok, true); eq(_G.MailFrame:GetAlpha(), 1)
end

function T.test_under_a_day_shows_hours()
    local ls = letters(); ls[1].days = 0.25; ls[2].days = 0.01
    local ns, st = setup({ letters = ls })
    st.open()
    local d1, d2 = ns.MailView.rows[1].days:GetText(), ns.MailView.rows[2].days:GetText()
    assert(d1:find("6 h left", 1, true) and d1:find("ff5555", 1, true), d1)
    assert(d2:find("1 h left", 1, true), "never 0 h: " .. d2)
end

function T.test_empty_inbox_says_so()
    local ns, st = setup({ letters = {} })
    st.open()
    eq(ns.MailView.detail.from:GetText(), "No mail here.", "empty letter pane")
    st.waiting = 3
    ns.MailView.Paint()
    eq(ns.MailView.detail.from:GetText(), "3 letters are on the server: they arrive in under a minute", "waiting on the server")
end

function T.test_collect_button_counts_and_disables()
    local ns, st = setup({ letters = letters() })
    st.open()
    local b = ns.Mailbox.bar.collect
    eq(b:GetText(), "Collect (1)", "one AH letter to collect")
    eq(b:IsEnabled(), true)
    clean()
    ns, st = setup({ letters = { letters()[1], letters()[3] } }) -- a player letter (kept) and a COD letter: nothing to collect
    st.open()
    b = ns.Mailbox.bar.collect
    eq(b:GetText(), "Collect (0)"); eq(b:IsEnabled(), false, "nothing to collect")
    st.waiting = 4; ns.Mailbox.Paint()
    eq(b:IsEnabled(), true, "letters over the cap: Collect fetches them")
end

function T.test_one_repaint_reads_each_letter_twice_at_most()
    local ns, st = setup({ letters = letters() })
    st.open()
    ns.MailView.Select(2)
    local n, gh = 0, _G.GetInboxHeaderInfo
    _G.GetInboxHeaderInfo = function(...) n = n + 1; return gh(...) end
    ns.Mailbox.Paint() -- the Collect bar, then the window
    eq(n, 2 * 3, "one read per module per letter")
end

for k, f in pairs(T) do T[k] = function() local ok, e = pcall(f); clean(); if not ok then error(e, 0) end end end
return T
