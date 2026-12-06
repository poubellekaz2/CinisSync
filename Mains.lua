-- CinisSync - Personnage principal décidé par le maître de guilde
-- Le joueur choisit son personnage principal dans l'onglet Vous ; le maître de guilde peut
-- corriger ce choix (ou rattacher un personnage sans CinisSync) d'un clic droit dans le Roster.
-- Sa décision est partagée avec toute la guilde et l'emporte sur celle du joueur.
local ADDON, ns = ...

local M = {}
ns.Mains = M

local EMPTY = {}

-- [guid] = { main = guid du principal / "" (il est son propre principal) / "-" (choix du joueur), ts, by, rx }
local function Data()
    local g = ns.GuildData and ns.GuildData()
    if not g then return nil end
    g.mains = g.mains or {}
    return g.mains
end

function M.All()
    return Data() or EMPTY
end

-- Décision du maître de guilde en vigueur pour ce personnage, ou nil
function M.Override(guid)
    local o = M.All()[guid]
    if o and o.main ~= "-" then return o end
end

-- Personnage principal effectif (nil = il est son propre principal) ; 2e valeur : décidé par le GM
function M.MainOf(guid, rec)
    local o = M.Override(guid)
    if o then return (o.main ~= "" and o.main ~= guid) and o.main or nil, true end
    local main = rec and rec.mainGUID
    if main and main ~= "" and main ~= guid then return main, false end
    return nil, false
end

local function Serialize(guid, o)
    return table.concat({ "1", guid, o.main or "-", o.ts or 0, o.by or "" }, "^")
end

local function IsGMGUID(guid)
    local m = ns.rosterByGUID and ns.rosterByGUID[guid]
    return m ~= nil and m.rankIndex == 0
end

-- main : guid du principal, "" (son propre principal) ou "-" (rendre la main au joueur)
function M.Set(guid, main)
    if not (ns.IsGM and ns.IsGM()) then return false end
    local d = Data()
    if not d or not guid then return false end
    if main and main ~= "" and main ~= "-" then
        -- jamais de chaîne d'alts : on remonte au principal de la cible
        local top = M.MainOf(main, d and ns.GuildData().members[main])
        if top and top ~= guid then main = top end
        if main == guid then main = "" end
    end
    local old = d[guid]
    local o = { main = main or "-", ts = math.max(ns.Now(), ((old and old.ts) or 0) + 1), by = ns.MyGUID(), rx = ns.Now() }
    d[guid] = o
    ns.Send("M", Serialize(guid, o), "GUILD")
    ns.RefreshUI(true)
    return true
end

function M.Receive(payload)
    local f = ns.Split(payload, "^")
    if f[1] ~= "1" or #f < 5 or not f[2]:find("^Player%-") then return false end
    local main = f[3]
    if main ~= "" and main ~= "-" and not main:find("^Player%-") then return false end
    -- seul le maître de guilde décide (vérifiable dès que le roster est chargé)
    if ns.roster and #ns.roster > 0 and not IsGMGUID(f[5]) then return false end
    local d = Data()
    if not d then return false end
    local ts = tonumber(f[4]) or 0
    local old = d[f[2]]
    if old and (old.ts or 0) >= ts then return false end
    d[f[2]] = { main = main, ts = ts, by = f[5], rx = ns.Now() }
    return true
end

function M.SendAll(target, since)
    for guid, o in pairs(M.All()) do
        if (o.rx or o.ts or 0) > (since or 0) then ns.Send("M", Serialize(guid, o), "WHISPER", target, true) end
    end
end

function M.AddFingerprint(add)
    for _, o in pairs(M.All()) do add(o.ts, 17) end
end

---------------------------------------------------------------------------
-- Saisie du nom du personnage principal (maître de guilde)
---------------------------------------------------------------------------
-- Cherche un membre du roster par son nom (sans tenir compte des majuscules ni du royaume)
function M.FindMember(text)
    text = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if text == "" then return nil end
    local key = ns.NameKey(text)
    local found
    for _, m in ipairs(ns.roster or {}) do
        local k = ns.NameKey(m.name)
        if k == key then return m end
        if not found and k:sub(1, #key) == key then found = m end
    end
    return found
end

if StaticPopupDialogs then
    StaticPopupDialogs["CINISSYNC_SET_MAIN"] = {
        text = "Personnage principal de %s\n|cff999999Nom d'un membre de la guilde|r",
        button1 = ACCEPT or "Valider",
        button2 = CANCEL or "Annuler",
        hasEditBox = true,
        maxLetters = 60,
        timeout = 0, whileDead = true, hideOnEscape = true, preferredIndex = 3,
        OnShow = function(self)
            local eb = self.editBox or (self.GetEditBox and self:GetEditBox())
            if eb then eb:SetText(""); eb:SetFocus() end
        end,
        OnAccept = function(self, data)
            local eb = self.editBox or (self.GetEditBox and self:GetEditBox())
            if not (eb and data) then return end
            local m = M.FindMember(eb:GetText())
            if not m then
                ns.Print("Aucun membre de la guilde ne porte ce nom.")
            elseif m.guid == data.guid then
                M.Set(data.guid, "")
            else
                M.Set(data.guid, m.guid)
                ns.Print(format("%s est maintenant un alt de %s.", ns.ShortName(data.name), ns.ShortName(m.name)))
            end
        end,
        EditBoxOnEnterPressed = function(self, data)
            local parent = self:GetParent()
            local accept = StaticPopupDialogs["CINISSYNC_SET_MAIN"].OnAccept
            accept(parent, data)
            parent:Hide()
        end,
        EditBoxOnEscapePressed = function(self) self:GetParent():Hide() end,
    }
end

function M.AskMain(guid, name)
    if StaticPopup_Show then
        StaticPopup_Show("CINISSYNC_SET_MAIN", ns.ShortName(name), nil, { guid = guid, name = name })
    end
end
