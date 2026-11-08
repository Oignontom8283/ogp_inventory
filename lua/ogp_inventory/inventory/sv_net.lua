-- What goes between the server and the client. The client never sees the data of the items (those stay on the server): it gets a short
-- description of each item (and the cell it is in), the limits, what is used, the ammunition and the weapons carried; and it asks for things
-- (move, pick up, use, take the ammunition out, take a weapon out, sort). The server checks every request and does it or refuses.
--
-- The client does not wait: it does a move at once on its own copy (the rules are in sh_grid.lua, the same on both sides) and sends the request
-- with a number. Each description the server sends says the number of the last request it has dealt with (`ack`), so the client knows which of
-- its moves are settled and which it must still show on top of what the server says.

local Inventory = OGP.Inventory
local Limits = Inventory.Limits

util.AddNetworkString("ogp_inv_state")  -- server to client: the description of the inventory
util.AddNetworkString("ogp_inv_do")     -- client to server: a request
util.AddNetworkString("ogp_inv_ask")    -- client to server: send the state again
util.AddNetworkString("ogp_inv_result") -- server to client: a request was refused (or a message)

local OP_TAKE, OP_USE, OP_AMMO_OUT, OP_WEAPON_OUT, OP_MOVE, OP_SORT = 1, 2, 3, 4, 5, 6

local acks = {} -- player -> the number of the last request dealt with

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
        local max = Limits.StackFor(Inventory.GetHandler(item.handler), item.class)
        items[#items + 1] = {
            id = item.id, slot = item.slot, stack = item.stack, max = max == math.huge and 1e9 or max,
            name = item.name, model = item.model, class = item.class, category = item.category, count = item.count, weight = item.weight,
            actions = actionsOf(item), weaponSlot = item.handler == "ogp_inventory.weapon" and item.data.slot or nil,
            weaponSlotPos = item.handler == "ogp_inventory.weapon" and item.data.slotPos or nil,
        }
    end
    local categories = {}
    for _, id in ipairs(Inventory.Categories()) do categories[#categories + 1] = { id = id, name = Inventory.GetCategory(id).name } end

    -- the weapons carried are not sent: the client reads them from the game (their slot and name are only right there)
    return {
        items = items, categories = categories, limits = Limits.Snapshot(Inventory.Categories()), usage = Inventory.Usage(ply),
        cells = Inventory.Cells(ply), ammo = Inventory.Ammo.Reserve(ply), ack = acks[ply] or 0,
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

local RATE, BURST = 20, 40 -- requests a second, and how many at once: moving things around is quick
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
    local op, seq = net.ReadUInt(4), net.ReadUInt(32)
    if not allowed(ply) then return end

    local ok, why = true, nil
    if op == OP_TAKE then
        local item
        item, why = Inventory.Take(ply, Entity(net.ReadUInt(16)))
        ok = item ~= false
        reply(ply, ok, item and ("Picked up " .. item.name) or why)
        why = nil
    elseif op == OP_USE then
        local slot, action, count = net.ReadUInt(16), net.ReadString(), net.ReadUInt(16)
        local item = Inventory.At(ply, slot)
        -- a count of 0 is all of the stack (a stack can be bigger than the 65535 a count holds)
        if item then ok, why = Inventory.Use(ply, item.id, action, count > 0 and count or item.count) else ok, why = false, "there is nothing in that cell" end
    elseif op == OP_AMMO_OUT then
        local name, count, slot = net.ReadString(), net.ReadUInt(16), net.ReadUInt(16)
        ok, why = Inventory.UnequipAmmo(ply, name, count > 0 and count or nil, slot > 0 and slot or nil)
    elseif op == OP_WEAPON_OUT then
        local class, slot = net.ReadString(), net.ReadUInt(16)
        ok, why = Inventory.StoreWeapon(ply, class, slot > 0 and slot or nil)
    elseif op == OP_MOVE then
        local from, to, count = net.ReadUInt(16), net.ReadUInt(16), net.ReadUInt(16)
        ok, why = Inventory.Move(ply, from, to, count > 0 and count or nil)
    elseif op == OP_SORT then
        ok, why = Inventory.Sort(ply)
    end
    if not ok and why then reply(ply, false, why) end
    acks[ply] = seq
    -- the description is sent at once, with the number of this request: the client sees it settled (or put right)
    send(ply)
end)

net.Receive("ogp_inv_ask", function(_, ply)
    if IsValid(ply) and allowed(ply) then send(ply) end
end)

hook.Add("PlayerDisconnected", "OGPInventory.Net", function(ply) buckets[ply], pending[ply], acks[ply] = nil, nil, nil end)
