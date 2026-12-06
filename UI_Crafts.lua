-- CinisSync - Onglet « Métiers » : recherche d'objets, artisans disponibles, commandes d'artisanat
local ADDON, ns = ...
local UI = ns.UI
local format, floor = string.format, math.floor

-- tri des listes (clic sur l'en-tête, comme à l'hôtel des ventes)
local recipeSort = { key = "name", asc = true }
local crafterSort = { key = nil, asc = true }
local RECIPE_DESC = { lvl = true, ilvl = true, n = true } -- 1er clic : décroissant
local CRAFTER_DESC = { prof = true, n = true }

local state = {
    view = "artisans", prof = nil, search = "", searchRaw = "",
    recipe = nil,          -- recette choisie (objet à commander)
    target = "prof",       -- "prof" (tous ceux du métier) ou "guid:<guid>" (un artisan)
    duration = 48, orderFilter = "open", qty = 1,
}

local AVAIL = {
    { "all", "Tous les artisans" }, { "online", "En ligne" }, { "now", "Dispo maintenant" }, { "today", "Dispo sous 24 h" },
}
local ORDER_FILTERS = { { "open", "Commandes ouvertes" }, { "mine", "Mes commandes" }, { "history", "Historique" } }
local DURATIONS = { { 12, "12 heures" }, { 24, "24 heures" }, { 48, "48 heures" }, { 168, "7 jours" } }

local function Entries()
    local map = {}
    for _, e in ipairs(ns.BuildEntries(true)) do map[e.guid] = e end
    if not map[ns.MyGUID()] then
        local g = ns.GuildData()
        local rec = g and g.members[ns.MyGUID()]
        if rec then
            map[ns.MyGUID()] = { guid = rec.guid, rec = rec, name = rec.name, short = ns.ShortName(rec.name),
                class = rec.class, classLoc = ns.ClassName(rec.class), level = rec.level }
        end
    end
    return map
end

local function ProfOf(e, profName)
    for _, p in ipairs(e.rec and e.rec.profs or {}) do
        if p.name == profName then return p end
    end
end

local function TimeLeft(o)
    local left = (o.expires or 0) - ns.Now()
    if left <= 0 then return "expirée" end
    if left < 3600 then return format("%d min", floor(left / 60)) end
    if left < 86400 then return format("%d h", floor(left / 3600)) end
    return format("%d j", floor(left / 86400))
end

local function RecipeIcon(id)
    local e = ns.GetRecipeIndex().byID[tonumber(id) or 0]
    return (e and e.item and ns.ItemIcon(e.item)) or ns.SpellIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark"
end

