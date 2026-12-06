-- CinisSync - Données partagées : recettes, commandes d'artisanat, calendrier en jeu
local ADDON, ns = ...

local format, tconcat = string.format, table.concat

---------------------------------------------------------------------------
-- Sorts et objets (noms, icônes)
---------------------------------------------------------------------------
local spellNames, spellIcons = {}, {}

function ns.SpellName(id)
    id = tonumber(id)
    if not id or id == 0 then return nil end
    local n = spellNames[id]
    if n then return n end
    if C_Spell and C_Spell.GetSpellName then
        local ok, v = pcall(C_Spell.GetSpellName, id)
        if ok and type(v) == "string" then n = v end
    elseif GetSpellInfo then
        local ok, v = pcall(GetSpellInfo, id)
        if ok and type(v) == "string" then n = v end
    end
    if n then spellNames[id] = n end
    return n
end

function ns.SpellIcon(id)
    id = tonumber(id)
    if not id then return nil end
    if spellIcons[id] == nil then
        local icon = false
        if C_Spell and C_Spell.GetSpellTexture then
            local ok, v = pcall(C_Spell.GetSpellTexture, id)
            if ok and v then icon = v end
        elseif GetSpellTexture then
            local ok, v = pcall(GetSpellTexture, id)
            if ok and v then icon = v end
        end
        spellIcons[id] = icon
    end
    return spellIcons[id] or nil
end

local itemRequested = {}
function ns.ItemName(id)
    id = tonumber(id)
    if not id or id == 0 then return nil end
    local name
    if C_Item and C_Item.GetItemNameByID then
        local ok, v = pcall(C_Item.GetItemNameByID, id)
        if ok and type(v) == "string" then name = v end
    end
    if not name and GetItemInfo then
        local ok, v = pcall(GetItemInfo, id)
        if ok and type(v) == "string" then name = v end
    end
    if not name and not itemRequested[id] then
        itemRequested[id] = true -- le nom arrivera avec GET_ITEM_INFO_RECEIVED
        if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
    end
    return name
end

-- Niveau requis, niveau d'objet et qualité (comme à l'hôtel des ventes) ; nil tant que
-- le client n'a pas chargé l'objet (il arrive ensuite avec GET_ITEM_INFO_RECEIVED)
local itemLevels = {}
function ns.ItemLevels(id)
    id = tonumber(id)
    if not id or id == 0 then return nil end
    local c = itemLevels[id]
    if c then return c.min, c.ilvl, c.quality end
    local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
    if not f then return nil end
    local r = { pcall(f, id) } -- r[2] nom, r[4] qualité, r[5] niveau d'objet, r[6] niveau requis, r[15] type de lien
    if not r[1] or type(r[2]) ~= "string" then
        ns.ItemName(id) -- déclenche le chargement
        return nil
    end
    c = { min = tonumber(r[6]) or 0, ilvl = tonumber(r[5]) or 0, quality = tonumber(r[4]) or 1, bind = tonumber(r[15]) or 0 }
    itemLevels[id] = c
    return c.min, c.ilvl, c.quality
end

-- Objet « lié quand ramassé » : l'artisan ne peut pas le donner, inutile de le lister ou de le commander
function ns.ItemBoP(id)
    id = tonumber(id)
    if not id or id == 0 then return false end
    ns.ItemLevels(id)
    local c = itemLevels[id]
    return c ~= nil and c.bind == 1
end

-- Nom coloré selon la qualité de l'objet
function ns.QualityName(e)
    local q
    if e.item then local _; _, _, q = ns.ItemLevels(e.item) end
    local col = q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q]
    if col and col.hex then return col.hex .. e.name .. "|r" end
    return e.name
end

function ns.ItemIcon(id)
    id = tonumber(id)
    if not id or id == 0 then return nil end
    if C_Item and C_Item.GetItemIconByID then
        local ok, v = pcall(C_Item.GetItemIconByID, id)
        if ok and v then return v end
    end
    if GetItemIcon then
        local ok, v = pcall(GetItemIcon, id)
        if ok and v then return v end
    end
end

-- Objet produit par une recette (si le client sait le dire)
function ns.RecipeItemID(id)
    local idx = ns.GetRecipeIndex()
    local e = idx.byID[tonumber(id) or 0]
    if e and e.item then return e.item end
    if C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
        local ok, s = pcall(C_TradeSkillUI.GetRecipeSchematic, id, false)
        if ok and s and s.outputItemID and s.outputItemID > 0 then return s.outputItemID end
    end
