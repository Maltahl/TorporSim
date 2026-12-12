-- TorporSim: action bar sets (F202; clean-room spec torpor-specs/specs/naowh-action-bar-sets.md). Save every action slot, the keybinds and the macros
-- on the bars under a name (per class, owner-only local SavedVariables, never sent anywhere). Load a set on a player click, or by a rule the
-- player set (a brand-new alt's first login, entering a dungeon/raid/battleground with the old bars put back on leaving, a chosen level-up),
-- out of combat only. Every load first takes a backup (last 10 per character), Undo puts it back exactly. A bar check lists spells on the bars
-- below the best rank known, macros that name a lower rank, and class spells on no bar.
-- Forever: GetActionInfo/PickupAction/PlaceAction/SetBinding/SaveBindings are legacy and unprobed: every call is guarded; bar slots are
-- unreadable at PLAYER_LOGOUT, so we save on explicit save, and (optional, off) from a copy taken 2 s after the last change.
-- Nothing is hooked or registered until the player saves a set or sets a rule; idle cost is zero.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local A = {}
ns.ActionSets = A

A.SLOTS, A.MAX_SETS, A.MAX_BACKUPS, A.NAME_MAX, A.MAX_MACROS, A.MAX_BINDS, A.MAX_SEEN, A.MAX_STRING = 180, 20, 10, 32, 60, 300, 500, 65536
A.LOGOUT_DELAY = 2

local function call(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end
local function secret(v) local f = _G.issecretvalue; return f and f(v) and true or false end
local function combat() return call(_G.InCombatLockdown) and true or false end
local function now() return tonumber(call(_G.GetServerTime)) or os.time() end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end
local function lower(s) return tostring(s or ""):lower() end
local function classToken() local _, c = call(_G.UnitClass, "player"); return type(c) == "string" and not secret(c) and c or nil end
local function guid() local g = call(_G.UnitGUID, "player"); return type(g) == "string" and not secret(g) and g or nil end
local function M() return ns.Macros end

---------------------------------------------------------------- state
local function db()
    local d = _G.TorporSimDB
    if type(d) ~= "table" then d = {}; _G.TorporSimDB = d end
    return d
end
local function sets(create)
    local d, c = db(), classToken()
    if not c then return nil end
    if type(d.layouts) ~= "table" then if not create then return nil end; d.layouts = {} end
    if type(d.layouts[c]) ~= "table" then if not create then return nil end; d.layouts[c] = {} end
    return d.layouts[c]
end
local function rules(create)
    local d, c = db(), classToken()
    if not c then return nil end
    if type(d.layoutRules) ~= "table" then if not create then return nil end; d.layoutRules = {} end
    if type(d.layoutRules[c]) ~= "table" then if not create then return nil end; d.layoutRules[c] = {} end
    return d.layoutRules[c]
end
local function cdb()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then c = {}; _G.TorporSimCharDB = c end
    if type(c.bars) ~= "table" then c.bars = {} end
    local b = c.bars
    for _, k in ipairs({ "backups", "pending", "pinned_ranks", "hidden" }) do if type(b[k]) ~= "table" then b[k] = {} end end
    return b
end
local function clean(s, max)
    s = tostring(s or ""):gsub("[%c|]", ""):gsub("^%s+", ""):gsub("%s+$", "")
    if #s > max then return nil end
    return s
end

---------------------------------------------------------------- the spellbook: best rank per spell name
local function rankOf(id)
    local sub = call(_G.C_Spell and _G.C_Spell.GetSpellSubtext, id)
    return type(sub) == "string" and not secret(sub) and tonumber(sub:match("(%d+)")) or nil
end
local function spellName(id)
    local n = call(_G.C_Spell and _G.C_Spell.GetSpellName, id)
    return type(n) == "string" and not secret(n) and n or nil
end
-- -> best (lowercase name -> best ranked id), known (id -> true), lines ({ id, name, rank } per known spell, guild line skipped)
function A.Book()
    local best, known, lines, top = {}, {}, {}, {}
    local SB = _G.C_SpellBook
    if type(SB) ~= "table" then return best, known, lines end
    local bank = _G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player or 0
    for i = 1, tonumber(call(SB.GetNumSpellBookSkillLines)) or 0 do
        local info = call(SB.GetSpellBookSkillLineInfo, i)
        if type(info) == "table" and not info.isGuild then
            local off, n = tonumber(info.itemIndexOffset) or 0, tonumber(info.numSpellBookItems) or 0
            for j = off + 1, off + n do
                local it = call(SB.GetSpellBookItemInfo, j, bank)
                local id = type(it) == "table" and tonumber(it.spellID) or nil
                if id and not known[id] then
                    local name = spellName(id)
                    if name then
                        known[id] = true
                        local rk = rankOf(id)
                        lines[#lines + 1] = { id = id, name = name, rank = rk }
                        local k = lower(name)
                        if rk and (not top[k] or rk > top[k]) then top[k] = rk; best[k] = id end
                    end
                end
            end
        end
    end
    return best, known, lines
end
A.BestRanks = A.Book

---------------------------------------------------------------- reading the bars
local function slotInfo(s)
    local t, id = call(_G.GetActionInfo, s)
    if type(t) ~= "string" or secret(t) then return nil end
    return t, (not secret(id)) and id or nil
end
local function macroAt(s)
    local n = call(_G.C_ActionBar and _G.C_ActionBar.GetActionText, s)
    return type(n) == "string" and not secret(n) and n ~= "" and n or nil
end
-- one slot -> entry | nil (empty or unreadable). Unknown action kinds (mount, companion, equipment set, flyout...) become opaque { type, id, sub }.
local function readSlot(s, best)
    local t, id, sub = call(_G.GetActionInfo, s)
    if type(t) ~= "string" or secret(t) then return nil end
    if secret(id) then id = nil end
    if secret(sub) or type(sub) ~= "string" then sub = nil end
    if t == "spell" and tonumber(id) then
        local name = spellName(id)
        if name then return { kind = "spell", id = id, name = name, rank = rankOf(id), best = best and best[lower(name)] == id or nil } end
        return nil
    elseif t == "item" and tonumber(id) then return { kind = "item", id = id }
    elseif t == "macro" then
        local name = macroAt(s)
        return name and { kind = "macro", name = name } or nil
    elseif t == "spell" or t == "item" then return nil end
    return { kind = "opaque", type = t, id = id, sub = sub }
end
-- opaque kinds we can put back through a guarded API: type -> function(id) that picks it up
local OPAQUE_PICKUP = {
    equipmentset = function(id) local E = _G.C_EquipmentSet; if E then call(E.PickupEquipmentSet, id) end end,
    summonpet = function(id) local P = _G.C_PetJournal; if P then call(P.PickupPet, id) end end,
}
-- true when the slot holds something a load must not clear or overwrite: content Capture cannot read, or ANY opaque kind
-- (a restorer exists for some, but it cannot put back what a load overwrote, so Undo could not be exact)
local function protected(s)
    local t = slotInfo(s)
    if not t then return false end
    local e = readSlot(s)
    if not e then return true end
    return e.kind == "opaque"
end
-- -> { slots = { [n] = {kind, id, name, rank, best} | {kind="macro", name} | {kind="item", id} | {kind="opaque", type, id, sub} }, empties = { n }, macros = { {name, body, icon} }, binds = { key = cmd } }
function A.Capture()
    local best = A.Book()
    local c = { slots = {}, empties = {}, macros = {}, binds = M() and M().Bindings() or {} }
    local list, seen = M() and M().List() or {}, {}
    for s = 1, A.SLOTS do
        local t = slotInfo(s)
        if not t then c.empties[#c.empties + 1] = s
        else
            local e = readSlot(s, best)
            if e then
                c.slots[s] = e
                if e.kind == "macro" and not seen[e.name] and #c.macros < A.MAX_MACROS then
                    seen[e.name] = true
                    for _, m in ipairs(list) do if m.name == e.name then c.macros[#c.macros + 1] = { name = e.name, body = m.body, icon = tonumber(m.icon) or nil }; break end end
                end
            end
        end
    end
    return c
end

---------------------------------------------------------------- placing
local function holding()
    if type(_G.GetCursorInfo) ~= "function" then return true end
    return call(_G.GetCursorInfo) ~= nil
end
local function clearSlot(s) call(_G.ClearCursor); call(_G.PickupAction, s); call(_G.ClearCursor) end
local function placeWith(s, pickup)
    call(_G.ClearCursor)
    pickup()
    if not holding() then call(_G.ClearCursor); return false end
    call(_G.PlaceAction, s)
    call(_G.ClearCursor)
    return true
end
local function placeSpell(s, id) return placeWith(s, function() call(_G.C_Spell and _G.C_Spell.PickupSpell, id) end) end
-- which spell id goes in a slot: spec 4 "Place a spell". -> id | nil
local function resolve(e, best, known, always)
    local k = lower(e.name)
    if (e.best or always) and best[k] then return best[k] end
    if known[e.id] then return e.id end
    if e.rank and best[k] then return best[k] end
    return nil
end
-- macro name -> index on this character, creating the missing ones (never a TS macro). -> map, created, full
local function ensureMacros(macros, make)
    local Mc, map, created, full = M(), {}, 0, 0
    if not Mc then return map, 0, 0 end
    local list = Mc.List()
    for _, m in ipairs(macros or {}) do
        local i = Mc.Find(m.name, m.body, list)
        if i then map[m.name] = i
        elseif make and m.name:sub(1, 3) ~= "TS " then
            local n = Mc.Make(m.name, m.body)
            if n then map[m.name] = n; created = created + 1; list = Mc.List() else full = full + 1 end
        end
    end
    return map, created, full
end

---------------------------------------------------------------- sets
function A.List()
    local out = {}
    for k, s in pairs(sets() or {}) do if type(s) == "table" then out[#out + 1] = { key = k, name = s.name or k, saved = s.saved, tags = s.tags } end end
    table.sort(out, function(a, b) return lower(a.name) < lower(b.name) end)
    return out
end
local function get(name) local t = sets(); return t and t[lower(name)], lower(name) end
-- name taken: refused unless opts.overwrite, which first keeps the old set in bars.oldSets (last 5)
function A.Save(name, opts)
    if combat() then return nil, "combat" end
    name = clean(name, A.NAME_MAX)
    if not name then return nil, "name over " .. A.NAME_MAX .. " characters" end
    if name == "" then return nil, "give the set a name" end
    local t = sets(true)
    if not t then return nil, "no class" end
    local key = lower(name)
    if not t[key] then
        local n = 0
        for _ in pairs(t) do n = n + 1 end
        if n >= A.MAX_SETS then return nil, "at most " .. A.MAX_SETS .. " sets per class: delete one first" end
    end
    if t[key] then
        if not (opts and opts.overwrite) then return nil, "a set named " .. name .. " exists; to replace it type /tsim bars overwrite " .. name end
        local b = cdb()
        b.oldSets = type(b.oldSets) == "table" and b.oldSets or {}
        b.oldSets[#b.oldSets + 1] = { key = key, time = now(), set = t[key] }
        while #b.oldSets > 5 do table.remove(b.oldSets, 1) end
    end
    local c = A.Capture()
    t[key] = { name = name, saved = now(), tags = (t[key] and t[key].tags) or {}, slots = c.slots, empties = c.empties, macros = c.macros, binds = c.binds }
    local b = cdb()
    b.last = { set = key, savedByMe = true }
    A.Arm()
    return key
end
function A.Delete(name)
    local t, key = sets(), lower(name)
    if not (t and t[key]) then return nil, "no such set" end
    t[key] = nil
    local r = rules()
    if r then
        if r.newChar == key then r.newChar = nil end
        for k, v in pairs(r.instance or {}) do if v == key then r.instance[k] = nil end end
        if r.level and r.level.set == key then r.level = nil end
    end
    return true
end

---------------------------------------------------------------- backups
local function backupSet(c)
    return { slots = c.slots, empties = c.empties, macros = c.macros, binds = c.binds }
end
-- take a backup of the bars as they are now. -> id
function A.Backup()
    local b = cdb()
    b.seq = (tonumber(b.seq) or 0) + 1
    local e = backupSet(A.Capture())
    e.id, e.time, e.last = b.seq, now(), b.last
    b.backups[#b.backups + 1] = e
    while #b.backups > A.MAX_BACKUPS do table.remove(b.backups, 1) end
    return e.id
end
function A.Backups() return cdb().backups end

-- apply { slots, empties, macros, binds } to the bars. exact: every spell at its own rank (undo); always: option "always best rank".
local function apply(set, exact, always, unbindOthers)
    local best, known = A.Book()
    local bars = cdb()
    bars.pending = {}
    local macroMap = ensureMacros(set.macros, true)
    local r = { placed = 0, missed = 0, cleared = 0, kept = 0 }
    for _, s in ipairs(set.empties or {}) do
        if protected(s) then r.kept = r.kept + 1
        elseif slotInfo(s) then clearSlot(s); r.cleared = r.cleared + 1 end
    end
    for s, e in pairs(set.slots or {}) do
        local done, keep = false, protected(s)
        if keep then r.kept = r.kept + 1
        elseif e.kind == "opaque" then
            local pick = OPAQUE_PICKUP[e.type]
            -- only an exact restore (Undo) puts an opaque entry back; an occupant that is not itself opaque is swapped out by PlaceAction.
            -- If the pickup yields nothing (placeWith checks the cursor) the occupant stays and the slot counts as missed.
            if pick and e.id and (exact or not slotInfo(s)) then
                done = placeWith(s, function() pick(e.id) end)
                if not done then keep = true; r.missed = r.missed + 1 end
            else keep = true; r.kept = r.kept + 1 end
        elseif e.kind == "spell" then
            local id = exact and (known[e.id] and e.id or (e.rank and best[lower(e.name)])) or resolve(e, best, known, always)
            if id then done = placeSpell(s, id)
            else
                local lvl = tonumber(call(_G.C_Spell and _G.C_Spell.GetSpellLevelLearned, e.id))
                bars.pending[s] = { id = e.id, name = e.name, level = lvl }
            end
        elseif e.kind == "item" then done = placeWith(s, function() call(_G.PickupItem, e.id) end)
        elseif e.kind == "macro" and macroMap[e.name] then done = placeWith(s, function() call(_G.PickupMacro, macroMap[e.name]) end) end
        if keep then -- left as it is
        elseif done then r.placed = r.placed + 1 else r.missed = r.missed + 1; if slotInfo(s) and not protected(s) then clearSlot(s) end end
    end
    local keys, any = {}, false
    if unbindOthers then
        for k in pairs(M() and M().Bindings() or {}) do if not (set.binds or {})[k] then keys[#keys + 1] = k end end
        for _, k in ipairs(keys) do call(_G.SetBinding, k); any = true end
    end
    for k, cmd in pairs(set.binds or {}) do
        if type(k) == "string" and M() and M().BindOK(cmd) then
            local cur = call(_G.GetBindingAction, k)
            if type(cur) == "string" and cur ~= "" and cur ~= cmd and not M().BindOK(cur) then r.keptBinds = (r.keptBinds or 0) + 1 -- bound to something outside the whitelist: Undo could not put it back
            else call(_G.SetBinding, k); call(_G.SetBinding, k, cmd); any = true end
        end
    end
    if any then call(_G.SaveBindings, call(_G.GetCurrentBindingSet) or 1) end
    return r
end

local queued
-- Load a set (spec "Load order"). A click: refuses in combat. opts.auto (a rule the player set): waits for the end of combat.
-- -> result table, backupId | nil, why
function A.Load(name, opts)
    opts = opts or {}
    local set, key = get(name)
    if not set then return nil, "no such set" end
    if combat() then
        if opts.auto then queued = { name = name, opts = opts, instanceKey = opts.instanceKey } end
        return nil, "combat"
    end
    local id = A.Backup()
    local r = apply(set, false, A.Opt("always"), false)
    local bars = cdb()
    bars.last = { set = key, savedByMe = false }
    if opts.instanceKey then -- an automatic instance load: leaving restores the bars from before the FIRST one
        local prev = bars.auto and bars.auto.backupId
        local keep = false
        for _, e in ipairs(bars.backups) do if e.id == prev then keep = true end end
        bars.auto = { instanceKey = opts.instanceKey, set = key, backupId = keep and prev or id }
    end
    r.backup = id
    return r, id
end
-- put a backup back, exactly. The restore itself is backed up first. -> true | nil, why
function A.Restore(id)
    if combat() then return nil, "combat" end
    local b, found = cdb(), nil
    for _, e in ipairs(b.backups) do if e.id == id then found = e end end
    if not found then return nil, "no such backup" end
    local snap = found
    A.Backup()
    apply(snap, true, false, true)
    b.pending = {}
    b.last = snap.last
    return true
end
function A.Undo(id)
    local b = cdb().backups
    if #b == 0 then return nil, "nothing to undo" end
    return A.Restore(id or b[#b].id)
end

-- dry run: what a load would do. marks[slot] = "added" | "swapped" | "cleared" | "unchanged"
function A.Preview(name)
    local set = get(name)
    if not set then return nil, "no such set" end
    local best, known = A.Book()
    local p = { added = 0, swapped = 0, cleared = 0, unchanged = 0, missed = 0, create = 0, kept = 0, marks = {}, macroFull = false }
    local function mark(s, m, key) p.marks[s] = m; p[key] = p[key] + 1 end
    local list = M() and M().List() or {}
    for _, s in ipairs(set.empties or {}) do if protected(s) then mark(s, "kept", "kept") elseif slotInfo(s) then mark(s, "cleared", "cleared") else mark(s, "unchanged", "unchanged") end end
    local macroNew = 0
    for _, m in ipairs(set.macros or {}) do if m.name:sub(1, 3) ~= "TS " and M() and not M().Find(m.name, m.body, list) then macroNew = macroNew + 1 end end
    p.create = macroNew
    local _, nChar = call(_G.GetNumMacros)
    p.macroFull = macroNew > 0 and (#list + macroNew > M().MAX_MACRO_INDEX) or false
    for s, e in pairs(set.slots or {}) do
        local t, id = slotInfo(s)
        local cur
        if protected(s) then mark(s, "kept", "kept")
        elseif e.kind == "opaque" then mark(s, t and "kept" or (OPAQUE_PICKUP[e.type] and "added" or "unchanged"), t and "kept" or (OPAQUE_PICKUP[e.type] and "added" or "unchanged"))
        else
        if t == "spell" then cur = spellName(id) elseif t == "macro" then cur = macroAt(s) end
        local want, same
        if e.kind == "spell" then
            want = resolve(e, best, known, A.Opt("always"))
            if not want then p.missed = p.missed + 1 end
            same = want and t == "spell" and lower(cur) == lower(e.name)
        elseif e.kind == "item" then want = true; same = t == "item" and id == e.id
        else want = true; same = t == "macro" and cur == e.name end
        if same then mark(s, "unchanged", "unchanged")
        elseif not want then mark(s, t and "cleared" or "unchanged", t and "cleared" or "unchanged")
        elseif not t then mark(s, "added", "added")
        else mark(s, "swapped", "swapped") end
        end
    end
    return p
end

---------------------------------------------------------------- options and rules
function A.Opt(k) local o = db().layoutOpts; return type(o) == "table" and o[k] or nil end
function A.SetOpt(k, v)
    local d = db()
    if type(d.layoutOpts) ~= "table" then d.layoutOpts = {} end
    d.layoutOpts[k] = v or nil
    A.Arm()
end
function A.SetLogoutSave(on) A.SetOpt("logout", on and true or nil) end
-- kind "newChar" (set), "instance" (set, "dungeon"|"raid"|"bg"), "level" (set, at). -> true | nil, why
function A.SetRule(kind, set, extra)
    local s, key = get(set)
    if not s then return nil, "no such set" end
    local r = rules(true)
    if not r then return nil, "no class" end
    if kind == "newChar" then r.newChar = key
    elseif kind == "instance" then
        if not ({ dungeon = true, raid = true, bg = true })[extra] then return nil, "dungeon, raid or bg" end
        r.instance = type(r.instance) == "table" and r.instance or {}
        r.instance[extra] = key
    elseif kind == "level" then
        local at = tonumber(extra)
        if not at or at < 2 or at > 70 then return nil, "level 2 to 70" end
        r.level = { at = math.floor(at), set = key }
    else return nil, "unknown rule" end
    A.Arm()
    return true
end
function A.ClearRules()
    local d, c = db(), classToken()
    if type(d.layoutRules) == "table" and c then d.layoutRules[c] = nil end
    cdb().auto = nil
    A.Arm()
end
function A.Rules() return rules() or {} end

---------------------------------------------------------------- events (registered only while a rule or the logout copy is on)
local EV = { "PLAYER_ENTERING_WORLD", "PLAYER_REGEN_ENABLED", "PLAYER_LEVEL_UP", "SPELLS_CHANGED", "LEARNED_SPELL_IN_SKILL_LINE", "PLAYER_LOGOUT",
    "ACTIONBAR_SLOT_CHANGED", "UPDATE_BINDINGS", "UPDATE_MACROS" }
function A.Arm()
    local f = A.frame
    if not f then return end
    for _, e in ipairs(EV) do pcall(f.RegisterEvent, f, e) end
    A.armed = true
end
local function seen(g)
    local d = db()
    if type(d.layoutSeen) ~= "table" then d.layoutSeen = {} end
    return d.layoutSeen
end
local function markSeen(g)
    local l = seen()
    l[#l + 1] = g
    while #l > A.MAX_SEEN do table.remove(l, 1) end
end
local function wasSeen(g) for _, x in ipairs(seen()) do if x == g then return true end end; return false end
-- leaving an instance: put the pre-instance bars back, only if that backup still exists; the auto state is dropped either way
function A.LeaveRestore(id)
    local b, found = cdb(), false
    for _, e in ipairs(b.backups) do if e.id == id then found = true end end
    b.auto = nil
    if found then return A.Restore(id) end
    say("the bars from before the instance are no longer kept: left as they are")
    return nil, "no such backup"
end
local KIND = { party = "dungeon", raid = "raid", pvp = "bg" }
-- "dungeon:33" for the instance the player is in now, nil outside one
function A.InstanceKey()
    local inside, typ = call(_G.IsInInstance)
    local kind = inside and KIND[typ]
    if not kind then return nil end
    local iid = select(8, call(_G.GetInstanceInfo))
    return kind .. ":" .. string.format("%.0f", tonumber(iid) or 0)
end
local function enteringWorld()
    local r = rules()
    if not r then return end
    local lv, xp, g = tonumber(call(_G.UnitLevel, "player")), tonumber(call(_G.UnitXP, "player")), guid()
    if r.newChar and g and lv == 1 and xp == 0 and not wasSeen(g) then
        markSeen(g)
        A.Load(r.newChar, { auto = true })
    end
    local inside, typ = call(_G.IsInInstance)
    local bars = cdb()
    local kind = inside and KIND[typ]
    if kind and r.instance and r.instance[kind] then
        local ikey = A.InstanceKey()
        if not (bars.auto and bars.auto.instanceKey == ikey) then
            A.Load(r.instance[kind], { auto = true, instanceKey = ikey })
        end
    elseif not inside and bars.auto and not call(_G.UnitIsDeadOrGhost, "player") then -- a wipe and release does not count as leaving
        local id = bars.auto.backupId
        if combat() then A.leave = id else A.LeaveRestore(id) end
    end
end
-- the game pushed a copy of a just-learned spell into a slot the set keeps empty: remove it
local function autopush()
    local last = cdb().last
    local set = last and sets() and sets()[last.set]
    if not (set and A.learned) then return end
    for _, s in ipairs(set.empties or {}) do
        local t, id = slotInfo(s)
        if t == "spell" and A.learned[id] then clearSlot(s) end
    end
end
local function fillPending()
    local b = cdb()
    if next(b.pending) == nil then return end
    local best, known = A.Book()
    for s, p in pairs(b.pending) do
        if slotInfo(s) then b.pending[s] = nil -- a slot the player filled meanwhile is theirs
        else
            local id = best[lower(p.name)] or (known[p.id] and p.id)
            if id then placeSpell(s, id); b.pending[s] = nil end
        end
    end
end
function A.Touch()
    if not A.Opt("logout") or not (_G.C_Timer and _G.C_Timer.After) then return end
    A.gen = (A.gen or 0) + 1
    local mine = A.gen
    _G.C_Timer.After(A.LOGOUT_DELAY, function() if mine == A.gen and not combat() then A.copy = A.Capture() end end)
end
local function logout()
    local b, copy = cdb(), A.copy
    if not (A.Opt("logout") and copy and b.last and b.last.savedByMe) then return end -- an alt never writes half-filled bars over a set it only loaded
    local t = sets()
    local set = t and t[b.last.set]
    if not set then return end
    set.slots, set.empties, set.macros, set.saved = copy.slots, copy.empties, copy.macros, now()
    set.binds = M() and M().Bindings() or set.binds
end
function A.OnEvent(e, a1)
    if e == "PLAYER_ENTERING_WORLD" then A.world = true; return enteringWorld() end
    if e == "PLAYER_REGEN_ENABLED" then
        if queued then local q = queued; queued = nil; if not q.instanceKey or A.InstanceKey() == q.instanceKey then A.Load(q.name, q.opts) end end -- a queued instance load is dropped when we have left that instance
        if A.leave then local id = A.leave; A.leave = nil; A.LeaveRestore(id) end
        return
    end
    if e == "PLAYER_LEVEL_UP" then
        local r = rules()
        if r and r.level and tonumber(a1) == r.level.at then A.Load(r.level.set, { auto = true }) end
        return
    end
    if e == "LEARNED_SPELL_IN_SKILL_LINE" then A.learned = A.learned or {}; if tonumber(a1) then A.learned[tonumber(a1)] = true end; return end
    if e == "SPELLS_CHANGED" then
        if combat() then return end
        pcall(fillPending); pcall(autopush); A.learned = nil
        return
    end
    if e == "PLAYER_LOGOUT" then return logout() end
    if e == "ACTIONBAR_SLOT_CHANGED" or e == "UPDATE_BINDINGS" or e == "UPDATE_MACROS" then return A.Touch() end
end

---------------------------------------------------------------- bar check
local function castSpells(body)
    local out = {}
    for line in (tostring(body or "") .. "\n"):gmatch("(.-)\n") do
        local rest = line:match("^%s*/cast%s+(.+)$") or line:match("^%s*/castsequence%s+(.+)$")
        if rest then
            rest = rest:gsub("%[.-%]%s*", ""):gsub("reset=%S+%s*", "")
            for part in (rest .. ";"):gmatch("(.-)[;,]") do
                local name = part:match("^%s*([^%(]-)%s*%(") or part:match("^%s*(.-)%s*$")
                if name and name ~= "" then out[#out + 1] = { name = name, rank = ns.Macros and ns.Macros.Rank(part) or nil } end
            end
        end
    end
    return out
end
-- -> { low = { {slot, id, name, rank, best} }, macroLow = { {macro, spell, rank, best} }, unused = { {id, name} } }
function A.Check()
    local best, known, lines = A.Book()
    local b = cdb()
    local r = { low = {}, macroLow = {}, unused = {} }
    local onBar, inMacro, macros = {}, {}, {}
    local list = M() and M().List() or {}
    for s = 1, A.SLOTS do
        local t, id = slotInfo(s)
        if t == "spell" and tonumber(id) then
            local name = spellName(id)
            if name then
                local k = lower(name)
                onBar[k] = true
                local bid = best[k]
                if bid and bid ~= id and rankOf(id) and (rankOf(bid) or 0) > rankOf(id) and not b.pinned_ranks[id] and not b.hidden[k] then
                    r.low[#r.low + 1] = { slot = s, id = id, name = name, rank = rankOf(id), best = bid }
                end
            end
        elseif t == "macro" then
            local mn = macroAt(s)
            if mn and not macros[mn] then
                macros[mn] = true
                for _, m in ipairs(list) do
                    if m.name == mn then
                        for _, c in ipairs(castSpells(m.body)) do
                            local k = lower(c.name)
                            inMacro[k] = true
                            local bid = best[k]
                            if c.rank and bid and (rankOf(bid) or 0) > c.rank and not b.pinned_ranks[mn] and not b.hidden[k] then
                                r.macroLow[#r.macroLow + 1] = { macro = mn, spell = c.name, rank = c.rank, best = rankOf(bid) }
                            end
                        end
                        local lb = lower(m.body)
                        for _, ln in ipairs(lines) do if lb:find(lower(ln.name), 1, true) then inMacro[lower(ln.name)] = true end end
                    end
                end
            end
        end
    end
    local done, passive = {}, _G.C_Spell and _G.C_Spell.IsSpellPassive
    for _, ln in ipairs(lines) do
        local k = lower(ln.name)
        local isBest = not ln.rank or best[k] == ln.id
        if isBest and not done[k] and not onBar[k] and not inMacro[k] and not b.hidden[k] and call(passive, ln.id) ~= true then
            done[k] = true
            r.unused[#r.unused + 1] = { id = ln.id, name = ln.name }
        end
    end
    return r
end
function A.Keep(key, on) cdb().pinned_ranks[key] = (on ~= false) or nil end
function A.Hide(spellName_, on) cdb().hidden[lower(spellName_)] = (on ~= false) or nil end
-- one click on a row: the best rank into that slot
function A.Upgrade(slot)
    if combat() then return nil, "combat" end
    local t, id = slotInfo(slot)
    if t ~= "spell" then return nil, "not a spell" end
    local name = spellName(id)
    local best = A.Book()
    local bid = name and best[lower(name)]
    if not bid or bid == id then return nil, "already the best rank" end
    return placeSpell(slot, bid)
end

---------------------------------------------------------------- share string (TSIM-SET1): data only, validated
function A.Export(name)
    local set = get(name)
    if not set then return nil, "no such set" end
    local slots = {}
    for s, e in pairs(set.slots or {}) do
        if e.kind == "spell" then slots[#slots + 1] = { s, "spell", e.id, e.name, e.best and true or false, e.rank }
        elseif e.kind == "item" then slots[#slots + 1] = { s, "item", e.id }
        elseif e.kind == "opaque" then -- machine-specific, never shared
        else slots[#slots + 1] = { s, "macro", e.name } end
    end
    table.sort(slots, function(a, b) return a[1] < b[1] end)
    local macros, binds = {}, {}
    for _, m in ipairs(set.macros or {}) do macros[#macros + 1] = { m.name, m.body } end
    for k, c in pairs(set.binds or {}) do binds[#binds + 1] = { k, c } end
    table.sort(binds, function(a, b) return a[1] < b[1] end)
    local t = { v = 1, class = classToken(), name = set.name, slots = slots, empties = set.empties or {}, macros = macros, binds = binds }
    if not (ns.PackString and ns.Json) then return nil, "not loaded" end
    local ok, json = pcall(ns.Json.encode, t)
    if not ok then return nil, "could not encode" end
    return ns.PackString("TSIM-SET1", json)
end
local CLASSES = { WARRIOR = 1, PALADIN = 1, HUNTER = 1, ROGUE = 1, PRIEST = 1, SHAMAN = 1, MAGE = 1, WARLOCK = 1, DRUID = 1 }
local function wholeId(v) return type(v) == "number" and v >= 1 and v <= 2147483647 and v == math.floor(v) end
function A.Import(str)
    if not (ns.UnpackString and ns.JsonDecode) then return nil, "not loaded" end
    local json, err = ns.UnpackString(str, { "TSIM-SET1" }, A.MAX_STRING)
    if not json then return nil, err end
    local ok, t = pcall(ns.JsonDecode, json)
    if not ok or type(t) ~= "table" then return nil, "not a bar set" end
    if t.v ~= 1 then return nil, "update TorporSim first" end
    if not CLASSES[t.class] then return nil, "unknown class" end
    local name = clean(t.name, A.NAME_MAX)
    if not name or name == "" then return nil, "bad name" end
    local set = { name = name, saved = now(), tags = {}, slots = {}, empties = {}, macros = {}, binds = {} }
    if type(t.slots) ~= "table" or #t.slots > A.SLOTS then return nil, "bad slots" end
    for _, e in ipairs(t.slots) do
        local s, kind = type(e) == "table" and e[1], type(e) == "table" and e[2]
        if not (wholeId(s) and s <= A.SLOTS) or set.slots[s] then return nil, "slot out of range" end
        if kind == "spell" then
            local nm = clean(e[4], 40)
            if not (wholeId(e[3]) and nm and nm ~= "") then return nil, "bad spell" end
            set.slots[s] = { kind = "spell", id = e[3], name = nm, best = e[5] == true or nil, rank = wholeId(e[6]) and e[6] or nil }
        elseif kind == "item" then
            if not wholeId(e[3]) then return nil, "bad item" end
            set.slots[s] = { kind = "item", id = e[3] }
        elseif kind == "macro" then
            local nm = type(e[3]) == "string" and #e[3] <= 16 and clean(e[3], 16)
            if not nm or nm == "" then return nil, "bad macro name" end
            set.slots[s] = { kind = "macro", name = nm }
        else return nil, "unknown action kind" end
    end
    if t.empties ~= nil then
        if type(t.empties) ~= "table" or #t.empties > A.SLOTS then return nil, "bad empties" end
        for _, s in ipairs(t.empties) do
            if not (wholeId(s) and s <= A.SLOTS) or set.slots[s] then return nil, "bad empties" end
            set.empties[#set.empties + 1] = s
        end
    end
    if t.macros ~= nil then
        if type(t.macros) ~= "table" or #t.macros > A.MAX_MACROS then return nil, "too many macros" end
        for _, m in ipairs(t.macros) do
            if type(m) ~= "table" or type(m[1]) ~= "string" or #m[1] > 16 or type(m[2]) ~= "string" or #m[2] > 255 or m[1] == "" or m[1]:find("[%c|]") then return nil, "bad macro" end
            set.macros[#set.macros + 1] = { name = m[1], body = m[2] }
        end
    end
    if t.binds ~= nil then
        if type(t.binds) ~= "table" or #t.binds > A.MAX_BINDS then return nil, "too many binds" end
        local per = {}
        for _, b in ipairs(t.binds) do
            local k, c = type(b) == "table" and b[1], type(b) == "table" and b[2]
            if type(k) ~= "string" or k == "" or #k > 32 or k:find("[%c|%s]") or not (M() and M().BindOK(c)) then return nil, "bad key bind" end
            per[c] = (per[c] or 0) + 1
            if per[c] > 2 then return nil, "more than 2 keys on one action" end
            set.binds[k] = c
        end
    end
    -- land beside the player's own sets: a taken name gets " 2", " 3"; never over one
    local d = db()
    if type(d.layouts) ~= "table" then d.layouts = {} end
    if type(d.layouts[t.class]) ~= "table" then d.layouts[t.class] = {} end
    local tab, n = d.layouts[t.class], 0
    for _ in pairs(tab) do n = n + 1 end
    if n >= A.MAX_SETS then return nil, "at most " .. A.MAX_SETS .. " sets per class" end
    local base, i = name, 1
    while tab[lower(name)] do i = i + 1; name = base:sub(1, A.NAME_MAX - #tostring(i) - 1) .. " " .. i end
    set.name = name
    tab[lower(name)] = set
    return lower(name)
end

---------------------------------------------------------------- John tools (F300): reads and the safe save; a load is "prepare" only (the player clicks)
function A.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["barsets.list"] then return end
    TL.Register("barsets.list", { kind = "read", desc = "The player's saved action bar sets for this class and how many backups exist", returns = "{ sets = { name }, backups }",
        run = function()
            local out = {}
            for i, s in ipairs(A.List()) do if i <= 20 then out[i] = tostring(s.name):sub(1, 32) end end
            return { sets = out, backups = #cdb().backups }
        end })
    TL.Register("barsets.check", { kind = "read", desc = "Bar check: spells on the bars below the best rank known, macros naming a lower rank, class spells on no bar",
        returns = "{ low, macroLow, unused }", run = function() local r = A.Check(); return { low = #r.low, macroLow = #r.macroLow, unused = #r.unused } end })
    TL.Register("barsets.save", { kind = "action", desc = "Save the bars, keybinds and bar macros as a named set (never in combat)", args = { name = { type = "string", req = true, max = A.NAME_MAX } },
        returns = "name", run = function(a) local k, e = A.Save(a.name); if not k then return nil, e end; return k end })
    TL.Register("barsets.load", { kind = "prepare", desc = "Offer a button that loads a named set (places actions: one click by the player; a backup is taken first)",
        args = { name = { type = "string", req = true, max = A.NAME_MAX } }, returns = "a button",
        run = function(a)
            local set = get(a.name)
            if not set then return nil, "no such set" end
            return { label = "Load bar set " .. tostring(set.name):sub(1, 24), click = function() local r, e = A.Load(a.name); if not r then say("bar set not loaded: " .. tostring(e)) end end }
        end })
end
A.RegisterTools()

---------------------------------------------------------------- /tsim bars and the Settings > Profiles rows
function A.Command(rest)
    rest = tostring(rest or "")
    local verb, arg = rest:match("^(%S*)%s*(.-)%s*$")
    if verb == "save" or verb == "overwrite" then local k, e = A.Save(arg, { overwrite = verb == "overwrite" }); return say(k and ("saved bar set " .. arg) or ("not saved: " .. tostring(e)))
    elseif verb == "load" then local r, e = A.Load(arg); return say(r and ("loaded " .. arg .. "; /tsim bars undo puts the old bars back") or ("not loaded: " .. tostring(e)))
    elseif verb == "undo" then local ok, e = A.Undo(); return say(ok and "old bars are back" or ("nothing done: " .. tostring(e)))
    elseif verb == "delete" then local ok, e = A.Delete(arg); return say(ok and "deleted" or tostring(e))
    elseif verb == "check" then
        local r = A.Check()
        say(string.format("bar check: %.0f spells below the best rank, %.0f macros name a lower rank, %.0f class spells on no bar", #r.low, #r.macroLow, #r.unused))
        for i, l in ipairs(r.low) do if i <= 8 then pcall(print, string.format("  slot %.0f: %s rank %.0f, you know rank %.0f", l.slot, l.name, l.rank, rankOf(l.best) or 0)) end end
        return
    end
    local names = {}
    for _, s in ipairs(A.List()) do names[#names + 1] = s.name end
    say("bar sets: " .. (#names > 0 and table.concat(names, ", ") or "none") .. " (/tsim bars save|overwrite|load|undo|delete <name>, /tsim bars check; overwrite replaces a set that exists)")
end

function A.SettingsRows(f, y)
    local CF = _G.CreateFrame
    local h = 0
    local function fs(text, dy)
        local n = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        n:SetPoint("TOPLEFT", 20, y - dy); n:SetWidth(340); n:SetJustifyH("LEFT"); n:SetText(text)
        return n
    end
    local function btn(text, w, dx, dy, fn, tip)
        local b = CF("Button", nil, f, "UIPanelButtonTemplate")
        b:SetSize(w, 20); b:SetText(text); b:SetPoint("TOPLEFT", dx, y - dy)
        b:SetScript("OnClick", function() local ok, err = pcall(fn); if not ok then say(tostring(err)) end; A.Refresh() end)
        b.tooltipText = tip
        return b
    end
    fs("Action bar sets (this class): bars, keybinds and bar macros, kept on this computer", 0)
    local box = CF("EditBox", "TorporSimOptBarSetName", f, "InputBoxTemplate")
    box:SetSize(130, 20); box:SetPoint("TOPLEFT", 26, y - 22); box:SetAutoFocus(false); box:SetMaxLetters(A.NAME_MAX)
    btn("Save bars", 70, 164, 22, function() local k, e = A.Save(box:GetText()); say(k and "bar set saved" or ("not saved: " .. tostring(e))) end, "Save the bars, keybinds and the macros on them under this name (out of combat)")
    A.rows = {}
    for i = 1, 6 do
        local row = { }
        row.load = btn("", 150, 20, 46 + (i - 1) * 22, function()
            local nm = row.name
            if nm then local r, e = A.Load(nm); say(r and ("loaded " .. nm .. ", old bars backed up") or ("not loaded: " .. tostring(e))) end
        end, "Load this set now (a backup is taken first)")
        row.preview = btn("Test", 44, 174, 46 + (i - 1) * 22, function()
            local p = row.name and A.Preview(row.name)
            if p then say(string.format("%s: %.0f added, %.0f swapped, %.0f cleared, %.0f unchanged, %.0f spells missing, %.0f macros to make, %.0f kept", row.name, p.added, p.swapped, p.cleared, p.unchanged, p.missed, p.create, p.kept)) end
        end, "Dry run: what would change")
        row.del = btn("x", 22, 222, 46 + (i - 1) * 22, function() if row.name then A.Delete(row.name) end end, "Delete this set")
        A.rows[i] = row
    end
    A.undoBtn = btn("Undo last load", 110, 20, 46 + 6 * 22 + 4, function() local ok, e = A.Undo(); say(ok and "old bars are back" or ("nothing done: " .. tostring(e))) end, "Put the bars back as they were before the last load (last 10 kept)")
    btn("Bar check", 80, 136, 46 + 6 * 22 + 4, function() A.Command("check") end, "Spells below the best rank, macros with a lower rank, spells on no bar")
    A.note = fs("", 46 + 7 * 22 + 8)
    -- F184: macro and keybind sync
    fs("Macros and keybinds across your characters: copy adds beside yours, never over", 46 + 8 * 22 + 8)
    btn("Share mine", 80, 20, 46 + 9 * 22, function() local ok, e = M().SyncSave(); say(ok and "macros and keybinds kept for your other characters" or ("not kept: " .. tostring(e))) end, "Keep this character's macros and keybinds for your other characters")
    A.syncRows = {}
    for i = 1, 3 do
        local row = {}
        row.b = btn("", 150, 106 + (i - 1) * 0, 46 + (9 + i) * 22, function()
            local r, e = row.guid and M().SyncApply(row.guid)
            if r then say(string.format("%.0f macros added (%.0f already there), %.0f keys added, %.0f kept as they were", r.macrosAdded, r.macrosFound, r.bindsAdded, r.bindsSkipped)) else say("not copied: " .. tostring(e)) end
        end, "Add that character's macros and free keybinds here (out of combat)")
        row.b:ClearAllPoints(); row.b:SetPoint("TOPLEFT", 20, y - (46 + (9 + i) * 22))
        A.syncRows[i] = row
    end
    A.Refresh()
    return 46 + 13 * 22 + 8
end
function A.Refresh()
    if not A.rows then return end
    local list = A.List()
    for i, row in ipairs(A.rows) do
        local s = list[i]
        row.name = s and s.name
        pcall(function()
            row.load:SetText(s and tostring(s.name) or "")
            for _, b in ipairs({ row.load, row.preview, row.del }) do if s then b:Show() else b:Hide() end end
        end)
    end
    pcall(function() A.undoBtn:SetText(string.format("Undo last load (%.0f)", #cdb().backups)) end)
    local src = M() and M().SyncSources() or {}
    for i, row in ipairs(A.syncRows or {}) do
        local x = src[i]
        row.guid = x and x.guid
        pcall(function()
            row.b:SetText(x and ("Copy from " .. tostring(x.name)) or "")
            if x then row.b:Show() else row.b:Hide() end
        end)
    end
    if A.note then pcall(function() A.note:SetText(#list == 0 and "No sets yet: type a name and save your bars." or "") end) end
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        A.frame = f
        f:RegisterEvent("PLAYER_LOGIN")
        f:SetScript("OnEvent", function(_, e, a1)
            if e == "PLAYER_LOGIN" then
                pcall(A.RegisterTools)
                local r = rules()
                if (r and next(r)) or A.Opt("logout") or (cdb().last) then A.Arm() end
                return
            end
            pcall(A.OnEvent, e, a1)
        end)
    end)
end
return A
