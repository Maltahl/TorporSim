-- Tooltip.lua: the one TorporSim hook on item tooltips (clean-room spec wow-forever-cleanroom/specs/tooltip-budget.md; behaviour
-- studied in PrettyTooltip, VendorPrice, TacoTip, BlackMark (MIT), nothing copied). Providers, in priority order: wanted (rank,
-- BiS, gear set, leveling upgrade: Wanted.lua), price (our AH scans + vendor), source (guild data: instance + boss + drop %, or
-- observed drops), TSM, gear value, second source; with the key held also the price ladder (Market.TipLines), alt counts and
-- the item id. Compact (default): the best 3 lines (Settings tipBudget 2/3/0, 1 in combat), the first tagged "TS", a dim
-- "Alt: more" when lines were dropped. Alt (or Ctrl, or always: tipKey) shows everything and the price mini chart; pressing
-- or releasing the key rebuilds the tooltip (a line cannot be removed). Each provider runs under its own Governor breaker.
-- Comparison, forbidden and secret-size tooltips get nothing. Own data only (TorporSim_Guild, our scans, GetItemInfo).
local _, ns = ...
local TT = {}
ns.Tooltip = TT

local GOLD, DIM = "|cffF0B938", "|cff6b7280"
local G_R, G_G, G_B = 0.6, 0.63, 0.68
local function opt(k) local S = ns.Settings; if S and S.Get then return S.Get(k) end; return nil end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a = pcall(f, ...); if ok then return a end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function pct(p)
    p = tonumber(p) or 0
    if p >= 10 then return string.format("%.0f%%", math.floor(p + 0.5)) end
    return (string.format("%.1f", p):gsub("%.0$", "")) .. "%"
end
local function guildData()
    local GD = ns.GD
    if not (GD and GD.Data) then return nil end
    local ok, d = pcall(GD.Data)
    return ok and type(d) == "table" and d or nil
end

