-- TorporSim: mana efficiency per spell rank (F260; clean-room spec naowh-spell-efficiency, behaviour only). One tooltip line on mana
-- spells (amount, per mana, per second, per mana per second) and a rank table with a star on the best known rank per mana (the
-- decision input of the downrank updater, F043). Amount = the client's own description digits (it already carries spell power,
-- talents and Forever's downrank penalty); a spell whose digits are ambiguous gets no line: better none than wrong.
-- Not built yet (needs the wago builder, spec 7): the data fallback and the two mana-saving talent rules, so a spell whose
-- description is unreadable, or the "use my power/talents" settings turned off, shows nothing.
-- Forever rules: GetSpellPowerCost cached out of combat (per character, TorporSimCharDB.spellCost), no line while stats are secret,
-- memoised per spell (no loop on hover), %.0f never %d, ASCII only (the font lacks check, approx and arrow), post-calls only.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local E = {}
ns.SpellEff = E

local GCD = 1.5
local MANA = 0 -- Enum.PowerType.Mana
-- weapon-damage shots and seal/judgement procs: no line (spec 4, leave out). Names are ours, from the spec text.
local EXCLUDED = { ["Steady Shot"] = true, ["Aimed Shot"] = true, ["Auto Shot"] = true, ["Multi-Shot"] = true, ["Arcane Shot"] = true,
    ["Judgement"] = true, ["Seal of Righteousness"] = true, ["Seal of Command"] = true }
-- area spells: the numbers are per target and say so
local AREA = { ["Arcane Explosion"] = true, ["Prayer of Healing"] = true, ["Tranquility"] = true, ["Hellfire"] = true,
    ["Blizzard"] = true, ["Rain of Fire"] = true, ["Consecration"] = true, ["Hurricane"] = true, ["Volley"] = true }

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end; return nil end
local function opt(k, d)
    local S = ns.Settings
    if S and S.Get then local v = S.Get(k); if v ~= nil then return v end end
    local o = _G.TorporSimDB and _G.TorporSimDB.settings
    if type(o) == "table" and o[k] ~= nil then return o[k] end
    return d
end
local function statsSecret() return ns.StatsSecret and ns.StatsSecret() or false end
if not ns.StatsSecret then -- Export.lua defines it; keep a local copy so the module stands alone
    ns.StatsSecret = function()
        local C = _G.C_Secrets
        if not (C and type(C.ShouldUnitStatsBeSecret) == "function") then return false end
        local ok, v = pcall(C.ShouldUnitStatsBeSecret)
        return ok and v == true
    end
end

local TTL = 2 -- seconds a computed spell stays valid: spell power (auras, gear) changes without an event we can trust
local memo, memoT, costRT, asked = {}, {}, {}, {}
function E.Reset() memo, memoT, costRT = {}, {}, {} end -- `asked` survives: no RequestLoadSpellData loops
local function clock() local t = call(_G.GetTime); return type(t) == "number" and t or 0 end

