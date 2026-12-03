-- The CraftPath window: options at the top, then the route / materials / sell lists.
local _, ns = ...
local U, DB, P, Planner = ns.Util, ns.DB, ns.Prices, ns.Planner

local UI = {}
ns.UI = UI

local WIDTH, HEIGHT = 880, 600
local ROW_HEIGHT = 22
local LIST_TOP = 172
local LIST_BOTTOM = 34
local VISIBLE_ROWS = math.floor((HEIGHT - LIST_TOP - LIST_BOTTOM) / ROW_HEIGHT)

local state = {
    skillLine = nil,
    from = 1,
    to = 300,
    tab = "route",
    plan = nil,
    display = {},
    offset = 0,
    optionsFor = nil, -- the craft step whose alternatives are being shown, if any
    routeOffset = 0,  -- where the route was scrolled to when the options were opened
}
UI.state = state

local frame, widgets

local SELL_MODES = {
    { value = "best", text = "Sell crafts: AH or vendor" },
    { value = "vendor", text = "Sell crafts: vendor only" },
    { value = "none", text = "Ignore sales: cheapest to craft" },
}

local SOURCE_TEXT = {
    ah = "Auction", vendor = "Vendor", premium = "Vendor (rare)", craft = "Crafted",
}

local HOW_TEXT = {
    trainer = "trainer", vendor = "vendor", ah = "auction house", quest = "quest reward",
    favor = "Merchant's Favor", known = "known", auto = "known",
}

-- Column layouts: x offset, width, justification, header text
local LAYOUTS = {
    route = {
        icon = 86,
        { 8, 74, "LEFT", "Skill" },
        { 108, 400, "LEFT", "What to do" },
        { 514, 92, "RIGHT", "Skill-up chance" },
        { 612, 116, "RIGHT", "Net cost" },
        { 734, 116, "RIGHT", "Per point" },
    },
    options = {
        icon = 86,
        { 8, 74, "LEFT", "Covers" },
        { 108, 300, "LEFT", "Option - click one to use it" },
        { 414, 86, "RIGHT", "Skill-up chance" },
        { 506, 108, "RIGHT", "Materials" },
        { 620, 108, "RIGHT", "Net cost" },
        { 734, 116, "RIGHT", "Net per point" },
    },
    mats = {
        icon = 8,
        { 30, 300, "LEFT", "Material" },
        { 336, 60, "RIGHT", "Need" },
        { 402, 60, "RIGHT", "Have" },
        { 468, 60, "RIGHT", "To buy" },
        { 534, 96, "RIGHT", "Each" },
        { 636, 110, "RIGHT", "Total" },
        { 758, 92, "LEFT", "From" },
    },
    sell = {
        icon = 8,
        { 30, 300, "LEFT", "Crafted item" },
        { 336, 60, "RIGHT", "Amount" },
        { 408, 180, "LEFT", "Where to sell" },
        { 594, 110, "RIGHT", "Each" },
        { 710, 130, "RIGHT", "You get" },
    },
}

local function opts()
    return CraftPathDB.opts
end

local function showingOptions()
    return state.tab == "route" and state.optionsFor ~= nil
end

local function currentLayout()
    return showingOptions() and LAYOUTS.options or LAYOUTS[state.tab]
end

local function pct(p)
    return math.floor(p * 100 + 0.5) .. "%"
end

local function count(n)
    return math.ceil(n - 1e-6)
end

--------------------------------------------------------------------------------
-- Small widget helpers
--------------------------------------------------------------------------------

local function applyBackdrop(f, r, g, b, a)
    if not f.SetBackdrop then return end
    f:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8x8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 14,
        insets = { left = 3, right = 3, top = 3, bottom = 3 },
    })
    f:SetBackdropColor(r, g, b, a)
    f:SetBackdropBorderColor(0.45, 0.45, 0.5, 1)
end

local function newLabel(parent, text, font)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontNormalSmall")
    fs:SetText(text or "")
    return fs
end

local function setTooltip(widget, title, body)
    widget:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine(title, 1, 1, 1)
        if body then GameTooltip:AddLine(body, 1, 0.82, 0, true) end
        GameTooltip:Show()
    end)
    widget:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function newButton(parent, text, width, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    b:SetText(text)
    b:SetScript("OnClick", onClick)
    return b
end

local function newEditBox(parent, width, onCommit)
    local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
    e:SetSize(width, 20)
    e:SetAutoFocus(false)
    e:SetNumeric(true)
    e:SetMaxLetters(4)
    e:SetScript("OnEnterPressed", function(self)
        self:ClearFocus()
    end)
    e:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    e:SetScript("OnEditFocusLost", function(self) onCommit(self) end)
    return e
end

local function newCheckBox(parent, text, tipTitle, tipBody, key)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(22, 22)
    local fs = c.Text or c.text
    if not fs then
        fs = c:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        fs:SetPoint("LEFT", c, "RIGHT", 1, 0)
    end
    if fs.SetFontObject and GameFontHighlightSmall then fs:SetFontObject(GameFontHighlightSmall) end
    fs:SetText(text)
    c.label = fs
    c.key = key
    c:SetScript("OnClick", function(self)
        opts()[key] = self:GetChecked() and true or false
        UI.Recalculate()
    end)
    c:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
        GameTooltip:AddLine(tipTitle, 1, 1, 1)
        GameTooltip:AddLine(tipBody, 1, 0.82, 0, true)
        GameTooltip:Show()
    end)
    c:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return c
end

local openMenu

