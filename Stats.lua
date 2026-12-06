-- CinisSync - Statistiques du personnage : Hall of Fame et accès Onyxia
-- Ce qui vient du jeu (onglet Statistiques, quêtes, réputations, objets) compte depuis toujours ;
-- sauts, distance et boss tués sont comptés par l'addon, depuis son installation.
local ADDON, ns = ...

local S = {}
ns.Stats = S

local format, floor = string.format, math.floor

-- Quêtes qui ouvrent Onyxia (Alliance, Horde) : vérifiées en jeu sur Forever
S.ONYXIA_QUESTS = { 6502, 6602 }

-- Statistiques du jeu, avec un garde-fou : leur nom doit correspondre, sinon le numéro
-- n'est pas le bon sur ce client et on passe par le calcul de l'addon
local STATS = {
    deaths = { id = 60, words = { "mort", "death", "tod", "muert", "смерт" } },
    quests = { id = 98, words = { "quest", "qu[\128-\255]+t", "misi", "задан" } }, -- « quêtes » sans dépendre des accents
    exalted = { id = 377, words = { "exalt", "превозн" } },
}

local function C()
    local c = ns.MyChar()
    c.hof = c.hof or { jumps = 0, yards = 0, deaths = 0, bosses = {} }
    c.hof.bosses = c.hof.bosses or {}
    return c.hof
end

local function Num(s)
    if s == nil or ns.IsSecret(s) then return nil end
    if type(s) == "number" then return s end
    local digits = tostring(s):gsub("|T.-|t", ""):gsub("[^%d]", "")
    return tonumber(digits)
end

local function GameStat(key)
    local def = STATS[key]
    if not (def and GetStatistic) then return nil end
    local ok, v = pcall(GetStatistic, def.id)
    if not ok then return nil end
    if GetAchievementInfo then
        local okN, _, name = pcall(GetAchievementInfo, def.id)
        if okN and type(name) == "string" and not ns.IsSecret(name) then
            local low, match = name:lower(), false
            for _, w in ipairs(def.words) do
                if low:find(w) then match = true break end
            end
            if not match then return nil end
        end
    end
    return Num(v) or (v == "--" and 0) or nil
end

local function QuestDone(id)
    local f = (C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted) or _G.IsQuestFlaggedCompleted
    if not f then return false end
    local ok, done = pcall(f, id)
    return ok and not ns.IsSecret(done) and done and true or false
end

function S.OnyxiaAccess()
    for _, id in ipairs(S.ONYXIA_QUESTS) do
        if QuestDone(id) then return true end
    end
    return false
end

local function CountQuests()
    local n = GameStat("quests")
    if n then return n end
    local list
    if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
        local ok, l = pcall(C_QuestLog.GetAllCompletedQuestIDs)
        list = ok and l
    elseif GetQuestsCompleted then
        local ok, l = pcall(GetQuestsCompleted)
        list = ok and l
    end
    if type(list) ~= "table" then return 0 end
    n = 0
    for _ in pairs(list) do n = n + 1 end
    return n
end

local function CountExalted()
    local n = GameStat("exalted")
    if n then return n end
    n = 0
    local byID = (C_Reputation and C_Reputation.GetFactionDataByID)
    for id = 1, 2700 do
        if byID then
            local ok, d = pcall(byID, id)
            if ok and type(d) == "table" and d.reaction == 8 and not d.isHeader then n = n + 1 end
        elseif GetFactionInfoByID then
            local ok, name, _, standing, _, _, _, _, _, isHeader, _, hasRep = pcall(GetFactionInfoByID, id)
            if ok and name and standing == 8 and (not isHeader or hasRep) then n = n + 1 end
        else
            break
        end
    end
    return n
end

-- Objets épiques (et légendaires) : équipés, dans les sacs, et en banque (vue à la dernière visite)
local function IsEpic(q) return q == 4 or q == 5 end

local function CountBags(bags)
    local CC = C_Container
    local n = 0
    for _, bag in ipairs(bags) do
        local slots = CC and CC.GetContainerNumSlots and select(2, pcall(CC.GetContainerNumSlots, bag)) or 0
        for slot = 1, tonumber(slots) or 0 do
            local ok, info = pcall(CC.GetContainerItemInfo, bag, slot)
            if ok and type(info) == "table" and IsEpic(info.quality) then n = n + (info.stackCount or 1) end
        end
    end
    return n
end

