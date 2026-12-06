-- CinisSync - Core : base de données, détection du profil, disponibilités, sérialisation
local ADDON, ns = ...
_G.CinisSync = ns

-- version lue dans le .toc (une seule source)
do
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or _G.GetAddOnMetadata
    local ok, v = false, nil
    if get then ok, v = pcall(get, ADDON, "Version") end
    ns.VERSION = (ok and type(v) == "string" and v ~= "") and v or "1.8.0"
end
ns.PREFIX = "CinisSync"
ns.SLOTS = 168 -- 7 jours x 24 heures

ns.DAYS = { "Lun", "Mar", "Mer", "Jeu", "Ven", "Sam", "Dim" }
ns.DAYS_LONG = { "Lundi", "Mardi", "Mercredi", "Jeudi", "Vendredi", "Samedi", "Dimanche" }

local floor, format, tconcat = math.floor, string.format, table.concat

---------------------------------------------------------------------------
-- Utilitaires
---------------------------------------------------------------------------
function ns.IsSecret(v)
    return type(issecretvalue) == "function" and issecretvalue(v) or false
end

function ns.Safe(v)
    if ns.IsSecret(v) then return nil end
    return v
end

-- Interface manette de Blizzard active ? Le pointeur de souris est alors caché mais reste
-- quelque part à l'écran : « la souris est au-dessus » et « bouton enfoncé » ne veulent plus rien dire.
function ns.GamePadActive()
    if C_GamePad and C_GamePad.IsEnabled then
        local ok, on = pcall(C_GamePad.IsEnabled)
        if ok and not ns.IsSecret(on) then return on and true or false end
    end
    if C_CVar and C_CVar.GetCVarBool then
        local ok, on = pcall(C_CVar.GetCVarBool, "GamePadEnable")
        if ok and not ns.IsSecret(on) then return on and true or false end
    end
    return false
end

-- Le glisser en cours doit-il s'arrêter ? (bouton relâché hors de la fenêtre, ou fenêtre cachée)
-- Avec la manette, le clic du curseur virtuel n'apparaît pas comme « bouton enfoncé » :
-- on se fie alors seulement au relâchement envoyé par le jeu.
function ns.DragShouldStop(frame)
    if frame and not frame:IsVisible() then return true end
    if ns.GamePadActive() then return false end
    return not IsMouseButtonDown("LeftButton")
end

-- Fonctions du jeu que ce client refuse aux addons (apprises à la première tentative)
function ns.Allowed(fnName)
    local f = ns.db and ns.db.settings and ns.db.settings.forbidden
    return not (f and f[fnName])
end

function ns.Forbid(fnName)
    if not (ns.db and ns.db.settings) then return end
    ns.db.settings.forbidden = ns.db.settings.forbidden or {}
    ns.db.settings.forbidden[fnName] = true
end

function ns.Print(...)
    print("|cffff8c1aCinisSync|r:", ...)
end

local timers = {}
function ns.Debounce(key, delay, fn)
    if timers[key] then timers[key]:Cancel() end
    timers[key] = C_Timer.NewTimer(delay, function()
        timers[key] = nil
        fn()
    end)
end

function ns.CancelDebounce(key)
    if timers[key] then timers[key]:Cancel(); timers[key] = nil end
end

