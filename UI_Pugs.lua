-- CinisSync - Onglet « PU » : moyenne de la guilde (notes anonymes) + mes commentaires privés
local ADDON, ns = ...
local UI = ns.UI
local format = string.format

local state = { filter = "all", search = "", note = 5 }
local FILTERS = { { "all", "Tous les joueurs notés" }, { "bad", "À éviter (4 ou moins)" }, { "good", "Recommandés (7 ou plus)" }, { "mine", "Notés ou commentés par moi" } }

local function Build(page, top)
    ---------------------------------------------------------------- en-tête
    local title = UI.Label(top, "Joueurs PU", "GameFontNormalLarge", "TOPLEFT", 4, -2)
    UI.Label(top, "Notes anonymes : moyenne publique, commentaires privés.", "GameFontHighlightSmall",
        "TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    local search = UI.SearchBox(top, 170, "Rechercher un joueur...", function(t)
        state.search = t:lower()
        page.Refresh()
    end)
    search:SetPoint("RIGHT", -4, 0)
    local filterDD = UI.Dropdown(top, 190, function()
        local items = {}
        for _, f in ipairs(FILTERS) do items[#items + 1] = { text = f[2], value = f[1], selected = state.filter == f[1] } end
        return items
    end, function(v) state.filter = v; page.Refresh() end)
    filterDD:SetPoint("RIGHT", search, "LEFT", -10, 0)

    ---------------------------------------------------------------- liste
    local list = UI.CreateList(page, {
        cols = {
            { key = "name", title = "Joueur", w = 160 }, { key = "score", title = "Moyenne de la guilde", w = 236 },
            { key = "mine", title = "Ma note", w = 60, justify = "CENTER" }, { key = "text", title = "Mon commentaire (privé)", w = 250 },
            { key = "where", title = "Rencontré", w = 94 },
        },
        rows = 19,
        fill = function(row, e)
            local color = e.class and ns.ClassColor(e.class) or "ffffffff"
            row.cols.name:SetText((e.class and UI.ClassIcon(e.class) .. " " or "") .. "|c" .. color .. ns.ShortName(e.name) .. "|r")
            row.cols.score:SetText(ns.Pugs.ScoreText(e.avg, e.count))
            row.cols.mine:SetText(e.mine and (e.mine .. "/10") or "|cff777777-")
            row.cols.text:SetText(e.text ~= "" and ("|cfff2f299" .. e.text) or "")
            row.cols.where:SetText(e.ts and ("|cffcccccc" .. date("%d/%m", e.ts)) or "")
        end,
        onEnter = function(row, e)
            GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ns.ShortName(e.name), 1, 1, 1)
            GameTooltip:AddLine("Guilde : " .. ns.Pugs.ScoreText(e.avg, e.count))
            if e.mine then GameTooltip:AddLine(format("Ma note : %d/10 (anonyme)", e.mine), 1, 1, 1) end
            if e.text ~= "" then GameTooltip:AddLine("Mon commentaire : " .. e.text, .95, .95, .6, true) end
            if e.ts then GameTooltip:AddLine(format("Rencontré : %s, %s", (e.zone and e.zone ~= "") and e.zone or "?", date("%d/%m/%Y", e.ts)), .7, .7, .7) end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine("Clic droit : noter, commenter", .4, .8, 1)
            GameTooltip:Show()
        end,
        onClick = function(row, e, btn)
            if btn ~= "RightButton" or not (MenuUtil and MenuUtil.CreateContextMenu) then return end
            MenuUtil.CreateContextMenu(row, function(_, root)
                root:CreateTitle(ns.ShortName(e.name))
                ns.Pugs.FillRatingMenu(root, e.name, e.class)
            end)
        end,
    })
    list:SetPoint("TOPLEFT", 0, 0)

    ---------------------------------------------------------------- noter un joueur à la main
    local fy = -list:GetHeight() - 10
    UI.Label(page, "Noter :", "GameFontNormal", "TOPLEFT", 2, fy - 4)
    local nameBox = UI.EditBox(page, 200, 60)
    nameBox:SetPoint("TOPLEFT", 64, fy)
    local ph = UI.Label(nameBox, "Nom (vide = cible)", "GameFontDisableSmall", "LEFT", 2, 0)
    nameBox:SetScript("OnTextChanged", function(self) ph:SetShown((self:GetText() or "") == "" and not self:HasFocus()) end)
    nameBox:SetScript("OnEditFocusGained", function() ph:Hide() end)
    nameBox:SetScript("OnEditFocusLost", function(self) ph:SetShown((self:GetText() or "") == "") end)
    local noteDD = UI.Dropdown(page, 80, function()
        local items = {}
        for i = 10, 1, -1 do items[#items + 1] = { text = i .. "/10", value = i, selected = state.note == i } end
        return items
    end, function(v) state.note = v; page.Refresh() end)
    noteDD:SetPoint("LEFT", nameBox, "RIGHT", 10, 0)
    local comment = UI.EditBox(page, 230, 160)
    comment:SetPoint("LEFT", noteDD, "RIGHT", 14, 0)
    local cph = UI.Label(comment, "Commentaire privé", "GameFontDisableSmall", "LEFT", 2, 0)
    comment:SetScript("OnTextChanged", function(self) cph:SetShown((self:GetText() or "") == "" and not self:HasFocus()) end)
    comment:SetScript("OnEditFocusGained", function() cph:Hide() end)
    comment:SetScript("OnEditFocusLost", function(self) cph:SetShown((self:GetText() or "") == "") end)
    local save = UI.Button(page, "Enregistrer", 110, 22, function()
        local txt = (nameBox:GetText() or ""):gsub("^%s+", ""):gsub("%s+$", "")
        local full, class, guid, unit
        if txt == "" then
            full, class, guid = ns.Pugs.FromUnit("target")
            unit = "target"
            if not full then ns.Print("Cible un joueur ou écris son nom."); return end
        else
            full = ns.Pugs.FullName(txt)
        end
        if ns.Pugs.IsGuildMate(full, guid, unit) then ns.Print("Les membres de la guilde ne se notent pas."); return end
        ns.Pugs.Vote(full, state.note, class)
        local c = comment:GetText() or ""
        if c ~= "" then ns.Pugs.SetComment(full, c, class) end
        nameBox:SetText("")
        comment:SetText("")
    end)
    save:SetPoint("LEFT", comment, "RIGHT", 8, 0)
    local groupBtn = UI.Button(page, "Mon groupe", 110, 22)
    groupBtn:SetPoint("TOPLEFT", 2, fy - 28)
    groupBtn:SetScript("OnClick", function(self) ns.Pugs.ShowGroupMenu(self) end)
    UI.Label(page, "Ou : clic droit sur un joueur, puis le bouton CinisSync à côté du menu.",
        "GameFontDisableSmall", "LEFT", groupBtn, "RIGHT", 10, 0)

    ---------------------------------------------------------------- rafraîchissement
    page.Refresh = function()
        filterDD.Refresh()
        noteDD.Refresh()
        local items = {}
        for _, e in ipairs(ns.Pugs.List()) do
            local ok = true
            if state.filter == "bad" then ok = e.avg ~= nil and e.avg <= 4
            elseif state.filter == "good" then ok = e.avg ~= nil and e.avg >= 7
            elseif state.filter == "mine" then ok = e.mine ~= nil or e.text ~= "" end
            if ok and state.search ~= "" then ok = e.name:lower():find(state.search, 1, true) ~= nil end
            if ok then items[#items + 1] = e end
        end
        table.sort(items, function(a, b)
            local va, vb = a.avg or 11, b.avg or 11
            if va ~= vb then return va < vb end -- les pires d'abord
            return a.name < b.name
        end)
        list:SetItems(items, "Aucun joueur noté.")
    end
end

table.insert(ns.PAGES, { key = "pugs", title = "PU", order = 5, build = Build })
