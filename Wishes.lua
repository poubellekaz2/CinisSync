-- CinisSync - Message d'un membre au maître de guilde et aux officiers (souhait de roster, etc.)
-- Envoyé en PRIVÉ (chuchotement addon) aux seuls membres qui peuvent voir la note d'officier :
-- les simples membres ne le reçoivent jamais. Les officiers se le transmettent entre eux.
local ADDON, ns = ...

local W = {}
ns.Wish = W

-- Moi : ai-je les droits d'officier (voir la note d'officier) ?
function ns.IsStaff()
    if ns.IsGM and ns.IsGM() then return true end
    local f = (C_GuildInfo and C_GuildInfo.CanViewOfficerNote) or _G.CanViewOfficerNote
    if f then
        local ok, v = pcall(f)
        if ok and v and not ns.IsSecret(v) then return true end
    end
    return false
end

-- Messages reçus (officiers uniquement) : g.wishes[guid du perso principal] = { name, ts, text }
function W.Store()
    local g = ns.GuildData()
    if not g then return nil end
    g.wishes = g.wishes or {}
    return g.wishes
end

-- Mon message (commun au compte)
function W.Mine()
    local a = ns.Acct()
    a.wish = a.wish or { text = "", ts = 0 }
    return a.wish
end

local function MyKey() return ns.MainGUID() or ns.MyGUID() end

local function MyMainName()
    local g = ns.GuildData()
    local key = MyKey()
    local r = g and g.members[key]
    return (r and r.name) or ns.MyRosterName()
end

local function Serialize(guid, name, ts, text)
    return table.concat({ "1", guid, (tostring(name or ""):gsub("[%^|]", "")), ts or 0, ns.Clean(text, 120) }, "^")
end

local function IsStaffRecord(guid)
    local g = ns.GuildData()
    local r = g and g.members[guid]
    return r and r.staff == true
end

-- Membres connectés qui sont officiers (d'après leur profil), hors moi
function W.StaffOnline()
    local out = {}
    for _, m in ipairs(ns.roster or {}) do
        if m.online and m.guid ~= ns.MyGUID() and IsStaffRecord(m.guid) then out[#out + 1] = m.name end
    end
    return out
end

function W.IsStaffName(name)
    local m = ns.rosterByName and ns.rosterByName[name]
    return m ~= nil and IsStaffRecord(m.guid)
end

-- Envoie mon message aux officiers connectés (ou à un seul, s'il est indiqué)
function W.SendToStaff(target)
    local w = W.Mine()
    if (w.ts or 0) == 0 or not ns.GuildData() then return end
    local payload = Serialize(MyKey(), MyMainName(), w.ts, w.text)
    if target then
        ns.Send("W", payload, "WHISPER", target)
        return
    end
    for _, name in ipairs(W.StaffOnline()) do ns.Send("W", payload, "WHISPER", name) end
    if ns.IsStaff() then W.Receive(payload) end -- un officier voit aussi le sien
end

function W.Set(text)
    local w = W.Mine()
    text = ns.Clean(text or "", 120)
    if text == w.text then return end
    w.text = text
    w.ts = math.max(ns.Now(), (w.ts or 0) + 1)
    W.SendToStaff()
    ns.RefreshUI()
end

function W.Receive(payload)
    if not ns.IsStaff() then return false end -- seuls le GM et les officiers gardent ces messages
    local f = ns.Split(payload, "^")
    if f[1] ~= "1" or #f < 5 or not f[2]:find("^Player%-") then return false end
    local store = W.Store()
    if not store then return false end
    local ts = tonumber(f[4]) or 0
    local old = store[f[2]]
    if old and (old.ts or 0) >= ts then return false end
    store[f[2]] = { name = f[3], ts = ts, text = f[5] }
    return true
end

-- Relais entre officiers (synchro complète demandée par un officier)
function W.SendAll(target)
    if not ns.IsStaff() then return end
    for guid, w in pairs(W.Store() or {}) do
        ns.Send("W", Serialize(guid, w.name, w.ts, w.text), "WHISPER", target, true)
    end
end

function W.Get(guid)
    if not ns.IsStaff() then return nil end
    local w = (W.Store() or {})[guid]
    if w and w.text ~= "" then return w end
end
