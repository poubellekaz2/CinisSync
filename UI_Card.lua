-- CinisSync - Fiche d'un membre : équipement, statistiques, métiers (clic droit dans le Roster)
-- Consultable de partout, même hors ligne : ce sont les données partagées par CinisSync,
-- au plus vieilles de 30 minutes quand le membre est connecté.
local ADDON, ns = ...
local UI = ns.UI
local format, floor = string.format, math.floor

local SLOT_NAMES = {
    [1] = "Tête", [2] = "Cou", [3] = "Épaules", [15] = "Dos", [5] = "Torse", [9] = "Poignets",
    [10] = "Mains", [6] = "Taille", [7] = "Jambes", [8] = "Pieds", [11] = "Doigt", [12] = "Doigt",
    [13] = "Bijou", [14] = "Bijou", [16] = "Main droite", [17] = "Main gauche", [18] = "À distance",
}
local ENCHANT_ICON = "|TInterface\\Icons\\Trade_Engraving:12:12|t"

local function Fmt(n)
    local s = tostring(floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse()
    return (out:gsub("^ ", ""))
end

local function QualityHex(q)
    local c = ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q or 1]
    if c and c.hex then return c.hex end
    return "|cffffffff"
end

local card -- la fenêtre (créée à la première ouverture)

