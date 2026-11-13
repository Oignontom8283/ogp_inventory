-- The panel of the default display: an inventory as the survival games have it, that keeps its proportions at any size.
--
--   [ info block: the player ........................................ money, slots ]
--   [ Hot bar ][ Inventory 9/30 ................................... ][ Ammo ]
--   [ keys: Drag move, Right drag half, Ctrl one, Double click equip ]
--
-- With a chest open, the block of the player covers what is the player's (the hot bar, the ammunition, the inventory) and the block of the
-- chest is over the chest, which has the right side:
--
--   [ info: the player .............................. ][ info: the chest ....... ]
--   [ Hot bar ][ Inventory 9/30 ........ ]             [ Storage 5/18 .......... ]
--   [ Ammo    ][                         ]             [                        ]
--
-- Each part is a PANEL: a title band (a square of the color of what it holds, the name, how many) over a dark well. In the well:
--   * the cells of the inventory (and of the chest): 76 px at 1080p, never bigger, never different from one grid to the other; a window that
--     is bigger shows more columns. A cell has a 2 px frame, a lighter band along the top with its number (#1) and its count (x25), the icon of
--     its model in the middle (the control the game draws a model's icon with, as the games' own storage windows do), a darker lower part, and
--     the name on a darker band along the bottom, over a thin line of the color of its category. An empty cell is only darker;
--   * the weapons (hot bar) and the ammunition, in rows with the edges of glass: a light outline, a translucent body, a hollow for the icon.
-- Nothing is selected and nothing lights up under the mouse: an inventory has nothing to select. What the mouse is over is told by a tooltip
-- beside it (display/cl_info.lua). Colors are tokens of the theme (plus black and light alphas), so the look follows the theme.
--
--   left button   pick up the whole stack    right button  pick up half         Ctrl + left  pick up one
--   double click  equip (or send to the other inventory)     right click  the actions          wheel  scroll what the mouse is over
--   click on a weapon of the hot bar: take it in hand

local Inventory = OGP.Inventory
local Client = Inventory.Client
local Display = Inventory.Display
local Fit = Inventory.Fit
local Skin = Inventory.Skin

-- Sizes at a screen of 1080 pixels high; they grow and shrink with the screen.
local BASE = { margin = 8, top = 10, gap = 8, cellGap = 5, cell = 76, cellMin = 44, cellWide = 64, drag = 5, lane = 8, side = 184, info = 50, foot = 36, row = 48 }
local DOUBLE_CLICK = 0.35
local MAX_ICONS = 160 -- icons kept for reuse; more than that are given up when they are not shown

-- The color role of a category (a thin line on the cell): a role of the theme, never a color.
local CATEGORY_ROLE = { weapons = "danger", ammo = "warning", consumables = "success", props = "accent" }

-- The colors of the inventory. They do not follow the colors of the theme: an inventory is drawn like the storage windows of the games it comes
-- from (dark greys, two tones, white text, a few colors for what things are), and on a theme whose controls are light it would be a grey that
-- is wrong. The theme still gives the fonts. (A theme that wants another look can replace this table: OGP.Inventory.Palette.)
Inventory.Palette = Inventory.Palette or {
    win = Color(75, 75, 75),        -- under everything
    head = Color(45, 45, 45),       -- the bar of the window, the title of a panel
    surface = Color(45, 45, 45),    -- a panel, an empty cell
    surfaceAlt = Color(75, 75, 75), -- a cell with something in it
    info = Color(60, 60, 60),       -- the blocks of information: lighter than a panel, a plate that does nothing
    background = Color(30, 30, 30), -- the well a panel's content sits in
    text = Color(242, 242, 242), textMuted = Color(155, 155, 155),
    surfaceText = Color(242, 242, 242), surfaceTextMuted = Color(155, 155, 155),
    success = Color(127, 174, 82), warning = Color(217, 164, 65), danger = Color(204, 90, 64), accent = Color(93, 159, 212),
}
local PAL = Inventory.Palette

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

local function shiftDown()
    return (KEY_LSHIFT and input.IsKeyDown(KEY_LSHIFT)) or (KEY_RSHIFT and input.IsKeyDown(KEY_RSHIFT)) or false
end

-- The kind of entry a place of the window holds (what _Target says): a cell, a cell of the chest, the hot bar, the ammunition.
local KIND_OF_TARGET = { cell = "cell", ccell = "ccell", shelf = "tile", ammo = "ammo" }

-- A sweep with shift takes what belongs to the side it started on: the player's (the inventory, the hot bar and the ammunition, one side
-- across which the sweep goes on) or the chest's. With a chest open, the player's things go to the chest and the chest's to the player; without
-- one, what is in the inventory is equipped and what is carried is put away. A weapon or a kind of ammunition is moved once per sweep, wherever
-- it is when the mouse meets it again: nothing goes back and forth.
local function sweepGroup(kind)
    if kind == "ccell" then return "ctr" end
    return "player"
end

-- Calls fn(x, y) at the points of the segment from (x0, y0) to (x1, y1), every `step` pixels and at its end: a mouse that moves fast skips
-- cells between two events; this goes over them.
local function along(x0, y0, x1, y1, step, fn)
    local dx, dy = x1 - x0, y1 - y0
    local n = math.max(1, math.ceil(math.sqrt(dx * dx + dy * dy) / math.max(1, step)))
    for i = 1, n do fn(x0 + dx * i / n, y0 + dy * i / n) end
end

-- How many there are in what an entry shows (a cell, a weapon, a kind of ammunition).
local function totalOf(entry)
    if entry.kind == "cell" or entry.kind == "ccell" then return entry.item.count end
    if entry.kind == "ammo" then return entry.ammo.count end
    return 1
end

-- The entry carried by the mouse when all of it is (its place shows nothing meanwhile); nil when there is none, or only a part of it.
local function carriedWhole(drag)
    if not (drag and drag.started) then return nil end
    if (drag.count or 0) < totalOf(drag.entry) then return nil end
    return drag.entry
end

-- The slot of a weapon as a group: a whole number from 0, or -1 (shown as "?", last) for anything else (nothing, negative, not a number, absurd).
local function groupOf(slot)
    local n = tonumber(slot)
    if not n or n ~= n or n < 0 or n > 99 then return -1 end
    return math.floor(n)
end

