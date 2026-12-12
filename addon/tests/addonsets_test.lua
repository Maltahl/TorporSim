-- F334: addon manager inside the game's AddonList (AddonSets.lua). Sets (named groups), search, per-character enable, dependency
-- hints, reload button. Changes apply on reload. Hooks AddonList with HookScript only; ReloadUI only from a secure /reload button.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}
local function eq(a, b, what) assert(a == b, (what or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local ADDONS -- name -> { title, deps, on = {char = bool}, icon }
local calls
local function world()
    ADDONS = {
        { name = "TorporSim", title = "TorporSim", deps = {}, icon = "Interface\\AddOns\\TorporSim\\Media\\torporsim_icon" },
        { name = "Bagnon", title = "Bagnon Bags", deps = { "Bagnon_Core" } },
        { name = "Bagnon_Core", title = "Bagnon Core", deps = {} },
        { name = "DBM", title = "Deadly Boss Mods", deps = {} },
        { name = "Details", title = "Details! Damage Meter", deps = { "Missing_Lib" } },
        { name = "Blizzard_Foo", title = "Blizzard Foo", deps = {} },
    }
    for _, a in ipairs(ADDONS) do a.on = { Torpor = true } end
    ADDONS[4].on = { Torpor = false }
    calls = {}
    local function find(n) for i, a in ipairs(ADDONS) do if a.name == n or i == n then return a, i end end end
    _G.C_AddOns = {
        GetNumAddOns = function() return #ADDONS end,
        GetAddOnInfo = function(k) local a = find(k); if a then return a.name, a.title, "notes", true end end,
        GetAddOnDependencies = function(k) local a = find(k); if a then return unpack(a.deps) end end,
        GetAddOnEnableState = function(k, char) local a = find(k); if a then return a.on[char or "Torpor"] and 2 or 0 end return 0 end,
        EnableAddOn = function(k, char) local a = find(k); calls[#calls + 1] = "on:" .. tostring(a and a.name) .. ":" .. tostring(char); if a then a.on[char or "Torpor"] = true end end,
        DisableAddOn = function(k, char) local a = find(k); calls[#calls + 1] = "off:" .. tostring(a and a.name) .. ":" .. tostring(char); if a then a.on[char or "Torpor"] = false end end,
        GetAddOnMetadata = function(k, f) local a = find(k); if a and f == "IconTexture" then return a.icon end end,
    }
    _G.ReloadUI = function() calls[#calls + 1] = "RELOAD" end
    _G.InCombatLockdown = function() return Mock.combat end
    _G.print = function() end
end
local function frame(name)
    local f = { name = name, hooks = {}, children = {}, shown = false }
    return setmetatable(f, { __index = function(t, k)
        if k == "HookScript" then return function(self, n, fn) table.insert(self.hooks[n] or (function() self.hooks[n] = {}; return self.hooks[n] end)(), fn) end end
        if k == "SetScript" then return function(self, n, fn) if rawget(self, "guard") then error("SetScript on a Blizzard frame") end local t = rawget(self, 'scripts') or {}; self.scripts = t; t[n] = fn end end
        if k == "Show" then return function(self) self.shown = true; for _, fn in ipairs(self.hooks.OnShow or {}) do fn(self) end end end
        if k == "Hide" then return function(self) if rawget(self, "guard") then error("Hide on a Blizzard frame") end self.shown = false end end
        if k == "IsShown" then return function(self) return self.shown end end
        if k == "GetText" then return function(self) return rawget(self, 'text') or "" end end
        if k == "SetText" then return function(self, v) self.text = v end end
        if k == "SetAttribute" then return function(self, a, v) local t = rawget(self, 'attr') or {}; self.attr = t; t[a] = v end end
        if k == "CreateFontString" or k == "CreateTexture" then return function(self) return frame("sub") end end
        return function(self, ...) return self end
    end })
end
local function setup()
    Mock.reset(); world()
    local made = {}
    _G.CreateFrame = function(kind, n, parent, tpl) local f = frame(n); f.kind, f.tpl = kind, tpl; made[#made + 1] = f; return f end
    _G.UIParent = frame("UIParent")
    _G.AddonList = nil
    local ns = Mock.load("Json", "Settings", "Tools", "AddonSets")
    return ns, ns.AddonSets, made
end

function T.test_installed_list_with_deps_and_state()
    local _, A = setup()
    local l = A.Installed()
    eq(#l, 6); eq(l[2].name, "Bagnon"); eq(l[2].deps[1], "Bagnon_Core"); eq(l[1].enabled, true); eq(l[4].enabled, false)
    eq(l[1].icon, "Interface\\AddOns\\TorporSim\\Media\\torporsim_icon", "icon from IconTexture metadata")
end

function T.test_search_name_title_case_insensitive_plain()
    local _, A = setup()
    local r = A.Search("bag")
    eq(#r, 2, "Bagnon and Bagnon_Core"); eq(A.Search("damage")[1].name, "Details", "by title")
    eq(#A.Search(""), 6, "empty = all"); eq(#A.Search("("), 0, "no pattern errors"); eq(#A.Search("%"), 0)
    eq(#A.Search(string.rep("x", 500)), 0, "long query bounded")
end

function T.test_save_and_apply_set_per_character()
    local _, A = setup()
    assert(A.Save("Raid")); -- enabled now: TorporSim, Bagnon, Bagnon_Core, Details, Blizzard_Foo
    ADDONS[4].on.Torpor = true; ADDONS[2].on.Torpor = false
    local res = A.Apply("Raid")
    eq(ADDONS[4].on.Torpor, false, "DBM was off at save time"); eq(ADDONS[2].on.Torpor, true)
    eq(res.ok, true)
    for _, c in ipairs(calls) do assert(c:find(":Torpor$"), "per character: " .. c) end
    eq(ADDONS[1].on.Torpor, true, "TorporSim never disabled")
    eq(ADDONS[6].on.Torpor, true, "Blizzard_ never touched")
end

function T.test_apply_enables_dependencies_and_never_disables_ours()
    local _, A = setup()
    ADDONS[3].on.Torpor = false
    A.sets()["Min"] = { "Bagnon" } -- a set without its dependency and without TorporSim
    local res = A.Apply("Min")
    eq(ADDONS[3].on.Torpor, true, "dependency pulled in"); eq(ADDONS[1].on.Torpor, true, "TorporSim kept")
    eq(res.deps[1], "Bagnon_Core")
    eq(ADDONS[5].on.Torpor, false, "others off")
end

function T.test_pending_changes_until_reload()
    local _, A = setup()
    A.Snapshot(); eq(A.Pending(), 0)
    A.Toggle("DBM", true); eq(A.Pending(), 1); A.Toggle("DBM", false); eq(A.Pending(), 0, "undo = no change")
    A.Toggle("DBM", true); A.Toggle("Details", false); eq(A.Pending(), 2)
end

function T.test_dependency_hints()
    local _, A = setup()
    local h = A.Hints("Details"); eq(h.missing[1], "Missing_Lib")
    ADDONS[3].on.Torpor = false
    h = A.Hints("Bagnon"); eq(h.off[1], "Bagnon_Core"); eq(#h.missing, 0)
    h = A.Hints("Bagnon_Core"); eq(h.neededBy[1], "Bagnon", "enabled dependents listed")
end

function T.test_bounds_and_names()
    local _, A = setup()
    eq(select(2, A.Save("")), "name"); eq(select(2, A.Save(string.rep("a", 80))), nil, "long name cut, not refused")
    for i = 1, 40 do A.Save("s" .. i) end
    local n = 0; for _ in pairs(A.sets()) do n = n + 1 end
    assert(n <= A.MAX_SETS, "sets bounded: " .. n)
    eq(select(2, A.Save("one more")), "full")
    assert(A.Delete("s1")); eq(A.sets()["s1"], nil)
    for i = 1, 400 do ADDONS[#ADDONS + 1] = { name = "X" .. i, title = "X", deps = {}, on = { Torpor = true } } end
    A.Delete("s2"); assert(A.Save("big"))
    assert(#A.sets()["big"] <= A.MAX_PER_SET, "members bounded")
    eq(A.Save("a\nb|cffff0000x"), true)
    for k in pairs(A.sets()) do assert(not k:find("[|\n]"), "name sanitised: " .. k) end
end

function T.test_no_apply_in_combat_and_guarded_api()
    local _, A = setup()
    A.Save("Raid"); Mock.combat = true
    eq(A.Apply("Raid").err, "combat"); eq(#calls, 0)
    Mock.combat = false
    eq(A.Apply("nope").err, "no such set")
    _G.C_AddOns = nil -- API missing (guard): no errors
    eq(#A.Installed(), 0); eq(A.Pending(), 0); assert(A.Hints("x"))
end

function T.test_hooks_addonlist_with_hookscript_only_and_secure_reload()
    local _, A, made = setup()
    local al = frame("AddonList"); al.guard = true; _G.AddonList = al
    A.Attach()
    assert(al.hooks.OnShow and #al.hooks.OnShow == 1, "HookScript OnShow")
    al:Show()
    local reload
    for _, f in ipairs(made) do if f.tpl == "SecureActionButtonTemplate" then reload = f end end
    assert(reload, "secure reload button"); eq(reload.attr.type, "macro"); eq(reload.attr.macrotext, "/reload")
    for _, c in ipairs(calls) do assert(c ~= "RELOAD", "addon code never calls ReloadUI") end
    al:Show(); eq(#al.hooks.OnShow, 1, "attach once")
end

function T.test_no_second_window_and_combat_attach_waits()
    local _, A, made = setup()
    Mock.combat = true
    _G.AddonList = frame("AddonList")
    A.Attach(); _G.AddonList:Show()
    for _, f in ipairs(made) do assert(f.tpl ~= "SecureActionButtonTemplate", "no secure button made in combat") end
    for _, f in ipairs(made) do assert(f.tpl ~= "BasicFrameTemplate" and f.tpl ~= "ButtonFrameTemplate", "not a second window") end
end

function T.test_john_tools_registered_and_validated()
    local ns = setup(); local TL = ns.Tools
    for _, n in ipairs({ "addons.sets", "addons.search", "addons.pending", "addons.apply_set", "addons.save_set", "addons.hints" }) do
        assert(TL.reg[n], n .. " registered")
    end
    eq(TL.reg["addons.apply_set"].kind, "prepare"); eq(TL.reg["addons.save_set"].kind, "prepare"); eq(TL.reg["addons.search"].kind, "read")
    ns.AddonSets.Save("Raid")
    local r = TL.Call("addons.sets", {}); assert(r.ok, tostring(r.err)); 
    r = TL.Call("addons.search", { query = "bag" }); assert(r.ok and r.r.n == 2, "search result")
    ADDONS[4].on.Torpor = true
    r = TL.Call("addons.apply_set", { name = "Raid" }); assert(r.ok, tostring(r.err))
    eq(ADDONS[4].on.Torpor, true, "prepare: nothing changes until the player clicks")
    assert(TL.Click(#TL.Prepared()), "player click")
    eq(ADDONS[4].on.Torpor, false)
    assert(not TL.Call("addons.apply_set", {}).ok, "name required")
    -- nothing personal: results carry addon names and counts only, never the character name
end

function T.test_toggle_without_enable_function_fails_and_row_does_not_flip()
    local _, A = setup()
    _G.C_AddOns.EnableAddOn = nil
    eq(A.Toggle("DBM", true), false, "no EnableAddOn: not done")
    eq(ADDONS[4].on.Torpor, false); eq(A.Pending(), 0)
    eq(A.Toggle("DBM", false), true, "DisableAddOn still there")
    _G.C_AddOns.DisableAddOn = nil
    eq(A.Toggle("DBM", false), false)
end

function T.test_row_button_flips_only_when_toggle_succeeded_and_skips_protected()
    local _, A, made = setup()
    local al = frame("AddonList"); _G.AddonList = al
    A.Attach(); al:Show()
    local row
    for _, f in ipairs(made) do if rawget(f, "x") and rawget(f, "btn") then if f.x.name == "DBM" then row = f end end end
    assert(row, "row for DBM"); local click = row.btn.scripts.OnClick
    _G.C_AddOns.EnableAddOn = nil
    click(); eq(row.x.enabled, false, "not flipped when enabling failed")
    for _, f in ipairs(made) do if rawget(f, "x") and rawget(f, "btn") and f.x.name == "TorporSim" then
        f.btn.scripts.OnClick(); eq(ADDONS[1].on.Torpor, true, "protected row never switched off"); eq(f.x.enabled, true)
    end end
end

function T.test_tools_search_and_hints_do_not_leak_addon_names()
    local ns = setup(); local TL = ns.Tools
    local r = TL.Call("addons.search", { query = "bag" }); assert(r.ok)
    eq(r.r.n, 2); eq(r.r.found, nil, "no names in the tr strip")
    r = TL.Call("addons.hints", { name = "Details" }); assert(r.ok)
    eq(r.r.missing, 1, "count only"); eq(type(r.r.off), "number"); eq(type(r.r.neededBy), "number")
    end

function T.test_prepare_tools_run_nothing_until_click()
    local ns, A = setup(); local TL = ns.Tools
    ADDONS[4].on.Torpor = true
    local r = TL.Call("addons.save_set", { name = "Mine" }); assert(r.ok, tostring(r.err))
    eq(A.sets()["Mine"], nil, "not saved before the click")
    assert(TL.Click(#TL.Prepared())); assert(A.sets()["Mine"], "saved on click")
end

function T.test_set_paging_and_delete_with_confirm()
    local _, A = setup()
    for i = 1, 12 do A.Save(string.format("s%02d", i)) end
    local names, page, pages = A.SetPage(1, 5)
    eq(#names, 5); eq(names[1], "s01"); eq(page, 1); eq(pages, 3)
    names, page = A.SetPage(3, 5); eq(#names, 2); eq(names[1], "s11"); eq(page, 3)
    names, page = A.SetPage(9, 5); eq(page, 3, "clamped")
    eq(A.NextPage(1, 5), 2); eq(A.NextPage(3, 5), 1, "More cycles back to the first")
    eq(A.NextPage(1, 5), 2)
    -- delete needs a second request for the same set
    eq(A.RequestDelete("s03"), "confirm"); assert(A.sets()["s03"], "still there")
    eq(A.RequestDelete("s04"), "confirm", "another set restarts the confirm"); assert(A.sets()["s03"])
    eq(A.RequestDelete("s04"), "deleted"); eq(A.sets()["s04"], nil)
    eq(A.RequestDelete("nope"), nil)
    A.Delete("s01"); A.Delete("s02"); A.Delete("s03")
    for i = 5, 12 do A.Delete(string.format("s%02d", i)) end
    names, page, pages = A.SetPage(1, 5); eq(#names, 0); eq(pages, 1)
    eq(A.NextPage(1, 5), 1)
end

function T.test_source_rules()
    local h = assert(io.open(Mock.addon_dir .. "/AddonSets.lua")); local s = h:read("*a"); h:close()
    assert(not s:find("\226\156\147") and not s:find("\226\137\136") and not s:find("\226\134\146"), "font lacks check/approx/arrow")
    assert(not s:find("COMBAT_LOG", 1, true) and not s:find("CombatLog", 1, true), "no combat log")
    assert(not s:find("%%d"), "%d overflows: use %.0f")
    assert(not s:find("ReloadUI%("), "ReloadUI is not callable from addon code")
    assert(not s:find("AddonList:Hide") and not s:find("AddonList.Hide"), "never Hide the Blizzard frame")
end

return Mock.sandbox(T)