local function Create()
    local f = UI.TryTemplate("Frame", "CinisSyncCardFrame", UIParent, "ButtonFrameTemplate")
        or CreateFrame("Frame", "CinisSyncCardFrame", UIParent, "BasicFrameTemplateWithInset")
    f:SetSize(640, 470)
    f:SetPoint("CENTER", 120, 0)
    f:SetFrameStrata("DIALOG")
    f:SetToplevel(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:SetClampedToScreen(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:HookScript("OnHide", f.StopMovingOrSizing)
    tinsert(UISpecialFrames, "CinisSyncCardFrame")
    if ButtonFrameTemplate_HidePortrait then pcall(ButtonFrameTemplate_HidePortrait, f) end
    if ButtonFrameTemplate_HideButtonBar then pcall(ButtonFrameTemplate_HideButtonBar, f) end
    if f.CloseButton then f.CloseButton:SetScript("OnClick", function() f:Hide() end) end

    -- en-tête
    f.head = UI.Label(f, "", "GameFontNormalLarge", "TOPLEFT", 16, -30)
    f.head2 = UI.Label(f, "", "GameFontHighlightSmall", "TOPLEFT", f.head, "BOTTOMLEFT", 0, -3)

    -- équipement (colonne de gauche)
    UI.Label(f, "Équipement", "GameFontNormal", "TOPLEFT", 16, -72)
    f.gearNote = UI.Label(f, "", "GameFontDisableSmall", "TOPLEFT", 100, -74)
    f.slots = {}
    for i, slot in ipairs(ns.Stats.GEAR_SLOTS) do
        local b = CreateFrame("Button", nil, f)
        b:SetSize(320, 20)
        b:SetPoint("TOPLEFT", 14, -90 - (i - 1) * 21)
        b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
        b.icon = b:CreateTexture(nil, "ARTWORK")
        b.icon:SetSize(18, 18)
        b.icon:SetPoint("LEFT", 2, 0)
        b.slotName = UI.Label(b, SLOT_NAMES[slot] or "", "GameFontDisableSmall", "LEFT", 24, 0)
        b.slotName:SetWidth(64)
        b.slotName:SetJustifyH("LEFT")
        b.name = UI.Label(b, "", "GameFontHighlightSmall", "LEFT", 90, 0)
        b.name:SetWidth(192)
        b.name:SetJustifyH("LEFT")
        b.name:SetWordWrap(false)
        b.right = UI.Label(b, "", "GameFontHighlightSmall", "RIGHT", -2, 0)
        b:SetScript("OnEnter", function(self)
            if not self.link then return end
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            pcall(GameTooltip.SetHyperlink, GameTooltip, self.link)
            GameTooltip:Show()
        end)
        b:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b.slot = slot
        f.slots[i] = b
    end

    -- informations (colonne de droite)
    local x = 352
    f.info = UI.Label(f, "", "GameFontHighlightSmall", "TOPLEFT", x, -72)
    f.info:SetWidth(270)
    f.info:SetJustifyH("LEFT")
    f.info:SetSpacing(3)

    f.foot = UI.Label(f, "", "GameFontDisableSmall", "BOTTOMLEFT", 16, 12)

    -- les noms d'objets arrivent du serveur après coup : on rafraîchit
    pcall(f.RegisterEvent, f, "GET_ITEM_INFO_RECEIVED")
    f:SetScript("OnEvent", function(self)
        if self:IsShown() and self.guid then ns.Debounce("cardItems", 0.3, function() ns.ShowCard(self.guid, true) end) end
    end)
    card = f
    return f
end

local function Line(label, value)
    return format("|cffffd100%s :|r %s", label, value)
end

local function FindEntry(guid)
    for _, e in ipairs(ns.BuildEntries(true)) do
        if e.guid == guid then return e end
    end
end

local function AltsOf(guid)
    local out = {}
    for _, e in ipairs(ns.BuildEntries(true)) do
        if e.mainGUID == guid then out[#out + 1] = e end
    end
    table.sort(out, function(a, b) return a.short < b.short end)
    return out
end
ns.AltsOf = AltsOf

function ns.ShowCard(guid, keepShown)
    local e = FindEntry(guid)
    if not e then return end
    local f = card or Create()
    f.guid = guid
    local r, m = e.rec, e.m
    UI.SetFrameTitle(f, "Fiche : " .. e.short)
    f.head:SetText(UI.ClassIcon(e.class, 18) .. " |c" .. ns.ClassColor(e.class) .. e.short .. "|r")
    local parts = { format("%s niveau %d", e.classLoc or "", e.level or 0) }
    if m and m.rank and m.rank ~= "" then parts[#parts + 1] = m.rank end
    if m then parts[#parts + 1] = m.online and "|cff33ff33En ligne|r" or ("vu il y a " .. ns.StatusText(m)) end
    f.head2:SetText(table.concat(parts, "  -  "))

    -- équipement : le mien en direct, sinon celui partagé
    local gearStr = (guid == ns.MyGUID()) and ns.Stats.GearString() or (r and r.gear)
    local gear = ns.Stats.DecodeGear(gearStr)
    local any, enchanted, total = false, 0, 0
    for _, b in ipairs(f.slots) do
        local g = gear[b.slot]
        b.link = g and g.link
        if g then
            any = true
            total = total + 1
            local name = ns.ItemName(g.id)
            local _, ilvl, quality = ns.ItemLevels(g.id)
            b.icon:SetTexture(ns.ItemIcon(g.id) or "Interface\\Icons\\INV_Misc_QuestionMark")
            b.name:SetText(QualityHex(quality) .. (name or ("Objet " .. g.id)) .. "|r")
            b.right:SetText((g.ench > 0 and (ENCHANT_ICON .. " ") or "") .. ((ilvl or 0) > 0 and ("|cffaaaaaa" .. ilvl .. "|r") or ""))
            if g.ench > 0 then enchanted = enchanted + 1 end
        else
            b.icon:SetTexture(nil)
            b.name:SetText("|cff555555-|r")
            b.right:SetText("")
        end
    end
    if any then
        f.gearNote:SetText(format("%d objets, %d enchantés %s  -  survol : détail", total, enchanted, ENCHANT_ICON))
    elseif r then
        f.gearNote:SetText("pas encore partagé (CinisSync 1.8 ou plus)")
    else
        f.gearNote:SetText("membre sans CinisSync")
    end

    -- informations
    local L = {}
    if r then
        local main, off = ns.RolesOf(r)
        if main then
            L[#L + 1] = Line("Rôles", ns.ROLE_ICON[main] .. " " .. ns.ROLE_LABEL[main]
                .. (off and ("  >  " .. ns.ROLE_ICON[off] .. " " .. ns.ROLE_LABEL[off]) or ""))
        end
        if (r.ilvl or 0) > 0 then L[#L + 1] = Line("Niveau d'objet", r.ilvl) end
        local profs = ns.ProfsText(r, false)
        if profs ~= "" then L[#L + 1] = Line("Métiers", profs) end
    end
    if e.mainGUID then
        local me = FindEntry(e.mainGUID)
        L[#L + 1] = Line("Alt de", me and ("|c" .. ns.ClassColor(me.class) .. me.short .. "|r") or "?")
    end
    local alts = AltsOf(guid)
    if #alts > 0 then
        local names = {}
        for _, a in ipairs(alts) do names[#names + 1] = "|c" .. ns.ClassColor(a.class) .. a.short .. "|r" end
        L[#L + 1] = Line("Alts", table.concat(names, ", "))
    end
    local st = r and ns.Stats.Of(r)
    if st then
        L[#L + 1] = Line("Accès Onyxia", st.o == 1 and "|cff33ff33oui|r" or "|cffff6666non|r")
        L[#L + 1] = " "
        L[#L + 1] = "|cffff8c1aStatistiques|r"
        L[#L + 1] = Line("Morts", Fmt(st.d))
        L[#L + 1] = Line("Quêtes accomplies", Fmt(st.q))
        L[#L + 1] = Line("Objets épiques", Fmt(st.e))
        L[#L + 1] = Line("Réputations exaltées", Fmt(st.x))
        L[#L + 1] = Line("Sauts", Fmt(st.j))
        L[#L + 1] = Line("Distance", Fmt(st.y) .. " yards")
        L[#L + 1] = Line("Boss vaincus", Fmt(st.k))
        local best
        for id, b in pairs(st.bosses or {}) do
            if not best or (b.n or 0) > best.n then best = { n = b.n or 0, name = b.name or ("#" .. id) } end
        end
        if best then L[#L + 1] = Line("Boss favori", format("%s (%d)", best.name, best.n)) end
    elseif r then
        L[#L + 1] = " "
        L[#L + 1] = "|cff999999Statistiques : pas encore partagées (CinisSync 1.7 ou plus).|r"
    else
        L[#L + 1] = "|cff999999Ce membre n'a pas CinisSync : seules les infos du roster sont connues.|r"
        if m and (m.publicNote or "") ~= "" then L[#L + 1] = Line("Note de guilde", m.publicNote) end
    end
    f.info:SetText(table.concat(L, "\n"))
    f.foot:SetText(r and (r.ts or 0) > 0 and ("Profil mis à jour " .. ns.Ago(r.ts)) or "")
    if not keepShown or not f:IsShown() then f:Show(); f:Raise() end
end
