-- The grid of the inventory: every item is in a cell (`slot`, from 1), and moving things around follows the rules every game has. The same
-- functions run on the server (which decides) and on the client (which does the move at once, without waiting, and is corrected if the server
-- says otherwise): both must give the same result, so this file is shared and has no knowledge of players or of the game.
--
-- An item here is a table with at least: slot, count, stack (a text that is the same for two items that stack), max (how many fit in a slot),
-- and category.

OGP.Inventory = OGP.Inventory or {}
local Inventory = OGP.Inventory
Inventory.Grid = Inventory.Grid or {}
local Grid = Inventory.Grid

-- The item in a cell, and where it is in the list.
function Grid.At(items, slot)
    for index, item in ipairs(items) do
        if item.slot == slot then return item, index end
    end
    return nil
end

-- The first cell with nothing in it, among `cells` (nil: all are taken).
function Grid.FirstFree(items, cells)
    local used = {}
    for _, item in ipairs(items) do
        if item.slot then used[item.slot] = true end
    end
    for slot = 1, cells do
        if not used[slot] then return slot end
    end
    return nil
end

-- The number of cells to show: those of the limit, and more if an item sits further (the limit was lowered after it was put there).
function Grid.Cells(items, limit)
    local cells = limit
    for _, item in ipairs(items) do
        if item.slot and item.slot > cells then cells = item.slot end
    end
    return cells
end

local function shallowCopy(item)
    local copy = {}
    for k, v in pairs(item) do copy[k] = v end
    return copy
end

-- Moves `count` (the whole stack by default) of the item in cell `from` to cell `to`. What happens at the end is what any game does:
--   an empty cell           the items go there (a part of a stack makes a new stack)
--   the same kind of item   they join it, as far as the slot has room
--   another kind of item    the two swap places (only when the whole stack is moved)
-- `options`: cells (how many cells there are; a move out of them is refused), newId (a function giving the id of a stack made by
-- splitting), copy (how to copy an item; the data of the items on the server is deep).
-- Changes `items` in place. Returns true, or false and why.
function Grid.Move(items, from, to, count, options)
    options = options or {}
    if type(from) ~= "number" or type(to) ~= "number" or from % 1 ~= 0 or to % 1 ~= 0 or from < 1 or to < 1 then return false, "that is not a cell" end
    if options.cells and (from > options.cells or to > options.cells) then return false, "that is not a cell" end

    local source, sourceIndex = Grid.At(items, from)
    if not source then return false, "there is nothing in that cell" end
    if from == to then return true end
    count = math.max(1, math.min(source.count, math.floor(tonumber(count) or source.count)))

    local target = Grid.At(items, to)
    if not target then
        if count == source.count then
            source.slot = to
        else
            local part = (options.copy or shallowCopy)(source)
            part.slot, part.count = to, count
            if options.newId then part.id = options.newId() end
            source.count = source.count - count
            items[#items + 1] = part
        end
        return true
    end

    if target.stack ~= nil and target.stack == source.stack then
        local room = target.max - target.count
        if room <= 0 then return false, "that stack is full" end
        local moved = math.min(room, count)
        target.count = target.count + moved
        source.count = source.count - moved
        if source.count <= 0 then table.remove(items, sourceIndex) end
        return true
    end

    if count ~= source.count then return false, "that cell is taken" end
    source.slot, target.slot = target.slot, source.slot
    return true
end

-- Puts the items in order, category after category (in the order of `categories`, a list of ids), then by name and by number; the stacks of
-- the same kind that are not full are joined first. Everything goes to the first cells.
function Grid.Sort(items, categories)
    -- join what can be joined: the same kind of item is shared out again in full stacks
    local groups = {}
    for _, item in ipairs(items) do
        if item.stack ~= nil then
            groups[item.stack] = groups[item.stack] or {}
            table.insert(groups[item.stack], item)
        end
    end
    for _, group in pairs(groups) do
        if #group > 1 then
            local total = 0
            for _, item in ipairs(group) do total = total + item.count end
            for _, item in ipairs(group) do
                item.count = math.min(group[1].max, total)
                total = total - item.count
            end
        end
    end
    for i = #items, 1, -1 do
        if items[i].count <= 0 then table.remove(items, i) end
    end

    local rank = {}
    for index, id in ipairs(categories or {}) do rank[id] = index end
    local ordered = {}
    for i, item in ipairs(items) do ordered[i] = item end
    table.sort(ordered, function(a, b)
        local ra, rb = rank[a.category] or math.huge, rank[b.category] or math.huge
        if ra ~= rb then return ra < rb end
        if (a.name or "") ~= (b.name or "") then return (a.name or "") < (b.name or "") end
        if a.count ~= b.count then return a.count > b.count end
        return tostring(a.id) < tostring(b.id)
    end)
    for slot, item in ipairs(ordered) do item.slot = slot end
    return true
end
