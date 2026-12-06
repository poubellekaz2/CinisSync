-- CinisSync - Composants « from scratch » d'une recette
-- Ex. : Sac en soie -> 3 Rouleaux d'étoffe de soie -> 12 Étoffes de soie (+ fil).
-- Les composants qu'un membre de la guilde sait fabriquer sont décomposés jusqu'aux matières de base.
local ADDON, ns = ...

local Mats = {}
ns.Mats = Mats

local cache = {}      -- [recipeID] = { item, outMin, reagents = { {item, qty} } }
local requested = {}  -- [recipeID] = GetTime() de la dernière demande à un artisan

local function Parse(s)
    if type(s) ~= "table" then return nil end
    local out = { item = tonumber(s.outputItemID) or 0, outMin = math.max(1, tonumber(s.quantityMin) or 1), reagents = {} }
    local basic = Enum and Enum.CraftingReagentType and Enum.CraftingReagentType.Basic
    for _, slot in ipairs(s.reagentSlotSchematics or {}) do
        local r = slot.reagents and slot.reagents[1]
        local isBasic = slot.required or (basic ~= nil and slot.reagentType == basic)
        if isBasic and r and r.itemID and (tonumber(slot.quantityRequired) or 0) > 0 then
            out.reagents[#out.reagents + 1] = { item = r.itemID, qty = tonumber(slot.quantityRequired) }
        end
    end
    if #out.reagents == 0 then return nil end
    return out
end

-- Format partagé : "objet^qtéMin^objet:qté,objet:qté"
function Mats.Encode(s)
    local parts = {}
    for _, r in ipairs(s.reagents) do parts[#parts + 1] = r.item .. ":" .. r.qty end
    return table.concat({ s.item or 0, s.outMin or 1, table.concat(parts, ",") }, "^")
end

function Mats.Decode(str)
    local f = ns.Split(str or "", "^")
    if #f < 3 then return nil end
    local s = { item = tonumber(f[1]) or 0, outMin = math.max(1, tonumber(f[2]) or 1), reagents = {} }
    for item, qty in f[3]:gmatch("(%d+):(%d+)") do
        s.reagents[#s.reagents + 1] = { item = tonumber(item), qty = tonumber(qty) }
    end
    if #s.reagents == 0 then return nil end
    return s
end

-- Mémorise un schéma lu dans la fenêtre de métier
function Mats.Remember(recipeID, schematic)
    local s = Parse(schematic)
    if s then cache[tonumber(recipeID)] = s end
end

function Mats.Schematic(recipeID)
    recipeID = tonumber(recipeID)
    if not recipeID or recipeID == 0 then return nil end
    if cache[recipeID] then return cache[recipeID] end
    local s
    if C_TradeSkillUI and C_TradeSkillUI.GetRecipeSchematic then
        local ok, raw = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
        if ok then s = Parse(raw) end
    end
    if not s and ns.db.schem and ns.db.schem[recipeID] then s = Mats.Decode(ns.db.schem[recipeID]) end
    if s then cache[recipeID] = s end
    return s
end

-- Le client ne connaît pas la recette : on la demande à un artisan connecté qui l'a
function Mats.Request(recipeID)
    recipeID = tonumber(recipeID)
    if not recipeID or (requested[recipeID] and GetTime() - requested[recipeID] < 20) then return end
    requested[recipeID] = GetTime()
    local e = ns.GetRecipeIndex().byID[recipeID]
    if not e then return end
    -- deux artisans à la fois : si l'un n'a pas encore ouvert son métier, l'autre répond
    local asked = 0
    for guid in pairs(e.crafters) do
        local m = ns.rosterByGUID[guid]
        if m and m.online and guid ~= ns.MyGUID() then
            ns.Send("D", tostring(recipeID), "WHISPER", m.name)
            asked = asked + 1
            if asked >= 2 then return end
        end
    end
end

-- Réponse à une demande « D » : j'ai la recette, j'envoie son schéma
function Mats.Answer(recipeID, to)
    local s = Mats.Schematic(recipeID)
    if s then ns.Send("E", recipeID .. "^" .. Mats.Encode(s), "WHISPER", to) end
end

function Mats.Receive(payload)
    local id, rest = payload:match("^(%d+)%^(.+)$")
    id = tonumber(id)
    if not id or not Mats.Decode(rest) then return false end
    ns.db.schem = ns.db.schem or {}
    ns.db.schem[id] = rest
    cache[id] = nil
    return true
end

-- Composants de base pour fabriquer qty fois l'objet de la recette.
-- Renvoie raw = { {item, qty} }, steps = { {item, qty, crafts, depth} }, complete (bool)
-- ou nil si la recette elle-même est inconnue pour l'instant.
function Mats.FromScratch(recipeID, qty)
    local top = Mats.Schematic(recipeID)
    if not top then Mats.Request(recipeID); return nil end
    local idx = ns.GetRecipeIndex()
    local raw, order, steps, complete = {}, {}, {}, true
    local function addRaw(item, n)
        if not raw[item] then raw[item] = 0; order[#order + 1] = item end
        raw[item] = raw[item] + n
    end
    local seen = { [tonumber(recipeID)] = true }
    local function expand(s, crafts, depth)
        for _, r in ipairs(s.reagents) do
            local need = r.qty * crafts
            local prod = idx.byItem[r.item]
            local ps = prod and not seen[prod.id] and depth < 6 and Mats.Schematic(prod.id)
            if ps then
                local n = math.ceil(need / ps.outMin)
                steps[#steps + 1] = { item = r.item, qty = need, crafts = n, depth = depth }
                seen[prod.id] = true
                expand(ps, n, depth + 1)
                seen[prod.id] = nil
            else
                if prod and not seen[prod.id] then complete = false; Mats.Request(prod.id) end
                addRaw(r.item, need)
            end
        end
    end
    expand(top, math.ceil((qty or 1) / top.outMin), 0)
    local list = {}
    for _, item in ipairs(order) do list[#list + 1] = { item = item, qty = raw[item] } end
    return list, steps, complete
end

-- Ce que j'ai (sacs + banque perso + banque de bataillon si le client la connaît)
function Mats.MyCount(item)
    local f = (C_Item and C_Item.GetItemCount) or _G.GetItemCount
    if not f then return 0 end
    local ok, n = pcall(f, item, true, false, true, true)
    n = ok and ns.Safe(n)
    return tonumber(n) or 0
end

-- Ce que contient la banque de guilde (dernière capture) : { [item] = nombre }
function Mats.GuildBankCounts()
    local out = {}
    if not (ns.Bank and ns.Bank.Totals) then return out end
    for _, e in ipairs(ns.Bank.Totals()) do out[e.item] = (out[e.item] or 0) + e.count end
    return out
end

-- Texte prêt à afficher (une ligne par matière de base)
-- 4e valeur : la liste détaillée { item, qty, mine, gb } pour les colonnes « Moi » / « GB »
function Mats.Lines(recipeID, qty)
    local list, steps, complete = Mats.FromScratch(recipeID, qty)
    if not list then return nil end
    local lines, gb = {}, Mats.GuildBankCounts()
    for _, r in ipairs(list) do
        local icon = ns.ItemIcon(r.item)
        r.mine, r.gb = Mats.MyCount(r.item), gb[r.item] or 0
        local have = {}
        if r.mine > 0 then have[#have + 1] = "|cff33ff33moi " .. r.mine .. "|r" end
        if r.gb > 0 then have[#have + 1] = "|cff66bbffGB " .. r.gb .. "|r" end
        lines[#lines + 1] = string.format("%s|cffffffff%d x|r %s%s", icon and ("|T" .. icon .. ":14|t ") or "",
            r.qty, ns.ItemName(r.item) or ("objet #" .. r.item), #have > 0 and ("  " .. table.concat(have, " ")) or "")
    end
    local via = {}
    for _, st in ipairs(steps) do
        via[#via + 1] = string.format("%d %s", st.qty, ns.ItemName(st.item) or ("#" .. st.item))
    end
    return lines, via, complete, list
end
