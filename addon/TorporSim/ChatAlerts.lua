-- ChatAlerts.lua (F419): toasts and sounds for the chat. Four kinds, each with its own pop-up and sound switch: whispers (from others),
-- your name, alert words, raid warnings. A toast is a small card drawn by the chat window itself (above it, newest lowest, three at most,
-- the oldest drops); left-click opens that conversation, right-click dismisses. One sound every 2 s at most. Quiet in combat and in
-- dungeons; held (never shown or heard) while the F001 Governor is quiet. A secret line plays its sound and never shows text.
-- Local only: nothing here sends, saves or shares a line, and the alert word list never leaves this client.
-- Clean-room spec: torpor-specs chat-history-alerts.md section 6 (+ chat-view.md, encounter-silence-governor.md).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.ChatAlerts = A

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function Cc() return ns.Chat end
local function now() local f = _G.GetTime; return type(f) == "function" and f() or 0 end
local function say(msg) pcall(print, "|cffF0B938TorporSim:|r " .. msg) end

A.KINDS = { "whisper", "name", "words", "raid" }
A.MAX, A.SOUND_GAP, A.HOLD_TTL, A.FADE, A.CARD_H, A.GAP = 3, 2, 120, 0.5, 38, 3
local KIND_OK = { whisper = true, name = true, words = true, raid = true }
local DEFAULT = { whisper = { popup = true, sound = false }, name = { popup = true, sound = false },
    words = { popup = false, sound = false }, raid = { popup = true, sound = false } }
local OPTS = { secs = 8, quietCombat = true, quietInstance = true, tone = "auto" }
-- game sounds by SOUNDKIT name, with numeric fallbacks (Forever API check: the ids)
local TONES = { tell = { "TELL_MESSAGE", 3081 }, ping = { "MAP_PING", 3175 }, raid = { "RAID_WARNING", 8959 } }
A.TONE_NAMES = { "tell", "ping", "raid" }
local KIND_TONE = { whisper = "tell", name = "ping", words = "ping", raid = "raid" }
local STRIPE = { whisper = { 0.9, 0.5, 1 }, name = { 0.94, 0.72, 0.22 }, words = { 0.8, 0.62, 0.25 }, raid = { 0.92, 0.3, 0.25 } }

local S = { active = {}, held = {}, cards = {}, lastSound = nil, count = 0, lastKind = nil }
function A.Reset() S = { active = {}, held = {}, cards = {}, lastSound = nil, count = 0, lastKind = nil } end

---------------------------------------------------------------- settings (per account, code defaults, wrong types ignored)
local EMPTY = {}
local function adb() -- read: never creates the saved table
    local a = Cc().Db().alerts
    return type(a) == "table" and a or EMPTY
end
local function wdb() -- write
    local d = Cc().Db()
    if type(d.alerts) ~= "table" then d.alerts = {} end
    return d.alerts
end
function A.Switch(kind, which)
    local def = DEFAULT[kind]
    if not def or def[which] == nil then return nil end
    local t = adb()[kind]
    local v = nil
    if type(t) == "table" then v = t[which] end
    if type(v) ~= "boolean" then return def[which] end
    return v
end
function A.SetSwitch(kind, which, on)
    local def = DEFAULT[kind]
    if not def or def[which] == nil or type(on) ~= "boolean" then return false end
    local a = wdb()
    if type(a[kind]) ~= "table" then a[kind] = {} end
    a[kind][which] = on
    return true
end
function A.Opt(k)
    local d = OPTS[k]
    if d == nil then return nil end
    local v = adb()[k]
    if type(v) ~= type(d) then return d end
    if k == "secs" then return math.max(0, math.min(20, v)) end
    if k == "tone" and v ~= "auto" and not TONES[v] then return d end
    return v
end
function A.SetOpt(k, v)
    local d = OPTS[k]
    if d == nil or type(v) ~= type(d) then return false end
    if k == "secs" then v = math.max(0, math.min(20, v)) end
    if k == "tone" and v ~= "auto" and not TONES[v] then return false end
    wdb()[k] = v
    return true
end

---------------------------------------------------------------- what is this line
-- -> "whisper" | "name" | "words" | "raid" | nil. Never for your own lines, old lines, hidden conversations or WHISPER_INFORM.
function A.Classify(c, rec)
    if type(rec) ~= "table" or rec.old or rec.mine then return nil end
    if c and (c.hidden or c.key == "hidden") then return nil end
    local ev = type(rec.event) == "string" and rec.event or nil
    if ev == "RAID_WARNING" then return "raid" end
    if ev == "WHISPER" or ev == "BN_WHISPER" then return "whisper" end
    if rec.secret then return nil end -- nothing can be read from it: no name, no words
    if rec.kind ~= "speech" or not rec.mention then return nil end
    local C = Cc()
    if C.IsMention(rec.body, C.MyFirst(), {}) then return "name" end
    return "words"
end

