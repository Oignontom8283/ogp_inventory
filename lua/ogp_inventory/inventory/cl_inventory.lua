-- The inventory on the client: the description the server sends, and the requests that can be made. This is all a display needs, whichever
-- it is (the one that comes with the addon or another): see display/.
--
-- NOTHING WAITS FOR THE SERVER. A move, a sort, a weapon put on the bar or taken off, ammunition equipped or put away: the client does it at
-- once on its copy, and sends the request with a number. When the server answers (its description says the last request it dealt with), the
-- moves it settled are forgotten, and the ones still waiting are shown again on top of what the server says. If the server refused a move, it
-- goes back by itself with a message. A display reads GetState() and never needs to know.
--
--   local state = OGP.Inventory.Client.GetState()
--     state.items       { { id, slot, name, model, class, category, count, weight, stack, max, actions = { { id, label }... } }, ... }
--     state.cells       how many cells the grid has
--     state.categories  { { id, name }, ... }, in the order to show them
--     state.limits      { slots, weight, stack, item_weight, categories = { id = n } }   (0: no limit)
--     state.usage       { slots, weight, categories = { id = n } }
--     state.ammo        the ammunition carried in the game: { { name, count, model }, ... }
--     state.weapons     the weapons carried, read from the game on this client (the slot and the name of a weapon are only right here: DarkRP
--                       defines them on the client): { { class, name, model, slot, slotPos }, ... }
--   OGP.Inventory.Client.Move(from, to, count)   .Sort()   .UseSlot(slot, action, count)   .UnequipAmmo(name, count, slot)
--   OGP.Inventory.Client.StoreWeapon(class, slot)   .Take(ent)   .Ask()
--
-- The hook "OGPInventory.Updated"(state) runs each time the description changes (a request made, or an answer of the server);
-- "OGPInventory.Message"(ok, text) when the server says something (a refusal, what was picked up).

local Inventory = OGP.Inventory
Inventory.Client = Inventory.Client or {}
local Client = Inventory.Client
local Grid = Inventory.Grid

local OP_TAKE, OP_USE, OP_AMMO_OUT, OP_WEAPON_OUT, OP_MOVE, OP_SORT = 1, 2, 3, 4, 5, 6
local EXPIRES = 4 -- seconds after which a request that has not been answered stops being shown (the server may have dropped it)
local MAX_PLACED = 10

local function blank()
    return {
        items = {}, categories = {}, limits = { slots = 0, weight = 0, stack = 0, item_weight = 0, categories = {} },
        usage = { slots = 0, weight = 0, categories = {} }, ammo = {}, weapons = {}, cells = 0, ack = 0,
    }
end

local function deepCopy(value)
    if type(value) ~= "table" then return value end
    local copy = {}
    for k, v in pairs(value) do copy[k] = deepCopy(v) end
    return copy
end

local server = blank()   -- what the server said last
local state = blank()    -- what is shown: that, with the requests that wait on top
local pending = {}       -- { seq, apply = function(state), at }
local seq = 0

function Client.GetState() return state end

-- Where the list of weapons carried comes from (the game, on this client). An addon whose weapons are not the player's own, or a test, can
-- give another: a function returning { { class, name, model, slot, slotPos }, ... }.
Client.WeaponSource = nil

-- What a request does to the copy, at once ---------------------------------------------------------------------------------------------------

local function categoryIds()
    local ids = {}
    for i, category in ipairs(state.categories) do ids[i] = category.id end
    return ids
end

local function takeFrom(items, slot, count)
    local item, index = Grid.At(items, slot)
    if not item then return nil end
    count = math.min(item.count, count)
    if count >= item.count then table.remove(items, index) else item.count = item.count - count end
    return item, count
end

