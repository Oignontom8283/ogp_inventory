-- The panel of the default display: what a player expects of an inventory, that works at any size.
--
--   * a GRID of square cells, each one drawn like the cell of a game: a frame, the 3D model of what is in it (the icon of the game's spawn
--     menu), the count in a small plate at the top right and the name on a band along the bottom. Empty cells are darker. The cells keep
--     their proportions: the window shows all of them when it can, and a slim scrollbar appears when it cannot;
--   * under the grid the WEAPONS carried, as a few wide cards (the model, the name, the number of the key in the game's bar) in rows that
--     fill the width: not cells, because a weapon has no cell. There is no limit on their number: the strip grows with them, up to a third
--     of the window, and then scrolls by rows;
--   * at the side the AMMUNITION carried (a list that scrolls) and the DETAILS of what the mouse is over.
--
-- Things are picked up with the mouse and put down in another cell (an empty one, a stack of the same kind, or a swap). A weapon or a stack of
-- ammunition dropped on the strip or the list is equipped, dragged out to the grid it is put away, dragged out of the window an item is put
-- down in the world. Nothing is "selected": an inventory has nothing to select. Nothing waits for the server (see inventory/cl_inventory.lua).
--
-- NOTHING STICKS OUT: every size comes from the room there is and from the size of the screen (cl_fit.lua), every text is cut to its cell, a
-- model has the square of its cell, a model that is missing is a letter.
--
--   left button   pick up the whole stack    right button  pick up half         Ctrl + left  pick up one
--   double click  equip                      right click   the actions            wheel        scroll what the mouse is over
--   click on a weapon card: take it in hand

local Inventory = OGP.Inventory
local Client = Inventory.Client
local Display = Inventory.Display
local Fit = Inventory.Fit

-- Sizes at a screen of 1080 pixels high; they grow and shrink with the screen.
local BASE = { gap = 4, pad = 10, shelfPad = 5, cellMin = 48, cellMax = 92, cardMinW = 150, drag = 5, lane = 8, radius = 5 }
local SHELF_FRACTION = 0.3
local DOUBLE_CLICK = 0.35
local MAX_ICONS = 160 -- icons kept for reuse; more than that are given up when they are not shown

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

    Components.Register("InventoryPanel", {
        base = "Base",

        Init = function(self)
            self:SetMouseInputEnabled(true)
            self._scroll = { grid = 0, shelf = 0, ammo = 0 }
            self._iconPool, self._poolSize = {}, 0
            self._entries, self._rects, self._bySlot = {}, {}, {}
            self._hover = nil
            self._lastClick = { at = 0 }
        end,

        -- Where everything is ---------------------------------------------------------------------------------------------------------------

        -- All the rectangles, from the size of the panel, of the screen, the font and what there is to show.
        _Layout = function(self, w, h)
            local state = Client.GetState()
            local scale = screenScale()
            local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end
            local GAP, PAD, SHELF_PAD = px(BASE.gap), px(BASE.pad), px(BASE.shelfPad)
            local fh = textHeight("fontSmall")
            local r = { fh = fh, gap = GAP, pad = PAD, shelfPad = SHELF_PAD, dragDistance = px(BASE.drag), radius = px(BASE.radius) }

            -- the line at the top: what is used, and the sort button
            local topH = math.max(px(28), fh + px(10))
            local sortW = math.max(px(56), (Draw.TextSize("Sort", "fontSmall")) + px(22))
            r.top = { x = PAD, y = PAD, w = w - 2 * PAD, h = topH }
            r.sort = { x = r.top.x + r.top.w - sortW, y = PAD, w = sortW, h = topH }
            r.usage = { x = PAD, y = PAD, w = math.max(0, r.top.w - sortW - GAP), h = topH }
            local mainY = PAD + topH + PAD

            -- the column at the side (ammunition, details) when the window is wide enough for it
            local sideW = w >= px(560) and math.max(px(190), math.min(px(250), math.floor(w * 0.27))) or 0
            local leftW = w - 2 * PAD - (sideW > 0 and (sideW + PAD) or 0)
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

            -- the strip of the weapons: cards that fill its width, as many rows as there are weapons, up to a share of the window
            local cardH = math.max(px(40), fh + px(16))
            local innerW = math.max(1, leftW - 2 * SHELF_PAD)
            local perRow = math.max(1, math.floor((innerW + GAP) / (px(BASE.cardMinW) + GAP)))
            local cardW = math.max(1, math.floor((innerW - (perRow - 1) * GAP) / perRow))
            local needRows = math.max(1, math.ceil(#weapons / perRow))
            local maxRows = math.max(1, math.floor((available * SHELF_FRACTION - 2 * SHELF_PAD + GAP) / (cardH + GAP)))
            local rows = math.min(needRows, maxRows)
            local cellMin, cellMax = px(BASE.cellMin), px(BASE.cellMax)
            local stripH = rows * cardH + (rows - 1) * GAP + 2 * SHELF_PAD
            stripH = math.max(0, math.min(stripH, available - PAD - cellMin)) -- the grid always keeps room for a row
            r.cardH, r.cardW, r.perRow, r.weaponRows = cardH, cardW, perRow, math.ceil(#weapons / perRow)
            r.shelf = { x = PAD, y = h - PAD - stripH, w = leftW, h = stripH }
            r.shelfLines = math.max(0, math.floor((stripH - 2 * SHELF_PAD + GAP) / (cardH + GAP)))
            local mainH = math.max(0, r.shelf.y - PAD - mainY)

            -- the cells: the columns that give a grid with no ragged last row, as big as the room allows (up to a limit); all the rows
            -- if they fit, else the cells are as wide as the width allows and a scrollbar appears
            local cells = math.max(1, state.cells)
            local function widthCell(c, room) return math.floor((room - (c - 1) * GAP) / c) end
            local function lessColumns(c, room)
                while c > 1 and widthCell(c, room) < cellMin do c = c - 1 end
                return c
            end
            local room = leftW
            local columns = lessColumns(Fit.Columns(cells, math.max(1, math.floor((room + GAP) / (cellMin + GAP)))), room)
            local cell = math.min(cellMax, widthCell(columns, room))
            local fitHeight = math.floor((mainH + GAP) / math.ceil(cells / columns)) - GAP
            local scrolls = false
            if fitHeight >= cellMin then
                cell = math.min(cell, fitHeight)
            else
                scrolls = true
                room = leftW - px(BASE.lane) - GAP
                columns = lessColumns(columns, room)
                cell = math.min(cellMax, widthCell(columns, room))
            end
            cell = math.max(1, cell)
            r.columns, r.cell = columns, cell
            r.gridOffset = math.max(0, math.floor((room - (columns * cell + (columns - 1) * GAP)) / 2))
            r.rows = math.ceil(cells / columns)
            r.grid = { x = PAD, y = mainY, w = leftW, h = mainH }
            r.visibleRows = math.max(0, math.floor((mainH + GAP) / (cell + GAP)))
            if scrolls and mainH > 0 then r.bar = { x = PAD + leftW - px(BASE.lane), y = mainY, w = px(BASE.lane), h = mainH } end
            -- names on the cells only when the cell is big enough for a band of text that leaves the model room
            r.nameBand = (cell >= px(60) and fh + 4 <= cell * 0.3) and (fh + 4) or 0

            -- the column at the side: ammunition above, details below
            if sideW > 0 then
                local sideH = available
                local detailH = math.min(sideH, math.max(4 * (fh + 3) + 14, math.floor(sideH * 0.4)))
                local ammoH = math.max(0, sideH - detailH - PAD)
                local sx = w - sideW - PAD
                r.ammo = { x = sx, y = mainY, w = sideW, h = ammoH }
                r.detail = { x = sx, y = mainY + ammoH + PAD, w = sideW, h = detailH }
                r.ammoHeader = fh + px(8)
                r.ammoRow = math.max(px(34), fh + px(14))
                r.ammoRows = math.max(0, math.floor((ammoH - r.ammoHeader - px(4) + 2) / (r.ammoRow + 2)))
            end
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

        -- The model of a cell goes above the band of the name, with a margin.
        _CellIconBox = function(self, rect)
            local r = self._rects
            local band = r.nameBand > 0 and (r.nameBand + 3) or 0
            return squareIn(rect.x, rect.y, rect.w, rect.h - band, math.max(2, math.floor(rect.w * 0.07)))
        end,

        -- The things drawn and touched: the items of the grid, the weapons of the strip, the ammunition. Made again when the state, the size or
        -- a scroll changes.
        Rebuild = function(self)
            local w, h = self:GetSize()
            if w < 1 or h < 1 then return end
            self._rects = self:_Layout(w, h)
            local r, state = self._rects, Client.GetState()
            local entries = {}

            -- what scrolls stays inside what there is
            self._scroll.grid = math.max(0, math.min(math.max(0, r.rows - r.visibleRows), self._scroll.grid))
            self._scroll.shelf = math.max(0, math.min(math.max(0, r.weaponRows - r.shelfLines), self._scroll.shelf))
            if r.ammo then self._scroll.ammo = math.max(0, math.min(math.max(0, #state.ammo - r.ammoRows), self._scroll.ammo)) end

            -- the items, in the cells that can be seen
            self._bySlot = {}
            for _, item in ipairs(state.items) do
                self._bySlot[item.slot] = item
                local rect = self:_CellRect(item.slot)
                if rect then
                    entries[#entries + 1] = { kind = "cell", slot = item.slot, item = item, model = item.model, name = item.name, rect = rect, iconBox = self:_CellIconBox(rect) }
                end
            end

            -- the weapons: the rows that can be seen
            for index, weapon in ipairs(r.weapons) do
                local row = math.floor((index - 1) / r.perRow) - self._scroll.shelf
                if row >= 0 and row < r.shelfLines then
                    local column = (index - 1) % r.perRow
                    local rect = { x = r.shelf.x + r.shelfPad + column * (r.cardW + r.gap), y = r.shelf.y + r.shelfPad + row * (r.cardH + r.gap), w = r.cardW, h = r.cardH }
                    entries[#entries + 1] = {
                        kind = "tile", weapon = weapon, model = weapon.model, name = weapon.name, rect = rect,
                        iconBox = squareIn(rect.x, rect.y, rect.h, rect.h, math.max(2, math.floor(rect.h * 0.1))),
                    }
                end
            end

            -- the ammunition: the rows that can be seen
            if r.ammo then
                for i = 1, r.ammoRows do
                    local ammo = state.ammo[i + self._scroll.ammo]
                    if not ammo then break end
                    local rect = { x = r.ammo.x + r.gap, y = r.ammo.y + r.ammoHeader + (i - 1) * (r.ammoRow + 2), w = r.ammo.w - 2 * r.gap, h = r.ammoRow }
                    entries[#entries + 1] = {
                        kind = "ammo", ammo = ammo, model = ammo.model, name = ammo.name, rect = rect,
                        iconBox = squareIn(rect.x, rect.y, rect.h, rect.h, math.max(2, math.floor(rect.h * 0.1))),
                    }
                end
            end
            self._entries = entries
            self:_PlaceIcons()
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

        -- Every rectangle that holds something (a cell, a card, a row, the details...): what is drawn in one must stay in it. For the tests.
        LeafRects = function(self)
            local leaves = {}
            for _, e in ipairs(self._entries) do leaves[#leaves + 1] = { kind = e.kind, rect = e.rect } end
            local r = self._rects
            for slot = 1, Client.GetState().cells do
                local rect = self:_CellRect(slot)
                if rect and not self._bySlot[slot] then leaves[#leaves + 1] = { kind = "empty", rect = rect } end
            end
            leaves[#leaves + 1] = { kind = "usage", rect = r.usage }
            leaves[#leaves + 1] = { kind = "sort", rect = r.sort }
            if r.detail then leaves[#leaves + 1] = { kind = "detail", rect = r.detail } end
            if r.ammo then leaves[#leaves + 1] = { kind = "ammoBox", rect = r.ammo } end
            leaves[#leaves + 1] = { kind = "shelf", rect = r.shelf }
            return leaves
        end,

        -- Drawing --------------------------------------------------------------------------------------------------------------------------------

        Paint = function(self, w, h)
            if not self._rects.grid then self:Rebuild() end
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end
            local radius = r.radius

            -- the top line
            Draw.Box(r.sort.x, r.sort.y, r.sort.w, r.sort.h, self._hover == "sort" and "hover" or "surfaceAlt", "border", radius)

            -- the cells: a frame, dark when empty (the cell a stack was picked up from is empty meanwhile)
            local carried = self._drag and self._drag.started and self._drag.entry.kind == "cell" and self._drag.entry.slot
            for slot = 1, state.cells do
                local rect = self:_CellRect(slot)
                if rect then
                    local filled = self._bySlot[slot] ~= nil and carried ~= slot
                    local fill = self._hover == slot and filled and "hover" or (filled and "surfaceAlt" or "background")
                    Draw.Box(rect.x, rect.y, rect.w, rect.h, fill, "border", radius)
                end
            end

            -- the scrollbar of a long grid
            if r.bar then
                Draw.Box(r.bar.x, r.bar.y, r.bar.w, r.bar.h, "background", nil, math.floor(r.bar.w / 2))
                local span = math.max(1, r.rows - r.visibleRows)
                local thumbH = math.max(math.min(r.bar.h, r.gap * 4), math.floor(r.bar.h * r.visibleRows / r.rows))
                local thumbY = r.bar.y + math.floor((r.bar.h - thumbH) * self._scroll.grid / span)
                Draw.Box(r.bar.x, thumbY, r.bar.w, thumbH, "border", nil, math.floor(r.bar.w / 2))
            end

            -- the strip of the weapons
            if r.shelf.h > 0 then
                Draw.Box(r.shelf.x, r.shelf.y, r.shelf.w, r.shelf.h, "surface", self._dropTarget == "shelf" and "accent" or "border", radius)
            end
            local active = activeClass()
            for _, e in ipairs(self._entries) do
                if e.kind == "tile" then
                    local isActive = active ~= nil and active == e.weapon.class
                    Draw.Box(e.rect.x, e.rect.y, e.rect.w, e.rect.h, self._hover == e and "hover" or "surfaceAlt", isActive and "accent" or "border", radius)
                    if isActive then
                        local c = Theme.Color("accent")
                        surface.SetDrawColor(c.r, c.g, c.b, c.a)
                        surface.DrawOutlinedRect(e.rect.x + 1, e.rect.y + 1, e.rect.w - 2, e.rect.h - 2)
                    end
                end
            end

            -- the ammunition and the details
            if r.ammo then
                Draw.Box(r.ammo.x, r.ammo.y, r.ammo.w, r.ammo.h, "surface", self._dropTarget == "ammo" and "accent" or "border", radius)
                for _, e in ipairs(self._entries) do
                    if e.kind == "ammo" then Draw.Box(e.rect.x, e.rect.y, e.rect.w, e.rect.h, self._hover == e and "hover" or "surfaceAlt", "border", radius) end
                end
                Draw.Box(r.detail.x, r.detail.y, r.detail.w, r.detail.h, "surface", "border", radius)
            end
        end,

        -- The text and the marks over the icons. Every text is cut to the room it has, and drawn only where it fits in height too.
        PaintOver = function(self, w, h)
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end
            local fh, radius = r.fh, r.radius

            -- the top line: what is used
            local usage = "Slots " .. state.usage.slots .. (state.limits.slots > 0 and ("/" .. state.limits.slots) or "") ..
                "   Weight " .. string.format("%.1f", state.usage.weight) .. (state.limits.weight > 0 and ("/" .. state.limits.weight) or "")
            if r.usage.h >= fh then
                Draw.Text(Fit.Text(usage, "fontSmall", r.usage.w - 4), "fontSmall", r.usage.x + 2, r.usage.y + r.usage.h / 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end
            if r.sort.h >= fh then
                Draw.Text("Sort", "fontSmall", r.sort.x + r.sort.w / 2, r.sort.y + r.sort.h / 2, "surfaceText", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end

            local countFont = sizedFont(Fit.FontSize(r.cell, 0.2, 9, 18 * 3))
            local keyFont = sizedFont(Fit.FontSize(r.cardH, 0.36, 9, 16 * 3))
            for _, e in ipairs(self._entries) do
                if e.kind == "cell" then
                    local carried = self._drag and self._drag.started and self._drag.entry == e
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
                                plate.x, plate.y = e.rect.x + e.rect.w - margin - plate.w, e.rect.y + margin
                                Draw.Box(plate.x, plate.y, plate.w, plate.h, "background", nil, 3)
                                Draw.TextFont(text, countFont, plate.x + plate.w / 2, plate.y + plate.h / 2, "text", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                            end
                        end
                    end
                elseif e.kind == "tile" then
                    if not hasModel(e.model) then self:_PaintInitial(e) end
                    local pad = math.max(2, math.floor(e.rect.h * 0.1))
                    -- the number of the key in the game's bar, in a plate at the right
                    local group = groupOf(e.weapon.slot)
                    local number = group >= 0 and tostring(group + 1) or "?"
                    local tw, th = sizeIn(keyFont, number)
                    local plateW = math.max(th + 2, math.min(tw + 8, math.floor(e.rect.w / 3)))
                    local plate = { x = e.rect.x + e.rect.w - pad - plateW, y = e.rect.y + math.floor((e.rect.h - (th + 2)) / 2), w = plateW, h = th + 2 }
                    if plate.h <= e.rect.h and tw <= plate.w then
                        Draw.Box(plate.x, plate.y, plate.w, plate.h, "background", nil, 3)
                        Draw.TextFont(number, keyFont, plate.x + plate.w / 2, plate.y + plate.h / 2, "text", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                    else
                        plate.x = e.rect.x + e.rect.w - pad
                    end
                    local textX = e.iconBox.x + e.iconBox.w + pad + 2
                    local room = plate.x - r.gap - textX
                    if e.rect.h >= fh then
                        Draw.Text(Fit.Text(e.name, "fontSmall", room), "fontSmall", textX, e.rect.y + e.rect.h / 2, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                    end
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

            -- the strip: when there is nothing on it, what it is for (only when the text has the height)
            if #state.weapons == 0 and r.shelf.h >= fh + 4 then
                Draw.Text(Fit.Text("Weapons you carry: drop one here to equip it", "fontSmall", r.shelf.w - 16), "fontSmall",
                    r.shelf.x + r.shelf.w / 2, r.shelf.y + r.shelf.h / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
            end

            if r.ammo then
                if r.ammo.h >= r.ammoHeader then
                    Draw.Text(Fit.Text("Ammunition", "fontSmall", r.ammo.w - 12), "fontSmall", r.ammo.x + 8, r.ammo.y + r.ammoHeader / 2 + 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                end
                if #state.ammo == 0 and r.ammo.h >= r.ammoHeader + fh + 4 then
                    Draw.Text(Fit.Text("None carried", "fontSmall", r.ammo.w - 12), "fontSmall", r.ammo.x + r.ammo.w / 2, r.ammo.y + r.ammo.h / 2 + r.ammoHeader / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                end
                self:_PaintDetail()
            end

            -- the count of what is carried by the mouse
            local drag = self._drag
            if drag and drag.started and drag.count and drag.count > 1 then
                local x, y = self:GetCursor()
                Draw.Text(Fit.Abbreviate(drag.count), "fontSmall", x + 16, y + 16, "text", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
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

        -- What the mouse is over, in words: the name (on two lines if it is long) and a few lines, as many as fit in the box: nothing is drawn
        -- that does not fit in height.
        _PaintDetail = function(self)
            local r, fh = self._rects, self._rects.fh
            local box = r.detail
            local lines = self:_Describe()
            if not lines then
                if box.h >= fh + 8 then
                    Draw.Text(Fit.Text("Point at something to read about it.", "fontSmall", box.w - 16), "fontSmall", box.x + box.w / 2, box.y + box.h / 2, "surfaceTextMuted", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                end
                return
            end
            local x, y, room, bottom = box.x + 8, box.y + 4, box.w - 16, box.y + box.h - 4
            local bodyH = textHeight("fontBody")
            for _, title in ipairs(Fit.Wrap(lines.title, "fontBody", room, 2)) do
                if y + bodyH > bottom then break end
                Draw.Text(title, "fontBody", x, y, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                y = y + bodyH + 1
            end
            for _, line in ipairs(lines) do
                if y + fh > bottom then break end
                Draw.Text(Fit.Text(line, "fontSmall", room), "fontSmall", x, y, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                y = y + fh + 3
            end
        end,

        -- The words about what the mouse is over: { title = ..., lines... }. nil: nothing.
        _Describe = function(self)
            local hover = self._hover
            if type(hover) == "number" then
                local item = self._bySlot[hover]
                if not item then return nil end
                return {
                    title = item.name, item.count .. " in the cell", string.format("%.1f each, %.1f in all", item.weight, item.weight * item.count),
                }
            elseif type(hover) == "table" and hover.kind == "tile" then
                local group = groupOf(hover.weapon.slot)
                return { title = hover.name, group >= 0 and ("Key " .. (group + 1)) or "No key", hover.weapon.class }
            elseif type(hover) == "table" and hover.kind == "ammo" then
                return { title = hover.name .. " ammunition", hover.ammo.count .. " carried" }
            end
            return nil
        end,

        -- The mouse ---------------------------------------------------------------------------------------------------------------------------------

        -- What is under a point: the sort button, an entry of the shelf or of the list, or a cell (its number).
        _Hit = function(self, x, y)
            local r = self._rects
            if not r.grid then return nil end
            if inside(r.sort, x, y) then return "sort" end
            for _, entry in ipairs(self._entries) do
                if (entry.kind == "tile" or entry.kind == "ammo") and inside(entry.rect, x, y) then return entry end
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
            if inside(r.shelf, x, y) then return "shelf" end
            if r.ammo and inside(r.ammo, x, y) then return "ammo" end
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

        OnCursorMoved = function(self, x, y)
            local drag = self._drag
            if drag then
                local slack = self._rects.dragDistance or 5
                if not drag.started and (math.abs(x - drag.x) > slack or math.abs(y - drag.y) > slack) then
                    drag.started = true
                    self:_BeginGhost()
                    self:Rebuild()
                end
                if drag.started then
                    if self._ghost then self._ghost:SetPos(x - self._ghost:GetWide() / 2, y - self._ghost:GetTall() / 2) end
                    local target = (self:_Target(x, y))
                    self._dropTarget = self:_Acceptable(drag, target) and target or nil
                end
                return
            end
            self._hover = self:_Hit(x, y)
        end,

        OnCursorExited = function(self)
            if not self._drag then self._hover = nil end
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
            if not self._drag then return end
            self:CaptureMouse(false)
            self._drag, self._dropTarget = nil, nil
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

            local total = entry.kind == "cell" and entry.item.count or (entry.kind == "ammo" and entry.ammo.count or 1)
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
            self._dropTarget = nil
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

        -- The wheel scrolls what the mouse is over: the shelf, the ammunition, or the grid. What is under the mouse is worked out again.
        OnMouseWheeled = function(self, delta)
            if delta == 0 then return end
            local x, y = self:GetCursor()
            local r = self._rects
            local which = "grid"
            if inside(r.shelf, x, y) then which = "shelf" elseif r.ammo and inside(r.ammo, x, y) then which = "ammo" end
            self._scroll[which] = self._scroll[which] - (delta > 0 and 1 or -1)
            self:Rebuild()
            if self._drag then
                if self._drag.started then
                    local target = (self:_Target(x, y))
                    self._dropTarget = self:_Acceptable(self._drag, target) and target or nil
                end
            else
                self._hover = self:_Hit(x, y)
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
                elseif target == "shelf" then
                    if item.category == "weapons" then Client.UseSlot(item.slot, "equip", 1) end
                elseif target == "ammo" then
                    if item.category == "ammo" then Client.UseSlot(item.slot, "equip", drag.count) end
                elseif target == "outside" then
                    Client.UseSlot(item.slot, "place", drag.count)
                end
            elseif entry.kind == "tile" then
                if target == "cell" then Client.StoreWeapon(entry.weapon.class, slot) end
            elseif entry.kind == "ammo" then
                if target == "cell" then Client.UnequipAmmo(entry.ammo.name, drag.count, slot) end
            end
        end,

        -- Takes a weapon of the shelf in hand.
        _Select = function(self, class)
            local ply = LocalPlayer()
            if not IsValid(ply) then return end
            local weapon = ply:GetWeapon(class)
            if IsValid(weapon) then input.SelectWeapon(weapon) end
        end,

        _Equip = function(self, entry)
            if entry.kind ~= "cell" then return end
            if entry.item.category == "weapons" then Client.UseSlot(entry.item.slot, "equip", 1)
            elseif entry.item.category == "ammo" then Client.UseSlot(entry.item.slot, "equip", entry.item.count) end
        end,

        _Menu = function(self, entry)
            local menu = DermaMenu()
            if entry.kind == "cell" and entry.item then
                for _, action in ipairs(entry.item.actions) do
                    menu:AddOption(action.label, function()
                        Client.UseSlot(entry.item.slot, action.id, action.id == "equip" and entry.item.category == "ammo" and entry.item.count or 1)
                    end)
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
