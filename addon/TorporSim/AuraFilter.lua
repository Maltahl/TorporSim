-- TorporSim: aura filter engine (F369, spec wow-forever-cleanroom/specs/plater-auras.md s4/4b, PATTERNS 10.9).
-- Rules are client aura-container groups, not Lua decisions: each group = a filter string of client tokens ("|"-joined, "!" negates)
-- + candidate filters (include/exclude spell IDs and dispel types, isStealable, nameplateShowPersonal, maxDuration) + a max count.
-- The client picks the auras of each group even when they are secret. Rows: A (debuffs on enemies / buffs+debuffs per direction),
-- B (buffs), S (special side column). Groups stay disjoint: each later group of a side carries "!" of the categories already claimed.
-- Consumers (Nameplates F322, UnitFrames F319, later RaidFrames and the trigger tools) call Prebuild(n) at load (the sets build in
-- 100 ms slices behind the loading screen), then Acquire(parent, unit, kind, hostile) / Release(set). DispelGlow and BarColours put
-- aura slots on a health bar (layout as logic: no Lua reads). Without CustomAuraContainerTemplate the Lua path Scan() is used instead.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local AF = {}
ns.AuraFilter = AF
AF.TEMPLATE, AF.SLICE_MS, AF.GROUPS_MIN = "CustomAuraContainerTemplate", 100, 8
AF.MAX = { A = 8, B = 4, S = 3 }
AF.SIZE = { A = { 22, 16 }, B = { 18, 14 }, S = { 26, 26 } }
-- probe (s11): the Enum value for "never secret" is not in the ledger; without it every list entry counts as "may not show in combat"
AF.NEVER_SECRET = _G.Enum and _G.Enum.SpellAuraSecrecy and _G.Enum.SpellAuraSecrecy.NeverSecret or nil

local TOKENS = {}
for _, t in ipairs({ "HELPFUL", "HARMFUL", "PLAYER", "RAID", "RAID_IN_COMBAT", "INCLUDE_NAME_PLATE_ONLY", "IMPORTANT", "CROWD_CONTROL",
    "BIG_DEFENSIVE", "EXTERNAL_DEFENSIVE", "RAID_PLAYER_DISPELLABLE", "CANCELABLE" }) do TOKENS[t] = true end
-- row S categories in priority order; side per direction (hostile, friendly); tok = a client token, dispel = a dispel-type candidate
AF.CATS = {
    { key = "cc", tok = "CROWD_CONTROL", h = "HARMFUL", f = "HARMFUL" },
    { key = "bigdef", tok = "BIG_DEFENSIVE", h = "HELPFUL", f = "HELPFUL" },
    { key = "extdef", tok = "EXTERNAL_DEFENSIVE", h = "HELPFUL", f = "HELPFUL" },
    { key = "purge", tok = "RAID_PLAYER_DISPELLABLE", h = "HELPFUL", f = "HARMFUL" },
    { key = "enrage", dispel = "Enrage", h = "HELPFUL", f = "HELPFUL" },
    { key = "magic", dispel = "Magic", h = "HELPFUL", f = "HARMFUL" },
}
AF.KINDS = { "enemyNpc", "enemyPlayer", "friendly", "player", "target", "focus", "party", "pvpAura" }
AF.Custom = {} -- kind -> function(hostile) -> groups: a module that owns its own fixed groups (ClassHelp PvP panel, F283)
-- ClassHelp loads before this file, so the PvP panel's groups are bound here, lazily (the kind works while the feature is off)
AF.Custom.pvpAura = function(hostile)
    local P = ns.ClassHelp and ns.ClassHelp.Pvp
    return P and P.Groups(hostile) or {}
end
local DEF = { mode = "auto", a = "blizzard", b = false, raid = false, s = { cc = true } }
local KIND_DEF = { friendly = { b = "mine" }, player = { b = "mine" }, party = { b = "mine" } }
AF.LISTS = { black = true, track = true, special = true, specialMine = true }
AF.LIST_MAX = 200 -- per list: SavedVariables stay bounded

