-- CinisSync - Banque de guilde : capture en lecture seule, partagée avec la guilde
-- Quand un membre ouvre la banque, les onglets qu'il peut voir sont lus UN PAR UN
-- (le serveur déconnecte un joueur qui demande plusieurs onglets à la fois),
-- puis envoyés à la guilde. Chacun consulte ensuite la dernière capture à distance.
local ADDON, ns = ...

local Bank = {}
ns.Bank = Bank

local SLOTS = MAX_GUILDBANK_SLOTS_PER_TAB or 98
local QUERY_DELAY = 2          -- pause après l'arrivée d'un onglet avant de demander le suivant
local REBROADCAST = 3600       -- un onglet inchangé est renvoyé au plus une fois par heure

local open, loaded, queried, pendingTab = false, {}, {}, nil

function Bank.Supported()
    for _, name in ipairs({ "GetNumGuildBankTabs", "GetGuildBankTabInfo", "QueryGuildBankTab",
        "GetGuildBankItemLink", "GetGuildBankItemInfo" }) do
        if type(_G[name]) ~= "function" then return false end
    end
    return true
end

-- { numTabs, money, moneyTs, moneyBy, tabs = { [n] = { name, icon, slots = "slot:objet:qté,...", ts, by, sent } } }
function Bank.Data()
    local g = ns.GuildData()
    if not g then return nil end
    g.bank = g.bank or {}
    g.bank.tabs = g.bank.tabs or {}
    return g.bank
end

---------------------------------------------------------------------------
-- Onglets publics : seuls les onglets visibles par le rang le plus bas de la
-- guilde (donc par tous) sont partagés. La liste vient :
--   - du maître de guilde (son jeu lit les droits de chaque rang),
--   - ou d'un membre du rang le plus bas (il voit ce qui lui est permis).
-- Tant qu'elle n'est pas connue, rien n'est partagé.
---------------------------------------------------------------------------
function Bank.LowestRank()
    local low
    for _, m in ipairs(ns.roster or {}) do
        if not low or (m.rankIndex or 0) > low then low = m.rankIndex end
    end
    return low
end

function Bank.LowestRankName()
    local low = Bank.LowestRank()
    for _, m in ipairs(ns.roster or {}) do
        if m.rankIndex == low then return m.rank end
    end
end

-- Ensemble { [n] = true } des onglets publics, et la liste brute ; nil si inconnue
function Bank.Policy()
    local b = Bank.Data()
    local p = b and b.policy
    if not p then return nil end
    local low = Bank.LowestRank()
    if low and p.rank ~= low then return nil end -- le rang le plus bas a changé : liste à refaire
    local set = {}
    for n in (p.tabs or ""):gmatch("%d+") do set[tonumber(n)] = true end
    return set, p
end

function Bank.IsPublic(tab)
    local set = Bank.Policy()
    return set ~= nil and set[tab] == true
end

local function SerializePolicy(p)
    return table.concat({ "1", p.ts or 0, p.rank or 0, p.tabs or "", (tostring(p.by or ""):gsub("[%^|]", "")) }, "^")
end

-- Retire les onglets non publics reçus par le passé (jamais ceux lus soi-même)
local function ApplyPolicy()
    local b = Bank.Data()
    local set = Bank.Policy()
    if not b or not set then return end
    for n, t in pairs(b.tabs) do
        if not set[n] and not t.private then b.tabs[n] = nil end
    end
end

local function SetPolicy(list)
    local b = Bank.Data()
    local low = Bank.LowestRank()
    if not b or not low then return end
    table.sort(list)
    local tabs = table.concat(list, ",")
    local old = b.policy
    if old and old.tabs == tabs and old.rank == low then return end
    b.policy = { tabs = tabs, rank = low, ts = math.max(ns.Now(), ((old and old.ts) or 0) + 1), by = ns.MyRosterName() }
    ApplyPolicy()
    ns.Send("V", SerializePolicy(b.policy), "GUILD")
end