-- What is in a cell is still what the mouse picked up: the same item, or the same stack of the same thing (an item the client only foresaw gets
-- the server's own id when the server answers, maybe while the mouse carries it).
local function sameThing(item, picked)
    if not item or not picked then return false end
    if item.id == picked.id then return true end
    if item.class ~= picked.class or item.name ~= picked.name or item.category ~= picked.category then return false end
    -- the same stack; or, for what was only foreseen, the same thing (its stack key was the client's guess, the server has its own)
    return (picked.stack ~= nil and item.stack == picked.stack) or string.sub(tostring(picked.id), 1, 1) == "~"
end

local function snapshot(item)
    return item and { id = item.id, stack = item.stack, class = item.class, name = item.name, category = item.category } or nil
end

local function positionOf(pos)
    local n = tonumber(pos)
    if not n or n ~= n or n == math.huge or n == -math.huge then return 0 end
    return n
end

local function square(x, y, w, h, margin)
    local size = math.max(1, math.min(w, h) - 2 * margin)
    return { x = x + math.floor((w - size) / 2), y = y + math.floor((h - size) / 2), w = size, h = size }
end

function Inventory.DefinePanel(ui)
    if ui.Components.Exists("InventoryPanel") then return end
    if Inventory.DefineBust then Inventory.DefineBust(ui) end
    if Inventory.DefineCard then Inventory.DefineCard(ui) end
    local Theme, Components, Draw = ui.Theme, ui.Components, ui.Draw

    local function textHeight(token)
        local _, h = Draw.TextSize("Ag", token)
        return h
    end

    -- a font of the theme at a size that follows the room
    local function sizedFont(size, token) return Theme.FontSized(token or "fontSmall", size) end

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

    -- a color of the theme, at an alpha (or the same color: no alpha)
    local function palette(token) return PAL[token] or palette(token) end
    local function tint(token, alpha)
        local c = palette(token)
        return Color(c.r, c.g, c.b, alpha or c.a)
    end

    -- texts: a font token of the theme, a color of the palette
    local function put(text, fontToken, x, y, token, xAlign, yAlign)
        return draw.SimpleText(text, Theme.Font(fontToken), x, y, palette(token), xAlign, yAlign)
    end
    local function putFont(text, fontName, x, y, token, xAlign, yAlign)
        return draw.SimpleText(text, fontName, x, y, palette(token), xAlign, yAlign)
    end

    -- a text with a shadow, as the cells of the games have it: it reads over any model
    local function shadowed(text, font, x, y, token, xAlign, yAlign)
        draw.SimpleText(text, font, x + 1, y + 1, Color(0, 0, 0, 215), xAlign, yAlign)
        draw.SimpleText(text, font, x, y, tint(token), xAlign, yAlign)
    end

    -- a rounded plate: an outline of `bw` pixels in a color, a fill inside it
    local function plate(x, y, w, h, radius, fill, border, bw)
        bw = bw or 1
        if border then draw.RoundedBox(radius, x, y, w, h, border) end
        if fill then draw.RoundedBox(math.max(0, radius - bw), x + (border and bw or 0), y + (border and bw or 0), w - (border and 2 * bw or 0), h - (border and 2 * bw or 0), fill) end
    end

    -- the weapon in the hand
    local function activeClass()
        local ply = LocalPlayer()
        if not IsValid(ply) then return nil end
        local weapon = ply:GetActiveWeapon()
        if IsValid(weapon) and weapon.GetClass then return weapon:GetClass() end
        return nil
    end

    local function outline(rect, color, thickness)
        surface.SetDrawColor(color.r, color.g, color.b, color.a)
        for i = 0, (thickness or 1) - 1 do surface.DrawOutlinedRect(rect.x + i, rect.y + i, rect.w - 2 * i, rect.h - 2 * i) end
    end

    local COIN = Material and Material("icon16/coins.png") or nil

    -- colors that do not change: made once, not at every frame
    local C_FRAME = Color(0, 0, 0, 235)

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

        -- A block of information: the rectangle, its content (what Inventory.Header says), and where each part goes, as the mock-up has it.
        _InfoBlock = function(self, rect, kind, subject, px)
            local data = Inventory.Header.Build(kind, subject)
            local block = { rect = rect, kind = kind, data = data }
            local pad = px(4)
            local size = math.max(1, rect.h - 2 * pad)
            block.icon = { x = rect.x + px(6), y = rect.y + pad, w = size, h = size }
            block.chipFont = Skin.Font(px(11.5), 600)
            block.titleFont = Skin.Font(px(16.5), 700)
            block.subFont = Skin.Font(px(11.5), 500)
            local chipH = math.min(px(24), math.max(1, rect.h - 2 * px(4)))
            local cx = rect.x + rect.w - px(10)
            block.textX = block.icon.x + block.icon.w + px(10)
            block.chips = {}
            for _, chip in ipairs(data.chips) do
                local tw = Skin.Measure(block.chipFont, chip.text)
                local cw = tw + px(20) + (chip.icon and px(16) or 0)
                if cx - cw < block.textX + px(80) then break end -- keep room for the name
                cx = cx - cw
                block.chips[#block.chips + 1] = { x = cx, y = rect.y + math.floor((rect.h - chipH) / 2), w = cw, h = chipH, text = chip.text, icon = chip.icon, color = chip.color }
                cx = cx - px(8)
            end
            block.textRoom = math.max(0, cx - block.textX - px(4))
            return block
        end,

        -- All the rectangles, from the size of the panel, of the screen, the font and what there is to show.
        _Layout = function(self, w, h)
            local state = Client.GetState()
            local scale = screenScale()
            local function px(n) return math.max(1, math.floor(n * scale + 0.5)) end
            local M, GAP, CELLGAP, LANE = px(BASE.margin), px(BASE.gap), px(BASE.cellGap), px(BASE.lane)
            local _, fh = Skin.Measure(Skin.Font(px(11), 500), "Ag")
            local r = { fh = fh, gap = CELLGAP, pad = M, blockGap = GAP, dragDistance = px(BASE.drag), radius = px(6), px = px }

            local container = state.container
            local infoH = px(BASE.info)
            local footH = px(BASE.foot)
            local top, bottom = px(BASE.top), math.max(px(BASE.top), h - footH)
            r.footer = { x = M, y = bottom, w = w - 2 * M, h = h - bottom }

            local side = math.min(px(BASE.side), math.floor(w * 0.22))
            local panelsY = top + infoH + GAP
            local panelsH = math.max(0, bottom - panelsY)
            local head = px(30)
            r.head = head
            local well = px(4)

            local function panel(x, y, pw, ph)
                local p = { x = x, y = y, w = pw, h = ph }
                p.head = { x = x, y = y, w = pw, h = math.min(head, ph) }
                p.body = { x = x, y = y + p.head.h, w = pw, h = math.max(0, ph - p.head.h) }
                p.well = { x = x + px(2) + well, y = p.body.y + well, w = math.max(1, pw - 2 * (px(2) + well)), h = math.max(0, p.body.h - px(2) - 2 * well) }
                p.inner = { x = p.well.x + px(6), y = p.well.y + px(6), w = math.max(1, p.well.w - px(12)), h = math.max(0, p.well.h - px(12)) }
                return p
            end

            local subjectPlayer = { kind = "player" }
            if not container then
                r.infos = { self:_InfoBlock({ x = M, y = top, w = w - 2 * M, h = infoH }, "player", subjectPlayer, px) }
                local mid = math.max(1, w - 2 * M - 2 * side - 2 * GAP)
                r.panels = {
                    hot = panel(M, panelsY, side, panelsH),
                    inv = panel(M + side + GAP, panelsY, mid, panelsH),
                    ammo = panel(M + side + GAP * 2 + mid, panelsY, side, panelsH),
                }
            else
                local free = math.max(2, w - 2 * M - side - 2 * GAP)
                local gw = math.floor(free / 2)
                local ix, dx = M + side + GAP, M + side + GAP + gw + GAP
                r.infos = {
                    self:_InfoBlock({ x = M, y = top, w = side + GAP + gw, h = infoH }, "player", subjectPlayer, px),
                    self:_InfoBlock({ x = dx, y = top, w = free - gw, h = infoH }, "container", container, px),
                }
                local hotH = math.floor(panelsH * 0.52)
                r.panels = {
                    hot = panel(M, panelsY, side, hotH),
                    ammo = panel(M, panelsY + hotH + GAP, side, math.max(0, panelsH - hotH - GAP)),
                    inv = panel(ix, panelsY, gw, panelsH),
                    ctr = panel(dx, panelsY, free - gw, panelsH),
                }
            end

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
            r.row = math.max(px(BASE.row), 2 * fh + px(10))
            r.rowGap = px(6)
            r.shelf, r.ammo = r.panels.hot.inner, r.panels.ammo.inner
            r.shelfLines = math.max(0, math.floor((r.shelf.h + r.rowGap) / (r.row + r.rowGap)))
            r.weaponRows = #weapons
            r.ammoRows = math.max(0, math.floor((r.ammo.h + r.rowGap) / (r.row + r.rowGap)))

            -- the grids: cells of a size of their own, the same in both grids; the columns are the ones that leave no ragged last row when
            -- there are some that fit, else as many as fit
            local cellMax, cellMin, cellWide = px(BASE.cell), px(BASE.cellMin), px(BASE.cellWide)
            local function gridLayout(inner, cells, limit)
                cells = math.max(1, cells)
                local function widthCell(c, room) return math.floor((room - (c - 1) * CELLGAP) / c) end
                local function columnsFor(room)
                    local best
                    for c = 4, 10 do
                        if cells % c == 0 and widthCell(c, room) >= cellWide then best = c end
                    end
                    best = best or math.max(1, math.floor((room + CELLGAP) / (cellMax + CELLGAP)))
                    while best > 1 and widthCell(best, room) < cellMin do best = best - 1 end
                    return best
                end
                local room = inner.w
                local columns = columnsFor(room)
                local cell = math.max(1, math.min(cellMax, widthCell(columns, room)))
                -- the cells do not fit in the height: a scrollbar takes a lane on the right (the cells do not shrink for that)
                local scrolls = math.ceil(cells / columns) * (cell + CELLGAP) - CELLGAP > inner.h
                if scrolls then
                    room = math.max(1, inner.w - LANE - CELLGAP)
                    columns = columnsFor(room)
                    cell = math.max(1, math.min(cellMax, widthCell(columns, room)))
                end
                if limit then cell = math.min(cell, limit) end
                local g = { cells = cells, columns = columns, cell = cell, rows = math.ceil(cells / columns) }
                g.visibleRows = math.max(0, math.floor((inner.h + CELLGAP) / (cell + CELLGAP)))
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
            -- the bands of a cell and its texts follow the cell (the mock-up's proportions); the name has its band when the cell is big enough
            local cell = inv.cell
            r.numberFont, r.countFont, r.nameFont = Skin.Font(cell * 0.14, 500), Skin.Font(cell * 0.15, 700), Skin.Font(cell * 0.145, 600)
            local _, th = Skin.Measure(r.nameFont, "Ag")
            r.cellText = th
            r.topBand = math.floor(cell * 0.27 + 0.5)
            r.nameBand = (cell >= px(52)) and math.max(th + 2, math.floor(cell * 0.20 + 0.5)) or 0
            r.frame = math.max(1, px(2))
            r.cellRadius = px(6)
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

        -- The icon of a cell: the box the storage windows of the Workshop give it, the cell less a margin of 10/79 of its side (the number,
        -- the count and the name are drawn over it).
        _CellIconBox = function(self, rect)
            return square(rect.x, rect.y, rect.w, rect.h, math.max(2, math.floor(rect.w * 10 / 79 + 0.5)))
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
                if item.slot ~= nil then self._bySlot[item.slot] = item end -- (an item always has a cell; a guard against a bad description)
                local rect = item.slot ~= nil and self:_CellRect(item.slot) or nil
                if rect then
                    entries[#entries + 1] = { kind = "cell", slot = item.slot, item = item, model = item.model, name = Inventory.NiceName(item.name, item.class), rect = rect, iconBox = self:_CellIconBox(rect) }
                end
            end
            if r.ctr then
                for _, item in ipairs(state.container.items) do
                    self._ctrBySlot[item.slot] = item
                    local rect = self:_CtrRect(item.slot)
                    if rect then
                        entries[#entries + 1] = { kind = "ccell", slot = item.slot, item = item, model = item.model, name = Inventory.NiceName(item.name, item.class), rect = rect, iconBox = self:_CellIconBox(rect) }
                    end
                end
            end

            -- the hot bar and the ammunition: the rows that can be seen
            local function rowRect(inner, i) return { x = inner.x, y = inner.y + i * (r.row + r.rowGap), w = inner.w, h = r.row } end
            local function wellOf(rect)
                local size = math.max(1, math.min(rect.h, rect.w) - 2 * r.px(5))
                return { x = rect.x + r.px(5), y = rect.y + r.px(5), w = size, h = size }
            end
            local function iconOf(rect)
                local size = math.max(1, math.min(rect.h, rect.w) - 2 * r.px(7))
                return { x = rect.x + r.px(7), y = rect.y + r.px(7), w = size, h = size }
            end
            for index, weapon in ipairs(r.weapons) do
                local line = index - 1 - self._scroll.shelf
                if line >= 0 and line < r.shelfLines then
                    local rect = rowRect(r.shelf, line)
                    entries[#entries + 1] = { kind = "tile", weapon = weapon, model = weapon.model, name = weapon.name, rect = rect, iconBox = iconOf(rect), well = wellOf(rect) }
                end
            end
            for i = 1, r.ammoRows do
                local ammo = state.ammo[i + self._scroll.ammo]
                if not ammo then break end
                local rect = rowRect(r.ammo, i - 1)
                entries[#entries + 1] = { kind = "ammo", ammo = ammo, model = ammo.model, name = ammo.name, rect = rect, iconBox = iconOf(rect), well = wellOf(rect) }
            end
            self._entries = entries
            self:_PlaceIcons()
            self:_PlaceBust()
            self:_UpdateTooltip()
        end,

        -- One icon of the game for each model shown, in the box of its cell. An icon belongs to what it shows (a cell, a weapon, a kind of
        -- ammunition), not to a rank in the list: when a weapon goes, the others keep their icons and nothing is loaded again. Icons of what is
        -- not shown are hidden, and given up when there are many. The control is ModelImage, the one that draws the image the game made of the
        -- model (lower case path, no frame): the way the storage windows of the Workshop draw theirs.
        _PlaceIcons = function(self)
            local used = {}
            local whole = carriedWhole(self._drag)
            local dragging = whole and entryKey(whole)
            local function place(key, model, box, visible)
                used[key] = true
                local icon = self._iconPool[key]
                if not icon then
                    icon = vgui.Create("ModelImage", self)
                    icon:SetMouseInputEnabled(false)
                    self._iconPool[key] = icon
                    self._poolSize = self._poolSize + 1
                end
                if icon:GetWide() ~= box.w or icon:GetTall() ~= box.h then icon:SetSize(box.w, box.h) end
                local ix, iy = icon:GetPos()
                if ix ~= box.x or iy ~= box.y then icon:SetPos(box.x, box.y) end
                if icon.OGPModel ~= model then
                    icon:SetModel(string.lower(model))
                    icon.OGPModel = model
                    Inventory.EnsureIcon(icon, model)
                end
                icon:SetVisible(visible)
            end
            for _, entry in ipairs(self._entries) do
                if hasModel(entry.model) then
                    entry.icon = entry.iconBox
                    place(entryKey(entry), entry.model, entry.icon, dragging ~= entryKey(entry))
                end
            end
            -- the icon of a chest, in its block of information
            for _, info in ipairs(self._rects.infos or {}) do
                if info.kind == "container" and hasModel(info.data.model) then
                    local box = square(info.icon.x, info.icon.y, info.icon.w, info.icon.h, math.max(2, math.floor(info.icon.w * 0.1)))
                    place("info:chest", info.data.model, box, true)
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

        -- The head and shoulders of the player, in the block of information (only when the block is the player's and the game can show it).
        _PlaceBust = function(self)
            local info
            for _, block in ipairs(self._rects.infos or {}) do
                if block.kind == "player" then info = block end
            end
            local want = info ~= nil and info.data.bust and Components.Exists("InventoryBust")
            if not want then
                if IsValid(self._bust) then self._bust:SetVisible(false) end
                return
            end
            if not IsValid(self._bust) then self._bust = ui.Create("InventoryBust", self) end
            local box = square(info.icon.x, info.icon.y, info.icon.w, info.icon.h, 1)
            self._bust:SetPos(box.x, box.y)
            self._bust:SetSize(box.w, box.h)
            self._bust:SetPlayer(info.data.bust)
            self._bust:SetVisible(true)
            info.bustBox = box
        end,

        PerformLayout = function(self) self:Rebuild() end,

        -- Every rectangle that holds something (a cell, a row, a block, the footer...): what is drawn in one must stay in it. For the tests.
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
            for _, info in ipairs(r.infos) do leaves[#leaves + 1] = { kind = "info:" .. info.kind, rect = info.rect } end
            leaves[#leaves + 1] = { kind = "footer", rect = r.footer }
            return leaves
        end,

        -- Drawing --------------------------------------------------------------------------------------------------------------------------------
        -- Everything as the mock-up draws it (see cl_skin.lua for the colors and the fonts).

        -- A cell: a 2 px frame, the fill, and for a cell with something in it the two tones: the band at the top as it is, everything under it
        -- darker, the band of the name darker still, and a thin line of the color of the category along the bottom. An empty cell is only
        -- darker. Nothing about the mouse: a cell is not a button.
        _PaintCell = function(self, rect, item, hidden)
            local r, P = self._rects, Skin.Palette
            local bw, rad = r.frame, r.cellRadius
            local filled = item ~= nil and not hidden
            Skin.Plate(rect.x, rect.y, rect.w, rect.h, rad, filled and P.cell or P.cellEmpty, P.edge, bw)
            if not filled then return end
            local ix, iy, iw, ih = rect.x + bw, rect.y + bw, rect.w - 2 * bw, rect.h - 2 * bw
            local irad = math.max(0, rad - bw)
            draw.RoundedBoxEx(irad, ix, rect.y + r.topBand, iw, iy + ih - (rect.y + r.topBand), P.cellLow, false, false, true, true)
            if r.nameBand > 0 then
                draw.RoundedBoxEx(irad, ix, rect.y + rect.h - bw - r.nameBand, iw, r.nameBand, P.cellName, false, false, true, true)
            end
            local c = P[CATEGORY_ROLE[item.category] or "muted"] or P.muted
            surface.SetDrawColor(c.r, c.g, c.b, 255)
            surface.DrawRect(ix + 1, iy + ih - 2, math.max(1, iw - 2), 2)
        end,

        -- A panel: a plate with a 2 px frame, its title band (a small square of the color of what it holds, the name, how many), the hollow its
        -- content sits in.
        _PaintPanel = function(self, p, role)
            local r, P = self._rects, Skin.Palette
            local bw = r.frame
            Skin.Plate(p.x, p.y, p.w, p.h, r.px(8), P.panel, P.edge, bw)
            if p.head.h > 0 then
                surface.SetDrawColor(P.line.r, P.line.g, P.line.b, 255)
                surface.DrawRect(p.x + bw, p.head.y + p.head.h - 1, p.w - 2 * bw, 1)
                local size = r.px(11)
                draw.RoundedBox(r.px(3), p.x + r.px(10), p.head.y + math.floor((p.head.h - size) / 2), size, size, P[role] or P.accent)
            end
            if p.well.h > 0 then draw.RoundedBox(r.px(3), p.well.x, p.well.y, p.well.w, p.well.h, P.well) end
        end,

        _PaintGrid = function(self, which)
            local r, state, P = self._rects, Client.GetState(), Skin.Palette
            local drag = carriedWhole(self._drag)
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
                draw.RoundedBox(math.floor(bar.w / 2), bar.x, bar.y, bar.w, bar.h, P.head)
                local span = math.max(1, rows - visible)
                local thumbH = math.max(math.min(bar.h, r.gap * 4), math.floor(bar.h * visible / math.max(1, rows)))
                local thumbY = bar.y + math.floor((bar.h - thumbH) * scroll / span)
                draw.RoundedBox(math.floor(bar.w / 2), bar.x, thumbY, bar.w, thumbH, P.thumb)
            end
        end,

        -- The small tag "IN HAND" at the top right of the row of the weapon in the hand. nil: not that weapon, or no room for it.
        _HandTag = function(self, e)
            if e.kind ~= "tile" or activeClass() ~= e.weapon.class then return nil end
            local r = self._rects
            local font = Skin.Font(r.px(9), 700)
            local tw = Skin.Measure(font, "IN HAND")
            local w, h = tw + r.px(12), r.px(15)
            if w > e.rect.w * 0.5 or h > e.rect.h * 0.5 then return nil end
            return { x = e.rect.x + e.rect.w - w - r.px(8), y = e.rect.y + r.px(8), w = w, h = h, font = font }
        end,

        -- A row of the hot bar or of the ammunition, with the edges of glass: a light outline, a translucent body, a thin light along the top,
        -- the lower half darker, a hollow for the icon.
        _PaintRow = function(self, e)
            local r, P = self._rects, Skin.Palette
            local rect, rad = e.rect, r.px(8)
            Skin.Plate(rect.x, rect.y, rect.w, rect.h, rad, P.rowFill, P.rowEdge, 1)
            local lower = math.floor(rect.h * 0.55)
            draw.RoundedBoxEx(math.max(0, rad - 1), rect.x + 1, rect.y + lower, rect.w - 2, rect.h - lower - 1, P.rowLow, false, false, true, true)
            surface.SetDrawColor(P.rowLight.r, P.rowLight.g, P.rowLight.b, 255)
            surface.DrawRect(rect.x + rad, rect.y + 1, math.max(1, rect.w - 2 * rad), 1)
            local well = e.well
            Skin.Plate(well.x, well.y, well.w, well.h, r.px(5), P.hollow, P.hollowEdge, 1)
            local tag = self:_HandTag(e)
            if tag then draw.RoundedBox(math.floor(tag.h / 2), tag.x, tag.y, tag.w, tag.h, P.hand) end
        end,

        _PaintInfo = function(self, info)
            local r, P = self._rects, Skin.Palette
            Skin.Plate(info.rect.x, info.rect.y, info.rect.w, info.rect.h, r.px(6), P.info, P.infoEdge, 1)
            Skin.Plate(info.icon.x, info.icon.y, info.icon.w, info.icon.h, r.px(6), P.cellEmpty, P.edge, 1)
            for _, chip in ipairs(info.chips) do
                Skin.Plate(chip.x, chip.y, chip.w, chip.h, math.floor(chip.h / 2), P.head, P.edge, 1)
            end
        end,

        Paint = function(self, w, h)
            if not self._rects.grid then self:Rebuild() end
            local r = self._rects
            if not r.grid then return end
            draw.RoundedBoxEx(r.px(6), 0, 0, w, h, Skin.Palette.win, false, false, true, true)
            for _, info in ipairs(r.infos) do self:_PaintInfo(info) end
            self:_PaintPanel(r.panels.hot, "danger")
            self:_PaintPanel(r.panels.inv, "accent")
            self:_PaintPanel(r.panels.ammo, "warning")
            if r.panels.ctr then self:_PaintPanel(r.panels.ctr, "success") end
            self:_PaintGrid("inv")
            if r.ctr then self:_PaintGrid("ctr") end
            for _, e in ipairs(self._entries) do
                if e.kind == "tile" or e.kind == "ammo" then self:_PaintRow(e) end
            end
        end,

        -- The texts and the marks over the icons. Every text is cut to the room it has.
        PaintOver = function(self, w, h)
            local r, state, P = self._rects, Client.GetState(), Skin.Palette
            if not r.grid then return end
            local px = r.px
            local drag = carriedWhole(self._drag)

            -- the blocks of information: the name, the line under it, the chips (a coin, then the words)
            for _, info in ipairs(r.infos) do
                local data = info.data
                if info.textRoom > 0 then
                    Skin.Text(Skin.Fit(data.title, info.titleFont, info.textRoom), info.titleFont, info.textX, info.rect.y + math.floor(info.rect.h * 0.37), P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                    if data.subtitle ~= "" then
                        Skin.Text(Skin.Fit(data.subtitle, info.subFont, info.textRoom), info.subFont, info.textX, info.rect.y + math.floor(info.rect.h * 0.70), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                    end
                end
                for _, chip in ipairs(info.chips) do
                    local tx = chip.x + px(10)
                    if chip.icon and COIN then
                        local size = px(14)
                        surface.SetDrawColor(255, 255, 255, 255)
                        surface.SetMaterial(COIN)
                        surface.DrawTexturedRect(chip.x + px(8), chip.y + math.floor((chip.h - size) / 2), size, size)
                        tx = chip.x + px(26)
                    end
                    Skin.Text(chip.text, info.chipFont, tx, chip.y + chip.h / 2, chip.color and (P[chip.color] or P.text) or P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                end
            end

            -- the titles of the panels, and how many on the right
            local titleFont, countFont = Skin.Font(px(13.5), 600), Skin.Font(px(12), 500)
            local function title(p, text, count)
                if p.head.h < px(14) then return end
                local x, cy = p.x + px(30), p.head.y + p.head.h / 2
                local room = p.w - px(30) - px(10)
                if count then
                    local cw = Skin.Measure(countFont, count)
                    if cw < room * 0.4 then
                        Skin.Text(count, countFont, p.x + p.w - px(12), cy, P.muted, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER)
                        room = room - cw - px(8)
                    end
                end
                Skin.Text(Skin.Fit(text, titleFont, room), titleFont, x, cy, P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
            end
            local slots = state.limits.slots > 0 and ("/" .. state.limits.slots) or ""
            title(r.panels.hot, "Hot bar", tostring(#state.weapons))
            title(r.panels.inv, "Inventory " .. state.usage.slots .. slots)
            title(r.panels.ammo, "Ammo", (not r.panels.ctr and #state.ammo > 0) and tostring(#state.ammo) or nil)
            if r.panels.ctr then title(r.panels.ctr, "Storage " .. #state.container.items .. "/" .. state.container.cells) end

            -- the cells: the number at the top left, the count at the top right, the name on its band
            local numberFont, countCellFont, nameFont = r.numberFont, r.countFont, r.nameFont
            local function numbers(which)
                local cells = which == "inv" and state.cells or r.ctr.cells
                local rectOf = which == "inv" and self._CellRect or self._CtrRect
                local items = which == "inv" and self._bySlot or self._ctrBySlot
                for slot = 1, cells do
                    local rect = rectOf(self, slot)
                    if rect and not items[slot] then
                        Skin.Text(Skin.Fit("#" .. slot, numberFont, rect.w - px(8)), numberFont, rect.x + px(6), rect.y + math.floor(r.topBand / 2), P.faint, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER)
                    end
                end
            end
            numbers("inv")
            if r.ctr then numbers("ctr") end

            local carried = self._drag and self._drag.started and self._drag
            for _, e in ipairs(self._entries) do
                if e.kind == "cell" or e.kind == "ccell" then
                    if not (drag and entryKey(drag) == entryKey(e)) then
                        local count = e.item.count
                        if carried and entryKey(carried.entry) == entryKey(e) then count = count - carried.count end -- a part is carried: the rest stays
                        self:_PaintCellTexts(e.rect, e, count)
                    end
                elseif e.kind == "tile" or e.kind == "ammo" then
                    if not hasModel(e.model) then self:_PaintInitial(e) end
                    local nameFontRow, subFont, rightFont = Skin.Font(px(12.5), 600), Skin.Font(px(11), 500), Skin.Font(px(12.5), 700)
                    local textX = e.rect.x + e.rect.h + px(2)
                    local right, sub
                    if e.kind == "tile" then
                        local group = groupOf(e.weapon.slot)
                        sub = group >= 0 and ("Key " .. (group + 1)) or "No key"
                    else
                        sub, right = "carried", "x" .. Fit.Abbreviate(e.ammo.count)
                    end
                    local room = e.rect.x + e.rect.w - textX - px(8)
                    if right then
                        local rw = Skin.Measure(rightFont, right)
                        if rw < room * 0.5 then
                            Skin.Text(right, rightFont, e.rect.x + e.rect.w - px(10), e.rect.y + e.rect.h / 2, P.text, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER, true)
                            room = room - rw - px(8)
                        end
                    end
                    local tag = self:_HandTag(e)
                    if tag then
                        Skin.Text("IN HAND", tag.font, tag.x + tag.w / 2, tag.y + tag.h / 2, P.success, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                    end
                    local nameRoom = tag and math.min(room, tag.x - textX - px(4)) or room
                    if room > 0 then
                        Skin.Text(Skin.Fit(e.name, nameFontRow, nameRoom), nameFontRow, textX, e.rect.y + e.rect.h / 2 - px(8), P.text, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                        Skin.Text(Skin.Fit(sub, subFont, room), subFont, textX, e.rect.y + e.rect.h / 2 + px(8), P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                    end
                end
            end

            -- what the keys do: a small key and its word, and on the right the key that closes
            do
                local f = r.footer
                local keyFont, labelFont = Skin.Font(px(10), 600), Skin.Font(px(11), 500)
                local capH = math.min(f.h - 2, px(18))
                local capY = f.y + math.min(px(10), math.max(0, f.h - capH))
                local cy = capY + capH / 2
                local x = f.x + px(6)
                local rightText
                local name = OGP.Keys and OGP.Keys.GetBindingName and OGP.Keys.GetBindingName("ogp_inventory.open")
                if type(name) == "string" and name ~= "" then rightText = string.upper(name) .. "  close" end
                local rightW = rightText and (Skin.Measure(labelFont, rightText) + px(16)) or 0
                local hints = { { "DRAG", "move" }, { "R-DRAG", "half" }, { "CTRL", "one" }, { "SHIFT", state.container and "send across" or "equip" },
                    { "R-CLICK", "one per cell" }, { "DBL-CLICK", state.container and "send across" or "equip" } }
                for _, hint in ipairs(hints) do
                    local kw = math.max(px(18), Skin.Measure(keyFont, hint[1]) + px(12))
                    local lw = Skin.Measure(labelFont, hint[2])
                    if x + kw + px(6) + lw > f.x + f.w - rightW then break end
                    Skin.Plate(x, capY, kw, capH, px(4), P.head, P.edge, 1)
                    Skin.Text(hint[1], keyFont, x + kw / 2, cy, P.text, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER)
                    Skin.Text(hint[2], labelFont, x + kw + px(6), cy, P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
                    x = x + kw + px(14) + lw
                end
                if rightText and x + rightW <= f.x + f.w then
                    Skin.Text(rightText, labelFont, f.x + f.w - px(6), cy, P.muted, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER, true)
                end
            end

            -- where what is carried cannot go: framed in red (where it can go, nothing is drawn)
            local refused = self._refusedAt
            if refused and refused.rect then
                local c = P.danger
                surface.SetDrawColor(c.r, c.g, c.b, 40)
                surface.DrawRect(refused.rect.x, refused.rect.y, refused.rect.w, refused.rect.h)
                outline(refused.rect, c, 2)
            end
        end,

        -- The texts of a cell at `rect`: its number at the top left (not on the ghost), how many at the top right, the name on its band, and a
        -- first letter when there is no model.
        _PaintCellTexts = function(self, rect, e, count, ghost)
            local r, P, px = self._rects, Skin.Palette, self._rects.px
            local numberFont, countCellFont, nameFont = r.numberFont, r.countFont, r.nameFont
            if not hasModel(e.model) then self:_PaintInitial(e, self:_CellIconBox(rect)) end
            local cy = rect.y + math.floor(r.topBand / 2)
            local slotW = 0
            if not ghost and e.slot then
                local slotText = Skin.Fit("#" .. e.slot, numberFont, math.floor(rect.w * 0.45))
                slotW = Skin.Measure(numberFont, slotText)
                Skin.Text(slotText, numberFont, rect.x + px(6), cy, P.muted, TEXT_ALIGN_LEFT, TEXT_ALIGN_CENTER, true)
            end
            if count > 1 then
                local text = Skin.Fit("x" .. Fit.Abbreviate(count), countCellFont, rect.w - slotW - px(14))
                Skin.Text(text, countCellFont, rect.x + rect.w - px(6), cy, P.text, TEXT_ALIGN_RIGHT, TEXT_ALIGN_CENTER, true)
            end
            if r.nameBand > 0 then
                local by = rect.y + rect.h - r.frame - r.nameBand
                Skin.Text(Skin.Fit(e.name or "", nameFont, rect.w - px(12)), nameFont, rect.x + rect.w / 2, by + r.nameBand / 2, P.text, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, true)
            end
        end,

        -- A first letter where there is no model to show (an item or a weapon whose model is missing).
        _PaintInitial = function(self, entry, box)
            local name = entry.name or ""
            local letter = string.upper(Fit.Head(Fit.Clean(name ~= "" and name or "?"), 1))
            if letter == "" then letter = "?" end
            box = box or entry.iconBox
            local font = Skin.Font(math.max(10, math.min(96, math.floor(math.min(box.w, box.h) * 0.5))), 700)
            Skin.Text(letter, font, box.x + box.w / 2, box.y + box.h / 2, Skin.Palette.muted, TEXT_ALIGN_CENTER, TEXT_ALIGN_CENTER, true)
        end,
        -- The tooltip --------------------------------------------------------------------------------------------------------------------------

        -- What the mouse is over, as a subject for the providers of Info (display/cl_info.lua). nil: nothing.
        _Subject = function(self, hover)
            if type(hover) == "number" then
                local item = self._bySlot[hover]
                if not item then return nil end
                return { kind = "item", name = Inventory.NiceName(item.name, item.class), model = item.model, class = item.class, category = item.category, count = item.count, max = item.max, item = item,
                    key = "i" .. hover .. "|" .. tostring(item.id) .. "|" .. item.count .. "|" .. tostring(item.name) }
            elseif type(hover) == "table" then
                if hover.kind == "ccell" then
                    local item = hover.item
                    return { kind = "item", name = Inventory.NiceName(item.name, item.class), model = item.model, class = item.class, category = item.category, count = item.count, max = item.max, item = item,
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

        -- The card of what the mouse is over (cl_card.lua): shown beside it, taken away when there is nothing, left as it is when it is the same.
        _Card = function(self)
            if not IsValid(self._card) and ui.Components.Exists("InventoryCard") then self._card = ui.Create("InventoryCard") end
            return self._card
        end,

        _HideCard = function(self)
            if IsValid(self._card) then self._card:Hide() end
        end,

        _UpdateTooltip = function(self)
            local card = self:_Card()
            if not card then return end
            if self._drag or (self._lastMenu and IsValid(self._lastMenu)) then card:Hide() return end
            local subject = self:_Subject(self._hover)
            if not subject then card:Hide() return end
            local spec = Inventory.Info.Build(subject)
            spec.key = subject.key .. "|" .. Inventory.Info.Version()
            local rect
            if type(self._hover) == "number" then rect = self:_CellRect(self._hover) elseif type(self._hover) == "table" then rect = self._hover.rect end
            local anchor
            if rect then
                local sx, sy = self:LocalToScreen(rect.x, rect.y)
                anchor = { x = sx, y = sy, w = rect.w, h = rect.h }
            end
            card:Show(self, spec, anchor)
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

        -- Where a dragged thing would land: "cell", "ccell" (with the cell), "shelf", "ammo", "outside", or "none".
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

        -- The place under the mouse, for a drop: { side = "inv" | "ctr", slot } (slot nil: between the cells of that grid, wherever there is
        -- room), { zone = "shelf" | "ammo" | "outside" }, or nil (nothing there). `rect` is what would be framed.
        _PlaceAt = function(self, x, y)
            local r = self._rects
            if not r.panels then return nil end
            local target, slot = self:_Target(x, y)
            if target == "cell" then return { side = "inv", slot = slot, rect = self:_CellRect(slot) } end
            if target == "ccell" then return { side = "ctr", slot = slot, rect = self:_CtrRect(slot) } end
            if target == "shelf" then return { zone = "shelf", rect = r.panels.hot.well } end
            if target == "ammo" then return { zone = "ammo", rect = r.panels.ammo.well } end
            if target == "outside" then return { zone = "outside" } end
            if inside(r.panels.inv.body, x, y) then return { side = "inv", rect = r.panels.inv.well } end
            if r.panels.ctr and Client.GetState().container and inside(r.panels.ctr.body, x, y) then return { side = "ctr", rect = r.panels.ctr.well } end
            return nil
        end,

        -- What the mouse carries, as it is now: { side = "inv" | "ctr" | "hot" | "ammo", slot, item, class, name, category }. nil: it is
        -- no longer there (the server moved things meanwhile).
        _Carried = function(self, drag)
            local e = drag.entry
            if e.kind == "cell" or e.kind == "ccell" then
                local side = e.kind == "ccell" and "ctr" or "inv"
                local item = (side == "ctr" and self._ctrBySlot or self._bySlot)[e.slot]
                if not sameThing(item, drag.picked) then return nil end
                return { side = side, slot = e.slot, item = item, category = item.category, class = item.class }
            elseif e.kind == "tile" then
                for _, weapon in ipairs(Client.GetState().weapons) do
                    if weapon.class == e.weapon.class then return { side = "hot", class = weapon.class, category = "weapons" } end
                end
            elseif e.kind == "ammo" then
                for _, ammo in ipairs(Client.GetState().ammo) do
                    if ammo.name == e.ammo.name and ammo.count > 0 then return { side = "ammo", name = ammo.name, class = ammo.name, category = "ammo" } end
                end
            end
            return nil
        end,

        -- What a drop of what is carried on `place` does. nil: nothing (on itself, or where it means nothing: nothing is framed either);
        -- { ok = true, act = function }; { ok = false, reason = "..." }: refused, framed in red, and said if it is dropped there.
        -- The frame and the drop both come from here: what is framed red is never done, what is not framed is done.
        _Plan = function(self, drag, place)
            if not place then return nil end
            local c = self:_Carried(drag)
            if not c then return nil end
            local state = Client.GetState()
            local container = state.container
            local count = drag.count or 1
            local function ok(act) return { ok = true, act = act } end
            local function no(reason) return { ok = false, reason = reason } end
            local function chestRefuses()
                if not container then return "no chest is open" end
                if container.noInput then return "nothing can be put in there" end
                if container.categories and not container.categories[c.category] then return "that cannot go in there" end
                if c.side ~= "ctr" and c.item and c.item.container then return "a container does not go in a container" end
            end
            local function carriesWeapon(class)
                for _, weapon in ipairs(state.weapons) do if weapon.class == class then return true end end
                return false
            end
            -- room in the inventory for what comes from the chest, the hot bar or the ammunition
            local function roomFor(category, class)
                if Inventory.Grid.FirstFree(state.items, state.cells) then return true end
                if category == "ammo" then
                    for _, item in ipairs(state.items) do
                        if item.category == "ammo" and item.class == class and item.count < (tonumber(item.max) or math.huge) then return true end
                    end
                end
                return false
            end

            if place.zone == "outside" then
                if c.side == "inv" then return ok(function() Client.UseSlot(c.slot, "place", count) end) end
                return nil
            end

            if place.zone == "shelf" or place.zone == "ammo" then
                local wanted = place.zone == "shelf" and "weapons" or "ammo"
                if (place.zone == "shelf" and c.side == "hot") or (place.zone == "ammo" and c.side == "ammo") then return nil end
                if c.category ~= wanted then
                    return no(wanted == "weapons" and "only weapons go on the hot bar" or "only ammunition goes there")
                end
                if c.side == "hot" or c.side == "ammo" then return no("that goes in the inventory or in a chest") end
                if wanted == "weapons" and carriesWeapon(c.class) then return no("you already carry that weapon") end
                local n = wanted == "weapons" and 1 or count
                if c.side == "inv" then return ok(function() Client.UseSlot(c.slot, "equip", n) end) end
                -- from the chest: into the inventory, and equipped from there
                if not roomFor(c.category, c.class) then return no("your inventory is full") end
                return ok(function()
                    self:_ThroughInventory(function() Client.MoveBetween("ctr", c.slot, "inv", nil, n) end, function(item, grown)
                        Client.UseSlot(item.slot, "equip", wanted == "weapons" and 1 or grown)
                    end)
                end)
            end

            -- a grid
            local to, slot = place.side, place.slot
            if c.side == "inv" or c.side == "ctr" then
                if to == c.side and (slot == nil or slot == c.slot) then return nil end
                if to == "ctr" and c.side == "inv" then
                    local why = chestRefuses()
                    if why then return no(why) end
                end
                return ok(function() Client.MoveBetween(c.side, c.slot, to, slot, count) end)
            end
            -- from the hot bar or the ammunition
            local function putAway(at)
                if c.side == "hot" then Client.StoreWeapon(c.class, at) else Client.UnequipAmmo(c.name, count, at) end
            end
            if not roomFor(c.category, c.class) then return no("your inventory is full") end
            if to == "inv" then return ok(function() putAway(slot) end) end
            local why = chestRefuses()
            if why then return no(why) end
            -- to the chest: through the inventory, as it is on the screen already
            return ok(function()
                self:_ThroughInventory(function() putAway(nil) end, function(item, grown)
                    Client.MoveBetween("inv", item.slot, "ctr", slot, grown)
                    slot = nil -- what does not fit in one goes wherever there is room
                end)
            end)
        end,

        -- Does `request` (something that puts things in the inventory), then `after(item, grown)` for each cell of the inventory it filled or
        -- made grow, as the client shows it at once.
        _ThroughInventory = function(self, request, after)
            local before = self:_Counts()
            request()
            local grown = {}
            for _, item in ipairs(Client.GetState().items) do
                local was = before[item.slot]
                local more = item.count - ((was and was.stack == item.stack) and was.count or 0)
                if more > 0 then grown[#grown + 1] = { item = item, count = more } end
            end
            for _, g in ipairs(grown) do after(g.item, g.count) end
        end,

        -- While something is carried: what is under the mouse, framed in red if it cannot go there.
        _Dragging = function(self, x, y)
            local place = self:_PlaceAt(x, y)
            local plan = self:_Plan(self._drag, place)
            if plan and not plan.ok and place.rect then
                self._refusedAt = { rect = place.rect, reason = plan.reason, side = place.side, slot = place.slot, zone = place.zone }
            else
                self._refusedAt = nil
            end
        end,

        OnCursorMoved = function(self, x, y)
            local drag = self._drag
            if drag then
                local slack = self._rects.dragDistance or 5
                if not drag.started and (math.abs(x - drag.x) > slack or math.abs(y - drag.y) > slack) then
                    drag.started = true
                    self:_HideCard()
                    self:_BeginGhost()
                    self:Rebuild()
                end
                if drag.started then
                    self:_MoveGhost(x, y)
                    self:_Dragging(x, y)
                    local spread = self._spread
                    if spread then
                        along(spread.x or x, spread.y or y, x, y, self:_Step(), function(px, py) self:_SpreadAt(px, py) end)
                        spread.x, spread.y = x, y
                    end
                end
                return
            end
            local sweep = self._sweep
            if sweep then
                along(sweep.x, sweep.y, x, y, self:_Step(), function(px, py) self:_SweepAt(px, py) end)
                sweep.x, sweep.y = x, y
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

        -- What follows the mouse while something is carried: the cell itself (its frame, its model or its letter, how many are carried, its
        -- name), as big as a cell, over everything (a panel of the screen of its own, so that no text of the grids is drawn over it).
        _BeginGhost = function(self)
            local drag, r = self._drag, self._rects
            local e = drag.entry
            local size = r.cell or math.max(24, math.min(e.rect.w, e.rect.h))
            local ghost = self._ghost
            if not IsValid(ghost) then
                ghost = vgui.Create("Panel")
                ghost:SetMouseInputEnabled(false)
                ghost:SetKeyboardInputEnabled(false)
                if ghost.SetDrawOnTop then ghost:SetDrawOnTop(true) end
                local owner = self
                ghost.Paint = function(g, w, h)
                    if IsValid(owner) and g.entry then owner:_PaintCell({ x = 0, y = 0, w = w, h = h }, g.item, false) end
                end
                ghost.PaintOver = function(g, w, h)
                    if IsValid(owner) and g.entry then owner:_PaintCellTexts({ x = 0, y = 0, w = w, h = h }, g.entry, g.count, true) end
                end
                ghost.icon = vgui.Create("ModelImage", ghost)
                ghost.icon:SetMouseInputEnabled(false)
                self._ghost = ghost
            end
            ghost.entry, ghost.count = e, drag.count or totalOf(e)
            ghost.item = e.item or { category = e.kind == "ammo" and "ammo" or "weapons" }
            ghost:SetSize(size, size)
            local box = self:_CellIconBox({ x = 0, y = 0, w = size, h = size })
            ghost.icon:SetPos(box.x, box.y)
            ghost.icon:SetSize(box.w, box.h)
            if hasModel(e.model) and ghost.icon.OGPModel ~= e.model then
                ghost.icon:SetModel(string.lower(e.model))
                ghost.icon.OGPModel = e.model
                Inventory.EnsureIcon(ghost.icon, e.model)
            end
            ghost.icon:SetVisible(hasModel(e.model))
            ghost:SetVisible(true)
            ghost:MoveToFront()
            local x, y = self:GetCursor()
            self:_MoveGhost(x, y)
        end,

        _MoveGhost = function(self, x, y)
            local ghost = self._ghost
            if not IsValid(ghost) then return end
            local sx, sy = self:LocalToScreen(x, y)
            ghost:SetPos(math.floor(sx - ghost:GetWide() / 2), math.floor(sy - ghost:GetTall() / 2))
        end,

        -- Gives up what is being carried by the mouse (the window closed, the mouse let go somewhere else, the player died...).
        CancelDrag = function(self)
            self:_HideCard()
            if not self._drag then return end
            self:CaptureMouse(false)
            self._drag, self._refusedAt, self._spread = nil, nil, nil
            if self._ghost then self._ghost:SetVisible(false) end
            self:Rebuild()
        end,

        -- A drag whose mouse button is no longer down was let go out of our sight: it is given up.
        Think = function(self)
            if IsValid(self._card) then self._card:Tick() end
            local drag = self._drag
            if drag and not input.IsMouseDown(drag.button) then
                -- the release may be told after this think: given up only when the button has stayed up a moment without the panel knowing
                drag.upSince = drag.upSince or SysTime()
                if SysTime() - drag.at > 0.25 and SysTime() - drag.upSince > 0.2 then self:CancelDrag() end
            elseif drag then
                drag.upSince = nil
            end
            -- a button let go out of our sight
            if self._spread and not input.IsMouseDown(MOUSE_RIGHT) then self._spread = nil end
            if self._sweep and not input.IsMouseDown(self._sweep.button) then
                self._sweep = nil
                self:CaptureMouse(false)
            end
        end,

        OnMousePressed = function(self, code)
            local x, y = self:GetCursor()
            -- something is carried: the right button puts one in each cell the mouse goes over (as long as it is held)
            if self._drag then
                if self._drag.started and self._drag.button == MOUSE_LEFT and code == MOUSE_RIGHT then
                    self._spread = { done = {}, x = x, y = y }
                    self:_SpreadAt(x, y)
                end
                return
            end
            if self._sweep then return end

            -- shift and a click: to the other side at once; the button held, everything the mouse goes over in the same part of the window
            -- follows. It can start on an empty cell.
            if code == MOUSE_LEFT and shiftDown() then
                local kind = KIND_OF_TARGET[(self:_Target(x, y))]
                if not kind then return end
                self:_HideCard()
                self._sweep = { button = code, group = sweepGroup(kind), done = {}, x = x, y = y }
                self:CaptureMouse(true)
                self:_SweepAt(x, y)
                return
            end

            local entry = self:_EntryAt(x, y) -- an empty cell has nothing to pick up
            if not entry then return end
            if code ~= MOUSE_LEFT and code ~= MOUSE_RIGHT then return end

            local total = (entry.kind == "cell" or entry.kind == "ccell") and entry.item.count or (entry.kind == "ammo" and entry.ammo.count or 1)
            if entry.kind == "ammo" then total = math.min(total, Client.AmmoStack(nil, entry.ammo.name) or total) end -- one stack at a time
            local count = total
            if code == MOUSE_RIGHT then count = math.max(1, math.ceil(total / 2))
            elseif (KEY_LCONTROL and input.IsKeyDown(KEY_LCONTROL)) or (KEY_RCONTROL and input.IsKeyDown(KEY_RCONTROL)) then count = 1 end
            self._drag = { entry = entry, count = count, button = code, x = x, y = y, started = false, at = SysTime(), picked = snapshot(entry.item) }
            self:CaptureMouse(true)
        end,

        OnMouseReleased = function(self, code)
            if self._spread and code == MOUSE_RIGHT then self._spread = nil return end
            if self._sweep then
                if code == self._sweep.button then
                    self._sweep = nil
                    self:CaptureMouse(false)
                end
                return
            end
            local drag = self._drag
            if not drag or code ~= drag.button then return end
            self._spread = nil
            self:CaptureMouse(false)
            self._drag = nil
            self._refusedAt = nil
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
            local plan = self:_Plan(drag, self:_PlaceAt(x, y))
            if not plan then return end
            if plan.ok then plan.act() elseif Client.Refuse then Client.Refuse(plan.reason) end
        end,

        -- The entry under the mouse: an item of a grid, a weapon, a kind of ammunition. nil: nothing (an empty cell has nothing).
        _EntryAt = function(self, x, y)
            local hit = self:_Hit(x, y)
            if type(hit) == "number" then
                for _, e in ipairs(self._entries) do
                    if e.kind == "cell" and e.slot == hit then return e end
                end
                return nil
            end
            return hit
        end,

        -- The steps a sweep or a spread takes along the way of the mouse: a third of the smallest cell or row.
        _Step = function(self)
            local r = self._rects
            return math.max(4, math.floor(math.min(r.cell or 40, r.row or 40) / 3))
        end,

        -- What a sweep does at a point: the thing there goes across, once, if it is of the part of the window the sweep started in.
        _SweepAt = function(self, x, y)
            local sweep = self._sweep
            if not sweep then return end
            local entry = self:_EntryAt(x, y)
            if not entry or sweepGroup(entry.kind) ~= sweep.group then return end
            -- what it is: a weapon by its class, ammunition by its kind (the same in a cell and in the lists), anything else by its item
            local id
            local item = (entry.kind == "cell" and self._bySlot[entry.slot]) or (entry.kind == "ccell" and self._ctrBySlot[entry.slot]) or nil
            if entry.kind == "tile" or (item and item.category == "weapons") then id = "w" .. tostring(entry.weapon and entry.weapon.class or item.class)
            elseif entry.kind == "ammo" or (item and item.category == "ammo") then id = "a" .. tostring(entry.ammo and entry.ammo.name or item.class)
            elseif item then id = (entry.kind == "ccell" and "c" or "i") .. tostring(item.id)
            else return end
            if sweep.done[id] then return end
            sweep.done[id] = true
            self:_QuickMove(entry)
        end,

        -- Shift and a click: what is in a cell goes to the other side at once (to the chest and back when one is open; a weapon or ammunition
        -- is equipped when none is), a weapon or ammunition carried goes back to the inventory.
        _QuickMove = function(self, entry)
            local state = Client.GetState()
            if entry.kind == "ccell" then
                local item = self._ctrBySlot[entry.slot]
                if item then Client.MoveBetween("ctr", entry.slot, "inv", nil, item.count) end
            elseif entry.kind == "cell" then
                local item = self._bySlot[entry.slot]
                if not item then return end
                if state.container then Client.MoveBetween("inv", entry.slot, "ctr", nil, item.count)
                elseif item.category == "weapons" then Client.UseSlot(item.slot, "equip", 1)
                elseif item.category == "ammo" then Client.UseSlot(item.slot, "equip", item.count) end
            elseif entry.kind == "tile" or entry.kind == "ammo" then
                local function putAway()
                    if entry.kind == "tile" then Client.StoreWeapon(entry.weapon.class) else Client.UnequipAmmo(entry.ammo.name, entry.ammo.count) end
                end
                local container = state.container
                local category = entry.kind == "tile" and "weapons" or "ammo"
                if not container or container.noInput or (container.categories and not container.categories[category]) then
                    putAway() -- no chest, or one that would not take it: it stays in the inventory
                    return
                end
                self:_ThroughInventory(putAway, function(item, grown) Client.MoveBetween("inv", item.slot, "ctr", nil, grown) end)
            end
        end,

        -- What is in each cell of the inventory, by cell (to see what a request changed; the ids of the chest and of the inventory are not
        -- of one list, and may be the same).
        _Counts = function(self)
            local counts = {}
            for _, item in ipairs(Client.GetState().items) do counts[item.slot] = { stack = item.stack, count = item.count } end
            return counts
        end,

        -- The right button while something is carried: one of it in the cell under the mouse (an empty one, or a stack of the same kind with
        -- room), once per cell. When nothing is left to carry, the drag is over.
        _SpreadAt = function(self, x, y)
            local drag, spread = self._drag, self._spread
            if not (drag and drag.started and spread) or (drag.count or 0) < 1 then return end
            local entry = drag.entry
            if entry.kind ~= "cell" and entry.kind ~= "ccell" then return end
            local target, slot = self:_Target(x, y)
            if target ~= "cell" and target ~= "ccell" then return end
            local fromSide, toSide = entry.kind == "ccell" and "ctr" or "inv", target == "ccell" and "ctr" or "inv"
            if fromSide == toSide and slot == entry.slot then return end
            local key = toSide .. ":" .. slot
            if spread.done[key] then return end
            local src = (fromSide == "ctr" and self._ctrBySlot or self._bySlot)[entry.slot]
            if not sameThing(src, drag.picked) then return end
            local there = (toSide == "ctr" and self._ctrBySlot or self._bySlot)[slot]
            if there and (there.stack ~= src.stack or there.count >= (tonumber(there.max) or math.huge)) then return end
            spread.done[key] = true
            drag.count = drag.count - 1
            if IsValid(self._ghost) then self._ghost.count = drag.count end
            Client.MoveBetween(fromSide, entry.slot, toSide, slot, 1)
            if drag.count < 1 then
                self:CaptureMouse(false)
                self:CancelDrag()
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

        -- "Split in two": half of a stack (rounded down) goes to the first empty cell of the same side.
        _SplitOption = function(self, menu, side, entry)
            local count = entry.item.count
            if count < 2 then return end
            local state = Client.GetState()
            local items, cells = state.items, state.cells
            if side == "ctr" then items, cells = state.container.items, state.container.cells end
            local free = Inventory.Grid.FirstFree(items, cells)
            if not free or free > cells then return end
            menu:AddOption("Split in two", function() Client.MoveBetween(side, entry.slot, side, free, math.floor(count / 2)) end)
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
                self:_SplitOption(menu, "inv", entry)
            elseif entry.kind == "ccell" then
                menu:AddOption("Take", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, entry.item.count) end)
                if entry.item.count > 1 then
                    menu:AddOption("Take half", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, math.ceil(entry.item.count / 2)) end)
                    menu:AddOption("Take one", function() Client.MoveBetween("ctr", entry.slot, "inv", nil, 1) end)
                end
                self:_SplitOption(menu, "ctr", entry)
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

        OnRemove = function(self)
            self:CancelDrag()
            if IsValid(self._card) then self._card:Remove() end
            if IsValid(self._ghost) then self._ghost:Remove() end
        end,
    })
end