local function FilteredOrders()
    local g = ns.GuildData()
    local me = ns.MyGUID()
    local list = {}
    for _, o in pairs(g and g.orders or {}) do
        local active = (o.status == "open" or o.status == "claimed") and not ns.OrderExpired(o)
        local keep
        if state.orderFilter == "open" then keep = active
        elseif state.orderFilter == "mine" then keep = o.cguid == me or o.kguid == me
        else keep = not active end
        if keep then list[#list + 1] = o end
    end
    table.sort(list, function(a, b)
        local fa, fb = ns.OrderForMe(a), ns.OrderForMe(b)
        if fa ~= fb then return fa end
        return (a.ts or 0) > (b.ts or 0)
    end)
    return list
end

local function CountForMe()
    local g = ns.GuildData()
    local n = 0
    for _, o in pairs(g and g.orders or {}) do
        if o.status == "open" and not ns.OrderExpired(o) and ns.OrderForMe(o) then n = n + 1 end
    end
    return n
end

-- Infobulle d'une commande : détail + composants de base
local function OrderTooltip(owner, o)
    local tt = GameTooltip
    tt:SetOwner(owner, "ANCHOR_RIGHT")
    local item = o.recipe > 0 and ns.RecipeItemID(o.recipe)
    if item and tt.SetItemByID then tt:SetItemByID(item) else tt:AddLine(o.item, 1, 1, 1) end
    tt:AddLine(" ")
    tt:AddDoubleLine("Quantité", tostring(o.qty), .8, .8, .8, 1, 1, 1)
    if o.com > 0 then tt:AddDoubleLine("Commission", UI.Money(o.com), .8, .8, .8, 1, 1, 1) end
    tt:AddDoubleLine("Client", ns.ShortName(o.cname), .8, .8, .8, 1, 1, 1)
    tt:AddDoubleLine("Pour", o.tname ~= "" and ns.ShortName(o.tname) or ("les " .. ns.ProfPlural(o.prof)), .8, .8, .8, 1, 1, 1)
    if o.kname ~= "" then tt:AddDoubleLine("Artisan", ns.ShortName(o.kname), .8, .8, .8, 1, 1, 1) end
    tt:AddDoubleLine("Statut", ns.ORDER_STATUS[o.status] or o.status, .8, .8, .8, 1, 1, 1)
    if o.status == "open" or o.status == "claimed" then tt:AddDoubleLine("Expire dans", TimeLeft(o), .8, .8, .8, 1, 1, 1) end
    if o.recipe > 0 then
        local lines, via = ns.Mats.Lines(o.recipe, o.qty)
        tt:AddLine(" ")
        tt:AddLine("Composants  |cff33ff33moi|r / |cff66bbffGB|r", 1, .82, 0)
        if lines then
            for _, l in ipairs(lines) do tt:AddLine(l) end
            if #via > 0 then tt:AddLine("via " .. table.concat(via, ", "), .6, .6, .6, true) end
        else
            tt:AddLine("Chargement...", .6, .6, .6)
        end
    end
    tt:AddLine(" ")
    tt:AddLine("Clic droit : discuter, prendre, terminer...", .4, .8, 1)
    tt:Show()
end

local function Build(page, top)
    local artisans = CreateFrame("Frame", nil, page)
    artisans:SetAllPoints()
    local orders = CreateFrame("Frame", nil, page)
    orders:SetAllPoints()
    orders:Hide()

    ---------------------------------------------------------------- barre du haut
    local profDD = UI.Dropdown(top, 160, function()
        local items = { { text = "Tous les métiers", value = false, selected = state.prof == nil } }
        for _, p in ipairs(ns.ProfessionList()) do
            items[#items + 1] = { text = p, value = p, selected = state.prof == p }
        end
        return items
    end, function(v)
        state.prof = v or nil
        state.recipe = nil
        page.Refresh()
    end)
    profDD:SetPoint("LEFT", 0, 0)
    local search = UI.SearchBox(top, 190, "Rechercher un objet...", function(t)
        state.searchRaw = t
        state.search = t:lower()
        page.Refresh()
    end)
    search:SetPoint("LEFT", profDD, "RIGHT", 12, 0)

    local viewArtisans = UI.Button(top, "Artisans", 100, 22, function() state.view = "artisans"; page.Refresh() end)
    viewArtisans:SetPoint("LEFT", search, "RIGHT", 16, 0)
    local viewOrders = UI.Button(top, "Commandes", 130, 22, function() state.view = "orders"; page.Refresh() end)
    viewOrders:SetPoint("LEFT", viewArtisans, "RIGHT", 4, 0)
    local export = UI.Button(top, "Exporter", 90, 22, function()
        ns.ShowExport(state.view == "orders" and "orders" or "crafters")
    end)
    export:SetPoint("RIGHT", -2, 0)

    local function RecipeValue(e, key)
        if key == "lvl" then if not e.item then return nil end; return (ns.ItemLevels(e.item))
        elseif key == "ilvl" then if not e.item then return nil end; local _, i = ns.ItemLevels(e.item); return i
        elseif key == "n" then local n = 0; for _ in pairs(e.crafters) do n = n + 1 end; return n
        elseif key == "prof" then return (e.prof or ""):lower()
        end
        return e.lname
    end
    local function FilteredRecipes()
        local idx = ns.GetRecipeIndex()
        local list = {}
        for _, e in ipairs(idx.list) do
            if (not state.prof or e.prof == state.prof) and (state.search == "" or e.lname:find(state.search, 1, true))
                and not (e.item and ns.ItemBoP(e.item)) then -- pas les objets liés quand ramassés
                list[#list + 1] = e
            end
        end
        local key, asc = recipeSort.key, recipeSort.asc
        if key ~= "name" then
            table.sort(list, function(a, b)
                local va, vb = RecipeValue(a, key), RecipeValue(b, key)
                if va == vb then return a.lname < b.lname end
                if va == nil then return false elseif vb == nil then return true end -- inconnus à la fin
                if asc then return va < vb else return va > vb end
            end)
        end
        return list
    end
    local function SortRecipes(col)
        if recipeSort.key == col.key then recipeSort.asc = not recipeSort.asc
        else recipeSort.key, recipeSort.asc = col.key, not RECIPE_DESC[col.key] end
        page.Refresh()
    end
    local function LevelCells(row, e)
        local min, ilvl
        if e.item then min, ilvl = ns.ItemLevels(e.item) end
        row.cols.lvl:SetText(min and min > 0 and min or "|cff777777-")
        row.cols.ilvl:SetText(ilvl and ilvl > 0 and ("|cffcccccc" .. ilvl) or "|cff777777-")
    end

    local function GoOrder(recipeID, guid)
        state.view = "orders"
        state.recipe = recipeID
        state.target = guid and ("guid:" .. guid) or "prof"
        page.Refresh()
    end

    ---------------------------------------------------------------- vue Artisans
    local recipeList = UI.CreateList(artisans, {
        cols = {
            { key = "name", title = "Objet", w = 176, icon = true },
            { key = "lvl", title = "Niv", w = 34, justify = "CENTER" },
            { key = "ilvl", title = "iLvl", w = 42, justify = "CENTER" },
            { key = "n", title = "Artisans", w = 60, justify = "CENTER" },
        },
        rows = 21,
        keyOf = function(e) return e.id end,
        onSort = SortRecipes,
        fill = function(row, e)
            row.icon:SetTexture(RecipeIcon(e.id))
            row.cols.name:SetText(ns.QualityName(e))
            LevelCells(row, e)
            local n = 0
            for _ in pairs(e.crafters) do n = n + 1 end
            row.cols.n:SetText(n)
        end,
        onEnter = function(row, e)
            GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
            if e.item and GameTooltip.SetItemByID then GameTooltip:SetItemByID(e.item)
            elseif GameTooltip.SetSpellByID then GameTooltip:SetSpellByID(e.id)
            else GameTooltip:AddLine(e.name) end
            GameTooltip:AddLine(" ")
            GameTooltip:AddLine((e.prof or "") .. " - clic : voir les artisans", .4, .8, 1)
            GameTooltip:Show()
        end,
        onClick = function(row, e, btn)
            if btn == "RightButton" then
                UI.ContextMenu(row, e.name, { { text = "Commander cet objet", func = function() GoOrder(e.id) end } })
                return
            end
            state.recipe = (state.recipe ~= e.id) and e.id or nil
            page.Refresh()
        end,
    })
    recipeList:SetPoint("TOPLEFT", 0, 0)

    local rx = 346
    local crafterTitle = UI.Label(artisans, "", "GameFontNormal", "TOPLEFT", rx, -2)
    crafterTitle:SetWidth(330)
    crafterTitle:SetJustifyH("LEFT")
    crafterTitle:SetWordWrap(false)
    local availDD = UI.Dropdown(artisans, 150, function()
        local items = {}
        for _, a in ipairs(AVAIL) do items[#items + 1] = { text = a[2], value = a[1], selected = state.avail == a[1] } end
        return items
    end, function(v) state.avail = v; page.Refresh() end)
    state.avail = "all"
    availDD:SetPoint("TOPRIGHT", -24, 2)

    local crafterList = UI.CreateList(artisans, {
        cols = {
            { key = "name", title = "Artisan", w = 120 }, { key = "prof", title = "Métier", w = 170 },
            { key = "n", title = "Recettes", w = 52, justify = "CENTER" }, { key = "next", title = "Dispo", w = 78 },
            { key = "status", title = "Statut", w = 64 },
        },
        rows = 18,
        onSort = function(col)
            if crafterSort.key == col.key then crafterSort.asc = not crafterSort.asc
            else crafterSort.key, crafterSort.asc = col.key, not CRAFTER_DESC[col.key] end
            page.Refresh()
        end,
        fill = function(row, e)
            row.cols.name:SetText(UI.ClassIcon(e.class) .. " |c" .. ns.ClassColor(e.class) .. e.short .. "|r")
            local p = e.craftProf
            local n = 0
            if e.allProfs then
                row.cols.prof:SetText(ns.ProfsText(e.rec, true))
                for _, pp in ipairs(e.rec.profs or {}) do
                    if pp.primary then n = n + ns.RecipeCount(e.guid, pp.name) end
                end
            else
                row.cols.prof:SetText(p and format("%s %d", p.name, p.rank or 0) or (e.craftProfName or "-"))
                n = e.craftProfName and ns.RecipeCount(e.guid, e.craftProfName) or 0
            end
            row.cols.n:SetText(n > 0 and n or "-")
            row.cols.next:SetText(e.nextText or "|cff777777-")
            row.cols.status:SetText(ns.StatusText(e.m))
        end,
        onEnter = function(row, e) UI.EntryTooltip(row, e) end,
        onClick = function(row, e, btn)
            if btn ~= "RightButton" then return end
            local extra = {}
            local idx = ns.GetRecipeIndex()
            local sel = state.recipe and idx.byID[state.recipe]
            if sel then
                extra[1] = { text = format("Lui commander : %s", sel.name), func = function() GoOrder(sel.id, e.guid) end }
            end
            UI.MemberMenu(row, e.name, extra)
        end,
    })
    crafterList:SetPoint("TOPLEFT", rx, -24)

    local orderBtn = UI.Button(artisans, "Commander", 120, 22, function() GoOrder(state.recipe) end)
    orderBtn:SetPoint("TOPLEFT", rx, -24 - crafterList:GetHeight() - 8)

    ---------------------------------------------------------------- vue Commandes : nouvelle commande
    UI.Label(orders, "Nouvelle commande", "GameFontNormal", "TOPLEFT", 2, -2)
    local itemList = UI.CreateList(orders, {
        cols = {
            { key = "name", title = "Objet", w = 210, icon = true },
            { key = "lvl", title = "Niv", w = 34, justify = "CENTER" },
            { key = "ilvl", title = "iLvl", w = 42, justify = "CENTER" },
            { key = "prof", title = "Métier", w = 100 },
        },
        rows = 7,
        keyOf = function(e) return e.id end,
        onSort = SortRecipes,
        fill = function(row, e)
            row.icon:SetTexture(RecipeIcon(e.id))
            row.cols.name:SetText(ns.QualityName(e))
            LevelCells(row, e)
            row.cols.prof:SetText("|cffcccccc" .. (e.prof or ""))
        end,
        onEnter = function(row, e)
            GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
            if e.item and GameTooltip.SetItemByID then GameTooltip:SetItemByID(e.item) else GameTooltip:AddLine(e.name) end
            GameTooltip:Show()
        end,
        onClick = function(row, e)
            state.recipe = e.id
            state.target = "prof"
            page.Refresh()
        end,
    })
    itemList:SetPoint("TOPLEFT", 0, -18)

    local dy = -18 - itemList:GetHeight() - 8
    local itemIcon = orders:CreateTexture(nil, "ARTWORK")
    itemIcon:SetSize(36, 36)
    itemIcon:SetPoint("TOPLEFT", 4, dy)
    local itemName = UI.Label(orders, "", "GameFontHighlightLarge", "TOPLEFT", itemIcon, "TOPRIGHT", 8, -1)
    itemName:SetWidth(360)
    itemName:SetJustifyH("LEFT")
    itemName:SetWordWrap(false)
    local itemSub = UI.Label(orders, "", "GameFontHighlightSmall", "TOPLEFT", itemName, "BOTTOMLEFT", 0, -3)

    local matsTitle = UI.Label(orders, "", "GameFontNormal", "TOPLEFT", 4, dy - 44)
    -- 2 colonnes de 6 composants : nom, puis ce que j'ai (sacs + banque) et la banque de guilde
    local matRows, matHeads = {}, {}
    for c = 0, 1 do
        local x = 8 + c * 206
        local hm = UI.Label(orders, "|cff33ff33Moi|r", "GameFontDisableSmall", "TOPLEFT", x + 136, dy - 48)
        local hg = UI.Label(orders, "|cff66bbffGB|r", "GameFontDisableSmall", "TOPLEFT", x + 170, dy - 48)
        matHeads[#matHeads + 1] = hm; matHeads[#matHeads + 1] = hg
        for i = 1, 6 do
            local y = dy - 62 - (i - 1) * 14
            local r = {}
            r.name = UI.Label(orders, "", "GameFontHighlightSmall", "TOPLEFT", x, y)
            r.name:SetWidth(132); r.name:SetJustifyH("LEFT"); r.name:SetWordWrap(false)
            r.mine = UI.Label(orders, "", "GameFontHighlightSmall", "TOPLEFT", x + 132, y)
            r.mine:SetWidth(32); r.mine:SetJustifyH("RIGHT")
            r.gb = UI.Label(orders, "", "GameFontHighlightSmall", "TOPLEFT", x + 164, y)
            r.gb:SetWidth(34); r.gb:SetJustifyH("RIGHT")
            matRows[#matRows + 1] = r
        end
    end
    local function ClearMats(first)
        for i, r in ipairs(matRows) do
            r.name:SetText(i == 1 and first or ""); r.mine:SetText(""); r.gb:SetText("")
        end
        for _, h in ipairs(matHeads) do h:SetShown(false) end
    end
    local matsVia = UI.Label(orders, "", "GameFontDisableSmall", "TOPLEFT", 8, dy - 150)
    matsVia:SetWidth(408); matsVia:SetJustifyH("LEFT"); matsVia:SetWordWrap(false)

    local fy = dy - 168
    UI.Label(orders, "Quantité", "GameFontNormalSmall", "TOPLEFT", 4, fy - 4)
    local qty = UI.EditBox(orders, 40, 4)
    qty:SetNumeric(true)
    qty:SetText("1")
    qty:SetPoint("TOPLEFT", 64, fy)
    UI.Label(orders, "Commission", "GameFontNormalSmall", "TOPLEFT", 124, fy - 4)
    local com = UI.EditBox(orders, 60, 6)
    com:SetNumeric(true)
    com:SetText("0")
    com:SetPoint("TOPLEFT", 200, fy)
    UI.Label(orders, "po", "GameFontHighlightSmall", "TOPLEFT", 266, fy - 4)

    local function TargetItems()
        local items = {}
        local idx = ns.GetRecipeIndex()
        local e = state.recipe and idx.byID[state.recipe]
        local byGUID = Entries()
        if e then
            local _, n = ns.ProfessionMembers(e.prof)
            items[#items + 1] = { text = format("Tous les %s (%d)", ns.ProfPlural(e.prof), n), value = "prof", selected = state.target == "prof" }
            for guid in pairs(e.crafters) do
                local who = byGUID[guid]
                if who and guid ~= ns.MyGUID() then
                    items[#items + 1] = { text = who.short, value = "guid:" .. guid, selected = state.target == "guid:" .. guid }
                end
            end
        else
            items[1] = { text = "Choisis d'abord un objet", value = "prof", selected = true }
        end
        return items
    end
    UI.Label(orders, "Pour", "GameFontNormalSmall", "TOPLEFT", 4, fy - 32)
    local targetDD = UI.Dropdown(orders, 200, TargetItems, function(v) state.target = v; page.Refresh() end)
    targetDD:SetPoint("TOPLEFT", 40, fy - 26)
    local durDD = UI.Dropdown(orders, 120, function()
        local items = {}
        for _, d in ipairs(DURATIONS) do items[#items + 1] = { text = d[2], value = d[1], selected = state.duration == d[1] } end
        return items
    end, function(v) state.duration = v; page.Refresh() end)
    durDD:SetPoint("LEFT", targetDD, "RIGHT", 10, 0)

    local send = UI.Button(orders, "Envoyer", 110, 24)
    send:SetPoint("TOPLEFT", 4, fy - 58)
    local sendHint = UI.Label(orders, "", "GameFontDisableSmall", "LEFT", send, "RIGHT", 8, 0)
    sendHint:SetWidth(210)
    sendHint:SetJustifyH("LEFT")

    local function UpdateMats()
        local q = math.max(1, tonumber(qty:GetText()) or 1)
        if not state.recipe then
            matsTitle:SetText(""); ClearMats(""); matsVia:SetText("")
            return
        end
        matsTitle:SetText(format("Composants x%d", q))
        local lines, via, complete, list = ns.Mats.Lines(state.recipe, q)
        if not lines then
            ClearMats("|cff999999Chargement...|r"); matsVia:SetText("")
            return
        end
        ClearMats("")
        for _, h in ipairs(matHeads) do h:SetShown(#list > 0) end
        for i, row in ipairs(matRows) do
            local m = list[i]
            if m then
                local icon = ns.ItemIcon(m.item)
                row.name:SetText(format("%s|cffffffff%d|r %s", icon and ("|T" .. icon .. ":12|t ") or "", m.qty,
                    ns.ItemName(m.item) or ("#" .. m.item)))
                -- vert : j'ai tout ; jaune : avec la banque de guilde ça passe ; gris : rien
                local mc = m.mine >= m.qty and "|cff33ff33" or (m.mine > 0 and "|cffffd100" or "|cff777777")
                row.mine:SetText(mc .. m.mine)
                local gc = m.gb > 0 and ((m.mine + m.gb >= m.qty) and "|cff66bbff" or "|cffffd100") or "|cff777777"
                row.gb:SetText(gc .. m.gb)
            end
        end
        local txt = #via > 0 and ("via " .. table.concat(via, ", ")) or ""
        if #list > #matRows then txt = format("+%d autres", #list - #matRows) .. (txt ~= "" and " - " .. txt or "") end
        if not complete then txt = txt .. (txt ~= "" and " - " or "") .. "chargement..." end
        matsVia:SetText(txt)
    end
    qty:HookScript("OnTextChanged", UpdateMats)

    send:SetScript("OnClick", function()
        local idx = ns.GetRecipeIndex()
        local e = state.recipe and idx.byID[state.recipe]
        if not e then
            ns.Print("Choisis un objet dans la liste : seuls les objets qu'un membre sait fabriquer peuvent être commandés.")
            return
        end
        local prof, tguid, tname = e.prof or "", "", ""
        local g = state.target:match("^guid:(.+)$")
        if g then
            tguid = g
            local who = Entries()[g]
            tname = who and who.name or ""
        end
        local o = ns.CreateOrder(e.id, e.name, tonumber(qty:GetText()) or 1, tonumber(com:GetText()) or 0,
            prof, tguid, tname, state.duration)
        ns.Print(format("Commande envoyée aux %s : %s x%d.", tname ~= "" and ns.ShortName(tname) or ns.ProfPlural(prof), o.item, o.qty))
        state.orderFilter = "mine"
        page.Refresh()
    end)

    ---------------------------------------------------------------- vue Commandes : liste
    local ox = 430
    local filterDD = UI.Dropdown(orders, 200, function()
        local items = {}
        for _, f in ipairs(ORDER_FILTERS) do items[#items + 1] = { text = f[2], value = f[1], selected = state.orderFilter == f[1] } end
        return items
    end, function(v) state.orderFilter = v; page.Refresh() end)
    filterDD:SetPoint("TOPLEFT", ox, 0)

    local function Actions(o)
        local me, list = ns.MyGUID(), {}
        local active = (o.status == "open" or o.status == "claimed") and not ns.OrderExpired(o)
        if o.cguid ~= me then list[#list + 1] = { text = "Chuchoter au client", func = function() UI.Whisper(o.cname) end } end
        if o.kname ~= "" and o.kguid ~= me then list[#list + 1] = { text = "Chuchoter à l'artisan", func = function() UI.Whisper(o.kname) end } end
        if active then
            if o.cguid == me then
                list[#list + 1] = { text = "Annuler la commande", key = "cancel", label = "Annuler" }
            elseif o.status == "claimed" and o.kguid == me then
                list[#list + 1] = { text = "Marquer comme terminée", key = "done", label = "Terminer" }
                list[#list + 1] = { text = "Ne plus s'en occuper", key = "release" }
            elseif o.status == "open" and (o.tguid == "" or o.tguid == me) then
                list[#list + 1] = { text = "Je m'en occupe", key = "claim", label = "Prendre" }
            end
        end
        return list
    end
    local function Do(o, key)
        ns.OrderAction(o, key)
        if key == "claim" then UI.Whisper(o.cname) end -- on se parle tout de suite
        page.Refresh()
    end

    local orderList = UI.CreateList(orders, {
        cols = {
            { key = "item", title = "Objet", w = 150, icon = true }, { key = "qty", title = "Qté", w = 32, justify = "CENTER" },
            { key = "client", title = "Client", w = 80 }, { key = "status", title = "Statut", w = 70 },
            { key = "act", title = "", w = 90 },
        },
        rows = 20,
        action = { w = 84, onClick = function(o)
            if not o then return end
            for _, a in ipairs(Actions(o)) do
                if a.label then Do(o, a.key); return end
            end
        end },
        fill = function(row, o)
            row.icon:SetTexture(o.recipe > 0 and RecipeIcon(o.recipe) or "Interface\\Icons\\INV_Misc_Note_01")
            local mine = o.status == "open" and ns.OrderForMe(o)
            row.cols.item:SetText((mine and "|cff33ff33" or "") .. o.item)
            row.cols.qty:SetText(o.qty)
            row.cols.client:SetText(ns.ShortName(o.cname))
            row.cols.status:SetText(ns.ORDER_STATUS[o.status] or o.status)
            row.cols.act:SetText("")
            local label
            for _, a in ipairs(Actions(o)) do if a.label then label = a.label; break end end
            row.action:SetShown(label ~= nil)
            if label then row.action:SetText(label) end
        end,
        onEnter = function(row, o) OrderTooltip(row, o) end,
        onClick = function(row, o, btn)
            if btn ~= "RightButton" then return end
            local entries = {}
            for _, a in ipairs(Actions(o)) do
                entries[#entries + 1] = { text = a.text, func = a.func or function() Do(o, a.key) end }
            end
            UI.ContextMenu(row, o.item, entries)
        end,
    })
    orderList:SetPoint("TOPLEFT", ox, -30)

    ---------------------------------------------------------------- rafraîchissement
    page.Refresh = function()
        export:SetShown(ns.IsGM())
        profDD.Refresh()
        artisans:SetShown(state.view == "artisans")
        orders:SetShown(state.view == "orders")
        if state.view == "artisans" then viewArtisans:LockHighlight(); viewOrders:UnlockHighlight()
        else viewOrders:LockHighlight(); viewArtisans:UnlockHighlight() end
        local n = CountForMe()
        viewOrders:SetText(n > 0 and format("Commandes |cff33ff33(%d)|r", n) or "Commandes")

        local idx = ns.GetRecipeIndex()
        local selected = state.recipe and idx.byID[state.recipe]
        local recipes = FilteredRecipes()
        local noRecipeText = #idx.list == 0
            and "Aucune recette partagée.\nChaque artisan doit ouvrir son métier une fois."
            or "Aucun objet ne correspond."

        if state.view == "artisans" then
            recipeList.selected = state.recipe
            recipeList:SetItems(recipes, noRecipeText)

            local byGUID = Entries()
            local crafters = {}
            local profName = selected and selected.prof or state.prof
            local function add(e)
                e.lshort = e.short:lower()
                e.craftProfName = profName
                e.craftProf = profName and ProfOf(e, profName) or nil
                e.allProfs = (profName == nil) and e.rec ~= nil
                local ok = true
                if state.avail == "online" then ok = e.m and e.m.online
                elseif state.avail == "now" then ok = e.nextHours == 0
                elseif state.avail == "today" then ok = e.nextHours ~= nil and e.nextHours < 24 end
                if ok then crafters[#crafters + 1] = e end
            end
            if selected then
                for guid in pairs(selected.crafters) do if byGUID[guid] then add(byGUID[guid]) end end
            else
                for _, e in pairs(byGUID) do
                    if e.rec then
                        local has
                        if state.prof then has = ProfOf(e, state.prof) or ns.RecipeCount(e.guid, state.prof) > 0
                        else has = ns.ProfsText(e.rec, true) ~= "" end
                        if has then add(e) end
                    end
                end
            end
            -- niveau de métier (ou le plus haut de ses métiers principaux) et nombre de recettes
            local function rankOf(e)
                if e.craftProf then return e.craftProf.rank or 0 end
                local best = 0
                for _, pp in ipairs(e.rec and e.rec.profs or {}) do
                    if pp.primary and (pp.rank or 0) > best then best = pp.rank end
                end
                return best
            end
            local function countOf(e)
                if e.craftProfName then return ns.RecipeCount(e.guid, e.craftProfName) end
                local n = 0
                for _, pp in ipairs(e.rec and e.rec.profs or {}) do
                    if pp.primary then n = n + ns.RecipeCount(e.guid, pp.name) end
                end
                return n
            end
            local function value(e, key)
                if key == "prof" then return rankOf(e)
                elseif key == "n" then return countOf(e)
                elseif key == "next" then return e.nextHours or 999
                elseif key == "status" then return e.m and (e.m.online and -1 or (e.m.lastOnline or 0)) or 0
                end
                return e.lshort
            end
            local key, asc = crafterSort.key, crafterSort.asc
            table.sort(crafters, function(a, b)
                if key then
                    local va, vb = value(a, key), value(b, key)
                    if va ~= vb then if asc then return va < vb else return va > vb end end
                    return a.lshort < b.lshort
                end
                local oa, ob = a.m and a.m.online or false, b.m and b.m.online or false
                if oa ~= ob then return oa end
                local na, nb = a.nextHours or 999, b.nextHours or 999
                if na ~= nb then return na < nb end
                return a.lshort < b.lshort
            end)
            crafterList:SetItems(crafters, "Aucun artisan.")
            crafterTitle:SetText(format("Artisans : |cffffffff%s|r (%d)", selected and selected.name or state.prof or "tous les métiers", #crafters))
            availDD.Refresh()
            orderBtn:SetEnabled(selected ~= nil)
        else
            itemList.selected = state.recipe
            itemList:SetItems(recipes, state.searchRaw ~= "" and "Personne ne sait le fabriquer." or noRecipeText)
            if selected then
                itemIcon:SetTexture(RecipeIcon(selected.id))
                itemName:SetText(selected.name)
                local _, nProf = ns.ProfessionMembers(selected.prof)
                local nCraft = 0
                for _ in pairs(selected.crafters) do nCraft = nCraft + 1 end
                itemSub:SetText(format("%s - %d %s, dont %d avec la recette", selected.prof or "?", nProf, ns.ProfPlural(selected.prof), nCraft))
                send:Enable()
            else
                itemIcon:SetTexture("Interface\\Icons\\INV_Misc_QuestionMark")
                itemName:SetText("|cff999999Aucun objet choisi|r")
                itemSub:SetText("|cff999999Cherche puis choisis un objet.|r")
                send:Disable()
            end
            UpdateMats()
            targetDD.Refresh()
            durDD.Refresh()
            filterDD.Refresh()
            local who = ""
            if selected then
                who = state.target:match("^guid:") and "Prévenu : cet artisan." or ("Prévenus : les " .. ns.ProfPlural(selected.prof) .. ".")
            end
            sendHint:SetText(who)
            local emptyTexts = {
                open = "Aucune commande ouverte.",
                mine = "Aucune commande.",
                history = "Aucun historique.",
            }
            orderList:SetItems(FilteredOrders(), emptyTexts[state.orderFilter])
        end
    end
end

table.insert(ns.PAGES, { key = "crafts", title = "Métiers", order = 3, build = Build })
