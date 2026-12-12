-- TorporSim F324 ChatSkin.lua: restyle the game's own chat frames in place. No second chat window, no replaced Blizzard function.
--   font size       FontString:SetFont on ChatFrame1..N (the game's font path and flags kept), re-applied through hooksecurefunc(FCF_SetChatWindowFontSize)
--   short channels  a message event filter shortens the channel base name argument ("Trade" -> "T"); text and author are never touched
--   class colours   the game's own ToggleChatColorNamesByClassGroup per chat type (turned back to what it was when the skin goes off)
--   URL copy        a message event filter turns a web address into our |Htorporurl:...|h link; a hooksecurefunc on SetItemRef opens the copy box
--   copy box        one small popup with the frame's plain text (or the address) selected for Ctrl-C
--   emotes (F339)   a message event filter turns :name: codes into our own art (Media\emote_<name>.tga, drawn by tools/make-emote-art.py) or, with the art off, a plain [name]; display only, nothing is sent
-- Secret values (chat event args in messaging lockdown): styled around, never parsed. The skin is off by default (Settings > Chat skin).
-- Behaviour from our own spec (inventory F324); no other addon's code or strings used.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local CS = {}
ns.ChatSkin = CS

local EVENTS = { "CHAT_MSG_CHANNEL", "CHAT_MSG_SAY", "CHAT_MSG_YELL", "CHAT_MSG_GUILD", "CHAT_MSG_OFFICER", "CHAT_MSG_PARTY", "CHAT_MSG_PARTY_LEADER",
    "CHAT_MSG_RAID", "CHAT_MSG_RAID_LEADER", "CHAT_MSG_RAID_WARNING", "CHAT_MSG_INSTANCE_CHAT", "CHAT_MSG_INSTANCE_CHAT_LEADER",
    "CHAT_MSG_WHISPER", "CHAT_MSG_WHISPER_INFORM" }
local COLOR_GROUPS = { "SAY", "YELL", "GUILD", "OFFICER", "PARTY", "PARTY_LEADER", "RAID", "RAID_LEADER", "RAID_WARNING", "INSTANCE_CHAT",
    "INSTANCE_CHAT_LEADER", "WHISPER", "CHANNEL" }
-- the game's default channel base names (English client); anything else, custom channels and other languages, stays as it is
local SHORT = { general = "G", trade = "T", localdefense = "LD", worlddefense = "WD", lookingforgroup = "LFG", guildrecruitment = "GR", newcomerchat = "N" }
CS.SHORT = SHORT
CS.URL_MAX, CS.LINES_MAX, CS.CHARS_MAX = 200, 300, 20000
CS.stats = { links = 0, shortened = 0 }

local NS = ns.NoSecret or function(v) return v end
local function secret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) == true end
local function setting(k) local S = ns.Settings; return S and S.Get and S.Get(k) end
local function lockdown()
    local C = _G.C_ChatInfo
    if C and type(C.InChatMessagingLockdown) == "function" then local ok, v = pcall(C.InChatMessagingLockdown); return ok and v == true end
    return false
end
local function nWindows() local n = tonumber(_G.NUM_CHAT_WINDOWS); return n and n >= 1 and n <= 20 and math.floor(n) or 10 end
local function eachFrame(fn)
    for i = 1, nWindows() do local cf = _G["ChatFrame" .. i]; if type(cf) == "table" then fn(i, cf) end end
end
local function active() return setting("chatSkin") == true end