---------------------------------------------------------------- amount from the description
-- plain digits only. Group separators (comma, dot, space, no-break, narrow no-break) need exactly three digits after; a comma or
-- dot with one or two digits after is the decimal mark.
local GROUPS = { [","] = true, ["."] = true, [" "] = true, ["\194\160"] = true, ["\226\128\175"] = true }
local function numbers(s)
    local out, i, n = {}, 1, #s
    while i <= n do
        local c = s:sub(i, i)
        if c:match("%d") then
            local j = i
            while j <= n and s:sub(j, j):match("%d") do j = j + 1 end
            local int = s:sub(i, j - 1)
            while true do
                local sep
                for _, w in ipairs({ "\226\128\175", "\194\160", ",", ".", " " }) do if s:sub(j, j + #w - 1) == w then sep = w; break end end
                if not sep then break end
                local d3 = s:match("^(%d%d%d)", j + #sep)
                if d3 and GROUPS[sep] and #int <= 3 and not s:sub(j + #sep + 3, j + #sep + 3):match("%d") then
                    int = int .. d3; j = j + #sep + 3
                else break end
            end
            local v = tonumber(int)
            local sep = s:sub(j, j)
            if (sep == "," or sep == ".") then
                local frac = s:match("^(%d%d?)%f[%D]", j + 1)
                if frac then v = v + tonumber(frac) / (10 ^ #frac); j = j + 1 + #frac end
            end
            out[#out + 1] = v
            i = j
        else i = i + 1 end
    end
    return out
end
E.Numbers = numbers

-- the one amount in a description: a range gives its middle; with the duration known, the number equal to it is dropped;
-- anything else (several unrelated numbers) is ambiguous -> nil
function E.ParseAmount(desc, dur)
    if type(desc) ~= "string" or secret(desc) then return nil end
    local n = numbers(desc)
    if dur then
        for i, v in ipairs(n) do if v == dur then table.remove(n, i); break end end
    end
    if #n == 1 then return n[1] end
    -- a range needs its "to" (or a dash): two numbers that merely sit in the text ("8 over 12 sec" with no known duration) are ambiguous
    if #n == 2 and n[1] <= n[2] and (desc:find("%d%s*to%s*%d") or desc:find("%d%s*%-%s*%d")) then return (n[1] + n[2]) / 2 end
    return nil
end

-- a parsed amount under 90% of the table estimate is a per-tick number or yards: rejected. No estimate: accepted as is.
function E.Accept(amount, estimate)
    if type(amount) ~= "number" then return nil end
    if estimate and amount < estimate * 0.9 then return nil end
    return amount
end

-- over-time wording (digits plus "over N sec"): true when the description says the amount is spread over a duration
function E.IsOverTime(desc) return type(desc) == "string" and not secret(desc) and desc:find("over%s+[%d%.,]+%s*sec") ~= nil end

-- classic sub-20 coefficient penalty (for the data fallback): 1 - (20 - spell level) x 0.0375 for spells learned under 20
function E.Penalty(spellLevel)
    spellLevel = tonumber(spellLevel) or 20
    if spellLevel >= 20 then return 1 end
    return 1 - (20 - spellLevel) * 0.0375
end

---------------------------------------------------------------- cost (cached per character)
local function charDB()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.spellCost) ~= "table" then d.spellCost = {} end
    return d.spellCost
end
function E.Cost(id)
    if costRT[id] ~= nil then return costRT[id] or nil end
    if not inCombat() then
        local t = call(_G.C_Spell and _G.C_Spell.GetSpellPowerCost, id)
        if type(t) == "table" and not secret(t) then
            for _, p in ipairs(t) do
                if type(p) == "table" and not secret(p.type) and p.type == MANA and not secret(p.cost) and type(p.cost) == "number" and p.cost > 0 then
                    charDB()[id] = p.cost; costRT[id] = p.cost
                    return p.cost
                end
            end
            costRT[id] = false -- readable and no mana cost: no line
            return nil
        end
    end
    local c = charDB()[id]
    if type(c) == "number" then return c end
    return nil
end

---------------------------------------------------------------- one spell
local function spellName(id) local n = call(_G.C_Spell and _G.C_Spell.GetSpellName, id); return (type(n) == "string" and not secret(n)) and n or nil end
local function spellRank(id)
    local r = call(_G.C_Spell and _G.C_Spell.GetSpellSubtext, id)
    if type(r) == "string" and not secret(r) and r ~= "" then return r end
    local req = _G.C_Spell and _G.C_Spell.RequestLoadSpellData
    if req and not asked[id] then asked[id] = true; call(req, id) end -- shown when SPELL_DATA_LOAD_RESULT arrives
    return nil
end

-- -> { id, name, rank, amount, mana, perMana, perSec, perManaSec, area } | nil; memoised per spell, nothing allocated on a repeat
function E.Calc(id)
    id = tonumber(id)
    if not id then return nil end
    if statsSecret() then return nil end -- before the memo: nothing computed earlier may show while stats are hidden
    if opt("effUsePower", true) == false or opt("effUseTalents", true) == false then return nil end -- fallback maths: not built
    local m = memo[id]
    if m ~= nil and clock() - (memoT[id] or 0) <= TTL then return m or nil end
    local name = spellName(id)
    if not name then return nil end
    if EXCLUDED[name] then memo[id], memoT[id] = false, clock(); return nil end
    local mana = E.Cost(id)
    if not mana then
        if costRT[id] == false then memo[id], memoT[id] = false, clock() end
        return nil
    end
    local desc = call(_G.C_Spell and _G.C_Spell.GetSpellDescription, id)
    if type(desc) ~= "string" or desc == "" or secret(desc) then return nil end -- not loaded yet: try again, remember nothing
    local info = call(_G.C_Spell and _G.C_Spell.GetSpellInfo, id)
    if type(info) ~= "table" or secret(info) then info = {} end
    local cast = (not secret(info.castTime) and tonumber(info.castTime) or 0) / 1000
    local dur = (not secret(info.duration) and tonumber(info.duration)) or nil
    if dur and dur <= 0 then dur = nil end
    local amount = E.ParseAmount(desc, dur)
    if not amount or amount <= 0 then memo[id], memoT[id] = false, clock(); return nil end
    local r = { id = id, name = name, mana = mana, amount = amount, perMana = amount / mana, area = AREA[name] == true }
    if cast > 0 then r.perSec = amount / math.max(cast, GCD)
    elseif dur then r.perSec = amount / dur end
    if r.perSec then r.perManaSec = r.perSec / mana end
    memo[id], memoT[id] = r, clock()
    return r
end

---------------------------------------------------------------- the tooltip line
local out = { "", 1, 1, 1 } -- reused: zero allocation per hover
function E.Line(id)
    local r = E.Calc(id)
    if not r then return nil end
    local d = math.max(0, math.min(2, tonumber(opt("effDecimals", 1)) or 1))
    local f = "%." .. d .. "f"
    local parts = opt("effParts", "eff_both")
    local s = string.format("%.0f", r.amount)
    if r.area then s = s .. "/target" end
    if parts ~= "eff_time" then s = s .. " | " .. string.format(f, r.perMana) .. "/mana" end
    if parts ~= "eff_mana" and r.perSec then
        s = s .. " | " .. string.format(f, r.perSec) .. "/s"
        if parts == "eff_both" then s = s .. " | " .. string.format("%.2f", r.perManaSec) .. "/mana/s" end
    end
    out[1], out[2], out[3], out[4] = s, 0.6, 0.85, 1
    return out
end

local rendered, watched = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" })
function E.Cleared(tip) rendered[tip] = nil end
local function shiftDown() local f = _G.IsShiftKeyDown; return type(f) == "function" and f() and true or false end
-- one line per tooltip build; the guard only exists on tooltips whose OnTooltipCleared/OnHide we hook (else every build draws)
function E.Render(tip, id)
    if type(tip) ~= "table" or not (opt("effLine", false) == true or shiftDown()) then return 0 end
    if tip.IsForbidden then local ok, f = pcall(tip.IsForbidden, tip); if not ok or f then return 0 end end
    if not watched[tip] and type(tip.HookScript) == "function" then
        watched[tip] = true
        pcall(tip.HookScript, tip, "OnTooltipCleared", E.Cleared)
        pcall(tip.HookScript, tip, "OnHide", E.Cleared)
    end
    if watched[tip] and rendered[tip] then return 0 end
    local l = E.Line(id)
    if not l then return 0 end
    rendered[tip] = id
    tip:AddLine(l[1], l[2], l[3], l[4])
    return 1
end

-- the post-call body (Tooltip.lua installs the hook): a spell, or a macro button showing one
function E.OnSpell(tip, data, isMacro)
    local id = data and not secret(data.id) and tonumber(data.id)
    if isMacro then id = E.MacroSpell(tip) end
    if id then return E.Render(tip, id) end
    return 0
end
-- a hovered macro button: GetActionInfo gives "macro", spellID while it shows a spell; no readable slot -> no line
function E.MacroSpell(tip)
    local owner = tip and tip.GetOwner and call(tip.GetOwner, tip)
    local slot = type(owner) == "table" and owner.action
    if type(slot) ~= "number" or secret(slot) then return nil end
    local kind, sid = call(_G.GetActionInfo, slot)
    if kind == "macro" and type(sid) == "number" and not secret(sid) and sid > 0 then return sid end
    return nil
end

---------------------------------------------------------------- the rank table
local function rankNo(s) return tonumber(tostring(s or ""):match("(%d+)")) or 0 end
local function iconOf(id) local t = call(_G.C_Spell and _G.C_Spell.GetSpellTexture, id); return (type(t) == "number" or type(t) == "string") and not secret(t) and t or nil end
-- ids -> groups { name, kind, icon, rows = { {id, rank, amount, mana, perMana, perSec, perManaSec, known, star} } } in name order.
-- One group per name and amount kind (direct / over time); equal rank text under two ids shows once; the star is the best known
-- rank per mana. sort: "rank" (low first, default), or "perMana" / "amount" / "perSec" / "perManaSec" (high first).
function E.Table(ids, sort)
    local by, order = {}, {}
    local isKnown = _G.C_SpellBook and _G.C_SpellBook.IsSpellKnown
    for _, id in ipairs(ids or {}) do
        local r = E.Calc(id)
        if r then
            local rank = spellRank(id)
            if rank then
                local info = call(_G.C_Spell and _G.C_Spell.GetSpellInfo, id)
                local over = (type(info) == "table" and not secret(info.duration) and (tonumber(info.duration) or 0) > 0 and (tonumber(info.castTime) or 0) == 0)
                    or E.IsOverTime(call(_G.C_Spell and _G.C_Spell.GetSpellDescription, id))
                local key = r.name .. "\1" .. (over and "dot" or "direct")
                local g = by[key]
                if not g then g = { name = r.name, kind = over and "over time" or "direct", icon = iconOf(id), rows = {}, seen = {} }; by[key] = g; order[#order + 1] = g end
                if not g.seen[rank] then
                    g.seen[rank] = true
                    local k = isKnown and call(isKnown, id)
                    g.rows[#g.rows + 1] = { id = id, rank = rank, n = rankNo(rank), amount = r.amount, mana = r.mana, perMana = r.perMana, perSec = r.perSec,
                        perManaSec = r.perManaSec, known = k ~= false }
                end
            end
        end
    end
    table.sort(order, function(a, b) if a.name ~= b.name then return a.name < b.name end; return a.kind < b.kind end)
    for _, g in ipairs(order) do
        local best
        for _, row in ipairs(g.rows) do if row.known and (not best or row.perMana > best.perMana) then best = row end end
        if best then best.star = true end
        if sort and sort ~= "rank" then
            table.sort(g.rows, function(a, b) local x, y = a[sort] or 0, b[sort] or 0; if x ~= y then return x > y end; return a.n < b.n end)
        else table.sort(g.rows, function(a, b) return a.n < b.n end) end
        g.seen = nil
    end
    return order
end

-- the Level page block as text lines (icons by texture escape; ASCII star, unknown ranks greyed)
function E.TableText(ids, sort)
    local groups, lines = E.Table(ids, sort), {}
    if #groups == 0 then return { "No mana spells with a readable amount." } end
    for _, g in ipairs(groups) do
        local ic = g.icon and ("|T" .. tostring(g.icon) .. ":14|t ") or ""
        lines[#lines + 1] = ic .. g.name .. (g.kind == "over time" and " (over time)" or "")
        for _, r in ipairs(g.rows) do
            local s = string.format("  %s%s  %.0f | %.1f/mana | %.0f mana", r.star and "* " or "  ", r.rank, r.amount, r.perMana, r.mana)
            if not r.known then s = "|cff808080" .. s .. "|r" end
            lines[#lines + 1] = s
        end
    end
    return lines
end

-- every known spell id in the spellbook (retail-style C_SpellBook; unknown on Forever: see the evidence questions)
function E.KnownIDs()
    local SB, ids, seen = _G.C_SpellBook, {}, {}
    if not (SB and SB.GetNumSpellBookSkillLines and SB.GetSpellBookSkillLineInfo and SB.GetSpellBookItemInfo) then return ids end
    local bank = _G.Enum and _G.Enum.SpellBookSpellBank and _G.Enum.SpellBookSpellBank.Player or 0
    for i = 1, tonumber(call(SB.GetNumSpellBookSkillLines)) or 0 do
        local line = call(SB.GetSpellBookSkillLineInfo, i)
        if type(line) == "table" then
            for j = (line.itemIndexOffset or 0) + 1, (line.itemIndexOffset or 0) + (line.numSpellBookItems or 0) do
                local it = call(SB.GetSpellBookItemInfo, j, bank)
                local sid = type(it) == "table" and not secret(it.spellID) and tonumber(it.spellID)
                if sid and not seen[sid] then seen[sid] = true; ids[#ids + 1] = sid end
            end
        end
    end
    return ids
end

---------------------------------------------------------------- John (F300): reads only; spell numbers, no character names, gold or mail
function E.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) then return end
    TL.Register("spells.efficiency", { kind = "read", desc = "Mana efficiency of one spell rank for the player now (amount, per mana, per second)",
        args = { spell = { type = "id", req = true } }, returns = "{ amount, mana, perMana, perSec, perManaSec } | false (no mana cost, unreadable or stats hidden)",
        run = function(a)
            local r = E.Calc(a.spell)
            if not r then return false end
            return { amount = math.floor(r.amount + 0.5), mana = r.mana, perMana = math.floor(r.perMana * 100 + 0.5) / 100,
                perSec = r.perSec and math.floor(r.perSec * 10 + 0.5) / 10 or nil, perManaSec = r.perManaSec and math.floor(r.perManaSec * 100 + 0.5) / 100 or nil }
        end })
    TL.Register("spells.ranks", { kind = "read", desc = "The known ranks of one spell by name with the best per mana starred (downranking decision)",
        args = { name = { type = "string", req = true, max = 60 } }, returns = "{ { rank, perMana, mana, star } } (empty: unknown spell or no mana)",
        run = function(a)
            local want, ids = a.name:lower(), {}
            for _, id in ipairs(E.KnownIDs()) do local n = spellName(id); if n and n:lower() == want then ids[#ids + 1] = id end end
            local res = {}
            for _, g in ipairs(E.Table(ids)) do
                for _, r in ipairs(g.rows) do
                    if r.known and #res < 12 then res[#res + 1] = { rank = r.rank, perMana = math.floor(r.perMana * 100 + 0.5) / 100, mana = r.mana, star = r.star or nil } end
                end
            end
            return res
        end })
end
E.RegisterTools()

if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and type(f) == "table" and f.RegisterEvent then
        for _, e in ipairs({ "SPELLS_CHANGED", "PLAYER_LEVEL_UP", "TRAIT_CONFIG_UPDATED", "CHARACTER_POINTS_CHANGED", "PLAYER_EQUIPMENT_CHANGED", "SPELL_DATA_LOAD_RESULT" }) do pcall(f.RegisterEvent, f, e) end
        pcall(f.SetScript, f, "OnEvent", function() E.Reset() end) -- costs are re-read out of combat on the next hover
    end
end
return E