local function BankBags()
    local list = { -1 }
    local B = Enum and Enum.BagIndex
    if B then
        for k, v in pairs(B) do
            if type(v) == "number" and v ~= -1 and tostring(k):find("Bank")
                and not tostring(k):find("Account") and not tostring(k):find("Warband") then
                list[#list + 1] = v
            end
        end
    end
    return list
end

local function CountEpics()
    local n = 0
    for slot = 1, 19 do
        local ok, q = pcall(GetInventoryItemQuality, "player", slot)
        if ok and not ns.IsSecret(q) and IsEpic(q) then n = n + 1 end
    end
    n = n + CountBags({ 0, 1, 2, 3, 4, 5 })
    return n + (C().bankEpics or 0)
end

function S.ScanBank()
    C().bankEpics = CountBags(BankBags())
end

---------------------------------------------------------------------------
-- Compteurs de l'addon : sauts, distance, boss, morts (si le jeu n'a pas la statistique)
---------------------------------------------------------------------------
local lastJump = 0
local function OnJump()
    if not ns.db or not ns.MyGUID() then return end
    local now = GetTime()
    if now - lastJump < 0.55 then return end -- appui répété en plein saut
    if (IsSwimming and IsSwimming()) or (IsFlying and IsFlying()) then return end
    lastJump = now
    local h = C()
    h.jumps = (h.jumps or 0) + 1
end
if hooksecurefunc and type(_G.JumpOrAscendStart) == "function" then
    pcall(hooksecurefunc, "JumpOrAscendStart", OnJump)
end

local lastX, lastY, lastInst
local function SamplePosition()
    local ok, y, x, _, inst = pcall(UnitPosition, "player")
    if not ok or ns.IsSecret(x) or ns.IsSecret(y) or type(x) ~= "number" or type(y) ~= "number" then
        lastX = nil
        return
    end
    if lastX and inst == lastInst then
        local d = math.sqrt((x - lastX) ^ 2 + (y - lastY) ^ 2)
        if d > 0.05 and d < 100 then -- au-delà : téléportation, pas un trajet
            local h = C()
            h.yards = (h.yards or 0) + d
        end
    end
    lastX, lastY, lastInst = x, y, inst
end

