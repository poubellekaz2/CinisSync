-- CinisSync - Onglet « Banque » : dernière capture de la banque de guilde, en lecture seule
local ADDON, ns = ...
local UI = ns.UI
local format, floor = string.format, math.floor

local state = { tab = 1, search = "" }
local SLOT, GAP = 38, 6

local function ItemLink(id)
    if C_Item and C_Item.GetItemInfo then
        local ok, _, link = pcall(C_Item.GetItemInfo, id)
        if ok and link then return link end
    end
    if GetItemInfo then
        local ok, _, link = pcall(GetItemInfo, id)
        if ok and link then return link end
    end
end

local function ItemTooltip(owner, id, count, extra)
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    if GameTooltip.SetItemByID then GameTooltip:SetItemByID(id) else GameTooltip:AddLine(ns.ItemName(id) or ("#" .. id)) end
    GameTooltip:AddLine(" ")
    GameTooltip:AddLine(format("Quantité : %d", count), 1, 1, 1)
    if extra then GameTooltip:AddLine(extra, .8, .8, .8, true) end
    GameTooltip:AddLine("Maj+clic : lien dans le chat", .4, .8, 1)
    GameTooltip:Show()
end

local function InsertLink(id)
    if not IsShiftKeyDown() then return end
    local link = ItemLink(id)
    if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
end