---------------------------------------------------------------- quiet modes
local function inDungeon()
    local ok, inst, kind = pcall(_G.IsInInstance or function() end)
    return ok and inst and (kind == "party" or kind == "raid") and true or false
end
-- "hold": it waits (combat, the Governor); "drop": it is not wanted at all (dungeons); nil: go ahead
local function quiet(kind)
    if kind ~= "raid" and A.Opt("quietInstance") and inDungeon() then return "drop" end -- first: it beats a wait
    local G = ns.Governor
    if G and G.Quiet then
        local ok, q = pcall(G.Quiet)
        if ok and q then return "hold" end
    end
    if A.Opt("quietCombat") and pc(_G.InCombatLockdown) then return "hold" end
end

---------------------------------------------------------------- sound
local function play(kind)
    local t = now()
    if S.lastSound and t - S.lastSound < A.SOUND_GAP then return false end
    local name = A.Opt("tone")
    if name == "auto" then name = KIND_TONE[kind] end
    local tone = TONES[name] or TONES.ping
    local kit = type(_G.SOUNDKIT) == "table" and _G.SOUNDKIT[tone[1]] or nil
    local ok = pcall(_G.PlaySound, tonumber(kit) or tone[2], "Master")
    if ok then S.lastSound = t end
    return ok
end

---------------------------------------------------------------- toast cards (children of the chat window)
local function window()
    local V = ns.ChatView
    local w = V and V.Window and V.Window()
    if w and w:IsShown() then return w end
end
local function layout()
    local win = window()
    for i, card in ipairs(S.cards) do card:Hide() end
    if not win then return end
    local n = #S.active
    for slot = 1, n do
        local e = S.active[n - slot + 1] -- newest lowest
        local card = S.cards[slot]
        if not card then
            local Th = ns.Theme
            card = _G.CreateFrame("Button", nil, win, "BackdropTemplate")
            card:SetHeight(A.CARD_H)
            Th.Backdrop(card, Th.C.panel, Th.C.border)
            card:SetFrameLevel((win:GetFrameLevel() or 1) + 30)
            card:RegisterForClicks("LeftButtonUp", "RightButtonUp")
            card.stripe = Th.Fill(card, { 1, 1, 1, 1 }, "ARTWORK")
            card.stripe:SetPoint("TOPLEFT", 1, -1); card.stripe:SetPoint("BOTTOMLEFT", 1, 1); card.stripe:SetWidth(3)
            card.title = card:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
            card.title:SetPoint("TOPLEFT", 10, -5); card.title:SetPoint("TOPRIGHT", -6, -5); card.title:SetJustifyH("LEFT")
            card.body = card:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            card.body:SetPoint("BOTTOMLEFT", 10, 5); card.body:SetPoint("BOTTOMRIGHT", -6, 5); card.body:SetJustifyH("LEFT")
            if card.body.SetWordWrap then card.body:SetWordWrap(false) end
            card:SetScript("OnClick", function(self, btn)
                local en = self.entry
                if not en then return end
                if btn == "RightButton" then A.Dismiss(en) else A.Open(en) end
            end)
            S.cards[slot] = card
        end
        card.entry = e
        card:ClearAllPoints()
        card:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 0, 4 + (slot - 1) * (A.CARD_H + A.GAP))
        card:SetPoint("BOTTOMRIGHT", win, "TOPRIGHT", 0, 4 + (slot - 1) * (A.CARD_H + A.GAP))
        card:SetHeight(A.CARD_H)
        card.stripe:SetColorTexture(unpack(STRIPE[e.kind]))
        card.title:SetText(e.title); card.body:SetText(e.body)
        card:SetAlpha(1)
        card:Show()
    end
end
function A.Cards() return S.cards end
function A.HeldCount() return #S.held end
function A.Count() return S.count end
function A.LastKind() return S.lastKind end

local function remove(list, e) for i, x in ipairs(list) do if x == e then table.remove(list, i); return true end end end
function A.Dismiss(e) if remove(S.active, e) then layout() end end
function A.Open(e)
    remove(S.active, e)
    local C, V = Cc(), ns.ChatView
    if V and V.SetMinimized then pc(V.SetMinimized, false) end
    pc(C.Show, e.conv)
    layout()
end

