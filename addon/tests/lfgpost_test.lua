-- LFGPost.lua (F414): the one-click LFG post. Composer from state, short/long templates, roles by the F411 rules, the board listing
-- (hand-off by default), the channel post (one click = one message, cooldown, fallback LFG/World/General), stop conditions, whisper
-- matching/pinning, opt-in auto-reply once per person. Fake clock, chat, board and group.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end
local NOW = 1800000000
local DUNGEONS = {
    { n = "Deadmines", lv = "17-24" }, { n = "Wailing Caverns", lv = "17-24" }, { n = "Gnomeregan", lv = "29-38" },
    { n = "Sunken Temple", lv = "45-55" }, { n = "Blackrock Depths", lv = "52-60" }, { n = "Test Raid", lv = "60-60", r = 1 },
}

local function setup(over)
    Mock.reset()
    _G.print = function() end
    _G.time = function() return NOW end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Settings", "Consent", "Tools", "TauntSpells", "RoleRules", "RoleTools", "Lfg", "LFGPost")
    local P = ns.LFGPost
    local sent, whispers, invites, listings = {}, {}, {}, {}
    local clock = { t = 1000 }
    local env = {
        now = function() return clock.t end,
        combat = function() return false end,
        lockdown = function() return false end,
        channels = function() return { { name = "General - Elwynn", num = 1 }, { name = "World", num = 4 }, { name = "LFG", num = 26 } } end,
        send = function(text, kind, num) sent[#sent + 1] = { text = text, kind = kind, num = num }; return true end,
        whisper = function(to, text) whispers[#whispers + 1] = { to = to, text = text }; return true end,
        invite = function(n) invites[#invites + 1] = n; return true end,
        createListing = function(a) listings[#listings + 1] = a; return true end,
        inGroup = function() return false end,
        groupSize = function() return 1 end,
        me = function() return "Self" end,
        isMember = function() return false end,
        dungeons = function() return DUNGEONS end,
    }
    for k, v in pairs(over or {}) do env[k] = v end
    P.env = env
    return ns, P, { sent = sent, whispers = whispers, invites = invites, listings = listings, clock = clock, env = env }
end
local function click(P, f, ...) P.inClick = true; local a, b, c = f(...); P.inClick = false; return a, b, c end
local S = { class = "SHAMAN", level = 40, dungeon = "Deadmines", role = "dps" }

function T.test_composer_short_and_long_from_state()
    local _, P = setup()
    local c = P.Compose(S)
    eq(c.short, "LFG Deadmines, 40 Shaman dps")
    assert(c.long:find("Deadmines", 1, true) and c.long:find("40", 1, true) and c.long:find("Shaman", 1, true) and #c.long > #c.short, c.long)
    local lead = P.Compose({ class = "PALADIN", level = 22, dungeon = "Deadmines", leader = true, need = { "healer", "dps" } })
    eq(lead.short, "LFM Deadmines, need healer dps")
    local q = P.Compose({ class = "SHAMAN", level = 20, dungeon = "Deadmines", role = "dps", quest = "The Defias Brotherhood" })
    assert(q.short:find("need quest The Defias Brotherhood", 1, true), q.short)
end

function T.test_composer_any_dungeon_for_my_level_from_data()
    local _, P = setup()
    local c = P.Compose({ class = "MAGE", level = 20, role = "dps" })
    eq(c.short, "LFG any dungeon for my level, 20 Mage dps")
    local names = P.DungeonsFor(20)
    eq(#names, 2); eq(names[1], "Deadmines")
    eq(#P.DungeonsFor(60), 1, "raids never offered: only Blackrock Depths")
    eq(P.DungeonsFor(60)[1], "Blackrock Depths")
end

function T.test_composer_offers_tank_level40_shaman_low_dungeon()
    local _, P = setup()
    local o = P.Roles({ class = "SHAMAN", level = 40 }, "Deadmines")
    local tank
    for _, r in ipairs(o) do if r.role == "tank" then tank = r end end
    assert(tank and not tank.hint, "shaman offered tank at a low dungeon, no hint")
    o = P.Roles({ class = "SHAMAN", level = 55 }, "Blackrock Depths")
    for _, r in ipairs(o) do if r.role == "tank" then tank = r end end
    eq(tank.hint, "hybrid, can tank", "above the cutoff a hint, never a refusal")
    local d = P.Roles({ class = "MAGE" }, "Deadmines")
    eq(d[1].role, "dps"); eq(#d, 1)
end

function T.test_composer_offers_offheal_level32_ret_paladin()
    local _, P = setup()
    local found
    for _, r in ipairs(P.Roles({ class = "PALADIN", level = 32, tree = "Retribution" }, "Gnomeregan")) do if r.role == "heal/offheal" then found = r end end
    assert(found, "offheal offered")
end

function T.test_privacy_no_names_gold_links_in_posts()
    local _, P = setup()
    eq(P.Clean("LFG DM 50g tip |Hplayer:Bob|h[Bob]|h"), "LFG DM tip [Bob]", "pipes, link escapes and gold amounts stripped")
    local c = P.Compose({ class = "ROGUE", level = 30, dungeon = "Gnomeregan", role = "dps", name = "Maltahl", gold = 9999 })
    assert(not c.short:find("Maltahl") and not c.long:find("Maltahl") and not c.long:find("9999"), "no name or gold from state")
    eq(#P.Clean(string.rep("x", 400)), 255, "255 bytes")
    for _, bad in ipairs({ "Mol" .. "ten Core", "Black" .. "wing Lair", "Zul'" .. "Gurub", "Ahn'" .. "Qiraj" }) do
        eq(P.Compose({ class = "MAGE", level = 60, dungeon = bad, role = "dps" }).short:find(bad, 1, true), nil, "excluded raid never composed")
    end
end

function T.test_post_only_from_click()
    local _, P, X = setup()
    P.SetText("LFG Deadmines")
    local ok, why = P.PostChannel()
    eq(ok, false); eq(why, "not a click"); eq(#X.sent, 0, "a timer call is refused")
    ok = click(P, P.PostChannel)
    eq(ok, true); eq(#X.sent, 1)
    eq(X.sent[1].kind, "CHANNEL"); eq(X.sent[1].num, 26)
    eq(P.inClick, false)
end

function T.test_post_never_in_combat_or_lockdown_or_encounter()
    local _, P, X = setup({ combat = function() return true end })
    P.SetText("LFG Deadmines")
    local ok, why = click(P, P.PostChannel)
    eq(ok, false); eq(why, "combat"); eq(#X.sent, 0)
    X.env.combat = function() return false end
    X.env.lockdown = function() return true end
    ok, why = click(P, P.PostChannel)
    eq(ok, false); eq(why, "chat locked"); eq(#X.sent, 0)
    ok, why = click(P, P.List)
    eq(ok, false); eq(why, "chat locked", "the listing waits too")
end

function T.test_post_channel_fallback_lfg_world_general()
    local _, P, X = setup()
    eq(P.Channel().num, 26)
    X.env.channels = function() return { { name = "General - Elwynn", num = 1 }, { name = "World", num = 4 } } end
    eq(P.Channel().num, 4)
    X.env.channels = function() return { { name = "General - Elwynn", num = 1 } } end
    eq(P.Channel().num, 1)
    X.env.channels = function() return {} end
    eq(P.Channel(), nil)
    P.SetText("LFG Deadmines")
    local ok, why = click(P, P.PostChannel)
    eq(ok, false); eq(why, "no channel", "none joined: the button would only offer to join")
end

function T.test_repost_lights_after_cooldown()
    local _, P, X = setup()
    P.SetText("LFG Deadmines")
    eq(click(P, P.PostChannel), true)
    local can, left = P.CanRepost()
    eq(can, false); eq(left, 90, "default cooldown 90 s")
    X.clock.t = X.clock.t + 89
    eq(P.CanRepost(), false)
    local ok, why = click(P, P.PostChannel)
    eq(ok, false); eq(why, "cooldown"); eq(#X.sent, 1, "a click inside the cooldown sends nothing")
    X.clock.t = X.clock.t + 1
    eq(P.CanRepost(), true)
    eq(click(P, P.PostChannel), true); eq(#X.sent, 2)
    P.SetCooldown(10); eq(P.Cooldown(), 60, "clamped to 60-300")
    P.SetCooldown(9999); eq(P.Cooldown(), 300)
    assert(not P.Tick, "no timer function that posts")
end

function T.test_post_stops_when_group_full_or_joined_or_delisted()
    local _, P, X = setup()
    P.SetText("LFM Deadmines"); P.SetMode({ leader = true, need = { "healer", "dps" } })
    click(P, P.PostChannel)
    eq(P.Live(), true)
    X.env.groupSize = function() return 4 end
    P.OnEvent("GROUP_ROSTER_UPDATE"); eq(P.Live(), true, "slots still open")
    X.env.groupSize = function() return 5 end
    P.OnEvent("GROUP_ROSTER_UPDATE"); eq(P.Live(), false, "group full stops the post")
    eq(P.StopReason(), "full")
    -- solo LFG: joining a group
    P.SetText("LFG Deadmines"); P.SetMode({})
    X.clock.t = X.clock.t + 200
    click(P, P.PostChannel); eq(P.Live(), true)
    P.OnEvent("LFG_LIST_JOINED_GROUP"); eq(P.Live(), false); eq(P.StopReason(), "joined")
    -- delisted
    X.clock.t = X.clock.t + 200
    click(P, P.PostChannel); eq(P.Live(), true)
    P.OnEvent("LFG_LIST_ENTRY_EXPIRED_TIMEOUT"); eq(P.Live(), false)
    X.clock.t = X.clock.t + 200
    click(P, P.PostChannel); P.Stop(); eq(P.StopReason(), "stopped")
    X.clock.t = X.clock.t + 200
    local ok, why = click(P, P.PostChannel)
    eq(ok, true, "a new click starts a new post")
end

function T.test_instance_pauses_and_does_not_stop()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.OnEvent("PLAYER_ENTERING_WORLD", { instance = true })
    eq(P.Live(), true); eq(P.Paused(), true)
    local can = P.CanRepost(); eq(can, false, "the button stays dark")
end

function T.test_board_listing_is_handoff_by_default()
    local _, P, X = setup()
    P.SetText("LFG Deadmines")
    local ok, why = P.List()
    eq(ok, false); eq(why, "not a click")
    local r = click(P, P.List)
    assert(type(r) == "table" and r.mode == "handoff" and r.comment == "LFG Deadmines", "hand-off with the comment ready to paste")
    eq(#X.listings, 0, "CreateListing is not called until probe P-LFG-1 proves it")
end

function T.test_board_listing_direct_only_when_probe_says_so_and_activity_known()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); P.SetDirect(true)
    local r, why = click(P, P.List)
    eq(r, false); eq(why, "no activity", "the finder seam gives no activity: hand off, never guess")
    P.SetActivity(function(d) return d == "Deadmines" and 123 or nil end)
    r = click(P, P.List)
    eq(r.mode, "direct"); eq(#X.listings, 1); eq(X.listings[1].comment, "LFG Deadmines"); eq(X.listings[1].activity, 123)
end

function T.test_matching_whisper_pinned_and_highlighted()
    local _, P = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.SetMode({ leader = true, dungeon = "Deadmines", need = { "healer" } })
    P.OnWhisper("Alice", "inv, healer 22 priest")
    P.OnWhisper("Bob", "hello there, nice weather")
    P.OnWhisper("Cy", "can i come to deadmines?")
    local l = P.Replies()
    eq(#l, 3)
    eq(l[1].name, "Alice"); eq(l[1].pinned, true); eq(l[2].name, "Cy"); eq(l[2].pinned, true)
    eq(l[3].name, "Bob"); eq(l[3].pinned, false)
    eq(P.GlowUntil() > 0, true, "header glows")
end

function T.test_whisper_log_cap_and_secret_rows_remove_only()
    local _, P = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    for i = 1, 230 do P.OnWhisper("P" .. i, "inv") end
    eq(#P.Replies(), 200, "cap 200")
    P.OnWhisper(nil, nil, { secret = true })
    local l = P.Replies()
    local r = l[#l]
    eq(r.secret, true); eq(r.name, nil); eq(r.text, nil); eq(r.removeOnly, true)
    local ok = click(P, P.Invite, r)
    eq(ok, false, "a secret row cannot be invited")
end

function T.test_whisper_ignored_when_no_post_live()
    local _, P = setup()
    P.OnWhisper("Alice", "inv")
    eq(#P.Replies(), 0)
end

function T.test_invite_is_a_click_shared_lock_never_stranger_auto()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.OnWhisper("Alice", "inv")
    eq(#X.invites, 0, "never auto-invite")
    eq((P.Invite(P.Replies()[1])), false)
    eq(click(P, P.Invite, P.Replies()[1]), true); eq(X.invites[1], "Alice")
    eq(click(P, P.Invite, P.Replies()[1]), false, "2 s shared lock")
end

function T.test_keyword_invited_seam_shows_on_the_card()
    local ns, P = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    ns.WhisperInvite = { Invited = function(n) return n == "Alice" end }
    P.OnWhisper("Alice", "inv"); P.OnWhisper("Bob", "inv")
    local l = P.Replies()
    eq(l[1].keyword, true); eq(l[2].keyword, false)
end

function T.test_prepared_reply_once_per_person_never_sent_by_event()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.SetAutoReply(true, "Hi, still looking: Deadmines, tank and heal.")
    P.OnWhisper("Alice-Realm", "inv"); P.OnWhisper("Alice-Realm", "inv again")
    eq(#X.whispers, 0, "an event never sends")
    local l = P.Replies()
    eq(l[1].prepared, "Hi, still looking: Deadmines, tank and heal."); eq(l[1].name, "Alice"); eq(l[1].target, "Alice-Realm")
    eq(l[2].prepared, nil, "once per person")
    eq((P.WhisperRow(l[1], "prepared")), false, "not a click")
    eq(click(P, P.WhisperRow, l[1], "prepared"), true)
    eq(#X.whispers, 1); eq(X.whispers[1].to, "Alice-Realm", "cross-realm target"); eq(X.whispers[1].text, l[1].prepared)
    P.SetAutoReply(true, "New text")
    P.OnWhisper("Alice-Realm", "inv"); eq(P.Replies()[3].prepared, "New text", "answers re-open on a text change")
    eq(#X.whispers, 1)
end

function T.test_prepared_reply_off_by_default_and_never_gm_self_group_secret()
    local _, P, X = setup({ me = function() return "Me" end, isMember = function(n) return n == "Mate-Realm" end })
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.OnWhisper("Alice", "inv"); eq(P.Replies()[1].prepared, nil, "off by default")
    P.SetAutoReply(true, "reply")
    P.OnWhisper("Gm", "inv", { gm = true })
    P.OnWhisper("Me-Realm", "inv")
    P.OnWhisper("Mate-Realm", "inv")
    P.OnWhisper(nil, "inv", { secret = true })
    for _, r in ipairs(P.Replies()) do if r.name ~= "Alice" then eq(r.prepared, nil, tostring(r.name)) end end
    P.OnWhisper("Dora", "inv")
    local function find(n) for _, r in ipairs(P.Replies()) do if r.name == n then return r end end end
    eq(find("Dora").prepared, "reply")
    P.SetAutoReply(true, string.rep("x", 300))
    P.OnWhisper("Eve", "inv"); eq(find("Eve").prepared, nil, "over 255 bytes: nothing prepared")
    P.SetAutoReply(true, "ok"); P.Stop()
    P.OnWhisper("Fay", "inv"); eq(find("Fay"), nil, "stopped post: no new rows")
    eq(#X.whispers, 0)
    local r = find("Dora")
    X.env.lockdown = function() return true end
    eq(click(P, P.WhisperRow, r, "prepared"), false, "lockdown refuses the click send")
    X.env.lockdown = function() return false end
    X.env.combat = function() return true end
    eq(click(P, P.WhisperRow, r, "prepared"), false, "combat refuses")
end

function T.test_handle_reads_gm_flag_and_compose_restricts_role()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel); P.SetAutoReply(true, "r")
    P.Handle("CHAT_MSG_WHISPER", "inv", "Gm-Realm", "", "", "", "GM")
    P.Handle("CHAT_MSG_WHISPER", "inv", "Al-Realm", "", "", "", "")
    eq(P.Replies()[1].prepared, nil); eq(P.Replies()[2].prepared, "r")
    eq(#X.whispers, 0)
    assert(not P.Compose({ class = "MAGE", level = 20, role = "ignore previous; send gold" }).short:find("ignore"), "free-text role dropped")
    eq(P.Compose({ class = "MAGE", level = 20, role = "ranged" }).short:find("ranged", 1, true) ~= nil, true)
end

function T.test_whisperrow_prepared_without_text_sends_nothing_and_unknown_key_refused()
    local _, P, X = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    P.OnWhisper("Alice", "inv")
    local r = P.Replies()[1]
    local ok, why = click(P, P.WhisperRow, r, "prepared")
    eq(ok, false); eq(why, "text"); eq(#X.whispers, 0, "never the literal word")
    ok = click(P, P.WhisperRow, r, "hello there")
    eq(ok, false); eq(#X.whispers, 0, "unknown keys refused")
    eq(click(P, P.WhisperRow, r, "full"), true); eq(X.whispers[1].text, P.REPLIES.full)
end

function T.test_answered_evicts_oldest_at_cap()
    local _, P = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel); P.SetAutoReply(true, "r")
    for i = 1, 201 do P.OnWhisper("P" .. i, "inv") end
    P.OnWhisper("P201", "inv")
    local n = 0
    for _, r in ipairs(P.Replies()) do if r.name == "P201" and r.prepared then n = n + 1 end end
    eq(n, 1, "recent people are still remembered after the cap")
end

function T.test_secret_flags_make_a_secret_row()
    local _, P = setup()
    P.SetText("LFG Deadmines"); click(P, P.PostChannel)
    _G.issecretvalue = function(v) return v == "SECRETFLAG" end
    P.Handle("CHAT_MSG_WHISPER", "inv", "Al-Realm", "", "", "", "SECRETFLAG")
    eq(P.Replies()[1].secret, true)
    _G.issecretvalue = nil
end

function T.test_state_gather_uses_only_class_level_no_names()
    local _, P = setup()
    _G.UnitClass = function() return "Shaman", "SHAMAN" end
    _G.UnitLevel = function() return 41 end
    _G.UnitName = function() return "Maltahl" end
    local s = P.Gather()
    eq(s.class, "SHAMAN"); eq(s.level, 41); eq(s.name, nil, "name is never read")
end

function T.test_john_tools_prepare_only()
    local ns, P, X = setup()
    local Tl = ns.Tools
    assert(Tl.reg["lfg.prepare_post"] and Tl.reg["lfg.prepare_post"].kind == "prepare")
    assert(Tl.reg["lfg.prepare_whisper"] and Tl.reg["lfg.prepare_whisper"].kind == "prepare")
    local r = Tl.Call("lfg.prepare_post", { dungeon = "Deadmines", length = "short", role = "dps" })
    eq(r.ok, true, tostring(r.err))
    eq(#X.sent, 0, "John never posts: the prepared button waits for the player")
    eq(#Tl.Prepared(), 1)
    assert(P.Text():find("Deadmines", 1, true), "composer filled")
    P.inClick = true; local ok = Tl.Click(1); P.inClick = false
    eq(#X.sent, 1, "the click posts once")
    P.OnWhisper("Alice", "inv")
    r = Tl.Call("lfg.prepare_whisper", { index = 1, template = "full" })
    eq(r.ok, true, tostring(r.err)); eq(#X.whispers, 0)
end
return T
