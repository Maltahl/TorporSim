-- Journal deltas (Journal.lua; spec naowh-journal-deltas.md E + F): quest help (F230: closed-by, not offered on Forever yet, hidden by
-- you, the reached-step chain counter, reputation and profession requirements) and the favourites that drop in a dungeon (F232).
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local function fake()
    return { meta = { build = "x", ver = 1 }, inst = {
        { n = "Dire Maul: East", lv = "55-60", b = {
            { n = "Pusillin", l = { { id = 11, n = "Fang" } } }, { n = "Alzzin", l = { { id = 12, n = "Ring" }, { id = 11, n = "Fang" } } } },
          q = { { id = 100, n = "First", npc = "A" }, { id = 101, n = "Second", npc = "B" }, { id = 102, n = "Third", npc = "C" }, { id = 103, n = "Fourth", npc = "D" } } },
        { n = "Dire Maul: West", lv = "55-60", b = { { n = "Immol'thar", l = { { id = 13, n = "Cloak" } } } }, q = {} },
        { n = "The Deadmines", lv = "17-26", b = { { n = "VanCleef", l = { { id = 14, n = "Blade" } } } }, q = {} },
      },
      qg = { q = { [100] = { n = "First", sk = { 164, 150 } }, [101] = { n = "Second", mn = { 69, 3000 } }, [102] = { n = "Third", x = { 200 } }, [200] = { n = "Rival" } },
        fac = { [69] = "Darnassus" } } }
end

local function setup(over)
    over = over or {}
    Mock.reset()
    _G.TorporSimGuildData = nil
    _G.C_AddOns = { DoesAddOnExist = function() return true end, LoadAddOn = function() _G.TorporSimGuildData = fake(); return true end }
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    local done, inlog = over.done or {}, over.inlog or {}
    _G.C_QuestLog = { IsQuestFlaggedCompleted = function(q) return done[q] end, GetLogIndexForQuestID = function(q) return inlog[q] end }
    local ns = Mock.load("Json", "Settings", "GuildData", "QuestGraph", "Journal")
    ns.Rep.All = function() return over.reps or {} end
    ns.Compat.Professions = function() return over.profs or {} end
    local d = ns.GD.Data()
    return ns, ns.Journal, d.inst[1], d
end
local function ids(list) local t = {}; for _, q in ipairs(list) do t[#t + 1] = q.id end; return table.concat(t, ",") end

function T.test_quest_closed_by_done_or_in_log_greyed_uncounted()
    local ns, J, inst = setup()
    assert(J.QuestHelp(inst.q[3]).risk == "Can be lost: doing Rival closes it", "warned while it can still be lost")
    ns, J, inst = setup({ done = { [200] = true } })
    local h = J.QuestHelp(inst.q[3])
    assert(h.closed and h.closedBy == "Rival" and not h.risk, tostring(h.closedBy))
    assert(ids(J.Quests(inst)) == "100,101,103,102", ids(J.Quests(inst)))
    local d, n = J.QuestCount(inst)
    assert(n == 3, n)
    ns, J, inst = setup({ inlog = { [200] = 1 } })
    assert(J.QuestHelp(inst.q[3]).closed, "a closing quest in your log closes it too")
    ns, J, inst = setup({ done = { [200] = true }, inlog = { [102] = 1 } })
    assert(not J.QuestHelp(inst.q[3]).closed, "a quest in your log is never closed")
end

function T.test_not_offered_on_forever_is_last_and_uncounted()
    local ns, J, inst = setup()
    J.NOT_OFFERED[103] = true
    assert(J.QuestHelp(inst.q[4]).notOffered)
    assert(ids(J.Quests(inst)) == "100,101,102,103")
    assert(select(2, J.QuestCount(inst)) == 3)
    J.NOT_OFFERED[103] = nil
end

function T.test_hidden_quest_out_unless_in_log_or_show_hidden()
    local ns, J, inst = setup()
    assert(J.ToggleHidden(101) == true)
    assert(ids(J.Quests(inst)) == "100,102,103")
    assert(select(2, J.QuestCount(inst)) == 3)
    assert(J.HiddenCount(inst) == 1)
    ns.GD.state.jf.showHidden = true
    local l = J.Quests(inst)
    assert(ids(l) == "100,102,103,101" and J.QuestHelp(l[4]).hidden, ids(l))
    ns.GD.state.jf.showHidden = nil
    ns, J, inst = setup({ inlog = { [101] = 1 } })
    J.ToggleHidden(101)
    assert(ids(J.Quests(inst)) == "100,101,102,103", "in your log: shown")
end

function T.test_chain_counter_reads_reached_step()
    local ns, J = setup()
    local c = { steps = { { n = "A", status = "todo" }, { n = "B", status = "done" }, { n = "C", status = "todo" }, { n = "D", status = "todo" } } }
    local reached, on = J.ChainReached(c)
    assert(reached == 2 and on == "C", reached .. " " .. tostring(on))
    c.steps[3].status = "log"
    reached, on = J.ChainReached(c)
    assert(reached == 3 and on == "C")
    assert(J.ChainReached({ steps = { { n = "A", status = "todo" } } }) == 0)
    assert(J.ChainText(c) == "Chain 3/4 - on step: C", J.ChainText(c))
end

function T.test_rep_requirement_met_and_unmet()
    local ns, J, inst = setup({ reps = { { id = 69, name = "Darnassus", st = 4, val = 2000 } } })
    local r = J.QuestHelp(inst.q[2]).rep
    assert(r and not r.met and r.text == "Needs Friendly with Darnassus (you: Neutral)", r and r.text)
    ns, J, inst = setup({ reps = { { id = 69, name = "Darnassus", st = 5, val = 3500 } } })
    r = J.QuestHelp(inst.q[2]).rep
    assert(r.met and r.text == "Needs Friendly with Darnassus", r.text)
    ns, J, inst = setup()
    r = J.QuestHelp(inst.q[2]).rep
    assert(not r.met and r.text:find("you: not met", 1, true), r.text)
end

function T.test_skill_requirement()
    local ns, J, inst = setup({ profs = { { name = "Blacksmithing", rank = 120, max = 150, skillLine = 164 } } })
    local s = J.QuestHelp(inst.q[1]).skill
    assert(s and not s.met and s.text == "Needs Blacksmithing 150 (you have 120)", s and s.text)
    ns, J, inst = setup({ profs = { { name = "Blacksmithing", rank = 200, max = 225 } } }) -- classic skill lines: by name
    s = J.QuestHelp(inst.q[1]).skill
    assert(s.met and s.text == "Needs Blacksmithing 150", s.text)
    ns, J, inst = setup()
    assert(not J.QuestHelp(inst.q[1]).skill.met)
end

function T.test_favourites_dropping_here_all_wings_first_boss_not_owned()
    local ns, J = setup()
    J.ToggleFav(11); J.ToggleFav(13); J.ToggleFav(14); J.ToggleFav(12)
    ns.OwnedItems = function() return { [12] = true } end
    local l = J.FavDrops("Dire Maul")
    assert(#l == 2 and l[1].id == 11 and l[1].boss == "Pusillin" and l[2].id == 13 and l[2].boss == "Immol'thar", #l)
    assert(#J.FavDrops("The Deadmines") == 1 and #J.FavDrops("Stratholme") == 0)
end

return T