local function show(e)
    S.active[#S.active + 1] = e
    while #S.active > A.MAX do table.remove(S.active, 1) end -- the oldest drops
    e.at = now()
    layout()
end

-- one line of plain text: codes and links reduced to their labels, runs of white space folded, cut at 80 characters
local function oneLine(s)
    s = Cc().Readable(s):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
    if #s > 80 then
        s = s:sub(1, 77)
        s = s:gsub("[\192-\255][\128-\191]*$", "") -- never end inside a multi-byte character
        s = s .. "..."
    end
    return s
end
local function firstName(n) return (tostring(n):match("^[^%s-]+") or tostring(n)) end
local function title(kind, rec, conv)
    local who = (rec.author ~= "" and rec.author) or "?"
    local where = conv and conv.label or "chat"
    if kind == "whisper" then return string.format(L["Whisper - %s"], who)
    elseif kind == "name" then return string.format(L["%s mentioned you in %s"], firstName(who), where)
    elseif kind == "words" then return string.format(L["Alert word - %s in %s"], firstName(who), where)
    else return string.format(L["Raid warning - %s"], firstName(who)) end
end

local function wanted(kind, conv)
    local V = ns.ChatView
    if not window() then return false end
    if kind == "raid" then return true end -- raid warnings pop up even when their conversation is on screen
    return not (V and V.OnScreen and V.OnScreen(conv))
end

---------------------------------------------------------------- the entry point (Chat.lua calls it for every stored line)
function A.OnRecord(c, rec)
    local kind = A.Classify(c, rec)
    if not kind then return end
    S.count, S.lastKind = S.count + 1, kind
    local q = quiet(kind)
    if q == "drop" then return end
    if A.Switch(kind, "sound") and not q then play(kind) end
    if rec.secret then return end -- protected text: the sound only, never a card
    if not A.Switch(kind, "popup") then return end
    local e = { kind = kind, conv = rec.conv or (c and c.key), title = title(kind, rec, c), body = oneLine(rec.body ~= "" and rec.body or rec.text), at = now() }
    if q == "hold" then
        S.held[#S.held + 1] = e
        while #S.held > A.MAX do table.remove(S.held, 1) end -- newest wins
        return
    end
    if wanted(kind, e.conv) then show(e) end
end

function A.Tick(dt)
    if #S.held == 0 and #S.active == 0 then return end
    local t = now()
    if #S.held > 0 then
        local keep = {}
        for _, e in ipairs(S.held) do
            local q = quiet(e.kind)
            if q == "hold" then keep[#keep + 1] = e
            elseif q == nil and t - e.at <= A.HOLD_TTL and wanted(e.kind, e.conv) then show(e) end -- dropped, or stale: the unread badge is enough
        end
        S.held = keep
    end
    local secs = A.Opt("secs")
    if secs > 0 and #S.active > 0 then
        local changed = false
        for i = #S.active, 1, -1 do
            local e = S.active[i]
            local left = e.at + secs - t
            if left <= 0 then table.remove(S.active, i); changed = true end
        end
        if changed then layout() end
        for _, card in ipairs(S.cards) do
            local e = card.entry
            if e and card:IsShown() then
                local left = e.at + secs - t
                card:SetAlpha(left < A.FADE and math.max(0, left / A.FADE) or 1) -- fades in the last 0.5 s
            end
        end
    end
    if #S.active > 0 and not window() then S.active = {}; layout() end
end

---------------------------------------------------------------- /tsim chat alerts ...
function A.Status()
    local out = {}
    for _, k in ipairs(A.KINDS) do
        out[#out + 1] = string.format("%s: pop-up %s, sound %s", k, A.Switch(k, "popup") and "on" or "off", A.Switch(k, "sound") and "on" or "off")
    end
    return out
end
function A.Command(arg)
    arg = tostring(arg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
    local kind, which, val = arg:match("^(%a+)%s+(%a+)%s*(%a*)$")
    local secsArg = arg:match("^secs%s+(%d+)$")
    if secsArg then
        A.SetOpt("secs", tonumber(secsArg)); say(string.format("toasts stay %.0f s", A.Opt("secs")))
    elseif arg == "test" then
        local C = Cc()
        C.Test("whisper"); C.Test("warning")
    elseif arg == "" or arg == "status" then
        for _, l in ipairs(A.Status()) do say(l) end
        say(string.format("stays %.0f s (0 = until clicked); quiet in combat %s, in dungeons %s", A.Opt("secs"), A.Opt("quietCombat") and "on" or "off", A.Opt("quietInstance") and "on" or "off"))
    elseif kind and KIND_OK[kind] and (which == "popup" or which == "sound") then
        local on
        if val == "on" then on = true
        elseif val == "off" then on = false
        else on = not A.Switch(kind, which) end
        A.SetSwitch(kind, which, on)
        say(string.format("%s %s: %s", kind, which, on and "on" or "off"))
    else say("/tsim chat alerts [status | test | <whisper|name|words|raid> <popup|sound> [on|off] | secs <0-20>]") end
end

---------------------------------------------------------------- John tool (F300): switches only, local settings, nothing is read back from chat
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("chat.alerts", { kind = "action", desc = "Turn one chat alert switch on or off: pop-up or sound for whispers, the player's name, alert words or raid warnings",
        args = { kind = { type = "enum", values = A.KINDS, req = true }, switch = { type = "enum", values = { "popup", "sound" }, req = true },
            on = { type = "boolean", req = true } },
        run = function(a)
            if not A.SetSwitch(a.kind, a.switch, a.on) then error("bad switch", 0) end
            return true
        end })
end

return A
