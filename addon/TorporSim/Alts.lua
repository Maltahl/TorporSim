-- TorporSim: F357 alt data store, the reads Chars.lua does not do (clean-room spec wow-forever-cleanroom/specs/alts-datastore.md).
-- Per character in TorporSimDB.chars[ns.CharKey()]: the mailbox (loc.mail + mailIn headers: from, at, expiresAt, items, money, cod;
-- never bodies), own auctions (loc.ah), the quest log (quests), /played (played, playedAt) and profession cooldowns (cds = absolute
-- ready times). Mail sent to an own alt shows on that alt "in the post" until its next mailbox visit. Every read only for the
-- logged-in character, only from events, never in combat; every client call under pcall.
-- Owner-only: none of these fields goes over addon comms, into charJson / TorporSync uploads or into John's training data
-- (tests/alts_store_test.lua). John gets alts.open (opens the Characters page) and tooltip.alt_options (F359 settings); no alt data.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local A = {}
ns.Alts = A
A.PRIVATE = { "planner", "plan", "loc", "locAt", "mailIn", "cds", "cdn", "quests", "questsAt", "played", "playedAt", "field", "skip" }

-- a shallow copy of a character record without the owner-only keys (for any export of a record)
function A.StripPrivate(rec)
    local out, drop = {}, {}
    for _, k in ipairs(A.PRIVATE) do drop[k] = true end
    for k, v in pairs(type(rec) == "table" and rec or {}) do if not drop[k] then out[k] = v end end
    return out
end

local NS = ns.NoSecret or function(v) return v end
local Guard = ns.Guard or function(_, f) return f end
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function num(v) v = tonumber(NS(v)); if v and v == v and v ~= math.huge and v ~= -math.huge then return v end end
local function now() return num(pc(_G.time)) or 0 end
local function inCombat() return pc(_G.InCombatLockdown) and true or false end
local function idOf(link) link = NS(link); return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil end
local DAY = 86400

local function chars()
    _G.TorporSimDB = type(_G.TorporSimDB) == "table" and _G.TorporSimDB or {}
    local d = _G.TorporSimDB
    d.chars = type(d.chars) == "table" and d.chars or {}
    return d.chars
end
-- the logged-in character's entry (created by Chars.Save when this is its first read)
local function me()
    local k = ns.CharKey and ns.CharKey() or "?"
    local e = chars()[k]
    if type(e) ~= "table" then e = ns.Chars and ns.Chars.Save and ns.Chars.Save() or {}; chars()[k] = e end
    return e
end
local function setLoc(e, where, list, t)
    if ns.Chars and ns.Chars.SetLoc then return ns.Chars.SetLoc(e, where, list, t) end
    e.loc = type(e.loc) == "table" and e.loc or {}; e.locAt = type(e.locAt) == "table" and e.locAt or {}
    e.loc[where], e.locAt[where] = list, t
end
local function add(list, at, id, n)
    if at[id] then at[id][2] = at[id][2] + n else at[id] = { id, n }; list[#list + 1] = at[id] end
end
-- GetInboxItem / GetSendMailItem: name, itemID, texture, count (classic era) or name, texture, count (older clients)
local function count(id, ...)
    local r = { ... }
    if num(r[2]) == id then return num(r[4]) or 1 end
    return num(r[3]) or 1
end

---------------------------------------------------------------- mailbox
-- the inbox snapshot: Mailbox.lua (F363) is the one reader and calls this on MAIL_INBOX_UPDATE while the mailbox is open; the real
-- inbox replaces what was there (also an "in the post" guess). letters = Mailbox.Letters() (none = read them now)
function A.ScanMail(letters)
    letters = letters or (ns.Mailbox and ns.Mailbox.Letters()) or {}
    local t, items, at, heads = now(), {}, {}, {}
    for k, m in ipairs(letters) do
        if k > 100 then break end
        local c = 0
        for _, a in ipairs(m.att or {}) do add(items, at, a.id, a.count); c = c + a.count end
        heads[#heads + 1] = { from = type(m.sender) == "string" and m.sender:sub(1, 40) or "?", at = t, expiresAt = t + math.floor((num(m.days) or 0) * DAY),
            items = c, money = num(m.money) or 0, cod = (num(m.cod) or 0) > 0 and num(m.cod) or nil }
    end
    local e = me()
    setLoc(e, "mail", items, t)
    e.mailIn = heads
    return e
end

-- mail sent to an own alt: its items and gold go on that alt's mailbox at once, marked post = true (Forever's delivery delay between
-- own characters is unprobed: spec 8.3); the alt's next mailbox visit replaces the guess
function A.Posted(key, items, money)
    local e = chars()[key]
    if type(e) ~= "table" then return false end
    local t = now()
    local list = type(e.loc) == "table" and type(e.loc.mail) == "table" and e.loc.mail or {}
    local at, c = {}, 0
    for _, x in ipairs(list) do at[x[1]] = x end
    for _, x in ipairs(type(items) == "table" and items or {}) do
        local id, k = num(x[1]), num(x[2]) or 1
        if id then add(list, at, id, k); c = c + k end
    end
    setLoc(e, "mail", list, (type(e.locAt) == "table" and e.locAt.mail) or t)
    e.mailIn = type(e.mailIn) == "table" and e.mailIn or {}
    local from = ns.UnitFullName and ns.UnitFullName("player") or pc(_G.UnitName, "player")
    from = type(from) == "string" and from:match("^%S+") or "?"
    table.insert(e.mailIn, { from = from, at = t, expiresAt = t + 30 * DAY, items = c, money = num(money) or 0, post = true })
    return true
