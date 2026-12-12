-- TorporSim: leader applicant cards from whispers (F415, spec lfg-actions.md section 6, lfg-group-finder.md sections 3 and 5; clean-room).
-- While you lead a listed or open group, everyone who whispers you gets ONE card: class colour/icon, level, the role they offer (from the
-- whisper text or their spec, ranked by the F411 role rules), gear score when we already know it, friend / guild / like / avoid badges and how
-- long ago they whispered. Role slots read "Tank 0/1, Heal 1/1, DPS 2/3"; cards that fill a missing role sort first, best rank first.
-- Invite / Decline (one polite template) / Hold are one hardware click each, share one 2 s lock, and are never sent on their own.
-- Cards live in memory only (never saved, never shared, never in John's results: John gets counts, roles and tags, no names). Non-guild
-- players show as "Non-guild <Class>". Whisper text and names can be secret in lockdown: such a whisper is only counted, never read.
-- The game's own board listing (F316) is another session's work: L.board is the one thin seam (board.needs() -> { tank, heal, dps }).
-- The cards are drawn inside the Applicants panel of Guild > Chat (F197, LFGCards.lua): no window of their own. Lua 5.1.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local L = {}
ns.LFGLeader = L

L.MAX, L.LIFE, L.LOCK, L.INVITE_LAPSE, L.MSG_MAX = 40, 1800, 2, 120, 255
L.ROLES = { "tank", "heal", "dps" }
local ROLE_NAME = { tank = "Tank", heal = "Heal", dps = "DPS" }
local ROLE_ORDER = { tank = 1, heal = 2, dps = 3 }

local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b, c = pcall(f, ...); if ok then return a, b, c end end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function readable(v) return type(v) == "string" and not secret(v) end
function L.now() return (_G.GetTime or os.time)() end
local function now() return L.now() end
local function lc(s) return tostring(s or ""):lower() end

---------------------------------------------------------------- pure: role and level from what they wrote
local TEXT_ROLE = { tank = "tank", tanking = "tank", mt = "tank",
    heal = "heal", healer = "heal", healing = "heal", offheal = "heal", resto = "heal", healz = "heal",
    dps = "dps", dd = "dps", damage = "dps", ranged = "dps", melee = "dps", rdps = "dps", mdps = "dps",
    mage = "dps", warlock = "dps", rogue = "dps", hunter = "dps" }
-- the first role word (whole words only) in the text, left to right
function L.RoleFromText(text)
    if type(text) ~= "string" then return nil end
    for w in lc(text):gmatch("[a-z]+") do
        local r = TEXT_ROLE[w]
        if r then return r end
    end
    return nil
end
-- a spec (tree name) -> the role its tree is tagged with in the role rules; nil when unknown
function L.RoleFromSpec(class, spec)
    local RR = ns.RoleRules
    if not (RR and class and spec) then return nil end
    local r = RR.TreeRole(class, spec)
    if r == "damage" then return "dps" end
    return r
end
-- "lvl 38" / "level 38"; a bare number is not a level
function L.LevelFromText(text)
    if type(text) ~= "string" then return nil end
    local s = lc(text)
    local n = s:match("%f[%a]lvl%.?%s*(%d+)") or s:match("%f[%a]level%s*(%d+)") or s:match("%f[%a]lv%.?%s*(%d+)")
    n = tonumber(n)
    if n and n >= 1 and n <= 70 then return n end
    return nil
end
function L.AgeText(sec)
    sec = tonumber(sec) or 0
    if sec < 60 then return "now" end
    if sec < 3600 then return string.format("%.0fm", math.floor(sec / 60)) end
    return string.format("%.0fh", math.floor(sec / 3600))
end

---------------------------------------------------------------- pure: role slots
-- need = { tank =, heal =, dps = }, have = same -> { tank = { have, need }, ... } (only roles with a need; have capped at need)
function L.Slots(need, have)
    local s = {}
    for _, r in ipairs(L.ROLES) do
        local n = need and tonumber(need[r])
        if n then s[r] = { have = math.min(tonumber(have and have[r]) or 0, n), need = n } end
    end
    return s
end
function L.SlotText(s)
    local out = {}
    for _, r in ipairs(L.ROLES) do
        local x = s and s[r]
        if x then out[#out + 1] = string.format("%s %.0f/%.0f", ROLE_NAME[r], x.have, x.need) end
    end
    return table.concat(out, ", ")
end
function L.Missing(s)
    local m = {}
    for r, x in pairs(s or {}) do if x.have < x.need then m[r] = true end end
    return m
end
function L.Full(s)
    local any = false
    for _, x in pairs(s or {}) do any = true; if x.have < x.need then return false end end
    return any
end

---------------------------------------------------------------- pure: sort
-- held first; then cards that fill a missing role (tank, heal, dps), inside a role by rank, then friend, guild, score, oldest whisper first;
-- then role unknown; then roles already full. Nobody is dropped. The input is not changed.
local function tier(c, missing)
    if c.role and missing[c.role] then return 1 end
    if not c.role then return 2 end
    return 3
end
function L.Sort(cards, slots)
    local missing = L.Missing(slots)
    local rows = {}
    for i, c in ipairs(cards or {}) do rows[i] = c end
    table.sort(rows, function(a, b)
        local ca, cb = L.Collapsed(a) and 1 or 0, L.Collapsed(b) and 1 or 0
        if ca ~= cb then return ca < cb end
        local ha, hb = a.state == "held" and 0 or 1, b.state == "held" and 0 or 1
        if ha ~= hb then return ha < hb end
        local ta, tb = tier(a, missing), tier(b, missing)
        if ta ~= tb then return ta < tb end
        local ra, rb = ROLE_ORDER[a.role] or 9, ROLE_ORDER[b.role] or 9
        if ra ~= rb then return ra < rb end
        local ka, kb = a.rank or 9, b.rank or 9
        if ka ~= kb then return ka < kb end
        local fa = a.friend and 0 or (a.guild and 1 or 2)
        local fb = b.friend and 0 or (b.guild and 1 or 2)
        if fa ~= fb then return fa < fb end
        local sa, sb = a.score or -1, b.score or -1
        if sa ~= sb then return sa > sb end
        if (a.t or 0) ~= (b.t or 0) then return (a.t or 0) < (b.t or 0) end
        return tostring(a.key) < tostring(b.key)
    end)
    return rows
end

---------------------------------------------------------------- pure: templates (ours, editable per character, <= 255 bytes)
local DEFAULTS = {
    decline = "Thanks for the whisper! We are full on {role} for this run, good luck finding a group.",
    neutral = "Thanks for the whisper! We have picked someone else for now, good luck finding a group.",
    full = "Thanks for the whisper! The group is full now, good luck out there.",
}
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    local d = _G.TorporSimCharDB
    if type(d.lfgLeader) ~= "table" then d.lfgLeader = {} end
    if type(d.lfgLeader.tpl) ~= "table" then d.lfgLeader.tpl = {} end
    return d.lfgLeader
end
function L.SetTemplate(which, text)
    if not DEFAULTS[which] then return nil end
    cdb().tpl[which] = type(text) == "string" and text or nil
    return true
end
local function fill(which, role)
    local t = cdb().tpl[which]
    if type(t) ~= "string" or t == "" or #t > L.MSG_MAX then t = DEFAULTS[which] end
    local out = t:gsub("{role}", function() return role or "that role" end)
    if #out > L.MSG_MAX then out = DEFAULTS[which]:gsub("{role}", function() return role or "that role" end) end
    return out
end
function L.DeclineText(role, stillMissing)
    if stillMissing then return fill("neutral") end
    return fill("decline", role)
end
function L.FullText() return fill("full") end

---------------------------------------------------------------- seams: everything the game is asked goes through these
L.provider = {}
function L.active()
    local LF = _G.C_LFGList
    if pc(LF and LF.HasActiveEntryInfo) == true then return true end
    return pc(_G.IsInGroup) == true and pc(_G.UnitIsGroupLeader, "player") == true and #L.members() < 5
end
function L.dungeon()
    local C = ns.LFGCards
    local l = C and C.Listing and C.Listing()
    return l and l.dungeon or nil
end
local function chatLocked()
    local C = _G.C_ChatInfo
    return C and pc(C.InChatMessagingLockdown) == true
end
local function inCombat() return pc(_G.InCombatLockdown) == true end
function L.send(text, to)
    local C = _G.C_ChatInfo
    local f = (C and C.SendChatMessage) or _G.SendChatMessage
    if type(f) ~= "function" then return false end
    return (pcall(f, text, "WHISPER", nil, to))
end
function L.invite(name)
    local f = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
    if type(f) ~= "function" then return false end
    return (pcall(f, name))
end
function L.inGroup(name)
    local C = ns.LFGCards
    for _, u in ipairs({ "party1", "party2", "party3", "party4" }) do
        local n = pc(_G.UnitName, u)
        if readable(n) and C and C.SameName and C.SameName(n, name) then return true end
    end
    return false
end
local UNIT_ROLE = { TANK = "tank", HEALER = "heal", DAMAGER = "dps" }
-- the group as { { role = "tank"|"heal"|"dps"|nil } }; the player counts when there is one
function L.members()
    local out = {}
    for _, u in ipairs({ "player", "party1", "party2", "party3", "party4" }) do
        if pc(_G.UnitExists, u) == true then
            local r = pc(_G.UnitGroupRolesAssigned, u)
            out[#out + 1] = { role = UNIT_ROLE[r] }
        end
    end
    return out
end
function L.Have()
    local h = { tank = 0, heal = 0, dps = 0 }
    for _, m in ipairs(L.members()) do local r = m.role or "dps"; h[r] = h[r] + 1 end
    return h
end
local setNeeds
function L.SetNeeds(n) setNeeds = type(n) == "table" and n or nil end
-- the leader's own setting, else the game's board listing (F316 seam, not built here), else a five-man group
function L.Needs()
    if setNeeds then return setNeeds end
    local b = L.board
    local n = b and type(b.needs) == "function" and pc(b.needs)
    if type(n) == "table" then return n end
    return { tank = 1, heal = 1, dps = 3 }
end
function L.SlotsNow()
    local have = L.have and L.have() or L.Have()
    return L.Slots(L.needs and L.needs() or L.Needs(), have)
end
function L.GroupFull() return L.Full(L.SlotsNow()) end

---------------------------------------------------------------- cards
local heldIds = {} -- F197 applications pinned by Hold (their records are rebuilt on every read)
local cards, byKey, unreadable, lockUntil = {}, {}, 0, -1e9
function L.Reset() cards, byKey, unreadable, lockUntil, heldIds = {}, {}, 0, -1e9, {} end
function L.Unreadable() return unreadable end
local function keyOf(name) return (lc(name):gsub("%s+", " ")) end
local CLASS_NAME = { WARRIOR = "Warrior", PALADIN = "Paladin", HUNTER = "Hunter", ROGUE = "Rogue", PRIEST = "Priest", SHAMAN = "Shaman",
    MAGE = "Mage", WARLOCK = "Warlock", DRUID = "Druid" }
function L.Label(c)
    if c.guild then return c.name end
    return c.cls and CLASS_NAME[c.cls] and ("Non-guild " .. CLASS_NAME[c.cls]) or "Non-guild player"
end

local function dungeons()
    local p = L.provider.dungeons
    if p then return p() end
    local GD = ns.GuildData
    local d = GD and GD.Data and pc(GD.Data)
    return (d and d.inst) or (_G.TorporSimGuildData or {}).inst
end
local function lookup(name, guid, text)
    local P, c = L.provider, {}
    local cls = P.cls and P.cls(name, guid)
    if not cls and guid and not secret(guid) then
        local _, eng = pc(_G.GetPlayerInfoByGUID, guid)
        if type(eng) == "string" and eng ~= "" then cls = eng:upper() end
    end
    c.cls = cls
    c.level = (P.level and P.level(name)) or L.LevelFromText(text)
    if P.guild then c.guild = P.guild(name) and true or false
    else local LC = ns.LFGCards; c.guild = LC and LC.guildMember and pc(LC.guildMember, name) == true or false end
    if P.friend then c.friend = P.friend(name) and true or false
    else local F = ns.FriendsList; c.friend = F and F.Find and pc(F.Find, name) ~= nil or false end
    if P.score then c.score = P.score(name)
    else
        local GS = ns.GearScore
        local r = GS and GS.Of and pc(GS.Of, name)
        local LC = ns.LFGCards
        local card = LC and LC.CardOf and pc(LC.CardOf, name)
        c.score = (r and r.s) or (card and card.score) or nil
    end
    c.spec = P.spec and P.spec(name) or nil
    c.zone = P.zone and P.zone(name) or nil
    return c
end
-- role word + class/spec -> role, tag, rank, fills (the F411 rules); dps is not ranked
local function resolveRole(c, word)
    if not word then return nil end
    if word == "dps" then return "dps" end
    local RR = ns.RoleRules
    if not RR then return word end
    local r = RR.Resolve(word, { class = c.cls, tree = c.spec, taunt = c.taunt, claims = c.claims }, { dungeons = dungeons(), dungeon = L.dungeon() })
    if not r then return word end
    return r.role, r.tag, r.rank, r.fills
end
local function refresh(c)
    local word = c.word
    local specRole = L.RoleFromSpec(c.cls, c.spec)
    if specRole and (word == nil or word == "dps" and specRole ~= "dps") then word = specRole end
    c.role, c.tag, c.rank, c.fills = resolveRole(c, word)
end

function L.OnWhisper(text, sender, guid)
    if secret(text) or secret(sender) or secret(guid) then unreadable = unreadable + 1; return end
    if not readable(text) or not readable(sender) or sender == "" then return end
    if not L.active() then return end
    local k = keyOf(sender)
    local c = byKey[k]
    if not c then
        c = { key = k, name = sender, state = "new", first = now() }
        for key, v in pairs(lookup(sender, guid, text)) do c[key] = v end
        cards[#cards + 1] = c; byKey[k] = c
        while #cards > L.MAX do local o = table.remove(cards, 1); byKey[o.key] = nil end
    end
    c.t = now()
    c.word = L.RoleFromText(text) or c.word
    c.level = c.level or L.LevelFromText(text)
    refresh(c)
end

local function sweep()
    local t = now()
    for i = #cards, 1, -1 do
        local c = cards[i]
        if t - (c.t or t) > L.LIFE then byKey[c.key] = nil; table.remove(cards, i)
        else
            if c.state == "invited" then
                if L.inGroup(c.name) then c.state = "joined"
                elseif t - (c.at or t) > L.INVITE_LAPSE then c.state = "new"; c.at = nil end
            end
        end
    end
end
-- F197 applicants (addon whispers) as cards of the same list; a person who also whispered keeps the whisper card
local function appCards()
    local C, out = ns.LFGCards, {}
    local list = C and C.Applicants and pc(C.Applicants) or {}
    local live = {}
    for _, r in ipairs(list) do live[r.id] = true end
    for id in pairs(heldIds) do if not live[id] then heldIds[id] = nil end end -- gone applications drop their pin
    for _, r in ipairs(list) do
        local dup = false
        for _, c in ipairs(cards) do if C.SameName(c.name, r.from) then dup = true; c.score = c.score or r.score end end
        if not dup then
            local st = r.state == "invited" and "invited" or (r.state == "declined" and "declined" or (heldIds[r.id] and "held" or "new"))
            local role = r.roles and lc(r.roles):match("tank") and "tank" or (r.roles and lc(r.roles):match("heal") and "heal") or (r.roles and lc(r.roles):match("dps") and "dps") or nil
            out[#out + 1] = { key = "c" .. tostring(r.id), id = r.id, src = "card", name = r.from, cls = r.cls, level = r.level, role = role, score = r.score,
                guild = r.guild and true or false, t = r.t or 0, state = st, at = r.t }
        end
    end
    return out
end
-- whisper cards only (memory), marks read live
function L.Cards()
    sweep()
    local PM = ns.PlayerMarks
    for _, c in ipairs(cards) do
        c.mark = L.provider.mark and L.provider.mark(c.name) or (PM and PM.Get and (function() local m = PM.Get(c.name); return m and m.k end)()) or nil
        refresh(c)
    end
    return cards
end
-- every card (whispers and F197 applications), sorted for display
function L.All()
    local list = {}
    for _, c in ipairs(L.Cards()) do list[#list + 1] = c end
    for _, c in ipairs(appCards()) do list[#list + 1] = c end
    return L.Sort(list, L.SlotsNow())
end
local function find(key)
    for _, c in ipairs(L.All()) do if c.key == key then return c end end
end
function L.Collapsed(c) return c.state == "invited" or c.state == "declined" or c.state == "joined" end

-- everything on the card except the name (the DM strip already has the player's own title)
function L.Detail(c)
    local p = {}
    if c.level then p[#p + 1] = string.format("L%.0f", c.level) end
    if L.Collapsed(c) then p[#p + 1] = "- " .. c.state; return table.concat(p, " ") end
    if c.role then
        local w = ROLE_NAME[c.role]
        p[#p + 1] = (c.tag and c.tag ~= "" and lc(c.tag) ~= lc(w) and lc(c.tag) ~= c.role) and (w .. " (" .. c.tag .. ")") or w
    end
    if c.score then p[#p + 1] = string.format("GS %.0f", c.score / 10) end
    if c.friend then p[#p + 1] = "Friend" end
    if c.mark == "like" then p[#p + 1] = "Liked" elseif c.mark == "avoid" then p[#p + 1] = "Avoided" end
    if c.state == "held" then p[#p + 1] = "Held" end
    if c.zone then p[#p + 1] = c.zone end
    p[#p + 1] = L.AgeText(now() - (c.t or now()))
    return table.concat(p, "  ")
end
function L.Line(c)
    local d = L.Detail(c)
    if L.Collapsed(c) then return L.Label(c) .. " " .. d end
    return L.Label(c) .. "  " .. d
end

---------------------------------------------------------------- actions: a hardware click each, one shared lock, never automatic
local function gate()
    if chatLocked() then return nil, "chat is locked right now" end
    if inCombat() then return nil, "in combat" end
    if now() < lockUntil then return nil, "wait a moment" end
    return true
end
local function locked() lockUntil = now() + L.LOCK end
function L.Invite(key)
    local c = find(key)
    if not c then return nil, "that applicant is gone" end
    if c.state ~= "new" and c.state ~= "held" then return nil, "already answered" end
    local ok, why = gate()
    if not ok then return nil, why end
    if c.src == "card" then
        local C = ns.LFGCards
        local good, w2 = C.Invite(c.id)
        if good then locked() end
        return good, w2
    end
    if not readable(c.name) then return nil, "name unreadable" end
    if not L.invite(c.name) then return nil, "invite failed" end
    c.state, c.at = "invited", now()
    locked()
    return true
end
-- the decline template once per person; the card collapses to "declined"
function L.Decline(key)
    local c = find(key)
    if not c then return nil, "that applicant is gone" end
    if c.state == "declined" then return nil, "already declined" end
    if c.state == "invited" or c.state == "joined" then return nil, "already answered" end
    local ok, why = gate()
    if not ok then return nil, why end
    if c.src == "card" then
        local good, w2 = ns.LFGCards.Decline(c.id)
        if good then locked() end
        return good, w2
    end
    if not L.send(L.DeclineText(c.word or c.role, c.role and L.Missing(L.SlotsNow())[c.role]), c.name) then return nil, "not sent" end
    c.state = "declined"
    locked()
    return true
end
-- "group full" reply: only while every slot is full, once per person, only on a click
function L.FullReply(key)
    if not L.GroupFull() then return nil, "the group is not full" end
    local c = find(key)
    if not c then return nil, "that applicant is gone" end
    if c.state == "declined" or c.state == "invited" or c.state == "joined" then return nil, "already answered" end
    local ok, why = gate()
    if not ok then return nil, why end
    if c.src == "card" then return L.Decline(key) end
    if not L.send(L.FullText(), c.name) then return nil, "not sent" end
    c.state = "declined"
    locked()
    return true
end
-- pins the card, sends nothing; again to unpin
function L.Hold(key)
    local c = find(key)
    if not c then return nil, "that applicant is gone" end
    local nxt
    if c.state == "held" then nxt = "new" elseif c.state == "new" then nxt = "held" else return nil, "already answered" end
    if c.src == "card" then heldIds[c.id] = nxt == "held" or nil else c.state = nxt end
    return true
end

---------------------------------------------------------------- the strip inside the Applicants panel (LFGCards.Mount / Paint)
local function classIcon(c) return _G.CLASS_ICON_TCOORDS and c.cls and _G.CLASS_ICON_TCOORDS[c.cls] end
function L.PaintPanel(v, C)
    if not (v and v.appPanel) then return end
    local T = ns.Theme
    local list = L.All()
    local slots = L.SlotsNow()
    if v.leadSlots then v.leadSlots:SetText(L.SlotText(slots) .. (L.Full(slots) and "  (full)" or "")) end
    local note = unreadable > 0 and string.format("%.0f whispers could not be read in combat.", unreadable) or ""
    local more = #list > #v.appRows and string.format("+%.0f more not shown", #list - #v.appRows) or ""
    if #list == 0 then
        if C and C.Enabled and not C.Enabled() then v.appHelp:SetText("Turn on group finder cards in Settings > Privacy to get applicant cards.")
        else v.appHelp:SetText(L.note or (L.active() and "No whispers yet." or "List a group on the game's group finder (or lead a group) to get applicant cards.")) end
    else v.appHelp:SetText(L.note or (more ~= "" and more) or note) end
    local full = L.Full(slots)
    for i, r in ipairs(v.appRows) do
        local c = list[i]
        r.rec = c
        r:SetShown(c ~= nil)
        if c then
            r.text:SetText(L.Line(c))
            local tc = classIcon(c)
            if tc then r.icon:SetTexture("Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes"); r.icon:SetTexCoord(tc[1], tc[2], tc[3], tc[4]) end
            local open = not L.Collapsed(c)
            if r.inv then r.inv:SetShown(open) end
            if r.dec then r.dec:SetShown(open); r.dec:SetText(full and "Full" or "Decline") end
            if r.hold then r.hold:SetShown(open); r.hold:SetText(c.state == "held" and "Unhold" or "Hold") end
        end
    end
end
-- a click on a row button (the buttons live in LFGCards.Mount; one click = one call here, the refusal reason shows in the help line)
function L.RowClick(what, r)
    local c = r and r.rec
    if not c then return end
    local ok, why
    if what == "inv" then ok, why = L.Invite(c.key)
    elseif what == "hold" then ok, why = L.Hold(c.key)
    elseif L.GroupFull() then ok, why = L.FullReply(c.key)
    else ok, why = L.Decline(c.key) end
    L.note = (not ok and why) or nil -- cleared on success
end

-- read-only text for the whisperer's chat DM (ChatView subtitle) and the friends list row; the clicks stay on the card in Guild > Chat
local function byName(name) -- read only: no sweep, no rebuild (the friends list and the chat view call this on every draw)
    if not readable(name) then return nil end
    local C, k = ns.LFGCards, keyOf(name)
    if not k:find(" ", 1, true) then k = k:gsub("^([^%-]+)%-([^%-]+)$", "%1 %2") end
    for _, c in ipairs(cards) do
        if c.key == k or (C and C.SameName and C.SameName(c.name, name)) then return c end
    end
end
function L.StripFor(name)
    local c = byName(name)
    if not c then return nil end
    return "Applicant: " .. L.Detail(c) .. "  (cards: Guild > Chat > Applicants)"
end
function L.Badge(name)
    local c = byName(name)
    if c and (c.state == "new" or c.state == "held") then return "whispered your group" end
end

---------------------------------------------------------------- whisper events
local ev
function L.Enable()
    if ev or not _G.CreateFrame then return end
    local ok, f = pcall(_G.CreateFrame, "Frame")
    if not (ok and type(f) == "table") then return end
    ev = f
    pcall(f.RegisterEvent, f, "CHAT_MSG_WHISPER")
    pcall(f.SetScript, f, "OnEvent", function(_, e, text, sender, _, _, _, _, _, _, _, _, _, guid)
        if e == "CHAT_MSG_WHISPER" then L.OnWhisper(text, sender, guid); if ns.LFGCards and ns.LFGCards.shown then pcall(ns.LFGCards.Paint) end end
    end)
end

---------------------------------------------------------------- John tools (F300): reads, no names; invites stay clicks
local function summary()
    local list = L.All()
    local slots = L.SlotsNow()
    local out = { n = #list, slots = L.SlotText(slots), full = L.Full(slots), applicants = {} }
    for i, c in ipairs(list) do
        if i > 20 then break end
        out.applicants[i] = { role = c.role, tag = c.tag, cls = c.cls, level = c.level, state = c.state, score = c.score and math.floor(c.score / 10) or nil,
            guild = c.guild, friend = c.friend, mark = c.mark }
    end
    return out
end
local function recommend()
    local slots = L.SlotsNow()
    local missing = L.Missing(slots)
    local picks, taken = {}, {}
    for _, c in ipairs(L.All()) do
        if (c.state == "new" or c.state == "held") and c.role and missing[c.role] and (taken[c.role] or 0) < (slots[c.role].need - slots[c.role].have)
            and not (c.tag and c.tag:find("?", 1, true)) then
            taken[c.role] = (taken[c.role] or 0) + 1
            picks[#picks + 1] = { n = #picks + 1, role = c.role, tag = c.tag, cls = c.cls, level = c.level,
                reason = string.format("fills a missing %s slot%s", ROLE_NAME[c.role], c.tag and (" (" .. c.tag .. ")") or "") }
        end
    end
    return { slots = L.SlotText(slots), picks = picks, note = "Invites are your click on the card." }
end
function L.Summary() return summary() end
function L.Recommend() return recommend() end
local T = ns.Tools
if T and T.Register then
    T.Register("lfg.summarise_applicants", { kind = "read", desc = "Your group: role slots and the applicants who whispered, ranked (roles, tags, class, level; no names)",
        returns = "{n, slots, full, applicants}", run = function() return summary() end })
    T.Register("lfg.recommend", { kind = "read", desc = "Which applicants fill the missing roles, best first, with the reason (no names; the invite stays your click)",
        returns = "{slots, picks}", run = function() return recommend() end })
end

L.Enable()
return L
