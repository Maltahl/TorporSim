-- F202 + F184: action bar sets (ActionSets.lua) and macro/keybind sync (Macros.lua). Fake bars, spellbook, macros, binds, cursor.
-- Spec: torpor-specs/specs/naowh-action-bar-sets.md (9). No real client API is touched: every call is a fake below.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local W
local NAMES = { [100] = "Heal", [101] = "Heal", [102] = "Heal", [200] = "Polymorph", [201] = "Polymorph", [300] = "Smite", [301] = "Smite",
    [400] = "Shield", [500] = "Renew" }
local RANK = { [100] = 1, [101] = 2, [102] = 3, [300] = 1, [301] = 2 }
local function world(over)
    over = over or {}
    Mock.reset()
    W = { bars = {}, cursor = nil, macros = {}, binds = {}, known = over.known or { 100, 101, 200, 300 }, combat = false, timers = {}, saved = 0,
        guid = "Player-1-A", level = 60, xp = 100, dead = false, instance = "none", lastBindSet = 0, now = 1000 }
    _G.TorporSimDB, _G.TorporSimCharDB = {}, {}
    _G.InCombatLockdown = function() return W.combat end
    _G.UnitGUID = function() return W.guid end
    _G.UnitLevel = function() return W.level end
    _G.UnitXP = function() return W.xp end
    _G.UnitIsDeadOrGhost = function() return W.dead end
    _G.UnitClass = function() return "Priest", "PRIEST" end
    _G.GetServerTime = function() return W.now end
    _G.IsInInstance = function() return W.instance ~= "none", W.instance end
    _G.GetInstanceInfo = function() return "Somewhere", W.instance, 1, "", 5, 0, false, W.instance == "none" and 0 or 33 end
    _G.C_Timer = { After = function(s, f) W.timers[#W.timers + 1] = { s, f } end }
    _G.GetActionInfo = function(s) local b = W.bars[s]; if not b then return nil end; if b.kind == "macro" then return "macro", 0, "" end; return b.kind, b.id, b.kind end
    _G.C_ActionBar = { GetActionText = function(s) local b = W.bars[s]; return b and b.kind == "macro" and W.macros[b.idx] and W.macros[b.idx].name or nil end }
    _G.PickupAction = function(s) W.cursor = W.bars[s]; W.bars[s] = nil end
    _G.PlaceAction = function(s) if W.cursor then W.bars[s] = W.cursor; W.cursor = nil end end
    _G.ClearCursor = function() W.cursor = nil end
    _G.GetCursorInfo = function() return W.cursor and W.cursor.kind or nil end
    _G.PickupItem = function(id) W.cursor = { kind = "item", id = id } end
    _G.PickupMacro = function(i) W.cursor = { kind = "macro", idx = i } end
    _G.C_Spell = { PickupSpell = function(id) W.cursor = { kind = "spell", id = id } end, GetSpellName = function(id) return NAMES[id] end,
        GetSpellSubtext = function(id) return RANK[id] and ("Rank " .. RANK[id]) or "" end }
    _G.C_SpellBook = { GetNumSpellBookSkillLines = function() return 2 end,
        GetSpellBookSkillLineInfo = function(i) if i == 1 then return { name = "Priest", itemIndexOffset = 0, numSpellBookItems = #W.known } end; return { name = "Guild", isGuild = true, itemIndexOffset = 50, numSpellBookItems = 1 } end,
        GetSpellBookItemInfo = function(i) if W.known[i] then return { spellID = W.known[i], itemType = 1 } end; return { spellID = 999, itemType = 1 } end }
    _G.GetNumMacros = function() return #W.macros, 0 end
    _G.GetMacroInfo = function(i) local m = W.macros[i]; if m then return m.name, m.icon, m.body end end
    _G.GetMacroBody = function(i) return W.macros[i] and W.macros[i].body end
    _G.GetMacroIndexByName = function(n) for i, m in ipairs(W.macros) do if m.name == n then return i end end; return 0 end
    _G.CreateMacro = function(n, icon, body, perChar) if #W.macros >= (over.macroMax or 120) then error("full") end; W.macros[#W.macros + 1] = { name = n, icon = icon, body = body, char = perChar }; return #W.macros end
    _G.GetNumBindings = function() local n = 0; for _ in pairs(W.binds) do n = n + 1 end; return n end
    _G.GetBinding = function(i)
        local keys = {}
        for k, c in pairs(W.binds) do keys[#keys + 1] = k end
        table.sort(keys)
        local cmds, seen = {}, {}
        for _, k in ipairs(keys) do local c = W.binds[k]; if not seen[c] then seen[c] = { c, "X" }; cmds[#cmds + 1] = seen[c] end; seen[c][#seen[c] + 1] = k end
        local e = cmds[i]
        if e then return e[1], e[2], e[3], e[4] end
    end
    _G.GetBindingAction = function(k) return W.binds[k] or "" end
    _G.SetBinding = function(k, c) W.binds[k] = c end
    _G.SaveBindings = function() W.saved = W.saved + 1 end
    _G.GetCurrentBindingSet = function() return 1 end
    _G.CreateFrame = nil
    local ns = Mock.load("Json", "Import", "Macros", "ActionSets", "Tools")
    return ns.ActionSets, ns
end
local function runTimers() local t = W.timers; W.timers = {}; for _, e in ipairs(t) do e[2]() end end
local function spellAt(s) local b = W.bars[s]; return b and b.kind == "spell" and b.id or nil end
local function bar(t) W.bars = {}; for s, v in pairs(t) do W.bars[s] = type(v) == "number" and { kind = "spell", id = v } or v end end
local function backups() return _G.TorporSimCharDB.bars and _G.TorporSimCharDB.bars.backups or {} end

function T.test_capture_marks_best_rank()
    local A = world({ known = { 100, 101, 102, 200 } })
    bar({ [1] = 102, [2] = 101, [3] = { kind = "item", id = 5512 } })
    local c = A.Capture()
    eq(c.slots[1].best, true); eq(c.slots[1].name, "Heal")
    assert(not c.slots[2].best, "rank 2 is not the best known")
    eq(c.slots[3].kind, "item"); eq(c.slots[3].id, 5512)
    eq(#c.empties, 177, "the rest of 1..180 is kept empty")
end

function T.test_load_places_best_when_marked()
    local A = world({ known = { 100, 101, 102 } })
    bar({ [1] = 100 }); W.known = { 100 }
    A.Capture() -- (rank 1 is best on this character)
    local ok = A.Save("Raid"); assert(ok)
    W.known = { 100, 101, 102 } -- trained since
    bar({})
    assert(A.Load("raid"))
    eq(spellAt(1), 102, "marked best: the best rank known now")
end

function T.test_load_keeps_exact_rank_unmarked()
    local A = world({ known = { 100, 101, 102 } })
    bar({ [1] = 101 })
    assert(A.Save("Pvp"))
    bar({})
    assert(A.Load("PVP"))
    eq(spellAt(1), 101, "rank 2 was not best: exact rank")
end

function T.test_unranked_variant_never_swapped()
    local A = world({ known = { 200, 201 } })
    bar({ [1] = 201 })
    assert(A.Save("Poly"))
    bar({})
    assert(A.Load("poly"))
    eq(spellAt(1), 201, "an unranked spell stays itself")
    local bm = A.BestRanks()
    eq(bm.polymorph, nil, "no rank number: not in the best-rank map")
end

function T.test_unknown_rank_falls_back_then_pending()
    local A = world({ known = { 100, 102 } })
    bar({ [1] = 101, [2] = 400 })
    assert(A.Save("X")) -- rank 2 exact (not best), Shield unknown on this char below
    W.known = { 100 } -- rank 2 not known here, rank 1 is
    bar({})
    assert(A.Load("x"))
    eq(spellAt(1), 100, "ranked, rank 2 unknown: best rank known")
    eq(spellAt(2), nil, "Shield not known at all")
    local p = _G.TorporSimCharDB.bars.pending[2]
    assert(p and p.name == "Shield", "slot marked pending")
end

function T.test_pending_placed_on_learn_not_over_player_slot()
    local A = world({ known = { 100 } })
    bar({ [1] = 100, [2] = 400, [3] = 500 }); W.known = { 100, 400, 500 }
    assert(A.Save("P"))
    W.known = { 100 }; bar({}); assert(A.Load("p"))
    local pend = _G.TorporSimCharDB.bars.pending
    assert(pend[2] and pend[3])
    W.bars[3] = { kind = "item", id = 77 } -- the player filled slot 3 meanwhile
    W.known = { 100, 400, 500 }
    A.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 400); A.OnEvent("SPELLS_CHANGED")
    eq(spellAt(2), 400, "placed once learned")
    eq(W.bars[3].kind, "item", "the player's slot stays theirs")
    eq(next(_G.TorporSimCharDB.bars.pending), nil, "pending cleared")
end

function T.test_autopush_copy_removed()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }) -- slot 2 kept empty by the set
    assert(A.Save("E"))
    bar({}); assert(A.Load("e"))
    W.known = { 100, 300 }; W.bars[2] = { kind = "spell", id = 300 } -- the game pushed the new spell into slot 2
    A.OnEvent("LEARNED_SPELL_IN_SKILL_LINE", 300); A.OnEvent("SPELLS_CHANGED")
    eq(W.bars[2], nil, "auto-pushed copy removed from a slot the set keeps empty")
end

function T.test_macro_matched_by_body_not_duplicated()
    local A = world({ known = { 100 } })
    W.macros = { { name = "Mine", body = "/cast Heal" } }
    bar({ [1] = { kind = "macro", idx = 1 } })
    assert(A.Save("M"))
    W.macros = { { name = "Renamed", body = "/cast Heal" } } -- the alt has the same body under another name
    bar({}); assert(A.Load("m"))
    eq(#W.macros, 1, "no duplicate macro")
    eq(W.bars[1].kind, "macro"); eq(W.bars[1].idx, 1)
    W.macros = {}; bar({}); assert(A.Load("m"))
    eq(#W.macros, 1, "created once when missing"); eq(W.macros[1].char, true, "a character macro"); eq(W.macros[1].icon, 134400, "question-mark icon")
end

function T.test_smart_macro_name_only_never_created()
    local A = world({ known = { 100 } })
    W.macros = { { name = "TS Heal", body = "#showtooltip\n/use item:1" } }
    bar({ [1] = { kind = "macro", idx = 1 } })
    assert(A.Save("S"))
    W.macros = { { name = "TS Heal", body = "#showtooltip\n/use item:2" } } -- this alt's own body
    bar({}); assert(A.Load("s"))
    eq(W.bars[1].idx, 1, "matched by name only")
    W.macros = {}; bar({}); assert(A.Load("s"))
    eq(#W.macros, 0, "a TS macro is never created from a set")
    eq(W.bars[1], nil)
end

function T.test_backup_then_undo_exact()
    local A = world({ known = { 100, 101, 102 } })
    bar({ [5] = 102 }); W.binds = { F2 = "ACTIONBUTTON2" }
    assert(A.Save("New"))
    bar({ [1] = 101, [7] = 102 }); W.binds = { F1 = "ACTIONBUTTON1", F9 = "ACTIONBUTTON9" }
    assert(A.Load("New"))
    eq(spellAt(1), nil, "the set covers every slot: slot 1 kept empty"); eq(spellAt(5), 102, "rank 1 was best when saved: best now")
    eq(W.binds.F2, "ACTIONBUTTON2"); eq(W.binds.F1, "ACTIONBUTTON1", "a key the set does not mention stays bound")
    eq(#backups(), 1)
    assert(A.Undo())
    eq(spellAt(1), 101, "exact rank back"); eq(spellAt(7), 102); eq(spellAt(5), nil)
    eq(W.binds.F9, "ACTIONBUTTON9"); eq(W.binds.F2, nil, "a key absent from the backup is unbound")
    eq(#backups(), 2, "the restore itself was backed up")
    assert(W.saved >= 2, "binding set saved")
end

function T.test_backups_capped_10()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("C"))
    local ids = {}
    for i = 1, 13 do W.now = W.now; assert(A.Load("c")); ids[#ids + 1] = backups()[#backups()].id end
    eq(#backups(), 10, "last 10 only")
    local seen = {}
    for _, b in ipairs(backups()) do assert(not seen[b.id], "ids are unique even in the same second"); seen[b.id] = true end
end

function T.test_combat_refuses_and_queues()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Q")); bar({})
    W.combat = true
    local ok, why = A.Load("q"); eq(ok, nil); eq(why, "combat")
    eq(spellAt(1), nil, "a click in combat does nothing and is not queued"); eq(#backups(), 0)
    ok, why = A.Load("q", { auto = true }); eq(why, "combat")
    eq(spellAt(1), nil)
    W.combat = false; A.OnEvent("PLAYER_REGEN_ENABLED")
    eq(spellAt(1), 100, "the automatic load waits for the end of combat")
end

function T.test_new_char_once_by_guid()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Fresh")); bar({})
    assert(A.SetRule("newChar", "Fresh"))
    W.level, W.xp, W.guid = 1, 0, "Player-1-NEW"
    A.OnEvent("PLAYER_ENTERING_WORLD"); eq(spellAt(1), 100)
    bar({}); A.OnEvent("PLAYER_ENTERING_WORLD"); eq(spellAt(1), nil, "same GUID never again")
end

function T.test_existing_level1_with_xp_ignored()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Fresh")); bar({})
    A.SetRule("newChar", "Fresh")
    W.level, W.xp = 1, 50
    A.OnEvent("PLAYER_ENTERING_WORLD"); eq(spellAt(1), nil)
end

function T.test_instance_load_and_restore_on_leave()
    local A = world({ known = { 100, 300 } })
    bar({ [1] = 100 }); assert(A.Save("Dungeon"))
    A.SetRule("instance", "Dungeon", "dungeon")
    bar({ [2] = 300 })
    W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(spellAt(1), 100); eq(spellAt(2), nil)
    W.instance = "none"; A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(spellAt(2), 300, "the old bars are back"); eq(spellAt(1), nil)
    A.ClearRules()
    eq(_G.TorporSimCharDB.bars.auto, nil, "clearing the rules forgets the instance state")
end

function T.test_wipe_release_no_swap()
    local A = world({ known = { 100, 300 } })
    bar({ [1] = 100 }); assert(A.Save("Dungeon")); A.SetRule("instance", "Dungeon", "dungeon")
    bar({ [2] = 300 })
    W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    W.dead, W.instance = true, "none"; A.OnEvent("PLAYER_ENTERING_WORLD") -- release at the graveyard
    eq(spellAt(1), 100, "dead or ghost: bars do not swap")
end

function T.test_level_rule_uses_event_level()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Lv")); bar({})
    A.SetRule("level", "Lv", 20)
    W.level = 19 -- UnitLevel lags behind the event
    A.OnEvent("PLAYER_LEVEL_UP", 19); eq(spellAt(1), nil)
    A.OnEvent("PLAYER_LEVEL_UP", 20); eq(spellAt(1), 100)
end

function T.test_logout_copy_delay()
    local A = world({ known = { 100, 300 } })
    A.SetLogoutSave(true)
    bar({ [1] = 100 }); assert(A.Save("L"))
    bar({ [1] = 100, [2] = 300 }); A.OnEvent("ACTIONBAR_SLOT_CHANGED", 2)
    A.OnEvent("PLAYER_LOGOUT")
    eq(_G.TorporSimDB.layouts.PRIEST.l.slots[2], nil, "a change in the last 2 s is not in the copy (accepted)")
    A.OnEvent("ACTIONBAR_SLOT_CHANGED", 2); runTimers()
    W.bars = {} -- slots are unreadable at logout
    A.OnEvent("PLAYER_LOGOUT")
    eq(_G.TorporSimDB.layouts.PRIEST.l.slots[2].id, 300, "the copy taken 2 s after the last change is saved")
end

function T.test_alt_never_overwrites_loaded_set()
    local A = world({ known = { 100, 300 } })
    A.SetLogoutSave(true)
    bar({ [1] = 100 }); assert(A.Save("L")); bar({})
    assert(A.Load("l")) -- this character only loaded it
    bar({ [1] = 100, [2] = 300 }); A.OnEvent("ACTIONBAR_SLOT_CHANGED", 2); runTimers(); A.OnEvent("PLAYER_LOGOUT")
    eq(_G.TorporSimDB.layouts.PRIEST.l.slots[2], nil)
end

function T.test_check_lists_low_rank_and_macro_rank()
    local A = world({ known = { 100, 101, 102, 300 } })
    W.macros = { { name = "HealM", body = "#showtooltip\n/cast Heal(Rank 1)" }, { name = "Best", body = "/cast Heal" } }
    bar({ [1] = 100, [2] = 102, [3] = { kind = "macro", idx = 1 }, [4] = { kind = "macro", idx = 2 } })
    local r = A.Check()
    eq(#r.low, 1); eq(r.low[1].slot, 1); eq(r.low[1].best, 102)
    eq(#r.macroLow, 1, "a low rank named in a cast line; no rank means best"); eq(r.macroLow[1].macro, "HealM")
    local un = {}
    for _, u in ipairs(r.unused) do un[u.name] = true end
    assert(un.Smite and not un.Heal, "Smite is on no bar; Heal is on a bar or in a macro")
end

function T.test_keep_rank_hides_row()
    local A = world({ known = { 100, 102 } })
    bar({ [1] = 100 })
    eq(#A.Check().low, 1)
    A.Keep(100); eq(#A.Check().low, 0)
    A.Keep(100, false); eq(#A.Check().low, 1)
    A.Hide("Heal"); eq(#A.Check().low, 0)
    assert(A.Upgrade(1) == nil or true)
end

function T.test_upgrade_click_places_best()
    local A = world({ known = { 100, 102 } })
    bar({ [1] = 100 })
    assert(A.Upgrade(1)); eq(spellAt(1), 102)
    W.combat = true; bar({ [1] = 100 }); eq(select(2, A.Upgrade(1)), "combat")
end

function T.test_shared_code_rejects_bad_bind_command()
    local A, ns = world({ known = { 100 } })
    bar({ [1] = 100 }); W.binds = { F1 = "ACTIONBUTTON1" }
    assert(A.Save("Share"))
    local s = assert(A.Export("share"))
    assert(s:find("^TSIM%-SET1:"), s)
    _G.TorporSimDB.layouts = nil
    local ok, err = A.Import(s); assert(ok, err)
    assert(_G.TorporSimDB.layouts.PRIEST.share)
    local function mk(t) return ns.PackString("TSIM-SET1", ns.Json.encode(t)) end
    local base = function() return { v = 1, class = "PRIEST", name = "Bad", slots = { { 1, "spell", 100, "Heal", true } }, binds = { { "F1", "ACTIONBUTTON1" } } } end
    local b = base(); b.binds[1][2] = "RELOADUI"; ok, err = A.Import(mk(b)); eq(ok, nil, "non-whitelisted command")
    b = base(); b.slots[1][1] = 181; ok = A.Import(mk(b)); eq(ok, nil, "slot out of range")
    b = base(); b.slots[1][2] = "toy"; ok = A.Import(mk(b)); eq(ok, nil, "unknown kind")
    b = base(); b.macros = { { ("x"):rep(17), "body" } }; ok = A.Import(mk(b)); eq(ok, nil, "macro name over 16 bytes")
    b = base(); b.macros = { { "ok", ("x"):rep(256) } }; ok = A.Import(mk(b)); eq(ok, nil, "macro body over 255 bytes")
    b = base(); b.class = "NOPE"; ok = A.Import(mk(b)); eq(ok, nil, "class")
    b = base(); b.binds = { { "F1", "ACTIONBUTTON1" }, { "F2", "ACTIONBUTTON1" }, { "F3", "ACTIONBUTTON1" } }; ok = A.Import(mk(b)); eq(ok, nil, "more than 2 keys per action")
    b = base(); ok = A.Import(mk(b)); assert(ok, "a clean one passes")
end

function T.test_sets_bounded()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 })
    for i = 1, 20 do assert(A.Save("S" .. i)) end
    local ok, err = A.Save("S21"); eq(ok, nil); assert(err:find("20"), err)
    eq(A.Save("s1"), nil, "a taken name (any case) is refused"); assert(A.Save("s1", { overwrite = true }), "unless overwrite is explicit")
    eq(A.Save(("n"):rep(40)) ~= nil, false, "name over 32")
    local n = 0; for _ in pairs(_G.TorporSimDB.layouts.PRIEST) do n = n + 1 end; eq(n, 20)
end

function T.test_delete_and_list()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("B")); assert(A.Save("A"))
    local l = A.List(); eq(#l, 2); eq(l[1].name, "A", "sorted by name")
    assert(A.Delete("a")); eq(#A.List(), 1)
end

function T.test_preview_marks_and_counts()
    local A = world({ known = { 100, 101, 300 } })
    bar({ [1] = 100, [2] = 300 }); assert(A.Save("Pv"))
    bar({ [1] = 101, [3] = 300 })
    local p = A.Preview("pv")
    eq(p.marks[1], "unchanged", "a different rank of the same spell is unchanged")
    eq(p.marks[2], "added"); eq(p.marks[3], "cleared")
    eq(p.added, 1); eq(p.cleared, 1)
    eq(spellAt(3), 300, "a dry run touches nothing")
end

---------------------------------------------------------------- F184: macro and keybind sync across alts
function T.test_sync_copy_apply_add_beside()
    local A, ns = world({ known = { 100 } })
    local M = ns.Macros
    W.macros = { { name = "Pull", body = "/cast Heal" }, { name = "TS Heal", body = "x" } }
    W.binds = { F1 = "SPELL Heal", F2 = "ACTIONBUTTON1", F3 = "TOGGLEBACKPACK" }
    assert(M.SyncSave())
    local src = _G.TorporSimDB.macroSync["Player-1-A"]
    eq(#src.macros, 1, "our TS macros never travel"); assert(not src.binds.F3 and not src.binds[3], "only whitelisted binds travel")
    -- another alt
    W.guid = "Player-1-B"
    W.macros = { { name = "Mine", body = "/say hi" }, { name = "Pull2", body = "/cast Heal" } } -- same body as Pull
    W.binds = { F1 = "ACTIONBUTTON5" }
    local r = assert(M.SyncApply("Player-1-A"))
    eq(#W.macros, 2, "Pull exists by body: not duplicated; nothing is overwritten")
    eq(W.binds.F1, "ACTIONBUTTON5", "a taken key is never rebound")
    eq(W.binds.F2, "ACTIONBUTTON1", "a free key is added"); eq(W.binds.F3, nil)
    eq(r.bindsAdded, 1); eq(r.bindsSkipped, 1); eq(W.saved, 1, "binding set saved once")
    W.combat = true; eq(select(2, M.SyncApply("Player-1-A")), "combat")
end

function T.test_sync_bounded_and_full_macro_list()
    local A, ns = world({ known = { 100 }, macroMax = 1 })
    local M = ns.Macros
    W.macros = { { name = "One", body = "/a" } }
    assert(M.SyncSave())
    W.guid = "Player-1-B"; W.macros = {}
    local r = M.SyncApply("Player-1-A"); eq(r.macrosAdded, 1)
    W.guid = "Player-1-C"; W.macros = {}; W.macros[1] = { name = "Z", body = "/z" }
    r = M.SyncApply("Player-1-A"); eq(r.macrosFull, 1, "list full: reported, not an error")
    for i = 1, 12 do W.guid = "G" .. i; assert(M.SyncSave()) end
    local n = 0; for _ in pairs(_G.TorporSimDB.macroSync) do n = n + 1 end; eq(n, 10, "at most 10 characters kept")
end

function T.test_john_tools_safe_kinds()
    local A, ns = world({ known = { 100 } })
    A.RegisterTools()
    local R = ns.Tools.reg
    eq(R["barsets.list"].kind, "read"); eq(R["barsets.check"].kind, "read"); eq(R["barsets.save"].kind, "action")
    eq(R["barsets.load"].kind, "prepare", "a load places actions: the player clicks")
    for name, d in pairs(R) do if name:find("^barsets%.") then assert(d.kind == "prepare" or not ns.Tools.ProtectedName(name), name) end end
    bar({ [1] = 100 })
    assert(R["barsets.save"].run({ name = "ByJohn" }))
    assert(_G.TorporSimDB.layouts.PRIEST.byjohn)
    bar({})
    local prep = R["barsets.load"].run({ name = "ByJohn" })
    eq(spellAt(1), nil, "preparing places nothing")
    prep.click(); eq(spellAt(1), 100)
end

function T.test_no_excluded_raids_and_nothing_sent()
    local f = assert(io.open(Mock.addon_dir .. "/ActionSets.lua")):read("*a")
    for _, w in ipairs({ "Molten Core", "Blackwing", "Zul'Gurub", "Ahn'Qiraj", "AQ20", "AQ40" }) do assert(not f:find(w, 1, true), w) end
    assert(not f:find("SendAddonMessage", 1, true) and not f:find("SendChatMessage", 1, true), "saved sets are owner-only local data")
    for _, file in ipairs({ "ActionSets.lua", "Macros.lua" }) do
        local src = assert(io.open(Mock.addon_dir .. "/" .. file)):read("*a")
        assert(not src:find("format%([\"'][^\"'\n]*%%d"), file .. ": no %d in a format (overflow on Forever): use %.0f")
    end
end

function T.test_settings_rows_and_events_on_widget_layer()
    world({ known = { 100 } })
    local snap = {}
    for k, v in pairs(_G) do snap[k] = v end -- the widget layer installs many globals: put _G back after
    local ok, err = pcall(function()
    local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
    local F = dofile(here .. "/wow_frames.lua")
    F.install()
    local ns = Mock.load("Json", "Import", "Macros", "ActionSets", "Tools")
    local A = ns.ActionSets
    local f = F.CreateFrame("Frame", nil, _G.UIParent); f:SetSize(380, 400)
    local h = A.SettingsRows(f, -10)
    assert(h > 100, "rows built")
    bar({ [1] = 100 })
    assert(A.Save("Ui"))
    A.Refresh()
    eq(A.rows[1].name, "Ui")
    F.Run(A.rows[1].load, "OnClick") -- a click loads (in combat it only says so)
    A.Command(""); A.Command("check"); A.Command("save Two"); A.Command("undo")
    eq(#A.List(), 2)
    F.Run(A.undoBtn, "OnClick")
    end)
    for k in pairs(_G) do if snap[k] == nil then _G[k] = nil end end
    for k, v in pairs(snap) do _G[k] = v end
    assert(ok, err)
end

-- Review round 1
function T.test_unknown_kind_captured_opaque_and_load_keeps_it()
    local A = world({ known = { 100 } })
    bar({ [1] = 100, [2] = { kind = "summonmount", id = 77 } })
    local c = A.Capture()
    eq(c.slots[2].kind, "opaque"); eq(c.slots[2].type, "summonmount"); eq(c.slots[2].id, 77)
    bar({ [1] = 100 }); assert(A.Save("Plain"))
    bar({ [2] = { kind = "summonmount", id = 77 }, [3] = { kind = "flyout", id = 9 } })
    local p = A.Preview("Plain")
    assert(p.kept >= 2, "unreadable/opaque slots counted as kept")
    assert(A.Load("plain"))
    eq(W.bars[2].kind, "summonmount", "mount slot untouched by load")
    eq(W.bars[3].kind, "flyout", "flyout untouched by load")
    assert(A.Undo())
    eq(W.bars[2].kind, "summonmount", "still there after undo")
end

function T.test_unreadable_slot_untouched_by_load()
    local A = world({ known = { 100 } })
    bar({}); assert(A.Save("Empty"))
    W.bars[4] = { kind = "spell", id = nil } -- no id readable
    assert(A.Load("empty"))
    assert(W.bars[4], "slot Capture cannot read is not cleared")
end

function T.test_load_skips_foreign_bind_and_undo_safe()
    local A = world({ known = { 100 } })
    bar({}); W.binds = { F2 = "ACTIONBUTTON2" }
    assert(A.Save("B"))
    W.binds = { F2 = "TOGGLEWORLDMAP", F3 = "ACTIONBUTTON3" }
    assert(A.Load("b"))
    eq(W.binds.F2, "TOGGLEWORLDMAP", "non-whitelisted bind not overwritten")
    assert(A.Undo())
    eq(W.binds.F2, "TOGGLEWORLDMAP")
end

function T.test_save_existing_needs_overwrite()
    local A, ns = world({ known = { 100, 101 } })
    bar({ [1] = 100 }); assert(A.Save("Same"))
    bar({ [1] = 101 })
    local k, why = A.Save("same")
    eq(k, nil); assert(why and why:find("exists"), why)
    bar({ [1] = 101 }); assert(A.Save("Same", { overwrite = true }))
    eq(#_G.TorporSimCharDB.bars.oldSets, 1, "old set backed up")
    eq(_G.TorporSimCharDB.bars.oldSets[1].set.slots[1].id, 100)
    A.RegisterTools()
    local R = ns.Tools.reg
    local k2, why2 = R["barsets.save"].run({ name = "SAME" })
    eq(k2, nil); assert(why2 and why2:find("exists"))
end

function T.test_queued_instance_load_sets_auto_and_restores()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Dungeon")); A.SetRule("instance", "Dungeon", "dungeon")
    bar({})
    W.combat = true; W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    W.combat = false; A.OnEvent("PLAYER_REGEN_ENABLED")
    eq(spellAt(1), 100)
    local au = _G.TorporSimCharDB.bars.auto
    assert(au and au.instanceKey and au.backupId, "auto set from queued path")
    W.instance = "none"; A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(spellAt(1), nil, "left: old bars back")
end

function T.test_second_instance_keeps_first_backup()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Dungeon")); A.SetRule("instance", "Dungeon", "dungeon")
    bar({})
    W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    local first = _G.TorporSimCharDB.bars.auto.backupId
    W.instance = "raid"; A.SetRule("instance", "Dungeon", "raid"); W.now = W.now
    _G.GetInstanceInfo = function() return "X", "raid", 1, "", 5, 0, false, 44 end
    W.instance = "party"
    _G.GetInstanceInfo = function() return "X", "party", 1, "", 5, 0, false, 55 end
    A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(_G.TorporSimCharDB.bars.auto.backupId, first, "original backup id kept")
    W.instance = "none"; A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(spellAt(1), nil, "back to the pre-instance bars")
end

function T.test_leave_with_missing_backup_clears_auto()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Dungeon")); A.SetRule("instance", "Dungeon", "dungeon")
    W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    _G.TorporSimCharDB.bars.backups = {}
    bar({ [9] = 100 })
    W.instance = "none"; A.OnEvent("PLAYER_ENTERING_WORLD")
    eq(_G.TorporSimCharDB.bars.auto, nil)
    eq(spellAt(9), 100, "no restore of a backup that is gone")
end

-- Review round 2
local function restorerWorld(kind, ctor)
    local A = world({ known = { 100 } })
    _G.C_EquipmentSet = { PickupEquipmentSet = function(id) W.cursor = { kind = "equipmentset", id = id } end }
    _G.C_PetJournal = { PickupPet = function(id) W.cursor = { kind = "summonpet", id = id } end }
    return A
end
for _, kind in ipairs({ "equipmentset", "summonpet" }) do
    T["test_load_never_overwrites_" .. kind .. "_slot"] = function()
        local A = restorerWorld(kind)
        bar({ [1] = 100 }); assert(A.Save("Plain"))
        bar({ [1] = { kind = kind, id = 5 } })
        local p = A.Preview("Plain")
        eq(p.marks[1], "kept")
        assert(A.Load("plain"))
        eq(W.bars[1] and W.bars[1].kind, kind, "slot kept by load")
        eq(W.bars[1].id, 5)
    end
    T["test_undo_restores_" .. kind .. "_into_occupied_slot"] = function()
        local A = restorerWorld(kind)
        bar({ [1] = { kind = kind, id = 5 } })
        local id = A.Backup()
        bar({ [1] = 100 })
        assert(A.Restore(id))
        eq(W.bars[1] and W.bars[1].kind, kind, "opaque entry back")
        eq(W.bars[1].id, 5)
    end
    T["test_undo_leaves_occupant_when_" .. kind .. "_pickup_fails"] = function()
        local A = restorerWorld(kind)
        bar({ [1] = { kind = kind, id = 5 } })
        local id = A.Backup()
        _G.C_EquipmentSet.PickupEquipmentSet = function() end
        _G.C_PetJournal.PickupPet = function() end
        bar({ [1] = 100 })
        assert(A.Restore(id))
        eq(spellAt(1), 100, "occupant left when the pickup fails")
    end
end

function T.test_existing_name_error_names_the_overwrite_command_and_help_lists_it()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("Mine"))
    local k, why = A.Save("mine")
    eq(k, nil); assert(why:find("/tsim bars overwrite mine", 1, true), why)
    local out = {}
    local real = _G.print
    _G.print = function(...) out[#out + 1] = table.concat({ ... }, " ") end
    A.Command("")
    _G.print = real
    assert(table.concat(out, "\n"):find("overwrite", 1, true), "help lists overwrite")
end

function T.test_auto_backup_id_replaced_when_old_backup_is_gone()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("D")); A.SetRule("instance", "D", "dungeon")
    W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    local first = _G.TorporSimCharDB.bars.auto.backupId
    _G.TorporSimCharDB.bars.backups = {}
    _G.GetInstanceInfo = function() return "X", "party", 1, "", 5, 0, false, 55 end
    A.OnEvent("PLAYER_ENTERING_WORLD")
    local au = _G.TorporSimCharDB.bars.auto
    assert(au.backupId ~= first, "stale backup id not kept")
    eq(#backups(), 1); eq(au.backupId, backups()[1].id)
end

function T.test_queued_instance_load_dropped_when_no_longer_in_that_instance()
    local A = world({ known = { 100 } })
    bar({ [1] = 100 }); assert(A.Save("D")); A.SetRule("instance", "D", "dungeon")
    bar({})
    W.combat = true; W.instance = "party"; A.OnEvent("PLAYER_ENTERING_WORLD")
    W.instance = "none"
    W.combat = false; A.OnEvent("PLAYER_REGEN_ENABLED")
    eq(spellAt(1), nil, "left the instance: queued load dropped")
    eq(_G.TorporSimCharDB.bars.auto, nil)
end

return T
