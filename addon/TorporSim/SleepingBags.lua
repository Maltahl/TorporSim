-- TorporSim: Sleeping Bag Tracker (4.21 P5, master prompt line 140). Which sleeping bags you own and where each one is parked, so
-- the Campfire Planner can tell you which camps are covered. The bag list (names, biomes, slot counts) is PENDING until parsed in
-- game, so every row built from it says "pending" and nothing here invents a bag. Your placed bags live in TorporSimCharDB
-- (this character), like the other planners' state. John reads the same numbers through sleepbag.* tools (F300).
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local SB = {}
ns.SleepingBags = SB
local L = ns.L or setmetatable({}, { __index = function(_, k) return k end })

SB.PENDING = true
SB.BAGS = {} -- PENDING: { id =, name =, biome =, slots = } the sleeping bags that exist

local function cdb()
    if type(_G.TorporSimCharDB) ~= "table" then _G.TorporSimCharDB = {} end
    if type(_G.TorporSimCharDB.sleepingBags) ~= "table" then _G.TorporSimCharDB.sleepingBags = {} end
    if type(_G.TorporSimCharDB.sleepingBags.placed) ~= "table" then _G.TorporSimCharDB.sleepingBags.placed = {} end
    return _G.TorporSimCharDB.sleepingBags
end
local function pendingRow(what) return { k = "step", name = L[what] .. " - " .. L["pending: data not parsed yet"], sub = "", val = "" } end

---------------------------------------------------------------- pure maths
-- placed = { [bagName] = camp } -> { count, byCamp = { camp -> n } }; junk leaves an empty summary
function SB.Summary(placed)
    local out = { count = 0, byCamp = {} }
    if type(placed) ~= "table" then return out end
    for name, camp in pairs(placed) do
        if type(name) == "string" and name:find("%S") and type(camp) == "string" and camp:find("%S") then
            out.count = out.count + 1
            out.byCamp[camp] = (out.byCamp[camp] or 0) + 1
        end
    end
    return out
end

---------------------------------------------------------------- state
-- park a bag at a camp; nil camp removes it; junk name or camp leaves everything as it was
function SB.SetBag(name, camp)
    local d = cdb()
    if type(name) ~= "string" or not name:find("%S") then return d.placed end
    if camp == nil or camp == false then d.placed[name] = nil; return d.placed end
    if type(camp) ~= "string" or not camp:find("%S") then return d.placed end
    d.placed[name] = camp
    return d.placed
end
function SB.ClearBag(name) return SB.SetBag(name, nil) end
function SB.MyState() local d = cdb(); return d.placed end

---------------------------------------------------------------- rows (plain specs for the UI / GuildTabs)
function SB.Rows()
    local placed = SB.MyState()
    local s = SB.Summary(placed)
    local rows = { { k = "sec", name = L["Sleeping Bag Tracker"] } }
    if #SB.BAGS == 0 then rows[#rows + 1] = pendingRow("Sleeping bags") else
        rows[#rows + 1] = { k = "sec", name = L["Bags"] }
        for _, b in ipairs(SB.BAGS) do
            local camp = placed[b.name]
            rows[#rows + 1] = { k = "step", name = b.name, sub = camp and (L["parked at"] .. " " .. camp) or L["not placed"], val = "" }
        end
    end
    -- the bags you told it about show up either way: the tracker works off your input, not just the parsed list
    for name, camp in pairs(placed) do
        rows[#rows + 1] = { k = "step", name = name, sub = L["parked at"] .. " " .. tostring(camp), val = "" }
    end
    local camps = 0
    for _ in pairs(s.byCamp) do camps = camps + 1 end
    rows[#rows + 1] = { k = "step", name = L["Camps covered"], val = tostring(camps) }
    return rows
end

---------------------------------------------------------------- John tools (F300)
local Tools = ns.Tools
if Tools and Tools.Register then
    Tools.Register("sleepbag.rows", { kind = "read", desc = "Sleeping Bag Tracker: your placed bags and which camps they cover",
        returns = "{ pending, placed = { bag -> camp }, count, camps = { camp -> n } }", run = function()
            local placed = SB.MyState()
            local s = SB.Summary(placed)
            return { pending = #SB.BAGS == 0, placed = placed, count = s.count, camps = s.byCamp }
        end })
    Tools.Register("sleepbag.set", { kind = "action", desc = "Park a sleeping bag at a camp, or remove it with no camp",
        args = { name = { type = "string", req = true }, camp = { type = "string", req = false } },
        run = function(a) SB.SetBag(a.name, a.camp); return SB.MyState() end })
end

return SB