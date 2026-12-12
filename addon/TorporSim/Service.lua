-- TorporSim: the service desk queue (F086). Guild chat asks for portals, mage food/water and enchants become a short queue in
-- Guild > Chat; the head of the queue has ONE button and each click does ONE action (invite for a portal, whisper for the rest),
-- because invites are protected actions. Locked in combat. Only guild members' lines are ever read (live guild chat), nothing is
-- sent anywhere and nothing is stored: the queue lives in this session only. John may read it, skip, clear, or prepare the button.
-- Lua 5.1 only; every client call under pcall.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local S = { q = {} }
ns.Service = S
S.TTL, S.CAP = 600, 20 -- an ask goes stale after 10 minutes; at most 20 waiting

local ICONS = {
    portal = "Interface\\Icons\\Spell_Arcane_PortalOrgrimmar",
    food = "Interface\\Icons\\INV_Misc_Food_73CinnamonRoll",
    water = "Interface\\Icons\\INV_Drink_18",
    enchant = "Interface\\Icons\\Trade_Engraving",
}
function S.Icon(kind) return ICONS[kind] end
local NAMES = { portal = "Portal", food = "Food", water = "Water", enchant = "Enchant" }

local function inCombat() local f = _G.InCombatLockdown; return type(f) == "function" and f() and true or false end
local function now() return (_G.time or os.time)() end
local function short(n) n = type(n) == "string" and n or ""; return (n:gsub("%-.*$", "")) end

local PLACES = { "orgrimmar", "stormwind", "ironforge", "darnassus", "undercity", "thunder bluff", "exodar", "silvermoon", "shattrath",
    "dalaran", "stonard", "theramore", "booty bay" }
local function cap(s) return (s:gsub("(%a)(%a*)", function(a, b) return a:upper() .. b end)) end

local CUES = { " need ", " needs ", " anyone ", " anybody ", " any1 ", " any ", " someone ", " somebody ", " lfm ", " lf ", " can ", " could ",
    " pls ", " plz ", " please ", " wtb ", " looking for ", " want ", " wanna " }

-- text -> { kind =, what = } | nil. Words are our own; whole-word, lowercase.
function S.Parse(text)
    if type(text) ~= "string" then return nil end
    local s = " " .. text:lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[%p]", " ") .. " "
    -- the Dark Portal (a place) and warlock "summons available" group posts are not requests
    if s:find(" dark portal ", 1, true) or s:find(" summons? available ", 1) or s:find(" summon available ", 1, true) then return nil end
    -- a request has a cue word ("need", "anyone", "lfm", "can", "pls", "wtb" ...); plain talk about portals or food is not one
    local cued = false
    for _, c in ipairs(CUES) do if s:find(c, 1, true) then cued = true; break end end
    if not cued then return nil end
    if s:find(" portals? ") or s:find(" port to ") or s:find(" port ") and s:find(" mage ") then
        local what
        for _, p in ipairs(PLACES) do if s:find(" " .. p .. " ", 1, true) then what = cap(p); break end end
        if not what then
            for _, p in ipairs({ { "org", "Orgrimmar" }, { "sw", "Stormwind" }, { "uc", "Undercity" }, { "shatt", "Shattrath" }, { "tb", "Thunder Bluff" } }) do
                if s:find(" " .. p[1] .. " ", 1, true) or (p[1] == "shatt" and s:find(" shatt")) then what = p[2]; break end
            end
        end
        return { kind = "portal", what = what or "?" }
    end
    if s:find(" enchants? ") or s:find(" enchanters? ") or s:find(" enchanting ") then return { kind = "enchant", what = "" } end
    if s:find(" water ") or (s:find(" drinks? ") and (s:find(" mage ") or s:find(" conjured "))) then return { kind = "water", what = "" } end
    if s:find(" food ") or s:find(" conjured ") or s:find(" biscuits? ") then return { kind = "food", what = "" } end
    return nil
end

