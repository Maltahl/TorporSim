-- TorporSim Chat view (F417): the window, the channel list, the message drawing and the composer that holds Blizzard's own edit box.
-- One window: it replaces Blizzard's chat (Chat.lua hides theirs through the swap helper, F306, and brings it back). Everything is
-- drawn into one ScrollingMessageFrame; a secret line goes in as the secret value itself, never concatenated. Pure drawing
-- functions (grouping, merging, gold mentions, link tooltips, icons, times) take plain records so the tests run without a client.
-- Look: Theme.lua tokens only; the player chooses background opacity and text size. Local only: nothing here leaves the client.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local V = {}
ns.ChatView = V

local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function lower(s) return (tostring(s):lower()) end
local function Cc() return ns.Chat end
local function Tm() return ns.Theme end

V.GAP = 300 -- seconds: the same speaker within 5 minutes is one group
V.SHOWN, V.DRAW = 700, 250
V.MIN_W, V.MIN_H, V.MAX_W, V.MAX_H, V.DEF_W, V.DEF_H = 380, 150, 1000, 800, 520, 320
local GOLD, FAINT, DIM = "F0B938", "6F7480", "9AA0AD"

---------------------------------------------------------------- settings (saved per account; code defaults; wrong types ignored)
local DEFAULTS = { layout = "grouped", separator = "none", icons = true, levels = true, mentionBar = true, opacity = 85, font = 13,
    tooltips = true, lock = false, list = true, drawer = false, min = false, modifier = "CTRL", recall = true }
local ENUMS = { layout = { grouped = true, line = true }, separator = { none = true, rule = true, blank = true },
    modifier = { CTRL = true, SHIFT = true, ALT = true } }
local RANGES = { opacity = { 0, 100 }, font = { 10, 20 } }
local function view() return Cc().Db().view end
function V.Opt(k)
    local d = DEFAULTS[k]
    local v = view()[k]
    if type(v) ~= type(d) then return d end
    if ENUMS[k] and not ENUMS[k][v] then return d end
    if RANGES[k] then return math.max(RANGES[k][1], math.min(RANGES[k][2], v)) end
    return v
end
function V.SetOpt(k, v)
    local d = DEFAULTS[k]
    if d == nil or type(v) ~= type(d) then return false end
    if ENUMS[k] and not ENUMS[k][v] then return false end
    if RANGES[k] then v = math.max(RANGES[k][1], math.min(RANGES[k][2], v)) end
    view()[k] = v
    if V.Window and V.Window() then pcall(V.ApplyLook); pcall(V.Layout) end
    Cc().dirtyView, Cc().dirtyList = true, true
    return true
end

---------------------------------------------------------------- pure: records
function V.ShouldGroup(prev, rec)
    if not prev or not rec or prev.secret or rec.secret then return false end
    if prev.conv ~= rec.conv or prev.kind ~= rec.kind then return false end
    if (rec.time or 0) - (prev.time or 0) > V.GAP then return false end
    if rec.kind == "speech" then return lower(prev.author) == lower(rec.author) and (prev.mine and true or false) == (rec.mine and true or false) end
    return true
end