function ns.Split(s, sep)
    local t, start = {}, 1
    while true do
        local i = s:find(sep, start, true)
        if not i then
            t[#t + 1] = s:sub(start)
            return t
        end
        t[#t + 1] = s:sub(start, i - 1)
        start = i + #sep
    end
end

-- Tronque une chaîne UTF-8 sans couper un caractère
function ns.Utf8Truncate(s, maxBytes)
    if #s <= maxBytes then return s end
    local out, len = {}, 0
    for ch in s:gmatch("[%z\1-\127\194-\244][\128-\191]*") do
        if len + #ch > maxBytes then break end
        out[#out + 1] = ch
        len = len + #ch
    end
    return tconcat(out)
end

-- Retire les caractères réservés au protocole
function ns.Clean(s, maxBytes)
    -- ^ sépare les champs du protocole, | est le code d'échappement du chat
    s = tostring(s or ""):gsub("[%^|\r\n\t]", "")
    if maxBytes then s = ns.Utf8Truncate(s, maxBytes) end
    return s
end

function ns.VersionNewer(a, b)
    local pa, pb = ns.Split(tostring(a), "."), ns.Split(tostring(b), ".")
    for i = 1, math.max(#pa, #pb) do
        local x, y = tonumber(pa[i]) or 0, tonumber(pb[i]) or 0
        if x ~= y then return x > y end
    end
    return false
end

function ns.Now()
    return GetServerTime and GetServerTime() or time()
end

function ns.Ago(ts)
    if not ts or ts <= 0 then return "?" end
    local d = ns.Now() - ts
    if d < 120 then return "à l'instant" end
    if d < 3600 then return format("il y a %d min", floor(d / 60)) end
    if d < 86400 then return format("il y a %d h", floor(d / 3600)) end
    return format("il y a %d j", floor(d / 86400))
end

function ns.ClassColor(classFile)
    local c
    if classFile and C_ClassColor and C_ClassColor.GetClassColor then
        local ok, col = pcall(C_ClassColor.GetClassColor, classFile)
        if ok then c = col end
    end
    if not c and classFile and RAID_CLASS_COLORS then c = RAID_CLASS_COLORS[classFile] end
    if c and c.r then
        return format("ff%02x%02x%02x", floor(c.r * 255), floor(c.g * 255), floor(c.b * 255))
    end
    return "ffbbbbbb"
end

function ns.ClassName(classFile, fallback)
    if classFile and LOCALIZED_CLASS_NAMES_MALE and LOCALIZED_CLASS_NAMES_MALE[classFile] then
        return LOCALIZED_CLASS_NAMES_MALE[classFile]
    end
    return fallback or classFile or "?"
end

-- Nom affiché : jamais de royaume (Forever), le nom de famille éventuel est gardé
function ns.ShortName(name)
    if not name or ns.IsSecret(name) then return "?" end
    name = tostring(name)
    local sep = Constants and Constants.CharacterNameSeparatorConsts
        and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_REALMNAME_SEPARATOR
    if type(sep) == "string" and sep ~= "" and sep ~= "-" then
        local i = name:find(sep, 1, true)
        if i then name = name:sub(1, i - 1) end
    end
    return (name:gsub("%-.*$", ""))
end

ns.ROLE_LABEL = { T = "Tank", H = "Soins", D = "DPS" }
ns.ROLE_ICON = {
    T = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:14:14:0:0:64:64:0:19:22:41|t",
    H = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:14:14:0:0:64:64:20:39:1:20|t",
    D = "|TInterface\\LFGFrame\\UI-LFG-ICON-PORTRAITROLES:14:14:0:0:64:64:20:39:22:41|t",
}

function ns.RolesText(roles, icons)
    if not roles or roles == "" then return "" end
    local out = {}
    for _, r in ipairs({ "T", "H", "D" }) do
        if roles:find(r, 1, true) then
            out[#out + 1] = icons and ns.ROLE_ICON[r] or ns.ROLE_LABEL[r]
        end
    end
    return tconcat(out, icons and "" or "/")
end

---------------------------------------------------------------------------
-- Base de données
---------------------------------------------------------------------------
local DEFAULT_SETTINGS = {
    sep = ";",
    includeNoAddon = true,
    minimapAngle = 210,
    hideMinimap = false,
    planningActiveOnly = true,
}

function ns.InitDB()
    CinisSyncDB = CinisSyncDB or {}
    local db = CinisSyncDB
    db.guilds = db.guilds or {}
    db.chars = db.chars or {}
    db.settings = db.settings or {}
    db.acct = db.acct or {}        -- réglages du compte (communs à tous les personnages)
    db.acct.main = db.acct.main or {} -- [guilde] = guid du personnage qui représente le compte
    db.myChars = db.myChars or {}  -- [guid] = { name, class, level, guild }
    db.gmNotes = nil               -- ancienne note GM locale (remplacée par le message des membres)
    for k, v in pairs(DEFAULT_SETTINGS) do
        if db.settings[k] == nil then db.settings[k] = v end
    end
    ns.db = db
end

function ns.GuildKey()
    if not IsInGuild or not IsInGuild() then return nil end
    local gname, _, _, grealm = GetGuildInfo("player")
    gname = ns.Safe(gname)
    if not gname or gname == "" then return nil end
    local realm = ns.Safe(grealm) or (GetNormalizedRealmName and GetNormalizedRealmName()) or "?"
    return gname .. "@" .. realm, gname
end

function ns.GuildData()
    local key, gname = ns.GuildKey()
    if not key then return nil end
    local g = ns.db.guilds[key]
    if not g then
        g = { name = gname }
        ns.db.guilds[key] = g
    end
    g.members = g.members or {}  -- [guid] = profil
    g.recipes = g.recipes or {}  -- [guid] = { [ligne de métier] = { name, line, ts, ids = "1,2,3" } }
    g.orders = g.orders or {}    -- [id] = commande
    g.news = nil                 -- ancienne fonction Annonces, retirée
    return g
end

function ns.MyGUID()
    if not ns.myGUID then ns.myGUID = UnitGUID("player") end
    return ns.myGUID
end

-- Réglages propres au personnage (dispos, rôles, note, spé forcée)
function ns.MyChar()
    local guid = ns.MyGUID()
    local c = ns.db.chars[guid]
    if not c then
        c = { avail = ns.db.lastAvail or "", roles = "", note = "" }
        ns.db.chars[guid] = c
    end
    return c
end

---------------------------------------------------------------------------
-- Disponibilités (grille 7x24, stockée en UTC, affichée en heure locale)
---------------------------------------------------------------------------
local HEX = "0123456789abcdef"

function ns.EncodeMask(m)
    local out = {}
    for n = 0, 41 do
        local v = 0
        for b = 0, 3 do
            if m[n * 4 + b] then v = v + 2 ^ b end
        end
        out[#out + 1] = HEX:sub(v + 1, v + 1)
    end
    return tconcat(out)
end

local decoded = {}
function ns.DecodeMask(s)
    if type(s) ~= "string" or #s ~= 42 then return {} end
    local m = decoded[s]
    if m then return m end
    m = {}
    for n = 0, 41 do
        local v = tonumber(s:sub(n + 1, n + 1), 16) or 0
        for b = 0, 3 do
            if v % 2 == 1 then m[n * 4 + b] = true end
            v = floor(v / 2)
        end
    end
    decoded[s] = m
    return m
end

-- Décalage horaire local - UTC, en heures
function ns.TZOffset()
    local now = time()
    local l, u = date("*t", now), date("!*t", now)
    local dd = l.yday - u.yday
    if dd > 1 then dd = -1 elseif dd < -1 then dd = 1 end
    return (l.hour - u.hour) + 24 * dd
end

-- Créneau local : 0..167, lundi 0h = 0
function ns.LocalToUTC(slot) return (slot - ns.TZOffset()) % 168 end
function ns.UTCToLocal(slot) return (slot + ns.TZOffset()) % 168 end

function ns.CurrentLocalSlot()
    local l = date("*t")
    local day = (l.wday + 5) % 7 -- 0 = lundi
    return day * 24 + l.hour
end

function ns.IsAvailableLocal(availHex, localSlot)
    local m = ns.DecodeMask(availHex)
    return m[ns.LocalToUTC(localSlot)] and true or false
end

function ns.HasAvail(availHex)
    return type(availHex) == "string" and #availHex == 42 and availHex:find("[1-9a-f]") ~= nil
end

-- Nombre d'heures avant la prochaine dispo (0 = maintenant), et le créneau local
function ns.NextAvailability(availHex, nextHex)
    nextHex = nextHex or availHex
    if not ns.HasAvail(availHex) and not ns.HasAvail(nextHex) then return nil end
    local m, m2 = ns.DecodeMask(availHex), ns.DecodeMask(nextHex)
    local off = ns.TZOffset()
    local now = ns.CurrentLocalSlot()
    for k = 0, 167 do
        local abs = now + k
        local s = abs % 168
        if (abs < 168 and m or m2)[(s - off) % 168] then return k, s end
    end
end

function ns.NextAvailabilityText(availHex, nextHex)
    local k, s = ns.NextAvailability(availHex, nextHex)
    if not k then return nil end
    if k == 0 then return "|cff33ff33Maintenant|r", 0 end
    local now = ns.CurrentLocalSlot()
    local today = floor(now / 24)
    local day, hour = floor(s / 24), s % 24
    local label
    if day == today and k < 24 then
        label = "Auj."
    elseif day == (today + 1) % 7 and k < 48 then
        label = "Demain"
    else
        label = ns.DAYS[day + 1]
    end
    return format("%s %dh", label, hour), k
end

---------------------------------------------------------------------------
-- Semaines datées : la « semaine type » (avail) sert par défaut ; une semaine précise
-- peut avoir ses propres dispos (plannings variables), jusqu'à 4 semaines à l'avance.
-- Clé d'une semaine : date du lundi (heure locale) « AAAAMMJJ ».
---------------------------------------------------------------------------
ns.WEEKS_AHEAD = 4

function ns.WeekKey(offset)
    local t = date("*t")
    local dow = (t.wday + 5) % 7
    local monday = time({ year = t.year, month = t.month, day = t.day - dow + 7 * (offset or 0), hour = 12 })
    return date("%Y%m%d", monday)
end

-- "20261116=hex,20261123=hex" <-> { [clé] = hex }
local weeksCache = {}
function ns.DecodeWeeks(s)
    if type(s) ~= "string" or s == "" then return {} end
    local w = weeksCache[s]
    if w then return w end
    w = {}
    for k, hex in s:gmatch("(%d%d%d%d%d%d%d%d)=(%x+)") do
        if #hex == 42 then w[k] = hex end
    end
    weeksCache[s] = w
    return w
end

function ns.EncodeWeeks(w)
    local keys = {}
    for k in pairs(w or {}) do keys[#keys + 1] = k end
    table.sort(keys)
    local out = {}
    for _, k in ipairs(keys) do out[#out + 1] = k .. "=" .. w[k] end
    return tconcat(out, ",")
end

-- Dispos (hex) d'un profil pour la semaine affichée (0 = cette semaine)
function ns.AvailFor(rec, offset)
    if not rec then return "" end
    local w = ns.DecodeWeeks(rec.weeks)
    return w[ns.WeekKey(offset)] or rec.avail or ""
end

-- Mes semaines datées : on oublie les semaines passées et celles trop lointaines
function ns.MyWeeks()
    local a = ns.Acct()
    a.weeks = a.weeks or {}
    local first, last = ns.WeekKey(0), ns.WeekKey(ns.WEEKS_AHEAD)
    for k in pairs(a.weeks) do
        if k < first or k > last then a.weeks[k] = nil end
    end
    return a.weeks
end

-- "20h-23h, 14h-16h" pour un jour (0..6) en heure locale
function ns.DayRanges(availHex, day)
    local m = ns.DecodeMask(availHex)
    local off = ns.TZOffset()
    local ranges, startH = {}, nil
    for h = 0, 24 do
        local on = h < 24 and m[(day * 24 + h - off) % 168]
        if on and not startH then
            startH = h
        elseif not on and startH then
            ranges[#ranges + 1] = format("%dh-%dh", startH, h)
            startH = nil
        end
    end
    return tconcat(ranges, ", ")
end

---------------------------------------------------------------------------
-- Détection du profil du joueur
---------------------------------------------------------------------------
local function ParseTalentTab(...)
    local a, b = ...
    if type(a) == "string" then
        return a, select(3, ...)                     -- name, icon, points, ...
    elseif type(b) == "string" then
        return b, select(5, ...)                     -- id, name, desc, icon, points, ...
    end
end

-- Liste des spés/arbres disponibles + spé auto détectée
function ns.ScanSpec()
    local options, autoName, autoRole = {}, nil, nil
    local getSpec = (C_SpecializationInfo and C_SpecializationInfo.GetSpecialization) or _G.GetSpecialization
    local getInfo = (C_SpecializationInfo and C_SpecializationInfo.GetSpecializationInfo) or _G.GetSpecializationInfo
    local getNum = (C_SpecializationInfo and C_SpecializationInfo.GetNumSpecializations) or _G.GetNumSpecializations

    -- 1) Système de spécialisations moderne
    if getInfo and getNum then
        local ok, n = pcall(getNum)
        if ok and type(n) == "number" and n > 0 then
            for i = 1, n do
                local ok2, _, name = pcall(getInfo, i)
                if ok2 and type(name) == "string" and not ns.IsSecret(name) then options[#options + 1] = name end
            end
        end
        if getSpec then
            local ok3, idx = pcall(getSpec)
            if ok3 and type(idx) == "number" and idx > 0 then
                local ok4, _, name, _, _, role = pcall(getInfo, idx)
                if ok4 and type(name) == "string" and not ns.IsSecret(name) then
                    autoName = name
                    autoRole = (role == "TANK" and "T") or (role == "HEALER" and "H") or (role == "DAMAGER" and "D") or nil
                end
            end
        end
    end

    -- 2) Arbres de talents façon Classic : l'arbre avec le plus de points
    if #options == 0 and GetNumTalentTabs and GetTalentTabInfo then
        local ok, n = pcall(GetNumTalentTabs)
        local best = 0
        if ok and type(n) == "number" then
            for i = 1, n do
                local ok2, name, points = pcall(function() return ParseTalentTab(GetTalentTabInfo(i)) end)
                if ok2 and type(name) == "string" and not ns.IsSecret(name) then
                    options[#options + 1] = name
                    points = tonumber(points) or 0
                    if points > best then best, autoName = points, name end
                end
            end
        end
    end
    return options, autoName, autoRole
end

local function SafeNum(v) v = ns.Safe(v); return tonumber(v) or 0 end

function ns.ScanProfessions()
    local list = {}
    -- 1) API GetProfessions (client Forever / moderne)
    if GetProfessions and GetProfessionInfo then
        local r = { pcall(GetProfessions) }
        if r[1] then
            for slot = 1, 6 do
                local idx = r[slot + 1]
                if idx then
                    local ok, name, _, rank, maxRank, _, _, skillLine = pcall(GetProfessionInfo, idx)
                    name = ok and ns.Safe(name)
                    if ok and type(name) == "string" then ns.LearnProfName(ns.Safe(skillLine), name) end
                    if type(name) == "string" and name ~= "" then
                        list[#list + 1] = { name = name, rank = SafeNum(rank), max = SafeNum(maxRank), primary = slot <= 2 }
                    end
                end
            end
            if #list > 0 then return list end
        end
    end
    -- 2) Liste des compétences façon Classic
    if GetNumSkillLines and GetSkillLineInfo then
        local section
        for i = 1, GetNumSkillLines() do
            local name, isHeader, _, rank, _, _, maxRank, isAbandonable = GetSkillLineInfo(i)
            if isHeader then
                section = (name == TRADE_SKILLS and "P") or (name == SECONDARY_SKILLS and "S") or nil
            elseif name and (section or isAbandonable) then
                list[#list + 1] = { name = name, rank = tonumber(rank) or 0, max = tonumber(maxRank) or 0,
                    primary = (section == "P") or (section == nil and isAbandonable) or false }
            end
        end
    end
    return list
end

function ns.ScanItemLevel()
    if GetAverageItemLevel then
        local ok, overall, equipped = pcall(GetAverageItemLevel)
        local v = ok and (tonumber(ns.Safe(equipped)) or tonumber(ns.Safe(overall)))
        if v and v > 0 then return floor(v + 0.5) end
    end
    local total, n = 0, 0
    local getLvl = (C_Item and C_Item.GetDetailedItemLevelInfo) or _G.GetDetailedItemLevelInfo
    for slot = 1, 18 do
        if slot ~= 4 then
            local link = GetInventoryItemLink("player", slot)
            if link and getLvl then
                local ok, lvl = pcall(getLvl, link)
                if ok and tonumber(lvl) then total, n = total + lvl, n + 1 end
            end
        end
    end
    return n > 0 and floor(total / n + 0.5) or 0
end

function ns.MyRosterName()
    local guid = ns.MyGUID()
    if ns.rosterByGUID and ns.rosterByGUID[guid] then return ns.rosterByGUID[guid].name end
    local name, realm = UnitFullName("player")
    name = ns.Safe(name) or "?"
    realm = ns.Safe(realm) or (GetNormalizedRealmName and GetNormalizedRealmName()) or ""
    return realm ~= "" and (name .. "-" .. realm) or name
end

-- Construit l'enregistrement du joueur (sans horodatage)
-- Réglages du compte : identifiant, dispos, rôles main / off spé
function ns.Acct()
    local a = ns.db.acct
    if not a.id then
        local t = {}
        for i = 1, 12 do t[i] = string.format("%x", math.random(0, 15)) end
        a.id = table.concat(t)
    end
    if a.avail == nil then -- reprise des réglages de la version précédente (par personnage)
        local c = ns.MyChar()
        a.avail = (c.avail ~= "" and c.avail) or ns.db.lastAvail or ""
        local old = (c.roles or ""):gsub("%-", "")
        a.mainRole = old:sub(1, 1) ~= "" and old:sub(1, 1) or nil
        a.offRole = old:sub(2, 2) ~= "" and old:sub(2, 2) or nil
    end
    return a
end

-- Personnage qui représente le compte dans cette guilde (les autres sont des alts masqués)
function ns.MainGUID()
    local key = ns.GuildKey()
    return key and ns.db.acct.main[key] or nil
end

function ns.SetMainGUID(guid)
    local key = ns.GuildKey()
    if key then ns.db.acct.main[key] = guid end
end

-- Mes personnages connus dans cette guilde
function ns.RegisterMyChar()
    local key = ns.GuildKey()
    if not key then return end
    local _, class = UnitClass("player")
    ns.db.myChars[ns.MyGUID()] = { name = ns.MyRosterName(), class = ns.Safe(class), level = UnitLevel("player") or 0, guild = key }
    if not ns.MainGUID() then ns.SetMainGUID(ns.MyGUID()) end
end

function ns.MyChars()
    local key, list = ns.GuildKey(), {}
    for guid, c in pairs(ns.db.myChars) do
        if c.guild == key then list[#list + 1] = { guid = guid, name = c.name, class = c.class, level = c.level } end
    end
    table.sort(list, function(a, b) return (a.name or "") < (b.name or "") end)
    return list
end

-- Rôles main / off spé d'un profil (compatible avec les profils des versions précédentes)
function ns.RolesOf(r)
    if not r then return nil, nil end
    local main = r.mainRole ~= "" and r.mainRole or nil
    local off = r.offRole ~= "" and r.offRole or nil
    if not main and not off then
        local roles = (r.roles or ""):gsub("%-", "")
        main = roles:sub(1, 1) ~= "" and roles:sub(1, 1) or nil
        off = roles:sub(2, 2) ~= "" and roles:sub(2, 2) or nil
    end
    return main, off
end

function ns.BuildMyRecord()
    local c = ns.MyChar()
    local a = ns.Acct()
    local _, classFile = UnitClass("player")
    local options, autoSpec, autoRole = ns.ScanSpec()
    ns.specOptions, ns.autoSpec, ns.autoRole = options, autoSpec, autoRole
    local main = a.mainRole or autoRole
    local off = a.offRole
    local roles = (main or "") .. ((off and off ~= main) and off or "")
    return {
        mainRole = main or "", offRole = off or "", acct = a.id, mainGUID = ns.MainGUID() or "",
        staff = ns.IsStaff and ns.IsStaff() or false,
        guid = ns.MyGUID(),
        name = ns.MyRosterName(),
        class = ns.Safe(classFile) or "",
        level = UnitLevel("player") or 0,
        ilvl = ns.ScanItemLevel(),
        spec = "", -- plus de spé affichée : les rôles main / off spé suffisent
        roles = roles,
        profs = ns.ScanProfessions(),
        avail = a.avail or "",
        weeks = ns.EncodeWeeks(ns.MyWeeks()),
        note = "",
        ver = ns.VERSION,
        hof = ns.Stats and ns.Stats.Encoded() or "", -- Hall of Fame + accès Onyxia (1.7.0)
        gear = ns.Stats and ns.Stats.EncodedGear() or "", -- équipement, pour la fiche (1.8.0)
    }
end

---------------------------------------------------------------------------
-- Métiers : un même métier porte un nom différent selon la langue du client
-- (Couture / Tailoring / Schneiderei...). On les identifie par leur numéro de ligne
-- de compétence, et on affiche toujours le nom dans la langue de CE client.
---------------------------------------------------------------------------
local PROF_NAMES = {
    -- id = { enUS, frFR, deDE, esES/esMX, itIT, ptBR, ruRU }
    [171] = { "Alchemy", "Alchimie", "Alchemie", "Alquimia", "Alchimia", "Alquimia", "Алхимия" },
    [164] = { "Blacksmithing", "Forge", "Schmiedekunst", "Herrería", "Forgiatura", "Ferraria", "Кузнечное дело" },
    [333] = { "Enchanting", "Enchantement", "Verzauberkunst", "Encantamiento", "Incantamento", "Encantamento", "Наложение чар" },
    [202] = { "Engineering", "Ingénierie", "Ingenieurskunst", "Ingeniería", "Ingegneria", "Engenharia", "Инженерное дело" },
    [182] = { "Herbalism", "Herboristerie", "Kräuterkunde", "Herboristería", "Erbalismo", "Herborismo", "Травничество" },
    [773] = { "Inscription", "Calligraphie", "Inschriftenkunde", "Inscripción", "Runografia", "Escrivania", "Начертание" },
    [755] = { "Jewelcrafting", "Joaillerie", "Juwelierskunst", "Joyería", "Oreficeria", "Joalheria", "Ювелирное дело" },
    [165] = { "Leatherworking", "Travail du cuir", "Lederverarbeitung", "Peletería", "Conciatura", "Couraria", "Кожевничество" },
    [186] = { "Mining", "Minage", "Bergbau", "Minería", "Estrazione", "Mineração", "Горное дело" },
    [393] = { "Skinning", "Dépeçage", "Kürschnerei", "Desuello", "Scuoiatura", "Esfolamento", "Снятие шкур" },
    [197] = { "Tailoring", "Couture", "Schneiderei", "Sastrería", "Sartoria", "Alfaiataria", "Портняжное дело" },
    [185] = { "Cooking", "Cuisine", "Kochkunst", "Cocina", "Cucina", "Culinária", "Кулинария" },
    [356] = { "Fishing", "Pêche", "Angeln", "Pesca", "Pesca", "Pesca", "Рыбная ловля" },
    [129] = { "First Aid", "Secourisme", "Erste Hilfe", "Primeros auxilios", "Primo soccorso", "Primeiros Socorros", "Первая помощь" },
    [794] = { "Archaeology", "Archéologie", "Archäologie", "Arqueología", "Archeologia", "Arqueologia", "Археология" },
}
local LOCALE_COL = { enUS = 1, enGB = 1, frFR = 2, deDE = 3, esES = 4, esMX = 4, itIT = 5, ptBR = 6, ruRU = 7 }

local profByName = {}  -- [nom en minuscules, toutes langues] = id
local learnedName = {} -- [id] = nom donné par ce client (le plus fiable)
for id, names in pairs(PROF_NAMES) do
    for _, n in ipairs(names) do profByName[n:lower()] = id end
end

-- Ce client vient de nous donner le nom d'un métier : on le retient (prioritaire sur la table)
function ns.LearnProfName(id, name)
    id = tonumber(id)
    if not id or id == 0 or type(name) ~= "string" or name == "" or ns.IsSecret(name) then return end
    learnedName[id] = name
    profByName[name:lower()] = id
end

-- Numéro du métier à partir d'un nom (n'importe quelle langue) ou d'un numéro
function ns.ProfID(nameOrID)
    local n = tonumber(nameOrID)
    if n then return n end
    if type(nameOrID) ~= "string" then return nil end
    return profByName[nameOrID:lower()]
end

-- Nom du métier dans la langue de ce client
function ns.ProfLocalName(id)
    id = tonumber(id)
    if not id then return nil end
    if learnedName[id] then return learnedName[id] end
    local T = C_TradeSkillUI
    if T and T.GetTradeSkillDisplayName then
        local ok, n = pcall(T.GetTradeSkillDisplayName, id)
        if ok and type(n) == "string" and n ~= "" and not ns.IsSecret(n) then
            ns.LearnProfName(id, n)
            return n
        end
    end
    local names = PROF_NAMES[id]
    local col = LOCALE_COL[GetLocale and GetLocale() or ""] or 2 -- interface de l'addon en français
    return names and names[col] or nil
end

-- Nom reçu d'un autre joueur (peut-être dans une autre langue) -> nom dans ma langue
function ns.LocalProfName(name, id)
    local pid = tonumber(id) or ns.ProfID(name)
    return (pid and ns.ProfLocalName(pid)) or name
end

-- Remet dans ma langue tous les noms de métiers déjà enregistrés (profils, recettes, commandes)
function ns.NormalizeProfNames()
    local g = ns.GuildData()
    if not g then return 0 end
    pcall(ns.ScanProfessions) -- apprend les noms exacts de mes propres métiers
    local changed = 0
    local function fix(name, id)
        local n = ns.LocalProfName(name, id)
        if n ~= name then changed = changed + 1 end
        return n
    end
    for _, rec in pairs(g.members) do
        if type(rec.profs) == "table" then
            -- deux entrées pour le même métier (ancien nom + nouveau) : on garde la plus haute
            local seen, out = {}, {}
            for _, p in ipairs(rec.profs) do
                p.name = fix(p.name)
                local prev = seen[p.name]
                if not prev then seen[p.name] = p; out[#out + 1] = p
                elseif (p.rank or 0) > (prev.rank or 0) then prev.rank, prev.max = p.rank, p.max; changed = changed + 1
                else changed = changed + 1 end
            end
            rec.profs = out
        end
    end
    for _, profs in pairs(g.recipes) do
        -- même métier enregistré sous deux clés (nom puis numéro) : on garde la plus récente
        local byID = {}
        for key, r in pairs(profs) do
            r.name = fix(r.name, r.line)
            local id = ns.ProfID(r.line) or ns.ProfID(r.name)
            if id then
                local other = byID[id]
                if other and other ~= key then
                    local keep, drop = key, other
                    if (profs[other].ts or 0) >= (r.ts or 0) then keep, drop = other, key end
                    profs[drop] = nil
                    byID[id] = keep
                    changed = changed + 1
                else
                    byID[id] = key
                end
            end
        end
    end
    for _, o in pairs(g.orders) do
        if o.prof and o.prof ~= "" then o.prof = fix(o.prof) end
    end
    if changed > 0 then ns.recipeIndexDirty = true end
    return changed
end

---------------------------------------------------------------------------
-- Sérialisation (champs séparés par ^, métiers par ~, sous-champs par :)
---------------------------------------------------------------------------
local REC_VERSION = "1"

function ns.Serialize(r)
    local profs = {}
    for _, p in ipairs(r.profs or {}) do
        profs[#profs + 1] = tconcat({ (ns.Clean(p.name, 40):gsub("[~:]", "")), p.rank or 0, p.max or 0, p.primary and 1 or 0 }, ":")
    end
    return tconcat({
        REC_VERSION,
        ns.Clean(r.guid),
        (tostring(r.name or ""):gsub("[%^|]", "")),
        r.ts or 0,
        ns.Clean(r.class, 20),
        r.level or 0,
        r.ilvl or 0,
        ns.Clean(r.spec, 40),
        ns.Clean(r.roles, 3),
        tconcat(profs, "~"),
        ns.Clean(r.avail, 42),
        ns.Clean(r.note, 80),
        ns.Clean(r.ver, 12),
        -- champs ajoutés en 1.4.0 (ignorés par les versions précédentes)
        ns.Clean(r.mainRole, 1),
        ns.Clean(r.offRole, 1),
        ns.Clean(r.acct, 16),
        ns.Clean(r.mainGUID, 40),
        r.staff and "1" or "",
        -- 1.4.3 : semaines datées
        ns.Clean(r.weeks, 300),
        -- 1.7.0 : statistiques (Hall of Fame, accès Onyxia)
        ns.Clean(r.hof, 1400),
        -- 1.8.0 : équipement (fiche du membre)
        ns.Clean(r.gear, 900),
    }, "^")
end

function ns.Deserialize(s)
    local f = ns.Split(s, "^")
    if f[1] ~= REC_VERSION or #f < 13 then return nil end
    if not f[2]:find("^Player%-") then return nil end
    local profs = {}
    if f[10] ~= "" then
        for _, ps in ipairs(ns.Split(f[10], "~")) do
            local p = ns.Split(ps, ":")
            if p[1] and p[1] ~= "" then
                profs[#profs + 1] = { name = ns.LocalProfName(p[1]), rank = tonumber(p[2]) or 0, max = tonumber(p[3]) or 0, primary = p[4] == "1" }
            end
        end
    end
    return {
        guid = f[2], name = f[3], ts = tonumber(f[4]) or 0, class = f[5],
        level = tonumber(f[6]) or 0, ilvl = tonumber(f[7]) or 0, spec = f[8], roles = f[9],
        profs = profs, avail = f[11], note = f[12], ver = f[13],
        mainRole = (f[14] or ""):match("^[THD]?$") or "", offRole = (f[15] or ""):match("^[THD]?$") or "",
        acct = (f[16] or ""):match("^%x*$") or "", mainGUID = (f[17] or ""):find("^Player%-") and f[17] or "",
        staff = f[18] == "1",
        weeks = ns.EncodeWeeks(ns.DecodeWeeks(f[19] or "")),
        hof = ns.Stats and ns.Stats.Valid(f[20]) and f[20] or nil,
        gear = ns.Stats and ns.Stats.ValidGear(f[21]) and f[21] ~= "" and f[21] or nil,
    }
end

-- Enregistre un profil reçu s'il est plus récent. Renvoie true si mis à jour.
function ns.StoreRecord(rec)
    local g = ns.GuildData()
    if not g or not rec or not rec.guid then return false end
    if rec.guid == ns.MyGUID() then return false end -- je suis la source de vérité pour moi
    local old = g.members[rec.guid]
    if old and (old.ts or 0) >= (rec.ts or 0) then return false end
    rec.received = ns.Now()
    g.members[rec.guid] = rec
    if rec.ver and ns.VersionNewer(rec.ver, ns.VERSION) and not ns.warnedVersion then
        ns.warnedVersion = true
        ns.Print(format("Une version plus récente (%s) est utilisée dans la guilde.", rec.ver))
    end
    return true
end

-- Met à jour mon profil ; renvoie true s'il a changé (et doit être diffusé)
function ns.UpdateMyRecord(force)
    local g = ns.GuildData()
    if not g then return false end
    local rec = ns.BuildMyRecord()
    rec.ts = 0
    local sig = ns.Serialize(rec)
    local old = g.members[rec.guid]
    if not force and old and old._sig == sig then return false end
    -- toujours plus récent que la version précédente, même dans la même seconde
    rec.ts = math.max(ns.Now(), ((old and old.ts) or 0) + 1)
    rec._sig = sig
    g.members[rec.guid] = rec
    return true
end

---------------------------------------------------------------------------
-- Roster de guilde
---------------------------------------------------------------------------
ns.roster, ns.rosterByGUID, ns.rosterByName = {}, {}, {}
ns.rosterByKey = {} -- [nom en minuscules, sans royaume] = membre (pour la file d'envoi)

function ns.RequestRoster()
    if C_GuildInfo and C_GuildInfo.GuildRoster then
        pcall(C_GuildInfo.GuildRoster)
    elseif GuildRoster then
        pcall(GuildRoster)
    end
end

function ns.RebuildRoster()
    if not IsInGuild() then
        ns.roster, ns.rosterByGUID, ns.rosterByName, ns.rosterByKey = {}, {}, {}, {}
        return
    end
    local n = GetNumGuildMembers() or 0
    if n == 0 then return end
    local list, byGUID, byName, byKey = {}, {}, {}, {}
    for i = 1, n do
        local name, rank, rankIndex, level, classLoc, zone, note, _, online, _, classFile,
              _, _, _, _, _, guid = GetGuildRosterInfo(i)
        name, guid = ns.Safe(name), ns.Safe(guid)
        if name and guid then
            local hours = 0
            if not online and GetGuildRosterLastOnline then
                local y, mo, d, h = GetGuildRosterLastOnline(i)
                hours = (y or 0) * 8760 + (mo or 0) * 720 + (d or 0) * 24 + (h or 0)
            end
            local m = {
                guid = guid, name = name, rank = ns.Safe(rank) or "", rankIndex = rankIndex or 99,
                level = level or 0, classLoc = ns.Safe(classLoc), class = ns.Safe(classFile),
                zone = ns.Safe(zone), online = online and true or false, lastOnline = hours,
                publicNote = ns.Safe(note) or "",
            }
            list[#list + 1] = m
            byGUID[guid] = m
            byName[name] = m
            if ns.NameKey then byKey[ns.NameKey(name)] = m end
        end
    end
    ns.roster, ns.rosterByGUID, ns.rosterByName, ns.rosterByKey = list, byGUID, byName, byKey
    ns.rosterTime = GetTime()
    if ns.OnRosterForQueue then ns.OnRosterForQueue() end -- vide la file vers ceux qui viennent de se déconnecter
end

function ns.StatusText(m)
    if not m then return "" end
    if m.online then return "|cff33ff33En ligne|r" end
    local h = m.lastOnline or 0
    if h < 1 then return "< 1 h" end
    if h < 24 then return format("%d h", h) end
    if h < 24 * 60 then return format("%d j", floor(h / 24)) end
    return format("%d mois", floor(h / 720))
end

-- Fusionne roster + profils : une entrée par membre
-- includeAlts : garder aussi les alts (artisans) ; sinon un seul personnage par compte
function ns.BuildEntries(includeAlts)
    local g = ns.GuildData()
    local members = g and g.members or {}
    local entries = {}
    local useRoster = #ns.roster > 0
    -- alts : profils qui désignent un autre personnage (présent dans la guilde) comme principal
    -- (le maître de guilde peut corriger ce choix : sa décision l'emporte)
    local hidden, alts, mainOf = {}, {}, {}
    local function consider(guid)
        if mainOf[guid] ~= nil then return end
        local main = ns.Mains.MainOf(guid, members[guid])
        mainOf[guid] = main or false
        if main and (members[main] or ns.rosterByGUID[main]) then
            hidden[guid] = true
            alts[main] = (alts[main] or 0) + 1
        end
    end
    for guid in pairs(members) do consider(guid) end
    for guid in pairs(ns.Mains.All()) do consider(guid) end
    local function add(guid, m, rec)
        if hidden[guid] and not includeAlts then return end
        local e = {
            guid = guid, m = m, rec = rec,
            name = (m and m.name) or (rec and rec.name) or "?",
            class = (rec and rec.class ~= "" and rec.class) or (m and m.class),
            level = math.max((m and m.level) or 0, (rec and rec.level) or 0),
        }
        e.short = ns.ShortName(e.name)
        e.classLoc = ns.ClassName(e.class, m and m.classLoc)
        e.alts = alts[guid] or 0
        e.mainGUID = hidden[guid] and mainOf[guid] or nil
        e.mainRole, e.offRole = ns.RolesOf(rec)
        if rec then
            e.nextText, e.nextHours = ns.NextAvailabilityText(ns.AvailFor(rec, 0), ns.AvailFor(rec, 1))
        end
        entries[#entries + 1] = e
    end
    if useRoster then
        for _, m in ipairs(ns.roster) do add(m.guid, m, members[m.guid]) end
    else
        for guid, rec in pairs(members) do add(guid, nil, rec) end
    end
    return entries
end

function ns.ProfsText(rec, primaryOnly)
    if not rec or not rec.profs then return "" end
    local out = {}
    for _, p in ipairs(rec.profs) do
        if p.primary or not primaryOnly then
            out[#out + 1] = format("%s %d", p.name, p.rank or 0)
        end
    end
    return tconcat(out, ", ")
end

-- Supprime les profils des personnages qui ne sont plus dans la guilde
function ns.Purge()
    local g = ns.GuildData()
    if not g or #ns.roster == 0 then return 0 end
    local n = 0
    for guid in pairs(g.members) do
        if not ns.rosterByGUID[guid] then
            g.members[guid] = nil
            n = n + 1
        end
    end
    return n
end
