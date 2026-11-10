-- The panel of the default display: an inventory as the survival games have it, that keeps its proportions at any size.
--
--   [ status: money ... ]
--   [ Hot bar ][ Inventory 9/16 ................ ][ Ammo ][ Chest 5/5 ........ ]
--
-- Each part is a PANEL: a title band (a tick of the accent color, the name, and how many on the right) over a dark recessed body.
--   * Hot bar    the weapons carried, in rows (model, name, key of the game's bar); no limit on the number, the wheel scrolls;
--   * Inventory  a grid of cells of a fixed size, from the top left; a cell has a dark frame, the slot number (#1) and the count (x25) in its
--                corners, the 3D model, and the name on a darker band along the bottom; empty cells are only dark. A slim scrollbar appears when
--                they do not all fit;
--   * Ammo       the ammunition carried, in rows;
--   * Chest      when one is open, a second grid with the same cells, after the ammunition.
-- Nothing is selected: an inventory has nothing to select. What the mouse is over is told by a tooltip beside it (display/cl_info.lua).
-- Things are picked up with the mouse and put down in another cell (an empty one, a stack of the same kind, or a swap in the same
-- inventory). A weapon or a stack of ammunition dropped on the hot bar or the ammunition is equipped, dragged out to a grid it is put away,
-- dragged out of the window an item is put down in the world. Nothing waits for the server (see inventory/cl_inventory.lua).
--
-- NOTHING STICKS OUT, and the proportions stay: the cells have a size of their own (they do not stretch with the window), every size comes
-- from the room and from the screen (cl_fit.lua), every text is cut to its place, a model has the square of its cell, a model that is
-- missing is a letter. Colors are tokens of the theme: the look follows the theme.
--
--   left button   pick up the whole stack    right button  pick up half         Ctrl + left  pick up one
--   double click  equip (or send to the other inventory)     right click  the actions          wheel  scroll what the mouse is over
--   click on a weapon of the hot bar: take it in hand

local Inventory = OGP.Inventory
local Client = Inventory.Client
local Display = Inventory.Display
local Fit = Inventory.Fit

-- Sizes at a screen of 1080 pixels high; they grow and shrink with the screen.
local BASE = { gap = 4, pad = 10, panelGap = 8, body = 6, cellMin = 44, cellMax = 80, drag = 5, lane = 8, radius = 3, list = 150, listMax = 210 }
local DOUBLE_CLICK = 0.35

-- The color role of a category (a thin line on the cell): a role of the theme, never a color.
local CATEGORY_ROLE = { weapons = "danger", ammo = "warning", consumables = "success", props = "accent" }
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

    -- a text with a shadow, as the cells of the games have it: it reads over any model
    local function shadowed(text, font, x, y, token, xAlign, yAlign)
        Draw.TextFont(text, font, x + 1, y + 1, "background", xAlign, yAlign)
        Draw.TextFont(text, font, x, y, token, xAlign, yAlign)
    end

    -- the weapon in the hand
    local function activeClass()
        local ply = LocalPlayer()
        if not IsValid(ply) then return nil end
        local weapon = ply:GetActiveWeapon()
        if IsValid(weapon) and weapon.GetClass then return weapon:GetClass() end
        return nil
    end

    local function outline(rect, token, thickness)
        local c = Theme.Color(token)
        surface.SetDrawColor(c.r, c.g, c.b, c.a)
        for i = 0, (thickness or 1) - 1 do surface.DrawOutlinedRect(rect.x + i, rect.y + i, rect.w - 2 * i, rect.h - 2 * i) end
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
            local GAP, PAD, PGAP, BODY, LANE = px(BASE.gap), px(BASE.pad), px(BASE.panelGap), px(BASE.body), px(BASE.lane)
            local fh = textHeight("fontSmall")
            local r = { fh = fh, gap = GAP, pad = PAD, dragDistance = px(BASE.drag), radius = px(BASE.radius) }

            -- the strip at the top: words about the player (their money...), only when there are some
            local status = Inventory.Status and Inventory.Status.Text() or ""
            local stripH = status ~= "" and (fh + px(10)) or 0
            r.status = stripH > 0 and { x = PAD, y = PAD, w = w - 2 * PAD, h = stripH, text = status } or nil
            local panelsY = PAD + (stripH > 0 and (stripH + PGAP) or 0)
            local panelsH = math.max(0, h - panelsY - PAD)
            local head = math.max(px(24), fh + px(10))
            r.head = head

            -- the panels, side by side: hot bar, inventory, ammunition, and the chest when one is open
            local container = state.container
            local listW = math.min(math.max(px(BASE.list), math.floor(w * 0.17)), px(BASE.listMax), math.floor(w * 0.3))
            local remaining = math.max(1, w - 2 * PAD - 2 * listW - PGAP * (container and 3 or 2))
            local invW = container and math.floor(remaining / 2) or remaining
            local ctrW = container and (remaining - invW) or 0
            local x = PAD
            local function panel(width)
                local p = { x = x, y = panelsY, w = width, h = panelsH }
                p.head = { x = p.x, y = p.y, w = p.w, h = math.min(head, p.h) }
                p.body = { x = p.x, y = p.y + p.head.h, w = p.w, h = math.max(0, p.h - p.head.h) }
                p.inner = { x = p.body.x + BODY, y = p.body.y + BODY, w = math.max(1, p.body.w - 2 * BODY), h = math.max(0, p.body.h - 2 * BODY) }
                x = x + width + PGAP
                return p
            end
            r.panels = { hot = panel(listW), inv = panel(invW), ammo = panel(listW) }
            if container then r.panels.ctr = panel(ctrW) end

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

            -- the rows of the hot bar and of the ammunition: a model, two lines of text
            r.row = math.max(px(46), 2 * fh + px(10))
            r.shelf, r.ammo = r.panels.hot.inner, r.panels.ammo.inner
            r.shelfLines = math.max(0, math.floor((r.shelf.h + 2) / (r.row + 2)))
            r.weaponRows = #weapons
            r.ammoRows = math.max(0, math.floor((r.ammo.h + 2) / (r.row + 2)))

            -- the grids: cells of a size of their own (the number that fits the width, from the left), the same in both grids
            local cellMin, cellMax = px(BASE.cellMin), px(BASE.cellMax)
            local function gridLayout(inner, cells, limit)
                cells = math.max(1, cells)
                local function widthCell(c, room) return math.floor((room - (c - 1) * GAP) / c) end
                local function columnsFor(room)
                    local c = math.max(1, math.floor((room + GAP) / (px(72) + GAP)))
                    while c > 1 and widthCell(c, room) < cellMin do c = c - 1 end
                    while widthCell(c, room) > cellMax do c = c + 1 end
                    return c
                end
                local room = inner.w
                local columns = columnsFor(room)
                local cell = math.max(1, widthCell(columns, room))
                -- the cells do not fit in the height: a scrollbar takes a lane on the right
                local scrolls = math.ceil(cells / columns) * (cell + GAP) - GAP > inner.h
                if scrolls then
                    room = math.max(1, inner.w - LANE - GAP)
                    columns = columnsFor(room)
                    cell = math.max(1, widthCell(columns, room))
                end
                if limit then cell = math.min(cell, limit) end
                local g = { cells = cells, columns = columns, cell = cell, rows = math.ceil(cells / columns) }
                g.visibleRows = math.max(0, math.floor((inner.h + GAP) / (cell + GAP)))
                g.rect = { x = inner.x, y = inner.y, w = inner.w, h = inner.h }
                if scrolls and inner.h > 0 then g.bar = { x = inner.x + inner.w - LANE, y = inner.y, w = LANE, h = inner.h } end
                return g
            end
            local inv = gridLayout(r.panels.inv.inner, state.cells)
            local ctr = container and gridLayout(r.panels.ctr.inner, container.cells)
            if ctr then
                local limit = math.min(inv.cell, ctr.cell)
                inv, ctr = gridLayout(r.panels.inv.inner, state.cells, limit), gridLayout(r.panels.ctr.inner, container.cells, limit)
            end
            r.grid, r.columns, r.cell, r.rows, r.visibleRows, r.bar = inv.rect, inv.columns, inv.cell, inv.rows, inv.visibleRows, inv.bar
            r.gridOffset = 0
            if ctr then
                r.ctr = { grid = ctr.rect, columns = ctr.columns, cell = ctr.cell, offset = 0, rows = ctr.rows, visibleRows = ctr.visibleRows, bar = ctr.bar, cells = ctr.cells }
            end
            -- the text in a cell is small and follows the cell; the name has a band along the bottom when the cell is big enough
            r.cellFont = sizedFont(Fit.FontSize(inv.cell, 0.15, 8, 40))
            local _, th = sizeIn(r.cellFont, "Ag")
            r.cellText = th
            r.nameBand = (inv.cell >= px(52) and th + 4 <= inv.cell * 0.32) and (th + 4) or 0
            return r
        end,

        _CellRect = function(self, slot)
            local r = self._rects
            local index = slot - 1
            local row, column = math.floor(index / r.columns) - self._scroll.grid, index % r.columns
            if row < 0 or row >= r.visibleRows then return nil end
            return { x = r.grid.x + column * (r.cell + r.gap), y = r.grid.y + row * (r.cell + r.gap), w = r.cell, h = r.cell }
        end,

        _SlotAt = function(self, x, y)
            local r = self._rects
            if not r.grid or not inside(r.grid, x, y) or r.cell == 0 then return nil end
            local column = math.floor((x - r.grid.x) / (r.cell + r.gap))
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
            return { x = c.grid.x + column * (c.cell + self._rects.gap), y = c.grid.y + row * (c.cell + self._rects.gap), w = c.cell, h = c.cell }
        end,

        _CtrSlotAt = function(self, x, y)
            local r, c = self._rects, self._rects.ctr
            if not c or not inside(c.grid, x, y) or c.cell == 0 then return nil end
            local column = math.floor((x - c.grid.x) / (c.cell + r.gap))
            local row = math.floor((y - c.grid.y) / (c.cell + r.gap)) + self._scroll.ctr
            if column < 0 or column >= c.columns then return nil end
            local slot = row * c.columns + column + 1
            local rect = self:_CtrRect(slot)
            if not rect or not inside(rect, x, y) or slot > c.cells then return nil end
            return slot
        end,

        -- The model of a cell goes above the band of the name, below the line of the numbers, with a margin.
        _CellIconBox = function(self, rect)
            local r = self._rects
            local top = math.floor(r.cellText * 0.6)
            local band = r.nameBand > 0 and (r.nameBand + 2) or 0
            return squareIn(rect.x, rect.y + top, rect.w, rect.h - top - band, math.max(1, math.floor(rect.w * 0.04)))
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

            -- the hot bar: the weapons that can be seen, in rows
            local function rowRect(inner, i) return { x = inner.x, y = inner.y + i * (r.row + 2), w = inner.w, h = r.row } end
            local iconMargin = math.max(2, math.floor(r.row * 0.08))
            for index, weapon in ipairs(r.weapons) do
                local line = index - 1 - self._scroll.shelf
                if line >= 0 and line < r.shelfLines then
                    local rect = rowRect(r.shelf, line)
                    entries[#entries + 1] = { kind = "tile", weapon = weapon, model = weapon.model, name = weapon.name, rect = rect, iconBox = squareIn(rect.x, rect.y, rect.h, rect.h, iconMargin) }
                end
            end

            -- the ammunition: the rows that can be seen
            for i = 1, r.ammoRows do
                local ammo = state.ammo[i + self._scroll.ammo]
                if not ammo then break end
                local rect = rowRect(r.ammo, i - 1)
                entries[#entries + 1] = { kind = "ammo", ammo = ammo, model = ammo.model, name = ammo.name, rect = rect, iconBox = squareIn(rect.x, rect.y, rect.h, rect.h, iconMargin) }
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

        -- Every rectangle that holds something (a cell, a row, a title...): what is drawn in one must stay in it. For the tests.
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
            end
            for name, p in pairs(r.panels) do leaves[#leaves + 1] = { kind = "head:" .. name, rect = p.head } end
            if r.status then leaves[#leaves + 1] = { kind = "status", rect = r.status } end
            return leaves
        end,

        -- Drawing --------------------------------------------------------------------------------------------------------------------------------

        -- The frame of a cell: a dark outline, a fill a little lighter with something in it, a faint light along the top edge and a thin line of
        -- the color of the category along the bottom. Nothing about the mouse: a cell is not a button.
        _PaintCell = function(self, rect, item, hidden)
            local r = self._rects
            local filled = item ~= nil and not hidden
            Draw.Box(rect.x, rect.y, rect.w, rect.h, filled and "surfaceAlt" or "surface", "border", r.radius)
            if filled then
                local light = Theme.Color("text")
                surface.SetDrawColor(light.r, light.g, light.b, 22)
                surface.DrawRect(rect.x + 2, rect.y + 2, math.max(1, rect.w - 4), 1)
                local c = Theme.Color(CATEGORY_ROLE[item.category] or "textMuted")
                surface.SetDrawColor(c.r, c.g, c.b, 170)
                surface.DrawRect(rect.x + 2, rect.y + rect.h - 3, math.max(1, rect.w - 4), 1)
            end
        end,

        -- A panel: a dark recessed body, and over it a title band with a tick of the accent color.
        _PaintPanel = function(self, p)
            local r = self._rects
            Draw.Box(p.x, p.y, p.w, p.h, "background", "border", r.radius)
            if p.head.h > 0 then
                Draw.Box(p.head.x + 1, p.head.y + 1, p.head.w - 2, p.head.h - 1, "surfaceAlt", nil, 0)
                local c = Theme.Color("accent")
                surface.SetDrawColor(c.r, c.g, c.b, 255)
                local tick = math.max(2, math.floor(p.head.h * 0.12))
                surface.DrawRect(p.head.x + 1, p.head.y + 1, tick, p.head.h - 1)
                local line = Theme.Color("border")
                surface.SetDrawColor(line.r, line.g, line.b, line.a)
                surface.DrawRect(p.head.x + 1, p.head.y + p.head.h - 1, p.head.w - 2, 1)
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
                    local carried = drag and drag.kind == kind and drag.slot == slot
                    self:_PaintCell(rect, items[slot], carried)
                end
            end
            local bar
            if which == "inv" then bar = r.bar else bar = r.ctr.bar end
            if bar then
                local scroll = which == "inv" and self._scroll.grid or self._scroll.ctr
                local rows = which == "inv" and r.rows or r.ctr.rows
                local visible = which == "inv" and r.visibleRows or r.ctr.visibleRows
                Draw.Box(bar.x, bar.y, bar.w, bar.h, "surface", nil, math.floor(bar.w / 2))
                local span = math.max(1, rows - visible)
                local thumbH = math.max(math.min(bar.h, r.gap * 4), math.floor(bar.h * visible / math.max(1, rows)))
                local thumbY = bar.y + math.floor((bar.h - thumbH) * scroll / span)
                Draw.Box(bar.x, thumbY, bar.w, thumbH, "border", nil, math.floor(bar.w / 2))
            end
        end,

        Paint = function(self, w, h)
            if not self._rects.grid then self:Rebuild() end
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end

            if r.status then Draw.Box(r.status.x, r.status.y, r.status.w, r.status.h, "surfaceAlt", "border", r.radius) end
            for _, name in ipairs({ "hot", "inv", "ammo", "ctr" }) do
                if r.panels[name] then self:_PaintPanel(r.panels[name]) end
            end
            self:_PaintGrid("inv")
            if r.ctr then self:_PaintGrid("ctr") end

            -- the rows of the hot bar and of the ammunition
            local active = activeClass()
            for _, e in ipairs(self._entries) do
                if e.kind == "tile" or e.kind == "ammo" then
                    local isActive = e.kind == "tile" and active ~= nil and active == e.weapon.class
                    Draw.Box(e.rect.x, e.rect.y, e.rect.w, e.rect.h, isActive and "hover" or "surfaceAlt", "border", r.radius)
                    if isActive then
                        local c = Theme.Color("accent")
                        surface.SetDrawColor(c.r, c.g, c.b, 255)
                        surface.DrawRect(e.rect.x + 1, e.rect.y + 1, 3, e.rect.h - 2)
                    end
                end
            end
        end,

        -- The text and the marks over the icons. Every text is cut to the room it has, and drawn only where it fits in height too.
        PaintOver = function(self, w, h)
            local r, state = self._rects, Client.GetState()
            if not r.grid then return end
            local fh = r.fh
            local drag = self._drag and self._drag.started and self._drag.entry
            local font = r.cellFont

            -- the strip at the top
            if r.status and r.status.h >= fh then
                Draw.Text(Fit.Text(r.status.text, "fontSmall", r.status.w - 16), "fontSmall", r.status.x + 8, r.status.y + r.status.h / 2, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end

            -- the titles of the panels
            local function title(p, text)
                if p.head.h < fh then return end
                local tick = math.max(2, math.floor(p.head.h * 0.12))
                local x = p.head.x + tick + r.pad
                Draw.Text(Fit.Text(text, "fontSmall", p.head.w - (x - p.head.x) - 6), "fontSmall", x, p.head.y + p.head.h / 2, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
            end
            title(r.panels.hot, "Hot bar")
            local slots = state.limits.slots > 0 and ("/" .. state.limits.slots) or ""
            title(r.panels.inv, "Inventory " .. state.usage.slots .. slots)
            title(r.panels.ammo, "Ammo")
            if r.panels.ctr then title(r.panels.ctr, state.container.name .. " " .. #state.container.items .. "/" .. state.container.cells) end

            -- the slot numbers of the empty cells, faint
            local function numbers(which)
                local cells = which == "inv" and state.cells or r.ctr.cells
                local rectOf = which == "inv" and self._CellRect or self._CtrRect
                local items = which == "inv" and self._bySlot or self._ctrBySlot
                for slot = 1, cells do
                    local rect = rectOf(self, slot)
                    if rect and not items[slot] and r.cellText + 4 <= rect.h then
                        Draw.TextFont(Fit.Text("#" .. slot, nil, rect.w - 6, measureIn(font)), font, rect.x + 3, rect.y + 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                    end
                end
            end
            numbers("inv")
            if r.ctr then numbers("ctr") end

            for _, e in ipairs(self._entries) do
                if e.kind == "cell" or e.kind == "ccell" then
                    if drag ~= e then
                        if not hasModel(e.model) then self:_PaintInitial(e) end
                        -- the name on a darker band along the bottom
                        if r.nameBand > 0 then
                            local band = { x = e.rect.x + 2, y = e.rect.y + e.rect.h - r.nameBand - 3, w = e.rect.w - 4, h = r.nameBand }
                            Draw.Box(band.x, band.y, band.w, band.h, "background", nil, 0)
                            Draw.TextFont(Fit.Text(e.name, nil, band.w - 4, measureIn(font)), font, band.x + band.w / 2, band.y + band.h / 2, "text", TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                        end
                        -- the slot number at the top left, the count at the top right
                        local slotText = Fit.Text("#" .. e.slot, nil, math.floor(e.rect.w * 0.45), measureIn(font))
                        local slotW = sizeIn(font, slotText)
                        shadowed(slotText, font, e.rect.x + 3, e.rect.y + 2, "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                        if e.item.count > 1 then
                            local room = e.rect.w - slotW - 10
                            local count = Fit.Text("x" .. Fit.Abbreviate(e.item.count), nil, room, measureIn(font))
                            shadowed(count, font, e.rect.x + e.rect.w - 3, e.rect.y + 2, "text", TEXT_ALIGN_RIGHT, TEXT_ALIGN_TOP)
                        end
                    end
                elseif e.kind == "tile" then
                    if not hasModel(e.model) then self:_PaintInitial(e) end
                    local textX = e.iconBox.x + e.iconBox.w + r.gap + 2
                    local room = e.rect.x + e.rect.w - textX - 4
                    local group = groupOf(e.weapon.slot)
                    local sub = group >= 0 and ("Key " .. (group + 1)) or "No key"
                    local isActive = activeClass() == e.weapon.class
                    Draw.Text(Fit.Text(e.name, "fontSmall", room), "fontSmall", textX, e.rect.y + e.rect.h / 2 - 1, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
                    Draw.Text(Fit.Text(isActive and "In hand" or sub, "fontSmall", room), "fontSmall", textX, e.rect.y + e.rect.h / 2 + 1, isActive and "accent" or "surfaceTextMuted", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                elseif e.kind == "ammo" then
                    local textX = e.iconBox.x + e.iconBox.w + r.gap + 2
                    local room = e.rect.x + e.rect.w - textX - 4
                    Draw.Text(Fit.Text(e.name, "fontSmall", room), "fontSmall", textX, e.rect.y + e.rect.h / 2 - 1, "surfaceText", TEXT_ALIGN_LEFT, TEXT_ALIGN_BOTTOM)
                    Draw.Text(Fit.Text("x" .. Fit.Abbreviate(e.ammo.count), "fontSmall", room), "fontSmall", textX, e.rect.y + e.rect.h / 2 + 1, "text", TEXT_ALIGN_LEFT, TEXT_ALIGN_TOP)
                end
                if not hasModel(e.model) and (e.kind == "ammo") then self:_PaintInitial(e) end
            end

            -- where a drop would land
            if self._dropTarget == "shelf" then outline(r.panels.hot.body, "accent", 2) end
            if self._dropTarget == "ammo" then outline(r.panels.ammo.body, "accent", 2) end
            if self._dropCell then
                local rect = self._dropCell.side == "inv" and self:_CellRect(self._dropCell.slot) or self:_CtrRect(self._dropCell.slot)
                if rect then outline(rect, "accent", 2) end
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

        -- What is under a point: an entry of the hot bar, of the ammunition or of the chest, or a cell (its number).
        _Hit = function(self, x, y)
            local r = self._rects
            if not r.grid then return nil end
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
            if inside(r.panels.hot.body, x, y) then return "shelf" end
            if inside(r.panels.ammo.body, x, y) then return "ammo" end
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
            if target == "cell" or target == "ccell" then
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

        -- The wheel scrolls what the mouse is over: the hot bar, the ammunition, the chest, or the inventory. What is under the mouse is worked
        -- out again.
        OnMouseWheeled = function(self, delta)
            if delta == 0 then return end
            local x, y = self:GetCursor()
            local r = self._rects
            local which = "grid"
            if inside(r.panels.hot.body, x, y) then which = "shelf"
            elseif inside(r.panels.ammo.body, x, y) then which = "ammo"
            elseif r.panels.ctr and inside(r.panels.ctr.body, x, y) then which = "ctr" end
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

        -- Takes a weapon of the hot bar in hand.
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
