-- CinisSync - Barres de vie des ennemis : couleur selon qui a l'aggro (tank / soigneur)
-- Complète les plaques du jeu telles qu'elles sont : aucune option (CVar) du joueur n'est modifiée.
-- Seule la couleur de la barre de vie change ; dès que le mob n'est plus sur un tank ou un soigneur,
-- la couleur d'origine du jeu revient.
local ADDON, ns = ...

local Plates = {}
ns.Plates = Plates

Plates.DEFAULT_TANK = { 0.53, 0.53, 0.93 } -- violet démoniste
Plates.DEFAULT_HEALER = { 1, 1, 1 }        -- blanc prêtre
Plates.DEFAULT_DISSIDENT = { 0, 0.44, 0.87 } -- bleu chaman : DPS désigné à la main (jamais automatique)

-- rôle -> { réglage de couleur, couleur par défaut }
local COLOR_KEYS = {
    TANK = { "plateTankColor", Plates.DEFAULT_TANK },
    HEALER = { "plateHealerColor", Plates.DEFAULT_HEALER },
    DISSIDENT = { "plateDissidentColor", Plates.DEFAULT_DISSIDENT },
}

local IsSecret = function(v) return ns.IsSecret(v) end
local GetNamePlates = C_NamePlate and C_NamePlate.GetNamePlates
local GetNamePlateForUnit = C_NamePlate and C_NamePlate.GetNamePlateForUnit

local hooked = {}   -- [barre] = true : SetStatusBarColor surveillé
local painted = {}  -- [barre] = rôle appliqué ("TANK" / "HEALER")
local gameColor = {} -- [barre] = { r, g, b } : dernière couleur posée par le jeu
local painting = false

local function Settings() return ns.db and ns.db.settings end

function Plates.Enabled()
    local s = Settings()
    return s ~= nil and s.plateColors ~= false -- activé tant que le joueur ne l'a pas décoché
end

function Plates.Color(role)
    local s = Settings()
    local def = COLOR_KEYS[role] or COLOR_KEYS.HEALER
    local c = s and s[def[1]]
    if type(c) == "table" and c[1] then return c end
    return def[2]
end