-- Pendant une visite : je fixe la liste si je suis maître de guilde ou du rang le plus bas
local function DeterminePolicy()
    local low = Bank.LowestRank()
    local myRank = ns.RankOf(ns.MyGUID())
    local n = Bank.NumTabs()
    if not low or not myRank or n == 0 then return end
    local list = {}
    if myRank == low then
        for tab = 1, n do
            local _, _, viewable = Bank.TabInfo(tab)
            if viewable then list[#list + 1] = tab end
        end
        SetPolicy(list)
    elseif ns.IsGM() and GuildControlSetRank and GetGuildBankTabPermissions
        and ns.Allowed("GuildControlSetRank") and ns.Allowed("GetGuildBankTabPermissions") then
        local ok = pcall(GuildControlSetRank, low + 1) -- dans cette API, les rangs commencent à 1
        if not ok then return end
        for tab = 1, n do
            local okp, canView = pcall(GetGuildBankTabPermissions, tab)
            if not okp then return end
            if ns.Safe(canView) == true then list[#list + 1] = tab end
        end
        SetPolicy(list)
    end
end

function Bank.ReceivePolicy(payload)
    local f = ns.Split(payload, "^")
    if f[1] ~= "1" or #f < 5 then return false end
    if f[4] ~= "" and not f[4]:find("^[%d,]+$") then return false end
    local b = Bank.Data()
    if not b then return false end
    local ts, rank = tonumber(f[2]) or 0, tonumber(f[3])
    local low = Bank.LowestRank()
    if low and rank ~= low then return false end
    if b.policy and (b.policy.ts or 0) >= ts then return false end
    b.policy = { ts = ts, rank = rank, tabs = f[4], by = f[5] }
    ApplyPolicy()
    return true
end

---------------------------------------------------------------------------
-- Lecture pendant une visite
---------------------------------------------------------------------------
-- Lectures protégées : jamais d'erreur, jamais de valeur « secrète »
function Bank.NumTabs()
    local ok, n = pcall(GetNumGuildBankTabs)
    return (ok and tonumber(ns.Safe(n))) or 0
end

function Bank.TabInfo(tab)
    local ok, name, icon, viewable = pcall(GetGuildBankTabInfo, tab)
    if not ok then return nil end
    name, icon, viewable = ns.Safe(name), ns.Safe(icon), ns.Safe(viewable)
    return type(name) == "string" and name or nil, icon, viewable == true
end

function Bank.QueryNext()
    if not open or pendingTab then return end
    for tab = 1, Bank.NumTabs() do
        local _, _, viewable = Bank.TabInfo(tab)
        if viewable and not queried[tab] and not loaded[tab] then
            queried[tab] = true
            if not ns.Allowed("QueryGuildBankTab") then
                -- ce client refuse la demande aux addons : seuls les onglets que le joueur ouvre
                -- lui-même sont lus (GUILDBANKBAGSLOTS_CHANGED)
                return
            end
            pendingTab = tab
            pcall(QueryGuildBankTab, tab)
            -- si la réponse ne vient pas, on passe au suivant
            ns.Debounce("bankTimeout", 8, function()
                if pendingTab == tab then pendingTab = nil; Bank.QueryNext() end
            end)
            return
        end
    end
end

function Bank.OnOpened()
    if open or not Bank.Supported() or not ns.GuildData() then return end
    open = true
    loaded, queried, pendingTab = {}, {}, nil
    DeterminePolicy()
    Bank.QueryNext()
end

function Bank.OnClosed()
    if not open then return end
    ns.CancelDebounce("bankQuery")
    ns.CancelDebounce("bankTimeout")
    pendingTab = nil
    ns.CancelDebounce("bankScan")
    Bank.Scan()
    open = false
end

function Bank.OnSlotsChanged()
    if not open then return end
    if pendingTab then loaded[pendingTab] = true; pendingTab = nil end
    local okc, cur = pcall(GetCurrentGuildBankTab)
    cur = okc and tonumber(ns.Safe(cur))
    if cur and cur > 0 then loaded[cur] = true end
    ns.Debounce("bankScan", 0.5, Bank.Scan)
    ns.Debounce("bankQuery", QUERY_DELAY, Bank.QueryNext)
end

function Bank.OnTabsUpdated()
    if open then DeterminePolicy(); Bank.QueryNext() end
end

local function SerializeTab(n, t, numTabs)
    return table.concat({ "1", n, t.ts or 0, (tostring(t.by or ""):gsub("[%^|]", "")), numTabs or 0,
        ns.Clean(t.name, 40), ns.Clean(t.icon, 80), t.slots or "" }, "^")
end

local function SerializeMoney(b)
    return table.concat({ "1", 0, b.moneyTs or 0, (tostring(b.moneyBy or ""):gsub("[%^|]", "")), b.numTabs or 0,
        "", "", tostring(b.money or 0) }, "^")
end

function Bank.Scan()
    local b = Bank.Data()
    if not b then return end
    local now, me = ns.Now(), ns.MyRosterName()
    local n = Bank.NumTabs()
    if n == 0 then return end
    b.numTabs = n
    for tab = n + 1, 8 do b.tabs[tab] = nil end
    for tab = 1, n do
        local name, icon, viewable = Bank.TabInfo(tab)
        if viewable and loaded[tab] then
            local parts = {}
            for slot = 1, SLOTS do
                local okl, link = pcall(GetGuildBankItemLink, tab, slot)
                link = okl and ns.Safe(link)
                local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
                if id then
                    local oki, _, count = pcall(GetGuildBankItemInfo, tab, slot)
                    count = oki and tonumber(ns.Safe(count))
                    if count and count > 0 then parts[#parts + 1] = slot .. ":" .. id .. ":" .. count end
                end
            end
            local slots = table.concat(parts, ",")
            local old = b.tabs[tab]
            local public = Bank.IsPublic(tab)
            if not old or old.slots ~= slots or old.name ~= name or (public and now - (old.sent or 0) > REBROADCAST) then
                local t = { name = name or ("Onglet " .. tab), icon = tostring(icon or ""), slots = slots,
                    ts = math.max(now, ((old and old.ts) or 0) + 1), by = me, sent = now, private = not public }
                b.tabs[tab] = t
                if public then ns.Send("B", SerializeTab(tab, t, n), "GUILD") end
            else
                old.private = not public
            end
        end
    end
    local okm, money = pcall(GetGuildBankMoney)
    money = okm and tonumber(ns.Safe(money))
    if money and (money ~= b.money or now - (b.moneyTs or 0) > REBROADCAST) then
        b.money, b.moneyTs, b.moneyBy = money, math.max(now, (b.moneyTs or 0) + 1), me
        ns.Send("B", SerializeMoney(b), "GUILD")
    end
    ns.RefreshUI()
end

-- Toute erreur de lecture est attrapée : la banque du jeu continue de fonctionner,
-- l'erreur est affichée une fois et gardée pour « /cinis debug »
local function Guard(name, fn)
    return function(...)
        local ok, err = pcall(fn, ...)
        if not ok then
            Bank.lastError = name .. " : " .. tostring(err)
            if not Bank.warned then
                Bank.warned = true
                ns.Print("Banque de guilde, lecture impossible (" .. name .. ") : " .. tostring(err))
            end
        end
    end
end
for _, name in ipairs({ "OnOpened", "OnClosed", "OnSlotsChanged", "OnTabsUpdated", "QueryNext", "Scan" }) do
    Bank[name] = Guard(name, Bank[name])
end

---------------------------------------------------------------------------
-- Synchro
---------------------------------------------------------------------------
function Bank.Receive(payload)
    local f = ns.Split(payload, "^")
    if f[1] ~= "1" or #f < 8 then return false end
    local tab, ts, by, numTabs = tonumber(f[2]), tonumber(f[3]) or 0, f[4], tonumber(f[5]) or 0
    if not tab or tab < 0 or tab > 8 then return false end
    if f[8] ~= "" and not f[8]:find("^[%d:,]+$") then return false end
    local b = Bank.Data()
    if not b then return false end
    if tab == 0 then
        if ts <= (b.moneyTs or 0) then return false end
        b.money, b.moneyTs, b.moneyBy = tonumber(f[8]) or 0, ts, by
    else
        local set = Bank.Policy()
        if set and not set[tab] then return false end -- onglet réservé : ignoré
        local old = b.tabs[tab]
        if old and (old.ts or 0) >= ts then return false end
        b.tabs[tab] = { name = f[6], icon = f[7], slots = f[8], ts = ts, by = by, sent = ns.Now(), rx = ns.Now() }
    end
    -- un expéditeur en retard ne doit pas faire disparaître des onglets
    if numTabs > 0 and ts >= (b.numTabsTs or 0) then
        b.numTabs, b.numTabsTs = numTabs, ts
        for t = numTabs + 1, 8 do b.tabs[t] = nil end
    end
    return true
end

-- Empreinte de synchro : ce qui est partagé avec la guilde (onglets publics, or, liste des onglets)
function Bank.AddFingerprint(add)
    local b = Bank.Data()
    if not b then return end
    if b.policy then add(b.policy.ts, 11) end
    for n, t in pairs(b.tabs) do
        if not t.private and Bank.IsPublic(n) then add(t.ts, 11) end
    end
    add(b.moneyTs, 13)
end

function Bank.SendAll(target, since)
    local b = Bank.Data()
    if not b then return end
    if b.policy and (b.policy.ts or 0) > since then ns.Send("V", SerializePolicy(b.policy), "WHISPER", target) end
    for n, t in pairs(b.tabs) do
        if (t.rx or t.ts or 0) > since and not t.private and Bank.IsPublic(n) then
            ns.Send("B", SerializeTab(n, t, b.numTabs), "WHISPER", target, true)
        end
    end
    if (b.moneyTs or 0) > since then ns.Send("B", SerializeMoney(b), "WHISPER", target) end
end

---------------------------------------------------------------------------
-- Lecture de la capture
---------------------------------------------------------------------------
-- Emplacements d'un onglet : { [slot] = { item, count } }
function Bank.Slots(tab)
    local b = Bank.Data()
    local t = b and b.tabs[tab]
    local out = {}
    if not t then return out end
    for slot, item, count in (t.slots or ""):gmatch("(%d+):(%d+):(%d+)") do
        out[tonumber(slot)] = { item = tonumber(item), count = tonumber(count) }
    end
    return out
end

-- Total par objet sur tous les onglets : { {item, count, tabs = "Onglet 1, Onglet 3"} }
function Bank.Totals()
    local b = Bank.Data()
    local totals, order = {}, {}
    if not b then return order end
    for n = 1, 8 do
        local t = b.tabs[n]
        if t then
            for _, s in pairs(Bank.Slots(n)) do
                local e = totals[s.item]
                if not e then
                    e = { item = s.item, count = 0, tabSet = {}, tabList = {} }
                    totals[s.item] = e
                    order[#order + 1] = e
                end
                e.count = e.count + s.count
                if not e.tabSet[n] then
                    e.tabSet[n] = true
                    e.tabList[#e.tabList + 1] = t.name
                end
            end
        end
    end
    for _, e in ipairs(order) do e.tabs = table.concat(e.tabList, ", ") end
    return order
end
