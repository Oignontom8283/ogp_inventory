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
--     state.container   the chest that is open, or nil: { id, name, subtitle, model, locked, cells, items = { same as state.items } }
--     state.weapons     the weapons carried, read from the game on this client (the slot and the name of a weapon are only right here: DarkRP
--                       defines them on the client): { { class, name, model, slot, slotPos }, ... }
--   OGP.Inventory.Client.Move(from, to, count)   .Sort()   .UseSlot(slot, action, count)   .UnequipAmmo(name, count, slot)
--   OGP.Inventory.Client.StoreWeapon(class, slot)   .Take(ent)   .Ask()
--   OGP.Inventory.Client.MoveBetween(fromSide, from, toSide, to, count)    a side is "inv" or "ctr" (the chest); .CloseContainer()
--
-- The hook "OGPInventory.Updated"(state) runs each time the description changes (a request made, or an answer of the server);
-- "OGPInventory.Message"(ok, text) when the server says something (a refusal, what was picked up).

local Inventory = OGP.Inventory
Inventory.Client = Inventory.Client or {}
local Client = Inventory.Client
local Grid = Inventory.Grid

local OP_TAKE, OP_USE, OP_AMMO_OUT, OP_WEAPON_OUT, OP_MOVE, OP_SORT, OP_CMOVE, OP_CLOSE = 1, 2, 3, 4, 5, 6, 7, 8
local LINGER = 2 -- seconds a weapon that moved between the hot bar and the inventory is shown where it went, while the game catches up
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
local lingering = {}     -- what the server has settled about a weapon, kept shown until the game says the same (the weapons are the game's, one tick behind)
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

-- Puts a stack in a list of items as the server does (Inventory.Add): it joins the stacks of the same kind that have room, and the rest
-- makes new stacks, the first in the cell aimed at if it is free, else in the first free one.
local function addStack(items, cells, template, slot)
    local remaining = template.count
    if template.stack ~= nil then
        for _, item in ipairs(items) do
            if remaining <= 0 then break end
            if item.stack == template.stack and item.count < item.max then
                local put = math.min(item.max - item.count, remaining)
                item.count = item.count + put
                remaining = remaining - put
            end
        end
    end
    local first = true
    while remaining > 0 do
        local count = math.min(template.max or remaining, remaining)
        if not (first and slot and slot >= 1 and slot <= cells and not Grid.At(items, slot)) then slot = Grid.FirstFree(items, cells) end
        if not slot then break end -- no free cell: the rest is not shown anywhere (the server will say)
        local stack = deepCopy(template)
        stack.count = count
        stack.slot = slot
        items[#items + 1] = stack
        remaining = remaining - count
        first, slot = false, nil
    end
    return remaining -- what did not fit
end

local function addToGrid(view, template, slot)
    addStack(view.items, view.cells, template, slot)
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
-- The names of the weapons seen in the hands of the player, by class: an item that is a weapon is shown with it.
Client.KnownNames = Client.KnownNames or {}

local function liveWeapons()
    local ply = LocalPlayer and LocalPlayer()
    if not ply or not IsValid(ply) then return nil end
    local list = {}
    for _, weapon in pairs(ply:GetWeapons()) do -- pairs: the table is not always a proper sequence
        if IsValid(weapon) then
            local class = weapon:GetClass()
            local printName = weapon.GetPrintName and weapon:GetPrintName() or class
            local model = type(weapon.WorldModel) == "string" and weapon.WorldModel ~= "" and weapon.WorldModel or (weapon:GetModel() or "")
            local name = (language and language.GetPhrase and language.GetPhrase(printName)) or printName
            Client.KnownNames[class] = name
            list[#list + 1] = {
                class = class, name = name, model = model,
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

-- A move between the inventory and the chest, or inside the chest.
function PREDICT.cmove(view, op)
    local container = view.container
    local function listOf(side) if side == "ctr" then return container and container.items, container and container.cells end return view.items, view.cells end
    local src, srcCells = listOf(op.fromSide)
    local dst, dstCells = listOf(op.toSide)
    if not src or not dst then return end
    if op.fromSide == op.toSide then
        Grid.Move(src, op.from, op.to or op.from, op.count, { cells = srcCells, newId = function() return "~" .. op.seq end })
        return
    end
    local item = Grid.At(src, op.from)
    if not item then return end
    local template = deepCopy(item)
    local _, count = takeFrom(src, op.from, op.count)
    template.count = count
    addStack(dst, dstCells, template, op.to)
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
    local max = Client.AmmoStack(view, op.name)
    if max then count = math.min(count, max) end -- one stack, as the server does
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

-- A weapon that has just moved between the hot bar and the inventory: the server has settled it, the game's list of weapons has not caught up
-- yet (a weapon given or taken shows a tick later on the client). Until it does, the weapon stays where the player put it: it does not vanish
-- and come back.
local function lingerOf(op)
    if op.kind == "use" and op.weapon then return { kind = "in", weapon = op.weapon, till = SysTime() + LINGER } end
    if op.kind == "weaponOut" and op.class then return { kind = "out", class = op.class, till = SysTime() + LINGER } end
end

-- Pending requests that the server has dealt with: gone from the list, and their weapon moves are kept a moment.
local function settle(ack)
    local waiting = {}
    for _, op in ipairs(pending) do
        if op.seq > ack then
            waiting[#waiting + 1] = op
        else
            local linger = lingerOf(op)
            if linger then lingering[#lingering + 1] = linger end
        end
    end
    pending = waiting
end

-- What is shown: the server's description with the requests that wait done on top of it.
local function rebuild()
    state = deepCopy(server)
    state.weapons = (Client.WeaponSource or liveWeapons)() or state.weapons
    -- what the game now says about a weapon that moved: the wait is over
    local now, kept = SysTime(), {}
    for _, linger in ipairs(lingering) do
        local class = linger.class or linger.weapon.class
        local carried = weaponIndex(state, class) ~= nil
        local done = (linger.kind == "in" and carried) or (linger.kind == "out" and not carried)
        if not done and now < linger.till then kept[#kept + 1] = linger end
    end
    lingering = kept
    for _, linger in ipairs(lingering) do
        local index = weaponIndex(state, linger.class or linger.weapon.class)
        if linger.kind == "in" and not index then
            state.weapons[#state.weapons + 1] = deepCopy(linger.weapon)
        elseif linger.kind == "out" and index then
            table.remove(state.weapons, index)
        end
    end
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
    local op = { code = OP_USE, slot = slot, action = action, count = count }
    local item = Grid.At(state.items, slot)
    if action == "equip" and item and item.category == "weapons" then
        op.weapon = { class = item.class, name = item.name, model = item.model, slot = item.weaponSlot or 0, slotPos = item.weaponSlotPos or 0 }
    end
    request("use", op, function()
        net.WriteUInt(slot, 16)
        net.WriteString(action)
        net.WriteUInt(wire(count), 16)
    end)
end

-- The biggest stack of a kind of ammunition (nil: no limit): the one of a stack of it in the inventory, else the server's limit.
function Client.AmmoStack(view, name)
    view = view or state
    for _, item in ipairs(view.items) do
        if item.category == "ammo" and item.class == name and tonumber(item.max) then return tonumber(item.max) end
    end
    if (view.limits.stack or 0) > 0 then return view.limits.stack end
    return nil
end

-- Puts ammunition carried in the game in the inventory (one stack at most), in a cell if one is aimed at.
function Client.UnequipAmmo(name, count, slot)
    count = clampCount(count, 2 ^ 31)
    local max = Client.AmmoStack(state, name)
    if max then count = math.min(count, max) end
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

-- Moves (some of) what is in a cell of one inventory to the other, or inside the chest. `side`: "inv" or "ctr". `to` nil: wherever there is room.
-- A refusal the client knows of without asking (the chest takes nothing, or not that): said once, not sent.
local lastRefusal, lastRefusalAt = nil, 0
local function refuse(text)
    local now = SysTime()
    if text == lastRefusal and now - lastRefusalAt < 1 then return end -- a sweep over many cells: once
    lastRefusal, lastRefusalAt = text, now
    if notification and notification.AddLegacy then notification.AddLegacy(text, NOTIFY_ERROR, 3) end
    if surface and surface.PlaySound then surface.PlaySound("buttons/button10.wav") end
    hook.Run("OGPInventory.Message", false, text)
end

-- Says that something cannot be done (a message, a sound), once even when asked many times in a row.
Client.Refuse = refuse

function Client.MoveBetween(fromSide, from, toSide, to, count)
    if fromSide == "inv" and toSide == "inv" then return Client.Move(from, to, count) end
    if not state.container or (fromSide ~= "inv" and fromSide ~= "ctr") or (toSide ~= "inv" and toSide ~= "ctr") then return end
    if fromSide == toSide and from == to then return end
    local item = Grid.At(fromSide == "ctr" and state.container.items or state.items, from)
    if toSide == "ctr" and fromSide ~= "ctr" then
        if state.container.noInput then return refuse("nothing can be put in there") end
        if item and state.container.categories and not state.container.categories[item.category] then return refuse("that cannot go in there") end
        if item and item.container then return refuse("a container does not go in a container") end
    end
    local total = item and item.count or 1
    count = math.min(clampCount(count, total), total)
    request("cmove", { code = OP_CMOVE, fromSide = fromSide, from = from, toSide = toSide, to = to, count = count }, function()
        net.WriteBool(fromSide == "ctr")
        net.WriteUInt(from, 16)
        net.WriteBool(toSide == "ctr")
        net.WriteUInt(to or 0, 16)
        net.WriteUInt(wire(count, total), 16)
    end)
end

-- The player is done with the chest (the window was closed): it is gone from the screen at once.
function Client.CloseContainer()
    if not server.container then return end
    server.container = nil
    request("close", { code = OP_CLOSE })
    changed()
    hook.Run("OGPInventory.ContainerClosed")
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
    settle(server.ack)
    changed()
end

-- The chest that is open (a table), or { closed = true }. It also says the last request dealt with, as the description does.
function Client.ReceiveContainer(received)
    if type(received) ~= "table" then return end
    local wasOpen = server.container ~= nil
    if received.closed then
        server.container = nil
    else
        local categories
        if type(received.categories) == "table" and #received.categories > 0 then
            categories = {}
            for _, id in ipairs(received.categories) do categories[id] = true end
        end
        server.container = {
            id = received.id, name = tostring(received.name or "Chest"), cells = tonumber(received.cells) or 0, items = type(received.items) == "table" and received.items or {},
            subtitle = tostring(received.subtitle or ""), model = type(received.model) == "string" and received.model or nil, locked = received.locked,
            noInput = received.noInput == true, categories = categories,
        }
        server.ack = math.max(server.ack, tonumber(received.ack) or 0)
        settle(server.ack)
    end
    changed()
    if not wasOpen and server.container then hook.Run("OGPInventory.ContainerOpened", server.container) end
    if wasOpen and not server.container then hook.Run("OGPInventory.ContainerClosed") end
end

net.Receive("ogp_inv_container", function()
    Client.ReceiveContainer(util.JSONToTable(readBlob() or ""))
end)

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