local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function secret(v) local f = _G.issecretvalue; return f ~= nil and f(v) == true end
local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.auraFilter) ~= "table" then d.auraFilter = {} end
    d = d.auraFilter
    if type(d.kinds) ~= "table" then d.kinds = {} end
    if type(d.lists) ~= "table" then d.lists = {} end
    for k in pairs(AF.LISTS) do if type(d.lists[k]) ~= "table" then d.lists[k] = {} end end
    return d
end

---------------------------------------------------------------- settings: per frame kind + the shared lists
function AF.Kind(kind)
    local o, out = db().kinds[kind] or {}, {}
    for k, v in pairs(DEF) do out[k] = v end
    for k, v in pairs(KIND_DEF[kind] or {}) do out[k] = v end
    for k, v in pairs(o) do out[k] = v end
    if type(out.s) == "table" then local s = {}; for k, v in pairs(out.s) do s[k] = v end; out.s = s end -- callers may edit it: never DEF's
    return out
end
function AF.SetKind(kind, t)
    local o = db().kinds[kind] or {}
    for k, v in pairs(t) do o[k] = v end
    db().kinds[kind] = o
    AF.Reapply()
end
function AF.List(name) return AF.LISTS[name] and db().lists[name] or nil end
function AF.ListAdd(name, id)
    if not AF.LISTS[name] or type(id) ~= "number" or id < 1 or id ~= math.floor(id) then return nil end
    local l = db().lists[name]
    for _, v in ipairs(l) do if v == id then return true end end
    if #l >= AF.LIST_MAX then return nil end
    l[#l + 1] = id
    table.sort(l)
    AF.Reapply()
    return true
end
function AF.ListRemove(name, id)
    local l = AF.List(name)
    if not l then return nil end
    for i = #l, 1, -1 do if l[i] == id then table.remove(l, i) end end
    AF.Reapply()
    return true
end

---------------------------------------------------------------- filter strings
function AF.Split(s) local out = {}; for t in tostring(s):gmatch("[^|]+") do out[#out + 1] = t end; return out end
-- tokens -> "A|B|!C" | nil when a token is unknown
function AF.Filter(list)
    for _, t in ipairs(list) do if not TOKENS[(t:gsub("^!", ""))] then return nil end end
    return table.concat(list, "|")
end

local function concat(...)
    local out = {}
    for _, l in ipairs({ ... }) do for _, v in ipairs(l) do out[#out + 1] = v end end
    return out
end

-- group list for one frame kind and direction: { { row = "A"|"B"|"S", filter =, cand = {}, max = } } in priority order
function AF.Groups(kind, hostile)
    if AF.Custom[kind] then return AF.Custom[kind](hostile) end
    local k, L = AF.Kind(kind), db().lists
    local out = {}
    local claims = { HELPFUL = { toks = {}, dispel = {} }, HARMFUL = { toks = {}, dispel = {} } }
    local listed = concat(L.black, L.track, L.special, L.specialMine)
    -- add one group; a group whose positive token is already claimed by its side would only repeat it: skipped
    local function add(row, side, toks, cand, include)
        local c = claims[side]
        for _, t in ipairs(toks) do if c.toks[t] then return end end
        local f, seen = { side }, {}
        for _, t in ipairs(toks) do f[#f + 1] = t; seen[t] = true end
        cand = cand or {}
        if not include then -- include groups need no "!": every other group drops the listed IDs instead
            for _, t in ipairs(c.toks) do if not seen["!" .. t] then f[#f + 1] = "!" .. t end end
            if #c.dispel > 0 and not cand.includeDispelTypes then cand.excludeDispelTypes = concat(c.dispel) end
        end
        local ex = include and L.black or listed -- include groups only drop the blacklist; the rest drop every listed ID
        if #ex > 0 then cand.excludeSpellIDs = concat(ex) end
        out[#out + 1] = { row = row, filter = AF.Filter(f), cand = cand, max = AF.MAX[row] }
    end
    local function claim(side, cat)
        local c = claims[side]
        if cat.tok then c.toks[#c.toks + 1] = cat.tok; c.toks[cat.tok] = true else c.dispel[#c.dispel + 1] = cat.dispel end
    end
    local manual = k.mode == "manual"
    -- row S: the categories the player turned on, then the special lists (always, also in manual mode)
    if not manual then
        for _, cat in ipairs(AF.CATS) do
            if type(k.s) == "table" and k.s[cat.key] then
                local side = hostile and cat.h or cat.f
                add("S", side, { cat.tok }, cat.dispel and { includeDispelTypes = { cat.dispel } } or nil)
                claim(side, cat)
            end
        end
    end
    if #L.special > 0 then add("S", "HARMFUL", {}, { includeSpellIDs = concat(L.special) }, true) end
    if #L.specialMine > 0 then add("S", "HARMFUL", { "PLAYER" }, { includeSpellIDs = concat(L.specialMine) }, true) end
    -- the tracklist: debuffs on enemies (row A), buffs on friends (row B): the directions the client matches spell IDs in
    local trackRow = hostile and "A" or "B"
    local function track() if #L.track > 0 then add(trackRow, hostile and "HARMFUL" or "HELPFUL", {}, { includeSpellIDs = concat(L.track) }, true) end end
    if hostile then
        track()
        if not manual then
            if k.a == "mine" then add("A", "HARMFUL", { "PLAYER" })
            else -- "as Blizzard": Blizzard's own plate set first, then the rest of mine
                add("A", "HARMFUL", { "PLAYER", "IMPORTANT" }, { nameplateShowPersonal = true })
                add("A", "HARMFUL", { "PLAYER", "!IMPORTANT" }, { nameplateShowPersonal = true })
            end
            if k.raid then add("A", "HARMFUL", { "RAID_IN_COMBAT", "!PLAYER" }) end
            if k.b == "all" then add("B", "HELPFUL", {})
            elseif k.b then
                add("B", "HELPFUL", { "INCLUDE_NAME_PLATE_ONLY" }, { isStealable = true })
                add("B", "HELPFUL", { "IMPORTANT" }, { isStealable = false })
            end
        end
    else
        if not manual then
            add("A", "HARMFUL", { "RAID_PLAYER_DISPELLABLE" })
            add("A", "HARMFUL", k.a == "all" and { "!RAID_PLAYER_DISPELLABLE" } or { "RAID_IN_COMBAT", "!RAID_PLAYER_DISPELLABLE" })
        end
        track()
        if not manual and k.b then
            add("B", "HELPFUL", k.b == "all" and {} or { "PLAYER" })
            if k.raid then add("B", "HELPFUL", { "RAID_IN_COMBAT", "!PLAYER" }) end
        end
    end
    return out
end

-- split a spell list by C_Secrets.GetSpellAuraSecrecy: never-secret IDs match in both directions, the rest "may not show in combat"
function AF.SecretSplit(ids)
    local never, maybe = {}, {}
    local C = _G.C_Secrets
    for _, id in ipairs(ids or {}) do
        local ok, s = false, nil
        if C and C.GetSpellAuraSecrecy then ok, s = pcall(C.GetSpellAuraSecrecy, id) end
        if ok and AF.NEVER_SECRET ~= nil and s == AF.NEVER_SECRET then never[#never + 1] = id else maybe[#maybe + 1] = id end
    end
    return never, maybe
end

---------------------------------------------------------------- containers
local hasC
function AF.HasContainers()
    if hasC == nil then
        local X = _G.C_XMLUtil
        local ok, info = false, nil
        if X and X.GetTemplateInfo then ok, info = pcall(X.GetTemplateInfo, AF.TEMPLATE) end
        hasC = ok and info ~= nil
        if hasC then local CA = _G.C_AddOns; if CA and CA.LoadAddOn then pcall(CA.LoadAddOn, "Blizzard_AuraContainer") end end
    end
    return hasC
end
local missing = {} -- container methods this client lacks (probe: they are not in the generated ledger)
local function call(o, m, ...)
    local f = o and o[m]
    if type(f) ~= "function" then missing[m] = true; return nil end
    local ok, r = pcall(f, o, ...)
    if not ok then missing[m] = tostring(r):sub(1, 80) end
    return r
end

local free, active, built, want, driver = {}, {}, 0, 0, nil
local need -- largest group count per row over every kind and direction (pre-size)
local function sizes()
    if need then return need end
    need = { A = AF.GROUPS_MIN, B = AF.GROUPS_MIN, S = AF.GROUPS_MIN }
    for _, kind in ipairs(AF.KINDS) do
        for _, h in ipairs({ true, false }) do
            local n = {}
            for _, g in ipairs(AF.Groups(kind, h)) do n[g.row] = (n[g.row] or 0) + 1 end
            for r, v in pairs(n) do if v > need[r] then need[r] = v end end
        end
    end
    return need
end
local function newContainer(parent, row, n)
    local ok, c = pcall(_G.CreateFrame, "AuraContainer", nil, parent or _G.UIParent, AF.TEMPLATE)
    if not ok or type(c) ~= "table" then hasC = false; return nil end
    call(c, "EnableMouse", false)
    c.tsimGroups = 0
    local w, h = (AF.SIZE[row] or AF.SIZE.A)[1], (AF.SIZE[row] or AF.SIZE.A)[2]
    for i = 1, n or 0 do
        call(c, "AddAuraGroup", "g" .. i, { filter = "HELPFUL", maxCount = 0, elementWidth = w, elementHeight = h, candidateFilters = {} })
        call(c, "SetAuraGroupEnabled", "g" .. i, false)
        c.tsimGroups = i
    end
    call(c, "Hide")
    return c
end
local function buildSet()
    local n, set = sizes(), {}
    for _, row in ipairs({ "A", "B", "S" }) do
        set[row] = newContainer(nil, row, n[row])
        if not set[row] then return nil end
    end
    built = built + 1
    return set
end

-- re-target one container: per group filter, candidates, max, then enabled (always last); surplus groups off, never removed
local function apply(c, groups, row)
    local n = 0
    for i, g in ipairs(groups) do
        local key = "g" .. i
        if i > c.tsimGroups then
            if inCombat() then break end -- ponytail: a group past the pre-size waits for the next out-of-combat apply
            local sz = AF.SIZE[row] or AF.SIZE.A
            call(c, "AddAuraGroup", key, { filter = g.filter, maxCount = g.max, elementWidth = sz[1], elementHeight = sz[2], candidateFilters = g.cand })
            c.tsimGroups = i
        end
        call(c, "SetAuraGroupFilterString", key, g.filter)
        call(c, "SetAuraGroupCandidateFilters", key, g.cand)
        call(c, "SetAuraGroupMaxCount", key, g.max)
        call(c, "SetAuraGroupEnabled", key, true)
        n = i
    end
    for i = n + 1, c.tsimGroups do call(c, "SetAuraGroupEnabled", "g" .. i, false) end
end
local function applySet(set)
    local rows = { A = {}, B = {}, S = {} }
    for _, g in ipairs(AF.Groups(set.kind, set.hostile)) do local r = rows[g.row]; r[#r + 1] = g end
    for _, row in ipairs({ "A", "B", "S" }) do
        local c = set[row]
        call(c, "SetParent", set.parent)
        apply(c, rows[row], row)
        call(c, "SetUnit", set.unit)
        call(c, "Show")
        call(c, "SetEnabled", #rows[row] > 0)
    end
end

-- build pooled sets in slices of SLICE_MS per frame, out of combat (consumers call this at load: it runs behind the loading screen)
function AF.Step()
    if not AF.HasContainers() or inCombat() then return end
    local clock = _G.debugprofilestop or function() return 0 end
    local t0 = clock()
    while built < want do
        local s = buildSet()
        if not s then want = built; break end
        free[#free + 1] = s
        if clock() - t0 >= AF.SLICE_MS then break end
    end
    if built >= want and driver then call(driver, "SetScript", "OnUpdate", nil) end
end
function AF.Prebuild(n)
    if not AF.HasContainers() then return end
    want = math.max(want, n or 0)
    need = nil
    if not driver and _G.CreateFrame then local ok, f = pcall(_G.CreateFrame, "Frame"); driver = ok and f or nil end
    if driver and built < want then call(driver, "SetScript", "OnUpdate", function() AF.Step() end) end
    AF.Step()
end
function AF.Built() return built end
function AF.Free() return #free end

-- a pooled set { A, B, S } shown on parent for unit; nil without containers (use Scan) or when the pool is empty in combat
function AF.Acquire(parent, unit, kind, hostile)
    if not AF.HasContainers() then return nil end
    local set = table.remove(free)
    if not set then
        if inCombat() then return nil end
        set = buildSet()
        if not set then return nil end
    end
    set.parent, set.unit, set.kind, set.hostile = parent, unit, kind, hostile and true or false
    active[set] = true
    applySet(set)
    return set
end
function AF.Release(set)
    if not set or not active[set] then return end
    active[set] = nil
    for _, row in ipairs({ "A", "B", "S" }) do
        call(set[row], "SetEnabled", false); call(set[row], "Hide"); call(set[row], "SetParent", _G.UIParent)
    end
    free[#free + 1] = set
end
local pending = false
-- settings changed: re-target every shown set (in combat: once combat ends)
function AF.Reapply()
    need = nil
    if inCombat() then pending = true; return end
    pending = false
    for set in pairs(active) do applySet(set) end
end

---------------------------------------------------------------- aura slots on a health bar
local WHITE = "Interface\\Buttons\\WHITE8X8"
local function slotBase(f)
    call(f, "EnableMouse", false)
    call(f, "EnableMouseMotion", false)
    if not inCombat() then call(f, "SetCollapsesLayout", true) end -- IsProtectedFunction: only here, out of combat (probe)
end

-- dispel glow: slot 1 = dispellable and not Enrage, slot 2 = Enrage. The art is built inside initialize (the slot frame locks after it).
-- unit: the container reads this unit's auras (out of combat; re-aim later with c:SetUnit, also out of combat)
AF.GLOW = { dispel = { 0.2, 0.6, 1 }, enrage = { 1, 0.25, 0.1 } }
function AF.DispelGlow(bar, hostile, unit)
    if not AF.HasContainers() then return nil end
    local c = newContainer(bar, "S", 0)
    if not c then return nil end
    call(c, "SetAllPoints", bar)
    local filter = (hostile and "HELPFUL" or "HARMFUL") .. "|RAID_PLAYER_DISPELLABLE"
    for _, s in ipairs({ { "dispel", { excludeDispelTypes = { "Enrage" } } }, { "enrage", { includeDispelTypes = { "Enrage" } } } }) do
        local col = AF.GLOW[s[1]]
        call(c, "AddAuraSlot", s[1], { filter = filter, candidateFilters = s[2], initialize = function(f) pcall(function()
            slotBase(f)
            local t = f:CreateTexture(nil, "BACKGROUND")
            t:SetPoint("TOPLEFT", bar, "TOPLEFT", -3, 3); t:SetPoint("BOTTOMRIGHT", bar, "BOTTOMRIGHT", 3, -3)
            t:SetColorTexture(col[1], col[2], col[3], 0.8)
            local ag = f:CreateAnimationGroup()
            ag:SetLooping("BOUNCE")
            local a = ag:CreateAnimation("Alpha")
            a:SetFromAlpha(0.35); a:SetToAlpha(1); a:SetDuration(0.6)
            ag:Play() -- runs while the slot is hidden too; only drawn when the client shows the slot
        end) end })
    end
    if unit then call(c, "SetUnit", unit) end
    call(c, "Show")
    return c
end

-- per-aura bar colours, layout as logic: rule i = { spell, r, g, b } (first wins). Slot i stands on foot i, foot i+1 stands on slot i's
-- top; a slot collapses when hidden. Colour i is masked by a mask laid over slot i's frame, which covers the bar only when slot i is
-- shown and no earlier slot is (an earlier shown slot lifts it off the bar). No Lua reads, so it works on secret auras.
-- ponytail: no pandemic state; add the third mask on a pandemic sub-frame when a consumer needs it
local bars = setmetatable({}, { __mode = "k" })
function AF.BarColours(bar, rules, hostile)
    if not AF.HasContainers() then return nil end
    local c = bars[bar]
    if not c then
        c = newContainer(bar, "S", 0)
        if not c then return nil end
        c.colours, c.feet, c.frames = {}, {}, {}
        call(c, "SetAllPoints", bar)
        call(c, "Show")
        bars[bar] = c
    end
    local filter = (hostile and "HARMFUL" or "HELPFUL") .. "|PLAYER"
    for i, rule in ipairs(rules) do
        local cand = { includeSpellIDs = { rule.spell } }
        local col = c.colours[i]
        if col then
            call(c, "SetAuraSlotCandidateFilters", "c" .. i, cand)
        elseif not inCombat() then -- slots are only ever added, out of combat
            local foot = _G.CreateFrame("Frame", nil, bar, "DisableUntrustedLayoutScriptsTemplate")
            foot:SetSize(1, 1)
            foot:SetPoint("BOTTOMLEFT", c.frames[i - 1] or c.feet[i - 1] or bar, c.frames[i - 1] and "TOPLEFT" or "BOTTOMLEFT")
            c.feet[i] = foot
            local tex = bar:CreateTexture(nil, "ARTWORK", nil, 2)
            tex:SetAllPoints((bar.GetStatusBarTexture and bar:GetStatusBarTexture()) or bar)
            local mask = bar:CreateMaskTexture()
            mask:SetTexture(WHITE, "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
            tex:AddMaskTexture(mask)
            col = { tex = tex, mask = mask }
            c.colours[i] = col
            call(c, "AddAuraSlot", "c" .. i, { filter = filter, candidateFilters = cand, initialize = function(f) pcall(function()
                slotBase(f)
                f:ClearAllPoints()
                f:SetPoint("BOTTOMLEFT", foot, "BOTTOMLEFT")
                f:SetSize(bar:GetWidth(), bar:GetHeight())
                mask:SetAllPoints(f)
                c.frames[i] = f
                local nxt = c.feet[i + 1]
                if nxt then nxt:ClearAllPoints(); nxt:SetPoint("BOTTOMLEFT", f, "TOPLEFT") end
            end) end })
        else break end
        col.tex:SetColorTexture(rule.r or 1, rule.g or 1, rule.b or 1, 1)
    end
    for i = #rules + 1, #c.colours do call(c, "SetAuraSlotCandidateFilters", "c" .. i, { includeSpellIDs = { 0 } }) end -- matches nothing
    return c
end

---------------------------------------------------------------- Lua path (no containers): client tokens it knows + our data pack
local CLIENT = { PLAYER = true, RAID = true, INCLUDE_NAME_PLATE_ONLY = true, CANCELABLE = true }
local CC = { "stun", "incapacitate", "fear", "charm", "silence", "pacify", "disarm", "root" }
local DISPEL = { MAGE = { Curse = 1 }, DRUID = { Curse = 1, Poison = 1 }, PRIEST = { Magic = 1, Disease = 1 },
    PALADIN = { Magic = 1, Poison = 1, Disease = 1 }, SHAMAN = { Poison = 1, Disease = 1 }, WARLOCK = { Magic = 1 } }
local PURGE = { PRIEST = { Magic = 1 }, SHAMAN = { Magic = 1 }, WARLOCK = { Magic = 1 }, HUNTER = { Enrage = 1 } }
local function class() local f = _G.UnitClass; if not f then return nil end; local _, c = f("player"); return c end
local TEST = {
    IMPORTANT = function(a) local C = _G.C_Spell; return C and C.IsSpellImportant and C.IsSpellImportant(a.spellId) and true or false end,
    CROWD_CONTROL = function(a)
        local GD = ns.GD
        if GD and GD.AuraHas then for _, c in ipairs(CC) do if GD.AuraHas(a.spellId, c) then return true end end end
        return false
    end,
    BIG_DEFENSIVE = function(a)
        local U, GD = _G.C_UnitAuras, ns.GD
        return (U and U.AuraIsBigDefensive and U.AuraIsBigDefensive(a.spellId)) or (GD and GD.AuraHas and GD.AuraHas(a.spellId, "immunity")) or false
    end,
    EXTERNAL_DEFENSIVE = function() return false end, -- ponytail: no data for it; the container path has the token
    PLAYER = function(a) return a.isFromPlayerOrPlayerPet and true or false end,
}
local function has(list, v) for _, x in ipairs(list or {}) do if x == v then return true end end return false end
local function pass(a, g, hostile, toks)
    for _, t in ipairs(toks) do
        local neg, name = t:sub(1, 1) == "!", t:gsub("^!", "")
        local fn = TEST[name]
        if name == "RAID_PLAYER_DISPELLABLE" then
            local set = (hostile and PURGE or DISPEL)[class() or ""] or {}
            fn = function(x) return (x.dispelName and set[x.dispelName] or (hostile and x.isStealable)) and true or false end
        end
        if fn and (neg or not CLIENT[name]) and fn(a) == neg then return false end
    end
    local c = g.cand
    if c.includeSpellIDs and not has(c.includeSpellIDs, a.spellId) then return false end
    if c.excludeSpellIDs and has(c.excludeSpellIDs, a.spellId) then return false end
    if c.includeDispelTypes and not has(c.includeDispelTypes, a.dispelName) then return false end
    if c.excludeDispelTypes and a.dispelName and has(c.excludeDispelTypes, a.dispelName) then return false end
    if c.isStealable ~= nil and (a.isStealable and true or false) ~= c.isStealable then return false end
    if c.nameplateShowPersonal ~= nil and (a.nameplateShowPersonal and true or false) ~= c.nameplateShowPersonal then return false end
    if c.maxDuration and not (a.duration and a.duration > 0 and a.duration <= c.maxDuration) then return false end
    return true
end
local function byTime(x, y)
    local a, b = x.expirationTime or 0, y.expirationTime or 0
    if (a == 0) ~= (b == 0) then return b == 0 end -- permanent auras last
    return a < b
end
local scans, seen, tmp = {}, {}, {}
-- -> { A = { auraData }, B = {}, S = {} } (reused per unit and kind). Secret auras are skipped: Lua cannot judge them.
function AF.Scan(unit, kind, hostile)
    local key = tostring(unit) .. ":" .. tostring(kind)
    local out = scans[key] or { A = {}, B = {}, S = {} }
    scans[key] = out
    for _, r in pairs(out) do for i = #r, 1, -1 do r[i] = nil end end
    for k in pairs(seen) do seen[k] = nil end
    local U = _G.C_UnitAuras
    local get = U and U.GetAuraDataByIndex
    if type(get) ~= "function" then return out end
    for _, g in ipairs(AF.Groups(kind, hostile)) do
        local toks = AF.Split(g.filter)
        local cf = { toks[1] }
        for i = 2, #toks do
            local t = toks[i]
            if CLIENT[t] then cf[#cf + 1] = t elseif t == "RAID_IN_COMBAT" then cf[#cf + 1] = "RAID" end
        end
        local filter = table.concat(cf, "|")
        for i = #tmp, 1, -1 do tmp[i] = nil end
        for i = 1, 255 do
            local ok, a = pcall(get, unit, i, filter)
            if not ok or not a then break end
            if not secret(a.spellId) and not secret(a.auraInstanceID) and not secret(a.expirationTime)
                and not secret(a.dispelName) and not secret(a.duration) and not secret(a.icon) and not seen[a.auraInstanceID] and pass(a, g, hostile, toks) then
                tmp[#tmp + 1] = a
            end
        end
        table.sort(tmp, byTime)
        local row = out[g.row]
        for i = 1, math.min(#tmp, g.max or #tmp) do
            row[#row + 1] = tmp[i]; seen[tmp[i].auraInstanceID] = true
        end
    end
    return out
end

---------------------------------------------------------------- /tsim dump auras (spec s11 probe 1)
function AF.DumpLines()
    local lines = { "template: " .. tostring(AF.HasContainers()) .. ", sets built " .. built .. ", free " .. #free }
    if AF.HasContainers() and not inCombat() then
        local c = newContainer(nil, "A", 0)
        if c then
            local acc, ref = {}, {}
            for t in pairs(TOKENS) do
                local ok = pcall(c.AddAuraGroup, c, "p" .. t, { filter = "HELPFUL|" .. t, maxCount = 1, candidateFilters = {} })
                if ok then acc[#acc + 1] = t else ref[#ref + 1] = t end
            end
            table.sort(acc); table.sort(ref)
            lines[#lines + 1] = "tokens ok: " .. table.concat(acc, " ")
            lines[#lines + 1] = "tokens refused: " .. table.concat(ref, " ")
        end
    end
    local m = {}
    for k, v in pairs(missing) do m[#m + 1] = k .. (v == true and "" or (" (" .. v .. ")")) end
    table.sort(m)
    lines[#lines + 1] = "missing methods: " .. (#m > 0 and table.concat(m, ", ") or "none")
    return lines
end

---------------------------------------------------------------- John tools (F300)
local TL = ns.Tools
if TL and TL.Register then
    local kindArg = { type = "enum", values = AF.KINDS, req = true }
    TL.Register("auras.groups", { kind = "read", desc = "The aura groups (row, client filter string) a frame kind shows",
        args = { kind = kindArg, friendly = { type = "boolean" } }, returns = "{ { r = row, f = filter } }",
        run = function(a)
            local out = {}
            for i, g in ipairs(AF.Groups(a.kind, not a.friendly)) do if i <= 16 then out[i] = { r = g.row, f = g.filter } end end
            return out
        end })
    TL.Register("auras.state", { kind = "read", desc = "Aura engine state: containers available, pooled sets built and free",
        returns = "{ containers, built, free }", run = function() return { containers = AF.HasContainers(), built = built, free = #free } end })
    local listArg = { type = "enum", values = { "black", "track", "special", "specialMine" }, req = true }
    TL.Register("auras.list_add", { kind = "action", desc = "Add a spell ID to an aura list (black = hide, track = always show, special = side column)",
        args = { list = listArg, spell = { type = "id", req = true } }, run = function(a) return AF.ListAdd(a.list, a.spell) and true or false end })
    TL.Register("auras.list_remove", { kind = "action", desc = "Remove a spell ID from an aura list",
        args = { list = listArg, spell = { type = "id", req = true } }, run = function(a) return AF.ListRemove(a.list, a.spell) and true or false end })
    TL.Register("auras.set_mode", { kind = "action", desc = "Automatic (client categories + lists) or manual (lists only) auras for a frame kind",
        args = { kind = kindArg, mode = { type = "enum", values = { "auto", "manual" }, req = true } },
        run = function(a) AF.SetKind(a.kind, { mode = a.mode }); return true end })
end

---------------------------------------------------------------- events: re-target after combat
if _G.CreateFrame then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" and f.RegisterEvent then
        pcall(f.RegisterEvent, f, "PLAYER_REGEN_ENABLED")
        pcall(f.SetScript, f, "OnEvent", function() if pending then pcall(AF.Reapply) end end)
    end
end

return AF