-- newest `limit` lines of several conversations, by time then arrival
function V.Merge(convs, limit)
    local all = {}
    for _, c in ipairs(convs) do for _, r in ipairs(c.history) do all[#all + 1] = r end end
    table.sort(all, function(a, b) if a.time ~= b.time then return a.time < b.time end return a.seq < b.seq end)
    limit = limit or V.DRAW
    if #all <= limit then return all end
    local out = {}
    for i = #all - limit + 1, #all do out[#out + 1] = all[i] end
    return out
end

function V.Title(convs)
    local n, names = #convs, {}
    for i = 1, math.min(3, n) do names[i] = convs[i].label end
    local s = table.concat(names, " + ")
    if n > 3 then s = s .. " +" .. string.format("%.0f", n - 3) end
    return s
end
function V.Badge(n) if not n or n <= 0 then return nil end return n > 99 and "99+" or string.format("%.0f", n) end
function V.WheelStep(delta, ctrl, shift)
    local up = delta > 0
    if shift then return up and "top" or "bottom" end
    if ctrl then return up and "pageup" or "pagedown" end
    return up and "up" or "down"
end

-- the newest speakers (name + class), newest first, from the newest `n` records
function V.RecentSpeakers(list, n)
    local out, seen = {}, {}
    for i = #list, math.max(1, #list - (n or 80) + 1), -1 do
        local r = list[i]
        if r and not r.secret and r.kind == "speech" and r.author ~= "" and not seen[lower(r.author)] then
            seen[lower(r.author)] = true
            out[#out + 1] = { name = r.author, class = r.class }
        end
    end
    return out
end

---------------------------------------------------------------- pure: mentions in gold, links, icons, time
-- wrap your name and the alert words in gold, never inside a link, a colour code or a texture
function V.GoldWrap(body, first, wordsList)
    if type(body) ~= "string" then return body end
    local pre, suf = "|cff" .. GOLD, "|r"
    local function plainSeg(seg)
        if seg == "" then return seg end
        local low, spans = lower(seg), {}
        local function find(pat, init)
            local s, e = low:find(pat, init or 1)
            return s, e
        end
        if first and #first >= 3 then
            local i = 1
            while true do
                local s, e = low:find(lower(first), i, true)
                if not s then break end
                spans[#spans + 1] = { s, e }; i = e + 1
            end
        end
        for _, w in ipairs(wordsList or {}) do
            w = lower(w)
            if #w >= 2 then
                local pat, i = "%f[%w]" .. w:gsub("%p", "%%%0") .. "s?%f[%W]", 1
                while true do
                    local s, e = find(pat, i)
                    if not s then break end
                    spans[#spans + 1] = { s, e }; i = e + 1
                end
            end
        end
        if #spans == 0 then return seg end
        table.sort(spans, function(a, b) return a[1] < b[1] end)
        local merged = { spans[1] }
        for i = 2, #spans do
            local m, s = merged[#merged], spans[i]
            if s[1] <= m[2] + 1 and s[1] <= m[2] then m[2] = math.max(m[2], s[2]) else merged[#merged + 1] = s end
        end
        local out, pos = {}, 1
        for _, m in ipairs(merged) do
            out[#out + 1] = seg:sub(pos, m[1] - 1) .. pre .. seg:sub(m[1], m[2]) .. suf
            pos = m[2] + 1
        end
        out[#out + 1] = seg:sub(pos)
        return table.concat(out)
    end
    local out, i, n = {}, 1, #body
    while i <= n do
        local p = body:find("|", i, true)
        if not p then out[#out + 1] = plainSeg(body:sub(i)); break end
        out[#out + 1] = plainSeg(body:sub(i, p - 1))
        local two, e = body:sub(p, p + 1), nil
        if two == "|H" then
            local q = body:find("|h", p + 2, true)
            local q2 = q and body:find("|h", q + 2, true)
            e = q2 and q2 + 1 or n
        elseif two == "|c" then
            local r = body:find("|r", p + 2, true)
            e = r and r + 1 or n
        elseif two == "|T" then local t = body:find("|t", p + 2, true); e = t and t + 1 or n
        elseif two == "|A" then local t = body:find("|a", p + 2, true); e = t and t + 1 or n
        else e = math.min(n, p + 1) end
        out[#out + 1] = body:sub(p, e)
        i = e + 1
    end
    return table.concat(out)
end

local TIP_TYPES = { item = true, quest = true, spell = true, achievement = true, enchant = true, currency = true, talent = true, glyph = true,
    instancelock = true, battlepet = true, keystone = true }
-- "tip": SetHyperlink is safe; "plain": a click-to-open line only (profession links open the profession window); nil: no tooltip
function V.LinkTip(link)
    local t = tostring(link):match("^(%a+):")
    if t == "trade" or t == "tradeskill" then return "plain" end
    return t and TIP_TYPES[t] and "tip" or nil
end
function V.HyperEnter(self, link)
    local G = _G.GameTooltip
    local kind = V.LinkTip(link)
    if not G or not kind then return end
    pc(G.SetOwner, G, self, "ANCHOR_CURSOR")
    if kind == "tip" then pc(G.SetHyperlink, G, link) else pc(G.AddLine, G, L["Click to open"], 1, 1, 1) end
    pc(G.Show, G)
end
function V.HyperLeave() local G = _G.GameTooltip; if G then pc(G.Hide, G) end end
function V.HyperClick(self, link, text, button)
    local X = Cc() and ns.ChatSocial
    if type(link) == "string" and link:find("^torporsim:") then if X and X.OnLink then pcall(X.OnLink, link) end return end
    local n = tostring(link):match("^tsimchat:(%d+)$") -- a search result: jump to its conversation
    if n then return V.JumpTo(tonumber(n)) end
    local f = _G.DEFAULT_CHAT_FRAME or _G.ChatFrame1
    if type(_G.SetItemRef) == "function" then pcall(_G.SetItemRef, link, text, button, f) end
end

local iconCache = {}
-- our own sheet would go here (Media/); until it ships: the client atlas, else the stock class texture with its coordinates
function V.ClassIcon(class, size)
    if type(class) ~= "string" or class == "" then return "" end
    local key = class .. ":" .. string.format("%.0f", size or 14)
    if iconCache[key] then return iconCache[key] end
    local s = string.format("%.0f", size or 14)
    local out = ""
    local atlas = "classicon-" .. lower(class)
    local A = _G.C_Texture
    if type(A) == "table" and type(A.GetAtlasInfo) == "function" and pc(A.GetAtlasInfo, atlas) then out = "|A:" .. atlas .. ":" .. s .. ":" .. s .. "|a"
    else
        local tc = type(_G.CLASS_ICON_TCOORDS) == "table" and _G.CLASS_ICON_TCOORDS[class:upper()]
        if type(tc) == "table" then
            out = string.format("|TInterface\\GLUES\\CHARACTERCREATE\\UI-CHARACTERCREATE-CLASSES:%s:%s:0:0:256:256:%.0f:%.0f:%.0f:%.0f|t", s, s, tc[1] * 256, tc[2] * 256, tc[3] * 256, tc[4] * 256)
        end
    end
    iconCache[key] = out
    return out
end

local function date(f, t) return (_G.date or os.date)(f, t) end
-- the game's own chat timestamp format when one is chosen, else the clock setting
function V.TimeMode()
    local f = _G.GetCVar
    local ts = type(f) == "function" and pc(f, "showTimestamps") or nil
    if type(ts) == "string" and ts ~= "" and ts ~= "none" and ts:find("%%") then return ts end
    local mil = type(f) == "function" and pc(f, "timeMgrUseMilitaryTime") or nil
    return (mil == "1" or mil == 1) and "24" or "12"
end
function V.TimeText(t, mode)
    t = tonumber(t) or 0
    if mode == "24" then return date("%H:%M", t) end
    if mode == "12" or not mode then return (date("%I:%M %p", t):gsub("^0", "")) end
    return (date(mode, t):gsub("^%s+", ""):gsub("%s+$", ""))
end

local function hexOf(c) return string.format("%02X%02X%02X", math.floor(c[1] * 255 + 0.5), math.floor(c[2] * 255 + 0.5), math.floor(c[3] * 255 + 0.5)) end
local function classHex(class)
    local Th = Tm()
    local c = Th and Th.ClassColor and Th.ClassColor(class)
    return c and (c.hex or hexOf(c)) or "E2E4E9"
end
local function col(hex, s) return "|cff" .. hex .. s .. "|r" end

local function dayDivider(t) return col(FAINT, "----  " .. date("%A, %B ", t) .. string.format("%.0f", tonumber(date("%d", t))) .. "  ----") end
local BAR = "|TInterface\\Buttons\\WHITE8X8:12:3:0:0:8:8:0:8:0:8:240:185:56|t "

-- records -> lines { text, r, g, b }. o: layout, icons, levels, timeMode / hour24, convs (combined view), first, words, mentionBar,
-- newSeq, separator, dayFirst (a day line before the first record too)
function V.Render(recs, o)
    o = o or {}
    local out = {}
    local mode = o.timeMode or (o.hour24 and "24") or V.TimeMode()
    local grouped, combined = o.layout ~= "line", o.convs ~= nil
    local size = o.iconSize or 14
    local function push(text, r, g, b) out[#out + 1] = { text = text, r = r, g = g, b = b } end
    local prev, lastDay, lastConv, newDone = nil, nil, nil, false
    for _, rec in ipairs(recs) do
        if o.newSeq and not newDone and rec.seq and rec.seq >= o.newSeq then
            newDone = true; push(col("D92B2B", "----  " .. L["NEW"] .. "  ----")); prev = nil
        end
        local c = combined and o.convs[rec.conv] or nil
        local cr, cg, cb = rec.colour and rec.colour[1], rec.colour and rec.colour[2], rec.colour and rec.colour[3]
        if rec.secret then
            -- one opaque line: never grouped, never read; the value goes to the message frame as it is
            push(rec.text, cr or 1, cg or 1, cb or 1); prev = nil; lastConv = rec.conv
        else
            local day = date("%Y%j", rec.time)
            if (lastDay and day ~= lastDay) or (o.dayFirst and not lastDay) then push(dayDivider(rec.time)); prev = nil end
            lastDay = day
            local head = not (grouped and V.ShouldGroup(prev, rec))
            if head and prev and o.separator == "rule" then push(col("3A2E20", string.rep("-", 40)))
            elseif head and prev and o.separator == "blank" then push(" ") end
            local time = col(FAINT, V.TimeText(rec.time, mode))
            if rec.kind == "speech" then
                local nameHex = classHex(rec.class)
                local name = col(nameHex, rec.author)
                if rec.target and rec.ltype then name = "|H" .. rec.ltype .. ":" .. rec.target .. "|h" .. name .. "|h" end
                local icon = (o.icons ~= false) and V.ClassIcon(rec.class, size) or ""
                local lvl = (o.levels ~= false) and (rec.level or (Cc() and Cc().Level(rec.author))) or nil
                local lvlText = lvl and (col(DIM, "(" .. string.format("%.0f", lvl) .. ")") .. " ") or ""
                local zone = o.zoneOf and o.zoneOf(rec.author) or nil -- F262: where they are, when we know
                local body = rec.body
                -- QoL's zone filter already put "[Zone lvl]" in front of the text: one tag is enough
                if zone and type(body) == "string" then
                    local lead = body:gsub("^|c%x%x%x%x%x%x%x%x", "")
                    if lead:sub(1, #zone + 1) == "[" .. zone then zone = nil end
                end
                if zone then name = name .. " " .. col(FAINT, zone) end
                if rec.mention then
                    body = V.GoldWrap(body, o.first, o.words)
                    if o.mentionBar ~= false then body = BAR .. body end
                end
                if grouped then
                    if head then
                        if c then push(col(c.colour and hexOf(c.colour) or DIM, c.label)) end
                        push((icon ~= "" and (icon .. " ") or "") .. time .. " " .. lvlText .. name)
                    end
                    push(body, cr, cg, cb)
                else
                    local tag = c and (col(c.colour and hexOf(c.colour) or DIM, "[" .. c.tag .. "]") .. " ") or ""
                    push(tag .. (icon ~= "" and (icon .. " ") or "") .. time .. " " .. lvlText .. name .. ": " .. body, cr, cg, cb)
                end
            else
                if grouped and c and head then push(col(c.colour and hexOf(c.colour) or DIM, c.label)) end
                local tag = (not grouped and c) and (col(c.colour and hexOf(c.colour) or DIM, "[" .. c.tag .. "]") .. " ") or ""
                local body = tostring(rec.text)
                if rec.own then body = "|Htorporsim:john|h" .. body .. "|h" end -- F420: a TorporSim/John line opens John
                push(tag .. time .. " " .. body, cr, cg, cb)
            end
            prev, lastConv = rec, rec.conv
        end
    end
    return out
end

---------------------------------------------------------------- the window
local win
-- F416: a view provider (LFGChat.lua) may draw a channel its own way inside the message area (cards); the window keeps one frame for it
function V.ProviderFor(conv)
    local P = ns.LFG and ns.LFG.ChatProvider
    if P and conv and P.Active(conv) then return P end
end
local function cardsOn() return win and win.cards and win.cardsOn and true or false end
local origEdit = setmetatable({}, { __mode = "k" })
local ROW_H, HEAD_H, BAR_H, COMP_H = 20, 16, 24, 26

local function sortedSel()
    local C = Cc()
    local list = C.SelectedConvs()
    local rank = {}
    for i, c in ipairs(C.List()) do rank[c.key] = i end
    table.sort(list, function(a, b) return (rank[a.key] or 999) < (rank[b.key] or 999) end)
    return list
end

local function listWidth()
    if not V.Opt("list") then return 30 end
    local longest = 0
    for _, c in ipairs(Cc().List()) do longest = math.max(longest, #c.label) end
    local w = 22 + longest * 7 + 36 -- tag + name + the reserved room for the unread number
    return math.max(142, math.min(230, math.floor((win and win:GetWidth() or V.DEF_W) * 0.45), w))
end

function V.ApplyLook()
    if not win then return end
    local Th = Tm()
    local a = V.Opt("opacity") / 100
    pcall(function() win:SetBackdropColor(Th.C.bg[1], Th.C.bg[2], Th.C.bg[3], a) end)
    for _, p in ipairs({ win.header, win.list, win.composer, win.settings }) do
        if p and p.SetBackdropColor then pcall(function() p:SetBackdropColor(Th.C.panel[1], Th.C.panel[2], Th.C.panel[3], math.min(1, a + 0.1)) end) end
    end
    local path = (_G.ChatFontNormal and _G.ChatFontNormal.GetFont and pc(_G.ChatFontNormal.GetFont, _G.ChatFontNormal)) or "Fonts\\FRIZQT__.TTF"
    if win.msgs.SetFont then pcall(win.msgs.SetFont, win.msgs, path, V.Opt("font"), "") end
end

function V.Layout()
    if not win then return end
    local minimized = V.Opt("min")
    local lw = listWidth()
    local showSettings, showSearch = win.settingsOpen and not minimized, win.searchOpen and not minimized
    local top = showSettings and win.settings or win.header
    win.searchBar:ClearAllPoints()
    win.searchBar:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, -2); win.searchBar:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT", 0, -2)
    if showSearch then top = win.searchBar end
    win.list:SetWidth(lw)
    win.list:ClearAllPoints()
    win.list:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, -2)
    win.list:SetPoint("BOTTOMLEFT", win.composer, "TOPLEFT", 0, 2)
    win.msgs:ClearAllPoints()
    win.msgs:SetPoint("TOPLEFT", top, "BOTTOMLEFT", lw + 6, -2)
    win.msgs:SetPoint("BOTTOMRIGHT", win.composer, "TOPRIGHT", -6, 2)
    win.list:SetShown(not minimized)
    win.msgs:SetShown(not minimized and not cardsOn())
    if win.cards then
        win.cards:ClearAllPoints()
        win.cards:SetPoint("TOPLEFT", top, "BOTTOMLEFT", lw + 6, -2)
        win.cards:SetPoint("BOTTOMRIGHT", win.composer, "TOPRIGHT", -6, 2)
        win.cards:SetShown(not minimized and cardsOn())
    end
    win.composer:SetShown(not minimized)
    if win.grip then win.grip:SetShown(not minimized) end
    win.listButton:SetShown(true)
    win.settings:SetShown(showSettings and true or false)
    win.searchBar:SetShown(showSearch and true or false)
end

local function saveSize()
    local v = view()
    v.w, v.h = win:GetWidth(), V.Opt("min") and (v.h or V.DEF_H) or win:GetHeight()
end
function V.OnResized(f)
    f = f or win
    if not f then return end
    local w = math.max(V.MIN_W, math.min(V.MAX_W, f:GetWidth()))
    local h = V.Opt("min") and f:GetHeight() or math.max(V.MIN_H, math.min(V.MAX_H, f:GetHeight())) -- minimized: only the header height
    if w ~= f:GetWidth() or h ~= f:GetHeight() then f:SetSize(w, h) end
    local v = view()
    v.w = w
    if not V.Opt("min") then v.h = h end
    V.Layout(); Cc().dirtyView, Cc().dirtyList = true, true
end

local function savePos()
    local p, _, rp, x, y = win:GetPoint(1)
    if p then local v = view(); v.point, v.rpoint, v.x, v.y = p, rp, x, y end
end
local function applyPos()
    local v = view()
    win:ClearAllPoints()
    if type(v.point) == "string" and type(v.x) == "number" and type(v.y) == "number" then
        win:SetPoint(v.point, _G.UIParent, type(v.rpoint) == "string" and v.rpoint or v.point, v.x, v.y)
    else win:SetPoint("BOTTOMLEFT", _G.UIParent, "BOTTOMLEFT", 20, 90) end
end
function V.ResetView()
    if not win then return end
    win:SetSize(V.DEF_W, V.DEF_H); applyPos(); V.ApplyLook(); V.Layout()
    Cc().dirtyView, Cc().dirtyList = true, true
end

---------------------------------------------------------------- Blizzard's edit box in our composer
local EDGE = { "Left", "Mid", "Right", "FocusLeft", "FocusMid", "FocusRight" }
local function anchorEdit(target)
    local e = Cc().EditBox()
    if type(e) ~= "table" or not e.SetPoint then return end
    if not origEdit[e] then
        local o = { points = {}, edge = {} }
        for i = 1, (e.GetNumPoints and e:GetNumPoints() or 0) do o.points[i] = { e:GetPoint(i) } end
        o.strata = e.GetFrameStrata and e:GetFrameStrata() or nil
        local name = e.GetName and pc(e.GetName, e)
        for _, s in ipairs(EDGE) do local t = name and _G[name .. s]; if type(t) == "table" and t.SetAlpha then o.edge[#o.edge + 1] = { t, t:GetAlpha() } end end
        origEdit[e] = o
    end
    e:ClearAllPoints()
    e:SetPoint("TOPLEFT", target, "TOPLEFT", 4, -3)
    e:SetPoint("BOTTOMRIGHT", target, "BOTTOMRIGHT", -4, 3)
    if e.SetFrameStrata then pcall(e.SetFrameStrata, e, "HIGH") end
    if e.SetIgnoreParentAlpha then pcall(e.SetIgnoreParentAlpha, e, true) end
    for _, x in ipairs(origEdit[e].edge) do x[1]:SetAlpha(0) end
end
local function restoreEdit()
    local e = Cc().EditBox()
    local o = type(e) == "table" and origEdit[e]
    if not o then return end
    e:ClearAllPoints()
    for _, p in ipairs(o.points) do e:SetPoint(p[1], p[2], p[3], p[4], p[5]) end
    if o.strata and e.SetFrameStrata then pcall(e.SetFrameStrata, e, o.strata) end
    if e.SetIgnoreParentAlpha then pcall(e.SetIgnoreParentAlpha, e, false) end
    for _, x in ipairs(o.edge) do x[1]:SetAlpha(x[2]) end
    origEdit[e] = nil
end

---------------------------------------------------------------- channel list
local function convColour(c) return c.colour or { 0.62, 0.64, 0.68 } end
local function newRow(parent, i)
    local Th = Tm()
    local r = _G.CreateFrame("Button", nil, parent)
    r:SetHeight(ROW_H)
    r.bar = Th.Fill(r, "gold"); r.bar:SetPoint("TOPLEFT", 0, 0); r.bar:SetPoint("BOTTOMLEFT", 0, 0); r.bar:SetWidth(2); r.bar:Hide()
    r.sel = Th.Fill(r, { 1, 1, 1, 0.06 }, "BACKGROUND"); r.sel:SetAllPoints(); r.sel:Hide()
    r.hl = Th.Fill(r, { 1, 1, 1, 0.05 }, "HIGHLIGHT"); r.hl:SetAllPoints()
    r.circle = _G.CreateFrame("Button", nil, r)
    r.circle:SetSize(14, 14); r.circle:SetPoint("LEFT", 5, 0)
    r.dot = Th.Fill(r.circle, { 0.6, 0.6, 0.6, 1 }, "ARTWORK"); r.dot:SetSize(8, 8); r.dot:SetPoint("CENTER")
    r.text = r:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); r.text:SetPoint("LEFT", 24, 0); r.text:SetPoint("RIGHT", -30, 0)
    r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
    r.badge = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.badge:SetPoint("RIGHT", -5, 0); r.badge:SetJustifyH("RIGHT")
    r.head = r:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall"); r.head:SetPoint("LEFT", 6, -2); r.head:SetJustifyH("LEFT")
    r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    r:SetScript("OnClick", function(self, button)
        if not self.key then return end
        local C = Cc()
        if button == "RightButton" then
            local c = C.Conv(self.key)
            if c and c.group == "whispers" then
                C.CloseDM(self.key)
                if C.IsSelected(self.key) then C.Select(C.List()[1] and C.List()[1].key or "system") end
            end
        else
            local mod = V.Opt("modifier")
            local down = (mod == "CTRL" and pc(_G.IsControlKeyDown)) or (mod == "SHIFT" and pc(_G.IsShiftKeyDown)) or (mod == "ALT" and pc(_G.IsAltKeyDown))
            C.Select(self.key, down and true or false)
        end
        C.dirtyList, C.dirtyView = true, true
    end)
    r.circle:SetScript("OnClick", function() if r.key then Cc().Select(r.key, true) end end)
    r:SetScript("OnEnter", function(self)
        local G = _G.GameTooltip
        if not (G and self.key and V.Opt("tooltips")) then return end
        local c = Cc().Conv(self.key)
        if not c then return end
        pc(G.SetOwner, G, self, "ANCHOR_RIGHT")
        pc(G.AddLine, G, c.label, 1, 1, 1)
        if c.topic then pc(G.AddLine, G, c.topic, 0.8, 0.8, 0.8, true) end
        if c.tip then pc(G.AddLine, G, c.tip, 0.7, 0.7, 0.7, true) end
        if c.feed then pc(G.AddLine, G, L["Read only"], 0.6, 0.6, 0.6) end
        if c.notjoined then pc(G.AddLine, G, L["Not joined now"], 1, 0.5, 0.2) end
        pc(G.AddLine, G, L["Click: show only this. Circle or modifier-click: combine."], 0.5, 0.5, 0.5, true)
        pc(G.Show, G)
    end)
    r:SetScript("OnLeave", function() V.HyperLeave() end)
    return r
end

function V.RefreshList()
    if not win then return end
    local C = Cc()
    local items = {}
    for _, g in ipairs(C.GROUPS) do
        local first = true
        for _, c in ipairs(C.List()) do
            if c.group == g then
                if first then items[#items + 1] = { header = g }; first = false end
                items[#items + 1] = { conv = c }
            end
        end
    end
    win.items = items
    local avail = math.max(1, math.floor((win.list:GetHeight() > 0 and win.list:GetHeight() or (V.DEF_H - BAR_H - COMP_H)) / ROW_H))
    local maxOff = math.max(0, #items - avail)
    win.listOffset = math.max(0, math.min(win.listOffset or 0, maxOff))
    local open = V.Opt("list")
    local lw = listWidth()
    win.list:SetWidth(lw)
    local HEADS = { channels = L["CHANNELS"], social = L["SOCIAL"], whispers = L["DIRECT MESSAGES"], feeds = L["FEEDS"] }
    for i = 1, avail do
        local row = win.rows[i]
        if not row then
            row = newRow(win.list, i); win.rows[i] = row
            row:SetPoint("TOPLEFT", win.list, "TOPLEFT", 0, -(i - 1) * ROW_H)
            row:SetPoint("TOPRIGHT", win.list, "TOPRIGHT", 0, -(i - 1) * ROW_H)
        end
        local it = items[win.listOffset + i]
        if not it then row:Hide(); row.key = nil
        else
            row:Show()
            if it.header then
                row.key = nil
                row.head:SetText(open and HEADS[it.header] or ""); row.head:Show()
                row.text:SetText(""); row.badge:SetText(""); row.circle:Hide(); row.bar:Hide(); row.sel:Hide()
            else
                local c = it.conv
                local selected = C.IsSelected(c.key)
                row.key = c.key
                row.head:Hide(); row.circle:Show()
                local cc = convColour(c)
                row.dot:SetVertexColor(cc[1], cc[2], cc[3], selected and 1 or 0.35)
                row.text:SetText(open and (c.label) or c.tag)
                row.text:SetTextColor(selected and 1 or 0.8, selected and 1 or 0.8, selected and 1 or 0.8)
                local badge
                if c.mention > 0 then badge = V.Badge(c.mention); row.badge:SetTextColor(0.85, 0.17, 0.17)
                else badge = V.Badge(c.unread); row.badge:SetTextColor(0.9, 0.9, 0.9) end
                row.badge:SetText(open and (badge or "") or "")
                if not open and (c.unread > 0 or c.mention > 0) then row.badge:SetText("*") end
                row.sel:SetShown(selected); row.bar:SetShown(selected)
                row.bar:SetVertexColor(cc[1], cc[2], cc[3], 1)
                row:SetAlpha((c.notjoined or c.online == false) and 0.6 or 1) -- F420: an offline friend's DM is dimmed
            end
        end
    end
    for i = avail + 1, #win.rows do win.rows[i]:Hide(); win.rows[i].key = nil end
    C.dirtyList = false
end

---------------------------------------------------------------- member drawer: group, online guild, or recent speakers
local function isSecret(v) local f = _G.issecretvalue; return type(f) == "function" and f(v) and true or false end
local function safeStr(v) if isSecret(v) or type(v) ~= "string" or v == "" then return nil end return v end
function V.Members(conv)
    local out = {}
    if not conv then return out end
    if conv.key == "party" or conv.key == "raid" then
        local n, prefix = conv.key == "raid" and 40 or 4, conv.key == "raid" and "raid" or "party"
        for i = 1, n do
            local u = prefix .. i
            local name = pc(_G.UnitName, u)
            if safeStr(name) then
                local _, cls = pc(_G.UnitClass, u)
                out[#out + 1] = { name = name, class = safeStr(cls) }
            end
        end
    elseif conv.key == "guild" or conv.key == "officer" then
        local total = tonumber(pc(_G.GetNumGuildMembers)) or 0
        for i = 1, math.min(total, 500) do
            local name, _, _, _, _, _, _, _, online, _, cls = pc(_G.GetGuildRosterInfo, i)
            if not isSecret(online) and online and safeStr(name) then out[#out + 1] = { name = name:match("^[^-]+") or name, class = safeStr(cls) } end
        end
    else out = V.RecentSpeakers(conv.history, 80) end
    return out
end

function V.RefreshDrawer()
    if not (win and win.drawer) then return end
    local sel = sortedSel()
    local list = (#sel == 1) and V.Members(sel[1]) or {}
    local n = math.min(#list, 30)
    for i = 1, 30 do
        local b = win.drawerRows[i]
        if not b then
            b = _G.CreateFrame("Button", nil, win.drawer)
            b:SetHeight(16); b:SetPoint("TOPLEFT", 4, -4 - (i - 1) * 16); b:SetPoint("TOPRIGHT", -4, -4 - (i - 1) * 16)
            b.text = b:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall"); b.text:SetPoint("LEFT", 0, 0); b.text:SetJustifyH("LEFT")
            b:SetScript("OnClick", function(self) if self.who then Cc().OpenDM(self.who) end end)
            win.drawerRows[i] = b
        end
        local m = list[i]
        if m and i <= n then
            b.who = m.name
            b.text:SetText(V.ClassIcon(m.class, 12) .. " " .. col(classHex(m.class), m.name))
            b:Show()
        else b:Hide(); b.who = nil end
    end
end

---------------------------------------------------------------- drawing the messages
-- search results (F418): they replace the view until Back; `hits` are records, newest first
local results
function V.Results() return results end
function V.RenderResults(hits)
    local H = ns.ChatHistory
    local out = {}
    for i = #hits, 1, -1 do -- oldest at the top, newest at the bottom, like the chat
        local h = hits[i]
        local label = H and H.ConvLabel(h.conv) or tostring(h.conv)
        local who = (h.author or "") ~= "" and (col(classHex(h.class), h.author) .. ": ") or ""
        local c = h.colour
        out[#out + 1] = { text = "|Htsimchat:" .. string.format("%.0f", i) .. "|h" .. col(GOLD, "[>]") .. "|h " .. col(FAINT, date("%Y-%m-%d %H:%M", h.time)) .. " "
            .. col(DIM, "[" .. label .. "]") .. " " .. who .. tostring(h.body), r = c and c[1], g = c and c[2], b = c and c[3] }
    end
    return out
end

-- the records the player sees now (or the search results): for the copy box
function V.ViewRecords()
    if results then
        local convs, H = {}, ns.ChatHistory
        for _, h in ipairs(results.hits) do convs[h.conv] = convs[h.conv] or { label = H and H.ConvLabel(h.conv) or h.conv } end
        local list = {}
        for i = #results.hits, 1, -1 do list[#list + 1] = results.hits[i] end
        return list, convs
    end
    local sel = sortedSel()
    if #sel == 0 then return {}, nil end
    local single = #sel == 1 and sel[1]
    local prov = single and V.ProviderFor(single)
    if prov then
        if not win.cards then win.cards = prov.Build(win); if ns.LFG.Watch then ns.LFG.Watch(function() if win and win.cardsOn then Cc().dirtyView = true end end) end end
        if win.cards then
            win.cardsOn = true
            if win.cardsBtn then win.cardsBtn:Hide() end
            V.Layout()
            win.title:SetText(V.Title(sel)); win.sub:SetText(L["Looking for group"])
            pcall(prov.Refresh, win.cards)
            C.dirtyView = false
            V.RefreshDrawer()
            return
        end
    end
    if win.cardsOn then win.cardsOn = false; V.Layout() end
    do -- the way back: on the LFG channel with cards off, a header button turns them on again
        local P = ns.LFG and ns.LFG.ChatProvider
        local want = single and P and P.Match(single) and ns.LFG.On() and not ns.LFG.CardsOn()
        if want and not win.cardsBtn then
            win.cardsBtn = Tm().Button(win.header, "Cards", 46, function() ns.LFG.Set("cards", true); Cc().dirtyView = true end, false, 18)
            win.cardsBtn:SetPoint("TOPRIGHT", win.header, "TOPRIGHT", -278, -3)
        end
        if win.cardsBtn then win.cardsBtn:SetShown(want and true or false) end
    end
    local recs = single and (function()
        local h, out = single.history, {}
        for i = math.max(1, #h - (V.DRAW + (single.extra or 0)) + 1), #h do out[#out + 1] = h[i] end
        return out
    end)() or V.Merge(sel, V.DRAW)
    local convs
    if #sel > 1 then convs = {}; for _, c in ipairs(sel) do convs[c.key] = c end end
    return recs, convs, single
end

local function updateSearchBar()
    if not win then return end
    local inResults = results ~= nil
    win.backBtn:SetShown(inResults)
    if inResults then
        local n = #results.hits
        win.searchStatus:SetText(results.done and string.format(L["%.0f matches"], n) .. (results.job and results.job.capped and "+" or "") or string.format(L["searching... %.0f so far"], n))
    else win.searchStatus:SetText("") end
end

function V.Redraw()
    if not win then return end
    local C = Cc()
    local m = win.msgs
    if results then
        local lines = V.RenderResults(results.hits)
        if #lines == 0 and results.done then lines[1] = { text = col(FAINT, L["No matches."]) } end
        m:Clear()
        for _, l in ipairs(lines) do m:AddMessage(l.text, l.r, l.g, l.b) end
        if m.ScrollToBottom then m:ScrollToBottom() end
        win.title:SetText(L["Search results"]); win.sub:SetText(results.q or "")
        win.older:Hide()
        updateSearchBar()
        C.dirtyView = false
        return
    end
    local sel = sortedSel()
    if #sel == 0 then return end
    local recs, convs, single = V.ViewRecords()
    local newSeq = single and single.newFrom and single.history[single.newFrom] and single.history[single.newFrom].seq or nil
    local words = C.Db().words
    local X = ns.ChatSocial
    local lines = V.Render(recs, { zoneOf = X and X.ZoneTag, layout = V.Opt("layout"), separator = V.Opt("separator"), icons = V.Opt("icons"), levels = V.Opt("levels"),
        mentionBar = V.Opt("mentionBar"), first = C.MyFirst(), words = words, convs = convs, newSeq = newSeq, iconSize = V.Opt("font") + 1 })
    if single and X and X.Footer then for _, l in ipairs(X.Footer(single)) do lines[#lines + 1] = l end end
    local m = win.msgs
    m:Clear()
    if m.SetMaxLines then m:SetMaxLines(V.SHOWN + 2 * (single and single.extra or 0)) end
    for _, l in ipairs(lines) do m:AddMessage(l.text, l.r, l.g, l.b) end
    if m.ScrollToBottom then m:ScrollToBottom() end
    win.title:SetText(V.Title(sel))
    local sub = single and (single.topic or single.tip) or L["Combined view"]
    -- F415: a player who whispered your group shows as an applicant strip under the DM's title (read-only; Invite stays on the card)
    local LL = ns.LFGLeader
    local strip = single and single.group == "whispers" and LL and LL.StripFor and LL.StripFor(single.partner)
    if strip then sub = strip end
    win.sub:SetText(sub or "")
    local H = ns.ChatHistory
    win.older:SetShown(single and H and H.HasOlder(single) and not V.Opt("min") or false) -- "Load older": the next 300 saved lines
    updateSearchBar()
    C.dirtyView, V.waiting = false, nil
    V.RefreshDrawer()
end

function V.BeginResults(job)
    results = { hits = job.hits, q = job.text, done = false, job = job }
    if win then win.searchOpen = true; V.Layout() end
    Cc().dirtyView = true
    V.Redraw()
end
function V.SetResults(job)
    if not (results and results.job == job) then return end
    results.hits, results.done = job.hits, job.done
    V.Redraw()
end
-- John's tool and the slash command: a finished search opens in the view
function V.ShowResults(hits, q, done, job)
    results = { hits = hits, q = q, done = done ~= false, job = job }
    if win then win.searchOpen = true; if win.searchBox then win.searchBox:SetText(q or "") end; V.Layout() end
    V.Redraw()
end
function V.LeaveResults()
    results = nil
    if ns.ChatHistory then ns.ChatHistory.job = nil end
    Cc().dirtyView = true
    if win then V.Redraw() end
end
function V.OpenSearch()
    if not win or not win:IsShown() then pcall(V.Open) end
    if not win then return end
    win.searchOpen = true; V.Layout()
    if win.searchBox then pcall(win.searchBox.SetFocus, win.searchBox) end
end
function V.CloseSearch()
    if not win then return end
    win.searchOpen = false
    if results then V.LeaveResults() end
    V.Layout()
end
-- a click on a result: that conversation, with its older lines loaded back as far as the line
function V.JumpTo(i)
    local hit = results and results.hits[i]
    if not hit then return false end
    local C, H = Cc(), ns.ChatHistory
    V.LeaveResults()
    local key = hit.conv
    if not C.Conv(key) then C.Ensure(key, { label = H and H.ConvLabel(key) or key }) end
    local c = C.Conv(key)
    local guard = 0
    while H and H.HasOlder(c) and c.history[1] and c.history[1].time > hit.time and guard < 40 do H.LoadOlder(c); guard = guard + 1 end
    C.Show(key)
    V.Redraw()
    return true
end

---------------------------------------------------------------- build
-- minimize (only the header stays) or bring the window back to its saved height; the toasts (ChatAlerts) wake it this way
function V.SetMinimized(on)
    local f = win
    if not f then return false end
    on = on and true or false
    if on == V.Opt("min") then return true end
    V.SetOpt("min", on)
    if on then local vv = view(); vv.h = f:GetHeight(); f:SetHeight(BAR_H + 2); anchorEdit(f.header)
    else f:SetHeight(type(view().h) == "number" and view().h or V.DEF_H); anchorEdit(f.composer) end
    V.Layout()
    return true
end
-- is this conversation being read right now: the window is up, not minimized, and the conversation is in the selection
function V.OnScreen(key)
    return win ~= nil and win:IsShown() and not V.Opt("min") and Cc().IsSelected(key) or false
end

local function build()
    local Th = Tm()
    local C = Cc()
    local f = _G.CreateFrame("Frame", "TorporSimChatFrame", _G.UIParent, "BackdropTemplate")
    local v = view()
    f:SetSize(math.max(V.MIN_W, math.min(V.MAX_W, type(v.w) == "number" and v.w or V.DEF_W)),
        math.max(V.MIN_H, math.min(V.MAX_H, type(v.h) == "number" and v.h or V.DEF_H)))
    f:SetFrameStrata("MEDIUM")
    Th.Backdrop(f, Th.C.bg, Th.C.border)
    f:SetClampedToScreen(true); f:SetMovable(true); f:SetResizable(true)
    if f.SetResizeBounds then f:SetResizeBounds(V.MIN_W, V.MIN_H, V.MAX_W, V.MAX_H) end
    f.rows, f.drawerRows, f.listOffset = {}, {}, 0
    win = f

    local h = Th.Panel(f, Th.C.panel, Th.C.border)
    h:SetHeight(BAR_H); h:SetPoint("TOPLEFT", 1, -1); h:SetPoint("TOPRIGHT", -1, -1)
    f.header = h
    h:EnableMouse(true); h:RegisterForDrag("LeftButton")
    h:SetScript("OnDragStart", function() if not V.Opt("lock") then f:StartMoving() end end)
    h:SetScript("OnDragStop", function() if f.StopMovingOrSizing then f:StopMovingOrSizing() end; savePos() end)
    f.title = h:CreateFontString(nil, "OVERLAY", "GameFontNormal"); f.title:SetPoint("TOPLEFT", 8, -3); f.title:SetJustifyH("LEFT")
    f.sub = h:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); f.sub:SetPoint("TOPLEFT", f.title, "BOTTOMLEFT", 0, 0); f.sub:SetJustifyH("LEFT")
    f.sub:SetTextColor(0.6, 0.63, 0.68)

    local function setClickHeader(b, x, tip) b:SetPoint("RIGHT", h, "RIGHT", x, 0); b.tip = tip; return b end
    f.minButton = setClickHeader(Th.Button(h, "_", 22, function() V.SetMinimized(not V.Opt("min")) end, false, 18), -4, L["Minimize: only the header stays"])
    f.blizzButton = setClickHeader(Th.Button(h, L["Blizzard chat"], 92, function()
        if ns.Swap then ns.Swap.Switch("chat") end
        pcall(print, "|cffF0B938TorporSim:|r " .. L["Using the game's chat for now. /tsim chat ours brings TorporSim Chat back."])
    end, false, 18), -30, L["Use the game's own chat window (this visit). /tsim chat blizzard keeps it"])
    f.gear = setClickHeader(Th.Button(h, L["Options"], 52, function()
        f.settingsOpen = not f.settingsOpen
        V.Layout()
    end, false, 18), -126, L["Look and layout"])
    f.whoButton = setClickHeader(Th.Button(h, L["Who"], 36, function()
        V.SetOpt("drawer", not V.Opt("drawer")); f.drawer:SetShown(V.Opt("drawer")); V.RefreshDrawer()
    end, false, 18), -182, L["Members: group, online guild, or recent speakers"])
    f.listButton = setClickHeader(Th.Button(h, L["List"], 36, function()
        V.SetOpt("list", not V.Opt("list")); V.Layout(); Cc().dirtyList = true
    end, false, 18), -222, L["Show or collapse the channel list"])
    f.searchBtn = setClickHeader(Th.Button(h, L["Search"], 46, function()
        if f.searchOpen then V.CloseSearch() else V.OpenSearch() end
    end, false, 18), -262, L["Search the saved chat history of this character"])
    f.copyBtn = setClickHeader(Th.Button(h, L["Copy"], 40, function()
        if ns.ChatHistory then ns.ChatHistory.OpenCopy() end
    end, false, 18), -312, L["Copy what you see as plain text"])
    f.title:SetPoint("RIGHT", f.copyBtn, "LEFT", -6, 0)
    f.sub:SetPoint("RIGHT", f.copyBtn, "LEFT", -6, 0)

    local settings = Th.Panel(f, Th.C.panel2, Th.C.border)
    settings:SetHeight(50); settings:SetPoint("TOPLEFT", h, "BOTTOMLEFT", 0, -2); settings:SetPoint("TOPRIGHT", h, "BOTTOMRIGHT", 0, -2)
    settings:Hide(); f.settings = settings
    local sx, sy = 4, -4
    local function sbtn(label, w, fn) local b = Th.Button(settings, label, w, fn, false, 18); b:SetPoint("TOPLEFT", settings, "TOPLEFT", sx, sy); sx = sx + w + 3; return b end
    f.layoutBtn = sbtn(L["Layout"], 54, function() V.SetOpt("layout", V.Opt("layout") == "grouped" and "line" or "grouped") end)
    sbtn(L["Icons"], 44, function() V.SetOpt("icons", not V.Opt("icons")) end)
    sbtn(L["Levels"], 48, function() V.SetOpt("levels", not V.Opt("levels")) end)
    sbtn(L["Bg -"], 36, function() V.SetOpt("opacity", V.Opt("opacity") - 10) end)
    sbtn(L["Bg +"], 36, function() V.SetOpt("opacity", V.Opt("opacity") + 10) end)
    sbtn(L["Text -"], 42, function() V.SetOpt("font", V.Opt("font") - 1) end)
    sbtn(L["Text +"], 42, function() V.SetOpt("font", V.Opt("font") + 1) end)
    sbtn(L["Lock"], 40, function() V.SetOpt("lock", not V.Opt("lock")) end)
    sx, sy = 4, -26
    f.recallBtn = sbtn(L["Up-arrow recall"], 100, function() V.SetOpt("recall", not V.Opt("recall")) end)
    f.clearBtn = sbtn(L["Clear history"], 96, function()
        local H = ns.ChatHistory
        if not H then return end
        if H.ClearConfirm() then f.clearBtn:SetText(L["Clear history"]); V.Redraw()
        else
            f.clearBtn:SetText(L["Click again to delete"])
            local T = _G.C_Timer
            if T and T.After then T.After(10, function() if f.clearBtn then f.clearBtn:SetText(L["Clear history"]) end end) end
        end
    end)
    f.clearBtn.tip = L["Deletes the saved chat history of this character (two clicks)"]

    -- the search row: a line above the messages, the scope, Back (while results are shown) and a status
    local bar = Th.Panel(f, Th.C.panel2, Th.C.border)
    bar:SetHeight(24); bar:Hide(); f.searchBar = bar
    local box = _G.CreateFrame("EditBox", nil, bar)
    box:SetAutoFocus(false); box:SetFontObject("GameFontHighlightSmall"); box:SetHeight(18); box:SetMaxLetters(200)
    box:SetPoint("LEFT", bar, "LEFT", 8, 0); f.searchBox = box
    f.scopeBtn = Th.Button(bar, L["Everywhere"], 74, function()
        f.scope = f.scope == "selected" and "all" or "selected"
        f.scopeBtn:SetText(f.scope == "selected" and L["Selected"] or L["Everywhere"])
    end, false, 18)
    f.scopeBtn:SetPoint("RIGHT", bar, "RIGHT", -4, 0)
    f.backBtn = Th.Button(bar, L["Back"], 44, function() V.LeaveResults() end, false, 18)
    f.backBtn:SetPoint("RIGHT", f.scopeBtn, "LEFT", -4, 0); f.backBtn:Hide()
    f.searchStatus = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.searchStatus:SetPoint("RIGHT", f.backBtn, "LEFT", -6, 0); f.searchStatus:SetTextColor(0.6, 0.63, 0.68)
    box:SetPoint("RIGHT", f.searchStatus, "LEFT", -6, 0)
    box:SetScript("OnEnterPressed", function(self)
        local H = ns.ChatHistory
        local text = self:GetText() or ""
        if text:find("^%s*$") then V.LeaveResults()
        elseif H then H.RunSearch(text, f.scope or "all") end
        self:ClearFocus()
    end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus(); V.CloseSearch() end)

    local list = Th.Panel(f, Th.C.panel, Th.C.border)
    list:SetWidth(142); f.list = list
    list:EnableMouseWheel(true)
    list:SetScript("OnMouseWheel", function(_, d) f.listOffset = math.max(0, (f.listOffset or 0) - d); Cc().dirtyList = true end)

    local comp = Th.Panel(f, Th.C.panel, Th.C.border)
    comp:SetHeight(COMP_H); comp:SetPoint("BOTTOMLEFT", 1, 1); comp:SetPoint("BOTTOMRIGHT", -1, 1)
    f.composer = comp
    f.placeholder = comp:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.placeholder:SetPoint("LEFT", 12, 0); f.placeholder:SetTextColor(0.45, 0.48, 0.55); f.placeholder:SetText(L["Press Enter to chat"])

    local m = _G.CreateFrame("ScrollingMessageFrame", "TorporSimChatMessages", f)
    f.msgs = m
    m:SetFading(false); m:SetMaxLines(V.SHOWN); m:SetJustifyH("LEFT")
    if m.SetIndentedWordWrap then m:SetIndentedWordWrap(true) end
    m:SetHyperlinksEnabled(true)
    m:SetScript("OnHyperlinkClick", V.HyperClick)
    m:SetScript("OnHyperlinkEnter", V.HyperEnter)
    m:SetScript("OnHyperlinkLeave", V.HyperLeave)
    m:EnableMouseWheel(true)
    m:SetScript("OnMouseWheel", function(self, d)
        local step = V.WheelStep(d, pc(_G.IsControlKeyDown), pc(_G.IsShiftKeyDown))
        if step == "up" then for _ = 1, 3 do if self.ScrollUp then self:ScrollUp() end end
        elseif step == "down" then for _ = 1, 3 do if self.ScrollDown then self:ScrollDown() end end
        elseif step == "pageup" and self.PageUp then self:PageUp() elseif step == "pagedown" and self.PageDown then self:PageDown()
        elseif step == "top" and self.ScrollToTop then self:ScrollToTop() elseif step == "bottom" and self.ScrollToBottom then self:ScrollToBottom() end
    end)

    f.jump = Th.Button(f, L["Jump to present"], 110, function() if m.ScrollToBottom then m:ScrollToBottom() end end, true, 18)
    f.jump:SetPoint("BOTTOMRIGHT", comp, "TOPRIGHT", -10, 6); f.jump:SetFrameLevel(m:GetFrameLevel() + 5); f.jump:Hide()
    f.older = Th.Button(f, L["Load older"], 90, function()
        local H, c = ns.ChatHistory, Cc().SelectedConvs()[1]
        if H and c and H.LoadOlder(c) > 0 then V.Redraw() end
    end, false, 18)
    f.older:SetPoint("TOPRIGHT", m, "TOPRIGHT", -8, -2); f.older:SetFrameLevel(m:GetFrameLevel() + 5); f.older:Hide()

    local drawer = Th.Panel(f, Th.C.panel, Th.C.border)
    drawer:SetWidth(140); drawer:SetPoint("TOPLEFT", f, "TOPRIGHT", 2, 0); drawer:SetPoint("BOTTOMLEFT", f, "BOTTOMRIGHT", 2, 0)
    drawer:SetShown(V.Opt("drawer")); f.drawer = drawer

    if f.SetResizable then
        local grip = _G.CreateFrame("Button", nil, f)
        grip:SetSize(14, 14); grip:SetPoint("BOTTOMRIGHT", -1, 1); grip:SetFrameLevel(comp:GetFrameLevel() + 6)
        local gt = Th.Fill(grip, { 1, 1, 1, 0.25 }, "OVERLAY"); gt:SetAllPoints()
        grip:SetScript("OnMouseDown", function() if f.StartSizing and not V.Opt("lock") then f:StartSizing("BOTTOMRIGHT") end end)
        grip:SetScript("OnMouseUp", function() if f.StopMovingOrSizing then f:StopMovingOrSizing() end; V.OnResized(f) end)
        f.grip = grip
    end
    f:SetScript("OnSizeChanged", function() if V.built then pcall(V.OnResized, f) end end)

    applyPos()
    V.ApplyLook()
    f.settingsOpen = false
    V.built = true
    V.Layout()
    f:Hide()
    return f
end

function V.Open()
    local C = Cc()
    if not win then
        local ok, err = pcall(build)
        if not ok then
            if win and win.Hide then pcall(win.Hide, win) end
            win, V.built = nil, nil
            error(err, 0)
        end
    end
    local ok, err = pcall(function()
        win:Show()
        anchorEdit(V.Opt("min") and win.header or win.composer)
        C.dirtyList, C.dirtyView = true, true
        V.RefreshList(); V.Redraw()
    end)
    if not ok then pcall(restoreEdit); pcall(win.Hide, win); error(err, 0) end
    return win
end
function V.Close()
    if not win then return end
    win:Hide()
    restoreEdit()
end
function V.IsShown() return win ~= nil and win:IsShown() end
function V.Window() return win end
function V.ToggleSettings() if win and win:IsShown() then win.settingsOpen = not win.settingsOpen; V.Layout() end end

-- a new line redraws the view (Clear + ScrollToBottom) only while the reader is at the bottom; scrolled up, it waits (the Jump button shows)
function V.OnRecord(c)
    if win and Cc().IsSelected(c.key) then V.waiting = true end
end

local acc = 0
function V.Tick(dt)
    if not (win and win:IsShown()) then return end
    acc = acc + (dt or 0)
    if acc < 0.1 - 1e-6 then return end
    acc = 0
    local C = Cc()
    if V.waiting then
        local m = win.msgs
        if not (m and m.AtBottom) or m:AtBottom() then V.waiting, C.dirtyView = nil, true end
    end
    if C.dirtyList then pcall(V.RefreshList) end
    if C.dirtyView then pcall(V.Redraw) end
    local e = C.EditBox()
    if e and win.placeholder then
        local empty = not e:HasFocus() and (e:GetText() or "") == ""
        win.placeholder:SetShown(empty and not V.Opt("min"))
    end
    if win.cardsOn then
        win.cardAcc = (win.cardAcc or 0) + 0.1
        if win.cardAcc >= 5 then win.cardAcc = 0; local P = ns.LFG and ns.LFG.ChatProvider; if P then pcall(P.Refresh, win.cards) end end -- the ages tick
        win.jump:Hide()
        return
    end
    local m = win.msgs
    if m and m.AtBottom then win.jump:SetShown(not m:AtBottom() and not V.Opt("min")) end
end

return V
