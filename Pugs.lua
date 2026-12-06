-- CinisSync - Joueurs PU (hors guilde)
--   * Note de 1 à 10 : partagée ANONYMEMENT, la guilde ne voit que la moyenne et le nombre de notes.
--   * Commentaire écrit : PRIVÉ, reste sur ce compte, n'est jamais envoyé.
-- Clic droit sur un nom dans le chat > « CinisSync », ou onglet PU > « Mon groupe ».
local ADDON, ns = ...

local P = {}
ns.Pugs = P

local format = string.format
local warned = {} -- [nom] = true : déjà signalé dans le chat cette session

---------------------------------------------------------------------------
-- Noms
---------------------------------------------------------------------------
local function MyRealm() return (GetNormalizedRealmName and GetNormalizedRealmName()) or "" end

function P.FullName(name, realm)
    if type(name) ~= "string" or ns.IsSecret(name) or name == "" then return nil end
    if name:find("-", 1, true) then return name end
    if type(realm) ~= "string" or ns.IsSecret(realm) or realm == "" then realm = MyRealm() end
    return name .. "-" .. realm:gsub("%s", "")
end

function P.FromUnit(unit)
    if not unit or ns.IsSecret(unit) then return nil end
    local okE, exists = pcall(UnitExists, unit)
    local okP, isPlayer = pcall(UnitIsPlayer, unit)
    if not (okE and ns.Safe(exists) and okP and ns.Safe(isPlayer)) then return nil end
    local name, realm = UnitFullName(unit)
    local _, class = UnitClass(unit)
    return P.FullName(name, realm), ns.Safe(class), ns.Safe(UnitGUID(unit))
end

