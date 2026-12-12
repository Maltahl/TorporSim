-- TorporSim: John tools for the guide feed (F219, registry F300). Loaded after Tools.lua. Neither tool is protected: the feed only
-- sets our own waypoint through the Pin arbiter and never touches the guide's internals.
local _, ns = ...
ns = ns or _G.TorporSim or {}
local Tools, W = ns.Tools, ns.Way
if Tools and Tools.Register and W and W.FeedStatus then
    Tools.Register("way.follow_guide_status", { kind = "read",
        desc = "Whether TorporSim follows Polestar's guide target, and the target it follows now",
        returns = "{ on, state = off|following|missing|old, title?, map?, x?, y? }",
        run = function() return W.FeedStatus() end })
    Tools.Register("way.follow_guide_set", { kind = "action",
        desc = "Turn following Polestar's guide target on or off (off removes only the pin TorporSim placed for it)",
        args = { on = { type = "boolean", req = true } },
        returns = "true when following now",
        run = function(a) return W.FeedSet(a.on) and true or false end })
end
