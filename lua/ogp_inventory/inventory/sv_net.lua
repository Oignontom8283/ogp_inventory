-- What goes between the server and the client. The client never sees the data of the items (those stay on the server): it gets a short
-- description of each item, the limits, what is used, the ammunition and the weapons carried; and it asks for things (pick up, use, take the
-- ammunition out, take a weapon out). The server checks every request and does it or refuses.

local Inventory = OGP.Inventory
local Limits = Inventory.Limits

util.AddNetworkString("ogp_inv_state")  -- server to client: the description of the inventory
util.AddNetworkString("ogp_inv_do")     -- client to server: a request
util.AddNetworkString("ogp_inv_ask")    -- client to server: send the state again
util.AddNetworkString("ogp_inv_result") -- server to client: a request was refused (or a message)

local OP_TAKE, OP_USE, OP_AMMO_OUT, OP_WEAPON_OUT = 1, 2, 3, 4

-- The description -----------------------------------------------------------------------------------------------------------------------------

local function actionsOf(item)
    local handler = Inventory.GetHandler(item.handler)
    local list = {}
    if handler then
        if handler.Restore then list[#list + 1] = { id = "place", label = "Place" } end
        local ids = {}
        for id in pairs(handler.actions or {}) do ids[#ids + 1] = id end
        table.sort(ids)
        for _, id in ipairs(ids) do list[#list + 1] = { id = id, label = handler.actions[id].label } end
    end
    return list
end

-- What the client is told about the inventory of a player.
function Inventory.Snapshot(ply)
    local items = {}
    for _, item in ipairs(Inventory.Items(ply)) do
        items[#items + 1] = {
            id = item.id, name = item.name, model = item.model, category = item.category, count = item.count, weight = item.weight,
            actions = actionsOf(item),
        }
    end
    local categories = {}
    for _, id in ipairs(Inventory.Categories()) do categories[#categories + 1] = { id = id, name = Inventory.GetCategory(id).name } end

    local carried = {}
    for _, weapon in ipairs(ply:GetWeapons()) do
        carried[#carried + 1] = { class = weapon:GetClass(), name = Inventory.NiceName(weapon:GetClass(), weapon:GetModel()), model = weapon:GetModel() }
    end

    return {
        items = items, categories = categories, limits = Limits.Snapshot(Inventory.Categories()), usage = Inventory.Usage(ply),
        ammo = Inventory.Ammo.Reserve(ply), weapons = carried,
    }
end

-- The text is sent compressed when the game can: a big inventory is a long text.
local function writeBlob(text)
    if util.Compress then
        local packed = util.Compress(text)
        net.WriteBool(true)
        net.WriteUInt(#packed, 16)
        net.WriteData(packed, #packed)
    else
        net.WriteBool(false)
        net.WriteString(text)
    end
end

local function send(ply)
    if not IsValid(ply) then return end
    net.Start("ogp_inv_state")
    writeBlob(util.TableToJSON(Inventory.Snapshot(ply)))
    net.Send(ply)
end
Inventory.SendState = send

local pending = {}

hook.Add("OGPInventory.Changed", "OGPInventory.Net", function(ply)
    if pending[ply] then return end
    pending[ply] = true
    timer.Simple(0, function() -- once for any number of changes in the same moment
        pending[ply] = nil
        send(ply)
    end)
end)

OGP.Net.OnReady("ogp_inventory", function(ply) send(ply) end)

local function reply(ply, ok, message)
    if not IsValid(ply) then return end
    net.Start("ogp_inv_result")
    net.WriteBool(ok)
    net.WriteString(message)
    net.Send(ply)
end
Inventory.Reply = reply

-- The requests ----------------------------------------------------------------------------------------------------------------------------------

local RATE, BURST = 8, 16 -- requests a second, and how many at once
local buckets = {}

local function allowed(ply)
    local now = SysTime()
    local bucket = buckets[ply]
    if not bucket then bucket = { tokens = BURST, at = now }; buckets[ply] = bucket end
    bucket.tokens = math.min(BURST, bucket.tokens + (now - bucket.at) * RATE)
    bucket.at = now
    if bucket.tokens < 1 then return false end
    bucket.tokens = bucket.tokens - 1
    return true
end

net.Receive("ogp_inv_do", function(_, ply)
    if not IsValid(ply) then return end
    local op = net.ReadUInt(4)
    if not allowed(ply) then return end

    if op == OP_TAKE then
        local ent = Entity(net.ReadUInt(16))
        local item, why = Inventory.Take(ply, ent)
        reply(ply, item ~= false, item and ("Picked up " .. item.name) or why)
    elseif op == OP_USE then
        local id, action, count = net.ReadString(), net.ReadString(), net.ReadUInt(16)
        local ok, why = Inventory.Use(ply, id, action, count)
        if not ok then reply(ply, false, why) end
    elseif op == OP_AMMO_OUT then
        local name, count = net.ReadString(), net.ReadUInt(16)
        local ok, why = Inventory.UnequipAmmo(ply, name, count)
        if not ok then reply(ply, false, why) end
    elseif op == OP_WEAPON_OUT then
        local ok, why = Inventory.StoreWeapon(ply, net.ReadString())
        if not ok then reply(ply, false, why) end
    end
    -- the ammunition and the weapons carried changed too: the description is sent again
    send(ply)
end)

net.Receive("ogp_inv_ask", function(_, ply)
    if IsValid(ply) and allowed(ply) then send(ply) end
end)

hook.Add("PlayerDisconnected", "OGPInventory.Net", function(ply) buckets[ply], pending[ply] = nil, nil end)
