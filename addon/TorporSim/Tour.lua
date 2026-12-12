-- TorporSim: John tools of the clickable tour (F292). The tour itself lives on the sites (site/tour-data.js, built from the
-- ui-harness screenshots); these two tools let John point a player at the same pages in game. Safe, non-protected: tour.steps
-- reads a fixed list, tour.open only shows a TorporSim tab (UI.Open), exactly like ui.open. Nothing leaves the client.
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
local Tour = {}
ns.Tour = Tour

-- id = the site step id = the TorporSim page key
Tour.STEPS = {
    { id = "bis", title = "Best in slot" },
    { id = "john", title = "Ask John" },
    { id = "where", title = "Where to next" },
}

local values = {}
for i, s in ipairs(Tour.STEPS) do values[i] = s.id end

local T = ns.Tools
if T and T.Register then
    T.Register("tour.steps", { kind = "read", desc = "The stops of the TorporSim tour (the same pages as the tour on the site)",
        returns = "{ steps = { { id, title } } }",
        run = function()
            local out = {}
            for i, s in ipairs(Tour.STEPS) do out[i] = { id = s.id, title = s.title } end
            return { steps = out }
        end })
    T.Register("tour.open", { kind = "action", desc = "Open the TorporSim window on a stop of the tour", args = { step = { type = "enum", values = values, req = true } },
        run = function(a)
            if not (ns.UI and ns.UI.Open) then error("UI not loaded", 0) end
            ns.UI.Open(a.step)
            return true
        end })
end