local ev = CreateFrame("Frame")
for _, e in ipairs({ "ENCOUNTER_END", "PLAYER_DEAD", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_LOGIN" }) do
    pcall(ev.RegisterEvent, ev, e)
end
ev:SetScript("OnEvent", function(_, event, ...)
    if not ns.db or not ns.MyGUID() then return end
    if event == "ENCOUNTER_END" then
        local id, name, _, _, success = ...
        id, name, success = ns.Safe(id), ns.Safe(name), ns.Safe(success)
        if success ~= 1 or not tonumber(id) then return end
        local b = C().bosses
        local e = b[id] or { n = 0 }
        e.n = e.n + 1
        if type(name) == "string" and name ~= "" then e.name = name end
        b[id] = e
    elseif event == "PLAYER_LOGIN" then
        -- les statistiques du jeu ne sont pas toujours prêtes à la connexion : nouvel instantané 1 min après
        C_Timer.After(60, function()
            S.Encoded(true)
            if ns.GuildData and ns.GuildData() then ns.BroadcastMe(false) end
        end)
    elseif event == "PLAYER_DEAD" then
        local h = C()
        h.deaths = (h.deaths or 0) + 1
    else
        S.ScanBank()
    end
end)

local acc = 0
ev:SetScript("OnUpdate", function(_, el)
    acc = acc + el
    if acc < 1 then return end
    acc = 0
    if ns.db and ns.MyGUID() then SamplePosition() end
end)

---------------------------------------------------------------------------
-- Partage : un champ du profil, refait au plus toutes les 30 minutes
-- "d12,q340,e7,y123456,j8901,x5,o1,k15;1084:12:Onyxia/663:3:Lucifron"
---------------------------------------------------------------------------
local SNAPSHOT_EVERY = 1800
local MAX_BOSSES = 15 -- détail des boss les plus tués (le total, lui, compte tout)
local snapshot, snapshotAt, gearSnap

local function CleanName(s) return (tostring(s or ""):gsub("[%^~|:/;,=]", "")) end

function S.Build()
    local h = C()
    local deaths = GameStat("deaths") or h.deaths or 0
    local parts = {
        "d" .. floor(deaths), "q" .. floor(CountQuests()), "e" .. floor(CountEpics()),
        "y" .. floor((h.yards or 0) / 10) * 10, "j" .. floor(h.jumps or 0), "x" .. floor(CountExalted()),
        "o" .. (S.OnyxiaAccess() and 1 or 0),
    }
    local list, total = {}, 0
    for id, b in pairs(h.bosses) do
        list[#list + 1] = { id = id, n = b.n or 0, name = b.name }
        total = total + (b.n or 0)
    end
    parts[#parts + 1] = "k" .. total
    table.sort(list, function(a, b) return a.n > b.n end)
    local bosses = {}
    for i = 1, math.min(MAX_BOSSES, #list) do
        local b = list[i]
        bosses[i] = format("%d:%d:%s", b.id, b.n, ns.Utf8Truncate(CleanName(b.name), 30))
    end
    return table.concat(parts, ",") .. ";" .. table.concat(bosses, "/")
end

-- Pour le profil : instantané réutilisé, pour ne pas renvoyer le profil à chaque pas
function S.Encoded(force)
    local now = GetTime()
    if force or not snapshot or now - (snapshotAt or 0) >= SNAPSHOT_EVERY then
        local ok, s = pcall(S.Build)
        if ok and s then snapshot = s end
        local okG, g = pcall(S.GearString)
        if okG and g then gearSnap = g end
        snapshotAt = now
    end
    return snapshot or ""
end

-- Toutes les 30 minutes : nouvel instantané, profil renvoyé s'il a changé
C_Timer.NewTicker(SNAPSHOT_EVERY + 5, function()
    if ns.db and ns.GuildData and ns.GuildData() and ns.BroadcastMe then ns.BroadcastMe(false) end
end)

---------------------------------------------------------------------------
-- Équipement : "emplacement:objet:enchantement:gemme1:gemme2:gemme3:gemme4:suffixe", séparés par des virgules
-- (zéros de fin omis). Chemise et tabard ignorés.
---------------------------------------------------------------------------
S.GEAR_SLOTS = { 1, 2, 3, 15, 5, 9, 10, 6, 7, 8, 11, 12, 13, 14, 16, 17, 18 }

function S.GearString()
    local out = {}
    for _, slot in ipairs(S.GEAR_SLOTS) do
        local ok, link = pcall(GetInventoryItemLink, "player", slot)
        if ok and type(link) == "string" and not ns.IsSecret(link) then
            local body = link:match("item:([%-%d:]+)")
            if body then
                local f = {}
                for v in (body .. ":"):gmatch("([^:]*):") do f[#f + 1] = tonumber(v) or 0 end
                local keep = { slot }
                for i = 1, 7 do keep[i + 1] = f[i] or 0 end
                while #keep > 2 and keep[#keep] == 0 do keep[#keep] = nil end
                if (keep[2] or 0) > 0 then out[#out + 1] = table.concat(keep, ":") end
            end
        end
    end
    return table.concat(out, ",")
end

-- Pour le profil : même rythme que les statistiques (connexion, puis toutes les 30 minutes)
function S.EncodedGear()
    if not gearSnap then S.Encoded() end
    return gearSnap or ""
end

function S.ValidGear(s)
    return type(s) == "string" and #s <= 900 and s:find("^[%d:,%-]*$") ~= nil
end

-- { [emplacement] = { id, ench, gems = {..}, suffix, link } }
function S.DecodeGear(s)
    local out = {}
    for part in (s or ""):gmatch("[^,]+") do
        local f = {}
        for v in part:gmatch("[^:]+") do f[#f + 1] = tonumber(v) or 0 end
        local slot, id = f[1], f[2]
        if slot and id and id > 0 then
            local g = { id = id, ench = f[3] or 0, gems = { f[4] or 0, f[5] or 0, f[6] or 0, f[7] or 0 }, suffix = f[8] or 0 }
            g.link = format("item:%d:%d:%d:%d:%d:%d:%d", id, g.ench, g.gems[1], g.gems[2], g.gems[3], g.gems[4], g.suffix)
            out[slot] = g
        end
    end
    return out
end

function S.Decode(s)
    if type(s) ~= "string" or s == "" then return nil end
    local head, tail = s:match("^([^;]*);?(.*)$")
    local out = { bosses = {} }
    for k, v in (head or ""):gmatch("(%a)(%d+)") do out[k] = tonumber(v) end
    for id, n, name in (tail or ""):gmatch("(%d+):(%d+):([^/]*)") do
        out.bosses[tonumber(id)] = { n = tonumber(n), name = name ~= "" and name or nil }
    end
    return out
end

-- Statistiques d'un profil (décodées une fois ; cache hors des données sauvegardées)
local decoded = {}
function S.Of(rec)
    if not rec or not rec.hof or rec.hof == "" then return nil end
    local d = decoded[rec.hof]
    if not d then
        d = S.Decode(rec.hof)
        decoded[rec.hof] = d
    end
    return d
end

function S.Valid(s)
    return type(s) == "string" and #s <= 1400 and not s:find("[%^~|]")
end
