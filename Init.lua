-- CraftPath: cheapest crafting route for levelling a profession.
-- This file only sets up the shared namespace so the generated data files can fill it.
local ADDON, ns = ...

ns.name = ADDON
ns.version = "1.1.1"

-- Filled by Data\*.lua
ns.Data = {
    recipes = {}, -- [skillLineID] = raw text, one recipe per line (parsed on demand)
}

-- Default settings; copied into CraftPathDB.opts on first load.
ns.defaults = {
    sellMode = "best",   -- "best" | "ah" | "vendor" | "none"
    ahCap = 10,          -- most units of one item assumed to sell on the AH (0 = no limit)
    minChance = 20,      -- ignore recipes below this skill-up chance (percent)
    srcTrainer = true,   -- may learn recipes from trainers
    srcVendor = true,    -- may buy recipes from vendors (gold)
    srcAH = true,        -- may buy recipes from the auction house
    srcFavor = false,    -- may use recipes that cost Merchant's Favor
    srcQuest = false,    -- may use recipes that come from quests
    useDisenchant = false,
    followSkill = true,  -- keep the "from" skill in sync with the character
    optionRank = "net",  -- how the options for a skill range are ranked: "net" or "mats"
}