-- item id -> {{inst, lv, boss, p}} over d.inst; built once per guild data table (a reload gives a new table)
local index, indexOf
function TT.Sources(id, d)
    d = d or guildData()
    if not d then return nil end
    if indexOf ~= d then
        index, indexOf = {}, d
        for _, i in ipairs(d.inst or {}) do
            for _, b in ipairs(i.b or {}) do
                for _, l in ipairs(b.l or {}) do
                    if l.id then
                        local t = index[l.id] or {}
                        index[l.id] = t
                        t[#t + 1] = { inst = i.n, lv = i.lv, boss = b.n, p = l.p }
                    end
                end
            end
        end
    end
    return index[tonumber(id)]
end

-- "Starts a quest: <name>" for a world-drop item that starts one (guild data qg.st, from QuestieDB), with your state of that quest;
-- an unconfirmed catalogue row gets the ASCII marker. nil when the item starts no quest we know of.
function TT.StarterLine(id, d)
    d = d or guildData()
    local g = d and type(d.qg) == "table" and d.qg
    local s = g and type(g.st) == "table" and g.st[tonumber(id)]
    if type(s) ~= "table" or not s.q then return nil end
    local e = type(g.q) == "table" and g.q[s.q]
    local J = ns.Journal
    local st = J and J.QuestStatus and J.QuestStatus(s.q)
    local line = "Starts a quest: " .. (e and e.n or ("quest " .. s.q)) .. (st == "done" and " (done)" or st == "log" and " (in your quest log)" or "")
    local T = ns.Theme
    return T and T.Unconfirmed and T.Unconfirmed(line, not s.u) or line
end

local function vendor(id)
    local sell = tonumber((select(11, ns.Compat.ItemInfo(id))))
    return sell and sell > 0 and sell or nil
end
local function grey(t, w) return { t, G_R, G_G, G_B, w } end

---------------------------------------------------------------- providers: fn(id, full) -> { {text, r, g, b, weight} }
-- weight: 1 actionable for me, 2 price, 3 source, 4 detail. The ladder and id providers draw only with the key held.
local P = {}
P.wanted = function(id) return ns.WantedTip and ns.WantedTip(id) or {} end
P.starter = function(id) -- "Starts a quest: ..." (guild quest graph); actionable, so it survives the compact budget
    local sl = opt("guildQuests") ~= false and TT.StarterLine(id)
    return sl and { { sl, 1, 0.82, 0, 1 } } or {}
end
P.recipe = function(id) -- F059: a recipe item you (or an alt) already know, or whose item guild orders want; actionable
    local O = ns.Overlay
    local s = O and O.RecipeStateFor and O.RecipeStateFor(id)
    if not s then return {} end
    return { { O.RecipeLine(s), s.known and 1 or 0.3, s.known and 0.4 or 1, s.known and 0.4 or 0.3, 1 } }
end
-- F361 who can craft X (own characters; Crafts.WhoLines): green "Can craft", gold "Could learn". A recipe item is actionable (who
-- should learn it; compact shows "Could learn" first since F059 already says who knows it), a crafted item is detail.
P.craft = function(id, full)
    local CB = ns.Crafts
    if not (CB and CB.WhoLines) then return {} end
    local can, learn, w = CB.WhoLines(id)
    if not w then return {} end
    local wt = w.recipe and 1 or 3
    local a, b = can and { can, 0.35, 0.86, 0.42, wt }, learn and { learn, 1, 0.82, 0, wt }
    if not full then
        local one = w.recipe and (b or a) or (a or b)
        return one and { one } or {}
    end
    local out = {}
    if a then out[#out + 1] = a end
    if b then out[#out + 1] = b end
    return out
end
P.price = function(id, full)
    local M = ns.Market
    if not M then return {} end
    local A = ns.AH
    local fac, neu = A and A.Latest and A.Mine and A.Latest(A.Mine()), A and A.Latest and A.Latest("Neutral")
    local function lastOf(x) -- the newest point through Market's RMT guard: a gold seller's 90g listing is no market price
        local g = type(x) == "table" and M.GuardedAt and M.GuardedAt(x, id, true)
        return g and (g.mv or g.median) or nil
    end
    local a, n = lastOf(fac), lastOf(neu)
    local st = M.Stats(M.Series(id))
    local v = vendor(id)
    local PH = ns.PriceHistory
    local mine = A and A.Mine and A.Mine()
    local bz = PH and PH.Blizzard and (PH.Blizzard(id, mine) or PH.Blizzard(id, "Neutral")) -- F296: after our scans, marked Blizzard
    if not full then -- one merged line: "AH 1g 20s / vendor 15s"
        local ah = a or (st and st.last)
        local p = {}
        if ah then p[#p + 1] = "AH " .. M.Coin(ah) elseif bz then p[#p + 1] = "AH " .. M.Coin(bz.median) .. " (Blizzard)" end
        if v then p[#p + 1] = "vendor " .. M.Coin(v) end
        return #p > 0 and { grey(table.concat(p, " / "), 2) } or {}
    end
    local out = {}
    if a and n then out[#out + 1] = grey(string.format("Market (%s): %s / (Neutral): %s", tostring(fac.ah or fac.faction), M.Coin(a), M.Coin(n)), 2)
    elseif st then out[#out + 1] = grey("Market (our scan): " .. M.Coin(st.last) .. (M.Trend(st.change7) and ("  " .. M.Trend(st.change7)) or ""), 2) end
    for _, k in ipairs(mine and mine ~= "Neutral" and { mine, "Neutral" } or { "Neutral" }) do local t = PH and PH.BlizzardText and PH.BlizzardText(id, k); if t then out[#out + 1] = grey(t .. (k == "Neutral" and " (Blackwater)" or ""), 2) end end
    if v then out[#out + 1] = grey("Vendor: " .. M.Coin(v), 2) end
    return out
end
P.source = function(id, full)
    if opt("guildDrops") == false then return {} end
    local src = TT.Sources(id)
    local s = src and src[1]
    if s then
        if not full then return { grey(tostring(s.boss) .. ", " .. tostring(s.inst) .. (s.p and (" " .. pct(s.p)) or ""), 3) } end
        return { grey("Dungeon: " .. tostring(s.inst) .. (s.lv and (" (" .. s.lv .. ")") or ""), 3), grey("Boss: " .. tostring(s.boss) .. (s.p and ("  " .. pct(s.p)) or ""), 3) }
    end
    local GD = ns.GD
    local line = GD and GD.DropLine and GD.DropLine(id)
    return line and { grey(line, 3) } or {}
end
-- F075 (spec blackthornes-farmer 3.9): a trade good's best place to farm, from the loaded pack and your own loot; one source line
-- per item, 2 s: the farm and craft lines are scans, so a repeat hover reads the memo (spec tooltip-budget 5)
local memo = {}
local function memoised(name, id, fn)
    local now = tonumber(call(_G.GetTime)) or os.time()
    local k = name .. id
    local m = memo[k]
    if m and now - m.at < 2 and now >= m.at then return m.v end
    local v = fn()
    memo[k] = { at = now, v = v }
    return v
end
function TT.ClearMemo() memo = {} end
local function tradeGood(id)
    local info = { ns.Compat.ItemInfo(id) }
    return info[12] == 7 or info[6] == "Trade Goods"
end
P.farm = function(id)
    return memoised("farm", id, function()
        local F = ns.Farms
        if not (F and F.ItemTipLine and tradeGood(id)) then return {} end
        local line = F.ItemTipLine(id)
        return line and { grey(line, 3) } or {}
    end)
end
-- F075: a known recipe whose craft pays more than selling this reagent (Crafts.lua does the sums); weight 2 like the price
P.craftpays = function(id)
    return memoised("craftpays", id, function()
        local C, M = ns.Crafts, ns.Market
        if not (C and C.TipPays and M and M.Coin and tradeGood(id)) then return {} end -- only reagents can pay more as a craft
        local p = C.TipPays(id)
        if not p then return {} end
        local coin = M.Coin(p.gain)
        local plainCoin = #(tostring(coin):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""))
        local name, room = tostring(p.name), 45 - #"Crafting pays:  +" - plainCoin
        if #name > room then name = name:sub(1, math.max(4, room - 2)) .. ".." end
        return { grey("Crafting pays: " .. name .. " +" .. coin, 2) }
    end)
end
-- F075: a key item of an attunement chain Forever has (Attune.lua); actionable until attuned
P.attune = function(id)
    local A = ns.Attune
    if not (A and A.CHAINS and A.FOREVER) then return {} end
    for _, c in ipairs(A.CHAINS) do
        if c.item == id and A.FOREVER[c.id] then
            local read = A.QuestReader and A.QuestReader()
            local p = read and A.Progress(c, A.Side and A.Side(), read, A.HasItem)
            if not p then return {} end
            if p.done then return { grey("Key for " .. c.name .. ": attuned", 4) } end
            local step, of = tonumber(p.step) or 0, tonumber(p.of) or 1
            return { { "Key for " .. c.name .. (#(c.steps or {}) > 0 and string.format(": step %.0f/%.0f", step, of) or ""), 1, 0.82, 0, 1 } }
        end
    end
    return {}
end
P.tsm = function(id)
    local M = ns.Market
    local tsm = M and M.TSM and M.TSM(id)
    if not (tsm and (tsm.market or tsm.historical)) then return {} end
    local p = {}
    if tsm.market then p[#p + 1] = "TSM market " .. M.Coin(tsm.market) end
    if tsm.historical then p[#p + 1] = "historical " .. M.Coin(tsm.historical) end
    return { grey(table.concat(p, " / "), 4) }
end
P.value = function(id) return ns.ValueTip and ns.ValueTip(id) or {} end
P.specs = function(id) return ns.StatWeights and ns.StatWeights.TipLines(id) or {} end -- F239: one line per spec of your class that gains (option every_spec)
P.source2 = function(id)
    if opt("guildDrops") == false then return {} end
    local src = TT.Sources(id)
    local t = src and src[2]
    if not t then return {} end
    return { grey("Also: " .. tostring(t.inst) .. " - " .. tostring(t.boss) .. (#src > 2 and string.format("  +%.0f more", #src - 2) or ""), 4) }
end
-- key held only: the price ladder (30-day average, stock, seller speed, vendor hint), alt counts, the id
P.ladder = function(id)
    local M = ns.Market
    local extra = M and M.TipLines and M.TipLines(id, true) or {}
    local out = {}
    for i = 2, #extra do out[#out + 1] = grey(extra[i], 4) end -- [1] is the market line the price provider shows
    return out
end
-- F249 "Other specs" (naowh-bis-deltas F, off by default: tipOtherSpecs): the specs of any class, but your own, whose list ranks the item.
-- Class icon + name + rank, the spec named only when two specs of that class list it; 4 entries per line. Reads BiS.lua's index only.
local function icon(class)
    local tc = _G.CLASS_ICON_TCOORDS and _G.CLASS_ICON_TCOORDS[(class or ""):upper()]
    if type(tc) ~= "table" then return "" end
    return string.format("|TInterface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES:14:14:0:0:256:256:%.0f:%.0f:%.0f:%.0f|t",
        tc[1] * 256, tc[2] * 256, tc[3] * 256, tc[4] * 256)
end
function TT.OtherSpecsLines(id)
    local B = ns.BiS
    local rows = B and B.OtherSpecs and B.OtherSpecs(id)
    if not rows then return nil end
    local per = {}
    for _, r in ipairs(rows) do per[r.class] = (per[r.class] or 0) + 1 end
    local out, cur = {}, {}
    for _, r in ipairs(rows) do
        local name = r.class:sub(1, 1):upper() .. r.class:sub(2)
        if per[r.class] > 1 then name = name .. " " .. r.spec end
        cur[#cur + 1] = icon(r.class) .. name .. " #" .. r.rank
        if #cur == 4 then out[#out + 1] = "Other specs: " .. table.concat(cur, ", "); cur = {} end
    end
    if #cur > 0 then out[#out + 1] = "Other specs: " .. table.concat(cur, ", ") end
    return out
end
function TT.OtherSpecsLine(id)
    if opt("tipOtherSpecs") ~= true then return nil end
    local l = TT.OtherSpecsLines(id)
    return l and l[1] or nil
end
P.otherspecs = function(id, full)
    if opt("tipOtherSpecs") ~= true then return {} end
    local ls = TT.OtherSpecsLines(id)
    if not ls then return {} end
    local out = {}
    for i = 1, full and #ls or 1 do out[i] = grey(ls[i], 4) end
    return out
end
-- F359 "you own N on alts" (spec alts-views 4.1): reads the F357 store only. Compact: "Alts: 37 (bank 20, mail 5)"; with the key also
-- up to 4 characters by location and "+k more". Settings: tipAltsSelf/Worn/Mail/AH (locations), tipAltsFaction/Realm (same only);
-- settings.hiddenAlts[key] or the store's chars[key].hidden never counts; the oldest read shows when over 7 days.
TT.ALT_LOCS = { { "bags", "bags" }, { "keyring", "bags" }, { "bank", "bank" }, { "mail", "mail", "tipAltsMail" }, { "ah", "AH", "tipAltsAH" }, { "worn", "worn", "tipAltsWorn" } }
local LOC_ORDER = { "bags", "bank", "mail", "AH", "worn" }
-- item id -> {{k, where, loc, opt, n}}; ponytail: rebuilt when the chars table changes or after 10 s (the store has no change event)
local altIdx, altIdxOf, altIdxAt
local function altIndex(chars, t)
    if altIdx and altIdxOf == chars and t - altIdxAt < 10 then return altIdx end
    altIdx, altIdxOf, altIdxAt = {}, chars, t
    local C = ns.Chars
    if not (C and C.Items) then return altIdx end
    for k, e in pairs(chars) do
        if type(e) == "table" then
            for _, L in ipairs(TT.ALT_LOCS) do
                for _, it in ipairs(C.Items(e, L[1]) or {}) do
                    local id = type(it) == "table" and tonumber(it[1])
                    if id then
                        local r = altIdx[id] or {}
                        altIdx[id] = r
                        r[#r + 1] = { k = k, where = L[1], loc = L[2], opt = L[3], n = tonumber(it[2]) or 1 }
                    end
                end
            end
        end
    end
    return altIdx
end
local function realmOf(e, k) return type(e.realm) == "string" and e.realm ~= "" and e.realm or tostring(k):match("%-([^%-]*)$") end
-- -> { total, by = {loc = n}, rows = {{name, n, by}} (most first), oldest }, now | nil
function TT.AltCounts(id)
    local d = _G.TorporSimDB
    local chars = type(d) == "table" and d.chars
    if type(chars) ~= "table" then return nil end
    local t = tonumber(call(_G.time)) or 0
    local hits = altIndex(chars, t)[tonumber(id)]
    if not hits then return nil end
    local me = ns.CharKey and ns.CharKey()
    local hidden = type(d.settings) == "table" and type(d.settings.hiddenAlts) == "table" and d.settings.hiddenAlts or {}
    local fac = opt("tipAltsFaction") and call(_G.UnitFactionGroup, "player")
    local realm = opt("tipAltsRealm") and ns.RealmName and ns.RealmName()
    local out, rows = { total = 0, by = {}, rows = {} }, {}
    for _, h in ipairs(hits) do
        local e = chars[h.k]
        local ok = h.n > 0 and type(e) == "table" and not hidden[h.k] and not e.hidden and (h.k ~= me or opt("tipAltsSelf")) and (not h.opt or opt(h.opt) ~= false)
            and not (fac and e.faction and e.faction ~= fac) and not (realm and realm ~= "?" and realmOf(e, h.k) ~= realm)
        if ok then
            local r = rows[h.k]
            if not r then
                local full, name = tostring(h.k), tostring(h.k):match("^(.-)%-[^%-]*$") or tostring(h.k)
                if ns.Chars and ns.Chars.DisplayName then full, name = ns.Chars.DisplayName(e, h.k) end
                r = { full = full, name = name, n = 0, by = {} }
                rows[h.k] = r; out.rows[#out.rows + 1] = r
            end
            r.n, r.by[h.loc] = r.n + h.n, (r.by[h.loc] or 0) + h.n
            out.total, out.by[h.loc] = out.total + h.n, (out.by[h.loc] or 0) + h.n
            local at = ns.Chars.LocAt and ns.Chars.LocAt(e, h.where)
            if at and (not out.oldest or at < out.oldest) then out.oldest = at end
        end
    end
    if out.total == 0 then return nil end
    local seen = {}
    for _, r in ipairs(out.rows) do seen[r.name] = (seen[r.name] or 0) + 1 end
    for _, r in ipairs(out.rows) do if seen[r.name] > 1 then r.name = r.full end end -- same name on two realms: show the realm
    table.sort(out.rows, function(x, y) if x.n ~= y.n then return x.n > y.n end; return x.name < y.name end)
    return out, t
end
local function byLoc(by)
    local p = {}
    for _, l in ipairs(LOC_ORDER) do if by[l] then p[#p + 1] = string.format("%s %.0f", l, by[l]) end end
    return table.concat(p, ", ")
end
P.alts = function(id, full)
    local a, t = TT.AltCounts(id)
    if not a then return {} end
    local age = a.oldest and t - a.oldest > 7 * 86400 and string.format(", oldest %.0f d", math.floor((t - a.oldest) / 86400)) or ""
    local out = { grey(string.format("Alts: %.0f (%s)%s", a.total, byLoc(a.by), age), 4) }
    if not full then return out end
    for i = 1, math.min(4, #a.rows) do out[#out + 1] = grey("  " .. a.rows[i].name .. ": " .. byLoc(a.rows[i].by), 4) end
    if #a.rows > 4 then out[#out + 1] = grey(string.format("  +%.0f more", #a.rows - 4), 4) end
    return out
end
-- F387 "Helps <alt> +x% <slot>" (spec blackthornes-equipment section 7, interface only): an unbound item that does nothing for you but is an
-- upgrade for another character you could mail it to (same realm and faction, not hidden, not a skipped crafting alt). Compact: the best
-- alt; with the key: every one (at most 4). "at level N" when the alt must level first. Reads the alt store only; never in combat; the
-- result is kept 10 s per item (scoring an alt rebuilds its weights). Setting tipHelps (default on).
local helpsMemo = {}
local function helpsFor(id)
    local t = tonumber(call(_G.time)) or 0
    local m = helpsMemo[id]
    if m and t - m.t < 10 then return m.list end
    local LV = ns.Level
    local list = LV and LV.HelpsAlts and LV.HelpsAlts(id) or {}
    helpsMemo[id] = { t = t, list = list }
    return list
end
function TT.ForgetHelps() helpsMemo = {} end
if ns.On then ns.On("OWNED", TT.ForgetHelps); ns.On("GEAR", TT.ForgetHelps) end
local function helpsText(h)
    local gain = h.pct and string.format(" +%.0f%%", math.floor(h.pct + 0.5)) or ""
    local at = h.atLevel and string.format(" at level %.0f", h.atLevel) or ""
    return string.format("Helps %s%s %s%s", h.name, gain, h.slotName, at)
end
P.helps = function(id, full)
    if opt("tipHelps") == false or call(_G.InCombatLockdown) then return {} end
    local list = helpsFor(id)
    local out = {}
    for i = 1, math.min(full and 4 or 1, #list) do out[#out + 1] = { helpsText(list[i]), 0.55, 0.8, 1, 3 } end
    return out
end
P.id = function(id) return { grey(string.format("Item ID %.0f", id), 4) } end
-- F270: "Needs Lockpicking N" on a lockbox, red under your skill (rank + modifier), green at or above, grey without the skill.
-- Lockbox -> skill: ItemSparse LockID + Lock (wago DB2 wowf 1.60.1.71309; wow-forever-cleanroom tools/build-naowh-loot-data.mjs).
TT.LOCKBOX = { [4632] = 1, [6354] = 1, [6712] = 1, [7209] = 1, [16882] = 1, [208838] = 1, [4633] = 25, [4634] = 70, [5046] = 70, [6355] = 70,
    [7869] = 70, [16883] = 70, [4636] = 125, [4637] = 175, [13875] = 175, [16884] = 175, [227937] = 175, [4638] = 225, [5758] = 225,
    [5759] = 225, [5760] = 225, [13918] = 250, [16885] = 250, [12033] = 275 }
function TT.Lockpicking()
    local S = _G.C_SkillInfo
    local t = S and S.GetSkillLineInfoByID and call(S.GetSkillLineInfoByID, 633)
    if type(t) ~= "table" or secret(t.skillLineRank) then return nil end
    local r = tonumber(t.skillLineRank)
    return r and r > 0 and r + (tonumber(t.skillLineModifier) or 0) or nil
end
P.lockbox = function(id)
    local need = TT.LOCKBOX[id]
    if not need then return {} end
    local have = TT.Lockpicking()
    if not have then return { grey(string.format("Needs Lockpicking %.0f", need), 1) } end
    local text = string.format("Needs Lockpicking %.0f (you %.0f)", need, have)
    if have < need then return { { text, 1, 0.35, 0.35, 1 } } end
    return { { text, 0.35, 0.86, 0.42, 1 } }
end
-- F248: the best enchant for a worn piece (Enchants.lua); actionable
P.enchant = function(id)
    local E = ns.Enchants
    return E and E.TipLines and E.TipLines(id) or {}
end
TT.providers = P
-- what John may read back (results reach the server): no alt counts or names, no ladder, no ids
TT.JOHN_SAFE = { price = true, source = true, source2 = true, farm = true, craftpays = true, tsm = true, attune = true }
TT.ORDER = { "wanted", "starter", "lockbox", "attune", "recipe", "craft", "craftpays", "price", "source", "farm", "tsm", "value", "enchant", "specs", "source2", "ladder", "otherspecs", "alts", "helps", "id" }
local FULL_ONLY = { ladder = true, id = true } -- F359: the alts total is one compact line (weight 4); its per-character rows need the key

---------------------------------------------------------------- selection
local KEYS = { ALT = { "LALT", "RALT", fn = "IsAltKeyDown", label = "Alt" }, CTRL = { "LCTRL", "RCTRL", fn = "IsControlKeyDown", label = "Ctrl" } }
function TT.Key() local k = opt("tipKey"); return (k == "CTRL" or k == "NONE") and k or "ALT" end
function TT.Full()
    local k = TT.Key()
    if k == "NONE" then return true end
    return call(_G[KEYS[k].fn]) and true or false
end
function TT.Budget()
    local b = tonumber(opt("tipBudget")) or 3
    if call(_G.InCombatLockdown) then b = math.min(b, tonumber(opt("tipCombat")) or 1) end
    return b
end
local function run(name, id, full)
    local G = ns.Governor
    local r
    if G and G.Run then r = G.Run("Tooltip." .. name, P[name], id, full) else local ok, x = pcall(P[name], id, full); r = ok and x or nil end
    return type(r) == "table" and r or {}
end
-- the lines to draw: { {text, r, g, b} }; full = key held, budget = lines in compact mode (default: TT.Budget())
function TT.Lines(id, full, budget, only)
    id = tonumber(id)
    if not id then return {} end
    local all = {}
    for oi, name in ipairs(TT.ORDER) do
        if (full or not FULL_ONLY[name]) and (not only or only[name]) then
            for li, l in ipairs(run(name, id, full)) do
                if type(l) == "table" and type(l[1]) == "string" then all[#all + 1] = { l[1], l[2] or G_R, l[3] or G_G, l[4] or G_B, w = tonumber(l[5]) or 4, o = oi * 100 + li } end
            end
        end
    end
    if full then
        if #all > 0 and not all[1][1]:find("^TorporSim") then table.insert(all, 1, { GOLD .. "TorporSim|r", 1, 1, 1 }) end
        return all
    end
    table.sort(all, function(x, y) if x.w ~= y.w then return x.w < y.w end; return x.o < y.o end)
    local keep = {}
    for i = 1, math.min(budget or TT.Budget(), #all) do keep[i] = all[i] end
    table.sort(keep, function(x, y) return x.o < y.o end)
    if keep[1] and not keep[1][1]:find("^TorporSim") then keep[1][1] = GOLD .. "TS|r " .. keep[1][1] end
    if #keep < #all and #keep > 0 and opt("tipHint") ~= false and TT.Key() ~= "NONE" then
        keep[#keep][1] = keep[#keep][1] .. " " .. DIM .. "(" .. KEYS[TT.Key()].label .. ": more)|r"
    end
    return keep
end

---------------------------------------------------------------- the hook
local rendered, hooked, requested = setmetatable({}, { __mode = "k" }), setmetatable({}, { __mode = "k" }), {}
local COMPARE = { "ShoppingTooltip1", "ShoppingTooltip2", "ItemRefShoppingTooltip1", "ItemRefShoppingTooltip2" }
-- comparison, forbidden and secret-size tooltips get nothing
function TT.CanModify(tip)
    if type(tip) ~= "table" then return false end
    for _, n in ipairs(COMPARE) do if _G[n] == tip then return false end end
    if tip.IsForbidden then local ok, f = pcall(tip.IsForbidden, tip); if not ok or f then return false end end
    if tip.GetWidth then local ok, w = pcall(tip.GetWidth, tip); if not ok or secret(w) then return false end end
    return true
end
local function spark(tip, id, show)
    if not show then if tip.tsimSpark then pcall(tip.tsimSpark.Hide, tip.tsimSpark) end; return end
    local M = ns.Market
    if not (M and M.Chart and _G.CreateFrame) then return end
    pcall(function()
        if not tip.tsimSpark then
            local bg = _G.CreateFrame("Frame", nil, tip)
            bg:SetSize(170, 44); bg:SetPoint("TOPLEFT", tip, "BOTTOMLEFT", 0, -2)
            local t = bg:CreateTexture(nil, "BACKGROUND"); t:SetAllPoints(); t:SetColorTexture(0.05, 0.05, 0.08, 0.9)
            bg.chart = M.Chart(bg, 164, 40, { mini = true }); bg.chart:SetPoint("CENTER")
            tip.tsimSpark = bg
        end
        tip.tsimSpark.chart:Set(M.Series(id)); tip.tsimSpark:Show()
    end)
end
-- draw our block once per tooltip build (a recipe fires the item hook twice: recipe + crafted item). The guard only applies to
-- tooltips whose OnTooltipCleared we hook; elsewhere every build draws (a guard with no clear would drop lines on rebuild).
function TT.Render(tip, id)
    id = tonumber(id)
    if not id or not TT.CanModify(tip) then return 0 end
    if hooked[tip] then
        if rendered[tip] then return 0 end
        rendered[tip] = id
    end
    if not ns.Compat.ItemInfo(id) and not requested[id] then requested[id] = true; ns.Compat.RequestItem(id) end -- the game rebuilds on arrival
    local full = TT.Full()
    local okl, _, lk = pcall(tip.GetItem or function() end, tip) -- the link rides along for providers that need the suffix (Wanted.ValueTip)
    TT.curLink = okl and not secret(lk) and type(lk) == "string" and lk or nil
    TT.rendering = true
    local okL, lines = pcall(TT.Lines, id, full)
    TT.curLink, TT.rendering = nil, nil -- cleared even when a provider threw
    if not okL then return 0 end
    spark(tip, id, full and #lines > 0)
    for _, l in ipairs(lines) do tip:AddLine(l[1], l[2], l[3], l[4]) end
    if #lines > 0 and tip.Show then pcall(tip.Show, tip) end
    return #lines
end
local function clear(t) rendered[t] = nil; spark(t, nil, false) end
local function idOf(link) link = not secret(link) and link or nil; return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end

local tdp = false
-- F260: the mana efficiency line on spell tooltips and on macro buttons that show a spell (SpellEff.lua draws it; installed once,
-- inert while the setting is off and Shift is up; no pre-call, never writes into the tooltip data)
local spellsHooked = false
function TT.HookSpells()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    local K = E and E.TooltipDataType
    if spellsHooked or not (TDP and TDP.AddTooltipPostCall and K and K.Spell ~= nil) then return end
    spellsHooked = true
    for _, kind in ipairs({ { K.Spell, false }, { K.Macro or 25, true } }) do
        if kind[1] ~= nil then
            pcall(TDP.AddTooltipPostCall, kind[1], function(tip, data)
                pcall(function()
                    local SE = ns.SpellEff
                    if SE and SE.OnSpell and TT.CanModify(tip) then SE.OnSpell(tip, data, kind[2]) end
                end)
            end)
        end
    end
end

-- one item post-call for the whole addon (TooltipDataProcessor), else OnTooltipSetItem on the two item tooltips; idempotent
function TT.Hook()
    local TDP, E = _G.TooltipDataProcessor, _G.Enum
    local post = TDP and TDP.AddTooltipPostCall and E and E.TooltipDataType and E.TooltipDataType.Item ~= nil
    if post and not tdp then
        tdp = true
        pcall(TDP.AddTooltipPostCall, E.TooltipDataType.Item, function(tip, data)
            pcall(function()
                local id = data and not secret(data.id) and tonumber(data.id)
                if not id then local _, link = tip:GetItem(); id = idOf(link) end
                TT.Render(tip, id)
            end)
        end)
    end
    TT.HookSpells()
    for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
        local tip = _G[name]
        if type(tip) == "table" and tip.HookScript and not hooked[tip] then
            hooked[tip] = true
            if not post and (not tip.HasScript or tip:HasScript("OnTooltipSetItem")) then
                pcall(tip.HookScript, tip, "OnTooltipSetItem", function(t) pcall(function() local _, link = t:GetItem(); TT.Render(t, idOf(link)) end) end)
            end
            pcall(tip.HookScript, tip, "OnTooltipCleared", clear)
            pcall(tip.HookScript, tip, "OnHide", clear)
        end
    end
end
ns.HookTooltip = TT.Hook

-- Alt (or Ctrl) pressed or released: rebuild the shown item tooltips once; a tooltip cannot lose lines, only be rebuilt
function TT.OnModifier(key)
    local k = KEYS[TT.Key()]
    if not k or (key ~= k[1] and key ~= k[2]) then return 0 end
    local n = 0
    for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
        local tip = _G[name]
        if type(tip) == "table" and rendered[tip] and call(tip.IsShown, tip) and TT.CanModify(tip) then
            n = n + 1
            if type(tip.RefreshData) == "function" then pcall(tip.RefreshData, tip)
            else
                local ok, _, link = pcall(tip.GetItem, tip)
                if ok and link then clear(tip); if tip.ClearLines then pcall(tip.ClearLines, tip) end; pcall(tip.SetHyperlink, tip, link) end
            end
        end
    end
    return n
end

-- John tool (F300): read-only; the same ranks the tooltip line shows, whether or not the line is on
function TT.RegisterTools()
    local TL = ns.Tools
    if not (TL and TL.Register) then return end
    TL.Register("tooltip.other_specs", { kind = "read", desc = "Other specs (any class, not yours) whose BiS list ranks an item",
        args = { item = { type = "id", req = true } }, returns = "{ item, n, specs = { { class, spec, rank } } (first 6) }",
        run = function(a)
            local rows = ns.BiS and ns.BiS.OtherSpecs and ns.BiS.OtherSpecs(a.item) or {}
            local specs = {}
            for i = 1, math.min(6, #rows) do specs[i] = rows[i] end
            return { item = a.item, n = #rows, specs = specs }
        end })
end

TT.Hook()
if type(_G.CreateFrame) == "function" then
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if ok and f then
        pcall(f.RegisterEvent, f, "MODIFIER_STATE_CHANGED")
        pcall(f.RegisterEvent, f, "PLAYER_LOGIN")
        pcall(f.SetScript, f, "OnEvent", function(_, e, key) if e == "PLAYER_LOGIN" then pcall(TT.Hook); pcall(TT.RegisterTools) else pcall(TT.OnModifier, key) end end)
    end
end
return TT
