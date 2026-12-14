-- TorporSim: John's loot roll advice (owner 2026-12-09). Beside the default group loot roll frame (Overlay.lua's HookScript("OnShow");
-- additions only: no Blizzard function is replaced and no roll button is touched) John says Need, Need (off-spec), Greed, Disenchant
-- or Pass, with a short reason: your gain in the slot as a share of your gear value (the imported plan's sim weights, "sim"; else the
-- spec's default EP weights, "EP"), BiS / planned / plan rank, your off-spec gear sets, groupmates who want it (guild data), and what
-- the item is worth (vendor, AH after the cut, disenchant mats).
-- Auto rules (Settings, off by default): greed or disenchant on greens that are no upgrade; pass on items you cannot use. Never an
-- auto Need, never a BoP item (so no confirm popup is ever answered for you), never an item your plan lists or a groupmate wants.
-- RollOnLoot is not protected: calling it from START_LOOT_ROLL raises no blocked-action popup.
-- Your choices (and John's) go into the run's History entry (e.mine, personal data: only the "personal" consent uploads them, never
-- used for John's training): the History detail, the end-of-run card (Tracker rec.loot) and the summary line read them.
-- Ideas only, no code or art: AutoRoll (rules per rarity), PassLoot (ordered rules, BoP filter), CleanLoot (MIT; roll tracking),
-- Slash Loot (MIT; a gear check before Need), RollFrames / LootChoice (who rolled what, the winner).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local R = {}
ns.Rolls = R

R.KIND = { [0] = "pass", [1] = "need", [2] = "greed", [3] = "de" }
R.WORD = { need = "Need", offspec = "Need (off-spec)", greed = "Greed", de = "Disenchant", pass = "Pass", wait = "Thinking" }
R.COLOR = { need = { 0.2, 1, 0.2 }, offspec = { 0.3, 0.8, 1 }, greed = { 1, 0.82, 0 }, de = { 0.75, 0.45, 1 }, pass = { 0.6, 0.6, 0.6 }, wait = { 0.6, 0.6, 0.6 } }
R.MilestoneColor = { 1, 0.6, 0.15 } -- F162: the levelling-milestone tint (orange: stands out from Need green)
R.MILESTONE_PCT, R.MAXLEVEL = 10, 60
local MINECAP = 40

local function okv(ok, ...) if ok then return ... end end
local function call(f, ...) if type(f) ~= "function" then return nil end return okv(pcall(f, ...)) end
local function num(v) v = tonumber(v); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function idOf(link) return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local function opt(k, d) local S = ns.Settings; local v = S and S.Get and S.Get(k); if v == nil then return d end return v end
local function coin(c) local M = ns.Market; return M and M.CoinShort and M.CoinShort(math.floor(c + 0.5)) or (math.floor(c) .. "c") end
local function same(a, b) if ns.SameName then return ns.SameName(a, b) end return a == b end -- Forever's "First Surname" (Export.lua)
local function unitName(u) if ns.UnitFullName then return ns.UnitFullName(u) end return (call(_G.UnitName, u)) end

---------------------------------------------------------------- facts
-- groupmates (party / raid, not you): their names
local function groupNames()
    local out, me = {}, unitName("player")
    local inRaid = call(_G.IsInRaid)
    for i = 1, inRaid and math.min(num(call(_G.GetNumGroupMembers)) or 0, 40) or 4 do
        local n = unitName((inRaid and "raid" or "party") .. i)
        if type(n) == "string" and not same(n, me) then out[#out + 1] = n end
    end
    return out
end
-- groupmates who want the item: TorporSync's TorporSim_Guild/Wants.lua (TorporSimWants = { at, items = { [id] = { {n = name, g = their
-- gain %} } } }, from aggro.torpor.dk GET /api/guild/wants: members who said yes to consent "wants") -> { {n, g} } in the file's order
function R.GroupWants(id)
    local GD = ns.GD
    if GD and GD.Data then call(GD.Data) end -- loads TorporSim_Guild (LoadOnDemand, never in combat), Wants.lua with it
    local d = _G.TorporSimWants
    local w = type(d) == "table" and type(d.items) == "table" and d.items[id]
    if type(w) ~= "table" then return {} end
    local here, out = groupNames(), {}
    for _, x in ipairs(w) do
        if type(x) == "table" and type(x.n) == "string" then
            for _, n in ipairs(here) do if same(x.n, n) then out[#out + 1] = { n = n, g = num(x.g) }; break end end
        end
    end
    return out
end

local function bisOf(id)
    local B = ns.BiS
    for _, l in ipairs(B and B.Lists and call(B.Lists) or {}) do
        for _, v in pairs(type(l.set) == "table" and l.set or {}) do if tonumber(v) == id then return l end end
    end
end
local function plannedOf(id, spec)
    local P, G = ns.Planner, ns.GearSets
    for _, v in pairs(P and P.Plan and P.Plan() or {}) do if v == id then return L["planned"] end end
    for _, set in ipairs(G and G.ForSpec and G.ForSpec(spec) or {}) do
        for _, v in pairs(type(set.items) == "table" and set.items or {}) do if v == id then return set.name end end
    end
end
-- the best gain over your off-spec gear sets (sets saved for another tree of your class): {spec, set, pct} | nil
local function offSpec(link, id, spec)
    local LV, G, P = ns.Level, ns.GearSets, ns.Planner
    if not (G and P and LV.SpecWeights) then return nil end
    local best
    for _, set in ipairs(G.All()) do
        local w = set.spec ~= spec and LV.SpecWeights(set.spec)
        local c = w and LV.LinkCand(link, w)
        if c and type(set.items) == "table" then
            local total = 0
            for inv, have in pairs(set.items) do
                local r = LV.DB()[have]
                if r then total = total + LV.Score(r.stats, inv == 18 and "ranged" or r.slot, w) end
            end
            for _, inv in ipairs(P.TargetsOf(id)) do
                local have = set.items[inv]
                local r = have and LV.DB()[have]
                if have ~= id and total > 0 then
                    local pct = (c.score - (r and LV.Score(r.stats, r.slot, w) or 0)) / total * 100
                    if not best or pct > best.pct then best = { spec = set.spec, set = set.name, pct = pct } end
                end
            end
        end
    end
    return best
end
R.OffSpec = offSpec -- F247: the bag marks' off-spec-only upgrades (Overlay.lua)

-- the site's simulated gain over your worn gear (plan.up, % of dps/hps/tps; plan-sim vsWorn) | nil: not simulated, a random-suffix
-- link (the sim had the base item), or you wear something else now in its slots than the sim measured (plan.upWorn)
local function simUp(link, id, rec)
    local p = type(_G.TorporSimDB) == "table" and _G.TorporSimDB.plan
    local v = type(p) == "table" and type(p.up) == "table" and num(p.up[id])
    if not v then return nil end
    -- the plan is account-wide: its sim is only yours when it is for your class and the spec you play now
    local LV = ns.Level
    local _, pcls = LV.ParsePawn(p.pawn)
    local spec = type(p.meta) == "table" and p.meta.spec
    local played = LV.PlayedSpec()
    if not pcls or pcls ~= LV.PlayerClass() or (spec and played and spec ~= played) then return nil end
    local sfx = tonumber(link:match("item:%-?%d+:[^:]*:[^:]*:[^:]*:[^:]*:[^:]*:(%-?%d+)") or "0")
    if sfx and sfx ~= 0 then return nil end
    local was = {}
    for _, w in ipairs(type(p.upWorn) == "table" and p.upWorn or {}) do was[w] = true end
    for _, inv in ipairs(ns.Level.INV[rec.slot] or {}) do
        local now = ns.Planner and ns.Planner.Worn(inv)
        if now and not was[now] then return nil end
    end
    return v
end

-- F123: the site's simulated gain of one item id over your worn gear, same guards as simUp (link: the item link when known, so a random-suffix item gets nothing) -> pct, metric ("dps" | "hps" | "tps") | nil
function R.SimPct(id, link)
    id = math.floor(tonumber(id) or 0)
    local LV = ns.Level
    local rec = id > 0 and LV and LV.DB and LV.DB()[id]
    if not rec then return nil end
    local v = simUp(type(link) == "string" and link or ("item:" .. id), id, rec)
    if not v then return nil end
    v = math.floor(v * 10 + 0.5) / 10 -- 0.1 steps (half up, negatives too)
    local p, m = _G.TorporSimDB.plan, nil
    m = type(p.meta) == "table" and p.meta.metric
    return v, (m == "hps" or m == "tps") and m or "dps"
end

-- what John weighs for one item. info = {quality, bop, canNeed, canGreed, canDE, reasonNeed} (GetLootRollItemInfo; nil = unknown)
local function factsOf(link, info)
    local id = idOf(link)
    if not id then return nil end
    info = info or {}
    local LV, PR = ns.Level, ns.PriceRule
    local f = { id = id, link = link, quality = num(info.quality), bop = info.bop and true or false, canNeed = info.canNeed,
        canGreed = info.canGreed, canDE = info.canDE and true or false }
    local spec = LV and LV.SpecName() or "?"
    local rec = LV and LV.DB()[id]
    f.req = rec and num(rec.lvl)
    f.usable = info.canNeed ~= false and not (LV and LV.CanEverUse(id) == false)
    if info.canNeed == false and info.reasonNeed then f.why = _G["LOOT_ROLL_INELIGIBLE_REASON" .. tostring(info.reasonNeed)] end
    if f.usable and rec and LV and rec.lvl > LV.PlayerLevel() + 5 then f.usable, f.lvl = false, rec.lvl end
    local P = ns.Planner
    if f.usable and not rec and P then -- gear John's item table does not know: no guess; not cached yet: wait for it
        if #P.TargetsOf(id) > 0 then f.unlisted = true
        elseif not (ns.Compat and ns.Compat.ItemInfo(id)) then f.wait = true; call(_G.C_Item and _G.C_Item.RequestLoadItemDataByID, id) end
    end
    if f.usable and rec and LV then
        local c, loading = LV.LinkCand(link)
        local unknown = LV.UnknownSlots()
        for _, inv in ipairs(LV.INV[rec.slot] or {}) do if unknown[inv] then loading = true end end
        if loading then f.wait = true
        elseif c then
            local g = LV.GainOf(c)
            for _, inv in ipairs(LV.INV[rec.slot] or {}) do if P and P.Worn(inv) == id then f.worn = true end end
            f.gain, f.pct = g, g and LV.GearPct(g)
            local _, label = LV.Weights()
            local up = label == L["plan weights"] and simUp(link, id, rec) -- the plan is this class's: its sim numbers apply
            if up then f.pct, f.sim = up, (_G.TorporSimDB.plan.meta or {}).metric or "dps" end
        end
        local l = bisOf(id)
        if l and l.spec and l.spec ~= "?" and l.spec ~= spec then f.offBis = l.name .. " " .. l.spec -- BiS for another spec of yours: an off-spec Need
        elseif l then f.bis = l.name end
        f.planned = plannedOf(id, spec)
        local w = ns.Wanted and call(ns.Wanted, id)
        f.rank = w and w.rank
        f.off = offSpec(link, id, spec)
    end
    if rec then -- 4.20 F163: which roles the item's stats serve, and whether that is yours
        f.myRole = R.RoleOf(LV and LV.MyRole and call(LV.MyRole))
        f.roleTags = R.RoleTags(rec.stats)
        if #f.roleTags > 0 then
            f.prio = "other"
            for _, t in ipairs(f.roleTags) do if t == f.myRole then f.prio = "mine" end end
        end
    end
    f.vendor = PR and PR.VendorPrice(id) or nil
    local ah = not f.bop and PR and (call(PR.Suggest, id))
    f.ah = ah and PR.AHNet(ah) or nil
    local D = ns.Disenchant
    f.de = f.canDE and D and D.ItemValue and call(D.ItemValue, id, function(m) local p = call(PR and PR.Suggest, m); return p and PR.AHNet(p) end) or nil
    f.wants = R.GroupWants(id)
    return f
end
function R.FactsOf(link, info)
    if ns.Level and ns.Level.PlanTarget() then return ns.Level.Real(factsOf, link, info) end
    return factsOf(link, info)
end
function R.Facts(rollID)
    local link = call(_G.GetLootRollItemLink, rollID)
    if not idOf(link) then return nil end
    local _, _, _, quality, bop, canNeed, canGreed, canDE, reasonNeed = call(_G.GetLootRollItemInfo, rollID)
    if quality == nil then bop = true end -- the info call failed: the bind type is unknown, so treat it as BoP (no auto rule)
    return R.FactsOf(link, { quality = quality, bop = bop, canNeed = canNeed, canGreed = canGreed, canDE = canDE, reasonNeed = reasonNeed })
end

---------------------------------------------------------------- role priority tags + disenchant vs vendor (4.20 F163; advice only)
-- the player's role: Level.lua's tree roles (melee, caster, hunter, tank, healer) -> tank | healer | dps
function R.RoleOf(r) if r == "tank" or r == "healer" then return r end return "dps" end
local TANK_STATS = { defense = true, dodge = true, parry = true, block = true, blockValue = true } -- ItemData keys (Level.lua STATMAP); armor is on every armor piece, so no tank stat
-- which roles an item's stats serve (item table stats {key = n}): tank (defense, dodge, parry, block), healer (healing power, or
-- spirit / mp5 with no spell power), dps (everything else with a stat). Spell power serves a healer and a caster both.
function R.RoleTags(stats)
    local out = {}
    if type(stats) ~= "table" or next(stats) == nil then return out end
    local tank, heal, dps
    for k, v in pairs(stats) do if TANK_STATS[k] and (num(v) or 0) > 0 then tank = true end end
    local hp, sp, spi, mp5 = num(stats.healing) or 0, num(stats.sp) or 0, num(stats.spi) or 0, num(stats.mp5) or 0
    if hp > 0 or (sp == 0 and (spi > 0 or mp5 > 0)) then heal = true end
    if sp > 0 then heal, dps = true, true end
    for _, k in ipairs({ "ap", "rap", "str", "agi", "crit", "hit", "haste", "dps", "rangedDps" }) do if (num(stats[k]) or 0) > 0 then dps = true end end
    if (num(stats.int) or 0) > 0 and sp == 0 and not heal then dps = true end
    if tank then out[#out + 1] = "tank" end
    if heal then out[#out + 1] = "healer" end
    if dps then out[#out + 1] = "dps" end
    return out
end
-- disenchant mats against the vendor price (and the AH after the cut): { de, vendor, ah, best = "de" | "vendor", delta } | nil
-- when the roll offers no disenchant or the mats have no price. A tie keeps the item (vendor).
function R.Compare(f)
    if not (f and f.canDE and f.de) then return nil end
    local v = f.vendor or 0
    local other, name = v, "vendor"
    if (f.ah or 0) > other then other, name = f.ah, "ah" end
    local c = { de = f.de, vendor = f.vendor, ah = f.ah }
    if f.de > other then c.best, c.delta = "de", f.de - other else c.best, c.delta = name == "ah" and "ah" or "vendor", other - f.de end
    return c
end

---------------------------------------------------------------- John's verdict (pure)
local function wantText(wants, f)
    local x = wants[1]
    if not x then return nil end
    if f.pct and f.pct > 0 and x.g then return string.format(L["%s gains %+.1f%%, you %+.1f%%"], x.n, x.g, f.pct) end
    return x.g and string.format(L["%s wants it (%+.1f%%)"], x.n, x.g) or string.format(L["%s wants it"], x.n)
end
-- greed or disenchant by worth: -> verdict, reason, value (copper)
local function byValue(f, lead)
    local g = math.max(f.vendor or 0, f.ah or 0)
    local why
    if f.canDE and f.de and f.de > g then return "de", (lead and lead .. ", " or "") .. string.format(L["mats ~%s"], coin(f.de)), f.de end
    if f.canGreed == false or g <= 0 then return "pass", lead or L["nothing to gain"], 0 end
    if f.ah and f.vendor and f.ah > f.vendor then why = string.format(L["AH %s > vendor"], coin(f.ah))
    elseif f.ah and not f.vendor then why = string.format(L["AH %s"], coin(f.ah))
    else why = string.format(L["vendor %s"], coin(f.vendor)) end
    return "greed", (lead and lead .. ", " or "") .. why, g
end
-- f = R.FactsOf(...), thr = the Need threshold in % of gear value -> { verdict, reason, value }
local decide
function R.Decide(f, thr)
    local a = decide(f, thr)
    if f then a.tags, a.prio, a.cmp = f.roleTags, f.prio, R.Compare(f); a.id = f.id end
    return a
end
decide = function(f, thr)
    thr = thr or 1
    local v, why, val
    local wants = f.wants or {}
    if not f.usable then
        local lead = f.lvl and string.format(L["needs level %d"], f.lvl) or f.why or L["not usable"]
        if f.bop then v, why, val = "pass", lead, 0 else v, why, val = byValue(f, lead) end
        if v == "pass" and wants[1] then why = why .. ", " .. wantText(wants, f) end
        return { verdict = v, reason = why, value = val }
    end
    if f.wait then return { verdict = "wait", reason = L["loading the item"], value = 0 } end
    local pct = f.pct and (f.sim and string.format(L["%+.1f%% %s (sim)"], f.pct, f.sim:upper()) or string.format(L["%+.1f%% gear value"], f.pct))
    if (f.pct and f.pct >= thr) or f.bis or f.planned then
        local r = {}
        if pct and f.pct > 0 then r[#r + 1] = pct end
        if f.bis then r[#r + 1] = string.format(L["BiS %s"], f.bis) end
        if f.planned then r[#r + 1] = f.planned end
        if f.rank and not f.bis then r[#r + 1] = string.format(L["#%d on your plan"], f.rank) end
        if wants[1] then r[#r + 1] = wantText(wants, f) end
        return { verdict = "need", reason = table.concat(r, ", "), value = 0 }
    end
    if f.offBis or (f.off and f.off.pct >= thr) then
        local r = f.offBis and string.format(L["BiS %s"], f.offBis) or string.format(L["%+.1f%% %s"], f.off.pct, f.off.spec)
        if wants[1] then r = r .. ", " .. wantText(wants, f) end
        return { verdict = "offspec", reason = r, value = 0 }
    end
    local lead = f.unlisted and L["not in John's item list"] or f.worn and L["you have it"] or (pct and f.pct > 0 and (pct .. ", " .. L["sidegrade"])) or L["no upgrade"]
    if wants[1] then lead = wantText(wants, f) .. ", " .. lead end
    v, why, val = byValue(f, lead)
    return { verdict = v, reason = why, value = val }
end
-- F162: a levelling milestone: while you are still levelling, a Need upgrade that is a big jump (>= MILESTONE_PCT) or a fresh tier
-- piece (required level a multiple of 10, within 2 levels of yours) -> { kind = "jump" | "tier", text } | nil
function R.Milestone(f, a, level)
    if not (f and a) or a.verdict ~= "need" or not opt("rollMilestone", true) then return nil end
    level = num(level) or (ns.Level and ns.Level.PlayerLevel and ns.Level.PlayerLevel()) or R.MAXLEVEL
    if level >= (num(call(_G.GetMaxPlayerLevel)) or R.MAXLEVEL) then return nil end
    if f.pct and f.pct >= R.MILESTONE_PCT then return { kind = "jump", text = string.format(L["a %.0f%% jump"], f.pct) } end
    if f.req and f.req % 10 == 0 and f.req >= level - 2 and f.req <= level + 5 then return { kind = "tier", text = string.format(L["a level %.0f piece"], f.req) } end
    return nil
end
-- "John says need: +3.4% (sim), BiS Phase 1"; m = R.Milestone(...) adds "levelling milestone, a 12% jump"
function R.Tip(a, m)
    local s = string.format(L["John says %s: %s"], L[R.WORD[a.verdict] or a.verdict]:lower(), a.reason or "")
    if m then s = s .. string.format(L[" (levelling milestone, %s)"], m.text) end
    return s
end
local ROLEWORD = { tank = "tank", healer = "healer", dps = "damage" }
-- the guild loot council's tank priority set, from the signed "loot" update (4.21 P5.3d, server/sync.js lootOf).
-- -> true when the officers marked the item, false when they did not, nil when nothing is synced or no item was asked for.
function R.TankPrio(id)
    local U = ns.Updates
    local u = U and U.Get and U.Get("loot")
    local d = type(u) == "table" and type(u.d) == "table" and u.d or nil
    if not d or type(d.prio) ~= "table" or not id then return nil end
    for _, p in ipairs(d.prio) do if p == id then return true end end
    return false
end
-- the extra tooltip lines: the role tags ("Made for: healer, damage" + "yours" / "another role's"), the compare line and the loot council line
function R.TipLines(a)
    local out = {}
    if not a then return out end
    if a.tags and #a.tags > 0 then
        local w = {}
        for _, t in ipairs(a.tags) do w[#w + 1] = L[ROLEWORD[t] or t] end
        out[#out + 1] = string.format(L["Made for: %s (%s)"], table.concat(w, ", "), a.prio == "mine" and L["your role"] or L["another role"])
    end
    if R.TankPrio(a.id) then out[#out + 1] = L["Guild loot council: a tank priority item, tanks roll first"] end
    local c = a.cmp
    if c then
        local best = c.best == "de" and L["Disenchant"] or c.best == "ah" and L["the AH"] or L["vendor"]
        out[#out + 1] = string.format(L["Disenchant mats %s vs vendor %s: %s is %s better"], coin(c.de), coin(c.vendor or 0), best, coin(c.delta or 0))
    end
    return out
end

---------------------------------------------------------------- auto rules (off by default)
-- -> RollOnLoot kind (0 pass, 2 greed, 3 disenchant) | nil (leave it to you). Never 1 (Need), never a BoP item, never one your plan
-- lists, an upgrade, or one a groupmate wants.
function R.AutoKind(f, a, o)
    o = o or { greed = opt("rollAutoGreed", false), pass = opt("rollAutoPass", false) }
    if not (f and a) or f.bop or f.unlisted or f.offBis or f.bis or f.planned or f.rank or (f.wants and f.wants[1]) or (f.pct and f.pct > 0) then return nil end
    if a.verdict == "need" or a.verdict == "offspec" or a.verdict == "wait" then return nil end
    if o.greed and f.quality == 2 then
        if a.verdict == "de" and f.canDE then return 3 end
        if a.verdict == "greed" and f.canGreed ~= false then return 2 end
    end
    if o.pass and not f.usable and a.verdict == "pass" then return 0 end -- worth greeding (vendor, AH, mats): John's word stands
    return nil
end

---------------------------------------------------------------- open rolls, your choices, the run's record
R.open = {} -- rollID -> { f, a, done, auto }
local function thr() return num(opt("rollNeedPct", 1)) or 1 end
local function advise(o) o.a = R.Decide(o.f, thr()) end
function R.TryAuto(rollID)
    local o = R.open[rollID]
    if not o or o.done then return nil end
    local k = R.AutoKind(o.f, o.a)
    if k then o.auto = true; call(_G.RollOnLoot, rollID, k) end
    return k
end
function R.OnStart(rollID)
    local f = R.Facts(rollID)
    if not f then return end
    local o = { f = f }
    advise(o)
    R.open[rollID] = o
    R.TryAuto(rollID)
end
-- RollOnLoot ran (Blizzard's buttons or an auto rule): your choice into the live run's History entry
function R.OnRoll(rollID, kind)
    local o = R.open[rollID]
    if not o then
        local f = R.Facts(rollID)
        if not f then return end
        o = { f = f }; advise(o); R.open[rollID] = o
    end
    o.done = true
    local pick = R.KIND[num(kind) or -1] or "?"
    if o.rec then o.rec.pick = pick; return end -- a second pick (a BoP confirm you declined, then another button): the last one counts
    local H = ns.History
    local e = H and H.Live and H.Live()
    if not e then return end
    e.mine = type(e.mine) == "table" and e.mine or {}
    if #e.mine >= MINECAP then return end
    local _, _, worth = byValue(o.f)
    o.rec = { id = o.f.id, link = o.f.link, pick = pick, john = o.a.verdict, why = o.a.reason, value = worth or 0, auto = o.auto or nil }
    e.mine[#e.mine + 1] = o.rec
end

-- a History entry's roll summary: { won, passed, greedValue (copper), text }; nil without any roll of yours
function R.Summary(h)
    if type(h) ~= "table" or type(h.mine) ~= "table" or #h.mine == 0 then return nil end
    local me, won, ids = unitName("player"), 0, {}
    for _, r in ipairs(type(h.rolls) == "table" and h.rolls or {}) do
        if same(r.who, me) then won = won + 1; ids[r.id] = (ids[r.id] or 0) + 1 end
    end
    local passed, gv = 0, 0
    for _, m in ipairs(h.mine) do
        if m.pick == "pass" then passed = passed + 1
        elseif (m.pick == "greed" or m.pick == "de") and (ids[m.id] or 0) > 0 then gv = gv + (num(m.value) or 0); ids[m.id] = ids[m.id] - 1 end
    end
    local text = string.format(L["You won %d, passed %d"], won, passed) .. (gv > 0 and string.format(L[", greed value ~%s"], coin(gv)) or "")
    return { won = won, passed = passed, greedValue = gv, text = text }
end
-- the end-of-run card's line (Tracker.lua rec.loot) for the run that began at t0
function R.RunLoot(t0)
    local H = ns.History
    return H and H.Entries and R.Summary(H.Entries()[t0]) or nil
end
-- the end-of-run card's line through Awards.AddCardLine: "Loot: won 3, passed 5, greed ~4g" from rec.loot (Tracker.lua sets it)
function R.CardLine(rec)
    local l = type(rec) == "table" and rec.loot
    if type(l) ~= "table" or not num(l.won) then return nil end
    local gv = num(l.greedValue) or 0
    return string.format(L["Loot: won %d, passed %d"], l.won, num(l.passed) or 0) .. (gv > 0 and string.format(L[", greed ~%s"], coin(gv)) or ""), 1, 0.82, 0
end
if ns.Awards and ns.Awards.AddCardLine then ns.Awards.AddCardLine(R.CardLine) end
-- the personal export (consent "personal"): your last 10 runs with rolls, compact
function R.Export()
    local H = ns.History
    local h = H and H.Entries and H.Entries() or {}
    local ks = {}
    for t, e in pairs(h) do if type(e) == "table" and type(e.mine) == "table" and #e.mine > 0 then ks[#ks + 1] = t end end
    table.sort(ks, function(a, b) return a > b end)
    local out = {}
    for i = 1, math.min(#ks, 10) do
        local e, s = h[ks[i]], R.Summary(h[ks[i]])
        local l = {}
        for _, m in ipairs(e.mine) do l[#l + 1] = { i = m.id, p = m.pick, j = m.john, a = m.auto and 1 or nil } end
        out[#out + 1] = { t0 = ks[i], won = s.won, passed = s.passed, gv = s.greedValue, rolls = l }
    end
    return out
end

---------------------------------------------------------------- the items you want, for guildmates (consent "wants")
-- the export's wants block: { v, at, items = { {id, gain % | nil} } }: your Gear Planner's items, your current spec's gear sets and your
-- journal stars that you do not own yet, at most 60; consent withdrawn -> { off = T } (T = when, kept until it is given again); never asked: nil
local function wantsBlock()
    local C = ns.Consent
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local db = _G.TorporSimDB
    db.comms = type(db.comms) == "table" and db.comms or {}
    if not (C and C.Get("wants")) then
        if not (C and C.Answered("wants")) then return nil end
        db.comms.wantsOffAt = num(db.comms.wantsOffAt) or num(call(_G.time)) or os.time()
        return { off = db.comms.wantsOffAt }
    end
    db.comms.wantsOffAt = nil
    local LV, own, seen, items = ns.Level, ns.OwnedItems and ns.OwnedItems() or {}, {}, {}
    local function add(id)
        id = num(id)
        if not id or seen[id] or own[id] or #items >= 60 then return end
        seen[id] = true
        local rec = LV and LV.DB()[id]
        local c = rec and LV.LinkCand("item:" .. id)
        local g = c and LV.GainOf(c)
        local up = rec and simUp("item:" .. id, id, rec)
        items[#items + 1] = { id, up or (g and LV.GearPct(g)) or nil }
    end
    for _, id in pairs(ns.Planner and ns.Planner.Plan() or {}) do add(id) end
    local spec = LV and LV.SpecName()
    for _, set in ipairs(ns.GearSets and ns.GearSets.ForSpec(spec) or {}) do for _, id in pairs(type(set.items) == "table" and set.items or {}) do add(id) end end
    for _, id in ipairs(ns.Journal and ns.Journal.FavIds and ns.Journal.FavIds() or {}) do add(id) end
    for _, x in ipairs(items) do if x[2] then x[2] = math.floor(x[2] * 10 + 0.5) / 10 end end
    return { v = 1, at = num(call(_G.time)) or os.time(), items = items }
end
function R.WantsBlock()
    if ns.Level and ns.Level.PlanTarget() then return ns.Level.Real(wantsBlock) end
    return wantsBlock()
end
-- the Settings box for consent "wants" (Settings.lua, under the other consent boxes) -> its height
function R.SettingsRow(parent, y)
    local C = ns.Consent
    if not C then return 0 end
    local cb = _G.CreateFrame("CheckButton", "TorporSimOptGuildWants", parent, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptGuildWantsText
    if t then t:SetText(L["Show guildmates the items I want (for their loot roll advice)"]) end
    cb:SetScript("OnClick", function(self) C.Set("wants", self:GetChecked() and true or false) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(C.Get("wants")) end)
    cb:SetChecked(C.Get("wants"))
    return 28
end

---------------------------------------------------------------- the badge beside the roll frame
local badges = setmetatable({}, { __mode = "k" })
local function badge(frame)
    local b = badges[frame]
    if b then return b end
    local T = ns.Theme
    b = _G.CreateFrame("Frame", nil, frame)
    b:SetSize(210, 34); b:SetPoint("LEFT", frame, "RIGHT", 4, 0)
    b.pic = b:CreateTexture(nil, "ARTWORK"); b.pic:SetSize(28, 28); b.pic:SetPoint("LEFT", 0, 0)
    b.pic:SetTexture(ns.John and ns.John.PORTRAIT or "Interface\\AddOns\\TorporSim\\Media\\john_portrait.blp")
    b.say = b:CreateFontString(nil, "OVERLAY", "GameFontNormal"); b.say:SetPoint("TOPLEFT", b.pic, "TOPRIGHT", 4, 0); b.say:SetJustifyH("LEFT")
    b.why = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); b.why:SetPoint("TOPLEFT", b.say, "BOTTOMLEFT", 0, -1)
    b.why:SetWidth(176); b.why:SetJustifyH("LEFT"); if b.why.SetWordWrap then b.why:SetWordWrap(false) end
    if T and T.Fill then b.bg = T.Fill(b, { 0, 0, 0, 0.55 }, "BACKGROUND"); b.bg:SetAllPoints(b) end
    -- 4.20 F246: the item's rank on your BiS list (BiS.lua), a star with the number on John's portrait corner
    b.star = b:CreateTexture(nil, "OVERLAY"); b.star:SetSize(16, 16); b.star:SetPoint("TOPLEFT", b.pic, "TOPLEFT", -4, 4)
    b.star:SetTexture("Interface\\Common\\ReputationStar"); b.star:Hide()
    b.rank = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); b.rank:SetPoint("CENTER", b.star, "CENTER", 0, 0)
    b:EnableMouse(true)
    b:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not (G and self.a) then return end
        G:SetOwner(self, "ANCHOR_RIGHT")
        G:AddLine(R.Tip(self.a, self.m), 1, 1, 1, true)
        for _, l in ipairs(R.TipLines(self.a)) do G:AddLine(l, 0.8, 0.8, 0.8, true) end
        G:Show()
    end)
    b:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
    badges[frame] = b
    return b
end
-- Overlay.lua's OnShow hook: true when the badge is shown (Overlay then drops its own line)
function R.Paint(frame)
    if not frame or not _G.CreateFrame then return false end
    local id = frame.rollID
    if not opt("rollAdvice", true) or not id then if badges[frame] then badges[frame]:Hide() end return false end
    local o = R.open[id]
    if not o then
        local f = R.Facts(id)
        if not f then if badges[frame] then badges[frame]:Hide() end return false end
        o = { f = f }; advise(o); R.open[id] = o
    end
    local b, a = badge(frame), o.a
    local m = R.Milestone(o.f, a)
    local c = m and R.MilestoneColor or R.COLOR[a.verdict] or R.COLOR.pass
    b.a, b.m = a, m
    b.say:SetText(string.format(L["John says: %s"], L[R.WORD[a.verdict] or a.verdict]))
    b.say:SetTextColor(c[1], c[2], c[3])
    local rt = ns.Theme and ns.Theme.RoleTag
    local tag = ""
    if rt and a.tags and a.prio == "mine" then tag = rt(o.f.myRole or "dps", 12) end -- the role icon when the item is for your role
    b.why:SetText(tag .. (a.reason or ""))
    local rank = ns.BiS and ns.BiS.RankOf and ns.BiS.RankOf(o.f.id)
    b.rank:SetText(rank and tostring(rank) or ""); if rank then b.star:Show() else b.star:Hide() end
    b:Show()
    return true
end
local function repaint()
    for i = 1, 4 do local fr = _G["GroupLootFrame" .. i]; if fr and fr.IsShown and fr:IsShown() then R.Paint(fr) end end
end

---------------------------------------------------------------- roll bars with party tallies (4.20, F045; spec loot-roll-tracker.md)
-- One bar per live roll (START_LOOT_ROLL), paired with its loot-history drop (LOOT_HISTORY_UPDATE_DROP) by item key: item id + suffix,
-- identical items in start order. Tallies are recounted from the history on every update (never incremented from events); a secret
-- field reads "?". The winner goes into the run's ledger once (History entry .ledger, 40 max); your own Need won/lost into the live run
-- (Tracker, F223). Bars only show and record: no auto-Need, no confirm answered, nothing announced. They fade 5 s after the winner.
local NS = ns.NoSecret or function(v) if _G.issecretvalue and _G.issecretvalue(v) then return nil end return v end
local BARCAP, LEDGERCAP = 20, 40
R.bars, R.dismissed = {}, {}
local function gtime() return num(call(_G.GetTime)) or 0 end
-- an item link -> "id:suffix" (the 7th link field is the random suffix)
function R.ItemKey(link)
    if type(link) ~= "string" then return nil end
    local f = {}
    for x in ((link:match("item:([%-%d:]+)") or "") .. ":"):gmatch("([^:]*):") do f[#f + 1] = x end -- Lua 5.1: no empty extras
    if not tonumber(f[1]) then return nil end
    return f[1] .. ":" .. (tonumber(f[7]) or 0)
end
-- the history's duration: over 1000 is milliseconds (the unit is unconfirmed on Forever)
function R.DurSecs(d) d = num(d) or 0; return d > 1000 and d / 1000 or d end
local function states()
    local E = type(_G.Enum) == "table" and type(_G.Enum.EncounterLootDropRollState) == "table" and _G.Enum.EncounterLootDropRollState or {}
    local k = {}
    k[num(E.NeedMainSpec) or 0], k[num(E.NeedOffSpec) or 1], k[num(E.Transmog) or 2] = "need", "need", "greed"
    k[num(E.Greed) or 3], k[num(E.NoRoll) or 4], k[num(E.Pass) or 5] = "greed", "waiting", "pass"
    return k
end
-- loot-history info -> { need, greed, pass, waiting, unknown, names = {kind = {name}}, rolls = {name = n | "?"} }
function R.Tally(info)
    local K = states()
    local t = { need = 0, greed = 0, pass = 0, waiting = 0, unknown = 0, names = { need = {}, greed = {}, pass = {}, waiting = {}, unknown = {} }, rolls = {} }
    for _, r in ipairs(type(info) == "table" and type(info.rollInfos) == "table" and info.rollInfos or {}) do
        local name = NS(r.playerName) or "?"
        local kind = K[num(NS(r.state)) or -1] or "unknown"
        t[kind] = t[kind] + 1
        local nn = t.names[kind]; nn[#nn + 1] = name
        if r.roll ~= nil then t.rolls[name] = num(NS(r.roll)) or "?" end
    end
    return t
end
function R.TallyText(t)
    local s = string.format(L["%.0f need · %.0f greed · %.0f pass · %.0f waiting"], t.need, t.greed, t.pass, t.waiting)
    if (t.unknown or 0) > 0 then s = s .. string.format(" · %.0f ?", t.unknown) end
    return s
end
function R.Live()
    local out, now = {}, gtime()
    for _, b in ipairs(R.bars) do
        if not b.dismissed and not (b.doneAt and now - b.doneAt > 5) and not (not b.doneAt and now > b.endsAt + 60) then out[#out + 1] = b end
    end
    return out
end
function R.Dismiss(b) b.dismissed = true; if b.dropKey then R.dismissed[b.dropKey] = b.mark end end
local function newBar(rollID, rollTime)
    local link = call(_G.GetLootRollItemLink, rollID)
    local b = { rollID = rollID, link = link, itemKey = R.ItemKey(link), endsAt = gtime() + R.DurSecs(rollTime or 60000), tally = R.Tally(nil) }
    R.bars[#R.bars + 1] = b
    while #R.bars > BARCAP do table.remove(R.bars, 1) end
    return b
end
-- the run's ledger: one record per decided drop { id, link, boss, how, winner, roll, picks, allPassed, at }
local function ledger(enc, info, t)
    local H = ns.History
    local e = H and H.Live and H.Live()
    if not e then return end
    e.ledger = type(e.ledger) == "table" and e.ledger or {}
    if #e.ledger >= LEDGERCAP then return end
    local ei = num(enc) ~= 0 and _G.C_LootHistory and call(_G.C_LootHistory.GetInfoForEncounter, enc)
    local w = type(info.winner) == "table" and info.winner or nil
    local link = NS(info.itemHyperlink)
    e.ledger[#e.ledger + 1] = { id = idOf(link), link = link, boss = num(enc) == 0 and "trash" or (type(ei) == "table" and NS(ei.encounterName)) or "?",
        how = "roll", winner = w and NS(w.playerName) or nil, roll = w and num(NS(w.roll)) or nil, allPassed = NS(info.allPassed) and true or nil,
        picks = { need = t.need, greed = t.greed, pass = t.pass }, at = num(call(_G.time)) }
end
-- LOOT_HISTORY_UPDATE_DROP(encounterID, lootListKey)
function R.OnDrop(enc, key)
    local CL = _G.C_LootHistory
    local info = CL and call(CL.GetSortedInfoForDrop, enc, key)
    if type(info) ~= "table" then return nil end
    local dk = tostring(enc) .. ":" .. tostring(key)
    local link = NS(info.itemHyperlink)
    local mark = tostring(R.ItemKey(link)) .. "@" .. tostring(NS(info.startTime))
    if R.dismissed[dk] == mark then return nil end
    R.dismissed[dk] = nil
    local bar
    for _, b in ipairs(R.bars) do
        if b.dropKey == dk then
            if b.mark == mark then bar = b else b.dropKey = nil end -- a reused key with other loot: new
        end
    end
    if not bar then
        local ik = R.ItemKey(link)
        for _, b in ipairs(R.bars) do if not bar and not b.dropKey and b.itemKey == ik then bar = b end end
        if bar then bar.dropKey, bar.mark = dk, mark end
    end
    local t = R.Tally(info)
    local decided = type(info.winner) == "table" or NS(info.allPassed) == true
    if not bar then -- decided before any bar (a reload): the ledger only; a trash drop below uncommon is skipped
        if decided and not R.dismissed["seen:" .. dk .. mark] then
            R.dismissed["seen:" .. dk .. mark] = true
            local q = ns.Compat and select(3, ns.Compat.ItemInfo(link)) -- Forever: C_Item only
            if not (num(enc) == 0 and num(q) and q < 2) then ledger(enc, info, t) end
        end
        return nil
    end
    bar.tally, bar.link = t, link or bar.link
    if decided and not bar.doneAt then
        bar.doneAt = gtime()
        bar.winner = type(info.winner) == "table" and (NS(info.winner.playerName) or "?") or nil
        bar.allPassed = not bar.winner or nil
        ledger(enc, info, t)
        local mine = states()[num(NS(info.playerRollState)) or -1]
        local TR = ns.Tracker
        local run = TR and TR.Run and TR.Run()
        if mine == "need" and type(run) == "table" then -- F223: your Need rolls won / lost, once per drop
            if type(info.winner) == "table" and NS(info.winner.isSelf) then run.needWon = (run.needWon or 0) + 1 else run.needLost = (run.needLost or 0) + 1 end
        end
    end
    return bar
end
-- the bars' text rows for the painter: { text, done }
function R.BarLines()
    local out, now = {}, gtime()
    for _, b in ipairs(R.Live()) do
        local name = (type(b.link) == "string" and b.link:match("%[(.-)%]")) or ("item " .. tostring(idOf(b.link) or "?"))
        local tail
        if b.winner then local n = b.tally.rolls[b.winner]; tail = string.format(L["won by %s"], b.winner) .. (n and n ~= "?" and string.format(" (%.0f)", n) or "")
        elseif b.allPassed then tail = L["everyone passed"]
        else tail = string.format("%.0fs", math.max(0, b.endsAt - now)) end
        out[#out + 1] = { text = name .. "  " .. R.TallyText(b.tally) .. "  " .. tail, done = b.doneAt ~= nil, bar = b }
    end
    return out
end
-- the stack: one row per live bar under the roll frames (Blizzard's roll frame closes once you chose); names per kind on hover
local stack, tick
local function names(b)
    local l = { b.link or "?" }
    for _, k in ipairs({ "need", "greed", "pass", "waiting", "unknown" }) do
        local n = b.tally.names[k]
        if #n > 0 then l[#l + 1] = (k == "unknown" and "?" or L[k:sub(1, 1):upper() .. k:sub(2)]) .. ": " .. table.concat(n, ", ") end
    end
    return l
end
function R.PaintBars()
    if not _G.CreateFrame or not opt("rollBars", true) then return end
    local rows = R.BarLines()
    if (num(call(_G.GetNumLootItems)) or 0) > 0 then -- F108: the master looter panel rows, below the bars
        local okm, ml = pcall(R.MLRows)
        for _, r in ipairs(okm and ml or {}) do rows[#rows + 1] = { text = r.text, give = r.give, vote = r.vote, color = r, ml = true } end
    end
    if not stack then
        if #rows == 0 or (_G.InCombatLockdown and _G.InCombatLockdown()) then return end
        stack = _G.CreateFrame("Frame", "TorporSimRollBars", _G.UIParent)
        stack:SetSize(520, 20); stack:SetPoint("BOTTOM", _G.UIParent, "BOTTOM", 0, 260)
        stack.rows = {}
    end
    local T = ns.Theme
    for i, r in ipairs(rows) do
        local row = stack.rows[i]
        if not row and _G.InCombatLockdown and _G.InCombatLockdown() then break end -- no frames made in combat: the row waits for the next paint
        if not row then
            row = _G.CreateFrame("Button", nil, stack)
            row:SetSize(520, 18); row:SetPoint("TOPLEFT", 0, -(i - 1) * 20)
            if T and T.Fill then row.bg = T.Fill(row, { 0, 0, 0, 0.6 }, "BACKGROUND"); row.bg:SetAllPoints(row) end
            row.t = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); row.t:SetPoint("LEFT", 6, 0); row.t:SetWidth(508); row.t:SetJustifyH("LEFT")
            if row.t.SetWordWrap then row.t:SetWordWrap(false) end
            row:SetScript("OnEnter", function(self) local G = _G.GameTooltip; if G and self.b then G:SetOwner(self, "ANCHOR_TOP"); for _, l in ipairs(names(self.b)) do G:AddLine(l, 1, 1, 1, true) end; G:Show() end end)
            row:SetScript("OnLeave", function() if _G.GameTooltip then _G.GameTooltip:Hide() end end)
            row:SetScript("OnClick", function(self)
                local act = R.RowAction(self, _G.IsShiftKeyDown and call(_G.IsShiftKeyDown) and true or false)
                if act == "vote" then R.CouncilVote(self.vote.id, self.vote.name); R.PaintBars() -- F346: Shift-click votes, a plain click gives
                elseif act == nil and self.give then -- Shift with the council on and no vote row: nothing
                elseif self.give then local g = self.give; R.GiveClick(g.slot, g.idx, g.link, g.name); R.PaintBars() -- F108: one give per click
                elseif self.b then R.Dismiss(self.b); R.PaintBars() end end) -- a click dismisses the bar
            stack.rows[i] = row
        end
        row.b, row.give, row.vote = r.bar, r.give, r.vote; row.t:SetText(r.text)
        if r.color then row.t:SetTextColor(r.color.r or 1, r.color.g or 1, r.color.b or 1)
        elseif r.done then row.t:SetTextColor(0.2, 1, 0.2) else row.t:SetTextColor(1, 1, 1) end
        row:Show()
    end
    for i = math.min(#rows, #stack.rows) + 1, #stack.rows do stack.rows[i]:Hide() end
    stack:SetShown(#rows > 0)
    if #rows > 0 and not tick and _G.C_Timer and _G.C_Timer.NewTicker then tick = _G.C_Timer.NewTicker(0.5, function() R.PaintBars() end)
    elseif #rows == 0 and tick then tick:Cancel(); tick = nil end
end

---------------------------------------------------------------- /roll session + soft-reserve + ties (4.20, F046; spec loot-roll-tracker.md rules 9-13)
-- The group leader / an assistant / the master looter opens one session at a time for an item: a "Roll for [item] (1-100), 30s" draft goes
-- into the chat edit box (never sent by us). RANDOM_ROLL_RESULT lines (CHAT_MSG_SYSTEM; the global format, English fallback; secret text
-- and chat lockdown are not parsed) count once per group member, in range and inside the window. Soft-reserves (TorporSimCharDB.sr, pasted
-- or typed, never sent over comm) limit who is eligible when a reserver rolled. A tie never decides: "re-roll tied" drafts another round.
-- Announce is a function only a button click (Tracker window, /tsroll announce, John's prepared button) reaches; it is not sent while chat
-- is locked or in a fight. The decided item goes into the run's ledger once (extra under pcall: a ledger bug leaves the session alone).
local SESS_MIN, SESS_MAX, SR_PEOPLE_CAP, SR_ITEMS_CAP, SR_TEXT_CAP, SR_KEYS = 5, 120, 2, 300, 20000, 5
local sess, expire
local function chatLocked()
    local C = _G.C_ChatInfo
    return (_G.InCombatLockdown and call(_G.InCombatLockdown)) and true or (C and call(C.InChatMessagingLockdown)) and true or false
end
local function members() -- you and your groupmates (full names)
    local out, me = {}, unitName("player")
    if me then out[1] = me end
    for _, n in ipairs(groupNames()) do out[#out + 1] = n end
    return out
end
-- the one roster member a roll line's name stands for: a short name must be unique in the group
local function memberOf(name)
    local found
    for _, m in ipairs(members()) do
        if same(m, name) then if found and found ~= m then return nil end found = m end
    end
    return found
end
local function esc(s) return (s:gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0")) end
-- the global's pattern and its capture order { {"s"|"d", position} }: "%s rolls %d (%d-%d)" or positional "%2$d ... %1$s" forms
function R.RollPattern()
    local f = _G.RANDOM_ROLL_RESULT
    for _ = 1, 2 do
        if type(f) == "string" then
            local pat, order, i, pos = "", {}, 1, 0
            while true do
                local a, b, n, k = f:find("%%(%d*)%$?([sd])", i)
                if not a then break end
                pat = pat .. esc(f:sub(i, a - 1)) .. (k == "s" and "(.-)" or "(%d+)")
                pos = pos + 1; order[#order + 1] = { k, tonumber(n) or pos }
                i = b + 1
            end
            local ns_, nd = 0, 0
            for _, o in ipairs(order) do if o[1] == "s" then ns_ = ns_ + 1 else nd = nd + 1 end end
            if ns_ == 1 and nd == 3 then return "^" .. pat .. esc(f:sub(i)) .. "$", order end
        end
        f = "%s rolls %d (%d-%d)"
    end
end
-- "Aki rolls 42 (1-100)" -> "Aki", 42, 1, 100
function R.ParseRoll(msg)
    if type(msg) ~= "string" then return nil end
    local pat, order = R.RollPattern()
    local ok, c1, c2, c3, c4 = pcall(string.match, msg, pat)
    if not ok or not c1 then return nil end
    local caps, name, nums = { c1, c2, c3, c4 }, nil, {}
    for j, o in ipairs(order) do
        if o[1] == "s" then name = caps[j] else nums[#nums + 1] = { o[2], caps[j] } end
    end
    table.sort(nums, function(a, b) return a[1] < b[1] end) -- roll, min, max by their position in the format
    local n, v, lo, hi = name, nums[1][2], nums[2][2], nums[3][2]
    v, lo, hi = tonumber(v), tonumber(lo), tonumber(hi)
    if not (v and lo and hi) then return nil end
    return n, v, lo, hi
end
-- who may open a session: leader, assistant, or the master looter
function R.CanLead()
    if call(_G.UnitIsGroupLeader, "player") or call(_G.UnitIsGroupAssistant, "player") then return true end
    local method, pid, rid = call(_G.GetLootMethod)
    if method ~= "master" then return false end
    if pid == 0 then return true end
    -- a raid's master looter: the third value is the 1-based raid index (UnitInRaid is 0-based, so compare units instead)
    return type(rid) == "number" and rid > 0 and call(_G.UnitIsUnit, "raid" .. rid, "player") and true or false
end

---- soft-reserves: TorporSimCharDB.sr = { cur = key, [key] = { list = { [itemId] = { names } }, source, at } }
local function srdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.sr) ~= "table" then d.sr = {} end
    return d.sr
end
local function srKey()
    local TR = ns.Tracker
    local run = TR and TR.Run and TR.Run()
    return tostring(type(run) == "table" and run.t0 or "manual")
end
function R.SRImport(text, source)
    if type(text) ~= "string" or #text > SR_TEXT_CAP then return { err = "too big" } end
    local list, per, skipped, people, items = {}, {}, 0, {}, 0
    local function add(id, name)
        name = name:gsub("^%s+", ""):gsub("%s+$", "")
        if #name < 2 or #name > 24 or name:find("[^%a' %-\128-\255]") then skipped = skipped + 1; return end
        local k = name:lower()
        if (per[k] or 0) >= SR_PEOPLE_CAP then skipped = skipped + 1; return end
        local l = list[id]
        if not l then
            if items >= SR_ITEMS_CAP then skipped = skipped + 1; return end
            l = {}; list[id] = l; items = items + 1
        end
        for _, x in ipairs(l) do if x:lower() == k then return end end
        l[#l + 1] = name; per[k] = (per[k] or 0) + 1; people[k] = true
    end
    for line in (text .. "\n"):gmatch("([^\r\n]*)[\r\n]") do
        line = line:gsub("^%s+", ""):gsub("%s+$", "")
        if line ~= "" and line:sub(1, 1) ~= "#" then
            local id, rest = line:match("^(%d+)%s*[:,;\t ]%s*(.+)$")
            if id and tonumber(id) and tonumber(id) > 0 and tonumber(id) < 2 ^ 24 then
                for nm in (rest .. ","):gmatch("([^,;]*)[,;]") do if nm:find("%S") then add(tonumber(id), nm) end end
            else
                local nm, id2 = line:match("^(%D.-)%s*[,;\t]%s*(%d+)$")
                if nm and tonumber(id2) and tonumber(id2) > 0 and tonumber(id2) < 2 ^ 24 then add(tonumber(id2), nm) else skipped = skipped + 1 end
            end
        end
    end
    for id, l in pairs(list) do if #l == 0 then list[id] = nil; items = items - 1 end end
    local d, key = srdb(), srKey()
    d[key] = { list = list, source = source == "site" and "site" or "paste", at = num(call(_G.time)) or 0 }
    d.cur = key
    local keys = {}
    for k, v in pairs(d) do if k ~= "cur" and type(v) == "table" then keys[#keys + 1] = k end end
    table.sort(keys, function(a, b) return (d[a].at or 0) > (d[b].at or 0) end)
    for i = SR_KEYS + 1, #keys do d[keys[i]] = nil end
    local n = 0
    for _ in pairs(people) do n = n + 1 end
    return { items = items, people = n, skipped = skipped }
end
function R.SR(id)
    local d = srdb()
    local e = d.cur and d[d.cur]
    local l = type(e) == "table" and type(e.list) == "table" and e.list[num(id) or -1]
    local out = {}
    for _, n in ipairs(type(l) == "table" and l or {}) do out[#out + 1] = n end
    return out
end
function R.SRClear() local d = srdb(); if d.cur then d[d.cur] = nil end d.cur = nil end
local function srCounts()
    local d = srdb()
    local e = d.cur and d[d.cur]
    if type(e) ~= "table" or type(e.list) ~= "table" then return 0, 0, nil end
    local n, ppl, p = 0, 0, {}
    for _, l in pairs(e.list) do n = n + 1; for _, x in ipairs(l) do if not p[x:lower()] then p[x:lower()] = true; ppl = ppl + 1 end end end
    return n, ppl, e.at
end

---- the session
function R.Session() return sess end
local function draft(text)
    if chatLocked() then return false end
    local ch = call(_G.IsInRaid) and "/raid " or "/p "
    call(_G.ChatFrame_OpenChat, ch .. text)
    return true
end
-- o = { min, max, secs, only = { name = true } } -> the session | nil, why
function R.Open(link, o)
    o = o or {}
    if not R.CanLead() then return nil, "not leader" end
    if type(link) ~= "string" or link == "" then return nil, "no item" end
    local lo, hi = num(o.min) or 1, num(o.max) or 100
    if lo < 0 or hi < lo or hi > 1000000 then return nil, "bad range" end
    local secs = math.max(SESS_MIN, math.min(SESS_MAX, num(o.secs) or 30))
    local t = gtime()
    if sess then R.Close() end -- the previous item's winner is logged before it is replaced
    sess = { link = link, id = idOf(link), min = lo, max = hi, opensAt = t, closesAt = t + secs, results = {}, wrong = {}, only = o.only }
    local mine = sess
    if _G.C_Timer and _G.C_Timer.After then _G.C_Timer.After(secs + 1, function() if sess == mine then expire() end end) end -- logs without the Tracker open
    sess.drafted = draft(string.format(o.again and L["Re-roll for %s (%.0f-%.0f), %.0fs"] or L["Roll for %s (%.0f-%.0f), %.0fs"], link, lo, hi, secs))
    return sess
end
-- CHAT_MSG_SYSTEM: true when a roll was counted. Returns at once with no session open.
function R.OnSystem(msg)
    local s = sess
    if not s or s.closed then return false end
    msg = NS(msg)
    if type(msg) ~= "string" or chatLocked() then return false end
    local name, v, lo, hi = R.ParseRoll(msg)
    if not name then return false end
    local who = memberOf(name)
    if not who or gtime() > s.closesAt or s.results[who] then return false end
    if s.only and not s.only[who] then return false end
    if lo ~= s.min or hi ~= s.max then s.wrong[who] = true; return false end
    s.results[who] = { roll = v, at = gtime() }
    s.wrong[who] = nil
    return true
end
-- rows sorted by roll, the top among the eligible: { rows = { {name, roll, wrong, grey, left} }, winner, ties = {names}, sr }
function R.Standing()
    expire()
    local s = sess
    if not s then return nil end
    local here = members()
    local function inGroup(n) for _, m in ipairs(here) do if same(m, n) then return true end end return false end
    local sr = R.SR(s.id)
    local function reserved(n) for _, x in ipairs(sr) do if same(x, n) then return true end end return false end
    local anyRes = false
    for n in pairs(s.results) do if reserved(n) then anyRes = true end end
    local rows = {}
    for n, r in pairs(s.results) do rows[#rows + 1] = { name = n, roll = r.roll, grey = anyRes and not reserved(n) or nil, left = not inGroup(n) or nil } end
    for n in pairs(s.wrong) do if not s.results[n] then rows[#rows + 1] = { name = n, wrong = true, left = not inGroup(n) or nil } end end
    table.sort(rows, function(a, b)
        if (a.roll or -1) ~= (b.roll or -1) then return (a.roll or -1) > (b.roll or -1) end
        return a.name < b.name
    end)
    local top, ties = nil, {}
    for _, r in ipairs(rows) do
        if r.roll and not r.grey then
            if not top then top = r.roll end
            if r.roll == top then ties[#ties + 1] = r.name end
        end
    end
    local st = { rows = rows, ties = ties, sr = anyRes or nil }
    if #ties == 1 then st.winner, st.top = ties[1], top; st.ties = {} elseif #ties > 1 then st.top = top end
    return st
end
-- NOTE: winner names here are local. Any future server export (TorporSync) must map a non-guild winner to "Non-guild <Class>" (privacy rule).
local function ledgerAdd(rec)
    local H = ns.History
    local e = H and H.Live and H.Live()
    if not e then return end
    e.ledger = type(e.ledger) == "table" and e.ledger or {}
    if #e.ledger >= LEDGERCAP then return end
    e.ledger[#e.ledger + 1] = rec
end
-- close the window now (the button, or the timer ran out): a decided item goes into the ledger once
local function logWinner(s, st)
    if st and st.winner and not s.logged then
        s.logged = true
        pcall(ledgerAdd, { id = s.id, link = s.link, boss = "?", how = st.sr and "softres" or "session", winner = st.winner, roll = st.top,
            picks = { need = 0, greed = 0, pass = 0 }, at = num(call(_G.time)) })
    end
end
function R.Close()
    local s = sess
    if not s then return nil end
    s.closed = true
    logWinner(s, R.Standing())
    return s
end
expire = function() if sess and not sess.closed and gtime() > sess.closesAt then R.Close() end end -- the window ran out: closed, and logged
-- another round between the tied names only (a draft; nothing decided)
function R.RerollTied()
    local s = sess
    local st = s and R.Standing()
    if not st or #st.ties < 2 then return nil, "no tie" end
    local only = {}
    for _, n in ipairs(st.ties) do only[n] = true end
    return R.Open(s.link, { min = s.min, max = s.max, only = only, again = true })
end
-- "announce winner": a button click only. Not while chat is locked or a fight is on (the Governor).
function R.AnnounceClick()
    local s = sess
    local st = s and R.Standing()
    if not st or not st.winner or chatLocked() then return false end
    R.Close() -- the window closes first: a late roll cannot change what is announced, and the item is logged
    local G = ns.Governor
    if G and G.MayComm and not G.MayComm() then return false end
    local ch = call(_G.IsInRaid) and "RAID" or "PARTY"
    local ok = pcall(_G.SendChatMessage, string.format(L["Winner of %s: %s (%.0f)"], s.link, st.winner, st.top or 0), ch)
    return ok
end
function R.Hint()
    if chatLocked() then return L["Roll after the fight"] end
    expire()
    if not sess then return "" end
    if sess.closed then return L["Closed"] end
    return string.format("%.0fs", math.max(0, sess.closesAt - gtime()))
end
-- the Tracker window's lines { text, r, g, b }: only for someone who may lead
function R.SessionLines()
    local s = sess
    if not s or not R.CanLead() then return {} end
    local st = R.Standing()
    local name = (type(s.link) == "string" and s.link:match("%[(.-)%]")) or ("item " .. tostring(s.id or "?"))
    local out = { { string.format(L["Roll: %s (%.0f-%.0f) · %s"], name, s.min, s.max, R.Hint()), 1, 0.82, 0 } }
    for i, r in ipairs(st.rows) do
        if i > 6 then out[#out + 1] = { string.format(L["+%.0f more"], #st.rows - 6), 0.6, 0.6, 0.6 }; break end
        local txt = r.name .. "  " .. (r.wrong and L["wrong range"] or string.format("%.0f", r.roll)) .. (r.left and ("  " .. L["left"]) or "")
        if r.grey or r.wrong or r.left then out[#out + 1] = { txt, 0.5, 0.5, 0.5 } else out[#out + 1] = { txt, 1, 1, 1 } end
    end
    if st.winner then out[#out + 1] = { string.format(L["Winner: %s (%.0f)"], st.winner, st.top or 0) .. (st.sr and ("  " .. L["soft-reserve"]) or ""), 0.2, 1, 0.2 }
    elseif #st.ties > 1 then out[#out + 1] = { string.format(L["Tie: %s"], table.concat(st.ties, ", ")) .. "  " .. L["re-roll tied"], 1, 0.5, 0.2 } end
    return out
end

---------------------------------------------------------------- master looter panel (4.20, F108)
-- When you are the master looter (GetLootMethod) and the loot window is open, the Rolls view (the roll-bar stack) also lists the loot items with
-- their soft-reserve holders (F046) and, per item, the candidates: SR holders first, then by raid attendance (kills seen / kills this run, kept on
-- this character only). A click on a candidate row calls GiveMasterLoot(slot, candidateIndex): one give per hardware click, never in combat, and the
-- slot's item and the candidate's name are read again at click time. forever_api is "unknown": every API is nil-checked and pcall'd, and without
-- them the panel says "Master loot not available". Pure logic (match, order, attendance) is separate so tests run it without a client.
local ML_ITEMS, ML_SHOW, ML_CANDS, ATT_CAP = 16, 6, 40, 60
local function isMasterLooter()
    local method, pid, rid = call(_G.GetLootMethod)
    if method ~= "master" then return false end
    if pid == 0 then return true end
    return type(rid) == "number" and rid > 0 and call(_G.UnitIsUnit, "raid" .. rid, "player") and true or false
end
-- the lines of the loot window: { {slot, link, id, name, sr = {names}} }
function R.MLItems()
    local out = {}
    local n = math.min(num(call(_G.GetNumLootItems)) or 0, ML_ITEMS * 4)
    for i = 1, n do
        local lk = call(_G.GetLootSlotLink, i)
        local kind = call(_G.GetLootSlotType, i)
        if type(lk) == "string" and lk ~= "" and (kind == nil or kind == 1) and #out < ML_ITEMS then
            local id = idOf(lk)
            out[#out + 1] = { slot = i, link = lk, id = id, name = lk:match("%[(.-)%]") or ("item " .. tostring(id or "?")), sr = id and R.SR(id) or {} }
        end
    end
    return out
end
-- ok | false, why: "method" (not master loot), "api" (no GiveMasterLoot / candidates on this client), "not looter", "no loot"
function R.MLState()
    local method = call(_G.GetLootMethod)
    if method ~= "master" then return false, "method" end
    if type(_G.GiveMasterLoot) ~= "function" or type(_G.GetMasterLootCandidate) ~= "function" then return false, "api" end
    if not isMasterLooter() then return false, "not looter" end
    if #R.MLItems() == 0 then return false, "no loot" end
    return true
end
-- candidates of a slot: names (dense) and their candidate indexes
function R.MLCands(slot)
    local names, idxs = {}, {}
    for i = 1, ML_CANDS do
        local n = call(_G.GetMasterLootCandidate, slot, i)
        if type(n) == "string" and n ~= "" then names[#names + 1] = n; idxs[#idxs + 1] = i end
    end
    return names, idxs
end
-- the index in names that a (maybe short) name stands for: exact first, then the unique "First Surname" match; ambiguous = nil
function R.MatchCandidate(names, name)
    if type(name) ~= "string" or type(names) ~= "table" then return nil end
    local low = name:lower()
    for i, n in ipairs(names) do if n:lower() == low then return i end end
    local found
    for i, n in ipairs(names) do
        if same(n, name) then if found then return nil end found = i end
    end
    return found
end
-- attendance: { kills, seen = { name = kills attended } }; a higher kill count than last time counts the present roster once
function R.AttendRecord(att, roster, kills)
    if type(att) ~= "table" then att = {} end
    att.kills, att.seen = num(att.kills) or 0, type(att.seen) == "table" and att.seen or {}
    kills = num(kills) or 0
    if kills > att.kills then
        att.kills = kills
        local n = 0
        for _ in pairs(att.seen) do n = n + 1 end
        for _, name in ipairs(roster or {}) do
            if type(name) == "string" and (att.seen[name] or n < ATT_CAP) then
                if not att.seen[name] then n = n + 1 end
                att.seen[name] = (att.seen[name] or 0) + 1
            end
        end
    end
    return att
end
function R.AttendText(att, name)
    if type(att) ~= "table" or (num(att.kills) or 0) <= 0 then return "-" end
    return string.format("%.0f/%.0f", num(type(att.seen) == "table" and att.seen[name]) or 0, att.kills)
end
-- candidates ordered: SR holders first, then more kills attended, then name -> { {name, idx, sr, seen}, absent = {SR names that are no candidate} }
function R.OrderCandidates(names, sr, att, idxs)
    local out, hit = { absent = {} }, {}
    local seen = type(att) == "table" and type(att.seen) == "table" and att.seen or {}
    for i, n in ipairs(names or {}) do
        local isSR
        for _, x in ipairs(sr or {}) do if same(x, n) then isSR = true; hit[x] = true end end
        out[#out + 1] = { name = n, idx = idxs and idxs[i] or i, sr = isSR or nil, seen = num(seen[n]) or 0 }
    end
    for _, x in ipairs(sr or {}) do if not hit[x] then out.absent[#out.absent + 1] = x end end
    table.sort(out, function(a, b)
        if (a.sr and 1 or 0) ~= (b.sr and 1 or 0) then return a.sr and true or false end
        if a.seen ~= b.seen then return a.seen > b.seen end
        return a.name < b.name
    end)
    return out
end
-- a name for anything that leaves this client: guildmates by name, anyone else only as "Non-guild <Class>"
function R.ShareName(name, class)
    local C = ns.Comm
    local ok, guild = pcall(function() return C and C.InGuild and C.InGuild(name) end)
    if ok and guild then return name end
    local c = type(class) == "string" and class ~= "" and (class:sub(1, 1):upper() .. class:sub(2):lower()) or "player"
    return "Non-guild " .. c
end
local function attendance()
    local d = type(_G.TorporSimCharDB) == "table" and _G.TorporSimCharDB
    if not d then return nil end
    local key = srKey()
    if type(d.attend) ~= "table" or d.attend.key ~= key then d.attend = { key = key, kills = 0, seen = {} } end
    local run = ns.Tracker and ns.Tracker.Run and ns.Tracker.Run()
    local k = 0
    for _ in pairs(type(run) == "table" and type(run.kills) == "table" and run.kills or {}) do k = k + 1 end
    if call(_G.IsInRaid) then R.AttendRecord(d.attend, members(), k) end
    return d.attend
end
local function mlLog(link, name)
    pcall(ledgerAdd, { id = idOf(link), link = link, boss = "?", how = "masterloot", winner = name, picks = { need = 0, greed = 0, pass = 0 }, at = num(call(_G.time)) })
end
-- one give, from a click: not in combat; the slot's item and the candidate's name must still be what the row showed
function R.GiveClick(slot, idx, link, name)
    if (_G.InCombatLockdown and call(_G.InCombatLockdown)) or type(_G.GiveMasterLoot) ~= "function" then return false end
    slot, idx = num(slot), num(idx)
    if not slot or not idx or not R.MLState() then return false end
    if call(_G.GetLootSlotLink, slot) ~= link or call(_G.GetMasterLootCandidate, slot, idx) ~= name then return false end
    if not pcall(_G.GiveMasterLoot, slot, idx) then return false end
    mlLog(link, name)
    if R.CouncilClear then R.CouncilClear(idOf(link)) end -- the drop is decided: its votes are done
    return true
end
local MLWHY = { api = "no loot-master calls on this client", method = "the loot method is not master loot", ["not looter"] = "you are not the master looter", ["no loot"] = "no loot window open" }
-- rows for the Rolls view: { text, r, g, b, give = { slot, idx, link, name } }; empty unless master loot is on and the loot window is open
function R.MLRows()
    local ok, why = R.MLState()
    if not ok then
        if why == "api" or type(_G.GetLootMethod) ~= "function" then
            return { { text = L["Master loot not available"] .. " (" .. L[MLWHY[why or "api"] or MLWHY.api] .. ")", r = 0.6, g = 0.6, b = 0.6 } }
        end
        return {}
    end
    local att, out = attendance(), {}
    for _, it in ipairs(R.MLItems()) do
        local head = it.name
        if #it.sr > 0 then head = head .. "  SR: " .. table.concat(it.sr, ", ") end
        out[#out + 1] = { text = head, r = 1, g = 0.82, b = 0 }
        local cl = R.CouncilLine and it.id and R.CouncilLine(it.id)
        local counts = {}
        if cl then
            out[#out + 1] = { text = "  " .. cl, r = 0.5, g = 0.8, b = 1 }
            for _, e in ipairs(R.CouncilTally(R.CouncilVotes(it.id)).list) do counts[e.name] = e.n end
        end
        local names, idxs = R.MLCands(it.slot)
        local list = R.OrderCandidates(names, it.sr, att, idxs)
        for i, c in ipairs(list) do
            if i > ML_SHOW then out[#out + 1] = { text = string.format(L["+%.0f more"], #list - ML_SHOW), r = 0.6, g = 0.6, b = 0.6 }; break end
            local vc = counts[c.name]
            out[#out + 1] = { text = "  > " .. c.name .. (c.sr and ("  " .. L["SR"]) or "") .. "  " .. R.AttendText(att, c.name) .. (vc and string.format("  [%.0f]", vc) or ""),
                r = c.sr and 0.2 or 1, g = 1, b = c.sr and 0.2 or 1, give = { slot = it.slot, idx = c.idx, link = it.link, name = c.name },
                vote = (cl and it.id and R.CouncilMember()) and { id = it.id, name = c.name } or nil }
        end
        if #list.absent > 0 then out[#out + 1] = { text = "  " .. L["SR, not a candidate"] .. ": " .. table.concat(list.absent, ", "), r = 1, g = 0.5, b = 0.2 } end
    end
    return out
end

---- a small paste box for the soft-reserve list (one line per item: "19019: Name, Name"; or "Name,19019" lines from the site)
local srBox
function R.ShowSRBox()
    if not _G.CreateFrame or chatLocked() then return false end
    if not srBox then
        local f = _G.CreateFrame("Frame", "TorporSimSRBox", _G.UIParent, "BackdropTemplate")
        f:SetSize(380, 230); f:SetPoint("CENTER"); f:SetFrameStrata("DIALOG")
        if f.SetBackdrop then f:SetBackdrop({ bgFile = "Interface\\Tooltips\\UI-Tooltip-Background", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border", edgeSize = 12, insets = { left = 3, right = 3, top = 3, bottom = 3 } }) end
        f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOPLEFT", 10, -8); f.title:SetText(L["Soft-reserve list (paste)"])
        f.edit = _G.CreateFrame("EditBox", nil, f); f.edit:SetMultiLine(true); f.edit:SetPoint("TOPLEFT", 10, -28); f.edit:SetSize(360, 160)
        f.edit:SetFontObject("GameFontHighlightSmall"); f.edit:SetAutoFocus(false); f.edit:SetMaxLetters(SR_TEXT_CAP)
        f.edit:SetScript("OnEscapePressed", function() f:Hide() end)
        f.msg = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.msg:SetPoint("BOTTOMLEFT", 10, 10)
        local function btn(label, x, fn)
            local b = _G.CreateFrame("Button", nil, f, "UIPanelButtonTemplate"); b:SetSize(90, 20); b:SetText(label); b:SetPoint("BOTTOMRIGHT", x, 8); b:SetScript("OnClick", fn)
        end
        btn(L["Import"], -8, function()
            local r = R.SRImport(f.edit:GetText() or "")
            f.msg:SetText(r.err and L["Too big"] or string.format(L["%.0f items, %.0f people, %.0f skipped"], r.items, r.people, r.skipped))
        end)
        btn(L["Clear"], -102, function() R.SRClear(); f.edit:SetText(""); f.msg:SetText("") end)
        srBox = f
    end
    srBox:Show()
    return true
end

---- /tsroll [item link] | close | announce | reroll | sr | clear
function R.Slash(msg)
    msg = type(msg) == "string" and msg or ""
    local cmd = msg:match("^(%a+)")
    local function say(t) if _G.print then _G.print("TorporSim: " .. t) end end
    if cmd == "close" then if not R.Close() then say(L["No roll session"]) end
    elseif cmd == "announce" then if not R.AnnounceClick() then say(L["Nothing to announce (no winner, or chat is locked)"]) end
    elseif cmd == "reroll" then local _, why = R.RerollTied(); if why then say(L["No tie to re-roll"]) end
    elseif cmd == "sr" then R.ShowSRBox()
    elseif cmd == "clear" then R.SRClear(); say(L["Soft-reserves cleared"])
    elseif cmd == "council" then
        local sub = msg:match("^%a+%s+(%a+)")
        if sub == "on" then R.SetCouncil(true); say(L["Loot council on: officers Shift-click a candidate in the loot panel to vote"])
        elseif sub == "off" then R.SetCouncil(false); say(L["Loot council off"])
        elseif sub == "clear" then R.CouncilReset(); say(L["Council votes cleared"])
        else say(L["/tsroll council on | off | clear"]) end
    else
        local link = msg:match("(|c%x+|Hitem:.-|h|r)") or msg:match("(|Hitem:.-|h)")
        if not link then say(L["/tsroll <item link> | close | announce | reroll | sr | clear"]); return end
        local _, why = R.Open(link)
        if why == "not leader" then say(L["Only the group leader, an assistant or the looter can open a roll"]) end
    end
    if ns.Tracker and ns.Tracker.Refresh then ns.Tracker.Refresh() end
end
_G.SLASH_TSIMROLL1 = "/tsroll"
if type(_G.SlashCmdList) == "table" then _G.SlashCmdList["TSIMROLL"] = R.Slash end

---- John tools (F300): counts and state only, never a name; the draft and the announce are buttons the player clicks
do
    local Tools = ns.Tools
    if Tools and Tools.Register then
        Tools.Register("rolls.session", { kind = "read", desc = "The /roll session: open or not, how many rolled, wrong-range, tie, whether a winner is decided (no names)",
            returns = "{ open, rolled, wrong, tie, decided, left_secs, softreserved }",
            run = function()
                local s = sess
                if not s then return { open = false } end
                local st = R.Standing()
                local rolled, wrong = 0, 0
                for _ in pairs(s.results) do rolled = rolled + 1 end
                for n in pairs(s.wrong) do if not s.results[n] then wrong = wrong + 1 end end
                return { open = not s.closed and gtime() <= s.closesAt, rolled = rolled, wrong = wrong, tie = #st.ties > 1, decided = st.winner ~= nil,
                    left_secs = math.max(0, math.floor(s.closesAt - gtime())), softreserved = #R.SR(s.id) }
            end })
        Tools.Register("rolls.sr_status", { kind = "read", desc = "The soft-reserve list: how many items and people (never the names)", returns = "{ items, people, at }",
            run = function() local n, p, at = srCounts(); return { items = n, people = p, at = at } end })
        Tools.Register("rolls.sr_import", { kind = "action", desc = "Import a soft-reserve list (lines '19019: Name, Name' or 'Name,19019'); max 2 per person, kept on this character only",
            args = { text = { type = "string", max = SR_TEXT_CAP, req = true } }, returns = "{ items, people, skipped } | { err }",
            run = function(a) return R.SRImport(a.text) end })
        Tools.Register("rolls.session_open", { kind = "prepare", desc = "Prepare a /roll session for an item: a button that puts the draft in the chat box (leader, assistant or looter only)",
            args = { item = { type = "id", req = true }, secs = { type = "number", min = SESS_MIN, max = SESS_MAX } },
            run = function(a)
                if not R.CanLead() then return false end
                local C = ns.Compat
                local lk; if C and C.ItemInfo then lk = select(2, C.ItemInfo(a.item)) end
                return { label = L["Open roll"], click = function() R.Open(type(lk) == "string" and lk or ("item:" .. a.item), { secs = a.secs }) end }
            end })
        Tools.Register("rolls.announce", { kind = "prepare", desc = "Prepare the 'announce winner' button for the decided /roll (sent only when the player clicks it)",
            run = function()
                local st = sess and R.Standing()
                if not st or not st.winner then return false end
                return { label = L["Announce winner"], click = function() R.AnnounceClick() end }
            end })
        Tools.Register("rolls.ml_status", { kind = "read", desc = "Master looter panel: whether master loot is usable, how many loot items and how many have soft-reserves (no names)",
            returns = "{ available, why, items, softreserved }",
            run = function()
                local ok, why = R.MLState()
                local items = ok and R.MLItems() or {}
                local sr = 0
                for _, it in ipairs(items) do if #it.sr > 0 then sr = sr + 1 end end
                return { available = ok and true or false, why = why, items = #items, softreserved = sr }
            end })
        Tools.Register("rolls.ml_give", { kind = "prepare", desc = "Prepare a button that hands one loot slot's item to one candidate (master looter only; the give happens on the player's click, never in combat)",
            args = { slot = { type = "id", req = true }, candidate = { type = "string", max = 40, req = true } },
            run = function(a)
                if (_G.InCombatLockdown and call(_G.InCombatLockdown)) or not R.MLState() then return false end
                local lk = call(_G.GetLootSlotLink, a.slot)
                local names, idxs = R.MLCands(a.slot)
                local i = R.MatchCandidate(names, a.candidate)
                if type(lk) ~= "string" or not i then return false end
                local who, idx = names[i], idxs[i]
                return { label = L["Give loot"], click = function() R.GiveClick(a.slot, idx, lk, who) end }
            end })
    end
end

---------------------------------------------------------------- loot council voting (4.20, F346; optional raid mode, off by default)
-- Officers (group leader / assistants) vote for one candidate per drop; each voter's body is their whole state ("1001=Name;1002=Name"), sent
-- on the raid lane of RaidHelp.lua (kind "O"): that lane holds the message while chat messaging is locked and sends it after the fight. Only
-- votes from officers who are in my group count. The tally feeds the master looter panel (a council line per item and a [n] on each candidate
-- row); the give stays the looter's own click. Votes live in memory for this session only (nothing is saved or uploaded); names are group members.
local C_ITEMS, C_VOTERS, C_NAME = 16, 40, 40
R.COUNCIL_KIND = "O" -- the lane kinds in use: K kicks, C cooldown shares, V versions, P prep, B blessings (RaidHelp.lua, Raid.lua, Blessings.lua): never reuse one
local cvotes, cmine, corder = {}, {}, {} -- [itemId] = { [voter] = name }; mine = { [itemId] = name }; item ids in the order first seen
local lane
local function cchar() if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end return _G.TorporSimCharDB end
function R.CouncilOn() return cchar().council == true end
function R.CouncilReset() cvotes, cmine, corder = {}, {}, {} end
function R.SetCouncil(on)
    cchar().council = on and true or false
    if not on then
        local had = next(cmine) ~= nil
        R.CouncilReset()
        local ln = lane()
        if ln then
            if ln.pending then ln.pending[R.COUNCIL_KIND] = nil end -- a vote held during lockdown must not go out after "off"
            if had and ln.Send then ln.Send(R.COUNCIL_KIND, "") end -- peers forget my seat
        end
    end
    return true
end
local function cleanName(n)
    if type(n) ~= "string" or n == "" or #n > C_NAME or n:find("[;=|%c]") then return nil end
    return n
end
function R.CouncilEncode(mine)
    local ids = {}
    for id in pairs(type(mine) == "table" and mine or {}) do if num(id) then ids[#ids + 1] = id end end
    table.sort(ids)
    local out = {}
    for i, id in ipairs(ids) do
        local n = cleanName(mine[id])
        if n and i <= C_ITEMS then out[#out + 1] = string.format("%.0f=%s", id, n) end
    end
    return table.concat(out, ";")
end
function R.CouncilDecode(body)
    local out, n = {}, 0
    if type(body) ~= "string" then return out end
    for id, name in body:gmatch("(%d+)=([^;]*)") do
        if n >= C_ITEMS then break end
        local nm = cleanName(name)
        if nm and not out[tonumber(id)] then out[tonumber(id)] = nm; n = n + 1 end
    end
    return out
end
-- votes = { voter = candidate } -> { list = { {name, n} most votes first }, top = the one leader or nil, tie, total }
function R.CouncilTally(votes)
    local counts, total = {}, 0
    for _, name in pairs(type(votes) == "table" and votes or {}) do counts[name] = (counts[name] or 0) + 1; total = total + 1 end
    local list = {}
    for name, n in pairs(counts) do list[#list + 1] = { name = name, n = n } end
    table.sort(list, function(a, b) if a.n ~= b.n then return a.n > b.n end return a.name < b.name end)
    local tie = #list > 1 and list[1].n == list[2].n
    return { list = list, top = (list[1] and not tie) and list[1].name or nil, tie = tie and true or false, total = total }
end
local function councilMember() return (call(_G.UnitIsGroupLeader, "player") or call(_G.UnitIsGroupAssistant, "player")) and true or false end
R.CouncilMember = councilMember
-- the votes of one item; a voter who left the group or is no officer any more no longer counts
function R.CouncilVotes(itemId)
    local seat, out = cvotes[num(itemId) or -1], {}
    local RH, me = ns.RaidHelp, unitName("player")
    for voter, name in pairs(seat or {}) do
        local u = voter ~= me and RH and RH.UnitOf and RH.UnitOf(voter)
        if voter == me then if councilMember() then out[voter] = name end
        elseif u and RH.Lead and RH.Lead(u) then out[voter] = name end
    end
    return out
end
function R.CouncilClear(itemId) local id = num(itemId); if id and cvotes[id] then cvotes[id] = {}; cmine[id] = nil end end
local function cseat(id)
    id = num(id)
    if not id then return nil end
    if not cvotes[id] then
        if #corder >= C_ITEMS then local old = table.remove(corder, 1); cvotes[old] = nil; cmine[old] = nil end
        cvotes[id] = {}; corder[#corder + 1] = id
    end
    return cvotes[id]
end
function lane() local RH = ns.RaidHelp; return RH and RH.Lane end
function R.CouncilVote(itemId, name)
    itemId, name = num(itemId), cleanName(name)
    if not (R.CouncilOn() and itemId and name and councilMember()) then return false end
    local seat = cseat(itemId)
    if not seat then return false end
    cmine[itemId] = name
    local me = unitName("player")
    if me then seat[me] = name end
    local ln = lane()
    if ln and ln.Send then ln.Send(R.COUNCIL_KIND, R.CouncilEncode(cmine)) end
    return true
end
local function onCouncilBody(sender, body)
    if not R.CouncilOn() or type(sender) ~= "string" then return end
    local RH = ns.RaidHelp
    local u = RH and RH.UnitOf and RH.UnitOf(sender)
    if not (u and RH.Lead and RH.Lead(u)) then return end
    for _, seat in pairs(cvotes) do seat[sender] = nil end -- the body is the sender's whole state
    for id, name in pairs(R.CouncilDecode(body)) do
        local seat = cseat(id)
        local n = 0
        for _ in pairs(seat or {}) do n = n + 1 end
        if seat and (seat[sender] or n < C_VOTERS) then seat[sender] = name end
    end
end
-- what a click on a panel row does: Shift on a vote row votes, Shift with the council on never gives, otherwise a give
function R.RowAction(row, shift)
    if row.vote and shift then return "vote" end
    if shift and R.CouncilOn() then return nil end
    if row.give then return "give" end
end
function R.CouncilRegister()
    local ln = lane()
    if ln and ln.handlers then ln.handlers[R.COUNCIL_KIND] = onCouncilBody end
end
R.CouncilRegister()
-- the panel rows of one loot item: the council line (nil when the mode is off)
function R.CouncilLine(itemId)
    if not R.CouncilOn() then return nil end
    local t = R.CouncilTally(R.CouncilVotes(itemId))
    if t.total == 0 then return L["Council: no votes yet"] end
    if t.tie then return string.format(L["Council: tie (%.0f votes)"], t.total) end
    return string.format(L["Council: %s (%.0f of %.0f votes)"], t.top, t.list[1].n, t.total)
end

do -- John tools (F300): counts only; the vote itself is the officer's click
    local Tools = ns.Tools
    if Tools and Tools.Register then
        Tools.Register("rolls.council_status", { kind = "read", desc = "Loot council voting: on or off, how many items have votes, how many votes I cast (no names)",
            returns = "{ on, items, my_votes, officer }",
            run = function()
                local items, mine = 0, 0
                for _ in pairs(cvotes) do items = items + 1 end
                for _ in pairs(cmine) do mine = mine + 1 end
                return { on = R.CouncilOn(), items = items, my_votes = mine, officer = R.CouncilMember() }
            end })
        Tools.Register("rolls.set_council", { kind = "action", desc = "Switch the optional loot council voting on or off (off forgets this session's votes)",
            args = { on = { type = "boolean", req = true } }, run = function(a) return R.SetCouncil(a.on) end })
        Tools.Register("rolls.council_vote", { kind = "prepare", desc = "Prepare a button that casts my council vote for one candidate on one loot item (officers only; the officer decides by clicking)",
            args = { item = { type = "id", req = true }, candidate = { type = "string", max = 40, req = true } },
            run = function(a)
                if not (R.CouncilOn() and R.CouncilMember()) or not cleanName(a.candidate) then return false end
                return { label = L["Cast council vote"], click = function() R.CouncilVote(a.item, a.candidate) end }
            end })
    end
end

---------------------------------------------------------------- events
function R.OnEvent(ev, a1, a2)
    if ev == "START_LOOT_ROLL" then
        R.OnStart(num(a1))
        if num(a1) then newBar(num(a1), num(a2)); R.PaintBars() end
    elseif ev == "LOOT_HISTORY_UPDATE_DROP" then if R.OnDrop(num(a1), num(a2)) then R.PaintBars() end
    elseif ev == "CHAT_MSG_SYSTEM" then if sess and not sess.closed and R.OnSystem(a1) and ns.Tracker and ns.Tracker.Refresh then ns.Tracker.Refresh() end
    elseif ev == "LOOT_OPENED" or ev == "LOOT_SLOT_CLEARED" or ev == "LOOT_CLOSED" then R.PaintBars()
    elseif ev == "GROUP_LEFT" then R.CouncilReset()
    elseif ev == "CANCEL_LOOT_ROLL" then R.open[num(a1) or -1] = nil
    elseif ev == "GET_ITEM_INFO_RECEIVED" or ev == "ITEM_DATA_LOAD_RESULT" then -- a "Thinking" roll: the item (or what you wear) is here now
        if ns.Level and ns.Level.OnItemLoaded then ns.Level.OnItemLoaded(num(a1)) end -- whichever frame hears the event first
        local any = false
        for rollID, o in pairs(R.open) do
            if o.a and o.a.verdict == "wait" and not o.done then
                local f = R.Facts(rollID)
                if f then o.f = f; advise(o); R.TryAuto(rollID); any = true end
            end
        end
        if any then repaint() end
    end
end
local GW = ns.Governor and ns.Governor.wrap or function(_, fn) return function(...) pcall(fn, ...) end end -- Governor.lua breaker
if type(_G.hooksecurefunc) == "function" and type(_G.RollOnLoot) == "function" then
    _G.hooksecurefunc("RollOnLoot", GW("Rolls", function(rollID, kind) R.OnRoll(rollID, kind) end))
end
if type(_G.CreateFrame) == "function" then
    local f = _G.CreateFrame("Frame")
    if f and f.RegisterEvent then
        for _, e in ipairs({ "START_LOOT_ROLL", "CANCEL_LOOT_ROLL", "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT", "LOOT_HISTORY_UPDATE_DROP", "CHAT_MSG_SYSTEM", "GROUP_LEFT", "LOOT_OPENED", "LOOT_SLOT_CLEARED", "LOOT_CLOSED" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", GW("Rolls", function(_, ev, a1, a2) R.OnEvent(ev, a1, a2) end))
    end
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("rolls.milestone", { kind = "read", desc = "Open loot rolls with John's verdict and whether each is a levelling milestone (first 4)",
        returns = "{ on, rolls = { { id, verdict, milestone } } }",
        run = function()
            local out, ids = {}, {}
            for rid in pairs(R.open) do ids[#ids + 1] = rid end
            table.sort(ids)
            for i = 1, math.min(#ids, 4) do
                local o = R.open[ids[i]]
                local m = o.a and R.Milestone(o.f, o.a)
                out[#out + 1] = { id = o.f.id, verdict = o.a and o.a.verdict, milestone = m and m.kind or nil }
            end
            return { on = opt("rollMilestone", true), rolls = out }
        end })
    Tools.Register("rolls.set_milestone", { kind = "action", desc = "Turn the levelling-milestone tint in roll advice on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) local S = ns.Settings; if S and S.Set then S.Set("rollMilestone", a.on) end; return true end })
end

return R
