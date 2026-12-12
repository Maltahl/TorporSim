-- TorporSim: PvP kill streaks and the duel ladder (4.20, F112; spec naowh-pvp.md, clean room). Opt-in: Settings "pvpLadder" (off by default)
-- records, on this computer only, your honorable-kill streak and your duels per opponent (TorporSimCharDB.pvpLadder). Forever has no
-- combat log, so a kill is the honor chat line and a duel result is the duel system line; a secret message is skipped. Sharing counts
-- with the guild is its own consent, "pvpladder" (Consent.lua): Share() returns counts only (kills, best streak, duels won / lost),
-- never an opponent's name, and nothing without a Yes. Never to John's training; John reads your own numbers through the tools below.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local P = {}
ns.PvpLadder = P
P.GAP = 900 -- seconds without a kill that end a streak
P.MAX = 50 -- opponents kept

local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function now() return (_G.time or os.time)() end
local function on() local S = ns.Settings; return S and S.Get and S.Get("pvpLadder") == true end
local function me() local f = _G.UnitName; if type(f) ~= "function" then return nil end local ok, n = pcall(f, "player"); if ok and type(n) == "string" and not secret(n) then return n end end

local function data(make)
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then return nil end
    if type(c.pvpLadder) ~= "table" then
        if not make then return nil end
        c.pvpLadder = {}
    end
    local d = c.pvpLadder
    d.kills, d.streak, d.best, d.last = tonumber(d.kills) or 0, tonumber(d.streak) or 0, tonumber(d.best) or 0, tonumber(d.last) or 0
    d.won, d.lost = tonumber(d.won) or 0, tonumber(d.lost) or 0
    if type(d.foes) ~= "table" then d.foes = {} end
    return d
end

function P.Stats()
    local d = data(false)
    if not d then return { kills = 0, streak = 0, best = 0, won = 0, lost = 0 } end
    return { kills = d.kills, streak = d.streak, best = d.best, won = d.won, lost = d.lost }
end