---------------------------------------------------------------------------
-- Qui a l'aggro ?
---------------------------------------------------------------------------
local units = {}
local function GroupUnits()
    wipe(units)
    if IsInRaid() then
        for i = 1, GetNumGroupMembers() do units[#units + 1] = "raid" .. i end
    else
        units[1] = "player"
        for i = 1, GetNumSubgroupMembers() do units[#units + 1] = "party" .. i end
    end
    return units
end

-- Rôle choisi à la main (clic droit > bouton CinisSync) pour le groupe en cours :
-- [clé du nom] = "TANK" / "HEALER" / "DISSIDENT" / "NONE". Oublié en quittant le groupe.
local NONE_SET = {}
local function Overrides(create)
    local s = Settings()
    if not s then return NONE_SET end
    if create and not s.plateRoles then s.plateRoles = {} end
    return s.plateRoles or NONE_SET
end

local function UnitKey(unit)
    local ok, name = pcall(UnitName, unit)
    if not ok or IsSecret(name) or type(name) ~= "string" or name == "" then return nil end
    return ns.NameKey(name)
end

-- Rôle donné par le jeu : celui choisi dans le groupe (recherche de groupe, vérification des rôles,
-- ou attribué par le chef), sinon « tank principal » en raid
local function AutoRole(unit)
    local role = UnitGroupRolesAssigned and UnitGroupRolesAssigned(unit)
    if not IsSecret(role) and (role == "TANK" or role == "HEALER") then return role end
    if GetPartyAssignment then
        local ok, mt = pcall(GetPartyAssignment, "MAINTANK", unit)
        if ok and not IsSecret(mt) and mt then return "TANK" end
    end
end

local function RoleOf(unit)
    local ov = Overrides()
    if next(ov) then
        local key = UnitKey(unit)
        local o = key and ov[key]
        if o then return o ~= "NONE" and o or nil end
    end
    return AutoRole(unit)
end

-- Rôle (TANK / HEALER / DISSIDENT) de celui qui tient le mob, ou nil
local function HolderRole(mob)
    if not IsInGroup() then return nil end
    local list = GroupUnits()
    for _, u in ipairs(list) do
        if UnitExists(u) then
            local s = UnitThreatSituation(u, mob)
            if not IsSecret(s) and s and s >= 2 then return RoleOf(u) end
        end
    end
    -- repli : le mob en combat cible un membre du groupe
    local inCombat = UnitAffectingCombat(mob)
    if IsSecret(inCombat) or not inCombat then return nil end
    local t = mob .. "target"
    if not UnitExists(t) then return nil end
    for _, u in ipairs(list) do
        local same = UnitIsUnit(t, u)
        if not IsSecret(same) and same then return RoleOf(u) end
    end
end

---------------------------------------------------------------------------
-- Peinture des barres
---------------------------------------------------------------------------
local function HealthBar(plate)
    local uf = plate and plate.UnitFrame
    if not uf then return nil end
    return uf.healthBar or (uf.HealthBarsContainer and uf.HealthBarsContainer.healthBar)
end

local function Paint(bar, c)
    painting = true
    pcall(bar.SetStatusBarColor, bar, c[1], c[2], c[3])
    painting = false
end

local function Restore(bar)
    if not painted[bar] then return end
    painted[bar] = nil
    local g = gameColor[bar]
    if g then
        painting = true
        pcall(bar.SetStatusBarColor, bar, g[1], g[2], g[3])
        painting = false
    end
end

local function Hook(bar)
    if hooked[bar] then return end
    hooked[bar] = true
    -- retient la couleur que le jeu pose et remet la nôtre par-dessus si besoin
    pcall(hooksecurefunc, bar, "SetStatusBarColor", function(self, r, g, b)
        if painting then return end
        gameColor[self] = { r, g, b }
        local role = painted[self]
        if role and Plates.Enabled() then Paint(self, Plates.Color(role)) end
    end)
    if not gameColor[bar] then
        local ok, r, g, b = pcall(bar.GetStatusBarColor, bar)
        if ok then gameColor[bar] = { r, g, b } end
    end
end

local function UpdateUnit(unit, plate)
    local bar = HealthBar(plate)
    if not bar then return end
    if not Plates.Enabled() then Restore(bar); return end
    local enemy = UnitCanAttack("player", unit)
    local role = (not IsSecret(enemy) and enemy) and HolderRole(unit) or nil
    if role then
        Hook(bar)
        painted[bar] = role
        Paint(bar, Plates.Color(role))
    else
        Restore(bar)
    end
end

local function PlateUnit(plate)
    local uf = plate and plate.UnitFrame
    local unit = (uf and uf.unit) or (plate and plate.namePlateUnitToken)
    if type(unit) == "string" and not IsSecret(unit) then return unit end
end

function Plates.UpdateAll()
    if not GetNamePlates then return end
    local ok, plates = pcall(GetNamePlates)
    if not ok or not plates then return end
    for _, plate in ipairs(plates) do
        local unit = PlateUnit(plate)
        if unit then UpdateUnit(unit, plate)
        else
            local bar = HealthBar(plate)
            if bar then Restore(bar) end
        end
    end
end

local function UpdateToken(unit)
    if not GetNamePlateForUnit or type(unit) ~= "string" or not unit:find("^nameplate") then return end
    local ok, plate = pcall(GetNamePlateForUnit, unit)
    if ok and plate then UpdateUnit(unit, plate) end
end

---------------------------------------------------------------------------
-- Événements
---------------------------------------------------------------------------
-- en raid, ces événements arrivent par dizaines d'un coup : une seule mise à jour à l'image suivante
local dirty = false

local ev = CreateFrame("Frame")
for _, e in ipairs({ "NAME_PLATE_UNIT_ADDED", "NAME_PLATE_UNIT_REMOVED", "UNIT_THREAT_LIST_UPDATE",
    "UNIT_THREAT_SITUATION_UPDATE", "UNIT_TARGET", "GROUP_ROSTER_UPDATE", "PLAYER_ROLES_ASSIGNED",
    "PLAYER_REGEN_ENABLED", "PLAYER_REGEN_DISABLED", "PLAYER_ENTERING_WORLD" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, unit)
    if not ns.db then return end
    if (event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD") and not IsInGroup() then
        local s = Settings()
        if s then s.plateRoles = nil end -- groupe terminé : les rôles choisis à la main sont oubliés
    end
    if event == "NAME_PLATE_UNIT_REMOVED" then
        if GetNamePlateForUnit then
            local ok, plate = pcall(GetNamePlateForUnit, unit)
            local bar = ok and HealthBar(plate)
            if bar then Restore(bar) end
        end
    elseif not Plates.Enabled() then
        return
    elseif event == "NAME_PLATE_UNIT_ADDED" then
        UpdateToken(unit)
        C_Timer.After(0, function() UpdateToken(unit) end) -- le jeu finit de remplir la plaque
    elseif event == "UNIT_THREAT_LIST_UPDATE" or event == "UNIT_TARGET" then
        -- seule la cible d'un mob compte, pas celle des membres du groupe
        if type(unit) == "string" and unit:find("^nameplate") then UpdateToken(unit) end
    else
        dirty = true
    end
end)

-- mises à jour groupées, et filet de sécurité : l'aggro change parfois sans événement
local acc = 0
ev:SetScript("OnUpdate", function(_, el)
    acc = acc + el
    if not dirty and acc < 0.5 then return end
    acc, dirty = 0, false
    if ns.db and Plates.Enabled() then Plates.UpdateAll() end
end)

---------------------------------------------------------------------------
-- Choix du rôle à la main (menu du bouton CinisSync, clic droit sur un membre du groupe)
---------------------------------------------------------------------------
local ROLE_TEXT = { TANK = "tank", HEALER = "soigneur" }

-- Rôle que le jeu donne à ce joueur (nil si ni tank ni soigneur, ou s'il n'est pas dans le groupe)
local function AutoRoleOfKey(key)
    if not IsInGroup() then return nil end
    for _, u in ipairs(GroupUnits()) do
        if UnitExists(u) and UnitKey(u) == key then return AutoRole(u) end
    end
end

function Plates.FillRoleMenu(root, full)
    local key = ns.NameKey(full)
    if key == "" then return end
    local auto = AutoRoleOfKey(key)
    root:CreateTitle("Barres de vie : ce joueur est")
    local function radio(text, value)
        root:CreateRadio(text, function() return Overrides()[key] == value end, function()
            Overrides(true)[key] = value
            Plates.Refresh()
        end)
    end
    radio("Auto (groupe : " .. (ROLE_TEXT[auto] or "aucun rôle") .. ")", nil)
    radio("Tank", "TANK")
    radio("Soigneur", "HEALER")
    radio("DPS dissident", "DISSIDENT")
    radio("Aucun de ces rôles", "NONE")
end

-- appelé par l'onglet Combat quand on coche / décoche ou change une couleur
function Plates.Refresh()
    if Plates.Enabled() then
        Plates.UpdateAll()
    else
        for bar in pairs(painted) do Restore(bar) end
    end
end
