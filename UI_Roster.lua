-- CinisSync - Onglet « Roster » : la semaine de la guilde (dispos + calendrier en jeu) et la liste des membres
local ADDON, ns = ...
local UI = ns.UI
local format, floor = string.format, math.floor

local MONTHS = { "janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc." }
local EVENT_TYPES = {
    GUILD_EVENT = "Événement de guilde",
    GUILD_ANNOUNCEMENT = "Annonce de guilde",
    PLAYER = "Événement",
    COMMUNITY_EVENT = "Événement de communauté",
}

local state = {
    week = 0, slot = nil, role = "all", show = "active", search = "",
    sortKey = "status", sortAsc = true,
}
local SHOW = {
    { "all", "Tous les membres" }, { "active", "Actifs (< 14 j)" }, { "online", "En ligne" }, { "addon", "Avec CinisSync" },
}
local ROLES = { { "all", "Tous les rôles" }, { "T", "Tanks" }, { "H", "Soigneurs" }, { "D", "DPS" } }

local COLS = {
    { key = "name",   title = "Nom",     w = 170 },
    { key = "class",  title = "Classe",  w = 96 },
    { key = "main",   title = "Main",    w = 100 },
    { key = "off",    title = "Off",     w = 100 },
    { key = "level",  title = "Niv",     w = 40,  justify = "CENTER", desc = true },
    { key = "status", title = "Statut",  w = 78 },
    { key = "ony",    title = "Ony",     w = 40,  justify = "CENTER", desc = true },
    { key = "gm",     title = "Message (GM / offi)", w = 170 },
}
local ROLE_ORDER = { T = 1, H = 2, D = 3 }

local function RoleCell(role)
    if not role then return "|cff777777-" end
    return ns.ROLE_ICON[role] .. " " .. ns.ROLE_LABEL[role]
end

local function SortValue(e, key)
    if key == "name" then return e.lshort
    elseif key == "level" then return e.level > 0 and e.level or nil
    elseif key == "class" then return e.classLoc and e.classLoc:lower() or nil
    elseif key == "main" then return e.mainRole and ROLE_ORDER[e.mainRole] or nil
    elseif key == "off" then return e.offRole and ROLE_ORDER[e.offRole] or nil
    elseif key == "gm" then
        local w = ns.Wish.Get(e.guid)
        return w and w.text:lower() or nil
    elseif key == "status" then return e.m and (e.m.online and -1 or e.m.lastOnline)
    elseif key == "ony" then
        local st = ns.Stats.Of(e.rec)
        return st and st.o
    end
end

local function Passes(e)
    local m, r = e.m, e.rec
    if state.show == "active" and m and not m.online and (m.lastOnline or 0) > 14 * 24 then return false end
    if state.show == "online" and not (m and m.online) then return false end
    if state.show == "addon" and not r then return false end
    if state.role ~= "all" and e.mainRole ~= state.role and e.offRole ~= state.role then return false end
    if state.search ~= "" then
        if not e.hay then
            e.hay = table.concat({ e.short, e.classLoc or "", m and m.rank or "", r and r.spec or "",
                r and ns.ProfsText(r, false) or "", r and r.note or "", r and ns.RolesText(r.roles) or "" }, " "):lower()
        end
        if not e.hay:find(state.search, 1, true) then return false end
    end
    return true
end

-- Décompte par main spé (l'off spé n'est pas comptée deux fois)
local function RoleCounts(list)
    local t, h, d = 0, 0, 0
    for _, e in ipairs(list) do
        if e.mainRole == "T" then t = t + 1 elseif e.mainRole == "H" then h = h + 1 elseif e.mainRole == "D" then d = d + 1 end
    end
    return t, h, d
end

local function SlotText(s)
    return format("%s %dh", ns.DAYS_LONG[floor(s / 24) + 1], s % 24)
end