-- the opponents, most wins first (then fewest losses, then name)
function P.Ladder()
    local d, out = data(false), {}
    for name, f in pairs((d and d.foes) or {}) do out[#out + 1] = { name = name, w = f.w or 0, l = f.l or 0, at = f.at or 0 } end
    table.sort(out, function(a, b) if a.w ~= b.w then return a.w > b.w end if a.l ~= b.l then return a.l < b.l end return a.name < b.name end)
    return out
end

local function trim(d)
    local n = 0
    for _ in pairs(d.foes) do n = n + 1 end
    while n > P.MAX do
        local worst, key
        for name, f in pairs(d.foes) do
            if not worst or (f.w + f.l) < (worst.w + worst.l) or ((f.w + f.l) == (worst.w + worst.l) and f.at < worst.at) then worst, key = f, name end
        end
        d.foes[key] = nil; n = n - 1
    end
end

---------------------------------------------------------------- kills
-- "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)": the streak only needs the line, not the victim
local function honorPattern()
    local f = type(_G.COMBATLOG_HONORGAIN) == "string" and _G.COMBATLOG_HONORGAIN or "%s dies, honorable kill Rank: %s (Estimated Honor Points: %d)"
    return "^" .. f:gsub("[%(%)%.%[%]%*%+%-%?%^%$]", "%%%0"):gsub("%%s", ".-"):gsub("%%d", "%%d+") .. "$"
end
local function kill()
    local d = data(true)
    if not d then return end
    local t = now()
    if d.last > 0 and t - d.last > P.GAP then d.streak = 0 end
    d.kills, d.streak, d.last = d.kills + 1, d.streak + 1, t
    if d.streak > d.best then d.best = d.streak end
end

---------------------------------------------------------------- duels
-- "%1$s has defeated %2$s in a duel" (winner first) and the retreat line; positional formats: textual order may differ from the numbers
local function compile(fmt)
    local order, pat = {}, ""
    local i, n = 1, #fmt
    while i <= n do
        local c = fmt:sub(i, i)
        local pos = fmt:match("^%%(%d)%$s", i)
        if pos then order[#order + 1] = tonumber(pos); pat = pat .. "(.-)"; i = i + 4
        elseif fmt:sub(i, i + 1) == "%s" then order[#order + 1] = #order + 1; pat = pat .. "(.-)"; i = i + 2
        else pat = pat .. (c:match("[%(%)%.%[%]%*%+%-%?%^%$%%]") and "%" or "") .. c; i = i + 1 end
    end
    return "^" .. pat .. "$", order
end
local function duelFormats()
    local k = type(_G.DUEL_WINNER_KNOCKOUT) == "string" and _G.DUEL_WINNER_KNOCKOUT or "%1$s has defeated %2$s in a duel"
    local r = type(_G.DUEL_WINNER_RETREAT) == "string" and _G.DUEL_WINNER_RETREAT or "%2$s has fled from %1$s in a duel"
    return { k, r }
end
-- -> winner, loser | nil
local function parseDuel(msg)
    for _, f in ipairs(duelFormats()) do
        local pat, order = compile(f)
        local a, b = msg:match(pat)
        if a then
            local got = { a, b }
            local w, l
            for idx, pos in ipairs(order) do if pos == 1 then w = got[idx] elseif pos == 2 then l = got[idx] end end
            return w, l
        end
    end
end
local function duel(msg)
    local w, l = parseDuel(msg)
    local mine = me()
    if not w or not mine or (w ~= mine and l ~= mine) then return end
    local d = data(true)
    if not d then return end
    local foe, won = w == mine and l or w, w == mine
    if not foe or foe == "" or #foe > 60 then return end
    local f = d.foes[foe] or { w = 0, l = 0, at = 0 }
    if won then f.w, d.won = f.w + 1, d.won + 1 else f.l, d.lost = f.l + 1, d.lost + 1 end
    f.at = now()
    d.foes[foe] = f
    trim(d)
end

function P.OnEvent(event, msg)
    if not on() then return end
    if event == "PLAYER_DEAD" then
        local d = data(false)
        if d then d.streak = 0 end
        return
    end
    if type(msg) ~= "string" or secret(msg) then return end
    if event == "CHAT_MSG_COMBAT_HONOR_GAIN" then
        if msg:match(honorPattern()) then kill() end
    elseif event == "CHAT_MSG_SYSTEM" then
        duel(msg)
    end
end

function P.Forget() if type(_G.TorporSimCharDB) == "table" then _G.TorporSimCharDB.pvpLadder = nil end end

-- counts for the guild, only after a Yes to "pvpladder"; no names of opponents (non-guild players are never named)
function P.Share()
    if not (ns.Consent and ns.Consent.Get("pvpladder")) then return nil end
    local s = P.Stats()
    return { kills = s.kills, best = s.best, won = s.won, lost = s.lost }
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        for _, e in ipairs({ "CHAT_MSG_COMBAT_HONOR_GAIN", "CHAT_MSG_SYSTEM", "PLAYER_DEAD" }) do pcall(f.RegisterEvent, f, e) end
        f:SetScript("OnEvent", function(_, e, m) P.OnEvent(e, m) end)
        P.frame = f
    end)
end

---------------------------------------------------------------- John tools (F300): your own numbers, read-only; one setting switch
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("pvp.streaks", { kind = "read", desc = "Your own PvP kill streak: kills, current streak, best streak (empty until recording is on)",
        returns = "{ kills, streak, best, won, lost, recording }",
        run = function() local s = P.Stats(); s.recording = on(); return s end })
    Tools.Register("pvp.duels", { kind = "read", desc = "Your own duel record and your top opponents (no names) by wins",
        returns = "{ won, lost, top = { { w, l } } }",
        run = function()
            local s, l, top = P.Stats(), P.Ladder(), {}
            for i = 1, math.min(5, #l) do top[i] = { w = l[i].w, l = l[i].l } end
            return { won = s.won, lost = s.lost, top = top }
        end })
    Tools.Register("pvp.set_recording", { kind = "action", desc = "Turn recording of your kill streaks and duels on or off (this computer only)",
        args = { on = { type = "boolean", req = true } },
        run = function(a)
            local S = ns.Settings
            if not (S and S.Set) then return false end
            S.Set("pvpLadder", a.on == true)
            return true
        end })
end
return P
