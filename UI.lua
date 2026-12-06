-- CinisSync - Interface : briques communes (templates Blizzard), cadre principal, export, minimap, commandes, événements
local ADDON, ns = ...

local format, floor = string.format, math.floor
local UI = {}
ns.UI = UI
ns.PAGES = {}         -- remplies par les fichiers UI_*.lua : { key, title, order, build(page, top) }
UI.W, UI.H = 900, 540
UI.DEFAULT_SCALE, UI.MIN_SCALE, UI.MAX_SCALE = 1.15, 0.7, 1.6 -- fenêtre agrandie par défaut, ajustable

---------------------------------------------------------------------------
-- Briques de base
---------------------------------------------------------------------------
function UI.Label(parent, text, font, ...)
    local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
    fs:SetText(text or "")
    if select("#", ...) > 0 then fs:SetPoint(...) end
    return fs
end

function UI.Button(parent, text, w, h, onClick)
    local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    b:SetSize(w, h or 22)
    b:SetText(text)
    if onClick then b:SetScript("OnClick", onClick) end
    return b
end

function UI.Check(parent, text, onClick)
    local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
    c:SetSize(24, 24)
    c.label = UI.Label(c, text, "GameFontHighlightSmall", "LEFT", c, "RIGHT", 1, 1)
    c:SetScript("OnClick", function(self) onClick(self:GetChecked() and true or false) end)
    return c
end

local editCount = 0
function UI.EditBox(parent, w, maxLetters)
    editCount = editCount + 1
    local e = CreateFrame("EditBox", "CinisSyncEditBox" .. editCount, parent, "InputBoxTemplate")
    e:SetSize(w, 20)
    e:SetAutoFocus(false)
    if maxLetters then e:SetMaxLetters(maxLetters) end
    e:SetScript("OnEscapePressed", e.ClearFocus)
    e:SetScript("OnEnterPressed", e.ClearFocus)
    return e
end

function UI.TryTemplate(frameType, name, parent, template)
    local ok, f = pcall(CreateFrame, frameType, name, parent, template)
    if ok and f then return f end
end

function UI.Divider(parent, w)
    local t = parent:CreateTexture(nil, "ARTWORK")
    t:SetColorTexture(1, .82, 0, .25)
    t:SetSize(w, 1)
    return t
end