local function Build(page, top)
    ---------------------------------------------------------------- en-tête
    local title = UI.Label(top, "Banque de guilde", "GameFontNormalLarge", "TOPLEFT", 4, -2)
    local info = UI.Label(top, "", "GameFontHighlightSmall", "TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    info:SetWidth(520)
    info:SetJustifyH("LEFT")
    info:SetWordWrap(false)
    local search = UI.SearchBox(top, 200, "Rechercher...", function(t)
        state.search = t:lower()
        page.Refresh()
    end)
    search:SetPoint("RIGHT", -4, 0)

    ---------------------------------------------------------------- onglets de la banque (à gauche)
    local tabButtons = {}
    for i = 1, 8 do
        local b = CreateFrame("Button", nil, page)
        b:SetSize(176, 40)
        b:SetPoint("TOPLEFT", 0, -(i - 1) * 44)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.sel = b:CreateTexture(nil, "BACKGROUND")
        b.sel:SetAllPoints()
        b.sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        b.sel:SetBlendMode("ADD")
        b.sel:SetVertexColor(1, .82, 0, .6)
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(34, 34)
        b.icon:SetPoint("LEFT", 2, 0)
        b.name = UI.Label(b, "", "GameFontNormal", "TOPLEFT", b.icon, "TOPRIGHT", 6, -3)
        b.name:SetWidth(130)
        b.name:SetJustifyH("LEFT")
        b.name:SetWordWrap(false)
        b.when = UI.Label(b, "", "GameFontDisableSmall", "TOPLEFT", b.name, "BOTTOMLEFT", 0, -3)
        b:SetScript("OnClick", function()
            state.tab = i
            if search.SetText then search:SetText("") end
            state.search = ""
            page.Refresh()
        end)
        tabButtons[i] = b
    end

    ---------------------------------------------------------------- grille (14 colonnes x 7 lignes, par colonnes comme en jeu)
    local gridX = 190
    local grid = CreateFrame("Frame", nil, page)
    grid:SetPoint("TOPLEFT", gridX, 0)
    grid:SetSize(14 * SLOT + 6 * GAP, 7 * SLOT)
    local slots = {}
    for slot = 1, 98 do
        local col, row = floor((slot - 1) / 7), (slot - 1) % 7
        local b = CreateFrame("Button", nil, grid)
        b:SetSize(SLOT - 2, SLOT - 2)
        b:SetPoint("TOPLEFT", col * SLOT + floor(col / 2) * GAP, -row * SLOT)
        local bg = b:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetTexture("Interface\\PaperDoll\\UI-Backpack-EmptySlot")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetAllPoints()
        b.count = b:CreateFontString(nil, "OVERLAY", "NumberFontNormal")
        b.count:SetPoint("BOTTOMRIGHT", -2, 2)
        b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
        b:SetScript("OnEnter", function(self)
            if self.data then ItemTooltip(self, self.data.item, self.data.count) end
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function(self) if self.data then InsertLink(self.data.item) end end)
        slots[slot] = b
    end
    local money = UI.Label(page, "", "GameFontHighlight", "TOPLEFT", grid, "BOTTOMLEFT", 0, -12)
    local note = UI.Label(page, "", "GameFontDisableSmall", "TOPLEFT", money, "BOTTOMLEFT", 0, -8)
    note:SetWidth(600)
    note:SetJustifyH("LEFT")

    ---------------------------------------------------------------- résultats de recherche (tous les onglets)
    local results = UI.CreateList(page, {
        cols = { { key = "name", title = "Objet", w = 330, icon = true }, { key = "count", title = "Quantité", w = 80, justify = "CENTER" },
            { key = "tabs", title = "Onglet(s)", w = 240 } },
        rows = 20,
        fill = function(row, e)
            row.icon:SetTexture(ns.ItemIcon(e.item) or "Interface\\Icons\\INV_Misc_QuestionMark")
            row.cols.name:SetText(ns.ItemName(e.item) or ("objet #" .. e.item))
            row.cols.count:SetText(e.count)
            row.cols.tabs:SetText("|cffcccccc" .. e.tabs)
        end,
        onEnter = function(row, e) ItemTooltip(row, e.item, e.count, "Dans : " .. e.tabs) end,
        onClick = function(row, e) InsertLink(e.item) end,
    })
    results:SetPoint("TOPLEFT", gridX, 0)

    local empty = UI.Label(page, "", "GameFontDisable", "TOPLEFT", gridX, -20)
    empty:SetWidth(600)
    empty:SetJustifyH("LEFT")
    empty:SetSpacing(3)

    ---------------------------------------------------------------- rafraîchissement
    page.Refresh = function()
        local b = ns.Bank.Data()
        local hasData = b and next(b.tabs) ~= nil
        if not ns.Bank.Supported() and not hasData then
            info:SetText("")
            grid:Hide(); results:Hide(); money:SetText(""); note:SetText("")
            for _, tb in ipairs(tabButtons) do tb:Hide() end
            empty:SetText("Ce client n'a pas de banque de guilde.")
            empty:Show()
            return
        end
        if not hasData then
            info:SetText("")
            grid:Hide(); results:Hide(); money:SetText(""); note:SetText("")
            for _, tb in ipairs(tabButtons) do tb:Hide() end
            empty:SetText("Aucune capture.\nElle se fait quand un membre ouvre la banque de guilde.")
            empty:Show()
            return
        end
        empty:Hide()

        -- onglets
        local newest
        local public = ns.Bank.Policy()
        for i, tb in ipairs(tabButtons) do
            local t = b.tabs[i]
            if t then
                tb.icon:SetTexture(tonumber(t.icon) or (t.icon ~= "" and t.icon) or "Interface\\Icons\\INV_Misc_QuestionMark")
                tb.name:SetText(t.name)
                tb.when:SetText(t.private and "|cffff8000privé|r" or ns.Ago(t.ts))
                tb.sel:SetShown(i == state.tab and state.search == "")
                tb:Show()
                if not newest or (t.ts or 0) > (newest.ts or 0) then newest = t end
            elseif i <= (b.numTabs or 0) then
                local reserved = public and not public[i]
                tb.icon:SetTexture(reserved and "Interface\\Icons\\INV_Misc_Key_03" or "Interface\\Icons\\INV_Misc_QuestionMark")
                tb.name:SetText("|cff999999Onglet " .. i)
                tb.when:SetText(reserved and "réservé" or "jamais lu")
                tb.sel:SetShown(i == state.tab and state.search == "")
                tb:Show()
            else
                tb:Hide()
            end
        end
        local rankName = ns.Bank.LowestRankName() or "le plus bas"
        if not public then
            info:SetText(format("|cffff8000En attente|r : le GM ou un « %s » doit ouvrir la banque.", rankName))
        else
            info:SetText(newest and format("Lecture seule - onglets visibles par tous (rang « %s ») - capture %s par %s",
                rankName, ns.Ago(newest.ts), ns.ShortName(newest.by)) or format("Onglets visibles par tous (rang « %s »).", rankName))
        end
        money:SetText(b.money and ("Or de la guilde : " .. (GetCoinTextureString and GetCoinTextureString(b.money) or (floor(b.money / 10000) .. " po")) .. (b.moneyTs and ("  |cff999999(" .. ns.Ago(b.moneyTs) .. ")|r") or "")) or "")

        if state.search ~= "" then
            grid:Hide(); money:Hide(); note:Hide()
            local list = {}
            for _, e in ipairs(ns.Bank.Totals()) do
                local name = ns.ItemName(e.item) or ""
                if name:lower():find(state.search, 1, true) then list[#list + 1] = e end
            end
            table.sort(list, function(a, c) return (ns.ItemName(a.item) or "") < (ns.ItemName(c.item) or "") end)
            results:Show()
            results:SetItems(list, "Rien de tel dans la banque.")
            return
        end

        results:Hide()
        grid:Show(); money:Show(); note:Show()
        local t = b.tabs[state.tab]
        local content = ns.Bank.Slots(state.tab)
        for slot, btn in ipairs(slots) do
            local d = content[slot]
            btn.data = d
            if d then
                btn.icon:SetTexture(ns.ItemIcon(d.item) or "Interface\\Icons\\INV_Misc_QuestionMark")
                btn.count:SetText(d.count > 1 and d.count or "")
            else
                btn.icon:SetTexture(nil)
                btn.count:SetText("")
            end
        end
        if t and t.private then
            note:SetText(format("Onglet « %s » : réservé à certains rangs. Tu le vois parce que tu l'as ouvert toi-même ; il n'est pas partagé avec la guilde.", t.name))
        elseif t then
            note:SetText(format("Onglet « %s » lu %s par %s. La capture se met à jour à chaque visite d'un membre qui a CinisSync.",
                t.name, ns.Ago(t.ts), ns.ShortName(t.by)))
        elseif public and not public[state.tab] then
            note:SetText("Onglet réservé : non partagé.")
        else
            note:SetText("Pas encore lu.")
        end
    end
end

table.insert(ns.PAGES, { key = "bank", title = "Banque", order = 4, build = Build })