---------------------------------------------------------------- URL links
local function linkify(text)
    return (text:gsub("[^%s|]+", function(word)
        local s = word:find("https?://") or (word:find("^www%.") and 1)
        if not s then return nil end
        local pre, rest = word:sub(1, s - 1), word:sub(s)
        local url = rest:gsub("[%.,;:!%?%)%]>\"']+$", "")
        local trail = rest:sub(#url + 1)
        if #url > CS.URL_MAX or not (url:find("^https?://[%w]") or url:find("^www%.[%w%-]+%.%a%a")) then return nil end
        CS.stats.links = CS.stats.links + 1
        return pre .. "|cff71d5ff|Htorporurl:" .. url .. "|h[" .. url .. "]|h|r" .. trail
    end))
end
-- text outside the existing |H..|h..|h links only
function CS.Linkify(msg)
    local out, pos = {}, 1
    while true do
        local s, e = msg:find("|H.-|h.-|h", pos)
        if not s then break end
        out[#out + 1] = linkify(msg:sub(pos, s - 1)); out[#out + 1] = msg:sub(s, e); pos = e + 1
    end
    out[#out + 1] = linkify(msg:sub(pos))
    return table.concat(out)
end

---------------------------------------------------------------- the message event filter (styles; never parses a secret)
-- args after (self, event): 1 text, 2 author, 3 language, 4 channelString, 5 target, 6 flags, 7 zoneChannelID, 8 channelIndex, 9 channelBaseName
function CS.Filter(_, event, msg, ...)
    if not active() or lockdown() then return false, msg, ... end
    local n = select("#", ...)
    local a = { ... }
    if type(msg) == "string" and not secret(msg) and setting("chatSkinUrl") ~= false and msg:find("[hw][tw][tw][%.p]") then
        local ok, r = pcall(CS.Linkify, msg)
        if ok and type(r) == "string" then msg = r end
    end
    if event == "CHAT_MSG_CHANNEL" and setting("chatSkinShort") ~= false then
        local base = a[8]
        if type(base) == "string" and not secret(base) then
            local s = SHORT[base:lower()]
            if s then a[8] = s; CS.stats.shortened = CS.stats.shortened + 1 end
        end
    end
    return false, msg, unpack(a, 1, n)
end

---------------------------------------------------------------- emotes (F339): :name: codes -> our own art, local display only
CS.EMOTES = { "smile", "grin", "sad", "wink", "tear", "laugh", "heart", "star", "cool", "angry", "sleepy", "fire", "ok", "skull" }
CS.EMOTE_MAX, CS.EMOTE_SIZE = 8, 16 -- at most this many per line, so a spam line stays one line
local KNOWN = {}
for _, n in ipairs(CS.EMOTES) do KNOWN[n] = true end
function CS.EmoteArt(name) return "Interface\\AddOns\\TorporSim\\Media\\emote_" .. name .. ".tga" end
local function emotesOn() return setting("chatEmotes") == true end
-- a letter or digit right before the code means it is not one ("10:smile:"); the end of a colour or texture escape does not count
local function afterWord(text, pos)
    if pos <= 1 then return false end
    if not text:sub(pos - 1, pos - 1):find("%w") then return false end
    local head = text:sub(1, pos - 1)
    if head:find("|c%x%x%x%x%x%x%x%x$") or head:find("|[rtT]$") then
        -- an escaped pipe (||r) is plain text, not an escape
        local bars = head:match("(|+)[rtT]$") or head:match("(|+)c%x%x%x%x%x%x%x%x$") or ""
        return #bars % 2 == 0
    end
    return true
end
local function emoteSeg(text, left)
    local out, pos, rejEnd = {}, 1, nil
    while left.n > 0 do
        local s, e, name = text:find(":(%a+):", pos)
        if not s then break end
        local n = name:lower()
        if KNOWN[n] and (s == rejEnd or not afterWord(text, s)) then
            left.n = left.n - 1
            out[#out + 1] = text:sub(pos, s - 1)
            if setting("chatEmotesArt") ~= false then out[#out + 1] = "|T" .. CS.EmoteArt(n) .. ":" .. CS.EMOTE_SIZE .. "|t"
            else out[#out + 1] = "|cffffd100[" .. n .. "]|r" end
            pos = e + 1
        else
            out[#out + 1] = text:sub(pos, s) -- keep the opening colon; the closing one may open the next code
            pos, rejEnd = s + 1, e -- the closing colon of a rejected code may open the next one
        end
    end
    out[#out + 1] = text:sub(pos)
    return table.concat(out)
end
-- text outside the existing |H..|h..|h links only
function CS.Emotes(msg)
    local left, out, pos = { n = CS.EMOTE_MAX }, {}, 1
    while true do
        local s, e = msg:find("|H.-|h.-|h", pos)
        if not s then break end
        out[#out + 1] = emoteSeg(msg:sub(pos, s - 1), left); out[#out + 1] = msg:sub(s, e); pos = e + 1
    end
    out[#out + 1] = emoteSeg(msg:sub(pos), left)
    return table.concat(out)
end
function CS.EmoteFilter(_, _, msg, ...)
    if not emotesOn() or lockdown() then return false, msg, ... end
    if type(msg) == "string" and not secret(msg) and msg:find(":%a+:") then
        local ok, r = pcall(CS.Emotes, msg)
        if ok and type(r) == "string" then msg = r end
    end
    return false, msg, ...
end

---------------------------------------------------------------- the copy box
local function plain(t)
    t = t:gsub("||", "\1"):gsub("|T[^|]-emote_(%a+)%.tga[^|]-|t", ":%1:"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
    return (t:gsub("\1", "|")) -- a literal || (an escaped pipe) was parked as \1 so |r / |c inside it are not matched
end
-- the plain text of chat window i (the last n lines): secret lines show as one placeholder, never parsed
function CS.CopyText(i, last)
    local cf = _G["ChatFrame" .. tostring(i)]
    if type(cf) ~= "table" or type(cf.GetNumMessages) ~= "function" then return nil end
    local ok, num = pcall(cf.GetNumMessages, cf)
    num = ok and tonumber(NS(num)) or 0
    local first = math.max(1, num - math.min(tonumber(last) or CS.LINES_MAX, CS.LINES_MAX) + 1)
    local out, size = {}, 0
    for k = first, num do
        local okm, text = pcall(cf.GetMessageInfo, cf, k)
        local line
        if not okm then line = nil
        elseif secret(text) then line = "[protected message]"
        elseif type(text) == "string" then line = plain(text) end
        if line then out[#out + 1] = line; size = size + #line + 1 end
        if size > CS.CHARS_MAX then while size > CS.CHARS_MAX and #out > 1 do size = size - #table.remove(out, 1) - 1 end end
    end
    return table.concat(out, "\n")
end

function CS.ShowBox(text, title)
    local CF, TH = _G.CreateFrame, ns.Theme
    if type(CF) ~= "function" or not _G.UIParent then return nil end
    text = type(text) == "string" and text or ""
    if not CS.box then
        local ok, f = pcall(function()
            local f = CF("Frame", "TorporSimChatCopy", _G.UIParent, "BackdropTemplate")
            f:SetSize(520, 220); f:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 80); f:SetFrameStrata("DIALOG")
            if TH and TH.Backdrop then TH.Backdrop(f) end
            f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
            f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
            f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOPLEFT", 10, -8)
            local x = CF("Button", nil, f, "UIPanelCloseButton"); x:SetPoint("TOPRIGHT", 2, 2)
            local sf = CF("ScrollFrame", "TorporSimChatCopyScroll", f, "UIPanelScrollFrameTemplate")
            sf:SetPoint("TOPLEFT", 10, -28); sf:SetPoint("BOTTOMRIGHT", -30, 10)
            local eb = CF("EditBox", nil, sf)
            eb:SetMultiLine(true); eb:SetAutoFocus(false); eb:SetFontObject(_G.ChatFontNormal or _G.GameFontHighlight); eb:SetWidth(470)
            eb:SetScript("OnEscapePressed", function() f:Hide() end)
            sf:SetScrollChild(eb)
            f.edit = eb
            return f
        end)
        if not ok or not f then return nil end
        CS.box = f
        if TH and TH.EscClose then pcall(TH.EscClose, f) end -- Esc closes it (not UISpecialFrames: taint)
    end
    local f = CS.box
    CS.boxText = text
    pcall(f.title.SetText, f.title, title or "Copy (Ctrl-C)")
    pcall(f.edit.SetText, f.edit, text)
    pcall(f.Show, f)
    pcall(f.edit.SetFocus, f.edit); pcall(f.edit.HighlightText, f.edit)
    return f
end

-- the link click: hooksecurefunc on SetItemRef (the game's own handler runs first and ignores our link type)
function CS.OnItemRef(link)
    if not active() or type(link) ~= "string" or secret(link) then return end
    local url = link:match("^torporurl:(.+)$")
    if url and #url <= CS.URL_MAX then CS.ShowBox(url, "Web address (Ctrl-C)") end
end

function CS.CopyCommand(arg)
    local i = tonumber(arg) or 1
    local t = CS.CopyText(i)
    if not t then return print("TorporSim: no chat window " .. string.format("%.0f", i)) end
    CS.ShowBox(t, "Chat window " .. string.format("%.0f", i) .. " (Ctrl-C)")
end

---------------------------------------------------------------- font, class colours, filters: Apply makes the state match the settings
local origFont = {}
local filtersOn, hooked = false, false

local function applyFont()
    local size = tonumber(setting("chatSkinSize")) or 0
    eachFrame(function(_, cf)
        if type(cf.GetFont) ~= "function" or type(cf.SetFont) ~= "function" then return end
        local o = origFont[cf]
        if active() and size > 0 then
            if not o then local ok, p, s, fl = pcall(cf.GetFont, cf); if ok and type(p) == "string" then o = { p, s, fl }; origFont[cf] = o end end
            if o then pcall(cf.SetFont, cf, o[1], size, o[3]) end
        elseif o then
            pcall(cf.SetFont, cf, o[1], o[2], o[3]); origFont[cf] = nil
        end
    end)
end

-- the groups this skin turned on are kept in SavedVariables (TorporSimDB.chatSkinColors, only known group names, at most #COLOR_GROUPS):
-- the game saves its own chat colour settings, so "off" must still revert them after a /reload
local function ours()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.chatSkinColors) ~= "table" then d.chatSkinColors = {} end
    local known = {}
    for _, g in ipairs(COLOR_GROUPS) do known[g] = true end
    local list = {}
    for _, g in ipairs(d.chatSkinColors) do if known[g] and not list[g] then list[#list + 1] = g; list[g] = true end end
    return d, list
end
local function applyColors()
    local want = active() and setting("chatSkinClass") ~= false
    local info, toggle = _G.ChatTypeInfo, _G.ToggleChatColorNamesByClassGroup
    if type(info) ~= "table" or type(toggle) ~= "function" then return end
    local d, list = ours()
    if want then
        for _, g in ipairs(COLOR_GROUPS) do
            local t = info[g]
            if type(t) == "table" and t.colorNameByClass ~= true and not list[g] then list[#list + 1] = g; list[g] = true; pcall(toggle, true, g) end
        end
    else
        for _, g in ipairs(list) do pcall(toggle, false, g) end
        list = {}
    end
    local save = {}
    for i, g in ipairs(list) do save[i] = g end
    d.chatSkinColors = save
end

local function applyFilters()
    local add, rem = _G.ChatFrame_AddMessageEventFilter, _G.ChatFrame_RemoveMessageEventFilter
    if active() and not filtersOn then
        if type(add) ~= "function" then return end
        filtersOn = true
        for _, e in ipairs(EVENTS) do pcall(add, e, CS.Filter) end
    elseif not active() and filtersOn then
        filtersOn = false
        if type(rem) == "function" then for _, e in ipairs(EVENTS) do pcall(rem, e, CS.Filter) end end
    end
end

local emFiltersOn = false
local function applyEmotes()
    local add, rem = _G.ChatFrame_AddMessageEventFilter, _G.ChatFrame_RemoveMessageEventFilter
    if emotesOn() and not emFiltersOn then
        if type(add) ~= "function" then return end
        emFiltersOn = true
        for _, e in ipairs(EVENTS) do pcall(add, e, CS.EmoteFilter) end
    elseif not emotesOn() and emFiltersOn then
        emFiltersOn = false
        if type(rem) == "function" then for _, e in ipairs(EVENTS) do pcall(rem, e, CS.EmoteFilter) end end
    end
end

local function installHooks()
    if hooked or type(_G.hooksecurefunc) ~= "function" then return end
    local G = ns.Guard or function(_, fn) return fn end
    if type(_G.SetItemRef) == "function" then
        hooked = true
        pcall(_G.hooksecurefunc, "SetItemRef", G("ChatSkin.ItemRef", function(link) CS.OnItemRef(link) end))
    end
    if type(_G.FCF_SetChatWindowFontSize) == "function" then
        hooked = true
        pcall(_G.hooksecurefunc, "FCF_SetChatWindowFontSize", G("ChatSkin.Font", function(...)
            if not active() then return end
            local cf, size
            for k = 1, select("#", ...) do
                local v = select(k, ...)
                if type(v) == "table" and type(v.SetFont) == "function" then cf = v elseif type(v) == "number" then size = v end
            end
            if cf and origFont[cf] and size then origFont[cf][2] = size end -- the game's new size is what "off" goes back to
            applyFont()
        end))
    end
end

function CS.Apply()
    if active() then installHooks() end
    applyFilters(); applyEmotes(); applyFont(); applyColors()
end
CS.Install = CS.Apply

function CS.State()
    return { on = active(), short = setting("chatSkinShort") ~= false, class = setting("chatSkinClass") ~= false,
        url = setting("chatSkinUrl") ~= false, size = tonumber(setting("chatSkinSize")) or 0, links = CS.stats.links }
end

if _G.CreateFrame and not CS.frame then
    local ok, fr = pcall(_G.CreateFrame, "Frame")
    if ok and fr then
        CS.frame = fr
        pcall(fr.RegisterEvent, fr, "PLAYER_LOGIN")
        pcall(fr.SetScript, fr, "OnEvent", (ns.Guard or function(_, fn) return fn end)("ChatSkin.OnEvent", function() CS.Apply() end))
    end
end

---------------------------------------------------------------- John tools (F300): state, the setting, the copy box. Nothing protected.
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("chatskin.state", { kind = "read", desc = "Chat skin state: on, short channel names, class colours, URL links, font size, links made",
        returns = "{ on, short, class, url, size, links }", run = function() return CS.State() end })
    Tools.Register("chatskin.set", { kind = "action", desc = "Turn the chat skin (Blizzard chat frames restyled in place) on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) local S = ns.Settings; if not (S and S.Set) then return false end S.Set("chatSkin", a.on); return true end })
    Tools.Register("chatemotes.list", { kind = "read", desc = "Chat emotes: on, art or text, and the :name: codes that turn into our own emote art",
        returns = "{ on, art, codes }", run = function() return { on = emotesOn(), art = setting("chatEmotesArt") ~= false, codes = table.concat(CS.EMOTES, " ") } end })
    Tools.Register("chatemotes.set", { kind = "action", desc = "Turn chat emotes (:name: codes shown as our own art) on or off",
        args = { on = { type = "boolean", req = true } },
        run = function(a) local S = ns.Settings; if not (S and S.Set) then return false end S.Set("chatEmotes", a.on); return true end })
    Tools.Register("chatskin.copy_box", { kind = "action", desc = "Open the copy box with a chat window's text selected (the player presses Ctrl-C)",
        args = { frame = { type = "number", min = 1, max = 20 } },
        run = function(a) local i = a.frame or 1; local t = CS.CopyText(i); if not t then return false end return CS.ShowBox(t, "Chat window " .. string.format("%.0f", i) .. " (Ctrl-C)") ~= nil end })
end

return CS
