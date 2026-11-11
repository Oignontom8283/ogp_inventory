return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    -- a player with 5 crates in cell 1, a barrel in cell 2, a pistol in cell 3 and 50 pistol rounds in cell 4; the window is open
    local function opened()
        local world, server, client, ply, Inv = setup({ ui = true })
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.Add(ply, Inv.NewItem(handler, "crate", {}, { model = "models/crate.mdl", count = 5, weight = 1 }))
        Inv.Add(ply, Inv.NewItem(handler, "barrel", {}, { model = "models/barrel.mdl", count = 1, weight = 1 }))
        local pistol = server.env.ents.Create("weapon_pistol")
        pistol:Spawn()
        pistol.slot = 1
        Inv.Take(ply, pistol)
        Inv.Add(ply, Inv.Ammo.NewItem("Pistol", 50))
        world:Flush()
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        world:Flush()
        local panel = client.env.OGP.Inventory.Panel()
        return world, server, client, ply, Inv, panel, client.env.OGP.Inventory.Client
    end

    local function layout(state)
        local sorted = {}
        for _, it in ipairs(state.items) do sorted[#sorted + 1] = it end
        table.sort(sorted, function(a, b) return a.slot < b.slot end)
        local list = {}
        for _, it in ipairs(sorted) do list[#list + 1] = it.slot .. ":" .. it.name .. "x" .. it.count end
        return table.concat(list, " ")
    end

    -- the mouse at a point of the panel (in the panel's own coordinates)
    local function mouseAt(client, panel, x, y)
        local sx, sy = panel:LocalToScreen(x, y)
        client:MoveMouse(sx, sy)
    end

    local function center(rect) return rect.x + rect.w / 2, rect.y + rect.h / 2 end

    local function drag(client, panel, env, from, to, button)
        button = button or env.MOUSE_LEFT
        local fx, fy = center(from)
        local tx, ty = center(to)
        mouseAt(client, panel, fx, fy)
        panel:OnCursorMoved(fx, fy)
        panel:OnMousePressed(button)
        mouseAt(client, panel, (fx + tx) / 2, (fy + ty) / 2)
        panel:OnCursorMoved((fx + tx) / 2, (fy + ty) / 2)
        mouseAt(client, panel, tx, ty)
        panel:OnCursorMoved(tx, ty)
        panel:OnMouseReleased(button)
    end

    local function hover(client, panel, x, y)
        mouseAt(client, panel, x, y)
        panel:OnCursorMoved(x, y)
    end

    local function entryOf(panel, kind, test)
        for _, e in ipairs(panel._entries) do
            if e.kind == kind and (not test or test(e)) then return e end
        end
    end

    -- Is this text whole UTF-8 (no letter cut in two)?
    local function validUtf8(s)
        local i, n = 1, #s
        while i <= n do
            local c = string.byte(s, i)
            local len = c < 0x80 and 1 or (c >= 0xC2 and c < 0xE0) and 2 or (c >= 0xE0 and c < 0xF0) and 3 or (c >= 0xF0 and c < 0xF5) and 4 or 0
            if len == 0 or i + len - 1 > n then return false end
            for j = i + 1, i + len - 1 do
                local d = string.byte(s, j)
                if d < 0x80 or d >= 0xC0 then return false end
            end
            i = i + len
        end
        return true
    end

    -- The card after a moment: whether it is up, every text in it (title, line, description, figures, tags, keys), and the card.
    local function tooltip(world, client)
        world.time = world.time + 1
        local panel = client.env.OGP.Inventory.Panel()
        panel:Think()
        client.env._vguiFlush()
        local card = panel._card
        local texts = {}
        if not (card and card:IsShown()) then return false, texts end
        local spec = card:GetSpec()
        local function add(v) if v ~= nil and v ~= "" then texts[#texts + 1] = tostring(v) end end
        add(spec.title); add(spec.subtitle); add(spec.description)
        for _, stat in ipairs(spec.stats or {}) do add(stat[1]); add(stat[2]) end
        for _, tag in ipairs(spec.tags or {}) do add(type(tag) == "table" and tag[1] or tag) end
        for _, hint in ipairs(spec.hints or {}) do add(hint) end
        return true, texts, card
    end

    local function tilesOf(panel)
        local list = {}
        for _, weapon in ipairs(panel._rects.weapons) do list[#list + 1] = weapon.class end
        return table.concat(list, ",")
    end

    -- The weapons carried, as the game would say (see Client.WeaponSource)
    local function carry(C, weapons)
        C.WeaponSource = function() return weapons end
        C.Refresh()
    end

    -- An inventory of the heaviest kind there is: names too long for any cell, counts of nine figures, models missing, weapons by the hundred in
    -- slots beyond the game's six, a list of ammunition of every kind. Set as the description the server sent.
    local function crowded(C, how)
        how = how or {}
        local state = C.GetState()
        local items, weapons, ammo = {}, {}, {}
        for i = 1, how.items or 60 do
            items[#items + 1] = {
                id = tostring(i), slot = i * 2 - 1, stack = "k" .. i, max = 1e9, class = "class" .. i, category = i % 3 == 0 and "ammo" or "props",
                name = (i % 4 == 0) and "An extraordinarily long name of an object that no cell could ever hold" or ("Thing " .. i),
                model = (i % 7 == 0) and "" or ("models/thing" .. i .. ".mdl"), count = (i % 5 == 0) and 123456789 or i * 37, weight = 1.5, actions = {},
            }
        end
        for i = 1, how.weapons or 150 do
            weapons[#weapons + 1] = {
                class = "weapon_" .. i, name = (i % 3 == 0) and "The Combine Heavy Pulse Rifle of the Resistance" or ("Gun " .. i),
                model = (i % 11 == 0) and "" or ("models/weapons/w_" .. i .. ".mdl"), slot = (i * 7) % 12, slotPos = i % 5,
            }
        end
        for i = 1, how.ammo or 37 do
            ammo[#ammo + 1] = { name = (i % 2 == 0) and ("SuperLongAmmunitionKindNameFromSomeAddon" .. i) or ("Ammo" .. i), count = i * 1111111, model = (i % 9 == 0) and "" or "models/items/boxmrounds.mdl" }
        end
        C.WeaponSource = function() return weapons end
        C.Receive({
            items = items, cells = how.cells or 120, categories = state.categories, limits = { slots = how.cells or 120, weight = 12345, stack = 0, item_weight = 0, categories = {} },
            usage = { slots = #items, weight = 98765.4, categories = {} }, ack = 0, ammo = ammo,
        })
    end

    -- Everything that is shown stays inside what holds it. The rules of the layout, checked at a size and a theme:
    --   * the panels (hot bar, inventory, ammunition, chest) and the strip at the top are inside the panel and do not overlap
    --   * the title band and the body of a panel are inside it
    --   * every cell, row and slot is inside the body of its panel, and none overlaps another
    --   * every icon is inside the square of its cell
    --   * every text drawn lies inside the cell, row, title band or strip it belongs to (and so inside the panel)
    local function assertFits(client, panel, label)
        panel:Rebuild()
        local w, h = panel:GetSize()
        local r = panel._rects
        local function within(rect, outer, what)
            T.truthy(rect.x >= outer.x - 0.5 and rect.y >= outer.y - 0.5 and rect.x + rect.w <= outer.x + outer.w + 0.5 and rect.y + rect.h <= outer.y + outer.h + 0.5,
                label .. ": " .. what .. " inside (" .. rect.x .. "," .. rect.y .. "," .. rect.w .. "," .. rect.h .. ") of (" .. outer.x .. "," .. outer.y .. "," .. outer.w .. "," .. outer.h .. ")")
        end
        local function apart(a, b, what)
            T.truthy(a.x >= b.x + b.w or b.x >= a.x + a.w or a.y >= b.y + b.h or b.y >= a.y + a.h, label .. ": " .. what .. " do not overlap")
        end
        local whole = { x = 0, y = 0, w = w, h = h }

        local names = {}
        for name in pairs(r.panels) do names[#names + 1] = name end
        table.sort(names)
        for i, name in ipairs(names) do
            local p = r.panels[name]
            within(p, whole, "panel " .. name)
            within(p.head, p, "the title of " .. name)
            within(p.body, p, "the body of " .. name)
            within(p.inner, p.body, "the room in " .. name)
            for j = i + 1, #names do apart(p, r.panels[names[j]], "panels " .. name .. " and " .. names[j]) end
            if r.status then apart(p, r.status, "the strip and panel " .. name) end
        end
        if r.status then within(r.status, whole, "the strip") end
        within(r.grid, r.panels.inv.body, "the grid in its panel")
        if r.ctr then within(r.ctr.grid, r.panels.ctr.body, "the chest grid in its panel") end
        within(r.shelf, r.panels.hot.body, "the hot bar in its panel")
        within(r.ammo, r.panels.ammo.body, "the ammunition in its panel")

        local leaves = panel:LeafRects()
        local pieces = {}
        for _, leaf in ipairs(leaves) do
            within(leaf.rect, whole, leaf.kind)
            if leaf.kind == "cell" or leaf.kind == "empty" then within(leaf.rect, r.panels.inv.body, leaf.kind .. " in the inventory") end
            if leaf.kind == "ccell" or leaf.kind == "cempty" then within(leaf.rect, r.panels.ctr.body, leaf.kind .. " in the chest") end
            if leaf.kind == "tile" then within(leaf.rect, r.panels.hot.body, "a weapon in the hot bar") end
            if leaf.kind == "ammo" then within(leaf.rect, r.panels.ammo.body, "an ammunition row in its panel") end
            if leaf.kind == "cell" or leaf.kind == "empty" or leaf.kind == "ccell" or leaf.kind == "cempty" or leaf.kind == "tile" or leaf.kind == "ammo" then pieces[#pieces + 1] = leaf end
        end
        -- no two cells, rows or slots overlap
        for i = 1, #pieces do
            for j = i + 1, #pieces do apart(pieces[i].rect, pieces[j].rect, pieces[i].kind .. " and " .. pieces[j].kind) end
        end

        for _, e in ipairs(panel._entries) do
            if e.icon then within(e.icon, e.rect, "the icon of a " .. e.kind) end
        end

        -- the texts
        client:ClearDrawn()
        panel:Paint(w, h)
        panel:PaintOver(w, h)
        for _, box in ipairs(client:TextBoxes()) do
            if box.text ~= "" then
                local ok = false
                for _, leaf in ipairs(leaves) do
                    local rc = leaf.rect
                    if box.x1 >= rc.x - 0.5 and box.y1 >= rc.y - 0.5 and box.x2 <= rc.x + rc.w + 0.5 and box.y2 <= rc.y + rc.h + 0.5 then ok = true break end
                end
                T.truthy(ok, label .. ": the text '" .. box.text .. "' (" .. box.x1 .. "," .. box.y1 .. "," .. box.x2 .. "," .. box.y2 .. ") is inside the cell it belongs to")
            end
        end
    end

    local SIZES = { { 260, 200 }, { 400, 300 }, { 640, 440 }, { 641, 443 }, { 760, 480 }, { 777, 501 }, { 900, 600 }, { 1200, 800 }, { 1600, 1000 }, { 1920, 1080 } }

    -- The window ----------------------------------------------------------------------------------------------------------------------------------

    T.test("the key opens a wide window with a grid of cells, each item in its cell with the icon of its model", function()
        local _, _, client, _, _, panel = opened()
        local window = client.env.OGP.UI.Windows.Get("ogp_inventory.window")
        T.truthy(window:IsOpen())
        T.truthy(window:GetWide() >= 700, "wide: " .. window:GetWide())
        T.truthy(panel._rects.columns >= 4 and panel._rects.columns <= 12, "a handful of cells in a row: " .. panel._rects.columns)
        T.truthy(panel._rects.visibleRows >= panel._rects.rows, "all the cells are seen without scrolling")
        T.eq(panel._rects.bar, nil, "so there is no scrollbar")
        local cells = 0
        for _, e in ipairs(panel._entries) do if e.kind == "cell" then cells = cells + 1 end end
        T.eq(cells, 4, "four items")
        local shown = {}
        for _, icon in pairs(panel._iconPool) do
            if icon:IsVisible() then shown[#shown + 1] = icon:GetModelName() end
        end
        table.sort(shown)
        T.contains(table.concat(shown, ","), "models/barrel.mdl")
        T.contains(table.concat(shown, ","), "models/crate.mdl")
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        T.contains(table.concat(client:DrawnText(), "|"), "x5", "the count of the stack in its plate")
        T.contains(table.concat(client:DrawnText(), "|"), "crate", "and the name on its band")
    end)

    -- Nothing sticks out -------------------------------------------------------------------------------------------------------------------------

    T.test("at every size, with nothing, a little or a crowd, nothing sticks out of its cell: models, texts, rows, tiles", function()
        local _, _, client, _, _, panel, C = opened()
        local variants = {
            { name = "as it is" },
            { name = "empty", items = 0, weapons = 0, ammo = 0 },
            { name = "a few", items = 3, weapons = 3, ammo = 1 },
            { name = "a crowd" },
            { name = "a crowd of weapons only", items = 0, ammo = 0, weapons = 400 },
        }
        for _, variant in ipairs(variants) do
            if variant.name ~= "as it is" then crowded(C, variant) end
            for _, size in ipairs(SIZES) do
                panel:SetSize(size[1], size[2])
                assertFits(client, panel, variant.name .. " at " .. size[1] .. "x" .. size[2])
            end
        end

        -- the checks look at something: a crowded inventory at a good size has many cells, tiles, rows and texts to check
        crowded(C)
        panel:SetSize(900, 600)
        panel:Rebuild()
        client:ClearDrawn()
        panel:Paint(900, 600)
        panel:PaintOver(900, 600)
        T.truthy(#client:TextBoxes() > 25, "texts checked: " .. #client:TextBoxes())
        T.truthy(#panel:LeafRects() > 40, "cells, tiles and rows checked: " .. #panel:LeafRects())
        local kinds = {}
        for _, leaf in ipairs(panel:LeafRects()) do kinds[leaf.kind] = true end
        T.truthy(kinds.cell and kinds.tile and kinds.ammo and kinds.empty, "every kind of cell is there")
    end)

    T.test("with the font of every theme, large or small, nothing sticks out either", function()
        local _, _, client, _, _, panel, C = opened()
        local UI = client.env.OGP.UI
        crowded(C)
        for _, theme in ipairs(UI.Themes.List(true)) do
            UI.Theme.SetActive(theme.id)
            for _, size in ipairs({ { 640, 440 }, { 900, 600 }, { 1400, 900 } }) do
                panel:SetSize(size[1], size[2])
                assertFits(client, panel, theme.id .. " at " .. size[1] .. "x" .. size[2])
            end
        end
        T.falsy(string.find(client:Text(), "attempt to", 1, true))
    end)

    T.test("the cells are square, at a size of their own between the smallest and the largest, from the top left, and the models are as big as the cell allows", function()
        local _, _, _, _, _, panel = opened()
        for _, size in ipairs(SIZES) do
            panel:SetSize(size[1], size[2])
            panel:Rebuild()
            local r = panel._rects
            if size[1] >= 480 then
                T.truthy(r.cell >= 44 and r.cell <= 80, "a good size at " .. size[1] .. ": " .. r.cell)
                local used = r.columns * r.cell + (r.columns - 1) * r.gap
                T.truthy(used <= r.grid.w, "the grid is inside its room at " .. size[1])
                local first = panel:_CellRect(1)
                T.eq(first.x, r.grid.x, "from the left")
                T.eq(first.y, r.grid.y, "and from the top")
            end
            for _, e in ipairs(panel._entries) do
                if e.kind == "cell" and e.icon then
                    T.truthy(e.icon.w >= e.rect.w * 0.5, "a model that is big enough in its cell at " .. size[1])
                    T.eq(e.icon.w, e.icon.h, "and square")
                end
            end
        end
        -- the cells keep their size when the window grows: more of them in a row, not bigger ones
        panel:SetSize(900, 600)
        panel:Rebuild()
        local cell, columns = panel._rects.cell, panel._rects.columns
        panel:SetSize(1400, 600)
        panel:Rebuild()
        T.truthy(panel._rects.cell <= panel._rects.cell and math.abs(panel._rects.cell - cell) <= 8, "about the same cells: " .. cell .. " and " .. panel._rects.cell)
        T.truthy(panel._rects.columns > columns, "more of them in a row")
    end)

    T.test("a grid that does not fit gets a scrollbar that follows the scroll, and a grid that fits has none", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(760, 560)
        crowded(C, { cells = 400, items = 10, weapons = 2, ammo = 1 })
        panel:Rebuild()
        local r = panel._rects
        T.truthy(r.bar, "a scrollbar")
        T.truthy(r.bar.x >= r.grid.x + r.gridOffset + r.columns * (r.cell + r.gap) - r.gap, "beside the cells, not over them")
        T.truthy(r.bar.x + r.bar.w <= r.grid.x + r.grid.w)
        panel:OnMouseWheeled(-1)
        client:ClearDrawn()
        panel:Paint(panel:GetSize())
        T.eq(panel._scroll.grid, 1)
        crowded(C, { cells = 12, items = 3, weapons = 2, ammo = 1 })
        panel:Rebuild()
        T.eq(panel._rects.bar, nil, "a few cells need none")
    end)

    -- The shelf ---------------------------------------------------------------------------------------------------------------------------------

    T.test("the weapons are the hot bar: rows one under the other in the panel at the left, and it scrolls by rows", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        crowded(C, { items = 5, weapons = 3, ammo = 1 })
        panel:Rebuild()
        local r = panel._rects
        T.eq(r.weaponRows, 3)
        T.truthy(r.panels.hot.x + r.panels.hot.w <= r.panels.inv.x, "the hot bar is left of the inventory")
        T.truthy(r.panels.inv.x + r.panels.inv.w <= r.panels.ammo.x, "and the ammunition right of it")
        local previous, tiles = nil, 0
        for _, e in ipairs(panel._entries) do
            if e.kind == "tile" then
                T.eq(e.rect.w, r.shelf.w, "a row has the width of the panel")
                T.eq(e.rect.h, r.row)
                if previous then T.truthy(e.rect.y > previous.rect.y, "one under the other") end
                previous = e
                tiles = tiles + 1
            end
        end
        T.eq(tiles, 3)

        crowded(C, { items = 5, weapons = 400, ammo = 1 })
        panel:Rebuild()
        r = panel._rects
        T.truthy(r.weaponRows > r.shelfLines, "more weapons than rows: " .. r.weaponRows .. " > " .. r.shelfLines)
        local first = entryOf(panel, "tile").weapon.class
        local x, y = center(r.shelf)
        hover(client, panel, x, y)
        panel:OnMouseWheeled(-1)
        T.eq(panel._scroll.shelf, 1, "the wheel over the hot bar scrolls it")
        T.eq(panel._scroll.grid, 0, "and not the inventory")
        T.truthy(entryOf(panel, "tile").weapon.class ~= first, "other weapons are seen")
        for _ = 1, 1000 do panel:OnMouseWheeled(-1) end
        T.truthy(panel._scroll.shelf <= r.weaponRows - r.shelfLines, "not past the last weapon")
        for _ = 1, 1000 do panel:OnMouseWheeled(1) end
        T.eq(panel._scroll.shelf, 0, "nor above the first")
    end)

    T.test("the weapons are in the order of the game's bar, and each card says the number of its key", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        carry(C, {
            { class = "b", name = "Revolver", model = "m2", slot = 1, slotPos = 1 },
            { class = "a", name = "Pistol", model = "m1", slot = 1, slotPos = 0 },
            { class = "c", name = "SMG", model = "m3", slot = 2, slotPos = 0 },
            { class = "d", name = "Special", model = "m4", slot = 8, slotPos = 0 },
        })
        panel:Rebuild()
        T.eq(tilesOf(panel), "a,b,c,d", "the weapons of a key in the order of the game, the keys in order")
        T.eq(panel._rects.weaponRows, 4, "a row for each")
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local keys = {}
        for _, box in ipairs(client:TextBoxes()) do keys[box.text] = true end
        T.truthy(keys["Key 2"] and keys["Key 3"] and keys["Key 9"], "the keys 2, 3 and 9 on the rows")
        T.truthy(keys["Pistol"] and keys["SMG"], "and the names")
    end)

    T.test("a weapon with no model shows its first letter and no icon; one with a model has an icon", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        carry(C, { { class = "x", name = "Zapper", model = "", slot = 0, slotPos = 0 }, { class = "y", name = "Beamer", model = "models/w.mdl", slot = 0, slotPos = 1 } })
        panel:Rebuild()
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local letters = {}
        for _, box in ipairs(client:TextBoxes()) do letters[box.text] = true end
        T.truthy(letters["Z"], "a letter for the weapon with no model")
        T.falsy(letters["B"], "the other has its model")
        local zapper = entryOf(panel, "tile", function(e) return e.weapon.class == "x" end)
        local beamer = entryOf(panel, "tile", function(e) return e.weapon.class == "y" end)
        T.eq(zapper.icon, nil)
        T.truthy(beamer.icon)
    end)

    T.test("the weapon in the hand is marked, and a click on a weapon of the shelf takes it in hand", function()
        local world, _, client, ply, _, panel, C = opened()
        local env = client.env
        ply:Give("weapon_smg1")
        ply:Give("weapon_pistol")
        world.time = world.time + 1
        C.Ask()
        world:Flush()
        panel:SetSize(900, 600)
        panel:Rebuild()
        local function texts()
            client:ClearDrawn()
            panel:PaintOver(panel:GetSize())
            return table.concat(client:DrawnText(), "|")
        end
        T.falsy(texts():find("IN HAND", 1, true))
        ply.activeWeapon = ply:GetWeapon("weapon_smg1")
        T.contains(texts(), "IN HAND")

        local tile = entryOf(panel, "tile", function(e) return e.weapon.class == "weapon_pistol" end)
        local cx, cy = center(tile.rect)
        hover(client, panel, cx, cy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.eq(client.selectedWeapon, ply:GetWeapon("weapon_pistol"), "taken in hand")
    end)

    T.test("weapons that come and go are shown without asking the server: the list is read from the game on this client", function()
        local world, _, client, ply, _, panel, C = opened()
        panel:SetSize(900, 600)
        T.eq(#C.GetState().weapons, 0)
        ply:Give("weapon_smg1")
        ply:GetWeapon("weapon_smg1").slot = 2
        world.time = world.time + 1
        client.env.hook.Run("Think")
        T.eq(#C.GetState().weapons, 1, "the window noticed")
        T.eq(C.GetState().weapons[1].slot, 2, "with the slot the game says here")
        T.truthy(entryOf(panel, "tile"), "and the shelf shows it")

        ply:Give("weapon_pistol")
        world.time = world.time + 1
        client.env.hook.Run("Think")
        T.eq(#C.GetState().weapons, 2)
        ply:StripWeapon("weapon_smg1")
        world.time = world.time + 1
        client.env.hook.Run("Think")
        T.eq(#C.GetState().weapons, 1, "one taken away")
        T.eq(#world.queue, 0, "and nothing went on the network")
    end)

    T.test("a weapon that is put on the shelf by the mouse is there at once, and not twice when the game confirms it", function()
        local world, _, client, ply, _, panel, C = opened()
        drag(client, panel, client.env, panel:_CellRect(3), panel._rects.shelf)
        T.eq(#C.GetState().weapons, 1, "at once")
        world:Flush()
        world.time = world.time + 1
        client.env.hook.Run("Think")
        T.eq(#C.GetState().weapons, 1, "once, when the game has it too")
        T.truthy(ply:HasWeapon("weapon_pistol"))
    end)

    -- Using it ------------------------------------------------------------------------------------------------------------------------------------

    T.test("a stack is picked up with the mouse and put in an empty cell, at once, without waiting for the server", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        drag(client, panel, env, panel:_CellRect(1), panel:_CellRect(12))
        T.eq(layout(C.GetState()), "2:barrelx1 3:weapon_pistolx1 4:Pistol ammunitionx50 12:cratex5", "it is in the new cell already")
        T.eq(Inv.At(ply, 12), nil, "the server has not heard")
        world:Flush()
        T.eq(Inv.At(ply, 12).count, 5, "and then it has")
    end)

    T.test("the right button picks up half, Ctrl picks up one", function()
        local world, _, client, _, _, panel, C = opened()
        local env = client.env
        drag(client, panel, env, panel:_CellRect(1), panel:_CellRect(12), env.MOUSE_RIGHT)
        T.truthy(layout(C.GetState()):find("1:cratex2", 1, true), "half stays")
        T.truthy(layout(C.GetState()):find("12:cratex3", 1, true), "half (rounded up) moves")
        env.KEY_LCONTROL = 83
        env.input.IsKeyDown = function(key) return key == env.KEY_LCONTROL end
        drag(client, panel, env, panel:_CellRect(12), panel:_CellRect(13))
        T.truthy(layout(C.GetState()):find("13:cratex1", 1, true), "one moved")
        T.truthy(layout(C.GetState()):find("12:cratex2", 1, true))
        world:Flush()
    end)

    T.test("dropping on the same kind of item joins the stacks, on another kind swaps them", function()
        local world, _, client, _, _, panel, C = opened()
        local env = client.env
        drag(client, panel, env, panel:_CellRect(1), panel:_CellRect(2))
        T.truthy(layout(C.GetState()):find("1:barrelx1", 1, true), "the crates and the barrel swapped")
        T.truthy(layout(C.GetState()):find("2:cratex5", 1, true))
        world:Flush()
        T.truthy(layout(C.GetState()):find("2:cratex5", 1, true), "the server agrees")
    end)

    T.test("a weapon dragged on the shelf is equipped at once; dragged from the shelf to a cell it is put away there", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        drag(client, panel, env, panel:_CellRect(3), panel._rects.shelf)
        T.eq(#C.GetState().weapons, 1, "on the shelf at once")
        T.eq(C.GetState().weapons[1].class, "weapon_pistol")
        T.falsy(layout(C.GetState()):find("weapon_pistol", 1, true), "and not in the grid")
        T.truthy(entryOf(panel, "tile"), "a tile for it")
        world:Flush()
        T.truthy(ply:HasWeapon("weapon_pistol"))

        local tile = entryOf(panel, "tile")
        drag(client, panel, env, tile.rect, panel:_CellRect(20))
        T.eq(#C.GetState().weapons, 0)
        T.truthy(layout(C.GetState()):find("20:weapon_pistolx1", 1, true), "in the cell it was dropped on")
        world:Flush()
        T.falsy(ply:HasWeapon("weapon_pistol"))
        T.eq(Inv.At(ply, 20).class, "weapon_pistol")
    end)

    T.test("a prop dragged on the shelf does nothing: only weapons are equipped", function()
        local world, _, client, ply, Inv, panel, C = opened()
        drag(client, panel, client.env, panel:_CellRect(1), panel._rects.shelf)
        T.truthy(layout(C.GetState()):find("1:cratex5", 1, true))
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 5)
    end)

    T.test("ammunition dragged to the ammunition list is equipped; from the list to a cell it is put away", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        drag(client, panel, env, panel:_CellRect(4), panel._rects.ammo)
        T.eq(C.GetState().ammo[1].count, 50, "in the reserve at once")
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 50)

        local row = entryOf(panel, "ammo")
        T.truthy(row, "a row for it")
        drag(client, panel, env, row.rect, panel:_CellRect(9), env.MOUSE_RIGHT)
        T.eq(C.GetState().ammo[1].count, 25, "half of the reserve")
        T.truthy(layout(C.GetState()):find("9:Pistol ammunitionx25", 1, true))
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 25)
        T.eq(Inv.At(ply, 9).count, 25)
    end)

    T.test("dropped outside the window it is put down in the world", function()
        local world, server, client, ply, Inv, panel = opened()
        local env = client.env
        ply.traceHit = { pos = server.env.Vector(100, 0, 0) }
        Inv.Take(ply, prop(server.env)) -- a real prop (the others are only names): it can be put back in the world
        world:Flush()
        panel:Rebuild()
        local slot = Inv.Items(ply)[#Inv.Items(ply)].slot
        local fx, fy = center(panel:_CellRect(slot))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, -200, fy)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.falsy(layout(client.env.OGP.Inventory.Client.GetState()):find("oildrum001", 1, true), "gone from the grid at once")
        world:Flush()
        T.eq(Inv.At(ply, slot), nil)
    end)

    T.test("a double click on a weapon equips it; an empty cell cannot be picked up", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        local cx, cy = center(panel:_CellRect(3))
        hover(client, panel, cx, cy)
        for _ = 1, 2 do
            panel:OnMousePressed(env.MOUSE_LEFT)
            panel:OnMouseReleased(env.MOUSE_LEFT)
        end
        T.eq(C.GetState().weapons[1].class, "weapon_pistol", "double click: equipped")

        local ex, ey = center(panel:_CellRect(30))
        hover(client, panel, ex, ey)
        panel:OnMousePressed(env.MOUSE_LEFT)
        T.eq(panel._drag, nil, "nothing to pick up in an empty cell")

    end)

    T.test("nothing is selected, and what the mouse is over is told by a tooltip that goes when the mouse goes", function()
        local world, _, client, _, _, panel = opened()
        local env = client.env
        local UI = env.OGP.UI
        T.eq(panel.GetSelected, nil, "there is no selection")
        local cx, cy = center(panel:_CellRect(1))
        local ex, ey = center(panel:_CellRect(25))
        hover(client, panel, ex, ey)
        T.falsy((tooltip(world, client)), "an empty cell tells nothing")
        hover(client, panel, cx, cy)
        local shown, texts = tooltip(world, client)
        T.truthy(shown, "the crates tell about themselves")
        local joined = table.concat(texts, "|")
        T.contains(joined, "crate")
        T.contains("|" .. joined .. "|", "|Quantity|5|Stack|64|", "the figures")
        T.contains(joined, "Right click: more", "and what the keys do")
        panel:OnCursorExited()
        T.falsy((tooltip(world, client)), "it goes with the mouse")

        -- a press and a drag take it away
        hover(client, panel, cx, cy)
        T.truthy((tooltip(world, client)))
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, cx + 60, cy + 60)
        T.falsy((tooltip(world, client)), "no tooltip while something is carried")
        panel:CancelDrag()
    end)

    T.test("any addon adds to what the tooltip says: the first sets the title and the description, the tags of all are put together", function()
        local world, _, client, _, _, panel = opened()
        local Info = client.env.OGP.Inventory.Info
        local cx, cy = center(panel:_CellRect(1))
        Info.Add("a", function(subject, info)
            if subject.class ~= "crate" then return end
            info:SetTitle("Fine crate")
            info:SetDescription("First description")
            info:AddTag("Heavy", "warning")
            info:AddTag("Wooden")
        end)
        Info.Add("b", function(subject, info)
            if subject.class ~= "crate" then return end
            info:SetTitle("Other title")
            info:SetDescription("Second description")
            info:AddTag("Wooden")
            info:AddTag("Flammable", "danger")
            info:AddExtra(function(content) client.env.OGP.UI.Create("Progress", content, { Value = 0.3 }) end)
        end)
        hover(client, panel, cx, cy)
        local shown, texts, tip = tooltip(world, client)
        local joined = "|" .. table.concat(texts, "|") .. "|"
        T.truthy(shown)
        T.contains(joined, "|Fine crate|")
        T.falsy(joined:find("Other title", 1, true), "the first title wins")
        T.contains(joined, "First description")
        T.falsy(joined:find("Second description", 1, true))
        T.contains(joined, "|Heavy|")
        T.contains(joined, "|Flammable|")
        T.contains(joined, "|Quantity|5|", "and the figures of the addon itself")
        local woods = select(2, joined:gsub("|Wooden|", "|"))
        T.eq(woods, 1, "the same tag once")
        local progress = false
        local function look(p)
            for _, child in ipairs(p:GetChildren()) do
                if child.ComponentName == "Progress" then progress = true end
                look(child)
            end
        end
        look(tip)
        T.truthy(progress, "any component can be added")

        -- an addon that fails does not break the tooltip; one that is taken away is gone
        Info.Add("broken", function() error("kaboom") end)
        panel:OnCursorExited()
        hover(client, panel, cx, cy)
        T.truthy((tooltip(world, client)))
        Info.Remove("a")
        Info.Remove("b")
        Info.Remove("broken")
        panel:OnCursorExited()
        hover(client, panel, cx, cy)
        local _, after = tooltip(world, client)
        T.contains("|" .. table.concat(after, "|") .. "|", "|crate|")
    end)

    T.test("the right button opens the actions of an item, and of a weapon of the shelf", function()
        local _, _, client, _, _, panel, C = opened()
        local env = client.env
        local cx, cy = center(panel:_CellRect(3))
        hover(client, panel, cx, cy)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        local labels = {}
        for _, o in ipairs(client.lastMenu.options) do labels[#labels + 1] = o.text end
        T.eq(table.concat(labels, ","), "Place,Equip")
        client.lastMenu.options[2]:Click()
        T.eq(C.GetState().weapons[1].class, "weapon_pistol")

        local tile = entryOf(panel, "tile")
        local tx, ty = center(tile.rect)
        hover(client, panel, tx, ty)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        labels = {}
        for _, o in ipairs(client.lastMenu.options) do labels[#labels + 1] = o.text end
        T.eq(table.concat(labels, ","), "Take in hand,Put away")
        client.lastMenu.options[2]:Click()
        T.eq(#C.GetState().weapons, 0, "put away")
    end)

    T.test("the tooltip of a long name, of a weapon and of a kind of ammunition stays on the screen and says what it is", function()
        local world, _, client, _, _, panel, C = opened()
        panel:SetSize(640, 440)
        crowded(C)
        panel:Rebuild()
        local cell = entryOf(panel, "cell", function(e) return e.item.name:find("extraordinarily", 1, true) end)
        local x, y = center(cell.rect)
        hover(client, panel, x, y)
        local shown, _, tip = tooltip(world, client)
        T.truthy(shown)
        local w, h = tip:GetSize()
        local tx, ty = tip:GetPos()
        T.truthy(w <= 330 and tx >= 0 and ty >= 0 and tx + w <= client.env.ScrW() and ty + h <= client.env.ScrH(), "inside the screen and not wider than a tooltip: " .. w .. "x" .. h)
        assertFits(client, panel, "a long name")

        local tile = entryOf(panel, "tile")
        local tx2, ty2 = center(tile.rect)
        hover(client, panel, tx2, ty2)
        local _, texts = tooltip(world, client)
        T.contains("|" .. table.concat(texts, "|") .. "|", "|Key|")
        local row = entryOf(panel, "ammo")
        local ax, ay = center(row.rect)
        hover(client, panel, ax, ay)
        _, texts = tooltip(world, client)
        T.contains(table.concat(texts, "|"), "Carried")
    end)

    T.test("the wheel scrolls the grid when the mouse is over it, the ammunition list when it is over that, and stops at the ends", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        crowded(C, { cells = 400, items = 10, weapons = 2, ammo = 37 })
        panel:Rebuild()
        local r = panel._rects
        T.truthy(r.rows > r.visibleRows, "a grid longer than the window")
        local gx, gy = center(r.grid)
        hover(client, panel, gx, gy)
        panel:OnMouseWheeled(-1)
        T.eq(panel._scroll.grid, 1)
        panel:OnMouseWheeled(1)
        panel:OnMouseWheeled(1)
        T.eq(panel._scroll.grid, 0, "not above the first row")
        for _ = 1, 1000 do panel:OnMouseWheeled(-1) end
        T.truthy(panel._scroll.grid <= r.rows - r.visibleRows, "not below the last")

        T.truthy(#C.GetState().ammo > r.ammoRows, "more kinds of ammunition than rows")
        local ax, ay = center(r.ammo)
        hover(client, panel, ax, ay)
        panel:OnMouseWheeled(-1)
        T.eq(panel._scroll.ammo, 1)
        for _ = 1, 1000 do panel:OnMouseWheeled(-1) end
        T.truthy(panel._scroll.ammo <= #C.GetState().ammo - r.ammoRows)
    end)

    T.test("the icon of what is being carried by the mouse follows it, and the cell it left is empty meanwhile", function()
        local _, _, client, _, _, panel = opened()
        local env = client.env
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 100, fy + 60)
        T.truthy(panel._ghost and panel._ghost:IsVisible(), "the cell follows the mouse")
        T.eq(panel._ghost.icon:GetModelName(), "models/crate.mdl")
        T.eq(panel._ghost:GetWide(), panel._rects.cell, "as big as the cell")
        local gx, gy = panel._ghost:GetPos()
        local sx, sy = panel:LocalToScreen(fx + 100, fy + 60)
        T.truthy(math.abs(gx + panel._ghost:GetWide() / 2 - sx) <= 1 and math.abs(gy + panel._ghost:GetTall() / 2 - sy) <= 1, "centered on the mouse")
        local hidden = 0
        for _, icon in pairs(panel._iconPool) do
            if icon.OGPModel == "models/crate.mdl" and not icon:IsVisible() then hidden = hidden + 1 end
        end
        T.eq(hidden, 1, "the icon of the cell is not drawn twice")
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.falsy(panel._ghost:IsVisible(), "and it goes when the mouse is let go")
    end)

    T.test("what the mouse carries is drawn as its cell: how many, the name, and a letter when there is no model (the keys of DarkRP)", function()
        local world, _, client, ply, Inv, panel = opened()
        local env = client.env
        Inv.Add(ply, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "keys", {}, { count = 1, weight = 0 }))
        world:Flush()
        panel:Rebuild()
        local function ghostTexts()
            client:ClearDrawn()
            local w, h = panel._ghost:GetSize()
            panel._ghost:Paint(w, h)
            panel._ghost:PaintOver(w, h)
            return table.concat(client:DrawnText(), "|")
        end
        local function cellTexts()
            client:ClearDrawn()
            panel:PaintOver(panel:GetSize())
            return table.concat(client:DrawnText(), "|")
        end

        -- half of the crates (5): 3 go with the mouse, 2 stay in the cell, whose model stays
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        hover(client, panel, fx + 100, fy + 60)
        local carried = ghostTexts()
        T.contains(carried, "x3")
        T.contains(carried, "crate")
        local left = cellTexts()
        T.contains(left, "x2", "the rest stays in the cell")
        local shown = 0
        for _, icon in pairs(panel._iconPool) do
            if icon.OGPModel == "models/crate.mdl" and icon:IsVisible() then shown = shown + 1 end
        end
        T.eq(shown, 1, "the cell keeps its model while a part is carried")
        panel:OnMouseReleased(env.MOUSE_RIGHT)

        -- the keys: no model, a letter and the name
        local slot
        for _, item in ipairs(env.OGP.Inventory.Client.GetState().items) do if item.name == "keys" then slot = item.slot end end
        fx, fy = center(panel:_CellRect(slot))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 80, fy + 40)
        T.truthy(panel._ghost:IsVisible(), "something is shown even without a model")
        T.falsy(panel._ghost.icon:IsVisible())
        local keys = ghostTexts()
        T.contains(keys, "K")
        T.contains(keys, "keys")
        panel:OnMouseReleased(env.MOUSE_LEFT)
    end)

    T.test("the window can be resized while something is carried by the mouse, and the drop still lands where it is let go", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 40, fy + 40)
        panel:SetSize(700, 460)
        panel:Rebuild()
        local rect = panel:_CellRect(8)
        local tx, ty = center(rect)
        hover(client, panel, tx, ty)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.truthy(layout(C.GetState()):find("8:cratex5", 1, true), "in the cell under the mouse at the new size")
        world:Flush()
        T.eq(Inv.At(ply, 8).count, 5)
    end)

    -- What the real game does that a tidy test would not --------------------------------------------------------------------------------------

    T.test("slots that are not slots (nothing, negative, absurd, fractions, words, NaN) are shown, with a ? for key, and come last", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        local weapons = {}
        for i, slot in ipairs({ -1, 0, 6, 99, 1e9, 2 ^ 31, 0.5, "2", 0 / 0, math.huge }) do
            weapons[#weapons + 1] = { class = "w" .. i, name = "Weapon " .. i, model = "models/w" .. i .. ".mdl", slot = slot, slotPos = (i % 2 == 0) and 0 / 0 or 1 }
        end
        weapons[#weapons + 1] = { class = "noslot", name = "No slot", model = "models/x.mdl" }
        carry(C, weapons)
        panel:Rebuild()

        T.eq(#panel._rects.weapons, 11, "every weapon is on the strip")
        local order = tilesOf(panel)
        local classes = {}
        for class in string.gmatch(order, "[^,]+") do classes[#classes + 1] = class end
        T.eq(#classes, 11, "and seen")
        local lastSix = {}
        for i = 6, 11 do lastSix[classes[i]] = true end
        for _, class in ipairs({ "w1", "w5", "w6", "w9", "w10", "noslot" }) do T.truthy(lastSix[class], class .. " has no valid key: it comes last") end
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local keys = {}
        for _, box in ipairs(client:TextBoxes()) do keys[box.text] = true end
        for _, key in ipairs({ "Key 1", "Key 3", "Key 7", "Key 100", "No key" }) do T.truthy(keys[key], key .. " is on a row") end
        assertFits(client, panel, "weird slots")

        -- the same weapons given in another order, or again: the strip is the same, nothing jumps between two refreshes
        local reversed = {}
        for i = #weapons, 1, -1 do reversed[#reversed + 1] = weapons[i] end
        carry(C, reversed)
        panel:Rebuild()
        T.eq(tilesOf(panel), order, "the same order whatever the order they are given in")
        carry(C, weapons)
        panel:Rebuild()
        T.eq(tilesOf(panel), order)
    end)

    T.test("a model that is missing, empty or the error model is never given to an icon (the game would complain), and is a letter instead", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        carry(C, {
            { class = "keys", name = "Keys", model = "", slot = 1, slotPos = 1 },
            { class = "pocket", name = "Pocket", model = "", slot = 1, slotPos = 2 },
            { class = "broken", name = "Broken", model = "models/error.mdl", slot = 2, slotPos = 0 },
            { class = "nothing", name = "Nothing", slot = 2, slotPos = 1 },
            { class = "number", name = "Number", model = 42, slot = 3, slotPos = 0 },
            { class = "upper", name = "Upper", model = "MODELS/ERROR.MDL", slot = 3, slotPos = 1 },
        })
        panel:Rebuild() -- the fake icon refuses a model that is not a text, or empty: it would fail here
        for _, e in ipairs(panel._entries) do
            if e.kind == "tile" then T.eq(e.icon, nil, e.weapon.class .. " has no icon") end
        end
        for _, class in ipairs({ "keys", "pocket", "broken", "nothing", "number", "upper" }) do
            T.eq(panel._iconPool["tile:" .. class], nil, class .. " has no icon in the pool")
        end
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local letters = {}
        for _, box in ipairs(client:TextBoxes()) do letters[box.text] = true end
        for _, letter in ipairs({ "K", "P", "B", "N", "U" }) do T.truthy(letters[letter], "the letter " .. letter) end
        assertFits(client, panel, "no models")
    end)

    T.test("an icon belongs to what it shows: when a weapon goes, the others keep theirs and nothing is loaded again", function()
        local _, _, _, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        local weapons = {}
        for i = 1, 30 do weapons[i] = { class = "w" .. i, name = "W" .. i, model = "models/w" .. i .. ".mdl", slot = 1, slotPos = i } end
        carry(C, weapons)
        panel:Rebuild()
        local before, shown = {}, 0
        for key, icon in pairs(panel._iconPool) do before[key] = { icon = icon, sets = icon.__modelSets } end
        T.truthy(before["tile:w5"] and before["tile:w6"], "the first weapons are shown")

        table.remove(weapons, 5) -- one in the middle goes
        carry(C, weapons)
        panel:Rebuild()
        for key, was in pairs(before) do
            if key ~= "tile:w5" then
                T.truthy(panel._iconPool[key] == was.icon, "the same icon for " .. key)
                T.eq(panel._iconPool[key].__modelSets, was.sets, "not loaded again: " .. key)
                shown = shown + 1
            end
        end
        T.truthy(shown > 5)
        T.falsy(panel._iconPool["tile:w5"] and panel._iconPool["tile:w5"]:IsVisible(), "the icon of the weapon that went is not shown")
        T.eq(panel._iconPool["tile:w6"]:GetModelName(), "models/w6.mdl", "and w6 still shows w6")
    end)

    T.test("the icons given up are not kept for ever: the pool is limited, and the count of it is right", function()
        local _, _, _, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        local seen, seenCount = {}, 0
        for round = 1, 40 do
            local weapons = {}
            for i = 1, 60 do weapons[i] = { class = "r" .. round .. "w" .. i, name = "W", model = "models/r" .. round .. "w" .. i .. ".mdl", slot = 1, slotPos = i } end
            carry(C, weapons)
            panel:Rebuild()
            for key in pairs(panel._iconPool) do
                if not seen[key] then seen[key], seenCount = true, seenCount + 1 end
            end
        end
        local actual = 0
        for _ in pairs(panel._iconPool) do actual = actual + 1 end
        T.truthy(seenCount > 160, "more icons were made than the pool keeps: " .. seenCount)
        T.truthy(actual <= 160, "and the pool keeps no more than that: " .. actual)
        T.eq(panel._poolSize, actual, "the count is the count")
    end)

    T.test("a drop is given up if what was picked up is no longer in its cell: the server moved things while the mouse carried it", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 50, fy + 50)
        T.truthy(panel._drag and panel._drag.started)

        -- meanwhile the server says that another thing is in that cell
        local state = C.GetState()
        local items = {}
        for _, it in ipairs(state.items) do
            local copy = {}
            for k, v in pairs(it) do copy[k] = v end
            if copy.slot == 1 then copy.id, copy.name = "other", "Another thing" end
            items[#items + 1] = copy
        end
        C.Receive({ items = items, cells = state.cells, categories = state.categories, limits = state.limits, usage = state.usage, ack = state.ack, ammo = state.ammo })

        local tx, ty = center(panel:_CellRect(14))
        hover(client, panel, tx, ty)
        local before = #world.queue
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.eq(#world.queue, before, "no request: it was not the same item")
        T.eq(panel._bySlot[1].name, "Another thing", "and what the server said is still what is shown")
        T.falsy(layout(C.GetState()):find("14:", 1, true), "nothing moved to the cell")
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 5, "the server's own crates are where they were")
    end)

    T.test("a drag is given up when the window closes, and when the mouse was let go out of sight; it goes on while the button is down", function()
        local world, _, client, _, _, panel = opened()
        local env = client.env
        local D = env.OGP.Inventory.Display
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 50, fy + 50)
        T.truthy(panel._drag and panel._drag.started)
        T.eq(world.captured, panel, "the panel holds the mouse")

        world.time = world.time + 1
        panel:Think()
        T.truthy(panel._drag, "the button is down: it goes on")

        D.Close()
        T.eq(panel._drag, nil, "closing the window gives up the drag")
        T.eq(world.captured, nil, "and gives the mouse back")
        T.falsy(panel._ghost:IsVisible())

        D.Open()
        fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 50, fy + 50)
        T.truthy(panel._drag)
        client.mouse.down[env.MOUSE_LEFT] = false -- let go somewhere else, and nobody told the panel
        world.time = world.time + 1
        panel:Think()
        T.truthy(panel._drag, "not at the first think: the release may be told just after it")
        world.time = world.time + 1
        panel:Think()
        T.eq(panel._drag, nil, "given up")
        T.eq(world.captured, nil)
        T.truthy(layout(env.OGP.Inventory.Client.GetState()):find("1:cratex5", 1, true), "and nothing moved")
    end)

    T.test("a stack bigger than the 65535 a count can hold is moved whole, and so is a reserve of ammunition", function()
        local world, _, client, ply, Inv, panel, C = opened()
        Inv.Config.max_stack = 100000
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.Add(ply, Inv.NewItem(handler, "bolts", {}, { model = "models/bolt.mdl", count = 90000, weight = 0 }))
        ply.ammo.SMG1 = 80000
        Inv.SendState(ply)
        world:Flush()
        local slot
        for _, it in ipairs(C.GetState().items) do
            if it.class == "bolts" then slot = it.slot end
        end
        T.truthy(slot, "the stack is there")
        T.eq(C.GetState().ammo[1].count, 80000)

        drag(client, panel, client.env, panel:_CellRect(slot), panel:_CellRect(20)) -- the fake net refuses a number over 16 bits
        world:Flush()
        T.eq(Inv.At(ply, 20).count, 90000, "all of it moved")
        T.eq(Inv.At(ply, slot), nil)

        C.UnequipAmmo("SMG1", 80000, 21)
        world:Flush()
        T.eq(ply:GetAmmoCount("SMG1"), 0, "all of the reserve")
        T.eq(Inv.At(ply, 21).count, 80000)
        C.UseSlot(21, "equip", 80000)
        world:Flush()
        T.eq(ply:GetAmmoCount("SMG1"), 80000, "and all of it back")
        T.eq(Inv.At(ply, 21), nil)
    end)

    T.test("where what is carried cannot go is framed in red; where it can go nothing is drawn", function()
        local world, _, client, _, _, panel = opened()
        local env = client.env
        local function over(slot, target)
            local fx, fy = center(panel:_CellRect(slot))
            hover(client, panel, fx, fy)
            panel:OnMousePressed(env.MOUSE_LEFT)
            hover(client, panel, fx + 30, fy + 30)
            local tx, ty = center(target)
            hover(client, panel, tx, ty)
            local refused = panel._refusedAt ~= nil
            panel:CancelDrag() -- only looking: nothing is dropped
            return refused
        end
        T.falsy(over(3, panel._rects.shelf), "a weapon over the hot bar")
        T.truthy(over(1, panel._rects.shelf), "a prop over the hot bar")
        T.falsy(over(4, panel._rects.ammo), "ammunition over its list")
        T.truthy(over(3, panel._rects.ammo), "a weapon over the ammunition")
        T.truthy(over(4, panel._rects.shelf), "ammunition over the hot bar")
        T.falsy(over(1, panel:_CellRect(15)), "a prop over a cell")

        -- the red is drawn, and a drop there is refused out loud, with nothing sent
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, center(panel._rects.shelf))
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local danger = env.OGP.Inventory.Skin.Palette.danger
        local red = false
        for _, call in ipairs(client.drawn or {}) do
            local c = call[6]
            if call[1] == "outline" and c and c.r == danger.r and c.g == danger.g and c.b == danger.b then red = true end
        end
        T.truthy(red, "framed in red")
        local said
        env.hook.Add("OGPInventory.Message", "test", function(ok, text) if not ok then said = text end end)
        local before = #world.queue
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.eq(#world.queue, before, "nothing sent")
        T.eq(said, "only weapons go on the hot bar")
        T.eq(panel._refusedAt, nil, "the frame goes with the drag")
    end)

    T.test("a wheel that does not turn does nothing, and what is under the mouse is worked out again after a scroll", function()
        local _, _, client, _, _, panel, C = opened()
        panel:SetSize(900, 600)
        crowded(C, { cells = 400, items = 30, weapons = 2, ammo = 3 })
        panel:Rebuild()
        local gx, gy = center(panel:_CellRect(1))
        hover(client, panel, gx, gy)
        T.eq(panel._hover, 1)
        panel:OnMouseWheeled(0)
        T.eq(panel._scroll.grid, 0, "a wheel that does not turn")
        T.eq(panel._hover, 1)
        panel:OnMouseWheeled(-1)
        T.eq(panel._scroll.grid, 1)
        T.eq(panel._hover, 1 + panel._rects.columns, "the cell under the mouse is the one of the next row, not the old one")
    end)

    T.test("on a small screen and on a big one the sizes follow: nothing sticks out and the cells grow with the screen", function()
        local world, _, client, _, _, panel, C = opened()
        local Fit = client.env.OGP.Inventory.Fit
        local cells = {}
        for _, height in ipairs({ 720, 1080, 1440, 2160 }) do
            world.screen.h, world.screen.w = height, math.floor(height * 16 / 9)
            Fit.ClearCache()
            crowded(C)
            local k = height / 1080
            for _, size in ipairs({ { 640, 440 }, { 900, 600 }, { 1800, 1200 } }) do
                panel:SetSize(math.floor(size[1] * k), math.floor(size[2] * k))
                assertFits(client, panel, "screen " .. height .. " window " .. size[1] .. "x" .. size[2])
            end
            panel:SetSize(math.floor(1800 * k), math.floor(1200 * k))
            panel:Rebuild()
            cells[height] = panel._rects.cell
        end
        T.truthy(cells[2160] > cells[1080] * 1.5, "bigger cells on a 4K screen: " .. cells[1080] .. " -> " .. cells[2160])
        T.truthy(cells[720] <= cells[1080], "and not bigger on a small screen: " .. cells[720])
    end)

    T.test("names in every script, with line breaks in them, and tokens of the game's language files, fit like any other; no letter is cut in two", function()
        local _, _, client, _, _, panel, C = opened()
        local function bytes(...) return string.char(...) end
        local names = {
            bytes(208, 159, 209, 128, 208, 184, 208, 178, 208, 181, 209, 130, 32, 208, 188, 208, 184, 209, 128, 32, 208, 184, 32, 208, 178, 209, 129, 208, 181, 32, 208, 187, 209, 142, 208, 180, 208, 184, 32, 208, 180, 208, 190, 208, 177, 209, 128, 209, 139, 208, 181),
            bytes(230, 151, 165, 230, 156, 172, 232, 170, 158, 227, 129, 174, 233, 149, 183, 227, 129, 132, 229, 144, 141, 229, 137, 141, 227, 129, 167, 227, 129, 153),
            "Two" .. string.char(10) .. "lines" .. string.char(9) .. "and a tab", "#weapon_fists_but_very_long_token_name_from_a_language_file", "", "W",
            string.rep("W", 120),
        }
        local weapons, items = {}, {}
        for i, name in ipairs(names) do
            local model = (i % 2 == 0) and "" or "models/n.mdl"
            weapons[#weapons + 1] = { class = "n" .. i, name = name, model = model, slot = i % 3, slotPos = i }
            items[#items + 1] = { id = tostring(i), slot = i, stack = "s" .. i, max = 64, class = "c" .. i, category = "props", name = name, model = model, count = 7, weight = 1, actions = {} }
        end
        local state = C.GetState()
        C.WeaponSource = function() return weapons end
        C.Receive({
            items = items, cells = 30, categories = state.categories, limits = state.limits, usage = state.usage, ack = 0,
            ammo = { { name = "Ammo" .. string.char(10) .. "with" .. string.char(9) .. "breaks", count = 5, model = "" }, { name = names[1] .. names[2], count = 1234567, model = "" } },
        })

        local function noBrokenText(label)
            for _, box in ipairs(client:TextBoxes()) do
                T.truthy(validUtf8(box.text), label .. ": no letter cut in two in '" .. box.text .. "'")
                T.falsy(string.find(box.text, "%c"), label .. ": no line break or tab in a drawn text")
            end
        end
        for _, size in ipairs({ { 640, 440 }, { 900, 600 }, { 1400, 900 } }) do
            panel:SetSize(size[1], size[2])
            assertFits(client, panel, "names at " .. size[1])
            noBrokenText("names at " .. size[1])
            for _, slot in ipairs({ 1, 2, 3, 4, 5, 6, 7 }) do
                local x, y = center(panel:_CellRect(slot))
                hover(client, panel, x, y)
                assertFits(client, panel, "details of cell " .. slot .. " at " .. size[1])
                noBrokenText("details of cell " .. slot)
            end
            for _, kind in ipairs({ "tile", "ammo" }) do
                local entry = entryOf(panel, kind)
                if entry then
                    local x, y = center(entry.rect)
                    hover(client, panel, x, y)
                    assertFits(client, panel, "details of a " .. kind .. " at " .. size[1])
                    noBrokenText("details of a " .. kind)
                end
            end
        end
    end)
    -- A chest ------------------------------------------------------------------------------------------------------------------------------

    -- the usual player, and a chest of 12 cells they have open, with a brick in cell 2
    local function withChest()
        local world, server, client, ply, Inv, panel, C = opened()
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 12, name = "Safe" })
        Inv.AddTo(Inv.Containers.Get(chest).holder, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "brick", {}, { model = "models/brick.mdl", count = 8, weight = 1 }), 2)
        Inv.Containers.Open(ply, chest)
        world:Flush()
        panel:Rebuild()
        return world, server, client, ply, Inv, panel, C, chest
    end

    T.test("a chest that is open is a second grid beside the first, with the same cells, a title over each, and nothing sticks out", function()
        local _, _, client, _, _, panel, C = withChest()
        panel:SetSize(1240, 640)
        panel:Rebuild()
        local r = panel._rects
        T.truthy(r.ctr, "a second grid")
        T.eq(r.ctr.cell, r.cell, "the same cells")
        T.eq(r.panels.hot.x, r.panels.ammo.x, "the hot bar and the ammunition are one over the other")
        T.truthy(r.panels.hot.y + r.panels.hot.h <= r.panels.ammo.y, "the hot bar over the ammunition")
        T.truthy(r.panels.hot.x + r.panels.hot.w <= r.panels.inv.x and r.panels.inv.x + r.panels.inv.w <= r.panels.ctr.x, "then the inventory, then the chest, side by side")
        T.eq(#r.infos, 2, "a block of information for the player and one for the chest")
        T.eq(r.infos[1].rect.x, r.panels.hot.x, "the player's block starts over the hot bar")
        T.truthy(r.infos[1].rect.x + r.infos[1].rect.w >= r.panels.inv.x + r.panels.inv.w - 1, "and goes as far as the inventory")
        T.eq(r.infos[2].rect.x, r.panels.ctr.x, "the chest's block is over the chest")
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local texts = {}
        for _, box in ipairs(client:TextBoxes()) do texts[box.text] = true end
        T.truthy(texts["Storage 1/12"] and texts["Inventory 4/30"], "titles with the numbers")
        local kinds = {}
        for _, leaf in ipairs(panel:LeafRects()) do kinds[leaf.kind] = true end
        T.truthy(kinds.ccell and kinds.cempty, "the chest has its items and its empty cells")

        for _, size in ipairs({ { 520, 420 }, { 640, 440 }, { 900, 600 }, { 1240, 640 }, { 1500, 960 } }) do
            panel:SetSize(size[1], size[2])
            assertFits(client, panel, "chest at " .. size[1] .. "x" .. size[2])
        end
        crowded(C, { cells = 200, items = 60, weapons = 100, ammo = 20 })
        C.ReceiveContainer({ id = 1, name = "A very long name for a chest that nobody would ever write", cells = 300, items = {
            { id = "c1", slot = 1, stack = "x", max = 64, class = "x", category = "props", name = "An extraordinarily long name of an object that no cell could hold", model = "", count = 123456789, weight = 1, actions = {} },
        }, ack = 0 })
        for _, size in ipairs({ { 520, 420 }, { 900, 600 }, { 1240, 640 }, { 1500, 960 } }) do
            panel:SetSize(size[1], size[2])
            assertFits(client, panel, "a crowded chest at " .. size[1] .. "x" .. size[2])
        end
    end)

    T.test("with the font of every theme a chest does not stick out either", function()
        local _, _, client, _, _, panel = withChest()
        local UI = client.env.OGP.UI
        for _, theme in ipairs(UI.Themes.List(true)) do
            UI.Theme.SetActive(theme.id)
            for _, size in ipairs({ { 640, 440 }, { 1240, 640 } }) do
                panel:SetSize(size[1], size[2])
                assertFits(client, panel, theme.id .. " chest at " .. size[1])
            end
        end
    end)

    T.test("a stack is dragged from the inventory into the chest, from the chest back, and inside the chest, at once", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        drag(client, panel, env, panel:_CellRect(1), panel:_CtrRect(6))
        T.truthy(layout(C.GetState().container):find("6:cratex5", 1, true), "in the chest at once")
        world:Flush()
        local names = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do names[it.name] = it end
        T.eq(names.crate and names.crate.count, 5, "and the server agrees")
        T.eq(Inv.At(ply, 1), nil)

        panel:Rebuild()
        local crate = entryOf(panel, "ccell", function(e) return e.item.name == "crate" end)
        drag(client, panel, env, crate.rect, panel:_CellRect(11), env.MOUSE_RIGHT)
        T.truthy(layout(C.GetState()):find("11:cratex3", 1, true), "half back in the inventory")
        world:Flush()
        T.eq(Inv.At(ply, 11).count, 3)

        panel:Rebuild()
        local brick = entryOf(panel, "ccell", function(e) return e.item.name == "brick" end)
        drag(client, panel, env, brick.rect, panel:_CtrRect(10))
        world:Flush()
        local at = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do at[it.name] = it.slot end
        T.eq(at.brick, 10, "moved inside the chest")
    end)

    T.test("a double click sends a stack to the other inventory, a weapon or ammunition is still equipped, and the right button offers to take", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        local x, y = center(panel:_CellRect(1))
        hover(client, panel, x, y)
        for _ = 1, 2 do
            panel:OnMousePressed(env.MOUSE_LEFT)
            panel:OnMouseReleased(env.MOUSE_LEFT)
        end
        world:Flush()
        T.eq(Inv.At(ply, 1), nil, "the crates went to the chest")
        local names = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do names[it.name] = it.count end
        T.eq(names.crate, 5)

        local px, py = center(panel:_CellRect(3))
        hover(client, panel, px, py)
        for _ = 1, 2 do
            panel:OnMousePressed(env.MOUSE_LEFT)
            panel:OnMouseReleased(env.MOUSE_LEFT)
        end
        T.eq(C.GetState().weapons[1].class, "weapon_pistol", "a weapon is equipped, not put in the chest")

        panel:Rebuild()
        local brick = entryOf(panel, "ccell", function(e) return e.item.name == "brick" end)
        local bx, by = center(brick.rect)
        hover(client, panel, bx, by)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        local labels = {}
        for _, o in ipairs(client.lastMenu.options) do labels[#labels + 1] = o.text end
        T.eq(table.concat(labels, ","), "Take,Take half,Take one,Split in two")
        client.lastMenu.options[3]:Click()
        world:Flush()
        local total = 0
        for _, it in ipairs(Inv.Items(ply)) do
            if it.name == "brick" then total = total + it.count end
        end
        T.eq(total, 1, "one brick taken")

        -- a prop of the inventory has "Put in the chest" in its menu
        local cx, cy = center(panel:_CellRect(2))
        hover(client, panel, cx, cy)
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        labels = {}
        for _, o in ipairs(client.lastMenu.options) do labels[#labels + 1] = o.text end
        T.truthy(table.concat(labels, ","):find("Put in the chest", 1, true))
    end)

    T.test("a cell of the chest that takes what is carried is not framed, and the tooltip of an item of the chest tells about it", function()
        local world, _, client, _, _, panel = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 40, fy + 40)
        local tx, ty = center(panel:_CtrRect(7))
        hover(client, panel, tx, ty)
        T.eq(panel._refusedAt, nil, "the chest takes it: nothing drawn")
        hover(client, panel, fx, fy)
        T.eq(panel._refusedAt, nil, "nor on the cell it came from")
        panel:CancelDrag()

        panel:Rebuild()
        local brick = entryOf(panel, "ccell", function(e) return e.item.name == "brick" end)
        local bx, by = center(brick.rect)
        hover(client, panel, bx, by)
        local shown, texts = tooltip(world, client)
        T.truthy(shown)
        T.contains("|" .. table.concat(texts, "|") .. "|", "|brick|")
        T.contains("|" .. table.concat(texts, "|") .. "|", "|Quantity|8|Stack|64|")
    end)
    T.test("the blocks of information say what addons say about the player and about the chest; a cell does not light up under the mouse", function()
        local _, _, client, _, _, panel = opened()
        local Header = client.env.OGP.Inventory.Header
        panel:SetSize(950, 562)
        panel:Rebuild()
        T.eq(panel._rects.infos[1].data.title, "alice", "the name of the player")
        Header.Add("t", function(kind, subject, header)
            if kind == "player" then
                header:SetTitle("Nope")
                header:SetSubtitle("Citizen")
                header:AddChip("Hunger 80 %", "success")
                header:AddChip("Slots 4/30")
            end
        end)
        Header.Add("broken", function() error("kaboom") end)
        Header.Add("second", function(kind, subject, header)
            header:SetSubtitle("Second")
            header:AddChip("Hunger 80 %")
            header:AddChip("Thirst 20 %", "danger")
        end)
        panel:Rebuild()
        local data = panel._rects.infos[1].data
        T.eq(data.title, "Nope", "the first provider that sets the title wins, above the default")
        T.eq(data.subtitle, "Citizen")
        local words = {}
        for _, chip in ipairs(data.chips) do words[#words + 1] = chip.text end
        local joined = "|" .. table.concat(words, "|") .. "|"
        T.contains(joined, "|Hunger 80 %|")
        T.contains(joined, "|Thirst 20 %|", "the chips of every provider are put together")
        T.eq(select(2, joined:gsub("|Hunger 80 %%|", "|")), 1, "the same words once")
        client:ClearDrawn()
        panel:PaintOver(panel:GetSize())
        local seen = {}
        for _, box in ipairs(client:TextBoxes()) do seen[box.text] = true end
        T.truthy(seen["Nope"] and seen["Citizen"], "the title and the line are drawn")
        assertFits(client, panel, "with chips")
        Header.Remove("t")
        Header.Remove("broken")
        Header.Remove("second")
        panel:Rebuild()
        T.eq(panel._rects.infos[1].data.title, "alice")

        -- no cell is a button: the same drawing whether the mouse is over a cell or not
        local function drawing()
            client:ClearDrawn()
            panel:Paint(panel:GetSize())
            return #client.drawn
        end
        local before = drawing()
        local x, y = center(panel:_CellRect(1))
        hover(client, panel, x, y)
        T.eq(drawing(), before, "nothing lights up under the mouse")
    end)

    -- The ways of the games: shift, the right button while carrying, the mouse held over the cells.

    local function slotsOf(state)
        local list = {}
        for _, it in ipairs(state.items) do list[it.slot] = it.name .. "x" .. it.count end
        return list
    end

    T.test("shift and a click sends a stack to the chest at once, and with the button held every cell the mouse goes over follows", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        client.keysDown[env.KEY_LSHIFT] = true
        local x1, y1 = center(panel:_CellRect(1))
        hover(client, panel, x1, y1)
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        T.eq(slotsOf(C.GetState())[1], nil, "gone from the screen at once, before the server answers")
        local x2, y2 = center(panel:_CellRect(2))
        hover(client, panel, (x1 + x2) / 2, y1)
        hover(client, panel, x2, y2)
        hover(client, panel, x1, y1) -- back over the first cell: nothing more happens
        world.time = world.time + 1
        panel:Think()
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:OnMouseReleased(env.MOUSE_LEFT)
        client.keysDown[env.KEY_LSHIFT] = nil
        world:Flush()
        T.eq(Inv.At(ply, 1), nil)
        T.eq(Inv.At(ply, 2), nil, "the barrel followed")
        local names = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do names[it.name] = it.count end
        T.eq(names.crate, 5)
        T.eq(names.barrel, 1)
        T.eq(names.brick, 8)
        T.eq(panel._sweep, nil)
        T.eq(world.captured, nil, "the mouse is given back")

        -- and back: shift and a click on the chest
        panel:Rebuild()
        local crate = entryOf(panel, "ccell", function(e) return e.item.name == "crate" end)
        client.keysDown[env.KEY_LSHIFT] = true
        hover(client, panel, center(crate.rect))
        panel:OnMousePressed(env.MOUSE_LEFT)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        client.keysDown[env.KEY_LSHIFT] = nil
        world:Flush()
        local back = 0
        for _, it in ipairs(Inv.Items(ply)) do if it.name == "crate" then back = back + it.count end end
        T.eq(back, 5)
    end)

    T.test("shift and a click without a chest equips a weapon, and puts a weapon of the hot bar back", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        client.keysDown[env.KEY_LSHIFT] = true
        hover(client, panel, center(panel:_CellRect(3)))
        panel:OnMousePressed(env.MOUSE_LEFT)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        T.eq(C.GetState().weapons[1] and C.GetState().weapons[1].class, "weapon_pistol", "equipped at once")
        world:Flush()
        panel:Rebuild()
        local tile = entryOf(panel, "tile")
        hover(client, panel, center(tile.rect))
        panel:OnMousePressed(env.MOUSE_LEFT)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        client.keysDown[env.KEY_LSHIFT] = nil
        world:Flush()
        local found = false
        for _, it in ipairs(Inv.Items(ply)) do if it.class == "weapon_pistol" then found = true end end
        T.truthy(found, "back in the inventory")
    end)

    T.test("carrying a stack, the right button puts one in each cell the mouse goes over; what is left lands where the mouse is let go", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, center(panel:_CellRect(10)))
        client.mouse.down[env.MOUSE_RIGHT] = true
        panel:OnMousePressed(env.MOUSE_RIGHT)
        T.eq(slotsOf(C.GetState())[10], "cratex1", "one in the cell at once")
        hover(client, panel, center(panel:_CellRect(11)))
        hover(client, panel, center(panel:_CellRect(11)))
        hover(client, panel, center(panel:_CellRect(12)))
        hover(client, panel, center(panel:_CellRect(2))) -- the barrel: another kind, nothing goes there
        world.time = world.time + 1
        panel:Think()
        T.truthy(panel._drag, "still carrying")
        T.eq(panel._ghost.count, 2, "the cell that follows the mouse says how many are left")
        client.mouse.down[env.MOUSE_RIGHT] = false
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        hover(client, panel, center(panel:_CellRect(13)))
        T.eq(slotsOf(C.GetState())[13], nil, "the right button let go: nothing more is put")
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:OnMouseReleased(env.MOUSE_LEFT)
        world:Flush()
        T.eq(Inv.At(ply, 10).count, 1)
        T.eq(Inv.At(ply, 11).count, 1, "once per cell")
        T.eq(Inv.At(ply, 12).count, 1)
        T.eq(Inv.At(ply, 2).name, "barrel")
        T.eq(Inv.At(ply, 2).count, 1)
        T.eq(Inv.At(ply, 13).count, 2, "the rest")
        T.eq(Inv.At(ply, 1), nil)
    end)

    T.test("the last one put by the right button ends the drag", function()
        local world, _, client, ply, Inv, panel = opened()
        local env = client.env
        hover(client, panel, center(panel:_CellRect(2))) -- the barrel: one
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, center(panel:_CellRect(10)))
        client.mouse.down[env.MOUSE_RIGHT] = true
        panel:OnMousePressed(env.MOUSE_RIGHT)
        T.eq(panel._drag, nil)
        T.falsy(panel._ghost:IsVisible())
        T.eq(world.captured, nil)
        hover(client, panel, center(panel:_CellRect(11)))
        client.mouse.down[env.MOUSE_RIGHT] = false
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        world:Flush()
        T.eq(Inv.At(ply, 10).name, "barrel")
        T.eq(Inv.At(ply, 11), nil)
    end)

    T.test("the right button offers to split a stack in two, the half going to the first empty cell", function()
        local world, _, client, ply, Inv, panel = opened()
        local env = client.env
        hover(client, panel, center(panel:_CellRect(1)))
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        local split
        for _, o in ipairs(client.lastMenu.options) do if o.text == "Split in two" then split = o end end
        T.truthy(split, "offered for a stack")
        split:Click()
        world:Flush()
        T.eq(Inv.At(ply, 1).count, 3)
        T.eq(Inv.At(ply, 5).name, "crate")
        T.eq(Inv.At(ply, 5).count, 2)
        hover(client, panel, center(panel:_CellRect(2)))
        panel:OnMousePressed(env.MOUSE_RIGHT)
        panel:OnMouseReleased(env.MOUSE_RIGHT)
        for _, o in ipairs(client.lastMenu.options) do T.falsy(o.text == "Split in two", "not for one") end
    end)

    T.test("a weapon moved between the hot bar and the inventory stays where it was put, even when the game's list of weapons is a tick late", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local game = {} -- the weapons the game says the player carries: it catches up later than the server's answer
        C.WeaponSource = function()
            local list = {}
            for _, w in ipairs(game) do list[#list + 1] = { class = w, name = w, model = "models/" .. w .. ".mdl", slot = 1, slotPos = 1 } end
            return list
        end
        C.Refresh()
        local function carried()
            local names = {}
            for _, w in ipairs(C.GetState().weapons) do names[#names + 1] = w.class end
            return table.concat(names, ",")
        end
        local function inGrid()
            for _, it in ipairs(C.GetState().items) do if it.class == "weapon_pistol" then return true end end
            return false
        end

        -- into the hot bar: shown at once, still there when the server has answered, and there once the game agrees
        C.UseSlot(3, "equip", 1)
        T.eq(carried(), "weapon_pistol", "shown at once")
        T.falsy(inGrid())
        world:Flush()
        T.eq(carried(), "weapon_pistol", "the server answered, the game has not caught up: it does not vanish")
        game = { "weapon_pistol" }
        C.Refresh()
        T.eq(carried(), "weapon_pistol", "the game agrees")
        T.eq(#C.GetState().weapons, 1)

        -- and back into the inventory
        C.StoreWeapon("weapon_pistol")
        T.eq(carried(), "", "gone from the hot bar at once")
        T.truthy(inGrid(), "and in the inventory")
        world:Flush()
        T.eq(carried(), "", "the game still lists it for a tick: it does not come back")
        T.truthy(inGrid())
        game = {}
        C.Refresh()
        T.eq(carried(), "")
        T.truthy(inGrid())
        C.WeaponSource = nil
    end)

    T.test("shift and a click on the hot bar or on the ammunition sends them to the open chest, and a sweep with the button held does the same", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        -- the pistol goes to the hot bar, then both are sent across
        C.UseSlot(3, "equip", 1)
        C.UseSlot(4, "equip", 50)
        world:Flush()
        ply:Give("weapon_pistol")
        C.Refresh()
        panel:Rebuild()
        local tile = entryOf(panel, "tile")
        local ammo = entryOf(panel, "ammo")
        T.truthy(tile and ammo, "a weapon and ammunition to send")
        client.keysDown[env.KEY_LSHIFT] = true
        client.mouse.down[env.MOUSE_LEFT] = true
        hover(client, panel, center(tile.rect))
        panel:OnMousePressed(env.MOUSE_LEFT)
        panel:Rebuild()
        local ammoNow = entryOf(panel, "ammo")
        hover(client, panel, center(ammoNow.rect)) -- the mouse goes on over the ammunition: it follows
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:OnMouseReleased(env.MOUSE_LEFT)
        client.keysDown[env.KEY_LSHIFT] = nil
        world:Flush()
        local names = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do names[it.class or it.name] = (names[it.class or it.name] or 0) + it.count end
        T.eq(names.weapon_pistol, 1, "the weapon is in the chest")
        T.truthy((names.Pistol or 0) > 0, "and the ammunition")
    end)

    -- A sweep with shift: pressed at (x0, y0), the mouse jumps to each point of `path` (one event each, as a fast mouse does), let go.
    local function sweep(client, panel, env, x0, y0, path)
        client.keysDown[env.KEY_LSHIFT] = true
        client.mouse.down[env.MOUSE_LEFT] = true
        hover(client, panel, x0, y0)
        panel:OnMousePressed(env.MOUSE_LEFT)
        for _, p in ipairs(path) do hover(client, panel, p[1], p[2]) end
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:OnMouseReleased(env.MOUSE_LEFT)
        client.keysDown[env.KEY_LSHIFT] = nil
    end

    T.test("a sweep can start on an empty cell, and a mouse that jumps over cells in one move still takes every one of them", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        local r5 = panel:_CellRect(5)
        local r1 = panel:_CellRect(1)
        T.eq(r5.y, r1.y, "cells 1 to 5 are on one line")
        local x5, y5 = center(r5)
        local x1, y1 = center(r1)
        sweep(client, panel, env, x5, y5, { { x1, y1 } }) -- from the empty cell 5 to cell 1 in a single move
        world:Flush()
        for slot = 1, 4 do T.eq(Inv.At(ply, slot), nil, "cell " .. slot .. " went to the chest") end
        local inChest = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do inChest[it.class or it.name] = true end
        T.truthy(inChest.crate and inChest.barrel and inChest.weapon_pistol and inChest.Pistol, "all four are in the chest")
    end)

    T.test("a sweep goes one way: what it sends to the chest is not sent back, and the chest's own things stay when the mouse goes over them", function()
        local world, _, client, ply, Inv, panel, C, chest = withChest()
        local env = client.env
        panel:SetSize(1240, 640)
        panel:Rebuild()
        local x1, y1 = center(panel:_CellRect(1))
        local brick = entryOf(panel, "ccell", function(e) return e.item.name == "brick" end)
        local bx, by = center(brick.rect)
        local free = entryOf(panel, "ccell", function(e) return e.slot == 1 end)
        local fx, fy = center(panel:_CtrRect(1))
        sweep(client, panel, env, x1, y1, { { fx, fy }, { bx, by }, { x1, y1 } })
        world:Flush()
        T.eq(Inv.At(ply, 1), nil, "the crates went")
        local names = {}
        for _, it in ipairs(Inv.Containers.Items(chest)) do names[it.name] = it.count end
        T.eq(names.crate, 5, "and stayed in the chest")
        T.eq(names.brick, 8, "the brick of the chest stayed")
        local mine = 0
        for _, it in ipairs(Inv.Items(ply)) do if it.name == "brick" then mine = mine + 1 end end
        T.eq(mine, 0)
    end)

    T.test("without a chest one sweep goes across the inventory and the hot bar: equipped things are not put back, and a sweep started in the hot bar goes on in the inventory", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        local function press(x, y)
            client.keysDown[env.KEY_LSHIFT] = true
            client.mouse.down[env.MOUSE_LEFT] = true
            hover(client, panel, x, y)
            panel:OnMousePressed(env.MOUSE_LEFT)
        end
        local function release()
            client.mouse.down[env.MOUSE_LEFT] = false
            panel:OnMouseReleased(env.MOUSE_LEFT)
            client.keysDown[env.KEY_LSHIFT] = nil
        end

        -- from the inventory into the hot bar, in one sweep
        press(center(panel:_CellRect(3)))
        hover(client, panel, center(panel:_CellRect(4)))
        T.eq(C.GetState().weapons[1] and C.GetState().weapons[1].class, "weapon_pistol", "the pistol is equipped")
        T.truthy(#C.GetState().ammo >= 1, "the ammunition too")
        panel:Rebuild()
        hover(client, panel, center(entryOf(panel, "tile").rect))
        hover(client, panel, center(entryOf(panel, "ammo").rect))
        release()
        T.eq(#C.GetState().weapons, 1, "crossing the hot bar did not put the pistol back")
        T.truthy(#C.GetState().ammo >= 1, "nor the ammunition")
        world:Flush() -- the server gave the pistol: the game's list has it
        C.Refresh()

        -- from the hot bar into the inventory: the weapon is put away, the sweep goes on over the cells
        Inv.Add(ply, Inv.Ammo.NewItem("SMG1", 20), 10)
        world:Flush()
        panel:Rebuild()
        press(center(entryOf(panel, "tile").rect))
        T.eq(#C.GetState().weapons, 0, "put away")
        hover(client, panel, center(panel:_CellRect(10)))
        release()
        local smg = false
        for _, a in ipairs(C.GetState().ammo) do if a.name == "SMG1" then smg = true end end
        T.truthy(smg, "the sweep went on in the inventory: the SMG1 rounds are equipped")
    end)

    T.test("ammunition is put away one stack at a time, and a full inventory never shows a stack in no cell", function()
        local world, server, client, ply, Inv, panel, C = opened()
        -- the inventory full
        for i = 1, 26 do Inv.Add(ply, Inv.NewItem(Inv.GetHandler("ogp_inventory.prop"), "thing" .. i, {}, { model = "models/t.mdl", count = 1, weight = 0 })) end
        ply.ammo.Pistol = 3000
        world:Flush()
        T.eq(#C.GetState().items, 30)
        -- a drag from the ammunition carries one stack
        C.Refresh()
        panel:Rebuild()
        local ammo = entryOf(panel, "ammo")
        T.truthy(ammo)
        hover(client, panel, center(ammo.rect))
        panel:OnMousePressed(client.env.MOUSE_LEFT)
        T.eq(panel._drag.count, 64, "one stack, not 3000")
        panel:OnMouseReleased(client.env.MOUSE_LEFT)
        -- put away with no room: nothing without a cell, nothing breaks
        C.UnequipAmmo("Pistol", 3000)
        for _, it in ipairs(C.GetState().items) do T.truthy(it.slot ~= nil, "every item has a cell") end
        panel:Rebuild()
        world:Flush()
        panel:Rebuild()
        T.eq(ply:GetAmmoCount("Pistol"), 3000, "the server refused: nothing lost")
    end)

    -- the inventory of opened(), a chest open beside it that takes only `categories` (nil: anything), the window wide
    local function withChestOf(categories)
        local world, server, client, ply, Inv, panel, C = opened()
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 12, name = "Safe", categories = categories })
        Inv.Containers.Open(ply, chest)
        world:Flush()
        panel:SetSize(1240, 640)
        panel:Rebuild()
        return world, server, client, ply, Inv, panel, C, chest
    end

    local function chestHas(Inv, chest, key)
        local total = 0
        for _, it in ipairs(Inv.Containers.Items(chest)) do
            if it.class == key or it.name == key then total = total + it.count end
        end
        return total
    end

    T.test("by the mouse, a weapon goes from the chest to the hot bar, and the hot bar and the ammunition go into the chest", function()
        local world, _, client, ply, Inv, panel, C, chest = withChestOf(nil)
        local env = client.env
        drag(client, panel, env, panel:_CellRect(3), panel:_CtrRect(5))
        world:Flush()
        T.eq(chestHas(Inv, chest, "weapon_pistol"), 1, "the pistol is in the chest")

        panel:Rebuild()
        local pistol = entryOf(panel, "ccell", function(e) return e.item.class == "weapon_pistol" end)
        drag(client, panel, env, pistol.rect, panel._rects.shelf)
        T.eq(C.GetState().weapons[1] and C.GetState().weapons[1].class, "weapon_pistol", "from the chest to the hot bar, at once")
        world:Flush()
        T.truthy(ply:HasWeapon("weapon_pistol"), "the server agrees")
        T.eq(chestHas(Inv, chest, "weapon_pistol"), 0)

        C.Refresh()
        panel:Rebuild()
        local tile = entryOf(panel, "tile")
        drag(client, panel, env, tile.rect, panel:_CtrRect(9))
        T.truthy(layout(C.GetState().container):find("9:", 1, true), "from the hot bar to the cell of the chest, at once")
        world:Flush()
        T.falsy(ply:HasWeapon("weapon_pistol"))
        T.eq(chestHas(Inv, chest, "weapon_pistol"), 1, "the server agrees")

        drag(client, panel, env, panel:_CellRect(4), panel._rects.ammo)
        world:Flush()
        C.Refresh()
        panel:Rebuild()
        local ammo = entryOf(panel, "ammo")
        T.truthy(ammo, "ammunition carried")
        drag(client, panel, env, ammo.rect, panel:_CtrRect(10))
        world:Flush()
        T.eq(chestHas(Inv, chest, "Pistol"), 50, "from the ammunition into the chest")
        T.eq(ply:GetAmmoCount("Pistol"), 0)

        -- and the ammunition of the chest back to the list of ammunition
        panel:Rebuild()
        local rounds = entryOf(panel, "ccell", function(e) return e.item.category == "ammo" end)
        drag(client, panel, env, rounds.rect, panel._rects.ammo)
        world:Flush()
        T.eq(ply:GetAmmoCount("Pistol"), 50, "from the chest to the ammunition")
        T.eq(chestHas(Inv, chest, "Pistol"), 0)
    end)

    T.test("a chest that does not take something is framed in red under it, for the inventory, the hot bar and the ammunition alike", function()
        local world, _, client, ply, Inv, panel, C, chest = withChestOf({ "weapons" })
        local env = client.env
        local function over(from, target)
            local fx, fy = center(from)
            hover(client, panel, fx, fy)
            panel:OnMousePressed(env.MOUSE_LEFT)
            hover(client, panel, fx + 30, fy + 30)
            hover(client, panel, center(target))
            local refused = panel._refusedAt ~= nil
            panel:CancelDrag()
            return refused
        end
        T.truthy(over(panel:_CellRect(1), panel:_CtrRect(5)), "crates in a weapon crate")
        T.falsy(over(panel:_CellRect(3), panel:_CtrRect(5)), "a pistol in a weapon crate")
        drag(client, panel, env, panel:_CellRect(4), panel._rects.ammo)
        world:Flush()
        C.Refresh()
        panel:Rebuild()
        T.truthy(over(entryOf(panel, "ammo").rect, panel:_CtrRect(5)), "ammunition from its list in a weapon crate")
        local before = #world.queue
        drag(client, panel, env, panel:_CellRect(1), panel:_CtrRect(5))
        T.eq(#world.queue, before, "dropped there anyway: nothing sent")
        world:Flush()
        T.eq(chestHas(Inv, chest, "crate"), 0)
        T.eq(Inv.At(ply, 1).count, 5)
    end)

    T.test("dropped between the cells of a grid, it lands in that grid wherever there is room", function()
        local world, _, client, ply, Inv, panel, C, chest = withChestOf(nil)
        local env = client.env
        local well = panel._rects.panels.ctr.well
        local gx, gy = well.x + well.w - 3, well.y + well.h - 3
        T.eq(panel:_CtrSlotAt(gx, gy), nil, "not on a cell")
        local fx, fy = center(panel:_CellRect(1))
        hover(client, panel, fx, fy)
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 30, fy + 30)
        hover(client, panel, gx, gy)
        panel:OnMouseReleased(env.MOUSE_LEFT)
        world:Flush()
        T.eq(chestHas(Inv, chest, "crate"), 5, "in the chest")
    end)

    T.test("something the client only foresaw is still dropped when the server gives it its own id while the mouse carries it", function()
        local world, _, client, ply, Inv, panel, C = opened()
        local env = client.env
        ply.ammo.SMG1 = 30
        Inv.SendState(ply)
        world:Flush()
        C.UnequipAmmo("SMG1", 30, 12)
        panel:Rebuild()
        T.eq(string.sub(tostring(panel._bySlot[12].id), 1, 1), "~", "foreseen")
        local fx, fy = center(panel:_CellRect(12))
        hover(client, panel, fx, fy)
        client.mouse.down[env.MOUSE_LEFT] = true
        panel:OnMousePressed(env.MOUSE_LEFT)
        hover(client, panel, fx + 30, fy + 30)
        world:Flush() -- the server answers meanwhile
        panel:Rebuild()
        T.truthy(string.sub(tostring(panel._bySlot[12].id), 1, 1) ~= "~", "the server's id now")
        hover(client, panel, center(panel:_CellRect(20)))
        -- the button let go: the game may run the think of the panel before telling it
        client.mouse.down[env.MOUSE_LEFT] = false
        panel:Think()
        panel:OnMouseReleased(env.MOUSE_LEFT)
        world:Flush()
        T.eq(Inv.At(ply, 20) and Inv.At(ply, 20).class, "SMG1", "dropped where the mouse let it go")
    end)
end
