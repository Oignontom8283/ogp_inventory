-- The inventory on the client: the description the server sends, and the requests that can be made. This is all a display needs, whichever
-- it is (the one that comes with the addon or another): see display/.
--
--   local state = OGP.Inventory.Client.GetState()
--     state.items       { { id, name, model, category, count, weight, actions = { { id, label }... } }, ... }
--     state.categories  { { id, name }, ... }, in the order to show them
--     state.limits      { slots, weight, stack, item_weight, categories = { id = n } }   (0: no limit)
--     state.usage       { slots, weight, categories = { id = n } }
--     state.ammo        the ammunition carried in the game: { { name, count, model }, ... }
--     state.weapons     the weapons carried: { { class, name, model }, ... }
--   OGP.Inventory.Client.Take(ent)  .Use(id, action, count)  .UnequipAmmo(name, count)  .StoreWeapon(class)  .Ask()
--
-- The hook "OGPInventory.Updated"(state) runs each time the server sends the description; "OGPInventory.Message"(ok, text) when it says
-- something (a refusal, what was picked up).

local Inventory = OGP.Inventory
Inventory.Client = Inventory.Client or {}
local Client = Inventory.Client

local function blank()
    return {
        items = {}, categories = {}, limits = { slots = 0, weight = 0, stack = 0, item_weight = 0, categories = {} },
        usage = { slots = 0, weight = 0, categories = {} }, ammo = {}, weapons = {},
    }
end
local state = blank()

function Client.GetState() return state end

local OP_TAKE, OP_USE, OP_AMMO_OUT, OP_WEAPON_OUT = 1, 2, 3, 4

local function request(op, write)
    net.Start("ogp_inv_do")
    net.WriteUInt(op, 4)
    if write then write() end
    net.SendToServer()
end

-- Picks up an object of the world.
function Client.Take(ent)
    if not IsValid(ent) then return end
    request(OP_TAKE, function() net.WriteUInt(ent:EntIndex(), 16) end)
end

-- Does an action of an item: "place", or one of the ones it lists.
function Client.Use(id, action, count)
    request(OP_USE, function()
        net.WriteString(id)
        net.WriteString(action)
        net.WriteUInt(math.max(1, math.min(65535, math.floor(count or 1))), 16)
    end)
end

-- Puts ammunition carried in the game in the inventory.
function Client.UnequipAmmo(name, count)
    request(OP_AMMO_OUT, function()
        net.WriteString(name)
        net.WriteUInt(math.max(1, math.min(65535, math.floor(count or 65535))), 16)
    end)
end

-- Puts a weapon carried in the inventory.
function Client.StoreWeapon(class)
    request(OP_WEAPON_OUT, function() net.WriteString(class) end)
end

-- Asks for the description again (the ammunition and the weapons change without the inventory knowing).
local nextAsk = 0
function Client.Ask()
    if SysTime() < nextAsk then return end
    nextAsk = SysTime() + 0.5
    net.Start("ogp_inv_ask")
    net.SendToServer()
end

local function readBlob()
    if net.ReadBool() then
        local length = net.ReadUInt(16)
        return util.Decompress(net.ReadData(length))
    end
    return net.ReadString()
end

net.Receive("ogp_inv_state", function()
    local received = util.JSONToTable(readBlob() or "")
    if type(received) ~= "table" then return end
    local fresh = blank()
    for key in pairs(fresh) do
        if received[key] ~= nil then state[key] = received[key] else state[key] = fresh[key] end
    end
    hook.Run("OGPInventory.Updated", state)
end)

net.Receive("ogp_inv_result", function()
    local ok, text = net.ReadBool(), net.ReadString()
    notification.AddLegacy(text, ok and NOTIFY_GENERIC or NOTIFY_ERROR, 3)
    surface.PlaySound(ok and "buttons/button14.wav" or "buttons/button10.wav")
    hook.Run("OGPInventory.Message", ok, text)
end)
