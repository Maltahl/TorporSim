-- F278 (Raid.lua + Tools.lua, spec naowh-questing-small.md section 3): the player's personal invite list (owner-only, local, bounded),
-- "invite all" one InviteUnit per click that stops at a full party and never converts to a raid, disband through a secure /uninvite
-- macro button (UninviteUnit is never called from addon code), the John tools (counts only, invite/disband prepared), no comms.
local Mock = dofile((debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or ".") .. "/wow_mock.lua")
local here = debug.getinfo(1, "S").source:match("^@(.*)/[^/]*$") or "."
local T = {}
local function eq(a, b, w) assert(a == b, (w or "") .. ": " .. tostring(a) .. " ~= " .. tostring(b)) end

local clock
local function setup(...)
    Mock.reset()
    _G.print = function() end
    if select("#", ...) > 0 and (...) == "Theme" then dofile(here .. "/wow_frames.lua").install() end
    local ns = Mock.load("Json", "Export", "Settings", "Raid", ...)
    clock = 100
    _G.GetTime = function() return clock end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" end end
    _G.TorporSimDB = {}
    return ns
end

function T.test_list_add_remove_normalised_deduped_and_bounded_at_40()
    local R = setup().Raid
    eq(R.ListCount(), 0)
    assert(R.ListAdd("bob-Stone")); assert(R.ListAdd("  Ann Lee "))
    eq(select(2, R.ListAdd("ann lee")), "duplicate", "same name, any case")
    eq(select(2, R.ListAdd("")), "bad name"); eq(select(2, R.ListAdd(42)), "bad name")
    eq(select(2, R.ListAdd(string.rep("x", 60))), "bad name", "name bound")
    eq(R.ListCount(), 2)
    local l = R.List(); eq(l[1], "Ann Lee"); eq(l[2], "Bob Stone", "sorted First Surname")
    assert(R.ListRemove("BOB STONE")); eq(R.ListCount(), 1); assert(not R.ListRemove("Nobody"))
    for i = 1, 60 do R.ListAdd("Friend" .. string.char(96 + i % 26 + 1) .. string.char(97 + math.floor(i / 26)) .. " Last") end
    eq(R.ListCount(), R.LIST_MAX, "never more than 40"); eq(R.LIST_MAX, 40)
    eq(select(2, R.ListAdd("One More")), "full")
end

function T.test_list_lives_only_in_local_savedvariables_and_never_in_comms_or_site_items()
    local ns = setup()
    ns.Raid.ListAdd("Bob Stone")
    eq(type(_G.TorporSimDB.inviteList), "table")
    local seen = 0
    local function scan(t, path, depth)
        if depth > 4 then return end
        for k, v in pairs(t) do
            if type(v) == "table" then scan(v, path .. "." .. tostring(k), depth + 1)
            elseif tostring(v):find("Bob Stone", 1, true) then seen = seen + 1; assert(path:find("inviteList", 1, true), "name found outside inviteList: " .. path) end
        end
    end
    scan(_G.TorporSimDB, "", 0)
    assert(seen >= 1)
    -- the module never touches the comm lanes
    local f = assert(io.open(here .. "/../TorporSim/Raid.lua"))
    local all = f:read("*a"); f:close()
    local src = all:sub(assert(all:find("personal invite list + invite all", 1, true)), assert(all:find("party inspect cards (F198", 1, true))) -- the invite list section (the group XP panel, F276, has its own lane)
    assert(not src:find("SendAddonMessage", 1, true) and not src:find("Comm.Send", 1, true), "no comms in the invite list")
    assert(not all:find("UninviteUnit(", 1, true), "UninviteUnit is never called from addon code")
end