end

---------------------------------------------------------------------------
-- Recettes : chaque métier est une liste "sort:objet,sort:objet,sort"
---------------------------------------------------------------------------
function ns.EachRecipe(ids)
    return (ids or ""):gmatch("(%d+):?(%d*)")
end

local function SetMyRecipes(line, name, ids)
    local g = ns.GuildData()
    if not g or not line or not name then return end
    local me = ns.MyGUID()
    g.recipes[me] = g.recipes[me] or {}
    local key = tostring(line)
    local old = g.recipes[me][key]
    if old and old.ids == ids then return end
    g.recipes[me][key] = { name = name, line = line, ts = math.max(ns.Now(), ((old and old.ts) or 0) + 1), ids = ids }
    ns.recipeIndexDirty = true
    ns.Debounce("sendRecipes" .. key, 5, function() ns.SendMyRecipes(key, "GUILD") end)
    ns.RefreshUI()
end

local function JoinIDs(list)
    table.sort(list, function(a, b) return a[1] < b[1] end)
    local out = {}
    for i, v in ipairs(list) do
        out[i] = (v[2] and v[2] > 0) and (v[1] .. ":" .. v[2]) or tostring(v[1])
    end
    return tconcat(out, ",")
end

-- Lit la fenêtre de métier ouverte (client moderne / Forever : C_TradeSkillUI)
function ns.ScanOpenTradeSkill()
    if InCombatLockdown and InCombatLockdown() then return end
    local T = C_TradeSkillUI
    if T and T.GetBaseProfessionInfo and (T.GetAllRecipeIDs or T.GetFilteredRecipeIDs) then
        if T.IsNPCCrafting and T.IsNPCCrafting() then return end
        if T.IsTradeSkillGuild and T.IsTradeSkillGuild() then return end
        if T.IsTradeSkillLinked and T.IsTradeSkillLinked() then return end
        local info = T.GetChildProfessionInfo and T.GetChildProfessionInfo()
        if not info or not info.professionID or info.professionID == 0 then info = T.GetBaseProfessionInfo() end
        if not info then return end
        local line = (info.parentProfessionID and info.parentProfessionID > 0) and info.parentProfessionID or info.professionID
        local name = (info.parentProfessionName and info.parentProfessionName ~= "") and info.parentProfessionName or info.professionName
        if not line or line == 0 or not name or name == "" then return end
        ns.LearnProfName(line, name)
        local all = (T.GetAllRecipeIDs and T.GetAllRecipeIDs()) or T.GetFilteredRecipeIDs() or {}
        if #all == 0 then return end
        local learned = {}
        for _, id in ipairs(all) do
            local r = T.GetRecipeInfo(id)
            if r and r.learned then
                local item = 0
                if T.GetRecipeSchematic then
                    local ok, s = pcall(T.GetRecipeSchematic, id, false)
                    if ok and s and s.outputItemID then item = s.outputItemID end
                    if ok and s and ns.Mats then ns.Mats.Remember(id, s) end
                end
                learned[#learned + 1] = { id, item }
                if r.name then spellNames[id] = r.name end
                if r.icon then spellIcons[id] = r.icon end
            end
        end
        SetMyRecipes(line, name, JoinIDs(learned))
        return
    end
    -- Ancienne API Classic
    if GetNumTradeSkills and GetTradeSkillLine and GetTradeSkillRecipeLink then
        local name = GetTradeSkillLine()
        if not name or name == "UNKNOWN" then return end
        local learned = {}
        for i = 1, GetNumTradeSkills() do
            local _, kind = GetTradeSkillInfo(i)
            if kind ~= "header" and kind ~= "subheader" then
                local link = GetTradeSkillRecipeLink(i) or ""
                local id = tonumber(link:match("enchant:(%d+)") or link:match("spell:(%d+)"))
                local itemLink = GetTradeSkillItemLink and GetTradeSkillItemLink(i) or ""
                local item = tonumber(itemLink:match("item:(%d+)")) or 0
                if id then learned[#learned + 1] = { id, item } end
            end
        end
        if #learned > 0 then SetMyRecipes(name, name, JoinIDs(learned)) end
    end
end

function ns.SerializeRecipes(guid, key, r)
    return tconcat({ "1", guid, ns.Clean(r.line, 40), ns.Clean(r.name, 40), r.ts or 0, r.ids or "" }, "^")
end

function ns.SendMyRecipes(key, channel, target)
    local g = ns.GuildData()
    local mine = g and g.recipes[ns.MyGUID()]
    if not mine then return end
    for k, r in pairs(mine) do
        if not key or k == key then
            ns.Send("R", ns.SerializeRecipes(ns.MyGUID(), k, r), channel, target)
        end
    end
end

function ns.ReceiveRecipes(payload)
    local f = ns.Split(payload, "^")
    if f[1] ~= "1" or #f < 6 or not f[2]:find("^Player%-") then return false end
    local guid = f[2]
    if guid == ns.MyGUID() then return false end
    local g = ns.GuildData()
    if not g then return false end
    if f[6] ~= "" and not f[6]:find("^[%d,:]+$") then return false end
    local key = f[3]
    g.recipes[guid] = g.recipes[guid] or {}
    local old = g.recipes[guid][key]
    local ts = tonumber(f[5]) or 0
    if old and (old.ts or 0) >= ts then return false end
    g.recipes[guid][key] = { line = tonumber(key) or key, name = ns.LocalProfName(f[4], key), ts = ts, ids = f[6], rx = ns.Now() }
    ns.recipeIndexDirty = true
    return true
end

-- Index : recettes -> artisans, objets -> recette qui les fabrique
-- { list = { {id, item, name, lname, prof, crafters = {guid=true}} }, byID = {}, byItem = {} }
function ns.GetRecipeIndex()
    if ns.recipeIndex and not ns.recipeIndexDirty then return ns.recipeIndex end
    local idx = { list = {}, byID = {}, byItem = {} }
    local g = ns.GuildData()
    if g then
        local inGuild = #ns.roster > 0 and ns.rosterByGUID or nil
        for guid, profs in pairs(g.recipes) do
            if not inGuild or inGuild[guid] or guid == ns.MyGUID() then
                for _, r in pairs(profs) do
                    for sid, iid in ns.EachRecipe(r.ids) do
                        local id, item = tonumber(sid), tonumber(iid)
                        local e = idx.byID[id]
                        if not e then
                            local name = (item and ns.ItemName(item)) or ns.SpellName(id) or ("#" .. id)
                            e = { id = id, name = name, lname = name:lower(), prof = r.name, crafters = {} }
                            idx.byID[id] = e
                            idx.list[#idx.list + 1] = e
                        end
                        if item and item > 0 and not e.item then
                            e.item = item
                            if not idx.byItem[item] then idx.byItem[item] = e end
                        end
                        e.crafters[guid] = true
                    end
                end
            end
        end
        table.sort(idx.list, function(a, b) return a.lname < b.lname end)
    end
    ns.recipeIndex, ns.recipeIndexDirty = idx, false
    return idx
end

-- Nombre de recettes connues par un membre pour un métier (nom)
function ns.RecipeCount(guid, profName)
    local g = ns.GuildData()
    local profs = g and g.recipes[guid]
    if not profs then return 0 end
    for _, r in pairs(profs) do
        if r.name == profName then
            local n = 0
            for _ in ns.EachRecipe(r.ids) do n = n + 1 end
            return n
        end
    end
    return 0
end

-- Liste des métiers présents dans la guilde (profils + recettes)
function ns.ProfessionList()
    local set = {}
    local g = ns.GuildData()
    if g then
        for _, rec in pairs(g.members) do
            for _, p in ipairs(rec.profs or {}) do set[p.name] = true end
        end
        for _, profs in pairs(g.recipes) do
            for _, r in pairs(profs) do set[r.name] = true end
        end
    end
    local list = {}
    for name in pairs(set) do list[#list + 1] = name end
    table.sort(list)
    return list
end

-- Membres (guid -> true) qui ont ce métier
function ns.ProfessionMembers(profName)
    local out, n = {}, 0
    local g = ns.GuildData()
    if not g or not profName or profName == "" then return out, 0 end
    for guid, rec in pairs(g.members) do
        if #ns.roster == 0 or ns.rosterByGUID[guid] or guid == ns.MyGUID() then
            for _, p in ipairs(rec.profs or {}) do
                if p.name == profName and not out[guid] then out[guid] = true; n = n + 1 end
            end
        end
    end
    for guid, profs in pairs(g.recipes) do
        if not out[guid] and (#ns.roster == 0 or ns.rosterByGUID[guid] or guid == ns.MyGUID()) then
            for _, r in pairs(profs) do
                if r.name == profName and not out[guid] then out[guid] = true; n = n + 1 end
            end
        end
    end
    return out, n
end

function ns.HasProfession(profName)
    local mine = ns.ProfessionMembers(profName)
    return mine[ns.MyGUID()] or false
end

-- « couturiers », « forgerons »...
local PLURALS = {
    ["Couture"] = "couturiers", ["Forge"] = "forgerons", ["Alchimie"] = "alchimistes",
    ["Enchantement"] = "enchanteurs", ["Ingénierie"] = "ingénieurs", ["Travail du cuir"] = "travailleurs du cuir",
    ["Cuisine"] = "cuisiniers", ["Secourisme"] = "secouristes", ["Joaillerie"] = "joailliers",
    ["Calligraphie"] = "calligraphes", ["Minage"] = "mineurs", ["Herboristerie"] = "herboristes",
    ["Dépeçage"] = "dépeceurs", ["Pêche"] = "pêcheurs",
}
function ns.ProfPlural(profName)
    if not profName or profName == "" then return "membres de la guilde" end
    return PLURALS[profName] or ("artisans (" .. profName .. ")")
end

function ns.CanCraft(recipeID, guid)
    recipeID = tonumber(recipeID) or 0
    if guid == nil then guid = ns.MyGUID() end
    local g = ns.GuildData()
    local profs = g and g.recipes[guid]
    if not profs then return false end
    for _, r in pairs(profs) do
        for sid in ns.EachRecipe(r.ids) do
            if tonumber(sid) == recipeID then return true end
        end
    end
    return false
end

-- Notification discrète : un message dans le chat
function ns.Notify(text)
    ns.Print(text)
end

---------------------------------------------------------------------------
-- Commandes d'artisanat
-- Une commande vise un métier (ex. « Couture » : tous les couturiers sont prévenus)
-- ou un artisan précis.
---------------------------------------------------------------------------
ns.ORDER_STATUS = {
    open = "|cff33ff33Ouverte|r",
    claimed = "|cffffd100En cours|r",
    done = "|cff8888ffTerminée|r",
    cancelled = "|cff999999Annulée|r",
}

local ORDER_FIELDS = { "id", "ts", "cguid", "cname", "recipe", "item", "qty", "com", "prof",
    "tguid", "tname", "expires", "status", "kguid", "kname" }
local ORDER_NUM = { ts = true, recipe = true, qty = true, com = true, expires = true }

function ns.SerializeOrder(o)
    local t = { "2" }
    for _, k in ipairs(ORDER_FIELDS) do
        local v = o[k]
        if ORDER_NUM[k] then v = tonumber(v) or 0
        elseif k == "cname" or k == "tname" or k == "kname" then v = tostring(v or ""):gsub("[%^|]", "")
        else v = ns.Clean(v, 60) end
        t[#t + 1] = v
    end
    return tconcat(t, "^")
end

function ns.DeserializeOrder(s)
    local f = ns.Split(s, "^")
    if f[1] ~= "2" or #f < #ORDER_FIELDS + 1 then return nil end
    local o = {}
    for i, k in ipairs(ORDER_FIELDS) do
        local v = f[i + 1]
        o[k] = ORDER_NUM[k] and (tonumber(v) or 0) or v
    end
    if not ns.ORDER_STATUS[o.status] or o.id == "" then return nil end
    return o
end

-- La commande me concerne-t-elle (je peux la réaliser) ?
function ns.OrderForMe(o)
    local me = ns.MyGUID()
    if o.cguid == me then return false end
    if o.tguid ~= "" then return o.tguid == me end
    if o.prof ~= "" and ns.HasProfession(o.prof) then return true end
    return o.recipe > 0 and ns.CanCraft(o.recipe)
end

function ns.StoreOrder(o)
    local g = ns.GuildData()
    if not g or not o then return false end
    local old = g.orders[o.id]
    if old and (old.ts or 0) >= (o.ts or 0) then return false end
    o.rx = ns.Now()
    if o.prof and o.prof ~= "" then o.prof = ns.LocalProfName(o.prof) end -- commande passée dans une autre langue
    g.orders[o.id] = o
    if not old and o.status == "open" and not ns.OrderExpired(o) and ns.Now() - (o.ts or 0) < 86400 and ns.OrderForMe(o) then
        local who = o.tguid ~= "" and "toi" or ("les " .. ns.ProfPlural(o.prof))
        ns.Notify(format("Nouvelle commande pour %s : |cffffffff%s x%d|r de %s (/cinis metiers)", who, o.item, o.qty, ns.ShortName(o.cname)))
    end
    return true
end

local function TouchOrder(o)
    o.ts = math.max(ns.Now(), (o.ts or 0) + 1)
    o.rx = o.ts
    local g = ns.GuildData()
    if g then g.orders[o.id] = o end
    ns.Send("O", ns.SerializeOrder(o), "GUILD")
    ns.RefreshUI()
end

function ns.CreateOrder(recipeID, itemText, qty, commission, prof, targetGUID, targetName, hours)
    local now = ns.Now()
    local tail = (ns.MyGUID() or ""):match("%-(%x+)$") or "x"
    local o = {
        id = format("%s.%d.%d", tail, now, math.random(100, 999)),
        cguid = ns.MyGUID(), cname = ns.MyRosterName(),
        recipe = tonumber(recipeID) or 0, item = itemText or "", qty = math.max(1, tonumber(qty) or 1),
        com = math.max(0, tonumber(commission) or 0), prof = prof or "",
        tguid = targetGUID or "", tname = targetName or "",
        expires = now + (hours or 48) * 3600, status = "open", kguid = "", kname = "",
    }
    TouchOrder(o)
    return o
end

function ns.OrderAction(o, action)
    if action == "claim" then
        o.status, o.kguid, o.kname = "claimed", ns.MyGUID(), ns.MyRosterName()
    elseif action == "release" then
        o.status, o.kguid, o.kname = "open", "", ""
    elseif action == "done" then
        o.status = "done"
        if o.kguid == "" then o.kguid, o.kname = ns.MyGUID(), ns.MyRosterName() end
    elseif action == "cancel" then
        o.status = "cancelled"
    end
    TouchOrder(o)
end

function ns.OrderExpired(o) return (o.expires or 0) < ns.Now() end

-- Ménage : vieilles commandes
function ns.CleanupData()
    local g = ns.GuildData()
    if not g then return end
    local now = ns.Now()
    for id, o in pairs(g.orders) do
        local old = (o.status == "done" or o.status == "cancelled") and now - (o.ts or 0) > 7 * 86400
        if old or (o.expires or 0) < now - 3 * 86400 or not o.prof then g.orders[id] = nil end
    end
end

---------------------------------------------------------------------------
-- Calendrier en jeu
---------------------------------------------------------------------------
local Cal = {}
ns.Cal = Cal

local KEEP = { GUILD_EVENT = true, GUILD_ANNOUNCEMENT = true, PLAYER = true, COMMUNITY_EVENT = true }

function Cal.Available()
    return C_Calendar and C_Calendar.GetDayEvent and C_Calendar.GetMonthInfo and C_Calendar.GetNumDayEvents and true or false
end

function Cal.Request()
    if C_Calendar and C_Calendar.OpenCalendar then pcall(C_Calendar.OpenCalendar) end
end

-- Décalage (heures) entre l'heure du royaume (calendrier) et l'heure locale
function Cal.RealmToLocal()
    if not (C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime) then return 0 end
    local ok, rt = pcall(C_DateAndTime.GetCurrentCalendarTime)
    if not ok or not rt then return 0 end
    local l = date("*t")
    local dd = l.day - rt.monthDay
    if dd > 1 then dd = -1 elseif dd < -1 then dd = 1 end
    return (l.hour - rt.hour) + 24 * dd
end

-- Les 7 dates (tables date) de la semaine : 0 = semaine en cours
function Cal.WeekDates(weekOffset)
    local t = date("*t")
    local dow = (t.wday + 5) % 7
    local monday = time({ year = t.year, month = t.month, day = t.day - dow + 7 * (weekOffset or 0), hour = 12 })
    local dates = {}
    for d = 0, 6 do dates[d] = date("*t", monday + d * 86400) end
    return dates
end

-- Événements de la semaine : { slot (0..167 heure locale), day, hour, minute, title, ctype, off, mday, index, key }
function Cal.WeekEvents(dates)
    local list = {}
    if not Cal.Available() then return list end
    local ok, cur = pcall(C_Calendar.GetMonthInfo, 0)
    if not ok or not cur or not cur.month then return list end
    local shift = Cal.RealmToLocal()
    for d = 0, 6 do
        local dt = dates[d]
        local off = (dt.year * 12 + dt.month) - (cur.year * 12 + cur.month)
        local okn, n = pcall(C_Calendar.GetNumDayEvents, off, dt.day)
        for i = 1, (okn and n or 0) do
            local oke, ev = pcall(C_Calendar.GetDayEvent, off, dt.day, i)
            if oke and ev and KEEP[ev.calendarType]
                and (not ev.sequenceType or ev.sequenceType == "" or ev.sequenceType == "START") then
                local st = ev.startTime or {}
                local hour = st.hour or 0
                local slot = d * 24 + hour + shift
                if slot >= 0 and slot < 168 then
                    list[#list + 1] = {
                        slot = slot, day = math.floor(slot / 24), hour = slot % 24, minute = st.minute or 0,
                        title = ev.title or "?", ctype = ev.calendarType, off = off, mday = dt.day, index = i,
                        inviteStatus = ev.inviteStatus, invitedBy = ev.invitedBy,
                        key = format("%d-%d-%d-%s", dt.year, dt.month, dt.day, ev.title or ""),
                    }
                end
            end
        end
    end
    table.sort(list, function(a, b) return a.slot < b.slot end)
    return list
end

Cal.invites = {} -- [key] = { yes = n, maybe = n, no = n, pending = n, names = { {name, class, status} } }
local pendingOpen

local STATUS_GROUP = {
    Available = "yes", Confirmed = "yes", Signedup = "yes",
    Tentative = "maybe", Standby = "maybe",
    Declined = "no", Out = "no",
    Invited = "pending", NotSignedup = "pending",
}
local statusNames
local function StatusGroup(v)
    if not statusNames then
        statusNames = {}
        if Enum and Enum.CalendarStatus then
            for k, val in pairs(Enum.CalendarStatus) do statusNames[val] = k end
        else
            statusNames = { [0] = "Invited", "Available", "Declined", "Confirmed", "Out", "Standby", "Signedup", "NotSignedup", "Tentative" }
        end
    end
    return STATUS_GROUP[statusNames[v] or ""] or "pending"
end

-- Ouvre l'événement (sans afficher le calendrier) pour lire les inscriptions
function Cal.LoadInvites(ev, callback)
    if not (C_Calendar and C_Calendar.OpenEvent) then return end
    if CalendarFrame and CalendarFrame:IsShown() then return end -- ne pas perturber le calendrier ouvert
    local p = { ev = ev, cb = callback }
    pendingOpen = p
    pcall(C_Calendar.OpenEvent, ev.off, ev.mday, ev.index)
    -- sans réponse, on oublie la demande (évite d'attribuer une ouverture ultérieure à ce rappel)
    C_Timer.After(3, function() if pendingOpen == p then pendingOpen = nil end end)
end

function Cal.OnOpenEvent()
    local p = pendingOpen
    if not p then return end
    pendingOpen = nil
    local res = { yes = 0, maybe = 0, no = 0, pending = 0, names = {} }
    local okn, n = pcall(C_Calendar.GetNumInvites)
    for i = 1, (okn and n or 0) do
        local ok, inv = pcall(C_Calendar.EventGetInvite, i)
        if ok and inv and inv.name then
            local grp = StatusGroup(inv.inviteStatus)
            res[grp] = res[grp] + 1
            res.names[#res.names + 1] = { name = inv.name, class = inv.classFilename, status = grp }
        end
    end
    Cal.invites[p.ev.key] = res
    if C_Calendar.CloseEvent then pcall(C_Calendar.CloseEvent) end
    if p.cb then p.cb(res) end
end

function Cal.OpenNative()
    local load = (C_AddOns and C_AddOns.LoadAddOn) or _G.LoadAddOn
    if not CalendarFrame and load then pcall(load, "Blizzard_Calendar") end
    if ToggleCalendar then
        ToggleCalendar()
    elseif Calendar_Toggle then
        Calendar_Toggle()
    elseif CalendarFrame then
        ShowUIPanel(CalendarFrame)
    else
        ns.Print("Le calendrier n'est pas disponible sur ce client.")
    end
end
