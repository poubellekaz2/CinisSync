-- CinisSync - Comm : envoi/réception des messages addon (file d'attente, découpage, protocole)
--
-- Protocole (préfixe "CinisSync"), chaque message : TYPE:id:partie:total:données
--   P  profil sérialisé (GUILD pour le sien, WHISPER pour les relais)
--   Q  "qui est là ?" (GUILD)   données = guid^version^date de mon profil^date de mes recettes^empreinte
--   A  réponse à Q (WHISPER)    données = guid^nombre de profils connus^date profil^date recettes^empreinte
--      (pas de réponse si l'empreinte du demandeur est la mienne : nous avons les mêmes données)
--   G  "envoie-moi tes propres données" (WHISPER) données = guid^p|r|pr (profil, recettes)
--   S  demande de synchro complète (WHISPER) données = guid^depuis
--   R  recettes d'un membre pour un métier
--   O  commande d'artisanat
--   B  capture d'un onglet public de la banque de guilde (onglet 0 = or)
--   U  note anonyme (1 à 10) sur un joueur PU, 0 = retirée (les commentaires ne sont jamais envoyés)
--   W  message d'un membre au GM / officiers (WHISPER uniquement, jamais sur le canal de guilde)
--   V  liste des onglets publics (visibles par le rang le plus bas)
--   D  demande du schéma d'une recette (WHISPER)   E  réponse : composants de la recette
local ADDON, ns = ...

local PREFIX = ns.PREFIX
local CHUNK = 230
-- Débit volontairement bas : le serveur de discussion déconnecte un joueur qui envoie trop.
-- Au plus 3 messages d'un coup, puis 1 toutes les 2 secondes ; les gros envois de synchro
-- (« bulk ») passent après les petits messages (commandes, notes, questions).
local BURST, REGEN = 3, 2.0 -- jetons max, secondes par jeton

-- Si d'autres addons utilisent ChatThrottleLib, on respecte le débit commun
local function SharedBudgetOK()
    local ctl = _G.ChatThrottleLib
    if type(ctl) ~= "table" or type(ctl.UpdateAvail) ~= "function" then return true end
    local ok, avail = pcall(ctl.UpdateAvail, ctl)
    if not ok or type(avail) ~= "number" then return true end
    return avail > 400
end

local queue = {}
local tokens, lastRefill, pausedUntil = BURST, 0, 0
local msgId = 0
local sender = CreateFrame("Frame")
sender:Hide()

---------------------------------------------------------------------------
-- Destinataires déconnectés : un chuchotement addon vers un joueur hors ligne
-- provoque « Aucun joueur nommé 'X' ne joue actuellement. » côté expéditeur.
-- Au premier message de ce type, on vide la file vers ce joueur et on masque le message.
---------------------------------------------------------------------------
local whispered = {} -- [clé du nom] = GetTime() du dernier chuchotement addon envoyé
local lastRosterAsk = 0
local offline = {}   -- [clé du nom] = GetTime() où on l'a vu hors ligne

local function NameKey(name)
    name = tostring(name or ""):lower()
    name = name:gsub("|h.-|h%[?(.-)%]?|h", "%1"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    local base = name:match("^([^%-]+)%-")
    if not base then
        local sep = Constants and Constants.CharacterNameSeparatorConsts
            and Constants.CharacterNameSeparatorConsts.CHARACTERNAME_REALMNAME_SEPARATOR
        if sep and sep ~= "" and sep ~= "-" then
            local i = name:find(sep:lower(), 1, true)
            if i then base = name:sub(1, i - 1) end
        end
    end
    return ((base or name):gsub("^%s+", ""):gsub("%s+$", ""))
end
ns.NameKey = NameKey

-- Retire de la file tout ce qui part vers ce joueur
function ns.DropTarget(name)
    local key = NameKey(name)
    if key == "" then return end
    offline[key] = GetTime()
    for i = #queue, 1, -1 do
        local m = queue[i]
        if m.channel == "WHISPER" and NameKey(m.target) == key then table.remove(queue, i) end
    end
end

local heard = {} -- [clé du nom] = GetTime() du dernier message addon reçu de lui

-- Le roster de guilde le montre hors ligne, et il ne nous a rien écrit depuis (ni dans les 2 dernières
-- minutes, au cas où le roster aurait du retard sur une connexion toute récente).
local function RosterSaysOffline(key)
    local m = ns.rosterByKey and ns.rosterByKey[key]
    if not m or m.online then return false end
    local h = heard[key]
    return not (h and (h > (ns.rosterTime or 0) or GetTime() - h < 120))
end

-- Hors ligne tant qu'on n'a pas de preuve du contraire (il nous écrit, ou « X vient de se connecter »).
-- Garde-fou : la marque tombe d'elle-même au bout de 30 minutes.
local function IsOffline(target)
    local key = NameKey(target)
    local t = offline[key]
    if t ~= nil and GetTime() - t < 1800 then return true end
    return RosterSaysOffline(key)
end

-- À chaque mise à jour du roster : celui qui vient de passer hors ligne perd tout ce qui l'attendait
-- dans la file, avant même qu'un message parte vers lui.
local wasOnline = {}
function ns.OnRosterForQueue()
    local now = GetTime()
    for key, m in pairs(ns.rosterByKey or {}) do
        if m.online then
            local t = offline[key]
            if t and (wasOnline[key] == false or now - t > 20) then offline[key] = nil end
        elseif wasOnline[key] then
            heard[key] = nil
            ns.DropTarget(key)
            ns.droppedOffline = (ns.droppedOffline or 0) + 1
        end
        wasOnline[key] = m.online
    end
    for i = #queue, 1, -1 do
        local m = queue[i]
        if m.channel == "WHISPER" and IsOffline(m.target) then table.remove(queue, i) end
    end
end

local function MarkOnline(name)
    local key = NameKey(name)
    offline[key] = nil
    heard[key] = GetTime()
end

-- « Aucun joueur nommé '%s' ... » → motif Lua (chaque %s devient une capture)
local MARK = string.char(1)
local function ToPattern(fmt)
    if type(fmt) ~= "string" or fmt == "" then return nil end
    fmt = fmt:gsub("%%%d?%$?s", MARK)
    fmt = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1")
    fmt = fmt:gsub(MARK, "(.+)")
    return "^" .. fmt .. "$"
end
local notFoundPat = ToPattern(_G.ERR_CHAT_PLAYER_NOT_FOUND_S)
local wentOfflinePat = ToPattern(_G.ERR_FRIEND_OFFLINE_S)
local cameOnlinePat = ToPattern(_G.ERR_FRIEND_ONLINE_SS)

-- Chuchoté il y a moins de 20 secondes ?
local function RecentlyWhispered(key)
    local t = whispered[key]
    return t ~= nil and GetTime() - t < 20
end

-- Le message système est-il « joueur introuvable » pour quelqu'un à qui l'addon vient d'écrire ?
-- Renvoie la clé du nom. Deux méthodes : le texte officiel du jeu, sinon le nom entre guillemets.
local function NotFoundKey(msg)
    if type(msg) ~= "string" or ns.IsSecret(msg) then return nil end
    local name = notFoundPat and msg:match(notFoundPat)
    if name then
        local key = NameKey(name)
        return RecentlyWhispered(key) and key or nil
    end
    if msg:find("|H", 1, true) then return nil end -- message avec lien (connexion, etc.) : pas une erreur
    local low = msg:lower()
    for key in pairs(whispered) do
        if key ~= "" and RecentlyWhispered(key) then
            local a, b = low:find(key, 1, true)
            if a then
                local before, after = low:sub(a - 1, a - 1), low:sub(b + 1, b + 1)
                if (before == "'" or before == '"') and before == after then return key end
            end
        end
    end
end

local sys = CreateFrame("Frame")
pcall(sys.RegisterEvent, sys, "CHAT_MSG_SYSTEM")
sys:SetScript("OnEvent", function(_, _, msg)
    if type(msg) ~= "string" or ns.IsSecret(msg) then return end
    local key = NotFoundKey(msg)
    if key then
        ns.lastNotFound = msg
        ns.DropTarget(key)
        return
    end
    local name = wentOfflinePat and msg:match(wentOfflinePat)
    if name then ns.DropTarget(name); return end
    name = cameOnlinePat and msg:match(cameOnlinePat)
    if name then MarkOnline(name) end
end)

-- Masque l'erreur quand elle vient de nos chuchotements addon (pas des vrais chuchotements du joueur)
local addFilter = _G.ChatFrame_AddMessageEventFilter or (ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter)
if addFilter then
    local ok = pcall(addFilter, "CHAT_MSG_SYSTEM", function(_, _, msg)
        return NotFoundKey(msg) ~= nil
    end)
    ns.chatFilterOK = ok
end

-- Pour /cinis debug
function ns.CommDiag()
    return {
        filter = ns.chatFilterOK and "installé" or "ABSENT",
        notFound = _G.ERR_CHAT_PLAYER_NOT_FOUND_S and "connu" or "INCONNU",
        last = ns.lastNotFound or "aucun",
        target = ns.lastWhisperTarget or "aucun",
        dropped = ns.droppedOffline or 0,
    }
end

local resultNames
local function Classify(res)
    if res == nil or res == true then return nil end
    if res == false then return "retry" end
    if type(res) == "number" then
        local enum = Enum and Enum.SendAddonMessageResult
        if not resultNames then
            resultNames = {}
            if enum then for k, v in pairs(enum) do resultNames[v] = k end end
        end
        if res == ((enum and enum.Success) or 0) then return nil end
        local name = resultNames[res] or ""
        if name:find("Lockdown") then return "lockdown" end
        if name:find("Throttle") then return "retry" end
        return "drop"
    end
    return nil
end

sender:SetScript("OnUpdate", function(self)
    local now = GetTime()
    if now < pausedUntil then return end
    tokens = math.min(BURST, tokens + (now - lastRefill) / REGEN)
    lastRefill = now
    if tokens >= 1 and #queue > 0 and not SharedBudgetOK() then
        pausedUntil = now + 1 -- les autres addons ont consommé le débit : on attend
        return
    end
    while tokens >= 1 and #queue > 0 do
        local m = queue[1]
        if m.channel == "WHISPER" and IsOffline(m.target) then
            table.remove(queue, 1) -- destinataire déconnecté : on n'envoie pas
        else
            if m.channel == "WHISPER" then
                -- un seul chuchotement par seconde vers un même joueur : s'il est déconnecté,
                -- l'erreur revient avant les suivants, qui ne partent donc jamais
                local key = NameKey(m.target)
                local last = whispered[key]
                if last and now - last < 1 then return end
                whispered[key] = now
                ns.lastWhisperTarget = m.target
                -- tant que des chuchotements partent, on garde le roster frais (au plus toutes les 15 s)
                if now - lastRosterAsk > 15 then
                    lastRosterAsk = now
                    ns.RequestRoster()
                end
            end
            local ok, res = pcall(C_ChatInfo.SendAddonMessage, PREFIX, m.text, m.channel, m.target)
            local state = ok and Classify(res) or "drop"
            if state == "retry" or state == "lockdown" then
                m.tries = (m.tries or 0) + 1
                if m.tries > 40 then table.remove(queue, 1) end
                pausedUntil = now + (state == "lockdown" and 15 or 2)
                tokens = 0
                return
            end
            table.remove(queue, 1)
            tokens = tokens - 1
        end
    end
    if #queue == 0 then self:Hide() end
end)

-- Découpe sans casser un caractère UTF-8
local function NextCut(s, start)
    local stop = start + CHUNK - 1
    if stop >= #s then return #s end
    while stop > start do
        local b = s:byte(stop + 1)
        if not b or b < 0x80 or b >= 0xC0 then break end
        stop = stop - 1
    end
    return stop
end

-- bulk = true : gros envoi de synchro, passe après tout le reste
function ns.Send(kind, payload, channel, target, bulk)
    if channel == "GUILD" and not IsInGuild() then return end
    if channel == "WHISPER" and (not target or IsOffline(target)) then return end
    msgId = (msgId % 9999) + 1
    local parts, pos = {}, 1
    repeat
        local stop = NextCut(payload, pos)
        parts[#parts + 1] = payload:sub(pos, stop)
        pos = stop + 1
    until pos > #payload
    -- les messages normaux s'insèrent avant le premier message « bulk » en attente
    local at = #queue + 1
    if not bulk then
        for i = 1, #queue do
            if queue[i].bulk then at = i; break end
        end
    end
    for i, part in ipairs(parts) do
        table.insert(queue, at + i - 1, {
            text = string.format("%s:%d:%d:%d:%s", kind, msgId, i, #parts, part),
            channel = channel, target = target, bulk = bulk or nil,
        })
    end
    ns.sentCount = (ns.sentCount or 0) + #parts
    sender:Show()
end

function ns.QueueSize() return #queue end

-- La version a (ex. « 1.4.9 ») est-elle au moins b ?
local function AtLeast(a, b)
    return type(a) == "string" and a ~= "" and not ns.VersionNewer(b, a)
end
local DIGEST_VERSION = "1.5.0" -- à partir de cette version, chacun sert ses propres données à la demande

-- Résumé de mes données : date de mon profil et de ma liste de recettes la plus récente
local function RecipesTs(guid)
    local g = ns.GuildData()
    local best = 0
    for _, r in pairs(g and g.recipes[guid] or {}) do
        if (r.ts or 0) > best then best = r.ts end
    end
    return best
end
-- Empreinte de tout ce que je connais de la guilde (nombre d'éléments + somme de leurs dates).
-- Deux membres qui ont la même empreinte n'ont rien à s'apprendre : inutile de se répondre.
function ns.Fingerprint()
    local g = ns.GuildData()
    if not g then return "0.0" end
    ns.CleanupData()
    local n, sum = 0, 0
    local function add(ts, k)
        ts = tonumber(ts) or 0
        if ts > 0 then
            n = n + 1
            sum = (sum + (ts % 100000007) * k) % 2147483647
        end
    end
    local loaded = ns.roster and #ns.roster > 0
    local function inGuild(guid) return not loaded or ns.rosterByGUID[guid] end
    for guid, rec in pairs(g.members) do
        if inGuild(guid) then add(rec.ts, 1) end
    end
    for guid, profs in pairs(g.recipes) do
        if inGuild(guid) then
            for _, r in pairs(profs) do add(r.ts, 3) end
        end
    end
    for _, o in pairs(g.orders) do add(o.ts, 5) end
    ns.Pugs.AddFingerprint(add)
    ns.Bank.AddFingerprint(add)
    ns.Mains.AddFingerprint(add)
    return n .. "." .. sum
end

local function MyDigest()
    local g = ns.GuildData()
    local rec = g and g.members[ns.MyGUID()]
    return (rec and rec.ts or 0) .. "^" .. RecipesTs(ns.MyGUID())
end

---------------------------------------------------------------------------
-- Actions de haut niveau
---------------------------------------------------------------------------
function ns.BroadcastMe(force)
    if not ns.GuildData() then return end
    -- « force » renvoie le profil tel quel, sans le dater à nouveau : les relais ne le
    -- repropagent pas s'il n'a pas changé
    local changed = ns.UpdateMyRecord(false)
    if changed or force then
        local rec = ns.GuildData().members[ns.MyGUID()]
        if rec then ns.Send("P", ns.Serialize(rec), "GUILD") end
    end
    ns.SyncMyOtherChars()
end

-- Mes autres personnages de la guilde : mêmes dispos, mêmes rôles, même personnage principal
function ns.SyncMyOtherChars()
    local g = ns.GuildData()
    if not g then return end
    local a, main = ns.Acct(), ns.MainGUID() or ""
    local mainRole, offRole = a.mainRole or "", a.offRole or ""
    for _, c in ipairs(ns.MyChars()) do
        local r = c.guid ~= ns.MyGUID() and g.members[c.guid]
        local weeks = ns.EncodeWeeks(ns.MyWeeks())
        if r and (r.avail ~= (a.avail or "") or (r.weeks or "") ~= weeks or r.mainRole ~= mainRole or r.offRole ~= offRole
            or r.mainGUID ~= main or r.acct ~= a.id) then
            r.avail, r.weeks, r.mainRole, r.offRole, r.mainGUID, r.acct = a.avail or "", weeks, mainRole, offRole, main, a.id
            r.roles = mainRole .. ((offRole ~= mainRole) and offRole or "")
            r.ts = math.max(ns.Now(), (r.ts or 0) + 1)
            r._sig = nil
            ns.Send("P", ns.Serialize(r), "GUILD")
        end
    end
end

local lastQuery = 0
-- minGap : délai minimal (secondes) depuis la dernière demande ; 60 par défaut.
-- Les changements arrivent de toute façon en direct sur le canal de guilde : la demande
-- sert surtout à rattraper ce qui s'est passé pendant qu'on était déconnecté.
function ns.Query(minGap)
    if not IsInGuild() then return false end
    if lastQuery > 0 and GetTime() - lastQuery < (minGap or 60) then return false end
    lastQuery = GetTime()
    ns.responders, ns.fpResponders = {}, 0
    ns.BroadcastMe(false)
    -- l'empreinte : ceux qui ont exactement les mêmes données que moi ne répondent pas
    ns.Send("Q", ns.MyGUID() .. "^" .. ns.VERSION .. "^" .. MyDigest() .. "^" .. ns.Fingerprint(), "GUILD")
    -- Après quelques secondes, demande à UN relais ce qui manque (membres hors ligne, banque, notes...)
    C_Timer.After(12, function()
        local bestCount = 0
        for _, count in pairs(ns.responders or {}) do
            if count > bestCount then bestCount = count end
        end
        -- un relais au hasard parmi ceux qui en savent presque autant que le meilleur :
        -- la charge ne retombe pas toujours sur le même joueur
        local pool = {}
        for who, count in pairs(ns.responders or {}) do
            if count >= bestCount * 0.9 then pool[#pool + 1] = who end
        end
        table.sort(pool)
        local best = #pool > 0 and pool[math.random(#pool)] or nil
        local g = ns.GuildData()
        if best and bestCount > 1 and g then
            -- seulement ce que le relais a appris depuis ma dernière synchro (3 h de marge)
            local since = math.max(0, (g.lastFullSync or 0) - 3 * 3600)
            -- des membres à jour répondent encore après 3 demandes de suite : il me manque quelque
            -- chose d'ancien. Un rattrapage complet, au plus une fois par jour, remet tout d'accord.
            g.fpMiss = (ns.fpResponders or 0) > 0 and (g.fpMiss or 0) + 1 or 0
            if g.fpMiss >= 3 and ns.Now() - (g.lastDeepSync or 0) > 86400 then
                since, g.fpMiss, g.lastDeepSync = 0, 0, ns.Now()
            end
            ns.Send("S", ns.MyGUID() .. "^" .. since, "WHISPER", best)
            g.lastFullSync = ns.Now()
        end
        ns.lastSync = ns.Now()
        ns.RefreshUI()
    end)
    return true
end

-- Un membre annonce le résumé de ses données : s'il est plus récent que ma copie, je lui demande (G)
local askedOwn = {}
local function CheckDigest(guid, from, pts, rts)
    local g = ns.GuildData()
    if not g or not guid or guid == ns.MyGUID() or not guid:find("^Player%-") then return end
    pts, rts = tonumber(pts), tonumber(rts)
    if not pts or not rts then return end -- ancienne version : pas de résumé
    local rec = g.members[guid]
    local flags = ((not rec or (rec.ts or 0) < pts) and "p" or "") .. ((RecipesTs(guid) < rts) and "r" or "")
    if flags == "" then return end
    if askedOwn[guid] and GetTime() - askedOwn[guid] < 300 then return end
    askedOwn[guid] = GetTime()
    ns.Send("G", ns.MyGUID() .. "^" .. flags, "WHISPER", from)
end

-- Demandes « G » reçues : on attend quelques secondes pour les regrouper. Si plusieurs membres
-- demandent la même chose, une seule réponse sur le canal de guilde vaut mieux que N chuchotements.
local ownAsk, ownServed = nil, {}
local function ServeOwn()
    local ask = ownAsk
    ownAsk = nil
    local g = ns.GuildData()
    if not ask or not g then return end
    local rec = g.members[ns.MyGUID()]
    local function send(channel, target, flags)
        if flags:find("p", 1, true) and rec then ns.Send("P", ns.Serialize(rec), channel, target, true) end
        if flags:find("r", 1, true) then
            for k, r in pairs(g.recipes[ns.MyGUID()] or {}) do
                ns.Send("R", ns.SerializeRecipes(ns.MyGUID(), k, r), channel, target, true)
            end
        end
    end
    local n, all = 0, ""
    for _, flags in pairs(ask) do n = n + 1; all = all .. flags end
    if n >= 3 then
        send("GUILD", nil, (all:find("p", 1, true) and "p" or "") .. (all:find("r", 1, true) and "r" or ""))
    else
        for who, flags in pairs(ask) do send("WHISPER", who, flags) end
    end
end
local function OnAskOwn(from, flags)
    if ownServed[from] and GetTime() - ownServed[from] < 300 then return end
    ownServed[from] = GetTime()
    ownAsk = ownAsk or {}
    ownAsk[from] = tostring(flags or "pr")
    ns.Debounce("serveOwn", 6, ServeOwn)
end

local peerVer = {} -- [nom] = version annoncée dans son dernier « Q »

local function CountMembers()
    local g = ns.GuildData()
    local n = 0
    if g then for _ in pairs(g.members) do n = n + 1 end end
    return n
end

-- Rôle de relais : j'envoie au demandeur ce que J'AI APPRIS depuis sa dernière synchro
-- (date de réception chez moi, pas date d'origine), en envoi lent (« bulk »).
local lastFullSync = {}
local function SendFullSync(target, requesterGUID, since)
    if lastFullSync[target] and GetTime() - lastFullSync[target] < 900 then return end
    if ns.QueueSize() > 150 then return end -- déjà très occupé : un autre relais servira la prochaine fois
    lastFullSync[target] = GetTime()
    local g = ns.GuildData()
    if not g then return end
    ns.CleanupData()
    local me = ns.MyGUID()
    local function inGuild(guid) return #ns.roster == 0 or ns.rosterByGUID[guid] end
    -- un membre connecté et à jour sert lui-même ses données au demandeur (messages Q / A / G)
    local modern = AtLeast(peerVer[target], DIGEST_VERSION)
    local function servesItself(guid)
        if not modern then return false end
        if guid == me then return true end
        local m, rec = ns.rosterByGUID[guid], g.members[guid]
        return m and m.online and rec and AtLeast(rec.ver, DIGEST_VERSION) or false
    end
    for guid, rec in pairs(g.members) do
        if guid ~= me and guid ~= requesterGUID and (rec.received or rec.ts or 0) > since and inGuild(guid)
            and not servesItself(guid) then
            ns.Send("P", ns.Serialize(rec), "WHISPER", target, true)
        end
    end
    for guid, profs in pairs(g.recipes) do
        if guid ~= requesterGUID and inGuild(guid) and not servesItself(guid) then
            for key, r in pairs(profs) do
                if (r.rx or r.ts or 0) > since then
                    ns.Send("R", ns.SerializeRecipes(guid, key, r), "WHISPER", target, true)
                end
            end
        end
    end
    ns.Bank.SendAll(target, since)
    ns.Mains.SendAll(target, since)
    if ns.Wish.IsStaffName(target) then ns.Wish.SendAll(target) end -- relais entre officiers seulement
    ns.Pugs.SendAll(target, since)
    for _, o in pairs(g.orders) do
        if (o.rx or o.ts or 0) > since then ns.Send("O", ns.SerializeOrder(o), "WHISPER", target, true) end
    end
end

---------------------------------------------------------------------------
-- Réception
---------------------------------------------------------------------------
local pending = {} -- [sender..id] = { parts = {}, got = n, total = n, t = time }

local function Handle(kind, payload, channel, from)
    if kind == "P" then
        local rec = ns.Deserialize(payload)
        if rec and ns.StoreRecord(rec) then ns.RefreshUI() end
    elseif kind == "R" then
        if ns.ReceiveRecipes(payload) then ns.RefreshUI() end
    elseif kind == "O" then
        if ns.StoreOrder(ns.DeserializeOrder(payload)) then ns.RefreshUI() end
    elseif kind == "W" then
        if ns.Wish.Receive(payload) then ns.RefreshUI() end
    elseif kind == "U" then
        if ns.Pugs.Receive(payload) then ns.RefreshUI() end
    elseif kind == "M" then
        if ns.Mains.Receive(payload) then ns.RefreshUI() end
    elseif kind == "V" then
        if ns.Bank.ReceivePolicy(payload) then ns.RefreshUI() end
    elseif kind == "B" then
        if ns.Bank.Receive(payload) then ns.RefreshUI() end
    elseif kind == "D" then
        ns.Mats.Answer(tonumber(payload), from)
    elseif kind == "E" then
        if ns.Mats.Receive(payload) then ns.RefreshUI() end
    elseif kind == "Q" then
        local f = ns.Split(payload, "^")
        if f[1] == ns.MyGUID() then return end
        peerVer[from] = f[2]
        local modern = AtLeast(f[2], DIGEST_VERSION)
        C_Timer.After(1 + math.random() * 8, function()
            ns.BroadcastMe(false)
            local fp = ns.Fingerprint()
            if f[5] and f[5] ~= "" and f[5] == fp then
                -- mêmes données des deux côtés : rien à se dire
                if ns.Wish.IsStaffName(from) then ns.Wish.SendToStaff(from) end
                return
            end
            -- une seule petite réponse : ce que je sais, et le résumé de mes propres données
            ns.Send("A", ns.MyGUID() .. "^" .. CountMembers() .. "^" .. MyDigest() .. "^" .. fp, "WHISPER", from)
            if not modern then -- ancienne version : elle attend encore mon profil en réponse
                local rec = ns.GuildData() and ns.GuildData().members[ns.MyGUID()]
                if rec then ns.Send("P", ns.Serialize(rec), "WHISPER", from, true) end
            end
            if ns.Wish.IsStaffName(from) then ns.Wish.SendToStaff(from) end -- un officier vient de se connecter
            CheckDigest(f[1], from, f[3], f[4]) -- ses données sont-elles plus récentes que ma copie ?
        end)
    elseif kind == "A" then
        local f = ns.Split(payload, "^")
        if ns.responders and f[1] ~= ns.MyGUID() then
            ns.responders[from] = tonumber(f[2]) or 0
            if f[5] and f[5] ~= "" then ns.fpResponders = (ns.fpResponders or 0) + 1 end
        end
        CheckDigest(f[1], from, f[3], f[4])
    elseif kind == "G" then
        local f = ns.Split(payload, "^")
        if f[1] ~= ns.MyGUID() then OnAskOwn(from, f[2]) end
    elseif kind == "S" then
        local f = ns.Split(payload, "^")
        if f[1] ~= ns.MyGUID() then SendFullSync(from, f[1], tonumber(f[2]) or 0) end
    end
end

function ns.OnAddonMessage(prefix, text, channel, from)
    if prefix ~= PREFIX then return end
    if ns.IsSecret(text) or ns.IsSecret(from) or type(text) ~= "string" or not from then return end
    MarkOnline(from) -- il nous parle : il est bien en ligne
    local kind, id, part, total, data = text:match("^(%u):(%d+):(%d+):(%d+):(.*)$")
    if not kind then return end
    part, total = tonumber(part), tonumber(total)
    if total == 1 then
        Handle(kind, data, channel, from)
        return
    end
    local key = from .. "#" .. id
    local p = pending[key]
    local now = GetTime()
    if not p or now - p.t > 120 then
        p = { parts = {}, got = 0, total = total, t = now }
        pending[key] = p
    end
    if not p.parts[part] then
        p.parts[part] = data
        p.got = p.got + 1
    end
    if p.got >= p.total then
        pending[key] = nil
        Handle(kind, table.concat(p.parts, "", 1, p.total), channel, from)
    end
    -- ménage des messages incomplets
    for k, v in pairs(pending) do
        if now - v.t > 120 then pending[k] = nil end
    end
end
