-- TorporSim: addon manager inside the game's AddonList (F334). Not a second window: a strip that hangs under Blizzard's own
-- AddonList through HookScript (never SetScript, never Hide, never replace a function). It adds
--   * sets: named groups of addons (saved per account, applied to the current character),
--   * search over name and title, with an on/off switch per result (this character only),
--   * dependency hints (missing, switched off, needed by),
--   * a reload button: a secure /reload macro button, because addon code cannot call ReloadUI.
-- Changes made here only take effect after a reload; the strip says how many are pending. Applying a set never disables
-- TorporSim or a Blizzard_ addon and always enables the dependencies of what it enables. Nothing is sent anywhere.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local L = ns.L
local A = {}
ns.AddonSets = A

A.SET_BTNS = 5
A.MAX_SETS, A.MAX_PER_SET, A.MAX_NAME, A.MAX_QUERY, A.ROWS = 20, 200, 24, 40, 6
local function pass(ok, ...) if ok then return ... end end
local function pc(f, ...) if type(f) ~= "function" then return nil end return pass(pcall(f, ...)) end
local function combat() return pc(_G.InCombatLockdown) and true or false end
local function api() return type(_G.C_AddOns) == "table" and _G.C_AddOns or nil end
local function char() return pc(_G.UnitName, "player") end

local function db()
    if type(_G.TorporSimDB) ~= "table" then _G.TorporSimDB = {} end
    local d = _G.TorporSimDB
    if type(d.addonsets) ~= "table" then d.addonsets = {} end
    return d.addonsets
end
function A.sets() return db() end

-- addons the manager never switches off: ours and Blizzard's own
local function protected(name) return name == "TorporSim" or name:find("^TorporSim_") ~= nil or name:find("^Blizzard_") ~= nil end

---------------------------------------------------------------- reading the client
local function enabledNow(a, name)
    local v = pc(a.GetAddOnEnableState, name, char())
    return type(v) == "number" and v > 0
end
-- -> { { name, title, enabled, deps = { name }, icon } } in the client's order
function A.Installed()
    local a, out = api(), {}
    if not a then return out end
    local n = tonumber(pc(a.GetNumAddOns)) or 0
    for i = 1, n do
        local name, title = pc(a.GetAddOnInfo, i)
        if type(name) == "string" and name ~= "" then
            local deps = { pc(a.GetAddOnDependencies, name) }
            local icon = pc(a.GetAddOnMetadata, name, "IconTexture")
            out[#out + 1] = { name = name, title = type(title) == "string" and title or name, enabled = enabledNow(a, name), deps = deps,
                icon = type(icon) == "string" and icon or nil }
        end
    end
    return out
end
local function index() local m = {}; for _, x in ipairs(A.Installed()) do m[x.name] = x end return m end

