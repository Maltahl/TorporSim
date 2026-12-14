-- TorporSim: Darkmoon Faire ticket calculator (4.21 P5, master prompt line 140). Pure maths over small tables; the Faire prize and
-- turn-in tables are PENDING until parsed in game, so every row built from them says "pending" and nothing here invents a number.
-- The tickets-per-week rate and the tickets in pocket live in TorporSimCharDB (this character), like the other planners' state.
-- John reads the same numbers through dm.* tools (F300).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local DM = {}
ns.Darkmoon = DM
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })
local ceil, max, floor, min = math.ceil, math.max, math.floor, math.min
DM.PENDING = true
DM.PRIZES = {} -- PENDING: { id =, name =, tickets = } the Faire stall prices
DM.TURNS = {}  -- PENDING: { id =, name =, tickets = } weekly turn-in and game sources
DM.TICKETS_MAX = 100000

local function num(v) return type(v) == "number" and v == v and v > -math.huge and v < math.huge and v or nil end
local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    if type(_G.TorporSimCharDB.darkmoon) ~= "table" then _G.TorporSimCharDB.darkmoon = {} end
    return _G.TorporSimCharDB.darkmoon
end
local function pendingRow(what) return { k = "step", name = L[what] .. " - " .. L["pending: data not parsed yet"], sub = "", val = "" } end

---------------------------------------------------------------- pure maths
-- whole Faire weeks to afford cost at ticketsPerWeek; nil when either side is junk, zero or negative
function DM.Weeks(tpw, cost)
    tpw, cost = num(tpw), num(cost)
    if not tpw or not cost or tpw <= 0 or cost <= 0 then return nil end
    return ceil(cost / tpw)
end
-- tickets still missing for cost; nil when either side is junk
function DM.Left(cost, tickets)
    cost, tickets = num(cost), num(tickets)
    if not cost or not tickets then return nil end
    return max(0, cost - tickets)
end
-- costs { { id, name, tickets } } against tickets -> { ids = affordable ids, missing = count of the rest }
function DM.Affordable(costs, tickets)
    tickets = num(tickets) or 0
    local out = { ids = {}, missing = 0 }
    for _, c in ipairs(type(costs) == "table" and costs or {}) do
        if c and num(c.tickets) and c.tickets <= tickets then out.ids[#out.ids + 1] = c.id else out.missing = out.missing + 1 end
    end
    return out
end

---------------------------------------------------------------- state
-- tickets in pocket and per-week rate; junk or negative leaves the stored value
function DM.SetState(tickets, tpw)
    local d = cdb()
    tickets, tpw = num(tickets), num(tpw)
    if tickets and tickets >= 0 then d.tickets = max(0, min(DM.TICKETS_MAX, floor(tickets))) end
    if tpw and tpw >= 0 then d.weeks = max(0, min(DM.TICKETS_MAX, floor(tpw))) end
    return d.tickets, d.weeks
end

function DM.MyState()
    local d = cdb()
    return num(d.tickets), num(d.weeks)
end

---------------------------------------------------------------- rows (plain specs for the UI / GuildTabs)
function DM.PlanRows(tickets, tpw)
    tickets, tpw = num(tickets), num(tpw)
    if not tickets then tickets = cdb().tickets end
    if not tpw then tpw = cdb().weeks end
    local rows = { { k = "sec", name = L["Darkmoon Faire ticket calculator"] } }
    if #DM.TURNS == 0 then rows[#rows + 1] = pendingRow("Faire turn-ins") else
        rows[#rows + 1] = { k = "sec", name = L["Weekly turn-ins"] }
        for _, t in ipairs(DM.TURNS) do rows[#rows + 1] = { k = "step", name = t.name, val = tostring(t.tickets) } end
    end
    rows[#rows + 1] = { k = "step", name = L["Tickets in pocket"], sub = tpw and (tostring(tpw) .. L[" per week"]) or "", val = tickets and tostring(tickets) or "" }
    if #DM.PRIZES == 0 then rows[#rows + 1] = pendingRow("Faire prizes"); return rows end
    for _, p in ipairs(DM.PRIZES) do
        local left = DM.Left(p.tickets, tickets)
        rows[#rows + 1] = { k = "step", name = p.name, sub = left and left > 0 and (L["missing"] .. " " .. tostring(left)) or L["afforded"],
            val = tostring(p.tickets) .. " " .. L["tickets"] }
    end
    return rows
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("dm.plan", { kind = "read", desc = "Darkmoon Faire ticket calculator: what the tickets in pocket afford and how many weeks the rest take",
        returns = "{ pending, tickets | nil, weeks | nil, affordable = { ids }, missing, prizes pending while the table is empty }", run = function()
            local tickets, tpw = DM.MyState()
            local ids, missing = {}, 0
            for _, p in ipairs(DM.PRIZES) do if tickets and p.tickets <= tickets then ids[#ids + 1] = p.id else missing = missing + 1 end end
            return { pending = #DM.PRIZES == 0, tickets = tickets, weeks = tpw, affordable = ids, missing = missing }
        end })
    Tools.Register("dm.set_tickets", { kind = "action", desc = "Remember your Darkmoon tokens and the per-week rate",
        args = { tickets = { type = "number", req = true, min = 0, max = DM.TICKETS_MAX }, weeks = { type = "number", req = false, min = 0, max = DM.TICKETS_MAX } },
        run = function(a) return DM.SetState(a.tickets, a.weeks) end })
end

return DM