-- TorporSim: Guild mini-games (F338). Dice duel, tic-tac-toe and trivia (lore + quest names from the guild data pack) between two
-- TorporSim users, in the Guild > Chat page (a "Games" view in the chat's place; no new window). Own words, own questions.
-- Wire: Comm kind "J" on the guild addon channel, consent "net". Payload "op;gameid;to;..." (all printable, no "|"), addressed by short
-- name, so everybody else in the guild ignores it. ops: C challenge, A accept, D decline/busy, E quit, R dice roll, X ttt cell,
-- Q trivia question (host -> guest, never the answer), N guest's answer, V reveal (host).
-- Forever rules: nothing is ever sent in combat, in an encounter, in chat lockdown, in an instance or with the setting off (G.Safe,
-- the Governor's MayComm); the player's own actions are refused then, replies to the other side wait in an outbox and go out at the
-- next safe moment, the game clocks stand still meanwhile. Only guildmates can play (the opponent must be in the guild); a name
-- that is not a guildmate shows as "Non-guild <Class>". Dice are honour-system (each side rolls its own die).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local G = {}
ns.Games = G

G.KIND, G.INVITE_TTL, G.IDLE_TTL, G.ROUNDS, G.TIE_MAX, G.OUT_MAX, G.BUSY_GAP = "J", 60, 180, 3, 5, 12, 30
G.GAMES = { "dice", "ttt", "trivia" }
G.TITLE = { dice = "Dice duel", ttt = "Tic-tac-toe", trivia = "Trivia" }
G.EXCLUDED = { "Molten Core", "Blackwing Lair", "Zul'Gurub", "Ruins of Ahn'Qiraj", "Temple of Ahn'Qiraj", "Naxxramas" } -- excluded-raid filter

local function short(n) n = tostring(n or ""); return (n:gsub("%-.*$", "")) end
local function call(f, ...) if type(f) ~= "function" then return nil end; local ok, a, b = pcall(f, ...); if ok then return a, b end end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

---------------------------------------------------------------- pure rules
local LINES = { { 1, 2, 3 }, { 4, 5, 6 }, { 7, 8, 9 }, { 1, 4, 7 }, { 2, 5, 8 }, { 3, 6, 9 }, { 1, 5, 9 }, { 3, 5, 7 } }
-- "X" | "O" | "draw" | nil (still going)
function G.Winner(b)
    for _, l in ipairs(LINES) do
        local c = b[l[1]]
        if c and c ~= "" and c == b[l[2]] and c == b[l[3]] then return c end
    end
    for i = 1, 9 do if b[i] == "" or b[i] == nil then return nil end end
    return "draw"
end

-- privacy: guildmates by name, anybody else only as "Non-guild <Class>"
function G.LabelFor(name, inGuild, class)
    if inGuild then return short(name) end
    local c = type(class) == "string" and class ~= "" and (class:lower():gsub("^%l", string.upper)) or "player"
    return "Non-guild " .. c
end

-- the text of anything that comes off the wire: printable ASCII only, no field separators, cut
local function clean(s, n)
    s = tostring(s or ""):gsub("[^\32-\126]", "?"):gsub("[;|]", ","):gsub("^%s+", ""):gsub("%s+$", "")
    return s:sub(1, n or 40)
end
G.clean = clean

function G.Excluded(s)
    local t = tostring(s or ""):lower():gsub("\226\128\153", "'")
    for _, r in ipairs(G.EXCLUDED) do if t:find(r:lower(), 1, true) then return true end end
    return t:find("ahn'qiraj", 1, true) or t:find("ahn qiraj", 1, true) or t:find("zul gurub", 1, true) or t:find("naxxramas", 1, true) or false -- excluded-raid filter
end

---------------------------------------------------------------- the question bank
-- zone/city, class/resource and profession facts (all Classic-era, none from an excluded raid)
local ZONES = { "Elwynn Forest", "Dun Morogh", "Teldrassil", "Durotar", "Mulgore", "Tirisfal Glades", "Westfall", "Duskwood", "Redridge Mountains",
    "The Barrens", "Stranglethorn Vale", "Tanaris", "Winterspring", "Wetlands", "Dustwallow Marsh", "Silverpine Forest", "Darkshore", "Ashenvale", "Felwood", "Un'Goro Crater" }
local PLACES = { { "Goldshire", "Elwynn Forest" }, { "Kharanos", "Dun Morogh" }, { "Dolanaar", "Teldrassil" }, { "Razor Hill", "Durotar" },
    { "Bloodhoof Village", "Mulgore" }, { "Brill", "Tirisfal Glades" }, { "Sentinel Hill", "Westfall" }, { "Darkshire", "Duskwood" },
    { "Lakeshire", "Redridge Mountains" }, { "The Crossroads", "The Barrens" }, { "Booty Bay", "Stranglethorn Vale" }, { "Gadgetzan", "Tanaris" },
    { "Everlook", "Winterspring" }, { "Menethil Harbor", "Wetlands" }, { "Theramore Isle", "Dustwallow Marsh" }, { "The Sepulcher", "Silverpine Forest" },
    { "Auberdine", "Darkshore" }, { "Astranaar", "Ashenvale" }, { "Marshal's Refuge", "Un'Goro Crater" } }
local LORE = {
    { "Which city is the capital of the Orcs of the Horde?", "Orgrimmar", { "Thunder Bluff", "Undercity", "Ironforge", "Darnassus", "Stormwind City" } },
    { "Which city is the home of the Tauren?", "Thunder Bluff", { "Orgrimmar", "Undercity", "Darnassus", "Ironforge" } },
    { "Which city lies beneath the ruins of Lordaeron?", "Undercity", { "Orgrimmar", "Thunder Bluff", "Ironforge", "Stormwind City" } },
    { "Which city is the home of the Dwarves?", "Ironforge", { "Stormwind City", "Darnassus", "Undercity", "Orgrimmar" } },
    { "Which city is the home of the Night Elves?", "Darnassus", { "Ironforge", "Stormwind City", "Thunder Bluff", "Undercity" } },
    { "Where do Human characters begin their journey?", "Elwynn Forest", { "Westfall", "Dun Morogh", "Teldrassil", "Duskwood" } },
    { "Where do Night Elf characters begin their journey?", "Teldrassil", { "Darkshore", "Ashenvale", "Mulgore", "Elwynn Forest" } },
    { "Where do Tauren characters begin their journey?", "Mulgore", { "The Barrens", "Durotar", "Tirisfal Glades", "Teldrassil" } },
    { "Where do Undead characters begin their journey?", "Tirisfal Glades", { "Silverpine Forest", "Durotar", "Mulgore", "Duskwood" } },
    { "Where do Orc characters begin their journey?", "Durotar", { "Mulgore", "The Barrens", "Tirisfal Glades", "Silverpine Forest" } },
    { "Where do Dwarf characters begin their journey?", "Dun Morogh", { "Wetlands", "Elwynn Forest", "Redridge Mountains", "Teldrassil" } },
    { "Which zone holds the Deadmines?", "Westfall", { "Duskwood", "Elwynn Forest", "Redridge Mountains", "Wetlands" } },
    { "Which zone holds the Wailing Caverns?", "The Barrens", { "Durotar", "Mulgore", "Ashenvale", "Tanaris" } },
    { "Which zone holds Shadowfang Keep?", "Silverpine Forest", { "Tirisfal Glades", "Duskwood", "Ashenvale", "Westfall" } },
    { "Which class gathers Rage as its resource?", "Warrior", { "Mage", "Rogue", "Priest", "Hunter" } },
    { "Which class uses Combo Points?", "Rogue", { "Warrior", "Paladin", "Hunter", "Priest" } },
    { "Which class summons an Imp?", "Warlock", { "Mage", "Priest", "Druid", "Hunter" } },
    { "Which class drops Totems?", "Shaman", { "Druid", "Paladin", "Warlock", "Hunter" } },
    { "Which class casts Moonfire?", "Druid", { "Priest", "Mage", "Shaman", "Warlock" } },
    { "Which class can tame beasts?", "Hunter", { "Druid", "Warlock", "Rogue", "Shaman" } },
    { "Which profession makes bandages from cloth?", "First Aid", { "Tailoring", "Alchemy", "Cooking", "Enchanting" } },
    { "Which profession brews potions and elixirs?", "Alchemy", { "Cooking", "Blacksmithing", "Enchanting", "Leatherworking" } },
    { "Which profession turns ore and stone into metal gear?", "Blacksmithing", { "Alchemy", "Tailoring", "Engineering", "Enchanting" } },
    { "Which profession disenchants gear into dust?", "Enchanting", { "Alchemy", "Jewelcrafting", "Tailoring", "Engineering" } },
    { "Which of these races fights for the Horde?", "Troll", { "Gnome", "Dwarf", "Human", "Night Elf" } },
    { "Which of these races fights for the Alliance?", "Gnome", { "Troll", "Orc", "Tauren", "Undead" } },
    { "Which racial mount type do Tauren ride?", "Kodo", { "Wolf", "Raptor", "Ram", "Mechanostrider" } },
    { "Which racial mount type do Orcs ride?", "Wolf", { "Kodo", "Raptor", "Ram", "Skeletal Horse" } },
    { "Which racial mount type do Gnomes ride?", "Mechanostrider", { "Ram", "Wolf", "Kodo", "Frostsaber" } },
    { "Which racial mount type do Night Elves ride?", "Nightsaber", { "Ram", "Kodo", "Wolf", "Mechanostrider" } },
}

local function shuffle(list, rand)
    for i = #list, 2, -1 do
        local j = math.max(1, math.min(i, math.floor(tonumber(rand(i)) or 1)))
        list[i], list[j] = list[j], list[i]
    end
    return list
end
-- answer + 3 wrong ones (distinct, cut to 24) in a random order -> opts, index of the answer
local function options(answer, wrong, rand)
    local pool, seen = {}, { [answer] = true }
    for _, w in ipairs(wrong) do if not seen[w] then seen[w] = true; pool[#pool + 1] = w end end
    shuffle(pool, rand)
    local opts = { answer }
    for i = 1, 3 do opts[#opts + 1] = pool[i] end
    if #opts < 4 then return nil end
    shuffle(opts, rand)
    for i, o in ipairs(opts) do if o == answer then return opts, i end end
end
local function cut(s, n) s = tostring(s); return #s > n and s:sub(1, n) or s end

-- quest names and levels from the guild data pack (QuestGraph); nothing when the pack is not there
local function questPool()
    local QG = ns.QuestGraph
    local g = QG and QG.Graph and call(QG.Graph)
    local q = type(g) == "table" and type(g.q) == "table" and g.q
    if not q then return {} end
    local ids, out = {}, {}
    for id in pairs(q) do if type(id) == "number" then ids[#ids + 1] = id end end
    table.sort(ids)
    for _, id in ipairs(ids) do
        local e = q[id]
        local n, l = type(e) == "table" and e.n, type(e) == "table" and tonumber(e.l)
        if type(n) == "string" and l and l >= 1 and l <= 70 and #n >= 4 and #n <= 40 and not n:find("[^\32-\126]") and not n:find("[;|\"]")
            and not G.Excluded(n) then
            out[#out + 1] = { n = n, l = math.floor(l) }
        end
    end
    return out
end

-- n questions: { text, opts = { 4 }, ans = 1..4 }. rand(n) -> 1..n (injected for tests)
function G.Bank(rand, n)
    rand = rand or function(k) return math.random(k) end
    local lore, quests, out = {}, questPool(), {}
    for _, e in ipairs(LORE) do lore[#lore + 1] = { e[1], e[2], e[3] } end
    for _, p in ipairs(PLACES) do
        local wrong = {}
        for _, z in ipairs(ZONES) do if z ~= p[2] then wrong[#wrong + 1] = z end end
        lore[#lore + 1] = { "In which zone is " .. p[1] .. "?", p[2], wrong }
    end
    shuffle(lore, rand)
    local used = {}
    local function distinctLevels(l)
        local ls, seen = {}, { [l] = true }
        for _, e in ipairs(quests) do if not seen[e.l] then seen[e.l] = true; ls[#ls + 1] = e.l end end
        return ls
    end
    local levelsOk = #quests > 0 and #distinctLevels(quests[1].l) >= 3
    local nextLore = 1
    for _ = 1, n do
        local made
        if levelsOk and #quests > 0 and rand(2) == 2 then
            local e = quests[math.max(1, math.min(#quests, rand(#quests)))]
            local wrong = {}
            for _, l in ipairs(distinctLevels(e.l)) do wrong[#wrong + 1] = tostring(l) end
            local opts, ans = options(tostring(e.l), wrong, rand)
            if opts then made = { text = cut('What level is the quest "' .. e.n .. '"?', 80), opts = opts, ans = ans } end
        end
        if not made then
            local e = lore[nextLore]; nextLore = nextLore % #lore + 1
            local opts, ans = options(e[2], e[3], rand)
            for i, o in ipairs(opts or {}) do opts[i] = cut(o, 24) end
            made = { text = cut(e[1], 80), opts = opts, ans = ans }
        end
        out[#out + 1] = made
    end
    return out
end

---------------------------------------------------------------- the safe-moment rule
-- -> true | nil, why ("off" | "combat" | "encounter" | "chat" | "instance")
function G.Safe()
    local S = ns.Settings
    if S and S.Get and S.Get("games") == false then return nil, "off" end
    local ic = _G.InCombatLockdown
    if type(ic) == "function" and ic() then return nil, "combat" end
    local Gv = ns.Governor
    if Gv then
        if Gv.MayComm and not Gv.MayComm() then return nil, (Gv.Encounter and Gv.Encounter()) and "encounter" or "combat" end
        if Gv.Quiet and Gv.Quiet() then return nil, "encounter" end
    end
    local C = _G.C_ChatInfo
    if C and call(C.InChatMessagingLockdown) then return nil, "chat" end
    local inst, kind = call(_G.IsInInstance)
    if inst and kind ~= "none" then return nil, "instance" end -- Comm holds everything but positions in an instance
    return true
end

---------------------------------------------------------------- the engine (one per client; tests run two)
local E = {}
E.__index = E
local counter = 0

local function split(s)
    local out, i = {}, 1
    s = tostring(s or "") .. ";"
    while i <= #s and #out < 12 do
        local j = s:find(";", i, true)
        out[#out + 1] = s:sub(i, j - 1)
        i = j + 1
    end
    return out
end

-- opts: me() short own name, safe() -> true | nil, why, send(payload) -> id | nil, why, now(), rand(n), inGuild(name), bank(rand, n), changed()
function G.New(o)
    local e = setmetatable({ o = o or {}, g = nil, out = {} }, E)
    return e
end
function E:me() return short(self.o.me and self.o.me() or call(_G.UnitName, "player") or "?") end
function E:now() return (self.o.now or function() return (_G.GetTime or os.clock)() end)() end
function E:rand(n) return (self.o.rand or function(k) return math.random(k) end)(n) end
function E:safe() if self.o.safe then return self.o.safe() end return G.Safe() end
function E:guild(name) if self.o.inGuild then return self.o.inGuild(name) end local C = ns.Comm; return C and C.InGuild and C.InGuild(name) or false end
function E:changed() if self.o.changed then pcall(self.o.changed) end end
function E:rawSend(p)
    if self.o.send then return self.o.send(p) end
    local C = ns.Comm
    if not (C and C.Send) then return nil, "no comm" end
    return C.Send(G.KIND, p, { prio = "NORMAL", maxAge = 30 })
end

-- queue a reply; it goes now when it is safe, else at the next Flush (Tick, or after combat)
function E:post(op, ...)
    local g = self.g
    if not g then return end
    local f = { op, g.id, short(g.opp) }
    for _, v in ipairs({ ... }) do f[#f + 1] = tostring(v) end
    local p = table.concat(f, ";")
    if #self.out >= G.OUT_MAX then table.remove(self.out, 1) end
    self.out[#self.out + 1] = p
    self:Flush()
end
function E:postTo(op, id, to, ...)
    if #self.out >= G.OUT_MAX then table.remove(self.out, 1) end
    local f = { op, id, short(to) }
    for _, v in ipairs({ ... }) do f[#f + 1] = tostring(v) end
    self.out[#self.out + 1] = table.concat(f, ";")
    self:Flush()
end
function E:Flush()
    while #self.out > 0 do
        if not self:safe() then return false end
        local p = table.remove(self.out, 1)
        self:rawSend(p)
    end
    return true
end

local function newId(self)
    counter = counter + 1
    return string.format("%x%x%x", counter % 4096, math.floor(self:now()) % 65536, math.random(0, 4095))
end

local function reset(self, why)
    self.g = nil
    self.last = why
    self:changed()
end

-- a game's result from my side
local function finish(self, result)
    local g = self.g
    g.phase, g.result, g.last = "done", result, self:now()
    self:changed()
end

function E:Challenge(name, game)
    name = tostring(name or "")
    if name:find("[;|%c]") then return nil, "bad name" end
    name = short(name)
    if not G.TITLE[game] then return nil, "game" end
    if self.g then return nil, "busy" end
    if name == "" or name:lower() == self:me():lower() then return nil, "self" end
    local ok, why = self:safe()
    if not ok then return nil, why end
    if not self:guild(name) then return nil, "not in guild" end
    local id = newId(self)
    local sent, e = self:rawSend(table.concat({ "C", id, name, game }, ";"))
    if not sent then return nil, e or "not sent" end
    self.g = { id = id, game = game, opp = name, role = "host", phase = "invited-out", at = self:now(), last = self:now() }
    self:changed()
    return true
end

local function start(self)
    local g = self.g
    g.phase, g.last = "playing", self:now()
    if g.game == "dice" then
        g.round, g.mine, g.theirs, g.rolls = 1, {}, {}, {}
        self:roll()
    elseif g.game == "ttt" then
        g.board, g.turn, g.mark = { "", "", "", "", "", "", "", "", "" }, "host", g.role == "host" and "X" or "O"
    else
        g.idx, g.score = 0, { host = 0, guest = 0 }
        g.mineAns, g.theirAns = {}, {}
        if g.role == "host" then
            g.qs = (self.o.bank or G.Bank)(function(n) return self:rand(n) end, G.ROUNDS)
            self:ask()
        end
    end
    self:changed()
end

function E:Accept()
    local g = self.g
    if not (g and g.phase == "invited-in") then return nil, "no invite" end
    local ok, why = self:safe()
    if not ok then return nil, why end
    self:post("A")
    start(self)
    return true
end
function E:Decline()
    local g = self.g
    if not (g and g.phase == "invited-in") then return nil, "no invite" end
    self:post("D")
    reset(self, "declined")
    return true
end
function E:Quit()
    local g = self.g
    if not g then return nil, "no game" end
    if g.phase ~= "done" then self:post("E") end
    reset(self, g.phase == "done" and "closed" or "quit")
    return true
end

---------------------------------------------------------------- dice
function E:roll()
    local g = self.g
    local n = math.max(1, math.min(100, math.floor(tonumber(self:rand(100)) or 1)))
    g.mine[g.round] = n
    self:post("R", g.round, n)
    self:dicecheck()
end
function E:dicecheck()
    local g = self.g
    while g and g.phase == "playing" and g.mine[g.round] and g.theirs[g.round] do
        local m, t = g.mine[g.round], g.theirs[g.round]
        g.rolls[#g.rolls + 1] = { mine = m, theirs = t }
        if m ~= t then return finish(self, m > t and "win" or "lose") end
        if g.round >= G.TIE_MAX then return finish(self, "draw") end
        g.round = g.round + 1
        local n = math.max(1, math.min(100, math.floor(tonumber(self:rand(100)) or 1)))
        g.mine[g.round] = n
        self:post("R", g.round, n)
    end
    self:changed()
end

---------------------------------------------------------------- tic-tac-toe
function E:Move(cell)
    local g = self.g
    if not (g and g.game == "ttt" and g.phase == "playing") then return nil, "no game" end
    local ok, why = self:safe()
    if not ok then return nil, why end
    if g.turn ~= g.role or type(cell) ~= "number" or cell ~= math.floor(cell) or cell < 1 or cell > 9 or g.board[cell] ~= "" then return nil, "illegal" end
    g.board[cell], g.turn, g.last = g.mark, g.role == "host" and "guest" or "host", self:now()
    self:post("X", cell)
    local w = G.Winner(g.board)
    if w then finish(self, w == "draw" and "draw" or (w == g.mark and "win" or "lose")) else self:changed() end
    return true
end

---------------------------------------------------------------- trivia
function E:ask()
    local g = self.g
    g.idx = g.idx + 1
    local q = g.qs[g.idx]
    g.q = { text = q.text, opts = q.opts }
    self:post("Q", g.idx, clean(q.text, 80), clean(q.opts[1], 24), clean(q.opts[2], 24), clean(q.opts[3], 24), clean(q.opts[4], 24))
end
function E:Answer(choice)
    local g = self.g
    if not (g and g.game == "trivia" and g.phase == "playing" and g.q) or g.mineAns[g.idx] then return nil, "no question" end
    local ok, why = self:safe()
    if not ok then return nil, why end
    if type(choice) ~= "number" or choice ~= math.floor(choice) or choice < 1 or choice > 4 then return nil, "choice" end
    g.mineAns[g.idx], g.last = choice, self:now()
    if g.role == "guest" then self:post("N", g.idx, choice) end
    self:reveal()
    self:changed()
    return true
end
-- host: both answered -> score, reveal, next question or the end
function E:reveal()
    local g = self.g
    if g.role ~= "host" or not (g.mineAns[g.idx] and g.theirAns[g.idx]) then return end
    local q = g.qs[g.idx]
    if g.mineAns[g.idx] == q.ans then g.score.host = g.score.host + 1 end
    if g.theirAns[g.idx] == q.ans then g.score.guest = g.score.guest + 1 end
    g.shown = { idx = g.idx, ans = q.ans, mine = g.mineAns[g.idx], theirs = g.theirAns[g.idx] }
    self:post("V", g.idx, q.ans, g.mineAns[g.idx])
    if g.idx >= #g.qs then
        g.q = nil
        local d = g.score.host - g.score.guest
        finish(self, d > 0 and "win" or d < 0 and "lose" or "draw")
    else self:ask() end
end

---------------------------------------------------------------- receiving
function E:OnMessage(sender, payload)
    if type(payload) ~= "string" or #payload > 250 then return end
    local f = split(payload)
    local op, id, to = f[1], f[2], f[3]
    if not (op and #op == 1 and id and id ~= "" and #id <= 12 and to) then return end
    if to:lower() ~= self:me():lower() then return end -- for somebody else
    local S = ns.Settings
    if S and S.Get and S.Get("games") == false and not self.o.safe then return end
    local g = self.g
    local from = short(sender)
    if op == "C" then
        local game = f[4]
        if not G.TITLE[game] or not self:guild(from) then return end
        if g or not self:safe() then
            -- busy: one reply per sender per window (a flood of challenges must not become a flood of replies); a challenge we cannot
            -- answer now simply times out on their side
            local t = self:now()
            self.busyAt = self.busyAt or {}
            local k = from:lower()
            if g and g.id ~= id and (not self.busyAt[k] or t - self.busyAt[k] >= G.BUSY_GAP) then
                self.busyAt[k] = t
                local n = 0
                for _ in pairs(self.busyAt) do n = n + 1 end
                if n > 50 then self.busyAt = { [k] = t } end
                self:postTo("D", id, from)
            end
            return
        end
        self.g = { id = id, game = game, opp = from, role = "guest", phase = "invited-in", at = self:now(), last = self:now() }
        self:changed()
        if self.o.notify then pcall(self.o.notify, G.LabelFor(from, true), game) end
        return
    end
    if not g or g.id ~= id or from:lower() ~= short(g.opp):lower() then return end
    g.last = self:now()
    if op == "A" and g.phase == "invited-out" then start(self)
    elseif op == "D" and (g.phase == "invited-out" or g.phase == "invited-in") then reset(self, "declined")
    elseif op == "E" then reset(self, "left")
    elseif op == "R" and g.game == "dice" and g.phase == "playing" then
        local r, n = tonumber(f[4]), tonumber(f[5])
        if r and n and r == math.floor(r) and n == math.floor(n) and r >= 1 and r <= G.TIE_MAX and n >= 1 and n <= 100 and not g.theirs[r] then
            g.theirs[r] = n
            self:dicecheck()
        end
    elseif op == "X" and g.game == "ttt" and g.phase == "playing" then
        local cell = tonumber(f[4])
        local their = g.role == "host" and "guest" or "host"
        if cell and cell == math.floor(cell) and cell >= 1 and cell <= 9 and g.turn == their and g.board[cell] == "" then
            g.board[cell], g.turn = g.mark == "X" and "O" or "X", g.role
            local w = G.Winner(g.board)
            if w then finish(self, w == "draw" and "draw" or (w == g.mark and "win" or "lose")) else self:changed() end
        end
    elseif op == "Q" and g.game == "trivia" and g.phase == "playing" and g.role == "guest" then
        local idx = tonumber(f[4])
        if idx and idx == g.idx + 1 and idx <= G.ROUNDS and f[5] and f[9] then
            g.idx = idx
            g.q = { text = clean(f[5], 80), opts = { clean(f[6], 24), clean(f[7], 24), clean(f[8], 24), clean(f[9], 24) } }
            self:changed()
        end
    elseif op == "N" and g.game == "trivia" and g.phase == "playing" and g.role == "host" then
        local idx, c = tonumber(f[4]), tonumber(f[5])
        if idx and idx == g.idx and c and c == math.floor(c) and c >= 1 and c <= 4 and not g.theirAns[idx] then
            g.theirAns[idx] = c
            self:reveal()
            self:changed()
        end
    elseif op == "V" and g.game == "trivia" and g.phase == "playing" and g.role == "guest" then
        local idx, ans, hc = tonumber(f[4]), tonumber(f[5]), tonumber(f[6])
        if idx and idx == g.idx and g.mineAns[idx] and ans and ans >= 1 and ans <= 4 and hc and hc >= 1 and hc <= 4 and not (g.shown and g.shown.idx == idx) then
            if g.mineAns[idx] == ans then g.score.guest = g.score.guest + 1 end
            if hc == ans then g.score.host = g.score.host + 1 end
            g.shown = { idx = idx, ans = ans, mine = g.mineAns[idx], theirs = hc }
            if idx >= G.ROUNDS then
                g.q = nil
                local d = g.score.guest - g.score.host
                finish(self, d > 0 and "win" or d < 0 and "lose" or "draw")
            else self:changed() end
        end
    end
end

---------------------------------------------------------------- clocks, view
-- timeouts; while it is not safe (combat, encounter) the clocks stand still
function E:Tick()
    self:Flush()
    local g = self.g
    if not g then return end
    local t = self:now()
    if not self:safe() then g.last, g.at = t, g.phase:find("^invited") and t or g.at; return end
    local ttl = (g.phase == "invited-out" or g.phase == "invited-in") and G.INVITE_TTL or G.IDLE_TTL
    if t - (g.last or t) > ttl then reset(self, "timed out") end
end

function E:Active() return self.g ~= nil end
function E:View()
    local g = self.g
    if not g then return { phase = "idle", last = self.last } end
    local v = { phase = g.phase, game = g.game, id = g.id, role = g.role, result = g.result,
        opp = G.LabelFor(g.opp, self:guild(g.opp)), title = G.TITLE[g.game] }
    if g.game == "dice" then v.rolls = g.rolls
    elseif g.game == "ttt" then
        v.board, v.mark = g.board, g.mark
        v.canMove = g.phase == "playing" and g.turn == g.role
    else
        v.q, v.shown, v.answered = g.q, g.shown, g.mineAns and g.mineAns[g.idx]
        if g.score then v.scores = { me = g.role == "host" and g.score.host or g.score.guest, opp = g.role == "host" and g.score.guest or g.score.host } end
        v.n = G.ROUNDS
    end
    return v
end

---------------------------------------------------------------- the client's engine
G.eng = G.New({ changed = function() if G.changed then G.changed() end end,
    notify = function(who, game) say(who .. " challenges you to " .. G.TITLE[game]:lower() .. ": Guild > Chat > Games") end })
G.engine = G.eng
function G.Challenge(n, g) return G.eng:Challenge(n, g) end
function G.OnMessage(sender, payload) return G.eng:OnMessage(sender, payload) end

local function tickLoop()
    local T = _G.C_Timer
    if not (T and T.After) then return end
    G.eng:Tick()
    if G.eng:Active() or #G.eng.out > 0 then G.looping = true; T.After(5, tickLoop) else G.looping = false end
end
local prev = G.eng.o.changed
G.eng.o.changed = function() prev(); if not G.looping then tickLoop() end end

function G.OnEvent(e)
    if e == "PLAYER_REGEN_ENABLED" or e == "ENCOUNTER_END" then G.eng:Flush() end
end
local f = _G.CreateFrame and call(_G.CreateFrame, "Frame")
if f and f.RegisterEvent then
    for _, e in ipairs({ "PLAYER_REGEN_ENABLED", "ENCOUNTER_END" }) do pcall(f.RegisterEvent, f, e) end
    pcall(f.SetScript, f, "OnEvent", function(_, e) G.OnEvent(e) end)
end

if ns.Comm and ns.Comm.Register then ns.Comm.Register(G.KIND, function(sender, payload) G.eng:OnMessage(sender, payload) end, "net") end

---------------------------------------------------------------- the view (Guild > Chat > Games)
local WHY = { combat = "You are in combat: games wait until it is over.", encounter = "An encounter is running: games wait until it is over.",
    instance = "Games only run in the open world (the guild channel is held inside instances).", chat = "Chat is locked right now: try again in a moment.",
    off = "Mini-games are off (Settings).", busy = "Finish or leave the running game first.", ["not in guild"] = "That name is not in your guild.",
    self = "Pick a guildmate, not yourself.", consent = "Turn on \"Talk to guildmates' TorporSim\" in Settings > Privacy first.", game = "Pick a game." }
local function why(w) return WHY[w] or ("Not now: " .. tostring(w)) end

-- the pane inside Guild > Chat's body; -> { frame, Refresh }
function G.Build(parent)
    local T = ns.Theme
    local u = { btn = {}, cells = {}, opts = {} }
    G.ui = u
    local f = _G.CreateFrame("Frame", nil, parent)
    f:SetAllPoints(parent)
    u.frame = f
    u.title = T.Text(f, "Mini-games with guildmates who run TorporSim", T.C.gold); u.title:SetPoint("TOPLEFT", 0, -4)
    local ok, eb = pcall(_G.CreateFrame, "EditBox", "TorporSimGamesName", f, "InputBoxTemplate")
    if not ok then eb = _G.CreateFrame("EditBox", nil, f) end
    eb:SetSize(130, 20); eb:SetPoint("TOPLEFT", 6, -28); eb:SetAutoFocus(false); pcall(eb.SetMaxLetters, eb, 24)
    eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    u.name = eb
    local hint = T.Text(f, "guildmate's name", T.C.muted); hint:SetPoint("LEFT", eb, "RIGHT", 6, 0)
    local x = 0
    for _, key in ipairs(G.GAMES) do
        local b = T.Button(f, G.TITLE[key], 96, function()
            local ok2, w = G.eng:Challenge(eb:GetText() or "", key)
            if not ok2 then u.note = why(w) else u.note = nil end
            G.Refresh()
        end, false, 20)
        b:SetPoint("TOPLEFT", 6 + x, -56); x = x + 102
        b.tip = key == "dice" and "Both roll 1-100 (honour system), the higher roll wins"
            or key == "ttt" and "You play X and move first" or "Three questions: Torpor lore and quest levels"
        u.btn[key] = b
    end
    u.status = T.Text(f, "", T.C.text); u.status:SetPoint("TOPLEFT", 6, -86); u.status:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    u.status:SetJustifyH("LEFT"); u.status:SetJustifyV("TOP")
    u.accept = T.Button(f, "Accept", 80, function()
        local ok2, w = G.eng:Accept()
        u.note = (not ok2) and why(w) or nil
        G.Refresh()
    end, true, 20)
    u.accept:SetPoint("TOPLEFT", 6, -112)
    u.decline = T.Button(f, "Decline", 80, function() G.eng:Decline(); G.Refresh() end, false, 20); u.decline:SetPoint("TOPLEFT", 92, -112)
    u.quit = T.Button(f, "Leave game", 90, function() G.eng:Quit(); G.Refresh() end, false, 20); u.quit:SetPoint("TOPLEFT", 6, -112)
    for i = 1, 9 do
        local c = T.Button(f, "", 40, function()
            local ok2, w = G.eng:Move(i)
            if not ok2 then u.note = (w == "illegal") and nil or why(w) end
            G.Refresh()
        end, false, 40)
        c:SetPoint("TOPLEFT", 6 + ((i - 1) % 3) * 44, -140 - math.floor((i - 1) / 3) * 44)
        u.cells[i] = c
    end
    for i = 1, 4 do
        local b = T.Button(f, "", 260, function()
            local ok2, w = G.eng:Answer(i)
            if not ok2 then u.note = why(w) end
            G.Refresh()
        end, false, 22)
        b:SetPoint("TOPLEFT", 6, -150 - (i - 1) * 26)
        u.opts[i] = b
    end
    u.question = T.Text(f, "", T.C.gold); u.question:SetPoint("TOPLEFT", 6, -136); u.question:SetPoint("RIGHT", f, "RIGHT", -10, 0)
    u.question:SetJustifyH("LEFT")
    f:SetScript("OnShow", function() G.Refresh() end)
    G.Refresh()
    return u
end

local function resultText(v)
    local r = v.result == "win" and "You won" or v.result == "lose" and "You lost" or "A draw"
    return r .. " against " .. v.opp .. "."
end
function G.Refresh()
    local u = G.ui
    if not u then return end
    local v = G.eng:View()
    local lines = {}
    local function show(w, on) if w then w:SetShown(on and true or false) end end
    local idle = v.phase == "idle"
    for _, key in ipairs(G.GAMES) do show(u.btn[key], idle) end
    show(u.name, idle)
    show(u.accept, v.phase == "invited-in"); show(u.decline, v.phase == "invited-in")
    show(u.quit, v.phase == "playing" or v.phase == "done" or v.phase == "invited-out")
    u.quit:SetText(v.phase == "done" and "Close" or "Leave game")
    local ttt = v.game == "ttt" and (v.phase == "playing" or v.phase == "done")
    local tri = v.game == "trivia" and v.phase == "playing" and v.q ~= nil
    for i = 1, 9 do
        local c = u.cells[i]
        show(c, ttt)
        if ttt then c:SetText(v.board[i] or "") end
    end
    for i = 1, 4 do
        show(u.opts[i], tri)
        if tri then u.opts[i]:SetText((v.answered == i and "> " or "") .. tostring(v.q.opts[i] or "")) end
    end
    show(u.question, tri)
    if tri then u.question:SetText(string.format("Question %.0f of %.0f: %s", math.min(v.n, (G.eng.g and G.eng.g.idx) or 1), v.n, v.q.text)) end
    if idle then
        lines[#lines + 1] = "Type a guildmate's name and pick a game. They need TorporSim and must be online."
        if v.last == "declined" then lines[#lines + 1] = "They said no (or are busy)."
        elseif v.last == "timed out" then lines[#lines + 1] = "The game timed out."
        elseif v.last == "left" then lines[#lines + 1] = "Your opponent left the game." end
    elseif v.phase == "invited-out" then lines[#lines + 1] = "Waiting for " .. v.opp .. " to answer (" .. v.title .. ")..."
    elseif v.phase == "invited-in" then lines[#lines + 1] = v.opp .. " challenges you to " .. v.title:lower() .. "."
    elseif v.game == "dice" then
        for i, r in ipairs(v.rolls or {}) do lines[#lines + 1] = string.format("Round %.0f: you %.0f, %s %.0f%s", i, r.mine, v.opp, r.theirs, r.mine == r.theirs and " (tie, again)" or "") end
        if v.phase == "playing" then lines[#lines + 1] = "Rolling... waiting for " .. v.opp .. "." end
    elseif v.game == "ttt" then
        lines[#lines + 1] = v.phase == "done" and "" or (v.canMove and "Your move (you are " .. v.mark .. ")." or "Waiting for " .. v.opp .. " (you are " .. v.mark .. ").")
    elseif v.game == "trivia" then
        if v.scores then lines[#lines + 1] = string.format("Score: you %.0f, %s %.0f", v.scores.me, v.opp, v.scores.opp) end
        if v.shown then lines[#lines + 1] = string.format("Last answer: %.0f (yours %.0f, theirs %.0f)", v.shown.ans, v.shown.mine, v.shown.theirs) end
        if v.phase == "playing" and not v.q then lines[#lines + 1] = "Waiting for the next question..." end
    end
    if v.phase == "done" then table.insert(lines, 1, resultText(v)) end
    local ok, w = G.Safe()
    if not ok and (v.phase ~= "idle" or u.note) then lines[#lines + 1] = why(w) end
    if u.note then lines[#lines + 1] = u.note end
    u.status:SetText(table.concat(lines, "\n"))
    -- the question and board sit under the status text
    local h = tonumber(u.status:GetStringHeight()) or 40
    u.status:SetHeight(h)
end
G.eng.o.changed = (function(prev) return function() prev(); if G.ui and G.ui.frame and G.ui.frame:IsShown() then G.Refresh() end end end)(G.eng.o.changed)

---------------------------------------------------------------- John tools (F300): reading and the safe local actions; reaching another player is a button
local T = ns.Tools
if T and T.Register then
    local function label(v) return v end
    T.Register("games.status", { kind = "read", desc = "The mini-game running or offered now (dice duel, tic-tac-toe, trivia)",
        returns = "{ phase, game, opp (guildmates only, else Non-guild), result, why = reason it is refused now }",
        run = function()
            local v = G.eng:View()
            local ok, why = G.Safe()
            return { phase = v.phase, game = v.game, opp = v.opp, result = v.result, why = (not ok) and why or nil }
        end })
    T.Register("games.open", { kind = "action", desc = "Open Guild > Chat on the Games view", run = function()
        if ns.UI and ns.UI.Open then ns.UI.Open("gchat") end
        if ns.GuildChat and ns.GuildChat.ShowGames then ns.GuildChat.ShowGames(true) end
        return true
    end })
    T.Register("games.stop", { kind = "action", desc = "Leave the running mini-game or turn an offer down", returns = "true | false",
        run = function() local g = G.eng.g; if g and g.phase == "invited-in" then return G.eng:Decline() and true or false end; return G.eng:Quit() and true or false end })
    T.Register("games.challenge", { kind = "prepare", desc = "Prepare a button that challenges a guildmate to a mini-game (they must run TorporSim)",
        args = { name = { type = "string", req = true, max = 24 }, game = { type = "enum", req = true, values = G.GAMES } }, returns = "{ prepared = label }",
        run = function(a)
            local n = clean(a.name, 24)
            return { label = "Challenge " .. n .. ": " .. G.TITLE[a.game]:lower(), click = function()
                local ok, why = G.eng:Challenge(n, a.game)
                if not ok then say("Mini-game not started: " .. tostring(why)) end
            end }
        end })
    T.Register("games.accept_invite", { kind = "prepare", desc = "Prepare a button that takes the mini-game offer waiting for the player",
        returns = "{ prepared = label }",
        run = function()
            local v = G.eng:View()
            if v.phase ~= "invited-in" then error("no offer waiting", 0) end
            return { label = "Play " .. v.title:lower() .. " with " .. v.opp, click = function()
                local ok, why = G.eng:Accept()
                if not ok then say("Mini-game not started: " .. tostring(why)) end
            end }
        end })
end
return G
