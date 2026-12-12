-- TorporSim: the mail address book + To autocomplete (F365). Spec: wow-forever-cleanroom/specs/mail-send.md section 2.
-- One merged list: my characters (Chars, same realm + faction: level, gold, free bag slots, profession icons), other-account alts and
-- contacts with notes (added by hand), the last 20 recipients per realm-faction, the guild roster and character friends (both read
-- live, never stored). Names are the full "First Surname" form (ns.FullName); a name with only its first name says "log in once".
-- The last recipient per character pre-fills a blank To when the Send tab shows (selected, so typing replaces it). Never to self.
-- Storage: TorporSimDB.mail.book[realm-faction] = { recent = { { name, t } }, contacts = { [name] = note }, other = { name }, last = { [charKey] = name } }.
-- Owner-only: John's tools name only my characters and the guild; friends, recent and contacts are counted, gold/notes never leave.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local B = {}
ns.MailBook = B
B.RECENT, B.DROP = 20, 8
B.ORDER = { "mine", "other", "recent", "guild", "friend", "contact" }
B.LABEL = { mine = L["My characters"], other = L["Other account"], recent = L["Recent"], guild = L["Guild"], friend = L["Friends"], contact = L["Contacts"] }

local NS = ns.NoSecret or function(v) return v end
local function pc(f, ...) if type(f) ~= "function" then return nil end local ok, a, b = pcall(f, ...); if ok then return NS(a), NS(b) end end
local function now() return tonumber((pc(_G.time))) or 0 end
local function full(n, sur) return ns.FullName and ns.FullName(n, sur) or (type(n) == "string" and n ~= "" and n or nil) end
local function key(n) return ns.NameKey and ns.NameKey(n) or (type(n) == "string" and n:lower() or nil) end
local function isMe(n) return ns.IsMe and ns.IsMe(n) or false end
local function realm() return ns.RealmName and ns.RealmName() or pc(_G.GetRealmName) or "?" end
local function faction() return pc(_G.UnitFactionGroup, "player") or "?" end
local function mail()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.mail) ~= "table" then d.mail = {} end
    return d.mail
end

function B.RF() return realm() .. "-" .. faction() end
function B.Store()
    local m = mail()
    if type(m.book) ~= "table" then m.book = {} end
    local rf = B.RF()
    local s = type(m.book[rf]) == "table" and m.book[rf] or {}
    m.book[rf] = s
    for _, k in ipairs({ "recent", "contacts", "other", "last" }) do if type(s[k]) ~= "table" then s[k] = {} end end
    return s
end
local function me() return ns.CharKey and ns.CharKey() or "?" end

-- a letter went out (MAIL_SEND_SUCCESS): newest first in recent, capped; the last recipient of this character
function B.Sent(to)
    to = full(to)
    if not to or isMe(to) then return end
    local s, k = B.Store(), key(to)
    for i = #s.recent, 1, -1 do if key(s.recent[i].name) == k then table.remove(s.recent, i) end end
    table.insert(s.recent, 1, { name = to, t = now() })
    for i = #s.recent, B.RECENT + 1, -1 do s.recent[i] = nil end
    s.last[me()] = to
end
function B.Last() return B.Store().last[me()] end
function B.SetDefault(name) name = full(name); if name and not isMe(name) then B.Store().last[me()] = name end end
function B.AddContact(name, note)
    name = full(name)
    if not name or isMe(name) then return nil end
    local c = B.Store().contacts
    for n in pairs(c) do if key(n) == key(name) then c[n] = nil end end
    c[name] = tostring(note or ""); return true