function T.test_invite_all_one_per_click_skips_me_group_and_invited_stops_at_full_party_never_raid()
    local R = setup().Raid
    for _, n in ipairs({ "Torpor Furyvein", "Bob Stone", "Cy Dale", "Di Rex", "Ed Fox", "Flo Day", "Gus Moe" }) do R.ListAdd(n) end
    local invited, converted = {}, 0
    _G.C_PartyInfo = { InviteUnit = function(n) invited[#invited + 1] = n end }
    _G.ConvertToRaid = function() converted = converted + 1 end
    local members = 2
    _G.GetNumGroupMembers = function() return members end
    _G.IsInRaid = function() return false end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" elseif u == "party1" then return "Di", "Rex" end end
    eq(R.ListToInvite(), 5, "not me, not Di (in my party): Bob Cy Ed Flo Gus")
    eq(R.ListInviteNext(), "Bob Stone"); eq(invited[1], "Bob-Stone", "client's name form")
    eq(R.ListInviteNext(), nil, "second click inside 1.5 s does nothing"); eq(#invited, 1)
    clock = clock + 1.6; members = 4
    eq(R.ListInviteNext(), "Cy Dale"); eq(#invited, 2)
    clock = clock + 1.6; members = 5
    eq(R.ListInviteNext(), nil, "full party of five: stop"); eq(#invited, 2); eq(converted, 0, "never converts to a raid")
    members = 4; clock = clock + 2
    eq(R.ListInviteNext(), "Ed Fox")
    _G.C_PartyInfo, _G.GetNumGroupMembers, _G.IsInRaid, _G.ConvertToRaid = nil, nil, nil, nil
end

function T.test_disband_macro_uses_full_names_within_255_chars_and_leader_only()
    local R = setup().Raid
    local roster = { player = { "Torpor", "Furyvein" }, party1 = { "Bob", "Stone" }, party2 = { "Cy", "Dale" } }
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 3 end
    _G.UnitIsGroupLeader = function() return true end
    _G.UnitName = function(u) local r = roster[u]; if r then return r[1], r[2] end end
    eq(R.DisbandMacro(), "/uninvite Bob Stone\n/uninvite Cy Dale", "each member's full First Surname, not me")
    -- a 39-member raid: one click's macro stays under the 255 character limit; the next click takes the rest
    _G.IsInRaid = function() return true end
    _G.GetNumGroupMembers = function() return 40 end
    _G.UnitName = function(u) local k = tonumber(u:match("^raid(%d+)$")); if u == "player" then return "Torpor", "Furyvein" elseif k and k <= 40 then return "Fighter" .. string.char(96 + k % 26 + 1), "Surname" .. string.char(96 + k % 26 + 1) end end
    local m = R.DisbandMacro()
    assert(#m <= 255, #m); assert(#m > 100, "fills the macro")
    _G.UnitIsGroupLeader = function() return false end
    eq(R.DisbandMacro(), nil, "only the leader can remove members")
    _G.IsInRaid, _G.GetNumGroupMembers, _G.UnitIsGroupLeader = nil, nil, nil
end

function T.test_disband_button_is_secure_macro_built_out_of_combat_only()
    local ns = setup("Theme")
    local R = ns.Raid
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 2 end
    _G.UnitIsGroupLeader = function() return true end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" elseif u == "party1" then return "Bob", "Stone" end end
    local made
    local cf = _G.CreateFrame
    _G.CreateFrame = function(kind, name, parent, tpl, ...) local f = cf(kind, name, parent, tpl, ...); if tpl and tostring(tpl):find("SecureActionButtonTemplate", 1, true) then made = { f = f, tpl = tpl } end; return f end
    local b = R.DisbandButton(_G.UIParent)
    assert(b and made and made.f == b, "built from SecureActionButtonTemplate")
    eq(b._attr.type, "macro"); eq(b._attr.macrotext, nil, "no macro until the mouse reaches the button")
    _G.InCombatLockdown = function() return true end
    eq(R.ArmDisband(b), false, "no attribute change in combat"); eq(b._attr.macrotext, nil)
    _G.InCombatLockdown = function() return false end
    eq(R.ArmDisband(b), true)
    eq(b._attr.macrotext, "/uninvite Bob Stone", "built from the group when the mouse reaches it")
    _G.CreateFrame = cf
    _G.IsInRaid, _G.GetNumGroupMembers, _G.UnitIsGroupLeader = nil, nil, nil
end

function T.test_leave_group_uses_the_safe_api_when_present_and_guards_combat()
    local R = setup().Raid
    local left = 0
    eq(R.LeaveGroup(), false, "no API: nothing")
    _G.C_PartyInfo = { LeaveParty = function() left = left + 1 end }
    _G.InCombatLockdown = function() return true end
    eq(R.LeaveGroup(), false); eq(left, 0)
    _G.InCombatLockdown = function() return false end
    eq(R.LeaveGroup(), true); eq(left, 1)
    _G.C_PartyInfo = nil
end

function T.test_john_tools_counts_only_and_invite_disband_are_prepared_not_run()
    local ns = setup("Tools")
    local TL = ns.Tools
    ns.Raid.ListAdd("Bob Stone"); ns.Raid.ListAdd("Cy Dale")
    local r = TL.Call("raid.list_count", {})
    assert(r.ok, tostring(r.err)); eq(r.r.n, 2); eq(r.r.max, 40)
    local flat = ns.Json.encode(r.r)
    assert(not flat:find("Bob", 1, true) and not flat:find("Cy", 1, true), "no names in a read result: " .. flat)
    local invited = 0
    _G.C_PartyInfo = { InviteUnit = function() invited = invited + 1 end }
    _G.GetNumGroupMembers = function() return 1 end
    for _, n in ipairs({ "raid.list_invite", "raid.group_disband" }) do
        assert(TL.reg[n] and TL.reg[n].kind == "prepare", n .. " is prepare")
        local c = TL.Call(n, {}); assert(c.ok, tostring(c.err))
    end
    eq(invited, 0, "John's call invites nobody")
    eq(#TL.Prepared(), 2)
    local c = TL.Call("raid.list_invite", {})
    local idx
    for i, p in ipairs(TL.Prepared()) do if p.name == "raid.list_invite" then idx = i end end
    assert(TL.Click(idx)); eq(invited, 1, "one hardware click, one invite")
    _G.C_PartyInfo, _G.GetNumGroupMembers = nil, nil
end

function T.test_strip_shows_with_a_list_even_without_a_raid_and_hides_when_empty()
    local ns = setup("Theme")
    local R = ns.Raid
    local f = R.Strip(_G.UIParent)
    assert(f, "strip built")
    eq(R.StripRefresh(f), false, "no raid, empty list: hidden")
    R.ListAdd("Bob Stone")
    eq(R.StripRefresh(f), true, "a saved list shows the strip")
    assert(f.text:GetText():find("Invite list", 1, true), tostring(f.text:GetText()))
    assert(f.list and f.dis and f.dis.secure, "list button and secure disband overlay")
end

function T.test_postclick_checks_leadership_live_not_the_stale_armed_flag()
    local ns = setup("Theme")
    local R = ns.Raid
    _G.IsInRaid = function() return false end
    _G.GetNumGroupMembers = function() return 2 end
    local leader, left = true, 0
    _G.UnitIsGroupLeader = function() return leader end
    _G.UnitName = function(u) if u == "player" then return "Torpor", "Furyvein" elseif u == "party1" then return "Bob", "Stone" end end
    _G.C_PartyInfo = { LeaveParty = function() left = left + 1 end }
    local b = R.DisbandButton(_G.UIParent)
    b.armed = false -- stale: the group changed after the last OnEnter
    b:Click()
    eq(left, 0, "the leader's click never leaves the group")
    leader = false
    b.armed = true
    b:Click()
    eq(left, 1, "not the leader: the click leaves, whatever the stale flag says")
    _G.C_PartyInfo, _G.IsInRaid, _G.GetNumGroupMembers, _G.UnitIsGroupLeader = nil, nil, nil, nil
end

function T.test_names_keep_non_ascii_and_refuse_newline_and_pipe()
    local R = setup().Raid
    assert(R.ListAdd("\195\137lodie Dupont")); assert(R.ListAdd("bOB sTONE"))
    eq(R.List()[1], "Bob Stone"); eq(R.List()[2], "\195\137lodie Dupont", "non-ASCII word stays as typed")
    eq(select(2, R.ListAdd("Bob\nStone")), "bad name"); eq(select(2, R.ListAdd("Bob|cffff0000 Red")), "bad name")
    eq(R.ListCount(), 2)
end

function T.test_prepared_label_has_no_names_and_errors_when_nobody_is_left()
    local ns = setup("Tools")
    local TL = ns.Tools
    local c = TL.Call("raid.list_invite", {})
    assert(not c.ok); eq(c.err, "nobody left to invite")
    ns.Raid.ListAdd("Bob Stone")
    c = TL.Call("raid.list_invite", {})
    assert(c.ok); eq(c.r.prepared, "Invite next: 1 left to invite")
    assert(not c.r.prepared:find("Bob", 1, true))
    for _, p in ipairs(TL.Prepared()) do assert(not p.label:find("Bob", 1, true) and not p.label:find("Stone", 1, true)) end
end

function T.test_strip_overlay_shows_the_tip_and_a_combat_hint_when_built_in_combat()
    local ns = setup("Theme")
    local R = ns.Raid
    _G.InCombatLockdown = function() return true end
    local f = R.Strip(_G.UIParent)
    assert(not f.dis.secure, "no secure button in combat")
    assert(f.dis.tip:find("Not available in combat", 1, true), f.dis.tip)
    _G.InCombatLockdown = function() return false end
    R.ListAdd("Bob Stone"); R.StripRefresh(f)
    assert(f.dis.secure, "built after combat"); assert(not f.dis.tip:find("combat", 1, true), "hint gone")
    local lines = {}
    _G.GameTooltip = { SetOwner = function() end, AddLine = function(_, l) lines[#lines + 1] = l end, Show = function() end, Hide = function() end }
    local hooks = f.dis.secure._hooks.OnEnter
    assert(hooks and #hooks >= 1)
    for _, h in ipairs(hooks) do h(f.dis.secure) end
    assert(lines[1] and lines[1]:find("Removes everyone", 1, true), tostring(lines[1]))
end
return T
