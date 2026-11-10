-- The panel of the default display: what a player expects of an inventory, that works at any size.
--
--   * on the left a column: the WEAPONS carried (a card for each: its model, its name, the number of its key) and under them the AMMUNITION
--     carried. There is no limit on the number of weapons: the list scrolls;
--   * a GRID of square cells, each one drawn like the cell of a game: a frame, a thin line of the color of its category, the 3D model of what
--     is in it (the icon of the game's spawn menu), the count in a small plate and the name on a band along the bottom. Empty cells are darker.
--     The window shows all the cells when it can, and a slim scrollbar appears when it cannot;
--   * when the player has a chest open, a second grid beside the first, with the same cells: things go from one to the other with the mouse.
--
-- Nothing is written about what the mouse is over: it is a tooltip (OGP UI), made of what the providers of Info say (display/cl_info.lua).
-- Things are picked up with the mouse and put down in another cell (an empty one, a stack of the same kind, or a swap in the same inventory).
-- A weapon or a stack of ammunition dropped on the weapons or on the ammunition is equipped, dragged out to a grid it is put away, dragged out
-- of the window an item is put down in the world. Nothing waits for the server (see inventory/cl_inventory.lua).
--
-- NOTHING STICKS OUT: every size comes from the room there is and from the size of the screen (cl_fit.lua), every text is cut to its cell, a
-- model has the square of its cell, a model that is missing is a letter.
--
--   left button   pick up the whole stack    right button  pick up half         Ctrl + left  pick up one
--   double click  equip (or send to the other inventory)     right click  the actions          wheel  scroll what the mouse is over
--   click on a weapon card: take it in hand

local Inventory = OGP.Inventory
local Client = Inventory.Client
local Display = Inventory.Display
local Fit = Inventory.Fit

-- Sizes at a screen of 1080 pixels high; they grow and shrink with the screen.
local BASE = { gap = 4, pad = 10, shelfPad = 6, cellMin = 48, cellMax = 92, drag = 5, lane = 8, radius = 2, column = 230 }
local DOUBLE_CLICK = 0.35
local MAX_ICONS = 160 -- icons kept for reuse; more than that are given up when they are not shown

-- The color role of a category (a thin line on the cell): a role of the theme, never a color.
local CATEGORY_ROLE = { weapons = "danger", ammo = "warning", consumables = "success", props = "accent" }

local function screenScale() return Fit.ScreenScale() end

local function entryKey(entry)
    return entry.kind .. ":" .. tostring(entry.slot or (entry.weapon and entry.weapon.class) or (entry.ammo and entry.ammo.name) or entry.number)
end

local function inside(rect, x, y)
    return rect ~= nil and x >= rect.x and x < rect.x + rect.w and y >= rect.y and y < rect.y + rect.h
end

-- A model that can be drawn: not missing, not empty, not the error model (DarkRP's keys and pocket have none).
local function hasModel(model)
    return type(model) == "string" and model ~= "" and string.lower(model) ~= "models/error.mdl"
end

-- The slot of a weapon as a group: a whole number from 0, or -1 (shown as "?", last) for anything else (nothing, negative, not a number, absurd).
local function groupOf(slot)
    local n = tonumber(slot)
    if not n or n ~= n or n < 0 or n > 99 then return -1 end
    return math.floor(n)
end

local function positionOf(pos)
    local n = tonumber(pos)
    if not n or n ~= n or n == math.huge or n == -math.huge then return 0 end
    return n
end

-- The square for a model inside an area, with a margin.
local function squareIn(x, y, w, h, margin)
    local size = math.max(1, math.min(w, h) - 2 * margin)
    return { x = x + math.floor((w - size) / 2), y = y + math.floor((h - size) / 2), w = size, h = size }
end

function Inventory.DefinePanel(ui)
    if ui.Components.Exists("InventoryPanel") then return end
    local Theme, Components, Draw = ui.Theme, ui.Components, ui.Draw

    local function textHeight(token)
        local _, h = Draw.TextSize("Ag", token)
        return h
    end

    -- the font of the small text at a size that follows the room (a font of the theme made at that size)
    local function sizedFont(size) return Theme.FontSized("fontSmall", size) end

    local function measureIn(fontName)
        return function(text)
            surface.SetFont(fontName)
            return (surface.GetTextSize(text))
        end
    end

    local function sizeIn(fontName, text)
        surface.SetFont(fontName)
        return surface.GetTextSize(text)
    end

    -- the weapon in the hand
    local function activeClass()
        local ply = LocalPlayer()
        if not IsValid(ply) then return nil end
        local weapon = ply:GetActiveWeapon()
        if IsValid(weapon) and weapon.GetClass then return weapon:GetClass() end
        return nil
    end

    -- Four small corners around a cell the mouse is over (or a drop would land on).
    local function corners(rect, token, size)
        local c = Theme.Color(token)
        surface.SetDrawColor(c.r, c.g, c.b, c.a)
        local x1, y1, x2, y2 = rect.x + 2, rect.y + 2, rect.x + rect.w - 2, rect.y + rect.h - 2
        local t = 2
        for _, corner in ipairs({ { x1, y1, 1, 1 }, { x2, y1, -1, 1 }, { x1, y2, 1, -1 }, { x2, y2, -1, -1 } }) do
            local cx, cy, dx, dy = corner[1], corner[2], corner[3], corner[4]
            surface.DrawRect(dx > 0 and cx or cx - size, dy > 0 and cy or cy - t, size, t)
            surface.DrawRect(dx > 0 and cx or cx - t, dy > 0 and cy or cy - size, t, size)
        end
    end

    Components.Register("InventoryPanel", {
        base = "Base",

        Init = function(self)
            self:SetMouseInputEnabled(true)
            self._scroll = { grid = 0, shelf = 0, ammo = 0, ctr = 0 }
            self._iconPool, self._poolSize = {}, 0
            self._entries, self._rects, self._bySlot, self._ctrBySlot = {}, {}, {}, {}
            self._hover = nil
            self._lastClick = { at = 0 }
        end,

        -- Where everything is ---------------------------------------------------------------------------------------------------------------

        -- All the rectangles, from the size of the panel, of the screen, the font and what there is to show.
        _Layout = function(self, w, h)
            local state = Client.GetState()
            local scale = screenScale()
            local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end
            local GAP, PAD, SHELF_PAD, LANE = px(BASE.gap), px(BASE.pad), px(BASE.shelfPad), px(BASE.lane)
            local fh = textHeight("fontSmall")
            local r = { fh = fh, gap = GAP, pad = PAD, shelfPad = SHELF_PAD, dragDistance = px(BASE.drag), radius = px(BASE.radius) }

            -- the line at the top: what is used, and the sort button
            local topH = math.max(px(28), fh + px(10))
            local sortW = math.max(px(56), (Draw.TextSize("Sort", "fontSmall")) + px(22))
            r.top = { x = PAD, y = PAD, w = w - 2 * PAD, h = topH }
            r.sort = { x = r.top.x + r.top.w - sortW, y = PAD, w = sortW, h = topH }
            r.usage = { x = PAD, y = PAD, w = math.max(0, r.top.w - sortW - GAP), h = topH }
            local mainY = PAD + topH + PAD
            local available = math.max(0, h - mainY - PAD)

            -- the weapons, in the order of the game's bar: by key, those with no valid key last, then by place in the key
            local weapons = {}
            for _, weapon in ipairs(state.weapons) do weapons[#weapons + 1] = weapon end
            table.sort(weapons, function(a, b)
                local ga, gb = groupOf(a.slot), groupOf(b.slot)
                local ka, kb = ga == -1 and math.huge or ga, gb == -1 and math.huge or gb
                if ka ~= kb then return ka < kb end
                local pa, pb = positionOf(a.slotPos), positionOf(b.slotPos)
                if pa ~= pb then return pa < pb end
                return tostring(a.class) < tostring(b.class)
            end)
            r.weapons = weapons

            -- three columns, as in the games this comes from: the hotbar on the left (the weapons carried, in slots), the inventory in the
            -- middle, on the right the ammunition (and the chest, over it, when one is open)
            local container = state.container
            local hotW = math.min(math.max(px(52), math.min(px(80), math.floor(w * 0.1))), math.floor(w * 0.2))
            local rightW = container and math.floor(w * 0.4) or math.min(math.max(px(150), math.floor(w * 0.24)), px(230), math.floor(w * 0.35))
            local gridsX = PAD + hotW + PAD
            local invW = math.max(1, w - gridsX - PAD - rightW - PAD)
            local rightX = w - PAD - rightW
            local cellMin, cellMax = px(BASE.cellMin), px(BASE.cellMax)

            -- the hotbar: square slots one under the other, as many as the height allows
            r.shelf = { x = PAD, y = mainY, w = hotW, h = available }
            r.shelfHeader = 0
            r.slot = hotW
            r.shelfLines = math.max(0, math.floor((available + GAP) / (hotW + GAP)))
            r.weaponRows = #weapons
            r.hotEmpty = math.max(0, math.min(r.shelfLines, 6) - #weapons) -- empty slots shown after the weapons, so it reads as a bar

            -- the ammunition, in a box as tall as its list (at most a share of the height when a chest is open)
            local header = fh + px(8)
            local ammoRow = math.max(px(34), fh + px(14))
            local ammoMin = header + ammoRow + px(6)
            local ammoWanted = header + math.max(1, #state.ammo) * (ammoRow + 2) + px(6)
            local ammoCap = container and math.floor(available * 0.35) or available
            local ammoH = math.max(0, math.min(math.max(ammoMin, ammoWanted), ammoCap))
            local ammoY = container and (mainY + available - ammoH) or mainY
            r.ammo = { x = rightX, y = ammoY, w = rightW, h = ammoH }
            r.ammoHeader, r.ammoRow = header, ammoRow
            r.ammoRows = math.max(0, math.floor((ammoH - header - px(4) + 2) / (ammoRow + 2)))

            -- the grids; columns that leave no ragged last row, as big as the room allows (up to a limit); all the rows if they fit, else the
            -- cells are as wide as the width allows and a scrollbar appears. `limit`: the cells are no bigger than that (both grids the same).
            local captionH = container and (fh + px(8)) or 0
            local gy = mainY + captionH
            local function gridLayout(x, roomW, gh, cells, limit)
                cells = math.max(1, cells)
                local function widthCell(c, room) return math.floor((room - (c - 1) * GAP) / c) end
                local function lessColumns(c, room)
                    while c > 1 and widthCell(c, room) < cellMin do c = c - 1 end
                    return c
                end
                local room = roomW
                local columns = lessColumns(Fit.Columns(cells, math.max(1, math.floor((room + GAP) / (cellMin + GAP)))), room)
                local cell = math.min(cellMax, widthCell(columns, room))
                local fitHeight = math.floor((gh + GAP) / math.ceil(cells / columns)) - GAP
                local scrolls = false
                if fitHeight >= cellMin then
                    cell = math.min(cell, fitHeight)
                else
                    scrolls = true
                    room = roomW - LANE - GAP
                    columns = lessColumns(columns, room)
                    cell = math.min(cellMax, widthCell(columns, room))
                end
                if limit then cell = math.min(cell, limit) end
                cell = math.max(1, cell)
                local g = { x = x, w = roomW, cells = cells, columns = columns, cell = cell }
                g.offset = math.max(0, math.floor((room - (columns * cell + (columns - 1) * GAP)) / 2))
                g.rows = math.ceil(cells / columns)
                g.visibleRows = math.max(0, math.floor((gh + GAP) / (cell + GAP)))
                g.rect = { x = x, y = gy, w = roomW, h = gh }
                if scrolls and gh > 0 then g.bar = { x = x + roomW - LANE, y = gy, w = LANE, h = gh } end
                return g
            end

            local invH = math.max(0, available - captionH)
            local ctrH = container and math.max(0, ammoY - PAD - gy) or 0
            local inv = gridLayout(gridsX, invW, invH, state.cells)
            local ctr = container and gridLayout(rightX, rightW, ctrH, container.cells)
            if ctr then
                local limit = math.min(inv.cell, ctr.cell)
                inv, ctr = gridLayout(gridsX, invW, invH, state.cells, limit), gridLayout(rightX, rightW, ctrH, container.cells, limit)
                r.invCaption = { x = inv.x, y = mainY, w = inv.w, h = captionH }
                r.ctrCaption = { x = ctr.x, y = mainY, w = ctr.w, h = captionH }
            end
            r.grid, r.columns, r.cell, r.gridOffset, r.rows, r.visibleRows, r.bar = inv.rect, inv.columns, inv.cell, inv.offset, inv.rows, inv.visibleRows, inv.bar
            if ctr then
                r.ctr = { grid = ctr.rect, columns = ctr.columns, cell = ctr.cell, offset = ctr.offset, rows = ctr.rows, visibleRows = ctr.visibleRows, bar = ctr.bar, cells = ctr.cells }
            end
            -- names on the cells only when the cell is big enough for a band of text that leaves the model room
            r.nameBand = (inv.cell >= px(60) and fh + 4 <= inv.cell * 0.3) and (fh + 4) or 0
            r.slotBand = (hotW >= px(60) and fh + 4 <= hotW * 0.3) and (fh + 4) or 0
            return r
        end,

        _CellRect = function(self, slot)
            local r = self._rects
            local index = slot - 1
            local row, column = math.floor(index / r.columns) - self._scroll.grid, index % r.columns
            if row < 0 or row >= r.visibleRows then return nil end
            return { x = r.grid.x + r.gridOffset + column * (r.cell + r.gap), y = r.grid.y + row * (r.cell + r.gap), w = r.cell, h = r.cell }
        end,

        _SlotAt = function(self, x, y)
            local r = self._rects
            if not r.grid or not inside(r.grid, x, y) or r.cell == 0 then return nil end
            local column = math.floor((x - r.grid.x - r.gridOffset) / (r.cell + r.gap))
            local row = math.floor((y - r.grid.y) / (r.cell + r.gap)) + self._scroll.grid
            if column < 0 or column >= r.columns then return nil end
            local slot = row * r.columns + column + 1
            local rect = self:_CellRect(slot)
            if not rect or not inside(rect, x, y) then return nil end
            if slot > Client.GetState().cells then return nil end
            return slot
        end,

        -- The same for the chest that is open.
        _CtrRect = function(self, slot)
            local c = self._rects.ctr
            if not c then return nil end
            local index = slot - 1
            local row, column = math.floor(index / c.columns) - self._scroll.ctr, index % c.columns
            if row < 0 or row >= c.visibleRows then return nil end
            return { x = c.grid.x + c.offset + column * (c.cell + self._rects.gap), y = c.grid.y + row * (c.cell + self._rects.gap), w = c.cell, h = c.cell }
        end,

        _CtrSlotAt = function(self, x, y)
            local r, c = self._rects, self._rects.ctr
            if not c or not inside(c.grid, x, y) or c.cell == 0 then return nil end
            local column = math.floor((x - c.grid.x - c.offset) / (c.cell + r.gap))
            local row = math.floor((y - c.grid.y) / (c.cell + r.gap)) + self._scroll.ctr
            if column < 0 or column >= c.columns then return nil end
            local slot = row * c.columns + column + 1
            local rect = self:_CtrRect(slot)
            if not rect or not inside(rect, x, y) or slot > c.cells then return nil end
            return slot
        end,

        -- The model of a cell goes above the band of the name, with a margin.
        _CellIconBox = function(self, rect)
            local r = self._rects
            local band = r.nameBand > 0 and (r.nameBand + 3) or 0
            return squareIn(rect.x, rect.y, rect.w, rect.h - band, math.max(2, math.floor(rect.w * 0.07)))
        end,

        -- The things drawn and touched: the items of the grids, the weapons, the ammunition. Made again when the state, the size or a scroll
        -- changes.
        Rebuild = function(self)
            local w, h = self:GetSize()
            if w < 1 or h < 1 then return end
            self._rects = self:_Layout(w, h)
            local r, state = self._rects, Client.GetState()
            local entries = {}

            -- what scrolls stays inside what there is
            self._scroll.grid = math.max(0, math.min(math.max(0, r.rows - r.visibleRows), self._scroll.grid))
            self._scroll.shelf = math.max(0, math.min(math.max(0, r.weaponRows - r.shelfLines), self._scroll.shelf))
            self._scroll.ammo = math.max(0, math.min(math.max(0, #state.ammo - r.ammoRows), self._scroll.ammo))
            self._scroll.ctr = r.ctr and math.max(0, math.min(math.max(0, r.ctr.rows - r.ctr.visibleRows), self._scroll.ctr)) or 0

            -- the items, in the cells that can be seen
            self._bySlot, self._ctrBySlot = {}, {}
            for _, item in ipairs(state.items) do
                self._bySlot[item.slot] = item
                local rect = self:_CellRect(item.slot)
                if rect then
                    entries[#entries + 1] = { kind = "cell", slot = item.slot, item = item, model = item.model, name = item.name, rect = rect, iconBox = self:_CellIconBox(rect) }
                end
            end
            if r.ctr then
                for _, item in ipairs(state.container.items) do
                    self._ctrBySlot[item.slot] = item
                    local rect = self:_CtrRect(item.slot)
                    if rect then
                        entries[#entries + 1] = { kind = "ccell", slot = item.slot, item = item, model = item.model, name = item.name, rect = rect, iconBox = self:_CellIconBox(rect) }
                    end
                end
            end

            -- the hotbar: the slots that can be seen (the weapons, then a few empty ones so that it reads as a bar)
            local band = r.slotBand > 0 and (r.slotBand + 3) or 0
            for index, weapon in ipairs(r.weapons) do
                local row = index - 1 - self._scroll.shelf
                if row >= 0 and row < r.shelfLines then
                    local rect = { x = r.shelf.x, y = r.shelf.y + row * (r.slot + r.gap), w = r.slot, h = r.slot }
                    entries[#entries + 1] = {
                        kind = "tile", weapon = weapon, model = weapon.model, name = weapon.name, rect = rect,
                        iconBox = squareIn(rect.x, rect.y, rect.w, rect.h - band, math.max(2, math.floor(rect.w * 0.07))),
                    }
                end
            end
            for i = 1, r.hotEmpty do
                local row = #r.weapons + i - 1 - self._scroll.shelf
                if row >= 0 and row < r.shelfLines then
                    entries[#entries + 1] = { kind = "hempty", number = #r.weapons + i, rect = { x = r.shelf.x, y = r.shelf.y + row * (r.slot + r.gap), w = r.slot, h = r.slot } }
                end
            end

            -- the ammunition: the rows that can be seen
            for i = 1, r.ammoRows do
                local ammo = state.ammo[i + self._scroll.ammo]
                if not ammo then break end
                local rect = { x = r.ammo.x + r.gap, y = r.ammo.y + r.ammoHeader + (i - 1) * (r.ammoRow + 2), w = r.ammo.w - 2 * r.gap, h = r.ammoRow }
                entries[#entries + 1] = {
                    kind = "ammo", ammo = ammo, model = ammo.model, name = ammo.name, rect = rect,
                    iconBox = squareIn(rect.x, rect.y, rect.h, rect.h, math.max(2, math.floor(rect.h * 0.1))),
                }
            end
            self._entries = entries
            self:_PlaceIcons()
            self:_UpdateTooltip()
        end,

        -- One icon of the game for each model shown, in the square of its box. An icon belongs to what it shows (a cell, a weapon, a kind of
        -- ammunition), not to a rank in the list: when a weapon goes, the others keep their icons and nothing is loaded again. Icons of what is
        -- not shown are hidden, and given up when there are many.
        _PlaceIcons = function(self)
            local used = {}
            local dragging = self._drag and self._drag.started and entryKey(self._drag.entry)
            for _, entry in ipairs(self._entries) do
                if hasModel(entry.model) then
                    local key = entryKey(entry)
                    used[key] = true
                    local icon = self._iconPool[key]
                    if not icon then
                        icon = vgui.Create("SpawnIcon", self)
                        icon:SetMouseInputEnabled(false)
                        self._iconPool[key] = icon
                        self._poolSize = self._poolSize + 1
                    end
                    entry.icon = entry.iconBox
                    local box = entry.icon
                    if icon:GetWide() ~= box.w or icon:GetTall() ~= box.h then icon:SetSize(box.w, box.h) end
                    local ix, iy = icon:GetPos()
                    if ix ~= box.x or iy ~= box.y then icon:SetPos(box.x, box.y) end
                    if icon.OGPModel ~= entry.model then
                        icon:SetModel(entry.model)
                        icon.OGPModel = entry.model
                    end
                    icon:SetVisible(dragging ~= key)
                end
            end
            for key, icon in pairs(self._iconPool) do
                if not used[key] then
                    if self._poolSize > MAX_ICONS then
                        icon:Remove()
                        self._iconPool[key] = nil
                        self._poolSize = self._poolSize - 1
                    else
                        icon:SetVisible(false)
                    end
                end
            end
        end,

        PerformLayout = function(self) self:Rebuild() end,

        -- Every rectangle that holds something (a cell, a card, a row...): what is drawn in one must stay in it. For the tests.
        LeafRects = function(self)
            local leaves = {}
            for _, e in ipairs(self._entries) do leaves[#leaves + 1] = { kind = e.kind, rect = e.rect } end
            local r = self._rects
            for slot = 1, Client.GetState().cells do
                local rect = self:_CellRect(slot)
                if rect and not self._bySlot[slot] then leaves[#leaves + 1] = { kind = "empty", rect = rect } end
            end
            if r.ctr then
                for slot = 1, r.ctr.cells do
                    local rect = self:_CtrRect(slot)
                    if rect and not self._ctrBySlot[slot] then leaves[#leaves + 1] = { kind = "cempty", rect = rect } end
                end
                leaves[#leaves + 1] = { kind = "caption", rect = r.invCaption }
                leaves[#leaves + 1] = { kind = "caption", rect = r.ctrCaption }
            end
            leaves[#leaves + 1] = { kind = "usage", rect = r.usage }
            leaves[#leaves + 1] = { kind = "sort", rect = r.sort }
            leaves[#leaves + 1] = { kind = "ammoBox", rect = r.ammo }
            leaves[#leaves + 1] = { kind = "shelf", rect = r.shelf }
            return leaves
        end,

        -- Drawing --------------------------------------------------------------------------------------------------------------------------------

        -- The frame of a cell: dark when empty, lighter with something in it, the accent when the mouse is over it or a drop would land on it, and
        -- a thin line of the color of the category of what it holds.
        _PaintCell = function(self, rect, item, hovered, dropping, hidden)
            local r = self._rects
            local filled = item ~= nil and not hidden
            local fill = filled and (hovered and "hover" or "surfaceAlt") or "background"
            Draw.Box(rect.x, rect.y, rect.w, rect.h, fill, (hovered and filled) and "accent" or (dropping and "accent" or "border"), r.radius)
            if filled then
                local c = Theme.Color(CATEGORY_ROLE[item.category] or "textMuted")
                surface.SetDrawColor(c.r, c.g, c.b, hovered and 255 or 150)
                surface.DrawRect(rect.x + r.radius, rect.y + 2, math.max(1, rect.w - 2 * r.radius), 2)
            end
        end,

        _PaintGrid = function(self, which)
            local r, state = self._rects, Client.GetState()
            local drag = self._drag and self._drag.started and self._drag.entry
            local cells = which == "inv" and state.cells or r.ctr.cells
            local rectOf = which == "inv" and self._CellRect or self._CtrRect
            local items = which == "inv" and self._bySlot or self._ctrBySlot
            local kind = which == "inv" and "cell" or "ccell"
            for slot = 1, cells do
                local rect = rectOf(self, slot)
                if rect then
                    local hovered = type(self._hover) == "number" and which == "inv" and self._hover == slot
                    if which == "ctr" and type(self._hover) == "table" and self._hover.kind == "ccell" and self._hover.slot == slot then hovered = true end
                    local dropping = self._dropCell ~= nil and self._dropCell.side == which and self._dropCell.slot == slot
                    local carried = drag and drag.kind == kind and drag.slot == slot
                    self:_PaintCell(rect, items[slot], hovered, dropping, carried)
                end
            end
            local bar
            if which == "inv" then bar = r.bar else bar = r.ctr.bar end
            if bar then
                local scroll = which == "inv" and self._scroll.grid or self._scroll.ctr
                local rows = which == "inv" and r.rows or r.ctr.rows
                local visible = which == "inv" and r.visibleRows or r.ctr.visibleRows
                Draw.Box(bar.x, bar.y, bar.w, bar.h, "background", nil, math.floor(bar.w / 2))
                local span = math.max(1, rows - visible)
                local thumbH = math.max(math.min(bar.h, r.gap * 4), math.floor(bar.h * visible / rows))
                local thumbY = bar.y + math.floor((bar.h - thumbH) * scroll / span)
                Draw.Box(bar.x, thumbY, bar.w, thumbH, "border", nil, math.floor(bar.w / 2))
            end
        end,

        Paint = function(self, w, h)
            if not self._rects.grid then self:Rebuild() end
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end
            local radius = r.radius

            -- the top line
            Draw.Box(r.sort.x, r.sort.y, r.sort.w, r.sort.h, self._hover == "sort" and "hover" or "surfaceAlt", "border", radius)

            -- the grids
            self:_PaintGrid("inv")
            if r.ctr then self:_PaintGrid("ctr") end

            -- the hotbar
            local active = activeClass()
            for _, e in ipairs(self._entries) do
                if e.kind == "tile" then
                    local isActive = active ~= nil and active == e.weapon.class
                    local dropping = self._dropTarget == "shelf"
                    self:_PaintCell(e.rect, { category = "weapons" }, self._hover == e, false, false)
                    if isActive or dropping then
                        local c = Theme.Color("accent")
                        surface.SetDrawColor(c.r, c.g, c.b, c.a)
                        surface.DrawOutlinedRect(e.rect.x, e.rect.y, e.rect.w, e.rect.h)
                        surface.DrawOutlinedRect(e.rect.x + 1, e.rect.y + 1, e.rect.w - 2, e.rect.h - 2)
                    end
                elseif e.kind == "hempty" then
                    self:_PaintCell(e.rect, nil, false, self._dropTarget == "shelf", false)
                end
            end

            -- the ammunition
            if r.ammo.h > 0 then
                Draw.Box(r.ammo.x, r.ammo.y, r.ammo.w, r.ammo.h, "surface", self._dropTarget == "ammo" and "accent" or "border", radius)
            end
            for _, e in ipairs(self._entries) do
                if e.kind == "ammo" then
                    Draw.Box(e.rect.x, e.rect.y, e.rect.w, e.rect.h, self._hover == e and "hover" or "surfaceAlt", self._hover == e and "accent" or "border", radius)
                end
            end
        end,

        -- The text and the marks over the icons. Every text is cut to the room it has, and drawn only where it fits in height too.
        PaintOver = function(self, w, h)
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end
            local fh = r.fh
            local drag = self._drag and self._drag.started and self._drag.entry

            -- the top line: what is used
            local usage = "Slots " .. state.usage.slots .. (state.limits.slots > 0 and ("/" .. state.limits.slots) or "")
            if r.usage.h >= fh then
                Draw.Text(Fit.Text(usage, "fontSmall", r.usage.w - 4), "fontSmall", r.usage.x + 2, r.usage.y + r.usage.h / 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end
            if r.sort.h >= fh then
                Draw.Text("Sort", "fontSmall", r.sort.x + r.sort.w / 2, r.sort.y + r.sort.h / 2, "surfaceText", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end
            if r.ctr and r.invCaption.h >= fh then
                Draw.Text(Fit.Text("Inventory", "fontSmall", r.invCaption.w - 4), "fontSmall", r.invCaption.x + 2, r.invCaption.y + r.invCaption.h / 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                Draw.Text(Fit.Text(state.container.name, "fontSmall", r.ctrCaption.w - 4), "fontSmall", r.ctrCaption.x + 2, r.ctrCaption.y + r.ctrCaption.h / 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end

            local countFont = sizedFont(Fit.FontSize(r.cell, 0.2, 9, 18 * 3))
            local keyFont = sizedFont(Fit.FontSize(r.slot, 0.2, 9, 16 * 3))
            for _, e in ipairs(self._entries) do
                if e.kind == "cell" or e.kind == "ccell" then
                    local carried = drag == e
                    if not carried then
                        if not hasModel(e.model) then self:_PaintInitial(e) end
                        -- the name on a band along the bottom
                        if r.nameBand > 0 then
                            local band = { x = e.rect.x + 2, y = e.rect.y + e.rect.h - r.nameBand - 2, w = e.rect.w - 4, h = r.nameBand }
                            Draw.Box(band.x, band.y, band.w, band.h, "surface", nil, 3)
                            Draw.Text(Fit.Text(e.name, "fontSmall", band.w - 6), "fontSmall", band.x + band.w / 2, band.y + band.h / 2, "surfaceText", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                        end
                        -- the count in a small plate at the top right
                        if e.item.count > 1 then
                            local margin = math.max(2, math.floor(e.rect.w * 0.05))
                            local text = Fit.Text("x" .. Fit.Abbreviate(e.item.count), nil, math.floor(e.rect.w * 0.8) - 6, measureIn(countFont))
                            local tw, th = sizeIn(countFont, text)
                            if text ~= "" and th + 2 <= e.rect.h * 0.4 then
                                local plate = { w = tw + 6, h = th + 2 }
                                plate.x, plate.y = e.rect.x + e.rect.w - margin - plate.w, e.rect.y + margin + 2
                                Draw.Box(plate.x, plate.y, plate.w, plate.h, "background", nil, 3)
                                Draw.TextFont(text, countFont, plate.x + plate.w / 2, plate.y + plate.h / 2, "text", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                            end
                        end
                        if self._hover == e or self._hover == (e.kind == "cell" and e.slot or nil) then corners(e.rect, "accent", math.max(4, math.floor(e.rect.w * 0.14))) end
                    end
                elseif e.kind == "hempty" then
                    local font = sizedFont(Fit.FontSize(e.rect.h, 0.3, 9, 20 * 3))
                    Draw.TextFont(tostring(e.number), font, e.rect.x + e.rect.w / 2, e.rect.y + e.rect.h / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                elseif e.kind == "tile" then
                    if not hasModel(e.model) then self:_PaintInitial(e) end
                    if r.slotBand > 0 then
                        local band = { x = e.rect.x + 2, y = e.rect.y + e.rect.h - r.slotBand - 2, w = e.rect.w - 4, h = r.slotBand }
                        Draw.Box(band.x, band.y, band.w, band.h, "surface", nil, 2)
                        Draw.Text(Fit.Text(e.name, "fontSmall", band.w - 6), "fontSmall", band.x + band.w / 2, band.y + band.h / 2, "surfaceText", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                    end
                    -- the number of the key in the game's bar, in a small plate at the top left
                    local group = groupOf(e.weapon.slot)
                    local number = group >= 0 and tostring(group + 1) or "?"
                    local tw, th = sizeIn(keyFont, number)
                    local margin = math.max(2, math.floor(e.rect.w * 0.05))
                    local plate = { x = e.rect.x + margin + 1, y = e.rect.y + margin + 2, w = math.max(th + 2, tw + 6), h = th + 2 }
                    if plate.w <= e.rect.w * 0.6 and plate.h <= e.rect.h * 0.4 then
                        Draw.Box(plate.x, plate.y, plate.w, plate.h, "background", nil, 2)
                        Draw.TextFont(number, keyFont, plate.x + plate.w / 2, plate.y + plate.h / 2, "text", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                    end
                    if self._hover == e then corners(e.rect, "accent", math.max(4, math.floor(e.rect.w * 0.14))) end
                elseif e.kind == "ammo" then
                    local iconW = e.iconBox.w + 2 * r.gap
                    local count = Fit.Text(Fit.Abbreviate(e.ammo.count), "fontSmall", math.floor(e.rect.w * 0.4))
                    local countW = (Draw.TextSize(count, "fontSmall"))
                    local nameRoom = e.rect.w - iconW - countW - 3 * r.gap
                    Draw.Text(Fit.Text(e.name, "fontSmall", nameRoom), "fontSmall", e.rect.x + iconW, e.rect.y + e.rect.h / 2, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                    Draw.Text(count, "fontSmall", e.rect.x + e.rect.w - r.gap - 2, e.rect.y + e.rect.h / 2, "surfaceTextMuted", TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
                    if not hasModel(e.model) then self:_PaintInitial(e) end
                end
            end

            -- a drop that would land in a cell: its corners
            if self._dropCell then
                local rect = self._dropCell.side == "inv" and self:_CellRect(self._dropCell.slot) or self:_CtrRect(self._dropCell.slot)
                if rect then corners(rect, "accent", math.max(4, math.floor(rect.w * 0.14))) end
            end

            -- the boxes of the weapons and of the ammunition: their titles, and what they are for when they are empty
            if r.ammo.h >= r.ammoHeader then
                Draw.Text(Fit.Text("Ammunition", "fontSmall", r.ammo.w - 12), "fontSmall", r.ammo.x + 8, r.ammo.y + r.ammoHeader / 2 + 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end
            if #state.ammo == 0 and r.ammo.h >= r.ammoHeader + fh + 4 then
                Draw.Text(Fit.Text("None carried", "fontSmall", r.ammo.w - 12), "fontSmall", r.ammo.x + r.ammo.w / 2, r.ammo.y + r.ammoHeader + (r.ammo.h - r.ammoHeader) / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end

            -- the count of what is carried by the mouse
            local carriedDrag = self._drag
            if carriedDrag and carriedDrag.started and carriedDrag.count and carriedDrag.count > 1 then
                local x, y = self:GetCursor()
                Draw.Text(Fit.Abbreviate(carriedDrag.count), "fontSmall", x + 16, y + 16, "text", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
            end
        end,

        -- A first letter where there is no model to show (an item or a weapon whose model is missing).
        _PaintInitial = function(self, entry)
            local letter = string.upper(Fit.Head(Fit.Clean(entry.name ~= "" and entry.name or "?"), 1))
            if letter == "" then letter = "?" end
            local box = entry.iconBox
            local font = sizedFont(Fit.FontSize(math.min(box.w, box.h), 0.5, 10, 32 * 3))
            Draw.TextFont(letter, font, box.x + box.w / 2, box.y + box.h / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
        end,

        -- The tooltip --------------------------------------------------------------------------------------------------------------------------

        -- What the mouse is over, as a subject for the providers of Info (display/cl_info.lua). nil: nothing.
        _Subject = function(self, hover)
            if type(hover) == "number" then
                local item = self._bySlot[hover]
                if not item then return nil end
                return { kind = "item", name = item.name, model = item.model, class = item.class, category = item.category, count = item.count, max = item.max, item = item,
                    key = "i" .. hover .. "|" .. tostring(item.id) .. "|" .. item.count .. "|" .. tostring(item.name) }
            elseif type(hover) == "table" then
                if hover.kind == "ccell" then
                    local item = hover.item
                    return { kind = "item", name = item.name, model = item.model, class = item.class, category = item.category, count = item.count, max = item.max, item = item,
                        chest = true, key = "c" .. hover.slot .. "|" .. tostring(item.id) .. "|" .. item.count .. "|" .. tostring(item.name) }
                elseif hover.kind == "tile" then
                    local active = activeClass() == hover.weapon.class
                    return { kind = "weapon", name = hover.name, model = hover.model, class = hover.weapon.class, category = "weapons", count = 1, weapon = hover.weapon,
                        active = active, key = "w" .. hover.weapon.class .. "|" .. tostring(hover.name) .. "|" .. tostring(hover.weapon.slot) .. "|" .. tostring(active) }
                elseif hover.kind == "ammo" then
                    return { kind = "ammo", name = hover.name, model = hover.model, class = hover.ammo.name, category = "ammo", count = hover.ammo.count, ammo = hover.ammo,
                        key = "a" .. hover.ammo.name .. "|" .. hover.ammo.count }
                end
            end
            return nil
        end,

        -- Shows (or takes away, or leaves as it is) the tooltip of what the mouse is over.
        _UpdateTooltip = function(self)
            local Tooltips = ui.Tooltips
            if not Tooltips then return end
            if self._drag or (self._lastMenu and IsValid(self._lastMenu)) then Tooltips.Hide(self) return end
            local subject = self:_Subject(self._hover)
            if not subject then Tooltips.Hide(self) return end
            local key = subject.key .. "|" .. Inventory.Info.Version()
            if Tooltips.Showing(self, key) then return end
            local spec = Inventory.Info.Build(subject)
            spec.key = key
            local rect
            if type(self._hover) == "number" then rect = self:_CellRect(self._hover) elseif type(self._hover) == "table" then rect = self._hover.rect end
            if rect then
                local sx, sy = self:LocalToScreen(rect.x, rect.y)
                spec.anchor = { x = sx, y = sy, w = rect.w, h = rect.h }
            end
            Tooltips.Show(self, spec)
        end,

        -- The mouse ---------------------------------------------------------------------------------------------------------------------------------

        -- What is under a point: the sort button, an entry of the weapons, of the list or of the chest, or a cell (its number).
        _Hit = function(self, x, y)
            local r = self._rects
            if not r.grid then return nil end
            if inside(r.sort, x, y) then return "sort" end
            for _, entry in ipairs(self._entries) do
                if (entry.kind == "tile" or entry.kind == "ammo" or entry.kind == "ccell") and inside(entry.rect, x, y) then return entry end
            end
            return self:_SlotAt(x, y)
        end,

        -- Where a dragged thing would land.
        _Target = function(self, x, y)
            local r = self._rects
            local w, h = self:GetSize()
            if x < 0 or y < 0 or x >= w or y >= h then return "outside" end
            local slot = self:_SlotAt(x, y)
            if slot then return "cell", slot end
            local cslot = self:_CtrSlotAt(x, y)
            if cslot then return "ccell", cslot end
            if inside(r.shelf, x, y) then return "shelf" end
            if inside(r.ammo, x, y) then return "ammo" end
            return "none"
        end,

        -- What the dragged thing may be dropped on, to show it only where the drop does something.
        _Acceptable = function(self, drag, target)
            local entry = drag.entry
            if entry.kind == "cell" and entry.item then
                if target == "shelf" then return entry.item.category == "weapons" end
                if target == "ammo" then return entry.item.category == "ammo" end
            end
            return false
        end,

        _Dragging = function(self, x, y)
            local drag = self._drag
            local target, slot = self:_Target(x, y)
            self._dropTarget = self:_Acceptable(drag, target) and target or nil
            local entry = drag.entry
            local from = (entry.kind == "cell" or entry.kind == "ccell") and entry.slot or nil
            if (target == "cell" or target == "ccell") and entry.kind ~= "outside" then
                local side = target == "cell" and "inv" or "ctr"
                local fromSide = entry.kind == "ccell" and "ctr" or (entry.kind == "cell" and "inv" or nil)
                local same = fromSide == side and from == slot
                -- a weapon or a kind of ammunition taken from the lists lands in the inventory only
                if not same and (target == "cell" or entry.kind == "cell" or entry.kind == "ccell") then self._dropCell = { side = side, slot = slot } else self._dropCell = nil end
            else
                self._dropCell = nil
            end
        end,

        OnCursorMoved = function(self, x, y)
            local drag = self._drag
            if drag then
                local slack = self._rects.dragDistance or 5
                if not drag.started and (math.abs(x - drag.x) > slack or math.abs(y - drag.y) > slack) then
                    drag.started = true
                    ui.Tooltips.Hide(self)
                    self:_BeginGhost()
                    self:Rebuild()
                end
                if drag.started then
                    if self._ghost then self._ghost:SetPos(x - self._ghost:GetWide() / 2, y - self._ghost:GetTall() / 2) end
                    self:_Dragging(x, y)
                end
                return
            end
            self._hover = self:_Hit(x, y)
            self:_UpdateTooltip()
        end,

        OnCursorExited = function(self)
            if not self._drag then
                self._hover = nil
                self:_UpdateTooltip()
            end
        end,

        _BeginGhost = function(self)
            local drag = self._drag
            local size = math.max(24, math.min(drag.entry.rect.w, drag.entry.rect.h))
            if not self._ghost then
                self._ghost = vgui.Create("SpawnIcon", self)
                self._ghost:SetMouseInputEnabled(false)
            end
            self._ghost:SetSize(size, size)
            if hasModel(drag.entry.model) then self._ghost:SetModel(drag.entry.model) end
            self._ghost:SetVisible(hasModel(drag.entry.model))
            self._ghost:MoveToFront()
        end,

        -- Gives up what is being carried by the mouse (the window closed, the mouse let go somewhere else, the player died...).
        CancelDrag = function(self)
            ui.Tooltips.Hide(self)
            if not self._drag then return end
            self:CaptureMouse(false)
            self._drag, self._dropTarget, self._dropCell = nil, nil, nil
            if self._ghost then self._ghost:SetVisible(false) end
            self:Rebuild()
        end,

        -- A drag whose mouse button is no longer down was let go out of our sight: it is given up.
        Think = function(self)
            local drag = self._drag
            if drag and SysTime() - drag.at > 0.25 and not input.IsMouseDown(drag.button) then self:CancelDrag() end
        end,

        OnMousePressed = function(self, code)
            local x, y = self:GetCursor()
            local hit = self:_Hit(x, y)
            if hit == "sort" then
                if code == MOUSE_LEFT then Client.Sort() end
                return
            end

            local entry
            if type(hit) == "number" then
                for _, e in ipairs(self._entries) do
                    if e.kind == "cell" and e.slot == hit then entry = e break end
                end
                if not entry then return end -- an empty cell has nothing to pick up
            elseif type(hit) == "table" then
                entry = hit
            end
            if not entry then return end
            if code ~= MOUSE_LEFT and code ~= MOUSE_RIGHT then return end

            local total = (entry.kind == "cell" or entry.kind == "ccell") and entry.item.count or (entry.kind == "ammo" and entry.ammo.count or 1)
            local count = total
            if code == MOUSE_RIGHT then count = math.max(1, math.ceil(total / 2))
            elseif (KEY_LCONTROL and input.IsKeyDown(KEY_LCONTROL)) or (KEY_RCONTROL and input.IsKeyDown(KEY_RCONTROL)) then count = 1 end
            self._drag = { entry = entry, count = count, button = code, x = x, y = y, started = false, at = SysTime(), itemId = entry.item and entry.item.id }
            self:CaptureMouse(true)
        end,

        OnMouseReleased = function(self, code)
            local drag = self._drag
            if not drag or code ~= drag.button then return end
            self:CaptureMouse(false)
            self._drag = nil
            self._dropTarget, self._dropCell = nil, nil
            if self._ghost then self._ghost:SetVisible(false) end

            local x, y = self:GetCursor()
            if drag.started then
                self:_Drop(drag, x, y)
                self:Rebuild()
                return
            end

            -- a click
            local entry = drag.entry
            if code == MOUSE_RIGHT then
                self:_Menu(entry)
                self:_UpdateTooltip()
                return
            end
            local now = SysTime()
            local key = entryKey(entry)
            local double = now - self._lastClick.at < DOUBLE_CLICK and self._lastClick.key == key
            self._lastClick = { at = now, key = key }
            if entry.kind == "tile" then
                self:_Select(entry.weapon.class)
            elseif double then
                self:_Equip(entry)
            end
            self:Rebuild()
        end,

        -- The wheel scrolls what the mouse is over: the weapons, the ammunition, the chest, or the grid. What is under the mouse is worked out again.
        OnMouseWheeled = function(self, delta)
            if delta == 0 then return end
            local x, y = self:GetCursor()
            local r = self._rects
            local which = "grid"
            if inside(r.shelf, x, y) then which = "shelf" elseif inside(r.ammo, x, y) then which = "ammo" elseif r.ctr and inside(r.ctr.grid, x, y) then which = "ctr" end
            self._scroll[which] = self._scroll[which] - (delta > 0 and 1 or -1)
            self:Rebuild()
            if self._drag then
                if self._drag.started then self:_Dragging(x, y) end
            else
                self._hover = self:_Hit(x, y)
                self:_UpdateTooltip()
            end
        end,

        -- What a drop does ----------------------------------------------------------------------------------------------------------------------------

        _Drop = function(self, drag, x, y)
            local target, slot = self:_Target(x, y)
            local entry = drag.entry
            if entry.kind == "cell" then
                -- the item that was picked up must still be in its cell: the server may have moved things while the mouse was carrying it
                local item = self._bySlot[entry.slot]
                if not item or item.id ~= drag.itemId then return end
                if target == "cell" then
                    Client.Move(item.slot, slot, drag.count)
                elseif target == "ccell" then
                    Client.MoveBetween("inv", item.slot, "ctr", slot, drag.count)
                elseif target == "shelf" then
                    if item.category == "weapons" then Client.UseSlot(item.slot, "equip", 1) end
                elseif target == "ammo" then
                    if item.category == "ammo" then Client.UseSlot(item.slot, "equip", drag.count) end
                elseif target == "outside" then
                    Client.UseSlot(item.slot, "place", drag.count)
                end
            elseif entry.kind == "ccell" then
                local item = self._ctrBySlot[entry.slot]
                if not item or item.id ~= drag.itemId then return end
                if target == "cell" then
                    Client.MoveBetween("ctr", item.slot, "inv", slot, drag.count)
                elseif target == "ccell" then
                    Client.MoveBetween("ctr", item.slot, "ctr", slot, drag.count)
                end
            elseif entry.kind == "tile" then
                if target == "cell" then Client.StoreWeapon(entry.weapon.class, slot) end
            elseif entry.kind == "ammo" then
                if target == "cell" then Client.UnequipAmmo(entry.ammo.name, drag.count, slot) end
            end
        end,

        -- Takes a weapon of the list in hand.
        _Select = function(self, class)
            local ply = LocalPlayer()
            if not IsValid(ply) then return end
            local weapon = ply:GetWeapon(class)
            if IsValid(weapon) then input.SelectWeapon(weapon) end
        end,

        -- A double click: a weapon or ammunition is equipped; anything else goes to the other inventory when a chest is open (and from the chest
        -- to the inventory).
        _Equip = function(self, entry)
            local state = Client.GetState()
            if entry.kind == "ccell" then
                Client.MoveBetween("ctr", entry.slot, "inv", nil, entry.item.count)
            elseif entry.kind == "cell" then
                if entry.item.category == "weapons" then Client.UseSlot(entry.item.slot, "equip", 1)
                elseif entry.item.category == "ammo" then Client.UseSlot(entry.item.slot, "equip", entry.item.count)
                elseif state.container then Client.MoveBetween("inv", entry.slot, "ctr", nil, entry.item.count) end
            end
        end,

        _Menu = function(self, entry)
            local menu = DermaMenu()
            if entry.kind == "cell" and entry.item then
                for _, action in ipairs(entry.item.actions) do
                    menu:AddOption(action.label, function()
                        Client.UseSlot(entry.item.slot, action.id, action.id == "equip" and entry.item.category == "ammo" and entry.item.count or 1)
                    end)
                end
                if Client.GetState().container then
                    menu:AddOption("Put in the chest", function() Client.MoveBetween("inv", entry.slot, "ctr", nil, entry.item.count) end)
                end
            elseif entry.kind == "ccell" then
                menu:AddOption("Take", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, entry.item.count) end)
                if entry.item.count > 1 then
                    menu:AddOption("Take half", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, math.ceil(entry.item.count / 2)) end)
                    menu:AddOption("Take one", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, 1) end)
                end
            elseif entry.kind == "tile" then
                menu:AddOption("Take in hand", function() self:_Select(entry.weapon.class) end)
                menu:AddOption("Put away", function() Client.StoreWeapon(entry.weapon.class) end)
            elseif entry.kind == "ammo" then
                menu:AddOption("Put away", function() Client.UnequipAmmo(entry.ammo.name, entry.ammo.count) end)
            else
                return
            end
            menu:Open()
            self._lastMenu = menu
        end,

        OnThemeChanged = function(self)
            Fit.ClearCache()
            self:Rebuild()
        end,

        OnRemove = function(self) self:CancelDrag() end,
    })
end