end
function B.SetNote(name, note) local c = B.Store().contacts; name = full(name); if name then c[name] = tostring(note or "") end end
function B.AddOther(name)
    name = full(name)
    if not name or isMe(name) then return nil end
    local o = B.Store().other
    for _, n in ipairs(o) do if key(n) == key(name) then return true end end
    o[#o + 1] = name; return true
end
function B.Remove(src, name)
    local s, k = B.Store(), key(name)
    if src == "contact" then for n in pairs(s.contacts) do if key(n) == k then s.contacts[n] = nil end end
    elseif src == "recent" or src == "other" then
        local t = src == "recent" and s.recent or s.other
        for i = #t, 1, -1 do if key(type(t[i]) == "table" and t[i].name or t[i]) == k then table.remove(t, i) end end
    end
end

---------------------------------------------------------------- the merged list
local function mine(add)
    local r, f = realm(), faction()
    for k, e in pairs(type(_G.TorporSimDB.chars) == "table" and _G.TorporSimDB.chars or {}) do
        if type(e) == "table" and e.realm == r and e.faction == f then
            local name = full(e.name, e.surname) or k
            add({ name = name, src = "mine", level = e.level, money = e.money, free = e.free, class = e.class, profs = e.profs,
                short = not tostring(name):find(" ", 1, true) or nil })
        end
    end
end
local function guild(add)
    local GC = ns.GuildChat
    if not (GC and GC.Roster) then return end
    for _, m in ipairs(pc(GC.Roster, true) or {}) do add({ name = full(m.full or m.name), src = "guild", rank = m.rankName, online = m.online, class = m.class, level = m.level }) end
end
local function friends(add)
    local F = _G.C_FriendList
    if not (F and F.GetFriendInfoByIndex) then return end
    for i = 1, tonumber((pc(F.GetNumFriends))) or 0 do
        local c = pc(F.GetFriendInfoByIndex, i)
        if type(c) == "table" then add({ name = full(c.name), src = "friend", online = c.connected and true or false, level = tonumber(c.level) }) end
    end
end

-- -> entries in source order (mine, other, recent, guild, friend, contact), each name once (its first source), self never;
-- a contact's note rides on whichever entry holds that name
function B.Entries()
    local out, at, s = {}, {}, B.Store()
    local function add(e)
        local k = key(e.name)
        if not k or isMe(e.name) then return end
        if at[k] then return end
        at[k] = e; out[#out + 1] = e
    end
    mine(add)
    table.sort(out, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then return (a.level or 0) > (b.level or 0) end
        return a.name < b.name
    end)
    for _, n in ipairs(s.other) do add({ name = n, src = "other" }) end
    for _, r in ipairs(s.recent) do add({ name = r.name, src = "recent", t = r.t }) end
    guild(add)
    friends(add)
    local cs = {}
    for n in pairs(s.contacts) do cs[#cs + 1] = n end
    table.sort(cs)
    for _, n in ipairs(cs) do
        local e = at[key(n)]
        if e then e.note = s.contacts[n] else add({ name = n, src = "contact", note = s.contacts[n] }) end
    end
    return out
end

-- prefix match on the first name, the surname or "First Surname", any case; nothing before one character
function B.Match(e, text)
    text = tostring(text or ""):lower()
    if text == "" then return false end
    local n = tostring(e.name):lower()
    if n:sub(1, #text) == text then return true end
    local sur = n:match("^%S+%s+(.+)$")
    return sur ~= nil and sur:sub(1, #text) == text
end
function B.Complete(text, max)
    local out = {}
    for _, e in ipairs(B.Entries()) do
        if B.Match(e, text) then out[#out + 1] = e; if max and #out >= max then break end end
    end
    return out
end

-- the muted line beside a name: what each source shows
local function coin(c) local T = ns.Theme; return T and T.Coin and T.Coin(c) or (tostring(c) .. "c") end
function B.Info(e)
    if e.short then return L["log in once on this character to get its full name"] end
    local p = {}
    if e.src == "mine" then
        if e.level then p[#p + 1] = string.format(L["level %.0f"], e.level) end
        if e.money then p[#p + 1] = coin(e.money) end
        if e.free then p[#p + 1] = string.format(L["%.0f free"], e.free) end
    elseif e.src == "other" then p[#p + 1] = L["other account"]
    elseif e.src == "recent" and e.t then p[#p + 1] = string.format(L["%.0f days ago"], math.floor(math.max(0, now() - e.t) / 86400))
    elseif e.src == "guild" then p[#p + 1] = e.rank or L["Guild"]
    elseif e.src == "friend" then p[#p + 1] = L["friend"] end
    if e.online then p[#p + 1] = "|cff40ff40" .. L["online"] .. "|r" end
    if e.note and e.note ~= "" then p[#p + 1] = e.note end
    return table.concat(p, ", ")
end
local PROF = ns.Chars and ns.Chars.PROF_ICON or {}
function B.Icon(e)
    local p = e.profs and e.profs[1] and PROF[e.profs[1][1]]
    if p then return "Interface\\Icons\\" .. p end
    local icons = { mine = "INV_Misc_Head_Human_01", other = "INV_Misc_Head_Human_01", recent = "INV_Letter_15", guild = "INV_Shirt_GuildTabard_01",
        friend = "INV_ValentinesCard02", contact = "INV_Misc_Note_01" }
    return "Interface\\Icons\\" .. (icons[e.src] or "INV_Letter_15")
end

---------------------------------------------------------------- the Send tab: pre-fill, drop-down, Book
local function send() return ns.MailSend end
-- a blank To on a fresh Send tab: the last recipient of this character, selected so typing replaces it (Settings: rememberLast)
function B.Prefill()
    local S = send()
    if not S or mail().rememberLast == false or S.form.to ~= "" then return end
    local last = B.Last()
    if not last or isMe(last) then return end
    S.form.to = last
    if S.Refresh then pc(S.Refresh) end
    if S.toBox then pc(S.toBox.SetFocus, S.toBox); pc(S.toBox.HighlightText, S.toBox) end
end
function B.Take(e)
    local S = send()
    if not (S and e) or isMe(e.name) then return false end
    S.form.to = e.name
    if B.drop then B.drop:Hide() end
    if S.Refresh then pc(S.Refresh) end
    return true
end

local function row(p, w)
    local Th = ns.Theme
    local r = Th.Row(p, 22); r:SetWidth(w)
    if r.RegisterForClicks then r:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
    return r
end
local function paintRow(r, e)
    local Th = ns.Theme
    r.entry = e
    r.icon:SetItem(B.Icon(e))
    r.name:SetText(e.name)
    local c = e.class and Th.ClassColor and Th.ClassColor(e.class) or Th.C.text
    r.name:SetTextColor(c[1], c[2], c[3])
    r.sub:SetText(B.Info(e)); r.val:SetText(B.LABEL[e.src] or "")
    r:Show()
end

function B.Suggest(text)
    if not B.drop then return end
    local list = B.Complete(text, B.DROP)
    for i, r in ipairs(B.dropRows) do if list[i] then paintRow(r, list[i]) else r.entry = nil; r:Hide() end end
    B.drop:SetHeight(#list * 22 + 4)
    B.drop:SetFrameLevel((B.drop:GetParent():GetFrameLevel() or 0) + 20) -- read now: the window's level can change after the build
    B.drop:SetShown(#list > 0)
end

function B.Attach(p)
    local S, Th = send(), ns.Theme
    if not (S and S.toBox) then return end
    local d = _G.CreateFrame("Frame", nil, p, "BackdropTemplate")
    d:SetPoint("TOPLEFT", S.toBox, "BOTTOMLEFT", 0, -2); d:SetWidth(520)
    Th.Backdrop(d, Th.C.bg, Th.C.gold or Th.C.border); d:Hide()
    B.drop, B.dropRows = d, {}
    for i = 1, B.DROP do
        local r = row(d, 516); r:SetPoint("TOPLEFT", 2, -2 - (i - 1) * 22)
        r:SetScript("OnClick", function(self) B.Take(self.entry) end)
        B.dropRows[i] = r
    end
    local old = S.toBox:GetScript("OnTextChanged")
    S.toBox:SetScript("OnTextChanged", function(self, user)
        if old then old(self, user) end
        if user and not S.painting then B.Suggest(self:GetText()) end
    end)
    local function takeTop() local r = B.dropRows[1]; if d:IsShown() and r.entry then B.Take(r.entry) end end
    S.toBox:SetScript("OnTabPressed", function() takeTop(); if S.subjBox then S.subjBox:SetFocus() end end)
    S.toBox:SetScript("OnEnterPressed", function(self) takeTop(); self:ClearFocus() end)
    S.toBox:SetScript("OnEditFocusLost", function() d:Hide() end)
    S.bookBtn = Th.Button(p, L["Book"], 50, function() B.ToggleBook() end, false, 22)
    S.bookBtn:SetPoint("LEFT", S.toBox, "RIGHT", 4, 0)
    S.bookBtn.tip = L["Address book: your characters, recent, guild, friends and contacts"]
end

---------------------------------------------------------------- the Book: one list grouped by source, over the Send tab
-- -> { { head = label } | { entry = e } } for the search text ("" = all)
function B.BookRows(q)
    q = tostring(q or ""):lower()
    local by = {}
    for _, e in ipairs(B.Entries()) do
        if q == "" or B.Match(e, q) or tostring(e.note or ""):lower():find(q, 1, true) then by[e.src] = by[e.src] or {}; table.insert(by[e.src], e) end
    end
    local rows = {}
    for _, src in ipairs(B.ORDER) do
        if by[src] then rows[#rows + 1] = { head = B.LABEL[src] }; for _, e in ipairs(by[src]) do rows[#rows + 1] = { entry = e } end end
    end
    return rows
end
function B.Pick(e) if B.Take(e) and B.panel then B.panel:Hide() end end

B.ROWS = 19
local function paintBook()
    local P = B.panel
    if not P then return end
    local rows = B.BookRows(P.search:GetText())
    B.off = math.max(0, math.min(B.off or 0, #rows - B.ROWS))
    for i, r in ipairs(P.rows) do
        local x = rows[i + B.off]
        if x and x.head then r.entry = nil; r.icon:Hide(); r.name:SetText(x.head); r.name:SetTextColor(0.83, 0.69, 0.22); r.sub:SetText(""); r.val:SetText(""); r:Show()
        elseif x then r.icon:Show(); paintRow(r, x.entry)
        else r.entry = nil; r:Hide() end
    end
    if #rows == 0 and P.rows[1] then -- the empty list says why (a click on it does nothing: no entry)
        local q, r = P.search:GetText() or "", P.rows[1]
        r.entry = nil; r.icon:Hide(); r.sub:SetText(""); r.val:SetText(""); r.name:SetTextColor(0.6, 0.6, 0.6)
        r.name:SetText(q ~= "" and string.format(L["No one matches '%s': Add contact puts the name in the book"], q)
            or L["No names yet: send a letter, or add a contact above"])
        r:Show()
    end
    local e = B.sel
    P.selText:SetText(e and (e.name .. "  " .. B.Info(e)) or L["Right-click a name for its actions"])
    P.remove:SetShown(e ~= nil and (e.src == "recent" or e.src == "contact" or e.src == "other"))
    P.default:SetShown(e ~= nil); P.note:SetShown(e ~= nil)
end
B.Paint = paintBook

function B.ToggleBook()
    local S, Th = send(), ns.Theme
    if not (S and S.pane) then return end
    if not B.panel then
        local P = _G.CreateFrame("Frame", nil, S.pane, "BackdropTemplate")
        P:SetPoint("TOPLEFT", 8, -34); P:SetPoint("BOTTOMRIGHT", -8, 4); P:EnableMouse(true)
        Th.Backdrop(P, Th.C.panel, Th.C.gold or Th.C.border)
        B.panel = P
        P.search = _G.CreateFrame("EditBox", nil, P, "BackdropTemplate")
        P.search:SetSize(240, 20); P.search:SetPoint("TOPLEFT", 8, -8); P.search:SetAutoFocus(false)
        pc(P.search.SetFontObject, P.search, "GameFontHighlightSmall")
        if P.search.SetTextInsets then P.search:SetTextInsets(6, 6, 2, 2) end
        Th.Backdrop(P.search, Th.C.bg, Th.C.border)
        P.search:SetScript("OnTextChanged", function() B.off = 0; paintBook() end)
        P.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
        P.search.tip = L["Search names and notes; type a name and use the buttons to add it"]
        P.addC = Th.Button(P, L["Add contact"], 100, function() B.AddContact(P.search:GetText(), ""); paintBook() end, false, 20)
        P.addC:SetPoint("LEFT", P.search, "RIGHT", 6, 0)
        P.addO = Th.Button(P, L["Add a character on another account"], 220, function() B.AddOther(P.search:GetText()); paintBook() end, false, 20)
        P.addO:SetPoint("LEFT", P.addC, "RIGHT", 4, 0)
        P.close = Th.Button(P, "X", 22, function() P:Hide() end, false, 20); P.close:SetPoint("TOPRIGHT", -6, -8)
        P.rows = {}
        for i = 1, B.ROWS do
            local r = row(P, 640); r:SetPoint("TOPLEFT", 8, -34 - (i - 1) * 22)
            r:SetScript("OnClick", function(self, btn)
                if not self.entry then return end
                if btn == "RightButton" then B.sel = self.entry; paintBook() else B.Pick(self.entry) end
            end)
            P.rows[i] = r
        end
        P:EnableMouseWheel(true)
        P:SetScript("OnMouseWheel", function(_, dl) B.off = math.max(0, (B.off or 0) - dl * 3); paintBook() end)
        P.selText = Th.Text(P, "", Th.C.muted); P.selText:SetPoint("BOTTOMLEFT", 8, 34); P.selText:SetWidth(640)
        P.remove = Th.Button(P, L["Remove"], 80, function() if B.sel then B.Remove(B.sel.src, B.sel.name); B.sel = nil; paintBook() end end, false, 22)
        P.remove:SetPoint("BOTTOMLEFT", 8, 8)
        P.note = Th.Button(P, L["Add note"], 90, function()
            if B.sel then B.AddContact(B.sel.name, P.search:GetText()); P.search:SetText(""); B.sel = nil; paintBook() end
        end, false, 22)
        P.note:SetPoint("LEFT", P.remove, "RIGHT", 6, 0)
        P.note.tip = L["Type the note in the search box first; the name becomes a contact with that note"]
        P.default = Th.Button(P, L["Mail this one next time by default"], 220, function() if B.sel then B.SetDefault(B.sel.name); paintBook() end end, false, 22)
        P.default:SetPoint("LEFT", P.note, "RIGHT", 6, 0)
        P:Hide()
    end
    B.panel:SetFrameLevel((S.pane:GetFrameLevel() or 0) + 15)
    B.panel:SetShown(not B.panel:IsShown())
    if B.panel:IsShown() then if B.drop then B.drop:Hide() end; B.sel = nil; paintBook() end
end

---------------------------------------------------------------- John tools (F300): own characters and guild by name; the rest counted
local Tl = ns.Tools
if Tl and Tl.Register then
    Tl.Register("mail.book_find", { kind = "read", desc = "Mail address book names that start with text (my characters and guild by name; friends, recent and contacts only counted)",
        args = { text = { type = "string", req = true, max = 40 } }, returns = "{ names = { name }, others (count) }",
        run = function(a)
            local out, others = {}, 0
            for _, e in ipairs(B.Complete(a.text)) do
                if e.src == "mine" or e.src == "guild" then out[#out + 1] = e.name else others = others + 1 end
            end
            return { names = out, others = others }
        end })
    Tl.Register("mail.book_fill", { kind = "action", desc = "Put a name in the Send tab's To box (the player still clicks Send)",
        args = { name = { type = "string", req = true, max = 60 } }, returns = "true | false (self or no Send tab)",
        run = function(a) local n = full(a.name); if not n or isMe(n) then return false end; return B.Take({ name = n }) end })
end
return B