-- Découpe un nom en (prénom, royaume) normalisés, quel que soit le séparateur du client
local function Parts(full)
    full = tostring(full or ""):lower()
    local base, realm = full:match("^([^%-]+)%-(.+)$")
    if not base then
        local sep = Constants and Constants.CharacterNameSeparatorConsts
            and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_REALMNAME_SEPARATOR
        if sep and sep ~= "" then
            local i = full:find(sep:lower(), 1, true)
            if i then base, realm = full:sub(1, i - 1), full:sub(i + #sep) end
        end
    end
    base = base or full
    base = base:match("^(%S+)") or base -- sans nom de famille éventuel
    return base, (realm or ""):gsub("[%s']", "")
end

local byBase, byBaseRef
local function GuildNames()
    if byBaseRef ~= ns.roster then
        byBase, byBaseRef = {}, ns.roster
        for _, m in ipairs(ns.roster or {}) do
            local b, r = Parts(m.name)
            byBase[b] = byBase[b] or {}
            byBase[b][r] = true
        end
    end
    return byBase
end

-- Membre de la guilde (ou moi) ? En cas de doute, on répond oui : on ne note jamais un membre.
function P.IsGuildMate(full, guid, unit)
    if unit and not ns.IsSecret(unit) and UnitIsInMyGuild then
        local ok, v = pcall(UnitIsInMyGuild, unit)
        if ok and v and not ns.IsSecret(v) then return true end
    end
    if guid and (guid == ns.MyGUID() or (ns.rosterByGUID and ns.rosterByGUID[guid])) then return true end
    if not full then return true end
    if not ns.roster or #ns.roster == 0 then return true end -- liste de la guilde pas encore chargée
    if full == ns.MyRosterName() or (ns.rosterByName and ns.rosterByName[full]) then return true end
    local b, r = Parts(full)
    local realms = GuildNames()[b]
    if realms then
        local mine = MyRealm():lower():gsub("[%s']", "")
        if r == "" or realms[r] or realms[""] or (r == mine and realms[mine]) then return true end
    end
    local myBase = Parts(ns.MyRosterName())
    return b == myBase and (r == "" or r == MyRealm():lower():gsub("[%s']", ""))
end

-- Retire toute note ou tout commentaire enregistré sur un membre de la guilde
function P.PurgeGuildMates()
    if not ns.roster or #ns.roster == 0 then return end
    for name in pairs(P.Shared() or {}) do
        if P.IsGuildMate(name) then P.Shared()[name] = nil end
    end
    for name in pairs(P.Mine()) do
        if P.IsGuildMate(name) then P.Mine()[name] = nil end
    end
end

---------------------------------------------------------------------------
-- Données
--   partagé (guilde) : g.pugs[nom] = { class, votes = { [id anonyme] = { n (0 = retirée), ts } } }
--   privé (compte)   : CinisSyncDB.pugMine[nom] = { n, ts, zone, class, by, text }
---------------------------------------------------------------------------
-- Identifiant de vote anonyme, un par compte (les alts ne votent qu'une fois)
local function VoterID()
    if not ns.db.voterId then
        local t = {}
        for i = 1, 12 do t[i] = string.format("%x", math.random(0, 15)) end
        ns.db.voterId = table.concat(t)
    end
    return ns.db.voterId
end

function P.Shared()
    local g = ns.GuildData()
    if not g then return nil end
    g.pugs = g.pugs or {}
    return g.pugs
end

function P.Mine()
    ns.db.pugMine = ns.db.pugMine or {}
    return ns.db.pugMine
end

-- Ancien format (votes nominatifs) : je garde ma note, le reste est effacé
function P.Migrate()
    local me = ns.MyGUID()
    for _, g in pairs(ns.db.guilds or {}) do
        local old = false
        for _, e in pairs(g.pugs or {}) do
            for id in pairs(e.votes or {}) do if tostring(id):find("^Player%-") then old = true end end
        end
        if old then
            for name, e in pairs(g.pugs) do
                local v = e.votes and e.votes[me]
                if v and (v.n or 0) > 0 and not P.Mine()[name] then
                    P.Mine()[name] = { n = v.n, ts = v.ts, zone = v.zone, class = e.class, by = v.by }
                end
            end
            g.pugs = {}
        end
    end
    if ns.db.pugs then -- notes « personnelles » d'une version de test
        for name, e in pairs(ns.db.pugs) do if not P.Mine()[name] then P.Mine()[name] = e end end
        ns.db.pugs = nil
    end
    -- mes notes doivent figurer dans la moyenne partagée
    local shared = P.Shared()
    if shared then
        for name, e in pairs(P.Mine()) do
            if (e.n or 0) > 0 then
                shared[name] = shared[name] or { votes = {}, class = e.class }
                shared[name].votes = shared[name].votes or {}
                if not shared[name].votes[VoterID()] then shared[name].votes[VoterID()] = { n = e.n, ts = e.ts or ns.Now() } end
            end
        end
    end
end

-- Moyenne de la guilde, nombre de notes, ma note, mon entrée privée
P.MAX_AGE = 180 * 86400 -- une note de plus de 6 mois ne compte plus dans la moyenne

local function Fresh(v) return (v.ts or 0) >= ns.Now() - P.MAX_AGE end

-- Empreinte de synchro : les notes encore prises en compte
function P.AddFingerprint(add)
    for _, s in pairs(P.Shared() or {}) do
        for _, v in pairs(s.votes or {}) do
            if Fresh(v) then add(v.ts, 7) end
        end
    end
end

-- Retire les notes partagées trop anciennes (mes notes et commentaires privés sont gardés)
function P.PruneOld()
    for name, s in pairs(P.Shared() or {}) do
        local any = false
        for id, v in pairs(s.votes or {}) do
            if Fresh(v) then any = true else s.votes[id] = nil end
        end
        if not any then P.Shared()[name] = nil end
    end
end

function P.Score(full)
    local shared = P.Shared()
    local e = full and shared and shared[full]
    local mineEntry = full and P.Mine()[full]
    local mine = mineEntry and (mineEntry.n or 0) > 0 and mineEntry.n or nil
    local sum, count = 0, 0
    for _, v in pairs(e and e.votes or {}) do
        if (v.n or 0) > 0 and Fresh(v) then sum, count = sum + v.n, count + 1 end
    end
    if count == 0 then return nil, 0, mine, mineEntry end
    return sum / count, count, mine, mineEntry
end

function P.ScoreText(avg, count)
    if not avg then return "|cff999999pas de note|r" end
    local color = avg >= 7 and "|cff33ff33" or (avg <= 4 and "|cffff4040" or "|cffffd100")
    local label = avg >= 7 and "bonne expérience" or (avg <= 4 and "mauvaise expérience" or "mitigé")
    return format("%s%s/10|r (%d note%s) - %s", color, (format("%.1f", avg):gsub("%.", ",")), count, count > 1 and "s" or "", label)
end

local function Zone()
    if IsInInstance and IsInInstance() and GetInstanceInfo then
        local name = GetInstanceInfo()
        if name then return name end
    end
    return GetRealZoneText and GetRealZoneText() or ""
end

local function Serialize(target, class, id, v)
    return table.concat({ "2", (target:gsub("[%^|]", "")), ns.Clean(class, 20), id, v.n or 0, v.ts or 0 }, "^")
end

-- Ma note (0 = retirer) : partagée anonymement
function P.Vote(full, n, class)
    if not full or P.IsGuildMate(full) then return end
    n = math.max(0, math.min(10, math.floor(tonumber(n) or 0)))
    local mine = P.Mine()
    local e = mine[full] or {}
    e.n = n
    e.ts = math.max(ns.Now(), (e.ts or 0) + 1)
    e.zone = Zone()
    e.class = class or e.class
    e.by = ns.MyRosterName()
    if n == 0 and (e.text or "") == "" then mine[full] = nil else mine[full] = e end

    local shared = P.Shared()
    if shared then
        local s = shared[full] or { votes = {} }
        s.votes = s.votes or {}
        if class then s.class = class end
        local v = { n = n, ts = e.ts }
        s.votes[VoterID()] = v
        shared[full] = s
        ns.Send("U", Serialize(full, s.class, VoterID(), v), "GUILD")
    end
    ns.Print(n > 0 and format("%s noté %d/10 (note anonyme, seule la moyenne est visible par la guilde).", ns.ShortName(full), n)
        or format("Ta note pour %s est retirée.", ns.ShortName(full)))
    ns.RefreshUI()
end

-- Commentaire écrit : privé, jamais envoyé
function P.SetComment(full, text, class)
    if not full or P.IsGuildMate(full) then return end
    text = ns.Clean(text or "", 160)
    local mine = P.Mine()
    local e = mine[full] or {}
    e.text = text
    e.class = class or e.class
    if (e.n or 0) <= 0 and text == "" then mine[full] = nil else mine[full] = e end
    ns.RefreshUI()
end

function P.Receive(payload)
    local f = ns.Split(payload, "^")
    if f[1] ~= "2" or #f < 6 or f[2] == "" or not f[4]:find("^%x+$") or #f[4] > 16 then return false end
    local n, ts = tonumber(f[5]), tonumber(f[6]) or 0
    if not n or n < 0 or n > 10 or f[4] == VoterID() then return false end
    if ts < ns.Now() - P.MAX_AGE then return false end -- trop ancienne
    local shared = P.Shared()
    if not shared or P.IsGuildMate(f[2]) then return false end
    local s = shared[f[2]] or { votes = {} }
    s.votes = s.votes or {}
    local old = s.votes[f[4]]
    if old and (old.ts or 0) >= ts then return false end
    if f[3] ~= "" then s.class = f[3] end
    s.votes[f[4]] = { n = n, ts = ts, rx = ns.Now() }
    shared[f[2]] = s
    return true
end

function P.SendAll(target, since)
    for name, s in pairs(P.Shared() or {}) do
        for id, v in pairs(s.votes or {}) do
            if (v.rx or v.ts or 0) > since then ns.Send("U", Serialize(name, s.class, id, v), "WHISPER", target, true) end
        end
    end
end

-- Liste pour l'onglet : joueurs notés par la guilde et/ou commentés par moi
function P.List()
    local out, seen = {}, {}
    local function add(name)
        if seen[name] then return end
        seen[name] = true
        local avg, count, mine, me = P.Score(name)
        if count > 0 or (me and (me.text or "") ~= "") then
            local s = (P.Shared() or {})[name]
            out[#out + 1] = { name = name, class = (me and me.class) or (s and s.class), avg = avg, count = count,
                mine = mine, text = me and me.text or "", zone = me and me.zone, ts = me and me.ts }
        end
    end
    for name in pairs(P.Shared() or {}) do add(name) end
    for name in pairs(P.Mine()) do add(name) end
    return out
end

---------------------------------------------------------------------------
-- Commentaire privé : fenêtre native de saisie
---------------------------------------------------------------------------
if StaticPopupDialogs then
    StaticPopupDialogs["CINISSYNC_PUG_COMMENT"] = {
        text = "Commentaire privé sur %s\n|cff999999(reste sur ton compte, jamais envoyé)|r",
        button1 = SAVE or "Enregistrer",
        button2 = CANCEL or "Annuler",
        hasEditBox = true,
        maxLetters = 160,
        editBoxWidth = 320,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        OnShow = function(self, data)
            local eb = self.editBox or (self.GetEditBox and self:GetEditBox())
            local me = data and P.Mine()[data.full]
            if eb then eb:SetText(me and me.text or ""); eb:SetFocus() end
        end,
        OnAccept = function(self, data)
            local eb = self.editBox or (self.GetEditBox and self:GetEditBox())
            if eb and data then P.SetComment(data.full, eb:GetText(), data.class) end
        end,
        EditBoxOnEnterPressed = function(self, data)
            local parent = self:GetParent()
            if data then P.SetComment(data.full, self:GetText(), data.class) end
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    }
end

function P.EditComment(full, class)
    if StaticPopup_Show then StaticPopup_Show("CINISSYNC_PUG_COMMENT", ns.ShortName(full), nil, { full = full, class = class }) end
end

---------------------------------------------------------------------------
-- Menu clic droit natif : « CinisSync » > ma note 1 à 10, commentaire privé
---------------------------------------------------------------------------
local NOTE_LABELS = { [1] = "à éviter", [3] = "mauvaise expérience", [5] = "correct", [7] = "bonne expérience", [10] = "excellent" }

function P.FillRatingMenu(root, full, class)
    local avg, count, mine = P.Score(full)
    root:CreateTitle("Guilde : " .. P.ScoreText(avg, count))
    root:CreateTitle("Ma note (anonyme) :")
    for i = 10, 1, -1 do
        local text = NOTE_LABELS[i] and format("%d - %s", i, NOTE_LABELS[i]) or tostring(i)
        root:CreateRadio(text, function() return mine == i end, function() P.Vote(full, i, class) end)
    end
    if mine then root:CreateButton("Retirer ma note", function() P.Vote(full, 0, class) end) end
    root:CreateDivider()
    root:CreateButton("Commentaire privé...", function() P.EditComment(full, class) end)
end

-- Le joueur visé par un menu du jeu (clic droit sur un portrait ou un nom) : nom complet et
-- classe, ou nil si ce n'est pas un joueur PU notable (PNJ, familier, membre de la guilde...)
local function ResolveContext(ctx)
    if type(ctx) ~= "table" then return nil end
    local full, class, guid
    local unit = ctx.unit and not ns.IsSecret(ctx.unit) and ctx.unit or nil
    if unit then
        -- une unité qui n'est pas un joueur (PNJ, familier...) ne se note jamais
        local ok, isPlayer = pcall(UnitIsPlayer, unit)
        if not ok or not isPlayer or ns.IsSecret(isPlayer) then return nil end
        full, class, guid = P.FromUnit(unit)
        if not full then return nil end
    else
        full = P.FullName(ctx.name, ctx.server)
    end
    if not guid and ctx.playerLocation and ctx.playerLocation.GetGUID then
        local ok, g = pcall(ctx.playerLocation.GetGUID, ctx.playerLocation)
        if ok and not ns.IsSecret(g) then guid = g end
    end
    if not guid and ctx.guid and not ns.IsSecret(ctx.guid) then guid = ctx.guid end
    if guid and not tostring(guid):find("^Player%-") then return nil end -- PNJ, familier, objet...
    if not full or P.IsGuildMate(full, guid, unit) then return nil end
    return full, class
end

-- Le joueur est-il dans mon groupe (moi compris) ?
local function InMyGroup(unit, full)
    if not (IsInGroup and IsInGroup()) then return false end
    local function yes(f, ...)
        if not f then return false end
        local ok, v = pcall(f, ...)
        return ok and not ns.IsSecret(v) and v and true or false
    end
    if unit and yes(UnitIsUnit, unit, "player") then return true end
    local probe = unit or ns.ShortName(full)
    return yes(UnitInParty, probe) or yes(UnitInRaid, probe)
end

-- Ce que le bouton CinisSync propose pour ce joueur : full, class, peut être noté (PU),
-- rôle réglable (membre de mon groupe, si les barres de vie colorées sont actives)
local function ResolveTarget(ctx)
    if type(ctx) ~= "table" then return nil end
    local unit = ctx.unit and not ns.IsSecret(ctx.unit) and ctx.unit or nil
    local roles = ns.Plates and ns.Plates.Enabled()
    local full, class = ResolveContext(ctx)
    if full then return full, class, true, roles and InMyGroup(unit, full) end
    if not roles then return nil end
    -- membre de la guilde (ou moi) : seulement le rôle, s'il est dans mon groupe
    if unit then
        local ok, isPlayer = pcall(UnitIsPlayer, unit)
        if not ok or ns.IsSecret(isPlayer) or not isPlayer then return nil end
        full, class = P.FromUnit(unit)
    else
        full = P.FullName(ctx.name, ctx.server)
    end
    if full and InMyGroup(unit, full) then return full, class, false, true end
end

local function MenuLabel(full, canRate)
    if not canRate then return "|cffff8c1aCinisSync|r : rôle" end
    local avg, count = P.Score(full)
    return avg and format("|cffff8c1aCinisSync|r %s/10 (%d)", (format("%.1f", avg):gsub("%.", ",")), count)
        or "|cffff8c1aCinisSync|r : noter"
end

---------------------------------------------------------------------------
-- Clic droit sur un portrait (cible, groupe, raid, focus...) ou un nom.
-- On ne modifie PAS le menu du jeu : sur Forever, un menu modifié par un addon est
-- « contaminé » et ses actions réservées au jeu (icône de cible...) sont bloquées.
-- À la place, un petit bouton « CinisSync » apparaît à côté du menu du jeu et ouvre
-- NOTRE menu de notation (séparé, donc sans risque).
---------------------------------------------------------------------------
local function OpenMenuFrame()
    if not (Menu and Menu.GetManager) then return nil end
    local ok, mgr = pcall(Menu.GetManager)
    if not ok or type(mgr) ~= "table" or not mgr.GetOpenMenu then return nil, false end
    local ok2, m = pcall(mgr.GetOpenMenu, mgr)
    return (ok2 and type(m) == "table") and m or nil, true
end

local companion
local function Companion()
    if companion then return companion end
    local UI = ns.UI
    local f = UI.TryTemplate("Frame", "CinisSyncPugCompanion", UIParent, "TooltipBackdropTemplate")
        or CreateFrame("Frame", "CinisSyncPugCompanion", UIParent)
    f:SetSize(176, 30)
    f:SetFrameStrata("FULLSCREEN_DIALOG")
    f:SetClampedToScreen(true)
    f:Hide()
    local function OpenOurMenu()
        local full, class, canRate, roles = f.full, f.class, f.canRate, f.roles
        if not full then return end
        f.ourMenuAt = GetTime()
        local ok, err = pcall(MenuUtil.CreateContextMenu, f, function(_, root)
            root:CreateTitle(ns.ShortName(full))
            if roles then
                ns.Plates.FillRoleMenu(root, full)
                if canRate then root:CreateDivider() end
            end
            if canRate then P.FillRatingMenu(root, full, class) end
        end)
        if not ok and canRate then
            ns.Print("Menu de notation impossible :", tostring(err))
            ns.Print("Tu peux noter avec : /cinis pu <1-10> " .. ns.ShortName(full))
        end
    end
    f.btn = UI.Button(f, "", 164, 22, OpenOurMenu)
    f.btn:SetPoint("CENTER")
    -- Le menu du jeu se ferme dès qu'on APPUIE sur le bouton : on ouvre donc le nôtre à l'appui,
    -- sans attendre le relâchement (sinon le bouton serait déjà masqué).
    f.btn:SetScript("OnMouseDown", function()
        if GetTime() - (f.ourMenuAt or 0) > 0.5 then OpenOurMenu() end
    end)
    f.btn:SetScript("OnClick", function()
        if GetTime() - (f.ourMenuAt or 0) > 0.5 then OpenOurMenu() end
    end)
    -- disparaît une fois le menu du jeu (ou le nôtre) fermé, sauf si la souris est dessus
    -- (avec la manette, le pointeur caché peut rester posé sur le bouton : on n'en tient pas compte)
    f:SetScript("OnUpdate", function(self)
        local open, canCheck = OpenMenuFrame()
        local now = GetTime()
        local hover = self:IsMouseOver() and not ns.GamePadActive()
        if not canCheck then
            if now - (self.shownAt or 0) > 10 and not hover then self:Hide() end
            return
        end
        if open or hover then
            self.closedAt = nil
            return
        end
        self.closedAt = self.closedAt or now
        if now - self.closedAt > 0.4 then self:Hide() end
    end)
    companion = f
    return f
end

function P.ShowCompanion(full, class, canRate, roles)
    if canRate == nil then canRate = true end
    local f = Companion()
    f.full, f.class, f.canRate, f.roles = full, class, canRate, roles and true or false
    f.btn:SetText(MenuLabel(full, canRate))
    f:ClearAllPoints()
    local menuFrame = OpenMenuFrame()
    if menuFrame and menuFrame.GetTop and menuFrame:GetTop() then
        f:SetPoint("TOPLEFT", menuFrame, "TOPRIGHT", 2, 0)
    else
        local x, y = GetCursorPosition()
        local s = UIParent:GetEffectiveScale()
        f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s + 150, y / s)
    end
    f.shownAt, f.closedAt, f.ourMenuAt = GetTime(), nil, nil
    f:Show()
end

function P.InstallMenus()
    -- 1) bouton compagnon : le menu du jeu reste intact
    if type(_G.UnitPopup_OpenMenu) == "function" and hooksecurefunc and MenuUtil and MenuUtil.CreateContextMenu then
        hooksecurefunc("UnitPopup_OpenMenu", function(which, ctx)
            local ok, full, class, canRate, roles = pcall(ResolveTarget, ctx)
            if ok and full then pcall(P.ShowCompanion, full, class, canRate, roles) end
        end)
        return "companion"
    end
    -- 2) repli : entrée dans le menu d'un nom du chat seulement (jamais les portraits)
    if not (Menu and Menu.ModifyMenu) then return false end
    pcall(Menu.ModifyMenu, "MENU_UNIT_FRIEND", function(owner, root, ctx)
        local full, class = ResolveContext(ctx)
        if not full then return end
        root:CreateDivider()
        P.FillRatingMenu(root:CreateButton(MenuLabel(full, true)), full, class)
    end)
    return "menu"
