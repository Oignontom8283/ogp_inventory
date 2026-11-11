return function(T, Mock, root, coreRoot)
    local setupFor = require("setup")
    local setup, prop = setupFor(Mock, root, coreRoot)

    local function opened()
        local world, server, client, ply, Inv = setup({ ui = true })
        local handler = Inv.GetHandler("ogp_inventory.prop")
        Inv.Add(ply, Inv.NewItem(handler, "crate", {}, { model = "models/crate.mdl", count = 5, weight = 1 }))
        world:Flush()
        client:Press(client.env.KEY_I)
        client:Release(client.env.KEY_I)
        world:Flush()
        local I = client.env.OGP.Inventory
        return world, server, client, ply, Inv, I
    end

    -- where a text was drawn (in the window's own coordinates, as the test draws it alone): the first box with these words
    local function where(client, words)
        for _, box in ipairs(client:TextBoxes()) do
            if box.text == words then return (box.x1 + box.x2) / 2, (box.y1 + box.y2) / 2 end
        end
    end

    local function paintWindow(client, window)
        client:ClearDrawn()
        window:Paint(window:GetSize())
    end

    T.test("a tab is added with a name and a Build, listed in order, and the tab of the inventory cannot be taken away", function()
        local _, _, _, _, _, I = opened()
        local Tabs = I.Tabs
        T.eq(#Tabs.List(), 1)
        T.eq(Tabs.List()[1].name, "Inventory")
        T.raises(function() Tabs.Add("", { name = "x", Build = function() end }) end, "give an id")
        T.raises(function() Tabs.Add("a.b", { Build = function() end }) end, "give a name")
        T.raises(function() Tabs.Add("a.b", { name = "x" }) end, "give a Build")
        Tabs.Add("b.stats", { name = "Stats", order = 30, Build = function() end })
        Tabs.Add("a.skills", { name = "Skills", order = 20, Build = function() end })
        Tabs.Add("c.later", { name = "Later", Build = function() end })
        local names = {}
        for _, tab in ipairs(Tabs.List()) do names[#names + 1] = tab.name end
        T.eq(table.concat(names, ","), "Inventory,Skills,Stats,Later", "by order, then as they came")
        T.eq(Tabs.Remove(Tabs.INVENTORY), false, "ours stays")
        T.eq(Tabs.Select("nothing.here"), false)
        T.truthy(Tabs.Select("a.skills"))
        T.eq(Tabs.Active(), "a.skills")
        T.truthy(Tabs.Remove("a.skills"))
        T.eq(Tabs.Active(), Tabs.INVENTORY, "the open tab is taken away: back to the inventory")
    end)

    T.test("the bar of the window shows the tabs, a click opens one (built only then), and the others go; a tab that fails is reported", function()
        local world, _, client, _, _, I = opened()
        local env = client.env
        local window = I.Window()
        local built, shown, hidden = 0, 0, 0
        I.Tabs.Add("my.skills", {
            name = "Skills", order = 10,
            Build = function(content) built = built + 1; env.OGP.UI.Create("Label", content, { Text = "Skill tree" }) end,
            OnShow = function() shown = shown + 1 end, OnHide = function() hidden = hidden + 1 end,
        })
        I.Tabs.Add("my.broken", { name = "Broken", order = 20, Build = function() error("kaboom") end })
        T.eq(built, 0, "nothing is built until the tab is shown")
        paintWindow(client, window)
        local x1, y1 = where(client, "Inventory")
        local x2, y2 = where(client, "Skills")
        local x3 = where(client, "Broken")
        T.truthy(x1 and x2 and x3 and x1 < x2 and x2 < x3, "the three tabs are on the bar, in order")

        local panel = I.Panel()
        T.truthy(panel:GetParent():IsVisible())
        local wx, wy = window:GetPos()
        client:MoveMouse(wx + x2, wy + y2)
        window:OnMousePressed(env.MOUSE_LEFT)
        window:OnMouseReleased(env.MOUSE_LEFT)
        world:Flush()
        T.eq(I.Tabs.Active(), "my.skills")
        T.eq(built, 1)
        T.eq(shown, 1)
        T.falsy(panel:GetParent():IsVisible(), "the inventory is hidden")

        local x4, y4 = where((function() paintWindow(client, window) return client end)(), "Inventory")
        client:MoveMouse(wx + x4, wy + y4)
        window:OnMousePressed(env.MOUSE_LEFT)
        window:OnMouseReleased(env.MOUSE_LEFT)
        T.eq(I.Tabs.Active(), I.Tabs.INVENTORY)
        T.truthy(panel:GetParent():IsVisible(), "the inventory is back")
        T.eq(hidden, 1)
        I.Tabs.Select("my.skills")
        T.eq(built, 1, "built once")
        T.eq(shown, 2)

        I.Tabs.Select("my.broken")
        T.contains(client:Text(), "kaboom")
        I.Tabs.Remove("my.broken")
        I.Tabs.Remove("my.skills")
        T.eq(I.Tabs.Active(), I.Tabs.INVENTORY)
    end)

    T.test("the bar is dragged by what is not a tab, a tab has the hand, and a click on a tab does not start a drag", function()
        local _, _, client, _, _, I = opened()
        local env = client.env
        local window = I.Window()
        I.Tabs.Add("my.stats", { name = "Stats", Build = function() end })
        paintWindow(client, window)
        local lx, ly = where(client, "Stats")
        local wx, wy = window:GetPos()
        local tx, ty = wx + lx, wy + ly
        T.eq(window:_CursorAt(lx, ly), "hand", "a hand over a tab")
        T.eq(window:_CursorAt(window:GetWide() - 200, ly), "sizeall", "the four arrows on the empty part of the bar")
        client:MoveMouse(tx, ty)
        window:OnMousePressed(env.MOUSE_LEFT)
        T.falsy(window._drag, "no drag from a tab")
        window:OnMouseReleased(env.MOUSE_LEFT)
        client:MoveMouse(wx + window:GetWide() - 200, wy + ly)
        window:OnMousePressed(env.MOUSE_LEFT)
        T.truthy(window._drag, "a drag from the empty part")
        window:OnMouseReleased(env.MOUSE_LEFT)
        I.Tabs.Remove("my.stats")
    end)

    T.test("the window is 16:10 and wide enough for the cells to keep their size, with and without a chest, and the bar draws on every theme", function()
        local world, server, client, ply, Inv, I = opened()
        local window = I.Window()
        local w, h = window:GetSize()
        T.truthy(math.abs(w / h - 1.6) < 0.01, "16:10 without a chest: " .. w .. "x" .. h)
        local before = I.Panel()._rects.cell
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 18, name = "Safe" })
        Inv.Containers.Open(ply, chest)
        world:Flush()
        client.env._vguiFlush() -- the game lays the window out before the next frame
        w, h = window:GetSize()
        T.truthy(math.abs(w / h - 1.6) < 0.01, "16:10 with a chest: " .. w .. "x" .. h)
        T.eq(I.Panel()._rects.cell, before, "the cells do not change size")
        T.eq(I.Panel()._rects.ctr.cell, before, "in either grid")
        T.eq(#I.Panel()._rects.infos, 2)

        local UI = client.env.OGP.UI
        for _, theme in ipairs(UI.Themes.List(true)) do
            UI.Theme.SetActive(theme.id)
            paintWindow(client, window)
            T.falsy(string.find(client:Text(), "title bar", 1, true), theme.id .. ": the bar draws")
        end
    end)

    T.test("the icons are the control that draws the image of a model, with the path in lower case; a chest's block has its model; the player's block has a bust", function()
        local world, server, client, ply, Inv, I = opened()
        local panel = I.Panel()
        local C = I.Client
        C.WeaponSource = function() return { { class = "w", name = "Rifle", model = "Models/Weapons/W_Rifle.MDL", slot = 1, slotPos = 0 } } end
        C.Refresh()
        panel:Rebuild()
        local icon = panel._iconPool["tile:w"]
        T.truthy(icon, "an icon for the weapon")
        T.eq(icon:GetModelName(), "models/weapons/w_rifle.mdl", "lower case, as the games' own windows give it")
        for _, i in pairs(panel._iconPool) do T.eq(i.__class or "ModelImage", "ModelImage") end

        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 12, name = "Safe" })
        Inv.Containers.Open(ply, chest)
        world:Flush()
        panel:Rebuild()
        T.truthy(panel._iconPool["info:chest"], "the chest has its model in its block")
        T.eq(panel._iconPool["info:chest"]:GetModelName(), string.lower(chest:GetModel()))
        T.truthy(IsValid and true or true)
        T.truthy(panel._bust and panel._bust:IsVisible(), "the head of the player in their block")
    end)

    T.test("the block of a chest says its name, what it is and whose, whether it is locked and how full it is", function()
        local world, server, client, ply, Inv, I = opened()
        local chest = prop(server.env, { pos = server.env.Vector(60, 0, 0) })
        Inv.Containers.Make(chest, { cells = 12, name = "Safe" })
        Inv.Containers.Register("t.safe", { match = function(e) return e == chest end, cells = 12, name = "Safe", description = "A heavy safe." })
        Inv.Containers.Open(ply, chest)
        world:Flush()
        local data = I.Panel()._rects.infos[2].data
        T.eq(data.title, "Safe")
        local words = {}
        for _, chip in ipairs(data.chips) do words[#words + 1] = chip.text end
        local joined = "|" .. table.concat(words, "|") .. "|"
        T.contains(joined, "|Unlocked|")
        T.contains(joined, "|Storage 0/12|")
        Inv.Containers.SetLocked(chest, true, ply)
        Inv.Containers.Open(ply, chest)
        world:Flush()
        words = {}
        for _, chip in ipairs(I.Panel()._rects.infos[2].data.chips) do words[#words + 1] = chip.text end
        T.contains("|" .. table.concat(words, "|") .. "|", "|Locked|")
        Inv.Containers.Unregister("t.safe")
    end)
end
