-- TorporSim: John's read tools for the Group Finder role rules (F411). Register only; the rules live in RoleRules.lua.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local T = ns.Tools
if T and T.Register then
    -- read only: John never invites or assigns anyone, he only reads how the rules rank a player
    T.Register("lfg.roles_for", { kind = "read",
        desc = "How the Group Finder role rules rank a player for tank or heal in a dungeon (rank, tag, does it fill the slot)",
        args = { role = { type = "enum", req = true, values = { "tank", "heal" } }, class = { type = "string", max = 12 },
            tree = { type = "string", max = 20 }, dungeon = { type = "string", max = 60 }, taunt = { type = "boolean" }, claims = { type = "boolean" } },
        returns = "{ role, rank, tag, fills, open }",
        run = function(a)
            local RR = ns.RoleRules
            if not RR then error("RoleRules not loaded", 0) end
            local GD = ns.GuildData
            local dungeons = GD and GD.Data and GD.Data() and GD.Data().inst or (_G.TorporSimGuildData or {}).inst
            local ctx = { dungeons = dungeons, dungeon = a.dungeon }
            local p = { class = a.class and a.class:upper() or nil, tree = a.tree, taunt = a.taunt, claims = a.claims }
            local r = RR.Resolve(a.role, p, ctx)
            r.open = RR.Open(a.role, dungeons, a.dungeon)
            return r
        end })
end
return T