end

-- the own alt a recipient name means (same realm), nil for anyone else
function A.AltKey(recipient)
    local mine = ns.CharKey and ns.CharKey()
    local realm = tostring(mine or ""):match("%-([^%-]*)$")
    for k, e in pairs(chars()) do
        if k ~= mine and type(e) == "table" and tostring(k):match("%-([^%-]*)$") == realm then
            local full = e.name and (e.surname and (e.name .. " " .. e.surname) or e.name) or tostring(k):match("^(.-)%-[^%-]*$")
            if ns.SameName and ns.SameName(recipient, full) then return k end
        end
    end
end

local sending -- {key, items, money} between SendMail and MAIL_SEND_SUCCESS / MAIL_FAILED
local function onSend(recipient)
    sending = nil
    local key = type(recipient) == "string" and A.AltKey(recipient)
    if not key then return end
    local items, at = {}, {}
    for i = 1, num(_G.ATTACHMENTS_MAX_SEND) or 12 do
        local id = idOf(pc(_G.GetSendMailItemLink, i))
        if id then add(items, at, id, count(id, pc(_G.GetSendMailItem, i))) end
    end
    sending = { key = key, items = items, money = num(pc(_G.GetSendMailMoney)) or 0 }
end

---------------------------------------------------------------- auctions, quests, played, cooldowns
-- OWNED_AUCTIONS_UPDATED at the AH: own listings still up (a sold one waits for its mail: status 1, not counted)
function A.ScanAuctions()
    local CA = _G.C_AuctionHouse
    if not (type(CA) == "table" and CA.GetOwnedAuctions) then return end
    local items, at = {}, {}
    for _, a in ipairs(pc(CA.GetOwnedAuctions) or {}) do
        local id = type(a) == "table" and type(a.itemKey) == "table" and num(a.itemKey.itemID)
        if id and (num(a.status) or 0) ~= 1 then add(items, at, id, math.max(1, num(a.quantity) or 1)) end
    end
    local e = me()
    setLoc(e, "ah", items, now())
    return e
end

-- the quest log now (headers skipped): quests[id] = {t = title, lvl, done}; trimmed to the log, so it never grows
function A.ScanQuests()
    local Q = _G.C_QuestLog
    if not (type(Q) == "table" and Q.GetNumQuestLogEntries and Q.GetInfo) then return end
    local out = {}
    for i = 1, math.min(num(pc(Q.GetNumQuestLogEntries)) or 0, 60) do
        local q = pc(Q.GetInfo, i)
        local id = type(q) == "table" and not q.isHeader and num(q.questID)
        if id then
            local title = NS(q.title)
            out[id] = { t = type(title) == "string" and title:sub(1, 60) or "?", lvl = num(q.level), done = pc(Q.IsComplete, id) and true or nil }
        end
    end
    local e = me()
    e.quests, e.questsAt = out, now()
    return e
end

function A.OnPlayed(total)
    local e = me()
    e.played, e.playedAt = num(total) or e.played, now()
    return e
end

-- the open profession window's recipes on cooldown -> cds[recipe id] = ready time (server epoch, spec 4.5).
-- C_TradeSkillUI.GetRecipeCooldown is in the Forever runtime dump but not the ledger (probe: spec 8.1); absent = nothing stored.
local MAX_CDS, KEEP = 40, 7 * DAY -- bounded SavedVariables: 40 per character, one ready for over a week is forgotten
function A.ScanCooldowns()
    local TS = _G.C_TradeSkillUI
    if not (type(TS) == "table" and TS.GetAllRecipeIDs and TS.GetRecipeCooldown) then return end
    local e, t = me(), now()
    e.cds = type(e.cds) == "table" and e.cds or {}
    e.cdn = type(e.cdn) == "table" and e.cdn or {}
    for id, r in pairs(e.cds) do if not num(r) or r < t - KEEP then e.cds[id], e.cdn[id] = nil, nil end end
    local n = 0
    for _ in pairs(e.cds) do n = n + 1 end
    for i, id in ipairs(pc(TS.GetAllRecipeIDs) or {}) do
        if i > 600 then break end
        local cd = num(pc(TS.GetRecipeCooldown, id))
        if cd and cd > 0 and (e.cds[id] or n < MAX_CDS) then
            if not e.cds[id] then n = n + 1 end
            e.cds[id] = t + math.floor(cd)
            local info = TS.GetRecipeInfo and pc(TS.GetRecipeInfo, id)
            local nm = type(info) == "table" and NS(info.name)
            if type(nm) == "string" and nm ~= "" then e.cdn[id] = nm:sub(1, 60) end
        end
    end
    return e
