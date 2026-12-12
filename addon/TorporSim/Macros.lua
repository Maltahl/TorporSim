-- TorporSim: smart consumable macros + macro checker (F193; clean-room spec wow-forever-cleanroom/specs/naowh-smart-macros.md).
-- Five account macros of our own, "TS Heal" (healthstone then potions as a cast sequence that resets on leaving combat), "TS Mana",
-- "TS Food" (food, then drink for mana users), "TS Drink" and "TS Bandage" (on yourself), always on the best item of that kind you
-- carry: ladders from MacroData.lua (client data, best first), your level, First Aid rank, the client's usable check (battleground
-- draughts) and never area-locked or "scripted" (Discolored) items unless opted in. Off by default (TorporSimCharDB.macros.on).
-- Every write is out of combat and after the first PLAYER_ENTERING_WORLD (the lookup misses macros before it); triggers only mark
-- dirty and one pass runs on the next frame. EditMacro only when the body differs; we never touch a macro without the "TS " prefix;
-- delete only when the feature is switched off. CreateMacro & co. are legacy globals absent from the 1.60.1 ledger (probe them);
-- without them /tsim macros prints the bodies to copy. The checker reads any macro: bytes against 255, one sentence per line.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local M = {}
ns.Macros = M

M.KINDS = { "heal", "mana", "food", "drink", "bandage" }
M.NAMES = { heal = "TS Heal", mana = "TS Mana", food = "TS Food", drink = "TS Drink", bandage = "TS Bandage" }
M.MAX_STEPS, M.MAX_BYTES, M.ICON, M.MAX_ACCOUNT = 8, 255, 134400, 120
local NO_MANA = { WARRIOR = true, ROGUE = true }

local function call(f, ...) if type(f) ~= "function" then return nil end; local r = { pcall(f, ...) }; if r[1] then return unpack(r, 2, table.maxn(r)) end end
local function secret(v) local f = _G.issecretvalue; return f and f(v) and true or false end
local function combat() return call(_G.InCombatLockdown) and true or false end
local function say(m) pcall(print, "|cffF0B938TorporSim:|r " .. m) end

function M.Settings()
    local c = _G.TorporSimCharDB
    if type(c) ~= "table" then c = {}; _G.TorporSimCharDB = c end
    if type(c.macros) ~= "table" then c.macros = {} end
    local m = c.macros
    if m.conjuredFirst == nil then m.conjuredFirst = true end
    return m
end
-- First Aid rank (nil: unknown -> bandages are kept)
function M.FirstAid()
    local a, b = call(_G.GetProfessions)
    for _, i in ipairs({ a, b, select(3, call(_G.GetProfessions)) }) do
        if i then
            local name, _, rank, _, _, _, line = call(_G.GetProfessionInfo, i)
            if line == 129 or name == "First Aid" then return tonumber(rank) end
        end
    end
end
-- the bags: item id -> {count, smallest stack}
function M.Bags()
    local C, out = _G.C_Container, {}
    if not C then return out end
    for bag = 0, 4 do
        for slot = 1, tonumber(call(C.GetContainerNumSlots, bag)) or 0 do
            local id = call(C.GetContainerItemID, bag, slot)
            if id and not secret(id) then
                local info = call(C.GetContainerItemInfo, bag, slot)
                local n = type(info) == "table" and tonumber(info.stackCount) or 1
                local e = out[id] or { n = 0, min = n }
                e.n, e.min = e.n + n, math.min(e.min, n)
                out[id] = e
            end
        end
    end
    return out
end

local function ctx()
    local lv = call(_G.UnitLevel, "player")
    local _, cls = call(_G.UnitClass, "player")
    local s = M.Settings()
    return { level = (not secret(lv) and tonumber(lv)) or nil, mana = not NO_MANA[cls], firstAid = M.FirstAid(), bags = M.Bags(), s = s }
end
local function eligible(row, c)
    local id, req, _, flags, skill = row[1], row[2], row[3], row[4], row[5]
    if not (c.level and c.bags[id] and req <= c.level) then return false end
    if flags:find("a", 1, true) or (flags:find("s", 1, true) and not c.s.scripted) then return false end
    if skill and c.firstAid and c.firstAid < skill then return false end
    local I = _G.C_Item
    if I and I.IsUsableItem and call(I.IsUsableItem, id) == false then return false end -- battleground-only draughts, out of a battleground
    return true
