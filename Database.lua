-- Recipe database: parses the generated data on demand and layers on what the
-- game client itself reports (known recipes, changed thresholds or reagents).
local _, ns = ...
local U = ns.Util

local DB = {}
ns.DB = DB

DB.professions = {
    { id = 171, name = "Alchemy" },
    { id = 164, name = "Blacksmithing" },
    { id = 185, name = "Cooking" },
    { id = 333, name = "Enchanting" },
    { id = 202, name = "Engineering" },
    { id = 129, name = "First Aid" },
    { id = 165, name = "Leatherworking" },
    { id = 186, name = "Mining" },
    { id = 197, name = "Tailoring" },
}

local parsed = {}      -- [skillLine] = { list, bySpell, byItem }
local spellIndex       -- [spellID] = skillLine, built on first use
local teachIndex       -- [teachItemID] = spellID

function DB.ProfessionName(skillLine)
    if C_TradeSkillUI and C_TradeSkillUI.GetTradeSkillDisplayName then
        local ok, name = pcall(C_TradeSkillUI.GetTradeSkillDisplayName, skillLine)
        if ok and type(name) == "string" and name ~= "" then return name end
    end
    for _, p in ipairs(DB.professions) do
        if p.id == skillLine then return p.name end
    end
    return "Profession " .. tostring(skillLine)
end

local function splitFields(line)
    local f, n = {}, 0
    for field in (line .. ";"):gmatch("([^;]*);") do
        n = n + 1
        f[n] = field
    end
    return f
end

