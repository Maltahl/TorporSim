-- TorporSim: Gear Sets page (Gear tab): named sets saved per spec. You pick an item per slot on the Gear Planner's paper doll, then Save it
-- here as a set; Load puts a set back on the planner. Item tooltips compare against your sets for the spec you play.
-- Pattern after OneForAll's gear sets; no OneForAll code, art or text. Saved per character in TorporSimCharDB.gearSets = { {name, spec, items} }.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local G = {}
ns.GearSets = G

function G.All()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.gearSets) ~= "table" then c.gearSets = {} end
    return c.gearSets
end
local function spec() return ns.Level and ns.Level.SpecName and ns.Level.SpecName() or "?" end
function G.ForSpec(s)
    local out = {}
    for _, set in ipairs(G.All()) do if not s or set.spec == s then out[#out + 1] = set end end
    return out
end
-- F247: the name of the first saved set (any spec: off-spec and backup sets too) that holds item id, else nil
function G.SetOf(id)
    if not id then return nil end
    for _, set in ipairs(G.All()) do
        for _, v in pairs(type(set.items) == "table" and set.items or {}) do if v == id then return set.name end end
    end
end
-- what the paper doll shows now: worn items with the planned ones on top
function G.FromPlanner()
    local P, items = ns.Planner, {}
    for _, inv in ipairs(ns.Level.PAPERDOLL) do items[inv] = (P.SlotItem(inv)) end
    return items
end
-- a new set of the planner for the current spec: "<Spec> set N"
function G.Save()
    if ns.Level.PlanTarget() then return ns.Level.Real(G.Save) end
    local s, n = spec(), #G.ForSpec(spec()) + 1
    local set = { name = string.format(L["%s set %d"], s, n), spec = s, items = G.FromPlanner() }
    table.insert(G.All(), set)
    return set
end
-- a name you type, kept per character; empty = "<Spec> set N" (N = its place among the spec's sets)
function G.Rename(set, text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then
        local n = 1
        for i, x in ipairs(G.ForSpec(set.spec)) do if x == set then n = i end end
        text = string.format(L["%s set %d"], set.spec, n)
    end
    set.name = text
end
function G.Update(set) if ns.Level.PlanTarget() then return end set.items = G.FromPlanner() end -- never the alt's planned items
function G.Delete(set) for i, x in ipairs(G.All()) do if x == set then table.remove(G.All(), i); return end end end
-- put a set on the planner (slots where it matches what you wear stay unplanned)
function G.Load(set)
    if ns.Level.PlanTarget() then return end -- the planner shows an alt: never write into its plan
    local P = ns.Planner
    local plan = P.Plan()
    for k in pairs(plan) do plan[k] = nil end
    for inv, id in pairs(set.items or {}) do if P.Worn(inv) ~= id then plan[inv] = id end end
end

local function scoreOf(id, slot)
    local LV = ns.Level
    local rec = id and LV.DB()[id]
    return rec and LV.Score(rec.stats, slot or rec.slot, LV.Weights()) * LV.Mult(rec.kind) or nil -- weapon multipliers as the suggestions
end
G.ScoreOf = scoreOf
-- "Set Enhancement set 1: +4.2 over <item>" / "In set Enhancement set 1": the first of your current spec's sets with a different item in that slot
function G.TooltipLine(id)
    local sets = G.ForSpec(spec())
    if #sets == 0 or not ns.Planner then return nil end
    local targets = ns.Planner.TargetsOf(id)
    for _, set in ipairs(sets) do
        for _, inv in ipairs(targets) do
            local have = set.items and set.items[inv]
            if have == id then return string.format(L["In gear set %s"], set.name) end
        end
    end
    local set, inv = sets[1], targets[1]
    local have = inv and set.items and set.items[inv]
    local a, b = scoreOf(id), scoreOf(have)
    if not (a and b) then return nil end
    local name = ns.Compat and ns.Compat.ItemInfo(have) or ("item " .. have)
    return string.format(L["Gear set %s: %+.1f vs %s"], set.name, a - b, name)
end

---------------------------------------------------------------- F083: swaps, automatic sets, trinket queue, backup weapons, outfit swap
-- Everything that puts an item on is queued while in combat, dead, casting or holding an item, and runs after (the last request wins).
-- Equipping stays on C_Item.EquipItemByName out of combat; in combat only weapons may move, through the secure /equipslot macro text
-- (CombatMacro) that a set button carries with a hardware click. State per character in TorporSimCharDB.gearSwap, the put-back
-- record per account in TorporSimDB.restore_plan so a relog still returns the gear.
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c, d = pcall(f, ...); if ok then return a, b, c, d end end
local function charKey() return ns.CharKey and ns.CharKey() or ((pc(_G.UnitName, "player") or "?") .. "-" .. (pc(_G.GetRealmName) or "?")) end
local function idOfLink(l) return type(l) == "string" and tonumber(l:match("item:(%d+)")) or nil end
local function wornId(slot) return idOfLink(pc(_G.GetInventoryItemLink, "player", slot)) end
local function inCombat() local v = pc(_G.InCombatLockdown); return v and true or false end
local function twoHand(id) return id and select(4, pc(_G.GetItemInfoInstant, id)) == "INVTYPE_2HWEAPON" end

function G.Cfg()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.gearSwap) ~= "table" then c.gearSwap = {} end
    local g = c.gearSwap
    if g.on == nil then g.on = false end
    if g.backupSet == nil then g.backupSet = false end -- off by default
    for _, k in ipairs({ "auto", "slotQueue", "outfit" }) do if type(g[k]) ~= "table" then g[k] = {} end end
    return g
end

-- the record of what to return to: { items = { [slot] = id | false }, from = { situation } }; account wide
function G.Record()
    local d = _G.TorporSimDB
    return type(d) == "table" and type(d.restore_plan) == "table" and d.restore_plan[charKey()] or nil
end
local function setRecord(r)
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.restore_plan) ~= "table" then d.restore_plan = {} end
    local key = charKey()
    if r then
        r.at = (_G.time or os.time)()
        while true do -- at most 50 characters: the oldest other record goes
            local n, oldest, ok = 0, nil, nil
            for k, v in pairs(d.restore_plan) do
                n = n + 1
                local at = type(v) == "table" and v.at or 0
                if k ~= key and (not oldest or at < oldest) then oldest, ok = at, k end
            end
            if n >= 50 and not d.restore_plan[key] and ok then d.restore_plan[ok] = nil else break end
        end
    end
    d.restore_plan[key] = r
end

local function busy(env)
    if inCombat() then return true end
    local function f(k, fn) local v = env and env[k]; if v == nil then v = pc(fn) end return v and true or false end
    return f("dead", _G.UnitIsDeadOrGhost) or f("casting", _G.UnitCastingInfo) or f("cursor", _G.CursorHasItem)
end
-- 1 s, 2 s, 3 s, then every 20 s, never given up
function G.RetryDelay(n) return n <= 3 and n or 20 end

-- a slot the player picked by hand while an automatic set is on: kept on return and never re-recorded or overwritten by the situation
local function markHand(items)
    local rec = G.Record()
    if not rec then return end
    rec.hand = type(rec.hand) == "table" and rec.hand or {}
    for slot, id in pairs(items) do if id then rec.hand[slot] = true end end
    setRecord(rec)
end
G.pending, G.picks = nil, {}
local watch -- defined with G.Enable: the events that run what waits for the fight to end (also when the automatic sets are off)
-- the equip is asynchronous (worn state changes on a later event): every decision comes from the target set, never from worn state after a send
local function sendItems(items)
    local slots = {}
    for slot, id in pairs(items) do if id then slots[#slots + 1] = slot end end
    table.sort(slots) -- main hand before off hand
    for _, slot in ipairs(slots) do
        if wornId(slot) ~= items[slot] and not (slot == 17 and twoHand(items[16] or wornId(16))) then
            local ce = _G.C_Item
            if ce and ce.EquipItemByName then pcall(ce.EquipItemByName, items[slot], slot) end
        end
    end
end
-- items = { [slot] = id }; opts.hand = a hand pick (drops the put-back record), opts.auto = situation. -> "now" | "queued"
function G.Equip(items, opts, env)
    opts = opts or {}
    if opts.hand then markHand(items) end
    if busy(env) then
        local copy = {}
        for k, v in pairs(items) do copy[k] = v end
        G.pending = { items = copy, opts = opts }; watch(); return "queued"
    end
    sendItems(items)
    return "now"
end
-- a pick for one trinket (or any) slot; in combat it waits, picking it again cancels
function G.PickTrinket(slot, id, env)
    if busy(env) then
        if G.picks[slot] == id then G.picks[slot] = nil; return "cancelled" end
        G.picks[slot] = id; markHand({ [slot] = id }); watch(); return "queued"
    end
    sendItems({ [slot] = id }); markHand({ [slot] = id })
    return "now"
end

-- what the player is in now, by priority: mounted > drinking > form > dungeon/raid/pvp > resting (a taxi is not mounted)
function G.Situation(env)
    env = env or {}
    local function f(k, fn) local v = env[k]; if v == nil then v = pc(fn) end return v end
    local function inst()
        if env.dungeon or env.raid or env.pvp then return (env.dungeon and "dungeon") or (env.raid and "raid") or "pvp" end
        local inI, t = pc(_G.IsInInstance)
        if inI then return t == "raid" and "raid" or t == "pvp" and "pvp" or "dungeon" end
    end
    if f("mounted", _G.IsMounted) and not f("taxi", _G.UnitOnTaxi) then return "mounted" end
    if env.drinking then return "drinking" end
    if env.form then return "form" end
    local i = inst()
    if i then return i end
    if f("resting", _G.IsResting) then return "resting" end
end
local function autoItems(v)
    if type(v) == "table" then return v end
    for _, set in ipairs(G.All()) do if set.name == v then return set.items end end
end
local function unequipToBags(slot)
    if pc(_G.PickupInventoryItem, slot) then pc(_G.PutItemInBackpack) end
end
-- one situational step: put the situation's set on (saving what to return to), or return the saved gear when it ended
function G.AutoStep(env)
    local cfg = G.Cfg()
    local rec = G.Record()
    if not cfg.on and not rec then return "off" end
    if busy(env) then return "held" end
    -- switched off: the gear still goes back first, then nothing is left owed
    local sit = cfg.on and G.Situation(env) or nil
    local want = sit and autoItems(cfg.auto[sit])
    if want then
        local hand = rec and rec.hand or {}
        local w2 = {}
        for slot, id in pairs(want) do if not hand[slot] then w2[slot] = id end end
        want = w2
        if not rec then
            rec = { items = {} }
        end
        -- every slot this step touches and the record lacks: the worn item now (an earlier step's slots keep their first record)
        local changed = false
        for slot in pairs(want) do if rec.items[slot] == nil then rec.items[slot] = wornId(slot) or false; changed = true end end
        -- a two-hander pushes the off hand to the bags: remember the shield to put it back
        if twoHand(want[16]) and rec.items[17] == nil then rec.items[17] = wornId(17) or false; changed = true end
        if changed or not G.Record() then setRecord(rec) end
        sendItems(want)
        return "on"
    end
    if rec then
        local slots = {}
        for slot in pairs(rec.items) do slots[#slots + 1] = slot end
        table.sort(slots)
        -- the whole put-back goes as one table: the equip is async, so a shield must be judged by the target main hand, not by the worn one
        local back = {}
        for _, slot in ipairs(slots) do
            local id = rec.items[slot]
            if rec.hand and rec.hand[slot] then -- picked by hand: stays
            elseif id then back[slot] = id elseif wornId(slot) then unequipToBags(slot) end
        end
        sendItems(back)
        setRecord(nil)
        return "returned"
    end
end

-- run what was deferred: the situation first, then the one request asked for in combat (it wins), then trinket picks
function G.Flush(env)
    if busy(env) then return false end
    G.AutoStep(env)
    local p = G.pending
    G.pending = nil
    if p then sendItems(p.items) end
    for slot, id in pairs(G.picks) do G.picks[slot] = nil; sendItems({ [slot] = id }) end
    return true
end

-- trinket queue: per slot an ordered list, best first. -> { swaps = { { slot, id } }, wake = seconds to the next one that gets ready }
local function lookup(env, k, id, dflt)
    local v = env[k]
    if type(v) == "function" then return v(id) end
    if type(v) == "table" then local x = v[id]; if x == nil then return dflt end return x end
    return dflt
end
function G.TrinketPass(env)
    env = env or {}
    local out = { swaps = {} }
    if busy(env) then out.held = true; return out end
    local cfg = G.Cfg()
    for _, slot in ipairs({ 13, 14 }) do
        local q = cfg.slotQueue[slot]
        local cur, other = wornId(slot), wornId(slot == 13 and 14 or 13)
        local inQ = false
        for _, id in ipairs(q or {}) do if id == cur then inQ = true end end
        if q and #q > 0 and inQ and not lookup(env, "buff", cur, false) then
            for _, id in ipairs(q) do
                local avail = id == cur or (id ~= other and lookup(env, "bags", id, false))
                local cd = lookup(env, "cd", id, 0)
                if avail and cd then
                    if cd <= 30 then
                        if id ~= cur then sendItems({ [slot] = id }); out.swaps[#out.swaps + 1] = { slot, id } end
                        break
                    end
                    out.wake = math.min(out.wake or math.huge, cd - 30)
                end
            end
        end
    end
    return out
end
-- the use action of a worn trinket's button: none for an empty slot (a secure action on an empty slot errors)
function G.TrinketButton(slot)
    local id = wornId(slot)
    return id and { type = "item", item = "item:" .. id } or nil
end

-- the in-combat part of a set: weapon slots only, by cached item name (an uncached name is left out)
function G.CombatMacro(items)
    local lines = {}
    for _, slot in ipairs({ 16, 17, 18 }) do
        local id = items[slot]
        local name = id and pc(_G.GetItemInfo, id)
        if type(name) == "string" and name ~= "" then lines[#lines + 1] = string.format("/equipslot [combat] %d %s", slot, name) end
    end
    return table.concat(lines, "\n")
end

-- backup weapon set: worn is "2h" or "1h+oh" (or "always": hunters and warriors keep their best pair of either style)
-- own = { { id =, loc = invType, score = } }. -> { style, items = { [16], [17] }, score } | nil
local OFFHAND = { INVTYPE_SHIELD = true, INVTYPE_HOLDABLE = true, INVTYPE_WEAPONOFFHAND = true }
local MAINHAND = { INVTYPE_WEAPON = true, INVTYPE_WEAPONMAINHAND = true }
function G.BackupPick(own, worn)
    local two, main, off
    for _, w in ipairs(own or {}) do
        local function better(cur) return not cur or w.score > cur.score end
        if w.loc == "INVTYPE_2HWEAPON" then if better(two) then two = w end
        elseif MAINHAND[w.loc] and better(main) then main = w end
        if OFFHAND[w.loc] and better(off) then off = w end
    end
    local a = two and { style = "2h", items = { [16] = two.id }, score = two.score }
    local b = main and off and { style = "1h+oh", items = { [16] = main.id, [17] = off.id }, score = main.score + off.score }
    if worn == "2h" then return b elseif worn == "1h+oh" then return a end
    if a and b then return a.score >= b.score and a or b end
    return a or b
end
-- a banner line when the backup set beats what is worn (off unless gear.backupSet is on)
function G.BackupBanner(wornScore, backupScore)
    if not G.Cfg().backupSet or not (wornScore and backupScore) or backupScore <= wornScore then return nil end
    return string.format(L["Your backup weapons beat the worn ones by %.1f"], backupScore - wornScore)
end
-- kept as a gear set, so the bag mark shows it and Sell/Butler never sell it (F247 SetOf); one set, replaced when a better pair turns up
function G.SaveBackup(b)
    if not (G.Cfg().backupSet and b) then return nil end
    local name, items = L["Backup weapons"], {}
    for k, v in pairs(b.items) do items[k] = v end
    for _, set in ipairs(G.All()) do if set.name == name then set.items = items; return set end end
    local set = { name = name, spec = spec(), items = items }
    table.insert(G.All(), set)
    return set
end

-- one click: main outfit <-> off-spec outfit (cfg.outfit = { main = set name, off = set name }); the shield comes back with the main set
local function setNamed(name) for _, set in ipairs(G.All()) do if set.name == name then return set end end end
function G.OutfitSwap(env)
    local o = G.Cfg().outfit
    local main, off = setNamed(o.main), setNamed(o.off)
    if not (main and off) then return nil end
    local onOff = true
    for slot, id in pairs(off.items or {}) do if wornId(slot) ~= id then onOff = false end end
    local target = onOff and main or off
    G.Equip(target.items or {}, { hand = true }, env)
    return target.name
end

-- per-set helm and cloak look: the globals are probes (not in the ledger), so only used when present
function G.Look(look)
    local did = false
    if type(look) ~= "table" then return false end
    if look.helm ~= nil and type(_G.ShowHelm) == "function" then pcall(_G.ShowHelm, look.helm and true or false); did = true end
    if look.cloak ~= nil and type(_G.ShowCloak) == "function" then pcall(_G.ShowCloak, look.cloak and true or false); did = true end
    return did
end
function G.Probe() return { helm = type(_G.ShowHelm) == "function", cloak = type(_G.ShowCloak) == "function", equipSet = type(_G.C_EquipmentSet) == "table" } end

-- events only while on or while a request waits for the fight to end; bursts coalesce to one pass
local ev, dirty, tries, chain = nil, false, 0, 0 -- chain: generation of the live retry timer (0 = none)
-- one pass after an event; a held pass retries 1, 2, 3 s, then every 20 s (one chain at a time, never given up while something is owed)
function G.EventPass()
    dirty = false
    if not G.Cfg().on and not G.Record() and not G.pending and not next(G.picks) then return end
    if G.Flush() then tries, chain, G.retrying = 0, chain + 1, false; return end -- done: a timer still out is stale now
    if (G.Record() or G.pending or next(G.picks)) and not G.retrying then
        G.retrying, tries, chain = true, tries + 1, chain + 1
        local mine = chain
        local after = _G.C_Timer and _G.C_Timer.After
        if after then after(G.RetryDelay(tries), function() if mine ~= chain then return end G.retrying = false; G.EventPass() end) else G.retrying = false end
    end
end
function watch()
    if ev or type(_G.CreateFrame) ~= "function" then return end
    ev = _G.CreateFrame("Frame")
    for _, e in ipairs({ "PLAYER_REGEN_ENABLED", "PLAYER_MOUNT_DISPLAY_CHANGED", "PLAYER_UPDATE_RESTING", "ZONE_CHANGED_NEW_AREA", "PLAYER_ALIVE", "PLAYER_UNGHOST" }) do pcall(ev.RegisterEvent, ev, e) end
    ev:SetScript("OnEvent", function()
        if dirty then return end
        dirty = true
        local run = G.EventPass
        if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(0, run) else run() end
    end)
end
function G.Enable(on)
    G.Cfg().on = on and true or false
    if not on then pcall(G.EventPass) end -- a held return keeps retrying
    if on then watch() end
end

---------------------------------------------------------------- page
function G.Model(st)
    if ns.Level.PlanTarget() then return ns.Level.Real(G.Model, st) end
    local T, LV, own = ns.Theme, ns.Level, ns.OwnedItems and ns.OwnedItems() or {}
    local cur = spec()
    local m = { chips = { { string.format(L["%s sets"], cur), not st.all, function() st.all = nil end }, { L["All specs"], st.all, function() st.all = true end } },
        left = {}, right = {} }
    local list = G.ForSpec(not st.all and cur or nil)
    local sel
    for _, set in ipairs(list) do if st.sel == set then sel = set end end
    sel = sel or list[1]
    st.sel = sel
    for i, set in ipairs(list) do -- the selected set's name is an edit box: type, Enter saves
        m.left[#m.left + 1] = { name = set.name, sub = set.spec, selected = sel == set, fn = function() st.sel = set end, nameW = 150, ind = i,
            edit = sel == set and function(text) G.Rename(set, text) end or nil, focus = sel == set and st.fresh == set or nil }
    end
    st.fresh = nil
    local saveBtn = { L["Save the planner"], function() st.sel = G.Save(); st.fresh = st.sel end, L["Save what the Gear Planner shows as a new set for this spec, then type its name"] }
    if not sel then
        m.btns = { saveBtn }
        m.title = L["Gear Sets"]
        m.empty = L["No sets yet: pick items on the Gear Planner, then Save the planner here"]
        return m
    end
    m.title = sel.name
    local n, have = 0, 0
    for _, id in pairs(sel.items or {}) do n = n + 1; if own[id] then have = have + 1 end end
    m.lines = { sel.spec, string.format(L["%d / %d items owned"], have, n) }
    local fr = G.Fish.ReadoutText()
    if fr then m.lines[#m.lines + 1] = fr end
    m.bar = n > 0 and { have, n } or nil
    local o = G.Cfg().outfit
    local role = o.main == sel.name and "main" or o.off == sel.name and "off" or nil
    -- right to left: the first is nearest the edge. The row holds 7
    m.btns = { { L["Equip"], function() G.Equip(sel.items or {}, { hand = true }) end, L["Put this set on now; in combat it waits and goes on after the fight"] },
        { L["Load"], function() G.Load(sel); if ns.UI and ns.UI.Open then ns.UI.Open("level") end end, L["Put this set on the Gear Planner"] },
        { L["Swap outfit"], function() G.OutfitSwap() end, L["Main and off-spec outfit, one click; the shield comes back. Queued in combat"] },
        { role == "main" and L["Outfit: main"] or role == "off" and L["Outfit: off-spec"] or L["Outfit: none"],
            function() if role == "main" then o.main, o.off = nil, sel.name elseif role == "off" then o.off = nil else o.main = sel.name end end,
            L["Click to make this set the main outfit, then the off-spec one, then neither"] },
        saveBtn,
        { L["Update"], function() G.Update(sel) end, L["Replace this set with what the Gear Planner shows"] },
        { L["Delete"], function() G.Delete(sel); st.sel = nil end },
        { G.Fish.GearSet() == sel and L["Not for fishing"] or L["Fishing set"], function() G.Fish.SetGearSet(G.Fish.GearSet() == sel and "" or sel.name) end,
            L["The one-key fishing button puts this set on first (one click per step)"] } }
    for _, inv in ipairs(LV.PAPERDOLL) do
        local id = sel.items and sel.items[inv]
        if id then
            local worn = ns.Planner.Worn(inv)
            local d = worn ~= id and scoreOf(id) and scoreOf(worn) and (scoreOf(id) - scoreOf(worn)) or nil
            m.right[#m.right + 1] = { itemId = id, nameW = 190, sub = LV.SlotName(inv) .. (own[id] and "" or (" · " .. T.Hex("muted", L["not owned"]))),
                val = worn == id and T.Hex("green", L["worn"]) or (d and T.Hex(d >= 0 and "green" or "red", string.format("%+.1f", d)) or "") }
        end
    end
    return m
end

---------------------------------------------------------------- F271 one-key fishing (spec naowh-fishing sec 4, farmer feature 27)
-- One key (or /click TorporSimFishButton) = one secure button. Each click is ONE protected step (hardware click per protected action):
-- gear (equip the fishing set or best pole), lure (apply to the main hand), cast; while the line is out the same key interacts with the
-- bobber (soft interact). The addon never casts, equips or uses an item without a click. Attributes change out of combat only.
-- Temporary client settings go through C_CVar.SetTempCVar, are recorded first and removed on channel stop / loot close / login.
local Fish = {}
G.Fish = Fish
local function pc(f, ...) local ok, a, b, c, d, e, f2, g, h = pcall(f, ...); if ok then return a, b, c, d, e, f2, g, h end end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function setting(k) return ns.Settings and ns.Settings.Get and ns.Settings.Get(k) end
local function now() local f = _G.GetTime; return type(f) == "function" and tonumber(f()) or 0 end
local BTN = "TorporSimFishButton"
local BOBBER = 35591 -- every fishing bobber shares this game object id (accepted limitation: another player's bobber can be the soft target)
local SETTLE = 1.5 -- seconds for a lure's temporary enchant to show
-- ponytail: ids and bonus/required skill are the Classic seed; the Forever DB2 read (naowh-loot-data.json fishing.lures, 9 lures incl. Camper's Lure +60 and "Secret" Bait +25) replaces them
Fish.LURES = { { id = 6533, bonus = 100, req = 100 }, { id = 7307, bonus = 75, req = 100 }, { id = 6532, bonus = 75, req = 100 },
    { id = 6530, bonus = 50, req = 50 }, { id = 6529, bonus = 25, req = 0 } }
Fish.POLES = { 19970, 19022, 12225, 6367, 6365, 6256 } -- best first (Arcanite, Nat Pagle's, Blump, Big Iron, Strong, plain)
Fish.RANKS = { 1240983, 1240970, 1240959, 1240948, 18248, 7732, 7731, 7620 } -- known-rank probe order; the first one the player knows is cast
local TEMP_SOFT = { SoftTargetInteract = "3", SoftTargetInteractRange = "20", SoftTargetInteractArc = "2" }
local TEMP_SOUND = { Sound_SFXVolume = "1", Sound_MusicVolume = "0", Sound_AmbienceVolume = "0" }

local function fdb() -- account list of CVars we set temporarily: survives a /reload mid-cast
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.fish) ~= "table" then d.fish = {} end
    if type(d.fish.tempCVars) ~= "table" then d.fish.tempCVars = {} end
    return d.fish
end
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local c = _G.TorporSimCharDB
    if type(c.fish) ~= "table" then c.fish = {} end
    if type(c.fish.putBack) ~= "table" then c.fish.putBack = {} end
    return c.fish
end
function Fish.Reset() Fish.st = { misses = {}, benched = {} } end
Fish.Reset()

local function idOf(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end
local function worn(slot) local f = _G.GetInventoryItemID; return type(f) == "function" and pc(f, "player", slot) or nil end
local function have(id)
    local C = _G.C_Item
    local n = C and C.GetItemCount and pc(C.GetItemCount, id) or (_G.GetItemCount and pc(_G.GetItemCount, id))
    return tonumber(n) or 0
end
local function isPole(id) for _, p in ipairs(Fish.POLES) do if p == id then return true end end return false end

-- skill + gear modifier: the 4th profession slot is Fishing
function Fish.Skill()
    if not _G.GetProfessions then return nil end
    local idx = select(4, pc(_G.GetProfessions))
    if not idx or not _G.GetProfessionInfo then return nil end
    local name, _, rank, _, _, _, _, mod = pc(_G.GetProfessionInfo, idx)
    if not name then return nil end
    return tonumber(rank) or 0, tonumber(mod) or 0
end
local function lured()
    local C = _G.C_Item
    local f = C and C.GetWeaponEnchantInfo or _G.GetWeaponEnchantInfo
    return f and pc(f) and true or false
end
function Fish.LureInfo(id) for _, l in ipairs(Fish.LURES) do if l.id == id then return l end end end
-- the lure with the biggest bonus that the skill allows, is in the bags, and is not benched
function Fish.BestLure(skill, bag)
    local best
    for _, l in ipairs(Fish.LURES) do
        if (bag[l.id] or 0) > 0 and (skill or 0) >= l.req and not Fish.st.benched[l.id] and (not best or l.bonus > best.bonus) then best = l end
    end
    return best
end
local function bagLures()
    local out = {}
    for _, l in ipairs(Fish.LURES) do local n = have(l.id); if n > 0 then out[l.id] = n end end
    return out
end
function Fish.LastLure() return Fish.st.lastLure end

-- skill readout: Fishing 120 +15 gear +100 lure = 235 (%.0f: Forever numbers can pass 2^31)
function Fish.Readout()
    local skill, mod = Fish.Skill()
    if not skill then return nil end
    local lure = 0
    if lured() and Fish.st.lure then local l = Fish.LureInfo(Fish.st.lure); lure = l and l.bonus or 0 end
    return { skill = skill, gear = mod, lure = lure, total = skill + mod + lure }
end
function Fish.ReadoutText()
    local r = Fish.Readout()
    if not r then return nil end
    local t = string.format(L["Fishing %.0f +%.0f gear"], r.skill, r.gear)
    if r.lure > 0 then t = t .. string.format(L[" +%.0f lure"], r.lure) end
    return t .. string.format(" = %.0f", r.total)
end

-- the fishing gear set (one of our gear sets, by name); empty = best pole only
function Fish.SetGearSet(name) cdb().gearSet = (name ~= "" and name) or nil end
function Fish.GearSet()
    local n = cdb().gearSet
    for _, set in ipairs(G.All()) do if set.name == n then return set end end
end
local function gearOn()
    local set = Fish.GearSet()
    if set and type(set.items) == "table" then -- only the slots the gear macro acts on: owned (or worn) items; slot 16 is the pole check below
        for slot, id in pairs(set.items) do
            if slot ~= 16 and (have(id) > 0 or worn(slot) == id) and worn(slot) ~= id then return false end
        end
    end
    return isPole(worn(16))
end
local function gearMacro()
    local set, lines = Fish.GearSet(), {}
    if set and type(set.items) == "table" then
        for slot, id in pairs(set.items) do
            if slot ~= 16 and (have(id) > 0 or worn(slot) == id) then lines[#lines + 1] = string.format("/equipslot %.0f item:%.0f", slot, id) end
        end
        table.sort(lines)
    end
    if not isPole(worn(16)) then -- slot 16 always takes a pole: the set's own when it is one, else the best owned
        local pole
        local want = set and set.items and set.items[16]
        if want and isPole(want) and have(want) > 0 then pole = want end
        for _, p in ipairs(Fish.POLES) do if not pole and have(p) > 0 then pole = p end end
        if pole then table.insert(lines, 1, string.format("/equipslot 16 item:%.0f", pole)) end
    end
    if #lines == 0 then return nil end
    local m = table.concat(lines, "\n")
    while #m > 255 and #lines > 1 do table.remove(lines); m = table.concat(lines, "\n") end -- a macro is 255 characters
    return m, lines
end

-- what the swap replaces (main and off hand, plus the set's slots): noted once, survives logout
function Fish.Note(slot, link)
    local pb = cdb().putBack
    if pb[slot] == nil and link then pb[slot] = link end
end
function Fish.PutBackList()
    local pb, out = cdb().putBack, {}
    for slot, link in pairs(pb) do
        if worn(slot) == idOf(link) then pb[slot] = nil else out[slot] = link end
    end
    return out
end
local function noteReplaced(macroLines)
    for _, line in ipairs(macroLines or {}) do
        local slot = tonumber(line:match("equipslot (%d+)"))
        local cur = slot and worn(slot)
        if slot and cur and not isPole(cur) then Fish.Note(slot, "item:" .. cur) end
        if slot == 16 and not cur and worn(17) then Fish.Note(17, "item:" .. worn(17)) end
    end
end
local function putBackMacro()
    local lines = {}
    for slot, link in pairs(Fish.PutBackList()) do lines[#lines + 1] = string.format("/equipslot %.0f %s", slot, link) end
    table.sort(lines)
    return #lines > 0 and table.concat(lines, "\n") or nil
end

-- the next step for the key, without changing anything: -> step, attributes | nil, why
function Fish.Plan()
    if inCombat() then return nil, "combat" end
    local st = Fish.st
    if st.channel then return nil, "channel" end
    if st.restore then
        local m = putBackMacro()
        if m then return "putback", { type = "macro", macrotext = m } end
    end
    if not gearOn() then
        if st.requested then return nil, "asked" end
        local m = gearMacro()
        if not m then return nil, "no pole" end
        return "gear", { type = "macro", macrotext = m }
    end
    local isLured = lured()
    if not isLured and not setting("fishNoLure") then
        local waiting = st.pending and (now() - (st.lureAt or 0)) < SETTLE
        if waiting then return nil, "settling" end
        local skill = Fish.Skill()
        local lure = Fish.BestLure(skill, bagLures())
        if lure then return "lure", { type = "macro", macrotext = string.format("/use item:%.0f\n/use 16", lure.id), lure = lure.id } end
    end
    for _, id in ipairs(Fish.RANKS) do
        if _G.IsPlayerSpell and pc(_G.IsPlayerSpell, id) then
            local sp = _G.C_Spell
            local name = sp and sp.GetSpellInfo and pc(sp.GetSpellInfo, id)
            if type(name) == "table" then name = name.name end
            return "cast", { type = "spell", spell = name or id }
        end
    end
    return "cast", { type = "spell", spell = Fish.RANKS[#Fish.RANKS] }
end

local function settleLure() -- a lure that never showed by the following press is one miss; three in a row bench it until reload
    local st = Fish.st
    if not st.pending then return end
    if lured() then st.misses[st.pending] = nil; st.pending = nil; return end
    if (now() - (st.lureAt or 0)) >= SETTLE then
        local id = st.pending
        st.misses[id] = (st.misses[id] or 0) + 1
        if st.misses[id] >= 3 then st.benched[id] = true end
        st.pending = nil
    end
end

-- PreClick of the secure button: choose this press's step and set its attributes (nothing in combat)
function Fish.PreClick(b)
    if inCombat() then return nil end
    for _, k in ipairs({ "type", "macrotext", "spell", "item" }) do b:SetAttribute(k, nil) end
    settleLure()
    local step, a = Fish.Plan()
    local st = Fish.st
    if not step then return nil end
    for k, v in pairs(a) do if k ~= "lure" then b:SetAttribute(k, v) end end
    if step == "gear" then
        st.requested = true
        local _, lines = gearMacro(); noteReplaced(lines)
    elseif step == "putback" then st.restore = nil; st.requested = nil
    elseif step == "lure" then st.pending, st.lureAt, st.lure, st.lastLure = a.lure, now(), a.lure, a.lure end
    return step
end

-- PostClick: empty the button again (out of combat only; in combat the attributes are protected). Between clicks it does nothing,
-- so a lockdown that starts while the key is bound finds an empty button and nothing is changed at PLAYER_REGEN_DISABLED.
function Fish.PostClick(b)
    if inCombat() then return end
    for _, k in ipairs({ "type", "macrotext", "spell", "item" }) do pc(b.SetAttribute, b, k, nil) end
end

-- soft interact target is a bobber: the key becomes "interact" (reel in); any other target leaves the key on the button
function Fish.IsBobber()
    local g = _G.UnitGUID and pc(_G.UnitGUID, "softinteract")
    if type(g) ~= "string" or (_G.issecretvalue and _G.issecretvalue(g)) then return false end
    local kind, _, _, _, _, id = g:match("^(%a+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)")
    return kind == "GameObject" and tonumber(id) == BOBBER
end
function Fish.Reel()
    local st = Fish.st
    if not (st.channel and Fish.key and not inCombat()) then return false end
    local owner = Fish.btn
    if Fish.IsBobber() then
        if _G.SetOverrideBinding then pc(_G.SetOverrideBinding, owner, false, Fish.key, "INTERACTTARGET") end
        st.reeling = true
        return true
    end
    if st.reeling and _G.SetOverrideBindingClick then pc(_G.SetOverrideBindingClick, owner, false, Fish.key, BTN) end
    st.reeling = nil
    return false
end

-- the key goes to the secure button as an override binding (out of combat); "" clears it
function Fish.Config(key)
    if inCombat() then return false end
    local owner = Fish.Button()
    if Fish.key and Fish.key ~= key and _G.SetOverrideBinding then pc(_G.SetOverrideBinding, owner, false, Fish.key, nil) end
    Fish.key = (key and key ~= "") and key or nil
    if Fish.key and _G.SetOverrideBindingClick then pc(_G.SetOverrideBindingClick, owner, false, Fish.key, BTN) end
    return true
end
function Fish.Button()
    if Fish.btn then return Fish.btn end
    if type(_G.CreateFrame) ~= "function" then return nil end
    local ok, b = pcall(_G.CreateFrame, "Button", BTN, _G.UIParent, "SecureActionButtonTemplate")
    if not (ok and type(b) == "table") then return nil end
    pcall(b.RegisterForClicks, b, "AnyDown", "AnyUp")
    pcall(b.SetScript, b, "PreClick", function(self) pcall(Fish.PreClick, self) end)
    pcall(b.SetScript, b, "PostClick", function(self) pcall(Fish.PostClick, self) end)
    Fish.btn = b
    return b
end

---------------------------------------------------------------- temporary client settings (the channel only)
local function setTemp(name, value)
    local list = fdb().tempCVars
    local known = false
    for _, n in ipairs(list) do if n == name then known = true end end
    if not known then list[#list + 1] = name end -- recorded before it is set
    local C = _G.C_CVar
    if C and C.SetTempCVar then pc(C.SetTempCVar, name, value) end
end
local function removeTemp(only)
    local list, keep = fdb().tempCVars, {}
    local C = _G.C_CVar
    for _, n in ipairs(list) do
        if only == nil or only[n] then if C and C.RemoveTempCVar then pc(C.RemoveTempCVar, n) end else keep[#keep + 1] = n end
    end
    fdb().tempCVars = keep
end
function Fish.Cleanup() removeTemp(nil) end
local function gamepad() local CP = ns.Compat; return CP and CP.GamepadStyle and CP.GamepadStyle() or false end -- the style, not pad support
function Fish.BeginChannel()
    if not gamepad() then for k, v in pairs(TEMP_SOFT) do setTemp(k, v) end end -- the game sets its own under the gamepad style
    if setting("fishAutoLoot") ~= false then setTemp("autoLootDefault", "1") end
    if setting("fishLoud") then for k, v in pairs(TEMP_SOUND) do setTemp(k, v) end end
end
function Fish.EndChannel()
    local only = {}
    for k in pairs(TEMP_SOFT) do only[k] = true end
    for k in pairs(TEMP_SOUND) do only[k] = true end
    removeTemp(only) -- auto loot stays until the catch's loot window closes
    local T = _G.C_Timer
    if T and T.After then pc(T.After, 3, function() if not Fish.st.channel and not Fish.st.looting then removeTemp(nil) end end) end -- nothing came: 3 s
end

function Fish.OnEvent(e, a1, _, a3)
    local st = Fish.st
    if e == "UNIT_SPELLCAST_CHANNEL_START" and a1 == "player" then
        if not isPole(worn(16)) then return end
        st.channel, st.chanSpell = true, a3 -- the spell id is kept for the probe (does the Fishing channel carry it on Forever?)
        Fish.BeginChannel()
        Fish.Reel()
    elseif e == "UNIT_SPELLCAST_CHANNEL_STOP" and a1 == "player" then
        if not st.channel then return end
        st.channel, st.reeling = nil, nil
        Fish.EndChannel()
        if Fish.key and not inCombat() and _G.SetOverrideBindingClick then pc(_G.SetOverrideBindingClick, Fish.btn, false, Fish.key, BTN) end
    elseif e == "PLAYER_SOFT_INTERACT_CHANGED" then
        Fish.Reel()
    elseif e == "LOOT_OPENED" then
        if st.channel or st.chanEnded then st.looting = true end
    elseif e == "LOOT_CLOSED" then
        st.looting = nil
        removeTemp(nil)
    elseif e == "UNIT_SPELLCAST_INTERRUPTED" and a1 == "player" then
        st.pending = nil -- a cast cut short by moving is not a miss
    elseif (e == "UNIT_SPELLCAST_FAILED" or e == "UNIT_SPELLCAST_FAILED_QUIET") and a1 == "player" then
        if st.pending then
            st.misses[st.pending] = (st.misses[st.pending] or 0) + 1
            if st.misses[st.pending] >= 3 then st.benched[st.pending] = true end
            st.pending = nil
        end
    elseif e == "PLAYER_EQUIPMENT_CHANGED" or e == "BAG_UPDATE_DELAYED" then
        if e == "PLAYER_EQUIPMENT_CHANGED" then
            if a1 == 16 and not isPole(worn(16)) and not st.requested then
                local pb = cdb().putBack
                for k in pairs(pb) do pb[k] = nil end -- the player took the pole off: what they put on is theirs
            end
            if st.requested and gearOn() then st.requested = nil end -- a multi-slot swap sends one event per slot: settle first
        else
            st.requested = nil -- a bag change after the swap allows one more request
        end
    elseif e == "PLAYER_REGEN_DISABLED" then
        -- lockdown is already on here: attributes and bindings are protected, so nothing is touched (PostClick left the button empty)
        if next(cdb().putBack) then st.restore = true end -- the next press out of combat puts weapons back (a click, never by itself)
    elseif e == "PLAYER_REGEN_ENABLED" then
        if Fish.key then Fish.Config(Fish.key) end
    elseif e == "PLAYER_LOGIN" then
        Fish.Cleanup() -- a stale list from a crash or a /reload mid-cast
        local k = setting("fishKey")
        if type(k) == "string" and k ~= "" then Fish.Config(k) end
        pcall(G.RegisterTools)
    end
end

---------------------------------------------------------------- John tools (F300): reads only; casting, equipping and lures are the player's clicks
function G.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) or TL.reg["fish.status"] then return end
    TL.Register("fish.status", { kind = "read", desc = "Fishing skill, gear and lure bonus, and what the one-key fishing button does on the next click",
        returns = "{ skill, gear, lure, total, step, why }", run = function()
            local r = Fish.Readout()
            if not r then return { step = nil, why = "no fishing" } end
            local step, why = Fish.Plan()
            r.step, r.why = step, (not step) and why or nil
            return r
        end })
    TL.Register("fish.lure", { kind = "read", desc = "The best lure in the bags for the current Fishing skill (item id and bonus)",
        returns = "{ id, bonus } | false", run = function()
            local l = Fish.BestLure(Fish.Skill(), bagLures())
            return l and { id = l.id, bonus = l.bonus } or false
        end })
end

if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" then
        for _, ev in ipairs({ "PLAYER_LOGIN", "UNIT_SPELLCAST_CHANNEL_START", "UNIT_SPELLCAST_CHANNEL_STOP", "UNIT_SPELLCAST_INTERRUPTED",
            "UNIT_SPELLCAST_FAILED", "UNIT_SPELLCAST_FAILED_QUIET", "PLAYER_SOFT_INTERACT_CHANGED", "LOOT_OPENED", "LOOT_CLOSED",
            "PLAYER_EQUIPMENT_CHANGED", "BAG_UPDATE_DELAYED", "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do pcall(f.RegisterEvent, f, ev) end
        pcall(f.SetScript, f, "OnEvent", function(_, e, a1, a2, a3) pcall(Fish.OnEvent, e, a1, a2, a3) end)
    end
end

local view
local function build(pane) view = ns.ArmoryView.Split(pane, G.Model, { name = "TorporSimGearSets", leftW = 200, btnRows = 2 }); view:Refresh() end
local U = ns.UI
if U and U.AddTab and ns.ArmoryView then
    U.AddTab("gsets", L["Gear Sets"], build, function() if view then ns.ArmoryView.cur = view; view:Refresh() end end, function() return tostring(#G.ForSpec(spec())) end)
end

---------------------------------------------------------------- John tools (F300): reads, and prepared buttons (one hardware click each, never in combat)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("gear.sets", { kind = "read", desc = "Your saved gear sets (name, spec, item count) and whether auto sets and the backup set are on",
        args = {}, returns = "{ sets = { {name, spec, n} x8 }, auto, backup }",
        run = function()
            local out = {}
            for _, set in ipairs(G.All()) do
                if #out < 8 then local n = 0; for _ in pairs(set.items or {}) do n = n + 1 end out[#out + 1] = { name = set.name, spec = set.spec, n = n } end
            end
            local c = G.Cfg()
            return { sets = out, auto = c.on, backup = c.backupSet }
        end })
    Tools.Register("gear.trinkets", { kind = "read", desc = "The two worn trinkets and how many are queued for each slot",
        args = {}, returns = "{ [13] = { id, queued }, [14] = { id, queued } }",
        run = function()
            local q = G.Cfg().slotQueue
            return { [13] = { id = wornId(13), queued = #(q[13] or {}) }, [14] = { id = wornId(14), queued = #(q[14] or {}) } }
        end })
    Tools.Register("gear.backup", { kind = "read", desc = "The backup weapon set (1H+off-hand vs 2H): on or off and the saved weapons",
        args = {}, returns = "{ on, items = { [16], [17] } }",
        run = function()
            local set = setNamed(L["Backup weapons"])
            return { on = G.Cfg().backupSet, items = set and set.items or nil }
        end })
    Tools.Register("gear.equip_set", { kind = "prepare", desc = "Prepare a button that puts a saved gear set on (the player clicks it; queued in combat)",
        args = { name = { type = "string", req = true, max = 40 } }, returns = "{ prepared = label } | false",
        run = function(a)
            local set = setNamed(a.name)
            if not set then return false end
            return { label = string.format(L["Put on %s"], set.name), click = function() G.Equip(set.items or {}, { hand = true }) end }
        end })
    Tools.Register("gear.outfit_swap", { kind = "prepare", desc = "Prepare a button that swaps between the main and the off-spec outfit (the shield comes back)",
        args = {}, returns = "{ prepared = label } | false",
        run = function()
            local o = G.Cfg().outfit
            if not (setNamed(o.main) and setNamed(o.off)) then return false end
            return { label = L["Swap outfit"], click = function() G.OutfitSwap() end }
        end })
end

return G
