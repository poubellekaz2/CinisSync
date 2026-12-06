-- CinisSync - Onglet « Vous » : personnage principal, rôles main / off spé, métiers, disponibilités (communs au compte)
local ADDON, ns = ...
local UI = ns.UI
local format = string.format

local ROLE_COORDS = {
    T = { 0, .2617, .2617, .5234 },
    H = { .2617, .5234, 0, .2617 },
    D = { .2617, .5234, .2617, .5234 },
}

local function Broadcast(delay)
    ns.MyChar().onboarded = true
    ns.Debounce("broadcastMe", delay or 3, function() ns.BroadcastMe(false); ns.RefreshUI() end)
end

-- Gros bouton de rôle, façon recherche de groupe
local function RoleButton(parent, role, onToggle, size)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(size or 64, size or 64)
    local icon = b:CreateTexture(nil, "ARTWORK")
    icon:SetAllPoints()
    icon:SetTexture("Interface\\LFGFrame\\UI-LFG-ICON-ROLES")
    icon:SetTexCoord(unpack(ROLE_COORDS[role]))
    b.icon = icon
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    local check = CreateFrame("CheckButton", nil, b, "UICheckButtonTemplate")
    check:SetSize(20, 20)
    check:SetPoint("BOTTOMLEFT", -4, -4)
    b.check = check
    b.label = UI.Label(b, ns.ROLE_LABEL[role], "GameFontNormal", "LEFT", b, "RIGHT", 6, 0)
    function b:SetRole(on)
        icon:SetDesaturated(not on)
        icon:SetAlpha(on and 1 or .45)
        check:SetChecked(on)
        b.label:SetFontObject(on and GameFontNormal or GameFontDisable)
    end
    b:SetScript("OnClick", function() onToggle(role) end)
    check:SetScript("OnClick", function() onToggle(role) end)
    return b
end

-- Peinture de la grille (heures locales)
-- editWeek : nil = semaine type, 0..4 = semaine datée (0 = cette semaine)
local localMask = {}
local editWeek

local function EditedHex()
    if editWeek == nil then return ns.Acct().avail or "" end
    return ns.MyWeeks()[ns.WeekKey(editWeek)] or ns.Acct().avail or ""
end

local function LoadLocalMask()
    local utc = ns.DecodeMask(EditedHex())
    local off = ns.TZOffset()
    localMask = {}
    for s = 0, 167 do localMask[s] = utc[(s - off) % 168] and true or nil end
end

local function SaveLocalMask()
    local off, utc = ns.TZOffset(), {}
    for s = 0, 167 do if localMask[s] then utc[(s - off) % 168] = true end end
    local hex = ns.EncodeMask(utc)
    if editWeek == nil then
        ns.Acct().avail = hex
    else
        -- identique à la semaine type : pas besoin d'exception
        ns.MyWeeks()[ns.WeekKey(editWeek)] = (hex ~= (ns.Acct().avail or "")) and hex or nil
    end
    Broadcast(4)
end

local function PaintGrid(grid)
    for s = 0, 167 do
        if localMask[s] then grid.cells[s]:SetColorTexture(.2, .75, .3, .95)
        else grid.cells[s]:SetColorTexture(.15, .15, .15, .9) end
    end
    grid:MarkNow()
end

