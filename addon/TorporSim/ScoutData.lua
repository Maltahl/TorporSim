-- ScoutData.lua (F263): the lookup seam for the mob scout tooltip. Empty on purpose: the creature facts (armor, immunity masks, tameable
-- flag, combat spell lists, what a beast teaches) come from the guild pack builder (spec naowh-scout.md s7, not run yet), which fills
-- ns.ScoutData at load; until then Scout.lua shows nothing for a creature it has no row for. Shapes (ours):
--   creatures[npcID] = { armor =, mech = bitmask, school = bitmask, tame = bool, tl = tame level, fam = "Cat",
--                        spells = { { id = spellID, rank = n }, ... } }
--   beasts[npcID]    = { { ab = "Bite", rank = 4 }, ... }          what taming it teaches
--   abilities[ab]    = { [rank] = pet spellID }                    to read the pet's highest known rank
--   mech[bit]        = "Stun" | "Fear" | ...                       mechanic bit (single-bit value) -> name
--   expArmor[level]  = armor                                       expected armor when the creature row has none
local _, ns = ...
ns = ns or _G.TorporSim or {}
_G.TorporSim = ns
ns.ScoutData = ns.ScoutData or { creatures = {}, beasts = {}, abilities = {}, mech = {}, expArmor = {} }