end
local function data(kind) local D = ns.MacroData; return D and D[kind] or {} end
local function first(kind, c) for _, r in ipairs(data(kind)) do if eligible(r, c) then return r[1] end end end
-- food/drink: amount, conjured bonus (or malus) bigger than any amount, smaller stack on ties
local function best(kind, c)
    local top, ts
    for _, r in ipairs(data(kind)) do
        if eligible(r, c) then
            local sc = r[3] + (r[4]:find("c", 1, true) and (c.s.conjuredFirst and 1e6 or -1e6) or 0)
            if not top or sc > ts or (sc == ts and c.bags[r[1]].min < c.bags[top].min) then top, ts = r[1], sc end
        end
    end
    return top
end
function M.Cap(list) while #list > M.MAX_STEPS do table.remove(list) end; return list end
-- -> item ids, in macro order
function M.Pick(kind, c)
    c = c or ctx()
    if kind == "heal" then
        local seq = {}
        for _, r in ipairs(data("potion")) do if eligible(r, c) then seq[#seq + 1] = r[1] end end
        local st = first("stone", c)
        if st then table.insert(seq, (c.s.potionFirst and #seq > 0) and 2 or 1, st) end
        return M.Cap(seq)
    elseif kind == "mana" then return { first("mana", c) }
    elseif kind == "bandage" then return { first("bandage", c) }
    elseif kind == "food" then
        local f, d = best("food", c), c.mana and best("drink", c) or nil
        return { f, d ~= f and d or nil }
    elseif kind == "drink" then return { c.mana and best("drink", c) or nil } end
    return {}
end
local SCRIPT = { run = true, script = true }
function M.Body(kind, c, plain) -- plain: the ladder alone (no extra lines, no chat warning): for read-only callers (Tools macro.ladder)
    c = c or ctx()
    local ids = M.Pick(kind, c)
    local lines = { "#showtooltip" }
    if kind == "heal" and #ids > 1 then
        local t = {}
        for i, id in ipairs(ids) do t[i] = "item:" .. id end
        lines[2] = "/castsequence reset=combat " .. table.concat(t, ", ")
    else
        for _, id in ipairs(ids) do lines[#lines + 1] = (kind == "bandage" and "/use [@player] item:" or "/use item:") .. id end
    end
    local body = table.concat(lines, "\n")
    local ex = not plain and type(c.s.extra) == "table" and c.s.extra[kind]
    if type(ex) == "string" and ex ~= "" then
        local add, ok = ex:gsub("\\n", "\n"), true
        for l in (add .. "\n"):gmatch("(.-)\n") do local cmd = l:match("^%s*/(%a+)"); if cmd and SCRIPT[cmd:lower()] then ok = false end end
        if ok and #body + 1 + #add <= M.MAX_BYTES then body = body .. "\n" .. add
        else M.warn("extra" .. ex, "the extra lines for " .. M.NAMES[kind] .. " were left out (a script command, or over 255 bytes)") end
    end
    return body, ids
end

M.warned, M.lost = {}, {}
function M.warn(key, msg) if not M.warned[key] then M.warned[key] = 1; say(msg) end end -- once per key a session
local function reqOf(id) for _, k in ipairs({ "potion", "mana", "stone", "bandage", "food", "drink" }) do for _, r in ipairs(data(k)) do if r[1] == id then return r[2] end end end end
-- one pass: write what changed (out of combat, after the world is in)
function M.Sync()
    if not M.world or combat() then return false end
    local s = M.Settings()
    if type(_G.CreateMacro) ~= "function" or type(_G.GetMacroIndexByName) ~= "function" then return false end
    if not s.on then -- account macros: only this character's own switch-off deletes them (an alt with it off never does)
        if not M.wipe then return true end
        for _, k in ipairs(M.KINDS) do local i = call(_G.GetMacroIndexByName, M.NAMES[k]); if (tonumber(i) or 0) > 0 then call(_G.DeleteMacro, M.NAMES[k]) end end
        M.wipe = nil
        M.Arm()
        return true
    end
    local c = ctx()
    for _, k in ipairs(M.KINDS) do
        local name = M.NAMES[k]
        local body, ids = M.Body(k, c)
        local idx = tonumber(call(_G.GetMacroIndexByName, name)) or 0
        if idx > 0 then
            local old = call(_G.GetMacroBody, idx)
            if #ids == 0 and type(old) == "string" then -- nothing carried: keep the item on the bar unless it is now above your level
                local keep = true
                for id in old:gmatch("item:(%d+)") do local r = reqOf(tonumber(id)); if r and c.level and r > c.level then keep = false end end
                if keep then body = old end
            end
            if old ~= body then call(_G.EditMacro, idx, nil, nil, body) end
        elseif not M.lost[name] then
            local n = tonumber((call(_G.GetNumMacros))) or 0
            if n >= (tonumber(_G.MAX_ACCOUNT_MACROS) or M.MAX_ACCOUNT) then
                M.warn("full", "your account macro list is full: free a slot for " .. name)
            else
                call(_G.CreateMacro, name, M.ICON, body, nil)
                if (tonumber(call(_G.GetMacroIndexByName, name)) or 0) == 0 then
                    M.lost[name] = true -- seen on some builds: the lookup misses a fresh macro; never create it again this session
                    M.warn("lost" .. name, name .. " was made but the game cannot find it yet; it is updated after a /reload")
                end
            end
        end
    end
    return true
end
local pending
function M.Dirty()
    if not M.world then return end
    if combat() then pending = true; return end
    if pending == "frame" then return end
    local C = _G.C_Timer
    if C and C.After then pending = "frame"; C.After(0, function() pending = nil; M.Sync() end) else pending = nil; M.Sync() end
end
local EVENTS = { "BAG_UPDATE_DELAYED", "PLAYER_LEVEL_UP", "UPDATE_MACROS", "PLAYER_REGEN_ENABLED", "SKILL_LINES_CHANGED" }
function M.OnEvent(e)
    if e == "PLAYER_ENTERING_WORLD" then
        if M.world then return end
        M.world = true
        M.Arm()
        return M.Dirty()
    end
    if e == "PLAYER_REGEN_ENABLED" then if pending == true then pending = nil; M.Dirty() end; return end
    M.Dirty()
end
-- events only while the feature is on (off: none at all, except the one-time world check and a delete waiting for combat to end)
function M.Arm()
    local f = M.frame
    if not f then return end
    local on = M.Settings().on
    for _, e in ipairs(EVENTS) do if on or (M.wipe and e == "PLAYER_REGEN_ENABLED") then pcall(f.RegisterEvent, f, e) else pcall(f.UnregisterEvent, f, e) end end
end
function M.SetOn(on)
    M.Settings().on = on and true or false
    M.wipe = not on or nil -- a switch-off deletes our five (after combat when in it)
    M.Arm()
    if combat() then pending = true else M.Sync() end -- off: our five are deleted (after combat when in it)
end

---------------------------------------------------------------- the checker
-- conditions the game knows (macro conditionals, Classic-era list); anything else is flagged
local COND = {}
for w in ("actionbar bar bonusbar btn button channeling combat dead equipped worn exists flyable flying form stance group harm help indoors mod modifier mounted outdoors party pet raid resting spec stealth swimming target talent unithasvehicleui vehicleui known nochanneling nocombat nodead noexists noform nostance nogroup noharm nohelp nomod nomodifier nomounted nopet nostealth noswimming notarget"):gmatch("%a+") do COND[w] = true end
local function knownCommands()
    local t = {}
    for k, v in pairs(_G) do if type(k) == "string" and k:find("^SLASH_") and type(v) == "string" then local c = v:match("^/(%S+)"); if c then t[c:lower()] = true end end end
    for _, c in ipairs({ "cast", "use", "castsequence", "castrandom", "say", "s", "yell", "y", "party", "p", "raid", "ra", "guild", "g", "target", "tar", "targetenemy", "assist", "focus", "stopcasting", "stopattack", "startattack", "petattack", "petfollow", "cancelaura", "cancelform", "equip", "equipslot", "click", "run", "script", "dismount", "emote", "e", "whisper", "w", "tell", "t" }) do t[c] = true end
    return t
end
-- "/cast Heal(Rank 3)" -> 3; no rank -> nil (the best rank)
function M.Rank(line) return tonumber(tostring(line or ""):match("%(%s*[Rr]ank%s+(%d+)%s*%)")) end
local SAY = { cast = "Casts %s.", use = "Uses %s.", castsequence = "Casts the next of: %s.", say = "Says \"%s\".", s = "Says \"%s\".", target = "Targets %s.", equip = "Equips %s." }
-- -> {bytes, over, lines = {{kind = "ok"|"warn", text}}}
function M.Check(body, known)
    body = tostring(body or "")
    known = known or knownCommands()
    local out = { bytes = #body, over = #body > M.MAX_BYTES, lines = {} }
    for line in (body .. "\n"):gmatch("(.-)\n") do
        local e
        if line:match("^%s*$") then e = nil
        elseif line:find("^#showtooltip") then e = { kind = "ok", text = "Shows the tooltip of the first spell or item." }
        elseif line:find("^#") then e = { kind = "ok", text = "A note for the game (" .. line:sub(1, 20) .. ")." }
        else
            local cmd, rest = line:match("^%s*/(%S+)%s*(.-)%s*$")
            if not cmd then e = { kind = "warn", text = "Not a command: this line is said in chat." }
            elseif not known[cmd:lower()] then e = { kind = "warn", text = "Unknown command /" .. cmd .. " (an addon that is not loaded?)." }
            else
                local bad
                for cond in rest:gmatch("%[(.-)%]") do
                    for w in cond:gmatch("[^,]+") do
                        w = w:gsub("^%s+", ""):gsub("%s+$", "")
                        local k = w:match("^@") and "@" or w:match("^target=") and "@" or (w:match("^(%a+)") or ""):lower()
                        if k ~= "@" and not COND[k] then bad = w end
                    end
                end
                local what = rest:gsub("%[.-%]%s*", "")
                if bad then e = { kind = "warn", text = "Unknown condition [" .. bad .. "]." }
                else e = { kind = "ok", text = string.format(SAY[cmd:lower()] or ("Runs /" .. cmd .. " %s."), what) } end
            end
        end
        if e then out.lines[#out.lines + 1] = e end
    end
    return out
end
-- /tsim macros [check <name>]: our bodies to copy (no macro API), or the checker on one macro
function M.Command(rest)
    local name = tostring(rest or ""):match("^check%s+(.+)$")
    if name then
        local i = tonumber(call(_G.GetMacroIndexByName, name)) or 0
        local body = i > 0 and call(_G.GetMacroBody, i)
        if not body then return say("no macro named " .. name) end
        local c = M.Check(body)
        say(string.format("%s: %.0f of 255 bytes%s", name, c.bytes, c.over and " - too long" or ""))
        for n, l in ipairs(c.lines) do pcall(print, string.format("  %.0f. %s%s", n, l.kind == "warn" and "|cffFF9F1CCheck:|r " or "", l.text)) end
        return
    end
    for _, k in ipairs(M.KINDS) do pcall(print, M.NAMES[k] .. ": " .. (M.Body(k):gsub("|", "||"):gsub("\n", " | "))) end
end

---------------------------------------------------------------- F184: macro and keybind sync across alts
-- Copy this character's own macros and keybinds into the account list (TorporSimDB.macroSync[guid]), apply them on another alt
-- with a player click: add beside, never over (a macro we find by name+body or body is reused; a key that is bound is never
-- rebound; nothing is deleted or unbound). Our TS smart macros never travel (each character writes its own body). Out of combat only.
M.SYNC_CHARS, M.SYNC_MACROS, M.SYNC_BINDS, M.MAX_MACRO_INDEX = 10, 60, 300, 138
-- bind commands that may travel (shared strings are data: only these shapes, nothing else ever reaches SetBinding)
function M.BindOK(cmd)
    if type(cmd) ~= "string" or #cmd > 60 or cmd:find("[%c|]") then return false end
    if cmd:find("^ACTIONBUTTON%d+$") or cmd:find("^MULTIACTIONBAR%dBUTTON%d+$") or cmd:find("^BONUSACTIONBUTTON%d+$") or cmd:find("^SHAPESHIFTBUTTON%d+$") then return true end
    return cmd:find("^SPELL %S") ~= nil or cmd:find("^MACRO %S") ~= nil or cmd:find("^ITEM %S") ~= nil
end
-- every macro of this character: { { i, name, icon, body } } (account macros 1-120, character macros 121-138)
function M.List()
    local out = {}
    for i = 1, M.MAX_MACRO_INDEX do
        local name, icon, body = call(_G.GetMacroInfo, i)
        if type(name) == "string" then out[#out + 1] = { i = i, name = name, icon = icon, body = type(body) == "string" and body or call(_G.GetMacroBody, i) or "" } end
    end
    return out
end
local function smart(name) return type(name) == "string" and name:sub(1, 3) == "TS " end
-- the macro matcher (also used by ActionSets.lua): name+body, then body alone (a renamed copy is reused, never duplicated);
-- our TS macros by name only. -> index | nil
function M.Find(name, body, list)
    list = list or M.List()
    if smart(name) then for _, m in ipairs(list) do if m.name == name then return m.i end end; return nil end
    for _, m in ipairs(list) do if m.name == name and m.body == body then return m.i end end
    if type(body) == "string" and body ~= "" then for _, m in ipairs(list) do if m.body == body then return m.i end end end
    return nil
end
-- create a character macro with the question-mark icon (a #showtooltip line drives the icon). -> index | nil, "full"|"no macro api"
function M.Make(name, body)
    if type(_G.CreateMacro) ~= "function" then return nil, "no macro api" end
    name = tostring(name):sub(1, 16)
    local i = call(_G.CreateMacro, name, M.ICON, body, true)
    if not tonumber(i) then return nil, "full" end
    return M.Find(name, body) or tonumber(i)
end
-- all whitelisted binds of this character: key -> command
function M.Bindings()
    local out, n = {}, tonumber(call(_G.GetNumBindings)) or 0
    for i = 1, math.min(n, 1200) do
        local cmd, _, k1, k2 = call(_G.GetBinding, i)
        if M.BindOK(cmd) then for _, k in ipairs({ k1 or false, k2 or false }) do if type(k) == "string" and k ~= "" and #k <= 32 then out[k] = cmd end end end
    end
    return out
end
local function syncDB()
    local d = _G.TorporSimDB
    if type(d) ~= "table" then d = {}; _G.TorporSimDB = d end
    if type(d.macroSync) ~= "table" then d.macroSync = {} end
    return d.macroSync
end
local function guid() local g = call(_G.UnitGUID, "player"); return type(g) == "string" and not secret(g) and g or nil end
-- save this character's macros and binds for the other alts (owner-only local SavedVariables, never sent anywhere)
function M.SyncSave()
    if combat() then return nil, "combat" end
    local g = guid()
    if not g then return nil, "no character id" end
    local macros = {}
    for _, m in ipairs(M.List()) do
        if not smart(m.name) and #m.name <= 16 and #m.body <= M.MAX_BYTES and #macros < M.SYNC_MACROS then macros[#macros + 1] = { name = m.name, body = m.body, icon = tonumber(m.icon) or nil } end
    end
    local binds, n = {}, 0
    for k, c in pairs(M.Bindings()) do if n < M.SYNC_BINDS then binds[k] = c; n = n + 1 end end
    local db, name = syncDB(), call(_G.UnitName, "player")
    local _, cls = call(_G.UnitClass, "player")
    db[g] = { name = type(name) == "string" and not secret(name) and name:sub(1, 24) or "?", class = cls, saved = tonumber(call(_G.GetServerTime)) or os.time(), macros = macros, binds = binds }
    local keys = {}
    for k in pairs(db) do keys[#keys + 1] = k end
    table.sort(keys, function(a, b) return (db[a].saved or 0) > (db[b].saved or 0) end)
    for i = M.SYNC_CHARS + 1, #keys do db[keys[i]] = nil end
    return true
end
-- other characters' saved lists: { { guid, name, class, macros = n, binds = n } }, newest first
function M.SyncSources()
    local out, me = {}, guid()
    for g, e in pairs(syncDB()) do
        if g ~= me and type(e) == "table" then
            local nb = 0
            for _ in pairs(e.binds or {}) do nb = nb + 1 end
            out[#out + 1] = { guid = g, name = e.name, class = e.class, macros = #(e.macros or {}), binds = nb, saved = e.saved or 0 }
        end
    end
    table.sort(out, function(a, b) return a.saved > b.saved end)
    return out
end
-- apply one source on a player click: add beside, never over. -> { macrosAdded, macrosFound, macrosFull, bindsAdded, bindsSkipped } | nil, why
function M.SyncApply(from)
    if combat() then return nil, "combat" end
    local e = syncDB()[from]
    if type(e) ~= "table" then return nil, "no such character" end
    local r = { macrosAdded = 0, macrosFound = 0, macrosFull = 0, bindsAdded = 0, bindsSkipped = 0 }
    local list = M.List()
    for _, m in ipairs(e.macros or {}) do
        if type(m) == "table" and type(m.name) == "string" and type(m.body) == "string" and #m.name <= 16 and #m.body <= M.MAX_BYTES then
            if M.Find(m.name, m.body, list) then r.macrosFound = r.macrosFound + 1
            else
                local name = m.name
                for _, x in ipairs(list) do if x.name == name then name = (name:sub(1, 15) .. "2"); break end end -- same name, other body: beside it
                local i = M.Make(name, m.body)
                if i then r.macrosAdded = r.macrosAdded + 1; list = M.List() else r.macrosFull = r.macrosFull + 1 end
            end
        end
    end
    local keys = {}
    for k in pairs(e.binds or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    local have = M.Bindings()
    local per = {}
    for _, c in pairs(have) do per[c] = (per[c] or 0) + 1 end
    for _, k in ipairs(keys) do
        local c = e.binds[k]
        local cur = call(_G.GetBindingAction, k)
        if cur == c then -- already so
        elseif M.BindOK(c) and type(k) == "string" and (cur == nil or cur == "") and (per[c] or 0) < 2 and type(_G.SetBinding) == "function" then
            call(_G.SetBinding, k, c); per[c] = (per[c] or 0) + 1; r.bindsAdded = r.bindsAdded + 1
        else r.bindsSkipped = r.bindsSkipped + 1 end
    end
    if r.bindsAdded > 0 then call(_G.SaveBindings, call(_G.GetCurrentBindingSet) or 1) end
    return r
end

---------------------------------------------------------------- Settings panel rows (under Profiles; no new window)
function M.SettingsRows(f, y)
    local CF = _G.CreateFrame
    local cb = CF("CheckButton", "TorporSimOptSmartMacros", f, "InterfaceOptionsCheckButtonTemplate")
    cb:SetPoint("TOPLEFT", 16, y)
    local t = cb.Text or _G.TorporSimOptSmartMacrosText
    if t then t:SetText("Smart macros: TS Heal, Mana, Food, Drink, Bandage always use your best carried item") end
    cb:SetScript("OnClick", function(self) M.SetOn(self:GetChecked()) end)
    cb:SetScript("OnShow", function(self) self:SetChecked(M.Settings().on and true or false) end)
    cb:SetChecked(M.Settings().on and true or false)
    local prev
    for i, k in ipairs(M.KINDS) do
        local b = CF("Button", "TorporSimMacroPick" .. i, f, "UIPanelButtonTemplate")
        b:SetSize(66, 20); b:SetText(M.NAMES[k]:sub(4))
        if prev then b:SetPoint("LEFT", prev, "RIGHT", 4, 0) else b:SetPoint("TOPLEFT", 40, y - 28) end
        b.tooltipText = "Drag " .. M.NAMES[k] .. " to an action bar (out of combat)"
        b:SetScript("OnClick", function()
            if combat() then return say("not in combat") end
            local idx = tonumber(call(_G.GetMacroIndexByName, M.NAMES[k])) or 0
            if idx == 0 then return say(M.NAMES[k] .. " is not made yet: tick Smart macros first") end
            call(_G.PickupMacro, idx)
        end)
        prev = b
    end
    local n = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); n:SetPoint("TOPLEFT", 40, y - 54); n:SetWidth(330); n:SetJustifyH("LEFT")
    n:SetText("Click a name, then click an action bar slot. /tsim macros check <name> reads any macro line by line.")
    return 76
end

if _G.CreateFrame then
    pcall(function()
        local f = _G.CreateFrame("Frame")
        M.frame = f
        f:RegisterEvent("PLAYER_ENTERING_WORLD")
        f:SetScript("OnEvent", function(_, e, unit) if e ~= "UNIT_LEVEL" or unit == "player" then pcall(M.OnEvent, e) end end)
    end)
end
return M
