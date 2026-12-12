-- Games.lua (F338): dice duel, tic-tac-toe and trivia between two TorporSim users over the guild addon channel.
-- Two engines talk through a fake wire; refusal in combat/encounters/instances, the privacy label, the trivia bank
-- (no excluded raids), the Comm kind "J", the John tools and the TOC slot.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function setup()
    Mock.reset()
    _G.print = function() end
    _G.TorporSimDB = {}
    local ns = Mock.load("Json", "Settings", "Consent", "Codec", "Comm", "Tools", "Games")
    return ns, ns.Games
end

-- two engines, A = "Aki", B = "Bo"; messages are delivered by pump()
local function pair(over)
    local ns, G = setup()
    local W = { qa = {}, qb = {}, unsafe = false, t = 1000 }
    local function mk(me, other, q)
        local e
        e = G.New({ me = function() return me end, safe = function() if W.unsafe then return false, W.unsafe end return true end,
            send = function(p) q[#q + 1] = { from = me, p = p }; return true end, now = function() return W.t end,
            rand = function(n) return (W.rolls and table.remove(W.rolls, 1)) or 1 end,
            inGuild = function() return true end, bank = over and over.bank })
        return e
    end
    local a, b = mk("Aki", "Bo", W.qa), mk("Bo", "Aki", W.qb)
    function W.pump()
        local moved = true
        local n = 0
        while moved and n < 100 do
            moved = false; n = n + 1
            while #W.qa > 0 do local m = table.remove(W.qa, 1); b:OnMessage("Aki-Realm", m.p); moved = true end
            while #W.qb > 0 do local m = table.remove(W.qb, 1); a:OnMessage("Bo-Realm", m.p); moved = true end
        end
    end
    return W, a, b, G, ns
end

function T.test_ttt_winner_lines_and_draw()
    local _, G = setup()
    assert(G.Winner({ "X", "X", "X", "", "", "", "", "", "" }) == "X")
    assert(G.Winner({ "O", "", "", "", "O", "", "", "", "O" }) == "O")
    assert(G.Winner({ "X", "O", "X", "X", "O", "O", "O", "X", "X" }) == "draw")
    assert(G.Winner({ "X", "O", "", "", "", "", "", "", "" }) == nil)
end

function T.test_dice_duel_higher_roll_wins_and_tie_rerolls()
    local W, a, b = pair()
    W.rolls = { 55, 55, 70, 40 } -- the first round ties (both 55) and is played again
    assert(a:Challenge("Bo", "dice"))
    W.pump()
    assert(b:View().phase == "invited-in" and b:View().game == "dice")
    assert(b:Accept()); W.pump()
    local va, vb = a:View(), b:View()
    assert(va.phase == "done" and vb.phase == "done", va.phase .. " " .. vb.phase)
    assert((va.result == "win" and vb.result == "lose") or (va.result == "lose" and vb.result == "win"), tostring(va.result) .. tostring(vb.result))
    assert(#va.rolls == 2 and #vb.rolls == 2 and va.rolls[1].mine == 55 and va.rolls[1].theirs == 55, "the tie was played again")
    assert(va.rolls[2].mine == vb.rolls[2].theirs and va.rolls[2].theirs == vb.rolls[2].mine)
    assert((va.rolls[2].mine > va.rolls[2].theirs) == (va.result == "win"))
end

function T.test_ttt_full_game_both_sides_agree()
    local W, a, b = pair()
    assert(a:Challenge("Bo", "ttt")); W.pump(); assert(b:Accept()); W.pump()
    assert(a:View().canMove and not b:View().canMove, "the challenger (X) starts")
    assert(not b:Move(1) , "out of turn is refused")
    for _, step in ipairs({ { a, 1 }, { b, 4 }, { a, 2 }, { b, 5 }, { a, 3 } }) do
        assert(step[1]:Move(step[2])); W.pump()
    end
    assert(a:View().result == "win" and b:View().result == "lose")
    assert(a:View().board[3] == "X" and b:View().board[3] == "X")
end

function T.test_ttt_refuses_taken_cell_and_forged_move()
    local W, a, b = pair()
    a:Challenge("Bo", "ttt"); W.pump(); b:Accept(); W.pump()
    assert(a:Move(5)); W.pump()
    assert(not b:Move(5), "taken cell")
    assert(not b:Move(0) and not b:Move(10) and not b:Move(1.5))
    b:OnMessage("Aki-Realm", "X;" .. (b:View().id or "?") .. ";Bo;7") -- A moves again out of turn: ignored
    assert(b:View().board[7] == "")
end

function T.test_trivia_scores_and_winner()
    local bank = function(rand, n)
        local out = {}
        for i = 1, n do out[i] = { text = "Q" .. i, opts = { "a", "b", "c", "d" }, ans = 2 } end
        return out
    end
    local W, a, b = pair({ bank = bank })
    assert(a:Challenge("Bo", "trivia")); W.pump(); assert(b:Accept()); W.pump()
    for i = 1, 3 do
        local va = a:View()
        assert(va.q and va.q.text == "Q" .. i and #va.q.opts == 4 and va.q.ans == nil, "question " .. i)
        assert(b:View().q and b:View().q.ans == nil, "the guest never sees the answer")
        assert(a:Answer(2)); assert(b:Answer(i == 3 and 1 or 2)); W.pump()
    end
    local va, vb = a:View(), b:View()
    assert(va.phase == "done" and vb.phase == "done")
    assert(va.scores.me == 3 and va.scores.opp == 2 and va.result == "win" and vb.result == "lose", va.scores.me .. "-" .. va.scores.opp)
    assert(vb.scores.me == 2 and vb.scores.opp == 3)
end

function T.test_actions_refused_in_combat_encounter_instance_and_when_off()
    local W, a, b = pair()
    for _, why in ipairs({ "combat", "encounter", "instance", "off" }) do
        W.unsafe = why
        local ok, e = a:Challenge("Bo", "dice")
        assert(ok == nil and e == why, why .. ": " .. tostring(e))
        assert(#W.qa == 0, "nothing queued while " .. why)
    end
    W.unsafe = false
    assert(a:Challenge("Bo", "ttt")); W.pump(); b:Accept(); W.pump()
    W.unsafe = "combat"
    assert(a:Move(1) == nil, "a move is refused in combat")
    assert(a:View().board[1] == "")
end

function T.test_reactive_sends_wait_for_safe_and_clock_pauses()
    local W, a, b = pair()
    a:Challenge("Bo", "ttt"); W.pump()
    W.unsafe = "combat"
    assert(b:Accept() == nil, "accept refused in combat")
    W.unsafe = false
    assert(b:Accept()); W.unsafe = "encounter"
    W.pump() -- A gets the accept, but A's reply (none for ttt) / B's outbox hold
    W.t = W.t + 600
    a:Tick(); b:Tick()
    assert(a:View().phase == "playing", "time spent in combat does not time the game out")
end

function T.test_timeouts_end_stale_invites_and_games()
    local W, a, b = pair()
    a:Challenge("Bo", "dice"); W.pump()
    W.t = W.t + 61; a:Tick(); b:Tick()
    assert(a:View().phase == "idle" and b:View().phase == "idle")
    a:Challenge("Bo", "ttt"); W.pump(); b:Accept(); W.pump()
    W.t = W.t + 200; a:Tick()
    assert(a:View().phase == "idle")
end

function T.test_invite_rules_busy_not_addressed_decline_quit()
    local W, a, b = pair()
    a:Challenge("Bo", "ttt"); W.pump()
    assert(not a:Challenge("Bo", "dice"), "one game at a time")
    b:Decline(); W.pump()
    assert(a:View().phase == "idle" and b:View().phase == "idle")
    -- a challenge to somebody else is not ours
    b:OnMessage("Aki-Realm", "C;abc123;Cy;dice")
    assert(b:View().phase == "idle")
    -- a challenge while we play is answered busy; the running game stays
    a:Challenge("Bo", "ttt"); W.pump(); b:Accept(); W.pump()
    b:OnMessage("Cy-Realm", "C;zzz999;Bo;dice")
    assert(b:View().game == "ttt" and b:View().phase == "playing")
    b:Quit(); W.pump()
    assert(a:View().phase == "idle" and b:View().phase == "idle")
    assert(a:Challenge("Aki", "dice") == nil, "not against yourself")
end

function T.test_garbage_and_wrong_game_id_are_ignored()
    local W, a, b = pair()
    a:Challenge("Bo", "ttt"); W.pump(); b:Accept(); W.pump()
    for _, p in ipairs({ "", "X", "X;nope;Bo;1", ";;;", "R;" .. a:View().id .. ";Bo;999", "Q;" .. a:View().id .. ";Bo;1;t;a;b;c;d", string.rep("x;", 300) }) do
        assert(pcall(b.OnMessage, b, "Aki-Realm", p))
    end
    assert(b:View().phase == "playing" and b:View().board[1] == "")
    b:OnMessage("Cy-Realm", "X;" .. a:View().id .. ";Bo;1") -- a third person cannot move in our game
    assert(b:View().board[1] == "")
end

function T.test_privacy_label_for_non_guild()
    local _, G = setup()
    assert(G.LabelFor("Bo-Realm", true) == "Bo")
    assert(G.LabelFor("Stranger-Realm", false) == "Non-guild player")
    assert(G.LabelFor("Stranger-Realm", false, "WARRIOR") == "Non-guild Warrior")
end

function T.test_question_bank_clean_and_well_formed()
    local _, G = setup()
    local qs = G.Bank(function(n) return 1 end, 30)
    assert(#qs == 30)
    local seen = {}
    for _, q in ipairs(qs) do
        assert(#q.opts == 4 and q.ans >= 1 and q.ans <= 4)
        local d = {}
        for _, o in ipairs(q.opts) do assert(not d[o], "duplicate option in " .. q.text); d[o] = true; assert(#o <= 24, o) end
        local all = (q.text .. " " .. table.concat(q.opts, " ")):lower()
        for _, bad in ipairs({ "molten core", "blackwing", "zul'gurub", "ahn'qiraj", "ahn qiraj" }) do assert(not all:find(bad, 1, true), bad) end
        assert(not (q.text .. table.concat(q.opts)):find("[^\32-\126]"), "ascii only: " .. q.text)
    end
    for _, r in ipairs(G.EXCLUDED) do assert(G.Excluded(r) and G.Excluded("The " .. r .. " raid")) end
end

function T.test_quest_questions_use_quest_data_and_skip_excluded_raids()
    local ns, G = setup()
    ns.QuestGraph = { Graph = function() return { q = { [1] = { n = "Wolf Pelts", l = 5 }, [2] = { n = "Lord of Molten Core", l = 60 },
        [3] = { n = "Boar Hunt", l = 7 }, [4] = { n = "Scouting", l = 9 }, [5] = { n = "The Temple of Ahn'Qiraj", l = 60 }, [6] = { n = "Deep Roots", l = 11 } } } end }
    local found = 0
    for i = 1, 40 do
        local q = G.Bank(function(n) return (i % n) + 1 end, 1)[1]
        local t = q.text:lower()
        assert(not t:find("molten") and not t:find("ahn"), q.text)
        if t:find("level is the quest") then found = found + 1 end
    end
    assert(found > 0, "quest questions appear when quest data is there")
end

function T.test_comm_kind_j_roundtrip_and_consent()
    local F = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/comm_fixture.lua")
    local ns = F.setup()
    assert(loadfile(Mock.addon_dir .. "/Games.lua"))("TorporSim", ns)
    local G = ns.Games
    local ok, why = G.eng:Challenge("Alice", "dice")
    assert(ok == nil, "no consent: nothing leaves (" .. tostring(why) .. ")")
    ns.Consent.Set("net", true)
    local ok2, why2 = G.eng:Challenge("Alice", "dice")
    assert(ok2, tostring(why2))
    ns.Comm.Pump() -- the frame carries maxAge 30: it must go out within the clock the Comm uses
    assert(#F.sent == 1 and F.sent[1]:find("|J|", 1, true), tostring(F.sent[1]))
    assert(ns.Codec.Parse(F.sent[1]), "the Codec accepts kind J")
    assert(G.eng:Challenge("Stranger", "dice") == nil, "an unknown name is not in the guild")
    -- the other side: a frame from a guildmate reaches the engine through Comm, addressed to Me
    G.eng.g = nil
    ns.Comm.OnAddonMsg(ns.Comm.PREFIX, "1|J|abcd|1|1|C;zz1;Me;ttt", "GUILD", "Bob-Realm")
    assert(G.eng:View().phase == "invited-in" and G.eng:View().opp == "Bob", G.eng:View().phase)
end

function T.test_john_tools_registered_and_safe()
    local ns, G = setup()
    for _, n in ipairs({ "games.status", "games.open", "games.stop", "games.challenge", "games.accept_invite" }) do
        assert(ns.Tools.reg[n], n)
    end
    assert(ns.Tools.reg["games.status"].kind == "read" and ns.Tools.reg["games.open"].kind == "action")
    assert(ns.Tools.reg["games.challenge"].kind == "prepare" and ns.Tools.reg["games.accept_invite"].kind == "prepare", "reaching another player is the player's click")
    local r = ns.Tools.Call("games.status", {})
    assert(r.ok and r.r.phase == "idle", tostring(r.err))
    local c = ns.Tools.Call("games.challenge", { name = "Bo", game = "dice" })
    assert(c.ok and #ns.Tools.Prepared() == 1, "a button, nothing sent yet")
    assert(not ns.Tools.Call("games.challenge", { name = "Bo", game = "chess" }).ok, "game is an enum")
end

function T.test_setting_default_on_and_toc_slot()
    local ns = setup()
    assert(ns.Settings.Get("games") == true)
    local f = io.open(Mock.addon_dir .. "/TorporSim.toc"):read("*a")
    local a, b, c = f:find("\nTools.lua", 1, true), f:find("\nGames.lua", 1, true), f:find("\nGuildChat.lua", 1, true)
    assert(a and b and c and a < b and b < c, "Games loads after Tools and Comm, before GuildChat")
end

-- self-review round 1 (Important): a guildmate flooding challenges must not make us flood the channel with "busy" replies
function T.test_busy_replies_are_rate_limited_and_the_outbox_is_capped()
    local W, a, b = pair()
    a:Challenge("Bo", "ttt"); W.pump(); b:Accept(); W.pump()
    for i = 1, 40 do b:OnMessage("Cy-Realm", "C;f" .. i .. ";Bo;dice") end
    local busy = 0
    for _, m in ipairs(W.qb) do if m.p:find("^D;") then busy = busy + 1 end end
    assert(busy <= 1, "one busy reply per sender per window, got " .. busy)
    W.unsafe = "combat" -- nothing can go out: replies pile up in the outbox, which stays small
    for i = 1, 40 do b:OnMessage("Cy" .. i .. "-Realm", "C;g" .. i .. ";Bo;dice") end
    assert(#b.out <= 12, "outbox capped: " .. #b.out)
end

-- self-review round 1 (Important): the typed name goes into the payload; separators and control characters never do
function T.test_challenge_refuses_names_that_could_break_the_payload()
    local W, a = pair()
    for _, n in ipairs({ "Bo;dice", "Bo|x", "Bo\n", "" }) do
        local ok, why = a:Challenge(n, "dice")
        assert(ok == nil and (why == "bad name" or why == "self"), n .. ": " .. tostring(why))
    end
    assert(#W.qa == 0)
end

return T