end
-- e's cooldowns soonest first: {{id, readyAt, ready}}
function A.Cooldowns(e, nowT)
    local out = {}
    for id, r in pairs(type(e) == "table" and type(e.cds) == "table" and e.cds or {}) do
        if num(r) then out[#out + 1] = { id = id, readyAt = r, ready = r <= (nowT or now()) } end
    end
    table.sort(out, function(a, b) return a.readyAt < b.readyAt end)
    return out
end

---------------------------------------------------------------- /played once per session, without its chat lines
local muted = {}
local function unmute()
    for _, cf in ipairs(muted) do pcall(cf.RegisterEvent, cf, "TIME_PLAYED_MSG") end
    muted = {}
end
function A.RequestPlayed()
    if inCombat() or not _G.RequestTimePlayed then return false end
    for i = 1, num(_G.NUM_CHAT_WINDOWS) or 10 do
        local cf = _G["ChatFrame" .. i]
        if type(cf) == "table" and cf.IsEventRegistered and pc(cf.IsEventRegistered, cf, "TIME_PLAYED_MSG") then
            pcall(cf.UnregisterEvent, cf, "TIME_PLAYED_MSG"); muted[#muted + 1] = cf
        end
    end
    pc(_G.RequestTimePlayed)
    local T = _G.C_Timer
    if T and T.After then T.After(5, unmute) else unmute() end -- never leave the chat frames deaf if the answer does not come
    return true
end

---------------------------------------------------------------- events
if _G.CreateFrame then
    local f, questDue, cdDue = _G.CreateFrame("Frame"), false, false
    for _, e in ipairs({ "PLAYER_LOGIN", "MAIL_SEND_SUCCESS", "MAIL_FAILED", "OWNED_AUCTIONS_UPDATED", "QUEST_LOG_UPDATE",
        "TRADE_SKILL_LIST_UPDATE", "TIME_PLAYED_MSG" }) do pcall(f.RegisterEvent, f, e) end
    local function later(s, fn)
        local T = _G.C_Timer
        if T and T.After then T.After(s, Guard("Alts.later", fn)) else fn() end
    end
    f:SetScript("OnEvent", Guard("Alts.OnEvent", function(_, e, a1)
        if e == "PLAYER_LOGIN" then
            if _G.hooksecurefunc and _G.SendMail then pcall(_G.hooksecurefunc, "SendMail", function(to) onSend(NS(to)) end) end
            later(10, function() A.RequestPlayed() end)
        elseif e == "MAIL_SEND_SUCCESS" then if sending then A.Posted(sending.key, sending.items, sending.money) end; sending = nil
        elseif e == "MAIL_FAILED" then sending = nil
        elseif e == "OWNED_AUCTIONS_UPDATED" then A.ScanAuctions()
        elseif e == "TIME_PLAYED_MSG" then A.OnPlayed(a1); unmute()
        elseif e == "QUEST_LOG_UPDATE" and not questDue then
            questDue = true
            later(3, function() questDue = false; if not inCombat() then A.ScanQuests() end end)
        elseif e == "TRADE_SKILL_LIST_UPDATE" and not cdDue then
            cdDue = true
            later(1, function() cdDue = false; if not inCombat() then A.ScanCooldowns() end end)
        end
    end))
end

---------------------------------------------------------------- John (F300): an action only; no alt data in any result
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("alts.open", { kind = "action", desc = "Open the Characters page on one of the player's own characters (by name; none = the one logged in)",
        args = { name = { type = "string", max = 40 } }, returns = "true | false (no such character)",
        run = function(a)
            local C, want, pick = ns.Chars, a.name and a.name:lower(), nil
            if want then
                for k, e in pairs(chars()) do
                    local full = (C and C.DisplayName and select(2, C.DisplayName(e, k)) or tostring(k)):lower()
                    if full == want or full:match("^%S+") == want then pick = k; break end
                end
                if not pick then return false end
            end
            if C and C.Select then C.Select(pick or (ns.CharKey and ns.CharKey())) end
            if ns.UI and ns.UI.Open then ns.UI.Open("chars") end
            return true
        end })
    -- F066: how many of the player's own profession cooldowns are ready / waiting; counts and minutes, no name (results go to the server)
    TL.Register("professions.cooldowns", { kind = "read", desc = "Counts of the player's own profession cooldowns (transmutes, cloth): ready, waiting, minutes to the next one",
        returns = "{ ready, waiting, nextMinutes (nil when none waits) }",
        run = function()
            local P = ns.Professions
            local ready, waiting, nxt = 0, 0, nil
            for _, r in ipairs(P and P.CooldownRows and P.CooldownRows() or {}) do
                if r.ready then ready = ready + 1 else waiting = waiting + 1; nxt = nxt or r.readyAt end
            end
            return { ready = ready, waiting = waiting, nextMinutes = nxt and math.max(0, math.ceil((nxt - now()) / 60)) or nil }
        end })
    -- F387: skip flag for crafting alts (by number, never a name) and how many upgrades wait in the bank or on alts (counts only)
    TL.Register("chars.skip_upgrades", { kind = "action", desc = "Mark one of your other characters (by number, best level first) as a crafting alt whose gear is never judged and who is never offered gear, or clear the mark",
        args = { n = { type = "number", req = true, min = 1, max = 100 }, on = { type = "boolean", req = true } }, returns = "{ ok }",
        run = function(a)
            local C, me, i = ns.Chars, ns.CharKey and ns.CharKey(), 0
            for _, r in ipairs(C and C.Rows and C.Rows() or {}) do
                if r.key ~= me then
                    i = i + 1
                    if i == math.floor(a.n) then return { ok = C.SetSkip(r.key, a.on) } end
                end
            end
            return { ok = false }
        end })
    TL.Register("chars.upgrades_waiting", { kind = "read", desc = "How many slots have an upgrade waiting in your bank or unbound on another of your characters (counts only)",
        returns = "{ n, bank, alt }", run = function()
            local LV, n, bank = ns.Level, 0, 0
            local list = LV and LV.Elsewhere and LV.Elsewhere() or {}
            for _, r in ipairs(list) do n = n + 1; if r.where == "bank" then bank = bank + 1 end end
            return { n = n, bank = bank, alt = n - bank }
        end })
    -- F359: which alt counts item tooltips show (settings only, no counts); John turns one on/off through settings.toggle (confirm)
    TL.Register("tooltip.alt_options", { kind = "read", desc = "Which places and characters the item tooltip's 'Alts: N' line counts (settings tipAlts*)",
        returns = "{ self, worn, mail, ah, faction (same only), realm (same only) }",
        run = function()
            local S = ns.Settings
            local function g(k) return S and S.Get and S.Get(k) or false end
            return { self = g("tipAltsSelf"), worn = g("tipAltsWorn"), mail = g("tipAltsMail"), ah = g("tipAltsAH"), faction = g("tipAltsFaction"), realm = g("tipAltsRealm") }
        end })
    -- F119 (named chars.*: alts.* tools are actions without alt data, F357): the player's own alts by role and profession; counts and gap names only, never a character name, gold or item
    TL.Register("chars.role_gaps", { kind = "read", desc = "How many of the player's own characters tank, heal or deal damage, who has each crafting profession at skill 300+, and which roles or professions are missing",
        returns = "{ tank, healer, dps, unknown (no spec known), profs = { [profession] = count }, missing = { profession names with none }, lowRole = { roles with none } }",
        run = function()
            local role, out, seen = { tank = 0, healer = 0, dps = 0, unknown = 0 }, { profs = {}, missing = {}, lowRole = {} }, {}
            for _, e in pairs(chars()) do
                if type(e) == "table" then
                    local sp = tostring(e.spec or ""):lower()
                    local r = sp == "" and "unknown" or (sp:find("protection") or sp:find("bear") or sp:find("tank")) and "tank" or (sp:find("holy") or sp:find("restoration") or sp:find("discipline") or sp:find("heal")) and "healer" or "dps"
                    role[r] = role[r] + 1
                    for _, p in ipairs(type(e.profs) == "table" and e.profs or {}) do
                        local n = type(p) == "table" and tostring(p[1] or ""):lower() or ""
                        if n ~= "" and (tonumber(p[2]) or 0) >= 300 then out.profs[n] = (out.profs[n] or 0) + 1 end
                    end
                end
            end
            for _, n in ipairs({ "alchemy", "blacksmithing", "enchanting", "engineering", "herbalism", "jewelcrafting", "leatherworking", "mining", "skinning", "tailoring" }) do
                if not out.profs[n] then out.missing[#out.missing + 1] = n end
            end
            for _, r in ipairs({ "tank", "healer" }) do if role[r] == 0 and role.unknown == 0 then out.lowRole[#out.lowRole + 1] = r end end
            out.tank, out.healer, out.dps, out.unknown = role.tank, role.healer, role.dps, role.unknown
            return out
        end })
end

return A