-- Menu déroulant natif (WowStyle1DropdownTemplate). getItems() -> { {text, value, selected}, ... }
function UI.Dropdown(parent, width, getItems, onSelect)
    local dd = UI.TryTemplate("DropdownButton", nil, parent, "WowStyle1DropdownTemplate")
    if dd and dd.SetupMenu then
        dd:SetWidth(width)
        dd:SetupMenu(function(_, root)
            for _, it in ipairs(getItems()) do
                local value, sel = it.value, it.selected
                root:CreateRadio(it.text, function() return sel end, function() onSelect(value) end)
            end
        end)
        dd.Refresh = function() if dd.GenerateMenu then dd:GenerateMenu() end end
        return dd
    end
    -- Repli : bouton qui fait défiler les choix
    local b = UI.Button(parent, "", width, 22)
    b.Refresh = function()
        for _, it in ipairs(getItems()) do if it.selected then b:SetText(it.text) end end
    end
    b:SetScript("OnClick", function()
        local items, idx = getItems(), 0
        for i, it in ipairs(items) do if it.selected then idx = i end end
        local nextItem = items[idx % #items + 1]
        if nextItem then onSelect(nextItem.value) end
        b.Refresh()
    end)
    return b
end

-- Barre de recherche native (loupe + bouton effacer)
local searchCount = 0
function UI.SearchBox(parent, w, placeholder, onChange)
    searchCount = searchCount + 1
    local s = UI.TryTemplate("EditBox", "CinisSyncSearchBox" .. searchCount, parent, "SearchBoxTemplate")
    if s and s.Instructions then
        s:SetSize(w, 20)
        s.Instructions:SetText(placeholder)
        s:HookScript("OnTextChanged", function(self) onChange(self:GetText() or "") end)
        return s
    end
    if s then s:Hide() end
    local e = UI.EditBox(parent, w, 40)
    local ph = UI.Label(e, placeholder, "GameFontDisableSmall", "LEFT", 2, 0)
    e:SetScript("OnTextChanged", function(self)
        ph:SetShown((self:GetText() or "") == "" and not self:HasFocus())
        onChange(self:GetText() or "")
    end)
    e:SetScript("OnEditFocusGained", function() ph:Hide() end)
    e:SetScript("OnEditFocusLost", function(self) ph:SetShown((self:GetText() or "") == "") end)
    return e
end

-- En-tête de colonne natif (celui de la liste « Qui »)
function UI.ColumnHeader(parent, text, w)
    local h = UI.TryTemplate("Button", nil, parent, "WhoFrameColumnHeaderTemplate")
    if h and (h.Middle or h:GetFontString()) then
        if WhoFrameColumn_SetWidth then WhoFrameColumn_SetWidth(h, w) else h:SetWidth(w) end
        h:SetText(text)
        return h
    end
    if h then h:Hide() end
    h = CreateFrame("Button", nil, parent)
    h:SetSize(w, 22)
    local fs = UI.Label(h, text, "GameFontHighlightSmall", "LEFT", 6, 0)
    h:SetFontString(fs)
    h:SetHighlightTexture("Interface\\PaperDollInfoFrame\\UI-Character-Tab-Highlight", "ADD")
    return h
end

function UI.Money(gold)
    gold = tonumber(gold) or 0
    if gold <= 0 then return "-" end
    if GetCoinTextureString then return GetCoinTextureString(gold * 10000) end
    return gold .. " po"
end

function UI.ClassIcon(classFile, size)
    local c = CLASS_ICON_TCOORDS and classFile and CLASS_ICON_TCOORDS[classFile]
    if not c then return "" end
    size = size or 14
    return format("|TInterface\\TargetingFrame\\UI-Classes-Circles:%d:%d:0:0:256:256:%d:%d:%d:%d|t",
        size, size, c[1] * 256, c[2] * 256, c[3] * 256, c[4] * 256)
end

---------------------------------------------------------------------------
-- Liste à colonnes (FauxScrollFrame natif)
-- o = { cols = { {key, title, w, justify, icon} }, rows, rowH, fill(row, item),
--       onEnter(row, item), onClick(row, item, button), onSort(col), keyOf(item), action = { w, onClick } }
---------------------------------------------------------------------------
local listCount = 0
function UI.CreateList(parent, o)
    listCount = listCount + 1
    local L = CreateFrame("Frame", nil, parent)
    local rowH, nRows = o.rowH or 19, o.rows
    local width = 0
    for _, c in ipairs(o.cols) do width = width + c.w end
    local headerH = 24
    L:SetSize(width + 24, headerH + nRows * rowH)
    L.items, L.headers = {}, {}

    local x = 0
    for _, col in ipairs(o.cols) do
        local h = UI.ColumnHeader(L, col.title, col.w)
        h:SetPoint("TOPLEFT", x, 0)
        h:SetScript("OnClick", function() if o.onSort then o.onSort(col) end end)
        L.headers[col.key] = h
        x = x + col.w
    end

    local scroll = CreateFrame("ScrollFrame", "CinisSyncList" .. listCount, L, "FauxScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 0, -headerH)
    scroll:SetSize(width, nRows * rowH)
    scroll:SetScript("OnVerticalScroll", function(self, offset)
        FauxScrollFrame_OnVerticalScroll(self, offset, rowH, function() L:Refresh() end)
    end)
    L.scroll = scroll

    L.empty = UI.Label(L, "", "GameFontDisable", "TOP", scroll, "TOP", 0, -30)
    L.empty:SetWidth(width - 20)

    L.rows = {}
    for i = 1, nRows do
        local row = CreateFrame("Button", nil, L)
        row:SetSize(width, rowH)
        row:SetPoint("TOPLEFT", 0, -headerH - (i - 1) * rowH)
        row:SetFrameLevel(scroll:GetFrameLevel() + 2)
        row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
        if i % 2 == 0 then
            local bg = row:CreateTexture(nil, "BACKGROUND")
            bg:SetAllPoints()
            bg:SetColorTexture(1, 1, 1, .035)
        end
        row.sel = row:CreateTexture(nil, "BACKGROUND", nil, 1)
        row.sel:SetAllPoints()
        row.sel:SetTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight")
        row.sel:SetBlendMode("ADD")
        row.sel:SetVertexColor(1, .82, 0, .6)
        row.sel:Hide()
        row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        row.cols = {}
        local cx = 0
        for _, col in ipairs(o.cols) do
            local pad = 4
            if col.icon then
                row.icon = row:CreateTexture(nil, "ARTWORK")
                row.icon:SetSize(rowH - 3, rowH - 3)
                row.icon:SetPoint("LEFT", cx + 3, 0)
                pad = rowH + 3
            end
            local fs = UI.Label(row, "", col.font or "GameFontHighlightSmall", "LEFT", cx + pad, 0)
            fs:SetWidth(col.w - pad - 2)
            fs:SetJustifyH(col.justify or "LEFT")
            fs:SetWordWrap(false)
            row.cols[col.key] = fs
            cx = cx + col.w
        end
        if o.action then
            row.action = UI.Button(row, "", o.action.w, rowH, function() o.action.onClick(row.item, row) end)
            row.action:SetPoint("RIGHT", -2, 0)
        end
        row:SetScript("OnEnter", function(self) if self.item and o.onEnter then o.onEnter(self, self.item) end end)
        row:SetScript("OnLeave", function() GameTooltip:Hide() end)
        row:SetScript("OnClick", function(self, btn)
            if self.item and o.onClick then o.onClick(self, self.item, btn) end
        end)
        L.rows[i] = row
    end

    function L:SetItems(items, emptyText)
        self.items = items or {}
        self.empty:SetText(#self.items == 0 and (emptyText or "") or "")
        self:Refresh()
    end

    function L:Refresh()
        local offset = FauxScrollFrame_GetOffset(scroll)
        FauxScrollFrame_Update(scroll, #self.items, nRows, rowH)
        for i = 1, nRows do
            local row = self.rows[i]
            local it = self.items[offset + i]
            row.item = it
            if it then
                o.fill(row, it)
                row.sel:SetShown(o.keyOf ~= nil and self.selected ~= nil and o.keyOf(it) == self.selected)
                row:Show()
            else
                row:Hide()
            end
        end
    end
    return L
end

---------------------------------------------------------------------------
-- Grille 7 x 24 (dispos)
---------------------------------------------------------------------------
local LABEL_W, HOURS_H = 44, 14
UI.GRID_LABEL_W, UI.GRID_HOURS_H = LABEL_W, HOURS_H

function UI.CreateGrid(parent, cw, ch, withText)
    local g = CreateFrame("Frame", nil, parent)
    g:SetSize(LABEL_W + 24 * cw, HOURS_H + 7 * ch)
    g.cw, g.ch = cw, ch
    g.cells, g.texts, g.marks, g.dayLabels = {}, {}, {}, {}
    for h = 0, 23, 2 do
        UI.Label(g, h .. "h", "GameFontHighlightSmall", "TOPLEFT", LABEL_W + h * cw + 1, 0)
    end
    for d = 0, 6 do
        g.dayLabels[d] = UI.Label(g, ns.DAYS[d + 1], "GameFontNormalSmall", "TOPLEFT", 0, -(HOURS_H + d * ch + floor((ch - 10) / 2)))
        for h = 0, 23 do
            local s = d * 24 + h
            local t = g:CreateTexture(nil, "ARTWORK")
            t:SetSize(cw - 1, ch - 1)
            t:SetPoint("TOPLEFT", LABEL_W + h * cw, -(HOURS_H + d * ch))
            t:SetColorTexture(.15, .15, .15, .9)
            g.cells[s] = t
            if withText then
                local fs = g:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                fs:SetPoint("CENTER", t, "CENTER", 0, 0)
                g.texts[s] = fs
            end
            local m = g:CreateTexture(nil, "OVERLAY")
            m:SetPoint("TOPLEFT", t, "TOPLEFT")
            m:SetPoint("TOPRIGHT", t, "TOPRIGHT")
            m:SetHeight(3)
            m:SetColorTexture(1, .82, 0, 1)
            m:Hide()
            g.marks[s] = m
        end
    end
    g.now = g:CreateTexture(nil, "OVERLAY")
    g.now:SetColorTexture(1, 1, 1, .35)
    g.now:SetSize(cw - 1, 2)
    g.selBorder = g:CreateTexture(nil, "OVERLAY", nil, 2)
    g.selBorder:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    g.selBorder:SetBlendMode("ADD")
    g.selBorder:SetSize(cw * 1.9, ch * 1.9)
    g.selBorder:Hide()

    function g:MarkNow(show)
        local s = ns.CurrentLocalSlot()
        self.now:ClearAllPoints()
        self.now:SetPoint("BOTTOMLEFT", self.cells[s], "BOTTOMLEFT", 0, 0)
        self.now:SetShown(show ~= false)
    end
    function g:Select(s)
        self.selBorder:ClearAllPoints()
        if s then self.selBorder:SetPoint("CENTER", self.cells[s], "CENTER") end
        self.selBorder:SetShown(s ~= nil)
    end
    function g:SlotAtCursor()
        local x, y = GetCursorPosition()
        local sc = self:GetEffectiveScale()
        local left, top = self:GetLeft(), self:GetTop()
        if not left then return end
        local cx, cy = x / sc - left - LABEL_W, top - y / sc - HOURS_H
        if cx < 0 or cy < 0 then return end
        local h, d = floor(cx / self.cw), floor(cy / self.ch)
        if h > 23 or d > 6 then return end
        return d * 24 + h
    end
    g:EnableMouse(true)
    return g
end

---------------------------------------------------------------------------
-- Infobulle d'un membre
---------------------------------------------------------------------------
function UI.EntryTooltip(owner, e, extra)
    local tt = GameTooltip
    tt:SetOwner(owner, "ANCHOR_RIGHT")
    local r, m = e.rec, e.m
    tt:AddLine(UI.ClassIcon(e.class, 16) .. " |c" .. ns.ClassColor(e.class) .. e.short .. "|r")
    tt:AddLine(format("%s niveau %d", e.classLoc, e.level), 1, 1, 1)
    if m then
        tt:AddDoubleLine(m.rank, ns.StatusText(m), .8, .8, .8, 1, 1, 1)
        if m.online and m.zone then tt:AddLine(m.zone, .7, .7, .7) end
    end
    if not r then
        tt:AddLine("Pas de profil CinisSync", .6, .6, .6)
    else
        if (r.ilvl or 0) > 0 then tt:AddDoubleLine("Niveau d'objet", tostring(r.ilvl), .8, .8, .8, 1, 1, 1) end
        local main, off = ns.RolesOf(r)
        tt:AddDoubleLine("Main spé", main and (ns.ROLE_ICON[main] .. " " .. ns.ROLE_LABEL[main]) or "-", .8, .8, .8, 1, 1, 1)
        tt:AddDoubleLine("Off spé", off and (ns.ROLE_ICON[off] .. " " .. ns.ROLE_LABEL[off]) or "-", .8, .8, .8, 1, 1, 1)
        if (e.alts or 0) > 0 then tt:AddDoubleLine("Alts", tostring(e.alts), .8, .8, .8, 1, 1, 1) end
        local wish = ns.Wish.Get(e.guid)
        if wish then
            tt:AddLine(" ")
            tt:AddLine("Message pour le GM / officiers :", 1, .82, 0)
            tt:AddLine(wish.text, .95, .95, .6, true)
        end
        if r.profs and #r.profs > 0 then
            tt:AddLine(" ")
            tt:AddLine("Métiers", 1, .82, 0)
            for _, p in ipairs(r.profs) do
                local lvl = (p.max or 0) > 0 and format("%d/%d", p.rank, p.max) or tostring(p.rank)
                local n = ns.RecipeCount(e.guid, p.name)
                if n > 0 then lvl = format("%s  (%d recettes)", lvl, n) end
                local c = p.primary and 1 or .7
                tt:AddDoubleLine(p.name, lvl, c, c, c, 1, 1, 1)
            end
        end
        local week = ns.AvailFor(r, 0)
        if ns.HasAvail(week) then
            tt:AddLine(" ")
            tt:AddLine("Dispos cette semaine", 1, .82, 0)
            for d = 0, 6 do
                local txt = ns.DayRanges(week, d)
                if txt ~= "" then tt:AddDoubleLine(ns.DAYS_LONG[d + 1], txt, .8, .8, .8, .6, 1, .6) end
            end
            if e.nextText then tt:AddDoubleLine("Prochaine dispo", e.nextText, .8, .8, .8, 1, 1, 1) end
        end
        tt:AddLine(" ")
        tt:AddLine(format("Profil mis à jour %s%s", ns.Ago(r.ts), r.ver and r.ver ~= "" and (" - v" .. r.ver) or ""), .5, .5, .5)
    end
    if extra then extra(tt) end
    tt:AddLine("Clic droit : chuchoter, inviter...", .4, .8, 1)
    tt:Show()
end

-- Menu contextuel natif (clic droit). entries = { {text, func, disabled}, ... }
function UI.ContextMenu(owner, title, entries)
    if MenuUtil and MenuUtil.CreateContextMenu then
        MenuUtil.CreateContextMenu(owner, function(_, root)
            if title then root:CreateTitle(title) end
            for _, e in ipairs(entries) do
                if e.text then
                    local b = root:CreateButton(e.text, function() e.func() end)
                    if e.disabled and b.SetEnabled then b:SetEnabled(false) end
                end
            end
        end)
        return
    end
    -- repli : première action disponible
    for _, e in ipairs(entries) do
        if e.text and not e.disabled then e.func(); return end
    end
end

function UI.Whisper(name)
    if not name or name == "" then return end
    if ChatFrameUtil and ChatFrameUtil.SendTell then ChatFrameUtil.SendTell(name)
    elseif ChatFrame_SendTell then ChatFrame_SendTell(name) end
end

function UI.Invite(name)
    if not name or name == "" then return end
    if C_PartyInfo and C_PartyInfo.InviteUnit then C_PartyInfo.InviteUnit(name)
    elseif InviteUnit then InviteUnit(name) end
end

-- Menu clic droit d'un membre (chuchoter, inviter + actions en plus)
function UI.MemberMenu(owner, name, extra)
    local entries = {
        { text = "Chuchoter", func = function() UI.Whisper(name) end },
        { text = "Inviter dans le groupe", func = function() UI.Invite(name) end },
    }
    for _, e in ipairs(extra or {}) do entries[#entries + 1] = e end
    UI.ContextMenu(owner, ns.ShortName(name), entries)
end

function UI.WhisperOrInvite(name, btn)
    if not name then return end
    if btn == "RightButton" then
        if C_PartyInfo and C_PartyInfo.InviteUnit then C_PartyInfo.InviteUnit(name)
        elseif InviteUnit then InviteUnit(name) end
    elseif ChatFrameUtil and ChatFrameUtil.SendTell then
        ChatFrameUtil.SendTell(name)
    elseif ChatFrame_SendTell then
        ChatFrame_SendTell(name)
    end
end

---------------------------------------------------------------------------
-- Fenêtre d'export CSV
---------------------------------------------------------------------------
local exportFrame, exportKind = nil, "roster"
local SEPS = { { ";", "Point-virgule ( ; )" }, { ",", "Virgule ( , )" }, { "\t", "Tabulation" } }

local function CreateExportFrame()
    local f = UI.TryTemplate("Frame", "CinisSyncExportFrame", UIParent, "ButtonFrameTemplate")
        or CreateFrame("Frame", "CinisSyncExportFrame", UIParent, "BasicFrameTemplateWithInset")
    exportFrame = f
    f:SetSize(760, 470)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:HookScript("OnHide", f.StopMovingOrSizing) -- fermée (Échap, bouton B de la manette) en plein déplacement
    tinsert(UISpecialFrames, "CinisSyncExportFrame")
    if ButtonFrameTemplate_HidePortrait and f.PortraitContainer or f.portrait then
        pcall(ButtonFrameTemplate_HidePortrait, f)
    end
    if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
    UI.SetFrameTitle(f, "CinisSync - Export CSV")
    local content = f.Inset or f
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end

    local gen
    local kindDD = UI.Dropdown(f, 190, function()
        local items = {}
        for _, k in ipairs(ns.EXPORT_KINDS) do items[#items + 1] = { text = k.label, value = k.key, selected = k.key == exportKind } end
        return items
    end, function(v) exportKind = v; gen() end)
    kindDD:SetPoint("TOPLEFT", 14, -30)

    local sepDD = UI.Dropdown(f, 170, function()
        local items = {}
        for _, s in ipairs(SEPS) do items[#items + 1] = { text = s[2], value = s[1], selected = s[1] == ns.db.settings.sep } end
        return items
    end, function(v) ns.db.settings.sep = v; gen() end)
    sepDD:SetPoint("LEFT", kindDD, "RIGHT", 10, 0)

    local inc = UI.Check(f, "Inclure les membres sans CinisSync", function(v) ns.db.settings.includeNoAddon = v; gen() end)
    inc:SetPoint("LEFT", sepDD, "RIGHT", 10, 0)

    local hint = UI.Label(f, "", "GameFontHighlightSmall", "TOPLEFT", content, "TOPLEFT", 8, -8)
    hint:SetPoint("RIGHT", content, "RIGHT", -8, 0)
    hint:SetJustifyH("LEFT")

    local scroll = CreateFrame("ScrollFrame", "CinisSyncExportScroll", f, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", content, "TOPLEFT", 8, -46)
    scroll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -28, 36)
    local box = CreateFrame("EditBox", "CinisSyncExportBox", scroll)
    box:SetMultiLine(true)
    box:SetAutoFocus(false)
    box:SetFontObject(ChatFontNormal or GameFontHighlightSmall)
    box:SetWidth(690)
    box:SetMaxLetters(0)
    box:SetScript("OnEscapePressed", box.ClearFocus)
    scroll:SetScrollChild(box)

    local selectAll = UI.Button(f, "Tout sélectionner", 150, 22, function() box:SetFocus(); box:HighlightText() end)
    selectAll:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -8, 8)
    local close = UI.Button(f, "Fermer", 100, 22, function() f:Hide() end)
    close:SetPoint("RIGHT", selectAll, "LEFT", -6, 0)

    gen = function()
        local lines = ns.BuildCSV(exportKind, ns.db.settings.sep, ns.db.settings.includeNoAddon)
        box:SetText(table.concat(lines, "\n"))
        box:SetCursorPosition(0)
        inc:SetShown(exportKind == "roster")
        kindDD.Refresh(); sepDD.Refresh()
        hint:SetText(format("|cffffd100%d lignes.|r Ctrl+C après « Tout sélectionner », puis colle dans Excel ou Google Sheets "
            .. "(en Tabulation, le collage remplit directement les colonnes).\n"
            .. "Pour un vrai fichier .csv : /reload, puis lance |cffffffffExportCSV.ps1|r (dossier « CinisSync - Outils GM »).", #lines - 1))
    end
    f.Generate = function() inc:SetChecked(ns.db.settings.includeNoAddon); gen() end
end

-- L'export CSV est réservé au maître de guilde
function ns.IsGM()
    if IsGuildLeader then
        local ok, v = pcall(IsGuildLeader)
        if ok and v ~= nil then return v and true or false end
    end
    return ns.RankOf(ns.MyGUID()) == 0
end

function ns.RankOf(guid)
    local m = ns.rosterByGUID and ns.rosterByGUID[guid]
    return m and m.rankIndex
end

function ns.ShowExport(kind)
    if not ns.IsGM() then
        ns.Print("L'export CSV est réservé au maître de guilde.")
        return
    end
    if not exportFrame then CreateExportFrame() end
    exportKind = kind or exportKind
    exportFrame:Show()
    exportFrame:Raise()
    exportFrame.Generate()
end

---------------------------------------------------------------------------
-- Fenêtre principale (ButtonFrameTemplate + onglets du bas, comme les fenêtres Blizzard)
---------------------------------------------------------------------------
local F
local pages, tabs = {}, {}
local currentKey

function UI.SetFrameTitle(f, text)
    if f.SetTitle then f:SetTitle(text)
    elseif f.TitleContainer and f.TitleContainer.TitleText then f.TitleContainer.TitleText:SetText(text)
    elseif f.TitleText then f.TitleText:SetText(text)
    else
        if not f.gioTitle then f.gioTitle = UI.Label(f, "", "GameFontHighlight", "TOP", 0, -5) end
        f.gioTitle:SetText(text)
    end
end

local function SortedPages()
    local list = {}
    for _, p in ipairs(ns.PAGES) do list[#list + 1] = p end
    table.sort(list, function(a, b) return a.order < b.order end)
    return list
end

function UI.UpdateStatus()
    if not F then return end
    local _, gname = ns.GuildKey()
    UI.SetFrameTitle(F, "CinisSync" .. (gname and (" - " .. gname) or ""))
    local parts = {}
    if not gname then
        parts[#parts + 1] = "|cffff6666Tu n'es pas dans une guilde.|r"
    else
        local withAddon, total = 0, #ns.roster
        local g = ns.GuildData()
        for guid in pairs(g and g.members or {}) do
            if total == 0 or ns.rosterByGUID[guid] then withAddon = withAddon + 1 end
        end
        parts[#parts + 1] = format("%d membres, %d avec CinisSync", total, withAddon)
        parts[#parts + 1] = ns.lastSync and ("synchro " .. ns.Ago(ns.lastSync)) or "synchro en cours..."
        local q = ns.QueueSize()
        if q > 0 then parts[#parts + 1] = format("%d message(s) en attente", q) end
    end
    F.status:SetText(table.concat(parts, "  -  "))
end

function ns.ShowPage(key)
    currentKey = key
    for i, def in ipairs(SortedPages()) do
        local p = pages[def.key]
        p:SetShown(def.key == key)
        if def.key == key and PanelTemplates_SetTab and F.usesPanelTabs then PanelTemplates_SetTab(F, i) end
        if not F.usesPanelTabs and tabs[i] then
            if def.key == key then tabs[i]:LockHighlight() else tabs[i]:UnlockHighlight() end
        end
    end
    local p = pages[key]
    if p and p.Refresh then p.Refresh() end
    UI.UpdateStatus()
end

local function CreateMainFrame()
    local f = UI.TryTemplate("Frame", "CinisSyncFrame", UIParent, "ButtonFrameTemplate")
    if not f or not f.Inset then
        if f then f:Hide() end
        f = CreateFrame("Frame", "CinisSyncFrame2", UIParent, "BasicFrameTemplateWithInset")
    end
    F = f
    f:SetSize(UI.W, UI.H)
    f:Hide()
    f:SetToplevel(true)
    f:SetFrameStrata("HIGH")
    tinsert(UISpecialFrames, f:GetName()) -- Échap ferme la fenêtre

    -- fenêtre déplaçable (glisser le titre ou le fond), position mémorisée
    local pos = ns.db.settings.framePos
    if pos then
        f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4])
    else
        f:SetPoint("CENTER")
    end
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", function(self)
        self:StopMovingOrSizing()
        local point, _, relPoint, x, y = self:GetPoint()
        ns.db.settings.framePos = { point, relPoint, x, y }
    end)
    f:HookScript("OnHide", function(self)
        self:StopMovingOrSizing() -- fermée en plein déplacement : ne reste pas collée au pointeur
        if self.grip then self.grip:SetScript("OnUpdate", nil) end
    end)
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end

    -- taille ajustable : la poignée en bas à droite agrandit / réduit toute la fenêtre
    -- (clic droit sur la poignée : taille par défaut)
    local function ApplyScale(s)
        s = math.max(UI.MIN_SCALE, math.min(UI.MAX_SCALE, s))
        local left, top = f:GetLeft(), f:GetTop()
        local old = f:GetScale()
        f:SetScale(s)
        if left and top then
            f:ClearAllPoints()
            f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left * old / s, top * old / s)
            local point, _, relPoint, x, y = f:GetPoint()
            ns.db.settings.framePos = { point, relPoint, x, y }
        end
        ns.db.settings.frameScale = s
    end
    f:SetScale(math.max(UI.MIN_SCALE, math.min(UI.MAX_SCALE, ns.db.settings.frameScale or UI.DEFAULT_SCALE)))
    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -3, 3)
    grip:SetFrameLevel(f:GetFrameLevel() + 20)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:RegisterForClicks("RightButtonUp")
    grip:SetScript("OnClick", function() ApplyScale(UI.DEFAULT_SCALE) end)
    grip:SetScript("OnMouseDown", function(self, btn)
        if btn ~= "LeftButton" or not f:GetLeft() then return end
        local ui = UIParent:GetEffectiveScale()
        local left = f:GetLeft() * f:GetScale() -- en unités de UIParent
        self:SetScript("OnUpdate", function()
            if ns.DragShouldStop(f) then self:SetScript("OnUpdate", nil) return end
            local cx = GetCursorPosition() / ui
            ApplyScale((cx - left) / UI.W)
        end)
    end)
    grip:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    grip:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Glisser : taille", 1, 1, 1)
        GameTooltip:AddLine("Clic droit : taille par défaut", .4, .8, 1)
        GameTooltip:Show()
    end)
    grip:SetScript("OnLeave", function() GameTooltip:Hide() end)
    f.grip = grip

    -- portrait du personnage
    local portrait = (f.PortraitContainer and f.PortraitContainer.portrait) or f.portrait
    f.portraitTex = portrait

    local content = f.Inset or f
    f.status = UI.Label(f, "", "GameFontHighlightSmall", "BOTTOMLEFT", 14, 8)
    local sync = UI.Button(f, "Synchroniser", 120, 22, function()
        ns.RequestRoster()
        ns.BroadcastMe(false)
        if ns.Query() then ns.Print("Demande de synchro envoyée à la guilde.")
        else ns.Print("Synchro déjà demandée il y a peu, patiente quelques secondes.") end
        UI.UpdateStatus()
    end)
    sync:SetPoint("BOTTOMRIGHT", -22, 3)

    local defs = SortedPages()
    f.Tabs = {}
    for i, def in ipairs(defs) do
        -- page : contenu dans l'encart, barre d'outils dans l'en-tête à droite du portrait
        local p = CreateFrame("Frame", nil, f)
        p:SetPoint("TOPLEFT", content, "TOPLEFT", 4, -4)
        p:SetPoint("BOTTOMRIGHT", content, "BOTTOMRIGHT", -4, 4)
        p:Hide()
        local top = CreateFrame("Frame", nil, p)
        top:SetPoint("TOPLEFT", f, "TOPLEFT", 64, -26)
        top:SetPoint("BOTTOMRIGHT", f, "TOPRIGHT", -8, -58)
        p.top = top
        pages[def.key] = p
        def.build(p, top)

        -- onglet
        local tab = UI.TryTemplate("Button", f:GetName() .. "Tab" .. i, f, "PanelTabButtonTemplate")
        if tab and PanelTemplates_SetNumTabs then
            f.usesPanelTabs = true
            tab:SetID(i)
            tab:SetText(def.title)
            if PanelTemplates_TabResize then pcall(PanelTemplates_TabResize, tab, 0) end
            if i == 1 then
                tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 11, 2)
            else
                tab:SetPoint("LEFT", f.Tabs[i - 1], "RIGHT", tab.LeftActive and 3 or -15, 0)
            end
            tab:SetScript("OnClick", function()
                if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_CHARACTER_INFO_TAB) end
                ns.ShowPage(def.key)
            end)
        else
            if tab then tab:Hide() end
            tab = UI.Button(f, def.title, 120, 24, function() ns.ShowPage(def.key) end)
            tab:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 10 + (i - 1) * 124, 0)
        end
        f.Tabs[i] = tab
        tabs[i] = tab
    end
    if f.usesPanelTabs then PanelTemplates_SetNumTabs(f, #defs) end

    f:SetScript("OnShow", function()
        if f.portraitTex and SetPortraitTexture then SetPortraitTexture(f.portraitTex, "player") end
        ns.RequestRoster()
        ns.Cal.Request()
        -- synchro à chaque ouverture (au plus une demande toutes les 20 s, cf. ns.Query)
        if IsInGuild() and ns.GuildData() then
            ns.BroadcastMe(false)
            -- à l'ouverture : une demande de rattrapage au plus toutes les 30 minutes
            if ns.Query(1800) then ns.Wish.SendToStaff() end
        end
        ns.ShowPage(currentKey or defs[1].key)
    end)
    local acc = 0
    f:SetScript("OnUpdate", function(_, el)
        acc = acc + el
        if acc > 2 then acc = 0; UI.UpdateStatus() end
    end)
end

local function ShowMain() F:Show(); F:Raise() end
local function HideMain() F:Hide() end

function ns.Toggle(key)
    if not F then CreateMainFrame() end
    if F:IsShown() and (not key or key == currentKey) then
        HideMain()
        return
    end
    if key then currentKey = key end
    if F:IsShown() then ns.ShowPage(currentKey) else ShowMain() end
end

function ns.RefreshUI(force)
    ns.Debounce("ui", 0.4, function()
        if F and F:IsShown() then
            local p = pages[currentKey]
            if p and p.Refresh and (force or not p.noAutoRefresh) then p.Refresh(true) end
            UI.UpdateStatus()
        end
    end)
end

---------------------------------------------------------------------------
-- Bouton de minimap
---------------------------------------------------------------------------
local mm
local function PlaceMinimapButton()
    local a = math.rad(ns.db.settings.minimapAngle or 210)
    local r = (Minimap:GetWidth() / 2) + 6
    mm:ClearAllPoints()
    mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * r, math.sin(a) * r)
end

local function CreateMinimapButton()
    local b = CreateFrame("Button", "CinisSyncMinimapButton", Minimap)
    mm = b
    b:SetSize(32, 32)
    b:SetFrameStrata("MEDIUM")
    b:SetFrameLevel(8)
    b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    b:RegisterForDrag("LeftButton")
    local icon = b:CreateTexture(nil, "BACKGROUND")
    icon:SetTexture("Interface\\AddOns\\CinisSync\\Media\\cinis")
    icon:SetSize(21, 21)
    icon:SetPoint("TOPLEFT", 6, -5)
    local border = b:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
    border:SetSize(54, 54)
    border:SetPoint("TOPLEFT")
    b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
    -- halo pour les nouveautés (annonce, commande)
    local glow = b:CreateTexture(nil, "OVERLAY", nil, 2)
    glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    glow:SetBlendMode("ADD")
    glow:SetSize(52, 52)
    glow:SetPoint("CENTER", 0, 1)
    glow:Hide()
    local ag = glow:CreateAnimationGroup()
    ag:SetLooping("BOUNCE")
    local a = ag:CreateAnimation("Alpha")
    a:SetFromAlpha(1)
    a:SetToAlpha(.2)
    a:SetDuration(.8)
    b.glow, b.glowAnim = glow, ag

    b:SetScript("OnClick", function(_, btn)
        glow:Hide(); ag:Stop()
        if btn == "RightButton" then ns.Toggle("crafts") else ns.Toggle() end
    end)
    b:SetScript("OnDragStart", function(self)
        self:SetScript("OnUpdate", function()
            if ns.DragShouldStop(self) then self:SetScript("OnUpdate", nil) return end
            local mx, my = Minimap:GetCenter()
            local cx, cy = GetCursorPosition()
            local s = Minimap:GetEffectiveScale()
            ns.db.settings.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
            PlaceMinimapButton()
        end)
    end)
    b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_LEFT")
        GameTooltip:AddLine("|cffff8c1aCinisSync|r")
        GameTooltip:AddLine("Clic gauche : ouvrir", 1, 1, 1)
        GameTooltip:AddLine("Clic droit : métiers et commandes", 1, 1, 1)
        GameTooltip:AddLine("Glisser : déplacer", .7, .7, .7)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    PlaceMinimapButton()
    b:SetShown(not ns.db.settings.hideMinimap)
end

function ns.FlashMinimap()
    if mm and mm:IsShown() then
        mm.glow:Show()
        mm.glowAnim:Play()
    end
end

---------------------------------------------------------------------------
-- Commandes
---------------------------------------------------------------------------
SLASH_CINISSYNC1 = "/cinis"
SLASH_CINISSYNC2 = "/cs"
SlashCmdList.CINISSYNC = function(msg)
    msg = (msg or ""):lower():match("^%s*(.-)%s*$")
    local cmd, arg = msg:match("^(%S*)%s*(.-)$")
    if cmd == "sync" then
        ns.RequestRoster()
        ns.BroadcastMe(true)
        if ns.Query() then ns.Print("Demande de synchro envoyée.") end
    elseif cmd == "moi" or cmd == "profil" then
        ns.Toggle("whoami")
    elseif cmd == "roster" then
        ns.Toggle("roster")
    elseif cmd == "metiers" or cmd == "métiers" or cmd == "craft" then
        ns.Toggle("crafts")
    elseif cmd == "pu" then
        -- /cinis pu <1-10> [Nom]  (sans nom : la cible)
        local n, who = arg:match("^(%d+)%s*(.-)$")
        n = tonumber(n)
        if not n or n < 0 or n > 10 then
            ns.Toggle("pugs")
            return
        end
        local full, class, guid, unit
        if who and who ~= "" then
            full = ns.Pugs.FullName((who:gsub("^%l", string.upper)))
        else
            full, class, guid = ns.Pugs.FromUnit("target")
            unit = "target"
        end
        if not full then ns.Print("Cible un joueur ou indique son nom : /cinis pu 3 Nom") return end
        if ns.Pugs.IsGuildMate(full, guid, unit) then ns.Print("Les membres de la guilde ne se notent pas.") return end
        ns.Pugs.Vote(full, n, class)
    elseif cmd == "combat" then
        ns.Toggle("combat")
    elseif cmd == "hof" or cmd == "fame" then
        ns.Toggle("hof")
    elseif cmd == "banque" or cmd == "bank" then
        ns.Toggle("bank")
    elseif cmd == "debug" then
        -- ce que le jeu renvoie pour mes métiers (pour diagnostiquer un métier manquant)
        if GetProfessions then
            local r = { pcall(GetProfessions) }
            ns.Print("GetProfessions :", tostring(r[2]), tostring(r[3]), tostring(r[4]), tostring(r[5]), tostring(r[6]), tostring(r[7]))
            for slot = 1, 6 do
                local idx = r[slot + 1]
                if idx then
                    local ok, name, _, rank, maxRank = pcall(GetProfessionInfo, idx)
                    ns.Print(format("  emplacement %d : %s %s/%s", slot, tostring(ok and name), tostring(rank), tostring(maxRank)))
                end
            end
        else
            ns.Print("GetProfessions n'existe pas sur ce client.")
        end
        for _, p in ipairs(ns.ScanProfessions()) do
            ns.Print(format("  détecté : %s %d/%d (%s)", p.name, p.rank, p.max, p.primary and "principal" or "secondaire"))
        end
        ns.Print("Banque de guilde :", ns.Bank.Supported() and "disponible" or "absente sur ce client")
        if ns.Bank.lastError then ns.Print("  dernière erreur banque :", ns.Bank.lastError) end
        local list = {}
        for fn in pairs(ns.db.settings.forbidden or {}) do list[#list + 1] = fn end
        table.sort(list)
        ns.Print("Fonctions refusées par ce client :", #list > 0 and table.concat(list, ", ") or "aucune")
        ns.Print(format("Messages envoyés depuis la connexion : %d, en attente : %d", ns.sentCount or 0, ns.QueueSize()))
        ns.Print("Empreinte de mes données :", ns.Fingerprint())
        local d = ns.CommDiag()
        ns.Print(format("Déconnectés : filtre du chat %s, texte du jeu %s", d.filter, d.notFound))
        ns.Print("  dernier chuchotement vers :", d.target)
        ns.Print("  dernière erreur reconnue :", d.last)
        ns.Print("  files vidées sur déconnexion (roster) :", d.dropped)
        ns.Print("Mes statistiques partagées :", ns.Stats.Build())
    elseif cmd == "export" or cmd == "csv" then
        ns.ShowExport()
    elseif cmd == "minimap" then
        ns.db.settings.hideMinimap = not ns.db.settings.hideMinimap
        if mm then mm:SetShown(not ns.db.settings.hideMinimap) end
        ns.Print(ns.db.settings.hideMinimap and "Bouton de minimap masqué." or "Bouton de minimap affiché.")
    elseif cmd == "purge" then
        ns.Print(format("%d profil(s) d'anciens membres supprimé(s).", ns.Purge()))
        ns.RefreshUI(true)
    elseif cmd == "help" or cmd == "aide" then
        ns.Print("/cinis : ouvrir - /cinis moi | roster | metiers | banque | combat | hof - /cinis pu <1-10> [Nom] - /cinis export (GM) - /cinis debug - /cinis sync - /cinis minimap - /cinis purge")
    else
        ns.Toggle()
    end
end

---------------------------------------------------------------------------
-- Événements
---------------------------------------------------------------------------
local ev = CreateFrame("Frame")
local function Reg(e) pcall(ev.RegisterEvent, ev, e) end
for _, e in ipairs({ "ADDON_LOADED", "PLAYER_LOGIN", "CHAT_MSG_ADDON", "GUILD_ROSTER_UPDATE", "PLAYER_GUILD_UPDATE",
    "TRADE_SKILL_SHOW", "TRADE_SKILL_LIST_UPDATE", "TRADE_SKILL_DATA_SOURCE_CHANGED", "TRADE_SKILL_UPDATE",
    "CALENDAR_UPDATE_EVENT_LIST", "CALENDAR_OPEN_EVENT", "PLAYER_REGEN_ENABLED",
    "GET_ITEM_INFO_RECEIVED", "ITEM_DATA_LOAD_RESULT",
    "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW",
    "PLAYER_INTERACTION_MANAGER_FRAME_HIDE", "GUILDBANKBAGSLOTS_CHANGED", "GUILDBANK_UPDATE_TABS",
    "GROUP_ROSTER_UPDATE", "BAG_UPDATE_DELAYED", "ADDON_ACTION_FORBIDDEN", "ADDON_ACTION_BLOCKED" }) do
    Reg(e)
end
local PROFILE_EVENTS = {
    "PLAYER_LEVEL_UP", "SKILL_LINES_CHANGED", "CHARACTER_POINTS_CHANGED", "PLAYER_TALENT_UPDATE",
    "ACTIVE_TALENT_GROUP_CHANGED", "PLAYER_SPECIALIZATION_CHANGED", "PLAYER_EQUIPMENT_CHANGED",
}
local isProfileEvent = {}
for _, e in ipairs(PROFILE_EVENTS) do Reg(e); isProfileEvent[e] = true end

local started, onboardingPending = false, false

local function MaybeOnboard()
    local c = ns.MyChar()
    if c.onboarded then return end
    if InCombatLockdown() then onboardingPending = true; return end
    onboardingPending = false
    ns.Toggle("whoami")
end

local function Startup()
    if started or not IsInGuild() then return end
    started = true
    ns.RebuildRoster()
    ns.RegisterMyChar()
    ns.Pugs.Migrate()
    ns.Pugs.PurgeGuildMates()
    ns.Pugs.PruneOld()
    ns.CleanupData()
    ns.NormalizeProfNames() -- métiers reçus dans une autre langue : remis dans la mienne, doublons fusionnés
    ns.BroadcastMe(true) -- un seul message ; mes recettes ne partent que si quelqu'un ne les a pas (Q / A / G)
    ns.Query(0)
    ns.Cal.Request()
    C_Timer.After(12, function() ns.Wish.SendToStaff() end)
    C_Timer.After(5, MaybeOnboard)
end

ev:SetScript("OnEvent", function(_, event, ...)
    if event == "ADDON_LOADED" then
        if ... == ADDON then
            ns.InitDB()
            C_ChatInfo.RegisterAddonMessagePrefix(ns.PREFIX)
        end
    elseif event == "PLAYER_LOGIN" then
        CreateMinimapButton()
        ns.Pugs.InstallMenus()
        ns.Pugs.InstallTooltip()
        C_Timer.After(3, ns.RequestRoster)
        C_Timer.After(10, Startup)
    elseif event == "CHAT_MSG_ADDON" then
        ns.OnAddonMessage(...)
    elseif event == "ADDON_ACTION_FORBIDDEN" or event == "ADDON_ACTION_BLOCKED" then
        -- le jeu a refusé un appel de l'addon : on le note et on ne le refera plus
        local who, fn = ...
        if who == ADDON and type(fn) == "string" and not ns.IsSecret(fn) then
            fn = fn:gsub("%(.*$", "")
            if ns.Allowed(fn) then
                ns.Forbid(fn)
                ns.Print("Ce client refuse aux addons la fonction |cffffd100" .. fn .. "|r : CinisSync ne l'utilisera plus.")
                ns.Print("Clique « Ignorer » ; le message ne reviendra pas pour cette fonction.")
            end
        end
    elseif event == "BAG_UPDATE_DELAYED" then
        if currentKey == "crafts" then ns.RefreshUI() end -- composants : ce que j'ai sur moi
    elseif event == "GUILD_ROSTER_UPDATE" then
        ns.Debounce("roster", 1, function()
            ns.RebuildRoster()
            ns.Pugs.PurgeGuildMates()
            ns.recipeIndexDirty = true
            ns.RefreshUI()
        end)
    elseif event == "PLAYER_GUILD_UPDATE" then
        if IsInGuild() and not started then ns.Debounce("startup", 5, Startup) end
    elseif event:find("^TRADE_SKILL") then
        if started then ns.Debounce("tradeScan", 1.5, ns.ScanOpenTradeSkill) end
    elseif event == "CALENDAR_UPDATE_EVENT_LIST" then
        ns.RefreshUI()
    elseif event == "GROUP_ROSTER_UPDATE" then
        if started then ns.Debounce("pugCheck", 2, ns.Pugs.CheckGroup) end
    elseif event == "GUILDBANKFRAME_OPENED" then
        ns.Bank.OnOpened()
    elseif event == "GUILDBANKFRAME_CLOSED" then
        ns.Bank.OnClosed()
    elseif event == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" or event == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
        local banker = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.GuildBanker
        if banker and ... == banker then
            if event:find("SHOW$") then ns.Bank.OnOpened() else ns.Bank.OnClosed() end
        end
    elseif event == "GUILDBANKBAGSLOTS_CHANGED" then
        ns.Bank.OnSlotsChanged()
    elseif event == "GUILDBANK_UPDATE_TABS" then
        ns.Bank.OnTabsUpdated()
    elseif event == "GET_ITEM_INFO_RECEIVED" or event == "ITEM_DATA_LOAD_RESULT" then
        ns.Debounce("itemInfo", 0.5, function() ns.RefreshUI() end)
    elseif event == "CALENDAR_OPEN_EVENT" then
        ns.Cal.OnOpenEvent()
    elseif event == "PLAYER_REGEN_ENABLED" then
        if onboardingPending then MaybeOnboard() end
    elseif isProfileEvent[event] then
        if started then
            ns.Debounce("profileChanged", 15, function()
                ns.BroadcastMe(false)
                ns.RefreshUI()
            end)
        end
    end
end)