local function prune(t)
    t = t or now()
    local out = {}
    for _, e in ipairs(S.q) do if t - e.t <= S.TTL then out[#out + 1] = e end end
    S.q = out
end

local function isSelf(name)
    local f = _G.UnitFullName
    local me, realm
    if type(f) == "function" then local ok, a, b = pcall(f, "player"); if ok then me, realm = a, b end end
    if type(me) ~= "string" or me == "" then local g = _G.UnitName; if type(g) == "function" then local ok, a = pcall(g, "player"); if ok then me = a end end end
    if type(me) ~= "string" or me == "" then return false end
    if not name:find("-", 1, true) then return name == me end
    return name == me or (type(realm) == "string" and realm ~= "" and name == me .. "-" .. realm)
end

-- a live guild line: -> true when queued. One entry per player (the newest ask replaces the old one).
function S.Offer(name, text, t)
    local r = S.Parse(text)
    local n = short(name)
    if not r or n == "" or isSelf(name) then return false end
    t = t or now()
    prune(t)
    for i, e in ipairs(S.q) do if e.full == name then table.remove(S.q, i); break end end -- keyed on the full Name-Realm
    S.q[#S.q + 1] = { name = n, full = name, kind = r.kind, what = r.what, t = t }
    while #S.q > S.CAP do table.remove(S.q, 1) end
    if S.changed then S.changed() end
    return true
end

function S.List(t) prune(t); return S.q end
function S.Clear() S.q = {}; if S.changed then S.changed() end end
function S.Skip()
    if #S.q == 0 then return false end
    table.remove(S.q, 1)
    if S.changed then S.changed() end
    return true
end

function S.Head(t) prune(t); return S.q[1] end
function S.Verb(e) return e and (e.kind == "portal" and "Invite" or "Whisper") or nil end
function S.NextLabel(t)
    local e = S.Head(t)
    return e and (S.Verb(e) .. " " .. e.name) or nil
end

-- what a label was built for: the entry's full name and its time. Act(t, how, token) refuses unless the head is still that entry.
function S.Token(t)
    local e = S.Head(t)
    return e and { full = e.full, t = e.t, kind = e.kind } or nil
end

-- ONE action for the head of the queue; the caller is one hardware click. how = "Invite" | "Whisper" (default: by kind).
-- token: the entry the player saw on the button (optional). -> true | nil, why; a failed call keeps the entry.
function S.Act(t, how, token)
    if inCombat() then return nil, "in combat" end
    local e = S.Head(t)
    if not e then return nil, "queue is empty" end
    if token and (token.full ~= e.full or token.t ~= e.t) then return nil, "queue changed" end
    how = how or S.Verb(e)
    local ok, err
    if how == "Invite" then
        local f = (_G.C_PartyInfo and _G.C_PartyInfo.InviteUnit) or _G.InviteUnit
        if type(f) ~= "function" then return nil, "no invite on this client" end
        ok, err = pcall(f, e.full)
    else
        if type(_G.ChatFrame_SendTell) ~= "function" then return nil, "no whisper on this client" end
        ok, err = pcall(_G.ChatFrame_SendTell, e.full)
    end
    if not ok then return nil, tostring(err) end
    table.remove(S.q, 1)
    if S.changed then S.changed() end
    return true
end

function S.Line(e)
    return string.format("%s %s%s", e.name, NAMES[e.kind] or e.kind, e.what ~= "" and (" " .. e.what) or "")
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("service.queue", { kind = "read", desc = "The guild service desk queue: who asks for a portal, food, water or an enchant",
        returns = "string: 'Name Kind Place; ...' (oldest first)",
        run = function()
            local out = {}
            for _, e in ipairs(S.List()) do out[#out + 1] = S.Line(e) end
            return #out > 0 and table.concat(out, "; ") or "empty"
        end })
    Tools.Register("service.skip", { kind = "action", desc = "Drop the first ask from the service desk queue", run = function() return S.Skip() end })
    Tools.Register("service.clear", { kind = "action", desc = "Empty the service desk queue", run = function() S.Clear(); return true end })
    -- both prepare tools set the button to the head's own kind (invite for a portal, whisper otherwise) and are bound to that entry
    local function prepare(desc, name)
        Tools.Register(name, { kind = "prepare", desc = desc, returns = "{ prepared = label }",
            run = function()
                local e, tok = S.Head(), S.Token()
                if not e then error("queue is empty", 0) end
                local how = S.Verb(e)
                return { label = how .. " " .. e.name, click = function()
                    local ok, err = S.Act(nil, how, tok)
                    if not ok then error(err or "failed", 0) end
                end }
            end })
    end
    prepare("Prepare a button for the first player in the service desk queue (invite for a portal ask, whisper otherwise)", "service.invite_next")
    prepare("Prepare a button that whispers or invites the first player in the service desk queue, by what they asked", "service.whisper_next")
end

---------------------------------------------------------------- the strip in Guild > Chat (no new window)
-- GuildChat.lua calls S.Build(parent, anchorBelow) once and S.Refresh() when the queue or the page changes.
function S.Build(pane)
    local T = ns.Theme
    if not (T and pane) then return end
    local v = {}
    S.view = v
    v.icon = pane:CreateTexture(nil, "ARTWORK"); v.icon:SetSize(18, 18)
    v.text = T.Text(pane, "", T.C.text)
    v.act = T.Button(pane, "", 150, function() S.Act(nil, nil, v.token) end, false, 18)
    v.skip = T.Button(pane, "Skip", 44, function() S.Skip() end, false, 18)
    S.changed = function() S.Refresh() end
    return v
end

function S.Refresh()
    local v = S.view
    if not v then return end
    local e = S.Head()
    if not e then v.token = nil; v.icon:Hide(); v.text:SetText("|cff808080Service desk: no asks right now|r"); v.act:Hide(); v.skip:Hide(); return end
    v.token = S.Token() -- the button acts on exactly this entry
    v.icon:SetTexture(S.Icon(e.kind)); v.icon:Show()
    v.text:SetText(string.format("%s (%d waiting)", S.Line(e), #S.q))
    v.act:SetText(S.NextLabel()); v.act:Show(); v.skip:Show()
    if v.act.SetEnabled then v.act:SetEnabled(not inCombat()) end
end

-- combat start/end and the clock (an ask going stale) also change the strip, not only a queue change
function S.OnEvent(e) if e == "PLAYER_REGEN_DISABLED" or e == "PLAYER_REGEN_ENABLED" then S.Refresh() end end
local acc = 0
function S.Tick(dt)
    acc = acc + (tonumber(dt) or 0)
    if acc < 1 then return end
    acc = 0
    if S.view then S.Refresh() end
end
local ef = _G.CreateFrame and _G.CreateFrame("Frame")
if ef then
    for _, e in ipairs({ "PLAYER_REGEN_DISABLED", "PLAYER_REGEN_ENABLED" }) do pcall(ef.RegisterEvent, ef, e) end
    pcall(ef.SetScript, ef, "OnEvent", function(_, e) pcall(S.OnEvent, e) end)
    pcall(ef.SetScript, ef, "OnUpdate", function(_, dt) pcall(S.Tick, dt) end)
end
return S