local function Build(page, top)
    local entries, people, events, dates = {}, {}, {}, {}

    -- Barre du haut : semaine, calendrier, filtres
    local prev = CreateFrame("Button", nil, top)
    prev:SetSize(26, 26)
    prev:SetPoint("LEFT", 0, 0)
    prev:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Up")
    prev:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Down")
    prev:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-PrevPage-Disabled")
    prev:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    local weekLabel = UI.Label(top, "", "GameFontNormal", "LEFT", prev, "RIGHT", 2, 0)
    weekLabel:SetWidth(150)
    local nextB = CreateFrame("Button", nil, top)
    nextB:SetSize(26, 26)
    nextB:SetPoint("LEFT", weekLabel, "RIGHT", 2, 0)
    nextB:SetNormalTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Up")
    nextB:SetPushedTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Down")
    nextB:SetDisabledTexture("Interface\\Buttons\\UI-SpellbookIcon-NextPage-Disabled")
    nextB:SetHighlightTexture("Interface\\Buttons\\UI-Common-MouseHilight", "ADD")
    prev:SetScript("OnClick", function() state.week = state.week - 1; page.Refresh() end)
    nextB:SetScript("OnClick", function() state.week = state.week + 1; page.Refresh() end)
    local today = UI.Button(top, "Aujourd'hui", 84, 22, function() state.week = 0; page.Refresh() end)
    today:SetPoint("LEFT", nextB, "RIGHT", 4, 0)
    local calBtn = UI.Button(top, "Calendrier", 90, 22, function() ns.Cal.OpenNative() end)
    calBtn:SetPoint("LEFT", today, "RIGHT", 4, 0)

    local search = UI.SearchBox(top, 130, "Rechercher...", function(t)
        state.search = t:lower()
        page.Refresh(true)
    end)
    search:SetPoint("RIGHT", -4, 0)
    local showDD = UI.Dropdown(top, 128, function()
        local items = {}
        for _, s in ipairs(SHOW) do items[#items + 1] = { text = s[2], value = s[1], selected = state.show == s[1] } end
        return items
    end, function(v) state.show = v; page.Refresh(true) end)
    showDD:SetPoint("RIGHT", search, "LEFT", -8, 0)
    local roleDD = UI.Dropdown(top, 110, function()
        local items = {}
        for _, s in ipairs(ROLES) do items[#items + 1] = { text = s[2], value = s[1], selected = state.role == s[1] } end
        return items
    end, function(v) state.role = v; page.Refresh(true) end)
    roleDD:SetPoint("RIGHT", showDD, "LEFT", -4, 0)

    -- Grille de la semaine
    local grid = UI.CreateGrid(page, 26, 20, true)
    grid:SetPoint("TOPLEFT", 0, 0)
    page.grid = grid

    local hovered
    grid:SetScript("OnUpdate", function(self)
        local s = self:IsMouseOver() and self:SlotAtCursor() or nil
        if s == hovered then return end
        hovered = s
        if not s then GameTooltip:Hide(); return end
        local list = people[s] or {}
        local dt = dates[floor(s / 24)]
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
        GameTooltip:AddLine(format("%s %d %s, %dh-%dh", ns.DAYS_LONG[floor(s / 24) + 1], dt and dt.day or 0,
            dt and MONTHS[dt.month] or "", s % 24, s % 24 + 1))
        for _, ev in ipairs(events) do
            if ev.slot == s then
                GameTooltip:AddLine(format("|cffffd100%02dh%02d  %s|r", ev.hour, ev.minute, ev.title))
            end
        end
        GameTooltip:AddLine(format("%d disponible(s)", #list), 1, 1, 1)
        if #list > 0 then
            local t, h, d = RoleCounts(list)
            GameTooltip:AddLine(format("%s %d   %s %d   %s %d", ns.ROLE_ICON.T, t, ns.ROLE_ICON.H, h, ns.ROLE_ICON.D, d), 1, 1, 1)
            for i, e in ipairs(list) do
                if i > 25 then GameTooltip:AddLine(format("... et %d autres", #list - 25), .7, .7, .7); break end
                local r = e.rec
                GameTooltip:AddDoubleLine(UI.ClassIcon(e.class) .. " |c" .. ns.ClassColor(e.class) .. e.short .. "|r",
                    (e.mainRole and ns.ROLE_ICON[e.mainRole] or "") .. (e.offRole and (" > " .. ns.ROLE_ICON[e.offRole]) or ""), 1, 1, 1, .8, .8, .8)
            end
        end
        GameTooltip:AddLine("Clic : qui est dispo", .4, .8, 1)
        GameTooltip:Show()
    end)
    grid:SetScript("OnLeave", function() hovered = nil; GameTooltip:Hide() end)
    grid:SetScript("OnMouseDown", function(self)
        local s = self:SlotAtCursor()
        if not s then return end
        state.slot = (state.slot ~= s) and s or nil
        page.Refresh()
    end)

    -- Événements du calendrier
    local panelX = grid:GetWidth() + 10
    UI.Label(page, "Événements", "GameFontNormal", "TOPLEFT", panelX, -2)
    local evButtons = {}
    for i = 1, 7 do
        local b = CreateFrame("Button", nil, page)
        b:SetSize(196, 18)
        b:SetPoint("TOPLEFT", panelX, -18 - (i - 1) * 19)
        b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.text = UI.Label(b, "", "GameFontHighlightSmall", "LEFT", 2, 0)
        b.text:SetWidth(192)
        b.text:SetJustifyH("LEFT")
        b.text:SetWordWrap(false)
        local function tooltip(self)
            local ev = self.ev
            if not ev then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(ev.title, 1, .82, 0)
            GameTooltip:AddLine(EVENT_TYPES[ev.ctype] or ev.ctype, .8, .8, .8)
            GameTooltip:AddLine(format("%s %02dh%02d", ns.DAYS_LONG[ev.day + 1], ev.hour, ev.minute), 1, 1, 1)
            local inv = ns.Cal.invites[ev.key]
            if inv then
                GameTooltip:AddLine(format("|cff33ff33%d inscrits|r  -  |cffffd100%d incertains|r  -  |cffff6666%d absents|r  -  %d en attente",
                    inv.yes, inv.maybe, inv.no, inv.pending))
                local shown = 0
                for _, n in ipairs(inv.names) do
                    if n.status == "yes" and shown < 20 then
                        shown = shown + 1
                        GameTooltip:AddLine("|c" .. ns.ClassColor(n.class) .. ns.ShortName(n.name) .. "|r")
                    end
                end
            else
                GameTooltip:AddLine("Clic : charger les inscriptions", .4, .8, 1)
            end
            local avail = people[ev.slot] and #people[ev.slot] or 0
            GameTooltip:AddLine(format("%d membre(s) disponible(s) à cette heure", avail), .6, 1, .6)
            GameTooltip:AddLine("Clic droit : ouvrir le calendrier", .4, .8, 1)
            GameTooltip:Show()
        end
        b:SetScript("OnEnter", tooltip)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b:SetScript("OnClick", function(self, btn)
            if not self.ev then return end
            if btn == "RightButton" then ns.Cal.OpenNative(); return end
            state.slot = self.ev.slot
            page.Refresh()
            ns.Cal.LoadInvites(self.ev, function()
                if self:IsMouseOver() then tooltip(self) end
            end)
        end)
        evButtons[i] = b
    end
    local evEmpty = UI.Label(page, "", "GameFontDisableSmall", "TOPLEFT", panelX, -22)
    evEmpty:SetWidth(196)
    evEmpty:SetJustifyH("LEFT")

    -- Liste des membres
    local listY = -grid:GetHeight() - 6
    local selLabel = UI.Label(page, "", "GameFontNormal", "TOPLEFT", 2, listY)
    local clearSel = UI.Button(page, "Toute la semaine", 130, 20, function() state.slot = nil; page.Refresh() end)
    clearSel:SetPoint("LEFT", selLabel, "RIGHT", 10, 0)

    local list = UI.CreateList(page, {
        cols = COLS, rows = 12,
        onSort = function(col)
            if state.sortKey == col.key then state.sortAsc = not state.sortAsc
            else state.sortKey, state.sortAsc = col.key, not col.desc end
            page.Refresh(true)
        end,
        fill = function(row, e)
            local r, m = e.rec, e.m
            local dim = r and "" or "|cff777777"
            local c = row.cols
            c.name:SetText(UI.ClassIcon(e.class) .. " |c" .. ns.ClassColor(e.class) .. e.short .. "|r"
                .. (e.alts > 0 and format(" |cff999999(%d alt%s)|r", e.alts, e.alts > 1 and "s" or "") or ""))
            c.class:SetText(dim .. (e.classLoc or ""))
            c.main:SetText(r and RoleCell(e.mainRole) or "|cff777777Pas de CinisSync")
            c.off:SetText(r and RoleCell(e.offRole) or "")
            c.level:SetText(e.level > 0 and e.level or "")
            c.status:SetText(ns.StatusText(m))
            -- accès Onyxia (quête d'harmonisation terminée) ; vide si le membre n'a pas encore la 1.7
            local st = ns.Stats.Of(r)
            c.ony:SetText(not (st and st.o) and "" or st.o == 1 and "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
                or "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14|t")
            local wish = ns.Wish.Get(e.guid)
            c.gm:SetText(wish and ("|cfff2f299" .. wish.text) or "")
        end,
        onEnter = function(row, e) UI.EntryTooltip(row, e) end,
        onClick = function(row, e, btn)
            if btn ~= "RightButton" then return end
            local extra = { { text = "Voir la fiche", func = function() ns.ShowCard(e.guid) end } }
            -- maître de guilde : corriger le personnage principal
            if ns.IsGM() then
                local over = ns.Mains.Override(e.guid)
                extra[#extra + 1] = { text = "|cffff8c1aMain :|r rattacher à un autre personnage...",
                    func = function() ns.Mains.AskMain(e.guid, e.name) end }
                if e.mainGUID then
                    extra[#extra + 1] = { text = "|cffff8c1aMain :|r en faire un personnage principal",
                        func = function() ns.Mains.Set(e.guid, "") end }
                end
                for _, a in ipairs(ns.AltsOf(e.guid)) do
                    extra[#extra + 1] = { text = "|cffff8c1aAlt :|r détacher " .. a.short,
                        func = function() ns.Mains.Set(a.guid, "") end }
                end
                if over then
                    extra[#extra + 1] = { text = "|cffff8c1aMain :|r rendre le choix au joueur",
                        func = function() ns.Mains.Set(e.guid, "-") end }
                end
            end
            UI.MemberMenu(row, e.name, extra)
        end,
    })
    list:SetPoint("TOPLEFT", 0, listY - 20)

    -- Rafraîchissement
    page.Refresh = function()
        if list.headers.gm then list.headers.gm:SetShown(ns.IsStaff()) end
        dates = ns.Cal.WeekDates(state.week)
        local d0, d6 = dates[0], dates[6]
        weekLabel:SetText(format("%d %s - %d %s", d0.day, MONTHS[d0.month], d6.day, MONTHS[d6.month]))
        for d = 0, 6 do grid.dayLabels[d]:SetText(format("%s %d", ns.DAYS[d + 1], dates[d].day)) end
        roleDD.Refresh(); showDD.Refresh()

        entries = ns.BuildEntries()
        local off = ns.TZOffset()
        local shown = {}
        people = {}
        for s = 0, 167 do people[s] = {} end
        local maxCount = 0
        for _, e in ipairs(entries) do
            e.lshort = e.short:lower()
            if Passes(e) then
                shown[#shown + 1] = e
                local r = e.rec
                local hex = r and ns.AvailFor(r, state.week)
                if hex and ns.HasAvail(hex) then
                    local m = ns.DecodeMask(hex)
                    for s = 0, 167 do
                        if m[(s - off) % 168] then
                            local l = people[s]
                            l[#l + 1] = e
                            if #l > maxCount then maxCount = #l end
                        end
                    end
                end
            end
        end
        for s = 0, 167 do
            local n = #people[s]
            local t = maxCount > 0 and n / maxCount or 0
            if n == 0 then
                grid.cells[s]:SetColorTexture(.12, .12, .12, .9)
                grid.texts[s]:SetText("")
            else
                grid.cells[s]:SetColorTexture(.1 + .1 * t, .25 + .6 * t, .15 + .15 * t, .95)
                grid.texts[s]:SetText(n)
            end
            grid.marks[s]:Hide()
            table.sort(people[s], function(a, b) return a.lshort < b.lshort end)
        end
        grid:MarkNow(state.week == 0)
        grid:Select(state.slot)

        -- calendrier
        events = ns.Cal.WeekEvents(dates)
        for _, ev in ipairs(events) do grid.marks[ev.slot]:Show() end
        for i, b in ipairs(evButtons) do
            local ev = events[i]
            b.ev = ev
            if ev then
                b.text:SetText(format("|cffffd100%s %02dh%02d|r  %s", ns.DAYS[ev.day + 1], ev.hour, ev.minute, ev.title))
                b:Show()
            else
                b:Hide()
            end
        end
        if not ns.Cal.Available() then
            evEmpty:SetText("Calendrier indisponible sur ce client.")
        elseif #events == 0 then
            evEmpty:SetText("Aucun événement.")
        else
            evEmpty:SetText(#events > #evButtons and format("\n\n\n\n\n\n\n\n+ %d autres événements", #events - #evButtons) or "")
        end

        -- liste
        local items
        if state.slot then
            items = {}
            for _, e in ipairs(people[state.slot]) do items[#items + 1] = e end
            local t, h, d = RoleCounts(items)
            selLabel:SetText(format("Disponibles %s : %d   %s %d  %s %d  %s %d", SlotText(state.slot), #items,
                ns.ROLE_ICON.T, t, ns.ROLE_ICON.H, h, ns.ROLE_ICON.D, d))
            clearSel:Show()
        else
            items = shown
            selLabel:SetText(format("Membres (%d)", #items))
            clearSel:Hide()
        end
        local key, asc = state.sortKey, state.sortAsc
        table.sort(items, function(a, b)
            local va, vb = SortValue(a, key), SortValue(b, key)
            if va == nil or vb == nil or va == vb then
                if va ~= nil and vb == nil then return true end
                if va == nil and vb ~= nil then return false end
                return a.lshort < b.lshort
            end
            if asc then return va < vb else return va > vb end
        end)
        list:SetItems(items, state.slot and "Personne de dispo." or "Aucun résultat.")
    end
end

table.insert(ns.PAGES, { key = "roster", title = "Roster", order = 2, build = Build })
