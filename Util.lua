local _, ns = ...

local U = {}
ns.Util = U

local floor, abs = math.floor, math.abs

local GOLD, SILVER, COPPER = "|cffffd100g|r", "|cffc7c7cfs|r", "|cffeda55fc|r"

--- Compact money text: 12g 34s / 34s 56c / 56c. Negative values get a leading minus.
function U.Money(copper)
    if not copper then return "|cff808080?|r" end
    local neg = copper < 0
    local v = floor(abs(copper) + 0.5)
    local g, s, c = floor(v / 10000), floor(v / 100) % 100, v % 100
    local text
    if g > 0 then
        text = g .. GOLD .. (s > 0 and (" " .. s .. SILVER) or "")
    elseif s > 0 then
        text = s .. SILVER .. (c > 0 and (" " .. c .. COPPER) or "")
    else
        text = c .. COPPER
    end
    return (neg and "-" or "") .. text
end

--- Money coloured by sign: costs white, income green.
function U.NetMoney(copper)
    if not copper then return U.Money(nil) end
    if copper < -0.5 then
        return "|cff40e040+" .. U.Money(-copper) .. "|r"
    end
    return U.Money(copper)
end

function U.Round(x, places)
    local m = 10 ^ (places or 0)
    return floor(x * m + 0.5) / m
end

function U.Wipe(t)
    for k in pairs(t) do t[k] = nil end
    return t
end

local requested = {}

--- Asks the client to cache an item once; ns.pendingItems tells the UI to refresh later.
function U.RequestItem(id)
    if requested[id] then return end
    requested[id] = true
    ns.pendingItems = true
    if C_Item and C_Item.RequestLoadItemDataByID then
        pcall(C_Item.RequestLoadItemDataByID, id)
    end
end

function U.ItemName(id)
    local name
    if C_Item and C_Item.GetItemNameByID then
        name = C_Item.GetItemNameByID(id)
    elseif GetItemInfo then
        name = GetItemInfo(id)
    end
    if not name or name == "" then
        U.RequestItem(id)
        name = ns.Data.itemNames and ns.Data.itemNames[id]
    end
    return name or ("item " .. id)
end

function U.ItemIcon(id)
    local icon
    if C_Item and C_Item.GetItemIconByID then
        icon = C_Item.GetItemIconByID(id)
    elseif GetItemIcon then
        icon = GetItemIcon(id)
    end
    return icon or 134400 -- question mark
end

--- Item name wrapped in its quality colour when the client knows it.
function U.ItemText(id)
    local name = U.ItemName(id)
    local quality
    if C_Item and C_Item.GetItemQualityByID then
        quality = C_Item.GetItemQualityByID(id)
    end
    local color = quality and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[quality]
    if color and color.hex then
        return color.hex .. name .. "|r"
    end
    return name
end

function U.ItemCount(id)
    local ok, n
    if C_Item and C_Item.GetItemCount then
        ok, n = pcall(C_Item.GetItemCount, id, true)
    elseif GetItemCount then
        ok, n = pcall(GetItemCount, id, true)
    end
    return (ok and type(n) == "number") and n or 0
end

function U.SpellName(id)
    local name
    if C_Spell and C_Spell.GetSpellName then
        name = C_Spell.GetSpellName(id)
    elseif GetSpellInfo then
        name = GetSpellInfo(id)
    end
    if (not name or name == "") and C_Spell and C_Spell.RequestLoadSpellData then
        pcall(C_Spell.RequestLoadSpellData, id)
    end
    return (name and name ~= "") and name or nil
end

function U.SpellIcon(id)
    if C_Spell and C_Spell.GetSpellTexture then
        return C_Spell.GetSpellTexture(id)
    elseif GetSpellTexture then
        return GetSpellTexture(id)
    end
end

function U.ZoneName(areaID)
    if not areaID or areaID == 0 then return nil end
    if C_Map and C_Map.GetAreaInfo then
        local ok, name = pcall(C_Map.GetAreaInfo, areaID)
        if ok and name and name ~= "" then return name end
    end
    return nil
end

--- NPC name and a spawn position, read from QuestieDB when that addon is loaded.
function U.NpcInfo(npcID)
    local db = _G.NpcDB
    if type(db) ~= "table" or type(db.Get) ~= "function" then return nil end
    local ok, name = pcall(db.Get, npcID, "name")
    if not ok or type(name) ~= "string" then return nil end
    local x, y, zone
    local ok2, spawns = pcall(db.Get, npcID, "spawns")
    if ok2 and type(spawns) == "table" then
        for zoneID, points in pairs(spawns) do
            local point = type(points) == "table" and points[1]
            if type(point) == "table" and point[1] and point[2] and point[1] >= 0 then
                x, y, zone = point[1], point[2], zoneID
                break
            end
        end
    end
    return name, x, y, zone
end

function U.FactionName(factionID)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, data = pcall(C_Reputation.GetFactionDataByID, factionID)
        if ok and data and data.name then return data.name end
    elseif GetFactionInfoByID then
        local ok, name = pcall(GetFactionInfoByID, factionID)
        if ok and name then return name end
    end
    return ns.Data.factionNames[factionID] or ("faction " .. factionID)
end

--- Current standing (1-8) with a faction, or nil when unknown.
function U.FactionStanding(factionID)
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, data = pcall(C_Reputation.GetFactionDataByID, factionID)
        if ok and data then return data.reaction end
    elseif GetFactionInfoByID then
        local ok, _, _, standing = pcall(GetFactionInfoByID, factionID)
        if ok then return standing end
    end
    return nil
end

function U.StandingLabel(standing)
    return _G["FACTION_STANDING_LABEL" .. standing] or ("standing " .. standing)
end

function U.Print(msg)
    local text = "|cff66ccffCraftPath|r: " .. tostring(msg)
    if DEFAULT_CHAT_FRAME and DEFAULT_CHAT_FRAME.AddMessage then
        DEFAULT_CHAT_FRAME:AddMessage(text)
    else
        print(text)
    end
end

--- Runs fn once after `delay` seconds, collapsing repeated calls with the same key.
local timers = {}
function U.Debounce(key, delay, fn)
    if timers[key] then return end
    timers[key] = true
    local function run()
        timers[key] = nil
        fn()
    end
    if C_Timer and C_Timer.After then
        C_Timer.After(delay, run)
    else
        run()
    end
end
