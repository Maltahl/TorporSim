-- F335 CVar browser (CVars.lua): search, edit, reset to default, favourites, secure/read-only shown read-only.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local store, setCalls
local function setup(o)
    o = o or {}
    Mock.reset()
    Mock.combat = o.combat or false
    _G.InCombatLockdown = function() return Mock.combat end
    -- name -> { value, default, secure, ro }
    store = o.store or {
        SpellQueueWindow = { "400", "400" }, maxFPS = { "60", "0" }, Sound_MasterVolume = { "0.500000", "1.0" },
        graphicsQuality = { "3", "3", false, true }, secureThing = { "1", "1", true }, gxMonitor = { "0", "0" }, nameplateMotion = { "0", "0.08" },
    }
    setCalls = {}
    _G.ConsoleGetAllCommands = function()
        local out = {}
        for k in pairs(store) do out[#out + 1] = { command = k, commandType = 0, help = "help " .. k } end
        out[#out + 1] = { command = "reloadui", commandType = 1 }
        return out
    end
    _G.C_CVar = {
        GetCVar = function(k) local s = store[k]; return s and s[1] end,
        GetCVarDefault = function(k) local s = store[k]; return s and s[2] end,
        GetCVarInfo = function(k) local s = store[k]; if not s then return nil end return s[1], s[2], false, false, false, s[3] and true or false, s[4] and true or false end,
        SetCVar = function(k, v)
            local s = store[k]
            if not s or s[3] or s[4] then error("RequiresNonSecureCVar") end
            setCalls[#setCalls + 1] = { k, v }; s[1] = tostring(v); return true
        end,
    }
    local ns = Mock.load("Json", "Settings", "Tools", "CVars")
    return ns, ns.CVars
end

function T.test_search_lists_cvars_only_and_filters()
    local _, C = setup()
    local all = C.Search("")
    local names = {}
    for _, r in ipairs(all) do names[r.name] = r end
    assert(names.maxFPS and names.SpellQueueWindow and not names.reloadui, "commands are not CVars")
    local hit = C.Search("queue")
    assert(#hit == 1 and hit[1].name == "SpellQueueWindow", "case-insensitive substring search")
end

function T.test_machine_cvars_hidden()
    local _, C = setup()
    for _, r in ipairs(C.Search("")) do assert(r.name ~= "gxMonitor", "machine CVars never listed") end
end

function T.test_info_flags_secure_and_readonly()
    local _, C = setup()
    assert(C.Info("secureThing").locked and C.Info("graphicsQuality").locked)
    assert(not C.Info("maxFPS").locked)
    assert(C.Info("maxFPS").modified and not C.Info("SpellQueueWindow").modified)
end

function T.test_numeric_default_compare()
    local _, C = setup()
    assert(not C.Info("Sound_MasterVolume").modified == false, "0.5 differs from 1.0")
    store.Sound_MasterVolume = { "1.000000", "1.0" }
    assert(not C.Info("Sound_MasterVolume").modified, "'1.000000' equals '1.0'")
end

function T.test_set_edit_and_validation()
    local _, C = setup()
    assert(C.Set("maxFPS", "144") == true and store.maxFPS[1] == "144")
    local ok, why = C.Set("maxFPS", "a|b"); assert(not ok and why)
    ok = C.Set("maxFPS", string.rep("x", 256)); assert(not ok)
    ok = C.Set("bad name", "1"); assert(not ok)
    ok = C.Set("nosuch", "1"); assert(not ok)
    assert(#setCalls == 1)
end

function T.test_set_refuses_secure_readonly_and_combat()
    local _, C = setup()
    local ok, why = C.Set("secureThing", "0"); assert(not ok and why:find("read"))
    ok = C.Set("graphicsQuality", "1"); assert(not ok)
    Mock.combat = true
    ok, why = C.Set("maxFPS", "30"); assert(not ok and why:find("combat"))
    ok = C.Reset("maxFPS"); assert(not ok)
    assert(#setCalls == 0, "no write attempted")
end

function T.test_reset_to_default()
    local _, C = setup()
    assert(C.Reset("maxFPS") == true and store.maxFPS[1] == "0")
    assert(not C.Reset("SpellQueueWindow"), "already default: nothing to do")
end

function T.test_favourites_toggle_capped_and_sorted_first()
    local ns, C = setup()
    assert(C.ToggleFav("maxFPS") == true and C.IsFav("maxFPS"))
    assert(C.Search("")[1].name == "maxFPS", "favourites first")
    assert(C.ToggleFav("maxFPS") == false and not C.IsFav("maxFPS"))
    assert(not C.ToggleFav("nosuch"))
    local d = _G.TorporSimDB
    for i = 1, C.FAV_MAX + 5 do store["c" .. i] = { "1", "1" }; C.ToggleFav("c" .. i) end
    local n = 0; for _ in pairs(d.cvarFav) do n = n + 1 end
    assert(n <= C.FAV_MAX)
end

function T.test_cvars_john_tools_registered_and_safe()
    local ns = setup()
    for _, n in ipairs({ "cvars.search", "cvars.info", "cvars.reset", "cvars.favourite" }) do assert(ns.Tools.reg[n], n) end
    assert(ns.Tools.reg["cvars.search"].kind == "read" and ns.Tools.reg["cvars.reset"].kind == "action")
    assert(not ns.Tools.reg["cvars.set"], "John never writes arbitrary values")
    local r = ns.Tools.reg["cvars.search"].run({ q = "fps" })
    assert(r[1] == "maxFPS" or (type(r[1]) == "table" and r[1].name == "maxFPS"))
end

function T.test_settings_row_and_panel_build_without_error()
    local ns, C = setup()
    local made = {}
    local frame = setmetatable({}, { __index = function(t, k) return function(s) return s end end })
    _G.CreateFrame = function(_, name) made[#made + 1] = name; return frame end
    _G.UIParent = frame
    assert(C.SettingsRows(frame, -10) == 30)
    C.Toggle()
    assert(#made > 3, "panel built")
end

function T.test_refused_write_returns_false_not_success()
    local _, C = setup()
    _G.C_CVar.SetCVar = function() return false end
    local ok = C.Set("maxFPS", "144"); assert(not ok, "SetCVar returning false is a refusal")
    assert(not C.Reset("maxFPS"))
    local ns = _G.TorporSim
    assert(ns.Tools.reg["cvars.reset"].run({ name = "maxFPS" }) == false)
end

function T.test_machine_names_never_reach_john_or_favourites()
    local ns, C = setup()
    assert(ns.Tools.reg["cvars.info"].run({ name = "gxMonitor" }) == false)
    assert(ns.Tools.reg["cvars.reset"].run({ name = "gxMonitor" }) == false)
    for _, n in ipairs({ "lastRealmName", "savedAccountName", "bnetRegion", "lastCharacterIndex", "gameLocale", "Sound_OutputDriverIndex" }) do
        assert(C.IsMachine(n), n)
    end
    store.gxMonitor = { "1", "0" }
    assert(not C.ToggleFav("gxMonitor"), "machine CVars cannot be pinned")
    assert(not C.Set("maxFPS", ""), "empty value refused")
end

function T.test_malformed_console_entry_does_not_break_search()
    local _, C = setup()
    local base = _G.ConsoleGetAllCommands
    _G.ConsoleGetAllCommands = function() local t = base(); t[#t + 1] = "junk"; t[#t + 1] = 5; return t end
    assert(#C.Search("fps") == 1)
end

function T.test_bad_favourite_entries_and_oversize_are_trimmed()
    local _, C = setup()
    local d = _G.TorporSimDB or {}; _G.TorporSimDB = d
    d.cvarFav = { junk = "x" }
    for i = 1, C.FAV_MAX + 10 do d.cvarFav["z" .. i] = i end
    store.maxFPS = store.maxFPS
    assert(C.ToggleFav("maxFPS") == true)
    local n = 0; for _ in pairs(d.cvarFav) do n = n + 1 end
    assert(n <= C.FAV_MAX, n)
end

return T
