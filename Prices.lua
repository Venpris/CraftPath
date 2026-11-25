-- Prices: Auctionator scan data for the auction house, plus vendor prices
-- (bundled list, corrected by what vendors actually charge once you visit them).
local _, ns = ...
local U = ns.Util

local P = {}
ns.Prices = P

local CALLER = "CraftPath"
P.AH_CUT = 0.95 -- the auction house keeps 5% of a sale

local sellPrices, recipePrices

local function auctionator()
    local a = _G.Auctionator
    return a and a.API and a.API.v1
end

function P.HasAuctionator()
    local api = auctionator()
    return api ~= nil and api.GetAuctionPriceByItemID ~= nil
end

--- Last scanned auction price per unit in copper, or nil.
function P.AH(itemID)
    local api = auctionator()
    if not api or not api.GetAuctionPriceByItemID then return nil end
    local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, itemID)
    if ok and type(price) == "number" and price > 0 then return price end
    return nil
end

--- Days since the item was last seen on the auction house (nil = unknown or over 3 weeks).
function P.Age(itemID)
    local api = auctionator()
    if not api or not api.GetAuctionAgeByItemID then return nil end
    local ok, age = pcall(api.GetAuctionAgeByItemID, CALLER, itemID)
    if ok and type(age) == "number" then return age end
    return nil
end

--- Auctionator's estimate of what an item's disenchant materials sell for.
function P.Disenchant(itemID)
    local api = auctionator()
    if not api or not api.GetDisenchantPriceByItemID then return nil end
    local ok, price = pcall(api.GetDisenchantPriceByItemID, CALLER, itemID)
    if ok and type(price) == "number" and price > 0 then return price end
    return nil
end

local function clientSellPrice(itemID)
    local info
    if C_Item and C_Item.GetItemInfo then
        info = { pcall(C_Item.GetItemInfo, itemID) }
    elseif GetItemInfo then
        info = { pcall(GetItemInfo, itemID) }
    end
    if info and info[1] and info[2] then
        local price = info[12] -- 11th return of GetItemInfo
        if type(price) == "number" then return price end
        return 0
    end
    U.RequestItem(itemID)
    return nil
end

--- What a vendor pays for the item (copper), 0 when unsellable or unknown.
function P.VendorSell(itemID)
    if not sellPrices then
        sellPrices = {}
        for id, price in ns.Data.sellPrices:gmatch("(%d+):(%d+)") do
            sellPrices[tonumber(id)] = tonumber(price)
        end
    end
    local price = sellPrices[itemID]
    if price then return price end
    price = clientSellPrice(itemID)
    if price then sellPrices[itemID] = price end
    return price or 0
end

--- Unlimited-stock vendor price for a reagent, or nil. Second value: "vendor" or "premium".
function P.VendorBuy(itemID)
    local db = CraftPathDB
    local seen = db and db.vendor[itemID]
    if seen then return seen, "vendor" end
    local price = ns.Data.vendorBuy[itemID]
    if price then return price, "vendor" end
    price = ns.Data.vendorPremium[itemID]
    if price then return price, "premium" end
    return nil
end

--- Cheapest way to simply buy an item: price, "ah" | "vendor" | "premium".
function P.Market(itemID)
    local ah = P.AH(itemID)
    local vendor, kind = P.VendorBuy(itemID)
    if vendor and (not ah or vendor <= ah) then return vendor, kind end
    if ah then return ah, "ah" end
    return nil
end

--- Vendor price of a recipe item. Returns price, isEstimate.
function P.RecipeVendorPrice(teachItemID, learnSkill)
    local db = CraftPathDB
    local seen = db and (db.vendor[teachItemID] or db.vendorLtd[teachItemID])
    if seen then return seen, false end
    if not recipePrices then
        recipePrices = {}
        for id, price in (ns.Data.recipePrices or ""):gmatch("(%d+):(%d+)") do
            recipePrices[tonumber(id)] = tonumber(price)
        end
    end
    local listed = recipePrices[teachItemID]
    if listed then return listed, false end
    local sell = clientSellPrice(teachItemID)
    if sell and sell > 0 then return sell * 4, true end
    -- nothing known yet: rough guess that grows with the recipe's skill level
    return math.max(50, math.floor(learnSkill * learnSkill * 0.3)), true
end

--- Remembers the prices of the vendor window that is open right now.
function P.ScanMerchant()
    if not GetMerchantNumItems or not GetMerchantItemID or not CraftPathDB then return 0 end
    local found = 0
    for index = 1, GetMerchantNumItems() do
        local itemID = GetMerchantItemID(index)
        if itemID and (ns.Data.itemNames[itemID] or ns.DB.TeachItemSpell(itemID)) then
            local price, stack, available, extended
            if C_MerchantFrame and C_MerchantFrame.GetItemInfo then
                local ok, info = pcall(C_MerchantFrame.GetItemInfo, index)
                if ok and type(info) == "table" then
                    price, stack = info.price, info.stackCount
                    available, extended = info.numAvailable, info.hasExtendedCost
                end
            end
            if not price and GetMerchantItemInfo then
                local ok, _, _, legacyPrice, quantity, numAvailable, _, _, extendedCost = pcall(GetMerchantItemInfo, index)
                if ok then
                    price, stack, available, extended = legacyPrice, quantity, numAvailable, extendedCost
                end
            end
            if type(price) == "number" and price > 0 and not extended then
                local unit = price / math.max(1, tonumber(stack) or 1)
                if available == nil or available < 0 then
                    CraftPathDB.vendor[itemID] = unit
                    CraftPathDB.vendorLtd[itemID] = nil
                else
                    CraftPathDB.vendorLtd[itemID] = unit
                end
                found = found + 1
            end
        end
    end
    return found
end

--- Creates (or replaces) an Auctionator shopping list. entries = { {name=, qty=}, ... }
function P.CreateShoppingList(listName, entries)
    local api = auctionator()
    if not api or not api.CreateShoppingList or not api.ConvertToSearchString then
        return false, "Auctionator is not loaded."
    end
    local terms = {}
    for _, entry in ipairs(entries) do
        local ok, term = pcall(api.ConvertToSearchString, CALLER, {
            searchString = entry.name, isExact = true, quantity = entry.qty,
        })
        if ok and term then terms[#terms + 1] = term end
    end
    if #terms == 0 then return false, "Nothing to buy from the auction house." end
    local ok, err = pcall(api.CreateShoppingList, CALLER, listName, terms)
    if not ok then return false, tostring(err) end
    return true, #terms
end

--- Runs an Auctionator search for the entries; the auction house must be open.
function P.SearchAuctionHouse(entries)
    local api = auctionator()
    if not api or not api.MultiSearchAdvanced then return false, "Auctionator is not loaded." end
    if not (AuctionHouseFrame and AuctionHouseFrame:IsShown()) and not (AuctionFrame and AuctionFrame:IsShown()) then
        return false, "Open the auction house first."
    end
    local terms = {}
    for _, entry in ipairs(entries) do
        terms[#terms + 1] = { searchString = entry.name, isExact = true, quantity = entry.qty }
    end
    if #terms == 0 then return false, "Nothing to buy from the auction house." end
    local ok, err = pcall(api.MultiSearchAdvanced, CALLER, terms)
    if not ok then return false, tostring(err) end
    return true, #terms
end
