-- CinisSync - Export CSV (roster, artisans/recettes, commandes)
local ADDON, ns = ...

local format = string.format

local function Q(v)
    v = tostring(v == nil and "" or v)
    return '"' .. v:gsub('"', '""') .. '"'
end

local function StripColors(s)
    return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""))
end

ns.EXPORT_KINDS = {
    { key = "roster",   label = "Roster complet" },
    { key = "crafters", label = "Artisans et recettes" },
    { key = "orders",   label = "Commandes d'artisanat" },
    { key = "bank",     label = "Banque de guilde" },
    { key = "pugs",     label = "Joueurs PU (moyennes)" },
}

local function SortedEntries()
    local entries = ns.BuildEntries()
    table.sort(entries, function(a, b) return a.short:lower() < b.short:lower() end)
    return entries
end

local builders = {}

function builders.roster(add, includeNoAddon)
    local header = { "Nom", "Classe", "Niveau", "Rang", "Main spé", "Off spé", "iLvl",
        "Métier 1", "Niveau 1", "Métier 2", "Niveau 2", "Métiers secondaires" }
    for _, d in ipairs(ns.DAYS_LONG) do header[#header + 1] = d end
    for _, h in ipairs({ "Prochaine dispo", "Statut", "Note de guilde", "Message pour le GM", "Alts", "Profil mis à jour", "CinisSync", "Accès Onyxia" }) do
        header[#header + 1] = h
    end
    add(header)
    for _, e in ipairs(SortedEntries()) do
        local rec, m = e.rec, e.m
        if rec or includeNoAddon then
            local prim, sec = {}, {}
            for _, p in ipairs(rec and rec.profs or {}) do
                if p.primary then prim[#prim + 1] = p
                else sec[#sec + 1] = format("%s %d", p.name, p.rank or 0) end
            end
            local row = {
                e.short, e.classLoc, e.level > 0 and e.level or "", m and m.rank or "",
                e.mainRole and ns.ROLE_LABEL[e.mainRole] or "", e.offRole and ns.ROLE_LABEL[e.offRole] or "",
                rec and (rec.ilvl or 0) > 0 and rec.ilvl or "",
                prim[1] and prim[1].name or "", prim[1] and prim[1].rank or "",
                prim[2] and prim[2].name or "", prim[2] and prim[2].rank or "",
                table.concat(sec, ", "),
            }
            for d = 0, 6 do row[#row + 1] = rec and ns.DayRanges(ns.AvailFor(rec, 0), d) or "" end
            row[#row + 1] = StripColors(e.nextText)
            row[#row + 1] = m and (m.online and "En ligne" or StripColors(ns.StatusText(m))) or ""
            row[#row + 1] = m and m.publicNote or ""
            local wish = ns.Wish.Get(e.guid)
            row[#row + 1] = wish and wish.text or ""
            row[#row + 1] = e.alts > 0 and e.alts or ""
            row[#row + 1] = rec and (rec.ts or 0) > 0 and date("%Y-%m-%d %H:%M", rec.ts) or ""
            row[#row + 1] = rec and "Oui" or "Non"
            local st = ns.Stats.Of(rec)
            row[#row + 1] = st and st.o and (st.o == 1 and "Oui" or "Non") or ""
            add(row)
        end
    end
end

-- Une ligne par artisan et par métier, avec la liste de ses recettes
function builders.crafters(add)
    add({ "Nom", "Classe", "Métier", "Niveau", "Nb recettes", "Prochaine dispo", "Statut", "Recettes" })
    local g = ns.GuildData()
    for _, e in ipairs(SortedEntries()) do
        local rec = e.rec
        local done = {}
        local recipes = g and g.recipes[e.guid] or {}
        for _, p in ipairs(rec and rec.profs or {}) do
            local names = {}
            for _, r in pairs(recipes) do
                if r.name == p.name then
                    for sid, iid in ns.EachRecipe(r.ids) do names[#names + 1] = ns.ItemName(tonumber(iid)) or ns.SpellName(sid) or ("#" .. sid) end
                end
            end
            table.sort(names)
            done[p.name] = true
            add({ e.short, e.classLoc, p.name, p.rank or "", #names > 0 and #names or "",
                StripColors(e.nextText), StripColors(ns.StatusText(e.m)), table.concat(names, ", ") })
        end
        -- recettes d'un métier absent du profil (profil plus ancien)
        for _, r in pairs(recipes) do
            if not done[r.name] then
                local names = {}
                for sid, iid in ns.EachRecipe(r.ids) do names[#names + 1] = ns.ItemName(tonumber(iid)) or ns.SpellName(sid) or ("#" .. sid) end
                table.sort(names)
                add({ e.short, e.classLoc, r.name, "", #names, StripColors(e.nextText), StripColors(ns.StatusText(e.m)), table.concat(names, ", ") })
            end
        end
    end
end

function builders.orders(add)
    add({ "Objet", "Quantité", "Commission (po)", "Client", "Pour", "Statut", "Pris par", "Composants de base", "Créée/modifiée", "Expire" })
    local g = ns.GuildData()
    local list = {}
    for _, o in pairs(g and g.orders or {}) do list[#list + 1] = o end
    table.sort(list, function(a, b) return (a.expires or 0) < (b.expires or 0) end)
    for _, o in ipairs(list) do
        local mats = {}
        local matsList = o.recipe > 0 and ns.Mats.FromScratch(o.recipe, o.qty)
        for _, r in ipairs(matsList or {}) do mats[#mats + 1] = r.qty .. " " .. (ns.ItemName(r.item) or ("#" .. r.item)) end
        add({ o.item, o.qty, o.com, ns.ShortName(o.cname), o.tname ~= "" and ns.ShortName(o.tname) or ns.ProfPlural(o.prof),
            StripColors(ns.ORDER_STATUS[o.status]) .. (ns.OrderExpired(o) and o.status == "open" and " (expirée)" or ""),
            o.kname ~= "" and ns.ShortName(o.kname) or "", table.concat(mats, ", "),
            date("%Y-%m-%d %H:%M", o.ts or 0), date("%Y-%m-%d %H:%M", o.expires or 0) })
    end
end

function builders.bank(add)
    add({ "Objet", "Quantité", "Onglet(s)" })
    local list = ns.Bank.Totals()
    table.sort(list, function(a, b) return (ns.ItemName(a.item) or "") < (ns.ItemName(b.item) or "") end)
    for _, e in ipairs(list) do add({ ns.ItemName(e.item) or ("objet #" .. e.item), e.count, e.tabs }) end
end

function builders.pugs(add)
    -- uniquement les moyennes publiques (les commentaires sont privés)
    add({ "Joueur", "Classe", "Moyenne de la guilde", "Nombre de notes" })
    local list = {}
    for _, e in ipairs(ns.Pugs.List()) do if e.avg then list[#list + 1] = e end end
    table.sort(list, function(a, b) return a.avg < b.avg end)
    for _, e in ipairs(list) do
        add({ ns.ShortName(e.name), e.class and ns.ClassName(e.class) or "", (format("%.1f", e.avg):gsub("%.", ",")), e.count })
    end
end

local function Build(kind, sep, includeNoAddon)
    local lines = {}
    local function add(t)
        local out = {}
        for i = 1, #t do out[i] = Q(t[i]) end
        lines[#lines + 1] = table.concat(out, sep)
    end
    local b = builders[kind] or builders.roster
    b(add, includeNoAddon)
    local _, gname = ns.GuildKey()
    return {
        guild = gname, kind = kind, generated = date("%Y-%m-%d %H:%M"), sep = sep,
        tz = ns.TZOffset(), lines = lines,
    }
end

-- Renvoie les lignes CSV (aussi stockées dans CinisSyncDB.export pour ExportCSV.ps1)
function ns.BuildCSV(kind, sep, includeNoAddon)
    ns.db.export = Build(kind, sep or ";", includeNoAddon)
    return ns.db.export.lines
end

-- Instantané du roster pour le bot Discord (CinisBot), écrit à chaque /reload ou déconnexion,
-- dans un bloc à part pour ne pas écraser le dernier export manuel. Maître de guilde uniquement.
local snap = CreateFrame("Frame")
snap:RegisterEvent("PLAYER_LOGOUT")
snap:SetScript("OnEvent", function()
    if not (ns.db and ns.roster and #ns.roster > 0 and ns.IsGM and ns.IsGM()) then return end
    local ok, res = pcall(Build, "roster", ";", true)
    if ok and res and #res.lines > 1 then ns.db.discord = res end
end)