local function parseReagents(text)
    local list = {}
    for id, qty in (text or ""):gmatch("(%d+):(%d+)") do
        list[#list + 1] = { tonumber(id), tonumber(qty) }
    end
    return list
end

local function parseLine(line, skillLine)
    local f = splitFields(line)
    local spell = tonumber(f[1])
    if not spell then return nil end
    local flags = f[13] or ""
    local r = {
        spell = spell,
        skillLine = skillLine,
        learn = tonumber(f[2]) or 1,
        low = tonumber(f[3]) or 1,
        grey = tonumber(f[4]) or 1,
        nsk = tonumber(f[5]) or 1,
        item = tonumber(f[6]),
        min = tonumber(f[7]) or 1,
        max = tonumber(f[8]) or 1,
        reagents = parseReagents(f[9]),
        src = f[10] or "",
        trainCost = tonumber(f[11]),
        teach = tonumber(f[12]),
        flags = flags,
        vendorsRaw = f[14],
        repRaw = f[15],
        favor = tonumber(f[16]),
        questsRaw = f[17],
        bound = flags:find("B", 1, true) ~= nil,
        approx = flags:find("~", 1, true) ~= nil,
        unverified = flags:find("?", 1, true) ~= nil,
        side = flags:find("A", 1, true) and "A" or (flags:find("H", 1, true) and "H" or nil),
    }
    if r.max < r.min then r.max = r.min end
    return r
end

--- Applies what the game told us on earlier scans (saved between sessions).
local function applyLearned(r)
    local db = CraftPathDB
    if not db then return end
    local live = db.live and db.live[r.spell]
    if live then
        if live.grey then r.grey = live.grey end
        if live.low then r.low = live.low end
        if live.reagents then r.reagents = parseReagents(live.reagents) end
        if live.item then r.item = live.item end
        if live.min then r.min = live.min end
        if live.max then r.max = live.max end
        if r.max < r.min then r.max = r.min end
        if r.low > r.grey then r.low = r.grey end
    end
    local trained = db.trainer and db.trainer[r.spell]
    if trained then
        if trained.cost then r.trainCost = trained.cost end
        if trained.skill then
            r.learn = trained.skill
            r.approx = false
        end
    end
end

--- Returns the parsed profession: { list = {recipe...}, bySpell = {}, byItem = {itemID = {recipe...}} }
function DB.Get(skillLine)
    local p = parsed[skillLine]
    if p then return p end
    local raw = ns.Data.recipes[skillLine]
    if not raw then return nil end
    p = { list = {}, bySpell = {}, byItem = {} }
    for line in raw:gmatch("[^\n]+") do
        local r = parseLine(line, skillLine)
        if r then
            applyLearned(r)
            p.list[#p.list + 1] = r
            p.bySpell[r.spell] = r
            if r.item then
                local producers = p.byItem[r.item]
                if not producers then
                    producers = {}
                    p.byItem[r.item] = producers
                end
                producers[#producers + 1] = r
            end
        end
    end
    parsed[skillLine] = p
    return p
end

function DB.Invalidate(skillLine)
    if skillLine then
        parsed[skillLine] = nil
    else
        U.Wipe(parsed)
    end
end

local function buildIndexes()
    spellIndex, teachIndex = {}, {}
    for skillLine, raw in pairs(ns.Data.recipes) do
        for line in raw:gmatch("[^\n]+") do
            local spell = tonumber(line:match("^(%d+);"))
            if spell then
                spellIndex[spell] = skillLine
                local f = splitFields(line)
                local teach = tonumber(f[12])
                if teach then teachIndex[teach] = spell end
            end
        end
    end
end

function DB.SpellProfession(spell)
    if not spellIndex then buildIndexes() end
    return spellIndex[spell]
end

function DB.TeachItemSpell(itemID)
    if not teachIndex then buildIndexes() end
    return teachIndex[itemID]
end

function DB.RecipeName(r)
    local name = U.SpellName(r.spell)
    if name then return name end
    if r.item then return U.ItemName(r.item) end
    return "recipe " .. r.spell
end

function DB.RecipeIcon(r)
    if r.item then return U.ItemIcon(r.item) end
    return U.SpellIcon(r.spell) or 134400
end

--------------------------------------------------------------------------------
-- Character state
--------------------------------------------------------------------------------

function DB.PlayerSide()
    local faction = UnitFactionGroup and UnitFactionGroup("player")
    if faction == "Alliance" then return "A" end
    if faction == "Horde" then return "H" end
    return nil
end

--- Skill and current cap for a profession, or nil when the character lacks it.
function DB.GetSkill(skillLine)
    if C_SkillInfo and C_SkillInfo.GetSkillLineInfoByID then
        local ok, info = pcall(C_SkillInfo.GetSkillLineInfoByID, skillLine)
        if ok and type(info) == "table" and (info.maxRank or 0) > 0 then
            return info.rank or 0, info.maxRank, info.modifier or 0
        end
    end
    if C_TradeSkillUI and C_TradeSkillUI.GetProfessionInfoBySkillLineID then
        local ok, info = pcall(C_TradeSkillUI.GetProfessionInfoBySkillLineID, skillLine)
        if ok and type(info) == "table" and (info.maxSkillLevel or 0) > 0 then
            return info.skillLevel or 0, info.maxSkillLevel, info.skillModifier or 0
        end
    end
    return nil
end

function DB.IsKnown(spell)
    local char = ns.char
    if char and char.known[spell] then return true end
    if C_SpellBook and C_SpellBook.IsSpellKnown then
        local bank = Enum and Enum.SpellBookSpellBank and Enum.SpellBookSpellBank.Player
        local ok, known = pcall(C_SpellBook.IsSpellKnown, spell, bank)
        if ok and known then return true end
    end
    if IsPlayerSpell then
        local ok, known = pcall(IsPlayerSpell, spell)
        if ok and known then return true end
    end
    return false
end

-- Recipes that can only be made once every so often. They cannot be repeated for skill
-- points and are not a practical way to make materials, so the planner never uses them.
local COOLDOWN_SPELLS = {
    [11479] = true,   -- Transmute: Iron to Gold
    [11480] = true,   -- Transmute: Mithril to Truesilver
    [17187] = true,   -- Transmute: Arcanite
    [17559] = true,   -- Transmute: Air to Fire
    [17560] = true,   -- Transmute: Fire to Earth
    [17561] = true,   -- Transmute: Earth to Water
    [17562] = true,   -- Transmute: Water to Air
    [17563] = true,   -- Transmute: Undeath to Water
    [17564] = true,   -- Transmute: Water to Undeath
    [17565] = true,   -- Transmute: Life to Earth
    [17566] = true,   -- Transmute: Earth to Life
    [25146] = true,   -- Transmute: Elemental Fire
    [18560] = true,   -- Mooncloth
    [1317279] = true, -- Legionite Bar from Heavy Thorium + Fel Crystal (new; same shape as the transmutes)
}

local noCooldown = {} -- spells the client has confirmed as free of a cooldown this session

--- True for recipes with a real cooldown: the bundled list, anything the profession window
--- has shown on cooldown, and the client's own spell data where it is available.
function DB.HasCooldown(r)
    if r.cooldown then return true end
    local spell = r.spell
    if noCooldown[spell] then return false end
    local has = COOLDOWN_SPELLS[spell] or false
    if not has and CraftPathDB and CraftPathDB.cooldown and CraftPathDB.cooldown[spell] then has = true end
    if not has and GetSpellBaseCooldown then
        local ok, ms = pcall(GetSpellBaseCooldown, spell)
        if ok and type(ms) == "number" then
            if ms >= 60000 then
                has = true
            else
                noCooldown[spell] = true
            end
        end
    end
    if has then r.cooldown = true end
    return has
end

--- True when the character meets one of the recipe's reputation alternatives (or it has none).
function DB.ReputationMet(r)
    if not r.repRaw or r.repRaw == "" then return true end
    for factionID, standing in r.repRaw:gmatch("(%d+):(%d+)") do
        local have = U.FactionStanding(tonumber(factionID))
        if have and have >= tonumber(standing) then return true end
    end
    return false
end

function DB.ReputationText(r)
    if not r.repRaw or r.repRaw == "" then return nil end
    local parts = {}
    for factionID, standing in r.repRaw:gmatch("(%d+):(%d+)") do
        parts[#parts + 1] = U.FactionName(tonumber(factionID)) .. " - " .. U.StandingLabel(tonumber(standing))
    end
    return table.concat(parts, " or ")
end

--- Vendors selling the recipe that this character's faction can use.
function DB.Vendors(r)
    local list = {}
    if not r.vendorsRaw or r.vendorsRaw == "" then return list end
    local mySide = DB.PlayerSide()
    for npc, area, side in r.vendorsRaw:gmatch("(%d+):(%d+):(%a?)") do
        if side == "" or not mySide or side == mySide then
            list[#list + 1] = { npc = tonumber(npc), area = tonumber(area) }
        end
    end
    return list
end

--------------------------------------------------------------------------------
-- Learning from the game client
--------------------------------------------------------------------------------

--- "id:qty,id:qty" for a reagent list; sorted when it is only used for comparing.
local function reagentKey(list, sorted)
    local parts = {}
    for i, entry in ipairs(list) do parts[i] = entry[1] .. ":" .. entry[2] end
    if sorted then table.sort(parts) end
    return table.concat(parts, ",")
end

local function flag(api, name)
    local fn = api[name]
    if not fn then return false end
    local ok, value = pcall(fn)
    return ok and value and true or false
end

local schematicsRead = {} -- reagents are read once per profession per session

--- Reads the open profession window: which recipes are known, and whether the client
--- disagrees with the bundled thresholds or reagents. Differences are only trusted when
--- most recipes agree, which shows the client fields mean what we think they mean.
function DB.ScanOpenProfession()
    local api = C_TradeSkillUI
    if not api or not api.GetRecipeInfo or not ns.char then return end
    if flag(api, "IsTradeSkillLinked") or flag(api, "IsTradeSkillGuild") or flag(api, "IsNPCCrafting")
        or flag(api, "IsDataSourceChanging") then
        return
    end
    local info
    if api.GetBaseProfessionInfo then
        local ok, value = pcall(api.GetBaseProfessionInfo)
        if ok then info = value end
    end
    if type(info) ~= "table" then return end
    local skillLine
    if info.professionID and ns.Data.recipes[info.professionID] then
        skillLine = info.professionID
    elseif info.parentProfessionID and ns.Data.recipes[info.parentProfessionID] then
        skillLine = info.parentProfessionID
    end
    if not skillLine then return end

    local prof = DB.Get(skillLine)
    local rank, _, modifier = DB.GetSkill(skillLine)
    local basic = (Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic) or 1
    local diffEnum = Enum and Enum.TradeskillRelativeDifficulty
    local known = ns.char.known
    local live = CraftPathDB.live

    local greySeen, greyMatch, greyDiff = 0, 0, {}
    local reagSeen, reagMatch, reagDiff = 0, 0, {}
    local learnedCount, colorFixes = 0, 0
    local stateChanges = 0 -- recipes whose known or cooldown status differs from last time

    for _, r in ipairs(prof.list) do
        local ok, ri = pcall(api.GetRecipeInfo, r.spell)
        if ok and type(ri) == "table" then
            if ri.learned == true then
                if not known[r.spell] then stateChanges = stateChanges + 1 end
                known[r.spell] = true
                learnedCount = learnedCount + 1
            elseif ri.learned == false then
                if known[r.spell] then stateChanges = stateChanges + 1 end
                known[r.spell] = nil
            end

            local trivial = ri.maxTrivialLevel
            if type(trivial) == "number" and trivial > 0 and trivial < 1000 then
                greySeen = greySeen + 1
                if trivial == r.grey then
                    greyMatch = greyMatch + 1
                else
                    greyDiff[r.spell] = trivial
                end
            end

            -- The colour shown right now pins the thresholds down around the current skill.
            -- Orange below `low`, yellow up to the midpoint of low and grey, then green, then grey.
            local diff = ri.relativeDifficulty
            if diffEnum and ri.learned == true and type(diff) == "number" and rank and modifier == 0
                and rank >= r.learn then
                local entry = live[r.spell]
                local low, grey = r.low, r.grey
                if diff == diffEnum.Trivial then
                    if rank < grey then grey = rank end
                else
                    if rank >= grey then grey = rank + 1 end
                    if diff == diffEnum.Optimal then
                        if rank >= low then low = rank + 1 end
                    else
                        if rank < low then low = rank end
                        local edge = 2 * rank - grey -- low at which the midpoint sits exactly on rank
                        if diff == diffEnum.Easy and low > edge then
                            low = edge
                        elseif diff == diffEnum.Medium and low <= edge then
                            low = edge + 1
                        end
                    end
                end
                if low > grey then low = grey end
                if low ~= r.low or grey ~= r.grey then
                    entry = entry or {}
                    entry.low, entry.grey = low, grey
                    live[r.spell] = entry
                    colorFixes = colorFixes + 1
                end
            end
        end

        -- a recipe seen on a long cooldown (or with charges) is remembered as a cooldown recipe
        if api.GetRecipeCooldown and CraftPathDB.cooldown then
            local okCd, remaining, isDayCooldown, _, maxCharges = pcall(api.GetRecipeCooldown, r.spell)
            if okCd and ((type(remaining) == "number" and remaining > 60) or isDayCooldown == true
                or (type(maxCharges) == "number" and maxCharges > 0)) then
                if not CraftPathDB.cooldown[r.spell] then stateChanges = stateChanges + 1 end
                CraftPathDB.cooldown[r.spell] = true
                noCooldown[r.spell] = nil
            end
        end

        if api.GetRecipeSchematic and not schematicsRead[skillLine] then
            local ok2, schematic = pcall(api.GetRecipeSchematic, r.spell, false)
            if ok2 and type(schematic) == "table" and type(schematic.reagentSlotSchematics) == "table" then
                local list = {}
                for _, slot in ipairs(schematic.reagentSlotSchematics) do
                    local first = type(slot.reagents) == "table" and slot.reagents[1]
                    if slot.reagentType == basic and slot.required ~= false and first and first.itemID
                        and (slot.quantityRequired or 0) > 0 then
                        list[#list + 1] = { first.itemID, slot.quantityRequired }
                    end
                end
                if #list > 0 then
                    reagSeen = reagSeen + 1
                    if reagentKey(list, true) == reagentKey(r.reagents, true) then
                        reagMatch = reagMatch + 1
                    else
                        reagDiff[r.spell] = {
                            reagents = reagentKey(list),
                            item = schematic.outputItemID,
                            min = schematic.quantityMin,
                            max = schematic.quantityMax,
                        }
                    end
                end
            end
        end
    end

    local changed = colorFixes
    if greySeen >= 10 and greyMatch / greySeen >= 0.8 then
        for spell, trivial in pairs(greyDiff) do
            local entry = live[spell] or {}
            local r = prof.bySpell[spell]
            if entry.grey ~= trivial then
                -- keep the width of the yellow/green range when the whole band moved
                local shift = trivial - r.grey
                entry.grey = trivial
                entry.low = math.min(trivial, (entry.low or r.low) + shift)
                live[spell] = entry
                changed = changed + 1
            end
        end
    end
    if reagSeen >= 10 and reagMatch / reagSeen >= 0.8 then
        for spell, diff in pairs(reagDiff) do
            local entry = live[spell] or {}
            if entry.reagents ~= diff.reagents then
                entry.reagents = diff.reagents
                if type(diff.item) == "number" and diff.item > 0 then entry.item = diff.item end
                if type(diff.min) == "number" and diff.min > 0 then entry.min = diff.min end
                if type(diff.max) == "number" and diff.max > 0 then entry.max = diff.max end
                live[spell] = entry
                changed = changed + 1
            end
        end
    end

    if reagSeen > 0 then
        schematicsRead[skillLine] = true
        DB.lastScan = nil
    end
    local previous = DB.lastScan
    DB.lastScan = {
        skillLine = skillLine, learned = learnedCount, changed = changed,
        greySeen = greySeen, greyMatch = greyMatch,
        reagSeen = reagSeen > 0 and reagSeen or (previous and previous.skillLine == skillLine and previous.reagSeen or 0),
        reagMatch = reagSeen > 0 and reagMatch or (previous and previous.skillLine == skillLine and previous.reagMatch or 0),
    }
    if changed > 0 then DB.Invalidate(skillLine) end
    return skillLine, changed, stateChanges
end

--- Records what a profession trainer really charges and requires.
function DB.ScanTrainer()
    if not GetNumTrainerServices or not CraftPathDB then return 0 end
    if IsTradeskillTrainer then
        local ok, isTrade = pcall(IsTradeskillTrainer)
        if ok and not isTrade then return 0 end
    end
    if not (C_TooltipInfo and C_TooltipInfo.GetTrainerService) then return 0 end
    local store, found = CraftPathDB.trainer, 0
    local touched = {}
    for index = 1, GetNumTrainerServices() do
        local ok, data = pcall(C_TooltipInfo.GetTrainerService, index)
        local spell = ok and type(data) == "table" and data.id
        local skillLine = spell and DB.SpellProfession(spell)
        if skillLine then
            local entry = store[spell] or {}
            if GetTrainerServiceCost then
                local okCost, cost = pcall(GetTrainerServiceCost, index)
                if okCost and type(cost) == "number" and cost >= 0 then entry.cost = cost end
            end
            if GetTrainerServiceSkillReq then
                local okReq, _, reqRank = pcall(GetTrainerServiceSkillReq, index)
                if okReq and type(reqRank) == "number" and reqRank > 0 then entry.skill = reqRank end
            end
            if entry.cost or entry.skill then
                store[spell] = entry
                touched[skillLine] = true
                found = found + 1
            end
        end
    end
    for skillLine in pairs(touched) do DB.Invalidate(skillLine) end
    return found
end