--- A plain drop-down: a button that opens a list of choices below it.
local function newDropdown(parent, width, getItems, onSelect)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(width, 22)
    local menu = CreateFrame("Frame", nil, b, BackdropTemplateMixin and "BackdropTemplate" or nil)
    menu:SetFrameStrata("DIALOG")
    menu:EnableMouse(true)
    applyBackdrop(menu, 0.08, 0.08, 0.1, 0.98)
    menu:Hide()
    menu.buttons = {}
    b.menu = menu
    b:SetScript("OnClick", function()
        if menu:IsShown() then
            menu:Hide()
            return
        end
        if openMenu and openMenu ~= menu then openMenu:Hide() end
        local items = getItems()
        for i, item in ipairs(items) do
            local mb = menu.buttons[i]
            if not mb then
                mb = CreateFrame("Button", nil, menu)
                mb:SetHeight(18)
                mb:SetPoint("TOPLEFT", menu, "TOPLEFT", 6, -5 - (i - 1) * 18)
                mb:SetPoint("RIGHT", menu, "RIGHT", -6, 0)
                local hl = mb:CreateTexture(nil, "HIGHLIGHT")
                hl:SetAllPoints()
                hl:SetColorTexture(1, 1, 1, 0.12)
                mb.text = mb:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                mb.text:SetPoint("LEFT", mb, "LEFT", 2, 0)
                mb.text:SetJustifyH("LEFT")
                mb:SetScript("OnClick", function(self)
                    menu:Hide()
                    onSelect(self.value)
                end)
                menu.buttons[i] = mb
            end
            mb.value = item.value
            mb.text:SetText(item.text)
            mb:Show()
        end
        for i = #items + 1, #menu.buttons do menu.buttons[i]:Hide() end
        menu:ClearAllPoints()
        menu:SetPoint("TOPLEFT", b, "BOTTOMLEFT", 0, -1)
        menu:SetSize(math.max(width, 150), #items * 18 + 10)
        menu:Show()
        openMenu = menu
    end)
    return b
end

--------------------------------------------------------------------------------
-- Display rows
--------------------------------------------------------------------------------

--- "vendor: Name, Zone" for the first vendor this character can use.
local function vendorText(r)
    local vendors = DB.Vendors(r)
    local first = vendors[1]
    if not first then return "vendor" end
    local name = U.NpcInfo(first.npc)
    local zone = U.ZoneName(first.area)
    local text = "vendor"
    if name and zone then
        text = "vendor: " .. name .. ", " .. zone
    elseif name or zone then
        text = "vendor: " .. (name or zone)
    end
    if #vendors > 1 then text = text .. " +" .. (#vendors - 1) .. " more" end
    return text
end

local function howText(step)
    local r = step.r
    local text
    if step.how == "favor" then
        text = (r.favor or "?") .. " Merchant's Favor, " .. vendorText(r)
    elseif step.how == "vendor" then
        text = vendorText(r)
    else
        text = HOW_TEXT[step.how] or step.how or "?"
    end
    if step.cost and step.cost > 0 then
        text = text .. ", " .. (step.estimate and "about " or "") .. U.Money(step.cost)
    end
    return text
end

local function buildRouteRows(plan, rows)
    local profName = DB.ProfessionName(plan.skillLine)
    if not plan.hasProfession then
        rows[#rows + 1] = {
            cols = { "", "|cffffd100Learn " .. profName .. " from a profession trainer first.|r" },
            icon = 134400, kind = "note",
        }
    end
    for _, step in ipairs(plan.steps) do
        local row = { step = step, kind = step.type }
        if step.type == "craft" then
            local points = step.to - step.from
            row.icon = DB.RecipeIcon(step.r)
            row.cols = {
                step.from .. " - " .. step.to,
                "Craft |cffffffff~" .. count(step.crafts) .. "x|r " .. DB.RecipeName(step.r)
                    .. (step.pinned and "  |cffffd100(your pick)|r" or ""),
                step.pFirst == step.pLast and pct(step.pFirst) or (pct(step.pFirst) .. " > " .. pct(step.pLast)),
                U.NetMoney(step.cost),
                U.NetMoney(step.cost / points),
            }
        elseif step.type == "learn" then
            row.icon = DB.RecipeIcon(step.r)
            row.cols = {
                "",
                "|cff66ccffLearn|r " .. DB.RecipeName(step.r) .. "  |cffa0a0a0(" .. howText(step) .. ")|r",
                "",
                (step.cost and step.cost > 0) and U.Money(step.cost) or "",
                "",
            }
        elseif step.type == "rank" then
            row.icon = 134400
            local need = "needed to pass skill " .. step.priorCap
            if step.level and step.level > 0 then need = need .. ", requires level " .. step.level end
            row.cols = {
                "",
                "|cff66ccffTrain|r " .. step.name .. " " .. profName .. "  |cffa0a0a0(" .. need .. ")|r",
                "",
                step.cost > 0 and U.Money(step.cost) or "",
                "",
            }
        elseif step.type == "inter" then
            row.icon = DB.RecipeIcon(step.r)
            row.cols = {
                "",
                "|cffa0a0a0Make|r ~" .. count(step.crafts) .. "x " .. DB.RecipeName(step.r)
                    .. "  |cffa0a0a0(material for the crafts below, cost already counted)|r",
                "", "", "",
            }
        else
            row.icon = 134400
            row.cols = {
                step.from .. " - " .. step.to,
                "|cffff6060No priced recipe gives skill here.|r |cffa0a0a0Scan the auction house or allow more recipe sources.|r",
                "", "", "",
            }
        end
        rows[#rows + 1] = row
    end
end

--- Every recipe that could cover the clicked stretch, ranked the way the route ranks them.
local function buildOptionRows(plan, step, rows)
    rows[#rows + 1] = {
        kind = "back", icon = 134400, wide = true,
        cols = {
            "",
            "|cff66ccff< Back to the route|r   |cffa0a0a0Options for skill " .. step.from .. " - " .. step.to
                .. ", cheapest per point first|r",
            "", "", "",
        },
    }
    local byMats = opts().optionRank == "mats"
    rows[#rows + 1] = {
        kind = "rank", icon = 134400, wide = true,
        cols = {
            "",
            byMats and "|cff66ccffRanked by material cost only|r  |cffa0a0a0click to rank by net cost|r"
                or "|cff66ccffRanked by net cost after selling|r  |cffa0a0a0click to rank by material cost only|r",
            "", "", "", "",
        },
    }
    if step.pinned then
        rows[#rows + 1] = {
            kind = "unpin", icon = 134400, step = step, wide = true,
            cols = { "", "|cffffd100Let CraftPath choose for this range again|r", "", "", "", "" },
        }
    end
    for index, alt in ipairs(Planner.Alternatives(plan, step, byMats and "mats" or "net")) do
        local tags = ""
        if alt.current then tags = tags .. "  |cff40e040(current)|r" end
        if alt.acq > 0 then
            local how = howText({ r = alt.r, how = alt.how, cost = alt.acq, estimate = alt.estimate })
            tags = tags .. "  |cffa0a0a0(recipe: " .. how .. ")|r"
        end
        if alt.lowChance then tags = tags .. "  |cffff9040(low skill-up chance)|r" end
        local covers = alt.from .. " - " .. alt.to
        if not alt.full then covers = "|cffff9040" .. covers .. "|r" end
        local total = alt.cost + alt.acq
        rows[#rows + 1] = {
            kind = "option", alt = alt, icon = DB.RecipeIcon(alt.r),
            step = {
                type = "craft", r = alt.r, c = alt.c, how = alt.how, acq = alt.acq, option = true,
                mats = alt.mats, crafts = alt.crafts,
            },
            cols = {
                covers,
                index .. ".  |cffffffff~" .. count(alt.crafts) .. "x|r " .. DB.RecipeName(alt.r) .. tags,
                alt.pFirst == alt.pLast and pct(alt.pFirst) or (pct(alt.pFirst) .. " > " .. pct(alt.pLast)),
                U.Money(alt.mats),
                U.NetMoney(total),
                byMats and U.Money(alt.matsPerPoint) or U.NetMoney(alt.perPoint),
            },
        }
    end

    -- recipes that would fit this range but are left out, and why
    local hidden = Planner.Hidden(plan, step, byMats and "mats" or "net")
    if #hidden > 0 then
        rows[#rows + 1] = {
            kind = "note", icon = 134400, wide = true,
            cols = { "", "|cffa0a0a0Not available right now (" .. #hidden .. ") - hover a line for how to get it|r" },
        }
        for _, h in ipairs(hidden) do
            local text = "|cffb0b0b0" .. DB.RecipeName(h.r) .. "|r  |cffff9040" .. h.reason .. "|r"
            if h.perPoint then
                local figure = byMats and U.Money(h.matsPerPoint) or U.NetMoney(h.perPoint)
                text = text .. "  |cffa0a0a0would be about|r " .. figure .. " |cffa0a0a0per point|r"
            end
            rows[#rows + 1] = {
                kind = "hidden", hidden = h, icon = DB.RecipeIcon(h.r), wide = true,
                cols = { "|cff808080" .. h.from .. " - " .. h.to .. "|r", text },
            }
        end
    end
end

local function buildMaterialRows(plan, rows)
    for _, entry in ipairs(plan.shopping) do
        local need = count(entry.qty)
        local buy = math.max(0, need - entry.have)
        local each = U.Money(entry.unit)
        if entry.src == "ah" and (not entry.age or entry.age > 7) then
            each = each .. " |cffff9040*|r"
        end
        rows[#rows + 1] = {
            kind = "mat", entry = entry, icon = U.ItemIcon(entry.id),
            cols = {
                U.ItemText(entry.id), tostring(need), entry.have > 0 and tostring(entry.have) or "",
                buy > 0 and ("|cffffffff" .. buy .. "|r") or "|cff40e0400|r",
                each, U.Money(entry.cost), SOURCE_TEXT[entry.src] or entry.src,
            },
        }
    end
end

local function buildSellRows(plan, rows)
    for _, entry in ipairs(plan.sell) do
        local qty = math.floor(entry.qty + 0.5)
        if qty > 0 then
            local ahQty = math.min(qty, math.floor(entry.ahQty + 0.5))
            local where
            if entry.high <= 0 and entry.low <= 0 then
                where = "|cffa0a0a0no value known|r"
            elseif ahQty <= 0 then
                where = "Vendor"
            elseif ahQty >= qty then
                where = "Auction house"
            else
                where = "AH x" .. ahQty .. ", vendor x" .. (qty - ahQty)
            end
            rows[#rows + 1] = {
                kind = "sell", entry = entry, icon = U.ItemIcon(entry.id),
                cols = {
                    U.ItemText(entry.id), tostring(qty), where,
                    ahQty > 0 and U.Money(entry.high) or U.Money(entry.low), U.Money(entry.value),
                },
            }
        end
    end
end

local function rebuildDisplay()
    local rows = U.Wipe(state.display)
    local plan = state.plan
    if not plan then return end
    if plan.empty then
        rows[1] = { kind = "note", icon = 134400, cols = { "", "", "", "", "" } }
        rows[1].cols[state.tab == "route" and 2 or 1] = "|cffa0a0a0The target skill must be higher than the starting skill.|r"
        return
    end
    if state.tab == "route" then
        if state.optionsFor then
            buildOptionRows(plan, state.optionsFor, rows)
        else
            buildRouteRows(plan, rows)
        end
    elseif state.tab == "mats" then
        buildMaterialRows(plan, rows)
    else
        buildSellRows(plan, rows)
    end
    if #rows == 0 then
        local text = state.tab == "mats" and "Nothing to buy." or "Nothing to sell."
        rows[1] = { kind = "note", icon = 134400, cols = { "|cffa0a0a0" .. text .. "|r" } }
    end
end

--------------------------------------------------------------------------------
-- Tooltips and clicks
--------------------------------------------------------------------------------

local function addSourceLines(r, how)
    local tip = GameTooltip
    local src = r.src
    if src:find("T", 1, true) then
        local line = "Profession trainer"
        if r.trainCost and r.trainCost > 0 then line = line .. " - " .. U.Money(r.trainCost) end
        tip:AddLine(line, 1, 1, 1)
    end
    if src:find("V", 1, true) then
        local header = "Sold by a vendor"
        if r.favor then header = header .. " for " .. r.favor .. " Merchant's Favor" end
        tip:AddLine(header .. ":", 1, 1, 1)
        local vendors = DB.Vendors(r)
        for i = 1, math.min(#vendors, 6) do
            local v = vendors[i]
            local name, x, y = U.NpcInfo(v.npc)
            local line = "  " .. (name or ("NPC " .. v.npc))
            local zone = U.ZoneName(v.area)
            if zone then line = line .. " - " .. zone end
            if x and y then line = line .. string.format(" (%.0f, %.0f)", x, y) end
            tip:AddLine(line, 0.8, 0.8, 0.8)
        end
        if #vendors > 6 then tip:AddLine("  ... and " .. (#vendors - 6) .. " more", 0.6, 0.6, 0.6) end
        if #vendors == 0 then tip:AddLine("  (vendor location unknown)", 0.6, 0.6, 0.6) end
    end
    if src:find("D", 1, true) then tip:AddLine("World drop / dropped by creatures", 1, 1, 1) end
    if src:find("Q", 1, true) then tip:AddLine("Quest reward", 1, 1, 1) end
    if src:find("C", 1, true) then tip:AddLine("Crafted by another profession", 1, 1, 1) end
    if src:find("O", 1, true) then tip:AddLine("Found on a world object", 1, 1, 1) end
    if r.teach and not r.bound then
        local ah = P.AH(r.teach)
        tip:AddDoubleLine("Recipe on the auction house", ah and U.Money(ah) or "not seen", 1, 1, 1, 1, 1, 1)
    elseif r.teach and r.bound then
        tip:AddLine("The recipe item binds when picked up.", 0.6, 0.6, 0.6)
    end
    local rep = DB.ReputationText(r)
    if rep then
        local met = DB.ReputationMet(r)
        tip:AddLine("Requires " .. rep, met and 0.4 or 1, met and 0.9 or 0.3, met and 0.4 or 0.3, true)
    end
    if r.approx then
        tip:AddLine("Skill needed to learn is approximate (about " .. r.learn .. ").", 0.6, 0.6, 0.6, true)
    end
end

local function showRecipeTooltip(row, step)
    local r, tip = step.r, GameTooltip
    tip:SetOwner(row, "ANCHOR_RIGHT")
    tip:AddLine(DB.RecipeName(r), 1, 0.82, 0)
    tip:AddDoubleLine("Orange until / grey at", r.low .. " / " .. r.grey, 0.7, 0.7, 0.7, 1, 1, 1)
    if step.type == "craft" then
        local c = step.c
        tip:AddLine(" ")
        tip:AddLine("Materials for one craft", 1, 1, 1)
        for i, reagent in ipairs(r.reagents) do
            local label = SOURCE_TEXT[c.srcs[i]] or c.srcs[i] or "?"
            tip:AddDoubleLine("  " .. reagent[2] .. "x " .. U.ItemText(reagent[1]),
                U.Money(c.prices[i] * reagent[2]) .. " |cffa0a0a0" .. label .. "|r", 1, 1, 1, 1, 1, 1)
        end
        tip:AddDoubleLine("Cost per craft", U.Money(c.mat), 0.7, 0.7, 0.7, 1, 1, 1)
        if step.mats and step.crafts then
            tip:AddDoubleLine("Materials for ~" .. count(step.crafts) .. " crafts", U.Money(step.mats), 0.7, 0.7, 0.7, 1, 1, 1)
        end
        if r.item then
            local made = c.yield == math.floor(c.yield) and tostring(c.yield) or string.format("%.1f", c.yield)
            tip:AddLine(" ")
            tip:AddLine("Makes " .. made .. "x " .. U.ItemText(r.item), 1, 1, 1)
            if c.high > c.low then
                tip:AddDoubleLine("  Auction house (after 5% cut)", U.Money(c.high), 0.7, 0.7, 0.7, 1, 1, 1)
            end
            tip:AddDoubleLine("  Vendor", U.Money(c.low), 0.7, 0.7, 0.7, 1, 1, 1)
        else
            tip:AddLine(" ")
            tip:AddLine("Makes nothing you can sell.", 0.6, 0.6, 0.6)
        end
        tip:AddLine(" ")
        tip:AddLine("Crafts are an average; skill-ups are random once a recipe turns yellow.", 0.6, 0.6, 0.6, true)
        if step.option then
            if step.acq and step.acq > 0 then
                tip:AddLine(" ")
                tip:AddLine("Where to get the recipe", 1, 1, 1)
                addSourceLines(r, step.how)
                tip:AddLine(" ")
            end
            tip:AddLine("Click: use this recipe for this skill range.", 0.4, 0.8, 1)
        else
            tip:AddLine("Click: see every option for this skill range.", 0.4, 0.8, 1)
        end
        tip:AddLine("Right-click: never use this recipe.", 0.4, 0.8, 1)
    else
        tip:AddLine(" ")
        tip:AddLine("Where to get it", 1, 1, 1)
        addSourceLines(r, step.how)
        if step.type == "learn" then
            tip:AddLine(" ")
            tip:AddLine("Right-click: never use this recipe.", 0.4, 0.8, 1)
        end
    end
    tip:Show()
end

local function showHiddenTooltip(row, h)
    local r, tip = h.r, GameTooltip
    tip:SetOwner(row, "ANCHOR_RIGHT")
    tip:AddLine(DB.RecipeName(r), 1, 0.82, 0)
    tip:AddLine("Not available: " .. h.reason, 1, 0.56, 0.25, true)
    if h.c then
        tip:AddLine(" ")
        tip:AddLine("If it were available, for skill " .. h.from .. " - " .. h.to, 1, 1, 1)
        tip:AddDoubleLine("  Materials for ~" .. count(h.crafts) .. " crafts", U.Money(h.mats), 0.7, 0.7, 0.7, 1, 1, 1)
        tip:AddDoubleLine("  Net cost after selling", U.NetMoney(h.cost), 0.7, 0.7, 0.7, 1, 1, 1)
        if h.acq and h.acq > 0 then
            tip:AddDoubleLine("  Recipe", U.Money(h.acq), 0.7, 0.7, 0.7, 1, 1, 1)
        elseif not h.acq then
            tip:AddLine("  The recipe's own price is not known.", 0.6, 0.6, 0.6)
        end
        tip:AddDoubleLine("  Per skill point", U.NetMoney(h.perPoint), 0.7, 0.7, 0.7, 1, 1, 1)
    end
    tip:AddLine(" ")
    tip:AddLine("Where to get it", 1, 1, 1)
    addSourceLines(r)
    if h.excluded then
        tip:AddLine(" ")
        tip:AddLine("Click: stop excluding this recipe.", 0.4, 0.8, 1)
    end
    tip:Show()
end

local function showItemTooltip(row, itemID, extra)
    local tip = GameTooltip
    tip:SetOwner(row, "ANCHOR_RIGHT")
    local shown = false
    if tip.SetItemByID then
        shown = pcall(tip.SetItemByID, tip, itemID)
    end
    if not shown then
        tip:AddLine(U.ItemText(itemID))
    end
    if extra then extra(tip) end
    tip:Show()
end

local function rowEnter(row)
    local data = row.data
    if not data then return end
    if data.kind == "hidden" then
        showHiddenTooltip(row, data.hidden)
    elseif data.kind == "craft" or data.kind == "learn" or data.kind == "inter" or data.kind == "option" then
        showRecipeTooltip(row, data.step)
    elseif data.kind == "mat" then
        local entry = data.entry
        showItemTooltip(row, entry.id, function(tip)
            tip:AddLine(" ")
            tip:AddDoubleLine("CraftPath price", U.Money(entry.unit) .. " (" .. (SOURCE_TEXT[entry.src] or "?") .. ")", 0.4, 0.8, 1, 1, 1, 1)
            local seller = entry.src == "premium" and ns.Data.premiumVendor and ns.Data.premiumVendor[entry.id]
            if seller then
                local zone = U.ZoneName(seller[3])
                tip:AddDoubleLine("Sold by", seller[1] .. (zone and (" - " .. zone) or ""), 0.4, 0.8, 1, 1, 1, 1)
            end
            if entry.src == "ah" then
                local age = entry.age
                local text = age and (age == 0 and "today" or (age .. " day(s) ago")) or "more than 3 weeks ago"
                tip:AddDoubleLine("Last seen on the AH", text, 0.4, 0.8, 1, 1, 1, 1)
            end
        end)
    elseif data.kind == "sell" then
        local entry = data.entry
        showItemTooltip(row, entry.id, function(tip)
            tip:AddLine(" ")
            tip:AddDoubleLine("Auction house (after 5% cut)", entry.high > entry.low and U.Money(entry.high) or "-", 0.4, 0.8, 1, 1, 1, 1)
            tip:AddDoubleLine("Vendor", U.Money(entry.low), 0.4, 0.8, 1, 1, 1, 1)
        end)
    end
end

local function rowClick(row, mouseButton)
    local data = row.data
    if not data then return end
    if data.kind == "back" then
        state.optionsFor = nil
        state.offset = state.routeOffset or 0
        UI.Render()
        return
    end
    if data.kind == "rank" then
        opts().optionRank = opts().optionRank == "mats" and "net" or "mats"
        state.offset = 0
        UI.Render()
        return
    end
    if data.kind == "unpin" then
        Planner.ClearPins(opts(), state.skillLine, data.step.from, data.step.to)
        UI.Recalculate(true)
        return
    end
    if data.kind == "hidden" then
        local h = data.hidden
        if h.excluded then
            opts().exclude[h.r.spell] = nil
            U.Print("No longer excluding " .. DB.RecipeName(h.r) .. ".")
            UI.Recalculate()
        end
        return
    end
    if not data.step or not data.step.r then return end
    local r = data.step.r
    if mouseButton == "RightButton" then
        if data.kind == "craft" or data.kind == "learn" or data.kind == "option" then
            opts().exclude[r.spell] = true
            U.Print("Excluded " .. DB.RecipeName(r) .. ". Use \"Reset my choices\" to bring it back.")
            UI.Recalculate()
        end
    elseif data.kind == "option" then
        local alt = data.alt
        Planner.SetPin(opts(), state.skillLine, alt.from, alt.to, r.spell)
        U.Print("Using " .. DB.RecipeName(r) .. " for skill " .. alt.from .. " - " .. alt.to .. ".")
        UI.Recalculate(true)
    elseif data.kind == "craft" then
        if IsShiftKeyDown and IsShiftKeyDown() and C_TradeSkillUI and C_TradeSkillUI.OpenRecipe
            and ProfessionsFrame and ProfessionsFrame:IsShown() and DB.IsKnown(r.spell) then
            -- shift-click: show the recipe in the profession window
            pcall(C_TradeSkillUI.OpenRecipe, r.spell)
        else
            state.routeOffset = state.offset
            state.optionsFor = data.step
            state.offset = 0
            UI.Render()
        end
    end
end

--------------------------------------------------------------------------------
-- Rendering
--------------------------------------------------------------------------------

local function renderRows()
    local layout = currentLayout()
    local rows = state.display
    local maxOffset = math.max(0, #rows - VISIBLE_ROWS)
    if state.offset > maxOffset then state.offset = maxOffset end
    if state.offset < 0 then state.offset = 0 end
    for i = 1, VISIBLE_ROWS do
        local row = widgets.rows[i]
        local data = rows[i + state.offset]
        row.data = data
        if data then
            row.icon:ClearAllPoints()
            row.icon:SetPoint("LEFT", row, "LEFT", layout.icon, 0)
            row.icon:SetTexture(data.icon or 134400)
            row.icon:SetShown(data.kind ~= "note" and data.kind ~= "gap" and data.kind ~= "back"
                and data.kind ~= "unpin" and data.kind ~= "rank")
            for col = 1, #row.cols do
                local fs = row.cols[col]
                local spec = layout[col]
                if spec and not (data.wide and col > 2) then
                    fs:ClearAllPoints()
                    fs:SetPoint("LEFT", row, "LEFT", spec[1], 0)
                    fs:SetWidth((data.wide and col == 2) and (850 - spec[1]) or spec[2])
                    fs:SetJustifyH(spec[3])
                    fs:SetText(data.cols[col] or "")
                    fs:Show()
                else
                    fs:Hide()
                end
            end
            row:Show()
        else
            row:Hide()
        end
    end
    local sb = widgets.scroll
    sb.updating = true
    sb:SetMinMaxValues(0, maxOffset)
    sb:SetValue(state.offset)
    sb.updating = false
    sb:SetShown(maxOffset > 0)
end

local function renderHeader()
    local layout = currentLayout()
    for col = 1, #widgets.headers do
        local fs = widgets.headers[col]
        local spec = layout[col]
        if spec then
            fs:ClearAllPoints()
            fs:SetPoint("LEFT", widgets.header, "LEFT", spec[1], 0)
            fs:SetWidth(spec[2])
            fs:SetJustifyH(spec[3])
            local text = spec[4]
            if col == 6 and showingOptions() and opts().optionRank == "mats" then text = "Materials per point" end
            fs:SetText(text)
            fs:Show()
        else
            fs:Hide()
        end
    end
    for key, tab in pairs(widgets.tabs) do
        if key == state.tab then tab:LockHighlight() else tab:UnlockHighlight() end
    end
end

local function renderSummary()
    local plan = state.plan
    if not plan or plan.empty then
        widgets.summary:SetText("")
        widgets.status:SetText("")
        return
    end
    local t = plan.totals
    local headline
    if t.net < -0.5 then
        headline = "|cff40e040Expected profit: " .. U.Money(-t.net) .. "|r"
    else
        headline = "|cffffd100Expected net cost:|r |cffffffff" .. U.Money(t.net) .. "|r"
    end
    local parts = "materials " .. U.Money(t.mats) .. "  -  sales " .. U.Money(t.sales)
    if t.recipes > 0 then parts = parts .. "  +  recipes " .. U.Money(t.recipes) end
    if t.ranks > 0 then parts = parts .. "  +  training " .. U.Money(t.ranks) end
    widgets.summary:SetText(headline .. "   |cffa0a0a0(" .. parts .. ")|r")

    local notes = {}
    if not P.HasAuctionator() then
        notes[#notes + 1] = "|cffff6060Auctionator is not loaded - only vendor prices are known.|r"
    end
    if plan.gapPoints > 0 then
        notes[#notes + 1] = "|cffff6060" .. plan.gapPoints .. " skill point(s) have no priced recipe|r"
    end
    if plan.stale > 0 then
        notes[#notes + 1] = "|cffff9040*|r " .. plan.stale .. " material price(s) older than a week"
    end
    if plan.estimates > 0 then
        notes[#notes + 1] = plan.estimates .. " recipe price(s) estimated - visit the vendor to confirm"
    end
    if #plan.skipped > 0 then
        notes[#notes + 1] = #plan.skipped .. " recipe(s) ignored: a material has no price"
    end
    if (plan.cooldownSkipped or 0) > 0 then
        notes[#notes + 1] = plan.cooldownSkipped .. " cooldown recipe(s) left out"
    end
    local excluded = 0
    for _ in pairs(opts().exclude) do excluded = excluded + 1 end
    if excluded > 0 then notes[#notes + 1] = excluded .. " recipe(s) excluded by you" end
    local picked = Planner.PinCount(opts(), plan.skillLine)
    if picked > 0 then notes[#notes + 1] = picked .. " skill range(s) picked by you" end
    widgets.clearExcluded:SetShown(excluded > 0 or picked > 0)
    widgets.status:SetText(table.concat(notes, "   |cff606060|||r   "))
end

function UI.Render()
    if not frame or not frame:IsShown() then return end
    rebuildDisplay()
    renderHeader()
    renderRows()
    renderSummary()
end

local function syncControls()
    local o = opts()
    widgets.profession:SetText(state.skillLine and DB.ProfessionName(state.skillLine) or "Pick a profession")
    -- the route rebuilds on its own, so never overwrite a box the player is typing in
    local function setBox(box, value)
        if not (box.HasFocus and box:HasFocus()) then box:SetText(tostring(value)) end
    end
    setBox(widgets.from, state.from)
    setBox(widgets.to, state.to)
    setBox(widgets.cap, o.ahCap or 0)
    setBox(widgets.minChance, o.minChance or 20)
    for _, mode in ipairs(SELL_MODES) do
        if mode.value == o.sellMode then widgets.sell:SetText(mode.text) end
    end
    for _, box in ipairs(widgets.checks) do
        box:SetChecked(o[box.key] and true or false)
    end
end

--------------------------------------------------------------------------------
-- Actions
--------------------------------------------------------------------------------

--- The craft step of a rebuilt plan that covers the same skill points as `old`, a step of
--- the plan it replaces. Nil once the route has moved past that stretch.
local function matchingStep(plan, old)
    if not plan or plan.empty or not old then return nil end
    local skill = math.max(old.from, plan.from)
    if skill >= old.to then return nil end
    for _, step in ipairs(plan.steps) do
        if step.type == "craft" and step.from <= skill and skill < step.to then return step end
    end
    return nil
end

--- Rebuilds the route. Rebuilds happen on their own (a skill-up, the profession window
--- updating, the auction house closing), so the view and scroll position are kept: the
--- options for a skill range stay open on the matching stretch of the new route.
--- Pass toRoute = true to go back to the route, as after picking an option.
function UI.Recalculate(toRoute)
    if not frame or not state.skillLine then return end
    local o = opts()
    local ok, plan, err = pcall(Planner.Build, state.skillLine, state.from, state.to, o)
    if not ok then
        U.Print("|cffff6060Could not build the route:|r " .. tostring(plan))
        return
    end
    if not plan then
        U.Print(err or "No route.")
        return
    end
    state.plan = plan
    local viewing = state.optionsFor
    if viewing then
        state.optionsFor = (not toRoute) and matchingStep(plan, viewing) or nil
        -- back on the route: return to where it was scrolled before the options were opened
        if not state.optionsFor then state.offset = state.routeOffset or 0 end
    end
    syncControls()
    UI.Render()
    -- item names and vendor values arrive late the first time; redo the numbers once they have
    if ns.pendingItems and not state.retried then
        state.retried = true
        U.Debounce("retry", 1.5, function()
            ns.pendingItems = false
            if frame:IsShown() then UI.Recalculate() end
        end)
    end
end

function UI.SelectProfession(skillLine, keepRange)
    if not DB.Get(skillLine) then return end
    state.skillLine = skillLine
    state.retried = false
    CraftPathDB.lastProfession = skillLine
    if not keepRange then
        local rank = DB.GetSkill(skillLine)
        state.from = rank and math.max(1, rank) or 1
        if state.to <= state.from then state.to = 300 end
        opts().followSkill = true
    end
    if frame then
        -- a different profession is a different list: start at the top of its route
        state.optionsFor, state.offset, state.routeOffset = nil, 0, 0
        syncControls()
        UI.Recalculate(true)
    end
end

--- Called when the character's skill changes: keep the starting skill in step.
function UI.OnSkillChanged()
    if not frame or not frame:IsShown() or not state.skillLine or not opts().followSkill then return end
    local rank = DB.GetSkill(state.skillLine)
    if rank and rank ~= state.from and rank >= 1 then
        state.from = rank
        UI.Recalculate()
    end
end

local function auctionEntries()
    local entries = {}
    local plan = state.plan
    if not plan then return entries end
    for _, entry in ipairs(plan.shopping) do
        local buy = count(entry.qty) - entry.have
        if entry.src == "ah" and buy > 0 then
            entries[#entries + 1] = { name = U.ItemName(entry.id), qty = buy }
        end
    end
    return entries
end

local function profPickerItems()
    local mine, others = {}, {}
    for _, prof in ipairs(DB.professions) do
        local rank, cap = DB.GetSkill(prof.id)
        local name = DB.ProfessionName(prof.id)
        if rank then
            mine[#mine + 1] = { value = prof.id, text = name .. "  |cffa0a0a0" .. rank .. "/" .. cap .. "|r" }
        else
            others[#others + 1] = { value = prof.id, text = "|cffa0a0a0" .. name .. "|r" }
        end
    end
    for _, item in ipairs(others) do mine[#mine + 1] = item end
    return mine
end

--------------------------------------------------------------------------------
-- Construction
--------------------------------------------------------------------------------

local function build()
    frame = CreateFrame("Frame", "CraftPathFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
    frame:SetSize(WIDTH, HEIGHT)
    local pos = CraftPathDB.pos
    if pos and pos[1] then
        frame:SetPoint(pos[1], UIParent, pos[2] or pos[1], pos[3] or 0, pos[4] or 0)
    else
        frame:SetPoint("CENTER", UIParent, "CENTER", 0, 20)
    end
    frame:SetFrameStrata("HIGH")
    frame:SetToplevel(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:SetClampedToScreen(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", function(self) self:StartMoving() end)
    frame:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint(1)
        CraftPathDB.pos = { point, relPoint, x, y }
    end)
    frame:SetScript("OnHide", function()
        if openMenu then openMenu:Hide() end
    end)
    applyBackdrop(frame, 0.04, 0.04, 0.06, 0.97)
    table.insert(UISpecialFrames, "CraftPathFrame")
    frame:Hide()

    widgets = { rows = {}, headers = {}, tabs = {}, checks = {} }

    local title = newLabel(frame, "CraftPath", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, -12)
    local subtitle = newLabel(frame, "cheapest way to level a profession by crafting and selling", "GameFontDisableSmall")
    subtitle:SetPoint("BOTTOMLEFT", title, "BOTTOMRIGHT", 8, 1)
    local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -2, -2)

    -- Row 1: what to level
    local y1 = -42
    widgets.profession = newDropdown(frame, 170, profPickerItems, function(value)
        UI.SelectProfession(value)
    end)
    widgets.profession:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, y1)

    local fromLabel = newLabel(frame, "Skill from")
    fromLabel:SetPoint("LEFT", widgets.profession, "RIGHT", 14, 0)
    widgets.from = newEditBox(frame, 40, function(self)
        local value = math.max(1, math.min(374, self:GetNumber() or 1))
        if value ~= state.from then
            state.from = value
            opts().followSkill = false
            UI.Recalculate()
        end
    end)
    widgets.from:SetPoint("LEFT", fromLabel, "RIGHT", 10, 0)
    local toLabel = newLabel(frame, "to")
    toLabel:SetPoint("LEFT", widgets.from, "RIGHT", 6, 0)
    widgets.to = newEditBox(frame, 40, function(self)
        local value = math.max(2, math.min(375, self:GetNumber() or 300))
        if value ~= state.to then
            state.to = value
            UI.Recalculate()
        end
    end)
    widgets.to:SetPoint("LEFT", toLabel, "RIGHT", 10, 0)

    local mySkill = newButton(frame, "My skill", 74, function()
        if not state.skillLine then return end
        local rank = DB.GetSkill(state.skillLine)
        state.from = rank and math.max(1, rank) or 1
        opts().followSkill = true
        UI.Recalculate()
    end)
    mySkill:SetPoint("LEFT", widgets.to, "RIGHT", 8, 0)
    setTooltip(mySkill, "Start from my current skill", "Keeps the starting skill in step with your character as you level.")

    widgets.sell = newDropdown(frame, 190, function() return SELL_MODES end, function(value)
        opts().sellMode = value
        UI.Recalculate()
    end)
    widgets.sell:SetPoint("LEFT", mySkill, "RIGHT", 16, 0)

    local capLabel = newLabel(frame, "Max AH sales per item")
    capLabel:SetPoint("LEFT", widgets.sell, "RIGHT", 14, 0)
    widgets.cap = newEditBox(frame, 36, function(self)
        local value = math.max(0, self:GetNumber() or 0)
        if value ~= opts().ahCap then
            opts().ahCap = value
            UI.Recalculate()
        end
    end)
    widgets.cap:SetPoint("LEFT", capLabel, "RIGHT", 10, 0)
    setTooltip(widgets.sell, "What crafted items are worth",
        "AH or vendor: the auction price after the 5% cut, or the vendor price if higher.\n"
        .. "Vendor only: as if nothing sells on the auction house.\n"
        .. "Ignore sales: plan purely by what the materials cost, as if the crafts are thrown away.")
    setTooltip(widgets.cap, "Max AH sales per item",
        "How many of the same crafted item you expect to actually sell on the auction house. "
        .. "Anything beyond that is valued at vendor price. 0 means no limit.")

    -- Row 2: which recipes may be used
    local y2 = -72
    local useLabel = newLabel(frame, "Recipes from:")
    useLabel:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, y2 - 5)
    local checkSpecs = {
        { "srcTrainer", "Trainer", "Trainer recipes", "Recipes taught by profession trainers. Their training cost is counted." },
        { "srcVendor", "Vendor", "Vendor recipes", "Recipes sold by vendors for gold. Reputation requirements must be met." },
        { "srcAH", "Auction house", "Recipes from the auction house", "Recipe items (drops, limited vendor stock) at their last scanned auction price." },
        { "srcFavor", "Merchant's Favor", "Merchant's Favor recipes", "Vendor recipes that also need Merchant's Favor. Their gold price is counted; the favor is not." },
        { "srcQuest", "Quest", "Quest recipes", "Recipes rewarded by quests, treated as free." },
        { "useDisenchant", "Disenchant value", "Count disenchant value",
          "Value crafted gear at what its disenchant materials sell for (Auctionator's estimate) when that beats vendoring." },
    }
    local anchor, anchorPoint, offset = useLabel, "RIGHT", 6
    for _, spec in ipairs(checkSpecs) do
        local box = newCheckBox(frame, spec[2], spec[3], spec[4], spec[1])
        box:SetPoint("LEFT", anchor, anchorPoint, offset, 0)
        widgets.checks[#widgets.checks + 1] = box
        anchor, anchorPoint, offset = box.label, "RIGHT", 10
    end

    local minLabel = newLabel(frame, "Min skill-up %")
    minLabel:SetPoint("LEFT", anchor, "RIGHT", 16, 0)
    widgets.minChance = newEditBox(frame, 30, function(self)
        local value = math.max(2, math.min(100, self:GetNumber() or 20))
        if value ~= opts().minChance then
            opts().minChance = value
            UI.Recalculate()
        end
    end)
    widgets.minChance:SetPoint("LEFT", minLabel, "RIGHT", 10, 0)
    setTooltip(widgets.minChance, "Minimum skill-up chance",
        "Recipes with a lower chance of giving a point are only used when nothing else is available.")

    -- Row 3: result summary
    widgets.summary = newLabel(frame, "", "GameFontHighlight")
    widgets.summary:SetPoint("TOPLEFT", frame, "TOPLEFT", 16, -104)
    widgets.summary:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
    widgets.summary:SetJustifyH("LEFT")
    widgets.summary:SetWordWrap(false)

    -- Row 4: tabs and actions
    local y4 = -126
    local function tab(key, text, width, previous)
        local b = newButton(frame, text, width, function()
            state.tab = key
            state.offset = 0
            state.optionsFor = nil
            UI.Render()
        end)
        if previous then
            b:SetPoint("LEFT", previous, "RIGHT", 4, 0)
        else
            b:SetPoint("TOPLEFT", frame, "TOPLEFT", 14, y4)
        end
        widgets.tabs[key] = b
        return b
    end
    local t1 = tab("route", "Route", 90)
    local t2 = tab("mats", "Shopping list", 110, t1)
    tab("sell", "What to sell", 110, t2)

    local search = newButton(frame, "Search AH", 96, function()
        local ok, result = P.SearchAuctionHouse(auctionEntries())
        if not ok then U.Print(result) end
    end)
    search:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -14, y4)
    setTooltip(search, "Search the auction house", "Runs an Auctionator search for everything on the shopping list that you still need. The auction house must be open.")

    local list = newButton(frame, "Auctionator list", 124, function()
        local name = "CraftPath: " .. (state.skillLine and DB.ProfessionName(state.skillLine) or "route")
        local ok, result = P.CreateShoppingList(name, auctionEntries())
        if ok then
            U.Print("Saved Auctionator shopping list \"" .. name .. "\" with " .. result .. " item(s).")
        else
            U.Print(result)
        end
    end)
    list:SetPoint("RIGHT", search, "LEFT", -4, 0)
    setTooltip(list, "Save as an Auctionator shopping list", "Creates or replaces a shopping list in Auctionator with the materials you still need to buy.")

    local recalc = newButton(frame, "Recalculate", 100, function()
        state.retried = false
        UI.Recalculate()
    end)
    recalc:SetPoint("RIGHT", list, "LEFT", -4, 0)

    widgets.clearExcluded = newButton(frame, "Reset my choices", 124, function()
        U.Wipe(opts().exclude)
        opts().pins = {}
        UI.Recalculate()
    end)
    setTooltip(widgets.clearExcluded, "Reset my choices",
        "Brings back every recipe you excluded and lets CraftPath choose again for the skill ranges you picked yourself.")
    widgets.clearExcluded:SetPoint("RIGHT", recalc, "LEFT", -4, 0)
    widgets.clearExcluded:Hide()

    -- List
    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -(LIST_TOP - 20))
    header:SetPoint("RIGHT", frame, "RIGHT", -10, 0)
    header:SetHeight(18)
    widgets.header = header
    for col = 1, 7 do
        local fs = newLabel(header, "", "GameFontNormalSmall")
        fs:SetWordWrap(false)
        widgets.headers[col] = fs
    end
    local line = header:CreateTexture(nil, "ARTWORK")
    line:SetColorTexture(1, 1, 1, 0.15)
    line:SetPoint("BOTTOMLEFT", header, "BOTTOMLEFT", 0, -1)
    line:SetPoint("BOTTOMRIGHT", header, "BOTTOMRIGHT", 0, -1)
    line:SetHeight(1)

    local listFrame = CreateFrame("Frame", nil, frame)
    listFrame:SetPoint("TOPLEFT", frame, "TOPLEFT", 10, -LIST_TOP)
    listFrame:SetPoint("BOTTOMRIGHT", frame, "BOTTOMRIGHT", -10, LIST_BOTTOM)
    listFrame:EnableMouseWheel(true)
    listFrame:SetScript("OnMouseWheel", function(_, delta)
        state.offset = state.offset - delta * 3
        renderRows()
    end)

    for i = 1, VISIBLE_ROWS do
        local row = CreateFrame("Button", nil, listFrame)
        row:SetHeight(ROW_HEIGHT)
        row:SetPoint("TOPLEFT", listFrame, "TOPLEFT", 0, -(i - 1) * ROW_HEIGHT)
        row:SetPoint("RIGHT", listFrame, "RIGHT", -14, 0)
        if i % 2 == 0 then
            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(1, 1, 1, 0.035)
        end
        local hl = row:CreateTexture(nil, "HIGHLIGHT")
        hl:SetAllPoints()
        hl:SetColorTexture(1, 1, 1, 0.08)
        row.icon = row:CreateTexture(nil, "ARTWORK")
        row.icon:SetSize(18, 18)
        row.cols = {}
        for col = 1, 7 do
            local fs = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
            fs:SetWordWrap(false)
            row.cols[col] = fs
        end
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        row:SetScript("OnEnter", rowEnter)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", rowClick)
        widgets.rows[i] = row
    end

    local sb = CreateFrame("Slider", nil, listFrame)
    sb:EnableMouse(true)
    sb:SetOrientation("VERTICAL")
    sb:SetWidth(10)
    sb:SetPoint("TOPRIGHT", listFrame, "TOPRIGHT", 0, 0)
    sb:SetPoint("BOTTOMRIGHT", listFrame, "BOTTOMRIGHT", 0, 0)
    local track = sb:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints()
    track:SetColorTexture(1, 1, 1, 0.05)
    sb:SetThumbTexture("Interface\\Buttons\\WHITE8x8")
    local thumb = sb:GetThumbTexture()
    if thumb then
        thumb:SetSize(10, 36)
        thumb:SetVertexColor(0.7, 0.7, 0.75, 0.7)
    end
    sb:SetMinMaxValues(0, 0)
    sb:SetValueStep(1)
    sb:SetValue(0)
    sb:SetScript("OnValueChanged", function(self, value)
        if self.updating then return end
        state.offset = math.floor((value or 0) + 0.5)
        renderRows()
    end)
    widgets.scroll = sb

    -- Footer
    widgets.status = newLabel(frame, "", "GameFontHighlightSmall")
    widgets.status:SetPoint("BOTTOMLEFT", frame, "BOTTOMLEFT", 16, 12)
    widgets.status:SetPoint("RIGHT", frame, "RIGHT", -16, 0)
    widgets.status:SetJustifyH("LEFT")
    widgets.status:SetWordWrap(false)
end

--- Picks a sensible profession the first time: the last one used, else one the character has.
local function defaultProfession()
    local last = CraftPathDB.lastProfession
    if last and DB.Get(last) then return last end
    for _, prof in ipairs(DB.professions) do
        if DB.GetSkill(prof.id) then return prof.id end
    end
    return DB.professions[1].id
end

function UI.Show(skillLine)
    if not CraftPathDB then return end
    if not frame then build() end
    frame:Show()
    if skillLine and skillLine ~= state.skillLine then
        UI.SelectProfession(skillLine)
    elseif not state.skillLine then
        UI.SelectProfession(defaultProfession())
    else
        state.retried = false
        if opts().followSkill then
            local rank = DB.GetSkill(state.skillLine)
            if rank and rank >= 1 then state.from = rank end
        end
        UI.Recalculate()
    end
end

function UI.Toggle(skillLine)
    if frame and frame:IsShown() and (not skillLine or skillLine == state.skillLine) then
        frame:Hide()
    else
        UI.Show(skillLine)
    end
end

function UI.IsShown()
    return frame ~= nil and frame:IsShown()
end