function A.Search(q)
    q = tostring(q or ""):sub(1, A.MAX_QUERY):lower()
    local out = {}
    for _, x in ipairs(A.Installed()) do
        if q == "" or x.name:lower():find(q, 1, true) or x.title:lower():find(q, 1, true) then out[#out + 1] = x end
    end
    return out
end

function A.Hints(name)
    local h, m = { missing = {}, off = {}, neededBy = {} }, index()
    local x = m[name]
    if x then
        for _, d in ipairs(x.deps) do
            if not m[d] then h.missing[#h.missing + 1] = d elseif not m[d].enabled then h.off[#h.off + 1] = d end
        end
    end
    for _, y in pairs(m) do
        if y.enabled and y.name ~= name then
            for _, d in ipairs(y.deps) do if d == name then h.neededBy[#h.neededBy + 1] = y.name end end
        end
    end
    table.sort(h.neededBy)
    return h
end

---------------------------------------------------------------- changes apply on reload
local snap
function A.Snapshot()
    snap = {}
    for _, x in ipairs(A.Installed()) do snap[x.name] = x.enabled end
end
function A.Pending()
    if not api() then return 0 end
    if not snap then A.Snapshot() end
    local n = 0
    for _, x in ipairs(A.Installed()) do if snap[x.name] ~= nil and snap[x.name] ~= x.enabled then n = n + 1 end end
    return n
end
function A.Toggle(name, on)
    local a = api()
    if not a or combat() or type(name) ~= "string" then return false end
    if not snap then A.Snapshot() end
    local f
    if on then f = a.EnableAddOn else f = a.DisableAddOn end
    if type(f) ~= "function" then return false end
    return pcall(f, name, char()) and true or false
end

---------------------------------------------------------------- sets
local function cleanName(n)
    n = tostring(n or ""):gsub("[%c|]", " "):gsub("^%s+", ""):gsub("%s+$", "")
    return n:sub(1, A.MAX_NAME)
end
function A.Save(name)
    name = cleanName(name)
    if name == "" then return nil, "name" end
    local s = db()
    local count = 0
    for _ in pairs(s) do count = count + 1 end
    if not s[name] and count >= A.MAX_SETS then return nil, "full" end
    local members = {}
    for _, x in ipairs(A.Installed()) do
        if x.enabled and not protected(x.name) and #members < A.MAX_PER_SET then members[#members + 1] = x.name end
    end
    s[name] = members
    return true
end
function A.Delete(name) local s = db(); if s[name] == nil then return false end s[name] = nil; return true end
function A.Names()
    local t = {}
    for k in pairs(db()) do t[#t + 1] = k end
    table.sort(t)
    return t
end
-- -> names on page `page` (clamped), the page used, the page count
function A.SetPage(page, per)
    local names = A.Names()
    local pages = math.max(1, math.ceil(#names / per))
    page = math.min(math.max(1, tonumber(page) or 1), pages)
    local out = {}
    for i = (page - 1) * per + 1, math.min(#names, page * per) do out[#out + 1] = names[i] end
    return out, page, pages
end
function A.NextPage(page, per)
    local _, p, pages = A.SetPage(page, per)
    return p % pages + 1
end
-- delete needs the same request twice in a row: -> "confirm" | "deleted" | nil (no such set)
local askDelete
function A.RequestDelete(name)
    if db()[name] == nil then askDelete = nil; return nil end
    if askDelete ~= name then askDelete = name; return "confirm" end
    askDelete = nil
    A.Delete(name)
    return "deleted"
end
function A.CancelDelete() askDelete = nil end

-- -> { ok, on, off, deps = { name } } | { err }; only flips the enable flags, the player reloads
function A.Apply(name)
    if combat() then return { err = "combat" } end
    local members = db()[name]
    if type(members) ~= "table" then return { err = "no such set" } end
    if not api() then return { err = "no addon api" } end
    local m = index()
    local want, deps = {}, {}
    for _, n in ipairs(members) do if m[n] then want[n] = true end end
    local queue = {}
    for n in pairs(want) do queue[#queue + 1] = n end
    table.sort(queue)
    local qi = 1
    while queue[qi] do -- dependencies of what we enable come along (closure, bounded by the number of addons)
        for _, d in ipairs(m[queue[qi]].deps) do
            if m[d] and not want[d] then want[d] = true; deps[#deps + 1] = d; queue[#queue + 1] = d end
        end
        qi = qi + 1
    end
    table.sort(deps)
    local res = { ok = true, on = 0, off = 0, deps = deps }
    for _, x in ipairs(A.Installed()) do
        if not protected(x.name) then
            if want[x.name] and not x.enabled then A.Toggle(x.name, true); res.on = res.on + 1
            elseif not want[x.name] and x.enabled then A.Toggle(x.name, false); res.off = res.off + 1 end
        end
    end
    return res
end

---------------------------------------------------------------- the strip under AddonList
local ui = { rows = {} }
local function color(on) return on and "|cff55dd55" or "|cff999999" end

local function hintText(x)
    local h = A.Hints(x.name)
    local t = {}
    if #h.missing > 0 then t[#t + 1] = L["missing: "] .. table.concat(h.missing, ", ") end
    if #h.off > 0 then t[#t + 1] = L["needs (off): "] .. table.concat(h.off, ", ") end
    if x.enabled and #h.neededBy > 0 then t[#t + 1] = L["needed by: "] .. table.concat(h.neededBy, ", ") end
    return table.concat(t, "  ")
end

function A.Refresh()
    if not ui.panel then return end
    local list = A.Search(ui.box and ui.box:GetText() or "")
    for i, r in ipairs(ui.rows) do
        local x = list[i]
        if x then
            r.x = x
            r.icon:SetTexture(x.icon or "Interface\\Icons\\INV_Misc_QuestionMark")
            r.label:SetText(color(x.enabled) .. x.title .. "|r  " .. (hintText(x)))
            r.btn:SetText(x.enabled and L["On"] or L["Off"])
            r:Show()
        else r.x = nil; r:Hide() end
    end
    local n = A.Pending()
    ui.pending:SetText(n > 0 and string.format(L["%.0f changes: reload to apply"], n) or "")
    local names, page, pages = A.SetPage(ui.page, A.SET_BTNS)
    ui.page = page
    for i, b in ipairs(ui.setBtns) do
        local nm = names[i]
        b.set = nm
        if nm then b:SetText(nm); b:Show() else b:Hide() end
    end
    if ui.more then
        ui.more:SetText(string.format(L["More %.0f/%.0f"], page, pages))
        if pages > 1 then ui.more:Show() else ui.more:Hide() end
    end
end

local function build()
    local al = _G.AddonList
    local CF = _G.CreateFrame
    local p = CF("Frame", nil, al)
    p:SetPoint("TOPLEFT", al, "BOTTOMLEFT", 0, -2); p:SetPoint("TOPRIGHT", al, "BOTTOMRIGHT", 0, -2); p:SetHeight(30 + A.ROWS * 20 + 24)
    local box = CF("EditBox", nil, p, "InputBoxTemplate")
    ui.box = box
    box:SetSize(150, 20); box:SetPoint("TOPLEFT", 12, -4); box:SetAutoFocus(false); box:SetMaxLetters(A.MAX_QUERY)
    box:SetScript("OnTextChanged", function() A.Refresh() end)
    box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    local save = CF("Button", nil, p, "UIPanelButtonTemplate")
    save:SetSize(70, 20); save:SetPoint("LEFT", box, "RIGHT", 6, 0); save:SetText(L["Save set"])
    save:SetScript("OnClick", function()
        local ok, why = A.Save(box:GetText())
        if not ok then pc(print, "|cffF0B938TorporSim:|r " .. (why == "full" and L["Too many sets: delete one first."] or L["Type a set name in the box first."])) end
        A.Refresh()
    end)
    ui.setBtns = {}
    for i = 1, A.SET_BTNS do
        local b = CF("Button", nil, p, "UIPanelButtonTemplate")
        b:SetSize(80, 20); b:SetPoint("TOPLEFT", 12 + (i - 1) * 84, -28)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetScript("OnClick", function(self, button)
            if not self.set then return end
            if button == "RightButton" or (type(_G.IsShiftKeyDown) == "function" and _G.IsShiftKeyDown()) then
                local st = A.RequestDelete(self.set)
                if st == "confirm" then pc(print, "|cffF0B938TorporSim:|r " .. string.format(L["Delete set %s? Right-click it again to confirm."], self.set)) end
                A.Refresh()
                return
            end
            A.CancelDelete()
            local r = A.Apply(self.set)
            if r.err then pc(print, "|cffF0B938TorporSim:|r " .. r.err) end
            A.Refresh()
        end)
        ui.setBtns[i] = b
    end
    local more = CF("Button", nil, p, "UIPanelButtonTemplate")
    more:SetSize(70, 20); more:SetPoint("TOPLEFT", 12 + A.SET_BTNS * 84, -28)
    more:SetScript("OnClick", function() A.CancelDelete(); ui.page = A.NextPage(ui.page, A.SET_BTNS); A.Refresh() end)
    ui.more = more
    for i = 1, A.ROWS do
        local r = CF("Frame", nil, p)
        r:SetSize(380, 18); r:SetPoint("TOPLEFT", 12, -52 - (i - 1) * 20)
        r.icon = r:CreateTexture(nil, "ARTWORK"); r.icon:SetSize(16, 16); r.icon:SetPoint("LEFT")
        r.label = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.label:SetPoint("LEFT", r.icon, "RIGHT", 4, 0)
        r.btn = CF("Button", nil, r, "UIPanelButtonTemplate"); r.btn:SetSize(40, 18); r.btn:SetPoint("RIGHT")
        r.btn:SetScript("OnClick", function()
            if not r.x or protected(r.x.name) then return end
            if A.Toggle(r.x.name, not r.x.enabled) then r.x.enabled = not r.x.enabled end
            A.Refresh()
        end)
        ui.rows[i] = r
    end
    ui.pending = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); ui.pending:SetPoint("BOTTOMLEFT", 12, 6)
    -- ReloadUI is not callable from addon code: a secure macro button does it from the player's click (made out of combat only)
    local rl = CF("Button", nil, p, "SecureActionButtonTemplate")
    rl:SetSize(90, 20); rl:SetPoint("BOTTOMRIGHT", -8, 4)
    rl:SetAttribute("type", "macro"); rl:SetAttribute("macrotext", "/reload"); rl:RegisterForClicks("AnyUp")
    local fs = rl:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); fs:SetPoint("CENTER"); fs:SetText(L["Reload UI"])
    ui.reload = rl
    ui.panel = p
end

function A.Attach()
    if ui.hooked then return true end
    local al = _G.AddonList
    if type(al) ~= "table" or type(al.HookScript) ~= "function" then return false end
    ui.hooked = true
    al:HookScript("OnShow", function()
        pcall(function()
            if combat() then return end -- the secure reload button is made out of combat; the next open builds it
            if not ui.panel then build() end
            A.Snapshot_once()
            A.Refresh()
        end)
    end)
    return true
end
function A.Snapshot_once() if not snap then A.Snapshot() end end

local ev = _G.CreateFrame and _G.CreateFrame("Frame")
if ev then
    ev:RegisterEvent("PLAYER_LOGIN"); ev:RegisterEvent("ADDON_LOADED")
    ev:SetScript("OnEvent", function(_, e)
        if e == "PLAYER_LOGIN" then A.Snapshot() end -- what the client loaded this session
        if not ui.hooked then A.Attach() end
        if ui.hooked and e == "ADDON_LOADED" then ev:UnregisterEvent("ADDON_LOADED") end
    end)
end

---------------------------------------------------------------- John tools: names and counts only, never a character name
local TL = ns.Tools
if TL and TL.Register then
    TL.Register("addons.sets", { kind = "read", desc = "The saved addon sets (names) and how many addon changes wait for a reload",
        returns = "{ sets = { name }, pending }", run = function() return { sets = A.Names(), pending = A.Pending() } end })
    TL.Register("addons.search", { kind = "read", desc = "How many installed addons match a name or title (count only, no names)", args = { query = { type = "string", req = true, max = A.MAX_QUERY } },
        returns = "{ n }", run = function(a) return { n = #A.Search(a.query) } end })
    TL.Register("addons.hints", { kind = "read", desc = "Dependency hint counts of one addon: missing, switched off, needed by (no names)", args = { name = { type = "string", req = true, max = 64 } },
        returns = "{ missing, off, neededBy } (counts)", run = function(a)
            local h = A.Hints(a.name)
            return { missing = #h.missing, off = #h.off, neededBy = #h.neededBy }
        end })
    TL.Register("addons.pending", { kind = "read", desc = "How many addon enable changes wait for a reload", returns = "{ pending }",
        run = function() return { pending = A.Pending() } end })
    TL.Register("addons.save_set", { kind = "prepare", desc = "Prepare a button that saves the addons enabled on this character as a named set", args = { name = { type = "string", req = true, max = A.MAX_NAME } },
        returns = "{ prepared = label }", run = function(a)
            local nm = cleanName(a.name)
            if nm == "" then return nil end
            return { label = L["Save addon set"] .. " " .. nm, click = function() A.Save(nm); A.Refresh() end }
        end })
    TL.Register("addons.apply_set", { kind = "prepare", desc = "Prepare a button that switches this character's addons to a saved set; takes effect on reload, which the player clicks",
        args = { name = { type = "string", req = true, max = A.MAX_NAME } }, returns = "{ prepared = label }", run = function(a)
            local nm = cleanName(a.name)
            return { label = L["Apply addon set"] .. " " .. nm, click = function() A.Apply(nm); A.Refresh() end }
        end })
end
