-- CinisSync - Onglet « Combat » : couleur des barres de vie des ennemis selon qui a l'aggro
local ADDON, ns = ...
local UI = ns.UI

-- Ouvre la roue chromatique du jeu ; onPick(r, g, b) à chaque changement (et à l'annulation)
local function OpenColorPicker(c, onPick)
    local r, g, b = c[1], c[2], c[3]
    local CPF = ColorPickerFrame
    if not CPF then return end
    if CPF.SetupColorPickerAndShow then
        CPF:SetupColorPickerAndShow({
            r = r, g = g, b = b, hasOpacity = false,
            swatchFunc = function() onPick(CPF:GetColorRGB()) end,
            cancelFunc = function() onPick(r, g, b) end,
        })
    else
        CPF.hasOpacity = false
        CPF.func = function() onPick(CPF:GetColorRGB()) end
        CPF.opacityFunc = nil
        CPF.cancelFunc = function() onPick(r, g, b) end
        CPF.previousValues = { r, g, b }
        CPF:SetColorRGB(r, g, b)
        CPF:Hide()
        ShowUIPanel(CPF)
    end
end

-- Petit carré de couleur cliquable
local function Swatch(parent, getColor, setColor)
    local b = CreateFrame("Button", nil, parent)
    b:SetSize(20, 20)
    local border = b:CreateTexture(nil, "BACKGROUND")
    border:SetAllPoints()
    border:SetColorTexture(.8, .8, .8, 1)
    local fill = b:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("TOPLEFT", 2, -2)
    fill:SetPoint("BOTTOMRIGHT", -2, 2)
    b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
    b.Refresh = function()
        local c = getColor()
        fill:SetColorTexture(c[1], c[2], c[3], 1)
    end
    b:SetScript("OnClick", function()
        OpenColorPicker(getColor(), function(r, g, bl)
            setColor({ r, g, bl })
            b.Refresh()
        end)
    end)
    b:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine("Clic : choisir la couleur", 1, 1, 1)
        GameTooltip:Show()
    end)
    b:SetScript("OnLeave", function() GameTooltip:Hide() end)
    return b
end

local function Build(page, top)
    page.noAutoRefresh = true
    local S = function() return ns.db.settings end

    local title = UI.Label(top, "Combat", "GameFontNormalLarge", "TOPLEFT", 4, -2)
    UI.Label(top, "Couleur des barres de vie des ennemis selon qui a l'aggro.", "GameFontHighlightSmall",
        "TOPLEFT", title, "BOTTOMLEFT", 0, -2)

    UI.Label(page, "Barres de vie", "GameFontNormal", "TOPLEFT", 12, -12)

    local enable = UI.Check(page, "Activer les barres de vie personnalisées", function(on)
        S().plateColors = on
        if PlaySound and SOUNDKIT then PlaySound(on and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON or SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_OFF) end
        ns.Plates.Refresh()
        page.Refresh()
    end)
    enable:SetPoint("TOPLEFT", 12, -32)

    local rows = {}
    for i, def in ipairs({
        { "TANK", "plateTankColor", "Mob sur un tank" },
        { "HEALER", "plateHealerColor", "Mob sur un soigneur" },
        { "DISSIDENT", "plateDissidentColor", "Mob sur un DPS dissident (choisi au clic droit)" },
    }) do
        local role, key, text = def[1], def[2], def[3]
        local sw = Swatch(page, function() return ns.Plates.Color(role) end, function(c)
            S()[key] = c
            ns.Plates.Refresh()
        end)
        sw:SetPoint("TOPLEFT", 40, -64 - (i - 1) * 28)
        local label = UI.Label(page, text, "GameFontHighlight", "LEFT", sw, "RIGHT", 8, 0)
        rows[i] = { sw = sw, label = label }
    end

    local reset = UI.Button(page, "Couleurs par défaut", 150, 22, function()
        S().plateTankColor, S().plateHealerColor, S().plateDissidentColor = nil, nil, nil
        ns.Plates.Refresh()
        page.Refresh()
    end)
    reset:SetPoint("TOPLEFT", 40, -156)

    UI.Label(page, "Rôle : celui choisi dans le groupe (recherche de groupe, vérification des rôles), sinon tank principal du raid.\n"
        .. "Pour le forcer, ou désigner un DPS dissident : clic droit sur un membre du groupe, puis le bouton CinisSync.\n"
        .. "Les autres mobs gardent la couleur du jeu. Aucune option d'affichage du jeu n'est modifiée.",
        "GameFontDisableSmall", "TOPLEFT", 40, -190):SetJustifyH("LEFT")

    page.Refresh = function()
        local on = ns.Plates.Enabled()
        enable:SetChecked(on)
        for _, r in ipairs(rows) do
            r.sw.Refresh()
            r.sw:SetAlpha(on and 1 or .4)
            r.label:SetAlpha(on and 1 or .4)
        end
    end
end

table.insert(ns.PAGES, { key = "combat", title = "Combat", order = 6, build = Build })
