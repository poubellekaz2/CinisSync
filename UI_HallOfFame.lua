-- CinisSync - Onglet « Hall of Fame » : les records de la guilde
local ADDON, ns = ...
local UI = ns.UI
local format, floor = string.format, math.floor

local MEDALS = { "|cffffd100", "|cffc0c0c0", "|cffcd7f32" }
local SHOWN = 5 -- lignes par carte (le top 10 est dans l'infobulle)

-- 1234567 -> « 1 234 567 »
local function Fmt(n)
    local s = tostring(floor(n or 0))
    local out = s:reverse():gsub("(%d%d%d)", "%1 "):reverse()
    return (out:gsub("^ ", ""))
end

-- Catégories : clé du champ partagé, titre, origine du chiffre, unité
local CATS = {
    { key = "d", title = "Le plus mort", sub = "Morts (statistiques du jeu)" },
    { key = "q", title = "Le plus de quêtes", sub = "Quêtes accomplies" },
    { key = "e", title = "Le plus d'épiques", sub = "Équipés, sacs et banque" },
    { key = "y", title = "Le grand voyageur", sub = "Yards parcourus (depuis l'addon)", unit = " yd" },
    { key = "j", title = "Le plus de sauts", sub = "Sauts (depuis l'addon)" },
    { key = "x", title = "Le plus exalté", sub = "Réputations exaltées" },
    { key = "boss", title = "Le boss le plus tué", sub = "Victoires de la guilde (depuis l'addon)" },
    { key = "k", title = "Le plus gros tueur de boss", sub = "Boss vaincus (depuis l'addon)" },
}

local function NameText(e)
    return "|c" .. ns.ClassColor(e.class) .. e.short .. "|r"
end

-- Classement d'une catégorie : { {text, value, mine} } trié
local function Ranking(cat, entries)
    local list = {}
    if cat.key == "boss" then
        local bosses = {}
        for _, e in ipairs(entries) do
            for id, b in pairs(e.stats.bosses) do
                local t = bosses[id] or { n = 0, who = 0 }
                t.n, t.who = t.n + (b.n or 0), t.who + 1
                t.name = t.name or b.name
                bosses[id] = t
            end
        end
        for id, t in pairs(bosses) do
            list[#list + 1] = { text = t.name or ("Boss #" .. id), value = t.n,
                extra = format(" |cff999999(%d membre%s)|r", t.who, t.who > 1 and "s" or "") }
        end
    else
        for _, e in ipairs(entries) do
            local v = e.stats[cat.key]
            if v and v > 0 then
                list[#list + 1] = { text = NameText(e), value = v, mine = e.guid == ns.MyGUID() }
            end
        end
    end
    table.sort(list, function(a, b)
        if a.value ~= b.value then return a.value > b.value end
        return a.text < b.text
    end)
    return list
end

local function Line(i, r, cat)
    local medal = MEDALS[i] or "|cffffffff"
    return format("%s%d.|r %s%s", medal, i, r.text, r.extra or ""), medal .. Fmt(r.value) .. (cat.unit or "") .. "|r"
end

local function Build(page, top)
    local title = UI.Label(top, "Hall of Fame", "GameFontNormalLarge", "TOPLEFT", 4, -2)
    local sub = UI.Label(top, "", "GameFontHighlightSmall", "TOPLEFT", title, "BOTTOMLEFT", 0, -2)

    local cards = {}
    local W, H, GAP = 214, 196, 6
    for i, cat in ipairs(CATS) do
        local col, row = (i - 1) % 4, floor((i - 1) / 4)
        local c = CreateFrame("Frame", nil, page)
        c:SetSize(W, H)
        c:SetPoint("TOPLEFT", 4 + col * (W + GAP), -4 - row * (H + GAP))
        local bg = c:CreateTexture(nil, "BACKGROUND")
        bg:SetAllPoints()
        bg:SetColorTexture(1, 1, 1, .04)
        local bar = c:CreateTexture(nil, "ARTWORK")
        bar:SetPoint("TOPLEFT")
        bar:SetPoint("TOPRIGHT")
        bar:SetHeight(2)
        bar:SetColorTexture(1, .55, .1, .8)
        c.title = UI.Label(c, cat.title, "GameFontNormal", "TOPLEFT", 8, -8)
        c.sub = UI.Label(c, cat.sub, "GameFontDisableSmall", "TOPLEFT", 8, -24)
        c.lines = {}
        for l = 1, SHOWN do
            local left = UI.Label(c, "", "GameFontHighlight", "TOPLEFT", 8, -44 - (l - 1) * 21)
            left:SetWidth(W - 80)
            left:SetJustifyH("LEFT")
            left:SetWordWrap(false)
            local right = UI.Label(c, "", "GameFontHighlight", "TOPRIGHT", -8, -44 - (l - 1) * 21)
            right:SetJustifyH("RIGHT")
            c.lines[l] = { left = left, right = right }
        end
        c.me = UI.Label(c, "", "GameFontHighlightSmall", "BOTTOMLEFT", 8, 8)
        c.me:SetWidth(W - 16)
        c.me:SetJustifyH("LEFT")
        c:EnableMouse(true)
        c:SetScript("OnEnter", function(self)
            local list = self.list or {}
            GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
            GameTooltip:AddLine(cat.title)
            GameTooltip:AddLine(cat.sub, .7, .7, .7)
            if #list == 0 then GameTooltip:AddLine("Personne pour l'instant.", .7, .7, .7) end
            for n = 1, math.min(10, #list) do
                local left, right = Line(n, list[n], cat)
                GameTooltip:AddDoubleLine(left, right, 1, 1, 1, 1, 1, 1)
            end
            GameTooltip:Show()
        end)
        c:SetScript("OnLeave", function() GameTooltip:Hide() end)
        c.cat = cat
        cards[i] = c
    end

    UI.Label(page, "Sauts, distance et boss sont comptés par CinisSync depuis son installation ; le reste vient du jeu. "
        .. "Mis à jour toutes les 30 minutes.", "GameFontDisableSmall", "BOTTOMLEFT", 6, 4)

    page.Refresh = function()
        local entries = {}
        for _, e in ipairs(ns.BuildEntries(true)) do
            local st = e.rec and ns.Stats.Of(e.rec)
            if st then
                e.stats = st
                entries[#entries + 1] = e
            end
        end
        sub:SetText(format("Les records de la guilde : %d personnage%s avec CinisSync 1.7 ou plus.",
            #entries, #entries > 1 and "s" or ""))
        for _, c in ipairs(cards) do
            local list = Ranking(c.cat, entries)
            c.list = list
            for l, line in ipairs(c.lines) do
                local r = list[l]
                if r then
                    local left, right = Line(l, r, c.cat)
                    line.left:SetText(left)
                    line.right:SetText(right)
                else
                    line.left:SetText(l == 1 and "|cff777777Personne pour l'instant.|r" or "")
                    line.right:SetText("")
                end
            end
            local myRank
            for n, r in ipairs(list) do
                if r.mine then myRank = n break end
            end
            if myRank and myRank > SHOWN then
                c.me:SetText(format("|cff66bbffToi : %de, %s%s|r", myRank, Fmt(list[myRank].value), c.cat.unit or ""))
            else
                c.me:SetText("")
            end
        end
    end
end

table.insert(ns.PAGES, { key = "hof", title = "Hall of Fame", order = 7, build = Build })