local function addToGrid(view, template, slot)
    -- joins a stack of the same kind that has room, else takes the cell aimed at or the first free one
    for _, item in ipairs(view.items) do
        if item.stack ~= nil and item.stack == template.stack and item.count + template.count <= item.max then
            item.count = item.count + template.count
            return
        end
    end
    if not slot or slot < 1 or Grid.At(view.items, slot) then slot = Grid.FirstFree(view.items, view.cells + 1) end
    template.slot = slot
    view.items[#view.items + 1] = template
end

local function reserveOf(view, name)
    for _, ammo in ipairs(view.ammo) do
        if ammo.name == name then return ammo end
    end
end

local function weaponIndex(view, class)
    for index, weapon in ipairs(view.weapons) do
        if weapon.class == class then return index end
    end
end

-- The weapons the player carries, as the game says on this client. The server does not send them: a weapon's slot (SWEP.Slot) and its name are
-- defined on the client by some addons (DarkRP's), and the list must be right the moment a weapon is given, whoever gives it.
local function liveWeapons()
    local ply = LocalPlayer and LocalPlayer()
    if not ply or not IsValid(ply) then return nil end
    local list = {}
    for _, weapon in pairs(ply:GetWeapons()) do -- pairs: the table is not always a proper sequence
        if IsValid(weapon) then
            local class = weapon:GetClass()
            local printName = weapon.GetPrintName and weapon:GetPrintName() or class
            local model = type(weapon.WorldModel) == "string" and weapon.WorldModel ~= "" and weapon.WorldModel or (weapon:GetModel() or "")
            list[#list + 1] = {
                class = class, name = (language and language.GetPhrase and language.GetPhrase(printName)) or printName, model = model,
                slot = weapon.GetSlot and weapon:GetSlot() or 0, slotPos = weapon.GetSlotPos and weapon:GetSlotPos() or 0,
            }
        end
    end
    return list
end

local PREDICT = {}

function PREDICT.move(view, op)
    Grid.Move(view.items, op.from, op.to, op.count, { cells = view.cells, newId = function() return "~" .. op.seq end })
end

function PREDICT.sort(view)
    local ids = {}
    for i, category in ipairs(view.categories) do ids[i] = category.id end
    Grid.Sort(view.items, ids)
end

function PREDICT.use(view, op)
    local item = Grid.At(view.items, op.slot)
    if not item then return end
    if op.action == "place" then
        takeFrom(view.items, op.slot, math.min(op.count, MAX_PLACED))
    elseif op.action == "equip" and item.category == "weapons" then
        if weaponIndex(view, item.class) then return end
        takeFrom(view.items, op.slot, 1)
        view.weapons[#view.weapons + 1] = {
            class = item.class, name = item.name, model = item.model, slot = item.weaponSlot or 0, slotPos = item.weaponSlotPos or 0,
        }
    elseif op.action == "equip" and item.category == "ammo" then
        local _, count = takeFrom(view.items, op.slot, op.count)
        local reserve = reserveOf(view, item.class)
        if reserve then reserve.count = reserve.count + count else view.ammo[#view.ammo + 1] = { name = item.class, count = count, model = item.model } end
    end
end

function PREDICT.ammoOut(view, op)
    local reserve = reserveOf(view, op.name)
    if not reserve then return end
    local count = math.min(reserve.count, op.count)
    reserve.count = reserve.count - count
    if reserve.count <= 0 then
        for index, ammo in ipairs(view.ammo) do
            if ammo == reserve then table.remove(view.ammo, index) break end
        end
    end
    local template = {
        id = "~" .. op.seq, name = op.name .. " ammunition", model = reserve.model, class = op.name, category = "ammo", count = count, weight = 0,
        stack = "ammo:" .. op.name, max = view.limits.stack > 0 and view.limits.stack or 1e9, actions = { { id = "equip", label = "Equip" } },
    }
    -- an ammunition stack of the inventory has the stack key the server gave it: use it when there is one
    for _, item in ipairs(view.items) do
        if item.category == "ammo" and item.class == op.name then template.stack, template.max = item.stack, item.max break end
    end
    addToGrid(view, template, op.slot)
end

function PREDICT.weaponOut(view, op)
    local index = weaponIndex(view, op.class)
    if not index then return end
    local weapon = table.remove(view.weapons, index)
    addToGrid(view, {
        id = "~" .. op.seq, name = weapon.name, model = weapon.model, class = weapon.class, category = "weapons", count = 1, weight = 0,
        stack = "weapon:" .. weapon.class .. ":" .. op.seq, max = 1, weaponSlot = weapon.slot, weaponSlotPos = weapon.slotPos,
        actions = { { id = "place", label = "Place" }, { id = "equip", label = "Equip" } },
    }, op.slot)
end

-- What is shown: the server's description with the requests that wait done on top of it.
local function rebuild()
    state = deepCopy(server)
    state.weapons = (Client.WeaponSource or liveWeapons)() or state.weapons
    for _, op in ipairs(pending) do
        local predict = PREDICT[op.kind]
        if predict then pcall(predict, state, op) end
    end
end

local function changed()
    rebuild()
    hook.Run("OGPInventory.Updated", state)
end

-- Requests -------------------------------------------------------------------------------------------------------------------------------------------

-- Does a request on the copy at once and sends it. `write` puts its parameters on the network message.
local function request(kind, op, write)
    seq = seq + 1
    op.seq, op.kind, op.at = seq, kind, SysTime()
    if PREDICT[kind] then
        pending[#pending + 1] = op
        changed()
    else
        pending[#pending + 1] = { seq = seq, kind = "wait", at = op.at } -- nothing to show, but it is waited for
    end
    net.Start("ogp_inv_do")
    net.WriteUInt(op.code, 4)
    net.WriteUInt(seq, 32)
    if write then write() end
    net.SendToServer()
end

local function clampCount(count, default) return math.max(1, math.floor(tonumber(count) or default)) end

-- The count as it goes on the network (16 bits): 0 means all of it, for a stack bigger than that.
local function wire(count, total)
    if count > 65535 or (total and count >= total) then return 0 end
    return count
end

-- Picks up an object of the world.
function Client.Take(ent)
    if not IsValid(ent) then return end
    request("take", { code = OP_TAKE }, function() net.WriteUInt(ent:EntIndex(), 16) end)
end

-- Moves (some of) what is in a cell to another cell: an empty one, a stack of the same kind, or a swap.
function Client.Move(from, to, count)
    if from == to then return end
    local item = Grid.At(state.items, from)
    local total = item and item.count or 1
    count = math.min(clampCount(count, total), total)
    request("move", { code = OP_MOVE, from = from, to = to, count = count }, function()
        net.WriteUInt(from, 16)
        net.WriteUInt(to, 16)
        net.WriteUInt(wire(count, total), 16)
    end)
end

-- Puts everything in order, by category.
function Client.Sort()
    request("sort", { code = OP_SORT })
end

-- Does an action of the item in a cell: "place" (in the world), "equip", or one the item lists.
function Client.UseSlot(slot, action, count)
    count = clampCount(count, 1)
    request("use", { code = OP_USE, slot = slot, action = action, count = count }, function()
        net.WriteUInt(slot, 16)
        net.WriteString(action)
        net.WriteUInt(wire(count), 16)
    end)
end

-- Puts ammunition carried in the game in the inventory, in a cell if one is aimed at.
function Client.UnequipAmmo(name, count, slot)
    count = clampCount(count, 2 ^ 31)
    request("ammoOut", { code = OP_AMMO_OUT, name = name, count = count, slot = slot }, function()
        net.WriteString(name)
        net.WriteUInt(wire(count), 16)
        net.WriteUInt(slot or 0, 16)
    end)
end

-- Puts a weapon carried in the inventory, in a cell if one is aimed at.
function Client.StoreWeapon(class, slot)
    request("weaponOut", { code = OP_WEAPON_OUT, class = class, slot = slot }, function()
        net.WriteString(class)
        net.WriteUInt(slot or 0, 16)
    end)
end

-- Asks for the description again (the ammunition and the weapons change without the inventory knowing).
local nextAsk = 0
function Client.Ask()
    if SysTime() < nextAsk then return end
    nextAsk = SysTime() + 0.5
    net.Start("ogp_inv_ask")
    net.SendToServer()
end

-- What the server says -----------------------------------------------------------------------------------------------------------------------------

local function readBlob()
    if net.ReadBool() then
        local length = net.ReadUInt(16)
        return util.Decompress(net.ReadData(length))
    end
    return net.ReadString()
end

-- The description the server sent (a table): it replaces what was known, and the requests it has not dealt with yet are shown on top again.
function Client.Receive(received)
    if type(received) ~= "table" then return end
    local fresh = blank()
    for key in pairs(fresh) do
        if received[key] ~= nil then server[key] = received[key] else server[key] = fresh[key] end
    end
    -- what the server has dealt with is settled
    local waiting = {}
    for _, op in ipairs(pending) do
        if op.seq > server.ack then waiting[#waiting + 1] = op end
    end
    pending = waiting
    changed()
end

net.Receive("ogp_inv_state", function()
    Client.Receive(util.JSONToTable(readBlob() or ""))
end)

-- What the player carries changes without the inventory being told (the spawn menu, a job, an admin giving everything, a weapon dropped): the
-- list is read again when it is not what it was. Nothing goes on the network for that.
function Client.Refresh() changed() end

local carriedSignature, nextCarriedCheck = "", 0
local function carriedChecked()
    local now = SysTime()
    if now < nextCarriedCheck then return end
    nextCarriedCheck = now + 0.25
    local ply = LocalPlayer and LocalPlayer()
    if not ply or not IsValid(ply) then return end
    local classes = {}
    for _, weapon in pairs(ply:GetWeapons()) do
        if IsValid(weapon) then classes[#classes + 1] = weapon:GetClass() end
    end
    table.sort(classes)
    local signature = table.concat(classes, ",")
    if signature ~= carriedSignature then
        carriedSignature = signature
        changed()
    end
end

-- A request that nobody answers (the server dropped it) stops being shown after a while: the view goes back to what the server says.
hook.Add("Think", "OGPInventory.Client", function()
    carriedChecked()
    if #pending == 0 then return end
    local now, kept = SysTime(), {}
    for _, op in ipairs(pending) do
        if now - op.at < EXPIRES then kept[#kept + 1] = op end
    end
    if #kept ~= #pending then
        pending = kept
        changed()
    end
end)

net.Receive("ogp_inv_result", function()
    local ok, text = net.ReadBool(), net.ReadString()
    notification.AddLegacy(text, ok and NOTIFY_GENERIC or NOTIFY_ERROR, 3)
    surface.PlaySound(ok and "buttons/button14.wav" or "buttons/button10.wav")
    hook.Run("OGPInventory.Message", ok, text)
end)
