-- ClassHelp.lua reminder strip additions (F201, spec naowh-buff-reminders.md s5 campfire / sleeping bag / profession cooldowns,
-- blackthornes-butler row 36): campfire time left + bonuses + click to sit, Cozy Sleeping Bag ready, profession cooldown ready.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local T = {}

local st
local function obj()
    local f = { shown = true, attr = {}, ev = {}, scripts = {} }
    setmetatable(f, { __index = function(t, k) if type(k) == "string" and k:match("^%u") then return function() end end end })
    function f:Show() self.shown = true end
    function f:Hide() self.shown = false end
    function f:IsShown() return self.shown end
    function f:SetAttribute(k, v) self.attr[k] = v end
    function f:RegisterEvent(e) self.ev[e] = true end
    function f:RegisterUnitEvent(e) self.ev[e] = true end
    function f:UnregisterEvent(e) self.ev[e] = nil end
    function f:SetScript(n, fn) self.scripts[n] = fn end
    function f:HookScript(n, fn) self.scripts[n] = fn end
    function f:CreateTexture() return obj() end
    function f:CreateFontString() return obj() end
    return f
end
local function setup(o)
    Mock.reset()
    st = { t = 1000, combat = false, secret = false, auras = {}, emotes = {}, bag = nil, bagCd = { 0, 0 }, resting = false, dead = false,
        level = 40, inst = false, tipLines = {}, tipCalls = 0, spellCd = {}, names = {}, reads = 0 }
    for k, v in pairs(o or {}) do st[k] = v end
    _G.GetTime = function() return st.t end
    _G.GetServerTime = function() return 1700000000 + st.t end
    _G.InCombatLockdown = function() return st.combat end
    _G.UnitIsDeadOrGhost = function() return st.dead end
    _G.UnitLevel = function() return st.level end
    _G.IsResting = function() return st.resting end
    _G.IsInInstance = function() return st.inst, st.inst and "party" or "none" end
    _G.issecretvalue = function(v) return v == "SECRET" end
    _G.C_Secrets = { ShouldAurasBeSecret = function() return st.secret end }
    _G.C_UnitAuras = { GetAuraDataByIndex = function(unit, i)
        st.reads = st.reads + 1
        local a = st.auras[i]
        if a then return { name = a.name, spellId = a.id or i, expirationTime = a.exp, duration = a.dur or 0, auraInstanceID = a.inst or i } end
    end }
    _G.C_TooltipInfo = { GetUnitAura = function(unit, i) st.tipCalls = st.tipCalls + 1; return { lines = st.tipLines } end }
    _G.C_ChatInfo = { PerformEmote = function(e) st.emotes[#st.emotes + 1] = e; return true end }
    _G.C_Container = {
        GetItemCooldown = function(id) if id ~= 77 then return 0, 0, 1 end return st.bagCd[1], st.bagCd[2], 1 end,
        GetContainerNumSlots = function() return 1 end,
        GetContainerItemInfo = function(b, s) if st.bag and b == 0 and s == 1 then return { itemName = st.bag, itemID = 77 } end end,
    }
    _G.NUM_BAG_SLOTS = 4
    _G.C_Spell = {
        GetSpellName = function(id) return st.names[id] end,
        GetSpellCooldown = function(id) return st.spellCd[id] end,
        GetSpellTexture = function() return 1 end,
    }
    _G.CreateFrame = function() return obj() end
    _G.UIParent = obj()
    _G.UnitName = function() return "Mynick" end
    _G.GetRealmName = function() return "Forever" end
    _G.TorporSimDB = {}
    _G.TorporSimCharDB = {}
    local ns = Mock.load("ClassHelp", "Tools")
    return ns.ClassHelp, ns
end

---------------------------------------------------------------- campfire
function T.test_camp_time_left_and_colour()
    local CH = setup({ auras = { { name = "Camp Benefits", exp = 1000 + 31 * 60, dur = 7200 } } })
    local c = CH.Camp.Read()
    assert(c.benefits and math.abs(c.left - 31 * 60) < 1, "time left")
    assert(CH.Camp.Colour(c.left) == "green")
    assert(CH.Camp.Colour(20 * 60) == "yellow")
    assert(CH.Camp.Colour(4 * 60) == "red")
    assert(CH.Camp.Colour(1800) == "yellow" and CH.Camp.Colour(300) == "red", "edges: above 30 green, above 5 yellow")
end

function T.test_camp_frozen_when_auras_secret()
    local CH = setup({ auras = { { name = "Camp Benefits", exp = 1000 + 3600 } } })
    local a = CH.Camp.Read()
    st.secret = true; st.reads = 0; st.auras = {}
    local b = CH.Camp.Read()
    assert(st.reads == 0, "no aura reads while secret")
    assert(b.benefits == a.benefits, "row frozen")
end

function T.test_camp_bonuses_cached_per_instance()
    local CH = setup({ auras = { { name = "Camp Benefits", exp = 5000, inst = 7 } }, tipLines = { { leftText = "Camp Benefits" }, { leftText = "+5% experience" }, { leftText = "Faster eating" } } })
    local c = CH.Camp.Read()
    assert(#c.bonuses == 2 and c.bonuses[1] == "+5% experience", "bonus lines after the title")
    CH.Camp.Read(); CH.Camp.Read()
    assert(st.tipCalls == 1, "one tooltip read per Camp Benefits instance, got " .. st.tipCalls)
end

function T.test_camp_empty_bonus_read_retries_no_sooner_than_5s()
    local CH = setup({ auras = { { name = "Camp Benefits", exp = 5000, inst = 7 } }, tipLines = {} })
    CH.Camp.Read(); CH.Camp.Read()
    assert(st.tipCalls == 1)
    st.t = st.t + 6; CH.Camp.Read()
    assert(st.tipCalls == 2)
end

function T.test_camp_sit_only_nearby_and_out_of_combat()
    local CH = setup({ auras = { { name = "Campfire Nearby", exp = 0 } } })
    assert(CH.Camp.Sit() == true and st.emotes[1] == "SIT")
    st.combat = true
    assert(CH.Camp.Sit() == false and #st.emotes == 1, "no sit in combat")
    st.combat = false; st.auras = {}
    assert(CH.Camp.Sit() == false and #st.emotes == 1, "no sit without a fire in range")
end

function T.test_camp_hidden_in_instances_unless_option()
    local CH = setup({ inst = true, auras = { { name = "Campfire Nearby", exp = 0 } } })
    assert(CH.Camp.Visible() == false)
    CH.Camp.Cfg().in_instances = true
    assert(CH.Camp.Visible() == true)
end

---------------------------------------------------------------- sleeping bag
function T.test_bag_ready_when_carried_cooldown_over_and_rest_missing()
    local CH = setup({ bag = "Cozy Sleeping Bag" })
    assert(CH.Bag.Ready() == true)
end

function T.test_bag_not_ready_cases()
    local CH = setup({ bag = "Cozy Sleeping Bag", resting = true })
    assert(CH.Bag.Ready() == false, "resting")
    st.resting = false; st.dead = true; assert(CH.Bag.Ready() == false, "dead")
    st.dead = false; st.level = 60; assert(CH.Bag.Ready() == false, "level 60")
    st.level = 40; st.bag = nil; assert(CH.Bag.Ready() == false, "not carried")
    st.bag = "Cozy Sleeping Bag"; st.combat = true; assert(CH.Bag.Ready() == false, "combat")
    st.combat = false; st.inst = true; assert(CH.Bag.Ready() == false, "instance")
    st.inst = false; st.auras = { { name = "Well-Rested", exp = 1000 + 30 * 60 } }
    assert(CH.Bag.Ready() == false, "Well-Rested has 30 min left")
    st.auras = { { name = "Well-Rested", exp = 1000 + 10 * 60 } }
    assert(CH.Bag.Ready() == true, "under 15 min left")
end

function T.test_bag_cooldown_wrap_and_gcd()
    local CH = setup({ bag = "Cozy Sleeping Bag", bagCd = { 1000 + 4294967.296, 600 } })
    assert(CH.Bag.CooldownLeft() > 0, "start 2^32 ms ahead is a wrapped value: cooldown still running after correction")
    st.bagCd = { st.t + 4294967.296 - 600 - 100, 600 }
    assert(CH.Bag.CooldownLeft() == 0, "wrapped start long ago: over")
    st.bagCd = { st.t, 1.5 }
    assert(CH.Bag.CooldownLeft() == 0, "1.5 s is the GCD, not the bag")
    assert(CH.Bag.Ready() == true)
end

---------------------------------------------------------------- profession cooldowns
function T.test_prof_cast_saves_ready_time_from_the_client_cooldown()
    local CH = setup({ names = { [28566] = "Transmute: Primal Air to Fire" }, spellCd = { [28566] = { startTime = 1000, duration = 72000 } } })
    CH.Prof.OnCast(28566)
    local list = CH.Prof.List()
    assert(#list == 1 and list[1].name == "Transmute: Primal Air to Fire" and list[1].ready == false)
    assert(math.abs(list[1].left - 72000) < 1)
    st.t = st.t + 72001
    list = CH.Prof.List()
    assert(list[1].ready == true, "ready after the time")
end

function T.test_prof_untracked_spell_and_short_cooldown_ignored()
    local CH = setup({ names = { [133] = "Fireball", [5] = "Mooncloth" }, spellCd = { [133] = { startTime = 1000, duration = 8 }, [5] = { startTime = 1000, duration = 30 } } })
    CH.Prof.OnCast(133); CH.Prof.OnCast(5)
    assert(#CH.Prof.List() == 0, "not a tracked family, or a cooldown under a minute")
end

function T.test_prof_secret_cooldown_not_saved()
    local CH = setup({ names = { [5] = "Mooncloth" }, spellCd = { [5] = { startTime = "SECRET", duration = "SECRET" } } })
    CH.Prof.OnCast(5)
    assert(#CH.Prof.List() == 0)
end

function T.test_prof_other_char_listed_with_name_and_not_in_combat()
    local CH = setup({ names = { [5] = "Mooncloth" }, spellCd = { [5] = { startTime = 1000, duration = 3600 } } })
    CH.Prof.OnCast(5)
    local db = _G.TorporSimDB.profCd
    db["Altname-Forever"] = { { name = "Transmute: Iron to Gold", readyAt = 1700000000 + 900 } }
    st.t = st.t + 4000
    local list = CH.Prof.List()
    local mine, alt
    for _, e in ipairs(list) do if e.char == "Altname-Forever" then alt = e else mine = e end end
    assert(mine and mine.ready == true and alt and alt.ready == true, "both ready")
    st.combat = true
    assert(#CH.Prof.Strip() == 0, "nothing on the strip in combat")
end

function T.test_prof_forget_other_char()
    local CH = setup()
    _G.TorporSimDB.profCd = { ["Altname-Forever"] = { { name = "Mooncloth", readyAt = 1 } } }
    assert(CH.Prof.Forget("Altname-Forever") == true)
    assert(_G.TorporSimDB.profCd["Altname-Forever"] == nil)
    assert(CH.Prof.Forget("Nobody") == false)
end

---------------------------------------------------------------- John tools
function T.test_john_tools_registered()
    local CH, ns = setup({ bag = "Cozy Sleeping Bag", auras = { { name = "Campfire Nearby", exp = 0 } } })
    CH.RegisterReminderTools()
    local TL = ns.Tools
    assert(TL.reg["camp.status"] and TL.reg["camp.status"].kind == "read")
    assert(TL.reg["camp.sit"] and TL.reg["camp.sit"].kind == "prepare")
    assert(TL.reg["bag.sleeping"] and TL.reg["bag.sleeping"].kind == "read")
    assert(TL.reg["prof.cooldowns"] and TL.reg["prof.cooldowns"].kind == "read")
    local p = TL.reg["camp.sit"].run({})
    assert(type(p.click) == "function" and #st.emotes == 0, "preparing never sits")
    p.click()
    assert(st.emotes[1] == "SIT", "the click sits")
    local r = TL.reg["bag.sleeping"].run({})
    assert(r.ready == true)
end

function T.test_apply_off_unregisters_unit_events_and_camp_has_apply()
    local CH = setup({})
    local frames = {}
    _G.CreateFrame = function() local f = obj(); frames[#frames + 1] = f; return f end
    assert(type(CH.Camp.Apply) == "function", "the settings checkbox calls CAMP.Apply")
    CH.Camp.Cfg().on = true
    CH.Camp.Apply()
    local ev
    for _, f in ipairs(frames) do if f.ev.UNIT_AURA then ev = f end end
    assert(ev and ev.ev.UNIT_SPELLCAST_SUCCEEDED, "on: unit events registered")
    CH.Camp.Cfg().on = false
    CH.Camp.Apply()
    assert(not ev.ev.UNIT_AURA and not ev.ev.UNIT_SPELLCAST_SUCCEEDED and not ev.ev.PLAYER_DEAD, "off: nothing left registered")
end

return T