end

-- Joueurs PU de mon groupe : { {full, class, guid} }
function P.GroupPugs()
    local units, out = {}, {}
    if IsInRaid and IsInRaid() then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do units[#units + 1] = "raid" .. i end
    elseif IsInGroup and IsInGroup() then
        for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    for _, unit in ipairs(units) do
        local full, class, guid = P.FromUnit(unit)
        if full and not P.IsGuildMate(full, guid, unit) then
            out[#out + 1] = { full = full, class = class, guid = guid }
        end
    end
    table.sort(out, function(a, b) return a.full < b.full end)
    return out
end

-- Notre propre menu (pas celui du jeu) : chaque PU du groupe > note 1 à 10, commentaire
function P.ShowGroupMenu(owner)
    local list = P.GroupPugs()
    if not (MenuUtil and MenuUtil.CreateContextMenu) then
        ns.Print(#list == 0 and "Aucun joueur PU dans ton groupe." or "Cible le joueur puis : /cinis pu <1-10>")
        return
    end
    MenuUtil.CreateContextMenu(owner, function(_, root)
        root:CreateTitle("Mon groupe")
        if #list == 0 then root:CreateTitle("|cff999999Aucun joueur PU|r") end
        for _, p in ipairs(list) do
            local avg = P.Score(p.full)
            local label = ns.ShortName(p.full) .. (avg and format("  |cff999999(%s/10)|r", (format("%.1f", avg):gsub("%.", ","))) or "")
            P.FillRatingMenu(root:CreateButton(label), p.full, p.class)
        end
    end)
end

---------------------------------------------------------------------------
-- Infobulle : moyenne de la guilde + mon commentaire
---------------------------------------------------------------------------
local function OnUnitTooltip(tt)
    if tt ~= GameTooltip or not tt.GetUnit then return end
    local _, unit = tt:GetUnit()
    if not unit or ns.IsSecret(unit) then return end
    local full, _, guid = P.FromUnit(unit)
    if not full or P.IsGuildMate(full, guid, unit) then return end
    local avg, count, _, me = P.Score(full)
    local shown = false
    if count > 0 then tt:AddLine("|cffff8c1aCinisSync|r : " .. P.ScoreText(avg, count)); shown = true end
    if me and (me.text or "") ~= "" then tt:AddLine("Mon commentaire : " .. me.text, .95, .95, .6, true); shown = true end
    if shown then tt:Show() end
end

function P.InstallTooltip()
    if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
        TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tt) pcall(OnUnitTooltip, tt) end)
    elseif GameTooltip and GameTooltip.HookScript then
        pcall(GameTooltip.HookScript, GameTooltip, "OnTooltipSetUnit", function(tt) pcall(OnUnitTooltip, tt) end)
    end
end

---------------------------------------------------------------------------
-- Groupe : une ligne dans le chat quand un joueur noté est avec moi
---------------------------------------------------------------------------
function P.CheckGroup()
    local units = {}
    if IsInRaid and IsInRaid() then
        for i = 1, (GetNumGroupMembers and GetNumGroupMembers() or 0) do units[#units + 1] = "raid" .. i end
    elseif IsInGroup and IsInGroup() then
        for i = 1, 4 do units[#units + 1] = "party" .. i end
    end
    for _, unit in ipairs(units) do
        local full, _, guid = P.FromUnit(unit)
        if full and not warned[full] and not P.IsGuildMate(full, guid, unit) then
            local avg, count, _, me = P.Score(full)
            local comment = me and (me.text or "") ~= "" and (' - "' .. me.text .. '"') or ""
            if count > 0 or comment ~= "" then
                warned[full] = true
                local prefix = (avg and avg <= 4) and "|cffff4040Attention|r" or "Dans ton groupe"
                ns.Print(format("%s : %s - %s%s", prefix, ns.ShortName(full), P.ScoreText(avg, count), comment))
            end
        end
    end
end