local function Build(page, top)
    page.noAutoRefresh = true

    -- En-tête
    local title = UI.Label(top, "Vous", "GameFontNormalLarge", "TOPLEFT", 4, -2)
    page.subtitle = UI.Label(top, "", "GameFontHighlightSmall", "TOPLEFT", title, "BOTTOMLEFT", 0, -2)
    local export = UI.Button(top, "Exporter", 100, 22, function() ns.ShowExport("roster") end)
    local send = UI.Button(top, "Envoyer", 90, 22, function()
        ns.MyChar().onboarded = true
        ns.BroadcastMe(true)
        ns.SendMyRecipes(nil, "GUILD")
        ns.Print("Profil envoyé à la guilde.")
        page.Refresh()
    end)
    send:SetPoint("RIGHT", -2, 0)
    export:SetPoint("RIGHT", send, "LEFT", -6, 0)

    -- Carte du personnage
    page.classIcon = page:CreateTexture(nil, "ARTWORK")
    page.classIcon:SetSize(44, 44)
    page.classIcon:SetPoint("TOPLEFT", 8, -6)
    page.classIcon:SetTexture("Interface\\TargetingFrame\\UI-Classes-Circles")
    page.name = UI.Label(page, "", "GameFontNormalLarge", "TOPLEFT", page.classIcon, "TOPRIGHT", 8, -2)
    page.info = UI.Label(page, "", "GameFontHighlightSmall", "TOPLEFT", page.name, "BOTTOMLEFT", 0, -4)
    page.info2 = UI.Label(page, "", "GameFontDisableSmall", "TOPLEFT", page.info, "BOTTOMLEFT", 0, -2)

    -- Personnage qui représente le compte
    UI.Label(page, "Personnage principal :", "GameFontNormalSmall", "TOPLEFT", 8, -64)
    page.mainDD = UI.Dropdown(page, 190, function()
        local items, main = {}, ns.MainGUID()
        for _, c in ipairs(ns.MyChars()) do
            items[#items + 1] = { text = format("%s (%s %d)", ns.ShortName(c.name), ns.ClassName(c.class), c.level or 0),
                value = c.guid, selected = main == c.guid }
        end
        return items
    end, function(guid)
        ns.SetMainGUID(guid)
        Broadcast(1)
        page.Refresh()
    end)
    page.mainDD:SetPoint("TOPLEFT", 132, -58)
    UI.Label(page, "Tes alts sont masqués du Roster.", "GameFontDisableSmall", "TOPLEFT", 8, -86)

    -- Rôles : un seul choix par rangée (cliquer à nouveau désélectionne)
    page.roleRows = {}
    local function pick(row, role)
        local a = ns.Acct()
        local field = row == "main" and "mainRole" or "offRole"
        local current = a[field] or (row == "main" and ns.autoRole) or nil
        a[field] = (current ~= role) and role or nil
        if row == "main" and a.mainRole == nil then a.mainRole = "" end -- désélection volontaire : pas de rôle automatique
        if PlaySound and SOUNDKIT then PlaySound(SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) end
        Broadcast()
        page.Refresh()
    end
    for r, def in ipairs({ { "main", "MAIN SPÉ", -118 }, { "off", "OFF SPÉ", -176 } }) do
        local row, label, y = def[1], def[2], def[3]
        UI.Label(page, label, "GameFontNormal", "TOPLEFT", 8, y - 14)
        page.roleRows[row] = {}
        for i, role in ipairs({ "T", "H", "D" }) do
            local b = RoleButton(page, role, function(rl) pick(row, rl) end, 40)
            b:SetPoint("TOPLEFT", 92 + (i - 1) * 84, y)
            page.roleRows[row][role] = b
        end
    end
    -- L'off spé est facultative
    page.offNone = UI.Button(page, "Aucune", 70, 18, function()
        ns.Acct().offRole = nil
        Broadcast()
        page.Refresh()
    end)
    page.offNone:SetPoint("TOPLEFT", 8, -176 - 44)

    -- Métiers détectés (la spé n'est plus choisie à la main : les rôles main / off suffisent)
    UI.Label(page, "Métiers", "GameFontNormal", "TOPLEFT", 8, -256)
    page.profs = UI.Label(page, "", "GameFontHighlightSmall", "TOPLEFT", 8, -274)
    page.profs:SetWidth(330)
    page.profs:SetJustifyH("LEFT")
    page.profs:SetSpacing(3)

    -- Disponibilités
    page.availTitle = UI.Label(page, "", "GameFontNormal", "TOPLEFT", 346, -2)
    local MONTHS = { "janv.", "févr.", "mars", "avr.", "mai", "juin", "juil.", "août", "sept.", "oct.", "nov.", "déc." }
    local function WeekLabel(off)
        if off == nil then return "Semaine type" end
        local k = ns.WeekKey(off)
        local d, m = tonumber(k:sub(7, 8)), tonumber(k:sub(5, 6))
        local mark = ns.MyWeeks()[k] and " *" or ""
        return (off == 0 and "Cette semaine" or format("Sem. du %d %s", d, MONTHS[m])) .. mark
    end
    page.weekDD = UI.Dropdown(page, 170, function()
        local items = { { text = "Semaine type", value = "type", selected = editWeek == nil } }
        for off = 0, ns.WEEKS_AHEAD do
            items[#items + 1] = { text = WeekLabel(off), value = off, selected = editWeek == off }
        end
        return items
    end, function(v)
        editWeek = (v ~= "type") and v or nil
        page.Refresh()
    end)
    page.weekDD:SetPoint("TOPLEFT", 470, 2)
    page.resetWeek = UI.Button(page, "Semaine type", 100, 20, function()
        if editWeek ~= nil then
            ns.MyWeeks()[ns.WeekKey(editWeek)] = nil
            Broadcast(1)
            page.Refresh()
        end
    end)
    page.resetWeek:SetPoint("LEFT", page.weekDD, "RIGHT", 6, 0)
    page.resetWeek:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Revenir à la semaine type", 1, 1, 1)
        GameTooltip:Show()
    end)
    page.resetWeek:SetScript("OnLeave", function() GameTooltip:Hide() end)
    local grid = UI.CreateGrid(page, 20, 24, false)
    grid:SetPoint("TOPLEFT", 346, -22)
    page.grid = grid

    local painting, paintValue, lastSlot
    local function apply(s)
        local v = paintValue or nil
        if localMask[s] ~= v then
            localMask[s] = v
            PaintGrid(grid)
        end
        lastSlot = s
    end
    grid:SetScript("OnMouseDown", function(self, btn)
        local s = self:SlotAtCursor()
        if not s then return end
        painting = btn
        paintValue = (btn == "LeftButton") and not localMask[s] or false
        apply(s)
    end)
    local function stop()
        if painting then
            painting = nil
            SaveLocalMask()
            page.RefreshSummary()
        end
    end
    grid:SetScript("OnMouseUp", stop)
    grid:SetScript("OnUpdate", function(self)
        if not painting then return end
        if not IsMouseButtonDown(painting) then stop(); return end
        local s = self:SlotAtCursor()
        if s and s ~= lastSlot then apply(s) end
    end)

    local function preset(days, h1, h2, value)
        for _, d in ipairs(days) do
            for h = h1, h2 - 1 do localMask[d * 24 + h] = value or nil end
        end
        PaintGrid(grid)
        SaveLocalMask()
        page.RefreshSummary()
    end
    local gy = -22 - grid:GetHeight() - 8
    local b1 = UI.Button(page, "Soirs 20-23h", 110, 22, function() preset({ 0, 1, 2, 3, 4 }, 20, 23, true) end)
    b1:SetPoint("TOPLEFT", 346, gy)
    local b2 = UI.Button(page, "Week-end 14-23h", 120, 22, function() preset({ 5, 6 }, 14, 23, true) end)
    b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
    local b3 = UI.Button(page, "Effacer", 80, 22, function() preset({ 0, 1, 2, 3, 4, 5, 6 }, 0, 24, false) end)
    b3:SetPoint("LEFT", b2, "RIGHT", 6, 0)
    UI.Label(page, "Glisser : clic gauche ajoute, clic droit efface.",
        "GameFontDisableSmall", "TOPLEFT", 346, gy - 30)
    page.summary = UI.Label(page, "", "GameFontHighlightSmall", "TOPLEFT", 346, gy - 50)
    page.summary:SetWidth(520)
    page.summary:SetJustifyH("LEFT")
    page.summary:SetSpacing(2)

    -- Message pour le GM / officiers (souhait de roster...)
    UI.Label(page, "Message aux officiers |cff999999(privé)|r", "GameFontNormal", "TOPLEFT", 346, -388)
    page.wish = UI.EditBox(page, 470, 120)
    page.wish:SetPoint("TOPLEFT", 352, -404)
    local function saveWish(self) ns.Wish.Set(self:GetText() or "") end
    page.wish:SetScript("OnEditFocusLost", saveWish)
    page.wish:SetScript("OnEnterPressed", function(self) saveWish(self); self:ClearFocus() end)

    function page.RefreshSummary()
        local avail = EditedHex()
        local lines = {}
        for d = 0, 6 do
            local txt = ns.DayRanges(avail, d)
            if txt ~= "" then lines[#lines + 1] = format("|cffffd100%s|r  %s", ns.DAYS_LONG[d + 1], txt) end
        end
        page.summary:SetText(#lines > 0 and table.concat(lines, "\n") or "|cff999999Aucune dispo.|r")
    end

    page.Refresh = function()
        export:SetShown(ns.IsGM())
        local rec = ns.BuildMyRecord()
        local c = ns.MyChar()
        local coords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[rec.class]
        if coords then page.classIcon:SetTexCoord(unpack(coords)) end
        page.name:SetText("|c" .. ns.ClassColor(rec.class) .. ns.ShortName(rec.name) .. "|r")
        page.info:SetText(format("%s niveau %d  -  iLvl %d", ns.ClassName(rec.class), rec.level, rec.ilvl))
        page.subtitle:SetText(c.onboarded and "" or "|cff33ff33Bienvenue !|r Choisis tes spés et tes dispos.")
        local main, off = rec.mainRole ~= "" and rec.mainRole or nil, rec.offRole ~= "" and rec.offRole or nil
        for role, b in pairs(page.roleRows.main) do b:SetRole(main == role) end
        for role, b in pairs(page.roleRows.off) do b:SetRole(off == role) end
        if off then page.offNone:UnlockHighlight() else page.offNone:LockHighlight() end
        page.mainDD.Refresh()
        if not page.wish:HasFocus() then page.wish:SetText(ns.Wish.Mine().text or "") end

        local lines = {}
        if #rec.profs == 0 then lines[1] = "|cff999999Aucun métier.|r" end
        local missing = false
        for _, p in ipairs(rec.profs) do
            local n = ns.RecipeCount(ns.MyGUID(), p.name)
            if p.primary and n == 0 then missing = true end
            lines[#lines + 1] = format("%s%s|r  %d/%d%s", p.primary and "|cffffffff" or "|cffaaaaaa", p.name, p.rank, p.max,
                n > 0 and format("  |cff33ff33%d recettes|r", n) or "")
        end
        if missing then lines[#lines + 1] = "|cff999999Ouvre ton métier pour partager tes recettes.|r" end
        page.profs:SetText(table.concat(lines, "\n"))

        local off = ns.TZOffset()
        page.availTitle:SetText(format("Dispos  |cff999999(UTC%s%d)|r", off >= 0 and "+" or "", off))
        page.weekDD.Refresh()
        page.resetWeek:SetShown(editWeek ~= nil and ns.MyWeeks()[ns.WeekKey(editWeek)] ~= nil)
        LoadLocalMask()
        PaintGrid(grid)
        page.RefreshSummary()
    end
end

table.insert(ns.PAGES, { key = "whoami", title = "Vous", order = 1, build = Build })
